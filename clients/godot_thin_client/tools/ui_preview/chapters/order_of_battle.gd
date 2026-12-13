extends RefCounted

## The order of battle: ONE tree -- the people's box on top, the tribe's guard under it, its units and Squads below --
## with March on… / Recall… on the root only, the Detail / Overview toggle and the unit management under Orders.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves. This chapter
## opens the panel the way the `B` hotkey does and drives the controller's own view state.

const EXPECTED_CHECKPOINTS := 64

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

func run(harness) -> void:
	h = harness
	var oob = h._hud.order_of_battle()
	h._hud.update_army(ArmyFx.two_level())
	h._hud.update_army_learning(ArmyFx.learning())
	oob.open()
	await h._settle()
	var panel: OrderOfBattlePanel = oob.panel()
	h._assert_hud("oob: the panel opens", oob.is_open())
	h._assert_hud("oob: it opens on the people's box, selected", oob.focus_id() == ArmyFx.ROOT and oob.selected_id() == ArmyFx.ROOT)
	h._assert_hud("oob: the root's box and the guard's box are drawn",
		panel.find_child("Unit_%d" % ArmyFx.ROOT, true, false) != null
		and panel.find_child("Unit_%d" % ArmyFx.BAND_UNIT, true, false) != null)
	h._assert_hud("oob: the root's pane offers March on… and Recall…",
		panel.find_child("March", true, false) != null and panel.find_child("Recall", true, false) != null)
	h._assert_hud("oob: the root's pane states what the people learned of size",
		_text_of(panel, "LearnedLine") == "Learned: Platoon · 2 battles to Company")
	h._assert_hud("oob: no draft, no militia, no home-guard row anywhere",
		panel.find_child("DraftButton", true, false) == null and panel.find_child("MilitiaRow", true, false) == null)
	h._assert_hud("oob: the toggle carries Overview and Detail",
		panel.find_child("View_overview", true, false) != null and panel.find_child("View_detail", true, false) != null)
	h._assert_hud("oob: the guard's box says it is a guard", _text_of(panel, "UnitSub").find("Guard") >= 0
		or _any_label_contains(panel, "Guard ·"))
	await h._save("oob_root")

	# The guard: its size note, New <size below>, no March.
	oob.select_unit(ArmyFx.BAND_UNIT)
	await h._settle()
	h._assert_hud("oob: the guard names the size below on its create button",
		_button_text(panel, "NewUnitButton") == "New Squad")
	h._assert_hud("oob: the guard states its size and the next one",
		_text_of(panel, "SizeNote").begins_with("It is one Platoon. Learn Company"))
	h._assert_hud("oob: a unit carries no per-unit March form", panel.find_child("MarchPicker", true, false) == null)
	await h._save("oob_guard")

	# A Squad: a stepper for its want.
	oob.select_unit(4)
	await h._settle()
	h._assert_hud("oob: a Squad has a soldiers stepper and no create button",
		panel.find_child("SoldiersRow", true, false) != null and panel.find_child("NewUnitButton", true, false) == null)
	var sent: Array = []
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var plus := _stepper_plus(panel.find_child("SoldiersRow", true, false))
	h._assert_hud("oob: the stepper has a + button", plus != null)
	if plus != null:
		plus.pressed.emit()
	h._assert_hud("oob: + sends a resize one above the Squad's want",
		sent.size() == 1 and sent[0].get("verb") == "resize" and int(sent[0].get("warriors", -1)) == 7)
	await h._save("oob_squad")

	# Deep tree, detail and overview.
	h._hud.update_army(ArmyFx.deep())
	oob.focus_unit(ArmyFx.REGIMENT)
	await h._settle()
	h._assert_hud("oob: focusing a regiment shows its breadcrumb",
		panel.find_child("Crumb_%d" % ArmyFx.ROOT, true, false) != null
		and panel.find_child("Crumb_%d" % ArmyFx.BAND_UNIT, true, false) != null)
	await h._save("oob_deep_regiment")
	oob.select_unit(ArmyFx.PLATOON_A)
	await h._settle()
	h._assert_hud("oob: a unit offers New <size below>, rename, move and disband",
		_button_text(panel, "NewUnitButton") == "New Squad" and panel.find_child("RenameRow", true, false) != null
		and panel.find_child("MovePicker", true, false) != null and panel.find_child("DisbandButton", true, false) != null)
	var picker := panel.find_child("MovePicker", true, false) as OptionButton
	h._assert_hud("oob: the move picker lists legal parents only", picker != null
		and not _picker_ids(picker).has(ArmyFx.PLATOON_A) and not _picker_ids(picker).has(ArmyFx.COMPANY_A))
	await h._save("oob_unit")
	oob.select_tab(HudArmyVocab.TAB_EQUIPMENT)
	await h._settle()
	h._assert_hud("oob: a unit above Squad shows read-only totals", panel.find_child("EquipmentGrid", true, false) != null
		and panel.find_child("Request_spear", true, false) == null)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	oob.set_view(HudArmyVocab.VIEW_OVERVIEW)
	await h._settle()
	h._assert_hud("oob: Overview draws a small box per unit",
		panel.find_child("OverviewBox_%d" % ArmyFx.ROOT, true, false) != null
		and panel.find_child("OverviewBox_%d" % ArmyFx.PLATOON_A, true, false) != null
		and panel.find_child("OverviewBox_%d" % ArmyFx.SQUAD_FIRST, true, false) != null)
	var chart := panel.find_child("OrderOfBattleOverview", true, false) as Control
	var inside := chart != null and chart.custom_minimum_size.x <= HudArmyVocab.OVERVIEW_FIT_WIDTH + 0.5
	if chart != null:
		for box in chart.get_children():
			if box is Button:
				inside = inside and box.position.x >= -0.5 and box.position.x + box.size.x <= chart.custom_minimum_size.x + 0.5
	h._assert_hud("oob: the whole Overview tree fits the zone's width, no box cut at either edge", inside)
	await h._save("oob_overview")
	# A broad, shallow tree scales down to the zone instead of outlining; children stay centred under their parent.
	h._hud.update_army(ArmyFx.wide())
	await h._settle()
	var wide_chart := panel.find_child("OrderOfBattleOverview", true, false) as Control
	var guard_box := wide_chart.find_child("OverviewBox_%d" % ArmyFx.BAND_UNIT, true, false) as Control
	var kid_xs: Array = []
	for box in wide_chart.get_children():
		if box is Button and box != guard_box and box.position.y > guard_box.position.y:
			kid_xs.append(box.position.x + box.size.x * 0.5)
	kid_xs.sort()
	h._assert_hud("oob: a broad tree SCALES (boxes narrower than full size, still inside the width)",
		guard_box != null and wide_chart.custom_minimum_size.x <= HudArmyVocab.OVERVIEW_FIT_WIDTH + 0.5
		and guard_box.size.x < HudArmyVocab.OVERVIEW_BOX_WIDTH and kid_xs.size() == 6)
	h._assert_hud("oob: the guard's box is centred over its six Squads",
		kid_xs.size() == 6 and absf((kid_xs[0] + kid_xs[5]) * 0.5 - (guard_box.position.x + guard_box.size.x * 0.5)) < 1.0)
	await h._save("oob_overview_scaled")
	h._hud.update_army(ArmyFx.deep())
	await h._settle()
	(panel.find_child("OverviewBox_%d" % ArmyFx.COMPANY_A, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob: pressing an Overview box opens it in Detail",
		oob.view() == HudArmyVocab.VIEW_DETAIL and oob.selected_id() == ArmyFx.COMPANY_A)

	# March on… and Recall…: the chooser.
	h._hud.update_army(ArmyFx.marching())
	oob.set_targets_provider(func() -> Array: return ArmyFx.march_targets())
	oob.focus_unit(ArmyFx.ROOT)
	await h._settle()
	(panel.find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob: March on… opens 'Who marches?'", panel.find_child("Chooser", true, false) != null)
	h._assert_hud("oob: the target is picked on the map, not from a list",
		panel.find_child("MarchPicker", true, false) == null and panel.find_child("ChooserGo", true, false) == null
		and panel.find_child("ChooserPick", true, false) != null)
	await h._save("oob_chooser_march")
	(panel.find_child("ChooserPick", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob: the pick button arms the map pick (the banner's command is march)",
		h._hud._targeting.is_verb_pick_armed(HudArmyVocab.PICK_MISSION_MARCH)
		and String(h._hud._targeting._current_targeting_info().get("command", "")) == "march")
	await h._save("oob_chooser_pick_armed")
	sent.clear()
	h._hud.notify_targeting_click({"x": ArmyFx.EMPTY_TILE.x, "y": ArmyFx.EMPTY_TILE.y})
	h._assert_hud("oob: a click on nothing sends nothing and leaves the pick armed",
		sent.is_empty() and h._hud._targeting.is_verb_pick_armed(HudArmyVocab.PICK_MISSION_MARCH))
	h._hud.notify_targeting_click({"x": ArmyFx.CINDERFORD_TILE.x, "y": ArmyFx.CINDERFORD_TILE.y})
	await h._settle()
	h._assert_hud("oob: the click on a known band takes the pick down",
		not h._hud._targeting.is_verb_pick_armed(HudArmyVocab.PICK_MISSION_MARCH))
	var marches := sent.filter(func(p: Dictionary) -> bool: return p.get("verb") == "march")
	h._assert_hud("oob: Go marches every ticked Squad at home (2), once each on the target (%d)" % marches.size(),
		marches.size() == 2 and marches.all(func(p: Dictionary) -> bool: return int(p.get("target_band", 0)) == 31))
	await h._settle()
	(panel.find_child("Recall", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("oob: Recall… opens 'Who comes home?' and lists the away Squads",
		panel.find_child("Chooser", true, false) != null)
	await h._save("oob_chooser_recall")
	sent.clear()
	(panel.find_child("ChooserGo", true, false) as Button).pressed.emit()
	var recalls := sent.filter(func(p: Dictionary) -> bool: return p.get("verb") == "recall")
	h._assert_hud("oob: Go recalls the three away Squads (%d of %d sent)" % [recalls.size(), sent.size()], recalls.size() == 3)

	# An away Squad.
	oob.select_unit(5)
	await h._settle()
	h._assert_hud("oob: a marching Squad says where, its food and supply, with no Recall of its own",
		_text_of(panel, "StatusLine") == "Marching on Cinderford" and _text_of(panel, "FoodTurns") == "6 turns of food"
		and panel.find_child("RecallButton", true, false) == null)
	await h._save("oob_away_marching")
	var unknown := ArmyFx.away(ArmyFx.marching()[3], "mustering", 31, "Cinderford", 3)
	h._assert_hud("oob: an unknown status reads as its raw word", HudArmyVocab.status_line(unknown) == "mustering"
		and HudArmyVocab.is_away(unknown))

	# The leader tab and the portraits.
	oob.select_unit(4)
	var portrait := panel.find_child("Portrait", true, false) as InitialsDisc
	h._assert_hud("oob: a box carries a portrait chip", portrait != null)
	oob.select_tab(HudArmyVocab.TAB_LEADER)
	await h._settle()
	h._assert_hud("oob: the Leader tab shows the leader", panel.find_child("LeaderBlock", true, false) != null)
	await h._save("oob_leader")
	oob.select_tab(HudArmyVocab.TAB_ORDERS)

	# The faction page's army zone at a SIDE dock (a tab in the narrow shell) and back at the bottom (a zone abreast).
	var dock: BandCityPanel = h._hud._bandpanel._panel
	var home_edge: int = dock.get_dock()
	dock.set_dock(SIDE_LEFT)
	await h._settle()
	await h._settle()
	oob.open()
	await h._settle()
	h._assert_hud("oob zone: at a side dock the army is a tab of the narrow shell, and it is showing",
		not dock.is_wide_shell() and dock.shows_zone(BandCityPanel.ZONE_ARMY))
	var army_scroll := dock.find_child(HudWorkVocab.ARMY_ZONE_SCROLL_NAME, true, false) as ScrollContainer
	h._assert_hud("oob zone: the Detail view in the narrow zone wraps to its width, so the sanctioned scroll is vertical only",
		army_scroll != null and army_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED
		and army_scroll.get_child(0).get_combined_minimum_size().x <= army_scroll.size.x + 1.0)
	await h._save("oob_zone_side_dock")
	oob.set_view(HudArmyVocab.VIEW_OVERVIEW)
	await h._settle()
	await h._save("oob_zone_side_dock_overview")
	oob.set_view(HudArmyVocab.VIEW_DETAIL)
	await h._settle()
	oob.toggle()
	await h._settle()
	h._assert_hud("oob zone: B again puts it away (the narrow shell returns to Work)",
		not dock.shows_zone(BandCityPanel.ZONE_ARMY))
	dock.set_dock(SIDE_BOTTOM)
	await h._settle()
	await h._settle()
	oob.open()
	await h._settle()
	h._assert_hud("oob zone: the shell threshold sums four zones (%.0f)" % dock.wide_shell_min_width(),
		is_equal_approx(dock.wide_shell_min_width(), 1569.0))
	await h._save("oob_zone_bottom_dock")
	dock.set_dock(home_edge)
	await h._settle()
	_assert_command_lines()
	oob.close()
	h._hud.update_army([])
	await h._settle()

func _assert_command_lines() -> void:
	var f := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	h._assert_hud("oob cmd: new", f.call({"verb": "new", "faction": 0, "unit": 2}) == "unit_new 0 2")
	h._assert_hud("oob cmd: resize", f.call({"verb": "resize", "faction": 0, "unit": 9, "warriors": 4}) == "unit_resize 0 9 4")
	h._assert_hud("oob cmd: resize to nobody", f.call({"verb": "resize", "faction": 0, "unit": 9, "warriors": 0}) == "unit_resize 0 9 0")
	h._assert_hud("oob cmd: war party", f.call({"verb": "war_party", "faction": 0, "band_id": 7, "warriors": 3,
		"target_band": 31, "food": 5}) == "war_party 0 7 3 31 food=5")
	h._assert_hud("oob cmd: war party without food", f.call({"verb": "war_party", "faction": 0, "band_id": 7,
		"warriors": 3, "target_band": 31}) == "war_party 0 7 3 31")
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
	h._assert_hud("oob cmd: march with food", f.call({"verb": "march", "faction": 0, "unit": 4, "target_band": 12,
		"food": 6}) == "unit_march 0 4 12 food=6")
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
