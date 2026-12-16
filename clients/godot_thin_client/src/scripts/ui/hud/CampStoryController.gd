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
## **WHAT EACH ANSWER SENDS**: the militia answers by the count the band set, so there is no militia answer;
## send the Squad out is the existing `unit_attack` for the camp's Squads; follow is `send_expedition ... follow <unit>`;
## move the band away opens the existing move targeting. Hold and "they mean no harm" send nothing.
##
## **AN ANSWER IS AN ORDER, AND IT CAN BE CHANGED UNTIL THE TURN ENDS** (`docs/plan_panel_stage.md`): the cards are stage
## QUESTIONS (they wait behind a busy stage as orb rows), an answered card leaves the stage for an answered row, and a
## new pick first CANCELS the previous answer's order -- recall the Squads, recall the recon party, cancel the move,
## warn about the army again -- then sends its own.

signal send_expedition_requested(payload: Dictionary)
signal unit_order_requested(payload: Dictionary)
signal move_band_requested(band: Dictionary)
## A recon party the player sent is called back because they changed their answer: `{faction, expedition_band_id}`
## (relayed onto the Band panel's `recall_expedition_requested`, the same `recall_expedition` command).
signal recall_expedition_requested(payload: Dictionary)
## A band's move order is cancelled because they changed their answer: the band, relayed onto the HUD's
## `cancel_order_requested` with the `travel` scope (`cancel_order <faction> <band> travel`).
signal cancel_travel_requested(band: Dictionary)
## The player's own force at a camp is opened in the order of battle, on this unit (`Hud` relays it).
signal own_force_requested(unit_id: int)
## "Call for help →" on a threat card: the order of battle opens in help mode for `{band_id, camp, army, turns}`
## (`turns` = the army's turns to the camp, 0 at the gates). It answers nothing.
signal help_requested(request: Dictionary)
## The camps with an army at their gates and no answer yet, `[{label, detail, subject}]`: the turn orb holds End Turn
## on each (the Telling fork's mechanism), whether or not the card is on the stage.
signal unanswered_gates_changed(rows: Array)
## The armed Move-band pick (the answer was picked, the destination not yet) comes down.
signal cancel_move_requested
## The answered rows changed: `[{kind, label, detail, panel_subject}]` for the turn orb (not counted, not blocking).
signal answers_changed(rows: Array)
## The End-turn control's caption: "End turn · battle at <camp>", or `""` when no camp has an army at its gates.
signal end_turn_caption_changed(text: String)
## The map's reach rings, arrows, flags and battlefield marks changed.
signal map_story_changed(story: Dictionary)
## "See their army ›" on either card: the sighted entry whose enemy-army card the HUD opens.
signal see_army_requested(army: Dictionary)

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _stage: StageController = null

var _sighted: Array = []
var _units: Array = []
var _battles: Array = []
var _occupations: Array = []
var _turn := 0
## Armies the player waved off, scouted, and the answer picked at each camp's gates -- the session's own choices.
var _ignored: Dictionary = {}
var _scouted: Dictionary = {}
var _choices: Dictionary = {}
## Every enemy army unit that has fought a camp battle, with the camp band it fought at: `{unit id: {band id: true}}`.
## The warning ends for an army at the camp it fought at. A world reset clears it; a turn change does not.
var _fought: Dictionary = {}
## The stage surface the threat card is showing (`ID_CAMP_WARNING` / `ID_CAMP_GATES`), for its ✕.
var _threat_id := ""
var _unanswered_gates: Array = []
## Set only while `note_bands` refreshes: a recon answer is judged against a roster that has caught up with the turn.
var _parties_fresh := false
## **THE ANSWERS, AND THE ORDERS THEY SENT** (`docs/plan_panel_stage.md`): `{surface id: {subject, choice, detail,
## army?}}`. An answered card leaves the stage and is an answered row in the orb until the turn changes; `Change ▸`
## reopens it (`_reopened`), and a new pick CANCELS the previous answer's order before it sends its own.
var _answers: Dictionary = {}
## The surface being CHANGED -> the subject (army unit id for the warning, band id for the gates) its card is reopened
## for. One card is on the stage at a time; which army it shows is this, else the nearest army with no answer.
var _reopened: Dictionary = {}
## Battles whose replay waits for the one playing, and aftermaths waiting for the card on the stage.
var _replay_queue: Array = []
var _aftermath_queue: Array = []
var _replay_active := false
## The Squads sent out at each camp's gates this turn, `{band id: [unit id]}` -- what "send the Squad out" is recalled by.
var _sallied: Dictionary = {}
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
var _pending_aftermath: Dictionary = {}

