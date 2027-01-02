class_name EventLogView
extends ListingView

## **Draws `EventLogModel`**: the filters, the turns' lines paged at the left, the chosen line at the right.

signal level_stepped(direction: int)
signal channel_toggled(channel: String)
signal ward_stepped(direction: int)
signal lines_stepped(direction: int)
signal picked(key: String)
signal link_pressed(link: EventLinks.Link)
signal show_place(tile: Vector2i)
signal detail_paged(page: int)

const V = preload("res://src/scripts/ui/hud/hud_event_log_vocab.gd")
## Marks a line with its key.
const LINE_META := &"event_line"

## `{level: word, channels: {id: on}, ward: word, lines: int}`, what the controls read.
var _controls: Dictionary = {}
var model: EventLogModel = null
var _detail_page := 0
var _detail_pages := 1
## Turn to the page the chosen line is on, once.
var _follow := false


func _init() -> void:
	super()
	name = "EventLogView"


func forget() -> void:
	model = null
	_page = 0
	_detail_page = 0


func show_model(next: EventLogModel, controls: Dictionary, page_wanted: int, detail_page: int) -> void:
	model = next
	_controls = controls
	_page = page_wanted
	_detail_page = detail_page
	redraw()


func follow_chosen() -> void:
	_follow = true


func detail_pages() -> int:
	return _detail_pages


func detail_page() -> int:
	return _detail_page


func _draw_body(into: Control) -> void:
	if model == null:
		return
	var area := body()
	draw_heading(into, V.TITLE, "")
	var top := _draw_controls(into, area) + V.UNDER_CONTROLS
	var left := floorf(area.size.x * V.LIST_SHARE)
	_draw_turns(into, Rect2(area.position.x, top, left, area.end.y - top))
	var x := area.position.x + left + V.COLUMN_GAP
	_draw_detail(into, Rect2(x, top, area.end.x - x, area.end.y - top))


# ---- the filters --------------------------------------------------------------------------------------

## The controls in a row that wraps; answers where the last row ends.
func _draw_controls(into: Control, area: Rect2) -> float:
	var parts: Array[Control] = []
	var show := FormParts.line(LookStyle.PICK_GAP)
	show.name = "Show"
	show.add_child(FormParts.words(V.SHOW))
	show.add_child(_pick(String(_controls["level"]), HudEventVocab.DETAIL_FLOOR_LABELS.values(),
		func(direction: int) -> void: level_stepped.emit(direction)))
	parts.append(show)
	var channels := FormParts.line(J.ROW_GAP * 2)
	channels.name = "Channels"
	for channel: String in HudEventVocab.CHANNEL_ORDER:
		var on := bool(_controls["channels"][channel])
		var word := LookStyle.link(String(HudEventVocab.CHANNEL_LABELS[channel]),
			func() -> void: channel_toggled.emit(channel), LookStyle.NAME_SIZE)
		word.name = "Channel_%s" % channel
		word.marked = on
		word.plain = not on
		word.focus_mode = Control.FOCUS_NONE
		for colour in ["font_color", "font_hover_color", "font_pressed_color"]:
			word.add_theme_color_override(colour, LookStyle.INK if on else LookStyle.OFF)
		channels.add_child(word)
	parts.append(channels)
	var ward := _pick(String(_controls["ward"]), _controls["wards"],
		func(direction: int) -> void: ward_stepped.emit(direction))
	ward.name = "Ward"
	parts.append(ward)
	var lines := FormParts.line(LookStyle.PICK_GAP)
	lines.name = "MapLines"
	lines.add_child(FormParts.words(V.ON_MAP))
	lines.add_child(_pick(str(_controls["lines"]), ["0"],
		func(direction: int) -> void: lines_stepped.emit(direction)))
	parts.append(lines)
	var at := Vector2(area.position.x, area.position.y + V.CONTROLS_Y)
	for part: Control in parts:
		into.add_child(part)
		var wide := part.get_combined_minimum_size()
		if at.x + wide.x > area.end.x and at.x > area.position.x:
			at = Vector2(area.position.x, at.y + V.CONTROLS_ROW)
		part.position = at
		at.x += wide.x + V.CONTROLS_GAP
	return at.y + V.CONTROLS_ROW


