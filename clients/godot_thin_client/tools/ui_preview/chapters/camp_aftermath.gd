extends RefCounted

## **AFTER THE BATTLE** (`CampAftermathPanel`): the camp outcome events (raid, raze, conquest, withdrawal, one row per people)
## open a stage question naming what happened and what moved. Staged here: a raid seen from both sides, a raze with its
## Burned group, a conquest, a withdrawal, two outcomes in one turn (the second waits as an orb row), the reopen row after a
## close and its dropping on the next turn, plus the camp battle's new verdict wording for both sides of a `camp_taken` and
## the dock staying collapsed when a battle starts.

const EXPECTED_CHECKPOINTS := 31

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
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "Saltmarch was raided")
	h._assert_hud("raid (lost): the group is headed Taken",
		(panel.find_child("AftermathGroup_0", true, false).get_child(0) as Label).text == "TAKEN")
	h._assert_hud("raid (lost): counts read captives 2, food 40, spears 6, hides 3 (%s %s %s %s)"
			% [_row_count(panel, "captives"), _row_count(panel, "food"), _row_count(panel, "spear"), _row_count(panel, "hide")],
		_row_count(panel, "captives") == "2" and _row_count(panel, "food") == "40" and _row_count(panel, "spear") == "6"
		and _row_count(panel, "hide") == "3")
	h._assert_hud("raid (lost): an id with no client name reads as words ('%s')" % _row_tip(panel, "flint_blank"),
		_row_tip(panel, "flint_blank") == "Flint Blank: 2 taken.")
	h._assert_hud("raid (lost): a catalogued item uses its name ('%s')" % _row_tip(panel, "spear"),
		_row_tip(panel, "spear") == "Spear: 6 taken.")
	await h._save("aftermath_raid_lost")
	await _close(raided)
	h._assert_hud("raid: closing leaves a reopen row in the orb",
		(aftermath._last_rows as Array).size() == 1 and String(aftermath._last_rows[0]["detail"]) == "Saltmarch was raided")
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
	h._assert_hud("raid (gained): the group is headed Carried off and the tooltip says carried off ('%s')" % _row_tip(panel, "spear"),
		(panel.find_child("AftermathGroup_0", true, false).get_child(0) as Label).text == "CARRIED OFF"
		and _row_tip(panel, "spear") == "Spear: 4 carried off.")
	await h._save("aftermath_raid_gained")
	await _close(gained)

	# A raze: the burned group beside what was taken.
	h._hud.update_overlay(TURN + 2, {})
	var razed := await _file([_row_at(TURN + 2, "camp_razed", OUR_PEOPLE, "Saltmarch was razed by Faction 2",
		"band=%d from=%d to=%d side=lost captives=1 food=30 took=hide:2 burned_food=30 burned=fodder:12,hide:2" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(razed)
	h._assert_hud("raze: the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "Saltmarch was burned")
	h._assert_hud("raze: a second group Burned lists the burned food and goods",
		(panel.find_child("AftermathGroup_1", true, false).get_child(0) as Label).text == "BURNED"
		and panel.find_child("AftermathGroup_1", true, false).find_child(HudAftermathVocab.ROW_NODE_FORMAT % "fodder", true, false) != null)
	await h._save("aftermath_raze")
	await _close(razed)

	# A conquest, from the conquered side.
	h._hud.update_overlay(TURN + 3, {})
	var conquered := await _file([_row_at(TURN + 3, "camp_conquered", OUR_PEOPLE, "Saltmarch was conquered by Faction 2",
		"band=%d from=%d to=%d side=lost captives=0 food=0" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(conquered)
	h._assert_hud("conquest: the headline names the taker ('%s')" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "Saltmarch was taken by %s" % RIVAL_NAME)
	h._assert_hud("conquest: nothing moved, so no good rows", panel.find_child("AftermathGroup_0", true, false) == null)
	await h._save("aftermath_conquest")
	await _close(conquered)

	# A withdrawal: the headline, and `Nothing was taken.`
	h._hud.update_overlay(TURN + 4, {})
	var withdrew := await _file([_row_at(TURN + 4, "camp_withdrawn", OUR_PEOPLE, "Faction 2 withdraws from Saltmarch",
		"band=%d from=%d to=%d side=lost captives=0" % [OUR_CAMP, OUR_PEOPLE, RIVAL])])
	panel = _panel(withdrew)
	h._assert_hud("withdrawal: the headline is '%s'" % _label(panel, HudAftermathVocab.HEADLINE_NODE),
		_label(panel, HudAftermathVocab.HEADLINE_NODE) == "They withdrew from Saltmarch")
	h._assert_hud("withdrawal: it says nothing was taken", _label(panel, HudAftermathVocab.NOTHING_NODE) == "Nothing was taken.")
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
		_panel(second).is_open() and _label(_panel(second), HudAftermathVocab.HEADLINE_NODE) == "They withdrew from Hollow")
	await _close(second)
	h._hud.update_overlay(TURN + 9, {})
	await h._settle()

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
	h._assert_hud("verdict (their camp): head is '%s'" % attacked["head"], attacked["head"] == "YOU HOLD CINDERFORD")
	h._assert_hud("verdict (their camp): the line says to choose", String(attacked["why"]).ends_with("Choose what to do with it."))
	var onlooker := HudCampStoryVocab.onlooker_verdict(taken, "Saltmarch", "Reedfolk", "Riverfolk", {})
	h._assert_hud("verdict (onlooker): head is '%s'" % onlooker["head"], onlooker["head"] == "SALTMARCH'S DEFENCE BROKE")
	var pack := BattleFx.pack_battle(OUR_CAMP, HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var pack_verdict := HudCampStoryVocab.verdict(pack, "Saltmarch", true, 4, {})
	h._assert_hud("verdict (pack): keeps its own wording ('%s')" % pack_verdict["head"], pack_verdict["head"] == "YOUR LINE BROKE")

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
