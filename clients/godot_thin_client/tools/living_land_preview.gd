extends Node2D

## Dev-only preview of the living land (`LivingLandLayer`), through the real MapView. FROM THE REPO ROOT:
##
##   scripts/preview.sh res://tools/living_land_preview.tscn
##
## Without a map it lays out one board holding every rung of every ladder, alone and sharing a hex, plus
## fog, each camp size, a pen and a neighbour's field, and saves `ui_preview_out/living_*.png`. The exit
## status is the verdict: it checks that an icon is gone exactly where its subject is drawn.
##
## `LIVING_SNAP=<exported map json>` renders that map instead (`LIVING_AT=col,row`, `LIVING_RADII=45,96`,
## `LIVING_OUT=<dir>`) and prints what a frame costs.

const MAP_VIEW := preload("res://src/scripts/MapView.gd")
const RUNG_FX := preload("res://tools/ui_preview/fixtures_rung.gd")
const OUT_DIR := "res://ui_preview_out"
const CANVAS := Vector2i(1600, 1000)
const SETTLE_FRAMES := 6
const COST_FRAMES := 120

## Far more ground than the board fills: the whole map is as far out as the view goes, so a small map
## could never be seen small.
const COLS := 40
const ROWS := 27
const PLAINS := 11
const WOODLAND := 12
const TAIGA := 13
const HILLS := 24
const BADLANDS := 28
const SEA := 1
const CAVERN := 34
const SINKHOLE := 35
const RIVAL := 3
const BAND := 71
const CHANNEL := "sentiment"

var _map: MapView = null
var _failures := 0

func _ready() -> void:
	get_window().size = CANVAS
	DirAccess.make_dir_absolute(OUT_DIR)
	_map = MAP_VIEW.new()
	add_child(_map)
	_map.set_fow_enabled(false)
	_map.set_process_unhandled_input(false)
	for key in [MapToggles.LIVING_LAND, MapToggles.LIVING_MOTION]:
		ClientSettings.map_toggles[key] = true
	for key in [MapToggles.LIVING_COUNTS, MapToggles.LIVING_NAMES]:
		ClientSettings.map_toggles[key] = false
	await get_tree().process_frame
	var path := OS.get_environment("LIVING_SNAP")
	if path == "":
		await _board()
	else:
		await _real_map(path)
	get_tree().quit(1 if _failures > 0 else 0)

func _settle() -> void:
	_map.queue_redraw()
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
	RenderingServer.force_draw()

func _look_at(tile: Vector2, radius: float) -> void:
	_map.settle_layout()
	_map.set_zoom_factor(radius / _map.base_hex_radius)
	_map.settle_layout()
	var r := _map.last_hex_radius
	var spot := Vector2(sqrt(3.0) * (tile.x + 0.5 * (int(tile.y) & 1)), 1.5 * tile.y) * r
	_map.pan_offset = _map._get_adjusted_viewport_size() * 0.5 - _map.last_base_origin - spot

func _shoot(title: String, folder: String = OUT_DIR) -> void:
	await _settle()
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [folder, title])
	print("living_land_preview: saved ", title, ".png  hex ", snappedf(_map.last_hex_radius, 0.1), " px")

## A frame once the land has come up: a camp and its stores grow in over a second or so after the view moves.
func _shoot_grown(title: String) -> void:
	for i in COST_FRAMES:
		await get_tree().process_frame
	await _shoot(title)

func _check(what: String, ok: bool) -> void:
	print("living_land_preview: ", "ok   " if ok else "FAIL ", what)
	if not ok:
		_failures += 1

# ---- a real map ----------------------------------------------------------------------------------

func _real_map(path: String) -> void:
	var snap: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	for section in ["herds", "forage_patches"]:
		for row in snap[section]:   # an export writes no owner as null, the decoder as `has_owner`
			row["has_owner"] = row.get("owner") != null
			row["owner"] = int(row["owner"]) if row["has_owner"] else 0
	var folder := OS.get_environment("LIVING_OUT")
	var at := OS.get_environment("LIVING_AT").split_floats(",")
	var size := OS.get_environment("LIVING_SIZE").split_floats(",")
	if size.size() == 2:
		get_window().size = Vector2i(int(size[0]), int(size[1]))
	_map.set_fow_enabled(OS.get_environment("LIVING_FOG") != "")
	var began := Time.get_ticks_usec()
	_map.display_snapshot(snap)
	print("living_land_preview: snapshot %.1f ms" % ((Time.get_ticks_usec() - began) / 1000.0))
	began = Time.get_ticks_usec()
	_map._living_land._rebuild()
	print("living_land_preview: picture %.1f ms" % ((Time.get_ticks_usec() - began) / 1000.0))
	for radius in OS.get_environment("LIVING_RADII").split_floats(","):
		await get_tree().process_frame
		_look_at(Vector2(at[0], at[1]), radius)
		await _settle()
		var spent := 0
		for i in COST_FRAMES:
			began = Time.get_ticks_usec()
			_map._living_land._process(1.0 / 60.0)
			spent += Time.get_ticks_usec() - began
		print("living_land_preview: %.0f px, %s instances, %.2f ms a frame" % [_map.last_hex_radius,
			_map._living_land._engine.counts(), spent / 1000.0 / COST_FRAMES])
		await _shoot("real_%d" % int(radius), folder)
		await _print_frame_time("on ")
		_toggle(MapToggles.LIVING_LAND, false)
		await _print_frame_time("off")
		_toggle(MapToggles.LIVING_LAND, true)

## A whole frame's time with the display's own limit off, so the graphics card's share is in it.
func _print_frame_time(state: String) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _settle()
	var began := Time.get_ticks_usec()
	for i in COST_FRAMES:
		await get_tree().process_frame
	var spent := (Time.get_ticks_usec() - began) / 1000.0 / COST_FRAMES
	print("living_land_preview: land %s  %.2f ms a frame" % [state, spent])

# ---- the board -----------------------------------------------------------------------------------


