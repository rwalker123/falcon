extends BattleCard
class_name CampAftermathPanel

## **THE AFTER-THE-BATTLE PANEL** (`.claude/rules/client/hud-modules.md` -> "After the battle"): what a camp's fate came to once
## the victory order was given, in the shared `BattleCard` chrome. A headline from the viewer's side (the people is its
## subject: `<People> raided <Camp>` / `You raided <Camp>`), a line under it where the goods list cannot speak (a conquest, a
## withdrawal, a raid that found nothing), and the goods: one pinned totals line per group (`Carried off · 550 goods, 48
## kinds`), then ONE capped, internally scrolling area holding each group's GRID of cells (icon, name, count; the sentence
## on hover). **The card's height is bounded by `GOODS_MAX_LINES`, never by the haul.**
## Pure view: `render(model)` takes `HudAftermathVocab.model`'s answer and builds from it.

func _ready() -> void:
	configure(HudAftermathVocab.PANEL_NAME, "", HudAftermathVocab.PANEL_WIDTH, HudAftermathVocab.PANEL_PLACEMENT_X)

## `model`: `HudAftermathVocab.model`.
func render(model: Dictionary) -> void:
	set_title(String(model.get("title", "")))
	var body := fresh_body()
	var head := Label.new()
	head.name = HudAftermathVocab.HEADLINE_NODE
	head.text = String(model.get("head", ""))
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_theme_font_size_override("font_size", HudAftermathVocab.HEADLINE_FONT_SIZE)
	head.add_theme_color_override("font_color", model.get("color", HudStyle.INK))
	body.add_child(head)
	var line_text := String(model.get("line", ""))
	if line_text != "":
		var line := Label.new()
		line.name = HudAftermathVocab.LINE_NODE
		line.text = line_text
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.add_theme_font_size_override("font_size", HudAftermathVocab.LINE_FONT_SIZE)
		line.add_theme_color_override("font_color", HudStyle.INK_DIM)
		body.add_child(line)
	var groups: Array = model.get("groups", [])
	var index := 0
	for group_variant in groups:
		var totals := Label.new()
		totals.name = HudAftermathVocab.TOTALS_NODE_FORMAT % index
		totals.text = String((group_variant as Dictionary)["totals"])
		totals.add_theme_font_size_override("font_size", HudAftermathVocab.HEADING_FONT_SIZE)
		totals.add_theme_color_override("font_color", HudStyle.INK_DIM)
		body.add_child(totals)
		index += 1
	if not groups.is_empty():
		body.add_child(_goods(groups))
	present()

## The goods area: every group's grid in one scroll, its height the lesser of the content and the cap.
func _goods(groups: Array) -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = HudAftermathVocab.SCROLL_NODE
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", HudAftermathVocab.GROUP_SEPARATION)
	scroll.add_child(column)
	var lines := 0
	var index := 0
	for group_variant in groups:
		var group: Dictionary = group_variant
		if groups.size() > 1:
			var heading := Label.new()
			heading.text = String(group["heading"]).to_upper()
			heading.add_theme_font_size_override("font_size", HudAftermathVocab.HEADING_FONT_SIZE)
			heading.add_theme_color_override("font_color", HudStyle.INK_DIM)
			column.add_child(heading)
			lines += 1
		column.add_child(_grid(group, index))
		lines += ceili(float((group["rows"] as Array).size()) / float(HudAftermathVocab.GRID_COLUMNS))
		index += 1
	var line_height := HudAftermathVocab.ROW_ICON_SIZE + HudAftermathVocab.GRID_V_SEPARATION
	scroll.custom_minimum_size = Vector2(0.0, minf(float(lines), float(HudAftermathVocab.GOODS_MAX_LINES)) * line_height)
	return scroll

func _grid(group: Dictionary, index: int) -> Control:
	var grid := GridContainer.new()
	grid.name = HudAftermathVocab.GRID_NODE_FORMAT % index
	grid.columns = HudAftermathVocab.GRID_COLUMNS
	grid.add_theme_constant_override("h_separation", HudAftermathVocab.GRID_H_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudAftermathVocab.GRID_V_SEPARATION)
	for row_variant in group["rows"]:
		grid.add_child(_cell(row_variant))
	return grid

func _cell(row: Dictionary) -> Control:
	var cell := HBoxContainer.new()
	cell.name = HudAftermathVocab.ROW_NODE_FORMAT % String(row["id"])
	cell.add_theme_constant_override("separation", HudAftermathVocab.ROW_SEPARATION)
	cell.custom_minimum_size = Vector2(HudAftermathVocab.CELL_WIDTH, 0.0)
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	cell.tooltip_text = String(row["tip"])
	var icon := HudWidgets.build_marker_icon(HudSprites.for_mark(String(row["mark"])), "", HudAftermathVocab.ROW_ICON_SIZE,
		HudAftermathVocab.ROW_FONT_SIZE)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(icon)
	var name_label := Label.new()
	name_label.text = String(row["name"])
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_font_size_override("font_size", HudAftermathVocab.ROW_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	cell.add_child(name_label)
	var count := Label.new()
	count.name = HudAftermathVocab.COUNT_NODE
	count.text = str(int(row["count"]))
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.custom_minimum_size = Vector2(HudAftermathVocab.COUNT_MIN_WIDTH, 0.0)
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count.add_theme_font_size_override("font_size", HudAftermathVocab.ROW_FONT_SIZE)
	count.add_theme_color_override("font_color", HudStyle.INK)
	cell.add_child(count)
	return cell
