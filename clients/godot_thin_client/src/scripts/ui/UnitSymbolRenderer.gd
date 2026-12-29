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
## `ArmyTree.readiness_tier`: green Fresh, amber Worn, red Battered). **A SIGHTED ARMY'S BAR** is its size against the most this
## client has seen it field (`_peak`), in a neutral ink, because its wants and weapons are not known; a unit that has taken
## casualties shows a
## shortening bar. Morale reads on the order of battle and the battle panel, where it means something: out of
## a battle it is always full.
##
## States: engaged -> the hex's units sit inside a pulsing ring; routed -> a broken frame; out of supply -> an
## amber dot; everything on one hex (units and a camp) is one DECK of cards with a count badge. Zoom LOD: far = the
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
## An own scout party's map entity: the re-click ring selects it as a unit, and it then leads its hex's deck.
const SPEC_ENTITY := "entity"
## Set by the deck on the spec it hands `draw_symbol`: the frame and icon only, because the card draws the bar, the plate,
## the caption and the heading itself.
const SPEC_DECK := "deck"
## `false` draws the size mark BARE (plain text above the frame, no pill) -- the order of battle's treatment, on its dark
## panel. Absent (or `true`) keeps the map's plated mark, whose pill is there for legibility over terrain (#984).
const SPEC_PLATED := "plated"
## An own unit's Readiness tier (`ArmyTree.readiness_tier`, from the sim's `readiness`); absent (or `NO_READINESS`) on a symbol that states none, whose bar is neutral.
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
const SIGHTED_KIND_HEADQUARTERS := "headquarters"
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
## **THE DECK** (everything on a hex that holds a unit draws as ONE deck of same-size cards at the hex centre). A card is a
## rounded rectangle on the dark panel fill with a border in its faction colour and a soft shadow; sizes are shares of the hex radius.
## The unit symbol inside is `CARD_SYMBOL_FIT` of the room the card leaves it (today's symbol at near zoom is 0.84 radii wide; the
## card gives it up to 0.84 and the height fits it), the readiness bar rides inside along the bottom.
const CARD_WIDTH_SHARE := 0.60
const CARD_HEIGHT_SHARE := 0.46
const CARD_CORNER_SHARE := 0.08
const CARD_BORDER_SHARE := 0.025
const CARD_BORDER_MIN := 1.5
const CARD_SHADOW_ALPHA := 0.55
const CARD_SHADOW_OFFSET_SHARE := 0.04
## Inner padding as a share of the card height; the bar's height as a share of it; the bar's side inset in paddings.
const CARD_PAD_SHARE := 0.08
const CARD_BAR_HEIGHT_SHARE := 0.11
const CARD_BAR_INSET_PADS := 1.5
## The camp's art fills this share of the card height.
const CARD_ART_SHARE := 0.8
## Each further card is offset up and right by this share of the card width; at most `DECK_MAX_BACK` of them draw, darkened.
const CARD_BACK_STEP_SHARE := 0.16
const DECK_MAX_BACK := 2
## **WHERE UNITS STAND.** A deck and a lone unit's symbol share one anchor: the hex centre dropped by this share of the radius,
## into the empty lower half (the corner secondaries and their work tags own the upper half). The camp's name pill hangs under it.
const DECK_DROP_SHARE := 0.10
## A lone unit (no camp, nobody else on its hex) is drawn as the plain symbol, no card: its frame's half width as a share of the
## radius (the symbol is 0.60 radii wide, a card's width), floored by `FRAME_HALF_MIN`.
const LONE_HALF_SHARE := 0.30
const CARD_BACK_TINT := Color(0.72, 0.72, 0.72, 1.0)
## The count badge: a dark disc with a light rim on the FRONT card's bottom-left corner (the one corner no back card covers, and clear of the corner secondaries, the food dot and the work tag).
const BADGE_DIAMETER_SHARE := 0.30
## At detail zoom (radius >= `ICON_MIN_DETAIL_RADIUS`) the disc never drops below this, so the count stays legible.
const BADGE_DIAMETER_MIN := 16.0
## Below detail zoom the disc scales with the card instead -- floored here so it stays a visible dot, and capped at the
## card's height so it is never bigger than the card it counts.
const BADGE_FAR_DIAMETER_MIN := 5.0
## The count is printed only when the disc is at least this wide; a narrower one is a plain dot.
const BADGE_TEXT_MIN_DIAMETER := 11.0
const BADGE_RIM_WIDTH := 1.5
const BADGE_TEXT_SHARE := 0.62
const BADGE_EMBOLDEN := 0.8
## The plate above the deck sits this far over the farthest card's top edge; a caption under it this far below.
const PLATE_GAP := 1.0
const CAPTION_GAP := 2.0
## The deck item kinds and the probes' key for the camp.
const DECK_CAMP_KEY := "camp"
const DECK_PLATE_NONE := "none"
const DECK_PLATE_MARK := "mark"
const DECK_PLATE_GUARD := "guard"

