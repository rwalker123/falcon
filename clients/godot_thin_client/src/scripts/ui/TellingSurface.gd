class_name TellingSurface
extends Control

## The painted surface under a leaf: the art, its soft shadow, and the scroll's sheet closing between
## its rollers (`.claude/rules/client/telling-panel.md`). Takes the clicks on the picture.

const Vocab := preload("res://src/scripts/ui/hud/hud_telling_vocab.gd")

## One blurred shadow per surface texture, made on first use.
static var _shadows: Dictionary = {}

var _texture: Texture2D = null
var _rolls_shut := false
## The sheet's share of its open height, 1 open, 0 closed.
var _sheet := 1.0


func set_surface(texture: Texture2D, rolls_shut: bool) -> void:
	_texture = texture
	_rolls_shut = rolls_shut
	queue_redraw()


func set_sheet(open: float) -> void:
	_sheet = clampf(open, 0.0, 1.0)
	queue_redraw()


func sheet() -> float:
	return _sheet


func _draw() -> void:
	if _texture == null:
		return
	var shadow := _shadow_of(_texture)
	# The shadow's clear border, as a share of the frame.
	var pad := Vector2(Vocab.SHADOW_PAD_PX, Vocab.SHADOW_PAD_PX) \
		/ (shadow.get_size() - Vector2(Vocab.SHADOW_PAD_PX, Vocab.SHADOW_PAD_PX) * 2.0)
	var drop := Vector2(0.0, Vocab.SHADOW_DROP / Vocab.FRAME_SIZE.y)
	_draw_slices(shadow, pad, drop, Vocab.SHADOW_COLOR)
	_draw_slices(_texture, Vector2.ZERO, Vector2.ZERO, Color.WHITE)


## Draw `texture`, which covers the frame plus `pad` on every side, moved by `drop` (both shares of
## the frame). A surface that rolls shut is drawn as top roller, what is left of the sheet, and bottom
## roller moved up to meet it.
func _draw_slices(texture: Texture2D, pad: Vector2, drop: Vector2, tint: Color) -> void:
	if not _rolls_shut or _sheet >= 1.0:
		_draw_band(texture, pad, drop, tint, -pad.y, 1.0 + pad.y, 0.0)
		return
	var shown := Vocab.SHEET_TOP + (Vocab.SHEET_BOTTOM - Vocab.SHEET_TOP) * _sheet
	_draw_band(texture, pad, drop, tint, -pad.y, shown, 0.0)
	_draw_band(texture, pad, drop, tint, Vocab.SHEET_BOTTOM, 1.0 + pad.y, shown - Vocab.SHEET_BOTTOM)


## The band of the frame from `from_y` to `to_y`, drawn `shift` lower (all shares of the frame).
func _draw_band(texture: Texture2D, pad: Vector2, drop: Vector2, tint: Color, from_y: float,
		to_y: float, shift: float) -> void:
	var texels := texture.get_size() / (Vector2.ONE + pad * 2.0)
	var source := Rect2(0.0, (from_y + pad.y) * texels.y, texture.get_width(), (to_y - from_y) * texels.y)
	var target := Rect2((Vector2(-pad.x, from_y + shift) + drop) * size,
		Vector2(1.0 + pad.x * 2.0, to_y - from_y) * size)
	draw_texture_rect_region(texture, target, source, tint)


static func _shadow_of(texture: Texture2D) -> Texture2D:
	if _shadows.has(texture):
		return _shadows[texture]
	var image := texture.get_image()
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	var width := Vocab.SHADOW_WIDTH_PX
	var height := roundi(width * image.get_height() / float(image.get_width()))
	while image.get_width() > width * 2:
		image.shrink_x2()
	image.resize(width, height, Image.INTERPOLATE_BILINEAR)
	var pad := Vocab.SHADOW_PAD_PX
	var padded := Image.create_empty(width + pad * 2, height + pad * 2, false, Image.FORMAT_RGBA8)
	padded.blit_rect(image, Rect2i(0, 0, width, height), Vector2i(pad, pad))
	# One more down-and-up pass widens the soft edge past what the shrink alone gives.
	padded.resize(padded.get_width() / 2, padded.get_height() / 2, Image.INTERPOLATE_BILINEAR)
	padded.resize(width + pad * 2, height + pad * 2, Image.INTERPOLATE_CUBIC)
	var shadow := ImageTexture.create_from_image(padded)
	_shadows[texture] = shadow
	return shadow
