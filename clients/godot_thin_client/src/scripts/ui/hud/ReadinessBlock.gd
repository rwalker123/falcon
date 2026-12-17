class_name ReadinessBlock
extends RefCounted

## **THE READINESS BLOCK** (`docs/plan_battles.md`, "Readiness"): a 10-step gauge and its word (Fresh green, Worn amber,
## Battered red), the reason chips under them ("N wounded", "Tired") and, apart, warning chips ("Hungry", "Near breaking")
## that never move the gauge. One all-`static` builder for the enemy-army card, the force card and the order of battle's unit
## header, so the three cannot disagree about how a Readiness reads. It holds no state and reads no wire key: the caller
## hands it a model.
##
## `model`: `known` (false draws the unknown form), `readiness` (0..1), `tier` (`HudArmyVocab.READINESS_*`, -1 = from the
## number), `chips` (`HudArmyVocab.readiness_chips`), `warnings` (`[{text, tip}]`), `seen_turn` (`-1`, or the turn a stale
## reading was taken), `hint` (the unknown form's sentence), `show_title` (default true), `trailing` (an optional Control placed at the RIGHT end of the gauge + word line,
## chips wrapping under it).

const NODE_NAME := "Readiness"
const CHIP_NAME := "Chip"
const WARNING_NAME := "Warning"
const TITLE_FONT := 10
const WORD_FONT := 14
const CHIP_FONT := 11
const HINT_FONT := 11
const GAP := 6
const CHIP_GAP := 4
const CHIP_RADIUS := 8
const CHIP_PAD_H := 7
const CHIP_PAD_V := 1
const CHIP_FILL_DARKEN := 0.62
const GAUGE_SIZE := Vector2(80.0, 12.0)
const PIP_GAP := 2.0
const PIP_OFF_DARKEN := 0.62

static func tier_color(tier: int) -> Color:
	match tier:
		HudArmyVocab.READINESS_FRESH:
			return HudStyle.HEALTHY
		HudArmyVocab.READINESS_WORN:
			return HudStyle.WARN
		HudArmyVocab.READINESS_BATTERED:
			return HudStyle.DANGER
	return HudStyle.INK_FAINT

static func build(model: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.name = NODE_NAME
	column.add_theme_constant_override("separation", CHIP_GAP)
	var known := bool(model.get("known", false))
	var readiness := clampf(float(model.get("readiness", 0.0)), 0.0, 1.0)
	var tier := int(model.get("tier", -1))
	if tier < 0:
		tier = HudArmyVocab.readiness_tier(readiness)
	var seen := int(model.get("seen_turn", -1))
	if bool(model.get("show_title", true)):
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", CHIP_GAP)
		head.add_child(_label(HudArmyVocab.READINESS_TITLE, TITLE_FONT, HudStyle.INK_DIM, "Title"))
		if seen >= 0:
			head.add_child(_label(HudArmyVocab.ENEMY_TILE_TURN_FORMAT % seen, TITLE_FONT, HudStyle.INK_FAINT, "SeenTurn"))
		column.add_child(head)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GAP)
	var gauge := Gauge.new()
	gauge.name = "Gauge"
	gauge.lit = HudArmyVocab.readiness_lit(readiness) if known else 0
	gauge.ink = tier_color(tier) if known else HudStyle.INK_FAINT
	gauge.custom_minimum_size = GAUGE_SIZE
	gauge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gauge.tooltip_text = HudArmyVocab.READINESS_GAUGE_TOOLTIP
	gauge.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(gauge)
	var word := String(HudArmyVocab.READINESS_WORDS[clampi(tier, 0, HudArmyVocab.READINESS_WORDS.size() - 1)]) if known \
		else HudArmyVocab.READINESS_UNKNOWN_WORD
	row.add_child(_label(word, WORD_FONT, tier_color(tier) if known else HudStyle.INK_FAINT, "Word"))
	var trailing: Variant = model.get("trailing", null)
	if trailing is Control:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)
		row.add_child(trailing as Control)
	column.add_child(row)
	if not known:
		var hint := _label(String(model.get("hint", HudArmyVocab.readiness_unknown_hint())), HINT_FONT, HudStyle.INK_FAINT,
			"Hint")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size.x = GAUGE_SIZE.x
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_child(hint)
		return column
	var chips: Array = model.get("chips", [])
	var warnings: Array = model.get("warnings", [])
	if not chips.is_empty() or not warnings.is_empty():
		var flow := HFlowContainer.new()
		flow.name = "Chips"
		flow.add_theme_constant_override("h_separation", CHIP_GAP)
		flow.add_theme_constant_override("v_separation", CHIP_GAP)
		# Each chip has its own name (`Chip_0`, `Warning_0`): siblings sharing one would be renamed by the engine.
		for i in range(chips.size()):
			var chip: Dictionary = chips[i]
			flow.add_child(_chip(String(chip.get("text", "")), String(chip.get("tip", "")), HudStyle.INK_DIM,
				"%s_%d" % [CHIP_NAME, i]))
		for i in range(warnings.size()):
			var warning: Dictionary = warnings[i]
			flow.add_child(_chip(String(warning.get("text", "")), String(warning.get("tip", "")), HudStyle.WARN,
				"%s_%d" % [WARNING_NAME, i]))
		column.add_child(flow)
	return column

static func _chip(text: String, tip: String, ink: Color, node_name: String) -> Control:
	var panel := PanelContainer.new()
	panel.name = node_name
	var style := StyleBoxFlat.new()
	style.bg_color = ink.darkened(CHIP_FILL_DARKEN)
	style.border_color = ink
	style.set_border_width_all(1)
	style.set_corner_radius_all(CHIP_RADIUS)
	style.content_margin_left = CHIP_PAD_H
	style.content_margin_right = CHIP_PAD_H
	style.content_margin_top = CHIP_PAD_V
	style.content_margin_bottom = CHIP_PAD_V
	panel.add_theme_stylebox_override("panel", style)
	panel.tooltip_text = tip
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(_label(text, CHIP_FONT, ink, "Text"))
	return panel

static func _label(text: String, font_size: int, ink: Color, node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

## The ten-step gauge: `lit` pips in `ink`, the rest dim.
class Gauge extends Control:
	var lit := 0
	var ink := Color.WHITE

	func _draw() -> void:
		var steps := HudArmyVocab.READINESS_STEPS
		var width := (size.x - ReadinessBlock.PIP_GAP * float(steps - 1)) / float(steps)
		var off := HudStyle.INK_FAINT.darkened(ReadinessBlock.PIP_OFF_DARKEN)
		for i in range(steps):
			draw_rect(Rect2(float(i) * (width + ReadinessBlock.PIP_GAP), 0.0, width, size.y), ink if i < lit else off)
