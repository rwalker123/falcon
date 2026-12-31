extends RefCounted

## **LOGISTICS L3 -- GOODS LEFT IN THE OPEN, AND THE STOREHOUSE THAT STOPS IT** (#1077, piece 1: what the player reads).
##
## One chapter of the `ui_preview` walk, appended LAST so no earlier frame moves. Frames: the Stores tab at a full
## roster (wide and narrow), the storehouse pick banner, the long-move banner with both parts, the Work tab's
## storehouse row (kept, falling in) and the tile card for an abandoned store, a tribe's store and a full storehouse.
## Every command line a press sends is composed through the real `Main` builders elsewhere; this chapter judges words,
## colours and what a REAL press arms.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"

const EXPECTED_CHECKPOINTS := 97

var h

const NBSP := "\u00a0"
const BAND_ID := 9301
const OTHER_BAND_ID := 9302
const TILE_X := 33
const TILE_Y := 9
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const STORE_BRANCH := "goods_stores"
const PIT_BRANCH := "food_stores"
const STORAGE := "storage"
## Pixel tolerance when a drawn colour is read back off the frame.
const COLOUR_TOLERANCE := 0.08
## Where the narrowest-column search starts (the side-dock screenshot in Ray's playtest note was about this wide).
const STRESS_WIDTH := 300.0
const TRIBE_ID := 3
const TRIBE_NAME := "Redwater tribe"

func _good(good: String, group: String, stock: float, extra: Dictionary = {}) -> Dictionary:
	var row := {"good": good, "group": group, "stock": stock, "use": 0.0, "net": 0.0, "forecast": stock, "runout": -1.0,
		"goal": 0.0, "goal_turns": false, "goal_value": 0, "hands": 0.0, "short": 0, "status": 6, "urgency": 2,
		"give_hungry": 0, "give_slipping": 0, "give_routine": 0, "people_without": 0.0,
		"made": [], "used": [], "sheltered": 0.0, "open": 0.0, "in_stores": 0.0}
	row.merge(extra, true)
	return row

func _weather(amount: float) -> Array:
	return [{"source": "weather", "amount": amount}]

## A band holding a full roster: food, then materials and kit, five of which lose goods to the open.
func _roster_rows() -> Array:
	return [
		_good("provisions", "food", 90.0),
		_good("fodder", "food", 20.0),
		_good("hide", "material", 10.0, {"sheltered": 4.0, "open": 6.0, "used": _weather(0.4)}),
		_good("fibre", "material", 12.0, {"open": 9.0, "used": _weather(0.3)}),
		_good("wood", "material", 40.0, {"open": 30.0, "used": _weather(0.12)}),
		_good("bone", "material", 8.0, {"open": 3.0, "used": _weather(0.05)}),
		_good("stone", "material", 30.0),
		_good("cordage", "material", 9.0, {"sheltered": 5.0}),
		_good("leather", "material", 6.0, {"in_stores": 12.0}),
		_good("timber", "material", 14.0),
		_good("clay", "material", 22.0),
		_good("spears", "kit", 14.0, {"hands": 6.0, "open": 8.0, "used": _weather(0.15)}),
		_good("baskets", "kit", 7.0, {"hands": 5.0}),
		_good("hoes", "kit", 6.0, {"hands": 6.0}),
		_good("axes", "kit", 4.0, {"hands": 4.0}),
		_good("sleds", "kit", 3.0, {"hands": 3.0}),
		_good("clubs", "kit", 9.0, {"hands": 2.0, "in_stores": 4.0}),
		_good("nets", "kit", 5.0, {"hands": 5.0}),
	]

func _save_row(lesson: bool, declared: bool) -> Dictionary:
	return {"rung": "goods_stores:storehouse", "keeping": "", "food_saved": 0.0, "goods_saved": 2.4,
		"lesson_known": lesson, "declared": declared, "tile_kept": true}

func _band(rows: Array, saves: Array) -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = BAND_ID
	band["band_id"] = BAND_ID
	band["name"] = "Ashfell"
	band["id"] = "Ashfell"
	band["faction"] = 0
	band["current_x"] = TILE_X
	band["current_y"] = TILE_Y
	band["store_rows"] = rows
	band["open_asks"] = []
	band["pooling_links"] = []
	band["transfer_crossings"] = []
	band["storage_saves"] = saves
	return band

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

func _texts(root: Node) -> String:
	var parts: Array[String] = []
	_collect_texts(root, parts)
	return " | ".join(parts)

func _collect_texts(node: Node, parts: Array[String]) -> void:
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button:
		parts.append((node as Button).text)
	for child in node.get_children():
		_collect_texts(child, parts)

func _find_all_meta(root: Node, meta, out: Array = []) -> Array:
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_find_all_meta(child, meta, out)
	return out

## The rain cloud cell of a row, `{}` when it has none.
func _cloud(zone: Node, good: String) -> Dictionary:
	var view := _view_of(zone, good)
	if view == null:
		return {}
	var cells := HudStoresVocab.cells_in(view.cells(), HudStoresVocab.SLOT_WEARING)
	return cells[0] if not cells.is_empty() else {}

## The goods whose rows carry a cloud, in the order the tab draws them.
func _cloud_goods(zone: Node) -> Array:
	var out: Array = []
	for node in _find_all_meta(zone, "store_good"):
		if not HudStoresVocab.cells_in((node as StoreRowView).cells(), HudStoresVocab.SLOT_WEARING).is_empty():
			out.append(String(node.get_meta("store_good")))
	return out

## The STORES head: the HBox holding the summary cells box.
func _stores_head(zone: Node) -> Control:
	var found := _find_all_meta(zone, "stores_summary_cells")
	return found[0].get_parent() as Control if not found.is_empty() else null

## Is the Build button in the head, after the summary and before `Send…` (when there is one), all inside the zone and not overlapping?
func _head_in_order(zone: Control) -> bool:
	var head := _stores_head(zone)
	var builds := _find_all_meta(zone, HudStoresVocab.WEARING_BUILD_META)
	if head == null or builds.size() != 1 or (builds[0] as Control).get_parent() != head:
		return false
	var summary := head.get_children().filter(func(c): return c.has_meta("stores_summary_cells"))[0] as Control
	var build := builds[0] as Control
	var ok := build.get_index() > summary.get_index() and build.get_global_rect().position.x >= summary.get_global_rect().end.x
	ok = ok and build.get_global_rect().end.x <= zone.get_global_rect().end.x + 0.5
	for child in head.get_children():
		if child is Button and child.has_meta("stores_send"):
			ok = ok and child.get_index() > build.get_index() and child.get_global_rect().position.x >= build.get_global_rect().end.x
			ok = ok and child.get_global_rect().end.x <= zone.get_global_rect().end.x + 0.5
	return ok

func _view_of(zone: Node, good: String) -> StoreRowView:
	for node in _find_all_meta(zone, "store_good"):
		if String(node.get_meta("store_good")) == good:
			return node as StoreRowView
	return null

## The colour the frame holds at a point of a control (control-local), read back off the viewport texture.
func _pixel(control: Control, local: Vector2) -> Color:
	var image: Image = h.get_viewport().get_texture().get_image()
	var canvas: Vector2 = h.get_viewport().get_visible_rect().size
	var at := control.get_global_transform_with_canvas() * local
	var scale: Vector2 = Vector2(image.get_size()) / canvas
	return image.get_pixelv(Vector2i(at * scale))

