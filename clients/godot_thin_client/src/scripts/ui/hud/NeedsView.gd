class_name NeedsView
extends ListingView

## **`Needs you`**: the three groups and what is answered at the left, the chosen one in full at the right.

signal picked(key: String)
signal detail_paged(page: int)

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const Parts := preload("res://src/scripts/ui/hud/NeedParts.gd")
const Model := preload("res://src/scripts/ui/hud/NeedsModel.gd")

const LINE_META := &"need_line"
## Marks a detail block that is a heading, and one that is an offer's row.
const HEADING_META := &"need_heading"
const OFFER_META := &"need_offer"
const LIST_SHARE := 0.32
const COLUMN_GAP := 40.0
const TOP := 74.0
const GROUP_HEIGHT := 44.0
const LINE_HEIGHT := 64.0
const LINE_ONE_HEIGHT := 44.0
const LINE_PAD := 8.0
const FOOT_HEIGHT := 52.0
const OFFER_HEIGHT := 50.0
const LIKE_HEIGHT := 46.0
const NAME_SHARE := 0.34
const FREE_SHARE := 0.24
const GAIN_SHARE := 0.14
const BAR_HEIGHT := 6.0
const ALL_HEIGHT := 50.0

var sink := Parts.Sink.new()
var _needs: Array[Need] = []
var _turn := 0
var _chosen := ""
var _sent: Dictionary = {}
var _detail_page := 0
var _detail_pages := 1


func _init() -> void:
	super()
	name = "NeedsView"


func show_needs(needs: Array[Need], turn: int, chosen: String, page_wanted: int, detail_page: int,
		sent: Dictionary) -> void:
	_needs = needs
	_turn = turn
	_chosen = chosen
	_page = page_wanted
	_detail_page = detail_page
	_sent = sent
	redraw()


func detail_page() -> int:
	return _detail_page


func detail_pages() -> int:
	return _detail_pages


func _draw_body(into: Control) -> void:
	var area := body()
	draw_heading(into, V.TITLE, V.TURN % _turn)
	if _needs.is_empty():
		var empty := FormParts.words(V.NOTHING)
		empty.name = "Empty"
		empty.position = Vector2(area.position.x, area.position.y + TOP)
		into.add_child(empty)
		_pages = 1
		return
	var left := floorf(area.size.x * LIST_SHARE)
	var top := area.position.y + TOP
	_draw_list(into, Rect2(area.position.x, top, left, area.end.y - top))
	var x := area.position.x + left + COLUMN_GAP
	var chosen := Model.find(_needs, _chosen)
	if chosen != null:
		_draw_detail(into, Rect2(x, top, area.end.x - x, area.end.y - top), chosen)


# ---- the list ------------------------------------------------------------------------------------------

## Pages of `[group or need]`, a group's heading said again where it runs over.
func _paginate(room: float) -> Array:
	var out: Array = []
	var here: Array = []
	var used := 0.0
	var group := -1
	for need in _needs:
		var tall := LINE_HEIGHT if need.detail != "" else LINE_ONE_HEIGHT
		var head := 0.0 if need.group == group else GROUP_HEIGHT
		if used + head + tall > room and not here.is_empty():
			out.append(here)
			here = []
			used = 0.0
			head = GROUP_HEIGHT
		if head > 0.0:
			here.append(need.group)
			group = need.group
		here.append(need)
		used += head + tall
	if not here.is_empty():
		out.append(here)
	return out


func _draw_list(into: Control, box: Rect2) -> void:
	var paged_needs := _paginate(box.size.y - FOOT_HEIGHT)
	_pages = maxi(paged_needs.size(), 1)
	_page = clampi(_page, 0, _pages - 1)
	var y := box.position.y
	for item: Variant in paged_needs[_page]:
		if item is int:
			var head := LookStyle.heading(V.GROUP_TITLES[item])
			head.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE + 2)
			head.add_theme_color_override("font_color", LookStyle.QUIET)
			head.name = "Group_%d" % item
			head.position = Vector2(box.position.x, y + LINE_PAD)
			into.add_child(head)
			y += GROUP_HEIGHT
			continue
		var need: Need = item
		var tall := LINE_HEIGHT if need.detail != "" else LINE_ONE_HEIGHT
		into.add_child(_line(need, Rect2(box.position.x, y, box.size.x, tall)))
		y += tall
	draw_pager(into, Vector2(box.position.x, box.end.y - LookStyle.HIT_HEIGHT))


