class_name WardsView
extends ListingView

## **Draws `WardsModel`**: heading, sort, a page of lines, the foot. It reports presses.

signal sorted(direction: int)
signal picked(entity: int)
signal opened(entity: int)
signal hovered(entity: int)
signal focus_stepped(direction: int)
signal unassign_pressed
signal name_sent(government: String, new_name: String)

const V = preload("res://src/scripts/ui/hud/hud_wards_vocab.gd")
const Model := preload("res://src/scripts/ui/hud/WardsModel.gd")
## Marks a line with its band's entity.
const LINE_META := &"ward_line"

var model: WardsModel = null
## The government whose name is being typed, `""` for none.
var _renaming := ""
var _bare_names: Dictionary = {}
## The field being typed in, carried from one drawing to the next.
var _field: RenameField = null
## Where the mouse was last seen, and the ward it lights.
var _mouse := V.NO_MOUSE
var _lit := -1
## Turn to the page the picked line is on, once.
var _follow := false


func _init() -> void:
	super()
	name = "WardsView"


func forget() -> void:
	model = null
	_renaming = ""
	_page = 0
	_lit = -1


func show_model(next: WardsModel, page_wanted: int, bare_names: Dictionary) -> void:
	model = next
	_page = page_wanted
	_bare_names = bare_names
	if not _bare_names.has(_renaming):
		_renaming = ""
	redraw()


func open_rename(government: String) -> void:
	_renaming = government
	redraw()


func follow_picked() -> void:
	_follow = true


## Only the field being typed in outlives a drawing, with what is typed.
func redraw() -> void:
	if _field != null and is_instance_valid(_field) and _field.get_parent() != null:
		_field.get_parent().remove_child(_field)
	super()
	if _field != null and is_instance_valid(_field) and _field.get_parent() == null:
		# Its page is not the one drawn, or nothing is being renamed.
		_field.queue_free()
		_field = null
	_relight()


func _input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion != null:
		_mouse = motion.position
		_relight()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		_mouse = V.NO_MOUSE
		_relight()


## The whole of a line lights its ward, whatever on it the mouse is over.
func _relight() -> void:
	if not is_visible_in_tree() or content() == null:
		return
	var under := -1
	for child: Node in content().get_children():
		var line := child as Button
		if line != null and line.has_meta(LINE_META) and line.get_global_rect().has_point(_mouse):
			under = int(line.get_meta(LINE_META))
	if under != _lit:
		_lit = under
		hovered.emit(under)


func _draw_body(into: Control) -> void:
	if model == null:
		return
	var area := body()
	var end := draw_heading(into, model.title, model.quiet)
	if model.rename != "":
		_rename_part(into, model.rename, Vector2(end, area.position.y + J.HEADING_FONT * 0.35))
	_draw_sort(into, area)
	var list := Rect2(area.position.x, area.position.y + V.LIST_TOP, area.size.x,
		area.size.y - V.LIST_TOP - V.FOOT_HEIGHT)
	_draw_list(into, list)
	_draw_foot(into, Rect2(area.position.x, list.end.y, area.size.x, V.FOOT_HEIGHT))


func _draw_sort(into: Control, area: Rect2) -> void:
	var row := FormParts.line(LookStyle.PICK_GAP)
	row.name = "Sort"
	row.add_child(FormParts.words(V.SORT_LABEL))
	var pick := LookStyle.pick(LookStyle.NAME_SIZE)
	row.add_child(pick)
	row.position = Vector2(area.position.x, area.position.y + V.SORT_ROW_Y)
	into.add_child(row)
	pick.set_pick(V.SORT_WORDS[model.sort], true, true)
	# The word is a step too, so the widest one keeps the arrows from moving.
	var font := pick.name_button.get_theme_font("font")
	var widest := 0.0
	for word: String in V.SORT_WORDS.values():
		widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x)
	pick.name_button.custom_minimum_size.x = ceilf(widest)
	pick.name_button.plain = true
	pick.stepped.connect(func(direction: int) -> void: sorted.emit(direction))
	pick.opened.connect(func() -> void: sorted.emit(1))


