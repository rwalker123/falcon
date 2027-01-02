class_name PlacesJobs
extends RefCounted

## **The panels a Work row opens that are not one place's job**: the places of one kind, the same over
## several bands, a band's roads and a band improvement. `JobController` hosts them; this gathers their
## facts, asks `PlacesModel` for the words, and turns a press into the call that already sends it.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const P = preload("res://src/scripts/ui/hud/hud_places_vocab.gd")
const W = preload("res://src/scripts/ui/hud/hud_work_list_vocab.gd")

var _jobs: JobController = null
var _bandpanel: BandPanelController = null
var _labor: HudBandLaborState = null
var _topbar: FactionReadouts = null
var _list: WorkListController = null

## The bands of a group panel.
var _bands: Array[int] = []
var _order_kind := ""
var _rule := -1
## The places a job was opened from, which its `‹ ›` steps through, and the one it stands on.
var _walk: Array[Dictionary] = []
var _at := 0


func setup(jobs: JobController, bandpanel: BandPanelController, labor: HudBandLaborState,
		topbar: FactionReadouts, list: WorkListController) -> void:
	_jobs = jobs
	_bandpanel = bandpanel
	_labor = labor
	_topbar = topbar
	_list = list


# ---- opening ---------------------------------------------------------------------

func open_places(band_entity: int, kind_id: String) -> void:
	_open(P.MODE_PLACES, band_entity, kind_id)


func open_bands(bands: Array[int], kind_id: String, order_kind: String, rule: int) -> void:
	_bands = bands.duplicate()
	_order_kind = order_kind
	_rule = rule
	_open(P.MODE_BANDS, 0, kind_id)


## A list over `bands`; `list` is a kind of work or one of `WorkListModel.LIST_*`.
func open_works(bands: Array[int], list: String) -> void:
	_bands = bands.duplicate()
	_order_kind = ""
	_open(P.MODE_WORKS, 0, list)


## The bands of `bands` on the work `key`.
func open_crew(bands: Array[int], key: String) -> void:
	_bands = bands.duplicate()
	_order_kind = ""
	_open(P.MODE_CREW, 0, key)


func open_roads(band_entity: int) -> void:
	_open(P.MODE_ROADS, band_entity, Reads.KIND_ROADS)


## The places in the band's reach nobody works; `food_only` from a food row.
func open_free(band_entity: int, food_only: bool = false) -> void:
	_open(P.MODE_FREE, band_entity, P.FREE_FOOD_ONLY if food_only else "")


func open_offer(band_entity: int, kind_id: String) -> void:
	_open(P.MODE_OFFER, band_entity, kind_id)


func _open(mode: String, band_entity: int, kind_id: String) -> void:
	# The panel stands over a picked hex, so the band's camp is picked where nothing is.
	var band := _labor.player_band_by_entity(band_entity if band_entity > 0 else _first_band())
	if not band.is_empty():
		var camp := SourceForecast.band_tile(band)
		_jobs.ensure_pick(camp)
	_jobs.open(P.SUBJECT_KEY % [mode, band_entity, kind_id])


func _first_band() -> int:
	return _bands[0] if not _bands.is_empty() else 0


## Any other job opening ends the walk.
## The panel is shut: its places go dark.
func unlight() -> void:
	_list.show_places([])


func forget_walk() -> void:
	_walk.clear()
	_list.show_places([])


# ---- the facts -------------------------------------------------------------------

## The bottom panel's facts for `subject` over `land`'s, `{}` once there is nothing left to show.
func land_facts(subject: String, land: Dictionary) -> Dictionary:
	var parts := subject.split(":", true, P.SUBJECT_PARTS - 1)
	var options := _list.options()
	var painting: Dictionary = land.get("painting", {})
	if parts[1] == P.MODE_BANDS:
		return _bands_panel(parts[3], options, painting)
	if parts[1] == P.MODE_WORKS:
		return _works_panel(parts[3], options, painting)
	if parts[1] == P.MODE_CREW:
		return _crew_panel(parts[3], options, painting)
	var band := _labor.player_band_by_entity(int(parts[2]))
	if band.is_empty():
		return {}
	var read := Reads.read_band(_list.context(), band)
	match parts[1]:
		P.MODE_PLACES:
			return _places_panel(read, parts[3], options, painting)
		P.MODE_ROADS:
			return _roads_panel(read, options, painting)
		P.MODE_FREE:
			return _free_panel(read, parts[3] == P.FREE_FOOD_ONLY, options, painting)
	return _offer_panel(read, parts[3], options, painting)


