class_name WorkTrailsLayer
extends Node2D

## **THE ANIMATED HALF OF THE SELECTED BAND'S WORK OVERLAY** (`docs/plan_work_trails.md` sections 1b, 1c
## and 1e): the trails from each worked hex to the camp, the goods travelling on them, and the pulsing
## attention marks.
##
## ⛔ **IT IS A CHILD `Node2D` OF `MapView` WITH ITS OWN `_draw` AND `_process`, AND THAT IS THE POINT.**
## `MapView._draw` redraws every marker and badge on the map and must never run every frame. This layer
## asks for a redraw of ITSELF only while a band is selected, the overlay is not hidden and there is
## something to animate; otherwise `_process` is off and it costs nothing. Being drawn after its parent
## puts it above the markers, which is fine: dots are small and fade at both ends.
##
## It derives nothing. `MapView._draw` hands it the row model's rows (`BandOverlayRenderer`) and the
## camp's centre each time it redraws, so a pan or zoom refreshes the geometry; between those the layer
## only moves dots and pulses marks along the geometry it was last given.

const SQRT3 := 1.7320508

# ---- the trail ----------------------------------------------------------------------------------
const TRAIL_SAMPLES := 24
## Sideways bend of the quadratic, as a share of the trail's length, scaled by a stable seed in -1..1.
const TRAIL_BEND_FACTOR := 0.12
const TRAIL_SEED_X := 7919
const TRAIL_SEED_Y := 104729
const TRAIL_SEED_SPAN := 2001
const TRAIL_BASE_WIDTH := 2.0
const TRAIL_WIDTH_PER_WORKER := 0.12
const TRAIL_MAX_WIDTH := 7.0
const TRAIL_ALPHA := 0.26
const TRAIL_FOCUS_ALPHA := 0.45

# ---- the goods ----------------------------------------------------------------------------------
const DOT_RADIUS_FACTOR := 0.075
const DOT_MIN_RADIUS := 2.0
const QUIET_ALPHA := 0.6
const FULL_ALPHA := 1.0
## Dots drift at this many hex radii a second: slow when quiet, a little faster on focus.
const QUIET_SPEED := 0.35
const FULL_SPEED := 0.6
## 1 + log2(1 + rate / RATE_UNIT) + one per HEXES_PER_DOT of trail length, capped.
const DOT_RATE_UNIT := 0.5
const HEXES_PER_DOT := 2.0
const QUIET_DOTS_MAX := 4
const FULL_DOTS_MULTIPLIER := 3
const FULL_DOTS_MAX := 14
## A by-product's dots are offset along the trail so two accounts do not stack.
const ACCOUNT_PHASE_STEP := 0.37
## Dots fade in and out over this share of the trail at each end.
const END_FADE_SPAN := 0.15

# ---- trade ----------------------------------------------------------------------------------------
const TRADE_LINK_WIDTH := 2.0
const TRADE_LINK_ALPHA := 0.30
const TRADE_LINK_FOCUS_ALPHA := 0.55
const TRADE_DASH := 8.0
const TRADE_PARTY_WIDTH := 2.5
const TRADE_PARTY_ALPHA := 0.55

# ---- the attention marks --------------------------------------------------------------------------
const MARK_RADIUS_FACTOR := 0.17
const MARK_MIN_RADIUS := 7.0
const MARK_FONT_FACTOR := 1.5
const MARK_FILL_ALPHA := 0.95
const MARK_TEXT_COLOR := Color(0.05, 0.06, 0.08, 1.0)
const MARK_GLYPH_ALERT := "!"
const MARK_GLYPH_READY := "⌃"
## Amber and red breathe: radius swings by this share at this many cycles a second.
const PULSE_AMPLITUDE := 0.14
const PULSE_HZ := 0.9
## Ready's halo grows from the mark to this many mark radii over this many seconds, fading out.
const HALO_GROWTH := 1.8
const HALO_PERIOD := 2.6
const HALO_ALPHA := 0.7
const HALO_WIDTH := 2.0

var _view: MapView = null
var _rows: Array = []
var _camp := Vector2.ZERO
var _radius := 0.0
## Per-tile trails built in `set_state`: `tile -> {hex, points, length, width, color, rows}`.
var _trails: Dictionary = {}
var _clock := 0.0
## The selected band's trade (`WorkTradeModel`), set before `set_state` each redraw.
var _trade: Dictionary = {}

func setup(view: MapView) -> void:
	_view = view
	name = "WorkTrailsLayer"
	set_process(false)
	visible = false

