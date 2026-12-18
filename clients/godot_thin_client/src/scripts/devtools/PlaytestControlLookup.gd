class_name PlaytestControlLookup
extends RefCounted

## **ONE WAY TO NAME A CONTROL, BOTH DIRECTIONS** (issue #1102). A stroke address says which Control it
## landed on (`catalogue` -> path, class, text, ancestor chain); a step script says which Control to act on
## (`find`). Both use this file, so whatever an address prints is a form `find` accepts.
##
## A control spec is either an ABSOLUTE node path (`/root/Main/HUD/...`) or an ANCESTOR CHAIN
## `A > B > C`, matched as a suffix of a visible Control's own `ancestors + name` chain, first match in
## depth-first order.

const CHAIN_SEPARATOR := " > "
## A control covering at least this fraction of the window on both axes is a full-window container.
const FULL_WINDOW_FRACTION := 0.9

## Names from the top of the tree down to and INCLUDING `control`.
static func chain_of(control: Node) -> Array:
	var names: Array = []
	var node: Node = control
	while node != null and not (node is Window):
		names.push_front(String(node.name))
		node = node.get_parent()
	return names

## True when this node and every CanvasItem/CanvasLayer above it is visible.
static func is_shown(node: Node) -> bool:
	var cursor: Node = node
	while cursor != null:
		var item := cursor as CanvasItem
		if item != null and not item.visible:
			return false
		var layer := cursor as CanvasLayer
		if layer != null and not layer.visible:
			return false
		cursor = cursor.get_parent()
	return true

static func text_of(control: Control) -> String:
	if control is Label or control is Button or control is RichTextLabel or control is LineEdit:
		return String(control.get("text"))
	return ""

static func layer_of(node: Node) -> int:
	var cursor: Node = node
	while cursor != null:
		if cursor is CanvasLayer:
			return (cursor as CanvasLayer).layer
		cursor = cursor.get_parent()
	return 0

## Visible, pickable, non-full-window Controls under `root` as entries `{rect, path, name, class, text,
## chain, layer}` with `rect` scaled by `scale` (image pixels for a capture, 1 for live), in tree order
## sorted by canvas layer so the LAST entry holding a point is the topmost. `skip` is a subtree to ignore.
static func catalogue(root: Node, window: Vector2, scale: Vector2, skip: Node) -> Array:
	var found: Array = []
	if root == null:
		return found
	_walk(root, found, window, scale, skip)
	var indexed: Array = []
	for i in range(found.size()):
		indexed.append([found[i]["layer"], i, found[i]])
	indexed.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var ordered: Array = []
	for item in indexed:
		ordered.append(item[2])
	return ordered

static func _walk(node: Node, found: Array, window: Vector2, scale: Vector2, skip: Node) -> void:
	if node == skip:
		return
	var item := node as CanvasItem
	if item != null and not item.visible:
		return
	var layer := node as CanvasLayer
	if layer != null and not layer.visible:
		return
	var control := node as Control
	if control != null and control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		var rect := control.get_global_rect()
		var full_window := rect.size.x >= window.x * FULL_WINDOW_FRACTION \
				and rect.size.y >= window.y * FULL_WINDOW_FRACTION
		if rect.size.x > 0.0 and rect.size.y > 0.0 and not full_window and control.is_visible_in_tree():
			found.append({
				"rect": Rect2(rect.position * scale, rect.size * scale),
				"path": str(control.get_path()),
				"name": String(control.name),
				"class": control.get_class(),
				"text": text_of(control),
				"chain": chain_of(control).slice(0, -1),
				"layer": layer_of(control),
			})
	for child in node.get_children():
		_walk(child, found, window, scale, skip)

## The Control a spec names, or null. Must be shown; a chain must match a suffix of `ancestors + name`.
static func find(root: Node, spec: String, skip: Node = null) -> Control:
	spec = spec.strip_edges()
	if spec == "":
		return null
	if spec.begins_with("/"):
		var direct := root.get_node_or_null(NodePath(spec)) as Control if root != null else null
		if direct == null:
			direct = Engine.get_main_loop().root.get_node_or_null(NodePath(spec)) as Control
		return direct if direct != null and is_shown(direct) and direct.is_visible_in_tree() else null
	var wanted: Array = []
	for part in spec.split(CHAIN_SEPARATOR):
		wanted.append(part.strip_edges())
	return _find_chain(root, wanted, skip)

static func _find_chain(node: Node, wanted: Array, skip: Node) -> Control:
	if node == null or node == skip:
		return null
	var control := node as Control
	if control != null and control.is_visible_in_tree() and _chain_ends_with(chain_of(control), wanted):
		return control
	for child in node.get_children():
		var hit := _find_chain(child, wanted, skip)
		if hit != null:
			return hit
	return null

static func _chain_ends_with(chain: Array, wanted: Array) -> bool:
	if wanted.size() > chain.size():
		return false
	var offset := chain.size() - wanted.size()
	for i in range(wanted.size()):
		if chain[offset + i] != wanted[i]:
			return false
	return true
