extends RefCounted

## **LOGISTICS L3, PIECE 2 -- WHAT THE PLAYER DOES WITH A STORE** (#1077): stores as givers on the Supply sheet, `Fetch` on a store's
## tile card, the tribe store's goal sheet (from the tile card and from the tribe page's shared works), and the storehouse offers on the
## turn orb. One chapter of the `ui_preview` walk, appended LAST so no earlier frame moves.
##
## **FIXTURES ARE SHAPED FROM WHAT THE SIM SENDS**, not from what the code wants (piece 1 shipped a button that could never appear
## because its fixture set a flag the sim never sends that way): `open_stores` is `[{x, y, branch}]` and nothing else; a store's contents
## come from its tile improvement row (`stored_goods`, `stored_food`, `store_capacity`); `fetch_room` is a carry WEIGHT; a good's weight
## is the material catalogue's `carry_weight`, the world's item weight, or a unit of food. Every command line below is read off a REAL
## press (`InputProbe`) through `Main.format_supply_command`, the same builder the live client sends through.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"

const EXPECTED_CHECKPOINTS := 96
const BELIEF_BRANCH := "belief"
## The belief a monument's site asks, so the catalog marks its branch as a sacred one.
const SACRED_BELIEF := 5.0
const NARROW_CANVAS := Vector2i(1500, 900)
const WIDE_CANVAS := Vector2i(3840, 1050)
## The smallest window the page is held to.
const SMALL_CANVAS := Vector2i(1280, 720)
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
## `Main.EVENT_DOCK_OVERLAY`, restated so the harness and the client cannot publish different keys.
const EVENT_DOCK_OVERLAY := &"event_dock"
const BAR_ROWS_FEW := 2
const BAR_ROWS_MANY := 6
## Pixels of slack the rect checks allow for sub-pixel layout.
const RECT_EPSILON := 1.0
## The gap to the map a real press is aimed at, beside the page.
const MAP_PROBE_GAP := 24.0
const STRIP_TAB_PREFIX := "StageTab_"
## Gear the long store page holds besides every material.
const GEAR_GOODS := ["bow", "flint_knife", "sling", "digging_stick", "basket"]

var h

const NBSP := "\u00a0"
## The workers the wire says a standing store wants (`upkeepWorkersNeeded`), so the page and the tribe row both read `N of 3 workers`.
const UPKEEP_WORKERS := 3
## The turns a kept storehouse lasts once nobody works it, and the weight of the bands' own goods under a tribe store's roof.
const TURNS_IF_UNKEPT := 33
const SHELTERED_WEIGHT := 56.0
const BENCH_TOOL := "loom"
## The crew cap the wire publishes while a store is built (`buildersCap`).
const BUILD_CREW_CAP := 4
const FACTION := 0
const ASHFELL := 9401
const THORNHOLLOW := 9402
const LONE := 9403
const CAMP_X := 33
const CAMP_Y := 9
const HOUSE_X := 35
const HOUSE_Y := 9
const PIT_X := 36
const PIT_Y := 9
const FAR_X := 60
const GOODS_BRANCH := "goods_stores"
const FOOD_BRANCH := "food_stores"
const TRIBE_ID := 3
const TRIBE_NAME := "Redwater tribe"
const CHIEF := "Mara"
## The carry weight the band has room for this turn, and what a unit of each good weighs (hide 2, spears 1.5 as kit items do).
const FETCH_ROOM := 40.0
const HIDE_WEIGHT := 2.0
const ITEM_WEIGHT := 1.5

var _lines: Array = []

func _good(good: String, group: String, stock: float, extra: Dictionary = {}) -> Dictionary:
	var row := {"good": good, "group": group, "stock": stock, "use": 0.0, "net": 0.0, "forecast": stock, "runout": -1.0,
		"goal": 0.0, "goal_turns": false, "goal_value": 0, "hands": 0.0, "short": 0, "status": 6, "urgency": 2,
		"give_hungry": 0, "give_slipping": 0, "give_routine": 0, "people_without": 0.0,
		"made": [], "used": [], "sheltered": 0.0, "open": 0.0, "in_stores": 0.0}
	row.merge(extra, true)
	return row

## A band short of food, hide and spears, with an open storehouse and an open pit in reach, and a neighbour that can give too.
func _ashfell(open_stores: Array, tribe: bool = false, led: bool = false) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"entity": ASHFELL, "band_id": ASHFELL, "name": "Ashfell", "id": "Ashfell", "faction": FACTION,
		"current_x": CAMP_X, "current_y": CAMP_Y, "open_stores": open_stores, "fetch_room": FETCH_ROOM,
		"carry_fodder_weight": 1.0, "open_asks": [], "transfer_crossings": [], "storage_saves": [],
		"pooling_links": [{"band_id": THORNHOLLOW, "distance_tiles": 2}]}, true)
	band["store_rows"] = [
		_good("provisions", "food", 8.0, {"short": 22, "status": 1, "urgency": 1, "runout": 1.0}),
		_good("hide", "material", 2.0, {"short": 10, "status": 1, "goal": 12.0}),
		_good("spears", "kit", 1.0, {"short": 3, "status": 1, "goal": 4.0, "hands": 4.0}),
	]
	if tribe:
		band.merge({"tribe_id": TRIBE_ID, "tribe_name": TRIBE_NAME, "tribe_member_bands": [ASHFELL],
			"tribe_member_names": ["Ashfell"], "tribe_levy_ceiling": 3, "tribe_works": [], "tribe_proposal": {},
			"tribe_leader_name": CHIEF}, true)
		if led:
			# SETTLED into the tribe post: the band itself has no leader of its own, the tribe publishes one.
			band.merge({"tribe_leader_kind": 1, "tribe_leader_id": 7}, true)
	return band

func _neighbour() -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"entity": THORNHOLLOW, "band_id": THORNHOLLOW, "name": "Thornhollow", "id": "Thornhollow", "faction": FACTION,
		"current_x": CAMP_X + 2, "current_y": CAMP_Y + 1, "open_stores": [], "open_asks": [], "transfer_crossings": [],
		"storage_saves": [], "pooling_links": [{"band_id": ASHFELL, "distance_tiles": 2}]}, true)
	var give := {"give_hungry": 30, "give_slipping": 30, "give_routine": 30}
	band["store_rows"] = [_good("hide", "material", 40.0, give), _good("spears", "kit", 12.0, give),
		_good("provisions", "food", 90.0, give)]
	return band

## A storehouse row as the sim sends it for our people: a weight capacity, goods, no owner (the owner walked away).
func _house(extra: Dictionary = {}) -> Dictionary:
	var row := {"tile_x": HOUSE_X, "tile_y": HOUSE_Y, "branch": GOODS_BRANCH, "current_rung": "goods_stores:storehouse",
		"is_queued": false, "build_turns_remaining": -1, "builders_staffed": 0, "builders_cap": 0,
		"upkeep_workers_needed": UPKEEP_WORKERS, "own_people": true,
		"stores_goods": true, "store_capacity": 200.0, "stored_weight": 56.0, "stored_food": 0.0,
		"stored_goods": [{"good": "hide", "group": "material", "amount": 15.0}, {"good": "spears", "group": "kit", "amount": 8.0}],
		"has_store_owner": false, "store_owner_band": 0, "store_in_reach": false, "store_spoiled": 0.0,
		"turns_until_lost": 12, "store_life_left": 0.9, "has_owner_tribe": false, "owner_tribe": 0, "open_to_people": true, "store_goals": []}
	row.merge(extra, true)
	return row

func _pit(extra: Dictionary = {}) -> Dictionary:
	var row := _house({"tile_x": PIT_X, "branch": FOOD_BRANCH, "current_rung": "food_stores:storage_pit", "stores_goods": false,
		"stored_goods": [], "stored_weight": 0.0, "stored_food": 90.0, "store_capacity": 200.0})
	row.merge(extra, true)
	return row

func _refs() -> Array:
	return [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH}, {"x": PIT_X, "y": PIT_Y, "branch": FOOD_BRANCH}]

func _rungs() -> Array:
	# Each branch's ROOT rung is what a hex with no store stands at, as the catalog publishes it: `No store`.
	return [
		_rung("food_stores:unstored", FOOD_BRANCH, 1, "No store", "", ""),
		_rung("goods_stores:unstored", GOODS_BRANCH, 1, "No store", "", ""),
		_rung("food_stores:storage_pit", FOOD_BRANCH, 2, "Storage pit", "dig", "food_stores:unstored"),
		_rung("goods_stores:storehouse", GOODS_BRANCH, 2, "Storehouse", "stow", "goods_stores:unstored"),
	]

## The id made into a title, as the server's `display_name` is (`food_stores:unstored` -> `Unstored`); the rung's `label` is the word shown.
static func _title_of_key(key: String) -> String:
	var words: PackedStringArray = []
	for word in key.get_slice(":", 1).split("_", false):
		words.append(word.substr(0, 1).to_upper() + word.substr(1))
	return " ".join(words)

func _rung(key: String, branch: String, order: int, display: String, verb: String, requires: String) -> Dictionary:
	return {"rung_key": key, "branch": branch, "order": order, "display_name": _title_of_key(key), "label": display,
		"label_fallback": display.to_lower(), "verb": verb, "source_kind": "tile", "unlock_knowledge": "storage",
		"requires_rung": requires, "earns_knowledge": "", "work_cost": 60.0, "build_material_cost": 0.0, "build_material_id": "",
		"max_builders": 3, "upkeep_work_per_turn": 0.5, "min_belief": 0.0}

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

func _meta_values(root: Node, meta: String) -> Array:
	return _find_all_meta(root, meta).map(func(node: Node) -> Variant: return node.get_meta(meta))

## A REAL press: hover, press and release at the control's centre through the viewport's own dispatch.
func _press(control: Control, shift: bool = false) -> void:
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), control.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at, shift)
	InputProbe.release_left(h.get_viewport(), at, shift)

func _stage(bands: Array, rows: Array) -> void:
	h._hud.update_band_alerts(bands)
	h._hud.update_tile_improvements(rows)
	h._hud.update_intensification([{"faction": FACTION, "knowledges": {"storage": 1.0}}])

