class_name ProductionController
extends RefCounted

## **THE PRODUCTION OVERLAY'S CONTROLLER** — ONE menu (`ProductionMenu`: the bar, a Goods on hand section and a
## bench section), a work surface on the panel stage: its tab is held exactly while the Production channel is the
## active overlay.
##
## **ONE SWITCH, NO SECOND FLAG.** `note_channel` is told the active overlay key; the group is open iff that
## key's registry row says `"panels": true` (`OverlayChannels.brings_panels`). Nothing here names the
## channel. Closing is a REQUEST (`close_requested`): the owner clears the overlay, the overlay's own
## legend signal comes back through `note_channel`, and the tab goes. So the picker, the menu's ✕ and the
## stage's Close and Esc all close it the one way, and the map and the tab cannot disagree about whether it is open.
## With another tab in front, the channel, the map's outlines and the scope all stay as they are.
##
## **IT NEVER TOUCHES THE MAP'S VIEW.** Nothing pans, zooms or recentres when it opens or closes; the two
## sets it pushes (`focus_changed`) are only which hexes to ring.
##
## **THE ROOM IS THE STAGE'S** (`StageController.region`, the stage rect under its strip), which keeps the menu
## clear of the band dock, event bar, selection card, minimap and turn orb without naming any. The menu stands at
## the region's left edge at its own width, so the map stays open beside it. Layout arithmetic is `ProductionLayout`;
## the widgets are the `Production*` views, which this class feeds and never reaches into.
##
## **THE BENCH'S VERBS** leave as payload dictionaries, so `Main`'s
## `_on_hud_bench_*` formatting is the one it always was. Each names the band whose place is open, by its durable
## `band_id`; nothing goes out for a count below one or an order index the server would refuse.

## The menu's ✕ / the stage's Close or Esc / a launcher pressed again: clear the overlay.
signal close_requested
## A launcher (the band header's ⚒, the tribe page's ⚒, an order's kit clause) asks for the overlay to be turned on;
## `Main` answers by switching the map's channel, and `note_channel` then lands on the launched scope.
signal open_requested
## The bands making the picked good and the open bench's band entity (`-1` for none), for the map's rings.
signal focus_changed(making_entities: Array, open_entity: int)
## `bench_enqueue <faction> <band> recipe <id> count <n>` — payload { faction, band_id, recipe_id, count }.
signal bench_enqueue_requested(payload: Dictionary)
## `bench_order_count … order <i> count <n>` — { faction, band_id, order, count }.
signal bench_order_count_requested(payload: Dictionary)
## `bench_remove … order <i>` — { faction, band_id, order }.
signal bench_remove_requested(payload: Dictionary)
## `bench_raise … order <i>` — { faction, band_id, order }, never index 0.
signal bench_raise_requested(payload: Dictionary)
## `bench_priority … order <i> high|normal|low` — { faction, band_id, order, level }.
signal bench_priority_requested(payload: Dictionary)
## `bench_auto … on|off` — { faction, band_id, on }.
signal bench_auto_requested(payload: Dictionary)
## `bench_auto_skip …` — { faction, band_id }.
signal bench_auto_skip_requested(payload: Dictionary)
## `bench_enqueue_kit … kit <id> kits <n> recipe <id> …` — { faction, band_id, kit_id, kits, recipe_ids }.
signal bench_enqueue_kit_requested(payload: Dictionary)
## `bench_remove_kit … kit_order <id>` — { faction, band_id, kit_order }.
signal bench_remove_kit_requested(payload: Dictionary)
## `bench_raise_kit … kit_order <id>` — { faction, band_id, kit_order }.
signal bench_raise_kit_requested(payload: Dictionary)
## `bench_kit_count … kit_order <id> count <n>` — { faction, band_id, kit_order, count }.
signal bench_kit_count_requested(payload: Dictionary)
## `bench_move … (order <i> | kit_order <id>) priority <level> place <k>` — { faction, band_id, order | kit_order,
## level, place }: a unit dropped into a priority group.
signal bench_move_requested(payload: Dictionary)

const NO_ENTITY := -1
const ROOM_NAME := "ProductionRoom"

## The node the stage holds: it covers the stage's region, and its `refit` is what keeps the stage from centring it.
class Room extends Control:
	var on_refit: Callable = Callable()

	func refit() -> void:
		if on_refit.is_valid():
			on_refit.call()

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _stage: StageController = null
## The selected unit, asked for at the moment the overlay opens (`Hud._selection.unit()`).
var _selected_unit: Callable = Callable()

