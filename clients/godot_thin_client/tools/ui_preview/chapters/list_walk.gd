extends RefCounted

## **WHAT A ROW OR HEADING COUNTS IS EXACTLY WHAT ITS PRESS LISTS**, on a band's, a tribe's, a city's and
## the faction's page alike. Every heading and row of a big fixture is pressed: its panel opens, lists
## something, lists as many as were counted, and no row stays lit where nothing opened. Then the list is
## given three window sizes and nothing of it may stand past its edges.
##
## One chapter of the `ui_preview` state walk. It mounts its own panel and takes it down again.

## The checkpoints this chapter owes the walk, as a floor.
const EXPECTED_CHECKPOINTS := 40

const WorkListCh := preload("res://tools/ui_preview/chapters/work_list.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const V := preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const J := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const JobKind := preload("res://src/scripts/ui/hud/JobModelKind.gd")

const TileBranches := preload("res://tools/ui_preview/chapters/tile_branches.gd")
const HexCard := preload("res://src/scripts/ui/hud/hud_hex_card_vocab.gd")

const CITY_ID := 41
const CITY_NAME := "Highmoor"
const TRIBE_ID := 7
const TRIBE_NAME := "Reedwater tribe"
const WARDS := 12
const MEMBERS := 3
const FIRST_WARD := 20
const FIRST_MEMBER := 40
const LONE := 1
const CHIEF_HANDS := 30
const WOOD_TAKE := 2.0
const STORE_BRANCH := "goods_stores"
const STORE_KIND := "storehouse"
const STORE_SKILL := "building"
const STORE_WORK := 60.0
## Every other ward has hands free, so the free-hands counts are not "all of them".
const FREE_EVERY := 2
const FREE_WORKING_AGE := 400
## A runway that rounds down to one whole turn less than it rounds to.
const PART_TURNS := 55.7
const PART_TURNS_WORDS := "55 turns"
const FALL_DRAW := 22.56
const FALL_TAKE := 7.66
const FALL_SUMS := ["14.9", "7.7", "22.6"]
const LONG_NAME := "Wild emmer and chickpea"
const QUESTION_ID := "list_walk_question"
const WORK_ID := "list_walk_work"
const PAGED_ROOM := Vector2(412, 420)
const WINDOWS: Array[Vector2i] = [Vector2i(3840, 1050), Vector2i(1280, 800), Vector2i(1920, 1080)]
const EDGE_SLACK := 1.0
## `4 places`, `12 wards`: a count a press must list.
const COUNTED_PATTERN := "^(\\d+) (?:places?|wards?|bands?|roads?)$"
const GROUP_PATTERN := "^(\\d+) of \\d+ (?:wards|bands)"
const REACH_PATTERN := "^(\\d+) places? in reach$"

var h = null
var _world = null
var _land = null
var _lit: Array = []
var _panel: BandCityPanel = null


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	_panel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(_panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(_panel)
	_world = WorkListCh.new()
	_world.h = h
	_world._labor = h._hud._band_labor
	_world._workings = WorkListCh.WorkingsCh.new()
	_world._workings.h = h
	_world._fill_world()
	h._hud.update_deposit_rungs(_world._workings._deposit_catalog())
	_stand_store()
	_land = LandReadouts.new()
	_land.h = h
	h._hud.alert_focus_requested.connect(_on_focus)

	var lone: Dictionary = _world._band("Saltmarch", LONE)
	h._hud.work_places_lit.connect(_on_lit)
	await _open([lone], _shows_band(lone))
	await _walk("a band")
	await _lights()
	var members: Array = []
	for index in MEMBERS:
		var member := _banded(FIRST_MEMBER + index)
		member["tribe_id"] = TRIBE_ID
		member["tribe_name"] = TRIBE_NAME
		members.append(member)
	await _open(members, func() -> void: h._hud._bandpanel.render_tribe(TRIBE_ID))
	await _walk("a tribe")
	var wards: Array = []
	for index in WARDS:
		var ward := _banded(FIRST_WARD + index)
		ward["city_id"] = CITY_ID
		ward["city_name"] = CITY_NAME
		wards.append(ward)
	await _open(wards, func() -> void: h._hud._bandpanel.render_city(CITY_ID))
	await _walk("a city of %d wards" % WARDS)
	await _open(wards + members + [lone], func() -> void: h._hud._bandpanel.render_faction())
	await _walk("the faction")
	await _order_hands()
	await _rules(lone)
	await _stage_makes_way(lone)
	await _subject_and_escape()
	await _figures()
	await _names_and_counts()
	await _row_stays()
	await _resize()

	h._hud.work_places_lit.disconnect(_on_lit)
	h._hud.alert_focus_requested.disconnect(_on_focus)
	h._hud._jobs.close()
	_panel.queue_free()
	h._hud.update_band_alerts([])
	h._hud.release_selection()
	await h._settle()


## The storehouse the band's list names, ours, with its ladder.
func _stand_store() -> void:
	var tiles := TileBranches.new()
	h._hud.update_ladder_rungs([
		tiles._rung("goods_stores:unhoused", STORE_BRANCH, 1, "No store", "no store", "", "", "", 0.0, 0.0, "", 0.0),
		tiles._rung("goods_stores:storehouse", STORE_BRANCH, 2, "Storehouse", "a storehouse", "raise", STORE_SKILL,
			"goods_stores:unhoused", STORE_WORK, 0.0, "", 0.0)])
	var rows: Array = h._hud._band_labor.tile_improvements().duplicate(true)
	for row: Dictionary in rows:
		row["own_people"] = true
	h._hud.update_tile_improvements(rows)


## The map's half of a press on a hex: the tile is shown.
func _on_focus(x: int, y: int) -> void:
	var ground: Dictionary = _land._river_tile_fixture(_land.RIVER_MASK_NONE)
	ground["x"] = x
	ground["y"] = y
	var patch: Dictionary = h._hud._band_labor.forage_patch_lookup().get(Vector2i(x, y), {})
	for key: String in patch:
		if key != "x" and key != "y":
			ground["patch_" + key] = patch[key]
	var wood: Dictionary = _world._workings._wood_working(WOOD_TAKE)
	var stone: Dictionary = _world._workings._stone_working(WOOD_TAKE)
	for working: Dictionary in [wood, stone]:
		working["tile_x"] = x
		working["tile_y"] = y
	ground["deposits"] = [wood, stone]
	if Vector2i(x, y) == WorkListCh.STORE_AT:
		ground[HexCard.INFO_STORES] = [{"tile": WorkListCh.STORE_AT, "store": STORE_KIND, "branch": STORE_BRANCH,
			"going": false, "progress": 0.0, "stalled": false}]
	# A hex a band stands on picks the band, as the map's press does.
	for band: Dictionary in h._hud._band_labor.player_bands():
		if int(band.get("current_x", -1)) == x and int(band.get("current_y", -1)) == y:
			var unit := band.duplicate(true)
			unit["tile_info"] = ground
			h._hud.show_unit_selection(unit)
			return
	h._show_tile(ground)


func _banded(entity: int) -> Dictionary:
	var extra := {}
	if entity % FREE_EVERY == 0:
		extra = {"working_age": FREE_WORKING_AGE, "idle_workers": FREE_WORKING_AGE / 2}
	return _world._band("Ward %d" % entity, entity, extra)


func _open(bands: Array, shows: Callable) -> void:
	h._hud._jobs.close()
	h._hud.update_band_alerts(bands)
	shows.call()
	_panel.set_active_tab(BandCityPanel.ZONE_WORK)
	await h._settle()
	await h._settle()


func _view() -> WorkListView:
	return h._hud._worklist.view


func _facts() -> Dictionary:
	return h._hud._landpanel.facts()


func _match(pattern: String, text: String) -> int:
	var found := RegEx.create_from_string(pattern).search(text)
	return -1 if found == null else int(found.get_string(1))


## Every heading and row of the page: pressed, and what it counted held against what is listed.
func _walk(page: String) -> void:
	var presses: Array = []
	var heading: Model.Heading = _view()._model.heading
	var counted := _match(GROUP_PATTERN, heading.status) if heading.action.press == Model.Press.BANDS \
		or heading.action.press == Model.Press.HANDS else -1
	if heading.action.press == Model.Press.HANDS and counted < 0:
		counted = _match(REACH_PATTERN, heading.right_small)
	presses.append(["heading", heading.action, counted])
	for item in _view()._model.items:
		if item is Model.Row:
			var row := item as Model.Row
			presses.append([row.id, row.action, _match(COUNTED_PATTERN, row.quiet)])
	var shut: Array[String] = []
	var wrong: Array[String] = []
	var counts := 0
	var shared := 0
	var left: Array[String] = []
	var key := String(h._hud._bandpanel.list_subject()["key"])
	for press: Array in presses:
		h._hud._jobs.close()
		# With no hex picked, a press picks one itself.
		h._hud.release_selection()
		await h._settle()
		_view().asked.emit(press[1])
		await h._settle()
		await h._settle()
		if String(h._hud._bandpanel.list_subject()["key"]) != key:
			left.append("%s -> %s" % [press[0], h._hud._bandpanel.list_subject()["key"]])
		var open: bool = h._hud._jobs.is_open()
		if not open:
			shut.append("%s (lit %s)" % [press[0], _view()._open_id])
			continue
		var listed: Array = _facts().get(V.ITEMS, [])
		if int(press[2]) < 0:
			continue
		counts += 1
		# A work several bands are on lists them; one band's opens its job, which lists nothing.
		var on_it := {}
		for place: Reads.Place in (press[1] as Model.Action).places:
			on_it[place.band] = true
		if (press[1] as Model.Action).press == Model.Press.PLACE and (press[1] as Model.Action).group \
				and on_it.size() > 1:
			var hands := listed.filter(func(item: Dictionary) -> bool: return int(item.get("figure", "0")) > 0)
			if _facts().get("kind", "") == "places" and listed.size() == on_it.size() and hands.size() == listed.size():
				shared += 1
				var first: Dictionary = listed[0]
				_view().asked.emit(press[1])
				await h._settle()
				h._hud._jobs.places.act(first["action"])
				await h._settle()
				if not h._hud._jobs.is_open() or _facts().get("kind", "") == "places":
					wrong.append("%s: a ward on it does not open its job" % press[0])
			else:
				wrong.append("%s is %d bands' work, lists %s" % [press[0], on_it.size(), listed.map(
					func(item: Dictionary) -> String: return "%s %s" % [item["name"], item["figure"]])])
			continue
		if (press[1] as Model.Action).press == Model.Press.PLACE:
			if int(press[2]) != 1:
				wrong.append("%s counts %d, opens one place" % [press[0], press[2]])
			continue
		if listed.size() != int(press[2]):
			wrong.append("%s counts %d, lists %d" % [press[0], press[2], listed.size()])
	h._hud._jobs.close()
	await h._settle()
	h._assert_hud("list walk, %s: no press leaves the page it was made on (%s)" % [page, left], left.is_empty())
	h._assert_hud("list walk, %s: every press of %d opens and stays open (%s)" % [page, presses.size(), shut], shut.is_empty())
	h._assert_hud("list walk, %s: %d counts are what their presses list (%s)" % [page, counts, wrong], wrong.is_empty())
	h._assert_hud("list walk, %s: %d works several bands are on list them with their hands" % [page, shared],
		shared > 0 or page == "a band")


## A group's order panel says every hand on the good under each ward: the leader's and the player's.
func _order_hands() -> void:
	var wards: Array = []
	for index in MEMBERS:
		var chief: Dictionary = _world._chief(_world._food_work("forage", CHIEF_HANDS,
			WorkListCh.BERRIES + Vector2i(1, 0), 6.0), HudOrdersVocab.KIND_FOOD)
		var own: Array = _world._places()
		for place: Dictionary in own:
			# The wire states who of a row is kitted, which is what makes its food count.
			place["bare_staffed"] = place.get("workers", 0)
		var ward: Dictionary = _world._band("Ward %d" % index, FIRST_WARD + index, {"leader_kind": 1,
			"leader_name": "Ansa", "band_orders": _world._orders(), "labor_assignments": own + [chief]})
		ward["city_id"] = CITY_ID
		ward["city_name"] = CITY_NAME
		wards.append(ward)
	await _open(wards, func() -> void: h._hud._bandpanel.render_city(CITY_ID))
	var row: Model.Row = null
	for item in _view()._model.items:
		if item is Model.Row and (item as Model.Row).id == "order:" + HudOrdersVocab.KIND_FOOD:
			row = item
	var crew := 0
	for order: Dictionary in _world._orders():
		if String(order.get("kind", "")) == HudOrdersVocab.KIND_FOOD:
			crew = HudOrdersVocab.crew_of(order)
	_view().asked.emit(row.action)
	await h._settle()
	await h._settle()
	var figures: Array = _facts().get(V.ITEMS, []).map(func(item: Dictionary) -> int: return int(item["figure"]))
	h._assert_hud("list walk: a group order panel counts every hand on the good, the leader's %d and yours (%s)"
		% [crew, figures], not figures.is_empty() and figures.all(func(n: int) -> bool: return n > crew))
	h._hud._jobs.close()
	await h._settle()


## An open panel of places keeps them lit; shut, nothing is.
func _lights() -> void:
	var row: Model.Row = null
	for item in _view()._model.items:
		if item is Model.Row and (item as Model.Row).action.press == Model.Press.PLACES:
			row = item
			break
	if row == null:
		for item in _view()._model.items:
			if item is Model.Row and (item as Model.Row).id == "food":
				row = item
	h._hud._jobs.places.open_places(row.action.bands[0] if not row.action.bands.is_empty() else row.action.band, Reads.KIND_FOOD)
	await h._settle()
	var lit := _lit.duplicate()
	h._hud._jobs.close()
	await h._settle()
	h._assert_hud("list walk: the open panel's %d places are lit on the map, and none once it shuts (%s then %s)"
		% [lit.size(), lit, _lit], not lit.is_empty() and _lit.is_empty())


func _on_lit(tiles: Array) -> void:
	_lit = tiles


## The list keeps inside its panel whatever window it is given.
func _resize() -> void:
	var pinned: Vector2i = h._canvas_size
	for window: Vector2i in WINDOWS:
		h._canvas_size = window
		await h._settle()
		await h._settle()
		await h._settle()
		var card := _panel.card_rect().grow(EDGE_SLACK)
		var past: Array[String] = []
		_past(_view(), card, past)
		h._assert_hud("list walk: at %dx%d nothing of the list stands past its edges (%s in %s)"
			% [window.x, window.y, past.slice(0, 4), card], card.has_area() and past.is_empty())
		await h._save("list_walk_%dx%d" % [window.x, window.y])
	h._canvas_size = pinned
	await h._settle()


func _past(node: Node, card: Rect2, out: Array[String]) -> void:
	for child in node.get_children():
		var control := child as Control
		if control == null or not control.visible:
			continue
		if (control is Label or control is ObjectPicture) and control.size.x > 0.0 \
				and not card.encloses(control.get_global_rect()):
			out.append("%s %s" % [(control as Label).text if control is Label else "picture", control.get_global_rect()])
		_past(control, card, out)


## A band that has `rule` as its one worst trouble.
func _ruled(rule: int, entity: int) -> Dictionary:
	var places: Array = _world._places()
	var extra := {"labor_assignments": places}
	# The world's deer is being tamed with nobody on it: gone where no build is to stand idle.
	if rule == Trouble.Rule.HANDS_FREE or rule == Trouble.Rule.CALM:
		extra["labor_assignments"] = places.filter(func(row: Dictionary) -> bool: return row.get("fauna_id", "") != "deer")
	match rule:
		Trouble.Rule.FOOD_OUT:
			extra["turns_of_food"] = 3.0
		Trouble.Rule.MORALE:
			extra["morale"] = 0.16
		Trouble.Rule.PLACE_LOST:
			places.append(_world._hunt("slipping", 2, 1.0))
		Trouble.Rule.FOOD_FALLING:
			extra.merge({"turns_of_food": 8.0, "food_income": 1.0, "food_consumption": 12.0}, true)
		Trouble.Rule.OUTPUT:
			extra["output_multiplier"] = 0.5
		Trouble.Rule.ORDER_SHORT:
			extra.merge({"leader_kind": 1, "leader_name": "Ansa", "band_orders": _world._orders()}, true)
		Trouble.Rule.PLACES_SHORT:
			(places[1] as Dictionary).merge({"max_workers": 20, "useful_crew": 20}, true)
		Trouble.Rule.HANDS_FREE:
			extra.merge({"working_age": FREE_WORKING_AGE, "idle_workers": FREE_WORKING_AGE / 2}, true)
		Trouble.Rule.CALM:
			extra["storage_saves"] = []
	return _world._band("Ward %d" % entity, entity, extra)


## Every heading does something, on every page.
func _rules(lone: Dictionary) -> void:
	for page: String in ["a band", "a tribe", "a city", "the faction"]:
		var wrong: Array[String] = []
		var seen: Array[int] = []
		for rule: int in [Trouble.Rule.FOOD_OUT, Trouble.Rule.MORALE, Trouble.Rule.PLACE_LOST,
				Trouble.Rule.FOOD_FALLING, Trouble.Rule.OUTPUT, Trouble.Rule.ORDER_SHORT,
				Trouble.Rule.PLACES_SHORT, Trouble.Rule.BUILD_IDLE, Trouble.Rule.HANDS_FREE, Trouble.Rule.CALM]:
			var bands: Array = []
			for index in (1 if page == "a band" else MEMBERS):
				var band := _ruled(rule, FIRST_WARD + index)
				if page == "a tribe":
					band["tribe_id"] = TRIBE_ID
					band["tribe_name"] = TRIBE_NAME
				elif page == "a city":
					band["city_id"] = CITY_ID
					band["city_name"] = CITY_NAME
				bands.append(band)
			var shows := func() -> void:
				match page:
					"a band": _shows_band(bands[0]).call()
					"a tribe": h._hud._bandpanel.render_tribe(TRIBE_ID)
					"a city": h._hud._bandpanel.render_city(CITY_ID)
					"the faction": h._hud._bandpanel.render_faction()
			await _open(bands, shows)
			h._hud.release_selection()
			await h._settle()
			var heading: Model.Heading = _view()._model.heading
			seen.append(heading.rule)
			_view().heading_node().heading_pressed.emit()
			await h._settle()
			await h._settle()
			if not h._hud._jobs.is_open():
				wrong.append("rule %d (%s %s) opens nothing" % [heading.rule, heading.name, heading.status])
			elif heading.action.press == Model.Press.BANDS \
					and (_facts().get(V.ITEMS, []) as Array).size() != heading.action.bands.size():
				wrong.append("rule %d counts %d, lists %d" % [heading.rule, heading.action.bands.size(),
					(_facts().get(V.ITEMS, []) as Array).size()])
			h._hud._jobs.close()
		h._assert_hud("list walk, %s: the heading of each of %s opens what it counts (%s)" % [page, seen, wrong],
			wrong.is_empty() and seen.size() == 10 and seen.all(func(r: int) -> bool: return seen.count(r) == 1))


## The band's own page brought up, whatever page stood before.
func _shows_band(band: Dictionary) -> Callable:
	return func() -> void:
		h._hud.show_unit_selection(band)
		h._hud._bandpanel.render_band(band)


func _row(id: String) -> Model.Row:
	for item in _view()._model.items:
		if item is Model.Row and (item as Model.Row).id == id:
			return item
	return null


func _first_row() -> Model.Row:
	for item in _view()._model.items:
		if item is Model.Row:
			return item
	return null


func _press(row: Model.Row) -> void:
	_view().asked.emit(row.action)
	await h._settle()
	await h._settle()


## A question steps aside as by its `Not now`, a work screen closes, and what was pressed shows.
func _stage_makes_way(lone: Dictionary) -> void:
	await _open([lone], _shows_band(lone))
	var stage: StageController = h._hud.stage()
	var closed: Array[String] = []
	var question := Control.new()
	var work := Control.new()
	stage.ask(QUESTION_ID, question, "A question", func() -> void: question.visible = true,
		func() -> void: question.visible = false)
	stage.show_work(WORK_ID, work, "A screen", func() -> void: closed.append(WORK_ID))
	await h._settle()
	await _press(_first_row())
	h._assert_hud("list walk: a press clears the stage, the screen closed and the question left waiting (%s, %s)"
		% [stage.history_ids(), closed], stage.is_empty() and closed == [WORK_ID] and stage.is_waiting(QUESTION_ID)
		and h._hud._jobs.is_open() and _view()._open_id != "")
	stage.withdraw(QUESTION_ID)
	question.queue_free()
	work.queue_free()
	h._hud._jobs.close()


## Another subject closes the job; Esc lets a job off the list go with its hex, and one opened from a hex
## goes back to it.
func _subject_and_escape() -> void:
	var members: Array = []
	for index in MEMBERS:
		var member := _banded(FIRST_MEMBER + index)
		member["tribe_id"] = TRIBE_ID
		member["tribe_name"] = TRIBE_NAME
		members.append(member)
	var panel: BandPanelController = h._hud._bandpanel
	await _open(members, _shows_band(members[0]))
	h._hud.release_selection()
	await h._settle()
	await _press(_first_row())
	var opened: bool = h._hud._jobs.is_open()
	panel._on_breadcrumb_activated()
	await h._settle()
	h._assert_hud("list walk: going up to the tribe closes the job and its hex (%s)" % opened,
		opened and not h._hud.is_job_open() and not h._hud.is_land_panel_open())
	await _open(members, _shows_band(members[0]))
	await _press(_first_row())
	panel.cycle_band(1)
	await h._settle()
	h._assert_hud("list walk: the arrows close the job", not h._hud.is_job_open())
	await _open(members, _shows_band(members[0]))
	h._hud.release_selection()
	await h._settle()
	await _press(_first_row())
	opened = h._hud.is_job_open()
	h._hud.close_job()
	await h._settle()
	h._assert_hud("list walk: one Esc closes a job off the list and its hex",
		opened and not h._hud.is_job_open() and not h._hud.is_land_panel_open())
	h._hud.show_unit_selection(members[0])
	await h._settle()
	await h._settle()
	h._hud._jobs.open_places(int(members[0]["entity"]), Reads.KIND_FOOD)
	await h._settle()
	opened = h._hud.is_job_open()
	h._hud.close_job()
	await h._settle()
	h._assert_hud("list walk: Esc from a job opened from a hex goes back to the hex",
		opened and not h._hud.is_job_open() and h._hud.is_land_panel_open())


func _fed(entity: int, orders_extra: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var chief: Dictionary = _world._chief(_world._food_work("forage", CHIEF_HANDS,
		WorkListCh.BERRIES + Vector2i(1, 0), 6.0), HudOrdersVocab.KIND_FOOD)
	var places: Array = _world._places() + [chief]
	for place: Dictionary in places:
		place["bare_staffed"] = place.get("workers", 0)
	var orders: Array = _world._orders()
	(orders[0] as Dictionary).merge(orders_extra, true)
	var base := {"leader_kind": 1, "leader_name": "Ansa", "band_orders": orders, "labor_assignments": places}
	base.merge(extra, true)
	return _world._band("Rushford", entity, base)


## One figure for one thing: turns of food rounded down, hands as the places have them, a fall said once.
func _figures() -> void:
	# The order's own crew is one more than the places hold.
	var band := _fed(LONE, {"hold_heads": CHIEF_HANDS + 1, "draw": FALL_DRAW, "take": FALL_TAKE, "sustainable": 9.9,
		"on_hand": 37.2}, {"turns_of_food": PART_TURNS})
	var calm := _ruled(Trouble.Rule.CALM, LONE)
	calm["turns_of_food"] = PART_TURNS
	await _open([calm], _shows_band(calm))
	var stats := BandGroupsModel.stats(calm)
	var heading: Model.Heading = _view()._model.heading
	var words := [heading.left_big, String(stats["food"]["words"]), DetailFormat.food_turns_text(PART_TURNS)]
	h._assert_hud("list walk: every surface says %s of food (%s)" % [PART_TURNS_WORDS, words],
		words.all(func(said: String) -> bool: return said == PART_TURNS_WORDS))
	await _open([band], _shows_band(band))
	var row := _row("order:" + HudOrdersVocab.KIND_FOOD)
	await _press(row)
	var gathered: Dictionary = h._hud._jobs._gathered
	var hands := [int(row.figure), h._hud._jobs.hands_on(LONE, HudOrdersVocab.KIND_FOOD), JobKind.hands(gathered)]
	# The food row is the leader's; your own food work keeps its rows, and the job counts both.
	var own := 0
	for item in _view()._model.items:
		if item is Model.Row and Reads.FOOD_KINDS.has((item as Model.Row).id):
			own += int((item as Model.Row).figure)
	h._assert_hud("list walk: the job and the bands' list count the rows' hands, yours %d included (%s)"
		% [own, hands], own > 0 and hands[1] == hands[2] and hands[0] + own == hands[1])
	var said: Array = JobKind.sentences(gathered).map(func(line: Dictionary) -> String: return String(line["text"]))
	var section: Array = JobKind._sections(gathered)
	var all := " | ".join(said)
	var eats := section.filter(func(part: Dictionary) -> bool:
		return part.get(J.KIND, "") == J.S_EATS or str(part).contains("more eaten"))
	h._assert_hud("list walk: a falling store is one sentence whose sums agree (%s)" % all,
		said.filter(func(line: String) -> bool: return line.contains("falls")).size() == 1
		and FALL_SUMS.all(func(sum: String) -> bool: return all.contains(sum))
		and not all.contains("more eaten") and eats.is_empty())
	var fodder := gathered.duplicate(true)
	fodder["facts"]["kind"] = HudOrdersVocab.KIND_FODDER
	fodder["facts"]["order"] = fodder["facts"]["order"].merged({"kind": HudOrdersVocab.KIND_FODDER}, true)
	fodder["facts"]["pens"] = [HerdFx.herd_fixture()]
	var eaters := JobKind._sections(fodder).filter(
		func(part: Dictionary) -> bool: return part.get(J.KIND, "") == J.S_EATS)
	h._assert_hud("list walk: a falling store still lists who eats it where there is more than the figure",
		eaters.size() == 1 and (eaters[0]["pens"] as Array).size() == 1)
	h._assert_hud("list walk: the store's other figure is named for what it is (%s)" % JobKind.has_words(
		gathered["facts"]), JobKind.has_words(gathered["facts"]).ends_with("of eating"))
	h._hud._jobs.close()


func _texts(node: Node, out: Array) -> Array:
	for child in node.get_children():
		if child is Button and (child as Control).is_visible_in_tree():
			out.append(child)
		_texts(child, out)
	return out


## Places keep their whole names in the big view; one band's list says its count once.
func _names_and_counts() -> void:
	var band := _fed(LONE, {})
	var far: Dictionary = _world._chief(_world._hunt("deer", 3, 1.0), HudOrdersVocab.KIND_FOOD)
	(band["labor_assignments"] as Array).append(far)
	var herds: Array = h._hud._band_labor.world_herds().duplicate(true)
	for herd: Dictionary in herds:
		if String(herd.get("id", "")) == "deer":
			herd["species"] = LONG_NAME
			herd["label"] = LONG_NAME
	h._hud._band_labor.set_world_herds(herds)
	await _open([band], _shows_band(band))
	await _press(_row("order:" + HudOrdersVocab.KIND_FOOD))
	h._hud._jobs.open_big(J.S_PLACES)
	await h._settle()
	await h._settle()
	var names: Array = _texts(h._hud._jobs.view, []).filter(
		func(button: Button) -> bool: return button.text == LONG_NAME)
	var cut := names.filter(func(button: Button) -> bool:
		return button.size.x < button.get_theme_font("font").get_string_size(button.text,
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, button.get_theme_font_size("font_size")).x)
	h._assert_hud("list walk: the big view's places keep their names whole (%d named, %d cut)"
		% [names.size(), cut.size()], not names.is_empty() and cut.is_empty())
	await h._save("list_walk_big_places")
	h._hud._jobs.close()
	band["city_id"] = CITY_ID
	band["city_name"] = CITY_NAME
	await _open([band], func() -> void: h._hud._bandpanel.render_city(CITY_ID))
	await _press(_row("order:" + HudOrdersVocab.KIND_FOOD))
	var quiet := str(_facts().get("quiet", ""))
	h._assert_hud("list walk: one band's list says its count once (%s)" % quiet,
		h._hud._jobs.is_open() and not quiet.contains("hands"))
	h._hud._jobs.close()


func _item(id: String, section: int) -> Model.Row:
	var row := Model.Row.new()
	row.id = id
	row.name = id
	row.section = section
	row.action = Model.Action.new()
	return row


## A row pressed does not move off the page it is looked at on, nor out of its section.
func _row_stays() -> void:
	var view := WorkListView.new()
	h.add_child(view)
	var model := Model.new()
	model.heading = Model.Heading.new()
	for index in 12:
		model.items.append(_item("row%d" % index, Model.Section.WORK))
	view.show_model(model, PAGED_ROOM)
	var on_first: String = model.items[1].id
	view.set_open(on_first)
	var next := Model.new()
	next.heading = model.heading
	for index in 8:
		next.items.append(_item("new%d" % index, Model.Section.WORK))
	next.items.append_array(model.items)
	view.show_model(next, PAGED_ROOM)
	h._assert_hud("list walk: the pressed row is still on the page shown (page %d of %d)"
		% [view.page() + 1, view.page_count()], view.page_count() > 1 and view._is_on(on_first, view.page()))
	var opening := Model.Opening.new()
	var before: Array[Model.Item] = [_item("order:stone", Model.Section.ORDERS), _item("hunts", Model.Section.WORK)]
	opening.arrange(before)
	var after: Array[Model.Item] = [_item("order:stone", Model.Section.WORK), _item("hunts", Model.Section.WORK)]
	var held := opening.arrange(after)
	h._assert_hud("list walk: an order taken back keeps its row's place",
		held[1].id == "order:stone" and held[1].section == Model.Section.ORDERS)
	view.queue_free()