func _line_of(payload: Dictionary) -> String:
	return String(MAIN_SCRIPT.format_supply_command(payload).get("line", ""))

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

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
	panel.set_dock(SIDE_BOTTOM)
	h._hud.update_ladder_rungs(_rungs())
	h._hud.update_ladder_branches([
		{"branch": FOOD_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": GOODS_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
	])
	# The weights the sheet carries a fetch by: hide 2, every other material 1, a kit item 1.5, a unit of food 1.
	var weights: Array = [{"id": "hide", "carry_weight": HIDE_WEIGHT}]
	for good in _twenty_goods():
		if good == "hide":
			continue
		weights.append({"id": good, "carry_weight": 1.0})
	for good in EXTRA_MATERIALS:
		weights.append({"id": good, "carry_weight": 1.0})
	MaterialCarry.set_catalogue(weights)
	MaterialCarry.set_item_weight(ITEM_WEIGHT)
	h._hud.supply_command_requested.connect(func(payload: Dictionary) -> void: _lines.append(_line_of(payload)))
	await _sheet_with_stores()
	await _lone_band()
	await _fetch_on_the_tile_card()
	await _unrowed()
	await _goal_sheet()
	await _full_list()
	await _store_page_states()
	await _store_page_scroll()
	await _store_page_on_stage()
	await _store_page_event_bar()
	await _build_sheet_states()
	await _offers()
	await _tribe_offer_wording()
	await _falling_store_rows()

# ---- 1. THE SUPPLY SHEET: STORES AS GIVERS -------------------------------------------------------------------------

func _sheet_with_stores() -> void:
	var band := _ashfell(_refs())
	var roster := [band, _neighbour()]
	_stage(roster, [_house(), _pit()])
	h._hud._supply.refresh(roster, 1)
	h._hud._bandpanel.render_band(band)
	h._hud._supply.open_sheet(band, SupplyController.MODE_SUPPLY, "provisions")
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	var stores := _find_all_meta(sheet, "supply_store")
	h._assert_hud("the sheet lists the open pit as the first giver, named by kind and distance (%s)" % _texts(sheet),
		stores.size() == 1 and _texts(stores[0]).begins_with("Storage pit · 3 hexes") and _find_all_meta(sheet, "supply_giver").size() == 1)
	h._assert_hud("…stores come before the neighbour in the list",
		sheet.find_children("*", "PanelContainer", true, false).filter(func(n): return n.has_meta("supply_store") or n.has_meta("supply_giver")).map(
			func(n): return n.has_meta("supply_store")) == [true, false])
	var info := _find_all_meta(sheet, "supply_store_info")[0] as Label
	h._assert_hud("the pit holds 90 but the band can carry 40: the limit is said (%s)" % info.text,
		info.text == "Your band can carry 40 more this turn" and info.get_theme_color("font_color") == HudStyle.WARN)
	await h._save("fetch_sheet_pit_limit")
	# A store that does not bind says what it holds.
	h._hud._supply.close_sheet()
	h._hud._supply.open_sheet(band, SupplyController.MODE_SUPPLY, "spears")
	await h._settle()
	var spear_info := _find_all_meta(sheet, "supply_store_info")[0] as Label
	var spear_noun := HudStoresVocab.count_label("spears", 8, h._hud._supply._names, h._hud._supply.count_names())
	h._assert_hud("a store inside the pack's room says `Holds 8 %s` (%s)" % [spear_noun, spear_info.text], spear_info.text == "Holds 8 " + spear_noun)
	h._assert_hud("…named `Storehouse · 2 hexes`", _texts(_find_all_meta(sheet, "supply_store")[0]).begins_with("Storehouse · 2 hexes"))
	# FILL EVERY NEED draws stores first and shares the pack: food 22 (room 40 -> 18 left), hide 9 of its 10 (18 / 2), no spears.
	var fill_all := _find_all_meta(sheet, "supply_fill_all")[0] as Button
	_press(fill_all)
	await h._settle()
	var amounts: Dictionary = sheet.amounts()
	var pit_key := SupplyPlan.store_key({"x": PIT_X, "y": PIT_Y, "branch": FOOD_BRANCH})
	var house_key := SupplyPlan.store_key({"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH})
	h._assert_hud("Fill every need takes the 22 food from the pit and the hide from the storehouse up to the pack (%s)" % str(amounts),
		int((amounts.get("provisions", {}) as Dictionary).get(pit_key, 0)) == 22
		and int((amounts.get("hide", {}) as Dictionary).get(house_key, 0)) == 9
		and int((amounts.get("hide", {}) as Dictionary).get(THORNHOLLOW, 0)) == 1
		and not (amounts.get("spears", {}) as Dictionary).has(house_key)
		and int((amounts.get("spears", {}) as Dictionary).get(THORNHOLLOW, 0)) == 3)
	var plan_weight := 22.0 + 9.0 * HIDE_WEIGHT
	h._assert_hud("…and never past the room: %s of %s" % [plan_weight, FETCH_ROOM], plan_weight <= FETCH_ROOM)
	_lines.clear()
	var move := _find_all_meta(sheet, "supply_move")[0] as Button
	_press(move)
	await h._settle()
	var want_pit := "supply_move 0 store %d %d %s %d provisions 22" % [PIT_X, PIT_Y, FOOD_BRANCH, ASHFELL]
	var want_house := "supply_move 0 store %d %d %s %d hide 9" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH, ASHFELL]
	h._assert_hud("a REAL press on Move sends the fetches in the store form (%s)" % str(_lines),
		_lines.has(want_pit) and _lines.has(want_house)
		and _lines.has("supply_move 0 %d %d hide 1" % [THORNHOLLOW, ASHFELL])
		and _lines.has("supply_move 0 %d %d spears 3" % [THORNHOLLOW, ASHFELL]))
	h._assert_hud("…and the dock echoes a fetch as `Fetching 22 food from a storage pit to Ashfell`",
		String(MAIN_SCRIPT.format_supply_command({"verb": "supply_move", "faction": 0, "store": {"x": PIT_X, "y": PIT_Y, "branch": FOOD_BRANCH},
			"to": ASHFELL, "good": "provisions", "amount": 22, HudStoresVocab.KEY_FROM_NAME: "storage pit",
			HudStoresVocab.KEY_TO_NAME: "Ashfell", HudStoresVocab.KEY_GOOD_NAME: "22 food"})["message"]) == "Fetching 22 food from a storage pit to Ashfell")
	# The stepper at the pack's edge: the + stops at the cap and the limit reads 0 more.
	h._hud._supply.open_sheet(band, SupplyController.MODE_SUPPLY, "provisions")
	await h._settle()
	var more := _find_all_meta(sheet, "supply_more")
	var store_more: Button = null
	for node in more:
		if SupplyPlan.is_store_key(node.get_meta("supply_more")):
			store_more = node as Button
	for _step in range(int(FETCH_ROOM) + 5):
		if store_more != null and not store_more.disabled:
			store_more.pressed.emit()
			await h._settle()
			store_more = null
			for node in _find_all_meta(sheet, "supply_more"):
				if SupplyPlan.is_store_key(node.get_meta("supply_more")):
					store_more = node as Button
	h._assert_hud("stepping the pit up stops at the 40 the pack can carry (%s)" % str(sheet.amounts()),
		int((sheet.amounts().get("provisions", {}) as Dictionary).get(pit_key, 0)) == int(FETCH_ROOM) and store_more != null and store_more.disabled)
	h._assert_hud("…and then says the band is carrying all it can", (_find_all_meta(sheet, "supply_store_info")[0] as Label).text == "Your band is carrying all it can this turn")
	await h._save("fetch_sheet_pack_full")
	h._hud._supply.close_sheet()

# ---- 2. A BAND WITH NO NEIGHBOUR BUT AN OPEN STORE ----------------------------------------------------------------

func _lone_band() -> void:
	var lone := _ashfell(_refs())
	lone.merge({"entity": LONE, "band_id": LONE, "name": "Lonefell", "id": "Lonefell", "pooling_links": []}, true)
	lone["store_rows"] = [_good("hide", "material", 14.0, {"goal": 12.0})]
	h._hud.update_tile_improvements([_house()])
	h._hud._supply.refresh([lone], 1)
	h._assert_hud("a band with no neighbour but an open store holding the good has a way to the sheet",
		SupplyController.row_outcome(lone, "hide", [lone]) == SupplyController.OUTCOME_SUPPLY)
	var closed_band := lone.duplicate(true)
	closed_band["open_stores"] = []
	h._assert_hud("…and the same band with no open store has none",
		SupplyController.row_outcome(closed_band, "hide", [closed_band]) == SupplyController.OUTCOME_NOTHING)
	h._hud._supply.open_row(lone, "hide", Callable())
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	h._assert_hud("…and the sheet opens on the store alone (%s)" % _texts(sheet),
		h._hud._supply.is_sheet_open() and _find_all_meta(sheet, "supply_store").size() == 1 and _find_all_meta(sheet, "supply_giver").is_empty()
		and not _texts(sheet).contains("None of your bands"))
	await h._save("fetch_sheet_no_neighbour")
	h._hud._supply.close_sheet()

# ---- 3. FETCH ON THE TILE CARD --------------------------------------------------------------------------------------

func _card(band: Dictionary, rows: Array, x: int, y: int) -> void:
	h._hud._supply.close_sheet()
	# A crew a page sent is held as pending until the sim answers; each card starts from the published rows alone.
	h._hud._band_labor._pending_labor.clear()
	_stage([band, _neighbour()], rows)
	h._hud._supply.refresh([band, _neighbour()], 1)
	h._hud._bandpanel.render_band(band)
	h._show_tile({"x": x, "y": y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0, "relative_height": 6})
	await h._settle()

## The store page on the improvement at (x, y, branch), opened the way the card's line does (`open_tile_compose` routes a standing
## improvement to its page), and left open.
func _page_at(x: int, y: int, branch: String) -> StorePage:
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), branch)
	await h._settle()
	return h._hud._supply.store_sheet()

## The Fetch buttons on that store's page: the footer shows one exactly where the card used to.
## The tile card's text as `Vector2i(lines in the text, lines drawn)`: equal when no row wrapped.
func _card_wrap() -> Vector2i:
	var detail: RichTextLabel = h._hud.tile_detail
	var squeezed := String(detail.get_parsed_text()).strip_edges()
	return Vector2i(squeezed.split("\n").size(), detail.get_line_count())

func _fetches(x: int, y: int, branch: String) -> Array:
	var page := await _page_at(x, y, branch)
	return _find_all_meta(page, "store_fetch")

func _fetch_on_the_tile_card() -> void:
	await _card(_ashfell(_refs()), [_house(), _pit()], HOUSE_X, HOUSE_Y)
	var fetch := await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("an open store the open band lists, holding something it uses, shows `Fetch` on its page",
		fetch.size() == 1 and (fetch[0] as Button).text == "Fetch" and (fetch[0] as Button).is_visible_in_tree())
	await h._save("store_page_fetch")
	_press(fetch[0] as Button)
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	h._assert_hud("a REAL press on Fetch opens the Supply sheet on that store's goods (%s)" % _texts(sheet).substr(0, 160),
		h._hud._supply.is_sheet_open() and sheet.good() == "hide" and _texts(sheet).contains("Supply · Ashfell")
		and _find_all_meta(sheet, "supply_need").map(func(n): return String(n.get_meta("supply_need"))) == ["hide", "spears"]
		and _find_all_meta(sheet, "supply_store").size() == 1)
	await h._save("fetch_sheet_from_card")
	h._hud._supply.close_sheet()
	# No Fetch where the band does not list the store, where it holds nothing, or where the band uses none of it.
	await _card(_ashfell([]), [_house(), _pit()], HOUSE_X, HOUSE_Y)
	h._assert_hud("a band that does not list the store gets no Fetch", (await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)).is_empty())
	await _card(_ashfell(_refs()), [_house({"stored_goods": [], "stored_weight": 0.0})], HOUSE_X, HOUSE_Y)
	h._assert_hud("an empty store gets no Fetch", (await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)).is_empty())
	await _card(_ashfell(_refs()), [_house({"stored_goods": [{"good": "wood", "group": "material", "amount": 9.0}]})], HOUSE_X, HOUSE_Y)
	h._assert_hud("a store holding only a good the band has never held still shows `Fetch`", (await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)).size() == 1)
	await _card(_ashfell(_refs()), [_house(), _pit()], PIT_X, PIT_Y)
	h._assert_hud("the pit's card offers its own Fetch (food)", (await _fetches(PIT_X, PIT_Y, FOOD_BRANCH)).size() == 1)

# ---- 3b. A GOOD THE BAND HAS NEVER HELD --------------------------------------------------------------------------

## Ashfell with nothing short and a stores row for food and hide only: no row for spears.
func _calm() -> Dictionary:
	var band := _ashfell(_refs())
	band["store_rows"] = [_good("provisions", "food", 80.0, {"goal": 40.0}), _good("hide", "material", 14.0, {"goal": 10.0})]
	return band

