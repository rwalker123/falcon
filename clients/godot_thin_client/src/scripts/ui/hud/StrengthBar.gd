class_name StrengthBar
extends Control

## **THE STRENGTH BAR** (`docs/plan_battles.md`, "Decided: Strength, Readiness and the force card (#1003)"): a solid part up to
## `low` (the Strength the viewer is sure of), a striped part from `low` to `high` (as much more as there could be), and, when
## `mine` is set, a blue mark with its label (our camp's Strength, the camp the army is closing on). One drawn widget for the
## enemy-army card, the force card and each force-card unit row, so they cannot disagree about what a bar means.
##
## `compact` is the unit row's small bar: it fills its whole height, the part from `low` to `high` is a fainter solid
## (a stripe is noise at that size) and no mark is drawn. `scale_max` fixes the full length so a column of rows shares
## one scale; 0 means "fit this bar's own largest figure".

const BAR_HEIGHT := 10.0
const STRIPE_STEP := 5.0
const HEADROOM := 1.15
const TICK_WIDTH := 2.0
const TICK_OVERHANG := 2.0
const LABEL_FONT := 10
const STROKE_FINE := 1.2
## The faint part of a compact bar is the dim ink at this alpha.
const COMPACT_FAINT_ALPHA := 0.45

var low := 0
var high := 0
var mine := -1
var mine_label := ""
var compact := false
var scale_max := 0.0

func _draw() -> void:
	var bar := Rect2(0.0, 0.0 if compact else size.y - BAR_HEIGHT, size.x, size.y if compact else BAR_HEIGHT)
	var top := maxf(float(maxi(high, maxi(mine, 1))) * (1.0 if compact else HEADROOM), 1.0)
	if scale_max > 0.0:
		top = scale_max
	draw_rect(bar, HudStyle.LINE_SOFT)
	var low_x := bar.size.x * clampf(float(low) / top, 0.0, 1.0)
	var high_x := bar.size.x * clampf(float(high) / top, 0.0, 1.0)
	draw_rect(Rect2(bar.position.x, bar.position.y, low_x, bar.size.y), HudStyle.INK)
	var stripe := HudStyle.INK_DIM
	if compact:
		var faint := stripe
		faint.a = COMPACT_FAINT_ALPHA
		draw_rect(Rect2(low_x, bar.position.y, high_x - low_x, bar.size.y), faint)
		return
	var x := low_x + STRIPE_STEP * 0.5
	while x < high_x:
		draw_line(Vector2(x, bar.position.y), Vector2(x, bar.end.y), stripe, STROKE_FINE)
		x += STRIPE_STEP
	if high > low:
		draw_rect(Rect2(low_x, bar.position.y, high_x - low_x, bar.size.y), stripe, false, STROKE_FINE)
	if mine >= 0:
		var tick_x := clampf(bar.size.x * float(mine) / top, 0.0, bar.size.x)
		draw_line(Vector2(tick_x, bar.position.y - TICK_OVERHANG), Vector2(tick_x, bar.end.y), HudStyle.VOICE_INK, TICK_WIDTH)
		var font := get_theme_default_font()
		var text_width := font.get_string_size(mine_label, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT).x
		var text_x := clampf(tick_x - text_width * 0.5, 0.0, maxf(size.x - text_width, 0.0))
		draw_string(font, Vector2(text_x, float(LABEL_FONT)), mine_label, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT,
			HudStyle.VOICE_INK)
