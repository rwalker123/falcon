extends RefCounted

## THE PRODUCTION OVERLAY, PART A (#993) — the channel's panels (top strip, goods rail, detail panel)
## and the map marks' model, against fixtures shaped as the native decoder shapes them.
##
## One chapter of the `ui_preview` state walk, last in `CHAPTERS`; **the order is load-bearing**. It
## ends with the overlay closed, the stage empty and no reservation held, so nothing after it starts
## anywhere unusual.
##
## `Main` is never instanced here, so this chapter does `Main`'s two jobs for the overlay: it tells the
## HUD which channel is active (`note_overlay_channel`) and it answers the HUD's request to close by
## clearing that channel — the same one path the picker, the menu's ✕ and the stage's Back all take live.

const EXPECTED_CHECKPOINTS := 1210

## The two stage widths the one-column claim is held to (`stage_fit.gd` draws both).
const NARROW_STAGE_WIDTH := 568.0
const REAL_STAGE_WIDTH := 768.0
const ProductionFx := preload("res://tools/ui_preview/fixtures_production.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TRIBE_ID := 7
const TRIBE_NAME := "Pinewold folk"
const FIRST_ENTITY := 3000
const WHOLE_PEOPLE_BANDS := 28
const TRIBE_BANDS := 3
## The good the harness picks: baskets are made by the reference band's working order.
const PICKED_GOOD := "baskets"
const RESERVER_LEFT := &"production_preview_left"
## `Main.BAND_PANEL_RESERVER`: reservations add up PER ID, and earlier chapters left the panel wired to this
## one, so a second id here would count the same dock twice and squeeze the room.
const RESERVER_PANEL := &"band_panel"
const RESERVER_BOTTOM := &"production_preview_bottom"
const RESERVED_LEFT_WIDTH := 495.0
const RESERVED_BOTTOM_HEIGHT := 260.0
## Rounding slack on the containment claims.
const TextEntryFocus := preload("res://src/scripts/TextEntryFocus.gd")
const EDGE_EPSILON := 0.5
## The second kit order of the mixed bench, the rate its staffed orders accrue, and the row columns a harness reads.
const SECOND_KIT_ORDER := 2
const ROW_FIXTURE_RATE := 2.0
const ROW_CELLS: Array[String] = ["caret", "dot", "icon", "name", "bar", "count", "up", "remove"]
## Fewest cells a full row exposes (compact levels drop the bar and the icon).
const ROW_MIN_CELLS := 7
## How many extra goods the Make page's large-list frame stages (the page must hold 60+ tiles).
const LARGE_ENTRY_COUNT := 64
## The window sizes the layout claims are made at: the small laptop, the common desktop and the
## ultrawide the player actually uses.
const WINDOW_SIZES: Array[Vector2] = [Vector2(1280, 720), Vector2(1920, 1080), Vector2(3840, 1050)]
## What the left column and the bottom bar leave of a window (the stage's own margins), for the layout claims.
const LATERAL_COLUMNS_WIDTH := 704.0
const BOTTOM_BAR_HEIGHT := 140.0
## The room the player's 3840x1050 window leaves beside a docked band panel, and the 1280-wide room's widths
## from before the wide stage existed (the narrow stage is untouched).
const PLAYER_ROOM_WIDTH := 2690.0
const BAND_STAGES := ["camp", "village", "town"]
## Where the count-stepper rows are staged on the harness, clear of the HUD's corners.
const STEPPER_HOST_X := 400.0
const STEPPER_HOST_Y := 300.0
## A press that wobbles this far (canvas px) with the button held is still a click; the tolerance is `CLICK_MOVE_TOLERANCE`.
const CLICK_WOBBLE := 2.0
## A standalone pressable row's size and where a press lands inside it, well away from its top-left corner.
const PRESS_ROW_SIZE := Vector2(300.0, 120.0)
const PRESS_ROW_INSIDE := Vector2(200.0, 80.0)
## Above every HUD layer, so a real press on the standalone row reaches it and not the HUD behind.
const PRESS_LAYER := 200
const MANY_BANDS := 70
const LEGACY_NARROW_RAIL := 240.0
const LEGACY_NARROW_DETAIL := 288.0
## The sweep of room widths the continuity claim walks, across the nominal-to-wide threshold and past the caps.
const STAGED_FACTION := "Oskeni"

var h
var _fx: CraftingFixtures = null
## Three bands' nets that balance (their f32 sum is about -7e-9) and three that fall by a little.
const BALANCED_NETS: Array = [0.1, 0.2, -0.3]
const SMALL_FALL_NETS: Array = [0.1, 0.2, -0.31]
const BALANCED_WOOD_STOCK := 3.0

var _channel: String = ""
var _focus_making: Array = []
var _focus_open: int = -1
var _close_requests: int = 0

func run(harness) -> void:
	h = harness
	_fx = CraftingFixtures.new()
	_fx.h = h
	h._hud.production_close_requested.connect(_on_close_requested)
	h._hud.production_focus_changed.connect(_on_focus_changed)
	await _opening_states()
	await _scope_states()
	await _whole_people_states()
	await _real_size_states()
	await _close_and_stage_states()
	_layout_claims()
	_marks_claims()
	await _dock_states()
	await _bench_control_states()
	await _kit_and_make_states()
	await _launcher_states()
	await _wide_states()
	await _navigation_states()
	await _good_row_states()
	await _band_picker_states()
	await _chief_chip_states()
	await _type_scale_states()
	await _make_list_states()
	await _make_tab_states()
	await _order_row_states()
	await _priority_group_states()
	await _one_menu_states()
	await _goods_frame_states()
	await _count_stepper_states()
	await _review_fix_states()
	await _flow_states()
	await _place_page_states()
	await _stepper_states()
	await _spare_row_states()
	await _dot_states()
	await _page_states()
	await _stock_tab_states()
	await _order_detail_states()
	await _group_indent_states()
	await _bench_card_auto_states()
	_leave_clean()

func _on_close_requested() -> void:
	_close_requests += 1
	_set_channel("")

func _on_focus_changed(making: Array, open_entity: int) -> void:
	_focus_making = making
	_focus_open = open_entity

func _set_channel(key: String) -> void:
	_channel = key
	h._hud.note_overlay_channel(key)

# ---- fixtures ---------------------------------------------------------------------------------------

## Three benches' worth of states: working, short of an input, short of hands, and idle.
func _band(index: int) -> Dictionary:
	var band := _fx._crafting_band()
	band["entity"] = FIRST_ENTITY + index
	band["pos"] = [40 + index % 7, 10 + index / 7]
	band["current_x"] = band["pos"][0]
	band["current_y"] = band["pos"][1]
	band.erase("name")
	BandFx.with_band_id(band)
	# The settlement stage each band stands at, so its name wears that stage's art.
	band["settlement_stage_id"] = BAND_STAGES[index % BAND_STAGES.size()]
	var bench: Dictionary = band["bench"]
	match index % 4:
		0:
			pass
		1:
			bench["orders"] = [_fx._order("spears_flint", 2, 0, 0.0, false, "Short 0.6 fibre",
				HudCraftingVocab.SEVERITY_DANGER, {"display_name": "Spears", "crew_cap": 1})]
			bench["workers"] = 0
		2:
			bench["orders"] = [_fx._sled_order()]
			bench["workers"] = 0
		3:
			bench["orders"] = []
			bench["workers"] = 0
	band["bench"] = bench
	return band

func _bands(count: int, tribe: bool = false) -> Array:
	var out: Array = []
	for i in range(count):
		var band := _band(i)
		if tribe and i < TRIBE_BANDS:
			band["tribe_id"] = TRIBE_ID
			band["tribe_name"] = TRIBE_NAME
			var tribe_orders: Array = (band["bench"] as Dictionary)["orders"]
			if i == 0 and not tribe_orders.is_empty():
				(tribe_orders[0] as Dictionary)["for_tribe"] = 2
		out.append(band)
	if tribe:
		var names: Array = []
		var ids: Array = []
		for i in range(TRIBE_BANDS):
			names.append(String((out[i] as Dictionary)["name"]))
			ids.append(int((out[i] as Dictionary)["band_id"]))
		for i in range(TRIBE_BANDS):
			(out[i] as Dictionary)["tribe_member_names"] = names
			(out[i] as Dictionary)["tribe_member_bands"] = ids
	return out

func _feed(bands: Array, book: Array = []) -> void:
	for band in bands:
		if not (band as Dictionary).has(HudStoresVocab.KEY_ROWS):
			(band as Dictionary)[HudStoresVocab.KEY_ROWS] = ProductionFx.store_rows(band, _fx._recipes() if book.is_empty() else book)
	h._hud.update_stock_warning(ProductionFx.STOCK_WARNING)
	h._hud.update_band_alerts(bands)
	h._hud.update_crafting_catalogues(_fx._materials(), _fx._characteristic_bands(),
		_fx._recipes() if book.is_empty() else book, _fx._craft_knowledge())

func _controller() -> ProductionController:
	return h._hud.production()

func _rects() -> Dictionary:
	return _controller().screen_rects()

func _menu() -> ProductionMenu:
	return _controller().menu()

## What the bench section's body shows through: where rows must stay.
func _detail_rect() -> Rect2:
	return _menu().bench_scroll().get_global_rect()

## The words of a section's heading line.
func _heading_text(section: String) -> String:
	for node in _menu().head_of(section).find_children("*", "Label", true, false):
		if node.has_meta(HudProductionVocab.SECTION_TITLE_META):
			return (node as Label).text
	return ""

func _bench_title() -> String:
	return _heading_text(HudProductionVocab.SECTION_BENCH)

# ---- one band ---------------------------------------------------------------------------------------

func _opening_states() -> void:
	var bands := _bands(1)
	_feed(bands)
	h._assert_hud("the overlay is off to begin with: no panels, no request", not _controller().is_open() and _close_requests == 0)
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._assert_hud("choosing the Production channel opens the panels — that IS the switch", _controller().is_open() and _controller().is_showing())
	h._assert_hud("a people with ONE band is scoped to that band",
		ProductionScope.is_band(_controller().scope()))
	var rects := _rects()
	h._assert_hud("a band scope with nothing picked shows its own bench in the one menu",
		rects.has(ProductionLayout.KEY_MENU) and _controller().place_view().visible)
	_assert_group_is_clean("one band")
	await h._save("production_one_band")

	# The rail's contract: every item in the ledger has a tile, including one held at 0.
	var keys := _rail_keys()
	h._assert_hud("the rail lists the ledger's goods — a held-at-zero item keeps its tile (%d tiles)" % keys.size(),
		keys.size() >= 6)
	h._assert_hud("the rail's goods include baskets", keys.has(PICKED_GOOD))
	_assert_made_per_turn_is_published_only(bands)

	h._hud.production()._on_good_picked(PICKED_GOOD)
	await h._settle()
	h._assert_hud("picking a good lights its tile and shows its view", _controller().picked_good() == PICKED_GOOD
		and _controller().good_view().visible and not _controller().place_view().visible)
	h._assert_hud("the map is told which bands make it (the focus set carries the working bench)",
		_focus_making.size() == 1)
	await h._save("production_good")

	h._hud.production()._on_place_opened(FIRST_ENTITY)
	await h._settle()
	h._assert_hud("a bench row opens its place, with a back link to the good",
		_controller().open_entity() == FIRST_ENTITY and _controller().place_view().visible)
	h._assert_hud("…and the map is told which bench is open", _focus_open == FIRST_ENTITY)
	await h._save("production_place")
	h._hud.production()._on_back_requested()
	await h._settle()
	h._assert_hud("the back link returns to the good", _controller().good_view().visible)

# ---- a tribe -----------------------------------------------------------------------------------------

func _scope_states() -> void:
	var bands := _bands(WHOLE_PEOPLE_BANDS if false else 6, true)
	_feed(bands)
	_set_channel("")
	h._assert_hud("choosing another overlay closes the panels", not _controller().is_open() and not _controller().is_showing())
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._assert_hud("with several bands the opening scope is the whole people",
		ProductionScope.kind_of(_controller().scope()) == ProductionScope.KIND_WHOLE)
	h._hud.production()._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	h._assert_hud("a tribe scope is the tribe's members only",
		ProductionScope.members(_controller().scope(), _controller()._bands()).size() == TRIBE_BANDS)
	h._assert_hud("a tribe scope's detail is the benches list, with the for-the-tribe tag on a bench making something for it",
		_controller().bench_list().visible and _find_text(_controller().bench_list(), HudProductionVocab.FOR_TRIBE_TAG))
	h._assert_hud("…and the tribe view's own line for it still appears ('x ×n — making')",
		_find_text(_controller().bench_list(), " — making"))
	h._assert_hud("…and no 'nothing for the tribe' filler line does",
		not _find_text(_controller().bench_list(), "nothing for the tribe"))
	await h._save("production_tribe")

	var walked: Dictionary = ProductionScope.walk(ProductionScope.whole(), _controller()._bands(), 1)
	h._assert_hud("▸ from the whole people steps to the first tribe", ProductionScope.is_tribe(walked))
	var back: Dictionary = ProductionScope.walk(ProductionScope.whole(), _controller()._bands(), -1)
	h._assert_hud("◂ from the whole people wraps to the last entry", not ProductionScope.same(back, ProductionScope.whole()))

	# Selecting an own band on the map scopes to it and opens its bench; deselecting leaves the scope.
	var picked := bands[4] as Dictionary
	h._hud.show_unit_selection(picked)
	await h._settle()
	h._assert_hud("selecting an own band on the map scopes to that band and opens its bench",
		ProductionScope.is_band(_controller().scope()) and _controller().open_entity() == int(picked["entity"]))
	h._hud.clear_selection()
	await h._settle()
	h._assert_hud("deselecting does not reset the scope", ProductionScope.is_band(_controller().scope()))
	await h._save("production_selected_band")

# ---- the whole people, 28 bands ------------------------------------------------------------------------

func _whole_people_states() -> void:
	var bands := _bands(WHOLE_PEOPLE_BANDS, true)
	_feed(bands)
	h._hud.production()._set_scope(ProductionScope.whole())
	h._hud.production()._picked = ""
	await h._settle()
	h._assert_hud("whole people, no good picked: the right panel lists the benches (%d rows)" % WHOLE_PEOPLE_BANDS,
		_controller().bench_list().visible and _count_cards() == WHOLE_PEOPLE_BANDS)
	await _tribe_group_claims(bands)
	h._assert_hud("…and a whole-people list carries no for-the-tribe tag", not _find_text(_controller().bench_list(), HudProductionVocab.FOR_TRIBE_TAG))
	await h._save("production_whole_benches")
	h._hud.production()._on_good_picked(PICKED_GOOD)
	await h._settle()
	h._assert_hud("28 bands: the whole people is scoped (%d bands)" % bands.size(),
		ProductionScope.kind_of(_controller().scope()) == ProductionScope.KIND_WHOLE
			and ProductionScope.members(_controller().scope(), _controller()._bands()).size() == WHOLE_PEOPLE_BANDS)
	_assert_group_is_clean("28 bands")
	var making: Array = ProductionModel.making_entities(PICKED_GOOD, bands, _controller()._book)
	h._assert_hud("the focus set is exactly the bands whose bench makes the good (%d)" % making.size(),
		_focus_making.size() == making.size() and making.size() == int(ceil(WHOLE_PEOPLE_BANDS / 4.0)))
	await h._save("production_whole_28")

	# Per-turn sums: the good's summed rate is each making band's published rate_per_turn / work * output.
	var groups := ProductionModel.rail_groups(bands, _controller()._book)
	var good := ProductionModel.good_in(groups, PICKED_GOOD)
	var one := ProductionModel.good_in(ProductionModel.rail_groups([bands[0]], _controller()._book), PICKED_GOOD)
	h._assert_hud("the whole people makes %d times what one working band makes (%.2f vs %.2f a turn)"
			% [making.size(), float(good["per_turn"]), float(one["per_turn"])],
		is_equal_approx(float(good["per_turn"]), float(one["per_turn"]) * making.size()))

	# The scope dropdown, opened.
	var picker := _find_option_button(_controller().strip())
	h._assert_hud("the strip carries a scope dropdown", picker != null)
	if picker != null:
		picker.get_popup().popup()
		await h._settle()
		await h._save("production_scope_dropdown")
		picker.get_popup().hide()
		await h._settle()

# ---- the benches list under its tribes ----------------------------------------------------------------

func _cards_of(root: Node) -> Array:
	return root.find_children("*", "Control", true, false).filter(func(node: Node) -> bool:
		return node.has_meta(HudProductionVocab.BENCH_CARD_META))

func _count_cards() -> int:
	return _cards_of(_controller().bench_list()).size()

## No card shares a line with another.
func _cards_in_one_column() -> bool:
	var foot := -INF
	for card in _cards_of(_controller().bench_list()):
		var rect := (card as Control).get_global_rect()
		if rect.position.y < foot:
			return false
		foot = rect.end.y
	return true

## The whole people's list matches the bar's picker: a heading per tribe, its members under it, lone bands after.
func _tribe_group_claims(bands: Array) -> void:
	var list := _controller().bench_list()
	var head := _by_meta(list, HudProductionVocab.TRIBE_HEAD_META, TRIBE_ID)
	h._assert_hud("benches list: one heading for the one tribe, with its name, its chief and its own counts",
		_count_meta(list, HudProductionVocab.TRIBE_HEAD_META) == 1 and head != null and _find_text(head, TRIBE_NAME)
			and _marks_in(head).size() == 1 and _find_text(head, ProductionBenchListView.summary_text(bands.slice(0, TRIBE_BANDS))))
	var group := head.get_parent()
	var inside: Array = _cards_of(group).map(func(card: Node) -> int: return int(card.get_meta(HudProductionVocab.BENCH_CARD_META)))
	inside.sort()
	h._assert_hud("benches list: exactly the tribe's bands stand under it (%s)" % [inside],
		inside == range(FIRST_ENTITY, FIRST_ENTITY + TRIBE_BANDS))
	var member := _cards_of(group)[0] as Control
	var lone := _by_meta(list, HudProductionVocab.BENCH_CARD_META, FIRST_ENTITY + TRIBE_BANDS)
	h._assert_hud("benches list: a member is set in from its heading; a lone band is not, and comes after",
		is_equal_approx(member.get_global_rect().position.x, head.get_global_rect().position.x + HudProductionVocab.TRIBE_MEMBER_INDENT)
			and is_equal_approx(lone.get_global_rect().position.x, head.get_global_rect().position.x)
			and lone.get_global_rect().position.y > (group as Control).get_global_rect().end.y)
	await _press(head)
	h._assert_hud("benches list: pressing the heading scopes to that tribe",
		ProductionScope.same(_controller().scope(), ProductionScope.of_tribe(TRIBE_ID)))
	_controller()._set_scope(ProductionScope.whole())
	await h._settle()

# ---- the real window sizes ------------------------------------------------------------------------------

## The group rendered in a window of each of the three real sizes, with the HUD's own neighbours showing:
## the selection card (left column), a right-dock card and the corner. Nothing of the group may
## overlap any of them, and the widths are the fixed ones wherever the room allows.
func _real_size_states() -> void:
	h._hud.production()._on_good_picked(PICKED_GOOD)
	WorldFx.occupy_right_dock(h._hud, true)
	for size in WINDOW_SIZES:
		var tag := "%dx%d" % [int(size.x), int(size.y)]
		h._canvas_size = Vector2i(int(size.x), int(size.y))
		await h._settle()
		await h._settle()
		_assert_group_is_clean(tag)
		var rects := _rects()
		var neighbours := {
			"left column": h._hud.left_dock_region, "right column": h._hud.right_dock_region,
			"corner": h._hud.corner}
		var overlaps: Array[String] = []
		for key in rects:
			for neighbour in neighbours:
				if (neighbours[neighbour] as Control).is_visible_in_tree() \
						and (rects[key] as Rect2).intersects((neighbours[neighbour] as Control).get_global_rect()):
					overlaps.append("%s/%s" % [key, neighbour])
		h._assert_hud("%s: the group overlaps none of the selection card's column, the right dock or the corner%s"
			% [tag, "" if overlaps.is_empty() else " — " + ", ".join(overlaps)], overlaps.is_empty())
		var window_rect: Rect2 = h.get_viewport().get_visible_rect()
		h._assert_hud("%s: the window really is that size (%s)" % [tag, window_rect.size],
			h.get_window().size == h._canvas_size)
		await h._save("production_%s" % tag)
	WorldFx.occupy_right_dock(h._hud, false)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- ✕, Esc and the stage -----------------------------------------------------------------------------

const PRODUCTION := HudStageVocab.ID_PRODUCTION
const STAGE_QUESTION := "production_preview_question"

func _tabs() -> Array:
	return h._hud.stage().history_ids()

func _on_top(id: String) -> bool:
	return h._hud.stage().is_showing(id)

func _strip_back() -> void:
	(h._hud.stage().strip().find_child("StageBack", true, false) as Button).pressed.emit()
	await h._settle()

func _close_and_stage_states() -> void:
	var stage: StageController = h._hud.stage()
	var before := _close_requests
	var close_button := _find_button_with_text(_controller().strip(), HudProductionVocab.CLOSE_GLYPH)
	h._assert_hud("the menu carries a ✕", close_button != null)
	if close_button != null:
		close_button.pressed.emit()
	await h._settle()
	h._assert_hud("✕ asks the owner to clear the overlay, once, and the tab goes with it",
		_close_requests == before + 1 and not _controller().is_open() and _rects().is_empty() and _tabs().is_empty())

	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._assert_hud("choosing the channel again puts the tab back, in front", _controller().is_showing() and _tabs() == [PRODUCTION])
	h._assert_hud("Esc with the tab held is the stage's Back",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, false, h._hud.is_stage_open())
			== MAIN_SCRIPT.ESC_STAGE_BACK)
	h._hud.stage_back()
	await h._settle()
	h._assert_hud("Back on the only tab closes it the same one path: one request, channel cleared, tab gone",
		_close_requests == before + 2 and not _controller().is_open() and _channel == "" and _tabs().is_empty())

	# --- with another screen already up -----------------------------------------------------------------
	var band: Dictionary = _controller()._bands()[0] if not _controller()._bands().is_empty() else {}
	var opener := func() -> void: _set_channel(OverlayChannels.PRODUCTION_KEY)
	h._hud.production_open_requested.connect(opener)
	h._hud.open_knowledge_panel()
	await h._settle()
	var knowledge := HudStageVocab.ID_KNOWLEDGE
	before = _close_requests
	_controller().launch(band)
	await h._settle()
	h._assert_hud("⚒ with the knowledge screen up: Production shows, both tabs held",
		_controller().is_showing() and _tabs() == [knowledge, PRODUCTION] and _on_top(PRODUCTION))
	var scope := _controller().scope()

	await _strip_back()
	h._assert_hud("strip Back from Production returns to the other tab and the channel stays on",
		_on_top(knowledge) and _controller().is_open() and _channel == OverlayChannels.PRODUCTION_KEY
			and not _controller().is_showing() and _rects().is_empty() and _close_requests == before)
	h._assert_hud("…with the map's scope and outlines untouched", ProductionScope.same(_controller().scope(), scope)
		and _focus_open == int(band["entity"]))
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._assert_hud("the channel stated again changes nothing", _on_top(knowledge) and _tabs().size() == 2)
	_controller().launch(band)
	await h._settle()
	h._assert_hud("⚒ while Production is behind brings it forward, still open, nothing closed",
		_controller().is_showing() and _close_requests == before)

	_controller().launch(band)
	await h._settle()
	h._assert_hud("⚒ while it shows that scope closes it: channel cleared, one close request, the other screen left",
		not _controller().is_open() and _channel == "" and _close_requests == before + 1
			and _tabs() == [knowledge] and _on_top(knowledge))

	_controller().launch(band)
	await h._settle()
	before = _close_requests
	_set_channel("")
	await h._settle()
	h._assert_hud("the channel switched off elsewhere takes the tab and shows the other screen, asking nothing",
		_tabs() == [knowledge] and _on_top(knowledge) and _close_requests == before)
	h._hud.close_knowledge_panel()
	await h._settle()

	h._hud.order_of_battle().open_view()
	await h._settle()
	_controller().launch(band)
	await h._settle()
	await h._settle()
	h._assert_hud("⚒ with the order of battle up: Production shows, both tabs held",
		_controller().is_showing() and _tabs() == [HudStageVocab.ID_ARMY, PRODUCTION])
	_assert_group_is_clean("over the order of battle")
	await h._save("production_on_stage")

	var asked := [0]
	var question := Control.new()
	var took: bool = stage.ask(STAGE_QUESTION, question, "A question", func() -> void: asked[0] += 1, func() -> void: pass)
	h._assert_hud("a question asked while Production shows waits",
		not took and asked[0] == 0 and stage.is_waiting(STAGE_QUESTION) and _controller().is_showing())
	stage.withdraw(STAGE_QUESTION)
	question.queue_free()

	stage.set_suspended(true)
	h._assert_hud("a map pick steps the menu aside", not _controller().is_showing() and _controller().is_open() and _rects().is_empty())
	stage.set_suspended(false)
	await h._settle()
	h._assert_hud("…and it returns", _controller().is_showing())
	h._hud.order_of_battle().close()
	await h._settle()
	h._assert_hud("the other screen closing leaves Production alone on the stage", _tabs() == [PRODUCTION] and _controller().is_showing())
	h._hud.production_open_requested.disconnect(opener)

	# A click beside the menu reaches the map; a click on the menu does not.
	var rects := _rects()
	var gap := _gap_point(rects)
	h._assert_hud("precondition: open canvas reaches the map's input path, so the probe can see a miss",
		await _press_reaches_map(_to_window(gap)))
	h._assert_hud("a press beside the menu reaches the map (at %s)" % gap,
		await _press_reaches_map(_to_window(gap)))
	var on_menu: Rect2 = rects[ProductionLayout.KEY_MENU]
	h._assert_hud("a press ON the menu does not", not await _press_reaches_map(_to_window(on_menu.get_center())))
	var on_bar: Rect2 = _menu().bar_slot().get_global_rect()
	h._assert_hud("a press ON the bar does not", not await _press_reaches_map(_to_window(on_bar.get_center())))

# ---- the layout, at the three window sizes -------------------------------------------------------------

func _layout_claims() -> void:
	var widths: Array[float] = []
	for size in WINDOW_SIZES:
		var room := Rect2(Vector2.ZERO, Vector2(size.x - LATERAL_COLUMNS_WIDTH, size.y - BOTTOM_BAR_HEIGHT))
		var goods_open := true
		var wanted := ProductionLayout.menu_wanted_width(goods_open)
		var laid := ProductionLayout.compute(room, goods_open)
		var menu: Rect2 = laid[ProductionLayout.KEY_MENU]
		var tag := "%dx%d" % [int(size.x), int(size.y)]
		widths.append(menu.size.x)
		h._assert_hud("%s: the menu is inside the room" % tag, room.encloses(menu))
		h._assert_hud("%s: the menu is centred in the room, margin down (%.0f)" % [tag, menu.position.x],
			absf(menu.get_center().x - room.get_center().x) <= 1.0 and is_equal_approx(menu.position.y, HudProductionVocab.EDGE_MARGIN))
		var folded: Rect2 = ProductionLayout.compute(room, false)[ProductionLayout.KEY_MENU]
		h._assert_hud("%s: folding the goods leaves its left edge where it was (%.0f)" % [tag, folded.position.x],
			folded.position == menu.position and folded.size.x <= menu.size.x)
		h._assert_hud("%s: its width is what the bench rows need at full, shrunk only when the room is short (%.0f of %.0f)" % [tag, menu.size.x, wanted],
			is_equal_approx(menu.size.x, minf(wanted, room.size.x - 2.0 * HudProductionVocab.EDGE_MARGIN)))
		h._assert_hud("%s: …and never under the floor (%.0f) unless the room itself is smaller" % [tag, ProductionLayout.menu_min_width(goods_open)],
			menu.size.x >= minf(ProductionLayout.menu_min_width(goods_open), room.size.x - 2.0 * HudProductionVocab.EDGE_MARGIN) - EDGE_EPSILON)
		h._assert_hud("%s: the map is open on both sides of it" % tag,
			menu.position.x > room.position.x and menu.end.x < room.end.x)
	var big := ProductionLayout.compute(Rect2(Vector2.ZERO, Vector2(PLAYER_ROOM_WIDTH, 1050.0 - BOTTOM_BAR_HEIGHT)), true)
	h._assert_hud("3840x1050: the full-row width, one panel, the rest open map",
		is_equal_approx((big[ProductionLayout.KEY_MENU] as Rect2).size.x, ProductionLayout.menu_wanted_width(true)))
	var floor_width := ProductionLayout.menu_min_width(false)
	var tiny := ProductionLayout.compute(Rect2(Vector2.ZERO, Vector2(floor_width + 2.0 * HudProductionVocab.EDGE_MARGIN, 600.0)), false)
	h._assert_hud("a room only the folded floor wide gives the menu the floor",
		is_equal_approx((tiny[ProductionLayout.KEY_MENU] as Rect2).size.x, floor_width))
	var narrow := Rect2(Vector2.ZERO, Vector2(NARROW_STAGE_WIDTH, 800.0))
	h._assert_hud("the narrow stage holds one column, and the menu takes all of it",
		ProductionLayout.one_column(narrow) and is_equal_approx((ProductionLayout.compute(narrow, true)[ProductionLayout.KEY_MENU] as Rect2).size.x,
			NARROW_STAGE_WIDTH - 2.0 * HudProductionVocab.EDGE_MARGIN))
	h._assert_hud("a 1920x1080 window's stage holds both columns",
		not ProductionLayout.one_column(Rect2(Vector2.ZERO, Vector2(REAL_STAGE_WIDTH, 800.0))))
	h._assert_hud("a room with no size gives no menu", (ProductionLayout.compute(Rect2(), true)[ProductionLayout.KEY_MENU] as Rect2).size == Vector2.ZERO)

# ---- the marks' model ----------------------------------------------------------------------------------

## A stand-in for the map: `ProductionMarksRenderer.camps()` reads only `units`.
class StubView extends Node:
	var units: Array = []

func _marks_claims() -> void:
	var view := StubView.new()
	var bands := _bands(8)
	# Two bands share a hex, and one unit is another people's: it must not be outlined.
	(bands[5] as Dictionary)["pos"] = (bands[4] as Dictionary)["pos"]
	var foreign := _band(40)
	foreign["faction"] = 1
	view.units = bands + [foreign]
	var marks := ProductionMarksRenderer.new(view)
	var camps := marks.camps()
	h._assert_hud("the marks outline the player's camps only, one per hex (%d camps for %d own bands on %d hexes)"
			% [camps.size(), bands.size(), bands.size() - 1],
		camps.size() == bands.size() - 1)
	var model_counts := _model_counts(bands)
	h._assert_hud("the marks' state counts match the model's, state by state",
		_camp_counts_match(camps, model_counts))
	var merged: Dictionary = {}
	for camp in camps:
		if camp["pos"] == Vector2i(int((bands[4] as Dictionary)["pos"][0]), int((bands[4] as Dictionary)["pos"][1])):
			merged = camp
	h._assert_hud("two bands on one hex merge into ONE outline carrying both benches", int(merged.get("benched", 0)) == 2)
	var segments := ProductionMarksRenderer.segments_of(merged)
	var span := 0.0
	for segment in segments:
		span += float(segment["u1"]) - float(segment["u0"])
	h._assert_hud("a camp's segments cover its perimeter in proportion to its orders (%.2f of the loop, gaps aside)" % span,
		span > 0.9 and span <= 1.0)
	var idle := {}
	for camp in camps:
		if ProductionMarksRenderer.total_orders(camp) == 0:
			idle = camp
	h._assert_hud("a bench with nothing queued has no segments — it draws as one faint whole outline",
		not idle.is_empty() and ProductionMarksRenderer.segments_of(idle).is_empty())
	# THE DELIBERATE BREAK: flip one order's severity on the unit the renderer reads; the model's counts,
	# taken before, must no longer match. A comparison that cannot fail proves nothing.
	var broken: Array = bands.duplicate(true)
	var bench: Dictionary = (broken[1] as Dictionary)["bench"]
	(bench["orders"][0] as Dictionary)["blocked_severity"] = ""
	view.units = broken
	h._assert_hud("DELIBERATE BREAK: a unit whose order state was flipped no longer matches the model's counts",
		not _camp_counts_match(ProductionMarksRenderer.new(view).camps(), model_counts))
	view.free()

func _model_counts(bands: Array) -> Dictionary:
	var by_hex: Dictionary = {}
	for band in bands:
		var pos: Array = (band as Dictionary)["pos"]
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var counts: Dictionary = by_hex.get(tile, {&"working": 0, &"queued": 0, &"short_input": 0, &"short_hands": 0})
		var these := ProductionStates.counts_of_band(band)
		for state in these:
			counts[state] = int(counts[state]) + int(these[state])
		by_hex[tile] = counts
	return by_hex

func _camp_counts_match(camps: Array, model: Dictionary) -> bool:
	if camps.size() != model.size():
		return false
	for camp in camps:
		var want: Dictionary = model.get(camp["pos"], {})
		for state in ProductionStates.ORDER_STATES:
			if int((camp["counts"] as Dictionary)[state]) != int(want.get(state, -1)):
				return false
	return true

# ---- with the band dock -------------------------------------------------------------------------------

func _dock_states() -> void:
	_feed(_bands(WHOLE_PEOPLE_BANDS, true))
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, RESERVED_LEFT_WIDTH)
	await h._settle()
	var left_edge: float = h.get_viewport().get_visible_rect().position.x + RESERVED_LEFT_WIDTH
	_assert_group_is_clean("band dock left")
	for key in _rects():
		h._assert_hud("dock left: the %s clears the docked panel" % key, (_rects()[key] as Rect2).position.x >= left_edge - EDGE_EPSILON)
	await h._save("production_dock_left")
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, 0.0)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)
	await h._settle()
	var bottom_edge: float = h.get_viewport().get_visible_rect().end.y - RESERVED_BOTTOM_HEIGHT
	_assert_group_is_clean("band dock bottom")
	for key in _rects():
		h._assert_hud("dock bottom: the %s clears the docked panel" % key, (_rects()[key] as Rect2).end.y <= bottom_edge + EDGE_EPSILON)
	await h._save("production_dock_bottom")
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)
	await h._settle()

# ---- claims ---------------------------------------------------------------------------------------

## The group is whole, inside the stage's room and its three panels do not overlap.
func _assert_group_is_clean(tag: String) -> void:
	var rects := _rects()
	var stage: Rect2 = h._hud.stage().region().get_global_rect()
	var inside := true
	var outside: Array[String] = []
	for key in rects:
		if not stage.grow(EDGE_EPSILON).encloses(rects[key]):
			outside.append("%s %s vs stage %s" % [key, rects[key], stage])
		inside = inside and stage.grow(EDGE_EPSILON).encloses(rects[key])
	h._assert_hud("%s: every panel is inside the stage's room %s" % [tag, outside], inside and not rects.is_empty())
	var names := rects.keys()
	var clear := true
	for i in range(names.size()):
		for j in range(i + 1, names.size()):
			clear = clear and not (rects[names[i]] as Rect2).intersects(rects[names[j]])
	h._assert_hud("%s: the panels clear each other" % tag, clear)

## Every per-turn figure on a tile comes from a published field: the working order's rate over its work,
## nothing else. A bench with no orders and no income shows no `+n` on any tile.
func _assert_made_per_turn_is_published_only(bands: Array) -> void:
	var flows := ProductionModel.flows(bands)
	var published := 0.0
	for row in bands[0][HudStoresVocab.KEY_ROWS]:
		for flow in row["made"]:
			published += float(flow["amount"])
	var summed := 0.0
	for key in flows:
		summed += float((flows[key] as Dictionary)[HudProductionVocab.TOTAL])
	h._assert_hud("what the scope makes a turn is its store rows' made figures and nothing else (%.3f vs %.3f)"
		% [summed, published], published > 0.0 and is_equal_approx(summed, published))
	h._assert_hud("a band with no store rows makes and uses nothing, whatever its bench holds",
		ProductionModel.flows([_band(0)]).is_empty())

func _rail_keys() -> Array:
	var keys: Array = []
	var groups := ProductionModel.rail_groups(_controller()._members_for_harness(), _controller()._book)
	for group in groups:
		for good in group["goods"]:
			keys.append(String(good["key"]))
	return keys

func _find_text(root: Node, needle: String) -> bool:
	if root is Label and (root as Label).text.contains(needle):
		return true
	for child in root.get_children():
		if _find_text(child, needle):
			return true
	return false

## True when a place view carries a Kits caption (the retired status section), in either case.
func _has_kits_section(view: Node) -> bool:
	return _find_text(view, HudCraftingVocab.KITS_HEAD) or _find_text(view, HudCraftingVocab.KITS_HEAD.to_upper())

func _find_option_button(root: Node) -> OptionButton:
	if root is OptionButton:
		return root
	for child in root.get_children():
		var found := _find_option_button(child)
		if found != null:
			return found
	return null

