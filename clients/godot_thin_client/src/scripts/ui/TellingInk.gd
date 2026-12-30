class_name TellingInk
extends Control

## One leaf of the Telling: a line laid out by hand, uncovered stroke by stroke
## (`.claude/rules/client/telling-panel.md`).
##
## The words are drawn ONCE into `_ink`. `_mask` is never cleared while a leaf is written, so each
## frame draws only its new dabs and the cost does not grow with the text. The screen rect multiplies
## ink × mask × grain over whatever surface is under it. Both viewports are disabled unless there is
## something new to draw.
##
## Layout is always done in `HudTellingVocab.FRAME_SIZE` units; `set_pixel_size` only changes what
## those units are rasterised at.

const Vocab := preload("res://src/scripts/ui/hud/hud_telling_vocab.gd")

const SHADER_CODE := """
shader_type canvas_item;
render_mode blend_mul;
uniform sampler2D ink_tex : filter_linear;
uniform sampler2D mask_tex : filter_linear;
uniform vec3 ink_color : source_color;
uniform float grain = 0.0;
uniform float fade = 1.0;
uniform vec2 cells = vec2(1.0);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	float a = texture(ink_tex, UV).a * texture(mask_tex, UV).a;
	vec2 cell = floor(UV * cells);
	if (hash(cell) < 0.25) {
		a *= 1.0 - clamp(grain * (0.1 + hash(cell + 17.0)), 0.0, 1.0);
	}
	a *= COLOR.a * fade;
	COLOR = vec4(mix(vec3(1.0), ink_color, a), 1.0);
}
"""
## Grain speck size, in frame units.
const GRAIN_CELL := 2.0

var _ink: SubViewport = null
var _mask: SubViewport = null
var _words_canvas: Node2D = null
var _dabs_canvas: Node2D = null
var _screen: ColorRect = null
var _material: ShaderMaterial = null

var _row: Dictionary = {}
var _font: Font = null
var _layout: Dictionary = {}
var _text := ""
## Characters uncovered so far.
var _done := 0.0
## What the mask still has to draw: from this position to `_done`.
var _drawn := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ink = _new_viewport("Ink")
	_mask = _new_viewport("Mask")
	_words_canvas = Node2D.new()
	_words_canvas.draw.connect(_draw_words)
	_ink.add_child(_words_canvas)
	_dabs_canvas = Node2D.new()
	_dabs_canvas.draw.connect(_draw_dabs)
	_mask.add_child(_dabs_canvas)
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("cells", Vocab.FRAME_SIZE / GRAIN_CELL)
	_screen = ColorRect.new()
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.material = _material
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.visible = false
	add_child(_screen)


func _ready() -> void:
	_material.set_shader_parameter("ink_tex", _ink.get_texture())
	_material.set_shader_parameter("mask_tex", _mask.get_texture())


func _new_viewport(node_name: String) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.name = node_name
	viewport.transparent_bg = true
	viewport.disable_3d = true
	viewport.size_2d_override = Vector2i(Vocab.FRAME_SIZE)
	viewport.size_2d_override_stretch = true
	viewport.oversampling = true
	viewport.size = Vector2i(Vocab.FRAME_SIZE)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	return viewport


# ---- layout ----------------------------------------------------------------------------------------

static func font_for(row: Dictionary) -> Font:
	var font := FontVariation.new()
	font.base_font = row[Vocab.KEY_FONT]
	font.fallbacks = [Vocab.FALLBACK_FONT]
	return font


