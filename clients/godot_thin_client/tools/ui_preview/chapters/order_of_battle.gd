extends RefCounted

## The order of battle panel: the army chart, the right-hand tabs and the draft form.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## The Warrior card's link (its opener) is a `band_panel_preview` concern; this chapter opens the panel
## the way the `B` hotkey does and drives the controller's own view state.

const EXPECTED_CHECKPOINTS := 74

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

func run(harness) -> void:
	h = harness
	var oob = h._hud.order_of_battle()
	h._hud.update_army(ArmyFx.two_level())
	oob.open()
	await h._settle()
	h._assert_hud("oob: the panel opens", oob.is_open())
	h._assert_hud("oob: it opens on the root, selected", oob.focus_id() == ArmyFx.ROOT and oob.selected_id() == ArmyFx.ROOT)
	h._assert_hud("oob: the root's box is drawn", oob.panel().find_child("Unit_%d" % ArmyFx.ROOT, true, false) != null)
	h._assert_hud("oob: its child's box is drawn", oob.panel().find_child("Unit_%d" % ArmyFx.BAND_UNIT, true, false) != null)
	await h._save("oob_two_level")

	h._hud.update_army(ArmyFx.deep())
	await h._settle()
	await h._save("oob_deep_root")
	oob.focus_unit(ArmyFx.REGIMENT)
	await h._settle()
	var panel: OrderOfBattlePanel = oob.panel()
	h._assert_hud("oob: focusing a regiment shows its breadcrumb (army, division)",
		panel.find_child("Crumb_%d" % ArmyFx.ROOT, true, false) != null
		and panel.find_child("Crumb_%d" % ArmyFx.BAND_UNIT, true, false) != null)
	h._assert_hud("oob: both companies are boxes", panel.find_child("Unit_%d" % ArmyFx.COMPANY_A, true, false) != null
		and panel.find_child("Unit_%d" % ArmyFx.COMPANY_B, true, false) != null)
	await h._save("oob_deep_regiment")

	oob.focus_unit(ArmyFx.COMPANY_A)
	await h._settle()
	var more := _label_with(panel, "+%d more" % (ArmyFx.SQUADS - HudArmyVocab.KID_CHILD_ROWS))
	h._assert_hud("oob: a platoon with six squads lists four and says +2 more", more != null
		and panel.find_child("Sub_%d" % (ArmyFx.SQUAD_FIRST + HudArmyVocab.KID_CHILD_ROWS - 1), true, false) != null
		and panel.find_child("Sub_%d" % (ArmyFx.SQUAD_FIRST + HudArmyVocab.KID_CHILD_ROWS), true, false) == null)
	await h._save("oob_deep_company_more")

	# Orders tab on a unit that follows its parent.
	oob.select_unit(ArmyFx.PLATOON_A)
	await h._settle()
	h._assert_hud("oob: a following unit says whose orders it follows",
		_text_of(panel, "OrdersSource") == HudArmyVocab.ORDERS_FOLLOWS_FORMAT % "Ashfell Division")
	h._assert_hud("oob: header names the selected unit", _text_of(panel, "HeaderName") == "1st Platoon")
	await h._save("oob_orders_following")

	oob.select_unit(ArmyFx.COMPANY_B)
	await h._settle()
	h._assert_hud("oob: a unit with its own orders says so", _text_of(panel, "OrdersSource") == HudArmyVocab.ORDERS_OWN_LINE)
	h._assert_hud("oob: it offers to follow its parent", panel.find_child("FollowParent", true, false) != null)
	h._assert_hud("oob: a drafted unit offers draft, resize, rename, move and disband",
		panel.find_child("DraftButton", true, false) != null and panel.find_child("ResizeRow", true, false) != null
		and panel.find_child("RenameRow", true, false) != null and panel.find_child("MovePicker", true, false) != null
		and panel.find_child("DisbandButton", true, false) != null)
	var picker := panel.find_child("MovePicker", true, false) as OptionButton
	h._assert_hud("oob: the move picker lists legal parents only (not itself, not its parent)",
		picker != null and _picker_ids(picker).has(ArmyFx.BAND_UNIT) and _picker_ids(picker).has(ArmyFx.COMPANY_A)
		and not _picker_ids(picker).has(ArmyFx.COMPANY_B) and not _picker_ids(picker).has(ArmyFx.REGIMENT))
	await h._save("oob_orders_own_drafted")

	# The root: no follow, no management.
	oob.select_unit(ArmyFx.ROOT)
	await h._settle()
	h._assert_hud("oob: the root has no follow button and no unit management",
		panel.find_child("FollowParent", true, false) == null and panel.find_child("DraftButton", true, false) == null)

	# Equipment: editable on a drafted unit, read-only on a band.
	oob.select_unit(ArmyFx.REGIMENT)
	oob.select_tab(HudArmyVocab.TAB_EQUIPMENT)
	await h._settle()
	h._assert_hud("oob: a drafted unit's request is editable", panel.find_child("Request_spear", true, false) is SpinBox)
	h._assert_hud("oob: an overridden request offers a reset, a default one does not",
		panel.find_child("ResetRequest_spear", true, false) != null and panel.find_child("ResetRequest_club", true, false) == null)
	await h._save("oob_equipment_drafted")
	oob.select_unit(ArmyFx.BAND_UNIT)
	await h._settle()
	h._assert_hud("oob: a band unit's rows are read-only totals", panel.find_child("EquipmentGrid", true, false) != null
		and panel.find_child("Request_spear", true, false) == null)
	await h._save("oob_equipment_band")

	# Leader tab, opened by a portrait press.
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	var portrait := panel.find_child("Portrait", true, false) as InitialsDisc
	h._assert_hud("oob: a box carries a portrait chip", portrait != null)
	portrait.pressed.emit()
	await h._settle()
	h._assert_hud("oob: pressing a portrait opens the Leader tab", oob.current_tab() == HudArmyVocab.TAB_LEADER
		and panel.find_child("LeaderBlock", true, false) != null)
	await h._save("oob_leader")

	# The draft form on the home guard.
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	oob.select_unit(ArmyFx.HOME)
	await h._settle()
	h._assert_hud("oob: the home guard offers Draft a unit but not disband or rename",
		panel.find_child("DraftButton", true, false) != null and panel.find_child("DisbandButton", true, false) == null
		and panel.find_child("RenameRow", true, false) == null)
	panel.draft_toggled.emit(true)
	await h._settle()
	var spin := panel.find_child("DraftWarriors", true, false) as SpinBox
	h._assert_hud("oob: the draft form caps warriors at the home guard's headcount",
		spin != null and int(spin.max_value) == 40)
	await h._save("oob_draft_form")
	panel.draft_toggled.emit(false)
	await h._settle()

	await _march_frames(oob)
	_assert_command_lines()
	oob.close()
	h._hud.update_army([])
	await h._settle()

