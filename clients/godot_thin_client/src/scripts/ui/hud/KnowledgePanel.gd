extends AutoSizingPanel
class_name KnowledgePanel

## **THE KNOWLEDGE SCREEN** (`docs/plan_knowledge_screen.md` §3) — what your people know, what they
## are learning, and what they have earned and are not using. Its own free-floating surface, launched
## from the Band/City panel header's action bar beside the `⚒`.
##
## **NOTHING HERE IS CLICKABLE IN THE TECH-TREE SENSE.** No queue, no research order, no pathing, no
## "next" button. A discovery is earned by PRACTICE — you get Penning by keeping tamed herds, not by
## spending a currency — so a screen that offered a plan would teach the exact opposite of how the game
## works. Selecting a knowledge opens a READING of it and nothing else. If it reads as a planner it has
## taught the wrong thing, and that is the one review question to ask of any change here.
##
## **THREE COLUMNS IN A CARD THAT NEVER CHANGES SIZE** (`#1002`), and TWO when the room is too narrow
## for them (`is_tight()`, chosen by the card's width and never by its content): the tabs and ONE pane,
## which holds the list until a knowledge is selected and then its reading in the list's place.
##
## - **left, the tab list** — `Now`, then one tab per AREA the roster carries, each with a known/total
##   bar, a blue dot if anything in it is new and a `◇` if anything in it is ready to use. Branches grow
##   as ROWS inside an area tab, never as more tabs;
## - **middle** — the Now tab's three sections, an area's domain rows, or (while a header pill is on) that
##   pill's knowledges across every area;
## - **right, the reading** — fixed width and fixed sections, scrolling inside itself if it must.
##
## **THE CARD NEVER BREATHES.** Selecting a knowledge, switching tab and turning a pill on change what is
## INSIDE the card; the card is `PANEL_WIDTH x PANEL_HEIGHT` (narrower or shorter only when the ROOM is),
## and the middle and the reading each scroll inside it, so no content can outgrow it.
##
## **THE FREE-FLOATING CASE, hence `AutoSizingPanel`** (`.claude/rules/client/panel-framework.md`): the
## card is measured against the ROOM — the viewport MINUS every reserved edge strip — so `PanelCard` +
## `DockScrollFit` is the wrong half of the pair and would misbehave silently.
##
## **EVERY LIST IS BUILT FROM `KnowledgeRoster`'S PURE FUNCTIONS**, so a pill's COUNT and its LIST are one
## predicate and the harness asks the roster rather than reading a Label back. This file holds no
## derivation and no copy: the words and the geometry are `HudKnowledgeVocab`'s.
##
## **A ROW, A TAB AND A SECTION ARE `PanelContainer`s WITH `gui_input`, NEVER `Button`s.** A Button is not a
## Container, so a face parented to one is never laid out, and a flat Button ignores its `normal`
## stylebox so a selected state reaches nothing the widget draws.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

## The ✕ was pressed.
signal closed
## A knowledge was selected — its key. The controller does nothing with it but re-render, which is
## what keeps the selection a payload field rather than a second source of truth inside the panel.
signal node_selected(key: String)
## A header pill was pressed — its key. Pressing the one that is on turns it off.
signal pill_selected(key: StringName)
## The pill view's `✕ Clear` was pressed.
signal pill_cleared
## A tab was picked — `TAB_NOW`, or an area's own key.
signal tab_selected(key: StringName)
## The tight form's `‹ <list>` link on a reading was pressed.
signal back_to_list_requested

# ---- the render payload's keys (this panel's contract with its controller) ----------------------
## `[{key, label, domains}]` — `KnowledgeRoster.group_areas`' answer: the domains gathered under their
## SUBJECT AREAS, already pruned of empty domains AND of empty areas, in the order the tabs are drawn.
const PAYLOAD_AREAS := "areas"
## The selected knowledge's key, `""` when nothing is selected.
const PAYLOAD_SELECTED := "selected"
## The live tab: `TAB_NOW` or an area's key.
const PAYLOAD_TAB := "tab"
## The live pill, `PILL_NONE` when none is on.
const PAYLOAD_PILL := "pill"

var _card: PanelContainer = null
var _header: HBoxContainer = null
var _nav: VBoxContainer = null
var _middle_scroll: ScrollContainer = null
var _middle: VBoxContainer = null
var _reading_scroll: ScrollContainer = null
var _reading: VBoxContainer = null
var _fit_pending: bool = false
var _header_title: Label = null
## The hairline between the middle and the reading; the tight form has no use for it.
var _reading_rule: Control = null
## The form the content on screen was BUILT for, so a room that changed knows to rebuild it.
var _built_tight: bool = false
var _built_columns: int = HudKnowledgeVocab.LIST_COLUMNS
## The list's scroll offset, held HERE because the body is rebuilt on every render and the scroll is
## hidden while the tight form shows a reading; and the view (tab, pill) it belongs to.
var _middle_offset: int = 0
var _view_key: String = ""
var _restore_pending: bool = false
## The knowledge the reading's scroll offset belongs to.
var _reading_key: String = ""

## The last payload rendered, so a re-fit after a viewport change has something to measure.
var _payload: Dictionary = {}
## `{knowledge key: [area label, domain label]}` for the roster being drawn — what a row and the
## reading say under a knowledge's name.
var _where: Dictionary = {}

