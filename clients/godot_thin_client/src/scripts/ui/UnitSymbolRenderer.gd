class_name UnitSymbolRenderer
extends RefCounted

## **NATO-STYLE UNIT SYMBOLS ON THE MAP**, drawn procedurally (no image assets) in the marker family
## (`.claude/rules/client/map-markers.md`). MapView owns one and calls `draw_units` after the band tokens.
##
## One symbol per unit the viewer can place on a hex: a RECTANGLE frame for my people's unit, a DIAMOND for
## another people's, filled in that people's own faction colour (the colour the band nameplates use). Inside
## the frame, the unit's function icon (`UnitSymbolIcons`, a data table; infantry's X today); above it the
## unit's level mark (the order of battle's own `•••`, I, III, XX...); below it a STRENGTH bar; and a heading arrow
## toward where the unit is going. No soldier count is drawn: exact figures are in the tile panel, the card and the
## order of battle.
##
## **MY UNIT'S BAR IS ITS WARRIORS OVER THE SOLDIERS IT WANTS, IN ITS READINESS COLOUR** (`ArmyTree.staffing_share`,
## `ArmyTree.readiness`: green ready, yellow short, red critical). **A SIGHTED ARMY'S BAR** is its size against the most this
## client has seen it field (`_peak`), in a neutral ink, because its wants and weapons are not known; a unit that has taken
## casualties shows a
## shortening bar. Morale reads on the order of battle and the battle panel, where it means something: out of
## a battle it is always full.
##
## States: engaged -> the hex's units sit inside a pulsing ring; routed -> a broken frame; out of supply -> an
## amber dot; several units on one hex fan like the band stack, with `x N` past three. Zoom LOD: far = the
## coloured frame only; mid = the icon and the level mark; near = the name.
##
## **UNIT SYMBOLS ARE SOLDIERS IN THE FIELD.** A unit at home draws no symbol: its band's token wears them as a shield badge
## whose mark is the guard's size and whose fill is its readiness (`BandMarkerRenderer`, `ArmyTree.home_guard`).
##
## **A GARRISONED UNIT IS NOT DRAWN** (`HudArmyVocab.is_garrisoned`), whatever its kind and wherever it is
## garrisoned. A unit draws only while it is out of garrison: marching, arrived, engaged or returning.
##
## **THE MODEL IS BUILT APART FROM THE DRAWING** (`build_specs`): the spec dictionaries are what the harness
## asserts on, and the legend frame draws the same specs through `draw_symbol`.

# ---- the spec dictionary ---------------------------------------------------------------------------------

const SPEC_ID := "id"
const SPEC_TILE := "tile"
const SPEC_SIDE := "side"
const SPEC_KIND := "kind"
const SPEC_FACTION := "faction"
const SPEC_FUNCTION := "function"
const SPEC_LEVEL := "level"
const SPEC_NAME := "name"
const SPEC_WARRIORS := "warriors"
const SPEC_STRENGTH := "strength"
const SPEC_COMMAND := "command"
const SPEC_MODIFIERS := "modifiers"
const SPEC_BROKEN := "broken"
const SPEC_ENGAGED := "engaged"
const SPEC_OUT_OF_SUPPLY := "out_of_supply"
const SPEC_IN_SIGHT := "in_sight"
const SPEC_TURNS_AGO := "turns_ago"
const SPEC_TARGET_TILE := "target_tile"
const SPEC_HEADING := "heading"
const SPEC_MILITIA := "militia"
const SPEC_SCALE := "scale"
const SPEC_BAND := "band"
## Set at draw time on a symbol that shares a hex with a band token: the token's name pill names the hex, so no caption.
const SPEC_QUIET := "quiet"
## The lowest y the size mark's plate may reach (its bottom edge): set on a hex whose camp wears a home-guard row, so the mark
## rides ABOVE that row instead of sharing its place. Absent = no limit.
const SPEC_MARK_CEILING := "mark_ceiling"
## The pixel gap between a unit's size plate and the home-guard row it clears.
const MARK_ROW_GAP := 2.0
## An own unit's `ArmyTree.readiness`; absent (or `NO_READINESS`) on a symbol that states none, whose bar is neutral.
const SPEC_READINESS := "readiness"
const NO_READINESS := -1

const SIDE_OWN := "own"
const SIDE_OTHER := "other"

## The spec kinds: a normal unit, a sighted army.
const KIND_UNIT := "unit"

