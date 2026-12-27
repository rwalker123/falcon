class_name WarnOffPlaces
extends RefCounted

## **THE PLACES MODEL** (issue #844): every place of one other people that has a standing between us and them, with the ONE
## state each is in, and the ONE look table the panel's colour key and the map's places view both read. All-`static`, no nodes.
##
## A place is a SOURCE (a tile or a herd) that the people works (`foreign_workings`) or that has a hold, a stay contract, a
## leave promise or a demand / stay offer between us and them. `state_of` is a first-match-wins ladder in `LEGEND_ORDER`'s
## sense of precedence (`answer` first), so a source says ONE thing about each people.
##
## A people's colour is always `MapView.faction_color` -- the one lookup the map and `FactionMark` use -- and never a literal,
## the player's included.

# ---- the states ----------------------------------------------------------------------------------------------------
const STATE_ANSWER := "answer"
const STATE_HELD_OURS := "held_ours"
const STATE_HELD_THEIRS := "held_theirs"
const STATE_PAYING := "paying"
const STATE_LEFT := "left"
const STATE_WAITING := "waiting"
const STATE_REFUSED := "refused"
const STATE_NONE := "none"
## The order the colour key lists the states in.
const LEGEND_ORDER := [STATE_ANSWER, STATE_WAITING, STATE_REFUSED, STATE_PAYING, STATE_HELD_OURS, STATE_HELD_THEIRS,
	STATE_LEFT, STATE_NONE]
## The states the Peoples tab's row counts: what needs a look. `left` and `none` are shared sites too, and are not marked.
const ROW_STATES := [STATE_ANSWER, STATE_WAITING, STATE_REFUSED, STATE_PAYING, STATE_HELD_OURS, STATE_HELD_THEIRS]
## "No answer deadline on the wire", "no turns to say".
const NO_TURNS := -1
const NO_HEX := Vector2i(-1, -1)

# ---- the look table ------------------------------------------------------------------------------------------------
## What a state's hex is filled with.
const FILL_NONE := ""
const FILL_ANSWER := "answer"
const FILL_OURS := "ours"
const FILL_THEIRS := "theirs"
const FILL_HEALTHY := "healthy"
const FILL_INK := "ink"
const FILL_DANGER := "danger"
## How a state's hex edge is drawn.
const EDGE_THICK := "thick"
const EDGE_FILL := "fill"
const EDGE_DOTTED := "dotted"
const EDGE_DASHED := "dashed"
const EDGE_PEOPLE := "people"
## A `answer` hex is bright yellow so it reads before anything else on the map.
const ANSWER_COLOR := Color(1.0, 0.886, 0.478)
const ANSWER_FILL_ALPHA := 0.75
const HELD_FILL_ALPHA := 0.5
const PAYING_FILL_ALPHA := 0.5
const WAITING_FILL_ALPHA := 0.22
const REFUSED_FILL_ALPHA := 0.55
## The dim outline of a `left` hex, as a fraction of the ink's alpha.
const LEFT_EDGE_ALPHA := 0.45
## One table, read by the legend swatch and by the map pass.
const LOOKS := {
	STATE_ANSWER: {"fill": FILL_ANSWER, "alpha": ANSWER_FILL_ALPHA, "edge": EDGE_THICK, "glow": true},
	STATE_HELD_OURS: {"fill": FILL_OURS, "alpha": HELD_FILL_ALPHA, "edge": EDGE_FILL, "glow": false},
	STATE_HELD_THEIRS: {"fill": FILL_THEIRS, "alpha": HELD_FILL_ALPHA, "edge": EDGE_FILL, "glow": false},
	STATE_PAYING: {"fill": FILL_HEALTHY, "alpha": PAYING_FILL_ALPHA, "edge": EDGE_FILL, "glow": false},
	STATE_LEFT: {"fill": FILL_NONE, "alpha": 0.0, "edge": EDGE_DOTTED, "glow": false},
	STATE_WAITING: {"fill": FILL_INK, "alpha": WAITING_FILL_ALPHA, "edge": EDGE_DASHED, "glow": false},
	STATE_REFUSED: {"fill": FILL_DANGER, "alpha": REFUSED_FILL_ALPHA, "edge": EDGE_FILL, "glow": false},
	STATE_NONE: {"fill": FILL_NONE, "alpha": 0.0, "edge": EDGE_PEOPLE, "glow": false},
}


