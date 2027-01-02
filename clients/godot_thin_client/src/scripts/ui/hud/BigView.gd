class_name BigView
extends Control

## **One job made large**: a heading line (the name, quiet words, the verbs, `✕`) over sections in two
## columns, one where the room is under two. It is as tall as what it holds; what is taller than the room
## is read a page of whole rows at a time, with no scroll bar. It draws `JobModel`'s `sections` and reports
## presses; it decides nothing. Nodes are patched in place, so a snapshot under the pointer does not
## rebuild what is being pressed or dragged.

signal action_requested(action: Dictionary, source: Control)
signal closed
## The height what it holds asks for; the layout gives it no more than the room.
signal height_wanted(height: float)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const ACTION_META := &"job_action"
## A section's kind, on its root; a harness finds sections by it.
const SECTION_META := &"job_section"
## On the box holding one page of a column: which later page it is.
const PAGE_META := &"big_page"
const CHART_META := &"job_chart"

## `ScreenLayout.big_fit` of where it stands.
## What `_held` keeps the panel's height under.
const HEIGHT_KEPT := "height"

var _fit: Dictionary = {}
var _model: Dictionary = {}
var _heading: Label = null
var _quiet: HFlowContainer = null
var _verbs: HBoxContainer = null
var _close: Button = null
var _scroll: ScrollContainer = null
var _grid: HBoxContainer = null
var _columns: Array[VBoxContainer] = []
var _pager: HBoxContainer = null
var _modal_menu_open := false
var _previous: Button = null
var _next: Button = null
var _page_words: Label = null
## The most height it may take (`ScreenLayout`'s big room).
var _room_height := 0.0
## Where each page starts, in the grid's px, and the page shown.
var _starts: Array[float] = [0.0]
var _page := 0
var _wanted := 0.0
## Where the later pages stand when one of them is shown.
var _scroll_x := 0.0
## Where page one and the later pages start, under the heading.
var _grid_top := 0.0
## A view just opened or resized draws no page until it has been cut.
var _fresh := true
## The sections the model holds, in reading order, and the column each is written for.
var _order: Array[Control] = []
var _sides: Array[int] = []
## A heading said again over each column a page starts part way down.
var _continued: Array[Label] = []
var _continues := 0.0
var _repage_queued := false
## Page one of a source's view (`BigFront`), and how many pages it takes: 0 where the model has none, 2
## where its halves do not fit side by side.
var _front: BigFront = null
## The height and block sizes of this opening: a press changes neither.
var _held := HeldSlots.new()
var _front_pages := 0
var _grid_pages := 1
## The foot: why the button is dim or what is wrong, and the one button.
var _why: Label = null
var _go: Button = null
var _from: FromPart = null
## Section kind to its root, kept across snapshots.
var _sections: Dictionary = {}


func _init() -> void:
	name = "BigView"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	_heading = LookStyle.heading()
	_heading.add_theme_font_size_override("font_size", J.HEADING_FONT)
	_heading.name = "Heading"
	add_child(_heading)
	_quiet = HFlowContainer.new()
	_quiet.name = "Quiet"
	_quiet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quiet.add_theme_constant_override("h_separation", J.ROW_GAP * 2)
	_quiet.add_theme_constant_override("v_separation", 0)
	add_child(_quiet)
	_verbs = _row("Verbs", V.VERB_GAP)
	add_child(_verbs)
	_close = LookStyle.close_button(func() -> void: closed.emit())
	_close.name = "Close"
	_close.focus_mode = Control.FOCUS_NONE
	add_child(_close)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.gui_input.connect(_on_wheel)
	add_child(_scroll)
	_build_pager()
	_grid = HBoxContainer.new()
	_grid.add_theme_constant_override("separation", int(J.COLUMN_GAP))
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.minimum_size_changed.connect(_queue_repage)
	_scroll.add_child(_grid)
	_front = BigFront.new()
	_front.visible = false
	_front.reported.connect(func(action: Dictionary, source: Control) -> void:
		action_requested.emit(action, source))
	_front.minimum_size_changed.connect(_queue_repage)
	add_child(_front)
	_build_foot()
	for index in 2:
		var column := _stack(J.SECTION_GAP)
		column.name = "Column%d" % index
		column.custom_minimum_size.x = J.COLUMN_WIDTH
		_grid.add_child(column)
		_columns.append(column)
		var again := LookStyle.heading()
		again.name = "Continued%d" % index
		again.add_theme_font_size_override("font_size", J.TITLE_FONT)
		again.visible = false
		add_child(again)
		_continued.append(again)


