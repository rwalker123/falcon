extends RefCounted

## THE WORK PAGE'S LIST, BUILT FROM FIXTURES AND DRAWN ALONE: the seven trouble rules and their order, the
## rows and their order, sums over a group, paging, and that a snapshot moves nothing under the pointer.
##
## One chapter of the `ui_preview` state walk. It mounts only its own view, on its own `HudBandLaborState`,
## so no other frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 77

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const View := preload("res://src/scripts/ui/hud/WorkListView.gd")
const V := preload("res://src/scripts/ui/hud/hud_work_list_vocab.gd")
const WorkingsCh := preload("res://tools/ui_preview/chapters/workings.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")

const CAMP := Vector2i(40, 30)
const FARM := Vector2i(41, 30)
const BERRIES := Vector2i(42, 30)
const HAY := Vector2i(40, 32)
const WOODS := Vector2i(39, 30)
const ROCK := Vector2i(38, 31)
const STORE_AT := Vector2i(41, 31)
const GRID := Vector2i(80, 52)
## What the frame leaves the list: the screens' heights less the panel's own head and foot.
const ROOM_SMALL := Vector2(412, 600)
const ROOM_FULL := Vector2(468, 880)
const ROOM_WIDE := Vector2(468, 850)
const LAYER := 100
const COLUMN_GAP := 40.0
const WARDS := 12
const LOW_WARDS := 4
const ROADS := 3
const ROAD_KEEPER := 2
const WARD_NAMES := ["Saltmarch", "Thornhollow", "Duskmere", "Rushford", "Oakhurst", "Fenwick",
	"Marlow", "Ashby", "Coldbrook", "Elmstead", "Gorsey", "Hartley"]
const BANNED := ["worker", "crew", "tile", "source", "/turn", "⚠", "Fix:"]
const GOODS_RUNG := "goods_stores:storehouse"
const RACK_RUNG := "camp_stores:drying_rack"
const GRANARY_RUNG := "food_stores:granary"

var h
var _workings
var _labor: HudBandLaborState
var _layer: CanvasLayer
var _asked: Array = []


func run(harness) -> void:
	h = harness
	_workings = WorkingsCh.new()
	_build_world()
	_check_rules()
	_check_rows()
	_check_group()
	_check_warnings()
	_check_each_warning()
	_mount_layer()
	await _draw_bands()
	await _draw_groups()
	await _draw_paging()
	await _check_steadiness()
	_layer.queue_free()
	await h._settle()


# ---- the world ----------------------------------------------------------------

func _build_world() -> void:
	_labor = HudBandLaborState.new()
	_fill_world()


## The places and roads the bands below work, set on `_labor`.
func _fill_world() -> void:
	_labor.set_grid(GRID.x, GRID.y, true)
	_labor.set_world_herds([_herd(HerdFx.herd_fixture(), "deer", CAMP + Vector2i(2, -1)),
		_herd(_kept(HerdFx.domesticated_herd_fixture()), "pen", CAMP + Vector2i(0, 1)),
		_herd(HerdFx.fully_tamed_herd_fixture(), "tamed", CAMP + Vector2i(-2, 0)),
		_herd(_at_risk(HerdFx.fully_tamed_herd_fixture()), "slipping", CAMP + Vector2i(2, 2))])
	_labor.set_forage_patches([
		RungFx.stamp_patch({"x": FARM.x, "y": FARM.y, "is_cultivated": true, "is_field": true}),
		RungFx.stamp_patch({"x": BERRIES.x, "y": BERRIES.y}),
		RungFx.stamp_patch({"x": HAY.x, "y": HAY.y})])
	_labor.set_tile_improvements([{"tile_x": STORE_AT.x, "tile_y": STORE_AT.y, "branch": "goods_stores",
		"current_rung": GOODS_RUNG, "store_capacity": 400.0, "stored_weight": 120.0, "stores_goods": true}])
	var roads: Array = []
	for index in ROADS:
		roads.append({"tile_x": CAMP.x - 1 - index, "tile_y": CAMP.y, "has_keeper": true,
			"keeper_band_id": BandFx.FIXTURE_BAND_ID_OFFSET + ROAD_KEEPER, "rung": "trail" if index == 0 else "path"})
	_labor.set_roads(roads)


func _herd(herd: Dictionary, id: String, at: Vector2i) -> Dictionary:
	herd["id"] = id
	herd["x"] = at.x
	herd["y"] = at.y
	return herd


func _kept(herd: Dictionary) -> Dictionary:
	herd[SourceForecast.FORECAST_UPKEEP_NEGLECTED_KEY] = false
	herd[SourceForecast.FORECAST_NEGLECT_GRACE_FLAG_KEY] = false
	return herd


