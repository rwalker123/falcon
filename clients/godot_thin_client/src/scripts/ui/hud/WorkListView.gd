class_name WorkListView
extends Control

## **Draws one `WorkListModel`**: the big heading, the group heads, the rows, the small-stores line and the
## pager. It takes a model and a size and sends nothing: a press asks, pointing points.

## A row or the big heading was pressed.
signal asked(action: WorkListModel.Action)
## The mouse came to rest on a row or the heading; `null` when it left.
signal pointed(action: WorkListModel.Action)

const V := preload("res://src/scripts/ui/hud/hud_work_list_vocab.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

## Row order held for this opening of the page; whoever builds the model hands it to `build`.
var opening := Model.Opening.new()

var _model: WorkListModel = null
var _shown := ""
var _pages: Array = []
var _page := 0
var _open_id := ""
var _heading: HeadingBlock = null
var _body: Control = null
var _pager: LookStyle.LookPick = null
var _nodes: Dictionary = {}


func _init() -> void:
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heading = HeadingBlock.new()
	_heading.heading_pressed.connect(_on_heading_pressed)
	_heading.hovered.connect(_on_heading_hovered)
	add_child(_heading)
	_body = Control.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_body)
	_pager = LookStyle.pick()
	_pager.stepped.connect(turn_page)
	_pager.opened.connect(turn_page.bind(1))
	add_child(_pager)


## A new opening of the page: the first page, the default order.
func reopen() -> void:
	opening = Model.Opening.new()
	_page = 0
	_open_id = ""
	_shown = ""


## `room` is the contents' width and whatever height the frame leaves. The same model twice changes nothing.
func show_model(model: WorkListModel, room: Vector2) -> void:
	var signature := "%s\n%s" % [model.signature(), room]
	_model = model
	if signature == _shown:
		return
	_shown = signature
	# The minimum first: a size under the old one is refused.
	custom_minimum_size = room
	size = room
	_layout()


## The row whose panel is open wears the wash; `""` for none.
func set_open(row_id: String) -> void:
	_open_id = row_id
	for id: String in _nodes:
		var node := _nodes[id] as RowNode
		if node != null:
			node.set_open(id == _open_id)


func page() -> int:
	return _page


func page_count() -> int:
	return _pages.size()


func _is_on(row_id: String, page: int) -> bool:
	return page >= 0 and page < _pages.size() \
		and (_pages[page] as Array).any(func(item: Model.Item) -> bool: return item.id == row_id)


func turn_page(direction: int) -> void:
	if _pages.size() < 2:
		return
	_page = posmod(_page + direction, _pages.size())
	_layout()


## The node of a row, group head or the small-stores line on the page in sight.
func node_of(id: String) -> Control:
	var node: Control = _nodes.get(id)
	return node if node != null and node.visible else null


func heading_node() -> Control:
	return _heading


func pager() -> LookStyle.LookPick:
	return _pager


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _pages.size() < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	if direction != 0:
		turn_page(direction)
		get_viewport().set_input_as_handled()


func _layout() -> void:
	_heading.visible = _model.heading != null
	var top := 0.0
	if _model.heading != null:
		_heading.position = Vector2.ZERO
		_heading.show_heading(_model.heading, size.x, size.y < V.HEADING_SHORT_ROOM)
		top = _heading.size.y
	var room := size.y - top
	var items := _model.items
	# A row pressed does not leave the page it is looked at on.
	var held := _open_id != "" and _is_on(_open_id, _page)
	_pages = WorkListModel.paginate(items, room)
	if _pages.size() > 1:
		items = WorkListModel.trouble_first(items, room - V.PAGER_HEIGHT, _model.heading)
		_pages = WorkListModel.paginate(items, room - V.PAGER_HEIGHT)
	if held:
		for index in _pages.size():
			if _is_on(_open_id, index):
				_page = index
	_page = clampi(_page, 0, maxi(_pages.size() - 1, 0))
	_body.position = Vector2(0.0, top)
	var kept: Dictionary = {}
	for item: Model.Item in _model.items:
		kept[item.id] = true
	for id: String in _nodes.keys():
		if not kept.has(id):
			(_nodes[id] as Control).queue_free()
			_nodes.erase(id)
	for id: String in _nodes:
		(_nodes[id] as Control).visible = false
	var y := 0.0
	var shown: Array = _pages[_page] if not _pages.is_empty() else []
	for item: Model.Item in shown:
		var node := _node_for(item)
		node.visible = true
		node.position = Vector2(0.0, y)
		node.size = Vector2(size.x, item.height())
		_fill(node, item)
		y += item.height()
	_pager.visible = _pages.size() > 1
	if _pager.visible:
		_pager.set_pick(V.PAGE_FORMAT % [_page + 1, _pages.size()], true, true)
		var wide := _pager.get_combined_minimum_size()
		_pager.size = wide
		_pager.position = Vector2(0.0, size.y - V.PAGER_HEIGHT)


