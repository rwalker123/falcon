class_name CampStoryController
extends RefCounted

## **THE CAMP-UNDER-ATTACK STORY** (`docs/plan_battles.md`, "Camp under attack"): the controller that turns the snapshot's
## sighted armies, order of battle, battles and occupations into the surfaces the player answers on -- the warning, the
## gates, the battle replay and the aftermath -- and the map's reach ring, arrow, flag and battlefield mark.
##
## Built on the `BattleController` idiom: `HudLayer` holds one as `_camp_story`, hands it the shared
## `HudBandLaborState` by reference, a HOST `Node` and the floating room, keeps thin delegators for the entry points
## `Main` reaches by name, and RELAYS this controller's signals onto its own so `Main` can spell the commands. It owns
## no game state: everything it shows is read off the sections it is handed, and the only things it remembers are the
## viewer's own session choices (armies waved off, the answer picked at the gates, which fights were already replayed).
##
## **WHAT EACH ANSWER SENDS**: ready the militia and call up the militia send `warrior_settings ... militia=all`;
## send the guard out is the existing `unit_attack` for the Home guard; follow is `send_expedition ... follow <unit>`;
## move the band away opens the existing move targeting. Hold and "they mean no harm" send nothing.

signal warrior_settings_requested(payload: Dictionary)
signal send_expedition_requested(payload: Dictionary)
signal unit_order_requested(payload: Dictionary)
signal move_band_requested(band: Dictionary)
signal home_guard_requested(band_id: int)
## A replay or the gates card came up or went: the narrative fork holds while either is up.
signal busy_changed(busy: bool)
## The aftermath card opened: `Hud` closes a lingering battle panel (the two share the floating room's top).
signal aftermath_opened
## The End-turn control's caption: "End turn · battle at <camp>", or `""` when no camp has an army at its gates.
signal end_turn_caption_changed(text: String)
## The map's reach rings, arrows, flags and battlefield marks changed.
signal map_story_changed(story: Dictionary)

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _room_bounds: Control = null

var _sighted: Array = []
var _units: Array = []
var _battles: Array = []
var _occupations: Array = []
var _turn := 0
## Armies the player waved off, scouted, and the answer picked at each camp's gates -- the session's own choices.
var _ignored: Dictionary = {}
var _scouted: Dictionary = {}
var _choices: Dictionary = {}
## Replays already played (`<battle id>:<rounds>`), so a re-sent frame does not replay.
var _replayed: Dictionary = {}
## `{band id: morale}` before and after the turn changed, for the aftermath's morale line.
var _morale_now: Dictionary = {}
var _morale_prev: Dictionary = {}
var _morale_turn := -1
## Battle hexes marked for `BATTLEFIELD_MARK_TURNS`: `{battle id: {tile, turn}}`.
var _battlefields: Dictionary = {}

var _threat_card: CampThreatCard = null
var _replay: BattleReplayOverlay = null
var _aftermath: CampAftermathCard = null
var _caption := ""
var _busy := false
var _pending_aftermath: Dictionary = {}

func setup(host: Node, band_labor: HudBandLaborState, room_bounds: Control = null) -> void:
	_host = host
	_band_labor = band_labor
	_room_bounds = room_bounds

# ---- the inputs (whole-section replaces) ----------------------------------------------------------------------------

func update_sighted(list: Variant) -> void:
	if list is Array:
		_sighted = list
		refresh()

func update_army(list: Variant) -> void:
	if list is Array:
		_units = list
		refresh()

func update_occupations(list: Variant) -> void:
	if list is Array:
		_occupations = list
		_emit_map()

func occupations() -> Array:
	return _occupations

## The occupation of one of the viewer's camps, `{}` when it is not held.
func occupation_of(band_id: int) -> Dictionary:
	for variant in _occupations:
		if int((variant as Dictionary).get(HudCampStoryVocab.OCCUPATION_BAND_KEY, 0)) == band_id:
			return variant
	return {}

func set_turn(turn: int) -> void:
	_turn = turn
	_expire_battlefields()
	refresh()

