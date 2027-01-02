extends RefCounted
class_name OverlayChannels

## THE OVERLAY CHANNEL REGISTRY — the one place a map overlay channel is declared client-side, and
## the merge that folds those declarations into the roster the server publishes.
##
## **Adding a channel is one row in `CHANNELS`** — the same property `WorkbenchPages.PAGES` gives the
## Workbench's pages. The map view builds its rows from `map_rows()` and the Inspector its picker from
## `developer_rows()`, both off `roster()`. That is the whole reason this file exists. The Inspector panel it
## replaced carried the `terrain_tags` label, description and availability test inline in its ingest
## function, and two hand-written placeholder tabs for `culture` and `military` in its refresh
## function — two places that grew a branch per channel forever.
##
## **A WIRE CHANNEL NEEDS NO ROW AT ALL.** `core_sim` publishes `overlays.channels` with a label, a
## description and a placeholder flag per channel, and `MapView._ingest_overlay_channels` holds them;
## `roster()` synthesizes a descriptor from that metadata for every key the wire names. A row here is
## for a channel the CLIENT adds (`terrain_tags`, assembled from the per-tile tag masks with no
## raster behind it), or to give a wire channel a legend kind other than the scalar ramp.
##
## **`available` AND `facts` ARE METHOD NAMES ON THE MAPVIEW, NOT `Callable`s.** A `Callable` is not a
## constant expression, so a registry holding one could not be `const` — and a non-`const` registry is
## one that whatever ingests it can mutate at runtime, which is exactly the property being bought
## here. The names are resolved through `has_method` at merge time, so a row naming a method that does
## not exist drops the channel rather than crashing the picker.
##
## **`icon` IS A TABLE WITH A LIVE FALLBACK, the `FaunaSprites` / `WonderSprites` shape.** A channel
## that names one wears it on the minimap's legend button; a channel that does not wears that
## channel's own ramp COLOUR as a swatch (`MapView.overlay_color_for`). So icons land one channel at a
## time as art appears, with no flag day and no channel ever facing a blank button — and the fallback
## is a real, exercised path rather than a guard, every row being iconless today. Two things to hold
## to when one arrives: a mark here is drawn at `LEGEND_BUTTON` size beside a `◐`, and this client has
## shipped covered glyphs that were still unreadable at exactly that size (`WorkbenchPages.PAGES` has
## the autopsy), so **render it before trusting it**; and the swatch it replaces is stating a fact
## about the map, so an icon that says less than the colour did is a step backwards.

## The legend shapes a row can ask for. They live on `OverlayLegend` because it is what renders them;
## the dependency runs registry → renderer and never back, so the two `class_name`s do not cycle.
const KIND_RAMP := OverlayLegend.KIND_RAMP
const KIND_FACTS := OverlayLegend.KIND_FACTS

## Where a client-side row sits relative to the wire's own `channel_order`.
const PLACEMENT_FIRST := 0
const PLACEMENT_LAST := 1

## The empty key — "paint no overlay". `MapView.set_overlay_channel("")` is the clear.
const NO_OVERLAY_KEY := ""

const TERRAIN_TAGS_KEY := "terrain_tags"

## The TEMPERATURE channel's player-facing surface, in ONE place. `MapView` reads all three back
## (`TEMPERATURE_OVERLAY_KEY` and friends) rather than restating them, so the picker's list and the
## channel the renderer stamps onto its own table cannot drift into two names for one thing — the
## `ReadyForImprovement.CHANNEL_*` arrangement, with the constants living in the registry because this
## channel needs no class of its own. The dependency runs `MapView` -> here and never back.
const TEMPERATURE_KEY := "temperature"
const TEMPERATURE_LABEL := "Temperature"
const TEMPERATURE_DESCRIPTION := \
	"Colors tiles by temperature. Hatched ground kills — the contour is the survival line."

## The SACRED SITE channel's player-facing surface (issue #703), declared here for the same reason as
## the temperature block: `MapView` reads all three back so the picker row and the stamped channel are one
## set of strings.
const SACRED_GROUND_KEY := "sacred_ground"
const SACRED_GROUND_LABEL := "Sacred site"
const SACRED_GROUND_DESCRIPTION := \
	"Colors tiles by how sacred the ground has become, from the dead, gatherings and monuments."

## **THE PRODUCTION CHANNEL** (#993) — the first row that brings panels and paints no raster.
const PRODUCTION_KEY := "production"

