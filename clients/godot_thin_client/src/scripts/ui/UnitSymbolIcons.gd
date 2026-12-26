class_name UnitSymbolIcons
extends RefCounted

## **THE FUNCTION-ICON AND MODIFIER TABLES** for the map's NATO-style unit symbols (`UnitSymbolRenderer`): the
## land-unit function icons of APP-6 / MIL-STD-2525, drawn procedurally from lines, arcs and polygons (no image
## assets). `FUNCTION_ICONS` maps a function key to the static drawer that paints it; `MODIFIERS` does the same
## for the marks drawn IN ADDITION to a main icon. A new kind of unit slots in by adding a row and a drawer --
## the renderer never names an icon.
##
## Every main-icon drawer takes `(canvas, box, ink, width)`: the CanvasItem, the rect the icon fills (the
## frame's interior, or the square inscribed in a diamond), the ink and the line width. A modifier drawer takes
## `(canvas, box, frame, ink, width, other)`, since several of them sit on the frame rather than in it.
##
## Today every fighting unit is foot, so `function_of(unit)` answers `infantry` for all of them and no unit
## carries a modifier; the rest are registered, drawn in the legend frame, and reserved (the table at the
## bottom of this header, mirrored in `map-markers.md`). **An unknown key draws the infantry X, never a blank
## frame** -- see `resolve`.
##
## Where a drawing approximates the standard rather than copying it: `rocket_artillery` (the dot with three
## rising strokes), `mortar` (an outlined circle with an arrow, drawn at the icon's centre), `maintenance` (a
## spanner reduced to a handle and an open jaw), `cbrn` (two crossed flasks as crossed lines with a bulb at
## each lower end), `aviation_fixed` (a swept-wing silhouette from five lines), `missile` (an upright body with
## a pointed nose and two fins), `signal` (a four-point bolt), `transportation` (a wheel: ring and four spokes),
## `ski` (two parallel slanted strokes). The rest follow the standard's geometry: the X, the track oval, the
## single diagonal, the artillery dot, the dome, the inverted V, the bridge, the cross, the bar, the bowtie,
## the letter marks.
##
## **RESERVED FOR** (the game kind each icon is for; nothing is assigned yet but foot):
## infantry -- foot (clubs, spears) -- the default; field_artillery -- archers, slingers, javelins, later
## catapults and cannon; cavalry -- light riders, horse archers; armour -- chariots, heavy horse, elephants;
## anti_armour -- pikes and anti-cavalry; reconnaissance -- scouts; engineer -- sappers, siege builders;
## supply -- the baggage train; transportation -- pack animals and carts; medical -- healers; signal -- runners
## and signal fires; intelligence -- spies; amphibious (modifier) -- boats and marines. The remaining keys are
## registered for the standard's completeness.

# ---- main icons ----------------------------------------------------------------------------------------------

const FUNCTION_INFANTRY := "infantry"
const FUNCTION_ARMOUR := "armour"
const FUNCTION_MECHANIZED_INFANTRY := "mechanized_infantry"
const FUNCTION_CAVALRY := "cavalry"
const FUNCTION_RECONNAISSANCE := "reconnaissance"
const FUNCTION_ARMOURED_CAVALRY := "armoured_cavalry"
const FUNCTION_FIELD_ARTILLERY := "field_artillery"
const FUNCTION_SELF_PROPELLED_ARTILLERY := "self_propelled_artillery"
const FUNCTION_ROCKET_ARTILLERY := "rocket_artillery"
const FUNCTION_MORTAR := "mortar"
const FUNCTION_AIR_DEFENCE := "air_defence"
const FUNCTION_ANTI_ARMOUR := "anti_armour"
const FUNCTION_ENGINEER := "engineer"
const FUNCTION_SIGNAL := "signal"
const FUNCTION_MEDICAL := "medical"
const FUNCTION_SUPPLY := "supply"
const FUNCTION_TRANSPORTATION := "transportation"
const FUNCTION_MAINTENANCE := "maintenance"
const FUNCTION_MILITARY_POLICE := "military_police"
const FUNCTION_INTELLIGENCE := "intelligence"
const FUNCTION_CBRN := "cbrn"
const FUNCTION_AVIATION_ROTARY := "aviation_rotary"
const FUNCTION_AVIATION_FIXED := "aviation_fixed"
const FUNCTION_MISSILE := "missile"
const FUNCTION_SPECIAL_FORCES := "special_forces"
const FUNCTION_ELECTRONIC_WARFARE := "electronic_warfare"

