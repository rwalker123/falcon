extends RefCounted

## THE HEX CARD — the hover card that replaced the plain tooltip (`docs/plan_work_trails.md` §3).
##
## One chapter of the `ui_preview` state walk, appended LAST so no earlier frame moves. The hover
## payloads are fixtures shaped exactly as `MapView` builds them (`_tile_info_at` + the fog filter +
## `_add_hex_card_payload`), fed through the HUD's own `show_tooltip`, so the card under test is the one
## the game draws. Whether `MapView` BUILDS those rows from a live band is `map_preview`'s question
## (`map_work_trails_busy`); this chapter is what the card SAYS and how it looks.

const EXPECTED_CHECKPOINTS := 71

const V := preload("res://src/scripts/ui/hud/hud_hex_card_vocab.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")

## Where the fixture hex sits on screen, so a frame shows the card placed beside it.
const HEX_CENTER := Vector2(560.0, 360.0)
const HEX_RADIUS := 56.0
## The fixture band's name and the figures its rows state.
const BAND_NAME := "Thornhollow"
const FOOD_MODULE := "savanna_grassland"
const FOOD_LABEL := "Savanna grassland"
const WOOD_MATERIAL := "wood"
const STONE_MATERIAL := "stone"
const FLINT_MATERIAL := "flint"

var h

func run(harness) -> void:
	h = harness
	await _land()
	await _herd()
	await _worked(true)
	await _worked(false)
	await _workings()
	await _trade()
	await _discovered()
	await _no_forage()
	await _one_row_per_source()
	await _places()
	h._hud.show_tooltip({})

func _hex_rect() -> Rect2:
	var half := Vector2(HEX_RADIUS * 0.866, HEX_RADIUS)
	return Rect2(HEX_CENTER - half, half * 2.0)

func _base(terrain: String, extra: Dictionary = {}) -> Dictionary:
	var info := {
		"x": 41, "y": 17, "terrain_label": terrain, "terrain_id": 3,
		V.INFO_HEX_RECT: _hex_rect(), V.INFO_AVOID_RECT: Rect2(),
	}
	info.merge(extra, true)
	return info

func _show(info: Dictionary, frame: String) -> void:
	h._hud.show_tooltip(info)
	await h._settle()
	await h._save(frame)

func _land() -> void:
	var info := _base("Grassland", {
		"visibility_state": "active", "temperature": 14.0, "river_edges": 6,
		"food_module": FOOD_MODULE, "food_module_label": FOOD_LABEL,
		"patch_carrying_capacity": 400.0, "patch_biomass": 310.0, "patch_is_cultivated": true,
	})
	await _show(info, "hex_card_land")
	var text: String = h._hud.hex_card_text()
	h._assert_hud("hex card land: header, the food module tag, the river tag and the stock %",
		text.contains("Grassland") and text.contains(FOOD_LABEL) and text.contains(V.TAG_RIVER)
		and not text.contains("78%") and _rows_of(h._hud.hex_card.model(), V.ROW_KIND_PATCH)[0][V.ROW_FIGURE] == ""
		and _rows_of(h._hud.hex_card.model(), V.ROW_KIND_PATCH)[0][V.ROW_TIP] == "Grown back to 78% of what it can hold")
	h._assert_hud("hex card land: a cultivated patch wears its rung icon on the name line",
		_rows_of(h._hud.hex_card.model(), V.ROW_KIND_PATCH)[0][V.ROW_NAME_ICON] is Texture2D)
	h._assert_hud("hex card land: the coordinates sit in the header, right of the title, with width",
		text.contains("41, 17") and _coords_label_width() > 0.0)
	h._assert_hud("hex card land: the card never takes the pointer",
		h._hud.hex_card.mouse_filter == Control.MOUSE_FILTER_IGNORE and h._hud.hex_card.visible)
	var rect := Rect2(h._hud.hex_card.position, h._hud.hex_card.size)
	h._assert_hud("hex card land: placed to the right of the hex, clear of it",
		rect.position.x >= _hex_rect().end.x)
	# Near the right edge the card flips to the hex's left.
	var edge := info.duplicate()
	var viewport_width: float = h._hud.get_viewport().get_visible_rect().size.x
	edge[V.INFO_HEX_RECT] = Rect2(Vector2(viewport_width - 60.0, 300.0), Vector2(50.0, 56.0))
	h._hud.show_tooltip(edge)
	await h._settle()
	h._assert_hud("hex card land: flipped left of a hex near the right edge",
		h._hud.hex_card.position.x + h._hud.hex_card.size.x <= viewport_width - 60.0)
	# And clear of the work bar when it is shown.
	var avoid := Rect2(HEX_CENTER + Vector2(HEX_RADIUS, -40.0), Vector2(420.0, 90.0))
	var shifted := info.duplicate()
	shifted[V.INFO_AVOID_RECT] = avoid
	h._hud.show_tooltip(shifted)
	await h._settle()
	h._assert_hud("hex card land: clear of the work bar's rect",
		not Rect2(h._hud.hex_card.position, h._hud.hex_card.size).intersects(avoid))

