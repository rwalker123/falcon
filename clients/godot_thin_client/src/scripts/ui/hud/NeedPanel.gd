class_name NeedPanel
extends Control

## **The bottom panel showing one need**: its sentence, then as many things as fit — a band with what its
## chief proposes, or a trouble and the one link that helps. Drawn whole from the need it is given.

signal closed
signal stepped(direction: int)
signal step_pressed
signal paged(page: int)

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const Parts := preload("res://src/scripts/ui/hud/NeedParts.gd")

const PANE := &"need"
const HEADING_TOP := 4.0
const BODY_TOP := 48.0
const FOOT := 8.0
const THING_WIDTH := 290.0
const THING_GAP := 24.0
const MEMBER_WIDTH := 220.0
const LATER_WIDTH := 430.0
const HEADING_SIZE := 30

var sink := Parts.Sink.new()
var _need: Need = null
var _text := Rect2()
var _sent: Dictionary = {}
var _page := 0
var _pages := 1
var _step := ""
var _painting := ""
var _shade: ColorRect = null
var _art: TextureRect = null
var _content: Control = null


func _init() -> void:
	name = "NeedPanel"
	theme = LookStyle.theme()
	# The painting is the panel: a press on it never reaches the map under it.
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	visible = false
	# The hex panel's own shade and soft edges, so the map never shows through a hard rectangle.
	_shade = ColorRect.new()
	_shade.name = "PaintingShade"
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.material = LandPanel.shade_material()
	add_child(_shade)
	_art = TextureRect.new()
	_art.name = "Painting"
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_art.modulate = Color(1, 1, 1, 0.3)
	add_child(_art)


func need() -> Need:
	return _need


func page() -> int:
	return _page


func pages() -> int:
	return _pages


## Stand in `panel` (screen px) with the words inside `text`.
func place(panel: Rect2, text: Rect2) -> void:
	var local := Rect2(text.position - panel.position, text.size)
	if position == panel.position and size == panel.size and local == _text:
		return
	position = panel.position
	size = panel.size
	_text = local
	redraw()


## `step` is `3 of 6` where the arrows stand here, else `""`.
func show_need(next: Need, page_wanted: int, sent: Dictionary, step: String, painting: String) -> void:
	_need = next
	_page = page_wanted
	_sent = sent
	_step = step
	_painting = painting
	redraw()


func content() -> Control:
	return _content


func redraw() -> void:
	if _content != null:
		_content.visible = false
		remove_child(_content)
		_content.queue_free()
		_content = null
	if _need == null or _text.size.x <= 0.0:
		return
	_art.texture = HudPaintingVocab.texture(_painting) if _painting != "" else null
	_art.position = Vector2.ZERO
	_art.size = Vector2(size.x, maxf(_text.position.y, 0.0) + BODY_TOP)
	_art.material = LandPanel.fade_material(_art.size)
	_shade.size = size
	(_shade.material as ShaderMaterial).set_shader_parameter("pane_size", size)
	_content = Control.new()
	_content.name = "Content"
	_content.mouse_filter = Control.MOUSE_FILTER_STOP
	_content.mouse_force_pass_scroll_events = false
	_content.position = _text.position
	_content.size = Vector2(_text.size.x, maxf(size.y - _text.position.y, 0.0))
	add_child(_content)
	var things := _things()
	var width := LATER_WIDTH if not _need.folded.is_empty() \
		else MEMBER_WIDTH if _need.offers.is_empty() else THING_WIDTH
	var per_page := maxi(floori((_text.size.x + THING_GAP) / (width + THING_GAP)), 1)
	_pages = maxi(ceili(float(things.size()) / per_page), 1)
	_page = clampi(_page, 0, _pages - 1)
	_draw_heading()
	for index in things.size():
		var thing: Control = things[index]
		var at := index - _page * per_page
		if at < 0 or at >= per_page:
			thing.queue_free()
			continue
		thing.position = Vector2(at * (width + THING_GAP), BODY_TOP)
		_content.add_child(thing)
	if things.is_empty():
		_draw_trouble()


func _draw_heading() -> void:
	var close := LookStyle.close_button(func() -> void: closed.emit())
	close.name = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.position = Vector2(_content.size.x - LookStyle.CLOSE_HIT.x, HEADING_TOP)
	_content.add_child(close)
	var room := _content.size.x - LookStyle.CLOSE_HIT.x - Parts.LINK_GAP
	var tail := FormParts.line(Parts.LINK_GAP)
	tail.name = "Tail"
	if _pages > 1:
		var previous := Parts.arrow(LookStyle.PREV_GLYPH, func() -> void: paged.emit(_page - 1), "PagePrev")
		var next := Parts.arrow(LookStyle.NEXT_GLYPH, func() -> void: paged.emit(_page + 1), "PageNext")
		previous.disabled = _page == 0
		next.disabled = _page == _pages - 1
		var pager := FormParts.pager(previous, _page, _pages, next)
		pager.name = "Pager"
		tail.add_child(pager)
	if _step != "":
		var back := Parts.arrow(LookStyle.PREV_GLYPH, func() -> void: stepped.emit(-1), "NeedPrev")
		var on := Parts.arrow(LookStyle.NEXT_GLYPH, func() -> void: stepped.emit(1), "NeedNext")
		var count := Parts.link(_step, func() -> void: step_pressed.emit(), "NeedStep")
		var steps := FormParts.line(Parts.LINK_GAP * 0.5)
		steps.name = "Steps"
		for button: Button in [back, count, on]:
			steps.add_child(button)
		tail.add_child(steps)
	var tail_width := tail.get_combined_minimum_size().x
	tail.position = Vector2(room - tail_width, HEADING_TOP)
	_content.add_child(tail)
	var title := LookStyle.heading(_need.title)
	title.name = "Title"
	title.add_theme_font_size_override("font_size", HEADING_SIZE)
	if _need.danger:
		title.add_theme_color_override("font_color", LookStyle.DANGER)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.tooltip_text = _need.title
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	title.custom_minimum_size.x = maxf(room - tail_width - Parts.LINK_GAP, 0.0)
	title.size.x = title.custom_minimum_size.x
	title.position.y = HEADING_TOP
	_content.add_child(title)