# ---- inks ----------------------------------------------------------------------------------------------------

const ICON_INK := Color(0.07, 0.07, 0.09, 0.95)
const OUTLINE_INK := Color(0.05, 0.05, 0.07, 0.95)
## Floor on a corner's mitre cosine, so a needle-sharp corner cannot throw its mitre point off to infinity.
const MITRE_MIN_COS := 0.2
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
## A BARE size mark (`SPEC_PLATED` false): its font size and its gap above the frame's top edge.
const BARE_MARK_FONT_SIZE := 11
const BARE_MARK_GAP := 2.0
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
## The tiles holding a unit this frame (each draws as a deck), and what each deck last drew (harness probe: `deck_info`).
var _spec_tiles: Dictionary = {}
var _decks: Dictionary = {}
## What each lone unit's symbol last drew, by tile (harness probe: `lone_info`).
var _lones: Dictionary = {}
var _card_box: StyleBoxFlat = StyleBoxFlat.new()
var _badge_font: FontVariation = null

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
		# **A HEADQUARTERS IS DRAWN AS ITS OWN PEOPLE WHERE IT STANDS**; one standing in a camp is part of the camp.
		var hq := ArmyLeadership.has_hq(unit)
		var warriors := int(unit.get("hq_people" if hq else HudArmyVocab.UNIT_WARRIORS_KEY, 0))
		if warriors <= 0:
			continue
		var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))
		var tile := ArmyLeadership.hex_of(unit) if hq \
			else Vector2i(int(unit.get("x", 0)), int(unit.get("y", 0)))
		var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
		var band := int(unit.get(HudArmyVocab.UNIT_HOME_BAND_KEY, 0))
		# A garrisoned unit is not drawn -- unless it is walking to a new station (#983): it defends no camp on the way, so
		# it is a unit in the field, drawn on the tile it has reached (a container leaves the walk keys 0, so its leaves draw).
		if hq:
			if int(unit.get("hq_turns_left", 0)) <= 0 and band_tiles.values().has(tile):
				continue
		elif HudArmyVocab.is_garrisoned(unit) and not ArmyStation.is_walking(unit):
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
			SPEC_READINESS: ArmyTree.readiness_tier([unit]),
			SPEC_COMMAND: hq or not ArmyTree.children_of(army, id).is_empty(),
			SPEC_BROKEN: bool(unit.get("routed", false)),
			SPEC_ENGAGED: int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0,
			SPEC_OUT_OF_SUPPLY: (status == HudArmyVocab.STATUS_MARCHING or status == HudArmyVocab.STATUS_ARRIVED or status == HudArmyVocab.STATUS_HOLDING)
				and not bool(unit.get("in_supply", true)),
			SPEC_IN_SIGHT: true,
			SPEC_TURNS_AGO: 0,
			SPEC_MILITIA: false,
			SPEC_SCALE: 1.0,
			SPEC_BAND: band,
		}
		var target := _own_target_tile(unit, status, band, band_tiles, sighted_tiles)
		if hq:
			spec[SPEC_STRENGTH] = clampf(float(warriors) / float(maxi(int(unit.get("hq_want", warriors)), 1)), 0.0, 1.0)
			if int(unit.get("hq_turns_left", 0)) > 0:
				target = Vector2i(int(unit.get("hq_goal_x", tile.x)), int(unit.get("hq_goal_y", tile.y)))
		if target != tile and target.x >= 0:
			spec[SPEC_TARGET_TILE] = target
		specs.append(spec)
	for sight_variant in sighted:
		var sight: Dictionary = sight_variant
		var id := int(sight.get("unit", 0))
		peak[id] = maxi(int(peak.get(id, 0)), HudArmyVocab.sighted_low(sight))
		specs.append(sighted_spec(sight, turn, int(peak[id])))
	for party_variant in parties:
		specs.append(_party_spec(party_variant, sighted_tiles))
	return specs