## The map view's rows, in order and under their short names. Any channel the world offers that is not
## here follows under its own label; `Production` has its link at the foot of the list, and the
## developer channels are picked in the Inspector.
const MAP_ORDER: Array[String] = [NO_OVERLAY_KEY, "pasture", "forage", ReadyForImprovement.CHANNEL_KEY,
	TEMPERATURE_KEY, "moisture", "elevation", SACRED_GROUND_KEY, TERRAIN_TAGS_KEY]
const SHORT_NAMES := {
	NO_OVERLAY_KEY: "The land",
	"pasture": "Pasture",
	"forage": "Forage",
	ReadyForImprovement.CHANNEL_KEY: "Ready to improve",
	TEMPERATURE_KEY: "Temperature",
	"moisture": "Moisture",
	"elevation": "Elevation",
	SACRED_GROUND_KEY: "Sacred sites",
	TERRAIN_TAGS_KEY: "Land features",
}
## Channels for whoever is building the game, not playing it.
const DEVELOPER_KEYS: Array[String] = ["visibility", "crisis", "sentiment", "corruption", "culture", "military"]

## **TWO DATA FIELDS ON A ROW, never a check on a channel's name** (`panels`, `paints`):
##
## - `"panels": true` — the channel brings a group of panels with it. The channel being active IS those
##   panels being open; there is no second flag. The picker marks such a row `▣`.
## - `"paints": false` — the channel paints NO raster, so the bare terrain stays under its marks. Absent
##   means it paints (every other row). `MapView.terrain_art_showing()` and `set_overlay_channel` read it
##   through `paints()`, so neither names a channel.
const PANELS_FIELD := "panels"
const PAINTS_FIELD := "paints"