## One entry per hex: `[column, row, what is there]`. Every kind of thing the land can show is here once
## alone, and the crowded hexes are the ones where a thing is most likely to hide another.
const BOARD := [
	[0, 1, {"monument": true}],
	[12, 1, {"sacred": true}],
	[11, 1, {"granary": true}],
	[1, 1, {"wood": 600.0, "crew": 4}],
	[2, 1, {"wood": 600.0, "rung": "forestry:felling", "crew": 6}],
	[3, 1, {"wood": 600.0, "rung": "forestry:felling", "left": 0.2}],
	[4, 1, {"wood": 450.0, "rung": "forestry:coppice", "crew": 3}],
	[6, 1, {"stone": 200.0}],
	[7, 1, {"stone": 900.0, "crew": 3}],
	[8, 1, {"stone": 2500.0, "crew": 6}],
	[9, 1, {"stone": 2500.0, "rung": "extraction:quarry", "crew": 6}],
	[10, 1, {"stone": 2500.0, "rung": "extraction:quarry", "left": 0.2}],
	[1, 3, {"grow": "berry_scrub", "site": true, "sacred": true, "crew": 2, "building": 0.6, "stalled": true}],
	[2, 3, {"grow": "berry_scrub", "crew": 4, "fill": 0.45, "building": 0.42}],
	[3, 3, {"grow": "wild_tubers", "plant": "plant:tended", "crew": 4}],
	[4, 3, {"grow": "hay_grass", "plant": "plant:tended", "crew": 2}],
	[5, 3, {"grow": "wild_emmer", "plant": "plant:farm", "crew": 4, "monument": true}],
	[6, 3, {"grow": "wild_emmer", "plant": "plant:farm", "fill": 0.5}],
	[7, 3, {"grow": "wild_pulses", "plant": "plant:farm", "crew": 4}],
	[8, 3, {"grow": "hay_grass", "plant": "plant:farm", "crew": 2}],
	[9, 3, {"grow": "wild_orchard", "plant": "plant:farm", "crew": 2}],
	[10, 3, {"grow": "flax", "plant": "plant:farm", "owner": RIVAL}],
	[11, 3, {"grow": "kelp", "site": true, "sea": true}],
	[12, 3, {"grow": "flax", "site": true, "crew": 2, "herd": "Wild Boar", "hunters": 6, "wood": 180.0}],
	[0, 5, {"grow": "wild_emmer", "site": true, "crew": 4, "wood": 180.0, "building": 0.8}],
	[1, 5, {"camp": "nomadic", "rack": true, "wood": 180.0, "crew": 2, "grow": "hazel", "site": true,
		"building": 0.05}],
	[3, 5, {"camp": "camp", "rack": true, "granary": true, "stone": 900.0, "sacred": true}],
	[5, 5, {"camp": "village", "rack": true, "granary": true, "wood": 600.0, "rung": "forestry:felling", "monument": true}],
	[7, 5, {"camp": "town", "rack": true, "granary": true, "herd": "Wild Goats", "herd_rung": "animal:pastoral", "hunters": 2, "sacred": true}],
	[9, 5, {"camp": "city", "herds": ["Aurochs", "Junglefowl"]}],
	[11, 5, {"grow": "wild_emmer", "plant": "plant:farm", "crew": 4, "wood": 600.0,
		"rung": "forestry:felling", "stone": 2500.0, "stone_rung": "extraction:quarry", "herd": "Red Deer"}],
	[0, 7, {"herd": "Wild Boar", "hunters": 6, "wood": 180.0}],
	[2, 7, {"herd": "Steppe Runners", "herd_rung": "animal:pastoral", "hunters": 2, "sacred": true}],
	[5, 7, {"herd": "Wild Goats", "herd_rung": "animal:pen", "pen": 1, "hunters": 2}],
	[8, 7, {"herd": "Aurochs", "herd_rung": "animal:pen", "pen": 0, "owner": RIVAL}],
	[10, 7, {"herds": ["Red Deer", "Marsh Grazers", "Snow Hares", "Wolf Pack"]}],
	[12, 7, {"herds": ["Woolly Mammoths", "Junglefowl"], "grow": "berry_scrub", "site": true}],
	[0, 9, {"wonder": "verdant_basin", "wood": 900.0, "crew": 3}],
	[1, 9, {"wonder": "great_peak"}],
	[2, 9, {"grow": "wild_emmer", "plant": "plant:farm", "crew": 2, "granary": true}],
	[3, 9, {"wonder": "verdant_basin"}],
	[4, 9, {"wonder": "great_peak", "herd": "Red Deer", "hunters": 5}],
	[6, 9, {"wonder": "verdant_basin", "camp": "village"}],
	[7, 9, {"wonder": "great_peak", "camp": "town"}],
	[9, 9, {"wonder": "verdant_basin", "grow": "wild_emmer", "plant": "plant:farm", "crew": 3}],
	[10, 9, {"wonder": "verdant_basin", "grow": "berry_scrub", "site": true, "crew": 4, "herd": "Wild Boar"}],
	[12, 9, {"wonder": "great_peak", "stone": 2200.0, "crew": 4}],
]

## The wire rung each store flag holds when finished, and the one a build towards it names.
## How far each store going up has come, and how many hands raise it: the storehouse has none, so it reads stalled.
const STORE_BUILD_FRACTION := 0.3
const STORE_BUILDERS := 4
const STORE_HELD := {"pit": "food_stores:storage_pit", "storehouse": "goods_stores:storehouse"}
const STORE_RUNG := {"pit": "food_stores:storage_pit", "storehouse": "goods_stores:storehouse", "granary_going": "food_stores:granary"}

## The stores: one of each, going up and finished, beside a camp of every size, on a farm, and on a hex with more icons than it shows.
## `"pit"` / `"storehouse"` are `"standing"` or `"going"`; `"granary_going"` is a granary going up over a finished pit.
const STORES := [
	[1, 21, {"pit": "standing"}],
	[3, 21, {"pit": "going"}],
	[5, 21, {"storehouse": "standing"}],
	[7, 21, {"storehouse": "going"}],
	[9, 21, {"pit": "standing", "storehouse": "standing"}],
	[11, 21, {"pit": "going", "storehouse": "going"}],
	[13, 21, {"granary_going": true, "storehouse": "standing"}],
	[1, 23, {"camp": "nomadic", "rack": true, "pit": "standing", "storehouse": "standing"}],
	[3, 23, {"camp": "camp", "rack": true, "pit": "standing", "storehouse": "going"}],
	[5, 23, {"camp": "village", "rack": true, "pit": "going", "storehouse": "standing"}],
	[7, 23, {"camp": "town", "rack": true, "pit": "standing", "storehouse": "standing", "sacred": true}],
	[9, 23, {"camp": "city", "pit": "standing", "storehouse": "standing"}],
	[11, 23, {"camp": "nomadic", "with": ["nomadic"], "rack": true, "pit": "standing", "storehouse": "standing"}],
	[1, 25, {"grow": "wild_emmer", "plant": "plant:farm", "crew": 2, "pit": "standing", "storehouse": "standing"}],
	[3, 25, {"grow": "berry_scrub", "site": true, "sacred": true, "herds": ["Wild Boar", "Red Deer"], "pit": "standing",
		"storehouse": "standing"}],
	# Beside rock and trees, which must not stand in front of a store.
	[8, 25, {"stone": 2500.0, "crew": 4, "storehouse": "standing"}],
	[10, 25, {"stone": 900.0, "pit": "standing", "storehouse": "standing"}],
	[12, 25, {"wood": 600.0, "crew": 4, "pit": "standing", "storehouse": "going"}],
	[14, 25, {"wood": 600.0, "stone": 2500.0, "stone_rung": "extraction:quarry", "storehouse": "standing"}],
	[16, 25, {"camp": "camp", "rack": true, "stone": 900.0, "pit": "standing", "storehouse": "standing"}],
	[18, 25, {"camp": "village", "rack": true, "stone": 900.0, "wood": 600.0, "pit": "standing", "storehouse": "standing"}],
]

## Hexes that bands share, on a map of their own.
const SHARED := [
	[15, 3, {"camp": "nomadic", "with": ["nomadic"]}],
	[17, 3, {"camp": "nomadic", "with": ["nomadic", "nomadic"]}],
	[19, 3, {"camp": "camp", "rack": true, "with": ["nomadic"]}],
	[21, 3, {"camp": "village", "rack": true, "with": ["camp", "nomadic", "nomadic"]}],
	[16, 5, {"camp": "nomadic", "with": ["nomadic"], "herd": "Wild Goats", "herd_rung": "animal:pastoral",
		"hunters": 2, "sacred": true}],
	[18, 5, {"camp": "town", "with": ["village"], "granary": true}],
	[20, 5, {"camp": "nomadic", "with": ["nomadic"], "wood": 600.0, "stone": 900.0, "grow": "berry_scrub",
		"site": true, "crew": 3}],
	[22, 5, {"camp": "nomadic", "with": ["nomadic", "camp"], "wonder": "great_peak"}],
]

