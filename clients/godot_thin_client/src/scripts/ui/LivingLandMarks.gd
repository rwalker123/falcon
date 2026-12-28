class_name LivingLandMarks
extends RefCounted

## What `MapView` writes over the living land: the edge round land another people works, how many hands are
## at work on each thing drawn, and its name. **N** steps through counts, counts with names, and neither.

const NAME_PAD_X := 5.0
const NAME_BASELINE := 0.32
const CREW_GAP := 0.4
const BADGE_GAP := 2.0
## Where a label goes when its own spot is taken, in label heights. Only worked land looks further than the
## first: a name may be left out of a crowd, a count of people may not.
const LABEL_STEP := 0.25
const LABEL_STEPS := 12
## A label moved further than this from its hex's centre would read as the next hex's.
const LABEL_REACH := 0.85
## Half the room a source's badge takes, round ends included, in its own font sizes.
const BADGE_ROOM := Vector2(3.0, 1.0)
## The furthest a badge moves down to clear a name, in hex radii: past this it is off its hex.
const BADGE_SHIFT := 0.45
## Names of background trees and pebbles wait until a hex is this big.
const MINOR_NAMES_FROM := 120.0
const FOREIGN_INSET := 0.95
const FOREIGN_WIDTH := 2.0
const FOREIGN_ALPHA := 0.75
const TREE_NAME := "Wood"
const STONE_NAME := "Stone"
const MONUMENT_NAME := "Monument"

var _view: MapView = null
## `key -> {tile, box, crew}` for every label in the last frame, for a probe: a draw call cannot be read back.
var labels_drawn: Dictionary = {}

func _init(view: MapView) -> void:
	_view = view

func draw_foreign_land(land: PackedInt32Array, radius: float, origin: Vector2) -> void:
	for i in range(0, land.size(), LivingLandLayer.FOREIGN_STRIDE):
		var color := MapView.faction_color(land[i + 2], MapView.BAND_FACTION_FALLBACK_COLOR)
		color.a = FOREIGN_ALPHA
		var center := _view._hex_center_wrapped(land[i], land[i + 1], radius, origin)
		_view._outline_hex_at(center, radius * FOREIGN_INSET, color, FOREIGN_WIDTH)

## `taken` is the nameplates already on screen, which a label here never covers.
func draw_labels(marks: Array, taken: Array[Rect2], radius: float, origin: Vector2) -> void:
	labels_drawn.clear()
	var counting := ClientSettings.is_map_toggle_on(MapToggles.LIVING_COUNTS)
	var naming := ClientSettings.is_map_toggle_on(MapToggles.LIVING_NAMES) \
		and radius >= MapView.BAND_NAME_PILL_MIN_RADIUS
	if radius < MapView.ICON_MIN_DETAIL_RADIUS or not (counting or naming):
		return
	var screen := Rect2(Vector2.ZERO, _view._get_adjusted_viewport_size()).grow(radius)
	var placed := taken.duplicate()
	var worked := []
	var idle := []
	for mark in marks:
		var tile: Vector2i = mark["tile"]
		var hex := _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		var at: Vector2 = hex + mark["at"] * radius
		if not screen.has_point(at):
			continue
		at.y = clampf(at.y, hex.y - radius * LABEL_REACH, hex.y + radius * LABEL_REACH)
		var work: Dictionary = _view.crew_on_land(String(mark["key"]))
		var label := {"mark": mark, "hex": hex, "at": at, "crew": 0 if bool(work["badged"]) else int(work["crew"])}
		if int(work["crew"]) > 0:
			worked.append(label)
		elif not bool(mark["minor"]) or radius >= MINOR_NAMES_FROM:
			idle.append(label)
		if counting and bool(work["badged"]):
			placed.append(_badge_room(badge_spot(at, taken, radius)))
	# Worked land first, so a name with no count never takes the spot of one that has it, and the
	# hexes with the most counts before the rest.
	var busy := {}
	for label in worked:
		var tile: Vector2i = label["mark"]["tile"]
		busy[tile] = int(busy.get(tile, 0)) + 1
	worked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _goes_first(a, b, busy))
	idle.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _goes_first(a, b, busy))
	for label in worked:
		var text := _name_of(label["mark"]) if naming else ""
		var crew := int(label["crew"]) if counting else 0
		if _place(label, text, crew, placed, radius * LABEL_REACH) or crew == 0:
			continue
		# No room in the hex: the name goes first, and the count is shown wherever it can be.
		if not _place(label, "", crew, placed, radius * LABEL_REACH):
			_place(label, "", crew, placed, INF)
	if naming:
		for label in idle:
			_place(label, _name_of(label["mark"]), 0, placed, 0.0)

