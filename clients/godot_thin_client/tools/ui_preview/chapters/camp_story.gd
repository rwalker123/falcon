extends RefCounted

## The camp-under-attack story (`docs/plan_battles.md`): event rows in plain words, and the narrative fork that
## WAITS while a battle surface is up (held behind a chip; End Turn asks it first, then ends the turn).

const EXPECTED_CHECKPOINTS := 261
## A second Squad of the camp, already out on a march, for the sally-sends-only-home claim.
const MARCHING_SQUAD_ID := 9

const ROUND_DETAIL := "band=3 battle=7 rounds=1 killed=6 wounded=1 theirs_killed=4 theirs_wounded=1"
const BROKE_DETAIL := "battle=7 group=army index=0"
const ENDED_DETAIL := "band=3 battle=7 outcome=CampTaken rounds=2"
const FORK_BEAT := "sedentarization.soft_drift"

const NeedV = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")

var h
var _advances := 0
var _answers := 0

## The list this chapter stood up, where the walk left none.
var _own_panel: BandCityPanel = null

func run(harness) -> void:
	h = harness
	_assert_event_phrases()
	await _fork_waits()
	await _story()
	if _own_panel != null:
		h._hud.set_band_city_panel(null)
		_own_panel.queue_free()
		await h._settle()

func _assert_event_phrases() -> void:
	var round_text := EventWords.detail_phrase(ROUND_DETAIL, HudEventVocab.KIND_BATTLE_ROUND)
	h._assert_hud("a battle round reads in words (%s)" % round_text,
		round_text == "6 of yours dead, 1 wounded · 4 of theirs dead, 1 wounded")
	h._assert_hud("a battle round shows no engine fields",
		not (round_text.contains("0.597") or round_text.contains("hidden") or round_text.contains("Index")
		or round_text.contains("killed")))
	var one_sided := EventWords.detail_phrase("killed=0 wounded=0 theirs_killed=2 theirs_wounded=0",
		HudEventVocab.KIND_BATTLE_ROUND)
	h._assert_hud("a side that lost nobody says nothing (%s)" % one_sided, one_sided == "2 of theirs dead")
	var broke_text := EventWords.detail_phrase(BROKE_DETAIL, HudEventVocab.KIND_BATTLE_GROUP_BROKE)
	h._assert_hud("a group-broke row shows no index", not broke_text.contains("index") and not broke_text.contains("0"))
	var ended_text := EventWords.detail_phrase(ENDED_DETAIL, HudEventVocab.KIND_BATTLE_ENDED)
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
	h._assert_hud("an unanswered fork blocks the orb", Probe.blocks(h._hud))
	orb._on_fork_answer_selected({"beat_id": FORK_BEAT, "choice_id": "yes_trail"})
	await h._settle()
	h._assert_hud("answering sends the answer and leaves the stage, it does not end the turn",
		_answers == 1 and _advances == 0 and not stage.is_open(HudStageVocab.ID_FORK))
	h._assert_hud("the answered fork no longer blocks", not Probe.blocks(h._hud))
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
	h._assert_hud("warning: the map has a camp outline and an arrow for it", story.map_story()["closing"].size() == 1)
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
	h._assert_hud("gates: while the question is unanswered the orb reads `Answer` (%s)" % h._hud.turn_orb.word(),
		h._hud.turn_orb.word() == "Answer")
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
	h._assert_hud("gates: an unanswered gates question holds End Turn", Probe.blocks(h._hud))
	await h._save("camp_gates")
	# The ✕ parks the question; it does not answer it, so End Turn is still held, and the camp's tile brings it back.
	(card.find_child("NotNow", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("gates: the ✕ parks the card on the orb", stage.is_waiting(HudStageVocab.ID_CAMP_GATES)
		and not stage.is_open(HudStageVocab.ID_CAMP_GATES))
	h._assert_hud("gates: a parked question still holds End Turn", Probe.blocks(h._hud))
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

const FIELD_NAMES := ["Order_", "Pursue_", "Front_"]

## Every live control the panel could carry: an order button, a pursue mark, a front pick.
func _live_controls(panel: Control) -> Array:
	var out: Array = []
	for prefix in FIELD_NAMES:
		out.append_array(panel.find_children(prefix + "*", "Button", true, false))
	return out

## The `battle_round` feed detail the sim would write for `tally`, from the receiving people's point of view.
func _feed_detail(tally: Dictionary) -> String:
	return "band=3 battle=7 rounds=1 killed=%d wounded=%d theirs_killed=%d theirs_wounded=%d" % [
		tally[HudCampStoryVocab.LOSS_YOURS_DEAD], tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED],
		tally[HudCampStoryVocab.LOSS_THEIRS_DEAD], tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED]]

## What the field box says for one side, `[dead, wounded]` as the words it shows.
func _side_words(panel: BattlePanel, column: String) -> Array:
	var side := panel.find_child(column, true, false)
	return [(side.find_child("Dead", true, false) as Label).text, (side.find_child("Wounded", true, false) as Label).text]

func _words_of(dead: int, wounded: int) -> Array:
	return [HudCampStoryVocab.LOSS_DEAD_FORMAT % dead, HudCampStoryVocab.LOSS_WOUNDED_FORMAT % wounded]

## **ONE COUNT, ONE PANEL**: the replay's per-round deltas sum to the cost, which is the feed's numbers, and the field box says the
## same once the replay is in.
func _assert_one_count(label: String, panel: BattlePanel, battle: Dictionary) -> void:
	var tally := HudCampStoryVocab.losses(battle, true, {})
	var sum := HudCampStoryVocab.zero_losses()
	for frame in panel.replay_frames():
		sum[HudCampStoryVocab.LOSS_YOURS_DEAD] += int(frame["you_dead"])
		sum[HudCampStoryVocab.LOSS_YOURS_WOUNDED] += int(frame["you_wounded"])
		sum[HudCampStoryVocab.LOSS_THEIRS_DEAD] += int(frame["them_dead"])
		sum[HudCampStoryVocab.LOSS_THEIRS_WOUNDED] += int(frame["them_wounded"])
	h._assert_hud("%s: the replay's rounds sum to the cost (%s vs %s)" % [label, sum, tally], sum == tally)
	var yours := _side_words(panel, "You")
	var theirs := _side_words(panel, "Them")
	h._assert_hud("%s: the field box reads the same tally (%s / %s)" % [label, yours, theirs],
		yours == _words_of(int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]), int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED]))
		and theirs == _words_of(int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]), int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED])))
	var want_cost := HudCampStoryVocab.FIELD_VERDICT_COST_SEPARATOR.join([
		HudCampStoryVocab.cost_line(HudCampStoryVocab.COST_YOURS_FORMAT, int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]),
			int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED])),
		HudCampStoryVocab.cost_line(HudCampStoryVocab.COST_THEIRS_FORMAT, int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]),
			int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED]))])
	var cost := panel.find_child("VerdictCost", true, false) as Label
	h._assert_hud("%s: the verdict overlay's cost line reads it too (%s)" % [label, cost.text if cost else "none"],
		cost != null and cost.text == want_cost)
	var phrase := EventWords.detail_phrase(_feed_detail(tally), HudEventVocab.KIND_BATTLE_ROUND)
	var feed_yours := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_YOURS_DEAD_FORMAT,
		HudEventVocab.BATTLE_YOURS_WOUNDED_FORMAT, int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]),
		int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED]))
	var feed_theirs := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_THEIRS_DEAD_FORMAT,
		HudEventVocab.BATTLE_THEIRS_WOUNDED_FORMAT, int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]),
		int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED]))
	var feed_parts: Array = []
	for part in [feed_yours, feed_theirs]:
		if part != "":
			feed_parts.append(part)
	h._assert_hud("%s: the feed reads the same numbers (%s)" % [label, phrase],
		phrase == HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(feed_parts)
		and phrase.contains("%d of yours dead" % int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]))
		and phrase.contains("%d of theirs dead" % int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD])))