func _node_for(item: Model.Item) -> Control:
	var node: Control = _nodes.get(item.id)
	if node != null:
		return node
	if item is Model.Row:
		var row := RowNode.new()
		row.row_pressed.connect(_on_row_pressed)
		row.hovered.connect(_on_row_hovered)
		node = row
	elif item is Model.GroupHead:
		node = HeadNode.new()
	else:
		node = SmallNode.new()
	_body.add_child(node)
	_nodes[item.id] = node
	return node


func _fill(node: Control, item: Model.Item) -> void:
	if node is RowNode:
		(node as RowNode).show_row(item as Model.Row)
		(node as RowNode).set_open(item.id == _open_id)
	elif node is HeadNode:
		(node as HeadNode).show_head(item as Model.GroupHead)
	else:
		(node as SmallNode).show_cells(item as Model.SmallStores)


func _on_row_pressed(row: Model.Row) -> void:
	asked.emit(row.action)


func _on_row_hovered(row: Model.Row) -> void:
	pointed.emit(row.action if row != null else null)


func _on_heading_pressed() -> void:
	asked.emit(_model.heading.action)


func _on_heading_hovered(over: bool) -> void:
	pointed.emit(_model.heading.action if over else null)


# ---- pieces ------------------------------------------------------------------------------------------

static func _text_width(label: Label) -> float:
	return label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		label.get_theme_font_size("font_size")).x


static func _new_label(font: Font, size_px: int, tone: LookStyle.Tone = LookStyle.Tone.INK) -> Label:
	var label := LookStyle.text(size_px, tone)
	label.add_theme_font_override("font", font)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


static func _tone(label: Label, tone: int) -> void:
	label.add_theme_color_override("font_color", LookStyle.color_of(tone as LookStyle.Tone))


## Puts `label` at `at`, `wide` across, cut with an ellipsis where it is longer.
static func _place(label: Label, at: Vector2, wide: float) -> void:
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.position = at
	label.size = Vector2(maxf(wide, 0.0), label.get_combined_minimum_size().y)


## A pressable block: the wash under the mouse, with focus or while open. A bare `Button`, so the keyboard
## presses it through the engine and no key is read here.
class Pressable:
	extends Button

	const STATES: Array[String] = ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]

	var _over := false
	var _open := false

	func _init() -> void:
		action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for state: String in STATES:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())
		mouse_entered.connect(_set_over.bind(true))
		mouse_exited.connect(_set_over.bind(false))
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)
		pressed.connect(_told_press)

	func set_open(open: bool) -> void:
		_open = open
		queue_redraw()

	func is_washed() -> bool:
		return _over or _open or has_focus()

	func _set_over(over: bool) -> void:
		_over = over
		queue_redraw()
		_told_over(over)

	func _told_over(_is_over: bool) -> void:
		pass

	func _told_press() -> void:
		pass

	func _draw() -> void:
		if is_washed():
			draw_rect(Rect2(-V.EDGE, 0.0, size.x + V.EDGE * 2.0, size.y), LookStyle.SELECTED_WASH)


