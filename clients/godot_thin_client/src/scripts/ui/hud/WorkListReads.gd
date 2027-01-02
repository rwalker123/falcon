class_name WorkListReads
extends RefCounted

## **The Work page's numbers**: every place, order, store and stock of one band, and the same summed over a
## list of bands (tribe, city, faction). Data only: no text, no signals, no nodes. `WorkListModel` words it.
## It asks `HudBandLaborState` and the shared producers the old Work tab asks, and derives nothing new.

# Kinds of work, in the order the page lists them. Any other material is a kind under its own id.
const KIND_FOOD := "food"
const KIND_FARMS := "farms"
const KIND_GATHERING := "gathering"
const KIND_PENS := "pens"
const KIND_HERDS := "herds"
const KIND_HUNTS := "hunts"
const KIND_WOOD := "wood"
const KIND_STONE := "stone"
const KIND_FODDER := "fodder"
const KIND_ROADS := "roads"
const KIND_BUILDING := "building"
const WORK_ORDER: Array[String] = [KIND_FARMS, KIND_GATHERING, KIND_PENS, KIND_HERDS, KIND_HUNTS,
	KIND_WOOD, KIND_STONE, KIND_FODDER]
## The kinds whose places bring food.
const FOOD_KINDS: Array[String] = [KIND_FARMS, KIND_GATHERING, KIND_PENS, KIND_HERDS, KIND_HUNTS]
## A building's kind id: `building:<branch>:<rung>`.
const BUILDING_KIND_PREFIX := "building:"

## Every warning a place can carry, worst first: a place's and a row's one shown warning is the lowest value.
enum Warn {
	LOST, STARVING_PEN, NOBODY_BUILDING, MATERIAL_SHORT, UNDER_KEPT, BLOCKED, OVERDRAW, SHORT_KIT, SHORT_HANDS, ROT,
	PAYS_NOTHING, CANT_MAKE, OVERSTAFFED, FOREIGN_BUILD,
}

const NO_TURNS := -1
## `build_turns` where the sim states none.
const NO_ESTIMATE := -1
const NO_BAND := -1
## Output this close to full is full.
const OUTPUT_EPSILON := 0.005


## What the reads need that a band's dict does not carry.
class Context:
	var labor: HudBandLaborState = null
	## The ladder's rung catalog (`ladder_rungs`), for a rung's name and a branch's root.
	var rungs: Array = []
	## `{item id: display name}`.
	var item_names: Dictionary = {}


class Warning:
	var kind: int = Warn.UNDER_KEPT
	## Whole turns until it is lost (`LOST`), 0 = this turn, `NO_TURNS` where there is no count.
	var turns: int = NO_TURNS
	## Hands, units or a rate, by `kind`; 0 where the kind counts nothing.
	var amount: float = 0.0
	## Item or material ids.
	var items: Array[String] = []
	## The sim's own reason (`CANT_MAKE`), `""` otherwise.
	var reason := ""
	## The band building it (`FOREIGN_BUILD`).
	var band_id: int = NO_BAND

	func _init(of_kind: int, of_turns: int = NO_TURNS, of_amount: float = 0.0) -> void:
		kind = of_kind
		turns = of_turns
		amount = of_amount


## One place a band runs, or a thing it could build.
class Place:
	var band: int = NO_BAND
	var band_id: int = NO_BAND
	var kind_id := ""
	## The wire's labor kind (`forage`, `hunt`, `extract`, `tile`, `band`, `roadwork`).
	var labor_kind := ""
	var x := -1
	var y := -1
	var herd_id := ""
	var material := ""
	var branch := ""
	var rung := ""
	var hands := 0
	## `{account: per turn}`; `food`, `fodder` and material ids.
	var yields: Dictionary = {}
	var warnings: Array[Warning] = []
	var chief := false
	## The order that lists it (`chief` only).
	var order_kind := ""
	## The herd's species or the patch's food module, `""` otherwise.
	var subject := ""
	## What is grown here, `""` for none: the crop's id and its name.
	var crop := ""
	var crop_name := ""
	var distance := -1
	var bearing := ""
	var building := false
	## 0..1 of a build under way.
	var build_fraction := 0.0
	var builders := 0
	## A stored weight and what it holds at most (a store), both 0 elsewhere.
	var stored := 0.0
	var capacity := 0.0
	var offered := false
	var lent := 0
	## Whole turns until the build is done, `NO_ESTIMATE` without one.
	var build_turns := NO_ESTIMATE
	## The share of the source left standing, under 0 where nothing is (stone, a building, a road).
	var left_share := -1.0

	func worst() -> Warning:
		var found: Warning = null
		for warning: Warning in warnings:
			if found == null or warning.kind < found.kind \
					or (warning.kind == found.kind and warning.turns < found.turns):
				found = warning
		return found

	## What makes two bands' rows one work: the herd, or the hex and what stands on it. A band's own
	## improvement is its own.
	func work_key() -> String:
		if herd_id != "":
			return "herd:" + herd_id
		if labor_kind == HudConst.LABOR_KIND_BAND:
			return "band:%d:%s" % [band, branch]
		return "%s:%d,%d:%s%s" % [labor_kind, x, y, branch, material]

	func warning_of(of_kind: int) -> Warning:
		for warning: Warning in warnings:
			if warning.kind == of_kind:
				return warning
		return null


class Food:
	var stock := 0.0
	## `BandFoodStatus.UNLIMITED_TURNS` where food is not a limit.
	var turns := 0.0
	var brought := 0.0
	var eaten := 0.0
	var hungry := false
	var critical := false
	var running_down := false
	## The goal in turns, 0 where none is set.
	var goal_turns := 0


