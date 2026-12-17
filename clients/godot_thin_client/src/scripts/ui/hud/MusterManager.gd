class_name MusterManager
extends PanelContainer

## **THE MUSTER POINTS LIST AND THE SEND BAR'S MUSTER PICKER** (`docs/plan_battles.md`, "Muster points"). The list is a compact
## popover under the order of battle's `Muster points` button: a row per point (star = the default, name, ✎, ✕) and a last row,
## `+ New on the map`, which becomes a name field once a hex is picked. It renders the model `MusterController.model()` hands it
## and holds no game state: every control is an intent signal. `picker()` is the dropdown the send bar and the March on...
## chooser carry, a static builder here so the two cannot drift.

signal default_requested(point_id: int)
signal rename_started(point_id: int)
signal rename_saved(point_id: int, point_name: String)
signal rename_cancelled
signal draft_edited(text: String)
signal remove_requested(point_id: int)
signal new_requested
signal add_saved(point_name: String)
signal add_cancelled

## `model`: `{points, editing, draft, adding}` (`MusterController.model`).
func build(model: Dictionary) -> void:
	name = HudMusterVocab.MANAGER_NAME
	custom_minimum_size = Vector2(HudMusterVocab.MANAGER_WIDTH, 0.0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_corner_radius_all(HudMusterVocab.MANAGER_CORNER_RADIUS)
	style.set_border_width_all(HudMusterVocab.MANAGER_BORDER)
	style.border_color = HudStyle.LINE
	style.set_content_margin_all(HudMusterVocab.MANAGER_PADDING)
	add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudMusterVocab.MANAGER_ROW_SEPARATION)
	add_child(column)
	var editing := int(model.get("editing", HudMusterVocab.NO_POINT))
	for point_variant in model.get("points", []):
		column.add_child(_row(point_variant as Dictionary, editing, String(model.get("draft", ""))))
	var adding: Dictionary = model.get("adding", {})
	column.add_child(_add_row(adding))

func _row(point: Dictionary, editing: int, draft: String) -> Control:
	var id := int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT))
	var row := HBoxContainer.new()
	row.name = HudMusterVocab.MANAGER_ROW_NAME_FORMAT % id
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var starred := bool(point.get(HudMusterVocab.POINT_DEFAULT_KEY, false))
	var star := _icon_button(HudMusterVocab.STAR_NAME, HudMusterVocab.STAR_ON_TEXT if starred else HudMusterVocab.STAR_OFF_TEXT,
		HudMusterVocab.STAR_ON_TOOLTIP if starred else HudMusterVocab.STAR_OFF_TOOLTIP)
	star.add_theme_color_override("font_color", HudStyle.SIGNAL if starred else HudStyle.INK_DIM)
	star.pressed.connect(func() -> void: default_requested.emit(HudMusterVocab.NO_POINT if starred else id))
	row.add_child(star)
	if id == editing:
		row.add_child(_edit_line(draft, func(text: String) -> void: rename_saved.emit(id, text),
			func() -> void: rename_cancelled.emit(), func(text: String) -> void: draft_edited.emit(text)))
		return row
	var label := Label.new()
	label.name = HudMusterVocab.POINT_NAME_LABEL
	label.text = String(point.get(HudMusterVocab.POINT_NAME_KEY, ""))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.add_theme_font_size_override("font_size", HudArmyVocab.NAME_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK)
	label.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click != null and click.pressed and click.double_click and click.button_index == MOUSE_BUTTON_LEFT:
			rename_started.emit(id))
	row.add_child(label)
	# The same bordered ghost square, glyph and ink as the detail column's `⋯`, sized to the star beside the name; a MenuButton
	# so the popup is a window and opening it moves nothing.
	var menu := MenuButton.new()
	menu.text = HudArmyVocab.MENU_BUTTON_TEXT
	menu.tooltip_text = HudMusterVocab.MENU_TOOLTIP
	menu.focus_mode = Control.FOCUS_NONE
	menu.flat = false
	menu.custom_minimum_size = Vector2(HudMusterVocab.ROW_BUTTON_SIZE, HudMusterVocab.ROW_BUTTON_SIZE)
	HudStyle.apply_button(menu, "ghost")
	HudWidgets.fill_menu_popup(menu.get_popup(), [
		{"label": HudMusterVocab.MENU_RENAME_TEXT, "on_pick": func() -> void: rename_started.emit(id)},
		{"label": HudMusterVocab.MENU_DELETE_TEXT, "on_pick": func() -> void: remove_requested.emit(id)}])
	HudStyle.apply_popup_menu(menu.get_popup())
	menu.name = HudMusterVocab.MENU_NAME
	row.add_child(menu)
	return row

