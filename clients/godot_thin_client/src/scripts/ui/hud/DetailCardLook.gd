class_name DetailCardLook
extends Node

## **The detail card in the new look.** The card keeps its nodes, controllers and rows; this gives it
## the glass, the type, the heading line with its `✕`, and re-inks what its builders (some shared with
## other surfaces) draw in the old palette. It owns no facts: the panel hands it the heading.

signal close_requested

const PANE := &"detail_card"
## One wheel notch, as a share of what the card shows.
const WHEEL_PAGE_SHARE := 0.125
const PADDING_Y := 12
const HEADING_SEPARATION := 12
const CHIP_GAP := Vector2i(16, 2)
## Buttons this never re-dresses: they carry a mark of their own inside their padding.
const OWN_DRESS_META := &"detail_look_own_dress"
const DRESSED_META := &"detail_look_dressed"
const STEPPER_GLYPHS: Array[String] = ["+", "-", "−"]

static var _warn_art: Array = []
static var _rule: Array = []
static var _pips: Array = []
static var _caret: Array = []

var _card: PanelCard = null
var _glass: GlassLayer = null
var _beside: Label = null
var _close: Button = null
var _pane_rect := Rect2()
## How far the events' fade reaches down over the card (`0` with no events above it).
var _head_fade := 0.0
const HEAD_OF_BODY: Array[String] = ["TileChips", "SubjectList", "SubjectDivider"]
var _width := 0.0
var _inset := 0.0
var _dress_queued := false


func setup(card: PanelCard, glass: GlassLayer) -> void:
	_card = card
	_glass = glass
	card.theme = LookStyle.theme()
	stand_in(ScreenLayout.TEXT_INSET + ScreenLayout.CARD_TEXT_WIDTH + ScreenLayout.CARD_FADE,
		ScreenLayout.TEXT_INSET)
	_dress_header()
	_dress_body()
	card.get_tree().node_added.connect(_on_node_added)
	queue_dress()


## Take `width`, with the words starting `inset` in from the left (the panel text's edge) and stopping
## short of the faded side.
func stand_in(width: float, inset: float) -> void:
	_width = width
	_inset = inset
	_card.custom_minimum_size.x = width
	var box := StyleBoxEmpty.new()
	box.content_margin_left = inset
	box.content_margin_right = ScreenLayout.CARD_FADE
	box.content_margin_top = PADDING_Y
	box.content_margin_bottom = PADDING_Y
	_card.add_theme_stylebox_override("panel", box)


func _dress_header() -> void:
	_card.get_content()
	_card.set_card_kind("")
	var header := _card.find_child("CardHeader", true, false) as PanelContainer
	header.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var row := header.get_child(0) as HBoxContainer
	row.add_theme_constant_override("separation", HEADING_SEPARATION)
	var title := row.find_child("CardTitle", false, false) as Label
	title.add_theme_font_override("font", LookStyle.heading_font())
	title.add_theme_font_size_override("font_size", LookStyle.HEADING_SIZE)
	title.add_theme_color_override("font_color", LookStyle.INK)
	# The title takes its own width, so the coordinates stand beside it and the rest is free.
	title.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_beside = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
	_beside.name = "CardBeside"
	_beside.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_beside.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_beside)
	_close = LookStyle.close_button(func() -> void: close_requested.emit())
	_close.name = "CardClose"
	_close.focus_mode = Control.FOCUS_NONE
	# A wheel over the card scrolls it and never zooms the map under it.
	_card.gui_input.connect(_on_card_input)
	_close.set_meta(OWN_DRESS_META, true)
	row.add_child(_close)
	# The people marks are added after it; the close stays last.
	row.child_order_changed.connect(_keep_close_last)


