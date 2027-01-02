class_name HoverAbove
extends RefCounted

## **A row's hovers open above it**, clear of every control in it. The box is the engine's own tooltip,
## moved; and a hover that only says what the row already shows is dropped.

const GAP := 6


## Lift whatever tooltip `control` opens to stand over `row`.
static func attach(control: Control, row: Control) -> void:
	control.child_entered_tree.connect(func(node: Node) -> void:
		if node is PopupPanel:
			_lift.call_deferred(node, row))


static func _lift(popup: PopupPanel, row: Control) -> void:
	if not is_instance_valid(popup) or not is_instance_valid(row):
		return
	var top := row.get_global_transform_with_canvas().origin.y
	popup.position = Vector2i(popup.position.x, maxi(int(top) - popup.size.y - GAP, 0))


## `tooltip` less every line `shown` already says.
static func unsaid(tooltip: String, shown: String) -> String:
	var said := shown.to_lower()
	var fresh := PackedStringArray()
	for line: String in tooltip.split("\n", false):
		if not said.contains(line.strip_edges().trim_suffix(".").to_lower()):
			fresh.append(line)
	return tooltip if fresh.size() == tooltip.split("\n", false).size() else "\n".join(fresh)
