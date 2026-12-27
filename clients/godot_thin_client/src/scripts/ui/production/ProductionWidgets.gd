class_name ProductionWidgets
extends RefCounted

## **THE SMALL WIDGETS the Production panels share** — a good's tile, a chip, a state dot, a progress bar,
## a caption and a text link. All-`static`, each returning a ready `Control`; none holds state and none
## knows a good by name. Built on `HudStyle`, so the palette swap reaches them.

static func label(text: String, font_size: int, color: Color) -> Label:
	var node := Label.new()
	node.text = text
	node.add_theme_font_size_override("font_size", font_size)
	node.add_theme_color_override("font_color", color)
	return node

## A small-caps section caption.
static func cap(text: String) -> Label:
	var node := label(text.to_upper(), HudProductionVocab.CAP_FONT_SIZE, HudStyle.INK_FAINT)
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node

## The heading of one section of a band's page (`Bench`, `Make next`): under the page's own title, over a cap.
static func section_heading(text: String) -> Label:
	var node := label(text, HudProductionVocab.BAND_SECTION_FONT_SIZE, HudStyle.INK)
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	node.mouse_filter = Control.MOUSE_FILTER_PASS
	node.set_meta(HudProductionVocab.BAND_SECTION_META, text)
	return node

## The hairline between two sections of a band's page.
static func section_rule() -> Control:
	var rule := Panel.new()
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	rule.custom_minimum_size.y = HudProductionVocab.SECTION_RULE_HEIGHT
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule.set_meta(HudProductionVocab.SECTION_RULE_META, true)
	return rule

## A wrapped paragraph of dim words that never forces its parent wider.
static func note(text: String, color: Color = HudStyle.INK_DIM) -> Label:
	var node := label(text, HudProductionVocab.SMALL_FONT_SIZE, color)
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.custom_minimum_size = Vector2.ZERO
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return node