## The battle as it stood after round `rounds` (1-based), read off the round log's cumulative ledgers: what the log says each side
## had lost by then, through the SAME `losses` count.
func _ledger_after(battle: Dictionary, rounds: int) -> Dictionary:
	if rounds <= 0:
		return HudCampStoryVocab.zero_losses()
	var entry: Dictionary = (battle["round_log"] as Array)[rounds - 1]
	var copy: Dictionary = battle.duplicate(true)
	var groups: Array = copy[HudBattleVocab.BATTLE_GROUPS_KEY]
	for index in range(groups.size()):
		var ledger: Dictionary = entry["groups"][index]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
	copy["hidden_killed"] = entry["hidden_killed"]
	copy["hidden_wounded"] = entry["hidden_wounded"]
	return HudCampStoryVocab.losses(copy, true, {})

## **THE CLOCK IS THE ONE COUNT'S**: at every round boundary and at the end each side's numbers are the round log's cumulative
## ledgers, and the standing figure is what is left.
func _assert_boundaries(label: String, panel: BattlePanel, battle: Dictionary) -> void:
	var rounds := panel.replay_frames().size()
	var ok := true
	var bad := ""
	for k in range(rounds + 1):
		panel.set_replay_time(float(k) * HudCampStoryVocab.REPLAY_ROUND_SECONDS)
		var want := _ledger_after(battle, k)
		var yours := _side_words(panel, "You")
		var theirs := _side_words(panel, "Them")
		if yours != _words_of(int(want[HudCampStoryVocab.LOSS_YOURS_DEAD]), int(want[HudCampStoryVocab.LOSS_YOURS_WOUNDED])) \
				or theirs != _words_of(int(want[HudCampStoryVocab.LOSS_THEIRS_DEAD]), int(want[HudCampStoryVocab.LOSS_THEIRS_WOUNDED])):
			ok = false
			bad = "round %d: %s / %s vs %s" % [k, yours, theirs, want]
			break
	h._assert_hud("%s: at every round boundary the field box equals the round log's cumulative ledgers (%s)" % [label, bad], ok)
	panel.set_replay_time(0.0)
	h._assert_hud("%s: at the start everyone stands (%s of %s)" % [label, _stand(panel, "You"), _of(panel, "You")],
		_stand(panel, "You") == panel.replay_frames()[0]["you_start"] and _stand(panel, "Them") == panel.replay_frames()[0]["them_start"])

func _stand(panel: BattlePanel, column: String) -> int:
	return int((panel.find_child(column, true, false).find_child("Stand", true, false) as Label).text)

func _of(panel: BattlePanel, column: String) -> String:
	return (panel.find_child(column, true, false).find_child("Of", true, false) as Label).text

## **THE PANEL IS ITS FULL SIZE FROM THE FIRST FRAME**: no node is added as the replay plays, and the card's size and place never move.
func _assert_fixed_size(label: String, panel: BattlePanel) -> void:
	panel.set_replay_time(0.0)
	var nodes := panel.find_children("*", "", true, false).size()
	var size := panel.size
	var position := panel.position
	var flashes := 0
	var total := panel.replay_total()
	var step := total / 24.0
	var moved := false
	var added := false
	for i in range(25):
		panel.set_replay_time(step * float(i))
		if panel.find_children("*", "", true, false).size() != nodes:
			added = true
		if panel.size != size or panel.position != position:
			moved = true
		var flash := panel.find_child("Flash", true, false) as Label
		if flash.modulate.a > 0.0:
			flashes += 1
	panel.set_replay_time(0.0)
	h._assert_hud("%s: no node is added across the replay (%d nodes)" % [label, nodes], not added)
	h._assert_hud("%s: the panel's size and place never change (%s at %s)" % [label, size, position], not moved)
	h._assert_hud("%s: a round's losses flash while they land, and not at the boundaries (%d)" % [label, flashes], flashes > 0)

