class_name LookStyle
extends RefCounted

## **The new look**: the colours, sizes, fonts and small widgets every new surface is built from. The
## old screens keep `HudStyle`; nothing here reads or changes it. A surface sets `theme()` on its own
## root, never globally. Static helpers only, never instantiated.

## What a piece of text means. `DANGER` is real danger at the game's own lines; `GOLD` is chosen or lit
## on the map; `OFF` is switched off.
enum Tone { INK, QUIET, OFF, DANGER, GOLD }

const INK := Color("f3e8d2")
const QUIET := Color("d2c3a6")
const OFF := Color("b5a488")
const DANGER := Color("ffa587")
const GOLD := Color("e9c46a")
## The panel brown: the glass tint, a solid backing where the map cannot be blurred, and tooltips.
const BROWN := Color(46.0 / 255.0, 33.0 / 255.0, 22.0 / 255.0)
const GLASS_OPACITY := 0.83
## The wash across a selected row.
const SELECTED_WASH := Color(INK, 0.14)
## A link's underline at rest, and the empty part of a bar or a pip.
const UNDERLINE := Color(INK, 0.42)
const TRACK := Color(INK, 0.24)
## Bar fills: straw for the plenty, red for the short part.
const STRAW := Color("e6d3ac")
const SHORT := Color("d24e31")
const PIP_ON := Color("e6d3ac")

# ---- type, in canvas px ------------------------------------------------------
const MIN_FONT_SIZE := 18
const NOTE_SIZE := 18
const SIDE_SIZE := 20
const LINK_SIZE := 20
const VERB_SIZE := 20
const NAME_SIZE := 21
const STEPPER_GLYPH_SIZE := 28
const CLOSE_SIZE := 26
const FIGURE_SIZE := 28
const HEADING_SIZE := 34
const HEADING_WEIGHT := 500

# ---- widgets -----------------------------------------------------------------
## Nothing pressable is shorter than this.
const HIT_HEIGHT := 44
const UNDERLINE_WIDTH := 1.0
## Between a word's baseline and its underline.
const UNDERLINE_GAP := 6.0
const FOCUS_BORDER := 3
## How far the keyboard's outline stands out beside a word.
const FOCUS_OUTSET := 8.0
const CLOSE_HIT := Vector2(54, 48)
const STEPPER_HIT := Vector2(44, 44)
const STEPPER_VALUE_WIDTH := 30
const BAR_HEIGHT := 10.0
const BAR_WIDTH := 190.0
## The mark on a bar: it stands proud of it above and below, with a brown edge so it reads on any fill.
const BAR_MARK_SIZE := Vector2(4, 20)
const BAR_MARK_EDGE := 1.0
const BAR_NO_MARK := -1.0
const PIP_SIZE := Vector2(22, 12)
const PIP_GAP := 6
const PIP_COUNT := 5
const TOOLTIP_PAD := Vector2(14, 10)

## The mark under the chosen word of a few.
const CHOSEN_UNDERLINE := 3.0
const CHOICE_GAP := 14
const CHOICE_META := &"look_choice"
const PREV_GLYPH := "‹"
const NEXT_GLYPH := "›"
const PICK_GAP := 8
const SCROLLBAR_WIDTH := 6.0
## What an adjustable bar snaps to: a twentieth of its length.
const BAR_SNAP := 0.05

const CLOSE_GLYPH := "✕"
const LOWER_GLYPH := "−"
const RAISE_GLYPH := "+"

const FONT_DIR := "res://assets/fonts/alegreya/"
const HEADING_FONT_FILE := FONT_DIR + "Alegreya.ttf"
const TEXT_FONT_FILE := FONT_DIR + "AlegreyaSans-Regular.ttf"
const STRONG_FONT_FILE := FONT_DIR + "AlegreyaSans-Bold.ttf"
const WEIGHT_AXIS := "wght"
const LINING_FIGURES := "lnum"

static var _heading_font: Font = null
static var _text_font: Font = null
static var _strong_font: Font = null
static var _theme: Theme = null


static func heading_font() -> Font:
	if _heading_font == null:
		_heading_font = _make_font(HEADING_FONT_FILE, HEADING_WEIGHT)
	return _heading_font


static func text_font() -> Font:
	if _text_font == null:
		_text_font = _make_font(TEXT_FONT_FILE)
	return _text_font