## One sighted army's symbol spec (the map's, and the enemy-army card's header): their colour, the diamond, the level
## mark. `peak` is the biggest LOW bound seen of it, the strength bar's denominator: the low bound only drops when
## soldiers are lost, whereas the high bound narrows toward the truth as certainty rises (not a loss).
static func sighted_spec(sight: Dictionary, turn: int, peak: int) -> Dictionary:
	var id := int(sight.get("unit", 0))
	var size := HudArmyVocab.sighted_high(sight)
	var floor_size := HudArmyVocab.sighted_low(sight)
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
		SPEC_STRENGTH: clampf(float(floor_size) / float(maxi(peak, 1)), 0.0, 1.0),
		SPEC_COMMAND: String(sight.get(SIGHTED_KIND_KEY, "")) == SIGHTED_KIND_HEADQUARTERS, SPEC_BROKEN: false,
		SPEC_ENGAGED: false, SPEC_OUT_OF_SUPPLY: false,
		SPEC_IN_SIGHT: bool(sight.get("in_sight", true)),
		SPEC_TURNS_AGO: ArmyTree.turns_ago(sight, turn),
		SPEC_MILITIA: false, SPEC_SCALE: 1.0, SPEC_BAND: 0,
	}
	var prev_x := int(sight.get("prev_x", -1))
	var prev_y := int(sight.get("prev_y", -1))
	# An assembling army stands in its camp: it has no heading, so no arrow.
	if not HudArmyVocab.is_assembling(sight) and prev_x >= 0 and prev_y >= 0 \
			and Vector2i(prev_x, prev_y) != tile:
		# An enemy heads the way it came from: its previous tile is behind it, the next one is ahead.
		spec[SPEC_TARGET_TILE] = tile + (tile - Vector2i(prev_x, prev_y))
		spec[SPEC_HEADING] = true
	return spec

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
		SPEC_ENTITY: int(party.get("entity", -1)),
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
	# A unit walking to a new station heads for that band's tile.
	if ArmyStation.is_walking(unit):
		return band_tiles.get(int(unit.get(HudArmyVocab.UNIT_WALKING_TO_KEY, 0)), none)
	if status == HudArmyVocab.STATUS_RETURNING:
		return band_tiles.get(band, none)
	# A unit gathering at its muster hex heads for that hex until the group sets off.
	if status == HudMusterVocab.STATUS_MUSTERING and bool(unit.get(HudMusterVocab.UNIT_HAS_KEY, false)):
		return Vector2i(int(unit.get(HudMusterVocab.UNIT_X_KEY, 0)), int(unit.get(HudMusterVocab.UNIT_Y_KEY, 0)))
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

## Build this frame's specs and answer the tiles that hold a deck (`{Vector2i: true}`). Called ahead of the band pass, which
## asks `has_deck`; `draw_units` draws what this built.
func prepare() -> Dictionary:
	_engaged_tiles.clear()
	_decks.clear()
	_lones.clear()
	_specs = build_specs(_view.army_units, _view.sighted_armies, _view.battle_rows, _band_tiles(), _peak,
		_view._current_turn, _scout_parties())
	_spec_tiles.clear()
	for spec in _specs:
		_spec_tiles[spec[SPEC_TILE]] = int(_spec_tiles.get(spec[SPEC_TILE], 0)) + 1
	return _spec_tiles

## Whether `tile` draws as a deck: it holds two or more items, the units and the camp together. A lone unit is its plain symbol
## and a lone camp is its token; neither is a card. Valid once the band pass has grouped this frame's camps.
func has_deck(tile: Vector2i) -> bool:
	var units := int(_spec_tiles.get(tile, 0))
	if units == 0:
		return false
	return units >= 2 or not _view.camp_on_tile(tile).is_empty()

## Where a deck or a lone symbol stands on a hex whose centre is `center`.
static func anchor_of(center: Vector2, radius: float) -> Vector2:
	return center + Vector2(0.0, radius * DECK_DROP_SHARE)

## How far below the hex centre a deck of `count` cards reaches (the shadow included): where a camp's name pill hangs.
static func deck_bottom_extent(radius: float, count: int) -> float:
	var width := radius * CARD_WIDTH_SHARE
	var behind := mini(count - 1, DECK_MAX_BACK)
	var foot := width * CARD_SHADOW_OFFSET_SHARE
	if count > 1:
		# The count badge sits on the front card's bottom-left corner, so it hangs half its diameter below the card.
		foot = maxf(foot, badge_diameter(width, radius * CARD_HEIGHT_SHARE, radius) * 0.5)
	return radius * DECK_DROP_SHARE + radius * CARD_HEIGHT_SHARE * 0.5 + width * CARD_BACK_STEP_SHARE * float(behind) * 0.5 + foot

## How much lower than a bare token's foot the deck's foot is on `tile` (0 when it draws no deck): the camp's pill drops by it.
func deck_drop(tile: Vector2i, radius: float, token_radius: float) -> float:
	if not has_deck(tile):
		return 0.0
	var count := 1
	for spec in _specs:
		if spec[SPEC_TILE] == tile:
			count += 1
	return maxf(deck_bottom_extent(radius, count) - token_radius, 0.0)