## No Label shows a decimal figure or the word "strength": every number the panel speaks is a whole person.
func _assert_no_raw_numbers(label: String, panel: Control) -> void:
	var decimal := RegEx.create_from_string("\\d\\.\\d")
	var bad: Array = []
	for node in panel.find_children("*", "Label", true, false):
		var text := (node as Label).text
		if decimal.search(text) != null:
			bad.append(text)
	h._assert_hud("%s: no label shows a decimal figure (%s)" % [label, bad], bad.is_empty())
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
	h._hud.battles().close_battle_panel()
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
		and int(rows[0][HudAttentionVocab.ATTENTION_PANEL_SUBJECT]) == band_id and Probe.blocks(h._hud))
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
		and not Probe.blocks(h._hud))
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
	h._assert_hud("standing: with no word of a catch the card gives no reason",
		story.threat_card().find_child("News", true, false) == null)
	# Army 900 caught the party; the warning is about the army it was following.
	var caught := [{"kind": HudEventVocab.KIND_BATTLE_ENDED, "tick": turn - 1, "faction": HudConst.PLAYER_FACTION_ID,
		"label": "An army caught your recon party and scattered it",
		"detail": "recon=1 unit=900 field=16,10 scattered=1 followed=%d" % StoryFx.ENEMY_UNIT}]
	var other: Dictionary = (caught[0] as Dictionary).duplicate()
	other["detail"] = "recon=1 unit=%d field=16,10 scattered=1 followed=900" % StoryFx.ENEMY_UNIT
	story.ingest_events([other])
	await h._settle()
	h._assert_hud("standing: an army that caught recon sent after another army is not given its reason",
		story.threat_card().find_child("News", true, false) == null)
	story.ingest_events(caught)
	await h._settle()
	var news := story.threat_card().find_child("News", true, false) as Label
	h._assert_hud("standing: the scattered recon party is the reason, first on the card (%s)" % (news.text if news != null else "none"),
		news != null and news.text == "Your recon party was scattered." and news.get_index() == 1)
	h._hud.order_of_battle().close()
	await h._settle()
	await h._save("camp_warning_recon_scattered")
	story._on_scouts()
	story.ingest_events(caught)
	h._assert_hud("standing: answering spends the reason, and the same row again does not bring it back",
		not story._recon_scattered.has(StoryFx.ENEMY_UNIT))
	# News of an army that then stops closing is held a turn, and forgotten after.
	story._recon_scattered[StoryFx.ENEMY_UNIT] = turn
	var halted: Array = StoryFx.sighted(band_id, 3, false)
	(halted[0] as Dictionary)["toward_band_name"] = ""
	story._turn = turn + 1
	story._sighted = halted
	story._prune_answers()
	var held: bool = story._recon_scattered.has(StoryFx.ENEMY_UNIT)
	story._turn = turn + 2
	story._prune_answers()
	h._assert_hud("standing: the reason outlives a one-turn halt and is forgotten after it",
		held and not story._recon_scattered.has(StoryFx.ENEMY_UNIT))
	story._turn = turn
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	story._on_scouts()
	story.change_answer(HudStageVocab.ID_CAMP_WARNING, StoryFx.ENEMY_UNIT)
	await h._settle()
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
	var banner := view.find_child(HudArmyVocab.SEND_TITLE_NAME, true, false) as Label
	var expected := "Call for help · %s" % HudFormat.band_name(camp)
	h._assert_hud("help: the bar reads '%s' (got '%s')" % [expected, banner.text if banner != null else "none"],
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
	banner = view.find_child(HudArmyVocab.SEND_TITLE_NAME, true, false) as Label
	expected = "Call for help · %s" % HudFormat.band_name(camp)
	h._assert_hud("help: at the gates the bar reads the same '%s' (got '%s')" % [expected, banner.text if banner != null else "none"],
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
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await h._settle()
	await _hold_and_help(story, band_id, requests, walking)
	await _help_from_warning_row(story, band_id, requests)
	h._hud.update_sighted_armies([])
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await h._settle()

func _press(node: Node, button_name: String) -> void:
	(node.find_child(button_name, true, false) as Button).pressed.emit()
	await h._settle()

## Holding and calling for help go together (#1049): selecting Hold leaves the card up, "Call for help →" then confirms Hold
## AND opens help mode, and the answered row keeps the link.
func _hold_and_help(story: CampStoryController, band_id: int, requests: Array, walking: Array) -> void:
	var oob = h._hud.order_of_battle()
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	await _press(story.threat_card(), "Choice_%s" % HudCampStoryVocab.CHOICE_HOLD)
	var card := story.threat_card()
	h._assert_hud("hold: selecting Hold leaves the card up and answers nothing",
		card != null and card.visible and stage.is_showing(HudStageVocab.ID_CAMP_GATES) and orb._camp_answered.is_empty())
	var help := card.find_child("CallForHelp", true, false) as Button
	var confirm := card.find_child("Confirm", true, false) as Button
	h._assert_hud("hold: Call for help is a full button beside Confirm, inside the card",
		help != null and not help.flat and help.get_index() == confirm.get_index() - 1
		and card.get_global_rect().encloses(confirm.get_global_rect()))
	await h._save("camp_gates_hold_help")
	requests.clear()
	await _press(card, "CallForHelp")
	h._assert_hud("hold: Call for help confirms Hold",
		String(story._answer_for(HudStageVocab.ID_CAMP_GATES, band_id).get("choice", "")) == HudCampStoryVocab.CHOICE_HOLD
		and not stage.is_open(HudStageVocab.ID_CAMP_GATES) and not Probe.blocks(h._hud))
	h._assert_hud("hold: and opens the order of battle in help mode, showing",
		requests.size() == 1 and stage.is_showing(HudStageVocab.ID_ARMY) and not oob.help().is_empty())
	oob.close()
	await h._settle()
	Probe.open(h._hud)
	await h._settle()
	var link := Probe.view(h._hud).find_child("AnsweredLink", true, false) as Button
	h._assert_hud("hold: the answered row carries the same link (%s)" % (link.text if link != null else "none"),
		link != null and link.text == HudCampStoryVocab.HELP_LINK)
	await h._save("camp_orb_hold_help")
	h._hud.update_army(walking)
	await h._settle()
	link = Probe.view(h._hud).find_child("AnsweredLink", true, false) as Button
	h._assert_hud("hold: with a unit walking there the row's link is ticked",
		link != null and link.text == HudCampStoryVocab.HELP_LINK_DONE)
	requests.clear()
	link.pressed.emit()
	await h._settle()
	h._assert_hud("hold: the row's link opens help mode for that camp and keeps the answer",
		requests.size() == 1 and int(requests[0][HudArmyVocab.HELP_BAND_KEY]) == band_id and not oob.help().is_empty()
		and orb._camp_answered.size() == 1)
	oob.close()
	# Moving away leaves no camp to help.
	story.change_answer(HudStageVocab.ID_CAMP_GATES, band_id)
	story._on_choice(HudCampStoryVocab.CHOICE_MOVE)
	h._assert_hud("hold: a Move answer's row has no help link", orb._camp_answered.size() == 1
		and not (orb._camp_answered[0] as Dictionary).has(HudAttentionVocab.ANSWERED_LINK_TEXT))
	h._hud._targeting.cancel_active_targeting()

func _help_from_warning_row(story: CampStoryController, band_id: int, requests: Array) -> void:
	var oob = h._hud.order_of_battle()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	story.reset_world_state()
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	story._on_scouts()
	await h._settle()
	requests.clear()
	orb._on_answer_link_requested(HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_CAMP_WARNING), StoryFx.ENEMY_UNIT)
	await h._settle()
	h._assert_hud("recon: the answered warning's row calls for help with the army's turns (%s)" % [requests],
		(orb._camp_answered[0] as Dictionary).has(HudAttentionVocab.ANSWERED_LINK_TEXT) and requests.size() == 1
		and int(requests[0][HudArmyVocab.HELP_BAND_KEY]) == band_id and int(requests[0][HudArmyVocab.HELP_TURNS_KEY]) > 0)
	oob.close()
	story.change_answer(HudStageVocab.ID_CAMP_WARNING, StoryFx.ENEMY_UNIT)
	story._on_ignore()
	h._assert_hud("recon: They mean no harm keeps no help link", orb._camp_answered.size() == 1
		and not (orb._camp_answered[0] as Dictionary).has(HudAttentionVocab.ANSWERED_LINK_TEXT))

func _replays(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	var battles: BattleController = h._hud.battles()
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	battles.reset_world_state()
	# The gates' Move answer left its map pick armed, which steps the stage aside: it comes down before a battle asks.
	h._hud._targeting.cancel_active_targeting()
	await h._settle()
	var battle := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN, StoryFx.ROUND_COUNT)
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	var surface := HudStageVocab.battle_surface(id)
	h._hud.update_battles([battle])
	await h._settle()
	var panel := battles.panel_for(id)
	h._assert_hud("battle: one panel opens for the fight, on the stage", panel != null and stage.is_showing(surface))
	h._assert_hud("battle: it is the only battle surface (%s)" % [stage.history_ids()],
		stage.history_ids() == [surface] and h._hud.find_children("CampAftermathCard", "", true, false).is_empty()
		and h._hud.find_children("BattleReplayOverlay", "", true, false).is_empty())
	h._assert_hud("battle: the replay plays first", not panel.is_replay_done())
	_assert_fixed_size("battle", panel)
	_assert_boundaries("battle", panel, battle)
	panel.show_frame(1)
	await h._settle()
	await h._save("camp_replay_round2")
	panel.skip_replay()
	await h._settle()
	h._assert_hud("battle: a click skips to the verdict", panel.is_replay_done())
	h._assert_hud("battle: a settled battle shows no controls", _live_controls(panel).is_empty())
	_assert_one_count("battle", panel, battle)
	_assert_no_raw_numbers("battle", panel)
	await h._save("camp_battle_verdict")
	# **A one-round fight** (the Rushford case): yours 7 dead (6 fighters + 1 hidden) and 1 wounded, theirs 4 and 1.
	var rushford := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD, StoryFx.SOLE_ROUND)
	battles.reset_world_state()
	h._hud.update_battles([rushford])
	await h._settle()
	var one := battles.panel_for(id)
	h._assert_hud("rushford: a one-round battle still plays", one != null and not one.is_replay_done())
	one.skip_replay()
	await h._settle()
	var tally := HudCampStoryVocab.losses(rushford, true, {})
	h._assert_hud("rushford: yours 7 dead 1 wounded, theirs 4 dead 1 wounded (%s)" % [tally],
		tally == {HudCampStoryVocab.LOSS_YOURS_DEAD: 7, HudCampStoryVocab.LOSS_YOURS_WOUNDED: 1,
			HudCampStoryVocab.LOSS_THEIRS_DEAD: 4, HudCampStoryVocab.LOSS_THEIRS_WOUNDED: 1})
	_assert_one_count("rushford", one, rushford)
	_assert_no_raw_numbers("rushford", one)
	await _speeds(one)
	one.skip_replay()
	h._assert_hud("rushford: a settled battle shows no controls and no live panel is open behind it",
		_live_controls(one).is_empty() and stage.history_ids() == [surface])
	await h._save("camp_replay_one_round")
	# **THE WAY BACK**: put away, it is an orb row for the turn, and it comes back with its verdict (no replay).
	battles.close_battle_panel(id)
	await h._settle()
	h._assert_hud("way back: closing leaves the stage and posts an orb row (%d)" % orb._battle_rows.size(),
		not stage.is_open(surface) and orb._battle_rows.size() == 1)
	orb._on_answer_change_requested(HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_BATTLE), id)
	await h._settle()
	h._assert_hud("way back: the orb row reopens it, verdict showing, no replay",
		stage.is_showing(surface) and one.is_replay_done() and one.replay_frame_index() == one.replay_frames().size() - 1)
	battles.close_battle_panel(id)
	await h._settle()
	var tile := Vector2i(StoryFx.CAMP_X, StoryFx.CAMP_Y)
	var held_here: Array = battles.battles_on_tile(tile)
	h._assert_hud("way back: the battlefield mark names the battle", held_here.size() == 1 and int(held_here[0]["id"]) == id
		and story.map_story()["battlefields"] == [{"id": id, "tile": tile, HudCampStoryVocab.BATTLE_STATE_KEY: HudCampStoryVocab.BATTLE_STATE_HELD}])
	h._hud.show_battle_selection(id)
	await h._settle()
	h._assert_hud("way back: a click on the battlefield mark reopens it, verdict showing",
		stage.is_showing(surface) and one.is_replay_done())
	battles.close_battle_panel(id)
	# **UNSETTLED**: the live rows show, and a battle that goes on replays each turn's rounds in the SAME panel.
	var whole := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_ONGOING, StoryFx.ROUND_COUNT)
	var going := StoryFx.at_round(whole, 1)
	battles.reset_world_state()
	h._hud.update_battles([going])
	await h._settle()
	var live := battles.panel_for(id)
	live.skip_replay()
	await h._settle()
	h._assert_hud("unsettled: the order buttons show (%d)" % _live_controls(live).size(),
		live.find_child("Order_army_hold", true, false) != null)
	_assert_no_raw_numbers("unsettled", live)
	await h._save("camp_battle_unsettled")
	var next := StoryFx.later_turn(whole, 1)
	h._hud.update_battles([next])
	await h._settle()
	h._assert_hud("multi-turn: the same panel replays the new rounds", battles.panel_for(id) == live
		and not live.is_replay_done())
	var dead := 0
	for frame in live.replay_frames():
		dead += int(frame["you_dead"])
	h._assert_hud("multi-turn: the log is the whole fight (%d rounds), so its rounds sum to the whole cost (%d)" % [live.replay_frames().size(), dead],
		live.replay_frames().size() == StoryFx.ROUND_COUNT
		and dead == HudCampStoryVocab.losses(next, true, {})[HudCampStoryVocab.LOSS_YOURS_DEAD])
	h._assert_hud("multi-turn: the new turn plays only its own rounds (clock %.2f at the latest turn's start %.2f)" % [live.replay_time(), live.latest_turn_start()],
		is_equal_approx(live.replay_time(), HudCampStoryVocab.REPLAY_ROUND_SECONDS) and is_equal_approx(live.latest_turn_start(), HudCampStoryVocab.REPLAY_ROUND_SECONDS))
	live.skip_replay()
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()
	await _large(band_id)
	await _multi_turn(band_id)
	await _reinforced_and_crowded(band_id)

