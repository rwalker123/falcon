extends Node

## **LIVE PICTURES of the interface**: the real `Main.tscn` against a live server, one PNG per kind of
## selection at each window size. Run it through `scripts/look_shots.sh`, which starts the server and
## passes the output folder. It is a picture-taker, not a test: a person looks at the pictures.
## Why it works this way: `.claude/rules/client/harness-look-shots.md`.

const MAIN_SCENE := preload("res://src/Main.tscn")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const UiScalerScript := preload("res://src/scripts/ui_scaler.gd")
const J := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const TAG := "look_shots"
const FAIL_FORMAT := "%s: FAIL — %s"
const OUT_ARG := "--out="
const ONLY_ARG := "--only="
const SIZE_ARG := "--size="

const DOCK_PREFS_FILE := "dock.cfg"
const HUD_PREFS_FILE := "hud.cfg"
const SETTINGS_FILE := "settings.cfg"

const REVEAL_TIMEOUT_MSEC := 75_000
const SETTLE_FRAMES := 30
const PANE_FADE_WAIT := 0.5
const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(1280, 800), Vector2i(3840, 1050)]
const BASE := Vector2(1920, 1080)
const UI_SCALE := 1.0

## Terrain ids that are water.
const WATER_TERRAIN: Array[int] = [0, 1, 2, 3, 4, 5, 37]
## A hex with at least this many kinds of job is one with several.
const SEVERAL_JOBS := 3
const STORE_RUNGS: Array[String] = ["storage_pit", "granary", "storehouse"]
const NONE := Vector2i(-1, -1)
const NOTHING := "nothing"
const RIVAL_ARMY := "rival_army"
## The detail card open over a hex with several jobs, and a compose sheet hung from a column of the panel.
const ABOUT_LAND := "about_land"
const COLUMN_SHEET := "column_sheet"
## A wood or stone job, in the panel and in the big view: one the band cuts, and one it has not started.
const JOB := "job"
const JOB_BIG := "job_big"
const NEW_JOB := "new_job"
const NEW_JOB_BIG := "new_job_big"
## A herd's job, in the panel and in the big view: one the band hunts, one it has not started, and a pen.
const HUNT_JOB := "job_hunt"
const HUNT_JOB_BIG := "job_hunt_big"
const NEW_HUNT := "new_hunt"
const NEW_HUNT_BIG := "new_hunt_big"
const PEN_JOB := "job_pen"
const PEN_JOB_BIG := "job_pen_big"
## A patch's job, in the panel and in the big view: one the band gathers, one it has not started, a farm
## with its crop, and ground where the only job is to raise one.
const PATCH_JOB := "job_patch"
const PATCH_JOB_BIG := "job_patch_big"
const NEW_PATCH := "new_patch"
const NEW_PATCH_BIG := "new_patch_big"
const FARM_JOB := "job_farm"
const FARM_JOB_BIG := "job_farm_big"
const NEW_FARM := "new_farm"
const NEW_FARM_BIG := "new_farm_big"
## A whole order's job (`kind:<band>:<kind>`), opened over the player's own band.
const KIND_JOB := "job_kind"
const KIND_JOB_BIG := "job_kind_big"
const KIND_JOB_FOOD_BIG := "job_kind_food_big"
const KIND_JOB_FODDER_BIG := "job_kind_fodder_big"
const KIND_JOB_OF := {KIND_JOB: "wood", KIND_JOB_BIG: "wood", KIND_JOB_FOOD_BIG: "food",
	KIND_JOB_FODDER_BIG: "fodder"}
const PATCH_JOB_ON := {PATCH_JOB: "worked_farm", PATCH_JOB_BIG: "worked_farm", NEW_PATCH: "unworked_patch",
	NEW_PATCH_BIG: "unworked_patch", FARM_JOB: "crop_farm", FARM_JOB_BIG: "crop_farm",
	NEW_FARM: "offsite_ground", NEW_FARM_BIG: "offsite_ground"}
const HERD_JOB_ON := {HUNT_JOB: "hunted_herd", HUNT_JOB_BIG: "hunted_herd", NEW_HUNT: "unhunted_herd",
	NEW_HUNT_BIG: "unhunted_herd", PEN_JOB: "pen", PEN_JOB_BIG: "pen"}
const JOB_ON := {JOB: "wood_or_stone", JOB_BIG: "wood_or_stone", NEW_JOB: "new_working",
	NEW_JOB_BIG: "new_working"}
## A store's job (`tile:<x>,<y>:<branch>`): over a standing store, and over bare ground.
const STORE_JOB := "job_store"
const STORE_JOB_BIG := "job_store_big"
const NEW_STORE := "new_store"
const NEW_STORE_BIG := "new_store_big"
const STORE_JOB_ON := {STORE_JOB: "store", STORE_JOB_BIG: "store", NEW_STORE: "bare_land",
	NEW_STORE_BIG: "bare_land"}