## Draw every deck, once, over the band tokens and the secondary markers.
func draw_units(radius: float, origin: Vector2) -> void:
	if _specs.is_empty():
		return
	var lod := lod_for_radius(radius)
	var by_tile: Dictionary = {}
	var order: Array = []
	for spec in _specs:
		var tile: Vector2i = spec[SPEC_TILE]
		if not by_tile.has(tile):
			by_tile[tile] = []
			order.append(tile)
		by_tile[tile].append(spec)
	for tile in order:
		var group: Array = by_tile[tile]
		var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		for spec in group:
			if bool(spec[SPEC_ENGAGED]):
				_engaged_tiles[tile] = true
		if _engaged_tiles.has(tile):
			_draw_ring(center, radius)
		if has_deck(tile):
			_draw_deck(group, anchor_of(center, radius), tile, radius, origin, lod)
		else:
			_draw_lone(group[0], anchor_of(center, radius), tile, radius, origin, lod)

## A hex with exactly one unit and no camp: that unit's plain symbol (frame, readiness bar under it, size plate above, caption
## below) at the deck anchor, with its heading arrow from the symbol's centre.
func _draw_lone(spec: Dictionary, at: Vector2, tile: Vector2i, radius: float, origin: Vector2, lod: int) -> void:
	var half := maxf(radius * LONE_HALF_SHARE, FRAME_HALF_MIN) * float(spec[SPEC_SCALE])
	var plain := spec.duplicate()
	plain.erase(SPEC_DECK)
	draw_symbol(_view, plain, at, half, lod)
	_draw_deck_heading(spec, at, radius, origin)
	var level := int(spec.get(SPEC_LEVEL, LEVEL_UNKNOWN))
	var info := {"center": at, "half": half, "plate": Rect2(), "bar": Rect2(), "caption": "", "spec_id": int(spec[SPEC_ID])}
	if lod >= LOD_MID and level != LEVEL_UNKNOWN:
		var mark := TEAM_MARK_TEXT if level == LEVEL_TEAM else style.level_text(level)
		info["plate"] = PlatedMark.plate_rect(Vector2(at.x, mark_bottom(spec, at, half, mark)), mark, false)
	if lod >= LOD_MID:
		var frame_bottom := at.y + style.frame_half_height(half, String(spec[SPEC_SIDE]) == SIDE_OTHER)
		info["bar"] = Rect2(at.x - half, frame_bottom + BAR_GAP, half * 2.0, maxf(half * BAR_HEIGHT_SHARE, 2.0))
	if lod >= LOD_NEAR:
		var caption := String(spec.get(SPEC_NAME, ""))
		if not bool(spec.get(SPEC_IN_SIGHT, true)):
			var ago := int(spec.get(SPEC_TURNS_AGO, 0))
			caption = TURNS_AGO_ONE if ago == 1 else TURNS_AGO_FORMAT % ago
		info["caption"] = caption
	_lones[tile] = info

## What a lone unit's symbol last drew on `tile`: `{center, half, plate, bar, caption, spec_id}`; `{}` when `tile` drew none.
func lone_info(tile: Vector2i) -> Dictionary:
	return _lones.get(tile, {})

## The deck's items in ring order: the camp (when a band's camp stands here), then my units, then the sighted ones.
func _deck_items(specs: Array, camp: Dictionary) -> Array:
	var items: Array = []
	if not camp.is_empty():
		items.append({"kind": DECK_CAMP_KEY, "camp": camp, "key": DECK_CAMP_KEY})
	for side in [SIDE_OWN, SIDE_OTHER]:
		for spec in specs:
			if String(spec[SPEC_SIDE]) == side:
				items.append({"kind": KIND_UNIT, "spec": spec,
					"key": "%s:%s:%d" % [side, str(spec.get(SPEC_FACTION, 0)), int(spec[SPEC_ID])]})
	return items

## The index in `items` of the card that leads: the selected band's camp or the selected own scout party, else the first unit of the lit army row's people
## (when that row is on this hex), else the first unit (or the camp when no unit is here).
func _deck_top_index(items: Array, tile: Vector2i) -> int:
	var armed := front_army_key(tile)
	for i in range(items.size()):
		var item: Dictionary = items[i]
		if item["kind"] == DECK_CAMP_KEY:
			if int((item["camp"] as Dictionary).get("entity", -1)) == _view.selected_unit_id:
				return i
		elif _view.selected_unit_id >= 0 and int((item["spec"] as Dictionary).get(SPEC_ENTITY, -1)) == _view.selected_unit_id:
			return i
		elif armed != "" and spec_army_key(item["spec"]) == armed:
			return i
	for i in range(items.size()):
		if (items[i] as Dictionary)["kind"] == KIND_UNIT:
			return i
	return 0