static func look_of(state: String) -> Dictionary:
	return LOOKS[state]


## The state's fill, alpha included; transparent for a state with none. `them` is the people the place belongs to.
static func fill_color(state: String, us: int, them: int) -> Color:
	var look: Dictionary = LOOKS[state]
	var base := _kind_color(String(look["fill"]), us, them)
	base.a = float(look["alpha"])
	return base


## The state's edge colour. `fill`-edged states wear their fill at full strength; `people` wears the people's colour.
static func edge_color(state: String, us: int, them: int) -> Color:
	var look: Dictionary = LOOKS[state]
	match String(look["edge"]):
		EDGE_THICK:
			return ANSWER_COLOR
		EDGE_FILL:
			return _kind_color(String(look["fill"]), us, them)
		EDGE_DOTTED:
			var dim := HudStyle.INK
			dim.a = LEFT_EDGE_ALPHA
			return dim
		EDGE_DASHED:
			return HudStyle.INK
	return people_color(them)


static func people_color(faction: int) -> Color:
	return MapView.faction_color(faction, MapView.BAND_FACTION_FALLBACK_COLOR)


static func _kind_color(kind: String, us: int, them: int) -> Color:
	match kind:
		FILL_ANSWER:
			return ANSWER_COLOR
		FILL_OURS:
			return people_color(us)
		FILL_THEIRS:
			return people_color(them)
		FILL_HEALTHY:
			return HudStyle.HEALTHY
		FILL_INK:
			return HudStyle.INK
		FILL_DANGER:
			return HudStyle.DANGER
	return Color(0.0, 0.0, 0.0, 0.0)


# ---- the context ---------------------------------------------------------------------------------------------------

## The inputs every query reads, from the labor model: `{us, warn, dealings, turn, bands, band_labor}`.
static func context(band_labor: HudBandLaborState, us: int) -> Dictionary:
	return {"us": us, "warn": band_labor.warn_off(), "dealings": band_labor.dealings(),
		"turn": band_labor.current_turn(), "bands": band_labor.current_player_bands(), "band_labor": band_labor}


# ---- the places ----------------------------------------------------------------------------------------------------

## Every people (not us) with at least one SHARED SITE, ascending: the peoples the screen steps through and the row is drawn for.
static func peoples_with_places(ctx: Dictionary) -> Array[int]:
	var out: Array[int] = []
	for people in peoples_with_any_place(ctx):
		if not shared_sites(places_for(people, ctx)).is_empty():
			out.append(people)
	return out


## Every people (not us) with any place at all, shared or not, ascending.
static func peoples_with_any_place(ctx: Dictionary) -> Array[int]:
	var warn: WarnOffState = ctx["warn"]
	var us := int(ctx["us"])
	var seen := {}
	for row in warn.rows("foreign_workings"):
		seen[int(row.get("faction", -1))] = true
	for row in warn.rows("held_sources"):
		seen[int(row.get("holder", -1))] = true
		seen[int(row.get("against", -1))] = true
	for row in warn.rows("stay_contracts"):
		seen[int(row.get("payer", -1))] = true
		seen[int(row.get("demander", -1))] = true
	for row in warn.rows("leave_promises"):
		seen[int(row.get("promiser", -1))] = true
		seen[int(row.get("to", -1))] = true
	for dealing in ctx.get("dealings", []):
		if dealing is Dictionary and _is_source_dealing(dealing):
			seen[int(dealing.get("sender_faction", -1))] = true
			seen[int(dealing.get("receiver_faction", -1))] = true
	var out: Array[int] = []
	for faction in seen:
		if int(faction) >= 0 and int(faction) != us and not places_for(int(faction), ctx).is_empty():
			out.append(int(faction))
	out.sort()
	return out