func setup(host: Node, band_labor: HudBandLaborState, stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage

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
	if turn != _turn:
		# The turn resolved: the gates' answers were orders for the battle it settles, and are spent. A WARNING's answer
		# stands for its army until the situation changes (`_prune_answers`).
		for key in _answers.keys():
			if String((_answers[key] as Dictionary)["surface"]) == HudStageVocab.ID_CAMP_GATES:
				_answers.erase(key)
		_reopened.clear()
		_sallied.clear()
		_choices.clear()
		_emit_answers()
	_turn = turn
	_expire_battlefields()
	refresh()

## The band roster changed: note each camp's morale once per turn, so the aftermath can say where it was.
func note_bands() -> void:
	# The roster is fresh here, so this is the one refresh that may judge whether a recon party is still out.
	_parties_fresh = true
	_note_bands()
	_parties_fresh = false

func _note_bands() -> void:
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
		_note_fought(battle)
		_mark_battlefield(battle)
		var log: Array = battle.get(HudCampStoryVocab.BATTLE_ROUND_LOG_KEY, [])
		var settled := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, "")) != ""
		var key := "%d:%d" % [int(battle.get(HudBattleVocab.BATTLE_ID_KEY, 0)),
			int(battle.get(HudBattleVocab.BATTLE_ROUNDS_KEY, 0))]
		if _replayed.has(key) or (log.is_empty() and not settled):
			continue
		_replayed[key] = true
		if log.is_empty():
			_enqueue_aftermath(battle)
		elif _replay_active:
			_replay_queue.append(battle)
		else:
			_play_replay(battle)
	_emit_map()

# ---- the threat cards ---------------------------------------------------------------------------------------------

## Remember that the enemy army that attacked a camp has fought there.
func _note_fought(battle: Dictionary) -> void:
	if _is_field(battle):
		return
	var unit := int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	var band_id := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))
	if unit == 0 or band_id == 0:
		return
	if not _fought.has(unit):
		_fought[unit] = {}
	(_fought[unit] as Dictionary)[band_id] = true

func _bands() -> Array:
	return _band_labor.player_bands() if _band_labor != null else []

func _band_by_id(band_id: int) -> Dictionary:
	for variant in _bands():
		if int((variant as Dictionary).get("band_id", 0)) == band_id:
			return variant
	return {}

## Every camp with an army at its gates, `[{army, band}]`, one per camp.
func gates_list() -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for army in HudCampStoryVocab.gates_armies(_sighted):
		var band := HudCampStoryVocab.camp_near(army, _bands())
		var band_id := int(band.get("band_id", 0))
		if not band.is_empty() and not seen.has(band_id):
			seen[band_id] = true
			out.append({"army": army, "band": band})
	return out

## The first camp with an army at its gates, with that army: `{army, band}` or `{}`.
func gates_subject() -> Dictionary:
	var list := gates_list()
	return {} if list.is_empty() else list[0]

## The camp the gates card shows: the one being changed, else the first without an answer on record.
func _gates_target() -> Dictionary:
	var list := gates_list()
	var reopened := int(_reopened.get(HudStageVocab.ID_CAMP_GATES, -1))
	for entry in list:
		var band_id := int((entry["band"] as Dictionary).get("band_id", 0))
		if reopened >= 0 and band_id == reopened:
			return entry
	for entry in list:
		if _answer_for(HudStageVocab.ID_CAMP_GATES, int((entry["band"] as Dictionary).get("band_id", 0))).is_empty():
			return entry
	return {}

## The nearest sighted army with no answer on record, with the camp it heads for: `{army, band}` or `{}`.
func warning_subject() -> Dictionary:
	var best: Dictionary = {}
	for army in HudCampStoryVocab.closing_armies(_sighted, _ignored, _fought):
		var band := _band_by_id(int(army.get(HudCampStoryVocab.SIGHTED_TOWARD_BAND_KEY, 0)))
		if band.is_empty() or not _answer_for(HudStageVocab.ID_CAMP_WARNING, int(army.get("unit", 0))).is_empty():
			continue
		if best.is_empty() or int(army.get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0)) \
				< int(best["army"].get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0)):
			best = {"army": army, "band": band}
	return best

func refresh() -> void:
	_prune_answers()
	var gates := gates_subject()
	var shown := ""
	if not gates.is_empty():
		_stage.withdraw(HudStageVocab.ID_CAMP_WARNING)
		var gates_target := _gates_target()
		if not gates_target.is_empty():
			shown = _sync_surface(HudStageVocab.ID_CAMP_GATES, int((gates_target["band"] as Dictionary).get("band_id", 0)),
				_gates_model(gates_target["army"], gates_target["band"]))
		else:
			_stage.withdraw(HudStageVocab.ID_CAMP_GATES)
	else:
		_stage.withdraw(HudStageVocab.ID_CAMP_GATES)
		var target := _warning_target()
		if not target.is_empty():
			shown = _sync_surface(HudStageVocab.ID_CAMP_WARNING, int((target["army"] as Dictionary).get("unit", 0)),
				_warning_model(target["army"], target["band"]))
		else:
			_stage.withdraw(HudStageVocab.ID_CAMP_WARNING)
	if shown == "" and _threat_card != null and is_instance_valid(_threat_card):
		_threat_card.visible = false
	_sync_caption(gates)
	_sync_unanswered_gates()
	_emit_map()

## One row per camp with an army at its gates and no answer on record; emitted when the set changes.
func _sync_unanswered_gates() -> void:
	var rows: Array = []
	for entry in gates_list():
		var band_id := int((entry["band"] as Dictionary).get("band_id", 0))
		if _answer_for(HudStageVocab.ID_CAMP_GATES, band_id).is_empty():
			rows.append({"label": HudCampStoryVocab.GATES_ROW_LABEL_FORMAT % HudFormat.band_name(entry["band"]),
				"detail": HudCampStoryVocab.GATES_ROW_DETAIL, "subject": band_id})
	if rows != _unanswered_gates:
		_unanswered_gates = rows
		unanswered_gates_changed.emit(rows)