func _find_button_with_text(root: Node, text: String) -> Button:
	if root is Button and (root as Button).text == text:
		return root
	for child in root.get_children():
		var found := _find_button_with_text(child, text)
		if found != null:
			return found
	return null

## A point on open map: just right of the menu, halfway down it.
func _gap_point(rects: Dictionary) -> Vector2:
	var menu: Rect2 = rects[ProductionLayout.KEY_MENU]
	return Vector2(menu.end.x + HudProductionVocab.EDGE_MARGIN * 0.5, menu.position.y + menu.size.y * 0.5)

func _press_reaches_map(window_point: Vector2) -> bool:
	h._unhandled_press_seen = false
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = window_point
	h.get_viewport().push_input(press)
	await h.get_tree().process_frame
	return h._unhandled_press_seen

func _to_window(canvas_point: Vector2) -> Vector2:
	return InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), canvas_point)

func _leave_clean() -> void:
	_set_channel("")
	h._hud.stage().reset()
	h._hud.update_band_alerts([])

# ---- the bench's controls, driven as real pointer input -------------------------------------------------

## What each press must have sent, as the LINE the socket sees — every verb through `Main`'s own formatter.
func _bench_control_states() -> void:
	var band := _fx._queued_band()
	var entity := int(band.get("entity", -1))
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	_feed([band])
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._hud.production()._on_place_opened(entity)
	await h._settle()
	var view := _controller().place_view()
	h._assert_hud("bench controls — the band's place is up", view.visible)
	await h._save("production_bench_controls")

	await _press(_row_at(view, band, 0))
	var lines: Array = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 0))
	h._assert_hud("bench controls — the head's + asks for one more (%s)" % [lines],
		lines == ["bench_order_count %d %d order 0 count %d" % [faction, band_id, CraftingFixtures.QUEUE_HEAD_COUNT + 1]])
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_DECREMENT_META, 0))
	h._assert_hud("bench controls — the head's − asks for one fewer (%s)" % [lines],
		lines == ["bench_order_count %d %d order 0 count %d" % [faction, band_id, CraftingFixtures.QUEUE_HEAD_COUNT - 1]])
	await _held_plus_through_a_shift(view, band, faction, band_id)
	await _press(_row_at(view, band, 0))
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, CraftingFixtures.QUEUE_WAITING_INDEX))
	h._assert_hud("bench controls — a waiting order's ↑ raises it by its own index (%s)" % [lines],
		lines == ["bench_raise %d %d order %d" % [faction, band_id, CraftingFixtures.QUEUE_WAITING_INDEX]])
	h._assert_hud("bench controls — the head has no live ↑",
		(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 0)) == null)
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_REMOVE_META, CraftingFixtures.QUEUE_PAUSED_INDEX))
	h._assert_hud("bench controls — an order's ✕ removes it by its own index (%s)" % [lines],
		lines == ["bench_remove %d %d order %d" % [faction, band_id, CraftingFixtures.QUEUE_PAUSED_INDEX]])

	# The rank: an open order shows its three levels directly, a rung sends the level for that order.
	await _press(_row_at(view, band, 1))
	var rung := _rung(view, HudWorkVocab.WORK_PRIORITY_LOW)
	h._assert_hud("bench controls — an open order shows its priority choice with no extra press", rung != null)
	await h._save("production_bench_priority")
	lines = await _lines_from(rung)
	h._assert_hud("bench controls — a rung sends that level for that order (%s)" % [lines],
		lines == ["bench_priority %d %d order 1 low" % [faction, band_id]])

	# Suggested: a single recipe queues its whole count; several open a picker that survives a refresh.
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.SUGGESTION_QUEUE_META, "sled"))
	h._assert_hud("bench controls — a single-recipe suggestion queues its WHOLE count (%s)" % [lines],
		lines == ["bench_enqueue %d %d recipe sled count %d" % [faction, band_id, CraftingFixtures.SUGGEST_SLED_COUNT]])
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.SUGGESTION_QUEUE_META, "spears"))
	var start := _by_meta(view, HudCraftingVocab.PICKER_START_META, "Spears")
	h._assert_hud("bench controls — a two-recipe suggestion's Queue opens the picker and sends nothing (%s)" % [lines],
		lines.is_empty() and start != null)
	var detail_scroll: ScrollContainer = _menu().scroll()
	detail_scroll.scroll_vertical = int(detail_scroll.get_v_scroll_bar().max_value)
	await h.get_tree().process_frame
	var scrolled_to := detail_scroll.scroll_vertical
	_feed([band])
	h._hud.production().refresh_snapshot()
	await h._settle()
	h._assert_hud("bench controls — a snapshot refresh keeps the scroll place (%d)" % scrolled_to,
		scrolled_to > 0 and detail_scroll.scroll_vertical == scrolled_to)
	start = _by_meta(view, HudCraftingVocab.PICKER_START_META, "Spears")
	h._assert_hud("bench controls — an open picker survives a snapshot refresh", start != null)
	await h._save("production_make_picker")
	lines = await _lines_from(start)
	h._assert_hud("bench controls — Start queues the chosen recipe at the suggestion's count (%s)" % [lines],
		lines == ["bench_enqueue %d %d recipe %s count %d" % [faction, band_id, CraftingFixtures.SPEARS_FLINT_RECIPE,
			CraftingFixtures.SUGGEST_SPEARS_COUNT]])

	# Auto and Skip: a waiting auto head over a shortage.
	var auto_band := _fx._queued_band()
	var bench: Dictionary = auto_band["bench"]
	bench["auto"] = true
	var orders: Array = bench["orders"]
	(orders[0] as Dictionary)["auto"] = true
	(orders[0] as Dictionary)["blocked_reason"] = "Short 0.6 fibre"
	(orders[0] as Dictionary)["blocked_reasons"] = ["Short 0.6 fibre"]
	(orders[0] as Dictionary)["blocked_severity"] = HudCraftingVocab.SEVERITY_DANGER
	_feed([auto_band])
	await h._settle()
	await _press(_row_at(view, auto_band, 0))
	var skip := _by_meta(view, HudCraftingVocab.AUTO_SKIP_META, true)
	h._assert_hud("bench controls — Skip is the amber link, underlined as the bench has always drawn it",
		skip is Button and (skip as Button).get_theme_color("font_color") == HudStyle.WARN
			and (skip as Button).text == HudCraftingVocab.AUTO_SKIP_LINK)
	var skip_lines := await _verb_lines(skip, "skip")
	h._assert_hud("bench controls — Skip is offered on a waiting auto head and sends bench_auto_skip (%s)" % [skip_lines],
		skip_lines == ["bench_auto_skip %d %d" % [faction, band_id]])
	var off_lines := await _verb_lines(_by_meta(view, HudCraftingVocab.BENCH_AUTO_SWITCH_META, true), "auto")
	h._assert_hud("bench controls — the Auto switch asks for the opposite state (%s)" % [off_lines],
		off_lines == ["bench_auto %d %d off" % [faction, band_id]])
	await h._save("production_bench_auto")
	_feed([band])

## A `+` held while the head finishes goes on counting the order under the finger, now first in the queue, and
## sends nothing for the order that moved into its place.
func _held_plus_through_a_shift(view: Control, band: Dictionary, faction: int, band_id: int) -> void:
	var plus := _by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, CraftingFixtures.QUEUE_PAUSED_INDEX)
	var viewport: Viewport = h.get_viewport()
	var at := _to_window(plus.get_global_rect().get_center())
	var shifted := band.duplicate(true)
	((shifted["bench"] as Dictionary)["orders"] as Array).remove_at(0)
	InputProbe.hover(viewport, at)
	await h.get_tree().process_frame
	var recording := _begin_lines()
	InputProbe.press_left(viewport, at)
	await h.get_tree().process_frame
	_feed([shifted])
	h._hud.production().refresh_snapshot()
	await h._settle()
	StepControl.advance(float(StepControl.PACES[1]["after"]))
	InputProbe.release_left(viewport, at)
	await h._settle()
	var lines: Array = _end_lines(recording)
	var wanted := "bench_order_count %d %d order 0 count " % [faction, band_id]
	h._assert_hud("bench controls — a held + stays with its order when the queue shifts (%s)" % [lines],
		lines.size() == 1 and String(lines[0]).begins_with(wanted))
	_feed([band])
	h._hud.production().refresh_snapshot()
	await h._settle()
	await _press(_row_at(view, band, 0))


## Kits, the kit order box and the good view's Make, each driven by real pointer input.
func _kit_and_make_states() -> void:
	h._hud.update_crafting_catalogues(_fx._materials(), _fx._characteristic_bands(),
		FixturesProduction.three_basket_book(_fx), _fx._craft_knowledge())
	var band := FixturesProduction.busy_band(_fx)
	var entity := int(band.get("entity", -1))
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	h._hud.update_band_alerts([band])
	h._hud.production()._on_place_opened(entity)
	await h._settle()
	var view: Control = _controller().place_view()
	var kit := CraftingFixtures.KIT_STALKING
	h._assert_hud("kits — the bench has ONE Make, no Outfit, and the page has no Kits section",
		_count_meta(view, HudProductionVocab.PLACE_MAKE_META) == 1 and not _find_text(view, "Outfit")
			and not _has_kits_section(view))
	var kit_key := ProductionPlaceView._kit_key(CraftingFixtures.KIT_ORDER_ID)
	h._assert_hud("kits — the kit order is ONE row like an item's, closed, with no WORKING label",
		_by_meta(view, HudCraftingVocab.KIT_ORDER_BOX_META, CraftingFixtures.KIT_ORDER_ID) != null
			and _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) != null
			and _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) == null
			and not _find_text(view, "WORKING") and not _find_text(view, "WAITING") and not _find_text(view, "QUEUED"))
	await _save_at_sizes("production_busy_bench")
	var lines: Array = await _lines_from(_by_meta(view, HudCraftingVocab.KIT_ORDER_RAISE_META, CraftingFixtures.KIT_ORDER_ID))
	h._assert_hud("kits — the kit order's ↑ raises the whole kit (%s)" % [lines],
		lines == ["bench_raise_kit %d %d kit_order %d" % [faction, band_id, CraftingFixtures.KIT_ORDER_ID]])
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.KIT_ORDER_REMOVE_META, CraftingFixtures.KIT_ORDER_ID))
	h._assert_hud("kits — the kit order's ✕ removes the whole kit (%s)" % [lines],
		lines == ["bench_remove_kit %d %d kit_order %d" % [faction, band_id, CraftingFixtures.KIT_ORDER_ID]])
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
	h._assert_hud("kits — pressing the kit row opens its parts as the same rows",
		_by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) != null)
	await _save_at_sizes("production_kit_parts")
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
	h._assert_hud("kits — pressing it again closes the parts",
		_by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) == null)

	await _open_make_list()
	await _open_tile("kit:" + kit)
	view = _controller().make_view()
	h._assert_hud("kits — Make, then the kit's tile, opens the picker at one kit, its − dead (a dead button is not pressable by meta)",
		_by_meta(view, HudCraftingVocab.KIT_PICKER_META, kit) != null
			and _by_meta(view, HudCraftingVocab.KIT_PICKER_FACE_META, 1) != null
			and _by_meta(view, HudCraftingVocab.KIT_PICKER_MINUS_META, kit) == null)
	await _press(_by_meta(view, HudCraftingVocab.KIT_PICKER_PLUS_META, kit))
	await _press(_by_meta(view, HudCraftingVocab.KIT_PICKER_PLUS_META, kit))
	h._assert_hud("kits — + twice reads three kits",
		_by_meta(view, HudCraftingVocab.KIT_PICKER_FACE_META, 3) != null)
	await _press(_by_meta(view, HudCraftingVocab.KIT_PICKER_PLUS_META, kit), true)
	h._assert_hud("kits — Shift and a click on + adds ten",
		_by_meta(view, HudCraftingVocab.KIT_PICKER_FACE_META, 3 + StepControl.step_for(KEY_MASK_SHIFT)) != null)
	await _press(_by_meta(view, HudCraftingVocab.KIT_PICKER_MINUS_META, kit), true)
	h._assert_hud("kits — …and on − takes ten off",
		_by_meta(view, HudCraftingVocab.KIT_PICKER_FACE_META, 3) != null)
	h._hud.production().refresh_snapshot()
	await h._settle()
	h._assert_hud("kits — a refresh keeps the open picker and its count",
		_by_meta(view, HudCraftingVocab.KIT_PICKER_FACE_META, 3) != null)
	await _click_recipe_row(_by_meta(view, HudCraftingVocab.KIT_PICKER_RADIO_META, CraftingFixtures.SLED_FRAMED_RECIPE))
	var framed := _by_meta(view, HudCraftingVocab.KIT_PICKER_RADIO_META, CraftingFixtures.SLED_FRAMED_RECIPE) as CheckBox
	h._assert_hud("kits — a click on a recipe's cost, not only its radio, picks that recipe",
		framed != null and framed.button_pressed)
	_recipe_cost_claims("kits", view)
	await _save_at_sizes("production_kit_picker", view)
	view = _controller().make_view()
	var start_button := _by_meta(view, HudCraftingVocab.KIT_PICKER_START_META, kit) as Button
	h._assert_hud("kits — the start button reads Make", start_button != null and start_button.text == HudProductionVocab.MAKE_LABEL)
	lines = await _lines_from(start_button)
	h._assert_hud("kits — Make sends ONE kit order: 3 kits, one recipe per item (%s)" % [lines],
		lines == ["bench_enqueue_kit %d %d kit %s kits 3 recipe spears_flint recipe sled_framed" % [faction, band_id, kit]])
	h._assert_hud("kits — …and returns to the band's page", not _controller().make_view().visible and _controller().place_view().visible)
	view = _controller().place_view()

	# The good view: one band's Make sits under Held, with a recipe comparison.
	var one := _fx._crafting_band()
	one["entity"] = FIRST_ENTITY
	BandFx.with_band_id(one)
	FixturesProduction.with_three_basket_recipes(_fx, one)
	_feed([one], FixturesProduction.three_basket_book(_fx))
	h._hud.production()._picked = ""
	h._hud.production()._on_good_picked(PICKED_GOOD)
	await h._settle()
	var good_view := _controller().good_view()
	var make := _by_meta(good_view.footer, HudCraftingVocab.PICKER_START_META, "Baskets")
	h._assert_hud("make — one band: the picker stands on the Make tab with Make in the footer", make != null)
	_recipe_cost_claims("make", good_view)
	await _save_at_sizes("production_make_three_recipes")
	# A save at another width re-flows the view, so the Make held before it is a freed node.
	make = _by_meta(good_view.footer, HudCraftingVocab.PICKER_START_META, "Baskets")
	var make_lines: Array = await _lines_from(make)
	h._assert_hud("make — Make queues the chosen recipe on that band (%s)" % [make_lines],
		make_lines.size() == 1 and String(make_lines[0]).begins_with("bench_enqueue %d %d recipe " % [faction, int(one["band_id"])]))

	# Several benches: ONE Make under Held opens the band picker; a band that cannot shows the sim's reason in it.
	var many := _bands(28)
	var refused := many[8] as Dictionary
	var refused_offers: Array = refused["craft_offers"]
	for offer in refused_offers:
		if String((offer as Dictionary).get("output_item_id", "")) == PICKED_GOOD:
			(offer as Dictionary)["queueable"] = false
			(offer as Dictionary)["reason"] = "Needs a loom"
	_feed(many)
	h._hud.production()._set_scope(ProductionScope.whole())
	h._hud.production()._picked = ""
	h._hud.production()._on_good_picked(PICKED_GOOD)
	await h._settle()
	var open_pickers := good_view.find_children("*", "Control", true, false).filter(
		func(n: Node) -> bool: return n.has_meta(HudProductionVocab.BAND_PICKER_META)).size()
	h._assert_hud("make — several benches: the Make tab holds ONE band picker (%d)" % open_pickers, open_pickers == 1)
	h._assert_hud("make — a bench that cannot make it shows the sim's reason in its row",
		_find_text(good_view, "Needs a loom"))
	await _save_at_sizes("production_good_28_make")

	# A material good: several bands merge into one lot per reading; one band lists each batch.
	ProductionGoodView.chosen_tab = ProductionGoodView.TAB_STOCK
	h._hud.production()._picked = ""
	h._hud.production()._on_good_picked("material:fibre")
	await h._settle()
	var merged_lots := ProductionModel.lots_of("fibre", _controller()._members_for_harness())
	h._assert_hud("lots — 28 benches holding the same two fibre lots read as TWO lots (%d)" % merged_lots.size(),
		merged_lots.size() == 2)
	h._assert_hud("lots — …summed (%s) and the whole shown once as the total (638.4)" % [merged_lots[0].get("amount")],
		is_equal_approx(float(merged_lots[0]["amount"]), 8.4 * 28.0) and _find_text(good_view.header, "638.4"))
	h._assert_hud("lots — the merged lots are the Quality table's two rows, their sum first (%s)" % [_table_rows()],
		_table_rows().size() == 3 and _table_rows()[1][0] == "235.2")
	h._assert_hud("lots — no craft line stands under the lots", not _find_text(good_view, "Weaving")
		and not _find_text(good_view, "known"))
	await _save_at_sizes("production_material_lots_merged")
	_feed([_fx._crafting_band()])
	h._hud.production()._set_scope(ProductionScope.of_band(int(_fx._crafting_band()["entity"])))
	h._hud.production()._picked = ""
	h._hud.production()._on_good_picked("material:fibre")
	await h._settle()
	h._assert_hud("lots — one band lists each of its batches (2) with the total beside them",
		ProductionModel.lots_of("fibre", _controller()._members_for_harness()).size() == 2
			and _find_text(good_view.header, "22.8"))
	ProductionGoodView.reset_memory()
	_feed([band])
	h._hud.production()._picked = ""
	h._hud.production()._on_place_opened(entity)
	await h._settle()

## Save `tag` at the two window sizes the redesign is judged at, then restore the canvas.
## **THE LAUNCHERS** — the band header's ⚒ on the real Band/City panel docked on each edge. `Main`'s two jobs are done
## here as `_set_channel` (it answers `production_open_requested`) and the reservation fan-out (`push_hud_strip`), so
## the claims are about the HUD's own wiring: a press opens the overlay on that band, the same press again turns it off,
## and the overlay's three panels clear the panel docked beside them.
func _launcher_states() -> void:
	var opened := func() -> void: _set_channel(OverlayChannels.PRODUCTION_KEY)
	h._hud.production_open_requested.connect(opened)
	var band := FixturesProduction.busy_band(_fx)
	h._hud.update_crafting_catalogues(_fx._materials(), _fx._characteristic_bands(),
		FixturesProduction.three_basket_book(_fx), _fx._craft_knowledge())
	h._hud.update_band_alerts([band])
	var panel: BandCityPanel = h._hud._bandpanel._panel
	_set_channel("")
	await h._settle()
	for edge in [SIDE_LEFT, SIDE_BOTTOM]:
		var tag := "left" if edge == SIDE_LEFT else "bottom"
		panel.set_dock(edge)
		MAIN_SCRIPT.push_hud_strip(h._hud, RESERVER_PANEL, edge, panel.current_reservation_size(),
			MAIN_SCRIPT.band_dock_overlays_hud(edge, panel.current_reservation_size(), h._hud, panel))
		await h._settle()
		var button := panel._action_buttons.get(BandCityPanel.ACTION_PRODUCTION) as Button
		h._assert_hud("launch %s: the band header carries the ⚒ and says Production" % tag,
			button != null and button.tooltip_text == HudProductionVocab.LAUNCH_TOOLTIP)
		await _press(button)
		h._assert_hud("launch %s: pressing the ⚒ turns the overlay on, scoped to that band" % tag,
			_controller().is_open() and ProductionScope.is_band(_controller().scope())
				and ProductionScope.entity_of(_controller().scope()) == int(band.get("entity", -1)))
		var edge_ok := true
		for key in _rects():
			var rect: Rect2 = _rects()[key]
			if edge == SIDE_LEFT:
				edge_ok = edge_ok and rect.position.x >= panel.current_reservation_size() - EDGE_EPSILON
			else:
				edge_ok = edge_ok and rect.end.y <= h.get_viewport().get_visible_rect().end.y \
					- panel.current_reservation_size() + EDGE_EPSILON
		h._assert_hud("launch %s: the overlay's panels clear the docked Band panel" % tag, edge_ok)
		_assert_group_is_clean("launch %s" % tag)
		await h._save("production_launch_dock_%s" % tag)
		var requests := _close_requests
		await _press(panel._action_buttons.get(BandCityPanel.ACTION_PRODUCTION) as Button)
		h._assert_hud("launch %s: the same ⚒ again turns it off" % tag,
			_close_requests == requests + 1 and not _controller().is_open())
	panel.set_dock(SIDE_BOTTOM)
	MAIN_SCRIPT.push_hud_strip(h._hud, RESERVER_PANEL, SIDE_BOTTOM, 0.0, false)
	h._hud.production_open_requested.disconnect(opened)
	# An order's kit clause only ever opens: pressed with the overlay already on the band, it stays on.
	var asks: Array = []
	var counter := func() -> void: asks.append(true)
	h._hud.production_open_requested.connect(counter)
	h._hud.production().launch(band, false)
	h._assert_hud("launch: a kit clause on a closed overlay asks it to open", asks.size() == 1)
	# The turn orb's Craft › goes through the HUD's own relay to the same opener.
	asks.clear()
	h._hud._supply.craft_requested.emit(band)
	h._assert_hud("launch: the orb's Craft › on a closed overlay asks it to open", asks.size() == 1)
	h._hud.production_open_requested.disconnect(counter)
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	var closes := _close_requests
	h._hud.production().launch(band, false)
	h._assert_hud("launch: a kit clause on an open overlay never closes it",
		_close_requests == closes and _controller().is_open())
	h._hud._supply.craft_requested.emit(band)
	h._assert_hud("launch: the orb's Craft › on an open overlay stays on that band and never closes it",
		_close_requests == closes and _controller().is_open()
			and ProductionScope.entity_of(_controller().scope()) == int(band.get("entity", -1)))
	_set_channel("")
	await h._settle()

## Save `tag` at both sizes. `scrolled` is a node inside the detail panel whose scroller is run to its end first, so
## a picker that opens at the foot of a long bench is in the frame rather than under its edge.
func _save_at_sizes(tag: String, scrolled: Node = null) -> void:
	var original: Vector2i = h._canvas_size
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(3840, 1050)]:
		h._canvas_size = size
		await h._settle()
		var scroller: Node = scrolled.get_parent() if scrolled != null else null
		while scroller != null and not (scroller is ScrollContainer):
			scroller = scroller.get_parent()
		if scroller != null:
			(scroller as ScrollContainer).scroll_vertical = int((scroller as ScrollContainer).get_v_scroll_bar().max_value)
			await h._settle()
		await h._save("%s_%dx%d" % [tag, size.x, size.y])
	h._canvas_size = original
	await h._settle()

## Widest empty stretch between neighbouring things in any row of the detail panel — text extents for a label (its
## box may be wider than its words), the box for everything else; a bare spacer counts as emptiness.
var _void_where: String = ""

func _row_words(row: Node) -> String:
	var words: Array[String] = []
	for node in row.find_children("*", "Label", true, false):
		words.append((node as Label).text.left(14))
	for node in row.find_children("*", "Button", true, false):
		words.append("[%s]" % (node as Button).text.left(10))
	return "/".join(words.slice(0, 5))

func _largest_row_void(root: Node) -> float:
	var widest := 0.0
	_void_where = ""
	for node in root.find_children("*", "HBoxContainer", true, false):
		var row := node as HBoxContainer
		if not row.is_visible_in_tree():
			continue
		# The shared order rows are columns by design: a short status leaves its column's room empty.
		if row.has_meta(HudProductionVocab.ROW_KEY_META) or (row.get_parent() != null and row.get_parent().has_meta(HudProductionVocab.ROW_KEY_META)):
			continue
		# The bench heading is right-aligned by design: its Auto and Make sit on the far edge.
		if row.get_children().any(func(c: Node) -> bool: return c.has_meta(HudProductionVocab.PLACE_HEAD_META)):
			continue
		var spans: Array = []
		for child_node in row.get_children():
			var child := child_node as Control
			if child == null or not child.visible or child.size.x <= 0.0:
				continue
			if child.get_class() == "Control" and child.get_child_count() == 0:
				continue
			var width := child.size.x
			if child is Label and (child as Label).autowrap_mode == TextServer.AUTOWRAP_OFF:
				var label := child as Label
				width = minf(width, label.get_theme_font("font").get_string_size(label.text,
					HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x)
			spans.append(Vector2(child.get_global_rect().position.x, width))
		spans.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
		for i in range(1, spans.size()):
			var void_here := (spans[i] as Vector2).x - ((spans[i - 1] as Vector2).x + (spans[i - 1] as Vector2).y)
			if void_here > widest:
				widest = void_here
				_void_where = _row_words(row)
	return widest

var _wide_left: float = -1.0
var _wide_width: float = -1.0

## What a view in the wide window must satisfy: the menu's left edge and width are the same in every view, it is
## the full-row width, and no row has a void wider than `MAX_ROW_VOID`.
func _wide_view_claims(tag: String) -> void:
	var menu: Rect2 = _rects()[ProductionLayout.KEY_MENU]
	if _wide_left < 0.0:
		_wide_left = menu.position.x
		_wide_width = menu.size.x
		var strip: Rect2 = h._hud.stage().strip().get_global_rect()
		h._assert_hud("%s: the menu is centred under the tab strip (menu %.0f, strip %.0f)" % [tag, menu.get_center().x, strip.get_center().x],
			absf(menu.get_center().x - strip.get_center().x) <= 1.0 and menu.position.y >= strip.end.y)
	h._assert_hud("%s: the menu's left edge and width are the same in every view (%.1f x %.1f vs %.1f x %.1f)"
			% [tag, menu.position.x, menu.size.x, _wide_left, _wide_width],
		absf(menu.position.x - _wide_left) < EDGE_EPSILON and absf(menu.size.x - _wide_width) < EDGE_EPSILON)
	h._assert_hud("%s: the menu is the full-row width (%.0f)" % [tag, menu.size.x],
		absf(menu.size.x - ProductionLayout.menu_wanted_width(_menu().goods_shown())) < EDGE_EPSILON)
	var gapmax := _largest_row_void(_menu().bench_body())
	h._assert_hud("%s: no row has a void wider than %.0f px (widest %.0f in %s)" % [tag, HudProductionVocab.MAX_ROW_VOID, gapmax, _void_where],
		gapmax <= HudProductionVocab.MAX_ROW_VOID)

## **THE WIDE WINDOW** — the player's 3840x1050 with the band dock on the left: every view in the group arrangement.
func _wide_states() -> void:
	_wide_left = -1.0
	_wide_width = -1.0
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, RESERVED_LEFT_WIDTH)
	h._canvas_size = Vector2i(3840, 1050)
	var band := FixturesProduction.busy_band(_fx)
	var entity := int(band.get("entity", -1))
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller._return = {}
	controller._set_scope(ProductionScope.of_band(entity))
	controller._picked = ""
	controller._on_place_opened(entity)
	await h._settle()
	await h._settle()
	var rail: Rect2 = _rects()[ProductionLayout.KEY_MENU]
	_assert_group_is_clean("wide window")
	var grids := _controller().rail().find_children("*", "GridContainer", true, false)
	var columns := (grids[0] as GridContainer).columns if not grids.is_empty() else 0
	h._assert_hud("wide window: the goods grid is %d tiles across whatever the width (%d at %.0f px)" % [HudProductionVocab.GOODS_TILE_COLUMNS, columns, rail.size.x],
		columns == HudProductionVocab.GOODS_TILE_COLUMNS)
	var view := _controller().place_view()
	h._assert_hud("wide window: the page is ONE column and has no Kits section",
		not _has_kits_section(view) and _by_meta(view, HudCraftingVocab.KIT_ORDER_BOX_META, CraftingFixtures.KIT_ORDER_ID) != null)
	_wide_view_claims("wide place (one column)")
	await h._save("production_wide_place")
	await _open_make_list()
	_wide_view_claims("wide make list")
	await h._save("production_wide_make_list")
	await _open_tile("kit:" + CraftingFixtures.KIT_STALKING)
	_wide_view_claims("wide make list with the kit step open")
	await h._save("production_wide_kit_picker")
	controller._on_back_requested()

	var one := _fx._crafting_band()
	one["entity"] = FIRST_ENTITY
	BandFx.with_band_id(one)
	FixturesProduction.with_three_basket_recipes(_fx, one)
	_feed([one], FixturesProduction.three_basket_book(_fx))
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	controller._picked = ""
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	await h._settle()
	var good_view := _controller().good_view()
	var make := _by_meta(good_view.footer, HudCraftingVocab.PICKER_START_META, "Baskets")
	h._assert_hud("wide window: the good view is ONE column, with the Make picker open",
		make != null and good_view.find_children("*", "HBoxContainer", false, false).size() <= 1 \
			and not good_view.get_children().any(func(c: Node) -> bool: return c is HBoxContainer and c.get_child_count() == 2 and c.get_child(0) is VBoxContainer))
	_wide_view_claims("wide good with the Make picker")
	await h._save("production_wide_good")

	var many := _bands(WHOLE_PEOPLE_BANDS, true)
	_feed(many)
	controller._picked = ""
	controller._open_entity = -1
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	await h._settle()
	var list := _controller().bench_list()
	h._assert_hud("wide window: 28 bands — the benches list is one column of cards (%d, visible %s)" % [_count_cards(), list.visible],
		list.visible and _count_cards() == WHOLE_PEOPLE_BANDS and _cards_in_one_column())
	_wide_view_claims("wide benches list (28 bands)")
	await h._save("production_wide_whole_benches")
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	await h._settle()
	_wide_view_claims("wide good, several bands, Make picker open")
	await h._save("production_wide_good_benches")
	controller._picked = ""
	controller._set_scope(ProductionScope.whole())
	_feed(_bands(3, true))
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	await h._settle()
	h._assert_hud("wide window: 3 bands — one column of cards", _count_cards() == 3 and _cards_in_one_column())
	h._assert_hud("a tribe's own list carries no tribe heading", _count_meta(_controller().bench_list(), HudProductionVocab.TRIBE_HEAD_META) == 0)
	var three := _bands(3, true)
	h._assert_hud("wide window: every card names its band",
		three.all(func(b: Dictionary) -> bool: return _find_text(_controller().bench_list(), TribeRoster.band_label(b))))
	_wide_view_claims("wide benches list (3 bands)")
	await h._save("production_wide_list_3")
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, 0.0)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- navigation: back links, the scope that follows an opened place, the cards ---------------------------

func _back_link(root: Node) -> Button:
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).has_meta(HudProductionVocab.BACK_META):
			return node as Button
	return null

func _back_name(button: Button) -> String:
	return String(button.get_meta(HudProductionVocab.BACK_META)) if button != null else "none"

func _rail_title() -> String:
	return _bench_title()

func _navigation_states() -> void:
	var player := HudConst.PLAYER_FACTION_ID
	FactionNames.reset()
	h._assert_hud("the whole scope reads 'Entire faction' while the name table has no row",
		ProductionScope.whole_label() == HudProductionVocab.SCOPE_WHOLE_FALLBACK)
	FactionNames.update([{"faction": player, "name": STAGED_FACTION}])
	h._assert_hud("the whole scope reads '<Name> faction' from the published name (%s)" % ProductionScope.whole_label(),
		ProductionScope.whole_label() == HudProductionVocab.SCOPE_WHOLE_FORMAT % STAGED_FACTION)
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var bands := _bands(6, true)
	_feed(bands)
	var controller: ProductionController = h._hud.production()
	controller._return = {}
	controller._set_scope(ProductionScope.whole())
	controller._picked = ""
	controller._open_entity = -1
	h._canvas_size = Vector2i(3840, 1050)
	await h._settle()
	await h._settle()
	var list := _controller().bench_list()
	h._assert_hud("the entire-faction scope: the bench section's heading is the scope's name (%s) and the goods heading says what it holds" % _rail_title(),
		_rail_title() == ProductionScope.whole_label()
			and _heading_text(HudProductionVocab.SECTION_GOODS) == HudProductionVocab.GOODS_HEAD_TEXT)
	h._assert_hud("…and the benches list counts its bands without printing the name again",
		not _find_text(list, ProductionScope.whole_label())
			and _find_text(list, ProductionBenchListView.summary_text(bands)) and _find_text(list, "6 bands"))
	h._assert_hud("…the list has no back link (it is the scope itself)", _back_link(list) == null)
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	h._assert_hud("a tribe scope: the rail is titled with the tribe's name",
		_rail_title() == ProductionScope.name_of(_controller().scope(), _controller()._bands()))

	# list -> place -> back: the scope and the rail follow the place, and the link restores the list.
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	var whole_baskets := float(ProductionModel.good_in(ProductionModel.rail_groups(_controller()._members_for_harness(),
		_controller()._book), PICKED_GOOD)["held"])
	var entity := FIRST_ENTITY + 4
	controller._on_place_opened(entity)
	await h._settle()
	var place := _controller().place_view()
	var band_groups := ProductionModel.rail_groups([bands[4]], _controller()._book)
	var band_baskets := float(ProductionModel.good_in(band_groups, PICKED_GOOD)["held"])
	h._assert_hud("opening a bench from the list scopes every panel to that band",
		ProductionScope.is_band(_controller().scope()) and ProductionScope.entity_of(_controller().scope()) == entity
			and _controller()._members_for_harness().size() == 1)
	h._assert_hud("…the bench heading names that band, and the page does not print the name again (%s)" % _rail_title(),
		_rail_title() == TribeRoster.band_label(bands[4]) and not _find_text(place, TribeRoster.band_label(bands[4])))
	h._assert_hud("…and the rail's figures are that band's (%s baskets, not the faction's %s)" % [band_baskets, whole_baskets],
		band_baskets != whole_baskets and float(ProductionModel.good_in(ProductionModel.rail_groups(
			_controller()._members_for_harness(), _controller()._book), PICKED_GOOD)["held"]) == band_baskets)
	var link := _back_link(place)
	h._assert_hud("…and the place has a back link naming the list it came from (%s)" % [_back_name(link)],
		link != null and _back_name(link) == ProductionScope.whole_label())
	await h._save("production_nav_place_from_list")
	await _press(link)
	h._assert_hud("the back link restores the scope and the benches list",
		ProductionScope.kind_of(_controller().scope()) == ProductionScope.KIND_WHOLE and _controller().bench_list().visible
			and _controller().open_entity() == -1)

	# good -> place -> back: the good comes back with its scope.
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	var good_link := _back_link(_controller().good_view().header)
	h._assert_hud("the good view has a back link naming the list it covers",
		good_link != null and _back_name(good_link) == ProductionScope.whole_label())
	controller._on_place_opened(entity)
	await h._settle()
	link = _back_link(_controller().place_view())
	h._assert_hud("a place opened from a good links back to the good by name",
		link != null and _back_name(link).contains("Baskets"))
	await _press(link)
	h._assert_hud("…and pressing it restores the scope AND the picked good",
		ProductionScope.kind_of(_controller().scope()) == ProductionScope.KIND_WHOLE
			and _controller().picked_good() == PICKED_GOOD and _controller().good_view().visible)
	await _press(_back_link(_controller().good_view().header))
	h._assert_hud("the good view's link returns to the list and clears the pick",
		_controller().picked_good() == "" and _controller().bench_list().visible)

	# one band scope: the link names the tribe (else the faction) and goes up.
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	await h._settle()
	link = _back_link(_controller().place_view())
	h._assert_hud("a band in a tribe links up to its tribe",
		link != null and _back_name(link) == ProductionScope.name_of(ProductionScope.of_tribe(TRIBE_ID), _controller()._bands()))
	await _press(link)
	h._assert_hud("…pressing it shows the tribe's benches list", ProductionScope.is_tribe(_controller().scope()) and _controller().bench_list().visible)
	controller._set_scope(ProductionScope.of_band(entity))
	await h._settle()
	link = _back_link(_controller().place_view())
	h._assert_hud("a band outside any tribe links up to the faction",
		link != null and _back_name(link) == ProductionScope.whole_label())
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	link = _back_link(_controller().good_view().header)
	h._assert_hud("a good in one band's scope links back to that band's place",
		link != null and _back_name(link) == TribeRoster.band_label(bands[4]))
	await _press(link)
	h._assert_hud("…and pressing it shows the place", _controller().place_view().visible and _controller().picked_good() == "")

	# choosing a scope clears the return; a returning band that left the roster falls back.
	controller._set_scope(ProductionScope.whole())
	controller._on_place_opened(entity)
	await h._settle()
	controller._on_walked(1)
	await h._settle()
	h._assert_hud("choosing another scope clears the remembered return", controller._return.is_empty())
	controller._set_scope(ProductionScope.whole())
	controller._on_place_opened(entity)
	await h._settle()
	_feed(_bands(3, true))
	await h._settle()
	h._assert_hud("a band that left the roster falls back to a scope the roster supports",
		ProductionScope.members(_controller().scope(), _controller()._bands()).size() >= 1)

	# the idle card's button opens that band's place.
	_feed(bands)
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	var idle_entity := FIRST_ENTITY + 3
	var make := _by_meta(_controller().bench_list(), HudProductionVocab.CARD_MAKE_META, true)
	h._assert_hud("an idle band's card carries a 'Make something' button", make != null and make.text == HudProductionVocab.CARD_MAKE_SOMETHING)
	await _press(make)
	var list_name := ProductionScope.name_of(ProductionScope.whole(), _controller()._bands())
	h._assert_hud("…and it opens that band's What to make page",
		_controller().make_view().visible and not _controller().place_view().visible
			and ProductionScope.entity_of(_controller().scope()) == idle_entity)
	h._assert_hud("…whose back button names the benches list (%s)" % _back_name(_back_link(_controller().make_view())),
		_back_name(_back_link(_controller().make_view())) == list_name)
	await _press(_back_link(_controller().make_view()))
	h._assert_hud("…and Back returns to the benches list", _controller().bench_list().visible and not _controller().make_view().visible)
	await _press(_by_meta(_controller().bench_list(), HudProductionVocab.CARD_MAKE_META, true))
	await _open_tile("baskets")
	var card_start := _by_meta(_controller().make_view(), HudCraftingVocab.PICKER_START_META, "Baskets") as Button
	await _press(card_start)
	await h._settle()
	h._assert_hud("…and Make from there lands on the band's page",
		_controller().place_view().visible and not _controller().make_view().visible
			and ProductionScope.entity_of(_controller().scope()) == idle_entity)

	# one band: no link anywhere.
	_feed(_bands(1))
	controller._return = {}
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	controller._open_entity = -1
	controller._picked = ""
	await h._settle()
	h._assert_hud("a people with a single band gets no back link", _back_link(_controller().place_view()) == null)
	h._assert_hud("a band's rail title is the right panel's title",
		_rail_title() == TribeRoster.band_label(_controller()._bands()[0]))

	# frames: 3 and 20 bands.
	_feed(_bands(3, true))
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	await _save_at_sizes("production_list_3")
	_feed(_bands(20, true))
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	h._assert_hud("20 bands: one card each, busy first", _count_cards() == 20)
	await _save_at_sizes("production_list_20")

	# the full-roster rail: every good has art.
	_feed([_fx._crafting_band()])
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	var artless: Array[String] = []
	for group in ProductionModel.rail_groups(_controller()._members_for_harness(), _controller()._book):
		for good in group["goods"]:
			if ProductionWidgets.icon_for(String(good["id"])) == null:
				artless.append(String(good["id"]))
	h._assert_hud("every good on the rail has art (missing: %s)" % [artless], artless.is_empty())
	FactionNames.reset()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- a good's benches rows, and the chief chip ------------------------------------------------------------

