extends RefCounted

## **ONE `Build` ON THE HEX, AND THE BUILDINGS PANEL**: the row's one item and its bundle, the panel's two
## sides, every press's command line against the one the job's own view sends, and the hex row's width.

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const Fx := preload("res://tools/ui_preview/chapters/logistics_fetch.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

const EXPECTED_CHECKPOINTS := 78
## The longest name a band is given.
const LONG_BAND := "Shepherd's Fold"
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const LEAST_FONT := 18
const Stores := preload("res://tools/ui_preview/chapters/job_store.gd")
## Bands beside the two of the fixture, for a list as long as a tribe's.
const LONG_LIST := 9
## More terrain ids than the map has.
const TERRAINS := 64
const X := Fx.HOUSE_X
const Y := Fx.HOUSE_Y
## Invented catalog branches, for hexes holding or taking more than the real catalog has.
const MADE := "made_%02d"
const MADE_NAMES := ["Library", "Market", "Smithy", "Bakery", "Loom house", "Kiln", "Well", "Bath house", "Stable",
	"Tannery", "Mill", "Shrine", "Watch post", "Cellar"]
const LOW_BELIEF := 0.0

var h
var _fx
var _lines: Array[String] = []
var _taps: Dictionary = {}


func run(harness) -> void:
	h = harness
	_fx = Fx.new()
	_fx.h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	await h._settle()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	Probe.close(h._hud)
	var on_focus := func(x: int, y: int) -> void: h._show_tile(_tile(x, y))
	h._hud.alert_focus_requested.connect(on_focus)
	_connect_commands()

	await _standing_counts()
	await _trouble()
	await _build_side()
	await _many_choices()
	await _refused()
	await _what_stands()
	await _first_store()
	await _commands()
	await _closing()
	await _sizes()
	await _narrow_foot(panel)
	await _row_widths(panel)

	h._hud.alert_focus_requested.disconnect(on_focus)
	for name: String in _taps:
		h._hud.disconnect(name, _taps[name])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	h._hud._jobs.close()
	h._hud.release_selection()
	h._hud.update_tile_improvements([])
	_set_catalog(0)
	await h._settle()


# ---- the fixtures -------------------------------------------------------------

func _connect_commands() -> void:
	_taps = {
		"assign_labor_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_assign_labor(p).get("line", ""))),
		"improvement_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_improvement(p, h._hud.ladder_rungs()).get("line", ""))),
		"tribe_command_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", ""))),
	}
	for name: String in _taps:
		h._hud.connect(name, _taps[name])


## The rungs' own names, which the grid, the chosen thing and the `Build` hover all say.
const PIT_NAME := "Storage pit"
const HOUSE_NAME := "Storehouse"
const MONUMENT_NAME := "Monument"


