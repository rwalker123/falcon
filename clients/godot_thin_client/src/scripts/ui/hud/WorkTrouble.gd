class_name WorkTrouble
extends RefCounted

## **The one thing shown big on the Work page**: nine rules in order, the first that holds for any of the
## page's bands, over one band or a whole group. Every line it draws is one the client already draws; the
## `MANY_IDLE_SHARE` of `HANDS_FREE` is the one figure set here.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")

## In the order they are asked.
enum Rule { FOOD_OUT, MORALE, PLACE_LOST, FOOD_FALLING, OUTPUT, ORDER_SHORT, PLACES_SHORT, BUILD_IDLE, HANDS_FREE, CALM }

## "Many hands free": at least this share of the band's working people.
const MANY_IDLE_SHARE := 0.25
## The rules that are real danger, drawn red.
const DANGER_RULES: Array[int] = [Rule.FOOD_OUT, Rule.MORALE, Rule.PLACE_LOST]


class Trouble:
	var rule: int = Rule.CALM
	## The bands the rule holds for, worst first. Empty on `CALM`.
	var matched: Array[Reads.Band] = []
	var worst: Reads.Band = null
	## The place about to be lost (`PLACE_LOST`), the soonest.
	var place: Reads.Place = null
	## Every place about to be lost (`PLACE_LOST`) or being built with nobody on it (`BUILD_IDLE`, where
	## `place` is the one furthest along), over all the bands.
	var lost: Array[Reads.Place] = []
	## The kind short of hands, or of kit (`PLACES_SHORT`), and by how much.
	var kind_id := ""
	var short := 0.0
	var kit := false
	## The order short (`ORDER_SHORT`), the most urgent.
	var order: Reads.Order = null

	func is_danger() -> bool:
		return DANGER_RULES.has(rule)


static func of(bands: Array[Reads.Band]) -> Trouble:
	for rule: int in [Rule.FOOD_OUT, Rule.MORALE, Rule.PLACE_LOST, Rule.FOOD_FALLING, Rule.OUTPUT,
			Rule.ORDER_SHORT, Rule.PLACES_SHORT, Rule.BUILD_IDLE, Rule.HANDS_FREE]:
		var matched: Array[Reads.Band] = []
		for band: Reads.Band in bands:
			if holds(rule, band):
				matched.append(band)
		if not matched.is_empty():
			return _trouble(rule, matched)
	var calm := Trouble.new()
	calm.worst = _least(bands, func(band: Reads.Band) -> float: return band.food.turns)
	return calm


static func holds(rule: int, band: Reads.Band) -> bool:
	match rule:
		Rule.FOOD_OUT:
			return band.food.critical or band.food.hungry
		Rule.MORALE:
			return band.morale < BandFoodStatus.critical_morale()
		Rule.PLACE_LOST:
			return not lost_places(band).is_empty()
		Rule.FOOD_FALLING:
			return band.food.running_down or land_short_food(band)
		Rule.PLACES_SHORT:
			return not short_kinds(band.places).is_empty()
		Rule.OUTPUT:
			return band.output < SourceForecast.OUTPUT_FULL - Reads.OUTPUT_EPSILON
		Rule.ORDER_SHORT:
			return band.orders.any(func(order: Reads.Order) -> bool: return order.is_short())
		Rule.BUILD_IDLE:
			return not stalled_places(band).is_empty()
		Rule.HANDS_FREE:
			return band.idle > 0 and float(band.idle) >= float(band.working_age) * MANY_IDLE_SHARE \
				and band.has_work_offered()
	return false


static func lost_places(band: Reads.Band) -> Array[Reads.Place]:
	var out: Array[Reads.Place] = []
	for place: Reads.Place in band.places:
		if place.warning_of(Reads.Warn.LOST) != null:
			out.append(place)
	return out


static func stalled_places(band: Reads.Band) -> Array[Reads.Place]:
	var out: Array[Reads.Place] = []
	for place: Reads.Place in band.places:
		if place.warning_of(Reads.Warn.NOBODY_BUILDING) != null:
			out.append(place)
	return out


## A food order falling because the land gives too little.
static func land_short_food(band: Reads.Band) -> bool:
	return band.orders.any(func(order: Reads.Order) -> bool:
		return order.kind == Reads.KIND_FOOD and order.falling and order.limit == HudOrdersVocab.LIMIT_LAND)