## **THE TRANSPORT** (restart, play/pause, skip, a timeline marked by round, 1x 2x 4x Max) and the speed that is kept.
func _speeds(panel: BattlePanel) -> void:
	var previous_path: String = ClientSettings.config_path_override
	ClientSettings.config_path_override = PREFS_PATH
	ClientSettings.set_battle_replay_speed(HudCampStoryVocab.REPLAY_SPEED_1)
	var rounds := panel.replay_frames().size()
	h._assert_hud("speed: a round lasts %.1f s at 1x" % HudCampStoryVocab.REPLAY_ROUND_SECONDS,
		is_equal_approx(HudCampStoryVocab.REPLAY_ROUND_SECONDS, 2.4))
	panel.restart_replay()
	panel._advance(HudCampStoryVocab.REPLAY_ROUND_SECONDS * float(rounds) * 0.5)
	h._assert_hud("speed: 1x moves the clock one second a second (%.2f of %.2f)" % [panel.replay_time(), panel.replay_total()],
		is_equal_approx(panel.replay_time(), HudCampStoryVocab.REPLAY_ROUND_SECONDS * float(rounds) * 0.5))
	(panel.find_child("Speed_4", true, false) as Button).pressed.emit()
	panel.restart_replay()
	panel._advance(SPEED_PROBE_SECONDS)
	h._assert_hud("speed: 4x moves it four times as far (%.2f)" % panel.replay_time(),
		is_equal_approx(panel.replay_time(), SPEED_PROBE_SECONDS * float(HudCampStoryVocab.REPLAY_SPEED_4)))
	h._assert_hud("speed: the pick is kept in the settings (%d)" % ClientSettings.battle_replay_speed,
		ClientSettings.battle_replay_speed == HudCampStoryVocab.REPLAY_SPEED_4)
	ClientSettings._load()
	h._assert_hud("speed: ...and in the file, so a new session reads it back",
		ClientSettings.battle_replay_speed == HudCampStoryVocab.REPLAY_SPEED_4)
	var picked: Array = []
	for speed in HudCampStoryVocab.REPLAY_SPEEDS:
		var button := panel.find_child(HudCampStoryVocab.REPLAY_SPEED_NODE_FORMAT % int(speed), true, false) as Button
		picked.append(bool(button.get_meta("picked")))
	h._assert_hud("speed: only the chosen speed's button is lit (%s)" % [picked], picked == [false, false, true, false])
	# MAX HAS NO LIMIT: one ROUND per frame, so N rounds is N frames and a one-round fight shows only its result.
	(panel.find_child("Speed_0", true, false) as Button).pressed.emit()
	panel.restart_replay()
	var frames := 0
	while not panel.is_replay_done() and frames < rounds + 3:
		await h.get_tree().process_frame
		frames += 1
	h._assert_hud("speed: Max reaches the end in %d frames for %d rounds" % [frames, rounds],
		frames == rounds and panel.is_replay_done())
	ClientSettings.set_battle_replay_speed(HudCampStoryVocab.REPLAY_SPEED_2)
	ClientSettings._load()
	h._assert_hud("speed: a new session reads back 2x", ClientSettings.battle_replay_speed == HudCampStoryVocab.REPLAY_SPEED_2)
	# The transport: restart, play/pause, a drag on the timeline (which stops it), a click on the field and skip (which go to the end).
	(panel.find_child("Restart", true, false) as Button).pressed.emit()
	h._assert_hud("transport: restart plays from the first moment", panel.replay_time() == 0.0 and panel.is_playing())
	(panel.find_child("PlayPause", true, false) as Button).pressed.emit()
	h._assert_hud("transport: pause stops the clock", not panel.is_playing())
	(panel.find_child("PlayPause", true, false) as Button).pressed.emit()
	h._assert_hud("transport: play starts it again", panel.is_playing())
	var slider := panel.find_child("Timeline", true, false) as HSlider
	slider.value = panel.replay_total() * 0.5
	h._assert_hud("transport: dragging the timeline sets the time and pauses (%.2f)" % panel.replay_time(),
		not panel.is_playing() and is_equal_approx(panel.replay_time(), slider.value))
	var field := panel.find_child("FieldBox", true, false) as Control
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	field.gui_input.emit(click)
	h._assert_hud("transport: a click on the field goes to the end", panel.is_replay_done())
	panel.restart_replay()
	(panel.find_child("Skip", true, false) as Button).pressed.emit()
	h._assert_hud("transport: skip goes to the result", panel.is_replay_done() and not panel.is_playing())
	var marks = panel.find_child("RoundMarks", true, false)
	h._assert_hud("transport: the timeline carries a mark per round (%d)" % marks.rounds.size(), marks.rounds.size() == rounds)
	ClientSettings.set_battle_replay_speed(HudCampStoryVocab.REPLAY_SPEED_1)
	ClientSettings.config_path_override = previous_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS_PATH))

