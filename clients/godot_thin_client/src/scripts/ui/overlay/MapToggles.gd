class_name MapToggles
extends RefCounted

## **THE MAP-LAYER TOGGLES — a registry, one row per switchable map layer** (issue #624).
##
## The map view's panel (`MapViewPanel`) lists one switch per row here, in this order; `ClientSettings` persists each row's state under its `key`; the renderer
## that owns the layer asks `ClientSettings.is_map_toggle_on(key)`. **Neither the panel nor the
## settings store names a toggle** — adding a layer is a row here plus the renderer's own check.
##
## A toggle is NOT an overlay channel. A channel is a RASTER that replaces the tile fill, and exactly
## one is painted at a time (`OverlayChannels`); a toggle is an independent layer of marks drawn over
## whatever channel is on, and any number can be on at once.
##
## Row fields:
##   `key`     — the stable id: the `ClientSettings` key and what a renderer asks for. Never renamed,
##               or every player's saved choice for it is orphaned.
##   `label`   — the switch's words.
##   `tooltip` — what the layer shows, on hover.
##   `default` — the state before the player has ever touched it (and after Restore Defaults).

const KEY := "key"
const LABEL := "label"
const TOOLTIP := "tooltip"
const DEFAULT := "default"

## The exchange network — the lines between the player's bands in reach, the giver/taker ring on each,
## and this turn's trade-route shipments (`ExchangeNetworkRenderer`).
const TRADE_NETWORK := "trade_network"
## Plants, animals, wood, stone and camps drawn on the land instead of as icons (`LivingLandLayer`).
const LIVING_LAND := "living_land"
## Whether anything in it moves.
const LIVING_MOTION := "living_motion"
## How many people are at work on each thing it draws.
const LIVING_COUNTS := "living_counts"
## A name on everything it draws. **N** steps through this row and the one above (`next_labels`).
const LIVING_NAMES := "living_names"
## Where your people work: the outlines on worked hexes and the trails to them.
const WORK_OVERLAY := "work_overlay"

const ROWS: Array[Dictionary] = [
	{
		KEY: LIVING_COUNTS,
		LABEL: "Worker counts",
		TOOLTIP: "How many people are working each place on the land. N steps through counts and names",
		DEFAULT: true,
	},
	{
		KEY: TRADE_NETWORK,
		LABEL: "Trade lines",
		TOOLTIP: "Lines between your camps that are in reach of each other, a ring on each camp that gave (warm) or "
			+ "took (cool) food by delivery this turn, and an arrow for each trade shipment",
		DEFAULT: true,
	},
	{
		KEY: LIVING_NAMES,
		LABEL: "Plant and herd names",
		TOOLTIP: "Name the plants, animals, wood and stone on the land. N steps through counts and names",
		DEFAULT: false,
	},
	{
		KEY: LIVING_LAND,
		LABEL: "Living land",
		TOOLTIP: "Draw plants, animals, wood, stone and camps on the land. Off shows them as icons",
		DEFAULT: true,
	},
	{
		KEY: LIVING_MOTION,
		LABEL: "Movement",
		TOOLTIP: "Let the plants sway, the animals graze and people walk home with goods",
		DEFAULT: true,
	},
	{
		KEY: WORK_OVERLAY,
		LABEL: "Work",
		TOOLTIP: "Show where your people work: the outlines on worked hexes and the trails to them",
		DEFAULT: true,
	},
]

## What **N** turns on next: counts, then counts and names, then neither.
static func next_labels(counts: bool, names: bool) -> Dictionary:
	return {LIVING_COUNTS: not names, LIVING_NAMES: counts and not names}

## The row for `key`, or an empty Dictionary for a key the registry does not hold.
static func row_for(key: String) -> Dictionary:
	for row in ROWS:
		if String(row[KEY]) == key:
			return row
	return {}

## `key`'s default state. A key outside the registry is OFF: nothing can be drawn for a layer the
## client does not know.
static func default_for(key: String) -> bool:
	var row := row_for(key)
	return bool(row.get(DEFAULT, false))