class Order:
	var band: int = NO_BAND
	var kind := ""
	var chief := true
	var hands := 0
	## What the orders' crews bring a turn.
	var take := 0.0
	var on_hand := 0.0
	var goal := 0
	var urgency: int = HudStoresVocab.URGENCY_ROUTINE
	var short_hands := 0
	## Every working hand of the band that holds it.
	var working := 0
	## The named limit (`HudOrdersVocab.LIMIT_KEY`).
	var limit := ""
	var limit_count := 0
	var limit_item := ""
	var kit_held := false
	var falling := false

	## Is it short of hands or kit (ground that gives no more is neither)?
	func is_short() -> bool:
		return chief and limit != HudOrdersVocab.LIMIT_LAND and (short_hands > 0 or kit_held)


class Band:
	var entity: int = NO_BAND
	var band_id: int = NO_BAND
	var name := ""
	## The band's wire dict, for the shared producers the words come from.
	var source: Dictionary = {}
	## Every place run, the elders' among them.
	var places: Array[Place] = []
	var orders: Array[Order] = []
	## Improvements offered and not built.
	var offered: Array[Place] = []
	## `{material: amount on hand}`.
	var stock: Dictionary = {}
	var food: Food = null
	var morale := 1.0
	var morale_delta := 0.0
	var output := 1.0
	var idle := 0
	## The places in reach that nobody works; read only where hands are free.
	var free: Array[Place] = []
	var working_age := 0
	var has_leader := false
	var council := false
	var leader_name := ""
	var faction := 0
	var road_hands := 0
	## The road pool's unpaid work a turn, and whether the band keeps roads it cannot see.
	var road_shortfall := 0.0
	var roads_unseen := false

	func order_of(kind: String) -> Order:
		for order: Order in orders:
			if order.kind == kind:
				return order
		return null

	## Anything someone could be put to.
	func has_work_offered() -> bool:
		if not offered.is_empty():
			return true
		for place: Place in places:
			if place.warning_of(Warn.SHORT_HANDS) != null:
				return true
		return false


## One kind of work over one band or many.
class Kind:
	var id := ""
	var hands := 0
	var yields: Dictionary = {}
	var places: Array[Place] = []
	## Band entities that run it, in the bands' order.
	var bands: Array[int] = []


## An order summed over bands.
class OrderSum:
	var kind := ""
	var hands := 0
	var take := 0.0
	var on_hand := 0.0
	var goal := 0
	var short_hands := 0
	var orders: Array[Order] = []
	var bands: Array[int] = []

	func any_chief() -> bool:
		return orders.any(func(order: Order) -> bool: return order.chief)


# ---- one band -------------------------------------------------------------------------------------

static func read_band(ctx: Context, band: Dictionary) -> Band:
	var out := Band.new()
	out.entity = int(band.get("entity", NO_BAND))
	out.band_id = int(band.get("band_id", HudConst.NO_BAND_ID))
	out.name = HudFormat.band_name(band)
	out.source = band
	out.morale = float(band.get("morale", 1.0))
	out.morale_delta = float(band.get("morale_delta", 0.0))
	out.output = float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
	# One merged map for the whole band: building it walks every assignment.
	var merged := ctx.labor.effective_worker_map(band)
	out.idle = ctx.labor.people_idle(band, merged)
	if out.idle > 0:
		out.free = free_places(ctx, band)
	out.working_age = int(band.get("working_age", 0))
	out.faction = int(band.get("faction", HudConst.PLAYER_FACTION_ID))
	out.has_leader = HudOrdersVocab.has_leader(band)
	out.council = HudOrdersVocab.is_council(band)
	out.leader_name = String(band.get("leader_name", "")).strip_edges()
	_read_sources(ctx, band, merged, out)
	_read_tiles(ctx, band, merged, out)
	_read_improvements(ctx, band, merged, out)
	_read_roads(ctx, band, out)
	_read_orders(band, out)
	_read_food(band, out)
	_read_stock(band, out)
	return out


static func read_bands(ctx: Context, bands: Array) -> Array[Band]:
	var out: Array[Band] = []
	for band: Variant in bands:
		if band is Dictionary:
			out.append(read_band(ctx, band))
	return out


# ---- works -----------------------------------------------------------------------------------------

## `places` gathered by work, in the order first met: one group a work, however many bands run it.
static func works_of(places: Array) -> Array:
	var groups: Dictionary = {}
	for place: Place in places:
		var key := place.work_key()
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(place)
	return groups.values()


static func work_count(places: Array) -> int:
	var keys: Dictionary = {}
	for place: Place in places:
		keys[place.work_key()] = true
	return keys.size()


## The builders on a work: they are the work's, so each band's row says the same ones.
static func builders_on(work: Array) -> int:
	var most := 0
	for place: Place in work:
		most = maxi(most, place.builders)
	return most


# ---- sums ------------------------------------------------------------------------------------------

## Places grouped by kind, the elders' left out when `yours_only`. Only kinds with a place.
static func kinds_of(bands: Array[Band], yours_only: bool = true) -> Dictionary:
	var out: Dictionary = {}
	for band: Band in bands:
		for place: Place in band.places:
			if yours_only and place.chief:
				continue
			var kind: Kind = out.get(place.kind_id)
			if kind == null:
				kind = Kind.new()
				kind.id = place.kind_id
				out[kind.id] = kind
			kind.places.append(place)
			kind.hands += place.hands
			for account: String in place.yields:
				kind.yields[account] = float(kind.yields.get(account, 0.0)) + float(place.yields[account])
			if not kind.bands.has(band.entity):
				kind.bands.append(band.entity)
	# A road pool's hands and its trouble stand on the pool, not on any one road.
	for band: Band in bands:
		if band.road_hands > 0 or band.road_shortfall > 0.0:
			var roads: Kind = out.get(KIND_ROADS)
			if roads == null:
				roads = Kind.new()
				roads.id = KIND_ROADS
				out[KIND_ROADS] = roads
			roads.hands += band.road_hands
			if not roads.bands.has(band.entity):
				roads.bands.append(band.entity)
	return out