func _count_meta(root: Node, key: String) -> int:
	var count := 0
	for node in root.find_children("*", "Control", true, false):
		if (node as Control).has_meta(key) and (node as Control).is_visible_in_tree():
			count += 1
	return count

## Press the bench's one Make and let the Make page render.
func _open_make_list() -> void:
	await _press(_by_meta_any(_controller().place_view(), HudProductionVocab.PLACE_MAKE_META))
	await h._settle()

func _tile_of(key: String) -> Control:
	for node in _controller().make_view().find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.MAKE_TILE_META) and node.get_meta(HudProductionVocab.MAKE_TILE_META) == key:
			return node as Control
	return null

## Press the What to make tab for `head` unless it is the lit one already.
func _show_make_tab(head: String) -> void:
	var view := _controller().make_view()
	for tab in view.tabs().get_children():
		if String(tab.get_meta(HudProductionVocab.TAB_META)) == head:
			await _press(tab as Control)
			return

## The group head whose entries hold `key`, over every group of the page's band.
func _head_of_key(key: String) -> String:
	var view := _controller().make_view()
	for group in ProductionMakeListView.groups_of(view._band, view._book):
		for entry in (group as Dictionary)["entries"]:
			if String((entry as Dictionary)["key"]) == key:
				return String((group as Dictionary)[HudProductionVocab.HEAD])
	return ""

## Every tile key the page offers, whatever tab shows (the groups' own entries).
func _every_tile_key() -> Array:
	var keys: Array = []
	var view := _controller().make_view()
	for group in ProductionMakeListView.groups_of(view._band, view._book):
		for entry in (group as Dictionary)["entries"]:
			keys.append(String((entry as Dictionary)["key"]))
	return keys

func _open_tile(key: String) -> void:
	if _tile_of(key) == null:
		await _show_make_tab(_head_of_key(key))
	await _press(_tile_of(key))
	await h._settle()

func _cell_of(row: Node, cell: String) -> Control:
	for node in row.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.GOOD_CELL_META) and node.get_meta(HudProductionVocab.GOOD_CELL_META) == cell:
			return node as Control
	return null

func _good_row_states() -> void:
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._canvas_size = Vector2i(3840, 1050)
	# `_band`'s four states: 0 and 4 make baskets, 1 and 2 are busy with other things, 3 is idle.
	var bands := _bands(5)
	_feed(bands)
	controller._return = {}
	controller._picked = ""
	controller._open_entity = -1
	controller._set_scope(ProductionScope.whole())
	ProductionGoodView.chosen_tab = ProductionGoodView.TAB_WHO
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	await h._settle()
	var view := _controller().good_view()
	var rows: Array[Control] = []
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.GOOD_ROW_META):
			rows.append(node as Control)
	var entities: Array = []
	for row in rows:
		entities.append(int(row.get_meta(HudProductionVocab.GOOD_ROW_META)))
	h._assert_hud("who's making it: only the bands with an order for the good (%s)" % [entities],
		entities == [FIRST_ENTITY, FIRST_ENTITY + 4])
	h._assert_hud("…no busy or idle band is named in the section",
		not _find_text(view, "Busy with") and not _find_text(view, HudProductionVocab.STATE_IDLE))
	h._assert_hud("…and no row carries a Make button", _find_button_with_text(rows[0], HudProductionVocab.MAKE_LABEL) == null)
	var doing: Array[String] = []
	for row in rows:
		doing.append((_cell_of(row, HudProductionVocab.CELL_DOING) as Label).text)
	h._assert_hud("…the words say Making N (%s)" % [doing], doing[0].begins_with("Making ") and doing[1].begins_with("Making "))
	var aligned := true
	for cell in [HudProductionVocab.CELL_DOT, HudProductionVocab.CELL_NAME, HudProductionVocab.CELL_DOING,
			HudProductionVocab.CELL_BAR, HudProductionVocab.CELL_RATE]:
		var x := _cell_of(rows[0], cell).get_global_rect().position.x
		for row in rows:
			aligned = aligned and absf(_cell_of(row, cell).get_global_rect().position.x - x) < 0.5
	h._assert_hud("…every column starts at the same x in every row", aligned)
	await h._save("production_good_rows")
	# Nobody making it: the tab says so.
	_feed([_bands(4)[1], _bands(4)[2], _bands(4)[3]])
	controller._set_scope(ProductionScope.whole())
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("nobody making it: the tab says so in one line", _find_text(view, HudProductionVocab.NOBODY_MAKING))
	ProductionGoodView.reset_memory()

# ---- the band picker: one Make for several bands --------------------------------------------------------

func _picker_rows(view: Node) -> Array[Control]:
	var rows: Array[Control] = []
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.BAND_ROW_META):
			rows.append(node as Control)
	return rows

func _row_of(view: Node, entity: int) -> Control:
	for row in _picker_rows(view):
		if int(row.get_meta(HudProductionVocab.BAND_ROW_META)) == entity:
			return row
	return null

func _ticked(view: Node) -> Array:
	var out: Array = []
	for row in _picker_rows(view):
		var boxes := row.find_children("*", "CheckBox", true, false)
		if not boxes.is_empty() and (boxes[0] as CheckBox).button_pressed:
			out.append(int(row.get_meta(HudProductionVocab.BAND_ROW_META)))
	return out

func _button_text(root: Node, text: String) -> Button:
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).text == text and (node as Button).is_visible_in_tree():
			return node as Button
	return null

func _picker_total_text(view: Node) -> String:
	for node in view.find_children("*", "Label", true, false):
		var text := (node as Label).text
		if text.ends_with("in all"):
			return text
	return ""

func _band_picker_states() -> void:
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._canvas_size = Vector2i(3840, 1050)
	# Scope order: 0 and 4 make baskets, 1, 2, 5, 6 are busy with other things, 3 and 7 idle; 6 cannot make it.
	var bands := _bands(8)
	var loom := bands[6] as Dictionary
	for offer in loom["craft_offers"]:
		if String((offer as Dictionary).get("output_item_id", "")) == PICKED_GOOD:
			(offer as Dictionary)["queueable"] = false
			(offer as Dictionary)["reason"] = "Needs a loom to weave the reed"
	_feed(bands)
	controller._return = {}
	controller._picked = ""
	controller._open_entity = -1
	controller._set_scope(ProductionScope.whole())
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	await h._settle()
	var view := _controller().good_view()
	var made: Array = []
	view.make_requested.connect(func(entity: int, recipe: String, count: int) -> void: made.append([entity, recipe, count]))
	h._assert_hud("band picker: the Make tab holds it directly, its Make in the footer",
		_by_meta_any(view, HudProductionVocab.BAND_PICKER_META) != null and _start_button() != null)
	var order: Array = []
	for row in _picker_rows(view):
		order.append(int(row.get_meta(HudProductionVocab.BAND_ROW_META)) - FIRST_ENTITY)
	h._assert_hud("band picker: idle, then making it, then busy, then cannot (%s)" % [order], order == [3, 7, 0, 4, 1, 2, 5, 6])
	h._assert_hud("band picker: opens with the first idle band ticked (%s)" % [_ticked(view)], _ticked(view) == [FIRST_ENTITY + 3])
	var states: Array = []
	for row in _picker_rows(view):
		states.append((row.find_children("*", "Label", true, false).back() as Label).text)
	h._assert_hud("band picker: each row says Idle / Making N / Busy with X (%s)" % [states],
		states[0] == "Idle" and String(states[2]).begins_with("Making ") and String(states[4]).begins_with("Busy with "))
	var cannot := _row_of(view, FIRST_ENTITY + 6)
	var box := cannot.find_children("*", "CheckBox", true, false)[0] as CheckBox
	h._assert_hud("band picker: a band that cannot make it is disabled and shows the sim's reason",
		box.disabled and _find_text(cannot, "Needs a loom to weave the reed") and cannot.tooltip_text == "Needs a loom to weave the reed")
	var all_idle := _by_meta_any(view, HudProductionVocab.BAND_ALL_IDLE_META)
	h._assert_hud("band picker: All idle is offered with two idle bands", all_idle != null)
	await _press(_row_of(view, FIRST_ENTITY + 4))
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("band picker: pressing a row ticks it (%s)" % [_ticked(view)], _ticked(view) == [FIRST_ENTITY + 3, FIRST_ENTITY + 4])
	await _press(_by_meta_any(view, HudProductionVocab.BAND_ALL_IDLE_META))
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("band picker: All idle ticks every idle band and leaves other ticks alone (%s)" % [_ticked(view)],
		_ticked(view) == [FIRST_ENTITY + 3, FIRST_ENTITY + 7, FIRST_ENTITY + 4])
	await _press(_row_of(view, FIRST_ENTITY + 7))
	await h._settle()
	# A snapshot arrives: the unticked band stays unticked, the ticks stay.
	_feed(bands)
	controller.render()
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("band picker: a snapshot keeps the ticks and does not re-tick an unticked band (%s)" % [_ticked(view)],
		_ticked(view) == [FIRST_ENTITY + 3, FIRST_ENTITY + 4])
	await _press(_button_text(view, HudCraftingVocab.ORDER_COUNT_INCREMENT))
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("band picker: the total reads 'N each · M in all' (%s)" % _picker_total_text(view),
		_picker_total_text(view) == "2 each · 4 in all")
	await h._save("production_band_picker")
	var picker := _by_meta_any(view, HudProductionVocab.BAND_PICKER_META)
	var inside := true
	for row in _picker_rows(view):
		inside = inside and picker.get_global_rect().grow(EDGE_EPSILON).encloses(row.get_global_rect())
	h._assert_hud("band picker: no row spills out of the picker", inside)
	var small := _small_text_in(view)
	h._assert_hud("band picker: no text under the floor (%s)" % [small.slice(0, 3)], small.is_empty())
	await _press(_start_button())
	await h._settle()
	var expected: Array = []
	for entity in [FIRST_ENTITY + 3, FIRST_ENTITY + 4]:
		expected.append([entity, ProductionMakePicker.default_choice(ProductionMakePicker.offers_for(
			bands[entity - FIRST_ENTITY], PICKED_GOOD, _controller()._book)), 2])
	h._assert_hud("band picker: Make sends one order per ticked band, with its own recipe and the count (%s)" % [made],
		made == expected and not (made[0][1] as String).is_empty())
	view = _controller().good_view()
	h._assert_hud("band picker: after Make the page shows who is making it", view.shown_tab() == ProductionGoodView.TAB_WHO
		and _start_button() == null and ProductionGoodView.chosen_tab == "")
	await _good_tab(ProductionGoodView.TAB_MAKE)
	view = _controller().good_view()
	h._assert_hud("band picker: back on Make, the count is 1 and one band is ticked (%s)" % _picker_total_text(view),
		_picker_total_text(view) == "1 in all" and _ticked(view).size() == 1)
	await _press(_row_of(view, FIRST_ENTITY + 3))
	await h._settle()
	view = _controller().good_view()
	h._assert_hud("band picker: Make is disabled with nothing ticked",
		_ticked(view).is_empty() and _start_button().disabled)
	# Changing the scope resets it.
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	h._assert_hud("band picker: a scope change resets the ticks", _ticked(_controller().good_view()).size() == 1)
	ProductionGoodView.reset_memory()
	# No band has an offer for a good nobody can make: the Stock tab alone, no Make.
	controller._on_good_picked("material:fibre")
	await h._settle()
	h._assert_hud("band picker: a good no band has an offer for shows no Make, and Stock alone",
		_start_button() == null and _tab_ids() == ["stock"])
	# Every band refuses: the sim's reason stands in place of the picker.
	var refusing := _bands(3)
	for band in refusing:
		for offer in (band as Dictionary)["craft_offers"]:
			if String((offer as Dictionary).get("output_item_id", "")) == PICKED_GOOD:
				(offer as Dictionary)["queueable"] = false
				(offer as Dictionary)["reason"] = "Needs a loom to weave the reed"
	_feed(refusing)
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	h._assert_hud("band picker: when no band can queue it the sim's reason shows and there is no button",
		_start_button() == null and _find_text(_controller().good_view(), "Needs a loom to weave the reed"))
	for size in WINDOW_SIZES:
		h._canvas_size = Vector2i(int(size.x), int(size.y))
		_feed(_bands(70))
		controller._return = {}
		controller._set_scope(ProductionScope.whole())
		controller._picked = ""
		controller._on_good_picked(PICKED_GOOD)
		for _i in range(4):
			await h._settle()
		await _footer_claims("%dx%d, 70 bands" % [int(size.x), int(size.y)], _start_button())
		await _sweep("%dx%d band picker" % [int(size.x), int(size.y)])
		await h._save("production_band_picker_70_%dx%d" % [int(size.x), int(size.y)])
		controller._on_good_picked(PICKED_GOOD)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- the band's "What to make" page ----------------------------------------------------------------------

func _group_heads() -> Array:
	var heads: Array = []
	for tab in _controller().make_view().tabs().get_children():
		heads.append(String(tab.get_meta(HudProductionVocab.TAB_META)))
	return heads

func _tile_keys_in(head: String) -> Array:
	await _show_make_tab(head)
	for node in _controller().make_view().find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.MAKE_GROUP_META) and node.get_meta(HudProductionVocab.MAKE_GROUP_META) == head:
			var keys: Array = []
			for tile in node.find_children("*", "Control", true, false):
				if tile.has_meta(HudProductionVocab.MAKE_TILE_META):
					keys.append(String(tile.get_meta(HudProductionVocab.MAKE_TILE_META)))
			return keys
	return []

func _all_tile_keys() -> Array:
	var keys: Array = []
	for node in _controller().make_view().find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.MAKE_TILE_META):
			keys.append(String(node.get_meta(HudProductionVocab.MAKE_TILE_META)))
	return keys

func _type_into_search(text: String) -> void:
	var field := _controller().make_view().search_field()
	field.grab_focus()
	field.text = text
	field.caret_column = text.length()
	field.text_changed.emit(text)
	await h._settle()

func _tab_lit(tab: Node) -> bool:
	return bool(tab.get_meta(PanelTabs.OPEN_META))

func _lit_make_tabs() -> Array:
	var lit: Array = []
	for tab in _controller().make_view().tabs().get_children():
		if _tab_lit(tab):
			lit.append(String(tab.get_meta(HudProductionVocab.TAB_META)))
	return lit

## Every shown tile key belongs to `head`'s group, and `head`'s group has no other keys missing.
func _shows_only(head: String) -> bool:
	var view := _controller().make_view()
	for group in ProductionMakeListView.groups_of(view._band, view._book):
		if String((group as Dictionary)[HudProductionVocab.HEAD]) == head:
			var expected: Array = []
			for entry in (group as Dictionary)["entries"]:
				expected.append(String((entry as Dictionary)["key"]))
			var shown := _all_tile_keys()
			shown.sort()
			expected.sort()
			return shown == expected
	return false

## **THE WHAT TO MAKE PAGE'S TABS** — Kits, Gear, Bench tools, Materials; search looks through all of them.
func _make_tab_states() -> void:
	var controller: ProductionController = h._hud.production()
	var band := FixturesProduction.busy_band(_fx)
	var kit_key := "kit:" + CraftingFixtures.KIT_STALKING
	for size in [Vector2i(3840, 1050), Vector2i(1280, 720)]:
		var tag := "%dx%d" % [size.x, size.y]
		_set_channel(OverlayChannels.PRODUCTION_KEY)
		h._canvas_size = size
		ProductionMakeListView.reset_memory()
		_feed([band], FixturesProduction.three_basket_book(_fx))
		controller._return = {}
		controller._picked = ""
		controller._close_make()
		controller._set_scope(ProductionScope.of_band(int(band["entity"])))
		await h._settle()
		await _open_make_list()
		var view := controller.make_view()
		var field := view.search_field()
		h._assert_hud("make tabs %s: Kits, Gear, Bench tools, Materials, Kits lit first (%s)" % [tag, _group_heads()],
			_group_heads() == [HudProductionVocab.SECTION_KITS, "Gear", "Bench tools", "Materials"]
				and _lit_make_tabs() == [HudProductionVocab.SECTION_KITS] and _shows_only(HudProductionVocab.SECTION_KITS))
		h._assert_hud("make tabs %s: the tab row sits under the search field" % tag,
			view.tabs().get_global_rect().position.y >= field.get_global_rect().end.y - EDGE_EPSILON
				and _group_heads().size() == view.tabs().get_child_count())
		await h._save("production_make_tabs_%s_kits" % tag)
		var card_height: float = _menu().size.y
		await _show_make_tab("Gear")
		h._assert_hud("make tabs %s: pressing Gear shows only Gear's tiles, no caption, card height unchanged (%.0f vs %.0f)" % [tag, card_height, _menu().size.y],
			_lit_make_tabs() == ["Gear"] and _shows_only("Gear") and not _find_text(view, "GEAR")
				and absf(_menu().size.y - card_height) < EDGE_EPSILON and not _all_tile_keys().has(kit_key))
		await h._save("production_make_tabs_%s_gear" % tag)
		await _show_make_tab("Materials")
		h._assert_hud("make tabs %s: Materials shows its own keys only, card height unchanged" % tag,
			_shows_only("Materials") and absf(_menu().size.y - card_height) < EDGE_EPSILON)
		await _show_make_tab("Gear")
		# search looks through every group, with captions and no tab lit
		await _type_into_search("a")
		var found := _all_tile_keys()
		var kit_found := false
		var material_found := false
		for key in found:
			kit_found = kit_found or String(key).begins_with("kit:")
			material_found = material_found or String(key).begins_with("material:")
		h._assert_hud("make tabs %s: search on Gear finds a kit and a material, under captions, with no tab lit (%d found)" % [tag, found.size()],
			kit_found and material_found and _lit_make_tabs().is_empty() and _group_heads().size() == 4 and _find_text(view, "MATERIALS"))
		await h._save("production_make_tabs_%s_search" % tag)
		await _type_into_search("")
		h._assert_hud("make tabs %s: clearing the search returns to Gear" % tag, _lit_make_tabs() == ["Gear"] and _shows_only("Gear"))
		await _type_into_search("a")
		await _show_make_tab("Materials")
		h._assert_hud("make tabs %s: a tab press clears the search and shows that tab" % tag,
			field.text == "" and _lit_make_tabs() == ["Materials"] and _shows_only("Materials"))
		# remembered across close and open
		_set_channel("")
		await h._settle()
		_set_channel(OverlayChannels.PRODUCTION_KEY)
		await h._settle()
		controller._set_scope(ProductionScope.of_band(int(band["entity"])))
		await h._settle()
		await _open_make_list()
		h._assert_hud("make tabs %s: the tab survives closing and opening the overlay" % tag, _lit_make_tabs() == ["Materials"])
		# Back from a step keeps the tab
		var material_key := String(_all_tile_keys()[0])
		await _open_tile(material_key)
		h._assert_hud("make tabs %s: a step hides the tabs" % tag, not view.tabs().visible)
		await _press(_back_link(view))
		for _i in range(3):
			await h._settle()
		h._assert_hud("make tabs %s: Back from a step returns to the same tab" % tag, _lit_make_tabs() == ["Materials"] and _shows_only("Materials"))
		# a group this band lacks shows the first without forgetting the choice
		ProductionMakeListView.active_tab = "Nowhere"
		controller.render()
		await h._settle()
		h._assert_hud("make tabs %s: a missing group shows the first tab and keeps the choice" % tag,
			_lit_make_tabs() == [HudProductionVocab.SECTION_KITS] and ProductionMakeListView.active_tab == "Nowhere")
		ProductionMakeListView.reset_memory()
		controller._close_make()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

func _make_list_states() -> void:
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._canvas_size = Vector2i(1280, 720)
	var band := FixturesProduction.busy_band(_fx)
	var greyed := _fx._crafting_band()
	for offer in band["craft_offers"]:
		if String((offer as Dictionary).get("output_item_id", "")) == "sled":
			(offer as Dictionary)["queueable"] = false
			(offer as Dictionary)["reason"] = "Needs the tanning craft"
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller._return = {}
	controller._picked = ""
	controller._set_scope(ProductionScope.of_band(int(band["entity"])))
	await h._settle()
	var place := _controller().place_view()
	h._assert_hud("make page: the band's page has ONE Make and no Outfit anywhere",
		_count_meta(place, HudProductionVocab.PLACE_MAKE_META) == 1 and not _find_text(place, "Outfit"))
	h._assert_hud("make page: the band's page has no Kits section",
		not _has_kits_section(place))
	var queue_texts: Array[String] = []
	for node in place.find_children("*", "Button", true, false):
		if (node as Button).has_meta(HudCraftingVocab.SUGGESTION_QUEUE_META):
			queue_texts.append((node as Button).text)
	h._assert_hud("make page: Make next's button says Make (%s)" % [queue_texts],
		not queue_texts.is_empty() and queue_texts.all(func(t: String) -> bool: return t == HudProductionVocab.MAKE_LABEL))
	await _open_make_list()
	var view := _controller().make_view()
	h._assert_hud("make page: Make opens What to make, the back button names the band",
		view.visible and not _controller().place_view().visible
			and _back_name(_back_link(view)) == TribeRoster.band_label(band))
	var heads := _group_heads()
	h._assert_hud("make page: groups run Kits, Gear, Bench tools, Materials (%s)" % [heads],
		heads == [HudProductionVocab.SECTION_KITS, "Gear", "Bench tools", "Materials"])
	var keys := _every_tile_key()
	h._assert_hud("make page: Cordage (made) is listed and Wood (raw, no recipe) is not (%d tiles)" % keys.size(),
		keys.has("material:cordage") and not keys.has("material:wood") and not keys.has("material:stone"))
	var order_ok := true
	for head in heads:
		var seen_greyed := false
		for key in await _tile_keys_in(head):
			var tile := _tile_of(key)
			var greyed_now := tile.modulate.a < 1.0
			if seen_greyed and not greyed_now:
				order_ok = false
			seen_greyed = seen_greyed or greyed_now
	h._assert_hud("make page: in each group what the band can make comes first, the rest greyed", order_ok)
	await _show_make_tab("Gear")
	var sled_tile := _tile_of("sled")
	h._assert_hud("make page: a greyed tile carries the sim's reason as its hover",
		sled_tile != null and sled_tile.modulate.a < 1.0 and sled_tile.tooltip_text == "Needs the tanning craft")
	await _show_make_tab(HudProductionVocab.SECTION_KITS)
	var kit_tile := _tile_of("kit:" + CraftingFixtures.KIT_STALKING)
	h._assert_hud("make page: a kit is a tile with its people ('N of M')",
		kit_tile != null and _find_text(kit_tile, " of "))
	var icon_ok := true
	for node in kit_tile.find_children("*", "TextureRect", true, false):
		icon_ok = icon_ok and (node as TextureRect).texture != null
	h._assert_hud("make page: the kit tile has art", kit_tile.find_children("*", "TextureRect", true, false).size() == 1 and icon_ok)
	await _open_tile("sled")
	h._assert_hud("make page: pressing a greyed tile shows the reason in place of the picker",
		_find_text(_controller().make_view(), "Needs the tanning craft")
			and _by_meta_any(_controller().make_view(), HudCraftingVocab.PICKER_META) == null)
	await _press(_back_link(_controller().make_view()))
	var glass := _controller().make_view().search_field().get_node("SearchGlyph") as Control
	h._assert_hud("make page: the empty search field shows a magnifying glass inside its right end",
		glass.is_visible_in_tree() and _controller().make_view().search_field().get_global_rect().encloses(glass.get_global_rect())
			and glass.get_global_rect().get_center().x > _controller().make_view().search_field().get_global_rect().get_center().x)
	# search: filters, keeps focus/caret across a snapshot, Esc releases.
	await _type_into_search("bas")
	h._assert_hud("make page: with text the glass gives way to the field's clear button", not glass.visible)
	var field := _controller().make_view().search_field()
	keys = _all_tile_keys()
	h._assert_hud("make page: search filters by name, case-insensitive (%s)" % [keys], keys.has("baskets") and not keys.has("spears"))
	h._assert_hud("make page: typing in the search field is text entry (the arbiter's input)",
		TextEntryFocus.held_in(h.get_viewport()))
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("make page: a snapshot keeps the field, its text, its caret and its focus",
		_controller().make_view().search_field() == field and field.has_focus() and field.text == "bas" and field.caret_column == 3)
	await _type_into_search("zzz")
	h._assert_hud("make page: a search with no match shows one short line", _find_text(_controller().make_view(), HudProductionVocab.MAKE_NO_MATCH)
		and _all_tile_keys().is_empty())
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	field.gui_input.emit(esc)
	h._assert_hud("make page: Esc in the field hands the keyboard back", not field.has_focus() and not TextEntryFocus.held_in(h.get_viewport()))
	await _type_into_search("")
	# scroll and search survive a step.
	await _type_into_search("e")
	var scroller := _controller().make_view()._scroller()
	scroller.scroll_vertical = scroller.get_v_scroll_bar().max_value if scroller.get_v_scroll_bar().max_value > 0 else 0
	await h._settle()
	var scrolled := scroller.scroll_vertical
	await _open_tile(_all_tile_keys().back())
	await _press(_back_link(_controller().make_view()))
	for _i in range(3):
		await h._settle()
	h._assert_hud("make page: Back from a step keeps the search (%s) and the scroll (%d of %d)" % [field.text, scroller.scroll_vertical, scrolled],
		field.text == "e" and scroller.scroll_vertical == scrolled)
	await _type_into_search("")
	# a good's step: the picker, Make sends the order and returns to the band's page.
	await _open_tile("baskets")
	var start := _by_meta(_controller().make_view(), HudCraftingVocab.PICKER_START_META, "Baskets") as Button
	h._assert_hud("make page: a good's step is the recipe picker and its start reads Make", start != null and start.text == "Make")
	await _save_at_sizes("production_make_good_step")
	start = _by_meta(_controller().make_view(), HudCraftingVocab.PICKER_START_META, "Baskets") as Button
	var lines: Array = await _lines_from(start)
	var faction := HudConst.PLAYER_FACTION_ID
	h._assert_hud("make page: Make sends exactly one enqueue for the chosen recipe (%s)" % [lines],
		lines.size() == 1 and String(lines[0]).begins_with("bench_enqueue %d %d recipe " % [faction, int(band["band_id"])]))
	h._assert_hud("make page: …and returns to the band's page", _controller().place_view().visible and not _controller().make_view().visible)
	# 60+ entries.
	var big := FixturesProduction.busy_band(_fx)
	var offers: Array = big["craft_offers"]
	var template: Dictionary = offers[0]
	for i in range(LARGE_ENTRY_COUNT):
		var extra := template.duplicate(true)
		extra["output_item_id"] = "item_%d" % i
		extra["display_name"] = "Gear number %d" % i
		extra["recipe_id"] = "recipe_item_%d" % i
		extra["suggested"] = true
		offers.append(extra)
	_feed([big], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await _open_make_list()
	await _show_make_tab("Gear")
	var tiles := _all_tile_keys()
	var detail: Rect2 = _detail_rect()
	var spill := false
	for key in tiles:
		var rect := _tile_of(key).get_global_rect()
		spill = spill or rect.end.x > detail.end.x + EDGE_EPSILON
	h._assert_hud("make page: %d entries wrap inside the panel and the page scrolls" % tiles.size(),
		tiles.size() >= LARGE_ENTRY_COUNT and not spill
			and _controller().make_view()._scroller().get_v_scroll_bar().max_value > 0.0)
	var small := _small_text_in(_controller().make_view())
	h._assert_hud("make page: nothing under the font floor (%s)" % [small.slice(0, 3)], small.is_empty())
	await _save_at_sizes("production_make_list_60")
	controller._close_make()
	_feed([band], FixturesProduction.three_basket_book(_fx))
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## The row of the order at `index` in `band`'s bench, found by its identity key.
func _row_at(view: Node, band: Dictionary, index: int) -> Control:
	var keys := ProductionPlaceView._order_keys(ProductionStates.orders_of(band))
	return _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[index]) as Control

# ---- one row design for everything on a band's bench ------------------------------------------------------

## Eleven orders, items and two kit orders mixed: a staffed basket with a rate, a kit with a blocked part, a loose
## order blocked at danger, orders with no hands, a queued one with no rate, and a second kit with rates.
func _mixed_band() -> Dictionary:
	var band := FixturesProduction.busy_band(_fx)
	var bench: Dictionary = band["bench"]
	var orders: Array = bench["orders"]
	var second_kit := ""
	for need in ProductionKits.needs_of(band):
		if String((need as Dictionary).get("kit_id", "")) != CraftingFixtures.KIT_STALKING:
			second_kit = String((need as Dictionary).get("kit_id", ""))
			break
	var part_a: Dictionary = _fx._kit_part(CraftingFixtures.BASKETS_REED_RECIPE, 2, 0, 0.0, false)
	var part_b: Dictionary = _fx._kit_part("traps", 1, 0, 0.0, false)
	for part in [part_a, part_b]:
		(part as Dictionary)["kit_order"] = SECOND_KIT_ORDER
		(part as Dictionary)["rate_per_turn"] = ROW_FIXTURE_RATE
		(part as Dictionary)["crew_by_hand"] = 1
	orders.append_array([part_a, part_b, _fx._order("crook", 1, 0, 0.0, false),
		_fx._order(CraftingFixtures.BASKETS_REED_RECIPE, 2, 0, 0.0, false, "", "", {"rate_per_turn": ROW_FIXTURE_RATE, "crew_by_hand": 1})])
	var records: Array = bench["kit_orders"]
	records.append({"id": SECOND_KIT_ORDER, "kit_id": second_kit, "kits": 1, "done": 0, "kits_made": 0})
	return band

func _row_cell(row: Node, cell: String) -> Control:
	for node in row.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.ROW_CELL_META) and node.get_meta(HudProductionVocab.ROW_CELL_META) == cell:
			return node
	return null

func _cell_xs(row: Node) -> Dictionary:
	var xs: Dictionary = {}
	for cell in ROW_CELLS:
		var node := _row_cell(row, cell)
		if node != null:
			xs[cell] = node.get_global_rect().position.x
	return xs

## The columns every row shares line up: for each cell both rows have, the same x.
func _columns_agree(a: Node, b: Node) -> bool:
	var xa := _cell_xs(a)
	var xb := _cell_xs(b)
	for cell in xa:
		if xb.has(cell) and absf(float(xa[cell]) - float(xb[cell])) > EDGE_EPSILON:
			return false
	return true

## A row's state dot: its hover, and the state it draws.
func _dot_of(row: Node) -> Control:
	return _row_cell(row, HudProductionVocab.CELL_DOT).get_child(0) as Control

func _dot_tip(row: Node) -> String:
	return _dot_of(row).tooltip_text

func _dot_state(row: Node) -> StringName:
	return _dot_of(row).get_meta(HudProductionVocab.STATE_DOT_META)