const PREFS_PATH := "user://ui_preview_battle_speed.cfg"
## A step of real time shorter than the shortest fight (a single round), so no speed clamps against the end.
const SPEED_PROBE_SECONDS := 0.25

## **HUNDREDS, NOT ONE ICON PER PERSON**: the camp's army (40) and militia (70) against 150, five rounds. The panel is the same
## size, the counts are the log's, and a re-render of the same key resumes where the clock was.
func _large(band_id: int) -> void:
	var battles: BattleController = h._hud.battles()
	var battle := StoryFx.large_battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD)
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([battle])
	await h._settle()
	var panel := battles.panel_for(id)
	h._assert_hud("large: 110 against 150 over five rounds is one panel that plays",
		panel != null and panel.replay_frames().size() == StoryFx.LARGE_DELTAS.size() and not panel.is_replay_done())
	h._assert_hud("large: each side says its size and its mix (%s | %s)" % [_of(panel, "You"), _of(panel, "Them")],
		_of(panel, "You") == "of 110 standing" and _of(panel, "Them") == "of 150 standing"
		and (panel.find_child("You", true, false).find_child("SideMix", true, false) as Label).text == "40 army · 70 militia"
		and (panel.find_child("Them", true, false).find_child("SideMix", true, false) as Label).text.begins_with("150 fighting · strength "))
	_assert_fixed_size("large", panel)
	_assert_boundaries("large", panel, battle)
	panel.set_replay_time(panel.replay_total() * 0.5)
	await h._settle()
	var at_mid := panel.replay_time()
	battles._render(id)
	h._assert_hud("large: a re-render of the same battle resumes where the clock was (%.2f)" % panel.replay_time(),
		is_equal_approx(panel.replay_time(), at_mid) and not panel.is_replay_done())
	await h._save("camp_replay_large_mid")
	panel.show_frame(2)
	await h._settle()
	await h._save("camp_replay_large_round3")
	panel.skip_replay()
	await h._settle()
	await h._settle()
	_assert_one_count("large", panel, battle)
	_assert_no_raw_numbers("large", panel)
	await h._save("camp_replay_large_end")
	battles.close_battle_panel(id)
	battles.reopen(id)
	await h._settle()
	h._assert_hud("large: reopening shows the end state and never replays", panel.is_replay_done() and not panel.is_playing())
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()