## A level the wire does not state (a sighted army) draws no level mark.
const LEVEL_UNKNOWN := -1
## A scout party carries no echelon: its size mark is the APP-6 team / crew mark, drawn as `TEAM_MARK_TEXT`.
const LEVEL_TEAM := -2
const TEAM_MARK_TEXT := "Ø"
## `SPEC_KIND` of a scout party (own parties and another people's sighted scouts alike).
const KIND_SCOUTS := "scouts"
## The sighted list's `kind` for a seen scout party; any other value (an army) is drawn as a unit.
const SIGHTED_KIND_KEY := "kind"
const SIGHTED_KIND_SCOUTS := "scouts"
const SIGHTED_KIND_ARMY := "army"
## An own scout party's published target: the sighted army it follows (0 = none).
const PARTY_FOLLOW_KEY := HudExpeditionVocab.PARTY_FOLLOW_KEY
## The caption under a scout party's symbol: an own party that follows an army is Recon, a plain scout stays
## Scout; another people's sighted scouts read "their recon".
const CAPTION_RECON := "Recon"
const CAPTION_SCOUT := "Scout"
const CAPTION_THEIR_RECON := "their recon"

# ---- zoom LOD, by hex radius: the same thresholds the band nameplate uses ------------------------------------

const LOD_FAR := 0
const LOD_MID := 1
const LOD_NEAR := 2

# ---- geometry (hex radius multiples unless noted) -----------------------------------------------------------

## The frame's half width, as a share of the hex radius, and its floor in pixels (a far-zoom hex is tiny).
const FRAME_HALF_SHARE := 0.42
const FRAME_HALF_MIN := 3.0
## The fan sits in the hex's SECONDARY SLOT system (`SecondaryMarkerRenderer.compute_slots`): it claims a slot ahead of
## every herd, food site, wonder and working (the panel's order), so a herd is never drawn on it. Below
## `MapView.ICON_MIN_DETAIL_RADIUS` the slot pass returns early and the fan stacks at the hex centre, where the band
## token draws; it is drawn over the token unless the selected band is on that hex (`band_on_top`).
## The fan step.
const FAN_STEP := Vector2(-0.12, -0.10)
const FAN_MAX_CARDS := 3
const FAN_BEHIND_TINT := Color(0.62, 0.62, 0.62, 1.0)
## The count pill's offset from the fan's top symbol, in frame half widths.
const COUNT_PILL_OFFSET := Vector2(1.5, -1.1)

# ---- inks ----------------------------------------------------------------------------------------------------

const ICON_INK := Color(0.07, 0.07, 0.09, 0.95)
const OUTLINE_INK := Color(0.05, 0.05, 0.07, 0.95)
## The fill is the people's colour made SOLID and saturated so it reads against any terrain: its saturation is
## raised to at least `FILL_MIN_SATURATION` and its value held within `FILL_VALUE_MIN`..`FILL_VALUE_MAX`.
const FILL_ALPHA := 1.0
const FILL_MIN_SATURATION := 0.72
const FILL_VALUE_MIN := 0.62
const FILL_VALUE_MAX := 0.92
## A last-known symbol's fill, and how many dashes one of its edges is cut into.
const LAST_KNOWN_FILL_ALPHA := 0.28
const DASHES_PER_EDGE := 5
## A broken frame leaves a gap in the middle of each edge: the share of the edge left drawn at each end.
const BROKEN_EDGE_KEPT_SHARE := 0.34
## The outline is a share of the frame's half width (so it thickens with zoom), never thinner than the floor.
const OUTLINE_WIDTH_SHARE := 0.11
const OUTLINE_WIDTH_MIN := 1.8
const ICON_WIDTH_SHARE := 0.07
const ICON_WIDTH_MIN := 1.5
const BAR_BACK := Color(0.0, 0.0, 0.0, 0.55)
const BAR_HEIGHT_SHARE := 0.22
const BAR_GAP := 2.0
## The outline round every strength bar, so a full bar reads on any terrain.
const BAR_OUTLINE_WIDTH := 1.0
const BAR_OUTLINE_INK := Color(0.03, 0.03, 0.05, 0.95)
const SUPPLY_DOT_SHARE := 0.22
const HEADING_LENGTH_SHARE := 1.1
const HEADING_HEAD_SHARE := 0.4
const HEADING_HEAD_ANGLE := 0.5
const HEADING_WIDTH := 1.6
const HEADING_INK := Color(0.95, 0.93, 0.85, 0.95)

# ---- text ----------------------------------------------------------------------------------------------------

const NAME_FONT_SIZE := 10
const MILITIA_FONT_SIZE := 10
const LEVEL_GAP := 3.0
const TEXT_INK := Color(0.96, 0.94, 0.88, 1.0)
const TEXT_SHADOW := Color(0.0, 0.0, 0.0, 0.7)
const TEXT_SHADOW_OFFSET := Vector2(1.0, 1.0)
const TURNS_AGO_FORMAT := "%d turns ago"
const TURNS_AGO_ONE := "1 turn ago"

# ---- the battle ring -----------------------------------------------------------------------------------------

const RING_RADIUS_SHARE := 0.92
const RING_WIDTH := 2.4
const RING_COLOR := Color(0.95, 0.35, 0.25, 1.0)
const RING_ALPHA_MIN := 0.35
const RING_ALPHA_MAX := 0.95
## Radians per second of the ring's pulse; the phase at t = 0 is the midpoint, so a frozen frame reads mid-pulse.
const RING_PULSE_RATE := 3.2
const RING_ARC_POINTS := 40