## How many pixels of a control's rect on the frame are within tolerance of a colour. `from_x` / `to_x` (0..1) cut
## the rect to a horizontal slice, so a claim can be about WHERE a colour is drawn.
func _count_pixels(control: Control, colour: Color, from_x: float = 0.0, to_x: float = 1.0) -> int:
	var image: Image = h.get_viewport().get_texture().get_image()
	var canvas: Vector2 = h.get_viewport().get_visible_rect().size
	var scale: Vector2 = Vector2(image.get_size()) / canvas
	var rect: Rect2 = control.get_global_rect()
	var xs := int(((rect.position.x + rect.size.x * from_x)) * scale.x)
	var xe := int(((rect.position.x + rect.size.x * to_x)) * scale.x)
	var ys := int(rect.position.y * scale.y)
	var ye := int(rect.end.y * scale.y)
	var found := 0
	for y in range(ys, ye):
		for x in range(xs, xe):
			if _close(image.get_pixel(x, y), colour):
				found += 1
	return found

func _close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < COLOUR_TOLERANCE and absf(a.g - b.g) < COLOUR_TOLERANCE \
		and absf(a.b - b.b) < COLOUR_TOLERANCE

func _scroll_to_stores(panel: BandCityPanel) -> void:
	if panel._wide_scroll != null:
		panel._wide_scroll.scroll_horizontal = 100000

func _press(button: Button) -> void:
	var centre := button.get_global_rect().get_center()
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), centre)
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at)
	InputProbe.release_left(h.get_viewport(), at)

func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	h._hud.set_band_city_panel(panel)
	h._hud.update_ladder_rungs(_catalog())
	h._hud.update_ladder_branches([
		{"branch": PIT_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": STORE_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
	])
	h._hud.update_ladder_knowledge([{"knowledge_id": STORAGE, "display_name": "Storage", "branch": PIT_BRANCH,
		"order": 1, "is_step": true}])
	await _stores_tab(panel)
	await _icon_states(panel)
	await _trend_states(panel)
	await _long_move_banner()
	_flow_and_transfers()
	await _work_rows_and_cards()

# ---- THE ROW'S CELLS AS NUMBER + ICON ------------------------------------------------------------------------------

## A roster with every status the right-hand cells draw: one good per state, seven of them wearing out in the open.
func _status_rows() -> Array:
	return [
		_good("provisions", "food", 8.0, {"status": 0, "short": 22, "urgency": 1, "runout": 1.0}),
		_good("fodder", "food", 20.0, {"status": 7}),
		_good("hide", "material", 10.0, {"status": 1, "short": 3, "goal": 12.0, "making": 2, "open": 6.0, "used": _weather(0.4)}),
		_good("fibre", "material", 10.0, {"status": 2, "goal": 14.0, "open": 9.0, "used": _weather(0.3)}),
		_good("wood", "material", 20.0, {"status": 2, "goal": 40.0, "forecast": 26.0, "open": 12.0, "used": _weather(0.2)}),
		_good("bone", "material", 8.0, {"open": 3.0, "used": _weather(0.05)}),
		_good("stone", "material", 30.0, {"status": 3, "give_routine": 18}),
		_good("cordage", "material", 5.0, {"status": 4, "open": 5.0, "used": _weather(0.02)}),
		_good("leather", "material", 6.0, {"status": 5, "runout": 9.4, "in_stores": 10.0}),
		_good("timber", "material", 14.0, {"status": 1, "short": 22, "coming": 22, "open": 4.0, "used": _weather(0.03)}),
		_good("clay", "material", 22.0, {"leaving": 5}),
		_good("spears", "kit", 14.0, {"status": 1, "short": 3, "coming": 2, "hands": 6.0, "goal": 8.0, "open": 8.0, "used": _weather(0.15)}),
		_good("baskets", "kit", 7.0, {"hands": 5.0}),
	]

func _icon_band() -> Dictionary:
	var band := _band(_status_rows(), [_save_row(true, false)])
	band["transfer_crossings"] = [{"cause": HudTradeVocab.CAUSE_DELIVERED, "commodity": "baskets", "direction": HudTradeVocab.DIRECTION_IN,
		"amount": 12.0, "counterparty_name": "Millstone", "counterparty_band_id": OTHER_BAND_ID}]
	return band

func _cell(zone: Node, good: String, slot: String) -> Dictionary:
	var view := _view_of(zone, good)
	if view == null:
		return {}
	var cells := HudStoresVocab.cells_in(view.cells(), slot)
	return cells[0] if not cells.is_empty() else {}

func _cell_is(cell: Dictionary, text: String, icon: String, ink: Color) -> bool:
	return not cell.is_empty() and cell["text"] == text and cell["icon"] == icon and (cell["ink"] as Color).is_equal_approx(ink)

func _icon_states(panel: BandCityPanel) -> void:
	# The Stores tab states above leave the Compose sheet up; it is a full-screen STOP layer, so it would swallow the real press below.
	h._hud._drawercompose.close_compose_sheet()
	var bandpanel = h._hud._bandpanel
	var band := _icon_band()
	h._hud.update_band_alerts([band])
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(band)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._settle()
	await h._save("stores_icons_side")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var width: float = zone.get_global_rect().size.x
	# The narrowest column every row still holds its name, bar and cells in: the dock must be at least that wide.
	var narrowest := 0.0
	for node in _find_all_meta(zone, "store_good"):
		var view := node as StoreRowView
		var before := view.size.x
		var probe := STRESS_WIDTH
		while probe < width:
			view.size.x = probe
			if view.fits():
				break
			probe += 4.0
		narrowest = maxf(narrowest, probe)
		view.size.x = before
	h._assert_hud("every row keeps its name, bar and cells inside the side dock's %s px; the narrowest column that holds the fullest row is %s px" % [width, narrowest],
		narrowest <= width)
	var s := HudStoresVocab.SLOT_STATUS
	var ink_short := HudStoresVocab.status_color(_view_of(zone, "hide")._row)
	var no_art := _icons_without_art()
	h._assert_hud("every icon the Stores tab names has art to draw (missing: %s)" % [no_art], no_art.is_empty())
	var road := {"rung_key": "route:dirt_road", "display_name": "Dirt Road", "label": "Road", "source_kind": "road"}
	h._assert_hud("a road's step keeps its own name; only a tile branch's reads its label",
		HudRouteVocab.catalog_display_name(road) == "Dirt Road" and HudDepositVocab.catalog_display_name(road) == "Dirt Road")
	h._assert_hud("each status is a number then an icon: +10 stores nearby, spare, unused",
		_cell_is(_cell(zone, "leather", HudStoresVocab.SLOT_NEAR), "+10", HudStoresVocab.ICON_STORE, HudStyle.INK_DIM)
		and _cell_is(_cell(zone, "stone", s), "18", HudStoresVocab.ICON_GIVE, HudStyle.INK_DIM)
		and _cell_is(_cell(zone, "cordage", s), "5", HudStoresVocab.ICON_GIVE, HudStyle.INK_DIM))
	h._assert_hud("…below goal is the amber flag alone, filling the dim flag alone, kept up the dim check alone",
		_cell_is(_cell(zone, "fibre", s), "", HudStoresVocab.ICON_FLAG, HudStyle.WARN)
		and _cell_is(_cell(zone, "wood", s), "", HudStoresVocab.ICON_FLAG, HudStyle.INK_DIM)
		and _cell_is(_cell(zone, "bone", s), "", HudStoresVocab.ICON_CHECK, HudStyle.INK_DIM))
	h._assert_hud("…short is the number and the warning in the status ink, hungry the number and the starving mark",
		_cell_is(_cell(zone, "hide", s), "3", HudStoresVocab.ICON_WARN, ink_short)
		and _cell_is(_cell(zone, "provisions", s), "22", HudStoresVocab.ICON_STARVING, HudStyle.DANGER))
	h._assert_hud("…lasts is the turns and the hourglass, helps growth the hoofprint alone",
		_cell_is(_cell(zone, "leather", s), "9", HudStoresVocab.ICON_HOURGLASS, HudStoresVocab.status_color(_view_of(zone, "leather")._row))
		and _cell_is(_cell(zone, "fodder", s), "", HudStoresVocab.ICON_FOLLOW, HudStoresVocab.status_color(_view_of(zone, "fodder")._row)))
	h._assert_hud("…coming is +N and the march mark (a covered row, then a queued move), leaving −N",
		_cell_is(_cell(zone, "timber", s), "+22", HudStoresVocab.ICON_MARCH, HudStyle.HEALTHY)
		and _cell_is(_cell(zone, "spears", HudStoresVocab.SLOT_MOVED), "+2", HudStoresVocab.ICON_MARCH, HudStyle.HEALTHY)
		and _cell_is(_cell(zone, "clay", HudStoresVocab.SLOT_MOVED), "−5", HudStoresVocab.ICON_MARCH, HudStyle.INK_DIM))
	var making := HudStoresVocab.cells_in(_view_of(zone, "hide").cells(), s)
	h._assert_hud("…being made is +N and the craft mark joined to the status as a second pair, side by side (%d cells)" % making.size(),
		making.size() == 2 and _cell_is(making[1], "+2", HudStoresVocab.ICON_CRAFT, HudStyle.INK_DIM))
	var ordered_row := (_view_of(zone, "hide")._row as Dictionary).duplicate()
	ordered_row.erase("making")
	ordered_row["ordered"] = 2
	h._assert_hud("…ordered at the bench reads the same +N and craft mark",
		_cell_is(HudStoresVocab.cells_in(HudStoresVocab.row_cells(ordered_row), s)[1], "+2", HudStoresVocab.ICON_CRAFT, HudStyle.INK_DIM))
	var chip := _cell(zone, "baskets", HudStoresVocab.SLOT_MOVED)
	h._assert_hud("…last turn's chip is +N and the dim march mark, the band's name on its hover (%s)" % str(chip.get("tip", "")),
		_cell_is(chip, "+12", HudStoresVocab.ICON_MARCH, HudStyle.INK_DIM) and String(chip["tip"]).contains("Millstone"))
	# Every hover is the cell's own sentence, by position; no cell is cut or overlaps another.
	var hovers_ok := true
	var fits_ok := true
	var clear_ok := true
	for node in _find_all_meta(zone, "store_good"):
		var view := node as StoreRowView
		fits_ok = fits_ok and view.fits()
		var last_end := -1.0
		for entry in view.cell_rects():
			var rect: Rect2 = entry["rect"]
			hovers_ok = hovers_ok and view._get_tooltip(rect.get_center()) == String(entry["cell"]["tip"])
			clear_ok = clear_ok and rect.position.x >= last_end and rect.end.x <= view.size.x
			last_end = rect.end.x
	h._assert_hud("every cell's hover is its own sentence, and at the narrow dock no cell is cut, no two overlap, every row fits (%s %s %s)" % [hovers_ok, fits_ok, clear_ok],
		hovers_ok and fits_ok and clear_ok)
	# Seven goods wear out: each row says so with its own cloud, the number a whole count of what lies in the open, in one column.
	var cloud_goods := _cloud_goods(zone)
	var cloud_x := {}
	var clouds_ok := true
	for node in _find_all_meta(zone, "store_good"):
		var view := node as StoreRowView
		var cloud := _cloud(zone, String(node.get_meta("store_good")))
		if not cloud.is_empty():
			clouds_ok = clouds_ok and cloud["icon"] == HudStoresVocab.ICON_RAIN and cloud["text"] == str(HudStoresVocab.whole_units(HudStoresVocab.open_of(view._row))) \
				and cloud["tip"] == "%s in the open, wearing out" % cloud["text"] and (cloud["ink"] as Color).is_equal_approx(HudStoresVocab.open_tone())
			cloud_x[snappedf(float(view._geometry()["wearing_x"]), 0.01)] = true
	h._assert_hud("seven goods wear out and each of their rows has a cloud (%s)" % str(cloud_goods),
		cloud_goods.size() == 7 and clouds_ok)
	h._assert_hud("…every cloud reads the whole units in the open, in the bar's open colour, with its own hover", clouds_ok)
	h._assert_hud("…and the clouds stand in ONE column (%s)" % str(cloud_x.keys()), cloud_x.size() == 1)
	h._assert_hud("…none on stone, food, fodder or a good with nothing in the open",
		_cloud(zone, "stone").is_empty() and _cloud(zone, "provisions").is_empty() and _cloud(zone, "fodder").is_empty()
		and _cloud(zone, "leather").is_empty() and _cloud(zone, "clay").is_empty() and _cloud(zone, "baskets").is_empty())
	h._assert_hud("…Build sits in the STORES head after the summary and before Send…, whole inside the %s px dock" % width, _head_in_order(zone))
	# A REAL press on a row opens its Supply sheet.
	var hide_row := _view_of(zone, "hide")
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), hide_row.get_global_rect().get_center() + Vector2(0.0, 0.0))
	InputProbe.hover(h.get_viewport(), at)
	await h.get_tree().process_frame
	InputProbe.press_left(h.get_viewport(), at)
	await h.get_tree().process_frame
	InputProbe.release_left(h.get_viewport(), at)
	await h._settle()
	h._assert_hud("a REAL press on a row opens the Supply sheet on its good (%s)" % h._hud._supply.sheet().good(),
		h._hud._supply.is_sheet_open() and h._hud._supply.sheet().good() == "hide")
	h._hud._supply.close_sheet()
	await h._settle()
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_band(band)
	await h._settle()
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_icons_bottom")
	var bottom: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var every_fits := true
	for node in _find_all_meta(bottom, "store_good"):
		every_fits = every_fits and (node as StoreRowView).fits()
	h._assert_hud("the bottom dock keeps every row whole and Build in the head, in order, with the summary's three pairs",
		every_fits and _head_in_order(bottom) and _summary_pairs(bottom) == 3 and _cloud_goods(bottom).size() == 7)