## Bring the gates card forward when the player clicks the camp under threat or the army standing at its gates.
## Answers whether the tile held one.
func open_gates_at(x: int, y: int) -> bool:
	for entry in gates_list():
		var band: Dictionary = entry["band"]
		var army: Dictionary = entry["army"]
		var at_camp := int(band.get("current_x", -1)) == x and int(band.get("current_y", -1)) == y
		var at_army := int(army.get("x", -1)) == x and int(army.get("y", -1)) == y
		if not (at_camp or at_army):
			continue
		focus_gates(int(band.get("band_id", 0)))
		return true
	return false

## Bring THAT camp's gates card forward: `_reopened` names the camp the one card shows (the stage keeps one gates id, so
## the subject rides in the controller, as it does for Change on an answered row).
func focus_gates(band_id: int) -> void:
	var listed := false
	for entry in gates_list():
		listed = listed or int((entry["band"] as Dictionary).get("band_id", 0)) == band_id
	if not listed:
		return
	if not _answer_for(HudStageVocab.ID_CAMP_GATES, band_id).is_empty():
		change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
		return
	_reopened[HudStageVocab.ID_CAMP_GATES] = band_id
	refresh()
	_stage.bring_forward(HudStageVocab.ID_CAMP_GATES)

## The card was sent back unanswered. A card REOPENED over an answer on record has that answered row as its only row:
## it leaves the stage instead of waiting (withdrawn after the stage finishes parking it).
func _on_parked(id: String) -> void:
	var subject := int(_reopened.get(id, -1))
	if subject < 0 or _answer_for(id, subject).is_empty():
		return
	_reopened.erase(id)
	_stage.withdraw.call_deferred(id)

## The sighted army the warning card shows: the one whose answer is being changed, else the nearest army with no answer
## on record (an ignored army is out of `closing_armies`, but its answer can still be changed).
func _warning_target() -> Dictionary:
	var reopened := int(_reopened.get(HudStageVocab.ID_CAMP_WARNING, -1))
	if reopened >= 0 and not _answer_for(HudStageVocab.ID_CAMP_WARNING, reopened).is_empty():
		var army := _find_army(reopened)
		if not army.is_empty():
			var band := _band_by_id(int(army.get(HudCampStoryVocab.SIGHTED_TOWARD_BAND_KEY, 0)))
			if not band.is_empty():
				return {"army": army, "band": band}
	return warning_subject()

func _find_army(unit: int) -> Dictionary:
	for variant in _sighted:
		if int((variant as Dictionary).get("unit", 0)) == unit:
			return variant
	return {}

## An answer is spent when what it answered is gone (the army left, the gates cleared).
func _prune_answers() -> void:
	var changed := false
	var gates_bands: Dictionary = {}
	var gates_armies: Dictionary = {}
	for entry in gates_list():
		gates_bands[int((entry["band"] as Dictionary).get("band_id", 0))] = true
		gates_armies[int((entry["army"] as Dictionary).get("unit", 0))] = true
	# A pick belongs to a camp that has an army at its gates; with the army gone it is spent.
	for band_id in _choices.keys():
		if not gates_bands.has(band_id):
			_choices.erase(band_id)
	for key in _answers.keys():
		var answer: Dictionary = _answers[key]
		var surface := String(answer["surface"])
		var subject := int(answer["subject"])
		var gone := not gates_bands.has(subject) if surface == HudStageVocab.ID_CAMP_GATES \
			else _warning_answer_spent(answer)
		if gone:
			if surface == HudStageVocab.ID_CAMP_WARNING:
				# Asked again: the army is no longer waved off, and no recon is held for it. An army that has reached the
				# gates keeps its waved-off mark, which the gates card reads (`GATES_SUB_IGNORED`); it is lifted below once
				# the army is no longer at the gates.
				if not gates_armies.has(subject):
					_ignored.erase(subject)
				_scouted.erase(subject)
			_answers.erase(key)
			if int(_reopened.get(surface, -1)) == subject:
				_reopened.erase(surface)
			changed = true
	for unit in _ignored.keys():
		if not gates_armies.has(unit) and _answer_for(HudStageVocab.ID_CAMP_WARNING, int(unit)).is_empty():
			_ignored.erase(unit)
	if changed:
		_emit_answers()

## A warning's answer stands for its army until the situation changes: the army left the list, reached the gates, stopped
## closing on a camp (the `closing_armies` rule without the waved-off filter), or, for recon, the party following it is
## gone (lost it, recalled, broke). The recon check waits a turn after the answer, since the party first appears in the
## next roster.
func _warning_answer_spent(answer: Dictionary) -> bool:
	var unit := int(answer["subject"])
	var army := _find_army(unit)
	if army.is_empty() or not HudCampStoryVocab.is_closing(army, _fought):
		return true
	if String(answer["choice"]) == HudCampStoryVocab.CHOICE_RECON and _parties_fresh \
			and _turn > int(answer.get("turn", _turn)):
		return not _has_recon_party(unit)
	return false

func _has_recon_party(unit: int) -> bool:
	for party_variant in (_band_labor.player_expeditions() if _band_labor != null else []):
		if int((party_variant as Dictionary).get(HudExpeditionVocab.PARTY_FOLLOW_KEY, 0)) == unit:
			return true
	return false

## The answer on record for `surface_id` about `subject`, `{}` when none. Answers are keyed per subject (army or camp),
## so answering one never erases another's.
func _answer_for(surface_id: String, subject: int) -> Dictionary:
	return _answers.get("%s:%d" % [surface_id, subject], {})

