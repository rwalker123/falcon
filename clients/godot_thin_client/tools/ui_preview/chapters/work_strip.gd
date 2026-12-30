extends RefCounted

## THE WORK STRIP ON THE COMPOSE SHEETS (issue #877) -- the one control the Work tab's row and the
## source's own sheet both wear, and the rung card its `⌃` opens over the sheet.
##
## One chapter of the `ui_preview` state walk, appended LAST so no earlier frame moves. The Work tab's
## rows are judged in `band_panel_preview`; this chapter is the sheet half: the strip mounted on the
## forage sheet and the hunt sheet, the footer's `Show on map` link, and the claim a frame cannot make
## on its own -- that the rung card is a window drawn ABOVE the sheet that opened it.

## The checkpoints this chapter owes the walk -- assertions made plus frames saved, as a FLOOR.
const EXPECTED_CHECKPOINTS := 284

## ONE CREW FIGURE FOR A SITE: one harvester on a patch whose sow has four builders on it reads 5 on the
## sheet, the tile card's land row and the Work row, split `1 harvesting · 4 building`.
const SITE_CREW_HANDS := 1
const SITE_CREW_BUILDERS := 4
const SITE_CREW_WORDS := "1 harvesting · 4 building"

const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")

## The builders the sim staffed on the worked patch's build, and the most that build could take.
const SITE_BUILDERS := 2
const SITE_BUILDERS_CAP := 3

## The sim's `handsToBench` sentences: one order, and two orders (long enough to clip beside the crew figure).
const HANDS_TO_BENCH_ONE := "1 to the Spears order"
const HANDS_TO_BENCH_TWO := "1 to the Spears order, 1 to the Baskets order"

## Every craft known, so the next rung of either web is on offer rather than refused.
const ALL_KNOWN := {"cultivation": 1.0, "herding": 1.0, "seed_selection": 1.0, "penning": 1.0}

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

func run(harness) -> void:
	h = harness
	h._hud.update_intensification([{"faction": 0, "knowledges": ALL_KNOWN}])
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._band_labor._player_bands = [h._hud._band_labor.player_band()]
	await _forage_sheet_strip()
	await _hunt_sheet_strip()
	await _worked_sheet_strip()
	await _hands_to_bench_strip()
	await _site_crew_states()
	_herd_site_crew_claims()
	await _far_party_foraging_line()
	await _late_data_foraging_count()
	await _mark_column_never_clipped()
	await _door_chip_widths()
	await _user_card_columns()
	await _user_card_columns(true)
	await _repair_chip()
	await _part_built_press_path()
	h._hud._rungcard.dismiss()
	h._hud._drawercompose.close_compose_sheet()
	h._hud._compose.reset_forage_source()
	h._hud._compose.reset_hunt_source()
	await h._settle()

## The forage sheet: the strip is mounted, its `⌃` is on offer, and pressing it opens the rung card
## ABOVE the sheet.
func _forage_sheet_strip() -> void:
	var tile := TileFx.stressed_tile_fixture()
	h._hud._compose.reset_forage_source()
	h._show_tile(tile)
	h._compose_forage(tile)
	await h._settle()
	var sheet = h._hud._drawercompose._compose_sheet
	await h._save("work_strip_forage_sheet")
	h._assert_hud("the forage sheet mounts ONE work strip", ForageFx.find_strip(sheet) != null)
	h._assert_hud("…with the next rung on offer (got `%s`)" % ForageFx.ladder_kind(sheet),
		ForageFx.ladder_kind(sheet) == WorkStrip.LADDER_OFFER)
	h._assert_hud("…and an UNWORKED source's footer has no `Show on map` (there is no crew to stop or finish)",
		_find_meta(sheet, HudComposeVocab.SHOW_ON_MAP_META) == null)
	var chip := _ladder_button(sheet)
	h._assert_hud("…and the ladder chip is a pressable button", chip != null)
	if chip == null:
		return
	chip.pressed.emit()
	await h._settle()
	await h._save("work_strip_forage_sheet_rung_card")
	h._assert_hud("pressing the chip opens the rung card", h._hud._rungcard.is_open())
	var card: Window = h._hud._rungcard.card()
	var sheet_rect: Rect2 = (sheet as Control).get_global_rect()
	h._assert_hud("…a WINDOW, so it draws above the sheet's CanvasLayer (card %s over sheet %s)"
			% [str(Rect2(card.position, card.size)), str(sheet_rect)],
		card.visible and card.size.x > 0 and card.size.y > 0)
	h._hud._rungcard.dismiss()
	await h._settle()
	h._assert_hud("…and it dismisses", not h._hud._rungcard.is_open())

## The hunt sheet: the same strip on an animal source.
func _hunt_sheet_strip() -> void:
	var herd := HerdFx.herd_fixture()
	h._hud._compose.reset_hunt_source()
	h._show_herd(herd)
	h._compose_herd(herd)
	await h._settle()
	var sheet = h._hud._drawercompose._compose_sheet
	await h._save("work_strip_hunt_sheet")
	h._assert_hud("the hunt sheet mounts ONE work strip", ForageFx.find_strip(sheet) != null)

## A WORKED source's sheet: the same strip, the chip FILLING to the build's progress, and the footer's
## `Show on map` link at the left of `Done` / `Stop working here`.
func _worked_sheet_strip() -> void:
	var worked_band := BandFx.cultivating_forage_band_fixture()
	# The patch's build is worked by its own site's crew (`builders_staffed`), so the strip's hover is
	# `N building (up to M), done in ≈T`.
	h._hud._band_labor._player_band = worked_band
	h._hud._band_labor._player_bands = [worked_band]
	var tile := BaseFx.food_tile_fixture()
	tile["patch_builders_cap"] = SITE_BUILDERS_CAP
	h._hud._compose.reset_forage_source()
	BandFx.staff_builders(h._hud._band_labor, SITE_BUILDERS)
	h._show_tile(tile)
	h._compose_forage(tile)
	await h._settle()
	var sheet = h._hud._drawercompose._compose_sheet
	await h._save("work_strip_worked_sheet")
	h._assert_hud("a worked source's sheet mounts the strip with the chip FILLING (got `%s`)"
			% ForageFx.ladder_kind(sheet),
		ForageFx.ladder_kind(sheet) in [WorkStrip.LADDER_BUILDING, WorkStrip.LADDER_STALLED])
	var chip_tip := ForageFx.strip_chip_tip(sheet)
	h._assert_hud("…and the chip's hover carries the site's builders and the sim's turn estimate (got \"%s\")" % chip_tip,
		chip_tip.contains(HudWorkVocab.BUILD_CREW_STAFFED_FORMAT % [SITE_BUILDERS, SITE_BUILDERS_CAP])
			and chip_tip.contains(HudWorkVocab.BUILD_CREW_DONE_FORMAT.split("%s")[1]))
	var map_link := _find_meta(sheet, HudComposeVocab.SHOW_ON_MAP_META) as Button
	h._assert_hud("…and its footer shows `Show on map` as the map picture, the words on its hover",
		map_link != null and map_link.icon == HudSprites.for_mark(HudWarnVocab.MARK_MAP) and map_link.icon != null
			and map_link.text == "" and map_link.tooltip_text == HudComposeVocab.SHOW_ON_MAP_LABEL)

