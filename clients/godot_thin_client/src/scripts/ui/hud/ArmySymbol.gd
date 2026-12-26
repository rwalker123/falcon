class_name ArmySymbol
extends Control

## **A UNIT'S NATO SYMBOL ON THE ORDER OF BATTLE**: the map's own frame, function icon and level mark
## (`UnitSymbolRenderer.draw_symbol`, the one path the map and the legend draw through), drawn into a small
## `Control` so a chart box and an Army-tab row show the same mark the unit wears on the hex. Pure view.

var _spec: Dictionary = {}

## A symbol for `unit` (an `army` row), sized by the vocab.
static func make(unit: Dictionary) -> ArmySymbol:
	var symbol := ArmySymbol.new()
	var room := Vector2(0.0, HudArmyVocab.SYMBOL_BARE_MARK_ROOM)
	symbol.custom_minimum_size = HudArmyVocab.SYMBOL_SIZE + room
	symbol.size = HudArmyVocab.SYMBOL_SIZE + room
	symbol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	symbol._spec = spec_for(unit)
	return symbol

## A symbol for a unit SIZE alone (no unit): the learned-size figure's decoration. Same frame, function and level mark.
static func make_for_level(level: int) -> ArmySymbol:
	return make({HudArmyVocab.UNIT_LEVEL_KEY: level})

## The spec `UnitSymbolRenderer.draw_symbol` reads for an own unit. The strength bar is the levied share of what the
## unit's levy asks for (full when the want is not stated), the same bar the map draws.
static func spec_for(unit: Dictionary) -> Dictionary:
	var warriors := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var want := int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0))
	var style: UnitSymbolStyle = UnitSymbolRenderer.style
	return {
		# The order of battle draws the size mark bare, above the frame; only the map plates it.
		UnitSymbolRenderer.SPEC_PLATED: false,
		UnitSymbolRenderer.SPEC_SIDE: UnitSymbolRenderer.SIDE_OWN,
		UnitSymbolRenderer.SPEC_FACTION: HudConst.PLAYER_FACTION_ID,
		UnitSymbolRenderer.SPEC_FUNCTION: style.function_of(unit),
		UnitSymbolRenderer.SPEC_MODIFIERS: style.modifiers_of(unit),
		UnitSymbolRenderer.SPEC_LEVEL: int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)),
		UnitSymbolRenderer.SPEC_STRENGTH: clampf(float(warriors) / float(want), 0.0, 1.0) if want > 0 else 1.0,
		UnitSymbolRenderer.SPEC_BROKEN: bool(unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false)),
		UnitSymbolRenderer.SPEC_IN_SIGHT: true,
		UnitSymbolRenderer.SPEC_KIND: UnitSymbolRenderer.KIND_UNIT,
		UnitSymbolRenderer.SPEC_COMMAND: ArmyLeadership.has_hq(unit),
		UnitSymbolRenderer.SPEC_OUT_OF_SUPPLY: false,
	}

func spec() -> Dictionary:
	return _spec

func _draw() -> void:
	UnitSymbolRenderer.draw_symbol(self, _spec, Vector2(size.x * 0.5, HudArmyVocab.SYMBOL_CENTRE_Y + HudArmyVocab.SYMBOL_BARE_MARK_ROOM),
		HudArmyVocab.SYMBOL_HALF, UnitSymbolRenderer.LOD_MID)
