extends RefCounted

## **What a need's link does and what it says**, from a player's test: whose place it opens, a place a leader
## runs, an ask nobody can cover, and the words beside them.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it.

const EXPECTED_CHECKPOINTS := 24

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Model := preload("res://src/scripts/ui/hud/NeedsModel.gd")
const View := preload("res://src/scripts/ui/hud/NeedsView.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 50
const OTHER := 820
const OWNER := 821
const PATCH := Vector2i(69, 20)
const GIVER := 822

var h


func run(harness) -> void:
	h = harness
	h._hud.clear_selection()
	h._hud.update_overlay(TURN, {})
	# A press goes to the band panel: one is stood up where no earlier chapter left one.
	var stood: BandCityPanel = null
	if h._hud._bandpanel._panel == null:
		stood = h.BAND_CITY_PANEL_SCENE.instantiate()
		h.add_child(stood)
		await h.get_tree().process_frame
		h._hud.set_band_city_panel(stood)
	await _places()
	await _leader_places()
	await _camp_needs()
	await _nobody_can_spare()
	_silent_details()
	_headings_keep_their_row()
	_typed_amounts()
	Probe.close(h._hud)
	Probe.set_rows(h._hud, [])
	h._hud.update_band_alerts([])
	h._hud.update_forage_patches([])
	h._hud.update_overlay(42, {})
	if stood != null:
		h._hud.set_band_city_panel(null)
		stood.queue_free()
	await h._settle()


func _band(entity: int, band_name: String, tile: Vector2i, extra: Dictionary = {}) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"faction": 0, "entity": entity, "band_id": entity, "name": band_name, "id": band_name,
		"current_x": tile.x, "current_y": tile.y, "idle_workers": 0, "turns_of_food": 99.0,
		"labor_assignments": []}, true)
	band.merge(extra, true)
	return band


func _short_patch() -> void:
	var patches := RungFx.stamp_patches([{"x": PATCH.x, "y": PATCH.y, "ecology_phase": "thriving",
		"is_cultivated": true, "is_field": false, "has_owner": true, "owner": HudConst.PLAYER_FACTION_ID,
		"upkeep_demand": 2.0, "upkeep_supplied": 0.5, "upkeep_shortfall": 1.5, "upkeep_neglected": true,
		"upkeep_workers_needed": 2, "has_neglect_grace": true, "neglect_grace_remaining": 2}])
	for patch: Dictionary in patches:
		ForageFx.floorify(patch)
	h._hud.update_forage_patches(patches)


func _roster(owner_extra: Dictionary, row_extra: Dictionary) -> Array:
	var row := {"kind": "forage", "workers": 2, "target_x": PATCH.x, "target_y": PATCH.y, "floor": 0.5,
		"improvement": "", "actual_yield": 1.2, "sustainable_yield": 1.2}
	row.merge(row_extra, true)
	var extra := {"labor_assignments": [row]}
	extra.merge(owner_extra, true)
	return [_band(OTHER, "Alder", Vector2i(66, 10)), _band(OWNER, "Birch", Vector2i(68, 20), extra)]


func _entry(kind: String) -> Dictionary:
	for row: Dictionary in Probe.entries(h._hud):
		if row["need"] != null and (row["need"] as Need).kind == kind:
			return row
	return {}


func _panel_entity() -> int:
	return int(h._hud._band_labor.panel_band().get("entity", -1))


## Select the other band, press the link, and answer `[subject band, sources asked for]`.
func _press_from_another(entry: Dictionary) -> Array:
	var sheets: Array = []
	var record := func(kind: String, x: int, y: int, herd_id: String, _slot: String) -> void:
		sheets.append([kind, x, y, herd_id])
	h._hud._bandpanel.source_sheet_requested.connect(record)
	h._hud._bandpanel.jump_to_band_entity(OTHER)
	(entry["button"] as Button).pressed.emit()
	await h._settle()
	h._hud._bandpanel.source_sheet_requested.disconnect(record)
	return [_panel_entity(), sheets]


func _places() -> void:
	_short_patch()
	h._hud.update_band_alerts(_roster({}, {}))
	await h._settle()
	var entry := _entry(HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG)
	h._assert_hud("a patch of your own sends hands (`%s`)" % entry.get("jump", "none"),
		String(entry.get("jump", "")) == HudAttentionVocab.SEND_HANDS)
	var got := await _press_from_another(entry)
	h._assert_hud("…opening that patch with the band that holds it, not the one selected (%s)" % str(got),
		got[0] == OWNER and got[1] == [["forage", PATCH.x, PATCH.y, ""]])

	var place := {"kind": HudAttentionVocab.ATTENTION_KIND_PLACE_LOST, "label": "Wild Emmer: lost in 2 turns",
		"detail": "Birch", "owner": OWNER, "x": PATCH.x, "y": PATCH.y,
		HudAttentionVocab.ATTENTION_PLACE_TAIL: "forage:%d,%d" % [PATCH.x, PATCH.y],
		HudAttentionVocab.ATTENTION_ACTION_TEXT: HudAttentionVocab.SEND_HANDS}
	Probe.set_rows(h._hud, [place])
	got = await _press_from_another(_entry(HudAttentionVocab.ATTENTION_KIND_PLACE_LOST))
	h._assert_hud("a place being lost opens its job with its band (%s)" % str(got),
		got[0] == OWNER and got[1] == [["forage", PATCH.x, PATCH.y, ""]])