const STORE_BRANCHES: Array[String] = ["goods_stores", "food_stores"]
## A road's job (`road:<x>,<y>:<index>`): over a road built or kept, else over any hex with one.
## The buildings panel, on the hex with a store: what stands there, and what may be built.
const BUILDINGS := "buildings"
const BUILD := "build"
## The two listings over the list: every ward or band, and every event.
const ALL_WARDS := "all_wards"
const ALL_EVENTS := "all_events"
## What needs the player: the orb alone, one need in the bottom panel, and the big view.
const ORB := "orb"
const NEED_PANEL := "need_panel"
const NEEDS_VIEW := "needs_view"
## The work list: each page of a band, the people's and a city's pages, and the map's left edge dragged clear.
const LIST := "list"
## The small map and the map view, as they are and under each of `MAP_OVERLAYS`.
const MAP := "map"
const MAP_OVERLAYS: Array[String] = ["", "pasture", "temperature", "forage", "moisture", "elevation",
	"sacred_ground", "terrain_tags"]
## Further than any map is wide, so the drag ends at the map's own stop.
const DRAG_FAR := 100000.0
const ROAD_JOB := "job_road"
const ROAD_JOB_BIG := "job_road_big"
const RAISED_ROAD := "raised_road"
const ANY_ROAD := "any_road"
## The `Split` form, opened from the panel's own verb.
const SPLIT_FORM := "split_form"
## The big view of what is picked, and the split form: the picture's name to the selection it is opened on.
const CARD_OF := {"about_band": "own_band", "about_herd": "wild_herd", "about_rival": "rival_band",
	"about_army": RIVAL_ARMY, "split_form": "own_band"}
## The sizes whose frame time is taken, with the panel over the map and without it, and over how many frames.
const TIMED_SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(3840, 1050)]
const TIMED_FRAMES := 240
const USEC_PER_MSEC := 1000.0

## The selections, in the order they are shot.
const KINDS: Array[String] = [
	NOTHING, "worked_farm", "several_jobs", "wood_or_stone", "bare_land", "water", "own_band",
	"wild_herd", "pen", "store", "sacred_site", "rival_band", "remembered", "unexplored",
	ABOUT_LAND, "about_band", "about_herd", "about_rival", COLUMN_SHEET, SPLIT_FORM,
	"canned_food", "canned_morale", "canned_farm_lost", "canned_starving_pen", "canned_rival_army",
	"canned_remembered", JOB, JOB_BIG, NEW_JOB, NEW_JOB_BIG,
	HUNT_JOB, HUNT_JOB_BIG, NEW_HUNT, NEW_HUNT_BIG, PEN_JOB, PEN_JOB_BIG,
	PATCH_JOB, PATCH_JOB_BIG, NEW_PATCH, NEW_PATCH_BIG, FARM_JOB, FARM_JOB_BIG, NEW_FARM, NEW_FARM_BIG,
	KIND_JOB, KIND_JOB_BIG, KIND_JOB_FOOD_BIG, KIND_JOB_FODDER_BIG,
	STORE_JOB, STORE_JOB_BIG, NEW_STORE, NEW_STORE_BIG,
	ROAD_JOB, ROAD_JOB_BIG, BUILDINGS, BUILD,
	# Last: it opens the order of battle, which is closed again after its picture.
	RIVAL_ARMY, "about_army",
	ALL_WARDS, ALL_EVENTS,
	ORB, NEED_PANEL, NEEDS_VIEW,
	LIST, MAP,
]
## The danger set: states a new game does not hold. Each picture is the live map with canned facts fed to
## the panel over the selection named here.
const CANNED_ON := {"canned_food": "own_band", "canned_morale": "own_band", "canned_farm_lost": "worked_farm",
	"canned_starving_pen": "wild_herd", "canned_rival_army": "bare_land", "canned_remembered": "several_jobs"}
const CANNED_KEEPERS := 2
const CANNED_FOOD_TURNS := 3.0
const CANNED_MORALE := 0.12
const CANNED_OUTPUT := 0.6
const CANNED_DISCONTENT := 0.5
const CANNED_GRACE := 2
const CANNED_ARMY := {"unit": 9001, "faction": 9, "unit_name": "Reed Spears", "side": "rival",
	"kind": "army", "in_sight": true, "size_low": 40, "size_high": 70, "has_strength": true,
	"strength_low": 2400, "strength_high": 4100, "certainty": 0.6, "last_seen_turn": 0}
## What the click has to end on for a kind that is an occupant; every other kind wants the land.
const OCCUPANT_OF := {
	"own_band": "unit", "rival_band": "unit", "wild_herd": "herd", "pen": "herd", "hunted_herd": "herd",
	"unhunted_herd": "herd",
	RIVAL_ARMY: "army",
}
const LAND := "land"

var _view: SubViewport = null
var _main: Node = null
var _map: Node = null
## The herd ids an own band hunts.
var _hunted := {}
var _out: String = ""
var _only: String = ""
var _sizes: Array[Vector2i] = SIZES
var _failures: int = 0
@onready var _watchdog: Node = $Watchdog