const CHANNELS: Array[Dictionary] = [
	{
		"key": NO_OVERLAY_KEY,
		"label": "No Overlay",
		"description": "Base map without overlays.",
		# **A RAMP, BECAUSE THE BARE MAP HAS A LEGEND TOO** — `MapView._build_terrain_legend`, the
		# biome key with per-biome tile counts. That key was the right dock's `L` card until this arc
		# retired it; it is not the same table as `terrain_tags` (biomes, not environmental tags), so
		# without this row it would have had no home at all.
		"legend_kind": KIND_RAMP,
		"placement": PLACEMENT_FIRST,
	},
	{
		"key": TERRAIN_TAGS_KEY,
		"label": "Terrain Tags",
		"description": "Colors tiles by environmental tags (blends when multiple tags apply).",
		"legend_kind": KIND_RAMP,
		# The tag channel has no wire raster — it is assembled from the per-tile tag masks — so it is
		# offered only on a world that carries them.
		"available": &"has_terrain_tag_data",
		"placement": PLACEMENT_LAST,
	},
	{
		# **THE AGGREGATE ⌃** (`docs/plan_knowledge_screen.md` §7). The map already marks a single
		# worked source that can climb a rung; this is every one of them at once. Like `terrain_tags`
		# it has no wire raster — the answer depends on what the PLAYER's faction knows, which the sim
		# does not publish a plane of — so `MapView` synthesizes it and this row does the rest.
		#
		# **AND IT IS THE FIRST `KIND_FACTS` ROW EVER WRITTEN.** The kind and `facts_for` were built in
		# Slice A for exactly this channel; nothing had exercised them until this row.
		"key": ReadyForImprovement.CHANNEL_KEY,
		"label": ReadyForImprovement.CHANNEL_LABEL,
		"description": ReadyForImprovement.CHANNEL_DESCRIPTION,
		"legend_kind": KIND_FACTS,
		# A ramp legend would be a lie about a binary plane: there is no "more ready". What the player
		# wants is the SHAPE — how many, on which web, and whether any of it is ground nobody stands
		# on — and those are lines, not rows.
		"facts": &"ready_for_improvement_facts",
		# Gated on the WORLD, not on the count and NOT on the raster. A world with sources offers the
		# channel even when nothing is ready (the legend says so), so the predicate asks the grid and
		# the two source lookups — never `overlay_channels`. **A predicate that consulted the raster
		# would never offer the row at all**: the channel is built lazily (see the placement note
		# below), so for most of a frame's life no raster exists, and gating on one means the row can
		# only appear once something has already built the thing the row exists to let the player ask
		# for.
		"available": &"has_ready_for_improvement_data",
		# **AND THE PLACEMENT IS LOAD-BEARING BECAUSE THE CHANNEL IS BUILT LAZILY.** `MapView` does not
		# synthesize this raster during the ingest (`DEFERRED_OVERLAY_BUILDERS` — a `RungGates` pass per
		# source is not turn-boundary work for a channel nobody has picked), so for most of a frame's
		# life the key is absent from `overlay_channel_order` and the wire pass cannot place it. This
		# row is what puts it in the list at all, and last is where a client-side channel belongs.
		"placement": PLACEMENT_LAST,
	},
	{
		# **TEMPERATURE** (issue #614) — the one tile property that decides whether a camp site is
		# survivable and the last with no map view. Client-derived like `terrain_tags`: `MapView`
		# already holds per-tile °C, so there is no wire raster and no schema change behind this row.
		#
		# It declares a RAMP because temperature genuinely is a continuous field — but the map's
		# LETHAL reading is deliberately not on that ramp. Colour carries degrees; whether the ground
		# kills is a separate draw pass (hatch + contour) and a legend row of its own, because a
		# player asked to locate a deadly threshold inside a smooth gradient will locate it wrongly.
		"key": TEMPERATURE_KEY,
		"label": TEMPERATURE_LABEL,
		"description": TEMPERATURE_DESCRIPTION,
		"legend_kind": KIND_RAMP,
		# Gated on the TILES carrying readings, never on the raster: the channel is built lazily
		# (`MapView.DEFERRED_OVERLAY_BUILDERS`), so a predicate asking for a raster could only offer
		# the row after something had already built the thing the row exists to ask for — the same
		# trap `ready_for_improvement` records above.
		"available": &"has_temperature_data",
		"placement": PLACEMENT_LAST,
	},
	{
		# **SACRED SITE** (issue #703) -- client-derived from the per-tile sacred-ground strength the
		# sim publishes (`MapView.tile_belief_weight`); no wire raster. Gated on the TILES, never the
		# lazily built raster (the temperature row's reason).
		"key": SACRED_GROUND_KEY,
		"label": SACRED_GROUND_LABEL,
		"description": SACRED_GROUND_DESCRIPTION,
		"legend_kind": KIND_RAMP,
		"available": &"has_sacred_ground_data",
		"placement": PLACEMENT_LAST,
	},
	{
		# **PRODUCTION** (#993) — the player's benches, outlined on the map by what they are doing, with
		# the goods rail and detail panel beside it. No wire raster and no ramp: the legend's three rows
		# are `ProductionMarksRenderer.legend()`, the colours of `ProductionStates`.
		"key": PRODUCTION_KEY,
		"label": "Production",
		"description": HudProductionVocab.LEGEND_DESCRIPTION,
		"legend_kind": KIND_RAMP,
		# No `icon`: ⚒ rendered at the legend button's size reads as a stray `×`, so the channel wears the
		# neutral face (it has no single tint to state).
		# Offered only while the player has a band to have a bench: a world without one has nothing to outline.
		"available": &"has_production_data",
		PANELS_FIELD: true,
		PAINTS_FIELD: false,
		"placement": PLACEMENT_LAST,
	},
]

static func short_label(view: Object, key: String) -> String:
	if SHORT_NAMES.has(key):
		return SHORT_NAMES[key]
	return String(descriptor_for(view, key).get("label", ""))

## The rows the map view lists: `{key, label, description}`.
static func map_rows(view: Object) -> Array[Dictionary]:
	var offered: Dictionary = {}
	for row in roster(view):
		var key := String(row["key"])
		if not DEVELOPER_KEYS.has(key) and key != PRODUCTION_KEY and not bool(row.get("placeholder", false)):
			offered[key] = row
	var keys: Array[String] = []
	for key in MAP_ORDER:
		if offered.has(key):
			keys.append(key)
	for key: String in offered:
		if not keys.has(key):
			keys.append(key)
	var out: Array[Dictionary] = []
	for key in keys:
		out.append({"key": key, "label": short_label(view, key),
			"description": String(offered[key].get("description", ""))})
	return out

## The developer channels this world carries: full descriptors.
static func developer_rows(view: Object) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in roster(view):
		if DEVELOPER_KEYS.has(String(row["key"])):
			out.append(row)
	return out