static func _row(node_name: String, gap: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = node_name
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", gap)
	return row


static func _stack(gap: float) -> VBoxContainer:
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", int(gap))
	return stack


func _enter_tree() -> void:
	get_viewport().gui_focus_changed.connect(_on_focus_changed)


## Stand in `rect` (screen px), laid out by `fit` (`ScreenLayout.big_fit`), with `room_height` the most it
## may ask for.
func place(rect: Rect2, fit: Dictionary, room_height: float) -> void:
	# Cuts made for another shape would show one page's rows on another.
	_fresh = _fresh or fit != _fit or room_height != _room_height
	_fit = fit
	_room_height = room_height
	position = rect.position
	size = rect.size
	_layout()


func show_job(model: Dictionary) -> void:
	var was := _thing_key()
	_model = model
	# Another thing's cuts say nothing of this one: none of it is drawn until it has been cut.
	_fresh = _fresh or _thing_key() != was
	_layout()


## What the view is of: its held subject where it has one, and its title.
func _thing_key() -> Array:
	return [_subject_key(), _model.get("title", "")]


func model() -> Dictionary:
	return _model


## The root of the section of `kind`, `null` when the job has none.
## The line in the foot, `""` with none.
func foot_words() -> String:
	return _why.text if _why.visible else ""


func foot_ink() -> Color:
	return _why.get_theme_color("font_color")


## What page one says under the rate, `""` with nothing there.
func settles_words() -> String:
	return String((_model.get("front", {}) as Dictionary).get("settles", "")) if _front_pages > 0 else ""


func section(kind: String) -> Control:
	if _front_pages > 0 and _front.roots.has(kind):
		return _front.roots[kind]
	var found: Control = _sections.get(kind)
	return found if found != null and found.visible else null


## Scroll `kind` into view, after the layout has settled.
func show_section(kind: String) -> void:
	if kind == "":
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var found := section(kind)
	if found != null:
		show_control(found)


func to_top() -> void:
	_page = 0
	_fresh = true
	_show_page()
	_queue_repage()


func page() -> int:
	return _page


## The pages that show page one's halves, before the later ones.
func front_pages() -> int:
	return _front_pages


## A section taller than a page is cut between its rows, so a page is not a box of sections.
func cuts_rows() -> bool:
	return _continues > 0.0


func pages() -> int:
	return _front_pages + _grid_pages


func _build_pager() -> void:
	_pager = _row("Pager", J.ROW_GAP * 2)
	_pager.alignment = BoxContainer.ALIGNMENT_CENTER
	_pager.visible = false
	_previous = _page_button(LookStyle.PREV_GLYPH, "page_previous", -1)
	_page_words = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
	# Room for any count, so a page turned moves neither arrow.
	_page_words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_page_words.custom_minimum_size.x = ceilf(LookStyle.text_font().get_string_size(J.PAGE_WIDEST,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.SIDE_SIZE).x)
	_pager.add_child(_page_words)
	_next = _page_button(LookStyle.NEXT_GLYPH, "page_next", 1)
	_pager.move_child(_page_words, _previous.get_index() + 1)
	add_child(_pager)


func _page_button(glyph: String, node_name: String, direction: int) -> Button:
	var button := LookStyle.link(glyph, turn.bind(direction), LookStyle.SIDE_SIZE)
	button.name = node_name
	button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
	_pager.add_child(button)
	return button


## Turn `direction` pages.
func turn(direction: int) -> void:
	_page = clampi(_page + direction, 0, pages() - 1)
	_show_page()
	# The keyboard does not stay on a button that is no longer shown.
	var held := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if held != null and (_grid.is_ancestor_of(held) or _front.is_ancestor_of(held)) and not _is_shown(held):
		held.release_focus()


## The pause menu is up (`Main`'s overlay, pushed in): the page keys belong to it.
func set_modal_menu_open(open: bool) -> void:
	_modal_menu_open = open


func _input(event: InputEvent) -> void:
	FocusShown.note(event)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or pages() < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	var owner := KeyboardArbiter.owner_for(get_viewport(), _modal_menu_open)
	if direction == 0 or not KeyboardArbiter.allows(owner, KeyboardArbiter.CLASS_PAGE):
		return
	turn(direction)
	get_viewport().set_input_as_handled()


## The wheel turns pages, so a row is never left half shown.
func _on_wheel(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press == null or press.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	if press.pressed:
		turn(1 if press.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
	_scroll.accept_event()


func _on_focus_changed(control: Control) -> void:
	if _grid.is_ancestor_of(control) or _front.is_ancestor_of(control):
		show_control(control)


## Turn to the page holding `control`'s top.
func show_control(control: Control) -> void:
	if _front == control or _front.is_ancestor_of(control) or _front.roots.values().has(control):
		if _front_pages > 1:
			_page = 1 if _front.right.is_ancestor_of(control) else 0
		else:
			_page = 0
		_show_page()
		return
	var top := control.global_position.y - _grid.global_position.y
	var held := 0
	for index in _starts.size():
		if _starts[index] <= top + J.PAGE_SLACK:
			held = index
	_page = _front_pages + held
	_show_page()


## While a cut is pending, a section that has grown past the foot of the page is not drawn; the cut that
## follows puts it where it belongs.
func _hold_back(root: Control) -> void:
	if not _repage_queued or _continues > 0.0 or pages() < 2 or _page < _front_pages or not root.is_inside_tree():
		return
	var box := root.get_parent()
	if box != null and box.has_meta(PAGE_META) and int(box.get_meta(PAGE_META)) == _page - _front_pages \
			and root.get_global_rect().end.y > _scroll.get_global_rect().end.y + J.PAGE_SLACK:
		_draw_if(root, false)


func _queue_repage() -> void:
	if _repage_queued or not is_inside_tree():
		return
	_repage_queued = true
	# Whatever was laid out before the change was heard.
	for root in _order:
		_hold_back(root)
	# The wrapped words and the columns settle a frame after they are filled.
	await get_tree().process_frame
	_repage_queued = false
	_repage()


## Cut what is held into pages and ask for the height the tallest of them needs.
func _repage() -> void:
	if _model.is_empty() or _fit.is_empty():
		return
	var foot := _foot_height()
	var standing := _held.has(HEIGHT_KEPT)
	var ceiling: float = _held.keep(HEIGHT_KEPT, 0.0) if standing else _room_height
	var room := ceiling - _grid_top - J.PAD_FOOT - foot
	var front_height := 0.0
	_front_pages = 0
	if _model.has("front"):
		var two: bool = _fit[ScreenLayout.FIT_TWO]
		var halved: bool = not two and _front.right.get_child_count() > 0
		_front_pages = 2 if halved else 1
		# The painting is only a picture: it goes where it would push page one onto the button.
		var painting := _front.roots.get(J.S_PAINTING) as Control
		if painting != null:
			painting.visible = (painting.get_node("Picture") as TextureRect).texture != null
		front_height = _front_height(halved)
		if painting != null and painting.visible and front_height > room - J.PAGER_HEIGHT:
			painting.visible = false
			front_height = _front_height(halved)
	var heights: Array[float] = []
	for root in _order:
		heights.append(root.get_combined_minimum_size().y)
	var columns := 2 if _fit[ScreenLayout.FIT_TWO] else 1
	# The pager takes its line only where there is a second page and no foot to share.
	var under_pager := room - (J.PAGER_HEIGHT if foot == 0.0 else 0.0)
	var with_front := under_pager if _front_pages > 0 else room
	var gap := J.SECTION_GAP
	var plan := BigPages.deal(heights, _sides, columns, with_front, gap)
	if plan.size() > 1 and _front_pages == 0:
		plan = BigPages.deal(heights, _sides, columns, under_pager, gap)
		with_front = under_pager
	# The gaps close before a page is added.
	if plan.size() > 1:
		var closer := BigPages.deal(heights, _sides, columns, with_front, J.SECTION_GAP_CLOSE)
		if closer.size() < plan.size():
			plan = closer
			gap = J.SECTION_GAP_CLOSE
	_continues = 0.0
	var tallest := 0.0
	if heights.any(func(height: float) -> bool: return height > with_front + J.PAGE_SLACK):
		tallest = _cut_rows(under_pager)
		# Rows just moved stand nowhere yet: cut once they have been laid out.
		if tallest < 0.0:
			_queue_repage()
			return
	else:
		tallest = BigPages.tallest(plan, heights, gap)
		_arrange(plan, gap, tallest if plan.size() > 1 else 0.0)
		_starts = [0.0]
		for index in range(1, plan.size()):
			_starts.append(index * (tallest + J.SECTION_GAP))
		_grid_pages = maxi(plan.size(), 0 if _front_pages > 0 else 1)
	_fresh = false
	_page = clampi(_page, 0, maxi(pages() - 1, 0))
	var foot_room := maxf(foot, J.PAGER_HEIGHT) if pages() > 1 else foot
	_wanted = minf(ceilf(_grid_top + maxf(tallest, front_height) + foot_room + J.PAD_FOOT), _room_height)
	if standing:
		_wanted = ceiling
	elif _model.has(V.HELD_KEY) and not bool(_model.get("awaited", false)):
		# The opening's height, with room for the lines a press may add.
		_wanted = _held.keep(HEIGHT_KEPT, minf(_wanted + J.HELD_SLACK, _room_height))
	if bool(_model.get(J.TALL, false)):
		_wanted = _room_height
	_show_page()
	height_wanted.emit(_wanted)


## The taller of page one's halves, or of both at once.
func _front_height(halved: bool) -> float:
	var tallest := 0.0
	for half: int in ([0, 1] if halved else [-1]):
		_front.show_half(half)
		_front.hold()
		tallest = maxf(tallest, _front.get_combined_minimum_size().y)
	return tallest


## Stand the sections in their columns as `plan` has them, a box to a page, each `tall` px.
## Answers whether any section moved.
func _arrange(plan: Array, gap: float, tall: float) -> bool:
	var moved := false
	for column_index in _columns.size():
		var column := _columns[column_index]
		var count := plan.size()
		for page in count:
			var box := _page_box(column, page)
			box.add_theme_constant_override("separation", roundi(gap))
			box.custom_minimum_size.y = tall
			box.visible = true
			var held: Array = (plan[page] as Array)[column_index] if column_index < (plan[page] as Array).size() \
				else []
			for at in held.size():
				var root := _order[held[at]]
				if root.get_parent() != box:
					root.reparent(box, false)
					moved = true
				if root.get_index() != at:
					box.move_child(root, at)
					moved = true
		for spare in range(count, column.get_child_count()):
			(column.get_child(spare) as Control).visible = false
	return moved


static func _page_box(column: VBoxContainer, page: int) -> VBoxContainer:
	while column.get_child_count() <= page:
		var box := _stack(J.SECTION_GAP)
		box.name = "Page%d" % column.get_child_count()
		box.set_meta(PAGE_META, column.get_child_count())
		column.add_child(box)
	return column.get_child(page) as VBoxContainer


## Where a section is taller than a page, pages are cut between rows and a column taken up part way says
## its heading again. Answers the tallest page.
func _cut_rows(room: float) -> float:
	var plan: Array = [[[], []]]
	for index in _order.size():
		(plan[0][mini(_sides[index], 1 if _fit[ScreenLayout.FIT_TWO] else 0)] as Array).append(index)
	if _arrange(plan, J.SECTION_GAP, 0.0):
		return -1.0
	var content := _grid.get_combined_minimum_size().y
	var rows: Array[Vector2] = []
	for column in _columns:
		if column.visible:
			_collect_rows(column, rows, room - J.CONTINUED_HEIGHT)
	_starts = [0.0]
	var most := 0.0
	var start := 0.0
	var held := room
	while start + held < content - J.PAGE_SLACK:
		var cut := _break_after(start, held, rows)
		most = maxf(most, cut - start + (J.CONTINUED_HEIGHT if start > 0.0 else 0.0))
		start = cut
		held = room - J.CONTINUED_HEIGHT
		_starts.append(start)
	most = maxf(most, content - start + J.CONTINUED_HEIGHT)
	_grid_pages = _starts.size()
	_continues = J.CONTINUED_HEIGHT
	return most


## Say again, over each column, the heading of the section the page starting at `start` takes up part way.
func _say_continued(start: float) -> float:
	var said := false
	for index in _columns.size():
		var again := _continued[index]
		again.visible = false
		if start <= 0.0 or _continues == 0.0 or not _columns[index].visible:
			continue
		for root in _order:
			var top := root.global_position.y - _grid.global_position.y
			if not _columns[index].is_ancestor_of(root) or top >= start - J.PAGE_SLACK \
					or top + root.size.y <= start + J.PAGE_SLACK:
				continue
			var title := root.get_node_or_null("Title")
			if title != null:
				again.text = (title.get_child(0) as Label).text
				again.position = Vector2(_scroll_x + _columns[index].position.x, _grid_top)
				again.visible = _page >= _front_pages and not _fresh
				said = true
	return _continues if said else 0.0


## The foot's height: the one button, or the line saying what is wrong.
func _foot_height() -> float:
	if not _go.visible and not _why.visible:
		return 0.0
	return J.FOOT_HEIGHT + (J.PAGER_HEIGHT if _foot_stacked() else 0.0)


## Whether `From` and the button leave the pager and the reason no room on their line.
func _foot_stacked() -> bool:
	if not _from.visible:
		return false
	var need := _from.get_combined_minimum_size().x + J.FOOT_GO.x + J.ROW_GAP * 4 \
		+ _pager.get_combined_minimum_size().x
	if _why.visible:
		need += J.GO_REASON_LEAST + J.FOOT_WHY_GAP
	return need > _scroll.size.x - J.SCROLL_GUTTER


## The rows under `stack` as `(top, bottom)` in the grid's px: everything that is not itself a stack or a
## wrapper of one, and anything else taller than `room` is read through to its own parts.
func _collect_rows(stack: Control, rows: Array[Vector2], room: float) -> void:
	# A heading is one row with what it heads, so no page ends on it.
	var heading := INF
	for child in stack.get_children():
		var control := child as Control
		if control == null or not control.visible:
			continue
		var wraps := control is VBoxContainer or control is MarginContainer or control is PanelContainer
		var top := control.global_position.y - _grid.global_position.y
		if control.name == "Title":
			heading = top
			continue
		var first := rows.size()
		if wraps or (control.size.y > room and control.get_child_count() > 0):
			_collect_rows(control, rows, room)
		else:
			rows.append(Vector2(top, top + control.size.y))
		if heading < INF and rows.size() > first:
			rows[first].x = minf(rows[first].x, heading)
			heading = INF


## The lowest cut at most `room` below `start` that runs through no row. A row taller than the room is cut.
static func _break_after(start: float, room: float, rows: Array[Vector2]) -> float:
	var cut := start + room
	var moved := true
	while moved:
		moved = false
		for row in rows:
			if row.x > start and row.x < cut and row.y > cut:
				cut = row.x
				moved = true
	return cut


## **The one place that says what is drawn.** A page not turned to is fully transparent and takes no
## press; only a page turn changes which one that is.
func _stand() -> void:
	var on_front := _page < _front_pages
	_draw_if(_front, on_front and not _fresh)
	_draw_if(_scroll, not on_front and not _fresh)
	for column in _columns:
		for child: Node in column.get_children():
			_draw_if(child as Control, not child.has_meta(PAGE_META)
				or int(child.get_meta(PAGE_META)) == _page - _front_pages or _continues > 0.0)
			for root: Node in child.get_children():
				if root.has_meta(SECTION_META):
					_draw_if(root as Control, true)


static func _draw_if(control: Control, drawn: bool) -> void:
	control.modulate.a = 1.0 if drawn else 0.0
	control.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED if drawn \
		else Control.MOUSE_BEHAVIOR_DISABLED


## Whether `control`, in page one or the later pages, is on the page turned to.
func _is_shown(control: Control) -> bool:
	var node: Node = control
	while node != null and node != self:
		if node is CanvasItem and (not (node as CanvasItem).visible
				or is_zero_approx((node as CanvasItem).modulate.a)):
			return false
		node = node.get_parent()
	return true


func _show_page() -> void:
	var total := pages()
	var paged := total > 1
	var on_front := _page < _front_pages
	if on_front:
		_front.show_half(_page if _front_pages > 1 else -1)
		_front.position = Vector2(_scroll_x, _grid_top)
		_front.size = Vector2(_scroll.size.x - J.SCROLL_GUTTER, _front.get_combined_minimum_size().y)
	_stand()
	var content := _grid.get_combined_minimum_size().y
	var at := clampi(_page - _front_pages, 0, _starts.size() - 1)
	var start: float = _starts[at]
	var under := _say_continued(start if not on_front else 0.0)
	var end: float = _starts[at + 1] if at + 1 < _starts.size() else content
	_scroll.position = Vector2(_scroll_x, _grid_top + under)
	_scroll.size.y = maxf(end - start, 0.0) if _starts.size() > 1 \
		else maxf(_room_height - _grid_top - J.PAD_FOOT - _foot_height(), content)
	_scroll.scroll_vertical = roundi(start)
	# And again once the container has taken the new height: the bar clamps to the old one until then.
	_scroll.set_deferred("scroll_vertical", roundi(start))
	_page_words.text = HudFormVocab.PAGE_OF % [_page + 1, total]
	var foot := _foot_height()
	var width := _scroll.size.x - J.SCROLL_GUTTER
	var foot_top := (_wanted if _wanted > 0.0 else size.y) - J.PAD_FOOT - maxf(foot, J.PAGER_HEIGHT)
	var stacked := foot > 0.0 and _foot_stacked()
	if foot > 0.0:
		# The button stands on the bottom of the foot, clear of what is above it.
		foot_top += foot - J.FOOT_GO.y
		foot = J.FOOT_GO.y
		_go.size = J.FOOT_GO
		_go.position = Vector2(_scroll_x + width - J.FOOT_GO.x, foot_top)
		var end_of := _go.position.x - J.ROW_GAP * 2 if _go.visible else _scroll_x + width
		if _from.visible:
			_from.size = _from.get_combined_minimum_size()
			_from.position = Vector2(end_of - _from.size.x,
				foot_top + floorf((J.FOOT_GO.y - _from.size.y) * 0.5))
			end_of = _from.position.x - J.FOOT_WHY_GAP
		# With no room on this line the reason and the pager stand on the one over it.
		var why_top := foot_top
		if stacked:
			end_of = _scroll_x + width
			why_top -= J.PAGER_HEIGHT
		# The pager stands at the foot's start, and the reason keeps clear of it.
		var from := _scroll_x + (_pager.get_combined_minimum_size().x + J.ROW_GAP * 2 if paged else 0.0)
		var wide := minf(J.FOOT_REASON_WIDTH, end_of - from)
		_why.custom_minimum_size.x = wide
		_why.position = Vector2(end_of - wide, why_top)
		_why.size = Vector2(wide, J.PAGER_HEIGHT if stacked else J.FOOT_GO.y)
	_pager.visible = paged
	if not paged:
		return
	_previous.disabled = _page == 0
	_next.disabled = _page == total - 1
	_pager.alignment = BoxContainer.ALIGNMENT_BEGIN
	_pager.position = Vector2(_scroll_x, foot_top - J.PAGER_HEIGHT if stacked \
		else foot_top + (maxf(foot, J.PAGER_HEIGHT) - J.PAGER_HEIGHT) * 0.5)
	_pager.size = Vector2(0.0, J.PAGER_HEIGHT)


func _build_foot() -> void:
	_why = FormParts.reason("", false, Vector2(J.FOOT_REASON_WIDTH, J.FOOT_GO.y))
	_why.visible = false
	add_child(_why)
	_go = Button.new()
	_go.name = "Go"
	_go.visible = false
	_go.focus_mode = Control.FOCUS_ALL
	FormParts.dress_go(_go, J.FOOT_GO_FONT)
	_go.pressed.connect(func() -> void: _press(_go))
	add_child(_go)
	_from = FromPart.new()
	_from.visible = false
	_from.reported.connect(func(action: Dictionary) -> void: action_requested.emit(action, _from))
	add_child(_from)


func _go_part() -> Dictionary:
	for part: Dictionary in _model.get("parts", []):
		if String(part["id"]) == JobParts.GO:
			return part
	return {}


## The button and its reason from the model's `go` part; a running job has no button.
func _set_foot() -> void:
	var go := _go_part()
	var enabled := bool(go.get("enabled", true))
	var from := {}
	for part: Dictionary in _model.get("parts", []):
		if String(part["id"]) == JobParts.FROM:
			from = part
	_from.show_from(from)
	_go.visible = not go.is_empty()
	_go.text = String(go.get("word", ""))
	_go.disabled = not enabled
	_go.set_meta(ACTION_META, go.get("action", {}))
	_go.tooltip_text = String(go.get("tooltip", "")) if enabled else String(go.get("reason", ""))
	var said := "" if enabled else String(go.get("reason", ""))
	var danger := false
	var tip := ""
	var blocking: Dictionary = (_model.get("front", {}) as Dictionary).get("blocking", {})
	if said == "" and not blocking.is_empty():
		said = String(blocking["text"])
		tip = String(blocking.get("tooltip", ""))
		danger = blocking.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER
	_why.text = said
	_why.visible = said != ""
	_why.tooltip_text = tip
	_why.mouse_filter = Control.MOUSE_FILTER_PASS if tip != "" else Control.MOUSE_FILTER_IGNORE
	_why.add_theme_color_override("font_color", LookStyle.DANGER if danger else LookStyle.QUIET)


func _layout() -> void:
	if _model.is_empty() or _fit.is_empty() or size.x <= 0.0:
		return
	# An opening with no key of its own (the people's pages) is measured as it comes.
	_held.begin([_model.get(V.HELD_KEY, _model.hash()), _fit, _room_height])
	var pad := float(_fit[ScreenLayout.FIT_PAD])
	var gap := float(_fit[ScreenLayout.FIT_GAP])
	var two: bool = _fit[ScreenLayout.FIT_TWO]
	var column := float(_fit[ScreenLayout.FIT_COLUMN])
	var width := column * 2.0 + gap if two else column
	(_columns[0].get_parent() as Control).add_theme_constant_override("separation", roundi(gap))
	var under := _set_heading(pad, width)
	_scroll_x = pad
	_grid_top = J.PAD_TOP + J.HEADING_ROW + J.UNDER_HEADING + under
	_scroll.size.x = width + J.SCROLL_GUTTER
	_set_foot()
	var front: Dictionary = _model.get("front", {})
	if front.is_empty():
		_front.visible = false
		_front.clear()
		_front_pages = 0
		_page = mini(_page, maxi(pages() - 1, 0))
	else:
		_front.visible = true
		_front.add_theme_constant_override("separation", roundi(gap))
		_front_pages = maxi(_front_pages, 1)
		_front.subject = _subject_key()
		var redrawn := _front.show_front(front,
			minf((width - gap) * 0.5, J.COLUMN_WIDTH) if two else width, two, _held,
			not two or _room_height < J.SHORT_ROOM)
		if redrawn and (front["crew_section"] as Dictionary).has(J.RUN_BY_ID):
			_fill_run_by(_front.left, front["crew_section"])
		# Page one's sections are written by the same code the later pages use.
		if redrawn:
			_fill_front(front.get("right", []), _front.extra)
			_fill_front(front.get("below", []), _front.below)
	_set_sections(two, width, gap)
	# Placed now, so the frame drawn before the cut shows no other page.
	_show_page()
	_queue_repage()


func _fill_front(sections: Array, into: Container) -> void:
	for data: Dictionary in sections:
		var key := String(data.get(J.ID, data[J.KIND]))
		var root := _make_section(key)
		into.add_child(root)
		_front.roots[key] = root
		_fill(root, data, _front.right.custom_minimum_size.x)


## Answers the height the quiet words take under the heading, 0 where they fit beside it.
func _set_heading(pad: float, width: float) -> float:
	_heading.text = String(_model.get("title", ""))
	_heading.position = Vector2(pad, J.PAD_TOP)
	var right := pad + width
	# Measured off the font: the label's own minimum lags a change of wrapping by a frame.
	var font := _heading.get_theme_font("font")
	var font_size := _heading.get_theme_font_size("font_size")
	var one := font.get_string_size(_heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	# A name that would run under the close mark wraps, and all below it moves down.
	var title_room := right - LookStyle.CLOSE_HIT.x - V.CLOSE_GAP - pad
	var wrapped := one.x > title_room
	var extra := 0.0
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrapped else TextServer.AUTOWRAP_OFF
	# Or the size set below is held to the minimum of the last wrapping.
	_heading.update_minimum_size()
	if wrapped:
		var tall := font.get_multiline_string_size(_heading.text, HORIZONTAL_ALIGNMENT_LEFT, title_room,
			font_size).y
		_heading.size = Vector2(title_room, tall)
		extra = tall - one.y
	else:
		_heading.size = Vector2(ceilf(one.x), one.y)
	_close.position = Vector2(right - LookStyle.CLOSE_HIT.x, J.PAD_TOP)
	# The verb the button says is not a link too.
	var said := _go_part()
	var verbs: Array = (_model.get("verbs", []) as Array).filter(func(verb: Dictionary) -> bool:
		return said.is_empty() or verb.get("action", {}) != said.get("action", {}))
	_patch_links(_verbs, verbs, LookStyle.VERB_SIZE, "word")
	var verbs_width := _verbs.get_combined_minimum_size().x
	_verbs.position = Vector2(_close.position.x - V.CLOSE_GAP - verbs_width, J.PAD_TOP)
	_verbs.size = Vector2(verbs_width, LookStyle.HIT_HEIGHT)
	var front: Dictionary = _model.get("front", {})
	_patch_links(_quiet, front.get("quiet", _model.get("quiet", [])), LookStyle.SIDE_SIZE, "text")
	var from := _heading.position.x + _heading.size.x + V.HEADING_GAP
	# A long name leaves no room for the verbs, which then stand on the line under.
	var crowded := from > _verbs.position.x
	var under := extra
	var second_row := J.PAD_TOP + J.HEADING_ROW + extra
	if crowded:
		_verbs.position = Vector2(right - verbs_width, second_row)
		from = pad
		under += LookStyle.HIT_HEIGHT
	var room := maxf(_verbs.position.x - from - V.HEADING_GAP, 0.0)
	var wraps := _quiet_rows(INF) > 0 and _quiet_rows(room) > 1
	var lines := maxi(_quiet_rows(width), 1) if wraps else 1
	var row_top := J.PAD_TOP + J.HEADING_ROW + under
	if wraps:
		_quiet.position = Vector2(pad, row_top)
		under += LookStyle.HIT_HEIGHT * lines
	else:
		_quiet.position = Vector2(from, second_row if crowded else J.PAD_TOP + J.HEADING_FONT * 0.3)
	_quiet.size = Vector2(width if wraps else room, LookStyle.HIT_HEIGHT * lines)
	return under


## The rows the quiet words take in `wide` px, 0 with none.
func _quiet_rows(wide: float) -> int:
	var rows := 0
	var used := 0.0
	for child: Node in _quiet.get_children():
		var word := (child as Control).get_combined_minimum_size().x
		if rows == 0 or used + J.ROW_GAP * 2 + word > wide:
			rows += 1
			used = word
		else:
			used += J.ROW_GAP * 2 + word
	return rows


## A row of words, each a link where it carries an action.
func _patch_links(row: Container, entries: Array, size_px: int, word_key: String) -> void:
	_trim(row, entries.size())
	for index in entries.size():
		if index >= row.get_child_count():
			row.add_child(_link(size_px))
		var entry: Dictionary = entries[index]
		var button := row.get_child(index) as LookStyle.LookLink
		var action: Dictionary = entry.get("action", {})
		button.text = String(entry[word_key])
		button.set_meta(ACTION_META, action)
		button.disabled = action.is_empty()
		button.plain = action.is_empty()
		# A press the job cannot make yet is dim and says why.
		var refused := not bool(entry.get("enabled", true))
		if refused:
			LookStyle.set_link_enabled(button, false, String(entry.get("reason", "")))
		button.mouse_default_cursor_shape = Control.CURSOR_ARROW if action.is_empty() \
			else Control.CURSOR_POINTING_HAND
		# A switch (`chosen`) is underlined gold when on.
		button.marked = bool(entry.get("chosen", false))
		button.plain = (button.plain and not button.marked) or (entry.has("chosen") and not button.marked)
		button.tooltip_text = String(entry.get("tooltip", ""))
		var ink := LookStyle.INK if button.marked or word_key != "text" else LookStyle.QUIET
		if entry.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER:
			ink = LookStyle.DANGER
		ink = entry.get("color", ink)
		for colour in ["font_color", "font_hover_color", "font_disabled_color", "font_pressed_color"]:
			if refused:
				button.remove_theme_color_override(colour)
			else:
				button.add_theme_color_override(colour, ink)
		button.queue_redraw()


func _link(size_px: int) -> Button:
	var button := LookStyle.link("", Callable(), size_px)
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(func() -> void: _press(button))
	return button


func _press(button: Control) -> void:
	var action: Dictionary = button.get_meta(ACTION_META, {})
	if not action.is_empty():
		action_requested.emit(action, button)


static func _trim(box: Container, count: int) -> void:
	while box.get_child_count() > count:
		var extra := box.get_child(box.get_child_count() - 1)
		box.remove_child(extra)
		extra.queue_free()


# ---- sections -------------------------------------------------------------------

func _set_sections(two: bool, width: float, gap: float) -> void:
	_columns[1].visible = two
	var column_width := minf((width - gap) * 0.5, J.COLUMN_WIDTH) if two else width
	for column in _columns:
		column.custom_minimum_size.x = column_width
	var seen := {}
	_order = []
	_sides = []
	var held: Array = (_model["front"] as Dictionary)["grid"] if _model.has("front") \
		else _model.get("sections", [])
	for data: Dictionary in held:
		var kind := String(data.get(J.ID, data[J.KIND]))
		var root: Control = _sections.get(kind)
		if root == null:
			root = _make_section(kind)
			_sections[kind] = root
		var side := int(data[J.SIDE]) if two else 0
		# A section already on a page stays there until the pages are cut again.
		if root.get_parent() == null:
			_page_box(_columns[side], 0).add_child(root)
		root.visible = true
		_fill(root, data, column_width)
		_order.append(root)
		_sides.append(side)
		seen[kind] = true
	for kind: String in _sections:
		if not seen.has(kind):
			(_sections[kind] as Control).visible = false


func _make_section(kind: String) -> Control:
	var root := _stack(J.ROW_GAP)
	root.set_meta(SECTION_META, kind)
	root.item_rect_changed.connect(_hold_back.bind(root))
	root.name = kind.capitalize().replace(" ", "")
	return root


## The child of `root` named `key`, made by `maker` the first time.
static func _part(root: Node, key: String, maker: Callable) -> Control:
	var found := root.get_node_or_null(NodePath(key))
	if found == null:
		found = maker.call()
		found.name = key
		root.add_child(found)
	return found as Control


func _title(root: Node, words: String, right: String = "") -> void:
	var row := _part(root, "Title", func() -> Control:
		var made := _row("Title", J.ROW_GAP)
		var title := LookStyle.heading()
		title.add_theme_font_size_override("font_size", J.TITLE_FONT)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		made.add_child(title)
		var aside := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
		aside.size_flags_vertical = Control.SIZE_SHRINK_END
		made.add_child(aside)
		return made)
	(row.get_child(0) as Label).text = words
	(row.get_child(1) as Label).text = right
	# A block the view's own heading already names has none of its own.
	(row as Control).visible = words != "" or right != ""


func _wrapped(label: Label) -> Label:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 1.0
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _fill(root: Control, data: Dictionary, width: float) -> void:
	match String(data[J.KIND]):
		J.S_CHART:
			_fill_chart(root, data, width)
		J.S_LEFT:
			_fill_left(root, data, width)
		J.S_TURNS:
			_fill_turns(root, data, width)
		J.S_NOTES:
			_fill_notes(root, data)
		J.S_CREW:
			_fill_crew(root, data)
			_fill_run_by(root, data)
		J.S_PAINTING:
			_fill_painting(root, data, width)
		J.S_IMPROVE:
			_fill_improve(root, data, width)
		J.S_KIT:
			_fill_kit(root, data)
		J.S_PARTY:
			_title(root, String(data["title"]))
			_fill_notes(root, data)
			_fill_party_choices(root, data)
		J.S_WHO:
			_fill_who(root, data)
		J.S_CARRY, J.S_CROP:
			_fill_plants(root, data)
		J.S_PLACES:
			_fill_places(root, data)
		J.S_KEEP:
			_fill_keep(root, data, width)
		J.S_ORDER_PRIORITY:
			_fill_order_priority(root, data)
		J.S_EATS:
			if String(data.get(J.ID, "")) == J.SECTION_PLANTS:
				_fill_plant_pictures(root, data)
			else:
				_fill_eats(root, data, width)
		J.S_GOODS:
			_fill_goods(root, data, width)
		J.S_COLUMN:
			_fill_column(root, data, width)
		J.S_FACTS:
			_fill_facts(root, data)
		J.S_RUN_BY:
			_fill_run_by(root, data)
		J.S_HANDS:
			_fill_hands(root, data)


## All hands as one split bar, its words under it in the same order.
func _fill_hands(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var parts: Array = data["parts"]
	var bar := _part(root, "HandsSplit", func() -> Control: return SplitBar.new()) as SplitBar
	bar.show_parts(parts)
	var words := _part(root, "Words", func() -> Control:
		return _wrapped(LookStyle.text(LookStyle.NOTE_SIZE))) as Label
	words.text = J.CLAUSE_JOIN.join(PackedStringArray(parts.map(
		func(part: Dictionary) -> String: return String(part["words"]))))


## One bar cut in the shares of its parts, each in the shade of its place in the split.
class SplitBar:
	extends Control

	var parts: Array = []

	func _init() -> void:
		custom_minimum_size = Vector2(1.0, J.SPLIT_BAR_HEIGHT)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_PASS

	func show_parts(shown: Array) -> void:
		parts = shown
		tooltip_text = "\n".join(PackedStringArray(shown.map(
			func(part: Dictionary) -> String: return String(part["words"]))))
		queue_redraw()

	func _draw() -> void:
		var total := 0.0
		for part: Dictionary in parts:
			total += float(part["count"])
		var x := 0.0
		for part: Dictionary in parts:
			var wide := size.x * float(part["count"]) / maxf(total, 1.0)
			var ink := Color(LookStyle.STRAW, J.SPLIT_SHADES[int(part["part"])])
			draw_rect(Rect2(x, 0.0, maxf(wide - J.SPLIT_GAP, 1.0), size.y), ink)
			x += wide


func _fill_chart(root: Control, data: Dictionary, width: float) -> void:
	var standing := J.LEAVES_STANDING % (J.LEAVE_PERCENT % SourceForecast.floor_percent(float(data["value"])))
	var note := String(data["note"])
	_title(root, String(data["title"]), standing if note == "" else J.CLAUSE_JOIN.join(
		PackedStringArray([standing, note])))
	var chart := _part(root, "Chart", func() -> Control:
		var made := JobFloorChart.new()
		made.set_meta(CHART_META, true)
		made.floor_changed.connect(func(value: float, committed: bool) -> void:
			var action := JobModel.action(J.OP_FLOOR, {"value": value, "committed": committed})
			action_requested.emit(action, made))
		return made) as JobFloorChart
	chart.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.CHART_SIZE.y)
	chart.mouse_filter = Control.MOUSE_FILTER_STOP if bool(data["enabled"]) else Control.MOUSE_FILTER_IGNORE
	chart.focus_mode = Control.FOCUS_ALL if bool(data["enabled"]) else Control.FOCUS_NONE
	chart.set_model((data["model"] as Dictionary).duplicate())
	# A pen has no curve to draw; its settings still stand.
	chart.visible = bool((data["model"] as Dictionary).get("known", true))
	var row := _part(root, "Choices", func() -> Control:
		var made := _row("Choices", J.ROW_GAP * 2)
		var choices := LookStyle.choices()
		choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
		made.add_child(choices)
		made.add_child(LookStyle.stepper())
		return made)
	(row.get_child(0) as LookStyle.LookChoices).set_words(data["choices"])
	var stepper := row.get_child(1) as LookStyle.LookStepper
	var value := float(data["value"])
	stepper.visible = bool(data["stepper"])
	stepper.set_meta(ACTION_META, value)
	stepper.set_value(J.LEAVE_PERCENT % SourceForecast.floor_percent(value))
	stepper.set_bounds(value > SourceForecast.FLOOR_MIN, value < SourceForecast.FLOOR_MAX)
	BigFront.bind_floor(stepper, _subject_key(), value, func(next: float) -> void:
		action_requested.emit(JobModel.action(J.OP_FLOOR, {"value": next, "committed": true}), stepper))


## What a held `−` or `+` of this view is counting for.
func _subject_key() -> String:
	return str((_model.get(V.HELD_KEY, [""]) as Array).front())


## `Run by ‹ The elders ›`, where the job can change hands.
func _fill_run_by(root: Control, data: Dictionary) -> void:
	var run_by: Dictionary = data.get(J.RUN_BY_ID, {})
	var row := _part(root, "RunBy", func() -> Control:
		var made := _row("RunBy", J.ROW_GAP * 2)
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, J.RUN_BY))
		var pick := LookStyle.stepper()
		pick.lower_button.text = LookStyle.PREV_GLYPH
		pick.raise_button.text = LookStyle.NEXT_GLYPH
		pick.lowered.connect(func() -> void: _step_run_by(pick, "prev"))
		pick.raised.connect(func() -> void: _step_run_by(pick, "next"))
		made.add_child(pick)
		return made)
	row.visible = not run_by.is_empty()
	if run_by.is_empty():
		return
	var stepper := row.get_child(1) as LookStyle.LookStepper
	stepper.set_meta(ACTION_META, run_by)
	stepper.set_value(String(run_by["value"]))
	# Room for either name, so the arrows stay under the mouse.
	var font := stepper.value_label.get_theme_font("font")
	var size_px := stepper.value_label.get_theme_font_size("font_size")
	for word: Variant in run_by.get("widest", []):
		stepper.value_label.custom_minimum_size.x = maxf(stepper.value_label.custom_minimum_size.x,
			ceilf(font.get_string_size(String(word), HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x))
	var reason := String(run_by["tooltip"])
	stepper.set_bounds(not (run_by["prev"] as Dictionary).is_empty(), not (run_by["next"] as Dictionary).is_empty(),
		reason, reason)
	stepper.tooltip_text = String(run_by["tooltip"])


func _step_run_by(stepper: LookStyle.LookStepper, side: String) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META, {}) as Dictionary).get(side, {})
	if not action.is_empty():
		action_requested.emit(action, stepper)


func _fill_party_choices(root: Control, data: Dictionary) -> void:
	var choices := _part(root, "Choices", func() -> Control:
		var made := LookStyle.choices()
		made.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, made))
		return made) as LookStyle.LookChoices
	var words: Array = data.get("choices", [])
	choices.set_words(words)
	choices.visible = not words.is_empty()