func _order_row_states() -> void:
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var band := _mixed_band()
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	var entity := int(band["entity"])
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band["band_id"])
	var keys := ProductionPlaceView._order_keys(orders)
	var kit_key := ProductionPlaceView._kit_key(CraftingFixtures.KIT_ORDER_ID)
	var kit2_key := ProductionPlaceView._kit_key(SECOND_KIT_ORDER)
	for size in WINDOW_SIZES:
		var tag := "%dx%d" % [int(size.x), int(size.y)]
		h._canvas_size = Vector2i(int(size.x), int(size.y))
		_feed([band], FixturesProduction.three_basket_book(_fx))
		controller._return = {}
		controller._picked = ""
		controller._set_scope(ProductionScope.of_band(entity))
		await h._settle()
		await h._settle()
		var view := _controller().place_view()
		var detail: Rect2 = _detail_rect()
		var item_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
		var kit_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
		var loose_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
		var suggestion_row := _by_meta_any(view, HudCraftingVocab.SUGGESTION_META)
		h._assert_hud("%s rows: eleven orders drawn (%d row keys), the kit a single row" % [tag, _count_meta(view, HudProductionVocab.ROW_KEY_META)],
			item_row != null and kit_row != null and loose_row != null and _by_meta(view, HudProductionVocab.ROW_KEY_META, kit2_key) != null)
		h._assert_hud("%s rows: item, kit and loose rows share every column x" % tag,
			_columns_agree(item_row, kit_row) and _columns_agree(item_row, loose_row)
				and _cell_xs(item_row).size() >= ROW_MIN_CELLS)
		h._assert_hud("%s rows: a Make next row's icon stands at the section's left edge" % tag,
			suggestion_row != null and absf(_row_cell(suggestion_row, HudProductionVocab.CELL_ICON).get_global_rect().position.x
				- suggestion_row.get_parent_control().get_global_rect().position.x) < EDGE_EPSILON)
		h._assert_hud("%s rows: a closed item row and a closed kit row are the same height (%.1f, %.1f)" % [tag, item_row.size.y, kit_row.size.y],
			absf(item_row.size.y - kit_row.size.y) < EDGE_EPSILON and item_row.size.y >= HudProductionVocab.ORDER_ROW_HEIGHT - EDGE_EPSILON)
		h._assert_hud("%s rows: no row has a status cell" % tag,
			_row_cell(item_row, HudProductionVocab.CELL_STATUS) == null and _row_cell(kit_row, HudProductionVocab.CELL_STATUS) == null)
		h._assert_hud("%s rows: a working item's dot gives the time left (%s)" % [tag, _dot_tip(item_row)],
			_dot_state(item_row) == ProductionStates.WORKING and _dot_tip(item_row).begins_with("Working. About "))
		var blocked_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[4]) as Control
		h._assert_hud("%s rows: a blocked item's dot gives the sim's reason (%s)" % [tag, _dot_tip(blocked_row)],
			_dot_tip(blocked_row).begins_with(FixturesProduction.CLUBS_BONE_SHORT))
		h._assert_hud("%s rows: a kit's dot names a stopped part (%s)" % [tag, _dot_tip(kit_row)],
			_dot_tip(kit_row).contains(CraftingFixtures.KIT_ORDER_SLED_REASON) and _dot_tip(kit_row).contains(": "))
		var rated_kit := _by_meta(view, HudProductionVocab.ROW_KEY_META, kit2_key) as Control
		h._assert_hud("%s rows: a kit whose parts all have a rate gives the longest time (%s)" % [tag, _dot_tip(rated_kit)],
			_dot_state(rated_kit) == ProductionStates.WORKING and _dot_tip(rated_kit).begins_with("Working. About "))
		var queued_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[9]) as Control
		h._assert_hud("%s rows: an unblocked order with no rate is queued, not working (%s)" % [tag, _dot_tip(queued_row)],
			_dot_state(queued_row) == ProductionStates.QUEUED and _dot_tip(queued_row).begins_with(HudProductionVocab.STATE_TIP_QUEUED))
		h._assert_hud("%s rows: no box and no WORKING, WAITING or QUEUED label, no Kits section" % tag,
			not _find_text(view, "WORKING") and not _find_text(view, "WAITING") and not _find_text(view, "QUEUED")
				and not _has_kits_section(view))
		var head := _by_meta_any(view, HudProductionVocab.PLACE_HEAD_META)
		var words: Array[String] = []
		var wrapped := false
		for node in head.find_children("*", "Label", true, false):
			words.append((node as Label).text)
			wrapped = wrapped or (node as Label).get_line_count() != 1
		h._assert_hud("%s rows: the bench heading is one line inside the panel (%s)" % [tag, words],
			not wrapped and head.get_global_rect().end.x <= detail.end.x + EDGE_EPSILON
				and words == [HudProductionVocab.SECTION_BENCH_HEAD, 
					"%d crafting" % int((band["bench"] as Dictionary)[HudCraftingVocab.BENCH_WORKERS_KEY])])
		_count_mark_claims("%s bar" % tag, _controller().strip(), [HudProductionVocab.BENCH_MARK, HudProductionVocab.CRAFTER_MARK])
		var spill := false
		for node in view.find_children("*", "Control", true, false):
			if node.is_visible_in_tree() and (node as Control).get_global_rect().end.x > detail.end.x + EDGE_EPSILON:
				spill = true
		h._assert_hud("%s rows: nothing spills past the panel" % tag, not spill)
		var small := _small_text_in(view)
		h._assert_hud("%s rows: nothing under the font floor (%s)" % [tag, small.slice(0, 3)], small.is_empty())
		if tag == "3840x1050":
			var bar: VScrollBar = _menu().scroll().get_v_scroll_bar()
			var heads_height := 0.0
			for node in view.find_children("*", "Control", true, false):
				if node.has_meta(HudProductionVocab.GROUP_HEAD_META):
					heads_height += (node as Control).size.y
			h._assert_hud("%s rows: the bench body shows at least eleven closed rows at once (page %.0f of %.0f, range %.0f)" % [tag, bar.page, 11.0 * HudProductionVocab.ORDER_ROW_HEIGHT, bar.max_value],
				bar.page >= 11.0 * HudProductionVocab.ORDER_ROW_HEIGHT)
		await h._save("production_rows_closed_%s" % tag)
		# the count column: a stepper on every order row, kit rows in whole kits
		var steppers_ok := true
		for row_key in [keys[0], keys[3], keys[4], kit_key, kit2_key]:
			var count_cell := _row_cell(_by_meta(view, HudProductionVocab.ROW_KEY_META, row_key), HudProductionVocab.CELL_COUNT)
			steppers_ok = steppers_ok and count_cell != null and count_cell.find_children("*", "Button", true, false).size() == 2
		h._assert_hud("%s rows: every item and kit row carries a count stepper (- 0 of N +)" % tag, steppers_ok)
		h._assert_hud("%s rows: a kit's count is whole kits made of kits (%s)" % [tag, _count_text(kit_row)],
			_count_text(kit_row) == "%d of %d" % [CraftingFixtures.KIT_ORDER_KITS_MADE, CraftingFixtures.KIT_ORDER_KITS])
		var floor_minus := _by_meta_dead(view, HudCraftingVocab.ORDER_DECREMENT_META, 3) as Button
		var kit2_minus := _by_meta_dead(view, HudProductionVocab.KIT_COUNT_MINUS_META, SECOND_KIT_ORDER) as Button
		var kit1_minus := _by_meta_dead(view, HudProductionVocab.KIT_COUNT_MINUS_META, CraftingFixtures.KIT_ORDER_ID) as Button
		h._assert_hud("%s rows: minus is dead at made + 1 (item) and at kits_made + 1 (kit), with the floor tooltip" % tag,
			floor_minus.disabled and floor_minus.tooltip_text == HudCraftingVocab.ORDER_COUNT_FLOOR_TOOLTIP
				and kit2_minus.disabled and kit2_minus.tooltip_text == HudProductionVocab.KIT_COUNT_FLOOR_TOOLTIP
				and not kit1_minus.disabled)
		if tag == "1920x1080":
			var lines: Array = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 4))
			h._assert_hud("%s rows: a closed item's + sends exactly one bench_order_count (%s)" % [tag, lines],
				lines == ["bench_order_count %d %d order 4 count 3" % [faction, band_id]])
			lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_DECREMENT_META, 6))
			h._assert_hud("%s rows: a closed item's - sends one count lower (%s)" % [tag, lines],
				lines == ["bench_order_count %d %d order 6 count 2" % [faction, band_id]])
			lines = await _lines_from(_by_meta(view, HudProductionVocab.KIT_COUNT_PLUS_META, CraftingFixtures.KIT_ORDER_ID))
			h._assert_hud("%s rows: a kit's + sends bench_kit_count one kit higher (%s)" % [tag, lines],
				lines == ["bench_kit_count %d %d kit_order %d count %d" % [faction, band_id, CraftingFixtures.KIT_ORDER_ID,
					CraftingFixtures.KIT_ORDER_KITS + 1]])
			lines = await _lines_from(_by_meta(view, HudProductionVocab.KIT_COUNT_MINUS_META, CraftingFixtures.KIT_ORDER_ID))
			h._assert_hud("%s rows: a kit's - sends one kit lower (%s)" % [tag, lines],
				lines == ["bench_kit_count %d %d kit_order %d count %d" % [faction, band_id, CraftingFixtures.KIT_ORDER_ID,
					CraftingFixtures.KIT_ORDER_KITS - 1]])
			# Shift steps by ten, and never under the fewest an order may ask for
			lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 4), true)
			h._assert_hud("%s rows: Shift and a click on + adds ten (%s)" % [tag, lines],
				lines == ["bench_order_count %d %d order 4 count %d" % [faction, band_id, 2 + StepControl.step_for(KEY_MASK_SHIFT)]])
			var stepped: Dictionary = ProductionStates.orders_of(band)[6]
			lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_DECREMENT_META, 6), true)
			h._assert_hud("%s rows: Shift and a click on - stops at one more than is made (%s)" % [tag, lines],
				lines == ["bench_order_count %d %d order 6 count %d" % [faction, band_id, int(stepped[HudCraftingVocab.ORDER_MADE_KEY]) + 1]])
			lines = await _lines_from(_by_meta(view, HudProductionVocab.KIT_COUNT_PLUS_META, CraftingFixtures.KIT_ORDER_ID), true)
			h._assert_hud("%s rows: Shift and a click on a kit's + adds ten kits (%s)" % [tag, lines],
				lines == ["bench_kit_count %d %d kit_order %d count %d" % [faction, band_id, CraftingFixtures.KIT_ORDER_ID,
					CraftingFixtures.KIT_ORDER_KITS + StepControl.step_for(KEY_MASK_SHIFT)]])
			lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 4))
			h._assert_hud("%s rows: the next plain click is one again (%s)" % [tag, lines],
				lines == ["bench_order_count %d %d order 4 count 3" % [faction, band_id]])
			h._assert_hud("%s rows: pressing a stepper did not open or close any row" % tag, _open_row_key(view) == "")
		# open and close, one at a time, in one lighter block with a coloured left edge
		h._assert_hud("%s rows: with nothing open there is no open block" % tag, _count_meta(view, HudProductionVocab.OPEN_BLOCK_META) == 0)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[4]))
		var open_block := _open_block(view)
		h._assert_hud("%s rows: pressing a row opens it in place, in one block (%s)" % [tag, _open_row_key(view)],
			_open_row_key(view) == keys[4] and _rung(view, HudWorkVocab.WORK_PRIORITY_HIGH) != null
				and _count_meta(view, HudProductionVocab.OPEN_BLOCK_META) == 1 and not _find_text(view, "How many"))
		var box := open_block.get_theme_stylebox("panel") as StyleBoxFlat
		h._assert_hud("%s rows: the open block has a lighter wash and a coloured left edge" % tag,
			box.bg_color.a > 0.0 and box.border_color == HudStyle.SIGNAL and box.border_width_left == HudProductionVocab.OPEN_BLOCK_EDGE_WIDTH
				and box.content_margin_top > 0.0 and box.content_margin_bottom > 0.0)
		var open_row := _by_meta(open_block, HudProductionVocab.ROW_KEY_META, keys[4]) as Control
		var caret := _row_cell(open_row, HudProductionVocab.CELL_CARET).get_child(0) as Label
		var closed_caret := _row_cell(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]), HudProductionVocab.CELL_CARET).get_child(0) as Label
		h._assert_hud("%s rows: the caret is large and turns down when open" % tag,
			caret.text == HudProductionVocab.ROW_CARET_OPEN and closed_caret.text == HudProductionVocab.ROW_CARET_CLOSED
				and caret.get_theme_font_size("font_size") >= HudProductionVocab.BODY_FONT_SIZE)
		var open_name := _row_cell(open_row, HudProductionVocab.CELL_NAME).find_children("*", "Label", true, false)[0] as Label
		h._assert_hud("%s rows: the open row's name is heavier" % tag, open_name.get_theme_font("font") is FontVariation)
		await h._save("production_rows_open_item_%s" % tag)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]))
		h._assert_hud("%s rows: opening another closes the first (one at a time)" % tag,
			_open_row_key(view) == keys[5] and _count_meta(view, HudProductionVocab.OPEN_BLOCK_META) == 1)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]))
		h._assert_hud("%s rows: pressing the open row closes it" % tag, _open_row_key(view) == "")
		# a kit opens to its parts: whole rows shifted right, a guide down their left, all in the kit's block
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
		item_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
		kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
		var part_row := _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) as Control
		var blocked_part := _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX + 1) as Control
		var kit_block := _open_block(view)
		h._assert_hud("%s rows: the open kit's block holds the kit row and its parts, and only those" % tag,
			kit_block != null and kit_block.is_ancestor_of(part_row) and kit_block.is_ancestor_of(blocked_part)
				and kit_block.is_ancestor_of(kit_row) and not kit_block.is_ancestor_of(item_row))
		var xs_item := _cell_xs(item_row)
		var xs_part := _cell_xs(part_row)
		var shifted := true
		for cell in ["caret", "dot", "name"]:
			shifted = shifted and absf(float(xs_part[cell]) - float(xs_item[cell]) - HudProductionVocab.ROW_PART_INDENT) < EDGE_EPSILON
		if xs_item.has("icon"):
			shifted = shifted and absf(float(xs_part["icon"]) - float(xs_item["icon"]) - HudProductionVocab.ROW_PART_INDENT) < EDGE_EPSILON
		var aligned := true
		for cell in ["bar", "count", "status", "up", "remove"]:
			if xs_item.has(cell):
				aligned = aligned and absf(float(xs_part[cell]) - float(xs_item[cell])) < EDGE_EPSILON
		h._assert_hud("%s rows: a part shifts as a WHOLE row (caret, dot, icon, name by %.0f px) and the other columns stay put" % [tag, HudProductionVocab.ROW_PART_INDENT],
			shifted and aligned and absf(part_row.size.y - item_row.size.y) < EDGE_EPSILON)
		var guide_a := _row_cell(part_row, HudProductionVocab.CELL_GUIDE)
		var guide_b := _row_cell(blocked_part, HudProductionVocab.CELL_GUIDE)
		h._assert_hud("%s rows: a thin guide line runs down the parts, joined row to row" % tag,
			guide_a != null and guide_b != null and guide_a.get_child_count() == 1
				and absf((guide_a.get_child(0) as ColorRect).size.x - HudProductionVocab.ROW_GUIDE_WIDTH) < EDGE_EPSILON
				and absf(guide_b.get_global_rect().position.y - guide_a.get_global_rect().end.y) <= float(HudProductionVocab.ORDER_LIST_SEPARATION) + EDGE_EPSILON)
		h._assert_hud("%s rows: a part shows plain text (%s), no stepper, no caret, ↑ and ✕ slots kept" % [tag, _count_text(part_row)],
			_row_cell(part_row, HudProductionVocab.CELL_UP) != null and _row_cell(part_row, HudProductionVocab.CELL_REMOVE) != null
				and part_row.find_children("*", "Button", true, false).is_empty()
				and _row_cell(part_row, HudProductionVocab.CELL_CARET).get_child_count() == 0
				and _count_text(part_row) == "%d of %d" % [CraftingFixtures.KIT_ORDER_SPEARS_MADE, CraftingFixtures.KIT_ORDER_SPEARS_COUNT])
		h._assert_hud("%s rows: a blocked part's dot gives the sim's reason (%s)" % [tag, _dot_tip(blocked_part)],
			_dot_tip(blocked_part).begins_with(CraftingFixtures.KIT_ORDER_SLED_REASON))
		await h._save("production_rows_open_kit_%s" % tag)
		await _press(part_row)
		h._assert_hud("%s rows: pressing a part opens nothing" % tag,
			_open_row_key(view) == kit_key and _count_meta(view, HudProductionVocab.OPEN_BLOCK_META) == 1 and _rung(view, HudWorkVocab.WORK_PRIORITY_HIGH) == null)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
		h._assert_hud("%s rows: pressing the open kit closes it, parts gone" % tag,
			_open_row_key(view) == "" and _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) == null)
	# a kit with whole kits already made: the minus floor sits above 1
	var floored := _mixed_band()
	for record in (floored["bench"] as Dictionary)["kit_orders"]:
		if int(record["id"]) == CraftingFixtures.KIT_ORDER_ID:
			record["kits_made"] = CraftingFixtures.KIT_ORDER_KITS - 1
	_feed([floored], FixturesProduction.three_basket_book(_fx))
	controller._set_scope(ProductionScope.of_band(entity))
	await h._settle()
	var floored_view := _controller().place_view()
	var floored_minus := _by_meta_dead(floored_view, HudProductionVocab.KIT_COUNT_MINUS_META, CraftingFixtures.KIT_ORDER_ID)
	var floored_plus := _by_meta_dead(floored_view, HudProductionVocab.KIT_COUNT_PLUS_META, CraftingFixtures.KIT_ORDER_ID)
	h._assert_hud("rows: a kit with %d of %d made has its minus dead (floor above 1) and its plus live" % [CraftingFixtures.KIT_ORDER_KITS - 1, CraftingFixtures.KIT_ORDER_KITS],
		floored_minus != null and floored_minus.disabled and floored_plus != null and not floored_plus.disabled)
	# the open row follows its order, survives a snapshot, and resets with the band
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller._set_scope(ProductionScope.of_band(entity))
	await h._settle()
	var view2 := _controller().place_view()
	await _press(_by_meta(view2, HudProductionVocab.ROW_KEY_META, keys[4]))
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("rows: an open row survives a snapshot", _open_row_key(view2) == keys[4])
	var raised := _mixed_band()
	var moved: Array = (raised["bench"] as Dictionary)["orders"]
	var swap: Variant = moved[3]
	moved[3] = moved[4]
	moved[4] = swap
	_feed([raised], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("rows: after a raise moves the order up, the open row is still that order (now index 3)",
		_open_row_key(view2) == keys[4] and _by_meta(_open_block(view2), HudCraftingVocab.ORDER_INCREMENT_META, 3) != null)
	var other := _band(1)
	_feed([raised, other], FixturesProduction.three_basket_book(_fx))
	controller._set_scope(ProductionScope.of_band(int(other["entity"])))
	await h._settle()
	controller._set_scope(ProductionScope.of_band(entity))
	await h._settle()
	h._assert_hud("rows: a scope change resets which row is open", _open_row_key(view2) == "")
	_feed([band], FixturesProduction.three_basket_book(_fx))
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## The block an open row sits in (null when none is open).
func _open_block(view: Node) -> Control:
	for node in view.find_children("*", "PanelContainer", true, false):
		if node.has_meta(HudProductionVocab.OPEN_BLOCK_META):
			return node as Control
	return null

## The identity key of the one open row, or "".
func _open_row_key(view: Node) -> String:
	var block := _open_block(view)
	if block == null:
		return ""
	var row := _by_meta_any(block, HudProductionVocab.ROW_KEY_META)
	return String(row.get_meta(HudProductionVocab.ROW_KEY_META)) if row != null else ""

func _count_text(row: Node) -> String:
	var cell := _row_cell(row, HudProductionVocab.CELL_COUNT)
	for node in cell.find_children("*", "Label", true, false):
		return (node as Label).text
	return ""

# ---- priority groups and drag and drop ------------------------------------------------------------------

## The pointer steps a drag takes, each a frame; the first moves well past the engine's drag threshold.
const DRAG_STEPS := 6
## How far inside a block's edge a drop point sits, so it is clearly on that boundary's side.
const DROP_EDGE_INSET := 3.0
const DRAG_FRAME_NAME := "production_drag_mid"

## The busy band with its units spread across the priority groups: High: baskets (0) and traps (3); Normal: the kit
## (parts 1, 2) and the sled (5); Low: clubs (4) and baskets (6). `low_empty` leaves Low with nothing in it.
func _pband(low_empty: bool = false) -> Dictionary:
	var band := FixturesProduction.busy_band(_fx)
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	(orders[3] as Dictionary)["priority"] = "high"
	(orders[6] as Dictionary)["priority"] = "low"
	if low_empty:
		(orders[4] as Dictionary)["priority"] = "normal"
		(orders[6] as Dictionary)["priority"] = "normal"
	return band

func _show_band(band: Dictionary) -> ProductionPlaceView:
	var controller := _controller()
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller._return = {}
	controller._picked = ""
	controller._set_scope(ProductionScope.of_band(int(band["entity"])))
	await h._settle()
	await h._settle()
	return controller.place_view()

## The unit rows top to bottom, as their keys.
func _row_keys_in_order(view: Node) -> Array:
	var rows: Array = []
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.ROW_KEY_META) and String(node.get_meta(HudProductionVocab.ROW_KEY_META)) != "" \
				and _row_cell(node, HudProductionVocab.CELL_GRIP) != null and _row_cell(node, HudProductionVocab.CELL_GRIP).get_child_count() == 1:
			rows.append(node)
	rows.sort_custom(func(a: Control, b: Control) -> bool: return a.get_global_rect().position.y < b.get_global_rect().position.y)
	var keys: Array = []
	for row in rows:
		keys.append(String((row as Control).get_meta(HudProductionVocab.ROW_KEY_META)))
	return keys

func _level_heads(view: Node) -> Array:
	var heads: Array = []
	for node in view.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.GROUP_HEAD_META):
			heads.append(node)
	heads.sort_custom(func(a: Control, b: Control) -> bool: return a.get_global_rect().position.y < b.get_global_rect().position.y)
	return heads

func _block_of(row: Control) -> Control:
	return row.get_parent().get_parent() as Control

func _pills(view: Node) -> int:
	return view.find_children("*", "PanelContainer", true, false).filter(
		func(n: Node) -> bool: return n.has_meta(HudProductionVocab.DROP_PILL_META)).size()

func _pill_lit(pill: PanelContainer) -> bool:
	return (pill.get_theme_stylebox("panel") as StyleBoxFlat).bg_color.a > 0.0

func _drop_line(view: Node) -> Control:
	for node in view.find_children("*", "ColorRect", true, false):
		if node.has_meta(HudProductionVocab.DROP_LINE_META):
			return node as Control
	return null

func _motion(point: Vector2, previous: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.relative = point - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	h.get_viewport().push_input(event)

## Press on `from` (canvas coordinates) and drag to `to` in frames, leaving the button DOWN. The pointer has moved
## well past the engine's threshold by the first step, so a drag starts exactly as it does for a player.
func _drag_begin(from: Vector2, to: Vector2) -> void:
	var viewport: Viewport = h.get_viewport()
	var start := _to_window(from)
	InputProbe.hover(viewport, start)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, start)
	await h.get_tree().process_frame
	var previous := start
	var target := _to_window(to)
	for step in range(1, DRAG_STEPS + 1):
		var next := start.lerp(target, float(step) / float(DRAG_STEPS))
		_motion(next, previous)
		previous = next
		await h.get_tree().process_frame
	await h.get_tree().process_frame

## **WHAT THE HARNESS CANNOT DRIVE.** The engine hit-tests a drag's hover and drop against the OPERATING SYSTEM's pointer,
## which pushed events never move (`Viewport.get_mouse_position` stays on the real cursor), so a pushed drag starts and
## runs for real but its target is never the point pushed. The target is therefore handed to the list's own engine
## entry points (`_can_drop_data`, `_drop_data`) with the live drag's data, and the engine is asked only for what it
## does reliably: starting the drag, the preview, the notifications and the release.
func _drag_over(point: Vector2) -> bool:
	var list: ProductionBenchGroups = _controller().place_view()._list
	var data: Variant = h.get_viewport().gui_get_drag_data()
	var accepted: bool = list._can_drop_data(point - list.get_global_rect().position, data)
	await h.get_tree().process_frame
	return accepted

## The engine drops only where `can_drop` said yes.
func _drag_drop(point: Vector2) -> void:
	var list: ProductionBenchGroups = _controller().place_view()._list
	var data: Variant = h.get_viewport().gui_get_drag_data()
	var at := point - list.get_global_rect().position
	if list._can_drop_data(at, data):
		list._drop_data(at, data)
	else:
		# "Nothing to drop here": the engine's own release would drop wherever the REAL pointer is, which is no point
		# this walk pushed, so the drag is spent here as it would be for a player releasing on a refused spot.
		list._dropped = true

func _drag_end(at: Vector2) -> void:
	InputProbe.release_left(h.get_viewport(), _to_window(at))
	await h._settle()

## A whole drag, returning the command lines it sent.
func _drag_lines(from: Vector2, to: Vector2) -> Array:
	var recording := _begin_lines()
	await _drag_begin(from, to)
	await _drag_over(to)
	_drag_drop(to)
	await _drag_end(to)
	return _end_lines(recording)

func _top_of(block: Control) -> Vector2:
	var rect := block.get_global_rect()
	return Vector2(rect.position.x + rect.size.x * 0.5, rect.position.y + DROP_EDGE_INSET)

func _foot_of(block: Control) -> Vector2:
	var rect := block.get_global_rect()
	return Vector2(rect.position.x + rect.size.x * 0.5, rect.end.y - DROP_EDGE_INSET)

func _priority_group_states() -> void:
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._canvas_size = Vector2i(1920, 1080)
	var band := _pband()
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band["band_id"])
	var keys := ProductionPlaceView._order_keys(orders)
	var kit_key := ProductionPlaceView._kit_key(CraftingFixtures.KIT_ORDER_ID)
	var view := await _show_band(band)
	var line_prefix := "bench_move %d %d" % [faction, band_id]

	# grouping: three headings, High then Normal then Low, each in queue order, however the priorities interleave
	var visual := _row_keys_in_order(view)
	var expected: Array = [keys[0], keys[3], kit_key, keys[5], keys[4], keys[6]]
	h._assert_hud("groups: units sit High, Normal, Low, each in queue order (%s)" % [visual], visual == expected)
	var heads := _level_heads(view)
	var head_levels: Array = []
	var head_text_ok := true
	for head in heads:
		head_levels.append(String(head.get_meta(HudProductionVocab.GROUP_HEAD_META)))
		var words := (head as Control).find_children("*", "Label", true, false)
		head_text_ok = head_text_ok and words.size() == 1 \
			and (words[0] as Label).get_theme_font_size("font_size") == HudProductionVocab.BODY_FONT_SIZE \
			and (words[0] as Label).get_theme_font_size("font_size") < HudProductionVocab.BAND_SECTION_FONT_SIZE \
			and (words[0] as Label).get_theme_color("font_color") == HudStyle.INK_DIM \
			and (words[0] as Label).text == String(HudWorkVocab.WORK_PRIORITY_FACES[head_levels.back()])
	h._assert_hud("groups: three headings High, Normal, Low, body size in dim ink, under the section headings (%s)" % [head_levels],
		head_levels == ["high", "normal", "low"] and head_text_ok)
	h._assert_hud("groups: a row carries no High or Low chip (the heading says it)",
		_by_meta_any(view, HudCraftingVocab.ORDER_PRIORITY_LINK_META) == null)
	var raise_ok := _by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 0) == null
	for index in [3, 4, 5, 6]:
		raise_ok = raise_ok and _by_meta(view, HudCraftingVocab.ORDER_RAISE_META, index) != null
	h._assert_hud("groups: the arrow is absent only on the first unit of High, and it is the stored index that names an order",
		raise_ok and _by_meta(view, HudCraftingVocab.KIT_ORDER_RAISE_META, CraftingFixtures.KIT_ORDER_ID) != null)
	var up_tip := (_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 5) as Button).tooltip_text
	h._assert_hud("groups: the arrow's tooltip is few words (%s)" % up_tip, up_tip == HudCraftingVocab.ORDER_RAISE_TOOLTIP and up_tip.split(" ").size() <= 4)
	var lines: Array = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 5))
	h._assert_hud("groups: an arrow sends the STORED index (%s)" % [lines], lines == ["bench_raise %d %d order 5" % [faction, band_id]])

	# the grip: on every unit row, dim at rest, bright on hover, the drag cursor
	var sled_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	var grip_cell := _row_cell(sled_row, HudProductionVocab.CELL_GRIP)
	var grip := grip_cell.get_child(0) as ProductionGrip if grip_cell != null and grip_cell.get_child_count() == 1 else null
	h._assert_hud("groups: a unit row has a grip with the drag cursor", grip != null and grip.mouse_default_cursor_shape == Control.CURSOR_DRAG)
	var dim_before: bool = grip != null and not grip._lit
	InputProbe.hover(h.get_viewport(), _to_window(_press_point(sled_row)))
	await h.get_tree().process_frame
	h._assert_hud("groups: the grip is brighter while the pointer is on the row", dim_before and grip._lit)
	InputProbe.hover(h.get_viewport(), _to_window(Vector2(2.0, 2.0)))
	await h.get_tree().process_frame

	# a drag within a group, mid-drag state, then the drop
	var kit_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	var to := _top_of(_block_of(kit_row))
	var recording := _begin_lines()
	await _drag_begin(_press_point(sled_row), to)
	await _drag_over(to)
	var line := _drop_line(view)
	h._assert_hud("drag: the engine's own drag is running, the source block dims, one bright line shows at the top of Normal",
		h.get_viewport().gui_is_dragging() and absf(_block_of(sled_row).modulate.a - HudProductionVocab.DRAG_SOURCE_ALPHA) < 0.01
			and line != null and line.visible and absf(line.get_global_rect().get_center().y - _block_of(kit_row).get_global_rect().position.y) <= DROP_EDGE_INSET)
	await h._save(DRAG_FRAME_NAME)
	_drag_drop(to)
	await _drag_end(to)
	lines = _end_lines(recording)
	h._assert_hud("drag: within a group sends ONE line with the stored index and the group's place (%s)" % [lines],
		lines == ["%s order 5 priority normal place 0" % line_prefix])
	h._assert_hud("drag: the dim and the line are gone after the drop", not h.get_viewport().gui_is_dragging()
		and _block_of(sled_row).modulate.a == 1.0 and not _drop_line(view).visible)
	h._assert_hud("drag: a drop that changed nothing opened nothing", _open_row_key(view) == "")

	# across groups, into the gap between two Low units
	var traps_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
	var clubs_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[4]) as Control
	lines = await _drag_lines(_press_point(traps_row), _foot_of(_block_of(clubs_row)) + Vector2(0.0, DROP_EDGE_INSET))
	h._assert_hud("drag: across groups sends the new level and the place counted without the moved unit (%s)" % [lines],
		lines == ["%s order 3 priority low place 1" % line_prefix])

	# a whole kit by its row, parts and details travel with it
	view = await _show_band(band)
	traps_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
	kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	lines = await _drag_lines(_press_point(kit_row), _foot_of(_block_of(traps_row)) + Vector2(0.0, DROP_EDGE_INSET))
	h._assert_hud("drag: a kit dragged by its row sends kit_order (%s)" % [lines], lines == ["%s kit_order %d priority high place 2" % [line_prefix, CraftingFixtures.KIT_ORDER_ID]])

	# the same place, and outside the list: nothing is sent
	view = await _show_band(band)
	sled_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	lines = await _drag_lines(_press_point(sled_row), _foot_of(_block_of(sled_row)) + Vector2(0.0, DROP_EDGE_INSET))
	h._assert_hud("drag: dropping just below itself sends nothing (%s)" % [lines], lines.is_empty())
	lines = await _drag_lines(_press_point(sled_row), _top_of(_block_of(sled_row)))
	h._assert_hud("drag: dropping just above itself sends nothing (%s)" % [lines], lines.is_empty())
	recording = _begin_lines()
	await _drag_begin(_press_point(sled_row), _top_of(_block_of(sled_row)))
	await _drag_over(_top_of(_block_of(sled_row)))
	h._assert_hud("drag: no line is drawn where nothing would change", not _drop_line(view).visible)
	await _drag_end(_top_of(_block_of(sled_row)))
	_end_lines(recording)
	var outside: Vector2 = _menu().head_of(HudProductionVocab.SECTION_GOODS).get_global_rect().get_center()
	lines = await _drag_lines(_press_point(sled_row), outside)
	h._assert_hud("drag: dropping outside the list sends nothing (%s)" % [lines], lines.is_empty())
	h._assert_hud("drag: none of that opened a row", _open_row_key(view) == "")

	# a button stays a button, a part is not draggable
	var plus := _by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 5) as Control
	await _drag_begin(plus.get_global_rect().get_center(), plus.get_global_rect().get_center() + Vector2(0.0, 120.0))
	h._assert_hud("drag: a press that moves off a stepper button starts no drag", not h.get_viewport().gui_is_dragging())
	await _drag_end(plus.get_global_rect().get_center() + Vector2(0.0, 120.0))
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
	var part_row := _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) as Control
	h._assert_hud("drag: a part of an open kit has no grip", part_row != null and _row_cell(part_row, HudProductionVocab.CELL_GRIP).get_child_count() == 0)
	await _drag_begin(_press_point(part_row), _press_point(part_row) + Vector2(0.0, 150.0))
	h._assert_hud("drag: a part starts no drag", not h.get_viewport().gui_is_dragging())
	await _drag_end(_press_point(part_row) + Vector2(0.0, 150.0))
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))

	# the line never lands inside an open kit: pointer over its parts, the line sits at the block's top or foot
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
	kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	sled_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	var open_block := _block_of(kit_row)
	part_row = _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) as Control
	# A High order, so both of the kit block's edges are moves; the pointer is on the first part's top edge.
	var over_part := Vector2(part_row.get_global_rect().get_center().x, part_row.get_global_rect().position.y + 2.0)
	var mover := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
	await _drag_begin(_press_point(mover), over_part)
	await _drag_over(over_part)
	line = _drop_line(view)
	var line_y := line.get_global_rect().get_center().y
	var block_rect := open_block.get_global_rect()
	h._assert_hud("drag: over an open kit's parts the line sits on the block's edge, not inside it (line %.0f, block %.0f to %.0f)" % [line_y, block_rect.position.y, block_rect.end.y],
		line.visible and (absf(line_y - block_rect.position.y) <= DROP_EDGE_INSET or absf(line_y - block_rect.end.y) <= DROP_EDGE_INSET))
	await _drag_end(Vector2(2.0, 2.0))
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))

	# Esc cancels the drag and does NOT also close the overlay
	view = await _show_band(band)
	sled_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	var closes_before := _close_requests
	recording = _begin_lines()
	await _drag_begin(_press_point(sled_row), _top_of(_block_of(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control)))
	# `Main` reads Escape in `_unhandled_input`; the probe stands in for it and counts the Escapes that get that far.
	var probe_source := GDScript.new()
	probe_source.source_code = "extends Node\nvar seen := 0\nfunc _unhandled_input(event: InputEvent) -> void:\n\tif event is InputEventKey and (event as InputEventKey).pressed:\n\t\tseen += 1\n"
	probe_source.reload()
	var probe := Node.new()
	probe.set_script(probe_source)
	h.add_child(probe)
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	h.get_viewport().push_input(escape)
	await h._settle()
	var reached_main: int = probe.seen
	h._assert_hud("esc: the drag is cancelled, the overlay stays open and the key never reaches `Main` (%d)" % reached_main,
		not h.get_viewport().gui_is_dragging() and h._hud.is_production_open() and _close_requests == closes_before
			and reached_main == 0)
	h.get_viewport().push_input(escape)
	await h._settle()
	h._assert_hud("esc: with no drag the same key DOES reach `Main` (the probe works)", probe.seen == 1)
	probe.queue_free()
	await _drag_end(_top_of(_block_of(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control)))
	lines = _end_lines(recording)
	h._assert_hud("esc: a cancelled drag sends nothing and opens nothing (%s)" % [lines], lines.is_empty() and _open_row_key(view) == "")

	# an empty group is a place to drop into
	var empty_band := _pband(true)
	view = await _show_band(empty_band)
	heads = _level_heads(view)
	h._assert_hud("groups: an empty Low still has its heading (%d headings)" % heads.size(), heads.size() == 3
		and String(heads[2].get_meta(HudProductionVocab.GROUP_HEAD_META)) == "low")
	traps_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
	var low_head: Control = heads[2]
	var pill := _by_meta(view, HudProductionVocab.DROP_PILL_META, true) as PanelContainer
	h._assert_hud("groups: the empty group, and only it, says it can be dragged into", pill != null
		and _find_text(pill, HudProductionVocab.DROP_PILL_LABEL) and _pills(view) == 1 and not _pill_lit(pill)
		and pill.get_global_rect().position.y >= low_head.get_global_rect().end.y)
	await h._save("production_empty_group_pill")
	var nobody := empty_band.duplicate(true)
	(nobody["bench"] as Dictionary)[HudCraftingVocab.BENCH_WORKERS_KEY] = 0
	view.render(nobody, "", controller._book)
	await h._settle()
	var head_words := _by_meta_any(view, HudProductionVocab.PLACE_HEAD_META).get_child(1) as Label
	h._assert_hud("bench heading: nobody at work is said in words (%s)" % head_words.text,
		head_words.text == "No one crafting" and head_words.get_theme_color("font_color") == HudStyle.INK_DIM)
	await h._save("production_nobody_crafting")
	view = await _show_band(empty_band)
	traps_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
	pill = _by_meta(view, HudProductionVocab.DROP_PILL_META, true) as PanelContainer
	var foot := pill.get_global_rect().get_center()
	recording = _begin_lines()
	await _drag_begin(_press_point(traps_row), foot)
	await _drag_over(foot)
	line = _drop_line(view)
	h._assert_hud("drag: over an empty group its pill lights and no line shows", not line.visible and _pill_lit(pill))
	_drag_drop(foot)
	await _drag_end(foot)
	lines = _end_lines(recording)
	h._assert_hud("drag: into an empty group sends place 0 (%s)" % [lines], lines == ["%s order 3 priority low place 0" % line_prefix])

	# a snapshot mid-drag is held, then applied when the drag ends
	view = await _show_band(band)
	sled_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	var list_before: Object = view._list
	var reshuffled := _pband()
	((reshuffled["bench"] as Dictionary)["orders"][3] as Dictionary)["priority"] = "normal"
	recording = _begin_lines()
	await _drag_begin(_press_point(sled_row), _top_of(_block_of(kit_row)))
	_feed([reshuffled], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("snapshot: a refresh mid-drag does not rebuild the list under the cursor",
		is_instance_valid(list_before) and view._list == list_before and h.get_viewport().gui_is_dragging()
			and _row_keys_in_order(view) == expected)
	await _drag_over(_top_of(_block_of(kit_row)))
	_drag_drop(_top_of(_block_of(kit_row)))
	await _drag_end(_top_of(_block_of(kit_row)))
	lines = _end_lines(recording)
	h._assert_hud("snapshot: the drop still lands on the order it was for (%s)" % [lines], lines == ["%s order 5 priority normal place 0" % line_prefix])
	h._assert_hud("snapshot: the held refresh is applied when the drag ends (traps now Normal)",
		_row_keys_in_order(view) == [keys[0], kit_key, keys[3], keys[5], keys[4], keys[6]])

	# the dragged order gone, or its index naming another order: the drop sends nothing
	view = await _show_band(band)
	sled_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	kit_row = _by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key) as Control
	var without_sled := _pband()
	((without_sled["bench"] as Dictionary)["orders"] as Array).remove_at(5)
	recording = _begin_lines()
	await _drag_begin(_press_point(sled_row), _top_of(_block_of(kit_row)))
	_feed([without_sled], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	await _drag_over(_top_of(_block_of(kit_row)))
	_drag_drop(_top_of(_block_of(kit_row)))
	await _drag_end(_top_of(_block_of(kit_row)))
	lines = _end_lines(recording)
	h._assert_hud("snapshot: a dragged order that is gone sends nothing (%s)" % [lines], lines.is_empty())

	# the open row stays the same order after a move: two baskets orders, the later one open, the earlier moved past it
	view = await _show_band(band)
	var later_basket := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[6]) as Control
	await _press(later_basket)
	var first_basket := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
	later_basket = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[6]) as Control
	var target := _foot_of(_block_of(later_basket))
	lines = await _drag_lines(_press_point(first_basket), target)
	h._assert_hud("open row: moving the earlier baskets order past the open one sends one line (%s)" % [lines],
		lines == ["%s order 0 priority low place 2" % line_prefix])
	h._assert_hud("open row: the open key is held until the queue answers, then follows its order (%s)" % [view._pending_open],
		view._open_key == "0:baskets#1" and String(view._pending_open.get("to", "")) == "0:baskets#0")
	var moved_orders: Array = (_pband()["bench"] as Dictionary)["orders"]
	var moved_basket: Dictionary = moved_orders.pop_front()
	moved_basket["priority"] = "low"
	moved_orders.append(moved_basket)
	var after := _pband()
	(after["bench"] as Dictionary)["orders"] = moved_orders
	_feed([after], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	var now_open := _open_block(view)
	var hands_index := 5
	h._assert_hud("open row: after the move arrives the SAME order (the later baskets) is the open one",
		now_open != null and _by_meta(now_open, HudCraftingVocab.ORDER_INCREMENT_META, hands_index) != null and _open_row_key(view) == "0:baskets#0")
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, "0:baskets#0"))
	h._assert_hud("open row: a plain click closes it again", _open_row_key(view) == "")

	# STORED order is not RANK order: the two baskets orders sit in the queue as 0 (Low) and 6 (High), so the displayed
	# first (High) is `#0` although it is stored second. A key counts in rank order.
	var tangled := _pband()
	var tangled_orders: Array = (tangled["bench"] as Dictionary)["orders"]
	(tangled_orders[0] as Dictionary)["priority"] = "low"
	(tangled_orders[6] as Dictionary)["priority"] = "high"
	var tangled_keys := ProductionPlaceView._order_keys(tangled_orders)
	h._assert_hud("rank keys: the High baskets order stored second is #0, the Low one stored first is #1 (%s, %s)" % [tangled_keys[6], tangled_keys[0]],
		tangled_keys[6] == "0:baskets#0" and tangled_keys[0] == "0:baskets#1")
	# a priority press: open the Low one (index 0), press High; stored first among the two, it becomes #0
	view = await _show_band(tangled)
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, tangled_keys[0]))
	lines = await _lines_from(_rung(view, HudWorkVocab.WORK_PRIORITY_HIGH))
	h._assert_hud("rank keys: the High rung sends the stored index (%s)" % [lines], lines == ["bench_priority %d %d order 0 high" % [faction, band_id]])
	h._assert_hud("rank keys: a priority press predicts the new key by rank order (%s)" % [view._pending_open],
		String(view._pending_open.get("to", "")) == "0:baskets#0" and view._open_key == "0:baskets#1")
	(tangled_orders[0] as Dictionary)["priority"] = "high"
	_feed([tangled], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("rank keys: after the priority arrives the same order (index 0) is open",
		_open_row_key(view) == "0:baskets#0" and _by_meta(_open_block(view), HudCraftingVocab.ORDER_INCREMENT_META, 0) != null)
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, "0:baskets#0"))
	# the arrow: both High with the baskets orders adjacent in rank, the open one (stored 0) is passed by the other
	var passed := _pband()
	var passed_orders: Array = (passed["bench"] as Dictionary)["orders"]
	(passed_orders[3] as Dictionary)["priority"] = "normal"
	(passed_orders[6] as Dictionary)["priority"] = "high"
	var passed_keys := ProductionPlaceView._order_keys(passed_orders)
	view = await _show_band(passed)
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, passed_keys[0]))
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 6))
	h._assert_hud("rank keys: the arrow on the second High unit sends its stored index (%s)" % [lines], lines == ["bench_raise %d %d order 6" % [faction, band_id]])
	h._assert_hud("rank keys: the arrow predicts the open order is now #1 (%s)" % [view._pending_open],
		passed_keys[0] == "0:baskets#0" and String(view._pending_open.get("to", "")) == "0:baskets#1")
	var swapped: Array = passed_orders.duplicate()
	var first_basket_order: Variant = swapped[0]
	swapped[0] = swapped[6]
	swapped[6] = first_basket_order
	(passed["bench"] as Dictionary)["orders"] = swapped
	_feed([passed], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("rank keys: after the arrow arrives the SAME order (now stored at 6) is the open one",
		_open_row_key(view) == "0:baskets#1" and _by_meta(_open_block(view), HudCraftingVocab.ORDER_INCREMENT_META, 6) != null)
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, "0:baskets#1"))
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	_feed([band], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()

# ---- the one menu --------------------------------------------------------------------------------------

func _marks_in(root: Node) -> Array[Control]:
	var out: Array[Control] = []
	for node in root.find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.SCOPE_ICON_META):
			out.append(node as Control)
	return out

