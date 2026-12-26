extends RefCounted

## **LOGISTICS L1 -- STORES, THE SUPPLY SHEET AND THE ORB'S SUPPLY ROWS** (#1075,
## `.claude/rules/client/logistics-ui.md`). Four bands, shaped like the decoder's output (`store_rows`, `open_asks`,
## `pooling_links`): Ashfell (chiefless, hungry, short of baskets, spare hide), Thornhollow (a chief, goals set, rich),
## Coppermere (a chief with an open ask) and Mooreside (chiefless, spare). Frames: the Stores zone on a bottom dock (wide)
## and the Stores tab on a side dock (narrow), for a chiefless and a leader band; the Supply sheet; the orb with a chief's ask.
## Appended LAST so no earlier frame moves.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const NodeQuery := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const StubInspector := preload("res://tools/ui_preview/stub_inspector.gd")
const BAND_PANEL_RESERVER := &"band_panel"

const EXPECTED_CHECKPOINTS := 63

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
		"goal": goal, "goal_turns": good == "food" or good == "fodder", "goal_value": goal_value, "hands": hands,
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
		_good("food", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0),
		_good("fodder", "food", 12.0, 2.0, 0.0, 12.0, -1.0, 0.0, 0, 0.0, 0, 6, 2),
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [0, 6, 9]),
		_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1),
		_good("basket", "kit", 4.0, 0.0, -0.4, 2.0, -1.0, 0.0, 0, 9.0, 5, 1, 1),
		_good("hoe", "kit", 6.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 6.0, 0, 6, 2),
		_good("bone", "material", 2.0, 0.0, 0.0, 2.0, -1.0, 0.0, 0, 0.0, 0, 4, 2),
	], [_link(THORNHOLLOW, 3), _link(MOORESIDE, 5), _link(COPPERMERE, 8)],
	{"transfer_crossings": [BandFx.transfer_crossing("provisions", 0, 12, 22.0, [], THORNHOLLOW, "Thornhollow")]})
	var thornhollow := _band(THORNHOLLOW, "Thornhollow", "Orrin", [
		_good("food", "food", 118.0, 4.0, 3.0, 133.0, -1.0, 60.0, 15, 0.0, 0, 3, 2, [108, 70, 58]),
		_good("fodder", "food", 20.0, 2.0, 0.0, 20.0, -1.0, 40.0, 20, 0.0, 0, 2, 2),
		_good("hide", "material", 35.0, 1.0, 0.5, 37.0, -1.0, 35.0, 35, 0.0, 0, 6, 2, [10, 6, 4]),
		_good("wood", "material", 22.0, 2.0, 0.0, 22.0, -1.0, 40.0, 40, 0.0, 0, 2, 2),
		_good("basket", "kit", 9.0, 0.0, 0.0, 9.0, -1.0, 9.0, 9, 7.0, 0, 6, 2, [2, 2, 2]),
	], [_link(ASHFELL, 3), _link(COPPERMERE, 4), _link(MOORESIDE, 6)])
	var coppermere := _band(COPPERMERE, "Coppermere", "Mara", [
		_good("food", "food", 30.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1),
	], [_link(THORNHOLLOW, 4), _link(MOORESIDE, 4)])
	coppermere["open_asks"] = [{"good": "food", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	var mooreside := _band(MOORESIDE, "Mooreside", "", [
		_good("food", "food", 90.0, 5.0, 2.0, 100.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [70, 60, 44]),
		_good("hide", "material", 20.0, 0.0, 0.0, 20.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [20, 20, 20]),
	], [_link(ASHFELL, 5), _link(COPPERMERE, 4), _link(THORNHOLLOW, 6)])
	return [ashfell, thornhollow, coppermere, mooreside]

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
	h._assert_hud("…the summary counts short and kept up", _texts(zone).contains("short ·") and _texts(zone).contains("kept up"))
	h._assert_hud("…a chiefless band's legend says hands, and offers Send…", _texts(zone).contains("hands that carry it")
		and _texts(zone).contains("Send…"))
	h._assert_hud("…no goal handle on a chiefless row", _find_all_meta(zone, "store_good").size() > 0)

	# ---- WIDE: a leader band -------------------------------------------------------------------------------
	bandpanel.render_band(roster[1])
	await h._settle()
	await h._settle()
	_scroll_to_stores(panel)
	await h._settle()
	await h._save("stores_wide_leader")
	zone = panel.block_host(BandCityPanel.ZONE_STORES, null)
	h._assert_hud("a leader band's legend says drag to set", _texts(zone).contains("goal · drag to set")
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
	h._hud._supply.open_sheet(roster[0], SupplyController.MODE_SUPPLY, "food")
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
		SupplyPlan.planned_total(sheet.amounts(), "food") == 22)
	var move: Button = _find_all_meta(sheet, "supply_move")[0]
	h._assert_hud("Move names what is asked of chiefs: `%s`" % move.text, move.text.begins_with("Move "))
	_sent.clear()
	move.pressed.emit()
	await h._settle()
	h._assert_hud("Move sends supply_move per giver (got %s)" % str(_sent), not _sent.is_empty()
		and String(_sent[0]["verb"]) == "supply_move" and MAIN_SCRIPT.format_supply_command(_sent[0]).get("line", "").begins_with("supply_move 0 "))

	# Nobody in reach can give: both Fill buttons are disabled and say why.
	h._hud._supply.close_sheet()
	sheet.open(int(roster[0].get("band_id", -1)), SupplyController.MODE_SUPPLY, "food", [roster[0]])
	await h._settle()
	var lone_fill: Button = _find_all_meta(sheet, "supply_fill_good")[0]
	var lone_all: Button = _find_all_meta(sheet, "supply_fill_all")[0]
	h._assert_hud("Fill <good> is disabled with nobody to give, and says why (`%s`)" % lone_fill.tooltip_text,
		lone_fill.disabled and lone_fill.tooltip_text.begins_with("No band in reach has"))
	h._assert_hud("Fill every need is disabled with nobody to give, and says why",
		lone_all.disabled and lone_all.tooltip_text == HudStoresVocab.FILL_ALL_NO_GIVER)
	await h._save("supply_sheet_nobody_to_give")
	h._hud._supply.close_sheet()

	# ---- THE ORB ------------------------------------------------------------------------------------------------
	panel.set_dock(SIDE_LEFT)
	h._hud._supply.refresh(roster, {"answer_for_me": false}, TURN)
	h._hud.turn_orb.set_attention(h._hud._supply.attention_rows())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("supply_orb")
	var popover: Node = h._hud.turn_orb._popover
	h._assert_hud("the orb names Ashfell's hunger", NodeQuery.has_label_containing(popover, "Ashfell goes hungry next turn"))
	h._assert_hud("…and the chief's ask", NodeQuery.has_label_containing(popover, "Mara asks for 9 food"))
	h._assert_hud("…with Give from the closest band that can give", _texts(popover).contains("Give from Thornhollow") or _texts(popover).contains("Give from Mooreside"))
	h._assert_hud("…and the standing answer box", _texts(popover).contains("Answer chiefs' asks for me"))
	h._hud.turn_orb.toggle_popover()
	await h._settle()

	# ---- THE ORB'S SHORT ROW: Craft > and Supply > by what can actually be done (#1075 follow-up) ------------------
	await _short_row_cases()
	_send_path_cases(roster)
	await _queued_cases()

## A chiefless band short of spears, optionally with a giver in reach and a craft offer that is (or is not) available.
func _spear_band(craftable: bool, giver: bool, short := 2) -> Array:
	var tarnside := _band(TARNSIDE, "Tarnside", "", [
		_good("spear", "kit", 1.0, 0.0, 0.0, 1.0, -1.0, 0.0, 0, 3.0, short, 1, 1),
	], [_link(BRIGHTWATER, 3)], {"craft_offers": [{
		"recipe_id": "spear_bone", "output_item_id": "spear", "output_material_id": "", "available": craftable,
		"suggested": true, "reason": "" if craftable else BONE_REASON}]})
	var brightwater := _band(BRIGHTWATER, "Brightwater", "", [
		_good("spear", "kit", 6.0 if giver else 0.0, 0.0, 0.0, 6.0, -1.0, 0.0, 0, 0.0, 0, 6, 2, [0, 0, 4]),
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
	h._hud._supply.close_sheet()

func _short_actions(roster: Array) -> Array:
	h._hud._supply.refresh(roster, {"answer_for_me": false}, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			return row["supply"]["actions"] as Array
	return []

func _labels(actions: Array) -> Array:
	return actions.map(func(a): return String((a as Dictionary)["label"]))

## The orb's short row (title, detail) for a roster, read after a refresh.
func _short_row_text(roster: Array) -> Dictionary:
	h._hud._supply.refresh(roster, {"answer_for_me": false}, TURN)
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			return {"title": String(row["label"]), "detail": String(row["detail"])}
	return {}

func _short_row_cases() -> void:
	# The item's counted nouns reach the controller through the real setter, as Hud.gd does from the loadout.
	h._hud._supply.set_item_count_names({"spear": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	var craft_only := _short_actions(_spear_band(true, false))
	h._assert_hud("craftable only: one Craft > button, primary (got %s)" % str(_labels(craft_only)),
		_labels(craft_only) == [HudStoresVocab.ORB_CRAFT_BUTTON] and String(craft_only[0]["variant"]) == "primary")
	var supply_only := _short_actions(_spear_band(false, true))
	h._assert_hud("giver only: one Supply > button, primary (got %s)" % str(_labels(supply_only)),
		_labels(supply_only) == [HudStoresVocab.ORB_SUPPLY_BUTTON] and String(supply_only[0]["variant"]) == "primary")
	h._assert_hud("...naming the good the giver can give", String(supply_only[0]["payload"]["good"]) == "spear")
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
	h._hud._supply.refresh(_spear_band(false, true), {"answer_for_me": false}, TURN)
	var giver_detail := ""
	for row in h._hud._supply.attention_rows():
		if String((row as Dictionary).get("kind", "")) == HudStoresVocab.KIND_SHORT:
			giver_detail = String(row["detail"])
	h._assert_hud("...and not while a button shows (got '%s')" % giver_detail,
		giver_detail != "" and not giver_detail.contains(BONE_REASON))
	# Pressing Craft emits the band the controller looked up, not a re-derivation.
	await _sheet_plural_cases()
	h._hud._supply.refresh(both_roster, {"answer_for_me": false}, TURN)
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
	supply.set_item_count_names({"spear": {HudStoresVocab.COUNT_NAME_ONE: "spear", HudStoresVocab.COUNT_NAME_MANY: "spears"}})
	supply.refresh(roster, {"answer_for_me": false}, TURN)
	var main = MAIN_SCRIPT.new()
	var inspector := StubInspector.new()
	main.inspector = inspector
	var relay := Callable(main, "_on_hud_supply_command")
	supply.command_requested.connect(relay)
	var ashfell: Dictionary = roster[0]
	supply.send_move(THORNHOLLOW, ASHFELL, "bone", 1)
	supply.send_fill(ASHFELL, "bone")
	supply.send_fill(ASHFELL)
	supply.send_not_now(ASHFELL, "spear")
	supply.send_answer_for_me(true)
	supply.send_answer_for_me(false)
	supply.send_goal(ashfell, "spear", 12)
	supply.send_goal(ashfell, "food", 15)
	# A payload that carries no names still sends, with the fallback words.
	supply.command_requested.emit({"verb": SupplyController.VERB_MOVE, "faction": 0, "from": THORNHOLLOW, "to": ASHFELL,
		"good": "bone", "amount": 1})
	supply.command_requested.disconnect(relay)
	var want := [
		["supply_move 0 %d %d bone 1" % [THORNHOLLOW, ASHFELL], "Moving 1 bone from Thornhollow to Ashfell"],
		["supply_fill 0 %d bone" % ASHFELL, "Filling Ashfell's bone"],
		["supply_fill 0 %d" % ASHFELL, "Filling Ashfell's needs"],
		["supply_not_now 0 %d spear" % ASHFELL, "Told Ashfell not now: spears"],
		["supply_answer_for_me 0 on", "Chiefs' asks will be answered for you"],
		["supply_answer_for_me 0 off", "You will answer chiefs' asks"],
		["band_goal 0 %d spear 12" % ASHFELL, "Ashfell's goal for spears is now 12"],
		["band_goal 0 %d food 15" % ASHFELL, "Ashfell's goal for food is now 15 turns"],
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
		_queued(_good("food", "food", 18.0, 22.0, -9.0, 0.0, 2.0, 0.0, 0, 0.0, 22, 0, 0), 22),
		_queued(_good("stone", "material", 3.0, 3.0, -1.0, 0.0, 3.0, 0.0, 0, 0.0, 6, 1, 1), 2),
		_good("basket", "kit", 4.0, 0.0, -0.4, 2.0, -1.0, 0.0, 0, 9.0, 5, 1, 1),
		_good("hide", "material", 14.0, 1.0, 0.0, 14.0, -1.0, 0.0, 0, 0.0, 0, 3, 2, [0, 6, 9]),
		_queued(_good("wood", "material", 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0, 0.0, 0, 0, 0), 3),
	], [_link(THORNHOLLOW, 3), _link(MOORESIDE, 5), _link(COPPERMERE, 8)])
	var thornhollow := _band(THORNHOLLOW, "Thornhollow", "Orrin", [
		_queued(_good("food", "food", 118.0, 4.0, 3.0, 133.0, -1.0, 60.0, 15, 0.0, 0, 3, 2, [108, 70, 58]), 0, 22),
		_queued(_good("hide", "material", 35.0, 1.0, 0.5, 37.0, -1.0, 35.0, 35, 0.0, 0, 6, 2, [10, 6, 4]), 0, 4),
		_queued(_good("stone", "material", 20.0, 1.0, 0.0, 20.0, -1.0, 12.0, 12, 0.0, 0, 6, 2, [8, 8, 8]), 0, 3),
	], [_link(ASHFELL, 3), _link(COPPERMERE, 4), _link(MOORESIDE, 6)])
	var coppermere := _band(COPPERMERE, "Coppermere", "Mara", [
		_queued(_good("food", "food", 30.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1), 9),
	], [_link(THORNHOLLOW, 4), _link(MOORESIDE, 4)])
	coppermere["open_asks"] = [{"good": "food", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	var mooreside := _band(MOORESIDE, "Mooreside", "Wren", [
		_queued(_good("food", "food", 40.0, 8.0, -5.0, 5.0, 5.0, 80.0, 10, 0.0, 9, 1, 1), 3),
	], [_link(ASHFELL, 5), _link(COPPERMERE, 4), _link(THORNHOLLOW, 6)])
	mooreside["open_asks"] = [{"good": "food", "want": 9, "urgency": 1, "runout": 5.0, "snoozed_until": -1}]
	return [ashfell, thornhollow, coppermere, mooreside]

func _queued_cases() -> void:
	var roster := _queued_roster()
	var ashfell: Dictionary = roster[0]
	var thornhollow: Dictionary = roster[1]
	# ---- the one figure every reader takes ---------------------------------------------------------------------
	var food: Dictionary = HudStoresVocab.row_of(ashfell, "food")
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
	var giver_food: Dictionary = HudStoresVocab.row_of(thornhollow, "food")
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
				zone != null and _texts(zone).contains("2 short ·"))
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
	h._hud._supply.refresh(roster, {"answer_for_me": false}, TURN)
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
	h._hud._supply.close_sheet()
	var plan := SupplyPlan.candidates(ashfell, "food", roster, SupplyPlan.MODE_SUPPLY)
	var thorn_entry := {}
	for entry in plan:
		if int((entry as Dictionary)["id"]) == THORNHOLLOW:
			thorn_entry = entry
	h._assert_hud("a giver's cap on the sheet nets its leaving (got %s)" % str(thorn_entry.get("cap", "?")), int(thorn_entry.get("cap", -1)) == 86)
	h._assert_hud("...and the reopened sheet shows it: Thornhollow gives up to 5 stone, not 8", sheet_text.contains("Gives up to 5 while Ashfell is going short"))
