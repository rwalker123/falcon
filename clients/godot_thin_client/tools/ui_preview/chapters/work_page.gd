extends RefCounted

## THE WORK PAGE IN THE LIVE HUD: every press the old Work tab had, reached in its new place, with the same
## command line. The rows open their panels; the panels open their places; the band's own big view takes
## every hand off.
##
## One chapter of the `ui_preview` state walk. It mounts its own panel and takes it down again.

## The checkpoints this chapter owes the walk, as a floor.
const EXPECTED_CHECKPOINTS := 53

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const WorkListCh := preload("res://tools/ui_preview/chapters/work_list.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const J := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const P := preload("res://src/scripts/ui/hud/hud_places_vocab.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const HUNT_ID := "deer"
const PEN_ID := "pen"
const STARVING := 0.3
const FOREIGN_BAND := 900
const FOREIGN_ENTITY := 777
const FOREIGN_NAME := "Netherford"
const FOREIGN_AT := Vector2i(70, 5)
const BUILD_WORK := 120.0
const UPKEEP_WORK := 0.5
const LENT := 2
const RACK_BRANCH := "camp_stores"
const CITY_ID := 7
const CITY_NAME := "Marsh"

var h
var _panel: BandCityPanel
var _world
var _lines: Array[String] = []
var _focused: Array[Vector2i] = []
var _land
## Whether a hex the HUD asks for is shown, as `Main` would pick it; and what stands on it.
var _shows_focus := false
var _hex_roads: Array = []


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
	_listen()
	_world = WorkListCh.new()
	_world.h = h
	_world._labor = h._hud._band_labor
	_world._workings = WorkListCh.WorkingsCh.new()
	_world._fill_world()
	await _unled_band()
	await _led_band()
	await _outside_callers()
	await _about_view()
	_land = LandReadouts.new()
	_land.h = h
	h._hud.update_route_rungs(_land._route_rung_catalog())
	_shows_focus = true
	await _page_name()
	await _offer_stop_and_blocked()
	await _offer_press()
	await _named_place()
	await _lent_hands()
	await _out_there()
	await _foreign_builder()
	await _road_item()
	await _needs_you()
	await _needs_you_herd()
	await _band_item()
	_shows_focus = false
	_unlisten()
	h._hud._jobs.close()
	h._hud.set_band_city_panel(null)
	_panel.queue_free()
	await h._settle()


func _listen() -> void:
	h._hud.upkeep_mode_requested.connect(_on_upkeep)
	h._hud.cancel_order_requested.connect(_on_cancel)
	h._hud.assign_labor_requested.connect(_on_assign)
	h._hud.alert_focus_requested.connect(_on_focus)
	h._hud.unqueue_requested.connect(_on_unqueue)


func _unlisten() -> void:
	h._hud.upkeep_mode_requested.disconnect(_on_upkeep)
	h._hud.cancel_order_requested.disconnect(_on_cancel)
	h._hud.assign_labor_requested.disconnect(_on_assign)
	h._hud.alert_focus_requested.disconnect(_on_focus)
	h._hud.unqueue_requested.disconnect(_on_unqueue)


func _on_upkeep(payload: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_upkeep_mode(payload).get("line", "")))


func _on_cancel(band: Dictionary, scope: String) -> void:
	_lines.append(String(MAIN_SCRIPT.format_cancel_order(band, scope).get("line", "")))


func _on_assign(payload: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_assign_labor(payload).get("line", "")))


func _on_focus(x: int, y: int) -> void:
	_focused.append(Vector2i(x, y))
	if not _shows_focus:
		return
	for road: Dictionary in _hex_roads:
		if int(road["tile_x"]) == x and int(road["tile_y"]) == y:
			var tile: Dictionary = _land._road_tile_fixture(road)
			tile["x"] = x
			tile["y"] = y
			h._show_tile(tile)
			return
	var ground: Dictionary = _land._river_tile_fixture(_land.RIVER_MASK_NONE)
	ground["x"] = x
	ground["y"] = y
	var patch: Dictionary = h._hud._band_labor.forage_patch_lookup().get(Vector2i(x, y), {})
	for key: String in patch:
		if key != "x" and key != "y":
			ground["patch_" + key] = patch[key]
	h._show_tile(ground)


