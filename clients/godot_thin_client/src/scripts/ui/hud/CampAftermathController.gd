class_name CampAftermathController
extends RefCounted

## **THE AFTER-THE-BATTLE CLUSTER** (`.claude/rules/client/hud-modules.md` -> "After the battle"): the controller half of
## `CampAftermathPanel`. A camp's fate is decided a turn or two after its battle by the victory order, and the sim files one
## camp-outcome event per people (`camp_raided` / `camp_razed` / `camp_conquered` / `camp_withdrawn`, `side=lost|gained`).
## This controller reads those rows off `HudLayer.ingest_command_events`, keeps the VIEWER'S row of each pair, and asks the
## player about it as a stage question (`aftermath:<id>`): it takes the stage when free and waits as a turn-orb row when
## busy, exactly as a battle panel does. Closing it leaves a reopen row in the orb for the rest of the turn; the next turn
## drops it. An onlooker is never sent the rows, so nothing is shown to one.
##
## An army the viewer sent units at that got away (`army_got_away`) is an outcome here too, in the same panel: one per army
## and turn, however many units were after it, and none when the two had already fought (that battle had its own panel).
##
## One panel per outcome (de-duplicated on the kind, the camp and the turn it was filed in). The camp's name is
## `HudEventVocab.camp_name_of` over this HUD's band roster, the resolver the event dock reads too.

## The orb's way-back rows changed: `[{kind, label, detail, panel_subject, reopen}]`.
signal rows_changed(rows: Array)

const NO_OUTCOME := 0
const FIRST_ID := 1
const EVENT_KIND_KEY := "kind"
const EVENT_TICK_KEY := "tick"
const EVENT_FACTION_KEY := "faction"
const EVENT_LABEL_KEY := "label"
const EVENT_DETAIL_KEY := "detail"
## The sim stamps a resolution event with the turn that resolved it, one before the snapshot's turn
## (`AttentionController.RESOLUTION_TICK_LAG`).
const RESOLUTION_TICK_LAG := 1
const DEDUPE_KEY_FORMAT := "%s:%d:%d"
const CHASER_UNIT_KEY := "unit"

var _host: Node = null
var _stage: StageController = null
var _band_labor: HudBandLaborState = null
var _turn := 0
var _next_id := FIRST_ID
var _item_names: Dictionary = {}
## Per outcome id: its panel, its model and the turn it was seen.
var _panels: Dictionary = {}
var _models: Dictionary = {}
var _seen_turn: Dictionary = {}
var _keys: Dictionary = {}
## Per escape id: the `HudAftermathVocab.parse_escape` rows of the units that were after the army.
var _chasers: Dictionary = {}
var _last_rows: Array = []