func set_trade(trade: Dictionary) -> void:
	_trade = trade

## Called by `MapView._draw` every time it redraws: the rows, the camp centre and the hex radius.
func set_state(rows: Array, camp: Vector2, radius: float) -> void:
	_rows = rows
	_camp = camp
	_radius = radius
	_rebuild_trails()
	var active := _is_active()
	set_process(active)
	visible = active
	queue_redraw()

func _is_active() -> bool:
	return _view != null and not _view.work_overlay_hidden and (not _trails.is_empty() or not _trade.is_empty())

func _process(delta: float) -> void:
	_clock += delta
	if _is_active():
		queue_redraw()
	else:
		set_process(false)
		visible = false

## The bend seed for a tile: stable, so a trail never shimmies between frames.
static func bend_seed(tile: Vector2i) -> float:
	var n := posmod(tile.x * TRAIL_SEED_X + tile.y * TRAIL_SEED_Y, TRAIL_SEED_SPAN)
	return float(n) / float(TRAIL_SEED_SPAN - 1) * 2.0 - 1.0

func _rebuild_trails() -> void:
	_trails.clear()
	if _camp == Vector2.ZERO:
		return
	for row_variant in _rows:
		var row: Dictionary = row_variant
		if not bool(row.get(WorkOverlayModel.ROW_SEEN, true)):
			continue
		var tile: Vector2i = row["tile"]
		var hex: Vector2 = row[WorkOverlayModel.ROW_HEX]
		if hex.distance_to(_camp) < _radius * 0.5:
			# The camp's own hex: nothing to travel.
			if not _trails.has(tile):
				_trails[tile] = {"hex": hex, "points": PackedVector2Array(), "length": 0.0,
					"width": 0.0, "color": WorkOverlayModel.job_color(row), "rows": [], "best": 0}
		elif not _trails.has(tile):
			var points := _curve(hex, _camp, bend_seed(tile))
			_trails[tile] = {"hex": hex, "points": points, "length": _length(points), "width": 0.0,
				"color": WorkOverlayModel.job_color(row), "rows": [], "best": 0}
		var trail: Dictionary = _trails[tile]
		(trail["rows"] as Array).append(row)
		trail["width"] = float(trail["width"]) + float(row[WorkOverlayModel.ROW_WORKERS])
		# The trail wears the colour of the hex's largest job.
		if int(row[WorkOverlayModel.ROW_WORKERS]) > int(trail["best"]):
			trail["best"] = int(row[WorkOverlayModel.ROW_WORKERS])
			trail["color"] = WorkOverlayModel.job_color(row)

static func _curve(from_point: Vector2, to_point: Vector2, bend: float) -> PackedVector2Array:
	var mid := (from_point + to_point) * 0.5
	var along := to_point - from_point
	var control := mid + Vector2(-along.y, along.x) * TRAIL_BEND_FACTOR * bend
	var points := PackedVector2Array()
	for i in range(TRAIL_SAMPLES + 1):
		var t := float(i) / float(TRAIL_SAMPLES)
		points.append(from_point.lerp(control, t).lerp(control.lerp(to_point, t), t))
	return points

