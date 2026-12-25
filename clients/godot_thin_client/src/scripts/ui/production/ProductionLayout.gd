class_name ProductionLayout
extends RefCounted

## **WHERE THE ONE MENU SITS IN ITS ROOM** — pure rectangle arithmetic, all-`static`, so a harness can ask it the same
## question the HUD does and a window size is the only input.
##
## The room is the HUD's stage rect (`StageController.stage_rect()`): the floating room pulled off every dock, bar
## and overlay, intersected with the gap between the two lateral columns. That is what keeps the menu clear of the
## band dock, the event bar, the selection card, the minimap and the turn orb without naming any.
##
## The menu stands at the room's left edge, its top at the room's top. Its width is what the bench rows need at full
## (`PLACE_ROW_WIDTH` plus the card chrome), shrunk with the room toward `MENU_MIN_WIDTH`; **it does not depend on the
## view it shows** — a view that asks for more width lives inside it. The rest of the room is open map.

const KEY_MENU := "menu"

## The card chrome and scroll gutter the menu spends outside its content.
static func chrome_width() -> float:
	return HudStyle.card_stylebox().get_minimum_size().x + HudProductionVocab.SCROLL_GUTTER

## `{menu}` in the room's own coordinate space; `Rect2()` for a room too small to hold anything.
static func compute(room: Rect2) -> Dictionary:
	var inner := room.grow(-HudProductionVocab.EDGE_MARGIN)
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return {KEY_MENU: Rect2()}
	var wanted := HudProductionVocab.PLACE_ROW_WIDTH + chrome_width()
	var width := minf(maxf(wanted, HudProductionVocab.MENU_MIN_WIDTH), inner.size.x)
	return {KEY_MENU: Rect2(inner.position, Vector2(width, inner.size.y))}
