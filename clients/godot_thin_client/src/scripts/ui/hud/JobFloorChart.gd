class_name JobFloorChart
extends HarvestFloorChart

## **The floor dial in the new look**: how fast the source grows back against how much is left standing,
## with the setting as a gold line. The model, the keyboard keys and the drag are `HarvestFloorChart`'s;
## only the drawing and the axis are its own (left to right is the stock, `0` to all of it).

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
## Model keys of a limit the standing step puts under the setting.
const LIMIT_FLOOR := "limit_floor"
const LIMIT_WORDS := "limit_words"


func _init() -> void:
	super()
	custom_minimum_size = J.CHART_SIZE
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## The stock runs left to right here, so the base's up-and-down resize cursor would point the wrong way.
func set_model(model: Dictionary) -> void:
	super(model)
	if _has_floor_axis():
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## The part of the box the curve is drawn in: the labels stand above and below it.
func _plot_rect() -> Rect2:
	return Rect2(0.0, J.CHART_LABEL_ROW, size.x, maxf(size.y - J.CHART_LABEL_ROW * 2.0, 0.0))


func _emit_from_point(point: Vector2, committed: bool) -> void:
	var plot := _plot_rect()
	if plot.size.x <= 0.0:
		return
	_emit_floor((point.x - plot.position.x) / plot.size.x, committed)


func _draw() -> void:
	if not bool(_model.get("known", false)):
		return
	var plot := _plot_rect()
	var samples: PackedFloat32Array = _model.get("samples", PackedFloat32Array())
	var floor_value := clampf(float(_model.get("floor", 0.0)), 0.0, 1.0)
	var now := clampf(float(_model.get("stock_fraction", 0.0)), 0.0, 1.0)
	var peak := 0.0
	for sample in samples:
		peak = maxf(peak, sample)
	var curve := PackedVector2Array()
	for step in J.CHART_STEPS + 1:
		var fraction := float(step) / float(J.CHART_STEPS)
		curve.push_back(_point(plot, samples, peak, fraction))
	var area := curve.duplicate()
	area.push_back(Vector2(plot.end.x, plot.end.y))
	area.push_back(Vector2(plot.position.x, plot.end.y))
	if peak > 0.0:
		draw_colored_polygon(area, Color(LookStyle.INK, J.CHART_AREA_ALPHA))
		draw_polyline(curve, LookStyle.STRAW, J.CHART_CURVE_WIDTH, true)
	_draw_dies_out(plot)
	draw_line(Vector2(plot.position.x, plot.end.y), plot.end, LookStyle.TRACK, 1.0)
	if _model.has(LIMIT_FLOOR):
		_draw_limit(plot, float(_model[LIMIT_FLOOR]), String(_model[LIMIT_WORDS]))
	var at := plot.position.x + plot.size.x * floor_value
	draw_line(Vector2(at, plot.position.y - J.CHART_OVERHANG), Vector2(at, plot.end.y), LookStyle.GOLD,
		J.CHART_FLOOR_WIDTH)
	var here := plot.position.x + plot.size.x * now
	draw_line(Vector2(here, plot.position.y - J.CHART_OVERHANG), Vector2(here, plot.end.y), LookStyle.INK, 1.0)
	draw_circle(_point(plot, samples, peak, now), J.CHART_DOT, LookStyle.INK)
	_label(J.CHART_NOW % SourceForecast.floor_percent(now), here, J.CHART_TOP_BASELINE, LookStyle.INK)
	_label(J.CHART_LEAVE % SourceForecast.floor_percent(floor_value), at,
		size.y - J.CHART_FOOT_GAP, LookStyle.GOLD)


## The stock a herd does not come back from, shaded and named (a patch and a working have none).
func _draw_dies_out(plot: Rect2) -> void:
	for zone_variant in _model.get("phase_zones", []):
		var zone: Dictionary = zone_variant
		if String(zone.get("phase", "")) != SourceForecast.ECOLOGY_PHASE_COLLAPSING:
			continue
		var wide := plot.size.x * clampf(float(zone.get("high", 0.0)), 0.0, 1.0)
		draw_rect(Rect2(plot.position, Vector2(wide, plot.size.y)),
			Color(LookStyle.DANGER, J.CHART_ZONE_ALPHA))
		draw_string(LookStyle.text_font(), Vector2(plot.position.x, plot.end.y - J.CHART_LIMIT_GAP),
			J.DIES_OUT, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE, LookStyle.DANGER)


## The step's own limit: a thin quiet line, named beside it just over the foot.
func _draw_limit(plot: Rect2, limit: float, words: String) -> void:
	var at := plot.position.x + plot.size.x * limit
	draw_line(Vector2(at, plot.position.y), Vector2(at, plot.end.y), LookStyle.QUIET, 1.0)
	var font := LookStyle.text_font()
	var wide := font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
	var x := at - wide - J.CHART_LIMIT_GAP
	if x < 0.0:
		x = at + J.CHART_LIMIT_GAP
	draw_string(font, Vector2(x, plot.end.y - J.CHART_LIMIT_GAP), words, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		LookStyle.NOTE_SIZE, LookStyle.QUIET)


func _point(plot: Rect2, samples: PackedFloat32Array, peak: float, fraction: float) -> Vector2:
	var grown := maxf(SourceForecast.regrowth_at(samples, fraction), 0.0)
	var height := grown / peak if peak > 0.0 else 0.0
	return Vector2(plot.position.x + plot.size.x * fraction, plot.end.y - plot.size.y * height * J.CHART_HUMP)


## A word centred on `x`, kept inside the box.
func _label(content: String, x: float, baseline: float, colour: Color) -> void:
	var font := LookStyle.strong_font()
	var wide := font.get_string_size(content, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
	draw_string(font, Vector2(clampf(x - wide * 0.5, 0.0, maxf(size.x - wide, 0.0)), baseline), content,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE, colour)
