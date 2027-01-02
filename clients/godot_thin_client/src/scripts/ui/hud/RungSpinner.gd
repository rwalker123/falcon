class_name RungSpinner
extends VBoxContainer

## **`Build up to ‹ Tended patch ›`**: a label over the stop's name, stepped through where the ladder has
## more than one. The one control for a ladder's destination, wherever it is chosen.

signal reported(action: Dictionary)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const ACTION_META := &"rung_step_action"

var _title: Label = null
var _lower: Button = null
var _raise: Button = null
var _value: Label = null


func _init() -> void:
	name = "Rung"
	add_theme_constant_override("separation", 0)
	_title = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
	add_child(_title)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_lower = _arrow(LookStyle.PREV_GLYPH)
	_lower.name = "Lower"
	row.add_child(_lower)
	_value = LookStyle.text(J.SPIN_VALUE_SIZE)
	_value.name = "Value"
	_value.add_theme_font_override("font", LookStyle.strong_font())
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_value)
	_raise = _arrow(LookStyle.NEXT_GLYPH)
	_raise.name = "Raise"
	row.add_child(_raise)


func _arrow(glyph: String) -> Button:
	var button := JobRow.plain_button()
	button.text = glyph
	button.add_theme_font_size_override("font_size", LookStyle.STEPPER_GLYPH_SIZE)
	button.custom_minimum_size = LookStyle.STEPPER_HIT
	button.pressed.connect(func() -> void:
		var action: Dictionary = button.get_meta(ACTION_META, {})
		if not action.is_empty():
			reported.emit(action))
	return button


## `card` is `RungStops.card`'s.
func show_card(card: Dictionary) -> void:
	_title.text = String(card["label"])
	_value.text = String(card["value"])
	var steps := not (card["prev"] as Dictionary).is_empty()
	for pair: Array in [[_lower, card["prev"]], [_raise, card["next"]]]:
		var button: Button = pair[0]
		button.visible = steps
		button.set_meta(ACTION_META, pair[1])
		button.accessibility_name = "%s %s" % [card["label"], card["value"]]
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if steps else HORIZONTAL_ALIGNMENT_LEFT
	# Room for the widest stop, so the arrows stay under the mouse.
	var wide := 0.0
	for word: Variant in card["widest"]:
		wide = maxf(wide, LookStyle.strong_font().get_string_size(String(word), HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, J.SPIN_VALUE_SIZE).x)
	_value.custom_minimum_size = Vector2(ceilf(wide), LookStyle.STEPPER_HIT.y)


## The `›` a harness or the keyboard steps with; hidden where there is one stop.
func raise_button() -> Button:
	return _raise