## The band roster changed: note each camp's morale once per turn, so the aftermath can say where it was.
func note_bands() -> void:
	var turn := _band_labor.current_turn() if _band_labor != null else _turn
	if turn != _morale_turn:
		_morale_prev = _morale_now.duplicate()
		_morale_turn = turn
	for variant in _bands():
		var band: Dictionary = variant
		_morale_now[int(band.get("band_id", 0))] = float(band.get(HudCampStoryVocab.BAND_MORALE_KEY, 0.0))
	refresh()

## The snapshot's battles, whole. A battle that carries this turn's rounds is replayed once.
func update_battles(list: Variant) -> void:
	if not (list is Array):
		return
	_battles = list
	for variant in _battles:
		var battle: Dictionary = variant
		_mark_battlefield(battle)
		var log: Array = battle.get(HudCampStoryVocab.BATTLE_ROUND_LOG_KEY, [])
		var settled := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, "")) != ""
		var key := "%d:%d" % [int(battle.get(HudBattleVocab.BATTLE_ID_KEY, 0)),
			int(battle.get(HudBattleVocab.BATTLE_ROUNDS_KEY, 0))]
		if _replayed.has(key) or (log.is_empty() and not settled):
			continue
		_replayed[key] = true
		if log.is_empty():
			_show_aftermath(battle)
		else:
			_play_replay(battle)
	_emit_map()

# ---- the threat cards ---------------------------------------------------------------------------------------------

func _bands() -> Array:
	return _band_labor.player_bands() if _band_labor != null else []

func _band_by_id(band_id: int) -> Dictionary:
	for variant in _bands():
		if int((variant as Dictionary).get("band_id", 0)) == band_id:
			return variant
	return {}

## The camp the gates card is about, with its army: `{army, band}` or `{}`.
func gates_subject() -> Dictionary:
	for army in HudCampStoryVocab.gates_armies(_sighted):
		var band := HudCampStoryVocab.camp_near(army, _bands())
		if not band.is_empty():
			return {"army": army, "band": band}
	return {}

## The sighted army the warning is about, with the camp it heads for: `{army, band}` or `{}`.
func warning_subject() -> Dictionary:
	var best: Dictionary = {}
	for army in HudCampStoryVocab.closing_armies(_sighted, _ignored):
		var band := _band_by_id(int(army.get(HudCampStoryVocab.SIGHTED_TOWARD_BAND_KEY, 0)))
		if band.is_empty():
			continue
		if best.is_empty() or int(army.get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0)) \
				< int(best["army"].get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0)):
			best = {"army": army, "band": band}
	return best

func refresh() -> void:
	var gates := gates_subject()
	if not gates.is_empty():
		_show_threat(_gates_model(gates["army"], gates["band"]))
	else:
		var warning := warning_subject()
		if warning.is_empty():
			_hide_threat()
		else:
			_show_threat(_warning_model(warning["army"], warning["band"]))
	_sync_caption(gates)
	_sync_busy()
	_emit_map()

func _call_word(band: Dictionary) -> String:
	return String(band.get(HudBattleVocab.MILITIA_CALL_KEY, HudBattleVocab.MILITIA_CALL_NONE))

func _home_warriors(band: Dictionary) -> int:
	var home := ArmyTree.home_unit(_units, int(band.get("band_id", 0)))
	return int(home.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))

func _workers(band: Dictionary) -> int:
	return maxi(int(band.get(HudCampStoryVocab.BAND_WORKING_AGE_KEY, 0)) - _home_warriors(band), 0)