func _at_risk(herd: Dictionary) -> Dictionary:
	herd[SourceForecast.FORECAST_UPKEEP_DEMAND_KEY] = 4.0
	herd[SourceForecast.FORECAST_UPKEEP_CREW_KEY] = 2
	herd[SourceForecast.FORECAST_UPKEEP_NEGLECTED_KEY] = true
	herd[SourceForecast.FORECAST_NEGLECT_GRACE_FLAG_KEY] = true
	herd[SourceForecast.FORECAST_NEGLECT_GRACE_KEY] = 3
	return herd


func _context() -> Reads.Context:
	var ctx := Reads.Context.new()
	ctx.labor = _labor
	ctx.rungs = _workings._deposit_catalog()
	ctx.item_names = {"basket": "Baskets", "sled": "Sled"}
	return ctx


func _options(group: bool = false, noun: String = V.BANDS) -> Model.Options:
	var out := Model.Options.new()
	out.group = group
	out.group_noun = noun
	out.item_names = _context().item_names
	out.rungs = _context().rungs
	return out


func _work(kind: String, workers: int, at: Vector2i, extra: Dictionary = {}) -> Dictionary:
	var row := {"kind": kind, "workers": workers, "target_x": at.x, "target_y": at.y}
	row.merge(extra, true)
	return row


func _food_work(kind: String, workers: int, at: Vector2i, amount: float, extra: Dictionary = {}) -> Dictionary:
	var row := _work(kind, workers, at, {"actual_yield": amount, "realized_yield": amount,
		"sustainable_yield": amount})
	row.merge(extra, true)
	return row


func _hunt(id: String, workers: int, amount: float, extra: Dictionary = {}) -> Dictionary:
	var row := _food_work("hunt", workers, CAMP, amount, {"fauna_id": id})
	row.merge(extra, true)
	return row


func _dig(material: String, workers: int, at: Vector2i, amount: float) -> Dictionary:
	return _work("extract", workers, at, {"material": material,
		"material_yield": [{"material_id": material, "amount": amount}]})


func _chief(row: Dictionary, order_kind: String) -> Dictionary:
	row[HudOrdersVocab.ROW_CHIEF_OWNED_KEY] = true
	row[HudOrdersVocab.ROW_ORDER_KIND_KEY] = order_kind
	return row


func _places() -> Array:
	return [
		_food_work("forage", 6, FARM, 3.2),
		_food_work("forage", 12, BERRIES, 5.4),
		_food_work("forage", 4, HAY, 0.0, {"fodder_yield": 0.4}),
		_hunt("pen", 5, 2.0),
		_hunt("tamed", 3, 1.6),
		_hunt("deer", 8, 4.4),
		_dig("wood", 5, WOODS, 1.4),
		_dig("stone", 3, ROCK, 0.8),
		{"kind": "tile", "branch": "goods_stores", "target_x": STORE_AT.x, "target_y": STORE_AT.y, "workers": 2},
		{"kind": "scout", "workers": 2},
	]


func _band(name: String, entity: int, extra: Dictionary = {}) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"name": name, "id": name, "entity": entity, "size": 300,
		"pos": [CAMP.x, CAMP.y], "current_x": CAMP.x, "current_y": CAMP.y, "working_age": 120,
		"idle_workers": 0, "turns_of_food": 40.0, "food_income": 14.0, "food_consumption": 12.0, "morale": 0.8,
		"output_multiplier": 1.0, "labor_assignments": _places(),
		"material_store": [{"material_id": "hide", "amount": 50.0}, {"material_id": "bone", "amount": 4.0},
			{"material_id": "fibre", "amount": 80.0}, {"material_id": "wood", "amount": 9.0}],
		"storage_saves": [
			{"rung": GOODS_RUNG, "lesson_known": true, "tile_kept": true},
			{"rung": RACK_RUNG, "lesson_known": true, "tile_kept": false, "declared": false}]}, true)
	band.merge(extra, true)
	return BandFx.with_band_id(band)


## A food order whose hold crew is short of baskets, a wood order short of hands, and a released stone one.
func _orders() -> Array:
	return [
		_order("food", 20, true, 22.0, 30, 0, HudOrdersVocab.LIMIT_NONE),
		_order("wood", 30, true, 8.0, 7, 4, HudOrdersVocab.LIMIT_HANDS),
		_order("stone", 30, false, 12.0, 0, 0, HudOrdersVocab.LIMIT_NONE),
	]


func _order(kind: String, target: int, chief: bool, on_hand: float, crew: int, short: int,
		limit: String) -> Dictionary:
	return {"kind": kind, "target": target, "priority": "normal", "chief_owned": chief, "draw": 1.0,
		"on_hand": on_hand, "hold_heads": crew, "hold_wanted": crew + short, "refill_heads": 0,
		"refill_wanted": 0, "take": 2.6, "sustainable": 5.0, HudOrdersVocab.LIMIT_KEY: limit}