## Cave mouths and sinkholes, on a map of their own: bare, under every camp size and with what else a hex holds.
const CAVES := [
	[27, 17, {"cave": true}],
	[29, 17, {"cave": true, "camp": "town", "granary": true}],
	[31, 17, {"cave": true, "herd": "Wild Goats", "hunters": 2}],
	[33, 17, {"cave": true, "stone": 900.0}],
	[35, 17, {"cave": true, "stone": 900.0, "crew": 4}],
	[27, 19, {"cave": true, "camp": "nomadic", "rack": true}],
	[29, 19, {"cave": true, "camp": "city", "storehouse": "standing"}],
	[31, 19, {"cave": true, "granary": true}],
	[33, 19, {"cave": true, "wood": 600.0, "crew": 3}],
	[35, 19, {"cave": true, "camp": "village", "with": ["nomadic"]}],
	[27, 21, {"sinkhole": true}],
	[29, 21, {"sinkhole": true, "camp": "town", "granary": true}],
	[31, 21, {"sinkhole": true, "herd": "Wild Goats", "hunters": 2}],
	[33, 21, {"sinkhole": true, "stone": 900.0}],
	[35, 21, {"sinkhole": true, "stone": 900.0, "crew": 4}],
	[27, 23, {"sinkhole": true, "camp": "nomadic", "rack": true}],
	[29, 23, {"sinkhole": true, "camp": "city", "storehouse": "standing"}],
	[31, 23, {"sinkhole": true, "granary": true}],
	[33, 23, {"sinkhole": true, "wood": 600.0, "crew": 3}],
	[35, 23, {"sinkhole": true, "camp": "village", "with": ["nomadic"], "stone": 900.0}],
]
const CAVE_ZOOMS := {"caves_play": 50.0, "caves_close": 130.0}

## Camps of every size with their crews at work, on a map of their own: the stone and the hands must stand in plain
## sight beside the longhouse, the storehouse, the name and the food dot. The last two hexes lie in front of a basin,
## whose birds circle over their roofs and workers.
const AT_WORK := [
	[26, 3, {"camp": "village"}],
	[28, 3, {"camp": "town"}],
	[30, 3, {"camp": "city"}],
	[26, 5, {"camp": "village", "stone": 900.0, "crew": 4, "granary": true, "storehouse": "standing"}],
	[28, 5, {"camp": "town", "stone": 900.0, "crew": 4, "granary": true, "storehouse": "standing"}],
	[30, 5, {"camp": "city", "stone": 900.0, "crew": 4, "granary": true, "storehouse": "standing"}],
	[26, 7, {"camp": "village", "wood": 600.0, "rung": "forestry:felling", "stone": 900.0, "crew": 4, "rack": true}],
	[28, 7, {"camp": "town", "wood": 600.0, "rung": "forestry:felling", "stone": 900.0, "crew": 4, "rack": true}],
	[30, 7, {"camp": "city", "wood": 600.0, "rung": "forestry:felling", "stone": 900.0, "crew": 4, "rack": true}],
	[34, 3, {"camp": "city", "with": ["town"]}],
	[36, 3, {"camp": "city", "with": ["village", "nomadic"]}],
	[32, 3, {"camp": "city", "with": ["town", "village"]}],
	[30, 9, {"wonder": "verdant_basin"}],
	[29, 9, {"camp": "village", "stone": 900.0, "crew": 4}],
	[31, 9, {"camp": "town", "stone": 900.0, "crew": 4}],
	[30, 8, {"camp": "city", "rack": true}],
]
const AT_WORK_ZOOMS := {"at_work_close": 150.0, "at_work_play": 100.0}
const BIRD_FRAMES := 6
const BIRD_FRAME_GAP := 17

## The bands that share a hex with its first one, by their place in `with`: name, and whose they are.
const OTHERS := [["Tanglebrook", RIVAL], ["Ashby", HudConst.PLAYER_FACTION_ID], ["Thornhollow", HudConst.PLAYER_FACTION_ID]]
const OTHERS_ENTITY := 1000
const TWO_BANDS := Vector2i(15, 3)
const FOUR_BANDS := Vector2i(21, 3)

## Country that is stone from edge to edge, with one crew at work in the middle of it.
const ROCKY := Rect2i(1, 10, 12, 7)
const ROCKY_CREW := Vector2i(6, 13)

## An empty hex between two wonders, for a road to cross.
const BESIDE_WONDERS := Vector2i(5, 9)

## A worked farm on the board, and enough herds beside it to leave more icons than the hex shows: the
## land draws three of them.
const CROWDED := Vector2i(7, 3)
const HERDS_ON_LAND := 3
const CROWDED_HERDS := HERDS_ON_LAND + MapView.SECONDARY_VISIBLE_CAP + 1

func _board() -> void:
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))
	_look_at(Vector2(6.0, 4.0), 74.0)
	await _shoot("living_board")
	_check_markers()
	_look_at(Vector2(6.0, 4.0), 27.0)
	await _shoot("living_board_far")
	_look_at(Vector2(3.0, 9.0), 120.0)
	await _shoot("living_board_wonders_west")
	_look_at(Vector2(9.0, 9.0), 120.0)
	await _shoot("living_board_wonders_east")
	_look_at(Vector2(2.0, 8.6), 240.0)
	await _shoot("living_board_wonders_close")
	_look_at(Vector2(6.0, 9.0), 27.0)
	await _shoot("living_board_wonders_far")
	await _shoot_rocky()
	_look_at(Vector2(9.5, 6.0), 150.0)
	await _shoot("living_board_close_right")
	_look_at(Vector2(2.5, 6.0), 150.0)
	await _shoot("living_board_close_left")
	_look_at(Vector2(2.5, 2.0), 150.0)
	await _shoot("living_board_close_top_left")
	_look_at(Vector2(8.5, 2.0), 150.0)
	await _shoot("living_board_close_top_right")
	await _check_shared()
	await _shoot_at_work()
	await _shoot_caves()
	_look_at(Vector2(6.0, 4.0), 74.0)
	_check("no label is drawn with both layers off", _map._living_marks.labels_drawn.is_empty())
	_check("and no badge", _map.source_badge_rects().is_empty())
	_check_label_steps()
	_toggle(MapToggles.LIVING_COUNTS, true)
	await _shoot("living_board_counts")
	_check_badges("up close")
	_check_counts("with no names")
	_toggle(MapToggles.LIVING_NAMES, true)
	await _shoot("living_board_names")
	_check_counts("with names")
	_look_at(Vector2(6.0, 4.0), 48.0)
	await _shoot("living_board_names_small")
	_check_counts("at a common playing zoom")
	_toggle(MapToggles.LIVING_NAMES, false)
	await _shoot("living_board_counts_small")
	_check_badges("at a common playing zoom")
	_check_counts("with no names, at a common playing zoom")
	_look_at(Vector2(6.0, 4.0), MapView.ICON_MIN_DETAIL_RADIUS * 1.25)
	await _shoot("living_board_counts_far")
	_check_counts("far out", 1.8)   # a hex this small is shorter than a name, a badge and a count
	_look_at(Vector2(6.0, 4.0), 74.0)
	_map.selected_unit_id = _band_at(Vector2i(5, 5))
	await _shoot("living_board_selected")
	_check_counts("with their band selected")
	_map.selected_unit_id = -1
	await _check_still()
	_look_at(Vector2(6.0, 4.0), 74.0)
	await _check_fog()
	await _check_hidden_chip()
	await _check_stores()
	await _check_parties()
	await _check_icons_return()