## The real stores and a monument, and `made` invented branches more, each a store with one rung to build.
func _set_catalog(made: int) -> void:
	var rungs: Array = _fx._rungs()
	rungs.append(_fx._rung("food_stores:granary", Fx.FOOD_BRANCH, 3, "Granary", "store", "food_stores:storage_pit"))
	rungs.append(_fx._rung("belief:gathering_ground", Fx.BELIEF_BRANCH, 1, "Gathering ground", "", ""))
	var raised: Dictionary = _fx._rung("belief:monument", Fx.BELIEF_BRANCH, 2, "Monument", "raise",
		"belief:gathering_ground")
	raised["min_belief"] = Fx.SACRED_BELIEF
	rungs.append(raised)
	var branches: Array = [
		{"branch": Fx.FOOD_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": Fx.GOODS_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
		{"branch": Fx.BELIEF_BRANCH, "area": "belief", "source_kind": "tile", "label": "Sacred site"},
	]
	for index in made:
		var branch := MADE % index
		rungs.append(_fx._rung("%s:none" % branch, branch, 1, "No %s" % MADE_NAMES[index].to_lower(), "", ""))
		var rung: Dictionary = _fx._rung("%s:built" % branch, branch, 2, MADE_NAMES[index], "dig", "%s:none" % branch)
		rung["display_name"] = MADE_NAMES[index]
		rungs.append(rung)
		branches.append({"branch": branch, "area": "food", "source_kind": "tile", "label": MADE_NAMES[index]})
	h._hud.update_ladder_rungs(rungs)
	h._hud.update_ladder_branches(branches)


func _tile(x: int, y: int, belief: float = Fx.SACRED_BELIEF + 1.0) -> Dictionary:
	return {"x": x, "y": y, "terrain_label": "Prairie steppe", "tags_text": "none", "visibility_state": "active",
		"habitability": 0.5, "temperature": 12.0, "relative_height": 6, "belief": belief}


## A standing store of ours on the hex, on the branch `index` invents.
func _made_row(index: int, extra: Dictionary = {}) -> Dictionary:
	var row: Dictionary = _fx._house({"branch": MADE % index, "current_rung": "%s:built" % (MADE % index),
		"turns_until_lost": -1, "store_life_left": 1.0})
	row.merge(extra, true)
	return row


## A pit and a storehouse of ours, sound.
func _pit(extra: Dictionary = {}) -> Dictionary:
	var row: Dictionary = _fx._pit({"tile_x": X, "turns_until_lost": -1, "store_life_left": 1.0})
	row.merge(extra, true)
	return row


func _house() -> Dictionary:
	return _fx._house({"turns_until_lost": -1, "store_life_left": 1.0})


## The hex picked with `rows` standing, nothing open.
func _stand(rows: Array, made: int = 0, tribe: bool = false, belief: float = Fx.SACRED_BELIEF + 1.0,
		worked: bool = false) -> void:
	h._hud._jobs.close()
	h._hud.release_selection()
	_set_catalog(made)
	h._hud._band_labor._pending_labor.clear()
	var bands: Array = [_fx._ashfell(_fx._refs(), tribe, tribe), _fx._neighbour()]
	if worked:
		bands[0]["labor_assignments"] = [{"kind": "tile", "branch": Fx.FOOD_BRANCH, "target_x": X, "target_y": Y,
			"workers": 2, "for_tribe": false, "max_workers": 0}]
	_fx._stage(bands, rows)
	h._hud._supply.refresh(bands, 1)
	h._hud._bandpanel.render_band(bands[0])
	h._show_tile(_tile(X, Y, belief))
	await h._settle()
	_lines = []


# ---- reading and pressing -----------------------------------------------------

func _view() -> BuildingsView:
	return h._hud._jobs.buildings.view


func _row() -> Array:
	return h._hud._landpanel.view.things_row().things().filter(func(thing: ThingsRow.Thing) -> bool:
		return thing.visible)


func _ids() -> Array:
	return _row().map(func(thing: ThingsRow.Thing) -> String: return String(thing.item.get("id", "")))


func _thing(id: String) -> ThingsRow.Thing:
	for thing: ThingsRow.Thing in _row():
		if String(thing.item.get("id", "")) == id:
			return thing
	return null


func _metas(root: Node, meta: StringName) -> Array:
	return root.find_children("*", "Button", true, false).filter(func(button: Button) -> bool:
		return button.has_meta(meta) and button.is_visible_in_tree() and not button.is_queued_for_deletion())


func _names() -> Array:
	return (_view().model().get("cells", []) as Array).map(func(cell: Dictionary) -> String:
		return String(cell["name"]))


func _detail() -> Dictionary:
	return _view().model().get("detail", {})


func _go() -> Button:
	return _view().find_child("Go", true, false) as Button


## A real press at the control's centre, through the viewport.
func _press(control: Control) -> void:
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), control.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at)
	InputProbe.release_left(h.get_viewport(), at)
	await h._settle()
	await h._settle()


func _press_thing(id: String) -> void:
	var thing := _thing(id)
	if thing != null:
		await _press(thing)


func _press_cell(branch: String) -> void:
	for button: Button in _metas(_view(), BuildingsView.CELL_META):
		if String(button.get_meta(BuildingsView.CELL_META)) == branch:
			await _press(button)
			return


func _press_side(side: String) -> void:
	for button: Button in _metas(_view(), BuildingsView.SIDE_META):
		if String(button.get_meta(BuildingsView.SIDE_META)) == side:
			await _press(button)
			return


# ---- one, two, three and twelve standing --------------------------------------