func _fill_left(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), "")
	var figure := _part(root, "Figure", func() -> Control:
		var made := _row("Figure", J.ROW_GAP)
		made.add_child(LookStyle.figure())
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		return made)
	(figure.get_child(0) as Label).text = String(data["value"])
	(figure.get_child(1) as Label).text = String(data["of"])
	var bar := _part(root, "Bar", func() -> Control: return LeftBar.new()) as LeftBar
	bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.LEFT_BAR_HEIGHT)
	bar.set_values(float(data["stock"]), float(data["reachable"]), float(data["capacity"]))
	var note := _part(root, "Note", func() -> Control: return LookStyle.text(LookStyle.NOTE_SIZE,
		LookStyle.Tone.QUIET)) as Label
	note.text = String(data["note"])


func _fill_turns(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), String(data["sum"]))
	var goods := _part(root, "Goods", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	goods.text = String(data.get("words", ""))
	goods.visible = goods.text != ""
	var bars := _part(root, "Bars", func() -> Control: return TurnBars.new()) as TurnBars
	bars.visible = not (data["values"] as Array).is_empty()
	bars.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.BARS_HEIGHT + J.BAR_LABEL_ROW * 2.0)
	bars.set_values(data["values"])


func _fill_notes(root: Control, data: Dictionary) -> void:
	var lines: Array = data["lines"]
	var box := _part(root, "Lines", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, lines.size())
	for index in lines.size():
		if index >= box.get_child_count():
			var made := _stack(0)
			made.add_child(_wrapped(LookStyle.text(LookStyle.NOTE_SIZE)))
			var link := _link(LookStyle.LINK_SIZE)
			link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			made.add_child(link)
			box.add_child(made)
		var line: Dictionary = lines[index]
		var label := box.get_child(index).get_child(0) as Label
		label.text = String(line["text"])
		label.add_theme_color_override("font_color", LookStyle.color_of(line["tone"]))
		label.tooltip_text = String(line.get("tooltip", ""))
		label.mouse_filter = Control.MOUSE_FILTER_PASS if label.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
		var button := box.get_child(index).get_child(1) as Button
		var link_data: Dictionary = line.get("link", {})
		button.visible = not link_data.is_empty()
		button.text = String(link_data.get("word", ""))
		button.set_meta(ACTION_META, link_data.get("action", {}))


