class_name PanelTabs
extends RefCounted

## **THE ONE PAGE TAB** (`.claude/rules/client/hud-modules.md` → "Page tabs"): the Band/City panel's narrow tab bar, the
## unit panel's Unit / Orders / Equipment row and Production's goods and What to make rows are all built here.
## All-`static`: a tab is built for one render and holds no state; a press calls `on_press` a frame later, because
## every caller answers a press by rebuilding the row the tab stands in.
##
## A tab is its icon above its word, centred, and the tabs of a row share it equally. The OPEN tab wears the panel
## body's ground, a border on three sides with rounded top corners and an accent along the top, with nothing under it,
## so it joins the page below. A CLOSED tab is darker and dimmer, with the row's rule running beneath it. Both states
## have the same margins, so selecting never moves anything.

const WORD_NAME := "Text"
const ICON_NAME := "Mark"
const BADGE_NAME := "Badge"
const OPEN_META := &"panel_tab_open"

const WORD_FONT_SIZE := 13
const ICON_SIZE := 20
const ICON_WORD_GAP := 2
const CORNER_RADIUS := 6
const BORDER_WIDTH := 1
const RULE_THICKNESS := 1.0
const ACCENT_THICKNESS := 2.0
const PADDING_H := 2
## Holds the badge's `BADGE_LIFT` clear of the open tab's accent.
const PADDING_TOP := 6
const PADDING_BOTTOM := 4
const CLOSED_ICON_ALPHA := 0.55
## How far a hovered closed tab's fill moves from the closed ground toward the open one.
const HOVER_MIX := 0.6
const BADGE_FONT_SIZE := 10
const BADGE_CORNER_RADIUS := 7
const BADGE_PADDING_H := 3
const BADGE_PADDING_V := 0
## How much of the badge lies over the icon's right edge, and how far it stands above the icon's top. The badge takes
## no width, and its foot stays above the word.
const BADGE_OVERLAP := 8.0
const BADGE_LIFT := 4.0

## A row the tabs fill. No gap: the closed tabs' rules join into one line.
static func row() -> HBoxContainer:
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 0)
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return tabs

## `icon` null is a word-only tab. `badge` is `{text, hot}`; an empty Dictionary or an empty text is no badge.
static func tab(node_name: String, word: String, icon: Texture2D, open: bool, on_press: Callable,
		badge: Dictionary = {}) -> PanelContainer:
	var cell := PanelContainer.new()
	cell.name = node_name
	cell.set_meta(OPEN_META, open)
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	cell.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	cell.tooltip_text = word
	cell.add_theme_stylebox_override("panel", _stylebox(open, false))
	cell.draw.connect(_draw_edges.bind(cell, open))

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.alignment = BoxContainer.ALIGNMENT_END
	column.add_theme_constant_override("separation", ICON_WORD_GAP)
	cell.add_child(column)

	var badge_text := String(badge.get("text", ""))
	if icon != null or badge_text != "":
		column.add_child(_mark(icon, open, badge_text, bool(badge.get("hot", false))))

	var label := Label.new()
	label.name = WORD_NAME
	label.text = word
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", WORD_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK if open else HudStyle.INK_DIM)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(label)

	if not open:
		cell.mouse_entered.connect(func() -> void:
			cell.add_theme_stylebox_override("panel", _stylebox(false, true))
			label.add_theme_color_override("font_color", HudStyle.INK))
		cell.mouse_exited.connect(func() -> void:
			cell.add_theme_stylebox_override("panel", _stylebox(false, false))
			label.add_theme_color_override("font_color", HudStyle.INK_DIM))
	cell.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			# Consumed BEFORE the handler runs: it rebuilds the row, and a press whose target vanished falls
			# through to whatever is behind it.
			cell.accept_event()
			on_press.call_deferred())
	return cell

## The icon's slot, `ICON_SIZE` square, with the count badge laid over its top-right corner. A plain `Control`, so
## the badge adds nothing to the tab's minimum.
static func _mark(icon: Texture2D, open: bool, badge_text: String, hot: bool) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if icon != null:
		var art := TextureRect.new()
		art.name = ICON_NAME
		art.texture = icon
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		# Untinted: the art is multi-tone, so a closed tab's icon is dimmed by alpha alone.
		art.modulate.a = 1.0 if open else CLOSED_ICON_ALPHA
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(art)
	if badge_text != "":
		var pill := _badge(badge_text, hot)
		pill.position = Vector2(float(ICON_SIZE) - BADGE_OVERLAP, -BADGE_LIFT)
		slot.add_child(pill)
	return slot

## The small rounded count pill: WARN-filled when the caller marked it hot, else a quiet LINE_SOFT chip.
static func _badge(text: String, hot: bool) -> PanelContainer:
	var pill := PanelContainer.new()
	pill.name = BADGE_NAME
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.WARN if hot else HudStyle.LINE_SOFT
	box.set_corner_radius_all(BADGE_CORNER_RADIUS)
	box.content_margin_left = BADGE_PADDING_H
	box.content_margin_right = BADGE_PADDING_H
	box.content_margin_top = BADGE_PADDING_V
	box.content_margin_bottom = BADGE_PADDING_V
	pill.add_theme_stylebox_override("panel", box)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", BADGE_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.GROUND if hot else HudStyle.INK_DIM)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(label)
	return pill

static func _stylebox(open: bool, hovered: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	if open:
		box.bg_color = HudStyle.PANEL_SOLID
		box.border_color = HudStyle.LINE
	else:
		box.bg_color = HudStyle.GROUND.lerp(HudStyle.PANEL_SOLID, HOVER_MIX) if hovered else HudStyle.GROUND
		box.border_color = HudStyle.LINE_SOFT
	box.border_width_left = BORDER_WIDTH
	box.border_width_top = BORDER_WIDTH
	box.border_width_right = BORDER_WIDTH
	box.corner_radius_top_left = CORNER_RADIUS
	box.corner_radius_top_right = CORNER_RADIUS
	box.content_margin_left = PADDING_H
	box.content_margin_right = PADDING_H
	box.content_margin_top = PADDING_TOP
	box.content_margin_bottom = PADDING_BOTTOM
	return box

## What one `StyleBoxFlat` cannot say: the open tab's accent in a second colour, the closed tab's rule under it.
static func _draw_edges(cell: PanelContainer, open: bool) -> void:
	if open:
		cell.draw_rect(Rect2(CORNER_RADIUS, 0.0, cell.size.x - 2.0 * CORNER_RADIUS, ACCENT_THICKNESS), HudStyle.SIGNAL)
	else:
		cell.draw_rect(Rect2(0.0, cell.size.y - RULE_THICKNESS, cell.size.x, RULE_THICKNESS), HudStyle.LINE)