func _unrowed() -> void:
	var band := _calm()
	await _card(band, [_house()], HOUSE_X, HOUSE_Y)
	var fetch := await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a band with nothing short still gets `Fetch` on a store holding hide and spears", fetch.size() == 1)
	_press(fetch[0] as Button)
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	var needs := _find_all_meta(sheet, "supply_need").map(func(n): return String(n.get_meta("supply_need")))
	h._assert_hud("the sheet lists everything the store holds, most held first, row or no row (%s)" % str(needs),
		sheet.is_open() and needs == ["hide", "spears"] and sheet.good() == "hide")
	var supply: SupplyController = h._hud._supply
	var hide_noun := HudStoresVocab.count_label("hide", 15, supply._names, supply.count_names())
	var spear_noun := HudStoresVocab.count_label("spears", 8, supply._names, supply.count_names())
	var head_of := func() -> String: return String(_find_all_meta(sheet, "supply_head")[0].get_meta("supply_head"))
	h._assert_hud("a good with a row, not short: the head says what the store holds (%s)" % head_of.call(),
		head_of.call() == "The storehouse holds 15 %s" % hide_noun)
	var spear_need: Button = _find_all_meta(sheet, "supply_need").filter(func(n): return n.get_meta("supply_need") == "spears")[0]
	h._assert_hud("…and the left figure is the held count (%s)" % _texts(spear_need), _texts(spear_need).contains("8") and not _texts(spear_need).contains("short"))
	_press(spear_need)
	await h._settle()
	h._assert_hud("a REAL press on Spears (no row) picks it; the head reads `The storehouse holds 8 %s` (%s)" % [spear_noun, head_of.call()],
		sheet.good() == "spears" and head_of.call() == "The storehouse holds 8 %s" % spear_noun
		and not head_of.call().contains("short") and not head_of.call().contains("covered"))
	h._assert_hud("…the neighbour is not offered, only the store (%d givers, %d stores)" % [_find_all_meta(sheet, "supply_giver").size(), _find_all_meta(sheet, "supply_store").size()],
		_find_all_meta(sheet, "supply_giver").is_empty() and _find_all_meta(sheet, "supply_store").size() == 1)
	h._assert_hud("…and no `Fill every need`, one `Take all`",
		_find_all_meta(sheet, "supply_fill_all").is_empty() and _find_all_meta(sheet, "supply_fill_good").size() == 1
		and (_find_all_meta(sheet, "supply_fill_good")[0] as Button).text == "Take all")
	await h._save("fetch_unrowed_spears")
	_press(_find_all_meta(sheet, "supply_fill_good")[0] as Button)
	await h._settle()
	h._assert_hud("a REAL press on Take all plans the 8 the store holds (%s)" % str(sheet.amounts()),
		int((sheet.amounts().get("spears", {}) as Dictionary).get(SupplyPlan.store_key({"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH}), 0)) == 8)
	_lines.clear()
	_press(_find_all_meta(sheet, "supply_move")[0] as Button)
	await h._settle()
	h._assert_hud("a REAL press on Move sends the fetch for spears (%s)" % str(_lines),
		_lines == ["supply_move 0 store %d %d %s %d spears 8" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH, ASHFELL]])
	# A store holding ONLY a good the band has never held.
	var only := _house({"stored_goods": [{"good": "spears", "group": "kit", "amount": 8.0}], "stored_weight": 8.0})
	await _card(band, [only], HOUSE_X, HOUSE_Y)
	fetch = await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a store holding only spears still shows `Fetch` to a band with no spears row", fetch.size() == 1)
	await h._save("fetch_unrowed_only_store")
	# A good that IS short still offers the neighbour and keeps both fill buttons (the present behaviour).
	await _card(_ashfell(_refs()), [_house()], HOUSE_X, HOUSE_Y)
	_press((await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH))[0] as Button)
	await h._settle()
	h._assert_hud("a short good on a store focus keeps the neighbour and `Fill every need`",
		not _find_all_meta(sheet, "supply_giver").is_empty() and not _find_all_meta(sheet, "supply_fill_all").is_empty())
	h._hud._supply.close_sheet()
	await _fills_and_stale_picks()

## Fill every need fills the SHORT goods only: a pick on a good the store holds that is not short stays. And a pick the next turn
## cannot honour (the store holds less now, or the good is gone) is clamped or dropped, so Move counts only what it sends.
func _fills_and_stale_picks() -> void:
	var held := [{"good": "hide", "group": "material", "amount": 15.0}, {"good": "spears", "group": "kit", "amount": 8.0},
		{"good": "wood", "group": "material", "amount": 9.0}]
	var house := _house({"stored_goods": held})
	await _card(_ashfell(_refs()), [house], HOUSE_X, HOUSE_Y)
	_press((await _fetches(HOUSE_X, HOUSE_Y, GOODS_BRANCH))[0] as Button)
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	var house_key := SupplyPlan.store_key({"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH})
	sheet.amounts()["wood"] = {house_key: 4}
	_press(_find_all_meta(sheet, "supply_fill_all")[0] as Button)
	await h._settle()
	h._assert_hud("Fill every need on a store keeps the pick on a good that is not short (%s)" % str(sheet.amounts()),
		int((sheet.amounts().get("wood", {}) as Dictionary).get(house_key, 0)) == 4
		and int((sheet.amounts().get("hide", {}) as Dictionary).get(house_key, 0)) > 0)
	# A turn passes with the sheet open: the store now holds 2 hide and no wood.
	var drained := _house({"stored_goods": [{"good": "hide", "group": "material", "amount": 2.0}, {"good": "spears", "group": "kit", "amount": 8.0}]})
	_stage([_ashfell(_refs()), _neighbour()], [drained])
	h._hud._supply.refresh([_ashfell(_refs()), _neighbour()], 2)
	await h._settle()
	h._assert_hud("a pick on a store that now holds less is clamped to what is left, and one on a good it no longer holds is dropped (%s)" % str(sheet.amounts()),
		int((sheet.amounts().get("hide", {}) as Dictionary).get(house_key, 0)) == 2 and not sheet.amounts().has("wood"))
	h._hud._supply.close_sheet()

# ---- 4. THE TRIBE STORE'S GOALS -------------------------------------------------------------------------------------

func _twenty_goods() -> Array:
	return ["hide", "spears", "wood", "fibre", "bone", "stone", "cordage", "leather", "timber", "clay", "baskets", "hoes", "axes",
		"sleds", "clubs", "nets", "flint", "reed", "sinew", "antler"]

## Materials the catalogue knows that no fixture store holds: the picker's long list (with the equipment roster's items).
const EXTRA_MATERIALS := ["ash", "bark", "charcoal", "chert", "feather", "gut", "horn", "ochre", "pitch", "resin", "salt", "shell",
	"tallow", "tusk"]

func _full_store() -> Dictionary:
	var held: Array = []
	var amount := 30.0
	for good in _twenty_goods():
		held.append({"good": good, "group": "material", "amount": amount})
		amount -= 1.0
	return _house({"stored_goods": held, "stored_weight": 190.0, "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"open_to_people": true, "turns_until_lost": -1, "turns_if_unkept": TURNS_IF_UNKEPT,
		"store_goals": [{"good": "hide", "value": 20}, {"good": "wood", "value": 0}, {"good": "ember", "value": 5}]})

func _goal_sheet() -> void:
	var band := _ashfell(_refs(), true, true)
	await _card(band, [_full_store()], HOUSE_X, HOUSE_Y)
	h._assert_hud("the tile card carries no Fetch or Goals button any more",
		_find_all_meta(h._hud, "store_fetch").is_empty() and _find_all_meta(h._hud, "store_goals").is_empty())
	_lines.clear()
	var sheet: StorePage = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("the card's door opens the store page on the stage and Esc's claimant is the stage's Back",
		sheet.is_open() and h._hud.stage().is_showing(HudStageVocab.ID_STORE) and not h._hud.is_supply_sheet_open()
		and MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, h._hud.is_stage_open(), false,
			h._hud.is_supply_sheet_open(), false) == MAIN_SCRIPT.ESC_STAGE_BACK)
	var rows := _meta_values(sheet, "store_goal_row")
	h._assert_hud("every good has its row, the 20 held first and the goal-only one next (%d)" % rows.size(),
		rows.size() >= 30 and rows.slice(0, 20).all(func(good): return _twenty_goods().has(good)) and rows[20] == "ember")
	h._assert_hud("…titled `Storehouse · 190 / 200` (%s)" % str(_meta_values(sheet, "store_goal_title")),
		_meta_values(sheet, "store_goal_title") == ["Storehouse · 190 / 200"])
	var faces := {}
	for node in _find_all_meta(sheet, "store_goal_row"):
		var value := _find_all_meta(node, "store_goal_value")
		faces[String(node.get_meta("store_goal_row"))] = String(value[0].get_meta("store_goal_value")) if not value.is_empty() else ""
	h._assert_hud("an unset goal reads Any, a goal of 0 reads None, a goal reads its number (%s %s %s)" % [faces["spears"], faces["wood"], faces["hide"]],
		faces["spears"] == "Any" and faces["wood"] == "None" and faces["hide"] == "20" and faces["ember"] == "5")
	var scroll := _find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer
	var card_rect := (scroll.get_parent().get_parent() as Control).get_global_rect()
	h._assert_hud("the full list scrolls inside a card that fits the screen (%s in %s)" % [card_rect, h.get_viewport().get_visible_rect().size],
		scroll.get_v_scroll_bar().max_value > scroll.size.y
		and card_rect.end.y <= h.get_viewport().get_visible_rect().size.y and card_rect.position.y >= 0.0)
	await h._save("store_goal_sheet_full")
	# SHIFT IS READ AT PRESS TIME: the sheet was built with no Shift held, a Shift-click steps by the big step, and the next plain
	# click (on the rebuilt row) steps by one.
	_lines.clear()
	_press(_find_all_meta(sheet, "store_goal_more").filter(func(n): return n.get_meta("store_goal_more") == "wood")[0], true)
	await h._settle()
	h._assert_hud("a Shift-click steps by %d though Shift went down after the row was built (%s)" % [HudStoresVocab.STEP_SHIFT, str(_lines)],
		_lines == ["store_goal 0 %d %d %s wood %d" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH, HudStoresVocab.STEP_SHIFT]])
	_lines.clear()
	_press(_find_all_meta(sheet, "store_goal_more").filter(func(n): return n.get_meta("store_goal_more") == "wood")[0])
	await h._settle()
	h._assert_hud("…and the next plain click steps by one (%s)" % str(_lines),
		_lines == ["store_goal 0 %d %d %s wood %d" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH, HudStoresVocab.STEP_SHIFT + 1]])
	_lines.clear()
	# THE STEPPERS, by real presses.
	_press(_find_all_meta(sheet, "store_goal_more").filter(func(n): return n.get_meta("store_goal_more") == "spears")[0])
	await h._settle()
	h._assert_hud("+ from Any lands one step above what is held (29) and sends `store_goal` (%s)" % str(_lines),
		_lines == ["store_goal 0 %d %d %s spears 30" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH]])
	_lines.clear()
	_press(_find_all_meta(sheet, "store_goal_less").filter(func(n): return n.get_meta("store_goal_less") == "hide")[0])
	await h._settle()
	h._assert_hud("− on a goal of 20 sends 19 and the face follows at once (%s)" % str(_lines),
		_lines == ["store_goal 0 %d %d %s hide 19" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH]])
	_lines.clear()
	_press(_find_all_meta(sheet, "store_goal_any").filter(func(n): return n.get_meta("store_goal_any") == "hide")[0])
	await h._settle()
	h._assert_hud("Any is the way back: `... hide clear` (%s)" % str(_lines),
		_lines == ["store_goal 0 %d %d %s hide clear" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH]])
	h._assert_hud("…and the dock echoes it in words",
		String(MAIN_SCRIPT.format_supply_command({"verb": "store_goal", "faction": 0, "x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH,
			"good": "hide", "clear": true, HudStoresVocab.KEY_BAND_NAME: "Storehouse", HudStoresVocab.KEY_GOOD_NAME: "hides"})["message"])
			== "Storehouse takes any hides again")
	_lines.clear()
	# FROM ANY, "-" keeps the good out: a held good with no goal goes straight to None.
	_press(_find_all_meta(sheet, "store_goal_less").filter(func(n): return n.get_meta("store_goal_less") == "fibre")[0])
	await h._settle()
	h._assert_hud("− from Any on a held good (fibre, 27 held) sends 0 (None) in one press (%s)" % str(_lines),
		_lines == ["store_goal 0 %d %d %s fibre 0" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH]])
	_lines.clear()
	var ember_row: Control = _find_all_meta(sheet, "store_goal_row").filter(func(n): return n.get_meta("store_goal_row") == "ember")[0]
	(_find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer).ensure_control_visible(ember_row)
	await h._settle()
	await h._save("store_goal_sheet_scrolled")
	_press(_find_all_meta(sheet, "store_goal_less").filter(func(n): return n.get_meta("store_goal_less") == "ember")[0])
	for _i in range(6):
		await h._settle()
		var less := _find_all_meta(sheet, "store_goal_less").filter(func(n): return n.get_meta("store_goal_less") == "ember")
		if not less.is_empty() and not (less[0] as Button).disabled:
			(_find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer).ensure_control_visible(
				_find_all_meta(sheet, "store_goal_row").filter(func(n): return n.get_meta("store_goal_row") == "ember")[0])
			await h._settle()
			_press(less[0] as Button)
	await h._settle()
	h._assert_hud("a goal stepped down to 0 reads None and the − stops there",
		_lines.back() == "store_goal 0 %d %d %s ember 0" % [HOUSE_X, HOUSE_Y, GOODS_BRANCH])
	h._hud._supply.close_sheet()
	h._assert_hud("Esc's claimant closes the sheet", not sheet.is_open() and not h._hud.is_supply_sheet_open())
	# LEADERLESS: the steppers are absent, not disabled, and the sheet says why.
	var chiefless := _ashfell(_refs(), true, false)
	await _card(chiefless, [_full_store()], HOUSE_X, HOUSE_Y)
	sheet = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a tribe with no leader gets every good as a row but no steppers (%s)" % _texts(sheet).substr(0, 120),
		_find_all_meta(sheet, "store_goal_row").size() >= 21 and _find_all_meta(sheet, "store_goal_more").is_empty()
		and _find_all_meta(sheet, "store_goal_less").is_empty() and _find_all_meta(sheet, "store_goal_any").is_empty()
		and _texts(sheet).contains("Goals need a leader, and the tribe has none yet."))
	await h._save("store_goal_sheet_no_leader")
	h._hud._supply.close_sheet()
	# A store that is not the tribe's has no Goals.
	await _card(band, [_house()], HOUSE_X, HOUSE_Y)
	sheet = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a store nobody owns lists what it holds and has no goals to set",
		_find_all_meta(sheet, "store_goal_more").is_empty() and _find_all_meta(sheet, "store_goal_hint").is_empty()
		and not _find_all_meta(sheet, "store_goal_row").is_empty())
	h._hud._supply.close_sheet()
	# THE TRIBE PAGE'S SHARED WORKS ROW.
	band["tribe_works"] = [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "goods_stores:storehouse",
		"priority": "normal", "bands": [ASHFELL], "workers": 2}]
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var row_open := _find_all_meta(_panel(), "tribe_work_open")
	h._assert_hud("the tribe page's shared works row for its store wears `Open`",
		row_open.size() == 1 and (row_open[0] as Button).is_visible_in_tree() and (row_open[0] as Button).text == "Open"
		and _find_all_meta(_panel(), "tribe_work_goals").is_empty())
	await h._save("tribe_works_open_row")
	_press(row_open[0] as Button)
	await h._settle()
	h._assert_hud("…and a REAL press opens the same store page", sheet.is_open() and _find_all_meta(sheet, "store_goal_row").size() >= 30)
	h._hud._supply.close_sheet()
	await _shared_work_row_click(band)