## The big view's model for `subject`, `{}` where it has none.
func big(subject: String) -> Dictionary:
	var parts := subject.split(":", true, P.SUBJECT_PARTS - 1)
	if parts[1] == P.MODE_BANDS or parts[1] == P.MODE_WORKS:
		return _list_big(land_facts(subject, {}))
	if parts[1] != P.MODE_PLACES:
		return {}
	var band := _labor.player_band_by_entity(int(parts[2]))
	if band.is_empty():
		return {}
	var read := Reads.read_band(_list.context(), band)
	var options := _list.options()
	return PlacesModel.table(Model.kind_name(parts[3], options), read.name,
		PlacesModel.of_kind(read.places, parts[3]), _sort(), options)


func _sort() -> String:
	var panel := _bandpanel.panel()
	return panel.work_sort_pref() if panel != null else ""


func _places_panel(read: Reads.Band, kind_id: String, options: Model.Options,
		painting: Dictionary) -> Dictionary:
	var places := PlacesModel.sorted(PlacesModel.of_kind(read.places, kind_id), _sort(), options)
	if places.is_empty():
		return {}
	_walk.clear()
	var items: Array = []
	for index in places.size():
		var place: Reads.Place = places[index]
		_walk.append(WorkListController.place_model(place))
		_list.show_places(WorkListController._tiles_of(places))
		var alone: Array[Reads.Place] = [place]
		var bands: Array[Reads.Band] = [read]
		var item := PlacesModel.item("place_%d" % index, Model.called_name(place, options), str(place.hands),
			PlacesModel.art_of(place), JobModel.action(P.OP_PLACE, {"at": index}),
			PlacesModel.warning_of(place, options), PlacesModel.is_danger(place),
			Model.warnings_hover(alone, bands, options))
		item["where"] = Model.where_text(place)
		items.append(item)
	# The line has room for food; everything the places give is on its hover.
	var all_yields := PlacesModel.yields_text(places, options)
	var food := PlacesModel.food_text(places, options)
	var said := PlacesModel.quiet([read.name, PlacesModel.hands_text(PlacesModel.hands_of(places)),
		food if food != "" else all_yields])
	if food != "" and food != all_yields and not said.is_empty():
		said[-1]["tooltip"] = all_yields
	return PlacesModel.panel(Model.kind_name(kind_id, options), said, items, [], painting, true)


## Nearest first; each opens its own job.
func _free_panel(read: Reads.Band, food_only: bool, options: Model.Options, painting: Dictionary) -> Dictionary:
	var places := Reads.free_places(_list.context(), _labor.player_band_by_entity(read.entity), food_only)
	if places.is_empty():
		return {}
	var items: Array = []
	for index in places.size():
		var place: Reads.Place = places[index]
		var item := PlacesModel.item("free_%d" % index, Model.called_name(place, options), "",
			PlacesModel.art_of(place), _work_action(place), "", false, "")
		item["where"] = Model.where_text(place)
		item["under"] = Model.item_name(place.material, options) if place.material != "" else P.GIVES_FOOD
		items.append(item)
	_list.show_places(WorkListController._tiles_of(places))
	var count := P.FREE_COUNT_ONE if places.size() == 1 else P.FREE_COUNT_MANY % HudArmyVocab.grouped(places.size())
	var said := PlacesModel.quiet([read.name, count])
	return PlacesModel.panel(P.FREE_TITLE, said, items, [], painting, true)


func _reads() -> Array[Reads.Band]:
	var bands: Array = []
	for entity: int in _bands:
		var band := _labor.player_band_by_entity(entity)
		if not band.is_empty():
			bands.append(band)
	return _list.bands_read(bands)


