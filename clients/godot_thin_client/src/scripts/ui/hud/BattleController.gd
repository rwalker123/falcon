class_name BattleController
extends RefCounted

## **THE BATTLES CLUSTER** (`docs/plan_battles.md`, `.claude/rules/client/hud-modules.md` -> "One battle panel") -- the
## controller half of `BattlePanel`: it owns one panel per battle, holds the battles the server has sent, decides when each
## is asked of the player, and turns the panel's signals into the `battle_order` commands.
##
## Built on the `ProductionController` idiom: `HudLayer` holds one as `_battles`, hands it the shared
## `HudBandLaborState` BY REFERENCE, a HOST `Node` and the stage, keeps thin delegators for the entry points reached by
## name, and RELAYS this controller's signals onto its own so `Main` can format the command.
##
## **ONE PANEL PER BATTLE, ONE STAGE QUESTION PER PANEL** (`battle:<id>`): battles that settle together queue behind each
## other on the stage, a busy stage parks a battle as a turn-orb row, and each panel replays only ITS battle. A battle is
## asked again whenever it has NEW rounds (a new `<id>:<rounds>` key), so a multi-turn fight replays each turn's rounds
## in the same panel.
##
## **A SETTLED CAMP BATTLE IS PUBLISHED FOR AS LONG AS ITS CAMP IS OCCUPIED**, byte-identical (same id, rounds, outcome), so a
## client that restarts still gets the victory block; any other settled battle is sent for one frame. A re-sent battle has
## the same `<id>:<rounds>` key, so it is asked once (`_asked`, which outlives `_forget`) and later frames only refresh it.
## This controller keeps the last state of every battle it has seen: a settled battle stays reachable (orb row, reopen) through the end of the turn it settled in and goes when
## the next turn resolves (`set_turn`) -- unless the viewer's own unit still waits on its victory order at that camp (an `army.occupations` row), which holds it until the order is given; a battle still being fought stays every turn it fights. A battle that vanishes WITHOUT an outcome (a rollback, a new world) is dropped.
##
## **CLOSING IS THE PLAYER'S, AND IT IS REMEMBERED**: a closed battle is not reopened by the next snapshot of the SAME
## state. Closing emits `battle_panel_closed`. **THE WAY
## BACK**: a battle that is not on the stage is a row in the turn orb for the rest of the turn it was seen
## (`battle_rows_changed`, answered rows whose press is `reopen`), and `reopen` is also what a click on the battlefield
## mark calls. A reopen shows the verdict state directly; it never replays.

## One group's order for the next turn: { faction, band_id, group, order } -- plus `pursue` when the
## press was the pursue mark (the group's CURRENT order rides along because the verb requires one).
signal battle_order_requested(payload: Dictionary)
## A battle panel was closed, by the player or because its battle is gone.
signal battle_panel_closed
## A battle panel appeared, was re-rendered or went: a sibling card stacked under it must re-place.
signal battle_panel_layout_changed
## The empty militia row's link was pressed: open this camp's band (relayed by `HudLayer`).
signal militia_setting_requested(band_id: int)
## The panel's OobLink was pressed: open the order of battle on this unit (relayed by `HudLayer`).
signal order_of_battle_requested(unit_id: int)
## A victory order pressed on the battle panel: `{verb: victory, unit, order}`, the unit card's own payload (`HudLayer`
## relays it to the `unit_order_requested` pipe, which stamps the faction).
signal victory_order_requested(payload: Dictionary)
## The orb's way-back rows changed: `[{kind, label, detail, panel_subject, reopen}]`.
signal battle_rows_changed(rows: Array)
## The battlefield marks changed: `[{id, tile}]`, one per held battle whose hex is known. The map draws them and the click
## cycle and the tile card list them -- ONE list, the held battles, so the mark, the orb row and the panel's
## reachability cannot disagree.
signal battle_marks_changed(marks: Array)

const NO_BATTLE := 0
## The answered-row key that makes the orb word the row "Open ▸" and show its detail as it is.
const ROW_REOPEN_KEY := "reopen"
## The one field an order-of-battle press carries (see `order_group`).
const FIELD_ORDER := "order"
const FIELD_PURSUE := "pursue"
const FIELD_FRONT := "front"

var _band_labor: HudBandLaborState = null
var _host: Node = null
var _stage: StageController = null