## A PRESS ON A SHARED WORK'S ROW only goes to its hex (centre and select); `Open` is what opens, the store page or, for a work with no page,
## its crew sheet; a road has neither. Its buttons do only their own.
func _shared_work_row_click(band: Dictionary) -> void:
	var road_x := CAMP_X + 1
	band["tribe_works"] = [
		{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "goods_stores:storehouse",
			"priority": "normal", "bands": [ASHFELL], "workers": 2},
		{"x": road_x, "y": CAMP_Y, "branch": "route", "target_rung": "", "priority": "normal", "bands": [ASHFELL], "workers": 1}]
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var focused: Array = []
	var sheets: Array = []
	var commands: Array = []
	var panel_node = h._hud._bandpanel
	panel_node.alert_focus_requested.connect(func(x: int, y: int) -> void: focused.append(Vector2i(x, y)))
	panel_node.tribe_work_sheet_requested.connect(func(tribe: int, x: int, y: int, branch: String) -> void: sheets.append([tribe, x, y, branch]))
	panel_node.tribe_command_requested.connect(func(payload: Dictionary) -> void: commands.append(payload))
	var rows := _find_all_meta(_panel(), "tribe_work_row")
	h._assert_hud("two shared works draw two rows", rows.size() == 2)
	var store_row: Control = rows[0]
	var road_row: Control = rows[1]
	var titles := _texts(store_row)
	h._assert_hud("the store's row is named for the thing, `Storehouse (%d, %d)`, with its state under it (%s)" % [HOUSE_X, HOUSE_Y, titles],
		titles.contains("Storehouse (%d, %d)" % [HOUSE_X, HOUSE_Y]) and not titles.contains("Goods stores") and titles.contains("stored"))
	h._assert_hud("a work's row shows a hand cursor", store_row.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND)
	var edge := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		store_row.get_global_rect().position + Vector2(24.0, store_row.size.y / 2.0))
	InputProbe.hover(h.get_viewport(), edge)
	InputProbe.press_left(h.get_viewport(), edge)
	InputProbe.release_left(h.get_viewport(), edge)
	await h._settle()
	h._assert_hud("a real press on the name of the store's row (not its buttons) goes to its hex (%s)" % [focused],
		focused == [Vector2i(HOUSE_X, HOUSE_Y)])
	h._assert_hud("…and opens nothing: no tribe sheet, no store page on the stage (%s)" % [sheets],
		sheets.is_empty() and not h._hud.stage().is_open(HudStageVocab.ID_STORE))
	h._assert_hud("the row's hover says `Go to this tile.`", store_row.tooltip_text == "Go to this tile.")
	focused.clear()
	# An open store page stays as it is when a row is pressed.
	h._hud._supply.open_store_page(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	await h._settle()
	InputProbe.hover(h.get_viewport(), edge)
	InputProbe.press_left(h.get_viewport(), edge)
	InputProbe.release_left(h.get_viewport(), edge)
	await h._settle()
	h._assert_hud("a row press leaves an open store page as it is", focused == [Vector2i(HOUSE_X, HOUSE_Y)]
		and h._hud.stage().is_showing(HudStageVocab.ID_STORE))
	focused.clear()
	h._hud._supply.close_sheet()
	h._hud._drawercompose.close_compose_sheet()
	# The road row sits below the fold when both works are listed, so it is pressed with only it listed.
	var both: Array = band["tribe_works"]
	band["tribe_works"] = [both[1]]
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	road_row = _find_all_meta(_panel(), "tribe_work_row")[0]
	var road_edge := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		road_row.get_global_rect().position + Vector2(24.0, road_row.size.y / 2.0))
	InputProbe.hover(h.get_viewport(), road_edge)
	InputProbe.press_left(h.get_viewport(), road_edge)
	InputProbe.release_left(h.get_viewport(), road_edge)
	await h._settle()
	h._assert_hud("a road's row goes to its hex and opens no sheet (%s / %s)" % [focused, sheets],
		focused == [Vector2i(road_x, CAMP_Y)] and sheets.is_empty())
	h._assert_hud("…and a road has no `Open`", _find_all_meta(road_row, "tribe_work_open").is_empty()
		and _find_all_meta(road_row, "tribe_work_open_sheet").is_empty())
	focused.clear()
	# A work with no page but a crew sheet: its row only goes to the hex, `Open` opens the sheet.
	var dig_x := CAMP_X + 2
	band["tribe_works"] = [{"x": dig_x, "y": CAMP_Y, "branch": "dig", "target_rung": "", "priority": "normal", "bands": [ASHFELL], "workers": 1}]
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var dig_row: Control = _find_all_meta(_panel(), "tribe_work_row")[0]
	var dig_edge := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		dig_row.get_global_rect().position + Vector2(24.0, dig_row.size.y / 2.0))
	InputProbe.hover(h.get_viewport(), dig_edge)
	InputProbe.press_left(h.get_viewport(), dig_edge)
	InputProbe.release_left(h.get_viewport(), dig_edge)
	await h._settle()
	h._assert_hud("a work with no page: its row goes to the hex and opens nothing (%s / %s)" % [focused, sheets],
		focused == [Vector2i(dig_x, CAMP_Y)] and sheets.is_empty())
	focused.clear()
	var dig_open := _find_all_meta(dig_row, "tribe_work_open_sheet")
	h._assert_hud("…but it wears `Open`, and a real press opens the crew sheet for the tribe (%s)" % [sheets],
		dig_open.size() == 1 and _find_all_meta(dig_row, "tribe_work_open").is_empty())
	if not dig_open.is_empty():
		await _press_real(dig_open[0] as Button)
		h._assert_hud("…going to the hex and asking for the sheet (%s / %s)" % [focused, sheets],
			focused == [Vector2i(dig_x, CAMP_Y)] and sheets == [[TRIBE_ID, dig_x, CAMP_Y, "dig"]])
	focused.clear()
	sheets.clear()
	band["tribe_works"] = both
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	focused.clear()
	band["tribe_works"] = both
	_stage([band], [_full_store()])
	h._hud._supply.refresh([band], 1)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	store_row = _find_all_meta(_panel(), "tribe_work_row")[0]
	for button in _find_all_meta(store_row, "tribe_work_open"):
		_press(button as Button)
	await h._settle()
	h._assert_hud("`Open` on a store does only its own thing: the page on the stage, no hex, no tribe sheet",
		focused.is_empty() and sheets.is_empty() and h._hud.stage().is_showing(HudStageVocab.ID_STORE))
	var words := RegEx.create_from_string("\\d+ of \\d+ workers")
	var row_match := words.search(_texts(store_row))
	h._assert_hud("the tribe's row says `2 of %d workers` and its page says the same words for the same store (%s)" % [UPKEEP_WORKERS, _texts(store_row)],
		row_match != null and row_match.get_string() == "2 of %d workers" % UPKEEP_WORKERS
		and _all_text(h._hud._supply.store_sheet()).contains(row_match.get_string()))
	h._hud._supply.close_sheet()
	var row_stops: Array = []
	_find_buttons_named(store_row, "Stop", row_stops)
	h._assert_hud("the tribe row's Stop says the same as the page's: about %d turns" % TURNS_IF_UNKEPT,
		row_stops.size() == 1 and (row_stops[0] as Button).tooltip_text
			== "Nobody will work here. It falls in after about 33 turns, and what's inside is lost.")
	var stops: Array = []
	road_row = _find_all_meta(_panel(), "tribe_work_row")[1]
	_find_buttons_named(road_row, "Stop", stops)
	h._assert_hud("a work row has a Stop", stops.size() == 1)
	for stop in stops:
		_press(stop as Button)
	await h._settle()
	h._assert_hud("`Stop` does only its own thing: a stop command, no hex, no sheet (%s)" % [commands],
		focused.is_empty() and sheets.is_empty() and commands.size() == 1)
	await _repair_words_on_a_store(band)

const REPAIR_FRACTION := 0.95

## A store that slipped and is being put right reads the tile card's words, on the Stores tab's line and the tribe page's store row.
func _repair_words_on_a_store(band: Dictionary) -> void:
	var row := {"tile_x": HOUSE_X, "tile_y": HOUSE_Y, "branch": GOODS_BRANCH, "current_rung": "", "is_queued": true,
		"build_destination_rung": "goods_stores:storehouse", "build_fraction": REPAIR_FRACTION, "is_repair": true}
	h._hud.update_tile_improvements([row])
	var repair := HudStorageVocab.state_line(HudStorageVocab.StoreState.BUILDING, REPAIR_FRACTION, [], true)
	var first := HudStorageVocab.state_line(HudStorageVocab.StoreState.BUILDING, REPAIR_FRACTION, [], false)
	h._assert_hud("stores tab: a repair's state line says repair, a first build's does not (`%s` / `%s`)" % [repair, first],
		repair.contains("repair") and not first.contains("repair"))
	var lines: Dictionary = h._hud._bandpanel._tribe_store_lines([band], HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("tribe page: a store being repaired reads the same words (%s)" % [lines],
		String(lines.get("state", "")) == repair)

func _find_buttons_named(root: Node, word: String, out: Array) -> void:
	if root is Button and (root as Button).text.contains(word):
		out.append(root)
	for child in root.get_children():
		_find_buttons_named(child, word, out)

# ---- 4b. THE FULL LIST: EVERY GOOD A STORE TAKES ----------------------------------------------------------------------------

func _row_goods(page: StorePage) -> Array:
	return _meta_values(page, "store_goal_row")

func _row_of(page: StorePage, good: String) -> Control:
	for row in _find_all_meta(page, "store_goal_row"):
		if String((row as Node).get_meta("store_goal_row")) == good:
			return row as Control
	return null

func _button_in_row(page: StorePage, meta: String, good: String) -> Button:
	for button in _find_all_meta(page, meta):
		if String((button as Node).get_meta(meta)) == good:
			return button as Button
	return null

func _full_list() -> void:
	var tribe := {"has_owner_tribe": true, "owner_tribe": TRIBE_ID, "turns_until_lost": -1}
	# Hide and spears held, a goal on pitch (none held), a goal on salt: the order is held, goal with none held (by name), the rest by name.
	var store := _house(tribe.merged({"store_goals": [{"good": "salt", "value": 4}, {"good": "pitch", "value": 2}]}))
	await _card(_ashfell(_refs(), true, true), [store], HOUSE_X, HOUSE_Y)
	var sheet: StorePage = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	var goods := _row_goods(sheet)
	var unique := {}
	for good in goods:
		unique[good] = true
	h._assert_hud("every good appears once, none of them fodder or a bench tool (%d rows)" % goods.size(),
		goods.size() == unique.size() and goods.size() >= 30 and not goods.has("fodder") and not goods.has(BENCH_TOOL)
		and _find_all_meta(sheet, "store_goal_add").is_empty())
	h._assert_hud("the order is held, then a goal with none held by name, then the rest by name (%s)" % str(goods.slice(0, 6)),
		goods.slice(0, 4) == ["hide", "spears", "pitch", "salt"])
	var rest: Array = goods.slice(4)
	var rest_names: Array = rest.map(func(good): return HudStoresVocab.good_title(String(good), sheet._names))
	var rest_sorted := rest_names.duplicate()
	rest_sorted.sort()
	h._assert_hud("…the third group in name order", rest_names.slice(2) == rest_sorted.slice(2))
	var dimmed := _find_all_meta(sheet, HudStoresVocab.STORE_SHEET_DIM_META).map(func(row): return String(row.get_meta("store_goal_row")))
	h._assert_hud("only the third group is dimmed: a held good and a good with a limit are not (%d dimmed)" % dimmed.size(),
		not dimmed.has("hide") and not dimmed.has("pitch") and not dimmed.has("salt") and dimmed.size() == goods.size() - 4)
	var dim_row := _row_of(sheet, String(rest[0]))
	var mark := dim_row.get_child(0).get_child(0) as CanvasItem
	h._assert_hud("a dimmed row dims its mark but not its buttons",
		is_equal_approx(mark.modulate.a, HudStoresVocab.STORE_SHEET_DIM_ALPHA)
		and is_equal_approx((_button_in_row(sheet, "store_goal_more", String(rest[0]))).modulate.a, 1.0))
	await h._save("store_goal_full_list")
	# NO JUMPING UNDER THE POINTER: a real press on - then + on a third-group row leaves it where it is.
	var target := String(rest[0])
	var before := _row_goods(sheet)
	var scroll := _find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value / 2.0)
	await h._settle()
	var kept := scroll.scroll_vertical
	_lines.clear()
	scroll.ensure_control_visible(_row_of(sheet, target))
	await h._settle()
	kept = scroll.scroll_vertical
	await _press_real(_button_in_row(sheet, "store_goal_less", target))
	scroll = _find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer
	h._assert_hud("a real press on - from Any sends None and the row stays where it was, undimmed (%s)" % str(_lines),
		_lines == ["store_goal %d %d %d %s %s 0" % [FACTION, HOUSE_X, HOUSE_Y, GOODS_BRANCH, target]]
		and _row_goods(sheet) == before and not _row_of(sheet, target).has_meta(HudStoresVocab.STORE_SHEET_DIM_META)
		and scroll.scroll_vertical == kept)
	await _press_real(_button_in_row(sheet, "store_goal_more", target))
	scroll = _find_all_meta(sheet, "store_goal_scroll")[0] as ScrollContainer
	h._assert_hud("…and a real press on + on the same row steps it up, the order and the scroll still held (%s)" % str(_lines),
		_row_goods(sheet) == before and scroll.scroll_vertical == kept and _lines.size() == 2)
	# A snapshot re-reads the rows without re-sorting them.
	var with_goal := _house(tribe.merged({"store_goals": [{"good": "salt", "value": 4}, {"good": "pitch", "value": 2},
		{"good": target, "value": 1}]}))
	_stage([_ashfell(_refs(), true, true), _neighbour()], [with_goal])
	h._hud._supply.refresh([_ashfell(_refs(), true, true), _neighbour()], 2)
	await h._settle()
	h._assert_hud("a snapshot does not re-sort the open page", _row_goods(sheet) == before)
	# The limit survives closing and reopening, and then sits in the second group.
	h._hud._supply.close_store_page()
	await h._settle()
	await _card(_ashfell(_refs(), true, true), [with_goal], HOUSE_X, HOUSE_Y)
	sheet = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	var reopened := _row_goods(sheet)
	h._assert_hud("a limit set on a 0-held good survives reopening and then sits in the second group (%s)" % str(reopened.slice(0, 6)),
		reopened.slice(0, 5) == ["hide", "spears"] + _second_group(sheet, ["pitch", "salt", target]))
	h._hud._supply.close_sheet()
	# A band's own store (no goals) and a food store list what they hold.
	await _card(_ashfell(_refs(), true, true), [_pit(tribe.merged({"stored_food": 0.0}))], PIT_X, PIT_Y)
	sheet = await _page_at(PIT_X, PIT_Y, FOOD_BRANCH)
	h._assert_hud("an empty granary has the one row, Food (%s)" % str(_row_goods(sheet)), _row_goods(sheet) == ["provisions"])
	h._hud._supply.close_sheet()

## The goods named in `goods`, in the by-name order the second group sits in.
func _second_group(sheet: StorePage, goods: Array) -> Array:
	var sorted_goods := goods.duplicate()
	sorted_goods.sort_custom(func(a: String, b: String) -> bool:
		return HudStoresVocab.good_title(a, sheet._names) < HudStoresVocab.good_title(b, sheet._names))
	return sorted_goods

func _press_real(control: Control) -> void:
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), control.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), at)
	await h.get_tree().process_frame
	InputProbe.press_left(h.get_viewport(), at)
	await h.get_tree().process_frame
	InputProbe.release_left(h.get_viewport(), at)
	await h._settle()

# ---- 5. THE STOREHOUSE OFFERS -----------------------------------------------------------------------------------------

const CHIEF_TEXT := "Goods wearing out · Mara proposes: Build a storehouse — hide and spears lie in the open"
const TRIBE_TEXT := "Build it at (33, 9)?"
const TRIBE_PURPOSE := "For Ashfell's goods"
const TRIBE_KEY := "storage:goods_stores:storehouse@33,9"

func _popover_buttons(face: String) -> Array:
	var found: Array = []
	var stack: Array = [h._hud.turn_orb._popover]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Button and (node as Button).text == face:
			found.append(node)
		stack.append_array(node.get_children())
	return found

## The entry (row and proposal block) holding the label `text`: the nearest ancestor that also holds an Approve button.
func _entry_of(root: Node, text: String) -> Node:
	var found := _label_with(root, text)
	var node: Node = found
	while node != null and node != root:
		if not _buttons_named(node, "Approve").is_empty():
			return node
		node = node.get_parent()
	return root

func _label_with(root: Node, text: String) -> Label:
	if root is Label and (root as Label).text == text:
		return root as Label
	for child in root.get_children():
		var hit := _label_with(child, text)
		if hit != null:
			return hit
	return null