const DEFAULT_FUNCTION := FUNCTION_INFANTRY

## function key -> the static drawer that paints it (a method name on this class), in the legend's order.
const FUNCTION_ICONS := {
	FUNCTION_INFANTRY: &"draw_infantry",
	FUNCTION_ARMOUR: &"draw_armour",
	FUNCTION_MECHANIZED_INFANTRY: &"draw_mechanized_infantry",
	FUNCTION_CAVALRY: &"draw_cavalry",
	FUNCTION_RECONNAISSANCE: &"draw_cavalry",
	FUNCTION_ARMOURED_CAVALRY: &"draw_armoured_cavalry",
	FUNCTION_FIELD_ARTILLERY: &"draw_field_artillery",
	FUNCTION_SELF_PROPELLED_ARTILLERY: &"draw_self_propelled_artillery",
	FUNCTION_ROCKET_ARTILLERY: &"draw_rocket_artillery",
	FUNCTION_MORTAR: &"draw_mortar",
	FUNCTION_AIR_DEFENCE: &"draw_air_defence",
	FUNCTION_ANTI_ARMOUR: &"draw_anti_armour",
	FUNCTION_ENGINEER: &"draw_engineer",
	FUNCTION_SIGNAL: &"draw_signal",
	FUNCTION_MEDICAL: &"draw_medical",
	FUNCTION_SUPPLY: &"draw_supply",
	FUNCTION_TRANSPORTATION: &"draw_transportation",
	FUNCTION_MAINTENANCE: &"draw_maintenance",
	FUNCTION_MILITARY_POLICE: &"draw_military_police",
	FUNCTION_INTELLIGENCE: &"draw_intelligence",
	FUNCTION_CBRN: &"draw_cbrn",
	FUNCTION_AVIATION_ROTARY: &"draw_aviation_rotary",
	FUNCTION_AVIATION_FIXED: &"draw_aviation_fixed",
	FUNCTION_MISSILE: &"draw_missile",
	FUNCTION_SPECIAL_FORCES: &"draw_special_forces",
	FUNCTION_ELECTRONIC_WARFARE: &"draw_electronic_warfare",
}

# ---- modifiers -----------------------------------------------------------------------------------------------

const MODIFIER_HEADQUARTERS := "headquarters"
const MODIFIER_AIRBORNE := "airborne"
const MODIFIER_AMPHIBIOUS := "amphibious"
const MODIFIER_MOUNTAIN := "mountain"
const MODIFIER_MOTORIZED := "motorized"
const MODIFIER_WHEELED := "wheeled"
const MODIFIER_SKI := "ski"

## modifier key -> the static drawer, `(canvas, box, frame, ink, width, other)`.
const MODIFIERS := {
	MODIFIER_HEADQUARTERS: &"draw_headquarters",
	MODIFIER_AIRBORNE: &"draw_airborne",
	MODIFIER_AMPHIBIOUS: &"draw_amphibious",
	MODIFIER_MOUNTAIN: &"draw_mountain",
	MODIFIER_MOTORIZED: &"draw_motorized",
	MODIFIER_WHEELED: &"draw_wheeled",
	MODIFIER_SKI: &"draw_ski",
}

## The unit dict keys: a function, and a list of modifier keys. Absent on every unit today.
const UNIT_FUNCTION_KEY := "function"
const UNIT_MODIFIERS_KEY := "modifiers"

# ---- geometry shares (of the icon box unless said otherwise) ---------------------------------------------------