func _herd() -> void:
	var info := _base("Grassland", {
		"visibility_state": "active", "temperature": 11.0,
		"food_module": FOOD_MODULE, "food_module_label": FOOD_LABEL,
		# Stamped through the shared fixture so each herd carries the shipped `rung_quotes`, the enclosed
		# rung reached on the penned one -- the field `RungQuotes.is_enclosed` reads.
		"herds": RungFx.stamp_herds([
			{"id": "herd_red_deer_00", "label": "Red Deer (herd_red_deer_00)", "species": "Red Deer", "biomass": 420.0,
				"body_mass": 60.0, "carrying_capacity": 600.0},
			{"id": "herd_aurochs_00", "label": "Aurochs (herd_aurochs_00)", "species": "Aurochs", "biomass": 900.0,
				"body_mass": 600.0, "carrying_capacity": 1200.0, "corralled": true},
		]),
	})
	await _show(info, "hex_card_herd")
	var model: Dictionary = h._hud.hex_card.model()
	var herd_rows := _rows_of(model, V.ROW_KIND_HERD)
	h._assert_hud("hex card herd: one row per herd, head count over the carrying figure, with a bar",
		herd_rows.size() == 2 and String(herd_rows[0][V.ROW_FIGURE]) == "7 head"
		and String(herd_rows[0][V.ROW_TIP]) == "7 of the 10 the land holds" and float(herd_rows[0][V.ROW_BAR]) > 0.0)
	h._assert_hud("hex card herd: no `wild` / `penned` words -- the penned herd wears the pen icon on its name line, the wild one none",
		herd_rows.size() == 2 and herd_rows[0][V.ROW_NAME_ICON] == null and herd_rows[1][V.ROW_NAME_ICON] is Texture2D
		and not h._hud.hex_card_text().contains("penned") and not h._hud.hex_card_text().contains("wild"))
	h._assert_hud("hex card herd: no raw id in any name",
		not h._hud.hex_card_text().contains("("))
	h._assert_hud("hex card herd: no old count lines", not h._hud.hex_card_text().contains("Herds:"))

## The selected band's own hex: its Trade row states EVERY good it nets, split by link, and a trade party's
## hex names its cargo and destination.
func _trade() -> void:
	var sub := "⇄ Local exchange: −3 stone, +1.2 food, −0.8 bone, +0.4 hide a turn · ⇄ Trade route: party of 3 carrying 20 stone, 4 food, 2 bone to Ashford"
	var info := _base("Grassland", {
		"visibility_state": "active", "temperature": 14.0,
		V.INFO_TRADE_ROWS: [
			{"name": "Trade", "figure": "−3 stone", "sub": sub},
			{"name": "Trade party", "figure": "party of 3", "sub": "party of 3 carrying 20 stone, 4 food, 2 bone to Ashford"},
		],
	})
	await _show(info, "hex_card_trade")
	var rows := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_TRADE)
	h._assert_hud("hex card trade: a Trade row and a party row", rows.size() == 2
		and String(rows[0][V.ROW_FIGURE]) == "−3 stone" and rows[0][V.ROW_ICON] is Texture2D)
	h._assert_hud("hex card trade: a material crossing (stone and bone) is on the row, not food alone",
		String(rows[0][V.ROW_SUB_FULL]).contains("−3 stone") and String(rows[0][V.ROW_SUB_FULL]).contains("bone"))

