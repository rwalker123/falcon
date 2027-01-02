class_name OverlaySteps
extends RefCounted

## **Five clear steps for each measured overlay.** The paint and the key read this one table, so they
## cannot drift apart. The breaks are even shares of the known land above zero, rounded to readable
## numbers, and hold while the overlay stays on. Land with fewer than five different readings gets
## one colour a reading, so the key never shows a colour the map lacks.

const PASTURE := "pasture"
const FORAGE := "forage"
const TEMPERATURE := "temperature"
const MOISTURE := "moisture"
const ELEVATION := "elevation"

const STEPS := 5
## A rounded break lands on 1, 2 or 5 times a power of ten.
const NICE: Array[float] = [1.0, 2.0, 5.0, 10.0]
## About this many round numbers across the spread of the middle of the known land.
const NICE_DIVISIONS := 20.0
## The shares whose values bound that spread, so one outlier does not coarsen every break.
const SPREAD_LOW := 0.1
const SPREAD_HIGH := 0.9
## A rounding that merges two breaks is tried again this many times at a tenth the step.
const FINER_TRIES := 3
const FINER := 0.1
const MOST_PLACES := 3
## The colour of a single reading, and of each of fewer than `STEPS` readings, spread over the five.
const SPREAD_COLORS := {1: [2], 2: [0, 4], 3: [0, 2, 4], 4: [0, 1, 3, 4], 5: [0, 1, 2, 3, 4]}

const DEFINITIONS := {
	PASTURE: {"colors": [Color("e6d9ae"), Color("c0c07c"), Color("8ea257"), Color("5b7f3a"), Color("2f5a26")],
		"barren": true, "unit": "graze"},
	FORAGE: {"colors": [Color("ecdcb4"), Color("dbab84"), Color("bd7470"), Color("8d4562"), Color("571f49")],
		"barren": true, "unit": "food"},
	TEMPERATURE: {"colors": [Color("26456a"), Color("4d7f96"), Color("c9d0ba"), Color("d8a355"), Color("c26f37")],
		"signed": true, "least_step": 1.0, "unit": "°C", "end_format": "%s°"},
	MOISTURE: {"colors": [Color("e4dcc4"), Color("a9c3c4"), Color("6da0b8"), Color("3a75a3"), Color("1c4a7c")],
		"unit": "moisture"},
	ELEVATION: {"colors": [Color("3c4a3a"), Color("6d7452"), Color("a19566"), Color("cdbd93"), Color("f3ecdc")],
		"unit": "height"},
}

var key := ""
## The values where one colour gives way to the next.
var breaks: Array[float] = []
## The colour (of the five) of each span between the breaks; empty where nothing was read.
var slots: Array[int] = []
## The readings each of `slots` covers, from and to; one reading where the two are the same.
var spans: Array[Vector2] = []
## The least, the middle and the most of the known land.
var low := 0.0
var middle := 0.0
var high := 0.0
## Five different readings or more were there to cut: these steps hold while the overlay is on.
var settled := false
## How many times the steps have been cut.
var builds := 0
## The decimals a reading under 1 prints with.
var _places := 1
var _colors: Array = []


static func has(channel: String) -> bool:
	return DEFINITIONS.has(channel)


func clear() -> void:
	key = ""
	breaks.clear()
	slots.clear()
	spans.clear()
	low = 0.0
	middle = 0.0
	high = 0.0
	settled = false


func is_empty() -> bool:
	return slots.is_empty()


## Cut the steps for `channel` from `values`, the raw readings of the known hexes. A channel with
## nothing to read is still built, and empty.
func build(channel: String, values: PackedFloat32Array) -> void:
	clear()
	if not has(channel):
		return
	key = channel
	builds += 1
	var definition: Dictionary = DEFINITIONS[channel]
	_colors = definition["colors"]
	# Ground with none of it has its own key, off the steps.
	var barren := bool(definition.get("barren", false))
	var painted: Array[float] = []
	var pool: Array[float] = []
	for value in values:
		if not is_finite(value) or (barren and value <= 0.0):
			continue
		painted.append(value)
		if value > 0.0 or bool(definition.get("signed", false)):
			pool.append(value)
	if painted.is_empty():
		return
	painted.sort()
	pool.sort()
	if pool.is_empty():
		pool = painted
	low = painted.front()
	high = painted.back()
	middle = pool[pool.size() / 2]
	var distinct := _distinct(painted)
	_places = 1
	if distinct.size() <= STEPS:
		settled = distinct.size() == STEPS
		slots.assign(SPREAD_COLORS[distinct.size()])
		for value in distinct:
			spans.append(Vector2(value, value))
		for index in range(1, distinct.size()):
			breaks.append((distinct[index - 1] + distinct[index]) * 0.5)
		_places = _places_for([low, middle, high])
		return
	settled = true
	slots.assign(SPREAD_COLORS[STEPS])
	var cuts := _shares(pool)
	# Where one reading fills a share of the land or more, the steps are cut over the readings.
	if not _fills(cuts, painted):
		cuts = _shares(distinct)
	breaks = _rounded(cuts, pool, painted, float(definition.get("least_step", 0.0)))
	var edges: Array[float] = [low]
	edges.append_array(breaks)
	edges.append(high)
	for span in STEPS:
		spans.append(Vector2(edges[span], edges[span + 1]))
	_places = _places_for([low, middle, high])