## Show the card for `id` as a question, or leave it to the orb when it is already answered (and not being changed).
## Answers the id it showed, `""` when it showed nothing.
func _sync_surface(id: String, subject: int, model: Dictionary) -> String:
	var answer := _answer_for(id, subject)
	var answered := not answer.is_empty()
	if answered and int(_reopened.get(id, -1)) != subject:
		_stage.withdraw(id)
		return ""
	if answered:
		model[CampThreatCard.M_ANSWER] = String(answer["choice"])
		model[CampThreatCard.M_SCOUTS_DONE] = false
		model[CampThreatCard.M_IGNORED] = false
	_show_threat(id, model)
	return id

func _militia_of(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.MILITIA_KEY, 0))

## The band's Strength as the sim states it (`camp_strength`: home guard plus the militia it would call).
func _camp_strength(band: Dictionary) -> int:
	return int(band.get(HudArmyVocab.BAND_CAMP_STRENGTH_KEY, 0))

## The home Squads' Strength alone, without the militia (`guard_strength`): what a sally takes out.
func _guard_strength(band: Dictionary) -> int:
	return int(band[HudArmyVocab.BAND_GUARD_STRENGTH_KEY])

## The Strength range of the enemy force `army` belongs to: the sum over its units on the hex, known only when every one is.
func _them_strength(army: Dictionary) -> Dictionary:
	return ArmyTree.force_strength(ArmyTree.force_members(_sighted, army))

func _home_warriors(band: Dictionary) -> int:
	return ArmyTree.camp_soldiers(_units, int(band.get("band_id", 0)))

func _workers(band: Dictionary) -> int:
	return maxi(int(band.get(HudCampStoryVocab.BAND_WORKING_AGE_KEY, 0)) - _home_warriors(band), 0)

func _warning_model(army: Dictionary, band: Dictionary) -> Dictionary:
	var camp := String(army.get(HudCampStoryVocab.SIGHTED_TOWARD_NAME_KEY, ""))
	var away := int(army.get(HudCampStoryVocab.SIGHTED_HEXES_AWAY_KEY, 0))
	var turns := int(army.get(HudCampStoryVocab.SIGHTED_TURNS_TO_REACH_KEY, 0))
	var unit_name := String(army.get("unit_name", ""))
	var size_text := HudArmyVocab.sighted_count_text(army)
	var reach := HudCampStoryVocab.SAW_REACH_NEXT if turns <= 1 \
		else HudCampStoryVocab.SAW_REACH_FORMAT % turns
	var unit := int(army.get("unit", 0))
	var odds := HudCampStoryVocab.odds(HudCampStoryVocab.CHOICE_HOLD, _camp_strength(band), _guard_strength(band), _them_strength(army))
	return {
		CampThreatCard.M_MODE: CampThreatCard.MODE_WARNING,
		CampThreatCard.M_HEADLINE: (HudCampStoryVocab.WARNING_HEADLINE_FORMAT % [_with_people(army, unit_name), away, camp])
			if away > 1 else (HudCampStoryVocab.WARNING_HEADLINE_ADJACENT_FORMAT % [_with_people(army, unit_name), camp]),
		CampThreatCard.M_SAW: HudCampStoryVocab.SAW_FORMAT % [size_text, camp, reach],
		CampThreatCard.M_ODDS: odds,
		CampThreatCard.M_THEM_TEXT: String(odds["them_text"]),
		CampThreatCard.M_ARMY_UNIT: unit,
		CampThreatCard.M_HELP_OFFERED: _help_offered(),
		CampThreatCard.M_HELP_ANSWERED: _help_answered(band),
		CampThreatCard.M_SCOUTS_DONE: _scouted.has(unit),
		CampThreatCard.M_SCOUTS_FREE: _spare_of(band) > 0,
		CampThreatCard.M_IGNORED: _ignored.has(unit),
	}

func _with_people(army: Dictionary, unit_name: String) -> String:
	return unit_name if unit_name != "" else String(army.get("people_name", ""))

