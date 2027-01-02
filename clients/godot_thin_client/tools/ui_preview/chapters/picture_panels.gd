extends RefCounted

## The two picture panels (`ThingsRow`, `JobRow`): every picture the game can ask for has its own file;
## the keyboard walks the things and the parts and Enter presses; and a crowded hex at real scale fits
## three windows with nothing on its neighbour and nothing under 18 px.
##
## One chapter of the `ui_preview` state walk, appended last so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 25

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const Arbiter := preload("res://src/scripts/KeyboardArbiter.gd")

## From the client project's folder.
const FLORA_CONFIG := "../../core_sim/src/data/flora_config.json"
const FAUNA_CONFIG := "../../core_sim/src/data/fauna_config.json"
const CANVASES: Array[Vector2i] = [Vector2i(3840, 1050), Vector2i(1920, 1080), Vector2i(1280, 800)]
const HEX := Vector2i(66, 10)
const LONG_NAME := "Longreach Fenland Keeper"
const PEOPLE := 4200
const HANDS := 72
const HERD_SPECIES: Array[String] = ["Aurochs", "Red Deer", "Wild Boar", "Mammoth", "Wild Horses"]
const STOCK := 4000.0
const THINGS_AT_LEAST := 9
const LEAST_PX := 18
const PIXEL := 1.0

var h


const SECOND_ENTITY := 910
const SECOND_NAME := "Rushford"


func run(harness) -> void:
	h = harness
	# The list stands, as it does in play: it takes its width out of the room the bottom panel has.
	var list: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(list)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(list)
	list.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.stage().reset()
	h._hud.release_selection()
	h._hud.close_detail_card()
	_art()
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._settle()
		await _crowded("%dx%d" % [canvas.x, canvas.y])
	h._canvas_size = CANVASES[1]
	await h._settle()
	await _two_bands_near()
	await _keys()
	h._hud._jobs.close()
	h._hud.release_selection()
	h._set_world_herds([])
	h._hud.update_band_alerts([])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	await h._settle()
	h._hud.set_band_city_panel(null)
	list.queue_free()
	await h.get_tree().process_frame


func _roster(path: String) -> Array:
	var file := ProjectSettings.globalize_path("res://").path_join(path)
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	return (parsed["species"] as Dictionary).keys()


func _art() -> void:
	var asked: Array[String] = HudObjectVocab.known_keys()
	for id: String in _roster(FLORA_CONFIG):
		asked.append(HudObjectVocab.plant(id))
	for id: String in _roster(FAUNA_CONFIG):
		asked.append(HudObjectVocab.key_of(HudObjectVocab.FAMILY_ANIMAL, id))
	var none: Array = asked.filter(func(key: String) -> bool: return not HudObjectVocab.has_file(key))
	h._assert_hud("every picture the game can ask for has a file of its own (without: %s)" % [none],
		asked.size() > HudObjectVocab.FLORA_IDS.size() and none.is_empty())
	var bare: Array = _roster(FAUNA_CONFIG).filter(func(id: String) -> bool:
		return not HudObjectVocab.FAUNA_BY_KEYWORD.values().has(id))
	var plants: Array = _roster(FLORA_CONFIG).filter(func(id: String) -> bool:
		return not HudObjectVocab.FLORA_IDS.has(id))
	h._assert_hud("the vocabulary names every species of the two rosters (%s %s)" % [bare, plants],
		bare.is_empty() and plants.is_empty())


func _band() -> Dictionary:
	var band: Dictionary = BandFx.forage_range_bands()[0]
	band.merge({"entity": 909, "faction": 0, "name": LONG_NAME, "id": LONG_NAME, "size": PEOPLE,
		"current_x": HEX.x, "current_y": HEX.y, "pos": [HEX.x, HEX.y], "working_age": HANDS,
		"idle_workers": HANDS,
		"labor_assignments": []}, true)
	return band


func _tile() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	var deposits: Array = []
	for material: String in HudObjectVocab.DEPOSIT_MATERIALS:
		deposits.append({"x": HEX.x, "y": HEX.y, "material": material, "stock": STOCK, "capacity": STOCK,
			"regrowth_rate": 0.0})
	tile["deposits"] = deposits
	var herds: Array = []
	for index in HERD_SPECIES.size():
		var herd := HerdFx.herd_fixture()
		herd.merge({"id": "game_%d" % index, "species": HERD_SPECIES[index], "label": HERD_SPECIES[index],
			"biomass": STOCK, "body_mass": 1.0}, true)
		herds.append(herd)
	tile["herds"] = herds
	tile["units"] = [_band()]
	return tile