static func orders_of(bands: Array[Band]) -> Dictionary:
	var out: Dictionary = {}
	for band: Band in bands:
		for order: Order in band.orders:
			var sum: OrderSum = out.get(order.kind)
			if sum == null:
				sum = OrderSum.new()
				sum.kind = order.kind
				out[order.kind] = sum
			sum.orders.append(order)
			sum.bands.append(band.entity)
			sum.hands += order.hands
			sum.take += order.take
			sum.on_hand += order.on_hand
			sum.goal += order.goal
			sum.short_hands += order.short_hands
	return out


static func stock_of(bands: Array[Band]) -> Dictionary:
	var out: Dictionary = {}
	for band: Band in bands:
		for material: String in band.stock:
			out[material] = float(out.get(material, 0.0)) + float(band.stock[material])
	return out


# ---- forage, hunt and deposit rows -----------------------------------------------------------------

static func _read_sources(ctx: Context, band: Dictionary, merged: Dictionary, out: Band) -> void:
	var wire := _wire_rows(ctx, band)
	for key: Variant in merged:
		var row: Dictionary = (merged[key] as Dictionary).duplicate()
		var sent: Dictionary = wire.get(key, {})
		var kind := String(row.get("kind", "")).to_lower()
		# What the merged map does not carry: the order that lists an elders' row, and a dig's material.
		row[HudOrdersVocab.ROW_ORDER_KIND_KEY] = HudOrdersVocab.row_order_kind(sent)
		if kind == HudConst.LABOR_KIND_EXTRACT:
			row["material"] = String(key).get_slice(":", 2)
		var workers := int(row.get("workers", 0))
		var pending := bool(row.get("pending", false))
		var standing := workers > 0 or pending or HudWorkVocab.row_homeward_workers(row) > 0 \
			or bool(row.get("move_with_herd", false))
		match kind:
			SourceForecast.LABOR_KIND_FORAGE, SourceForecast.LABOR_KIND_HUNT:
				if standing or HudBandLaborState.is_staffed_row(kind):
					out.places.append(_source_place(ctx, band, row, kind))
			HudConst.LABOR_KIND_EXTRACT:
				out.places.append(_deposit_place(ctx, band, row))


## `{pending key: wire assignment}` of the band's rows.
static func _wire_rows(ctx: Context, band: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for entry: Variant in ctx.labor.labor_assignments_of(band):
		if not (entry is Dictionary):
			continue
		var a: Dictionary = entry
		var kind := String(a.get("kind", "")).strip_edges().to_lower()
		out[ctx.labor.pending_key(kind, int(a.get("target_x", -1)), int(a.get("target_y", -1)),
			String(a.get("fauna_id", "")), String(a.get("material", "")))] = a
	return out


static func _new_place(ctx: Context, band: Dictionary, labor_kind: String, x: int, y: int) -> Place:
	var place := Place.new()
	place.band = int(band.get("entity", NO_BAND))
	place.band_id = int(band.get("band_id", HudConst.NO_BAND_ID))
	place.labor_kind = labor_kind
	place.x = x
	place.y = y
	var camp := SourceForecast.band_tile(band)
	if x >= 0 and y >= 0 and camp.x >= 0 and camp.y >= 0:
		place.distance = SourceForecast.hex_distance_wrapped(camp.x, camp.y, x, y,
			ctx.labor.grid_width(), ctx.labor.wrap_horizontal())
		place.bearing = SourceForecast.compass_bearing(camp.x, camp.y, x, y, ctx.labor.grid_width(),
			ctx.labor.wrap_horizontal())
	return place


static func _note_crop(place: Place, patch: Dictionary) -> void:
	place.crop = String(patch.get("committed_species", ""))
	place.crop_name = String(patch.get("committed_display_name", ""))


## The places in `band`'s reach that none of the player's bands works, nearest first: plants, herds,
## wood and stone. `food_only` leaves out what gives no food.
static func free_places(ctx: Context, band: Dictionary, food_only: bool = false) -> Array[Place]:
	var out: Array[Place] = []
	var camp := SourceForecast.band_tile(band)
	var reach := int(band.get("work_range", 0))
	if camp.x < 0 or camp.y < 0 or reach <= 0:
		return out
	var worked := _worked_sources(ctx)
	var patches: Dictionary = ctx.labor.forage_patch_lookup()
	for at: Vector2i in patches:
		var patch: Dictionary = patches[at]
		if absi(at.y - camp.y) > reach or worked.has(_source_key(SourceForecast.LABOR_KIND_FORAGE, at.x, at.y, "")) \
				or _belongs_to_another(patch):
			continue
		var place := _new_place(ctx, band, SourceForecast.LABOR_KIND_FORAGE, at.x, at.y)
		var site: Dictionary = ctx.labor.food_module_by_tile().get(at, {})
		place.subject = String(site.get("module", ""))
		place.kind_id = KIND_GATHERING
		_note_crop(place, patch)
		out.append(place)
	for herd: Dictionary in ctx.labor.world_herds():
		var id := String(herd.get("id", ""))
		var y := int(herd.get("y", -1))
		if id == "" or absi(y - camp.y) > reach or _belongs_to_another(herd) \
				or worked.has(_source_key(SourceForecast.LABOR_KIND_HUNT, -1, -1, id)):
			continue
		var place := _new_place(ctx, band, SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), y)
		place.herd_id = id
		place.subject = String(herd.get("species", herd.get("label", "")))
		place.kind_id = KIND_HUNTS
		out.append(place)
	if not food_only:
		for deposit: Dictionary in ctx.labor.deposits():
			var x := int(deposit.get("x", -1))
			var y := int(deposit.get("y", -1))
			var material := String(deposit.get("material", ""))
			if material == "" or absi(y - camp.y) > reach or _belongs_to_another(deposit) \
					or worked.has(_source_key(HudConst.LABOR_KIND_EXTRACT, x, y, material)):
				continue
			var place := _new_place(ctx, band, HudConst.LABOR_KIND_EXTRACT, x, y)
			place.material = material
			place.kind_id = material
			out.append(place)
	out = out.filter(func(place: Place) -> bool: return place.distance >= 0 and place.distance <= reach)
	out.sort_custom(func(a: Place, b: Place) -> bool: return a.distance < b.distance)
	return out