func _bands_panel(kind_id: String, options: Model.Options, painting: Dictionary) -> Dictionary:
	var items: Array = []
	var total := 0
	for read: Reads.Band in _reads():
		var figure := ""
		var under := ""
		var warn := ""
		var danger := false
		var art := HudObjectVocab.PERSON_GATHER
		if _order_kind != "":
			var order := read.order_of(_order_kind)
			if order == null:
				continue
			var on_it := _jobs.hands_on(read.entity, _order_kind)
			figure = str(on_it)
			total += on_it
			art = _order_art(_order_kind)
			var alone: Array[Reads.Band] = [read]
			var said := Model.order_note(Reads.orders_of(alone)[_order_kind],
				Model._order_places(Reads.kinds_of(alone, false), _order_kind), options)
			warn = said["text"]
			danger = said["tone"] == LookStyle.Tone.DANGER
		elif kind_id == Reads.KIND_ROADS:
			if read.road_hands <= 0 and read.road_shortfall <= 0.0 and not read.roads_unseen:
				continue
			figure = str(read.road_hands)
			total += read.road_hands
			art = Model._art_of(kind_id, [])
		elif kind_id != "":
			# A building nobody here holds yet: the bands that can raise it.
			var offered := PlacesModel.of_kind(read.offered, kind_id)
			if offered.is_empty():
				continue
			art = PlacesModel.art_of(offered[0])
			under = P.NOT_BUILT
		else:
			if _rule == Trouble.Rule.HANDS_FREE:
				if read.idle <= 0:
					continue
				art = HudObjectVocab.PERSON_IDLE
				total += read.idle
			figure = _rule_figure(read)
		# Under a name: the shortage, else what it gives, else its turns of food.
		if warn == "" and under == "" and _rule != Trouble.Rule.HANDS_FREE:
			under = _promise(read, figure, options)
		var item := PlacesModel.item("band_%d" % read.entity, read.name, figure, art,
			JobModel.action(P.OP_BAND_PRESS, {"entity": read.entity, "kind": kind_id}), warn, danger, "")
		item["under"] = under
		item["bands"] = [read.entity]
		items.append(item)
	if items.is_empty():
		return {}
	var heading := _bands_heading(kind_id, options)
	# One band is its own sum, said once, by its line.
	var said: Array = [] if items.size() == 1 else PlacesModel.quiet([Model.counted(items.size(), options.group_noun),
		PlacesModel.hands_text(total) if total > 0 else ""])
	return PlacesModel.panel(heading, said, items, [], painting, true)


func _bands_heading(kind_id: String, options: Model.Options) -> String:
	if _order_kind != "":
		return HudOrdersVocab.order_name(_order_kind)
	if kind_id != "":
		return Model.kind_name(kind_id, options)
	match _rule:
		Trouble.Rule.MORALE:
			return W.MORALE_NAME
		Trouble.Rule.OUTPUT:
			return W.OUTPUT_NAME
		Trouble.Rule.HANDS_FREE:
			return W.HANDS_NAME
	return W.FOOD_NAME


func _promise(read: Reads.Band, figure: String, options: Model.Options) -> String:
	var shown := PlacesModel.of_kind(read.places, Reads.KIND_ROADS)
	if _order_kind != "":
		var order := read.order_of(_order_kind)
		if order != null and order.take >= SourceForecast.FOOD_FLOW_MIN:
			return W.GAIN % [Model.figure_text(order.take), Model.item_name(_order_kind, options)]
	elif not shown.is_empty():
		var yields := PlacesModel.yields_text(shown, options)
		if yields != "":
			return yields
	var turns := Model.turns_text(read.food.turns)
	return "" if figure == turns else W.PROMISE_FOOD % turns


## An order's picture, the one its row in the list wears.
static func _order_art(kind: String) -> String:
	var none: Array[Reads.Place] = []
	return HudObjectVocab.GOODS_FOOD if kind == HudOrdersVocab.KIND_FOOD else Model._art_of(kind, none)


func _rule_figure(read: Reads.Band) -> String:
	match _rule:
		Trouble.Rule.MORALE:
			return "%d%%" % roundi(read.morale * 100.0)
		Trouble.Rule.OUTPUT:
			return "%d%%" % roundi(read.output * 100.0)
		Trouble.Rule.HANDS_FREE:
			return P.HANDS_FREE_FIGURE % HudArmyVocab.grouped(read.idle)
	return Model.turns_text(read.food.turns)


# ---- lists of things with their own job ------------------------------------------

func _works_panel(list: String, options: Model.Options, painting: Dictionary) -> Dictionary:
	var bands := _reads()
	var items: Array = []
	var heading := ""
	var said_hands := 0
	match list:
		Model.LIST_BUILDS, Model.LIST_STALLED:
			heading = W.BUILDING_NAME if list == Model.LIST_BUILDS else W.BUILDS_NAME
			for work: Array in Model.builds_of(bands, list == Model.LIST_STALLED):
				said_hands += Reads.builders_on(work)
				items.append(_build_item(work, bands, options))
		Model.LIST_LOST:
			heading = W.PLACES_NAME
			var lost: Array = []
			for band: Reads.Band in bands:
				lost.append_array(Trouble.lost_places(band))
			var works := Reads.works_of(lost)
			works.sort_custom(func(a: Array, b: Array) -> bool:
				return a[0].warning_of(Reads.Warn.LOST).turns < b[0].warning_of(Reads.Warn.LOST).turns)
			for work: Array in works:
				items.append(_work_item(work, bands, options))
		Model.LIST_SHORT_ORDERS:
			heading = W.ORDERS_NAME
			for band: Reads.Band in bands:
				for order: Reads.Order in band.orders:
					if order.is_short():
						said_hands += order.hands
						items.append(_order_item(band, order, options))
		_:
			heading = Model.kind_name(list, options)
			var places: Array = []
			for band: Reads.Band in bands:
				places.append_array(PlacesModel.of_kind(band.places, list))
			for work: Array in Reads.works_of(PlacesModel.sorted(places, _sort(), options)):
				said_hands += PlacesModel.hands_of(work)
				items.append(_work_item(work, bands, options))
	if items.is_empty():
		return {}
	var shown: Array = []
	for band: Reads.Band in bands:
		shown.append_array(PlacesModel.of_kind(band.places, list))
	_list.show_places(WorkListController._tiles_of(shown))
	var said := PlacesModel.quiet([PlacesModel.hands_text(said_hands) if said_hands > 0 else ""])
	return PlacesModel.panel(heading, said, items, [], painting, true)