func _ready() -> void:
	super()
	name = "KnowledgePanel"
	# The panel eats its own clicks and only its own: a press on a token must never also select the hex
	# behind it, and a press one pixel outside must still reach `MapView._unhandled_input`.
	mouse_filter = Control.MOUSE_FILTER_STOP
	target_width = HudKnowledgeVocab.PANEL_WIDTH
	min_height = HudKnowledgeVocab.PANEL_MIN_HEIGHT
	bottom_margin = HudKnowledgeVocab.VIEWPORT_MARGIN
	# `_place()` CENTRES this card in its room, so the height fit's ceiling is the room's whole height.
	centred_in_room = true
	visible = false

	_card = PanelContainer.new()
	_card.name = "KnowledgeCard"
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)

	var column := VBoxContainer.new()
	column.name = "KnowledgeColumn"
	column.add_theme_constant_override("separation", 0)
	_card.add_child(column)

	_header = HBoxContainer.new()
	_header.name = "KnowledgeHeader"
	_header.add_theme_constant_override("separation", HudKnowledgeVocab.HEADER_SEPARATION)
	column.add_child(_pad(_header, HudKnowledgeVocab.HEADER_PADDING_H, HudKnowledgeVocab.HEADER_PADDING_V))
	column.add_child(_rule())

	var body := HBoxContainer.new()
	body.name = "KnowledgeBody"
	body.add_theme_constant_override("separation", 0)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)

	_nav = VBoxContainer.new()
	_nav.name = "KnowledgeTabs"
	_nav.add_theme_constant_override("separation", HudKnowledgeVocab.TAB_SEPARATION)
	var nav_pad := _pad(_nav, HudKnowledgeVocab.COLUMN_PADDING, HudKnowledgeVocab.COLUMN_PADDING)
	nav_pad.custom_minimum_size.x = HudKnowledgeVocab.TAB_COLUMN_WIDTH
	body.add_child(nav_pad)
	body.add_child(_vrule())

	_middle_scroll = _scroller("KnowledgeMiddle")
	_middle_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_middle_scroll)
	_middle_scroll.get_v_scroll_bar().changed.connect(_apply_pending_middle_offset)
	_middle = VBoxContainer.new()
	_middle.name = "KnowledgeMiddleBody"
	_middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_middle.add_theme_constant_override("separation", HudKnowledgeVocab.LIST_SECTION_SEPARATION)
	_middle_scroll.add_child(_pad(_middle, HudKnowledgeVocab.MIDDLE_PADDING_H, HudKnowledgeVocab.MIDDLE_PADDING_V,
		true))
	_reading_rule = _vrule()
	body.add_child(_reading_rule)

	_reading_scroll = _scroller("KnowledgeReadingScroll")
	_reading_scroll.custom_minimum_size.x = HudKnowledgeVocab.READING_WIDTH
	body.add_child(_reading_scroll)
	_reading = VBoxContainer.new()
	_reading.name = "KnowledgeReading"
	_reading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reading.add_theme_constant_override("separation", HudKnowledgeVocab.READING_SECTION_SEPARATION)
	_reading_scroll.add_child(_pad(_reading, HudKnowledgeVocab.READING_PADDING, HudKnowledgeVocab.READING_PADDING,
		true))

# ---- public API -------------------------------------------------------------

## Rebuild the whole panel against `payload` (see the `PAYLOAD_*` keys) and show it. The list keeps
## the player's place unless the VIEW (tab or pill) changed or the screen was just opened.
func render(payload: Dictionary) -> void:
	var opened := not visible
	_payload = payload
	var view := "%s|%s" % [payload.get(PAYLOAD_TAB, HudKnowledgeVocab.TAB_NOW),
		payload.get(PAYLOAD_PILL, HudKnowledgeVocab.PILL_NONE)]
	if opened or view != _view_key:
		_middle_offset = 0
	else:
		_remember_middle_offset()
	_view_key = view
	var selected := String(payload.get(PAYLOAD_SELECTED, ""))
	if opened or selected != _reading_key:
		_reading_scroll.scroll_vertical = 0
	_reading_key = selected
	_build()
	# **VISIBLE BEFORE THE FIT**: `Container._sort_children` early-returns on a hidden subtree.
	visible = true
	fit_now()
	_restore_middle_offset()
	refit()

## Whether the screen is (or, at this room, would be) the two-column form.
func is_tight() -> bool:
	return _card_width() < HudKnowledgeVocab.WIDE_MIN_CONTENT_WIDTH + _card_chrome_width()

func dismiss() -> void:
	visible = false
	_payload = {}
	_view_key = ""
	_reading_key = ""
	_middle_offset = 0
	_middle_scroll.scroll_vertical = 0
	_reading_scroll.scroll_vertical = 0
	HudWidgets.clear_children(_header)
	HudWidgets.clear_children(_nav)
	HudWidgets.clear_children(_middle)
	HudWidgets.clear_children(_reading)

func is_open() -> bool:
	return visible

## The `PanelContainer` that DRAWS the card.
func card() -> PanelContainer:
	return _card

## Fit the fixed card to the room, now. `PANEL_WIDTH x PANEL_HEIGHT`, narrowed or shortened only when
## the ROOM is smaller; never a function of what the card holds.
func fit_now() -> void:
	var room := _room()
	# A room that crossed a threshold re-forms the content in place, from the same payload.
	if not _payload.is_empty() and (_built_tight != is_tight() or _built_columns != _list_columns()):
		_remember_middle_offset()
		_build()
		_restore_middle_offset()
	_fit_header()
	target_width = _card_width()
	max_width = target_width
	fit_width(0.0, 0.0)
	max_height = room.size.y
	min_height = minf(HudKnowledgeVocab.PANEL_MIN_HEIGHT, room.size.y)
	fit_to_content(HudKnowledgeVocab.PANEL_HEIGHT, 0.0, null)
	_place()

## Re-fit and re-place after the room moves. Coalesced across one frame.
func refit() -> void:
	if not visible or _fit_pending:
		return
	_fit_pending = true
	await get_tree().process_frame
	_fit_pending = false
	if not visible:
		return
	fit_now()

# ---- the content, in whichever form the card's width asks for ----------------

func _build() -> void:
	_built_tight = is_tight()
	_built_columns = _list_columns()
	var areas: Array = _payload.get(PAYLOAD_AREAS, [])
	var nodes := KnowledgeRoster.flatten_areas(areas)
	_index_where(areas)
	var tab := StringName(_payload.get(PAYLOAD_TAB, HudKnowledgeVocab.TAB_NOW))
	var pill := StringName(_payload.get(PAYLOAD_PILL, HudKnowledgeVocab.PILL_NONE))
	var selected := String(_payload.get(PAYLOAD_SELECTED, ""))
	var node := KnowledgeRoster.find_node(nodes, selected)
	_build_header(nodes, pill)
	_build_tabs(areas, nodes, tab, pill)
	_build_middle(areas, nodes, tab, pill, selected)
	_build_reading(node, _list_name(areas, tab, pill))
	_apply_form(not node.is_empty())

## Show the columns the built form has: all three, or (tight) the list OR the open reading.
func _apply_form(reading_open: bool) -> void:
	_middle_scroll.visible = not (_built_tight and reading_open)
	_reading_rule.visible = not _built_tight
	_reading_scroll.visible = not _built_tight or reading_open
	_reading_scroll.custom_minimum_size.x = 0.0 if _built_tight else HudKnowledgeVocab.READING_WIDTH
	_reading_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _built_tight else Control.SIZE_FILL