func _leader_band(extra: Dictionary = {}) -> Dictionary:
	var places := _places()
	places.append(_chief(_food_work("forage", 30, BERRIES + Vector2i(1, 0), 6.0), "food"))
	places.append(_chief(_dig("wood", 7, WOODS + Vector2i(-1, 0), 1.2), "wood"))
	var band := _band("Rushford", 2, {"leader_kind": 1, "leader_name": "Ansa", "band_orders": _orders(),
		"labor_assignments": places})
	band.merge(extra, true)
	return band


func _read(bands: Array) -> Array[Reads.Band]:
	return Reads.read_bands(_context(), bands)


func _model(bands: Array, group: bool = false, noun: String = V.BANDS,
		opening: Model.Opening = null) -> WorkListModel:
	return Model.build(_read(bands), _options(group, noun), opening)


func _ids(model: WorkListModel) -> Array:
	return model.items.map(func(item: Model.Item) -> String: return item.id)


func _check(label: String, ok: bool) -> void:
	h._assert_hud("work list: " + label, ok)


# ---- every warning a place can carry ---------------------------------------------

## The warning of `kind` on any place of a band reading `extra`, `null` for none.
func _found(kind: int, extra: Dictionary) -> Reads.Warning:
	for place: Reads.Place in _read([_band("Saltmarch", 1, extra)])[0].places:
		if place.warning_of(kind) != null:
			return place.warning_of(kind)
	return null


## Each warning is found on the facts that raise it and said in words on the place's hover.
func _says(label: String, kind: int, extra: Dictionary) -> void:
	var band := _read([_band("Saltmarch", 1, extra)])[0]
	var said := ""
	for place: Reads.Place in band.places:
		if place.warning_of(kind) != null:
			var alone: Array[Reads.Place] = [place]
			var bands: Array[Reads.Band] = [band]
			said = Model.warnings_hover(alone, bands, _options())
			break
	_check("%s is warned and said (%s)" % [label, said], said != "")


func _with(row: Dictionary) -> Dictionary:
	var places := _places()
	places.append(row)
	return {"labor_assignments": places}


## `_places()` with the row `index` given `extra`.
func _on_row(index: int, extra: Dictionary) -> Dictionary:
	var places := _places()
	(places[index] as Dictionary).merge(extra, true)
	return {"labor_assignments": places}