func _ready() -> void:
	_read_arguments()
	if _out == "" or not DirAccess.dir_exists_absolute(_out):
		_fail("pass -- %s<existing folder>" % OUT_ARG)
	elif _only != "" and not KINDS.has(_only):
		_fail("unknown kind '%s'; one of %s" % [_only, ", ".join(KINDS)])
	else:
		_use_default_settings()
		_view = SubViewport.new()
		_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_view.size_2d_override_stretch = true
		_resize(_sizes[0])
		add_child(_view)
		_main = MAIN_SCENE.instantiate()
		_view.add_child(_main)
		await _run()
	_watchdog.call("disarm")
	print("%s: %s" % [TAG, "PASS" if _failures == 0 else "%d failure(s)" % _failures])
	get_tree().quit(0 if _failures == 0 else 1)


func _read_arguments() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(OUT_ARG):
			_out = arg.trim_prefix(OUT_ARG)
		elif arg.begins_with(ONLY_ARG):
			_only = arg.trim_prefix(ONLY_ARG)
		elif arg.begins_with(SIZE_ARG):
			var parts := arg.trim_prefix(SIZE_ARG).split("x")
			if parts.size() == 2 and int(parts[0]) > 0 and int(parts[1]) > 0:
				_sizes = [Vector2i(int(parts[0]), int(parts[1]))]
			else:
				_fail("%s wants WxH" % SIZE_ARG)


## The game as a new player finds it, as `site_shots` does: every preference file is this run's own.
func _use_default_settings() -> void:
	ClientSettings.config_path_override = _out.path_join(SETTINGS_FILE)
	ClientSettings.restore_defaults()
	HudPalette.apply(ClientSettings.theme)
	BandCityPanel.config_path_override = _out.path_join(DOCK_PREFS_FILE)
	NarrativeForkPanel.config_path_override = _out.path_join(HUD_PREFS_FILE)
	EventDockPanel.config_path_override = _out.path_join(HUD_PREFS_FILE)


func _fail(message: String) -> void:
	_failures += 1
	push_error(FAIL_FORMAT % [TAG, message])


## The window's pixels, holding the canvas the size rule gives that window.
func _resize(pixels: Vector2i) -> void:
	var window := Vector2(pixels)
	_view.set_meta(UiScalerScript.FACTOR_META,
		UiScalerScript.factor_for(window, BASE, UI_SCALE))
	_view.size = pixels
	_view.size_2d_override = Vector2i(UiScalerScript.canvas_for(window, BASE, UI_SCALE).round())
	UiScaler.factor_changed.emit()


func _settle() -> void:
	_watchdog.call("note_progress")
	for _i in range(SETTLE_FRAMES):
		await get_tree().process_frame
		# macOS stops drawing a window that others cover, and waiting for a drawn frame would hang.
		RenderingServer.force_draw(false)


func _run() -> void:
	var deadline := Time.get_ticks_msec() + REVEAL_TIMEOUT_MSEC
	while not bool(_main.get("_world_revealed")):
		if Time.get_ticks_msec() > deadline:
			_fail("the world never arrived from the server")
			return
		_watchdog.call("note_progress")
		await get_tree().process_frame
	await _settle()
	_map = _main.get("map_view")
	var found := _find_selections()
	# Every size's "nothing selected" comes first: once a hex is held there is no click that lets it go.
	if _wanted(NOTHING):
		for pixels in _sizes:
			_resize(pixels)
			await _settle()
			await _shoot(NOTHING, NONE, pixels)
	for pixels in _sizes:
		_resize(pixels)
		await _settle()
		for kind in KINDS:
			if kind != NOTHING and kind != LIST and kind != MAP and _wanted(kind) and found.has(kind):
				await _shoot(kind, found[kind], pixels)
		if _wanted(LIST) and found.has("own_band"):
			await _shoot_list(found["own_band"], pixels)
	if _wanted(LIST) and found.has("own_band"):
		await _time_list(found["own_band"])
	if _wanted(MAP):
		for pixels in _sizes:
			_resize(pixels)
			await _settle()
			await _shoot_map(pixels, found.get("own_band", NONE))
		found[MAP] = NONE
	var missing: Array[String] = []
	for kind in KINDS:
		if not found.has(kind):
			missing.append(kind)
	if _only == "" and found.has("bare_land"):
		await _time_frames(found["bare_land"])
	print("%s: not on this map: %s" % [TAG, ", ".join(missing) if not missing.is_empty() else "nothing"])


func _wanted(kind: String) -> bool:
	return _only == "" or _only == kind