## The merged, ordered channel list: every key the picker offers, each a COMPLETE descriptor, so no
## caller reads `MapView`'s channel dictionaries itself.
##
## Order is `PLACEMENT_FIRST` rows, then the wire's own `channel_order`, then `PLACEMENT_LAST` rows —
## each key taken once, by whichever pass reaches it first. A registry row the wire also publishes
## (the empty key is both) keeps its registry metadata and the wire's position.
static func roster(view: Object) -> Array[Dictionary]:
	var available: Dictionary = _available_rows(view)
	var keys: Array[String] = []
	for row in CHANNELS:
		var first_key := String(row.get("key", ""))
		if available.has(first_key) and int(row.get("placement", PLACEMENT_LAST)) == PLACEMENT_FIRST:
			keys.append(first_key)
	for wire_key in _wire_order(view):
		if not keys.has(String(wire_key)):
			keys.append(String(wire_key))
	for row in CHANNELS:
		var last_key := String(row.get("key", ""))
		if available.has(last_key) and not keys.has(last_key):
			keys.append(last_key)
	var out: Array[Dictionary] = []
	for key in keys:
		out.append(descriptor_for(view, key, available))
	return out

## One complete descriptor: the registry row (when there is one) over the wire's own metadata.
## `available_rows` is the pre-filtered registry `roster()` already built; pass `{}` to look it up.
static func descriptor_for(view: Object, key: String, available_rows: Dictionary = {}) -> Dictionary:
	var rows: Dictionary = available_rows if not available_rows.is_empty() else _available_rows(view)
	var row: Dictionary = rows.get(key, {})
	var descriptor: Dictionary = {
		"key": key,
		"label": _wire_string(view, &"overlay_channel_labels", key, key.capitalize()),
		"description": _wire_string(view, &"overlay_channel_descriptions", key, ""),
		"legend_kind": KIND_RAMP,
		"placeholder": _wire_flag(view, &"overlay_placeholder_flags", key),
		"facts": &"",
		"icon": "",
	}
	for field in row.keys():
		var value: Variant = row[field]
		# An empty registry string means "say nothing here", not "blank the wire's answer".
		if value is String and String(value) == "":
			continue
		descriptor[field] = value
	return descriptor

## Does this channel paint a raster (so the bare terrain art gives way)? True for every key that is not a
## registry row saying `"paints": false` — including the empty key and every wire channel.
static func paints(key: String) -> bool:
	for row in CHANNELS:
		if String(row.get("key", "")) == key:
			return bool(row.get(PAINTS_FIELD, true))
	return true

## Does this channel bring panels with it? A registry row's `"panels": true`; false for everything else.
static func brings_panels(key: String) -> bool:
	for row in CHANNELS:
		if String(row.get("key", "")) == key:
			return bool(row.get(PANELS_FIELD, false))
	return false

## Is `key` a registry row that paints no raster — the keys `MapView.set_overlay_channel` accepts with
## no wire raster behind them besides `""` and `terrain_tags`?
static func is_markless_row(key: String) -> bool:
	for row in CHANNELS:
		if String(row.get("key", "")) == key:
			return not bool(row.get(PAINTS_FIELD, true))
	return false

## The fact lines a `KIND_FACTS` row's provider answers, and an empty list for every other row.
static func facts_for(view: Object, descriptor: Dictionary) -> PackedStringArray:
	var probe := StringName(descriptor.get("facts", &""))
	if probe == &"" or view == null or not view.has_method(probe):
		return PackedStringArray()
	var result: Variant = view.call(probe)
	return result if result is PackedStringArray else PackedStringArray()

## The registry rows whose `available` predicate passes, keyed by channel key.
static func _available_rows(view: Object) -> Dictionary:
	var out: Dictionary = {}
	for row in CHANNELS:
		if _is_available(view, row):
			out[String(row.get("key", ""))] = row
	return out

static func _is_available(view: Object, row: Dictionary) -> bool:
	var probe := StringName(row.get("available", &""))
	if probe == &"":
		return true
	if view == null or not view.has_method(probe):
		return false
	return bool(view.call(probe))

static func _wire_order(view: Object) -> PackedStringArray:
	if view == null:
		return PackedStringArray()
	var value: Variant = view.get(&"overlay_channel_order")
	return value if value is PackedStringArray else PackedStringArray()

static func _wire_string(view: Object, member: StringName, key: String, fallback: String) -> String:
	if view == null:
		return fallback
	var table: Variant = view.get(member)
	if not (table is Dictionary) or not (table as Dictionary).has(key):
		return fallback
	return String((table as Dictionary)[key])

static func _wire_flag(view: Object, member: StringName, key: String) -> bool:
	if view == null:
		return false
	var table: Variant = view.get(member)
	if not (table is Dictionary):
		return false
	return bool((table as Dictionary).get(key, false))
