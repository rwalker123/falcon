class_name VitalsIssueGraph
extends Control

## The small `_draw` Control behind an issue card's split bar, factor gauges and pip row (#1008).
## One mode per instance; everything is drawn with primitives (the hatched "loss" segment with lines,
## never a texture), sized from `HudVitalsVocab`.

enum Mode { BAR, GAUGE, PIPS }

var mode: int = Mode.BAR
## BAR: `[{share, color, hatch}]`. GAUGE: `share` is the fill. PIPS: `{filled, over, total}`.
var segments: Array = []
var gauge_share: float = 0.0
var gauge_color: Color = Color.WHITE
var pips: Dictionary = {}

static func bar(parts: Array) -> VitalsIssueGraph:
	var g := VitalsIssueGraph.new()
	g.mode = Mode.BAR
	g.segments = parts
	g.custom_minimum_size = Vector2(0.0, HudVitalsVocab.BAR_HEIGHT)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g

static func gauge(share: float, color: Color) -> VitalsIssueGraph:
	var g := VitalsIssueGraph.new()
	g.mode = Mode.GAUGE
	g.gauge_share = share
	g.gauge_color = color
	g.custom_minimum_size = Vector2(0.0, HudVitalsVocab.GAUGE_HEIGHT)
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g

static func pip_row(state: Dictionary, color: Color) -> VitalsIssueGraph:
	var g := VitalsIssueGraph.new()
	g.mode = Mode.PIPS
	g.pips = state
	g.gauge_color = color
	var drawn := mini(int(state.get(HudVitalsVocab.KEY_TOTAL, 0)), HudVitalsVocab.PIP_MAX_DRAWN)
	g.custom_minimum_size = Vector2(drawn * (HudVitalsVocab.PIP_PX + HudVitalsVocab.PIP_GAP), HudVitalsVocab.PIP_PX)
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g

func _draw() -> void:
	match mode:
		Mode.BAR:
			_draw_bar()
		Mode.GAUGE:
			_draw_gauge()
		Mode.PIPS:
			_draw_pips()

func _draw_bar() -> void:
	var gaps := maxf(float(segments.size() - 1), 0.0) * HudVitalsVocab.BAR_SEGMENT_GAP
	var usable := maxf(size.x - gaps, 0.0)
	var x := 0.0
	for seg in segments:
		var w := usable * float(seg[HudVitalsVocab.KEY_SHARE])
		var rect := Rect2(x, 0.0, w, size.y)
		var color: Color = seg[HudVitalsVocab.KEY_COLOR]
		if bool(seg.get(HudVitalsVocab.KEY_HATCH, false)):
			_draw_hatched(rect, color)
		else:
			draw_rect(rect, color)
		x += w + HudVitalsVocab.BAR_SEGMENT_GAP

## A wash in the colour, with diagonal lines clipped to the segment.
func _draw_hatched(rect: Rect2, color: Color) -> void:
	draw_rect(rect, Color(color, HudVitalsVocab.HATCH_WASH_ALPHA))
	var h := rect.size.y
	var start := rect.position.x - h
	var step := HudVitalsVocab.BAR_HATCH_SPACING
	var x := start
	while x < rect.end.x:
		var a := Vector2(x, rect.end.y)
		var b := Vector2(x + h, rect.position.y)
		# Clip the line to the rect's x-range.
		var clipped := _clip_x(a, b, rect.position.x, rect.end.x)
		if clipped.size() == 2:
			draw_line(clipped[0], clipped[1], color, HudVitalsVocab.BAR_HATCH_WIDTH)
		x += step
	draw_rect(rect, color, false, HudVitalsVocab.BAR_HATCH_WIDTH)

static func _clip_x(a: Vector2, b: Vector2, x0: float, x1: float) -> Array:
	if a.x < x0:
		a = a.lerp(b, (x0 - a.x) / (b.x - a.x))
	if b.x > x1:
		b = a.lerp(b, (x1 - a.x) / (b.x - a.x))
	if b.x <= a.x:
		return []
	return [a, b]

func _draw_gauge() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(gauge_color, HudVitalsVocab.GAUGE_TRACK_ALPHA))
	draw_rect(Rect2(0.0, 0.0, size.x * clampf(gauge_share, 0.0, 1.0), size.y), gauge_color)

func _draw_pips() -> void:
	var total := mini(int(pips.get(HudVitalsVocab.KEY_TOTAL, 0)), HudVitalsVocab.PIP_MAX_DRAWN)
	var filled := int(pips.get(HudVitalsVocab.KEY_FILLED, 0))
	var step := HudVitalsVocab.PIP_PX + HudVitalsVocab.PIP_GAP
	for i in range(total):
		var rect := Rect2(i * step, 0.0, HudVitalsVocab.PIP_PX, HudVitalsVocab.PIP_PX)
		if i < filled:
			draw_rect(rect, gauge_color)
		else:
			# Over-room pips are the warn-toned ones.
			draw_rect(rect, HudStyle.WARN if int(pips.get(HudVitalsVocab.KEY_OVER, 0)) > 0 else Color(gauge_color, HudVitalsVocab.GAUGE_TRACK_ALPHA))