func _summary_pairs(zone: Node) -> int:
	var found := _find_all_meta(zone, "stores_summary_cells")
	return (found[0].get_meta("stores_summary_cells") as Array).size() if not found.is_empty() else 0

# ---- THE TREND ARROW'S COLOUR ---------------------------------------------------------------------------------------

## How many pixels of the trend arrow's rect on the frame are within tolerance of a colour.
func _arrow_pixels(view: StoreRowView, colour: Color) -> int:
	var image: Image = h.get_viewport().get_texture().get_image()
	var canvas: Vector2 = h.get_viewport().get_visible_rect().size
	var scale: Vector2 = Vector2(image.get_size()) / canvas
	var rect: Rect2 = view.trend_rect()
	var origin := view.get_global_rect().position + rect.position
	var found := 0
	for y in range(int(origin.y * scale.y), int((origin.y + rect.size.y) * scale.y)):
		for x in range(int(origin.x * scale.x), int((origin.x + rect.size.x) * scale.x) + 1):
			if _close(image.get_pixel(x, y), colour):
				found += 1
	return found

func _trend_states(panel: BandCityPanel) -> void:
	var rows := [
		_good("hide", "material", 10.0, {"goal": 14.0, "forecast": 13.0}),
		_good("fibre", "material", 10.0, {"goal": 10.0, "forecast": 7.0}),
		_good("wood", "material", 20.0, {"goal": 10.0, "forecast": 16.0}),
		_good("bone", "material", 8.0, {"forecast": 5.0, "status": 1, "short": 2}),
		_good("stone", "material", 30.0, {"forecast": 20.0}),
		_good("clay", "material", 22.0, {"forecast": 22.0}),
		_good("provisions", "food", 12.0, {"forecast": 8.0, "status": 5, "runout": 4.0}),
	]
	panel.set_dock(SIDE_LEFT)
	h._hud._bandpanel.render_band(_band(rows, []))
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._settle()
	await h._save("stores_trend_colours")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var up := HudStoresVocab.trend_color(rows[0])
	h._assert_hud("a rising row's arrow is green and says `Rising`",
		up == HudStyle.HEALTHY and HudStoresVocab.trend_tip(rows[0]) == "Rising")
	h._assert_hud("falling with no more than the goal in hand is red (10 of 10) and says `Falling`",
		HudStoresVocab.trend_color(rows[1]) == HudStyle.DANGER and HudStoresVocab.trend_tip(rows[1]) == "Falling")
	h._assert_hud("falling but still above the goal is the grey it was (20 of 10) and says so",
		HudStoresVocab.trend_color(rows[2]) == HudStyle.INK_DIM and HudStoresVocab.trend_tip(rows[2]) == "Falling, but still above its goal")
	h._assert_hud("falling on a row with no goal: red only when short or running out, else grey",
		HudStoresVocab.trend_color(rows[3]) == HudStyle.DANGER and HudStoresVocab.trend_color(rows[6]) == HudStyle.DANGER
		and HudStoresVocab.trend_color(rows[4]) == HudStyle.INK_DIM and HudStoresVocab.trend_tip(rows[4]) == "Falling"
		and HudStoresVocab.trend_tip(rows[5]) == "")
	var views := {}
	for node in _find_all_meta(zone, "store_good"):
		views[String(node.get_meta("store_good"))] = node
	var hide_view: StoreRowView = views["hide"]
	h._assert_hud("the arrow's hover is by position, through the row's cell mechanism",
		hide_view._get_tooltip(hide_view.trend_rect().get_center()) == "Rising"
		and (views["wood"] as StoreRowView)._get_tooltip((views["wood"] as StoreRowView).trend_rect().get_center()) == "Falling, but still above its goal")
	h._assert_hud("the drawn arrows carry their colours: green, red and grey, and not the others",
		_arrow_pixels(hide_view, HudStyle.HEALTHY) > 0 and _arrow_pixels(hide_view, HudStyle.DANGER) == 0
		and _arrow_pixels(views["fibre"], HudStyle.DANGER) > 0 and _arrow_pixels(views["fibre"], HudStyle.HEALTHY) == 0
		and _arrow_pixels(views["wood"], HudStyle.INK_DIM) > 0 and _arrow_pixels(views["wood"], HudStyle.DANGER) == 0
		and _arrow_pixels(views["wood"], HudStyle.HEALTHY) == 0)

