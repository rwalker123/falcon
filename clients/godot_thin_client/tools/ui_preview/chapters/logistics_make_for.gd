extends RefCounted

## **LOGISTICS: WHAT IS BEING MADE, FOR WHOM** (#1079, `.claude/rules/client/logistics-ui.md` and
## `production-overlay.md`). Fixtures shaped as the decoder shapes them (`committed`, `making`, `maker_band` on a store
## row; `purpose` + `for_bands` on a bench order; a kind `asked` suggestion source with `asked_band`). Frames: the Stores
## tab on a side dock and a bottom dock, a bench with those orders at the narrowest and a wide window, and Make next with
## an asked-only, a two-asker and a mixed suggestion. Appended LAST so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 78

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const ASHFELL := 9201
const ORRIN_BAND := 9202
const HOLLOW := 9203
const BENCH_BAND := 9204
const BENCH_ENTITY := 9204
const TURN_NOW := 7
const NARROWEST_CANVAS := Vector2i(1280, 720)
const WIDE_CANVAS := Vector2i(3840, 1050)

var h
var _fx: CraftingFixtures = null

func _row(good: String, group: String, stock: float, short: int, status: int, extra: Dictionary = {}) -> Dictionary:
	var row := {"good": good, "group": group, "stock": stock, "use": 1.0, "net": -0.5, "forecast": 0.0, "runout": 4.0,
		"goal": 20.0, "goal_turns": false, "goal_value": 20, "hands": 0.0, "short": short, "status": status,
		"urgency": 1, "give_hungry": 0, "give_slipping": 0, "give_routine": 0, "people_without": 0.0,
		"made": [], "used": [{"source": "work", "amount": 0.5}],
		"committed": 0.0, "making": 0, "maker_band": 0}
	row.merge(extra, true)
	return row

func _stores_band(id: int, band_name: String, rows: Array) -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = id
	band["band_id"] = id
	band["name"] = band_name
	band["id"] = band_name
	band["faction"] = 0
	band["leader_kind"] = 1
	band["leader_name"] = "Orrin"
	band["store_rows"] = rows
	band["open_asks"] = []
	band["pooling_links"] = []
	band["transfer_crossings"] = []
	return band

func _texts(root: Node) -> String:
	var parts: Array[String] = []
	for node in root.find_children("*", "Label", true, false):
		parts.append((node as Label).text)
	return " | ".join(parts)

func _tips(root: Node) -> String:
	var parts: Array[String] = []
	for node in root.find_children("*", "Control", true, false):
		if (node as Control).tooltip_text != "":
			parts.append((node as Control).tooltip_text)
	return " ¦ ".join(parts)

func _row_of(root: Node, good: String) -> Control:
	for node in root.find_children("*", "Control", true, false):
		if node.has_meta("store_good") and String(node.get_meta("store_good")) == good:
			return node
	return null

func run(harness) -> void:
	h = harness
	_fx = CraftingFixtures.new()
	_fx.h = h
	await _stores_states()
	await _bench_states()
	await _make_next_states()
	_orb_states()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	h._hud.update_band_alerts([])
	await h._settle()

# ---- Stores ------------------------------------------------------------------------------------------