var _book: ProductionBook = ProductionBook.new()
var _active: bool = false
var _scope: Dictionary = ProductionScope.whole()
var _fold_open: bool = false
var _picked: String = ""
var _open_entity: int = NO_ENTITY
## The scope a launcher asked for while the overlay was still off; consumed by the opening that follows.
var _launch_scope: Dictionary = {}

var _room: Room = null
## Whether the tab was the one in front at the stage's last change: coming forward renders.
var _was_in_front: bool = false
var _strip: ProductionStrip = null
var _menu: ProductionMenu = null
var _rail: ProductionRail = null
var _good_view: ProductionGoodView = null
var _place_view: ProductionPlaceView = null
var _bench_list: ProductionBenchListView = null
var _make_view: ProductionMakeListView = null
## A band's "What to make" page is open: for which band, and whether it was reached from a benches-list card.
var _make_open: bool = false
var _make_entity: int = NO_ENTITY
var _make_from_card: bool = false
var _last_rects: Dictionary = {}
## A Make just sent and not yet seen on the published bench: `{entity, recipe, before, kits, until}`, or `{}`.
var _expected: Dictionary = {}
## The step the bench section's back link takes; set by `_back_for` on every render.
var _back_action: Callable = Callable()
## The mark the back link wears (its target's), set with `_back_action`.
var _back_mark: Dictionary = {}
## Where a place was opened from, one level: `{scope, picked, label, mark}`, or `{}`.
var _return: Dictionary = {}

func setup(host: Node, floating_room: Control, band_labor: HudBandLaborState, stage: StageController,
		selected_unit: Callable, herd_label_for_id: Callable = Callable()) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_selected_unit = selected_unit
	_room = Room.new()
	_room.on_refit = refit
	_room.name = ROOM_NAME
	# The room is only a coordinate frame and a bound: a click on it is a click on the map behind it.
	_room.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_room.visible = false
	floating_room.add_child(_room)
	_stage.changed.connect(_on_stage_changed)
	_build_panels()
	_place_view.herd_label_for_id = herd_label_for_id

func _build_panels() -> void:
	_menu = ProductionMenu.new()
	_menu.room_bounds = _room
	_room.add_child(_menu)
	_strip = ProductionStrip.new()
	_strip.scope_chosen.connect(_on_scope_chosen)
	_strip.walked.connect(_on_walked)
	_strip.fold_toggled.connect(_on_fold_toggled)
	_strip.close_requested.connect(request_close)
	_strip.stepped.connect(_on_running_out_stepped)
	_menu.mount_bar(_strip)

	_rail = ProductionRail.new()
	_rail.good_picked.connect(_on_good_picked)
	_menu.mount_goods(_rail)
	_menu.mount_goods_tabs(_rail.tabs())
	_menu.fold_toggled.connect(render)

	var holder := VBoxContainer.new()
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_good_view = ProductionGoodView.new()
	_good_view.place_opened.connect(_on_place_opened)
	_good_view.make_requested.connect(_on_make)
	_good_view.view_changed.connect(render)
	_good_view.made_on_band.connect(_on_place_opened)
	_good_view.tab_changed.connect(func() -> void: _menu.bench_scroll().scroll_vertical = 0)
	_menu.mount_bench_header(_good_view.header)
	_menu.mount_bench_footer(_good_view.footer)
	_good_view.back_requested.connect(_on_back_requested)
	holder.add_child(_good_view)
	_bench_list = ProductionBenchListView.new()
	_bench_list.place_opened.connect(_on_place_opened)
	_bench_list.make_opened.connect(_on_make_opened_from_card)
	_bench_list.auto_requested.connect(_on_auto_from_card)
	_bench_list.tribe_opened.connect(func(tribe_id: int) -> void: _set_scope(ProductionScope.of_tribe(tribe_id)))
	holder.add_child(_bench_list)
	_place_view = ProductionPlaceView.new()
	_place_view.back_requested.connect(_on_back_requested)
	_place_view.view_changed.connect(render)
	_place_view.reveal_requested.connect(func() -> void: _menu.reveal_bench(_place_view.lit_row))
	_place_view.enqueue_requested.connect(_on_enqueue)
	_place_view.order_count_changed.connect(_on_order_count)
	_place_view.order_remove_requested.connect(_on_order_remove)
	_place_view.order_raise_requested.connect(_on_order_raise)
	_place_view.priority_requested.connect(_on_priority)
	_place_view.auto_requested.connect(_on_auto)
	_place_view.auto_skip_requested.connect(_on_auto_skip)
	_place_view.make_list_requested.connect(_on_make_list_requested)
	_place_view.kit_remove_requested.connect(_on_kit_remove)
	_place_view.kit_raise_requested.connect(_on_kit_raise)
	_place_view.kit_count_changed.connect(_on_kit_count)
	_place_view.move_requested.connect(_on_move)
	holder.add_child(_place_view)
	_make_view = ProductionMakeListView.new()
	_make_view.back_requested.connect(_on_back_requested)
	_make_view.enqueue_requested.connect(_on_enqueue)
	_make_view.kit_enqueue_requested.connect(_on_kit_enqueue)
	_make_view.finished.connect(_on_make_finished)
	_make_view.fit_requested.connect(_menu.refit)
	_make_view.heading_changed.connect(_on_make_heading_changed)
	holder.add_child(_make_view)
	_menu.mount_bench(holder)