## The outlined pill an empty priority group shows. `light_drop_pill` marks it as where a drop will land.
static func drop_pill() -> PanelContainer:
	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	pill.set_meta(HudProductionVocab.DROP_PILL_META, true)
	var words := label(HudProductionVocab.DROP_PILL_LABEL, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(words)
	light_drop_pill(pill, false)
	return pill

static func light_drop_pill(pill: PanelContainer, lit: bool) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(HudStyle.SIGNAL, HudProductionVocab.DROP_PILL_LIT_FILL_ALPHA if lit else 0.0)
	box.border_color = HudStyle.SIGNAL if lit else HudStyle.INK_FAINT
	box.set_border_width_all(HudProductionVocab.DROP_PILL_EDGE)
	box.set_corner_radius_all(HudProductionVocab.DROP_PILL_CORNER)
	box.content_margin_left = HudProductionVocab.DROP_PILL_PAD_H
	box.content_margin_right = HudProductionVocab.DROP_PILL_PAD_H
	box.content_margin_top = HudProductionVocab.DROP_PILL_PAD_V
	box.content_margin_bottom = HudProductionVocab.DROP_PILL_PAD_V
	pill.add_theme_stylebox_override("panel", box)

## A rounded chip: `text` on a faint wash of `tint`.
static func chip(text: String, tint: Color) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", HudStyle.chip_stylebox(tint))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var words := label(text, HudProductionVocab.CHIP_FONT_SIZE, tint)
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(words)
	return panel

## **A STATE'S DOT**, in the state's own colour, `tip` (else its word) on the hover. A queued order is a HOLLOW ring,
## and so is a bench in no order state (idle, or not making this good), fainter. The pointer target is
## `STATE_DOT_TARGET`; the dot drawn in its middle is `STATE_DOT_SIZE`.
static func state_dot(state: StringName, tip: String = "") -> Control:
	var target := CenterContainer.new()
	target.custom_minimum_size = Vector2.ONE * HudProductionVocab.STATE_DOT_TARGET
	target.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	target.tooltip_text = tip if tip != "" else ProductionStates.label_of(state)
	target.mouse_filter = Control.MOUSE_FILTER_STOP
	target.set_meta(HudProductionVocab.STATE_DOT_META, state)
	var dot := Panel.new()
	dot.custom_minimum_size = Vector2.ONE * HudProductionVocab.STATE_DOT_SIZE
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	if state != ProductionStates.QUEUED and ProductionStates.ORDER_STATES.has(state):
		box.bg_color = ProductionStates.color_of(state)
	else:
		box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
		box.border_color = ProductionStates.color_of(state)
		box.set_border_width_all(HudProductionVocab.QUEUED_DOT_BORDER if state == ProductionStates.QUEUED
			else HudProductionVocab.HOLLOW_DOT_BORDER)
	box.set_corner_radius_all(int(HudProductionVocab.STATE_DOT_SIZE))
	dot.add_theme_stylebox_override("panel", box)
	target.add_child(dot)
	return target

## **A GOOD'S ART** — the game's own mark for it where one exists, else `null` and the tile stays text. Nothing is generated
## or invented here. THE ONE good-id -> art lookup, shared by the bench, Stores, the Supply sheet and the orb:
##   - the larder (`provisions`, the wire's name for food) wears the HUD's `food` mark;
##   - `fodder` wears the crop-role fodder art (`CropRoleSprites`);
##   - an item or material wears `hud/<id>.png` (by the id, then its singular);
##   - a plant good wears its species art (`FloraSprites`): `tea`, `tobacco`, and a material named for a plant (`grape` is
##     `GOOD_FLORA_SPECIES`'s `grapevine`).
static func icon_for(good_id: String) -> Texture2D:
	var id := good_id.strip_edges().to_lower()
	if id == HudConst.STORE_ITEM_PROVISIONS:
		return HudSprites.for_mark(HudProductionVocab.FOOD_MARK)
	if id == HudConst.CARGO_ITEM_FODDER:
		return IconSprites.texture_for(CropRoleSprites.path_for(HudProductionVocab.FODDER_CROP_ROLE), false)
	var texture := HudSprites.for_mark_optional(id)
	if texture == null and id.ends_with("s"):
		texture = HudSprites.for_mark_optional(id.trim_suffix("s"))
	if texture == null:
		texture = FloraSprites.texture_for(String(HudProductionVocab.GOOD_FLORA_SPECIES.get(id, id)))
	return texture

## `[art] N`: how many benches or crafters, the mark standing for the noun and the whole phrase on the hover.
static func count_mark(mark: String, count: int, one: String, many: String, icon_size: float, font_size: int, ink: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.COUNT_MARK_GAP)
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# PASS, so the hover answers here and a press still reaches a card the mark sits on.
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.tooltip_text = (one if count == 1 else many) % count
	row.set_meta(HudProductionVocab.COUNT_MARK_META, mark)
	row.add_child(HudWidgets.build_marker_icon(HudSprites.for_mark(mark), "", icon_size, font_size))
	var figure := label(str(count), font_size, ink)
	figure.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(figure)
	return row

static func benches_mark(count: int) -> Control:
	return count_mark(HudProductionVocab.BENCH_MARK, count, HudProductionVocab.BENCHES_ONE, HudProductionVocab.BENCHES_MANY,
		HudProductionVocab.COUNT_MARK_SIZE, HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK_DIM)

static func crafters_mark(count: int, icon_size: float, font_size: int, ink: Color) -> Control:
	return count_mark(HudProductionVocab.CRAFTER_MARK, count, HudProductionVocab.CRAFTERS_ONE, HudProductionVocab.CRAFTERS_MANY,
		icon_size, font_size, ink)

## A row a player can press: `content` on a faint wash that lights on hover.
static func hover_row(content: Control, on_press: Callable) -> Control:
	var row := PanelContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var rest := StyleBoxFlat.new()
	rest.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	rest.set_corner_radius_all(HudProductionVocab.ROW_CORNER_RADIUS)
	var lit := rest.duplicate() as StyleBoxFlat
	lit.bg_color = Color(HudStyle.SIGNAL, HudProductionVocab.ROW_HOVER_ALPHA)
	row.add_theme_stylebox_override("panel", rest)
	row.mouse_entered.connect(func() -> void: row.add_theme_stylebox_override("panel", lit))
	row.mouse_exited.connect(func() -> void: row.add_theme_stylebox_override("panel", rest))
	row.add_child(content)
	# A click is a press AND a release on the row with no drag between: the press arms it, a drag (the row's own
	# `get_drag_data` disarms it) or a move past the engine's drag threshold spoils it.
	# Held in a Dictionary: a lambda captures a local by value, so a bare Vector2 reassigned inside it would stay
	# (0,0) for the motion branch.
	var press := {"at": Vector2.ZERO}
	row.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			row.accept_event()
			if (event as InputEventMouseButton).pressed:
				press["at"] = (event as InputEventMouseButton).position
				row.set_meta(PRESS_ARMED_META, true)
			elif bool(row.get_meta(PRESS_ARMED_META, false)):
				row.set_meta(PRESS_ARMED_META, false)
				if Rect2(Vector2.ZERO, row.size).has_point((event as InputEventMouseButton).position):
					on_press.call_deferred()
		elif event is InputEventMouseMotion and bool(row.get_meta(PRESS_ARMED_META, false)):
			var travelled := ((event as InputEventMouseMotion).position - (press["at"] as Vector2)).length()
			if travelled > HudProductionVocab.CLICK_MOVE_TOLERANCE:
				row.set_meta(PRESS_ARMED_META, false))
	return row