## One panel per battle id.
var _panels: Dictionary = {}
## Last known state of each battle by id, the replay key of that state, the key the player closed it at, and the turn it
## was last seen. The battle's history is the sim's `round_log` (every round since it began), never a record kept here.
var _battles: Dictionary = {}
var _keys: Dictionary = {}
var _closed: Dictionary = {}
var _seen_turn: Dictionary = {}
## Replay keys already played, so a re-sent frame or a reopen does not replay.
var _replayed: Dictionary = {}
## Per battle id, the `{key, turn}` it was last ASKED at. Unlike `_keys` it survives `_forget`, so a battle dropped by
## `set_turn` and re-sent the same frame (a settled camp battle the sim keeps publishing while its camp is occupied) is
## held again as the battle already asked, never as a new one.
var _asked: Dictionary = {}
## The battle the harnesses' `battle_panel()` / `is_battle_open()` speak of: the last one presented or reopened.
var _focus_id: int = NO_BATTLE
var _turn := 0
var _last_rows: Array = []
var _last_marks: Array = []
## The viewer's own units (the army section), so a unit group is told mine from theirs and named.
var _units: Array = []
## `Callable(band_id) -> {before, after}` (or `{}`): the camp's morale across the turn, from the camp story.
var _morale_provider := Callable()
## The snapshot's `army.occupations`, whole: the viewer's own rows (a unit of the viewer's holding a camp, awaiting its
## victory order) keep their camp's battle held and put the four orders on its panel.
var _occupations: Array = []

func setup(host: Node, band_labor: HudBandLaborState, stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_stage.changed.connect(_emit_rows)

func set_morale_provider(provider: Callable) -> void:
	_morale_provider = provider

# ---- the inputs --------------------------------------------------------------------------------------------------

## The army section, whole. A unit group of the battle is the viewer's when its unit is in this list.
func update_army(list: Variant) -> void:
	if not (list is Array):
		return
	_units = list
	for id in _panels.keys():
		if _stage.is_open(HudStageVocab.battle_surface(int(id))):
			_render(int(id))

func set_turn(turn: int) -> void:
	_turn = turn
	for id in _battles.keys():
		var held: Dictionary = _battles[id]
		if _is_settled(held) and _turn != int(_seen_turn.get(id, _turn)) and not _is_occupied(held):
			_forget(int(id), true)
	_emit_rows()

## The snapshot's `army.occupations`. A row that went (the order was given) lets its battle drop by the normal rule and
## takes the four orders off an open panel; a row that came puts them on it.
func update_occupations(list: Variant) -> void:
	if not (list is Array):
		return
	_occupations = list
	for id in _battles.keys():
		var held: Dictionary = _battles[id]
		if _is_settled(held) and _turn != int(_seen_turn.get(id, _turn)) and not _is_occupied(held):
			_forget(int(id))
		elif _stage.is_open(HudStageVocab.battle_surface(int(id))):
			_render(int(id))
	_emit_rows()

## Whether the viewer's own unit waits on its victory order at this battle's camp.
func _is_occupied(battle: Dictionary) -> bool:
	return not _own_occupation(battle).is_empty()

func _own_occupation(battle: Dictionary) -> Dictionary:
	if _is_field(battle):
		return {}
	return HudCampStoryVocab.own_occupation_at(_occupations, int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID)))

## The held battle at camp `band_id` (the newest by id), `NO_BATTLE` when none.
func battle_id_of_camp(band_id: int) -> int:
	var found := NO_BATTLE
	for id in _battles.keys():
		if int((_battles[id] as Dictionary).get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID)) == band_id \
				and not _is_field(_battles[id]) and int(id) > found:
			found = int(id)
	return found

## Where the held battle at camp `band_id` is, `{id, x, y}` (`{}` when none): the orb row for a taken camp jumps to it.
func camp_battle_place(band_id: int) -> Dictionary:
	var id := battle_id_of_camp(band_id)
	if id == NO_BATTLE:
		return {}
	var tile := battle_tile(_battles[id])
	return {"id": id, "x": tile.x, "y": tile.y}

## The held battle the viewer's unit `unit_id` took its camp in, `NO_BATTLE` when none: through its occupation row's camp.
func battle_id_of_unit(unit_id: int) -> int:
	for variant in HudCampStoryVocab.own_occupations(_occupations):
		var row: Dictionary = variant
		if int(row.get(HudCampStoryVocab.OCCUPATION_UNIT_KEY, HudArmyVocab.NO_UNIT)) == unit_id:
			return battle_id_of_camp(int(row.get(HudCampStoryVocab.OCCUPATION_BAND_KEY, HudConst.NO_BAND_ID)))
	return NO_BATTLE