# ---- the one switch ---------------------------------------------------------------------------------

## The active overlay key changed (or was re-stated). Open iff its row brings panels.
func note_channel(key: String) -> void:
	var now_open := OverlayChannels.brings_panels(key)
	if now_open == _active:
		return
	_active = now_open
	_menu.close_goods_page()
	if _active:
		_open_on_selection()
		# The tab coming forward renders (`_on_stage_changed`).
		_was_in_front = false
		_stage.show_work(HudStageVocab.ID_PRODUCTION, _room, HudStageVocab.TITLE_PRODUCTION, _on_stage_closed)
	else:
		_open_entity = NO_ENTITY
		_close_make()
		focus_changed.emit([], NO_ENTITY)
		_stage.withdraw(HudStageVocab.ID_PRODUCTION)
		render()

## **THE PLAYER PICKED THE CHANNEL AGAIN** while its tab is behind another: bring the tab forward. Its own path
## because `note_channel` is told the same key on every snapshot and must not move anything. Never closes.
func on_channel_picked(key: String) -> void:
	if OverlayChannels.brings_panels(key) and _active and not _stage.is_showing(HudStageVocab.ID_PRODUCTION):
		_stage.bring_forward(HudStageVocab.ID_PRODUCTION)

func is_open() -> bool:
	return _active

## The menu is on screen: its tab is in front and the stage has not stepped aside for a map pick.
func is_showing() -> bool:
	return _active and _stage.is_showing(HudStageVocab.ID_PRODUCTION) and not _stage.is_suspended()

## The crafts of the orders being worked now on the benches in view, each once: what `EnvironmentSound` plays.
func crafts_being_worked() -> Array[String]:
	return ProductionModel.crafts_worked(_members(_bands()), _book)

## **A LAUNCHER'S ASK** — the band header's ⚒ or the tribe page's ⚒ (a band dict carrying `open_tribe_entry`
## and a tribe id), or an order's kit clause. It scopes the overlay to that band, or to its tribe, and puts the
## tab in front, turning the overlay on if it was off; **the same launcher on the scope already in view turns it
## off**, as the ⚒ always did. A link inside another surface (`toggles` false) only ever opens: it must not close
## what it was pressed beside.
func launch(band: Dictionary, toggles: bool = true) -> void:
	if band.is_empty():
		return
	var scope := ProductionScope.of_band(int(band.get("entity", NO_ENTITY)))
	if bool(band.get(HudTribeVocab.OPEN_TRIBE_KEY, false)):
		scope = ProductionScope.of_tribe(TribeRoster.tribe_id_of(band))
	if not _active:
		_launch_scope = scope
		open_requested.emit()
		return
	if toggles and is_showing() and ProductionScope.same(_scope, scope):
		request_close()
		return
	_return = {}
	_scope = ProductionScope.normalize(scope, _bands())
	_picked = ""
	_open_entity = NO_ENTITY
	_menu.close_goods_page()
	if _stage.is_showing(HudStageVocab.ID_PRODUCTION):
		render()
	else:
		_stage.bring_forward(HudStageVocab.ID_PRODUCTION)

## Close the tab (the menu's ✕, a launcher): the stage takes it off and runs `_on_stage_closed`.
func request_close() -> void:
	if _active:
		_stage.close(HudStageVocab.ID_PRODUCTION)

## The stage's closer: ask the owner to clear the overlay, and `note_channel` follows.
func _on_stage_closed() -> void:
	if _active:
		close_requested.emit()

## World reset: nothing about the old world's scope survives.
func reset() -> void:
	_expected = {}
	_close_make()
	_place_view.reset_state()
	_return = {}
	_scope = ProductionScope.whole()
	_picked = ""
	_open_entity = NO_ENTITY
	_fold_open = false
	_menu.close_goods_page()
	if _active:
		render()

func set_catalogues(materials: Variant, band_legend: Variant, recipes: Variant, craft_knowledge: Variant) -> void:
	_book.set_catalogues(materials, band_legend, recipes, craft_knowledge)
	if _active:
		render()

