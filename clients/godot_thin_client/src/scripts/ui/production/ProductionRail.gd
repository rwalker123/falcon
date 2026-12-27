class_name ProductionRail
extends VBoxContainer

## **THE GOODS RAIL** — the tiles of Goods on hand, one group at a time. A row of tabs (`tabs()`, one per group the
## scope has, in the ledger's own order) picks the group; the tiles are four across at a fixed size. A tile is the
## good's art, what the scope holds (a held-at-zero good keeps its tile) and `+n` a turn when something in scope makes
## it; its name, the count and the rate are on its hover. A good with no art prints its name where the art would be.
## The picked tile is lit.
##
## The tab row is the rail's own node but is not its child: the menu mounts it above the scrolling tiles, so the tabs
## stay put while the tiles scroll. The rail's minimum height is that of its TALLEST group, so a tab switch never
## resizes the menu.
##
## While a good's stock is falling a ring round its art fills with the turns left (full at `ring_turns` and over) in
## the tone's colour, and inside `ring_turns` a badge in the corner counts them.
##
## A rebuild-on-render widget: it holds no model, only what `render` was last handed.

## A tile was pressed — the controller opens that good.
signal good_picked(key: String)

## The group the player chose, by group id, for the session (`reset_memory` for a harness). `""` is none yet.
static var active_group: String = ""

static func reset_memory() -> void:
	active_group = ""

var _tabs: HBoxContainer = ProductionWidgets.tab_row()
var _groups: Array = []
var _picked: String = ""
## The sim's `stock_warning` levers, which the rings and badges are read against.
var _warning: Dictionary = {}
## The picked good the tab was last made to follow: a tab follows a CHANGE of pick, never a re-render of the same one.
var _followed: String = ""

func _init() -> void:
	name = "ProductionRail"
	add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_tabs.name = "ProductionGoodsTabs"

func tabs() -> HBoxContainer:
	return _tabs

## The group whose tiles show: the player's choice, else the first group. A choice the scope has no group for shows
## the first one and is kept.
func shown_group() -> String:
	for group in _groups:
		if String((group as Dictionary)[HudProductionVocab.GROUP]) == active_group:
			return active_group
	if _groups.is_empty():
		return ""
	return String((_groups[0] as Dictionary)[HudProductionVocab.GROUP])

## `groups` is `ProductionModel.soonest_first`; `picked` the open good's key (`""` for none). The section heading above
## names it ("Goods on hand"), so the rail prints no title of its own.
func render(groups: Array, picked: String, warning: Dictionary) -> void:
	_warning = warning
	_groups = groups
	_picked = picked
	if picked != _followed:
		_followed = picked
		var home := _group_of(picked)
		if home != "" and home != shown_group():
			active_group = home
	_rebuild()

## Turn to `key`'s tab and hand back its tile (`null` when the scope has no such good).
func reveal(key: String) -> Control:
	var home := _group_of(key)
	if home != "" and home != shown_group():
		active_group = home
		_rebuild()
	for grid in get_children():
		for tile in grid.get_children():
			if String(tile.get_meta(HudProductionVocab.GOODS_TILE_META, "")) == key:
				return tile as Control
	return null

func _group_of(key: String) -> String:
	for group in _groups:
		for good in (group as Dictionary)[HudProductionVocab.GOODS]:
			if String((good as Dictionary)[HudProductionVocab.GOOD_KEY]) == key:
				return String((group as Dictionary)[HudProductionVocab.GROUP])
	return ""

