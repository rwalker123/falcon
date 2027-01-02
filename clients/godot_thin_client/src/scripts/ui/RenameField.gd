class_name RenameField
extends LineEdit

## **A name typed in place**, for a people or a city: Enter sends it (`entered`, only where it changed and
## is not empty), Esc and Enter both end it (`left`), and so does a press elsewhere, which sends nothing.

signal entered(new_name: String)
signal left

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const PADDING := 6

var _old := ""
## The mouse went down outside the field.
var _away := false


func _init(current: String = "") -> void:
	name = "RenameField"
	_old = current
	text = current
	max_length = HudTribeVocab.RENAME_MAX_LENGTH
	add_theme_font_override("font", LookStyle.text_font())
	add_theme_font_size_override("font_size", LookStyle.SIDE_SIZE)
	add_theme_color_override("font_color", LookStyle.INK)
	var box := StyleBoxFlat.new()
	box.bg_color = LookStyle.SELECTED_WASH
	box.content_margin_left = PADDING
	box.content_margin_right = PADDING
	for state in ["normal", "focus", "read_only"]:
		add_theme_stylebox_override(state, box)
	text_submitted.connect(_submit)
	gui_input.connect(_on_input)


## Ends on the release, deferred, so that what was pressed has acted first.
func _input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press == null or press.button_index != MOUSE_BUTTON_LEFT or not is_visible_in_tree():
		return
	var outside := not Rect2(Vector2.ZERO, size).has_point(make_input_local(press).position)
	if press.pressed:
		_away = outside
	elif _away and outside:
		_away = false
		left.emit.call_deferred()


func _on_input(event: InputEvent) -> void:
	if KeyboardArbiter.is_escape_key(event):
		accept_event()
		left.emit()


func _submit(typed: String) -> void:
	var new_name := typed.strip_edges()
	var changed := new_name != "" and new_name != _old
	left.emit()
	if changed:
		entered.emit(new_name)