## The name of the list a reading was opened over: the pill's, else the tab's.
func _list_name(areas: Array, tab: StringName, pill: StringName) -> String:
	if pill != HudKnowledgeVocab.PILL_NONE:
		return String(HudKnowledgeVocab.PILL_LIST_NAMES.get(pill, ""))
	for area_variant in areas:
		var area: Dictionary = area_variant
		if StringName(String(area[HudKnowledgeVocab.AREA_KEY])) == tab:
			return String(area[HudKnowledgeVocab.AREA_LABEL])
	return HudKnowledgeVocab.TAB_NOW_LABEL

## Rows abreast in the Now and pill lists, off the width the list will have at this card width.
func _list_columns() -> int:
	var width := _card_width() - _card_chrome_width() - HudKnowledgeVocab.TAB_COLUMN_WIDTH \
		- HudKnowledgeVocab.RULE_THICKNESS - 2.0 * HudKnowledgeVocab.MIDDLE_PADDING_H
	if not is_tight():
		width -= HudKnowledgeVocab.READING_WIDTH + HudKnowledgeVocab.RULE_THICKNESS
	return HudKnowledgeVocab.LIST_COLUMNS if width >= HudKnowledgeVocab.LIST_TWO_COLUMN_MIN_WIDTH else 1

func _card_chrome_width() -> float:
	return _card.get_theme_stylebox("panel").get_minimum_size().x

# ---- the list's scroll offset ------------------------------------------------

func _remember_middle_offset() -> void:
	# A hidden scroll, or one still waiting on its restore, holds no place worth taking.
	if _middle_scroll.visible and not _restore_pending:
		_middle_offset = _middle_scroll.scroll_vertical

## Put the list back where it was once the rebuilt body has been laid out. Applied again whenever the
## scrollbar's range changes meanwhile, so an unsorted body cannot leave it clamped to 0.
func _restore_middle_offset() -> void:
	if _restore_pending:
		return
	_restore_pending = true
	_apply_pending_middle_offset()
	# Two frames: the first lays the body out, the second settles the wrapped labels' heights.
	await get_tree().process_frame
	await get_tree().process_frame
	_apply_pending_middle_offset()
	_restore_pending = false

func _apply_pending_middle_offset() -> void:
	if _restore_pending and _middle_scroll.visible:
		_middle_scroll.scroll_vertical = _middle_offset

# ---- header: the title, the three pills, the close ---------------------------

## The stage strip's tab already names the screen, so a header too narrow for the title drops IT and
## never clips the pills or the close.
func _fit_header() -> void:
	if _header_title == null or not is_instance_valid(_header_title):
		return
	var needed := 0.0
	var parts := 0
	for child in _header.get_children():
		needed += (child as Control).get_combined_minimum_size().x
		parts += 1
	needed += maxf(parts - 1, 0) * HudKnowledgeVocab.HEADER_SEPARATION
	_header_title.visible = needed <= _card_width() - _card_chrome_width() \
		- 2.0 * HudKnowledgeVocab.HEADER_PADDING_H

func _build_header(nodes: Array, pill: StringName) -> void:
	HudWidgets.clear_children(_header)
	var title := _label(HudKnowledgeVocab.PANEL_TITLE.to_upper(), HudKnowledgeVocab.TITLE_FONT_SIZE, HudStyle.INK)
	_header.add_child(title)
	_header_title = title
	var pills := HBoxContainer.new()
	pills.add_theme_constant_override("separation", HudKnowledgeVocab.PILL_ROW_SEPARATION)
	_header.add_child(pills)
	for spec in HudKnowledgeVocab.PILLS:
		var key := StringName(spec[HudKnowledgeVocab.FILTER_SPEC_KEY])
		var count := KnowledgeRoster.count_matching(nodes, key)
		var button := Button.new()
		button.text = String(spec[HudKnowledgeVocab.FILTER_SPEC_LABEL]) % count
		button.focus_mode = Control.FOCUS_NONE
		button.disabled = count == 0
		button.set_meta(HudKnowledgeVocab.PILL_META, String(key))
		button.add_theme_font_size_override("font_size", HudKnowledgeVocab.PILL_FONT_SIZE)
		var ink := _pill_ink(key)
		button.add_theme_color_override("font_color", ink)
		button.add_theme_color_override("font_hover_color", ink)
		button.add_theme_color_override("font_pressed_color", ink)
		button.add_theme_color_override("font_disabled_color", HudStyle.INK_FAINT)
		HudStyle.apply_pill_button(button, key == pill)
		button.pressed.connect(func(): pill_selected.emit(key))
		pills.add_child(button)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(spacer)
	var close := Button.new()
	close.text = HudKnowledgeVocab.CLOSE_GLYPH
	close.tooltip_text = HudKnowledgeVocab.CLOSE_TOOLTIP
	close.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(close, "ghost")
	close.pressed.connect(func(): closed.emit())
	_header.add_child(close)

func _pill_ink(key: StringName) -> Color:
	match key:
		HudKnowledgeVocab.FILTER_KNOWN:
			return HudKnowledgeVocab.ink_amber()
		HudKnowledgeVocab.FILTER_READY:
			return HudKnowledgeVocab.ink_ready()
	return HudStyle.INK

# ---- left: the tab list --------------------------------------------------------

func _build_tabs(areas: Array, nodes: Array, tab: StringName, pill: StringName) -> void:
	HudWidgets.clear_children(_nav)
	var live := pill == HudKnowledgeVocab.PILL_NONE
	_nav.add_child(_tab_row(HudKnowledgeVocab.TAB_NOW, HudKnowledgeVocab.TAB_NOW_LABEL,
		HudKnowledgeVocab.TAB_NOW_COUNT_FORMAT % KnowledgeRoster.now_count(nodes), -1.0, false, false,
		live and tab == HudKnowledgeVocab.TAB_NOW))
	for area_variant in areas:
		var area: Dictionary = area_variant
		var key := StringName(String(area[HudKnowledgeVocab.AREA_KEY]))
		var sum := KnowledgeRoster.area_summary(area)
		var total := int(sum["total"])
		var known := int(sum["known"])
		_nav.add_child(_tab_row(key, String(area[HudKnowledgeVocab.AREA_LABEL]),
			HudKnowledgeVocab.TAB_AREA_COUNT_FORMAT % [known, total],
			float(known) / float(maxi(total, 1)), bool(sum["has_new"]), bool(sum["has_ready"]),
			live and tab == key))