## `items` as a rotation that starts at `top`: the top card, then the ones after it in ring order, wrapping.
static func deck_rotation(items: Array, top: int) -> Array:
	var out: Array = []
	for step in range(items.size()):
		out.append(items[(top + step) % items.size()])
	return out

func _draw_deck(specs: Array, center: Vector2, tile: Vector2i, radius: float, origin: Vector2, lod: int) -> void:
	var camp: Dictionary = _view.camp_on_tile(tile)
	var items := _deck_items(specs, camp)
	var order := deck_rotation(items, _deck_top_index(items, tile))
	var shown := mini(order.size(), 1 + DECK_MAX_BACK)
	var width := radius * CARD_WIDTH_SHARE
	var height := radius * CARD_HEIGHT_SHARE
	var step := width * CARD_BACK_STEP_SHARE
	var behind := shown - 1
	# The whole deck is shifted down-left by half the total offset, so it stays centred on the hex.
	var top_center := center + Vector2(-step * behind * 0.5, step * behind * 0.5)
	var card_centers: Array = []
	for i in range(shown):
		card_centers.append(top_center + Vector2(step, -step) * float(i))
	for i in range(shown - 1, -1, -1):
		_draw_card(order[i], card_centers[i], width, height, lod, i > 0, radius)
	var farthest: Vector2 = card_centers[shown - 1]
	var info := {"count": items.size(), "shown": shown, "back_cards": behind, "center": center,
		"order": order.map(func(item): return item["key"]), "top": (order[0] as Dictionary)["key"],
		"card_rects": card_centers.map(func(c): return Rect2(c - Vector2(width, height) * 0.5, Vector2(width, height))),
		"badge": Rect2(), "plate": Rect2(), "plate_kind": DECK_PLATE_NONE, "plate_text": ""}
	for i in range(mini(shown, 1 + DECK_MAX_BACK)):
		var item: Dictionary = order[i]
		if item["kind"] == KIND_UNIT:
			_draw_deck_heading(item["spec"], center, radius, origin)
	var top: Dictionary = order[0]
	if lod >= LOD_MID:
		var plate_bottom := Vector2(center.x, (farthest.y - height * 0.5) - PLATE_GAP)
		if top["kind"] == KIND_UNIT:
			var spec: Dictionary = top["spec"]
			var level := int(spec.get(SPEC_LEVEL, LEVEL_UNKNOWN))
			if level != LEVEL_UNKNOWN:
				var mark := TEAM_MARK_TEXT if level == LEVEL_TEAM else style.level_text(level)
				info["plate"] = PlatedMark.draw_above(_view, plate_bottom, mark)
				info["plate_kind"] = DECK_PLATE_MARK
				info["plate_text"] = mark
		else:
			var guard: Dictionary = _view.camp_home_guard(camp)
			if not guard.is_empty():
				var mark := ArmyTree.level_mark(int(guard["level"]))
				info["plate"] = PlatedMark.draw_above(_view, plate_bottom, mark, ArmyTree.readiness_color(int(guard["readiness"])))
				info["plate_kind"] = DECK_PLATE_GUARD
				info["plate_text"] = mark
		# With no camp the top unit's caption hangs under the deck, as a unit's caption always did.
		if lod >= LOD_NEAR and camp.is_empty() and top["kind"] == KIND_UNIT:
			var spec: Dictionary = top["spec"]
			var caption := String(spec.get(SPEC_NAME, ""))
			if not bool(spec.get(SPEC_IN_SIGHT, true)):
				var ago := int(spec.get(SPEC_TURNS_AGO, 0))
				caption = TURNS_AGO_ONE if ago == 1 else TURNS_AGO_FORMAT % ago
			if caption != "":
				_text(_view, caption, Vector2(top_center.x, top_center.y + height * 0.5 + CAPTION_GAP + NAME_FONT_SIZE),
					NAME_FONT_SIZE, HORIZONTAL_ALIGNMENT_CENTER)
	if items.size() > 1:
		info["badge"] = _draw_badge(Vector2(top_center.x - width * 0.5, top_center.y + height * 0.5), width, height, items.size(), radius)
	_decks[tile] = info

