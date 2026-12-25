extends RefCounted

## War between peoples, seen from the client (`docs/plan_battles.md`, #850): the victory orders on a unit
## that took a camp, a unit's morale / fatigue / rout on the order of battle, the battle panel from the
## ATTACKER's side and from the DEFENDER's against a unit, and the war news on the event dock.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main` builders: a payload can carry a
## perfectly good order and still be formatted into a line the server parses as something else.

const EXPECTED_CHECKPOINTS := 67

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")

## The units the fixtures put in a fight: unit 5 is mid-battle, 6 holds the field after a win, 7 broke.
const FIGHTING_UNIT := 5
const WINNING_UNIT := 6
const ROUTED_UNIT := 7
const FIGHTING_BATTLE := 9
const FIGHTING_MORALE := 0.55
const FIGHTING_FATIGUE := 0.4
const ROUTED_FATIGUE := 0.8
## The figures the readout states, as whole percent.
const FIGHTING_MORALE_PERCENT := 55
const FIGHTING_FATIGUE_PERCENT := 40

var h
const VICTORY_BUTTONS: Array[String] = ["raid", "raze", "conquer", "withdraw"]

var _sent_units: Array = []
var _sent_battle: Array = []

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: _sent_units.append(payload))
	h._hud.battle_order_requested.connect(func(payload: Dictionary) -> void: _sent_battle.append(payload))
	await _order_of_battle()
	await _battle_panel_attacking()
	await _battle_panel_defending()
	await _battle_in_the_open()
	await _no_leader()
	_assert_command_lines()
	await _war_news()

# ---- the order of battle ---------------------------------------------------------------------------------

func _war_units() -> Array:
	var units := ArmyFx.marching()
	units[4] = ArmyFx.in_battle(ArmyFx.away(units[4], HudArmyVocab.STATUS_ENGAGED, BattleFx.FOREIGN_CAMP,
		BattleFx.FOREIGN_CAMP_NAME, 4), FIGHTING_BATTLE, FIGHTING_MORALE, FIGHTING_FATIGUE, false)
	units[5] = ArmyFx.away(units[5], HudArmyVocab.STATUS_AWAITING_VICTORY, BattleFx.FOREIGN_CAMP,
		BattleFx.FOREIGN_CAMP_NAME, 3)
	units[6] = ArmyFx.in_battle(ArmyFx.away(units[6], HudArmyVocab.STATUS_ENGAGED, BattleFx.FOREIGN_CAMP,
		BattleFx.FOREIGN_CAMP_NAME, 2), FIGHTING_BATTLE, 0.0, ROUTED_FATIGUE, true)
	return units