## The first hex of each kind, row by row.
func _find_selections() -> Dictionary:
	var found := {NOTHING: NONE, LIST: NONE}
	var snapshot: Dictionary = (_main.get("snapshot_loader") as Object).get("last_stream_snapshot")
	var farmed := _worked_tiles(snapshot, HudBandLaborState.LABOR_KIND_FORAGE)
	var dug := _worked_tiles(snapshot, HudConst.LABOR_KIND_EXTRACT)
	var stores := _store_tiles(snapshot)
	var sacred: Dictionary = _map.call("sacred_places")
	_hunted = _hunted_herds(snapshot)
	for row in range(int(_map.get("grid_height"))):
		for col in range(int(_map.get("grid_width"))):
			var tile := Vector2i(col, row)
			for kind: String in _kinds_at(tile, farmed, dug, stores, sacred):
				if not found.has(kind):
					found[kind] = tile
	for card: String in CARD_OF:
		if found.has(CARD_OF[card]):
			found[card] = found[CARD_OF[card]]
	for canned: String in CANNED_ON:
		if found.has(CANNED_ON[canned]):
			found[canned] = found[CANNED_ON[canned]]
	for job: String in JOB_ON:
		if found.has(JOB_ON[job]):
			found[job] = found[JOB_ON[job]]
	for job: String in HERD_JOB_ON:
		if found.has(HERD_JOB_ON[job]):
			found[job] = found[HERD_JOB_ON[job]]
	# An order's job is on the first own band that holds that order: not every band has one.
	for job: String in KIND_JOB_OF:
		for band: Dictionary in snapshot.get("populations", []):
			if HudConst.is_player_unit(band) and not HudOrdersVocab.order_of(band, KIND_JOB_OF[job]).is_empty():
				found[job] = Vector2i(int(band.get("current_x", -1)), int(band.get("current_y", -1)))
				break
	for job: String in PATCH_JOB_ON:
		if found.has(PATCH_JOB_ON[job]):
			found[job] = found[PATCH_JOB_ON[job]]
	for job: String in STORE_JOB_ON:
		if found.has(STORE_JOB_ON[job]):
			found[job] = found[STORE_JOB_ON[job]]
	for listing: String in [ALL_WARDS, ALL_EVENTS, ORB, NEED_PANEL, NEEDS_VIEW]:
		if found.has("own_band"):
			found[listing] = found["own_band"]
	for job: String in [BUILDINGS, BUILD]:
		if found.has("store"):
			found[job] = found["store"]
	for job: String in [ROAD_JOB, ROAD_JOB_BIG]:
		if found.has(RAISED_ROAD) or found.has(ANY_ROAD):
			found[job] = found.get(RAISED_ROAD, found.get(ANY_ROAD))
	return found


func _kinds_at(tile: Vector2i, farmed: Dictionary, dug: Dictionary, stores: Dictionary,
		sacred: Dictionary) -> Array[String]:
	var sight := String(_map.call("_visibility_state_at", tile.x, tile.y))
	if sight == "unexplored":
		return ["unexplored"]
	if sight == "discovered":
		return ["remembered"]
	var kinds: Array[String] = []
	var info: Dictionary = _map.call("_tile_info_at", tile.x, tile.y)
	var water := WATER_TERRAIN.has(int(info.get("terrain_id", -1)))
	var occupants: Array = _map.call("_occupants_on_tile", tile.x, tile.y)
	for entry: Dictionary in occupants:
		var data: Dictionary = entry["data"]
		match String(entry["kind"]):
			"unit":
				if HudConst.is_player_unit(data):
					if not bool(data.get("is_expedition", false)):
						kinds.append("own_band")
				else:
					kinds.append("rival_band")
			"herd":
				kinds.append("pen" if int(data.get("pen_footprint_tiles", 0)) > 0 else "wild_herd")
				# The job opens on the first herd of the hex, so only that one names what is pictured.
				if not kinds.has("hunted_herd") and not kinds.has("unhunted_herd"):
					kinds.append("hunted_herd" if _hunted.has(String(data.get("id", ""))) else "unhunted_herd")
			"army":
				if String(data.get("side", "")) != HudArmyVocab.SIDE_OWN:
					kinds.append(RIVAL_ARMY)
					kinds.append("about_army")
	if water:
		kinds.append("water")
		return kinds
	if farmed.has(tile):
		kinds.append("worked_farm")
	if String(info.get("patch_committed_species", "")) != "":
		kinds.append("crop_farm")
	elif DetailFormat.offsite_crop_verb(info) != "" and DetailFormat.tile_is_workable(info):
		kinds.append("offsite_ground")
	elif not farmed.has(tile) and DetailFormat.tile_is_gathering_site(info):
		kinds.append("unworked_patch")
	var deposits: Array = info.get("deposits", [])
	if dug.has(tile):
		kinds.append("wood_or_stone")
	elif not deposits.is_empty():
		kinds.append("new_working")
	var jobs := deposits.size()
	jobs += 1 if info.has("patch_current_rung") else 0
	jobs += 1 if float(info.get("graze_capacity", 0.0)) > 0.0 else 0
	jobs += 1 if not (info.get("roads", []) as Array).is_empty() else 0
	for road: Dictionary in info.get("roads", []):
		kinds.append(ANY_ROAD)
		if HudRouteVocab.has_keeper(road) or HudRouteVocab.rung_of(road) != HudRouteVocab.RUNG_KEY_PATH:
			kinds.append(RAISED_ROAD)
	jobs += 1 if stores.has(tile) else 0
	if jobs >= SEVERAL_JOBS:
		kinds.append("several_jobs")
		kinds.append(ABOUT_LAND)
	if farmed.has(tile) or dug.has(tile):
		kinds.append(COLUMN_SHEET)
	if occupants.is_empty() and deposits.is_empty() and not farmed.has(tile) and not stores.has(tile):
		kinds.append("bare_land")
	if stores.has(tile):
		kinds.append("store")
	if sacred.has(tile):
		kinds.append("sacred_site")
	return kinds