## One thing per offer, or per band of a folded trouble.
func _things() -> Array:
	var out: Array = []
	for offer in _need.offers:
		var thing := FormParts.stack(0)
		thing.name = "Offer%d" % out.size()
		thing.custom_minimum_size.x = THING_WIDTH
		var who := offer.band_name
		# A need about one band says its count in the title already.
		if offer.free >= 0 and _need.offers.size() + _need.members.size() > 1:
			who = V.NAMED_FREE_FORMAT % [offer.band_name, HudArmyVocab.grouped(offer.free)]
		if who != "":
			var head := FormParts.line(LookStyle.PICK_GAP)
			head.add_child(Parts.band_link(offer, who, sink))
			if offer.promised != "":
				var room := THING_WIDTH - head.get_combined_minimum_size().x - LookStyle.PICK_GAP
				var promise := Parts.clipped(V.PROMISED_FORMAT % offer.promised, room, LookStyle.NOTE_SIZE,
					LookStyle.Tone.QUIET)
				promise.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				head.add_child(promise)
			thing.add_child(head)
		if offer.advice:
			for words: String in [offer.title, offer.text]:
				var said := FormParts.words(words)
				said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				said.custom_minimum_size.x = THING_WIDTH
				thing.add_child(said)
			thing.add_child(Parts.buttons(offer, _sent, sink))
			out.append(thing)
			continue
		var title := FormParts.line(LookStyle.PICK_GAP)
		var gain := Parts.gain(offer)
		var gain_label := FormParts.words(gain)
		var title_room := THING_WIDTH - (gain_label.get_combined_minimum_size().x + LookStyle.PICK_GAP
			if gain != "" else 0.0)
		var heading := Parts.clipped(offer.title, title_room, LookStyle.NAME_SIZE)
		heading.add_theme_font_override("font", LookStyle.heading_font())
		heading.tooltip_text = offer.text
		title.add_child(heading)
		if gain != "":
			title.add_child(gain_label)
		else:
			gain_label.queue_free()
		thing.add_child(title)
		var buttons := Parts.buttons(offer, _sent, sink)
		if offer.where != "":
			buttons.add_child(Parts.place_link(offer, sink))
		thing.add_child(buttons)
		out.append(thing)
	for later: Need in _need.folded:
		var thing := FormParts.stack(0)
		thing.name = "Later%d" % out.size()
		thing.custom_minimum_size.x = LATER_WIDTH
		thing.add_child(Parts.clipped(later.title, LATER_WIDTH, LookStyle.NAME_SIZE))
		var links := Parts.links(later, sink)
		links.custom_minimum_size.x = LATER_WIDTH
		thing.add_child(links)
		out.append(thing)
	if _need.folded.is_empty():
		for member: Dictionary in _need.members if _need.members.size() > 1 else []:
			var thing := FormParts.stack(0)
			thing.name = "Member%d" % out.size()
			thing.custom_minimum_size.x = MEMBER_WIDTH
			var entity := int(member["entity"])
			thing.add_child(Parts.link(String(member["name"]), func() -> void: sink.band_pressed.emit(entity), "Band"))
			thing.add_child(FormParts.words(V.member_words(member, false)))
			if int(member.get("left", 0)) > 0:
				thing.add_child(FormParts.words(V.LEFT_FORMAT % HudArmyVocab.grouped(int(member["left"]))))
			out.append(thing)
	return out


## A trouble or a question: what, how long, and the one link that helps.
func _draw_trouble() -> void:
	var box := FormParts.stack(FOOT)
	box.name = "Trouble"
	box.position.y = BODY_TOP
	if _need.detail != "":
		var words := Parts.clipped(_need.detail, _content.size.x, LookStyle.SIDE_SIZE,
			LookStyle.Tone.QUIET)
		words.tooltip_text = _need.detail if _need.tip == "" else _need.tip
		box.add_child(words)
	if not _need.supply.get("goods", []).is_empty():
		box.add_child(Parts.goods(_need))
	var links := Parts.links(_need, sink)
	links.custom_minimum_size.x = _content.size.x
	box.add_child(links)
	_content.add_child(box)
