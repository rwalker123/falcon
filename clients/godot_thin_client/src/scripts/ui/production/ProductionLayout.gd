class_name ProductionLayout
extends RefCounted

## **WHERE THE THREE PANELS SIT IN THEIR ROOM** — pure rectangle arithmetic, all-`static`, so a
## harness can ask it the same question the HUD does and a window size is the only input.
##
## The room is the HUD's stage rect (`StageController.stage_rect()`): the floating room pulled off every
## dock, bar and overlay, intersected with the gap between the two lateral columns. That is what keeps
## the group clear of the band dock, the event bar, the selection card, the minimap and the turn orb
## without naming any of them.
##
## **WIDTH HAS THREE STAGES, NONE A FRACTION OF THE WINDOW.** Wide: a room holding the nominal 330 / 460
## panels plus `MAP_GAP_WIDE` of map spends what is left growing both inward, in proportion to the room
## each has below its cap (`RAIL_MAX_WIDTH`, `DETAIL_MAX_WIDTH`) — continuous, and exactly nominal at the
## stage's threshold, so a room under it is laid out as it always was. Nominal: both fit with `MAP_GAP_MIN`
## of map. Narrow: they shrink toward their floors, and never below them while the room has anything to give.
## The strip rides between the panels when that gap can hold it, and otherwise runs across the top with
## the panels beneath it.

const KEY_STRIP := "strip"
const KEY_RAIL := "rail"
const KEY_DETAIL := "detail"

## `{strip, rail, detail}` rects in the room's own coordinate space.
static func compute(room: Rect2) -> Dictionary:
	var margin := HudProductionVocab.EDGE_MARGIN
	var inner := room.grow(-margin)
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return {KEY_STRIP: Rect2(), KEY_RAIL: Rect2(), KEY_DETAIL: Rect2()}
	var widths := _panel_widths(inner.size.x)
	var rail_w: float = widths.x
	var detail_w: float = widths.y
	var between: float = inner.size.x - rail_w - detail_w - 2.0 * HudProductionVocab.PANEL_GAP
	var strip_h := HudProductionVocab.STRIP_HEIGHT
	var rail := Rect2()
	var detail := Rect2()
	var strip := Rect2()
	if between >= HudProductionVocab.STRIP_MIN_WIDTH:
		# The strip sits between the panels, at the top, no wider than it needs to be.
		var strip_w := minf(between, HudProductionVocab.STRIP_MAX_WIDTH)
		var centre_x: float = inner.position.x + rail_w + HudProductionVocab.PANEL_GAP + between * 0.5
		strip = Rect2(centre_x - strip_w * 0.5, inner.position.y, strip_w, strip_h)
		rail = Rect2(inner.position, Vector2(rail_w, inner.size.y))
		detail = Rect2(Vector2(inner.end.x - detail_w, inner.position.y), Vector2(detail_w, inner.size.y))
	else:
		# Too tight for the strip between them: it runs across the top and the panels start beneath it.
		strip = Rect2(inner.position, Vector2(inner.size.x, strip_h))
		var top: float = inner.position.y + strip_h + HudProductionVocab.PANEL_GAP
		var height: float = maxf(inner.end.y - top, 0.0)
		rail = Rect2(Vector2(inner.position.x, top), Vector2(rail_w, height))
		detail = Rect2(Vector2(inner.end.x - detail_w, top), Vector2(detail_w, height))
	return {KEY_STRIP: strip, KEY_RAIL: rail, KEY_DETAIL: detail}

## `Vector2(rail, detail)` widths for a room `available` wide: grown past nominal when the room can spare
## it, nominal when both fit with the map gap between, else shrunk together toward their floors, else (a room too narrow even for those) split in
## proportion to what is left.
static func _panel_widths(available: float) -> Vector2:
	var nominal := HudProductionVocab.RAIL_WIDTH + HudProductionVocab.DETAIL_WIDTH
	var spend := available - 2.0 * HudProductionVocab.PANEL_GAP - HudProductionVocab.MAP_GAP_MIN
	var wide_extra := available - 2.0 * HudProductionVocab.PANEL_GAP - HudProductionVocab.MAP_GAP_WIDE - nominal
	if wide_extra > 0.0:
		var rail_room := HudProductionVocab.RAIL_MAX_WIDTH - HudProductionVocab.RAIL_WIDTH
		var detail_room := HudProductionVocab.DETAIL_MAX_WIDTH - HudProductionVocab.DETAIL_WIDTH
		var grow := minf(wide_extra, rail_room + detail_room)
		var rail_share := rail_room / (rail_room + detail_room)
		return Vector2(
			HudProductionVocab.RAIL_WIDTH + grow * rail_share,
			HudProductionVocab.DETAIL_WIDTH + grow * (1.0 - rail_share))
	if spend >= nominal:
		return Vector2(HudProductionVocab.RAIL_WIDTH, HudProductionVocab.DETAIL_WIDTH)
	var floors := HudProductionVocab.RAIL_MIN_WIDTH + HudProductionVocab.DETAIL_MIN_WIDTH
	if spend >= floors:
		var share := (spend - floors) / (nominal - floors)
		return Vector2(
			lerpf(HudProductionVocab.RAIL_MIN_WIDTH, HudProductionVocab.RAIL_WIDTH, share),
			lerpf(HudProductionVocab.DETAIL_MIN_WIDTH, HudProductionVocab.DETAIL_WIDTH, share))
	var room := maxf(available - 2.0 * HudProductionVocab.PANEL_GAP, 0.0)
	var rail_share := HudProductionVocab.RAIL_MIN_WIDTH / floors
	return Vector2(room * rail_share, room * (1.0 - rail_share))
