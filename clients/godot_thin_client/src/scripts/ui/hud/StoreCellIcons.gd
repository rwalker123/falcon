class_name StoreCellIcons

## **THE ICON OF A STORES CELL** (#1077): resolves the icon key a `HudStoresVocab` cell carries into something to draw. Static-only.
##   - `hud:<mark>`     a coloured `HudSprites` mark, drawn untinted (the picture is the meaning);
##   - `symbol:<key>`   white `SymbolSprites` art, tinted with the cell's ink (state rides the tint);
##   - `glyph:<char>`   a character the bundled symbol fonts draw, in the cell's ink.

static func is_glyph(icon: String) -> bool:
	return icon.begins_with(HudStoresVocab.ICON_GLYPH_PREFIX)

static func glyph_of(icon: String) -> String:
	return icon.trim_prefix(HudStoresVocab.ICON_GLYPH_PREFIX) if is_glyph(icon) else ""

## Is this art white and meant to be tinted?
static func is_tinted(icon: String) -> bool:
	return icon.begins_with(HudStoresVocab.ICON_SYMBOL_PREFIX) or is_glyph(icon)

## The texture, `null` for a glyph or an unknown key.
static func texture(icon: String) -> Texture2D:
	if icon.begins_with(HudStoresVocab.ICON_HUD_PREFIX):
		return HudSprites.for_mark(icon.trim_prefix(HudStoresVocab.ICON_HUD_PREFIX))
	if icon.begins_with(HudStoresVocab.ICON_SYMBOL_PREFIX):
		return SymbolSprites.for_symbol(icon.trim_prefix(HudStoresVocab.ICON_SYMBOL_PREFIX))
	return null

## The width a cell takes: its number (if any), the gap, and the icon.
static func cell_width(cell: Dictionary, font: Font, font_size: int) -> float:
	var text := String(cell["text"])
	var width := HudStoresVocab.CELL_ICON_SIZE
	if text != "":
		width += font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x + HudStoresVocab.CELL_TEXT_GAP
	return width

## A slot's cells side by side: their widths and the gaps between pairs.
static func cells_width(cells: Array, font: Font, font_size: int) -> float:
	var width := 0.0
	for index in cells.size():
		width += cell_width(cells[index] as Dictionary, font, font_size)
		if index > 0:
			width += HudStoresVocab.CELL_PAIR_GAP
	return width

## Draws one cell with its left edge at `x` and vertical centre `mid`, returning the x just past it.
static func draw_cell(canvas: CanvasItem, cell: Dictionary, x: float, mid: float, font: Font, font_size: int) -> float:
	var text := String(cell["text"])
	var ink: Color = cell["ink"]
	var icon := String(cell["icon"])
	var side := HudStoresVocab.CELL_ICON_SIZE
	var cursor := x
	if text != "":
		canvas.draw_string(font, Vector2(cursor, mid + float(font_size) * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, ink)
		cursor += font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x + HudStoresVocab.CELL_TEXT_GAP
	if is_glyph(icon):
		var glyph_size := int(side)
		var glyph_w := font.get_string_size(glyph_of(icon), HORIZONTAL_ALIGNMENT_LEFT, -1.0, glyph_size).x
		canvas.draw_string(font, Vector2(cursor + (side - glyph_w) * 0.5, mid + float(glyph_size) * 0.35), glyph_of(icon),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, glyph_size, ink)
	else:
		var tex := texture(icon)
		if tex != null:
			canvas.draw_texture_rect(tex, Rect2(cursor, mid - side * 0.5, side, side), false, ink if is_tinted(icon) else Color.WHITE)
	return cursor + side

## A Control for one cell (a head's summary): the number, then the icon, the hover on the whole pair.
static func control_for(cell: Dictionary, font_size: int, icon_side: float) -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", int(HudStoresVocab.CELL_TEXT_GAP))
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	box.tooltip_text = String(cell["tip"])
	box.set_meta("store_cell", cell)
	var ink: Color = cell["ink"]
	if String(cell["text"]) != "":
		var label := Label.new()
		label.text = String(cell["text"])
		label.add_theme_font_size_override("font_size", font_size)
		label.add_theme_color_override("font_color", ink)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(label)
	box.add_child(icon_control(String(cell["icon"]), icon_side, ink))
	return box

## The icon alone as a Control: a `TextureRect` (tinted when it is white art) or a glyph label.
static func icon_control(icon: String, side: float, ink: Color) -> Control:
	if is_glyph(icon):
		var label := Label.new()
		label.text = glyph_of(icon)
		label.add_theme_font_size_override("font_size", int(side))
		label.add_theme_color_override("font_color", ink)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return label
	var rect := TextureRect.new()
	rect.texture = texture(icon)
	rect.custom_minimum_size = Vector2(side, side)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_tinted(icon):
		rect.modulate = ink
	return rect