## The snapshot's `battles` section: a whole-section replace, so an absent battle is a settled or gone one.
func update_battles(list: Variant) -> void:
	if not (list is Array):
		return
	var present: Dictionary = {}
	for entry in (list as Array):
		var battle: Dictionary = entry
		var id := int(battle.get(HudBattleVocab.BATTLE_ID_KEY, NO_BATTLE))
		if id == NO_BATTLE:
			continue
		present[id] = true
		_take(id, battle)
	for id in _battles.keys():
		if present.has(id):
			continue
		if not _is_settled(_battles[id]):
			_forget(int(id))
	_emit_rows()

## One battle's frame: remember it and, when it carries NEW rounds, ask the player about it.
func _take(id: int, battle: Dictionary) -> void:
	var key := "%d:%d" % [id, int(battle.get(HudBattleVocab.BATTLE_ROUNDS_KEY, 0))]
	var had := _battles.has(id)
	var fresh: bool = String(_keys.get(id, "")) != key
	_battles[id] = battle
	var asked: Dictionary = _asked.get(id, {})
	if not had and fresh and String(asked.get("key", "")) == key:
		# Dropped and re-sent unchanged: held again, not asked again, still dated to the turn it was first seen.
		_keys[id] = key
		_seen_turn[id] = int(asked.get("turn", _turn))
		return
	if not fresh:
		if _stage.is_open(HudStageVocab.battle_surface(id)):
			_render(id)
		return
	_keys[id] = key
	_seen_turn[id] = _turn
	_asked[id] = {"key": key, "turn": _turn}
	# A new battle is always asked, and a later frame only when something happened in it: a frame whose rounds key did not
	# change returned above, so reaching here means a new battle or new rounds.
	_closed.erase(id)
	# An onlooker's battle is held (its mark, its orb row, a click on its hex) but never asked: other peoples' fights
	# in sight would otherwise take the stage every turn. A pack of wild animals at the viewer's camp is held the same
	# way: reachable from its mark, its hex and its orb row, never asked (a people's attack still is).
	if not bool(_view(battle)["onlooker"]) and not HudCampStoryVocab.is_pack_attack(battle):
		_present(id)

## Whether the viewer's own people fight now: in a battle still on, or in one whose last round was fought this
## turn. Most battles open and settle within one turn, so "still on" alone would miss them.
func viewer_fights_this_turn() -> bool:
	for battle: Dictionary in _battles.values():
		if (not _is_settled(battle) or _fought_this_turn(battle)) and not bool(_view(battle)["onlooker"]):
			return true
	return false

func _fought_this_turn(battle: Dictionary) -> bool:
	var log: Array = battle.get(HudCampStoryVocab.BATTLE_ROUND_LOG_KEY, [])
	if log.is_empty():
		return false
	var last_round: Dictionary = log.back()
	return _turn <= int(last_round.get(HudCampStoryVocab.ROUND_TURN_KEY, 0)) + HudArmyVocab.TROOP_RESULT_TURNS_AFTER

func _is_settled(battle: Dictionary) -> bool:
	return String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING)) \
		!= HudBattleVocab.OUTCOME_ONGOING

# ---- the stage ---------------------------------------------------------------------------------------------------

## Ask the player about battle `id`: the stage question takes the stage when it is free and WAITS (the strip's badge, a
## turn-orb row) when it is not.
func _present(id: int) -> void:
	var panel := _ensure_panel(id)
	_focus_id = id
	var surface := HudStageVocab.battle_surface(id)
	var held := _stage.is_open(surface)
	_stage.ask(surface, panel, _title_of(id), func() -> void: _render(id), func() -> void: _on_stage_closed(id),
		true, func() -> void: pass)
	if held:
		_render(id)

func _title_of(id: int) -> String:
	var sides := _view(_battles.get(id, {}))
	if bool(sides["onlooker"]):
		return HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [sides["people_camp"], sides["people_attacker"]]
	var camp_name := String(sides["camp_name"])
	var battle: Dictionary = _battles.get(id, {})
	if camp_name != "" and HudCampStoryVocab.is_pack_attack(battle) and HudCampStoryVocab.pack_label(battle) != "":
		return HudStageVocab.TITLE_BATTLE_PACK_FORMAT % [
			HudCampStoryVocab.capitalise_first(HudCampStoryVocab.pack_label(battle)), camp_name]
	return HudStageVocab.TITLE_BATTLE_FORMAT % camp_name if camp_name != "" else HudStageVocab.TITLE_BATTLE_FIELD