## The one symbol style: the renderer holds only the `UnitSymbolStyle` interface, so another style is another
## object here and nothing else changes.
static var style: UnitSymbolStyle = NatoSymbolStyle.new()

var _view: MapView = null
## The most warriors this client has seen each unit field, keyed by unit id (the strength bar's denominator).
var _peak: Dictionary = {}
var _specs: Array = []
var _engaged_tiles: Dictionary = {}
## Where each hex's fan was last anchored, and the hexes whose fan was drawn beneath a band token (the probes read both).
var _fan_anchors: Dictionary = {}
var _beneath_band_tiles: Array = []
var _front_marks: Dictionary = {}   # tile -> the front card's size plate rect, as last drawn (harness probe)
var _spec_tiles: Dictionary = {}   # the tiles holding a unit stack this frame
var _fan_orders: Dictionary = {}

func _init(view: MapView) -> void:
	_view = view

## Drop what was learned about the last world.
func reset() -> void:
	_peak.clear()
	_specs.clear()
	_engaged_tiles.clear()

## The specs of the last draw pass (the harness reads them).
func specs() -> Array:
	return _specs

## Whether any hex is showing the battle ring (MapView animates only then).
func has_engaged() -> bool:
	return not _engaged_tiles.is_empty()

static func lod_for_radius(radius: float) -> int:
	if radius >= MapView.BAND_NAME_PILL_MIN_RADIUS:
		return LOD_NEAR
	if radius >= MapView.ICON_MIN_DETAIL_RADIUS:
		return LOD_MID
	return LOD_FAR

# ---- the model -----------------------------------------------------------------------------------------------

## Every symbol the map shows, from the army section, the sighted list, the battles and the band positions.
## `band_tiles` maps a band id to the tile its camp (or party) stands on; `peak` is the strength denominator
## store, updated in place.
static func build_specs(army: Array, sighted: Array, battles: Array, band_tiles: Dictionary,
		peak: Dictionary, turn: int = 0, parties: Array = []) -> Array:
	var specs: Array = []
	var sighted_tiles: Dictionary = {}
	for sight_variant in sighted:
		var sight: Dictionary = sight_variant
		sighted_tiles[int(sight.get("unit", 0))] = Vector2i(int(sight.get("x", 0)), int(sight.get("y", 0)))
	for unit_variant in army:
		var unit: Dictionary = unit_variant
		var kind := String(unit.get(HudArmyVocab.UNIT_KIND_KEY, ""))
		# The people's box and a guard above Squad size have no tile; every soldier-holding unit is placed.
		if kind == HudArmyVocab.KIND_ROOT:
			continue
		var warriors := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
		if warriors <= 0:
			continue
		var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))
		var tile := Vector2i(int(unit.get("x", 0)), int(unit.get("y", 0)))
		var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
		var band := int(unit.get(HudArmyVocab.UNIT_HOME_BAND_KEY, 0))
		# A garrisoned unit is not drawn.
		if HudArmyVocab.is_garrisoned(unit):
			continue
		var spec := {
			SPEC_ID: id, SPEC_TILE: tile, SPEC_SIDE: SIDE_OWN,
			SPEC_KIND: KIND_UNIT,
			SPEC_FACTION: HudConst.PLAYER_FACTION_ID,
			SPEC_FUNCTION: style.function_of(unit),
			SPEC_MODIFIERS: style.modifiers_of(unit),
			SPEC_LEVEL: int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)),
			SPEC_NAME: String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
			SPEC_WARRIORS: warriors,
			SPEC_STRENGTH: ArmyTree.staffing_share(unit),
			SPEC_READINESS: ArmyTree.readiness([unit]),
			SPEC_COMMAND: not ArmyTree.children_of(army, id).is_empty(),
			SPEC_BROKEN: bool(unit.get("routed", false)),
			SPEC_ENGAGED: int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0,
			SPEC_OUT_OF_SUPPLY: (status == HudArmyVocab.STATUS_MARCHING or status == HudArmyVocab.STATUS_ARRIVED)
				and not bool(unit.get("in_supply", true)),
			SPEC_IN_SIGHT: true,
			SPEC_TURNS_AGO: 0,
			SPEC_MILITIA: false,
			SPEC_SCALE: 1.0,
			SPEC_BAND: band,
		}
		var target := _own_target_tile(unit, status, band, band_tiles, sighted_tiles)
		if target != tile and target.x >= 0:
			spec[SPEC_TARGET_TILE] = target
		specs.append(spec)
	for sight_variant in sighted:
		var sight: Dictionary = sight_variant
		var id := int(sight.get("unit", 0))
		var size := int(sight.get("size", 0))
		peak[id] = maxi(int(peak.get(id, 0)), size)
		var tile := Vector2i(int(sight.get("x", 0)), int(sight.get("y", 0)))
		var scouts := String(sight.get(SIGHTED_KIND_KEY, "")) == SIGHTED_KIND_SCOUTS
		var spec := {
			SPEC_ID: id, SPEC_TILE: tile, SPEC_SIDE: SIDE_OTHER, SPEC_KIND: KIND_SCOUTS if scouts else KIND_UNIT,
			SPEC_FACTION: int(sight.get("faction", 0)),
			SPEC_FUNCTION: style.resolve_function(UnitSymbolIcons.FUNCTION_RECONNAISSANCE) if scouts \
				else style.function_of(sight),
			SPEC_MODIFIERS: [] if scouts else style.modifiers_of(sight),
			SPEC_LEVEL: LEVEL_TEAM if scouts else int(sight.get("level", LEVEL_UNKNOWN)),
			SPEC_NAME: CAPTION_THEIR_RECON if scouts else String(sight.get("unit_name", "")),
			SPEC_WARRIORS: size,
			SPEC_STRENGTH: clampf(float(size) / float(maxi(int(peak[id]), 1)), 0.0, 1.0),
			SPEC_COMMAND: false, SPEC_BROKEN: false, SPEC_ENGAGED: false, SPEC_OUT_OF_SUPPLY: false,
			SPEC_IN_SIGHT: bool(sight.get("in_sight", true)),
			SPEC_TURNS_AGO: ArmyTree.turns_ago(sight, turn),
			SPEC_MILITIA: false, SPEC_SCALE: 1.0, SPEC_BAND: 0,
		}
		var prev_x := int(sight.get("prev_x", -1))
		var prev_y := int(sight.get("prev_y", -1))
		if prev_x >= 0 and prev_y >= 0 and Vector2i(prev_x, prev_y) != tile:
			# An enemy heads the way it came from: its previous tile is behind it, the next one is ahead.
			spec[SPEC_TARGET_TILE] = tile + (tile - Vector2i(prev_x, prev_y))
			spec[SPEC_HEADING] = true
		specs.append(spec)
	for party_variant in parties:
		specs.append(_party_spec(party_variant, sighted_tiles))
	return specs

