class_name OrderOfBattleRoot
extends RefCounted

## **THE PEOPLE'S BOX: March on… and Recall…** (`docs/plan_battles.md`, "Governments raise soldiers"). Marching is ordered
## from the root of the order of battle, never from a unit: the root's pane holds the two buttons and each opens a
## chooser, "Who marches?" / "Who comes home?", listing every Squad grouped by its army and then by the units above it.
## Ticking an army's or a unit's row ticks every Squad under it. All-`static`, stateless: the model comes in as
## parameters and every act leaves as a Callable the panel handed in.

## The chooser rows for `mode`: `[{label, indent, ids, checked, off, squad}]`, depth first, armies in list order.
## `ids` is every Squad of that row that can act in this mode (to be home with soldiers to march; away to be recalled).
static func chooser_rows(units: Array, mode: String, picked: Dictionary) -> Array:
	var rows: Array = []
	var root := ArmyTree.root_id(units)
	for army in ArmyTree.children_of(units, root):
		_walk(units, army, 0, mode, picked, rows)
	return rows

static func squad_can_act(squad: Dictionary, mode: String) -> bool:
	if mode == HudArmyVocab.CHOOSER_MODE_RECALL:
		return HudArmyVocab.is_away(squad)
	return not HudArmyVocab.is_away(squad) and int(squad.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) > 0

static func _walk(units: Array, unit: Dictionary, depth: int, mode: String, picked: Dictionary, rows: Array) -> void:
	var indent := depth * HudArmyVocab.CHOOSER_INDENT
	if ArmyTree.holds_soldiers(unit):
		var ok := squad_can_act(unit, mode)
		var id := ArmyTree.id_of(unit)
		var status := HudArmyVocab.MARCHING_STATUS_TEXT if HudArmyVocab.is_away(unit) else HudArmyVocab.AT_HOME_TEXT
		rows.append({"label": HudArmyVocab.CHOOSER_SQUAD_FORMAT % [String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
			ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))), status],
			"indent": indent, "ids": [id] if ok else [], "checked": ok and picked.has(id), "off": not ok, "squad": true})
		return
	var able: Array = []
	for squad in ArmyTree.squads_under(units, ArmyTree.id_of(unit)):
		if squad_can_act(squad, mode):
			able.append(ArmyTree.id_of(squad))
	var all := not able.is_empty() and able.all(func(id: int) -> bool: return picked.has(id))
	rows.append({"label": HudArmyVocab.CHOOSER_ALL_FORMAT % String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
		"indent": indent, "ids": able, "checked": all, "off": able.is_empty(), "squad": false})
	for kid in ArmyTree.children_of(units, ArmyTree.id_of(unit)):
		_walk(units, kid, depth + 1, mode, picked, rows)

