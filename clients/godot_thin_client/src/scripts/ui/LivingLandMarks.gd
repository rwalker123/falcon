class_name LivingLandMarks
extends RefCounted

## What `MapView` writes over the living land: the edge round land another people works, and, while the
## Names layer is on (**N**), a name on everything drawn, with the number of hands at work on it.

const NAME_PAD_X := 5.0
const NAME_BASELINE := 0.32
const CREW_GAP := 0.4
const BADGE_GAP := 2.0
## Names of background trees and pebbles wait until a hex is this big.
const MINOR_NAMES_FROM := 120.0
const FOREIGN_INSET := 0.95
const FOREIGN_WIDTH := 2.0
const FOREIGN_ALPHA := 0.75
const TREE_NAME := "Wood"
const STONE_NAME := "Stone"

var _view: MapView = null

func _init(view: MapView) -> void:
	_view = view

func draw_foreign_land(land: PackedInt32Array, radius: float, origin: Vector2) -> void:
	for i in range(0, land.size(), LivingLandLayer.FOREIGN_STRIDE):
		var color := MapView.faction_color(land[i + 2], MapView.BAND_FACTION_FALLBACK_COLOR)
		color.a = FOREIGN_ALPHA
		var center := _view._hex_center_wrapped(land[i], land[i + 1], radius, origin)
		_view._outline_hex_at(center, radius * FOREIGN_INSET, color, FOREIGN_WIDTH)

## `taken` is the nameplates already on screen, which a name here never covers.
func draw_names(marks: Array, taken: Array[Rect2], radius: float, origin: Vector2) -> void:
	if not ClientSettings.is_map_toggle_on(MapToggles.LIVING_NAMES):
		return
	if radius < MapView.BAND_NAME_PILL_MIN_RADIUS:
		return
	var font: Font = ThemeDB.fallback_font
	var size: int = MapView.BAND_NAME_PILL_FONT_SIZE
	var screen := Rect2(Vector2.ZERO, _view._get_adjusted_viewport_size()).grow(radius)
	var placed := taken.duplicate()
	for mark in marks:
		if bool(mark["minor"]) and radius < MINOR_NAMES_FROM:
			continue
		var tile: Vector2i = mark["tile"]
		var at: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin) + mark["at"] * radius
		if not screen.has_point(at):
			continue
		var text := _name_of(mark)
		if text == "":
			continue
		var work: Dictionary = _view.crew_on_land(String(mark["key"]))
		var crew_art: Texture2D = null
		if int(work["crew"]) > 0 and not bool(work["badged"]):
			crew_art = SymbolSprites.for_symbol(SymbolSprites.KEY_CRAFT)
		var extent := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
		var named := extent.x + size * CREW_GAP
		var count := "%d" % int(work["crew"])
		if crew_art != null:
			extent.x = named + size + font.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var half := _view.pill_half_extent(extent, NAME_PAD_X, 0.0)
		if bool(work["badged"]):
			at.y -= half.y * 2.0 + BADGE_GAP   # the badge has this spot
		var box := Rect2(at - half, half * 2.0)
		if placed.any(func(p: Rect2) -> bool: return p.intersects(box)):
			continue
		placed.append(box)
		_view._draw_pill_plate(at, extent, NAME_PAD_X, MapView.MARKER_BADGE_BG)
		var pen := at + Vector2(-extent.x * 0.5, extent.y * NAME_BASELINE)
		_view.draw_string(font, pen, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, MapView.MARKER_BADGE_FG)
		if crew_art == null:
			continue
		_view._draw_marker_sprite(Vector2(pen.x + named + size * 0.5, at.y), crew_art, size, MapView.MARKER_BADGE_FG)
		_view.draw_string(font, pen + Vector2(named + size, 0.0), count, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
			MapView.MARKER_BADGE_FG)

func _name_of(mark: Dictionary) -> String:
	match String(mark["kind"]):
		LivingLandLayer.KIND_HERD:
			return SourceForecast.herd_display_name(_view._herd_by_id(String(mark["herd"])))
		LivingLandLayer.KIND_PLANTS:
			var patch: Dictionary = _view.forage_patch_lookup.get(mark["tile"], {})
			for entry in Array(patch.get("composition", [])):
				if String(entry.get("species", "")) == String(mark["species"]):
					return String(entry.get("display_name", ""))
			return String(patch.get("committed_display_name", ""))
		LivingLandLayer.KIND_WOOD:
			return TREE_NAME
	return STONE_NAME