func _places_of_work(key: String) -> Array:
	var out: Array = []
	for read: Reads.Band in _reads():
		out.append_array(read.places.filter(func(place: Reads.Place) -> bool: return place.work_key() == key))
	return out


func _crew_panel(key: String, options: Model.Options, painting: Dictionary) -> Dictionary:
	var items: Array = []
	var heading := ""
	var total := 0
	for read: Reads.Band in _reads():
		var mine := read.places.filter(func(place: Reads.Place) -> bool: return place.work_key() == key)
		if mine.is_empty():
			continue
		var place: Reads.Place = mine[0]
		var hands := PlacesModel.hands_of(mine)
		total += hands
		heading = Model.place_name(place, options)
		var alone: Array[Reads.Place] = [place]
		var bands: Array[Reads.Band] = [read]
		var item := PlacesModel.item("crew_%d" % read.entity, read.name, str(hands), PlacesModel.art_of(place),
			_work_action(place), PlacesModel.warning_of(place, options), PlacesModel.is_danger(place),
			Model.warnings_hover(alone, bands, options))
		item["bands"] = [read.entity]
		items.append(item)
	if items.is_empty():
		return {}
	_list.show_places(WorkListController._tiles_of(_places_of_work(key)))
	var said := PlacesModel.quiet([Model.counted(items.size(), options.group_noun),
		PlacesModel.hands_text(total)])
	return PlacesModel.panel(heading, said, items, [], painting, false)


## A work with one band on it opens its job; with several, the list of them.
static func _press_of(work: Array) -> Dictionary:
	var first: Reads.Place = work[0]
	if work.all(func(place: Reads.Place) -> bool: return place.band == first.band):
		return _work_action(first)
	return JobModel.action(P.OP_CREWS, {"key": first.work_key()})


## The press of a thing that has its own job.
static func _work_action(place: Reads.Place) -> Dictionary:
	return JobModel.action(P.OP_WORK, {"x": place.x, "y": place.y, "herd_id": place.herd_id,
		"material": place.material, "branch": place.branch, "kind": place.labor_kind,
		"kind_id": place.kind_id, "entity": place.band})


func _work_item(work: Array, bands: Array[Reads.Band], options: Model.Options) -> Dictionary:
	var first: Reads.Place = work[0]
	var worst: Reads.Place = PlacesModel.sorted(work, PlacesModel.SORT_TROUBLE, options)[0]
	var figure := str(PlacesModel.hands_of(work))
	var warn := PlacesModel.warning_of(worst, options)
	if first.labor_kind == HudConst.LABOR_KIND_ROADWORK:
		figure = HudRouteVocab.rung_name_in(_topbar.route_rungs(), first.rung).capitalize()
		var short := _road_short(first, options)
		if short != "":
			warn = short
	var alone: Array[Reads.Place] = [worst]
	var item := PlacesModel.item("work_" + first.work_key(), Model.called_name(first, options), figure,
		PlacesModel.art_of(first), _press_of(work), warn, PlacesModel.is_danger(worst),
		Model.warnings_hover(alone, bands, options))
	item["side"] = Model.whose(work, bands)
	item["where"] = Model.where_text(first)
	item["bands"] = work.map(func(place: Reads.Place) -> int: return place.band)
	return item


## A build: what is raised, whose, who is on it and how long it has.
func _build_item(work: Array, bands: Array[Reads.Band], options: Model.Options) -> Dictionary:
	var first: Reads.Place = work[0]
	var builders := Reads.builders_on(work)
	var item := PlacesModel.item("build_" + first.work_key(), P.NAME_AT_BAND % [
		Model.called_name(first, options), Model.whose(work, bands)], str(builders) if builders > 0 else "",
		PlacesModel.art_of(first), _press_of(work), W.NOBODY_BUILDING if builders <= 0 else "", false,
		Model.build_line(work, bands, options))
	item["side"] = P.BUILDING_SIDE if builders > 0 else ""
	item["where"] = Model.where_text(first)
	item["under"] = Model.about_turns(first.build_turns) if builders > 0 else ""
	item["bands"] = work.map(func(place: Reads.Place) -> int: return place.band)
	return item