func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	for tab in _tabs.get_children():
		_tabs.remove_child(tab)
		tab.queue_free()
	var shown := shown_group()
	var tallest := 0
	for group_variant in _groups:
		var group: Dictionary = group_variant
		var id := String(group[HudProductionVocab.GROUP])
		var head := String(group[HudProductionVocab.HEAD])
		_tabs.add_child(ProductionWidgets.tab(id, head, String(HudProductionVocab.GROUP_TAB_MARKS.get(head, "")), id == shown,
			_choose.bind(id)))
		tallest = maxi(tallest, (group[HudProductionVocab.GOODS] as Array).size())
		if id != shown:
			continue
		var grid := GridContainer.new()
		grid.columns = HudProductionVocab.GOODS_TILE_COLUMNS
		grid.add_theme_constant_override("h_separation", HudProductionVocab.TILE_SEPARATION)
		grid.add_theme_constant_override("v_separation", HudProductionVocab.TILE_SEPARATION)
		grid.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(grid)
		for good_variant in group[HudProductionVocab.GOODS]:
			grid.add_child(_tile(good_variant, _picked))
	custom_minimum_size.y = _height_of(tallest)

## A grid of `count` tiles' height.
static func _height_of(count: int) -> float:
	var rows := ceili(float(count) / float(HudProductionVocab.GOODS_TILE_COLUMNS))
	if rows <= 0:
		return 0.0
	return rows * HudProductionVocab.GOODS_TILE_HEIGHT + (rows - 1) * HudProductionVocab.TILE_SEPARATION

func _choose(id: String) -> void:
	if id == shown_group():
		return
	active_group = id
	_rebuild()

func _tile(good: Dictionary, picked: String) -> Control:
	var key := String(good[HudProductionVocab.GOOD_KEY])
	var name_text := String(good[HudProductionVocab.GOOD_NAME])
	var per_turn := float(good.get(HudProductionVocab.GOOD_PER_TURN, 0.0))
	var rate_text := HudProductionVocab.PER_TURN_FORMAT % ProductionWidgets.amount_text(per_turn) if per_turn > 0.0 else ""
	var art := ProductionWidgets.icon_for(String(good[HudProductionVocab.GOOD_ID]))
	var tip := "%s\n%s" % [name_text, HudProductionVocab.GOODS_TIP_HELD_FORMAT % held_text(good)]
	if rate_text != "":
		tip += "\n" + HudProductionVocab.GOODS_TIP_RATE_FORMAT % rate_text
	var turns := float(good[HudProductionVocab.GOOD_TURNS])
	var tone := HudProductionVocab.TONE_QUIET
	var fraction := HudStoresVocab.NO_RUNOUT
	var badge := ""
	if turns >= 0.0:
		tip += "\n" + ProductionModel.turns_text(turns, float(good[HudProductionVocab.GOOD_STOCK]))
		tone = ProductionModel.tone_of(turns, _warning)
		var ring_turns := float(_warning[HudProductionVocab.WARNING_RING_KEY])
		fraction = minf(1.0, turns / ring_turns)
		if ProductionModel.whole_turns(turns) <= ring_turns:
			badge = str(ProductionModel.whole_turns(turns))
	var art_box := ProductionRing.new(art, name_text, fraction, HudProductionVocab.tone_color(tone), key == picked)
	var tile := ProductionWidgets.tile(
		"",
		held_text(good), rate_text, key == picked, tip,
		func() -> void: good_picked.emit(key),
		HudStyle.INK, null, "", HudStyle.INK_FAINT,
		HudProductionVocab.GOODS_TILE_ICON_SIZE, HudProductionVocab.GOODS_TILE_NAME_FONT_SIZE,
		art_box, HudProductionVocab.GOODS_TILE_PADDING_V, true)
	tile.custom_minimum_size = Vector2(HudProductionVocab.GOODS_TILE_WIDTH, HudProductionVocab.GOODS_TILE_HEIGHT)
	tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tile.set_meta(HudProductionVocab.GOODS_TILE_META, key)
	if badge != "":
		tile.add_child(ProductionWidgets.corner_badge(badge, tone))
	return tile

## An item reads as a whole count, a material as a trimmed amount; zero reads as zero.
static func held_text(good: Dictionary) -> String:
	var held := float(good.get(HudProductionVocab.GOOD_HELD, 0.0))
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM:
		return str(int(roundf(held)))
	return ProductionWidgets.amount_text(held) if held > 0.0 else HudProductionVocab.HELD_ZERO