func _render(id: int) -> void:
	if not _battles.has(id) or not _panels.has(id):
		return
	var battle: Dictionary = _battles[id]
	var key := String(_keys.get(id, ""))
	var sides := _view(battle)
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	var log: Array = battle.get(HudCampStoryVocab.BATTLE_ROUND_LOG_KEY, [])
	var replay := not _replayed.has(key) and not log.is_empty()
	_replayed[key] = true
	var morale: Dictionary = {}
	if bool(sides["camp_mine"]) and not bool(sides["onlooker"]) and _morale_provider.is_valid():
		morale = _morale_provider.call(camp)
	(_panels[id] as BattlePanel).render({
		BattlePanel.PAYLOAD_BATTLE: battle,
		BattlePanel.PAYLOAD_CAMP_NAME: String(sides["camp_name"]),
		BattlePanel.PAYLOAD_CAMP_MINE: bool(sides["camp_mine"]),
		BattlePanel.PAYLOAD_MY_UNITS: sides["units"],
		BattlePanel.PAYLOAD_ONLOOKER: bool(sides["onlooker"]),
		BattlePanel.PAYLOAD_PEOPLE_CAMP: String(sides["people_camp"]),
		BattlePanel.PAYLOAD_PEOPLE_ATTACKER: String(sides["people_attacker"]),
		BattlePanel.PAYLOAD_MILITIA: int(sides["militia"]),
		BattlePanel.PAYLOAD_CAMP_ID: camp,
		BattlePanel.PAYLOAD_OOB_UNIT: _oob_unit(battle, sides, camp),
		BattlePanel.PAYLOAD_REPLAY: replay,
		BattlePanel.PAYLOAD_REPLAY_KEY: key,
		BattlePanel.PAYLOAD_MORALE: morale,
		BattlePanel.PAYLOAD_VICTORY: _own_occupation(battle),
		BattlePanel.PAYLOAD_TURN: _turn,
	})
	battle_panel_layout_changed.emit()

## The unit the panel's link opens the order of battle on: the viewer's first unit group in the fight, else -- at his own camp,
## with an army group that started with someone -- the first Squad standing at that camp (the soldiers the battle fielded),
## else `NO_UNIT` (a militia-only fight, an onlooker's): no link.
func _oob_unit(battle: Dictionary, sides: Dictionary, camp: int) -> int:
	if bool(sides["onlooker"]):
		return HudArmyVocab.NO_UNIT
	var mine: Dictionary = sides["units"]
	var fielded_army := false
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		var kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
		if kind == HudBattleVocab.GROUP_UNIT and mine.has(int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))):
			return int(group[HudBattleVocab.GROUP_UNIT_ID_KEY])
		if kind == HudBattleVocab.GROUP_ARMY and float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)) > 0.0:
			fielded_army = true
	if fielded_army and bool(sides["camp_mine"]):
		var squads := ArmyTree.squads_of_band(_units, camp)
		if not squads.is_empty():
			return ArmyTree.id_of(squads[0])
	return HudArmyVocab.NO_UNIT

## **THE VIEWER'S SIDE OF A BATTLE**: the camp's name (`""` in the open), whether the camp is the viewer's, the militia it has
## set, whether the viewer is an ONLOOKER (neither the camp, a unit group nor the attacker is the viewer's) and the unit ids
## the one count reads as the "you" slot (`units`). For an onlooker the camp's side is that slot, and the two peoples are
## named. A battle the viewer is in reads exactly as before.
func _view(battle: Dictionary) -> Dictionary:
	var field := _is_field(battle)
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	var band := {} if field else _band_by_id(camp)
	var mine := _my_units()
	var out := {"camp_name": "" if field else _camp_name(camp, battle), "camp_mine": not band.is_empty(),
		"militia": int(band.get(HudBattleVocab.MILITIA_KEY, 0)), "onlooker": false, "units": mine,
		"people_camp": "", "people_attacker": ""}
	if battle.is_empty() or not _is_onlooker(battle, band, mine):
		return out
	out["onlooker"] = true
	out["camp_mine"] = not field
	out["units"] = _camp_side_units(battle, field)
	out["people_camp"] = _people_of_camp_side(battle, field, String(out["camp_name"]))
	out["people_attacker"] = _people_of_attacker(battle)
	return out