func _on_unqueue(payload: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_unqueue(payload).get("line", "")))


func _push(band: Dictionary) -> void:
	h._hud._jobs.close()
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	_panel.set_active_tab(BandCityPanel.ZONE_WORK)
	await h._settle()
	await h._settle()


func _rows() -> Array:
	return h._hud._worklist.view._model.items.filter(
		func(item) -> bool: return item is Model.Row)


func _row(press: int) -> Model.Row:
	for row: Model.Row in _rows():
		if row.action != null and row.action.press == press:
			return row
	return null


func _press_row(row: Model.Row) -> void:
	h._hud._worklist.view.asked.emit(row.action)
	await h._settle()
	await h._settle()


func _facts() -> Dictionary:
	return h._hud._landpanel.facts()


func _job(action: Dictionary) -> void:
	h._hud._jobs.on_action(action)
	await h._settle()
	await h._settle()


func _sent() -> String:
	return " | ".join(PackedStringArray(_lines))


## A band nobody leads: a kind opens its places, a place opens its own job, the roads take their share rule.
func _unled_band() -> void:
	# A second patch gathered, so one kind has more than one place.
	var worked: Array = _world._places()
	worked.append(_world._food_work("forage", 3, WorkListCh.BERRIES + Vector2i(0, 1), 1.0))
	await _push(_world._band("Saltmarch", 1, {"labor_assignments": worked}))
	var rows := _rows()
	h._assert_hud("work page: the list is drawn with its rows (%d)" % rows.size(), rows.size() > 3)
	await h._save("work_page_band")
	var places := _row(Model.Press.PLACES)
	h._assert_hud("work page: an unled band has a kind that opens its places", places != null)
	if places != null:
		await _press_row(places)
		var items: Array = _facts().get("items", [])
		h._assert_hud("work page: …the panel shows those places (%d)" % items.size(),
			h._hud._jobs.is_open() and not items.is_empty())
		await h._save("work_page_places")
		h._assert_hud("work page: …each place has its name on one line and where it is on the next (%s)"
				% [items.map(func(item: Dictionary) -> String: return "%s / %s" % [item["name"], item.get("where", "")])],
			items.all(func(item: Dictionary) -> bool: return String(item.get("where", "")) != "" \
				and not String(item["name"]).contains(String(item.get("where", "")))))
		var said: Array = _facts().get("quiet", [])
		h._assert_hud("work page: …its quiet words read as one comma list (%s)" % [_words_drawn(h._hud)],
			said.size() < 2 or _words_drawn(h._hud).any(func(words: String) -> bool:
				return words == String(said[0]["text"]) + ","))
		if not items.is_empty():
			await _job(J_action(J.OP_BIG))
			h._assert_hud("work page: the places have a big view", h._hud._jobs.is_big_open())
			await h._save("work_page_places_big")
			var head := _label_saying(h._hud, P.HEAD_LEFT_STANDING)
			h._assert_hud("work page: the big view's `left standing` has room for its words",
				head != null and head.size.x >= head.get_theme_font("font").get_string_size(head.text,
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, head.get_theme_font_size("font_size")).x)
			var before := _panel.work_sort_pref()
			await _job(J_action(P.OP_SORT))
			h._assert_hud("work page: the big view's sort press turns the order (%s to %s)"
					% [before, _panel.work_sort_pref()], _panel.work_sort_pref() != before)
			await _job(J_action(J.OP_CLOSE_BIG))
			items = _facts().get("items", [])
			# The old row's own path: the map is asked for the place's hex, where its job opens.
			var first: Dictionary = (items[0] as Dictionary)["action"]
			_focused = []
			await _job(first)
			h._assert_hud("work page: a place pressed asks the map for its hex, as its old row did (%s)" % [_focused],
				_focused.size() == 1 and _focused[0] != Vector2i(-1, -1))
			await h._save("work_page_place_job")
	await _push(_world._band("Rushford", 2, {"band_id": BandFx.FIXTURE_BAND_ID_OFFSET + WorkListCh.ROAD_KEEPER,
		"roadwork_demand": 4.0, "roadwork_supplied": 2.0, "roadwork_shortfall": 2.0}))
	var roads := _row(Model.Press.ROADS)
	h._assert_hud("work page: the roads have their row", roads != null)
	if roads != null:
		await _press_row(roads)
		await h._save("work_page_roads")
		var share := _verb(P.OP_SHARE)
		h._assert_hud("work page: the roads panel says how hands are shared", not share.is_empty())
		_lines = []
		if not share.is_empty():
			await _job(share)
		h._assert_hud("work page: …and its press sends the rule (%s)" % _sent(),
			_sent().begins_with("upkeep_mode 0 "))
	var offer := _row(Model.Press.BUILD_OFFER)
	h._assert_hud("work page: a building not yet raised is offered", offer != null)
	if offer != null:
		await _press_row(offer)
		await h._save("work_page_offer")
		var build := _verb(P.OP_BUILD_IMPROVEMENT)
		_lines = []
		if not build.is_empty():
			await _job(build)
		h._assert_hud("work page: …and Build sends the band's own assignment (%s)" % _sent(),
			_sent().begins_with("assign_labor 0 "))