## The herds an own band has hands on.
func _hunted_herds(snapshot: Dictionary) -> Dictionary:
	var ids := {}
	for band: Dictionary in snapshot.get("populations", []):
		if not HudConst.is_player_unit(band):
			continue
		for job: Dictionary in band.get("labor_assignments", []):
			if String(job.get("kind", "")).to_lower() == HudBandLaborState.LABOR_KIND_HUNT \
					and int(job.get("workers", 0)) > 0:
				ids[String(job.get("fauna_id", ""))] = true
	return ids


## The hexes an own band has hands on, for one kind of labor.
func _worked_tiles(snapshot: Dictionary, labor_kind: String) -> Dictionary:
	var tiles := {}
	for band: Dictionary in snapshot.get("populations", []):
		if not HudConst.is_player_unit(band):
			continue
		for job: Dictionary in band.get("labor_assignments", []):
			if String(job.get("kind", "")).to_lower() == labor_kind and int(job.get("workers", 0)) > 0:
				tiles[Vector2i(int(job.get("target_x", -1)), int(job.get("target_y", -1)))] = true
	return tiles


func _store_tiles(snapshot: Dictionary) -> Dictionary:
	var tiles := {}
	for row: Dictionary in snapshot.get("tile_improvements", []):
		if STORE_RUNGS.has(String(row.get("current_rung", "")).get_slice(":", 1)):
			tiles[Vector2i(int(row.get("tile_x", -1)), int(row.get("tile_y", -1)))] = true
	return tiles


func _save(path: String, tile: Vector2i) -> bool:
	var image := _view.get_texture().get_image()
	if image == null:
		_fail("no picture (run windowed, never --headless)")
		return false
	var error := image.save_png(path)
	if error != OK:
		_fail("could not write %s (%s)" % [path, error_string(error)])
		return false
	print("%s: %s %s" % [TAG, path, "" if tile == NONE else str(tile)])
	return true


func _shoot(kind: String, tile: Vector2i, pixels: Vector2i) -> void:
	if tile != NONE:
		var subject := String(CARD_OF.get(kind, CANNED_ON.get(kind, JOB_ON.get(kind, HERD_JOB_ON.get(kind,
			PATCH_JOB_ON.get(kind, STORE_JOB_ON.get(kind,
			"own_band" if KIND_JOB_OF.has(kind) else kind)))))))
		if kind == ROAD_JOB or kind == ROAD_JOB_BIG:
			subject = LAND
		elif kind == BUILDINGS or kind == BUILD:
			subject = "store"
		if [ALL_WARDS, ALL_EVENTS, ORB, NEED_PANEL, NEEDS_VIEW].has(kind):
			subject = "own_band"
		_select(tile, String(OCCUPANT_OF.get(subject, LAND)), subject)
	await _settle()
	_clear_the_screen()
	if tile != NONE:
		# As after a player's click, with the panel up: a map that cannot be centred on the hex still shows it.
		await _settle()
		_map.call("glide_selection_into_view")
		await _settle()
	var hud: HudLayer = _main.get("hud")
	if kind == ALL_WARDS:
		(hud.get("_wards") as WardsController).open()
	elif kind == ALL_EVENTS:
		(hud.get("_eventlog") as EventLogController).open()
	elif kind == NEED_PANEL:
		(hud.get("_needs") as NeedsController).show_panel()
	elif kind == NEEDS_VIEW:
		(hud.get("_needs") as NeedsController).open_view()
	elif kind == SPLIT_FORM:
		_press_verb(hud, HudComposeVocab.VERB_SPLIT)
	elif kind == ABOUT_LAND or CARD_OF.has(kind):
		(hud.get("_jobs") as JobController).open_about()
	elif kind == COLUMN_SHEET:
		await _press_first_door(hud)
	elif JOB_ON.has(kind):
		await _open_job(hud, kind == JOB_BIG or kind == NEW_JOB_BIG)
	elif KIND_JOB_OF.has(kind):
		await _open_kind_job(hud, KIND_JOB_OF[kind], kind != KIND_JOB)
	elif PATCH_JOB_ON.has(kind):
		await _open_patch_job(hud, kind.ends_with("_big"))
	elif STORE_JOB_ON.has(kind):
		await _open_store_job(hud, kind.ends_with("_big"))
	elif kind == ROAD_JOB or kind == ROAD_JOB_BIG:
		await _open_road_job(hud, kind == ROAD_JOB_BIG)
	elif kind == BUILDINGS or kind == BUILD:
		await _open_buildings(hud, J.SIDE_STANDING if kind == BUILDINGS else J.SIDE_BUILD)
	elif HERD_JOB_ON.has(kind):
		await _open_herd_job(hud, kind == HUNT_JOB_BIG or kind == NEW_HUNT_BIG or kind == PEN_JOB_BIG)
	await _settle()
	if CANNED_ON.has(kind):
		_feed_canned(hud, kind)
	# A pane that has just appeared fades in by the clock, and frames can run faster than it.
	await get_tree().create_timer(PANE_FADE_WAIT).timeout
	await _settle()
	var path := _out.path_join("%dx%d_%s.png" % [pixels.x, pixels.y, kind])
	if not _save(path, tile):
		return
	# A big view says the rest on later pages: each is a picture of its own.
	var big := (hud.get("_jobs") as JobController).view
	if kind.ends_with("_big") and big != null and big.is_visible_in_tree():
		for page in range(1, big.pages()):
			big.turn(1)
			await _settle()
			if not _save(path.replace(".png", "_p%d.png" % (page + 1)), tile):
				break
	hud.close_job()
	hud.close_detail_card()
	if kind == RIVAL_ARMY or kind == "about_army":
		_press_escape()
	# The map centres again for the closed card, on the layout of a later frame.
	await _settle()