## An own scout party's symbol: reconnaissance, team mark, an arrow toward the army it follows.
static func _party_spec(party: Dictionary, sighted_tiles: Dictionary) -> Dictionary:
	var pos: Array = Array(party.get("pos", []))
	var tile := Vector2i(int(pos[0]), int(pos[1])) if pos.size() == 2 else Vector2i(-1, -1)
	var spec := {
		SPEC_ID: -int(party.get("band_id", 0)), SPEC_TILE: tile, SPEC_SIDE: SIDE_OWN, SPEC_KIND: KIND_SCOUTS,
		SPEC_FACTION: HudConst.PLAYER_FACTION_ID,
		SPEC_FUNCTION: style.resolve_function(UnitSymbolIcons.FUNCTION_RECONNAISSANCE),
		SPEC_MODIFIERS: [], SPEC_LEVEL: LEVEL_TEAM,
		SPEC_NAME: CAPTION_RECON if int(party.get(PARTY_FOLLOW_KEY, 0)) > 0 else CAPTION_SCOUT,
		SPEC_WARRIORS: int(party.get("size", 0)), SPEC_STRENGTH: 1.0, SPEC_COMMAND: false, SPEC_BROKEN: false,
		SPEC_ENGAGED: false, SPEC_OUT_OF_SUPPLY: false, SPEC_IN_SIGHT: true, SPEC_TURNS_AGO: 0,
		SPEC_MILITIA: false, SPEC_SCALE: 1.0, SPEC_BAND: int(party.get("band_id", 0)),
	}
	var followed: Vector2i = sighted_tiles.get(int(party.get(PARTY_FOLLOW_KEY, 0)), Vector2i(-1, -1))
	if followed.x >= 0 and followed != tile:
		spec[SPEC_TARGET_TILE] = followed
	return spec

## The viewer's own scouting parties on the map (an expedition on none of the named missions scouts).
func _scout_parties() -> Array:
	var out: Array = []
	for unit in _view.units:
		if is_scout_party(unit):
			out.append(unit)
	return out

## Whether a `units` entry is the viewer's own scouting party -- drawn as a unit symbol, never also as a flag disc.
static func is_scout_party(unit: Dictionary) -> bool:
	if not bool(unit.get("is_expedition", false)) or not HudConst.is_player_unit(unit):
		return false
	# An army's march party is the ARMY (its unit symbol is drawn from the army section), not a scouting party: read as
	# one it drew a second, recon-marked symbol (`Ø`) whose count was the party row's own `size`.
	if HudExpeditionVocab.is_army_march_party(unit):
		return false
	var mission := String(unit.get("expedition_mission", ""))
	return not (mission == MapView.EXPEDITION_DENY_MISSION or mission == MapView.EXPEDITION_TRADE_MISSION \
		or mission == MapView.EXPEDITION_STATION_MISSION or mission == MapView.EXPEDITION_ENVOY_MISSION)

