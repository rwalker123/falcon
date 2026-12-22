class_name ArmyLayout
extends RefCounted

## **THE ORG CHART'S TIDY LAYOUT** (`docs/plan_battles.md`, "The panel") -- all-`static`, pure. A leaf takes the next
## column, a parent centres over the first and last of its visible children, and a generation is one row down. The
## top level is the top-level armies (no box for the people: the view's top bar plays that role). A folded unit shows
## no children; the SELECTED unit's ghost "+ New <size>" slot stands among its visible children as a box of its own.
## The result is positions in chart pixels at 100% zoom, with the connector lines already worked out.

## `{nodes, lines, width, height, box_height}`.
## `nodes`: `[{id, ghost, parent, depth, rect: Rect2, hidden, has_kids, spec}]` (`id` is the unit; a ghost's `id` is 0 and
## its `parent` is the unit it hangs under, and `spec` is `ArmyReport.ghost_for`'s answer). `lines`: `PackedVector2Array`
## of segment end pairs. `hidden` is how many units a folded box hides.
static func compute(units: Array, folds: Dictionary, selected: int, ghost: Dictionary, current_turn: int = 0) -> Dictionary:
	var box_height := HudArmyVocab.BOX_HEIGHT
	for unit in units:
		if HudArmyVocab.shows_troops(unit, current_turn):
			box_height = HudArmyVocab.BOX_HEIGHT + HudArmyVocab.BOX_BATTLE_EXTRA_HEIGHT
			break
	var state := {"col": 0, "units": units, "folds": folds, "selected": selected, "ghost": ghost, "box_height": box_height}
	var nodes: Array = []
	for army in ArmyReport.armies(units):
		_place({"id": ArmyTree.id_of(army), "ghost": false, "parent": HudArmyVocab.NO_UNIT}, 0, state, nodes)
	var step_x := HudArmyVocab.BOX_WIDTH + HudArmyVocab.BOX_GAP_X
	var step_y := box_height + HudArmyVocab.BOX_GAP_Y
	var rows := 0
	for node in nodes:
		var n: Dictionary = node
		n["rect"] = Rect2(float(n["x"]) * step_x, float(n["depth"]) * step_y, HudArmyVocab.BOX_WIDTH, box_height)
		rows = maxi(rows, int(n["depth"]))
	var lines := PackedVector2Array()
	var by_id: Dictionary = {}
	var kids_of: Dictionary = {}
	for node in nodes:
		var n: Dictionary = node
		if not bool(n["ghost"]):
			by_id[int(n["id"])] = n
		var parent := int(n["parent"])
		if parent != HudArmyVocab.NO_UNIT:
			if not kids_of.has(parent):
				kids_of[parent] = []
			(kids_of[parent] as Array).append(n)
	for parent_id in kids_of:
		var parent_rect: Rect2 = (by_id[parent_id] as Dictionary)["rect"]
		var kids: Array = kids_of[parent_id]
		var start := Vector2(parent_rect.get_center().x, parent_rect.end.y)
		var mid_y := start.y + HudArmyVocab.BOX_GAP_Y * 0.5
		lines.append(start)
		lines.append(Vector2(start.x, mid_y))
		var left := INF
		var right := -INF
		for kid in kids:
			var rect: Rect2 = (kid as Dictionary)["rect"]
			var cx := rect.get_center().x
			left = minf(left, cx)
			right = maxf(right, cx)
			lines.append(Vector2(cx, mid_y))
			lines.append(Vector2(cx, rect.position.y))
		lines.append(Vector2(left, mid_y))
		lines.append(Vector2(right, mid_y))
	var columns := maxi(int(state["col"]), 1)
	return {
		"nodes": nodes, "lines": lines, "box_height": box_height,
		"width": columns * step_x - HudArmyVocab.BOX_GAP_X,
		"height": float(rows) * step_y + box_height + HudArmyVocab.CHART_BOTTOM_SLACK,
	}

## Place `entry` and everything visible under it; answers the column its centre sits at.
static func _place(entry: Dictionary, depth: int, state: Dictionary, nodes: Array) -> float:
	var units: Array = state["units"]
	var folds: Dictionary = state["folds"]
	var id := int(entry["id"])
	var visible_kids: Array = []
	var real_kids: Array = []
	var node := {"id": id, "ghost": bool(entry["ghost"]), "parent": int(entry["parent"]), "depth": depth,
		"hidden": 0, "has_kids": false, "spec": {}}
	if bool(entry["ghost"]):
		node["spec"] = state["ghost"]
	else:
		real_kids = ArmyTree.children_of(units, id)
		node["has_kids"] = not real_kids.is_empty()
		if folds.get(id, false):
			node["hidden"] = ArmyTree.descendants(units, id).size()
		else:
			for kid in real_kids:
				visible_kids.append({"id": ArmyTree.id_of(kid), "ghost": false, "parent": id})
			if id == int(state["selected"]) and not (state["ghost"] as Dictionary).is_empty():
				visible_kids.append({"id": HudArmyVocab.NO_UNIT, "ghost": true, "parent": id})
	var x: float
	if visible_kids.is_empty():
		x = float(state["col"])
		state["col"] = int(state["col"]) + 1
	else:
		var first := _place(visible_kids[0], depth + 1, state, nodes)
		var last := first
		for index in range(1, visible_kids.size()):
			last = _place(visible_kids[index], depth + 1, state, nodes)
		x = (first + last) * 0.5
	node["x"] = x
	nodes.append(node)
	return x