## The tab's small mark, left of its name: dim, amber on the open tab. `null` when its art is not made yet.
func _tab_icon(key: StringName, on: bool) -> TextureRect:
	var mark := HudKnowledgeVocab.NOW_MARK if key == HudKnowledgeVocab.TAB_NOW \
		else String(HudKnowledgeVocab.AREA_MARKS.get(key, ""))
	var art := HudSprites.for_mark_optional(mark)
	if art == null:
		return null
	var icon := TextureRect.new()
	icon.texture = art
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(HudKnowledgeVocab.TAB_ICON_SIZE, HudKnowledgeVocab.TAB_ICON_SIZE)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.modulate = HudKnowledgeVocab.ink_amber() if on else HudStyle.INK_DIM
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_meta("tab_icon", mark)
	return icon

func _tab_row(key: StringName, label: String, count_text: String, fill: float,
		has_new: bool, has_ready: bool, on: bool) -> Control:
	var tab := PanelContainer.new()
	tab.set_meta(HudKnowledgeVocab.TAB_META, String(key))
	tab.mouse_filter = Control.MOUSE_FILTER_STOP
	tab.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.SIGNAL_WASH if on else Color(0, 0, 0, 0)
	box.set_corner_radius_all(HudKnowledgeVocab.TAB_CORNER_RADIUS)
	box.border_width_left = HudKnowledgeVocab.TAB_SELECTED_BAR_WIDTH if on else 0
	box.border_color = HudKnowledgeVocab.ink_amber()
	box.content_margin_left = HudKnowledgeVocab.TAB_PADDING_H
	box.content_margin_right = HudKnowledgeVocab.TAB_PADDING_H
	box.content_margin_top = HudKnowledgeVocab.TAB_PADDING_V
	box.content_margin_bottom = HudKnowledgeVocab.TAB_PADDING_V
	tab.add_theme_stylebox_override("panel", box)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", HudKnowledgeVocab.TAB_SEPARATION + 2)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tab.add_child(stack)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(top)
	var icon := _tab_icon(key, on)
	if icon != null:
		top.add_child(icon)
	top.add_child(_label(label, HudKnowledgeVocab.TAB_NAME_FONT_SIZE, HudStyle.INK))
	if has_new:
		var dot := Panel.new()
		dot.custom_minimum_size = Vector2(HudKnowledgeVocab.TAB_DOT_DIAMETER, HudKnowledgeVocab.TAB_DOT_DIAMETER)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var dot_box := StyleBoxFlat.new()
		dot_box.bg_color = HudKnowledgeVocab.ink_new()
		dot_box.set_corner_radius_all(int(HudKnowledgeVocab.TAB_DOT_DIAMETER))
		dot.add_theme_stylebox_override("panel", dot_box)
		dot.set_meta("tab_dot", true)
		top.add_child(dot)
	if has_ready:
		var ready := _label(HudKnowledgeVocab.READY_MARK, HudKnowledgeVocab.TAB_COUNT_FONT_SIZE,
			HudKnowledgeVocab.ink_ready())
		ready.set_meta("tab_ready", true)
		top.add_child(ready)
	if fill < 0.0:
		stack.add_child(_label(count_text, HudKnowledgeVocab.TAB_COUNT_FONT_SIZE, HudStyle.INK_DIM))
	else:
		var bottom := HBoxContainer.new()
		bottom.add_theme_constant_override("separation", 6)
		bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(bottom)
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = fill
		bar.custom_minimum_size = Vector2(0.0, HudKnowledgeVocab.TAB_BAR_HEIGHT)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var back := StyleBoxFlat.new()
		back.bg_color = HudStyle.LINE
		back.set_corner_radius_all(2)
		var front := StyleBoxFlat.new()
		front.bg_color = HudKnowledgeVocab.ink_amber()
		front.set_corner_radius_all(2)
		bar.add_theme_stylebox_override("background", back)
		bar.add_theme_stylebox_override("fill", front)
		bottom.add_child(bar)
		bottom.add_child(_label(count_text, HudKnowledgeVocab.TAB_COUNT_FONT_SIZE, HudStyle.INK_DIM))
	tab.gui_input.connect(func(event: InputEvent):
		if _is_press(event):
			tab_selected.emit(key))
	return tab

# ---- middle -----------------------------------------------------------------------

func _build_middle(areas: Array, nodes: Array, tab: StringName, pill: StringName, selected: String) -> void:
	HudWidgets.clear_children(_middle)
	if pill != HudKnowledgeVocab.PILL_NONE:
		_build_pill_view(areas, pill, selected)
	elif tab == HudKnowledgeVocab.TAB_NOW:
		_build_now(nodes, selected)
	else:
		for area_variant in areas:
			var area: Dictionary = area_variant
			if StringName(String(area[HudKnowledgeVocab.AREA_KEY])) == tab:
				_build_area(area, selected)
				return

func _build_now(nodes: Array, selected: String) -> void:
	var sections := KnowledgeRoster.now_sections(nodes)
	var fresh: Array = sections[HudKnowledgeVocab.FILTER_NEW]
	var coming: Array = sections[HudKnowledgeVocab.FILTER_LEARNING]
	var ready: Array = sections[HudKnowledgeVocab.FILTER_READY]
	if not fresh.is_empty():
		_middle.add_child(_section(HudKnowledgeVocab.FILTER_NEW, HudKnowledgeVocab.SECTION_NEW_TITLE, "",
			HudKnowledgeVocab.ink_new(), fresh, selected, HudKnowledgeVocab.FILTER_NEW))
	_middle.add_child(_section(HudKnowledgeVocab.FILTER_LEARNING, HudKnowledgeVocab.SECTION_COMING_TITLE,
		HudKnowledgeVocab.SECTION_COMING_SUB, HudKnowledgeVocab.ink_amber(), coming, selected,
		HudKnowledgeVocab.FILTER_LEARNING))
	if not ready.is_empty():
		_middle.add_child(_section(HudKnowledgeVocab.FILTER_READY, HudKnowledgeVocab.SECTION_READY_TITLE,
			HudKnowledgeVocab.SECTION_READY_SUB, HudKnowledgeVocab.ink_ready(), ready, selected,
			HudKnowledgeVocab.FILTER_READY))