## The places of `people`: `[{source, x, y, state, band, turns, dealing, unit, our_band, our_workers, name, mark, near}]`,
## nearest to us first, ties by name. `x`/`y` are -1 for a place whose hex is not known.
static func places_for(people: int, ctx: Dictionary) -> Array:
	var warn: WarnOffState = ctx["warn"]
	var us := int(ctx["us"])
	var found: Array = []
	for row in warn.rows("foreign_workings"):
		if int(row.get("faction", -1)) == people:
			_note(found, row.get("source", {}), Vector2i(int(row.get("x", -1)), int(row.get("y", -1))), int(row.get("band", 0)))
	for row in warn.rows("held_sources"):
		if _pair(int(row.get("holder", -1)), int(row.get("against", -1)), us, people):
			_note(found, row.get("source", {}), NO_HEX, 0)
	for row in warn.rows("stay_contracts"):
		if _pair(int(row.get("payer", -1)), int(row.get("demander", -1)), us, people):
			_note(found, row.get("source", {}), NO_HEX, 0)
	for row in warn.rows("leave_promises"):
		if _pair(int(row.get("promiser", -1)), int(row.get("to", -1)), us, people):
			_note(found, row.get("source", {}), NO_HEX, 0)
	for dealing in ctx.get("dealings", []):
		if dealing is Dictionary and _is_source_dealing(dealing) \
				and _pair(int(dealing.get("sender_faction", -1)), int(dealing.get("receiver_faction", -1)), us, people):
			_note(found, dealing.get("source", {}), NO_HEX, 0)
	var out: Array = []
	for entry in found:
		var place := _describe(entry, people, ctx)
		if not place.is_empty():
			out.append(place)
	out.sort_custom(_nearer_first)
	return out


## **A SHARED SITE** is the one kind of place the screen is about: a place the two peoples both work (`ours_too`), or any place
## where something stands between them (a state other than `none`). The Peoples row, the screen's counts and stepping, the
## tile card's link and the map's lit set all ask this.
static func is_shared(place: Dictionary) -> bool:
	return bool(place.get("ours_too", false)) or String(place["state"]) != STATE_NONE


static func shared_sites(places: Array) -> Array:
	var out: Array = []
	for place in places:
		if is_shared(place):
			out.append(place)
	return out


## The places a player can reach (lit, pickable, listed): the shared sites, and every other place of a people we are hostile
## with, where soldiers may go at any. Only `shared_sites` are ever counted.
static func reachable(places: Array, hostile: bool) -> Array:
	return places if hostile else shared_sites(places)


## How many SHARED SITES are in each state: `{state: n}`, only states that have any.
static func counts(places: Array) -> Dictionary:
	var out := {}
	for place in shared_sites(places):
		var state := String(place["state"])
		out[state] = int(out.get(state, 0)) + 1
	return out


## The places whose hex is `hex`.
static func places_at(places: Array, hex: Vector2i) -> Array:
	var out: Array = []
	for place in places:
		if Vector2i(int(place["x"]), int(place["y"])) == hex:
			out.append(place)
	return out


## Every other people that has a place on `hex` (a herd standing on it counts), ascending: `[{people, link}]`. `link` is true when
## the place is a shared site, or we are hostile with them: the name is then a way into the screen, else a plain label.
static func peoples_on_hex(hex: Vector2i, ctx: Dictionary) -> Array:
	var out: Array = []
	var warn: WarnOffState = ctx["warn"]
	for people in peoples_with_any_place(ctx):
		var here := places_at(places_for(people, ctx), hex)
		if here.is_empty():
			continue
		var link := warn.is_hostile(people)
		for place in here:
			link = link or is_shared(place)
		out.append({"people": people, "link": link})
	return out


