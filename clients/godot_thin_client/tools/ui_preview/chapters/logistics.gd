extends RefCounted

## **LOGISTICS L1 -- STORES, THE SUPPLY SHEET AND THE ORB'S SUPPLY ROWS** (#1075,
## `.claude/rules/client/logistics-ui.md`). Four bands, shaped like the decoder's output (`store_rows`, `open_asks`,
## `pooling_links`): Ashfell (chiefless, hungry, short of baskets, spare hide), Thornhollow (a chief, goals set, rich),
## Coppermere (a chief with an open ask) and Mooreside (chiefless, spare). Frames: the Stores zone on a bottom dock (wide)
## and the Stores tab on a side dock (narrow), for a chiefless and a leader band; the Supply sheet; the orb with a chief's ask.
## Appended LAST so no earlier frame moves.

const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const NodeQuery := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const StubInspector := preload("res://tools/ui_preview/stub_inspector.gd")
const BAND_PANEL_RESERVER := &"band_panel"

const EXPECTED_CHECKPOINTS := 161
## The width the food group is drawn at for its ink.
const FOOD_ROW_WIDTH := 900.0
const HudLandPanelVocabRef := preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
## The hex Lowfen camps on.
const LOWFEN_CAMP := Vector2i(30, 12)

const ASHFELL := 9101
const THORNHOLLOW := 9102
const COPPERMERE := 9103
const MOORESIDE := 9104
const TURN := 7
const TARNSIDE := 9105
const BRIGHTWATER := 9106
const BONE_REASON := "Needs Bone-working"

var h
var _sent: Array = []

func _good(good: String, group: String, stock: float, use: float, net: float, forecast: float, runout: float,
		goal: float, goal_value: int, hands: float, short: int, status: int, urgency: int,
		gives: Array = [0, 0, 0]) -> Dictionary:
	return {"good": good, "group": group, "stock": stock, "use": use, "net": net, "forecast": forecast, "runout": runout,
		"goal": goal, "goal_turns": good == "provisions" or good == "fodder", "goal_value": goal_value, "hands": hands,
		"short": short, "status": status, "urgency": urgency, "give_hungry": gives[0], "give_slipping": gives[1],
		"give_routine": gives[2], "people_without": 0.0}

func _band(id: int, band_name: String, leader: String, rows: Array, links: Array, extra: Dictionary = {}) -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = id
	band["band_id"] = id
	band["name"] = band_name
	band["id"] = band_name
	band["faction"] = 0
	if leader != "":
		band["leader_kind"] = 1
		band["leader_name"] = leader
	band["store_rows"] = rows
	band["open_asks"] = []
	band["pooling_links"] = links
	band["transfer_crossings"] = []
	band.merge(extra, true)
	return band

func _link(id: int, tiles: int) -> Dictionary:
	return {"band_id": id, "distance_tiles": tiles, "rung_id": ""}