## The root's pane: its name, what it holds, and the two buttons with one line of why each is on or off.
static func build_pane(units: Array, root: Dictionary, on_march: Callable, on_recall: Callable,
		learning: Dictionary) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.name = "RootPane"
	column.add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	var soldiers := ArmyTree.warriors_text(int(root.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))
	var title := _label(String(root.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK, HudArmyVocab.HEADER_NAME_FONT_SIZE)
	title.name = "HeaderName"
	column.add_child(title)
	var sub := _label(HudArmyVocab.ROOT_PANE_SUB_FORMAT % soldiers, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub.name = "RootSub"
	column.add_child(sub)
	var learned := _learned_line(learning)
	if learned != "":
		var learned_label := _label(learned, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		learned_label.name = "LearnedLine"
		column.add_child(learned_label)
	var squads := ArmyTree.squads_under(units, ArmyTree.id_of(root))
	var can_march := squads.any(func(squad: Dictionary) -> bool: return squad_can_act(squad, HudArmyVocab.CHOOSER_MODE_MARCH))
	var away := ArmyTree.marching_squads(units)
	column.add_child(_action("March", HudArmyVocab.ROOT_MARCH_TEXT,
		HudArmyVocab.ROOT_MARCH_NOTE if can_march else HudArmyVocab.ROOT_MARCH_NONE_NOTE, not can_march, "primary", on_march))
	var squad_word := ArmyTree.squad_word(units, "Squad")
	column.add_child(_action("Recall", HudArmyVocab.ROOT_RECALL_TEXT,
		(HudArmyVocab.ROOT_RECALL_FORMAT % ArmyTree.root_status(units, squad_word).trim_suffix(" marching"))
		if not away.is_empty() else HudArmyVocab.ROOT_RECALL_NONE_NOTE, away.is_empty(), "ghost", on_recall))
	return column

## `Learned: Platoon · 2 battles to Company`, from `ArmyLearningState`; `""` before the first snapshot carries it.
static func _learned_line(learning: Dictionary) -> String:
	var word := String(learning.get("learned_word", ""))
	if word == "":
		return ""
	var next_word := String(learning.get("next_word", ""))
	var to_next := int(learning.get("battles_to_next", 0))
	if next_word == "":
		return HudArmyVocab.LEARNED_FORMAT % word
	if to_next == 1:
		return HudArmyVocab.LEARNED_NEXT_ONE_FORMAT % [word, next_word]
	return HudArmyVocab.LEARNED_NEXT_FORMAT % [word, to_next, next_word]

static func _label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

static func _action(node: String, text: String, note: String, off: bool, variant: String, on_press: Callable) -> Control:
	var box := VBoxContainer.new()
	var button := Button.new()
	button.name = node
	button.text = text
	button.disabled = off
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	HudStyle.apply_button(button, variant)
	button.pressed.connect(on_press)
	box.add_child(button)
	var hint := _label(note, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(HudArmyVocab.DETAIL_WIDTH - HudArmyVocab.ROW_KEY_WIDTH, 0.0)
	box.add_child(hint)
	return box

## The chooser: a title, one checkbox row per army / unit / Squad, then (marching) the food and the button that arms
## the map pick, or (recalling) the go button, and cancel. **THE TARGET IS PICKED ON THE MAP**, not from a list: the
## pick button arms the verb pick and the click on a band or an army commits. `model`: `{mode, picked, food, armed}`.
## Callables: `on_toggle(ids, on)`, `on_pick`, `on_food(text)`, `on_go`, `on_cancel`.
static func build_chooser(units: Array, model: Dictionary, on_toggle: Callable, on_pick: Callable,
		on_food: Callable, on_go: Callable, on_cancel: Callable) -> VBoxContainer:
	var mode := String(model.get("mode", HudArmyVocab.CHOOSER_MODE_MARCH))
	var picked: Dictionary = model.get("picked", {})
	var marching := mode == HudArmyVocab.CHOOSER_MODE_MARCH
	var column := VBoxContainer.new()
	column.name = "Chooser"
	column.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	column.add_child(_label(HudArmyVocab.CHOOSER_MARCH_TITLE if marching else HudArmyVocab.CHOOSER_RECALL_TITLE,
		HudStyle.INK, HudArmyVocab.HEADER_NAME_FONT_SIZE))
	for row_variant in chooser_rows(units, mode, picked):
		var row: Dictionary = row_variant
		var box := CheckBox.new()
		box.text = String(row["label"])
		box.set_pressed_no_signal(bool(row["checked"]))
		box.disabled = bool(row["off"])
		box.focus_mode = Control.FOCUS_NONE
		box.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", int(row["indent"]))
		margin.add_child(box)
		var ids: Array = row["ids"]
		box.toggled.connect(func(on: bool) -> void: on_toggle.call(ids, on))
		column.add_child(margin)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	if marching:
		column.add_child(_build_food_row(model, on_food))
		var pick := Button.new()
		pick.name = "ChooserPick"
		var armed := bool(model.get("armed", false))
		pick.text = HudArmyVocab.PICK_BUTTON_ARMED_TEXT if armed else HudArmyVocab.PICK_BUTTON_TEXT
		pick.disabled = picked.is_empty()
		pick.tooltip_text = HudArmyVocab.PICK_BUTTON_TOOLTIP
		pick.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(pick, "primary")
		pick.pressed.connect(on_pick)
		buttons.add_child(pick)
	else:
		var go := Button.new()
		go.name = "ChooserGo"
		go.text = HudArmyVocab.CHOOSER_GO_RECALL
		go.disabled = picked.is_empty()
		go.tooltip_text = HudArmyVocab.RECALL_TOOLTIP
		go.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(go, "primary")
		go.pressed.connect(on_go)
		buttons.add_child(go)
	var cancel := Button.new()
	cancel.name = "ChooserCancel"
	cancel.text = HudArmyVocab.CHOOSER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(on_cancel)
	buttons.add_child(cancel)
	column.add_child(buttons)
	return column

## How many turns of food the march carries.
static func _build_food_row(model: Dictionary, on_food: Callable) -> Control:
	var food_row := HBoxContainer.new()
	food_row.name = "MarchTarget"
	food_row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	food_row.add_child(_label(HudArmyVocab.MARCH_FOOD_KEY, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	var food := LineEdit.new()
	food.name = "MarchFood"
	food.text = String(model.get("food", ""))
	food.placeholder_text = HudArmyVocab.MARCH_FOOD_PLACEHOLDER
	food.tooltip_text = HudArmyVocab.MARCH_FOOD_TOOLTIP
	food.custom_minimum_size = Vector2(HudArmyVocab.EQUIP_SPIN_WIDTH, 0.0)
	HudStyle.apply_line_edit(food)
	food.text_changed.connect(func(text: String) -> void: on_food.call(text))
	food_row.add_child(food)
	return food_row