func _order_of_battle() -> void:
	var oob = h._hud.order_of_battle()
	h._hud.update_army(_war_units())
	oob.open_view(WINNING_UNIT)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var panel: OrderOfBattleView = oob.view_node()
	h._assert_hud("war: a unit holding the field reads 'Took <target> - your orders'",
		_text_of(panel, "StatusLine") == "Took Cinderford — your orders")
	# The choice is made on the battle result panel: the unit card says it waits and links there (no buttons).
	h._assert_hud("war: the unit card shows 'Waiting on your choice' and an 'Open battle' link, not the four buttons",
		_text_of(panel, "VictoryWaiting") == "Waiting on your choice"
		and (panel.find_child("VictoryOpenBattle", true, false) as Button) != null
		and (panel.find_child("VictoryOpenBattle", true, false) as Button).text == "Open battle ▸"
		and VICTORY_BUTTONS.all(func(order: String) -> bool: return panel.find_child("Victory_" + order, true, false) == null)
		and panel.find_child("VictoryDefault", true, false) == null)
	h._assert_hud("war: a unit awaiting orders has no Recall (Withdraw is its way home)",
		panel.find_child("RecallButton", true, false) == null)
	h._assert_hud("war: tooltips match the spec wording",
		HudArmyVocab.VICTORY_TOOLTIPS["raid"] == "Take goods and captives your warriors can carry."
		and HudArmyVocab.VICTORY_TOOLTIPS["conquer"] == "The band joins your people, restless for a while."
		and HudArmyVocab.VICTORY_TOOLTIPS["withdraw"] == "Come home with nothing.")
	await h._save("war_victory_orders")
	var opened: Array = []
	oob.battle_requested.connect(func(unit_id: int) -> void: opened.append(unit_id))
	(panel.find_child("VictoryOpenBattle", true, false) as Button).pressed.emit()
	h._assert_hud("war: the link asks for the unit's battle (got %s)" % str(opened), opened == [WINNING_UNIT])

	oob.select_unit(FIGHTING_UNIT)
	await h._settle()
	h._assert_hud("war: an engaged unit reads 'Fighting at <target>'",
		_text_of(panel, "StatusLine") == "Fighting at Cinderford")
	h._assert_hud("war: an engaged unit has no victory buttons yet and no Recall",
		panel.find_child("Victory_raid", true, false) == null and panel.find_child("RecallButton", true, false) == null)
	var readout := panel.find_child("BattleReadout", true, false)
	h._assert_hud("war: the selected unit's header carries the in-battle readout", readout != null)
	var bar := panel.find_child("MoraleBar", true, false)
	h._assert_hud("war: the morale bar states the percent on hover",
		bar != null and bar.tooltip_text == HudArmyVocab.READOUT_MORALE_TOOLTIP_FORMAT % FIGHTING_MORALE_PERCENT)
	h._assert_hud("war: fatigue is stated as a percent",
		_text_of(panel, "FatigueText") == HudArmyVocab.READOUT_FATIGUE_FORMAT % FIGHTING_FATIGUE_PERCENT)
	var shown := panel.find_child("Unit_%d" % FIGHTING_UNIT, true, false)
	h._assert_hud("war: an unbroken unit is not marked broken", shown != null
		and (shown.find_child("BrokenMark", true, false) as Label).text == "")
	await h._save("war_unit_in_battle")
	oob.select_unit(ROUTED_UNIT)
	await h._settle()
	var routed_line := _text_of(panel, HudArmyVocab.DETAIL_BATTLE_LINE_NAME)
	h._assert_hud("war: a broken unit's detail header says Broken, in the box's own words ('%s')" % routed_line,
		routed_line.begins_with("Broken") and panel.find_child("DetailHeader", true, false).find_child("BattleReadout", true, false) == null)
	var routed_box := panel.find_child("Unit_%d" % ROUTED_UNIT, true, false)
	h._assert_hud("war: its box says the same with the cross, and shows no morale or tiredness", routed_box != null
		and _text_of(routed_box, "TroopStatusLine") == routed_line
		and (routed_box.find_child("BrokenMark", true, false) as Label).text == HudCampStoryVocab.TROOP_BROKEN_MARK
		and routed_box.find_child("BattleReadout", true, false) == null)
	var boxes := panel.find_children("BattleReadout", "", true, false)
	h._assert_hud("war: every unit still fighting shows the readout on its box - %d found" % boxes.size(),
		boxes.size() >= 1)
	var home_box := panel.find_child("Unit_%d" % ArmyFx.HOME, true, false)
	h._assert_hud("war: a unit out of battle shows no readout",
		home_box != null and home_box.find_child("BattleReadout", true, false) == null)
	await h._save("war_unit_routed")
	oob.select_unit(ArmyFx.BAND_UNIT)
	# Close the chart: it shares the top-centre room with the battle card, which would sit under it.
	oob.close()
	await h._settle()

# ---- the battle panel -------------------------------------------------------------------------------------

func _side_name(panel: BattlePanel, column: String) -> String:
	var side := panel.find_child(column, true, false)
	return (side.find_child("SideName", true, false) as Label).text if side != null else ""

## Whether a switch half is the lit one: its label wears the primary variant's ink.
func _lit(root: Node, half_name: String) -> bool:
	var half := root.find_child(half_name, true, false)
	var text := half.find_child("Text", true, false) as Label if half != null else null
	return text != null and text.get_theme_color("font_color") == HudStyle.button_font_color("primary")

func _group_text(panel: BattlePanel, key: String) -> String:
	var row := panel.find_child("Row_" + key, true, false)
	if row == null:
		return ""
	for child in row.get_children():
		if child is Label:
			return (child as Label).text
	return ""

