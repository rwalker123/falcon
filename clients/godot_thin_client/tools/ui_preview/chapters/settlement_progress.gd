extends RefCounted

## "TOWARD <STAGE>": the settlement's next stage and what it still asks (`settlement_progress`,
## `.claude/rules/client/tribe-panel.md`). A tribe's page and a lone band's page each carry one block: a header
## (the stage mark and `Toward City`) and one row per criterion the stage asks.
##
## Appended LAST in `CHAPTERS`. Rows are found by their handles (`HudTribeVocab.SETTLEMENT_*_META`), never by text.

const EXPECTED_CHECKPOINTS := 28

const TribeChapter := preload("res://tools/ui_preview/chapters/tribe_panel.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

const BAND_ZONE_SEED := 0
const PEOPLE_NEED := 30
const PEOPLE_ALL := 26
const PEOPLE_LINKED := 22
const FOOD_NEED := 200.0
const FOOD_HELD := 120.0
const BELIEF_NEED := 40.0
const BELIEF_HELD := 52.0
const BUILD_FRACTION := 0.62
const VILLAGE_PEOPLE_NEED := 12
const VILLAGE_PEOPLE := 8
const FRACTION_TOLERANCE := 0.001

func _city_block(store_met: bool, build_fraction: float, have_label: String) -> Dictionary:
	return {"stage_id": "city", "stage_label": "City", "stage_icon": "🏙",
		"people": PEOPLE_ALL, "people_need": PEOPLE_NEED, "people_linked": PEOPLE_LINKED,
		"store_need_rung": "camp_stores:granary", "store_need_label": "Granary",
		"store_have_label": have_label, "store_met": store_met, "store_build_fraction": build_fraction,
		"food": FOOD_HELD, "food_need": FOOD_NEED, "belief": BELIEF_HELD, "belief_need": BELIEF_NEED}

func _village_block() -> Dictionary:
	return {"stage_id": "village", "stage_label": "Village", "stage_icon": "🏘",
		"people": VILLAGE_PEOPLE, "people_need": VILLAGE_PEOPLE_NEED, "people_linked": VILLAGE_PEOPLE,
		"store_need_rung": "", "store_need_label": "", "store_have_label": "", "store_met": false,
		"store_build_fraction": 0.0, "food": 0.0, "food_need": 0.0, "belief": 0.0, "belief_need": 0.0}

func _empty_block() -> Dictionary:
	var block := _village_block()
	block["stage_id"] = ""
	block["people_need"] = 0
	return block

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

func _collect(root: Node, meta: String, out: Array = []) -> Array:
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_collect(child, meta, out)
	return out

func _row(row_id: String) -> Control:
	for row in _collect(_panel(), HudTribeVocab.SETTLEMENT_ROW_META):
		if String(row.get_meta(HudTribeVocab.SETTLEMENT_ROW_META)) == row_id:
			return row
	return null

func _bar_of(row: Control) -> ProgressBar:
	if row == null:
		return null
	var bars := _collect(row, HudTribeVocab.SETTLEMENT_BAR_META)
	return bars[0] as ProgressBar if not bars.is_empty() else null

func _row_ids() -> Array:
	var ids: Array = []
	for row in _collect(_panel(), HudTribeVocab.SETTLEMENT_ROW_META):
		ids.append(String(row.get_meta(HudTribeVocab.SETTLEMENT_ROW_META)))
	return ids

func _has_label(root: Node, text: String, ink = null) -> bool:
	if root == null:
		return false
	if root is Label and (root as Label).text == text:
		return ink == null or (root as Label).get_theme_color("font_color") == ink
	for child in root.get_children():
		if _has_label(child, text, ink):
			return true
	return false

func _bar_fraction(row_id: String) -> float:
	var bar := _bar_of(_row(row_id))
	return float(bar.get_meta(HudTribeVocab.SETTLEMENT_BAR_META)) if bar != null else -1.0

func _near(a: float, b: float) -> bool:
	return absf(a - b) < FRACTION_TOLERANCE

func _show_tribe(roster: Array, block: Dictionary) -> void:
	for band in roster:
		if int((band as Dictionary).get("tribe_id", 0)) != 0:
			(band as Dictionary)[HudTribeVocab.KEY_SETTLEMENT_PROGRESS] = block.duplicate(true)
	h._hud.update_band_alerts(roster)
	h._hud._bandpanel.render_tribe(TribeChapter.TRIBE_ID)

func run(harness) -> void:
	h = harness
	var tribe = TribeChapter.new()
	tribe.h = harness
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_BOTTOM)
	h._hud.set_band_city_panel(panel)
	var bandpanel = h._hud._bandpanel

	# ---- a tribe toward a city: people short with unlinked bands, the granary building, food short, belief met ----
	var roster: Array = tribe._roster()
	_show_tribe(roster, _city_block(false, BUILD_FRACTION, "Storage pit"))
	await h._settle()
	var blocks := _collect(_panel(), HudTribeVocab.SETTLEMENT_BLOCK_META)
	h._assert_hud("the tribe page carries ONE `Toward` block for the city stage", blocks.size() == 1
		and String((blocks[0] as Control).get_meta(HudTribeVocab.SETTLEMENT_BLOCK_META)) == "city")
	h._assert_hud("the header reads `Toward City`", _has_label(_panel(), "Toward City"))
	h._assert_hud("a row for each asked criterion, in order (%s)" % str(_row_ids()),
		_row_ids() == ["people", "store", "food", "belief"])
	h._assert_hud("people: the bar is LINKED over need, not the total (%.3f)" % _bar_fraction("people"),
		_near(_bar_fraction("people"), float(PEOPLE_LINKED) / PEOPLE_NEED)
			and _has_label(_row("people"), "%d / %d" % [PEOPLE_LINKED, PEOPLE_NEED]))
	h._assert_hud("people: one quiet note counts the bands not linked yet",
		_collect(_row("people"), HudTribeVocab.SETTLEMENT_NOTE_META).size() == 1
			and _has_label(_row("people"), "%d more in bands not linked yet" % (PEOPLE_ALL - PEOPLE_LINKED)))
	h._assert_hud("people is short: no done mark on the row", _collect(_row("people"), HudTribeVocab.SETTLEMENT_MARK_META).is_empty())
	h._assert_hud("store: building reads `Granary · building` with a bar at 62%",
		_has_label(_row("store"), "Granary · building") and _near(_bar_fraction("store"), BUILD_FRACTION))
	h._assert_hud("store: building states no `Needs` line", not _has_label(_row("store"), "Needs a granary"))
	h._assert_hud("food: stored over need on the bar (%.3f)" % _bar_fraction("food"),
		_near(_bar_fraction("food"), FOOD_HELD / FOOD_NEED) and _has_label(_row("food"), "%d / %d" % [int(FOOD_HELD), int(FOOD_NEED)]))
	h._assert_hud("belief met: a full bar and the done mark",
		_near(_bar_fraction("belief"), 1.0) and _collect(_row("belief"), HudTribeVocab.SETTLEMENT_MARK_META).size() == 1)
	h._assert_hud("a short row is in normal ink, a met one reads as done",
		_has_label(_row("food"), "Food stored", HudStyle.INK) and _has_label(_row("belief"), "Belief at the gathering place", HudStyle.HEALTHY))
	h._assert_hud("no field name reaches the page", not _has_label(_panel(), "people_linked") and not _has_label(_panel(), "store_build_fraction"))
	await h._save("toward_city_tribe")

	# ---- the store: not built and nothing building; met; and a fully linked tribe ----------------------------
	_show_tribe(roster, _city_block(false, 0.0, "Storage pit"))
	await h._settle()
	h._assert_hud("store not met, nothing building: `Needs a granary` in WARN, no bar",
		_has_label(_row("store"), "Needs a granary", HudStyle.WARN) and _bar_of(_row("store")) == null)
	h._assert_hud("…and names what the band has (`(has Storage pit)`)", _has_label(_row("store"), "(has Storage pit)"))
	await h._save("toward_city_store_needed")
	_show_tribe(roster, _city_block(false, 0.0, ""))
	await h._settle()
	h._assert_hud("no lesser store: no `(has …)` note", _collect(_row("store"), HudTribeVocab.SETTLEMENT_NOTE_META).is_empty()
		and _has_label(_row("store"), "Needs a granary", HudStyle.WARN))
	var linked := _city_block(true, 0.0, "")
	linked["people_linked"] = PEOPLE_ALL
	linked["people"] = PEOPLE_ALL
	_show_tribe(roster, linked)
	await h._settle()
	h._assert_hud("store met: `Granary` with the done mark and no bar",
		_has_label(_row("store"), "Granary", HudStyle.HEALTHY) and _bar_of(_row("store")) == null
			and _collect(_row("store"), HudTribeVocab.SETTLEMENT_MARK_META).size() == 1)
	h._assert_hud("every member linked: no unlinked note", _collect(_row("people"), HudTribeVocab.SETTLEMENT_NOTE_META).is_empty())
	await h._save("toward_city_store_met")

	# ---- empty stage_id: nothing ----------------------------------------------------------------------------
	_show_tribe(roster, _empty_block())
	await h._settle()
	h._assert_hud("an empty stage_id draws no block on the tribe page",
		_collect(_panel(), HudTribeVocab.SETTLEMENT_BLOCK_META).is_empty() and _row_ids().is_empty())
	await h._save("toward_none_tribe")

	# ---- a lone band toward village: people only -------------------------------------------------------------
	var lone: Dictionary = roster[3]
	lone[HudTribeVocab.KEY_SETTLEMENT_PROGRESS] = _village_block()
	h._hud.update_band_alerts(roster)
	h._hud.show_unit_selection(lone)
	await h._settle()
	h._assert_hud("a band in no tribe carries the block on its own page, headed `Toward Village`",
		_collect(_panel(), HudTribeVocab.SETTLEMENT_BLOCK_META).size() == 1 and _has_label(_panel(), "Toward Village"))
	h._assert_hud("…people only: one row, bar at %d / %d" % [VILLAGE_PEOPLE, VILLAGE_PEOPLE_NEED],
		_row_ids() == ["people"] and _near(_bar_fraction("people"), float(VILLAGE_PEOPLE) / VILLAGE_PEOPLE_NEED))
	h._assert_hud("…with no unlinked note (people_linked equals people)",
		_collect(_row("people"), HudTribeVocab.SETTLEMENT_NOTE_META).is_empty())
	await h._save("toward_village_band")
	lone[HudTribeVocab.KEY_SETTLEMENT_PROGRESS] = _empty_block()
	h._hud.show_unit_selection(lone)
	await h._settle()
	h._assert_hud("an empty stage_id draws no block on the band page", _collect(_panel(), HudTribeVocab.SETTLEMENT_BLOCK_META).is_empty())
	# A band that is IN a tribe leaves the block to the tribe's page.
	var member: Dictionary = roster[0]
	member[HudTribeVocab.KEY_SETTLEMENT_PROGRESS] = _city_block(false, 0.0, "")
	h._hud.show_unit_selection(member)
	await h._settle()
	h._assert_hud("a tribe member's own page does not repeat the tribe's block",
		_collect(_panel(), HudTribeVocab.SETTLEMENT_BLOCK_META).is_empty())

	# ---- leave the harness as it was ----------------------------------------------------------------------------
	bandpanel._tribe_page_id = HudTribeVocab.NO_TRIBE
	h._hud.update_band_alerts(tribe._roster())