func _standing_counts() -> void:
	await _stand([_pit()], 0)
	var pit := _thing("store:%s" % Fx.FOOD_BRANCH)
	h._assert_hud("one building is its own thing and there is no bundle %s" % [_ids()],
		pit != null and _thing(V.BUNDLE_ID) == null)
	if pit != null:
		var words := ThingsRow.caption_of(pit.item)
		h._assert_hud("a store's caption names it and says what it holds once, on a quiet line (%s / %s)"
			% [words, pit.item.get("under")], words[0] == "Storage pit" and words[2] == ""
			and String(pit.item.get("under", "")) == "90 of 200")
		await _press(pit)
		h._assert_hud("…and opens its own job (%s)" % h._hud._jobs.subject_key(),
			h._hud._jobs.subject_key().ends_with(Fx.FOOD_BRANCH) and not _view().visible)
	await _stand([_pit(), _house()], 0)
	h._assert_hud("two buildings are two things %s" % [_ids()], _thing("store:%s" % Fx.FOOD_BRANCH) != null
		and _thing("store:%s" % Fx.GOODS_BRANCH) != null and _thing(V.BUNDLE_ID) == null)
	await _stand([_pit(), _made_row(0), _made_row(1)], 2)
	var bundle := _thing(V.BUNDLE_ID)
	h._assert_hud("three are one thing, `3 buildings`, of three pictures %s" % [_ids()],
		bundle != null and ThingsRow.in_order(bundle.item, ThingsRow.caption_of(bundle.item)).slice(0, 2)
			== ["3", "buildings"] and (bundle.item["arts"] as Array).size() == 3
		and _thing("store:%s" % Fx.FOOD_BRANCH) == null)
	await h._save("buildings_row_three")
	await _press_thing(V.BUNDLE_ID)
	h._assert_hud("…which opens the panel on Standing (%s, %s)" % [_view().model().get("title"), _names()],
		_view().visible and _view().model().get("side") == J.SIDE_STANDING
		and _view().model().get("title") == J.N_BUILDINGS % 3 and _names().size() == 3)
	var twelve: Array = [_pit()]
	for index in 11:
		twelve.append(_made_row(index))
	await _stand(twelve, 11)
	await _press_thing(V.BUNDLE_ID)
	h._assert_hud("twelve stand in the panel (%s, %d pages)" % [_view().model().get("title"), _view().pages()],
		_view().model().get("title") == J.N_BUILDINGS % 12 and _names().size() == 12)
	h._assert_hud("the first is picked, and its name, fill and keepers are said (%s)" % [_detail()],
		_view().model().get("pick") == (_view().model()["cells"] as Array)[0]["id"]
		and String(_detail().get("name", "")) != "" and not (_detail().get("keepers", {}) as Dictionary).is_empty())
	await h._save("buildings_standing_twelve")
	var height := _view().size.y
	var second := String((_view().model()["cells"] as Array)[1]["id"])
	await _press_cell(second)
	h._assert_hud("pressing another picks it and the panel keeps its height (%s %s)" % [_view().size.y, height],
		_view().model().get("pick") == second and _view().size.y == height)
	var name := _view().find_child("Name", true, false) as Button
	if name != null:
		await _press(name)
	h._assert_hud("its name opens its full job (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.is_big_open() and not _view().visible and h._hud._jobs.view.visible
		and h._hud._jobs.subject_key().ends_with(second))


func _trouble() -> void:
	var rows: Array = [_pit(), _made_row(0), _made_row(1, {"turns_until_lost": 4,
		"store_life_left": 0.3, "upkeep_workers_needed": 3})]
	await _stand(rows, 2)
	var ids := _ids()
	var own := "store:%s" % (MADE % 1)
	var alone := _thing(own)
	h._assert_hud("one in trouble also stands on its own, after the bundle %s (%s)"
		% [ids, alone.item.get("warn") if alone != null else ""],
		ids.has(V.BUNDLE_ID) and alone != null and ids.find(own) > ids.find(V.BUNDLE_ID)
		and String(alone.item.get("warn", "")) != "")
	await _press_thing(V.BUNDLE_ID)
	var first: Dictionary = (_view().model().get("cells", [{}]) as Array)[0]
	h._assert_hud("…and is first in the panel, its line said (%s)" % [first],
		first.get("id") == MADE % 1 and String(first.get("warn", "")) != "")


# ---- the Build side -----------------------------------------------------------

func _build_side() -> void:
	await _stand([], 0, false, LOW_BELIEF)
	var build := _thing(V.BUILD_ID)
	h._assert_hud("one `Build` item, its hover naming what can be built (%s)" % [
			build.item.get("hover") if build != null else ""],
		build != null and build.item["name"] == V.BUILD
		and build.item["hover"] == "Build a storage pit or a storehouse")
	await _press_thing(V.BUILD_ID)
	h._assert_hud("…opens the panel on Build, and with nothing standing no side words %s" % [_names()],
		_view().visible and _view().model().get("side") == J.SIDE_BUILD
		and (_view().model().get("sides") as Array).is_empty())
	await _stand([_house()], 0)
	await _press_thing(V.BUILD_ID)
	h._assert_hud("with one standing both sides are offered %s" % [_view().model().get("sides")],
		_view().model().get("sides") == [J.SIDE_STANDING, J.SIDE_BUILD])
	await _press_side(J.SIDE_STANDING)
	h._assert_hud("the side words switch (%s, %s)" % [_view().model().get("side"), _names()],
		_view().model().get("side") == J.SIDE_STANDING and _names() == ["Storehouse"])
	await _press_side(J.SIDE_BUILD)
	h._assert_hud("…and back %s" % [_names()], _view().model().get("side") == J.SIDE_BUILD
		and _names() == [PIT_NAME, MONUMENT_NAME])
	await _stand([], 0)
	await _press_thing(V.BUILD_ID)
	h._assert_hud("three to build, a monument among them %s" % [_names()], _names() == [
		PIT_NAME, HOUSE_NAME, MONUMENT_NAME])
	var from: Dictionary = _view().model().get("from", {})
	h._assert_hud("the picked one says who builds and has a live Build (%s)" % [from.get("under")],
		String(from.get("value", "")) != ""
		and _go() != null and _go().text == J.BUILD and not _go().disabled)
	await h._save("buildings_build_three")