func _stores_states() -> void:
	var ashfell := _stores_band(ASHFELL, "Ashfell", [_row("provisions", "food", 40.0, 0, 6)])
	var orrin := _stores_band(ORRIN_BAND, "Thornhollow", [
		_row("provisions", "food", 40.0, 0, 6),
		_row("hide", "material", 6.0, 3, 1, {"committed": 5.2}),
		_row("baskets", "kit", 2.0, 3, 1, {"making": 2, "maker_band": ASHFELL, "hands": 6.0, "goal": 6.0, "goal_value": 6}),
		_row("spears", "kit", 1.0, 4, 0, {"making": 12, "maker_band": 0, "hands": 6.0, "goal": 6.0, "goal_value": 6}),
	])
	var roster := [ashfell, orrin]
	h._hud.update_band_alerts(roster)
	var panel: BandCityPanel = h._hud._bandpanel._panel
	var bandpanel = h._hud._bandpanel
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_band(orrin)
	panel.set_active_tab(BandCityPanel.ZONE_STORES)
	await h._settle()
	await h._settle()
	await h._save("make_for_stores_side")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_STORES, null)
	var basket := _row_of(zone, "baskets")
	var hide := _row_of(zone, "hide")
	var spear := _row_of(zone, "spears")
	h._assert_hud("make-for: a row with units being made wears the count in its status (`%s`)" % HudStoresVocab.status_with_making(orrin["store_rows"][2]),
		HudStoresVocab.status_with_making(orrin["store_rows"][2]) == "short 3 · 2 being made")
	h._assert_hud("make-for: the maker is named on the tooltip (`%s`)" % (basket.tooltip_text if basket != null else ""),
		basket != null and basket.tooltip_text.ends_with("Ashfell is making 2 for this band."))
	h._assert_hud("make-for: a maker id no band answers to reads `another band`",
		spear != null and spear.tooltip_text.ends_with("another band is making 12 for this band."))
	h._assert_hud("make-for: lined-up materials read on the tooltip, rounded up (`%s`)" % (hide.tooltip_text if hide != null else ""),
		hide != null and hide.tooltip_text.ends_with("6 more needed to finish what is lined up."))
	h._assert_hud("make-for: nothing else on the row moves (status of an untouched row)",
		HudStoresVocab.status_with_making(orrin["store_rows"][0]) == HudStoresVocab.status_text(orrin["store_rows"][0]))
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_band(orrin)
	await h._settle()
	await h._settle()
	if panel._wide_scroll != null:
		panel._wide_scroll.scroll_horizontal = 100000
	await h._settle()
	await h._save("make_for_stores_bottom")
	panel.set_dock(SIDE_LEFT)

# ---- the bench ---------------------------------------------------------------------------------------

func _order(recipe: String, extra: Dictionary) -> Dictionary:
	return _fx._order(recipe, 4, 1, 0.0, false, "No spare hands this turn", HudCraftingVocab.SEVERITY_NEUTRAL,
		extra.merged({"display_name": recipe.capitalize(), "auto": true, "by_chief": true, "crew_cap": 1}, false))

func _bench_band() -> Dictionary:
	var band := _fx._kit_band()
	band["entity"] = BENCH_ENTITY
	band["name"] = "Thornhollow"
	band["band_id"] = BENCH_BAND
	band["craft_suggestions"] = _suggestions()
	var bench := _fx._bench()
	bench["orders"] = [
		_order("spears_flint", {"purpose": 1, "priority": "low", "for_bands": [{"band_id": ASHFELL, "units": 2}]}),
		_order("clubs_wood", {"purpose": 2, "priority": "low"}),
		_order("baskets_reed", {"purpose": 1, "priority": "low", "for_tribe": 1,
			"for_bands": [{"band_id": ASHFELL, "units": 2}, {"band_id": HOLLOW, "units": 1}]}),
		_order("sled_hide", {"purpose": 1, "priority": "normal", "for_bands": [{"band_id": HOLLOW, "units": 3}]}),
		_order("crook", {"purpose": 0, "priority": "normal"}),
		_order("crook", {"purpose": 0, "priority": "low", "display_name": "Plain", "auto": false, "by_chief": false}),
	]
	bench["kit_orders"] = []
	bench["workers"] = 0
	band["bench"] = bench
	return band