## `‹ word ›`, as wide as the widest of `choices` so its arrows stand still. The word steps too.
func _pick(word: String, choices: Array, on_step: Callable) -> LookStyle.LookPick:
	var pick := LookStyle.pick(LookStyle.NAME_SIZE)
	pick.set_pick(word, true, true)
	var font := pick.name_button.get_theme_font("font")
	var widest := 0.0
	for choice: String in choices:
		widest = maxf(widest, font.get_string_size(choice, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x)
	pick.name_button.custom_minimum_size.x = ceilf(widest)
	pick.name_button.plain = true
	pick.stepped.connect(on_step)
	pick.opened.connect(func() -> void: on_step.call(1))
	return pick


# ---- the turns ----------------------------------------------------------------------------------------

func _line_height(line: EventLogModel.Line, width: float) -> float:
	var lines := _wrapped_lines(line.text, width - V.LINE_PAD * 2.0, LookStyle.text_font(), LookStyle.SIDE_SIZE)
	return V.LINE_HEIGHT + (lines - 1) * V.LINE_MORE


## Pages of `[turn tick or line]`: whole turns where they fit, a long turn's heading said again.
func _paginate(width: float, room: float) -> Array:
	var out: Array = []
	var here: Array = []
	var used := 0.0
	for turn: EventLogModel.Turn in model.turns:
		var whole := V.TURN_HEIGHT
		for line: EventLogModel.Line in turn.lines:
			whole += _line_height(line, width)
		if used + whole > room and not here.is_empty() and whole <= room:
			out.append(here)
			here = []
			used = 0.0
		var headed := false
		for line: EventLogModel.Line in turn.lines:
			var tall := _line_height(line, width)
			var need := tall if headed else tall + V.TURN_HEIGHT
			if used + need > room and not here.is_empty():
				out.append(here)
				here = []
				used = 0.0
				headed = false
			if not headed:
				here.append(turn.tick)
				used += V.TURN_HEIGHT
				headed = true
			here.append(line)
			used += tall
	if not here.is_empty():
		out.append(here)
	return out


func _draw_turns(into: Control, box: Rect2) -> void:
	var room := box.size.y - V.FOOT_HEIGHT
	var paged_lines := _paginate(box.size.x, room)
	_pages = maxi(paged_lines.size(), 1)
	if _follow:
		_follow = false
		for index in paged_lines.size():
			if (paged_lines[index] as Array).has(model.selected):
				_page = index
	_page = clampi(_page, 0, _pages - 1)
	if paged_lines.is_empty():
		var empty := FormParts.words(HudEventVocab.EMPTY_TEXT)
		empty.name = "Empty"
		empty.position = box.position
		into.add_child(empty)
		return
	var y := box.position.y
	for item: Variant in paged_lines[_page]:
		if item is int:
			var head := LookStyle.heading(HudEventVocab.LOG_TURN_HEAD_FORMAT % item)
			head.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE + 3)
			head.name = "Turn_%d" % item
			head.position = Vector2(box.position.x, y + 4)
			into.add_child(head)
			y += V.TURN_HEIGHT
			continue
		var line: EventLogModel.Line = item
		var tall := _line_height(line, box.size.x)
		into.add_child(_line(line, Rect2(box.position.x, y, box.size.x, tall)))
		y += tall
	draw_pager(into, Vector2(box.position.x, box.end.y - LookStyle.HIT_HEIGHT))


