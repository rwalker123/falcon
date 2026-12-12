class_name UnitSymbolLegend
extends Control

## Dev-only: the legend frame of every registered unit symbol -- each main function icon, then each modifier on the
## infantry icon, in both frames (a rectangle for my people's unit, a diamond for another people's), labelled. It
## draws through `UnitSymbolRenderer.draw_symbol`, the one path the map uses, so the legend cannot drift from it.

const COLUMNS := 7
const CELL := Vector2(250.0, 170.0)
const MARGIN := Vector2(20.0, 20.0)
const SYMBOL_HALF := 40.0
const OTHER_OFFSET := 100.0
const LABEL_SIZE := 18
const LABEL_DROP := 48.0
const BACKDROP := Color(0.13, 0.15, 0.17)
const LABEL_INK := Color(0.9, 0.9, 0.9)
const OWN_FACTION := 0
const OTHER_FACTION := 1
const FULL_STRENGTH := 1.0
const SECTION_GAP := 30.0

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKDROP)
	var style := UnitSymbolRenderer.style
	var keys: Array = style.function_keys()
	var row := _grid(keys, false)
	var modifier_spec_keys: Array = style.modifier_keys()
	_grid(modifier_spec_keys, true, row + SECTION_GAP)

## Draw `keys` as a grid starting at `top`; return the y of the grid's bottom.
func _grid(keys: Array, modifiers: bool, top: float = 0.0) -> float:
	for i in range(keys.size()):
		var col := i % COLUMNS
		var row := i / COLUMNS
		var cell := MARGIN + Vector2(CELL.x * col, top + CELL.y * row)
		var centre := cell + Vector2(SYMBOL_HALF + 6.0, SYMBOL_HALF)
		for other in [false, true]:
			var spec := {
				UnitSymbolRenderer.SPEC_SIDE: UnitSymbolRenderer.SIDE_OTHER if other else UnitSymbolRenderer.SIDE_OWN,
				UnitSymbolRenderer.SPEC_FACTION: OTHER_FACTION if other else OWN_FACTION,
				UnitSymbolRenderer.SPEC_FUNCTION: UnitSymbolIcons.DEFAULT_FUNCTION if modifiers else String(keys[i]),
				UnitSymbolRenderer.SPEC_MODIFIERS: [String(keys[i])] if modifiers else [],
				UnitSymbolRenderer.SPEC_LEVEL: -1,
				UnitSymbolRenderer.SPEC_STRENGTH: FULL_STRENGTH,
				UnitSymbolRenderer.SPEC_IN_SIGHT: true,
			}
			var at := centre + Vector2(OTHER_OFFSET if other else 0.0, 0.0)
			UnitSymbolRenderer.draw_symbol(self, spec, at, SYMBOL_HALF, UnitSymbolRenderer.LOD_MID,
				MapView.faction_color(spec[UnitSymbolRenderer.SPEC_FACTION], MapView.BAND_FACTION_FALLBACK_COLOR))
		var font: Font = ThemeDB.fallback_font
		draw_string(font, cell + Vector2(0.0, LABEL_DROP + SYMBOL_HALF), String(keys[i]).replace("_", " "),
			HORIZONTAL_ALIGNMENT_LEFT, CELL.x, LABEL_SIZE, LABEL_INK)
	return top + CELL.y * float(ceili(float(keys.size()) / float(COLUMNS))) + MARGIN.y