func _bench_states() -> void:
	var band := _bench_band()
	var ashfell := _stores_band(ASHFELL, "Ashfell", [])
	var hollow := _stores_band(HOLLOW, "Hollow", [])
	h._hud.update_band_alerts([band, ashfell, hollow])
	h._hud.update_crafting_catalogues(_fx._materials(), _fx._characteristic_bands(), _fx._kit_recipe_book(), _fx._craft_knowledge())
	h._hud.note_overlay_channel(OverlayChannels.PRODUCTION_KEY)
	var controller: ProductionController = h._hud.production()
	for size in [NARROWEST_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		controller._return = {}
		controller._picked = ""
		controller._set_scope(ProductionScope.of_band(BENCH_ENTITY))
		await h._settle()
		await h._settle()
		var view := controller.place_view()
		var tag := "%dx%d" % [size.x, size.y]
		await h._save("make_for_bench_%s" % tag)
		var words := _texts(view)
		h._assert_hud("%s bench: `for Ashfell` on the one-band order (%s)" % [tag, words], words.contains("for Ashfell"))
		h._assert_hud("%s bench: two bands read `for Ashfell +1`" % tag, words.contains("for Ashfell +1"))
		h._assert_hud("%s bench: no row wears a `spare` mark" % tag, not words.contains("spare"))
		h._assert_hud("%s bench: the plain order carries neither mark" % tag, not _name_cell_words(view, "Crook").contains("for "))
		var tips := _tips(view)
		h._assert_hud("%s bench: the hover says `2 for Ashfell` and `1 for Hollow`" % tag,
			tips.contains("2 for Ashfell") and tips.contains("1 for Hollow"))
		h._assert_hud("%s bench: a spare order's Chief chip says it is extra kit" % tag, tips.contains(HudProductionVocab.CHIEF_SPARE_TAG_TOOLTIP))
		h._assert_hud("%s bench: a Low neighbour order says only idle crafters make it" % tag,
			tips.contains("2 for Ashfell\n" + HudCraftingVocab.LOW_ONLY_SPARE_HANDS_TIP) and tips.contains("3 for Hollow"))
		_row_layout_claims(view, tag)
		# Rows are one height; an opened Low row is what gives the group two.
		var opened := String(_name_row(view, "Plain").get_meta(HudProductionVocab.ROW_KEY_META))
		view._toggle_top(opened)
		await h._settle()
		_drag_claims(view, tag)
		view._toggle_top(opened)
		await h._settle()
		h._assert_hud("%s bench: a Normal neighbour order does not say it" % tag, not tips.contains("3 for Hollow\n" + HudCraftingVocab.LOW_ONLY_SPARE_HANDS_TIP))
	h._canvas_size = h.PREVIEW_CANVAS_SIZE

const EPS := 0.5

func _cell(row: Node, cell: String) -> Control:
	for node in row.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.ROW_CELL_META) and node.get_meta(HudProductionVocab.ROW_CELL_META) == cell:
			return node
	return null

func _text_width(label: Label) -> float:
	return label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		label.get_theme_font_size("font_size")).x

## One row's geometry: the name label shows whole (unless the name alone outruns its column), every mark lies inside the
## row, inside the name cell or the second line, and overlaps neither the name nor another mark. `""` = sound.
func _row_fault(row: Control) -> String:
	var row_rect := row.get_global_rect()
	var name_cell := _cell(row, HudProductionVocab.CELL_NAME)
	var marks_line := _cell(row, HudProductionVocab.CELL_MARKS)
	var up_cell := _cell(row, HudProductionVocab.CELL_UP)
	if name_cell == null:
		return "no name cell"
	var words: Label = null
	for child in (name_cell.get_child(0) as Control).get_children():
		if child is Label and words == null:
			words = child
	var rects: Array[Rect2] = []
	var inline: Array[Control] = []
	for child in (name_cell.get_child(0) as Control).get_children():
		if child != words:
			inline.append(child)
	var stacked: Array[Control] = []
	if marks_line != null:
		for node in marks_line.find_children("*", "Control", true, false):
			if node.get_parent() is HFlowContainer:
				stacked.append(node)
	if words != null and _text_width(words) <= name_cell.size.x + EPS and words.size.x + EPS < _text_width(words):
		return "name `%s` trimmed (%.1f of %.1f)" % [words.text, words.size.x, _text_width(words)]
	if words != null and not words.visible:
		return "name hidden"
	var name_rect := Rect2(words.global_position, Vector2(minf(_text_width(words), words.size.x), words.size.y)) if words != null else Rect2()
	for chip in inline:
		var rect := (chip as Control).get_global_rect()
		if not name_cell.get_global_rect().grow(EPS).encloses(rect):
			return "inline mark outside its name cell"
		if rect.intersects(name_rect.grow(-EPS)):
			return "inline mark over the name"
		rects.append(rect)
	for chip in stacked:
		var rect := (chip as Control).get_global_rect()
		if not row_rect.grow(EPS).encloses(rect):
			return "stacked mark outside the row"
		if up_cell != null and rect.end.x > up_cell.get_global_rect().position.x + EPS:
			return "stacked mark runs over the buttons"
		if rect.intersects(name_rect.grow(-EPS)):
			return "stacked mark over the name"
		rects.append(rect)
	for i in range(rects.size()):
		for j in range(i + 1, rects.size()):
			if rects[i].grow(-EPS).intersects(rects[j].grow(-EPS)):
				return "two marks overlap"
	return ""