static func strong_font() -> Font:
	if _strong_font == null:
		_strong_font = _make_font(STRONG_FONT_FILE)
	return _strong_font


## The text face kerns a `1` against the space before it; this much is given back to every word gap.
const WORD_GAP_EXTRA := 2

## Lining figures, the bundled symbol fonts as fallbacks, and for a variable face its weight.
static func _make_font(path: String, weight: int = 0) -> Font:
	var font := FontVariation.new()
	font.base_font = load(path) as Font
	var server := TextServerManager.get_primary_interface()
	font.opentype_features = {server.name_to_tag(LINING_FIGURES): 1}
	font.spacing_space = WORD_GAP_EXTRA if weight == 0 else 0
	if weight > 0:
		font.variation_opentype = {server.name_to_tag(WEIGHT_AXIS): weight}
	SymbolFonts.add_to(font)
	return font


static func color_of(tone: Tone) -> Color:
	match tone:
		Tone.QUIET:
			return QUIET
		Tone.OFF:
			return OFF
		Tone.DANGER:
			return DANGER
		Tone.GOLD:
			return GOLD
	return INK


static func heading(content: String = "", tone: Tone = Tone.INK) -> Label:
	return _label(content, heading_font(), HEADING_SIZE, tone)


static func text(size: int = SIDE_SIZE, tone: Tone = Tone.INK, content: String = "") -> Label:
	return _label(content, text_font(), size, tone)


## A number that leads its column.
static func figure(content: String = "", tone: Tone = Tone.INK) -> Label:
	return _label(content, strong_font(), FIGURE_SIZE, tone)


static func _label(content: String, font: Font, size: int, tone: Tone) -> Label:
	var label := Label.new()
	label.text = content
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", maxi(size, MIN_FONT_SIZE))
	label.add_theme_color_override("font_color", color_of(tone))
	return label


## A pressable word with one thin underline.
static func link(word: String, on_press: Callable = Callable(), size: int = LINK_SIZE) -> LookLink:
	var button := LookLink.new()
	button.text = word
	dress_button(button, text_font(), maxi(size, MIN_FONT_SIZE))
	button.custom_minimum_size.y = HIT_HEIGHT
	if on_press.is_valid():
		button.pressed.connect(on_press)
	return button


## A link that cannot be used now is dim, has no underline, and says why on hover.
static func set_link_enabled(button: Button, enabled: bool, reason: String = "") -> void:
	button.disabled = not enabled
	button.tooltip_text = "" if enabled else reason
	button.queue_redraw()


static func close_button(on_press: Callable = Callable()) -> Button:
	var button := Button.new()
	button.text = CLOSE_GLYPH
	dress_button(button, text_font(), CLOSE_SIZE)
	button.custom_minimum_size = CLOSE_HIT
	if on_press.is_valid():
		button.pressed.connect(on_press)
	return button


static func stepper(value: String = "") -> LookStepper:
	var control := LookStepper.new()
	control.set_value(value)
	return control


## `value` of `maximum`, filled in `tone`'s bar colour, with a mark at `mark` (in the same units)
## unless it is `BAR_NO_MARK`. `Tone.DANGER` fills red, every other tone straw.
static func bar(value: float, maximum: float, mark: float = BAR_NO_MARK, tone: Tone = Tone.INK) -> LookBar:
	var control := LookBar.new()
	control.set_values(value, maximum, mark, tone)
	return control


## Two or three words, the chosen one underlined gold.
static func choices(size: int = LINK_SIZE) -> LookChoices:
	var control := LookChoices.new()
	control.font_px = size
	return control


## `‹ name ›`.
static func pick(size: int = LINK_SIZE) -> LookPick:
	var control := LookPick.new()
	control.setup(size)
	return control


static func pips(filled: int = 0, count: int = PIP_COUNT) -> LookPips:
	var control := LookPips.new()
	control.set_values(filled, count)
	return control


## The stylebox a surface that cannot show the glass stands on.
static func solid_panel() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = BROWN
	box.content_margin_left = TOOLTIP_PAD.x
	box.content_margin_right = TOOLTIP_PAD.x
	box.content_margin_top = TOOLTIP_PAD.y
	box.content_margin_bottom = TOOLTIP_PAD.y
	return box