## Neither side is the viewer's: not its camp, not a unit group of it, not its attacker.
func _is_onlooker(battle: Dictionary, band: Dictionary, mine: Dictionary) -> bool:
	if not band.is_empty():
		return false
	if mine.has(int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))):
		return false
	if bool(battle.get(HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY, false)) \
			and int(battle.get(HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY, -1)) == HudConst.PLAYER_FACTION_ID:
		return false
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_UNIT \
				and mine.has(int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))):
			return false
	return true

## Whether a unit group stands on the camp's side of an onlooker's battle: its people is the camp's, or in the open it is
## not the attacker's (by people when the wire names one, else by the attacking unit).
func _on_camp_side(battle: Dictionary, group: Dictionary, field: bool) -> bool:
	var faction := int(group.get(HudBattleVocab.GROUP_UNIT_FACTION_KEY, -1))
	if not field:
		return bool(battle.get(HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY, false)) \
			and faction == int(battle.get(HudBattleVocab.BATTLE_CAMP_FACTION_KEY, -1))
	if bool(battle.get(HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY, false)):
		return faction != int(battle.get(HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY, -1))
	return int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0)) != int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))

func _camp_side_units(battle: Dictionary, field: bool) -> Dictionary:
	var out: Dictionary = {}
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_UNIT \
				and _on_camp_side(battle, group, field):
			out[int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))] = String(group.get(HudBattleVocab.GROUP_UNIT_NAME_KEY, ""))
	return out

## The people of the camp's side: the camp band's people at a camp (its name when the wire does not name the people), in the
## open the people of the side's units.
func _people_of_camp_side(battle: Dictionary, field: bool, camp_name: String) -> String:
	if not field:
		if bool(battle.get(HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY, false)):
			return FactionMark.faction_name(int(battle.get(HudBattleVocab.BATTLE_CAMP_FACTION_KEY, 0)))
		return camp_name if camp_name != "" else HudCampStoryVocab.ONLOOKER_PEOPLE_FALLBACK
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_UNIT \
				and _on_camp_side(battle, group, true) and group.has(HudBattleVocab.GROUP_UNIT_FACTION_KEY):
			return FactionMark.faction_name(int(group[HudBattleVocab.GROUP_UNIT_FACTION_KEY]))
	return HudCampStoryVocab.ONLOOKER_PEOPLE_FALLBACK

## The attacker's people; a pack (no people) is named for what it is.
func _people_of_attacker(battle: Dictionary) -> String:
	if bool(battle.get(HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY, false)):
		return FactionMark.faction_name(int(battle.get(HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY, 0)))
	var named := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	if named != "":
		return named
	var kind := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KEY, "")).capitalize()
	return kind if kind != "" else HudCampStoryVocab.ONLOOKER_PEOPLE_FALLBACK

## The player's close, or the loss of the battle: the panel goes and the same state is not asked again. `id` defaults to the
## battle the panel last showed.
func close_battle_panel(id: int = NO_BATTLE) -> void:
	var target := id if id != NO_BATTLE else _focus_id
	if target == NO_BATTLE or not _panels.has(target):
		return
	# Leaving through the stage runs `_on_stage_closed`, which is this method's end once the history is settled.
	if _stage.is_open(HudStageVocab.battle_surface(target)):
		_stage.close(HudStageVocab.battle_surface(target))
		return
	_finish_close(target)

## The stage put the battle panel away (Back on its leftmost tab, or its own ✕): the player's close.
func _on_stage_closed(id: int) -> void:
	_finish_close(id)

func _finish_close(id: int) -> void:
	_closed[id] = String(_keys.get(id, ""))
	_stage.withdraw(HudStageVocab.battle_surface(id))
	var panel: BattlePanel = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
	battle_panel_layout_changed.emit()
	battle_panel_closed.emit()
	_emit_rows()

## **THE WAY BACK**: bring battle `id` to the stage as it stands, its verdict showing -- the orb row or a click on the
## battlefield mark. Never replays. Answers whether there was a battle to show.
func reopen(id: int) -> bool:
	if not _battles.has(id):
		return false
	_closed.erase(id)
	_replayed[String(_keys.get(id, ""))] = true
	var panel: BattlePanel = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.skip_replay()
	_present(id)
	_stage.bring_forward(HudStageVocab.battle_surface(id))
	return true