## Set `text` into the row's writing box at the largest size that fits, stepping down from the
## row's maximum. Answers `{size, fits, lines, line_height, box}`; `lines` is an array of lines, each
## an array of `{word, x, at, width}` with `at` the word's first character in `text`.
static func layout(text: String, row: Dictionary, font: Font) -> Dictionary:
	var fraction: Rect2 = row[Vocab.KEY_BOX]
	var box := Rect2(fraction.position * Vocab.FRAME_SIZE, fraction.size * Vocab.FRAME_SIZE)
	var lead: float = row[Vocab.KEY_LINE_HEIGHT]
	var size: int = row[Vocab.KEY_MAX_SIZE]
	var words := text.replace("\n", " ").split(" ", true)
	while true:
		var space := _width(font, " ", size) * Vocab.SPACE_SCALE
		var lines: Array = [[]]
		var x := 0.0
		var at := 0
		var widest := 0.0
		for word in words:
			var width := _width(font, word, size)
			widest = maxf(widest, width)
			if x > 0.0 and x + width > box.size.x:
				lines.append([])
				x = 0.0
			(lines.back() as Array).append({"word": word, "x": x, "at": at, "width": width})
			x += width + space
			at += word.length() + 1
		var fits := lines.size() * size * lead <= box.size.y and widest <= box.size.x
		if fits or size <= Vocab.MIN_FONT_SIZE:
			return {"size": size, "fits": fits, "lines": lines, "line_height": size * lead, "box": box}
		size -= 1
	return {}


static func _width(font: Font, text: String, size: int) -> float:
	if text.is_empty():
		return 0.0
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


# ---- the leaf --------------------------------------------------------------------------------------

## A new leaf, nothing of it uncovered yet.
func set_leaf(text: String, row: Dictionary) -> void:
	_text = text
	_row = row
	_font = font_for(row)
	_layout = layout(text, row, _font)
	_place_words()
	_material.set_shader_parameter("ink_color", row[Vocab.KEY_INK])
	_material.set_shader_parameter("grain", row[Vocab.KEY_GRAIN])
	set_fade(1.0)
	_screen.visible = true
	_words_canvas.queue_redraw()
	_ink.render_target_update_mode = SubViewport.UPDATE_ONCE
	_restart_mask()


## The pixels the frame's units are rasterised at.
func set_pixel_size(pixels: Vector2i) -> void:
	if pixels == _ink.size or pixels.x <= 0 or pixels.y <= 0:
		return
	for viewport in [_ink, _mask]:
		viewport.size = pixels
		viewport.oversampling_override = pixels.x / Vocab.FRAME_SIZE.x
	if _layout.is_empty():
		return
	_words_canvas.queue_redraw()
	_ink.render_target_update_mode = SubViewport.UPDATE_ONCE
	var done := _done
	_restart_mask()
	write_to(done)


func _restart_mask() -> void:
	_done = 0.0
	_drawn = 0.0
	_mask.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
	_dabs_canvas.queue_redraw()
	_mask.render_target_update_mode = SubViewport.UPDATE_ONCE


## Uncover up to character `position`. Never goes back.
func write_to(position: float) -> void:
	var to := minf(position, float(_text.length()))
	if to <= _done:
		return
	_done = to
	_dabs_canvas.queue_redraw()
	_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not RenderingServer.frame_post_draw.is_connected(_on_dabs_rendered):
		RenderingServer.frame_post_draw.connect(_on_dabs_rendered, CONNECT_ONE_SHOT)


func finish() -> void:
	write_to(float(_text.length()))


func written() -> float:
	return _done


func length() -> int:
	return _text.length()


func text() -> String:
	return _text


func is_complete() -> bool:
	return _done >= float(_text.length())


## The box each word of the leaf can ink, in frame units, as placed (jitter and tilt included).
func word_rects() -> Array[Rect2]:
	var rects: Array[Rect2] = []
	if _layout.is_empty():
		return rects
	var size := float(_layout["size"])
	for word: Dictionary in _layout["words"]:
		var text: String = word["word"]
		if text.is_empty():
			continue
		var box := Rect2(-size * Vocab.CHAR_PAD_LEFT, -size * Vocab.CHAR_ASCENT,
			_width(_font, text, int(size)) + size * Vocab.CHAR_PAD_WIDTH, size * Vocab.CHAR_HEIGHT)
		rects.append(Transform2D(float(word["angle"]), word["at"]) * box)
	return rects


func font_size() -> int:
	return int(_layout.get("size", 0))


func set_fade(value: float) -> void:
	_material.set_shader_parameter("fade", value)


func clear() -> void:
	_text = ""
	_layout = {}
	_done = 0.0
	_drawn = 0.0
	_screen.visible = false
	idle()


## Nothing is being written: neither viewport renders.
func idle() -> void:
	_ink.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_mask.render_target_update_mode = SubViewport.UPDATE_DISABLED


