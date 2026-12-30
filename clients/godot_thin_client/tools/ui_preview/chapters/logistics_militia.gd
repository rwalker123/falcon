extends RefCounted

## **LOGISTICS: THE MILITIA'S WEAPONS** (#1077, `.claude/rules/client/logistics-ui.md` and `production-overlay.md`). A band
## with 24 militia and no weapons: a clubs suggestion whose only source is kind `militia` beside a work-gear (spears)
## suggestion, a clubs bench order with `purpose` 3, the clubs Stores row, and a source kind this client has no words for.
## Frames: Make next, and the bench. Appended LAST so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 12

const BENCH_ENTITY := 9304
const BENCH_BAND := 9304
const MILITIA_COUNT := 24
const CLUBS_RECIPE := "clubs"
const NARROWEST_CANVAS := Vector2i(1280, 720)

var h
var _fx: CraftingFixtures = null

func _militia_source(missing: float) -> Dictionary:
	return {"kind": HudCraftingVocab.SOURCE_KIND_MILITIA, "job": "", "target_x": 0, "target_y": 0, "fauna_id": "",
		"material": "", "missing_units": missing, "workers_without": missing, "work_per_turn": 0.0, "for_tribe": false}

func _band() -> Dictionary:
	var band := _fx._kit_band()
	band["entity"] = BENCH_ENTITY
	band["name"] = "Thornhollow"
	band["band_id"] = BENCH_BAND
	band["militia"] = MILITIA_COUNT
	var offers: Array = []
	for offer in band["craft_offers"]:
		var entry: Dictionary = (offer as Dictionary).duplicate()
		if String(entry.get("recipe_id", "")) == CLUBS_RECIPE:
			entry["queueable"] = true
			entry["reason"] = "Bone → good"
			entry["severity"] = HudCraftingVocab.SEVERITY_NEUTRAL
			entry["shortfalls"] = []
		offers.append(entry)
	band["craft_offers"] = offers
	band["craft_suggestions"] = [
		_fx._suggestion("clubs", MILITIA_COUNT, float(MILITIA_COUNT), 0.0, [_militia_source(float(MILITIA_COUNT))]),
		_fx._suggestion("spears", 3, 3.0, 0.0, [
			_fx._source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 2.0, 2.0, 0.0),
			_fx._source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "aurochs", "", 1.0, 1.0, 0.0)]),
		_fx._suggestion("sled", 2, 2.0, 0.0, [{"kind": "mystery", "job": "", "target_x": 0, "target_y": 0,
			"fauna_id": "", "material": "", "missing_units": 2.0, "workers_without": 2.0, "work_per_turn": 0.0}]),
	]
	var bench := _fx._bench()
	bench["orders"] = [
		_fx._order(CLUBS_RECIPE, 10, 2, 0.0, false, "", "", {"purpose": HudCraftingVocab.ORDER_PURPOSE_MILITIA,
			"priority": "low", "display_name": "Clubs", "auto": true, "by_chief": true, "crew_cap": 1}),
		_fx._order("crook", 3, 1, 0.0, false, "", "", {"purpose": 0, "priority": "normal", "display_name": "Crook",
			"crew_cap": 1}),
	]
	bench["kit_orders"] = []
	bench["workers"] = 0
	band["bench"] = bench
	band["store_rows"] = [{"good": "clubs", "group": "kit", "stock": 0.0, "use": 0.0, "net": 0.0, "forecast": 0.0,
		"runout": -1.0, "goal": 24.0, "goal_turns": false, "goal_value": 24, "hands": 24.0, "short": 24, "status": 1,
		"urgency": 1, "give_hungry": 0, "give_slipping": 0, "give_routine": 0, "people_without": 24.0,
		"made": [], "used": [], "committed": 0.0, "making": 0, "maker_band": 0}]
	return band

func _texts(root: Node) -> String:
	var parts: Array[String] = []
	for node in root.find_children("*", "Label", true, false):
		parts.append((node as Label).text)
	return " | ".join(parts)

func run(harness) -> void:
	h = harness
	_fx = CraftingFixtures.new()
	_fx.h = h
	var band := _band()
	var suggestions: Array = band["craft_suggestions"]
	var book := ProductionBook.new()
	var offers: Array = []
	var clubs := ProductionSuggestionText.consequence(suggestions[0], offers, book, Callable())
	h._assert_hud("militia: clubs for the militia alone read `24 militia without` (got `%s`)" % clubs, clubs == "24 militia without")
	var spears := ProductionSuggestionText.consequence(suggestions[1], offers, book, Callable())
	h._assert_hud("militia: the work-gear suggestion keeps its crew word (got `%s`)" % spears, spears == "3 hunters without")
	var tip := ProductionSuggestionText.tooltip(suggestions[0], false, book)
	h._assert_hud("militia: the hover names The militia with its count (got `%s`)" % tip, tip == "The militia: 24 missing, 24 without")
	var unknown_tip := ProductionSuggestionText.tooltip(suggestions[2], false, book)
	h._assert_hud("militia: a source kind with no words still names itself (got `%s`)" % unknown_tip,
		unknown_tip.begins_with("Mystery:") and not unknown_tip.contains("(0, 0)"))
	var stamped := HudStoresVocab.with_orders(band)
	var row := HudStoresVocab.row_of(stamped, "clubs")
	var row_tip := HudStoresVocab.tip_text(row)
	h._assert_hud("militia: the clubs Stores row says the militia go without, not people (got `%s`)" % row_tip,
		row_tip.contains("24 of the militia go without") and not row_tip.contains("people go without"))
	h._assert_hud("militia: a militia order counts as the band's own need on the Stores row",
		int(HudCraftingVocab.bench_owed(band, "clubs")["units"]) == 8)
	h._hud.update_band_alerts([band])
	h._hud.update_crafting_catalogues(_fx._materials(), _fx._characteristic_bands(), _fx._kit_recipe_book(), _fx._craft_knowledge())
	h._hud.note_overlay_channel(OverlayChannels.PRODUCTION_KEY)
	var controller: ProductionController = h._hud.production()
	h._canvas_size = NARROWEST_CANVAS
	controller._return = {}
	controller._picked = ""
	controller._set_scope(ProductionScope.of_band(BENCH_ENTITY))
	await h._settle()
	await h._settle()
	await h._save("militia_bench")
	var bench_words := _texts(controller.place_view())
	h._assert_hud("militia: the clubs order reads `for the militia` (%s)" % bench_words, bench_words.contains("for the militia"))
	h._assert_hud("militia: the plain order carries no `for` mark", not bench_words.contains("for the militia for"))
	var scroller: ScrollContainer = controller.menu().bench_scroll()
	scroller.scroll_vertical = int(scroller.get_v_scroll_bar().max_value)
	await h._settle()
	await h._save("militia_make_next")
	var shown := _texts(controller.place_view())
	h._assert_hud("militia: Make next shows the militia clubs row beside the work-gear one (%s)" % shown,
		shown.contains("24 militia without") and shown.contains("3 hunters without"))
	h._assert_hud("militia: no Make next row is drawn blank", not shown.contains("Make next | |"))
	h._hud.note_overlay_channel("")
	h._hud.stage().reset()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	h._hud.update_band_alerts([])
	await h._settle()