## **THE ONE RULE FOR "THIS TURN"** (#975): whether battle `id` is still held -- a settled battle until the turn changes, an ongoing one
## while it lasts. The Militia card's loss line, the PEOPLE block's line and the orb's reason all show while this is true.
func holds(id: int) -> bool:
	return _battles.has(id)

func is_battle_open() -> bool:
	var panel := battle_panel()
	return panel != null and panel.is_open()

func battle_panel() -> BattlePanel:
	var panel: BattlePanel = _panels.get(_focus_id)
	return panel if panel != null and is_instance_valid(panel) else null

## The panel of battle `id`, `null` when it has none.
func panel_for(id: int) -> BattlePanel:
	var panel: BattlePanel = _panels.get(id)
	return panel if panel != null and is_instance_valid(panel) else null

func battle_ids() -> Array:
	return _battles.keys()

# ---- the battlefield: where each held battle is --------------------------------------------------------------------

## The hex of a battle, `(-1, -1)` when it is not known: the open's own tile, an onlooker's camp battle's wired camp hex,
## else the viewer's own camp band's.
func battle_tile(battle: Dictionary) -> Vector2i:
	if _is_field(battle):
		return Vector2i(int(battle.get(HudBattleVocab.BATTLE_FIELD_X_KEY, -1)), int(battle.get(HudBattleVocab.BATTLE_FIELD_Y_KEY, -1)))
	if bool(battle.get(HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY, false)):
		return Vector2i(int(battle.get(HudBattleVocab.BATTLE_CAMP_X_KEY, -1)), int(battle.get(HudBattleVocab.BATTLE_CAMP_Y_KEY, -1)))
	var band := _band_by_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID)))
	if not band.is_empty():
		return Vector2i(int(band.get("current_x", -1)), int(band.get("current_y", -1)))
	return Vector2i(-1, -1)

## `[{id, tile, state}]`, id order: every held battle whose hex is known, with how the map draws it (`mark_state`). **THE ONE LIST**
## the map's mark, the click cycle and the tile card's "Battle this turn" rows all read.
func battle_marks() -> Array:
	var marks: Array = []
	var ids := _battles.keys()
	ids.sort()
	for id in ids:
		var tile := battle_tile(_battles[id])
		if tile.x >= 0 and tile.y >= 0:
			marks.append({"id": int(id), "tile": tile, HudCampStoryVocab.BATTLE_STATE_KEY: mark_state(_battles[id])})
	return marks

## **HOW THE MAP DRAWS A BATTLE** (`HudCampStoryVocab.BATTLE_STATE_*`): another people's fight is WATCHING; a fight still on is
## FIGHTING; a settled one is HELD when the viewer's side held the camp or won the field (or both sides broke and it was spared)
## and FALLEN when the camp was taken or the field lost -- the same verdict the panel's overlay says (`HudCampStoryVocab.verdict`).
func mark_state(battle: Dictionary) -> String:
	var sides := _view(battle)
	if bool(sides["onlooker"]):
		return HudCampStoryVocab.BATTLE_STATE_WATCHING
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	if outcome == HudBattleVocab.OUTCOME_ONGOING:
		return HudCampStoryVocab.BATTLE_STATE_FIGHTING
	if outcome == HudBattleVocab.OUTCOME_SPARED:
		return HudCampStoryVocab.BATTLE_STATE_HELD
	var verdict := HudCampStoryVocab.verdict(battle, String(sides["camp_name"]), bool(sides["camp_mine"]),
		int(sides["militia"]), sides["units"])
	if bool(verdict["won"]):
		return HudCampStoryVocab.BATTLE_STATE_HELD
	# A pack that broke the viewer's line took nothing: the mark says so (amber), not that the camp fell.
	if outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN and HudCampStoryVocab.is_pack_attack(battle) \
			and bool(sides["camp_mine"]):
		return HudCampStoryVocab.BATTLE_STATE_LINE_BROKE
	return HudCampStoryVocab.BATTLE_STATE_FALLEN

## The held battles on `tile`, `[{id, title}]` in id order.
func battles_on_tile(tile: Vector2i) -> Array:
	var rows: Array = []
	for mark in battle_marks():
		if (mark as Dictionary)["tile"] == tile:
			rows.append({"id": int((mark as Dictionary)["id"]), "title": _title_of(int((mark as Dictionary)["id"]))})
	return rows

