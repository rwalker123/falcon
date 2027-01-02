extends RefCounted

## **WHAT A ROW OR HEADING COUNTS IS EXACTLY WHAT ITS PRESS LISTS**, on a band's, a tribe's, a city's and
## the faction's page alike. Every heading and row of a big fixture is pressed: its panel opens, lists
## something, lists as many as were counted, and no row stays lit where nothing opened. Then the list is
## given three window sizes and nothing of it may stand past its edges.
##
## One chapter of the `ui_preview` state walk. It mounts its own panel and takes it down again.

## The checkpoints this chapter owes the walk, as a floor.
const EXPECTED_CHECKPOINTS := 17

const WorkListCh := preload("res://tools/ui_preview/chapters/work_list.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const V := preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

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
	await _open([lone], func() -> void: h._hud.show_unit_selection(lone))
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
	for press: Array in presses:
		h._hud._jobs.close()
		await h._settle()
		_view().asked.emit(press[1])
		await h._settle()
		await h._settle()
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