func _battle_panel_attacking() -> void:
	var battles = h._hud.battles()
	h._hud.update_battles([BattleFx.unit_attacks()])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("war: a battle where my unit attacks opens the panel", battles.is_battle_open() and panel != null)
	h._assert_hud("war: it is titled by the camp (%s)" % panel._title_label.text,
		panel._title_label.text == "BATTLE AT CINDERFORD")
	h._assert_hud("war: my unit draws NO row in the panel (its orders are in the order of battle)",
		panel.find_child("Row_unit_5", true, false) == null and _group_text(panel, "unit_5") == "")
	h._assert_hud("war: their side is the camp's army and militia, labelled as theirs",
		_group_text(panel, "army") == "Their army" and _group_text(panel, "militia") == "Their militia")
	h._assert_hud("war: the field box names my unit, and the camp it marched on",
		_side_name(panel, "You") == BattleFx.MY_UNIT_NAME and _side_name(panel, "Them") == "Cinderford")
	h._assert_hud("war: no unit order, front or pursue control is left on the panel",
		panel.find_child("Order_unit_5_hold", true, false) == null
		and panel.find_child("Pursue_unit_5", true, false) == null
		and panel.find_child("Front_unit_5_wear_down", true, false) == null)
	h._assert_hud("war: NO orders are offered on the enemy's groups",
		panel.find_child("Orders_army", true, false) == null and panel.find_child("Orders_militia", true, false) == null
		and panel.find_child("Fronts_army", true, false) == null)
	var link := panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) as Button
	h._assert_hud("war: the one link to the order of battle stands in the rows",
		link != null and link.text == HudBattleVocab.OOB_LINK_TEXT)
	await h._save("war_battle_attacking")
	# The link opens the order of battle on my unit; its "In this battle" block now carries the controls.
	var oob = h._hud.order_of_battle()
	link.pressed.emit()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("war: the link opens the order of battle", oob.is_open() and view != null)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var block: Node = view.find_child(HudBattleVocab.BATTLE_ORDERS_NAME, true, false)
	h._assert_hud("war: my engaged unit's detail shows the In this battle block", block != null)
	h._assert_hud("war: the block holds ONLY Hold / Regroup / Retreat (no second front or pursue set)",
		block != null and block.find_child("Order_hold", true, false) != null
		and block.find_child("Order_regroup", true, false) != null and block.find_child("Order_retreat", true, false) != null
		and block.find_children("Front*", "", true, false).is_empty()
		and block.find_children("*Front*", "", true, false).is_empty()
		and block.find_children("*Pursue*", "", true, false).is_empty())
	h._assert_hud("war: the standing orders are the ONE set of Front line / If they break",
		view.find_children("FrontRow", "", true, false).size() == 1 and view.find_children("PursueRow", "", true, false).size() == 1
		and view.find_child("StanceRow", true, false) != null)
	h._assert_hud("war: the standing switches read the GROUP while engaged (strike hard, pursue on)",
		_lit(view, "Front_strike_hard") and not _lit(view, "Front_wear_down") and _lit(view, "Pursue_on"))
	await h._save("war_oob_in_this_battle")
	_sent_battle.clear()
	_sent_units.clear()
	(block.find_child("Order_regroup", true, false) as Button).pressed.emit()
	(view.find_child("Pursue_off", true, false) as Button).pressed.emit()
	(view.find_child("Front_wear_down", true, false) as Button).pressed.emit()
	h._assert_hud("war: an engaged front / pursue press sends the standing order AND the battle order",
		_sent_battle.size() == 3 and _sent_units.size() == 2)
	h._assert_hud("war: the standing payloads are today's unit_orders",
		_sent_units.size() == 2 and _sent_units[0].get("verb") == HudArmyVocab.VERB_ORDERS
		and _sent_units[0].get(HudArmyVocab.PAYLOAD_PURSUE) == false
		and _sent_units[1].get(HudArmyVocab.PAYLOAD_FRONT) == "wear_down"
		and int(_sent_units[1].get(HudArmyVocab.PAYLOAD_UNIT, 0)) == FIGHTING_UNIT)
	var lines: Array = []
	for payload in _sent_battle:
		lines.append(String(MAIN_SCRIPT.format_battle_order(payload).get("line", "")))
	h._assert_hud("war: Regroup is `battle_order 0 31 unit=5 regroup` (got %s)" % [lines],
		lines.size() == 3 and lines[0] == "battle_order 0 31 unit=5 regroup")
	h._assert_hud("war: the pursue switch sets my group's pursuit off: `... unit=5 hold pursue=off`",
		lines.size() == 3 and lines[1] == "battle_order 0 31 unit=5 hold pursue=off")
	h._assert_hud("war: a front pick sends `... unit=5 hold front=wear_down`",
		lines.size() == 3 and lines[2] == "battle_order 0 31 unit=5 hold front=wear_down")
	# Not engaged: the same press sends the standing order only, and there is no block.
	oob.select_unit(4)
	await h._settle()
	_sent_battle.clear()
	_sent_units.clear()
	(oob.view_node().find_child("Front_wear_down", true, false) as Button).pressed.emit()
	h._assert_hud("war: a unit not in a battle sends unit_orders only, and shows no In this battle block",
		_sent_units.size() == 1 and _sent_battle.is_empty()
		and oob.view_node().find_child(HudBattleVocab.BATTLE_ORDERS_NAME, true, false) == null)
	oob.close()
	await h._settle()
	# A unit's group that broke: its controls are disabled.
	var broken := BattleFx.unit_attacks()
	broken[HudBattleVocab.BATTLE_GROUPS_KEY][0][HudBattleVocab.GROUP_BROKEN_KEY] = true
	h._hud.update_battles([broken])
	oob.open_view(FIGHTING_UNIT)
	await h._settle()
	var spent_block: Node = oob.view_node().find_child(HudBattleVocab.BATTLE_ORDERS_NAME, true, false)
	h._assert_hud("war: a broken group's In this battle controls are disabled",
		spent_block != null and (spent_block.find_child("Order_retreat", true, false) as Button).disabled
		and (spent_block.find_child("Order_hold", true, false) as Button).disabled
		and not (oob.view_node().find_child("Front_wear_down", true, false) as Button).disabled)
	_sent_battle.clear()
	_sent_units.clear()
	(oob.view_node().find_child("Front_wear_down", true, false) as Button).pressed.emit()
	h._assert_hud("war: a broken group's front press sends the standing order only",
		_sent_units.size() == 1 and _sent_battle.is_empty())
	oob.close()
	# Several of my unit groups in one battle, and a group that started with nobody.
	var many := BattleFx.unit_attacks()
	var second := BattleFx._unit_group(4, 5.0, 5.0, 0.0, 0.0, false, HudBattleVocab.ORDER_HOLD, false)
	second[HudBattleVocab.GROUP_UNIT_NAME_KEY] = "1st Squad"
	many[HudBattleVocab.BATTLE_GROUPS_KEY].insert(1, second)
	many[HudBattleVocab.BATTLE_GROUPS_KEY][2][HudBattleVocab.GROUP_START_KEY] = 0.0
	h._hud.update_battles([many])
	await h._settle()
	panel = battles.battle_panel()
	h._assert_hud("war: several unit groups build no Row_unit_* at all",
		panel.find_children("Row_unit_*", "", true, false).is_empty()
		and panel.find_children("Group_unit_*", "", true, false).is_empty())
	h._assert_hud("war: a group that started with nobody (the army) draws no row; the militia keeps its",
		panel.find_child("Row_army", true, false) == null and panel.find_child("Row_militia", true, false) != null)
	var opened: Array = []
	panel.order_of_battle_requested.connect(func(unit_id: int) -> void: opened.append(unit_id))
	(panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) as Button).pressed.emit()
	h._assert_hud("war: the link names the viewer's FIRST unit group (got %s)" % [opened],
		opened == [FIGHTING_UNIT])
	await h._settle()
	oob.close()
	battles.close_battle_panel()
	h._hud.update_battles([])
	await h._settle()