func _ensure_panel(id: int) -> BattlePanel:
	var held: BattlePanel = _panels.get(id)
	if held != null and is_instance_valid(held):
		return held
	var panel := BattlePanel.new()
	panel.centre_vertically = true
	_host.add_child(panel)
	panel.closed.connect(func() -> void: close_battle_panel(id))
	panel.order_requested.connect(func(group: String, order: String) -> void: _on_order_requested(id, group, order))
	panel.pursue_requested.connect(func(group: String, on: bool) -> void: _on_pursue_requested(id, group, on))
	panel.front_requested.connect(func(group: String, front: String) -> void: _on_front_requested(id, group, front))
	panel.militia_setting_requested.connect(func(band: int) -> void: militia_setting_requested.emit(band))
	panel.order_of_battle_requested.connect(func(unit: int) -> void: order_of_battle_requested.emit(unit))
	panel.victory_requested.connect(func(unit_id: int, order: String) -> void:
		victory_order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_VICTORY,
			HudArmyVocab.PAYLOAD_UNIT: unit_id, HudArmyVocab.PAYLOAD_VICTORY: order}))
	_panels[id] = panel
	return panel

## A battle is gone (it vanished unsettled, or its mark has gone): its panel and every record of it.
func _forget(id: int, keep_asked: bool = false) -> void:
	_stage.withdraw(HudStageVocab.battle_surface(id))
	var panel: BattlePanel = _panels.get(id)
	if panel != null and is_instance_valid(panel):
		panel.dismiss()
		panel.queue_free()
	_panels.erase(id)
	_battles.erase(id)
	_keys.erase(id)
	_closed.erase(id)
	_seen_turn.erase(id)
	# Only the turn change keeps the memory: it may drop a battle whose occupation row the frame re-sends.
	if not keep_asked:
		_asked.erase(id)
	var was_focus := id == _focus_id
	if was_focus:
		_focus_id = NO_BATTLE
	battle_panel_layout_changed.emit()
	if was_focus:
		battle_panel_closed.emit()

# ---- the way back: the turn orb's rows ---------------------------------------------------------------------------

## A row for every battle of the viewer's own seen this turn that is not on the stage or waiting for it (an onlooker's is not a row).
func _emit_rows() -> void:
	var rows: Array = []
	for id in _battles.keys():
		if int(_seen_turn.get(id, -1)) != _turn:
			continue
		var surface := HudStageVocab.battle_surface(int(id))
		if _stage.is_open(surface) or _stage.is_waiting(surface):
			continue
		var battle: Dictionary = _battles[id]
		var sides := _view(battle)
		# Other peoples' fights are marks on the map and tile-card entries, never a turn-orb row.
		if bool(sides["onlooker"]):
			continue
		var verdict := HudCampStoryVocab.verdict(battle, String(sides["camp_name"]), bool(sides["camp_mine"]),
			int(sides["militia"]), sides["units"])
		rows.append({
			"kind": HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_BATTLE),
			"label": _title_of(int(id)),
			"detail": String(verdict["head"]),
			HudAttentionVocab.ATTENTION_PANEL_SUBJECT: int(id),
			ROW_REOPEN_KEY: true,
		})
	var marks := battle_marks()
	if marks != _last_marks:
		_last_marks = marks
		battle_marks_changed.emit(marks)
	if rows == _last_rows:
		return
	_last_rows = rows
	battle_rows_changed.emit(rows)

# ---- orders --------------------------------------------------------------------------------------------------------

## `{unit id: name}` for the viewer's own units.
func _my_units() -> Dictionary:
	var out: Dictionary = {}
	for unit_variant in _units:
		var unit: Dictionary = unit_variant
		out[int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))] = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return out

## The camp's name: the viewer's own band by name, else the band an own unit marched on (the unit
## records the name it was sent against), else the roster's name for a band the people knows.
func _camp_name(camp: int, battle: Dictionary = {}) -> String:
	if _band_labor != null:
		var label := _band_labor.host_label_for_id(camp)
		if label != "":
			return label
	for unit_variant in _units:
		var unit: Dictionary = unit_variant
		if int(unit.get(HudArmyVocab.UNIT_TARGET_BAND_KEY, HudConst.NO_BAND_ID)) == camp \
				and String(unit.get(HudArmyVocab.UNIT_TARGET_NAME_KEY, "")) != "":
			return String(unit[HudArmyVocab.UNIT_TARGET_NAME_KEY])
	var wired := String(battle.get(HudBattleVocab.BATTLE_CAMP_NAME_KEY, ""))
	return wired if wired != "" else HudBattleVocab.BATTLE_CAMP_FALLBACK_FORMAT % camp