const ARC_POINTS := 16
const OVAL_WIDTH_SHARE := 0.84
const OVAL_HEIGHT_SHARE := 0.46
const OVAL_POINTS := 20
const DOT_RADIUS_SHARE := 0.15
const ROCKET_STROKE_LENGTH_SHARE := 0.3
const ROCKET_STROKE_SPREAD_SHARE := 0.14
const MORTAR_RING_SHARE := 0.2
const MORTAR_ARROW_SHARE := 0.32
const MORTAR_HEAD_SHARE := 0.1
const DOME_WIDTH_SHARE := 1.0
const ENGINEER_DECK_SHARE := 0.25
const ENGINEER_LEG_INSET_SHARE := 0.18
const ENGINEER_FOOT_SHARE := 0.14
const SUPPLY_BAR_SHARE := 0.74
const CROSS_ARM_SHARE := 0.34
const WHEEL_RING_SHARE := 0.3
const SPANNER_JAW_SHARE := 0.2
const FLASK_BULB_SHARE := 0.1
const LETTER_FONT_SHARE := 0.78
const MISSILE_HALF_WIDTH_SHARE := 0.12
const MISSILE_FIN_SHARE := 0.2
const STAFF_LENGTH_SHARE := 1.3
const STAFF_CASING_GROWTH := 2.0
const WINGS_RISE_SHARE := 0.25
const WAVES := 3
const WAVE_HEIGHT_SHARE := 0.1
const MOUNTAIN_HEIGHT_SHARE := 0.34
const MOUNTAIN_WIDTH_SHARE := 0.4
const WHEEL_SMALL_SHARE := 0.1
const WHEELED_DROP_SHARE := 0.12
const SKI_SPREAD_SHARE := 0.16

# ---- resolution ----------------------------------------------------------------------------------------------

## The function key a unit draws as: its own `function`, else the default. Resolved through `resolve`.
static func function_of(unit: Dictionary) -> String:
	return resolve(String(unit.get(UNIT_FUNCTION_KEY, DEFAULT_FUNCTION)))

## An unknown or empty key is infantry -- a frame is never blank.
static func resolve(key: String) -> String:
	return key if FUNCTION_ICONS.has(key) else DEFAULT_FUNCTION

static func draw_icon(canvas: CanvasItem, key: String, box: Rect2, ink: Color, width: float) -> void:
	var drawer: StringName = FUNCTION_ICONS[resolve(key)]
	Callable(UnitSymbolIcons, drawer).call(canvas, box, ink, width)

## Draw one modifier (an unknown key draws nothing -- a modifier is an addition, never the whole symbol).
static func draw_modifier(canvas: CanvasItem, key: String, box: Rect2, frame: Rect2, ink: Color,
		width: float, other: bool) -> void:
	if not MODIFIERS.has(key):
		return
	Callable(UnitSymbolIcons, MODIFIERS[key]).call(canvas, box, frame, ink, width, other)

# ---- helpers -------------------------------------------------------------------------------------------------

static func _ellipse(canvas: CanvasItem, center: Vector2, half: Vector2, ink: Color, width: float) -> void:
	var points := PackedVector2Array()
	for i in range(OVAL_POINTS + 1):
		var angle := TAU * float(i) / float(OVAL_POINTS)
		points.append(center + Vector2(cos(angle) * half.x, sin(angle) * half.y))
	canvas.draw_polyline(points, ink, width)

static func _oval(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	_ellipse(canvas, box.get_center(), Vector2(box.size.x * OVAL_WIDTH_SHARE, box.size.y * OVAL_HEIGHT_SHARE) * 0.5,
		ink, width)

static func _letters(canvas: CanvasItem, box: Rect2, text: String, ink: Color) -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	var size := maxi(int(box.size.y * LETTER_FONT_SHARE), 1)
	var measured := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var at := box.get_center() + Vector2(-measured.x * 0.5, font.get_ascent(size) - measured.y * 0.5)
	canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, ink)

static func _at(box: Rect2, x: float, y: float) -> Vector2:
	return box.position + box.size * Vector2(x, y)

# ---- main icons ----------------------------------------------------------------------------------------------