func _many_choices() -> void:
	await _stand([], 11)
	var build := _thing(V.BUILD_ID)
	var hover := String(build.item.get("hover", "")).to_lower() if build != null else ""
	await _press_thing(V.BUILD_ID)
	h._assert_hud("the hover names every one of the fourteen (%s)" % hover,
		_names().size() == 14 and _names().all(func(name: String) -> bool: return hover.contains(name.to_lower())))
	var shown := _metas(_view(), BuildingsView.CELL_META).size()
	h._assert_hud("fourteen choices are pages (%d of %d on %d)" % [shown, _names().size(), _view().pages()],
		_names().size() == 14 and _view().pages() >= 2 and shown < 14)
	await h._save("buildings_build_many")
	var first := _metas(_view(), BuildingsView.CELL_META).map(func(b: Button) -> String: return b.name)
	var event := InputEventAction.new()
	var key := InputEventKey.new()
	key.keycode = KEY_PAGEDOWN
	key.physical_keycode = KEY_PAGEDOWN
	key.pressed = true
	h.get_viewport().push_input(key)
	await h._settle()
	await h._settle()
	var second := _metas(_view(), BuildingsView.CELL_META).map(func(b: Button) -> String: return b.name)
	h._assert_hud("Page Down turns the page (%d)" % _view().page(), _view().page() == 1 and first != second)
	_view().turn(-1)
	await h._settle()
	h._assert_hud("…and back", _view().page() == 0)


func _refused() -> void:
	await _stand([], 0, false, LOW_BELIEF)
	# Nothing else to build on: the refusal is all the Build side has, and it is not offered from the hex.
	await _stand([_house(), _pit()], 0, false, LOW_BELIEF)
	h._assert_hud("with nothing to build there is no `Build` from the hex %s" % [_ids()], _thing(V.BUILD_ID) == null)
	await _stand([_house()], 0, false, LOW_BELIEF)
	await _press_thing(V.BUILD_ID)
	var cells: Array = _view().model().get("cells", [])
	h._assert_hud("what this hex refuses stands dim and last %s" % [cells.map(func(c: Dictionary) -> Array:
			return [c["name"], c["dim"]])],
		cells.size() == 2 and not cells[0]["dim"] and cells[1]["dim"] and cells[1]["id"] == Fx.BELIEF_BRANCH)
	await _press_cell(Fx.BELIEF_BRANCH)
	h._assert_hud("picked, it says why, with no Who and a dim button (%s)" % [_detail().get("note")],
		String(_detail().get("note", "")) != "" and (_view().model().get("from", {}) as Dictionary).is_empty() and _go() != null and _go().disabled
		and _view().visible)
	await h._save("buildings_build_refused")
	await _press_cell(Fx.FOOD_BRANCH)
	h._assert_hud("…and the next pick is a job again", _go() != null and not _go().disabled)


# ---- the picture and the painting are of what stands --------------------------