func _shoot_rocky() -> void:
	var snap := _board_snapshot()
	(snap["populations"][2]["labor_assignments"] as Array).append({"kind": "extract", "material": "stone",
		"workers": 4, "target_x": ROCKY_CREW.x, "target_y": ROCKY_CREW.y})
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	_look_at(Vector2(6.0, 13.0), 60.0)
	for i in COST_FRAMES:
		await get_tree().process_frame   # the crew and its rock come up over a second or so
	await _shoot("living_board_rocky")
	_look_at(Vector2(6.0, 13.0), 31.0)
	await _settle()
	await _shoot("living_board_rocky_far")
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

func _toggle(key: String, on: bool) -> void:
	ClientSettings.map_toggles[key] = on   # never the setter: it writes the player's own file
	_map.queue_redraw()

## Bands on one hex: a camp and a name each, the selected one in front.
func _check_shared() -> void:
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot(SHARED)))
	_look_at(Vector2(18.5, 4.0), 150.0)
	for i in COST_FRAMES:
		await get_tree().process_frame   # the camps come up over a second or so
	await _shoot("living_shared_close")
	_look_at(Vector2(18.5, 4.0), 88.0)
	await _shoot("living_shared")
	var other := _other_at(TWO_BANDS, 0)
	_check("both bands have a camp", _map.living_land_shared_camps(TWO_BANDS).size() == 2)
	_check("and a name", _named(_band_at(TWO_BANDS)) and _named(other))
	_check("the first is in front until another is selected", _front_at(TWO_BANDS) == _band_at(TWO_BANDS))
	var last := _other_at(FOUR_BANDS, 2)
	_check("a fourth band waits its turn", not _map.living_land_draws_camp(FOUR_BANDS, last))
	_map.selected_unit_id = other
	_map.queue_redraw()
	await _shoot("living_shared_selected")
	_check("the selected band is in front", _front_at(TWO_BANDS) == other)
	_map.selected_unit_id = last
	_map.queue_redraw()
	await _settle()
	_check("a fourth band selected gets a camp, in front, with its name",
		_front_at(FOUR_BANDS) == last and _named(last))
	_map.selected_unit_id = -1
	_look_at(Vector2(18.5, 4.0), 48.0)
	await _shoot("living_shared_small")
	_check("at a common playing zoom both are still named", _named(_band_at(TWO_BANDS)) and _named(other))
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))
	_look_at(Vector2(6.0, 4.0), 74.0)
	for i in COST_FRAMES:
		await get_tree().process_frame   # and the board comes up again

func _shoot_at_work() -> void:
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot(AT_WORK)))
	for i in COST_FRAMES:
		await get_tree().process_frame   # the camps come up over a second or so
	for title in AT_WORK_ZOOMS:
		for row in [Vector2(28.0, 3.0), Vector2(28.0, 5.0), Vector2(28.0, 7.0)]:
			_look_at(row, AT_WORK_ZOOMS[title])
			await _shoot("living_%s_row%d" % [title, int(row.y)])
	_look_at(Vector2(35.0, 3.0), AT_WORK_ZOOMS["at_work_close"])
	await _shoot("living_at_work_shared")
	_look_at(Vector2(33.0, 3.0), AT_WORK_ZOOMS["at_work_close"])
	await _shoot("living_at_work_shared_mixed")
	# A basin's birds over the roofs and workers of the hexes in front of it, a few frames round one circle.
	_look_at(Vector2(30.5, 9.0), AT_WORK_ZOOMS["at_work_close"])
	for n in BIRD_FRAMES:
		for i in BIRD_FRAME_GAP:
			await get_tree().process_frame
		await _shoot("living_birds_%d" % n)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))
	for i in COST_FRAMES:
		await get_tree().process_frame

func _shoot_caves() -> void:
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot(CAVES)))
	_look_at(Vector2(31.0, 18.0), CAVE_ZOOMS["caves_play"])
	for i in COST_FRAMES:
		await get_tree().process_frame   # the camps come up over a second or so
	await _shoot("living_caves_play")
	_look_at(Vector2(29.0, 18.0), CAVE_ZOOMS["caves_close"])
	await _shoot_grown("living_caves_close_west")
	_look_at(Vector2(33.0, 18.0), CAVE_ZOOMS["caves_close"])
	await _shoot_grown("living_caves_close_east")
	_look_at(Vector2(31.0, 22.0), CAVE_ZOOMS["caves_play"])
	await _shoot_grown("living_pits_play")
	_look_at(Vector2(29.0, 22.0), CAVE_ZOOMS["caves_close"])
	await _shoot_grown("living_pits_close_west")
	_look_at(Vector2(33.0, 22.0), CAVE_ZOOMS["caves_close"])
	await _shoot_grown("living_pits_close_east")
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))
	for i in COST_FRAMES:
		await get_tree().process_frame

func _other_at(tile: Vector2i, place: int) -> int:
	return OTHERS_ENTITY + tile.x * 10 + place

func _front_at(tile: Vector2i) -> int:
	return int(_map.living_land_shared_camps(tile)[0]["entity"])

func _named(entity: int) -> bool:
	return _map._band_markers.shared_camp_names().has(entity)

## An icon is gone exactly where its subject stands on the land.
func _check_markers() -> void:
	_check("the living land is on screen", _map._living_land.active())
	_check("the road beside the wonders is drawn over their ground",
		_map._living_land._engine.covered()[BESIDE_WONDERS.y * COLS + BESIDE_WONDERS.x] != 0)
	for entry in BOARD:
		var tile := Vector2i(entry[0], entry[1])
		var here: Dictionary = entry[2]
		if here.has("grow"):
			var key := _map.secondary_food_key(tile.x, tile.y)
			_check("plants at %s are drawn, not iconed" % tile, _on_land(key))
		for material in ["wood", "stone"]:
			if here.has(material) and here.has("crew"):
				_check("%s at %s is drawn, not iconed" % [material, tile],
					_on_land(_map.secondary_working_key(tile.x, tile.y, material)))
		if here.has("sacred") or here.has("monument"):
			_check("the sacred place at %s is drawn, not iconed" % tile,
				_on_land(_map.secondary_belief_key(tile.x, tile.y)))
		if here.has("wonder"):
			var key := _map.secondary_wonder_key(tile.x, tile.y, here["wonder"])
			_check("the %s at %s is drawn, not iconed" % [here["wonder"], tile],
				_on_land(key) and _map.secondary_slot_of(key) < 0)
		if here.has("camp"):
			_check("the %s at %s is drawn" % [here["camp"], tile],
				_map.living_land_draws_camp(tile, _band_at(tile)))
	var shown := 0
	for herd in _map.herds:
		var key: String = _map.secondary_herd_key(String(herd["id"]))
		shown += 1 if _on_land(key) else 0
		_check("%s has one of the two" % herd["id"], _on_land(key) != (_map.secondary_slot_of(key) >= 0))
	_check("only the fourth herd on a hex keeps its icon (%d of %d drawn)" % [shown, _map.herds.size()],
		shown == _map.herds.size() - 1)
	var tended := _map.crew_on_land(_map.secondary_food_key(2, 3))
	_check("a step being built keeps its badge, on the plants", bool(tended["badged"]))
	_check("a neighbour's field and pen are marked as theirs",
		_map._living_land.foreign_land().size() == 2 * LivingLandLayer.FOREIGN_STRIDE)
	_check_one_edge_per_people()

