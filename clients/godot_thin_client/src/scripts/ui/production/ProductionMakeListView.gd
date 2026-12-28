class_name ProductionMakeListView
extends VBoxContainer

## **THE DETAIL PANEL'S "WHAT TO MAKE" PAGE** — everything one band can make, as tiles: a search field first,
## then a row of tabs, Kits, Gear, Bench tools and Materials (the goods rail's own groups, tiles and in-group
## order, over this band's own holdings; a group with nothing in it has no tab). Only the open tab's tiles show,
## without the group's caption; the open tab is remembered for the session (`active_tab`). Only what some recipe or
## kit can produce is listed, so a raw material with no recipe is absent. Within a group what the band can make now comes first and the rest follow greyed, the
## sim's reason on hover. Pressing a tile opens its make step on the same page: a good's recipe picker, a kit's
## picker, or, for a greyed tile, the reason in place of the picker. Back returns to the list with its search
## and scroll kept; Make sends the order and asks the controller to return to the band's page.
##
## **SEARCH LOOKS THROUGH EVERY GROUP.** While the field has text every match shows under its group's caption and no
## tab is lit; clearing it returns to the tab, and pressing a tab clears the search and shows that tab. The body is as
## tall as the tallest tab while not searching (every tile is `MAKE_TILE_HEIGHT`), so switching tabs never resizes the
## card. The tabs sit in this view, so they scroll with the page.
##
## **THE SEARCH FIELD IS NEVER REBUILT.** It is a child of this view for good: a snapshot re-renders the header
## and the body around it, so its text, caret and focus survive. Typing in it is the arbiter's `OWNER_TEXT_ENTRY`
## (`TextEntryFocus`); Esc releases it, and leaving the page does too.

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

## Back was pressed on the list itself (a step's back is handled here).
signal back_requested
## Make on a good: the recipe, how many. The controller names the band.
signal enqueue_requested(recipe_id: String, count: int)
signal kit_enqueue_requested(kit_id: String, kits: int, recipe_ids: Array)
## The page re-rendered itself (a search, a step, a count): the panel holding it fits its height again.
signal fit_requested
## The page's name changed (a step opened or closed): the bench section's heading follows.
signal heading_changed
## An order went out: the controller returns to the band's page.
signal finished

var _band: Dictionary = {}
var _book: ProductionBook = null
var _back_label: String = ""
var _back_mark: Dictionary = {}
var _search_text: String = ""
## The open make step's entry key (`""` for the list), the recipe lit, the good's count, the kit count and picks.
var _step_key: String = ""
var _choice: String = ""
var _count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _kits: int = HudCraftingVocab.KIT_COUNT_MIN
var _picks: Dictionary = {}
## The panel's scroll offset when a step opened, put back when it closes.
var _list_scroll: int = 0

## The open tab, by group head, for the session (`reset_memory` for a harness). `""` is none chosen yet.
static var active_tab: String = ""

static func reset_memory() -> void:
	active_tab = ""

var _header: VBoxContainer = null
var _search: LineEdit = null
var _tabs: HBoxContainer = ProductionWidgets.tab_row()
var _body: VBoxContainer = null
## The width the tile grid has to wrap in, handed in by the controller.
var content_width: float = HudProductionVocab.GOOD_CONTENT_WIDTH

func _init() -> void:
	name = "ProductionMakeListView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header = VBoxContainer.new()
	_header.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	add_child(_header)
	_search = LineEdit.new()
	_search.placeholder_text = HudProductionVocab.MAKE_SEARCH_PLACEHOLDER
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", HudProductionVocab.BODY_FONT_SIZE)
	HudStyle.apply_line_edit(_search)
	SearchGlyph.attach(_search)
	_search.set_meta(HudProductionVocab.MAKE_SEARCH_META, true)
	_search.text_changed.connect(func(text: String) -> void:
		_search_text = text
		_render_body())
	_search.gui_input.connect(_on_search_input)
	add_child(_search)
	_tabs.name = "ProductionMakeTabs"
	add_child(_tabs)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	add_child(_body)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_search.release_focus())

## Esc in the field hands the keyboard back and is spent there; the next Esc goes where it always went.
func _on_search_input(event: InputEvent) -> void:
	if KeyboardArbiter.is_escape_key(event):
		_search.release_focus()
		_search.accept_event()

## The page for `band`. `back_label` names where Back leads from the list.
func render(band: Dictionary, book: ProductionBook, back_label: String, back_mark: Dictionary = {}) -> void:
	_band = band
	_book = book
	_back_label = back_label
	_back_mark = back_mark
	_render_header()
	_render_body()

