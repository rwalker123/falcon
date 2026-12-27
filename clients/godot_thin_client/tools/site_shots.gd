extends Node

## **THE WEBSITE'S TWO GAME SCREENSHOTS**, taken from the real client on a live server.
## Run it through `scripts/site/refresh_shots.sh`, which starts the server, loads the scenario and
## passes the output folder. Why it works this way: `.claude/rules/client/harness-site-shots.md`.

const MAIN_SCENE := preload("res://src/Main.tscn")
const TAG := "site_shots"
const FAIL_FORMAT := "%s: FAIL — %s"
const OUT_ARG := "--out="

## Settings for this run only, beside the pictures in the output folder.
const DOCK_PREFS_FILE := "dock.cfg"
const HUD_PREFS_FILE := "hud.cfg"
const SETTINGS_FILE := "settings.cfg"

const REVEAL_TIMEOUT_MSEC := 75_000
## Rendered frames for a camera move or a panel to settle.
const SETTLE_FRAMES := 30

const MAP_FILE := "shot-map.webp"
const MAP_QUALITY := 0.82
## `site/index.html` states both sizes in its `<img>` tags; keep them the same.
const MAP_SIZE := Vector2i(2500, 1350)
## Pixels per UI unit, so labels stay readable once the page scales the picture down.
const MAP_SCALE := 5.0 / 3.0
## The framing: hexes across the picture, and where the middle of the player's bands sits in it.
const MAP_HEXES_ACROSS := 22.4
const MAP_BANDS_AT := Vector2(0.6, 0.555)
## How far, in pixels, the framing may miss before the shot is refused.
const FRAMING_TOLERANCE := 4.0

const KNOWLEDGE_FILE := "shot-knowledge.webp"
const KNOWLEDGE_QUALITY := 0.9
## Wide enough that the screen is its full width between the docked panels.
const KNOWLEDGE_SIZE := Vector2i(2400, 1080)
const KNOWLEDGE_TAB := &"food"
const KNOWLEDGE_NODE := "herding"

var _view: SubViewport = null
var _main: Node = null
var _out: String = ""
var _failures: int = 0
@onready var _watchdog: Node = $Watchdog


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(OUT_ARG):
			_out = arg.trim_prefix(OUT_ARG)
	if _out == "" or not DirAccess.dir_exists_absolute(_out):
		_fail("pass -- %s<existing folder>" % OUT_ARG)
	else:
		_use_default_settings()
		_view = SubViewport.new()
		_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_view.size_2d_override_stretch = true
		_resize(MAP_SIZE, MAP_SCALE)
		add_child(_view)
		_main = MAIN_SCENE.instantiate()
		_view.add_child(_main)
		await _run()
	_watchdog.call("disarm")
	print("%s: %s" % [TAG, "PASS" if _failures == 0 else "%d failure(s)" % _failures])
	get_tree().quit(0 if _failures == 0 else 1)


## The game as a new player finds it. Read from the real files, the pictures would follow whatever
## layout and options the person running this last played with.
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


func _resize(pixels: Vector2i, scale: float) -> void:
	_view.size = pixels
	_view.size_2d_override = Vector2i((Vector2(pixels) / scale).round())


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
		await get_tree().process_frame
	await _settle()
	await _shoot_map()
	await _shoot_knowledge()


## The map with no HUD over it and no grid lines, framed on the player's bands.
func _shoot_map() -> void:
	var map: Node = _main.get("map_view")
	var bands := _player_band_tiles()
	if bands.is_empty():
		_fail("the player has no bands on this map")
		return
	var hidden := _hide_ui(map)
	# The strips the docked panels reserve would otherwise stay blank with the panels gone.
	for id: StringName in (map.get("_reservations") as Dictionary).keys():
		map.call("set_reserved_inset", id, SIDE_LEFT, 0.0)
	map.set("_show_grid_lines", false)
	map.call("_invalidate_map_cache")
	var units := Vector2(_view.size_2d_override)
	var hex_width := sqrt(3.0) * float(map.get("last_hex_radius"))
	map.call("set_zoom_factor",
		float(map.get("zoom_factor")) * units.x / MAP_HEXES_ACROSS / hex_width)
	await _settle()
	map.call("focus_on_tile", bands[0].x, bands[0].y)
	await _settle()
	map.call("_apply_pan", units * MAP_BANDS_AT - _middle_of(map, bands))
	await _settle()
	var miss := (units * MAP_BANDS_AT - _middle_of(map, bands)).length()
	if miss > FRAMING_TOLERANCE:
		_fail("the bands sit %.0f px from where the framing puts them" % miss)
	_save(_view.get_texture().get_image(), MAP_FILE, MAP_QUALITY)
	for layer in hidden:
		layer.visible = true


## Hide every UI layer but the map's own. The HUD is only one of them: the side dock, the event ribbon
## and the playtest button each sit on their own. Returns the layers it hid.
func _hide_ui(map: Node) -> Array[CanvasLayer]:
	var hidden: Array[CanvasLayer] = []
	for layer: CanvasLayer in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if layer.visible and not layer.is_ancestor_of(map) and not map.is_ancestor_of(layer):
			layer.visible = false
			hidden.append(layer)
	return hidden


## The knowledge screen, cropped to its own panel.
func _shoot_knowledge() -> void:
	_resize(KNOWLEDGE_SIZE, 1.0)
	await _settle()
	var hud: Node = _main.get("hud")
	var controller: Object = hud.call("knowledge_panel")
	controller.call("open")
	controller.call("_on_tab_selected", KNOWLEDGE_TAB)
	controller.call("_on_node_selected", KNOWLEDGE_NODE)
	await _settle()
	if not bool(controller.call("is_detail_open")):
		_fail("the knowledge screen did not open on '%s'" % KNOWLEDGE_NODE)
		return
	var panel: Control = controller.get("_panel")
	var drawn: Control = panel.call("card")
	if drawn.size.x > panel.size.x:
		_fail("the knowledge screen needs %.0f px and has %.0f" % [drawn.size.x, panel.size.x])
		return
	var image := _view.get_texture().get_image()
	_save(image.get_region(Rect2i(panel.get_global_rect())), KNOWLEDGE_FILE, KNOWLEDGE_QUALITY)


func _player_band_tiles() -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var loader: Object = _main.get("snapshot_loader")
	var snapshot: Dictionary = loader.get("last_stream_snapshot")
	for band: Dictionary in snapshot.get("populations", []):
		if int(band.get("faction", HudConst.NO_FACTION_ID)) == HudConst.PLAYER_FACTION_ID \
				and not bool(band.get("is_expedition", false)):
			tiles.append(Vector2i(int(band["current_x"]), int(band["current_y"])))
	return tiles


## The middle of the bands on screen, in the view's UI units.
func _middle_of(map: Node, tiles: Array[Vector2i]) -> Vector2:
	var state: Dictionary = map.call("report_view_state")
	var box := Rect2(map.call("report_hex_center", state, tiles[0]), Vector2.ZERO)
	for tile in tiles:
		box = box.expand(map.call("report_hex_center", state, tile))
	return box.get_center()


func _save(image: Image, file: String, quality: float) -> void:
	var path := _out.path_join(file)
	image.convert(Image.FORMAT_RGB8)
	var error := image.save_webp(path, true, quality)
	if error != OK:
		_fail("could not write %s (%s)" % [path, error_string(error)])
		return
	print("%s: %s %dx%d" % [TAG, path, image.get_width(), image.get_height()])