## A led band: an order's row opens the order's job.
func _led_band() -> void:
	await _push(_world._leader_band())
	var order := _row(Model.Press.ORDER)
	h._assert_hud("work page: a led band has its orders as rows", order != null)
	if order != null:
		await _press_row(order)
		h._assert_hud("work page: …and a press opens that order's job (%s)" % h._hud._jobs._subject,
			h._hud._jobs._subject.begins_with("kind:"))
		await h._save("work_page_order")


## A vitals card's two links open the food's panel and the building on offer.
func _outside_callers() -> void:
	var band: Dictionary = _world._band("Saltmarch", 1)
	await _push(band)
	h._hud._jobs.close()
	h._hud._bandpanel.handle_issue_action(HudVitalsVocab.ACTION_WORK_TAB, int(band["entity"]))
	await h._settle()
	await h._settle()
	h._assert_hud("work page: a food link opens where the food comes from (%s)" % h._hud._jobs._subject,
		h._hud._jobs._subject.begins_with(P.SUBJECT) or h._hud._jobs._subject.begins_with("kind:"))
	h._hud._jobs.close()
	h._hud._bandpanel.handle_issue_action(HudVitalsVocab.ACTION_WORK_TAB_GROUNDWORK, int(band["entity"]))
	await h._settle()
	await h._settle()
	h._assert_hud("work page: a building link opens the building on offer (%s)" % h._hud._jobs._subject,
		h._hud._jobs._subject.begins_with(P.SUBJECT))


## The band's own big view ends in why the work yields less, and `Unassign all`, which asks first.
func _about_view() -> void:
	var band: Dictionary = _world._band("Saltmarch", 1, {"output_multiplier": 0.5})
	await _push(band)
	h._hud._jobs.open_about()
	await h._settle()
	await h._settle()
	var foot: Array = []
	for section: Dictionary in h._hud._jobs._model.get("sections", []):
		if String(section.get(J.ID, "")) == P.SECTION_FOOT:
			foot = section["lines"]
	var causes: Array = []
	for section: Dictionary in h._hud._jobs._model.get("sections", []):
		if String(section.get(J.ID, "")) == J.ABOUT_COLUMN_ID % "morale":
			causes = section["lines"]
	h._assert_hud("work page: the band's big view says what moves morale (%s), and nothing in red beneath" % [causes],
		foot.size() == 1 and not causes.is_empty()
			and causes.all(func(line: String) -> bool: return line.begins_with(P.SIGN_UP) or line.begins_with(P.SIGN_DOWN)))
	await h._save("work_page_about")
	if foot.is_empty():
		return
	_lines = []
	await _job((foot[foot.size() - 1]["link"] as Dictionary)["action"])
	var asked: Array = []
	for node: Node in h._hud.find_children("*", "ConfirmationDialog", true, false):
		asked.append(node)
	h._assert_hud("work page: Unassign all asks first", asked.size() == 1 and _lines.is_empty())
	if asked.size() == 1:
		(asked[0] as ConfirmationDialog).confirmed.emit()
		await h._settle()
	h._assert_hud("work page: …and yes takes every hand off (%s)" % _sent(), _sent() == "cancel_order 0 %d work"
		% int(band.get("band_id", -1)))


