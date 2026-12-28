class_name DealingAskController
extends RefCounted

## **ASKS FROM OTHER PEOPLES OPEN ON SCREEN AND HOLD END TURN** (#844, `.claude/rules/client/warn-off.md` -> "Asks and
## answers"): the controller half of `DealingAskCard`. Every dealing in the `dealings` section that is addressed to us by
## ANOTHER people (`HudAskVocab.is_ask`) is one stage question, `ask:<dealing id>`: it takes the stage when it is free and
## waits as an orb row when it is busy. An offer between our own bands is not an ask and never opens a card.
##
## **ASKED ONCE.** A dealing is asked the first frame it is seen; later frames only refresh the card, so one the player put
## aside (the ✕ / Not now) is not reopened. The orb's row brings it back, and **the row holds End Turn** (`blocking`,
## `critical`) on the ask's last turn, as the gates' rows do, whether the card is showing, waiting or put aside. The row's
## `Open ▸` is `bring_forward`: it puts THAT ask's card on screen whatever else is open. An ask the section no longer holds
## (answered here or elsewhere, expired) is withdrawn from the stage.
##
## **THE BUTTONS ARE THE EXISTING ANSWERS**: this emits `action_requested(action, dealing)` and `Hud` runs the dock's own
## handlers, so the wire lines are the ones the Trade and Peoples tabs and the Shared sites screen send. The card stays
## until the dealing leaves the section, so an answer the server refuses leaves the question standing.

## A button was pressed: `HudAskVocab.ACT_*` and the dealing as it stands.
signal action_requested(action: String, dealing: Dictionary)
## The orb's rows for the asks changed: the rows `attention_rows` builds.
signal rows_changed(rows: Array)

const DEALING_ID_KEY := "id"

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _stage: StageController = null
## Per dealing id: its card and the dealing as last seen.
var _panels: Dictionary = {}
var _dealings: Dictionary = {}
## Every id asked while its dealing stands, so a dealing put aside is not asked again; an id leaves with its dealing.
var _asked: Dictionary = {}
var _last_rows: Array = []


func setup(host: Node, band_labor: HudBandLaborState, stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_stage.changed.connect(_emit_rows)


## Read the `dealings` section: ask each new ask, refresh the ones held, withdraw the ones gone.
func sync() -> void:
	var present: Dictionary = {}
	for dealing_variant in _band_labor.dealings():
		if not (dealing_variant is Dictionary) or not HudAskVocab.is_ask(dealing_variant):
			continue
		var dealing: Dictionary = dealing_variant
		var id := int(dealing.get(DEALING_ID_KEY, 0))
		present[id] = true
		_dealings[id] = dealing
		if _asked.has(id):
			if _stage.is_open(HudStageVocab.ask_surface(id)):
				_render(id)
		else:
			_asked[id] = true
			_present(id)
	for id in _dealings.keys():
		if not present.has(id):
			_forget(int(id))
	_emit_rows()


func _model(id: int) -> Dictionary:
	var dealing: Dictionary = _dealings[id]
	return HudAskVocab.model(dealing, _place_of(dealing), _band_labor)


## The place a demand or stay offer is about, as the Shared sites screen describes it.
func _place_of(dealing: Dictionary) -> Dictionary:
	if not HudAskVocab.names_a_place(dealing):
		return {}
	var source: Dictionary = dealing.get("source", {})
	var ctx := WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID)
	var places := WarnOffPlaces.places_for(int(dealing.get("sender_faction", HudConst.NO_FACTION_ID)), ctx)
	var at := WarnOffPlaces.index_of_source(places, source)
	if at >= 0:
		return places[at]
	var place := WarnOffPlaces.place_label(source, ctx)
	place["x"] = WarnOffPlaces.NO_HEX.x
	place["y"] = WarnOffPlaces.NO_HEX.y
	return place


func _ensure_panel(id: int) -> DealingAskCard:
	var held: DealingAskCard = _panels.get(id)
	if held != null and is_instance_valid(held):
		return held
	var panel := DealingAskCard.new()
	panel.centre_vertically = true
	_host.add_child(panel)
	panel.closed.connect(func() -> void: put_aside(id))
	panel.action_pressed.connect(func(action: String) -> void: _on_action(id, action))
	_panels[id] = panel
	return panel


func _present(id: int) -> void:
	var panel := _ensure_panel(id)
	var surface := HudStageVocab.ask_surface(id)
	var model := _model(id)
	_stage.ask(surface, panel, String(model["sentence"]), func() -> void: _render(id),
		func() -> void: _hide(id), true, func() -> void: _hide(id))
	if _stage.is_open(surface):
		_render(id)


