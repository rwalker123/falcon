class_name GlassLayer
extends Control

## **The backing of every new surface**, drawn in one place: one quad per pane, each reading what is
## already on screen under it, blurred, tinted and faded at its edges. It goes first in the HUD layer,
## so a pane sees the map and nothing of the HUD. It takes no clicks: the surface over a pane takes
## its own.
##
## Rects are in this control's coordinates (canvas px; the layer fills the canvas).

const BLUR_SHADER := preload("res://assets/overlay/glass.gdshader")
const FLAT_SHADER := preload("res://assets/overlay/glass_flat.gdshader")
const BLUR_RADIUS := 9.0
const FADE_SECONDS := 0.2
const AXIS_X := "x"
const AXIS_Y := "y"
const ALPHA_PARAM := "pane_alpha"
## The events pane is solid to this many px above its foot.
const EVENTS_FOOT := 64.0

## Off: tint only, and nothing reads the screen. Takes effect at a pane's next `set_pane`.
static var blur_enabled := true

var _panes: Dictionary = {}
var _tweens: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


## The share of the corner's pane, from its left and its top, over which it fades in.
const CORNER_LEAD := Vector2(0.46, 0.22)

## A pane's edge fade: four `(position, alpha)` stops across and four down, positions being fractions
## of the pane.
static func fades(x: Array[Vector2], y: Array[Vector2]) -> Dictionary:
	return {AXIS_X: x, AXIS_Y: y}


static func solid_fades() -> Dictionary:
	return fades(_axis(0.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0),
		_axis(0.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0))


## The bottom panel: faded at both sides, and from nothing at the top to solid under the painting.
static func bottom_panel_fades() -> Dictionary:
	return fades(_axis(0.0, 0.0, 0.11, 1.0, 0.86, 1.0, 1.0, 0.0),
		_axis(0.0, 0.0, 0.42, 1.0, 1.0, 1.0, 1.0, 1.0))


## The events at the top: faded at both sides and over the last `EVENTS_FOOT` px.
static func events_fades(height: float) -> Dictionary:
	var solid_to := clampf(1.0 - EVENTS_FOOT / maxf(height, 1.0), 0.0, 1.0)
	return fades(_axis(0.0, 0.0, 0.09, 1.0, 0.76, 1.0, 1.0, 0.0),
		_axis(0.0, 1.0, solid_to, 1.0, 1.0, 0.0, 1.0, 0.0))


## A pane standing in the bottom right corner: faded on the left and on top.
static func corner_fades() -> Dictionary:
	return fades(_axis(0.0, 0.0, CORNER_LEAD.x, 1.0, 1.0, 1.0, 1.0, 1.0),
		_axis(0.0, 0.0, CORNER_LEAD.y, 1.0, 1.0, 1.0, 1.0, 1.0))


static func _axis(p0: float, a0: float, p1: float, a1: float, p2: float, a2: float,
		p3: float, a3: float) -> Array[Vector2]:
	return [Vector2(p0, a0), Vector2(p1, a1), Vector2(p2, a2), Vector2(p3, a3)]


## Stand a pane at `rect`, or move the one `id` already has. A new pane fades in.
func set_pane(id: StringName, rect: Rect2, pane_fades: Dictionary = {},
		opacity: float = LookStyle.GLASS_OPACITY) -> void:
	var pane: ColorRect = _panes.get(id)
	if pane == null:
		pane = ColorRect.new()
		pane.name = String(id)
		pane.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pane.material = ShaderMaterial.new()
		pane.visible = false
		add_child(pane)
		_panes[id] = pane
	var material := pane.material as ShaderMaterial
	material.shader = BLUR_SHADER if blur_enabled else FLAT_SHADER
	pane.position = rect.position
	pane.size = rect.size
	var edges := pane_fades if not pane_fades.is_empty() else solid_fades()
	_set_axis(material, "x_stops", "x_alphas", edges[AXIS_X])
	_set_axis(material, "y_stops", "y_alphas", edges[AXIS_Y])
	material.set_shader_parameter("pane_size", rect.size)
	material.set_shader_parameter("opacity", opacity)
	material.set_shader_parameter("tint", LookStyle.BROWN)
	material.set_shader_parameter("blur_radius", BLUR_RADIUS)
	var shown := pane.visible and not _is_leaving(id)
	if not shown:
		var from := float(material.get_shader_parameter(ALPHA_PARAM)) if pane.visible else 0.0
		material.set_shader_parameter(ALPHA_PARAM, from)
		pane.visible = true
		_fade(id, from, 1.0)


## Fade a pane out and hide it. Unknown and already hidden ids are ignored.
func clear_pane(id: StringName) -> void:
	var pane: ColorRect = _panes.get(id)
	if pane == null or not pane.visible or _is_leaving(id):
		return
	var from := float((pane.material as ShaderMaterial).get_shader_parameter(ALPHA_PARAM))
	_fade(id, from, 0.0)


func has_pane(id: StringName) -> bool:
	var pane: ColorRect = _panes.get(id)
	return pane != null and pane.visible and not _is_leaving(id)


static func _set_axis(material: ShaderMaterial, stops_name: String, alphas_name: String,
		axis: Array) -> void:
	material.set_shader_parameter(stops_name, Vector4(axis[0].x, axis[1].x, axis[2].x, axis[3].x))
	material.set_shader_parameter(alphas_name, Vector4(axis[0].y, axis[1].y, axis[2].y, axis[3].y))


func _is_leaving(id: StringName) -> bool:
	return _tweens.has(id) and _tweens[id]["to"] == 0.0


func _fade(id: StringName, from: float, to: float) -> void:
	if _tweens.has(id):
		(_tweens[id]["tween"] as Tween).kill()
		_tweens.erase(id)
	var pane: ColorRect = _panes[id]
	var material := pane.material as ShaderMaterial
	var tween := create_tween()
	_tweens[id] = {"tween": tween, "to": to}
	tween.tween_method(func(value: float) -> void: material.set_shader_parameter(ALPHA_PARAM, value),
		from, to, FADE_SECONDS * absf(to - from))
	tween.finished.connect(func() -> void:
		_tweens.erase(id)
		if to == 0.0:
			pane.visible = false)