func setup(host: Node, band_labor: HudBandLaborState, stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_stage.changed.connect(_emit_rows)

## The kit roster's `{item id: display name}`, so a good is named as the rest of the HUD names it.
func set_item_names(names: Dictionary) -> void:
	_item_names = names

func set_turn(turn: int) -> void:
	_turn = turn
	for id in _models.keys():
		if _turn != int(_seen_turn.get(id, _turn)):
			_forget(int(id))
	_emit_rows()

## The snapshot's command events. A row is taken when it is a camp outcome filed by the turn that just resolved and addressed
## to the viewer's own people; the other half of its pair (for another people) is ignored.
func ingest_events(events_variant: Variant) -> void:
	if not (events_variant is Array):
		return
	for entry_variant in (events_variant as Array):
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var kind := String(entry.get(EVENT_KIND_KEY, ""))
		if not HudEventVocab.CAMP_KINDS.has(kind) and kind != HudEventVocab.KIND_ARMY_GOT_AWAY:
			continue
		if int(entry.get(EVENT_TICK_KEY, -1)) != _turn - RESOLUTION_TICK_LAG:
			continue
		if int(entry.get(EVENT_FACTION_KEY, HudConst.NO_FACTION_ID)) != HudConst.PLAYER_FACTION_ID:
			continue
		if kind == HudEventVocab.KIND_ARMY_GOT_AWAY:
			_take_escape(entry)
		else:
			_take(kind, entry)

func _take(kind: String, entry: Dictionary) -> void:
	var detail := String(entry.get(EVENT_DETAIL_KEY, ""))
	var tokens := HudAftermathVocab.parse(detail)
	var key := DEDUPE_KEY_FORMAT % [kind, int(tokens["band"]), int(entry.get(EVENT_TICK_KEY, 0))]
	if _keys.has(key):
		return
	var side := String(tokens["side"])
	var roster_name := _band_labor.host_label_for_id(int(tokens["band"])) if _band_labor != null else ""
	var camp := HudEventVocab.camp_name_of(roster_name, String(entry.get(EVENT_LABEL_KEY, "")), side, kind)
	if camp == "":
		return
	var other := int(tokens["to"]) if side == HudEventVocab.SIDE_LOST else int(tokens["from"])
	_hold(key, HudAftermathVocab.model(kind, detail, camp, FactionMark.faction_name(other), _item_names))

## Files a new outcome under `key` and asks the player about it; answers its id.
func _hold(key: String, model: Dictionary) -> int:
	var id := _next_id
	_next_id += 1
	_keys[key] = id
	_models[id] = model
	_seen_turn[id] = _turn
	_present(id)
	_emit_rows()
	return id

## One unit's row about an army that got away. A second unit after the same army joins the panel already asked.
func _take_escape(entry: Dictionary) -> void:
	var tokens := HudAftermathVocab.parse_escape(String(entry.get(EVENT_DETAIL_KEY, "")))
	if bool(tokens["fought"]):
		return
	var key := DEDUPE_KEY_FORMAT % [HudEventVocab.KIND_ARMY_GOT_AWAY, int(tokens["enemy_unit"]), int(entry.get(EVENT_TICK_KEY, 0))]
	if not _keys.has(key):
		var id := _hold(key, HudAftermathVocab.escape_model([tokens], _camp_label))
		_chasers[id] = [tokens]
		return
	var held := int(_keys[key])
	var chasers: Array = _chasers[held]
	for chaser in chasers:
		if int(chaser[CHASER_UNIT_KEY]) == int(tokens[CHASER_UNIT_KEY]):
			return
	chasers.append(tokens)
	_models[held] = HudAftermathVocab.escape_model(chasers, _camp_label)
	if _stage.is_open(HudStageVocab.aftermath_surface(held)):
		_render(held)
	_emit_rows()

func _camp_label(band: int) -> String:
	return _band_labor.host_label_for_id(band) if _band_labor != null else ""

func _ensure_panel(id: int) -> CampAftermathPanel:
	var held: CampAftermathPanel = _panels.get(id)
	if held != null and is_instance_valid(held):
		return held
	var panel := CampAftermathPanel.new()
	panel.centre_vertically = true
	_host.add_child(panel)
	panel.closed.connect(func() -> void: close(id))
	_panels[id] = panel
	return panel

func _present(id: int) -> void:
	var panel := _ensure_panel(id)
	var surface := HudStageVocab.aftermath_surface(id)
	var held := _stage.is_open(surface)
	var model: Dictionary = _models[id]
	_stage.ask(surface, panel, String(model["surface_title"]), func() -> void: _render(id),
		func() -> void: _finish_close(id), true, func() -> void: pass)
	if held:
		_render(id)

func _render(id: int) -> void:
	if not _models.has(id) or not _panels.has(id):
		return
	(_panels[id] as CampAftermathPanel).render(_models[id])

## The player's close (the ✕, or Back on its tab).
func close(id: int) -> void:
	if not _panels.has(id):
		return
	if _stage.is_open(HudStageVocab.aftermath_surface(id)):
		_stage.close(HudStageVocab.aftermath_surface(id))
		return
	_finish_close(id)

func _finish_close(id: int) -> void:
	_stage.withdraw(HudStageVocab.aftermath_surface(id))
	var panel: CampAftermathPanel = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
	_emit_rows()

## **THE WAY BACK**: the orb's row brings outcome `id` to the stage as it stands.
func reopen(id: int) -> bool:
	if not _models.has(id):
		return false
	_present(id)
	_stage.bring_forward(HudStageVocab.aftermath_surface(id))
	return true

func holds(id: int) -> bool:
	return _models.has(id)

func panel_for(id: int) -> CampAftermathPanel:
	var panel: CampAftermathPanel = _panels.get(id)
	return panel if panel != null and is_instance_valid(panel) else null

func outcome_ids() -> Array:
	return _models.keys()

func _forget(id: int) -> void:
	_stage.withdraw(HudStageVocab.aftermath_surface(id))
	var panel: CampAftermathPanel = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
		panel.queue_free()
	_panels.erase(id)
	_models.erase(id)
	_seen_turn.erase(id)
	_chasers.erase(id)
	for key in _keys.keys():
		if int(_keys[key]) == id:
			_keys.erase(key)

## A row for every outcome of this turn that is neither on the stage nor waiting for it.
func _emit_rows() -> void:
	var rows: Array = []
	for id in _models.keys():
		var surface := HudStageVocab.aftermath_surface(int(id))
		if _stage.is_open(surface) or _stage.is_waiting(surface):
			continue
		var model: Dictionary = _models[id]
		rows.append({
			"kind": HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_AFTERMATH),
			"label": String(model["surface_title"]),
			"detail": String(model["head"]),
			HudAttentionVocab.ATTENTION_PANEL_SUBJECT: int(id),
			CampAftermathController.ROW_REOPEN_KEY: true,
		})
	if rows == _last_rows:
		return
	_last_rows = rows
	rows_changed.emit(rows)

const ROW_REOPEN_KEY := BattleController.ROW_REOPEN_KEY

func reset_world_state() -> void:
	for id in _models.keys():
		_forget(int(id))
	_keys.clear()
	_emit_rows()