## **THE WHOLE FIGHT ON ONE TIMELINE** (#1047): the sim's log holds every round since the battle began, stamped with its turn.
## A new turn replays only its own rounds; the timeline still reaches back to turn 1; a reopen sits at the end of it all.
func _multi_turn(band_id: int) -> void:
	var battles: BattleController = h._hud.battles()
	var turns := 2
	var per_turn := 3
	var battle := StoryFx.multi_turn_battle(band_id, turns, per_turn)
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	var earlier := StoryFx.multi_turn_battle(band_id, 1, per_turn)
	h._hud.update_battles([earlier])
	await h._settle()
	var panel := battles.panel_for(id)
	panel.skip_replay()
	await h._settle()
	h._assert_hud("two turns: turn 1 alone reads ROUND, never a turn caption (%s)" % _caption(panel),
		_caption(panel) == HudCampStoryVocab.FIELD_ROUND_CAPTION and not panel.is_multi_turn())
	h._hud.update_battles([battle])
	await h._settle()
	h._assert_hud("two turns: the same panel takes the whole log (%d rounds)" % panel.replay_frames().size(),
		battles.panel_for(id) == panel and panel.replay_frames().size() == turns * per_turn)
	var frames: Array = panel.replay_frames()
	h._assert_hud("two turns: each frame knows its turn and its round in it",
		int(frames[0]["turn"]) == 1 and int(frames[0]["turn_round"]) == 1 and int(frames[0]["turn_rounds"]) == per_turn
		and int(frames[per_turn]["turn"]) == 2 and int(frames[per_turn]["turn_round"]) == 1
		and int(frames[turns * per_turn - 1]["turn_round"]) == per_turn and int(frames[turns * per_turn - 1]["round"]) == turns * per_turn)
	# (a) THE NEW TURN REPLAYING: the clock starts at turn 2's first round, not 0.
	var latest_start := float(per_turn) * HudCampStoryVocab.REPLAY_ROUND_SECONDS
	h._assert_hud("two turns: the replay clock starts at turn 2's first round (%.2f, not 0)" % panel.replay_time(),
		is_equal_approx(panel.replay_time(), latest_start) and is_equal_approx(panel.latest_turn_start(), latest_start)
		and panel.is_playing() and not panel.is_replay_done())
	h._assert_hud("two turns: the slider still spans the whole fight (%.2f)" % panel.replay_total(),
		is_equal_approx(panel.replay_total(), float(turns * per_turn) * HudCampStoryVocab.REPLAY_ROUND_SECONDS)
		and is_equal_approx((panel.find_child("Timeline", true, false) as HSlider).max_value, panel.replay_total()))
	panel.set_replay_time(latest_start + HudCampStoryVocab.REPLAY_ROUND_SECONDS * 0.6)
	await h._settle()
	h._assert_hud("two turns: turn 2's frame reads TURN 2 · ROUND, round 1 of %d (%s, %s, %s)" % [per_turn, _caption(panel), _middle(panel, "RoundNumber"), _middle(panel, "RoundOf")],
		_caption(panel) == HudCampStoryVocab.FIELD_TURN_ROUND_CAPTION_FORMAT % 2 and _middle(panel, "RoundNumber") == "1"
		and _middle(panel, "RoundOf") == HudCampStoryVocab.FIELD_ROUND_OF_FORMAT % per_turn)
	await h._save("camp_turn2_replay")
	# The one count at the turn boundary: every round of the whole log sums to the cost.
	var sum := HudCampStoryVocab.zero_losses()
	for frame in panel.replay_frames():
		sum[HudCampStoryVocab.LOSS_YOURS_DEAD] += int(frame["you_dead"])
		sum[HudCampStoryVocab.LOSS_YOURS_WOUNDED] += int(frame["you_wounded"])
		sum[HudCampStoryVocab.LOSS_THEIRS_DEAD] += int(frame["them_dead"])
		sum[HudCampStoryVocab.LOSS_THEIRS_WOUNDED] += int(frame["them_wounded"])
	h._assert_hud("two turns: the rounds across the turn boundary sum to the cost (%s)" % [sum],
		sum == HudCampStoryVocab.losses(battle, true, {}))
	# (b) DRAGGED BACK to turn 1.
	panel.set_replay_time(0.0)
	await h._settle()
	h._assert_hud("two turns: dragged back to 0 it shows turn 1 round 1 (%s, %s)" % [_caption(panel), _middle(panel, "RoundNumber")],
		_caption(panel) == HudCampStoryVocab.FIELD_TURN_ROUND_CAPTION_FORMAT % 1 and _middle(panel, "RoundNumber") == "1"
		and panel.replay_frame_index() == 0)
	await h._save("camp_turn1_dragged_back")
	# Restart goes back to the latest turn's start, not 0.
	panel.restart_replay()
	h._assert_hud("two turns: restart returns to the latest turn's start (%.2f)" % panel.replay_time(),
		is_equal_approx(panel.replay_time(), latest_start))
	# (c) A REOPEN: no replay, the end of the whole fight, every round marked.
	battles.close_battle_panel(id)
	battles.reopen(id)
	await h._settle()
	var marks := panel.find_child("RoundMarks", true, false)
	var labelled_t2 := false
	for mark in marks.rounds:
		if int(mark["turn"]) == 2 and int(mark["turn_round"]) == 1:
			labelled_t2 = true
	h._assert_hud("two turns: a reopen sits at the end of the whole fight, not replaying (%.2f of %.2f), with all %d rounds marked"
		% [panel.replay_time(), panel.replay_total(), marks.rounds.size()],
		panel.is_replay_done() and not panel.is_playing() and is_equal_approx(panel.replay_time(), panel.replay_total())
		and marks.rounds.size() == turns * per_turn and marks.multi_turn and labelled_t2
		and HudCampStoryVocab.TURN_MARK_FORMAT % [2, 1] == "T2 · R1")
	await h._save("camp_turn_reopen")
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()
	# A LONG FIGHT at real scale: 8 turns of 3 rounds is 24 marks.
	var long_turns := 8
	var long_battle := StoryFx.multi_turn_battle(band_id, long_turns, per_turn)
	h._hud.update_battles([long_battle])
	await h._settle()
	var long_panel := battles.panel_for(id)
	h._assert_hud("long fight: %d turns of %d is %d marks, the replay starting at turn %d (%.2f)" % [long_turns, per_turn, long_turns * per_turn, long_turns, long_panel.replay_time()],
		long_panel.replay_frames().size() == long_turns * per_turn
		and is_equal_approx(long_panel.replay_time(), float((long_turns - 1) * per_turn) * HudCampStoryVocab.REPLAY_ROUND_SECONDS))
	long_panel.skip_replay()
	await h._settle()
	await h._save("camp_turns_long_end")
	long_panel.set_replay_time(float(per_turn * 3) * HudCampStoryVocab.REPLAY_ROUND_SECONDS + HudCampStoryVocab.REPLAY_ROUND_SECONDS * 0.6)
	await h._settle()
	await h._save("camp_turns_long_mid")
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()