static func _belongs_to_another(source: Dictionary) -> bool:
	return bool(source.get("has_owner", false)) and int(source.get("owner", -1)) != HudConst.PLAYER_FACTION_ID


static func _source_key(kind: String, x: int, y: int, id: String) -> String:
	return "%s:%d,%d:%s" % [kind, x, y, id]


## What any of the player's bands has hands on.
static func _worked_sources(ctx: Context) -> Dictionary:
	var out: Dictionary = {}
	for band: Dictionary in ctx.labor.player_bands():
		for row: Dictionary in HudBandLaborState.labor_assignments_of(band):
			if int(row.get("workers", 0)) <= 0 and not bool(row.get("move_with_herd", false)):
				continue
			var kind := String(row.get("kind", "")).to_lower()
			if kind == SourceForecast.LABOR_KIND_HUNT:
				out[_source_key(kind, -1, -1, String(row.get("herd_id", "")))] = true
			elif kind == SourceForecast.LABOR_KIND_FORAGE:
				out[_source_key(kind, int(row.get("x", -1)), int(row.get("y", -1)), "")] = true
			elif kind == HudConst.LABOR_KIND_EXTRACT:
				out[_source_key(kind, int(row.get("x", -1)),
					int(row.get("y", -1)), String(row.get("material", "")))] = true
	return out


static func _source_place(ctx: Context, band: Dictionary, row: Dictionary, kind: String) -> Place:
	var herd_id := String(row.get("herd_id", ""))
	var x := int(row.get("x", -1))
	var y := int(row.get("y", -1))
	var source: Dictionary = {}
	if kind == SourceForecast.LABOR_KIND_HUNT:
		source = ctx.labor.find_world_herd(herd_id)
		# Herds move, so where it stands now beats where it was sent.
		x = int(source.get("x", x))
		y = int(source.get("y", y))
	else:
		source = ctx.labor.forage_patch_lookup().get(Vector2i(x, y), {})
	var place := _new_place(ctx, band, kind, x, y)
	place.herd_id = herd_id
	var workers := int(row.get("workers", 0))
	var need_row := kind == SourceForecast.LABOR_KIND_HUNT and bool(row.get("move_with_herd", false))
	place.chief = HudOrdersVocab.row_is_chiefs(row)
	place.order_kind = HudOrdersVocab.row_order_kind(row) if place.chief else ""
	place.lent = int(row.get("lent_to_hunt", 0))
	# A hunt by need is the hunters out; the hands a row has lent to it are counted there, not here.
	place.hands = int(row.get("muster_crew", 0)) if need_row else maxi(workers - place.lent, 0)
	place.left_share = float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))
	if kind == SourceForecast.LABOR_KIND_HUNT:
		place.subject = String(source.get("species", source.get("label", "")))
	else:
		var site: Dictionary = ctx.labor.food_module_by_tile().get(Vector2i(x, y), {})
		place.subject = String(site.get("module", ""))
		_note_crop(place, ctx.labor.forage_patch_lookup().get(Vector2i(x, y), {}))
	var leaves_kill := kind == SourceForecast.LABOR_KIND_HUNT and place.distance >= 0 \
		and SourceForecast.leaves_the_kill(bool(row.get("leave_kill", false)),
			float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)),
			place.distance > int(band.get("work_range", 0)))
	var readout_row := row
	if leaves_kill:
		readout_row = row.duplicate()
		readout_row[SourceForecast.ROW_LEAVES_KILL_KEY] = true
	var ceilings := SourceForecast.worked_row_ceilings(kind, row, source)
	var ceiling: int = ceilings[0]
	var read := SourceForecast.source_yield_readout(readout_row, kind, ceilings[1])
	var party := SourceForecast.party_readout(row)
	var food := float(read.get("rate", 0.0))
	if SourceForecast.party_is_posted(party) and not leaves_kill:
		food = float(party[SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY])
	_add_yield(place, HudOrdersVocab.KIND_FOOD, food)
	_add_yield(place, HudOrdersVocab.KIND_FODDER, float(read.get("fodder_rate", 0.0)))
	for entry: Dictionary in read.get("material_rows", []):
		_add_yield(place, String(entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY]),
			float(entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]))
	place.kind_id = _source_kind_id(kind, source, place.yields)
	var improvement := String(row.get("improvement", "")).to_lower()
	_note_build(place, kind, source, improvement)
	_note_keeping(place, source, row)
	if kind == SourceForecast.LABOR_KIND_HUNT and PenStatus.herd_is_starving(source):
		place.warnings.append(Warning.new(Warn.STARVING_PEN))
	if bool(read.get("warn", false)):
		place.warnings.append(Warning.new(Warn.OVERDRAW))
	_note_gear(ctx, band, place, row, not need_row, workers)
	_note_rot(place, party)
	if not leaves_kill and ceiling != SourceForecast.MAX_USEFUL_UNBOUNDED and workers > ceiling:
		place.warnings.append(Warning.new(Warn.OVERSTAFFED, NO_TURNS, workers - ceiling))
	if kind == SourceForecast.LABOR_KIND_HUNT and place.rung == SourceForecast.IMPROVEMENT_CORRAL \
			and pen_pays_nothing(source, float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)), band):
		place.warnings.append(Warning.new(Warn.PAYS_NOTHING))
	# A place about to be lost is never also said to have too many hands.
	if place.warning_of(Warn.LOST) != null:
		place.warnings = place.warnings.filter(
			func(warning: Warning) -> bool: return warning.kind != Warn.OVERSTAFFED)
	return place