func _build_pill_view(areas: Array, pill: StringName, selected: String) -> void:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	_middle.add_child(head)
	var blurb := _label(_pill_blurb(pill), HudKnowledgeVocab.BLURB_FONT_SIZE, HudStyle.INK_DIM)
	blurb.set_meta(HudKnowledgeVocab.BLURB_META, String(pill))
	blurb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(blurb)
	var clear := Button.new()
	clear.text = HudKnowledgeVocab.PILL_CLEAR_LABEL
	clear.focus_mode = Control.FOCUS_NONE
	clear.set_meta(HudKnowledgeVocab.CLEAR_META, true)
	HudStyle.apply_button(clear, "ghost")
	clear.pressed.connect(func(): pill_cleared.emit())
	head.add_child(clear)
	for group in KnowledgeRoster.pill_groups(areas, pill):
		var held: Array = group[HudKnowledgeVocab.DOMAIN_NODES]
		_middle.add_child(_section(StringName(String(group[HudKnowledgeVocab.AREA_KEY])),
			String(group[HudKnowledgeVocab.AREA_LABEL]).to_upper(),
			HudKnowledgeVocab.PILL_AREA_COUNT_FORMAT % held.size(), HudStyle.INK_DIM, held, selected, pill))

func _pill_blurb(pill: StringName) -> String:
	for spec in HudKnowledgeVocab.PILLS:
		if StringName(spec[HudKnowledgeVocab.FILTER_SPEC_KEY]) == pill:
			return String(spec[HudKnowledgeVocab.FILTER_SPEC_BLURB])
	return ""

## One titled section of rows in a two-column grid. `mode` picks each row's line and figure.
func _section(key: StringName, title: String, sub: String, ink: Color, held: Array, selected: String,
		mode: StringName) -> Control:
	var section := VBoxContainer.new()
	section.set_meta(HudKnowledgeVocab.SECTION_META, String(key))
	section.add_theme_constant_override("separation", HudKnowledgeVocab.SECTION_HEAD_SEPARATION)
	var head: Container = HFlowContainer.new() if _built_tight else HBoxContainer.new()
	head.add_theme_constant_override("h_separation" if _built_tight else "separation",
		HudKnowledgeVocab.SECTION_HEAD_SEPARATION)
	head.add_child(_label(title, HudKnowledgeVocab.SECTION_TITLE_FONT_SIZE, ink))
	if sub != "":
		head.add_child(_label(sub, HudKnowledgeVocab.SECTION_SUB_FONT_SIZE, HudStyle.INK_DIM))
	section.add_child(head)
	if held.is_empty():
		var empty := _label(HudKnowledgeVocab.COMING_ALONG_EMPTY, HudKnowledgeVocab.BLURB_FONT_SIZE,
			HudStyle.INK_DIM)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		section.add_child(empty)
		return section
	var grid := GridContainer.new()
	grid.columns = _built_columns
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", HudKnowledgeVocab.LIST_GAP)
	grid.add_theme_constant_override("v_separation", HudKnowledgeVocab.LIST_GAP)
	section.add_child(grid)
	for node_variant in held:
		grid.add_child(_row(node_variant as Dictionary, mode, selected))
	return section

## One row: a small token, `Name · Area`, one line of text and a figure on the right.
func _row(node: Dictionary, mode: StringName, selected: String) -> Control:
	var key := String(node[HudKnowledgeVocab.NODE_KEY])
	var row := PanelContainer.new()
	row.set_meta(HudKnowledgeVocab.ROW_META, key)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.custom_minimum_size.x = 0.0
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.READOUT_BG
	box.set_corner_radius_all(HudKnowledgeVocab.ROW_CORNER_RADIUS)
	box.set_border_width_all(HudKnowledgeVocab.ROW_BORDER_WIDTH)
	box.border_color = HudKnowledgeVocab.ink_new() if key == selected else HudStyle.LINE
	box.content_margin_left = HudKnowledgeVocab.LIST_ROW_PADDING_H
	box.content_margin_right = HudKnowledgeVocab.LIST_ROW_PADDING_H
	box.content_margin_top = HudKnowledgeVocab.LIST_ROW_PADDING_V
	box.content_margin_bottom = HudKnowledgeVocab.LIST_ROW_PADDING_V
	row.add_theme_stylebox_override("panel", box)
	var line_box := HBoxContainer.new()
	line_box.add_theme_constant_override("separation", HudKnowledgeVocab.LIST_ROW_SEPARATION)
	line_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line_box)
	var token := KnowledgeToken.new()
	token.configure(node, HudKnowledgeVocab.TOKEN_DIAMETER_ROW, HudKnowledgeVocab.TOKEN_GLYPH_FONT_SIZE_ROW,
		false, false)
	token.mouse_filter = Control.MOUSE_FILTER_IGNORE
	token.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line_box.add_child(token)
	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", HudKnowledgeVocab.LIST_ROW_TEXT_SEPARATION)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line_box.add_child(text)
	var area_label := String((_where.get(key, ["", ""]) as Array)[0])
	var name_label := _label(HudKnowledgeVocab.ROW_NAME_FORMAT % [node[HudKnowledgeVocab.NODE_LABEL], area_label],
		HudKnowledgeVocab.ROW_NAME_FONT_SIZE, HudStyle.INK)
	_clip(name_label)
	text.add_child(name_label)
	var line := HudKnowledgeVocab.row_line(node, mode)
	var line_label := _label(line, HudKnowledgeVocab.ROW_LINE_FONT_SIZE, HudStyle.INK_DIM)
	_clip(line_label)
	line_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line_label.max_lines_visible = HudKnowledgeVocab.ROW_LINE_MAX_LINES
	line_label.tooltip_text = line
	line_label.mouse_filter = Control.MOUSE_FILTER_PASS
	text.add_child(line_label)
	var figure := _figure(node, mode)
	if figure[0] != "":
		var fig_label := _label(String(figure[0]), HudKnowledgeVocab.ROW_FIGURE_FONT_SIZE, figure[1])
		fig_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line_box.add_child(fig_label)
	row.gui_input.connect(func(event: InputEvent):
		if _is_press(event):
			node_selected.emit(key))
	return row