func _battle_panel_defending() -> void:
	var band := BandFx.band_fixture()
	h._hud.update_band_alerts([band])
	var camp := int(band["band_id"])
	var battles = h._hud.battles()
	h._hud.update_battles([BattleFx.unit_attacked(camp)])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("war: a battle at my camp against a unit opens the panel", battles.is_battle_open() and panel != null)
	h._assert_hud("war: it is titled by my camp (%s)" % panel._title_label.text,
		panel._title_label.text == "BATTLE AT %s" % String(band["name"]).to_upper())
	h._assert_hud("war: their unit draws no row, the field box names it",
		_group_text(panel, "unit_900") == "" and _side_name(panel, "Them") == BattleFx.RIVAL_UNIT_NAME)
	h._assert_hud("war: my camp's army and militia keep their own names",
		_group_text(panel, "army") == "Army" and _group_text(panel, "militia") == "Militia")
	h._assert_hud("war: the field box names the attacking unit and its count",
		_side_name(panel, "Them") == BattleFx.RIVAL_UNIT_NAME
		and (panel.find_child("Them", true, false).find_child("SideMix", true, false) as Label).text.begins_with("10 fighting · strength "))
	h._assert_hud("war: orders on my army, and NO row for the attacking unit",
		panel.find_child("Order_army_hold", true, false) != null
		and panel.find_child("Row_unit_900", true, false) == null)
	await h._save("war_battle_defending")
	_sent_battle.clear()
	(panel.find_child("Order_army_regroup", true, false) as Button).pressed.emit()
	var line := String(MAIN_SCRIPT.format_battle_order(_sent_battle[0]).get("line", "")) if _sent_battle.size() == 1 else ""
	h._assert_hud("war: my army's order still sends the camp form (got %s)" % line,
		line == "battle_order 0 %d army regroup" % camp)
	# The sim always sends a militia group in a camp battle; with nobody in it the group draws no row and the
	# stayed-home row stands in for it.
	var no_militia := BattleFx.unit_attacked(camp)
	for group_variant in no_militia[HudBattleVocab.BATTLE_GROUPS_KEY]:
		var group: Dictionary = group_variant
		if String(group[HudBattleVocab.GROUP_KIND_KEY]) == HudBattleVocab.GROUP_MILITIA:
			group[HudBattleVocab.GROUP_START_KEY] = 0.0
	h._hud.update_battles([no_militia])
	await h._settle()
	panel = battles.battle_panel()
	h._assert_hud("war: a camp battle whose militia group started with nobody shows the stayed-home row, not a militia row",
		panel != null and panel.find_child("Row_militia_home", true, false) != null
		and panel.find_child("Row_militia", true, false) == null)
	battles.close_battle_panel()
	h._hud.update_battles([])
	await h._settle()
	await _oob_link_cases(camp)

