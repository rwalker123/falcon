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

const EXPECTED_CHECKPOINTS := 78

var h

const NBSP := "\u00a0"
const BAND_ID := 9301
const OTHER_BAND_ID := 9302
const TILE_X := 33
const TILE_Y := 9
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

## The line's ink: the rain mark's tint (white art, tinted with the line's ink).
func _head_ink(zone: Node) -> Color:
	for rain in _find_all_meta(zone, HudStoresVocab.WEARING_RAIN_META):
		return (rain as CanvasItem).modulate
	return Color(0, 0, 0, 0)

## The goods marks of the wearing-out line, in order, as ids.
func _wearing_goods(zone: Node) -> Array:
	return _find_all_meta(zone, HudStoresVocab.WEARING_GOOD_META).filter(func(n): return (n as Control).visible).map(
		func(n): return String(n.get_meta(HudStoresVocab.WEARING_GOOD_META)))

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
		_good("stone", "material", 30.0, {"status": 3, "give_routine": 18, "open": 10.0, "used": _weather(0.04)}),
		_good("cordage", "material", 5.0, {"status": 4}),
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
	# The wearing-out line with seven goods at the narrow dock: as many as fit, then `+N`.
	var line := _find_all_meta(zone, HudStoresVocab.WEARING_LINE_META)
	var strip: StoreWearingGoods = null
	for node in line[0].get_children():
		if node is StoreWearingGoods:
			strip = node
	var total := _find_all_meta(zone, HudStoresVocab.WEARING_GOOD_META).size()
	h._assert_hud("seven goods wear out; the narrow line shows as many marks as fit and counts the rest (%d of %d, `%s`)" % [strip.shown_count(), total, strip.more_text()],
		total == 7 and strip.shown_count() >= 1 and (strip.shown_count() == 7 or strip.more_text() == "+%d" % (7 - strip.shown_count()))
		and (strip.shown_count() == 7 or float(strip.shown_count()) * (HudStoresVocab.CELL_ICON_SIZE + HudStoresVocab.WEARING_GOOD_GAP) <= strip.size.x))
	# A REAL press on a row opens its Supply sheet.
	var hide_row := _view_of(zone, "hide")
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), hide_row.get_global_rect().get_center() + Vector2(0.0, 0.0))
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at)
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
	var bottom_strip: StoreWearingGoods = null
	for node in _find_all_meta(bottom, HudStoresVocab.WEARING_LINE_META)[0].get_children():
		if node is StoreWearingGoods:
			bottom_strip = node
	h._assert_hud("the bottom dock keeps every row whole and its wearing-out line shows all seven (%d)" % bottom_strip.shown_count(),
		every_fits and bottom_strip.shown_count() == 7 and bottom_strip.more_text() == "")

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
	var line := _find_all_meta(zone, HudStoresVocab.WEARING_LINE_META)
	var strip: StoreWearingGoods = null
	for node in line[0].get_children():
		if node is StoreWearingGoods:
			strip = node
	h._assert_hud("the wearing-out line is the rain mark, then the art of each good lost, most lost first (%s)" % str(_wearing_goods(zone)),
		line.size() == 1 and _find_all_meta(zone, HudStoresVocab.WEARING_RAIN_META).size() == 1
		and _wearing_goods(zone) == ["hide", "fibre", "spears", "wood", "bone"]
		and strip != null and strip.more_text() == "")
	h._assert_hud("…the rain mark says `Wearing out in the open` and a good says its name and how many lie in the open",
		(_find_all_meta(zone, HudStoresVocab.WEARING_RAIN_META)[0] as Control).tooltip_text == "Wearing out in the open"
		and String((_find_all_meta(zone, HudStoresVocab.WEARING_GOOD_META)[0] as Control).tooltip_text).begins_with("Hide · "))
	var build := _find_all_meta(zone, HudStoresVocab.WEARING_BUILD_META)
	h._assert_hud("…with the Storage lesson known and no storehouse kept or building, it offers `Build` with the storehouse mark",
		build.size() == 1 and (build[0] as Button).text == "Build" and (build[0] as Button).icon == StoreCellIcons.texture(HudStoresVocab.ICON_STORE))
	h._assert_hud("…the head line is amber while the player can act on it", _head_ink(zone) == HudStyle.WARN)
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
		h._assert_hud("no `Build a storehouse` button with %s, but the line still reads" % case[0],
			_find_all_meta(again, HudStoresVocab.WEARING_BUILD_META).is_empty()
			and _find_all_meta(again, HudStoresVocab.WEARING_LINE_META).size() == 1)
		h._assert_hud("…and with %s the head line is the dim ink, not amber" % case[0], _head_ink(again) == HudStyle.INK_DIM)
	var calm := _roster_rows().filter(func(r): return float(r["open"]) == 0.0)
	bandpanel.render_band(_band(calm, [_save_row(true, false)]))
	await h._settle()
	await h._settle()
	h._assert_hud("a band losing nothing has no head line at all",
		_find_all_meta(panel.block_host(BandCityPanel.ZONE_STORES, null), HudStoresVocab.WEARING_LINE_META).is_empty())

	# NARROW: the tab.
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(band)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("stores_open_narrow")
	var narrow: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("the narrow tab carries the head line and the button too",
		_find_all_meta(narrow, HudStoresVocab.WEARING_LINE_META).size() == 1
		and _find_all_meta(narrow, HudStoresVocab.WEARING_BUILD_META).size() == 1)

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
		_rung("goods_stores:unstored", STORE_BRANCH, 1, "No storehouse", "", ""),
		_rung("goods_stores:storehouse", STORE_BRANCH, 2, "Storehouse", "stow", "goods_stores:unstored"),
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
		"is_queued": false, "build_turns_remaining": -1, "builders_staffed": 0, "builders_cap": 0,
		"stores_goods": true, "store_capacity": 200.0, "stored_weight": 62.0, "stored_food": 0.0,
		"stored_goods": [{"good": "hide", "group": "material", "amount": 12.0}, {"good": "spears", "group": "kit", "amount": 30.0},
			{"good": "wood", "group": "material", "amount": 20.0}],
		"has_store_owner": true, "store_owner_band": BAND_ID, "store_in_reach": true, "store_spoiled": 0.0,
		"turns_until_lost": -1, "has_owner_tribe": false, "owner_tribe": 0, "open_to_people": false, "store_goals": []}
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