## The tiles a sighted army or recon party stands on (an army at home is not on the march and is not one).
static func sighted_symbol_tiles(sighted: Array) -> Dictionary:
	var tiles: Dictionary = {}
	for sight_variant in sighted:
		var sight: Dictionary = sight_variant
		if String(sight.get("status", "")) == HudArmyVocab.STATUS_HOME:
			continue
		tiles[Vector2i(int(sight.get("x", 0)), int(sight.get("y", 0)))] = true
	return tiles

## Where an own unit is going: a chased army's tile, a band's, or home for a unit coming back; `(-1, -1)` for none.
static func _own_target_tile(unit: Dictionary, status: String, band: int, band_tiles: Dictionary,
		sighted_tiles: Dictionary) -> Vector2i:
	var none := Vector2i(-1, -1)
	if status == HudArmyVocab.STATUS_RETURNING:
		return band_tiles.get(band, none)
	if status != HudArmyVocab.STATUS_MARCHING:
		return none
	var chased := int(unit.get(HudArmyVocab.UNIT_TARGET_UNIT_KEY, 0))
	if chased != 0:
		return sighted_tiles.get(chased, none)
	return band_tiles.get(int(unit.get(HudArmyVocab.UNIT_TARGET_BAND_KEY, 0)), none)

## Whether the camp of `band` has its militia called up in a battle (a Militia group in a battle at that camp).
static func _militia_called(battles: Array, band: int) -> bool:
	for battle_variant in battles:
		var battle: Dictionary = battle_variant
		if int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, 0)) != band or band == 0:
			continue
		for group_variant in battle.get("groups", []):
			if String((group_variant as Dictionary).get(HudBattleVocab.GROUP_KIND_KEY, "")) \
					== HudBattleVocab.GROUP_MILITIA:
				return true
	return false

# ---- the draw pass -------------------------------------------------------------------------------------------

## Build this frame's specs and answer the tiles that hold a symbol fan (`{Vector2i: true}`). Called ahead of the band pass,
## which asks `stack_over_band`; `draw_units` draws what this built.
func prepare() -> Dictionary:
	_engaged_tiles.clear()
	_fan_anchors.clear()
	_fan_orders.clear()
	_beneath_band_tiles.clear()
	_specs = build_specs(_view.army_units, _view.sighted_armies, _view.battle_rows, _band_tiles(), _peak,
		_view._current_turn, _scout_parties())
	_spec_tiles.clear()
	_front_marks.clear()
	for spec in _specs:
		_spec_tiles[spec[SPEC_TILE]] = true
	return _spec_tiles

## `beneath_bands` picks the pass: true draws only the hexes where the selected band token stays on top (before the
## band tokens are drawn), false draws every other hex (after them), so the two passes together draw each hex once.
func draw_units(radius: float, origin: Vector2, beneath_bands: bool = false) -> void:
	if _specs.is_empty():
		return
	var lod := lod_for_radius(radius)
	# Tiles whose band token draws in the middle (a foreign token under a sighted army is suppressed: see
	# `sighted_symbol_tiles`), whose pill names the hex, so a unit's own caption there is dropped.
	var occupied: Dictionary = {}
	var sighted_tiles := sighted_symbol_tiles(_view.sighted_armies)
	for unit in _view.units:
		var pos: Array = Array(unit.get("pos", []))
		if pos.size() != 2 or is_scout_party(unit) or HudExpeditionVocab.is_army_march_party(unit):
			continue
		var unit_tile := Vector2i(int(pos[0]), int(pos[1]))
		if HudConst.is_player_unit(unit) or (not sighted_tiles.has(unit_tile) and not _view._unit_hidden_by_fog(unit)):
			occupied[unit_tile] = true
	for tie in _view.remembered_bands():
		var ghost_tile := Vector2i(int(tie.get("last_seen_x", 0)), int(tie.get("last_seen_y", 0)))
		if not sighted_tiles.has(ghost_tile):
			occupied[ghost_tile] = true
	var by_tile: Dictionary = {}
	var order: Array = []
	for spec in _specs:
		var tile: Vector2i = spec[SPEC_TILE]
		if not by_tile.has(tile):
			by_tile[tile] = []
			order.append(tile)
		by_tile[tile].append(spec)
	for tile in order:
		if band_on_top(tile, radius) != beneath_bands:
			continue
		if beneath_bands:
			_beneath_band_tiles.append(tile)
		var group: Array = by_tile[tile]
		var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		for spec in group:
			if bool(spec[SPEC_ENGAGED]):
				_engaged_tiles[tile] = true
		if _engaged_tiles.has(tile):
			_draw_ring(center, radius)
		_draw_fan(group, center, tile, radius, origin, lod, occupied.has(tile))