func _row_layout_claims(view: Node, tag: String) -> void:
	var rows := 0
	var stacked_rows := 0
	for node in view.find_children("*", "Control", true, false):
		if not node.has_meta(HudProductionVocab.ROW_KEY_META) or _cell(node, HudProductionVocab.CELL_NAME) == null:
			continue
		rows += 1
		if _cell(node, HudProductionVocab.CELL_MARKS) != null:
			stacked_rows += 1
		var fault := _row_fault(node as Control)
		h._assert_hud("%s rows: `%s` is sound (%s)" % [tag, String(node.get_meta(HudProductionVocab.ROW_KEY_META)), fault if fault != "" else "ok"], fault == "")
	h._assert_hud("%s rows: %d rows read, %d with a second line" % [tag, rows, stacked_rows], rows >= 5)
	var plain := _name_row(view, "Plain")
	h._assert_hud("%s rows: a row with no marks keeps today's height" % tag,
		plain != null and absf(plain.size.y - HudProductionVocab.ORDER_ROW_HEIGHT) < EPS)

func _name_row(view: Node, display_name: String) -> Control:
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.ROW_KEY_META) and _cell(node, HudProductionVocab.CELL_NAME) != null \
				and _texts(_cell(node, HudProductionVocab.CELL_NAME)).contains(display_name):
			return node
	return null

## A drag between rows of different heights lands on the boundary nearest the pointer: pointing at a row's top edge means
## "before it", at its foot "after it", wherever the taller rows pushed those edges.
func _drag_claims(view: Node, tag: String) -> void:
	var list: ProductionBenchGroups = null
	for node in view.find_children("*", "Control", true, false):
		if node is ProductionBenchGroups:
			list = node
	h._assert_hud("%s drag: the bench list is found" % tag, list != null)
	if list == null:
		return
	var normal_block: Control = null
	for unit in list._groups[HudWorkVocab.WORK_PRIORITY_NORMAL]["units"]:
		normal_block = unit["block"]
	var low_units: Array = list._groups[HudWorkVocab.WORK_PRIORITY_LOW]["units"]
	var heights: Array[float] = []
	for unit in low_units:
		heights.append((unit["block"] as Control).size.y)
	var mixed := false
	for height in heights:
		mixed = mixed or absf(height - heights[0]) > EPS
	h._assert_hud("%s drag: the Low group mixes row heights (%s)" % [tag, str(heights)], mixed)
	var data := {HudProductionVocab.DRAG_UNIT_MARK: true, "unit": {}, "block": normal_block}
	for i in range(low_units.size()):
		var block: Control = low_units[i]["block"]
		var top := list._target_at(Vector2(block.get_global_rect().position.x + 4.0, block.get_global_rect().position.y + 1.0), data)
		var foot := list._target_at(Vector2(block.get_global_rect().position.x + 4.0, block.get_global_rect().end.y - 1.0), data)
		var ok := not top.is_empty() and not foot.is_empty() and String(top["level"]) == HudWorkVocab.WORK_PRIORITY_LOW \
			and int(top["place"]) == i and String(foot["level"]) == HudWorkVocab.WORK_PRIORITY_LOW and int(foot["place"]) == i + 1
		h._assert_hud("%s drag: pointing at row %d's top lands before it and at its foot after it (%s / %s)" % [tag, i, str(top), str(foot)], ok)