## Fonts, ink and the tooltip look, for a new surface's root.
## A thin bar in the look's inks, in place of the stock grey one.
static func thin_scrollbar(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	var inks := {"scroll": Color(INK, 0.08), "scroll_focus": Color(INK, 0.08), "grabber": TRACK,
		"grabber_highlight": QUIET, "grabber_pressed": INK}
	for name in inks:
		var box := StyleBoxFlat.new()
		box.bg_color = inks[name]
		box.set_corner_radius_all(int(SCROLLBAR_WIDTH * 0.5))
		box.content_margin_left = SCROLLBAR_WIDTH * 0.5
		box.content_margin_right = SCROLLBAR_WIDTH * 0.5
		bar.add_theme_stylebox_override(name, box)


static func theme() -> Theme:
	if _theme != null:
		return _theme
	_theme = Theme.new()
	_theme.default_font = text_font()
	_theme.default_font_size = SIDE_SIZE
	_theme.set_color("font_color", "Label", INK)
	_theme.set_color("font_color", "Button", INK)
	_theme.set_color("font_hover_color", "Button", INK)
	_theme.set_color("font_pressed_color", "Button", INK)
	_theme.set_color("font_focus_color", "Button", INK)
	_theme.set_color("font_disabled_color", "Button", OFF)
	_theme.set_stylebox("panel", "TooltipPanel", solid_panel())
	_theme.set_font("font", "TooltipLabel", text_font())
	_theme.set_font_size("font_size", "TooltipLabel", NOTE_SIZE)
	_theme.set_color("font_color", "TooltipLabel", INK)
	return _theme


## The width `text` takes on one line; nothing for no text.
static func text_width(text: String, font: Font, size_px: int) -> float:
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x) if text != "" else 0.0


## A button with no box: the word, its ink, and an outline when the keyboard is on it.
static func dress_button(button: Button, font: Font, size: int) -> void:
	button.add_theme_font_override("font", font)
	button.add_theme_font_size_override("font_size", size)
	for name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color"]:
		button.add_theme_color_override(name, INK)
	button.add_theme_color_override("font_disabled_color", OFF)
	for name in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(name, StyleBoxEmpty.new())
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = INK
	focus.set_border_width_all(FOCUS_BORDER)
	focus.expand_margin_left = FOCUS_OUTSET
	focus.expand_margin_right = FOCUS_OUTSET
	button.add_theme_stylebox_override("focus", focus)
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## The underline sits `UNDERLINE_GAP` under the baseline of the word, the width of the word.
## The underline's canvas px on a viewport drawn at `scale`.
static func underline_thickness(scale: float) -> float:
	return maxf(UNDERLINE_WIDTH, 1.0 / maxf(scale, 0.01))