## A patch whose keeping was not paid, with `CANNED_GRACE` turns before it is lost.
func _keeping_missed() -> Dictionary:
	var prefix := HudComposeVocab.FORAGE_FORECAST_PREFIX
	return {prefix + SourceForecast.FORECAST_UPKEEP_CREW_KEY: CANNED_KEEPERS,
		prefix + SourceForecast.FORECAST_UPKEEP_DEMAND_KEY: float(CANNED_KEEPERS),
		prefix + SourceForecast.FORECAST_UPKEEP_SHORTFALL_KEY: float(CANNED_KEEPERS),
		prefix + SourceForecast.FORECAST_UPKEEP_NEGLECTED_KEY: true,
		prefix + SourceForecast.FORECAST_NEGLECT_GRACE_FLAG_KEY: true,
		prefix + SourceForecast.FORECAST_NEGLECT_GRACE_KEY: CANNED_GRACE}


## Hand the panel the facts of a state this map does not hold.
func _feed_canned(hud: HudLayer, kind: String) -> void:
	var controller := hud.get("_landpanel") as LandPanelController
	var selection := hud.get("_selection") as HudSelectionState
	var facts: Dictionary = controller._facts.duplicate(true)
	match kind:
		"canned_food":
			var hungry: Dictionary = selection.unit().duplicate(true)
			hungry["turns_of_food"] = CANNED_FOOD_TURNS
			facts = controller._unit_facts(hungry)
		"canned_morale":
			var low: Dictionary = selection.unit().duplicate(true)
			low.merge({"morale": CANNED_MORALE, "output_multiplier": CANNED_OUTPUT,
				"discontent_fraction": CANNED_DISCONTENT}, true)
			facts = controller._unit_facts(low)
		"canned_farm_lost":
			var farm: Dictionary = selection.tile_info().duplicate(true)
			farm.merge(_keeping_missed(), true)
			facts = controller._land_facts(farm)
		"canned_starving_pen":
			facts = controller._herd_facts(HerdFx.starving_pen_herd_fixture())
		"canned_rival_army":
			facts = controller._army_facts(CANNED_ARMY)
		"canned_remembered":
			var tile: Dictionary = selection.tile_info().duplicate(true)
			tile["visibility_state"] = HudConst.VISIBILITY_DISCOVERED
			facts = controller._land_facts(tile)
	controller._facts = facts
	(hud.get("_layout") as ScreenLayoutController).set_panel_columns(not (facts.get("columns", []) as Array).is_empty())
	controller._place()


## The render time of a frame with the panel open on `tile`, and with it closed, printed per size.
func _time_frames(tile: Vector2i) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var hud: HudLayer = _main.get("hud")
	for pixels in TIMED_SIZES:
		_resize(pixels)
		await _settle()
		_select(tile, LAND, "bare_land")
		await _settle()
		_clear_the_screen()
		await _settle()
		var open := await _mean_frame_msec()
		hud.close_land_panel()
		await _settle()
		_clear_the_screen()
		var closed := await _mean_frame_msec()
		print("%s: frame time %dx%d: panel open %.2f ms, closed %.2f ms (a drawn frame, mean of %d)"
			% [TAG, pixels.x, pixels.y, open, closed, TIMED_FRAMES])


func _mean_frame_msec() -> float:
	var total := 0
	for _i in range(TIMED_FRAMES):
		_watchdog.call("note_progress")
		await get_tree().process_frame
		var from := Time.get_ticks_usec()
		RenderingServer.force_draw(false)
		RenderingServer.force_sync()
		total += Time.get_ticks_usec() - from
	return float(total) / TIMED_FRAMES / USEC_PER_MSEC


func _list_picture(name: String, pixels: Vector2i) -> void:
	_clear_the_screen()
	await get_tree().create_timer(PANE_FADE_WAIT).timeout
	await _settle()
	_save(_out.path_join("%dx%d_list_%s.png" % [pixels.x, pixels.y, name]), NONE)