func _line(line: EventLogModel.Line, box: Rect2) -> Button:
	var button := Button.new()
	for style in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = LookStyle.INK
	ring.set_border_width_all(LookStyle.FOCUS_BORDER)
	button.add_theme_stylebox_override("focus", ring)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.name = "Line"
	button.set_meta(LINE_META, line.key)
	button.position = box.position
	button.size = box.size
	button.pressed.connect(func() -> void: picked.emit(line.key))
	if model.selected == line:
		var wash := ColorRect.new()
		wash.name = "Wash"
		wash.color = LookStyle.SELECTED_WASH
		wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wash.size = box.size
		button.add_child(wash)
	var words := _wrapped(line.text, box.size.x - V.LINE_PAD * 2.0, line.tone, LookStyle.SIDE_SIZE)
	words.name = "Words"
	words.position = Vector2(V.LINE_PAD, 0)
	words.size.y = box.size.y
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	button.add_child(words)
	return button


static func _wrapped(text: String, width: float, tone: int, size_px: int) -> Label:
	var label := LookStyle.text(size_px, tone, text)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = width
	label.size.x = width
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


static func _wrapped_lines(text: String, width: float, font: Font, size_px: int) -> int:
	var tall := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, width, size_px).y
	var one := font.get_multiline_string_size("x", HORIZONTAL_ALIGNMENT_LEFT, width, size_px).y
	return maxi(roundi(tall / one), 1)


## What a wrapped label takes: its lines are `get_height` tall, which the string's own size is not.
static func _wrapped_height(text: String, width: float, size_px: int, font: Font = LookStyle.text_font()) -> float:
	var lines := _wrapped_lines(text, width, font, size_px)
	return lines * font.get_height(size_px) + (lines - 1) * V.LINE_SPACING


# ---- the chosen line ----------------------------------------------------------------------------------

func _draw_detail(into: Control, box: Rect2) -> void:
	var detail := model.detail
	if detail == null:
		return
	var holder := Control.new()
	holder.name = "Detail"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.position = box.position
	holder.size = box.size
	into.add_child(holder)
	var y := 0.0
	var path := String(detail.painting.get(HudPaintingVocab.PATH, ""))
	if path != "":
		var picture := TextureRect.new()
		picture.name = "Painting"
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		picture.texture = HudPaintingVocab.texture(path)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		picture.size = Vector2(box.size.x, maxf(floorf(box.size.y * V.PAINTING_SHARE), V.PAINTING_LEAST))
		holder.add_child(picture)
		y = picture.size.y + V.EVENT_GAP
	var title := _wrapped(detail.title, box.size.x,
		LookStyle.Tone.DANGER if detail.danger else LookStyle.Tone.INK, LookStyle.NAME_SIZE + 3)
	title.name = "Title"
	title.add_theme_font_override("font", LookStyle.heading_font())
	title.position.y = y
	holder.add_child(title)
	y += _wrapped_height(detail.title, box.size.x, LookStyle.NAME_SIZE + 3, LookStyle.heading_font()) + V.EVENT_GAP
	var room := box.size.y - y - V.FOOT_HEIGHT
	var blocks := _blocks(detail, box.size.x)
	var paged_blocks := _paged_blocks(blocks, room)
	_detail_pages = maxi(paged_blocks.size(), 1)
	_detail_page = clampi(_detail_page, 0, _detail_pages - 1)
	if not paged_blocks.is_empty():
		for block: Control in paged_blocks[_detail_page]:
			block.position = Vector2(0, y)
			holder.add_child(block)
			y += block.custom_minimum_size.y
	for block: Control in blocks:
		if block.get_parent() == null:
			block.queue_free()
	var foot := box.size.y - LookStyle.HIT_HEIGHT
	var x := 0.0
	if _detail_pages > 1:
		var previous := LookStyle.link(LookStyle.PREV_GLYPH,
			func() -> void: detail_paged.emit(_detail_page - 1), LookStyle.SIDE_SIZE)
		var next := LookStyle.link(LookStyle.NEXT_GLYPH,
			func() -> void: detail_paged.emit(_detail_page + 1), LookStyle.SIDE_SIZE)
		for button: Button in [previous, next]:
			button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
			button.focus_mode = Control.FOCUS_NONE
		previous.disabled = _detail_page == 0
		next.disabled = _detail_page == _detail_pages - 1
		var pager := FormParts.pager(previous, _detail_page, _detail_pages, next)
		pager.name = "DetailPager"
		pager.position = Vector2(0, foot)
		holder.add_child(pager)
		x = pager.get_combined_minimum_size().x + V.SHARE_GAP
	if detail.place.x >= 0:
		var show := _show_link(detail.place)
		show.position = Vector2(x, foot)
		holder.add_child(show)


