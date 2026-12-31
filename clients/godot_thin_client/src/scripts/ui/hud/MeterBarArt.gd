extends RefCounted
class_name MeterBarArt

## ⛔ **THE ONE METER BAR** -- Height on the land card, Sacred site on the land card, and the Beliefs popover's sacred-ground
## bar are all drawn by this: a rounded track of a fixed length with a continuous fill from the left, as ONE runtime image shown
## inline through `[img=WxH]`. It replaced rows of `▰▱` pips, whose segment count nobody reads and whose glyph size could not be
## made both tall and one length. The fill is a list of consecutive solid STRETCHES (a colour and a whole number of pixels), so
## a single-ink bar (Height) and a per-source split (Sacred site) are the same call.
##
## Textures are cached by (height, length, stretches) -- the fill is quantized to whole pixels, so the key is small -- and
## registered under a `res://` path with `take_over_path`, which is how a runtime texture is named from BBCode.
## Static-only: a pure builder with no node state.

const PATH_PREFIX := "res://.meter_bar/"
const PATH_SUFFIX := ".png"
const KEY_SEPARATOR := "_"
const STRETCH_SEPARATOR := "-"
const SUPERSAMPLE := 2
const HALF := 0.5
## The row font used when the host gave none (the popover has no label of its own at line-build time).
const DEFAULT_ROW_FONT_SIZE := 13

static var _cache: Dictionary = {}
static var _textures: Array[ImageTexture] = []

## The glyph height of a capital `H` at `size` -- the cap height the bar's height is a fraction of.
static func cap_height(font: Font, size: int) -> float:
	var used := font if font != null else ThemeDB.fallback_font
	var px := size if size > 0 else DEFAULT_ROW_FONT_SIZE
	var rids := used.get_rids()
	if rids.is_empty():
		return float(px)
	var server := TextServerManager.get_primary_interface()
	var rid: RID = rids[0]
	var dims := Vector2i(px, 0)
	var glyph := server.font_get_glyph_index(rid, px, "H".unicode_at(0), 0)
	server.font_render_glyph(rid, dims, glyph)
	return server.font_get_glyph_uv_rect(rid, dims, glyph).size.y

## The bar's drawn height for a row font: a fraction of its cap height, never under the floor.
static func height_for(font: Font = null, size: int = 0) -> int:
	return maxi(roundi(cap_height(font, size) * HudDisclosureVocab.METER_BAR_HEIGHT_PER_CAP),
		HudDisclosureVocab.METER_BAR_MIN_HEIGHT_PX)

## Whole pixels of a `fraction` in [0, 1] of the track; a fraction above 0 keeps at least one pixel.
static func fill_px(fraction: float) -> int:
	var length := HudDisclosureVocab.METER_BAR_LENGTH_PX
	var px := clampi(roundi(fraction * float(length)), 0, length)
	return maxi(px, 1) if fraction > 0.0 else 0

## `stretches` is `[[Color, pixels], ...]`, drawn left to right from the track's start. The `[img]` run for it.
static func bbcode(stretches: Array, font: Font = null, size: int = 0) -> String:
	var height := height_for(font, size)
	return HudDisclosureVocab.METER_BAR_IMG_FORMAT % [HudDisclosureVocab.METER_BAR_LENGTH_PX, height, path_for(stretches, height)]

## The pips of the new look (`LookStyle.LookPips`) as an inline image, for a row of a RichTextLabel.
static func pips_bbcode(filled: int, count: int) -> String:
	var width := count * int(LookStyle.PIP_SIZE.x) + maxi(count - 1, 0) * int(LookStyle.PIP_GAP)
	var height := int(LookStyle.PIP_SIZE.y)
	var key := "pips%s%d%s%d" % [KEY_SEPARATOR, filled, KEY_SEPARATOR, count]
	if not _cache.has(key):
		var img := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
		for i in range(count):
			img.fill_rect(Rect2i(i * int(LookStyle.PIP_SIZE.x + LookStyle.PIP_GAP), 0,
				int(LookStyle.PIP_SIZE.x), height), LookStyle.PIP_ON if i < filled else LookStyle.TRACK)
		var texture := ImageTexture.create_from_image(img)
		var path := PATH_PREFIX + key + PATH_SUFFIX
		texture.take_over_path(path)
		_textures.append(texture)
		_cache[key] = path
	return HudDisclosureVocab.METER_BAR_IMG_FORMAT % [width, height, String(_cache[key])]

## The registered path of the bar for `stretches` at `height`.
static func path_for(stretches: Array, height: int) -> String:
	var parts: Array[String] = []
	for stretch in stretches:
		parts.append("%s%s%d" % [(stretch[0] as Color).to_html(false), STRETCH_SEPARATOR, int(stretch[1])])
	var key := "%d%s%s" % [height, KEY_SEPARATOR, KEY_SEPARATOR.join(parts)]
	if not _cache.has(key):
		var texture := _build(stretches, height)
		var path := PATH_PREFIX + key + PATH_SUFFIX
		texture.take_over_path(path)
		_textures.append(texture)
		_cache[key] = path
	return String(_cache[key])

## The state a registered path stands for, as `{height, filled}` (`{}` for any other path): `filled` is the whole pixels of fill.
static func state_of(path: String) -> Dictionary:
	if not path.begins_with(PATH_PREFIX):
		return {}
	var parts := path.trim_prefix(PATH_PREFIX).trim_suffix(PATH_SUFFIX).split(KEY_SEPARATOR)
	var filled := 0
	for i in range(1, parts.size()):
		filled += int(parts[i].split(STRETCH_SEPARATOR)[1])
	return {"height": int(parts[0]), "filled": filled, "stretches": parts.size() - 1}

static func _build(stretches: Array, height: int) -> ImageTexture:
	var length := HudDisclosureVocab.METER_BAR_LENGTH_PX
	var width_px := length * SUPERSAMPLE
	var height_px := height * SUPERSAMPLE
	var img := Image.create_empty(width_px, height_px, false, Image.FORMAT_RGBA8)
	var radius := float(height_px) * HALF
	var centre_y := float(height_px) * HALF
	var track := Color(HudStyle.INK_FAINT, HudDisclosureVocab.METER_BAR_TRACK_ALPHA)
	# Where each stretch ends, in supersampled pixels.
	var edges: Array[int] = []
	var colours: Array[Color] = []
	var at := 0
	for stretch in stretches:
		at += int(stretch[1]) * SUPERSAMPLE
		edges.append(at)
		colours.append(stretch[0])
	for y in range(height_px):
		for x in range(width_px):
			var centre := Vector2(float(x) + HALF, float(y) + HALF)
			var edge := _segment_distance(centre, Vector2(radius, centre_y), Vector2(float(width_px) - radius, centre_y)) - radius
			var coverage := clampf(HALF - edge, 0.0, 1.0)
			if coverage <= 0.0:
				continue
			var colour := track
			for i in range(edges.size()):
				if x < edges[i]:
					colour = colours[i]
					break
			img.set_pixel(x, y, Color(colour.r, colour.g, colour.b, colour.a * coverage))
	return ImageTexture.create_from_image(img)

static func _segment_distance(point: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_sq := ab.length_squared()
	if length_sq <= 0.0:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / length_sq, 0.0, 1.0)
	return point.distance_to(a + ab * t)
