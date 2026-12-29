extends RefCounted

## **AFTER THE BATTLE** (`CampAftermathPanel`): the camp outcome events (raid, raze, conquest, withdrawal, one row per people)
## open a stage question naming what happened and what moved. Staged here: a raid seen from both sides, a raze with its
## Burned group, a conquest, a withdrawal, two outcomes in one turn (the second waits as an orb row), the reopen row after a
## close and its dropping on the next turn, plus the camp battle's new verdict wording for both sides of a `camp_taken` and
## the dock staying collapsed when a battle starts.

const EXPECTED_CHECKPOINTS := 50

const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")

const TURN := 50
const OUR_CAMP := 7
const THEIR_CAMP := 31
const OUR_PEOPLE := 0
const RIVAL := 2
const RIVAL_NAME := "Riverfolk"
const CINDER_PEOPLE := 1
const CINDER_NAME := "Cindermen"

var h
var _seq := 8000

func _row(kind: String, faction: int, label: String, detail: String) -> Dictionary:
	_seq += 1
	return {"tick": TURN - 1, "kind": kind, "faction": faction, "label": label, "detail": detail, "seq": _seq}

func _panel(id: int) -> CampAftermathPanel:
	return h._hud.aftermath().panel_for(id)

func _label(panel: Node, node_name: String) -> String:
	var node := panel.find_child(node_name, true, false)
	return (node as Label).text if node is Label else ""

func _row_count(panel: Node, id: String) -> String:
	var row := panel.find_child(HudAftermathVocab.ROW_NODE_FORMAT % id, true, false)
	var count := row.find_child(HudAftermathVocab.COUNT_NODE, true, false) if row != null else null
	return (count as Label).text if count is Label else ""

func _row_tip(panel: Node, id: String) -> String:
	var row := panel.find_child(HudAftermathVocab.ROW_NODE_FORMAT % id, true, false)
	return (row as Control).tooltip_text if row != null else ""

## Files `events`, answers the id of the newest outcome.
func _file(events: Array) -> int:
	var aftermath = h._hud.aftermath()
	var before: Array = aftermath.outcome_ids()
	h._hud.ingest_command_events(events)
	await h._settle()
	await h._settle()
	var ids: Array = aftermath.outcome_ids()
	ids.sort()
	return int(ids.back()) if ids.size() > before.size() else 0

func _close(id: int) -> void:
	h._hud.aftermath().close(id)
	await h._settle()