class RowNode:
	extends Pressable

	signal row_pressed(row: Model.Row)
	## `null` when the mouse leaves.
	signal hovered(row: Model.Row)

	var row: Model.Row = null
	var art: ObjectPicture = null
	var name_label: Label = null
	var quiet_label: Label = null
	var figure_label: Label = null
	var note_label: Label = null

	func _init() -> void:
		super()
		art = ObjectPicture.new()
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(art)
		name_label = WorkListView._new_label(LookStyle.text_font(), V.ROW_NAME_SIZE)
		quiet_label = WorkListView._new_label(LookStyle.text_font(), V.ROW_SUB_SIZE, LookStyle.Tone.QUIET)
		figure_label = WorkListView._new_label(LookStyle.strong_font(), V.ROW_FIGURE_SIZE)
		note_label = WorkListView._new_label(LookStyle.text_font(), V.ROW_SUB_SIZE, LookStyle.Tone.QUIET)
		for label: Label in [name_label, quiet_label, figure_label, note_label]:
			add_child(label)

	func show_row(value: Model.Row) -> void:
		row = value
		tooltip_text = value.hover
		art.faded = value.dim
		art.show_art(value.art, V.ROW_ART)
		art.position = Vector2(0.0, V.ROW_ART_FOOT - V.ROW_ART.y)
		name_label.text = value.name
		quiet_label.text = value.quiet
		figure_label.text = value.figure
		note_label.text = value.note
		WorkListView._tone(note_label, value.note_tone)
		var figure_wide := ceilf(WorkListView._text_width(figure_label))
		var note_wide := minf(ceilf(WorkListView._text_width(note_label)), size.x * V.ROW_NOTE_SHARE)
		var text_wide := size.x - V.ROW_TEXT_X
		WorkListView._place(name_label, Vector2(V.ROW_TEXT_X, V.ROW_NAME_Y),
			text_wide - figure_wide - V.ROW_COLUMN_GAP)
		WorkListView._place(quiet_label, Vector2(V.ROW_TEXT_X, V.ROW_SUB_Y),
			text_wide - note_wide - V.ROW_COLUMN_GAP)
		WorkListView._place(figure_label, Vector2(size.x - figure_wide, V.ROW_NAME_Y), figure_wide)
		WorkListView._place(note_label, Vector2(size.x - note_wide, V.ROW_SUB_Y), note_wide)
		queue_redraw()

	func _told_over(is_over: bool) -> void:
		hovered.emit(row if is_over else null)

	func _told_press() -> void:
		row_pressed.emit(row)