func _what_stands() -> void:
	var food := "store:%s" % Fx.FOOD_BRANCH
	var pit_art := HudObjectVocab.rung(Fx.FOOD_BRANCH, "storage_pit")
	var granary_art := HudObjectVocab.rung(Fx.FOOD_BRANCH, HudStorageVocab.GRANARY_RUNG)
	var granary_painting := String(HudPaintingVocab.for_store().get(HudPaintingVocab.PATH, ""))
	await _stand([_pit()])
	var item: Dictionary = _thing(food).item if _thing(food) != null else {}
	h._assert_hud("a standing pit wears the pit's picture and not the granary's painting (%s, %s)" % [
			item.get("art"), _painting()],
		item.get("art") == pit_art and granary_painting != "" and _painting() != granary_painting)
	await _stand([_pit({"current_rung": "food_stores:granary"})])
	item = _thing(food).item if _thing(food) != null else {}
	h._assert_hud("a standing granary wears its own picture and painting (%s, %s)" % [item.get("art"), _painting()],
		item.get("name") == "Granary" and item.get("art") == granary_art and _painting() == granary_painting
		and not bool(item.get("dim", false)))
	var raising := _pit({"is_queued": true, "build_destination_rung": "food_stores:granary", "build_fraction": 0.876,
		"builders_staffed": 1, "upkeep_workers_needed": 1, "builders_cap": 4})
	await _stand([raising], 0, false, Fx.SACRED_BELIEF + 1.0, true)
	item = _thing(food).item if _thing(food) != null else {}
	h._assert_hud("a pit being raised goes by the new name, its picture dimmed, the pit's painting gone by (%s)" % [
			[item.get("name"), item.get("art"), item.get("dim"), _painting()]],
		item.get("name") == "Granary" and item.get("art") == granary_art and bool(item.get("dim", false))
		and _painting() != granary_painting)
	await _press_thing(food)
	var said := str(h._hud._jobs.model())
	var drawn := _texts(h._hud._landpanel.view)
	h._assert_hud("its job says one share of progress and who does what %s" % [drawn],
		h._hud._jobs.model().get("title") == "Granary" and said.contains("87%") and not said.contains("88%")
		and drawn.contains("2 keeping, 1 building") and not drawn.contains("at work"))
	await h._save("buildings_raising_job")
	await _stand([raising, _made_row(0), _made_row(1)], 2, false, Fx.SACRED_BELIEF + 1.0, true)
	await _press_thing(V.BUNDLE_ID)
	await _press_cell(Fx.FOOD_BRANCH)
	var keepers: Dictionary = _detail().get("keepers", {})
	h._assert_hud("…and the buildings panel says the same of it %s" % [[keepers, _detail().get("name"),
			_detail().get("dim")]],
		keepers.get("words") == "2 keeping, 1 building" and _detail().get("name") == "Granary"
		and bool(_detail().get("dim", false)))
	await h._save("buildings_raising_panel")
	# As the server sends it: queued, part built and no destination named.
	await _stand([_pit({"is_queued": true, "build_destination_rung": "", "build_fraction": 0.875,
		"builders_staffed": 4})], 0, false, Fx.SACRED_BELIEF + 1.0, true)
	item = _thing(food).item if _thing(food) != null else {}
	h._assert_hud("a pit raised with no destination named goes by the ladder's next rung (%s)" % [
			[item.get("name"), item.get("art"), item.get("dim"), _painting()]],
		item.get("name") == "Granary" and item.get("art") == granary_art and bool(item.get("dim", false))
		and _painting() != granary_painting)
	await _press_thing(food)
	said = str(h._hud._jobs.model())
	h._assert_hud("…and its job says so, with its share built", h._hud._jobs.model().get("title") == "Granary"
		and said.contains("87%"))


## The first build of a store: it is that store being built, with nothing above it offered and nothing counted.
func _first_store() -> void:
	var food := "store:%s" % Fx.FOOD_BRANCH
	for current: String in ["%s:unstored" % Fx.FOOD_BRANCH, ""]:
		await _stand([_pit({"is_queued": true, "current_rung": current, "build_destination_rung": "",
			"build_fraction": 0.0, "builders_staffed": 3})], 0, false, Fx.SACRED_BELIEF + 1.0, true)
		await _press_thing(V.BUILD_ID)
		await _press_side(J.SIDE_STANDING)
		await _press_cell(Fx.FOOD_BRANCH)
		var model: Dictionary = _view()._model
		var detail: Dictionary = model.get("detail", {})
		h._assert_hud("a store first being built is that store (%s, %s)" % [detail.get("name"), detail.get("note")],
			detail.get("name") == "Storage pit" and String(detail.get("note", "")).begins_with("being built")
			and (detail.get("stop", {}) as Dictionary).get("word") == J.STOP_BUILDING)
		h._assert_hud("…with no Improve and no rung above it (%s)" % [model.get("go")],
			(model.get("go", {}) as Dictionary).is_empty() and not detail.has("next"))
		h._assert_hud("…and the title counts only what stands (%s)" % model.get("title"),
			model.get("title") == J.N_BUILDINGS % 0)
	await h._save("buildings_first_store")


func _painting() -> String:
	return String((h._hud._landpanel.facts().get("painting", {}) as Dictionary).get(HudPaintingVocab.PATH, ""))


## Every word drawn under `root`, in drawing order.
func _texts(root: Control) -> String:
	var said := PackedStringArray()
	for node: Control in _drawn(root):
		said.append(String(node.get("text")))
	return " ".join(said)


# ---- every press sends what the job's own view sends --------------------------

## The lines the job's large view sends for the button carrying `action`, from the same standing hex.
func _old_path(rows: Array, branch: String, action_of: Callable) -> Array:
	await _stand(rows, 0, false, Fx.SACRED_BELIEF + 1.0, true)
	h._hud._drawercompose.orders.open_tile_job(h._hud._selection.tile_info(), branch)
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var wanted: Dictionary = action_of.call()
	for button: Button in _metas(h._hud._jobs.view, BigView.ACTION_META):
		if button.get_meta(BigView.ACTION_META) == wanted and not button.disabled:
			h._hud._jobs.view.show_control(button)
			await h._settle()
			_lines = []
			await _press(button)
			break
	return _lines.duplicate()


