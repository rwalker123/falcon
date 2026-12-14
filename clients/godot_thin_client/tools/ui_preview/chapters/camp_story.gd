extends RefCounted

## The camp-under-attack story (`docs/plan_battles.md`): event rows in plain words, and the narrative fork that
## WAITS while a battle surface is up (held behind a chip; End Turn asks it first, then ends the turn).

const EXPECTED_CHECKPOINTS := 74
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
	orb.advance_requested.connect(func() -> void: _advances += 1)
	orb.answer_fork_requested.connect(func(_p: Dictionary) -> void: _answers += 1)
	orb.set_card_up(true)
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("a fork never opens over a battle surface", not orb._fork_panel.visible)
	h._assert_hud("the held fork shows its chip", orb.is_fork_held() and orb.held_chip() != null and orb.held_chip().visible)
	h._assert_hud("a held fork does not block the orb", not orb._turn_orb.has_blocking_entry())
	await h._save("fork_held_chip")
	h._assert_hud("End Turn asks the question first, not yet advancing", orb._intercept_advance() and _advances == 0)
	await h._settle()
	h._assert_hud("End Turn opened the fork", orb._fork_panel.visible)
	orb._on_fork_answer_selected({"beat_id": FORK_BEAT, "choice_id": "yes_trail"})
	await h._settle()
	h._assert_hud("answering the held fork ends the turn", _answers == 1 and _advances == 1)
	# The answer above went straight to the controller, so the panel it opened is still up: close it.
	orb._fork_panel.close()
	orb.set_card_up(false)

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
	var recon := StoryFx.recon_party(band_id)
	var party_name := HudFormat.band_name(recon)
	h._assert_hud("warning: a party following an army is named Recon in rows (%s)" % party_name,
		party_name.contains("Recon") and not party_name.contains("Scout"))
	var mission_line := DetailFormat.party_mission_label(recon, h._hud._band_labor.sighted_army_name(StoryFx.ENEMY_UNIT))
	h._assert_hud("warning: its mission line names the army it follows (%s)" % mission_line,
		mission_line == "Recon (following %s)" % StoryFx.ENEMY_NAME)
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	h._assert_hud("warning: the warning card is a card that is up", orb._card_up)
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("warning: the fork waits for End Turn, no fork panel under the card (held %s, panel %s)"
		% [orb.is_fork_held(), orb._fork_panel.visible],
		orb.is_fork_held() and not orb._fork_panel.visible)
	h._assert_hud("warning: ordinary scouting stays Scout",
		HudFormat.band_name({"name": "Saltmarch", "is_expedition": true, "expedition_mission": "scout"}).contains("Scout"))
	h._assert_hud("warning: the map has a reach ring and an arrow for it", story.map_story()["closing"].size() == 1)
	await h._save("camp_warning")
	h._hud.update_pending_forks([])
	h._assert_hud("warning: there is no Ready the militia button", card.find_child("ReadyMilitia", true, false) == null)
	(card.find_child("Scouts", true, false) as Button).pressed.emit()
	h._assert_hud("warning: scouts follow that army",
		_expeditions.size() == 1 and int(_expeditions[0].get("follow_unit", 0)) == StoryFx.ENEMY_UNIT)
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
	h._assert_hud("gates: the narrative fork holds", story.is_busy())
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
	story._on_choice(HudCampStoryVocab.CHOICE_SALLY)
	h._assert_hud("gates: the sally sends only the Squad at home, not the marching one (%s)" % [_orders],
		_orders.size() == 1 and int(_orders[0].get(HudArmyVocab.PAYLOAD_UNIT, 0)) == StoryFx.HOME_UNIT_ID)
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	(card.find_child("Choice_%s" % HudCampStoryVocab.CHOICE_MOVE, true, false) as Button).pressed.emit()
	h._assert_hud("gates: moving the band away begins move targeting", _moves.size() == 1)
	h._hud.update_sighted_armies([])
	await h._settle()
	h._assert_hud("gates: the caption clears once the army is gone", story.end_turn_caption() == "")

func _replays(story: CampStoryController, camp: Dictionary, band_id: int) -> void:
	h._hud.update_battles([StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN, StoryFx.ROUND_COUNT)])
	await h._settle()
	var overlay := story.replay_overlay()
	h._assert_hud("replay: the overlay plays", overlay != null)
	h._assert_hud("replay: the fork holds while it plays", story.is_busy())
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
	h._assert_hud("replay: the aftermath leaves no battle panel under it", not h._hud.battles().is_battle_open())
	h._assert_hud("replay: the fork holds under the aftermath", h._hud.turn_orb_controller()._card_up)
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