## Set on a `hover_row` while a press on it could still end as a click; a drag clears it.
const PRESS_ARMED_META := &"production_row_press_armed"

## **A GOOD'S TILE** — its art, its name, what the scope holds, and `+n` a turn when something makes it. The picked
## tile wears a signal border and a faint wash. A press anywhere on it calls `on_press`. An empty `name_text` leaves
## the name out (the goods rail names a tile by its hover); with no `icon` the name stands where the art would, at
## `name_font_size`, held to the art's height so tiles with and without art are alike. The goods rail passes its
## own `art_box` (the art and its ring) in place of the art, its own `padding_v`, and `keep_rate_line`.
static func tile(name_text: String, held_text: String, rate_text: String, picked: bool,
		tooltip: String, on_press: Callable, held_color: Color = HudStyle.INK,
		icon: Texture2D = null, sub_text: String = "", sub_color: Color = HudStyle.INK_FAINT,
		icon_size: float = HudProductionVocab.TILE_ICON_SIZE,
		name_font_size: int = HudProductionVocab.TILE_NAME_FONT_SIZE, art_box: Control = null,
		padding_v: int = HudProductionVocab.TILE_PADDING_V, keep_rate_line: bool = false) -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0.0, HudProductionVocab.TILE_MIN_HEIGHT)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.tooltip_text = tooltip
	var box := StyleBoxFlat.new()
	box.bg_color = Color(HudStyle.SIGNAL, HudProductionVocab.PICKED_FILL_ALPHA) if picked \
		else Color(HudStyle.GROUND, HudProductionVocab.TILE_FILL_ALPHA)
	box.border_color = HudStyle.SIGNAL if picked else Color(HudStyle.LINE, HudProductionVocab.TILE_BORDER_ALPHA)
	var border := HudProductionVocab.TILE_PICKED_BORDER_WIDTH if picked else HudProductionVocab.TILE_BORDER_WIDTH
	box.set_border_width_all(border)
	box.set_corner_radius_all(HudProductionVocab.TILE_CORNER_RADIUS)
	box.content_margin_left = HudProductionVocab.TILE_PADDING_H
	box.content_margin_right = HudProductionVocab.TILE_PADDING_H
	box.content_margin_top = padding_v
	box.content_margin_bottom = padding_v
	panel.add_theme_stylebox_override("panel", box)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 1)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(column)
	if art_box != null:
		column.add_child(art_box)
	if icon != null:
		var art := TextureRect.new()
		art.texture = icon
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.custom_minimum_size = Vector2(icon_size, icon_size)
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(art)
	if name_text != "":
		var name_label := label(name_text, name_font_size, HudStyle.INK_DIM)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		# Real goods have two-word names ("Earthmoving tools"), so a name wraps before it is ever cut.
		name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name_label.max_lines_visible = HudProductionVocab.TILE_NAME_MAX_LINES
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if icon == null:
			name_label.custom_minimum_size.y = icon_size
			name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		column.add_child(name_label)
	var held_label := label(held_text, HudProductionVocab.TILE_HELD_FONT_SIZE, held_color)
	held_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	held_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(held_label)
	if sub_text != "":
		var sub_label := label(sub_text, HudProductionVocab.TILE_RATE_FONT_SIZE, sub_color)
		sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(sub_label)
	# With `keep_rate_line` an empty rate still takes its line, so the art stands at one height on every tile.
	if rate_text != "" or keep_rate_line:
		var rate_label := label(rate_text, HudProductionVocab.TILE_RATE_FONT_SIZE, HudStyle.HEALTHY)
		rate_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		rate_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(rate_label)
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			# Consumed BEFORE the handler runs: the handler re-renders the rail, freeing this very tile
			# mid-dispatch, and a press whose target vanished falls through to the hex behind it.
			panel.accept_event()
			on_press.call_deferred())
	return panel