func _draw_fan(fan: Array, center: Vector2, tile: Vector2i, radius: float, origin: Vector2, lod: int,
		has_band: bool) -> void:
	if fan.is_empty():
		return
	fan = fan_front_first(fan, front_army_key(tile))
	var anchor := fan_anchor_for(center, tile, radius)
	_fan_anchors[tile] = anchor
	_fan_orders[tile] = fan.map(func(spec): return spec_army_key(spec))
	# A camp's home-guard row sits where a unit's size plate would, so the plate clears it (see `SPEC_MARK_CEILING`).
	var row_top := INF
	if has_band:
		var row: Rect2 = _view.home_guard_row_rect(tile, center, radius)
		if row.size != Vector2.ZERO:
			row_top = row.position.y - MARK_ROW_GAP
	var shown := mini(fan.size(), FAN_MAX_CARDS)
	for i in range(shown - 1, -1, -1):
		var top := i == 0
		_draw_one(fan[i], anchor + FAN_STEP * radius * float(i), radius, origin, lod, not top, has_band, row_top)
	if fan.size() > FAN_MAX_CARDS and lod != LOD_FAR:
		var half := _half(radius, 1.0)
		_view._draw_count_pill(anchor + COUNT_PILL_OFFSET * half, "×%d" % fan.size())

## Where a hex's fan is anchored: the hex centre at every zoom. A unit claims no secondary slot.
func fan_anchor_for(center: Vector2, _tile: Vector2i, _radius: float) -> Vector2:
	return center

## The people whose cards lead the fan on `tile`: the army row MapView has lit there ("own" / "other:<faction>"), or ""
## when the lit subject is anything else or sits on another hex. Read from MapView; nothing is held here.
func front_army_key(tile: Vector2i) -> String:
	if _view.selected_army_key == "" or _view.selected_tile != tile:
		return ""
	return _view.selected_army_key

static func spec_army_key(spec: Dictionary) -> String:
	if String(spec[SPEC_SIDE]) == SIDE_OWN:
		return HudArmyVocab.OWN_ARMY_KEY
	return HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(int(spec.get(SPEC_FACTION, 0)))

## `fan` with the cards of the people `key` names moved to the front, each group keeping its order; `fan` as it is when
## `key` is empty or matches nothing.
static func fan_front_first(fan: Array, key: String) -> Array:
	if key == "":
		return fan
	var front: Array = []
	var rest: Array = []
	for spec in fan:
		(front if spec_army_key(spec) == key else rest).append(spec)
	return front + rest

## True when the band token on `tile` is drawn over the units: the band MapView has selected stands on it. Everything else
## draws the units over the token, at every zoom (the stack and the token share the hex centre).
func band_on_top(tile: Vector2i, _radius: float) -> bool:
	if _view.selected_unit_id < 0:
		return false
	for unit in _view.units:
		if int(unit.get("entity", -1)) != _view.selected_unit_id:
			continue
		var pos: Array = Array(unit.get("pos", []))
		return pos.size() == 2 and Vector2i(int(pos[0]), int(pos[1])) == tile
	return false

## True when `tile` holds a unit stack that draws over the hex's band token (a unit there and the selected band not on it).
func stack_over_band(tile: Vector2i, radius: float) -> bool:
	return _spec_tiles.has(tile) and not band_on_top(tile, radius)

## The size plate of `tile`'s front card, as last drawn (`Rect2()` when none drew).
func front_mark_rect(tile: Vector2i) -> Rect2:
	return _front_marks.get(tile, Rect2())

func fan_anchor(tile: Vector2i) -> Variant:
	return _fan_anchors.get(tile, null)

## The people keys of a hex's fan, front card first, as last drawn.
func fan_order(tile: Vector2i) -> Array:
	return Array(_fan_orders.get(tile, []))

func beneath_band_tiles() -> Array:
	return _beneath_band_tiles.duplicate()

func _draw_one(spec: Dictionary, at: Vector2, radius: float, origin: Vector2, lod: int, behind: bool,
		on_band_hex: bool = false, mark_ceiling: float = INF) -> void:
	var heading := Vector2.ZERO
	if spec.has(SPEC_TARGET_TILE):
		var target: Vector2i = spec[SPEC_TARGET_TILE]
		var from: Vector2i = spec[SPEC_TILE]
		var delta: Vector2 = _view._hex_center_wrapped(target.x, target.y, radius, origin) \
			- _view._hex_center_wrapped(from.x, from.y, radius, origin)
		if delta.length() > 0.0:
			heading = delta.normalized()
	var draw_spec := spec.duplicate()
	draw_spec[SPEC_HEADING] = heading
	# Only the front card of a fan carries a caption: a card behind it would print its name over the front one's.
	if on_band_hex or behind:
		draw_spec[SPEC_QUIET] = true
	if mark_ceiling < INF:
		draw_spec[SPEC_MARK_CEILING] = mark_ceiling
	var tint := FAN_BEHIND_TINT if behind else Color.WHITE
	var half := _half(radius, float(spec[SPEC_SCALE]))
	draw_symbol(_view, draw_spec, at, half, lod, tint)
	if not behind and lod >= LOD_MID:
		_front_marks[spec[SPEC_TILE]] = mark_rect(draw_spec, at, half)