func _gates_model(army: Dictionary, band: Dictionary) -> Dictionary:
	var band_id := int(band.get("band_id", 0))
	var senders := _home_squads(band_id)
	# The answer on record stays on offer: units already sent are away, so no home Squad is left to qualify, but Change ▸
	# must still show Send-out (naming the units that were sent) and select it.
	var sent: Array = _sallied_units(band_id)
	var offered := HudCampStoryVocab.choices_offered(not senders.is_empty() or not sent.is_empty())
	var picked := String(_choices.get(band_id, ""))
	if not offered.has(picked):
		picked = ""
	var warriors := _home_warriors(band)
	var workers := _workers(band)
	var effective := picked if picked != "" else HudCampStoryVocab.CHOICE_HOLD
	var odds := HudCampStoryVocab.odds(effective, _camp_strength(band), _guard_strength(band), _them_strength(army))
	var subs: Dictionary = HudCampStoryVocab.CHOICE_SUBS.duplicate()
	subs[HudCampStoryVocab.CHOICE_HOLD] = HudCampStoryVocab.hold_sub(warriors, workers, _militia_of(band))
	var titles: Dictionary = HudCampStoryVocab.CHOICE_TITLES.duplicate()
	titles[HudCampStoryVocab.CHOICE_SALLY] = HudCampStoryVocab.sally_title(_names_of(senders if sent.is_empty() else sent))
	var own := ArmyTree.squads_of_band(_units, band_id)
	return {
		CampThreatCard.M_MODE: CampThreatCard.MODE_GATES,
		CampThreatCard.M_HEADLINE: HudCampStoryVocab.GATES_HEADLINE_FORMAT % [String(army.get("people_name", "")),
			String(army.get("unit_name", "")), HudFormat.band_name(band)] if String(army.get("people_name", "")) != "" \
			else HudCampStoryVocab.GATES_HEADLINE_NO_PEOPLE_FORMAT % [String(army.get("unit_name", "")),
				HudFormat.band_name(band)],
		CampThreatCard.M_SUB: HudCampStoryVocab.GATES_SUB_IGNORED if _ignored.has(int(army.get("unit", 0)))
			else HudCampStoryVocab.GATES_SUB,
		CampThreatCard.M_CHOICE: picked,
		CampThreatCard.M_CHOICES: offered,
		CampThreatCard.M_CHOICE_TITLES: titles,
		CampThreatCard.M_CHOICE_SUBS: subs,
		CampThreatCard.M_FORCE_UNIT: ArmyTree.id_of(own[0]) if not own.is_empty() else 0,
		CampThreatCard.M_HELP_OFFERED: _help_offered(),
		CampThreatCard.M_HELP_ANSWERED: _help_answered(band),
		CampThreatCard.M_ODDS: odds,
		CampThreatCard.M_THEM_TEXT: String(odds["them_text"]),
		CampThreatCard.M_ARMY_UNIT: int(army.get("unit", 0)),
	}

## Whether the player has a unit that could be stationed at some camp: the link opens the order of battle to pick it.
func _help_offered() -> bool:
	return not ArmyTree.index(_units).is_empty()

## Whether a unit of the player's is already walking to this camp, read off the unit rows.
func _help_answered(band: Dictionary) -> bool:
	return ArmyStation.walking_to_band(_units, int(band.get("band_id", 0)))

## The units a confirmed Send-out sent from this camp, as rows (the ids `_sallied` holds), those the roster still has.
func _sallied_units(band_id: int) -> Array:
	var by_id := ArmyTree.index(_units)
	var out: Array = []
	for unit_id in _sallied.get(band_id, []):
		if by_id.has(int(unit_id)):
			out.append(by_id[int(unit_id)])
	return out

## The band's units at home that can attack: what the send-out answer sends.
func _home_squads(band_id: int) -> Array:
	var out: Array = []
	for squad in ArmyTree.squads_of_band(_units, band_id):
		if ArmyTree.can_attack(_units, squad) and not HudArmyVocab.is_away(squad):
			out.append(squad)
	return out

func _names_of(units: Array) -> Array:
	var out: Array = []
	for unit in units:
		out.append(String((unit as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, "")))
	return out

## The hands a recon party may take: the sim's `spare_workers` (working hands less soldiers, `war_party_limit(..).spare`),
## the bound `send_expedition ... follow` launches against. A worker on a job counts: the sim takes the hand off the least
## useful row next turn, as for a war party.
func _spare_of(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.SPARE_WORKERS_KEY, 0))

func _show_threat(id: String, model: Dictionary) -> void:
	if _host == null:
		return
	if _threat_card == null or not is_instance_valid(_threat_card):
		_threat_card = CampThreatCard.new()
		_threat_card.scouts_requested.connect(_on_scouts)
		_threat_card.ignore_requested.connect(_on_ignore)
		_threat_card.choice_selected.connect(_on_choice_selected)
		_threat_card.choice_confirmed.connect(_on_choice)
		_threat_card.not_now_requested.connect(_on_not_now)
		_threat_card.help_requested.connect(_on_help_requested)
		_threat_card.own_force_requested.connect(func(unit_id: int) -> void: own_force_requested.emit(unit_id))
		_threat_card.see_army_requested.connect(_on_see_army)
		_host.add_child(_threat_card)
	_threat_card.render(model)
	_threat_card.visible = true
	var title := HudStageVocab.TITLE_CAMP_GATES if id == HudStageVocab.ID_CAMP_GATES \
		else HudStageVocab.TITLE_CAMP_WARNING
	_threat_id = id
	var held := _stage.is_open(id)
	# The card does not take a busy stage: it waits (an orb row, the strip's badge). The card stays where the owner
	# left it; the stage's slot is what hides it.
	_stage.ask(id, _threat_card, title, _nothing, _nothing, true, _on_parked.bind(id))
	if held:
		_stage.refit_surface(id)

# ---- the enemy-army card's camp and recon (the same sources the warning and gates cards read) ----------------------

## Our camp this army closes on or stands at the gates of, with our soldiers there -- the figure the At the gates card's
## "You: N soldiers" starts from: `{name, soldiers}`, `{}` when it is neither closing on one of our camps nor at its gates.
func camp_view(army: Dictionary) -> Dictionary:
	var closing := String(army.get(HudCampStoryVocab.SIGHTED_TOWARD_NAME_KEY, "")) != ""
	var at_gates := String(army.get("status", "")) == HudArmyVocab.STATUS_AT_GATES
	if not closing and not at_gates:
		return {}
	var band := HudCampStoryVocab.camp_near(army, _bands())
	if band.is_empty():
		return {}
	return {HudArmyVocab.ENEMY_RECON_NAME_KEY: HudFormat.band_name(band),
		HudArmyVocab.ENEMY_RECON_STRENGTH_KEY: int(band.get(HudArmyVocab.BAND_CAMP_STRENGTH_KEY, 0))}