## The page name's hover says how many places, or how many want attention.
func _page_name() -> void:
	await _push(_world._band("Saltmarch", 1))
	var words := String((_panel._tab_badges.get(BandCityPanel.ZONE_WORK, {}) as Dictionary).get("words", ""))
	var name := _panel._names.find_child("Tab_%s" % BandCityPanel.ZONE_WORK, true, false) as Control
	h._assert_hud("work page: the Work name's hover counts the places (`%s` / `%s`)"
			% [words, "" if name == null else name.tooltip_text],
		words.contains("place") and name != null and name.tooltip_text.contains(words))


## A band improvement being built and out of wood: the price, what it waits for, and `Stop`.
func _offer_stop_and_blocked() -> void:
	var save := {"rung": WorkListCh.RACK_RUNG, "lesson_known": true, "tile_kept": false, "declared": true,
		"material_id": "wood", "material_needed": 8.0, "material_on_hand": 0.0,
		"build_work": BUILD_WORK, "upkeep_work": UPKEEP_WORK}
	var band: Dictionary = _world._band("Saltmarch", 1, {"storage_saves": [save],
		"band_improvements": [{"branch": RACK_BRANCH, "build_fraction": 0.4, "builders_staffed": 2,
			"build_blocked_reason": "materials"}]})
	await _push(band)
	var rack: Model.Row = null
	for row: Model.Row in _rows():
		if row.action != null and row.action.kind_id.begins_with("building:" + RACK_BRANCH):
			rack = row
	h._assert_hud("work page: a rack being built has its row", rack != null)
	if rack == null:
		return
	await _press_row(rack)
	var said: Array = (_facts().get("quiet", []) as Array).map(func(q: Dictionary) -> String: return String(q["text"]))
	h._assert_hud("work page: its panel says what it costs to raise and keep (%s)" % [said],
		", ".join(PackedStringArray(said)).contains(P.PRICE_BUILD_THEN % ["120", "0.5"]))
	h._assert_hud("work page: …and the material it waits on (%s)" % [said],
		", ".join(PackedStringArray(said)).contains(HudStorageVocab.materials_line(save)))
	await h._save("work_page_offer_blocked")
	var words: Array = (_facts().get("verbs", []) as Array).map(
		func(verb: Dictionary) -> String: return String(verb["word"]))
	h._assert_hud("work page: …it takes the order back in the Build panel's own words (%s)" % [words],
		words == [J.STOP_BUILDING])
	_lines = []
	var stop := _verb(P.OP_STOP_IMPROVEMENT)
	if not stop.is_empty():
		await _job(stop)
	h._assert_hud("work page: …and `Stop` unqueues the branch (%s)" % _sent(),
		_sent() == "unqueue 0 %d branch=%s" % [int(band["band_id"]), RACK_BRANCH])


## A rack offered is ordered by the Build panel's press: its word, filled, not a link.
func _offer_press() -> void:
	var save := {"rung": WorkListCh.RACK_RUNG, "lesson_known": true, "tile_kept": false, "declared": false,
		"build_work": BUILD_WORK, "upkeep_work": UPKEEP_WORK}
	await _push(_world._band("Saltmarch", 1, {"storage_saves": [save], "band_improvements": []}))
	var rack: Model.Row = null
	for row: Model.Row in _rows():
		if row.action != null and row.action.press == Model.Press.BUILD_OFFER:
			rack = row
	await _press_row(rack)
	var go := h._hud.find_child("Go", true, false) as Button
	h._assert_hud("work page: a rack's offer is the filled `%s` press (%s)" % [J.BUILD,
			go.text if go != null else "none"], go != null and go.is_visible_in_tree() and go.text == J.BUILD
		and not go is LookStyle.LookLink)
	await h._save("work_page_offer")