# ---- THE STORES TAB -----------------------------------------------------------------------------------------------

func _stores_tab(panel: BandCityPanel) -> void:
	var bandpanel = h._hud._bandpanel
	var rows := _roster_rows()
	var band := _band(rows, [_save_row(true, false)])
	h._hud.update_band_alerts([band])
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_band(band)
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_open_wide")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var clouds := {"hide": "6", "fibre": "9", "wood": "30", "bone": "3", "spears": "8"}
	var cloud_ok := _cloud_goods(zone).size() == clouds.size()
	for good in clouds:
		var c := _cloud(zone, good)
		cloud_ok = cloud_ok and not c.is_empty() and c["text"] == clouds[good] and c["icon"] == HudStoresVocab.ICON_RAIN \
			and c["tip"] == "%s in the open, wearing out" % clouds[good] and (c["ink"] as Color).is_equal_approx(HudStoresVocab.open_tone())
	h._assert_hud("each good wearing out has the cloud on its own row, with the units in the open (%s)" % str(_cloud_goods(zone)), cloud_ok)
	var hide_view := _view_of(zone, "hide")
	var cloud_rect: Rect2 = hide_view.cell_rects()[0]["rect"]
	h._assert_hud("…its hover, by position, is the sentence with the number, and the cloud stands before the stores-nearby cell",
		hide_view._get_tooltip(cloud_rect.get_center()) == "6 in the open, wearing out"
		and float(hide_view._geometry()["wearing_x"]) < float(hide_view._geometry()["near_x"]))
	h._assert_hud("…the head line is gone: no row of words above the goods", _find_all_meta(zone, &"stores_wearing_line").is_empty())
	var build := _find_all_meta(zone, HudStoresVocab.WEARING_BUILD_META)
	h._assert_hud("…with the Storage lesson known and no storehouse kept or building, the STORES head offers `Build` with the storehouse mark",
		build.size() == 1 and (build[0] as Button).text == "Build" and (build[0] as Button).icon == StoreCellIcons.texture(HudStoresVocab.ICON_STORE)
		and _head_in_order(zone))
	h._assert_hud("…and its hover opens `Build a storehouse`, then says what it would stop (%s)" % (build[0] as Button).tooltip_text,
		(build[0] as Button).tooltip_text == "Build a storehouse\nA storehouse would stop 2.4 a turn wearing out.")

	# The two tones of the stock bar, read back off the frame.
	var hide := _view_of(zone, "hide")
	h._assert_hud("a full roster of 18 goods draws a row each", _find_all_meta(zone, "store_good").size() == rows.size())
	if hide != null and hide.is_visible_in_tree():
		var rect: Rect2 = hide._bar_rect()
		var safe := _pixel(hide, rect.position + Vector2(2.0, rect.size.y * 0.5))
		var px := hide._px(float(hide._row["stock"]))
		var open_at := _pixel(hide, rect.position + Vector2(px - 2.0, rect.size.y * 0.5))
		h._assert_hud("the hide bar's safe part is the calm ink (%s)" % safe, _close(safe, HudStyle.INK_DIM))
		h._assert_hud("…and the part in the open is the muted amber tone (%s)" % open_at, _close(open_at, HudStoresVocab.open_tone()))
	else:
		h._assert_hud("the hide row is on screen to read its bar", false)
	h._assert_hud("hover over a bar with a roofed part and an open part: both halves",
		hide != null and HudStoresVocab.split_tip(hide._row) == "4 in the storehouse · 6 in the open, wearing out"
		and hide._get_tooltip(hide._bar_rect().position + Vector2(3.0, 3.0)) == "4 in the storehouse · 6 in the open, wearing out")
	var wood := _view_of(zone, "wood")
	h._assert_hud("…and the roofed half is dropped when it is nothing",
		wood != null and wood._get_tooltip(wood._bar_rect().position + Vector2(3.0, 3.0)) == "30 in the open, wearing out")
	var stone := _view_of(zone, "stone")
	h._assert_hud("a row with nothing in the open is unchanged: no second tone, no split hover",
		stone != null and not HudStoresVocab.has_open(stone._row) and HudStoresVocab.split_tip(stone._row) == ""
		and not stone.tooltip_text.contains("wearing out"))
	var cordage := _view_of(zone, "cordage")
	h._assert_hud("a row that is all under the roof has no second tone either",
		cordage != null and HudStoresVocab.open_units(cordage._row) == 0.0)
	var leather := _view_of(zone, "leather")
	var near_cells: Array = HudStoresVocab.cells_in(leather.cells(), HudStoresVocab.SLOT_NEAR) if leather != null else []
	h._assert_hud("goods in stores nearby read `+12` and the storehouse mark, with the sentence on its hover (%s)" % str(near_cells),
		near_cells.size() == 1 and near_cells[0]["text"] == "+12" and near_cells[0]["icon"] == HudStoresVocab.ICON_STORE
		and leather._get_tooltip(Vector2(float(leather._geometry()["near_x"]) + 4.0, 10.0)) == "12 in stores nearby that nobody else is using")
	h._assert_hud("…and a row with none in stores says nothing of them", hide != null and HudStoresVocab.in_stores_text(hide._row) == "")
	var every_row_fits := true
	for node in _find_all_meta(zone, "store_good"):
		every_row_fits = every_row_fits and (node as StoreRowView).fits()
	h._assert_hud("every row of the full roster keeps its name, figures and status at the wide dock", every_row_fits)

	# A REAL press on the button arms the storehouse pick.
	var sheet_calls: Array = []
	var capture := func(kind: String, x: int, y: int, herd: String, branch: String) -> void:
		sheet_calls.append([kind, x, y, herd, branch])
	bandpanel.source_sheet_requested.connect(capture)
	_press(build[0] as Button)
	await h._settle()
	h._assert_hud("a real press on `Build a storehouse` arms the storehouse tile pick",
		h._hud._targeting.is_verb_pick_armed(HudStoresVocab.STOREHOUSE_PICK_MISSION))
	h._assert_hud("…and the banner names it (%s)" % h._hud._targeting.banner_text(),
		h._hud._targeting.banner_text().begins_with("STOREHOUSE") and h._hud._targeting.banner_text().contains("click a tile for the storehouse"))
	await h._save("stores_storehouse_pick_banner")
	h._hud._targeting._try_verb_pick({"x": TILE_X, "y": TILE_Y})
	await h._settle()
	h._assert_hud("…and the click opens the tile crew sheet for the goods store branch (got %s)" % str(sheet_calls),
		sheet_calls.size() == 1 and sheet_calls[0][0] == HudConst.LABOR_KIND_TILE and sheet_calls[0][1] == TILE_X
		and sheet_calls[0][2] == TILE_Y and sheet_calls[0][4] == STORE_BRANCH)
	h._assert_hud("…the pick comes down once it commits", not h._hud._targeting.is_verb_pick_armed(HudStoresVocab.STOREHOUSE_PICK_MISSION))
	bandpanel.source_sheet_requested.disconnect(capture)
	h._hud.cancel_active_targeting()

	# The button's three absences: lesson unknown, a build declared, a storehouse kept.
	for case in [["lesson unknown", _save_row(false, false)], ["a build declared", _save_row(true, true)],
			["a storehouse of its own standing (the sim sends no row)", {}]]:
		bandpanel.render_band(_band(rows, [] if case[1].is_empty() else [case[1]]))
		await h._settle()
		await h._settle()
		var again: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
		h._assert_hud("no `Build` button with %s, but the clouds still stand on their rows" % case[0],
			_find_all_meta(again, HudStoresVocab.WEARING_BUILD_META).is_empty() and _cloud_goods(again).size() == 5)
	var calm := _roster_rows().filter(func(r): return float(r["open"]) == 0.0)
	bandpanel.render_band(_band(calm, [_save_row(true, false)]))
	await h._settle()
	await h._settle()
	var calm_zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var calm_view := _view_of(calm_zone, "stone")
	h._assert_hud("a band losing nothing has no cloud, no cloud column and no Build even with the lesson known",
		_cloud_goods(calm_zone).is_empty() and _find_all_meta(calm_zone, HudStoresVocab.WEARING_BUILD_META).is_empty()
		and calm_view != null and float(calm_view._geometry()["wearing_x"]) == float(calm_view._geometry()["near_x"]))
	# ONE predicate: weather without anything in the open, open stock the weather leaves alone, and food, are none of them wearing.
	var no_open := _good("wood", "material", 10.0, {"used": _weather(0.2)})
	var no_weather := _good("wood", "material", 10.0, {"open": 6.0})
	var food_open := _good("provisions", "food", 10.0, {"open": 6.0, "used": _weather(0.2)})
	var wearing := _good("wood", "material", 10.0, {"open": 6.0, "used": _weather(0.2)})
	h._assert_hud("a row is wearing only with both weather loss and stock in the open: neither alone, nor food, is a cloud",
		not HudStoresVocab.is_wearing(no_open) and not HudStoresVocab.is_wearing(no_weather) and not HudStoresVocab.is_wearing(food_open)
		and HudStoresVocab.is_wearing(wearing) and HudStoresVocab.cells_in(HudStoresVocab.row_cells(no_open), HudStoresVocab.SLOT_WEARING).is_empty()
		and HudStoresVocab.cells_in(HudStoresVocab.row_cells(no_weather), HudStoresVocab.SLOT_WEARING).is_empty())
	bandpanel.render_band(_band([no_weather, _good("stone", "material", 30.0)], [_save_row(true, false)]))
	await h._settle()
	await h._settle()
	h._assert_hud("…and with nothing wearing there is no Build, however ready the lesson",
		_find_all_meta(panel.block_host(BandCityPanel.ZONE_STORES, null), HudStoresVocab.WEARING_BUILD_META).is_empty())

	# NARROW: the tab.
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(band)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("stores_open_narrow")
	var narrow: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("the narrow tab carries the clouds and the head's button too",
		_cloud_goods(narrow).size() == 5 and _find_all_meta(narrow, HudStoresVocab.WEARING_BUILD_META).size() == 1 and _head_in_order(narrow))

