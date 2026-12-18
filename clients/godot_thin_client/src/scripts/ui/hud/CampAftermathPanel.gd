extends BattleCard
class_name CampAftermathPanel

## **THE AFTER-THE-BATTLE PANEL** (`.claude/rules/client/hud-modules.md` -> "After the battle"): what a camp's fate came to once
## the victory order was given, in the shared `BattleCard` chrome. A headline from the viewer's side (`<Camp> was raided` /
## `You raided <Camp>` ...) over one row per good -- icon, name, count, no prose, the sentence on hover -- under a `Taken` /
## `Carried off` heading, and on a raze a `Burned` group. A withdrawal is the headline and `Nothing was taken.`.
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
	if bool(model.get("nothing", false)):
		var none := Label.new()
		none.name = HudAftermathVocab.NOTHING_NODE
		none.text = HudAftermathVocab.NOTHING_TAKEN
		none.add_theme_font_size_override("font_size", HudAftermathVocab.NOTHING_FONT_SIZE)
		none.add_theme_color_override("font_color", HudStyle.INK_DIM)
		body.add_child(none)
	var index := 0
	for group_variant in model.get("groups", []):
		body.add_child(_group(group_variant, index))
		index += 1
	present()

func _group(group: Dictionary, index: int) -> Control:
	var column := VBoxContainer.new()
	column.name = HudAftermathVocab.GROUP_NODE_FORMAT % index
	column.add_theme_constant_override("separation", HudAftermathVocab.GROUP_SEPARATION)
	var heading := Label.new()
	heading.text = String(group["heading"]).to_upper()
	heading.add_theme_font_size_override("font_size", HudAftermathVocab.HEADING_FONT_SIZE)
	heading.add_theme_color_override("font_color", HudStyle.INK_DIM)
	column.add_child(heading)
	for row_variant in group["rows"]:
		column.add_child(_row(row_variant))
	return column

func _row(row: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.name = HudAftermathVocab.ROW_NODE_FORMAT % String(row["id"])
	line.add_theme_constant_override("separation", HudAftermathVocab.ROW_SEPARATION)
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	line.tooltip_text = String(row["tip"])
	var mark := String(row["mark"])
	var icon := HudWidgets.build_marker_icon(HudSprites.for_mark(mark), "", HudAftermathVocab.ROW_ICON_SIZE,
		HudAftermathVocab.ROW_FONT_SIZE)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(icon)
	var name_label := Label.new()
	name_label.text = String(row["name"])
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_font_size_override("font_size", HudAftermathVocab.ROW_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	line.add_child(name_label)
	var count := Label.new()
	count.name = HudAftermathVocab.COUNT_NODE
	count.text = str(int(row["count"]))
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count.add_theme_font_size_override("font_size", HudAftermathVocab.ROW_FONT_SIZE)
	count.add_theme_color_override("font_color", HudStyle.INK)
	line.add_child(count)
	return line