## The camp that would send recon after this army: the one it closes on, else the one it stands near, else the nearest.
func _recon_band(army: Dictionary) -> Dictionary:
	var band := HudCampStoryVocab.camp_near(army, _bands())
	if not band.is_empty():
		return band
	var best: Dictionary = {}
	var best_distance := -1
	for variant in _bands():
		var candidate: Dictionary = variant
		var distance := SourceForecast.hex_distance_wrapped(int(candidate.get("current_x", 0)),
			int(candidate.get("current_y", 0)), int(army.get("x", 0)), int(army.get("y", 0)),
			_band_labor.grid_width(), _band_labor.wrap_horizontal())
		if distance == SourceForecast.HEX_DISTANCE_UNKNOWN:
			continue
		if best_distance < 0 or distance < best_distance:
			best_distance = distance
			best = candidate
	return best

## Whether a hand is free at the camp that would send recon.
func recon_free(army: Dictionary) -> bool:
	var band := _recon_band(army)
	return not band.is_empty() and _spare_of(band) > 0

## "Send recon" on the enemy-army card: exactly what the warning card's button issues. The answer is recorded only when
## the army is closing on a camp (the warning card's own subject).
func send_recon(army: Dictionary) -> void:
	var band := _recon_band(army)
	var unit := int(army.get("unit", 0))
	if band.is_empty() or _spare_of(band) <= 0 or unit == 0:
		return
	var closing := String(army.get(HudCampStoryVocab.SIGHTED_TOWARD_NAME_KEY, "")) != ""
	if closing:
		_undo_warning(_previous_choice(HudStageVocab.ID_CAMP_WARNING, unit), unit)
	_scouted[unit] = true
	send_expedition_requested.emit({
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", 0)),
		"party_workers": HudConst.WORKER_STEP,
		"x": int(army.get("x", 0)), "y": int(army.get("y", 0)),
		"follow_unit": unit,
	})
	if closing:
		_record_answer(HudStageVocab.ID_CAMP_WARNING, unit, HudCampStoryVocab.CHOICE_RECON, HudCampStoryVocab.SCOUTS_TEXT)

## "Recall recon" on the enemy-army card: the warning card's Change undo, which recalls every party following the army.
func recall_recon(unit: int) -> void:
	_undo_warning(HudCampStoryVocab.CHOICE_RECON, unit)
	if _previous_choice(HudStageVocab.ID_CAMP_WARNING, unit) == HudCampStoryVocab.CHOICE_RECON:
		_answers.erase("%s:%d" % [HudStageVocab.ID_CAMP_WARNING, unit])
		_emit_answers()
	refresh()

func _on_help_requested() -> void:
	var at_gates := _threat_id == HudStageVocab.ID_CAMP_GATES
	var subject := _gates_target() if at_gates else _warning_target()
	if subject.is_empty():
		return
	var army: Dictionary = subject["army"]
	var band: Dictionary = subject["band"]
	help_requested.emit({HudArmyVocab.HELP_BAND_KEY: int(band.get("band_id", 0)),
		HudArmyVocab.HELP_CAMP_KEY: HudFormat.band_name(band),
		HudArmyVocab.HELP_ARMY_KEY: String(army.get("unit_name", "")),
		HudArmyVocab.HELP_TURNS_KEY: 0 if at_gates else int(army.get(HudCampStoryVocab.SIGHTED_TURNS_TO_REACH_KEY, 0))})

func _on_see_army(unit: int) -> void:
	var army := _find_army(unit)
	if not army.is_empty():
		see_army_requested.emit(army)

func threat_card() -> CampThreatCard:
	return _threat_card if _threat_card != null and is_instance_valid(_threat_card) and _threat_card.visible else null

## A stage callback with nothing to do: the card is already rendered and the slot is what hides or shows it.
func _nothing() -> void:
	pass

# ---- the answers -------------------------------------------------------------------------------------------------

func _camp_for_actions() -> Dictionary:
	var gates := gates_subject()
	if not gates.is_empty():
		return gates
	return warning_subject()

func _on_scouts() -> void:
	var subject := _warning_target()
	if subject.is_empty():
		return
	var army: Dictionary = subject["army"]
	var band: Dictionary = subject["band"]
	var unit := int(army.get("unit", 0))
	var previous := _previous_choice(HudStageVocab.ID_CAMP_WARNING, unit)
	if previous == HudCampStoryVocab.CHOICE_RECON:
		_settle_answer(HudStageVocab.ID_CAMP_WARNING)
		return
	if _spare_of(band) <= 0:
		return
	_undo_warning(previous, unit)
	_scouted[unit] = true
	send_expedition_requested.emit({
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", 0)),
		"party_workers": HudConst.WORKER_STEP,
		"x": int(army.get("x", 0)), "y": int(army.get("y", 0)),
		"follow_unit": unit,
	})
	_record_answer(HudStageVocab.ID_CAMP_WARNING, unit, HudCampStoryVocab.CHOICE_RECON, HudCampStoryVocab.SCOUTS_TEXT)