## The words in the name cell (name + chips) of the order row whose name reads `display_name`, or `""`.
func _name_cell_words(view: Node, display_name: String) -> String:
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.ROW_CELL_META) and node.get_meta(HudProductionVocab.ROW_CELL_META) == HudProductionVocab.CELL_NAME:
			var words := _texts(node)
			if words.contains(display_name):
				return words
	return ""

# ---- Make next ---------------------------------------------------------------------------------------

func _asked(band: int, missing: float, people: float) -> Dictionary:
	return {"kind": HudCraftingVocab.SOURCE_KIND_ASKED, "job": "", "target_x": 0, "target_y": 0, "fauna_id": "",
		"material": "", "missing_units": missing, "workers_without": people, "work_per_turn": 0.0, "for_tribe": false,
		"asked_band": band}

func _suggestions() -> Array:
	return [
		_fx._suggestion("spears", 3, 6.0, 0.0, [_asked(ASHFELL, 3.0, 6.0)]),
		_fx._suggestion("clubs", 5, 3.0, 0.0, [_asked(ASHFELL, 2.2, 1.0), _asked(HOLLOW, 2.2, 2.0)]),
		_fx._suggestion("sled", 4, 3.0, 0.0, [_asked(HOLLOW, 1.0, 1.0),
			_fx._source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 2.0, 2.0, 0.0)]),
		_fx._suggestion("crook", 3, 3.0, 0.0, [_asked(ASHFELL + 500, 1.0, 1.0)]),
	]

func _make_next_states() -> void:
	var band := _bench_band()
	var names := func(id: int) -> String: return {ASHFELL: "Ashfell", HOLLOW: "Hollow"}.get(id, HudFormat.ANOTHER_BAND_NAME)
	var offers: Array = []
	var book := ProductionBook.new()
	var suggestions: Array = band["craft_suggestions"]
	var asked_one := ProductionSuggestionText.consequence(suggestions[0], offers, book, Callable(), names)
	var asked_many := ProductionSuggestionText.consequence(suggestions[1], offers, book, Callable(), names)
	var mixed := ProductionSuggestionText.consequence(suggestions[2], offers, book, Callable(), names)
	var unknown := ProductionSuggestionText.consequence(suggestions[3], offers, book, Callable(), names)
	h._assert_hud("make-for: an asked-only suggestion reads `Ashfell needs 3` (got `%s`)" % asked_one, asked_one == "Ashfell needs 3")
	h._assert_hud("make-for: two askers read `Ashfell and 1 more need 5` (got `%s`)" % asked_many, asked_many == "Ashfell and 1 more need 5")
	h._assert_hud("make-for: a mixed suggestion keeps today's wording (got `%s`)" % mixed, mixed == "3 workers without")
	h._assert_hud("make-for: an asker no band answers to reads `another band` (got `%s`)" % unknown, unknown == "another band needs 1")
	var tip := ProductionSuggestionText.tooltip(suggestions[1], false, book, names)
	h._assert_hud("make-for: one hover line per asker (got `%s`)" % tip,
		tip == "Ashfell: 2.2 needed, 1 person going without\nHollow: 2.2 needed, 2 people going without")
	var mixed_tip := ProductionSuggestionText.tooltip(suggestions[2], false, book, names)
	h._assert_hud("make-for: an asked line sits beside a crew line, never read as a tile (got `%s`)" % mixed_tip,
		mixed_tip.begins_with("Hollow: 1 needed, 1 person going without") and not mixed_tip.contains("(0, 0)"))
	h._assert_hud("make-for: an asked source is no build and no coming-up-only",
		ProductionSuggestionText.first_build_source(suggestions[0]).is_empty()
		and not ProductionSuggestionText.is_coming_up_only(suggestions[0]))
	# Frame: the bench page scrolled to Make next.
	var controller: ProductionController = h._hud.production()
	h._canvas_size = NARROWEST_CANVAS
	controller._return = {}
	controller._picked = ""
	controller._set_scope(ProductionScope.of_band(BENCH_ENTITY))
	await h._settle()
	await h._settle()
	var scroller: ScrollContainer = controller.menu().bench_scroll()
	scroller.scroll_vertical = int(scroller.get_v_scroll_bar().max_value)
	await h._settle()
	await h._save("make_for_make_next")
	var shown := _texts(controller.place_view())
	for row_node in controller.place_view().find_children("*", "Control", true, false):
		if row_node.has_meta(HudCraftingVocab.SUGGESTION_META):
			var whole := false
			for label in row_node.find_children("*", "Label", true, false):
				if (label as Label).text.contains("need") and _text_width(label) <= (label as Label).size.x + EPS:
					whole = true
			if String(row_node.get_meta(HudCraftingVocab.SUGGESTION_META)) in ["spears", "clubs"]:
				h._assert_hud("make-for: at the narrowest, the `%s` consequence reads whole" % String(row_node.get_meta(HudCraftingVocab.SUGGESTION_META)), whole)
				var fault := _row_fault(row_node as Control)
				h._assert_hud("make-for: the `%s` Make next row is sound (%s)" % [String(row_node.get_meta(HudCraftingVocab.SUGGESTION_META)), fault if fault != "" else "ok"], fault == "")
	h._assert_hud("make-for: Make next shows the asked rows (%s)" % shown, shown.contains("Ashfell needs 3") and shown.contains("Ashfell and 1 more need 5"))
	h._hud.note_overlay_channel("")
	h._hud.stage().reset()

