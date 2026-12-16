extends RefCounted

## The camp-under-attack story (`docs/plan_battles.md`): event rows in plain words, and the narrative fork that
## WAITS while a battle surface is up (held behind a chip; End Turn asks it first, then ends the turn).

const EXPECTED_CHECKPOINTS := 152
## A second Squad of the camp, already out on a march, for the sally-sends-only-home claim.
const MARCHING_SQUAD_ID := 9

const ROUND_DETAIL := "band=3 battle=7 rounds=1 killed=4.000 wounded=0.597 pack_killed=2.000"
const BROKE_DETAIL := "battle=7 group=army index=0"
const ENDED_DETAIL := "band=3 battle=7 outcome=CampTaken rounds=2"
const FORK_BEAT := "sedentarization.soft_drift"

const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")

var h
var _advances := 0
var _answers := 0

func run(harness) -> void:
	h = harness
	_assert_event_phrases()
	await _fork_waits()
	await _story()

func _assert_event_phrases() -> void:
	var round_text := EventDockPanel.detail_phrase(ROUND_DETAIL, HudEventVocab.KIND_BATTLE_ROUND)
	h._assert_hud("a battle round reads in words (%s)" % round_text,
		round_text.contains("4 of yours fell") and round_text.contains("2 of theirs"))
	h._assert_hud("a battle round shows no engine fields",
		not (round_text.contains("0.597") or round_text.contains("hidden") or round_text.contains("Index")))
	var broke_text := EventDockPanel.detail_phrase(BROKE_DETAIL, HudEventVocab.KIND_BATTLE_GROUP_BROKE)
	h._assert_hud("a group-broke row shows no index", not broke_text.contains("index") and not broke_text.contains("0"))
	var ended_text := EventDockPanel.detail_phrase(ENDED_DETAIL, HudEventVocab.KIND_BATTLE_ENDED)
	h._assert_hud("a battle end shows no CampTaken (%s)" % ended_text, not ended_text.contains("CampTaken"))

func _fork_waits() -> void:
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var stage: StageController = h._hud.stage()
	orb.advance_requested.connect(func() -> void: _advances += 1)
	orb.answer_fork_requested.connect(func(_p: Dictionary) -> void: _answers += 1)
	# An earlier chapter left this beat pending (and so already asked): it leaves the wire, then comes back as new.
	h._hud.update_pending_forks([])
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("an unanswered fork takes an empty stage", stage.is_showing(HudStageVocab.ID_FORK) and orb._fork_panel.visible)
	h._assert_hud("an unanswered fork blocks the orb", orb._turn_orb.has_blocking_entry())
	orb._on_fork_answer_selected({"beat_id": FORK_BEAT, "choice_id": "yes_trail"})
	await h._settle()
	h._assert_hud("answering sends the answer and leaves the stage, it does not end the turn",
		_answers == 1 and _advances == 0 and not stage.is_open(HudStageVocab.ID_FORK))
	h._assert_hud("the answered fork no longer blocks", not orb._turn_orb.has_blocking_entry())
	h._hud.update_pending_forks([])
	await h._settle()

# ---- the camp-under-attack screens ---------------------------------------------------------------------------

var _settings: Array = []
var _expeditions: Array = []
var _orders: Array = []
var _moves: Array = []
var _map_stories: Array = []
var _seen_armies: Array = []

func _story() -> void:
	var camp: Dictionary = StoryFx.camp()
	var band_id := int(camp["band_id"])
	var story: CampStoryController = h._hud.camp_story()
	story.reset_world_state()
	h._hud.battles().close_battle_panel()
	h._hud.update_battles([])
	story.send_expedition_requested.connect(func(p: Dictionary) -> void: _expeditions.append(p))
	story.unit_order_requested.connect(func(p: Dictionary) -> void: _orders.append(p))
	story.move_band_requested.connect(func(b: Dictionary) -> void: _moves.append(b))
	story.map_story_changed.connect(func(s: Dictionary) -> void: _map_stories.append(s))
	story.see_army_requested.connect(func(a: Dictionary) -> void: _seen_armies.append(int(a.get("unit", 0))))
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await _warning(story, camp, band_id)
	await _gates(story, camp, band_id)
	await _force_variants(story, camp, band_id)
	await _fought_ends_warning(story, camp, band_id)
	await _two_camps_at_the_gates(story, camp, band_id)
	await _parked_reopened_leaves_no_waiting_row(story, camp, band_id)
	await _warning_answers_stand(story, camp, band_id)
	await _call_for_help(story, camp, band_id)
	await _replays(story, camp, band_id)
	await _aftermath(story, camp, band_id)
	await _two_armies(story, camp, band_id)
	await _move_undo(story, camp, band_id)
	await _review_fixes(story, camp, band_id)
	story.reset_world_state()
	h._hud.update_band_alerts([StoryFx.camp()])
	h._hud.update_army([])
	h._hud.update_sighted_armies([])
	await h._settle()

