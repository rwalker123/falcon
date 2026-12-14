class_name TroopStatusBar
extends RefCounted

## **A UNIT'S TROOP STATUS IN THE ORDER OF BATTLE** (`docs/plan_battles.md`, "Camp under attack"): a bar of the unit's
## full strength -- standing (blue) and fallen in its last battle (red) -- a white tick where it breaks, a ✕ once it
## has broken, and one line in words. Wounded warriors (still on the row, out of the fight) are an amber segment after
## the standing ones. The counts ride the bar's tooltip. Pure view: every number comes off the unit's wire row (`HudCampStoryVocab.troop_*`).

## `null` for a unit with no full strength (the army root, a unit never mustered): nothing to say yet.
static func build(unit: Dictionary, current_turn: int) -> Control:
	var shares := HudCampStoryVocab.troop_shares(unit)
	if shares.is_empty():
		return null
	var column := VBoxContainer.new()
	column.name = "TroopStatus"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	var bar := Bar.new()
	bar.name = "TroopBar"
	bar.stand = float(shares[0])
	bar.fallen = float(shares[1])
	bar.wounded = float(shares[2])
	bar.tick = HudCampStoryVocab.troop_tick(unit) if HudCampStoryVocab.troop_has_tick(unit) else -1.0
	bar.custom_minimum_size = Vector2(HudCampStoryVocab.TROOP_BAR_MIN_WIDTH, HudCampStoryVocab.TROOP_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.tooltip_text = HudCampStoryVocab.troop_tip(unit)
	row.add_child(bar)
	var broken := bool(unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false))
	var mark := Label.new()
	mark.name = "BrokenMark"
	mark.text = HudCampStoryVocab.TROOP_BROKEN_MARK if broken else ""
	mark.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_FIGURE_SIZE.x, 0.0)
	mark.add_theme_font_size_override("font_size", HudCampStoryVocab.BODY_FONT_SIZE)
	mark.add_theme_color_override("font_color", HudStyle.DANGER)
	HudWidgets.set_label_tooltip(mark, HudCampStoryVocab.TROOP_BROKEN_TIP if broken else "")
	row.add_child(mark)
	column.add_child(row)
	var words := HudCampStoryVocab.troop_status(unit, current_turn)
	if words != "":
		var status := Label.new()
		status.name = "TroopStatusLine"
		status.text = words
		status.clip_text = true
		status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		status.add_theme_font_size_override("font_size", HudCampStoryVocab.SMALL_FONT_SIZE)
		status.add_theme_color_override("font_color", HudStyle.DANGER if broken else HudStyle.INK_DIM)
		status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# The box is narrow and the ellipsis cuts the line, so the whole of it rides the tooltip.
		status.tooltip_text = words
		column.add_child(status)
	return column

## The bar itself: standing from the left, wounded (amber), then fallen, a tick at the break share.
class Bar extends Control:
	var stand := 0.0
	var fallen := 0.0
	var wounded := 0.0
	var tick := -1.0

	func _draw() -> void:
		var width := size.x
		var height := size.y
		draw_rect(Rect2(0.0, 0.0, width, height), HudStyle.LINE_SOFT)
		var stand_w := clampf(stand, 0.0, 1.0) * width
		draw_rect(Rect2(0.0, 0.0, stand_w, height), HudStyle.VOICE_INK)
		var wounded_w := clampf(wounded, 0.0, 1.0) * width
		draw_rect(Rect2(stand_w, 0.0, wounded_w, height), HudStyle.WARN)
		var fallen_w := clampf(fallen, 0.0, 1.0) * width
		draw_rect(Rect2(stand_w + wounded_w, 0.0, fallen_w, height), HudStyle.DANGER.darkened(HudCampStoryVocab.REPLAY_FALLEN_DARKEN * 0.5))
		if tick >= 0.0:
			draw_rect(Rect2(tick * width - HudCampStoryVocab.TROOP_TICK_WIDTH * 0.5,
				-HudCampStoryVocab.TROOP_TICK_OVERSHOOT, HudCampStoryVocab.TROOP_TICK_WIDTH,
				height + HudCampStoryVocab.TROOP_TICK_OVERSHOOT * 2.0), HudStyle.INK)