func _show_link(place: Vector2i) -> Button:
	var show := LookStyle.link(V.SHOW_ON_MAP, func() -> void: show_place.emit(place), LookStyle.LINK_SIZE)
	show.name = "ShowOnMap"
	show.focus_mode = Control.FOCUS_NONE
	return show


static func _share_width(share: EventLogModel.Share) -> float:
	var font := LookStyle.text_font()
	return font.get_string_size(share.name + " " + share.words, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		LookStyle.SIDE_SIZE).x + J.ROW_GAP


## The right side's parts, each knowing its height: the charts, the bands' shares, the events.
func _blocks(detail: EventLogModel.Detail, width: float) -> Array[Control]:
	var out: Array[Control] = []
	for chart: EventLogModel.Chart in detail.charts:
		var node := BarChart.new()
		node.name = "Chart_%s" % chart.what
		node.chart = chart
		node.custom_minimum_size = Vector2(width, V.CHART_HEIGHT + V.EVENT_GAP)
		node.size = node.custom_minimum_size
		out.append(node)
	# A share with a place or with more to say than half the width takes a row of its own.
	var across := 1 if detail.shares.any(func(share: EventLogModel.Share) -> bool:
		return share.place.x >= 0 or _share_width(share) > floorf((width - V.SHARE_GAP) * 0.5)) else 2
	var wide := floorf((width - V.SHARE_GAP) / 2.0) if across == 2 else width
	for index in range(0, detail.shares.size(), across):
		var row := Control.new()
		row.name = "Shares"
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tall: float = LookStyle.HIT_HEIGHT if detail.shares[index].place.x >= 0 else V.SHARE_ROW
		row.custom_minimum_size = Vector2(width, tall)
		for at in mini(across, detail.shares.size() - index):
			var share := detail.shares[index + at]
			var words := FormParts.words(share.words)
			var end := at * (wide + V.SHARE_GAP) + wide
			if share.place.x >= 0:
				var show := _show_link(share.place)
				show.position = Vector2(end - show.get_combined_minimum_size().x, 0)
				row.add_child(show)
				end = show.position.x - V.SHARE_GAP
			words.position = Vector2(end - words.get_combined_minimum_size().x,
				(tall - words.get_combined_minimum_size().y) * 0.5 if share.place.x >= 0 else 0.0)
			var name_words := FormParts.words(share.name, LookStyle.Tone.INK)
			name_words.position = Vector2(at * (wide + V.SHARE_GAP), words.position.y)
			name_words.clip_text = true
			name_words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			name_words.size = Vector2(maxf(words.position.x - name_words.position.x - J.ROW_GAP, 0.0), V.SHARE_ROW)
			row.add_child(name_words)
			row.add_child(words)
		out.append(row)
	for row: EventLogModel.Row in detail.rows:
		out.append(_event(row, width, detail.title))
	return out


## One event under the line: its words (unless the title just said them), its detail and band, its links.
func _event(row: EventLogModel.Row, width: float, title: String) -> Control:
	var block := Control.new()
	block.name = "Event"
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var y := 0.0
	if row.text != title:
		var tone := LookStyle.Tone.DANGER if row.danger else LookStyle.Tone.INK
		var words := _wrapped(row.text, width, LookStyle.Tone.OFF if row.dim else tone, LookStyle.SIDE_SIZE)
		words.name = "Words"
		block.add_child(words)
		y += _wrapped_height(row.text, width, LookStyle.SIDE_SIZE)
	var said := PackedStringArray()
	if row.band != "" and not row.text.contains(row.band):
		said.append(row.band)
	if row.detail != "":
		said.append(row.detail)
	if not said.is_empty():
		var text := HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(said)
		var quiet := _wrapped(text, width, LookStyle.Tone.QUIET, LookStyle.NOTE_SIZE)
		quiet.name = "Said"
		quiet.position.y = y
		block.add_child(quiet)
		y += _wrapped_height(text, width, LookStyle.NOTE_SIZE)
	if not row.links.is_empty() or row.place.x >= 0:
		var links := FormParts.line(V.SHARE_GAP)
		links.name = "Links"
		links.position.y = y
		for link: EventLinks.Link in row.links:
			links.add_child(EventLinks.control(link,
				func(pressed: EventLinks.Link) -> void: link_pressed.emit(pressed), LookStyle.LINK_SIZE))
		if row.place.x >= 0:
			links.add_child(_show_link(row.place))
		block.add_child(links)
		y += LookStyle.HIT_HEIGHT
	block.custom_minimum_size = Vector2(width, y + V.EVENT_GAP)
	return block


