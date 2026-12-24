class_name ProductionRail
extends VBoxContainer

## **THE GOODS RAIL** — every good the scope has a tile for, grouped under the ledger's own heads in the
## ledger's own order, as many across as the width holds (three at nominal). A tile states the good's name, what the scope holds (a held-at-zero
## good keeps its tile) and `+n` a turn when something in scope makes it; the picked tile is lit.
## A rebuild-on-render widget: it holds no model, only what `render` was last handed.

## A tile was pressed — the controller opens that good.
signal good_picked(key: String)

func _init() -> void:
	name = "ProductionRail"
	add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## The panel's width, handed in by the controller: the tile grid is as many columns as it holds.
var panel_width: float = HudProductionVocab.RAIL_WIDTH

## How many tile columns a rail `width` wide holds — never fewer than `TILE_COLUMNS_MIN`.
static func columns_for(width: float) -> int:
	var chrome := HudStyle.card_stylebox().get_minimum_size().x + HudProductionVocab.SCROLL_GUTTER
	var step := HudProductionVocab.TILE_MIN_WIDTH + HudProductionVocab.TILE_SEPARATION
	var fit := int(floorf((width - chrome + HudProductionVocab.TILE_SEPARATION) / step))
	return maxi(fit, HudProductionVocab.TILE_COLUMNS_MIN)

## `groups` is `ProductionModel.rail_groups`; `picked` the open good's key (`""` for none).
func render(groups: Array, picked: String, title: String = "") -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	add_child(ProductionWidgets.label(title, HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK))
	add_child(ProductionWidgets.note(HudProductionVocab.RAIL_SUBTITLE))
	var first := false
	for group_variant in groups:
		var group: Dictionary = group_variant
		var head := ProductionWidgets.cap(String(group[HudProductionVocab.HEAD]))
		var pad := MarginContainer.new()
		pad.add_theme_constant_override("margin_top", 0 if first else HudProductionVocab.GROUP_HEAD_TOP_MARGIN)
		pad.add_child(head)
		pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(pad)
		first = false
		var grid := GridContainer.new()
		grid.columns = columns_for(panel_width)
		grid.add_theme_constant_override("h_separation", HudProductionVocab.TILE_SEPARATION)
		grid.add_theme_constant_override("v_separation", HudProductionVocab.TILE_SEPARATION)
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(grid)
		for good_variant in group[HudProductionVocab.GOODS]:
			grid.add_child(_tile(good_variant, picked))

func _tile(good: Dictionary, picked: String) -> Control:
	var key := String(good[HudProductionVocab.GOOD_KEY])
	var per_turn := float(good.get(HudProductionVocab.GOOD_PER_TURN, 0.0))
	return ProductionWidgets.tile(
		String(good[HudProductionVocab.GOOD_NAME]),
		held_text(good),
		HudProductionVocab.PER_TURN_FORMAT % ProductionWidgets.amount_text(per_turn) if per_turn > 0.0 else "",
		key == picked,
		String(good[HudProductionVocab.GOOD_NAME]),
		func() -> void: good_picked.emit(key),
		HudStyle.INK, ProductionWidgets.icon_for(String(good[HudProductionVocab.GOOD_ID])))

## An item reads as a whole count, a material as a trimmed amount; zero reads as zero.
static func held_text(good: Dictionary) -> String:
	var held := float(good.get(HudProductionVocab.GOOD_HELD, 0.0))
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM:
		return str(int(roundf(held)))
	return ProductionWidgets.amount_text(held) if held > 0.0 else HudProductionVocab.HELD_ZERO