## Both viewports are switched off.
func is_idle() -> bool:
	return _ink.render_target_update_mode == SubViewport.UPDATE_DISABLED \
		and _mask.render_target_update_mode == SubViewport.UPDATE_DISABLED


func _on_dabs_rendered() -> void:
	_drawn = _done


# ---- drawing ---------------------------------------------------------------------------------------

## Fix every word's jittered place and every character's span, from the layout.
func _place_words() -> void:
	var size: int = _layout["size"]
	var box: Rect2 = _layout["box"]
	var line_height: float = _layout["line_height"]
	var lines: Array = _layout["lines"]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(_text) + Vocab.LAYOUT_SEED
	var top := box.position.y + (box.size.y - lines.size() * line_height) / 2.0 \
		+ line_height * Vocab.BASELINE_SHARE
	var words: Array = []
	var chars: Array = []
	chars.resize(_text.length())
	for i in range(lines.size()):
		var slope := (rng.randf() - 0.5) * Vocab.JITTER_SLOPE
		for entry: Dictionary in lines[i]:
			var x := box.position.x + float(entry["x"]) + (rng.randf() - 0.5) * size * Vocab.JITTER_X
			var y := top + i * line_height + (rng.randf() - 0.5) * size * Vocab.JITTER_Y \
				+ float(entry["x"]) * slope
			var word: String = entry["word"]
			words.append({"word": word, "at": Vector2(x, y), "angle": (rng.randf() - 0.5) * Vocab.JITTER_ANGLE})
			for k in range(word.length()):
				chars[int(entry["at"]) + k] = {"x0": x + _width(_font, word.left(k), size),
					"x1": x + _width(_font, word.left(k + 1), size), "y": y}
	_layout["words"] = words
	_layout["chars"] = chars


func _draw_words() -> void:
	if _layout.is_empty():
		return
	var size: int = _layout["size"]
	for word: Dictionary in _layout["words"]:
		if (word["word"] as String).is_empty():
			continue
		_words_canvas.draw_set_transform(word["at"], word["angle"])
		_words_canvas.draw_string(_font, Vector2.ZERO, word["word"], HORIZONTAL_ALIGNMENT_LEFT, -1,
			size, Color.WHITE)
	_words_canvas.draw_set_transform(Vector2.ZERO)


## Only what is new since the last frame the mask rendered.
func _draw_dabs() -> void:
	if _layout.is_empty() or _done <= _drawn:
		return
	# A finished leaf clears everything, so no sliver stays hidden.
	if is_complete():
		_dabs_canvas.draw_rect(Rect2(Vector2.ZERO, Vocab.FRAME_SIZE), Color.WHITE)
		return
	var size := float(_layout["size"])
	var chars: Array = _layout["chars"]
	var rx := size * Vocab.DAB_RADIUS_X
	var ry := size * Vocab.DAB_RADIUS_Y
	for k in range(int(_drawn), int(ceil(_done))):
		if k >= chars.size() or chars[k] == null:
			continue
		var ch: Dictionary = chars[k]
		var width: float = ch["x1"] - ch["x0"]
		var f := maxf(0.0, _drawn - k)
		var f1 := minf(1.0, _done - k)
		while f <= f1:
			var swing := sin((k + f) * TAU)
			var centre := Vector2(float(ch["x0"]) + width * f,
				float(ch["y"]) - size * Vocab.DAB_RISE + swing * size * Vocab.DAB_SWING)
			_dabs_canvas.draw_set_transform_matrix(Transform2D(Vocab.DAB_TILT, centre)
				* Transform2D.IDENTITY.scaled(Vector2(rx / ry, 1.0)))
			_dabs_canvas.draw_circle(Vector2.ZERO, ry, Color.WHITE)
			f += Vocab.DAB_STEP
		_dabs_canvas.draw_set_transform(Vector2.ZERO)
		if f1 >= 1.0:
			_dabs_canvas.draw_rect(Rect2(float(ch["x0"]) - size * Vocab.CHAR_PAD_LEFT,
				float(ch["y"]) - size * Vocab.CHAR_ASCENT, width + size * Vocab.CHAR_PAD_WIDTH,
				size * Vocab.CHAR_HEIGHT), Color.WHITE)