## A field the land draws and the warn-off section also names wears one edge, not two.
func _check_one_edge_per_people() -> void:
	var land: PackedInt32Array = _map._living_land.foreign_land()
	if land.size() < LivingLandLayer.FOREIGN_STRIDE:
		return
	var overlays := _map._band_overlays
	overlays._people_on_tiles.clear()
	overlays.set_foreign_workings([{"x": land[0], "y": land[1], "faction": land[2]}])
	overlays._note_foreign_workings(_map.last_hex_radius, _map.last_origin)
	overlays._note_foreign_land(_map.last_hex_radius, _map.last_origin)
	overlays.set_foreign_workings([])
	var noted: Dictionary = overlays._people_on_tiles
	_check("a field two sources name wears one edge",
		noted.size() == 2 and noted[Vector2i(land[0], land[1])]["factions"].keys() == [land[2]])

## The board opens on counts alone, and three presses of N come back round to them.
func _check_label_steps() -> void:
	var at := [MapToggles.default_for(MapToggles.LIVING_COUNTS), MapToggles.default_for(MapToggles.LIVING_NAMES)]
	var seen := [at]
	for i in 3:
		var next := MapToggles.next_labels(at[0], at[1])
		at = [next[MapToggles.LIVING_COUNTS], next[MapToggles.LIVING_NAMES]]
		seen.append(at)
	_check("N steps counts, counts and names, neither, counts: %s" % [seen],
		seen == [[true, false], [true, true], [false, false], [true, false]])

## Every worked source on the land says how many people are on it.
func _check_counts(when: String, reach: float = 1.0) -> void:
	var worked := 0
	var bare := []
	for badge in _map._band_overlays._deferred_source_badges:
		var key := String(badge["key"])
		if int(badge["crew"]) <= 0 or not _on_land(key):
			continue
		worked += 1
		var label: Dictionary = _map._living_marks.labels_drawn.get(key, {})
		if int(label.get("crew", 0)) != int(badge["crew"]) and not bool(_map.crew_on_land(key)["badged"]):
			bare.append(key)
	var covered := []
	var strayed := []
	var tags: Array = _map.source_badge_rects()
	for key in _map._living_marks.labels_drawn:
		var label: Dictionary = _map._living_marks.labels_drawn[key]
		var box: Rect2 = label["box"]
		if tags.any(func(tag: Rect2) -> bool: return tag.intersects(box)):
			covered.append(key)
		var hex := _map._hex_center_wrapped(label["tile"].x, label["tile"].y, _map.last_hex_radius, _map.last_origin)
		if absf(box.get_center().y - hex.y) > _map.last_hex_radius * reach:
			strayed.append("%s by %.2f" % [key, absf(box.get_center().y - hex.y) / _map.last_hex_radius])
	_check("no label is under a tag %s, %s" % [when, covered], covered.is_empty())
	_check("every label is on its own hex %s, %s" % [when, strayed], strayed.is_empty())
	_check("all %d worked sources show their count %s, missing %s" % [worked, when, bare],
		worked > 0 and bare.is_empty())

## A badge says how a build is going, and never on top of the name of the band that is building.
func _check_badges(when: String) -> void:
	var over := []
	for badge in _map.source_badge_rects():
		if _map.nameplates().any(func(plate: Rect2) -> bool: return plate.intersects(badge)):
			over.append(badge)
	_check("%d badges are clear of every band's name %s, %s" % [_map.source_badge_rects().size(), when, over],
		_map.source_badge_rects().size() >= 4 and over.is_empty())
	var whole := BandOverlayRenderer.pill_edge(Rect2(0, 0, 40, 10), 1.0)
	var half := BandOverlayRenderer.pill_edge(Rect2(0, 0, 40, 10), 0.5)
	_check("a build half done has filled half the edge", whole[0].is_equal_approx(whole[-1])
		and half[-1].is_equal_approx(Vector2(20, 10)) and BandOverlayRenderer.pill_edge(Rect2(0, 0, 40, 10), 0.0).is_empty())

func _on_land(key: String) -> bool:
	return _map.living_anchor(key) != LivingLandLayer.NO_ANCHOR and _map.secondary_slot_of(key) < 0

func _band_at(tile: Vector2i) -> int:
	return BAND + tile.x

## Movement off, then a turn: what is new has no icon, so it must already be standing there.
func _check_still() -> void:
	_toggle(MapToggles.LIVING_MOTION, false)
	var snap := _board_snapshot()
	var pos := Vector2i(6, 6)
	for band in snap["populations"]:
		if int(band["entity"]) == _band_at(Vector2i(7, 5)):
			band["current_x"] = pos.x
			band["current_y"] = pos.y
	_look_at(Vector2(6.0, 4.0), 20.0)
	await _settle()
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	await _settle()
	_look_at(Vector2(6.0, 4.0), 74.0)
	await _shoot("living_board_still")
	var drawn: int = _map._living_land._engine.counts().y
	_toggle(MapToggles.LIVING_MOTION, true)
	for i in COST_FRAMES:
		await get_tree().process_frame
	# The still map has everything the moving one has but the people hauling between hexes.
	var moving: int = _map._living_land._engine.counts().y
	_check("a turn taken with Movement off is all there (%d of %d)" % [drawn, moving], drawn > moving * 0.9)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

func _check_fog() -> void:
	const HALF := 0.5
	var snap := _board_snapshot()
	var raster := PackedFloat32Array()
	for row in ROWS:
		for col in COLS:
			raster.append(1.0 if col < 7 else HALF if col < 11 else 0.0)
	snap["overlays"]["channels"]["visibility"] = {"raw": raster, "normalized": raster, "label": "Visibility"}
	_map.set_fow_enabled(true)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	await _shoot("living_board_fog")
	_check("our own field stays in the mist", _map.living_anchor(_map.secondary_food_key(8, 3)) != LivingLandLayer.NO_ANCHOR)
	_check("a neighbour's does not", _map.living_anchor(_map.secondary_food_key(10, 3)) == LivingLandLayer.NO_ANCHOR)
	_check("nothing shows on unknown ground", _map.living_anchor(_map.secondary_food_key(11, 5)) == LivingLandLayer.NO_ANCHOR)
	_map.set_fow_enabled(false)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

## The `+N` chip reports what it hides, never a source in plain sight on the land.
func _check_hidden_chip() -> void:
	var snap := _board_snapshot()
	for i in CROWDED_HERDS:
		snap["herds"].append({"id": "herd_crowd_%d" % i, "label": "Red Deer", "species": "Red Deer",
			"x": CROWDED.x, "y": CROWDED.y, "biomass": 3000.0, "body_mass": 60.0,
			"carrying_capacity": 3000.0, "current_rung": "animal:wild", "has_owner": false})
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	await _shoot("living_board_crowded")
	_check("the crowded hex has a +N chip", _map._secondary_markers.overflow_at(CROWDED) > 0)
	_check("its farm is in plain sight", _on_land(_map.secondary_food_key(CROWDED.x, CROWDED.y)))
	var hidden: Dictionary = _map._band_overlays.hidden_source_state().get(CROWDED, {})
	_check("so the chip does not report it, %s" % [hidden], hidden.is_empty())
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