## One worked hex: a forage patch and a hunt, the build on the patch, a stalled/over-staffed state. The
## same rows, with the band selected (rates shown) and not (second line empty, state and bar stay).
func _worked(selected: bool) -> void:
	var info := _base("Grassland", {
		"visibility_state": "active", "temperature": 14.0,
		"food_module": FOOD_MODULE, "food_module_label": FOOD_LABEL,
		"patch_carrying_capacity": 400.0, "patch_biomass": 180.0,
		V.INFO_WORK_ROWS: _work_rows(selected),
	})
	await _show(info, "hex_card_work_selected" if selected else "hex_card_work_unselected")
	var model: Dictionary = h._hud.hex_card.model()
	var work := _rows_of(model, V.ROW_KIND_WORK)
	var patch := _rows_of(model, V.ROW_KIND_PATCH)
	h._assert_hud("hex card work (selected=%s): the gather job is the patch's own row, crew as figure and bar; the hunt and build with no source row here stand alone" % selected,
		patch.size() == 1 and String(patch[0][V.ROW_FIGURE]) == "6 of 8 harvesters" and float(patch[0][V.ROW_BAR]) == 0.75
		and String(patch[0][V.ROW_NAME]) == FOOD_LABEL and work.size() == 2)
	h._assert_hud("hex card work (selected=%s): the attention state is on the row, in its colour" % selected,
		String(work[0][V.ROW_STATE]) != "" and work[0][V.ROW_STATE_COLOR] == WorkTrailsLayer.mark_color(WorkOverlayModel.MARK_WARN))
	h._assert_hud("hex card work (selected=%s): the build says N%% built in both cases" % selected,
		String(work[1][V.ROW_SUB]) == "40% built")
	h._assert_hud("hex card work (selected=%s): the build row is named for the build" % selected,
		String(work[1][V.ROW_NAME]).begins_with(V.BUILD_VERB) and String(work[1][V.ROW_NAME]).contains("woodlot")
		and not String(work[1][V.ROW_NAME]).contains("Working"))
	var rates := String(patch[0][V.ROW_SUB])
	h._assert_hud("hex card work (selected=%s): the rates line shows only for the selected band" % selected,
		(rates != "") == selected)
	h._assert_hud("hex card work (selected=%s): every row carries the empty action slot" % selected,
		work[0].has(V.ROW_ACTION) and (work[0][V.ROW_ACTION] as Dictionary).is_empty())
	h._assert_hud("hex card work (selected=%s): the band tag is the name alone, no hex count; crew nouns are named" % selected,
		h._hud.hex_card_text().contains(BAND_NAME) and not h._hud.hex_card_text().contains("hexes")
		and String(work[0][V.ROW_FIGURE]) == "5 of 5 hunters" and String(work[1][V.ROW_FIGURE]).ends_with("builders")
		and not String(patch[0][V.ROW_FIGURE]).contains("/"))

func _work_rows(selected: bool) -> Array:
	var base := {
		WorkOverlayModel.ROW_BAND_NAME: BAND_NAME, WorkOverlayModel.ROW_BAND_SELECTED: selected,
		WorkOverlayModel.ROW_BAND_STAGE: "camp",
	}
	var forage := base.duplicate()
	forage.merge({
		WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_FORAGE, WorkOverlayModel.ROW_TARGET: FOOD_LABEL,
		WorkOverlayModel.ROW_WORKERS: 6, WorkOverlayModel.ROW_WANTED: 8, WorkOverlayModel.ROW_RING_KIND: "food",
		WorkOverlayModel.ROW_MARK: WorkOverlayModel.MARK_NONE, WorkOverlayModel.ROW_MARK_TEXT: "",
		"rate_text": "+1.80 food · +0.20 fodder", "glyph": "🌾",
	}, true)
	var hunt := base.duplicate()
	hunt.merge({
		WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_HUNT, WorkOverlayModel.ROW_TARGET: "Red deer",
		WorkOverlayModel.ROW_WORKERS: 5, WorkOverlayModel.ROW_WANTED: 3, WorkOverlayModel.ROW_RING_KIND: "food",
		WorkOverlayModel.ROW_MARK: WorkOverlayModel.MARK_WARN, WorkOverlayModel.ROW_MARK_TEXT: "Takes more than the herd renews",
		"rate_text": "+0.90 food +0.10 hide", "glyph": "🦌",
	}, true)
	var build := base.duplicate()
	build.merge({
		WorkOverlayModel.ROW_JOB: HudConst.LABOR_KIND_EXTRACT, WorkOverlayModel.ROW_TARGET: WOOD_MATERIAL,
		WorkOverlayModel.ROW_BUILD_NAME: "Woodlot",
		WorkOverlayModel.ROW_WORKERS: 2, WorkOverlayModel.ROW_WANTED: 4, WorkOverlayModel.ROW_RING_KIND: WOOD_MATERIAL,
		WorkOverlayModel.ROW_BUILDING: true, WorkOverlayModel.ROW_BUILD_PROGRESS: 0.4,
		WorkOverlayModel.ROW_MARK: WorkOverlayModel.MARK_NONE, WorkOverlayModel.ROW_MARK_TEXT: "",
		"rate_text": "+0.60 wood", "glyph": "🪵",
	}, true)
	return [forage, hunt, build]