## The first mark's art in `root`, or null.
func _mark_texture(root: Node) -> Texture2D:
	for mark in _marks_in(root):
		if mark is TextureRect:
			return (mark as TextureRect).texture
	return null

func _iconed_items(picker: OptionButton) -> int:
	var count := 0
	for i in range(picker.item_count):
		if picker.get_item_icon(i) != null:
			count += 1
	return count

func _caret_text(section: String) -> String:
	for node in _menu().head_of(section).find_children("*", "Label", true, false):
		if node.has_meta(HudProductionVocab.SECTION_CARET_META):
			return (node as Label).text
	return ""

func _section_visible(section: String) -> bool:
	var scroll := _menu().goods_scroll() if section == HudProductionVocab.SECTION_GOODS else _menu().bench_scroll()
	return scroll.is_visible_in_tree()

## Every goods tile now showing, in grid order.
func _goods_tiles() -> Array[Control]:
	var out: Array[Control] = []
	for grid in _controller().rail().find_children("*", "GridContainer", true, false):
		for tile in grid.get_children():
			out.append(tile as Control)
	return out

## The names the shown tiles' hovers open with.
func _tile_names() -> Array[String]:
	var out: Array[String] = []
	for tile in _goods_tiles():
		out.append(tile.tooltip_text.split("\n")[0])
	return out

func _title_label(section: String) -> Label:
	for node in _menu().head_of(section).find_children("*", "Label", true, false):
		if node.has_meta(HudProductionVocab.SECTION_TITLE_META):
			return node as Label
	return null

func _goods_tab(group: String) -> Control:
	for tab in _controller().rail().tabs().get_children():
		if String(tab.get_meta(HudProductionVocab.TAB_META)) == group:
			return tab as Control
	return null

func _rail_groups() -> Array:
	return ProductionModel.rail_groups(_controller()._members_for_harness(), _controller()._book)

## A good in a group other than `group`, its key.
func _good_outside(group: String) -> Dictionary:
	for entry in _rail_groups():
		if String((entry as Dictionary)[HudProductionVocab.GROUP]) != group:
			return ((entry as Dictionary)[HudProductionVocab.GOODS] as Array)[0]
	return {}

func _goods_state() -> Array:
	var menu := _menu()
	return [menu.get_global_rect().size.y, menu.bench_column().get_global_rect(), menu.head_of(HudProductionVocab.SECTION_BENCH).get_global_rect()]

func _one_menu_states() -> void:
	var controller := _controller()
	ProductionMenu.reset_memory()
	h._canvas_size = Vector2i(1920, 1080)
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	_feed(_bands(6, true))
	controller._return = {}
	controller._picked = ""
	controller._open_entity = -1
	controller._close_make()
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	await h._settle()
	var goods := HudProductionVocab.SECTION_GOODS
	var bench := HudProductionVocab.SECTION_BENCH
	var menu := _menu()
	var kit := HudCraftingVocab.GROUP_KIT
	var stock := HudCraftingVocab.GROUP_STOCK
	# the two columns, side by side under the bar
	var bar_rect := menu.bar_slot().get_global_rect()
	var goods_col := menu.goods_column().get_global_rect()
	var bench_col := menu.bench_column().get_global_rect()
	var goods_head := menu.head_of(goods).get_global_rect()
	var bench_head := menu.head_of(bench).get_global_rect()
	h._assert_hud("one menu: goods stands LEFT of the bench, the tops equal (%.1f, %.1f), both under the bar" % [goods_col.position.y, bench_col.position.y],
		goods_col.end.x <= bench_col.position.x + EDGE_EPSILON and absf(goods_col.position.y - bench_col.position.y) < EDGE_EPSILON
			and absf(goods_head.position.y - bench_head.position.y) < EDGE_EPSILON and bar_rect.end.y <= goods_col.position.y + EDGE_EPSILON)
	var goods_words := _title_label(goods)
	var bench_words := _title_label(bench)
	h._assert_hud("one menu: the two headings' words stand level (centres %.1f and %.1f) and the carets and marks are centred on the same line"
			% [goods_words.get_global_rect().get_center().y, bench_words.get_global_rect().get_center().y],
		absf(goods_words.get_global_rect().get_center().y - bench_words.get_global_rect().get_center().y) < EDGE_EPSILON
			and absf(menu.head_of(goods).get_global_rect().size.y - menu.head_of(bench).get_global_rect().size.y) < EDGE_EPSILON)
	var rule_rect: Rect2 = (menu.find_child("ProductionColumnRule", true, false) as Control).get_global_rect()
	h._assert_hud("one menu: the hairline has %d px clear on each side (%.1f left, %.1f right)" % [HudProductionVocab.GOODS_RULE_GAP,
			rule_rect.position.x - goods_col.end.x, bench_col.position.x - rule_rect.end.x],
		absf(rule_rect.position.x - goods_col.end.x - HudProductionVocab.GOODS_RULE_GAP) < EDGE_EPSILON
			and absf(bench_col.position.x - rule_rect.end.x - HudProductionVocab.GOODS_RULE_GAP) < EDGE_EPSILON)
	h._assert_hud("one menu: the goods column is its fixed width (%.0f) and the bench has no caret and is no press target" % goods_col.size.x,
		absf(goods_col.size.x - ProductionLayout.goods_open_width()) < EDGE_EPSILON
			and menu.head_of(bench).find_children("*", "Label", true, false).filter(
				func(n: Node) -> bool: return n.has_meta(HudProductionVocab.SECTION_CARET_META)).is_empty()
			and not menu.head_of(bench).find_children("*", "PanelContainer", true, false).any(
				func(n: Node) -> bool: return (n as Control).mouse_filter == Control.MOUSE_FILTER_STOP))
	h._assert_hud("one menu: goods starts open with a caret that says so; the heading reads '%s' and the bench names the scope (%s)" % [_heading_text(goods), _bench_title()],
		menu.goods_shown() and _caret_text(goods) == HudProductionVocab.ROW_CARET_OPEN
			and _heading_text(goods) == HudProductionVocab.GOODS_HEAD_TEXT and _bench_title() == ProductionScope.whole_label())
	h._assert_hud("one menu: the panels are one: the rail, the strip and the pages all sit inside the menu's card",
		menu.is_ancestor_of(controller.rail()) and menu.is_ancestor_of(controller.strip())
			and menu.is_ancestor_of(controller.bench_list()) and not _find_text(controller.rail(), HudProductionVocab.GOODS_HEAD_TEXT))
	await h._save("production_menu_both_open")

	# the tabs: one per group, words kept, the first group showing
	var tab_words: Array[String] = []
	for tab in controller.rail().tabs().get_children():
		tab_words.append((tab.find_children("*", "Label", true, false)[0] as Label).text)
	h._assert_hud("goods tabs: one per group, in the ledger's order, with words (%s), under the heading and not inside the scrolling tiles" % [tab_words],
		tab_words == ["Gear", "Bench tools", "Materials"] and menu.tabs_slot().is_ancestor_of(controller.rail().tabs())
			and not menu.goods_scroll().is_ancestor_of(controller.rail().tabs())
			and controller.rail().tabs().get_global_rect().position.y >= goods_head.end.y - EDGE_EPSILON
			and controller.rail().shown_group() == kit)
	var kit_names := _tile_names()
	var before := _goods_state()
	var tiles_before := _goods_tiles().size()
	await _press(_goods_tab(stock))
	var stock_names := _tile_names()
	h._assert_hud("goods tabs: pressing Materials swaps the tiles (%d Gear, %d Materials) and no name is in both" % [kit_names.size(), stock_names.size()],
		controller.rail().shown_group() == stock and not stock_names.is_empty() and tiles_before == kit_names.size()
			and kit_names.all(func(n: String) -> bool: return not stock_names.has(n)))
	var after := _goods_state()
	h._assert_hud("goods tabs: the card's height (%.0f vs %.0f) and the bench column are where they were" % [before[0], after[0]],
		absf(float(before[0]) - float(after[0])) < EDGE_EPSILON and before[1] == after[1] and before[2] == after[2])
	await h._save("production_goods_materials_tab")
	# tiles: art, count, rate; no name; the hover names it
	var nameless := true
	var hover_ok := true
	var fitted := true
	var column_rect := menu.goods_scroll().get_global_rect()
	var sized := true
	var unarted: Array[String] = []
	for tab_group in [kit, stock, HudCraftingVocab.GROUP_TOOL]:
		await _press(_goods_tab(tab_group))
		for tile in _goods_tiles():
			var good_name := tile.tooltip_text.split("\n")[0]
			var has_art := not tile.find_children("*", "TextureRect", true, false).is_empty()
			var words: Array[String] = []
			for label in tile.find_children("*", "Label", true, false):
				words.append((label as Label).text)
			if not has_art:
				unarted.append(good_name)
			nameless = nameless and (words.has(good_name) != has_art)
			hover_ok = hover_ok and tile.tooltip_text.split("\n").size() >= 2 and tile.tooltip_text.split("\n")[1].ends_with(" on hand")
			fitted = fitted and column_rect.grow(EDGE_EPSILON).encloses(tile.get_global_rect())
			sized = sized and tile.size.is_equal_approx(Vector2(HudProductionVocab.GOODS_TILE_WIDTH, tile.size.y)) \
				and absf(tile.size.y - _goods_tiles()[0].size.y) < EDGE_EPSILON
	h._assert_hud("goods tiles: no name text on a tile with art, a name stands in for missing art (%s), and every hover opens with the name then 'N on hand'" % [unarted],
		nameless and hover_ok)
	h._assert_hud("goods tiles: every tile fits the goods column and the tiles of a tab are one size", fitted and sized)
	var tab_row := controller.rail().tabs().get_global_rect()
	h._assert_hud("goods tabs: the tab row fits the goods column", tab_row.end.x <= goods_col.end.x + EDGE_EPSILON)
	await _press(_goods_tab(kit))

	# a pick in another group: the tab follows, goods stays, the page shows beside it
	var other: Dictionary = _good_outside(kit)
	var other_group := String(_group_id_of(String(other[HudProductionVocab.GOOD_KEY])))
	controller._on_good_picked(String(other[HudProductionVocab.GOOD_KEY]))
	await h._settle()
	await h._settle()
	h._assert_hud("one menu: picking a good in another group (%s) moves the tab to it (%s), goods stays open and the page shows beside it" % [other_group, controller.rail().shown_group()],
		controller.rail().shown_group() == other_group and menu.goods_shown() and _section_visible(goods) and controller.good_view().visible
			and menu.goods_column().get_global_rect().end.x <= controller.good_view().get_global_rect().position.x + EDGE_EPSILON)
	await _press(_goods_tab(kit))
	_feed(_bands(6, true))
	controller.render()
	await h._settle()
	h._assert_hud("goods tabs: a snapshot re-render does not move the tab off the player's choice", controller.rail().shown_group() == kit)
	controller._on_good_picked(String(other[HudProductionVocab.GOOD_KEY]))
	await h._settle()
	controller._on_good_picked(String(other[HudProductionVocab.GOOD_KEY]))
	await h._settle()
	await _press(_goods_tab(kit))

	# fold: the menu narrows by the difference and unfolding restores it
	var menu_width := menu.size.x
	var menu_at := menu.get_global_rect().position
	var bench_width := menu.bench_column().size.x
	await _press(menu.head_of(goods))
	h._assert_hud("one menu: folding the goods does not move the menu", menu.get_global_rect().position == menu_at)
	h._assert_hud("one menu: pressing the Goods heading folds it to a strip (%s); the menu narrows by %.0f and the bench keeps its width"
			% [_caret_text(goods), ProductionLayout.goods_open_width() - HudProductionVocab.GOODS_FOLDED_WIDTH],
		not menu.goods_shown() and not _section_visible(goods) and _caret_text(goods) == HudProductionVocab.ROW_CARET_CLOSED
			and absf((menu_width - menu.size.x) - (ProductionLayout.goods_open_width() - HudProductionVocab.GOODS_FOLDED_WIDTH)) < EDGE_EPSILON
			and absf(menu.bench_column().size.x - bench_width) < EDGE_EPSILON and _heading_text(goods) == ""
			and menu.head_of(goods).find_children("*", "PanelContainer", true, false).any(
				func(n: Node) -> bool: return (n as Control).tooltip_text == HudProductionVocab.GOODS_HEAD_TEXT))
	await h._save("production_menu_goods_closed")
	# remembered across closing the menu, changing village and the tab
	_set_channel("")
	await h._settle()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	await h._settle()
	h._assert_hud("one menu: a folded Goods stays folded after the menu is closed and opened, in the same place",
		not menu.goods_shown() and menu.get_global_rect().position == menu_at)
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	h._assert_hud("one menu: …and after the scope changes", not menu.goods_shown())
	await _press(menu.head_of(goods))
	h._assert_hud("one menu: pressing the strip unfolds it and the width comes back (%.0f)" % menu.size.x,
		menu.goods_shown() and _section_visible(goods) and absf(menu.size.x - menu_width) < EDGE_EPSILON)
	await _press(_goods_tab(stock))
	_set_channel("")
	await h._settle()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	await h._settle()
	h._assert_hud("one menu: the chosen tab survives closing and opening the menu and a scope change", controller.rail().shown_group() == stock)
	await _press(_goods_tab(kit))
	await _press(menu.head_of(goods))
	await _press(menu.head_of(goods))

	# a good clicked
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	await h._settle()
	h._assert_hud("one menu: clicking a good shows the good's page in the bench column and goods stays",
		_section_visible(bench) and controller.good_view().visible and menu.goods_shown())
	var title_again := false
	for label in controller.good_view().find_children("*", "Label", true, false):
		title_again = title_again or ((label as Label).text == "Baskets" and (label as Label).label_settings == null
			and (label as Label).get_theme_font_size("font_size") == HudProductionVocab.TITLE_FONT_SIZE)
	h._assert_hud("one menu: the bench heading names the good (%s) and wears its art, and the page prints no title of its own" % _bench_title(),
		_bench_title() == "Baskets" and _mark_texture(menu.head_of(bench)) == ProductionWidgets.icon_for("baskets") and not title_again)
	await h._save("production_menu_good_page")

	# the headings and bar never scroll away
	_feed(_bands(MANY_BANDS, true))
	controller._picked = ""
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	await h._settle()
	var bar_before := menu.bar_slot().get_global_rect()
	var bench_head_before := menu.head_of(bench).get_global_rect()
	var goods_head_before := menu.head_of(goods).get_global_rect()
	var scroll := menu.bench_scroll()
	var tile_before := _goods_tiles()[0].get_global_rect()
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await h._settle()
	h._assert_hud("one menu: with %d benches the bench body scrolls (range %.0f)" % [MANY_BANDS, scroll.get_v_scroll_bar().max_value],
		scroll.scroll_vertical > 0)
	h._assert_hud("one menu: scrolled to the end, the bar and both headings have not moved, nor has a goods tile",
		menu.bar_slot().get_global_rect() == bar_before and menu.head_of(bench).get_global_rect() == bench_head_before
			and menu.head_of(goods).get_global_rect() == goods_head_before
			and _goods_tiles()[0].get_global_rect() == tile_before)
	scroll.scroll_vertical = 0
	_feed(_bands(6, true))

	# the icons: band, tribe, city, in every place
	var bands := _controller()._bands()
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	await h._settle()
	await h._settle()
	h._assert_hud("icons: a band's heading wears its stage's art (camp)", _mark_texture(menu.head_of(bench)) == StageSprites.for_stage("camp")
		and StageSprites.for_stage("camp") != null)
	var picker := _find_option_button(controller.strip())
	h._assert_hud("icons: the scope picker's entries carry the marks (%d)" % (_iconed_items(picker) if picker != null else -1),
		picker != null and _iconed_items(picker) >= 2)
	h._assert_hud("icons: the closed face names a band inside a folded tribe and still wears its art (selected %d)" % (picker.selected if picker != null else -2),
		picker != null and picker.selected == -1 and picker.icon == StageSprites.for_stage("camp"))
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY + 1))
	await h._settle()
	h._assert_hud("icons: the next band is a village and wears that art, not its neighbour's",
		_mark_texture(menu.head_of(bench)) == StageSprites.for_stage("village"))
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	await h._settle()
	h._assert_hud("icons: a tribe's heading wears the chief", HudSprites.for_mark_optional(HudProductionVocab.TRIBE_MARK_ID) != null
		and _mark_texture(menu.head_of(bench)) == HudSprites.for_mark(HudProductionVocab.TRIBE_MARK_ID))
	h._assert_hud("icons: each bench card names its band with the band's own art (%d marks for %d bands)" % [_marks_in(controller.bench_list()).size(), TRIBE_BANDS],
		_marks_in(controller.bench_list()).size() == TRIBE_BANDS)
	await h._save("production_menu_tribe")
	var tribe_pick := _find_option_button(controller.strip())
	h._assert_hud("icons: the tribe's entry in the picker is the chief", tribe_pick != null and tribe_pick.get_item_icon(tribe_pick.selected) == HudSprites.for_mark(HudProductionVocab.TRIBE_MARK_ID))
	controller._on_place_opened(FIRST_ENTITY + 2)
	await h._settle()
	var back := _back_link(controller.place_view())
	h._assert_hud("icons: the back button wears the chief of the tribe it returns to", back != null and back.icon == HudSprites.for_mark(HudProductionVocab.TRIBE_MARK_ID))
	h._assert_hud("icons: the place's heading is that band's own art, once, with no title repeated in the page (%s)" % _bench_title(),
		_mark_texture(menu.head_of(bench)) == StageSprites.for_stage("town") and not _find_text(controller.place_view(), _bench_title()))
	controller._on_back_requested()
	var city := _bands(6, true)
	for band in city:
		band["tribe_settlement_stage_id"] = "city"
	_feed(city)
	controller._set_scope(ProductionScope.of_tribe(TRIBE_ID))
	await h._settle()
	await h._settle()
	h._assert_hud("icons: a city keeps its stage art, not the chief", _mark_texture(menu.head_of(bench)) == StageSprites.for_stage("city"))
	_feed(_bands(6, true))
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	h._assert_hud("icons: the whole people's heading has no mark", _marks_in(menu.head_of(bench)).is_empty())
	# the band tick list
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()
	var rows := _picker_rows(controller.good_view())
	var marked := rows.filter(func(row: Control) -> bool: return not _marks_in(row).is_empty())
	h._assert_hud("icons: every row of the band tick list wears its band's art (%d of %d)" % [marked.size(), rows.size()], not rows.is_empty() and marked.size() == rows.size())
	controller._on_good_picked(PICKED_GOOD)
	await h._settle()

	# What to make: the heading names the page, and the page prints no second title
	controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
	controller._picked = ""
	await h._settle()
	await _open_make_list()
	h._assert_hud("one menu: on What to make the bench heading says so (%s) and the page does not repeat it" % _bench_title(),
		_bench_title() == "What to make" and not _find_text(controller.make_view(), "What to make"))
	controller._on_back_requested()
	await h._settle()

	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	ProductionMenu.reset_memory()
	await h._settle()
	await h._settle()

## The goods column at the three window sizes: the Gear tab, the Materials tab, folded, and a good's page beside it.
func _goods_frame_states() -> void:
	var controller := _controller()
	var menu := _menu()
	ProductionMenu.reset_memory()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	for size in WINDOW_SIZES:
		var tag := "%dx%d" % [int(size.x), int(size.y)]
		h._canvas_size = Vector2i(int(size.x), int(size.y))
		_feed(_bands(6, true))
		controller._return = {}
		controller._picked = ""
		controller._close_make()
		controller._set_scope(ProductionScope.whole())
		ProductionRail.reset_memory()
		await h._settle()
		await h._settle()
		_assert_group_is_clean("goods frames %s" % tag)
		await h._save("production_goods_%s_gear" % tag)
		await _press(_goods_tab(HudCraftingVocab.GROUP_STOCK))
		await h._save("production_goods_%s_materials" % tag)
		controller._on_good_picked(PICKED_GOOD)
		await h._settle()
		await h._settle()
		await h._save("production_goods_%s_good" % tag)
		controller._on_good_picked(PICKED_GOOD)
		await h._settle()
		await _press(menu.head_of(HudProductionVocab.SECTION_GOODS))
		await h._save("production_goods_%s_folded" % tag)
		await _press(menu.head_of(HudProductionVocab.SECTION_GOODS))
	ProductionMenu.reset_memory()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## **THE COUNT STEPPER NEVER MOVES**: the - and + stand at the same x whatever the figures read, and the words are not clipped.
func _count_stepper_states() -> void:
	var texts: Array[String] = ["0 of 4", "9 of 10", "120 of 250", HudProductionVocab.ROW_COUNT_WIDEST]
	for level in [HudProductionVocab.ROW_LEVEL_FULL, HudProductionVocab.ROW_LEVEL_NO_BAR, HudProductionVocab.ROW_LEVEL_COMPACT]:
		var host := VBoxContainer.new()
		host.position = Vector2(STEPPER_HOST_X, STEPPER_HOST_Y)
		h.add_child(host)
		var minuses: Array[Button] = []
		var pluses: Array[Button] = []
		for text in texts:
			var minus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "", func() -> void: pass)
			var plus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "", func() -> void: pass)
			host.add_child(ProductionOrderRow.line({"count": text, "minus": minus, "plus": plus, "status": "Queued"}, level, Callable()))
			minuses.append(minus)
			pluses.append(plus)
		await h._settle()
		var steady := true
		var clipped := false
		for i in range(texts.size()):
			steady = steady and absf(minuses[i].get_global_rect().position.x - minuses[0].get_global_rect().position.x) < EDGE_EPSILON \
				and absf(pluses[i].get_global_rect().position.x - pluses[0].get_global_rect().position.x) < EDGE_EPSILON
			for node in (minuses[i].get_parent() as Control).find_children("*", "Label", true, false):
				var label := node as Label
				var need := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
					label.get_theme_font_size("font_size")).x
				clipped = clipped or label.size.x + EDGE_EPSILON < need
		h._assert_hud("count stepper (level %d): - and + stand at the same x for %s, and no figure is clipped" % [level, texts], steady and not clipped)
		if level == HudProductionVocab.ROW_LEVEL_FULL:
			await h._save("production_count_stepper")
		host.queue_free()
		await h.get_tree().process_frame

func _group_id_of(key: String) -> String:
	for entry in _rail_groups():
		for good in (entry as Dictionary)[HudProductionVocab.GOODS]:
			if String((good as Dictionary)[HudProductionVocab.GOOD_KEY]) == key:
				return String((entry as Dictionary)[HudProductionVocab.GROUP])
	return ""

func _by_meta_any(root: Node, key: String) -> Control:
	for node in root.find_children("*", "Control", true, false):
		if node.has_meta(key):
			return node as Control
	return null

## `by_chief` and `auto` chips on the place view's orders: Chief wins, Auto otherwise, neither when absent.
func _chief_chip_states() -> void:
	var controller: ProductionController = h._hud.production()
	var band := _fx._queued_band()
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	(orders[0] as Dictionary)["by_chief"] = true
	(orders[0] as Dictionary)["auto"] = true
	(orders[1] as Dictionary)["auto"] = true
	(orders[1] as Dictionary).erase("by_chief")
	(orders[2] as Dictionary)["auto"] = false
	_feed([band])
	controller._return = {}
	controller._picked = ""
	controller._set_scope(ProductionScope.of_band(int(band["entity"])))
	await h._settle()
	var view := _controller().place_view()
	var chief := _by_meta(view, HudCraftingVocab.ORDER_CHIEF_TAG_META, 0)
	h._assert_hud("an order its chief queued wears Chief, with the chief's hover",
		chief != null and chief.tooltip_text == HudProductionVocab.CHIEF_TAG_TOOLTIP
			and _find_text(chief, HudProductionVocab.CHIEF_TAG_TEXT))
	h._assert_hud("…and not Auto, though the order is also auto",
		_by_meta(view, HudCraftingVocab.ORDER_AUTO_TAG_META, 0) == null)
	var auto_chip := _by_meta(view, HudCraftingVocab.ORDER_AUTO_TAG_META, 1)
	h._assert_hud("an auto order with no chief wears Auto", auto_chip != null and _find_text(auto_chip, HudCraftingVocab.AUTO_TAG_TEXT)
		and _by_meta(view, HudCraftingVocab.ORDER_CHIEF_TAG_META, 1) == null)
	h._assert_hud("an order with neither key wears neither chip",
		_by_meta(view, HudCraftingVocab.ORDER_AUTO_TAG_META, 2) == null and _by_meta(view, HudCraftingVocab.ORDER_CHIEF_TAG_META, 2) == null)
	# The chief sizes his own order: plain count, no - + and no X; the player's own order keeps all three.
	var chief_row := _row_at(view, band, 0)
	var own_row := _row_at(view, band, 2)
	h._assert_hud("an Auto order has no - + either, says who sets its count, and keeps its X",
		_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 1) == null and _by_meta_dead(view, HudCraftingVocab.ORDER_DECREMENT_META, 1) == null
			and _by_meta(view, HudCraftingVocab.ORDER_REMOVE_META, 1) != null
			and (_row_cell(_row_at(view, band, 1), HudProductionVocab.CELL_COUNT).find_children("*", "Label", true, false)[0] as Label).tooltip_text
				== HudProductionVocab.AUTO_COUNT_TOOLTIP)
	h._assert_hud("a chief's order has no - + and no X; the player's own order has all three",
		_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 0) == null and _by_meta_dead(view, HudCraftingVocab.ORDER_DECREMENT_META, 0) == null
			and _by_meta(view, HudCraftingVocab.ORDER_REMOVE_META, 0) == null
			and _by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 2) != null
			and _by_meta(view, HudCraftingVocab.ORDER_REMOVE_META, 2) != null)
	var chief_count := _row_cell(chief_row, HudProductionVocab.CELL_COUNT)
	var own_count := _row_cell(own_row, HudProductionVocab.CELL_COUNT)
	var chief_words := chief_count.find_children("*", "Label", true, false)[0] as Label
	var own_words := own_count.find_children("*", "Label", true, false)[0] as Label
	h._assert_hud("a chief's count is plain text in the stepper's column, centred where a stepper row's words are, with the chief's hover",
		absf(chief_count.get_global_rect().position.x - own_count.get_global_rect().position.x) < EDGE_EPSILON
			and absf(chief_words.get_global_rect().get_center().x - own_words.get_global_rect().get_center().x) < EDGE_EPSILON
			and chief_words.tooltip_text == HudProductionVocab.CHIEF_COUNT_TOOLTIP and chief_words.text.contains(" of "))
	h._assert_hud("a chief's row keeps its columns: the count and the up slot stand where a player's row's do",
		absf(_row_cell(chief_row, HudProductionVocab.CELL_COUNT).get_global_rect().position.x
			- _row_cell(own_row, HudProductionVocab.CELL_COUNT).get_global_rect().position.x) < EDGE_EPSILON
			and absf(_row_cell(chief_row, HudProductionVocab.CELL_UP).get_global_rect().position.x
				- _row_cell(own_row, HudProductionVocab.CELL_UP).get_global_rect().position.x) < EDGE_EPSILON)
	# a chief row and a player's row of the same recipe, side by side on a real bench page
	(orders[2] as Dictionary)["recipe_id"] = (orders[0] as Dictionary)["recipe_id"]
	h._canvas_size = Vector2i(3840, 1050)
	_feed([band])
	controller.render()
	await h._settle()
	await h._settle()
	await h._save("production_chief_row")
	h._assert_hud("a chief's row and a player's row of one recipe stand together, only the player's with - + and X",
		_by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 2) != null and _by_meta(view, HudCraftingVocab.ORDER_INCREMENT_META, 0) == null)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
	# the chief's last row (index 2) still sends up, and drags
	(orders[2] as Dictionary)["by_chief"] = true
	_feed([band])
	controller.render()
	await h._settle()
	var third := _row_at(view, band, 2)
	var raise_lines: Array = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 2))
	h._assert_hud("a chief's order still raises with its up arrow (%s)" % [raise_lines], raise_lines.size() == 1 and String(raise_lines[0]).begins_with("bench_raise"))
	var drag_lines: Array = await _drag_lines(_press_point(third), _top_of(_block_of(_row_at(view, band, 0))))
	h._assert_hud("a chief's order still drags (%s)" % [drag_lines], drag_lines.size() == 1 and String(drag_lines[0]).begins_with("bench_move"))
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

# ---- the type scale: nothing in the three panels is drawn small -----------------------------------------

## Every visible Label, Button and RichTextLabel under `root` whose EFFECTIVE font size (theme lookup, overrides
## included) is under `MIN_FONT_SIZE`, as "Class 'text' size".
func _small_text_in(root: Node) -> Array[String]:
	var found: Array[String] = []
	for node in root.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree():
			continue
		var size := -1
		var text := ""
		if control is RichTextLabel:
			size = control.get_theme_font_size("normal_font_size")
			text = (control as RichTextLabel).get_parsed_text()
		elif control is Label:
			size = control.get_theme_font_size("font_size")
			text = (control as Label).text
		elif control is Button:
			size = control.get_theme_font_size("font_size")
			text = (control as Button).text
		if size >= 0 and text.strip_edges() != "" and size < HudProductionVocab.MIN_FONT_SIZE:
			found.append("%s '%s' %d" % [control.get_class(), text.left(24), size])
	return found

## Tiles whose name was cut: more lines than the tile allows, or a word wider than its label (broken mid-word).
func _clipped_tiles() -> Array[String]:
	var clipped: Array[String] = []
	for grid in _controller().rail().find_children("*", "GridContainer", true, false):
		for tile in grid.get_children():
			for node in tile.find_children("*", "Label", true, false):
				var label := node as Label
				if label.max_lines_visible <= 0:
					continue
				var font := label.get_theme_font("font")
				var size := label.get_theme_font_size("font_size")
				var widest := 0.0
				for word in label.text.split(" "):
					widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
				if label.get_line_count() > label.max_lines_visible or widest > label.size.x + EDGE_EPSILON:
					clipped.append("%s (%d lines, word %.0f of %.0f)" % [label.text, label.get_line_count(), widest, label.size.x])
	return clipped

func _sweep(tag: String) -> void:
	await h._settle()
	await h._settle()
	var small := _small_text_in(_controller()._room)
	h._assert_hud("%s: nothing is drawn under %d px (%s)" % [tag, HudProductionVocab.MIN_FONT_SIZE, small.slice(0, 4)], small.is_empty())
	var clipped := _clipped_tiles()
	h._assert_hud("%s: no rail tile name is clipped (%s)" % [tag, clipped.slice(0, 3)], clipped.is_empty())