# ---- THE LONG-MOVE BANNER -----------------------------------------------------------------------------------------

## Glyph strokes of a drawn colour a banner part must put on the frame before it counts as drawn in it.
const BANNER_MIN_PIXELS := 15
const REACH := 2
const NEAR_X := 72
const FAR_X := 79

func _move_band(stores_food: float, stores_items: int, stores_mat: float, left_food: float, left_items: int,
		left_mat: float) -> Dictionary:
	var band := BandFx.band_fixture()
	band["move_ferry_reach_tiles"] = REACH
	band["long_move_stores_food"] = stores_food
	band["long_move_stores_items"] = stores_items
	band["long_move_stores_materials"] = stores_mat
	band["long_move_leaves_food"] = left_food
	band["long_move_leaves_items"] = left_items
	band["long_move_leaves_materials"] = left_mat
	return band

func _banner_for(band: Dictionary) -> String:
	h._hud.show_unit_selection(band)
	h._hud._targeting.begin_move_band(band)
	h._hud.notify_hex_hovered({"x": FAR_X, "y": int((band["pos"] as Array)[1])})
	await h._settle()
	return h._hud._targeting.banner_text()

func _long_move_banner() -> void:
	var both := _move_band(40.4, 6, 0.0, 120.0, 3, 0.0)
	var text := await _banner_for(both)
	h._assert_hud("the long-move banner has both parts (%s)" % text,
		text.contains("Goes into stores: 40 food, 6 gear") and text.contains("Left behind: 120 food, 3 gear"))
	var bbcode := String(h._hud._targeting._targeting_banner_label.text)
	h._assert_hud("…and only the second part is in the warning colour",
		bbcode.contains("[color=#%s]Left behind" % HudStyle.WARN_HEX)
		and not bbcode.contains("[color=#%s]Goes into stores" % HudStyle.WARN_HEX))
	var banner_label: Control = h._hud._targeting._targeting_banner_label
	var text_end := banner_label.get_global_rect().size.x
	var amber_px := _count_pixels(banner_label, HudStyle.WARN)
	var signal_px := _count_pixels(banner_label, HudStyle.SIGNAL)
	var ink_px := _count_pixels(banner_label, HudStyle.INK)
	print("banner pixels: warn=%d signal=%d ink=%d width=%f" % [amber_px, signal_px, ink_px, text_end])
	h._assert_hud("the banner's `Left behind` part is DRAWN amber (%d warning-coloured pixels)" % amber_px, amber_px > BANNER_MIN_PIXELS)
	h._assert_hud("…the command word is drawn in the signal colour (%d pixels)" % signal_px, signal_px > BANNER_MIN_PIXELS)
	h._assert_hud("…and the `Goes into stores` part is drawn in ink, left of the amber (%d pixels)" % ink_px,
		ink_px > BANNER_MIN_PIXELS and _count_pixels(banner_label, HudStyle.WARN, 0.0, 0.3) == 0)
	await h._save("targeting_banner_long_move_stores")
	var only_stores := await _banner_for(_move_band(40.0, 0, 11.6, 0.0, 0, 0.0))
	h._assert_hud("a move that loses nothing says only what goes into stores (%s)" % only_stores,
		only_stores.contains("Goes into stores: 40 food, 12 materials") and not only_stores.contains("Left behind"))
	var only_left := await _banner_for(_move_band(0.0, 0, 0.0, 0.0, 4, 0.0))
	h._assert_hud("…and one that stores nothing says only what is left behind (%s)" % only_left,
		only_left.contains("Left behind: 4 gear") and not only_left.contains("Goes into stores"))
	h._hud.notify_hex_hovered({"x": NEAR_X, "y": int(((both["pos"]) as Array)[1])})
	await h._settle()
	h._assert_hud("inside the reach the banner is the base prompt",
		not h._hud._targeting.banner_text().contains("Left behind") and not h._hud._targeting.banner_text().contains("Goes into"))
	h._hud.notify_hex_hovered({})
	h._hud.cancel_active_targeting()

