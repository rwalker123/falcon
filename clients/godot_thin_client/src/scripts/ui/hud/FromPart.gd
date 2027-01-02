class_name FromPart
extends HBoxContainer

## **`From ‹ Shepherd's Fold ›`, beside a button that sends people**: the arrows step through the bands,
## the name opens their list, and under it stand the chosen band's free hands and how far it is. It draws
## `JobModel.from_of`'s Dictionary and reports presses.

signal reported(action: Dictionary)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
## Marks each press with what it sends.
const ACTION_META := &"from_action"

var _data: Dictionary = {}


func _init() -> void:
	name = "From"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", J.ROW_GAP)


func show_from(data: Dictionary) -> void:
	visible = not data.is_empty()
	if data == _data:
		return
	_data = data
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	if data.is_empty():
		return
	var label := FormParts.words(J.FROM)
	label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	label.custom_minimum_size.y = LookStyle.STEPPER_HIT.y
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(label)
	var stack := FormParts.stack(0.0)
	var row := FormParts.line(LookStyle.PICK_GAP)
	var several := not (data["prev"] as Dictionary).is_empty()
	if several:
		row.add_child(_arrow(LookStyle.PREV_GLYPH, "Previous", data["prev"]))
	var open: Dictionary = data["open"]
	var said: Control = null
	if open.is_empty():
		said = FormParts.words(String(data["value"]), LookStyle.Tone.INK, LookStyle.NAME_SIZE)
		(said as Label).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	else:
		var link := LookStyle.link(String(data["value"]), _report.bind(open), LookStyle.NAME_SIZE)
		link.plain = true
		link.set_meta(ACTION_META, open)
		said = link
	said.name = "Word"
	said.custom_minimum_size.y = LookStyle.STEPPER_HIT.y
	# Room for the longest name, so the arrows stay under the mouse.
	var widest := 0.0
	for word: Variant in data["widest"]:
		widest = maxf(widest, ceilf(LookStyle.text_font().get_string_size(String(word),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x))
	said.custom_minimum_size.x = widest
	row.add_child(said)
	if several:
		row.add_child(_arrow(LookStyle.NEXT_GLYPH, "Next", data["next"]))
	stack.add_child(row)
	var under := FormParts.words(String(data["under"]))
	under.name = "Under"
	stack.add_child(under)
	add_child(stack)


func _arrow(mark: String, node_name: String, action: Dictionary) -> Button:
	var arrow := FormParts.glyph(mark, node_name, true)
	arrow.set_meta(ACTION_META, action)
	arrow.pressed.connect(_report.bind(action))
	return arrow


func _report(action: Dictionary) -> void:
	if not action.is_empty():
		reported.emit(action)