func set_stock_warning(warning: Variant) -> void:
	_book.set_stock_warning(warning)
	if _active:
		render()

func set_equipment_config(json: Variant) -> void:
	_book.set_equipment_config(json)
	if _active:
		render()

func refresh_snapshot() -> void:
	if _active:
		render()

## **A SELECTION ON THE MAP WHILE THE OVERLAY IS ON**: an own band scopes to it and opens its bench.
## Deselecting never resets the scope, so there is no call for that.
func on_unit_selected(unit: Dictionary) -> void:
	if not _active or not _is_own_bench(unit):
		return
	_return = {}
	_menu.close_goods_page()
	_scope = ProductionScope.of_band(int(unit.get("entity", NO_ENTITY)))
	_open_entity = int(unit.get("entity", NO_ENTITY))
	render()

static func _is_own_bench(unit: Dictionary) -> bool:
	return HudConst.is_player_unit(unit) and not bool(unit.get("is_expedition", false)) \
		and unit.get(HudCraftingVocab.BAND_BENCH_KEY, null) is Dictionary

func _open_on_selection() -> void:
	_return = {}
	var bands := _bands()
	if not _launch_scope.is_empty():
		_scope = ProductionScope.normalize(_launch_scope, bands)
		_launch_scope = {}
		_picked = ""
		_open_entity = NO_ENTITY
		return
	var selected: Dictionary = _selected_unit.call() if _selected_unit.is_valid() else {}
	_scope = ProductionScope.for_selection(selected if _is_own_bench(selected) else {}, bands)
	_picked = ""
	_open_entity = NO_ENTITY

# ---- reading the model -----------------------------------------------------------------------------

func _bands() -> Array:
	return _band_labor.player_bands() if _band_labor != null else []

func _members(bands: Array) -> Array:
	return ProductionScope.members(_scope, bands)

## The band whose place the detail panel is showing, `{}` when it is a good, a tribe or nothing.
func _shown_band(bands: Array) -> Dictionary:
	var entity := _open_entity
	# A band scope with no good picked reads as that band's own bench.
	if entity == NO_ENTITY and _picked == "" and ProductionScope.is_band(_scope):
		entity = ProductionScope.entity_of(_scope)
	if entity == NO_ENTITY:
		return {}
	for band in bands:
		if int((band as Dictionary).get("entity", NO_ENTITY)) == entity:
			return band
	return {}

# ---- the bench's verbs ------------------------------------------------------------------------------

## The open place's band, or `{}` — every verb below names it by durable id.
func _open_band() -> Dictionary:
	return _shown_band(_bands())

func _addressed(extra: Dictionary, band: Dictionary = {}) -> Dictionary:
	if band.is_empty():
		band = _open_band()
	if band.is_empty():
		return {}
	var payload := {
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
	}
	payload.merge(extra)
	return payload

func _on_enqueue(recipe_id: String, count: int) -> void:
	if recipe_id == "" or count < 1:
		return
	var payload := _addressed({"recipe_id": recipe_id, "count": count})
	if not payload.is_empty():
		_expect_row(_open_band(), recipe_id)
		bench_enqueue_requested.emit(payload)

## **WHAT A MAKE SHOULD ADD TO THE BENCH**, noted off the published bench before the command goes: the row is lit
## when the bench shows it, and nothing is lit that the sim did not queue.
func _expect_row(band: Dictionary, recipe_id: String) -> void:
	var bench: Dictionary = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	_expected = {"entity": int(band.get("entity", NO_ENTITY)), "recipe": recipe_id,
		"before": ProductionPlaceView.loose_orders(bench, recipe_id), "kits": ProductionPlaceView.kit_ids(bench),
		"until": Time.get_ticks_msec() + HudProductionVocab.MADE_ROW_WAIT_MSEC}

## Light the row the last Make added, once the shown bench has it.
func _light_expected(shown_band: Dictionary) -> void:
	if _expected.is_empty():
		return
	if Time.get_ticks_msec() > int(_expected["until"]):
		_expected = {}
		return
	if int(shown_band.get("entity", NO_ENTITY)) != int(_expected["entity"]):
		return
	var key := ProductionPlaceView.added_key(shown_band.get(HudCraftingVocab.BAND_BENCH_KEY, {}),
		String(_expected["recipe"]), _expected["before"], _expected["kits"])
	if key != "":
		_expected = {}
		_place_view.light(key)