## The lines page by page: no heading at a page's foot, and one said again where its lines run on.
static func paginate(items: Array[WardsModel.Item], room: float) -> Array:
	var out: Array = []
	var here: Array = []
	var used := 0.0
	var heads: Array = []
	for item: WardsModel.Item in items:
		if item is WardsModel.Head:
			if not heads.is_empty() and here.back() != heads.back():
				heads.clear()
			heads.append(item)
		var need := V.HEAD_HEIGHT + V.LINE_HEIGHT if item is WardsModel.Head else V.LINE_HEIGHT
		if used + need > room and not here.is_empty():
			var carried: Array = []
			while not here.is_empty() and here.back() is WardsModel.Head:
				carried.push_front(here.pop_back())
			out.append(here)
			here = []
			used = 0.0
			if carried.is_empty() and not item is WardsModel.Head and not heads.is_empty():
				carried = [heads.back()]
			for head: WardsModel.Item in carried:
				here.append(head)
				used += V.HEAD_HEIGHT
		here.append(item)
		used += V.HEAD_HEIGHT if item is WardsModel.Head else V.LINE_HEIGHT
	if not here.is_empty():
		out.append(here)
	return out


func _draw_list(into: Control, box: Rect2) -> void:
	var paged_items := paginate(model.items, box.size.y)
	_pages = maxi(paged_items.size(), 1)
	if _follow:
		_follow = false
		for index in paged_items.size():
			for item: WardsModel.Item in paged_items[index]:
				if item is WardsModel.Line and (item as WardsModel.Line).selected:
					_page = index
	_page = clampi(_page, 0, _pages - 1)
	if paged_items.is_empty():
		return
	var y := box.position.y
	for item: WardsModel.Item in paged_items[_page]:
		var node: Control
		var tall := V.LINE_HEIGHT
		if item is WardsModel.Head:
			tall = V.HEAD_HEIGHT
			node = _head(item)
		else:
			node = _line(item, box.size.x)
		node.position = Vector2(box.position.x, y)
		into.add_child(node)
		y += tall


func _head(head: WardsModel.Head) -> Control:
	var row := FormParts.line(J.ROW_GAP)
	row.name = "Head"
	row.custom_minimum_size.y = V.HEAD_HEIGHT
	var title := LookStyle.heading(head.title)
	title.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE + 3)
	title.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(title)
	var count := FormParts.words(head.count, LookStyle.Tone.QUIET, LookStyle.NOTE_SIZE)
	count.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(count)
	if head.rename != "":
		var slot := Control.new()
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.custom_minimum_size = Vector2(0, V.HEAD_HEIGHT)
		row.add_child(slot)
		_rename_part(slot, head.rename, Vector2(J.ROW_GAP * 2, V.HEAD_HEIGHT - LookStyle.HIT_HEIGHT + 4))
	return row


func _rename_part(into: Control, government: String, at: Vector2) -> void:
	if _renaming == government:
		if _field != null and is_instance_valid(_field):
			_field.position = at
			into.add_child(_field)
			if _field.is_inside_tree():
				_field.grab_focus()
			return
		var field := RenameField.new(String(_bare_names.get(government, "")))
		_field = field
		field.position = at
		field.custom_minimum_size.x = V.NAME_WIDTH * 1.4
		field.entered.connect(func(new_name: String) -> void: name_sent.emit(government, new_name))
		field.left.connect(func() -> void:
			_renaming = ""
			_field = null
			field.queue_free()
			redraw.call_deferred())
		into.add_child(field)
		field.ready.connect(field.grab_focus)
		field.ready.connect(field.select_all)
		if field.is_inside_tree():
			field.grab_focus()
			field.select_all()
		return
	var link := LookStyle.link(V.RENAME, open_rename.bind(government), LookStyle.NOTE_SIZE)
	link.name = "Rename"
	link.set_meta(LINE_META, government)
	link.position = at
	into.add_child(link)