func _warning_model(army: Dictionary, band: Dictionary) -> Dictionary:
	var camp := String(army.get(HudCampStoryVocab.SIGHTED_TOWARD_NAME_KEY, ""))
	var away := int(army.get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0))
	var turns := int(army.get(HudCampStoryVocab.SIGHTED_TURNS_TO_REACH_KEY, 0))
	var unit_name := String(army.get("unit_name", ""))
	var size := int(army.get("size", 0))
	var reach := HudCampStoryVocab.SAW_REACH_NEXT if turns <= 1 \
		else HudCampStoryVocab.SAW_REACH_FORMAT % turns
	var unit := int(army.get("unit", 0))
	var call_word := _call_word(band)
	var odds := HudCampStoryVocab.odds(HudCampStoryVocab.CHOICE_HOLD, _home_warriors(band), _workers(band), size, call_word)
	var militia_label := String(HudCampStoryVocab.MILITIA_CALL_WORDS.get(call_word, call_word.capitalize()))
	return {
		CampThreatCard.M_MODE: CampThreatCard.MODE_WARNING,
		CampThreatCard.M_HEADLINE: (HudCampStoryVocab.WARNING_HEADLINE_FORMAT % [_with_people(army, unit_name), away, camp])
			if away > 1 else (HudCampStoryVocab.WARNING_HEADLINE_ADJACENT_FORMAT % [_with_people(army, unit_name), camp]),
		CampThreatCard.M_SAW: HudCampStoryVocab.SAW_FORMAT % [size, camp, reach],
		CampThreatCard.M_ODDS: odds,
		CampThreatCard.M_THEM_TEXT: HudCampStoryVocab.ODDS_THEM_FORMAT % size,
		CampThreatCard.M_MILITIA_DONE: call_word == HudBattleVocab.MILITIA_CALL_ALL,
		CampThreatCard.M_READY_LABEL: HudCampStoryVocab.READY_MILITIA_FORMAT % militia_label,
		CampThreatCard.M_SCOUTS_DONE: _scouted.has(unit),
		CampThreatCard.M_SCOUTS_FREE: _idle_of(band) > 0,
		CampThreatCard.M_IGNORED: _ignored.has(unit),
	}

func _with_people(army: Dictionary, unit_name: String) -> String:
	return unit_name if unit_name != "" else String(army.get("people_name", ""))

func _gates_model(army: Dictionary, band: Dictionary) -> Dictionary:
	var band_id := int(band.get("band_id", 0))
	var call_word := _call_word(band)
	var choice := String(_choices.get(band_id, HudCampStoryVocab.CHOICE_HOLD))
	var size := int(army.get("size", 0))
	var warriors := _home_warriors(band)
	var effective := choice
	if choice == HudCampStoryVocab.CHOICE_HOLD and call_word == HudBattleVocab.MILITIA_CALL_ALL:
		effective = HudCampStoryVocab.CHOICE_MILITIA
	var subs: Dictionary = HudCampStoryVocab.CHOICE_SUBS.duplicate()
	subs[HudCampStoryVocab.CHOICE_HOLD] = String(subs[HudCampStoryVocab.CHOICE_HOLD]) % warriors
	return {
		CampThreatCard.M_MODE: CampThreatCard.MODE_GATES,
		CampThreatCard.M_HEADLINE: HudCampStoryVocab.GATES_HEADLINE_FORMAT % [String(army.get("people_name", "")),
			String(army.get("unit_name", "")), HudFormat.band_name(band)] if String(army.get("people_name", "")) != "" \
			else HudCampStoryVocab.GATES_HEADLINE_NO_PEOPLE_FORMAT % [String(army.get("unit_name", "")),
				HudFormat.band_name(band)],
		CampThreatCard.M_SUB: HudCampStoryVocab.GATES_SUB_IGNORED if _ignored.has(int(army.get("unit", 0)))
			else HudCampStoryVocab.GATES_SUB,
		CampThreatCard.M_CHOICE: effective,
		CampThreatCard.M_CHOICE_SUBS: subs,
		CampThreatCard.M_ODDS: HudCampStoryVocab.odds(effective, warriors, _workers(band), size, call_word),
		CampThreatCard.M_THEM_TEXT: HudCampStoryVocab.ODDS_THEM_FORMAT % size,
	}

func _idle_of(band: Dictionary) -> int:
	return _band_labor.effective_idle(band) if _band_labor != null else 0

func _show_threat(model: Dictionary) -> void:
	if _host == null:
		return
	if _threat_card == null or not is_instance_valid(_threat_card):
		_threat_card = CampThreatCard.new()
		_threat_card.ready_militia_requested.connect(_on_ready_militia)
		_threat_card.scouts_requested.connect(_on_scouts)
		_threat_card.ignore_requested.connect(_on_ignore)
		_threat_card.choice_picked.connect(_on_choice)
		_host.add_child(_threat_card)
	_threat_card.render(model)
	_threat_card.visible = true
	_place(_threat_card)

func _hide_threat() -> void:
	if _threat_card != null and is_instance_valid(_threat_card):
		_threat_card.visible = false

func threat_card() -> CampThreatCard:
	return _threat_card if _threat_card != null and is_instance_valid(_threat_card) and _threat_card.visible else null