## The wheel and the trackpad over the card move its dock's scroll, at its ends and when it all fits too.
func _on_card_input(event: InputEvent) -> void:
	var step := 0.0
	var button := event as InputEventMouseButton
	var pan := event as InputEventPanGesture
	if button != null and (button.button_index == MOUSE_BUTTON_WHEEL_UP
			or button.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		if button.pressed:
			var way := -1.0 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			step = way * (button.factor if button.factor > 0.0 else 1.0)
	elif pan != null:
		step = pan.delta.y
	else:
		return
	_card.accept_event()
	if step == 0.0:
		return
	# The card's room is its dock's scroll, and a long subject scrolls inside the card: the first of the
	# two with anywhere left to go takes the notch.
	var inner := _card.find_child("SubjectScroll", true, false) as ScrollContainer
	for scroll: ScrollContainer in [_scroll_above(_card), inner]:
		if scroll == null or not scroll.is_visible_in_tree():
			continue
		var bar := scroll.get_v_scroll_bar()
		var at := scroll.scroll_vertical
		scroll.scroll_vertical += roundi(step * bar.page * WHEEL_PAGE_SHARE)
		if scroll.scroll_vertical != at:
			return


func _keep_close_last() -> void:
	var row := _close.get_parent()
	if row != null and _close.get_index() != row.get_child_count() - 1:
		row.move_child.call_deferred(_close, -1)


func _dress_body() -> void:
	var chips := _card.find_child("TileChips", true, false) as HFlowContainer
	_scroll_under_heading()
	if chips != null:
		chips.add_theme_constant_override("h_separation", CHIP_GAP.x)
		chips.add_theme_constant_override("v_separation", CHIP_GAP.y)


## The name line and its `✕` stay: the chips, the list and the divider move into the drawer's scroll, so
## everything under the heading scrolls as one.
func _scroll_under_heading() -> void:
	var body := _card.find_child("SubjectBody", true, false) as VBoxContainer
	if body == null:
		return
	body.add_theme_constant_override("separation",
		_card.get_content().get_theme_constant("separation"))
	var at := 0
	for name: String in HEAD_OF_BODY:
		var node := _card.find_child(name, true, false)
		if node != null:
			node.reparent(body, false)
			body.move_child(node, at)
			at += 1


## The hairline between the list and what is said about the picked row.
static func divider_stylebox() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = LookStyle.TRACK
	return box


## What the card is about, with the hex beside it.
func set_heading(title: String, beside: String) -> void:
	_card.set_card_title(title)
	var label := _card.find_child("CardTitle", true, false) as Label
	var wide := label.get_theme_font("font").get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1,
		label.get_theme_font_size("font_size")).x
	var room := _width - _inset - ScreenLayout.CARD_FADE - LookStyle.CLOSE_HIT.x - HEADING_SEPARATION * 2.0 \
		- LookStyle.text_font().get_string_size(beside, HORIZONTAL_ALIGNMENT_LEFT, -1, LookStyle.SIDE_SIZE).x
	label.custom_minimum_size.x = ceilf(minf(wide + 1.0, maxf(room, 0.0)))
	label.tooltip_text = title if wide > room else ""
	_beside.text = beside


# ---- the glass ----------------------------------------------------------------

func set_head_fade(px: float) -> void:
	if px != _head_fade:
		_head_fade = px
		_pane_rect = Rect2()


## The pane follows the card wherever the dock puts it.
func _process(_delta: float) -> void:
	if _card == null:
		return
	_tidy_divider()
	var rect := Rect2()
	if _card.is_visible_in_tree():
		rect = _card.get_global_rect()
		var scroll := _scroll_above(_card)
		if scroll != null:
			rect = rect.intersection(scroll.get_global_rect())
	# The glass runs on under the words to fade, so no word stands in the faded part.
	if rect.has_area():
		rect.size.y += ScreenLayout.CARD_FADE
	if rect == _pane_rect:
		return
	_pane_rect = rect
	if rect.has_area():
		_glass.set_pane(PANE, rect, GlassLayer.card_fades(rect.size, ScreenLayout.CARD_FADE, _head_fade))
	else:
		_glass.clear_pane(PANE)


## No hairline with nothing under it.
func _tidy_divider() -> void:
	var list := _card.find_child("SubjectList", true, false) as Control
	var divider := _card.find_child("SubjectDivider", true, false) as Control
	var body := _card.find_child("SubjectBody", true, false) as Control
	if list == null or divider == null or body == null:
		return
	var said := false
	for child: Node in body.get_children():
		var control := child as Control
		if control == null or not control.visible or HEAD_OF_BODY.has(String(control.name)):
			continue
		if control.get_combined_minimum_size().y > 0.0:
			said = true
	var wanted := list.visible and said
	if divider.visible != wanted:
		divider.visible = wanted