## **EACH TURN COUNTS ONLY THE GROUPS IT CARRIES, AND THE LABELS NEVER PILE UP** (#1047 review): a group joining on turn 2 is
## not in turn 1's "of N" or its bar's whole, and a 20-turn fight of one round a turn labels no two marks over each other.
func _reinforced_and_crowded(band_id: int) -> void:
	var battles: BattleController = h._hud.battles()
	var per_turn := 2
	var battle := StoryFx.reinforced_battle(band_id, per_turn)
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([battle])
	await h._settle()
	var panel := battles.panel_for(id)
	panel.skip_replay()
	await h._settle()
	var frames: Array = panel.replay_frames()
	var turn1_you := StoryFx.LARGE_ARMY + StoryFx.LARGE_MILITIA
	var all_you := turn1_you + StoryFx.REINFORCEMENT_START
	var unaccounted := 0
	var early_ok := true
	for frame in frames:
		var f: Dictionary = frame
		if int(f["turn"]) == 1 and int(f["you_start"]) != turn1_you:
			early_ok = false
		if int(f["turn"]) == 2 and int(f["you_start"]) != all_you:
			early_ok = false
		if int(f["you_before"]) - int(f["you_standing"]) != int(f["you_dead"]) + int(f["you_wounded"]):
			unaccounted += 1
	h._assert_hud("reinforced: turn 1's frames start with turn 1's groups only (%d), turn 2's with all (%d)" % [turn1_you, all_you], early_ok)
	h._assert_hud("reinforced: no frame drops by more than its round took (%d unaccounted)" % unaccounted, unaccounted == 0)
	panel.set_replay_time(0.0)
	await h._settle()
	var you_bar = panel.find_child("You", true, false).find_child("Bar", true, false)
	h._assert_hud("reinforced: dragged back to T1 it reads of %d, the bar full (%s, %.3f)" % [turn1_you, _of(panel, "You"), you_bar.standing_share],
		_of(panel, "You") == HudCampStoryVocab.FIELD_STAND_FORMAT % turn1_you and _stand(panel, "You") == turn1_you
		and is_equal_approx(you_bar.standing_share, 1.0))
	await h._save("camp_reinforced_turn1")
	panel.skip_replay()
	await h._settle()
	var last: Dictionary = frames[frames.size() - 1]
	var ends := HudCampStoryVocab.losses(battle, true, {})
	h._assert_hud("reinforced: the end still equals the cost (%d dead, %d wounded)" % [last["you_dead"], last["you_wounded"]],
		_stand(panel, "You") == int(last["you_standing"]) and _of(panel, "You") == HudCampStoryVocab.FIELD_STAND_FORMAT % all_you
		and int(ends[HudCampStoryVocab.LOSS_YOURS_DEAD]) + int(ends[HudCampStoryVocab.LOSS_YOURS_WOUNDED]) \
			== all_you - int(last["you_standing"]))
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()
	# (b) A 20-turn fight, one round a turn.
	var crowd_turns := 20
	var crowd := StoryFx.multi_turn_battle(band_id, crowd_turns, 1)
	h._hud.update_battles([crowd])
	await h._settle()
	var crowd_panel := battles.panel_for(id)
	crowd_panel.skip_replay()
	await h._settle()
	var marks: Control = crowd_panel.find_child("RoundMarks", true, false)
	var placed: Array = marks.placed_labels
	var overlaps := 0
	for a in range(placed.size()):
		for b in range(a + 1, placed.size()):
			var left: Dictionary = placed[a]
			var right: Dictionary = placed[b]
			if float(left["x"]) < float(right["x"]) + float(right["width"]) and float(right["x"]) < float(left["x"]) + float(left["width"]):
				overlaps += 1
	var lit_labelled := false
	for label in placed:
		if bool(label["lit"]):
			lit_labelled = true
	h._assert_hud("crowded: %d labels over %d turns, none overlapping (%d overlaps)" % [placed.size(), crowd_turns, overlaps],
		placed.size() > 1 and placed.size() < crowd_turns and overlaps == 0)
	h._assert_hud("crowded: the lit mark is labelled", lit_labelled)
	var crossed := 0
	var span: float = marks.size.x / float(marks.rounds.size())
	for label in placed:
		for mark_index in range(marks.rounds.size()):
			var line_x := span * float(mark_index)
			if line_x >= float(label["x"]) and line_x <= float(label["x"]) + float(label["width"]) and marks.tick_bottom > marks.label_top:
				crossed += 1
	h._assert_hud("crowded: no tick or divider is drawn through a label (%d crossings, ticks end %.1f, labels start %.1f)" % [crossed, marks.tick_bottom, marks.label_top],
		crossed == 0)
	h._assert_hud("crowded: every turn divider is drawn (%d of %d)" % [marks.drawn_dividers.size(), crowd_turns - 1],
		marks.drawn_dividers.size() == crowd_turns - 1)
	await h._save("camp_turns_crowded")
	crowd_panel.set_replay_time(crowd_panel.replay_total() * 0.5)
	await h._settle()
	await h._save("camp_turns_crowded_mid")
	battles.close_battle_panel(id)
	battles.reset_world_state()
	await h._settle()

func _caption(panel: BattlePanel) -> String:
	return _middle(panel, "RoundCaption")

func _middle(panel: BattlePanel, node: String) -> String:
	return (panel.find_child(node, true, false) as Label).text


