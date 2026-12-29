class_name ProductionLayout
extends RefCounted

## **WHERE THE ONE MENU SITS IN ITS ROOM** — pure rectangle arithmetic, all-`static`, so a harness can ask it the same
## question the HUD does and a window size is the only input.
##
## The room is the stage's region (`StageController.region()`): the floating room pulled off every dock, bar and
## overlay, intersected with the gap between the two lateral columns, under the stage's strip. That is what keeps the
## menu clear of the band dock, the event bar, the selection card, the minimap and the turn orb without naming any.
##
## The menu is centred in the room, under the stage's strip, its top at the room's top. **Folding the goods never moves
## it**: its left edge is always the one it has with goods open. Under its bar it is TWO COLUMNS: Goods on hand (a fixed
## width, or a slim strip when folded) and the bench. Its width is the goods column plus what the bench rows need at
## full (`PLACE_ROW_WIDTH`), shrunk with the room toward the goods column plus `MENU_MIN_WIDTH`; **it does not depend on
## the view the bench shows** — a view that asks for more width lives inside it. The bench is the column that gives way;
## the goods column never does. The room either side is open map.
##
## A room narrower than the menu's floor with goods open holds ONE column at a time (`one_column`), and the menu
## takes the whole of it.

const KEY_MENU := "menu"

## The card chrome and scroll gutter the menu spends outside the bench's content.
static func chrome_width() -> float:
	return HudStyle.card_stylebox().get_minimum_size().x + HudProductionVocab.SCROLL_GUTTER

## The goods column's width: as many tiles across as `GOODS_TILE_COLUMNS`, their gaps, and the scroll gutter.
static func goods_open_width() -> float:
	var columns := float(HudProductionVocab.GOODS_TILE_COLUMNS)
	return columns * HudProductionVocab.GOODS_TILE_WIDTH + (columns - 1.0) * HudProductionVocab.TILE_SEPARATION \
		+ HudProductionVocab.SCROLL_GUTTER

static func goods_width(goods_open: bool) -> float:
	return goods_open_width() if goods_open else HudProductionVocab.GOODS_FOLDED_WIDTH

## What the goods column, the hairline and the clear space on both sides of it take of the menu's width.
static func goods_span(goods_open: bool) -> float:
	return goods_width(goods_open) + HudProductionVocab.GOODS_RULE_WIDTH + 2.0 * HudProductionVocab.GOODS_RULE_GAP

## THE ONE ANSWER to "how wide is the bench's content in a menu `menu_width` wide": nobody re-derives it.
static func bench_content_width(menu_width: float, goods_open: bool) -> float:
	return menu_width - chrome_width() - goods_span(goods_open)

## The narrowest the menu goes with goods open or folded: the goods column beside a bench of `MENU_MIN_WIDTH`.
static func menu_min_width(goods_open: bool) -> float:
	return HudProductionVocab.MENU_MIN_WIDTH + goods_span(goods_open)

## The menu's width at full: the goods column beside bench rows at their full width.
static func menu_wanted_width(goods_open: bool) -> float:
	return HudProductionVocab.PLACE_ROW_WIDTH + chrome_width() + goods_span(goods_open)

## Whether `room` is too narrow for the goods column and the bench side by side.
static func one_column(room: Rect2) -> bool:
	return room.size.x - 2.0 * HudProductionVocab.EDGE_MARGIN < menu_min_width(true)

## `{menu}` in the room's own coordinate space; `Rect2()` for a room too small to hold anything.
static func compute(room: Rect2, goods_open: bool) -> Dictionary:
	var inner := room.grow(-HudProductionVocab.EDGE_MARGIN)
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return {KEY_MENU: Rect2()}
	if one_column(room):
		return {KEY_MENU: inner}
	var left := floorf((inner.size.x - _width_in(inner, true)) * 0.5)
	return {KEY_MENU: Rect2(inner.position + Vector2(left, 0.0), Vector2(_width_in(inner, goods_open), inner.size.y))}

static func _width_in(inner: Rect2, goods_open: bool) -> float:
	return minf(maxf(menu_wanted_width(goods_open), menu_min_width(goods_open)), inner.size.x)