static func _half(radius: float, scale: float) -> float:
	return maxf(radius * FRAME_HALF_SHARE, FRAME_HALF_MIN) * scale

func _band_tiles() -> Dictionary:
	var tiles: Dictionary = {}
	for unit in _view.units:
		var pos: Array = Array(unit.get("pos", []))
		if pos.size() == 2:
			tiles[int(unit.get("band_id", 0))] = Vector2i(int(pos[0]), int(pos[1]))
	for tie in _view.remembered_bands():
		var subject := int(tie.get("subject_band_id", 0))
		if not tiles.has(subject):
			tiles[subject] = Vector2i(int(tie.get("last_seen_x", 0)), int(tie.get("last_seen_y", 0)))
	return tiles

func _draw_ring(center: Vector2, radius: float) -> void:
	var pulse := 0.5 + 0.5 * sin(_view._symbol_time * RING_PULSE_RATE)
	var ring := RING_COLOR
	ring.a = lerpf(RING_ALPHA_MIN, RING_ALPHA_MAX, pulse)
	_view.draw_arc(center, radius * RING_RADIUS_SHARE, 0.0, TAU, RING_ARC_POINTS, ring, RING_WIDTH)

# ---- one symbol ----------------------------------------------------------------------------------------------

## Draw one symbol centred at `at` with frame half-width `half`, at zoom `lod`. Static so the legend frame can
## draw the same specs the map does.
static func draw_symbol(canvas: CanvasItem, spec: Dictionary, at: Vector2, half: float, lod: int,
		tint: Color = Color.WHITE) -> void:
	var other := String(spec[SPEC_SIDE]) == SIDE_OTHER
	var in_sight := bool(spec.get(SPEC_IN_SIGHT, true))
	var base := MapView.faction_color(spec.get(SPEC_FACTION, 0), MapView.BAND_FACTION_FALLBACK_COLOR)
	var fill := Color.from_hsv(base.h, maxf(base.s, FILL_MIN_SATURATION), clampf(base.v, FILL_VALUE_MIN, FILL_VALUE_MAX))
	fill.a = FILL_ALPHA if in_sight else LAST_KNOWN_FILL_ALPHA
	fill *= tint
	var outline := OUTLINE_INK
	var outline_width := maxf(half * OUTLINE_WIDTH_SHARE, OUTLINE_WIDTH_MIN)
	var icon_width := maxf(half * ICON_WIDTH_SHARE, ICON_WIDTH_MIN)
	var points := style.frame_points(at, half, other)
	canvas.draw_colored_polygon(points, fill)
	var mode := EDGES_SOLID
	if bool(spec.get(SPEC_BROKEN, false)):
		mode = EDGES_BROKEN
	elif not in_sight:
		mode = EDGES_DASHED
	_draw_edges(canvas, points, outline, outline_width, mode)
	var reach := style.frame_half_height(half, other)
	var frame_bottom := at.y + reach
	var frame_top := at.y - reach
	if lod >= LOD_MID:
		var box := style.icon_box(at, half, other)
		style.draw_icon(canvas, String(spec.get(SPEC_FUNCTION, "")), box, ICON_INK, icon_width)
		var frame := Rect2(at.x - half, frame_top, half * 2.0, reach * 2.0)
		var modifiers: Array = Array(spec.get(SPEC_MODIFIERS, []))
		if bool(spec.get(SPEC_COMMAND, false)) and not modifiers.has(UnitSymbolIcons.MODIFIER_HEADQUARTERS):
			modifiers = modifiers + [UnitSymbolIcons.MODIFIER_HEADQUARTERS]
		for modifier in modifiers:
			style.draw_modifier(canvas, String(modifier), box, frame, ICON_INK, icon_width, other)
		var level := int(spec.get(SPEC_LEVEL, LEVEL_UNKNOWN))
		if level != LEVEL_UNKNOWN:
			var mark := TEAM_MARK_TEXT if level == LEVEL_TEAM else style.level_text(level)
			# The mark rides on the shared plate, clear of the out-of-supply dot that sits on the frame's top corner.
			PlatedMark.draw_above(canvas, Vector2(at.x, mark_bottom(spec, at, half)), mark)
		_draw_strength_bar(canvas, at, half, frame_bottom, float(spec.get(SPEC_STRENGTH, 1.0)),
			ArmyTree.readiness_color(int(spec.get(SPEC_READINESS, NO_READINESS))), tint)
		if bool(spec.get(SPEC_OUT_OF_SUPPLY, false)):
			canvas.draw_circle(Vector2(at.x + half, frame_top), half * SUPPLY_DOT_SHARE, HudStyle.WARN)
	if lod >= LOD_NEAR:
		var caption := String(spec.get(SPEC_NAME, ""))
		if not in_sight:
			var ago := int(spec.get(SPEC_TURNS_AGO, 0))
			caption = (TURNS_AGO_ONE if ago == 1 else TURNS_AGO_FORMAT % ago)
		if caption != "" and not bool(spec.get(SPEC_QUIET, false)):
			var bar := half * BAR_HEIGHT_SHARE
			_text(canvas, caption, Vector2(at.x, frame_bottom + BAR_GAP + bar + NAME_FONT_SIZE),
				NAME_FONT_SIZE, HORIZONTAL_ALIGNMENT_CENTER)
	var heading: Variant = spec.get(SPEC_HEADING, Vector2.ZERO)
	if heading is Vector2 and (heading as Vector2) != Vector2.ZERO:
		_draw_heading(canvas, at, half, heading as Vector2)