func _roster() -> Array:
	var ashfell := _band(ASHFELL, "Ashfell", "", [
		_good("provisions", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0),
		_good("fodder", "food", 12.0, 2.0, 0.0, 12.0, -1.0, 0.0, 0, 0.0, 0, 6, 2),
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [0, 6, 9]),
		_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1),
		_good("baskets", "kit", 4.0, 0.0, -0.4, 2.0, -1.0, 0.0, 0, 9.0, 5, 1, 1),
		_good("hoes", "kit", 6.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 6.0, 0, 6, 2),
		_good("bone", "material", 2.0, 0.0, 0.0, 2.0, -1.0, 0.0, 0, 0.0, 0, 4, 2),
	], [_link(THORNHOLLOW, 3), _link(MOORESIDE, 5), _link(COPPERMERE, 8)],
	{"transfer_crossings": [BandFx.transfer_crossing("provisions", 0, 12, 22.0, [], THORNHOLLOW, "Thornhollow")]})
	var thornhollow := _band(THORNHOLLOW, "Thornhollow", "Orrin", [
		_good("provisions", "food", 118.0, 4.0, 3.0, 133.0, -1.0, 60.0, 15, 0.0, 0, 3, 2, [108, 70, 58]),
		_good("fodder", "food", 20.0, 2.0, 0.0, 20.0, -1.0, 40.0, 20, 0.0, 0, 2, 2),
		_good("hide", "material", 35.0, 1.0, 0.5, 37.0, -1.0, 35.0, 35, 0.0, 0, 6, 2, [10, 6, 4]),
		_good("wood", "material", 22.0, 2.0, 0.0, 22.0, -1.0, 40.0, 40, 0.0, 0, 2, 2),
		_good("baskets", "kit", 9.0, 0.0, 0.0, 9.0, -1.0, 9.0, 9, 7.0, 0, 6, 2, [2, 2, 2]),
	], [_link(ASHFELL, 3), _link(COPPERMERE, 4), _link(MOORESIDE, 6)])
	var coppermere := _band(COPPERMERE, "Coppermere", "Mara", [
		_good("provisions", "food", 30.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1),
	], [_link(THORNHOLLOW, 4), _link(MOORESIDE, 4)])
	coppermere["open_asks"] = [{"good": "provisions", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	var mooreside := _band(MOORESIDE, "Mooreside", "", [
		_good("provisions", "food", 90.0, 5.0, 2.0, 100.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [70, 60, 44]),
		_good("hide", "material", 20.0, 0.0, 0.0, 20.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [20, 20, 20]),
	], [_link(ASHFELL, 5), _link(COPPERMERE, 4), _link(THORNHOLLOW, 6)])
	return [ashfell, thornhollow, coppermere, mooreside]

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

## The STORES head's summary cells (`stores_summary_cells` meta): their icons and numbers, left to right.
func _summary_cells(zone: Node) -> Array:
	var found := _find_all_meta(zone, "stores_summary_cells")
	return found[0].get_meta("stores_summary_cells") if not found.is_empty() else []

func _summary_icons(zone: Node) -> Array:
	return _summary_cells(zone).map(func(c): return String(c["icon"]))

func _summary_texts(zone: Node) -> Array:
	return _summary_cells(zone).map(func(c): return String(c["text"]))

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

## Scroll the wide page to its right end, where the Stores flank sits.
func _scroll_to_stores(panel: BandCityPanel) -> void:
	if panel._wide_scroll != null:
		panel._wide_scroll.scroll_horizontal = 100000

func _find_all_meta(root: Node, meta: String, out: Array = []) -> Array:
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_find_all_meta(child, meta, out)
	return out

func run(harness) -> void:
	h = harness
	# Earlier chapters leave their docked panels standing; this one reads a clean strip, so it takes them down first.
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
	h._hud.supply_command_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	var roster := _roster()
	h._hud.update_band_alerts(roster)
	var bandpanel = h._hud._bandpanel

	# ---- WIDE: a chiefless, hungry band ------------------------------------------------------------------
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_band(roster[0])
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_wide_chiefless")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("Stores flows as a zone of the wide shell", zone != null and _texts(zone).contains("STORES"))
	h._assert_hud("…SHORT first, then the groups", _texts(zone).find("SHORT") < _texts(zone).find("FOOD AND FODDER")
		and HudStoresVocab.status_text(roster[0]["store_rows"][0]) == "hungry · short 22")
	var summary := _summary_icons(zone)
	h._assert_hud("…the summary counts short, below goal and kept up as number + icon pairs (%s)" % str(summary),
		summary.size() >= 2 and summary[0] == HudStoresVocab.ICON_WARN and summary[summary.size() - 1] == HudStoresVocab.ICON_CHECK
		and not _texts(zone).contains("kept up"))
	h._assert_hud("…no legend (no goal line, no hands words, no ▼), and it offers Send…", not _texts(zone).contains("hands that carry it")
		and not _texts(zone).contains("drag to set") and not _texts(zone).contains("▼") and _texts(zone).contains("Send…"))
	h._assert_hud("…no goal handle on a chiefless row", _find_all_meta(zone, "store_good").size() > 0)

	# ---- WIDE: a leader band -------------------------------------------------------------------------------
	bandpanel.render_band(roster[1])
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_wide_leader")
	zone = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("a leader band has no legend and no Send…", not _texts(zone).contains("goal · drag to set")
		and not _texts(zone).contains("Send…"))

	# ---- NARROW: the tab, badged -------------------------------------------------------------------------
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(roster[0])
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("stores_narrow_chiefless")
	h._assert_hud("the Stores tab carries the short count", String((panel._tab_badges.get(BandCityPanel.ZONE_STORES, {}) as Dictionary).get("text", "")) == "3")
	bandpanel.render_band(roster[1])
	await h._settle()
	await h._settle()
	await h._save("stores_narrow_leader")

	# ---- THE SHEET ------------------------------------------------------------------------------------------
	var sheet: SupplySheet = h._hud._supply.sheet()
	h._hud._supply.open_sheet(roster[0], SupplyController.MODE_SUPPLY, "provisions")
	await h._settle()
	await h._save("supply_sheet_empty")
	h._assert_hud("the sheet heads Ashfell's hunger", _texts(sheet).contains("Ashfell is short of 22 food"))
	h._assert_hud("…names every band in reach, the chief marked", _texts(sheet).contains("Thornhollow") and _texts(sheet).contains("♛"))
	h._assert_hud("…and the chief's cap reads as what it gives while Ashfell goes hungry",
		_texts(sheet).contains("Gives up to 108 while Ashfell is going hungry"))
	var fill_all: Button = _find_all_meta(sheet, "supply_fill_all")[0]
	fill_all.pressed.emit()
	await h._settle()
	await h._save("supply_sheet_filled")
	h._assert_hud("Fill every need plans the 22 closest-first (got `%s`)" % str(sheet.amounts()),
		SupplyPlan.planned_total(sheet.amounts(), "provisions") == 22)
	var move: Button = _find_all_meta(sheet, "supply_move")[0]
	h._assert_hud("Move names what is asked of chiefs: `%s`" % move.text, move.text.begins_with("Move "))
	_sent.clear()
	move.pressed.emit()
	await h._settle()
	h._assert_hud("Move sends supply_move per giver (got %s)" % str(_sent), not _sent.is_empty()
		and String(_sent[0]["verb"]) == "supply_move" and MAIN_SCRIPT.format_supply_command(_sent[0]).get("line", "").begins_with("supply_move 0 "))

	# Nobody in reach can give: both Fill buttons are disabled and say why.
	h._hud._supply.close_supply_sheet()
	sheet.open(int(roster[0].get("band_id", -1)), SupplyController.MODE_SUPPLY, "provisions", [roster[0]])
	await h._settle()
	var lone_fill: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	var lone_all: Button = _find_all_meta(sheet, "supply_fill_all")[0]
	h._assert_hud("Fill <good> is disabled with nobody to give, and says why (`%s`)" % lone_fill.tooltip_text,
		lone_fill.disabled and lone_fill.tooltip_text.begins_with("No band in reach has"))
	h._assert_hud("Fill every need is disabled with nobody to give, and says why",
		lone_all.disabled and lone_all.tooltip_text == HudStoresVocab.FILL_ALL_NO_GIVER)
	await h._save("supply_sheet_nobody_to_give")
	h._hud._supply.close_supply_sheet()

	# ---- THE ORB ------------------------------------------------------------------------------------------------
	panel.set_dock(SIDE_LEFT)
	h._hud._supply.refresh(roster, TURN)
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("supply_orb")
	var popover: Node = h._hud.turn_orb._popover
	h._assert_hud("the orb names Ashfell's hunger", NodeQuery.has_label_containing(popover, "Ashfell goes hungry next turn"))
	h._assert_hud("…and the chief's ask", NodeQuery.has_label_containing(popover, "Mara asks for 9 food"))
	h._assert_hud("…with Give from the closest band that can give", _texts(popover).contains("Give from Thornhollow") or _texts(popover).contains("Give from Mooreside"))
	h._assert_hud("…and no standing-answer box (the orb closes up under its rows)",
		not _texts(popover).contains("Answer chiefs") and _find_all_meta(popover, "supply_answer_box").is_empty())
	h._hud.turn_orb.toggle_popover()
	await h._settle()

	# ---- THE ORB'S SHORT ROW: Craft > and Supply > by what can actually be done (#1075 follow-up) ------------------
	await _short_row_cases()
	_send_path_cases(roster)
	await _queued_cases()
	await _clean_up_cases()
	await _below_goal_cases()
	_ordered_cases()
	_ask_cases()
	_before_bench_cases()
	await _ordered_frames()
	await _headline_cases()
	await _fodder_vitals_cases()

## A chiefless band short of spears, optionally with a giver in reach and a craft offer that is (or is not) available.
func _spear_band(craftable: bool, giver: bool, short := 2) -> Array:
	var tarnside := _band(TARNSIDE, "Tarnside", "", [
		_good("spears", "kit", 1.0, 0.0, 0.0, 1.0, -1.0, 0.0, 0, 3.0, short, 1, 1),
	], [_link(BRIGHTWATER, 3)], {"craft_offers": [{
		"recipe_id": "spear_bone", "output_item_id": "spears", "output_material_id": "", "available": craftable,
		"suggested": true, "reason": "" if craftable else BONE_REASON}]})
	var brightwater := _band(BRIGHTWATER, "Brightwater", "", [
		_good("spears", "kit", 6.0 if giver else 0.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 0, 4]),
	], [_link(TARNSIDE, 3)])
	return [tarnside, brightwater]

## The sheet's un-counted mentions (TAKE head, Fill button, its tooltip) read the plural, not the roster's heading word.
func _sheet_plural_cases() -> void:
	h._hud._supply.set_item_names({"sled": "Sled"})
	h._hud._supply.set_item_count_names({"sled": {HudStoresVocab.COUNT_NAME_ONE: "sled", HudStoresVocab.COUNT_NAME_MANY: "sleds"}})
	var sled_band := _band(TARNSIDE, "Tarnside", "", [
		_good("sled", "kit", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 2, 1, 1),
		_good("hide", "material", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 3, 1, 1),
	], [])
	var sheet: SupplySheet = h._hud._supply.sheet()
	sheet.open(TARNSIDE, SupplyController.MODE_SUPPLY, "sled", [sled_band])
	await h._settle()
	var texts := _texts(sheet)
	h._assert_hud("sheet: the take head reads the plural (TAKE SLEDS FROM)", texts.contains("TAKE SLEDS FROM"))
	h._assert_hud("sheet: the head counts the item (Tarnside is short of 2 sleds)", texts.contains("Tarnside is short of 2 sleds"))
	var fill: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	h._assert_hud("sheet: the Fill button reads the plural (`%s`)" % fill.text, fill.text == "Fill sleds")
	h._assert_hud("sheet: the no-giver tooltip reads the plural (`%s`)" % fill.tooltip_text,
		fill.tooltip_text == HudStoresVocab.FILL_NO_GIVER_FORMAT % "sleds")
	sheet.open(TARNSIDE, SupplyController.MODE_SUPPLY, "hide", [sled_band])
	await h._settle()
	var hide_fill: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	h._assert_hud("sheet: a material keeps its plain word (`%s`)" % hide_fill.text, hide_fill.text == "Fill hide")
	h._hud._supply.close_supply_sheet()

func _short_actions(roster: Array) -> Array:
	h._hud._supply.refresh(roster, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			return row["supply"]["actions"] as Array
	return []

func _labels(actions: Array) -> Array:
	return actions.map(func(a): return String((a as Dictionary)["label"]))

## The orb's short row (title, detail) for a roster, read after a refresh.
func _short_row_text(roster: Array) -> Dictionary:
	h._hud._supply.refresh(roster, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			return {"title": String(row["label"]), "detail": String(row["detail"])}
	return {}

func _short_row_cases() -> void:
	# The item's counted nouns reach the controller through the real setter, as Hud.gd does from the loadout.
	h._hud._supply.set_item_count_names({"spears": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	var craft_only := _short_actions(_spear_band(true, false))
	h._assert_hud("craftable only: one Craft > button, primary (got %s)" % str(_labels(craft_only)),
		_labels(craft_only) == [HudStoresVocab.ORB_CRAFT_BUTTON] and String(craft_only[0]["variant"]) == "primary")
	var supply_only := _short_actions(_spear_band(false, true))
	h._assert_hud("giver only: one Supply > button, primary (got %s)" % str(_labels(supply_only)),
		_labels(supply_only) == [HudStoresVocab.ORB_SUPPLY_BUTTON] and String(supply_only[0]["variant"]) == "primary")
	h._assert_hud("...naming the good the giver can give", String(supply_only[0]["payload"]["good"]) == "spears")
	var both_roster := _spear_band(true, true)
	var both := _short_actions(both_roster)
	h._assert_hud("both: Craft ghost then Supply primary (got %s)" % str(_labels(both)),
		_labels(both) == [HudStoresVocab.ORB_CRAFT_BUTTON, HudStoresVocab.ORB_SUPPLY_BUTTON]
		and String(both[0]["variant"]) == "ghost" and String(both[1]["variant"]) == "primary")
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("supply_orb_craft_and_supply")
	var popover: Node = h._hud.turn_orb._popover
	h._assert_hud("the orb draws both buttons side by side", _texts(popover).contains("Craft ›") and _texts(popover).contains("Supply ›"))
	var neither_roster := _spear_band(false, false)
	var neither := _short_actions(neither_roster)
	h._assert_hud("neither: no buttons", neither.is_empty())
	var detail := ""
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			detail = String(row["detail"])
	h._assert_hud("...the detail carries the sim's reason (got '%s')" % detail,
		detail == "Short 2 spears · %s" % BONE_REASON)
	var many_row := _short_row_text(_spear_band(false, false))
	h._assert_hud("a band short 2 is 'short of spears' (got '%s')" % many_row.get("title", ""),
		String(many_row.get("title", "")) == "Tarnside is short of spears")
	var one_row := _short_row_text(_spear_band(false, false, 1))
	h._assert_hud("a band short 1 reads 'Short 1 spear' (got '%s')" % one_row.get("detail", ""),
		String(one_row.get("detail", "")).begins_with("Short 1 spear · "))
	var hide_band := _band(TARNSIDE, "Tarnside", "", [
		_good("hide", "material", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 3, 1, 1),
	], [])
	var hide_row := _short_row_text([hide_band])
	h._assert_hud("a material keeps its plain word (got '%s' / '%s')" % [hide_row.get("title", ""), hide_row.get("detail", "")],
		String(hide_row.get("title", "")) == "Tarnside is short of hide" and String(hide_row.get("detail", "")).begins_with("Short 3 hide"))
	# The reason rides only when no button shows: the giver-only band's offer carries one too.
	h._hud._supply.refresh(_spear_band(false, true), TURN)
	var giver_detail := ""
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			giver_detail = String(row["detail"])
	h._assert_hud("...and not while a button shows (got '%s')" % giver_detail,
		giver_detail != "" and not giver_detail.contains(BONE_REASON))
	# Pressing Craft emits the band the controller looked up, not a re-derivation.
	await _sheet_plural_cases()
	h._hud._supply.refresh(both_roster, TURN)
	var got: Array = []
	h._hud._supply.craft_requested.connect(func(band: Dictionary) -> void: got.append(band))
	h._hud._supply.on_orb_action(both[0]["payload"])
	h._assert_hud("Craft emits craft_requested with that band",
		got.size() == 1 and int((got[0] as Dictionary).get("band_id", -1)) == TARNSIDE)
	h._hud.turn_orb.toggle_popover()
	await h._settle()

## **EVERY ONE OF THE FIVE LOGISTICS VERBS, SENT.** `Main.format_supply_command` returned a line with no `message` for a release
## and `Main._send_formatted_command` indexes both, so no order ever left the client; the chapter had only asserted the BUILT
## line. This one goes the whole way a press does: the controller's own `send_*` -> `command_requested` ->
## `Main._on_hud_supply_command` -> `_send_formatted_command` -> `_send_runtime_command` -> an inspector stub that records what
## it was handed. `Main` is stood up without its scene (`_ready` never runs; only `inspector` is set).
func _send_path_cases(roster: Array) -> void:
	var supply: SupplyController = h._hud._supply
	supply.set_item_count_names({"spears": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	supply.refresh(roster, TURN)
	var main = MAIN_SCRIPT.new()
	var inspector := StubInspector.new()
	main.inspector = inspector
	var relay := Callable(main, "_on_hud_supply_command")
	supply.command_requested.connect(relay)
	var ashfell: Dictionary = roster[0]
	supply.send_move(THORNHOLLOW, ASHFELL, "bone", 1)
	supply.send_fill(ASHFELL, "bone")
	supply.send_fill(ASHFELL)
	supply.send_not_now(ASHFELL, "spears")
	supply.send_goal(ashfell, "spears", 12)
	supply.send_goal(ashfell, "provisions", 15)
	# A payload that carries no names still sends, with the fallback words.
	supply.command_requested.emit({"verb": SupplyController.VERB_MOVE, "faction": 0, "from": THORNHOLLOW, "to": ASHFELL,
		"good": "bone", "amount": 1})
	supply.command_requested.disconnect(relay)
	var want := [
		["supply_move 0 %d %d bone 1" % [THORNHOLLOW, ASHFELL], "Moving 1 bone from Thornhollow to Ashfell"],
		["supply_fill 0 %d bone" % ASHFELL, "Filling Ashfell's bone"],
		["supply_fill 0 %d" % ASHFELL, "Filling Ashfell's needs"],
		["supply_not_now 0 %d spears" % ASHFELL, "Told Ashfell not now: spears"],
		["band_goal 0 %d spears 12" % ASHFELL, "Ashfell's goal for spears is now 12"],
		["band_goal 0 %d provisions 15" % ASHFELL, "Ashfell's goal for food is now 15 turns"],
		["supply_move 0 %d %d bone 1" % [THORNHOLLOW, ASHFELL], "Moving goods from a band to a band"],
	]
	h._assert_hud("every logistics verb reaches the inspector (%d of %d sent)" % [inspector.sent.size(), want.size()],
		inspector.sent.size() == want.size())
	for i in mini(inspector.sent.size(), want.size()):
		var got: Dictionary = inspector.sent[i]
		h._assert_hud("sent line %d is `%s` (got `%s`)" % [i, want[i][0], got["line"]], String(got["line"]) == want[i][0])
		h._assert_hud("sent message %d is `%s` (got `%s`)" % [i, want[i][1], got["message"]], String(got["message"]) == want[i][1])
	inspector.free()
	main.free()

# ---- A QUEUED MOVE, shown at once (#1079) ------------------------------------------------------------------------

## A row with the viewer's queued moves on it (`coming` to the receiver, `leaving` from the giver).
func _queued(row: Dictionary, coming: int, leaving: int = 0) -> Dictionary:
	row["coming"] = coming
	row["leaving"] = leaving
	return row

## Ashfell (chiefless, the receiver): food fully covered, stone partly, baskets not at all, and wood a row of its own (held
## nothing, wants nothing, three on the way: status 0 and no figures, as the server publishes it). Thornhollow (a chief, the
## giver) has hide and food leaving. Coppermere's ask is covered by what is coming; Mooreside's is not.
func _queued_roster() -> Array:
	var ashfell := _band(ASHFELL, "Ashfell", "", [
		_queued(_good("provisions", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0), 22),
		_queued(_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1), 2),
		_good("baskets", "kit", 4.0, 0.0, -0.4, 2.0, -1.0, 0.0, 0, 9.0, 5, 1, 1),
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [0, 6, 9]),
		_queued(_good("wood", "material", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 0, 0, 0), 3),
	], [_link(THORNHOLLOW, 3), _link(MOORESIDE, 5), _link(COPPERMERE, 8)])
	var thornhollow := _band(THORNHOLLOW, "Thornhollow", "Orrin", [
		_queued(_good("provisions", "food", 118.0, 4.0, 3.0, 133.0, -1.0, 60.0, 15, 0.0, 0, 3, 2, [108, 70, 58]), 0, 22),
		_queued(_good("hide", "material", 35.0, 1.0, 0.5, 37.0, -1.0, 35.0, 35, 0.0, 0, 6, 2, [10, 6, 4]), 0, 4),
		_queued(_good("stone", "material", 20.0, 1.0, 0.0, 20.0, -1.0, 12.0, 12, 0.0, 0, 6, 2, [8, 8, 8]), 0, 3),
	], [_link(ASHFELL, 3), _link(COPPERMERE, 4), _link(MOORESIDE, 6)])
	var coppermere := _band(COPPERMERE, "Coppermere", "Mara", [
		_queued(_good("provisions", "food", 30.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1), 9),
	], [_link(THORNHOLLOW, 4), _link(MOORESIDE, 4)])
	coppermere["open_asks"] = [{"good": "provisions", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	var mooreside := _band(MOORESIDE, "Mooreside", "Wren", [
		_queued(_good("provisions", "food", 40.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1), 3),
	], [_link(ASHFELL, 5), _link(COPPERMERE, 4), _link(THORNHOLLOW, 6)])
	mooreside["open_asks"] = [{"good": "provisions", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	return [ashfell, thornhollow, coppermere, mooreside]

func _queued_cases() -> void:
	var roster := _queued_roster()
	var ashfell: Dictionary = roster[0]
	var thornhollow: Dictionary = roster[1]
	# ---- the one figure every reader takes ---------------------------------------------------------------------
	var food: Dictionary = HudStoresVocab.row_of(ashfell, "provisions")
	var stone: Dictionary = HudStoresVocab.row_of(ashfell, "stone")
	var wood: Dictionary = HudStoresVocab.row_of(ashfell, "wood")
	h._assert_hud("a covered good is no longer short, and is not hungry however the wire marks it",
		HudStoresVocab.still_short(food) == 0 and not HudStoresVocab.is_short(food) and not HudStoresVocab.is_hungry(food)
		and HudStoresVocab.status_color(food) == HudStyle.HEALTHY)
	h._assert_hud("...its status reads `22 coming` (got `%s`)" % HudStoresVocab.status_text(food),
		HudStoresVocab.status_text(food) == "22 coming")
	h._assert_hud("a partly covered good counts only what is left (got `%s`)" % HudStoresVocab.status_text(stone),
		HudStoresVocab.still_short(stone) == 4 and HudStoresVocab.is_short(stone) and HudStoresVocab.status_text(stone) == "short 4"
		and HudStoresVocab.queued_text(stone) == "2 coming")
	h._assert_hud("a row of only `coming` (wire status 0) is healthy and never hungry",
		not HudStoresVocab.is_short(wood) and not HudStoresVocab.is_hungry(wood) and HudStoresVocab.status_color(wood) == HudStyle.HEALTHY
		and HudStoresVocab.status_text(wood) == "3 coming" and HudStoresVocab.is_drawn(wood))
	var giver_food: Dictionary = HudStoresVocab.row_of(thornhollow, "provisions")
	h._assert_hud("a giver's spare nets what is leaving (108 - 22 = %d)" % HudStoresVocab.give_at(giver_food, HudStoresVocab.URGENCY_HUNGRY),
		HudStoresVocab.give_at(giver_food, HudStoresVocab.URGENCY_HUNGRY) == 86 and HudStoresVocab.queued_text(giver_food) == "22 leaving")
	# ---- the Stores zone, in every dock ------------------------------------------------------------------------
	var panel: BandCityPanel = _panel()
	var bandpanel = h._hud._bandpanel
	h._hud.update_band_alerts(roster)
	for dock in [[SIDE_BOTTOM, "bottom"], [SIDE_LEFT, "left"], [SIDE_RIGHT, "right"], [SIDE_TOP, "top"]]:
		panel.set_dock(int(dock[0]))
		bandpanel.render_band(roster[0])
		panel.set_active_tab(BandCityPanel.ZONE_STORES)
		await h._settle()
		await h._settle()
		_scroll_to_stores(panel)
		await h._settle()
		await h._save("stores_queued_receiver_%s" % dock[1])
		var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
		if int(dock[0]) == SIDE_BOTTOM or int(dock[0]) == SIDE_TOP:
			h._assert_hud("%s dock: the summary and the group count only what is still short" % dock[1],
				zone != null and _summary_texts(zone).size() > 0 and _summary_texts(zone)[0] == "2" and _summary_icons(zone)[0] == HudStoresVocab.ICON_WARN)
		h._assert_hud("%s dock: the tab badge counts only what is still short (got `%s`)" % [dock[1], str((panel._tab_badges.get(BandCityPanel.ZONE_STORES, {}) as Dictionary).get("text", ""))],
			String((panel._tab_badges.get(BandCityPanel.ZONE_STORES, {}) as Dictionary).get("text", "")) == "2")
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_band(roster[1])
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_queued_giver_bottom")
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(roster[1])
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("stores_queued_giver_left")
	# ---- the orb -------------------------------------------------------------------------------------------------
	h._hud._supply.refresh(roster, TURN)
	var rows: Array = h._hud._supply.attention_rows()
	var ashfell_row := {}
	var asks := 0
	var ask_text := ""
	for row in rows:
		var kind := String((row as Dictionary).get("kind", ""))
		if kind == HudStoresVocab.KIND_SHORT:
			ashfell_row = row
		elif kind == HudStoresVocab.KIND_ASK:
			asks += 1
			ask_text = String(row["label"])
	h._assert_hud("the orb keeps Ashfell for what is left (got `%s`)" % str(ashfell_row.get("detail", "")),
		String(ashfell_row.get("detail", "")).begins_with("Short 4 stone") or String(ashfell_row.get("detail", "")).begins_with("Short 5 basket"))
	h._assert_hud("...and its severity is not critical now food is covered", String(ashfell_row.get("severity", "")) != HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL)
	h._assert_hud("a chief's ask the queue covers has no row, a part-covered one asks for the rest (%d row: `%s`)" % [asks, ask_text],
		asks == 1 and ask_text.contains("asks for 6 food"))
	h._hud.turn_orb.set_attention(rows)
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("supply_orb_queued")
	h._hud.turn_orb.toggle_popover()
	await h._settle()
	# ---- the sheet, reopened after a move --------------------------------------------------------------------------
	h._hud._supply.open_sheet(ashfell, SupplyController.MODE_SUPPLY, "stone")
	await h._settle()
	var sheet: SupplySheet = h._hud._supply.sheet()
	await h._save("supply_sheet_reopened")
	h._assert_hud("the reopened sheet needs what is left, not the gross short", _texts(sheet).contains("short 4"))
	h._assert_hud("...and does not list the covered food", not _texts(sheet).contains("Food"))
	var sheet_text := _texts(sheet)
	h._hud._supply.close_supply_sheet()
	var plan := SupplyPlan.candidates(ashfell, "provisions", roster, SupplyPlan.MODE_SUPPLY)
	var thorn_entry := {}
	for entry in plan:
		if int((entry as Dictionary)["id"]) == THORNHOLLOW:
			thorn_entry = entry
	h._assert_hud("a giver's cap on the sheet nets its leaving (got %s)" % str(thorn_entry.get("cap", "?")), int(thorn_entry.get("cap", -1)) == 86)
	h._assert_hud("...and the reopened sheet shows it: Thornhollow gives up to 5 stone, not 8", sheet_text.contains("Gives up to 5 while Ashfell is going short"))

# ---- STORES CLEAN-UP (#1079): food's wire name, no legend, art, figures, summary, names ---------------------------------

const CONFIG_DIR := "../../core_sim/src/data/"
## The narrowest side dock: the band panel's own width less its chrome (`BandCityPanel.PANEL_CHROME_H`).
const NARROWEST_ROW_WIDTH := BandCityPanel.PANEL_WIDTH - BandCityPanel.PANEL_CHROME_H
const FOOD_GOAL_TURNS := 20
const FOOD_USE_PER_TURN := 4.0
const FOOD_BAR_UNITS := 133.0
const COUNT_NAMES := {"baskets": {HudStoresVocab.COUNT_NAME_ONE: "basket", HudStoresVocab.COUNT_NAME_MANY: "baskets"}}

func _config(file: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://") + CONFIG_DIR + file)
	var parsed: Variant = JSON.parse_string(text)
	return parsed as Dictionary if parsed is Dictionary else {}

## The rows of a zone in draw order.
func _row_views(zone: Node) -> Array:
	var out: Array = []
	for node in _find_all_meta(zone, "store_good"):
		if node is StoreRowView:
			out.append(node)
	return out

func _row_for(zone: Node, good: String) -> StoreRowView:
	for view in _row_views(zone):
		if (view as StoreRowView).good() == good:
			return view as StoreRowView
	return null

func _mouse(view: Control, x: float, y: float, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = Vector2(x, y)
	view._gui_input(event)

func _motion(view: Control, x: float, y: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = Vector2(x, y)
	view._gui_input(event)

func _clean_up_cases() -> void:
	var roster := _roster()
	var panel: BandCityPanel = _panel()
	var bandpanel = h._hud._bandpanel
	var equipment: Dictionary = _config("equipment.json").get("items", {})
	var materials: Dictionary = _config("materials.json").get("materials", {})
	var names := {}
	var count_names := {}
	for id in equipment:
		var item: Dictionary = equipment[id]
		names[id] = String(item.get("display_name", id))
		count_names[id] = {HudStoresVocab.COUNT_NAME_ONE: String(item.get("singular_name", id)),
			HudStoresVocab.COUNT_NAME_MANY: String(item.get("plural_name", id))}
	h._hud._supply.set_item_names(names)
	h._hud._supply.set_item_count_names(count_names)
	h._hud._bandpanel.set_item_display_names(names)
	h._hud.update_band_alerts(roster)
	# ---- 1. FOOD IS `provisions` ON THE WIRE, "food" TO THE PLAYER ------------------------------------------------------
	h._assert_hud("food: the client's name for the larder is the wire's (`%s`)" % HudStoresVocab.GOOD_FOOD,
		HudStoresVocab.GOOD_FOOD == "provisions" and HudStoresVocab.is_turns_good("provisions"))
	h._assert_hud("food: the word the player reads is `food`, never `provisions`",
		HudStoresVocab.good_label("provisions") == "food" and HudStoresVocab.good_title("provisions") == "Food"
		and HudStoresVocab.count_label("provisions", 3) == "food" and HudStoresVocab.many_label("provisions") == "food"
		and not HudStoresVocab.tip_text(roster[0]["store_rows"][0]).contains("rovisions")
		and not HudStoresVocab.keep_text(roster[0]["store_rows"][0], 15).contains("rovisions"))
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(roster[1])
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var food_row := _row_for(zone, "provisions")
	h._assert_hud("food: the Stores tab has a food row, first under FOOD AND FODDER, above fodder",
		food_row != null and _row_views(zone).find(food_row) < _row_views(zone).find(_row_for(zone, "fodder")))
	var wrong_word := false
	for view in _row_views(zone):
		if (view as Control)._get_tooltip(Vector2.ZERO).contains("rovisions") or _texts(zone).contains("Provisions"):
			wrong_word = true
	h._assert_hud("food: no `Provisions` text on the Stores tab, in a label or a hover", not wrong_word)
	# A drag on the food row to 20 turns, through the real send path.
	var main = MAIN_SCRIPT.new()
	var inspector := StubInspector.new()
	main.inspector = inspector
	var relay := Callable(main, "_on_hud_supply_command")
	h._hud._supply.command_requested.connect(relay)
	h._hud._supply.refresh(roster, TURN)
	var row_rect := food_row._bar_rect()
	# The drop point from the fixture's own figures, not from the code under test: Thornhollow's food uses 4.0 a turn, so 20 turns is
	# 80 units; the bar is as wide as the fixture's largest figure, its 133 forecast (30 turns of use, 120, is smaller).
	var drop_x := row_rect.position.x + row_rect.size.x * (FOOD_GOAL_TURNS * FOOD_USE_PER_TURN) / FOOD_BAR_UNITS
	var mid_y := food_row.size.y * 0.5
	_mouse(food_row, row_rect.position.x + _handle_offset(food_row), mid_y, true)
	_motion(food_row, drop_x, mid_y)
	_mouse(food_row, drop_x, mid_y, false)
	h._assert_hud("food: a drag to 20 turns sends `band_goal ... provisions 20` (sent %s)"
			% str(inspector.sent.map(func(e): return e["line"])),
		inspector.sent.size() == 1 and String(inspector.sent[0]["line"]) == "band_goal 0 %d provisions %d" % [THORNHOLLOW, FOOD_GOAL_TURNS]
		and String(inspector.sent[0]["message"]) == "Thornhollow's goal for food is now 20 turns")
	h._hud._supply.command_requested.disconnect(relay)
	inspector.free()
	main.free()
	# The food moved chip.
	var moved: Array = h._hud._supply.moved_this_turn(roster[0])
	h._assert_hud("food: a local delivery of food shows its moved chip (%s)" % str(moved),
		moved.size() == 1 and String(moved[0]["good"]) == "provisions" and String(moved[0]["text"]) == "+22")
	# ---- 2. NO LEGEND, NO ▼; HOVER BY POSITION; THE CURSOR; THE TREND ARROW -----
	bandpanel.render_band(roster[1])
	await h._settle()
	await h._settle()
	zone = panel.block_host(BandCityPanel.ZONE_STORES, null)
	food_row = _row_for(zone, "provisions")
	mid_y = food_row.size.y * 0.5
	h._assert_hud("legend: a leader band's Stores tab has no legend words and no ▼",
		not _texts(zone).contains("drag to set") and not _texts(zone).contains("hands that carry") and not _texts(zone).contains("▼"))
	var hide_row := _row_for(zone, "hide")
	var basket_row := _row_for(zone, "baskets")
	h._assert_hud("hover: over the food handle: the goal in turns (`%s`)" % food_row._get_tooltip(_handle_at(food_row)),
		food_row._get_tooltip(_handle_at(food_row)) == "Goal: 15 turns of food. Drag to change.")
	h._assert_hud("hover: over a material's handle: its units",
		hide_row._get_tooltip(_handle_at(hide_row)) == "Goal: 35 hide. Drag to change.")
	h._assert_hud("hover: over a kit's handle: its count in the item's noun (`%s`)" % basket_row._get_tooltip(_handle_at(basket_row)),
		basket_row._get_tooltip(_handle_at(basket_row)) == "Goal: 9 baskets. Drag to change.")
	var tick := _tick_at(basket_row)
	h._assert_hud("hover: over a kit's hands tick: what the workers need (`%s`)" % basket_row._get_tooltip(tick),
		basket_row._get_tooltip(tick) == "Your workers need 7 baskets.")
	var a_few_px := Vector2(HudStoresVocab.MARK_HIT_SLOP - 1.0, 0.0)
	h._assert_hud("hover: both marks answer a few pixels either side of their drawn width",
		basket_row._get_tooltip(tick + a_few_px).begins_with("Your workers") and basket_row._get_tooltip(tick - a_few_px).begins_with("Your workers")
		and food_row._get_tooltip(_handle_at(food_row) + a_few_px).begins_with("Goal:")
		and food_row._get_tooltip(_handle_at(food_row) - a_few_px).begins_with("Goal:"))
	h._assert_hud("hover: anywhere else on the bar the row's own sentence (`%s`)" % food_row._get_tooltip(Vector2(2.0, 2.0)),
		food_row._get_tooltip(Vector2(2.0, 2.0)) == food_row.tooltip_text and food_row.tooltip_text.begins_with("Food — has 118"))
	_motion(food_row, _handle_at(food_row).x, mid_y)
	var over_handle_cursor := food_row.mouse_default_cursor_shape
	_motion(food_row, 2.0, mid_y)
	h._assert_hud("cursor: the handle takes the resize cursor, the rest of the row the pointing hand",
		over_handle_cursor == Control.CURSOR_HSIZE and food_row.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND)
	h._assert_hud("trend: an arrow where the forecast stands a unit or more off the stock, none otherwise",
		HudStoresVocab.trend(food_row._row) == 1 and HudStoresVocab.trend(hide_row._row) == 1
		and HudStoresVocab.trend({"stock": 10.0, "forecast": 8.9}) == -1 and HudStoresVocab.trend({"stock": 10.0, "forecast": 10.9}) == 0
		and HudStoresVocab.trend({"stock": 10.0, "forecast": 9.1}) == 0)
	# ---- 3. THE FIGURES: A LEADER KIT ROW'S SECOND FIGURE IS ITS GOAL ----------------------------------------------------------
	h._assert_hud("figures: a leader kit row reads `have / goal` (`%s`)" % basket_row.figure_text(), basket_row.figure_text() == "9 / 9")
	basket_row._held_value = 11
	h._assert_hud("figures: …and follows the handle while it is held (`%s`)" % basket_row.figure_text(), basket_row.figure_text() == "9 / 11")
	basket_row._held_value = -1
	bandpanel.render_band(roster[0])
	await h._settle()
	await h._settle()
	zone = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("figures: a chiefless band's kit row keeps hands (`%s`)" % _row_for(zone, "baskets").figure_text(),
		_row_for(zone, "baskets").figure_text() == "4 / 9")
	h._assert_hud("figures: …and its other rows state no goal", _row_for(zone, "hide").figure_text() == "14")
	# ---- 4. THE SUMMARY -------------------------------------------------------------------------------------------------------
	h._assert_hud("summary: all kept up only when nothing is short or below goal",
		HudStoresVocab.summary_text(17, 0, 0) == "all 17 kept up" and HudStoresVocab.summary_text(17, 2, 6) == "2 short · 6 below goal · 9 kept up"
		and HudStoresVocab.summary_text(5, 0, 2) == "2 below goal · 3 kept up" and HudStoresVocab.summary_text(4, 2, 2) == "2 short · 2 below goal"
		and HudStoresVocab.summary_text(5, 2, 0) == "2 short · 3 kept up")
	var mixed := _band(ASHFELL, "Ashfell", "", [
		_good("provisions", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0),
		_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1),
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 2, 2),
		_good("wood", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 2, 2),
		_queued(_good("bone", "material", 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 0, 0.0, 4, 1, 1), 4),
		_good("fodder", "food", 12.0, 2.0, 0.0, 12.0, -1.0, 0.0, 0, 0.0, 0, 6, 2),
		_good("bone_awl", "kit", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 0, 2, 2),
	], [])
	var parts := HudStoresVocab.partition(mixed)
	h._assert_hud("summary: two short, two below goal (a covered row is not one), the rest kept up (`%s`)"
			% HudStoresVocab.summary_text(int(parts["drawn"]), (parts["short"] as Array).size(), HudStoresVocab.below_goal_count(parts)),
		HudStoresVocab.below_goal_count(parts) == 2 and (parts["short"] as Array).size() == 2
		and HudStoresVocab.summary_text(int(parts["drawn"]), 2, 2) == "2 short · 2 below goal · 2 kept up")
	h._assert_hud("summary: the ink is the worst short row's, else amber below goal, else green",
		HudStoresVocab.summary_color(parts) == HudStyle.DANGER
		and HudStoresVocab.summary_color({"short": [], "groups": {"food": [], "material": [{"status": 2}], "kit": []}}) == HudStyle.WARN
		and HudStoresVocab.summary_color({"short": [], "groups": {"food": [], "material": [{"status": 6}], "kit": []}}) == HudStyle.HEALTHY)
	# ---- 5. NAMES ARE NEVER CUT ---------------------------------------------------------------------------------------------------
	var widest := 0.0
	var widest_name := ""
	var every_good: Array = equipment.keys() + materials.keys() + ["provisions", "fodder"]
	for id in every_good:
		var title_px := BandStoresView.title_width(HudStoresVocab.good_title(String(id), names))
		if title_px > widest:
			widest = title_px
			widest_name = HudStoresVocab.good_title(String(id), names)
	h._assert_hud("names: the name column's max holds every item and material name in the config (widest `%s` %.1f of %.1f; %d goods)"
			% [widest_name, widest, HudStoresVocab.NAME_WIDTH_MAX, every_good.size()],
		equipment.size() > 0 and materials.size() > 0 and widest <= HudStoresVocab.NAME_WIDTH_MAX)
	h._assert_hud("names: the column is as wide as the widest drawn title, between its two bounds",
		StoreRowView.measure([{"good": "hide"}], false, names, {})[StoreRowView.COL_NAME] == HudStoresVocab.NAME_WIDTH_MIN
		and is_equal_approx(float(StoreRowView.measure([{"good": "stone_dressing"}, {"good": "hide"}], false, names, {})[StoreRowView.COL_NAME]),
			clampf(BandStoresView.title_width(HudStoresVocab.good_title("stone_dressing", names)),
			HudStoresVocab.NAME_WIDTH_MIN, HudStoresVocab.NAME_WIDTH_MAX)))
	# The narrowest side dock, the widest name beside the longest status word: the bar gives, nothing else does.
	var fit_failures: Array[String] = []
	var bars: Array[float] = []
	for id in every_good:
		var long_row := _good(String(id), "kit", 22.0, 3.0, -4.0, 2.0, 2.0, 0.0, 0, 9.0, 22, 0, 0)
		var probe := StoreRowView.new()
		var worst := StoreRowView.measure([long_row], false, names, {})
		worst[StoreRowView.COL_NAME] = HudStoresVocab.NAME_WIDTH_MAX
		probe.setup(long_row, false, names, "", "", HudFormat.ANOTHER_BAND_NAME, worst, COUNT_NAMES)
		h.add_child(probe)
		probe.size = Vector2(NARROWEST_ROW_WIDTH, HudStoresVocab.ROW_HEIGHT)
		if not probe.fits():
			fit_failures.append(String(id))
		bars.append(float(probe._geometry()["bar_w"]))
		probe.queue_free()
	h._assert_hud("names: at the narrowest side dock (%.0f px) every good's name and `hungry · short 22` fit whole (misfits: %s; bar %.0f-%.0f)"
			% [NARROWEST_ROW_WIDTH, str(fit_failures), bars.min(), bars.max()],
		fit_failures.is_empty() and bars.min() >= HudStoresVocab.BAR_MIN_WIDTH)
	var long_figure := _good("hide", "material", 1280.0, 3.0, -4.0, 1300.0, 2.0, 2100.0, 2100, 0.0, 0, 6, 2)
	var figure_cols := StoreRowView.measure([long_figure], true, names, {})
	var figure_font_px := ThemeDB.fallback_font.get_string_size("1280 / 2100", HORIZONTAL_ALIGNMENT_LEFT, -1.0, HudStoresVocab.SMALL_FONT_SIZE).x
	h._assert_hud("figures: the figure column holds the widest figure and its arrow (%.1f of %.1f)"
			% [figure_font_px + HudStoresVocab.TREND_GAP + HudStoresVocab.TREND_HALF_WIDTH * 2.0, float(figure_cols[StoreRowView.COL_HAVE])],
		is_equal_approx(float(figure_cols[StoreRowView.COL_HAVE]),
			figure_font_px + HudStoresVocab.TREND_GAP + HudStoresVocab.TREND_HALF_WIDTH * 2.0)
		and StoreRowView.figure_for(long_figure, true) == "1280 / 2100")
	# ---- 6. ART, NOT DOTS ----------------------------------------------------------------------------------------------------------
	var artless: Array[String] = []
	for id in every_good:
		if ProductionWidgets.icon_for(String(id)) == null:
			artless.append(String(id))
	h._assert_hud("art: every item, material, the larder and fodder has art (missing: %s)" % str(artless), artless.is_empty())
	h._assert_hud("art: the larder wears the food mark and fodder the crop art, one lookup for the bench and Stores",
		ProductionWidgets.icon_for("provisions") == HudSprites.for_mark("food")
		and ProductionWidgets.icon_for("fodder") != null and ProductionWidgets.icon_for("grape") == FloraSprites.texture_for("grapevine"))
	h._assert_hud("art: a good with none draws a faint dot, not a colour key",
		ProductionWidgets.icon_for("no_such_good") == null)
	# The orb's extra goods are `{texture, tip}`.
	h._hud._supply.refresh(roster, TURN)
	var extra: Array = []
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			extra = row["supply"]["goods"]
	h._assert_hud("art: the orb is handed textures and names for its extra goods, not colours (%d)" % extra.size(),
		extra.size() == 2 and extra[0]["texture"] is Texture2D and String(extra[0]["tip"]) != "" and not (extra[0] is Color))
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("supply_orb_good_marks")
	h._assert_hud("art: …and its marks carry the good's name as their hover",
		_hover_tips(h._hud.turn_orb._popover).has("Stone") and _hover_tips(h._hud.turn_orb._popover).has("Baskets"))
	h._hud.turn_orb.toggle_popover()
	await h._settle()
	# ---- the frames ------------------------------------------------------------------------------------------------------------------
	var crowded := _crowded_band(names)
	for case in [["leader", true], ["chiefless", false]]:
		var band := _band(THORNHOLLOW, "Thornhollow", "Orrin" if case[1] else "", crowded.duplicate(true), [])
		h._hud.update_band_alerts([band])
		for dock in [[SIDE_LEFT, "side"], [SIDE_BOTTOM, "bottom"]]:
			panel.set_dock(int(dock[0]))
			bandpanel.render_band(band)
			panel.set_active_tab(BandCityPanel.ZONE_STORES)
			await h._settle()
			await h._settle()
			if int(dock[0]) == SIDE_BOTTOM:
				_scroll_to_stores(panel)
				await h._settle()
			await h._save("stores_%s_%s_17" % [case[0], dock[1]])
			var crowded_zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
			var fault := _alignment_fault(crowded_zone)
			var spare_zero := false
			for view in _row_views(crowded_zone):
				spare_zero = spare_zero or HudStoresVocab.status_text((view as StoreRowView)._row) == "spare 0"
			h._assert_hud("columns: %s / %s dock: %d goods, one bar x and width, one figure x, one status x, nothing clipped (%s)"
					% [case[0], dock[1], _row_views(crowded_zone).size(), fault if fault != "" else "ok"],
				_row_views(crowded_zone).size() >= 17 and fault == "" and not spare_zero)
			if case[1] and int(dock[0]) == SIDE_LEFT:
				await _held_handle_cases(crowded_zone)
	# A band with one `+22` chip and one `1 coming` (and a making count): the moved column exists, on every row.
	var chip_band := _band(ASHFELL, "Ashfell", "", [
		_good("provisions", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0),
		_good("fodder", "food", 12.0, 2.0, 0.0, 12.0, -1.0, 0.0, 0, 0.0, 0, 6, 2),
		_queued(_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [0, 6, 9]), 1),
		_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1),
		_good("baskets", "kit", 4.0, 0.0, -0.4, 2.0, -1.0, 0.0, 0, 9.0, 5, 1, 1),
		_good("bone", "material", 2.0, 0.0, 0.0, 2.0, -1.0, 0.0, 0, 0.0, 0, 4, 2),
	], [_link(THORNHOLLOW, 3)], {"transfer_crossings": [BandFx.transfer_crossing("provisions", 0, 12, 22.0, [], THORNHOLLOW, "Thornhollow")]})
	(chip_band["store_rows"][3] as Dictionary)["making"] = 2
	(chip_band["store_rows"][3] as Dictionary)["maker_band"] = THORNHOLLOW
	h._hud._supply.refresh([chip_band], TURN)
	h._hud.update_band_alerts([chip_band])
	for dock in [[SIDE_LEFT, "side"], [SIDE_BOTTOM, "bottom"]]:
		panel.set_dock(int(dock[0]))
		bandpanel.render_band(chip_band)
		panel.set_active_tab(BandCityPanel.ZONE_STORES)
		await h._settle()
		await h._settle()
		if int(dock[0]) == SIDE_BOTTOM:
			_scroll_to_stores(panel)
			await h._settle()
		await h._save("stores_chips_%s" % dock[1])
		var chip_zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
		var chip_fault := _alignment_fault(chip_zone)
		var moved_cols := float((_row_views(chip_zone)[0] as StoreRowView)._cols[StoreRowView.COL_MOVED])
		h._assert_hud("columns: a band with a `+22` chip and a `1 coming`, %s dock: a moved column, and every row lines up (%s; moved %.0f px)"
				% [dock[1], chip_fault if chip_fault != "" else "ok", moved_cols],
			chip_fault == "" and moved_cols > 0.0)
	panel.set_dock(SIDE_LEFT)

## Why the tab's columns do not line up, or `""` when they do: every row's bar at one x and width, figure at one x, status at one x,
## and nothing clipped (`fits`).
func _alignment_fault(zone: Node) -> String:
	var rows := _row_views(zone)
	if rows.is_empty():
		return "no rows"
	var first: Dictionary = (rows[0] as StoreRowView)._geometry()
	for view in rows:
		var g: Dictionary = (view as StoreRowView)._geometry()
		for key in ["bar_x", "bar_w", "have_x", "status_x"]:
			if not is_equal_approx(float(g[key]), float(first[key])):
				return "%s: %s %.1f vs %.1f" % [(view as StoreRowView).good(), key, float(g[key]), float(first[key])]
		if not (view as StoreRowView).fits():
			return "%s clipped" % (view as StoreRowView).good()
	return ""

## A held handle moves nothing: the bar's rect and every column are the same held as at rest, and the `keep ...` words are not cut.
func _held_handle_cases(zone: Node) -> void:
	var view := _row_for(zone, "provisions")
	var at_rest: Dictionary = view._geometry()
	view._held_value = 31
	var held: Dictionary = view._geometry()
	var right_edge := view.held_words_right()
	var limit := view.size.x - float(HudStoresVocab.ROW_PADDING)
	h._assert_hud("columns: a held handle leaves the bar and columns where they were, and its `keep` words are not cut (%.1f of %.1f)"
			% [right_edge, limit],
		at_rest == held and right_edge <= limit + 0.01 and view.status_origin_x() > float(held["have_x"]))
	view._held_value = -1

## The hover texts of every control under `root`.
func _hover_tips(root: Node) -> Array:
	var tips: Array = []
	for node in root.find_children("*", "Control", true, false):
		if (node as Control).tooltip_text != "":
			tips.append((node as Control).tooltip_text)
	return tips

## A row's handle, as a position inside the row.
func _handle_at(view: StoreRowView) -> Vector2:
	var rect := view._bar_rect()
	return Vector2(rect.position.x + view._px(view._goal_units()), rect.get_center().y)

## A kit row's hands tick, as a position inside the row.
func _tick_at(view: StoreRowView) -> Vector2:
	var rect := view._bar_rect()
	return Vector2(rect.position.x + view._px(float(view._row.get("hands", 0.0))), rect.get_center().y)

## Where on the bar the handle stands now, from the bar's own left edge.
func _handle_offset(view: StoreRowView) -> float:
	return view._px(view._goal_units())

## Seventeen goods with the longest real names in the config, for the crowded frames.
func _crowded_band(names: Dictionary) -> Array:
	var rows: Array = [
		_good("provisions", "food", 22.0, 6.0, -5.0, 0.0, 3.0, 60.0, 15, 0.0, 22, 0, 0),
		_good("fodder", "food", 12.0, 2.0, 0.0, 12.0, -1.0, 40.0, 20, 0.0, 0, 6, 2),
	]
	var materials := ["hide", "wood", "stone", "bone", "cordage", "fibre", "leather", "timber", "tea", "grape"]
	for i in materials.size():
		var status := 1 if i == 2 else (2 if i % 3 == 0 else 3)
		rows.append(_good(materials[i], "material", 128.0 if i == 0 else 30.0 + float(i), 1.0, 0.0, 30.0, -1.0,
			210.0 if i == 0 else 40.0, 210 if i == 0 else 40, 0.0, 6 if i == 2 else 0, status, 1 if i == 2 else 2,
			[4, 4, 4] if status == 3 else [0, 0, 0]))
	var kits := ["stone_dressing", "wayfinding", "bone_awl", "carpenters_bench", "earthmoving"]
	for i in kits.size():
		rows.append(_good(kits[i], "kit", 6.0, 0.0, 0.0, 6.0 if i % 2 == 0 else 3.0, -1.0, 8.0, 8, 7.0, 2 if i == 1 else 0,
			1 if i == 1 else 6, 1 if i == 1 else 2))
	return rows

# ---- BELOW GOAL LEADS SOMEWHERE, AND THE WORK BAR SHOWS FOOD AFTER EATING (#1079) ------------------------------------
## Lowfen is a leader band at food 95 of 172 with the larder falling (-0.717 a turn; the band eats 6.625), so its row reads
## `below goal`. Its other rows are one of each click outcome.
const LOWFEN := 9201
const LOWFEN_FOOD_NET := -0.717
const LOWFEN_FOOD_USE := 6.625

func _lowfen_order(kind: String, owned: bool = true) -> Dictionary:
	return {"kind": kind, "target": 26, "priority": "high", "chief_owned": owned, "draw": 6.5, "on_hand": 95.0,
		"has_site": false, "site_x": 0, "site_y": 0, "sustainable": 8.0, "has_consumers": true,
		"hold_heads": 13, "hold_wanted": 25, "refill_heads": 0, "refill_wanted": 0, "take": 3.9, "limit": "hands"}

func _lowfen(food_order_owned: bool = true) -> Dictionary:
	var rows := [
		# below goal and falling, with a food order -> the order's sheet
		_good("provisions", "food", 95.0, LOWFEN_FOOD_USE, LOWFEN_FOOD_NET, 94.0, -1.0, 172.0, 26, 0.0, 0, 2, 2),
		# short, nobody in reach can give -> the Supply sheet anyway
		_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1),
		# a kit row below goal that the band can make -> the Production overlay
		_good("baskets", "kit", 3.0, 0.0, 0.0, 3.0, -1.0, 8.0, 8, 7.0, 0, 2, 2),
		# below goal, no order, not a kit, a band in reach can give -> the Supply sheet
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 30.0, 30, 0.0, 0, 2, 2),
		# below goal, no order, nobody can give -> nowhere
		_good("wood", "material", 10.0, 1.0, 0.0, 9.0, -1.0, 40.0, 40, 0.0, 0, 2, 2),
		# filling (forecast rising) -> nowhere, though it has a fodder order
		_good("fodder", "food", 5.0, 2.0, 0.0, 9.0, -1.0, 40.0, 20, 0.0, 0, 2, 2),
	]
	return _band(LOWFEN, "Lowfen", "Wren", rows, [_link(MOORESIDE, 3)], {
		"band_orders": [_lowfen_order("food", food_order_owned), _lowfen_order("fodder")],
		"craft_offers": [{"recipe_id": "basket_weave", "output_item_id": "baskets", "output_material_id": "",
			"available": true, "suggested": true, "reason": ""}]})

func _tab_rows() -> Control:
	return _panel().block_host(BandCityPanel.ZONE_STORES, null)

func _press_row(zone: Control, good: String) -> void:
	var view := _row_for(zone, good)
	_mouse(view, float(HudStoresVocab.ROW_PADDING) + 2.0, view.size.y * 0.5, true)

func _nothing_open() -> bool:
	return not h._hud._supply.is_sheet_open() and not h._hud.is_production_open()

func _close_everything() -> void:
	h._hud._supply.close_supply_sheet()
	h._hud._jobs.close()
	h._hud.release_selection()

func _on_focus(x: int, y: int) -> void:
	var tile: Dictionary = BaseFx.food_tile_fixture()
	tile["x"] = x
	tile["y"] = y
	h._show_tile(tile)

func _below_goal_cases() -> void:
	var panel: BandCityPanel = _panel()
	var bandpanel = h._hud._bandpanel
	var lowfen := _lowfen()
	# The order's job picks the band's camp, so the camp has a hex.
	lowfen.merge({"current_x": LOWFEN_CAMP.x, "current_y": LOWFEN_CAMP.y}, true)
	var mooreside: Dictionary = _roster()[3]
	var bands := [lowfen, mooreside]
	h._hud._supply.refresh(bands, TURN)
	h._hud.update_band_alerts(bands)
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(lowfen)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("stores_below_goal")
	var zone := _tab_rows()
	var food_row: Dictionary = lowfen["store_rows"][0]
	var fodder_row: Dictionary = lowfen["store_rows"][5]
	# ---- A. filling vs below goal ---------------------------------------------------------------------------------
	h._assert_hud("below goal: a falling larder under its goal reads `below goal` in amber",
		HudStoresVocab.status_text(food_row) == "below goal" and HudStoresVocab.status_color(food_row) == HudStyle.WARN
		and HudStoresVocab.is_below_goal(food_row) and not HudStoresVocab.is_filling(food_row))
	h._assert_hud("filling: a rising row under its goal reads `filling` in dim ink and is not below goal",
		HudStoresVocab.status_text(fodder_row) == "filling" and HudStoresVocab.status_color(fodder_row) == HudStyle.INK_DIM
		and HudStoresVocab.is_filling(fodder_row) and not HudStoresVocab.is_below_goal(fodder_row))
	var parts := HudStoresVocab.partition(lowfen)
	h._assert_hud("summary: 1 short, 4 below goal, 1 filling left out and no `kept up` (got `%s`)"
			% HudStoresVocab.summary_text(int(parts["drawn"]), 1, 4, 1),
		HudStoresVocab.summary_text(6, 1, 4, 1) == "1 short · 4 below goal"
		and HudStoresVocab.below_goal_count(parts) == 4 and HudStoresVocab.filling_count(parts) == 1)
	h._assert_hud("summary: only filling rows left reads `2 filling`; all kept up still reads `all 5 kept up`",
		HudStoresVocab.summary_text(2, 0, 0, 2) == "2 filling" and HudStoresVocab.summary_text(5, 0, 0, 0) == "all 5 kept up"
		and HudStoresVocab.summary_text(14, 0, 0, 2) == "12 kept up")
	h._assert_hud("summary: the head's ink is healthy with nothing short or below goal, amber with a below-goal row",
		HudStoresVocab.summary_color({"short": [], "groups": {"food": [fodder_row], "material": [], "kit": []}}) == HudStyle.HEALTHY
		and HudStoresVocab.summary_color(parts) != HudStyle.HEALTHY)
	h._assert_hud("the status joins the making count on a filling row (`filling · 2 being made`)",
		HudStoresVocab.status_with_making(_queued_making(fodder_row.duplicate(), 2)) == "filling · 2 being made")
	# ---- B. what a click does, driving the real rows ---------------------------------------------------------------
	_close_everything()
	_press_row(zone, "stone")
	h._assert_hud("click: a short row opens the Supply sheet on it, though nobody can give",
		h._hud._supply.is_sheet_open() and h._hud._supply.sheet().good() == "stone")
	_close_everything()
	# The map's part: the camp the job picks is shown.
	h._hud.alert_focus_requested.connect(_on_focus)
	_press_row(zone, "provisions")
	await h._settle()
	h._assert_hud("click: below goal with a chief's food order opens that order's job, not the Supply sheet (%s)"
			% h._hud._jobs.subject_key(),
		not h._hud._supply.is_sheet_open() and h._hud._jobs.is_open()
		and h._hud._jobs.subject_key() == "%s%d:food" % [JobVocab.KIND_SUBJECT, int(lowfen["entity"])])
	var note := _job_note()
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("stores_below_goal_order_job")
	h._assert_hud("click: the food order's job says the food falls",
		JobReadout.has_text(h._hud._jobs.view, "Food in store falls 2.60 a turn, after eating."))
	h._assert_hud("click: the food order's job states what holds it up, under its hands (got `%s`)" % note,
		note == "Falling — 12 hands short of keeping up"
		and JobReadout.has_text(h._hud._jobs.view, "Lowfen eats 6.5 food a turn."))
	h._hud.alert_focus_requested.disconnect(_on_focus)
	_close_everything()
	_press_row(zone, "hide")
	h._assert_hud("click: below goal, no order, not a kit, a band in reach can give -> the Supply sheet on it",
		h._hud._supply.is_sheet_open() and h._hud._supply.sheet().good() == "hide")
	await h._settle()
	await h._save("supply_sheet_below_goal")
	var sheet: SupplySheet = h._hud._supply.sheet()
	var sheet_text := _texts(sheet)
	h._assert_hud("sheet: a below-goal good heads `Lowfen is 16 hide below its goal` (got `%s`)" % sheet_text.substr(0, 200),
		sheet_text.contains("Lowfen is 16 hide below its goal") and not sheet_text.contains("Nothing is short"))
	# Only hide is listed on the left, reading `below goal`; stone is short, so it is listed first.
	h._assert_hud("sheet: the short good is listed first, the opened good after it, reading `below goal`",
		sheet_text.find("short 6") >= 0 and sheet_text.find("short 6") < sheet_text.find("below goal"))
	h._assert_hud("sheet: the opened good stays picked though stone is short", sheet.good() == "hide")
	var fill_hide: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	fill_hide.pressed.emit()
	await h._settle()
	h._assert_hud("sheet: Fill hide plans the 16 up to the goal (got %s)" % str(sheet.amounts()),
		SupplyPlan.planned_total(sheet.amounts(), "hide") == 16)
	await h._save("supply_sheet_below_goal_filled")
	# Fill every need stays the SHORT goods only: with stone in reach it plans the stone and leaves the below-goal hide alone.
	var stone_giver := _roster()[3] as Dictionary
	(stone_giver["store_rows"] as Array).append(_good("stone", "material", 20.0, 0.0, 0.0, 20.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [10, 10, 10]))
	sheet.open(LOWFEN, SupplyController.MODE_SUPPLY, "hide", [lowfen, stone_giver])
	await h._settle()
	var fill_all_btn: Button = _find_all_meta(sheet, "supply_fill_all")[0]
	fill_all_btn.pressed.emit()
	await h._settle()
	h._assert_hud("sheet: Fill every need plans the short stone (6) and leaves the below-goal hide alone (%s)" % str(sheet.amounts()),
		SupplyPlan.planned_total(sheet.amounts(), "stone") == 6 and SupplyPlan.planned_total(sheet.amounts(), "hide") == 0
		and SupplyPlan.left_goods(lowfen, SupplyPlan.MODE_SUPPLY).size() == 1)
	# Fill disabled with nothing wanted says so, not "no band has any to give".
	var lone := _lowfen()
	(lone["store_rows"][3] as Dictionary)["stock"] = 40.0
	(lone["store_rows"][3] as Dictionary)["status"] = HudStoresVocab.STATUS_KEPT_UP
	sheet.open(LOWFEN, SupplyController.MODE_SUPPLY, "hide", [lone, mooreside])
	await h._settle()
	var no_need: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	h._assert_hud("sheet: Fill hide greyed because nothing is wanted says `Lowfen needs no hide.` (got `%s`)" % no_need.tooltip_text,
		no_need.disabled and no_need.tooltip_text == "Lowfen needs no hide."
		and _texts(sheet).contains("Lowfen is not short of hide"))
	h._assert_hud("sheet: a good at goal heads in plain ink, not amber",
		_find_head_ink(sheet) == HudStyle.INK)
	_close_everything()
	_press_row(zone, "wood")
	h._assert_hud("click: below goal, no order, nobody can give -> nothing opens", _nothing_open())
	_press_row(zone, "fodder")
	h._assert_hud("click: a filling row does not open its fodder order -> nothing opens", _nothing_open())
	var wood_view := _row_for(zone, "wood")
	var hide_view := _row_for(zone, "hide")
	h._assert_hud("click: a row that leads nowhere has no pointer cursor and keeps its chevron column; one that leads has both",
		not wood_view.leads() and wood_view.mouse_default_cursor_shape == Control.CURSOR_ARROW
		and hide_view.leads() and hide_view.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND
		and is_equal_approx(float(wood_view._geometry()["status_x"]), float(hide_view._geometry()["status_x"])))
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	wood_view._focused = true
	wood_view._gui_input(enter)
	h._assert_hud("click: Enter on a row that leads nowhere does nothing", _nothing_open())
	wood_view._focused = false
	h._assert_hud("click: the resolver answers supply / order / craft / nothing by the five rules",
		SupplyController.row_outcome(lowfen, "stone", bands) == "supply"
		and SupplyController.row_outcome(lowfen, "provisions", bands) == "order"
		and SupplyController.row_outcome(lowfen, "baskets", bands) == "craft"
		and SupplyController.row_outcome(lowfen, "hide", bands) == "supply"
		and SupplyController.row_outcome(lowfen, "wood", bands) == "nothing"
		and SupplyController.row_outcome(lowfen, "fodder", bands) == "nothing")
	h._assert_hud("click: a released food order still leads to its sheet",
		SupplyController.row_outcome(_lowfen(false), "provisions", bands) == "order")
	await h._save("stores_below_goal_no_chevron")
	var opens: Array = []
	var counter := func() -> void: opens.append(true)
	h._hud.production_open_requested.connect(counter)
	_press_row(zone, "baskets")
	await h._settle()
	h._hud.production_open_requested.disconnect(counter)
	h._assert_hud("click: a kit row below goal that the band can make asks the Production overlay to open, and no sheet opens",
		opens.size() == 1 and not h._hud._supply.is_sheet_open())

	_order_cases()

	# ---- D. the work bar's food chip ----------------------------------------------------------------------------------
	var food_source := {
		WorkOverlayModel.ROW_KEY: "herd:1", WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_HUNT,
		WorkOverlayModel.ROW_RING_KIND: "food", WorkOverlayModel.ROW_WORKERS: 13, WorkOverlayModel.ROW_WANTED: 25,
		WorkOverlayModel.ROW_ACCOUNTS: [{WorkOverlayModel.ACCOUNT_ID: "food", WorkOverlayModel.ACCOUNT_RATE: 5.908,
			WorkOverlayModel.ACCOUNT_MAIN: true}, {WorkOverlayModel.ACCOUNT_ID: "fodder", WorkOverlayModel.ACCOUNT_RATE: 0.4,
			WorkOverlayModel.ACCOUNT_MAIN: false}],
	}
	var kinds := WorkOverlayModel.build_kinds(lowfen, [food_source])
	var chip: Dictionary = kinds[0]
	h._assert_hud("food kind: the food chip shows the larder's net, `−0.72 food` (got `%s`)" % chip[WorkOverlayModel.KIND_RATE_TEXT],
		String(chip[WorkOverlayModel.KIND_RATE_TEXT]) == "−0.72 food" and bool(chip[WorkOverlayModel.KIND_RATE_WARN]))
	h._assert_hud("food kind: the tooltip states both halves and the by-product (got `%s`)" % chip[WorkOverlayModel.KIND_TOOLTIP],
		String(chip[WorkOverlayModel.KIND_TOOLTIP]).contains("Brings in 5.91 food a turn · eats 6.62")
		and String(chip[WorkOverlayModel.KIND_TOOLTIP]).contains("+0.40 fodder a turn"))
	var rising := _lowfen()
	(rising["store_rows"][0] as Dictionary)["net"] = 2.1
	var rising_chip: Dictionary = WorkOverlayModel.build_kinds(rising, [food_source])[0]
	h._assert_hud("food kind: a rising larder reads `+2.1`-style, not warned (got `%s`)" % rising_chip[WorkOverlayModel.KIND_RATE_TEXT],
		String(rising_chip[WorkOverlayModel.KIND_RATE_TEXT]) == "+2.10 food" and not bool(rising_chip[WorkOverlayModel.KIND_RATE_WARN]))
	var foreign := _band(9300, "Elsewhere", "", [], [])
	var foreign_chip: Dictionary = WorkOverlayModel.build_kinds(foreign, [food_source])[0]
	h._assert_hud("food kind: a band with no store row keeps the old chip (got `%s`)" % foreign_chip[WorkOverlayModel.KIND_RATE_TEXT],
		String(foreign_chip[WorkOverlayModel.KIND_RATE_TEXT]) == "+5.91 food" and not bool(foreign_chip[WorkOverlayModel.KIND_RATE_WARN]))
	var group: Dictionary = BandGroupsModel.groups(kinds, "")[0]
	h._assert_hud("band panel: the food group's hover carries what is brought in and eaten (%s)" % group["tooltip"],
		String(group["tooltip"]).contains("Brings in 5.91 food a turn · eats 6.62"))
	var row := BandRow.new()
	h.add_child(row)
	var inks: Array = []
	for set_of: Array in [kinds, WorkOverlayModel.build_kinds(rising, [food_source])]:
		row.show_band(BandGroupsModel.groups(set_of, ""), {}, 0, FOOD_ROW_WIDTH, HudLandPanelVocabRef.BAND_WORD_SIZE)
		var thing: ThingsRow.Thing = row.group_buttons()[0]
		inks.append(thing._figure.get_theme_color("font_color"))
	h._assert_hud("band panel: a falling larder's food group is in the danger ink, a rising one is not (%s)" % str(inks),
		inks == [LookStyle.DANGER, LookStyle.INK])
	row.queue_free()


## The line under the open job's hands, `""` when it has none.
func _job_note() -> String:
	for column: Dictionary in h._hud._jobs.model().get("columns", []):
		if String(column["id"]) == "hands":
			return String(column.get("note", ""))
	return ""

## The state line an order's job wears.
func _line_for(band: Dictionary, order: Dictionary) -> Dictionary:
	var said := JobModelKind.state({"band": band, "item_names": {"baskets": "Baskets"}, "order": order})
	return {"text": String(said.get("text", "")), "tip": String(said.get("tip", ""))}

func _order_cases() -> void:
	var band := _lowfen()
	var base := _lowfen_order("food")
	base["hold_heads"] = 25
	base["take"] = 7.0
	var slow := base.duplicate()
	slow["refill_wanted"] = 4
	slow["refill_heads"] = 2
	var hands_slow := _line_for(band, slow)
	h._assert_hud("order job line: hands-limited, not falling (got `%s`)" % hands_slow["text"],
		hands_slow["text"] == "Refilling slowly — 2 hands short" and hands_slow["tip"] == "The band has no more hands to send.")
	var falling := _line_for(band, _lowfen_order("food"))
	h._assert_hud("order job line: hands-limited, falling (got `%s`)" % falling["text"],
		falling["text"] == "Falling — 12 hands short of keeping up")
	var kit := base.duplicate()
	kit["limit"] = "kit"
	kit["limit_item"] = "baskets"
	kit["limit_count"] = 7
	kit["refill_wanted"] = 4
	kit["on_hand"] = 10.0
	var kit_line := _line_for(band, kit)
	h._assert_hud("order job line: kit-limited (got `%s` / `%s`)" % [kit_line["text"], kit_line["tip"]],
		kit_line["text"] == "Holding — short 7 baskets to refill" and kit_line["tip"] == "Hands are free, but the band has no more baskets to give them.")
	var land := base.duplicate()
	land["limit"] = "land"
	land["land_gives"] = 4.2
	land["refill_wanted"] = 4
	land["on_hand"] = 10.0
	var land_line := _line_for(band, land)
	h._assert_hud("order job line: land-limited (got `%s`)" % land_line["text"],
		land_line["text"] == "Holding — the patches near camp give 4.2 a turn at most"
		and land_line["tip"] == "More hands would not bring in more: the sites in reach give no more than this.")
	var at_target := base.duplicate()
	at_target["limit"] = ""
	at_target["on_hand"] = 500.0
	at_target["refill_wanted"] = 0
	var target_line := _line_for(band, at_target)
	h._assert_hud("order job line: at target (got `%s`)" % target_line["text"], target_line["text"] == "At target")
	var released := _line_for(band, _lowfen_order("food", false))
	h._assert_hud("order job line: a released order shows no state line (got `%s`)" % released["text"], released["text"] == "")

func _queued_making(row: Dictionary, making: int) -> Dictionary:
	row["making"] = making
	return row

## The ink of the Supply sheet's head sentence (the label carrying `supply_head`).
func _find_head_ink(sheet: Node) -> Color:
	for node in _find_all_meta(sheet, "supply_head"):
		return (node as Label).get_theme_color("font_color")
	return Color.TRANSPARENT

# ---- A SHORTAGE THAT IS ALREADY ORDERED DOES NOT NAG (#1079) ---------------------------------------------------------
const TRAP_RECIPE := "trap_snare"

## One bench order for traps (`count`, `made`; `severity` "" working, "neutral" waiting for hands, "danger" cannot go on).
func _trap_order(count: int, made: int, severity: String, reason: String) -> Dictionary:
	return {"recipe_id": TRAP_RECIPE, "count": count, "made": made, "blocked_severity": severity, "blocked_reason": reason,
		"for_tribe": 0, "for_bands": []}

## A chiefless band short of 2 traps (and, optionally, 3 hide), with `orders` on its bench and a neighbour making `making`.
func _trap_band(orders: Array, making: int = 0, hide_short: bool = false) -> Dictionary:
	var trap_row := _good("traps", "kit", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 2.0, 2, 1, 1)
	trap_row["making"] = making
	var rows := [trap_row]
	if hide_short:
		rows.append(_good("hide", "material", 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 3, 1, 1))
	return _band(TARNSIDE, "Tarnside", "", rows, [], {
		"bench": {"workers": 0, "orders": orders},
		"craft_offers": [{"recipe_id": TRAP_RECIPE, "output_item_id": "traps", "output_material_id": "",
			"available": false, "suggested": true, "reason": ""}]})

func _orb_row(band: Dictionary) -> Dictionary:
	return _short_row_text([band])

func _row_status(band: Dictionary, good: String) -> String:
	return HudStoresVocab.status_with_making(HudStoresVocab.row_of(HudStoresVocab.with_orders(band), good))

func _row_tip(band: Dictionary, good: String) -> String:
	return HudStoresVocab.tip_text(HudStoresVocab.row_of(HudStoresVocab.with_orders(band), good))

func _ordered_cases() -> void:
	h._hud._supply.set_item_names({"traps": "Traps"})
	h._hud._supply.set_item_count_names({"traps": {HudStoresVocab.COUNT_NAME_ONE: "trap", HudStoresVocab.COUNT_NAME_MANY: "traps"}})
	var waiting := _trap_band([_trap_order(2, 0, "neutral", "No spare hands this turn")])
	h._assert_hud("ordered: an order that waits for hands silences the orb (got %s)" % str(_orb_row(waiting)), _orb_row(waiting).is_empty())
	h._assert_hud("ordered: Stores says `short 2 · 2 ordered` and the tip says what it waits for (got `%s`)" % _row_status(waiting, "traps"),
		_row_status(waiting, "traps") == "short 2 · 2 ordered"
		and _row_tip(waiting, "traps").contains("2 ordered at the bench · waiting: No spare hands this turn"))
	h._assert_hud("ordered: the Stores badge count still counts the shortage",
		HudStoresVocab.short_count(waiting) == 1)
	var working := _trap_band([_trap_order(2, 0, "", "")])
	h._assert_hud("ordered: an order with a crew silences the orb too", _orb_row(working).is_empty())
	# A part-stocked order is a forecast (`short_to_finish`), not a block: severity stays empty, so it covers its units.
	var forecast := _trap_order(2, 0, "", "")
	forecast["short_to_finish"] = [{"material_id": "fibre", "amount": 1.0}]
	h._assert_hud("ordered: a part-stocked order (short_to_finish, no block) still covers its units",
		_orb_row(_trap_band([forecast])).is_empty())
	var half := _trap_band([_trap_order(2, 1, "neutral", "No spare hands this turn")])
	var half_row := _orb_row(half)
	h._assert_hud("ordered: 1 of 2 made leaves `Short 1 trap` (got `%s`)" % half_row.get("detail", ""),
		String(half_row.get("detail", "")) == "Short 1 trap" and String(half_row.get("title", "")) == "Tarnside is short of traps")
	var blocked := _trap_band([_trap_order(2, 0, "danger", "Short 3.0 fibre")])
	var blocked_row := _orb_row(blocked)
	h._assert_hud("ordered: an order short of materials keeps the alert and says why (got `%s`)" % blocked_row.get("detail", ""),
		String(blocked_row.get("detail", "")) == "Short 2 traps · Short 3.0 fibre"
		and _row_status(blocked, "traps") == "short 2")
	var mixed := _trap_band([_trap_order(2, 0, "neutral", "No spare hands this turn")], 0, true)
	var mixed_row := _orb_row(mixed)
	h._assert_hud("ordered: two goods short, one ordered: the row names the other (got `%s` / `%s`)"
			% [mixed_row.get("title", ""), mixed_row.get("detail", "")],
		String(mixed_row.get("title", "")) == "Tarnside is short of hide" and String(mixed_row.get("detail", "")) == "Short 3 hide")
	var neighbour := _trap_band([], 2)
	h._assert_hud("ordered: a neighbour making all of it silences the orb (got %s)" % str(_orb_row(neighbour)), _orb_row(neighbour).is_empty())
	var both := _trap_band([_trap_order(2, 0, "neutral", "No spare hands this turn")], 1)
	var both_tip := _row_tip(both, "traps")
	h._assert_hud("ordered: `being made` wins the column and the tooltip carries both (got `%s`)" % _row_status(both, "traps"),
		_row_status(both, "traps") == "short 2 · 1 being made" and both_tip.contains("is making 1")
		and both_tip.contains("2 ordered at the bench"))
	var others_orders := _trap_order(3, 0, "neutral", "")
	others_orders["for_bands"] = [{"band_id": 9999, "units": 3}]
	h._assert_hud("ordered: units a bench owes to other bands cover nothing here (got %s)" % str(_orb_row(_trap_band([others_orders]))),
		not _orb_row(_trap_band([others_orders])).is_empty())

# ---- A CHIEF'S ASK THE CHIEF'S OWN BENCH IS ALREADY MAKING (#1079) --------------------------------------------------
const ISOLDE_BAND := 9220
const WHITECRAG_BAND := 9221
const SPEAR_RECIPE := "spear_bone"

func _spear_order(count: int, made: int, severity: String, reason: String, purpose: int = 0, for_bands: Array = []) -> Dictionary:
	return {"recipe_id": SPEAR_RECIPE, "count": count, "made": made, "blocked_severity": severity, "blocked_reason": reason,
		"for_tribe": 0, "for_bands": for_bands, "purpose": purpose, "by_chief": true}

## Isolde, a chief: holds 1 spear, wants 3 more (an open ask), with `orders` on her bench; Whitecrag (chiefless) can give 4.
func _isolde_roster(orders: Array) -> Array:
	var isolde := _band(ISOLDE_BAND, "Ashwick", "Isolde", [
		_good("spears", "kit", 1.0, 0.0, 0.0, 1.0, -1.0, 4.0, 4, 4.0, 3, 1, 1),
	], [_link(WHITECRAG_BAND, 3)], {
		"bench": {"workers": 3, "orders": orders},
		"craft_offers": [{"recipe_id": SPEAR_RECIPE, "output_item_id": "spears", "output_material_id": "",
			"available": true, "suggested": true, "reason": ""}]})
	isolde["open_asks"] = [{"good": "spears", "want": 3, "urgency": 1, "runout": -1.0, "snoozed_until": -1}]
	var whitecrag := _band(WHITECRAG_BAND, "Whitecrag", "", [
		_good("spears", "kit", 6.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 4, 4]),
	], [_link(ISOLDE_BAND, 3)])
	return [isolde, whitecrag]

func _ask_row_of(roster: Array) -> Dictionary:
	h._hud._supply.refresh(roster, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_ASK:
			return row
	return {}

func _give_amount(row: Dictionary) -> int:
	for action in (row.get("supply", {}) as Dictionary).get("actions", []) as Array:
		if String((action as Dictionary)["payload"].get("action", "")) == SupplyController.ACTION_GIVE:
			return int((action as Dictionary)["payload"]["amount"])
	return -1

func _ask_cases() -> void:
	h._hud._supply.set_item_names({"spears": "Spears"})
	h._hud._supply.set_item_count_names({"spears": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	var open_ask := _ask_row_of(_isolde_roster([]))
	h._assert_hud("ask: with nothing on her bench the chief's ask stands, offering 3 (got `%s` / give %d)"
			% [open_ask.get("label", ""), _give_amount(open_ask)],
		String(open_ask.get("label", "")) == "Isolde asks for 3 spears" and _give_amount(open_ask) == 3)
	var covered := _ask_row_of(_isolde_roster([_spear_order(3, 0, "", "")]))
	h._assert_hud("ask: her bench making all 3 spears silences the ask (got %s)" % str(covered), covered.is_empty())
	var waiting := _ask_row_of(_isolde_roster([_spear_order(3, 0, "neutral", "No spare hands this turn")]))
	h._assert_hud("ask: an order waiting for hands still covers it", waiting.is_empty())
	var partly := _ask_row_of(_isolde_roster([_spear_order(3, 1, "", "")]))
	h._assert_hud("ask: 1 of 3 made leaves 2 owed, so a smaller ask on the title and on Give (got `%s` / give %d)"
			% [partly.get("label", ""), _give_amount(partly)],
		String(partly.get("label", "")) == "Isolde asks for 1 spear" and _give_amount(partly) == 1)
	var stuck := _ask_row_of(_isolde_roster([_spear_order(3, 0, "danger", "Short 2.0 hide")]))
	h._assert_hud("ask: an order short of materials covers nothing, the ask stays (got `%s`)" % stuck.get("label", ""),
		String(stuck.get("label", "")) == "Isolde asks for 3 spears" and _give_amount(stuck) == 3)
	var for_neighbour := _ask_row_of(_isolde_roster([_spear_order(3, 0, "", "", HudCraftingVocab.ORDER_PURPOSE_NEIGHBOUR)]))
	var for_spare := _ask_row_of(_isolde_roster([_spear_order(3, 0, "", "", HudCraftingVocab.ORDER_PURPOSE_SPARE)]))
	var for_band := _ask_row_of(_isolde_roster([_spear_order(3, 0, "", "", 0, [{"band_id": WHITECRAG_BAND, "units": 3}])]))
	h._assert_hud("ask: a neighbour's request, spare kit and units owed to another band do not hide her ask",
		String(for_neighbour.get("label", "")) == "Isolde asks for 3 spears"
		and String(for_spare.get("label", "")) == "Isolde asks for 3 spears"
		and String(for_band.get("label", "")) == "Isolde asks for 3 spears")
	var chiefless := _trap_band([_trap_order(2, 0, "neutral", "No spare hands this turn")])
	(chiefless["bench"]["orders"][0] as Dictionary)["purpose"] = HudCraftingVocab.ORDER_PURPOSE_SPARE
	h._assert_hud("ask: the same purpose rule holds for a chiefless band's short row (spare kit does not hide it)",
		not _orb_row(chiefless).is_empty())
	var food_ask := _isolde_roster([_spear_order(3, 0, "", "")])
	food_ask[0]["open_asks"] = [{"good": "provisions", "want": 4, "urgency": 1, "runout": 3.0, "snoozed_until": -1}]
	(food_ask[0]["store_rows"] as Array).append(_good("provisions", "food", 2.0, 4.0, -2.0, 0.0, 1.0, 40.0, 10, 0.0, 4, 1, 1))
	h._assert_hud("ask: a food ask is unchanged by a spear order", not _ask_row_of(food_ask).is_empty())

# ---- THE SHORTAGE BEFORE THE BENCH: the wire's `short` already nets what the bench will finish (#1079) ------------------

## The first store row's `short` and `short_before_bench`, as the server publishes them once a bench order exists.
func _with_short(band: Dictionary, short: int, before: int) -> Dictionary:
	var row: Dictionary = (band["store_rows"] as Array)[0]
	row["short"] = short
	row["short_before_bench"] = before
	return band

func _before_bench_cases() -> void:
	# Need 5, 3 ordered and all 3 finish in the window: the wire says short 2. Subtracting the 3 again would say 0 (silent).
	var five := _with_short(_trap_band([_trap_order(3, 0, "", "")]), 2, 5)
	h._assert_hud("before bench: need 5, 3 ordered, wire short 2: the orb says Short 2 traps (got %s)" % str(_orb_row(five)),
		String(_orb_row(five).get("detail", "")) == "Short 2 traps")
	h._assert_hud("before bench: Stores reads `short 5 · 3 ordered`, never `short 2 · 3 ordered` (got `%s`)" % _row_status(five, "traps"),
		_row_status(five, "traps") == "short 5 · 3 ordered" and _row_tip(five, "traps").contains("short 5"))
	var three := _with_short(_trap_band([_trap_order(3, 0, "", "")]), 1, 3)
	h._assert_hud("before bench: need 3, 3 ordered, wire short 1: the orb is silent (got %s)" % str(_orb_row(three)), _orb_row(three).is_empty())
	var calm := _with_short(_trap_band([_trap_order(3, 0, "", "")]), 0, 3)
	h._assert_hud("before bench: a row the sim says is not short is never short on the orb", _orb_row(calm).is_empty())
	var bare := _with_short(_trap_band([]), 2, 2)
	h._assert_hud("before bench: a row with no order is unchanged (`short 2`, orb Short 2 traps)",
		_row_status(bare, "traps") == "short 2" and String(_orb_row(bare).get("detail", "")) == "Short 2 traps")
	# A chief's ask.
	var roster := _isolde_roster([_spear_order(3, 0, "", "")])
	var spears: Dictionary = (roster[0]["store_rows"] as Array)[0]
	roster[0]["open_asks"] = [{"good": "spears", "want": 5, "urgency": 1, "runout": -1.0, "snoozed_until": -1}]
	spears["short"] = 2
	spears["short_before_bench"] = 5
	var ask_two := _ask_row_of(roster)
	h._assert_hud("before bench: ask for 5, 3 ordered, wire short 2: Isolde asks for 2 spears, Give 2 (got `%s` / %d)"
			% [ask_two.get("label", ""), _give_amount(ask_two)],
		String(ask_two.get("label", "")) == "Isolde asks for 2 spears" and _give_amount(ask_two) == 2)
	var roster_b := _isolde_roster([_spear_order(3, 0, "", "")])
	var spears_b: Dictionary = (roster_b[0]["store_rows"] as Array)[0]
	roster_b[0]["open_asks"][0]["want"] = 3
	spears_b["short"] = 1
	spears_b["short_before_bench"] = 3
	h._assert_hud("before bench: ask for 3, 3 ordered, wire short 1: no ask row", _ask_row_of(roster_b).is_empty())
	var roster_c := _isolde_roster([])
	var spears_c: Dictionary = (roster_c[0]["store_rows"] as Array)[0]
	spears_c["short"] = 1
	spears_c["short_before_bench"] = 1
	var ask_keep := _ask_row_of(roster_c)
	h._assert_hud("before bench: an ask with nothing ordered keeps its want of 3 whatever the row says (got `%s`)" % ask_keep.get("label", ""),
		String(ask_keep.get("label", "")) == "Isolde asks for 3 spears")
	# A council asks in the plural: `The elders ask for 3 spears`, and many goods read the same way.
	var council_roster := _isolde_roster([])
	council_roster[0]["leader_kind"] = HudOrdersVocab.LEADER_KIND_COUNCIL
	council_roster[0]["leader_name"] = "The council"
	var council_ask := _ask_row_of(council_roster)
	h._assert_hud("ask: a council's ask agrees in number (got `%s`)" % council_ask.get("label", ""),
		String(council_ask.get("label", "")) == "The elders ask for 3 spears")
	council_roster[0]["open_asks"].append({"good": "hide", "want": 2, "urgency": 1, "runout": -1.0, "snoozed_until": -1})
	h._assert_hud("ask: …and for several goods (got `%s`)" % _ask_row_of(council_roster).get("label", ""),
		String(_ask_row_of(council_roster).get("label", "")).begins_with("The elders ask for"))

# ---- THE HEADLINE GOOD, `helps growth` AND `out of` (#1079 playtest 019) ----------------------------------------------
const BASKET_RECIPE := "basket_weave"

## Smokehollow (chiefless): fodder at `fodder_status` (stock 0, 19 a turn, short 139 when short), baskets short 1, spears short 2.
## Each kit good is makeable / giveable per the flags; Brightwater holds 4 of each to give.
func _headline_roster(fodder_status: int, spears_craft: bool, spears_give: bool, baskets_craft: bool, baskets_give: bool) -> Array:
	var fodder := _good("fodder", "food", 0.0, 19.0, -19.0, 0.0, 0.0, 0.0, 0, 0.0, 139 if fodder_status == 1 else 0, fodder_status, 1)
	var smokehollow := _band(TARNSIDE, "Smokehollow", "", [
		fodder,
		_good("baskets", "kit", 4.0, 0.0, 0.0, 4.0, -1.0, 5.0, 5, 3.0, 1, 1, 1),
		_good("spears", "kit", 5.0, 0.0, 0.0, 5.0, -1.0, 7.0, 7, 3.0, 2, 1, 1),
	], [_link(BRIGHTWATER, 3)], {"craft_offers": [
		{"recipe_id": BASKET_RECIPE, "output_item_id": "baskets", "output_material_id": "", "available": baskets_craft,
			"suggested": true, "reason": ""},
		{"recipe_id": "spear_bone", "output_item_id": "spears", "output_material_id": "", "available": spears_craft,
			"suggested": true, "reason": ""}]})
	var brightwater := _band(BRIGHTWATER, "Brightwater", "", [
		_good("baskets", "kit", 6.0 if baskets_give else 0.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 0, 4]),
		_good("spears", "kit", 6.0 if spears_give else 0.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 0, 4]),
	], [_link(TARNSIDE, 3)])
	return [smokehollow, brightwater]

func _short_row_of(roster: Array) -> Dictionary:
	h._hud._supply.refresh(roster, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			return row
	return {}

func _action_goods(row: Dictionary) -> Array:
	return ((row.get("supply", {}) as Dictionary).get("actions", []) as Array).map(
		func(a): return "%s:%s" % [String((a as Dictionary)["label"]), String((a as Dictionary)["payload"].get("good", ""))])

func _headline_cases() -> void:
	h._hud._supply.set_item_names({"spears": "Spears", "baskets": "Baskets", "fodder": "Fodder"})
	h._hud._supply.set_item_count_names({
		"spears": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"},
		"baskets": {HudStoresVocab.COUNT_NAME_ONE: "basket", HudStoresVocab.COUNT_NAME_MANY: "baskets"}})
	# The playtest's row: without the fodder (status 7) baskets short 1 and spears short 2, both makeable and giveable.
	var spears := _short_row_of(_headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, true, true, true, true))
	h._assert_hud("headline: baskets short 1, spears short 2: the row reads `Smokehollow is short of spears` (got `%s`)" % spears.get("label", ""),
		String(spears.get("label", "")) == "Smokehollow is short of spears"
		and _action_goods(spears) == ["Craft ›:spears", "Supply ›:spears"] and String(spears.get("detail", "")) == "Short 2 spears · +1 more")
	# Short fodder that can neither be made nor given does not take the buttons: the good that has an action headlines.
	var fodder_acts := _short_row_of(_headline_roster(HudStoresVocab.STATUS_SHORT, true, true, true, true))
	h._assert_hud("headline: short fodder with no action does not lead the buttons (got `%s` %s)"
			% [fodder_acts.get("label", ""), _action_goods(fodder_acts)],
		String(fodder_acts.get("label", "")) == "Smokehollow is short of spears"
		and _action_goods(fodder_acts) == ["Craft ›:spears", "Supply ›:spears"])
	# The button names the other good when the headline cannot be made / given.
	var named_supply := _short_row_of(_headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, true, false, true, true))
	h._assert_hud("headline: spears makeable but nobody can give them, baskets giveable: `Supply baskets ›` (got %s)" % str(_action_goods(named_supply)),
		_action_goods(named_supply) == ["Craft ›:spears", "Supply baskets ›:baskets"])
	var named_craft := _short_row_of(_headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, false, true, true, false))
	h._assert_hud("headline: spears giveable but not makeable, baskets makeable: `Craft baskets ›` (got %s)" % str(_action_goods(named_craft)),
		_action_goods(named_craft) == ["Craft baskets ›:baskets", "Supply ›:spears"])
	var none_acts := _short_row_of(_headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, false, false, false, false))
	h._assert_hud("headline: nothing can be done: the most urgent leads, no buttons (got `%s`)" % none_acts.get("label", ""),
		String(none_acts.get("label", "")) == "Smokehollow is short of spears" and _action_goods(none_acts).is_empty())
	# Ties after urgency and runout: more people without, then more units short.
	var baskets_hurt := _headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, true, true, true, true)
	((baskets_hurt[0]["store_rows"] as Array)[1] as Dictionary)["people_without"] = 5.0
	h._assert_hud("headline: more people without the good leads a tie (got `%s`)" % _short_row_of(baskets_hurt).get("label", ""),
		String(_short_row_of(baskets_hurt).get("label", "")) == "Smokehollow is short of baskets")
	# Hungry food leads whatever has an action.
	var hungry := _headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, true, true, true, true)
	(hungry[0]["store_rows"] as Array).append(_good("provisions", "food", 0.0, 12.0, -12.0, 0.0, 0.0, 0.0, 0, 0.0, 30, 0, 0))
	h._assert_hud("headline: hungry food leads (got `%s`)" % _short_row_of(hungry).get("label", ""),
		String(_short_row_of(hungry).get("label", "")) == "Smokehollow goes hungry next turn")
	# `out of`, never `in 0 turns`; `in 1 turn`, never `1 turns`.
	var out := _short_row_of(_headline_roster(HudStoresVocab.STATUS_SHORT, false, false, false, false))
	h._assert_hud("out: fodder at 0 reads `Smokehollow is out of fodder` (got `%s`)" % out.get("label", ""),
		String(out.get("label", "")) == "Smokehollow is out of fodder" and not String(out.get("label", "")).contains("0 turns"))
	var one := _headline_roster(HudStoresVocab.STATUS_SHORT, false, false, false, false)
	var one_fodder: Dictionary = (one[0]["store_rows"] as Array)[0]
	one_fodder["stock"] = 19.0
	one_fodder["runout"] = 1.0
	h._assert_hud("out: a runout of 1 reads `in 1 turn` (got `%s`)" % _short_row_of(one).get("label", ""),
		String(_short_row_of(one).get("label", "")) == "Smokehollow runs out of fodder in 1 turn")
	one_fodder["runout"] = 0.2
	h._assert_hud("out: a runout that rounds up to 1 is `in 1 turn`, and 0.0 is out (got `%s`)" % _short_row_of(one).get("label", ""),
		String(_short_row_of(one).get("label", "")) == "Smokehollow runs out of fodder in 1 turn")
	one_fodder["runout"] = 0.0
	h._assert_hud("out: stock left but a runout of 0 is out too (got `%s`)" % _short_row_of(one).get("label", ""),
		String(_short_row_of(one).get("label", "")) == "Smokehollow is out of fodder")
	# A material reads the same way, unless its lined-up orders still need it; kit keeps `is short of`.
	var hide := _good("hide", "materials", 0.0, 1.0, -1.0, 0.0, 0.0, 0.0, 0, 0.0, 7, 1, 1)
	hide["runout"] = 0.0
	one[0]["store_rows"] = [hide]
	h._assert_hud("out: a material at 0 reads `is out of hide` (got `%s`)" % _short_row_of(one).get("label", ""),
		String(_short_row_of(one).get("label", "")) == "Smokehollow is out of hide")
	hide["committed"] = 6.0
	h._assert_hud("out: a material its orders still need keeps `is short of hide` (got `%s`)" % _short_row_of(one).get("label", ""),
		String(_short_row_of(one).get("label", "")) == "Smokehollow is short of hide")
	h._assert_hud("out: Stores row tip says none left, a status of 3 turns keeps its plural",
		HudStoresVocab.tip_text(_good_row_out()).contains("none left")
		and HudStoresVocab.turns_phrase(1) == "1 turn" and HudStoresVocab.turns_phrase(3) == "3 turns")
	# The chief's ask row.
	var ask_band := _band(COPPERMERE, "Coppermere", "Mara", [
		_good("provisions", "food", 0.0, 8.0, -8.0, 0.0, 0.0, 80.0, 10, 0.0, 9, 1, 1)], [])
	ask_band["open_asks"] = [{"good": "provisions", "want": 9, "urgency": 1, "runout": 0.0, "snoozed_until": -1}]
	var ask := _ask_row_of([ask_band])
	h._assert_hud("out: a chief's ask for food with none left reads `Coppermere · out of food` (got `%s`)" % ask.get("detail", ""),
		String(ask.get("detail", "")) == "Coppermere · out of food")
	ask_band["open_asks"][0]["runout"] = 1.0
	(ask_band["store_rows"] as Array)[0]["stock"] = 8.0
	(ask_band["store_rows"] as Array)[0]["runout"] = 1.0
	h._assert_hud("out: a runout of 1 on an ask reads `in 1 turn` (got `%s`)" % _ask_row_of([ask_band]).get("detail", ""),
		String(_ask_row_of([ask_band]).get("detail", "")) == "Coppermere · food runs out in 1 turn")
	# The sheet's head.
	var sheet: SupplySheet = h._hud._supply.sheet()
	var out_roster := _headline_roster(HudStoresVocab.STATUS_SHORT, false, false, false, false)
	sheet.open(TARNSIDE, SupplyController.MODE_SUPPLY, "fodder", out_roster)
	await h._settle()
	h._assert_hud("out: the sheet head says none left (got `%s`)" % _texts(sheet),
		_texts(sheet).contains("Smokehollow is short of 139 fodder · none left") and not _texts(sheet).contains("0 turns"))
	h._hud._supply.close_supply_sheet()
	# `helps growth`: quiet, in its group, in no count, no orb row, a press goes where a kept-up row's does.
	var quiet := _headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, false, false, false, false)
	var quiet_fodder: Dictionary = (quiet[0]["store_rows"] as Array)[0]
	quiet_fodder["use"] = 19.2
	h._assert_hud("helps growth: status word `helps growth`, quiet ink, not short",
		HudStoresVocab.status_text(quiet_fodder) == "helps growth" and HudStoresVocab.status_color(quiet_fodder) == HudStyle.INK_DIM
		and not HudStoresVocab.is_short(quiet_fodder) and not HudStoresVocab.is_below_goal(quiet_fodder))
	h._assert_hud("helps growth: the tip says tamed herds won't starve and `20 a turn` rounded up (got `%s`)" % HudStoresVocab.tip_text(quiet_fodder),
		HudStoresVocab.tip_text(quiet_fodder).contains("Your tamed herds won't starve without it. 20 a turn would let them grow bigger."))
	var lone := _band(TARNSIDE, "Smokehollow", "", [quiet_fodder.duplicate()], [])
	h._assert_hud("helps growth alone: no orb row, no short count", _short_row_of([lone]).is_empty() and HudStoresVocab.short_count(lone) == 0)
	h._assert_hud("helps growth: a press goes nowhere with no giver, as a kept-up row's does",
		h._hud._supply.row_outcome(lone, "fodder", [lone]) == SupplyController.OUTCOME_NOTHING)
	var given := _headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, false, false, false, false)
	((given[1]["store_rows"] as Array)).append(_good("fodder", "food", 9.0, 0.0, 0.0, 9.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 0, 5]))
	h._assert_hud("helps growth: with a giver in reach a press opens the sheet, as a kept-up row's does",
		h._hud._supply.row_outcome(given[0], "fodder", given) == SupplyController.OUTCOME_SUPPLY)
	await _headline_frames(quiet)