## One card of the deck: shadow, dark body, faction-colour border, then its contents. A card behind the top one is darkened.
func _draw_card(item: Dictionary, at: Vector2, width: float, height: float, lod: int, behind: bool, radius: float) -> void:
	var tint := CARD_BACK_TINT if behind else Color.WHITE
	var rect := Rect2(at - Vector2(width, height) * 0.5, Vector2(width, height))
	var faction: Variant = ((item["camp"] as Dictionary).get("faction", "")) if item["kind"] == DECK_CAMP_KEY \
		else (item["spec"] as Dictionary).get(SPEC_FACTION, 0)
	var border_color := MapView.faction_color(faction, MapView.BAND_FACTION_FALLBACK_COLOR)
	var corner := int(ceilf(width * CARD_CORNER_SHARE))
	var border := maxf(width * CARD_BORDER_SHARE, CARD_BORDER_MIN)
	_card_box.anti_aliasing = true
	_card_box.set_corner_radius_all(corner)
	_card_box.set_border_width_all(0)
	_card_box.bg_color = Color(0.0, 0.0, 0.0, CARD_SHADOW_ALPHA)
	_view.draw_style_box(_card_box, Rect2(rect.position + Vector2(0.0, width * CARD_SHADOW_OFFSET_SHARE), rect.size))
	_card_box.bg_color = HudStyle.PANEL_SOLID * tint
	_card_box.set_border_width_all(int(ceilf(border)))
	_card_box.border_color = border_color * tint
	_view.draw_style_box(_card_box, rect)
	var pad := height * CARD_PAD_SHARE
	if item["kind"] == DECK_CAMP_KEY:
		_view.draw_camp_art(item["camp"], at, height * CARD_ART_SHARE, behind)
		return
	var spec: Dictionary = (item["spec"] as Dictionary).duplicate()
	spec[SPEC_DECK] = true
	var other := String(spec[SPEC_SIDE]) == SIDE_OTHER
	var reach_per_half := style.frame_half_height(1.0, other)
	var bar_height := maxf(height * CARD_BAR_HEIGHT_SHARE, 2.0)
	var with_bar := lod >= LOD_MID
	var room_height := height - pad * 2.0 - ((bar_height + pad * 0.5) if with_bar else 0.0)
	var half := minf(width * 0.5 - pad, room_height * 0.5 / reach_per_half)
	var symbol_at := Vector2(at.x, rect.position.y + pad + room_height * 0.5)
	draw_symbol(_view, spec, symbol_at, half, lod, tint)
	if with_bar:
		var inset := pad * CARD_BAR_INSET_PADS
		var back := Rect2(rect.position.x + inset, rect.end.y - pad - bar_height, width - inset * 2.0, bar_height)
		_view.draw_rect(back, BAR_BACK * tint)
		var fill := ArmyTree.readiness_color(int(spec.get(SPEC_READINESS, NO_READINESS)))
		_view.draw_rect(Rect2(back.position, Vector2(back.size.x * clampf(float(spec.get(SPEC_STRENGTH, 1.0)), 0.0, 1.0), bar_height)),
			fill * tint)
		_view.draw_rect(back, BAR_OUTLINE_INK * tint, false, BAR_OUTLINE_WIDTH)
		if bool(spec.get(SPEC_OUT_OF_SUPPLY, false)):
			_view.draw_circle(Vector2(rect.end.x - pad, rect.position.y + pad), height * SUPPLY_DOT_SHARE * 0.5, HudStyle.WARN)

## The heading arrow of an own or sighted unit, from the deck's centre toward where it is going.
func _draw_deck_heading(spec: Dictionary, center: Vector2, radius: float, origin: Vector2) -> void:
	if not spec.has(SPEC_TARGET_TILE):
		return
	var target: Vector2i = spec[SPEC_TARGET_TILE]
	var from: Vector2i = spec[SPEC_TILE]
	var delta: Vector2 = _view._hex_center_wrapped(target.x, target.y, radius, origin) \
		- _view._hex_center_wrapped(from.x, from.y, radius, origin)
	if delta.length() > 0.0:
		_draw_heading(_view, center, _half(radius, float(spec[SPEC_SCALE])), delta.normalized())

## The badge disc's diameter: at detail zoom `BADGE_DIAMETER_SHARE` of the card width, never under `BADGE_DIAMETER_MIN`; below it
## the same share floored at `BADGE_FAR_DIAMETER_MIN` and capped at the card's height, so it scales down with the card.
static func badge_diameter(card_width: float, card_height: float, radius: float) -> float:
	var diameter := card_width * BADGE_DIAMETER_SHARE
	if radius >= MapView.ICON_MIN_DETAIL_RADIUS:
		return maxf(diameter, BADGE_DIAMETER_MIN)
	return minf(maxf(diameter, BADGE_FAR_DIAMETER_MIN), card_height)