func _buttons_named(root: Node, face: String, out: Array = []) -> Array:
	if root is Button and (root as Button).text == face:
		out.append(root)
	for child in root.get_children():
		_buttons_named(child, face, out)
	return out

func _offers() -> void:
	var band := _ashfell([], false, false)
	band["idle_workers"] = 0
	band["chief_proposals"] = [{"build_key": "goods_stores:storehouse@33,9", "rung": "goods_stores:storehouse", "branch": GOODS_BRANCH,
		"verb": "stow", "phrase": "build a storehouse", "has_tile": true, "tile_x": CAMP_X, "tile_y": CAMP_Y,
		"reason": "hide and spears lie in the open", "food_saved": 0.0, "idle": 0, "idle_turns": 0, "escalation": 0,
		"keep_raises": [], "text": CHIEF_TEXT, "trigger": "spoiling"}]
	# The orb's popover needs the whole bottom-right corner: the band panel steps out of the frame for these two states.
	_panel().visible = false
	for edge in [SIDE_LEFT, SIDE_BOTTOM, SIDE_RIGHT, SIDE_TOP]:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, 0.0, false)
	h._hud.update_band_alerts([band])
	h._hud.turn_orb.open_popover()
	for _wait in range(8):
		await h._settle()
	var popover: Node = h._hud.turn_orb._popover
	var text := _texts(_entry_of(popover, "Chief proposes a storehouse"))
	h._assert_hud("a chief's storehouse offer names the build and the goods (%s)" % text,
		text.contains("Ashfell goods wearing out") and text.contains("Chief proposes a storehouse") and text.contains(CHIEF_TEXT))
	h._assert_hud("…and no word of it is about food", not text.to_lower().contains("food") and not text.to_lower().contains("spoil")
		and not text.to_lower().contains("storage"))
	var wears_mark := false
	var stack: Array = [popover]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is TextureRect and (node as TextureRect).texture == HudSprites.for_mark("storehouse") and HudSprites.for_mark("storehouse") != null:
			wears_mark = true
		stack.append_array(node.get_children())
	h._assert_hud("…and the row wears the storehouse mark", wears_mark)
	await h._save("offer_storehouse_chief")
	var sent: Array = []
	var record := func(p: Dictionary) -> void: sent.append(String(MAIN_SCRIPT.format_chief_proposal(p).get("line", "")))
	h._hud.chief_proposal_requested.connect(record)
	_press(_popover_buttons("Approve")[0] as Button)
	await h._settle()
	h._hud.chief_proposal_requested.disconnect(record)
	h._assert_hud("a REAL press on Approve sends `approve_proposal 0 %d` (%s)" % [ASHFELL, str(sent)], sent == ["approve_proposal 0 %d" % ASHFELL])
	h._hud.turn_orb.close_popover() if h._hud.turn_orb.has_method("close_popover") else h._hud.turn_orb.toggle_popover()
	# THE TRIBE LEADER'S.
	var member := _ashfell([], true, true)
	member["tribe_proposal"] = {"key": TRIBE_KEY, "kind": "storage", "title": "Storehouse", "purpose": TRIBE_PURPOSE, "text": TRIBE_TEXT, "tile_x": CAMP_X, "tile_y": CAMP_Y, "for_band": ASHFELL}
	h._hud.update_band_alerts([member])
	h._hud.turn_orb.open_popover()
	for _wait in range(8):
		await h._settle()
	var tribe_text := _texts(_entry_of(h._hud.turn_orb._popover, "Storehouse · " + TRIBE_NAME))
	h._assert_hud("a tribe's storehouse offer is `Storehouse · <tribe>`, the purpose as its detail and the sim's sentence unprefixed (%s)" % tribe_text,
		tribe_text.contains("Storehouse · " + TRIBE_NAME) and tribe_text.contains(TRIBE_PURPOSE) and tribe_text.contains(TRIBE_TEXT)
		and not tribe_text.contains("proposes") and not tribe_text.contains(TRIBE_NAME + " —")
		and _popover_buttons("Approve")[0].tooltip_text == "Work starts at once.")
	await h._save("offer_storehouse_tribe")
	# A STAFFING PRESS rebuilds the idle rows only: the tribe's offer is none of them and stays.
	h._hud._after_pending_change()
	for _wait in range(4):
		await h._settle()
	h._assert_hud("a staffing press keeps the tribe leader's storehouse offer on the orb",
		_texts(_entry_of(h._hud.turn_orb._popover, "Storehouse · " + TRIBE_NAME)).contains(TRIBE_TEXT))
	var tribe_sent: Array = []
	var tribe_record := func(p: Dictionary) -> void: tribe_sent.append(String(MAIN_SCRIPT.format_chief_proposal(p).get("line", "")))
	h._hud.chief_proposal_requested.connect(tribe_record)
	_press(_popover_buttons("Approve")[0] as Button)
	await h._settle()
	h._hud.chief_proposal_requested.disconnect(tribe_record)
	h._assert_hud("…a REAL press on Approve answers as a tribe proposal (%s)" % str(tribe_sent),
		tribe_sent == ["tribe_proposal 0 %d approve %s" % [ASHFELL, TRIBE_KEY]])
	h._hud.turn_orb.toggle_popover()
	_stage([], [])

## The four kinds of the tribe's offer, as the orb row reads them: label `<title> · <tribe>`, the purpose as its detail and the
## sim's sentence as published, with no leader's name in front.
const OFFER_KINDS := [
	{"title": "Storehouse", "purpose": "For Ashfell's goods", "text": "Build it at (17, 11)?", "kind": "storage", "key": "storage:goods_stores:storehouse@17,11"},
	{"title": "Storage pit", "purpose": "For Ashfell's food", "text": "Dig it at (12, 10)?", "kind": "storage", "key": "storage:food_stores:storage_pit@12,10"},
	{"title": "Monument", "purpose": "For the whole tribe", "text": "Raise it at (13, 11)?", "kind": "monument", "key": "monument@13,11"},
	{"title": "Road", "purpose": "From Pinewold to Greyfen", "text": "Build it?", "kind": "road", "key": "road@14,12"},
]

func _tribe_offer_wording() -> void:
	for offer in OFFER_KINDS:
		var member := _ashfell([], true, true)
		member["tribe_proposal"] = {"key": offer["key"], "kind": offer["kind"], "title": offer["title"], "purpose": offer["purpose"],
			"text": offer["text"], "tile_x": CAMP_X, "tile_y": CAMP_Y, "for_band": ASHFELL}
		var rows: Array = h._hud._attention.tribe_proposal_attention([member])
		var row: Dictionary = rows[0] if not rows.is_empty() else {}
		var block: Dictionary = row.get(HudAttentionVocab.ATTENTION_PROPOSAL, {})
		h._assert_hud("the %s offer reads `%s · %s` / `%s` / `%s` (got %s)" % [offer["title"], offer["title"], TRIBE_NAME, offer["purpose"], offer["text"],
			str([row.get("label"), row.get("detail"), block.get("text")])],
			row.get("label") == "%s · %s" % [offer["title"], TRIBE_NAME] and row.get("detail") == offer["purpose"]
			and block.get("text") == offer["text"])
	h._assert_hud("approving says `The tribe will build it.`",
		MAIN_SCRIPT.format_chief_proposal({"action": "approve", "tribe": true, "band_id": ASHFELL, "faction": FACTION,
			"build_key": "monument@13,11"}).get("message") == "The tribe will build it.")
	# One frame: a tribe's storehouse offer beside an elders' ask on the orb.
	var member := _ashfell([], true, true)
	var offer: Dictionary = OFFER_KINDS[0]
	member["tribe_proposal"] = {"key": offer["key"], "kind": "storage", "title": offer["title"], "purpose": offer["purpose"],
		"text": offer["text"], "tile_x": CAMP_X, "tile_y": CAMP_Y, "for_band": ASHFELL}
	var council := _neighbour()
	council["leader_kind"] = HudOrdersVocab.LEADER_KIND_COUNCIL
	council["leader_name"] = "The council"
	council["open_asks"] = [{"good": "hide", "want": 3, "urgency": 1, "runout": -1.0, "snoozed_until": -1}]
	h._hud.update_band_alerts([member, council])
	h._hud._supply.refresh([member, council], 1)
	h._hud.turn_orb.open_popover()
	for _wait in range(8):
		await h._settle()
	await h._save("orb_tribe_offer_and_elders_ask")
	h._hud.turn_orb.toggle_popover()
	_stage([], [])

# ---- 5b. A STORE FALLING IN GETS A ROW ON THE ORB -------------------------------------------------------------------

const FALLING := "store_falling"

func _falling_pit(extra: Dictionary = {}) -> Dictionary:
	return _pit({"turns_until_lost": 11, "store_life_left": 0.5, "build_fraction": 0.9, "stored_food": 200.0, "stored_weight": 0.0}.merged(extra, true))

func _falling_house(extra: Dictionary = {}) -> Dictionary:
	return _house({"turns_until_lost": 5, "store_life_left": 0.4, "build_fraction": 0.9, "stored_goods": [{"good": "hide", "group": "material", "amount": 15.0}]}
		.merged(extra, true))

func _falling_rows(band: Dictionary, stores: Array) -> Array:
	_stage([band], stores)
	return h._hud._attention.build_band_attention([band], []).filter(func(row): return String(row.get("kind", "")) == FALLING)

