extends RefCounted
class_name DoorChipArt

## ⛔ **THE DOOR PILL** -- the rounded, button-like mark a land-card door row ends in. A `[cell border=…]` was tried first
## and could not be one: the borders of stacked rows merge into a grid, a wrapped row stretches its box to two lines, and
## the corners are square. So the pill is an IMAGE, drawn here at runtime (one per visual state) and shown inline through
## `[img=WxH]` on the row's first line: a rounded rectangle with a 1px border and an optional fill, the `workers` figure on
## the left and an anti-aliased `›` chevron on the right. **A CREWED pill carries its crew count INSIDE it**, between the
## figure and the chevron, drawn from the label's own font (glyphs blitted through the `TextServer`), so the pill is wider
## by the count's width and an uncrewed one stays `PILL_WIDTH_PX` with no number.
##
## Textures are cached by (state, colours) -- the key carries the colours, so a palette change makes new textures -- and
## registered under a `res://` path with `take_over_path`, which is how a runtime texture is named from BBCode.
## Static-only: a pure builder with no node state.

## Where a pill's texture is registered; the file name carries the state so a markup reader can tell the states apart.
const PATH_PREFIX := "res://.door_chip/"
const PATH_SUFFIX := ".png"
const STATE_REST := "rest"
const STATE_HOVER := "hover"
const STATE_SELECTED := "selected"
const KIND_CREWED := "crewed"
const KIND_EMPTY := "empty"
const PATH_SEPARATOR := "_"
## Which `PATH_SEPARATOR` part of a crewed pill's path holds its count (after kind, state and colours).
const COUNT_PART := 3

## Displayed size in px. The texture is drawn at `SUPERSAMPLE` times this and scaled down by the label.
const PILL_WIDTH_PX := 32
const PILL_HEIGHT_PX := 18
const SUPERSAMPLE := 2
const BORDER_PX := 1.0
## The figure's box and its distance from the pill's left end; the chevron's half extents and its distance from the right end.
const FIGURE_PX := 12
const FIGURE_LEFT_PX := 6
const CHEVRON_HALF_WIDTH_PX := 2.5
const CHEVRON_HALF_HEIGHT_PX := 3.5
const CHEVRON_RIGHT_PX := 8.0
const CHEVRON_STROKE_PX := 1.4
## Alpha of a crewed pill's fill (a faint `SIGNAL` wash, the colour the crew chips elsewhere rest in).
const CREWED_FILL_ALPHA := 0.16
const HALF := 0.5
## Space either side of a crewed pill's count, between it and the figure and between it and the chevron.
const COUNT_GAP_PX := 3
## The count's size when the host gave no font (a detail surface with no label of its own).
const DEFAULT_COUNT_FONT_SIZE := 12
## Where the count sits vertically: the middle of its ascent-to-descent box on the pill's middle line.
const COUNT_BOX_HALVES := 2.0

static var _cache: Dictionary = {}
## The textures themselves: the resource cache holds a registered path only weakly, so a texture nobody references is freed.
static var _textures: Array[ImageTexture] = []

## The path `[img=…]` names for a state. Registers the texture the first time a (state, colours, count, font) tuple is asked
## for. `count` is the crew shown inside a crewed pill (0 draws none); the count is drawn in `font` at `font_size`
## (the engine's fallback font when `font` is null).
static func path_for(crewed: bool, hovered: bool, selected: bool, count: int = 0, font: Font = null, font_size: int = 0) -> String:
	var spec := _spec(crewed, hovered, selected, count, font, font_size)
	var key := String(spec["key"])
	if not _cache.has(key):
		var texture := _build(spec)
		var path := PATH_PREFIX + key + PATH_SUFFIX
		texture.take_over_path(path)
		_textures.append(texture)
		_cache[key] = path
	return String(_cache[key])

## The displayed width of the pill for `count` crew: the base pill, plus the count and its two gaps when crewed.
static func width_for(count: int, font: Font = null, font_size: int = 0) -> int:
	if count <= 0:
		return PILL_WIDTH_PX
	var used := _count_font(font)
	return PILL_WIDTH_PX + 2 * COUNT_GAP_PX + _count_width(str(count), used, _count_size(font_size))

static func _count_font(font: Font) -> Font:
	return font if font != null else ThemeDB.fallback_font

static func _count_size(font_size: int) -> int:
	return font_size if font_size > 0 else DEFAULT_COUNT_FONT_SIZE

static func _count_width(text: String, font: Font, font_size: int) -> int:
	return int(ceil(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x))