## Forget everything: the search, the step, the counts. The page is being left.
func reset() -> void:
	_search.release_focus()
	_search_text = ""
	_search.text = ""
	_close_step_state()
	_list_scroll = 0

func is_step_open() -> bool:
	return _step_key != ""

func search_field() -> LineEdit:
	return _search

func tabs() -> HBoxContainer:
	return _tabs

## Whether the search has text: every group shows, no tab lit.
func is_searching() -> bool:
	return _search_text.strip_edges() != ""

## The tab whose tiles show: the player's choice, else the first group. A choice this band has no group for shows the
## first and is kept.
func shown_tab(groups: Array) -> String:
	for group in groups:
		if String((group as Dictionary)[HudProductionVocab.HEAD]) == active_tab:
			return active_tab
	return String((groups[0] as Dictionary)[HudProductionVocab.HEAD]) if not groups.is_empty() else ""

func _close_step_state() -> void:
	_step_key = ""
	_choice = ""
	_count = HudCraftingVocab.MAKE_ORDER_COUNT
	_kits = HudCraftingVocab.KIT_COUNT_MIN
	_picks = {}

# ---- the entries -----------------------------------------------------------------------------------

## The page's groups, `[{head, entries}]` in order: Kits, then the rail's groups. An entry is `{key, kind, name,
## held, sub, icon, can, reason, severity}`; `can` entries come first in each group.
static func groups_of(band: Dictionary, book: ProductionBook) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var kits: Array = []
	for need_variant in ProductionKits.needs_of(band):
		kits.append(_kit_entry(need_variant, band, book))
	if not kits.is_empty():
		out.append({HudProductionVocab.HEAD: HudProductionVocab.SECTION_KITS, "entries": _can_first(kits)})
	for group in ProductionModel.rail_groups([band], book):
		var goods: Array = []
		for good_variant in group[HudProductionVocab.GOODS]:
			var good: Dictionary = good_variant
			var offers: Array = good[HudProductionVocab.GOOD_OFFERS]
			if offers.is_empty():
				continue
			var refusal := ProductionMakePicker.refusal_of(offers)
			goods.append({
				"key": String(good[HudProductionVocab.GOOD_KEY]),
				"kind": String(good[HudProductionVocab.GOOD_KIND]),
				"name": String(good[HudProductionVocab.GOOD_NAME]),
				"held": ProductionRail.held_text(good),
				"sub": "",
				"icon": ProductionWidgets.icon_for(String(good[HudProductionVocab.GOOD_ID])),
				"can": ProductionMakePicker.any_queueable(offers),
				"reason": String(refusal.get(HudCraftingVocab.OFFER_REASON_KEY, "")),
				"severity": String(refusal.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
			})
		if not goods.is_empty():
			out.append({HudProductionVocab.HEAD: String(group[HudProductionVocab.HEAD]), "entries": _can_first(goods)})
	return out

static func _kit_entry(need: Dictionary, band: Dictionary, book: ProductionBook) -> Dictionary:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var state := ProductionKits.state_of(need, band, book)
	var plan := ProductionKits.plan(need, band, book, HudCraftingVocab.KIT_COUNT_MIN, {})
	var reason := ""
	var severity := ""
	if not bool(plan["startable"]):
		for item in plan["items"]:
			if String((item as Dictionary)["reason"]) != "":
				reason = String((item as Dictionary)["reason"])
				severity = String((item as Dictionary)["severity"])
				break
	var used := int(state["people_total"]) > 0
	return {
		"key": HudProductionVocab.KIT_KEY_PREFIX + kit_id,
		"kind": HudProductionVocab.KIND_KIT,
		"name": ProductionKits.kit_name(need, kit_id),
		"held": HudProductionVocab.KIT_TILE_HELD_FORMAT % [int(state["people_equipped"]), int(state["people_total"])] \
			if used else HudProductionVocab.KIT_TILE_HELD_NONE,
		"sub": "" if used else HudProductionVocab.KIT_TILE_NOT_USED,
		"icon": kit_icon(kit_id, need),
		"can": bool(plan["startable"]),
		"reason": reason,
		"severity": severity,
		"kit_id": kit_id,
	}

## The kit's own mark where it has one, else its job's, else the generic satchel (the outfitting card's order).
static func kit_icon(kit_id: String, need: Dictionary) -> Texture2D:
	var mark := HudSprites.for_mark_optional(String(HudLoadoutVocab.KIT_MARKS.get(kit_id, "")))
	if mark != null:
		return mark
	var jobs: Array = need.get(HudCraftingVocab.KIT_NEED_JOBS_KEY, [])
	var job := String(jobs[0]) if jobs.size() == 1 else ""
	return HudSprites.for_mark(String(HudComposeVocab.KIT_JOB_MARKS.get(job, HudComposeVocab.KIT_JOB_MARK_FALLBACK)))

## The entries the band can make now first, then the rest; each side keeps its order.
static func _can_first(entries: Array) -> Array:
	var now: Array = []
	var later: Array = []
	for entry in entries:
		(now if bool((entry as Dictionary)["can"]) else later).append(entry)
	return now + later

static func matches(entry: Dictionary, query: String) -> bool:
	var needle := query.strip_edges().to_lower()
	return needle == "" or String(entry["name"]).to_lower().contains(needle)

func _entry_for(key: String) -> Dictionary:
	for group in groups_of(_band, _book):
		for entry in group["entries"]:
			if String((entry as Dictionary)["key"]) == key:
				return entry
	return {}

# ---- rendering -------------------------------------------------------------------------------------

func _clear(container: Node) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

func _render_header() -> void:
	_clear(_header)
	var label := HudProductionVocab.MAKE_LIST_TITLE if _step_key != "" else _back_label
	if label != "":
		_header.add_child(ProductionWidgets.back_button(label, _on_back, {} if _step_key != "" else _back_mark))

## **WHAT THE BENCH SECTION'S HEADING SAYS** while this page shows: "What to make", or the good being made once a
## tile's step is open. The heading replaces the page's own title, so the page prints none.
func heading_text() -> String:
	if _step_key != "":
		var entry := _entry_for(_step_key)
		if not entry.is_empty():
			return String(entry["name"])
	return HudProductionVocab.MAKE_LIST_TITLE

## The mark for that heading: the good's own art while a step is open, none on the list.
func heading_texture() -> Texture2D:
	if _step_key != "":
		var entry := _entry_for(_step_key)
		if not entry.is_empty():
			return entry["icon"]
	return null

func _on_back() -> void:
	if _step_key == "":
		back_requested.emit()
		return
	_close_step_state()
	_render_header()
	_render_body()
	heading_changed.emit()
	_restore_scroll.call_deferred()

func _render_body() -> void:
	if _book == null:
		return
	_render_body_content()
	fit_requested.emit()

func _render_body_content() -> void:
	_search.visible = _step_key == ""
	_tabs.visible = _step_key == ""
	_clear(_body)
	_body.custom_minimum_size.y = 0.0
	if _step_key != "":
		var entry := _entry_for(_step_key)
		if entry.is_empty():
			_close_step_state()
			_render_header()
			_search.visible = true
			_tabs.visible = true
		else:
			_body.add_child(_step(entry))
			return
	var groups := groups_of(_band, _book)
	var searching := is_searching()
	var open_tab := shown_tab(groups)
	_render_tabs(groups, "" if searching else open_tab)
	_body.custom_minimum_size.y = 0.0 if searching else _tallest_tab(groups)
	var shown := 0
	for group in groups:
		var head := String(group[HudProductionVocab.HEAD])
		if not searching and head != open_tab:
			continue
		var tiles: Array = []
		for entry in group["entries"]:
			if matches(entry, _search_text):
				tiles.append(entry)
		if tiles.is_empty():
			continue
		shown += tiles.size()
		_body.add_child(_group(head, tiles, searching))
	if shown == 0:
		_body.add_child(ProductionWidgets.note(HudProductionVocab.MAKE_NO_MATCH))

## One tab per group; `lit` is the open one (`""` while searching).
func _render_tabs(groups: Array, lit: String) -> void:
	_clear(_tabs)
	for group in groups:
		var head := String((group as Dictionary)[HudProductionVocab.HEAD])
		_tabs.add_child(ProductionWidgets.tab(head, head, String(HudProductionVocab.GROUP_TAB_MARKS.get(head, "")),
			head == lit, _choose_tab.bind(head)))

## A tab was pressed: it clears the search and shows that tab.
func _choose_tab(head: String) -> void:
	active_tab = head
	if _search_text != "":
		_search_text = ""
		_search.text = ""
		_search.release_focus()
	_render_body()

## The height of the tallest tab's tiles: rows of `MAKE_TILE_HEIGHT` as the page's width wraps them.
func _tallest_tab(groups: Array) -> float:
	var width := custom_minimum_size.x if custom_minimum_size.x > 0.0 else content_width
	var step := HudProductionVocab.TILE_MIN_WIDTH + HudProductionVocab.TILE_SEPARATION
	var columns := maxi(int(floorf((width + HudProductionVocab.TILE_SEPARATION) / step)), 1)
	var most := 0
	for group in groups:
		most = maxi(most, ((group as Dictionary)["entries"] as Array).size())
	var rows := ceili(float(most) / float(columns))
	if rows <= 0:
		return 0.0
	return rows * HudProductionVocab.MAKE_TILE_HEIGHT + (rows - 1) * HudProductionVocab.TILE_SEPARATION

func _group(head: String, entries: Array, captioned: bool) -> Control:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.set_meta(HudProductionVocab.MAKE_GROUP_META, head)
	if captioned:
		section.add_child(ProductionWidgets.cap(head))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", HudProductionVocab.TILE_SEPARATION)
	flow.add_theme_constant_override("v_separation", HudProductionVocab.TILE_SEPARATION)
	for entry_variant in entries:
		flow.add_child(_tile(entry_variant))
	section.add_child(flow)
	return section

func _tile(entry: Dictionary) -> Control:
	var key := String(entry["key"])
	var can := bool(entry["can"])
	var tile := ProductionWidgets.tile(String(entry["name"]), String(entry["held"]), "", false,
		String(entry["name"]) if can else String(entry["reason"]),
		func() -> void: _open_step.call_deferred(key),
		HudStyle.INK, entry["icon"], String(entry["sub"]))
	tile.custom_minimum_size = Vector2(HudProductionVocab.TILE_MIN_WIDTH, HudProductionVocab.MAKE_TILE_HEIGHT)
	tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tile.set_meta(HudProductionVocab.MAKE_TILE_META, key)
	if not can:
		tile.modulate.a = HudProductionVocab.MAKE_GREYED_ALPHA
	return tile

# ---- the make step ---------------------------------------------------------------------------------

func _open_step(key: String) -> void:
	_list_scroll = _scroll_offset()
	_close_step_state()
	_step_key = key
	_render_header()
	_render_body()
	heading_changed.emit()

func _scroll_offset() -> int:
	var scroller := _scroller()
	return scroller.scroll_vertical if scroller != null else 0

func _scroller() -> ScrollContainer:
	var node: Node = get_parent()
	while node != null and not (node is ScrollContainer):
		node = node.get_parent()
	return node as ScrollContainer

func _restore_scroll() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var scroller := _scroller()
	if scroller != null and _step_key == "":
		scroller.scroll_vertical = _list_scroll

func _step(entry: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	column.set_meta(HudProductionVocab.MAKE_STEP_META, String(entry["key"]))
	if not bool(entry["can"]):
		var ink: Color = HudCraftingVocab.REASON_COLORS.get(String(entry["severity"]), HudCraftingVocab.REASON_COLOR_QUIET)
		var why := ProductionWidgets.note(String(entry["reason"]), ink)
		column.add_child(why)
		return column
	if String(entry["kind"]) == HudProductionVocab.KIND_KIT:
		column.add_child(_kit_picker(String(entry["kit_id"])))
	else:
		column.add_child(_good_picker(entry))
	return column

func _good_picker(entry: Dictionary) -> Control:
	var good_id := String(entry["key"]).trim_prefix(HudProductionVocab.MATERIAL_KEY_PREFIX)
	var offers := ProductionMakePicker.offers_for(_band, good_id, _book)
	if not ProductionMakePicker.choice_is_queueable(offers, _choice):
		_choice = ProductionMakePicker.default_choice(offers)
	return ProductionMakePicker.build(String(entry["name"]), offers, _book, _choice, _count, true,
		func(recipe_id: String) -> void: _choice = recipe_id,
		func(count: int) -> void:
			_count = count
			_render_body(),
		func() -> void:
			var chosen := _choice
			var count := _count
			if chosen != "":
				enqueue_requested.emit(chosen, count)
				finished.emit(),
		func() -> void: _on_back(),
		HudProductionVocab.MAKE_LABEL, entry["icon"], String(entry["held"]))

func _kit_picker(kit_id: String) -> Control:
	var need := ProductionKits.need_in(_band, kit_id)
	return ProductionKitSection.picker(need, _band, _book, _kits, _picks, {
		"count": func(count: int) -> void:
			_kits = maxi(count, HudCraftingVocab.KIT_COUNT_MIN)
			_render_body(),
		"pick": func(item_id: String, recipe_id: String) -> void:
			_picks[item_id] = recipe_id
			_render_body(),
		"start": func(id: String, kits: int, recipe_ids: Array) -> void:
			if not recipe_ids.is_empty():
				kit_enqueue_requested.emit(id, kits, recipe_ids)
				finished.emit(),
		"cancel": func() -> void: _on_back(),
	})