## Make on a good: the band is the one whose bench row (or the one in scope) asked.
func _on_make(entity: int, recipe_id: String, count: int) -> void:
	if recipe_id == "" or count < 1:
		return
	for band in _bands():
		if int((band as Dictionary).get("entity", NO_ENTITY)) == entity:
			var payload := _addressed({"recipe_id": recipe_id, "count": count}, band)
			if not payload.is_empty():
				_expect_row(band, recipe_id)
				bench_enqueue_requested.emit(payload)
			return

func _on_order_count(order: int, count: int) -> void:
	if order < 0 or count < 1:
		return
	var payload := _addressed({"order": order, "count": count})
	if not payload.is_empty():
		bench_order_count_requested.emit(payload)

func _on_order_remove(order: int) -> void:
	if order < 0:
		return
	var payload := _addressed({"order": order})
	if not payload.is_empty():
		bench_remove_requested.emit(payload)

## Any stored index raises: the server accepts index 0 too (a Normal order there moves above High), so only an
## unset index sends nothing. The queue's one ↑-less row is the first of High, which the view does not draw.
func _on_order_raise(order: int) -> void:
	if order < 0:
		return
	var payload := _addressed({"order": order})
	if not payload.is_empty():
		bench_raise_requested.emit(payload)

func _on_priority(order: int, level: String) -> void:
	if order < 0:
		return
	var payload := _addressed({"order": order, "level": level})
	if not payload.is_empty():
		bench_priority_requested.emit(payload)
	render()

func _on_auto(on: bool) -> void:
	var payload := _addressed({"on": on})
	if not payload.is_empty():
		bench_auto_requested.emit(payload)

## A list card's Auto switch: the same `bench_auto` as the band's page, addressed to that card's band.
func _on_auto_from_card(entity: int, on: bool) -> void:
	for band in _bands():
		if int((band as Dictionary).get("entity", NO_ENTITY)) == entity:
			var payload := _addressed({"on": on}, band)
			if not payload.is_empty():
				bench_auto_requested.emit(payload)
			return

func _on_auto_skip() -> void:
	var payload := _addressed({})
	if not payload.is_empty():
		bench_auto_skip_requested.emit(payload)

## **A KIT ORDER NAMES THE KIT, HOW MANY KITS AND ONE RECIPE PER ITEM.** Nothing goes out for no kit, a count
## below one, or a missing recipe.
func _on_kit_enqueue(kit_id: String, kits: int, recipe_ids: Array) -> void:
	if kit_id == "" or kits < 1 or recipe_ids.is_empty():
		return
	var kept: Array = []
	for recipe_id in recipe_ids:
		if String(recipe_id) != "":
			kept.append(String(recipe_id))
	if kept.size() != recipe_ids.size():
		return
	var payload := _addressed({"kit_id": kit_id, "kits": kits, "recipe_ids": kept})
	if not payload.is_empty():
		_expect_row(_open_band(), "")
		bench_enqueue_kit_requested.emit(payload)

func _on_kit_remove(kit_order: int) -> void:
	if kit_order < 1:
		return
	var payload := _addressed({"kit_order": kit_order})
	if not payload.is_empty():
		bench_remove_kit_requested.emit(payload)

func _on_kit_raise(kit_order: int) -> void:
	if kit_order < 1:
		return
	var payload := _addressed({"kit_order": kit_order})
	if not payload.is_empty():
		bench_raise_kit_requested.emit(payload)

## How many whole kits a kit order asks for.
func _on_kit_count(kit_order: int, count: int) -> void:
	if kit_order < 1 or count < 1:
		return
	var payload := _addressed({"kit_order": kit_order, "count": count})
	if not payload.is_empty():
		bench_kit_count_requested.emit(payload)

## A drop: one order, or a whole kit order (`order` is `NO_ORDER` for a kit), into `level` at `place`.
func _on_move(order: int, kit_order: int, level: String, place: int) -> void:
	if place < 0 or (order < 0 and kit_order < 1):
		return
	var fields := {"level": level, "place": place}
	if kit_order >= 1:
		fields["kit_order"] = kit_order
	else:
		fields["order"] = order
	var payload := _addressed(fields)
	if not payload.is_empty():
		bench_move_requested.emit(payload)

# ---- rendering -------------------------------------------------------------------------------------