## `[text, ink]` — the figure on the right of a row, by the list it sits in.
func _figure(node: Dictionary, mode: StringName) -> Array:
	match mode:
		HudKnowledgeVocab.FILTER_NEW:
			return [HudKnowledgeVocab.FIGURE_NEW, HudKnowledgeVocab.ink_new()]
		HudKnowledgeVocab.FILTER_READY:
			return [HudKnowledgeVocab.READY_MARK, HudKnowledgeVocab.ink_ready()]
		HudKnowledgeVocab.FILTER_LEARNING:
			return [HudKnowledgeVocab.PERCENT_FORMAT % int(round(
				float(node[HudKnowledgeVocab.NODE_PROGRESS]) * 100.0)), HudKnowledgeVocab.ink_amber()]
	return ["", HudStyle.INK]

func _build_area(area: Dictionary, selected: String) -> void:
	var key := StringName(String(area[HudKnowledgeVocab.AREA_KEY]))
	var blurb := HudKnowledgeVocab.area_blurb(key)
	if blurb != "":
		var line := _label(blurb, HudKnowledgeVocab.BLURB_FONT_SIZE, HudStyle.INK_DIM)
		line.set_meta(HudKnowledgeVocab.BLURB_META, String(key))
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_middle.add_child(line)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 0)
	_middle.add_child(rows)
	for domain_variant in area[HudKnowledgeVocab.AREA_DOMAINS]:
		rows.add_child(_domain_row(domain_variant as Dictionary, selected))

## One domain: its label on the left, its tokens along a path. A LADDER draws a connector between
## successive tokens that turns amber once the previous step is known; a FAN draws loose tokens.
func _domain_row(domain: Dictionary, selected: String) -> Control:
	var is_ladder := String(domain[HudKnowledgeVocab.DOMAIN_SHAPE]) == HudKnowledgeVocab.DOMAIN_SHAPE_LADDER
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	holder.set_meta(HudKnowledgeVocab.DOMAIN_META, String(domain[HudKnowledgeVocab.DOMAIN_KEY]))
	holder.add_child(_rule(HudStyle.LINE_SOFT))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudKnowledgeVocab.DOMAIN_ROW_SEPARATION)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_top", HudKnowledgeVocab.DOMAIN_ROW_PADDING_V)
	margin.add_theme_constant_override("margin_bottom", HudKnowledgeVocab.DOMAIN_ROW_PADDING_V)
	margin.add_child(row)
	holder.add_child(margin)
	var name_label := _label(String(domain[HudKnowledgeVocab.DOMAIN_LABEL]).to_upper(),
		HudKnowledgeVocab.DOMAIN_HEAD_FONT_SIZE, HudStyle.INK_DIM)
	name_label.custom_minimum_size.x = HudKnowledgeVocab.DOMAIN_LABEL_WIDTH
	name_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	name_label.add_theme_constant_override("line_spacing", 0)
	var label_pad := MarginContainer.new()
	label_pad.add_theme_constant_override("margin_top", int(HudKnowledgeVocab.TOKEN_DIAMETER * 0.3))
	label_pad.add_child(name_label)
	row.add_child(label_pad)
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 0)
	flow.add_theme_constant_override("v_separation", HudKnowledgeVocab.CELL_ROW_GAP)
	row.add_child(flow)
	var previous: Dictionary = {}
	for node_variant in domain[HudKnowledgeVocab.DOMAIN_NODES]:
		var node := node_variant as Dictionary
		flow.add_child(_cell(node, previous, is_ladder, selected))
		previous = node
	return holder

## One token with its name and percent beneath; on a ladder, the connector to the previous token rides
## in the same cell so a wrapped row never strands one.
func _cell(node: Dictionary, previous: Dictionary, is_ladder: bool, selected: String) -> Control:
	var key := String(node[HudKnowledgeVocab.NODE_KEY])
	var cell := HBoxContainer.new()
	cell.add_theme_constant_override("separation", 0)
	if is_ladder and not previous.is_empty():
		var connector := Control.new()
		connector.custom_minimum_size = Vector2(0.0, HudKnowledgeVocab.TOKEN_DIAMETER)
		connector.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var done := String(previous[HudKnowledgeVocab.NODE_STATE]) == HudKnowledgeVocab.NODE_STATE_KNOWN
		connector.set_meta(HudKnowledgeVocab.CONNECTOR_META, true)
		connector.set_meta(HudKnowledgeVocab.META_DONE, done)
		var line := ColorRect.new()
		line.color = HudKnowledgeVocab.ink_amber() if done else HudStyle.LINE
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.position = Vector2(-HudKnowledgeVocab.CONNECTOR_REACH,
			(HudKnowledgeVocab.TOKEN_DIAMETER - HudKnowledgeVocab.CONNECTOR_THICKNESS) * 0.5)
		line.size = Vector2(HudKnowledgeVocab.CONNECTOR_REACH * 2.0, HudKnowledgeVocab.CONNECTOR_THICKNESS)
		connector.add_child(line)
		cell.add_child(connector)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", HudKnowledgeVocab.CELL_SEPARATION)
	stack.custom_minimum_size.x = HudKnowledgeVocab.TOKEN_CELL_WIDTH
	cell.add_child(stack)
	var token := KnowledgeToken.new()
	token.configure(node, HudKnowledgeVocab.TOKEN_DIAMETER, HudKnowledgeVocab.TOKEN_GLYPH_FONT_SIZE,
		key == selected, true)
	token.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	token.pressed.connect(func(k: String): node_selected.emit(k))
	stack.add_child(token)
	var state := String(node[HudKnowledgeVocab.NODE_STATE])
	var name_ink := HudStyle.INK_FAINT if state == HudKnowledgeVocab.NODE_STATE_NOT_BEGUN else HudStyle.INK
	var name_label := _label(String(node[HudKnowledgeVocab.NODE_LABEL]), HudKnowledgeVocab.TOKEN_NAME_FONT_SIZE,
		name_ink)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.custom_minimum_size.x = HudKnowledgeVocab.TOKEN_CELL_WIDTH
	stack.add_child(name_label)
	if state == HudKnowledgeVocab.NODE_STATE_LEARNING:
		var figure := _label(HudKnowledgeVocab.PERCENT_FORMAT % int(round(
			float(node[HudKnowledgeVocab.NODE_PROGRESS]) * 100.0)), HudKnowledgeVocab.TOKEN_FIGURE_FONT_SIZE,
			HudKnowledgeVocab.ink_amber())
		figure.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		stack.add_child(figure)
	return cell