# ---- THE USED-BY BREAKDOWN AND THE TRANSFER LINES -----------------------------------------------------------------

func _flow_and_transfers() -> void:
	var bar := ProductionFlowBar.new({"work": 1.0, "weather": 0.4}, 2.0)
	h._hud.add_child(bar)
	var tips: Array[String] = []
	for segment in _find_all_meta(bar, HudProductionVocab.FLOW_SEGMENT_META):
		tips.append((segment as Control).tooltip_text)
	h._assert_hud("a `weather` source reads `Left in the open` on the used-by bar (%s)" % str(tips),
		tips.has("Left in the open: 0.4"))
	bar.queue_free()
	var crossings := [
		_crossing("hide", 0, HudStoresVocab.CAUSE_INTO_STORE, 6.0, true),
		_crossing("hide", 1, HudStoresVocab.CAUSE_FROM_STORE, 2.0, true),
		_crossing("wood", 1, HudStoresVocab.CAUSE_FROM_STORE, 5.0, false),
	]
	var band := _band(_roster_rows(), [])
	band["transfer_crossings"] = crossings
	h._hud.update_tile_improvements([_store_row({})])
	h._hud.update_band_alerts([band])
	var moved: Array = h._hud._bandpanel._stores_callbacks()["moved"].call(band)
	var by_good := {}
	for entry in moved:
		by_good[String(entry["good"])] = entry
	h._assert_hud("a crossing into a store reads `Put in a storehouse` once the tile can be looked up (%s)" % str(by_good.get("hide", {})),
		by_good.has("hide") and String(by_good["hide"]["tip"]).contains("−6 · Put in a storehouse")
		and String(by_good["hide"]["tip"]).contains("+2 · From a storehouse"))
	h._assert_hud("…the chip is the good's net through stores",
		by_good.has("hide") and by_good["hide"]["text"] == "−4")
	h._assert_hud("…and a crossing with no tile to look up says `From a store`",
		by_good.has("wood") and String(by_good["wood"]["tip"]).contains("+5 · From a store"))

func _crossing(good: String, direction: int, cause: int, amount: float, located: bool) -> Dictionary:
	var crossing := BandFx.transfer_crossing(good, direction, cause, amount)
	crossing["has_store"] = located
	crossing["store_x"] = TILE_X
	crossing["store_y"] = TILE_Y
	return crossing

# ---- THE WORK ROWS AND THE TILE CARD ------------------------------------------------------------------------------

func _catalog() -> Array:
	return [
		_rung("food_stores:unstored", PIT_BRANCH, 1, "No store", "", ""),
		_rung("food_stores:storage_pit", PIT_BRANCH, 2, "Storage pit", "dig", "food_stores:unstored"),
		# The goods branch's real root is `unhoused` / `No roof` (`intensification_ladder.json`), not the pit's `unstored`.
		_rung("goods_stores:unhoused", STORE_BRANCH, 1, "No roof", "", ""),
		_rung("goods_stores:storehouse", STORE_BRANCH, 2, "Storehouse", "stow", "goods_stores:unhoused"),
	]

## The id made into a title, as the server does (`knowledge_title_from_id`): `food_stores:unstored` -> `Unstored`, `storage_pit` -> `Storage Pit`.
## The rung's `label` is the config's own word (`No store`); a fixture that put the label in `display_name` too could not tell which one a
## reader used.
static func _title_of_key(key: String) -> String:
	var words: PackedStringArray = []
	for word in key.get_slice(":", 1).split("_", false):
		words.append(word.substr(0, 1).to_upper() + word.substr(1))
	return " ".join(words)

func _rung(key: String, branch: String, order: int, display: String, verb: String, requires: String) -> Dictionary:
	return {"rung_key": key, "branch": branch, "order": order, "display_name": _title_of_key(key), "label": display,
		"label_fallback": display.to_lower(), "verb": verb, "source_kind": "tile",
		"unlock_knowledge": STORAGE if verb != "" else "", "requires_rung": requires, "earns_knowledge": "",
		"work_cost": 60.0 if verb != "" else 0.0, "build_material_cost": 0.0, "build_material_id": "",
		"max_builders": 3, "upkeep_work_per_turn": 0.5 if verb != "" else 0.0, "min_belief": 0.0}

func _store_row(extra: Dictionary) -> Dictionary:
	var row := {"tile_x": TILE_X, "tile_y": TILE_Y, "branch": STORE_BRANCH, "current_rung": "goods_stores:storehouse",
		"is_queued": false, "build_turns_remaining": -1, "builders_staffed": 0, "builders_cap": 0, "upkeep_workers_needed": 3,
		"stores_goods": true, "store_capacity": 200.0, "stored_weight": 62.0, "stored_food": 0.0,
		"stored_goods": [{"good": "hide", "group": "material", "amount": 12.0}, {"good": "spears", "group": "kit", "amount": 30.0},
			{"good": "wood", "group": "material", "amount": 20.0}],
		"has_store_owner": true, "store_owner_band": BAND_ID, "store_in_reach": true, "store_spoiled": 0.0, "own_people": true,
		"turns_until_lost": -1, "store_life_left": 0.9, "has_owner_tribe": false, "owner_tribe": 0, "open_to_people": false, "store_goals": []}
	row.merge(extra, true)
	return row

func _tile_assignment() -> Dictionary:
	return {"kind": "tile", "branch": STORE_BRANCH, "target_x": TILE_X, "target_y": TILE_Y, "workers": 2,
		"fauna_id": "", "floor": 0.5, "improvement": "", "kit_id": ""}

func _stage(band: Dictionary, rows: Array) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_tile_improvements(rows)
	h._hud.update_intensification([{"faction": 0, "knowledges": {STORAGE: 1.0}}])

func _work_row(band: Dictionary) -> Control:
	var bp = h._hud._bandpanel
	return bp._build_tile_row(band, bp._tile_model(band, TILE_X, TILE_Y, STORE_BRANCH, _tile_assignment()))

## Where the Work tab's GROUNDWORK section shows the stores: a built storehouse, one the tribe is raising (its meter moving with this
## band's queue empty) and a storage pit, on the real panel at the left dock.
const GROUNDWORK_TILES := [Vector2i(TILE_X, TILE_Y), Vector2i(TILE_X + 1, TILE_Y), Vector2i(TILE_X, TILE_Y + 1)]