func _check_each_warning() -> void:
	var toe := [{HudBandLaborState.POOL_TOE_ITEM_KEY: "basket", HudBandLaborState.POOL_TOE_REQUIRED_KEY: 4.0,
		HudBandLaborState.POOL_TOE_FILLED_KEY: 1.0}]
	var berries := 1
	_says("a kit short", Reads.Warn.SHORT_KIT, _on_row(berries, {SourceForecast.ASSIGNMENT_KIT_TOE_KEY: toe}))
	var offers: Dictionary = _on_row(berries, {SourceForecast.ASSIGNMENT_KIT_TOE_KEY: toe})
	offers[HudCraftingVocab.BAND_CRAFT_OFFERS_KEY] = [{HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY: "basket",
		HudCraftingVocab.OFFER_AVAILABLE_KEY: false, HudCraftingVocab.OFFER_REASON_KEY: "No fibre"}]
	_says("a kit nobody can make", Reads.Warn.CANT_MAKE, offers)
	_says("a crew short of hands", Reads.Warn.SHORT_HANDS,
		_on_row(berries, {"max_workers": 20, "useful_crew": 20}))
	_says("a crew too big", Reads.Warn.OVERSTAFFED,
		_on_row(6, {HudDepositVocab.ASSIGNMENT_USEFUL_CUTTERS_KEY: 2}))
	_says("a source overworked", Reads.Warn.OVERDRAW,
		_on_row(berries, {"overdraws": true, "has_yield": true}))
	_says("food rotting on the way home", Reads.Warn.ROT, _on_row(5, {
		SourceForecast.ASSIGNMENT_PARTY_WORKERS_KEY: 8, SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY: 3.0,
		SourceForecast.ASSIGNMENT_SPOILED_RATE_HOME_KEY: 1.0}))
	_says("a good short for the keeping", Reads.Warn.MATERIAL_SHORT, _on_row(0, {
		SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_DEMAND_KEY: [{SourceForecast.MATERIAL_PAYOFF_ID_KEY: "wood",
			SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: 2.0}],
		SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_SUPPLIED_KEY: [{SourceForecast.MATERIAL_PAYOFF_ID_KEY: "wood",
			SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: 0.5}]}))
	var racks := {"storage_saves": [{"rung": RACK_RUNG, "lesson_known": true, "tile_kept": false, "declared": true,
			"material_id": "wood", "material_needed": 8.0, "material_on_hand": 0.0}],
		"band_improvements": [{"branch": "camp_stores", "build_fraction": 0.4, "builders_staffed": 2,
			"build_blocked_reason": "materials"}]}
	_says("a build out of its material", Reads.Warn.BLOCKED, racks)
	var herds: Array = _labor.world_herds().duplicate(true)
	var starving: Array = herds.duplicate(true)
	var unkept: Array = herds.duplicate(true)
	for herd: Dictionary in starving:
		if String(herd["id"]) == "pen":
			herd["pen_fed_fraction"] = 0.3
	for herd: Dictionary in unkept:
		if String(herd["id"]) == "tamed":
			_at_risk(herd)[SourceForecast.FORECAST_NEGLECT_GRACE_FLAG_KEY] = false
	_labor.set_world_herds(starving)
	_says("a pen going unfed", Reads.Warn.STARVING_PEN, {})
	_labor.set_world_herds(unkept)
	_says("a herd nobody keeps", Reads.Warn.UNDER_KEPT, {})
	_labor.set_world_herds(herds)
	var wild: Array = herds.duplicate(true)
	for index in wild.size():
		if String(wild[index]["id"]) == "tamed":
			# A tamed herd the sim still quotes a take for, so the pen has a deal to price.
			var tame := HerdFx.herd_fixture()
			tame["domestication"] = 1.0
			tame.erase("rung_quotes")
			wild[index] = ForageFx.floorify(_herd(tame, "tamed", CAMP + Vector2i(-2, 0)))
	_labor.set_world_herds(wild)
	var penning: Dictionary = _on_row(4, {"improvement": SourceForecast.IMPROVEMENT_CORRAL})
	penning["output_multiplier"] = 0.0
	_says("a pen that pays nothing", Reads.Warn.PAYS_NOTHING, penning)
	_labor.set_world_herds(herds)
	var patches: Array = _labor.forage_patch_lookup().values().duplicate(true)
	var theirs: Array = patches.duplicate(true)
	for patch: Dictionary in theirs:
		if int(patch["x"]) == BERRIES.x and int(patch["y"]) == BERRIES.y:
			patch.merge({"has_owner": true, "owner": 1, "cultivation_progress": 0.2}, true)
			patch.erase("rung_quotes")
			RungFx.stamp_patch(patch)
	_labor.set_forage_patches(theirs)
	_says("another people building here", Reads.Warn.FOREIGN_BUILD, {})
	_labor.set_forage_patches(patches)


# ---- the trouble rules ---------------------------------------------------------

func _check_rules() -> void:
	# One band with everything wrong, righted one thing at a time, so each rule is also seen to outrank the next.
	var idle_band := {"labor_assignments": [], "idle_workers": 90}
	var lost := _places()
	lost.append(_hunt("slipping", 2, 1.0))
	lost.append(_chief(_dig("wood", 7, WOODS, 1.2), "wood"))
	var band := _band("Saltmarch", 1, {"turns_of_food": 3.0, "morale": 0.16, "output_multiplier": 0.5,
		"food_income": 1.0, "food_consumption": 12.0, "labor_assignments": lost, "leader_kind": 1,
		"leader_name": "Ansa",
		"band_orders": _orders()})
	_rule("food about to run out", band, Trouble.Rule.FOOD_OUT, V.FOOD_NAME)
	var calm_food := {"turns_of_food": 40.0}
	band.merge(calm_food, true)
	_rule("then low morale", band, Trouble.Rule.MORALE, V.MORALE_NAME)
	band["morale"] = 0.8
	_rule("then a place about to be lost", band, Trouble.Rule.PLACE_LOST, V.KIND_NAMES["herds"])
	var kept := lost.filter(func(row: Dictionary) -> bool: return row.get("fauna_id", "") != "slipping")
	band["labor_assignments"] = kept
	band["turns_of_food"] = 8.0
	_rule("then food running down", band, Trouble.Rule.FOOD_FALLING, V.FOOD_NAME)
	band["turns_of_food"] = 40.0
	band["food_income"] = 14.0
	_rule("then output below full", band, Trouble.Rule.OUTPUT, V.OUTPUT_NAME)
	band["output_multiplier"] = 1.0
	_rule("then an order short", band, Trouble.Rule.ORDER_SHORT, HudOrdersVocab.order_name("wood"))
	band["band_orders"] = []
	band.merge(idle_band, true)
	_rule("then many hands free", band, Trouble.Rule.HANDS_FREE, V.HANDS_NAME)
	band["storage_saves"] = []
	_rule("and calm, food", band, Trouble.Rule.CALM, V.FOOD_NAME)
	var hungry := _band("Saltmarch", 1, {"store_rows": [{"good": HudStoresVocab.GOOD_FOOD, "stock": 0.0,
		"use": 12.0, "net": -9.0, "status": HudStoresVocab.STATUS_HUNGRY, "short": 3, "urgency": 0}]})
	_check("people hungry is the food rule", Trouble.of(_read([hungry])).rule == Trouble.Rule.FOOD_OUT)
	var ground := _orders()
	ground[1][HudOrdersVocab.LIMIT_KEY] = HudOrdersVocab.LIMIT_LAND
	var land := _leader_band({"band_orders": ground})
	_check("ground that gives no more is not a short order",
		Trouble.of(_read([land])).rule != Trouble.Rule.ORDER_SHORT)


