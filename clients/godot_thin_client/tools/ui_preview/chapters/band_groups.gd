extends RefCounted

## **OUR OWN BAND'S PANEL**: a person for each kind of work with its count and one word, food and morale at
## the right end, the light and the pin a group sends the map, and the job panel it opens.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 23

const OWN_BAND := 7001
const HEX := Vector2i(66, 10)
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const LONG_NAME := "Rushford-over-the-Water!"
const PIXEL := 1.0

var h
var _looked: Array[String] = []
var _pinned: Array[String] = []


func run(harness) -> void:
	h = harness
	# The list stands, as it does in play: it takes its width out of the room the bottom panel has.
	var list: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(list)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(list)
	list.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud._jobs.close()
	var view: LandPanel = h._hud._landpanel.view
	var on_looked := func(id: String) -> void: _looked.append(id)
	var on_pinned := func(id: String) -> void: _pinned.append(id)
	view.work_kind_looked.connect(on_looked)
	view.work_kind_pinned.connect(on_pinned)
	await _states()
	await _presses()
	await _frames()
	view.work_kind_looked.disconnect(on_looked)
	view.work_kind_pinned.disconnect(on_pinned)
	h._hud._jobs.close()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
	h._hud.set_band_city_panel(null)
	list.queue_free()
	await h.get_tree().process_frame


func _band() -> Dictionary:
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["name"] = LONG_NAME
	band["entity"] = OWN_BAND
	band["faction"] = 0
	band["current_x"] = HEX.x
	band["current_y"] = HEX.y
	band["pos"] = [HEX.x, HEX.y]
	band["turns_of_food"] = 46.0
	band["morale"] = 0.96
	band["morale_delta"] = 0.02
	return band


func _kind(id: String, label: String, hands: int, wanted: int, jobs: Array = []) -> Dictionary:
	var kind := {WorkOverlayModel.KIND_ID: id, WorkOverlayModel.KIND_LABEL: label,
		WorkOverlayModel.KIND_HANDS: hands, WorkOverlayModel.KIND_WANTED: wanted,
		WorkOverlayModel.KIND_HAS_WANTED: id != "idle", WorkOverlayModel.KIND_TOOLTIP: "%s, its income" % label}
	if not jobs.is_empty():
		kind[WorkOverlayModel.KIND_JOBS] = jobs
	return kind


func _eight() -> Array:
	return [_kind("food", "Food", 42, 42, ["forage"]), _kind("stone", "Stone", 5, 8), _kind("wood", "Wood", 7, 7),
		_kind("craft", "Craft", 3, 3), _kind("build", "Build", 1, 1), _kind("roads", "Roads", 1204, 1204),
		_kind("scout", "Scouting", 2, 2), _kind("idle", "Idle", 25, 25)]


func _show(kinds: Array, pinned: String = "", band: Dictionary = _band()) -> void:
	h._hud.release_selection()
	h._hud.update_band_alerts([band])
	var tile := BaseFx.food_tile_fixture()
	tile["x"] = HEX.x
	tile["y"] = HEX.y
	tile["units"] = [band]
	h._show_tile(tile)
	h._hud._selectioncard.choose_name("unit", OWN_BAND)
	h._hud._landpanel.view.set_work_groups({"band": OWN_BAND, "kinds": kinds, "pinned": pinned})
	await h._settle()
	await h._settle()


func _row() -> BandRow:
	return h._hud._landpanel.view.band_row()


func _ids(things: Array) -> Array:
	return things.map(func(thing: Control) -> String: return String(thing.item["id"]))


func _thing(id: String) -> Control:
	for thing in _row().group_buttons() + _row().stat_figures():
		if String(thing.item["id"]) == id:
			return thing
	return null


func _said(id: String) -> String:
	var thing: Variant = _thing(id)
	return "%s %s" % [thing.item["figure"], thing.item["side"]] if thing != null else ""