func _commands() -> void:
	for tribe: bool in [false, true]:
		await _stand([], 0, tribe)
		await _press_thing(V.BUILD_ID)
		if tribe:
			for turn in (h._hud._jobs._model.get("sections", []) as Array).size():
				if String((_view().model().get("from", {}) as Dictionary).get("value", "")) == Fx.TRIBE_NAME:
					break
				h._hud._jobs.on_action((_view().model().get("from", {}) as Dictionary).get("next", {}))
				await h._settle()
				await h._settle()
		var builder := String((_view().model().get("from", {}) as Dictionary).get("value", ""))
		var action: Dictionary = (_view().model().get("go", {}) as Dictionary).get("action", {})
		_lines = []
		if _go() != null:
			await _press(_go())
		var sent := _lines.duplicate()
		h._assert_hud("Build by %s sends a command and shows it as sent (%s, %s)" % [builder, sent,
				_detail().get("note")], sent.size() > 0 and _go() != null and _go().disabled
				and _go().tooltip_text == J.ORDERED_BUILT and _view().visible)
		var old := await _old_path_build(tribe, action)
		h._assert_hud("…the same line the job's own view sends (%s / %s)" % [sent, old], sent == old)
	await _stand([_pit()], 0)
	await _press_thing("store:%s" % Fx.FOOD_BRANCH)
	await _stand([_pit(), _made_row(0), _made_row(1)], 2)
	await _press_thing(V.BUNDLE_ID)
	await _press_cell(Fx.FOOD_BRANCH)
	h._assert_hud("a rung no crew can start yet is the stop, its blocker said and its button shut (%s)" % [
			_detail().get("next", {})],
		String((_view().model().get("rung", {}) as Dictionary).get("value", "")) == "Granary"
			and String((_detail().get("next", {}) as Dictionary).get("cost", "")) == J.NEEDS_HANDS
			and _go() != null and _go().disabled)
	var rows: Array = [_pit()]
	await _stand(rows, 0, false, Fx.SACRED_BELIEF + 1.0, true)
	await _press_thing("store:%s" % Fx.FOOD_BRANCH)
	var old_job: String = h._hud._jobs.subject_key()
	await _stand(rows + [_made_row(0), _made_row(1)], 2, false, Fx.SACRED_BELIEF + 1.0, true)
	await _press_thing(V.BUNDLE_ID)
	await _press_cell(Fx.FOOD_BRANCH)
	var next: Dictionary = _detail().get("next", {})
	var go := _go()
	h._assert_hud("a store with a rung above it says `Next` and offers Improve (%s, %s)" % [next, old_job],
		next.get("name") != null and go != null and go.text == J.IMPROVE_GO)
	var action: Dictionary = (_view().model().get("go", {}) as Dictionary).get("action", {})
	_lines = []
	if go != null:
		await _press(go)
	var sent := _lines.duplicate()
	var old := await _old_path(rows, Fx.FOOD_BRANCH, func() -> Dictionary: return action)
	h._assert_hud("…and Improve sends the line the job's own view sends (%s / %s)" % [sent, old],
		sent.size() > 0 and sent == old)


func _old_path_build(tribe: bool, action: Dictionary) -> Array:
	await _stand([], 0, tribe)
	h._hud._drawercompose.orders.open_tile_job(h._hud._selection.tile_info(), Fx.FOOD_BRANCH)
	await h._settle()
	await h._settle()
	if tribe:
		var model: Dictionary = h._hud._jobs._model
		for section: Dictionary in model.get("sections", []):
			if section.get(J.KIND) == J.S_WHO:
				for row: Dictionary in section["rows"]:
					if String(row["name"]) == Fx.TRIBE_NAME:
						h._hud._jobs.on_action(row["action"])
						break
		await h._settle()
		await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var button := h._hud._jobs.view.find_child("Go", true, false) as Button
	_lines = []
	if button != null and button.is_visible_in_tree():
		await _press(button)
	return _lines.duplicate()


# ---- closing ------------------------------------------------------------------

func _closing() -> void:
	await _stand([], 0)
	await _press_thing(V.BUILD_ID)
	await _press(_view().find_child("Close", true, false) as Button)
	h._assert_hud("✕ closes it", not _view().visible and not h._hud._jobs.is_open())
	await _press_thing(V.BUILD_ID)
	h._hud.close_job()
	await h._settle()
	h._assert_hud("Esc closes it", not _view().visible and not h._hud._jobs.is_open())
	await _press_thing(V.BUILD_ID)
	h._show_tile(_tile(X + 1, Y))
	await h._settle()
	await h._settle()
	h._assert_hud("another hex closes it", not _view().visible and not h._hud._jobs.is_open())
	await _stand([_house()], 0)
	await _press_thing(V.BUILD_ID)
	await _press_side(J.SIDE_STANDING)
	var bands: Array = [_fx._ashfell(_fx._refs()), _fx._neighbour()]
	_fx._stage(bands, [_house()])
	await h._settle()
	h._assert_hud("a snapshot leaves the panel up", _view().visible and _view().model().get("side") == J.SIDE_STANDING)
	_fx._stage(bands, [])
	await h._settle()
	await h._settle()
	h._assert_hud("the hex's last building going leaves a right panel (%s, %s)"
		% [_view().model().get("side"), _names()],
		_view().visible and _view().model().get("side") == J.SIDE_BUILD and not _names().is_empty())