func _fill_crew(root: Control, data: Dictionary) -> void:
	var row := _part(root, "Crew", func() -> Control:
		# `Priority` goes under `Hands` in a narrow column.
		var made := HFlowContainer.new()
		made.name = "Crew"
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", int(J.COLUMN_GAP))
		made.add_theme_constant_override("v_separation", int(J.SECTION_GAP))
		var hands := _stack(J.ROW_GAP)
		var title := LookStyle.heading()
		title.add_theme_font_size_override("font_size", J.TITLE_FONT)
		title.text = J.HANDS
		hands.add_child(title)
		var figure := _row("Figure", J.ROW_GAP)
		figure.add_child(LookStyle.figure())
		figure.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		var most := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, J.AT_MOST)
		figure.add_child(most)
		figure.add_child(LookStyle.stepper())
		hands.add_child(figure)
		hands.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))
		made.add_child(hands)
		var priority := _stack(J.ROW_GAP)
		var heading := LookStyle.heading()
		heading.add_theme_font_size_override("font_size", J.TITLE_FONT)
		heading.text = J.PRIORITY
		priority.add_child(heading)
		var choices := LookStyle.choices()
		choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
		priority.add_child(choices)
		priority.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		made.add_child(priority)
		return made)
	var hands := row.get_child(0)
	(hands.get_child(0) as Label).text = String(data.get("title", J.HANDS))
	var figure := hands.get_child(1)
	(figure.get_child(0) as Label).text = String(data["figure"])
	(figure.get_child(1) as Label).text = String(data["take"])
	var stepper_data: Dictionary = data["stepper"]
	var stepper := figure.get_child(3) as LookStyle.LookStepper
	(figure.get_child(2) as Label).visible = not stepper_data.is_empty()
	stepper.visible = not stepper_data.is_empty()
	if not stepper_data.is_empty():
		var value := int(stepper_data["value"])
		stepper.set_meta(ACTION_META, stepper_data["action"])
		stepper.set_value(str(value) if value > 0 else V.NO_MAX)
		stepper.set_bounds(bool(stepper_data["can_lower"]), bool(stepper_data["can_raise"]),
			V.LOWER_WHY, V.RAISE_WHY)
		var action: Dictionary = stepper_data["action"]
		StepControl.bind(stepper.lower_button, stepper.raise_button, {"key": "max:" + _subject_key(), "value": value,
			"least": action.get("floor", -INF), "most": action.get("upper", INF), "shows": stepper.value_label,
			"format": func(shown: float) -> String: return str(int(shown)) if shown > 0.0 else V.NO_MAX,
			"stepped": func(amount: float) -> void: _step_max(stepper, amount)})
	(hands.get_child(2) as Label).text = String(data["words"])
	var priority := row.get_child(1)
	var choices := priority.get_child(1) as LookStyle.LookChoices
	choices.set_words(data["priority"])
	choices.visible = not (data["priority"] as Array).is_empty()
	var word := priority.get_child(2) as Label
	word.text = String(data["priority_word"])
	word.visible = not choices.visible