## The next place in `state` after `after_index` in `places` (wrapping), or -1: what a count button picks.
static func next_in_state(places: Array, state: String, after_index: int) -> int:
	var count := places.size()
	for step in range(1, count + 1):
		var index := posmod(after_index + step, count)
		if String(places[index]["state"]) == state and is_shared(places[index]):
			return index
	return -1


static func index_of_source(places: Array, source: Dictionary) -> int:
	for i in places.size():
		if WarnOffState.same_source(places[i]["source"], source):
			return i
	return -1


# ---- internals -----------------------------------------------------------------------------------------------------

static func _pair(a: int, b: int, us: int, people: int) -> bool:
	return (a == us and b == people) or (a == people and b == us)


static func _is_source_dealing(dealing: Dictionary) -> bool:
	var kind := String(dealing.get("kind", ""))
	return kind == HudWarnVocab.KIND_DEMAND or kind == HudWarnVocab.KIND_STAY_OFFER


static func _note(found: Array, source: Dictionary, at: Vector2i, band: int) -> void:
	if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_NONE:
		return
	for entry in found:
		if WarnOffState.same_source(entry["source"], source):
			if Vector2i(entry["at"]) == NO_HEX and at != NO_HEX:
				entry["at"] = at
			if int(entry["band"]) == 0 and band > 0:
				entry["band"] = band
			return
	found.append({"source": source, "at": at, "band": band})


static func _nearer_first(a: Dictionary, b: Dictionary) -> bool:
	var da := int(a["near"].get("distance", 1 << 30))
	var db := int(b["near"].get("distance", 1 << 30))
	if da != db:
		return da < db
	return String(a["name"]) < String(b["name"])


static func _describe(entry: Dictionary, people: int, ctx: Dictionary) -> Dictionary:
	var warn: WarnOffState = ctx["warn"]
	var us := int(ctx["us"])
	var source: Dictionary = entry["source"]
	var at: Vector2i = entry["at"]
	if at == NO_HEX:
		at = _where(source, ctx)
	var works := false
	var ours_too := false
	for row in warn.workings_on(source):
		if int(row.get("faction", -1)) == people:
			works = true
			ours_too = ours_too or bool(row.get("ours_too", false))
	var dealing := _dealing_of(source, us, people, ctx, true)
	var on_the_way := {}
	var state := STATE_NONE
	var turns := NO_TURNS
	var unit := 0
	var held_ours := warn.hold_on(source, us, people)
	var held_theirs := warn.hold_on(source, people, us)
	var contract := warn.contract_on(source, us, people)
	if not dealing.is_empty():
		state = STATE_ANSWER
		turns = int(dealing["turns_left"]) if dealing.has("turns_left") else NO_TURNS
	elif not held_ours.is_empty():
		state = STATE_HELD_OURS
		unit = int(held_ours.get("unit", 0))
	elif not held_theirs.is_empty():
		state = STATE_HELD_THEIRS
		unit = int(held_theirs.get("unit", 0))
	elif not contract.is_empty():
		state = STATE_PAYING
		if String(contract.get("state", "")) == HudWarnVocab.CONTRACT_RUNNING:
			turns = maxi(0, int(contract.get("ends_turn", 0)) - int(ctx.get("turn", 0)))
	elif not warn.promise_on(source, us, people).is_empty() or not warn.promise_on(source, people, us).is_empty():
		state = STATE_LEFT
	else:
		dealing = _dealing_of(source, us, people, ctx, false)
		on_the_way = warn.on_the_way(source, us, people)
		if not dealing.is_empty() or not on_the_way.is_empty():
			state = STATE_WAITING
			turns = int(dealing["turns_left"]) if dealing.has("turns_left") else NO_TURNS
		elif works and warn.refused_demand(source, us, people):
			state = STATE_REFUSED
		elif works:
			state = STATE_NONE
		else:
			return {}
	var crew := our_crew(ctx.get("bands", []), source)
	var label := place_label(source, ctx)
	return {"source": source, "x": at.x, "y": at.y, "state": state, "band": int(entry["band"]), "turns": turns,
		"dealing": dealing, "on_the_way": on_the_way, "unit": unit, "contract": contract, "our_band": int(crew["band"]),
		"our_workers": int(crew["workers"]), "ours_too": ours_too, "they_work": works, "name": String(label["name"]), "mark": String(label["mark"]), "species": String(label["species"]),
		"near": nearest_band(at, ctx), "people": people}