# ---- right: the reading ---------------------------------------------------------------

func _build_reading(node: Dictionary, list_name: String) -> void:
	HudWidgets.clear_children(_reading)
	_reading.set_meta(HudKnowledgeVocab.READING_META, String(node.get(HudKnowledgeVocab.NODE_KEY, "")))
	if node.is_empty():
		# The tight form shows the list instead, so it never draws the invitation to pick.
		if _built_tight:
			return
		var empty := _label(HudKnowledgeVocab.READING_EMPTY, HudKnowledgeVocab.BLURB_FONT_SIZE, HudStyle.INK_DIM)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_reading.add_child(empty)
		return
	if _built_tight:
		_reading.add_child(_back_to_list_link(list_name))
	var key := String(node[HudKnowledgeVocab.NODE_KEY])
	var where: Array = _where.get(key, ["", ""])
	# the header: big token, name, `Area · Branch`, state line
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudKnowledgeVocab.READING_TOKEN_GAP)
	var token := KnowledgeToken.new()
	token.configure(node, HudKnowledgeVocab.TOKEN_DIAMETER_READING, HudKnowledgeVocab.TOKEN_GLYPH_FONT_SIZE_READING,
		false, false)
	token.mouse_filter = Control.MOUSE_FILTER_IGNORE
	token.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(token)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", HudKnowledgeVocab.LIST_ROW_TEXT_SEPARATION + 2)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	var name_label := _label(String(node[HudKnowledgeVocab.NODE_LABEL]), HudKnowledgeVocab.READING_NAME_FONT_SIZE,
		HudStyle.INK)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	names.add_child(name_label)
	names.add_child(_label(HudKnowledgeVocab.READING_WHERE_FORMAT % [where[0], where[1]],
		HudKnowledgeVocab.READING_WHERE_FONT_SIZE, HudStyle.INK_DIM))
	var state_ink := HudStyle.INK
	match String(node[HudKnowledgeVocab.NODE_STATE]):
		HudKnowledgeVocab.NODE_STATE_KNOWN:
			state_ink = HudKnowledgeVocab.ink_new() if bool(node[HudKnowledgeVocab.NODE_NEW]) \
				else HudKnowledgeVocab.ink_amber()
		HudKnowledgeVocab.NODE_STATE_LEARNING:
			state_ink = HudKnowledgeVocab.ink_amber()
		_:
			state_ink = HudStyle.INK_FAINT
	names.add_child(_label(HudKnowledgeVocab.state_line(node), HudKnowledgeVocab.READING_STATE_FONT_SIZE,
		state_ink))
	_reading.add_child(head)

	# LETS YOUR PEOPLE
	var lets := _reading_block(HudKnowledgeVocab.READING_HEAD_LETS)
	var verbs: Array = node[HudKnowledgeVocab.NODE_VERB]
	if not verbs.is_empty():
		# One chip each, side by side.
		var chips := HBoxContainer.new()
		chips.add_theme_constant_override("separation", HudKnowledgeVocab.VERB_CHIP_SEPARATION)
		for verb in verbs:
			chips.add_child(_verb_chip(String(verb)))
		lets.add_child(chips)
	var note := String(node[HudKnowledgeVocab.NODE_NOTE])
	if note != "":
		lets.add_child(_body(note, HudStyle.INK, HudKnowledgeVocab.READING_BODY_FONT_SIZE))

	# LEARNED BY: the checklist, then the pace, then the contact line
	var learned := _reading_block(HudKnowledgeVocab.READING_HEAD_LEARNED_BY)
	var checklist := VBoxContainer.new()
	checklist.add_theme_constant_override("separation", HudKnowledgeVocab.REQ_SEPARATION)
	learned.add_child(checklist)
	for req_variant in node[HudKnowledgeVocab.NODE_REQS]:
		checklist.add_child(_requirement(req_variant as Dictionary))
	var pace := HudKnowledgeVocab.pace_line(node)
	if pace != "":
		var pace_label := _body(pace, HudStyle.INK_DIM, HudKnowledgeVocab.READING_PACE_FONT_SIZE)
		pace_label.set_meta(HudKnowledgeVocab.PACE_META, key)
		learned.add_child(pace_label)
	var contact := HudKnowledgeVocab.contact_text(node)
	if contact != "":
		var contact_label := _body("%s %s" % [HudKnowledgeVocab.CONTACT_MARK, contact],
			HudKnowledgeVocab.ink_new(), HudKnowledgeVocab.READING_CONTACT_FONT_SIZE)
		contact_label.set_meta(HudKnowledgeVocab.CONTACT_META, key)
		learned.add_child(contact_label)

	# IN USE — known and askable only. KNOWN BY (teaching) is not built and draws nothing.
	var in_use := HudKnowledgeVocab.in_use_line(node)
	if in_use != "":
		var use_block := _reading_block(HudKnowledgeVocab.READING_HEAD_IN_USE)
		var use_ink := HudKnowledgeVocab.ink_ready() if bool(node[HudKnowledgeVocab.NODE_UNSPENT]) \
			else HudStyle.INK
		use_block.add_child(_body(in_use, use_ink, HudKnowledgeVocab.READING_BODY_FONT_SIZE))

func _back_to_list_link(list_name: String) -> Button:
	var link := Button.new()
	link.text = HudKnowledgeVocab.BACK_TO_LIST_FORMAT % list_name
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.set_meta(HudKnowledgeVocab.BACK_TO_LIST_META, true)
	link.add_theme_font_size_override("font_size", HudKnowledgeVocab.PILL_FONT_SIZE)
	HudStyle.apply_link_button(link, HudStyle.INK_DIM)
	link.pressed.connect(func(): back_to_list_requested.emit())
	return link

## A titled block in the reading; returns the VBox to fill.
func _reading_block(head: String) -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudKnowledgeVocab.READING_HEAD_SEPARATION)
	block.set_meta(HudKnowledgeVocab.READING_PART_META, head)
	block.add_child(_label(head, HudKnowledgeVocab.READING_HEAD_FONT_SIZE, HudStyle.INK_DIM))
	_reading.add_child(block)
	return block