func _on_ignore() -> void:
	var subject := _warning_target()
	if subject.is_empty():
		return
	var unit := int((subject["army"] as Dictionary).get("unit", 0))
	var previous := _previous_choice(HudStageVocab.ID_CAMP_WARNING, unit)
	if previous == HudCampStoryVocab.CHOICE_IGNORE:
		_settle_answer(HudStageVocab.ID_CAMP_WARNING)
		return
	_undo_warning(previous, unit)
	_ignored[unit] = true
	_record_answer(HudStageVocab.ID_CAMP_WARNING, unit, HudCampStoryVocab.CHOICE_IGNORE,
		HudCampStoryVocab.MEAN_NO_HARM_TEXT)

## What `surface_id` was last answered with for `subject`, `""` when it has not been.
func _previous_choice(surface_id: String, subject: int) -> String:
	var answer := _answer_for(surface_id, subject)
	return "" if answer.is_empty() else String(answer["choice"])

## The warning's previous answer is cancelled before the new one is sent: recon -> the party is recalled; "they mean no
## harm" -> the army is warned about again.
func _undo_warning(previous: String, unit: int) -> void:
	match previous:
		HudCampStoryVocab.CHOICE_RECON:
			_scouted.erase(unit)
			for party_variant in (_band_labor.player_expeditions() if _band_labor != null else []):
				var party: Dictionary = party_variant
				if int(party.get(HudExpeditionVocab.PARTY_FOLLOW_KEY, 0)) == unit:
					recall_expedition_requested.emit({
						"faction": int(party.get("faction", HudConst.PLAYER_FACTION_ID)),
						"expedition_band_id": int(party.get("band_id", HudConst.NO_BAND_ID)),
					})
		HudCampStoryVocab.CHOICE_IGNORE:
			_ignored.erase(unit)

## A gates answer box was clicked: it is only selected, and the card (odds bar included) follows it.
func _on_choice_selected(choice: String) -> void:
	var gates := _gates_target()
	if gates.is_empty():
		return
	_choices[int((gates["band"] as Dictionary).get("band_id", 0))] = choice
	refresh()

## The card's ✕ is the strip's "‹ Not now": the stage's own park path.
func _on_not_now() -> void:
	if _threat_id != "":
		_stage.not_now(_threat_id)

## Confirm: the selected answer is sent.
func _on_choice(choice: String) -> void:
	var gates := _gates_target()
	if gates.is_empty():
		return
	var band: Dictionary = gates["band"]
	var army: Dictionary = gates["army"]
	var band_id := int(band.get("band_id", 0))
	var previous := _previous_choice(HudStageVocab.ID_CAMP_GATES, band_id)
	if previous == choice:
		_settle_answer(HudStageVocab.ID_CAMP_GATES)
		return
	_undo_gates(previous, band)
	_choices[band_id] = choice
	match choice:
		HudCampStoryVocab.CHOICE_SALLY:
			var sent: Array = []
			for squad in ArmyTree.squads_of_band(_units, band_id):
				if ArmyTree.can_attack(_units, squad) and not HudArmyVocab.is_away(squad):
					var unit_id := int(squad.get(HudArmyVocab.UNIT_ID_KEY, 0))
					sent.append(unit_id)
					unit_order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK,
						HudArmyVocab.PAYLOAD_UNIT: unit_id,
						HudArmyVocab.PAYLOAD_ENEMY: int(army.get("unit", 0)), "faction": HudConst.PLAYER_FACTION_ID})
			_sallied[band_id] = sent
		HudCampStoryVocab.CHOICE_MOVE:
			move_band_requested.emit(band)
	var detail := String(HudCampStoryVocab.CHOICE_TITLES[choice])
	if choice == HudCampStoryVocab.CHOICE_SALLY:
		detail = HudCampStoryVocab.sally_title(_names_of(_home_squads(band_id)))
	_record_answer(HudStageVocab.ID_CAMP_GATES, band_id, choice, detail)

## The gates' previous answer is cancelled: hold sends nothing and so undoes nothing; the Squads sent out are
## recalled; the band's move is cancelled -- the armed pick comes down and the placed order is cancelled by scope.
func _undo_gates(previous: String, band: Dictionary) -> void:
	var band_id := int(band.get("band_id", 0))
	match previous:
		HudCampStoryVocab.CHOICE_SALLY:
			for unit_id in _sallied.get(band_id, []):
				unit_order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RECALL,
					HudArmyVocab.PAYLOAD_UNIT: int(unit_id), "faction": HudConst.PLAYER_FACTION_ID})
			_sallied.erase(band_id)
		HudCampStoryVocab.CHOICE_MOVE:
			# The armed pick always comes down; the placed order is cancelled only if a move was actually ordered
			# (the pick completed: the band holds a pending move this turn), and then the optimistic one goes too.
			cancel_move_requested.emit()
			var held: Variant = _band_labor.pending_labor().get(int(band.get("entity", -1)), {}) \
				if _band_labor != null else {}
			if held is Dictionary and (held as Dictionary).has("move"):
				cancel_travel_requested.emit(band)

func _record_answer(surface_id: String, subject: int, choice: String, detail: String) -> void:
	_answers["%s:%d" % [surface_id, subject]] = {"surface": surface_id, "subject": subject, "choice": choice,
		"detail": detail, "turn": _turn}
	_settle_answer(surface_id)

## The card leaves the stage for the orb's answered row.
func _settle_answer(surface_id: String) -> void:
	_reopened.erase(surface_id)
	refresh()
	_emit_answers()