## The state a registered path stands for, as `{crewed, state, count}` (`{}` for any other path): what a markup reader asks.
## `count` is the crew drawn inside the pill, 0 for none.
static func state_of(path: String) -> Dictionary:
	if not path.begins_with(PATH_PREFIX):
		return {}
	var parts := path.trim_prefix(PATH_PREFIX).trim_suffix(PATH_SUFFIX).split(PATH_SEPARATOR)
	return {"crewed": parts[0] == KIND_CREWED, "state": parts[1], "count": int(parts[COUNT_PART]) if parts.size() > COUNT_PART else 0}

## Every visual input of one pill. Crewed rests in the `SIGNAL` family with `INK` figure and chevron; an empty door is a
## faint outline with `INK_DIM` marks. A hovered or open door brightens its border to `SIGNAL` over the row's own wash.
static func _spec(crewed: bool, hovered: bool, selected: bool, count: int = 0, font: Font = null, font_size: int = 0) -> Dictionary:
	var state := STATE_SELECTED if selected else (STATE_HOVER if hovered else STATE_REST)
	var border := HudStyle.SIGNAL_DEEP if crewed else HudStyle.INK_FAINT
	var fill := Color(HudStyle.SIGNAL, CREWED_FILL_ALPHA) if crewed else Color(0, 0, 0, 0)
	var ink := HudStyle.INK if crewed else HudStyle.INK_DIM
	if selected:
		border = HudStyle.SIGNAL
		fill = Color.html(HudStyle.DOOR_SELECTED_WASH_HEX)
		ink = HudStyle.SIGNAL
	elif hovered:
		border = HudStyle.SIGNAL
		fill = Color.html(HudStyle.DOOR_HOVER_WASH_HEX)
		ink = HudStyle.SIGNAL
	var kind := KIND_CREWED if crewed else KIND_EMPTY
	var colours := "%s%s%s" % [border.to_html(true), fill.to_html(true), ink.to_html(true)]
	var shown := count if crewed else 0
	var used := _count_font(font)
	var size := _count_size(font_size)
	var key := kind + PATH_SEPARATOR + state + PATH_SEPARATOR + colours
	if shown > 0:
		key += "%s%d%s%d%s%d" % [PATH_SEPARATOR, shown, PATH_SEPARATOR, size, PATH_SEPARATOR, used.get_instance_id()]
	return {"key": key, "border": border, "fill": fill, "ink": ink, "count": shown, "font": used, "font_size": size}

static func _build(spec: Dictionary) -> ImageTexture:
	var count := int(spec["count"])
	var count_text := str(count) if count > 0 else ""
	var font: Font = spec["font"]
	var font_size := int(spec["font_size"])
	var width := (width_for(count, font, font_size) if count > 0 else PILL_WIDTH_PX) * SUPERSAMPLE
	var height := PILL_HEIGHT_PX * SUPERSAMPLE
	var img := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	var radius := float(height) * HALF
	var border_px := BORDER_PX * float(SUPERSAMPLE)
	var border: Color = spec["border"]
	var fill: Color = spec["fill"]
	var ink: Color = spec["ink"]
	var figure := _figure_alpha()
	var figure_px := FIGURE_PX * SUPERSAMPLE
	var figure_left := FIGURE_LEFT_PX * SUPERSAMPLE
	var figure_top := (height - figure_px) / 2
	var chevron_x := float(width) - CHEVRON_RIGHT_PX * float(SUPERSAMPLE)
	var chevron_y := float(height) * HALF
	var half_w := CHEVRON_HALF_WIDTH_PX * float(SUPERSAMPLE)
	var half_h := CHEVRON_HALF_HEIGHT_PX * float(SUPERSAMPLE)
	var stroke := CHEVRON_STROKE_PX * float(SUPERSAMPLE)
	var tip := Vector2(chevron_x + half_w, chevron_y)
	var top := Vector2(chevron_x - half_w, chevron_y - half_h)
	var bottom := Vector2(chevron_x - half_w, chevron_y + half_h)
	for y in range(height):
		for x in range(width):
			var centre := Vector2(float(x) + HALF, float(y) + HALF)
			# The pill is a capsule: the distance to its centre segment, less the radius, is the signed edge distance.
			var edge := _segment_distance(centre, Vector2(radius, chevron_y), Vector2(float(width) - radius, chevron_y)) - radius
			var outer := clampf(HALF - edge, 0.0, 1.0)
			var inner := clampf(HALF - (edge + border_px), 0.0, 1.0)
			var rim := maxf(outer - inner, 0.0)
			var alpha := fill.a * inner + border.a * rim
			var premult := Vector3(fill.r, fill.g, fill.b) * fill.a * inner + Vector3(border.r, border.g, border.b) * border.a * rim
			var colour := Color(0, 0, 0, 0)
			if alpha > 0.0:
				colour = Color(premult.x / alpha, premult.y / alpha, premult.z / alpha, alpha)
			# The figure: its alpha painted in the ink colour.
			var fx := x - figure_left
			var fy := y - figure_top
			var mark_alpha := 0.0
			if fx >= 0 and fy >= 0 and fx < figure_px and fy < figure_px and figure != null:
				mark_alpha = figure.get_pixel(fx, fy).a * ink.a
			var chevron_distance := minf(_segment_distance(centre, top, tip), _segment_distance(centre, tip, bottom))
			mark_alpha = maxf(mark_alpha, clampf(stroke * HALF + HALF - chevron_distance, 0.0, 1.0) * ink.a)
			if mark_alpha > 0.0:
				colour = _over(Color(ink.r, ink.g, ink.b, mark_alpha), colour)
			img.set_pixel(x, y, colour)
	if count_text != "":
		_blit_text(img, count_text, font, font_size, (FIGURE_LEFT_PX + FIGURE_PX + COUNT_GAP_PX) * SUPERSAMPLE, ink)
	return ImageTexture.create_from_image(img)