func render() -> void:
	if _room == null:
		return
	_room.visible = _active
	if not _active:
		return
	var bands := _bands()
	_scope = ProductionScope.normalize(_scope, bands)
	var members := _members(bands)
	_layout()
	_sync_widths()
	var groups := ProductionModel.rail_groups(members, _book)
	if _picked != "" and ProductionModel.good_in(groups, _picked).is_empty():
		_picked = ""
	var running_out := ProductionModel.running_out(groups, _book.stock_warning)
	_strip.render(bands, _scope, _fold_open, ProductionModel.benches_in(members), ProductionModel.crafters_of(members),
		running_out.size(), _position_in(running_out), _menu.one_column())
	_rail.render(ProductionModel.by_name(groups), _picked, _book.stock_warning)

	var shown_band := _shown_band(bands)
	_good_view.set_shown(false)
	_place_view.visible = false
	_bench_list.visible = false
	var make_shown := false
	# The bench section's heading names the page it holds; the page prints no title of its own.
	var heading_text := ProductionScope.name_of(_scope, bands)
	var heading_mark: Dictionary = ProductionScope.mark_of_scope(_scope, bands)
	if _make_open and (shown_band.is_empty() or int(shown_band.get("entity", NO_ENTITY)) != _make_entity):
		_close_make()
	if not shown_band.is_empty() and _make_open:
		make_shown = true
		_make_view.render(shown_band, _book, _make_back(bands, groups, shown_band), _back_mark)
		heading_text = _make_view.heading_text()
		heading_mark = {ProductionScope.MARK_TEXTURE: _make_view.heading_texture(), ProductionScope.MARK_GLYPH: ""}
	elif not shown_band.is_empty():
		_place_view.visible = true
		_place_view.bands = bands
		_light_expected(shown_band)
		_place_view.render(shown_band, _back_for(bands, groups, shown_band), _book, _back_mark)
		heading_text = TribeRoster.band_label(shown_band)
		heading_mark = ProductionScope.mark_of_band(shown_band)
	elif _open_entity == NO_ENTITY and _picked != "":
		var good := ProductionModel.good_in(groups, _picked)
		_good_view.render(good, members, _book, _back_for(bands, groups, {}), str(_scope), _back_mark)
		_good_view.set_shown(true)
		heading_text = String(good.get(HudProductionVocab.GOOD_NAME, ""))
		heading_mark = _good_mark(good)
	elif not members.is_empty():
		_good_view.reset_make()
		# Several benches, no good picked: the benches themselves (tribe and city scopes tag the ones
		# making something for the tribe).
		_bench_list.visible = true
		_bench_list.render(members, _scope, _book)
	# Set once, never false-then-true: a hide would take the search field's focus with it.
	_make_view.visible = make_shown
	_set_heading(heading_text, heading_mark)
	_menu.refit()
	_push_focus(members, shown_band)

## A good's own art as a mark (the goods have no stage glyph to fall back on).
static func _good_mark(good: Dictionary) -> Dictionary:
	return {ProductionScope.MARK_TEXTURE: ProductionWidgets.icon_for(String(good.get(HudProductionVocab.GOOD_ID, ""))),
		ProductionScope.MARK_GLYPH: ""}

func _set_heading(text: String, mark: Dictionary) -> void:
	_menu.set_bench_heading(func() -> Control: return ProductionScope.mark_control(mark, HudProductionVocab.SCOPE_ICON_HEAD), text)

## The make step opened or closed inside the page: the heading follows (the good being made, else "What to make").
func _on_make_heading_changed() -> void:
	if not _make_open:
		return
	_set_heading(_make_view.heading_text(),
		{ProductionScope.MARK_TEXTURE: _make_view.heading_texture(), ProductionScope.MARK_GLYPH: ""})

## **THE BACK LINK**: where the detail panel drilled in from, as its label (`""` for none), with the step
## back left in `_back_action`. A place opened from the list or a good restores the scope and good it came
## from (`_return`); the good view goes back to the list it covers, or to the band's place when the scope is
## one band; a band scope with no return goes up to its tribe, else the whole people — and a people with
## one band has nowhere to go up to.
func _back_for(bands: Array, groups: Array, shown_band: Dictionary) -> String:
	_back_action = Callable()
	_back_mark = {}
	if not shown_band.is_empty():
		if not _return.is_empty():
			var back_to: Dictionary = _return
			_back_action = func() -> void:
				_scope = back_to["scope"]
				_picked = back_to["picked"]
				_open_entity = NO_ENTITY
				_return = {}
			_back_mark = _return.get("mark", {})
			return String(_return["label"])
		if _open_entity != NO_ENTITY and _picked != "":
			_back_action = func() -> void: _open_entity = NO_ENTITY
			var back_good := ProductionModel.good_in(groups, _picked)
			_back_mark = _good_mark(back_good)
			return String(back_good.get(HudProductionVocab.GOOD_NAME, ""))
		if ProductionScope.is_band(_scope) and bands.size() > 1:
			var tribe_id := TribeRoster.tribe_id_of(shown_band)
			var up := ProductionScope.of_tribe(tribe_id) if tribe_id != HudTribeVocab.NO_TRIBE else ProductionScope.whole()
			_back_action = func() -> void:
				_scope = up
				_open_entity = NO_ENTITY
			_back_mark = ProductionScope.mark_of_scope(up, bands)
			return ProductionScope.name_of(up, bands)
		return ""
	if _picked != "" and _open_entity == NO_ENTITY:
		_back_action = func() -> void: _picked = ""
		_back_mark = ProductionScope.mark_of_scope(_scope, bands)
		return ProductionScope.name_of(_scope, bands)
	return ""