## A small count pinned to the top right corner of a tile, over its content.
static func corner_badge(text: String, tone: StringName) -> Control:
	var layer := Control.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.custom_minimum_size = Vector2(HudProductionVocab.BADGE_SIZE, HudProductionVocab.BADGE_SIZE)
	badge.set_meta(HudProductionVocab.BADGE_META, text)
	var box := StyleBoxFlat.new()
	# A quiet count is light on dark with the tone round it; an urgent one is the tone filled, dark on it.
	var quiet := tone == HudProductionVocab.TONE_QUIET
	box.bg_color = HudStyle.GROUND if quiet else HudProductionVocab.tone_color(tone)
	if quiet:
		box.border_color = HudProductionVocab.tone_color(tone)
		box.set_border_width_all(HudProductionVocab.BADGE_EDGE_WIDTH)
	box.set_corner_radius_all(int(HudProductionVocab.BADGE_SIZE))
	box.content_margin_left = HudProductionVocab.BADGE_PAD_H
	box.content_margin_right = HudProductionVocab.BADGE_PAD_H
	badge.add_theme_stylebox_override("panel", box)
	var figure := label(text, HudProductionVocab.BADGE_FONT_SIZE, HudStyle.INK if quiet else HudStyle.GROUND)
	figure.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	figure.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.add_child(figure)
	layer.add_child(badge)
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	return layer

## **ONE TAB**, drawn as the Band panel's are: plain text, the accent and an underline while it is the open one, a
## pointing hand. Goods on hand and the What to make page both build their tab rows from it. A press calls `on_press`
## a frame later (a tab press re-renders the row, freeing the tab mid-dispatch).
static func tab(id: String, words: String, active: bool, on_press: Callable) -> Control:
	var tab := PanelContainer.new()
	tab.name = "Tab_%s" % id
	tab.set_meta(HudProductionVocab.TAB_META, id)
	tab.mouse_filter = Control.MOUSE_FILTER_STOP
	tab.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	box.content_margin_left = HudProductionVocab.TAB_PADDING_H
	box.content_margin_right = HudProductionVocab.TAB_PADDING_H
	box.content_margin_top = HudProductionVocab.TAB_PADDING_V
	box.content_margin_bottom = HudProductionVocab.TAB_PADDING_V
	if active:
		box.border_width_bottom = HudProductionVocab.TAB_UNDERLINE
		box.border_color = HudStyle.SIGNAL
	tab.add_theme_stylebox_override("panel", box)
	var text := label(words, HudProductionVocab.TAB_FONT_SIZE, HudStyle.SIGNAL if active else HudStyle.INK_FAINT)
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tab.add_child(text)
	tab.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			tab.accept_event()
			on_press.call_deferred())
	return tab