class HeadingBlock:
	extends Pressable

	signal heading_pressed
	signal hovered(over: bool)

	var heading: Model.Heading = null
	var name_label: Label = null
	var status_label: Label = null
	var bar := V.HEADING_BAR
	var fact_y := V.HEADING_FACT_Y
	var left_big: Label = null
	var left_small: Label = null
	var right_big: Label = null
	var right_small: Label = null

	func _init() -> void:
		super()
		name_label = WorkListView._new_label(LookStyle.heading_font(), V.HEADING_NAME_SIZE)
		status_label = WorkListView._new_label(LookStyle.strong_font(), V.HEADING_STATUS_SIZE)
		left_big = WorkListView._new_label(LookStyle.strong_font(), V.HEADING_BIG_SIZE)
		left_small = WorkListView._new_label(LookStyle.text_font(), V.HEADING_SMALL_SIZE, LookStyle.Tone.QUIET)
		right_big = WorkListView._new_label(LookStyle.strong_font(), V.HEADING_RIGHT_SIZE)
		right_small = WorkListView._new_label(LookStyle.text_font(), V.HEADING_SMALL_SIZE, LookStyle.Tone.QUIET)
		for label: Label in [name_label, status_label, left_big, left_small, right_big, right_small]:
			add_child(label)

	func show_heading(value: Model.Heading, wide: float, short: bool) -> void:
		heading = value
		var tall := V.HEADING_HEIGHT_SHORT if short else V.HEADING_HEIGHT
		bar = V.HEADING_BAR_SHORT if short else V.HEADING_BAR
		fact_y = V.HEADING_FACT_Y_SHORT if short else V.HEADING_FACT_Y
		size = Vector2(wide, tall)
		tooltip_text = value.hover
		status_label.text = value.status
		status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		status_label.max_lines_visible = V.HEADING_STATUS_LINES
		status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		WorkListView._tone(status_label, value.status_tone)
		name_label.text = value.name
		var name_size := V.HEADING_NAME_SIZE_SHORT if short else V.HEADING_NAME_SIZE
		name_label.add_theme_font_size_override("font_size", name_size)
		# A short status leaves the name more of the line.
		var status_wide := ceilf(WorkListView._text_width(status_label))
		var room := maxf(wide * V.HEADING_NAME_SHARE, wide - status_wide - V.HEADING_STATUS_GAP)
		while name_size > V.HEADING_NAME_LEAST and WorkListView._text_width(name_label) > room:
			name_size -= 2
			name_label.add_theme_font_size_override("font_size", name_size)
		var baseline := V.HEADING_NAME_BASELINE_SHORT if short else V.HEADING_NAME_BASELINE
		var name_wide := minf(ceilf(WorkListView._text_width(name_label)), room)
		WorkListView._place(name_label, Vector2(0.0, baseline - _ascent(name_label)), name_wide)
		var beside := maxf(wide - name_wide - V.HEADING_STATUS_GAP, 0.0)
		var line_tall := status_label.get_theme_font("font").get_height(V.HEADING_STATUS_SIZE)
		var lines := 1 if status_wide <= beside else V.HEADING_STATUS_LINES
		# Its last line sits on the name's baseline.
		var ascent := _ascent(status_label)
		status_label.position = Vector2(wide - beside, baseline - ascent - line_tall * float(lines - 1))
		status_label.size = Vector2(beside, line_tall * float(lines))
		left_big.text = value.left_big
		left_small.text = value.left_small
		right_big.text = value.right_big
		right_small.text = value.right_small
		_lay_fact(left_big, left_small, 0.0)
		var right_wide := _fact_width(right_big, right_small)
		_lay_fact(right_big, right_small, wide - right_wide)
		queue_redraw()

	func _fact_width(big: Label, small: Label) -> float:
		var wide := 0.0
		if big.text != "":
			wide += ceilf(WorkListView._text_width(big))
		if small.text != "":
			wide += ceilf(WorkListView._text_width(small)) + (V.HEADING_FACT_GAP if big.text != "" else 0.0)
		return wide

	## A figure and its word, sharing a baseline.
	func _lay_fact(big: Label, small: Label, at: float) -> void:
		var big_wide := ceilf(WorkListView._text_width(big)) if big.text != "" else 0.0
		var baseline := fact_y + _ascent(left_big)
		WorkListView._place(big, Vector2(at, baseline - _ascent(big)), big_wide)
		var small_at := at + big_wide + (V.HEADING_FACT_GAP if big.text != "" else 0.0)
		WorkListView._place(small, Vector2(small_at, baseline - _ascent(small)),
			ceilf(WorkListView._text_width(small)))

	func _ascent(label: Label) -> float:
		return label.get_theme_font("font").get_ascent(label.get_theme_font_size("font_size"))

	## The bar's fill rects, for the draw and for a check.
	func bar_rects() -> Array[Rect2]:
		var out: Array[Rect2] = []
		var top := bar.position.y
		var tall := bar.size.y
		if heading.cells.is_empty():
			out.append(Rect2(0.0, top, size.x * heading.fraction, tall))
			return out
		var count := heading.cells.size()
		var cell := (size.x - V.HEADING_CELL_GAP * (count - 1)) / count
		for index in count:
			out.append(Rect2(index * (cell + V.HEADING_CELL_GAP), top, cell, tall))
		return out

	func _draw() -> void:
		super()
		if heading == null:
			return
		var fill := LookStyle.SHORT if heading.red else LookStyle.STRAW
		var rects := bar_rects()
		if heading.cells.is_empty():
			draw_rect(Rect2(0.0, bar.position.y, size.x, bar.size.y), LookStyle.TRACK)
			draw_rect(rects[0], fill)
			return
		for index in rects.size():
			draw_rect(rects[index], fill if heading.cells[index] else LookStyle.TRACK)

	func _told_over(is_over: bool) -> void:
		hovered.emit(is_over)

	func _told_press() -> void:
		heading_pressed.emit()