func _type_scale_states() -> void:
	var controller: ProductionController = h._hud.production()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var band := FixturesProduction.busy_band(_fx)
	var entity := int(band.get("entity", -1))
	for size in WINDOW_SIZES:
		var tag := "%dx%d" % [int(size.x), int(size.y)]
		h._canvas_size = Vector2i(int(size.x), int(size.y))
		_feed([band], FixturesProduction.three_basket_book(_fx))
		controller._return = {}
		controller._picked = ""
		controller._set_scope(ProductionScope.of_band(entity))
		await _sweep("%s place view" % tag)
		await _press(_row_at(_controller().place_view(), band, 0))
		await _sweep("%s place view with an order open" % tag)
		await h._save("production_type_place_open_%s" % tag)
		await _press(_row_at(_controller().place_view(), band, 0))
		await _open_make_list()
		await _sweep("%s make list" % tag)
		await h._save("production_type_make_list_%s" % tag)
		await _open_tile("kit:" + CraftingFixtures.KIT_STALKING)
		await _sweep("%s kit picker" % tag)
		await h._save("production_type_kit_step_%s" % tag)
		controller._close_make()
		controller.render()
		await h._settle()
		await h._save("production_type_place_%s" % tag)
		var one := _fx._crafting_band()
		one["entity"] = FIRST_ENTITY
		BandFx.with_band_id(one)
		FixturesProduction.with_three_basket_recipes(_fx, one)
		_feed([one], FixturesProduction.three_basket_book(_fx))
		controller._set_scope(ProductionScope.of_band(FIRST_ENTITY))
		controller._on_good_picked(PICKED_GOOD)
		await _sweep("%s good view with the Make picker" % tag)
		await h._save("production_type_good_%s" % tag)
		_feed(_bands(WHOLE_PEOPLE_BANDS, true))
		controller._picked = ""
		controller._set_scope(ProductionScope.whole())
		await _sweep("%s benches list" % tag)
		await h._save("production_type_list_%s" % tag)
		controller._on_good_picked(PICKED_GOOD)
		await _sweep("%s good view with benches rows" % tag)
		await h._save("production_type_benches_%s" % tag)
		controller._on_place_opened(FIRST_ENTITY + 1)
		await _sweep("%s place from the list" % tag)
		var back := _back_link(_controller().place_view())
		h._assert_hud("%s: the back control is a button at least %.0f px tall (%.0f)" % [tag, HudProductionVocab.BACK_MIN_HEIGHT,
			back.size.y if back != null else 0.0], back != null and back.size.y >= HudProductionVocab.BACK_MIN_HEIGHT - EDGE_EPSILON)
		var words_width: float = back.get_theme_font("font").get_string_size(back.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			back.get_theme_font_size("font_size")).x if back != null else 0.0
		h._assert_hud("%s: the back button's border wraps its arrow and its whole name (%.0f px of words in %.0f)" % [tag,
			words_width, back.size.x if back != null else 0.0],
			back != null and back.text.contains(_back_name(back)) and words_width > 0.0 and back.size.x > words_width)
		await h._save("production_type_back_%s" % tag)
		controller._return = {}
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## Click the first cost in the row `radio` stands in, as a mouse does: the row picks, the radio is not touched.
func _click_recipe_row(radio: Control) -> void:
	var row: Node = radio
	while row != null and row.find_children("*", "Control", true, false).filter(
			func(n: Node) -> bool: return n.has_meta(HudProductionVocab.RECIPE_COST_META)).is_empty():
		row = row.get_parent()
	await _press(_by_meta_any(row, HudProductionVocab.RECIPE_COST_META))

## Every recipe cost under `root` carries its material's art and a figure that is not zero, and within one item's box
## a material keeps one column, shares it with no other, and no recipe's costs wrap.
func _recipe_cost_claims(label: String, root: Node) -> void:
	var cells := root.find_children("*", "Control", true, false).filter(
		func(n: Node) -> bool: return n.has_meta(HudProductionVocab.RECIPE_COST_META) and (n as Control).is_visible_in_tree())
	var bare: Array[String] = []
	var columns := {}
	var astray: Array[String] = []
	for cell in cells:
		var material := String((cell as Node).get_meta(HudProductionVocab.RECIPE_COST_META))
		var texts := (cell as Node).find_children("*", "Label", true, false)
		if (cell as Node).find_children("*", "TextureRect", true, false).is_empty() \
				or (texts[0] as Label).text.begins_with(HudProductionVocab.HELD_ZERO + " "):
			bare.append(material)
		var box: Node = (cell as Node).get_parent()
		while box != null and not box.has_meta(HudProductionVocab.RECIPE_BOX_META):
			box = box.get_parent()
		var by_material: Dictionary = columns.get_or_add(box, {})
		var edge := roundi((cell as Control).global_position.x)
		var above := ((cell as Control).get_parent() as Control).global_position.y
		if int(by_material.get_or_add(material, edge)) != edge or not is_equal_approx((cell as Control).global_position.y, above):
			astray.append(material)
	for box in columns:
		var edges := {}
		for edge in (columns[box] as Dictionary).values():
			edges[edge] = true
		if edges.size() != (columns[box] as Dictionary).size():
			astray.append(String((box as Node).get_meta(HudProductionVocab.RECIPE_BOX_META)))
	h._assert_hud("%s — every recipe cost (%d) has its material's art and a figure above zero (%s)" % [label, cells.size(), bare],
		not cells.is_empty() and bare.is_empty())
	h._assert_hud("%s — each material keeps its own column down an item's recipes (%s)" % [label, astray], astray.is_empty())
	h._assert_hud("%s — a small amount keeps its figure: 0.04 reads %s" % [label, ProductionWidgets.amount_text(0.04)],
		ProductionWidgets.amount_text(0.04) == "0.04" and ProductionWidgets.amount_text(2.5) == "2.5"
			and ProductionWidgets.amount_text(0.0) == HudProductionVocab.HELD_ZERO)

## `root` carries exactly the `wanted` count marks, each with its own art, a figure, and the whole phrase on the hover.
func _count_mark_claims(label: String, root: Node, wanted: Array) -> void:
	var seen: Array = []
	for node in root.find_children("*", "HBoxContainer", true, false):
		if not node.has_meta(HudProductionVocab.COUNT_MARK_META):
			continue
		var mark := String(node.get_meta(HudProductionVocab.COUNT_MARK_META))
		var art := node.get_child(0) as TextureRect
		var figure := (node.get_child(1) as Label).text
		if art != null and art.texture == HudSprites.for_mark(mark) and figure.is_valid_int() \
				and (node as Control).tooltip_text.begins_with(figure + " " + mark):
			seen.append(mark)
	h._assert_hud("%s — benches and crafters are icons with a count, the words on the hover (%s)" % [label, seen], seen == wanted)

func _by_meta(root: Node, key: String, value: Variant) -> Control:
	for child in root.get_children():
		if child is Control and (child as Control).has_meta(key) and (child as Control).get_meta(key) == value:
			if not (child is Button) or not (child as Button).disabled:
				return child
		var found := _by_meta(child, key, value)
		if found != null:
			return found
	return null

## Like `_by_meta`, but a DEAD button is found too (the floor checks look for exactly those).
func _by_meta_dead(root: Node, key: String, value: Variant) -> Button:
	for node in root.find_children("*", "Button", true, false):
		if node.has_meta(key) and node.get_meta(key) == value:
			return node as Button
	return null

func _rung(root: Node, level: String) -> Control:
	return _by_meta(root, HudWorkVocab.WORK_PRIORITY_RUNG_META, level)

## Where a press on `control` lands: its centre, except a bench row, whose centre can fall on a stepper button, so
## a row is pressed on its name (a part of the row that is not a button).
func _press_point(control: Control) -> Vector2:
	if control.has_meta(HudProductionVocab.ROW_KEY_META):
		var name_cell := _row_cell(control, HudProductionVocab.CELL_NAME)
		if name_cell != null:
			return name_cell.get_global_rect().get_center()
	return control.get_global_rect().get_center()

func _press(control: Control, shift: bool = false) -> void:
	if control == null:
		h._assert_hud("bench controls — the control to press was rendered", false)
		return
	var viewport: Viewport = h.get_viewport()
	# A player scrolls the control into view first; so does the harness, then the press is real.
	var scroller: Node = control.get_parent()
	while scroller != null and not (scroller is ScrollContainer):
		scroller = scroller.get_parent()
	if scroller != null:
		(scroller as ScrollContainer).ensure_control_visible(control)
		await h.get_tree().process_frame
	var point := _to_window(_press_point(control))
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point, shift)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, point, shift)
	await h._settle()

## Start recording the command lines the HUD relays, each through `Main`'s own formatter; `_end_lines` stops and
## returns them.
func _begin_lines() -> Dictionary:
	var lines: Array = []
	var taps: Array = []
	var pairs := [
		["bench_enqueue_requested", MAIN_SCRIPT.format_bench_enqueue],
		["bench_order_count_requested", MAIN_SCRIPT.format_bench_order_count],
		["bench_remove_requested", MAIN_SCRIPT.format_bench_remove],
		["bench_raise_requested", MAIN_SCRIPT.format_bench_raise],
		["bench_priority_requested", MAIN_SCRIPT.format_bench_priority],
		["bench_auto_requested", MAIN_SCRIPT.format_bench_auto],
		["bench_auto_skip_requested", MAIN_SCRIPT.format_bench_auto_skip],
		["bench_enqueue_kit_requested", MAIN_SCRIPT.format_bench_enqueue_kit],
		["bench_remove_kit_requested", MAIN_SCRIPT.format_bench_remove_kit],
		["bench_raise_kit_requested", MAIN_SCRIPT.format_bench_raise_kit],
		["bench_kit_count_requested", MAIN_SCRIPT.format_bench_kit_count],
		["bench_move_requested", MAIN_SCRIPT.format_bench_move],
	]
	for pair in pairs:
		var formatter: Callable = pair[1]
		var tap := func(payload: Dictionary) -> void: lines.append(String(formatter.call(payload).get("line", "")))
		h._hud.connect(String(pair[0]), tap)
		taps.append([String(pair[0]), tap])
	return {"lines": lines, "taps": taps}

func _end_lines(recording: Dictionary) -> Array:
	for tap_pair in recording["taps"]:
		h._hud.disconnect(String(tap_pair[0]), tap_pair[1])
	return recording["lines"]

## Press `control` and return the command lines the HUD relayed, each through `Main`'s own formatter.
func _lines_from(control: Control, shift: bool = false) -> Array:
	var recording := _begin_lines()
	await _press(control, shift)
	return _end_lines(recording)

func _verb_lines(control: Control, _label: String) -> Array:
	return await _lines_from(control)

## A press at `at` (canvas), a motion by `travel` with the left button HELD, and the release where the pointer ended.
func _wobble_click(at: Vector2, travel: Vector2) -> void:
	var viewport: Viewport = h.get_viewport()
	var start := _to_window(at)
	var end := _to_window(at + travel)
	InputProbe.hover(viewport, start)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, start)
	await h.get_tree().process_frame
	var motion := InputEventMouseMotion.new()
	motion.position = end
	motion.relative = end - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(motion)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, end)
	await h._settle()

## **THE FOUR REVIEW FINDINGS ON #1161**: a click that wobbles still opens a row, the ↑ on stored index 0 sends,
## a chief's order offers no Skip, and the player's own open or close beats a prediction made for an earlier change.
func _review_fix_states() -> void:
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	h._canvas_size = Vector2i(1920, 1080)
	var faction := HudConst.PLAYER_FACTION_ID

	# 1. a wobbling click, on a standalone row (no drag) and on a real order row
	var layer := CanvasLayer.new()
	layer.layer = PRESS_LAYER
	h.add_child(layer)
	var presses := {"count": 0}
	var content := Control.new()
	content.custom_minimum_size = PRESS_ROW_SIZE
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var press_row := ProductionWidgets.hover_row(content, func() -> void: presses["count"] = int(presses["count"]) + 1)
	press_row.position = Vector2(STEPPER_HOST_X, STEPPER_HOST_Y)
	layer.add_child(press_row)
	await h._settle()
	var inside := press_row.get_global_rect().position + PRESS_ROW_INSIDE
	await _wobble_click(inside, Vector2(CLICK_WOBBLE, CLICK_WOBBLE))
	h._assert_hud("click: a press with a 1-2 px wobble, well away from the row's corner, still counts (%d)" % int(presses["count"]),
		int(presses["count"]) == 1)
	await _wobble_click(inside, Vector2(HudProductionVocab.CLICK_MOVE_TOLERANCE * 3.0, 0.0))
	h._assert_hud("click: a press that travels past the tolerance does not (%d)" % int(presses["count"]), int(presses["count"]) == 1)
	layer.queue_free()
	await h.get_tree().process_frame
	var band := _pband()
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	var keys := ProductionPlaceView._order_keys(orders)
	var view := await _show_band(band)
	view.reset_state()
	controller.render()
	await h._settle()
	var row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]) as Control
	await _wobble_click(_press_point(row), Vector2(CLICK_WOBBLE, CLICK_WOBBLE))
	h._assert_hud("click: a wobbling press opens a real order row (%s)" % [view._open_key], view._open_key == keys[5])
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[5]))

	# 2. the up arrow on a Normal order stored at index 0 sends `order 0`
	var normal_head := _pband()
	((normal_head["bench"] as Dictionary)["orders"] as Array)[0]["priority"] = "normal"
	view = await _show_band(normal_head)
	var raise_head := _by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 0)
	h._assert_hud("raise: a Normal order stored at index 0 has a live up arrow", raise_head != null)
	var lines: Array = await _lines_from(raise_head)
	h._assert_hud("raise: its up arrow sends index 0 (%s)" % [lines],
		lines == ["bench_raise %d %d order 0" % [faction, int(normal_head["band_id"])]])

	# 3. Skip: ordinary Auto head yes, a chief's no
	for by_chief in [false, true]:
		var auto_band := _fx._queued_band()
		var bench: Dictionary = auto_band["bench"]
		bench["auto"] = true
		var auto_orders: Array = bench["orders"]
		(auto_orders[0] as Dictionary)["auto"] = true
		(auto_orders[0] as Dictionary)["by_chief"] = by_chief
		(auto_orders[0] as Dictionary)["blocked_reason"] = "Short 0.6 fibre"
		(auto_orders[0] as Dictionary)["blocked_reasons"] = ["Short 0.6 fibre"]
		(auto_orders[0] as Dictionary)["blocked_severity"] = HudCraftingVocab.SEVERITY_DANGER
		view = await _show_band(auto_band)
		var head_key: String = ProductionPlaceView._order_keys(auto_orders)[0]
		if view._open_key != head_key:
			await _press(_row_at(view, auto_band, 0))
		var offered := _by_meta(view, HudCraftingVocab.AUTO_SKIP_META, true) != null
		h._assert_hud("skip: %s head %s" % ["a chief's" if by_chief else "an ordinary Auto",
			"offers none" if by_chief else "offers Skip"], offered != by_chief)

	# 4. the player's own open beats a prediction made for an earlier up arrow
	var passed := _pband()
	var passed_orders: Array = (passed["bench"] as Dictionary)["orders"]
	(passed_orders[3] as Dictionary)["priority"] = "normal"
	(passed_orders[6] as Dictionary)["priority"] = "high"
	var passed_keys := ProductionPlaceView._order_keys(passed_orders)
	view = await _show_band(passed)
	view.reset_state()
	controller.render()
	await h._settle()
	lines = await _lines_from(_by_meta(view, HudCraftingVocab.ORDER_RAISE_META, 6))
	h._assert_hud("pending open: the up arrow with nothing open sent its line (%s)" % [lines], lines.size() == 1)
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, passed_keys[5]))
	h._assert_hud("pending open: the player's open dropped the prediction (%s)" % [view._pending_open], view._pending_open.is_empty())
	var swapped: Array = passed_orders.duplicate()
	var moved: Variant = swapped[0]
	swapped[0] = swapped[6]
	swapped[6] = moved
	(passed["bench"] as Dictionary)["orders"] = swapped
	_feed([passed], FixturesProduction.three_basket_book(_fx))
	controller.render()
	await h._settle()
	h._assert_hud("pending open: the reordered snapshot leaves the row the player opened open (%s)" % [_open_row_key(view)],
		_open_row_key(view) == passed_keys[5])
	await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, passed_keys[5]))

# ---- what makes and uses each good, and how long it lasts (#1156) ---------------------------------------

const FLOW_ENTITY := FIRST_ENTITY + 100
const CORDAGE_RECIPE := "cordage"
const CORDAGE_RATE := 1.5
const CORDAGE_KEY := "material:cordage"
const WOOD_KEY := "material:wood"
const STONE_KEY := "material:stone"
const HIDE_KEY := "material:hide"
const FIBRE_KEY := "material:fibre"
const BONE_KEY := "material:bone"
const PLACE_ASKER := 9601
const SPARE_ORDER_NAME := "Spears (Bone)"
const LONG_BAND_NAME := "Nettlebrook-under-the-Long-Grey-Ridge"
## Where the fibre and stone rows stand in `_flow_band`'s store rows.
const FIBRE_ROW := 4
const STONE_ROW := 2
const LONG_REFUSAL := "Needs the tanning craft, which nobody in this band has learned yet, and two more bone than the store holds"
const FLOW_CANVASES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(3840, 1050)]
## A bar's drawn length is its segments' less the gaps between them; this much slack on the shared scale.
const FLOW_SCALE_SLACK := 12.0
## The clear space a ring keeps from the widest border a tile wears.
const RING_CLEARANCE := 3.0

## A band with one of everything: a material the bench makes (and, as the sim publishes it, also lists in its
## material income), goods falling at every urgency, one growing, one holding level, one held with no row.
func _flow_band() -> Dictionary:
	var band := _band(0)
	band["entity"] = FLOW_ENTITY
	var bench: Dictionary = band["bench"]
	bench["orders"] = [_fx._order(CORDAGE_RECIPE, 6, 0, 0.0, false, "", "",
		{"rate_per_turn": CORDAGE_RATE * CraftingFixtures.BENCH_WORK / CraftingFixtures.STOCK_CORDAGE_YIELD,
		"display_name": "Cordage", "crew_cap": 1, "crew_by_hand": 1})]
	bench["workers"] = 1
	band["material_upkeep_income"] = [{"material_id": "cordage", "amount": CORDAGE_RATE}]
	var batches: Array = []
	for pile in [["cordage", 12.0], ["wood", 17.0], ["stone", 3.0], ["hide", 16.8], ["fibre", 0.4], ["bone", 3.1]]:
		batches.append(_fx._batch(String(pile[0]), float(pile[1]), []))
	band["material_batches"] = batches
	var material := HudStoresVocab.GROUP_MATERIAL
	var kit := HudStoresVocab.GROUP_KIT
	band[HudStoresVocab.KEY_ROWS] = [
		ProductionFx.store_row("cordage", material, 12.0, [["bench", CORDAGE_RATE]], [["upkeep", 2.0], ["builds", 1.0]]),
		ProductionFx.store_row("wood", material, 17.0, [["work", 1.0]],
			[["bench", 1.0], ["upkeep", 1.5], ["roads", 0.5], ["builds", 2.0]]),
		ProductionFx.store_row("stone", material, 3.0, [], [["builds", 2.0]]),
		ProductionFx.store_row("hide", material, 16.8, [["work", 2.0]], [["upkeep", 1.0]]),
		ProductionFx.store_row("fibre", material, 0.4, [], [["bench", 1.0]]),
		ProductionFx.store_row("spears", kit, float(CraftingFixtures.SPEARS_PLAIN_OWNED), [["bench", 0.5]],
			[["work", 0.75], ["fighting", 3.0]]),
		ProductionFx.store_row("baskets", kit, 4.0, [], [["work", 0.2]]),
		ProductionFx.store_row("clubs", kit, 5.0, [], [["fighting", 0.05]]),
		ProductionFx.store_row("traps", kit, 8.0, [["bench", 1.0]], [["work", 1.0]]),
	]
	return band

## A second band whose wood falls slowly and whose stone grows faster than the first band uses it.
func _flow_neighbour() -> Dictionary:
	var band := _band(3)
	band["entity"] = FLOW_ENTITY + 1
	band["material_batches"] = [_fx._batch("wood", 9.0, []), _fx._batch("stone", 4.0, [])]
	band["equipment_batches"] = []
	band[HudStoresVocab.KEY_ROWS] = [
		ProductionFx.store_row("wood", HudStoresVocab.GROUP_MATERIAL, 9.0, [], [["upkeep", 0.5]]),
		ProductionFx.store_row("stone", HudStoresVocab.GROUP_MATERIAL, 4.0, [["work", 2.5]], []),
	]
	return band

func _flow_states() -> void:
	ProductionGoodView.chosen_tab = ProductionGoodView.TAB_STOCK
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	ProductionRail.reset_memory()
	var band := _flow_band()
	_feed([band])
	controller._return = {}
	controller._picked = ""
	controller._close_make()
	controller._set_scope(ProductionScope.of_band(FLOW_ENTITY))
	await h._settle()
	var groups := ProductionModel.rail_groups([band], controller._book)

	# The bench's cordage is in the income list AND the row's made figure; it counts once.
	var cordage := ProductionModel.good_in(groups, CORDAGE_KEY)
	h._assert_hud("a bench-made material is made once: the row's figure, not bench orders plus income (%.2f)"
		% float(cordage["per_turn"]), is_equal_approx(float(cordage["per_turn"]), CORDAGE_RATE))

	# Words for turns left, at each boundary.
	var cap := HudProductionVocab.LASTS_CAP_TURNS
	for case in [[0.0, 0.0, "Out"], [0.4, 0.4, "Runs out this turn"], [1.6, 3.0, "Lasts 1 turn"],
			[4.9, 9.0, "Lasts 4 turns"], [float(cap) + 3.0, 9.0, "Lasts %d+ turns" % cap]]:
		var said := ProductionModel.turns_text(float(case[0]), float(case[1]))
		h._assert_hud("turns left %s with %s held reads `%s` (%s)" % [case[0], case[1], case[2], said], said == case[2])

	# The tone follows the whole number shown, at both cuts.
	for case in [[2.5, HudProductionVocab.TONE_DANGER], [2.9, HudProductionVocab.TONE_DANGER],
			[3.0, HudProductionVocab.TONE_WARN], [6.9, HudProductionVocab.TONE_WARN], [7.0, HudProductionVocab.TONE_QUIET]]:
		var tone := ProductionModel.tone_of(float(case[0]), controller._book.stock_warning)
		h._assert_hud("%s turns reads `%s` in the %s tone (%s)" % [case[0],
			ProductionModel.turns_text(float(case[0]), 1.0), case[1], tone], tone == case[1])

	# The rail: ring while falling, badge inside ring_turns, tone at the published cuts, A to Z.
	await _press(_goods_tab(HudCraftingVocab.GROUP_STOCK))
	var order: Array = []
	for tile in _flow_tiles():
		order.append(String(tile.get_meta(HudProductionVocab.GOODS_TILE_META)))
	h._assert_hud("materials stand A to Z, whatever is running out (%s)" % [order],
		order == [BONE_KEY, CORDAGE_KEY, FIBRE_KEY, HIDE_KEY, STONE_KEY, WOOD_KEY])
	h._assert_hud("a falling good wears a ring and a growing one none", _ring_of(WOOD_KEY) != null
		and _ring_of(HIDE_KEY) == null and _ring_of(BONE_KEY) == null)
	h._assert_hud("inside ring_turns the badge counts the turns, rounded down (%s / %s)" % [_badge_of(WOOD_KEY), _badge_of(FIBRE_KEY)],
		_badge_of(WOOD_KEY) == "4" and _badge_of(FIBRE_KEY) == "0" and _badge_of(HIDE_KEY) == "")
	h._assert_hud("the tile's hover carries the turns left", _goods_tile_of(WOOD_KEY).tooltip_text.contains("Lasts 4 turns")
		and not _goods_tile_of(HIDE_KEY).tooltip_text.contains("Lasts"))
	h._assert_hud("tone: under danger_turns red, under warn_turns amber, else quiet",
		_ring_of(STONE_KEY).tint == HudStyle.DANGER and _ring_of(WOOD_KEY).tint == HudStyle.WARN
			and _ring_of(CORDAGE_KEY).tint == HudStyle.INK_DIM)
	var tiles_size := _goods_tile_of(HIDE_KEY).size
	h._assert_hud("a ringed tile is the size of a plain one (%s / %s)" % [_goods_tile_of(WOOD_KEY).size, tiles_size],
		_goods_tile_of(WOOD_KEY).size == tiles_size and tiles_size.y == HudProductionVocab.GOODS_TILE_HEIGHT)
	_tile_layout_claims("materials")
	_make_list_claims(band)
	var raised := ProductionFx.STOCK_WARNING.duplicate()
	raised["danger_turns"] = 4.0
	h._hud.update_stock_warning(raised)
	await h._settle()
	h._assert_hud("danger_turns 4 turns the 4.25-turn good red: the cut reads the number shown", _ring_of(WOOD_KEY).tint == HudStyle.DANGER)
	var short_ring := ProductionFx.STOCK_WARNING.duplicate()
	short_ring["ring_turns"] = 4.0
	h._hud.update_stock_warning(short_ring)
	await h._settle()
	h._assert_hud("ring_turns 4 still badges the 4.25-turn good, its ring full",
		_badge_of(WOOD_KEY) == "4" and is_equal_approx(_ring_of(WOOD_KEY).fraction, 1.0))
	h._hud.update_stock_warning(raised)
	h._hud.update_stock_warning(null)
	h._assert_hud("a frame without the levers leaves the last ones standing", controller._book.stock_warning == raised)
	h._hud.update_stock_warning(ProductionFx.STOCK_WARNING)
	await _press(_goods_tab(HudCraftingVocab.GROUP_KIT))
	h._assert_hud("a good falling beyond ring_turns has its ring and no badge", _ring_of(PICKED_GOOD) != null
		and _badge_of(PICKED_GOOD) == "" and _ring_of("traps") == null)
	_tile_layout_claims("gear")

	# The strip.
	var danger := ProductionModel.running_out(ProductionModel.rail_groups([band], controller._book), controller._book.stock_warning)
	h._assert_hud("the bar's stepper counts the goods at danger (%d)" % danger.size(),
		danger.size() == 3 and _stepper_words() == HudProductionVocab.RUNNING_OUT_FORMAT % danger.size())

	# The good view, at both ends of the window sizes.
	var widths := {}
	for canvas in FLOW_CANVASES:
		h._canvas_size = canvas
		var tag := "%dx%d" % [canvas.x, canvas.y]
		controller._picked = ""
		ProductionRail.reset_memory()
		controller.render()
		await h._settle()
		await h._settle()
		await _press(_goods_tab(HudCraftingVocab.GROUP_STOCK))
		await h._save("production_flow_rail_%s" % tag)
		widths[tag] = [_menu().size.x]
		for case in [[WOOD_KEY, "wood"], [PICKED_GOOD, "baskets"], ["spears", "spears"], [CORDAGE_KEY, "cordage"]]:
			controller._picked = ""
			controller._on_good_picked(String(case[0]))
			await h._settle()
			await h._settle()
			(widths[tag] as Array).append(_menu().size.x)
			await h._save("production_flow_%s_%s" % [case[1], tag])
			if case[0] == WOOD_KEY:
				_wood_claims(tag)
			elif case[0] == "spears":
				_spears_claims(tag)
			elif case[0] == CORDAGE_KEY:
				h._assert_hud("%s: the cordage page says what it makes once" % tag,
					_flow_total(HudProductionVocab.MADE) == "1.5" and not _find_text(controller.good_view(), "+1.5 a turn"))
		h._assert_hud("%s: the menu keeps its width whatever good is open (%s)" % [tag, widths[tag]],
			(widths[tag] as Array).count(widths[tag][0]) == (widths[tag] as Array).size())
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	controller._picked = ""
	controller._on_good_picked(BONE_KEY)
	await h._settle()
	h._assert_hud("a good nothing makes or uses keeps both rows at 0, with no bar, source line or turns line",
		_flow_total(HudProductionVocab.MADE) == HudProductionVocab.HELD_ZERO
			and _flow_total(HudProductionVocab.USED) == HudProductionVocab.HELD_ZERO
			and _flow_bar(HudProductionVocab.MADE) == null and _flow_bar(HudProductionVocab.USED) == null
			and _source_line(HudProductionVocab.MADE) == null and _source_line(HudProductionVocab.USED) == null
			and _meta_nodes(controller.good_view().header, HudProductionVocab.LASTS_META).is_empty())
	controller._picked = ""
	controller._on_good_picked(STONE_KEY)
	await h._settle()
	h._assert_hud("a zero total writes 0 and draws no bar", _flow_bar(HudProductionVocab.MADE) == null
		and _flow_total(HudProductionVocab.MADE) == HudProductionVocab.HELD_ZERO and _flow_bar(HudProductionVocab.USED) != null)
	h._assert_hud("the 0 side has no source line and the other keeps its own", _source_line(HudProductionVocab.MADE) == null
		and _source_texts(HudProductionVocab.USED) == ["Builds 2"])

	# Two bands: stock over net fall, not either band's own runout; a net rise is not falling.
	var neighbour := _flow_neighbour()
	_feed([band, neighbour])
	controller._picked = ""
	controller._set_scope(ProductionScope.whole())
	await h._settle()
	var both: Array = [band, neighbour]
	h._assert_hud("two bands: wood lasts total stock over total fall (%.3f)" % ProductionModel.turns_left(WOOD_KEY, both),
		is_equal_approx(ProductionModel.turns_left(WOOD_KEY, both), (17.0 + 9.0) / (4.0 + 0.5)))
	h._assert_hud("two bands: a good whose total does not fall is not falling",
		ProductionModel.turns_left(STONE_KEY, both) == HudStoresVocab.NO_RUNOUT)
	await _balanced_band_claims()

	# Nothing at danger: no count.
	var calm := _flow_neighbour()
	_feed([calm])
	controller._set_scope(ProductionScope.of_band(FLOW_ENTITY + 1))
	await h._settle()
	h._assert_hud("with nothing at danger the bar has no stepper", _stepper() == null)
	ProductionGoodView.reset_memory()

## Three bands whose nets balance are not falling, although their f32 sum lands a hair below zero; three with
## a small real fall are. The empty-stocked good is the one a residue would put in the running-out list.
func _balanced_band_claims() -> void:
	var controller := _controller()
	for case in [["balanced", BALANCED_NETS, false], ["a small real fall", SMALL_FALL_NETS, true]]:
		var nets := PackedFloat32Array(case[1])
		var falling: bool = case[2]
		var trio: Array = []
		for i in range(nets.size()):
			var band := _band(i)
			band["material_batches"] = [_fx._batch("wood", BALANCED_WOOD_STOCK, [])]
			band["equipment_batches"] = []
			var rows: Array = []
			for pile in [["wood", BALANCED_WOOD_STOCK], ["fibre", 0.0]]:
				var row := ProductionFx.store_row(String(pile[0]), HudStoresVocab.GROUP_MATERIAL, float(pile[1]),
					[["work", 1.0]], [["upkeep", 1.0]])
				row["net"] = nets[i]
				rows.append(row)
			band[HudStoresVocab.KEY_ROWS] = rows
			trio.append(band)
		_feed(trio)
		controller._picked = ""
		controller._set_scope(ProductionScope.whole())
		await h._settle()
		await _press(_goods_tab(HudCraftingVocab.GROUP_STOCK))
		var turns := ProductionModel.turns_left(WOOD_KEY, trio)
		h._assert_hud("three bands, %s: turns left read only while falling (%s)" % [case[0], turns],
			(turns > 0.0) if falling else turns == HudStoresVocab.NO_RUNOUT)
		h._assert_hud("three bands, %s: the tile wears a ring only while falling" % case[0],
			_goods_tile_of(WOOD_KEY) != null and (_ring_of(WOOD_KEY) != null) == falling)
		var danger := ProductionModel.running_out(ProductionModel.rail_groups(trio, controller._book),
			controller._book.stock_warning)
		var listed := danger.any(func(good: Dictionary) -> bool:
			return String(good[HudProductionVocab.GOOD_KEY]) == FIBRE_KEY)
		h._assert_hud("three bands, %s: the empty good is running out only while falling" % case[0], listed == falling)

func _wood_claims(tag: String) -> void:
	h._assert_hud("%s wood: Used has a segment for benches, upkeep, roads and builds; Made has work" % tag,
		_segment_sources(HudProductionVocab.USED) == ["bench", "upkeep", "roads", "builds"]
			and _segment_sources(HudProductionVocab.MADE) == ["work"])
	var tips: Array = []
	for segment in _flow_bar(HudProductionVocab.USED).get_children():
		tips.append((segment as Control).tooltip_text)
	h._assert_hud("%s wood: each segment's hover names its source and amount (%s)" % [tag, tips],
		tips == ["Benches: 1", "Upkeep: 1.5", "Roads: 0.5", "Builds: 2"])
	var made := _bar_length(HudProductionVocab.MADE)
	var used := _bar_length(HudProductionVocab.USED)
	h._assert_hud("%s wood: one scale, the longer bar fills it (made %.0f, used %.0f of %.0f)"
			% [tag, made, used, _flow_bar(HudProductionVocab.USED).size.x],
		absf(used - _flow_bar(HudProductionVocab.USED).size.x) < FLOW_SCALE_SLACK
			and absf(made - used / 5.0) < FLOW_SCALE_SLACK)
	h._assert_hud("%s wood: totals at each row's end" % tag,
		_flow_total(HudProductionVocab.MADE) == "1" and _flow_total(HudProductionVocab.USED) == "5")
	h._assert_hud("%s wood: each bar has its own sources under it (%s / %s)" % [tag,
			_source_texts(HudProductionVocab.MADE), _source_texts(HudProductionVocab.USED)],
		_source_texts(HudProductionVocab.MADE) == ["Work 1"]
			and _source_texts(HudProductionVocab.USED) == ["Benches 1", "Upkeep 1.5", "Roads 0.5", "Builds 2"])
	var lasts := _meta_nodes(_controller().good_view().header, HudProductionVocab.LASTS_META)
	h._assert_hud("%s wood: `Lasts 4 turns` in the warn tint" % tag, lasts.size() == 1
		and (lasts[0] as Label).text == "Lasts 4 turns"
		and (lasts[0] as Label).get_theme_color("font_color") == HudStyle.WARN)

func _spears_claims(tag: String) -> void:
	h._assert_hud("%s spears: Used is work and fighting, Made is benches" % tag,
		_segment_sources(HudProductionVocab.USED) == ["work", "fighting"]
			and _segment_sources(HudProductionVocab.MADE) == ["bench"])

func _flow_tiles() -> Array:
	return _meta_nodes(_controller().rail(), HudProductionVocab.GOODS_TILE_META)

func _goods_tile_of(key: String) -> Control:
	for tile in _flow_tiles():
		if String(tile.get_meta(HudProductionVocab.GOODS_TILE_META)) == key:
			return tile
	return null

func _ring_of(key: String) -> ProductionRing:
	var rings := _meta_nodes(_goods_tile_of(key), HudProductionVocab.RING_META)
	return null if rings.is_empty() else rings[0] as ProductionRing

func _badge_of(key: String) -> String:
	var badges := _meta_nodes(_goods_tile_of(key), HudProductionVocab.BADGE_META)
	return "" if badges.is_empty() else String(badges[0].get_meta(HudProductionVocab.BADGE_META))

func _stepper() -> Control:
	var boxes := _meta_nodes(_controller().strip(), ProblemStepper.BOX_META)
	return null if boxes.is_empty() else boxes[0] as Control

func _stepper_button(meta: String) -> Button:
	var buttons := _meta_nodes(_controller().strip(), meta)
	return null if buttons.is_empty() else buttons[0] as Button

func _stepper_words() -> String:
	var button := _stepper_button(ProblemStepper.WORDS_META)
	return "" if button == null else button.text

func _meta_nodes(root: Node, meta: String) -> Array:
	return root.find_children("*", "Control", true, false).filter(func(node: Node) -> bool: return node.has_meta(meta))

func _flow_bar(side: String) -> Control:
	for bar in _meta_nodes(_controller().good_view(), HudProductionVocab.FLOW_BAR_META):
		if String(bar.get_meta(HudProductionVocab.FLOW_BAR_META)) == side:
			return bar
	return null

func _flow_total(side: String) -> String:
	for figure in _meta_nodes(_controller().good_view(), HudProductionVocab.FLOW_TOTAL_META):
		if String(figure.get_meta(HudProductionVocab.FLOW_TOTAL_META)) == side:
			return (figure as Label).text
	return ""

func _segment_sources(side: String) -> Array:
	var bar := _flow_bar(side)
	if bar == null:
		return []
	return bar.get_children().map(func(node: Node) -> String: return String(node.get_meta(HudProductionVocab.FLOW_SEGMENT_META)))

## From a bar's left edge to the end of its last segment.
func _bar_length(side: String) -> float:
	var last := _flow_bar(side).get_children().back() as Control
	return last.position.x + last.size.x

## Every tile is one size with its art at one height, rate or no rate; ring and badge lie inside the tile, the
## ring clear of the border.
func _tile_layout_claims(tag: String) -> void:
	var offsets: Array[float] = []
	var rates := {}
	var sized := true
	var inside := true
	for tile in _flow_tiles():
		var rect: Rect2 = tile.get_global_rect()
		sized = sized and is_equal_approx(rect.size.y, HudProductionVocab.GOODS_TILE_HEIGHT)
		var box := tile.find_children("*", "Control", true, false).filter(
			func(node: Node) -> bool: return node is ProductionRing)[0] as ProductionRing
		var box_rect := box.get_global_rect()
		offsets.append(box_rect.position.y - rect.position.y)
		rates[tile.tooltip_text.contains(" a turn")] = true
		inside = inside and rect.grow(-float(HudProductionVocab.TILE_PICKED_BORDER_WIDTH) - RING_CLEARANCE).encloses(box_rect)
		for badge in _meta_nodes(tile, HudProductionVocab.BADGE_META):
			inside = inside and rect.encloses((badge as Control).get_global_rect())
	h._assert_hud("%s tiles: with and without a rate the art stands at one height (%s)" % [tag, offsets],
		rates.size() == 2 and sized and offsets.count(offsets[0]) == offsets.size())
	h._assert_hud("%s tiles: the ring clears the border and every badge is inside its tile" % tag, inside)