func _show() -> void:
	var tile := _tile()
	h._hud.release_selection()
	h._set_world_herds(tile["herds"])
	h._hud.update_band_alerts([_band()])
	h._show_tile(tile)
	await h._settle()
	# The band on the hex is picked first; the ground is what this walks.
	var view: LandPanel = h._hud._landpanel.view
	if String(view.model().get(HudLandPanelVocab.LAYOUT, "")) != HudLandPanelVocab.LAYOUT_THINGS:
		for entry: Dictionary in view.model().get("names", []):
			if String(entry.get("kind", "")) == "land":
				h._hud._landpanel.on_action(entry["action"], view)
		await h._settle()


## With a second band as near, the heading says whose idle hands it counts.
func _two_bands_near() -> void:
	await _show()
	var second := _band()
	second.merge({"entity": SECOND_ENTITY, "name": SECOND_NAME, "id": SECOND_NAME}, true)
	h._hud.update_band_alerts([_band(), second])
	await h._settle()
	var view: LandPanel = h._hud._landpanel.view
	var words: Array = view._heading_row.get_children().map(func(node: Node) -> String: return (node as Button).text)
	var whose := HudLandPanelVocab.IDLE_OF % [HudLandPanelVocab.IDLE_MANY,
		HudFormat.band_name(h._hud._drawercompose.reads.job_seed_band())]
	h._assert_hud("two bands near: the idle hands name their band %s" % [words], words.has(whose))


## Back to the first page: a hex keeps its page while it stays picked.
func _first_page(view: LandPanel) -> void:
	while int(view.model().get("page", 0)) > 0:
		(view._pager.get_child(0) as Button).pressed.emit()
		await h._settle()


func _crowded(tag: String) -> void:
	await _show()
	await _first_page(h._hud._landpanel.view)
	var view: LandPanel = h._hud._landpanel.view
	var model := view.model()
	var total := (model.get(HudLandPanelVocab.ITEMS, []) as Array).size() + int(model.get("more", 0))
	h._assert_hud("%s: the heading says the %d idle hands" % [tag, HANDS], view._heading_row.get_children().any(
		func(node: Node) -> bool: return (node as Button).text == str(HANDS)))
	var tile: Dictionary = h._hud._selection.tile_info()
	var near: int = h._hud._drawercompose.reads.bands_near(int(tile.get("x", -1)), int(tile.get("y", -1)))
	var words: Array = view._heading_row.get_children().map(func(node: Node) -> String: return (node as Button).text)
	var whose := HudLandPanelVocab.IDLE_OF % [HudLandPanelVocab.IDLE_MANY,
		HudFormat.band_name(h._hud._drawercompose.reads.job_seed_band())]
	h._assert_hud("%s: the idle hands name their band only where another is near (%d near: %s)" % [tag, near, words],
		words.has(whose) == (near > 1) and words.has(HudLandPanelVocab.IDLE_MANY) == (near < 2))
	h._assert_hud("%s: the hex has its things, all of them on the pages (%d)" % [tag, total],
		total >= THINGS_AT_LEAST)
	var pages := int(model.get("pages", 1))
	var seen := 0
	var said: Array = []
	var wrong: Array = []
	for page in maxi(pages, 1):
		wrong.append_array(_faults(view))
		seen += view.things_row().things().size()
		said.append(view.things_row().things().map(func(t: ThingsRow.Thing) -> String: return String(t.item["id"])))
		await h._save("picture_panels_hex_%s_%d" % [tag, page + 1]) if page == 0 else null
		if page + 1 < pages:
			(view._pager.get_child(2) as Button).pressed.emit()
			await h._settle()
	h._assert_hud("%s: every thing is on a page (%d of %d: %s)" % [tag, seen, total, said], seen == total)
	h._assert_hud("%s: nothing overlaps, leaves the window or is under %d px %s" % [tag, LEAST_PX, wrong],
		wrong.is_empty())