## A take row whose hold crew gave hands to a bench order: the strip says so in amber beside the crew figure
## (`LaborAssignment.handsToBench`, the sim's sentence), clipped to one line with the whole sentence on the
## hover; an empty string draws nothing.
func _hands_to_bench_strip() -> void:
	var band := BandFx.cultivating_forage_band_fixture()
	var tile := BaseFx.food_tile_fixture()
	tile["patch_builders_cap"] = SITE_BUILDERS_CAP
	h._hud._band_labor._player_band = band
	h._hud._band_labor._player_bands = [band]
	BandFx.staff_builders(h._hud._band_labor, SITE_BUILDERS)
	for sentence in [HANDS_TO_BENCH_ONE, HANDS_TO_BENCH_TWO]:
		(band["labor_assignments"][0] as Dictionary)[HudWorkVocab.ROW_HANDS_TO_BENCH_KEY] = sentence
		h._hud._band_labor._player_band = band
		h._hud._compose.reset_forage_source()
		h._show_tile(tile)
		h._compose_forage(tile)
		await h._settle()
		var sheet = h._hud._drawercompose._compose_sheet
		await h._save("work_strip_hands_to_bench_%s" % ("two" if sentence == HANDS_TO_BENCH_TWO else "one"))
		var label := _find_meta(sheet, HudWorkVocab.WORK_STRIP_HANDS_META)
		h._assert_hud("the strip draws the sim's sentence `%s`, amber, on its own line under the strip, full text on hover" % sentence,
			label is Label and (label as Label).text == sentence and (label as Label).tooltip_text == sentence
				and (label as Label).get_theme_color("font_color") == HudStyle.WARN
				and (label as Label).clip_text)
	(band["labor_assignments"][0] as Dictionary)[HudWorkVocab.ROW_HANDS_TO_BENCH_KEY] = ""
	h._hud._band_labor._player_band = band
	h._hud._compose.reset_forage_source()
	h._show_tile(tile)
	h._compose_forage(tile)
	await h._settle()
	h._assert_hud("an empty sentence draws no label (no layout gap)",
		_find_meta(h._hud._drawercompose._compose_sheet, HudWorkVocab.WORK_STRIP_HANDS_META) == null)

## The sheet's `Crew` label and words, and the tile card's land row, for ONE harvester + FOUR builders.
func _site_crew_states() -> void:
	var band := BandFx.cultivating_forage_band_fixture()
	var row: Dictionary = band["labor_assignments"][0]
	row["workers"] = SITE_CREW_HANDS
	row["keepers_staffed"] = SITE_CREW_HANDS
	row["kitted_staffed"] = 0
	row["bare_staffed"] = 0
	h._hud._band_labor._player_band = band
	h._hud._band_labor._player_bands = [band]
	var tile := BaseFx.food_tile_fixture()
	tile["patch_builders_cap"] = SITE_BUILDERS_CAP
	h._hud._compose.reset_forage_source()
	BandFx.staff_builders(h._hud._band_labor, SITE_CREW_BUILDERS)
	h._show_tile(tile)
	h._compose_forage(tile)
	await h._settle()
	var sheet = h._hud._drawercompose._compose_sheet
	await h._save("work_strip_site_crew_sheet")
	var label := _find_meta(sheet, HudWidgets.CREW_ROW_LABEL_META)
	h._assert_hud("the sheet's crew label reads `Crew`, not the noun (got `%s`)" % [
			(label as Label).text if label is Label else "<none>"],
		label is Label and (label as Label).text.to_lower() == HudWorkVocab.SITE_CREW_LABEL.to_lower())
	h._assert_hud("…while the meta still names the noun the sheet resolved (got `%s`)" % Readout.crew_row_label(sheet),
		Readout.crew_row_label(sheet) == HudComposeVocab.HARVEST_CREW_LABEL.to_upper())
	var words := _find_meta(sheet, HudWorkVocab.SITE_CREW_WORDS_META)
	h._assert_hud("…with the split in words beside the number (got `%s`)" % [
			(words as Label).text if words is Label else "<none>"],
		words is Label and (words as Label).text == SITE_CREW_WORDS)
	h._assert_hud("…and the strip's number is everyone on the site (want %d, got %s)"
			% [SITE_CREW_HANDS + SITE_CREW_BUILDERS, str(ForageFx.strip_model(sheet).get(WorkStrip.M_CREW))],
		int(ForageFx.strip_model(sheet).get(WorkStrip.M_CREW, -1)) == SITE_CREW_HANDS + SITE_CREW_BUILDERS)
	h._hud._drawercompose.close_compose_sheet()
	h._show_tile(tile)
	await h._settle()
	await h._save("work_strip_site_crew_tile_card")
	var land_row := h._hud.subject_list.get_child(0) as Button if h._hud.subject_list != null \
		and h._hud.subject_list.get_child_count() > 0 else null
	tile = ForageFx.floorify(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)
	var meta: String = h._hud._selectioncard._land_row_meta(tile)
	h._assert_hud("the tile card's land row counts everyone on the site (want %d, got `%s`)"
			% [SITE_CREW_HANDS + SITE_CREW_BUILDERS, meta],
		meta == str(SITE_CREW_HANDS + SITE_CREW_BUILDERS))
	h._assert_hud("…and its hover is the split (got `%s`)" % [land_row.tooltip_text if land_row != null else "<none>"],
		land_row != null and land_row.tooltip_text == SITE_CREW_WORDS)

## A FAR WORK-PARTY forage row (its harvester is out on the road, walk 10) with four builders on the patch:
## the land row AND the Foraging line both read the whole crew, the card's two counts never disagreeing.
const FAR_PARTY_WALK_TILES := 10
const FAR_PARTY_ON_THE_ROAD := 1