func _rule(label: String, band: Dictionary, rule: int, name: String) -> void:
	var trouble := Trouble.of(_read([band]))
	var model := _model([band])
	_check("%s (rule %d, %s / %s)" % [label, trouble.rule, model.heading.name, model.heading.status],
		trouble.rule == rule and model.heading.name == name
			and model.heading.red == (rule <= Trouble.Rule.PLACE_LOST))


# ---- rows ----------------------------------------------------------------------

func _check_rows() -> void:
	var plain := _model([_band("Saltmarch", 1)])
	var ids := _ids(plain)
	var expected := ["gathering", "pens", "herds", "hunts", "wood", "stone", "fodder"]
	_check("without a leader the kinds stand in the page's order %s" % [ids],
		ids.filter(func(id: String) -> bool: return expected.has(id) or id == "farms")
			== ["farms"] + expected)
	_check("without a leader there is no orders group, and the heading names what is short (%s / %s)"
		% [plain.heading.name, plain.heading.status], not ids.has("orders") and plain.heading.rule == Trouble.Rule.BUILD_IDLE)
	_check("buildings follow the small stores, offered ones dimmed",
		ids.find("small") > ids.find("fodder") and ids.find("building:goods_stores:storehouse") > ids.find("small")
			and plain.row("building:camp_stores:drying_rack") != null
			and plain.row("building:camp_stores:drying_rack").dim
			and plain.row("building:camp_stores:drying_rack").action.press == Model.Press.BUILD_OFFER)
	_check("a store says what it holds",
		plain.row("building:goods_stores:storehouse").quiet == "120 of 400")
	_check("one place opens it, several list them",
		plain.row("farms").action.press == Model.Press.PLACE)
	var two := _places()
	two.append(_hunt("slipping", 2, 1.0))
	two.append(_dig("wood", 4, WOODS + Vector2i(0, 1), 1.0))
	var many := _model([_band("Saltmarch", 1, {"labor_assignments": two, "turns_of_food": 3.0})])
	_check("two places of a kind are one row that sums them",
		many.row("wood").quiet == "2 places" and many.row("wood").figure == "9"
			and many.row("wood").action.press == Model.Press.PLACES
			and many.row("wood").action.places.size() == 2)
	_check("a place about to be lost is red on its row, with its place in the hover (%s | %s)"
			% [many.row("herds").note, many.row("herds").hover],
		many.row("herds").note == "1 lost in 3 turns" and many.row("herds").note_tone == LookStyle.Tone.DANGER
			and many.row("herds").hover.contains("hex"))
	var led := _model([_leader_band()])
	var led_ids := _ids(led)
	_check("with a leader the orders stand under their own head, Food first %s" % [led_ids],
		led_ids.find("orders") >= 0 and led_ids.find("order:food") == led_ids.find("orders") + 1
			and led_ids.find("order:wood") > led_ids.find("order:food")
			and led.row("food") == null)
	var head: Model.GroupHead = led.items[led_ids.find("orders")]
	_check("the head names the leader's orders and their hands (%s, %s)" % [head.title, head.side],
		head.faces.size() == 1 and head.side == "37 hands")
	_check("the elders' places are not in your work", led.row("gathering").figure == "12")
	_check("a good with an order is one row, your hands in it (wood %s), and food's kinds keep theirs"
			% led.row("order:wood").figure,
		led.row("wood") == null and led.row("stone") == null and led.row("order:wood").figure == "12"
			and ["farms", "gathering", "pens", "herds", "hunts"].all(
				func(id: String) -> bool: return led.row(id) != null))
	var released := led.row("order:stone")
	_check("an order taken back is one row with your own hands and no word for whose it is (%s / %s / %s)" % [
		released.figure, released.quiet, released.note], released.section == Model.Section.WORK
			and released.note == "+0.8 stone" and released.figure == "3" and released.quiet == "12 of 30")
	_check("the roads a band keeps are one row, drawn as the best of them",
		led.row("roads") != null and led.row("roads").quiet == "3 roads"
			and led.row("roads").art == HudObjectVocab.rung("route", "trail")
			and led.row("roads").action.press == Model.Press.ROADS and _ids(led).back() == "roads")
	_check("a pressed order asks for its job",
		led.row("order:wood").action.press == Model.Press.ORDER
			and led.row("order:wood").action.order_kind == "wood")