## Centre a card under the top of the floating room (below the event bar).
func _place(card: Control) -> void:
	card.reset_size()
	var room := _room_bounds.get_global_rect() if _room_bounds != null else _host.get_viewport().get_visible_rect() \
		if _host != null else Rect2()
	card.position = Vector2(room.position.x + (room.size.x - card.size.x) * 0.5,
		room.position.y + HudCampStoryVocab.CARD_TOP_MARGIN)
	card.z_index = HudCampStoryVocab.CHIP_Z - 1

# ---- the answers -------------------------------------------------------------------------------------------------

func _camp_for_actions() -> Dictionary:
	var gates := gates_subject()
	if not gates.is_empty():
		return gates
	return warning_subject()

func _set_militia_all(band: Dictionary) -> void:
	warrior_settings_requested.emit({"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", 0)), "militia": HudBattleVocab.MILITIA_CALL_ALL})

func _on_ready_militia() -> void:
	var subject := _camp_for_actions()
	if not subject.is_empty():
		_set_militia_all(subject["band"])

func _on_scouts() -> void:
	var subject := warning_subject()
	if subject.is_empty():
		return
	var army: Dictionary = subject["army"]
	var band: Dictionary = subject["band"]
	if _idle_of(band) <= 0:
		return
	_scouted[int(army.get("unit", 0))] = true
	send_expedition_requested.emit({
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", 0)),
		"party_workers": HudConst.WORKER_STEP,
		"x": int(army.get("x", 0)), "y": int(army.get("y", 0)),
		"follow_unit": int(army.get("unit", 0)),
	})
	refresh()

func _on_ignore() -> void:
	var subject := warning_subject()
	if subject.is_empty():
		return
	_ignored[int((subject["army"] as Dictionary).get("unit", 0))] = true
	refresh()

func _on_choice(choice: String) -> void:
	var gates := gates_subject()
	if gates.is_empty():
		return
	var band: Dictionary = gates["band"]
	var army: Dictionary = gates["army"]
	_choices[int(band.get("band_id", 0))] = choice
	match choice:
		HudCampStoryVocab.CHOICE_MILITIA:
			_set_militia_all(band)
		HudCampStoryVocab.CHOICE_SALLY:
			var home := ArmyTree.home_unit(_units, int(band.get("band_id", 0)))
			if not home.is_empty():
				unit_order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK,
					HudArmyVocab.PAYLOAD_UNIT: int(home.get(HudArmyVocab.UNIT_ID_KEY, 0)),
					HudArmyVocab.PAYLOAD_ENEMY: int(army.get("unit", 0)), "faction": HudConst.PLAYER_FACTION_ID})
		HudCampStoryVocab.CHOICE_MOVE:
			move_band_requested.emit(band)
	refresh()

# ---- the end-turn caption and the fire's hold ---------------------------------------------------------------------

func end_turn_caption() -> String:
	return _caption

func _sync_caption(gates: Dictionary) -> void:
	var text := ""
	if not gates.is_empty():
		text = HudCampStoryVocab.END_TURN_BATTLE_FORMAT % HudFormat.band_name(gates["band"])
	if text != _caption:
		_caption = text
		end_turn_caption_changed.emit(text)

## Whether a story card is up that holds the narrative fork: the warning or gates card, the replay or the aftermath.
func is_busy() -> bool:
	return (_threat_card != null and is_instance_valid(_threat_card) and _threat_card.visible) \
		or (_replay != null and is_instance_valid(_replay) and _replay.visible) \
		or (_aftermath != null and is_instance_valid(_aftermath) and _aftermath.visible) \
		or _caption != ""

func _sync_busy() -> void:
	var busy := is_busy()
	if busy != _busy:
		_busy = busy
		busy_changed.emit(busy)

# ---- the replay and the aftermath -------------------------------------------------------------------------------

func replay_overlay() -> BattleReplayOverlay:
	return _replay if _replay != null and is_instance_valid(_replay) and _replay.visible else null

func aftermath_card() -> CampAftermathCard:
	return _aftermath if _aftermath != null and is_instance_valid(_aftermath) and _aftermath.visible else null

func _my_units() -> Dictionary:
	var out: Dictionary = {}
	for variant in _units:
		var unit: Dictionary = variant
		out[int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))] = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return out

func _is_field(battle: Dictionary) -> bool:
	return String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD

