class_name MapMarkShapes
extends RefCounted

## **The shapes of the small map**: round for your wards, a diamond for one in danger, a square for
## another people, a ring on what is selected. The shape says which; the colour only helps.

const WARD_RADIUS := 4.5
const DANGER_REACH := 6.5
const OTHER_HALF := 3.5
const RING_RADIUS := 8.5
const RING_WIDTH := 1.5
const EDGE_WIDTH := 1.0
const RING_SEGMENTS := 24
const EDGE := Color(0.0, 0.0, 0.0, 0.6)
## The line outside the gold ring, which reads on pale land.
const RING_EDGE := Color(0.0, 0.0, 0.0, 0.85)
const FRAME_WIDTH := 1.5
const FRAME_ALPHA := 0.7


static func small(canvas: CanvasItem, at: Vector2, kind: MapModel.Mark) -> void:
	match kind:
		MapModel.Mark.WARD:
			canvas.draw_circle(at, WARD_RADIUS + EDGE_WIDTH, EDGE)
			canvas.draw_circle(at, WARD_RADIUS, LookStyle.INK)
		MapModel.Mark.DANGER:
			canvas.draw_colored_polygon(diamond(at, DANGER_REACH + EDGE_WIDTH), EDGE)
			canvas.draw_colored_polygon(diamond(at, DANGER_REACH), LookStyle.DANGER)
		MapModel.Mark.OTHER:
			var half := Vector2(OTHER_HALF, OTHER_HALF)
			canvas.draw_rect(Rect2(at - half - Vector2.ONE, half * 2.0 + Vector2.ONE * 2.0), EDGE)
			canvas.draw_rect(Rect2(at - half, half * 2.0), LookStyle.QUIET)


static func diamond(at: Vector2, reach: float) -> PackedVector2Array:
	return PackedVector2Array([at + Vector2(0.0, -reach), at + Vector2(reach, 0.0),
		at + Vector2(0.0, reach), at + Vector2(-reach, 0.0)])


static func ring(canvas: CanvasItem, at: Vector2, radius: float = RING_RADIUS, width: float = RING_WIDTH,
		segments: int = RING_SEGMENTS) -> void:
	canvas.draw_arc(at, radius + (width + EDGE_WIDTH) * 0.5, 0.0, TAU, segments, RING_EDGE, EDGE_WIDTH, true)
	canvas.draw_arc(at, radius, 0.0, TAU, segments, LookStyle.GOLD, width, true)


static func view_frame(canvas: CanvasItem, rect: Rect2) -> void:
	canvas.draw_rect(rect, Color(LookStyle.INK, FRAME_ALPHA), false, FRAME_WIDTH)