# ---- THE FODDER VITALS ROW AGREES WITH STORES (`helps growth`) ------------------------------------------------------

## A band holding 12 fodder with a 2-turn runway (`turns_of_fodder`) and a bill of 6 a turn, its fodder store row at `status`.
func _fodder_vitals_band(status: int) -> Dictionary:
	var band := _band(TARNSIDE, "Smokehollow", "", [
		_good("fodder", "food", 12.0, 6.0, -6.0, 0.0, 2.0, 0.0, 0, 0.0, 0, status, 1)], [])
	band["fodder_store"] = 12.0
	band["fodder_need"] = 6.0
	band["fodder_income"] = 0.0
	band["turns_of_fodder"] = 2.0
	return band

func _vitals_text(band: Dictionary) -> String:
	var panel: BandCityPanel = _panel()
	panel.set_dock(SIDE_LEFT)
	h._hud._bandpanel.render_band(band)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	for _frame in range(3):
		await h._settle()
	var nodes := _find_all_meta(panel, HudWorkVocab.BAND_VITALS_LABEL_META)
	return (nodes[0] as RichTextLabel).get_parsed_text() if not nodes.is_empty() else ""

func _fodder_vitals_cases() -> void:
	var tamed := _fodder_vitals_band(HudStoresVocab.STATUS_HELPS_GROWTH)
	var gap := _fodder_vitals_band(HudStoresVocab.STATUS_SHORT)
	var foreign := _fodder_vitals_band(HudStoresVocab.STATUS_SHORT)
	foreign["store_rows"] = []
	h._assert_hud("fodder vitals: tamed-only is not concerning and raises no issue",
		not DetailFormat.fodder_is_concerning(tamed) and VitalsIssues.fodder_issues(tamed).is_empty())
	h._assert_hud("fodder vitals: a pen gap is concerning with its issue card, as today",
		DetailFormat.fodder_is_concerning(gap) and VitalsIssues.fodder_issues(gap).size() == 1)
	h._assert_hud("fodder vitals: a band with no store rows behaves as today (concerning at a 2-turn runway)",
		DetailFormat.fodder_is_concerning(foreign) and VitalsIssues.fodder_issues(foreign).size() == 1)
	var quiet := await _vitals_text(tamed)
	await h._save("band_fodder_helps_growth")
	h._assert_hud("fodder vitals: the tamed-only row keeps its stock and reads `helps growth` in place of the runway (got `%s`)" % quiet,
		quiet.contains("Fodder") and quiet.contains("12.0") and quiet.contains("helps growth") and not quiet.contains("(2 turns)"))
	var red := await _vitals_text(gap)
	await h._save("band_fodder_pen_gap")
	h._assert_hud("fodder vitals: a pen gap still reads its runway, `2 turns` (got `%s`)" % red,
		red.contains("Fodder") and red.contains("12.0") and red.contains("(2 turns)") and not red.contains("helps growth"))
	var roll_quiet := DisclosureController.new()
	FactionRollup._fodder_line([tamed], roll_quiet)
	var roll_gap := DisclosureController.new()
	FactionRollup._fodder_line([gap], roll_gap)
	h._assert_hud("fodder vitals: the faction page counts no band running out for tamed-only, 1 for a pen gap",
		not bool(roll_quiet._disclosure_state[HudDisclosureVocab.DETAIL_ROW_FODDER]["concerning"])
		and bool(roll_gap._disclosure_state[HudDisclosureVocab.DETAIL_ROW_FODDER]["concerning"]))
	h._assert_hud("fodder vitals: the sentence for the hover is the Stores one, 6 a turn (got `%s`)" % HudStoresVocab.helps_growth_sentence(tamed),
		HudStoresVocab.helps_growth_sentence(tamed) == "Your tamed herds won't starve without it. 6 a turn would let them grow bigger.")

