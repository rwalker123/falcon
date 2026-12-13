class_name UnitSymbolStyle
extends RefCounted

## **A SYMBOL STYLE**: everything about how a unit symbol LOOKS that is not about where it goes. The map
## renderer (`UnitSymbolRenderer`) and the hex-click code hold only this interface, so a second style can be added
## as another subclass without touching either. The one style built is `NatoSymbolStyle` (APP-6).
##
## A style answers four questions: the FRAME for an affiliation (`frame_points`, `frame_half_height`), the
## FUNCTION ICON for a key (`draw_icon`, `icon_box`, `resolve_function`), the LEVEL mark (`level_text`) and the
## MODIFIERS drawn in addition (`draw_modifier`, `modifiers_of`). A style never reads a unit's wire fields beyond
## the function and modifier keys it is handed.

## The default function key, answered for an unknown one.
func default_function() -> String:
	return ""

## The function key a unit dict draws as (an unknown or absent key resolves to the default, never blank).
func function_of(_unit: Dictionary) -> String:
	return default_function()

func resolve_function(_key: String) -> String:
	return default_function()

## The unit's modifier keys that this style can draw.
func modifiers_of(_unit: Dictionary) -> Array:
	return []

## The frame polygon centred at `at` with half-width `half`; `other` is another people's unit.
func frame_points(_at: Vector2, _half: float, _other: bool) -> PackedVector2Array:
	return PackedVector2Array()

## How far the frame reaches above and below its centre.
func frame_half_height(_half: float, _other: bool) -> float:
	return 0.0

## The rect the function icon fills inside the frame.
func icon_box(_at: Vector2, _half: float, _other: bool) -> Rect2:
	return Rect2()

func draw_icon(_canvas: CanvasItem, _key: String, _box: Rect2, _ink: Color, _width: float) -> void:
	pass

## The level mark's text for a unit level (`•••`, `I`, `III`, ...).
func level_text(_level: int) -> String:
	return ""

func draw_modifier(_canvas: CanvasItem, _key: String, _box: Rect2, _frame: Rect2, _ink: Color,
		_width: float, _other: bool) -> void:
	pass

## Every function key the style draws, in legend order.
func function_keys() -> Array:
	return []

## Every modifier key the style draws, in legend order.
func modifier_keys() -> Array:
	return []
