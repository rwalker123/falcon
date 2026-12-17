class_name MusterRenderer
extends RefCounted

## **THE MUSTER POINTS ON THE MAP** (`docs/plan_battles.md`, "Muster points"), in the marker family
## (`.claude/rules/client/map-markers.md`): each point is a hex OUTLINE just inside its hex edge, in the player's people's
## colour, never a badge or an icon (a busy hex has no room for one). The default point carries a second, inner line. The name
## rides the hover card (`names_at`, read by `MapView._tile_info_at`). MapView owns one and calls `draw_marks` after the battles.
## The model is `MusterController.map_changed`'s `{points, visible}`: the points show while the order of battle is open or any
## own unit has a muster hex.

var _view: MapView
var _model: Dictionary = {}

func _init(view: MapView) -> void:
	_view = view

func set_model(model: Dictionary) -> void:
	_model = model

func reset() -> void:
	_model = {}

func is_visible() -> bool:
	return bool(_model.get("visible", false))

## The points drawn, `[{id, name, x, y, is_default}]`; empty while hidden.
func shown_points() -> Array:
	return _model.get("points", []) if is_visible() else []

## The names of the points on hex (x, y): the hover card's `Muster · <name>` tags.
func names_at(x: int, y: int) -> Array:
	var names: Array = []
	for point_variant in shown_points():
		var point: Dictionary = point_variant
		if int(point.get(HudMusterVocab.POINT_X_KEY, -1)) == x and int(point.get(HudMusterVocab.POINT_Y_KEY, -1)) == y:
			names.append(String(point.get(HudMusterVocab.POINT_NAME_KEY, "")))
	return names

func draw_marks(radius: float, origin: Vector2) -> void:
	var ink: Color = MapView.faction_color(HudConst.PLAYER_FACTION_ID, HudStyle.SIGNAL)
	for point_variant in shown_points():
		var point: Dictionary = point_variant
		var centre: Vector2 = _view._hex_center_wrapped(int(point.get(HudMusterVocab.POINT_X_KEY, 0)),
			int(point.get(HudMusterVocab.POINT_Y_KEY, 0)), radius, origin)
		_draw_outline(centre, radius, HudMusterVocab.OUTLINE_INSET, Color(ink, HudMusterVocab.OUTLINE_ALPHA))
		if bool(point.get(HudMusterVocab.POINT_DEFAULT_KEY, false)):
			_draw_outline(centre, radius, HudMusterVocab.OUTLINE_DEFAULT_INSET, Color(ink, HudMusterVocab.OUTLINE_DEFAULT_ALPHA))

## One closed line `inset` px inside the hex's corners, a constant width on screen at every zoom.
func _draw_outline(centre: Vector2, radius: float, inset: float, ink: Color) -> void:
	var corners: PackedVector2Array = _view._hex_points(centre, maxf(radius - inset, 0.0), true)
	_view.draw_polyline(corners, ink, HudMusterVocab.OUTLINE_WIDTH, true)