## Which kind a forage or hunt place is, by the rung it stands on.
static func _source_kind_id(kind: String, source: Dictionary, yields: Dictionary) -> String:
	var held := SourceForecast.standing_improvement(source, HudComposeVocab.BARE_FORECAST_PREFIX) \
		if not source.is_empty() else SourceForecast.IMPROVEMENT_NONE
	if kind == SourceForecast.LABOR_KIND_HUNT:
		if RungQuotes.is_enclosed(source):
			return KIND_PENS
		return KIND_HERDS if held == SourceForecast.IMPROVEMENT_TAME \
			or held == SourceForecast.IMPROVEMENT_CORRAL else KIND_HUNTS
	if float(yields.get(HudOrdersVocab.KIND_FOOD, 0.0)) < SourceForecast.FOOD_FLOW_MIN \
			and float(yields.get(HudOrdersVocab.KIND_FODDER, 0.0)) >= SourceForecast.FODDER_FLOW_MIN:
		return KIND_FODDER
	return KIND_FARMS if held != SourceForecast.IMPROVEMENT_NONE else KIND_GATHERING


static func _add_yield(place: Place, account: String, amount: float) -> void:
	if amount >= SourceForecast.FOOD_FLOW_MIN:
		place.yields[account] = float(place.yields.get(account, 0.0)) + amount


static func _note_build(place: Place, kind: String, source: Dictionary, improvement: String) -> void:
	if source.is_empty():
		return
	var building := RungGates.leg_in_progress(source, RungGates.rung_in_progress(kind, source, improvement))
	var foreign := RungQuotes.foreign_owner(source, HudComposeVocab.BARE_FORECAST_PREFIX)
	if foreign != RungQuotes.NO_FOREIGN_OWNER:
		if not building.is_empty():
			var other := Warning.new(Warn.FOREIGN_BUILD, NO_TURNS, float(building.get("progress", 0.0)))
			other.band_id = RungQuotes.builder_band(source, HudComposeVocab.BARE_FORECAST_PREFIX)
			place.warnings.append(other)
		return
	# A meter left part-way with nothing declared on it is not being built.
	if building.is_empty() or (improvement == SourceForecast.IMPROVEMENT_NONE
			and not SourceForecast.build_is_declared(source, HudComposeVocab.BARE_FORECAST_PREFIX)):
		return
	place.building = true
	place.rung = String(building.get("policy", ""))
	place.build_fraction = float(building.get("progress", 0.0))
	_note_builders(place, source, HudComposeVocab.BARE_FORECAST_PREFIX)


## Who is on a build under way and how long it has left; nobody on it is a warning.
static func _note_builders(place: Place, source: Dictionary, prefix: String) -> void:
	place.builders = SourceForecast.build_crew_staffed(source, prefix)
	place.build_turns = SourceForecast.build_turns_remaining(source, prefix)
	_note_unmanned(place)


static func _note_unmanned(place: Place) -> void:
	# A build ordered this turn has not been looked at yet: nobody is on it for no reason of the player's.
	if place.building and place.builders <= 0 and place.build_turns != SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED:
		place.warnings.append(Warning.new(Warn.NOBODY_BUILDING))


## A source losing its rung: under-kept in work or short of a good, with its turns where the sim counts.
static func _note_keeping(place: Place, source: Dictionary, row: Dictionary) -> void:
	if source.is_empty():
		return
	var demand := SourceForecast.material_payoff_rows(
		row.get(SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_DEMAND_KEY, []))
	var supplied := SourceForecast.material_payoff_rows(
		row.get(SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_SUPPLIED_KEY, []))
	var short_goods := HudWorkVocab.material_short_note(demand, supplied) != ""
	if not short_goods and not SourceForecast.is_under_kept(source, HudComposeVocab.BARE_FORECAST_PREFIX):
		return
	var goods: Array[String] = []
	if short_goods:
		var paid: Dictionary = {}
		for entry: Dictionary in supplied:
			paid[entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY]] = entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]
		for entry: Dictionary in demand:
			var id := String(entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY])
			if float(paid.get(id, 0.0)) < float(entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]):
				goods.append(id)
	var state := SourceForecast.upkeep_state(source, HudComposeVocab.BARE_FORECAST_PREFIX)
	var warning: Warning
	# The row may carry no goods where the source's own bill does: that is why it is being lost.
	if goods.is_empty() and bool(state.get("at_risk", false)):
		goods = _unpaid_goods(source)
	if bool(state.get("at_risk", false)):
		warning = Warning.new(Warn.LOST, int(state.get("grace", 0)))
	else:
		warning = Warning.new(Warn.MATERIAL_SHORT if short_goods else Warn.UNDER_KEPT)
	warning.items = goods
	place.warnings.append(warning)


