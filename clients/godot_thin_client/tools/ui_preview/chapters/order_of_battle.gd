extends RefCounted

## The order of battle, as two surfaces (issue #981): the Army TAB, a read-only summary on the faction page, and the
## FULL VIEW (`OrderOfBattleView`), the org chart and detail column over a dimmed map. Three fixtures cover the
## ground: a tribe that has learned only the smallest size (its guard is one Squad), a city of Hundreds and Squads,
## and a large nation-like tree folded by the default rule.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves. The tab is built
## the way the faction page builds it (`build_zone`) and hosted on a card here; the view opens through the one entry
## point, `open_view`.

const EXPECTED_CHECKPOINTS := 111
## The id the fixture gives a unit added with + New.
const NEW_UNIT_ID := 990001

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

## Where the hosted tab sits on the frame, and the room it gets beside the card's chrome.
const TAB_HOST_POSITION := Vector2(40.0, 40.0)
const TAB_HOST_PADDING := 12

var h
var sent: Array = []

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var oob = h._hud.order_of_battle()
	await _tribe_ten(oob)
	await _guard_empty_tab(oob)
	await _city(oob)
	await _soldiers_want(oob)
	await _nation(oob)
	await _at_home_names_the_band(oob)
	await _unit_header(oob)
	await _on_the_stage(oob)
	await _width_cap(oob)
	_assert_command_lines()
	oob.close()
	h._hud.update_army([])
	h._hud.update_army_learning({})
	await h._settle()

## The Military tab for the current fixture: built as the faction page builds it, hosted on a card of the zone's width.
func _tab(frame: String) -> OrderOfBattlePanel:
	var oob = h._hud.order_of_battle()
	var host := PanelContainer.new()
	host.name = "TabHost"
	var style := HudStyle.card_stylebox()
	style.set_content_margin_all(TAB_HOST_PADDING)
	host.add_theme_stylebox_override("panel", style)
	host.custom_minimum_size = Vector2(BandCityPanel.ZONE_ARMY_WIDTH, 0.0)
	host.position = TAB_HOST_POSITION
	h._hud.add_child(host)
	var panel: OrderOfBattlePanel = oob.build_zone()
	host.add_child(panel)
	await h._settle()
	await h._save(frame)
	return panel

func _drop_tab() -> void:
	var host = h._hud.find_child("TabHost", true, false)
	if host != null:
		host.get_parent().remove_child(host)
		host.queue_free()

func _figure(root: Node, key: String) -> String:
	return _text_of(root, HudArmyVocab.FIGURE_VALUE_NODE_FORMAT % key)

## The tooltip of a chart box's soldier fill bar.
func _fill_tip(view: Node, unit_id: int) -> String:
	var bar := view.find_child("Unit_%d" % unit_id, true, false).find_child(HudArmyVocab.FILL_BAR_NAME, true, false) as Control
	return bar.tooltip_text if bar != null else ""

func _tribe_ten(oob) -> void:
	h._hud.update_army([])
	await h._settle()
	var empty: OrderOfBattlePanel = await _tab("oob_tab_empty")
	h._assert_hud("oob tab: with no army it says so and offers no button",
		_text_of(empty, "NoArmy") == HudArmyVocab.NO_ARMY_TEXT and empty.find_child(HudArmyVocab.OPEN_VIEW_NAME, true, false) == null)
	_drop_tab()
	h._hud.update_army(ArmyFx.tribe_ten())
	h._hud.update_army_learning(ArmyFx.tribe_ten_learning())
	var tab: OrderOfBattlePanel = await _tab("oob_tab_tribe_ten")
	h._assert_hud("oob tab: the tribe's three figures read 10 soldiers, none marching, Squad learned",
		_figure(tab, HudArmyVocab.FIGURE_SOLDIERS) == "10" and _figure(tab, HudArmyVocab.FIGURE_MARCHING) == "0"
		and _figure(tab, HudArmyVocab.FIGURE_LEARNED) == "Squad")
	h._assert_hud("oob tab: one row for the one army, and no problem lines",
		tab.find_child(HudArmyVocab.ARMY_ROW_NODE_FORMAT % ArmyFx.BAND_UNIT, true, false) != null
		and tab.find_children("ArmyProblem_*", "RichTextLabel", true, false).is_empty())
	h._assert_hud("oob tab: the view is not open", not oob.is_open())
	(tab.find_child(HudArmyVocab.OPEN_VIEW_NAME, true, false) as Button).pressed.emit()
	_drop_tab()
	await h._settle()
	h._assert_hud("oob view: the button opens the full view on the first army", oob.is_open() and oob.selected_id() == ArmyFx.BAND_UNIT)
	var view: OrderOfBattleView = oob.view_node()
	var ghost := view.find_child("GhostSlot", true, false)
	h._assert_hud("oob view: a guard still at Squad size shows a greyed ghost slot",
		ghost != null and not (ghost as ArmyGhost).is_enabled())
	h._assert_hud("oob view: the ghost names the next size and the battles left",
		_text_of(view, "GhostLabel") == "+ New Squad" and _text_of(view, "GhostReason").begins_with("Learn the Platoon first"))
	await h._save("oob_view_tribe_ten")
	oob.close()
	h._assert_hud("oob view: closing puts the view away", not oob.is_open())