func _line(line: WardsModel.Line, width: float) -> Control:
	var entry := line.entry
	var button := Button.new()
	for style in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = LookStyle.INK
	ring.set_border_width_all(LookStyle.FOCUS_BORDER)
	button.add_theme_stylebox_override("focus", ring)
	button.name = "Line_%d" % entry.entity
	button.set_meta(LINE_META, entry.entity)
	button.size = Vector2(width, V.LINE_HEIGHT)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.pressed.connect(func() -> void: picked.emit(entry.entity))
	if line.selected:
		var wash := ColorRect.new()
		wash.name = "Wash"
		wash.color = LookStyle.SELECTED_WASH
		wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wash.size = button.size
		button.add_child(wash)
	var art := _art(entry.art, V.ART_BOX)
	art.position = Vector2(0, (V.LINE_HEIGHT - V.ART_BOX.y) * 0.5)
	button.add_child(art)
	var name_link := LookStyle.link(entry.name, func() -> void: opened.emit(entry.entity), LookStyle.NAME_SIZE)
	name_link.name = "Name"
	name_link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_link.clip_text = true
	name_link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_link.tooltip_text = entry.name
	name_link.position = Vector2(V.NAME_X, (V.LINE_HEIGHT - LookStyle.HIT_HEIGHT) * 0.5 if line.focus == "" else 0.0)
	var font := name_link.get_theme_font("font")
	name_link.size = Vector2(minf(V.NAME_WIDTH, ceilf(font.get_string_size(entry.name,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x)), LookStyle.HIT_HEIGHT)
	button.add_child(name_link)
	if line.focus != "":
		_quiet_word(button, "FocusWord", line.focus, Vector2(V.NAME_X, V.FOCUS_Y))
	var narrow := width < V.NARROW_WIDTH
	var lead_wide := width - V.LEAD_X if narrow else V.LEAD_WIDTH
	_lead(button, line, lead_wide)
	if line.focus_nobody != "":
		var nobody := _quiet_word(button, "FocusNobody", line.focus_nobody, Vector2(V.LEAD_X, V.FOCUS_Y))
		nobody.tooltip_text = line.focus_nobody_tip
		# It answers the hover, and a press goes on to the line.
		nobody.mouse_filter = Control.MOUSE_FILTER_PASS
	if narrow:
		return button
	if line.food != "":
		_food(button, line)
	_cells(button, entry, width - V.CELLS_X)
	return button


## The food it holds, in turns: its picture and the figure.
func _food(button: Button, line: WardsModel.Line) -> void:
	var box := Control.new()
	box.name = "Food"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.position = Vector2(V.FOOD_X, 0)
	box.size = Vector2(V.FOOD_WIDTH, V.LINE_HEIGHT)
	var art := _art(HudObjectVocab.goods(HudObjectVocab.FOOD_ACCOUNT), V.FOOD_ART)
	art.position = Vector2(0, (V.LINE_HEIGHT - V.FOOD_ART.y) * 0.5)
	box.add_child(art)
	var figure := LookStyle.text(LookStyle.SIDE_SIZE,
		LookStyle.Tone.DANGER if line.food_danger else LookStyle.Tone.INK, line.food)
	figure.name = "FoodFigure"
	figure.position = Vector2(V.FOOD_ART.x + J.ROW_GAP, (V.LINE_HEIGHT - LookStyle.SIDE_SIZE * 1.4) * 0.5)
	box.add_child(figure)
	button.add_child(box)


func _quiet_word(button: Button, node_name: String, text: String, at: Vector2) -> Label:
	var word := FormParts.words(text, LookStyle.Tone.QUIET, LookStyle.NOTE_SIZE)
	word.name = node_name
	word.position = at
	button.add_child(word)
	return word


func _lead(button: Button, line: WardsModel.Line, wide: float) -> void:
	var row := FormParts.line(J.ROW_GAP)
	row.name = "Lead"
	row.position = Vector2(V.LEAD_X, 0)
	row.size = Vector2(wide, V.LINE_HEIGHT if line.focus_nobody == "" else V.LEAD_OVER_FOCUS)
	row.clip_contents = true
	if line.big != "":
		var big := LookStyle.figure(line.big, LookStyle.Tone.DANGER if line.danger else LookStyle.Tone.INK)
		big.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(big)
	var words := FormParts.words(line.words,
		LookStyle.Tone.DANGER if line.danger and line.big == "" else LookStyle.Tone.QUIET)
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.clip_text = true
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.tooltip_text = line.words
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(words)
	button.add_child(row)


## A picture held inside `box`, whatever its own shape.
static func _art(art: String, box: Vector2) -> ObjectPicture:
	var node := ObjectPicture.new()
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.custom_minimum_size = box
	node.size = box
	node.show_art(art, box)
	return node


## Its work as small pictures with hands, as many as fit; the rest are counted.
func _cells(button: Button, entry: WardsReads.Entry, room: float) -> void:
	var fits := maxi(int(room / V.CELL_WIDTH), 0)
	if entry.cells.size() > fits:
		fits = maxi(int((room - V.MORE_WIDTH) / V.CELL_WIDTH), 0)
	var shown := mini(entry.cells.size(), fits)
	for index in shown:
		var cell := entry.cells[index]
		var box := Control.new()
		box.name = "Cell_%s" % cell.kind_id.validate_node_name()
		box.tooltip_text = cell.name
		box.mouse_filter = Control.MOUSE_FILTER_PASS
		box.position = Vector2(V.CELLS_X + index * V.CELL_WIDTH, 0)
		box.size = Vector2(V.CELL_WIDTH, V.LINE_HEIGHT)
		var art := _art(cell.art, V.CELL_ART)
		art.position = Vector2(0, (V.LINE_HEIGHT - V.CELL_ART.y) * 0.5)
		box.add_child(art)
		var count := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.INK, HudArmyVocab.grouped(cell.hands))
		count.add_theme_font_override("font", LookStyle.strong_font())
		count.position = Vector2(V.CELL_ART.x + 4, (V.LINE_HEIGHT - LookStyle.SIDE_SIZE * 1.4) * 0.5)
		box.add_child(count)
		button.add_child(box)
	if shown < entry.cells.size():
		var more := FormParts.words(V.MORE % (entry.cells.size() - shown))
		more.name = "More"
		var hidden := PackedStringArray()
		for cell: WardsReads.Cell in entry.cells.slice(shown):
			hidden.append("%s %s" % [cell.name, HudArmyVocab.grouped(cell.hands)])
		more.tooltip_text = "\n".join(hidden)
		more.mouse_filter = Control.MOUSE_FILTER_PASS
		more.position = Vector2(V.CELLS_X + shown * V.CELL_WIDTH, (V.LINE_HEIGHT - LookStyle.SIDE_SIZE * 1.4) * 0.5)
		button.add_child(more)