static func _unpaid_goods(source: Dictionary) -> Array[String]:
	var paid: Dictionary = {}
	for entry: Dictionary in SourceForecast.upkeep_material_supplied(source, HudComposeVocab.BARE_FORECAST_PREFIX):
		paid[entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY]] = entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]
	var out: Array[String] = []
	for entry: Dictionary in SourceForecast.upkeep_material_demand(source, HudComposeVocab.BARE_FORECAST_PREFIX):
		var id := String(entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY])
		if float(paid.get(id, 0.0)) < float(entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]):
			out.append(id)
	return out


## Short of kit or hands, and the items the band cannot make.
static func _note_gear(ctx: Context, band: Dictionary, place: Place, row: Dictionary,
		counts_hands: bool, workers: int = NO_ESTIMATE) -> void:
	var toe: Array = row.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, [])
	var short_items := HudWorkVocab.toe_short_by_item(toe)
	var bare_idle := int(row.get("bare_idle", 0)) != 0
	var short := 0
	if counts_hands:
		short = HudWorkVocab.crew_shortfall(workers if workers >= 0 else place.hands,
			int(row.get("max_workers", 0)),
			int(row.get("useful_crew", 0)), bare_idle, int(row.get("hold_crew", 0)))
		short = maxi(short, 0)
	if not short_items.is_empty() or (short > 0 and bare_idle):
		var count := 0.0
		for item: String in short_items:
			count = maxf(count, float(short_items[item]))
		var kit := Warning.new(Warn.SHORT_KIT, NO_TURNS, maxf(ceilf(count), float(short)))
		for item: String in short_items:
			kit.items.append(item)
		place.warnings.append(kit)
	elif short > 0:
		place.warnings.append(Warning.new(Warn.SHORT_HANDS, NO_TURNS, short))
	for item: String in HudWorkVocab.toe_short_item_ids(toe):
		var reason := HudCraftingVocab.make_reason(band, item).strip_edges()
		if not HudCraftingVocab.can_make(band, item) and reason != "" and ctx.item_names.has(item):
			var cannot := Warning.new(Warn.CANT_MAKE)
			cannot.items = [item]
			cannot.reason = reason
			place.warnings.append(cannot)


static func _note_rot(place: Place, party: Dictionary) -> void:
	if not SourceForecast.party_is_posted(party):
		return
	var spoiled := float(party[SourceForecast.ASSIGNMENT_SPOILED_RATE_HOME_KEY])
	if spoiled >= SourceForecast.FOOD_FLOW_MIN:
		place.warnings.append(Warning.new(Warn.ROT, NO_TURNS, spoiled))


## Would a pen round this herd bring `band` no food at `floor_share`?
static func pen_pays_nothing(source: Dictionary, floor_share: float, band: Dictionary,
		prefix: String = HudComposeVocab.BARE_FORECAST_PREFIX) -> bool:
	var deal := SourceForecast.improvement_forecast(source, SourceForecast.SOURCE_KIND_HERD, prefix,
		floor_share, SourceForecast.IMPROVEMENT_CORRAL)
	return not deal.is_empty() and bool(deal.get("enclosing", false)) and float(deal["payoff"]) \
		* float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL)) < SourceForecast.FOOD_FLOW_MIN


static func _deposit_place(ctx: Context, band: Dictionary, row: Dictionary) -> Place:
	var x := int(row.get("x", -1))
	var y := int(row.get("y", -1))
	var material := String(row.get("material", ""))
	var assignment := ctx.labor.extract_assignment_of(band, x, y, material)
	var deposit := ctx.labor.find_deposit(x, y, material)
	var place := _new_place(ctx, band, HudConst.LABOR_KIND_EXTRACT, x, y)
	place.material = material
	place.kind_id = material
	var workers := int(row.get("workers", 0))
	place.chief = HudOrdersVocab.row_is_chiefs(row)
	place.order_kind = HudOrdersVocab.row_order_kind(row) if place.chief else ""
	place.lent = int(row.get("lent_to_hunt", 0))
	place.hands = maxi(workers - place.lent, 0)
	place.branch = HudDepositVocab.branch_of(deposit)
	if place.material != KIND_STONE:
		place.left_share = float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))
	for entry: Dictionary in SourceForecast.material_payoff_rows(
			row.get(SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY, [])):
		_add_yield(place, String(entry[SourceForecast.MATERIAL_PAYOFF_ID_KEY]),
			float(entry[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]))
	_note_keeping(place, deposit, row)
	place.building = HudDepositVocab.is_queued(deposit) if not deposit.is_empty() else false
	if place.building:
		place.build_fraction = HudDepositVocab.build_fraction_of(deposit)
		_note_builders(place, deposit, SourceForecast.BARE_SOURCE_PREFIX)
	_note_gear(ctx, band, place, row, true, workers)
	var useful := HudDepositVocab.published_useful_cutters(assignment)
	if useful > 0 and workers > useful:
		place.warnings.append(Warning.new(Warn.OVERSTAFFED, NO_TURNS, workers - useful))
	_note_rot(place, SourceForecast.party_readout(row))
	return place