## The OobLink on a SETTLED battle too: the unit it opens, or none (militia-only, onlooker), and a fixed size.
func _oob_link_cases(camp: int) -> void:
	var battles = h._hud.battles()
	var units := _war_units()
	for unit in units:
		unit["has_station"] = false
		unit["station_band"] = 0
		if int(unit["id"]) == ArmyFx.HOME or int(unit["id"]) == 4:
			unit["has_station"] = true
			unit["station_band"] = camp
	h._hud.update_army(units)
	var field := BattleFx.field_battle(true, HudBattleVocab.OUTCOME_CAMP_TAKEN)
	h._hud.update_battles([field])
	await h._settle()
	var panel: BattlePanel = battles.panel_for(BattleFx.FIELD_BATTLE_ID)
	var opened: Array = []
	panel.order_of_battle_requested.connect(func(unit_id: int) -> void: opened.append(unit_id))
	var link := panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) as Button
	h._assert_hud("link: a settled battle in the open with my unit carries the link (and no rows)",
		link != null and link.text == "Order of battle →" and panel.find_children("Row_*", "", true, false).is_empty())
	if link != null:
		link.pressed.emit()
	h._assert_hud("link: it opens my unit (got %s)" % [opened], opened == [FIGHTING_UNIT])
	await h._settle()
	var stage: StageController = h._hud.stage()
	var battle_surface := HudStageVocab.battle_surface(BattleFx.FIELD_BATTLE_ID)
	h._assert_hud("link: the order of battle is showing and the battle stays a held tab",
		stage.is_showing(HudStageVocab.ID_ARMY) and stage.is_open(battle_surface))
	await h._save("war_oob_from_battle_link")
	stage.back()
	await h._settle()
	h._assert_hud("link: Back returns to the battle", stage.is_showing(battle_surface))
	h._hud.order_of_battle().close()
	var settled := BattleFx.unit_attacked(camp)
	settled[HudBattleVocab.BATTLE_OUTCOME_KEY] = HudBattleVocab.OUTCOME_CAMP_HELD
	battles.close_battle_panel()
	h._hud.update_battles([settled])
	battles.reopen(int(settled[HudBattleVocab.BATTLE_ID_KEY]))
	await h._settle()
	panel = battles.panel_for(int(settled[HudBattleVocab.BATTLE_ID_KEY]))
	opened.clear()
	panel.order_of_battle_requested.connect(func(unit_id: int) -> void: opened.append(unit_id))
	link = panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) as Button
	h._assert_hud("link: a settled camp battle with my army group carries it", link != null)
	if link != null:
		link.pressed.emit()
	h._assert_hud("link: it opens the first Squad standing at the camp (got %s)" % [opened], opened == [ArmyFx.HOME])
	h._hud.order_of_battle().close()
	var size_before := panel.size
	var nodes_before := panel.find_children("*", "", true, false).size()
	panel.restart_replay()
	await h._settle()
	panel.skip_replay()
	await h._settle()
	h._assert_hud("link: the panel's size and node count never change across a replay",
		panel.size == size_before and panel.find_children("*", "", true, false).size() == nodes_before)
	var militia_only := BattleFx.unit_attacked(camp)
	militia_only[HudBattleVocab.BATTLE_OUTCOME_KEY] = HudBattleVocab.OUTCOME_CAMP_HELD
	militia_only[HudBattleVocab.BATTLE_GROUPS_KEY][0][HudBattleVocab.GROUP_START_KEY] = 0.0
	battles.close_battle_panel()
	h._hud.update_battles([militia_only])
	battles.reopen(int(militia_only[HudBattleVocab.BATTLE_ID_KEY]))
	await h._settle()
	panel = battles.panel_for(int(militia_only[HudBattleVocab.BATTLE_ID_KEY]))
	h._assert_hud("link: a militia-only fight has no link",
		panel != null and panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) == null)
	var watch := BattleFx.onlooker_field_battle(4, 4)
	battles.close_battle_panel()
	h._hud.update_battles([watch])
	battles.reopen(int(watch[HudBattleVocab.BATTLE_ID_KEY]))
	await h._settle()
	panel = battles.panel_for(int(watch[HudBattleVocab.BATTLE_ID_KEY]))
	h._assert_hud("link: an onlooker's battle has no link",
		panel != null and panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) == null)
	battles.reset_world_state()
	h._hud.update_battles([])
	await h._settle()

