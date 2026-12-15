extends RefCounted

## The camp-under-attack story (`docs/plan_battles.md`): event rows in plain words, and the narrative fork that
## WAITS while a battle surface is up (held behind a chip; End Turn asks it first, then ends the turn).

const EXPECTED_CHECKPOINTS := 100
## A second Squad of the camp, already out on a march, for the sally-sends-only-home claim.
const MARCHING_SQUAD_ID := 9

const ROUND_DETAIL := "band=3 battle=7 rounds=1 killed=6 wounded=1 theirs_killed=4 theirs_wounded=1"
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
		round_text == "6 of yours dead, 1 wounded · 4 of theirs dead, 1 wounded")
	h._assert_hud("a battle round shows no engine fields",
		not (round_text.contains("0.597") or round_text.contains("hidden") or round_text.contains("Index")
		or round_text.contains("killed")))
	var one_sided := EventDockPanel.detail_phrase("killed=0 wounded=0 theirs_killed=2 theirs_wounded=0",
		HudEventVocab.KIND_BATTLE_ROUND)
	h._assert_hud("a side that lost nobody says nothing (%s)" % one_sided, one_sided == "2 of theirs dead")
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
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	await _warning(story, camp, band_id)
	await _gates(story, camp, band_id)
	await _replays(story, camp, band_id)
	await _aftermath(story, camp, band_id)
	await _two_armies(story, camp, band_id)
	await _move_undo(story, camp, band_id)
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

func _gates(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	var card := story.threat_card()
	h._assert_hud("gates: the card is up", card != null)
	h._assert_hud("gates: the end-turn caption names the camp (%s)" % story.end_turn_caption(),
		story.end_turn_caption().begins_with("End turn · battle at"))
	h._assert_hud("gates: the orb's battle caption chip is shown",
		h._hud.turn_orb_controller().battle_caption() != null and h._hud.turn_orb_controller().battle_caption().visible)
	h._assert_hud("gates: a story card is up", story.is_busy())
	var headline := card.find_child("Headline", true, false) as Label
	h._assert_hud("gates: headline says they attack next turn",
		headline != null and headline.text.contains("They attack next turn."))
	for choice in HudCampStoryVocab.CHOICES:
		h._assert_hud("gates: answer card %s" % choice, card.find_child("Choice_%s" % choice, true, false) != null)
	await h._save("camp_gates")
	(card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_SALLY, true, false) as Button).pressed.emit()
	h._assert_hud("gates: sending the guard out sends unit_attack (%s)" % [_orders],
		_orders.size() == 1 and int(_orders[0].get(HudArmyVocab.PAYLOAD_ENEMY, 0)) == StoryFx.ENEMY_UNIT)
	await h._settle()
	await h._save("camp_gates_sally")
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
	(card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_MOVE, true, false) as Button).pressed.emit()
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

## **ONE COUNT, ONE PANEL**: the replay's per-round deltas sum to the cost lines, which are the feed's numbers.
func _assert_one_count(label: String, panel: BattlePanel, battle: Dictionary) -> void:
	var tally := HudCampStoryVocab.losses(battle, true, {})
	var sum := HudCampStoryVocab.zero_losses()
	for frame in panel.replay_frames():
		sum[HudCampStoryVocab.LOSS_YOURS_DEAD] += int(frame["you_dead"])
		sum[HudCampStoryVocab.LOSS_YOURS_WOUNDED] += int(frame["you_wounded"])
		sum[HudCampStoryVocab.LOSS_THEIRS_DEAD] += int(frame["them_dead"])
		sum[HudCampStoryVocab.LOSS_THEIRS_WOUNDED] += int(frame["them_wounded"])
	h._assert_hud("%s: the replay's rounds sum to the cost (%s vs %s)" % [label, sum, tally], sum == tally)
	var yours := panel.find_child("CostYours", true, false) as Label
	var theirs := panel.find_child("CostTheirs", true, false) as Label
	var want_yours := HudCampStoryVocab.cost_line(HudCampStoryVocab.COST_YOURS_FORMAT,
		int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]), int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED]))
	var want_theirs := HudCampStoryVocab.cost_line(HudCampStoryVocab.COST_THEIRS_FORMAT,
		int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]), int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED]))
	h._assert_hud("%s: the cost lines read the same tally (%s / %s)" % [label, yours.text if yours else "none",
		theirs.text if theirs else "none"], yours != null and yours.text == want_yours
		and theirs != null and theirs.text == want_theirs)
	var phrase := EventDockPanel.detail_phrase(_feed_detail(tally), HudEventVocab.KIND_BATTLE_ROUND)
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

## No Label shows a decimal figure or the word "strength": every number the panel speaks is a whole person.
func _assert_no_raw_numbers(label: String, panel: Control) -> void:
	var decimal := RegEx.create_from_string("\\d\\.\\d")
	var bad: Array = []
	for node in panel.find_children("*", "Label", true, false):
		var text := (node as Label).text
		if decimal.search(text) != null or text.to_lower().contains("strength"):
			bad.append(text)
	h._assert_hud("%s: no label shows a decimal or 'strength' (%s)" % [label, bad], bad.is_empty())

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
		and story.map_story()["battlefields"] == [{"id": id, "tile": tile}])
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
	var prior := HudCampStoryVocab.losses(going, true, {})
	var dead := 0
	for frame in live.replay_frames():
		dead += int(frame["you_dead"])
	h._assert_hud("multi-turn: the new rounds start from the earlier tally (%d + %d)" % [prior[HudCampStoryVocab.LOSS_YOURS_DEAD], dead],
		prior[HudCampStoryVocab.LOSS_YOURS_DEAD] + dead
		== HudCampStoryVocab.losses(next, true, {})[HudCampStoryVocab.LOSS_YOURS_DEAD])
	live.skip_replay()
	battles.close_battle_panel(id)
	battles.reset_world_state()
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