## An answered row's `Change ▸`: the card reopens on the stage FOR THAT ARMY (or camp) with its answer outlined.
func change_answer(surface_id: String, subject: int) -> void:
	if _answer_for(surface_id, subject).is_empty():
		return
	_reopened[surface_id] = subject
	if surface_id == HudStageVocab.ID_CAMP_GATES:
		_choices[subject] = String(_answer_for(surface_id, subject)["choice"])
	refresh()
	_stage.bring_forward(surface_id)

func _emit_answers() -> void:
	var rows: Array = []
	for key in _answers:
		var answer: Dictionary = _answers[key]
		var surface_id := String(answer["surface"])
		rows.append({
			"kind": HudAttentionVocab.answered_camp_kind(surface_id),
			"label": HudStageVocab.TITLE_CAMP_GATES if surface_id == HudStageVocab.ID_CAMP_GATES \
				else HudStageVocab.TITLE_CAMP_WARNING,
			"detail": String(answer["detail"]),
			HudAttentionVocab.ATTENTION_PANEL_SUBJECT: int(answer["subject"]),
		})
	answers_changed.emit(rows)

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

## Whether a story card is up: the warning or gates card, the replay or the aftermath, or a camp at war.
func is_busy() -> bool:
	return (_threat_card != null and is_instance_valid(_threat_card) and _threat_card.visible) \
		or (_replay != null and is_instance_valid(_replay) and _replay.visible) \
		or (_aftermath != null and is_instance_valid(_aftermath) and _aftermath.visible) \
		or _caption != ""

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

## `{camp_name, camp_mine, militia}` for a battle: the camp's name (`""` in the open) and whether it is the viewer's.
func _camp_of(battle: Dictionary) -> Dictionary:
	if _is_field(battle):
		return {"camp_name": "", "camp_mine": false, "militia": 0}
	var band := _band_by_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0)))
	if not band.is_empty():
		return {"camp_name": HudFormat.band_name(band), "camp_mine": true, "militia": _militia_of(band)}
	var label := _band_labor.host_label_for_id(int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))) \
		if _band_labor != null else ""
	if label == "":
		label = HudBattleVocab.BATTLE_CAMP_FALLBACK_FORMAT % int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0))
	return {"camp_name": label, "camp_mine": false, "militia": 0}

func battle_story(battle: Dictionary) -> Dictionary:
	var camp := _camp_of(battle)
	var my_units := _my_units()
	return {
		"camp": camp,
		"verdict": HudCampStoryVocab.verdict(battle, String(camp["camp_name"]), bool(camp["camp_mine"]),
			int(camp["militia"]), my_units),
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
	_replay_active = true
	_replay.visible = true
	_replay.play({
		BattleReplayOverlay.M_TITLE: title, BattleReplayOverlay.M_YOU_NAME: you_name,
		BattleReplayOverlay.M_THEM_NAME: them_name, BattleReplayOverlay.M_FRAMES: story["frames"],
		BattleReplayOverlay.M_VERDICT: story["verdict"],
	})

func _on_cost_requested() -> void:
	if _replay != null and is_instance_valid(_replay):
		_replay.visible = false
	var battle := _pending_aftermath
	_pending_aftermath = {}
	_replay_active = false
	if not battle.is_empty():
		_enqueue_aftermath(battle)
	# Battles that settled together play one after another, each with its own aftermath.
	if not _replay_queue.is_empty():
		_play_replay(_replay_queue.pop_front())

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

## An aftermath waits for the card already on the stage: one card, one battle at a time.
func _enqueue_aftermath(battle: Dictionary) -> void:
	if _aftermath != null and is_instance_valid(_aftermath) and _aftermath.visible:
		_aftermath_queue.append(battle)
	else:
		_show_aftermath(battle)

func _show_aftermath(battle: Dictionary) -> void:
	if _host == null:
		return
	if _aftermath == null or not is_instance_valid(_aftermath):
		_aftermath = CampAftermathCard.new()
		_aftermath.dismissed.connect(func() -> void:
			_aftermath.visible = false
			_stage.withdraw(HudStageVocab.ID_AFTERMATH)
			if not _aftermath_queue.is_empty():
				_show_aftermath(_aftermath_queue.pop_front()))
		_host.add_child(_aftermath)
	_aftermath.render(aftermath_model(battle))
	_aftermath.visible = true
	# The verdict is a question the game asks.
	_stage.ask(HudStageVocab.ID_AFTERMATH, _aftermath, HudStageVocab.TITLE_AFTERMATH, _nothing, _nothing)
	# ...but the player's own click ("See what it cost") asked for it, so it takes the stage over whatever is there.
	_stage.take(HudStageVocab.ID_AFTERMATH)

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
	for army in HudCampStoryVocab.closing_armies(_sighted, _ignored, _fought):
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
	_fought.clear()
	_replayed.clear()
	_morale_now.clear()
	_morale_prev.clear()
	_morale_turn = -1
	_battlefields.clear()
	_pending_aftermath = {}
	_replay_queue.clear()
	_aftermath_queue.clear()
	_replay_active = false
	_answers.clear()
	_reopened.clear()
	_sallied.clear()
	for id in [HudStageVocab.ID_CAMP_WARNING, HudStageVocab.ID_CAMP_GATES, HudStageVocab.ID_AFTERMATH]:
		_stage.withdraw(id)
	for node in [_threat_card, _replay, _aftermath]:
		if node != null and is_instance_valid(node):
			node.visible = false
	_emit_answers()
	_sync_caption({})
	_sync_unanswered_gates()
	_emit_map()