func _line(need: Need, box: Rect2) -> Button:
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
	button.set_meta(LINE_META, need.key)
	button.position = box.position
	button.size = box.size
	button.pressed.connect(func() -> void: picked.emit(need.key))
	if need.key == _chosen:
		var wash := ColorRect.new()
		wash.name = "Wash"
		wash.color = LookStyle.SELECTED_WASH
		wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wash.size = box.size
		button.add_child(wash)
	var stack := FormParts.stack(0)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.position = Vector2(LINE_PAD, 0)
	stack.size = Vector2(box.size.x - LINE_PAD * 2.0, box.size.y)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	var width := stack.size.x
	var title := Parts.clipped(need.title, width, LookStyle.NAME_SIZE,
		LookStyle.Tone.DANGER if need.danger else LookStyle.Tone.INK)
	title.name = "Words"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(title)
	if need.detail != "":
		var quiet := Parts.clipped(need.detail, width, LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
		quiet.name = "Said"
		quiet.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(quiet)
	button.tooltip_text = need.title + ("\n" + need.detail if need.detail != "" else "")
	button.add_child(stack)
	return button


# ---- the chosen one ------------------------------------------------------------------------------------

func _draw_detail(into: Control, box: Rect2, need: Need) -> void:
	var holder := Control.new()
	holder.name = "Detail"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.position = box.position
	holder.size = box.size
	into.add_child(holder)
	var title_words := V.PROPOSALS_TITLE if need.kind == V.PROPOSALS_KIND and not need.offers.is_empty() else need.title
	var all := Model.approvable(need.offers).filter(
		func(offer: Need.Offer) -> bool: return not _sent.has(offer.sent_key())) if need.offers.size() > 1 else []
	var all_width := 0.0
	if all.size() > 1:
		var link := Parts.link(V.APPROVE_ALL_FORMAT % all.size(),
			func() -> void: sink.offers_approved.emit(all), "ApproveAll")
		all_width = link.get_combined_minimum_size().x + Parts.LINK_GAP
		link.position = Vector2(box.size.x - all_width + Parts.LINK_GAP, 0)
		holder.add_child(link)
	var title := LookStyle.heading(title_words)
	title.name = "Title"
	title.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE + 5)
	if need.danger:
		title.add_theme_color_override("font_color", LookStyle.DANGER)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size.x = box.size.x - all_width
	title.size.x = box.size.x - all_width
	holder.add_child(title)
	var y := maxf(title.get_line_count() * title.get_line_height() as float, ALL_HEIGHT)
	var blocks := _blocks(need, box.size.x)
	var room := box.size.y - y - FOOT_HEIGHT
	var paged_blocks := _paged(blocks, room)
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
	if _detail_pages > 1:
		var previous := Parts.arrow(LookStyle.PREV_GLYPH,
			func() -> void: detail_paged.emit(_detail_page - 1), "PagePrev")
		var next := Parts.arrow(LookStyle.NEXT_GLYPH,
			func() -> void: detail_paged.emit(_detail_page + 1), "PageNext")
		previous.disabled = _detail_page == 0
		next.disabled = _detail_page == _detail_pages - 1
		var pager := FormParts.pager(previous, _detail_page, _detail_pages, next)
		pager.name = "DetailPager"
		pager.position = Vector2(0, box.size.y - LookStyle.HIT_HEIGHT)
		holder.add_child(pager)


func _block(height: float, width: float) -> Control:
	var block := Control.new()
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.custom_minimum_size = Vector2(width, height)
	return block