# ---- the three screens --------------------------------------------------------

func _overlaps(controls: Array) -> Array:
	var out: Array = []
	for a in controls.size():
		for b in range(a + 1, controls.size()):
			var first: Control = controls[a]
			var second: Control = controls[b]
			if first.get_global_rect().grow(-1.0).intersects(second.get_global_rect().grow(-1.0)) \
					and not first.is_ancestor_of(second) and not second.is_ancestor_of(first):
				out.append([first.name, second.name])
	return out


func _drawn(root: Control) -> Array:
	return root.find_children("*", "Control", true, false).filter(func(node: Control) -> bool:
		return (node is Label or node is Button) and node.is_visible_in_tree() \
			and not node.is_queued_for_deletion())


func _fits(label: String) -> void:
	var view := _view()
	var drawn := _drawn(view)
	var screen: Rect2 = h.get_viewport().get_visible_rect().grow(1.0)
	var past := drawn.filter(func(node: Control) -> bool:
		return not screen.encloses(node.get_global_rect()) \
			or not view.get_global_rect().grow(1.0).encloses(node.get_global_rect()))
	var small := drawn.filter(func(node: Control) -> bool:
		return node.get_theme_font_size("font_size") < LEAST_FONT)
	var parts: Array = view.find_children("Cell_*", "Button", true, false) + drawn.filter(func(node: Control) -> bool:
		return ["Go", "Why", "Close", "Heading", "Ground"].has(String(node.name)))
	for id: String in ["Detail", "Sides", "Pager", "From"]:
		var found := view.find_child(id, true, false) as Control
		if found != null and found.is_visible_in_tree():
			parts.append(found)
	var crossed := _overlaps(parts)
	h._assert_hud("%s: nothing past the edges, nothing crossed, nothing under %d px %s %s %s" % [label, LEAST_FONT,
			past.map(func(n: Control) -> String: return String(n.name)), crossed,
			small.map(func(n: Control) -> String: return String(n.name))],
		past.is_empty() and crossed.is_empty() and small.is_empty())


func _fades(label: String) -> void:
	var fault := Job_readouts.big_fade_fault(h._hud)
	h._assert_hud("%s: its top fades into the map %s" % [label, fault], fault == "")


func _sizes() -> void:
	var twelve: Array = [_pit(), _made_row(0, {"turns_until_lost": 4, "store_life_left": 0.3})]
	for index in range(1, 11):
		twelve.append(_made_row(index))
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		await _stand(twelve, 11)
		await _press_thing(V.BUNDLE_ID)
		_fits("%s Standing" % canvas)
		_fades("%s Standing" % canvas)
		await h._save("buildings_standing_%dx%d" % [canvas.x, canvas.y])
		await _stand([], 11)
		await _press_thing(V.BUILD_ID)
		_fits("%s Build, fourteen" % canvas)
		_fades("%s Build, fourteen" % canvas)
		await h._save("buildings_build_%dx%d" % [canvas.x, canvas.y])
		await _stand([_house()], 0, true, LOW_BELIEF)
		await _press_thing(V.BUILD_ID)
		_fits("%s Build, few" % canvas)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


## At the game's own interface scale on the narrowest window, with a long band name: the list's pages and
## `From` share the foot without lying on each other.
func _narrow_foot(panel: BandCityPanel) -> void:
	UiScaler.fit_in_harness = true
	h._canvas_size = CANVASES[0]
	await h._ensure_canvas()
	# The band's list stands at the side, which leaves the panel its height and takes its width.
	await _stand([], 11)
	for band: Dictionary in h._hud._band_labor.current_player_bands():
		band["name"] = LONG_BAND
	await _press_thing(V.BUILD_ID)
	await h._settle()
	h._assert_hud("in play at 1280 the panel stands beside the docked band, with pages",
		_view().is_visible_in_tree() and _view().pages() > 1)
	_fits("in play at 1280, fourteen builds and `%s`" % LONG_BAND)
	await h._save("buildings_build_in_play_1280")
	# The standing thing being raised carries the most: its stop word, workers and next rung.
	await _stand([_pit({"is_queued": true, "build_destination_rung": "food_stores:granary", "build_fraction": 0.876,
		"builders_staffed": 1, "upkeep_workers_needed": 1, "builders_cap": 4})], 0, false, Fx.SACRED_BELIEF + 1.0, true)
	await _press_thing(V.BUNDLE_ID)
	await h._settle()
	_fits("in play at 1280, a pit being raised")
	await h._save("buildings_raising_in_play_1280")
	await _new_store_under_a_long_list()
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