func _step_max(stepper: LookStyle.LookStepper, amount: float) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META, {}) as Dictionary).duplicate()
	if action.is_empty():
		return
	action["direction"] = int(amount)
	action_requested.emit(action, stepper)


func _fill_painting(root: Control, data: Dictionary, width: float) -> void:
	var picture := _part(root, "Picture", func() -> Control:
		var made := TextureRect.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		made.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		return made) as TextureRect
	var painting: Dictionary = data["painting"]
	var path := String(painting.get(HudPaintingVocab.PATH, ""))
	root.visible = path != ""
	picture.custom_minimum_size = Vector2(width, J.PAINTING_HEIGHT)
	picture.texture = HudPaintingVocab.texture(path) if path != "" else null


## The ladder as its rungs' pictures in a row, each with its name, how it stands and its press under it.
func _fill_improve(root: Control, data: Dictionary, width: float) -> void:
	var card: Dictionary = data.get("card", {})
	_title(root, String(data["title"]))
	# The spinner says `Build up to` or `Improve to` where there is one; the title would say it twice.
	(root.get_node("Title") as Control).visible = card.is_empty()
	# `Stop building` stands beside the picked stop's name, on the heading's own line.
	var heading := _part(root, "Heading", func() -> Control:
		var made := HBoxContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("separation", J.ROW_GAP)
		return made) as HBoxContainer
	var spinner := _part(heading, "Rung", func() -> Control:
		var made := RungSpinner.new()
		made.reported.connect(func(action: Dictionary) -> void: action_requested.emit(action, made))
		return made) as RungSpinner
	spinner.visible = not card.is_empty()
	if not card.is_empty():
		spinner.show_card(card)
	var rows: Array = data["rows"]
	# What was ordered is stopped by a word by the heading, never by the press that ordered it.
	var raised := rows.filter(func(entry: Dictionary) -> bool: return bool(entry.get("building", false)))
	var stop := _part(heading, "StopBuilding", func() -> Control:
		var made := _link(LookStyle.LINK_SIZE)
		made.size_flags_vertical = Control.SIZE_SHRINK_END
		return made) as Button
	stop.visible = not raised.is_empty()
	stop.text = J.STOP_BUILDING
	stop.tooltip_text = "" if raised.is_empty() else String(raised[0]["tooltip"])
	stop.set_meta(ACTION_META, {} if raised.is_empty() else JobModel.row_action(raised[0]))
	if not card.is_empty():
		# The spinner's stop, and beside it whatever is being raised while another stop is looked at.
		var shown := String(card["key"])
		rows = [card["row"]] + (data["rows"] as Array).filter(func(entry: Dictionary) -> bool:
			return bool(entry.get("building", false)) and RungStops.key_of(entry) != shown)
	var box := _part(root, "Rows", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", J.ROW_GAP)
		made.add_theme_constant_override("v_separation", J.SECTION_GAP)
		return made) as HFlowContainer
	_trim(box, rows.size())
	var wide := clampf(floorf((width - J.ROW_GAP * (rows.size() - 1)) / maxi(rows.size(), 1)),
		J.RUNG_NARROWEST, J.RUNG_WIDEST)
	var pays := rows.any(func(entry: Dictionary) -> bool: return String(entry["pays"]) != "")
	for index in rows.size():
		if index >= box.get_child_count():
			var line := _stack(0)
			line.name = "Line"
			var picture := ObjectPicture.new()
			picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			line.add_child(picture)
			for i in 2:
				line.add_child(_rung_words(LookStyle.SIDE_SIZE))
			# The cost, and under it what else the rung asks.
			var cost := _stack(0)
			cost.name = "Cost"
			cost.add_child(_rung_words(LookStyle.SIDE_SIZE))
			line.add_child(cost)
			# The press, and beside it why it is shut on a rung already ordered.
			var pressing := HBoxContainer.new()
			pressing.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pressing.alignment = BoxContainer.ALIGNMENT_CENTER
			pressing.add_theme_constant_override("separation", J.ROW_GAP)
			var press := _link(LookStyle.LINK_SIZE)
			pressing.add_child(press)
			var reason := _rung_words(LookStyle.NOTE_SIZE)
			reason.autowrap_mode = TextServer.AUTOWRAP_OFF
			pressing.add_child(reason)
			line.add_child(pressing)
			box.add_child(line)
		var row: Dictionary = rows[index]
		var line := box.get_child(index) as Control
		line.custom_minimum_size.x = wide
		_mark_meta(line, HudWorkVocab.RUNG_TRACK_RUNG_META, row.get("rung", ""), row.has("rung"))
		_mark_meta(line, HudWorkVocab.RUNG_TRACK_STATE_META, row.get("state", ""), row.has("state"))
		var art := String(row.get("art", JobParts.rung_art(row)))
		var picture := line.get_child(0) as ObjectPicture
		picture.visible = art != ""
		if art != "":
			var tall := minf(J.RUNG_ART, wide * J.RUNG_ART / ObjectPicture.width_for(art, J.RUNG_ART, INF))
			picture.custom_minimum_size = Vector2(ObjectPicture.width_for(art, tall, wide), J.RUNG_ART)
			picture.size = picture.custom_minimum_size
			picture.show_art(art, picture.size)
		# A rung that cannot be built here stands dim.
		var shut := String(row["word"]) == "" and not bool(row["current"]) and not bool(row.get("building", false)) \
			and String(row["cost"]) != J.DONE_WORD
		picture.modulate.a = J.RUNG_DIM_ALPHA if shut else 1.0
		var tip := String(row["tooltip"])
		var cost := line.get_child(3) as VBoxContainer
		var asides: Array = row["asides"]
		_trim(cost, asides.size() + 1)
		var cells := [line.get_child(1), line.get_child(2), cost.get_child(0)]
		var words := [String(row["name"]), String(row["pays"]), String(row["cost"])]
		(line.get_child(2) as Control).visible = pays and String(row["pays"]) != ""
		for i in cells.size():
			var cell := cells[i] as Label
			cell.text = words[i]
			cell.tooltip_text = tip
			cell.add_theme_color_override("font_color", LookStyle.QUIET if shut or i > 0 else LookStyle.INK)
		for i in asides.size():
			if i + 1 >= cost.get_child_count():
				cost.add_child(_rung_words(LookStyle.NOTE_SIZE))
			var aside := cost.get_child(i + 1) as Label
			aside.text = String(asides[i]["text"])
			# On the spinner's card the shut press says this itself.
			aside.visible = card.is_empty() or index > 0 or not bool(asides[i].get("press", false))
			# A line said where the press would be is as tall as the press, so neither moves the ladder.
			aside.custom_minimum_size.y = LookStyle.HIT_HEIGHT if bool(asides[i].get("press", false)) else 0.0
			aside.add_theme_color_override("font_color",
				LookStyle.DANGER if bool(asides[i]["warn"]) else LookStyle.QUIET)
		var button := line.get_child(4).get_child(0) as Button
		var open := String(row["word"]) != ""
		# The spinner names the stop, and its press is there even while it is refused.
		var stepped: bool = not card.is_empty() and index == 0
		(line.get_child(1) as Control).visible = not stepped
		button.visible = open or stepped
		button.disabled = not open
		button.text = String(row["word"])
		if stepped:
			button.text = String(card["press"]["word"])
			for entry: Dictionary in asides:
				if bool(entry.get("press", false)):
					button.text = String(entry["text"])
		button.tooltip_text = tip
		button.set_meta(ACTION_META, JobModel.row_action(row) if open else {})
		var raising := bool(row.get("building", false))
		var why := line.get_child(4).get_child(1) as Label
		why.visible = raising
		if raising:
			button.visible = true
			button.disabled = true
			button.text = J.IMPROVE_GO
			button.set_meta(ACTION_META, {})
			why.text = String(card["press"]["reason"]) if stepped else J.ORDERED_BUILT
		elif stepped and (card["press"] as Dictionary).has("starts"):
			why.visible = true
			why.text = String(card["press"]["starts"])
	var foot := _part(root, "Foot", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	foot.text = "\n".join(PackedStringArray([String(card.get("also", "")), String(data.get("foot", ""))].filter(
		func(line: String) -> bool: return line != "")))
	foot.visible = foot.text != ""
	foot.tooltip_text = String(card.get("also_tip", ""))
	foot.mouse_filter = Control.MOUSE_FILTER_PASS


func _rung_words(size_px: int) -> Label:
	var cell := _wrapped(LookStyle.text(size_px)) as Label
	cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	return cell


static func _improve_cell(width: float) -> Label:
	var cell := LookStyle.text(LookStyle.SIDE_SIZE)
	cell.custom_minimum_size.x = width
	cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	return cell


func _fill_kit(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.KIT_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			made.custom_minimum_size.y = J.KIT_ROW
			var choices := LookStyle.choices()
			choices.custom_minimum_size.x = J.KIT_NAME_WIDTH
			# The underline sits under the name, at the top beside the first item.
			choices.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			made.add_child(choices)
			# Items wrap under one another where the column is narrow.
			var flow := HFlowContainer.new()
			flow.name = "Items"
			flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			flow.mouse_filter = Control.MOUSE_FILTER_PASS
			flow.add_theme_constant_override("h_separation", J.ROW_GAP * 2)
			flow.add_theme_constant_override("v_separation", J.ROW_GAP)
			made.add_child(flow)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		(line.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"enabled": row["enabled"], "meta": row["action"], "tooltip": row["tooltip"],
			# A kit that cannot work this herd says why where it cannot be picked.
			"reason": row["tooltip"]}])
		var items: Array = row["items"]
		var holder := line.get_child(1) as HFlowContainer
		_trim(holder, items.size())
		for i in items.size():
			if i >= holder.get_child_count():
				var item := _stack(2)
				item.custom_minimum_size.x = J.ITEM_WIDTH
				var item_words := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
				# As tall as the kit's name beside it, so the two read on one line.
				item_words.custom_minimum_size.y = LookStyle.HIT_HEIGHT
				item_words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				item.add_child(item_words)
				item.add_child(LookStyle.bar(0.0, 1.0))
				holder.add_child(item)
			var short: bool = int(items[i]["held"]) < int(items[i]["crew"])
			var words := holder.get_child(i).get_child(0) as Label
			words.text = String(items[i]["text"])
			words.add_theme_color_override("font_color", LookStyle.DANGER if short else LookStyle.QUIET)
			(holder.get_child(i).get_child(1) as LookStyle.LookBar).set_values(float(items[i]["held"]),
				float(items[i]["crew"]), LookStyle.BAR_NO_MARK,
				LookStyle.Tone.DANGER if short else LookStyle.Tone.INK)
	var short_line := _part(root, "Short", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	short_line.text = String(data["short"])
	short_line.add_theme_color_override("font_color",
		LookStyle.DANGER if bool(data.get("blocked", false)) else LookStyle.QUIET)
	short_line.visible = short_line.text != ""


func _fill_who(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			var choices := LookStyle.choices()
			choices.custom_minimum_size.x = J.KIT_NAME_WIDTH
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			made.add_child(choices)
			for i in 2:
				var cell := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
				cell.custom_minimum_size.x = J.WHO_CELL_WIDTH
				cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				made.add_child(cell)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		(line.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"meta": row["action"]}])
		(line.get_child(1) as Label).text = String(row["idle"])
		(line.get_child(2) as Label).text = String(row["distance"])


