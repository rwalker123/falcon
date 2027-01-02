class_name ObjectPicture
extends Control

## **One thing's picture**: a `HudObjectVocab` texture fitted into this box and stood on its foot, centred.
## `lit` draws a thin gold glow round its shape, `faded` dims it (remembered ground), `missing` draws it
## grey and faint (a worker who has not come). It takes no input.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const GLOW_SHADER := """
shader_type canvas_item;
uniform vec4 glow : source_color = vec4(1.0);
void fragment() {
	COLOR = vec4(glow.rgb, texture(TEXTURE, UV).a * glow.a);
}
"""
const GREY_SHADER := """
shader_type canvas_item;
uniform float strength = 1.0;
void fragment() {
	vec4 pixel = texture(TEXTURE, UV);
	float grey = dot(pixel.rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(grey), pixel.a * strength);
}
"""

static var _glow_material: ShaderMaterial = null
static var _grey_material: ShaderMaterial = null

var key := ""
var lit := false
var faded := false:
	set(value):
		faded = value
		if _picture != null:
			_lay_out()
var missing := false:
	set(value):
		missing = value
		if _picture != null:
			_lay_out()

var _texture: Texture2D = null
var _glow: Array[TextureRect] = []
var _picture: TextureRect = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for offset: Vector2 in V.GLOW_OFFSETS:
		var under := _layer()
		under.material = _glow_paint()
		under.visible = false
		_glow.append(under)
	_picture = _layer()


func _layer() -> TextureRect:
	var rect := TextureRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(rect)
	return rect


static func _glow_paint() -> ShaderMaterial:
	if _glow_material == null:
		var shader := Shader.new()
		shader.code = GLOW_SHADER
		_glow_material = ShaderMaterial.new()
		_glow_material.shader = shader
		_glow_material.set_shader_parameter("glow", Color(LookStyle.GOLD, V.GLOW_ALPHA))
	return _glow_material


static func _grey_paint() -> ShaderMaterial:
	if _grey_material == null:
		var shader := Shader.new()
		shader.code = GREY_SHADER
		_grey_material = ShaderMaterial.new()
		_grey_material.shader = shader
		_grey_material.set_shader_parameter("strength", V.MISSING_ALPHA)
	return _grey_material


## How wide `art`'s picture stands at `height`, no wider than `most`.
static func width_for(art: String, height: float, most: float) -> float:
	var texture := HudObjectVocab.texture(art)
	if texture == null or texture.get_height() <= 0:
		return height
	return minf(ceilf(height * texture.get_width() / float(texture.get_height())), most)


func texture() -> Texture2D:
	return _texture


func show_art(art: String, box: Vector2) -> void:
	key = art
	_texture = HudObjectVocab.texture(art) if art != "" else null
	# The minimum first: a node patched to a smaller box must be free to shrink.
	custom_minimum_size = box
	size = box
	_lay_out()


func _lay_out() -> void:
	var drawn := Rect2()
	if _texture != null and _texture.get_width() > 0 and _texture.get_height() > 0:
		var natural := _texture.get_size()
		var scale := minf(size.x / natural.x, size.y / natural.y)
		var fitted := natural * scale
		drawn = Rect2(Vector2((size.x - fitted.x) * 0.5, size.y - fitted.y), fitted)
	for index in _glow.size():
		var under := _glow[index]
		under.texture = _texture
		under.position = drawn.position + V.GLOW_OFFSETS[index]
		under.size = drawn.size
		under.visible = lit
	_picture.texture = _texture
	_picture.position = drawn.position
	_picture.size = drawn.size
	_picture.material = _grey_paint() if missing else null
	_picture.modulate = Color(1.0, 1.0, 1.0, V.FADED_ALPHA) if faded else Color.WHITE


func set_lit(value: bool) -> void:
	lit = value
	_picture.self_modulate = V.LIT_MODULATE if lit else Color.WHITE
	_lay_out()