# ---- sums ----------------------------------------------------------------------

func _wards() -> Array:
	var out: Array = []
	for index in WARDS:
		var extra := {"leader_kind": 1, "leader_name": "Ansa", "band_orders": _orders()}
		var places := _places()
		places.append(_chief(_food_work("forage", 30, BERRIES + Vector2i(1, 0), 6.0), "food"))
		places.append(_chief(_dig("wood", 7, WOODS + Vector2i(-1, 0), 1.2), "wood"))
		extra["labor_assignments"] = places
		if index < LOW_WARDS:
			extra["morale"] = 0.2 - 0.02 * index
			extra["output_multiplier"] = 0.5
		out.append(_band(WARD_NAMES[index], 10 + index, extra))
	return out


func _check_group() -> void:
	var wards := _wards()
	var read := _read(wards)
	var kinds := Reads.kinds_of(read)
	var sum: Reads.Kind = kinds["wood"]
	_check("a kind sums over the group", sum.hands == 5 * WARDS and sum.places.size() == WARDS
		and sum.bands.size() == WARDS and is_equal_approx(float(sum.yields["wood"]), 1.4 * WARDS))
	var orders := Reads.orders_of(read)
	var food: Reads.OrderSum = orders["food"]
	_check("an order sums over the group", food.hands == 30 * WARDS and food.goal == 20 * WARDS
		and food.bands.size() == WARDS)
	var model := _model(wards, true, V.WARDS)
	_check("the group's heading counts the bands and names the worst (%s, %s %s)"
			% [model.heading.status, model.heading.right_big, model.heading.right_small],
		model.heading.status == "4 of 12 wards low" and model.heading.cells.size() == WARDS
			and model.heading.cells.count(true) == LOW_WARDS and model.heading.right_small == "morale, %s" % WARD_NAMES[3])
	var rows := model.items.filter(func(item: Model.Item) -> bool: return item is Model.Row)
	_check("every group row lists bands (%s)" % [rows.filter(func(row) -> bool: return not _lists_every_band(row)).map(
		func(row) -> String: return "%s press %d bands %d" % [row.id, row.action.press, row.action.bands.size()])],
		rows.all(_lists_every_band))
	_check("the heading lists the bands it holds for, worst first",
		model.heading.action.press == Model.Press.BANDS and model.heading.action.bands == [13, 12, 11, 10])
	var head: Model.GroupHead = model.items[_ids(model).find("orders")]
	_check("a group's orders wear three faces", head.faces.size() == 3 and head.title == V.GROUP_ORDERS_TITLE)
	var options := _options(true)
	options.faction_page = true
	var raising := _wards()
	for band: Dictionary in raising:
		band["storage_saves"][1]["declared"] = true
		band["band_improvements"] = []
	var faction := Model.build(_read(raising), options)
	# Each ward's rack, and the one deer they are all taming.
	_check("the faction page has one row for everything being raised",
		faction.row("raising") != null)
	_check("…which says how many it lists (%s)" % faction.row("raising").quiet,
		faction.row("raising").quiet.begins_with(str(WARDS + 1)))


## A group row lists bands, or the works it counts where each has its own job, or opens the one work.
func _lists_every_band(row: Model.Row) -> bool:
	if row.action.press == Model.Press.WORKS:
		return true
	if row.action.press == Model.Press.PLACE:
		return Reads.works_of(row.action.places).size() == 1
	return row.action.press == Model.Press.BANDS and row.action.bands.size() == WARDS


func _check_warnings() -> void:
	var places := _places()
	places.append(_hunt("slipping", 2, 1.0))
	var model := _model([_band("Saltmarch", 1, {"labor_assignments": places})])
	_check("a figure the heading says is not repeated on the row (%s)" % model.row("herds").note,
		model.heading.name == V.KIND_NAMES["herds"] and model.row("herds").note != "1 lost in 3 turns")
	_check_lost_causes()
	var words: Array[String] = []
	for built: WorkListModel in [model, _model([_leader_band()]), _model(_wards(), true, V.WARDS)]:
		words.append(built.signature())
		for item: Model.Item in built.items:
			if item is Model.Row:
				words.append((item as Model.Row).hover)
	var all := "\n".join(words)
	var found := BANNED.filter(func(word: String) -> bool: return all.contains(word))
	_check("no word the player is never told %s" % [found], found.is_empty())