func _blocks(need: Need, width: float) -> Array[Control]:
	var out: Array[Control] = []
	if not need.offers.is_empty():
		for alike: Array in Model.alike(need):
			if need.offers.size() > 1:
				out.append(_like_head(alike, width))
			else:
				out.append_array(_single_head(alike[0], need, width))
			for offer: Need.Offer in alike:
				out.append(_offer_row(offer, width))
		for member: Dictionary in need.members if need.members.size() + need.offers.size() > 1 else []:
			out.append(_member_row(member, width))
		return out
	if need.members.size() > 1:
		for member: Dictionary in need.members:
			out.append(_member_row(member, width))
		return out
	if not need.folded.is_empty():
		for later: Need in need.folded:
			var said := later.title if later.detail == "" else later.title + " · " + later.detail
			out.append(_wrapped("Later", said, width))
			var acts := _block(OFFER_HEIGHT, width)
			acts.name = "Acts"
			var flow := Parts.links(later, sink)
			flow.custom_minimum_size.x = width
			flow.size.x = width
			acts.add_child(flow)
			out.append(acts)
		return out
	if need.detail != "":
		out.append(_wrapped("Said", need.detail, width))
	if need.tip != "":
		var tip := _block(OFFER_HEIGHT, width)
		tip.add_child(Parts.clipped(need.tip, width, LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))
		out.append(tip)
	if not need.supply.get("goods", []).is_empty():
		var goods := _block(OFFER_HEIGHT, width)
		goods.add_child(Parts.goods(need))
		out.append(goods)
	var links := _block(OFFER_HEIGHT, width)
	links.name = "Acts"
	var flow := Parts.links(need, sink)
	flow.custom_minimum_size.x = width
	flow.size.x = width
	links.add_child(flow)
	out.append(links)
	return out


func _member_row(member: Dictionary, width: float) -> Control:
	var row := _block(OFFER_HEIGHT, width)
	row.name = "Member"
	var entity := int(member["entity"])
	row.add_child(Parts.link(String(member["name"]), func() -> void: sink.band_pressed.emit(entity), "Band"))
	var said := FormParts.words(V.member_words(member, true))
	said.position = Vector2(width * NAME_SHARE, LINE_PAD)
	row.add_child(said)
	return row


## One proposal alone: what it is, then the chief's whole sentence.
func _single_head(offer: Need.Offer, need: Need, width: float) -> Array[Control]:
	var head := _block(LIKE_HEIGHT, width)
	head.name = "Like"
	head.set_meta(HEADING_META, true)
	var title := LookStyle.heading(offer.title)
	title.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE)
	title.position.y = LINE_PAD
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size.x = width
	title.size.x = width
	head.add_child(title)
	head.custom_minimum_size.y = maxf(LIKE_HEIGHT, title.get_line_count() * title.get_line_height() + LINE_PAD)
	var out: Array[Control] = [head]
	# What the row says of it, unless that is only the name the offer's own line wears.
	if need.detail != "" and need.detail != offer.band_name and need.detail != offer.text:
		out.append(_wrapped("Said", need.detail, width))
	if offer.text != offer.title and offer.text != "":
		out.append(_wrapped("Sentence", offer.text, width))
	return out


func _wrapped(node_name: String, words: String, width: float) -> Control:
	var said := FormParts.words(words)
	said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	said.custom_minimum_size.x = width
	said.size.x = width
	var block := _block(0.0, width)
	block.name = node_name
	block.add_child(said)
	block.custom_minimum_size.y = said.get_line_count() * said.get_line_height() + LINE_PAD
	return block


## `Sow a farm  5 wards          Approve 5`
func _like_head(alike: Array, width: float) -> Control:
	var block := _block(LIKE_HEIGHT, width)
	block.name = "Like"
	block.set_meta(HEADING_META, true)
	var first: Need.Offer = alike[0]
	var words := FormParts.line(LookStyle.PICK_GAP)
	var title := LookStyle.heading(first.title)
	title.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE)
	words.add_child(title)
	var wards := alike.all(func(offer: Need.Offer) -> bool: return offer.is_ward)
	var noun := V.WARDS if wards else V.BANDS
	if alike.size() == 1:
		noun = V.WARD if wards else V.BAND
	words.add_child(FormParts.words(V.LIKE_COUNT_FORMAT % [alike.size(), noun]))
	words.position.y = LINE_PAD
	block.add_child(words)
	var some := Model.approvable(alike).filter(
		func(offer: Need.Offer) -> bool: return not _sent.has(offer.sent_key()))
	if some.size() > 1:
		var link := Parts.link(V.APPROVE_SOME_FORMAT % some.size(),
			func() -> void: sink.offers_approved.emit(some), "ApproveSome")
		link.position.x = width - link.get_combined_minimum_size().x
		block.add_child(link)
	return block