func _workings() -> void:
	var info := _base("Highland forest", {
		"visibility_state": "active", "temperature": 6.0,
		"deposits": [
			{"x": 41, "y": 17, "material": WOOD_MATERIAL, "stock": 412.0, "capacity": 600.0, "regrowth_rate": 0.04},
			{"x": 41, "y": 17, "material": STONE_MATERIAL, "stock": 1900.0, "capacity": 2200.0, "regrowth_rate": 0.0},
			{"x": 41, "y": 17, "material": FLINT_MATERIAL, "stock": 300.0, "capacity": 300.0, "regrowth_rate": 0.03},
		],
	})
	await _show(info, "hex_card_workings")
	var workings := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_WORKING)
	h._assert_hud("hex card workings: each says what is left in its material, with a bar",
		workings.size() == 3 and String(workings[0][V.ROW_FIGURE]) == "412 wood left"
		and String(workings[1][V.ROW_FIGURE]) == "1900 stone left" and float(workings[1][V.ROW_BAR]) > 0.8)
	h._assert_hud("hex card workings: wood below capacity states its regrowth rate, stone and wood at capacity state none, nothing says `grow back`",
		String(workings[0][V.ROW_SUB]).begins_with("+") and String(workings[0][V.ROW_SUB]).ends_with("a turn")
		and String(workings[1][V.ROW_SUB]) == "" and String(workings[2][V.ROW_SUB]) == "" and not h._hud.hex_card_text().contains("grow back"))

func _discovered() -> void:
	var tie := {"subject_band_id": 77, "subject_name": "Goosefen", "strength": 0.2,
		"last_seen_x": 41, "last_seen_y": 17, "last_seen_turn": 21}
	var info := _base("Marsh", {
		"visibility_state": "discovered", "river_edges": 1, "remembered_bands": [tie],
	})
	await _show(info, "hex_card_discovered")
	var text: String = h._hud.hex_card_text()
	h._assert_hud("hex card discovered: a last-seen tag and the water tag, land rows only",
		text.contains(V.TAG_LAST_SEEN) and text.contains(V.TAG_RIVER)
		and _rows_of(h._hud.hex_card.model(), V.ROW_KIND_WORK).is_empty())
	h._assert_hud("hex card discovered: the remembered band is a dim line on its row",
		text.contains("Goosefen"))

## A plant patch on ground that is no gathering site (the TILE panel's `No forage`) is not forage, and the
## card must not call it that. Asked as a PAIR with a deposit row on the same hex, so "no patch row" cannot
## pass on a card that rendered nothing. The card's height is asked here too: this hex carries a tag row,
## whose HFlowContainer reports its height only after its first sort, and a card sized before that sort
## left its last bar hanging below the card when the card before it was the same height, so the
## card is shown twice.
func _no_forage() -> void:
	var info := _base("Prairie Steppe", {
		"visibility_state": "active", "temperature": 12.0,
		"food_module": "", "food_module_label": "None",
		"patch_carrying_capacity": 240.0, "patch_biomass": 240.0,
		"deposits": [{"x": 41, "y": 17, "material": STONE_MATERIAL, "stock": 40.0, "capacity": 40.0, "regrowth_rate": 0.0}],
	})
	await _show(info, "hex_card_no_forage")
	# The same card again, at another hex: a fresh build whose height matches the last one's, the case in
	# which Godot does not re-grow a card sized before its tag row sorted.
	var again := info.duplicate()
	var moved := _hex_rect()
	moved.position += Vector2(0.0, HEX_RADIUS * 2.0)
	again[V.INFO_HEX_RECT] = moved
	h._hud.show_tooltip(again)
	await h._settle()
	var model: Dictionary = h._hud.hex_card.model()
	h._assert_hud("hex card no forage: a patch on ground that is no gathering site gets no row, and the card never says Forage",
		_rows_of(model, V.ROW_KIND_PATCH).is_empty() and not h._hud.hex_card_text().contains(V.PATCH_NAME_FALLBACK))
	h._assert_hud("hex card no forage: the deposit on the same hex still has its row",
		_rows_of(model, V.ROW_KIND_WORKING).size() == 1)
	var card: Control = h._hud.hex_card
	var content: Control = card.get_child(0)
	var card_bottom := card.get_global_rect().end.y
	h._assert_hud("hex card fit: the card holds its whole content, its last bar inside the card (content %.1f, card %.1f)"
		% [content.get_global_rect().end.y, card_bottom],
		content.get_global_rect().end.y <= card_bottom + 0.5 and card.size.y >= card.get_combined_minimum_size().y - 0.5)