## A place being lost says why where the reads know, and never that it has too many hands.
func _check_lost_causes() -> void:
	var herds: Array = _labor.world_herds().duplicate(true)
	var unpaid: Array = herds.duplicate(true)
	for herd: Dictionary in unpaid:
		if String(herd["id"]) == "slipping":
			herd[SourceForecast.FORECAST_UPKEEP_MATERIAL_DEMAND_KEY] = [{"material_id": "hurdles", "amount": 0.1}]
			herd[SourceForecast.FORECAST_UPKEEP_MATERIAL_SUPPLIED_KEY] = []
	_labor.set_world_herds(unpaid)
	var places := _places()
	places.append(_hunt("slipping", 40, 1.0))
	var model := _model([_band("Saltmarch", 1, {"labor_assignments": places})])
	var row := model.row("herds")
	_check("a place being lost says the good it is short of (%s)" % model.heading.right_small,
		model.heading.right_small == "short of hurdles")
	_check("…and its row never says too many hands (%s / %s)" % [row.note, row.hover],
		not row.note.contains("too many") and not row.hover.contains("too many"))
	_labor.set_world_herds(herds)
	var bare := Reads.Place.new()
	_check("a place nobody is on says so (%s)" % WorkListModel.lost_cause(bare, _options()),
		WorkListModel.lost_cause(bare, _options()) == "nobody tends it")
	bare.warnings.append(Reads.Warning.new(Reads.Warn.STARVING_PEN))
	_check("an unfed pen says no fodder", WorkListModel.lost_cause(bare, _options()) == "no fodder")


# ---- drawing -------------------------------------------------------------------

func _mount_layer() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = LAYER
	h.add_child(_layer)
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(back)


## One list on the brown glass at `at`.
func _mount(model: WorkListModel, room: Vector2, at: float) -> View:
	var glass := ColorRect.new()
	glass.color = LookStyle.BROWN
	glass.position = Vector2(at, 0.0)
	glass.size = Vector2(room.x + V.EDGE * 2.0, room.y)
	_layer.add_child(glass)
	var view := View.new()
	view.position = Vector2(V.EDGE, 0.0)
	glass.add_child(view)
	view.show_model(model, room)
	view.asked.connect(func(action: Model.Action) -> void: _asked.append(action))
	return view


func _clear() -> void:
	for child: Node in _layer.get_children().slice(1):
		child.queue_free()


func _frame(name: String, models: Array, room: Vector2) -> Array:
	_clear()
	await h._settle()
	var views: Array = []
	var at := 0.0
	for model: WorkListModel in models:
		views.append(_mount(model, room, at))
		at += room.x + V.EDGE * 2.0 + COLUMN_GAP
	await h._settle()
	for view: View in views:
		_check_fit(name, view)
	await h._save(name)
	return views


## Nothing runs past the width, under the foot, into its neighbour, or is set under the smallest size.
func _check_fit(name: String, view: View) -> void:
	var bad: Array[String] = []
	for label: Label in view.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree() or label.text == "":
			continue
		var rect := Rect2(label.global_position - view.global_position, label.size)
		if rect.position.x < -0.5 or rect.end.x > view.size.x + 0.5 or rect.end.y > view.size.y + 0.5:
			bad.append("%s out %s" % [label.text, rect])
		if label.get_theme_font_size("font_size") < LookStyle.MIN_FONT_SIZE:
			bad.append("%s small" % label.text)
		if View._text_width(label) > label.size.x + 1.0:
			bad.append("%s cut" % label.text)
	_check("%s: every word fits %s" % [name, bad], bad.is_empty())


func _draw_bands() -> void:
	var lost := _places()
	lost.append(_hunt("slipping", 2, 1.0))
	var low := _leader_band({"morale": 0.16, "morale_delta": 0.02, "output_multiplier": 0.5})
	var calm := _model([_band("Saltmarch", 1)])
	var led := _model([_leader_band()])
	var sad := _model([low])
	await _frame("work_list_band_1080", [calm, led], ROOM_FULL)
	await _frame("work_list_morale_1080", [sad], ROOM_FULL)
	var losing := _model([_band("Saltmarch", 1, {"labor_assignments": lost})])
	var out := _model([_leader_band({"turns_of_food": 3.0})])
	await _frame("work_list_band_800", [losing, out], ROOM_SMALL)
	var views: Array = await _frame("work_list_band_1050", [losing, led], ROOM_WIDE)
	var view: View = views[1]
	_asked.clear()
	while view.node_of("order:wood") == null and view.page() < view.page_count() - 1:
		view.turn_page(1)
	_press(view.node_of("order:wood"))
	_press(view.heading_node())
	_check("a press asks what the row names",
		_asked.size() == 2 and _asked[0].press == Model.Press.ORDER and _asked[0].order_kind == "wood"
			and _asked[1] == led.heading.action)