func run(harness) -> void:
	h = harness
	FactionNames.update([{"faction": RIVAL, "name": RIVAL_NAME}, {"faction": CINDER_PEOPLE, "name": CINDER_NAME}])
	h._hud.update_overlay(TURN, {})
	var aftermath = h._hud.aftermath()

	# A raid on us: the lost side. Items named from the kit roster where the client has a name, else the id read as words.
	h._hud.update_equipment_config(JSON.stringify({"items": {"spear": {"display_name": "Spear"}}}))
	var raided := await _file([
		_row("camp_raided", OUR_PEOPLE, "Saltmarch was raided by Faction 2",
			"band=%d from=%d to=%d side=lost captives=2 food=40 took=spear:6,hide:3,flint_blank:2" % [OUR_CAMP, OUR_PEOPLE, RIVAL]),
		_row("camp_raided", RIVAL, "Saltmarch of Faction 0 raided by us",
			"band=%d from=%d to=%d side=gained captives=2 food=40 took=spear:6,hide:3,flint_blank:2" % [OUR_CAMP, OUR_PEOPLE, RIVAL]),
	])
	var panel := _panel(raided)
	h._assert_hud("raid (lost): the panel opens on the stage, one outcome for the pair", raided != 0 and panel != null and panel.is_open()
		and aftermath.outcome_ids().size() == 1)
	h._assert_hud("raid (lost): the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "%s raided Saltmarch" % RIVAL_NAME)
	h._assert_hud("raid (lost): the group is headed Carried off with its totals (%s)" % _label(panel, "AftermathTotals_0"),
		_label(panel, "AftermathTotals_0") == "Carried off · 53 goods, 5 kinds")
	h._assert_hud("raid (lost): counts read captives 2, food 40, spears 6, hides 3 (%s %s %s %s)"
			% [_row_count(panel, "captives"), _row_count(panel, "food"), _row_count(panel, "spear"), _row_count(panel, "hide")],
		_row_count(panel, "captives") == "2" and _row_count(panel, "food") == "40" and _row_count(panel, "spear") == "6"
		and _row_count(panel, "hide") == "3")
	h._assert_hud("raid (lost): an id with no client name reads as words ('%s')" % _row_tip(panel, "flint_blank"),
		_row_tip(panel, "flint_blank") == "Flint Blank: 2 carried off.")
	h._assert_hud("raid (lost): a catalogued item uses its name ('%s')" % _row_tip(panel, "spear"),
		_row_tip(panel, "spear") == "Spear: 6 carried off.")
	await h._save("aftermath_raid_lost")
	await _close(raided)
	h._assert_hud("raid: closing leaves a reopen row in the orb",
		(aftermath._last_rows as Array).size() == 1 and String(aftermath._last_rows[0]["detail"]) == "%s raided Saltmarch" % RIVAL_NAME)
	aftermath.reopen(raided)
	await h._settle()
	h._assert_hud("raid: the reopen row brings the panel back", _panel(raided).is_open())
	await _close(raided)

	# The same raid from the other side: a gained row for the raider, who is the viewer here.
	h._hud.update_overlay(TURN + 1, {})
	h._assert_hud("raid: the next turn drops the outcome and its row", aftermath.outcome_ids().is_empty()
		and (aftermath._last_rows as Array).is_empty())
	await h._settle()
	h._hud.update_overlay(TURN + 1, {})
	var gained := await _file([_row_at(TURN + 1, "camp_raided", OUR_PEOPLE, "Cinderford of Faction 1 raided by us",
		"band=%d from=%d to=%d side=gained captives=3 food=25 took=spear:4" % [THEIR_CAMP, CINDER_PEOPLE, OUR_PEOPLE])])
	panel = _panel(gained)
	h._assert_hud("raid (gained): the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "You raided Cinderford")
	h._assert_hud("raid (gained): the tooltip says carried off ('%s') and the totals read goods and kinds" % _row_tip(panel, "spear"),
		_label(panel, "AftermathTotals_0") == "Carried off · 32 goods, 3 kinds" and _row_tip(panel, "spear") == "Spear: 4 carried off.")
	await h._save("aftermath_raid_gained")
	await _close(gained)

	# A raze: the burned group beside what was taken.
	h._hud.update_overlay(TURN + 2, {})
	var razed := await _file([_row_at(TURN + 2, "camp_razed", OUR_PEOPLE, "Saltmarch was razed by Faction 2",
		"band=%d from=%d to=%d side=lost captives=1 food=30 took=hide:2 burned_food=30 burned=fodder:12,hide:2" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(razed)
	h._assert_hud("raze: the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "%s burned Saltmarch" % RIVAL_NAME)
	h._assert_hud("raze: a second group Burned lists the burned food and goods (%s)" % _label(panel, "AftermathTotals_1"),
		_label(panel, "AftermathTotals_1") == "Burned · 44 goods, 3 kinds"
		and panel.find_child("AftermathGrid_1", true, false).find_child(HudAftermathVocab.ROW_NODE_FORMAT % "fodder", true, false) != null)
	await h._save("aftermath_raze")
	await _close(razed)

	# A conquest, from the conquered side.
	h._hud.update_overlay(TURN + 3, {})
	var conquered := await _file([_row_at(TURN + 3, "camp_conquered", OUR_PEOPLE, "Saltmarch was conquered by Faction 2",
		"band=%d from=%d to=%d side=lost captives=0 food=0" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(conquered)
	h._assert_hud("conquest: the headline names the taker ('%s')" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "%s conquered Saltmarch" % RIVAL_NAME)
	h._assert_hud("conquest: the line says the band changes hands, and no goods list is drawn",
		_label(panel, HudAftermathVocab.LINE_NODE) == "The band and all it holds answer to them now."
		and panel.find_child(HudAftermathVocab.SCROLL_NODE, true, false) == null)
	await h._save("aftermath_conquest")
	await _close(conquered)

	# A withdrawal: the headline, and that they left with nothing.
	h._hud.update_overlay(TURN + 4, {})
	var withdrew := await _file([_row_at(TURN + 4, "camp_withdrawn", OUR_PEOPLE, "Faction 2 withdraws from Saltmarch",
		"band=%d from=%d to=%d side=lost captives=0" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(withdrew)
	h._assert_hud("withdrawal: the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "%s withdrew from Saltmarch" % RIVAL_NAME)
	h._assert_hud("withdrawal: it says they left with nothing", _label(panel, HudAftermathVocab.LINE_NODE) == "They left with nothing.")
	await h._save("aftermath_withdrawn")
	await _close(withdrew)

	# Two outcomes in one turn: the second waits behind the first as an orb row, and onlookers' rows are ignored.
	h._hud.update_overlay(TURN + 5, {})
	var first := await _file([_row_at(TURN + 5, "camp_raided", OUR_PEOPLE, "Saltmarch was raided by Faction 2",
		"band=%d from=%d to=%d side=lost captives=1 food=5" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	var second := await _file([_row_at(TURN + 5, "camp_withdrawn", OUR_PEOPLE, "Faction 1 withdraws from Hollow",
		"band=44 from=%d to=%d side=lost captives=0" % [OUR_PEOPLE, CINDER_PEOPLE]),
		_row_at(TURN + 5, "camp_razed", RIVAL, "Hollow was razed by Faction 1", "band=45 from=%d to=%d side=lost captives=0" % [RIVAL, CINDER_PEOPLE])])
	h._assert_hud("two outcomes: the first holds the stage, the second waits (got %d held)" % aftermath.outcome_ids().size(),
		aftermath.outcome_ids().size() == 2 and h._hud.stage().is_open(HudStageVocab.aftermath_surface(first))
		and h._hud.stage().is_waiting(HudStageVocab.aftermath_surface(second)))
	await _close(first)
	h._hud.stage().take(HudStageVocab.aftermath_surface(second))
	await h._settle()
	h._assert_hud("two outcomes: taking the waiting one shows it, headed with its own camp",
		_panel(second).is_open() and _label(_panel(second), HudAftermathVocab.HEADLINE_NODE) == "%s withdrew from Hollow" % CINDER_NAME)
	await _close(second)
	h._hud.update_overlay(TURN + 9, {})
	await h._settle()

	await _large_haul()
	await _got_away()
	_verdict_wording()
	await _dock_stays_collapsed()
	FactionNames.reset()

func _row_at(tick: int, kind: String, faction: int, label: String, detail: String) -> Dictionary:
	var row := _row(kind, faction, label, detail)
	row["tick"] = tick - 1
	return row

## The camp battle's verdict now says the defence broke, not that the camp fell; the camp's fate is the victory order's.
func _verdict_wording() -> void:
	var taken := BattleFx.battle(OUR_CAMP, HudBattleVocab.OUTCOME_CAMP_TAKEN, HudBattleVocab.ORDER_HOLD, false, false)
	var mine := HudCampStoryVocab.verdict(taken, "Saltmarch", true, 4, {})
	h._assert_hud("verdict (my camp): head is '%s'" % mine["head"], mine["head"] == "SALTMARCH'S DEFENCE BROKE")
	h._assert_hud("verdict (my camp): the line says they hold it and will raid, burn or take it",
		String(mine["why"]).contains("They hold the camp and will raid, burn or take it."))
	var attacked := HudCampStoryVocab.verdict(taken, "Cinderford", false, 0, {})
	h._assert_hud("verdict (their camp): head is '%s'" % attacked["head"], attacked["head"] == "YOU TOOK CINDERFORD")
	h._assert_hud("verdict (their camp): the line says to choose", String(attacked["why"]).ends_with("Choose what to do with it."))
	var onlooker := HudCampStoryVocab.onlooker_verdict(taken, "Saltmarch", "Reedfolk", "Riverfolk", {})
	h._assert_hud("verdict (onlooker): head is '%s'" % onlooker["head"], onlooker["head"] == "SALTMARCH'S DEFENCE BROKE")
	var pack := BattleFx.pack_battle(OUR_CAMP, HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var pack_verdict := HudCampStoryVocab.verdict(pack, "Saltmarch", true, 4, {})
	h._assert_hud("verdict (pack): keeps its own wording ('%s')" % pack_verdict["head"], pack_verdict["head"] == "YOUR LINE BROKE")

const ENEMY_UNIT := 6
const ESCAPE_TOKENS := "status=%s unit=%d enemy_unit=%d against=2 fought=%d next=%s x=17 y=12 enemy_name=Snowreach_war_party unit_name=%s"

func _escape(tick: int, status: String, unit: int, fought: int, next: String, unit_name: String) -> Dictionary:
	return _row_at(tick, HudEventVocab.KIND_ARMY_GOT_AWAY, OUR_PEOPLE, "Snowreach war party of Faction 2 fell back",
		ESCAPE_TOKENS % [status, unit, ENEMY_UNIT, fought, next, unit_name])

## An army we were after got away: the same panel says so, and that our unit is on its way home.
func _got_away() -> void:
	var aftermath = h._hud.aftermath()
	h._hud.update_overlay(TURN + 20, {})
	var row := _escape(TURN + 20, "fell_back", 4, 0, "home", "Rushford_tribe_Guard")
	var id := await _file([row])
	var panel := _panel(id)
	h._assert_hud("got away: the panel opens on the stage", id != 0 and panel != null and panel.is_open())
	h._assert_hud("got away: the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "They fell back. No fight.")
	h._assert_hud("got away: the line is '%s'" % _label(panel, HudAftermathVocab.LINE_NODE),
		_label(panel, HudAftermathVocab.LINE_NODE) == "Rushford tribe Guard is heading home.")
	await h._save("aftermath_got_away")
	await _file([row])
	h._assert_hud("got away: the same row again asks nothing new", aftermath.outcome_ids().size() == 1)
	await _file([_escape(TURN + 20, "fell_back", 9, 0, "home", "2nd_Squad")])
	h._assert_hud("got away: a second unit joins the same panel ('%s')" % _label(panel, HudAftermathVocab.LINE_NODE),
		aftermath.outcome_ids().size() == 1 and _label(panel, HudAftermathVocab.LINE_NODE) == "Your 2 units are heading home.")
	await _close(id)
	h._assert_hud("got away: closing leaves a way back in the orb", (aftermath._last_rows as Array).size() == 1
		and String(aftermath._last_rows[0]["label"]) == "Snowreach war party got away")
	h._hud.update_overlay(TURN + 21, {})
	h._assert_hud("got away: the next turn drops it", aftermath.outcome_ids().is_empty() and (aftermath._last_rows as Array).is_empty())
	var after_a_fight := await _file([_escape(TURN + 21, "fell_back", 4, 1, "home", "Rushford_tribe_Guard")])
	h._assert_hud("got away after a fight: that battle had its own panel, so no second one", after_a_fight == 0)
	h._hud.update_overlay(TURN + 22, {})
	var onward := await _file([_escape(TURN + 22, "gone", 4, 0, "camp camp=9999", "Rushford_tribe_Guard")])
	panel = _panel(onward)
	h._assert_hud("got away: a destroyed army is gone, and a unit with a camp to go on to says so ('%s')" % _label(panel, HudAftermathVocab.LINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "They are gone. No fight."
		and _label(panel, HudAftermathVocab.LINE_NODE) == "Rushford tribe Guard goes on to their camp.")
	await _close(onward)
	h._hud.update_overlay(TURN + 23, {})
	await _dock_words(row)

## The event bar's words for the same two events: no raw token, and a link to the place that was left.
func _dock_words(escape: Dictionary) -> void:
	var dock: EventDockPanel = preload("res://src/ui/EventDockPanel.tscn").instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.reset()
	dock.set_expanded(true)
	dock.ingest_events([escape, _row_at(TURN + 20, HudWarnVocab.KIND_SOURCE_HOLD_ENDED, OUR_PEOPLE,
		"Soldiers of Faction 2 left tile (18, 12)", "status=left reason=recalled unit=6 source=tile:18,12 faction=2 against=0")])
	await h._settle()
	var texts: Array[String] = []
	for label in dock.find_children("*", "Label", true, false):
		if (label as Label).is_visible_in_tree():
			texts.append((label as Label).text)
	h._assert_hud("dock: the army that got away reads '%s'" % "Snowreach war party fell back. No fight.",
		texts.has("Snowreach war party fell back. No fight."))
	h._assert_hud("dock: soldiers leaving a site are named by people, with no raw token beside it (%s)" % [texts],
		texts.has("Soldiers of %s left tile (18, 12)" % RIVAL_NAME) and not texts.has("Left · Recalled"))
	h._assert_hud("dock: that line links to the place", dock.find_children("PlaceLink", "Button", true, false).size() == 1)
	dock.queue_free()
	await h._settle()

## A battle starting records its rows and leaves the dock as the player had it.
func _dock_stays_collapsed() -> void:
	var dock: EventDockPanel = preload("res://src/ui/EventDockPanel.tscn").instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.reset()
	dock.set_expanded(false)
	dock.ingest_events([{"tick": TURN, "kind": "battle_started", "faction": 0, "label": "Marching forces meet in the open",
		"detail": "battle=11 field=33,9 units=5,900", "seq": 9100}])
	await h._settle()
	h._assert_hud("battle started: the dock stays collapsed and records the row", not dock.is_expanded() and dock._events.size() == 1)
	dock.queue_free()
	await h._settle()

## A haul of `kinds` goods, counts falling from `top` by one every third kind: `good_01:top,...`.
func _took(kinds: int, top: int) -> String:
	var parts: Array[String] = []
	for i in range(kinds):
		parts.append("good_%02d:%d" % [i + 1, maxi(top - i / 3, 1)])
	return ",".join(parts)

func _total(token: String) -> int:
	var sum := 0
	for entry in HudAftermathVocab.parse_list(token):
		sum += int(entry["count"])
	return sum

## A big loot does not grow the card: the goods are a 3-column grid in an area capped at `GOODS_MAX_LINES`, scrolling inside.
func _large_haul() -> void:
	var aftermath = h._hud.aftermath()
	h._hud.update_overlay(TURN + 10, {})
	var mid_took := _took(30, 8)
	var mid := await _file([_row_at(TURN + 10, "camp_razed", OUR_PEOPLE, "Saltmarch was razed by Faction 2",
		"band=%d from=%d to=%d side=lost captives=4 food=60 took=%s burned_food=20 burned=%s" % [OUR_CAMP, OUR_PEOPLE, RIVAL, mid_took, _took(4, 6)])])
	var mid_panel := _panel(mid)
	await h._settle()
	var mid_height := mid_panel.size.y
	var mid_width := mid_panel.size.x
	await _close(mid)
	h._hud.update_overlay(TURN + 11, {})
	var big_took := _took(48, 17)
	var big_burned := _took(9, 20)
	var big := await _file([_row_at(TURN + 11, "camp_razed", OUR_PEOPLE, "Saltmarch was razed by Faction 2",
		"band=%d from=%d to=%d side=lost captives=6 food=120 took=%s burned_food=40 burned=%s" % [OUR_CAMP, OUR_PEOPLE, RIVAL, big_took, big_burned])])
	var panel := _panel(big)
	await h._settle()
	var goods := _total(big_took) + 6 + 120
	h._assert_hud("large haul: ~550 goods of 50 kinds (%d goods)" % goods, goods >= 500 and goods <= 600)
	h._assert_hud("large haul: the totals read '%s'" % _label(panel, "AftermathTotals_0"),
		_label(panel, "AftermathTotals_0") == "Carried off · %d goods, 50 kinds" % goods)
	var burned_goods := _total(big_burned) + 40
	h._assert_hud("large haul: the burned group's totals read '%s'" % _label(panel, "AftermathTotals_1"),
		_label(panel, "AftermathTotals_1") == "Burned · %d goods, 10 kinds" % burned_goods)
	var grid := panel.find_child("AftermathGrid_0", true, false) as GridContainer
	h._assert_hud("large haul: the goods are a grid of %d columns" % HudAftermathVocab.GRID_COLUMNS,
		grid != null and grid.columns == HudAftermathVocab.GRID_COLUMNS and grid.get_child_count() == 50)
	var counts: Array[int] = []
	for cell in grid.get_children():
		counts.append(int(((cell as Node).find_child(HudAftermathVocab.COUNT_NODE, true, false) as Label).text))
	var ordered := true
	for i in range(3, counts.size() - 1):
		ordered = ordered and counts[i] >= counts[i + 1]
	h._assert_hud("large haul: captives, then food, then goods by count descending (%s)" % [str(counts.slice(0, 8))],
		counts[0] == 6 and counts[1] == 120 and ordered)
	var scroll := panel.find_child(HudAftermathVocab.SCROLL_NODE, true, false) as ScrollContainer
	var line_height := HudAftermathVocab.ROW_ICON_SIZE + HudAftermathVocab.GRID_V_SEPARATION
	h._assert_hud("large haul: the goods area is capped at %d lines (%.0f px)" % [HudAftermathVocab.GOODS_MAX_LINES, scroll.custom_minimum_size.y],
		is_equal_approx(scroll.custom_minimum_size.y, HudAftermathVocab.GOODS_MAX_LINES * line_height))
	h._assert_hud("large haul: the card is as tall as a mid-size haul already past the cap (%.0f vs %.0f)" % [panel.size.y, mid_height],
		absf(panel.size.y - mid_height) < 1.0)
	h._assert_hud("large haul: the card keeps the width of a mid-size haul (%.0f vs mid %.0f)" % [panel.size.x, mid_width], is_equal_approx(panel.size.x, mid_width))
	await h._save("aftermath_large_haul")
	await _close(big)
	h._hud.update_overlay(TURN + 12, {})