const STORE_FAR_TILE := Vector2i(13, 21)
const STORE_OVER_CAP := Vector2i(3, 25)
const STORE_FIRST_REMEMBERED := 2
const STORE_FIRST_UNKNOWN := 8
const STORE_ZOOM := 120.0

func _store_branch(store: String) -> String:
	return "goods_stores" if store == "storehouse" else "food_stores"

## Where the land draws each store, what its icon does when the land is off, and what happens in the mist.
func _check_stores() -> void:
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot(STORES)))
	for i in COST_FRAMES:
		await get_tree().process_frame
	_look_at(Vector2(7.0, 21.0), STORE_ZOOM)
	await _shoot_grown("living_stores_bare")
	_look_at(Vector2(6.0, 23.0), STORE_ZOOM)
	await _shoot_grown("living_stores_camps")
	_look_at(Vector2(2.0, 25.0), STORE_ZOOM)
	await _shoot_grown("living_stores_farm")
	_look_at(Vector2(14.0, 24.0), STORE_ZOOM)
	await _shoot_grown("living_stores_rock")
	var drawn_on_land := true
	var drawn_names := []
	for entry in STORES:
		for store in ["pit", "storehouse"]:
			if (entry[2] as Dictionary).has(store):
				var key := _map.secondary_store_key(entry[0], entry[1], _store_branch(store))
				drawn_on_land = drawn_on_land and _on_land(key)
				drawn_names.append("%s@%d,%d" % [store, entry[0], entry[1]])
	_check("the land draws every pit and storehouse, standing or going up (%d)" % drawn_names.size(), drawn_on_land)
	_check("a granary going up on a pit is one store on the land", _on_land(_map.secondary_store_key(13, 21, "food_stores")))
	_check("…and its frame is the only thing the food branch draws there",
		_map._living_land.store_places().filter(func(p): return p["tile"] == STORE_FAR_TILE and p["branch"] == "food_stores").size() == 1)
	var names := _map._living_land._marks.filter(func(m): return String(m["kind"]) == LivingLandLayer.KIND_STORE).map(
		func(m): return HudStorageVocab.store_name_of(String(m["store"])))
	_check("each store is named `Storage pit`, `Granary` or `Storehouse` (%s)" % [names],
		names.has("Storage pit") and names.has("Granary") and names.has("Storehouse"))
	# THE ICONS, with the land off: every store has its place in the ring, standing or going up, last in order.
	_toggle(MapToggles.LIVING_LAND, false)
	_look_at(Vector2(7.0, 21.0), STORE_ZOOM)
	await _shoot_grown("icons_stores_bare")
	_look_at(Vector2(6.0, 23.0), STORE_ZOOM)
	await _shoot_grown("icons_stores_camps")
	_look_at(Vector2(2.0, 25.0), STORE_ZOOM)
	await _shoot_grown("icons_stores_farm")
	var iconed := true
	for entry in STORES:
		for store in ["pit", "storehouse"]:
			if (entry[2] as Dictionary).has(store) and Vector2i(entry[0], entry[1]) != STORE_OVER_CAP:
				iconed = iconed and _map.secondary_slot_of(_map.secondary_store_key(entry[0], entry[1], _store_branch(store))) >= 0
	_check("with the land off every store has an icon slot, standing or going up", iconed)
	_check("a hex's pit and storehouse take two different slots",
		_map.secondary_slot_of(_map.secondary_store_key(9, 21, "food_stores")) != _map.secondary_slot_of(_map.secondary_store_key(9, 21, "goods_stores")))
	_check("the sacred site on a hex keeps slot 0, the stores come after it",
		_map.secondary_slot_of(_map.secondary_belief_key(7, 23)) == 0
		and _map.secondary_slot_of(_map.secondary_store_key(7, 23, "food_stores")) > 0)
	_look_at(Vector2(3.0, 25.0), STORE_ZOOM)
	await _shoot_grown("icons_stores_over_the_cap")
	_check("on a hex over the cap the stores fall into the chip",
		_map._secondary_markers.overflow_at(STORE_OVER_CAP) > 0)
	_toggle(MapToggles.LIVING_LAND, true)
	# THE MIST: a store stays on remembered ground, in both views, and never shows on ground nobody has seen.
	var raster := PackedFloat32Array()
	for row in ROWS:
		for col in COLS:
			raster.append(1.0 if col < STORE_FIRST_REMEMBERED else 0.5 if col < STORE_FIRST_UNKNOWN else 0.0)
	var snap := _board_snapshot(STORES)
	snap["overlays"]["channels"]["visibility"] = {"raw": raster, "normalized": raster, "label": "Visibility"}
	_map.set_fow_enabled(true)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	_look_at(Vector2(7.0, 21.0), STORE_ZOOM)
	await _shoot_grown("living_stores_fog")
	_check("a store on remembered ground stays, in the mist", _on_land(_map.secondary_store_key(3, 21, "food_stores"))
		and _on_land(_map.secondary_store_key(5, 21, "goods_stores")))
	_check("one on ground nobody has seen does not show", not _on_land(_map.secondary_store_key(9, 21, "food_stores"))
		and not _on_land(_map.secondary_store_key(9, 21, "goods_stores")))
	_toggle(MapToggles.LIVING_LAND, false)
	await _settle()
	_check("with the land off, remembered ground keeps its icon and unseen ground has none",
		_map.secondary_slot_of(_map.secondary_store_key(5, 21, "goods_stores")) >= 0
		and _map.secondary_slot_of(_map.secondary_store_key(9, 21, "goods_stores")) < 0)
	_toggle(MapToggles.LIVING_LAND, true)
	_map.set_fow_enabled(false)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

## A travelling party is people on the land, and its disc comes back where the people cannot be told apart.
const PARTY_ID := 9000
const PARTY_OPEN := Vector2i(6, 19)           # plain open ground
const PARTY_OPEN_GOAL := Vector2i(7, 19)
const PARTY_CAMP := Vector2i(3, 5)            # a camp is drawn here
const PARTY_CAMP_GOAL := Vector2i(4, 5)
const PARTY_ENVOY_WAITS := Vector2i(5, 5)
const PARTY_TRADE := Vector2i(9, 19)
const PARTY_TRADE_GOAL := Vector2i(10, 19)
const PARTY_PAIR := Vector2i(12, 19)
const PARTY_FOREIGN := Vector2i(14, 19)
const PARTY_FOREIGN_GOAL := Vector2i(15, 19)
const PARTY_TRADE_SIZE := 6
const PARTY_ENVOY_SIZE := 1
const PARTY_ZOOM := 120.0
const PARTY_FAR_ZOOM := 20.0   # the view stops short of it
const PARTY_BELOW := 0.9

func _party(offset: int, tile: Vector2i, goal: Vector2i, size: int, mission: String, faction: int) -> Dictionary:
	var row := {"entity": PARTY_ID + offset, "band_id": PARTY_ID + offset, "name": "Party %d" % offset,
		"faction": faction, "current_x": tile.x, "current_y": tile.y, "size": size,
		"is_expedition": true, "expedition_mission": mission, "expedition_phase": "outbound",
		"labor_assignments": []}
	if goal != tile:
		row["is_traveling"] = true
		row["travel_target_x"] = goal.x
		row["travel_target_y"] = goal.y
	return row