## A new store's big view with as many bands as a tribe has: its page of bands ends above the button.
func _new_store_under_a_long_list() -> void:
	var stores = Stores.new()
	stores.h = h
	stores._fx = _fx
	var many: Array = [_fx._ashfell(_fx._refs()), _fx._neighbour()]
	for index in LONG_LIST:
		var another: Dictionary = (_fx._neighbour() as Dictionary).duplicate(true)
		another["entity"] = int(another["entity"]) + index + 1
		another["name"] = "Band %d" % (index + 1)
		many.append(another)
	await stores._stand(many, [])
	# A hex whose ground has a painting, which stands under the list of bands.
	var tile: Dictionary = (h._hud._selection.tile_info() as Dictionary).duplicate(true)
	for terrain in TERRAINS:
		if not LandPanelModel.land_painting(terrain, false, false).is_empty():
			tile["terrain_id"] = terrain
			break
	h._show_tile(tile)
	await h._settle()
	await stores._open_big()
	var view: BigView = h._hud._jobs.view
	var front := view.get_node("Front") as Control
	var go := view.find_child("Go", false, false) as Control
	for page in view.pages():
		h._assert_hud("a new store with %d bands, page %d: page one ends above the button" % [many.size(), page + 1],
			not front.is_visible_in_tree() or front.modulate.a == 0.0 or not go.is_visible_in_tree()
			or front.get_global_rect().end.y <= go.get_global_rect().position.y + 1.0)
		await h._save("buildings_new_store_long_%d" % (page + 1))
		view.turn(1)
		await h._settle()
	h._hud._jobs.close()


# ---- the hex row fits its screen ----------------------------------------------

## A row of `count` buildings, and the thing list the model would page.
func _row_widths(panel: BandCityPanel) -> void:
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		await _stand([_pit({"builders_staffed": 2}), _house()], 0)
		var wild := BaseFx.food_tile_fixture()
		wild.merge({"x": X, "y": Y, "belief": Fx.SACRED_BELIEF + 1.0, "belief_weight": 1.0}, true)
		h._show_tile(wild)
		await h._settle()
		await h._settle()
		h._assert_hud("%s: the hex holds five things %s" % [canvas, _ids()], _row().size() >= 5)
		var view: LandPanel = h._hud._landpanel.view
		var row: ThingsRow = view.things_row()
		var tall := 0.0
		for thing: ThingsRow.Thing in _row():
			tall = maxf(tall, thing.picture.size.y)
		var layout: ScreenLayoutController = h._hud.screen_layout()
		var drawn: Rect2 = layout.rect(ScreenLayout.PANEL)
		var corner: Rect2 = layout.rect(ScreenLayout.CORNER)
		var over := _row().filter(func(thing: ThingsRow.Thing) -> bool:
			return corner.has_area() and thing.get_global_rect().intersects(corner))
		var blurred := _row().filter(func(thing: ThingsRow.Thing) -> bool:
			var art: Texture2D = thing.picture.texture()
			return art != null and thing.picture.size.y > art.get_height() + 1.0)
		var pages := int(view.page_count())
		print("ROW %s panel %s things %d pages %d tall %s" % [canvas, drawn.size, _row().size(), pages, tall])
		h._assert_hud("%s: the hex's row is on one page, under nothing, no picture past 1:1 (%d pages, %d under)"
			% [canvas, pages, over.size()], (canvas.x < 1600 or pages == 1) and over.is_empty()
			and blurred.is_empty())
		await h._save("buildings_row_%dx%d" % [canvas.x, canvas.y])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	var items: Array = []
	for index in 12:
		items.append({"id": "thing%d" % index, "name": "Storage pit %d" % index, "art": ""})
	var wide := ThingsRow.row_width(items, false)
	var least := ThingsRow.art_height(true)
	var pictured: Array = items.map(func(item: Dictionary) -> Dictionary:
		return item.merged({"art": HudObjectVocab.rung(Fx.FOOD_BRANCH, "storage_pit")}, true))
	var full := ThingsRow.row_width(pictured, false)
	var shrunk := ThingsRow.row_width(pictured, false, least)
	var between := ThingsRow.fitted_height(pictured, false, (full + shrunk) * 0.5)
	h._assert_hud("a row a little too wide shrinks before it pages (%s between %s and %s)" % [between, least,
			ThingsRow.art_height(false)],
		between > least and between < ThingsRow.art_height(false)
		and ThingsRow.pages(pictured, false, (full + shrunk) * 0.5, between).size() == 1)
	h._assert_hud("…and one of twelve in too little room pages at the smallest height (%s)" % wide,
		ThingsRow.fitted_height(pictured, false, shrunk * 0.5) == least
		and ThingsRow.pages(pictured, false, shrunk * 0.5, least).size() > 1)