func _groundwork_tab() -> void:
	var panel := _panel()
	var band := _band(_roster_rows(), [_save_row(true, false)])
	band["tribe_id"] = TRIBE_ID
	band["tribe_name"] = TRIBE_NAME
	var assignments: Array = []
	var rows: Array = []
	var shapes := [
		[STORE_BRANCH, {}],
		[STORE_BRANCH, {"current_rung": "goods_stores:unhoused", "stores_goods": false, "stored_goods": [], "stored_weight": 0.0,
			"store_capacity": 0.0, "has_owner_tribe": true, "owner_tribe": TRIBE_ID, "has_store_owner": false,
			"is_queued": false, "build_destination_rung": "", "build_fraction": 0.3}],
		[PIT_BRANCH, {"branch": PIT_BRANCH, "current_rung": "food_stores:storage_pit", "stores_goods": false, "stored_goods": [],
			"stored_food": 40.0, "stored_weight": 0.0}],
	]
	for i in shapes.size():
		var at: Vector2i = GROUNDWORK_TILES[i]
		var assignment := _tile_assignment()
		assignment["branch"] = shapes[i][0]
		assignment["target_x"] = at.x
		assignment["target_y"] = at.y
		assignments.append(assignment)
		rows.append(_store_row({"tile_x": at.x, "tile_y": at.y}.merged(shapes[i][1], true)))
	band["labor_assignments"] = assignments
	_stage(band, rows)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(&"work")
	h._hud._bandpanel.render_band(band)
	await h._settle()
	await h._settle()
	var texts := _texts(panel)
	h._assert_hud("the Work tab's GROUNDWORK lists the built storehouse, the one going up and the pit (%s)" % texts,
		texts.contains("Storehouse") and texts.contains("building, 30%") and texts.contains("Food stores"))
	await h._save("work_groundwork_stores")

func _card(band: Dictionary, row: Dictionary) -> String:
	return await _card_on(band, [row])

func _card_on(band: Dictionary, rows: Array) -> String:
	_stage(band, rows)
	h._show_tile({"x": TILE_X, "y": TILE_Y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0, "relative_height": 6})
	await h._settle()
	var squeeze := RegEx.new()
	squeeze.compile("[ \\t]+")
	return squeeze.sub(String(h._hud.tile_detail.get_parsed_text()).replace(NBSP, " "), " ", true)

## Ground that takes both stores and has neither: one `Build` row, both links on it, each opening its sheet.
func _unstarted_stores(band: Dictionary) -> void:
	var markup := await _card_on(band, [])
	h._assert_hud("two stores nobody has started are one `Build` row (%s)" % markup,
		markup.contains(HudLandPanelVocab.BUILD) and not markup.contains("No store") and not markup.contains("No roof"))
	var metas := DoorQ.all_metas(h._hud)
	var food := HudDisclosureVocab.door_meta(HudDisclosureVocab.DOOR_KIND_TILE, PIT_BRANCH)
	var goods := HudDisclosureVocab.door_meta(HudDisclosureVocab.DOOR_KIND_TILE, STORE_BRANCH)
	h._assert_hud("…with a link for each (%s)" % [metas],
		metas.has(food) and metas.has(goods)
		and markup.contains(HudLandPanelVocab.BUILD_LINKS[PIT_BRANCH])
		and markup.contains(HudLandPanelVocab.BUILD_LINKS[STORE_BRANCH]))
	h._hud.tile_detail.meta_clicked.emit(goods)
	await h._settle()
	h._assert_hud("…and the goods link opens the goods store's sheet",
		h._hud._compose.kind() == ComposeState.KIND_TILE and h._hud._compose.subject().ends_with(STORE_BRANCH))
	h._hud.close_compose_sheet()
	await h._settle()

## The store page on the tile the card last showed: its text (labels and buttons), left open for the caller to close.
func _page() -> String:
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), STORE_BRANCH)
	await h._settle()
	var parts: Array[String] = []
	var stack: Array = [h._hud._supply.store_sheet()]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
		stack.append_array(node.get_children())
	return " | ".join(parts)

func _meta_node(root: Node, meta: String) -> Control:
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node.has_meta(meta):
			return node as Control
		stack.append_array(node.get_children())
	return null

