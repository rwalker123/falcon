class_name ArmyBox
extends RefCounted

## **ONE UNIT'S BOX ON THE ORG CHART** (`docs/plan_battles.md`, "The panel"): all-`static`, a fixed size from the vocab.
## Line 1 is the unit's symbol with its level mark, its name (ellipsis) and a small leader disc (the portrait, or a
## dashed ring with no leader); line 2 is `N soldiers`, a READY dot when anything in it is marching and an amber ⚠ when
## anything in it has a problem, then (right-aligned) where it stands: `at <band>`, amber `→ <band>` while it walks,
## `<n> bands` for a container spread over several (`ArmyStation.where_of`). A unit IN A BATTLE keeps today's troop bar and morale / tired readout as extra lines.
## The box takes no input: the chart hit-tests clicks itself so a drag that starts on a box still pans.

## `unit` an `army` row; `selected` draws the 2px SIGNAL border; `marching` / `problem` say what is under it; `where` is
## `ArmyStation.where_of`'s answer (`{text, walking}`).
static func build(unit: Dictionary, size: Vector2, selected: bool, marching: bool, problem: bool,
		current_turn: int, where: Dictionary = {}, help_badge: Dictionary = {}) -> PanelContainer:
	var id := ArmyTree.id_of(unit)
	var box := PanelContainer.new()
	box.name = HudArmyVocab.CHART_BOX_NODE_FORMAT % id
	box.custom_minimum_size = size
	box.size = size
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.border_color = HudStyle.SIGNAL if selected else HudStyle.LINE
	style.set_border_width_all(HudArmyVocab.BOX_BORDER_PICKED if selected else HudArmyVocab.BOX_BORDER_NORMAL)
	style.set_corner_radius_all(HudArmyVocab.BOX_CORNER_RADIUS)
	style.content_margin_left = HudArmyVocab.BOX_PADDING_H
	style.content_margin_right = HudArmyVocab.BOX_PADDING_H
	style.content_margin_top = HudArmyVocab.BOX_PADDING_V
	style.content_margin_bottom = HudArmyVocab.BOX_PADDING_V
	box.add_theme_stylebox_override("panel", style)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", HudArmyVocab.BOX_ROW_GAP)
	box.add_child(column)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	head.add_child(ArmySymbol.make(unit))
	var name_label := Label.new()
	name_label.name = "UnitName"
	name_label.text = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_font_size_override("font_size", HudArmyVocab.BOX_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	head.add_child(name_label)
	var disc := InitialsDisc.make(String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")), HudArmyVocab.BOX_DISC_SIZE, true)
	disc.name = "Portrait"
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(disc)
	column.add_child(head)

	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var soldiers := Label.new()
	soldiers.name = "Warriors"
	soldiers.text = ArmyTree.soldiers_text(unit)
	soldiers.mouse_filter = Control.MOUSE_FILTER_IGNORE
	soldiers.add_theme_font_size_override("font_size", HudArmyVocab.BOX_SOLDIERS_FONT_SIZE)
	soldiers.add_theme_color_override("font_color", HudStyle.INK_DIM)
	line.add_child(soldiers)
	if marching:
		var dot := Dot.new()
		dot.name = "MarchingDot"
		dot.custom_minimum_size = Vector2(HudArmyVocab.BOX_DOT_SIZE, HudArmyVocab.BOX_DOT_SIZE)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(dot)
	if problem:
		var warn := Label.new()
		warn.name = "ProblemMark"
		warn.text = HudArmyVocab.BOX_WARN_TEXT
		warn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		warn.add_theme_font_size_override("font_size", HudArmyVocab.BOX_SOLDIERS_FONT_SIZE)
		warn.add_theme_color_override("font_color", HudStyle.WARN)
		line.add_child(warn)
	if String(where.get("text", "")) != "":
		var at := Label.new()
		at.name = HudArmyVocab.WHERE_NAME
		at.text = String(where["text"])
		at.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		at.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		at.clip_text = true
		at.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		at.mouse_filter = Control.MOUSE_FILTER_IGNORE
		at.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
		at.add_theme_color_override("font_color", HudStyle.WARN if bool(where.get("walking", false)) else HudStyle.INK_DIM)
		line.add_child(at)
	if bool(help_badge.get("show", false)):
		line.add_child(_help_badge(help_badge))
	column.add_child(line)

	var troops := TroopStatusBar.build(unit, current_turn) if HudArmyVocab.shows_troops(unit) else null
	if troops != null:
		column.add_child(troops)
	# The cross and the `Broken` line already say it broke, so the readout drops its own `Routed` word here.
	var readout := UnitBattleReadout.build(unit, troops == null)
	if readout != null:
		column.add_child(readout)
	return box

## HELP MODE ONLY: the small number (or ✓) saying when this unit would stand at the camp, green before the army, amber after.
## A box built without `help_badge` carries none of these nodes.
static func _help_badge(badge: Dictionary) -> Control:
	var tint := HudStyle.HEALTHY if bool(badge.get("before", false)) else HudStyle.WARN
	var chip := PanelContainer.new()
	chip.name = HudArmyVocab.HELP_BADGE_NAME
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(HudArmyVocab.HELP_BADGE_RADIUS)
	style.content_margin_left = HudArmyVocab.HELP_BADGE_PADDING_H
	style.content_margin_right = HudArmyVocab.HELP_BADGE_PADDING_H
	style.content_margin_top = HudArmyVocab.HELP_BADGE_PADDING_V
	style.content_margin_bottom = HudArmyVocab.HELP_BADGE_PADDING_V
	chip.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.name = HudArmyVocab.HELP_BADGE_TEXT_NAME
	label.text = String(badge.get("text", ""))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", HudArmyVocab.HELP_BADGE_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.GROUND)
	chip.add_child(label)
	return chip

## The tooltip on a box: `name · size · led by <leader>` or `… · no leader`.
static func tooltip(unit: Dictionary, current_turn: int) -> String:
	var line := _tooltip_head(unit)
	if HudArmyVocab.shows_troops(unit):
		var troops := HudCampStoryVocab.troop_status(unit, current_turn)
		if troops != "":
			line += "\n" + troops
	return line

static func _tooltip_head(unit: Dictionary) -> String:
	var leader := String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")).strip_edges()
	var unit_name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var word := String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	if leader == "":
		return HudArmyVocab.BOX_TIP_NO_LEADER_FORMAT % [unit_name, word]
	return HudArmyVocab.BOX_TIP_LEADER_FORMAT % [unit_name, word, leader]

## The READY dot: a unit with anything marching.
class Dot extends Control:
	func _draw() -> void:
		draw_circle(size * 0.5, minf(size.x, size.y) * 0.5, HudStyle.READY)