class LookLink:
	extends Button

	## `true` draws no underline.
	var plain := false
	## `true` underlines the word as the chosen one of a switch.
	var marked := false

	func _init() -> void:
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_ENTER_TREE and not get_viewport().size_changed.is_connected(queue_redraw):
			get_viewport().size_changed.connect(queue_redraw)

	func _draw() -> void:
		# A chosen word that cannot be pressed still wears its mark.
		if plain or (disabled and not marked):
			return
		var font := get_theme_font("font")
		var size_px := get_theme_font_size("font_size")
		var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x
		var left := (size.x - wide) * 0.5
		if alignment == HORIZONTAL_ALIGNMENT_LEFT:
			left = 0.0
		elif alignment == HORIZONTAL_ALIGNMENT_RIGHT:
			left = size.x - wide
		# A list's comma is not part of the word underlined.
		wide = font.get_string_size(text.trim_suffix(","), HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x
		if clip_text:
			left = maxf(left, 0.0)
			wide = minf(wide, size.x)
		var baseline := (size.y - font.get_height(size_px)) * 0.5 + font.get_ascent(size_px)
		var y := roundf(baseline + UNDERLINE_GAP) + UNDERLINE_WIDTH * 0.5
		var ink := GOLD if marked else (INK if is_hovered() else UNDERLINE)
		# Never under one screen pixel, or a canvas drawn smaller than the window loses the line.
		var thick := LookStyle.underline_thickness(get_viewport().get_final_transform().get_scale().y)
		draw_rect(Rect2(left, y - UNDERLINE_WIDTH * 0.5, wide, maxf(thick, CHOSEN_UNDERLINE) if marked else thick), ink)


## `− value +`. A side that cannot move is dim and says why on hover.
class LookStepper:
	extends HBoxContainer

	signal lowered
	signal raised

	var lower_button: Button = null
	var raise_button: Button = null
	var value_label: Label = null

	func _init() -> void:
		add_theme_constant_override("separation", 0)
		lower_button = _side(LOWER_GLYPH)
		lower_button.pressed.connect(func() -> void: lowered.emit())
		value_label = LookStyle._label("", LookStyle.strong_font(), NAME_SIZE, Tone.INK)
		value_label.custom_minimum_size.x = STEPPER_VALUE_WIDTH
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		add_child(value_label)
		move_child(lower_button, 0)
		raise_button = _side(RAISE_GLYPH)
		raise_button.pressed.connect(func() -> void: raised.emit())

	func _side(glyph: String) -> Button:
		var button := Button.new()
		button.text = glyph
		LookStyle.dress_button(button, LookStyle.text_font(), STEPPER_GLYPH_SIZE)
		button.custom_minimum_size = STEPPER_HIT
		add_child(button)
		return button

	func set_value(value: String) -> void:
		value_label.text = value

	func set_bounds(can_lower: bool, can_raise: bool, lower_reason: String = "",
			raise_reason: String = "") -> void:
		LookStyle.set_link_enabled(lower_button, can_lower, lower_reason)
		LookStyle.set_link_enabled(raise_button, can_raise, raise_reason)


## `words` is `[{word, chosen, enabled, reason, meta}]`; a press emits that word's `meta`.
class LookChoices:
	extends HBoxContainer

	signal picked(meta: Variant)

	var font_px := LINK_SIZE

	func _init() -> void:
		add_theme_constant_override("separation", CHOICE_GAP)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_words(words: Array) -> void:
		while get_child_count() > words.size():
			var extra := get_child(get_child_count() - 1)
			remove_child(extra)
			extra.queue_free()
		for index in words.size():
			if index >= get_child_count():
				_add_word()
			var button := get_child(index) as LookLink
			var entry: Dictionary = words[index]
			var chosen := bool(entry.get("chosen", false))
			button.text = String(entry["word"])
			button.set_meta(CHOICE_META, entry.get("meta"))
			LookStyle.set_link_enabled(button, bool(entry.get("enabled", true)), String(entry.get("reason", "")))
			if not button.disabled:
				button.tooltip_text = String(entry.get("tooltip", ""))
			var colour := INK if chosen else QUIET
			for name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
					"font_hover_pressed_color"]:
				button.add_theme_color_override(name, colour)
			button.add_theme_color_override("font_disabled_color", INK if chosen else OFF)
			(button as LookLink).marked = chosen
			button.plain = not chosen
			button.queue_redraw()

	## The word now chosen, `""` for none.
	func chosen_word() -> String:
		for child: Node in get_children():
			if (child as LookLink).marked:
				return (child as Button).text
		return ""

	func _add_word() -> void:
		var button := LookStyle.link("", Callable(), font_px)
		button.pressed.connect(func() -> void: picked.emit(button.get_meta(CHOICE_META, null)))
		add_child(button)


## `‹ name ›`: the arrows step, the name opens the whole list.
class LookPick:
	extends HBoxContainer

	signal stepped(direction: int)
	signal opened

	var prev_button: Button = null
	var name_button: Button = null
	var next_button: Button = null

	func setup(size_px: int) -> void:
		add_theme_constant_override("separation", PICK_GAP)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		prev_button = _arrow(PREV_GLYPH, -1)
		name_button = LookStyle.link("", func() -> void: opened.emit(), size_px)
		add_child(name_button)
		next_button = _arrow(NEXT_GLYPH, 1)

	func _arrow(glyph: String, direction: int) -> Button:
		var button := Button.new()
		button.text = glyph
		LookStyle.dress_button(button, LookStyle.text_font(), STEPPER_GLYPH_SIZE)
		button.custom_minimum_size = Vector2(STEPPER_HIT.x * 0.6, STEPPER_HIT.y)
		button.pressed.connect(func() -> void: stepped.emit(direction))
		add_child(button)
		return button

	## `room` is what the whole control may take; a longer name is cut short there.
	func set_pick(label: String, can_step: bool, can_open: bool, room: float = 0.0) -> void:
		name_button.text = label
		prev_button.visible = can_step
		next_button.visible = can_step
		# The name's own width off the font: the button's minimum lags a change of `clip_text`.
		var wide := name_button.get_theme_font("font").get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			name_button.get_theme_font_size("font_size")).x
		var arrows := 0.0
		if can_step:
			arrows = prev_button.get_combined_minimum_size().x + next_button.get_combined_minimum_size().x \
				+ PICK_GAP * 2.0
		var cut := room > 0.0 and wide > room - arrows
		name_button.clip_text = cut
		name_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if cut \
			else TextServer.OVERRUN_NO_TRIMMING
		name_button.custom_minimum_size.x = maxf(room - arrows, 0.0) if cut else 0.0
		LookStyle.set_link_enabled(name_button, can_open)
		name_button.queue_redraw()