## The y the size mark's plate sits on (its bottom edge): above the frame and the out-of-supply dot on its corner, and no lower
## than the spec's `SPEC_MARK_CEILING`.
static func mark_bottom(spec: Dictionary, at: Vector2, half: float) -> float:
	var other := String(spec.get(SPEC_SIDE, SIDE_OWN)) == SIDE_OTHER
	var frame_top := at.y - style.frame_half_height(half, other)
	var bottom := frame_top - LEVEL_GAP - half * SUPPLY_DOT_SHARE
	return minf(bottom, float(spec.get(SPEC_MARK_CEILING, bottom)))

## The inked rect of the size plate a spec draws at `at` (`Rect2()` when it draws none).
static func mark_rect(spec: Dictionary, at: Vector2, half: float) -> Rect2:
	var level := int(spec.get(SPEC_LEVEL, LEVEL_UNKNOWN))
	if level == LEVEL_UNKNOWN:
		return Rect2()
	var mark := TEAM_MARK_TEXT if level == LEVEL_TEAM else style.level_text(level)
	return PlatedMark.plate_rect(Vector2(at.x, mark_bottom(spec, at, half)), mark, false)

const EDGES_SOLID := 0
const EDGES_BROKEN := 1
const EDGES_DASHED := 2

static func _draw_edges(canvas: CanvasItem, points: PackedVector2Array, color: Color, width: float,
		mode: int) -> void:
	for i in range(points.size()):
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		match mode:
			EDGES_SOLID:
				canvas.draw_line(a, b, color, width)
			EDGES_BROKEN:
				canvas.draw_line(a, a.lerp(b, BROKEN_EDGE_KEPT_SHARE), color, width)
				canvas.draw_line(a.lerp(b, 1.0 - BROKEN_EDGE_KEPT_SHARE), b, color, width)
			_:
				var step := 1.0 / float(DASHES_PER_EDGE * 2 - 1)
				for d in range(0, DASHES_PER_EDGE * 2 - 1, 2):
					canvas.draw_line(a.lerp(b, step * d), a.lerp(b, step * (d + 1)), color, width)

static func _draw_strength_bar(canvas: CanvasItem, at: Vector2, half: float, frame_bottom: float,
		strength: float, color: Color, tint: Color) -> void:
	var height := maxf(half * BAR_HEIGHT_SHARE, 2.0)
	var back := Rect2(at.x - half, frame_bottom + BAR_GAP, half * 2.0, height)
	canvas.draw_rect(back, BAR_BACK * tint)
	canvas.draw_rect(Rect2(back.position, Vector2(back.size.x * clampf(strength, 0.0, 1.0), height)), color * tint)
	# A thin dark outline so a full bar reads on any terrain.
	canvas.draw_rect(back, BAR_OUTLINE_INK * tint, false, BAR_OUTLINE_WIDTH)

static func _draw_heading(canvas: CanvasItem, at: Vector2, half: float, direction: Vector2) -> void:
	var start := at + direction * half * 1.2
	var tip := start + direction * half * HEADING_LENGTH_SHARE
	canvas.draw_line(start, tip, HEADING_INK, HEADING_WIDTH)
	var head := half * HEADING_HEAD_SHARE
	canvas.draw_line(tip, tip - direction.rotated(HEADING_HEAD_ANGLE) * head, HEADING_INK, HEADING_WIDTH)
	canvas.draw_line(tip, tip - direction.rotated(-HEADING_HEAD_ANGLE) * head, HEADING_INK, HEADING_WIDTH)

static func _text(canvas: CanvasItem, text: String, at: Vector2, size: int, align: int,
		color: Color = TEXT_INK) -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null or text == "":
		return
	var origin := at
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		origin.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		origin.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	canvas.draw_string(font, origin + TEXT_SHADOW_OFFSET, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, TEXT_SHADOW)
	canvas.draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