## `text` painted into `img` in `ink`, left edge at `left_px` (supersampled px), centred on the image's middle line. The glyphs
## come from the font's own atlas through the `TextServer` at `SUPERSAMPLE` times the size, so the count is the label's
## typeface and not a drawn imitation of it. A font with no renderable glyph leaves the pill without a number.
static func _blit_text(img: Image, text: String, font: Font, font_size: int, left_px: int, ink: Color) -> void:
	var rids := font.get_rids()
	if rids.is_empty():
		return
	var server := TextServerManager.get_primary_interface()
	var rid: RID = rids[0]
	var size := Vector2i(font_size * SUPERSAMPLE, 0)
	var ascent := font.get_ascent(font_size * SUPERSAMPLE)
	var descent := font.get_descent(font_size * SUPERSAMPLE)
	var baseline := float(img.get_height()) * HALF + (ascent - descent) / COUNT_BOX_HALVES
	var pen := float(left_px)
	for i in range(text.length()):
		var glyph := server.font_get_glyph_index(rid, size.x, text.unicode_at(i), 0)
		server.font_render_glyph(rid, size, glyph)
		var uv: Rect2 = server.font_get_glyph_uv_rect(rid, size, glyph)
		var offset: Vector2 = server.font_get_glyph_offset(rid, size, glyph)
		var atlas := server.font_get_texture_image(rid, size, server.font_get_glyph_texture_idx(rid, size, glyph))
		if atlas != null and uv.size.x > 0.0:
			var coverage_in_red := atlas.get_format() == Image.FORMAT_L8
			atlas.convert(Image.FORMAT_RGBA8)
			var dest_x := int(round(pen + offset.x))
			var dest_y := int(round(baseline + offset.y))
			for gy in range(int(uv.size.y)):
				for gx in range(int(uv.size.x)):
					var px := dest_x + gx
					var py := dest_y + gy
					if px < 0 or py < 0 or px >= img.get_width() or py >= img.get_height():
						continue
					var source := atlas.get_pixel(int(uv.position.x) + gx, int(uv.position.y) + gy)
					var coverage := source.r if coverage_in_red else source.a
					if coverage > 0.0:
						img.set_pixel(px, py, _over(Color(ink.r, ink.g, ink.b, coverage * ink.a), img.get_pixel(px, py)))
		pen += server.font_get_glyph_advance(rid, size.x, glyph).x

## `top` composited over `bottom` (straight alpha).
static func _over(top: Color, bottom: Color) -> Color:
	var alpha := top.a + bottom.a * (1.0 - top.a)
	if alpha <= 0.0:
		return Color(0, 0, 0, 0)
	var rgb := (Vector3(top.r, top.g, top.b) * top.a + Vector3(bottom.r, bottom.g, bottom.b) * bottom.a * (1.0 - top.a)) / alpha
	return Color(rgb.x, rgb.y, rgb.z, alpha)

static func _segment_distance(point: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_sq := ab.length_squared()
	if length_sq <= 0.0:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / length_sq, 0.0, 1.0)
	return point.distance_to(a + ab * t)

## The `workers` mark scaled to the figure's box (only its alpha is used: the pill paints it in its own ink).
static func _figure_alpha() -> Image:
	var path := String(HudSprites.SPRITE_PATHS.get(HudDisclosureVocab.DOOR_MARK_ICON_ID, ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	var texture := load(path) as Texture2D
	if texture == null:
		return null
	var img := texture.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	img.resize(FIGURE_PX * SUPERSAMPLE, FIGURE_PX * SUPERSAMPLE, Image.INTERPOLATE_LANCZOS)
	return img
