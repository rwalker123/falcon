class_name ProblemStepper
extends RefCounted

## **`‹ words ›` IN AN EDGED BOX** — the stepper through a list of problems: `‹` and `›` step back and forward, and
## pressing the words steps forward. All-`static`; the caller words it, inks it and owns the position.

const PREV_TEXT := "‹"
const NEXT_TEXT := "›"
const BOX_META := "problem_stepper"
const PREV_META := "problem_stepper_prev"
const WORDS_META := "problem_stepper_words"
const NEXT_META := "problem_stepper_next"
const BACK := -1
const FORWARD := 1
const BORDER := 1
const PADDING := 4
const SEPARATION := 4
## The box's edge is the ink, this much darker.
const EDGE_DARKEN := 0.45

## `on_step` is `Callable(delta: int)`.
static func build(words: String, ink: Color, font_size: int, prev_tip: String, next_tip: String,
		on_step: Callable) -> PanelContainer:
	var box := PanelContainer.new()
	var style := HudStyle.chip_stylebox(ink.darkened(EDGE_DARKEN))
	style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	style.set_border_width_all(BORDER)
	style.set_content_margin_all(PADDING)
	box.add_theme_stylebox_override("panel", style)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.set_meta(BOX_META, true)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SEPARATION)
	box.add_child(row)
	row.add_child(_link(PREV_META, PREV_TEXT, prev_tip, ink, font_size, on_step.bind(BACK)))
	row.add_child(_link(WORDS_META, words, next_tip, ink, font_size, on_step.bind(FORWARD)))
	row.add_child(_link(NEXT_META, NEXT_TEXT, next_tip, ink, font_size, on_step.bind(FORWARD)))
	return box

static func _link(meta: String, text: String, tip: String, ink: Color, font_size: int, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", font_size)
	HudStyle.apply_link_button(button, ink)
	button.set_meta(meta, true)
	button.pressed.connect(on_press)
	return button