func _press(node: Control) -> void:
	(node as BaseButton).pressed.emit()


func _draw_groups() -> void:
	var city := _model(_wards(), true, V.WARDS)
	var options := _options(true)
	options.faction_page = true
	var tribe := _wards().slice(LOW_WARDS, LOW_WARDS + 3)
	for band: Dictionary in tribe:
		band["storage_saves"][1]["declared"] = true
	await _frame("work_list_group_1080", [city, Model.build(_read(tribe), options)], ROOM_FULL)


func _draw_paging() -> void:
	var model := _model([_leader_band()])
	var views: Array = await _frame("work_list_pages", [model, model], ROOM_SMALL)
	var first: View = views[0]
	var second: View = views[1]
	second.turn_page(1)
	await h._settle()
	await h._save("work_list_pages_turned")
	_check("a list too long for its room has pages", first.page_count() > 1 and first.pager().visible
		and first.page() == 0 and second.page() == 1)
	var pages := WorkListModel.paginate(model.items, ROOM_SMALL.y - V.HEADING_HEIGHT - V.PAGER_HEIGHT)
	var seen: Array[String] = []
	var heads_followed := true
	var within := true
	for page: Array in pages:
		var tall := 0.0
		for index in page.size():
			var item: Model.Item = page[index]
			tall += item.height()
			if not seen.has(item.id):
				seen.append(item.id)
			if item is Model.GroupHead and index == page.size() - 1:
				heads_followed = false
		within = within and tall <= ROOM_SMALL.y - V.HEADING_HEIGHT - V.PAGER_HEIGHT
	_check("every item is on a page, each page fits, and no group head ends one",
		seen.size() == model.items.size() and within and heads_followed)
	var split := true
	for page: Array in pages:
		var has_order := page.any(func(item: Model.Item) -> bool: return item.id.begins_with("order:"))
		split = split and (not has_order or page.any(func(item: Model.Item) -> bool: return item.id == "orders"))
	_check("a group that runs on says its head again", split)
	second.turn_page(1)
	_check("the pages go round", second.page() == (2 % second.page_count()))


func _check_steadiness() -> void:
	_clear()
	await h._settle()
	var band := _leader_band()
	var view := _mount(_model([band], false, V.BANDS), ROOM_FULL, 0.0)
	var opening := view.opening
	view.show_model(_model([band], false, V.BANDS, opening), ROOM_FULL)
	await h._settle()
	var before := _placed(view)
	view.show_model(_model([band], false, V.BANDS, opening), ROOM_FULL)
	_check("the same snapshot twice changes nothing", _placed(view) == before)
	# The window narrows under an open list.
	view.show_model(_model([band], false, V.BANDS, opening), ROOM_SMALL)
	await h._settle()
	_check("a narrower room takes the list with it (%s)" % str(view.size), view.size.x == ROOM_SMALL.x)
	view.show_model(_model([band], false, V.BANDS, opening), ROOM_FULL)
	await h._settle()
	var next := band.duplicate(true)
	# The food row loses its place in the ranking, a stone order is handed back, and hands move.
	next["band_orders"].reverse()
	next["band_orders"].append(_order("fodder", 10, true, 2.0, 1, 0, HudOrdersVocab.LIMIT_NONE))
	next["labor_assignments"][0]["workers"] = 40
	view.show_model(_model([next], false, V.BANDS, opening), ROOM_FULL)
	var after := _placed(view)
	# A new fodder order takes the hay patch's own row into its own; under their head the orders hold still.
	var held := true
	for id: String in before:
		if id.begins_with("order:"):
			held = held and after.has(id) and is_equal_approx(after[id][0] - after["orders"][0],
				before[id][0] - before["orders"][0])
	_check("a new snapshot moves no row under the pointer", held and after["farms"] == before["farms"])
	var model := _model([next], false, V.BANDS, opening)
	var ids := _ids(model)
	_check("a new order joins the end of its group %s" % [ids],
		ids.find("order:fodder") == ids.find("small") - 1)
	view.set_open("farms")
	await h._settle()
	await h._save("work_list_open_row")
	view.turn_page(1)
	await h._settle()
	await h._save("work_list_buildings_and_roads")


## `{id: [y, node id]}` of what is on the page.
func _placed(view: View) -> Dictionary:
	var out: Dictionary = {}
	for item: Model.Item in view._model.items:
		var node := view.node_of(item.id)
		if node != null:
			out[item.id] = [node.position.y, node.get_instance_id()]
	return out