func _states() -> void:
	await _show([_kind("food", "Food", 42, 42, ["forage"])])
	h._assert_hud("one kind of work is one person, its count and one word (%s)" % _said("food"),
		_ids(_row().group_buttons()) == ["food"] and _said("food") == "42 gathering")
	h._assert_hud("food in turns and morale stand at the right end (%s / %s)" % [_said("food"), _said("morale")],
		_ids(_row().stat_figures()) == ["food", "morale"] and _row().stat_figures()[0].item["figure"] != ""
		and _said("morale") == "96% morale, rising")
	await h._save("band_groups_one")
	await _show(_eight())
	var every: Array = await _every_page()
	# The idle stand at the end of every page, so a narrow panel says them once a page.
	var paged := every.filter(func(id: String) -> bool: return id != "idle")
	h._assert_hud("the groups keep the model's order over their pages (%s)" % [every],
		paged == ["food", "stone", "wood", "craft", "build", "roads", "scout"] and every.back() == "idle")
	h._assert_hud("a kind short of hands says so in plain ink (%s)" % _said("stone"),
		_said("stone") == "5 stone" and not bool(_thing("stone").item.get("danger_figure", false)))
	await _turn_to("roads")
	h._assert_hud("four-digit counts are grouped (%s)" % _said("roads"), _said("roads") == "1,204 roads")
	var hungry := _band()
	hungry["turns_of_food"] = 0.5
	hungry["morale"] = 0.1
	await _show(_eight(), "", hungry)
	h._assert_hud("food and morale in danger are said in red (%s / %s)" % [_said("morale"),
			_row().stat_figures()[0].item["figure"]],
		bool(_row().stat_figures()[0].item["danger_figure"]) and bool(_thing("morale").item["danger_figure"]))
	var columns: Array = h._hud._landpanel.facts().get("columns", []).map(
		func(column: Dictionary) -> String: return String(column["id"]))
	h._assert_hud("People, Hands free and Output are the big view's (%s)" % [columns],
		columns.has("people") and columns.has("free") and columns.has("output"))
	h._hud._jobs.open_about("")
	await h._settle()
	var said := String(load("res://tools/ui_preview/readouts.gd").about_drawn(h)["text"]).to_lower()
	h._assert_hud("…and it writes them out",
		["people", "hands free", "output"].all(func(word: String) -> bool: return said.contains(word)))
	h._hud._jobs.close_big()
	await h._settle()


## The pager's own arrows: back to the first page, then forward over all of them.
func _every_page() -> Array:
	while await _turn(-1):
		pass
	var out: Array = _ids(_row().group_buttons())
	while await _turn(1):
		out.append_array(_ids(_row().group_buttons()))
	while await _turn(-1):
		pass
	return out


func _turn(direction: int) -> bool:
	var pager: Control = h._hud._landpanel.view._pager
	if pager == null or not pager.visible:
		return false
	var arrow := pager.get_child(0 if direction < 0 else 2) as Button
	if arrow.disabled:
		return false
	arrow.pressed.emit()
	await h._settle()
	return true


func _turn_to(id: String) -> void:
	while await _turn(-1):
		pass
	while _thing(id) == null and await _turn(1):
		pass


func _presses() -> void:
	await _show(_eight())
	await _turn_to("stone")
	_looked.clear()
	var stone := _thing("stone") as ThingsRow.Thing
	stone.grab_focus()
	await h._settle()
	h._assert_hud("focusing a group lights its places (%s)" % [_looked],
		not _looked.is_empty() and _looked.back() == "stone")
	var right := stone.find_valid_focus_neighbor(SIDE_RIGHT)
	h._assert_hud("right moves to the next group", right == _thing("wood"))
	stone.release_focus()
	await h._settle()
	h._assert_hud("…and leaving it lets the light go (%s)" % [_looked], _looked.back() == "")
	_pinned.clear()
	await _turn_to("idle")
	var idle := _thing("idle") as ThingsRow.Thing
	idle.grab_focus()
	await h._settle()
	await _enter()
	h._assert_hud("Enter on a group with no job panel holds its light (%s)" % [_pinned], _pinned == ["idle"])
	await _show(_eight(), "idle")
	await _turn_to("idle")
	h._assert_hud("the held group stays lit", (_thing("idle") as ThingsRow.Thing).picture.lit
		and _row().group_buttons().all(func(thing: ThingsRow.Thing) -> bool:
			return thing == _thing("idle") or not thing.picture.lit))
	var led := _band()
	led["leader_kind"] = 1
	led["leader_name"] = "Aldous"
	led["band_orders"] = [{"kind": "food", "target": 20, "priority": "normal", "chief_owned": true, "draw": 4.0,
		"on_hand": 12.0, "has_site": false, "sustainable": 0.0, "has_consumers": true, "hold_heads": 0,
		"hold_wanted": 0, "refill_heads": 0, "refill_wanted": 0, "take": 0.0}]
	await _show(_eight(), "", led)
	await _open_kind_panel()