## The pending demand / stay offer on `source` between us and `people`: addressed to us (`incoming`) or sent by us.
static func _dealing_of(source: Dictionary, us: int, people: int, ctx: Dictionary, incoming: bool) -> Dictionary:
	for dealing in ctx.get("dealings", []):
		if not (dealing is Dictionary) or not _is_source_dealing(dealing) \
				or not WarnOffState.same_source(dealing.get("source", {}), source):
			continue
		var sender := int(dealing.get("sender_faction", -1))
		var receiver := int(dealing.get("receiver_faction", -1))
		if (incoming and sender == people and receiver == us) or (not incoming and sender == us and receiver == people):
			return dealing
	return {}


## The hex a source stands on now: a tile's own, a herd's where the world herds say; `NO_HEX` when not known.
static func _where(source: Dictionary, ctx: Dictionary) -> Vector2i:
	if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_TILE:
		return Vector2i(int(source.get("x", -1)), int(source.get("y", -1)))
	var labor: HudBandLaborState = ctx.get("band_labor")
	var herd := labor.find_world_herd(String(source.get("herd_id", ""))) if labor != null else {}
	return Vector2i(int(herd.get("x", -1)), int(herd.get("y", -1))) if not herd.is_empty() else NO_HEX


## The band of ours that works `source` and how many of ours work it in all: `{band, workers}`, band -1 when none.
static func our_crew(bands: Array, source: Dictionary) -> Dictionary:
	var first := -1
	var workers := 0
	for band in bands:
		if not (band is Dictionary):
			continue
		for entry in HudBandLaborState.labor_assignments_of(band):
			if not (entry is Dictionary) or not _entry_works(entry, source):
				continue
			if first < 0:
				first = int((band as Dictionary).get("band_id", -1))
			workers += int(entry.get("workers", 0))
	return {"band": first, "workers": workers}


## Every hex one of our bands has workers on now: the tile a tile job targets, the hex a herd stands on for a hunt.
static func worked_hexes(ctx: Dictionary) -> Array:
	var labor: HudBandLaborState = ctx.get("band_labor")
	var found: Array = []
	for band in ctx.get("bands", []):
		if not (band is Dictionary):
			continue
		for entry in HudBandLaborState.labor_assignments_of(band):
			if not (entry is Dictionary) or int(entry.get("workers", 0)) <= 0:
				continue
			var hex := NO_HEX
			if String(entry.get("fauna_id", "")) != "":
				var herd := labor.find_world_herd(String(entry["fauna_id"])) if labor != null else {}
				if not herd.is_empty():
					hex = Vector2i(int(herd.get("x", -1)), int(herd.get("y", -1)))
			else:
				hex = Vector2i(int(entry.get("target_x", -1)), int(entry.get("target_y", -1)))
			if hex != NO_HEX and hex.x >= 0 and not found.has(hex):
				found.append(hex)
	return found


static func _entry_works(entry: Dictionary, source: Dictionary) -> bool:
	if int(source.get("kind", 0)) == HudWarnVocab.SOURCE_HERD:
		return String(entry.get("fauna_id", "")) == String(source.get("herd_id", ""))
	return int(entry.get("target_x", -1)) == int(source.get("x", -2)) and int(entry.get("target_y", -1)) == int(source.get("y", -2))


