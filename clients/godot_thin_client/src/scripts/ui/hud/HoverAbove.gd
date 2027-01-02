class_name HoverAbove
extends RefCounted

## **A row's hovers open above it**, clear of every control in it and of the buttons over it (`Stop`, `✕`). The box is the engine's own tooltip,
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
	# Buttons standing beside the row's parent are the panel's own: the box goes above one it would cover.
	var buttons: Array = row.get_parent().find_children("*", "BaseButton", true, false).filter(
		func(button: BaseButton) -> bool: return button.is_visible_in_tree() and not row.is_ancestor_of(button))
	var box := Rect2(popup.position.x, top - popup.size.y - GAP, popup.size.x, popup.size.y)
	var moved := true
	while moved:
		moved = false
		for button: BaseButton in buttons:
			var held := button.get_global_rect()
			if box.intersects(held):
				box.position.y = held.position.y - box.size.y - GAP
				moved = true
	popup.position = Vector2i(popup.position.x, maxi(int(box.position.y), 0))


## `tooltip` less every line `shown` already says.
static func unsaid(tooltip: String, shown: String) -> String:
	var said := shown.to_lower()
	var fresh := PackedStringArray()
	for line: String in tooltip.split("\n", false):
		if not said.contains(line.strip_edges().trim_suffix(".").to_lower()):
			fresh.append(line)
	return tooltip if fresh.size() == tooltip.split("\n", false).size() else "\n".join(fresh)