func _card(band: Dictionary, row: Dictionary) -> String:
	_stage(band, [row])
	h._show_tile({"x": TILE_X, "y": TILE_Y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0, "relative_height": 6})
	await h._settle()
	var squeeze := RegEx.new()
	squeeze.compile("[ \\t]+")
	return squeeze.sub(String(h._hud.tile_detail.get_parsed_text()).replace(NBSP, " "), " ", true)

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
	await h._settle()
	await h._save("storehouse_work_rows")
	host.queue_free()

	# THE TILE CARD.
	var abandoned := await _card(band, _store_row({"has_store_owner": false, "open_to_people": true, "turns_until_lost": 12}))
	h._assert_hud("an abandoned storehouse says whose it is, what it holds and that it is open",
		abandoned.contains("Owner Nobody's") and abandoned.contains("Holds Spears 30, Wood 20, Hide 12")
		and abandoned.contains("62 / 200") and abandoned.contains("Open to any of your bands in reach")
		and abandoned.contains("Falls in, 12 turns left"))
	await h._save("tile_card_store_abandoned")
	var tribe := await _card(band, _store_row({"has_store_owner": false, "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"open_to_people": true}))
	h._assert_hud("a tribe's store names the tribe",
		tribe.contains("Owner " + TRIBE_NAME) and tribe.contains("Open to the tribe's bands in reach")
		and not tribe.contains("any of your bands"))
	await h._save("tile_card_store_tribe")
	var full := await _card(band, _store_row({"stored_weight": 200.0, "turns_until_lost": 6}))
	h._assert_hud("a full storehouse nobody keeps shows 200 / 200 and the falls-in line",
		full.contains("200 / 200") and full.contains("Falls in, 6 turns left")
		and not full.contains("Open to any of your bands"))
	await h._save("tile_card_store_full")
	var kept_card := await _card(band, _store_row({}))
	h._assert_hud("a kept store of the selected band's own names it by band",
		kept_card.contains("Owner Ashfell") and not kept_card.contains("Falls in"))
	var foreign := await _card(band, _store_row({"stores_goods": false, "stored_weight": 0.0, "stored_goods": [],
		"has_store_owner": false, "store_capacity": 200.0}))
	h._assert_hud("another people's store (nothing published of it) stays as it was: no owner line",
		not foreign.contains("Owner") and not foreign.contains("Open to any"))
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
