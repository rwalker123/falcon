extends HBoxContainer
class_name UnitBattleReadout

## **A UNIT IN A BATTLE, IN ONE SMALL ROW** (`docs/plan_battles.md`): its group's morale as a thin bar, its
## tiredness as a word and, once the group has broken, "Routed". Drawn on every order-of-battle box and on
## the selected unit's header while the unit's `battle` is non-zero; a unit out of battle gets nothing.
## It reads the unit dict's `morale` / `fatigue` / `routed` as the sim sent them and derives nothing.

const NAME := "BattleReadout"

## The row for `unit`, or null when the unit is not in a battle.
static func build(unit: Dictionary, show_routed: bool = true) -> Control:
	if not HudArmyVocab.in_battle(unit):
		return null
	var row := UnitBattleReadout.new()
	row.name = NAME
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", HudArmyVocab.READOUT_SEPARATION)
	var morale := clampf(float(unit.get(HudArmyVocab.UNIT_MORALE_KEY, 1.0)), 0.0, 1.0)
	var routed := bool(unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false))
	var bar := MoraleBar.new()
	bar.name = "MoraleBar"
	bar.share = morale
	bar.ink = HudStyle.WARN if morale < HudArmyVocab.READOUT_MORALE_WARN_SHARE else HudStyle.HEALTHY
	bar.custom_minimum_size = Vector2(HudArmyVocab.READOUT_BAR_WIDTH, HudArmyVocab.READOUT_BAR_HEIGHT)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.tooltip_text = HudArmyVocab.READOUT_MORALE_TOOLTIP_FORMAT % roundi(
		morale * HudArmyVocab.READOUT_PERCENT_SCALE)
	row.add_child(bar)
	var fatigue := clampf(float(unit.get(HudArmyVocab.UNIT_FATIGUE_KEY, 0.0)), 0.0, 1.0)
	var tired := Label.new()
	tired.name = "FatigueText"
	tired.text = HudArmyVocab.READOUT_FATIGUE_FORMAT % roundi(fatigue * HudArmyVocab.READOUT_PERCENT_SCALE)
	tired.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	tired.add_theme_color_override("font_color", HudStyle.INK_DIM)
	HudWidgets.set_label_tooltip(tired, HudArmyVocab.READOUT_FATIGUE_TOOLTIP)
	row.add_child(tired)
	if routed and show_routed:
		var mark := Label.new()
		mark.name = "RoutedMark"
		mark.text = HudArmyVocab.READOUT_ROUTED_TEXT
		mark.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
		mark.add_theme_color_override("font_color", HudStyle.DANGER)
		HudWidgets.set_label_tooltip(mark, HudArmyVocab.READOUT_ROUTED_TOOLTIP)
		row.add_child(mark)
	return row

## The thin morale bar: full on the left while the group holds, empty when it breaks.
class MoraleBar extends Control:
	var share := 1.0
	var ink := Color.WHITE

	func _draw() -> void:
		draw_rect(Rect2(0.0, 0.0, size.x, size.y), HudStyle.LINE_SOFT)
		draw_rect(Rect2(0.0, 0.0, clampf(share, 0.0, 1.0) * size.x, size.y), ink)