func _good_row_out() -> Dictionary:
	return _good("fodder", "food", 0.0, 19.0, -19.0, 0.0, 0.0, 0.0, 0, 0.0, 139, 1, 1)

func _headline_frames(quiet: Array) -> void:
	h._hud._supply.refresh(_headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, true, true, true, true), TURN)
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("orb_headline_spears")
	h._hud.turn_orb.toggle_popover()
	var long_names := _headline_roster(HudStoresVocab.STATUS_HELPS_GROWTH, false, true, true, false)
	h._hud._supply.set_item_names({"spears": "Digging sticks", "baskets": "Winnowing baskets"})
	h._hud._supply.set_item_count_names({
		"spears": {HudStoresVocab.COUNT_NAME_ONE: "digging stick", HudStoresVocab.COUNT_NAME_MANY: "digging sticks"},
		"baskets": {HudStoresVocab.COUNT_NAME_ONE: "winnowing basket", HudStoresVocab.COUNT_NAME_MANY: "winnowing baskets"}})
	h._hud._supply.refresh(long_names, TURN)
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("orb_headline_named_button")
	var popover: Control = h._hud.turn_orb._popover
	var clipped := false
	for button in _find_all_meta(popover, "supply_action"):
		var b := button as Button
		if b.get_minimum_size().x > b.size.x + 0.5 or not popover.get_global_rect().encloses(b.get_global_rect()):
			clipped = true
	h._assert_hud("headline: the widest named buttons fit the popover without clipping", not clipped
		and _texts(popover).contains("Craft winnowing baskets ›"))
	h._hud.turn_orb.toggle_popover()
	h._hud._supply.set_item_names({"spears": "Spears", "baskets": "Baskets", "fodder": "Fodder"})
	var panel: BandCityPanel = _panel()
	panel.set_dock(SIDE_LEFT)
	h._hud._supply.refresh(quiet, TURN)
	h._hud._bandpanel.render_band(quiet[0])
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	for _frame in range(3):
		await h._settle()
	await h._save("stores_helps_growth")
	var zone := _tab_rows()
	h._assert_hud("helps growth frame: the head leaves the quiet row out of every count (%s)" % _texts(zone),
		not _texts(zone).contains("1 kept up") and not _texts(zone).contains("1 short"))

## The frames: Stores at the narrow side-dock width with the order waiting, and the orb with the blocked order's reason.
func _ordered_frames() -> void:
	var panel: BandCityPanel = _panel()
	var waiting := _trap_band([_trap_order(2, 0, "neutral", "No spare hands this turn")], 0, true)
	h._hud._supply.refresh([waiting], TURN)
	h._hud.update_band_alerts([waiting])
	panel.set_dock(SIDE_LEFT)
	h._hud._bandpanel.render_band(waiting)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	for _frame in range(3):
		await h._settle()
	await h._save("stores_ordered")
	var zone := _tab_rows()
	var view := _row_for(zone, "traps")
	h._assert_hud("ordered frame: the real Stores row reads `short 2 · 2 ordered` and fits its column (%s)" % HudStoresVocab.status_with_making(view._row),
		HudStoresVocab.status_with_making(view._row) == "short 2 · 2 ordered" and view.fits())
	var blocked := _trap_band([_trap_order(2, 0, "danger", "Short 3.0 fibre")], 0, true)
	h._hud._supply.refresh([blocked], TURN)
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("orb_order_blocked")
	h._hud.turn_orb.toggle_popover()
	await h._settle()