## A kind with a band order opens its job panel; one without holds the light.
func _open_kind_panel() -> void:
	await _turn_to("food")
	var kind := "food"
	var band: Dictionary = h._hud._band_labor.player_band_by_entity(OWN_BAND)
	if HudOrdersVocab.order_of(band, kind).is_empty():
		h._assert_hud("the fixture band has a kind with an order to open", false)
		return
	_pinned.clear()
	_thing(kind).pressed.emit()
	await h._settle()
	h._assert_hud("pressing a group with a job panel opens it (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.is_open() and h._hud._jobs.subject_key().ends_with(":" + kind) and _pinned.is_empty())
	h._hud._jobs.close()
	await h._settle()


func _enter() -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.physical_keycode = KEY_ENTER
		event.pressed = pressed
		h.get_viewport().push_input(event)
	await h._settle()


func _assert_fits(what: String) -> void:
	var window: Rect2 = h.get_viewport().get_visible_rect()
	var text: Rect2 = h._hud.screen_layout().rect(ScreenLayout.PANEL_TEXT)
	var faults: Array = []
	var last := -INF
	for thing in _row().group_buttons() + _row().stat_figures():
		var rect: Rect2 = thing.get_global_rect()
		if not window.grow(PIXEL).encloses(rect) or rect.end.x > text.end.x + PIXEL or rect.position.x < last - PIXEL:
			faults.append("%s %s" % [thing.item["id"], rect])
		last = rect.end.x
	var verbs: Rect2 = h._hud._landpanel.view._verb_row.get_global_rect()
	for thing in _row().group_buttons() + _row().stat_figures():
		if thing.get_global_rect().grow(-PIXEL).intersects(verbs):
			faults.append("%s on the verbs" % thing.item["id"])
	h._assert_hud("%s: every group and figure is on screen, on nothing else (%s)" % [what, faults],
		faults.is_empty())


## The panel at the three sizes, beside the list over the map.
func _frames() -> void:
	# The three sizes are the game's own: the interface scale applies as it does in play.
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	for size: Vector2i in CANVASES:
		h._canvas_size = size
		await h._settle()
		var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
		h.add_child(panel)
		await h.get_tree().process_frame
		panel.bind_layout(h._hud.screen_layout())
		await _show(_eight())
		var tag := "%dx%d" % [size.x, size.y]
		if h._hud.screen_layout().panel_drawn():
			_assert_fits(tag)
			await h._save("band_groups_%dx%d" % [size.x, size.y])
		panel.bind_layout(null)
		panel.queue_free()
		await h.get_tree().process_frame
		await h._settle()
	await _idle_stands_last()
	UiScaler.fit_in_harness = false
	UiScaler.apply()


## At the narrowest size the row pages: the idle end every page, and with nobody idle none is drawn.
func _idle_stands_last() -> void:
	h._canvas_size = CANVASES[0]
	await h._settle()
	await _show(_eight())
	var ends: Array = [_ids(_row().group_buttons()).back()]
	while await _turn(1):
		ends.append(_ids(_row().group_buttons()).back())
	h._assert_hud("the idle end every page of the row (%s)" % [ends],
		ends.all(func(id: String) -> bool: return id == "idle"))
	var busy := _eight()
	busy[busy.size() - 1] = _kind("idle", "Idle", 0, 0)
	await _show(busy)
	h._assert_hud("with nobody idle none is drawn", not (await _every_page()).has("idle"))
	await _show([_kind("food", "Food", 42, 42, ["forage"])])