## `{kind_id: {hands, kit}}` short over `places`; a kind short of neither is left out.
static func short_kinds(places: Array[Reads.Place]) -> Dictionary:
	var out: Dictionary = {}
	for place: Reads.Place in places:
		for pair: Array in [["hands", Reads.Warn.SHORT_HANDS], ["kit", Reads.Warn.SHORT_KIT]]:
			var warning := place.warning_of(pair[1])
			if warning == null or warning.amount <= 0.0:
				continue
			if not out.has(place.kind_id):
				out[place.kind_id] = {"hands": 0.0, "kit": 0.0}
			out[place.kind_id][pair[0]] += warning.amount
	return out


## The band's short order the store calls most urgent; the page's order breaks a tie.
static func short_order(band: Reads.Band) -> Reads.Order:
	var found: Reads.Order = null
	for order: Reads.Order in band.orders:
		if not order.is_short():
			continue
		if found == null or order.urgency < found.urgency or (order.urgency == found.urgency
				and HudOrdersVocab.order_rank(order.kind) < HudOrdersVocab.order_rank(found.kind)):
			found = order
	return found


static func _trouble(rule: int, matched: Array[Reads.Band]) -> Trouble:
	var out := Trouble.new()
	out.rule = rule
	# A stable sort: bands as bad as each other keep the page's order.
	var keyed: Array = []
	for index in matched.size():
		keyed.append([_severity(rule, matched[index]), index])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] if not is_equal_approx(a[0], b[0]) else a[1] < b[1])
	for pair: Array in keyed:
		out.matched.append(matched[int(pair[1])])
	out.worst = out.matched[0]
	if rule == Rule.PLACE_LOST:
		for band: Reads.Band in out.matched:
			for place: Reads.Place in lost_places(band):
				out.lost.append(place)
				if out.place == null or place.warning_of(Reads.Warn.LOST).turns \
						< out.place.warning_of(Reads.Warn.LOST).turns:
					out.place = place
	if rule == Rule.BUILD_IDLE:
		for band: Reads.Band in out.matched:
			for place: Reads.Place in stalled_places(band):
				out.lost.append(place)
				if out.place == null or place.build_fraction > out.place.build_fraction:
					out.place = place
	if rule == Rule.ORDER_SHORT:
		out.order = short_order(out.worst)
	if rule == Rule.PLACES_SHORT:
		_lead_kind(out)
	return out


## The kind with the biggest shortage of hands or kit leads, over the bands that have it.
static func _lead_kind(out: Trouble) -> void:
	var sums: Dictionary = {}
	for band: Reads.Band in out.matched:
		var own := short_kinds(band.places)
		for kind_id: String in own:
			if not sums.has(kind_id):
				sums[kind_id] = {"hands": 0.0, "kit": 0.0}
			for unit: String in ["hands", "kit"]:
				sums[kind_id][unit] += own[kind_id][unit]
	for kind_id: String in sums:
		var size := maxf(sums[kind_id]["hands"], sums[kind_id]["kit"])
		if size > out.short:
			out.short = size
			out.kind_id = kind_id
			out.kit = sums[kind_id]["kit"] > sums[kind_id]["hands"]
	out.matched = out.matched.filter(func(band: Reads.Band) -> bool:
		return short_kinds(band.places).has(out.kind_id))
	out.worst = out.matched[0]
	for band: Reads.Band in out.matched:
		for place: Reads.Place in band.places:
			if place.kind_id == out.kind_id:
				out.lost.append(place)
				if out.place == null:
					out.place = place


## Lower is worse.
static func _severity(rule: int, band: Reads.Band) -> float:
	match rule:
		Rule.FOOD_OUT:
			# A band that went hungry is worse than any runway.
			return -1.0 if band.food.hungry else band.food.turns
		Rule.FOOD_FALLING:
			return band.food.turns
		Rule.MORALE:
			return band.morale
		Rule.PLACE_LOST:
			var soonest := INF
			for place: Reads.Place in lost_places(band):
				soonest = minf(soonest, float(place.warning_of(Reads.Warn.LOST).turns))
			return soonest
		Rule.OUTPUT:
			return band.output
		Rule.ORDER_SHORT:
			return float(short_order(band).urgency)
		Rule.BUILD_IDLE:
			return -float(stalled_places(band).size())
		Rule.PLACES_SHORT:
			var most := 0.0
			for entry: Dictionary in short_kinds(band.places).values():
				most = maxf(most, maxf(entry["hands"], entry["kit"]))
			return -most
		Rule.HANDS_FREE:
			return -float(band.idle)
	return 0.0


static func _least(bands: Array[Reads.Band], figure: Callable) -> Reads.Band:
	var found: Reads.Band = null
	for band: Reads.Band in bands:
		if found == null or float(figure.call(band)) < float(figure.call(found)):
			found = band
	return found