func _aftermath(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	var turn: int = h._hud._band_labor.current_turn()
	h._hud.update_occupations(StoryFx.occupations(band_id, String(camp["name"]), turn + 2))
	var troop_units := StoryFx.units(band_id, 4, StoryFx.HOME_WARRIORS, 4, true, "home", 2)
	# The result of a battle on tick T lands on turn T + 1 (`HudArmyVocab.TROOP_RESULT_TURNS_AFTER`): the home Squad's battle
	# result landed THIS turn and the broken Squad's LAST turn (it is away, since a home unit's bar is gone by then).
	for troop_unit in troop_units:
		if int(troop_unit["id"]) == 4:
			troop_unit["last_battle_turn"] = turn - 1 - HudArmyVocab.TROOP_RESULT_TURNS_AFTER
			troop_unit["status"] = HudArmyVocab.STATUS_RETURNING
		elif int(troop_unit["id"]) == StoryFx.HOME_UNIT_ID:
			troop_unit["last_battle_turn"] = turn - HudArmyVocab.TROOP_RESULT_TURNS_AFTER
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
	var fell := {"has_battle": true, "routed": true, "fallen_last_battle": 9, "strength_last_battle": 12, "soldiers_want": 12, "last_battle_turn": 2,
		"warriors": 3, "status": "home"}
	h._assert_hud("troops: a battle three turns back reads 'Broken · 9 fell on turn 2'",
		HudCampStoryVocab.troop_status(fell, 6) == "Broken · 9 fell on turn 2")
	h._assert_hud("troops: the result lands a turn after its tick: 'this turn' then 'last turn', then the raw tick",
		HudCampStoryVocab.troop_status(fell, 4) == "Broken · 9 fell last turn"
		and HudCampStoryVocab.troop_status(fell, 3) == "Broken · 9 fell this turn"
		and HudCampStoryVocab.troop_status(fell, 5) == "Broken · 9 fell on turn 2")
	# A guard defending the camp it stands in carries the camp's battle.
	var guard := {"id": 8, "status": "home", "kind": "guard", "level": 0, "battle": 5, "warriors": 10, "wounded": 2,
		"fallen_last_battle": 1, "strength_last_battle": 10, "has_battle": false, "last_battle_turn": 0, "routed": false}
	h._assert_hud("troops: a guard in a fight that goes on reads 'Defending the camp · 1 fallen'",
		HudArmyVocab.shows_troops(guard, 9) and HudCampStoryVocab.troop_status(guard, 9) == "Defending the camp · 1 fallen")
	h._assert_hud("troops: a guard defending its camp can still be sent at an army", ArmyTree.can_attack([], guard))
	# A marching unit in its second battle: the turn on the wire is still the first one's.
	var again := {"status": "engaged", "battle": 6, "has_battle": true, "last_battle_turn": 3, "left_home_turn": 1,
		"fallen_last_battle": 2, "strength_last_battle": 10, "soldiers_want": 10, "warriors": 8, "routed": false}
	var fighting := HudCampStoryVocab.troop_status(again, 9)
	again["fallen_last_battle"] = 0
	var unhurt := HudCampStoryVocab.troop_status(again, 9)
	again.merge({"fallen_last_battle": 2, "routed": true}, true)
	h._assert_hud("troops: a unit in a new fight never tells it with the old battle's turn ('%s', '%s', '%s')"
		% [fighting, unhurt, HudCampStoryVocab.troop_status(again, 9)],
		fighting == "2 fallen" and unhurt == "" and HudCampStoryVocab.troop_status(again, 9) == "Broken · 2 fallen")
	guard.merge({"has_battle": true, "last_battle_turn": 8}, true)
	h._assert_hud("troops: the turn the fight ends the guard reads 'Held the camp · 1 fell this turn'",
		HudCampStoryVocab.troop_status(guard, 9) == "Held the camp · 1 fell this turn")
	guard.merge({"fallen_last_battle": 0, "routed": true}, true)
	h._assert_hud("troops: a guard that broke with nobody killed reads 'Broken · 2 wounded', and is not 'gone home'",
		HudCampStoryVocab.troop_status(guard, 9) == "Broken · 2 wounded"
		and HudCampStoryVocab.broken_tip(guard) == HudCampStoryVocab.TROOP_BROKEN_HOME_TIP)
	# The whole detail column, on the guard that broke and was refilled the same turn: one word, one count of the dead.
	guard.merge({"fallen_last_battle": 7, "soldiers_want": 10, "near_breaking": true, "fatigue": 0.15, "name": "Rushford tribe Guard"}, true)
	var column := ArmyDetailColumn.new()
	h.add_child(column)
	column.build({"units": [guard], "unit": guard, "turn": 9})
	var said: Array = []
	for label in column.find_children("*", "Label", true, false):
		said.append((label as Label).text)
	h._assert_hud("troops: the detail column says 'Broken · 7 fell this turn' and '7 replaced from the bands' (%s)" % str(said),
		said.has("Broken · 7 fell this turn") and said.has("7 replaced from the bands"))
	h._assert_hud("troops: it never says Routed or Near breaking, nor the fight's tiredness, once the unit has broken",
		not said.has("Routed") and not said.has(HudArmyVocab.READINESS_CHIP_NEAR_BREAKING) and not said.has("Tired 15%"))
	column.queue_free()
	guard["warriors"] = 6
	h._assert_hud("troops: a guard still short of its want claims no replacements", HudCampStoryVocab.replaced(guard, 9) == 0)
	await h._save("camp_troop_status")
	h._hud.order_of_battle().close()
	h._assert_hud("occupied: the map flags the camp", story.map_story()["occupied"].size() == 1)
	_show_band_page()
	h._hud._bandpanel.render_band(camp)
	await h._settle()
	var banner = h._hud._bandpanel.find_child("OccupiedBanner", true, false) if h._hud._bandpanel.has_method("find_child") \
		else null
	h._assert_hud("occupied: the band panel opens on the OCCUPIED banner", get_banner() != null)
	await h._save("camp_occupied_band")
	await _wounds(story, camp)
	await _recon_sighted(story, band_id)

## Only the page turned to is in the tree, so the band page is the one asked for.
	await _camp_won_need(camp, band_id, turn)


## Row 13: a war party of ours holding a camp it took waits among the needs, and its link opens the battle.
func _camp_won_need(camp: Dictionary, band_id: int, turn: int) -> void:
	var held := StoryFx.occupations(band_id, String(camp["name"]), turn + 2)
	held[0]["faction"] = HudConst.PLAYER_FACTION_ID
	h._hud.battles().reset_world_state()
	h._hud.update_battles([StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN, 3)])
	h._hud.battles().close_battle_panel()
	h._hud.update_occupations(held)
	h._hud.update_band_alerts(h._hud._band_labor.player_bands())
	await h._settle()
	var title := HudAttentionVocab.ATTENTION_VICTORY_LABEL_FORMAT % String(camp["name"])
	var won: Array = Probe.entries(h._hud).filter(func(entry: Dictionary) -> bool: return entry["label"] == title)
	h._assert_hud("a camp won waits among the needs, `When you like`, with a link (%d)" % won.size(),
		won.size() == 1 and won[0]["need"].group == NeedV.Group.WHEN_YOU_LIKE and won[0]["jump"] != "")
	h._hud.battles().close_battle_panel()
	await h._settle()
	if not won.is_empty():
		(won[0]["button"] as Button).pressed.emit()
	await h._settle()
	h._assert_hud("…and its link opens that camp's battle panel", h._hud.battles().battle_panel() != null)
	h._hud.battles().close_battle_panel()
	h._hud.update_occupations([])
	h._hud.update_battles([])
	h._hud.battles().reset_world_state()
	h._hud.update_band_alerts(h._hud._band_labor.player_bands())
	await h._settle()


func _show_band_page() -> void:
	var panel: BandCityPanel = h._hud._bandpanel._panel
	if panel == null:
		panel = h.BAND_CITY_PANEL_SCENE.instantiate()
		h.add_child(panel)
		h._hud.set_band_city_panel(panel)
		_own_panel = panel
	panel.set_active_tab(BandCityPanel.ZONE_BAND)

func get_banner() -> Node:
	return h._hud.get_tree().root.find_child("OccupiedBanner", true, false)

## The band panel's wounded line (amber, one line) and its absence at zero.
func _wounds(story: CampStoryController, camp: Dictionary) -> void:
	h._hud.update_occupations([])
	var hurt := camp.duplicate(true)
	hurt["wounded"] = StoryFx.WOUNDED
	hurt["unfit_to_fight"] = StoryFx.UNFIT
	hurt["unable_to_work"] = StoryFx.UNABLE
	_show_band_page()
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