func _order_item(band: Reads.Band, order: Reads.Order, options: Model.Options) -> Dictionary:
	var alone: Array[Reads.Band] = [band]
	var sum: Reads.OrderSum = Reads.orders_of(alone)[order.kind]
	var said := Model.order_note(sum, Model._order_places(Reads.kinds_of(alone, false), order.kind), options)
	var item := PlacesModel.item("order_%d_%s" % [band.entity, order.kind],
		P.NAME_AT_BAND % [HudOrdersVocab.order_name(order.kind), band.name], str(order.hands),
		_order_art(order.kind),
		JobModel.action(P.OP_ORDER, {"entity": band.entity, "order": order.kind}), said["text"],
		said["tone"] == LookStyle.Tone.DANGER, "")
	item["bands"] = [band.entity]
	return item


# ---- the big view of a list, and the split of all hands ---------------------------

## A list's things written out, under the hands of every band of the page.
func _list_big(panel: Dictionary) -> Dictionary:
	if panel.is_empty():
		return {}
	var rows: Array = []
	for item: Dictionary in panel[V.ITEMS]:
		var words := PackedStringArray()
		for key: String in ["figure", "side", "warn", "under"]:
			if String(item.get(key, "")) != "":
				words.append(String(item[key]))
		rows.append(JobModelAbout.row(String(item["name"]), W.HOVER_JOIN.join(words),
			String(item.get("tooltip", "")), item["action"]))
	var bands: Array = _bandpanel.list_subject().get("bands", [])
	return {"title": String(panel["heading"]), "quiet": panel["quiet"], "verbs": [], "columns": [], J.TALL: true,
		"sections": [hands_section(bands), {J.KIND: J.S_FACTS, J.ID: P.LIST_SECTION, J.SIDE: 1, "title": "",
			"rows": rows}]}


## The split of all hands of `bands` as one bar and its words: on the leaders' orders, on your own places,
## in standing roles, walking home, free. The parts add up to the working people.
func hands_section(bands: Array) -> Dictionary:
	var sums: Array[int] = [0, 0, 0, 0, 0]
	for band: Dictionary in bands:
		var left := int(band.get("working_age", 0))
		var free := mini(_labor.people_idle(band), left)
		left -= free
		var breakdown := _labor.working_breakdown(band)
		var roles := mini(int(breakdown.get(HudWorkVocab.WORKING_PART_ROLES, 0)), left)
		left -= roles
		var homeward := mini(int(breakdown.get(HudWorkVocab.WORKING_PART_HOMEWARD, 0)), left)
		left -= homeward
		var taken := 0
		for order: Dictionary in HudOrdersVocab.chief_orders(HudOrdersVocab.shown_orders(band)):
			taken += HudOrdersVocab.crew_of(order)
		taken = mini(taken, left)
		left -= taken
		var split: Array[int] = [taken, left, roles, homeward, free]
		for index in sums.size():
			sums[index] += split[index]
	var orders_words := P.HANDS_ORDERS % sums[0]
	if bands.size() == 1:
		orders_words = HudOrdersVocab.SUMMARY_TIP_ORDERS_FORMAT % [sums[0],
			HudOrdersVocab.possessive_lower(bands[0])]
	var words: Array[String] = [orders_words,
		HudOrdersVocab.SUMMARY_TIP_YOURS_FORMAT % sums[1],
		HudOrdersVocab.SUMMARY_TIP_JOB_PART_FORMAT % [sums[2], HudWorkVocab.WORKING_PART_ROLES.to_lower()],
		HudOrdersVocab.SUMMARY_TIP_PART_FORMAT % [sums[3], HudWorkVocab.WORKING_PART_HOMEWARD.to_lower()],
		HudOrdersVocab.SUMMARY_TIP_IDLE_FORMAT % sums[4]]
	var parts: Array = []
	for index in sums.size():
		if sums[index] > 0:
			parts.append({"part": index, "count": sums[index], "words": words[index]})
	return {J.KIND: J.S_HANDS, J.ID: P.HANDS_SECTION, J.SIDE: 0, "title": P.HANDS_TITLE, "parts": parts}