## **A battle in the open, from both sides.** Titled "BATTLE IN THE OPEN" (never a camp), both groups are
## units: mine (by unit id in my army section) is orderable and named from it, theirs is read-only. The outcome
## is told from MY side: `camp_taken` means the ATTACKING side prevailed, so it is a win when my unit attacked
## and a loss when theirs did, and the words "camp taken / held" never appear.
func _battle_in_the_open() -> void:
	var battles = h._hud.battles()
	h._hud.update_army(ArmyFx.marching())
	h._hud.update_battles([BattleFx.field_battle(true)])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("open: a battle in the open opens the panel", battles.is_battle_open() and panel != null)
	h._assert_hud("open: it is titled for the open, not a camp (%s)" % panel._title_label.text,
		panel._title_label.text == HudBattleVocab.BATTLE_FIELD_TITLE)
	h._assert_hud("open: my side is named from the army section; theirs is the attacking people's unit",
		_side_name(panel, "You") == BattleFx.MY_UNIT_NAME and _side_name(panel, "Them") == BattleFx.RIVAL_UNIT_NAME)
	# A group whose unit name is empty falls back to the generic words on the field box.
	var nameless := BattleFx.field_battle(true)
	nameless[HudBattleVocab.BATTLE_GROUPS_KEY][1][HudBattleVocab.GROUP_UNIT_NAME_KEY] = ""
	h._hud.update_battles([nameless])
	await h._settle()
	h._assert_hud("open: an empty unit name falls back to the attacker's name on the field box",
		_side_name(panel, "Them") != "")
	h._hud.update_battles([BattleFx.field_battle(true)])
	await h._settle()
	h._assert_hud("open: no unit rows and no army or militia rows, one link to the order of battle",
		panel.find_children("Row_*", "", true, false).is_empty()
		and panel.find_child(HudBattleVocab.OOB_LINK_NAME, true, false) != null)
	await h._save("open_battle_attacking")
	# The order is given in the order of battle and names the unit's own band, as the panel's button did.
	var units := _war_units()
	units[4] = ArmyFx.in_battle(units[4], BattleFx.FIELD_BATTLE_ID, FIGHTING_MORALE, FIGHTING_FATIGUE, false)
	h._hud.update_army(units)
	var oob = h._hud.order_of_battle()
	oob.open_view(FIGHTING_UNIT)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var block: Node = oob.view_node().find_child(HudBattleVocab.BATTLE_ORDERS_NAME, true, false)
	h._assert_hud("open: the unit's detail carries the In this battle block", block != null)
	_sent_battle.clear()
	(block.find_child("Order_retreat", true, false) as Button).pressed.emit()
	h._assert_hud("open: the Retreat payload is exactly the panel button's (got %s)" % [_sent_battle],
		_sent_battle == [{"faction": 0, "band_id": ArmyFx.BAND_ID, "group": "unit", "unit_id": FIGHTING_UNIT,
			"order": "retreat"}])
	var line := String(MAIN_SCRIPT.format_battle_order(_sent_battle[0]).get("line", "")) if _sent_battle.size() == 1 else ""
	h._assert_hud("open: my order names the unit's own band (got %s)" % line,
		line == "battle_order 0 %d unit=5 retreat" % ArmyFx.BAND_ID)
	oob.close()
	await h._settle()
	var outcomes := {
		HudBattleVocab.OUTCOME_CAMP_TAKEN: HudBattleVocab.BATTLE_FIELD_WON.to_upper(),
		HudBattleVocab.OUTCOME_CAMP_HELD: HudBattleVocab.BATTLE_FIELD_LOST.to_upper(),
		HudBattleVocab.OUTCOME_SPARED: HudCampStoryVocab.VERDICT_SPARED,
	}
	var field_marks := {HudBattleVocab.OUTCOME_CAMP_TAKEN: HudCampStoryVocab.BATTLE_STATE_HELD,
		HudBattleVocab.OUTCOME_CAMP_HELD: HudCampStoryVocab.BATTLE_STATE_FALLEN,
		HudBattleVocab.OUTCOME_SPARED: HudCampStoryVocab.BATTLE_STATE_HELD}
	for outcome in outcomes:
		h._assert_hud("open: the map marks outcome %s as %s" % [outcome, field_marks[outcome]],
			h._hud.battles().mark_state(BattleFx.field_battle(true, outcome)) == field_marks[outcome])
		h._hud.battles().update_battles([BattleFx.field_battle(true, outcome)])
		await h._settle()
		h._assert_hud("open: my unit attacked, outcome %s reads '%s'" % [outcome, outcomes[outcome]],
			_text_of(panel, "OutcomeLine") == outcomes[outcome])
		if outcome == HudBattleVocab.OUTCOME_SPARED:
			var words := [_text_of(panel, "OutcomeLine"), _text_of(panel, "VerdictWhy"), _text_of(panel, "VerdictCost"),
				panel._title_label.text]
			h._assert_hud("open: a spared fight in the open never says camp (%s)" % [words],
				String(" ".join(words)).to_lower().find("camp") == -1)
			var onlook := HudCampStoryVocab.onlooker_verdict(BattleFx.field_battle(true, outcome), "", "Ashfolk", "Reedwalkers", {})
			h._assert_hud("open: and neither does an onlooker's verdict of it",
				(String(onlook["head"]) + " " + String(onlook["why"])).to_lower().find("camp") == -1)
		if outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN:
			await h._save("open_battle_won")
	# From the other side: their unit has the lower id, so it is the attacker and `camp_taken` is MY loss.
	h._hud.battles().update_battles([BattleFx.field_battle(false)])
	await h._settle()
	h._assert_hud("open: when they attack, their side carries the attacker's name",
		_side_name(panel, "Them") == BattleFx.RIVAL_UNIT_NAME)
	await h._save("open_battle_defending")
	h._hud.battles().update_battles([BattleFx.field_battle(false, HudBattleVocab.OUTCOME_CAMP_TAKEN)])
	await h._settle()
	h._assert_hud("open: their attack prevailed is MY loss", _text_of(panel, "OutcomeLine") == HudBattleVocab.BATTLE_FIELD_LOST.to_upper())
	await h._save("open_battle_lost")
	h._hud.battles().update_battles([BattleFx.field_battle(false, HudBattleVocab.OUTCOME_CAMP_HELD)])
	await h._settle()
	h._assert_hud("open: their attack repulsed is MY win", _text_of(panel, "OutcomeLine") == HudBattleVocab.BATTLE_FIELD_WON.to_upper())
	h._assert_hud("open: no camp words anywhere in the settled panel",
		_text_of(panel, "OutcomeLine").find("amp") == -1 and panel._title_label.text.find("CAMP") == -1)
	battles.close_battle_panel()
	h._hud.update_battles([])
	battles.reset_world_state()
	await h._settle()
	await _open_feed()