static func _length(points: PackedVector2Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		total += points[i - 1].distance_to(points[i])
	return total

## The point `t` (0..1) of the way along a sampled trail.
static func point_at(points: PackedVector2Array, length: float, t: float) -> Vector2:
	if points.size() < 2 or length <= 0.0:
		return points[0] if not points.is_empty() else Vector2.ZERO
	var target := clampf(t, 0.0, 1.0) * length
	var walked := 0.0
	for i in range(1, points.size()):
		var seg := points[i - 1].distance_to(points[i])
		if walked + seg >= target:
			return points[i - 1].lerp(points[i], (target - walked) / maxf(seg, 0.0001))
		walked += seg
	return points[points.size() - 1]

## How many dots a stream of `rate` on a trail of `length` px carries.
static func dot_count(rate: float, length: float, radius: float, full: bool) -> int:
	var by_rate := int(floor(log(1.0 + rate / DOT_RATE_UNIT) / log(2.0)))
	var by_length := int(length / (radius * SQRT3 * HEXES_PER_DOT))
	var n := 1 + by_rate + by_length
	if full:
		return clampi(n * FULL_DOTS_MULTIPLIER, 1, FULL_DOTS_MAX)
	return clampi(n, 1, QUIET_DOTS_MAX)

func _focus(row: Dictionary, tile: Vector2i) -> bool:
	var lit: String = _view.work_highlight_kind()
	if lit != HudWorkTrailsVocab.KIND_NONE and lit == String(row[WorkOverlayModel.ROW_RING_KIND]):
		return true
	return tile == _view.hovered_tile()

func _draw() -> void:
	if not _is_active():
		return
	var lit: String = _view.work_highlight_kind()
	_draw_trade(lit)
	for tile in _trails:
		var trail: Dictionary = _trails[tile]
		var rows: Array = trail["rows"]
		var dim := _tile_alpha(rows, lit)
		var focused := false
		for row in rows:
			focused = focused or _focus(row, tile)
		var points: PackedVector2Array = trail["points"]
		if points.size() >= 2:
			var color: Color = trail["color"]
			color.a = (TRAIL_FOCUS_ALPHA if focused else TRAIL_ALPHA) * dim
			draw_polyline(points, color, minf(TRAIL_BASE_WIDTH
				+ float(trail["width"]) * TRAIL_WIDTH_PER_WORKER, TRAIL_MAX_WIDTH), true)
			for row in rows:
				_draw_dots(row, trail, _focus(row, tile), lit)
		_draw_mark(tile, trail, rows, lit)

## A tile's trail and marks dim unless one of its jobs is the highlighted kind.
func _tile_alpha(rows: Array, lit: String) -> float:
	if lit == HudWorkTrailsVocab.KIND_NONE:
		return 1.0
	for row in rows:
		if String(row[WorkOverlayModel.ROW_RING_KIND]) == lit:
			return 1.0
		if lit == HudWorkTrailsVocab.KIND_BUILD and bool(row.get(WorkOverlayModel.ROW_BUILDING, false)):
			return 1.0
	return BandOverlayRenderer.WORK_DIM_ALPHA

func _draw_dots(row: Dictionary, trail: Dictionary, full: bool, lit: String) -> void:
	var points: PackedVector2Array = trail["points"]
	var length: float = trail["length"]
	var dot_radius := maxf(DOT_MIN_RADIUS, _radius * DOT_RADIUS_FACTOR)
	var speed := _radius * (FULL_SPEED if full else QUIET_SPEED)
	var progress := fmod(_clock * speed / length, 1.0)
	var ring_kind := String(row[WorkOverlayModel.ROW_RING_KIND])
	var streams: Array = []
	var accounts: Array = row.get(WorkOverlayModel.ROW_ACCOUNTS, [])
	for i in range(accounts.size()):
		if i > 0 and not full:
			break
		var account: Dictionary = accounts[i]
		streams.append({"color": WorkOverlayModel.account_color(String(account[WorkOverlayModel.ACCOUNT_ID])),
			"rate": float(account[WorkOverlayModel.ACCOUNT_RATE]), "outward": false,
			"kind": ring_kind, "index": i})
	if int(row.get(WorkOverlayModel.ROW_BUILD_CREW, 0)) > 0:
		streams.append({"color": HudStyle.WORK_BUILD, "rate": float(row[WorkOverlayModel.ROW_BUILD_CREW]),
			"outward": true, "kind": HudWorkTrailsVocab.KIND_BUILD, "index": streams.size()})
	for stream in streams:
		var kind_alpha := 1.0 if lit == HudWorkTrailsVocab.KIND_NONE or lit == String(stream["kind"]) \
			else BandOverlayRenderer.WORK_DIM_ALPHA
		var n := dot_count(float(stream["rate"]), length, _radius, full)
		for k in range(n):
			var t := fmod(progress + float(k) / float(n) + float(stream["index"]) * ACCOUNT_PHASE_STEP, 1.0)
			var fade := minf(minf(t, 1.0 - t) / END_FADE_SPAN, 1.0)
			var along := 1.0 - t if bool(stream["outward"]) else t
			var color: Color = stream["color"]
			color.a = (FULL_ALPHA if full else QUIET_ALPHA) * fade * kind_alpha
			draw_circle(point_at(points, length, along), dot_radius, color)

## Local-exchange links and trade-party trails, in the trade colour. They dim only when ANOTHER kind is lit.
func _draw_trade(lit: String) -> void:
	if _trade.is_empty():
		return
	var all_focus := lit == HudWorkTrailsVocab.KIND_TRADE
	var dim := 1.0 if lit == HudWorkTrailsVocab.KIND_NONE or all_focus else BandOverlayRenderer.WORK_DIM_ALPHA
	var hovered: Vector2i = _view.hovered_tile()
	for link in _trade[WorkTradeModel.KEY_LINKS]:
		var focused: bool = all_focus or hovered == link[WorkTradeModel.LINK_TILE]
		var points: PackedVector2Array = link[WorkTradeModel.LINK_POINTS]
		var color := Color(HudStyle.TRADE, (TRADE_LINK_FOCUS_ALPHA if focused else TRADE_LINK_ALPHA) * dim)
		draw_polyline(points, color, TRADE_LINK_WIDTH, true)
		_draw_streams(points, WorkTradeModel.link_streams(_trade[WorkTradeModel.KEY_GOODS], focused), focused, dim)
	for party in _trade[WorkTradeModel.KEY_PARTIES]:
		var focused: bool = all_focus or hovered == party[WorkTradeModel.PARTY_TILE]
		var points: PackedVector2Array = party[WorkTradeModel.PARTY_POINTS]
		var color := Color(HudStyle.TRADE, (TRADE_LINK_FOCUS_ALPHA if focused else TRADE_PARTY_ALPHA) * dim)
		for i in range(1, points.size()):
			draw_dashed_line(points[i - 1], points[i], color, TRADE_PARTY_WIDTH, TRADE_DASH)
		_draw_streams(points, WorkTradeModel.party_streams(party, focused), focused, dim)

func _draw_streams(points: PackedVector2Array, streams: Array, full: bool, dim: float) -> void:
	var length := _length(points)
	if length <= 0.0:
		return
	var dot_radius := maxf(DOT_MIN_RADIUS, _radius * DOT_RADIUS_FACTOR)
	var speed := _radius * (FULL_SPEED if full else QUIET_SPEED)
	var progress := fmod(_clock * speed / length, 1.0)
	for stream in streams:
		var n := dot_count(float(stream[WorkTradeModel.STREAM_RATE]), length, _radius, full)
		for k in range(n):
			var t := fmod(progress + float(k) / float(n)
				+ float(stream[WorkTradeModel.STREAM_INDEX]) * ACCOUNT_PHASE_STEP, 1.0)
			var fade := minf(minf(t, 1.0 - t) / END_FADE_SPAN, 1.0)
			var along := t if bool(stream[WorkTradeModel.STREAM_FORWARD]) else 1.0 - t
			var color: Color = stream[WorkTradeModel.STREAM_COLOR]
			color.a = (FULL_ALPHA if full else QUIET_ALPHA) * fade * dim
			draw_circle(point_at(points, length, along), dot_radius, color)

func _draw_mark(tile: Vector2i, trail: Dictionary, rows: Array, lit: String) -> void:
	var best: Dictionary = {}
	for row in rows:
		if int(row.get(WorkOverlayModel.ROW_MARK, 0)) > int(best.get(WorkOverlayModel.ROW_MARK, 0)):
			best = row
	if best.is_empty():
		return
	var mark := int(best[WorkOverlayModel.ROW_MARK])
	var center: Vector2 = (trail["hex"] as Vector2) + Vector2(0.0, -_radius)
	var base := maxf(MARK_MIN_RADIUS, _radius * MARK_RADIUS_FACTOR)
	var color := mark_color(mark)
	var dim := _tile_alpha(rows, lit)
	var radius := base
	if mark == WorkOverlayModel.MARK_READY:
		var phase := fmod(_clock / HALO_PERIOD, 1.0)
		var halo := color
		halo.a = (1.0 - phase) * HALO_ALPHA * dim
		draw_arc(center, base * (1.0 + phase * (HALO_GROWTH - 1.0)), 0.0, TAU, 32, halo, HALO_WIDTH)
	else:
		radius = base * (1.0 + PULSE_AMPLITUDE * sin(_clock * TAU * PULSE_HZ))
	var fill := color
	fill.a = MARK_FILL_ALPHA * dim
	draw_circle(center, radius, fill)
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	var glyph := MARK_GLYPH_READY if mark == WorkOverlayModel.MARK_READY else MARK_GLYPH_ALERT
	var size := int(base * MARK_FONT_FACTOR)
	var extent := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var ink := MARK_TEXT_COLOR
	ink.a = dim
	draw_string(font, center + Vector2(-extent.x * 0.5, extent.y * 0.5 - font.get_descent(size)),
		glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, size, ink)

static func mark_color(mark: int) -> Color:
	match mark:
		WorkOverlayModel.MARK_STALLED: return HudStyle.WORK_MARK_STALLED
		WorkOverlayModel.MARK_READY: return HudStyle.WORK_MARK_READY
	return HudStyle.WORK_MARK_WARN