static func _paged_blocks(blocks: Array[Control], room: float) -> Array:
	var out: Array = []
	var here: Array = []
	var used := 0.0
	for block: Control in blocks:
		var tall := block.custom_minimum_size.y
		if used + tall > room and not here.is_empty():
			out.append(here)
			here = []
			used = 0.0
		here.append(block)
		used += tall
	if not here.is_empty():
		out.append(here)
	return out


## Bars over the turns held, each with its count over it and its turn under; the chosen turn in gold.
class BarChart:
	extends Control

	var chart: EventLogModel.Chart = null

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	## The red part's figure is said on hover, over the whole of its bar's column.
	func _ready() -> void:
		var step := size.x / maxi(chart.bars.size(), 1)
		for index in chart.bars.size():
			var bar := chart.bars[index]
			if bar.more == 0:
				continue
			var over := Control.new()
			over.name = "More_%s" % chart.what
			over.mouse_filter = Control.MOUSE_FILTER_PASS
			over.tooltip_text = V.MORE_FORMAT % HudArmyVocab.grouped(bar.more)
			over.position = Vector2(index * step, 0)
			over.size = Vector2(step, V.CHART_HEIGHT)
			add_child(over)

	func _draw() -> void:
		var font := LookStyle.text_font()
		var px := LookStyle.NOTE_SIZE
		var line := font.get_height(px)
		draw_string(font, Vector2(0, font.get_ascent(px)), chart.title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, px,
			LookStyle.QUIET)
		var base := V.CHART_HEIGHT - line
		var most := 1
		for bar: EventLogModel.Bar in chart.bars:
			most = maxi(most, bar.count + bar.more)
		var step := size.x / maxi(chart.bars.size(), 1)
		var tall := base - line * 2.0
		# A narrow bar has room for one figure in two: the chosen turn's always, the rest counted from it.
		var widest := font.get_string_size(str(most), HORIZONTAL_ALIGNMENT_LEFT, -1.0, px).x
		var every := maxi(ceili((widest + V.CHART_BAR_GAP * 2.0) / step), 1)
		var chosen := 0
		for index in chart.bars.size():
			if chart.bars[index].chosen:
				chosen = index
		for index in chart.bars.size():
			var bar := chart.bars[index]
			var high := maxf(tall * bar.count / most, 2.0)
			draw_rect(Rect2(index * step, base - high, step - V.CHART_BAR_GAP, high),
				LookStyle.GOLD if bar.chosen else V.CHART_BAR_INK)
			var added := tall * bar.more / most
			if bar.more > 0:
				draw_rect(Rect2(index * step, base - high - added, step - V.CHART_BAR_GAP, added), LookStyle.DANGER)
			if posmod(index - chosen, every) != 0:
				continue
			var ink := LookStyle.INK if bar.chosen else LookStyle.QUIET
			for said: Array in [[str(bar.count), base - high - added - V.CHART_BAR_GAP], [str(bar.turn), V.CHART_HEIGHT - font.get_descent(px)]]:
				var wide := font.get_string_size(said[0], HORIZONTAL_ALIGNMENT_LEFT, -1.0, px).x
				draw_string(font, Vector2(index * step + (step - V.CHART_BAR_GAP - wide) * 0.5, said[1]), said[0],
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, px, ink)