## One decimal under 1, and more only where two different readings there would print alike.
static func _places_for(readings: Array[float]) -> int:
	for places in range(1, MOST_PLACES):
		var said := {}
		var alike := false
		for value in readings:
			if absf(value) < 1.0:
				var words := String.num(value, places).pad_decimals(places)
				alike = alike or (said.has(words) and said[words] != value)
				said[words] = value
		if not alike:
			return places
	return MOST_PLACES


static func _distinct(sorted: Array[float]) -> Array[float]:
	var out: Array[float] = []
	for value in sorted:
		if out.is_empty() or value > out.back():
			out.append(value)
	return out


static func _shares(sorted: Array[float]) -> Array[float]:
	var out: Array[float] = []
	for index in range(1, STEPS):
		out.append(sorted[index * sorted.size() / STEPS])
	return out


## Does every span between `cuts` hold a reading of `sorted`?
static func _fills(cuts: Array[float], sorted: Array[float]) -> bool:
	var from := -INF
	for index in cuts.size() + 1:
		var to := cuts[index] if index < cuts.size() else INF
		var at := sorted.bsearch(from)
		if at >= sorted.size() or sorted[at] >= to:
			return false
		from = to
	return true


## `cuts` rounded to readable numbers, as coarse as still leaves every step its land.
static func _rounded(cuts: Array[float], pool: Array[float], painted: Array[float], least: float) -> Array[float]:
	var last := pool.size() - 1
	var spread := pool[int(last * SPREAD_HIGH)] - pool[int(last * SPREAD_LOW)]
	if spread <= 0.0:
		spread = pool[last] - pool[0]
	var step := _nice_step(spread / NICE_DIVISIONS, least)
	for attempt in FINER_TRIES:
		var out: Array[float] = []
		for cut in cuts:
			out.append(snappedf(cut, step))
		if _fills(out, painted):
			return out
		step *= FINER
	return cuts


static func _nice_step(rough: float, least: float) -> float:
	if rough <= 0.0:
		return maxf(least, 1.0)
	var decade := pow(10.0, floorf(log(rough) / log(10.0)))
	for factor in NICE:
		if factor * decade >= rough:
			return maxf(factor * decade, least)
	return maxf(decade * NICE.back(), least)


## Which of the five colours `value` is painted.
func index_of(value: float) -> int:
	var span := 0
	for mark in breaks:
		if value >= mark:
			span += 1
	return slots[span] if span < slots.size() else 0


## Asked once a hex a frame, so the five are held.
func color_of(value: float) -> Color:
	return _colors[index_of(value)]


## All five of the channel's colours.
func colors() -> Array:
	return DEFINITIONS[key]["colors"] if has(key) else []


## The colours on the map, low to high.
func used_colors() -> Array:
	return slots.map(func(slot: int) -> Color: return colors()[slot])


## What each of `used_colors` covers, in words: `60 to 110 graze`.
func range_words() -> Array:
	var unit := String(DEFINITIONS[key]["unit"]) if has(key) else ""
	return spans.map(func(span: Vector2) -> String:
		if span.x == span.y:
			return "%s %s" % [figure(span.x), unit]
		# A narrow step under 1 takes the decimals its own two ends need.
		var places := maxi(_places, _places_for([span.x, span.y]))
		return "%s to %s %s" % [figure(span.x, places), figure(span.y, places), unit])


## The key's figures: low, middle, high; one where every reading is the same.
func figures() -> Array:
	if is_empty():
		return []
	if slots.size() == 1:
		return [figure(low)]
	return [figure(low), figure(middle), figure(high)]


## A reading as the key prints it: whole, but with decimals under 1.
func figure(value: float, places: int = 0) -> String:
	if value != 0.0 and absf(value) < 1.0:
		var decimals := places if places > 0 else _places
		return String.num(value, decimals).pad_decimals(decimals)
	return "%d" % roundi(value)