## ONE ROW PER SOURCE: a herd, a patch and two workings on one hex, each worked. Each source keeps its own
## name and icon, the crew becomes its figure and bar, and its stock moves to the front of the second line;
## no work row stands beside it. A second herd of the same species nobody hunts is the control: the hunt
## row is matched to its herd by the source key, never by the name the two share.
func _one_row_per_source() -> void:
	var base := {
		WorkOverlayModel.ROW_BAND_NAME: BAND_NAME, WorkOverlayModel.ROW_BAND_SELECTED: true,
		WorkOverlayModel.ROW_BAND_STAGE: "camp", WorkOverlayModel.ROW_MARK: WorkOverlayModel.MARK_NONE,
		WorkOverlayModel.ROW_MARK_TEXT: "",
	}
	var jobs := [
		{WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_HUNT, WorkOverlayModel.ROW_TARGET: "Red Deer",
			WorkOverlayModel.ROW_KEY: SecondaryMarkerRenderer.herd_key("herd_red_deer_01"),
			WorkOverlayModel.ROW_WORKERS: 2, WorkOverlayModel.ROW_WANTED: 4, WorkOverlayModel.ROW_RING_KIND: "food",
			"rate_text": "+0.40 food"},
		{WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_FORAGE, WorkOverlayModel.ROW_TARGET: FOOD_LABEL,
			WorkOverlayModel.ROW_WORKERS: 3, WorkOverlayModel.ROW_WANTED: 3, WorkOverlayModel.ROW_RING_KIND: "food",
			"rate_text": "+0.90 food"},
		{WorkOverlayModel.ROW_JOB: HudConst.LABOR_KIND_EXTRACT, WorkOverlayModel.ROW_TARGET: "Stone",
			WorkOverlayModel.ROW_WORKERS: 44, WorkOverlayModel.ROW_WANTED: 169, WorkOverlayModel.ROW_RING_KIND: STONE_MATERIAL,
			"rate_text": "+8.8 stone"},
		{WorkOverlayModel.ROW_JOB: HudConst.LABOR_KIND_EXTRACT, WorkOverlayModel.ROW_TARGET: "Wood",
			WorkOverlayModel.ROW_BUILD_NAME: "Woodlot", WorkOverlayModel.ROW_BUILDING: true,
			WorkOverlayModel.ROW_BUILD_PROGRESS: 0.4, WorkOverlayModel.ROW_BUILD_CREW: 2, WorkOverlayModel.ROW_BUILD_WANTED: 3,
			WorkOverlayModel.ROW_WORKERS: 0, WorkOverlayModel.ROW_WANTED: 4, WorkOverlayModel.ROW_RING_KIND: WOOD_MATERIAL},
	]
	var work_rows: Array = []
	for job in jobs:
		var row: Dictionary = base.duplicate()
		row.merge(job, true)
		work_rows.append(row)
	var info := _base("Rolling Hills", {
		"visibility_state": "active", "temperature": 10.0,
		"food_module": FOOD_MODULE, "food_module_label": FOOD_LABEL,
		"patch_carrying_capacity": 400.0, "patch_biomass": 300.0,
		"herds": RungFx.stamp_herds([
			{"id": "herd_red_deer_00", "label": "Red Deer (herd_red_deer_00)", "species": "Red Deer", "biomass": 420.0,
				"body_mass": 60.0, "carrying_capacity": 600.0},
			{"id": "herd_red_deer_01", "label": "Red Deer (herd_red_deer_01)", "species": "Red Deer", "biomass": 300.0,
				"body_mass": 60.0, "carrying_capacity": 600.0},
		]),
		"deposits": [
			{"x": 41, "y": 17, "material": STONE_MATERIAL, "stock": 900.0, "capacity": 1000.0, "regrowth_rate": 0.0},
			{"x": 41, "y": 17, "material": WOOD_MATERIAL, "stock": 180.0, "capacity": 600.0, "regrowth_rate": 0.04},
		],
		V.INFO_WORK_ROWS: work_rows,
	})
	await _show(info, "hex_card_one_row_per_source")
	var model: Dictionary = h._hud.hex_card.model()
	var herds := _rows_of(model, V.ROW_KIND_HERD)
	var patch := _rows_of(model, V.ROW_KIND_PATCH)
	var workings := _rows_of(model, V.ROW_KIND_WORKING)
	h._assert_hud("one row per source: no work row stands beside its source; two herds, one patch, two workings",
		_rows_of(model, V.ROW_KIND_WORK).is_empty() and herds.size() == 2 and patch.size() == 1 and workings.size() == 2)
	h._assert_hud("one row per source: the worked stone keeps its name, the crew is its figure, the stock leads the second line",
		String(workings[0][V.ROW_NAME]) == "Stone" and String(workings[0][V.ROW_FIGURE]) == "44 of 169 diggers"
		and String(workings[0][V.ROW_SUB]).begins_with("900 stone left") and String(workings[0][V.ROW_SUB]).contains("+8.8 stone"))
	h._assert_hud("one row per source: a build on the wood names the build and its progress after the stock and regrowth",
		String(workings[1][V.ROW_FIGURE]) == "2 of 3 builders"
		and String(workings[1][V.ROW_SUB]).begins_with("180 wood left · +")
		and String(workings[1][V.ROW_SUB]).ends_with(V.BUILT_NAMED_FORMAT % ["Woodlot", 40]))
	h._assert_hud("one row per source: the hunt lands on the herd its key names, not on the same-named herd beside it",
		String(herds[0][V.ROW_FIGURE]) == "7 head" and String(herds[1][V.ROW_FIGURE]) == "2 of 4 hunters"
		and String(herds[1][V.ROW_SUB]).begins_with("5 head"))
	h._assert_hud("one row per source: the worked patch's figure is its crew, the bar its staffing",
		String(patch[0][V.ROW_FIGURE]) == "3 of 3 harvesters" and float(patch[0][V.ROW_BAR]) == 1.0)