## Portraits, the March form on a Drafted unit at home, and an away unit's panel.
func _march_frames(oob) -> void:
	oob.set_targets_provider(func() -> Array: return ArmyFx.march_targets())
	h._hud.update_army(ArmyFx.marching())
	oob.focus_unit(ArmyFx.BAND_UNIT)
	oob.select_unit(4)
	await h._settle()
	var panel: OrderOfBattlePanel = oob.panel()
	for node in panel.find_children("Portrait", "InitialsDisc", true, false):
		h._assert_hud("oob: a chip portrait is a painted face", (node as InitialsDisc).has_portrait())
	var header := panel.find_child("HeaderPortrait", true, false) as InitialsDisc
	h._assert_hud("oob: the header portrait is a painted face", header != null and header.has_portrait())
	h._assert_hud("oob: the portrait pick is stable and in range",
		InitialsDisc.portrait_index("Odo Fenn") == InitialsDisc.portrait_index("Odo Fenn")
		and InitialsDisc.portrait_index("Odo Fenn") >= 0 and InitialsDisc.portrait_index("Odo Fenn") < HudArmyVocab.PORTRAIT_COUNT)
	h._assert_hud("oob: the portrait hash is FNV-1a (pinned value)", InitialsDisc.portrait_index("a") == 0xE40C292C % HudArmyVocab.PORTRAIT_COUNT)
	h._assert_hud("oob: an empty leader name falls back to the initials disc", InitialsDisc.make("", 28.0).has_portrait() == false)
	h._assert_hud("oob: a drafted unit at home offers the March form",
		panel.find_child("MarchPicker", true, false) != null and panel.find_child("MarchFood", true, false) != null)
	var go := panel.find_child("MarchButton", true, false) as Button
	h._assert_hud("oob: March stays disabled until a target is picked", go != null and go.disabled)
	h._assert_hud("oob: a marching/arrived/returning box carries a status tag",
		panel.find_child("StatusTag", true, false) != null)
	await h._save("oob_march_form")
	var picker := panel.find_child("MarchPicker", true, false) as OptionButton
	picker.select(1)
	picker.item_selected.emit(1)
	h._assert_hud("oob: picking a target enables March", not go.disabled)
	var sent: Array = []
	panel.command_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	go.pressed.emit()
	h._assert_hud("oob: March with the food blank sends no food override",
		sent.size() == 1 and sent[0].get("verb") == "march" and int(sent[0].get("target_band", 0)) == 31
		and not sent[0].has("food") and int(sent[0].get("unit", 0)) == 4)
	(panel.find_child("MarchFood", true, false) as LineEdit).text = "9"
	go.pressed.emit()
	h._assert_hud("oob: March with food=9 carries it", sent.size() == 2 and int(sent[1].get("food", 0)) == 9)

	oob.select_unit(5)
	await h._settle()
	h._assert_hud("oob: a marching unit says where, its food and supply, and offers Recall",
		_text_of(panel, "StatusLine") == "Marching on Cinderford" and _text_of(panel, "FoodTurns") == "6 turns of food"
		and _text_of(panel, "SupplyMark") == "In supply" and panel.find_child("RecallButton", true, false) != null)
	h._assert_hud("oob: an away unit hides management and says why",
		_text_of(panel, "AwayReason") == HudArmyVocab.AWAY_REASON and panel.find_child("ResizeRow", true, false) == null
		and panel.find_child("DisbandButton", true, false) == null and panel.find_child("MovePicker", true, false) == null
		and panel.find_child("MarchPicker", true, false) == null)
	await h._save("oob_away_marching")
	oob.select_unit(6)
	await h._settle()
	h._assert_hud("oob: an arrived unit with no food is out of supply, its target named by id",
		_text_of(panel, "StatusLine") == "Arrived at Band 44" and _text_of(panel, "SupplyMark") == "Out of supply")
	await h._save("oob_away_arrived")
	oob.select_unit(7)
	await h._settle()
	h._assert_hud("oob: a returning unit has no Recall",
		_text_of(panel, "StatusLine") == "Returning home" and panel.find_child("RecallButton", true, false) == null)
	oob.select_tab(HudArmyVocab.TAB_EQUIPMENT)
	await h._settle()
	h._assert_hud("oob: an away unit's equipment is not editable", panel.find_child("Request_spear", true, false) == null)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	oob.select_unit(ArmyFx.HOME)
	await h._settle()
	h._assert_hud("oob: a home-guard unit gets no March form", panel.find_child("MarchPicker", true, false) == null)
	oob.select_unit(ArmyFx.BAND_UNIT)
	await h._settle()
	h._assert_hud("oob: a band unit gets no March form", panel.find_child("MarchPicker", true, false) == null)
	oob.select_unit(7)
	oob.select_tab(HudArmyVocab.TAB_LEADER)
	await h._settle()
	await h._save("oob_leader_portrait")
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	var unknown := ArmyFx.away(ArmyFx.marching()[3], "awaiting_victory", 31, "Cinderford", 3)
	h._assert_hud("oob: an unknown status reads as its raw word", HudArmyVocab.status_line(unknown) == "awaiting_victory"
		and HudArmyVocab.status_tag(unknown) == "awaiting_victory" and HudArmyVocab.is_away(unknown))