## A line a plant: its name (on, or the chosen crop, underlined), its share, what it gives and its price.
func _fill_plants(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			# The plant's name with what it gives under it, then its share and price.
			var made := _row("Line", J.ROW_GAP * 2)
			var picture := ObjectPicture.new()
			picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			made.add_child(picture)
			var what := _stack(0)
			what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var choices := LookStyle.choices()
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			what.add_child(choices)
			what.add_child(_wrapped(_improve_cell(0.0)))
			made.add_child(what)
			for width in [J.CROP_SHARE_WIDTH, 0.0]:
				var cell := _improve_cell(width)
				cell.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
				made.add_child(cell)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var art := HudObjectVocab.plant(String(row["species"]))
		var picture := line.get_child(0) as ObjectPicture
		picture.custom_minimum_size = Vector2(J.PLANT_ART, J.PLANT_ART)
		picture.size = picture.custom_minimum_size
		picture.show_art(art, picture.size)
		var what := line.get_child(1)
		(what.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"enabled": row["enabled"], "meta": row["action"], "reason": row["reason"]}])
		var gives := what.get_child(1) as Label
		gives.text = String(row["gives"])
		gives.add_theme_color_override("font_color", LookStyle.QUIET if bool(row["quiet"]) else LookStyle.INK)
		# The share and price stand on the name's own line.
		for cell: Label in [line.get_child(2), line.get_child(3)]:
			cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			cell.custom_minimum_size.y = (what.get_child(0) as Control).get_combined_minimum_size().y
		(line.get_child(2) as Label).text = String(row["share"])
		var price := line.get_child(3) as Label
		price.text = String(row["price"])
		price.custom_minimum_size.x = J.CROP_PRICE_WIDTH if rows.any(func(entry: Dictionary) -> bool:
			return String(entry["price"]) != "") else 0.0
	var note := _part(root, "Note", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	note.text = String(data["note"])
	note.visible = note.text != ""


## A row a place: its name (a link to that place's job), what it is, its hands, what is left standing
## and what it brings.
func _fill_places(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]), String(data["sum"]))
	var sum := root.get_node("Title").get_child(0) as Label
	sum.tooltip_text = String(data["sum_tip"])
	sum.mouse_filter = Control.MOUSE_FILTER_PASS if sum.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
	var rows: Array = data["rows"]
	var heads := _part(root, "Heads", func() -> Control: return _place_line(true)) as HBoxContainer
	heads.visible = not rows.is_empty()
	# One kind of place says nothing in a column of kinds.
	var kinds := rows.any(func(row: Dictionary) -> bool: return String(row["rung"]) != "")
	(heads.get_child(1) as Control).visible = kinds
	for index in 3:
		(heads.get_child(index + 2) as Label).text = String(data["heads"][index])
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			box.add_child(_place_line(false))
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var link := line.get_child(0).get_child(0) as LookStyle.LookLink
		var action: Dictionary = row["action"]
		link.text = String(row["name"])
		link.tooltip_text = link.text
		var art := String(row.get("art", ""))
		link.icon = HudObjectVocab.texture(art) if art != "" else null
		link.expand_icon = link.icon != null
		link.add_theme_constant_override("icon_max_width", J.PLACE_ART)
		link.custom_minimum_size.y = J.PLACE_ART if link.icon != null else 0
		link.disabled = action.is_empty()
		link.plain = action.is_empty()
		link.set_meta(ACTION_META, action)
		var font := link.get_theme_font("font")
		link.custom_minimum_size.x = 1.0
		link.size_flags_stretch_ratio = ceilf(font.get_string_size(link.text, HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, link.get_theme_font_size("font_size")).x)
		var yours := line.get_child(0).get_child(1) as Label
		yours.text = String(row["aside"])
		yours.visible = yours.text != ""
		var words := [String(row["rung"]), String(row["hands"]), String(row["left"]), String(row["take"])]
		for i in words.size():
			(line.get_child(i + 1) as Label).text = words[i]
		(line.get_child(1) as Control).visible = kinds
	var none := _part(root, "None", func() -> Control:
		return LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)) as Label
	none.text = String(data.get("none", ""))
	none.visible = rows.is_empty()
	var fold: Dictionary = data["fold"]
	var more := _part(root, "Fold", func() -> Control:
		var made := _link(LookStyle.SIDE_SIZE)
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return made) as Button
	more.visible = not fold.is_empty()
	more.text = String(fold.get("word", ""))
	more.set_meta(ACTION_META, fold.get("action", {}))