func _verb_chip(verb: String) -> Control:
	var chip := PanelContainer.new()
	chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var box := StyleBoxFlat.new()
	var amber := HudKnowledgeVocab.ink_amber()
	box.bg_color = Color(amber.r, amber.g, amber.b, 0.14)
	box.border_color = Color(amber.r, amber.g, amber.b, 0.5)
	box.set_border_width_all(1)
	box.set_corner_radius_all(HudKnowledgeVocab.TAB_CORNER_RADIUS)
	box.content_margin_left = HudKnowledgeVocab.VERB_CHIP_PADDING_H
	box.content_margin_right = HudKnowledgeVocab.VERB_CHIP_PADDING_H
	box.content_margin_top = HudKnowledgeVocab.VERB_CHIP_PADDING_V
	box.content_margin_bottom = HudKnowledgeVocab.VERB_CHIP_PADDING_V
	chip.add_theme_stylebox_override("panel", box)
	var label := _label(verb, HudKnowledgeVocab.VERB_CHIP_FONT_SIZE, amber)
	label.set_meta("verb_chip", verb)
	chip.add_child(label)
	return chip

## One checklist line: a mark (✓ amber when done, an empty ring when not), the label, its own figure,
## and a bar while it is partly done.
func _requirement(req: Dictionary) -> Control:
	var done := bool(req[HudKnowledgeVocab.REQ_DONE])
	var fraction := float(req[HudKnowledgeVocab.REQ_FRACTION])
	var amber := HudKnowledgeVocab.ink_amber()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudKnowledgeVocab.TAB_SEPARATION + 2)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	column.add_child(line)
	var mark := PanelContainer.new()
	mark.custom_minimum_size = Vector2(HudKnowledgeVocab.REQ_MARK_DIAMETER, HudKnowledgeVocab.REQ_MARK_DIAMETER)
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var mark_box := StyleBoxFlat.new()
	mark_box.set_corner_radius_all(int(HudKnowledgeVocab.REQ_MARK_DIAMETER))
	if done:
		mark_box.bg_color = amber
	else:
		mark_box.bg_color = Color(0, 0, 0, 0)
		mark_box.set_border_width_all(2)
		mark_box.border_color = HudStyle.INK_FAINT
	mark.add_theme_stylebox_override("panel", mark_box)
	if done:
		var tick := _label(HudKnowledgeVocab.REQ_DONE_MARK, HudKnowledgeVocab.REQ_MARK_FONT_SIZE,
			HudKnowledgeVocab.ink_on_amber())
		tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tick.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		mark.add_child(tick)
	mark.set_meta(HudKnowledgeVocab.META_DONE, done)
	line.add_child(mark)
	var text := _label(String(req[HudKnowledgeVocab.REQ_LABEL]), HudKnowledgeVocab.REQ_FONT_SIZE, HudStyle.INK)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.add_child(text)
	var figure := String(req[HudKnowledgeVocab.REQ_FIGURE])
	if figure != "":
		line.add_child(_label(figure, HudKnowledgeVocab.REQ_FIGURE_FONT_SIZE, amber))
	if not done and fraction > 0.0:
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = fraction
		bar.custom_minimum_size = Vector2(0.0, HudKnowledgeVocab.REQ_BAR_HEIGHT)
		var back := StyleBoxFlat.new()
		back.bg_color = HudStyle.LINE
		back.set_corner_radius_all(3)
		var front := StyleBoxFlat.new()
		front.bg_color = amber
		front.set_corner_radius_all(3)
		bar.add_theme_stylebox_override("background", back)
		bar.add_theme_stylebox_override("fill", front)
		var indent := MarginContainer.new()
		indent.add_theme_constant_override("margin_left", HudKnowledgeVocab.REQ_BAR_INDENT)
		indent.add_child(bar)
		column.add_child(indent)
	return column

# ---- small builders -----------------------------------------------------------------

## `{knowledge key: [area label, domain label]}` off the grouped payload.
func _index_where(areas: Array) -> void:
	_where = {}
	for area_variant in areas:
		var area: Dictionary = area_variant
		for domain_variant in area[HudKnowledgeVocab.AREA_DOMAINS]:
			var domain: Dictionary = domain_variant
			for node_variant in domain[HudKnowledgeVocab.DOMAIN_NODES]:
				_where[String((node_variant as Dictionary)[HudKnowledgeVocab.NODE_KEY])] = [
					String(area[HudKnowledgeVocab.AREA_LABEL]), String(domain[HudKnowledgeVocab.DOMAIN_LABEL])]

func _label(text: String, font_size: int, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

func _body(text: String, ink: Color, font_size: int) -> Label:
	var label := _label(text, font_size, ink)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

## A one-line label that trims with an ellipsis rather than widening its row.
func _clip(label: Label) -> void:
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size.x = 0.0

func _is_press(event: InputEvent) -> bool:
	return event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
		and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT

func _scroller(node_name: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = node_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return scroll

func _rule(color: Color = HudStyle.LINE) -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudKnowledgeVocab.RULE_THICKNESS)
	var box := StyleBoxFlat.new()
	box.bg_color = color
	rule.add_theme_stylebox_override("panel", box)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule

func _vrule() -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(HudKnowledgeVocab.RULE_THICKNESS, 0.0)
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.LINE
	rule.add_theme_stylebox_override("panel", box)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule

## Wrap `content` in padding; `fill` makes the wrapper take its parent's width (for a scroll body).
func _pad(content: Control, padding_h: int, padding_v: int, fill: bool = false) -> MarginContainer:
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_left", padding_h)
	host.add_theme_constant_override("margin_right", padding_h)
	host.add_theme_constant_override("margin_top", padding_v)
	host.add_theme_constant_override("margin_bottom", padding_v)
	if fill:
		host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(content)
	return host

# ---- geometry ---------------------------------------------------------------

## The room the card may use — the viewport MINUS every reserved edge strip and every overlay.
func _room() -> Rect2:
	return available_room(HudKnowledgeVocab.VIEWPORT_MARGIN)

func _place() -> void:
	var room := _room()
	position = Vector2(
		room.position.x + maxf((room.size.x - size.x) * 0.5, 0.0),
		room.position.y + maxf((room.size.y - size.y) * 0.5, 0.0))

## **THE WIDTH THE CARD WILL BE**: the nominal `PANEL_WIDTH`, narrowed only when the ROOM itself is
## narrower, floored at `PANEL_MIN_WIDTH`.
func _card_width() -> float:
	return clampf(_room().size.x, HudKnowledgeVocab.PANEL_MIN_WIDTH, HudKnowledgeVocab.PANEL_WIDTH)