## What to make lists what it did before the store rows were read, in the same order.
func _make_list_claims(band: Dictionary) -> void:
	var book := _controller()._book
	var empty_stone := band.duplicate()
	empty_stone["material_batches"] = (band["material_batches"] as Array).filter(
		func(batch: Dictionary) -> bool: return String(batch["material_id"]) != "stone")
	var without := empty_stone.duplicate()
	without.erase(HudStoresVocab.KEY_ROWS)
	h._assert_hud("a material in motion with none held has a goods tile",
		not ProductionModel.good_in(ProductionModel.rail_groups([empty_stone], book), STONE_KEY).is_empty()
			and ProductionModel.good_in(ProductionModel.rail_groups([without], book), STONE_KEY).is_empty())
	var listed := _make_keys(empty_stone, book)
	var before := _make_keys(without, book)
	h._assert_hud("What to make lists exactly the goods it did before (%d)" % before.size(),
		not listed.has(STONE_KEY) and _sorted(listed) == _sorted(before))
	h._assert_hud("What to make keeps its order: the turns left do not sort it", listed == before)
	var plain := ProductionModel.rail_groups([empty_stone], book)
	# The same goods with their turns left and incoming order turned round keep their places.
	var turned: Array = plain.duplicate(true)
	for group in turned:
		var rows: Array = group["goods"]
		rows.reverse()
		for index in range(rows.size()):
			(rows[index] as Dictionary)[HudProductionVocab.GOOD_TURNS] = float(index)
	h._assert_hud("the goods rail keeps each good's place when what is falling changes",
		_key_order(ProductionModel.by_name(turned)) == _key_order(ProductionModel.by_name(plain))
			and _key_order(turned) != _key_order(plain))

func _key_order(groups: Array) -> Array:
	var out: Array = []
	for group in groups:
		for good in group["goods"]:
			out.append(String(good["key"]))
	return out

func _make_keys(band: Dictionary, book: ProductionBook) -> Array:
	var out: Array = []
	for group in ProductionMakeListView.groups_of(band, book):
		for entry in group["entries"]:
			out.append(String((entry as Dictionary)["key"]))
	return out

func _sorted(keys: Array) -> Array:
	var out := keys.duplicate()
	out.sort()
	return out

# ---- the band's page: its two sections and the Make next rows ----------------------------------------------

func _place_page_states() -> void:
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas

		# An idle bench over two suggestions, one with a short reason and one with a long one.
		var idle := _place_band([])
		var view := await _show_band(idle)
		_section_claims(view, "%s idle" % tag)
		_reason_claims(view, "sled", "%s short reason" % tag)
		_reason_claims(view, "spears", "%s long reason" % tag)
		var short := _reason_of(view, "sled")
		h._assert_hud("%s: the short reason reads `14 hunters without` (%s)" % [tag, short.text],
			short.text == "14 hunters without")
		await h._save("production_place_idle_%s" % tag)

		# Two recipes: Make opens the picker under its row.
		await _press(_by_meta(view, HudCraftingVocab.SUGGESTION_QUEUE_META, "spears"))
		var picker := _by_meta_any(view, HudCraftingVocab.PICKER_META)
		var row := _suggestion_row_of(view, "spears")
		var name_x: float = _row_cell(row, HudProductionVocab.CELL_NAME).get_global_rect().position.x
		h._assert_hud("%s: the picker opens under its row, set in under the name" % tag,
			picker != null and picker.get_global_rect().position.y >= row.get_global_rect().end.y
				and absf(picker.get_global_rect().position.x - name_x) < EDGE_EPSILON)
		_menu().scroll().ensure_control_visible(picker)
		await h._settle()
		await h._save("production_place_picker_%s" % tag)
		await _press(_by_meta(view, HudCraftingVocab.PICKER_CANCEL_META, "Spears"))

		# A refused item says why under its name, however long.
		var refused := _place_band([])
		for offer in refused["craft_offers"]:
			if String((offer as Dictionary).get("output_item_id", "")) == "sled":
				(offer as Dictionary)["queueable"] = false
				(offer as Dictionary)["reason"] = LONG_REFUSAL
		view = await _show_band(refused)
		_reason_claims(view, "sled", "%s refused" % tag)
		h._assert_hud("%s refused: the reason is the sim's, whole" % tag, _reason_of(view, "sled").text == LONG_REFUSAL)
		await h._save("production_place_refused_%s" % tag)

		# Orders over the same suggestions.
		view = await _show_band(_place_band((_fx._crafting_band()["bench"] as Dictionary)["orders"]))
		_section_claims(view, "%s orders" % tag)
		await h._save("production_place_orders_%s" % tag)
	_leave_clean()

func _place_band(orders: Array) -> Dictionary:
	var band := _fx._crafting_band()
	(band["bench"] as Dictionary)["orders"] = orders
	if orders.is_empty():
		(band["bench"] as Dictionary)["workers"] = 0
	band["craft_suggestions"] = [
		_fx._suggestion("sled", 14, 14.0, 0.0, [
			_fx._source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 14.0, 14.0, 0.0)]),
		_fx._suggestion("spears", 3, 3.0, 0.0, [
			{"kind": HudCraftingVocab.SOURCE_KIND_ASKED, "job": "", "target_x": 0, "target_y": 0, "fauna_id": "",
				"material": "", "missing_units": 3.0, "workers_without": 6.0, "work_per_turn": 0.0, "for_tribe": false,
				"asked_band": PLACE_ASKER}]),
	]
	return band

func _suggestion_row_of(view: Node, item: String) -> Control:
	return _by_meta(view, HudCraftingVocab.SUGGESTION_META, item) as Control

func _reason_of(view: Node, item: String) -> Label:
	return _row_cell(_suggestion_row_of(view, item), HudProductionVocab.CELL_STATUS) as Label

func _reason_claims(view: Node, item: String, tag: String) -> void:
	var row := _suggestion_row_of(view, item)
	var name_rect: Rect2 = _row_cell(row, HudProductionVocab.CELL_NAME).get_global_rect()
	var reason := _reason_of(view, item)
	var make: Rect2 = _row_cell(row, HudProductionVocab.CELL_UP).get_global_rect()
	h._assert_hud("%s: the reason is on its own line under the name, short of Make (%s)" % [tag, reason.text],
		reason.get_global_rect().position.y >= name_rect.end.y - EDGE_EPSILON
			and absf(reason.get_global_rect().position.x - name_rect.position.x) < EDGE_EPSILON
			and reason.get_global_rect().end.x <= make.position.x + EDGE_EPSILON)

## The two sections: the rule and room between them, one heading style, one right edge for Make, icons at the left.
func _section_claims(view: Node, tag: String) -> void:
	var rule := _by_meta_any(view, HudProductionVocab.SECTION_RULE_META)
	var heads: Array[Label] = []
	for node in view.find_children("*", "Label", true, false):
		if node.has_meta(HudProductionVocab.BAND_SECTION_META):
			heads.append(node as Label)
	h._assert_hud("%s: `Bench` and `Make next` head the sections in one size and ink, under the page's title" % tag,
		heads.size() == 2 and heads[0].text == HudProductionVocab.SECTION_BENCH_HEAD
			and heads[1].text == HudProductionVocab.SECTION_SUGGESTED
			and heads[0].get_theme_font_size("font_size") == heads[1].get_theme_font_size("font_size")
			and heads[0].get_theme_color("font_color") == heads[1].get_theme_color("font_color")
			and heads[0].get_theme_font_size("font_size") < HudProductionVocab.TITLE_FONT_SIZE
			and heads[0].get_theme_font_size("font_size") > HudProductionVocab.CAP_FONT_SIZE)
	var rows: Array = [_suggestion_row_of(view, "sled"), _suggestion_row_of(view, "spears")]
	var between_rows: float = (rows[1] as Control).get_global_rect().position.y - (rows[0] as Control).get_global_rect().end.y
	var bench := rule.get_parent().get_child(rule.get_index() - 1) as Control
	var make_next := rule.get_parent().get_child(rule.get_index() + 1) as Control
	var between_sections: float = make_next.get_global_rect().position.y - bench.get_global_rect().end.y
	var name_to_reason: float = _reason_of(view, "sled").get_global_rect().position.y \
		- _row_cell(rows[0], HudProductionVocab.CELL_NAME).get_global_rect().end.y
	h._assert_hud("%s: the sections stand further apart than rows, rows further than a name and its reason (%.0f > %.0f > %.0f)"
		% [tag, between_sections, between_rows, name_to_reason],
		between_sections > between_rows and between_rows > name_to_reason)
	var bench_make := _by_meta_any(view, HudProductionVocab.PLACE_MAKE_META).get_global_rect().end.x
	var rights := rows.map(func(row: Control) -> float:
		return _row_cell(row, HudProductionVocab.CELL_UP).get_global_rect().end.x)
	h._assert_hud("%s: every Make shares one right edge (%.1f, %s)" % [tag, bench_make, rights],
		rights.all(func(x: float) -> bool: return absf(x - bench_make) < EDGE_EPSILON))
	h._assert_hud("%s: each icon stands at the section's left edge" % tag,
		rows.all(func(row: Control) -> bool:
			return absf(_row_cell(row, HudProductionVocab.CELL_ICON).get_global_rect().position.x
				- make_next.get_global_rect().position.x) < EDGE_EPSILON))

# ---- the bar's running-out stepper --------------------------------------------------------------------------

## Press a stepper button and wait out the frames the reveal takes.
func _step(meta: String) -> void:
	await _press(_stepper_button(meta))
	for _frame in range(HudProductionVocab.REVEAL_FRAMES + 1):
		await h._settle()

## The stepper reads `position` of `count`, that good's page and tab are open and its tile is lit and in view.
func _on_good_claims(tag: String, key: String, group: String, position: int, count: int) -> void:
	var controller := _controller()
	var rail := controller.rail()
	var tile := _goods_tile_of(key)
	var shown: Rect2 = _menu().goods_scroll().get_global_rect()
	h._assert_hud("%s: `%s` is open, %d of %d, its tab up and its tile lit in view (%s)" % [tag, key, position, count, _stepper_words()],
		controller._picked == key and controller.good_view().visible and rail.shown_group() == group
			and _stepper_words() == HudProductionVocab.RUNNING_OUT_STEP_FORMAT % [position, count]
			and tile != null and _ring_of(key).track == HudStyle.GROUND
			and shown.grow(EDGE_EPSILON).encloses(tile.get_global_rect()))

## Every part of the bar is inside it and clear of its neighbours.
func _strip_fit_claims(tag: String) -> void:
	var strip := _controller().strip()
	var bounds := strip.get_global_rect().grow(EDGE_EPSILON)
	var parts: Array[Rect2] = []
	for child in strip.get_child(0).get_children():
		var part := child as Control
		if part.visible and part.size.x > 0.0:
			parts.append(part.get_global_rect())
	var inside := parts.all(func(rect: Rect2) -> bool: return bounds.encloses(rect))
	var clear := true
	for i in range(parts.size() - 1):
		clear = clear and parts[i].end.x <= parts[i + 1].position.x + EDGE_EPSILON
	h._assert_hud("%s: the stepper, counts and Close fit the bar without overlap" % tag,
		_stepper() != null and inside and clear and _menu().get_global_rect().grow(EDGE_EPSILON).encloses(strip.get_global_rect()))

func _stepper_states() -> void:
	var controller := _controller()
	var material := HudCraftingVocab.GROUP_STOCK
	var kit := HudCraftingVocab.GROUP_KIT
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		ProductionRail.reset_memory()
		var band := _flow_band()
		_feed([band])
		controller._return = {}
		controller._picked = ""
		controller._set_scope(ProductionScope.of_band(FLOW_ENTITY))
		await h._settle()
		await h._settle()
		h._assert_hud("%s: before a step the stepper reads the count (%s)" % [tag, _stepper_words()],
			_stepper_words() == HudProductionVocab.RUNNING_OUT_FORMAT % 3)
		h._assert_hud("%s: its buttons say which way they step" % tag,
			_stepper_button(ProblemStepper.PREV_META).tooltip_text == HudProductionVocab.RUNNING_OUT_PREV_TOOLTIP
				and _stepper_button(ProblemStepper.NEXT_META).tooltip_text == HudProductionVocab.RUNNING_OUT_NEXT_TOOLTIP)
		await h._save("production_stepper_before_%s" % tag)

		# Forward through the list, soonest first, across the two tabs, and round.
		await _step(ProblemStepper.WORDS_META)
		_on_good_claims("%s forward from nowhere" % tag, FIBRE_KEY, material, 1, 3)
		await _step(ProblemStepper.NEXT_META)
		_on_good_claims("%s forward" % tag, STONE_KEY, material, 2, 3)
		await _step(ProblemStepper.NEXT_META)
		_on_good_claims("%s forward onto another tab" % tag, "spears", kit, 3, 3)
		await h._save("production_stepper_on_%s" % tag)
		await _step(ProblemStepper.NEXT_META)
		_on_good_claims("%s forward round the end" % tag, FIBRE_KEY, material, 1, 3)
		await _step(ProblemStepper.PREV_META)
		_on_good_claims("%s back round the start" % tag, "spears", kit, 3, 3)
		await _step(ProblemStepper.PREV_META)
		_on_good_claims("%s back" % tag, STONE_KEY, material, 2, 3)
		controller._picked = ""
		controller.render()
		await h._settle()
		await _step(ProblemStepper.PREV_META)
		_on_good_claims("%s back from nowhere" % tag, "spears", kit, 3, 3)

		# A tile pressed by hand is the position; one that is not running out is none.
		await _press(_goods_tab(material))
		await _press(_goods_tile_of(STONE_KEY))
		await h._settle()
		h._assert_hud("%s: a tile pressed by hand moves the stepper (%s)" % [tag, _stepper_words()],
			_stepper_words() == HudProductionVocab.RUNNING_OUT_STEP_FORMAT % [2, 3])
		await _press(_goods_tile_of(WOOD_KEY))
		await h._settle()
		h._assert_hud("%s: a good not in the list is no position (%s)" % [tag, _stepper_words()],
			_stepper_words() == HudProductionVocab.RUNNING_OUT_FORMAT % 3)

		# A snapshot that takes a good out of the list: the position follows the open good.
		await _press(_goods_tile_of(STONE_KEY))
		var recovered := _flow_band()
		recovered[HudStoresVocab.KEY_ROWS][FIBRE_ROW] = ProductionFx.store_row("fibre", HudStoresVocab.GROUP_MATERIAL,
			0.4, [["work", 2.0]], [["bench", 1.0]])
		_feed([recovered])
		controller.refresh_snapshot()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: an earlier good leaving the list moves the open one up (%s)" % [tag, _stepper_words()],
			_stepper_words() == HudProductionVocab.RUNNING_OUT_STEP_FORMAT % [1, 2])
		recovered[HudStoresVocab.KEY_ROWS][STONE_ROW] = ProductionFx.store_row("stone", HudStoresVocab.GROUP_MATERIAL,
			3.0, [["work", 3.0]], [["builds", 2.0]])
		_feed([recovered])
		controller.refresh_snapshot()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: the open good leaving the list leaves no position (%s)" % [tag, _stepper_words()],
			_stepper_words() == HudProductionVocab.RUNNING_OUT_FORMAT % 1 and controller._picked == STONE_KEY)
		await _step(ProblemStepper.NEXT_META)
		_on_good_claims("%s a list of one" % tag, "spears", kit, 1, 1)
		await _step(ProblemStepper.NEXT_META)
		_on_good_claims("%s a list of one, again, stays open" % tag, "spears", kit, 1, 1)

		# A folded goods column unfolds.
		_feed([_flow_band()])
		controller._picked = ""
		controller.render()
		await h._settle()
		controller.menu().toggle_goods()
		await h._settle()
		h._assert_hud("%s: the goods column is folded" % tag, not ProductionMenu.goods_open)
		_strip_fit_claims("%s folded" % tag)
		await _step(ProblemStepper.NEXT_META)
		h._assert_hud("%s: a step unfolds the goods column" % tag, ProductionMenu.goods_open)
		_on_good_claims("%s unfolded" % tag, FIBRE_KEY, material, 1, 3)
		_strip_fit_claims("%s one band" % tag)

		# Several bands in scope, and a long name on the one shown.
		var long_named := _flow_band()
		long_named["name"] = LONG_BAND_NAME
		_feed([long_named, _flow_neighbour()])
		controller._return = {}
		controller._picked = ""
		controller._set_scope(ProductionScope.of_band(FLOW_ENTITY))
		await h._settle()
		await h._settle()
		await _step(ProblemStepper.NEXT_META)
		_strip_fit_claims("%s several bands, long name" % tag)
		await h._save("production_stepper_bands_%s" % tag)
		_feed([long_named])
		controller.refresh_snapshot()
		await h._settle()
		await h._settle()
		_strip_fit_claims("%s one band, long name" % tag)
	_leave_clean()

# ---- the chief's spare orders ----------------------------------------------------------------------------

func _spare_row_states() -> void:
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var spare := {"purpose": HudCraftingVocab.ORDER_PURPOSE_SPARE, "priority": HudWorkVocab.WORK_PRIORITY_LOW,
		"auto": true, "by_chief": true, "crew_cap": 1}
	var orders: Array = []
	for row_name in [SPARE_ORDER_NAME, "Baskets (Reed)"]:
		orders.append(_fx._order("spears_flint", 4, 1, 0.0, false, "", "",
			spare.merged({"display_name": row_name})))
	orders.append(_fx._order("spears_flint", 2, 0, 0.0, false, "", "",
		{"display_name": "Sled", "auto": true, "by_chief": true, "crew_cap": 1}))
	orders.append(_fx._order("spears_flint", 2, 0, 0.0, false, "", "",
		{"display_name": "Cordage", "auto": true, "crew_cap": 1}))
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		var view := await _show_band(_place_band(orders.duplicate(true)))
		var keys := ProductionPlaceView._order_keys(orders)
		var row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
		var tips: Array = []
		for node in view.find_children("*", "Control", true, false):
			if node.has_meta(HudCraftingVocab.ORDER_CHIEF_TAG_META):
				tips.append((node as Control).tooltip_text)
		h._assert_hud("%s: no bench row wears a `spare` mark" % tag, not _find_text(view, "spare"))
		h._assert_hud("%s: a spare order's Chief chip says so, another Chief order's is as it was (%s)" % [tag, tips],
			tips.count(HudProductionVocab.CHIEF_SPARE_TAG_TOOLTIP) == 2 and tips.count(HudProductionVocab.CHIEF_TAG_TOOLTIP) == 1)
		var auto_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]) as Control
		h._assert_hud("%s: a spare Chief `%s` row and an Auto row are one line each (%.0f, %.0f)" % [tag, SPARE_ORDER_NAME, row.size.y, auto_row.size.y],
			_one_line(row) and _one_line(auto_row))
		await h._save("production_spare_rows_%s" % tag)
		await _press(row)
		await h._settle()
		var lines := _meta_nodes(view, HudProductionVocab.DETAIL_SPARE_META)
		h._assert_hud("%s: the opened spare row says what it is" % tag,
			lines.size() == 1 and _find_text(lines[0], HudProductionVocab.DETAIL_SPARE_CAPTION)
				and _find_text(lines[0], HudProductionVocab.DETAIL_SPARE))
		await h._save("production_spare_open_%s" % tag)
		view.reset_state()
	_leave_clean()

## A row whose chips ride beside the name.
func _one_line(row: Control) -> bool:
	return _row_cell(row, HudProductionVocab.CELL_MARKS) == null and row.size.y < HudProductionVocab.ORDER_ROW_HEIGHT + EDGE_EPSILON

# ---- the state dot ------------------------------------------------------------------------------------------

const DOT_REASON := "Short 4.9 bone"
const DOT_HANDS := "No spare hands this turn"

## One of each state, a kit order and a spare Chief order.
func _dot_band() -> Dictionary:
	var rate := {"rate_per_turn": ROW_FIXTURE_RATE, "crew_by_hand": 1, "crew_cap": 1}
	var orders: Array = [
		_fx._order("spears_flint", 4, 0, 0.0, false, "", "", rate.merged({"display_name": "Working"})),
		_fx._order("spears_flint", 4, 0, 0.0, false, "", "", {"display_name": "Waiting"}),
		_fx._order("spears_flint", 4, 0, 0.0, false, DOT_HANDS, HudCraftingVocab.SEVERITY_NEUTRAL, {"display_name": "Crewless"}),
		_fx._order("spears_flint", 4, 0, 0.0, false, DOT_REASON, HudCraftingVocab.SEVERITY_DANGER, {"display_name": "Short"}),
		_fx._order("spears_flint", 4, 1, 0.0, false, "", "", {"display_name": SPARE_ORDER_NAME, "auto": true, "by_chief": true,
			"purpose": HudCraftingVocab.ORDER_PURPOSE_SPARE, "priority": HudWorkVocab.WORK_PRIORITY_LOW}),
	]
	var part: Dictionary = _fx._kit_part("traps", 2, 0, 0.0, false)
	part["kit_order"] = SECOND_KIT_ORDER
	orders.append(part)
	var band := _place_band(orders)
	(band["bench"] as Dictionary)["kit_orders"] = [
		{"id": SECOND_KIT_ORDER, "kit_id": CraftingFixtures.KIT_STALKING, "kits": 1, "done": 0, "kits_made": 0}]
	return band

func _dot_states() -> void:
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		var band := _dot_band()
		var orders: Array = (band["bench"] as Dictionary)["orders"]
		var view := await _show_band(band)
		var keys := ProductionPlaceView._order_keys(orders)
		var rows: Array = keys.slice(0, 4).map(func(key: String) -> Control:
			return _by_meta(view, HudProductionVocab.ROW_KEY_META, key) as Control)
		var kit_row := _by_meta(view, HudProductionVocab.ROW_KEY_META, ProductionPlaceView._kit_key(SECOND_KIT_ORDER)) as Control
		var closed: Array = rows + [kit_row, _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[4])]
		h._assert_hud("%s dots: no closed row has a status cell or a state in words" % tag,
			closed.all(func(row: Control) -> bool: return _row_cell(row, HudProductionVocab.CELL_STATUS) == null)
				and not _find_text(view, DOT_REASON) and not _find_text(view, DOT_HANDS)
				and not _find_text(view, "Queued") and not _find_text(view, "turn"))
		var states := rows.map(func(row: Control) -> StringName: return _dot_state(row))
		h._assert_hud("%s dots: working, queued, short of hands, short of an input (%s)" % [tag, states],
			states == [ProductionStates.WORKING, ProductionStates.QUEUED, ProductionStates.SHORT_HANDS, ProductionStates.SHORT_INPUT])
		var boxes := rows.map(func(row: Control) -> StyleBoxFlat:
			return (_dot_of(row).get_child(0) as Panel).get_theme_stylebox("panel") as StyleBoxFlat)
		h._assert_hud("%s dots: green, amber and red filled, and a queued hollow ring in quiet ink" % tag,
			boxes[0].bg_color == HudStyle.HEALTHY and boxes[2].bg_color == HudStyle.WARN and boxes[3].bg_color == HudStyle.DANGER
				and boxes[1].bg_color.a == 0.0 and boxes[1].border_color == HudStyle.INK_DIM
				and boxes[1].get_border_width(SIDE_LEFT) == HudProductionVocab.QUEUED_DOT_BORDER)
		var tips := rows.map(func(row: Control) -> String: return _dot_tip(row))
		h._assert_hud("%s dots: each says its state in full (%s)" % [tag, tips],
			tips[0].begins_with("Working. About ") and tips[1] == HudProductionVocab.STATE_TIP_QUEUED
				and tips[2] == DOT_HANDS and tips[3] == DOT_REASON)
		var target: Control = _dot_of(rows[0])
		h._assert_hud("%s dots: the pointer target is %s round a %s dot" % [tag, target.size, (target.get_child(0) as Control).size],
			target.size.x >= HudProductionVocab.STATE_DOT_TARGET and target.size.y >= HudProductionVocab.STATE_DOT_TARGET
				and is_equal_approx((target.get_child(0) as Control).size.x, HudProductionVocab.STATE_DOT_SIZE))
		h._assert_hud("%s dots: a kit nobody works reads its worst part" % tag, _dot_state(kit_row) == ProductionStates.QUEUED)
		await h._save("production_dots_%s" % tag)
		await _press(rows[0])
		await h._settle()
		h._assert_hud("%s dots: the opened working row says the turns left" % tag, _find_text(view, tips[0]))
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, keys[3]))
		await h._settle()
		h._assert_hud("%s dots: the opened short row says the reason" % tag, _find_text(view, DOT_REASON))
		view.reset_state()

	# The band's one state: a shortage, then a want of hands, then working, then queued, then idle.
	var orders: Array = (_dot_band()["bench"] as Dictionary)["orders"]
	for case in [[[0, 1], ProductionStates.WORKING], [[1, 0], ProductionStates.WORKING], [[1], ProductionStates.QUEUED],
			[[0, 1, 2], ProductionStates.SHORT_HANDS], [[0, 1, 2, 3], ProductionStates.SHORT_INPUT], [[], ProductionStates.IDLE]]:
		var some: Array = (case[0] as Array).map(func(index: int) -> Dictionary: return orders[index])
		h._assert_hud("orders %s read as %s" % [case[0], case[1]], ProductionStates.worst_of(some) == case[1])
	# An order nobody is working shows the worst of what holds it back; one being worked stays working.
	for case in [[0, ProductionStates.WORKING], [1, ProductionStates.SHORT_INPUT], [2, ProductionStates.SHORT_INPUT]]:
		var short_order: Dictionary = (orders[int(case[0])] as Dictionary).duplicate(true)
		short_order[HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY] = [{"material_id": "hide", "short": 2.4}]
		var tip := ProductionOrderRow.dot_tip(short_order)
		h._assert_hud("order %d short of hide for its run reads %s, worst first (%s)" % [case[0], case[1], tip],
			ProductionStates.state_of_order(short_order) == case[1] and tip.count("Short 2.4 hide") == 1
				and tip.begins_with("Short 2.4 hide") == (case[1] == ProductionStates.SHORT_INPUT)
				and tip.split("\n").size() == 2)
		h._assert_hud("order %d: the forecast is not a block" % int(case[0]),
			ProductionStates.block_of_order(short_order) == ProductionStates.block_of_order(orders[int(case[0])]))
	var hands_short := _place_band([(orders[2] as Dictionary).merged(
		{HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY: [{"material_id": "hide", "short": 2.4}]}, true)])
	h._assert_hud("the map counts it short of material, not of hands",
		ProductionStates.counts_of_band(hands_short)[ProductionStates.SHORT_INPUT] == 1)
	var only_queued := _place_band([orders[1]])
	var counts := ProductionStates.counts_of_band(only_queued)
	h._assert_hud("a band with only queued orders counts none working (%s)" % [counts],
		counts[ProductionStates.WORKING] == 0 and counts[ProductionStates.QUEUED] == 1
			and ProductionBenchListView.summary_text([only_queued]).ends_with(HudProductionVocab.WORKING_COUNT_FORMAT % 0))
	_leave_clean()

# ---- the good page: its tabs, the footer Make and where a Make leads ---------------------------------------

func _start_button() -> Button:
	return _by_meta_any(_controller().good_view().footer, HudProductionVocab.BAND_START_META) as Button

func _footer_make() -> Button:
	return _by_meta_any(_controller().good_view().footer, HudProductionVocab.FOOTER_MAKE_META) as Button

func _tab_ids() -> Array:
	var out: Array = []
	for node in _controller().good_view().header.find_children("*", "PanelContainer", true, false):
		if node.has_meta(HudProductionVocab.TAB_META) and not node.is_queued_for_deletion():
			out.append(String(node.get_meta(HudProductionVocab.TAB_META)))
	return out

func _good_tab(id: String) -> void:
	await _press(_by_meta(_controller().good_view().header, HudProductionVocab.TAB_META, id))
	await h._settle()

## The footer Make stands whole under the body, inside the menu, and does not move when the body scrolls to its end.
func _footer_claims(tag: String, button: Button) -> void:
	h._assert_hud("%s: there is a Make in the footer" % tag, button != null)
	if button == null:
		return
	var scroll := _menu().bench_scroll()
	scroll.scroll_vertical = 0
	await h._settle()
	var before := button.get_global_rect()
	h._assert_hud("%s: the whole Make is inside the menu and under the scrolling body (%s)" % [tag, before],
		_menu().get_global_rect().grow(EDGE_EPSILON).encloses(before)
			and before.position.y >= scroll.get_global_rect().end.y - EDGE_EPSILON
			and before.size.y >= HudProductionVocab.FOOTER_MAKE_HEIGHT - EDGE_EPSILON)
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await h._settle()
	h._assert_hud("%s: scrolling the body (%d) leaves Make where it was" % [tag, scroll.scroll_vertical],
		button.get_global_rect().is_equal_approx(before))
	scroll.scroll_vertical = 0
	await h._settle()

func _held_line() -> Control:
	return _by_meta_any(_controller().good_view().header, HudProductionVocab.HELD_LINE_META)

func _open_good(bands: Array, scope: Dictionary, key: String, book: Array = []) -> void:
	var controller := _controller()
	_feed(bands, book)
	controller._return = {}
	controller._close_make()
	controller._picked = ""
	controller._set_scope(scope)
	controller._on_good_picked(key)
	await h._settle()
	await h._settle()

func _page_band() -> Dictionary:
	var one := _fx._crafting_band()
	one["entity"] = FIRST_ENTITY
	BandFx.with_band_id(one)
	FixturesProduction.with_three_basket_recipes(_fx, one)
	return one

## Publish `band`'s bench with `orders` — the sim's answer to a command.
func _publish(band: Dictionary, orders: Array, book: Array) -> void:
	var next := band.duplicate(true)
	(next["bench"] as Dictionary)["orders"] = orders
	_feed([next], book)
	_controller().render()
	for _i in range(6):
		await h._settle()

func _lit_rows() -> Array:
	return _controller().place_view().find_children("*", "ColorRect", true, false).filter(
		func(node: Node) -> bool: return node.has_meta(HudProductionVocab.MADE_ROW_META) and not node.is_queued_for_deletion())

func _lit_and_seen() -> bool:
	var lit := _lit_rows()
	return lit.size() == 1 and _detail_rect().grow(EDGE_EPSILON).encloses((lit[0] as Control).get_global_rect())

func _page_states() -> void:
	var controller := _controller()
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	ProductionMenu.reset_memory()
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		ProductionGoodView.reset_memory()
		var one := _page_band()
		var book: Array = FixturesProduction.three_basket_book(_fx)
		var alone := ProductionScope.of_band(FIRST_ENTITY)

		# one band
		await _open_good([one], alone, PICKED_GOOD, book)
		var view := controller.good_view()
		h._assert_hud("%s page: one band has Make and Stock, Make first (%s)" % [tag, _tab_ids()],
			_tab_ids() == ["make", "stock"] and view.shown_tab() == "make" and _held_line() != null)
		h._assert_hud("%s page: no Made from" % tag, not _find_text(view, "Made from") and not _find_text(view, "MADE FROM"))
		var tips: Array = []
		for node in view.find_children("*", "Control", true, false):
			if (node as Control).tooltip_text.contains(" held, "):
				tips.append((node as Control).tooltip_text)
		h._assert_hud("%s page: a recipe row's hover puts held against needed (%s)" % [tag, tips.slice(0, 1)], not tips.is_empty())
		h._assert_hud("%s page: the lock note is the Make button's hover, not a line" % tag,
			_footer_make().tooltip_text == HudCraftingVocab.PICKER_LOCK_NOTE and not _find_text(view, HudCraftingVocab.PICKER_LOCK_NOTE))
		await _footer_claims("%s one band" % tag, _footer_make())
		await h._save("production_page_make_%s" % tag)

		# state across a snapshot: the count and the recipe
		await _press(_button_text(view, HudCraftingVocab.ORDER_COUNT_INCREMENT))
		await h._settle()
		var recipes := view.find_children("*", "CheckBox", true, false)
		(recipes[recipes.size() - 1] as CheckBox).button_pressed = true
		var chosen := view._make_choice
		_feed([one], book)
		controller.render()
		await h._settle()
		h._assert_hud("%s page: a snapshot keeps the tab, the count and the recipe" % tag,
			view.shown_tab() == "make" and view._make_count == 2 and view._make_choice == chosen)

		# the tab memory and its fallback
		await _good_tab("stock")
		h._assert_hud("%s page: Stock keeps the held line and has no footer" % tag,
			_held_line() != null and _footer_make() == null and view.shown_tab() == "stock")
		await h._save("production_page_stock_%s" % tag)
		controller._on_good_picked(PICKED_GOOD)
		controller._on_good_picked(PICKED_GOOD)
		await h._settle()
		h._assert_hud("%s page: the chosen tab is the one the good opens on again" % tag, view.shown_tab() == "stock")
		await _open_good(_bands(3), ProductionScope.whole(), PICKED_GOOD)
		h._assert_hud("%s page: several bands have three tabs (%s)" % [tag, _tab_ids()], _tab_ids() == ["make", "stock", "who"])
		await _good_tab("who")
		h._assert_hud("%s page: Who's making it keeps the held line" % tag, _held_line() != null and view.shown_tab() == "who")
		await h._save("production_page_who_%s" % tag)
		await _open_good([one], alone, PICKED_GOOD, book)
		h._assert_hud("%s page: a tab this good lacks falls back to its first and is not forgotten" % tag,
			view.shown_tab() == "make" and ProductionGoodView.chosen_tab == "who")
		ProductionGoodView.reset_memory()

		# a raw material
		await _open_good([one], alone, "material:fibre", book)
		h._assert_hud("%s page: a raw material has the Stock tab alone, the size it is beside Make" % tag,
			_tab_ids() == ["stock"]
				and absf((_by_meta(view.header, HudProductionVocab.TAB_META, "stock") as Control).size.x - HudProductionVocab.GOOD_CONTENT_WIDTH * 0.5) <= 1.0 and _footer_make() == null and _held_line() != null and view.shown_tab() == "stock")
		await h._save("production_page_raw_%s" % tag)

		# refused
		var barred := _page_band()
		for offer in barred["craft_offers"]:
			if String((offer as Dictionary).get("output_item_id", "")) == PICKED_GOOD:
				(offer as Dictionary)["queueable"] = false
				(offer as Dictionary)["reason"] = "Needs a loom to weave the reed"
				(offer as Dictionary)["severity"] = HudCraftingVocab.SEVERITY_DANGER
		await _open_good([barred], alone, PICKED_GOOD, book)
		h._assert_hud("%s page: a refusal stands in place of the picker, with no Make" % tag,
			_find_text(view, "Needs a loom to weave the reed") and _footer_make() == null
				and view.find_children("*", "CheckBox", true, false).is_empty())
		await h._save("production_page_refused_%s" % tag)

		# one band: Make leads to the bench, and the new order's row is lit
		var queued: Array = ((one["bench"] as Dictionary)["orders"] as Array).duplicate(true)
		for filler in 8:
			queued.append(_fx._order("spears_flint", filler + 2, 0, 0.0, false))
		(one["bench"] as Dictionary)["orders"] = queued
		await _open_good([one], alone, PICKED_GOOD, book)
		var recipe := view._make_choice
		await _press(_footer_make())
		await h._settle()
		h._assert_hud("%s page: after Make the band's bench shows, nothing lit before the sim answers" % tag,
			controller.place_view().visible and _lit_rows().is_empty() and not view.visible)
		var grown := queued.duplicate(true)
		grown.append(_fx._order(recipe, 1, 0, 0.0, false))
		await _publish(one, grown, book)
		h._assert_hud("%s page: the new order's row is lit and in view" % tag, _lit_and_seen())
		# The harness drives every tween to its end as it settles: light the row again and stop the fade for the picture.
		controller.place_view().light(String((_lit_rows()[0] as Control).get_meta(HudProductionVocab.MADE_ROW_META)))
		controller.render()
		var alpha: float = (_lit_rows()[0] as ColorRect).color.a
		h._assert_hud("%s page: the lit row wears its wash (%.2f)" % [tag, alpha],
			is_equal_approx(alpha, HudProductionVocab.MADE_ROW_LIT_ALPHA))
		for tween in h.get_tree().get_processed_tweens():
			tween.kill()
		for _i in range(3):
			await h._settle()
		var wash := _lit_rows()[0] as ColorRect
		h._assert_hud("%s page: the wash covers its row (%s over %s)" % [tag, wash.get_global_rect(), (wash.get_parent() as Control).get_global_rect()],
			wash.size.x > 0.0 and wash.size.is_equal_approx((wash.get_parent() as Control).size) and wash.color.a > 0.0)
		await h._save("production_page_lit_%s" % tag)
		var link := _back_link(controller.place_view())
		h._assert_hud("%s page: the bench links back to the good" % tag, link != null and _back_name(link).contains("Baskets"))
		await _press(link)
		await h._settle()
		h._assert_hud("%s page: …and back shows it" % tag, view.visible and controller.picked_good() == PICKED_GOOD)

		# merged into a row that was there
		var merged := grown.duplicate(true)
		recipe = view._make_choice
		await _press(_footer_make())
		for order in merged:
			if String((order as Dictionary)["recipe_id"]) == recipe:
				(order as Dictionary)["count"] = int((order as Dictionary)["count"]) + 1
				break
		controller.place_view().reset_state()
		await _publish(one, merged, book)
		h._assert_hud("%s page: an order that grew is the row lit" % tag, _lit_and_seen())

		# refused by the server: the bench comes back as it was
		await _open_good([one], alone, PICKED_GOOD, book)
		await _press(_footer_make())
		controller.place_view().reset_state()
		await _publish(one, queued, book)
		h._assert_hud("%s page: a bench that did not change lights nothing" % tag,
			controller.place_view().visible and _lit_rows().is_empty())
		controller._expected = {}

		# the What to make page lights its row too
		await _open_good([one], alone, PICKED_GOOD, book)
		controller._on_good_picked(PICKED_GOOD)
		await h._settle()
		await _open_make_list()
		controller.make_view()._open_step(PICKED_GOOD)
		await h._settle()
		var start := _by_meta(controller.make_view(), HudCraftingVocab.PICKER_START_META, "Baskets") as Button
		recipe = controller.make_view()._choice
		await _press(start)
		var listed := queued.duplicate(true)
		listed.append(_fx._order(recipe, 1, 0, 0.0, false))
		await _publish(one, listed, book)
		h._assert_hud("%s page: a Make from What to make lights its row too" % tag, _lit_and_seen())

		# several bands: stay on the good and show who is making it
		var many := _bands(28)
		await _open_good(many, ProductionScope.whole(), PICKED_GOOD)
		h._assert_hud("%s page: several bands' Make tab is the band picker" % tag, _start_button() != null)
		await _footer_claims("%s 28 bands" % tag, _start_button())
		await h._save("production_page_bands_%s" % tag)
		_menu().bench_scroll().scroll_vertical = 40
		await h._settle()
		var at := _menu().bench_scroll().scroll_vertical
		var ticked := _ticked(view)
		_feed(many)
		controller.render()
		await h._settle()
		await h._settle()
		h._assert_hud("%s page: a snapshot keeps the ticks and the scroll (%d)" % [tag, at],
			at > 0 and _menu().bench_scroll().scroll_vertical == at and _ticked(view) == ticked)
		await _press(_start_button())
		await h._settle()
		h._assert_hud("%s page: several bands stay on the good, on Who's making it, the chosen tab untouched" % tag,
			view.visible and view.shown_tab() == "who" and ProductionGoodView.chosen_tab == ""
				and _menu().bench_scroll().scroll_vertical == 0)
		controller._expected = {}

		# a made item with its grades
		var graded := _page_band()
		(graded["equipment_batches"] as Array).append({"item_id": "baskets", "count": 3, "grade": "fair"})
		ProductionGoodView.chosen_tab = "stock"
		await _open_good([graded], alone, PICKED_GOOD, book)
		await h._save("production_page_stock_item_%s" % tag)
	ProductionGoodView.reset_memory()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	_leave_clean()