## A caller from outside naming one place opens that place's job.
func _named_place() -> void:
	var band: Dictionary = _world._band("Saltmarch", 1)
	await _push(band)
	h._hud._jobs.close()
	h._hud._bandpanel.show_work_tab(int(band["entity"]),
		"%shunt:%s" % [BandPanelController.WANT_PLACE, HUNT_ID])
	await h._settle()
	await h._settle()
	h._assert_hud("work page: a caller naming one place opens its job (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key().begins_with("herd:%s" % HUNT_ID))


## A far row's job says who is out, who is walking home and what arrives, as its old row did.
func _out_there() -> void:
	var row: Dictionary = _world._food_work("forage", 8, WorkListCh.BERRIES, 5.4, {
		SourceForecast.ASSIGNMENT_PARTY_WORKERS_KEY: 8, SourceForecast.ASSIGNMENT_PARTY_X_KEY: WorkListCh.BERRIES.x,
		SourceForecast.ASSIGNMENT_PARTY_Y_KEY: WorkListCh.BERRIES.y, SourceForecast.ASSIGNMENT_WALK_TILES_KEY: 2,
		SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY: 3.0, HudWorkVocab.HOMEWARD_WORKERS_KEY: 3,
		HudWorkVocab.HOMEWARD_ALL_HOME_IN_KEY: 2, HudWorkVocab.REJOINING_WORKERS_KEY: 2,
		HudWorkVocab.REJOINING_ALL_HOME_IN_KEY: 3})
	await _open_berries(_world._band("Saltmarch", 1, {"labor_assignments": [row]}))
	var said: Array = (h._hud._jobs.model().get("quiet", []) as Array).map(
		func(q: Dictionary) -> String: return String(q["text"]))
	var party := HudWorkVocab.party_block_lines(SourceForecast.party_readout(row), "hands",
		HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_PATCH)
	h._assert_hud("work page: a far place's job says its party (%s)" % [said],
		not party.is_empty() and said.has(party[0]))
	h._assert_hud("work page: …who walks home and who walks back (%s)" % [said],
		said.has(HudWorkVocab.row_homeward_line(row)) and said.has(HudWorkVocab.row_rejoining_line(row)))
	h._assert_hud("work page: …and what arrives (%s)" % [said],
		said.has(HudWorkVocab.WORK_ROW_PARTY_RATE_HOME_FORMAT % [SourceForecast.format_signed(3.0), "food"]))
	await h._save("work_page_out_there")


func _open_berries(band: Dictionary) -> void:
	await _push(band)
	h._hud._jobs.close()
	h._hud._bandpanel.show_work_tab(int(band["entity"]),
		"%sforage:%d,%d" % [BandPanelController.WANT_PLACE, WorkListCh.BERRIES.x, WorkListCh.BERRIES.y])
	await h._settle()
	await h._settle()


## Hands a place has lent to a hunt are said in its job.
func _lent_hands() -> void:
	await _open_berries(_world._band("Saltmarch", 1, {"labor_assignments": [
		_world._food_work("forage", 12, WorkListCh.BERRIES, 5.4, {"lent_to_hunt": LENT, "for_tribe": true})]}))
	var said: Array = (h._hud._jobs.model().get("quiet", []) as Array).map(
		func(q: Dictionary) -> String: return String(q["text"]))
	h._assert_hud("work page: a place job says the hands out hunting (%s)" % [said], said.has(J.LENT % LENT))
	h._assert_hud("work page: …and that the tribe levied them (%s)" % [said],
		said.has(HudTribeVocab.FOR_TRIBE_MARK))


## Another people's band building on our ground is a link to it: the map is asked for where it stands.
func _foreign_builder() -> void:
	var patches: Array = h._hud._band_labor.forage_patch_lookup().values().duplicate(true)
	var mine: Array = patches.duplicate(true)
	for patch: Dictionary in mine:
		if int(patch["x"]) == WorkListCh.BERRIES.x and int(patch["y"]) == WorkListCh.BERRIES.y:
			patch.merge({"has_owner": true, "owner": 1, "builder_band": FOREIGN_BAND,
				"is_cultivated": false, "cultivation_progress": 0.2}, true)
			patch.erase("rung_quotes")
			RungFx.stamp_patch(patch)
	h._hud._band_labor.set_forage_patches(mine)
	var band: Dictionary = _world._band("Saltmarch", 1)
	await _push(band)
	h._hud._band_labor.set_foreign_bands([{"band_id": FOREIGN_BAND, "entity": FOREIGN_ENTITY, "name": FOREIGN_NAME,
		"faction": 1, "current_x": FOREIGN_AT.x, "current_y": FOREIGN_AT.y, "size": 22}])
	h._hud._jobs.close()
	h._hud._bandpanel.show_work_tab(int(band["entity"]),
		"%sforage:%d,%d" % [BandPanelController.WANT_PLACE, WorkListCh.BERRIES.x, WorkListCh.BERRIES.y])
	await h._settle()
	await h._settle()
	var link := _link_saying(h._hud._jobs.model(), FOREIGN_NAME)
	h._assert_hud("work page: another band's building is said with a link to it", not link.is_empty())
	if not link.is_empty():
		_focused = []
		await _job(link["action"])
		h._assert_hud("work page: …and the link asks the map for where that band is (%s)" % [_focused],
			_focused.has(FOREIGN_AT))
	h._hud._band_labor.set_foreign_bands([])
	h._hud._band_labor.set_forage_patches(patches)


func _link_saying(value: Variant, word: String) -> Dictionary:
	if value is Dictionary:
		if String(value.get("word", "")) == word and value.has("action"):
			return value
		value = (value as Dictionary).values()
	if value is Array:
		for entry: Variant in value:
			var found := _link_saying(entry, word)
			if not found.is_empty():
				return found
	return {}


## A road in the roads panel opens that road's own job.
func _road_item() -> void:
	await _push(_world._band("Rushford", 2, {"band_id": BandFx.FIXTURE_BAND_ID_OFFSET + WorkListCh.ROAD_KEEPER,
		"roadwork_demand": 4.0, "roadwork_supplied": 2.0, "roadwork_shortfall": 2.0}))
	_hex_roads = h._hud._band_labor.roads()
	var roads := _row(Model.Press.ROADS)
	if roads == null:
		h._assert_hud("work page: the roads have their row", false)
		return
	await _press_row(roads)
	var items: Array = _facts().get("items", [])
	h._assert_hud("work page: the roads panel lists the roads (%d)" % items.size(), not items.is_empty())
	if items.is_empty():
		return
	var action: Dictionary = items[0]["action"]
	await _job(action)
	h._assert_hud("work page: …and a road pressed opens its job (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key().begins_with("road:%d,%d" % [int(action["x"]), int(action["y"])]))
	_hex_roads = []


## A `Needs you` row on the faction page opens that band at the place it names.
func _needs_you() -> void:
	var patches: Array = h._hud._band_labor.forage_patch_lookup().values().duplicate(true)
	var slipping: Array = patches.duplicate(true)
	for patch: Dictionary in slipping:
		if int(patch["x"]) == WorkListCh.FARM.x and int(patch["y"]) == WorkListCh.FARM.y:
			patch.merge({"has_owner": true, "owner": HudConst.PLAYER_FACTION_ID,
				SourceForecast.FORECAST_UPKEEP_CREW_KEY: 1, SourceForecast.FORECAST_UPKEEP_NEGLECTED_KEY: true}, true)
	h._hud._band_labor.set_forage_patches(slipping)
	var band: Dictionary = _world._band("Saltmarch", 1)
	await _push(band)
	h._hud._jobs.close()
	var pressed: bool = await _press_need("Saltmarch")
	h._assert_hud("work page: a `Needs you` press opens the band at the place it names (%s)"
			% h._hud._jobs.subject_key(),
		pressed and h._hud._jobs.subject_key().begins_with("patch:%d,%d" % [WorkListCh.FARM.x, WorkListCh.FARM.y])
			and int(h._hud._band_labor.panel_band().get("entity", -1)) == int(band["entity"]))
	h._hud._band_labor.set_forage_patches(patches)


## …and one that names a herd opens that herd's job.
func _needs_you_herd() -> void:
	var herds: Array = h._hud._band_labor.world_herds().duplicate(true)
	var failing: Array = herds.duplicate(true)
	for herd: Dictionary in failing:
		if String(herd["id"]) == PEN_ID:
			herd["pen_fed_fraction"] = STARVING
	h._hud._band_labor.set_world_herds(failing)
	var band: Dictionary = _world._band("Saltmarch", 1)
	await _push(band)
	h._hud._jobs.close()
	await _press_need("Saltmarch")
	h._assert_hud("work page: a `Needs you` row about a herd opens that herd (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key().begins_with("herd:%s" % PEN_ID))
	h._hud._band_labor.set_world_herds(herds)


## Press the first `Needs you` row of the faction page that names `band_name`.
func _press_need(band_name: String) -> bool:
	h._hud._bandpanel.render_faction()
	_panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()
	var pressed := false
	for node: Node in _panel.find_children("*", "Control", true, false):
		if pressed or not node.has_meta(HudFactionWorkVocab.NEEDS_ROW_META) \
				or not (node as Control).tooltip_text.contains(band_name):
			continue
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		(node as Control).gui_input.emit(click)
		pressed = true
	await h._settle()
	await h._settle()
	return pressed


## On a city's page a kind opens its wards, and a ward goes to that ward at that kind.
func _band_item() -> void:
	var wards: Array = _world._wards()
	for ward: Dictionary in wards:
		ward["city_id"] = CITY_ID
		ward["city_name"] = CITY_NAME
	h._hud._jobs.close()
	h._hud.update_band_alerts(wards)
	h._hud._bandpanel.render_city(CITY_ID)
	_panel.set_active_tab(BandCityPanel.ZONE_WORK)
	await h._settle()
	await h._settle()
	var row: Model.Row = null
	for candidate: Model.Row in _rows():
		if row == null and candidate.action != null and candidate.action.press == Model.Press.BANDS \
				and candidate.action.kind_id != "":
			row = candidate
	h._assert_hud("work page: a city's row of a kind opens its wards", row != null)
	if row == null:
		return
	await _press_row(row)
	var items: Array = _facts().get("items", [])
	h._assert_hud("work page: …the panel lists them (%d)" % items.size(), not items.is_empty())
	if items.is_empty():
		return
	var action: Dictionary = items[0]["action"]
	await _job(action)
	h._assert_hud("work page: …and one pressed goes to that ward (%s)" % h._hud._jobs.subject_key(),
		int(h._hud._band_labor.panel_band().get("entity", -1)) == int(action["entity"])
			and h._hud._jobs.is_open())


## A verb of the panel pressed by its op, `{}` where the panel has none.
func _verb(op: String) -> Dictionary:
	for verb: Dictionary in _facts().get("verbs", []):
		var action: Dictionary = verb.get("action", {})
		if String(action.get(J.OP, "")) == op:
			return action
	return {}


func J_action(op: String) -> Dictionary:
	return JobModel.action(op)


func _label_saying(node: Node, text: String) -> Label:
	for child in node.get_children():
		if child is Label and (child as Label).text == text and (child as Label).is_visible_in_tree():
			return child
		var found := _label_saying(child, text)
		if found != null:
			return found
	return null


## The words on every button in sight.
func _words_drawn(node: Node, out: Array = []) -> Array:
	for child in node.get_children():
		if child is Button and (child as Button).is_visible_in_tree() and (child as Button).text != "":
			out.append((child as Button).text)
		_words_drawn(child, out)
	return out