func _shoot_list(tile: Vector2i, pixels: Vector2i) -> void:
	var hud: HudLayer = _main.get("hud")
	var panel := _main.get("band_city_panel") as BandCityPanel
	_select(tile, "unit", "own_band")
	await _settle()
	var pages: Array[StringName] = []
	for child in panel._names.get_children():
		pages.append(StringName(String(child.name).trim_prefix("Tab_").to_lower()))
	for zone: StringName in pages:
		panel.set_active_tab(zone)
		await _settle()
		await _list_picture("band_%s" % zone, pixels)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	var controller := hud.get("_bandpanel") as BandPanelController
	controller.render_faction()
	await _settle()
	await _list_picture("faction", pixels)
	var labor := hud.get("_band_labor") as HudBandLaborState
	var city := HudTribeVocab.NO_CITY
	var tribe := HudTribeVocab.NO_TRIBE
	for band: Dictionary in labor.player_bands():
		city = maxi(city, int(band.get("city_id", HudTribeVocab.NO_CITY)))
		tribe = maxi(tribe, int(band.get("tribe_id", HudTribeVocab.NO_TRIBE)))
	if city != HudTribeVocab.NO_CITY:
		controller.render_city(city)
		await _settle()
		await _list_picture("city", pixels)
	else:
		print("%s: no city on this map" % TAG)
	if tribe != HudTribeVocab.NO_TRIBE:
		controller.render_tribe(tribe)
		await _settle()
		await _list_picture("tribe", pixels)
	_select(tile, "unit", "own_band")
	await _settle()
	panel.set_active_tab(BandCityPanel.ZONE_WORK)
	(hud.get("_jobs") as JobController).open_about()
	await _settle()
	await _list_picture("big_over_list", pixels)
	hud.close_job()
	await _settle()
	# The left column's hex, dragged out from under the list.
	var row := tile.y
	_map.call("_apply_pan", Vector2(DRAG_FAR, 0.0))
	await _settle()
	_click(Vector2i(0, row))
	await _settle()
	await _list_picture("left_edge", pixels)
	hud.close_detail_card()
	await _settle()


## A drawn frame with the list over the map, its glass blurring and tinted only.
func _time_list(tile: Vector2i) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var hud: HudLayer = _main.get("hud")
	for pixels in TIMED_SIZES:
		_resize(pixels)
		await _settle()
		_select(tile, "unit", "own_band")
		await _settle()
		_clear_the_screen()
		await _settle()
		var blurred := await _mean_frame_msec()
		GlassLayer.blur_enabled = false
		(hud.call("screen_layout") as ScreenLayoutController).apply_now()
		await _settle()
		var flat := await _mean_frame_msec()
		GlassLayer.blur_enabled = true
		(hud.call("screen_layout") as ScreenLayoutController).apply_now()
		await _settle()
		print("%s: frame time %dx%d with the list: blurred %.2f ms, tinted only %.2f ms (mean of %d)"
			% [TAG, pixels.x, pixels.y, blurred, flat, TIMED_FRAMES])


## The Telling's parchment and any stage screen waiting on the player would cover the subject.
func _shoot_map(pixels: Vector2i, home: Vector2i) -> void:
	var map := _map as MapView
	_clear_the_screen()
	if home != NONE:
		_select(home, "unit", "own_band")
	for key in MAP_OVERLAYS:
		var named := key if key != "" else "land"
		map.overlay_choice().pick(key)
		await get_tree().create_timer(PANE_FADE_WAIT).timeout
		await _settle()
		_save(_out.path_join("%dx%d_map_small_%s.png" % [pixels.x, pixels.y, named]), NONE)
		map.open_map_view()
		await get_tree().create_timer(PANE_FADE_WAIT).timeout
		await _settle()
		_save(_out.path_join("%dx%d_map_view_%s.png" % [pixels.x, pixels.y, named]), NONE)
		map.close_map_view()
		await _settle()
	map.overlay_choice().pick("")


func _clear_the_screen() -> void:
	var hud: HudLayer = _main.get("hud")
	hud.close_listing()
	hud.stage().reset()
	(hud.get("_telling") as TellingPanel).visible = false


## Press one of the panel's band verbs, found by the word it wears.
func _press_verb(hud: HudLayer, verb_id: StringName) -> void:
	var word := String(HudComposeVocab.verb_for_id(verb_id)[HudComposeVocab.VERB_KEY_TOOLTIP])
	var view: LandPanel = (hud.get("_landpanel") as LandPanelController).view
	for child in view.find_child("Verbs", true, false).get_children():
		var button := child as Button
		if button != null and button.text == word and not button.disabled:
			button.pressed.emit()
			return
	_fail("no '%s' verb to press on this band" % word)


