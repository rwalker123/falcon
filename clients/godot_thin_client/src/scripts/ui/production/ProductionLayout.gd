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
## **TWO ARRANGEMENTS.** *Group* (a room that holds the rail, a `STRIP_WIDE_WIDTH` strip and a nominal detail
## panel side by side with `PANEL_GAP` between): ONE group from the room's left edge — rail, strip directly
## right of it, detail directly right of the strip, tops aligned, the same `PANEL_GAP` between each. The
## detail panel's left edge depends on the room alone, never on the view it shows, and it grows rightward: its
## width is what the view asks for (`detail_want`), up to the room that is left, and the rest is open map on
## the right. Once the room can also give the detail panel `DETAIL_MAX_WIDTH`, the rail grows (to
## `RAIL_MAX_WIDTH`) with what is left over. *Edge-anchored* (every smaller room): the rail on the left edge,
## the detail panel on the right edge at its nominal width, shrunk toward its floor when the room is short,
## the strip between them when that gap can hold it and otherwise across the top with the panels beneath it.
## The group arrangement is exactly the edge-anchored one at the room where it begins, so there is no jump.

const KEY_STRIP := "strip"
const KEY_RAIL := "rail"
const KEY_DETAIL := "detail"
## The widest the detail panel could be in this room (equal to `detail` unless the group arrangement is
## holding it narrower than the room allows), and whether the group arrangement is in force.
const KEY_DETAIL_ROOM := "detail_room"
const KEY_GROUP := "group"

## `{strip, rail, detail, detail_room, group}` in the room's own coordinate space. `detail_want` is the width the
## shown view asks for (0 for "as wide as the room allows"); only the group arrangement honours it.
static func compute(room: Rect2, detail_want: float = 0.0) -> Dictionary:
	var margin := HudProductionVocab.EDGE_MARGIN
	var inner := room.grow(-margin)
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return {KEY_STRIP: Rect2(), KEY_RAIL: Rect2(), KEY_DETAIL: Rect2(), KEY_DETAIL_ROOM: Rect2(), KEY_GROUP: false}
	var gap := HudProductionVocab.PANEL_GAP
	var strip_h := HudProductionVocab.STRIP_HEIGHT
	var group_min := HudProductionVocab.RAIL_WIDTH + HudProductionVocab.STRIP_WIDE_WIDTH \
		+ HudProductionVocab.DETAIL_WIDTH + 2.0 * gap
	if inner.size.x >= group_min:
		var spare := inner.size.x - (HudProductionVocab.RAIL_WIDTH + HudProductionVocab.STRIP_WIDE_WIDTH
			+ HudProductionVocab.DETAIL_MAX_WIDTH + 2.0 * gap)
		var rail_w := HudProductionVocab.RAIL_WIDTH + clampf(spare, 0.0,
			HudProductionVocab.RAIL_MAX_WIDTH - HudProductionVocab.RAIL_WIDTH)
		var strip_x := inner.position.x + rail_w + gap
		var detail_x := strip_x + HudProductionVocab.STRIP_WIDE_WIDTH + gap
		var room_w := inner.end.x - detail_x
		var detail_w := room_w if detail_want <= 0.0 else minf(detail_want, room_w)
		return {
			KEY_RAIL: Rect2(inner.position, Vector2(rail_w, inner.size.y)),
			KEY_STRIP: Rect2(strip_x, inner.position.y, HudProductionVocab.STRIP_WIDE_WIDTH, strip_h),
			KEY_DETAIL: Rect2(detail_x, inner.position.y, detail_w, inner.size.y),
			KEY_DETAIL_ROOM: Rect2(detail_x, inner.position.y, room_w, inner.size.y),
			KEY_GROUP: true,
		}
	var widths := _panel_widths(inner.size.x)
	var rail_w: float = widths.x
	var detail_w: float = widths.y
	var between: float = inner.size.x - rail_w - detail_w - 2.0 * gap
	var rail := Rect2()
	var detail := Rect2()
	var strip := Rect2()
	if between >= HudProductionVocab.STRIP_MIN_WIDTH:
		# The strip sits between the panels, at the top, no wider than it needs to be.
		var strip_w := minf(between, HudProductionVocab.STRIP_MAX_WIDTH)
		var centre_x: float = inner.position.x + rail_w + gap + between * 0.5
		strip = Rect2(centre_x - strip_w * 0.5, inner.position.y, strip_w, strip_h)
		rail = Rect2(inner.position, Vector2(rail_w, inner.size.y))
		detail = Rect2(Vector2(inner.end.x - detail_w, inner.position.y), Vector2(detail_w, inner.size.y))
	else:
		# Too tight for the strip between them: it runs across the top and the panels start beneath it.
		strip = Rect2(inner.position, Vector2(inner.size.x, strip_h))
		var top: float = inner.position.y + strip_h + gap
		var height: float = maxf(inner.end.y - top, 0.0)
		rail = Rect2(Vector2(inner.position.x, top), Vector2(rail_w, height))
		detail = Rect2(Vector2(inner.end.x - detail_w, top), Vector2(detail_w, height))
	return {KEY_STRIP: strip, KEY_RAIL: rail, KEY_DETAIL: detail, KEY_DETAIL_ROOM: detail, KEY_GROUP: false}

## `Vector2(rail, detail)` widths for an edge-anchored room `available` wide: nominal when both fit with the
## map gap between, else shrunk together toward their floors, else (a room too narrow even for those) split
## in proportion to what is left.
static func _panel_widths(available: float) -> Vector2:
	var nominal := HudProductionVocab.RAIL_WIDTH + HudProductionVocab.DETAIL_WIDTH
	var spend := available - 2.0 * HudProductionVocab.PANEL_GAP - HudProductionVocab.MAP_GAP_MIN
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