## Two crossed diagonals: foot.
static func draw_infantry(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	canvas.draw_line(box.position, box.end, ink, width)
	canvas.draw_line(Vector2(box.end.x, box.position.y), Vector2(box.position.x, box.end.y), ink, width)

## The track oval: armour.
static func draw_armour(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	_oval(canvas, box, ink, width)

static func draw_mechanized_infantry(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	draw_infantry(canvas, box, ink, width)
	_oval(canvas, box, ink, width)

## One diagonal, lower-left to upper-right: cavalry, and reconnaissance (the standard draws them alike).
static func draw_cavalry(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	canvas.draw_line(Vector2(box.position.x, box.end.y), Vector2(box.end.x, box.position.y), ink, width)

static func draw_armoured_cavalry(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	draw_cavalry(canvas, box, ink, width)
	_oval(canvas, box, ink, width)

## A filled dot: artillery.
static func draw_field_artillery(canvas: CanvasItem, box: Rect2, ink: Color, _width: float) -> void:
	canvas.draw_circle(box.get_center(), minf(box.size.x, box.size.y) * DOT_RADIUS_SHARE * 2.0, ink)

static func draw_self_propelled_artillery(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	draw_field_artillery(canvas, box, ink, width)
	_oval(canvas, box, ink, width)

## The dot with three strokes rising from it (the rocket's exhaust, approximated).
static func draw_rocket_artillery(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var centre := box.get_center() + Vector2(0.0, box.size.y * ROCKET_STROKE_LENGTH_SHARE * 0.5)
	canvas.draw_circle(centre, minf(box.size.x, box.size.y) * DOT_RADIUS_SHARE * 1.6, ink)
	var spread := box.size.x * ROCKET_STROKE_SPREAD_SHARE
	for i in range(-1, 2):
		var x := centre.x + spread * float(i)
		canvas.draw_line(Vector2(x, centre.y - box.size.y * 0.1),
			Vector2(x, centre.y - box.size.y * (0.1 + ROCKET_STROKE_LENGTH_SHARE)), ink, width)

## A ring with an arrow rising out of it: the mortar.
static func draw_mortar(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var ring := minf(box.size.x, box.size.y) * MORTAR_RING_SHARE
	var centre := box.get_center() + Vector2(0.0, box.size.y * 0.18)
	canvas.draw_arc(centre, ring, 0.0, TAU, ARC_POINTS, ink, width)
	var tip := Vector2(centre.x, box.position.y)
	canvas.draw_line(Vector2(centre.x, centre.y - ring), tip, ink, width)
	var head := box.size.y * MORTAR_HEAD_SHARE
	canvas.draw_line(tip, tip + Vector2(-head, head * 1.4), ink, width)
	canvas.draw_line(tip, tip + Vector2(head, head * 1.4), ink, width)

## A dome along the bottom edge: air defence.
static func draw_air_defence(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var radius := box.size.x * DOME_WIDTH_SHARE * 0.5
	canvas.draw_arc(Vector2(box.get_center().x, box.end.y), minf(radius, box.size.y), PI, TAU, ARC_POINTS, ink, width)

## An inverted V: anti-armour.
static func draw_anti_armour(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var apex := Vector2(box.get_center().x, box.position.y)
	canvas.draw_line(Vector2(box.position.x, box.end.y), apex, ink, width)
	canvas.draw_line(apex, box.end, ink, width)

## A bridge: a deck across the upper icon, a leg down from each end, and a foot turned outward at each leg.
static func draw_engineer(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var deck_y := box.position.y + box.size.y * ENGINEER_DECK_SHARE
	var left := box.position.x + box.size.x * ENGINEER_LEG_INSET_SHARE
	var right := box.end.x - box.size.x * ENGINEER_LEG_INSET_SHARE
	var foot := box.size.x * ENGINEER_FOOT_SHARE
	canvas.draw_line(Vector2(left, deck_y), Vector2(right, deck_y), ink, width)
	canvas.draw_line(Vector2(left, deck_y), Vector2(left, box.end.y), ink, width)
	canvas.draw_line(Vector2(right, deck_y), Vector2(right, box.end.y), ink, width)
	canvas.draw_line(Vector2(left, box.end.y), Vector2(left - foot, box.end.y), ink, width)
	canvas.draw_line(Vector2(right, box.end.y), Vector2(right + foot, box.end.y), ink, width)

## A lightning bolt: signal.
static func draw_signal(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	canvas.draw_polyline(PackedVector2Array([_at(box, 0.72, 0.0), _at(box, 0.3, 0.55), _at(box, 0.68, 0.48),
		_at(box, 0.28, 1.0)]), ink, width)

## A cross: medical.
static func draw_medical(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var c := box.get_center()
	var arm := minf(box.size.x, box.size.y) * CROSS_ARM_SHARE
	canvas.draw_line(c - Vector2(arm, 0.0), c + Vector2(arm, 0.0), ink, width)
	canvas.draw_line(c - Vector2(0.0, arm), c + Vector2(0.0, arm), ink, width)

## A single bar along the lower part of the frame: supply.
static func draw_supply(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var y := box.position.y + box.size.y * SUPPLY_BAR_SHARE
	canvas.draw_line(Vector2(box.position.x, y), Vector2(box.end.x, y), ink, width)

## A wheel: a ring and four spokes: transportation.
static func draw_transportation(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var c := box.get_center()
	var r := minf(box.size.x, box.size.y) * WHEEL_RING_SHARE * 1.4
	canvas.draw_arc(c, r, 0.0, TAU, ARC_POINTS, ink, width)
	for i in range(4):
		var d := Vector2.from_angle(PI * 0.25 * float(i * 2 + 1)) if false else Vector2.from_angle(PI * 0.5 * float(i))
		canvas.draw_line(c - d * r, c + d * r, ink, width)

## A spanner: a handle and an open jaw at its upper end (approximated).
static func draw_maintenance(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var jaw := minf(box.size.x, box.size.y) * SPANNER_JAW_SHARE
	var tip := _at(box, 0.68, 0.3)
	canvas.draw_line(_at(box, 0.22, 0.9), tip, ink, width)
	canvas.draw_arc(tip + Vector2(jaw * 0.4, -jaw * 0.4), jaw, PI * 0.25, PI * 1.75, ARC_POINTS, ink, width)

static func draw_military_police(canvas: CanvasItem, box: Rect2, ink: Color, _width: float) -> void:
	_letters(canvas, box, "MP", ink)

static func draw_intelligence(canvas: CanvasItem, box: Rect2, ink: Color, _width: float) -> void:
	_letters(canvas, box, "MI", ink)

static func draw_special_forces(canvas: CanvasItem, box: Rect2, ink: Color, _width: float) -> void:
	_letters(canvas, box, "SF", ink)

static func draw_electronic_warfare(canvas: CanvasItem, box: Rect2, ink: Color, _width: float) -> void:
	_letters(canvas, box, "EW", ink)

## Two crossed flasks: crossed strokes with a bulb at each lower end (approximated).
static func draw_cbrn(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var bulb := minf(box.size.x, box.size.y) * FLASK_BULB_SHARE * 1.6
	canvas.draw_line(_at(box, 0.15, 0.0), _at(box, 0.8, 0.8), ink, width)
	canvas.draw_line(_at(box, 0.85, 0.0), _at(box, 0.2, 0.8), ink, width)
	canvas.draw_arc(_at(box, 0.82, 0.88), bulb, 0.0, TAU, ARC_POINTS, ink, width)
	canvas.draw_arc(_at(box, 0.18, 0.88), bulb, 0.0, TAU, ARC_POINTS, ink, width)

## A bowtie: two triangles meeting at the centre, bases on the left and right edges: rotary-wing aviation.
static func draw_aviation_rotary(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var c := box.get_center()
	canvas.draw_polyline(PackedVector2Array([box.position, c, Vector2(box.position.x, box.end.y), box.position]),
		ink, width)
	canvas.draw_polyline(PackedVector2Array([Vector2(box.end.x, box.position.y), c, box.end,
		Vector2(box.end.x, box.position.y)]), ink, width)

## A swept-wing aircraft seen from above (approximated from five lines): fixed-wing aviation.
static func draw_aviation_fixed(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	canvas.draw_line(_at(box, 0.5, 0.0), _at(box, 0.5, 1.0), ink, width)
	canvas.draw_line(_at(box, 0.5, 0.38), _at(box, 0.0, 0.62), ink, width)
	canvas.draw_line(_at(box, 0.5, 0.38), _at(box, 1.0, 0.62), ink, width)
	canvas.draw_line(_at(box, 0.5, 0.88), _at(box, 0.25, 1.0), ink, width)
	canvas.draw_line(_at(box, 0.5, 0.88), _at(box, 0.75, 1.0), ink, width)

## An upright missile: a body with a pointed nose and two fins (approximated).
static func draw_missile(canvas: CanvasItem, box: Rect2, ink: Color, width: float) -> void:
	var half := box.size.x * MISSILE_HALF_WIDTH_SHARE
	var x := box.get_center().x
	var fin := box.size.x * MISSILE_FIN_SHARE
	canvas.draw_polyline(PackedVector2Array([Vector2(x, box.position.y), Vector2(x + half, box.position.y + box.size.y * 0.25),
		Vector2(x + half, box.end.y), Vector2(x - half, box.end.y),
		Vector2(x - half, box.position.y + box.size.y * 0.25), Vector2(x, box.position.y)]), ink, width)
	canvas.draw_line(Vector2(x + half, box.end.y - box.size.y * 0.25), Vector2(x + half + fin, box.end.y), ink, width)
	canvas.draw_line(Vector2(x - half, box.end.y - box.size.y * 0.25), Vector2(x - half - fin, box.end.y), ink, width)

# ---- modifiers -----------------------------------------------------------------------------------------------

## The headquarters staff: a vertical line from the frame's lower-left corner (a diamond's lower vertex) down. Light
## on a dark casing, so it reads over ground and on a panel alike.
static func draw_headquarters(canvas: CanvasItem, _box: Rect2, frame: Rect2, ink: Color, width: float,
		other: bool) -> void:
	var corner := Vector2(frame.get_center().x if other else frame.position.x, frame.end.y)
	var foot := corner + Vector2(0.0, frame.size.x * 0.5 * STAFF_LENGTH_SHARE)
	canvas.draw_line(corner, foot, ink, width + STAFF_CASING_GROWTH)
	canvas.draw_line(corner, foot, HudStyle.INK, width)

## A wings arc above the icon: airborne.
static func draw_airborne(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	var radius := box.size.x * 0.5
	canvas.draw_arc(Vector2(box.get_center().x, box.position.y + box.size.y * WINGS_RISE_SHARE), radius,
		PI * 1.1, PI * 1.9, ARC_POINTS, ink, width)

## Waves along the bottom: amphibious.
static func draw_amphibious(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	var points := PackedVector2Array()
	var steps := WAVES * 4
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		points.append(Vector2(box.position.x + box.size.x * t,
			box.end.y - box.size.y * WAVE_HEIGHT_SHARE * (1.0 + sin(t * TAU * float(WAVES)))))
	canvas.draw_polyline(points, ink, width)

## A small triangle on the bottom edge: mountain.
static func draw_mountain(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	var half := box.size.x * MOUNTAIN_WIDTH_SHARE * 0.5
	var apex := Vector2(box.get_center().x, box.end.y - box.size.y * MOUNTAIN_HEIGHT_SHARE)
	canvas.draw_polyline(PackedVector2Array([Vector2(box.get_center().x - half, box.end.y), apex,
		Vector2(box.get_center().x + half, box.end.y), Vector2(box.get_center().x - half, box.end.y)]), ink, width)

## A vertical line through the middle: motorized.
static func draw_motorized(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	canvas.draw_line(Vector2(box.get_center().x, box.position.y), Vector2(box.get_center().x, box.end.y), ink, width)

## Two small wheels below the icon: wheeled.
static func draw_wheeled(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	var r := box.size.x * WHEEL_SMALL_SHARE
	var y := box.end.y + box.size.y * WHEELED_DROP_SHARE
	canvas.draw_arc(Vector2(box.position.x + box.size.x * 0.3, y), r, 0.0, TAU, ARC_POINTS, ink, width)
	canvas.draw_arc(Vector2(box.position.x + box.size.x * 0.7, y), r, 0.0, TAU, ARC_POINTS, ink, width)

## Two parallel slanted strokes: ski (approximated).
static func draw_ski(canvas: CanvasItem, box: Rect2, _frame: Rect2, ink: Color, width: float,
		_other: bool) -> void:
	var spread := box.size.x * SKI_SPREAD_SHARE
	for side in [-1.0, 1.0]:
		canvas.draw_line(Vector2(box.position.x + spread * (1.0 + side), box.end.y),
			Vector2(box.end.x - spread * (1.0 - side), box.position.y), ink, width)