func _roads_panel(read: Reads.Band, options: Model.Options, painting: Dictionary) -> Dictionary:
	var places := PlacesModel.of_kind(read.places, Reads.KIND_ROADS)
	var pool := _labor.roadwork_pool_state(read.source)
	var demanded := float(pool.get("demand", SourceForecast.NO_UPKEEP_DEMAND)) >= SourceForecast.UPKEEP_WORK_MIN
	if places.is_empty() and not demanded:
		return {}
	var items: Array = []
	for index in places.size():
		var place: Reads.Place = places[index]
		var alone: Array[Reads.Place] = [place]
		var bands: Array[Reads.Band] = [read]
		var short := _road_short(place, options)
		var warn := short if short != "" else PlacesModel.warning_of(place, options)
		if warn == "" and place.building:
			warn = P.BEING_BUILT % HudFormat.progress_percent(place.build_fraction)
		items.append(PlacesModel.item("road_%d" % index, Model.where_text(place),
			HudRouteVocab.rung_name_in(_topbar.route_rungs(), place.rung).capitalize(), PlacesModel.art_of(place),
			JobModel.action(P.OP_ROAD, {"x": place.x, "y": place.y}), warn, PlacesModel.is_danger(place),
			Model.warnings_hover(alone, bands, options)))
	var verbs: Array = []
	if demanded:
		var mode := _labor.upkeep_fund_mode(read.source)
		var best := mode == HudConst.UPKEEP_FUND_MODE_PRIORITY
		verbs.append({"word": P.SHARE % (P.SHARE_BEST if best else P.SHARE_EVEN),
			"tooltip": HudWorkVocab.UPKEEP_MODE_PRIORITY_HINT if best else HudWorkVocab.UPKEEP_MODE_SPREAD_HINT,
			"action": JobModel.action(P.OP_SHARE, {"mode": HudConst.UPKEEP_FUND_MODE_SPREAD if best
				else HudConst.UPKEEP_FUND_MODE_PRIORITY})})
	var lines: Array = [read.name, PlacesModel.hands_text(read.road_hands),
		P.NO_ROADS if places.is_empty() else ""]
	lines.append_array(_road_pool_lines(read, options))
	var said := PlacesModel.quiet(lines)
	return PlacesModel.panel(P.ROADS, said, items, verbs, painting, false)


func _offer_panel(read: Reads.Band, kind_id: String, options: Model.Options,
		painting: Dictionary) -> Dictionary:
	var held: Reads.Place = null
	for place: Reads.Place in read.offered + read.places:
		if place.kind_id == kind_id and place.labor_kind == HudConst.LABOR_KIND_BAND:
			held = place
			break
	if held == null:
		return {}
	var state := ""
	if held.offered:
		state = P.NOT_BUILT
	elif held.building:
		state = P.BEING_BUILT % HudFormat.progress_percent(held.build_fraction)
	var name := Model.kind_name(kind_id, options)
	var alone: Array[Reads.Place] = [held]
	var bands: Array[Reads.Band] = [read]
	var hover := Model.warnings_hover(alone, bands, options)
	var items: Array = [PlacesModel.item("offer", name, str(held.hands) if held.hands > 0 else "",
		PlacesModel.art_of(held), {}, PlacesModel.warning_of(held, options), false, hover)]
	items[0]["dim"] = held.offered
	var verbs: Array = []
	if held.building:
		verbs.append({"word": P.STOP_BUILDING, "tooltip": HudStorageVocab.STOP_BUTTON_TOOLTIP,
			"action": JobModel.action(P.OP_STOP_IMPROVEMENT, {"branch": held.branch})})
	elif held.offered:
		verbs.append({"word": P.BUILD, "go": true, "action": JobModel.action(P.OP_BUILD_IMPROVEMENT,
			{"branch": held.branch})})
	var lines: Array = [read.name, state]
	lines.append_array(_price_lines(held.branch, read.entity))
	var said := PlacesModel.quiet(lines)
	var band := _labor.player_band_by_entity(read.entity)
	for assignment: Dictionary in _labor.band_improvement_assignments_of(band):
		if String(assignment.get("branch", "")) == held.branch:
			said.append_array(JobModel.levied(band, assignment))
	return PlacesModel.panel(name, said, items, verbs, painting, false)


## What the rung costs to raise and to keep, and what it is made of against what is on hand: the sim lists
## only the rungs the band does not hold, so a standing one says none of it.
func _price_lines(branch: String, band_entity: int) -> Array:
	var save := HudStorageVocab.save_of(_labor.player_band_by_entity(band_entity), branch)
	var out: Array = []
	var build := float(save.get(P.SAVE_BUILD_WORK, 0.0))
	var keep := float(save.get(P.SAVE_UPKEEP_WORK, 0.0))
	if build > 0.0 and keep > 0.0:
		out.append(P.PRICE_BUILD_THEN % [HudStorageVocab.format_material(build), HudStorageVocab.format_material(keep)])
	elif build > 0.0:
		out.append(P.PRICE_BUILD % HudStorageVocab.format_material(build))
	elif keep > 0.0:
		out.append(P.PRICE_KEEP % HudStorageVocab.format_material(keep))
	if float(save.get(HudStorageVocab.MATERIAL_NEEDED_KEY, 0.0)) > 0.0:
		out.append(HudStorageVocab.materials_line(save))
	return out