## `{camp_name, camp_mine, call_word}` for a battle: the camp's name (`""` in the open) and whether it is the viewer's.
func _camp_of(battle: Dictionary) -> Dictionary:
	if _is_field(battle):
		return {"camp_name": "", "camp_mine": false, "call_word": HudBattleVocab.MILITIA_CALL_NONE}
	var band := _band_by_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0)))
	if not band.is_empty():
		return {"camp_name": HudFormat.band_name(band), "camp_mine": true, "call_word": _call_word(band)}
	var label := _band_labor.host_label_for_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))) \
		if _band_labor != null else ""
	if label == "":
		label = HudBattleVocab.BATTLE_CAMP_FALLBACK_FORMAT % int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))
	return {"camp_name": label, "camp_mine": false, "call_word": HudBattleVocab.MILITIA_CALL_NONE}

func battle_story(battle: Dictionary) -> Dictionary:
	var camp := _camp_of(battle)
	var my_units := _my_units()
	return {
		"camp": camp,
		"verdict": HudCampStoryVocab.verdict(battle, String(camp["camp_name"]), bool(camp["camp_mine"]),
			String(camp["call_word"]), my_units),
		"frames": HudCampStoryVocab.replay_frames(battle, bool(camp["camp_mine"]), my_units),
		"cost": HudCampStoryVocab.cost(battle, bool(camp["camp_mine"]), my_units),
	}

func _play_replay(battle: Dictionary) -> void:
	if _host == null:
		return
	var story := battle_story(battle)
	var camp: Dictionary = story["camp"]
	if _replay == null or not is_instance_valid(_replay):
		_replay = BattleReplayOverlay.new()
		_replay.cost_requested.connect(_on_cost_requested)
		_host.add_child(_replay)
	var title := HudCampStoryVocab.REPLAY_TITLE_FORMAT % String(camp["camp_name"]).to_upper() \
		if String(camp["camp_name"]) != "" else HudCampStoryVocab.REPLAY_TITLE_FIELD
	var you_name := HudCampStoryVocab.REPLAY_YOU_FALLBACK
	var them_name := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, "")) \
		if bool(camp["camp_mine"]) else HudCampStoryVocab.REPLAY_THEM_FALLBACK
	if bool(camp["camp_mine"]):
		you_name = String(camp["camp_name"])
	if them_name == "":
		them_name = HudCampStoryVocab.REPLAY_THEM_FALLBACK
	_pending_aftermath = battle
	_replay.visible = true
	_replay.play({
		BattleReplayOverlay.M_TITLE: title, BattleReplayOverlay.M_YOU_NAME: you_name,
		BattleReplayOverlay.M_THEM_NAME: them_name, BattleReplayOverlay.M_FRAMES: story["frames"],
		BattleReplayOverlay.M_VERDICT: story["verdict"],
	})
	_sync_busy()

func _on_cost_requested() -> void:
	if _replay != null and is_instance_valid(_replay):
		_replay.visible = false
	var battle := _pending_aftermath
	_pending_aftermath = {}
	if not battle.is_empty():
		_show_aftermath(battle)
	_sync_busy()

## The aftermath's lines for a battle: the cost, who holds the camp, and the morale it moved.
func aftermath_model(battle: Dictionary) -> Dictionary:
	var story := battle_story(battle)
	var camp: Dictionary = story["camp"]
	var verdict: Dictionary = story["verdict"]
	var cost: Dictionary = story["cost"]
	var lines: Array = []
	if int(cost["yours"]) + int(cost["theirs"]) > 0:
		lines.append(HudCampStoryVocab.AFTERMATH_COST_FORMAT % [cost["yours"], cost["theirs"]])
	else:
		lines.append(HudCampStoryVocab.AFTERMATH_COST_NONE)
	var attacker := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	var outcome := String(verdict["outcome"])
	if bool(camp["camp_mine"]) and attacker != "":
		if outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN:
			lines.append(HudCampStoryVocab.AFTERMATH_TAKEN_FORMAT % attacker)
		elif outcome == HudBattleVocab.OUTCOME_CAMP_HELD:
			lines.append(HudCampStoryVocab.AFTERMATH_HELD_FORMAT % attacker)
	var band_id := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))
	if _morale_prev.has(band_id) and _morale_now.has(band_id) \
			and not is_equal_approx(float(_morale_prev[band_id]), float(_morale_now[band_id])):
		lines.append(HudCampStoryVocab.AFTERMATH_MORALE_FORMAT % [
			roundi(float(_morale_prev[band_id]) * HudCampStoryVocab.GATES_STATUS_PERCENT),
			roundi(float(_morale_now[band_id]) * HudCampStoryVocab.GATES_STATUS_PERCENT)])
	return {CampAftermathCard.M_HEAD: String(verdict["head"]), CampAftermathCard.M_COLOR: verdict["color"],
		CampAftermathCard.M_LINES: lines}