func _place_line(head: bool) -> HBoxContainer:
	var line := _row("Line", J.ROW_GAP)
	# The name has the cell's whole width, with where it is under it.
	var name_cell: BoxContainer = _row("Name", J.ROW_GAP) if head else _stack(0)
	name_cell.alignment = BoxContainer.ALIGNMENT_CENTER
	name_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if head:
		line.add_child(name_cell)
	else:
		line.custom_minimum_size.y = J.IMPROVE_ROW
		var link := _link(LookStyle.SIDE_SIZE) as LookStyle.LookLink
		link.alignment = HORIZONTAL_ALIGNMENT_LEFT
		link.clip_text = true
		link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_cell.add_child(link)
		var yours := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
		yours.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		name_cell.add_child(yours)
		line.add_child(name_cell)
	for width: float in [J.KIND_RUNG_WIDTH, J.KIND_HANDS_CELL, J.KIND_LEFT_CELL, J.KIND_TAKE_CELL]:
		var cell := LookStyle.text(LookStyle.NOTE_SIZE if head else LookStyle.SIDE_SIZE,
			LookStyle.Tone.QUIET if head else LookStyle.Tone.INK)
		cell.custom_minimum_size.x = width
		cell.clip_text = true
		cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		if line.get_child_count() > 1:
			cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		line.add_child(cell)
	return line


## The goal: its bar, `− 5,000 +` and what is held.
func _fill_keep(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), String(data["has"]))
	var bar := _part(root, "Bar", func() -> Control: return LookStyle.bar(0.0, 1.0)) as LookStyle.LookBar
	var shown: Dictionary = data["bar"]
	bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), LookStyle.BAR_MARK_SIZE.y)
	bar.mark_ink = LookStyle.GOLD
	bar.set_values(float(shown["value"]), float(shown["max"]), float(shown["mark"]), shown["tone"])
	var stepper := _part(root, "Stepper", func() -> Control:
		var made := LookStyle.stepper()
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		made.lower_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		return made) as LookStyle.LookStepper
	var press: Dictionary = data["stepper"]
	stepper.set_value(String(data["figure"]))
	stepper.lower_button.visible = not press.is_empty()
	stepper.raise_button.visible = not press.is_empty()
	stepper.set_meta(ACTION_META, press.get("action", {}))
	if not press.is_empty():
		stepper.set_bounds(bool(press["can_lower"]), bool(press["can_raise"]))
		StepControl.bind(stepper.lower_button, stepper.raise_button, {"key": press["key"], "value": press["value"],
			"least": press["least"], "shows": stepper.value_label, "format": press["format"],
			"stepped": func(amount: float) -> void: _step_goal(stepper, amount)})


func _step_goal(stepper: LookStyle.LookStepper, amount: float) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META) as Dictionary).duplicate()
	if action.is_empty():
		return
	action["direction"] = int(amount)
	action_requested.emit(action, stepper)


func _fill_order_priority(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var choices := _part(root, "Choices", func() -> Control:
		var made := LookStyle.choices()
		made.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, made))
		return made) as LookStyle.LookChoices
	choices.set_words(data["choices"])


## What the order's take goes to: a sentence, or a line a penned herd with how much pasture feeds it.
func _fill_eats(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]))
	var words := _part(root, "Words", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	words.text = String(data["words"])
	words.visible = words.text != ""
	var pens: Array = data["pens"]
	var box := _part(root, "Pens", func() -> Control: return _stack(J.ROW_GAP * 2)) as VBoxContainer
	_trim(box, pens.size())
	for index in pens.size():
		if index >= box.get_child_count():
			var made := _stack(J.ROW_GAP)
			var head := _row("Head", J.ROW_GAP)
			var name_label := LookStyle.text(LookStyle.SIDE_SIZE)
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name_label.clip_text = true
			head.add_child(name_label)
			head.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
			made.add_child(head)
			var bar := LookStyle.bar(0.0, 1.0)
			bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			made.add_child(bar)
			box.add_child(made)
		var pen: Dictionary = pens[index]
		var line := box.get_child(index)
		(line.get_child(0).get_child(0) as Label).text = String(pen["name"])
		(line.get_child(0).get_child(1) as Label).text = String(pen["hay"])
		var bar := line.get_child(1) as LookStyle.LookBar
		bar.custom_minimum_size.x = minf(J.CHART_SIZE.x, width)
		bar.set_values(float(pen["pasture"]), 1.0, LookStyle.BAR_NO_MARK, LookStyle.Tone.INK)
		bar.tooltip_text = String(pen["tooltip"])
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var key := _part(root, "Key", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	key.text = String(data["key"])
	key.visible = key.text != ""


## What grows here: each plant's picture over its name and share.
func _fill_plant_pictures(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var words := _part(root, "Words", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	words.text = String(data.get("words", ""))
	words.visible = words.text != ""
	var plants: Array = data["pens"]
	var box := _part(root, "Plants", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", J.ROW_GAP * 2)
		made.add_theme_constant_override("v_separation", J.ROW_GAP)
		return made) as HFlowContainer
	_trim(box, plants.size())
	for index in plants.size():
		if index >= box.get_child_count():
			var made := _stack(0)
			made.custom_minimum_size.x = J.ABOUT_PLANT_WIDTH
			var picture := ObjectPicture.new()
			picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			made.add_child(picture)
			made.add_child(_rung_words(LookStyle.SIDE_SIZE))
			made.add_child(_rung_words(LookStyle.SIDE_SIZE))
			box.add_child(made)
		var plant: Dictionary = plants[index]
		var line := box.get_child(index)
		_show_picture(line.get_child(0) as ObjectPicture, String(plant["art"]), J.ABOUT_PLANT_ART)
		(line.get_child(1) as Label).text = String(plant["name"])
		var share := line.get_child(2) as Label
		share.text = String(plant["hay"])
		share.add_theme_color_override("font_color", LookStyle.QUIET)
		share.tooltip_text = String(plant["tooltip"])


## A row a good: its mark and name, how much the store holds, the bar with the goal's mark on it, and
## the goal with its `− +` and clear.
func _fill_goods(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]))
	var hint := _part(root, "Hint", func() -> Control: return _wrapped(LookStyle.text(LookStyle.NOTE_SIZE))) as Label
	hint.text = String(data["hint"])
	hint.visible = hint.text != ""
	hint.set_meta("store_goal_hint", data["hint_led"])
	hint.add_theme_color_override("font_color", LookStyle.QUIET if bool(data["hint_led"]) else LookStyle.DANGER)
	var kept := _part(root, "Sheltered", func() -> Control:
		return _wrapped(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	kept.text = String(data["sheltered"])
	kept.visible = kept.text != ""
	kept.tooltip_text = String(data["sheltered_tip"])
	kept.mouse_filter = Control.MOUSE_FILTER_PASS
	if kept.visible:
		kept.set_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META, kept.text)
	elif kept.has_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META):
		kept.remove_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META)
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			box.add_child(_goods_line())
		_set_goods_line(box.get_child(index), rows[index], width)


func _goods_line() -> HBoxContainer:
	var line := _row("Good", J.ROW_GAP)
	line.custom_minimum_size.y = J.GOODS_ROW
	var mark := ObjectPicture.new()
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(mark)
	var name_label := _improve_cell(J.GOODS_NAME_WIDTH)
	name_label.clip_text = true
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	var bar := LookStyle.bar(0.0, 1.0)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mark_ink = LookStyle.GOLD
	line.add_child(bar)
	var count := _improve_cell(J.GOODS_COUNT_WIDTH)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(count)
	var stepper := LookStyle.stepper()
	stepper.value_label.custom_minimum_size.x = J.GOODS_GOAL_WIDTH
	line.add_child(stepper)
	var clear := _link(LookStyle.LINK_SIZE)
	clear.text = HudStoresVocab.GOAL_ANY
	clear.tooltip_text = HudStoresVocab.STORE_SHEET_ANY_TIP
	clear.custom_minimum_size.x = J.GOODS_CLEAR_WIDTH
	line.add_child(clear)
	return line


func _set_goods_line(line: HBoxContainer, row: Dictionary, width: float) -> void:
	var good := String(row["good"])
	line.set_meta("store_goal_row", good)
	var mark := line.get_child(0) as ObjectPicture
	mark.custom_minimum_size = Vector2(J.GOODS_ART, J.GOODS_ART)
	mark.size = mark.custom_minimum_size
	mark.show_art(HudObjectVocab.goods(good), mark.size)
	var name_label := line.get_child(1) as Label
	name_label.text = String(row["name"])
	name_label.tooltip_text = String(row["name"])
	# A narrow column gives up the bar's and the name's room before the goal's.
	var narrow := width < J.COLUMN_WIDTH
	name_label.custom_minimum_size.x = 0.0 if narrow else J.GOODS_NAME_WIDTH
	var bar := line.get_child(2) as LookStyle.LookBar
	bar.custom_minimum_size = Vector2(J.GOODS_BAR_WIDTH * (0.5 if narrow else 1.0), LookStyle.BAR_MARK_SIZE.y)
	bar.set_values(float(row["held"]), float(row["max"]),
		float(row["goal"]) if int(row["goal"]) >= 0 and String(row["face"]) != "" else LookStyle.BAR_NO_MARK,
		LookStyle.Tone.INK)
	(line.get_child(3) as Label).text = String(row["count"])
	var stepper := line.get_child(4) as LookStyle.LookStepper
	var control := String(row["control"])
	var steps := control == J.GOAL_STEPPER
	stepper.visible = control != ""
	stepper.lower_button.visible = steps
	stepper.raise_button.visible = steps
	stepper.set_value(String(row["face"]))
	stepper.value_label.set_meta("store_goal_value", String(row["face"]))
	_mark_meta(stepper.lower_button, "store_goal_less", good, steps)
	_mark_meta(stepper.raise_button, "store_goal_more", good, steps)
	if steps:
		stepper.set_bounds(int(row["goal"]) != 0, true)
		for button: Button in [stepper.lower_button, stepper.raise_button]:
			button.set_meta(ACTION_META, JobModel.action(J.OP_STORE_GOAL,
				{"good": good, "goal": row["goal"], "held": row["held"]}))
		var held := int(row["held"])
		# From Any, `−` keeps the good out and `+` starts from what is held.
		StepControl.bind(stepper.lower_button, stepper.raise_button, {
			"key": "storegoal:%s:%s" % [_subject_key(), good], "value": row["goal"], "shows": stepper.value_label,
			"format": func(shown: float) -> String: return HudStoresVocab.goal_words(int(shown)),
			"next": func(goal: float, amount: float) -> float:
				return JobModelStore.stepped_goal(int(goal), held, int(amount)) if not is_zero_approx(amount) else goal,
			"stepped": func(amount: float) -> void:
				_press_goal(stepper.raise_button if amount > 0.0 else stepper.lower_button, amount)})
	var clear := line.get_child(5) as Button
	# Its room is kept, so the rows' steppers stand in one column.
	clear.modulate.a = 1.0 if bool(row["clear"]) else 0.0
	clear.disabled = not bool(row["clear"])
	clear.mouse_filter = Control.MOUSE_FILTER_STOP if bool(row["clear"]) else Control.MOUSE_FILTER_IGNORE
	clear.visible = control == J.GOAL_STEPPER
	_mark_meta(clear, "store_goal_any", good, bool(row["clear"]))
	clear.set_meta(ACTION_META, JobModel.action(J.OP_STORE_GOAL, {"good": good, "clear": true}))
	_mark_meta(line, HudStoresVocab.STORE_SHEET_DIM_META, true, bool(row["dim"]))
	# The mark, name and count of a good the store has none of are dimmed; never the presses.
	for part: CanvasItem in [mark, name_label, line.get_child(3)]:
		part.modulate.a = J.GOODS_DIM_ALPHA if bool(row["dim"]) else 1.0


static func _mark_meta(node: Node, meta: StringName, value: Variant, on: bool) -> void:
	if on:
		node.set_meta(meta, value)
	elif node.has_meta(meta):
		node.remove_meta(meta)


func _press_goal(button: Button, amount: float) -> void:
	var action: Dictionary = (button.get_meta(ACTION_META) as Dictionary).duplicate()
	action["direction"] = int(amount)
	action_requested.emit(action, button)


## One panel column written out: its name (a link where the column opens something), the figure and what
## stands beside it, the bar, the note, every line of its hover, and its links.
func _fill_column(root: Control, data: Dictionary, width: float) -> void:
	var art := String(data.get("art", ""))
	root.tooltip_text = String(data.get("tooltip", ""))
	root.mouse_filter = Control.MOUSE_FILTER_PASS if root.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
	var across := _part(root, "Across", func() -> Control: return _row("Across", J.ROW_GAP * 2)) as HBoxContainer
	var picture := _part(across, "Picture", func() -> Control:
		var made := ObjectPicture.new()
		made.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		return made) as ObjectPicture
	_show_picture(picture, art, J.ABOUT_ART, bool(data.get("dim", false)))
	var text := _part(across, "Text", func() -> Control: return _stack(0)) as VBoxContainer
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if art != "":
		width -= picture.custom_minimum_size.x + J.ROW_GAP * 2
	var head := _part(text, "Head", func() -> Control:
		var made := _link(J.TITLE_FONT) as LookStyle.LookLink
		made.add_theme_font_override("font", LookStyle.heading_font())
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		made.alignment = HORIZONTAL_ALIGNMENT_LEFT
		return made) as LookStyle.LookLink
	var action: Dictionary = data["action"]
	head.text = String(data["title"])
	head.set_meta(ACTION_META, action)
	head.disabled = action.is_empty()
	head.plain = action.is_empty()
	head.mouse_default_cursor_shape = Control.CURSOR_ARROW if action.is_empty() else Control.CURSOR_POINTING_HAND
	head.add_theme_color_override("font_disabled_color", LookStyle.INK)
	var figure := _part(text, "Figure", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", J.ROW_GAP)
		made.add_child(LookStyle.figure())
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		return made)
	var number := figure.get_child(0) as Label
	number.text = String(data["figure"])
	number.visible = number.text != ""
	number.add_theme_color_override("font_color", LookStyle.color_of(data["figure_tone"]))
	var side := figure.get_child(1) as Label
	side.text = String(data["words"])
	side.add_theme_color_override("font_color", LookStyle.DANGER if data["side_tone"] == LookStyle.Tone.DANGER
		else LookStyle.QUIET)
	side.size_flags_vertical = Control.SIZE_SHRINK_END
	figure.visible = number.text != "" or side.text != ""
	var bar := _part(text, "Bar", func() -> Control:
		var made := LookStyle.bar(0.0, 1.0)
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return made) as LookStyle.LookBar
	var shown: Dictionary = data["bar"]
	bar.visible = not shown.is_empty()
	if not shown.is_empty():
		bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), LookStyle.BAR_MARK_SIZE.y)
		bar.set_values(float(shown["value"]), float(shown["max"]), float(shown["mark"]), shown["tone"])
	var note := _part(text, "Note", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	note.text = String(data["note"])
	note.visible = note.text != ""
	note.add_theme_color_override("font_color", LookStyle.color_of(data["note_tone"]))
	# A thing with a picture says the rest of itself on one line.
	var lines: Array = data["lines"]
	if art != "" and not lines.is_empty():
		lines = [J.ABOUT_JOIN.join(PackedStringArray(lines))]
	var box := _part(text, "Lines", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, lines.size())
	for index in lines.size():
		if index >= box.get_child_count():
			box.add_child(_wrapped(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)))
		(box.get_child(index) as Label).text = String(lines[index])
	var links := _part(text, "Links", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", V.VERB_GAP)
		return made) as HFlowContainer
	_patch_links(links, data["links"], LookStyle.LINK_SIZE, "word")