## What a road's keeping is short of: hands, and the tools by name. `""` for a road that is kept.
func _road_short(place: Reads.Place, options: Model.Options) -> String:
	var road := {}
	for row: Dictionary in _labor.roads():
		if HudRouteVocab.tile_of(row) == Vector2i(place.x, place.y):
			road = row
	if road.is_empty() or not HudRouteVocab.is_keeping_short(road):
		return ""
	var said := PackedStringArray()
	var state := SourceForecast.upkeep_state(road, SourceForecast.BARE_SOURCE_PREFIX)
	if SourceForecast.upkeep_is_short(state):
		var hands := int(state["crew"]) \
			- floori(SourceForecast.upkeep_hands(road, SourceForecast.BARE_SOURCE_PREFIX))
		if hands > 0:
			said.append(Model.hands_short_text(hands))
	var toe := HudWorkVocab.toe_short_by_item(
		SourceForecast.upkeep_toe(road, SourceForecast.BARE_SOURCE_PREFIX))
	for item: String in toe:
		var count := ceili(float(toe[item]))
		var called := Model.item_name(item, options)
		said.append(P.ROAD_TOOLS_SHORT % [count, called if count == 1 else called + "s"])
	return W.HOVER_JOIN.join(said)


## How much of the band's keeping is covered, the tools it lacks and the road hands with nothing to do.
func _road_pool_lines(read: Reads.Band, options: Model.Options) -> Array:
	var pool := _labor.roadwork_pool_state(read.source)
	var cover := {HudWorkVocab.POOL_COVERAGE_SUPPLY_KEY: float(pool["supplied"]),
		HudWorkVocab.POOL_COVERAGE_ASKED_KEY: float(pool["demand"]),
		HudWorkVocab.POOL_COVERAGE_SHORTFALL_KEY: float(pool["shortfall"])}
	var crew := HudBandLaborState.pool_crew_for(read.source, HudConst.LABOR_KIND_ROADWORK)
	return [HudWorkVocab.upkeep_pool_coverage_line(cover),
		HudWorkVocab.pool_tools_short_line(
			HudBandLaborState.pool_toe_for(read.source, HudConst.LABOR_KIND_ROADWORK),
			HudWorkVocab.upkeep_pool_is_short(cover), HudConst.LABOR_KIND_ROADWORK, options.item_names),
		HudWorkVocab.upkeep_pool_idle_line(float(crew.get(HudBandLaborState.POOL_CREW_IDLE_KEY, 0.0)))]


# ---- presses ---------------------------------------------------------------------

## The `‹ ›` of a job opened from the places panel, `{}` where it was not.
func walk_step() -> Dictionary:
	if _walk.size() < 2:
		return {}
	return {"prev": JobModel.action(P.OP_WALK, {"direction": -1}),
		"next": JobModel.action(P.OP_WALK, {"direction": 1})}


## Every press of these panels, and the big view's.
## A press in the list's panel. Like a row of the list itself, it leaves the list on its page.
func act(action: Dictionary) -> void:
	_bandpanel.keeping_subject(_act.bind(action))


func _act(action: Dictionary) -> void:
	var subject := _jobs.subject_key()
	var parts := subject.split(":", true, P.SUBJECT_PARTS - 1)
	var band := _labor.player_band_by_entity(int(parts[2])) if subject.begins_with(P.SUBJECT) else {}
	match String(action.get(J.OP, "")):
		J.OP_BIG:
			_jobs.open_big()
		J.OP_CLOSE_BIG:
			_jobs.close_big()
		J.OP_BACK:
			_jobs.close()
		P.OP_SORT:
			var panel := _bandpanel.panel()
			if panel != null:
				panel.set_work_sort_pref(PlacesModel.next_sort(panel.work_sort_pref()))
			_jobs.redraw()
		P.OP_PLACE:
			if action.has("at"):
				_open_walked(int(action["at"]))
			else:
				var model := action.duplicate()
				_jobs.close()
				_bandpanel.open_source(model)
		P.OP_WALK:
			_open_walked(posmod(_at + int(action["direction"]), _walk.size()))
		P.OP_BAND_PRESS:
			var entity := int(action["entity"])
			var kind_id := String(action["kind"])
			var order_kind := _order_kind
			var rule := _rule
			_jobs.close()
			_bandpanel.jump_to_band_entity(entity)
			if order_kind != "":
				_jobs.open_kind(entity, order_kind)
			elif kind_id == Reads.KIND_ROADS:
				open_roads(entity)
			elif kind_id != "":
				open_offer(entity, kind_id)
			elif rule == Trouble.Rule.MORALE or rule == Trouble.Rule.OUTPUT:
				_jobs.open_about(J.ABOUT_COLUMN_ID % WorkListController.MORALE_COLUMN)
			elif rule == Trouble.Rule.HANDS_FREE:
				open_free(entity)
			else:
				_open_food(entity)
		P.OP_WORK:
			var model := action.duplicate()
			_jobs.close()
			_list.open_work(model)
		P.OP_CREWS:
			_list.open_crewed(_places_of_work(String(action["key"])))
		P.OP_ORDER:
			var entity := int(action["entity"])
			_jobs.close()
			_bandpanel.jump_to_band_entity(entity)
			_jobs.open_kind(entity, String(action["order"]))
		P.OP_ROAD:
			_jobs.open_road_at(int(action["x"]), int(action["y"]))
		P.OP_SHARE:
			_bandpanel.send_upkeep_mode(band, String(action["mode"]))
			_jobs.redraw()
		P.OP_BUILD_IMPROVEMENT:
			_bandpanel.send_build_improvement(band, String(action["branch"]))
			_jobs.redraw()
		P.OP_STOP_IMPROVEMENT:
			_bandpanel.send_stop_improvement(band, String(action["branch"]))
			_jobs.redraw()


