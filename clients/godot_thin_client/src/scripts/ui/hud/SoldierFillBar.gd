class_name SoldierFillBar
extends RefCounted

## **A UNIT'S ROLL AS ONE FILL BAR** (order-of-battle chart box and detail column): a thin continuous bar measured against the
## soldiers the unit wants (`max(soldiers_want, warriors)`, so it never overflows). Left to right: the fit soldiers standing
## (the troop bar's standing ink), the wounded (its amber) and an outline for the places still to fill. No number is drawn; the
## count rides the tooltip. A Ten and a Hundred read the same because the bar is a share, not a count. All-`static`, pure view
## over the wire row's `warriors` (the roll, wounded included), `wounded` and `soldiers_want`.

## Soldiers standing: on the roll and not wounded.
static func fit_of(unit: Dictionary) -> int:
	var on_roll := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	return maxi(0, on_roll - int(unit.get(HudArmyVocab.UNIT_WOUNDED_ON_ROW_KEY, 0)))

## What the bar is measured against.
static func scale_of(unit: Dictionary) -> int:
	return maxi(int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0)), int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))

## Whether the bar has anything to measure (a unit wanting nothing and holding nothing draws none).
static func shows(unit: Dictionary) -> bool:
	return scale_of(unit) > 0

## A unit that wants soldiers or holds some, and has none standing.
static func is_empty_unit(unit: Dictionary) -> bool:
	return shows(unit) and fit_of(unit) <= 0

## A unit that holds soldiers, every one of them wounded.
static func is_all_wounded(unit: Dictionary) -> bool:
	return int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) > 0 and fit_of(unit) <= 0

## `3 of 6 soldiers. More come from the bands each turn, as the levy allows.`; the second sentence drops on a full unit.
static func tooltip_of(unit: Dictionary) -> String:
	var on_roll := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var want := int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, on_roll))
	var line := HudArmyVocab.FILL_BAR_TIP_FORMAT % [on_roll, want]
	if on_roll >= want:
		return line
	return line + " " + HudArmyVocab.SOLDIERS_LEVY_NOTE

## The bar for `unit`, `null` when it has nothing to measure. `height` is the bar's thickness.
static func build(unit: Dictionary, height: float = HudArmyVocab.FILL_BAR_HEIGHT) -> Control:
	if not shows(unit):
		return null
	var bar := Bar.new()
	bar.name = HudArmyVocab.FILL_BAR_NAME
	var total := float(scale_of(unit))
	bar.fit_share = float(fit_of(unit)) / total
	bar.wounded_share = clampf(float(int(unit.get(HudArmyVocab.UNIT_WOUNDED_ON_ROW_KEY, 0))), 0.0,
		float(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))) / total
	bar.custom_minimum_size = Vector2(HudArmyVocab.FILL_BAR_MIN_WIDTH, height)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.tooltip_text = tooltip_of(unit)
	return bar

class Bar extends Control:
	var fit_share := 0.0
	var wounded_share := 0.0

	func _draw() -> void:
		var width := size.x
		var height := size.y
		var fit_w := clampf(fit_share, 0.0, 1.0) * width
		var wounded_w := clampf(wounded_share, 0.0, 1.0 - fit_share) * width
		draw_rect(Rect2(0.0, 0.0, fit_w, height), HudStyle.VOICE_INK)
		draw_rect(Rect2(fit_w, 0.0, wounded_w, height), HudStyle.WARN)
		# The places still to fill: an outline round the whole bar, so an empty unit reads as an empty frame.
		draw_rect(Rect2(Vector2.ZERO, size), HudStyle.INK_DIM, false, HudArmyVocab.FILL_BAR_OUTLINE)