func _show_aftermath(battle: Dictionary) -> void:
	if _host == null:
		return
	if _aftermath == null or not is_instance_valid(_aftermath):
		_aftermath = CampAftermathCard.new()
		_aftermath.dismissed.connect(func() -> void:
			_aftermath.visible = false
			_sync_busy())
		_host.add_child(_aftermath)
	_aftermath.render(aftermath_model(battle))
	_aftermath.visible = true
	_place(_aftermath)
	aftermath_opened.emit()
	_sync_busy()

# ---- the map ---------------------------------------------------------------------------------------------------------

func _mark_battlefield(battle: Dictionary) -> void:
	var id := int(battle.get(HudBattleVocab.BATTLE_ID_KEY, 0))
	if _battlefields.has(id):
		_battlefields[id]["turn"] = _turn
		return
	var tile := Vector2i(-1, -1)
	if _is_field(battle):
		tile = Vector2i(int(battle.get(HudBattleVocab.BATTLE_FIELD_X_KEY, 0)),
			int(battle.get(HudBattleVocab.BATTLE_FIELD_Y_KEY, 0)))
	else:
		var band := _band_by_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0)))
		if not band.is_empty():
			tile = Vector2i(int(band.get("current_x", -1)), int(band.get("current_y", -1)))
	if tile.x >= 0:
		_battlefields[id] = {"tile": tile, "turn": _turn}

func _expire_battlefields() -> void:
	for id in _battlefields.keys():
		if _turn - int(_battlefields[id]["turn"]) > HudCampStoryVocab.BATTLEFIELD_MARK_TURNS:
			_battlefields.erase(id)

## What the map draws: `{closing: [{from, to}], gates: [{from, to}], occupied: [tile], battlefields: [tile]}`.
func map_story() -> Dictionary:
	var closing: Array = []
	for army in HudCampStoryVocab.closing_armies(_sighted, _ignored):
		var band := _band_by_id(int(army.get(HudCampStoryVocab.SIGHTED_TOWARD_BAND_KEY, 0)))
		if band.is_empty():
			continue
		closing.append({"from": Vector2i(int(army.get("x", 0)), int(army.get("y", 0))),
			"to": Vector2i(int(band.get("current_x", 0)), int(band.get("current_y", 0)))})
	var occupied: Array = []
	for variant in _occupations:
		var band := _band_by_id(int((variant as Dictionary).get(HudCampStoryVocab.OCCUPATION_BAND_KEY, 0)))
		if not band.is_empty():
			occupied.append(Vector2i(int(band.get("current_x", 0)), int(band.get("current_y", 0))))
	var fields: Array = []
	for id in _battlefields:
		var entry: Dictionary = _battlefields[id]
		fields.append({"tile": entry["tile"],
			"turns_left": HudCampStoryVocab.BATTLEFIELD_MARK_TURNS - (_turn - int(entry["turn"]))})
	return {"closing": closing, "occupied": occupied, "battlefields": fields}

func _emit_map() -> void:
	map_story_changed.emit(map_story())

# ---- a world boundary --------------------------------------------------------------------------------------------

func reset_world_state() -> void:
	_sighted = []
	_units = []
	_battles = []
	_occupations = []
	_ignored.clear()
	_scouted.clear()
	_choices.clear()
	_replayed.clear()
	_morale_now.clear()
	_morale_prev.clear()
	_morale_turn = -1
	_battlefields.clear()
	_pending_aftermath = {}
	for node in [_threat_card, _replay, _aftermath]:
		if node != null and is_instance_valid(node):
			node.visible = false
	_sync_caption({})
	_sync_busy()
	_emit_map()