static func _scroll_above(node: Node) -> ScrollContainer:
	var at := node.get_parent()
	while at != null and not (at is ScrollContainer):
		at = at.get_parent()
	return at as ScrollContainer


# ---- the old palette, re-inked -------------------------------------------------

## The new look's colour for one of the old palette's; any other colour stands.
static func color(old: Color) -> Color:
	if old == HudStyle.INK:
		return LookStyle.INK
	if old == HudStyle.INK_DIM:
		return LookStyle.QUIET
	if old == HudStyle.INK_FAINT:
		return LookStyle.OFF
	if old == HudStyle.SIGNAL:
		return LookStyle.INK
	if old == HudStyle.DANGER:
		return LookStyle.DANGER
	if old == HudStyle.WARN or old == HudStyle.HEALTHY:
		return LookStyle.QUIET
	return old


## `markup` with the old palette's inks and washes swapped for the new look's.
static func recolor(markup: String) -> String:
	var out := markup
	var swaps := [
		[HudStyle.INK_HEX, LookStyle.INK],
		[HudStyle.INK_DIM_HEX, LookStyle.QUIET],
		[HudStyle.INK_FAINT.to_html(false), LookStyle.OFF],
		[HudStyle.SIGNAL_HEX, LookStyle.INK],
		[HudStyle.DANGER_HEX, LookStyle.DANGER],
		[HudStyle.WARN_HEX, LookStyle.QUIET],
		[HudStyle.HEALTHY_HEX, LookStyle.QUIET],
	]
	for swap: Array in swaps:
		out = out.replace("=#" + String(swap[0]), "=#" + (swap[1] as Color).to_html(false))
	return _plain(out)


## `markup` without the old card's marks: the warning glyph and its art, "▸", the short rule inside the
## detail, and rows of pip glyphs, which are drawn as the meters are.
static func _plain(markup: String) -> String:
	var out := _sub(markup, _warn_art, "\\[img=[^\\]]*\\]%s\\[/img\\] ?" % SymbolSprites.SPRITE_PATHS[SymbolSprites.KEY_WARN], "")
	out = _sub(out, _rule, "\\[font_size=%d\\]\\[color=#\\w+\\]\\s*%s+\\[/color\\]\\[/font_size\\]\n?"
		% [DetailFormat.BREAKDOWN_DIVIDER_FONT_SIZE, DetailFormat.BREAKDOWN_DIVIDER_GLYPH], "")
	for mark: String in [HudSelectionVocab.RUNG_HAZARD_GLYPH + " ", " " + HudSelectionVocab.RUNG_HAZARD_GLYPH,
			HudSelectionVocab.RUNG_HAZARD_GLYPH]:
		out = out.replace(mark, "")
	# The space before a caret goes with it only where no word follows.
	out = _sub(out, _caret, " %s(?=\\n|\\[/|$)|%s ?" % [DetailFormat.BREAKDOWN_CARET_CLOSED,
		DetailFormat.BREAKDOWN_CARET_CLOSED], "")
	if _pips.is_empty():
		_pips.append(RegEx.create_from_string("[%s%s]+" % [HudFormat.CHIEF_BAR_FILLED_GLYPH,
			HudFormat.CHIEF_BAR_EMPTY_GLYPH]))
	var found := (_pips[0] as RegEx).search_all(out)
	for i in range(found.size() - 1, -1, -1):
		var run := found[i].get_string()
		out = out.substr(0, found[i].get_start()) \
			+ MeterBarArt.pips_bbcode(run.count(HudFormat.CHIEF_BAR_FILLED_GLYPH), run.length()) \
			+ out.substr(found[i].get_end())
	return out


## `cache` holds the pattern once compiled.
static func _sub(text: String, cache: Array, pattern: String, with: String) -> String:
	if cache.is_empty():
		cache.append(RegEx.create_from_string(pattern))
	return (cache[0] as RegEx).sub(text, with, true)


static func recolor_hex(hex: String) -> String:
	return recolor("=#" + hex).trim_prefix("=#")