func _assert_command_lines() -> void:
	var f := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	h._assert_hud("oob cmd: draft with a name", f.call({"verb": "draft", "faction": 0, "band_id": 7, "warriors": 5,
		"name": "Reed Guard"}) == "unit_draft 0 7 5 name=Reed Guard")
	h._assert_hud("oob cmd: draft without a name", f.call({"verb": "draft", "faction": 0, "band_id": 7, "warriors": 5})
		== "unit_draft 0 7 5")
	h._assert_hud("oob cmd: resize", f.call({"verb": "resize", "faction": 0, "unit": 9, "warriors": 4}) == "unit_resize 0 9 4")
	h._assert_hud("oob cmd: disband", f.call({"verb": "disband", "faction": 0, "unit": 9}) == "unit_disband 0 9")
	h._assert_hud("oob cmd: rename", f.call({"verb": "rename", "faction": 0, "unit": 9, "name": "Vanguard"})
		== "unit_rename 0 9 Vanguard")
	h._assert_hud("oob cmd: orders follow", f.call({"verb": "orders", "faction": 0, "unit": 9, "follow": true})
		== "unit_orders 0 9 follow")
	h._assert_hud("oob cmd: orders defence", f.call({"verb": "orders", "faction": 0, "unit": 9, "defence": 0.5})
		== "unit_orders 0 9 defence=0.5")
	h._assert_hud("oob cmd: orders front and pursue", f.call({"verb": "orders", "faction": 0, "unit": 9,
		"front": "wear_down", "pursue": true}) == "unit_orders 0 9 front=wear_down pursue=on")
	h._assert_hud("oob cmd: request a count", f.call({"verb": "request", "faction": 0, "unit": 9, "item": "spear",
		"count": 6}) == "unit_request 0 9 spear 6")
	h._assert_hud("oob cmd: request reset", f.call({"verb": "request", "faction": 0, "unit": 9, "item": "spear"})
		== "unit_request 0 9 spear default")
	h._assert_hud("oob cmd: move", f.call({"verb": "move", "faction": 0, "unit": 9, "parent": 4}) == "unit_move 0 9 4")
	h._assert_hud("oob cmd: march with food", f.call({"verb": "march", "faction": 0, "unit": 4, "target_band": 12,
		"food": 6}) == "unit_march 0 4 12 food=6")
	h._assert_hud("oob cmd: march without food", f.call({"verb": "march", "faction": 0, "unit": 4, "target_band": 12})
		== "unit_march 0 4 12")
	h._assert_hud("oob cmd: recall", f.call({"verb": "recall", "faction": 0, "unit": 4}) == "unit_recall 0 4")
	h._assert_hud("oob cmd: a march with no target, an unknown verb and an empty orders payload decline",
		f.call({"verb": "march", "unit": 9}) == "" and f.call({"verb": "orders", "unit": 9}) == ""
		and f.call({"verb": "victory", "unit": 9}) == "")

func _picker_ids(picker: OptionButton) -> Array:
	var ids: Array = []
	for index in range(1, picker.item_count):
		ids.append(int(picker.get_item_metadata(index)))
	return ids

func _text_of(root: Node, node_name: String) -> String:
	var label := root.find_child(node_name, true, false) as Label
	return label.text if label != null else ""

func _label_with(root: Node, text: String) -> Label:
	for node in root.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return node
	return null