## A band's food: its order, else its places of food, else the band itself.
func _open_food(entity: int) -> void:
	var read := Reads.read_band(_list.context(), _labor.player_band_by_entity(entity))
	if read.order_of(Reads.KIND_FOOD) != null:
		_jobs.open_kind(entity, Reads.KIND_FOOD)
	elif not PlacesModel.of_kind(read.places, Reads.KIND_FOOD).is_empty():
		open_places(entity, Reads.KIND_FOOD)
	else:
		open_free(entity, true)


func _open_walked(index: int) -> void:
	if index < 0 or index >= _walk.size():
		return
	var walk := _walk.duplicate()
	_jobs.close()
	_bandpanel.open_source(walk[index])
	_walk = walk
	_at = index
	_jobs.redraw()


## A road being built is withdrawn from its keeper's queue.
func stop_road(keeper: Dictionary, tile_info: Dictionary) -> void:
	_bandpanel.send_unqueue_road(keeper, int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))


## A short kit is made on a bench.
func open_bench(band: Dictionary) -> void:
	_bandpanel.production_requested.emit(band)


func show_band(band_id: int) -> void:
	_bandpanel.jump_to_builder_band(band_id)


## The last line of a band's own big view: why its work yields less, and every hand taken off at once.
func add_about_foot(model: Dictionary, band: Dictionary) -> void:
	if band.is_empty() or not HudConst.is_player_unit(band):
		return
	(model["sections"] as Array).append(hands_section([band]))
	_add_morale_causes(model, band)
	var lines: Array = []
	if _worked(band) > 0:
		lines.append(JobModel.line("", false, "", {"word": P.UNASSIGN_ALL, "action": {
			V.ACTION: P.ACT_UNASSIGN_ALL, "band": int(band.get("entity", -1))}}))
	if not lines.is_empty():
		(model["sections"] as Array).append({J.KIND: J.S_NOTES, J.ID: P.SECTION_FOOT, J.SIDE: 0, "lines": lines})


## Morale lists what moves it, each with its sign, worst first.
func _add_morale_causes(model: Dictionary, band: Dictionary) -> void:
	var causes: Array = []
	for cause: Array in _bandpanel.morale_causes(band):
		var change := float(cause[0])
		causes.append(P.MORALE_CAUSE % [P.SIGN_UP if change > 0.0 else P.SIGN_DOWN, absf(change) * 100.0, cause[1]])
	if causes.is_empty():
		return
	for section: Dictionary in model["sections"]:
		if String(section.get(J.ID, "")) == J.ABOUT_COLUMN_ID % WorkListController.MORALE_COLUMN:
			# One cause a line: a column with no picture keeps them apart.
			section["art"] = ""
			section["lines"] = causes


func unassign_all(band_entity: int) -> void:
	var band := _labor.player_band_by_entity(band_entity)
	_bandpanel.confirm_unassign_all(band, _worked(band))


## How many places `Unassign all` clears: its scope is gathering and hunting.
func _worked(band: Dictionary) -> int:
	return HudBandLaborState.labor_assignments_of(band).filter(func(row: Dictionary) -> bool:
		var kind := String(row.get("kind", "")).to_lower()
		return (kind == SourceForecast.LABOR_KIND_FORAGE or kind == SourceForecast.LABOR_KIND_HUNT) \
			and (int(row.get("workers", 0)) > 0 or bool(row.get("move_with_herd", false)))).size()