# ---- the Stock tab's sections -------------------------------------------------------------------------------

const STOCK_LEATHER := "leather"
const STOCK_LOOM := "loom"
const STOCK_LEATHER_MADE := 5.8
## The loom's craft numbers and the hand figures they are read against: speed 4x, 15% less fibre.
const LOOM_SPEED := 2.0
const LOOM_EFFICIENCY := 0.85
const LOOM_CEILING := 0.9
const FIBRE_HAND_RATE := 0.5
const FIBRE_HAND_CEILING := 0.5

func _source_line(side: String) -> Control:
	for line in _meta_nodes(_controller().good_view(), HudProductionVocab.FLOW_SOURCE_LINE_META):
		if String(line.get_meta(HudProductionVocab.FLOW_SOURCE_LINE_META)) == side:
			return line
	return null

## One side's entries as they read, `[]` with no line.
func _source_texts(side: String) -> Array:
	var line := _source_line(side)
	if line == null:
		return []
	return _meta_nodes(line, HudProductionVocab.FLOW_SOURCE_META).map(func(entry: Node) -> String:
		return (entry.get_child(1) as Label).text)

func _stock_headings() -> Array:
	return _meta_nodes(_controller().good_view(), HudProductionVocab.BAND_SECTION_META).map(
		func(node: Node) -> String: return (node as Label).text)

func _quality_heading() -> Control:
	return _by_meta(_controller().good_view(), HudProductionVocab.BAND_SECTION_META,
		HudProductionVocab.SECTION_QUALITY) as Control

## The Quality table as rows of words, the head row first; `[]` with no table.
func _table_rows() -> Array:
	var tables := _meta_nodes(_controller().good_view(), HudProductionVocab.QUALITY_TABLE_META)
	if tables.size() != 1:
		return []
	var table := tables[0] as GridContainer
	var rows: Array = []
	for i in range(table.get_child_count()):
		if i % table.columns == 0:
			rows.append([])
		(rows.back() as Array).append((table.get_child(i) as Label).text)
	return rows

## Every cell starts where its column's head does.
func _columns_align() -> bool:
	var table := _meta_nodes(_controller().good_view(), HudProductionVocab.QUALITY_TABLE_META)[0] as GridContainer
	for i in range(table.get_child_count()):
		if absf((table.get_child(i) as Control).global_position.x
				- (table.get_child(i % table.columns) as Control).global_position.x) > EDGE_EPSILON:
			return false
	return true

## Nothing on the tab reaches past the content column or the scrolling body.
func _stock_width_claim(tag: String) -> void:
	var view := _controller().good_view()
	var limit := minf(view.get_global_rect().position.x + HudProductionVocab.GOOD_CONTENT_WIDTH,
		_detail_rect().end.x) + EDGE_EPSILON
	var widest := 0.0
	for node in view.find_children("*", "Control", true, false):
		widest = maxf(widest, (node as Control).get_global_rect().end.x)
	h._assert_hud("%s: nothing on the tab is wider than the content (%.0f of %.0f)" % [tag, widest, limit], widest <= limit)

## The totals, each side's amounts adding up to its own, and each source line starting under its bar.
func _stock_flow_claims(tag: String) -> void:
	for side in [HudProductionVocab.MADE, HudProductionVocab.USED]:
		var total := float(_flow_total(side))
		var sum := 0.0
		for words in _source_texts(side):
			sum += float(String(words).get_slice(" ", 1))
		h._assert_hud("%s: %s sources add up to the total (%.2f of %.2f)" % [tag, side, sum, total], is_equal_approx(sum, total))
		var line := _source_line(side)
		h._assert_hud("%s: %s has a source line only when it is not 0" % [tag, side], (line != null) == (total > 0.0))
		if line == null:
			continue
		var bar := _flow_bar(side).get_global_rect()
		var first := (line.get_child(0) as Control).get_global_rect()
		h._assert_hud("%s: %s's line starts under its bar's left edge (%.0f, %.0f)" % [tag, side, first.position.x, bar.position.x],
			absf(first.position.x - bar.position.x) < EDGE_EPSILON and first.position.y >= bar.end.y - EDGE_EPSILON
				and (line.get_child(0) as Label).text == ("from" if side == HudProductionVocab.MADE else "by"))
	h._assert_hud("%s: no shared key, craft line or `known`" % tag,
		not _find_text(_controller().good_view(), "known") and not _find_text(_controller().good_view(), "spent first"))

## The fixtures' catalogues with a made material (leather) and the hand figures the loom is measured against.
func _stock_materials() -> Array:
	var materials: Array = _fx._materials()
	for material in materials:
		if String((material as Dictionary)["id"]) == "fibre":
			(material as Dictionary).merge({HudCraftingVocab.MATERIAL_HAND_RATE_KEY: FIBRE_HAND_RATE, HudCraftingVocab.MATERIAL_HAND_CEILING_KEY: FIBRE_HAND_CEILING}, true)
	materials.append({"id": STOCK_LEATHER, "craft": "tanning", "axes": ["toughness", "suppleness"],
		"hand_workable": true, "tool_item_id": ""})
	return materials

func _stock_book() -> Array:
	var book: Array = _fx._recipes()
	book.append({"id": STOCK_LEATHER, "display_name": "Leather", "craft": "tanning",
		"group": HudCraftingVocab.GROUP_STOCK, "work": 3.0, "requires_knowledge": [],
		"inputs": [{"material_id": "hide", "amount": 4.0, "reads_axis": "toughness"}],
		"outputs": [{"equipment_id": "", "material_id": STOCK_LEATHER, "amount": 1.0}]})
	return book

## One band with `batches` and `rows`, open on `key`'s Stock tab.
func _open_stock(band: Dictionary, key: String, batches: Array, rows: Array) -> void:
	band["material_batches"] = batches
	band[HudStoresVocab.KEY_ROWS] = rows
	ProductionGoodView.chosen_tab = ProductionGoodView.TAB_STOCK
	await _open_good([band], ProductionScope.of_band(FIRST_ENTITY), key, _stock_book())
	h._hud.update_crafting_catalogues(_stock_materials(), _fx._characteristic_bands(), _stock_book(), _fx._craft_knowledge())
	_controller().render()
	await h._settle()
	await h._settle()

func _stock_tab_states() -> void:
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	ProductionMenu.reset_memory()
	h._hud.update_equipment_config(JSON.stringify({"items": {STOCK_LOOM: {"effects": [
		{"stat": HudCraftingVocab.STAT_CRAFT_SPEED, "equipped": LOOM_SPEED},
		{"stat": HudCraftingVocab.STAT_CRAFT_MATERIAL_EFFICIENCY, "equipped": LOOM_EFFICIENCY},
		{"stat": HudCraftingVocab.STAT_CRAFT_QUALITY_CEILING, "equipped": LOOM_CEILING}]}}}))
	var material := HudStoresVocab.GROUP_MATERIAL
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		ProductionGoodView.reset_memory()
		var view := _controller().good_view()

		# a made material with one lot
		var band := _page_band()
		(band["craft_offers"] as Array).append(_fx._offer(STOCK_LEATHER, "Leather", HudCraftingVocab.GROUP_STOCK, "",
			true, "", HudCraftingVocab.SEVERITY_NEUTRAL))
		await _open_stock(band, "material:leather",
			[_fx._batch(STOCK_LEATHER, 1.0, [["toughness", 0.1, "poor"], ["suppleness", 0.1, "poor"]])],
			[ProductionFx.store_row(STOCK_LEATHER, material, 1.0, [["bench", STOCK_LEATHER_MADE]], [])])
		h._assert_hud("%s leather: Each turn then Quality, a rule between (%s)" % [tag, _stock_headings()],
			_stock_headings() == [HudProductionVocab.SECTION_EACH_TURN, HudProductionVocab.SECTION_QUALITY]
				and _meta_nodes(view, HudProductionVocab.SECTION_RULE_META).size() == 1)
		h._assert_hud("%s leather: Made from the benches, Used 0 with no line (%s)" % [tag, _source_texts(HudProductionVocab.MADE)],
			_source_texts(HudProductionVocab.MADE) == ["Benches 5.8"] and _source_line(HudProductionVocab.USED) == null
				and _flow_total(HudProductionVocab.USED) == HudProductionVocab.HELD_ZERO)
		_stock_flow_claims("%s leather" % tag)
		h._assert_hud("%s leather: one lot, its axes as columns (%s)" % [tag, _table_rows()],
			_table_rows() == [["Amount", "Toughness", "Suppleness"], ["1.0", "poor", "poor"]] and _columns_align())
		h._assert_hud("%s leather: the heading's hover says which hide goes first (%s)" % [tag, _quality_heading().tooltip_text],
			_quality_heading().tooltip_text == HudCraftingVocab.SPENT_FIRST_FORMAT % ["hide", "toughness"]
				and _quality_heading().mouse_filter != Control.MOUSE_FILTER_IGNORE)
		h._assert_hud("%s leather: no craft name on the tab" % tag, not _find_text(view, "Tanning"))
		_stock_width_claim("%s leather" % tag)
		await h._save("production_stock_leather_%s" % tag)

		# a raw material: several lots with different axes, several uses
		await _open_stock(_page_band(), "material:fibre",
			[_fx._batch("fibre", 8.4, [["fine", 0.4, "fair"], ["strong", 0.7, "good"]]),
				_fx._batch("fibre", 3.0, [["strong", 0.1, "poor"]]),
				_fx._batch("fibre", 2.0, [["strong", 0.9, "excellent"], ["springy", 0.4, "fair"]])],
			[ProductionFx.store_row("fibre", material, 13.4, [["work", 6.0]],
				[["bench", 3.0], ["upkeep", 1.2], ["roads", 0.4], ["builds", 2.0]])])
		h._assert_hud("%s fibre: each source under its own bar (%s / %s)" % [tag,
				_source_texts(HudProductionVocab.MADE), _source_texts(HudProductionVocab.USED)],
			_source_texts(HudProductionVocab.MADE) == ["Work 6"]
				and _source_texts(HudProductionVocab.USED) == ["Benches 3", "Upkeep 1.2", "Roads 0.4", "Builds 2"])
		_stock_flow_claims("%s fibre" % tag)
		h._assert_hud("%s fibre: the columns are every axis in published order, a missing one a dash (%s)" % [tag, _table_rows()],
			_table_rows() == [["Amount", "Fine", "Strong", "Springy"], ["8.4", "fair", "good", "–"],
				["3.0", "–", "poor", "–"], ["2.0", "–", "excellent", "fair"]] and _columns_align())
		h._assert_hud("%s fibre: nothing is made from it here, so the heading has no hover" % tag,
			_quality_heading().tooltip_text == "")
		_stock_width_claim("%s fibre" % tag)
		await h._save("production_stock_fibre_%s" % tag)

		# a graded item
		var graded := _page_band()
		(graded["equipment_batches"] as Array).append({"item_id": "baskets", "count": 3, "grade": "fair"})
		await _open_stock(graded, PICKED_GOOD, graded["material_batches"],
			[ProductionFx.store_row(PICKED_GOOD, HudStoresVocab.GROUP_KIT, 7.0, [], [["work", 0.2]])])
		h._assert_hud("%s item: Count and Grade (%s)" % [tag, _table_rows()],
			_table_rows() == [["Count", "Grade"], ["×4", "good"], ["×3", "fair"]] and _columns_align())
		h._assert_hud("%s item: no Used for on a kit item (%s)" % [tag, _stock_headings()],
			_stock_headings() == [HudProductionVocab.SECTION_EACH_TURN, HudProductionVocab.SECTION_QUALITY])
		_stock_flow_claims("%s item" % tag)
		_stock_width_claim("%s item" % tag)
		await h._save("production_stock_item_%s" % tag)

		# a bench tool
		await _open_stock(_page_band(), STOCK_LOOM, _page_band()["material_batches"], [])
		var lines := _meta_nodes(view, HudProductionVocab.USED_FOR_META)
		h._assert_hud("%s loom: Each turn then Used for (%s)" % [tag, _stock_headings()],
			_stock_headings() == [HudProductionVocab.SECTION_EACH_TURN, HudProductionVocab.SECTION_USED_FOR])
		h._assert_hud("%s loom: what it buys, the sentence on its hover (%s)" % [tag,
				(lines[0] as Label).text if lines.size() == 1 else ""],
			lines.size() == 1 and (lines[0] as Label).text.begins_with("Weaving crafts 4× faster")
				and (lines[0] as Label).tooltip_text.begins_with("With a loom"))
		_stock_flow_claims("%s loom" % tag)
		_stock_width_claim("%s loom" % tag)
		await h._save("production_stock_tool_%s" % tag)

		# nothing made, used or rated
		await _open_stock(_page_band(), "material:bone", [_fx._batch("bone", 3.1, [])], [])
		h._assert_hud("%s quiet: only Each turn, both rows at 0 (%s)" % [tag, _stock_headings()],
			_stock_headings() == [HudProductionVocab.SECTION_EACH_TURN]
				and _flow_total(HudProductionVocab.MADE) == HudProductionVocab.HELD_ZERO
				and _flow_total(HudProductionVocab.USED) == HudProductionVocab.HELD_ZERO
				and _meta_nodes(view, HudProductionVocab.QUALITY_TABLE_META).is_empty())
		_stock_flow_claims("%s quiet" % tag)
		_stock_width_claim("%s quiet" % tag)
		await h._save("production_stock_quiet_%s" % tag)
	h._hud.update_equipment_config("{}")
	ProductionGoodView.reset_memory()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	_leave_clean()

# ---- an opened order: how it stands, then its settings ------------------------------------------------------------

const DETAIL_SHORT := [{"material_id": "hide", "short": 2.4}]
const DETAIL_SHORT_WORDS := "Short 2.4 hide"
const DETAIL_NO_TOOL := "No loom"
const DETAIL_LENT := 2

## The open row's state lines as `[[words, dot state]]`, checking each dot is drawn in its state's colour.
func _open_status(view: Node) -> Array:
	var out: Array = []
	for line in _meta_nodes(view, HudProductionVocab.DETAIL_STATUS_META):
		var target := (line as Node).get_child(0) as Control
		var state: StringName = target.get_meta(HudProductionVocab.STATE_DOT_META)
		var box := (target.get_child(0) as Panel).get_theme_stylebox("panel") as StyleBoxFlat
		var drawn: Color = box.border_color if state == ProductionStates.QUEUED else box.bg_color
		var words := (line as Node).get_child(1) as Label
		if drawn != ProductionStates.color_of(state) or words.get_theme_color("font_color") != HudStyle.INK \
				or words.get_global_rect().position.x < target.get_global_rect().end.x - EDGE_EPSILON:
			state = &"miscoloured"
		out.append([words.text, state])
	return out

## Each setting's value starts on one left edge.
func _values_align(view: Node) -> bool:
	var values := _meta_nodes(view, HudProductionVocab.DETAIL_VALUE_META)
	return values.size() >= 2 and values.all(func(value: Node) -> bool:
		return absf((value as Control).global_position.x - (values[0] as Control).global_position.x) <= EDGE_EPSILON)

func _setting_captions(view: Node) -> Array:
	return _meta_nodes(view, HudProductionVocab.DETAIL_VALUE_META).map(
		func(value: Node) -> String: return String(value.get_meta(HudProductionVocab.DETAIL_VALUE_META)))

## The priority buttons are as wide as their words, the first at the value edge.
func _priority_fits(view: Node) -> bool:
	var cells: Array = []
	for level in HudWorkVocab.WORK_PRIORITY_LEVELS:
		cells.append(_rung(view, level).get_parent() as Control)
	var picker := _meta_nodes(view, HudProductionVocab.DETAIL_VALUE_META)[0] as Control
	return cells.all(func(cell: Control) -> bool: return is_equal_approx(cell.size.x, cell.get_combined_minimum_size().x)) \
		and absf((cells[0] as Control).global_position.x - picker.global_position.x) <= EDGE_EPSILON \
		and (cells.back() as Control).get_global_rect().end.x < picker.global_position.x + HudProductionVocab.GOOD_CONTENT_WIDTH * 0.5

func _detail_case(tag: String, name: String, order: Dictionary, expected: Array, dot: StringName,
		frame: String = "", auto: bool = false) -> ProductionPlaceView:
	var band := _place_band([order])
	(band["bench"] as Dictionary)[HudCraftingVocab.BENCH_AUTO_KEY] = auto
	var view := await _show_band(band)
	view.reset_state()
	_controller().render()
	await h._settle()
	var key: String = ProductionPlaceView._order_keys([order])[0]
	var row := _by_meta(view, HudProductionVocab.ROW_KEY_META, key) as Control
	var tip := _dot_tip(row)
	await _press(row)
	await h._settle()
	row = _by_meta(view, HudProductionVocab.ROW_KEY_META, key) as Control
	var status := _open_status(view)
	h._assert_hud("%s detail, %s: one line a reason, each with its dot, worst first (%s)" % [tag, name, status], status == expected)
	var words := PackedStringArray()
	for entry in status:
		words.append(String(entry[0]))
	h._assert_hud("%s detail, %s: the lines are the dot's hover, and the closed dot reads %s" % [tag, name, dot],
		HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(words) == tip and tip == ProductionOrderRow.dot_tip(order)
			and _dot_state(row) == dot)
	var rule := _meta_nodes(view, HudProductionVocab.SECTION_RULE_META)
	var values := _meta_nodes(view, HudProductionVocab.DETAIL_VALUE_META)
	h._assert_hud("%s detail, %s: a rule between the state and the settings, whose values share one left edge (%s)" % [tag, name, _setting_captions(view)],
		not rule.is_empty() and _values_align(view)
			and (rule[0] as Control).global_position.y < (values[0] as Control).global_position.y)
	h._assert_hud("%s detail, %s: the priority buttons do not stretch" % [tag, name], _priority_fits(view))
	if frame != "":
		await h._save("production_detail_%s_%s" % [frame, tag])
	return view

func _order_detail_states() -> void:
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var danger := HudCraftingVocab.SEVERITY_DANGER
	var neutral := HudCraftingVocab.SEVERITY_NEUTRAL
	var recipe := CraftingFixtures.SPEARS_FLINT_RECIPE
	var working := {"rate_per_turn": ROW_FIXTURE_RATE, "crew_by_hand": 1, "crew_cap": 1}
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		var short_hands: Dictionary = _fx._order(recipe, 6, 0, 0.0, false, DOT_HANDS, neutral,
			{"short_to_finish": DETAIL_SHORT})
		var view := await _detail_case(tag, "short and no hands", short_hands,
			[[DETAIL_SHORT_WORDS, ProductionStates.SHORT_INPUT], [DOT_HANDS, ProductionStates.SHORT_HANDS]],
			ProductionStates.SHORT_INPUT, "short")
		h._assert_hud("%s detail: nobody and no seat draws no crew marks" % tag,
			_meta_nodes(view, HudWorkVocab.CREW_SPLIT_META).is_empty())
		await _detail_case(tag, "hands only", _fx._order(recipe, 6, 0, 0.0, false, DOT_HANDS, neutral),
			[[DOT_HANDS, ProductionStates.SHORT_HANDS]], ProductionStates.SHORT_HANDS)
		view = await _detail_case(tag, "tool missing", _fx._order(recipe, 6, 0, 0.0, false, DETAIL_NO_TOOL, danger,
			{"auto": true}), [[DETAIL_NO_TOOL, ProductionStates.SHORT_INPUT]], ProductionStates.SHORT_INPUT, "", true)
		var skip := _by_meta(view, HudCraftingVocab.AUTO_SKIP_META, true) as Control
		var last_line := _meta_nodes(view, HudProductionVocab.DETAIL_STATUS_META).back() as Control
		var rule := _meta_nodes(view, HudProductionVocab.SECTION_RULE_META)[0] as Control
		h._assert_hud("%s detail: Skip stands on its own line at the end of the state block" % tag,
			skip != null and skip.global_position.y >= last_line.get_global_rect().end.y - EDGE_EPSILON
				and skip.get_global_rect().end.y <= rule.global_position.y + EDGE_EPSILON)
		var several: Dictionary = _fx._order(recipe, 6, 0, 0.0, false, "%s · %s" % [DETAIL_NO_TOOL, DETAIL_SHORT_WORDS], danger, {
			"blocked_reasons": [DETAIL_NO_TOOL, DETAIL_SHORT_WORDS],
			"short_to_finish": DETAIL_SHORT + [{"material_id": "fibre", "short": 1.0}]})
		view = await _detail_case(tag, "a tool and two materials", several, [[DETAIL_NO_TOOL, ProductionStates.SHORT_INPUT],
			[DETAIL_SHORT_WORDS, ProductionStates.SHORT_INPUT], ["Short 1.0 fibre", ProductionStates.SHORT_INPUT]],
			ProductionStates.SHORT_INPUT, "several")
		var block := _open_block(view)
		h._assert_hud("%s detail: the open row's edge stands clear of its grip" % tag,
			(block.get_theme_stylebox("panel") as StyleBoxFlat).expand_margin_left > HudProductionVocab.OPEN_BLOCK_EDGE_WIDTH
				and HudProductionVocab.OPEN_BLOCK_REACH < HudProductionVocab.GROUP_INDENT)
		var turns := ProductionOrderRow.working_words(ProductionOrderRow.turns_left(_fx._order(recipe, 4, 1, 0.0, true, "", "", working)))
		var full: Dictionary = _fx._order(recipe, 4, 1, 0.0, true, "", "", working.merged({"crew_cap": 3, "output_grade": "good",
			"drawn_inputs": [{"material_id": "wood", "amount": CraftingFixtures.SPEARS_DRAWN_WOOD}], "lent_to_hunt": DETAIL_LENT,
			"auto": true, "by_chief": true, "purpose": HudCraftingVocab.ORDER_PURPOSE_SPARE,
			"priority": HudWorkVocab.WORK_PRIORITY_LOW}, true))
		view = await _detail_case(tag, "working, every row", full, [[turns, ProductionStates.WORKING]],
			ProductionStates.WORKING, "full")
		h._assert_hud("%s detail: every optional row, captioned (%s)" % [tag, _setting_captions(view)],
			_setting_captions(view) == [HudProductionVocab.DETAIL_PRIORITY, HudProductionVocab.DETAIL_CRAFTERS,
				HudProductionVocab.DETAIL_RECIPE, HudProductionVocab.DETAIL_GRADE, HudProductionVocab.DETAIL_SET_ASIDE,
				HudProductionVocab.DETAIL_LENT, HudProductionVocab.DETAIL_SPARE_CAPTION])
		var marks := _meta_nodes(view, HudWorkVocab.CREW_SPLIT_META)
		var crew_words := (marks[0] as Control).get_parent().get_child(0) as Label if marks.size() == 1 else null
		h._assert_hud("%s detail: the crafters read in words, then the marks" % tag, crew_words != null
			and crew_words.text == HudProductionVocab.DETAIL_CREW_BY_HAND_FORMAT % 1
			and (marks[0] as Control).get_index() == 1)
		var coming: Dictionary = _fx._order(recipe, 6, 0, 0.0, false, "", "", working.merged({"short_to_finish": DETAIL_SHORT}))
		await _detail_case(tag, "working with a coming shortage", coming,
			[[ProductionOrderRow.working_words(ProductionOrderRow.turns_left(coming)), ProductionStates.WORKING],
				[DETAIL_SHORT_WORDS, ProductionStates.SHORT_HANDS]], ProductionStates.WORKING)
		await _detail_case(tag, "queued", _fx._order(recipe, 6, 0, 0.0, false),
			[[HudProductionVocab.STATE_TIP_QUEUED, ProductionStates.QUEUED]], ProductionStates.QUEUED, "queued")
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	_leave_clean()

# ---- the groups' indent -------------------------------------------------------------------------------------------

func _group_indent_states() -> void:
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	for canvas in FLOW_CANVASES:
		var tag := "%dx%d" % [canvas.x, canvas.y]
		h._canvas_size = canvas
		var band := _pband(true)
		var view := await _show_band(band)
		view.reset_state()
		_controller().render()
		await h._settle()
		var keys := ProductionPlaceView._order_keys((band["bench"] as Dictionary)["orders"])
		var kit_key := ProductionPlaceView._kit_key(CraftingFixtures.KIT_ORDER_ID)
		h._assert_hud("%s indent: rows at level %d in %.0f px" % [tag, view.level, view.content_width],
			view.level == HudProductionVocab.ROW_LEVEL_FULL)
		await h._save("production_groups_%s" % tag)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))
		await h._settle()
		var heads := _level_heads(view)
		var list_left: float = (heads[0] as Control).global_position.x
		var list_right: float = (heads[0] as Control).get_global_rect().end.x
		var inset := list_left + HudProductionVocab.GROUP_INDENT
		var rows: Array = []
		for key in _row_keys_in_order(view):
			rows.append(_by_meta(view, HudProductionVocab.ROW_KEY_META, key) as Control)
		var part := _by_meta(view, HudCraftingVocab.KIT_ORDER_PART_META, CraftingFixtures.KIT_PART_SPEARS_INDEX) as Control
		rows.append(part)
		var pill := _by_meta(view, HudProductionVocab.DROP_PILL_META, true) as Control
		h._assert_hud("%s indent: rows, a kit's parts, the opened block and the pill step in under their heading" % tag,
			rows.all(func(row: Control) -> bool: return absf(row.global_position.x - inset) <= EDGE_EPSILON)
				and absf(_open_block(view).global_position.x - inset) <= EDGE_EPSILON
				and absf(pill.global_position.x - inset) <= EDGE_EPSILON)
		var aligned := rows.all(func(row: Control) -> bool:
			for cell in [HudProductionVocab.CELL_BAR, HudProductionVocab.CELL_COUNT, HudProductionVocab.CELL_UP,
					HudProductionVocab.CELL_REMOVE]:
				if absf(_row_cell(row, cell).global_position.x - _row_cell(rows[0], cell).global_position.x) > EDGE_EPSILON:
					return false
			return absf(row.get_global_rect().end.x - list_right) <= EDGE_EPSILON)
		h._assert_hud("%s indent: the right-hand columns keep their places at the list's edge" % tag, aligned)
		var trimmed: Array = []
		for row in rows:
			var name_label := _row_cell(row, HudProductionVocab.CELL_NAME).find_children("*", "Label", true, false)[0] as Label
			if ProductionOrderRow._words_width(name_label.text, HudProductionVocab.BODY_FONT_SIZE) > name_label.size.x + EDGE_EPSILON:
				trimmed.append(name_label.text)
		h._assert_hud("%s indent: no name is trimmed and every row keeps its icon (%s)" % [tag, trimmed],
			trimmed.is_empty() and rows.all(func(row: Control) -> bool: return _row_cell(row, HudProductionVocab.CELL_ICON) != null))
		await h._save("production_groups_open_kit_%s" % tag)
		await _press(_by_meta(view, HudProductionVocab.ROW_KEY_META, kit_key))

		# a drop on a heading lands in its group, the line set in with the rows
		var mover := _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
		var normal_head := (_level_heads(view)[1] as Control).get_global_rect()
		var on_head := Vector2(normal_head.position.x + normal_head.size.x * 0.5, normal_head.get_center().y)
		var recording := _begin_lines()
		await _drag_begin(_press_point(mover), on_head)
		await _drag_over(on_head)
		var line := _drop_line(view)
		h._assert_hud("%s indent: the insertion line is set in with the rows" % tag, line.visible
			and absf(line.global_position.x - inset) <= EDGE_EPSILON
			and absf(line.get_global_rect().end.x - list_right) <= EDGE_EPSILON)
		_drag_drop(on_head)
		await _drag_end(on_head)
		var lines: Array = _end_lines(recording)
		var head_of_line := "bench_move %d %d" % [HudConst.PLAYER_FACTION_ID, int(band["band_id"])]
		h._assert_hud("%s indent: a drop on the Normal heading lands in Normal (%s)" % [tag, lines],
			lines == ["%s order 0 priority normal place 0" % head_of_line])
		view = await _show_band(band)
		mover = _by_meta(view, HudProductionVocab.ROW_KEY_META, keys[0]) as Control
		var low_head := (_level_heads(view)[2] as Control).get_global_rect()
		lines = await _drag_lines(_press_point(mover), Vector2(low_head.position.x + low_head.size.x * 0.5, low_head.get_center().y))
		h._assert_hud("%s indent: a drop on the empty Low heading lands in Low (%s)" % [tag, lines],
			lines == ["%s order 0 priority low place 0" % head_of_line])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	_leave_clean()


# ---- the benches list's Auto switch (#1222) --------------------------------------------------------------

const AUTO_CARD_BANDS := 4
const AUTO_CARD_ON_INDEX := 3      # the idle bench, so its card says why Auto made nothing
const AUTO_CARD_REASON := "short of hide"
const AUTO_CARD_FLIPPED_INDEX := 0

## Each card of the whole-people list wears its band's Auto switch: a real press sends THAT band's `bench_auto` with the state
## flipped and opens nothing; an idle bench with Auto on says why in place of "Idle".
func _bench_card_auto_states() -> void:
	_set_channel(OverlayChannels.PRODUCTION_KEY)
	var bands := _bands(AUTO_CARD_BANDS)
	var on_bench: Dictionary = (bands[AUTO_CARD_ON_INDEX] as Dictionary)["bench"]
	on_bench[HudCraftingVocab.BENCH_AUTO_KEY] = true
	on_bench[HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY] = AUTO_CARD_REASON
	_feed(bands)
	h._hud.production()._set_scope(ProductionScope.whole())
	h._hud.production()._picked = ""
	await h._settle()
	var list := _controller().bench_list()
	var switches: Array = []
	for card in _cards_of(list):
		switches.append(_by_meta_any(card, HudCraftingVocab.BENCH_AUTO_SWITCH_META))
	h._assert_hud("a frame of four benches: every card wears an Auto switch", switches.size() == AUTO_CARD_BANDS \
		and not switches.has(null))
	var lit := switches.filter(func(sw: Control) -> bool: return bool(sw.get_meta(HudCraftingVocab.BENCH_AUTO_SWITCH_META)))
	h._assert_hud("…and exactly one of them is on (%d)" % lit.size(), lit.size() == 1)
	h._assert_hud("an idle bench with Auto on says why, in place of the bare Idle",
		_find_text(list, HudCraftingVocab.AUTO_WAIT_FORMAT % AUTO_CARD_REASON))
	h._assert_hud("…so the bare Idle is not on any card of this frame", not _find_text(list, HudProductionVocab.STATE_IDLE))
	await h._save("production_bench_card_auto")
	var opened: Array = []
	var made: Array = []
	var open_tap := func(entity: int) -> void: opened.append(entity)
	var make_tap := func(entity: int) -> void: made.append(entity)
	list.place_opened.connect(open_tap)
	list.make_opened.connect(make_tap)
	var flipped := _by_meta_any(_card_for(list, FIRST_ENTITY + AUTO_CARD_FLIPPED_INDEX), HudCraftingVocab.BENCH_AUTO_SWITCH_META)
	var band_id := int((bands[AUTO_CARD_FLIPPED_INDEX] as Dictionary)["band_id"])
	var faction := int((bands[AUTO_CARD_FLIPPED_INDEX] as Dictionary).get("faction", HudConst.PLAYER_FACTION_ID))
	var lines := await _lines_from(flipped)
	h._assert_hud("a real press on one card's switch sends that band's id and the flipped state (%s)" % [lines],
		lines == ["bench_auto %d %d on" % [faction, band_id]])
	var off_band := bands[AUTO_CARD_ON_INDEX] as Dictionary
	var off_lines := await _lines_from(_by_meta_any(_card_for(list, FIRST_ENTITY + AUTO_CARD_ON_INDEX), HudCraftingVocab.BENCH_AUTO_SWITCH_META))
	h._assert_hud("…and a switch that is on asks for off, for its own band (%s)" % [off_lines],
		off_lines == ["bench_auto %d %d off" % [int(off_band.get("faction", HudConst.PLAYER_FACTION_ID)), int(off_band["band_id"])]])
	h._assert_hud("…and nothing else on the card fires: no page opened, no Make (%s / %s)" % [opened, made],
		opened.is_empty() and made.is_empty() and list.visible)
	list.place_opened.disconnect(open_tap)
	list.make_opened.disconnect(make_tap)
	_assert_names_fully_drawn(list, bands, "wide")
	# The narrowest the harness runs: the switch stays inside its card.
	var original: Vector2i = h._canvas_size
	h._canvas_size = Vector2i(1280, 720)
	await h._settle()
	var inside := true
	for card in _cards_of(list):
		var sw := _by_meta_any(card, HudCraftingVocab.BENCH_AUTO_SWITCH_META)
		inside = inside and sw != null and (card as Control).get_global_rect().encloses(sw.get_global_rect())
	h._assert_hud("at the narrowest width every switch is inside its card", inside)
	_assert_names_fully_drawn(list, bands, "narrow")
	await h._save("production_bench_card_auto_narrow")
	h._canvas_size = original
	await h._settle()

func _card_for(list: Node, entity: int) -> Node:
	for card in _cards_of(list):
		if int(card.get_meta(HudProductionVocab.BENCH_CARD_META)) == entity:
			return card
	return list

## **A NAME IS DRAWN AT THE WIDTH OF ITS TEXT** while there is room, and so is the Auto reason on an idle card. The old assertions asked a
## label's TEXT (`_find_text`) and a switch's rect, neither of which a zero-width label fails; this asks the width it was DRAWN at.
func _assert_names_fully_drawn(list: Node, bands: Array, tag: String) -> void:
	var wanted: Array[String] = []
	for band in bands:
		wanted.append(TribeRoster.band_label(band as Dictionary))
	wanted.append(HudCraftingVocab.AUTO_WAIT_FORMAT % AUTO_CARD_REASON)
	for text in wanted:
		var label := _label_with_text(list, text)
		if label == null:
			h._assert_hud("benches list (%s): `%s` is drawn at all" % [tag, text], false)
			continue
		var font := label.get_theme_font("font")
		var full := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
		h._assert_hud("benches list (%s): `%s` is drawn as wide as its text (%.0f of %.0f px)" % [tag, text, label.size.x, full],
			label.size.x + 1.0 >= full)

func _label_with_text(node: Node, text: String) -> Label:
	if node is Label and (node as Label).text == text and (node as Label).is_visible_in_tree():
		return node as Label
	for child in node.get_children():
		var found := _label_with_text(child, text)
		if found != null:
			return found
	return null