func _on_order_requested(id: int, group: String, order: String) -> void:
	var payload := _command_payload(id, group)
	if payload.is_empty():
		return
	payload["order"] = order
	battle_order_requested.emit(payload)

## The pursue mark toggles the group's pursuit. The verb requires an order, so the group's current one
## rides along unchanged.
func _on_pursue_requested(id: int, group: String, on: bool) -> void:
	var payload := _command_payload(id, group)
	if payload.is_empty():
		return
	payload["order"] = String(_group_of(id, group).get(HudBattleVocab.GROUP_ORDER_KEY, HudBattleVocab.ORDER_HOLD))
	payload["pursue"] = on
	battle_order_requested.emit(payload)

## A front pick re-ranks the group's fighters. The verb requires an order, so the group's current one
## rides along unchanged.
func _on_front_requested(id: int, group: String, front: String) -> void:
	var payload := _command_payload(id, group)
	if payload.is_empty():
		return
	payload["order"] = String(_group_of(id, group).get(HudBattleVocab.GROUP_ORDER_KEY, HudBattleVocab.ORDER_HOLD))
	payload["front"] = front
	battle_order_requested.emit(payload)

## The live battle group of a unit, for the order of battle's "In this battle" block: `{id, group}` (the battle's id and
## its `unit_<id>` group), or `{}` when the unit is in no unsettled battle held here.
func battle_group_of_unit(unit_id: int) -> Dictionary:
	var key := HudBattleVocab.UNIT_GROUP_KEY_FORMAT % unit_id
	for id in _battles.keys():
		var battle: Dictionary = _battles[id]
		if _is_settled(battle):
			continue
		var group := _group_of(int(id), key)
		if not group.is_empty():
			return {"id": int(id), "group": group}
	return {}

## The order of battle's presses, routed through the functions the panel's buttons used so the payload is the same:
## `fields` is `{order}`, `{pursue}` or `{front}` (one key, as the panel emitted them), `group_key` a `unit_<id>` key.
func order_group(battle_id: int, group_key: String, fields: Dictionary) -> void:
	if fields.has(FIELD_ORDER):
		_on_order_requested(battle_id, group_key, String(fields[FIELD_ORDER]))
	elif fields.has(FIELD_PURSUE):
		_on_pursue_requested(battle_id, group_key, bool(fields[FIELD_PURSUE]))
	elif fields.has(FIELD_FRONT):
		_on_front_requested(battle_id, group_key, String(fields[FIELD_FRONT]))

func _is_field(battle: Dictionary) -> bool:
	return String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD

func _group_of(id: int, key: String) -> Dictionary:
	var battle: Dictionary = _battles.get(id, {})
	for group in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		if HudBattleVocab.group_key(group) == key:
			return group
	return {}

func _command_payload(id: int, group: String) -> Dictionary:
	if not _battles.has(id):
		return {}
	var battle: Dictionary = _battles[id]
	if bool(_view(battle)["onlooker"]):
		return {}
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	if _is_field(battle):
		# No camp: the verb still names a band that exists, so it names the ordered unit's own band.
		var unit_id := HudBattleVocab.unit_of_key(group) if HudBattleVocab.is_unit_key(group) else HudArmyVocab.NO_UNIT
		camp = ArmyTree.band_of(ArmyTree.index(_units), unit_id)
	var band := _band_by_id(camp)
	var payload := {
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": camp,
		"group": group,
	}
	if HudBattleVocab.is_unit_key(group):
		payload["group"] = HudBattleVocab.GROUP_UNIT
		payload["unit_id"] = HudBattleVocab.unit_of_key(group)
	return payload

# ---- shared ------------------------------------------------------------------------------------------------------

## A world boundary: nothing of the old world's battles survives.
func reset_world_state() -> void:
	for id in _battles.keys():
		_forget(int(id))
	for id in _panels.keys():
		_forget(int(id))
	_battles.clear()
	_keys.clear()
	_closed.clear()
	_seen_turn.clear()
	_replayed.clear()
	_asked.clear()
	_occupations = []
	_focus_id = NO_BATTLE
	_emit_rows()

func _band_by_id(band_id: int) -> Dictionary:
	if _band_labor == null:
		return {}
	for band in _band_labor.player_bands():
		if int((band as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return band
	return {}