## Open the first wood or stone job on the hex, and its big view when asked.
func _open_job(hud: HudLayer, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	await _press_door(hud, HudDisclosureVocab.DOOR_KIND_DEPOSIT)
	if not jobs.is_open():
		_fail("no wood or stone to open on this hex")
		return
	await _settle()
	if big:
		jobs.open_big()


func _open_herd_job(hud: HudLayer, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	var selection := hud.get("_selection") as HudSelectionState
	(hud.get("_drawercompose") as DrawerComposeController).orders.open_herd_job(String(selection.herd().get("id", "")))
	await _settle()
	if not jobs.is_open():
		_fail("the herd on this hex has no job")
		return
	if big:
		jobs.open_big()


func _open_kind_job(hud: HudLayer, order_kind: String, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	var selection := hud.get("_selection") as HudSelectionState
	jobs.open_kind(int(selection.unit().get("entity", -1)), order_kind)
	await _settle()
	if not jobs.is_open():
		_fail("the band on this hex has no %s order" % order_kind)
		return
	if big:
		jobs.open_big()


func _open_patch_job(hud: HudLayer, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	var selection := hud.get("_selection") as HudSelectionState
	(hud.get("_drawercompose") as DrawerComposeController).orders.open_patch_job(selection.tile_info())
	await _settle()
	if not jobs.is_open():
		_fail("the plants on this hex have no job")
		return
	if big:
		jobs.open_big()


func _open_store_job(hud: HudLayer, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	var selection := hud.get("_selection") as HudSelectionState
	var compose := hud.get("_drawercompose") as DrawerComposeController
	var info := selection.tile_info()
	var branches := STORE_BRANCHES.duplicate()
	# What stands on the hex comes first.
	for branch: String in STORE_BRANCHES:
		if compose.tile.has_store_page(int(info.get("x", -1)), int(info.get("y", -1)), branch):
			branches.erase(branch)
			branches.push_front(branch)
	for branch: String in branches:
		compose.orders.open_tile_job(selection.tile_info(), branch)
		await _settle()
		if jobs.is_open():
			break
	if not jobs.is_open():
		_fail("no store can be opened on this hex")
		return
	if big:
		jobs.open_big()


func _open_buildings(hud: HudLayer, side: String) -> void:
	var jobs := hud.get("_jobs") as JobController
	jobs.open_buildings(side)
	await _settle()
	if not jobs.buildings.view.is_visible_in_tree():
		_fail("no buildings panel on this hex")


func _open_road_job(hud: HudLayer, big: bool) -> void:
	var jobs := hud.get("_jobs") as JobController
	var selection := hud.get("_selection") as HudSelectionState
	(hud.get("_drawercompose") as DrawerComposeController).orders.open_road_job(selection.tile_info(), 0)
	await _settle()
	if not jobs.is_open():
		_fail("the road on this hex has no job")
		return
	if big:
		jobs.open_big()


## Press the first picture on the hex that opens a job, of `door` kind or any, turning the panel's pages
## as a player would. A hex with one job is already that job.
func _press_door(hud: HudLayer, door: String = "") -> void:
	var view: LandPanel = (hud.get("_landpanel") as LandPanelController).view
	var jobs := hud.get("_jobs") as JobController
	if jobs.is_open():
		return
	while true:
		for thing: ThingsRow.Thing in view.things_row().things():
			var action: Dictionary = thing.item.get("action", {})
			var parts := HudDisclosureVocab.parse_door_meta(String(action.get("meta", "")))
			if thing.openable and (door == "" or (not parts.is_empty() and String(parts[0]) == door)):
				thing.pressed.emit()
				await _settle()
				return
		var next := view.find_child("Pager", true, false)
		var arrow := next.get_child(2) as Button if next != null and (next as Control).visible else null
		if arrow == null or arrow.disabled:
			return
		arrow.pressed.emit()
		await _settle()


func _press_first_door(hud: HudLayer) -> void:
	await _press_door(hud)
	if not (hud.get("_jobs") as JobController).is_open():
		_fail("nothing on this hex opens a job")


func _press_escape() -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = pressed
		_view.push_input(event)


## Click the hex as the player would, then pick the wanted subject of it the way its roster row does.
## Clicking round the hex's cycle instead would open whatever each stop opens on the way past.
func _select(tile: Vector2i, want: String, kind: String) -> void:
	# A fresh hex starts at the top of its cycle, so leave this one first if it is already held.
	if _map.get("selected_tile") == tile:
		_click((tile + Vector2i(1, 0)) if tile.x == 0 else (tile - Vector2i(1, 0)))
	_click(tile)
	if not _selection_is(want, kind):
		for entry: Dictionary in _map.call("_occupants_on_tile", tile.x, tile.y) + [{"kind": LAND, "data": {}}]:
			if String(entry["kind"]) != want:
				continue
			var data: Dictionary = entry["data"]
			_map.call("select_occupant", want, _occupant_id(want, data))
			match want:
				"unit":
					_main.call("_on_map_unit_selected", data)
				"herd":
					_main.call("_on_map_herd_selected", data)
				"army":
					_main.call("_on_map_army_selected", data)
				_:
					_main.call("_on_map_land_selected")
			if _selection_is(want, kind):
				break
	if not _selection_is(want, kind):
		_fail("could not select the %s on %s" % [kind, tile])
	_map.call("focus_on_tile", tile.x, tile.y)


func _occupant_id(want: String, data: Dictionary) -> Variant:
	match want:
		"unit":
			return int(data.get("entity", -1))
		"herd":
			return String(data.get("id", ""))
		"army":
			return String(data.get("key", ""))
	return ""


func _click(tile: Vector2i) -> void:
	_map.call("handle_hex_click", tile.x, tile.y, MOUSE_BUTTON_LEFT)


func _selection_is(want: String, kind: String) -> bool:
	var unit := int(_map.get("selected_unit_id"))
	var herd := String(_map.get("selected_herd_id"))
	var army := String(_map.get("selected_army_key"))
	match want:
		"unit":
			if unit < 0:
				return false
			for data: Dictionary in _map.get("units"):
				if int(data.get("entity", -1)) == unit:
					return HudConst.is_player_unit(data) == (kind == "own_band")
			return false
		"herd":
			return herd != ""
		"army":
			return army != ""
	return unit < 0 and herd == "" and army == ""