func _falling_store_rows() -> void:
	var band := _ashfell(_refs())
	h._hud._supply.set_item_names({"hide": "Hide", "spears": "Spears"})
	h._hud._supply.set_item_count_names({"hide": {HudStoresVocab.COUNT_NAME_ONE: "hide", HudStoresVocab.COUNT_NAME_MANY: "hide"},
		"spears": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	var rows := _falling_rows(band, [_falling_pit()])
	h._assert_hud("a pit at 50%% holding food, falling in, in reach: one row (%s)" % str(rows.map(func(r): return r.get("label"))), rows.size() == 1)
	h._assert_hud("…the words: `Storage pit falling in` / `200 food inside · lost in 11 turns` (%s)" % str(rows[0]),
		rows[0]["label"] == "Storage pit falling in" and String(rows[0]["detail"]).ends_with(" inside · lost in 11 turns")
		and String(rows[0]["detail"]).begins_with("200 ") and rows[0]["severity"] == HudAttentionVocab.ATTENTION_SEVERITY_WARN
		and rows[0]["mark"] == "storage_pit" and rows[0]["x"] == PIT_X and rows[0]["y"] == PIT_Y)
	h._assert_hud("a life left over half holds no row", _falling_rows(band, [_falling_pit({"store_life_left": 0.51})]).is_empty())
	h._assert_hud("no life-left figure (-1: not falling, empty or foreign) holds no row", _falling_rows(band, [_falling_pit({"store_life_left": -1.0})]).is_empty())
	h._assert_hud("a life left of 0 still holds its row", _falling_rows(band, [_falling_pit({"store_life_left": 0.0})]).size() == 1)
	h._assert_hud("a granary at its pit stage with a low life left keeps its row, whatever `build_fraction` says",
		_falling_rows(band, [_falling_pit({"current_rung": "food_stores:storage_pit", "store_life_left": 0.2, "build_fraction": 0.95})]).size() == 1
		and _falling_rows(band, [_falling_pit({"current_rung": "food_stores:granary", "store_life_left": 0.2, "build_fraction": 0.05})]).size() == 1)
	h._assert_hud("an owner in reach with no workers gets a row though no band lists the store",
		_falling_rows(_ashfell([]), [_falling_pit({"store_in_reach": true})]).size() == 1)
	h._assert_hud("an empty store holds no row", _falling_rows(band, [_falling_pit({"stored_food": 0.0})]).is_empty())
	h._assert_hud("goods only sheltered under its roof hold no row", _falling_rows(band, [_falling_house({"stored_goods":
		[{"good": "hide", "group": "material", "amount": 10.0, "sheltered": 10.0}]})]).is_empty())
	h._assert_hud("a store no band lists in `open_stores` holds no row", _falling_rows(_ashfell([]), [_falling_pit()]).is_empty())
	h._assert_hud("a kept store (no countdown) holds no row", _falling_rows(band, [_falling_pit({"turns_until_lost": -1})]).is_empty())
	h._assert_hud("a repair queued but unworked is still falling: it holds its row", _falling_rows(band, [_falling_pit({"is_queued": true})]).size() == 1)
	h._assert_hud("another people's store holds no row", _falling_rows(band, [_falling_pit({"own_people": false})]).is_empty())
	# The three kinds' words, and a countdown of 1.
	var granary := _falling_rows(band, [_falling_pit({"current_rung": "food_stores:granary", "turns_until_lost": 1})])
	h._assert_hud("a granary reads `Granary falling in` and `lost next turn` at 1 (%s)" % str(granary),
		granary.size() == 1 and granary[0]["label"] == "Granary falling in" and String(granary[0]["detail"]).ends_with("lost next turn")
		and granary[0]["mark"] == "granary")
	var one_good := _falling_rows(band, [_falling_house()])
	h._assert_hud("a storehouse with one good reads `Storehouse falling in` / `15 hide inside · lost in 5 turns` (%s)" % str(one_good),
		one_good.size() == 1 and one_good[0]["label"] == "Storehouse falling in"
		and one_good[0]["detail"] == "15 hide inside · lost in 5 turns" and one_good[0]["mark"] == "storehouse" and not one_good[0].has("tip"))
	var two_goods := _falling_rows(band, [_falling_house({"stored_goods": [{"good": "hide", "group": "material", "amount": 15.0},
		{"good": "spears", "group": "kit", "amount": 8.0}]})])
	h._assert_hud("several goods read `2 goods inside`, the list most first as the hover (%s)" % str(two_goods),
		two_goods.size() == 1 and String(two_goods[0]["detail"]).begins_with("2 goods inside · ")
		and two_goods[0]["tip"] == "15 hide, 8 spears")
	# Soonest lost first; Jump goes to the tile and selects it.
	var both := _falling_rows(band, [_falling_pit(), _falling_house()])
	h._assert_hud("two falling stores: the soonest lost first (%s)" % str(both.map(func(r): return r.get("label"))),
		both.size() == 2 and both[0]["label"] == "Storehouse falling in" and both[1]["label"] == "Storage pit falling in")
	var focused: Array = []
	var focus_record := func(x: int, y: int) -> void: focused.append(Vector2i(x, y))
	h._hud._bandpanel.alert_focus_requested.connect(focus_record)
	h._hud._attention.on_turn_orb_focus(PIT_X, PIT_Y, FALLING)
	await h._settle()
	h._hud._bandpanel.alert_focus_requested.disconnect(focus_record)
	h._assert_hud("Jump goes to the tile (%s)" % str(focused), focused == [Vector2i(PIT_X, PIT_Y)])
	# The orb list, with both rows.
	h._hud.update_band_alerts([band])
	h._hud._supply.refresh([band], 1)
	h._hud.turn_orb.open_popover()
	for _wait in range(8):
		await h._settle()
	var popover_text := _texts(h._hud.turn_orb._popover)
	h._assert_hud("the orb list shows both falling stores (%s)" % popover_text,
		popover_text.contains("Storehouse falling in") and popover_text.contains("Storage pit falling in"))
	await h._save("orb_stores_falling_in")
	h._hud.turn_orb.toggle_popover()
	_stage([], [])

# ---- 6. THE STORE PAGE, STATE BY STATE ------------------------------------------------------------------------------------

func _all_text(root: Node) -> String:
	return _texts(root)

## Lines a press sent, as the live builders make them: tribe commands, stops and crew lines in the order they went out.
func _capture_commands() -> Dictionary:
	var sent: Array = []
	var tribe := func(payload: Dictionary) -> void: sent.append(String((MAIN_SCRIPT.format_tribe_command(payload) as Dictionary).get("line", "")))
	var stop := func(payload: Dictionary) -> void: sent.append(String((MAIN_SCRIPT.format_stop_labor(payload) as Dictionary).get("line", "")))
	var assign := func(payload: Dictionary) -> void: sent.append(String((MAIN_SCRIPT.format_assign_labor(payload) as Dictionary).get("line", "")))
	var build := func(payload: Dictionary) -> void:
		sent.append(String((MAIN_SCRIPT.format_improvement(payload, h._hud.ladder_rungs()) as Dictionary).get("line", "")))
	h._hud.tribe_command_requested.connect(tribe)
	h._hud.stop_labor_requested.connect(stop)
	h._hud.assign_labor_requested.connect(assign)
	h._hud.improvement_requested.connect(build)
	return {"sent": sent, "tribe": tribe, "stop": stop, "assign": assign, "build": build}

func _release_commands(capture: Dictionary) -> void:
	h._hud.tribe_command_requested.disconnect(capture["tribe"])
	h._hud.stop_labor_requested.disconnect(capture["stop"])
	h._hud.assign_labor_requested.disconnect(capture["assign"])
	h._hud.improvement_requested.disconnect(capture["build"])

func _button_named(root: Node, face: String) -> Button:
	var found := _buttons_named(root, face)
	return found[0] if not found.is_empty() else null

func _store_page_states() -> void:
	# THE CARD: one line per store, `Goods stores: Storehouse · 190 / 200 ›`; the owner, holds, reach, Fetch and Goals are gone.
	var tribe_band := _ashfell(_refs(), true, true)
	tribe_band["tribe_works"] = [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "", "priority": "normal",
		"bands": [ASHFELL], "workers": 1}]
	var tribe_store := _full_store()
	tribe_store["turns_until_lost"] = -1
	# The sim's own words for this store: a kept storehouse lasts 33 turns once nobody works it, and 56 of its weight is the bands'
	# own goods under its roof. A loom lies in it, a bench tool no store takes a goal for.
	tribe_store["turns_if_unkept"] = TURNS_IF_UNKEPT
	tribe_store["sheltered_weight"] = SHELTERED_WEIGHT
	(tribe_store["stored_goods"] as Array).append({"good": BENCH_TOOL, "group": "kit", "amount": 1.0})
	# The bands' own part of a good (`sheltered`, same unit as `amount`): hide and spears are MIXED, ember and salt are ONLY sheltered
	# (ember has a goal, salt none).
	for entry in tribe_store["stored_goods"]:
		if entry["good"] == "hide":
			entry["sheltered"] = 6.0
		elif entry["good"] == "spears":
			entry["sheltered"] = 10.0
	(tribe_store["stored_goods"] as Array).append({"good": "ember", "group": "material", "amount": 4.0, "sheltered": 4.0})
	(tribe_store["stored_goods"] as Array).append({"good": "salt", "group": "material", "amount": 5.0, "sheltered": 5.0})
	h._hud._supply.set_bench_tools([{"id": "flax", "tool_item_id": BENCH_TOOL}, {"id": "stone", "tool_item_id": ""}])
	await _card(tribe_band, [tribe_store], HOUSE_X, HOUSE_Y)
	var card_lines: Array = h._hud._drawer._land_lines
	var store_lines: Array = card_lines.filter(func(line: String) -> bool: return line.begins_with("Storehouse"))
	h._assert_hud("the tile card carries ONE line for the store, keyed by its own name: `Storehouse  190 / 200` (%s)" % str(store_lines),
		store_lines.size() == 1 and String(store_lines[0]).replace(NBSP, " ").contains("190 / 200")
		and card_lines.filter(func(line: String) -> bool: return line.begins_with("Goods stores")).is_empty())
	h._assert_hud("…on ONE line at the card's normal width (%s)" % _card_wrap(),
		_card_wrap().x == _card_wrap().y)
	h._assert_hud("…and no Owner, Holds or Open-to line, no Fetch or Goals button",
		card_lines.filter(func(line: String) -> bool: return line.begins_with("Owner") or line.begins_with("Holds")).is_empty()
		and _find_all_meta(h._hud, "store_fetch").is_empty() and _find_all_meta(h._hud, "store_goals").is_empty())
	await h._save("store_card_line")
	# THE WIDEST LINE: `400 / 400 ⚠` with a worker mark still stands on one line.
	var widest := _house({"store_capacity": 400.0, "stored_weight": 400.0, "turns_until_lost": 12, "has_owner_tribe": true,
		"owner_tribe": TRIBE_ID, "has_store_owner": false})
	await _card(tribe_band, [widest], HOUSE_X, HOUSE_Y)
	h._assert_hud("a full 400 / 400 store with the warning mark and a worker mark is still ONE line (%s)" % _card_wrap(),
		_card_wrap().x == _card_wrap().y and h._hud._drawer._land_lines.filter(func(line: String) -> bool:
			return line.begins_with("Storehouse") and line.contains("⚠")).size() == 1)
	await h._save("store_card_line_widest")
	# WHILE BUILT: the store's name and the meter, `Storehouse  40%`; with no store the row stays `Goods stores  <rung>`.
	var raising := _house({"store_capacity": 0.0, "stored_weight": 0.0, "stored_goods": [], "current_rung": "goods_stores:unstored",
		"is_queued": true, "build_destination_rung": "goods_stores:storehouse", "build_fraction": 0.4, "turns_until_lost": -1,
		"builders_cap": BUILD_CREW_CAP, "upkeep_workers_needed": 0, "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"open_to_people": false})
	await _card(tribe_band, [raising], HOUSE_X, HOUSE_Y)
	var raising_lines: Array = h._hud._drawer._land_lines.filter(func(line: String) -> bool: return line.begins_with("Storehouse"))
	h._assert_hud("a store being built reads `Storehouse  40%%` on one line (%s / %s)" % [str(raising_lines), _card_wrap()],
		raising_lines.size() == 1 and String(raising_lines[0]).replace(NBSP, " ").contains("40%") and _card_wrap().x == _card_wrap().y)
	await _card(tribe_band, [], HOUSE_X, HOUSE_Y)
	h._assert_hud("with no store the row stays under the branch's name (%s)" % str(h._hud._drawer._land_lines),
		not h._hud._drawer._land_lines.filter(func(line: String) -> bool: return line.begins_with("Goods stores")).is_empty())
	await _card(tribe_band, [tribe_store], HOUSE_X, HOUSE_Y)
	# A TRIBE STORE, looked after: title, owner and workers, reach, chip, goals, Fetch and Stop.
	var capture := _capture_commands()
	var page: StorePage = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	var text := _all_text(page)
	h._assert_hud("a tribe store's page: title `Storehouse · 190 / 200`, the tribe as owner, `1 of 3 workers`, who may use it (%s)" % text.substr(0, 200),
		_meta_values(page, "store_goal_title") == ["Storehouse · 190 / 200"] and text.contains(TRIBE_NAME + " · 1 of %d workers" % UPKEEP_WORKERS)
		and text.contains(HudStoresVocab.STORE_PAGE_REACH_TRIBE))
	h._assert_hud("…the goals are on the list, and the strip carries no lone crew number (a strip with no chip is not drawn)",
		not _find_all_meta(page, "store_goal_more").is_empty() and _find_all_meta(page, HudWorkVocab.WORK_STRIP_CREW_META).is_empty())
	h._assert_hud("…the footer holds Fetch and Stop, and Stop says what is lost (%s)" % text.substr(text.length() - 120),
		_button_named(page, "Fetch") != null and _button_named(page, "Stop") != null and _button_named(page, "Send workers") == null
		and _button_named(page, "Stop").tooltip_text
			== "Nobody will work here. It falls in after about 33 turns, and what's inside is lost.")
	h._assert_hud("…the page says in one line that it also keeps the bands' own goods, in the title's unit (%s)" % text.substr(0, 260),
		_meta_values(page, HudStoresVocab.STORE_PAGE_SHELTERED_META) == ["Also keeping your bands' own goods: 56"])
	var held_of := func(good: String) -> Variant:
		var rows := _find_all_meta(page, "store_goal_row").filter(func(row: Node) -> bool: return String(row.get_meta("store_goal_row")) == good)
		return null if rows.is_empty() else _texts(rows[0])
	h._assert_hud("a mixed good's `N held` is amount less sheltered (hide 30 - 6 = 24, spears 29 - 10 = 19) (%s / %s)"
			% [held_of.call("hide"), held_of.call("spears")],
		String(held_of.call("hide")).contains("24 held") and String(held_of.call("spears")).contains("19 held"))
	h._assert_hud("an only-sheltered good has its row at `0 held`, with a goal or none",
		String(held_of.call("salt")).contains("0 held") and String(held_of.call("ember")).contains("0 held"))
	var tribe_improvement: Dictionary = page._view.get("improvement", {})
	h._assert_hud("what Fetch can take reads the same: held_of/held_goods leave out the bands' own part (%s)" % str(SupplyPlan.held_goods(tribe_improvement)),
		SupplyPlan.held_of(tribe_improvement, "hide") == 24 and SupplyPlan.held_of(tribe_improvement, "spears") == 19
		and SupplyPlan.held_of(tribe_improvement, "salt") == 0 and not SupplyPlan.held_goods(tribe_improvement).has("salt")
		and not SupplyPlan.held_goods(tribe_improvement).has("ember"))
	h._assert_hud("…and so does the card's hover list of goods (%s)" % str(HudWorkVocab.stored_goods_lines(tribe_improvement)),
		HudWorkVocab.stored_goods_lines(tribe_improvement).has("Hide 24") and not HudWorkVocab.stored_goods_lines(tribe_improvement).any(
			func(line: String) -> bool: return line.begins_with("Salt") or line.begins_with("Ember")))
	var kept_line := _find_all_meta(page, HudStoresVocab.STORE_PAGE_SHELTERED_META)[0] as Control
	var reach_line := _find_all_meta(page, "store_page_reach_line")[0] as Control
	var hint_line := _find_all_meta(page, "store_goal_hint")[0] as Control
	h._assert_hud("the sheltered line stands right after `Open to...`, over the goals sentence, and its hover lists the goods (%s)" % kept_line.tooltip_text,
		reach_line.get_index() + 1 == kept_line.get_index() and kept_line.get_index() < hint_line.get_index()
		and kept_line.tooltip_text.begins_with("Spears 10, Hide 6"))
	page._names[BENCH_TOOL] = "Loom"
	page._names["bow"] = "Bow"
	var loom_rows := _find_all_meta(page, "store_goal_row").filter(func(row: Node) -> bool: return String(row.get_meta("store_goal_row")) == BENCH_TOOL)
	h._assert_hud("…and one lying in the store is a row with no stepper",
		loom_rows.size() == 1 and _find_all_meta(loom_rows[0], "store_goal_more").is_empty()
		and _find_all_meta(loom_rows[0], "store_goal_less").is_empty())
	await h._save("store_page_tribe")
	_press(_button_named(page, "Stop"))
	await h._settle()
	h._assert_hud("Stop on a tribe's store sends the tribe stop line (%s)" % str(capture["sent"]),
		capture["sent"] == ["tribe_work 0 %d stop %s %d %d" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	# THE SAME STORE WITH NOBODY LOOKING AFTER IT: `Send workers` in place of Stop (the tribe owns it).
	tribe_band["tribe_works"] = []
	await _card(tribe_band, [tribe_store], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("with nobody looking after a tribe's store the footer says `Send workers`, no Stop and no picker",
		_button_named(page, "Send workers") != null and _button_named(page, "Stop") == null and _button_named(page, "Take over") == null
		and _button_named(page, "Send workers").tooltip_text == HudStoresVocab.STORE_PAGE_SEND_WORKERS_TIP
		and _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META)[0].find_children("*", "OptionButton", true, false).is_empty())
	await h._save("store_page_tribe_unkept")
	_press(_button_named(page, "Send workers"))
	await h._settle()
	h._assert_hud("Send workers on a tribe's store sends the `tribe_work` line (%s)" % str(capture["sent"]),
		capture["sent"] == ["tribe_work 0 %d %s %d %d" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	# A BAND'S OWN STORE: held only (no goals), Stop sends stop_labor, Send workers the no-limit crew line.
	var own_row := _house({"has_store_owner": true, "store_owner_band": ASHFELL, "store_in_reach": true, "turns_until_lost": -1})
	var own_band := _ashfell(_refs())
	own_band["labor_assignments"] = [{"kind": "tile", "branch": GOODS_BRANCH, "target_x": HOUSE_X, "target_y": HOUSE_Y, "workers": 2,
		"for_tribe": false, "max_workers": 0}]
	await _card(own_band, [own_row], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	text = _all_text(page)
	h._assert_hud("a store with nothing sheltered says no such line, and Stop without a figure drops the number",
		_meta_values(page, HudStoresVocab.STORE_PAGE_SHELTERED_META).is_empty()
		and _button_named(page, "Stop").tooltip_text == "Nobody will work here. It falls in, and what's inside is lost.")
	h._assert_hud("a band's own store: the band owns it, it shows what it holds and no goals (%s)" % text.substr(0, 160),
		text.contains("Ashfell") and not _find_all_meta(page, "store_goal_row").is_empty()
		and _find_all_meta(page, "store_goal_more").is_empty() and _find_all_meta(page, "store_goal_any").is_empty())
	await h._save("store_page_band_own")
	_press(_button_named(page, "Stop"))
	await h._settle()
	h._assert_hud("Stop on a band's own store sends `stop_labor` (%s)" % str(capture["sent"]),
		capture["sent"] == ["stop_labor 0 %d tile %s %d %d" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]]
		or capture["sent"].size() == 1 and String(capture["sent"][0]).begins_with("stop_labor"))
	capture["sent"].clear()
	own_band["labor_assignments"] = []
	await _card(own_band, [own_row], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	_press(_button_named(page, "Send workers"))
	await h._settle()
	h._assert_hud("Send workers on a band's own store sends the no-limit crew line (%s)" % str(capture["sent"]),
		capture["sent"] == ["assign_labor 0 %d tile %s %d %d 0" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	# THE OWNER, NOT THE PANEL'S BAND: a store owned by the neighbour band is looked after by the neighbour (`store_owner_band`).
	var neighbours_row := _house({"has_store_owner": true, "store_owner_band": THORNHOLLOW, "store_in_reach": true, "turns_until_lost": -1})
	await _card(own_band, [neighbours_row], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	var look_after_button := _button_named(page, "Send workers")
	if look_after_button != null:
		_press(look_after_button)
	await h._settle()
	h._assert_hud("Send workers on the neighbour's store addresses the OWNER band, not the one on the panel (%s)" % str(capture["sent"]),
		capture["sent"] == ["assign_labor 0 %d tile %s %d %d 0" % [THORNHOLLOW, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	# FALLING IN: the card's words on the page, in the warning ink.
	await _card(_ashfell(_refs()), [_house({"turns_until_lost": 12})], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a store falling in says `Falls in, 12 turns left` on its page (%s)" % _all_text(page).substr(0, 160),
		_find_all_meta(page, "store_page_state_line").size() == 1 and _all_text(page).contains("Falls in, 12 turns left"))
	await h._save("store_page_falling")
	# NOBODY'S: `Take over` with the who-for picker beside it.
	h._assert_hud("a nobody's store has `Take over` and the who-for picker beside it, and the owner reads Nobody's",
		_all_text(page).contains("Nobody's") and _button_named(page, "Take over") != null and _button_named(page, "Send workers") == null
		and _button_named(page, "Take over").tooltip_text == HudStoresVocab.STORE_PAGE_TAKE_OVER_TIP and not _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META).is_empty()
		and not _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META)[0].find_children("*", "OptionButton", true, false).is_empty())
	capture["sent"].clear()
	_press(_button_named(page, "Take over"))
	await h._settle()
	h._assert_hud("Take over sends the line for the PICKED band (%s)" % str(capture["sent"]),
		capture["sent"] == ["assign_labor 0 %d tile %s %d %d 0" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	tribe_band["tribe_works"] = []
	await _card(tribe_band, [_house({"turns_until_lost": 12})], HOUSE_X, HOUSE_Y)
	h._hud._drawercompose._page_who_tribe = TRIBE_ID
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	_press(_button_named(page, "Take over"))
	await h._settle()
	h._assert_hud("…and for the PICKED tribe (%s)" % str(capture["sent"]),
		capture["sent"] == ["tribe_work 0 %d %s %d %d" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y]])
	h._hud._drawercompose._page_who_tribe = HudTribeVocab.NO_TRIBE
	capture["sent"].clear()
	h._hud._supply.close_sheet()
	# BUILDING: a build in flight, in the card's words.
	var building := _house({"store_capacity": 0.0, "stored_weight": 0.0, "stored_goods": [], "current_rung": "goods_stores:unstored",
		"is_queued": true, "build_destination_rung": "goods_stores:storehouse", "build_fraction": 0.4, "turns_until_lost": -1,
		"builders_cap": BUILD_CREW_CAP, "upkeep_workers_needed": 0,
		"has_owner_tribe": true, "owner_tribe": TRIBE_ID, "open_to_people": false})
	tribe_band["tribe_works"] = [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "goods_stores:storehouse",
		"priority": "normal", "bands": [ASHFELL], "workers": 2}]
	await _card(tribe_band, [building], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	h._assert_hud("a store being built says so in the card's words and lists no goods (%s)" % _all_text(page).substr(0, 160),
		_find_all_meta(page, "store_page_state_line").size() == 1 and _all_text(page).contains("building")
		and _all_text(page).contains("2 of %d workers" % BUILD_CREW_CAP) and _find_all_meta(page, "store_goal_row").is_empty()
		and _find_all_meta(page, HudStoresVocab.STORE_PAGE_CHIP_META).is_empty())
	await h._save("store_page_building")
	h._hud._supply.close_sheet()
	# ANOTHER PEOPLE'S STORE: its published line, and nothing opens.
	var foreign := _house({"store_capacity": 0.0, "stored_weight": 0.0, "stored_goods": [], "turns_until_lost": -1,
		"open_to_people": false, "own_people": false})
	await _card(_ashfell(_refs()), [foreign], HOUSE_X, HOUSE_Y)
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), GOODS_BRANCH)
	await h._settle()
	h._assert_hud("another people's store opens no page", not h._hud._supply.store_sheet().is_open())
	h._hud._drawercompose.close_compose_sheet()
	# A MONUMENT: no goods; nobody on it, so `Send workers` with the picker.
	var rungs := _rungs()
	rungs.append(_rung("belief:gathering_ground", BELIEF_BRANCH, 1, "Gathering ground", "", ""))
	var monument_rung := _rung("belief:monument", BELIEF_BRANCH, 2, "Monument", "raise", "belief:gathering_ground")
	monument_rung["min_belief"] = SACRED_BELIEF
	rungs.append(monument_rung)
	h._hud.update_ladder_rungs(rungs)
	h._hud.update_ladder_branches([
		{"branch": FOOD_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": GOODS_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
		{"branch": BELIEF_BRANCH, "area": "belief", "source_kind": "tile", "label": "Sacred site"},
	])
	var monument := {"tile_x": HOUSE_X, "tile_y": HOUSE_Y, "branch": BELIEF_BRANCH, "current_rung": "belief:monument", "is_queued": false,
		"store_capacity": 0.0, "has_owner_tribe": false, "owner_tribe": 0, "open_to_people": false, "turns_until_lost": -1,
		"own_people": true}
	await _card(_ashfell(_refs()), [monument], HOUSE_X, HOUSE_Y)
	page = await _page_at(HOUSE_X, HOUSE_Y, BELIEF_BRANCH)
	h._assert_hud("a standing monument has a page with no list of goods and a bare Stop-less hint (%s)" % _all_text(page).substr(0, 160),
		page.is_open() and _find_all_meta(page, HudStoresVocab.STORE_PAGE_LIST_SCROLL_META).is_empty()
		and _button_named(page, "Fetch") == null and _button_named(page, "Send workers") != null)
	await h._save("store_page_monument")
	h._hud._supply.close_sheet()
	_release_commands(capture)
	h._hud.update_ladder_rungs(_rungs())
	h._hud.update_ladder_branches([
		{"branch": FOOD_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": GOODS_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
	])

# ---- 6b. THE LONG LIST SCROLLS; THE HEAD AND FOOTER STAY --------------------------------------------------------------------

func _long_store() -> Dictionary:
	var goods: Array = _twenty_goods() + EXTRA_MATERIALS + GEAR_GOODS
	var held: Array = []
	for good in goods:
		held.append({"good": good, "group": "material", "amount": 5.0})
	return _house({"stored_goods": held, "stored_weight": 150.0, "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"turns_until_lost": -1, "store_goals": []})

func _store_page_scroll() -> void:
	var band := _ashfell(_refs(), true, true)
	band["tribe_works"] = [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "", "priority": "normal",
		"bands": [ASHFELL], "workers": 1}]
	for size in [NARROW_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		await _card(band, [_long_store()], HOUSE_X, HOUSE_Y)
		var page: StorePage = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
		await h._settle()
		await h._settle()
		var tag := "%dx%d" % [size.x, size.y]
		var window: Rect2 = h._hud.stage().region().get_global_rect()
		var scroll := _find_all_meta(page, HudStoresVocab.STORE_PAGE_LIST_SCROLL_META)[0] as ScrollContainer
		var card := page as Control
		var title := _find_all_meta(page, "store_goal_title")[0] as Control
		var footer := _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META)[0] as Control
		h._assert_hud("%s: the title and footer are inside the card and the stage region, outside the scroll (%s)" % [tag, card.get_global_rect()],
			card.get_global_rect().encloses(title.get_global_rect()) and card.get_global_rect().encloses(footer.get_global_rect())
			and window.encloses(card.get_global_rect()) and not scroll.is_ancestor_of(title) and not scroll.is_ancestor_of(footer))
		h._assert_hud("%s: the page stops short of the region's foot by the margin (%s in %s)" % [tag, card.get_global_rect(), window],
			card.get_global_rect().end.y <= window.end.y - HudStoresVocab.STORE_PAGE_REGION_MARGIN + 1.0
			and card.get_global_rect().position.y >= window.position.y + HudStoresVocab.STORE_PAGE_REGION_MARGIN - 1.0)
		h._assert_hud("%s: the list is longer than its window, so it scrolls" % tag,
			scroll.get_v_scroll_bar().max_value > scroll.size.y)
		var rows := _find_all_meta(page, "store_goal_row")
		var last := rows[rows.size() - 1] as Control
		scroll.ensure_control_visible(last)
		await h._settle()
		h._assert_hud("%s: the last good (%s) can be scrolled to" % [tag, String(last.get_meta("store_goal_row"))],
			scroll.get_global_rect().grow(1.0).encloses(last.get_global_rect()))
		await h._save("store_page_long_%s" % tag)
		h._hud._supply.close_sheet()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	# A short list leaves no empty scroll area.
	await _card(_ashfell(_refs(), true, true), [_house({"stored_goods": [{"good": "hide", "group": "material", "amount": 15.0}],
		"has_owner_tribe": true, "owner_tribe": TRIBE_ID, "turns_until_lost": -1})], HOUSE_X, HOUSE_Y)
	var short_page: StorePage = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	await h._settle()
	var short_scroll := _find_all_meta(short_page, HudStoresVocab.STORE_PAGE_LIST_SCROLL_META)[0] as ScrollContainer
	h._assert_hud("a one-good list leaves no empty scroll area (%s)" % short_scroll.size,
		short_scroll.size.y <= (short_scroll.get_child(0) as Control).get_combined_minimum_size().y + 2.0)
	h._hud._supply.close_sheet()

# ---- 6c. THE BUILD SHEET: A HEX WITH NO STORE -------------------------------------------------------------------------------

func _build_sheet_states() -> void:
	var tribe_band := _ashfell([], true, true)
	var capture := _capture_commands()
	h._hud._drawercompose._compose.reset_tile_source()
	await _card(tribe_band, [], HOUSE_X, HOUSE_Y)
	# The tribe page's way in: a shared work's row opens the sheet with the tribe pinned (a member's own page opens on that band).
	h._hud._drawercompose.open_tribe_tile_sheet(TRIBE_ID, HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	await h._settle()
	var sheet: Node = h._hud._drawercompose._compose_sheet
	var text := _all_text(sheet)
	h._assert_hud("a bare hex opens the build sheet: the Band picker, a button named for what is built, no crew stepper (%s)" % text,
		text.contains("Band") and text.contains("Build storehouse") and not text.contains("Crew") and not text.contains("Assign crew"))
	h._assert_hud("…and no lone number under the picker, no strip row of marks where there is no chip (%s)" % text,
		not Array(text.split(" | ")).any(func(part: String) -> bool: return part.is_valid_int())
		and _find_all_meta(sheet, HudWorkVocab.WORK_STRIP_CREW_META).is_empty())
	h._assert_hud("a hex with no store reads `No store` on the card for either branch (%s)" % str(h._hud._drawer._land_lines),
		h._hud._drawer._land_lines.any(func(line: String) -> bool: return line.begins_with("Goods stores") and line.ends_with("No store"))
		and h._hud._drawer._land_lines.any(func(line: String) -> bool: return line.begins_with("Food stores") and line.ends_with("No store")))
	await h._save("store_build_sheet")
	var commit := Q.find_meta_node(sheet, HudWidgets.COMPOSE_COMMIT_META) as Button
	_press(commit)
	await h._settle()
	h._assert_hud("with the tribe picked, the button sends `tribe_work` naming the first rung (%s)" % str(capture["sent"]),
		capture["sent"] == ["tribe_work 0 %d %s %d %d %s:storehouse" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y, GOODS_BRANCH]])
	capture["sent"].clear()
	# A band picked (a lone band, so the sheet opens on it): the no-limit crew line, then the explicit build.
	h._hud._drawercompose.close_compose_sheet()
	h._hud._drawercompose._compose.reset_tile_source()
	await _card(_ashfell([]), [], HOUSE_X, HOUSE_Y)
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), GOODS_BRANCH)
	await h._settle()
	sheet = h._hud._drawercompose._compose_sheet
	_press(Q.find_meta_node(sheet, HudWidgets.COMPOSE_COMMIT_META) as Button)
	await h._settle()
	h._assert_hud("with a band picked, it sends the no-limit crew line and then `build` (%s)" % str(capture["sent"]),
		capture["sent"] == ["assign_labor 0 %d tile %s %d %d 0" % [ASHFELL, GOODS_BRANCH, HOUSE_X, HOUSE_Y],
			"build stow 0 %d %d" % [HOUSE_X, HOUSE_Y]])
	capture["sent"].clear()
	_release_commands(capture)
	h._hud._supply.close_sheet()

# ---- 6d. THE PAGE ON THE STAGE ---------------------------------------------------------------------------------------------

func _tribe_house(goods: Array = []) -> Dictionary:
	var held: Array = []
	for good in goods:
		held.append({"good": good, "group": "material", "amount": 5.0})
	return _house({"stored_goods": held, "stored_weight": 5.0 * goods.size(), "has_owner_tribe": true, "owner_tribe": TRIBE_ID,
		"turns_until_lost": -1, "store_goals": []})

func _tribe_band() -> Dictionary:
	var band := _ashfell(_refs(), true, true)
	band["tribe_works"] = [{"x": HOUSE_X, "y": HOUSE_Y, "branch": GOODS_BRANCH, "target_rung": "", "priority": "normal",
		"bands": [ASHFELL], "workers": 1}]
	return band

func _tab_titles() -> Array:
	var stage: StageController = h._hud.stage()
	var out: Array = []
	for button in stage.strip().find_children("%s*" % STRIP_TAB_PREFIX, "Button", true, false):
		out.append((button as Button).text)
	return out

func _tab_button(id: String) -> Button:
	return h._hud.stage().strip().find_child(STRIP_TAB_PREFIX + id, true, false) as Button

func _press_reaches_map(canvas_point: Vector2) -> bool:
	h._unhandled_press_seen = false
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), canvas_point)
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at)
	await h.get_tree().process_frame
	InputProbe.release_left(h.get_viewport(), at)
	await h._settle()
	return h._unhandled_press_seen

## Open the page on the house with `goods` held, and settle.
func _open_house_page(goods: Array) -> StorePage:
	await _card(_tribe_band(), [_tribe_house(goods), _pit({"has_owner_tribe": true, "owner_tribe": TRIBE_ID})], HOUSE_X, HOUSE_Y)
	return await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)

func _store_page_on_stage() -> void:
	var stage: StageController = h._hud.stage()
	var page: StorePage = await _open_house_page(["hide", "spears"])
	h._assert_hud("the page is a work surface on the stage: held, showing, one tab titled for what it is (%s)" % str(_tab_titles()),
		stage.is_showing(HudStageVocab.ID_STORE) and stage.history_ids() == [HudStageVocab.ID_STORE] and _tab_titles() == ["Storehouse"])
	h._assert_hud("the page is a card, not a full-window catcher: its rect is smaller than the window (%s)" % page.get_global_rect(),
		page.get_global_rect().size.x < h.get_viewport().get_visible_rect().size.x * 0.75)
	await h._save("store_page_on_stage")
	# A second store is the SAME tab, brought forward, and the tab is renamed.
	h._show_tile({"x": PIT_X, "y": PIT_Y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0, "relative_height": 6})
	await h._settle()
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), FOOD_BRANCH)
	await h._settle()
	h._assert_hud("a second store shows in the same tab, renamed (%s, %s)" % [str(_tab_titles()), str(stage.history_ids())],
		stage.history_ids() == [HudStageVocab.ID_STORE] and _tab_titles() == ["Storage pit"] and page.view().get("y", -1) == PIT_Y)
	h._hud._supply.open_store_page(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
	await h._settle()
	# Page + Production: two tabs, Back returns to the page.
	var opener := func() -> void: h._hud.note_overlay_channel(OverlayChannels.PRODUCTION_KEY)
	h._hud.production_open_requested.connect(opener)
	var production_bands: Array = h._hud._production._bands()
	h._hud._production.launch(production_bands[0] if not production_bands.is_empty() else _tribe_band())
	await h._settle()
	await h._settle()
	h._assert_hud("the page and Production are two tabs, Production in front (%s)" % str(stage.history_ids()),
		stage.history_ids() == [HudStageVocab.ID_STORE, HudStageVocab.ID_PRODUCTION] and stage.showing_id() == HudStageVocab.ID_PRODUCTION)
	await h._save("store_page_two_tabs")
	# Held behind: a snapshot updates it and leaves it behind.
	_stage([_tribe_band(), _neighbour()], [_tribe_house(["hide", "spears", "wood"]), _pit({"has_owner_tribe": true, "owner_tribe": TRIBE_ID})])
	h._hud._supply.refresh([_tribe_band(), _neighbour()], 2)
	await h._settle()
	var bow_row := _row_of(page, "wood")
	var bow_held := _texts(bow_row) if bow_row != null else "no row"
	h._assert_hud("a snapshot while the page is held behind updates it and does not bring it forward (%s, bow: %s)" % [stage.showing_id(), bow_held],
		stage.showing_id() == HudStageVocab.ID_PRODUCTION and stage.is_open(HudStageVocab.ID_STORE) and bow_held.contains("5 held"))
	var back := stage.strip().find_child("StageBack", true, false) as Button
	_press(back)
	await h._settle()
	h._assert_hud("Back from Production returns to the page", stage.showing_id() == HudStageVocab.ID_STORE and page.is_open())
	h._hud.production_open_requested.disconnect(opener)
	stage.reset()
	await h._settle()
	# Every way out leaves the same state.
	for route in ["esc", "x", "back", "close"]:
		page = await _open_house_page(["hide"])
		match route:
			"esc":
				h._hud.stage_back()
			"x":
				_press(_find_all_meta(page, HudStoresVocab.STORE_SHEET_CLOSE_META)[0] as Button)
			"back":
				_press(stage.strip().find_child("StageBack", true, false) as Button)
			"close":
				h._hud._supply.close_store_page()
		await h._settle()
		h._assert_hud("%s closes the page the one way: not open, no tab, nothing pending (%s)" % [route, str(stage.history_ids())],
			not stage.is_open(HudStageVocab.ID_STORE) and not page.is_open() and _tab_titles().is_empty()
			and page.get_child_count() == 0 and page._order.is_empty() and page._pending.is_empty())
	# A real press on the map beside the page reaches the map and leaves the page open.
	h._canvas_size = WIDE_CANVAS
	page = await _open_house_page(["hide"])
	await h._settle()
	var room: Rect2 = stage.region().get_global_rect()
	var probe := Vector2(page.get_global_rect().position.x - MAP_PROBE_GAP, room.get_center().y)
	var reached: bool = await _press_reaches_map(probe)
	h._assert_hud("a press on the map beside the page reaches the map and leaves the page open (%s)" % probe,
		reached and stage.is_open(HudStageVocab.ID_STORE) and page.is_open())
	# Clicking another tile does not close or change it.
	h._show_tile({"x": CAMP_X, "y": CAMP_Y, "terrain_label": "Alluvial Plain", "tags_text": "none",
		"visibility_state": "active", "habitability": 0.5, "temperature": 12.0, "relative_height": 6})
	await h._settle()
	h._assert_hud("selecting another tile leaves the page on its own store",
		page.is_open() and int(page.view().get("x", -1)) == HOUSE_X and stage.is_showing(HudStageVocab.ID_STORE))
	# The page leaves with its store, and with another people's.
	h._hud.update_tile_improvements([])
	h._hud._supply.refresh([_tribe_band(), _neighbour()], 3)
	await h._settle()
	h._assert_hud("the page leaves the stage when its store is gone", not page.is_open() and not stage.is_open(HudStageVocab.ID_STORE))
	# A map pick hides the page and brings it back.
	page = await _open_house_page(["hide"])
	stage.set_suspended(true)
	await h._settle()
	var hidden := not stage.root().visible
	stage.set_suspended(false)
	await h._settle()
	h._assert_hud("a map pick hides the page and brings it back as it was", hidden and stage.root().visible
		and page.is_open() and stage.is_showing(HudStageVocab.ID_STORE))
	# Fetch opens the Supply sheet above the stage; closing it returns to the page.
	var fetches := _find_all_meta(page, "store_fetch")
	if not fetches.is_empty():
		_press(fetches[0] as Button)
		await h._settle()
		var sheet: SupplySheet = h._hud._supply.sheet()
		var host := sheet.get_parent() as CanvasLayer
		h._assert_hud("Fetch opens the Supply sheet over the stage (its layer %s over the HUD's %s) and the page stays up"
			% [host.layer if host != null else -1, h._hud.layer],
			h._hud._supply.is_sheet_open() and page.is_open() and host != null and host.layer > h._hud.layer)
		await h._save("store_page_fetch_over_stage")
		h._hud._supply.close_supply_sheet()
		await h._settle()
		h._assert_hud("closing the sheet returns to the page", page.is_open() and stage.is_showing(HudStageVocab.ID_STORE))
	stage.reset()
	await h._settle()
	# Fits the stage region at the window sizes, with a long list.
	for size in [h.PREVIEW_CANVAS_SIZE, SMALL_CANVAS, NARROW_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		await _card(_tribe_band(), [_long_store()], HOUSE_X, HOUSE_Y)
		page = await _page_at(HOUSE_X, HOUSE_Y, GOODS_BRANCH)
		await h._settle()
		await h._settle()
		var tag := "%dx%d" % [size.x, size.y]
		var region: Rect2 = stage.region().get_global_rect()
		var strip: Rect2 = stage.strip().get_global_rect()
		var footer := _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META)[0] as Control
		var scroll := _find_all_meta(page, HudStoresVocab.STORE_PAGE_LIST_SCROLL_META)[0] as ScrollContainer
		h._assert_hud("%s: the page lies inside the stage region, below the strip (%s in %s)" % [tag, page.get_global_rect(), region],
			region.grow(RECT_EPSILON).encloses(page.get_global_rect()) and page.get_global_rect().position.y >= strip.end.y - RECT_EPSILON)
		h._assert_hud("%s: the footer is on screen and whole, and the list scrolls" % tag,
			page.get_global_rect().encloses(footer.get_global_rect()) and scroll.get_v_scroll_bar().max_value > scroll.size.y)
		if size == WIDE_CANVAS:
			await h._save("store_page_long_stage_%s" % tag)
		stage.reset()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- 6e. THE EVENT BAR AT THE TOP ----------------------------------------------------------------------------------------

func _store_page_event_bar() -> void:
	var stage: StageController = h._hud.stage()
	h._canvas_size = WIDE_CANVAS
	var bar: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.occupancy_changed.connect(
		func(edge: int, extent: float) -> void: h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, edge, extent))
	bar.set_dock(SIDE_TOP)
	bar.set_recent_count(BAR_ROWS_FEW)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	bar.set_perpendicular_insets(h._hud.left_column_width(), h._hud.right_column_width())
	var events: Array = []
	for i in BAR_ROWS_MANY:
		events.append({"tick": 1, "kind": "tame", "faction": 0, "label": "Event number %d" % i, "detail": "", "seq": 9900 + i})
	bar.ingest_events(events)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	# The full list of a goods store is long by nature (every good it can take), 13 of them held here.
	var page: StorePage = await _open_house_page(_twenty_goods().slice(0, 13))
	await h._settle()
	_assert_page_clear_of_bar(page, bar, "a full list under the bar")
	var scroll := _find_all_meta(page, HudStoresVocab.STORE_PAGE_LIST_SCROLL_META)[0] as ScrollContainer
	h._assert_hud("the list scrolls, only it (%s)" % scroll.get_v_scroll_bar().max_value,
		scroll.get_v_scroll_bar().max_value > scroll.size.y)
	await h._save("store_page_event_bar_top_3840x1050")
	# The bar grows while the page is open: the page gives way.
	bar.set_recent_count(BAR_ROWS_MANY)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	await h._settle()
	_assert_page_clear_of_bar(page, bar, "the bar grew")
	h._assert_hud("with the taller bar the list still scrolls", scroll.get_v_scroll_bar().max_value > scroll.size.y)
	await h._save("store_page_event_bar_grown")
	bar.set_dock(SIDE_BOTTOM)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	await h._settle()
	var window := Rect2(Vector2.ZERO, h.get_viewport().get_visible_rect().size)
	var bottom_bar := Rect2(0.0, window.size.y - bar.occupied_extent(), window.size.x, bar.occupied_extent())
	h._assert_hud("the bar moved to the bottom: the page ends above it (%s vs %s)" % [page.get_global_rect(), bottom_bar],
		page.get_global_rect().end.y <= bottom_bar.position.y + RECT_EPSILON)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	bar.queue_free()
	stage.reset()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## The page starts below the bar and the stage strip, ends above the window's foot, with its head and footer whole.
func _assert_page_clear_of_bar(page: StorePage, bar: EventDockPanel, what: String) -> void:
	var stage: StageController = h._hud.stage()
	var rect := page.get_global_rect()
	var window := Rect2(Vector2.ZERO, h.get_viewport().get_visible_rect().size)
	var strip: Rect2 = stage.strip().get_global_rect()
	var title := _find_all_meta(page, "store_goal_title")[0] as Control
	var footer := _find_all_meta(page, HudStoresVocab.STORE_PAGE_FOOTER_META)[0] as Control
	h._assert_hud("%s: the page starts below the event bar and the strip, ends above the window's foot (%s; bar %.0f, strip %s)"
		% [what, rect, bar.occupied_extent(), strip],
		rect.position.y >= bar.occupied_extent() - RECT_EPSILON and rect.position.y >= strip.end.y - RECT_EPSILON
		and rect.end.y <= window.end.y + RECT_EPSILON)
	h._assert_hud("%s: head and footer are whole inside the page" % what,
		rect.encloses(title.get_global_rect()) and rect.encloses(footer.get_global_rect()))