## The rendered width of the header's coordinates label (the last Label of the header row).
func _coords_label_width() -> float:
	var header: Control = h._hud.hex_card.get_child(0).get_child(0)
	return (header.get_child(header.get_child_count() - 1) as Control).size.x

func _rows_of(model: Dictionary, kind: String) -> Array:
	var out: Array = []
	for row in model.get(V.MODEL_ROWS, []):
		if String(row[V.ROW_KIND]) == kind:
			out.append(row)
	return out


# ---- what the map draws on the hex that is no band, herd or source (stores, a sacred site, a wonder) --------

const PIT_BRANCH := "food_stores"
const PIT_CAPACITY := 400.0
const PIT_STORED := 3.0
const GOING_PROGRESS := 0.3
const MONUMENT_RUNG := "belief:monument"
const WONDER_NAME := "Great Peak"
const WONDER_SITE_ID := "great_peak"
const WONDER_GLYPH := "⛰"
const PLACES_TILE := Vector2i(41, 17)

func _store_place(store: String, branch: String, going: bool, progress: float = 0.0) -> Dictionary:
	return {"tile": PLACES_TILE, "store": store, "branch": branch, "going": going, "progress": progress, "stalled": false}

func _improvement(branch: String, rung: String, extra: Dictionary = {}) -> Dictionary:
	var row := {"tile_x": PLACES_TILE.x, "tile_y": PLACES_TILE.y, "branch": branch, "current_rung": rung, "own_people": true}
	row.merge(extra, true)
	return row