func _faults(view: LandPanel) -> Array:
	var out: Array = []
	var window: Rect2 = h.get_viewport().get_visible_rect().grow(PIXEL)
	var boxes: Array = []
	for thing: ThingsRow.Thing in view.things_row().things():
		boxes.append([String(thing.name), thing.get_global_rect()])
	for node: Node in view._heading_row.get_children():
		boxes.append([(node as Button).text, (node as Button).get_global_rect()])
	boxes.append(["close", view._close.get_global_rect()])
	if view._pager != null and view._pager.visible:
		boxes.append(["pager", view._pager.get_global_rect()])
	for index in boxes.size():
		var rect: Rect2 = boxes[index][1]
		if not window.encloses(rect):
			out.append("%s leaves the window %s" % [boxes[index][0], rect])
		for other in range(index + 1, boxes.size()):
			if rect.grow(-PIXEL).intersects((boxes[other][1] as Rect2).grow(-PIXEL)):
				out.append("%s on %s" % [boxes[index][0], boxes[other][0]])
	for node: Node in view.find_children("*", "Label", true, false):
		var label := node as Label
		if label.is_visible_in_tree() and label.text != "" and label.get_theme_font_size("font_size") < LEAST_PX:
			out.append("small %s" % label.text)
	return out


# ---- the keyboard ---------------------------------------------------------------------------------------

func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		h.get_viewport().push_input(Arbiter.synth_key_event(code, pressed), true)
	await h._settle()


func _keys() -> void:
	await _show()
	var view: LandPanel = h._hud._landpanel.view
	await _first_page(view)
	var open: Array = view.things_row().things().filter(func(t: ThingsRow.Thing) -> bool: return t.openable)
	h._assert_hud("two things can be opened (%d)" % open.size(), open.size() >= 2)
	var unnamed: Array = open.filter(func(t: ThingsRow.Thing) -> bool: return t.accessibility_name == "")
	h._assert_hud("every picture button has a name %s" % [unnamed], unnamed.is_empty())
	var first: ThingsRow.Thing = open[0]
	var second: ThingsRow.Thing = open[1]
	first.grab_focus()
	await h._settle()
	h._assert_hud("a thing under the keyboard says what a press does (%s)" % view.things_row().tag_text(),
		view.things_row().tag_text() == String(first.item.get("hover", "")) and view.things_row().tag_text() != "")
	await h._save("picture_panels_focus")
	await _key(KEY_RIGHT)
	h._assert_hud("right moves to the next thing", h.get_viewport().gui_get_focus_owner() == second)
	await _key(KEY_LEFT)
	h._assert_hud("left moves back", h.get_viewport().gui_get_focus_owner() == first)
	# A job's thing, so what Enter opens is a job; it may stand on a later page.
	var job: ThingsRow.Thing = null
	for page in int(view.model().get("pages", 1)):
		for thing: ThingsRow.Thing in view.things_row().things():
			if String(thing.item.get("id", "")) == "forage":
				job = thing
		if job != null:
			break
		(view._pager.get_child(2) as Button).pressed.emit()
		await h._settle()
	h._assert_hud("the plants stand among them", job != null)
	if job == null:
		return
	job.grab_focus()
	await _key(KEY_ENTER)
	h._assert_hud("Enter presses it", h._hud._jobs.is_open())
	var row: JobRow = view.job_row()
	var parts: Array = []
	if row != null:
		for node: Node in row.find_children("*", "BaseButton", true, false):
			var button := node as BaseButton
			if button.is_visible_in_tree() and button.focus_mode != Control.FOCUS_NONE and not button.disabled:
				parts.append(button)
	h._assert_hud("the job's parts take the keyboard (%d)" % parts.size(), parts.size() >= 2)
	if parts.size() < 2:
		return
	var named: Array = parts.filter(func(b: BaseButton) -> bool:
		return b.accessibility_name != "" or (b is Button and (b as Button).text != ""))
	h._assert_hud("…each with a name (%d of %d)" % [named.size(), parts.size()], named.size() == parts.size())
	(parts[0] as BaseButton).grab_focus()
	await _key(KEY_RIGHT)
	var now: Control = h.get_viewport().gui_get_focus_owner()
	h._assert_hud("right moves along the parts", now != parts[0] and parts.has(now))
	await _key(KEY_LEFT)
	h._assert_hud("left moves back along them", h.get_viewport().gui_get_focus_owner() == parts[0])
	var pressed := [0]
	var count := func() -> void: pressed[0] += 1
	(parts[0] as BaseButton).pressed.connect(count)
	await _key(KEY_ENTER)
	h._assert_hud("Enter presses a part (%d)" % pressed[0], pressed[0] == 1)