## The feed rows a battle in the open writes (no band; `field=<x>,<y>`): the sim's label stands, the detail
## words the hex, and neither a "camp 0" nor the raw unit ids reach the row.
func _open_feed() -> void:
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		dock.set_channel_enabled(String(channel), true)
	dock.reset()
	dock.ingest_events([
		_news_row(7101, "battle_started", "Marching forces meet in the open",
			"battle=11 field=33,9 units=5,900"),
		_news_row(7102, "battle_started", "A force joins the fighting in the open",
			"battle=11 field=33,9 units=6"),
	])
	await h._settle()
	h._assert_hud("open feed: a unit battle_started leaves the dock collapsed", not dock.is_expanded())
	for event in dock._events:
		var label: String = dock._row_label(event)
		h._assert_hud("open feed: '%s' keeps the sim's label and never says camp 0" % label,
			label.find("amp 0") == -1 and label.find("Band 0") == -1 and label.find("in the open") != -1)
	var phrase := EventDockPanel.detail_phrase("battle=11 field=33,9 units=5,900")
	h._assert_hud("open feed: the detail words the hex and hides the unit ids (got '%s')" % phrase,
		phrase.find("In the open (33, 9)") != -1 and phrase.find("900") == -1)
	dock.ingest_events([_news_row(7103, "battle_started", "Grey wolves attack the camp",
		"band=1 battle=12 army=8.000 militia=4.000 pack=6.000 species=Grey Wolf Pack")])
	h._assert_hud("open feed: a pack battle_started leaves the dock collapsed", not dock.is_expanded())
	await h._save("open_battle_feed")
	dock.queue_free()
	await h._settle()

## **No leader**: units start leaderless (the wire's empty leader name); only a band's top unit is led by its
## chief. The box's disc is a dashed ring, the header's portrait says so on hover and the leader card it opens
## explains where leaders come from.
func _no_leader() -> void:
	var oob = h._hud.order_of_battle()
	h._hud.update_army(ArmyFx.leaderless(ArmyFx.two_level(), [ArmyFx.HOME]))
	oob.open_view(ArmyFx.HOME)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var panel: OrderOfBattleView = oob.view_node()
	var chart: ArmyChart = panel.chart()
	var no_leader_tip := String(chart._get_tooltip(chart.box_screen_rect(ArmyFx.HOME).get_center()))
	h._assert_hud("leader: a leaderless unit's box tooltip says 'no leader'", no_leader_tip.ends_with("no leader"))
	var header_disc := panel.find_child("HeaderPortrait", true, false) as InitialsDisc
	h._assert_hud("leader: the header disc is the plain placeholder (no portrait) and says why on hover",
		header_disc != null and not header_disc.has_portrait()
		and header_disc.tooltip_text == HudArmyVocab.LEADER_PORTRAIT_NO_LEADER_TOOLTIP)
	h._assert_hud("leader: the leader card is shut until the portrait is pressed",
		panel.find_child(HudArmyVocab.LEADER_CARD_NAME, true, false) == null)
	await h._save("oob_no_leader_orders")
	header_disc.pressed.emit()
	await h._settle()
	h._assert_hud("leader: the leader card says where leaders come from",
		_text_of(panel, "NoLeader") == HudArmyVocab.LEADER_CARD_NO_LEADER)
	await h._save("oob_no_leader_card")
	oob.select_unit(ArmyFx.BAND_UNIT)
	await h._settle()
	h._assert_hud("leader: a led unit still shows its leader and a portrait",
		panel.find_child("NoLeader", true, false) == null)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	oob.close()
	h._hud.update_army([])
	await h._settle()

func _label_containing(root: Node, text: String) -> Label:
	for node in root.find_children("*", "Label", true, false):
		if (node as Label).text.find(text) != -1:
			return node
	return null

func _label_with(root: Node, text: String) -> Label:
	for node in root.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return node
	return null