func _warning(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	var card := story.threat_card()
	h._assert_hud("warning: the card is up", card != null and card.visible)
	var title := card.find_child("Title", true, false) as Label
	h._assert_hud("warning: titled ARMY SIGHTED (%s)" % (title.text if title != null else "none"),
		title != null and title.text == HudCampStoryVocab.WARNING_TITLE)
	for node_name in ["Saw", "DontKnow", "OddsBar", "Scouts", "MeanNoHarm"]:
		h._assert_hud("warning: carries %s" % node_name, card.find_child(node_name, true, false) != null)
	var scouts_button := card.find_child("Scouts", true, false) as Button
	h._assert_hud("warning: the follow button says recon (%s)" % (scouts_button.text if scouts_button != null else "none"),
		scouts_button != null and scouts_button.text == "Send recon to follow them")
	h._assert_hud("warning: recon is offered with every hand on a job (idle %d, spare %d)"
		% [h._hud._band_labor.effective_idle(camp), int(camp.get("spare_workers", 0))],
		scouts_button != null and not scouts_button.disabled and h._hud._band_labor.effective_idle(camp) == 0)
	var recon := StoryFx.recon_party(band_id)
	var party_name := HudFormat.band_name(recon)
	h._assert_hud("warning: a party following an army is named Recon in rows (%s)" % party_name,
		party_name.contains("Recon") and not party_name.contains("Scout"))
	var mission_line := DetailFormat.party_mission_label(recon, h._hud._band_labor.sighted_army_name(StoryFx.ENEMY_UNIT))
	h._assert_hud("warning: its mission line names the army it follows (%s)" % mission_line,
		mission_line == "Recon (following %s)" % StoryFx.ENEMY_NAME)
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var stage: StageController = h._hud.stage()
	h._assert_hud("warning: the warning card is on the stage", stage.is_showing(HudStageVocab.ID_CAMP_WARNING))
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("warning: the fork waits behind the card, off the stage (waiting %s, panel %s)"
		% [stage.is_waiting(HudStageVocab.ID_FORK), orb._fork_panel.is_visible_in_tree()],
		stage.is_waiting(HudStageVocab.ID_FORK) and not orb._fork_panel.is_visible_in_tree())
	h._assert_hud("warning: ordinary scouting stays Scout",
		HudFormat.band_name({"name": "Saltmarch", "is_expedition": true, "expedition_mission": "scout"}).contains("Scout"))
	h._assert_hud("warning: the map has a reach ring and an arrow for it", story.map_story()["closing"].size() == 1)
	await h._save("camp_warning")
	var odds_bar = card.find_child("OddsBar", true, false)
	h._assert_hud("warning: the odds compare Strength, theirs a range (%s / %s)" % [
			(card.find_child("YouText", true, false) as Label).text, (card.find_child("ThemText", true, false) as Label).text],
		odds_bar.you == float(StoryFx.CAMP_STRENGTH) and odds_bar.them_known
		and odds_bar.them_low == float(StoryFx.ENEMY_STRENGTH_LOW) and odds_bar.them_high == float(StoryFx.ENEMY_STRENGTH_HIGH)
		and (card.find_child("YouText", true, false) as Label).text == "You: %d strength" % StoryFx.CAMP_STRENGTH
		and (card.find_child("ThemText", true, false) as Label).text == "Them: %d–%d strength" % [
			StoryFx.ENEMY_STRENGTH_LOW, StoryFx.ENEMY_STRENGTH_HIGH])
	# Their Strength unread: ours is drawn and theirs is a `?`.
	var unseen_arms := StoryFx.sighted(band_id, 3, false)
	(unseen_arms[0] as Dictionary)["has_strength"] = false
	h._hud.update_sighted_armies(unseen_arms)
	await h._settle()
	card = story.threat_card()
	odds_bar = card.find_child("OddsBar", true, false)
	h._assert_hud("warning: their unread Strength is a ? with the not-enough-to-judge tooltip, ours still drawn",
		not odds_bar.them_known and odds_bar.you == float(StoryFx.CAMP_STRENGTH)
		and (card.find_child("ThemText", true, false) as Label).text == HudCampStoryVocab.ODDS_THEM_UNKNOWN
		and odds_bar.tooltip_text.contains("not enough to judge"))
	await h._save("camp_warning_odds_unknown")
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	card = story.threat_card()
	_assert_see_army_link(card, "warning")
	h._hud.update_pending_forks([])
	h._assert_hud("warning: there is no Ready the militia button", card.find_child("ReadyMilitia", true, false) == null)
	(card.find_child("Scouts", true, false) as Button).pressed.emit()
	h._assert_hud("warning: scouts follow that army",
		_expeditions.size() == 1 and int(_expeditions[0].get("follow_unit", 0)) == StoryFx.ENEMY_UNIT)
	await h._settle()
	h._assert_hud("warning: the answered card leaves the stage for an answered row",
		not stage.is_open(HudStageVocab.ID_CAMP_WARNING) and orb._camp_answered.size() == 1)
	orb._on_answer_change_requested(HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_CAMP_WARNING),
		StoryFx.ENEMY_UNIT)
	await h._settle()
	h._assert_hud("warning: Change reopens the card on the stage", stage.is_showing(HudStageVocab.ID_CAMP_WARNING))
	await h._save("camp_warning_change")
	(card.find_child("MeanNoHarm", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("warning: they mean no harm waves the army off", story.threat_card() == null
		and story.map_story()["closing"].is_empty())

## "See their army ›" is on the card and asks for the army's own card; with the army gone from the sighted list the
## card is not rendered at all, so there is no dead link.
func _assert_see_army_link(card: CampThreatCard, mode: String) -> void:
	var link := card.find_child("SeeArmyLink", true, false) as Button
	h._assert_hud("%s: the card links to their army (%s)" % [mode, link.text if link != null else "none"],
		link != null and link.text == HudArmyVocab.SIGHTED_SEE_ARMY_TEXT)
	_seen_armies.clear()
	if link != null:
		link.pressed.emit()
	h._assert_hud("%s: the link asks for that army's card" % mode, _seen_armies == [StoryFx.ENEMY_UNIT])

func _gates(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	var card := story.threat_card()
	h._assert_hud("gates: the card is up", card != null)
	h._assert_hud("gates: the end-turn caption names the camp (%s)" % story.end_turn_caption(),
		story.end_turn_caption().begins_with("End turn · battle at"))
	h._assert_hud("gates: the orb's battle caption chip is shown",
		h._hud.turn_orb_controller().battle_caption() != null and h._hud.turn_orb_controller().battle_caption().visible)
	var chip: Control = h._hud.turn_orb_controller().battle_caption()
	var orb_rect: Rect2 = h._hud.turn_orb.orb_rect()
	var chip_rect: Rect2 = chip.get_global_rect() if chip != null else Rect2()
	h._assert_hud("gates: the caption chip sits left of the orb, touching its gap (%s vs %s)" % [chip_rect, orb_rect],
		chip != null and absf(orb_rect.position.x - chip_rect.end.x - HudCampStoryVocab.CHIP_ORB_GAP) < 1.0
		and absf(chip_rect.get_center().y - orb_rect.get_center().y) < 1.0)
	h._assert_hud("gates: a story card is up", story.is_busy())
	var headline := card.find_child("Headline", true, false) as Label
	h._assert_hud("gates: headline says they attack next turn",
		headline != null and headline.text.contains("They attack next turn."))
	for choice in HudCampStoryVocab.choices_offered(true):
		h._assert_hud("gates: answer card %s" % choice, card.find_child("Choice_%s" % choice, true, false) != null)
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var stage: StageController = h._hud.stage()
	var confirm := card.find_child("Confirm", true, false) as Button
	h._assert_hud("gates: the card has a ✕ (%s)" % HudCampStoryVocab.NOT_NOW_TOOLTIP,
		card.find_child("NotNow", true, false) != null
		and (card.find_child("NotNow", true, false) as Button).tooltip_text == HudCampStoryVocab.NOT_NOW_TOOLTIP)
	h._assert_hud("gates: nothing is picked on a fresh card, so Confirm is off", confirm != null and confirm.disabled
		and String(card._model.get(CampThreatCard.M_CHOICE, "x")) == "")
	h._assert_hud("gates: an unanswered gates question holds End Turn", orb._turn_orb.has_blocking_entry())
	await h._save("camp_gates")
	# The ✕ parks the question; it does not answer it, so End Turn is still held, and the camp's tile brings it back.
	(card.find_child("NotNow", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("gates: the ✕ parks the card on the orb", stage.is_waiting(HudStageVocab.ID_CAMP_GATES)
		and not stage.is_open(HudStageVocab.ID_CAMP_GATES))
	h._assert_hud("gates: a parked question still holds End Turn", orb._turn_orb.has_blocking_entry())
	h._assert_hud("gates: clicking the army's tile brings the card back", story.open_gates_at(StoryFx.CAMP_X, StoryFx.CAMP_Y)
		and stage.is_showing(HudStageVocab.ID_CAMP_GATES))
	_assert_see_army_link(card, "gates")
	(card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_SALLY, true, false) as Button).pressed.emit()
	await h._settle()
	confirm = card.find_child("Confirm", true, false) as Button
	h._assert_hud("gates: clicking an answer only selects it", _orders.is_empty() and confirm != null
		and not confirm.disabled and String(card._model.get(CampThreatCard.M_CHOICE, "")) == HudCampStoryVocab.CHOICE_SALLY)
	await h._save("camp_gates_picked")
	confirm.pressed.emit()
	h._assert_hud("gates: Confirm sending the guard out sends unit_attack (%s)" % [_orders],
		_orders.size() == 1 and int(_orders[0].get(HudArmyVocab.PAYLOAD_ENEMY, 0)) == StoryFx.ENEMY_UNIT)
	await h._settle()
	await h._save("camp_gates_sally")
	var sally := HudCampStoryVocab.odds(HudCampStoryVocab.CHOICE_SALLY, StoryFx.CAMP_STRENGTH, StoryFx.GUARD_STRENGTH, {})
	var hold := HudCampStoryVocab.odds(HudCampStoryVocab.CHOICE_HOLD, StoryFx.CAMP_STRENGTH, StoryFx.GUARD_STRENGTH, {})
	h._assert_hud("gates: a sally's odds use guard_strength (%d), hold's use camp_strength (%d)" % [
			StoryFx.GUARD_STRENGTH, StoryFx.CAMP_STRENGTH],
		sally["you"] == float(StoryFx.GUARD_STRENGTH) and hold["you"] == float(StoryFx.CAMP_STRENGTH)
		and String(sally["you_text"]).contains(str(StoryFx.GUARD_STRENGTH)))
	# A band with one Squad home and one already marching: the sally sends only the home one.
	var roster := StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home")
	var marching: Dictionary = (roster[1] as Dictionary).duplicate()
	marching["id"] = MARCHING_SQUAD_ID
	marching["status"] = "marching"
	roster.append(marching)
	h._hud.update_army(roster)
	_orders.clear()
	# The answer on record is cleared so the choice below is a fresh one, not a re-press of the same answer.
	story._answers.clear()
	story._reopened.clear()
	story._on_choice(HudCampStoryVocab.CHOICE_SALLY)
	h._assert_hud("gates: the sally sends only the Squad at home, not the marching one (%s)" % [_orders],
		_orders.size() == 1 and int(_orders[0].get(HudArmyVocab.PAYLOAD_UNIT, 0)) == StoryFx.HOME_UNIT_ID)
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	# The sally is an answer on record, so Move is a CHANGE: the card reopens first.
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	card = story.threat_card()
	h._assert_hud("gates: a reopened card has the answer on record preselected",
		String(card._model.get(CampThreatCard.M_CHOICE, "")) == HudCampStoryVocab.CHOICE_SALLY)
	await h._settle()
	await h._save("camp_gates_reopened")
	(card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_MOVE, true, false) as Button).pressed.emit()
	(card.find_child("Confirm", true, false) as Button).pressed.emit()
	h._assert_hud("gates: moving the band away begins move targeting", _moves.size() == 1)
	h._hud.update_sighted_armies([])
	await h._settle()
	h._assert_hud("gates: the caption clears once the army is gone", story.end_turn_caption() == "")

## A lone band (no units: no send-out answer, a militia-only Hold line, no link) and a band with a unit (the unit named,
## soldiers and militia, the link to its order of battle).
func _force_variants(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	# The Move answer above armed a destination pick, which suspends the stage: it comes down first.
	h._hud._targeting.cancel_active_targeting()
	var lone := camp.duplicate(true)
	lone["militia"] = LONE_MILITIA
	h._hud.update_band_alerts([lone])
	h._hud.update_army([])
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	var card := story.threat_card()
	h._assert_hud("lone band: the gates card is up", card != null)
	h._assert_hud("lone band: no send-out answer is offered",
		card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_SALLY, true, false) == null
		and card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_HOLD, true, false) != null)
	h._assert_hud("lone band: no link to a force it has not got", card.find_child("OwnForce", true, false) == null)
	var hold_sub := _sub_of(card, HudCampStoryVocab.CHOICE_HOLD)
	h._assert_hud("lone band: Hold says only the militia (%s)" % hold_sub,
		hold_sub == "Up to %d militia stand." % LONE_MILITIA)
	var you := card.find_child("YouText", true, false) as Label
	h._assert_hud("lone band: the odds line follows (%s)" % (you.text if you != null else "none"),
		you != null and you.text == HudCampStoryVocab.ODDS_YOU_FORMAT % HudArmyVocab.grouped(StoryFx.CAMP_STRENGTH))
	await h._save("camp_gates_lone")
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await h._settle()
	card = story.threat_card()
	var sally_title := _title_of(card, HudCampStoryVocab.CHOICE_SALLY)
	h._assert_hud("band with a unit: the send-out answer names it (%s)" % sally_title, sally_title == "Send out Ashfell Squad")
	hold_sub = _sub_of(card, HudCampStoryVocab.CHOICE_HOLD)
	h._assert_hud("band with a unit: Hold says soldiers and militia (%s)" % hold_sub,
		hold_sub == "%d soldiers and up to %d militia stand." % [StoryFx.HOME_WARRIORS, LONE_MILITIA])
	var link := card.find_child("OwnForce", true, false) as Button
	h._assert_hud("band with a unit: the link to the force is there", link != null)
	var opened: Array = []
	story.own_force_requested.connect(func(unit_id: int) -> void: opened.append(unit_id))
	link.pressed.emit()
	h._assert_hud("band with a unit: the link opens the camp's first unit (%s)" % [opened],
		opened == [StoryFx.HOME_UNIT_ID])
	await h._save("camp_gates_force")
	var verdict := HudCampStoryVocab.force_phrase(0, 10)
	h._assert_hud("a band with no soldiers: the verdict names only its militia (%s)" % verdict, verdict == "10 militia")
	h._hud.update_sighted_armies([])
	h._hud.update_band_alerts([camp])
	await h._settle()

const LONE_MILITIA := 6
const FOUGHT_BATTLE_ID := 9001

func _sub_of(card: Control, choice: String) -> String:
	var box := card.find_child("Choice_%s" % choice, true, false)
	return String((box.find_child("ChoiceSub", true, false) as Label).text) if box != null else ""

func _title_of(card: Control, choice: String) -> String:
	var box := card.find_child("Choice_%s" % choice, true, false)
	return String((box.find_child("ChoiceTitle", true, false) as Label).text) if box != null else ""

## An army that has fought at a camp is no longer "heading" there: the warning goes, until a world reset.
func _fought_ends_warning(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	var sighted: Array = StoryFx.sighted(band_id, 3, false)
	h._hud.update_sighted_armies(sighted)
	await h._settle()
	h._assert_hud("fought: the army heading in raises the warning", not story.warning_subject().is_empty())
	var battle: Dictionary = StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD, StoryFx.ROUND_COUNT)
	battle[HudBattleVocab.BATTLE_ID_KEY] = FOUGHT_BATTLE_ID
	battle[HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY] = StoryFx.ENEMY_UNIT
	battle["round_log"] = []
	h._hud.update_battles([battle])
	await h._settle()
	h._assert_hud("fought: the army that fought at the camp no longer warns",
		story.warning_subject().is_empty() and story.map_story()["closing"].is_empty())
	h._assert_hud("fought: the rule is a pure static over the record",
		HudCampStoryVocab.closing_armies(sighted, {}, {}).size() == 1
		and HudCampStoryVocab.closing_armies(sighted, {}, {StoryFx.ENEMY_UNIT: {band_id: true}}).is_empty()
		and HudCampStoryVocab.closing_armies(sighted, {}, {StoryFx.ENEMY_UNIT: {band_id + 1: true}}).size() == 1)
	if story.aftermath_card() != null:
		(story.aftermath_card().find_child("Dismiss", true, false) as Button).pressed.emit()
	h._hud.update_battles([])
	await h._settle()
	story.set_turn(story._turn + 1)
	h._assert_hud("fought: a turn change does not bring the warning back", story.warning_subject().is_empty())
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(sighted)
	await h._settle()
	h._assert_hud("fought: a world reset clears the record", not story.warning_subject().is_empty())
	h._hud.update_sighted_armies([])
	await h._settle()

const SECOND_CAMP_ID_OFFSET := 100
const SECOND_CAMP_X_OFFSET := 20
const SECOND_CAMP_NAME := "Millstone"
const SECOND_GATES_UNIT := 79

## Two camps with an army at their gates: each orb row carries its camp and opens THAT camp's card.
func _two_camps_at_the_gates(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	var second := camp.duplicate(true)
	second["band_id"] = band_id + SECOND_CAMP_ID_OFFSET
	second["entity"] = int(camp.get("entity", 0)) + SECOND_CAMP_ID_OFFSET
	second["name"] = SECOND_CAMP_NAME
	second["current_x"] = StoryFx.CAMP_X + SECOND_CAMP_X_OFFSET
	var armies: Array = StoryFx.sighted(band_id, 1, true)
	var other: Dictionary = (armies[0] as Dictionary).duplicate()
	other["unit"] = SECOND_GATES_UNIT
	other["x"] = int(second["current_x"]) - 1
	other["toward_band"] = int(second["band_id"])
	other["toward_band_name"] = SECOND_CAMP_NAME
	armies.append(other)
	h._hud.update_band_alerts([camp, second])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(armies)
	await h._settle()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var rows: Array = orb._gates_blocking_attention()
	h._assert_hud("two camps: one blocking row per camp, each carrying its camp (%d)" % rows.size(),
		rows.size() == 2 and int(rows[1][HudAttentionVocab.ATTENTION_PANEL_SUBJECT]) == int(second["band_id"])
		and int(rows[0][HudAttentionVocab.ATTENTION_PANEL_SUBJECT]) == band_id and orb._turn_orb.has_blocking_entry())
	var kind := HudAttentionVocab.waiting_kind(HudStageVocab.ID_CAMP_GATES)
	orb._on_turn_orb_panel_requested(kind, int(second["band_id"]))
	await h._settle()
	var card := story.threat_card()
	var headline := card.find_child("Headline", true, false) as Label if card != null else null
	h._assert_hud("two camps: the second camp's row opens the second camp's card (%s)"
		% (headline.text if headline != null else "none"), headline != null and headline.text.contains(SECOND_CAMP_NAME))
	await h._save("camp_gates_second_camp")
	orb._on_turn_orb_panel_requested(kind, band_id)
	await h._settle()
	headline = story.threat_card().find_child("Headline", true, false) as Label
	h._assert_hud("two camps: the first camp's row opens the first camp's card (%s)" % headline.text,
		headline.text.contains(String(camp["name"])) and not headline.text.contains(SECOND_CAMP_NAME))
	story.reset_world_state()
	h._hud.update_band_alerts([camp])
	h._hud.update_sighted_armies([])
	await h._settle()

## Parking a card REOPENED over an answer (the card's ✕ or the strip's Not now) leaves the answered row as its only row.
func _parked_reopened_leaves_no_waiting_row(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	story._on_ignore()
	story.change_answer(HudStageVocab.ID_CAMP_WARNING, StoryFx.ENEMY_UNIT)
	await h._settle()
	(story.threat_card().find_child("NotNow", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("parked reopened warning: no waiting question, the answered row stays",
		not stage.is_waiting(HudStageVocab.ID_CAMP_WARNING) and not stage.is_open(HudStageVocab.ID_CAMP_WARNING)
		and orb._camp_answered.size() == 1)
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	story._on_choice(HudCampStoryVocab.CHOICE_HOLD)
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	await h._settle()
	stage.not_now(HudStageVocab.ID_CAMP_GATES)
	await h._settle()
	h._assert_hud("parked reopened gates (the strip's Not now): no waiting question, the answered row stays",
		not stage.is_waiting(HudStageVocab.ID_CAMP_GATES) and orb._camp_answered.size() >= 1
		and not orb._turn_orb.has_blocking_entry())
	h._hud.update_sighted_armies([])
	story.reset_world_state()
	await h._settle()

## A warning's answer stands for its army across turns, until the situation changes.
func _warning_answers_stand(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var recon := StoryFx.recon_party(band_id)
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_band_alerts([camp])
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	story._on_scouts()
	await h._settle()
	h._assert_hud("standing: Send recon answers the warning", story.threat_card() == null and orb._camp_answered.size() == 1)
	var turn: int = story._turn + 1
	story.set_turn(turn)
	h._hud.update_band_alerts([camp, recon])
	await h._settle()
	h._assert_hud("standing: a turn later the answered army is not asked again and its answered row stays",
		story.warning_subject().is_empty() and story.threat_card() == null and orb._camp_answered.size() == 1)
	h._hud.update_band_alerts([camp])
	await h._settle()
	h._assert_hud("standing: the recon party gone, the warning asks again and the answered row goes",
		not story.warning_subject().is_empty() and orb._camp_answered.is_empty()
		and story.threat_card() != null)
	# They mean no harm, then the army stops closing on the camp, then closes again.
	story._on_ignore()
	story.set_turn(turn + 1)
	await h._settle()
	h._assert_hud("standing: a waved-off army stays waved off across a turn",
		story.warning_subject().is_empty() and story._ignored.has(StoryFx.ENEMY_UNIT))
	var passing: Array = StoryFx.sighted(band_id, 3, false)
	(passing[0] as Dictionary)["toward_band_name"] = ""
	(passing[0] as Dictionary)["toward_band"] = 0
	h._hud.update_sighted_armies(passing)
	await h._settle()
	h._assert_hud("standing: an army that stops closing drops the answer and the wave-off",
		orb._camp_answered.is_empty() and not story._ignored.has(StoryFx.ENEMY_UNIT))
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	h._assert_hud("standing: closing again, it is asked again", not story.warning_subject().is_empty())
	# An answered army that reaches the gates hands over to the gates card.
	story._on_ignore()
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	h._assert_hud("standing: at the gates the warning's answer is gone, the wave-off kept for the gates card to read",
		story._answer_for(HudStageVocab.ID_CAMP_WARNING, StoryFx.ENEMY_UNIT).is_empty()
		and story._ignored.has(StoryFx.ENEMY_UNIT))
	h._hud.update_sighted_armies([])
	story.reset_world_state()
	h._hud.update_band_alerts([camp])
	await h._settle()

## Call for help is a LINK on both threat cards, like Your force: it answers nothing, leaves the card up and Confirm as it was,
## and opens the order of battle in help mode for the camp with the army named (units are only ever picked in the chart).
func _call_for_help(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud._targeting.cancel_active_targeting()
	var oob = h._hud.order_of_battle()
	oob.close()
	h._hud.battles().close_battle_panel()
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	_orders.clear()
	var requests: Array = []
	story.help_requested.connect(func(request: Dictionary) -> void: requests.append(request))
	# The warning card: the army is two turns away.
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	var card := story.threat_card()
	var link := card.find_child("CallForHelp", true, false) as Button
	h._assert_hud("help: the warning card carries the Call for help link (%s)" % (link.text if link != null else "none"),
		link != null and link.text == HudCampStoryVocab.HELP_LINK)
	h._assert_hud("help: no tick list, no help answer box on the card",
		card.find_child("HelpList", true, false) == null and card.find_child("Choice_help", true, false) == null)
	await h._save("camp_warning_help_link")
	link.pressed.emit()
	await h._settle()
	h._assert_hud("help: the link answers nothing and the warning card stays",
		story.threat_card() != null and story.threat_card().visible and _orders.is_empty()
		and h._hud.turn_orb_controller()._camp_answered.is_empty())
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("help: it opens the order of battle in help mode for the camp (%s)" % [requests],
		requests.size() == 1 and int(requests[0][HudArmyVocab.HELP_BAND_KEY]) == band_id and oob.is_open() and not oob.help().is_empty())
	var banner := view.find_child(HudArmyVocab.HELP_BANNER_TEXT_NAME, true, false) as Label
	var expected := "Call for help · %s" % HudFormat.band_name(camp)
	h._assert_hud("help: the banner reads '%s' (got '%s')" % [expected, banner.text if banner != null else "none"],
		banner != null and banner.text == expected)
	oob.close()
	h._assert_hud("help: closing the order of battle leaves help mode", oob.help().is_empty())
	# The gates card: the army is here.
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	h._hud.stage().bring_forward(HudStageVocab.ID_CAMP_GATES)
	await h._settle()
	card = story.threat_card()
	link = card.find_child("CallForHelp", true, false) as Button
	h._assert_hud("help: the gates card carries the link too, beside Your force",
		link != null and card.find_child("OwnForce", true, false) != null)
	h._assert_hud("help: Confirm is not the link's business (still off with nothing picked)",
		(card.find_child("Confirm", true, false) as Button).disabled)
	await h._save("camp_gates_help_link")
	link.pressed.emit()
	await h._settle()
	view = oob.view_node()
	banner = view.find_child(HudArmyVocab.HELP_BANNER_TEXT_NAME, true, false) as Label
	expected = "Call for help · %s" % HudFormat.band_name(camp)
	h._assert_hud("help: at the gates the banner reads the same '%s' (got '%s')" % [expected, banner.text if banner != null else "none"],
		banner != null and banner.text == expected)
	h._assert_hud("help: the gates question is still unanswered",
		h._hud.turn_orb_controller()._camp_answered.is_empty() and story.threat_card() != null)
	await h._save("camp_gates_help_oob")
	oob.close()
	# A unit of ours walking to the camp: the link reads Call for help ✓ (derived from the unit rows) and still opens help mode.
	h._assert_hud("help: the link reads '%s' before anyone walks" % HudCampStoryVocab.HELP_LINK,
		(story.threat_card().find_child("CallForHelp", true, false) as Button).text == HudCampStoryVocab.HELP_LINK)
	var walking := StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home")
	for unit in walking:
		if int(unit["id"]) == StoryFx.HOME_UNIT_ID:
			unit["has_station"] = true
			unit["station_band"] = band_id + 1
			unit["walking_to"] = band_id
			unit["walk_turns_left"] = 1
	h._hud.update_army(walking)
	await h._settle()
	link = story.threat_card().find_child("CallForHelp", true, false) as Button
	h._assert_hud("help: a unit walking to the camp makes the link read '%s' (got '%s')" % [HudCampStoryVocab.HELP_LINK_DONE, link.text],
		link.text == HudCampStoryVocab.HELP_LINK_DONE)
	await h._save("camp_gates_help_answered")
	link.pressed.emit()
	await h._settle()
	h._assert_hud("help: the ticked link still opens help mode", oob.is_open() and not oob.help().is_empty())
	oob.close()
	h._hud.update_sighted_armies([])
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await h._settle()

func _replays(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	h._hud.update_battles([StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN, StoryFx.ROUND_COUNT)])
	await h._settle()
	var overlay := story.replay_overlay()
	h._assert_hud("replay: the overlay plays", overlay != null)
	h._assert_hud("replay: a story card is up while it plays", story.is_busy())
	overlay.show_frame(1)
	await h._settle()
	await h._save("camp_replay_round2")
	overlay.skip()
	await h._settle()
	h._assert_hud("replay: a skip finishes it", overlay.is_done())
	await h._save("camp_replay_verdict")
	var cost := overlay.find_child("SeeCost", true, false) as Button
	h._assert_hud("replay: See what it cost is offered", cost != null and cost.visible)
	cost.pressed.emit()
	await h._settle()
	h._assert_hud("replay: See what it cost closes it and opens the aftermath",
		story.replay_overlay() == null and story.aftermath_card() != null)
	h._assert_hud("replay: the aftermath is shown over the battle panel, which stays one Back behind it",
		h._hud.stage().showing_id() == HudStageVocab.ID_AFTERMATH)
	h._assert_hud("replay: the aftermath is on the stage", h._hud.stage().is_showing(HudStageVocab.ID_AFTERMATH))
	await h._save("camp_aftermath")
	(story.aftermath_card().find_child("Dismiss", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("replay: the aftermath dismisses", story.aftermath_card() == null)
	h._hud.update_battles([StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD, StoryFx.SOLE_ROUND)])
	await h._settle()
	var one := story.replay_overlay()
	h._assert_hud("replay: a one-round battle still plays", one != null and not one.is_done())
	one.skip()
	await h._settle()
	await h._save("camp_replay_one_round")
	one.cost_requested.emit()
	await h._settle()
	(story.aftermath_card().find_child("Dismiss", true, false) as Button).pressed.emit()
	await h._settle()

func _aftermath(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	var turn: int = h._hud._band_labor.current_turn()
	h._hud.update_occupations(StoryFx.occupations(band_id, String(camp["name"]), turn + 2))
	var troop_units := StoryFx.units(band_id, 4, StoryFx.HOME_WARRIORS, 4, true, "home", 2)
	# The broken Squad fought LAST turn and the home one THIS turn, so the frame shows both of those wordings.
	for troop_unit in troop_units:
		if int(troop_unit["id"]) == 4:
			troop_unit["last_battle_turn"] = turn - 1
		elif int(troop_unit["id"]) == StoryFx.HOME_UNIT_ID:
			troop_unit["last_battle_turn"] = turn
	h._hud.update_army(troop_units)
	h._hud.battles().close_battle_panel()
	h._hud.order_of_battle().open_view()
	await h._settle()
	var panel = h._hud.order_of_battle().view_node()
	h._assert_hud("troops: the order of battle shows a status bar per unit",
		panel != null and panel.find_children("TroopBar", "", true, false).size() >= 1)
	h._assert_hud("troops: a broken unit shows its cross", panel.find_children("BrokenMark", "", true, false).size() >= 1)
	var home_unit: Dictionary = StoryFx.units(band_id, 4, StoryFx.HOME_WARRIORS, 4, true, "home", 2)[2]
	var shares := HudCampStoryVocab.troop_shares(home_unit)
	h._assert_hud("troops: the bar carries a wounded segment (%s)" % str(shares), shares.size() == 3 and float(shares[2]) > 0.0)
	h._assert_hud("troops: the tooltip says who is wounded", HudCampStoryVocab.troop_tip(home_unit).contains("2 are wounded"))
	var lines: Array = []
	for label in panel.find_children("TroopStatusLine", "Label", true, false):
		lines.append((label as Label).text)
	h._assert_hud("troops: the box lines read 'Broken · all N fell last turn' and 'Held the camp · 4 fell this turn' (%s)"
		% str(lines), lines.has("Broken · all %d fell last turn" % StoryFx.HOME_WARRIORS)
		and lines.has("Held the camp · 4 fell this turn"))
	h._assert_hud("troops: a broken box carries the cross and no 'Routed' word beside the bar",
		panel.find_children("RoutedMark", "", true, false).is_empty())
	var fell := {"has_battle": true, "routed": true, "fallen_last_battle": 9, "strength_last_battle": 12, "soldiers_want": 12, "last_battle_turn": 2,
		"warriors": 3, "status": "home"}
	h._assert_hud("troops: a battle three turns back reads 'Broken · 9 fell on turn 2'",
		HudCampStoryVocab.troop_status(fell, 5) == "Broken · 9 fell on turn 2")
	h._assert_hud("troops: the same battle one turn back reads 'last turn', and on the turn itself 'this turn'",
		HudCampStoryVocab.troop_status(fell, 3) == "Broken · 9 fell last turn"
		and HudCampStoryVocab.troop_status(fell, 2) == "Broken · 9 fell this turn")
	await h._save("camp_troop_status")
	h._hud.order_of_battle().close()
	h._assert_hud("occupied: the map flags the camp", story.map_story()["occupied"].size() == 1)
	h._hud._bandpanel.render_band(camp)
	await h._settle()
	var banner = h._hud._bandpanel.find_child("OccupiedBanner", true, false) if h._hud._bandpanel.has_method("find_child") \
		else null
	h._assert_hud("occupied: the band panel opens on the OCCUPIED banner", get_banner() != null)
	await h._save("camp_occupied_band")
	await _wounds(story, camp)
	await _recon_sighted(story, band_id)

func get_banner() -> Node:
	return h._hud.get_tree().root.find_child("OccupiedBanner", true, false)

## The band panel's wounded line (amber, one line) and its absence at zero.
func _wounds(story: CampStoryController, camp: Dictionary) -> void:
	h._hud.update_occupations([])
	var hurt := camp.duplicate(true)
	hurt["wounded"] = StoryFx.WOUNDED
	hurt["unfit_to_fight"] = StoryFx.UNFIT
	hurt["unable_to_work"] = StoryFx.UNABLE
	h._hud._bandpanel.render_band(hurt)
	await h._settle()
	var row := h._hud.get_tree().root.find_child(HudWorkVocab.WOUNDS_ROW_NODE, true, false) as Label
	h._assert_hud("wounds: the band panel shows the wounded line (%s)" % (row.text if row != null else "none"),
		row != null and row.text == HudWorkVocab.WOUNDS_ROW_FORMAT % [StoryFx.WOUNDED, StoryFx.UNFIT, StoryFx.UNABLE])
	await h._save("band_wounded")
	var well := camp.duplicate(true)
	well["wounded"] = 0
	well["unfit_to_fight"] = 0
	well["unable_to_work"] = 0
	h._hud._bandpanel.render_band(well)
	await h._settle()
	h._assert_hud("wounds: the line hides when all three are 0",
		h._hud.get_tree().root.find_child(HudWorkVocab.WOUNDS_ROW_NODE, true, false) == null)

## An enemy recon party in sight is a target like an army, and its event is worded "Recon sighted".
func _recon_sighted(story: CampStoryController, band_id: int) -> void:
	h._hud.update_sighted_armies([StoryFx.scouts()])
	await h._settle()
	var targets: Array = h._hud.order_of_battle()._targetable()
	h._assert_hud("recon: a sighted recon party is targetable", targets.size() == 1
		and int(targets[0].get("unit", 0)) == StoryFx.SCOUTS_UNIT)
	h._assert_hud("recon: it never raises a camp warning", story.threat_card() == null)
	h._assert_hud("recon sighted is a Notable event",
		HudEventVocab.RUNG_BY_KIND[HudEventVocab.KIND_SCOUTS_SIGHTED] == HudEventVocab.RUNG_NOTABLE
		and HudEventVocab.SCOUTS_SIGHTED_LABEL == "Recon sighted")
	h._hud.update_sighted_armies([])
	await h._settle()

const SECOND_ARMY_UNIT := 78
const SECOND_ARMY_AWAY := 6

## Two armies closing on one camp: answers are per army, Change reopens THAT army's card with its answer outlined.
func _two_armies(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var armies: Array = StoryFx.sighted(band_id, 3, false)
	var second: Dictionary = (armies[0] as Dictionary).duplicate()
	second["unit"] = SECOND_ARMY_UNIT
	second["unit_name"] = "Second company"
	second["x"] = StoryFx.CAMP_X - SECOND_ARMY_AWAY
	second["hexes_away"] = SECOND_ARMY_AWAY
	second["turns_to_reach"] = SECOND_ARMY_AWAY - 1
	armies.append(second)
	h._hud.update_sighted_armies(armies)
	await h._settle()
	h._assert_hud("two armies: the nearest is asked about first",
		int(story._warning_target()["army"]["unit"]) == StoryFx.ENEMY_UNIT)
	story._on_ignore()
	await h._settle()
	h._assert_hud("two armies: after answering A, B's warning shows",
		int(story._warning_target()["army"]["unit"]) == SECOND_ARMY_UNIT
		and (stage.is_open(HudStageVocab.ID_CAMP_WARNING) or stage.is_waiting(HudStageVocab.ID_CAMP_WARNING)))
	story.change_answer(HudStageVocab.ID_CAMP_WARNING, StoryFx.ENEMY_UNIT)
	await h._settle()
	var card := story.threat_card()
	h._assert_hud("two armies: Change on A's row reopens A's card with its answer outlined",
		int(story._warning_target()["army"]["unit"]) == StoryFx.ENEMY_UNIT and card != null
		and String(card._model.get(CampThreatCard.M_ANSWER, "")) == HudCampStoryVocab.CHOICE_IGNORE)
	story._on_ignore()
	await h._settle()
	h._assert_hud("two armies: settling A's change returns to B",
		int(story._warning_target()["army"]["unit"]) == SECOND_ARMY_UNIT)
	story._on_ignore()
	await h._settle()
	h._assert_hud("two armies: answering B leaves A's row in place, one row each (%d)" % orb._camp_answered.size(),
		orb._camp_answered.size() == 2)
	h._hud.update_sighted_armies([])
	await h._settle()

## Changing a Move answer cancels the travel order only when a move was actually ordered.
## Two answers that read back wrong: a waved-off army that reaches the gates still shows the "You took them for friends"
## line on the gates card, and Change on a confirmed Send-out reopens with Send-out offered and selected though its units
## are now away.
func _review_fixes(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	story._on_ignore()
	await h._settle()
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	h._hud.stage().bring_forward(HudStageVocab.ID_CAMP_GATES)
	await h._settle()
	var sub := story.threat_card().find_child("Sub", true, false) as Label
	h._assert_hud("ignored: a waved-off army at the gates shows '%s' (got '%s')" % [HudCampStoryVocab.GATES_SUB_IGNORED, sub.text if sub != null else "none"],
		sub != null and sub.text == HudCampStoryVocab.GATES_SUB_IGNORED)
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	story._on_choice(HudCampStoryVocab.CHOICE_SALLY)
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "marching"))
	await h._settle()
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	await h._settle()
	var card := story.threat_card()
	var sally := card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_SALLY, true, false) as Button
	h._assert_hud("change: after Send-out, Change reopens with Send-out still offered and selected (title '%s')" % (
			(sally.find_child("ChoiceTitle", true, false) as Label).text if sally != null else "none"),
		sally != null and String(card._model.get(CampThreatCard.M_CHOICE, "")) == HudCampStoryVocab.CHOICE_SALLY
		and (sally.find_child("ChoiceTitle", true, false) as Label).text == "Send out Ashfell Squad")
	story.reset_world_state()
	h._hud.update_sighted_armies([])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await h._settle()

func _move_undo(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	var cancels: Array = []
	var orders: Array = []
	var on_cancel := func(band: Dictionary) -> void: cancels.append(band)
	var on_order := func(band: Dictionary, scope: String) -> void: orders.append(scope)
	story.cancel_travel_requested.connect(on_cancel)
	h._hud.cancel_order_requested.connect(on_order)
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	story._on_choice(HudCampStoryVocab.CHOICE_MOVE)
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	story._on_choice(HudCampStoryVocab.CHOICE_HOLD)
	h._assert_hud("move undo: Move->Hold with no completed pick cancels no order (%d)" % cancels.size(), cancels.is_empty())
	var entity := int(camp.get("entity", -1))
	story._answers.clear()
	story._reopened.clear()
	story._on_choice(HudCampStoryVocab.CHOICE_MOVE)
	h._hud._band_labor.record_pending_move(entity, StoryFx.CAMP_X + 3, StoryFx.CAMP_Y)
	h._assert_hud("move undo: precondition: the move is pending",
		(h._hud._band_labor.pending_labor().get(entity, {}) as Dictionary).has("move"))
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	story._on_choice(HudCampStoryVocab.CHOICE_HOLD)
	h._assert_hud("move undo: Move->Hold after a completed pick cancels exactly one travel order (%s)" % [orders],
		cancels.size() == 1 and orders == [HudCampStoryVocab.CANCEL_SCOPE_TRAVEL])
	h._assert_hud("move undo: …and the optimistic pending move is gone",
		not (h._hud._band_labor.pending_labor().get(entity, {}) as Dictionary).has("move"))
	story.cancel_travel_requested.disconnect(on_cancel)
	h._hud.cancel_order_requested.disconnect(on_order)
	h._hud.update_sighted_armies([])
	await h._settle()