class HeadNode:
	extends Control

	var title_label: Label = null
	var side_label: Label = null
	var faces: Array[LeaderPortrait] = []
	var _faced := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_label = WorkListView._new_label(LookStyle.heading_font(), V.HEAD_SIZE)
		side_label = WorkListView._new_label(LookStyle.text_font(), V.HEAD_SIDE_SIZE, LookStyle.Tone.QUIET)
		add_child(title_label)
		add_child(side_label)

	func show_head(head: Model.GroupHead) -> void:
		var faced := head.signature()
		if faced != _faced:
			_faced = faced
			_show_faces(head)
		var left := 0.0
		if not faces.is_empty():
			left = V.FACE_SIDE + V.FACE_STEP * (faces.size() - 1) + V.FACE_GAP
		title_label.text = head.title
		side_label.text = head.side
		var side_wide := ceilf(WorkListView._text_width(side_label))
		var room := size.x - left - side_wide - V.ROW_COLUMN_GAP
		var title_size := V.HEAD_SIZE
		title_label.add_theme_font_size_override("font_size", title_size)
		while title_size > LookStyle.NAME_SIZE and WorkListView._text_width(title_label) > room:
			title_size -= 1
			title_label.add_theme_font_size_override("font_size", title_size)
		var tall := title_label.get_combined_minimum_size().y
		WorkListView._place(title_label, Vector2(left, (size.y - tall) * 0.5), room)
		var side_tall := side_label.get_combined_minimum_size().y
		WorkListView._place(side_label, Vector2(size.x - side_wide, (size.y - side_tall) * 0.5), side_wide)

	func _show_faces(head: Model.GroupHead) -> void:
		for face: LeaderPortrait in faces:
			face.queue_free()
		faces.clear()
		for index in head.faces.size():
			var face: Model.Face = head.faces[index]
			var portrait := LeaderPortrait.make(face.faction, false, face.council, face.name, face.era)
			portrait.custom_minimum_size = Vector2(V.FACE_SIDE, V.FACE_SIDE)
			portrait.tooltip_text = face.name
			add_child(portrait)
			portrait.size = Vector2(V.FACE_SIDE, V.FACE_SIDE)
			portrait.position = Vector2(index * V.FACE_STEP, (size.y - V.FACE_SIDE) * 0.5)
			faces.append(portrait)


## `Hide 40  Bone 6  Fibre 80`: as many as fit, every one in the hover.
class SmallNode:
	extends Control

	var labels: Array[Label] = []

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS

	func show_cells(line: Model.SmallStores) -> void:
		for label: Label in labels:
			remove_child(label)
			label.queue_free()
		labels.clear()
		var x := 0.0
		var said: Array[String] = []
		for cell: Model.SmallCell in line.cells:
			said.append(("%s %s" % [cell.name, cell.count]) if cell.hover == "" \
				else V.SMALL_HOVER % [cell.name, cell.count, cell.hover])
			var word := WorkListView._new_label(LookStyle.text_font(), V.SMALL_SIZE, LookStyle.Tone.QUIET)
			word.text = cell.name
			var count := WorkListView._new_label(LookStyle.strong_font(), V.SMALL_SIZE)
			count.text = cell.count
			var word_wide := ceilf(WorkListView._text_width(word))
			var count_wide := ceilf(WorkListView._text_width(count))
			var wide := word_wide + V.SMALL_PAIR_GAP + count_wide
			if x + wide > size.x:
				word.free()
				count.free()
				continue
			for label: Label in [word, count]:
				add_child(label)
				labels.append(label)
			var top := (size.y - word.get_combined_minimum_size().y) * 0.5
			WorkListView._place(word, Vector2(x, top), word_wide)
			WorkListView._place(count, Vector2(x + word_wide + V.SMALL_PAIR_GAP, top), count_wide)
			x += wide + V.SMALL_GAP
		tooltip_text = "\n".join(said)