func _assert_command_lines() -> void:
	var u := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	for order in HudArmyVocab.VICTORY_ORDERS:
		h._assert_hud("war cmd: unit_victory %s" % order,
			u.call({"verb": "victory", "faction": 0, "unit": 9, "order": order}) == "unit_victory 0 9 %s" % order)
	h._assert_hud("war cmd: a victory with no or an unknown order declines",
		u.call({"verb": "victory", "faction": 0, "unit": 9}) == ""
		and u.call({"verb": "victory", "faction": 0, "unit": 9, "order": "pillage"}) == "")
	var b := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_battle_order(p).get("line", ""))
	h._assert_hud("war cmd: a unit group's order",
		b.call({"faction": 0, "band_id": 31, "group": "unit", "unit_id": 5, "order": "retreat"})
		== "battle_order 0 31 unit=5 retreat")
	h._assert_hud("war cmd: a unit group with no unit id declines",
		b.call({"faction": 0, "band_id": 31, "group": "unit", "order": "hold"}) == "")
	h._assert_hud("war cmd: the army and militia forms are unchanged",
		b.call({"faction": 0, "band_id": 7, "group": "army", "order": "hold", "pursue": true})
		== "battle_order 0 7 army hold pursue=on"
		and b.call({"faction": 0, "band_id": 7, "group": "militia", "order": "retreat"}) == "")

# ---- the war news --------------------------------------------------------------------------------------------

const PLAYER_BAND := "7"
const PLAYER_BAND_NAME := "Saltmarch"
const RIVAL_PEOPLE := "Riverfolk"

func _news_row(seq: int, kind: String, label: String, detail: String) -> Dictionary:
	return {"tick": 40, "kind": kind, "faction": 0, "label": label, "detail": detail, "seq": seq}

func _war_news() -> void:
	FactionNames.update([{"faction": 2, "name": RIVAL_PEOPLE}, {"faction": 1, "name": "Cindermen"}])
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_band_labels({PLAYER_BAND: PLAYER_BAND_NAME})
	dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		dock.set_channel_enabled(String(channel), true)
	dock.reset()
	dock.set_expanded(true)
	dock.ingest_events([
		_news_row(7001, "camp_raided", "Cinderford of Faction 1 raided by us", "band=31 from=1 to=0 side=gained captives=2"),
		_news_row(7002, "camp_raided", "Saltmarch was raided by Faction 2", "band=7 from=0 to=2 side=lost captives=1"),
		_news_row(7003, "camp_razed", "Cinderford of Faction 1 razed by us", "band=31 from=1 to=0 side=gained captives=0"),
		_news_row(7004, "camp_razed", "Saltmarch was razed by Faction 2", "band=7 from=0 to=2 side=lost captives=3"),
		_news_row(7005, "camp_conquered", "Cinderford of Faction 1 conquered by us", "band=31 from=1 to=0 side=gained captives=0"),
		_news_row(7006, "camp_conquered", "Saltmarch was conquered by Faction 2", "band=7 from=0 to=2 side=lost captives=0"),
	])
	await h._settle()
	var by_seq := {}
	for event in dock._events:
		by_seq[int(event.get("seq", 0))] = event
	var expected := {
		7001: "You raided Cinderford",
		7002: "%s raided %s" % [RIVAL_PEOPLE, PLAYER_BAND_NAME],
		7003: "You burned Cinderford",
		7004: "%s burned %s" % [RIVAL_PEOPLE, PLAYER_BAND_NAME],
		7005: "You conquered Cinderford",
		7006: "%s conquered %s" % [RIVAL_PEOPLE, PLAYER_BAND_NAME],
	}
	for seq in expected:
		var event: Dictionary = by_seq.get(seq, {})
		var got: String = dock._row_label(event) if not event.is_empty() else "(no row)"
		h._assert_hud("war news: row %d reads '%s' (got '%s')" % [seq, expected[seq], got], got == expected[seq])
	h._assert_hud("war news: a raid is Notable on both sides",
		by_seq[7001]["rung"] == HudEventVocab.RUNG_NOTABLE and by_seq[7002]["rung"] == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("war news: a raze is Notable on both sides",
		by_seq[7003]["rung"] == HudEventVocab.RUNG_NOTABLE and by_seq[7004]["rung"] == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("war news: a conquest is Alert, including the band we gained",
		by_seq[7005]["rung"] == HudEventVocab.RUNG_ALERT and by_seq[7006]["rung"] == HudEventVocab.RUNG_ALERT)
	h._assert_hud("war news: no raw ids or captives token reach the detail phrase",
		EventDockPanel.detail_phrase("band=31 from=1 to=0 side=gained captives=2") == "")
	h._assert_hud("war news: every row is in the dock's visible set at the default detail level",
		dock._visible_events().size() == expected.size())
	await h._save("war_news")
	dock.queue_free()
	await h._settle()
	FactionNames.reset()

func _text_of(root: Node, node_name: String) -> String:
	var node := root.find_child(node_name, true, false)
	return (node as Label).text if node is Label else ""