# ---- the orb's supply rows ---------------------------------------------------------------------------

func _orb_states() -> void:
	var supply: SupplyController = h._hud._supply
	var committed := _stores_band(ASHFELL, "Ashfell", [_row("wood", "material", 30.0, 6, 1, {"committed": 6.0, "runout": 40.0})])
	var control := _stores_band(HOLLOW, "Hollow", [_row("wood", "material", 30.0, 6, 1, {"runout": 40.0})])
	for band in [committed, control]:
		band["leader_kind"] = 0
		band.erase("leader_name")
	var asker := _stores_band(ORRIN_BAND, "Thornhollow", [_row("wood", "material", 30.0, 6, 1, {"committed": 6.0, "runout": 40.0})])
	asker["open_asks"] = [{"good": "wood", "want": 6, "urgency": 1, "runout": 40.0, "snoozed_until": -1}]
	var asker_control := _stores_band(BENCH_BAND, "Mooreside", [_row("wood", "material", 30.0, 6, 1, {"runout": 40.0})])
	asker_control["open_asks"] = [{"good": "wood", "want": 6, "urgency": 1, "runout": 40.0, "snoozed_until": -1}]
	supply.refresh([committed, control, asker, asker_control], TURN_NOW)
	var by_name := {}
	for row in supply.attention_rows():
		by_name[String((row as Dictionary)["label"]) + " | " + String((row as Dictionary)["detail"])] = row
	var labels: Array[String] = []
	var details: Array[String] = []
	for row in supply.attention_rows():
		labels.append(String((row as Dictionary)["label"]))
		details.append(String((row as Dictionary)["detail"]))
	h._assert_hud("orb: a committed material reads `Ashfell is short of wood` though runout is 40 (%s)" % str(labels),
		labels.has("Ashfell is short of wood"))
	h._assert_hud("orb: the control (committed 0) keeps `Hollow runs out of wood in 40 turns` (%s)" % str(labels),
		labels.has("Hollow runs out of wood in 40 turns"))
	h._assert_hud("orb: an ask over a committed material reads `short of wood` (%s)" % str(details),
		details.any(func(d: String) -> bool: return d == "Thornhollow · short of wood"))
	h._assert_hud("orb: the ask control keeps `runs out in 40 turns` (%s)" % str(details),
		details.any(func(d: String) -> bool: return d == "Mooreside · wood runs out in 40 turns"))
	supply.refresh([], TURN_NOW)