func _draw_foot(into: Control, box: Rect2) -> void:
	draw_pager(into, Vector2(box.position.x, box.position.y + (box.size.y - LookStyle.HIT_HEIGHT) * 0.5))
	var foot := model.foot
	if foot == null:
		return
	var row := FormParts.line(J.ROW_GAP * 3)
	row.name = "Foot"
	if foot.show_focus:
		var focus := FormParts.line(LookStyle.PICK_GAP)
		focus.name = "Focus"
		focus.add_child(FormParts.words(HudTribeVocab.WARD_FOCUS_HEAD))
		var pick := LookStyle.pick(LookStyle.NAME_SIZE)
		focus.add_child(pick)
		row.add_child(focus)
		var word := ""
		for spec: Dictionary in HudTribeVocab.WARD_FOCUSES:
			if int(spec["focus"]) == foot.focus:
				word = String(spec["label"])
		pick.set_pick(word, true, true)
		var font := pick.name_button.get_theme_font("font")
		var widest := 0.0
		for spec: Dictionary in HudTribeVocab.WARD_FOCUSES:
			widest = maxf(widest, font.get_string_size(String(spec["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0,
				LookStyle.NAME_SIZE).x)
		pick.name_button.custom_minimum_size.x = ceilf(widest)
		pick.name_button.plain = true
		pick.name_button.tooltip_text = HudTribeVocab.WARD_FOCUS_TOOLTIP
		pick.stepped.connect(func(direction: int) -> void: focus_stepped.emit(direction))
		pick.opened.connect(func() -> void: focus_stepped.emit(1))
	var unassign := LookStyle.link(V.UNASSIGN, func() -> void: unassign_pressed.emit(), LookStyle.LINK_SIZE)
	unassign.name = "Unassign"
	LookStyle.set_link_enabled(unassign, foot.can_unassign, V.NOTHING_WORKED)
	row.add_child(unassign)
	into.add_child(row)
	var wide := row.get_combined_minimum_size()
	var pager_room := V.NAME_WIDTH if _pages > 1 else 0.0
	row.position = Vector2(box.position.x + pager_room, box.position.y + (box.size.y - wide.y) * 0.5)