func _work_rows_and_cards() -> void:
	var band := _band(_roster_rows(), [])
	band["tribe_id"] = TRIBE_ID
	band["tribe_name"] = TRIBE_NAME
	band["labor_assignments"] = [_tile_assignment()]
	var host := VBoxContainer.new()
	host.position = Vector2(700.0, 240.0)
	host.custom_minimum_size = Vector2(420.0, 0.0)
	h._hud.add_child(host)

	# KEPT: `62 / 200 stored`, the mark, the goods most first on the hover.
	_stage(band, [_store_row({})])
	var kept := _work_row(band)
	host.add_child(kept)
	var line := Q.find_meta_node(kept, HudWorkVocab.WORK_ROW_STORED_META) as Label
	h._assert_hud("a storehouse row reads `62 / 200 stored` (%s)" % (line.text if line != null else "no line"),
		line != null and line.text == "62" + NBSP + "/" + NBSP + "200 stored")
	h._assert_hud("…its hover lists the goods, most held first",
		line != null and line.tooltip_text.contains("Spears 30\nHide 12".replace("\n", "\n")) == false
		and line.tooltip_text.find("Spears 30") < line.tooltip_text.find("Wood 20")
		and line.tooltip_text.find("Wood 20") < line.tooltip_text.find("Hide 12"))
	var mark := Q.find_meta_node(kept, HudWorkVocab.TILE_ROW_MARK_META)
	h._assert_hud("…wearing the storehouse mark", mark is TextureRect and (mark as TextureRect).texture == HudSprites.for_mark("storehouse")
		and HudSprites.for_mark("storehouse") != null)
	h._assert_hud("…the line is plain ink while the store is kept", line != null and line.get_theme_color("font_color") == HudStyle.INK_DIM)

	# FALLING IN.
	_stage(band, [_store_row({"turns_until_lost": 14})])
	var falling := _work_row(band)
	host.add_child(falling)
	var fall_line := Q.find_meta_node(falling, HudWorkVocab.WORK_ROW_STORED_META) as Label
	h._assert_hud("a store nobody keeps reads `Falls in, 14 turns left` in the warning colour (%s)" % (fall_line.text if fall_line != null else "none"),
		fall_line != null and fall_line.text == "Falls in, 14 turns left" and fall_line.get_theme_color("font_color") == HudStyle.WARN)
	# OWNER AWAY: out of reach and unkept is a store falling in; the `out of reach` words are for one still kept.
	_stage(band, [_store_row({"store_in_reach": false, "turns_until_lost": 9})])
	var away := _work_row(band)
	host.add_child(away)
	var away_line := Q.find_meta_node(away, HudWorkVocab.WORK_ROW_STORED_META) as Label
	h._assert_hud("an owner out of reach with nobody keeping the store reads `Falls in, 9 turns left`, not `out of reach` (%s)" % (away_line.text if away_line != null else "none"),
		away_line != null and away_line.text == "Falls in, 9 turns left")
	h._assert_hud("…and its hover says other bands may use it and it falls in if nobody keeps it",
		away_line != null and away_line.tooltip_text.contains("Other bands in reach may use it, and it falls in if nobody keeps it."))
	_stage(band, [_store_row({"store_in_reach": false})])
	var held_away := _work_row(band)
	host.add_child(held_away)
	var held_line := Q.find_meta_node(held_away, HudWorkVocab.WORK_ROW_STORED_META) as Label
	h._assert_hud("a store still kept while its owner is away keeps the `out of reach` words (%s)" % (held_line.text if held_line != null else "none"),
		held_line != null and held_line.text.contains("out of reach") and not held_line.text.contains("Falls in"))
	# The pit's row is titled the same way: branch label, then where.
	var pit_assignment := _tile_assignment()
	pit_assignment["branch"] = PIT_BRANCH
	_stage(band, [_store_row({"branch": PIT_BRANCH, "current_rung": "food_stores:storage_pit", "stores_goods": false,
		"stored_goods": [], "stored_food": 40.0, "stored_weight": 0.0})])
	var pit: Control = h._hud._bandpanel._build_tile_row(band, h._hud._bandpanel._tile_model(band, TILE_X, TILE_Y, PIT_BRANCH, pit_assignment))
	host.add_child(pit)
	var pit_text := _texts(pit)
	h._assert_hud("the storehouse row is titled like the pit's: `<branch> · Here, in camp` (%s / %s)" % [_texts(kept), pit_text],
		_texts(kept).begins_with("Goods stores · Here, in camp") and pit_text.begins_with("Food stores · Here, in camp"))
	# A TRIBE'S STOREHOUSE STILL BEING RAISED, in the shape the sim publishes for a member band: the tile holds the branch's root
	# rung (`goods_stores:unhoused`, a FULL key), the destination is empty or named, and the meter may hold progress with this band's
	# queue empty (the levy raises it). It reads as the storehouse going up, never as the root rung built.
	var raising: Array = []
	# The band publishes the storehouse as an unheld `storage_saves` row, which is what makes the Work tab read its tile row as a store.
	var raising_band := _band(_roster_rows(), [_save_row(true, false)])
	raising_band["tribe_id"] = TRIBE_ID
	raising_band["tribe_name"] = TRIBE_NAME
	raising_band["labor_assignments"] = [_tile_assignment()]
	for shape in [
		["queued, destination not yet named", {"is_queued": true, "build_destination_rung": "", "build_fraction": 0.0}, "building, 0%"],
		["queued, destination named", {"is_queued": true, "build_destination_rung": "goods_stores:storehouse", "build_fraction": 0.25}, "building, 25%"],
		["not in this band's queue, meter already moving", {"is_queued": false, "build_destination_rung": "", "build_fraction": 0.3}, "building, 30%"],
	]:
		_stage(raising_band, [_store_row({"current_rung": "goods_stores:unhoused", "stores_goods": false, "stored_goods": [], "stored_weight": 0.0,
			"store_capacity": 0.0, "has_owner_tribe": true, "owner_tribe": TRIBE_ID, "has_store_owner": false}.merged(shape[1], true))])
		var raised := _work_row(raising_band)
		host.add_child(raised)
		var raised_text := _texts(raised)
		raising.append(raised)
		h._assert_hud("a tribe's storehouse %s reads `Storehouse` and `%s`, never `Unhoused` or `built` (%s)" % [shape[0], shape[2], raised_text],
			raised_text.contains("Storehouse") and raised_text.contains(shape[2]) and not raised_text.contains("Unhoused")
			and not raised_text.contains("No roof") and not raised_text.contains("built"))
	# A REAL press on a tile row goes to its hex: the row's own click opens that branch's sheet, the branch riding in the last slot.
	var tile_calls: Array = []
	var tile_capture := func(kind: String, x: int, y: int, herd: String, branch: String) -> void:
		tile_calls.append([kind, x, y, herd, branch])
	h._hud._bandpanel.source_sheet_requested.connect(tile_capture)
	var pressed_row: Control = raising[0]
	h._assert_hud("a tile row takes the pointer and shows the pointing hand (%s)" % pressed_row.mouse_filter,
		pressed_row.mouse_filter == Control.MOUSE_FILTER_STOP and pressed_row.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND)
	await h._settle()
	var press_at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), pressed_row.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), press_at)
	await h.get_tree().process_frame
	InputProbe.press_left(h.get_viewport(), press_at)
	await h.get_tree().process_frame
	InputProbe.release_left(h.get_viewport(), press_at)
	await h._settle()
	h._assert_hud("a REAL press on the storehouse row asks for its sheet at its hex, on the goods branch (got %s)" % str(tile_calls),
		tile_calls.size() == 1 and tile_calls[0][0] == HudConst.LABOR_KIND_TILE and tile_calls[0][1] == TILE_X
		and tile_calls[0][2] == TILE_Y and tile_calls[0][4] == STORE_BRANCH)
	h._hud._bandpanel.source_sheet_requested.disconnect(tile_capture)
	h._hud._drawercompose.close_compose_sheet()
	await h._settle()
	await h._save("storehouse_rows_floating")
	for raised in raising:
		(raised as Node).queue_free()
	host.queue_free()
	await _groundwork_tab()
	var unbuilt_band := band.duplicate(true)
	unbuilt_band["labor_assignments"] = []
	await _unstarted_stores(unbuilt_band)

	# THE TILE CARD.
	# An abandoned store has nobody on it: no band here crews the tile and no tribe work stands on it.
	var idle_band := band.duplicate(true)
	idle_band["labor_assignments"] = []
	var abandoned := await _card(idle_band, _store_row({"has_store_owner": false, "open_to_people": true, "turns_until_lost": 12}))
	h._assert_hud("an abandoned storehouse is ONE line on the card (name, room used), with no owner or holds lines (%s)" % abandoned,
		abandoned.contains("Storehouse") and abandoned.contains("62 / 200") and not abandoned.contains("Owner")
		and not abandoned.contains("Holds") and not abandoned.contains("Open to any"))
	var abandoned_page := await _page()
	h._assert_hud("…and its page says whose it is, what it holds and that it is open",
		abandoned_page.contains("Nobody's") and abandoned_page.contains("Spears") and abandoned_page.contains("Wood")
		and abandoned_page.contains("Hide") and abandoned_page.contains("62 / 200")
		and abandoned_page.contains("Open to any band in reach") and abandoned_page.contains("Falls in, 12 turns left"))
	var abandoned_footer: Control = _meta_node(h._hud._supply.store_sheet(), HudStoresVocab.STORE_PAGE_FOOTER_META)
	h._assert_hud("an abandoned store shows the who-for picker beside `Take over`, no Stop, and no worker count",
		abandoned_footer != null and not abandoned_footer.find_children("*", "OptionButton", true, false).is_empty()
		and abandoned_page.contains("Take over") and not abandoned_page.contains("Stop")
		and not abandoned_page.contains("worker"))
	await h._save("store_page_abandoned")
	h._hud._supply.close_sheet()
	var tribe := await _card(band, _store_row({"has_store_owner": false, "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"open_to_people": true}))
	var tribe_page := await _page()
	h._assert_hud("a tribe's store names the tribe on its page",
		tribe_page.contains(TRIBE_NAME) and tribe_page.contains("Open to the tribe's bands in reach")
		and not tribe_page.contains("any band"))
	h._hud._supply.close_sheet()
	var full := await _card(band, _store_row({"stored_weight": 200.0, "turns_until_lost": 6}))
	var full_page := await _page()
	h._assert_hud("a full storehouse nobody keeps shows 200 / 200 and the falls-in line on its page",
		full_page.contains("200 / 200") and full_page.contains("Falls in, 6 turns left")
		and not full_page.contains("Open to any band"))
	h._hud._supply.close_sheet()
	var kept_card := await _card(band, _store_row({}))
	var kept_page := await _page()
	h._assert_hud("a kept store of the selected band's own names it by band on its page",
		kept_page.contains("Ashfell") and not kept_page.contains("Falls in"))
	h._hud._supply.close_sheet()
	var foreign := await _card(band, _store_row({"stores_goods": false, "stored_weight": 0.0, "stored_goods": [],
		"has_store_owner": false, "store_capacity": 0.0, "own_people": false}))
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), STORE_BRANCH)
	await h._settle()
	h._assert_hud("another people's store (nothing published of it) keeps its published line and opens nothing",
		not foreign.contains("Owner") and not foreign.contains("Open to any") and not h._hud._supply.store_sheet().is_open())
	h._hud._drawercompose.close_compose_sheet()
	_stage(_band(_roster_rows(), []), [])
	h._hud.update_tile_improvements([])

## The `ICON_*` keys of the stores vocabulary that resolve to no texture (a glyph needs none).
func _icons_without_art() -> Array:
	var out: Array = []
	var constants: Dictionary = (HudStoresVocab as GDScript).get_script_constant_map()
	for key in constants:
		var icon: Variant = constants[key]
		if not String(key).begins_with("ICON_") or String(key).ends_with("_PREFIX") or not (icon is String):
			continue
		if not StoreCellIcons.is_glyph(icon) and StoreCellIcons.texture(icon) == null:
			out.append(icon)
	return out