## The nearest band of ours to `at`: `{band, name, distance, bearing}`, `{}` when the hex is not known or we have no band.
static func nearest_band(at: Vector2i, ctx: Dictionary) -> Dictionary:
	if at == NO_HEX:
		return {}
	var labor: HudBandLaborState = ctx.get("band_labor")
	var width := labor.grid_width() if labor != null else 0
	var wrap := labor.wrap_horizontal() if labor != null else false
	var best := {}
	for band in ctx.get("bands", []):
		if not (band is Dictionary):
			continue
		var tile := SourceForecast.band_tile(band)
		var distance := SourceForecast.hex_distance_wrapped(tile.x, tile.y, at.x, at.y, width, wrap)
		if distance == SourceForecast.HEX_DISTANCE_UNKNOWN:
			continue
		if best.is_empty() or distance < int(best["distance"]):
			best = {"band": int(band.get("band_id", -1)), "name": HudFormat.band_name(band), "distance": distance,
				"bearing": ArmyTree.compass_word(tile, Vector2i(tile.x + _wrapped_col_delta(tile.x, at.x, width, wrap), at.y))}
	return best


## The shortest signed column delta from `from` to `to`, going round the map when it wraps.
static func _wrapped_col_delta(from: int, to: int, width: int, wrap: bool) -> int:
	var delta := to - from
	if not wrap or width <= 0:
		return delta
	return posmod(delta + width / 2, width) - width / 2


# ---- what a place is called ----------------------------------------------------------------------------------------

## `{name, mark, species}` of a source, only what is certain: a herd's species; a tile's improvement noun, else its forage patch when it
## has no deposit, else its deposit when it has no patch, else "Land". The tile card's own nouns and art.
static func place_label(source: Dictionary, ctx: Dictionary) -> Dictionary:
	var labor: HudBandLaborState = ctx.get("band_labor")
	if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_HERD:
		var species := WarnSourceNames.herd_label(String(source.get("herd_id", "")))
		return {"name": species.capitalize() if species != "" else HudWarnVocab.PLACE_HERD, "mark": HudWarnVocab.MARK_HERD,
			"species": species}
	var tile := Vector2i(int(source.get("x", -1)), int(source.get("y", -1)))
	var patch: Dictionary = labor.forage_patch_lookup().get(tile, {}) if labor != null else {}
	var deposit := _deposit_at(labor, tile)
	if not patch.is_empty():
		var verb := SourceForecast.standing_improvement(patch, HudComposeVocab.BARE_FORECAST_PREFIX)
		if verb != "":
			return {"name": DetailFormat.improvement_done_noun(verb, patch), "mark": verb, "species": ""}
		if deposit.is_empty():
			return {"name": HudWarnVocab.PLACE_PATCH, "mark": HudWarnVocab.MARK_PATCH, "species": ""}
	# Loose stone or wood lies on most hexes and the section never says which of the two they work, so an unbuilt deposit
	# under wild plants is not named: that hex is just land.
	if not deposit.is_empty() and (patch.is_empty()
			or HudDepositVocab.ladder_position_of(deposit) > HudDepositVocab.LADDER_UNSTARTED):
		var material := HudDepositVocab.material_of(deposit)
		return {"name": String(material).capitalize(), "mark": String(material), "species": ""}
	return {"name": HudWarnVocab.PLACE_LAND, "mark": HudWarnVocab.MARK_LAND, "species": ""}


static func _deposit_at(labor: HudBandLaborState, tile: Vector2i) -> Dictionary:
	if labor == null:
		return {}
	for deposit in labor.deposits():
		if deposit is Dictionary and HudDepositVocab.tile_of(deposit) == tile:
			return deposit
	return {}