func _places() -> void:
	# A hex with a storage pit, a sacred site and a band.
	h._hud.update_tile_improvements([_improvement(PIT_BRANCH, "food_stores:storage_pit",
		{"store_capacity": PIT_CAPACITY, "stored_food": PIT_STORED})])
	var band := {"name": BAND_NAME, "size": 40, "settlement_stage_id": "camp"}
	var info := _base("Grassland", {"visibility_state": "active", "units": [band],
		V.INFO_STORES: [_store_place("pit", PIT_BRANCH, false)], V.INFO_SACRED: true})
	await _show(info, "hex_card_pit_sacred_band")
	var model: Dictionary = h._hud.hex_card.model()
	var stores := _rows_of(model, V.ROW_KIND_STORE)
	h._assert_hud("hex card places: the pit is a row named for the thing, with what it holds as the figure (%s)" % [stores],
		stores.size() == 1 and stores[0][V.ROW_NAME] == HudStorageVocab.KIND_PIT
		and String(stores[0][V.ROW_FIGURE]).contains("3") and String(stores[0][V.ROW_FIGURE]).contains("400")
		and String(stores[0][V.ROW_FIGURE]).ends_with("stored"))
	h._assert_hud("hex card places: …its bar is how full it is and its icon is the store's own mark",
		is_equal_approx(float(stores[0][V.ROW_BAR]), PIT_STORED / PIT_CAPACITY) and stores[0][V.ROW_ICON] is Texture2D)
	var sacred := _rows_of(model, V.ROW_KIND_SACRED)
	h._assert_hud("hex card places: a sacred site is a row of its own", sacred.size() == 1 and sacred[0][V.ROW_NAME] == V.SACRED_NAME)
	var kinds: Array = model[V.MODEL_ROWS].map(func(row: Dictionary) -> String: return String(row[V.ROW_KIND]))
	h._assert_hud("hex card places: the store and the site follow the band rows (%s)" % [kinds],
		kinds.find(V.ROW_KIND_BAND) < kinds.find(V.ROW_KIND_STORE))
	# A Monument stands on the site.
	h._hud.update_tile_improvements([_improvement(PIT_BRANCH, "food_stores:storage_pit",
		{"store_capacity": PIT_CAPACITY, "stored_food": PIT_STORED}), _improvement("belief", MONUMENT_RUNG)])
	await _show(info, "hex_card_monument")
	h._assert_hud("hex card places: where a monument stands the site reads Monument",
		_rows_of(h._hud.hex_card.model(), V.ROW_KIND_SACRED)[0][V.ROW_NAME] == V.MONUMENT_NAME)
	# A store going up shows how far, as the figure and the bar, with nobody working it.
	h._hud.update_tile_improvements([_improvement("goods_stores", "goods_stores:unhoused", {"is_queued": true})])
	var going := _base("Grassland", {"visibility_state": "active",
		V.INFO_STORES: [_store_place("storehouse", "goods_stores", true, GOING_PROGRESS)]})
	await _show(going, "hex_card_store_going_up")
	var building := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: a store going up reads its percent built, the bar its progress (%s)" % [building],
		building.size() == 1 and building[0][V.ROW_NAME] == HudStorageVocab.KIND_STOREHOUSE
		and building[0][V.ROW_FIGURE] == V.BUILT_FORMAT % 30 and is_equal_approx(float(building[0][V.ROW_BAR]), GOING_PROGRESS))
	# …and a crew building it is the same row, not a second one.
	var crewed := going.duplicate()
	crewed[V.INFO_WORK_ROWS] = [{WorkOverlayModel.ROW_JOB: "tile", WorkOverlayModel.ROW_BUILDING: true,
		WorkOverlayModel.ROW_BUILD_NAME: HudStorageVocab.KIND_STOREHOUSE, WorkOverlayModel.ROW_BUILD_PROGRESS: GOING_PROGRESS,
		WorkOverlayModel.ROW_WORKERS: 3, WorkOverlayModel.ROW_WANTED: 4, WorkOverlayModel.ROW_BAND_NAME: BAND_NAME}]
	await _show(crewed, "hex_card_store_going_up_crew")
	var crewed_model: Dictionary = h._hud.hex_card.model()
	h._assert_hud("hex card places: the build's work row is taken into the store's row, crew included (%s)" % [crewed_model[V.MODEL_ROWS].size()],
		_rows_of(crewed_model, V.ROW_KIND_STORE).size() == 1 and _rows_of(crewed_model, V.ROW_KIND_WORK).is_empty()
		and String(_rows_of(crewed_model, V.ROW_KIND_STORE)[0][V.ROW_FIGURE]).begins_with("3 of 4"))
	# A store that slipped and is being put right: the same words as the tile card. The sim's own row says `is_repair` and its
	# `builders_staffed`; nobody on it reads `needs repair`, a crew reads `being repaired`.
	h._hud.update_tile_improvements([_improvement("goods_stores", "goods_stores:unhoused", {"is_queued": true, "is_repair": true, "builders_staffed": 0})])
	await _show(going, "hex_card_store_needs_repair")
	var needs := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: a repair nobody is on reads `needs repair` (%s)" % [needs],
		needs.size() == 1 and needs[0][V.ROW_FIGURE] == V.NEEDS_REPAIR_FORMAT % 30)
	h._hud.update_tile_improvements([_improvement("goods_stores", "goods_stores:unhoused", {"is_queued": true, "is_repair": true, "builders_staffed": 2})])
	await _show(going, "hex_card_store_being_repaired")
	var repairing := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: …and with builders on it, `being repaired` (%s)" % [repairing],
		repairing.size() == 1 and repairing[0][V.ROW_FIGURE] == V.BEING_REPAIRED_FORMAT % 30)
	# The work rows say the same, off the real row's `ROW_BUILD_CREW` (the source's `builders_staffed`).
	for crew in [0, 2]:
		var repair_work := going.duplicate()
		repair_work[V.INFO_WORK_ROWS] = [{WorkOverlayModel.ROW_JOB: "tile", WorkOverlayModel.ROW_BUILDING: true, WorkOverlayModel.ROW_REPAIR: true,
			WorkOverlayModel.ROW_BUILD_NAME: HudStorageVocab.KIND_STOREHOUSE, WorkOverlayModel.ROW_BUILD_PROGRESS: GOING_PROGRESS,
			WorkOverlayModel.ROW_BUILD_CREW: crew, WorkOverlayModel.ROW_WORKERS: crew, WorkOverlayModel.ROW_WANTED: 2, WorkOverlayModel.ROW_BAND_NAME: BAND_NAME}]
		var model_of_work: Dictionary = HexCardRows.build(repair_work, h._hud._band_labor)
		var want := (V.BEING_REPAIRED_FORMAT if crew > 0 else V.NEEDS_REPAIR_FORMAT) % 30
		var said := str(model_of_work[V.MODEL_ROWS]).contains(want)
		h._assert_hud("hex card places: a repair's work row with %d builders reads `%s`" % [crew, want], said)
	# A store nobody keeps and nobody repairs: it is drawn finished (the map's `going` is false), and the card says what it holds and
	# that it falls in, never `built`. Its rung may already read the root while its meter climbs back.
	h._hud.update_tile_improvements([_improvement("goods_stores", "goods_stores:unhoused",
		{"build_fraction": GOING_PROGRESS, "is_queued": false, "turns_until_lost": 7, "store_life_left": 0.9, "store_capacity": 200.0, "stores_goods": true,
		"stored_weight": 56.0})])
	var falling_info := _base("Grassland", {"visibility_state": "active",
		V.INFO_STORES: [_store_place("storehouse", "goods_stores", false)]})
	await _show(falling_info, "hex_card_store_falling_in")
	var falling := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: a store falling in reads what it holds and `Falls in, 7 turns left`, never `built` (%s)" % [falling],
		falling.size() == 1 and String(falling[0][V.ROW_FIGURE]).contains("56") and not String(falling[0][V.ROW_FIGURE]).contains("built")
		and falling[0][V.ROW_SUB] == "Falls in, 7 turns left" and falling[0][V.ROW_BAR_COLOR] != HudStyle.HEALTHY)
	h._assert_hud("…and the store state is built, not building: no work row would read it as going up",
		HudStorageVocab.tile_store_row(h._hud._band_labor.tile_improvement_at(PLACES_TILE.x, PLACES_TILE.y, "goods_stores"),
			"storehouse", "goods_stores:unhoused")["state"] == HudStorageVocab.StoreState.BUILT)
	# An EMPTY store that slipped publishes no turns (`turns_until_lost` -1) but `slipped`: it is drawn finished, reads its normal
	# stored line in the warning colour, and never `% built`.
	h._hud.update_tile_improvements([_improvement("goods_stores", "goods_stores:unhoused",
		{"build_fraction": GOING_PROGRESS, "is_queued": false, "slipped": true, "turns_until_lost": -1, "store_capacity": 200.0,
		"stores_goods": true, "stored_weight": 0.0})])
	var empty_info := _base("Grassland", {"visibility_state": "active",
		V.INFO_STORES: [_store_place("storehouse", "goods_stores", false)]})
	await _show(empty_info, "hex_card_store_empty_slipped")
	var empty_row := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: an empty store that slipped reads `0 / 200 stored` in the warning colour, never a built percentage (%s)" % [empty_row],
		empty_row.size() == 1 and String(empty_row[0][V.ROW_FIGURE]) == HudWorkVocab.WORK_ROW_STORED_FORMAT % [0, 200]
		and empty_row[0][V.ROW_BAR_COLOR] == HudStyle.WARN)
	# Remembered ground: the pit, the site and the wonder the map still draws, with no figure that could not be known.
	h._hud.update_tile_improvements([_improvement(PIT_BRANCH, "food_stores:storage_pit",
		{"store_capacity": PIT_CAPACITY, "stored_food": PIT_STORED})])
	var remembered := _base("Grassland", {"visibility_state": "discovered", V.INFO_SACRED: true,
		V.INFO_STORES: [_store_place("pit", PIT_BRANCH, false)], "site_name": WONDER_NAME,
		V.INFO_WONDER_ID: WONDER_SITE_ID, V.INFO_WONDER_GLYPH: WONDER_GLYPH})
	await _show(remembered, "hex_card_places_remembered")
	var memory: Dictionary = h._hud.hex_card.model()
	var remembered_store := _rows_of(memory, V.ROW_KIND_STORE)
	h._assert_hud("hex card places: remembered ground still names the pit, with no figure and no bar",
		remembered_store.size() == 1 and remembered_store[0][V.ROW_FIGURE] == "" and float(remembered_store[0][V.ROW_BAR]) == V.NO_BAR)
	h._assert_hud("hex card places: …the sacred site and the wonder by name",
		_rows_of(memory, V.ROW_KIND_SACRED).size() == 1 and _rows_of(memory, V.ROW_KIND_WONDER).size() == 1
		and _rows_of(memory, V.ROW_KIND_WONDER)[0][V.ROW_NAME] == WONDER_NAME)
	# A store of another people's, whose contents the sim does not publish: the row without a figure or bar.
	h._hud.update_tile_improvements([])
	await _show(_base("Grassland", {"visibility_state": "active", V.INFO_STORES: [_store_place("pit", PIT_BRANCH, false)]}),
		"hex_card_store_no_figure")
	var unknown := _rows_of(h._hud.hex_card.model(), V.ROW_KIND_STORE)
	h._assert_hud("hex card places: a store with no published contents has no figure and no bar",
		unknown.size() == 1 and unknown[0][V.ROW_FIGURE] == "" and float(unknown[0][V.ROW_BAR]) == V.NO_BAR)
	# Never-seen ground shows nothing of it.
	var unexplored := HexCardRows.build({"x": 41, "y": 17, "visibility_state": HudConst.VISIBILITY_UNEXPLORED}, null)
	h._assert_hud("hex card places: an unexplored hex lists none of it", unexplored[V.MODEL_ROWS].is_empty())
	h._hud.update_tile_improvements([])