func _party_soldiers(id: int, tile: Vector2i) -> Dictionary:
	return {"id": id, "name": "Guard %d" % id, "kind": "unit", "parent": 0, "x": tile.x, "y": tile.y,
		"warriors": PARTY_TRADE_SIZE, "level": 0, "status": HudArmyVocab.STATUS_MARCHING, "home_band": 0,
		"has_home_band": false, "station_band": 0, "has_station": false, "walking_to": 0, "walk_turns_left": 0,
		"battle": 0, "in_supply": true, "target_band": 0, "target_unit": 0}

## The parties come up over half a second or so, so let them walk in first.
func _shoot_party(title: String) -> void:
	for i in COST_FRAMES:
		await get_tree().process_frame
	await _shoot(title)

func _drawn(offset: int, tile: Vector2i) -> bool:
	return _map.living_land_draws_party(tile, PARTY_ID + offset)

func _check_parties() -> void:
	_check("the layer draws parties from the zoom the name pill appears at",
		is_equal_approx(_map._living_land._engine.party_from(), MapView.BAND_NAME_PILL_MIN_RADIUS))
	var snap := _board_snapshot()
	var rows: Array = snap["populations"]
	rows.append(_party(1, PARTY_OPEN, PARTY_OPEN_GOAL, PARTY_ENVOY_SIZE, "envoy", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(2, PARTY_CAMP, PARTY_CAMP_GOAL, PARTY_ENVOY_SIZE, "envoy", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(3, PARTY_ENVOY_WAITS, PARTY_ENVOY_WAITS, PARTY_ENVOY_SIZE, "envoy", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(4, PARTY_TRADE, PARTY_TRADE_GOAL, PARTY_TRADE_SIZE, "trade", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(5, PARTY_PAIR, PARTY_PAIR + Vector2i.RIGHT, PARTY_ENVOY_SIZE, "trade", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(6, PARTY_PAIR, PARTY_PAIR + Vector2i.RIGHT, PARTY_ENVOY_SIZE, "envoy", HudConst.PLAYER_FACTION_ID))
	rows.append(_party(7, PARTY_FOREIGN, PARTY_FOREIGN_GOAL, PARTY_ENVOY_SIZE, "envoy", RIVAL))
	_map.display_snapshot(RUNG_FX.stamp_snapshot(snap))
	_look_at(Vector2(PARTY_OPEN.x, PARTY_OPEN.y), PARTY_ZOOM)
	await _shoot_party("living_party_open")
	_check("an envoy crossing open land is people", _drawn(1, PARTY_OPEN))
	_check("a trade party of six is people", _drawn(4, PARTY_TRADE))
	_check("two parties on one hex are both people", _drawn(5, PARTY_PAIR) and _drawn(6, PARTY_PAIR))
	_check("a party that is not the player's is people too", _drawn(7, PARTY_FOREIGN))
	_look_at(Vector2(PARTY_TRADE.x, PARTY_TRADE.y), PARTY_ZOOM)
	await _shoot_party("living_party_trade")
	_look_at(Vector2(PARTY_PAIR.x, PARTY_PAIR.y), PARTY_ZOOM)
	await _shoot_party("living_party_pair")
	_look_at(Vector2(PARTY_FOREIGN.x, PARTY_FOREIGN.y), PARTY_ZOOM)
	await _shoot_party("living_party_foreign")
	_look_at(Vector2(PARTY_CAMP.x, PARTY_CAMP.y), PARTY_ZOOM)
	await _shoot_party("living_party_over_camp")
	_check("an envoy over a camp is people", _drawn(2, PARTY_CAMP))
	# Soldiers on the same hexes: over the camp the hex is a deck, on open land one army stands beside the envoy.
	_map.set_army_units([_party_soldiers(1, PARTY_CAMP), _party_soldiers(2, PARTY_OPEN)])
	await _shoot_party("living_party_deck")
	_check("the camp and the army are a deck", _map.tile_has_deck(PARTY_CAMP))
	_check("an envoy on a deck's hex is still people", _drawn(2, PARTY_CAMP))
	_check("and is not its camp card", int(_map.camp_on_tile(PARTY_CAMP).get("entity", -1)) != PARTY_ID + 2)
	_check("an envoy beside an army on open land is people and not a card",
		_drawn(1, PARTY_OPEN) and not _map.tile_has_deck(PARTY_OPEN))
	_map.set_army_units([])
	_look_at(Vector2(PARTY_ENVOY_WAITS.x, PARTY_ENVOY_WAITS.y), PARTY_ZOOM)
	await _shoot_party("living_party_waiting")
	_check("an envoy waiting in a camp is people", _drawn(3, PARTY_ENVOY_WAITS))
	_look_at(Vector2(PARTY_OPEN.x, PARTY_OPEN.y), PARTY_FAR_ZOOM)
	await _shoot("living_party_far")
	_check("the view cannot go out past where the icon gives way, so the gate is asked at a smaller hex",
		_map.last_hex_radius > MapView.BAND_NAME_PILL_MIN_RADIUS)
	var shown_radius := _map.last_hex_radius
	_map.last_hex_radius = MapView.BAND_NAME_PILL_MIN_RADIUS * PARTY_BELOW
	_check("below that hex size the disc is back", not _drawn(1, PARTY_OPEN) and not _drawn(4, PARTY_TRADE))
	_map.last_hex_radius = shown_radius
	_check("and at the size it was drawn at the people are back", _drawn(1, PARTY_OPEN))
	_look_at(Vector2(PARTY_OPEN.x, PARTY_OPEN.y), PARTY_ZOOM)
	_toggle(MapToggles.LIVING_LAND, false)
	await _shoot("living_party_off")
	_check("with the layer off the disc is back", not _drawn(1, PARTY_OPEN) and not _drawn(4, PARTY_TRADE))
	_toggle(MapToggles.LIVING_LAND, true)
	_map.display_snapshot(RUNG_FX.stamp_snapshot(_board_snapshot()))

func _check_icons_return() -> void:
	var key := _map.secondary_food_key(1, 3)
	_toggle(MapToggles.LIVING_LAND, false)
	await _shoot("living_board_off")
	var sacred := _map.secondary_belief_key(12, 1)
	_check("turned off, the sacred site's icon is back", _map.secondary_slot_of(sacred) == 0)
	for tile: Vector2i in [Vector2i(1, 9), Vector2i(4, 9)]:
		_check("turned off, the peak at %s has its icon back" % tile,
			_map.secondary_slot_of(_map.secondary_wonder_key(tile.x, tile.y, "great_peak")) == 0)
	_check("turned off, the icons are back", _map.secondary_slot_of(key) >= 0 and not _map._living_land.active())
	_toggle(MapToggles.LIVING_LAND, true)
	_map.set_overlay_channel(CHANNEL)
	await _settle()
	_check("a colour channel brings the icons back", _map.secondary_slot_of(key) >= 0)
	_map.set_overlay_channel("")
	await _settle()
	_check("and the land returns after it", _map.secondary_slot_of(key) < 0)

func _board_snapshot(board: Array = BOARD) -> Dictionary:
	var terrain := PackedInt32Array()
	for row in ROWS:
		for col in COLS:
			terrain.append(BADLANDS if ROCKY.has_point(Vector2i(col, row)) else TAIGA if col == 4 and row < 3 else HILLS if row < 2 else PLAINS)
	var heat := PackedFloat32Array()
	heat.resize(terrain.size())
	var patches := []
	var deposits := []
	var herds := []
	var sites := []
	var bands := []
	var others := []
	var work := []
	var sacred := []
	var improvements := []
	var wonders := []
	for row in range(ROCKY.position.y, ROCKY.end.y):
		for col in range(ROCKY.position.x, ROCKY.end.x):
			deposits.append({"tile_x": col, "tile_y": row, "material": "stone", "capacity": 2200.0, "stock": 2200.0,
				"rung": "extraction:gathering"})
	for entry in board:
		var at := {"x": entry[0], "y": entry[1]}
		var here: Dictionary = entry[2]
		var crew := int(here.get("crew", 0))
		var owned := {"has_owner": true, "owner": int(here.get("owner", HudConst.PLAYER_FACTION_ID))}
		if here.has("sea"):
			terrain[at["y"] * COLS + at["x"]] = SEA
		if here.has("cave"):
			terrain[at["y"] * COLS + at["x"]] = CAVERN
		if here.has("sinkhole"):
			terrain[at["y"] * COLS + at["x"]] = SINKHOLE
		if here.has("grow"):
			var rung := String(here.get("plant", "plant:wild"))
			var kept := rung != "plant:wild"
			patches.append(at.merged({"biomass": 100.0 * float(here.get("fill", 1.0)), "carrying_capacity": 100.0,
				"tile_capacity": 100.0, "current_rung": rung,
				"committed_species": here["grow"] if kept else "",
				"is_cultivated": kept, "is_field": rung == "plant:farm",
				"cultivation_progress": 1.0 if kept else float(here.get("building", 0.0)),
				"builders_staffed": 2 if here.has("building") else 0,
				"build_turns_remaining": SourceForecast.BUILD_TURNS_ROTS if here.has("stalled") else 5, "builders_kitted": 2, "builders_cap": 2,
				"composition": [{"species": here["grow"], "display_name": String(here["grow"]).capitalize()},
					{"species": "wild_tubers", "display_name": "Wild Tubers"}]}).merged(
						owned if kept else {"has_owner": false}))
			if crew > 0:
				work.append({"kind": "forage", "workers": crew, "target_x": at["x"], "target_y": at["y"],
					"improvement": "cultivate" if here.has("building") else ""})
		if here.has("sacred"):
			sacred.append(at)
		if here.has("wonder"):
			wonders.append(at.merged({"site_id": here["wonder"], "glyph": "",
				"display_name": String(here["wonder"]).capitalize()}))
		if here.has("monument"):
			improvements.append({"tile_x": at["x"], "tile_y": at["y"], "branch": "belief",
				"current_rung": "belief:monument"})
		if here.has("granary"):
			improvements.append({"tile_x": at["x"], "tile_y": at["y"], "branch": "food_stores",
				"current_rung": "food_stores:granary"})
		# THE OTHER STORES, in the shape the sim publishes them: a held rung, or the branch's root with a build declared towards a rung.
		for store in ["pit", "storehouse", "granary_going"]:
			if not here.has(store):
				continue
			var food: bool = store != "storehouse"
			var state: Variant = here[store]
			var held: String = STORE_HELD.get(store, "") if state is String and state == "standing" else ""
			var going_to: String = STORE_RUNG[store]
			var row := {"tile_x": at["x"], "tile_y": at["y"], "branch": "food_stores" if food else "goods_stores",
				"current_rung": held if held != "" else ("food_stores:unstored" if food else "goods_stores:unhoused"),
				"is_queued": held == "", "build_destination_rung": going_to if held == "" else "", "build_fraction": 0.0 if held != "" else STORE_BUILD_FRACTION,
				"builders_staffed": STORE_BUILDERS if store != "storehouse" else 0}
			if store == "granary_going":
				row["current_rung"] = "food_stores:storage_pit"   # a granary going up over a finished pit
				row["is_queued"] = true
				row["build_destination_rung"] = going_to
			improvements.append(row)
		if here.has("site"):
			sites.append(at.merged({"module": "berry_patch", "kind": "forage", "terrain_id": PLAINS}))
		for material in ["wood", "stone"]:
			if not here.has(material):
				continue
			var gathering := "forestry:deadfall" if material == "wood" else "extraction:gathering"
			var rung := String(here.get("stone_rung" if material == "stone" and here.has("wood") else "rung", gathering))
			deposits.append({"tile_x": at["x"], "tile_y": at["y"], "material": material,
				"capacity": here[material], "stock": here[material] * float(here.get("left", 1.0)), "rung": rung})
			if crew > 0:
				work.append({"kind": "extract", "material": material, "workers": crew,
					"target_x": at["x"], "target_y": at["y"]})
		var names: Array = here.get("herds", [here["herd"]] if here.has("herd") else [])
		for label in names:
			var id := "herd_%s_%d_%d" % [String(label).to_snake_case(), at["x"], at["y"]]
			var rung := String(here.get("herd_rung", "animal:wild"))
			herds.append(at.merged({"id": id, "label": label, "species": label, "biomass": 3000.0,
				"body_mass": 60.0, "carrying_capacity": 3000.0, "current_rung": rung, "huntable": true,
				"pen_radius": int(here.get("pen", 0)), "pen_fed_fraction": 1.0,
				"domestication": 0.0 if rung == "animal:wild" else 1.0, "corralled": rung == "animal:pen"}).merged(
					owned if rung != "animal:wild" else {"has_owner": false}))
			if here.has("hunters"):
				work.append({"kind": "hunt", "workers": here["hunters"], "fauna_id": id,
					"target_x": at["x"], "target_y": at["y"]})
		if here.has("camp"):
			var tile := Vector2i(at["x"], at["y"])
			bands.append({"entity": _band_at(tile), "name": String(here["camp"]).capitalize(),
				"faction": HudConst.PLAYER_FACTION_ID, "current_x": tile.x, "current_y": tile.y, "size": 40,
				"settlement_stage_id": here["camp"], "settlement_stage_icon": "🛖",
				"band_improvements": [{"branch": "camp_stores",
					"current_rung": "camp_stores:drying_rack" if here.has("rack") else ""}],
				"turns_of_food": 12.0, "labor_assignments": []})
			for place in Array(here.get("with", [])).size():
				others.append((bands[-1] as Dictionary).merged({"entity": _other_at(tile, place),
					"name": OTHERS[place][0], "faction": OTHERS[place][1], "band_improvements": [],
					"settlement_stage_id": here["with"][place]}, true))
	bands[2]["labor_assignments"] = work
	bands.append_array(others)
	for i in sacred.size():
		bands[i].merge({"has_belief_anchor": true, "belief_anchor_x": sacred[i]["x"], "belief_anchor_y": sacred[i]["y"]})
	return {"grid": {"width": COLS, "height": ROWS, "wrap_horizontal": false},
		"overlays": {"terrain": terrain, "channels": {CHANNEL: {"raw": heat, "normalized": heat, "label": "Test"}}}, "populations": bands, "herds": herds, "forage_patches": patches,
		"deposits": deposits, "tile_improvements": improvements,
		"discovered_sites": [{"faction": HudConst.PLAYER_FACTION_ID, "sites": wonders}], "food_modules": sites, "routes": _road()}

## A road straight through the farms, and one passing between two wonders: neither may be swallowed.
func _road() -> Array:
	var road := []
	for col in range(1, 12):
		road.append({"tile_x": col, "tile_y": 3, "rung": "route:dirt_road", "build_fraction": 1.0})
	for row in range(BESIDE_WONDERS.y - 1, BESIDE_WONDERS.y + 2):
		road.append({"tile_x": BESIDE_WONDERS.x, "tile_y": row, "rung": "route:dirt_road", "build_fraction": 1.0})
	return road
