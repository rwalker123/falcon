class_name HexPerimeter
extends RefCounted

## THE HEX PERIMETER AS A 0..1 RUNNER — shared by every map renderer that splits one hex's outline between
## several things (`BandOverlayRenderer`'s work outlines, `ProductionMarksRenderer`'s bench outlines).
## All-`static`, stateless. The perimeter starts at the top vertex and runs clockwise (screen angles grow
## clockwise), so two renderers asking for `u = 0.25` mean the same point.

const VERTEX_COUNT := 6
const START_ANGLE := -PI * 0.5

## The point `u` (0..1) of the way round a hex of radius `r`, clockwise from the top vertex.
static func point(center: Vector2, r: float, u: float) -> Vector2:
	var edge := clampf(u, 0.0, 1.0) * float(VERTEX_COUNT)
	var i := mini(int(floor(edge)), VERTEX_COUNT - 1)
	var frac := edge - float(i)
	var a := START_ANGLE + float(i) * TAU / float(VERTEX_COUNT)
	var b := a + TAU / float(VERTEX_COUNT)
	return center + Vector2(cos(a), sin(a)).lerp(Vector2(cos(b), sin(b)), frac) * r

## The polyline of the perimeter between `u0` and `u1`, corners included.
static func polyline(center: Vector2, r: float, u0: float, u1: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.append(point(center, r, u0))
	for k in range(1, VERTEX_COUNT):
		var uk := float(k) / float(VERTEX_COUNT)
		if uk > u0 and uk < u1:
			pts.append(point(center, r, uk))
	pts.append(point(center, r, u1))
	return pts