static func _badge_room(at: Vector2) -> Rect2:
	var room := BADGE_ROOM * MapView.MARKER_BADGE_FONT_SIZE
	return Rect2(at - room, room * 2.0)

## Where the badge of a source drawn at `at` goes: there, or clear of a band's name. Under the name is
## open ground and over it is the camp, so under comes first, unless that is further than the hex reaches.
static func badge_spot(at: Vector2, names: Array[Rect2], radius: float) -> Vector2:
	for plate in names:
		if not plate.intersects(_badge_room(at)):
			continue
		var half := BADGE_ROOM.y * MapView.MARKER_BADGE_FONT_SIZE + BADGE_GAP
		var under := Vector2(at.x, plate.end.y + half)
		return under if under.y - at.y <= radius * BADGE_SHIFT else Vector2(at.x, plate.position.y - half)
	return at

## One order for the same map every time, or labels would trade places from turn to turn.
func _goes_first(a: Dictionary, b: Dictionary, busy: Dictionary) -> bool:
	return _order(a, busy) < _order(b, busy)

func _order(label: Dictionary, busy: Dictionary) -> Array:
	var mark: Dictionary = label["mark"]
	var tile: Vector2i = mark["tile"]
	return [-int(busy.get(tile, 0)), tile.y, tile.x, String(mark["key"])]

## Draw one label at the first clear spot within `reach` of its hex's centre line, and say whether it fitted.
func _place(label: Dictionary, text: String, crew: int, placed: Array[Rect2], reach: float) -> bool:
	if text == "" and crew == 0:
		return false
	var font: Font = ThemeDB.fallback_font
	var size: int = MapView.BAND_NAME_PILL_FONT_SIZE
	var count := "%d" % crew if crew > 0 else ""
	var named := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var extent := Vector2(named, font.get_height(size))
	if crew > 0:
		named += size * CREW_GAP if text != "" else 0.0
		extent.x = named + size + font.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var half := _view.pill_half_extent(extent, NAME_PAD_X, 0.0)
	var own: Vector2 = label["at"]
	for i in LABEL_STEPS * 2 + 1:
		# 0, then up and down by turns.
		var step := LABEL_STEP * ceilf(i * 0.5) * (-1.0 if i % 2 == 1 else 1.0)
		var at := own + Vector2(0.0, step * (half.y * 2.0 + BADGE_GAP))
		if i > 0 and absf(at.y - label["hex"].y) > reach:
			continue
		var box := Rect2(at - half, half * 2.0)
		if placed.any(func(p: Rect2) -> bool: return p.intersects(box)):
			continue
		placed.append(box)
		labels_drawn[String(label["mark"]["key"])] = {"tile": label["mark"]["tile"], "box": box, "crew": crew}
		_view._draw_pill_plate(at, extent, NAME_PAD_X, MapView.MARKER_BADGE_BG)
		var pen := at + Vector2(-extent.x * 0.5, extent.y * NAME_BASELINE)
		_view.draw_string(font, pen, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, MapView.MARKER_BADGE_FG)
		if crew > 0:
			_view._draw_marker_sprite(Vector2(pen.x + named + size * 0.5, at.y),
				SymbolSprites.for_symbol(SymbolSprites.KEY_CRAFT), size, MapView.MARKER_BADGE_FG)
			_view.draw_string(font, pen + Vector2(named + size, 0.0), count, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
				MapView.MARKER_BADGE_FG)
		return true
	return false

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
		LivingLandLayer.KIND_SACRED:
			return OverlayChannels.SACRED_GROUND_LABEL
		LivingLandLayer.KIND_MONUMENT:
			return MONUMENT_NAME
		LivingLandLayer.KIND_WONDER:
			var found: Dictionary = _view.discovered_site_lookup.get(mark["tile"], {})
			return String(found.get("display_name", ""))
	return STONE_NAME