func _far_party_foraging_line() -> void:
	var band := BandFx.cultivating_forage_band_fixture()
	var row: Dictionary = band["labor_assignments"][0]
	row["workers"] = SITE_CREW_HANDS
	row["keepers_staffed"] = SITE_CREW_HANDS
	row["kitted_staffed"] = 0
	row["bare_staffed"] = 0
	row["party_x"] = int(row["target_x"])
	row["party_y"] = int(row["target_y"])
	row["party_workers"] = SITE_CREW_HANDS
	row["hunters_on_the_road"] = FAR_PARTY_ON_THE_ROAD
	row["walk_tiles"] = FAR_PARTY_WALK_TILES
	h._hud._band_labor._player_band = band
	h._hud._band_labor._player_bands = [band]
	var tile := BaseFx.food_tile_fixture()
	h._hud._compose.reset_forage_source()
	BandFx.staff_builders(h._hud._band_labor, SITE_CREW_BUILDERS)
	h._show_tile(tile)
	await h._settle()
	await h._save("work_strip_far_party_tile_card")
	var count := DoorQ.mark_text(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("a FAR party row's Foraging line shows the site's whole crew (want %d, got `%s`)"
			% [SITE_CREW_HANDS + SITE_CREW_BUILDERS, count],
		count == str(SITE_CREW_HANDS + SITE_CREW_BUILDERS))
	# ...and where the row is NOT a door (no band to open the sheet for), the builders are still a crew.
	h._hud._band_labor._player_band = {}
	h._hud._band_labor._player_bands = []
	h._show_tile(tile)
	await h._settle()
	var door_less := DoorQ.mark_text(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("a Foraging line that is not a door still states the builders (want %d, got `%s`)"
			% [SITE_CREW_BUILDERS, door_less],
		door_less == str(SITE_CREW_BUILDERS))

## A CARD FIRST RENDERED BEFORE THE BANDS AND PATCHES ARRIVE must read the whole crew once they land, with no
## other re-render: the Foraging door's count and the land row come from one reading (`forage_site_crew`)
## and `Hud.update_band_alerts` / `update_forage_patches` refresh it in place.
func _late_data_foraging_count() -> void:
	h._hud.update_band_alerts([])
	h._hud.update_forage_patches([])
	h._hud._band_labor._player_band = {}
	h._hud._band_labor._player_bands = []
	CrewFx.staffed = CrewFx.UNSET
	var tile := BaseFx.food_tile_fixture()
	h._hud._compose.reset_forage_source()
	h._show_tile(tile)
	await h._settle()
	var before := DoorQ.mark_text(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("a card rendered before any band or patch data states no crew (got `%s`)" % before,
		before == "")
	var band := BandFx.cultivating_forage_band_fixture()
	var row: Dictionary = band["labor_assignments"][0]
	row["workers"] = SITE_CREW_HANDS
	row["keepers_staffed"] = SITE_CREW_HANDS
	row["kitted_staffed"] = 0
	row["bare_staffed"] = 0
	h._hud.update_forage_patches([{"x": int(tile["x"]), "y": int(tile["y"]),
		"builders_staffed": SITE_CREW_BUILDERS, "builders_kitted": SITE_CREW_BUILDERS,
		"builders_cap": SITE_CREW_BUILDERS}])
	h._hud.update_band_alerts([band])
	await h._settle()
	await h._save("work_strip_late_data_tile_card")
	var after := DoorQ.mark_text(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("...and once they land the Foraging count reads the whole crew with NO other re-render (want %d, got `%s`)"
			% [SITE_CREW_HANDS + SITE_CREW_BUILDERS, after],
		after == str(SITE_CREW_HANDS + SITE_CREW_BUILDERS))
	var forage_hover := String(h._hud._drawer._land_ctx.row_tooltips.get(HudFloraVocab.FORAGING_KEY, ""))
	h._assert_hud("...and the Foraging hover carries the fresh split, refreshed with the count (got `%s`)" % forage_hover,
		forage_hover.contains(SITE_CREW_WORDS))
	var land_texts: Array[String] = []
	for node in h._hud.subject_list.get_child(0).find_children("*", "Label", true, false):
		land_texts.append((node as Label).text)
	h._assert_hud("...and the land row, refreshed by the same hook, agrees (got %s)" % str(land_texts),
		land_texts.has(str(SITE_CREW_HANDS + SITE_CREW_BUILDERS)))

## A herd's roster row counts the hunters PLUS the builders on its pen/taming, and says the split on hover.
func _herd_site_crew_claims() -> void:
	var herd := {"id": "site_crew_herd", "huntable": true, "builders_staffed": SITE_CREW_BUILDERS}
	var card = h._hud._selectioncard
	h._assert_hud("a herd row with no hunters and %d builders counts the builders (got `%s`)"
			% [SITE_CREW_BUILDERS, card._herd_row_meta(herd)],
		card._herd_row_meta(herd) == str(SITE_CREW_BUILDERS))
	h._assert_hud("...and its hover says so (got `%s`)" % card._herd_site_words(herd),
		card._herd_site_words(herd) == "%d building" % SITE_CREW_BUILDERS)

## The ladder chip's press target on a sheet's strip, or `null`.
func _ladder_button(sheet: Node) -> Button:
	var strip := ForageFx.find_strip(sheet)
	if strip == null:
		return null
	var chip := _find_meta(strip, HudWorkVocab.WORK_STRIP_LADDER_META)
	if chip == null:
		return null
	for child in chip.get_children():
		if child is Button:
			return child as Button
	return null

func _find_meta(node: Node, meta: StringName) -> Node:
	if node.has_meta(meta):
		return node
	for child in node.get_children():
		var found := _find_meta(child, meta)
		if found != null:
			return found
	return null

## **THE MARK COLUMN IS NEVER CLIPPED** -- the crew count sits in the table's last column, so a table wider than its
## label (a scrollbar narrowing a long card, a hinting error at a fullscreen stretch scale) clips exactly the count.
## The card is a Foraging row with 1 harvester + 10 builders under two deposit rows with long values, rendered (a) in a
## drawer capped short so it scrolls (label 302 wide, content measured 312 before the post-render correction) and (b) at
## canvas-stretch scales above 1. Each asserts the label's laid-out content fits and the count is in the parsed text.
const CLIP_DRAWER_CAP_HEIGHT := 60.0
const CLIP_STRETCH_BASES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(960, 540)]
const CLIP_BUILDERS := 10
const CLIP_WIDTH_SLACK := 0.5
const CLIP_CAP_PASSES := 3

func _clip_card() -> Dictionary:
	var workings = load("res://tools/ui_preview/chapters/workings.gd").new()
	workings.h = h
	var tile := BaseFx.food_tile_fixture()
	var wood: Dictionary = workings._unopened_wood()
	var stone: Dictionary = workings._unopened_stone()
	for deposit in [wood, stone]:
		deposit["tile_x"] = int(tile["x"])
		deposit["tile_y"] = int(tile["y"])
	tile["deposits"] = [wood, stone]
	var band := BandFx.cultivating_forage_band_fixture()
	var row: Dictionary = band["labor_assignments"][0]
	row["workers"] = 1
	row["keepers_staffed"] = 1
	row["kitted_staffed"] = 0
	row["bare_staffed"] = 0
	h._hud.update_forage_patches([{"x": int(tile["x"]), "y": int(tile["y"]),
		"builders_staffed": CLIP_BUILDERS, "builders_kitted": CLIP_BUILDERS, "builders_cap": CLIP_BUILDERS}])
	h._hud.update_band_alerts([band])
	h._hud.update_deposits([wood, stone])
	return tile

func _assert_mark_column(tag: String) -> void:
	var detail: RichTextLabel = h._hud.tile_detail
	var want := str(1 + CLIP_BUILDERS)
	var forage_line := ""
	for line in detail.get_parsed_text().split("\n"):
		if line.contains("Foraging"):
			forage_line = line
	h._assert_hud("%s: the table fits its label (content %s <= %s)" % [tag, str(detail.get_content_width()), str(detail.size.x)],
		float(detail.get_content_width()) <= detail.size.x + CLIP_WIDTH_SLACK)
	# The count is drawn INSIDE the door's pill, so the rendered text carries none beside it.
	h._assert_hud("%s: the Foraging count %s is inside the pill and not beside it (got `%s`)" % [tag, want, forage_line],
		str(DoorQ.mark_state(h._hud, HudFloraVocab.FORAGING_KEY).get("count", 0)) == want
			and not forage_line.replace("\u00a0", " ").strip_edges().ends_with(want))

func _mark_column_never_clipped() -> void:
	h._hud._compose.reset_forage_source()
	var tile := _clip_card()
	h._show_tile(tile)
	await h._settle()
	var scroll: ScrollContainer = h._hud._drawer._subject_scroll
	# Let the drawer's own height fit land first: it runs a frame behind the render and would overwrite the cap.
	await h._settle()
	# The inline re-check lands a frame or two later and re-fits the drawer, so the cap is re-applied until it holds.
	for _pass in range(CLIP_CAP_PASSES):
		scroll.custom_minimum_size.y = CLIP_DRAWER_CAP_HEIGHT
		await h._settle()
	await h._settle()
	h._assert_hud("the clip case really scrolls (vbar %s, label %s wide)" % [str(scroll.get_v_scroll_bar().visible), str(h._hud.tile_detail.size.x)],
		scroll.get_v_scroll_bar().visible)
	_assert_mark_column("scrolling drawer")
	scroll.custom_minimum_size.y = 0.0
	await h._settle()
	var window: Window = h._hud.get_window()
	var base: Vector2i = window.content_scale_size
	for stretch_base in CLIP_STRETCH_BASES:
		window.content_scale_size = stretch_base
		await h._settle()
		h._show_tile(tile)
		await h._settle()
		await h._settle()
		var stretch: float = h._hud.tile_detail.get_viewport().get_final_transform().get_scale().x
		h._assert_hud("stretch %s reads a scale above 1 (%s)" % [str(stretch_base), str(stretch)], stretch > 1.0)
		h._assert_hud("...and the fill scale the card measures with is that scale (%s)" % str(h._hud._drawer._land_ctx.fill_scale),
			absf(h._hud._drawer._land_ctx.fill_scale - stretch) < 0.01)
		_assert_mark_column("stretch %s" % str(stretch_base))
		await h._save("work_strip_mark_column_%d" % stretch_base.x)
	window.content_scale_size = base
	h._hud.update_deposits([])
	h._hud.update_forage_patches([])
	await h._settle()

## THE DOOR CHIP FITS AT REAL DOCK WIDTHS (the three-column table, no inline fallback). The card the player reported:
## Wood / Stone deposit doors and a crewed Foraging door, rendered with the left dock at each (width, canvas base) of
## `CHIP_COMBOS` -- the reported ~420px card among them -- asserting the column shape holds and fits its label. The
## last combo is narrow enough that the shape may legitimately fall back; it must still fit.
const CHIP_COMBOS: Array = [[460.0, Vector2i(0, 0)], [380.0, Vector2i(0, 0)], [460.0, Vector2i(1280, 720)],
	[380.0, Vector2i(1280, 720)], [420.0, Vector2i(960, 540)], [330.0, Vector2i(960, 540)]]
## A label narrower than this may legitimately fall back to the inline shape: the fixture's long raw deposit values
## (`extraction:gathering`) alone need more room than that.
const CHIP_COLUMN_MIN_LABEL := 360.0
## The most the mark column may end short of the label's right edge (the scratch measure leaves 3-4px).
const CHIP_FLUSH_SLACK := 6.0

func _door_chip_widths() -> void:
	h._hud._compose.reset_forage_source()
	var dock: Control = h._hud.left_dock_region
	var base_width: float = dock.custom_minimum_size.x
	var tile := _clip_card()
	var window: Window = h._hud.get_window()
	var base_scale: Vector2i = window.content_scale_size
	var drawer = h._hud._drawer
	for index in range(CHIP_COMBOS.size()):
		var width: float = CHIP_COMBOS[index][0]
		var scale_base: Vector2i = CHIP_COMBOS[index][1]
		window.content_scale_size = base_scale if scale_base == Vector2i.ZERO else scale_base
		await h._settle()
		dock.custom_minimum_size.x = width
		h._show_tile(tile)
		await h._settle()
		await h._settle()
		var detail: RichTextLabel = h._hud.tile_detail
		var tag := "chip card, dock %s at scale %s (label %s, content %s)" % [str(width),
			str(drawer._land_ctx.fill_scale), str(detail.size.x), str(detail.get_content_width())]
		if detail.size.x >= CHIP_COLUMN_MIN_LABEL:
			h._assert_hud("%s: the table fits its label" % tag,
				float(detail.get_content_width()) <= detail.size.x + CLIP_WIDTH_SLACK)
			h._assert_hud("%s: the column shape holds (no inline fallback)" % tag, not drawer._marks_inline)
			h._assert_hud("%s: the pills end flush with the label (%s px short, at most %s)" % [tag,
					str(detail.size.x - float(detail.get_content_width())), str(CHIP_FLUSH_SLACK)],
				detail.size.x - float(detail.get_content_width()) <= CHIP_FLUSH_SLACK)
		await h._save("door_chip_%d_%d" % [int(width), index])
	window.content_scale_size = base_scale
	# The inline fallback, forced: a no-break space sits between the value and the mark, and the mark still ends in its pill.
	dock.custom_minimum_size.x = CHIP_COMBOS[0][0]
	h._show_tile(tile)
	await h._settle()
	await h._settle()
	drawer._marks_inline = true
	drawer._marks_inline_width = h._hud.tile_detail.size.x
	drawer._apply_land_markup()
	await h._settle()
	var markup: String = h._hud.tile_detail.text
	var marks := markup.count(DoorChipArt.PATH_PREFIX)
	var gap: String = HudDisclosureVocab.DOOR_MARK_INLINE_GAP
	var spaced := markup.count(gap + "[img=") + markup.count(gap + "[color=")
	h._assert_hud("inline fallback: every mark is preceded by a no-break gap, never flush against its value (%d gaps, %d pills)" % [spaced, marks],
		marks > 0 and spaced >= marks)
	h._assert_hud("inline fallback: the door still ends in its pill",
		markup.contains(DoorChipArt.PATH_PREFIX))
	await h._save("door_chip_inline")
	drawer._marks_inline = false
	drawer._apply_land_markup()
	dock.custom_minimum_size.x = base_width
	h._hud.update_deposits([])
	h._hud.update_forage_patches([])
	await h._settle()

## THE REPORTED CARD (tile 38,16): a 12-cell Height meter, Stone / Wood doors, Sacred site and the 12-pip `From` split
## bar (both readouts, no pill), a crewed Foraging door with its plants, and Grazing. The meters are the widest VALUES on
## the card and carry no mark, so they must not decide where the pills go: the column layout has to hold at the reported
## ~450px card and the 420 / 460 widths around it.
const USER_CARD_DOCKS: Array[float] = [500.0, 470.0, 460.0, 440.0]
const USER_HEIGHT_VALUE := 6
const USER_STONE_STOCK := 25.0
const USER_WOOD_STOCK := 100.0
const USER_BELIEF_WEIGHT := 0.3
const USER_BELIEF_DEAD := 8.0
const USER_BELIEF_GATHERINGS := 3.0
const USER_BELIEF_MONUMENT := 1.0

## The SECOND reported card (tile 44,25): the first card's doors plus a trail road (its loss sentence rides the row's hover),
## a river's two sides, and a Height whose number and bar share one line beside a wide `Sacred site` key.
## The docks the road card is judged at: the four the card was reported at, then narrower ones where the Height bar has to shrink.
const USER_ROAD_DOCKS: Array[float] = [500.0, 470.0, 460.0, 440.0, 400.0, 380.0, 360.0, 340.0, 320.0]
const USER_ROAD_HOVER_DOCK := 440.0
## Where along the key column the cursor probe walks (inside every door row's key cell) and how finely.
const CURSOR_PROBE_X := 10.0
const CURSOR_PROBE_STEP := 2.0
## The door rows on the road card (Stone, Wood, Road, Foraging).
const USER_ROAD_DOORS := 4
const USER_ROAD_TILE := Vector2i(44, 25)
const USER_HEIGHT_VALUE_ROAD := 7
const USER_ROAD_LOSS_SENTENCE := "less loss"

func _user_card(with_road: bool = false) -> Dictionary:
	var workings = load("res://tools/ui_preview/chapters/workings.gd").new()
	workings.h = h
	h._hud.update_deposit_rungs(workings._deposit_catalog())
	var tile := BaseFx.food_tile_fixture()
	tile["relative_height"] = USER_HEIGHT_VALUE
	tile["belief"] = 3.0
	tile["belief_weight"] = USER_BELIEF_WEIGHT
	tile["belief_from_deaths"] = USER_BELIEF_DEAD
	tile["belief_from_gatherings"] = USER_BELIEF_GATHERINGS
	tile["belief_from_monument"] = USER_BELIEF_MONUMENT
	var wood: Dictionary = workings._unopened_wood()
	var stone: Dictionary = workings._unopened_stone()
	wood["stock"] = USER_WOOD_STOCK
	stone["stock"] = USER_STONE_STOCK
	for deposit in [wood, stone]:
		deposit["tile_x"] = int(tile["x"])
		deposit["tile_y"] = int(tile["y"])
	tile["deposits"] = [stone, wood]
	if with_road:
		var land = load("res://tools/ui_preview/chapters/land_readouts.gd").new()
		land.h = h
		tile["x"] = USER_ROAD_TILE.x
		tile["y"] = USER_ROAD_TILE.y
		tile["relative_height"] = USER_HEIGHT_VALUE_ROAD
		tile["river_edges"] = land.RIVER_MASK_TWO_CLASS
		var road: Dictionary = land._road_fixture(HudRouteVocab.RUNG_KEY_TRAIL, land.ROAD_METER_COMPLETE,
			0.0, 0.0, 0, land.ROAD_GRACE_TRAIL, true, land.ROAD_FRICTION_TRAIL, land.ROAD_LINK_TRAIL)
		road["tile_x"] = USER_ROAD_TILE.x
		road["tile_y"] = USER_ROAD_TILE.y
		CrewFx.stamp(road, SourceForecast.BARE_SOURCE_PREFIX)
		tile["roads"] = [road]
		for deposit in [stone, wood]:
			deposit["tile_x"] = USER_ROAD_TILE.x
			deposit["tile_y"] = USER_ROAD_TILE.y
	var band := BandFx.cultivating_forage_band_fixture()
	var row: Dictionary = band["labor_assignments"][0]
	row["workers"] = 1
	row["keepers_staffed"] = 1
	row["kitted_staffed"] = 0
	row["bare_staffed"] = 0
	h._hud.update_band_alerts([band])
	h._hud.update_deposits([stone, wood])
	return tile

func _user_card_columns(with_road: bool = false) -> void:
	h._hud._compose.reset_forage_source()
	var dock: Control = h._hud.left_dock_region
	var base_width: float = dock.custom_minimum_size.x
	var tile := _user_card(with_road)
	var drawer = h._hud._drawer
	var card_name := "road_card" if with_road else "reported card"
	if not with_road:
		_user_card_order_claims(tile)
	for width in (USER_ROAD_DOCKS if with_road else USER_CARD_DOCKS):
		dock.custom_minimum_size.x = width
		h._show_tile(tile)
		await h._settle()
		await h._settle()
		var detail: RichTextLabel = h._hud.tile_detail
		var tag := card_name + " at dock %s (label %s, content %s)" % [str(width), str(detail.size.x), str(detail.get_content_width())]
		h._assert_hud("%s: the column shape holds (no inline fallback)" % tag, not drawer._marks_inline)
		h._assert_hud("%s: the card fits its label" % tag, float(detail.get_content_width()) <= detail.size.x + CLIP_WIDTH_SLACK)
		var groups := _table_groups(_tables_cells(String(detail.text)))
		var run_tables: Array[Dictionary] = groups[0]
		var key_widths: Array[float] = []
		var mark_widths: Array[float] = []
		var flush := true
		for cells in run_tables:
			key_widths.append(drawer._measure_run(_column_markup(cells, 0)))
			if String(cells["markup"]).contains(DoorChipArt.PATH_PREFIX):
				mark_widths.append(drawer._measure_run(_column_markup(cells, 2)))
				# Flush is against the width the card was laid out for: a scrollbar the drawer grows takes 8px of the label.
				if drawer._laid_out_width - drawer._measure_run(String(cells["markup"])) > CHIP_FLUSH_SLACK:
					flush = false
		h._assert_hud("%s: every table of the first run has one key column width, so keys and values share one x (%s)" % [tag, str(key_widths)],
			_all_within(key_widths, USER_COLUMN_SLACK))
		h._assert_hud("%s: every pill sits in one column of one width (%s)" % [tag, str(mark_widths)],
			not mark_widths.is_empty() and _all_within(mark_widths, USER_COLUMN_SLACK))
		h._assert_hud("%s: the pill table ends flush with the width it was laid out for (%s)" % [tag, str(drawer._laid_out_width)], flush)
		if with_road:
			_road_card_claims(tag, detail, drawer)
			_mark_texture_claims(tag, HudRouteVocab.ROAD_ROW)
			_mark_texture_claims(tag + " (crewed)", HudFloraVocab.FORAGING_KEY)
			if width == USER_ROAD_HOVER_DOCK:
				_font_atlas_claims(tag)
		await h._save(("user_road_card_%d" if with_road else "user_card_%d") % int(width))
		if with_road and width == USER_ROAD_HOVER_DOCK:
			await _door_hover_claims(tag, detail)
			await _height_fill_claims(tag, tile, detail)
	dock.custom_minimum_size.x = base_width
	h._hud.update_deposits([])
	h._hud.update_forage_patches([])
	await h._settle()

const USER_COLUMN_SLACK := 1.0

func _all_within(values: Array[float], slack: float) -> bool:
	for value in values:
		if absf(value - values[0]) > slack:
			return false
	return true

## Every `[table=N]` of the card's markup as `{columns, cells, markup}`: the cells of each in order, split on the cell tags
## (cells never nest, and a url inside one carries no `[cell`).
func _tables_cells(markup: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := markup.find("[table=")
	while at >= 0:
		var end := markup.find("[/table]", at) + "[/table]".length()
		var body := markup.substr(at, end - at)
		var columns := int(body.substr("[table=".length(), 1))
		var cells: Array[String] = []
		var cell := body.find("[cell")
		while cell >= 0:
			var cell_end := body.find("[/cell]", cell) + "[/cell]".length()
			cells.append(body.substr(cell, cell_end - cell))
			cell = body.find("[cell", cell_end)
		out.append({"columns": columns, "cells": cells, "markup": body, "start": at, "end": end})
		at = markup.find("[table=", end)
	return out

## One column of a table as a one-column table of its own, to read that column's width.
func _column_markup(table: Dictionary, column: int) -> String:
	var columns := int(table["columns"])
	var out := "[table=1]"
	var cells: Array = table["cells"]
	for i in range(column, cells.size(), columns):
		out += String(cells[i])
	return out + "[/table]"

## The tables of the card grouped into RUNS: tables with only a line break between them are pieces of one run (a meter bar
## lifted out of the pill table), and a run is what shares one key column.
func _table_groups(tables: Array[Dictionary]) -> Array:
	var groups: Array = []
	var current: Array[Dictionary] = []
	var previous_end := -1
	for table in tables:
		var start: int = table["start"]
		if previous_end >= 0 and start - previous_end > 1:
			groups.append(current)
			current = []
		current.append(table)
		previous_end = int(table["end"])
	if not current.is_empty():
		groups.append(current)
	return groups

## The reported card's ROW ORDER: every door row first and contiguous, Foraging the last door with its plant lines,
## Grazing directly under those, then the dashed rule and the land facts (Height, Sacred site), and no From row.
func _user_card_order_claims(tile: Dictionary) -> void:
	var ctx := DetailFormat.Context.new()
	var lines: Array = h._hud._drawer._tile_terrain_lines(tile, ctx)
	var doors: Array = ctx.door_metas.keys()
	doors.sort()
	var contiguous := not doors.is_empty()
	for i in range(doors.size()):
		contiguous = contiguous and int(doors[i]) == i
	h._assert_hud("reported card: the door rows are contiguous and first (%s)" % str(doors), contiguous)
	var foraging := _row_at(lines, HudFloraVocab.FORAGING_KEY)
	var grazing := _row_at(lines, HudFloraVocab.GRAZING_KEY)
	var rule := lines.find(DetailFormat.BREAKDOWN_DIVIDER_LINE)
	h._assert_hud("reported card: Foraging is the last door", int(doors[doors.size() - 1]) == foraging)
	# Between Foraging and Grazing: its plant lines and plant rung rows, never a door, the rule, or a land fact.
	var only_children := grazing > foraging and rule == grazing + 1
	for i in range(foraging + 1, grazing):
		var line := String(lines[i])
		only_children = only_children and not ctx.door_metas.has(i) and line != DetailFormat.BREAKDOWN_DIVIDER_LINE \
			and not line.begins_with(HudFloraVocab.FLORA_CROP_ROW + DetailFormat.DETAIL_KV_SEPARATOR)
	h._assert_hud("reported card: Grazing sits under Foraging's plants and rungs, and the rule follows it (%s)" % str(lines), only_children)
	h._assert_hud("reported card: Height and Sacred site are the land facts under the rule, and there is no From row",
		_row_at(lines, "Height") > rule and _row_at(lines, DetailFormat.SACRED_GROUND_ROW) > rule
			and _row_at(lines, "From") < 0)

func _row_at(lines: Array, key: String) -> int:
	for i in range(lines.size()):
		if String(lines[i]).begins_with(key + DetailFormat.DETAIL_KV_SEPARATOR):
			return i
	return -1


## The reported road card's own claims, made at every dock: the Road row is the rung word alone (its payoff is the hover,
## not a second line), the Height number and bar are one line, the door mark is bare ink (no outline, no fill) with a figure at
## least the text's cap height and a count in a smaller font, and the two bars match.
func _road_card_claims(tag: String, detail: RichTextLabel, drawer) -> void:
	var text := detail.get_parsed_text()
	var hover: String = DoorQ.hover_text(h._hud, HudRouteVocab.ROAD_ROW)
	h._assert_hud("%s: the Road row carries no second line, and its hover opens with the sight clause, never a loss sentence (%s)" % [tag, hover.split("\n")[0]],
		not text.contains(USER_ROAD_LOSS_SENTENCE) and not hover.contains(USER_ROAD_LOSS_SENTENCE)
			and hover.begins_with(HudRouteVocab.ROAD_BONUS_SIGHT))
	var rows := _height_table_rows(String(detail.text))
	var one_line := rows.size() >= 2 and _row_height_of(detail, rows[0]) == _row_height_of(detail, rows[1])
	h._assert_hud("%s: the Height number and its bar are ONE line, as tall as the single-line River row under it (%s)" % [tag,
		str(_row_height_of(detail, rows[0])) if rows.size() >= 2 else "no rows"], one_line)
	var state := DoorQ.mark_state(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("%s: the Foraging crew count is inside its mark and nothing sits beside it" % tag,
		int(state.get("count", 0)) > 0 and DoorQ.mark_beside_text(h._hud, HudFloraVocab.FORAGING_KEY).strip_edges() == "")
	var font := detail.get_theme_font("normal_font")
	var row_size := detail.get_theme_font_size("normal_font_size")
	h._assert_hud("%s: the crew count is drawn in a SMALLER font than the row's (%s < %d)" % [tag, str(state.get("count_font_size", 0)), row_size],
		int(state.get("count_font_size", 0)) > 0 and int(state.get("count_font_size", 0)) < row_size)
	h._assert_hud("%s: the worker figure (%d px) is at least the text's cap height (%s px)" % [tag, DoorChipArt.FIGURE_PX, str(_cap_height(font, row_size))],
		float(DoorChipArt.FIGURE_PX) >= _cap_height(font, row_size))
	_bar_claims(tag, String(detail.text), drawer)

## The mark's texture has no outline and no fill: its outer rows and columns are fully clear, and so is the gap between the
## figure and the chevron of an uncrewed mark.
func _mark_texture_claims(tag: String, key: String) -> void:
	var path := DoorQ.mark_pill_path(h._hud, key)
	var texture := load(path) as Texture2D
	var img := texture.get_image() if texture != null else null
	var bare := img != null
	if bare:
		for x in range(img.get_width()):
			bare = bare and img.get_pixel(x, 0).a == 0.0 and img.get_pixel(x, img.get_height() - 1).a == 0.0
		for y in range(img.get_height()):
			bare = bare and img.get_pixel(0, y).a == 0.0
		var gap_x := (DoorChipArt.FIGURE_LEFT_PX + DoorChipArt.FIGURE_PX + DoorChipArt.COUNT_GAP_PX / 2) * DoorChipArt.SUPERSAMPLE
		bare = bare and img.get_pixel(gap_x, 0).a == 0.0
	h._assert_hud("%s: the mark texture has no outline or fill (%s)" % [tag, path], bare)

## The glyph height of a capital `H` at `size`: the cap height the figure is judged against.
func _cap_height(font: Font, size: int) -> float:
	var server := TextServerManager.get_primary_interface()
	var rid: RID = font.get_rids()[0]
	var dims := Vector2i(size, 0)
	var glyph := server.font_get_glyph_index(rid, size, "H".unicode_at(0), 0)
	server.font_render_glyph(rid, dims, glyph)
	return server.font_get_glyph_uv_rect(rid, dims, glyph).size.y

## Height and Sacred site are ONE drawn bar each (no pip glyphs), text AFTER the bar, one length, one start x, tall enough
## against the cap height, and filled in proportion to their value.
func _bar_claims(tag: String, markup: String, drawer) -> void:
	var states: Array[Dictionary] = []
	var paths: Array[String] = []
	var starts: Array[float] = []
	var text_after := true
	var no_pips := true
	for key in ["Height", DetailFormat.SACRED_GROUND_ROW]:
		var value := _value_cell(markup, key)
		var at := value.find(MeterBarArt.PATH_PREFIX)
		var path := value.substr(at, value.find(MeterBarArt.PATH_SUFFIX, at) + MeterBarArt.PATH_SUFFIX.length() - at) if at >= 0 else ""
		states.append(MeterBarArt.state_of(path))
		paths.append(path)
		var plain := RegEx.create_from_string("\\[img[^\\]]*\\][^\\[]*\\[/img\\]|\\[[^\\]]*\\]").sub(value, "", true).replace("\u00a0", " ").strip_edges()
		text_after = text_after and at >= 0 and not plain.is_empty() and value.rfind("[/img]") < value.rfind(plain.substr(plain.length() - 1))
		no_pips = no_pips and not value.contains("▰") and not value.contains("▱")
		starts.append(drawer._measure_run(_key_column_of(markup, key)))
	h._assert_hud("%s: Height and Sacred site are drawn bars, with no pip glyphs and the text AFTER the bar" % tag,
		text_after and no_pips and not states[0].is_empty() and not states[1].is_empty())
	var font: Font = h._hud.tile_detail.get_theme_font("normal_font")
	var size: int = h._hud.tile_detail.get_theme_font_size("normal_font_size")
	var bar_height := int(states[0].get("height", 0))
	h._assert_hud("%s: the bar is tall (%d px against a %s px cap height)" % [tag, bar_height, str(_cap_height(font, size))],
		float(bar_height) >= BAR_MIN_CAP_FRACTION * _cap_height(font, size) and bar_height == int(states[1].get("height", -1)))
	h._assert_hud("%s: Height's fill is proportional to its value (%d px of %d)" % [tag, int(states[0].get("filled", -1)), HudDisclosureVocab.METER_BAR_LENGTH_PX],
		int(states[0].get("filled", -1)) == MeterBarArt.fill_px(float(USER_HEIGHT_VALUE_ROAD) / float(HudDisclosureVocab.HEIGHT_VALUE_MAX)))
	var lengths_ok := paths.size() == 2
	for path in paths:
		var texture := load(path) as Texture2D
		lengths_ok = lengths_ok and texture != null and texture.get_width() == HudDisclosureVocab.METER_BAR_LENGTH_PX * MeterBarArt.SUPERSAMPLE
	h._assert_hud("%s: the two bars are drawn at one length (%d px)" % [tag, HudDisclosureVocab.METER_BAR_LENGTH_PX], lengths_ok)
	h._assert_hud("%s: the two bars start at one x (key columns %s)" % [tag, str(starts)], absf(starts[0] - starts[1]) <= USER_COLUMN_SLACK)

## A bar's height is at least this fraction of the row font's cap height.
const BAR_MIN_CAP_FRACTION := 0.55


## The value cell (markup) of the row named `key` in the card, `""` when there is none.
func _value_cell(markup: String, key: String) -> String:
	for table in _tables_cells(markup):
		var cells: Array = table["cells"]
		var columns := int(table["columns"])
		for i in range(0, cells.size(), columns):
			if String(cells[i]).contains(key + "[/color]"):
				return String(cells[i + 1])
	return ""

## The key column of the table that holds `key`, as a one-column table (to read its width).
func _key_column_of(markup: String, key: String) -> String:
	for table in _tables_cells(markup):
		if String(table["markup"]).contains(key + "[/color]"):
			return _column_markup(table, 0)
	return ""

## The first two rows (Height, then the River row, which is a plain one-liner) of the table holding the Height row, each as a
## three-column table of its own. `[]` when the card has no Height row.
func _height_table_rows(markup: String) -> Array[String]:
	var out: Array[String] = []
	for table in _tables_cells(markup):
		if not String(table["markup"]).contains("Height[/color]"):
			continue
		var cells: Array = table["cells"]
		var columns := int(table["columns"])
		for row in range(2):
			var row_markup := "[table=%d]" % columns
			for c in range(columns):
				row_markup += String(cells[row * columns + c])
			out.append(row_markup + "[/table]")
		break
	return out

## How tall `markup` lays out at the card's width and fonts, wrapped as the card wraps it.
func _row_height_of(detail: RichTextLabel, markup: String) -> float:
	var probe := RichTextLabel.new()
	probe.bbcode_enabled = true
	probe.fit_content = true
	probe.scroll_active = false
	probe.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	probe.add_theme_font_override("normal_font", detail.get_theme_font("normal_font"))
	probe.add_theme_font_size_override("normal_font_size", detail.get_theme_font_size("normal_font_size"))
	probe.add_theme_constant_override("table_h_separation", detail.get_theme_constant("table_h_separation"))
	probe.custom_minimum_size.x = detail.size.x
	probe.size.x = detail.size.x
	probe.text = markup
	detail.add_child(probe)
	probe.position = Vector2(-4000.0, 0.0)
	var height := probe.get_content_height()
	probe.queue_free()
	return height

## With the pill gone, the row's own feedback is what says it opens: hovering a door row washes it and turns its mark `SIGNAL`
## (the label's real `meta_hover_started`), and the label's cursor over a door row is the pointing hand.
func _door_hover_claims(tag: String, detail: RichTextLabel) -> void:
	var meta: String = DoorQ.meta_for(h._hud, HudRouteVocab.ROAD_ROW)
	detail.meta_hover_started.emit(meta)
	await h._settle()
	var markup := String(detail.text)
	h._assert_hud("%s: hovering a door row washes the row and lights its mark" % tag,
		markup.contains("[cell bg=#%s]" % HudStyle.DOOR_HOVER_WASH_HEX)
			and String(DoorQ.mark_state(h._hud, HudRouteVocab.ROAD_ROW).get("state", "")) == DoorChipArt.STATE_HOVER)
	detail.meta_hover_ended.emit(meta)
	await h._settle()
	var bands := 0
	var in_band := false
	var y := 0.0
	while y < detail.size.y:
		var hand := detail.get_cursor_shape(Vector2(CURSOR_PROBE_X, y)) == Control.CURSOR_POINTING_HAND
		if hand and not in_band:
			bands += 1
		in_band = hand
		y += CURSOR_PROBE_STEP
	h._assert_hud("%s: the cursor over a door row is the pointing hand (%d bands, at least %d: every door row, and the engine gives ANY meta the hand, so a hover-sentence row such as Sacred site has it too)" % [tag, bands, USER_ROAD_DOORS],
		bands >= USER_ROAD_DOORS)

## Height's fill follows its value: a second value (70) renders a proportionally longer fill than the 7 the card carries.
func _height_fill_claims(tag: String, tile: Dictionary, detail: RichTextLabel) -> void:
	var high := tile.duplicate()
	high["relative_height"] = USER_HEIGHT_VALUE_HIGH
	h._show_tile(high)
	await h._settle()
	var value := _value_cell(String(detail.text), "Height")
	var at := value.find(MeterBarArt.PATH_PREFIX)
	var state := MeterBarArt.state_of(value.substr(at, value.find(MeterBarArt.PATH_SUFFIX, at) + MeterBarArt.PATH_SUFFIX.length() - at)) if at >= 0 else {}
	var want := MeterBarArt.fill_px(float(USER_HEIGHT_VALUE_HIGH) / float(HudDisclosureVocab.HEIGHT_VALUE_MAX))
	h._assert_hud("%s: a second Height value (%d) fills proportionally more (%s px, want %d)" % [tag, USER_HEIGHT_VALUE_HIGH, str(state.get("filled", -1)), want],
		int(state.get("filled", -1)) == want and want > MeterBarArt.fill_px(float(USER_HEIGHT_VALUE_ROAD) / float(HudDisclosureVocab.HEIGHT_VALUE_MAX)))
	h._show_tile(tile)
	await h._settle()

const USER_HEIGHT_VALUE_HIGH := 70

## Building a crewed mark reads the font's atlas and must NOT convert it in place: the image the TextServer returns IS the font
## cache's own atlas, so a convert would corrupt every glyph rasterized into it afterwards (HUD text losing characters).
func _font_atlas_claims(tag: String) -> void:
	var font: Font = h._hud.tile_detail.get_theme_font("normal_font")
	var size: int = h._hud.tile_detail.get_theme_font_size("normal_font_size")
	var server := TextServerManager.get_primary_interface()
	var rid: RID = font.get_rids()[0]
	var dims := Vector2i(DoorChipArt._count_size(size) * DoorChipArt.SUPERSAMPLE, 0)
	var probe := "Q".unicode_at(0)
	var glyph := server.font_get_glyph_index(rid, dims.x, probe, 0)
	server.font_render_glyph(rid, dims, glyph)
	var idx := server.font_get_glyph_texture_idx(rid, dims, glyph)
	var before := server.font_get_texture_image(rid, dims, idx).get_format()
	DoorChipArt.path_for(true, false, false, FONT_ATLAS_PROBE_COUNT, font, size)
	var after_image := server.font_get_texture_image(rid, dims, idx)
	h._assert_hud("%s: building a crewed mark leaves the font atlas format unchanged (%d -> %d)" % [tag, before, after_image.get_format()],
		after_image.get_format() == before)
	var fresh := server.font_get_glyph_index(rid, dims.x, "W".unicode_at(0), 0)
	server.font_render_glyph(rid, dims, fresh)
	var uv: Rect2 = server.font_get_glyph_uv_rect(rid, dims, fresh)
	var atlas := server.font_get_texture_image(rid, dims, server.font_get_glyph_texture_idx(rid, dims, fresh))
	var lit := false
	for gy in range(int(uv.size.y)):
		for gx in range(int(uv.size.x)):
			var c := atlas.get_pixel(int(uv.position.x) + gx, int(uv.position.y) + gy)
			lit = lit or c.r > 0.0 or c.a > 0.0
	h._assert_hud("%s: a glyph rendered after the mark still has coverage" % tag, lit)

const FONT_ATLAS_PROBE_COUNT := 7

const REPAIR_CHIP_FRAME_ORIGIN := Vector2(620.0, 360.0)
const REPAIR_FILLS: Array[float] = [0.05, 0.5, 0.95]
const FIRST_BUILD_PROGRESS := 0.4

## A finished rung that slipped wears the mallet and the WARN fill, a first build keeps its rung's mark and the signal fill; the
## stalled repair's hover says why. The two chips are stacked in one frame.
func _repair_chip() -> void:
	var box := VBoxContainer.new()
	box.position = REPAIR_CHIP_FRAME_ORIGIN
	var kinds := {}
	# A first build, then a repair at three fill levels: the figure must read on every one of them.
	var cases: Array = [[false, FIRST_BUILD_PROGRESS]]
	for fill in REPAIR_FILLS:
		cases.append([true, fill])
	for entry in cases:
		var repair: bool = entry[0]
		var marks := HBoxContainer.new()
		var model := {WorkStrip.M_LADDER_KIND: WorkStrip.LADDER_STALLED, WorkStrip.M_LADDER_GLYPH: "F",
			WorkStrip.M_LADDER_MARK: "cultivate", WorkStrip.M_LADDER_NAME: "",
			WorkStrip.M_LADDER_PROGRESS: float(entry[1]),
			WorkStrip.M_LADDER_TIP: "4 building", WorkStrip.M_LADDER_REPAIR: repair, WorkStrip.M_ROW: {}}
		WorkStrip._add_ladder(marks, model, {})
		box.add_child(marks)
		if not kinds.has(repair):
			kinds[repair] = marks.get_child(0)
	h._hud.add_child(box)
	await h._settle()
	var repaired: Control = kinds[true]
	var first: Control = kinds[false]
	h._assert_hud("repair chip: marked as a repair, a first build is not",
		bool(repaired.get_meta(HudWorkVocab.WORK_STRIP_REPAIR_META)) and not bool(first.get_meta(HudWorkVocab.WORK_STRIP_REPAIR_META)))
	h._assert_hud("repair chip: hover says it fell out of repair, then what a regular build with that crew says",
		repaired.tooltip_text.contains(HudWorkVocab.WORK_ROW_REPAIR_TIP) and repaired.tooltip_text.ends_with(first.tooltip_text))
	h._assert_hud("repair chip: a first build's hover is its own", not first.tooltip_text.contains(HudWorkVocab.WORK_ROW_REPAIR_TIP))
	for marks in box.get_children():
		var chip := marks.get_child(0)
		var face := _find_label(chip)
		if face != null and bool(chip.get_meta(HudWorkVocab.WORK_STRIP_REPAIR_META, false)):
			h._assert_hud("repair chip: the figure is not WARN on WARN (%s)" % face.text,
				not face.get_theme_color("font_color").is_equal_approx(HudStyle.WARN))
	# The tile crew sheet's NAMED chip carries the same hover under its name.
	var named_marks := HBoxContainer.new()
	WorkStrip._add_ladder(named_marks, {WorkStrip.M_LADDER_KIND: WorkStrip.LADDER_STALLED, WorkStrip.M_LADDER_GLYPH: "F",
		WorkStrip.M_LADDER_MARK: "cultivate", WorkStrip.M_LADDER_NAME: "Storehouse", WorkStrip.M_LADDER_PROGRESS: 0.95,
		WorkStrip.M_LADDER_TIP: "4 building", WorkStrip.M_LADDER_REPAIR: true, WorkStrip.M_ROW: {}}, {})
	h._assert_hud("repair chip: the tile crew sheet's named chip says `Fell out of repair` too",
		named_marks.get_child(0).tooltip_text.contains(HudWorkVocab.WORK_ROW_REPAIR_TIP))
	await h._save("work_strip_repair_chip")
	box.queue_free()
	await h._settle()

func _find_label(root: Node) -> Label:
	if root is Label and (root as Label).text.contains("%"):
		return root as Label
	for child in root.get_children():
		var found := _find_label(child)
		if found != null:
			return found
	return null

const FARM_FILL := 0.95
const FARM_BUILDERS_CAP := 2
const FARM_FRAME_NAME := "work_strip_undeclared_farm_card_open"

## **RAY'S CASE, END TO END, BY REAL PRESSES.** A farm at 95%: the chip on the sheet's strip is pressed, the card it opens is read, and a
## row on it is pressed. Undeclared, the card offers the pick and the pick sends ONE build order and no `unqueue`; declared, the same
## rung is the stop and sends one `unqueue` and no build; a repair is declared, so the card offers the stop AND the other rungs.
func _part_built_press_path() -> void:
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._band_labor._player_bands = [h._hud._band_labor.player_band()]
	for case in ["undeclared", "declared", "repair"]:
		var tile := BaseFx.food_tile_fixture()
		tile["patch_cultivation_progress"] = FARM_FILL
		tile["patch_is_queued"] = case != "undeclared"
		tile["patch_builders_cap"] = FARM_BUILDERS_CAP if case != "undeclared" else 0
		tile["patch_is_repair"] = case == "repair"
		RungFx.stamp_patch(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)
		h._hud._compose.reset_forage_source()
		h._show_tile(tile)
		h._compose_forage(tile)
		await h._settle()
		var sheet = h._hud._drawercompose._compose_sheet
		var chip := _ladder_button(sheet)
		h._assert_hud("press path (%s): the sheet's strip shows the farm's chip" % case, chip != null)
		if chip == null:
			continue
		var improvements: Array = []
		var unqueues: Array = []
		var on_build := func(p: Dictionary) -> void: improvements.append(p)
		var on_stop := func(p: Dictionary) -> void: unqueues.append(p)
		h._hud.improvement_requested.connect(on_build)
		h._hud.unqueue_requested.connect(on_stop)
		_press_in(h.get_viewport(), h.get_window(), chip, true)
		await h._settle()
		h._assert_hud("press path (%s): pressing the chip opens the rung card" % case, h._hud._rungcard.is_open())
		var card: Window = h._hud._rungcard.card()
		var picks: Array = []
		_collect_picks(card, picks)
		var stops := picks.filter(func(b: Button) -> bool: return b.get_parent().has_meta(HudWorkVocab.WORK_STRIP_STOP_META))
		var offers := picks.filter(func(b: Button) -> bool: return not b.get_parent().has_meta(HudWorkVocab.WORK_STRIP_STOP_META))
		match case:
			"undeclared":
				await h._save(FARM_FRAME_NAME)
				h._assert_hud("press path (undeclared): the card offers the farm as a pick and no stop (%d stops, %d picks)" % [stops.size(), offers.size()],
					stops.is_empty() and not offers.is_empty())
				var farm := offers.filter(func(b: Button) -> bool: return String(b.get_meta(HudWorkVocab.RUNG_TRACK_BUTTON_META)) == SourceForecast.IMPROVEMENT_CULTIVATE)
				if not farm.is_empty():
					_press_in(card, null, farm[0], false)
					await h._settle()
					if h._hud._rungcard.is_open():
						# A plant rung asks for its crop next; `Sim picks` is the one press that declares without choosing.
						for button in _buttons_named(card, HudWorkVocab.RUNG_CROP_SIM_PICKS_LABEL):
							_press_in(card, null, button, false)
							break
						await h._settle()
				h._assert_hud("press path (undeclared): ONE build order for the farm and no unqueue (%s / %s)" % [improvements.size(), unqueues.size()],
					improvements.size() == 1 and unqueues.is_empty()
					and String(improvements[0].get("improvement", "")) == SourceForecast.IMPROVEMENT_CULTIVATE)
			"declared":
				h._assert_hud("press path (declared): the card offers the stop (%d)" % stops.size(), stops.size() == 1)
				if stops.size() == 1:
					_press_in(card, null, stops[0], false)
					await h._settle()
				h._assert_hud("press path (declared): the stop sends ONE unqueue and no build (%d / %d)" % [unqueues.size(), improvements.size()],
					unqueues.size() == 1 and improvements.is_empty())
			"repair":
				h._assert_hud("press path (repair): the card offers the stop AND other rungs to pick (%d / %d)" % [stops.size(), offers.size()],
					stops.size() == 1 and not offers.is_empty())
		h._hud._rungcard.dismiss()
		h._hud.improvement_requested.disconnect(on_build)
		h._hud.unqueue_requested.disconnect(on_stop)
		# The presses wrote their optimistic records on this tile; the chapters after this one start without them.
		h._hud._band_labor._pending_labor.clear()
		await h._settle()

## A real press and release on `control`, through `viewport` (a Window is a Viewport): `window` maps canvas to window pixels for the
## main viewport, `null` for a popup, whose own coordinates are its pixels.
func _press_in(viewport: Viewport, window: Window, control: Control, main: bool) -> void:
	var at: Vector2 = control.get_global_rect().get_center()
	if not main:
		# The card is a popup embedded in the main viewport, so a player's press reaches it by its place on the canvas.
		at += Vector2((viewport as Window).position)
	at = InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), at)
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at)
	InputProbe.release_left(h.get_viewport(), at)

func _collect_picks(node: Node, out: Array) -> void:
	if node is Button and (node as Button).has_meta(HudWorkVocab.RUNG_TRACK_BUTTON_META):
		out.append(node)
	for child in node.get_children():
		_collect_picks(child, out)

func _buttons_named(node: Node, word: String) -> Array:
	var found: Array = []
	if node is Button and (node as Button).text.contains(word):
		found.append(node)
	for child in node.get_children():
		found.append_array(_buttons_named(child, word))
	return found