func _push_focus(members: Array, shown_band: Dictionary) -> void:
	var making: Array = ProductionModel.making_entities(_picked, members, _book) if _picked != "" else []
	focus_changed.emit(making, int(shown_band.get("entity", NO_ENTITY)) if not shown_band.is_empty() else NO_ENTITY)

## Re-fit against the stage's region. The stage calls it through `Room.refit`; geometry only, never a
## re-render, so the player's scroll survives a window resize.
func refit() -> void:
	if _room == null or not _active:
		return
	_layout()
	# A width that crossed a column count or a view's two-column threshold re-flows its content, in place.
	if _sync_widths():
		render()

## Hand the bench column's width to what lays out by it. True when that changed the bench rows' width level, so the
## caller must re-render.
func _sync_widths() -> bool:
	if _last_rects.is_empty():
		return false
	var menu_w: float = (_last_rects[ProductionLayout.KEY_MENU] as Rect2).size.x
	var content := ProductionLayout.bench_content_width(menu_w, _menu.goods_beside_bench_open())
	var place_level := ProductionOrderRow.level_for(content)
	var changed := place_level != _place_view.level
	# The good's page and the Make page are one column of GOOD_CONTENT_WIDTH: wider rooms leave them that wide, not
	# stretched into rows with a hole in the middle.
	var column := minf(HudProductionVocab.GOOD_CONTENT_WIDTH, content)
	for view in [_good_view, _good_view.header, _good_view.footer, _make_view]:
		(view as Control).size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		(view as Control).custom_minimum_size.x = column
	_make_view.content_width = column
	_place_view.level = place_level
	var width_changed := not is_equal_approx(content, _place_view.content_width)
	_place_view.content_width = content
	return changed or width_changed

func _layout() -> void:
	var rect := _stage.region().get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var parent := _room.get_parent() as Control
	var origin := parent.get_global_rect().position if parent != null else Vector2.ZERO
	_room.position = rect.position - origin
	_room.size = rect.size
	var local := Rect2(Vector2.ZERO, rect.size)
	_menu.set_one_column(ProductionLayout.one_column(local))
	_menu.sync_goods()
	_last_rects = ProductionLayout.compute(local, ProductionMenu.goods_open)
	_menu.set_rect(_last_rects[ProductionLayout.KEY_MENU])

## The tab came forward: draw it as things stand now.
func _on_stage_changed() -> void:
	var in_front := _active and _stage.is_showing(HudStageVocab.ID_PRODUCTION)
	var came_forward := in_front and not _was_in_front
	_was_in_front = in_front
	if came_forward:
		render()

# ---- navigation ------------------------------------------------------------------------------------

func _on_scope_chosen(scope: Dictionary) -> void:
	_set_scope(scope)

func _on_walked(delta: int) -> void:
	_set_scope(ProductionScope.walk(_scope, _bands(), delta))

func _set_scope(scope: Dictionary) -> void:
	_scope = scope
	_return = {}
	_open_entity = NO_ENTITY
	render()

func _on_fold_toggled() -> void:
	_fold_open = not _fold_open
	render()

## A tile pressed. In the tight room's goods view a pick returns to the bench and always shows the good.
func _on_good_picked(key: String) -> void:
	var from_goods_view := _menu.goods_page_open()
	_menu.close_goods_page()
	_picked = "" if key == _picked and _open_entity == NO_ENTITY and not from_goods_view else key
	_open_entity = NO_ENTITY
	render()

## **ONE STEP THROUGH THE GOODS RUNNING OUT**, soonest first, looping round: from no position forward goes to the
## first and back to the last. It opens the good as a press on its tile does, unfolds the goods column, turns to the
## good's tab and scrolls its tile into view.
func _on_running_out_stepped(delta: int) -> void:
	var members := _members(_bands())
	var goods := ProductionModel.running_out(ProductionModel.rail_groups(members, _book), _book.stock_warning)
	if goods.is_empty():
		return
	var at := _position_in(goods)
	var next := (0 if delta > 0 else goods.size() - 1) if at == HudProductionVocab.NO_POSITION \
		else posmod(at + delta, goods.size())
	var key := String(goods[next][HudProductionVocab.GOOD_KEY])
	if _menu.one_column():
		# The tight room shows the page in the bench's place; the remembered fold is left alone.
		if _menu.goods_page_open():
			_menu.toggle_goods()
	elif not ProductionMenu.goods_open:
		_menu.toggle_goods()
	# A second press on the open good's tile closes it, so a step onto it (a list of one) only shows it.
	if key != _picked or not _good_page_open():
		_on_good_picked(key)
	_menu.reveal_goods(_rail.reveal(key))