# ---- stores and monuments --------------------------------------------------------------------------

## A tile crew's place: the store or monument it raises or keeps.
static func _read_tiles(ctx: Context, band: Dictionary, merged: Dictionary, out: Band) -> void:
	for assignment: Dictionary in ctx.labor.tile_assignments_of(band):
		var x := int(assignment.get("target_x", -1))
		var y := int(assignment.get("target_y", -1))
		var branch := String(assignment.get("branch", ""))
		var tile := ctx.labor.tile_improvement_at(x, y, branch)
		var place := _new_place(ctx, band, HudConst.LABOR_KIND_TILE, x, y)
		place.branch = branch
		var key := ctx.labor.pending_key(HudConst.LABOR_KIND_TILE, x, y, "", branch)
		place.hands = int(merged.get(key, {}).get("workers", int(assignment.get("workers", 0))))
		var root := HudRouteVocab.branch_root_key(ctx.rungs, branch)
		if HudStorageVocab.is_store_branch(band, branch):
			var store := HudStorageVocab.tile_store_row(tile, HudStorageVocab.store_rung_key(band, branch), root)
			place.rung = String(store["rung_key"])
			place.building = int(store["state"]) == HudStorageVocab.StoreState.BUILDING
		else:
			var queued := bool(tile.get("is_queued", false))
			var wanted := String(tile.get(HudStorageVocab.BUILD_DESTINATION_KEY if queued else "current_rung", ""))
			if wanted == "":
				wanted = String(tile.get("current_rung", root))
			place.rung = wanted.split(HudStorageVocab.RUNG_ID_SEPARATOR)[-1]
			place.building = queued
		place.kind_id = building_kind(branch, place.rung)
		place.build_fraction = float(tile.get("build_fraction", 0.0)) if place.building else 0.0
		_note_builders(place, tile, SourceForecast.BARE_SOURCE_PREFIX)
		place.stored = float(HudWorkVocab.stored_amount(tile))
		place.capacity = float(tile.get("store_capacity", 0.0))
		_note_keeping(place, tile, assignment)
		_note_gear(ctx, band, place, assignment, true)
		out.places.append(place)


static func building_kind(branch: String, rung_id: String) -> String:
	return "%s%s:%s" % [BUILDING_KIND_PREFIX, branch, rung_id]


## `[branch, rung id]` of a building kind.
static func building_parts(kind_id: String) -> Array[String]:
	var parts := kind_id.trim_prefix(BUILDING_KIND_PREFIX).split(":")
	return [parts[0], parts[1] if parts.size() > 1 else ""]


static func _read_improvements(ctx: Context, band: Dictionary, merged: Dictionary, out: Band) -> void:
	var held: Dictionary = {}
	for assignment: Dictionary in ctx.labor.band_improvement_assignments_of(band):
		var branch := String(assignment.get("branch", ""))
		held[branch] = true
		var place := _band_improvement(ctx, band, merged, branch, assignment)
		if place.offered:
			out.offered.append(place)
		else:
			out.places.append(place)
	# What the band knows how to raise and has no crew on, and what it holds with none.
	for save: Variant in band.get(HudStorageVocab.STORAGE_SAVES_KEY, []):
		if not (save is Dictionary):
			continue
		var branch := HudStorageVocab.rung_branch(String((save as Dictionary).get(HudStorageVocab.RUNG_KEY, "")))
		if held.has(branch) or not HudStorageVocab.is_known_unheld_band_store(band, branch):
			continue
		held[branch] = true
		var place := _band_improvement(ctx, band, merged, branch, {})
		if place.offered:
			out.offered.append(place)
		else:
			out.places.append(place)


static func _band_improvement(ctx: Context, band: Dictionary, merged: Dictionary, branch: String,
		assignment: Dictionary) -> Place:
	var place := _new_place(ctx, band, HudConst.LABOR_KIND_BAND, -1, -1)
	place.branch = branch
	place.rung = HudStorageVocab.store_rung_key(band, branch)
	place.kind_id = building_kind(branch, place.rung)
	var key := ctx.labor.pending_key(HudConst.LABOR_KIND_BAND, -1, -1, "", branch)
	place.hands = int(merged.get(key, {}).get("workers", int(assignment.get("workers", 0))))
	var state := HudStorageVocab.band_store_state(band, branch) \
		if HudStorageVocab.is_store_branch(band, branch) else HudStorageVocab.StoreState.BUILT
	var stopped := ctx.labor.pending_unqueues_for(int(band.get("entity", NO_BAND))).has(key)
	if stopped and state == HudStorageVocab.StoreState.BUILDING:
		state = HudStorageVocab.StoreState.NOT_BUILT
	place.offered = state == HudStorageVocab.StoreState.NOT_BUILT
	place.building = state == HudStorageVocab.StoreState.BUILDING
	if place.building:
		place.build_fraction = maxf(HudStorageVocab.band_build_fraction(band, branch), 0.0)
		place.builders = HudStorageVocab.band_builders_staffed(band, branch)
		place.hands = maxi(place.hands, place.builders)
		_note_unmanned(place)
		if HudStorageVocab.band_blocked_on_materials(band, branch):
			var save := HudStorageVocab.save_of(band, branch)
			var blocked := Warning.new(Warn.BLOCKED, NO_TURNS,
				float(save.get(HudStorageVocab.MATERIAL_NEEDED_KEY, 0.0)))
			blocked.items = [String(save.get(HudStorageVocab.MATERIAL_ID_KEY, ""))]
			place.warnings.append(blocked)
	if not assignment.is_empty():
		_note_gear(ctx, band, place, assignment, true)
	return place