func _render(id: int) -> void:
	if not _dealings.has(id) or not _panels.has(id):
		return
	(_panels[id] as DealingAskCard).render(_model(id))


func _hide(id: int) -> void:
	var panel: DealingAskCard = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
	_emit_rows()


## The ✕ / Not now: the card goes back to the orb's row, nothing answered.
func put_aside(id: int) -> void:
	var surface := HudStageVocab.ask_surface(id)
	if _stage.is_open(surface):
		_stage.not_now(surface)
	else:
		_hide(id)


func _on_action(id: int, action: String) -> void:
	if not _dealings.has(id):
		return
	var dealing: Dictionary = _dealings[id]
	action_requested.emit(action, dealing)
	if HudAskVocab.opens_form(action, dealing) and _dealings.has(id):
		put_aside(id)


## **THE ORB'S `Open ▸`**: this ask's card on screen, whatever the stage holds and wherever the card is (showing, held behind
## another surface, waiting, put aside). Answers whether the ask is held.
func bring_forward(id: int) -> bool:
	if not _dealings.has(id):
		return false
	var surface := HudStageVocab.ask_surface(id)
	_present(id)
	_stage.bring_forward(surface)
	_render(id)
	return true


## The dealing id of `people`'s ask still standing, on `source` when one is given; 0 when there is none.
func find(people: int, source: Dictionary) -> int:
	var ids: Array = _dealings.keys()
	ids.sort()
	for id in ids:
		var dealing: Dictionary = _dealings[id]
		if int(dealing.get("sender_faction", HudConst.NO_FACTION_ID)) != people:
			continue
		if source.is_empty() or WarnOffState.same_source(Dictionary(dealing.get("source", {})), source):
			return int(id)
	return 0


func holds(id: int) -> bool:
	return _dealings.has(id)


func ask_ids() -> Array:
	return _dealings.keys()


func panel_for(id: int) -> DealingAskCard:
	var panel: DealingAskCard = _panels.get(id)
	return panel if panel != null and is_instance_valid(panel) else null


func _forget(id: int) -> void:
	_stage.withdraw(HudStageVocab.ask_surface(id))
	var panel: DealingAskCard = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
		panel.queue_free()
	_panels.erase(id)
	_dealings.erase(id)
	_asked.erase(id)


## One orb row per ask, the oldest first, capped at `ATTENTION_MAX_ROWS` with an overflow row; `critical` and `blocking` on
## the ask's last turn, `warn` with turns to go. The overflow row blocks when any ask it stands for does.
func attention_rows() -> Array:
	var rows: Array = []
	var ids: Array = _dealings.keys()
	ids.sort()
	for index in ids.size():
		var id: int = ids[index]
		if index >= HudAskVocab.ATTENTION_MAX_ROWS:
			rows.append(_overflow_row(ids.slice(index)))
			break
		rows.append(_row(_dealings[id]))
	return rows


func _row(dealing: Dictionary) -> Dictionary:
	var blocking := HudAskVocab.is_last_turn(dealing)
	var place := _place_of(dealing)
	var band_name := _band_labor.band_label_for_id(int(dealing.get("receiver_band", HudConst.NO_BAND_ID)))
	var row := _row_shell(blocking)
	row["label"] = HudAskVocab.sentence(dealing)
	row["detail"] = String(place.get("name", band_name)) if not place.is_empty() else band_name
	row[HudAttentionVocab.ATTENTION_PANEL_SUBJECT] = int(dealing.get(DEALING_ID_KEY, 0))
	return row


func _overflow_row(rest: Array) -> Dictionary:
	var blocking := false
	for id in rest:
		blocking = blocking or HudAskVocab.is_last_turn(_dealings[id])
	var row := _row_shell(blocking)
	row["label"] = HudAskVocab.ATTENTION_OVERFLOW_LABEL_FORMAT % rest.size()
	row["detail"] = HudAskVocab.ATTENTION_OVERFLOW_DETAIL
	row[HudAttentionVocab.ATTENTION_PANEL_SUBJECT] = int(rest[0])
	return row


func _row_shell(blocking: bool) -> Dictionary:
	var row := {
		"kind": HudAskVocab.ATTENTION_KIND,
		"severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL if blocking else HudAttentionVocab.ATTENTION_SEVERITY_WARN,
		"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
	}
	if blocking:
		row["blocking"] = true
	return row


func _emit_rows() -> void:
	var rows := attention_rows()
	if rows == _last_rows:
		return
	_last_rows = rows
	rows_changed.emit(rows)


func reset_world_state() -> void:
	for id in _dealings.keys():
		_forget(int(id))
	_asked.clear()
	_emit_rows()