## A tab row: the tabs' own separation.
static func tab_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.TAB_SEPARATION)
	return row

## A flat text link that calls `on_press`.
static func link(text: String, on_press: Callable, tooltip: String = "") -> Button:
	var button := Button.new()
	button.text = text
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tooltip
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", HudProductionVocab.BODY_FONT_SIZE)
	HudStyle.apply_link_button(button)
	button.pressed.connect(on_press)
	return button

## **THE BACK BUTTON** — a ghost button across the top of the detail panel: the switcher's arrow, then the name at
## `NAME_FONT_SIZE`, with a clear border and a hover. The arrow is its own label a size up so it is at least as tall as
## the capitals beside it. The name is on the button's `BACK_META` for a harness.
static func back_button(name_text: String, on_press: Callable, mark: Dictionary = {}) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0.0, HudProductionVocab.BACK_MIN_HEIGHT)
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# The words are the button's OWN text, so its border always wraps them: a row of labels measured before it
	# is in the tree reports too little width and the name spills out of the box.
	var glyph := String(mark.get(ProductionScope.MARK_GLYPH, ""))
	button.text = HudProductionVocab.BACK_FORMAT % ("%s %s" % [glyph, name_text] if glyph != "" else name_text)
	var art: Variant = mark.get(ProductionScope.MARK_TEXTURE, null)
	if art is Texture2D:
		# The target's mark rides the button, drawn untinted.
		button.icon = art
		button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		button.add_theme_constant_override("icon_max_width", int(HudProductionVocab.SCOPE_ICON_ROW))
		button.add_theme_color_override("icon_normal_color", Color.WHITE)
		button.add_theme_color_override("icon_hover_color", Color.WHITE)
		button.add_theme_color_override("icon_pressed_color", Color.WHITE)
	button.add_theme_font_size_override("font_size", HudProductionVocab.NAME_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	button.set_meta(HudProductionVocab.BACK_META, name_text)
	button.pressed.connect(on_press)
	return button

## **A SHARED WIDGET'S TEXT, RAISED TO THE OVERLAY'S FLOOR** — the work-priority picker and the inline links come
## from `HudWidgets` and draw at the band panel's smaller sizes; inside these panels nothing reads below
## `MIN_FONT_SIZE`. Returns `root` for chaining.
static func raise_to_floor(root: Control) -> Control:
	var nodes: Array = root.find_children("*", "Control", true, false)
	nodes.append(root)
	for node in nodes:
		if (node is Label or node is Button) \
				and (node as Control).get_theme_font_size("font_size") < HudProductionVocab.MIN_FONT_SIZE:
			(node as Control).add_theme_font_size_override("font_size", HudProductionVocab.SMALL_FONT_SIZE)
	return root

## A trimmed amount: `12`, `3.5`, never `3.50`.
static func amount_text(value: float) -> String:
	var text := DetailFormat.format_trimmed(value, HudProductionVocab.AMOUNT_DECIMALS)
	if value <= 0.0 or float(text) > 0.0:
		return text
	text = DetailFormat.format_trimmed(value, HudProductionVocab.AMOUNT_FINE_DECIMALS)
	return text if float(text) > 0.0 else HudProductionVocab.AMOUNT_LEAST_TEXT

## A shortage at the sim's one decimal (`6.0`), or `amount_text`'s finer figure where that would read `0.0`.
static func short_text(value: float) -> String:
	var text := String.num(value, HudCraftingVocab.SHORTFALL_DECIMALS)
	return amount_text(value) if value > 0.0 and is_zero_approx(float(text)) else text

## A horizontal meter: `fraction` of the track filled in `color`.
static func bar(fraction: float, color: Color, height: float) -> Control:
	var track := Panel.new()
	track.custom_minimum_size = Vector2(0.0, height)
	track.add_theme_stylebox_override("panel", _bar_box(HudStyle.LINE_SOFT, height))
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := Panel.new()
	fill.add_theme_stylebox_override("panel", _bar_box(color, height))
	fill.anchor_right = clampf(fraction, 0.0, 1.0)
	fill.anchor_bottom = 1.0
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(fill)
	return track

static func _bar_box(color: Color, height: float) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(int(height * 0.5))
	return box


## **A SMALL GLYPH BUTTON** for an order's stepper, raise and remove — always visible, never hover-only.
static func glyph_button(glyph: String, tooltip: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = glyph
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.custom_minimum_size = Vector2(HudCraftingVocab.QUEUE_BUTTON_SIZE, HudCraftingVocab.QUEUE_BUTTON_SIZE)
	button.add_theme_font_size_override("font_size", HudProductionVocab.BODY_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	if on_press.is_valid():
		button.pressed.connect(on_press)
	return button

## **A COUNT'S `−` OR `+`**: moves `value` by one in `direction` (-1 or 1), by `COUNT_STEP_SHIFT` when the click holds
## Shift, never under `least`, and hands the new count to `on_count`. Every count in Production steps through here. Shift
## is read off the click's own event, which the button sees before it reports the press.
static func count_button(glyph: String, tooltip: String, value: int, direction: int, least: int, on_count: Callable) -> Button:
	var click := {"step": 1}
	var button := glyph_button(glyph, tooltip, func() -> void:
		on_count.call(maxi(value + direction * int(click["step"]), least)))
	button.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			click["step"] = HudProductionVocab.COUNT_STEP_SHIFT if (event as InputEventMouseButton).shift_pressed else 1)
	return button

## **THE AUTO SWITCH** — a pill (track plus knob) with its caption beside it. A press asks for the OPPOSITE
## state; nothing is drawn optimistically, the recapture re-renders.
static func auto_switch(on: bool, on_toggle: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var ink := HudStyle.WARN if on else HudStyle.INK_FAINT
	var track_size := HudCraftingVocab.AUTO_SWITCH_TRACK_SIZE
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = HudCraftingVocab.BENCH_AUTO_TOOLTIP
	button.custom_minimum_size = track_size
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var track := StyleBoxFlat.new()
	track.bg_color = HudStyle.WARN.darkened(HudCraftingVocab.AUTO_AMBER_DARKEN) if on else HudStyle.LINE
	track.border_color = HudStyle.WARN if on else HudStyle.LINE
	track.set_border_width_all(HudCraftingVocab.AUTO_SWITCH_BORDER)
	track.set_corner_radius_all(int(track_size.y))
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, track)
	var knob := Panel.new()
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var knob_style := StyleBoxFlat.new()
	knob_style.bg_color = ink
	knob_style.set_corner_radius_all(int(HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE))
	knob.add_theme_stylebox_override("panel", knob_style)
	knob.size = Vector2.ONE * HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE
	var knob_x := HudCraftingVocab.AUTO_SWITCH_INSET + HudCraftingVocab.AUTO_SWITCH_BORDER
	if on:
		knob_x = track_size.x - HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE - knob_x
	knob.position = Vector2(knob_x, (track_size.y - HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE) * 0.5)
	button.add_child(knob)
	button.set_meta(HudCraftingVocab.BENCH_AUTO_SWITCH_META, on)
	button.pressed.connect(func() -> void: on_toggle.call(not on))
	row.add_child(button)
	var caption := label(HudCraftingVocab.BENCH_AUTO_CAPTION.to_upper(), HudCraftingVocab.CREW_CAPTION_FONT_SIZE, ink)
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(caption)
	return row