# ---- roads ----------------------------------------------------------------------------------------

static func _read_roads(ctx: Context, band: Dictionary, out: Band) -> void:
	out.road_hands = int(ctx.labor.effective_role_workers(band, HudConst.LABOR_KIND_ROADWORK).get("workers", 0))
	var pool := ctx.labor.roadwork_pool_state(band)
	out.road_shortfall = float(pool.get("shortfall", 0.0))
	var seen := 0
	for road_variant: Variant in ctx.labor.roads():
		if not (road_variant is Dictionary):
			continue
		var road: Dictionary = road_variant
		if not HudRouteVocab.has_keeper(road) or HudRouteVocab.keeper_band_id_of(road) != out.band_id:
			continue
		var tile := HudRouteVocab.tile_of(road)
		if tile.x < 0 or tile.y < 0:
			continue
		seen += 1
		var place := _new_place(ctx, band, HudConst.LABOR_KIND_ROADWORK, tile.x, tile.y)
		place.kind_id = KIND_ROADS
		place.branch = HudRouteVocab.ROAD_BRANCH
		place.rung = HudRouteVocab.rung_of(road)
		place.building = SourceForecast.build_is_declared(road, SourceForecast.BARE_SOURCE_PREFIX)
		if place.building:
			place.build_fraction = HudRouteVocab.build_fraction_of(road)
			_note_builders(place, road, SourceForecast.BARE_SOURCE_PREFIX)
		if HudRouteVocab.is_keeping_short(road):
			var state := SourceForecast.upkeep_state(road, SourceForecast.BARE_SOURCE_PREFIX)
			if HudRouteVocab.is_at_risk(road):
				place.warnings.append(Warning.new(Warn.LOST, int(state.get("grace", 0))))
			else:
				place.warnings.append(Warning.new(Warn.UNDER_KEPT))
		out.places.append(place)
	out.roads_unseen = seen == 0 and SourceForecast.has_upkeep(pool)


# ---- orders, food, stock ---------------------------------------------------------------------------

static func _read_orders(band: Dictionary, out: Band) -> void:
	for entry: Dictionary in HudOrdersVocab.shown_orders(band):
		var order := Order.new()
		order.band = out.entity
		order.kind = String(entry.get("kind", ""))
		order.chief = HudOrdersVocab.is_chief_owned(entry)
		var goaled := HudOrdersVocab.with_goal(band, entry)
		order.on_hand = float(entry.get("on_hand", 0.0))
		order.goal = int(goaled.get("target", 0))
		order.urgency = int(HudStoresVocab.row_of(band, order.kind).get("urgency", HudStoresVocab.URGENCY_ROUTINE))
		if order.chief:
			order.hands = HudOrdersVocab.crew_of(entry)
			order.take = float(entry.get("take", 0.0))
			order.short_hands = HudOrdersVocab.hold_short(entry) + HudOrdersVocab.refill_short(entry)
			order.working = int(band.get("working_age", 0))
			order.limit = String(entry.get(HudOrdersVocab.LIMIT_KEY, HudOrdersVocab.LIMIT_NONE))
			order.limit_count = int(entry.get(HudOrdersVocab.LIMIT_COUNT_KEY, 0))
			order.limit_item = String(entry.get(HudOrdersVocab.LIMIT_ITEM_KEY, ""))
			order.kit_held = order.limit == HudOrdersVocab.LIMIT_KIT and HudOrdersVocab.is_limit_held(goaled)
			order.falling = HudOrdersVocab.is_falling(entry)
		out.orders.append(order)


static func _read_food(band: Dictionary, out: Band) -> void:
	var food := Food.new()
	var row := HudStoresVocab.row_of(band, HudStoresVocab.GOOD_FOOD)
	food.turns = float(band.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
	var held: Variant = band.get("stores")
	var larder := float((held as Dictionary).get(HudConst.STORE_ITEM_PROVISIONS, 0.0)) if held is Dictionary else 0.0
	food.stock = float(row.get("stock", larder))
	if row.has("net") and row.has("use"):
		food.eaten = float(row["use"])
		food.brought = maxf(float(row["net"]) + food.eaten, 0.0)
	else:
		food.eaten = float(band.get("food_consumption", 0.0))
		food.brought = float(band.get("food_income", 0.0))
	food.hungry = DetailFormat.band_is_starving(band) or (not row.is_empty() and HudStoresVocab.is_hungry(row))
	food.critical = BandFoodStatus.is_critical(food.turns)
	food.goal_turns = int(row.get("goal_value", 0))
	var limited := BandFoodStatus.is_limited(food.turns)
	# Running down by the Stores tab's own red arrow, or a short runway that is still shrinking.
	if not row.is_empty() and HudStoresVocab.trend(row) < 0:
		var mark := HudStoresVocab.trend_mark(row)
		food.running_down = (mark >= 0.0 and floorf(food.stock) <= mark) \
			or int(row.get("status", HudStoresVocab.STATUS_KEPT_UP)) == HudStoresVocab.STATUS_FALLING \
			or (limited and food.turns < BandFoodStatus.warn_turns())
	elif row.is_empty():
		food.running_down = limited and food.turns < BandFoodStatus.warn_turns() and food.brought < food.eaten
	out.food = food


static func _read_stock(band: Dictionary, out: Band) -> void:
	for entry: Variant in band.get("material_store", []):
		if entry is Dictionary:
			var id := String((entry as Dictionary).get("material_id", ""))
			out.stock[id] = float(out.stock.get(id, 0.0)) + float((entry as Dictionary).get("amount", 0.0))