## The count badge: a dark disc with a light rim and the card count in bold, centred on `corner`. Returns its rect.
func _draw_badge(corner: Vector2, card_width: float, card_height: float, count: int, radius: float) -> Rect2:
	var diameter := badge_diameter(card_width, card_height, radius)
	_view.draw_circle(corner, diameter * 0.5, MapView.MARKER_BADGE_BG)
	_view.draw_arc(corner, diameter * 0.5, 0.0, TAU, RING_ARC_POINTS, MapView.MARKER_BADGE_FG, BADGE_RIM_WIDTH)
	if _badge_font == null and ThemeDB.fallback_font != null:
		_badge_font = FontVariation.new()
		_badge_font.base_font = ThemeDB.fallback_font
		_badge_font.variation_embolden = BADGE_EMBOLDEN
	if _badge_font != null and diameter >= BADGE_TEXT_MIN_DIAMETER:
		var size := int(diameter * BADGE_TEXT_SHARE)
		var text := str(count)
		var text_size := _badge_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
		_view.draw_string(_badge_font, Vector2(corner.x - text_size.x * 0.5, corner.y + text_size.y * 0.32), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, size, MapView.MARKER_BADGE_FG)
	return Rect2(corner - Vector2(diameter, diameter) * 0.5, Vector2(diameter, diameter))

## What `tile`'s deck last drew: `{count, shown, back_cards, center, order, top, card_rects, badge, plate, plate_kind, plate_text}`.
func deck_info(tile: Vector2i) -> Dictionary:
	return _decks.get(tile, {})

## The people whose cards lead the deck on `tile`: the army row MapView has lit there ("own" / "other:<faction>"), or ""
## when the lit subject is anything else or sits on another hex. Read from MapView; nothing is held here.
func front_army_key(tile: Vector2i) -> String:
	if _view.selected_army_key == "" or _view.selected_tile != tile:
		return ""
	return _view.selected_army_key

static func spec_army_key(spec: Dictionary) -> String:
	if String(spec[SPEC_SIDE]) == SIDE_OWN:
		return HudArmyVocab.OWN_ARMY_KEY
	return HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(int(spec.get(SPEC_FACTION, 0)))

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
		if level != LEVEL_UNKNOWN and not bool(spec.get(SPEC_DECK, false)):
			var mark := TEAM_MARK_TEXT if level == LEVEL_TEAM else style.level_text(level)
			# The mark rides on the shared plate, clear of the out-of-supply dot that sits on the frame's top corner.
			if bool(spec.get(SPEC_PLATED, true)):
				PlatedMark.draw_above(canvas, Vector2(at.x, mark_bottom(spec, at, half, mark)), mark)
			else:
				_draw_bare_mark(canvas, Vector2(at.x, frame_top - BARE_MARK_GAP), mark)
		if not bool(spec.get(SPEC_DECK, false)):
			_draw_strength_bar(canvas, at, half, frame_bottom, float(spec.get(SPEC_STRENGTH, 1.0)),
				ArmyTree.readiness_color(int(spec.get(SPEC_READINESS, NO_READINESS))), tint)
			if bool(spec.get(SPEC_OUT_OF_SUPPLY, false)):
				canvas.draw_circle(Vector2(at.x + half, frame_top), half * SUPPLY_DOT_SHARE, HudStyle.WARN)
	if lod >= LOD_NEAR and not bool(spec.get(SPEC_DECK, false)):
		var caption := String(spec.get(SPEC_NAME, ""))
		if not in_sight:
			var ago := int(spec.get(SPEC_TURNS_AGO, 0))
			caption = (TURNS_AGO_ONE if ago == 1 else TURNS_AGO_FORMAT % ago)
		if caption != "":
			var bar := half * BAR_HEIGHT_SHARE
			# A headquarters' caption starts beside its staff, which would cross a centred one.
			var staff := bool(spec.get(SPEC_COMMAND, false))
			_text(canvas, caption, Vector2(at.x - half + STAFF_CAPTION_GAP if staff else at.x,
				frame_bottom + BAR_GAP + bar + NAME_FONT_SIZE), NAME_FONT_SIZE,
				HORIZONTAL_ALIGNMENT_LEFT if staff else HORIZONTAL_ALIGNMENT_CENTER)
	var heading: Variant = spec.get(SPEC_HEADING, Vector2.ZERO)
	if not bool(spec.get(SPEC_DECK, false)) and heading is Vector2 and (heading as Vector2) != Vector2.ZERO:
		_draw_heading(canvas, at, half, heading as Vector2)