# ---- what the builders drew ----------------------------------------------------

func _on_node_added(node: Node) -> void:
	if _card != null and _card.is_ancestor_of(node):
		queue_dress()


func queue_dress() -> void:
	if _dress_queued:
		return
	_dress_queued = true
	_run_dress.call_deferred()


func _run_dress() -> void:
	_dress_queued = false
	if _card != null:
		dress(_card)


## Give everything under `node` the new type, ink and pressables. Safe to run again.
static func dress(node: Node) -> void:
	if node is Button:
		_dress_button(node as Button)
	elif node is Label:
		_dress_text(node as Control, "font_size", "font_color")
	elif node is RichTextLabel:
		_dress_text(node as Control, "normal_font_size", "default_color")
	elif node is LineEdit:
		_dress_text(node as Control, "font_size", "font_color")
	for child in node.get_children():
		dress(child)


static func _dress_text(control: Control, size_item: String, color_item: String) -> void:
	if control.get_theme_font_size(size_item) < LookStyle.MIN_FONT_SIZE:
		control.add_theme_font_size_override(size_item, LookStyle.MIN_FONT_SIZE)
	if control.has_theme_color_override(color_item):
		var now := control.get_theme_color(color_item)
		var want := color(now)
		if want != now:
			control.add_theme_color_override(color_item, want)


## A word button is a link; a stepper's side and a picker keep their shape in the new ink.
static func _dress_button(button: Button) -> void:
	# No press on the card takes the keyboard from the game's own keys.
	button.focus_mode = Control.FOCUS_NONE
	_dress_text(button, "font_size", "font_color")
	if button.has_meta(OWN_DRESS_META) or button is LookStyle.LookLink:
		return
	var normal := button.get_theme_stylebox("normal")
	if normal is StyleBoxEmpty or button.has_meta(DRESSED_META) and button.get_meta(DRESSED_META) == normal:
		return
	# A filled box is how the old palette says "chosen" or "the main one": keep that as the wash.
	var plain := HudStyle.button_styleboxes("ghost")["normal"] as StyleBoxFlat
	var chosen: bool = normal is StyleBoxFlat and (normal as StyleBoxFlat).bg_color != plain.bg_color
	var ghost := StyleBoxEmpty.new()
	var wash := StyleBoxFlat.new()
	wash.bg_color = LookStyle.SELECTED_WASH
	var rest: StyleBox = wash if chosen and button.text != "" else ghost
	for item in ["normal", "hover", "disabled"]:
		button.add_theme_stylebox_override(item, rest)
	for item in ["pressed", "hover_pressed"]:
		button.add_theme_stylebox_override(item, wash if button.toggle_mode else rest)
	button.set_meta(DRESSED_META, rest)
	for item in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color"]:
		button.add_theme_color_override(item, LookStyle.INK)
	button.add_theme_color_override("font_disabled_color", LookStyle.OFF)
	button.add_theme_font_override("font", LookStyle.text_font())
	if button.text == "" or STEPPER_GLYPHS.has(button.text) or button is CheckBox \
			or button is OptionButton or button is MenuButton or rest == wash:
		return
	underline(button)


## The new look's one underline under a plain button's word.
static func underline(button: Button) -> void:
	var draw := _draw_underline.bind(button)
	if not button.draw.is_connected(draw):
		button.draw.connect(draw)


static func _draw_underline(button: Button) -> void:
	if button.disabled or button.text == "":
		return
	var font := button.get_theme_font("font")
	var size_px := button.get_theme_font_size("font_size")
	var wide := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x
	var left := (button.size.x - wide) * 0.5
	if button.alignment == HORIZONTAL_ALIGNMENT_LEFT:
		left = 0.0
	var baseline := (button.size.y - font.get_height(size_px)) * 0.5 + font.get_ascent(size_px)
	var y := roundf(baseline + LookStyle.UNDERLINE_GAP) + LookStyle.UNDERLINE_WIDTH * 0.5
	button.draw_line(Vector2(left, y), Vector2(left + wide, y),
		LookStyle.INK if button.is_hovered() else LookStyle.UNDERLINE, LookStyle.UNDERLINE_WIDTH)
