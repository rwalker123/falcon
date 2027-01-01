class_name FormParts
extends RefCounted

## **The parts a big view of settings is built from**, shared by the party forms and the jobs: a picture,
## words, an arrow, a `‹ value ›` spinner, a pager and the cream go button. Each answers a node; the
## caller connects what it does.

const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")


static func stack(gap: float) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(gap))
	return box


static func line(gap: float) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(gap))
	return box


static func picture(art: String, tall: float) -> ObjectPicture:
	var node := ObjectPicture.new()
	var wide := ObjectPicture.width_for(art, tall, F.ART_MOST) if art != "" else 0.0
	node.custom_minimum_size = Vector2(wide, tall)
	node.size = node.custom_minimum_size
	node.show_art(art, node.size)
	node.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return node


static func words(text: String, tone: LookStyle.Tone = LookStyle.Tone.QUIET,
		size_px: int = LookStyle.SIDE_SIZE) -> Label:
	var label := LookStyle.text(size_px, tone, text)
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return label


static func glyph(mark: String, node_name: String, enabled: bool, reason: String = "") -> Button:
	var button := Button.new()
	button.text = mark
	LookStyle._dress_button(button, LookStyle.text_font(), LookStyle.STEPPER_GLYPH_SIZE)
	button.custom_minimum_size = LookStyle.STEPPER_HIT
	button.disabled = not enabled
	button.tooltip_text = reason
	button.name = node_name.validate_node_name()
	return button


## `‹ word ›` from two arrows the caller made.
static func spinner(previous: Button, word: String, tooltip: String, next: Button) -> HBoxContainer:
	var row := line(LookStyle.PICK_GAP)
	var label := words(word, LookStyle.Tone.INK, LookStyle.NAME_SIZE)
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.name = "Word"
	for arrow: Button in [previous, next]:
		arrow.custom_minimum_size.x = F.SPIN_ARROW_WIDTH
	previous.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.add_child(previous)
	row.add_child(label)
	row.add_child(next)
	return row


static func pager(previous: Button, at: int, count: int, next: Button) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Pager"
	row.add_child(previous)
	row.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, F.PAGE_OF % [at + 1, count]))
	row.add_child(next)
	return row


## The one cream button, dim when it may not be pressed.
static func dress_go(button: Button, size_px: int) -> void:
	button.add_theme_font_override("font", LookStyle.heading_font())
	button.add_theme_font_size_override("font_size", size_px)
	for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color", "font_disabled_color"]:
		button.add_theme_color_override(colour, F.GO_INK)
	for state in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(F.GO_FILL, F.GO_DIM_ALPHA) if state == "disabled" else F.GO_FILL
		button.add_theme_stylebox_override(state, box)
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = LookStyle.INK
	ring.set_border_width_all(LookStyle.FOCUS_BORDER)
	ring.set_expand_margin_all(LookStyle.FOCUS_OUTSET)
	button.add_theme_stylebox_override("focus", ring)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## The words beside a dim button, wrapped into `box`.
static func reason(text: String, danger: bool, box: Vector2) -> Label:
	var why := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.DANGER if danger else LookStyle.Tone.QUIET,
		text)
	why.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	why.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	why.custom_minimum_size.x = box.x
	why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	why.size = box
	return why