## The size mark as plain text, centred on `anchor_bottom` (its baseline), in the order of battle's ink.
static func _draw_bare_mark(canvas: CanvasItem, anchor_bottom: Vector2, mark: String) -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null or mark == "":
		return
	var width := font.get_string_size(mark, HORIZONTAL_ALIGNMENT_LEFT, -1, BARE_MARK_FONT_SIZE).x
	canvas.draw_string(font, Vector2(anchor_bottom.x - width * 0.5, anchor_bottom.y), mark, HORIZONTAL_ALIGNMENT_LEFT, -1,
		BARE_MARK_FONT_SIZE, HudStyle.INK)

## The y the size mark's plate sits on (its bottom edge): `PLATE_GAP` above the frame's top edge, so the plate reads as part of
## the symbol. The out-of-supply dot sits on the frame's top CORNER, so the plate is lifted clear of it only when the symbol
## shows that dot AND the plate (centred, hugging its text) is wide enough to reach it; a narrow mark sits down on the frame.
static func mark_bottom(spec: Dictionary, at: Vector2, half: float, mark: String = "") -> float:
	var other := String(spec.get(SPEC_SIDE, SIDE_OWN)) == SIDE_OTHER
	var frame_top := at.y - style.frame_half_height(half, other)
	var bottom := frame_top - PLATE_GAP
	if bool(spec.get(SPEC_OUT_OF_SUPPLY, false)):
		var dot_radius := half * SUPPLY_DOT_SHARE
		var reach := PlatedMark.plate_rect(Vector2(at.x, bottom), mark, false).size.x * 0.5
		if reach >= half - dot_radius:
			bottom = frame_top - dot_radius - PLATE_GAP
	return bottom

const STAFF_CAPTION_GAP := 5.0
const EDGES_SOLID := 0
const EDGES_BROKEN := 1
const EDGES_DASHED := 2

## The frame's outline as one ring of non-overlapping pieces. Each edge is a band `width` wide centred on the edge,
## and its ends are cut on the MITRE (the line bisecting the corner), so two edges meet exactly at a corner: no notch
## on the outside (separate flat-ended lines left one) and no double-inked square (square caps overlapped there, which
## shows as a darker square wherever the ink is not fully opaque). A broken or dashed edge is a run of pieces along the same band. Frames are convex.
static func _draw_edges(canvas: CanvasItem, points: PackedVector2Array, color: Color, width: float,
		mode: int) -> void:
	var count := points.size()
	if count < 3:
		return
	var centroid := Vector2.ZERO
	for p in points:
		centroid += p
	centroid /= float(count)
	var normals: Array[Vector2] = []
	for i in range(count):
		var a := points[i]
		var b := points[(i + 1) % count]
		var d := (b - a).normalized()
		var n := Vector2(d.y, -d.x)
		if n.dot((a + b) * 0.5 - centroid) < 0.0:
			n = -n
		normals.append(n)
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	for i in range(count):
		var n_in: Vector2 = normals[(i - 1 + count) % count]
		var n_out: Vector2 = normals[i]
		var mitre := (n_in + n_out).normalized()
		var reach := width * 0.5 / maxf(mitre.dot(n_out), MITRE_MIN_COS)
		outer.append(points[i] + mitre * reach)
		inner.append(points[i] - mitre * reach)
	for i in range(count):
		var j := (i + 1) % count
		match mode:
			EDGES_SOLID:
				_edge_piece(canvas, outer, inner, i, j, 0.0, 1.0, color)
			EDGES_BROKEN:
				_edge_piece(canvas, outer, inner, i, j, 0.0, BROKEN_EDGE_KEPT_SHARE, color)
				_edge_piece(canvas, outer, inner, i, j, 1.0 - BROKEN_EDGE_KEPT_SHARE, 1.0, color)
			_:
				var step := 1.0 / float(DASHES_PER_EDGE * 2 - 1)
				for d in range(0, DASHES_PER_EDGE * 2 - 1, 2):
					_edge_piece(canvas, outer, inner, i, j, step * d, step * (d + 1), color)

## One piece of edge `i`→`j`'s band, from `t0` to `t1` along it.
static func _edge_piece(canvas: CanvasItem, outer: PackedVector2Array, inner: PackedVector2Array, i: int, j: int,
		t0: float, t1: float, color: Color) -> void:
	canvas.draw_colored_polygon(PackedVector2Array([outer[i].lerp(outer[j], t0), outer[i].lerp(outer[j], t1),
		inner[i].lerp(inner[j], t1), inner[i].lerp(inner[j], t0)]), color)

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