## A square-ended bar with an optional mark.
class LookBar:
	extends Control

	## Pressing or dragging an `adjustable` bar asks for that fraction, snapped to `BAR_SNAP`.
	signal asked(fraction: float, committed: bool)

	var adjustable := false
	var _dragging := false
	var _fraction := 0.0
	var _mark := BAR_NO_MARK
	## A goal's mark is gold.
	var mark_ink: Color = INK
	var _fill := STRAW

	func _init() -> void:
		custom_minimum_size = Vector2(BAR_WIDTH, BAR_MARK_SIZE.y)
		mouse_filter = Control.MOUSE_FILTER_PASS

	func set_values(value: float, maximum: float, mark: float, tone: Tone) -> void:
		_fraction = clampf(value / maximum, 0.0, 1.0) if maximum > 0.0 else 0.0
		_mark = clampf(mark / maximum, 0.0, 1.0) if maximum > 0.0 and mark >= 0.0 else BAR_NO_MARK
		_fill = SHORT if tone == Tone.DANGER else STRAW
		queue_redraw()

	func set_adjustable(value: bool) -> void:
		adjustable = value
		mouse_filter = Control.MOUSE_FILTER_STOP if value else Control.MOUSE_FILTER_PASS
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if value else Control.CURSOR_ARROW

	## The mark as a fraction of the bar, `BAR_NO_MARK` without one.
	func mark_fraction() -> float:
		return _mark

	func _gui_input(event: InputEvent) -> void:
		if not adjustable:
			return
		var button := event as InputEventMouseButton
		if button != null and button.button_index == MOUSE_BUTTON_LEFT:
			_dragging = button.pressed
			_ask(button.position.x, not button.pressed)
			accept_event()
			return
		var motion := event as InputEventMouseMotion
		if motion != null and _dragging:
			_ask(motion.position.x, false)
			accept_event()

	func _ask(x: float, committed: bool) -> void:
		var fraction := snappedf(clampf(x / maxf(size.x, 1.0), 0.0, 1.0), BAR_SNAP)
		if not committed:
			_mark = fraction
			queue_redraw()
		asked.emit(fraction, committed)

	func _draw() -> void:
		var top := (size.y - BAR_HEIGHT) * 0.5
		draw_rect(Rect2(0.0, top, size.x, BAR_HEIGHT), TRACK)
		draw_rect(Rect2(0.0, top, size.x * _fraction, BAR_HEIGHT), _fill)
		if _mark >= 0.0:
			var mark := Rect2(Vector2(size.x * _mark - BAR_MARK_SIZE.x * 0.5,
				(size.y - BAR_MARK_SIZE.y) * 0.5), BAR_MARK_SIZE)
			draw_rect(mark.grow(BAR_MARK_EDGE), Color(BROWN, 0.9))
			draw_rect(mark, mark_ink)


## A row of small blocks, `filled` of them lit.
class LookPips:
	extends Control

	var _filled := 0
	var _count := PIP_COUNT

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS

	func set_values(filled: int, count: int = PIP_COUNT) -> void:
		_count = count
		_filled = clampi(filled, 0, count)
		custom_minimum_size = Vector2(count * PIP_SIZE.x + maxi(count - 1, 0) * PIP_GAP, PIP_SIZE.y)
		queue_redraw()

	func _draw() -> void:
		var top := (size.y - PIP_SIZE.y) * 0.5
		for i in range(_count):
			draw_rect(Rect2(Vector2(i * (PIP_SIZE.x + PIP_GAP), top), PIP_SIZE),
				PIP_ON if i < _filled else TRACK)