## `+ New on the map`, or, once a hex is picked, its name field (prefilled) with the hex beside it.
func _add_row(adding: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.name = HudMusterVocab.ADD_NAME
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	if adding.is_empty():
		var add := Button.new()
		add.name = HudMusterVocab.ADD_BUTTON_NAME
		add.text = HudMusterVocab.ADD_BUTTON_TEXT
		add.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(add, "ghost")
		add.pressed.connect(func() -> void: new_requested.emit())
		row.add_child(add)
		return row
	var edit_line := _edit_line(String(adding.get("name", "")), func(text: String) -> void: add_saved.emit(text),
		func() -> void: add_cancelled.emit(), func(text: String) -> void: draft_edited.emit(text))
	row.free()
	var tile: Vector2i = adding["tile"]
	var coords := Label.new()
	coords.name = HudMusterVocab.COORDS_NAME
	coords.text = HudMusterVocab.COORDS_FORMAT % [tile.x, tile.y]
	coords.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	coords.add_theme_color_override("font_color", HudStyle.INK_DIM)
	var stack := VBoxContainer.new()
	stack.name = HudMusterVocab.ADD_NAME
	stack.add_theme_constant_override("separation", HudMusterVocab.MANAGER_ROW_SEPARATION)
	stack.add_child(edit_line)
	stack.add_child(coords)
	return stack

## A name field with the commit beside it: `[field] [✓] [✕]`. ✓ is the primary button and is off while the name is blank;
## Enter does the same as ✓.
func _edit_line(text: String, on_save: Callable, on_cancel: Callable, on_draft: Callable) -> Control:
	var line := HBoxContainer.new()
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var field := _name_field(text)
	field.name = HudMusterVocab.EDIT_NAME
	line.add_child(field)
	var save := _icon_button(HudMusterVocab.CONFIRM_BUTTON_NAME, HudMusterVocab.CONFIRM_BUTTON_TEXT, HudMusterVocab.CONFIRM_BUTTON_TOOLTIP)
	HudStyle.apply_button(save, "primary")
	save.disabled = text.strip_edges() == ""
	save.pressed.connect(func() -> void: on_save.call(field.text))
	line.add_child(save)
	var cancel := _icon_button(HudMusterVocab.ADD_CANCEL_NAME, HudMusterVocab.CANCEL_TEXT, HudArmyVocab.CHOOSER_CANCEL)
	cancel.pressed.connect(func() -> void: on_cancel.call())
	line.add_child(cancel)
	field.text_changed.connect(func(changed_text: String) -> void:
		save.disabled = changed_text.strip_edges() == ""
		on_draft.call(changed_text))
	field.text_submitted.connect(func(submitted: String) -> void:
		if submitted.strip_edges() != "":
			on_save.call(submitted))
	return line

func _name_field(text: String) -> LineEdit:
	var field := LineEdit.new()
	field.text = text
	field.max_length = HudMusterVocab.NAME_MAX_CHARS
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	HudStyle.apply_line_edit(field)
	return field

func _icon_button(node_name: String, text: String, tip: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(HudMusterVocab.ROW_BUTTON_SIZE, HudMusterVocab.ROW_BUTTON_SIZE)
	HudStyle.apply_button(button, "ghost")
	return button

## Grabs the keyboard for the name field being typed in (a fresh build loses it), caret at the end.
func focus_field() -> void:
	var field := find_child(HudMusterVocab.EDIT_NAME, true, false) as LineEdit
	if field != null:
		field.grab_focus()
		field.caret_column = field.text.length()

# ---- the picker -------------------------------------------------------------------------------------------------

## The send bar's dropdown: `Muster  [None ▾]`. Items: None, each point, `+ New on the map`. `on_pick(id)` is handed a point's
## id, `NO_POINT` for None or `PICK_NEW`. `model`: `{points, choice}`.
static func picker(model: Dictionary, on_pick: Callable) -> Control:
	var row := HBoxContainer.new()
	row.name = HudMusterVocab.PICKER_ROW_NAME
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var mark := TextureRect.new()
	mark.name = HudMusterVocab.PICKER_ICON_NAME
	mark.texture = HudSprites.for_mark(HudMusterVocab.MANAGER_BUTTON_MARK)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(HudMusterVocab.PICKER_ICON_SIZE, HudMusterVocab.PICKER_ICON_SIZE)
	mark.modulate = HudStyle.INK_DIM
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(mark)
	var label := Label.new()
	label.text = HudMusterVocab.PICKER_LABEL_TEXT
	label.add_theme_font_size_override("font_size", HudMusterVocab.PICKER_LABEL_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	var drop := OptionButton.new()
	drop.name = HudMusterVocab.PICKER_NAME
	drop.focus_mode = Control.FOCUS_NONE
	drop.tooltip_text = HudMusterVocab.PICKER_TOOLTIP
	drop.custom_minimum_size = Vector2(HudMusterVocab.PICKER_WIDTH, 0.0)
	drop.fit_to_longest_item = false
	HudStyle.apply_option_button(drop)
	drop.add_item(HudMusterVocab.PICKER_NONE_TEXT)
	drop.set_item_metadata(0, HudMusterVocab.NO_POINT)
	var choice := int(model.get("choice", HudMusterVocab.NO_POINT))
	var selected := 0
	for point_variant in model.get("points", []):
		var point: Dictionary = point_variant
		drop.add_item(String(point.get(HudMusterVocab.POINT_NAME_KEY, "")))
		var index := drop.item_count - 1
		drop.set_item_metadata(index, int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)))
		if int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)) == choice:
			selected = index
	drop.add_item(HudMusterVocab.ADD_BUTTON_TEXT)
	drop.set_item_metadata(drop.item_count - 1, HudMusterVocab.PICK_NEW)
	drop.select(selected)
	drop.item_selected.connect(func(index: int) -> void: on_pick.call(int(drop.get_item_metadata(index))))
	row.add_child(drop)
	return row