static func _show_picture(picture: ObjectPicture, art: String, tall: float, dim: bool = false) -> void:
	picture.visible = art != ""
	if art == "":
		return
	picture.custom_minimum_size = Vector2(ObjectPicture.width_for(art, tall, tall * 2.0), tall)
	picture.size = picture.custom_minimum_size
	picture.show_art(art, picture.size)
	picture.modulate.a = J.RUNG_DIM_ALPHA if dim else 1.0


## `name  value` rows; a row that opens something has its name as the link.
func _fill_facts(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, rows.size())
	# The names stand in one column, past the widest picture's real width.
	var column := 0.0
	for row: Dictionary in rows:
		if String(row.get("art", "")) != "":
			column = maxf(column, ObjectPicture.width_for(String(row["art"]), J.ABOUT_HERE_ART,
				J.ABOUT_HERE_ART * 2.0))
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			var picture := ObjectPicture.new()
			picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			made.add_child(picture)
			var link := _link(LookStyle.SIDE_SIZE) as LookStyle.LookLink
			link.custom_minimum_size.x = J.KIT_NAME_WIDTH
			link.alignment = HORIZONTAL_ALIGNMENT_LEFT
			link.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			made.add_child(link)
			var name_label := _wrapped(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
			name_label.size_flags_horizontal = Control.SIZE_FILL
			name_label.custom_minimum_size.x = J.KIT_NAME_WIDTH
			name_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			made.add_child(name_label)
			var value := _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))
			value.mouse_filter = Control.MOUSE_FILTER_PASS
			made.add_child(value)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var mark := line.get_child(0) as ObjectPicture
		_show_picture(mark, String(row.get("art", "")), J.ABOUT_HERE_ART)
		# Where other rows have pictures, one without keeps its place.
		mark.visible = column > 0.0
		mark.custom_minimum_size = Vector2(column, J.ABOUT_HERE_ART if mark.visible
			and String(row.get("art", "")) != "" else 0.0)
		var action: Dictionary = row["action"]
		var link := line.get_child(1) as Button
		link.visible = not action.is_empty()
		link.text = String(row["name"])
		link.set_meta(ACTION_META, action)
		var name_label := line.get_child(2) as Label
		name_label.visible = action.is_empty() and String(row["name"]) != ""
		name_label.text = String(row["name"])
		var value := line.get_child(3) as Label
		value.text = String(row["value"])
		value.tooltip_text = String(row["tooltip"])
		value.add_theme_color_override("font_color", LookStyle.color_of(row["tone"]))


## The next turns' takes as bars, the first and the changes labelled.
class TurnBars:
	extends Control

	var _values: Array = []

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_values(values: Array) -> void:
		_values = values.duplicate()
		queue_redraw()

	func values() -> Array:
		return _values

	func _draw() -> void:
		var count := _values.size()
		if count == 0:
			return
		var top := 0.0
		for value: float in _values:
			top = maxf(top, value)
		var font := LookStyle.strong_font()
		var pitch := (size.x + J.BAR_GAP) / float(maxi(count, 1))
		var foot := size.y - J.BAR_LABEL_ROW
		var height := foot - J.BAR_LABEL_ROW
		var last_labelled := ""
		var last_x := -INF
		for i in count:
			var value: float = _values[i]
			var tall := height * value / top if top > 0.0 else 0.0
			var x := pitch * i
			draw_rect(Rect2(x, foot - tall, maxf(pitch - J.BAR_GAP, 1.0), tall), LookStyle.STRAW)
			var text := DetailFormat.format_trimmed(value, 1)
			var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
			if (i == 0 or i == count - 1 or text != last_labelled) and x >= last_x + J.BAR_GAP * 2.0:
				var at := clampf(x, 0.0, maxf(size.x - wide, 0.0))
				draw_string(font, Vector2(at, foot - tall - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
					LookStyle.NOTE_SIZE, LookStyle.INK)
				last_x = at + wide
				last_labelled = text
			if i == 0 or (i + 1) % 5 == 0:
				var axis := J.NEXT_AXIS if i == 0 else str(i + 1)
				var axis_wide := font.get_string_size(axis, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
				draw_string(LookStyle.text_font(), Vector2(clampf(x, 0.0, size.x - axis_wide), size.y - 4.0), axis,
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE, LookStyle.QUIET)


## Stone left: the part in reach solid, the rest dim, of the whole the ground first held.
class LeftBar:
	extends Control

	var _stock := 0.0
	var _reach := 0.0
	var _capacity := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_values(stock: float, reachable: float, capacity: float) -> void:
		_stock = stock
		_reach = reachable
		_capacity = capacity
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), LookStyle.TRACK)
		if _capacity <= 0.0:
			return
		draw_rect(Rect2(0.0, 0.0, size.x * clampf(_stock / _capacity, 0.0, 1.0), size.y),
			Color(LookStyle.STRAW, 0.45))
		draw_rect(Rect2(0.0, 0.0, size.x * clampf(_reach / _capacity, 0.0, 1.0), size.y), LookStyle.STRAW)
