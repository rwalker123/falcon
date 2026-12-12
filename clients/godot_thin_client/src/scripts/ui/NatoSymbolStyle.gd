class_name NatoSymbolStyle
extends UnitSymbolStyle

## **THE NATO / APP-6 STYLE**: a rectangle frame for my people's unit and a diamond for another people's, the
## land-unit function icons of `UnitSymbolIcons`, and the order of battle's own level marks above the frame. The
## only `UnitSymbolStyle` built.

## A rectangle is wider than it is tall, NATO's 3:2 (width over height).
const FRAME_ASPECT := 1.5
const FRAME_HEIGHT_SHARE := 1.0 / FRAME_ASPECT
## The diamond's reach on its vertical axis, against its half width.
const DIAMOND_HEIGHT_SHARE := 1.0
## The icon box inside a rectangle, as a share of the frame's interior; and inside a diamond, the half side of
## the inscribed square as a share of the half width.
const RECT_ICON_INSET := 0.72
const DIAMOND_ICON_HALF_SHARE := 0.5

func default_function() -> String:
	return UnitSymbolIcons.DEFAULT_FUNCTION

func function_of(unit: Dictionary) -> String:
	return UnitSymbolIcons.function_of(unit)

func resolve_function(key: String) -> String:
	return UnitSymbolIcons.resolve(key)

func modifiers_of(unit: Dictionary) -> Array:
	var out: Array = []
	for key in unit.get(UnitSymbolIcons.UNIT_MODIFIERS_KEY, []):
		if UnitSymbolIcons.MODIFIERS.has(String(key)):
			out.append(String(key))
	return out

func frame_points(at: Vector2, half: float, other: bool) -> PackedVector2Array:
	if other:
		var reach := half * DIAMOND_HEIGHT_SHARE
		return PackedVector2Array([at + Vector2(0.0, -reach), at + Vector2(half, 0.0),
			at + Vector2(0.0, reach), at + Vector2(-half, 0.0)])
	var height := half * FRAME_HEIGHT_SHARE
	return PackedVector2Array([at + Vector2(-half, -height), at + Vector2(half, -height),
		at + Vector2(half, height), at + Vector2(-half, height)])

func frame_half_height(half: float, other: bool) -> float:
	return half * (DIAMOND_HEIGHT_SHARE if other else FRAME_HEIGHT_SHARE)

func icon_box(at: Vector2, half: float, other: bool) -> Rect2:
	if other:
		var side := half * DIAMOND_ICON_HALF_SHARE
		return Rect2(at - Vector2(side, side), Vector2(side, side) * 2.0)
	var span := Vector2(half, half * FRAME_HEIGHT_SHARE) * RECT_ICON_INSET
	return Rect2(at - span, span * 2.0)

func draw_icon(canvas: CanvasItem, key: String, box: Rect2, ink: Color, width: float) -> void:
	UnitSymbolIcons.draw_icon(canvas, key, box, ink, width)

func level_text(level: int) -> String:
	return ArmyTree.level_mark(level)

func draw_modifier(canvas: CanvasItem, key: String, box: Rect2, frame: Rect2, ink: Color, width: float,
		other: bool) -> void:
	UnitSymbolIcons.draw_modifier(canvas, key, box, frame, ink, width, other)

func function_keys() -> Array:
	return UnitSymbolIcons.FUNCTION_ICONS.keys()

func modifier_keys() -> Array:
	return UnitSymbolIcons.MODIFIERS.keys()