## A guard at 0 soldiers still has its row on the tab (and the "No army yet" state is for no army at all).
func _guard_empty_tab(oob) -> void:
	h._hud.update_army(ArmyFx.guard_empty(ArmyFx.TRIBE_ID))
	h._hud.update_army_learning(ArmyFx.tribe_ten_learning())
	var tab: OrderOfBattlePanel = await _tab("oob_tab_guard_empty")
	var row := tab.find_child(HudArmyVocab.ARMY_ROW_NODE_FORMAT % ArmyFx.BAND_UNIT, true, false)
	h._assert_hud("oob tab: a guard at 0 soldiers has its row, reading '0 soldiers'",
		row != null and _text_of(row, "ArmySoldiers") == "0 soldiers" and tab.find_child("NoArmy", true, false) == null)
	_drop_tab()
	h._hud.update_army([])
	await h._settle()

## A Squad's soldiers: `10 of 28` while it stands short of its want, `8` when equal; + moves the SHOWN want at once; and
## the troop bar describes the last battle, so a changed want leaves it where it was.
func _soldiers_want(oob) -> void:
	var units := ArmyFx.two_level()
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			unit["warriors"] = 10
			unit["soldiers_want"] = 28
	h._hud.update_army(units)
	h._hud.update_army_learning(ArmyFx.learning())
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("oob soldiers: standing 10 of want 28 reads '10 of 28' under the SOLDIERS title (got '%s')" % _text_of(view, "SoldiersCount"),
		_text_of(view, "SoldiersCount") == "10 of 28" and _soldiers_titled(view))
	h._assert_hud("oob soldiers: the levy line is shown under it",
		_text_of(view, "LevyNote") == "More come from the bands each turn, as the levy allows.")
	h._assert_hud("oob soldiers: the box's fill bar says '10 of 28 soldiers.' in its tooltip",
		_fill_tip(view, ArmyFx.HOME).begins_with("10 of 28 soldiers."))
	await h._save("oob_soldiers_short")
	(view.find_child("SoldiersMore", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob soldiers: pressing + shows the new want at once ('10 of 29')",
		_text_of(view, "SoldiersCount") == "10 of 29"
		and _fill_tip(view, ArmyFx.HOME).begins_with("10 of 29 soldiers."))
	units = ArmyFx.two_level()
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			unit["warriors"] = 8
			unit["soldiers_want"] = 8
	oob.close()
	# The result of a battle on tick 1 lands on turn 2: the home box still wears its last-battle bar then.
	h._hud.update_overlay(2, {})
	h._hud.update_army(units)
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("oob soldiers: standing 8 of want 8 reads '8' under the SOLDIERS title with no levy line",
		_text_of(view, "SoldiersCount") == "8" and _soldiers_titled(view)
		and view.find_child("LevyNote", true, false) == null)

	# A fought unit: the bar and its tooltip are the battle's, whatever the want becomes.
	units = ArmyFx.two_level()
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			unit["warriors"] = 12
			unit["soldiers_want"] = 28
			unit["has_battle"] = true
			unit["strength_last_battle"] = 14
			unit["fallen_last_battle"] = 4
			unit["last_battle_turn"] = 1
	oob.close()
	h._hud.update_army(units)
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	view = oob.view_node()
	var box := view.find_child("Unit_%d" % ArmyFx.HOME, true, false)
	var bar = box.find_child("TroopBar", true, false)
	var tip_before: String = bar.tooltip_text
	var shares_before := [bar.stand, bar.fallen, bar.wounded]
	h._assert_hud("oob soldiers: the bar's tooltip says 14 soldiers last battle (10 standing + 4 fallen), not the want (got '%s')" % tip_before,
		tip_before == "Ashfell Squad: 14 soldiers last battle. Blue still standing, red fallen (10 standing, 4 fallen). The white tick is where it breaks.")
	(view.find_child("SoldiersMore", true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	box = view.find_child("Unit_%d" % ArmyFx.HOME, true, false)
	bar = box.find_child("TroopBar", true, false)
	h._assert_hud("oob soldiers: changing the want left the bar and its tooltip exactly as they were",
		_text_of(view, "SoldiersCount") == "12 of 29" and bar.tooltip_text == tip_before
		and [bar.stand, bar.fallen, bar.wounded] == shares_before)
	var line := box.find_child("TroopStatusLine", true, false) as Label
	h._assert_hud("oob soldiers: the clipped troop line carries its full text as the tooltip ('%s')" % line.text,
		line != null and line.text != "" and line.tooltip_text == line.text)
	# A refill: more soldiers on the row now, and the bar and its tooltip are still the battle's.
	oob.close()
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			unit["warriors"] = 15
	h._hud.update_army(units)
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	view = oob.view_node()
	box = view.find_child("Unit_%d" % ArmyFx.HOME, true, false)
	bar = box.find_child("TroopBar", true, false)
	h._assert_hud("oob soldiers: a refill (12 to 15 on the row) leaves the bar and its tooltip exactly as they were",
		bar.tooltip_text == tip_before and [bar.stand, bar.fallen, bar.wounded] == shares_before)
	await h._save("oob_soldiers_fought")
	oob.close()
	h._hud.update_army([])
	await h._settle()

## The count sits in the SOLDIERS group, whose title says the word so the row does not.
func _soldiers_titled(view: Node) -> bool:
	var group := view.find_child(HudLeaderVocab.SOLDIERS_CARD_NAME, true, false)
	var count := view.find_child("SoldiersCount", true, false)
	if group == null or count == null or not group.is_ancestor_of(count):
		return false
	var next := count.get_parent().get_child(1)
	return not next is Label or (next as Label).text != HudArmyVocab.SOLDIERS_CAPTION

func _city(oob) -> void:
	h._hud.update_army(ArmyFx.city_hundreds())
	h._hud.update_army_learning(ArmyFx.city_learning())
	var tab: OrderOfBattlePanel = await _tab("oob_tab_city")
	h._assert_hud("oob tab: the city reads 46 soldiers, 1 Squad marching, Hundred learned",
		_figure(tab, HudArmyVocab.FIGURE_SOLDIERS) == "46" and _figure(tab, HudArmyVocab.FIGURE_MARCHING) == "1"
		and _figure(tab, HudArmyVocab.FIGURE_LEARNED) == "Hundred")
	var cap_tip := "The biggest unit size your people have learned. A tribe's guard grows to a Hundred; a city's to a Ten-thousand." \
		+ HudArmyVocab.LEARNED_LINK_TOOLTIP
	h._assert_hud("oob tab: the learned figure's hover states each government's cap from the wire (tribe Hundred, city Ten-thousand)",
		tab.find_child(HudArmyVocab.FIGURE_NODE_FORMAT % HudArmyVocab.FIGURE_LEARNED, true, false).tooltip_text == cap_tip)
	# The learned figure is a link: a real press on it opens the knowledge screen.
	var learned_figure: Control = tab.find_child(
		HudArmyVocab.FIGURE_NODE_FORMAT % HudArmyVocab.FIGURE_LEARNED, true, false)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	learned_figure.gui_input.emit(press)
	h._assert_hud("oob tab: pressing the learned figure opens the knowledge screen",
		h._hud.knowledge_panel().is_open())
	h._hud.close_knowledge_panel()
	h._assert_hud("oob tab: a people that knows only the Ten still states its caps (the #985 case)",
		ArmyReport.cap_sentence(ArmyFx.tribe_ten(), ArmyFx.tribe_ten_learning())
		== "A tribe's guard grows to a Hundred; a city's to a Thousand.")
	h._assert_hud("oob tab: a cap outside the ladder leaves its clause out",
		ArmyReport.cap_sentence([], {"ladder": ArmyFx.LADDER, "guard_cap_tribe": 1, "guard_cap_city": 9})
		== "A tribe's guard grows to a Hundred.")
	h._assert_hud("oob tab: one row per top-level army (two), never one per Squad",
		tab.find_children("ArmyRow_*", "Button", true, false).size() == 2)
	var line := tab.find_child(HudArmyVocab.PROBLEM_LINE_NODE_FORMAT % ArmyFx.CITY_GUARD, true, false) as RichTextLabel
	h._assert_hud("oob tab: the City Guard has one amber line naming what it is short of",
		line != null and line.get_parsed_text().contains("City Guard: 1 Squad short of"))
	line.meta_clicked.emit(str(ArmyFx.CITY_GUARD))
	_drop_tab()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("oob view: a problem line opens the view on that army's first problem Squad, on Equipment",
		oob.is_open() and oob.selected_id() == ArmyFx.CITY_SQUAD_FIRST + 2 and oob.current_tab() == HudArmyVocab.TAB_EQUIPMENT)
	h._assert_hud("oob view: the stepper reads the first step without 'of'",
		view.find_child(HudArmyVocab.PROBLEM_TEXT_NAME, true, false) != null)
	oob.select_unit(ArmyFx.CITY_GUARD)
	await h._settle()
	var ghost := view.find_child("GhostSlot", true, false)
	h._assert_hud("oob view: the selected Hundred guard has an enabled '+ New' ghost slot",
		ghost != null and (ghost as ArmyGhost).is_enabled())
	await h._save("oob_view_city")

	# + New: the added unit is selected when the snapshot brings it, and a refused one changes nothing.
	var army: Array = oob.units()
	view.ghost_pressed.emit(ArmyFx.CITY_GUARD)
	oob.update_army(army.duplicate(true))
	h._assert_hud("oob view: + New keeps the parent selected until the new unit arrives", oob.selected_id() == ArmyFx.CITY_GUARD)
	var grown: Array = army.duplicate(true)
	var added: Dictionary = {}
	for unit in grown:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, 0)) == ArmyFx.CITY_GUARD:
			added = (unit as Dictionary).duplicate(true)
	added[HudArmyVocab.UNIT_ID_KEY] = NEW_UNIT_ID
	added[HudArmyVocab.UNIT_NAME_KEY] = "New Unit"
	grown.append(added)
	oob.update_army(grown)
	await h._settle()
	h._assert_hud("oob view: the unit just added is selected, on its Unit tab",
		oob.selected_id() == NEW_UNIT_ID and oob.current_tab() == HudArmyVocab.TAB_UNIT)
	oob.update_army(army)
	oob.select_unit(ArmyFx.CITY_GUARD)
	sent.clear()
	await h._settle()

	# The ⋯ menu, then rename in place.
	(view.find_child("MenuButton", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob view: the ⋯ menu offers Rename and Disband is absent on a top-level army",
		view.find_child("Menu_Rename", true, false) != null and view.find_child("Menu_Disband", true, false) == null)
	await h._save("oob_view_menu")
	(view.find_child("Menu_Rename", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob view: Rename turns the name into a field in place", oob.is_renaming()
		and view.find_child("RenameField", true, false) != null)
	await h._save("oob_view_rename")
	h._hud.close_order_of_battle()
	await h._settle()
	h._assert_hud("oob view: Esc while renaming cancels the rename and leaves the view open",
		oob.is_open() and not oob.is_renaming())
	(view.find_child("MenuButton", true, false) as Button).pressed.emit()
	await h._settle()
	(view.find_child("Menu_Rename", true, false) as Button).pressed.emit()
	await h._settle()
	sent.clear()
	(view.find_child("RenameField", true, false) as LineEdit).text = "Vanguard"
	(view.find_child("RenameField", true, false) as LineEdit).text_changed.emit("Vanguard")
	(view.find_child("RenameSave", true, false) as Button).pressed.emit()
	h._assert_hud("oob view: Save sends unit_rename",
		sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_rename 0 %d Vanguard" % ArmyFx.CITY_GUARD)
	await h._settle()

	# A Squad's stepper, then the chooser in the detail column.
	oob.select_unit(ArmyFx.CITY_SQUAD_FIRST)
	oob.select_tab(HudArmyVocab.TAB_UNIT)
	await h._settle()
	sent.clear()
	(view.find_child("SoldiersMore", true, false) as Button).pressed.emit()
	h._assert_hud("oob view: the Squad's + sends unit_resize one higher",
		sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_resize 0 %d 13" % ArmyFx.CITY_SQUAD_FIRST)
	var chart_size: Vector2 = view.chart().size
	(view.find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob view: March on… opens the send bar over the chart and the chart does not resize",
		view.find_child(HudArmyVocab.SEND_BAR_NAME, true, false) != null and not oob.march().is_empty()
		and is_equal_approx(view.chart().size.x, chart_size.x))
	await h._save("oob_view_march_bar")
	(view.find_child(HudArmyVocab.SEND_LEAVE_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob view: the bar's ✕ puts the mode away", view.find_child(HudArmyVocab.SEND_BAR_NAME, true, false) == null
		and oob.march().is_empty())

	# A tab row opens the view on that army.
	oob.close()
	var again: OrderOfBattlePanel = await _tab("oob_tab_city_again")
	(again.find_child(HudArmyVocab.ARMY_ROW_NODE_FORMAT % ArmyFx.CITY_SECOND, true, false) as Button).pressed.emit()
	_drop_tab()
	await h._settle()
	h._assert_hud("oob view: a row opens the view with that army selected", oob.is_open() and oob.selected_id() == ArmyFx.CITY_SECOND)
	oob.close()

func _nation(oob) -> void:
	h._hud.update_army(ArmyFx.nation_large())
	h._hud.update_army_learning(ArmyFx.nation_learning())
	var tab: OrderOfBattlePanel = await _tab("oob_tab_nation")
	h._assert_hud("oob tab: five armies are five rows, however many Squads there are",
		tab.find_children("ArmyRow_*", "Button", true, false).size() == ArmyFx.NATION_ARMIES)
	_drop_tab()
	oob.open_view()
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var chart: ArmyChart = view.chart()
	h._assert_hud("oob view: the large tree opens folded by the default rule (some folds set)", not oob.folds().is_empty())
	h._assert_hud("oob view: it opens at Fit, never above 100%% (zoom %.2f)" % chart.zoom(), chart.zoom() <= 1.0)
	await h._save("oob_view_nation_default")
	var steps: String = _button_text(view, HudArmyVocab.PROBLEM_TEXT_NAME)
	oob.step_problem(1)
	await h._settle()
	await h._settle()
	var squad: Dictionary = ArmyTree.index(oob.units()).get(oob.selected_id(), {})
	h._assert_hud("oob view: a problem step selects a Squad with a problem and shows Equipment",
		ArmyTree.kind_of(squad) == HudArmyVocab.KIND_SQUAD and ArmyReport.has_problem(squad)
		and oob.current_tab() == HudArmyVocab.TAB_EQUIPMENT)
	h._assert_hud("oob view: the step unfolded its branch, so its box is drawn", chart.has_box(oob.selected_id()))
	h._assert_hud("oob view: the stepper now reads 'N of M' (was '%s')" % steps,
		_button_text(view, HudArmyVocab.PROBLEM_TEXT_NAME).contains(" of "))
	await h._save("oob_view_nation_problem")
	chart.fit()
	await h._settle()
	await h._save("oob_view_nation_fit")
	h._assert_hud("oob view: Fit leaves the whole tree in view at or under 100%", chart.zoom() <= 1.0)
	await _swipes(chart)
	oob.close()

## A swipe on the chart pans or zooms by the Options setting, and Option does the other: all four combinations, pushed as
## real gestures. Assigns the settings MEMBER, since the setter writes the developer's own file.
const SWIPE_DELTA := Vector2(4.0, -4.0)

func _swipes(chart: ArmyChart) -> void:
	var before: bool = ClientSettings.swipe_zooms
	var viewport := chart.get_viewport()
	var at := InputProbe.canvas_to_window(viewport, h.get_window(), chart.get_global_rect().get_center())
	# An earlier chapter leaves the orb's list open, and its full-screen catcher would take the gesture.
	var orb = h._hud.turn_orb
	var list_was_open: bool = orb._popover_open
	if list_was_open:
		orb.toggle_popover()
	await h._settle()
	InputProbe.hover(viewport, at)   # a gesture goes to the hovered control
	h._assert_hud("oob view: the pointer is over the chart", viewport.gui_get_hovered_control() == chart)
	# Swipe zooms?, Option held?, and whether that swipe should zoom.
	for row in [[false, false, false], [false, true, true], [true, false, true], [true, true, false]]:
		chart.fit()
		ClientSettings.swipe_zooms = row[0]
		var zoom := chart.zoom()
		var pan := chart.pan()
		InputProbe.pan_gesture(viewport, at, SWIPE_DELTA, row[1])
		var ok: bool = chart.zoom() > zoom if row[2] else chart.zoom() == zoom and chart.pan() != pan
		h._assert_hud("oob view: a swipe set to %s%s %s" % ["zoom" if row[0] else "pan",
			", with Option," if row[1] else "", "zooms in" if row[2] else "pans"], ok)
	ClientSettings.swipe_zooms = before
	chart.fit()
	if list_was_open:
		orb.open_popover()

const HOME_BAND_NAME := "Rushford"

## A unit at home reads `At <its band>` everywhere its status shows; a unit with no home band keeps `At home`.
func _at_home_names_the_band(oob) -> void:
	var units: Array = ArmyFx.marching()
	var squad: Dictionary = {}
	var idle: Array = ArmyFx.tribe_ten()
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			squad = unit
	var bands := {ArmyFx.BAND_ID: {"name": HOME_BAND_NAME}}
	var at_band := "At %s" % HOME_BAND_NAME
	h._assert_hud("at home: a home Squad's row status reads 'At <its band>' (%s)" % ArmyReport.status_text(units, squad, bands),
		ArmyReport.status_text(units, squad, bands) == at_band)
	h._assert_hud("at home: its status line and tag read the same",
		HudArmyVocab.status_line(squad, HOME_BAND_NAME) == at_band and HudArmyVocab.status_tag(squad, HOME_BAND_NAME) == at_band)
	h._assert_hud("at home: a band the roster does not hold, and the army root (no home band), keep 'At home'",
		ArmyReport.status_text(units, squad, {}) == HudArmyVocab.AT_HOME_TEXT
		and ArmyReport.status_text(idle, idle[0], bands) == HudArmyVocab.AT_HOME_TEXT
		and HudArmyVocab.status_line(squad) == HudArmyVocab.AT_HOME_TEXT)
	var provider: Callable = oob._bands_provider
	oob.set_bands_provider(func() -> Array: return [{"band_id": ArmyFx.BAND_ID, "name": HOME_BAND_NAME,
		"faction": HudConst.PLAYER_FACTION_ID}])
	h._hud.update_army(units)
	oob.refresh_bands()
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	var place := oob.view_node().find_child(HudArmyVocab.STATION_AT_NAME, true, false) as Label
	h._assert_hud("at home: the detail column's place reads 'Garrisoned at <its band>' (%s)" % (place.text if place != null else "none"),
		place != null and place.text == HudLeaderVocab.STATIONED_FORMAT % HOME_BAND_NAME)
	await h._save("oob_view_at_band")
	oob.close()
	oob.set_bands_provider(provider)
	oob.refresh_bands()

func _assert_command_lines() -> void:
	var f := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	h._assert_hud("oob cmd: new", f.call({"verb": "new", "faction": 0, "unit": 2}) == "unit_new 0 2")
	h._assert_hud("oob cmd: resize", f.call({"verb": "resize", "faction": 0, "unit": 9, "warriors": 4}) == "unit_resize 0 9 4")
	h._assert_hud("oob cmd: resize to nobody", f.call({"verb": "resize", "faction": 0, "unit": 9, "warriors": 0}) == "unit_resize 0 9 0")
	h._assert_hud("oob cmd: war party carries no food", f.call({"verb": "war_party", "faction": 0, "band_id": 7,
		"warriors": 3, "target_band": 31, "food": 5}) == "war_party 0 7 3 31")
	h._assert_hud("oob cmd: disband", f.call({"verb": "disband", "faction": 0, "unit": 9}) == "unit_disband 0 9")
	h._assert_hud("oob cmd: rename", f.call({"verb": "rename", "faction": 0, "unit": 9, "name": "Vanguard"})
		== "unit_rename 0 9 Vanguard")
	h._assert_hud("oob cmd: orders follow", f.call({"verb": "orders", "faction": 0, "unit": 9, "follow": true})
		== "unit_orders 0 9 follow")
	h._assert_hud("oob cmd: orders front and pursue", f.call({"verb": "orders", "faction": 0, "unit": 9,
		"front": "wear_down", "pursue": true}) == "unit_orders 0 9 front=wear_down pursue=on")
	h._assert_hud("oob cmd: request a count", f.call({"verb": "request", "faction": 0, "unit": 9, "item": "spear",
		"count": 6}) == "unit_request 0 9 spear 6")
	h._assert_hud("oob cmd: move", f.call({"verb": "move", "faction": 0, "unit": 9, "parent": 4}) == "unit_move 0 9 4")
	h._assert_hud("oob cmd: march carries no food", f.call({"verb": "march", "faction": 0, "unit": 4, "target_band": 12,
		"food": 6}) == "unit_march 0 4 12")
	h._assert_hud("oob cmd: recall", f.call({"verb": "recall", "faction": 0, "unit": 4}) == "unit_recall 0 4")
	h._assert_hud("oob cmd: the retired draft verb builds no line", f.call({"verb": "draft", "faction": 0, "band_id": 7,
		"warriors": 5}) == "")
	h._assert_hud("oob cmd: a militia count rides warrior_settings",
		String(MAIN_SCRIPT.format_warrior_settings({"faction": 0, "band_id": 7, "militia": 3}).get("line", ""))
		== "warrior_settings 0 7 militia=3")

func _stepper_plus(row: Node) -> Button:
	if row == null:
		return null
	var buttons := row.find_children("*", "Button", true, false)
	return buttons[buttons.size() - 1] as Button if not buttons.is_empty() else null

func _picker_ids(picker: OptionButton) -> Array:
	var ids: Array = []
	for index in range(1, picker.item_count):
		ids.append(int(picker.get_item_metadata(index)))
	return ids

func _button_text(root: Node, node_name: String) -> String:
	var button := root.find_child(node_name, true, false) as Button
	return button.text if button != null else ""

func _text_of(root: Node, node_name: String) -> String:
	var label := root.find_child(node_name, true, false) as Label
	return label.text if label != null else ""

func _any_label_contains(root: Node, needle: String) -> bool:
	for node in root.find_children("*", "Label", true, false):
		if (node as Label).text.find(needle) >= 0:
			return true
	return false

## The selected unit's header (#1003): Strength beside soldiers, the Readiness gauge with its word and reasons, and the two
## amber warnings (Hungry, Near breaking) that never move the gauge. A second, well-fed unit shows neither warning.
func _unit_header(oob) -> void:
	var units := ArmyFx.marching()
	for i in range(units.size()):
		var unit: Dictionary = units[i]
		if int(unit["id"]) == 5:
			# The marching squad is out of food (`in_supply` false) and near breaking, half-fit, wounded and tired.
			unit["food_turns"] = 0
			unit["in_supply"] = false
			# The sim says near breaking only of a unit in a battle.
			units[i] = ArmyFx.in_battle(ArmyFx.readied(unit, 0.55, "worn", 3, 0.2, true), 7, 0.3, 0.2, false)
	h._hud.update_army(units)
	h._hud.update_army_learning(ArmyFx.learning())
	oob.open_view(5)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("oob header: Strength sits beside the soldiers (got '%s')" % _text_of(view, HudArmyVocab.STRENGTH_NAME),
		_text_of(view, "SoldiersCount") == "8" and _text_of(view, HudArmyVocab.STRENGTH_NAME) == "· 24 strength")
	var block := view.find_child(HudArmyVocab.READINESS_NAME, true, false)
	h._assert_hud("oob header: Readiness reads Worn with 6 of 10 pips lit and its reasons as chips",
		block != null and _text_of(block, "Word") == "Worn" and (block.find_child("Gauge", true, false)).lit == 6
		and _chip_texts(block, "Chip") == ["3 wounded", "Tired"])
	h._assert_hud("oob header: the amber warnings Hungry and Near breaking sit beside the reasons",
		_chip_texts(block, "Warning") == ["Hungry", "Near breaking"])
	_assert_icon_layout(view)
	await h._save("oob_unit_header_warnings")
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	_assert_switches(view)
	_assert_tabs(view)
	await h._save("oob_unit_orders")
	oob.select_tab(HudArmyVocab.TAB_EQUIPMENT)
	await h._settle()
	var item := view.find_child("Item_" + ArmyFx.SPEARS, true, false)
	h._assert_hud("oob equipment: an item wears its icon before its name",
		item != null and item.get_child_count() == 2 and item.get_child(0) is TextureRect)
	await h._save("oob_unit_equipment")
	oob.select_tab(HudArmyVocab.TAB_UNIT)
	oob.open_view(4)
	await h._settle()
	view = oob.view_node()
	block = view.find_child(HudArmyVocab.READINESS_NAME, true, false)
	h._assert_hud("oob header: a fed, steady unit shows Fresh and no warnings",
		_text_of(block, "Word") == "Fresh" and _chip_texts(block, "Warning").is_empty())
	oob.close()
	h._hud.update_army([])
	await h._settle()

## The name and the three tabs stand above the scroll; the open tab's body alone is inside it.
func _assert_tabs(view: OrderOfBattleView) -> void:
	var scroll := view.find_child("DetailScroll", true, false) as ScrollContainer
	var row := view.find_child("UnitTabs", true, false) as Control
	var title := view.find_child(HudArmyVocab.DETAIL_NAME_NAME, true, false) as Control
	var words: Array = []
	for tab in row.get_children():
		words.append((tab.find_child("Text", true, false) as Label).text)
	h._assert_hud("oob tabs: Unit, Orders, Equipment (got %s)" % [words],
		words.size() == 3 and words[0] == "Unit" and words[1] == "Orders" and String(words[2]).begins_with("Equipment"))
	h._assert_hud("oob tabs: the unit's name and the tabs stand above the scroll, so neither scrolls away",
		title != null and not scroll.is_ancestor_of(title) and not scroll.is_ancestor_of(row)
		and title.get_global_rect().end.y <= row.global_position.y
		and row.get_global_rect().end.y <= scroll.global_position.y + 1.0)
	h._assert_hud("oob tabs: Orders shows the orders and none of the Unit groups",
		view.find_child("StanceRow", true, false) != null
		and view.find_child(HudArmyVocab.SOLDIERS_ROW_NAME, true, false) == null
		and view.find_child(HudArmyVocab.STATION_AT_NAME, true, false) == null)

## The Orders tab's switches never wrap (issue #1040).
func _assert_switches(view: OrderOfBattleView) -> void:
	var column := view.find_child("DetailScroll", true, false) as Control
	var columns := column.get_global_rect()
	var pair_ok := func(first_name: String, second_name: String) -> bool:
		var first := view.find_child(first_name, true, false) as Control
		var second := view.find_child(second_name, true, false) as Control
		if first == null or second == null:
			return false
		var a := first.get_global_rect()
		var b := second.get_global_rect()
		# Inside the column across; the stage room is shorter than the screen, so a half may sit below the scroll's fold.
		return is_equal_approx(a.position.y, b.position.y) and a.size.y > 0.0 \
			and a.position.x >= columns.position.x and b.end.x <= columns.end.x
	h._assert_hud("oob switch: Strike hard and Wear them down share one row, both inside the detail column",
		pair_ok.call("Front_strike_hard", "Front_wear_down"))
	h._assert_hud("oob switch: Pursue and Let them go share one row, both inside the detail column",
		pair_ok.call("Pursue_on", "Pursue_off"))
	# A unit that is away says where it is going, at the head of the tab.
	var order := view.find_child("StatusLine", true, false) as Control
	h._assert_hud("oob orders: its order sits inside the detail column",
		order != null and order.get_global_rect().position.x >= columns.position.x and order.get_global_rect().end.x <= columns.end.x)

## The icon top bar and the status that left the soldiers row (issue #1040).
func _assert_icon_layout(view: OrderOfBattleView) -> void:
	var columns := (view.find_child("DetailScroll", true, false) as Control).get_global_rect()
	h._assert_hud("oob tabs: Unit shows no orders", view.find_child("StanceRow", true, false) == null)
	var march := view.find_child("March", true, false) as Button
	var recall := view.find_child("Recall", true, false) as Button
	var close := view.find_child("Close", true, false) as Button
	h._assert_hud("oob top bar: March and Recall are icon-only, Close shows the ✕ glyph with no icon",
		march.text == "" and march.icon != null and recall.text == "" and recall.icon != null
		and close.text == "✕" and close.tooltip_text == HudArmyVocab.VIEW_CLOSE_TOOLTIP)
	h._assert_hud("oob header: the place says it all for a unit that is away",
		view.find_child(HudArmyVocab.STATUS_NAME, true, false) == null)
	var status := view.find_child(HudArmyVocab.STATION_AT_NAME, true, false) as Label
	var soldiers_row := view.find_child(HudArmyVocab.SOLDIERS_ROW_NAME, true, false)
	h._assert_hud("oob header: the place is not a child of the soldiers row",
		status != null and soldiers_row != null and not soldiers_row.is_ancestor_of(status))
	h._assert_hud("oob header: the place ('%s') sits inside the detail column" % (status.text if status != null else ""),
		status != null and status.get_global_rect().position.x >= columns.position.x
		and status.get_global_rect().end.x <= columns.end.x)
	var symbol := view.find_child(HudArmyVocab.FIGURE_SYMBOL_NAME, true, false) as Control
	h._assert_hud("oob top bar: the learned figure's unit symbol is decoration (ignores the mouse)",
		symbol != null and symbol.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	var chart_symbols := view.find_children("*", "ArmySymbol", true, false)
	var unplated := symbol is ArmySymbol and not bool((symbol as ArmySymbol).spec().get(UnitSymbolRenderer.SPEC_PLATED, true))
	for node in chart_symbols:
		unplated = unplated and not bool((node as ArmySymbol).spec().get(UnitSymbolRenderer.SPEC_PLATED, true))
	h._assert_hud("oob symbols: the top bar's and every chart box's size mark is bare (%d symbols)" % chart_symbols.size(),
		unplated and chart_symbols.size() > 1)
	var map_spec := UnitSymbolRenderer.sighted_spec({"unit": 1, "x": 1, "y": 1, "level": 1, "side": "other"}, 0, 1)
	h._assert_hud("map symbols keep the plated size mark (the pill is for legibility over terrain)",
		bool(map_spec.get(UnitSymbolRenderer.SPEC_PLATED, true)) and not map_spec.is_empty())

## The text of every chip of one kind (`Chip` = a reason, `Warning` = an amber warning) under a Readiness block.
func _chip_texts(root: Node, kind: String) -> Array:
	var out: Array = []
	for chip in root.find_children(kind + "_*", "PanelContainer", true, false):
		out.append(((chip as Node).find_child("Text", true, false) as Label).text)
	return out

## Whether a control sits in a scroller that lies inside the card: the part of it past the card is clipped away.
func _clipped_by_card(control: Control, card: Rect2) -> bool:
	var node := control.get_parent()
	while node != null:
		if node is ScrollContainer:
			return card.grow(0.5).encloses((node as ScrollContainer).get_global_rect())
		node = node.get_parent()
	return false

## **THE ORDER OF BATTLE IS A STAGE WORK SCREEN**: a held entry with a strip tab, taking no click outside its card, toggled
## by B, and Esc is its inner steps first and then the stage's Back.
func _on_the_stage(oob) -> void:
	var stage: StageController = h._hud.stage()
	h._hud.update_army(ArmyFx.two_level())
	oob.close()
	oob.open_view(ArmyFx.HOME)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("stage: the order of battle is a held stage entry and the showing one",
		stage.is_open(HudStageVocab.ID_ARMY) and stage.is_showing(HudStageVocab.ID_ARMY))
	var tab := stage.strip().find_child("StageTab_%s" % HudStageVocab.ID_ARMY, true, false)
	h._assert_hud("stage: the strip carries its tab", tab != null)
	var card := view.card().get_global_rect()
	var room: Rect2 = stage.region().get_global_rect()
	h._assert_hud("stage: its card lies inside the stage region", room.grow(0.5).encloses(card))
	var catchers: Array = []
	for node in view.find_children("*", "Control", true, false):
		var control := node as Control
		if control.mouse_filter == Control.MOUSE_FILTER_STOP and control.is_visible_in_tree() \
				and not card.grow(0.5).encloses(control.get_global_rect()) and not _clipped_by_card(control, card):
			catchers.append(control.name)
	h._assert_hud("stage: no input-catching control lies outside the card, so the map, docks and orb stay live (%s)"
		% [catchers], catchers.is_empty() and view.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and view.find_child("Scrim", true, false) == null)
	var outside := room.position + Vector2(HudArmyVocab.VIEW_STAGE_MARGIN * 0.5, HudArmyVocab.VIEW_STAGE_MARGIN * 0.5)
	var covered := false
	for node in view.find_children("*", "Control", true, false):
		var control := node as Control
		if control.mouse_filter == Control.MOUSE_FILTER_STOP and control.get_global_rect().has_point(outside):
			covered = true
	h._assert_hud("stage: a point in the room's margin beside the card is covered by no control of it", not covered)
	await h._save("oob_on_stage")
	# B: open -> close; held but not showing -> brought forward.
	oob.toggle()
	await h._settle()
	h._assert_hud("stage: B on a showing view closes it", not oob.is_open() and not stage.is_open(HudStageVocab.ID_ARMY))
	oob.toggle()
	await h._settle()
	h._assert_hud("stage: B on a closed view opens it", oob.is_open() and stage.is_showing(HudStageVocab.ID_ARMY))
	var probe := Control.new()
	stage.show_work("probe", probe, "Probe", func() -> void: pass)
	await h._settle()
	var behind: bool = not stage.is_showing(HudStageVocab.ID_ARMY) and oob.is_open()
	oob.toggle()
	h._assert_hud("stage: B on a held view that is not showing brings it forward",
		behind and stage.is_showing(HudStageVocab.ID_ARMY))
	stage.close("probe")
	probe.queue_free()
	# Esc: an inner step first, then the stage's Back.
	oob.open_view(ArmyFx.HOME)
	oob._start_rename()
	await h._settle()
	h._assert_hud("stage: a rename in progress is Esc's first step",
		oob.has_escape_step() and MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, true,
			oob.has_escape_step()) == MAIN_SCRIPT.ESC_ORDER_OF_BATTLE)
	oob.escape()
	await h._settle()
	h._assert_hud("stage: with the step done Esc is the stage's Back, and Back closes the view",
		not oob.has_escape_step() and MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, true,
			oob.has_escape_step()) == MAIN_SCRIPT.ESC_STAGE_BACK and stage.back() and not oob.is_open())
	oob.open_view(ArmyFx.HOME)
	await h._settle()

## The view's width cap (`HudArmyVocab.VIEW_MAX_WIDTH`): at a viewport wider than it the card is exactly the cap and
## centred; at a narrower one it fills as before. The viewport is imitated by sizing the full-rect view.
func _width_cap(oob) -> void:
	oob.open_view()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var cap := HudArmyVocab.VIEW_MAX_WIDTH
	var margin := float(HudArmyVocab.VIEW_STAGE_MARGIN)
	var narrow := cap - 4.0 * margin
	var height := view.size.y
	var origin := view.global_position
	view.size = Vector2(narrow, height)
	await h._settle()
	h._assert_hud("view width: at a viewport under the cap (%d) the card fills as before" % int(narrow),
		is_equal_approx(view.card().size.x, narrow - 2.0 * margin) and is_equal_approx(view.card().global_position.x, origin.x + margin))
	var wide := cap * 1.6
	view.size = Vector2(wide, height)
	await h._settle()
	h._assert_hud("view width: wider than the cap the card is exactly the cap (%d)" % int(view.card().size.x),
		is_equal_approx(view.card().size.x, cap))
	h._assert_hud("view width: and centred, the map showing either side",
		is_equal_approx(view.card().global_position.x, origin.x + (wide - cap) * 0.5))
	var top := view.top_bar()
	var detail := view.detail()
	h._assert_hud("view width: the top bar, chart and detail column sit inside the card",
		top.get_global_rect().end.x <= view.card().get_global_rect().end.x + 1.0
		and detail.get_global_rect().end.x <= view.card().get_global_rect().end.x + 1.0
		and view.chart().get_global_rect().position.x >= view.card().get_global_rect().position.x - 1.0)
	await h._save("oob_wide_viewport")
	h._hud.stage().refit_room()
	await h._settle()
	oob.close()