func _leader_places() -> void:
	var lines: Array = []
	var record := func(payload: Dictionary) -> void: lines.append(payload)
	h._hud.assign_labor_requested.connect(record)
	h._hud.band_order_requested.connect(record)
	for council in [false, true]:
		h._hud.update_band_alerts(_roster({"leader_kind": 2 if council else 1, "leader_name": "Rowan"},
			{"chief_owned": true, "order_kind": "food"}))
		await h._settle()
		var entry := _entry(HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG)
		var who := "The elders run it" if council else "Rowan runs it"
		h._assert_hud("a place a leader runs goes there, promising nothing (`%s`)" % entry.get("jump", "none"),
			String(entry.get("jump", "")) == HudAttentionVocab.TO_THE_PATCH)
		h._assert_hud("…and says who runs it (`%s`)" % entry.get("detail", ""),
			String(entry.get("detail", "")).contains(who))
		var got := await _press_from_another(entry)
		h._assert_hud("…opening it with its band (%s)" % str(got), got[0] == OWNER and not (got[1] as Array).is_empty())
	h._assert_hud("…and no press sends an order (%s)" % str(lines), lines.is_empty())
	h._hud.assign_labor_requested.disconnect(record)
	h._hud.band_order_requested.disconnect(record)


func _camp_needs() -> void:
	h._hud.update_band_alerts(_roster({}, {}))
	var starving := {"kind": HudAttentionVocab.ATTENTION_KIND_STARVING, "label": "Birch starving", "detail": "",
		"severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL, "x": 68, "y": 20, "owner": OWNER}
	Probe.set_rows(h._hud, [starving])
	var got := await _press_from_another(_entry(HudAttentionVocab.ATTENTION_KIND_STARVING))
	h._assert_hud("a trouble at a camp takes that band as the subject (%d)" % got[0], got[0] == OWNER)


func _good(good: String, short: int, gives: Array) -> Dictionary:
	return {"good": good, "group": "material", "stock": 2.0, "use": 1.0, "net": -1.0, "forecast": 2.0, "runout": 4.0,
		"goal": 0.0, "goal_turns": false, "goal_value": 0, "hands": 0.0, "short": short, "status": 1, "urgency": 1,
		"give_hungry": gives[0], "give_slipping": gives[1], "give_routine": gives[2], "people_without": 0.0}


func _ward(entity: int, band_name: String, rows: Array, links: Array, asks: Array) -> Dictionary:
	return _band(entity, band_name, Vector2i(30, 20), {"leader_kind": 1, "leader_name": "Rowan", "city_id": 9,
		"city_name": "Reedwater", "store_rows": rows, "open_asks": asks, "pooling_links": links})


func _link(id: int, tiles: int) -> Dictionary:
	return {"band_id": id, "distance_tiles": tiles, "rung_id": ""}


func _ask(good: String, want: int) -> Dictionary:
	return {"good": good, "want": want, "urgency": 1, "runout": 4.0, "snoozed_until": -1}


func _all_words() -> String:
	return Probe.words(Probe.view(h._hud))


func _nobody_can_spare() -> void:
	var grayford := _ward(OWNER, "Grayford", [_good("bone", 5, [0, 0, 0]), _good("stone", 2, [0, 0, 0])],
		[_link(GIVER, 3)], [_ask("bone", 5), _ask("stone", 2)])
	var millstone := _ward(GIVER, "Millstone", [_good("bone", 0, [0, 0, 0]), _good("stone", 0, [9, 9, 9])],
		[_link(OWNER, 3)], [])
	var far := _ward(OTHER, "Brookfell", [], [], [])
	var roster := [grayford, millstone, far]
	h._hud.update_band_alerts(roster)
	h._hud._supply.refresh(roster, TURN)
	Probe.set_rows(h._hud, h._hud._supply.attention_rows())
	await h._settle()
	var needs: Array = Probe.controller(h._hud).needs()
	var nobody: Need = null
	var ask: Need = null
	for need: Need in needs:
		if need.kind == V.NOBODY_KIND:
			nobody = need
		elif need.kind == HudStoresVocab.KIND_ASK:
			ask = need
	var title: String = "" if nobody == null else nobody.title
	h._assert_hud("an ask nobody can cover stands apart, last, in wards (`%s`)" % title,
		nobody != null and needs.back() == nobody and title == "1 ward is short of goods nobody can spare")
	h._assert_hud("…and the ask that can be covered keeps its row, without the other good (`%s`)"
			% ("none" if ask == null else ask.title), ask != null and ask.title.contains("stone"))
	if nobody == null:
		return
	Probe.open(h._hud)
	await h._settle()
	Probe.choose(h._hud, title)
	await h._settle()
	await h._save("needs_fixes_nobody")
	h._assert_hud("…opening to the ward, the good and the count (%s)" % _all_words(),
		_all_words().contains("Grayford · 5 bone") and _all_words().contains(V.STORES))
	h._hud._bandpanel.jump_to_band_entity(GIVER)
	Probe.controller(h._hud).open_need(nobody.folded[0])
	await h._settle()
	h._assert_hud("…its `Stores` goes to that ward's Stores (%d, %s)"
			% [_panel_entity(), h._hud._bandpanel._panel._active_tab],
		_panel_entity() == OWNER and h._hud._bandpanel._panel._active_tab == BandCityPanel.ZONE_STORES)
	h._hud._supply.open_sheet(grayford, SupplyController.MODE_SUPPLY, "bone")
	await h._settle()
	await h._save("needs_fixes_sheet")
	var sheet: Node = h._hud._supply.sheet()
	var said := Probe.words(sheet)
	var reason: Label = sheet.find_child("Reason", true, false)
	h._assert_hud("a dim button has its one reason beside it (`%s`)" % ("none" if reason == null else reason.text),
		reason != null and reason.text == "Nobody has bone to spare")
	h._assert_hud("…and a city's camps out of reach are wards (%s)" % said,
		said.contains("1 more ward is out of reach"))
	sheet.close()

	var later := Need.new()
	later.group = V.Group.WHEN_YOU_LIKE
	later.supply = {HudStoresVocab.ORB_LATER_KEY: true, HudStoresVocab.ORB_WARD_KEY: true}
	var second := Need.new()
	second.supply = later.supply
	var folded := Model.build([later, second] as Array[Need])
	h._assert_hud("a city's later asks are counted in wards (`%s`)" % folded.back().title,
		folded.back().title == "2 wards will want goods later")


func _silent_details() -> void:
	var told := [
		"status=under_herded short=0.03 needed=1 herd=game_boar_82 x=4 y=5",
		"status=bench_short material=hide short=0.76 held=0.29 band=3",
		"status=outrunning material=wood short=1.00 held=0.00 action=craft band=3",
		"status=wearing severity=warn item=spears remaining=0.32 action=craft",
		"status=applied action=bench_auto enabled=true band=3",
	]
	var drawn := told.map(func(detail: String) -> String: return EventWords.detail_phrase(detail))
	h._assert_hud("a line that says it already has no figures or ids under it (%s)" % str(drawn),
		drawn.all(func(words: String) -> bool: return words == ""))
	var home := EventWords.detail_phrase("status=returned materials=12.50 expedition=4294967311")
	h._assert_hud("a party home again says what it brought (%s)" % home, home == "brought home 12.5 goods")
	h._assert_hud("one that brought nothing says nothing under it",
		EventWords.detail_phrase("status=returned materials=0.00 expedition=4294967311") == "")


func _headings_keep_their_row() -> void:
	var blocks: Array[Control] = []
	for spec: Array in [[60.0, &""], [40.0, View.HEADING_META], [50.0, View.OFFER_META]]:
		var block := Control.new()
		block.custom_minimum_size.y = spec[0]
		if spec[1] != &"":
			block.set_meta(spec[1], true)
		blocks.append(block)
	var pages := View._paged(blocks, 120.0)
	h._assert_hud("no heading ends a page without its first row (%s)" % str(pages.map(func(p): return p.size())),
		pages.size() == 2 and (pages[0] as Array).size() == 1)
	for block in blocks:
		block.free()


func _typed_amounts() -> void:
	var line := String(MAIN_SCRIPT.cargo_manifest([{"kind": "food", "amount": 2.0}]).get("tail", ""))
	h._assert_hud("two of a good is sent as two (`%s`)" % line, line.strip_edges() == "food 2.000000")
	var held := 137.456789
	var sent := float(MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(held)))
	var parsed := PackedFloat32Array([sent])[0]
	h._assert_hud("…and a pile taken whole is still never named above what is held (%f)" % sent,
		sent < held and parsed * 1000000.0 <= held * 1000000.0)