func _offer_row(offer: Need.Offer, width: float) -> Control:
	var block := _block(OFFER_HEIGHT, width)
	block.name = "Offer"
	block.set_meta(OFFER_META, true)
	var named := offer.band_name if offer.band_name != "" else offer.title
	var who := Parts.band_link(offer, named + "," if offer.where != "" else named, sink)
	who.alignment = HORIZONTAL_ALIGNMENT_LEFT
	who.tooltip_text = offer.text
	# The place is never cut: the name gives way to it.
	var room := width * NAME_SHARE - LINE_PAD
	var place: Button = null
	if offer.where != "":
		place = Parts.place_link(offer, sink)
		room -= place.get_combined_minimum_size().x + LINE_PAD
	who.custom_minimum_size.x = minf(who.get_combined_minimum_size().x, room)
	who.clip_text = true
	who.size.x = who.custom_minimum_size.x
	block.add_child(who)
	if place != null:
		place.position.x = who.size.x + LINE_PAD
		block.add_child(place)
	var x := width * NAME_SHARE
	if offer.free >= 0 and offer.hands > 0:
		var free := FormParts.words(V.FREE_OF_FORMAT % [HudArmyVocab.grouped(offer.free),
			HudArmyVocab.grouped(offer.hands)], LookStyle.Tone.INK)
		free.position = Vector2(x, 2)
		block.add_child(free)
		var track := ColorRect.new()
		track.color = LookStyle.TRACK
		track.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.position = Vector2(x, OFFER_HEIGHT - BAR_HEIGHT - 8.0)
		track.size = Vector2(width * FREE_SHARE * 0.8, BAR_HEIGHT)
		block.add_child(track)
		var fill := ColorRect.new()
		fill.color = LookStyle.STRAW
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fill.position = track.position
		fill.size = Vector2(track.size.x * clampf(float(offer.free) / offer.hands, 0.0, 1.0), BAR_HEIGHT)
		block.add_child(fill)
	x += width * FREE_SHARE
	var gain := FormParts.words(Parts.gain(offer))
	gain.position = Vector2(x, LINE_PAD)
	block.add_child(gain)
	x += width * GAIN_SHARE
	if offer.promised != "":
		var promise := Parts.clipped(V.PROMISED_FORMAT % offer.promised, width - x, LookStyle.NOTE_SIZE,
			LookStyle.Tone.QUIET)
		block.custom_minimum_size.y = OFFER_HEIGHT + 22.0
		promise.position = Vector2(0, OFFER_HEIGHT - 4.0)
		block.add_child(promise)
	var buttons := Parts.buttons(offer, _sent, sink)
	var wide := buttons.get_combined_minimum_size().x
	buttons.position = Vector2(width - wide, 0)
	block.add_child(buttons)
	return block


## A heading's height with what stands under it down to its first offer, so no page ends on a heading.
static func _with_its_first_row(blocks: Array[Control], from: int) -> float:
	var tall := blocks[from].custom_minimum_size.y
	if not blocks[from].has_meta(HEADING_META):
		return tall
	for index in range(from + 1, blocks.size()):
		tall += blocks[index].custom_minimum_size.y
		if blocks[index].has_meta(OFFER_META):
			break
	return tall


static func _paged(blocks: Array[Control], room: float) -> Array:
	var out: Array = []
	var here: Array = []
	var used := 0.0
	for index in blocks.size():
		var block := blocks[index]
		var tall := block.custom_minimum_size.y
		if used + _with_its_first_row(blocks, index) > room and not here.is_empty():
			out.append(here)
			here = []
			used = 0.0
		here.append(block)
		used += tall
	if not here.is_empty():
		out.append(here)
	return out