func _good_page_open() -> bool:
	return _picked != "" and _open_entity == NO_ENTITY

## Where the open good stands in `goods`: the stepper keeps no index of its own.
func _position_in(goods: Array[Dictionary]) -> int:
	if _good_page_open():
		for index in range(goods.size()):
			if String(goods[index][HudProductionVocab.GOOD_KEY]) == _picked:
				return index
	return HudProductionVocab.NO_POSITION

## **THE WHOLE MENU DESCRIBES ONE PLACE**: opening a bench makes it the scope, so the bar, the goods and the
## bench section switch together, and what was on screen is kept (one level) for the back link to restore.
func _on_place_opened(entity: int) -> void:
	if not (ProductionScope.is_band(_scope) and ProductionScope.entity_of(_scope) == entity):
		var bands := _bands()
		var label := ProductionScope.name_of(_scope, bands)
		if _picked != "":
			var groups := ProductionModel.rail_groups(_members(bands), _book)
			label = String(ProductionModel.good_in(groups, _picked).get(HudProductionVocab.GOOD_NAME, label))
		var mark := ProductionScope.mark_of_scope(_scope, bands)
		if _picked != "":
			mark = _good_mark(ProductionModel.good_in(ProductionModel.rail_groups(_members(bands), _book), _picked))
		_return = {"scope": _scope, "picked": _picked, "label": label, "mark": mark}
		_scope = ProductionScope.of_band(entity)
	_open_entity = entity
	render()

## **THE MAKE PAGE'S BACK**: from a benches-list card it returns to that list (the place's own return); from a
## band's page it returns to the band's page. Either way the page is closed first.
func _make_back(bands: Array, groups: Array, shown_band: Dictionary) -> String:
	if _make_from_card and not _return.is_empty():
		var inner_label := _back_for(bands, groups, shown_band)
		var inner := _back_action
		_back_action = func() -> void:
			_close_make()
			inner.call()
		return inner_label
	_back_action = func() -> void: _close_make()
	_back_mark = ProductionScope.mark_of_band(shown_band)
	return TribeRoster.band_label(shown_band)

## Make on a band's bench: that band's "What to make" page.
func _on_make_list_requested() -> void:
	var bands := _bands()
	var shown := _shown_band(bands)
	if shown.is_empty():
		return
	_open_make(int(shown.get("entity", NO_ENTITY)), false)

## An idle card's "Make something": open the band's place, then straight onto its Make page.
func _on_make_opened_from_card(entity: int) -> void:
	_on_place_opened(entity)
	_open_make(entity, true)

func _open_make(entity: int, from_card: bool) -> void:
	_make_view.reset()
	_make_open = true
	_make_entity = entity
	_make_from_card = from_card
	render()

func _close_make() -> void:
	_make_open = false
	_make_entity = NO_ENTITY
	_make_from_card = false
	if _make_view != null:
		_make_view.reset()

## An order went out from the Make page: back to the band's page, where it shows.
func _on_make_finished() -> void:
	_close_make()
	render()

func _on_back_requested() -> void:
	if _back_action.is_valid():
		_back_action.call()
	else:
		_open_entity = NO_ENTITY
	render()

# ---- harness reads ---------------------------------------------------------------------------------

## `{menu}` global rect of what is on screen right now — empty while hidden.
func screen_rects() -> Dictionary:
	var out: Dictionary = {}
	if not is_showing():
		return out
	out[ProductionLayout.KEY_MENU] = _menu.get_global_rect()
	return out

func menu() -> ProductionMenu:
	return _menu

## The scope's member bands, for a harness.
func _members_for_harness() -> Array:
	return _members(_bands())

func scope() -> Dictionary:
	return _scope

func picked_good() -> String:
	return _picked

func open_entity() -> int:
	return _open_entity

func rail() -> ProductionRail:
	return _rail

func strip() -> ProductionStrip:
	return _strip

func bench_list() -> ProductionBenchListView:
	return _bench_list

func make_view() -> ProductionMakeListView:
	return _make_view

func place_view() -> ProductionPlaceView:
	return _place_view

func good_view() -> ProductionGoodView:
	return _good_view
