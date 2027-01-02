class_name ProductionPlaceView
extends VBoxContainer

## **THE DETAIL PANEL'S PLACE VIEW** — one band's bench in ONE column: the heading line, every order (items and
## kit orders) as one row design, then what to make next. THE BENCH IS ON TOP.
##
## Every row is `ProductionOrderRow.line`: a closed row in fixed columns, pressed anywhere (not on its buttons) to
## open in place, one at a time. An open item shows its stepper, priority, crafters, grade, set-aside and the full
## reason; an open kit shows its parts as the same rows, each opening to its own stepper.
##
## Every figure is the sim's — an order's rate, crew, cap and block are PUBLISHED, and the order's state
## word comes from `ProductionStates`, never from parsing the reason it carries.

signal back_requested
## The bench verbs, payload-free: the controller names the band. Same arguments the old panel's signals carried.
signal enqueue_requested(recipe_id: String, count: int)
signal order_count_changed(order: int, count: int)
signal order_remove_requested(order: int)
signal order_raise_requested(order: int)
signal priority_requested(order: int, level: String)
signal auto_requested(on: bool)
signal auto_skip_requested
signal kit_remove_requested(kit_order: int)
signal kit_raise_requested(kit_order: int)
## How many whole kits a kit order asks for.
signal kit_count_changed(kit_order: int, count: int)
## A unit dropped into a priority group: `order` (a STORED index, or -1 for a kit), `kit_order` (0 for a single
## order), the group's level word and the 0-based `place` among that group's units without the moved one.
signal move_requested(order: int, kit_order: int, level: String, place: int)
## The bench's Make was pressed: the controller opens the band's "What to make" page.
signal make_list_requested
## A picker or a row opened or closed: the controller re-renders against the band it already holds.
signal view_changed
## A row was just lit: the panel scrolls it into view. It asks `lit_row` once layout has settled, because a render in
## between rebuilds the rows.
signal reveal_requested

## VIEW state carried across the per-snapshot rebuild. An open row follows its ORDER (`_order_keys`), never its
## index: `_open_key` is the one open row (an item, or a kit with its parts).
var _open_key: String = ""
## The band the open state belongs to; another band (a scope or page change) resets it.
var _open_entity: int = ProductionScope.NO_ENTITY
## The list (drag and drop lives in it), whether a drag is in flight, and the render held while it is: a snapshot
## that arrives mid-drag must not rebuild the list under the cursor.
var _list: ProductionBenchGroups
var _dragging := false
var _held: Array = []
## `{from, to, signature}`: the open key a change in flight will have once the queue answers (see `_expect_open_key`).
var _pending_open: Dictionary = {}
## The orders of the last render, and the newest ones when a render is held: a drop is checked against them.
var _orders_shown: Array = []
## The suggestion whose recipe picker is open (an item id, `""` for none) and the recipe lit in it.
var _picker_item: String = ""
var _picker_choice: String = ""
## The width level of the rows (`ProductionOrderRow.level_for`); the controller sets it before a render.
var level: int = HudProductionVocab.ROW_LEVEL_FULL
## The herd-id → species label seam, handed in by the controller (a pen build names its species).
var herd_label_for_id: Callable = Callable()
## The content width the rows lay out in (the controller sets it with `level`): the room a row's name and marks have.
var content_width: float = 0.0
## The row a Make just added (`light`), until `_lit_until`; scrolled to once.
var _lit_key: String = ""
var _lit_until: int = 0
var _lit_reveal: bool = false
## The player's bands, set by the controller before a render: an asking band's id is named off them
## (`HudFormat.band_name_for_id`, the one resolver).
var bands: Array = []

func _init() -> void:
	name = "ProductionPlaceView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## Light `key`'s row for a moment, from the next render, and scroll it into view.
func light(key: String) -> void:
	_lit_key = key
	_lit_until = Time.get_ticks_msec() + HudProductionVocab.MADE_ROW_LIT_MSEC
	_lit_reveal = true

## The wash on a lit row, holding and then fading; a rebuild picks it up where it was.
func _wash(row: Control, key: String) -> void:
	var left := _lit_until - Time.get_ticks_msec()
	if key != _lit_key or left <= 0:
		return
	var wash := ColorRect.new()
	wash.color = Color(HudStyle.SIGNAL, HudProductionVocab.MADE_ROW_LIT_ALPHA)
	wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wash.set_meta(HudProductionVocab.MADE_ROW_META, key)
	row.add_child(wash)
	var seconds := float(left) / 1000.0
	var fade := minf(seconds, HudProductionVocab.MADE_ROW_FADE_SECONDS)
	wash.ready.connect(func() -> void:
		wash.create_tween().tween_property(wash, "color:a", 0.0, fade).set_delay(seconds - fade))
	if _lit_reveal:
		_lit_reveal = false
		reveal_requested.emit()

## The row wearing the wash now, `null` for none.
func lit_row() -> Control:
	for node in find_children("*", "ColorRect", true, false):
		if node.has_meta(HudProductionVocab.MADE_ROW_META) and not node.is_queued_for_deletion() \
				and not (node.get_parent() as Node).is_queued_for_deletion():
			return node.get_parent() as Control
	return null

## The counts and levels of a bench's loose orders of `recipe_id`, as `"level:count"`.
static func loose_orders(bench: Dictionary, recipe_id: String) -> Array:
	var out: Array = []
	for order in bench.get(HudCraftingVocab.BENCH_ORDERS_KEY, []):
		if _is_loose(order, recipe_id):
			out.append(_size_of(order))
	return out

static func _is_loose(order: Dictionary, recipe_id: String) -> bool:
	return String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")) == recipe_id \
		and int(order.get(HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) == HudCraftingVocab.NO_KIT_ORDER

static func _size_of(order: Dictionary) -> String:
	return "%s:%d" % [String(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, "")),
		int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))]

static func kit_ids(bench: Dictionary) -> Array:
	var out: Array = []
	for order in bench.get(HudCraftingVocab.BENCH_ORDERS_KEY, []):
		out.append(int(order.get(HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)))
	return out

## The row key of what the bench holds now that it did not before: a kit order with a new id (`recipe_id` ""),
## or a loose order of the recipe that is new or has grown. `""` when nothing was added.
static func added_key(bench: Dictionary, recipe_id: String, before: Array, kits_before: Array) -> String:
	var orders: Array = bench.get(HudCraftingVocab.BENCH_ORDERS_KEY, [])
	if recipe_id == "":
		for kit_order in kit_ids(bench):
			if kit_order != HudCraftingVocab.NO_KIT_ORDER and not (kit_order in kits_before):
				return _kit_key(kit_order)
		return ""
	var unmatched := before.duplicate()
	var keys := _order_keys(orders)
	for index in range(orders.size()):
		if not (orders[index] is Dictionary) or not _is_loose(orders[index], recipe_id):
			continue
		var size_text := _size_of(orders[index])
		if size_text in unmatched:
			unmatched.erase(size_text)
		else:
			return String(keys[index])
	return ""

## Forget which row is open (a scope or page change).
func reset_state() -> void:
	_lit_key = ""
	_pending_open = {}
	_open_key = ""
	_open_entity = ProductionScope.NO_ENTITY

## A band's place. `back_label` names the good it was opened from (`""` for none).
func render(band: Dictionary, back_label: String, book: ProductionBook, back_mark: Dictionary = {}) -> void:
	if _dragging:
		_held = [band, back_label, book, back_mark]
		return
	_orders_shown = ProductionStates.orders_of(band)
	if not _pending_open.is_empty() and _queue_signature(_orders_shown) != String(_pending_open["signature"]):
		# Only while the row it was made for is still the open one: a prediction can never reopen or move a row the
		# player has since changed by hand.
		if _open_key == String(_pending_open["from"]):
			_open_key = String(_pending_open["to"])
		_pending_open = {}
	_clear()
	var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
	if entity != _open_entity:
		_open_key = ""
		_pending_open = {}
		_open_entity = entity
	if back_label != "":
		add_child(ProductionWidgets.back_button(back_label,
			func() -> void: back_requested.emit(), back_mark))
	add_child(_bench(band, book))
	var suggested := _suggestions(band, book)
	if suggested != null:
		add_child(ProductionWidgets.section_rule())
		add_child(suggested)

func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()

# ---- the bench -------------------------------------------------------------------------------------

func _bench(band: Dictionary, book: ProductionBook) -> Control:
	var bench: Dictionary = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	var orders: Array = ProductionStates.orders_of(band)
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ORDER_LIST_SEPARATION)
	section.add_child(_bench_head(band, bench, orders))
	var auto_on := bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false))
	var wait_reason := String(bench.get(HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY, ""))
	if orders.is_empty():
		# An idle bench says so, and with Auto on says why Auto queued nothing.
		section.add_child(ProductionWidgets.label(HudCraftingVocab.BENCH_IDLE_TITLE,
			HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
		var idle_sub := ProductionBenchRows.idle_auto_sub(bench)
		section.add_child(ProductionWidgets.note(idle_sub if idle_sub != "" else HudCraftingVocab.BENCH_IDLE_SUB))
	elif auto_on and wait_reason != "":
		section.add_child(ProductionWidgets.note(HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason))
	if orders.is_empty():
		return section
	var units := _units_of(orders)
	var keys := _order_keys(orders)
	_list = ProductionBenchGroups.new()
	_list.move_requested.connect(_on_list_move)
	_list.drag_started.connect(func() -> void: _dragging = true)
	_list.drag_finished.connect(_on_drag_finished)
	for level in HudWorkVocab.WORK_PRIORITY_LEVELS:
		_list.add_group(level, _group_head(level))
		var shown := 0
		for unit in units:
			if unit["level"] != level:
				continue
			var row_and_block: Array
			if unit["kind"] == UNIT_KIT:
				row_and_block = _kit_block(int(unit["id"]), orders, keys, bench, band, book,
					level == HudWorkVocab.WORK_PRIORITY_HIGH and shown == 0, unit)
			else:
				row_and_block = _item_block(int(unit["id"]), orders[int(unit["id"])], String(unit["key"]), bench, band, book,
					level == HudWorkVocab.WORK_PRIORITY_HIGH and shown == 0, unit)
			_list.add_unit(level, row_and_block[1], row_and_block[0], unit)
			shown += 1
		if shown == 0:
			_list.add_pill(level)
	_list.finish()
	section.add_child(_list)
	return section

const UNIT_ITEM := "item"
const UNIT_KIT := "kit"
## A kit's state lines belong to no one order.
const KIT_STATUS_INDEX := -1

## The bench's units in STORED order: each loose order, and each kit order once. A unit's level is its order's
## priority (a kit's is its first part's: the parts of one kit share one).
func _units_of(orders: Array) -> Array:
	var keys := _order_keys(orders)
	var units: Array = []
	var seen: Dictionary = {}
	for index in range(orders.size()):
		if not (orders[index] is Dictionary):
			continue
		var order: Dictionary = orders[index]
		var kit_order := int(order.get(HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER))
		var level := HudWorkVocab.work_priority_of(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL))
		if kit_order == HudCraftingVocab.NO_KIT_ORDER:
			units.append({"kind": UNIT_ITEM, "id": index, "key": keys[index], "level": level})
		elif not seen.has(kit_order):
			seen[kit_order] = true
			units.append({"kind": UNIT_KIT, "id": kit_order, "key": _kit_key(kit_order), "level": level})
	return units

## One heading over its group: the level's face, a step below the section headings. Always shown: an empty group has
## its "Drag here" pill under it.
func _group_head(level: String) -> Control:
	var head := ProductionWidgets.label(String(HudWorkVocab.WORK_PRIORITY_FACES[level]), HudProductionVocab.GROUP_HEAD_FONT_SIZE,
		HudStyle.INK_DIM)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", HudProductionVocab.GROUP_HEAD_PAD_TOP)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.set_meta(HudProductionVocab.GROUP_HEAD_META, level)
	pad.add_child(head)
	return pad

## The identity of each order across moves: a kit order is its published id, a loose order its recipe and which of
## that recipe's orders it is IN RANK ORDER (the stable sort by priority the sim works the queue in, the order the
## list shows), a part its kit order, recipe and which of those it is. Rank order is the only order the sim
## guarantees: a move splices the unit into the stored queue wherever it likes, but where it stands among its
## priority peers is exact.
static func _order_keys(orders: Array) -> Array:
	var keys: Array = []
	keys.resize(orders.size())
	var seen: Dictionary = {}
	for level in HudWorkVocab.WORK_PRIORITY_LEVELS:
		for index in range(orders.size()):
			var order: Dictionary = orders[index] if orders[index] is Dictionary else {}
			if HudWorkVocab.work_priority_of(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL)) != level:
				continue
			var kit_order := int(order.get(HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER))
			var base := "%d:%s" % [kit_order, String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))]
			var nth := int(seen.get(base, 0))
			seen[base] = nth + 1
			keys[index] = "%s#%d" % [base, nth]
	return keys

static func _kit_key(kit_order: int) -> String:
	return "kit:%d" % kit_order

## **THE BENCH HEADING, ONE LINE**: `Bench`, then `16 crafting` (`No one crafting` for none), the
## Auto switch and the one Make button on its right. How many orders run and the set-aside total ride the hover.
func _bench_head(band: Dictionary, bench: Dictionary, orders: Array) -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var running := 0
	for order in orders:
		if order is Dictionary and _crew_of(order) > 0:
			running += 1
	var crafters := int(bench.get(HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(ProductionWidgets.section_heading(HudProductionVocab.SECTION_BENCH_HEAD))
	var people := ProductionWidgets.label(
		HudProductionVocab.BENCH_NOBODY if crafters == 0 else HudProductionVocab.BENCH_PEOPLE_FORMAT % crafters,
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
	people.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(people)
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	var tip: Array[String] = []
	if not orders.is_empty():
		tip.append(HudProductionVocab.BENCH_RUNNING_FORMAT % [running, orders.size(),
			HudCraftingVocab.BENCH_ORDER_NOUN_ONE if orders.size() == 1 else HudCraftingVocab.BENCH_ORDER_NOUN_MANY])
	var aside_rows: Array = bench.get(HudCraftingVocab.BENCH_SET_ASIDE_KEY, [])
	var aside := _drawn_total(aside_rows)
	if aside > 0.0:
		tip.append(HudCraftingVocab.RAIL_SET_ASIDE_FORMAT % ProductionWidgets.amount_text(aside))
		tip.append(_drawn_clauses(aside_rows))
	line.tooltip_text = HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(PackedStringArray(tip))
	line.set_meta(HudProductionVocab.PLACE_HEAD_META, true)
	head.add_child(line)
	head.add_child(ProductionWidgets.auto_switch(bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false)),
		func(on: bool) -> void: auto_requested.emit(on)))
	if not (band.get(HudCraftingVocab.BAND_CRAFT_OFFERS_KEY, []).is_empty() and ProductionKits.needs_of(band).is_empty()):
		var button := Button.new()
		button.text = HudProductionVocab.MAKE_LABEL
		button.focus_mode = Control.FOCUS_NONE
		button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
		HudStyle.apply_button(button, "primary")
		button.set_meta(HudProductionVocab.PLACE_MAKE_META, true)
		button.pressed.connect(func() -> void: make_list_requested.emit())
		head.add_child(button)
	return head

# ---- drop ------------------------------------------------------------------------------------------

func _latest_orders() -> Array:
	return ProductionStates.orders_of(_held[0]) if not _held.is_empty() else _orders_shown

## A drop: checked against the NEWEST orders (a held snapshot may have removed or reshuffled the dragged one), then
## sent as one `move_requested`. The open row is re-keyed to follow where its order will be.
func _on_drag_finished() -> void:
	_dragging = false
	if _held.is_empty():
		return
	var held := _held
	_held = []
	render.bindv(held).call_deferred()

func _on_list_move(unit: Dictionary, level: String, place: int) -> void:
	var orders := _latest_orders()
	var keys := _order_keys(orders)
	var kit_order := HudCraftingVocab.NO_KIT_ORDER
	var order := -1
	if unit["kind"] == UNIT_KIT:
		kit_order = int(unit["id"])
		var found := false
		for entry in orders:
			if entry is Dictionary and int((entry as Dictionary).get(HudCraftingVocab.ORDER_KIT_ORDER_KEY,
					HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
				found = true
		if not found:
			return
	else:
		order = int(unit["id"])
		if order < 0 or order >= keys.size() or keys[order] != unit["key"]:
			return
	_expect_open_key(orders, func(units: Array) -> Array: return _after_move(units, unit, level, place))
	move_requested.emit(order, kit_order, level, place)

## **WHERE THE OPEN ROW'S KEY LANDS** once a change is applied. A key counts which of a recipe's orders an item is
## in RANK order, so a change that moves one past another of its recipe swaps their keys. Each predictor returns the
## units in their new rank order; `_predicted_open_key` re-counts.
func _ranked(units: Array) -> Array:
	var out: Array = []
	for level in HudWorkVocab.WORK_PRIORITY_LEVELS:
		for unit in units:
			if unit["level"] == level:
				out.append(unit)
	return out

static func _same_unit(a: Dictionary, b: Dictionary) -> bool:
	return a["kind"] == b["kind"] and a["id"] == b["id"]

## The open key the NEXT changed snapshot will use. It is applied only once the queue actually differs from the one the
## change was made against (`_queue_signature`, which a turn's own progress also changes, so a snapshot that comes
## before the sim's answer applies it early rather than never), so the screen between the press and the sim's answer still shows the
## row that is open, not another that the old order would give the new key.
func _expect_open_key(orders: Array, change: Callable) -> void:
	_pending_open = {"from": _open_key, "to": _predicted_open_key(orders, change), "signature": _queue_signature(orders)}

## A fingerprint of the whole queue: a swap of two same-recipe, same-priority orders still changes it.
func _queue_signature(orders: Array) -> String:
	return str(orders.hash())

func _predicted_open_key(orders: Array, change: Callable) -> String:
	if _open_key == "":
		return ""
	var units := _units_of(orders)
	var open_unit: Dictionary = {}
	for candidate in units:
		if candidate["key"] == _open_key:
			open_unit = candidate
	if open_unit.is_empty() or open_unit["kind"] != UNIT_ITEM:
		return _open_key
	var ranked: Array = change.call(units)
	var seen: Dictionary = {}
	for candidate in ranked:
		if candidate["kind"] != UNIT_ITEM:
			continue
		var base := String(candidate["key"]).rsplit("#", true, 1)[0]
		var nth := int(seen.get(base, 0))
		seen[base] = nth + 1
		if _same_unit(candidate, open_unit):
			return "%s#%d" % [base, nth]
	return _open_key

## `unit` dropped into `level` at `place` among that group's units without it: exact in rank order.
func _after_move(units: Array, unit: Dictionary, level: String, place: int) -> Array:
	var ranked := _ranked(units)
	var moved: Dictionary = {}
	for candidate in ranked:
		if _same_unit(candidate, unit):
			moved = candidate
	ranked.erase(moved)
	var start := 0
	for candidate in ranked:
		if HudWorkVocab.WORK_PRIORITY_LEVELS.find(String(candidate["level"])) < HudWorkVocab.WORK_PRIORITY_LEVELS.find(level):
			start += 1
	moved = moved.duplicate()
	moved["level"] = level
	var group_size := 0
	for candidate in ranked:
		if candidate["level"] == level:
			group_size += 1
	ranked.insert(start + mini(place, group_size), moved)
	return ranked

## The arrow: up one within the group, or from the top of a group into the bottom of the group above.
func _after_raise(units: Array, unit: Dictionary) -> Array:
	var ranked := _ranked(units)
	var at := -1
	for position in range(ranked.size()):
		if _same_unit(ranked[position], unit):
			at = position
	if at < 0:
		return ranked
	var level := String(ranked[at]["level"])
	if at > 0 and ranked[at - 1]["level"] == level:
		var above: Dictionary = ranked[at - 1]
		ranked[at - 1] = ranked[at]
		ranked[at] = above
		return ranked
	var rank := HudWorkVocab.WORK_PRIORITY_LEVELS.find(level)
	if rank <= 0:
		return ranked
	var moved: Dictionary = (ranked[at] as Dictionary).duplicate()
	moved["level"] = HudWorkVocab.WORK_PRIORITY_LEVELS[rank - 1]
	ranked.remove_at(at)
	# the bottom of the group above: right before the first unit of a lower group (the old `at` is that spot)
	ranked.insert(at, moved)
	return ranked

## A priority press: the unit takes `level` and the stable sort puts it where its stored place falls in that group.
func _after_priority(units: Array, unit: Dictionary, level: String) -> Array:
	for candidate in units:
		if _same_unit(candidate, unit):
			candidate["level"] = level
	return _ranked(units)

## Hooks the row buttons call BEFORE they emit: the open row is re-keyed to follow where its order will be.
func _raise_item(index: int) -> void:
	_follow_raise({"kind": UNIT_ITEM, "id": index})
	order_raise_requested.emit(index)

func _raise_kit(kit_order: int) -> void:
	_follow_raise({"kind": UNIT_KIT, "id": kit_order})
	kit_raise_requested.emit(kit_order)

func _set_priority(index: int, level: String) -> void:
	_follow_priority({"kind": UNIT_ITEM, "id": index}, level)
	priority_requested.emit(index, level)

func _follow_raise(unit: Dictionary) -> void:
	_expect_open_key(_latest_orders(), func(units: Array) -> Array: return _after_raise(units, unit))

func _follow_priority(unit: Dictionary, level: String) -> void:
	_expect_open_key(_latest_orders(), func(units: Array) -> Array: return _after_priority(units, unit, level))

# ---- one row design --------------------------------------------------------------------------------

## Press on a row: open it, or close it when it is the open one. The player's own open or close wins over a
## prediction made for an earlier ↑ / priority / drop, so that prediction is dropped here.
func _toggle_top(key: String) -> void:
	_pending_open = {}
	_open_key = "" if _open_key == key else key
	view_changed.emit()

## A button for a row's ↑ or ✕ slot.
func _up_button(tooltip: String, meta: String, key: Variant, on_press: Callable) -> Button:
	var raise := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_RAISE_GLYPH, tooltip, on_press)
	raise.set_meta(meta, key)
	return raise

func _remove_button(tooltip: String, meta: String, key: Variant, on_press: Callable) -> Button:
	var remove := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_REMOVE_GLYPH, tooltip, on_press)
	remove.set_meta(meta, key)
	return remove

func _caret_of(open: bool) -> int:
	return ProductionOrderRow.CARET_OPEN if open else ProductionOrderRow.CARET_CLOSED

## The icon of what an order makes: its recipe's first output (equipment else material).
static func _order_icon(order: Dictionary, book: ProductionBook) -> Texture2D:
	var recipe := book.recipe(String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")))
	for output in recipe.get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
		if output is Dictionary:
			var id := String((output as Dictionary).get(HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, ""))
			if id == "":
				id = String((output as Dictionary).get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, ""))
			var texture := ProductionWidgets.icon_for(id)
			if texture != null:
				return texture
	return null

## **ONE ORDER, ONE ROW** (an item, or a part of a kit when `part_of` names its kit order): the spec the shared
## builder draws. `open` is the row's caret and whether its chips and buttons stand.
func _order_spec(index: int, order: Dictionary, key: String, band: Dictionary, book: ProductionBook,
		open: bool, part_of: int, first: bool = false) -> Dictionary:
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var dot_tip := ProductionOrderRow.dot_tip(order)
	var chips: Array = []
	var mark := HudCraftingVocab.for_tribe_mark(int(order.get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0)),
		maxi(count - made, 0), TribeRoster.is_ward(band))
	if mark != "":
		chips.append(ProductionWidgets.label(mark, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE, HudStyle.INK_DIM))
	if part_of == HudCraftingVocab.NO_KIT_ORDER:
		chips.append_array(_asked_marks(order))
	# The chief's own orders wear "Chief"; the bench's auto-craft ones wear "Auto". `by_chief` reads false when absent.
	if bool(order.get(HudCraftingVocab.ORDER_BY_CHIEF_KEY, false)):
		var chief := ProductionWidgets.chip(HudProductionVocab.CHIEF_TAG_TEXT, HudStyle.WARN)
		chief.mouse_filter = Control.MOUSE_FILTER_PASS
		chief.tooltip_text = HudProductionVocab.CHIEF_SPARE_TAG_TOOLTIP if _is_spare(order) \
			else HudProductionVocab.CHIEF_TAG_TOOLTIP
		chief.set_meta(HudCraftingVocab.ORDER_CHIEF_TAG_META, index)
		chips.append(chief)
	elif bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)):
		var auto_chip := ProductionWidgets.chip(HudCraftingVocab.AUTO_TAG_TEXT, HudStyle.WARN)
		auto_chip.set_meta(HudCraftingVocab.ORDER_AUTO_TAG_META, index)
		chips.append(auto_chip)
	var is_part := part_of != HudCraftingVocab.NO_KIT_ORDER
	var spec := {
		"key": key, "inset": HudProductionVocab.GROUP_INDENT,
		"caret": ProductionOrderRow.CARET_NONE if is_part else _caret_of(open),
		"dot": ProductionStates.state_of_order(order), "dot_tip": dot_tip, "open": open, "part": is_part, "grip": not is_part,
		"icon": _order_icon(order, book), "name": ProductionBenchRows.order_name(order, book),
		"name_ink": HudStyle.INK_DIM if is_part else HudStyle.INK,
		"name_tip": dot_tip if is_part else "",
		"chips": chips, "bar": ProductionBenchRows.progress_fraction(order), "bar_ink": HudStyle.SIGNAL,
		"bar_tip": ProductionBenchRows.progress_tooltip(order, book),
		"count": HudProductionVocab.ROW_COUNT_FORMAT % [made, count],
	}
	if not is_part:
		# The band's own sims size what they queued, so an Auto or Chief order's count is plain text with no - or +.
		# The chief also puts his back if it is removed, so his has no X. The up arrow, the priority and the drag stay.
		var by_chief := bool(order.get(HudCraftingVocab.ORDER_BY_CHIEF_KEY, false))
		if by_chief:
			spec["count_tip"] = HudProductionVocab.CHIEF_COUNT_TOOLTIP
		elif bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)):
			spec["count_tip"] = HudProductionVocab.AUTO_COUNT_TOOLTIP
		else:
			var buttons := _order_stepper(index, count, made, key)
			spec["minus"] = buttons["minus"]
			spec["plus"] = buttons["plus"]
			spec["step"] = buttons["step"]
		if not first:
			spec["up"] = _up_button(HudCraftingVocab.ORDER_RAISE_TOOLTIP, HudCraftingVocab.ORDER_RAISE_META, index,
				func() -> void: _raise_item(index))
		if not by_chief:
			spec["remove"] = _remove_button(HudCraftingVocab.ORDER_REMOVE_TOOLTIP_DRAWN
				if bool(order.get(HudCraftingVocab.ORDER_DRAWN_KEY, false)) else HudCraftingVocab.ORDER_REMOVE_TOOLTIP_UNDRAWN,
				HudCraftingVocab.ORDER_REMOVE_META, index, func() -> void: order_remove_requested.emit(index))
	return spec

## **WHO AN ORDER IS MADE FOR, AND WHY** (#1079), beside the `for the tribe` mark: `for Ashfell` / `for Ashfell +1` (a line
## per band on the hover). A neighbour's order standing at Low says only spare hands work it. A militia order
## (purpose 3) wears `for the militia`.
func _asked_marks(order: Dictionary) -> Array:
	var marks: Array = []
	var purpose := int(order.get(HudCraftingVocab.ORDER_PURPOSE_KEY, HudCraftingVocab.ORDER_PURPOSE_OWN))
	var low_tip := ""
	if String(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, "")) == HudWorkVocab.WORK_PRIORITY_LOW \
			and purpose == HudCraftingVocab.ORDER_PURPOSE_NEIGHBOUR:
		low_tip = HudCraftingVocab.LOW_ONLY_SPARE_HANDS_TIP
	var for_bands: Array = order.get(HudCraftingVocab.ORDER_FOR_BANDS_KEY, [])
	if not for_bands.is_empty():
		var lines: Array[String] = []
		for entry in for_bands:
			lines.append(HudCraftingVocab.FOR_BAND_TIP_LINE_FORMAT % [
				int((entry as Dictionary).get(HudCraftingVocab.ORDER_FOR_BAND_UNITS_KEY, 0)),
				HudFormat.band_name_for_id(bands, int((entry as Dictionary).get(HudCraftingVocab.ORDER_FOR_BAND_ID_KEY, 0)))])
		var first_name := HudFormat.band_name_for_id(bands,
			int((for_bands[0] as Dictionary).get(HudCraftingVocab.ORDER_FOR_BAND_ID_KEY, 0)))
		var words := HudCraftingVocab.FOR_BAND_MARK_FORMAT % first_name if for_bands.size() == 1 \
			else HudCraftingVocab.FOR_BAND_MARK_MORE_FORMAT % [first_name, for_bands.size() - 1]
		var tip := HudCraftingVocab.SUGGESTION_TOOLTIP_SEPARATOR.join(lines)
		if low_tip != "":
			tip += HudCraftingVocab.SUGGESTION_TOOLTIP_SEPARATOR + low_tip
		marks.append(_mark(words, tip))
	elif purpose == HudCraftingVocab.ORDER_PURPOSE_MILITIA:
		marks.append(_mark(HudCraftingVocab.FOR_BAND_MARK_FORMAT % HudCraftingVocab.MILITIA_MARK_NAME, ""))
	return marks

## Kit made past what anyone lacks, up to the chief's goal.
static func _is_spare(order: Dictionary) -> bool:
	return int(order.get(HudCraftingVocab.ORDER_PURPOSE_KEY, HudCraftingVocab.ORDER_PURPOSE_OWN)) \
		== HudCraftingVocab.ORDER_PURPOSE_SPARE

## A durable band id's name, as the suggestion text wants it (`Callable(int) -> String`).
func _band_name_of(band_id: int) -> String:
	return HudFormat.band_name_for_id(bands, band_id)

func _mark(words: String, tip: String) -> Label:
	var mark := ProductionWidgets.label(words, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE, HudStyle.INK_DIM)
	mark.tooltip_text = tip
	mark.mouse_filter = Control.MOUSE_FILTER_PASS
	return mark

## `−` and `+` for one order, addressing it by its published index. `−` is dead at `made + 1`: a count at or
## below `made` would finish the order, and stopping one is the ✕'s job.
func _order_stepper(index: int, count: int, made: int, order_key: String) -> Dictionary:
	var minus := ProductionOrderRow.step_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "")
	minus.disabled = count - 1 <= made
	minus.tooltip_text = HudCraftingVocab.ORDER_COUNT_FLOOR_TOOLTIP if minus.disabled else HudCraftingVocab.ORDER_COUNT_TOOLTIP
	minus.set_meta(HudCraftingVocab.ORDER_DECREMENT_META, index)
	var plus := ProductionOrderRow.step_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, HudCraftingVocab.ORDER_COUNT_TOOLTIP)
	plus.set_meta(HudCraftingVocab.ORDER_INCREMENT_META, index)
	return {"minus": minus, "plus": plus, "step": _count_step("order:%s" % order_key, count, made,
		func(asked: int) -> void: order_count_changed.emit(index, asked))}

## `−` and `+` for a kit order, in WHOLE kits. `−` is dead when it would ask for no more than are made.
func _kit_stepper(kit_order: int, kits: int, kits_made: int) -> Dictionary:
	var minus := ProductionOrderRow.step_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "")
	minus.disabled = kits - 1 <= kits_made
	minus.tooltip_text = HudProductionVocab.KIT_COUNT_FLOOR_TOOLTIP if minus.disabled else HudProductionVocab.KIT_COUNT_TOOLTIP
	minus.set_meta(HudProductionVocab.KIT_COUNT_MINUS_META, kit_order)
	var plus := ProductionOrderRow.step_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, HudProductionVocab.KIT_COUNT_TOOLTIP)
	plus.set_meta(HudProductionVocab.KIT_COUNT_PLUS_META, kit_order)
	return {"minus": minus, "plus": plus, "step": _count_step("kitorder:%d" % kit_order, kits, kits_made,
		func(asked: int) -> void: kit_count_changed.emit(kit_order, asked))}

## What an order row's `−` and `+` count, over the `made` of it.
static func _count_step(key: String, count: int, made: int, send: Callable) -> Dictionary:
	return {"key": key, "count": count, "least": made + 1, "stepped": send,
		"format": func(shown: float) -> String: return HudProductionVocab.ROW_COUNT_FORMAT % [made, int(shown)]}

## One loose order: `[row, block]`. `first` is the first unit of High, the one place ↑ has nowhere to go.
func _item_block(index: int, order: Dictionary, key: String, bench: Dictionary, band: Dictionary,
		book: ProductionBook, first: bool, unit: Dictionary) -> Array:
	var open := _open_key == key
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ORDER_LIST_SEPARATION)
	var spec := _order_spec(index, order, key, band, book, open, HudCraftingVocab.NO_KIT_ORDER, first)
	unit["name"] = spec["name"]
	unit["icon"] = spec["icon"]
	var row := ProductionOrderRow.line(spec, level, func() -> void: _toggle_top(key), content_width)
	_wash(row, key)
	column.add_child(row)
	if open:
		column.add_child(_indented(_item_detail(index, order, bench, book)))
	return [row, ProductionOrderRow.block(column, open)]

## The open part of an order or kit part, set in under the row by the caret and dot columns.
func _indented(content: Control) -> Control:
	var pad := MarginContainer.new()
	var left := HudProductionVocab.ROW_GRIP_WIDTH + HudProductionVocab.ROW_CARET_WIDTH + HudProductionVocab.STATE_DOT_TARGET \
		+ float(HudProductionVocab.ROW_SEPARATION) * float(HudProductionVocab.DETAIL_INDENT_COLUMNS + 1)
	pad.add_theme_constant_override("margin_left", int(left))
	pad.add_theme_constant_override("margin_bottom", HudProductionVocab.PLACE_ROW_PADDING_V)
	pad.add_child(content)
	return pad

## **HOW AN ORDER STANDS, ONE ENTRY A LINE** (`ProductionOrderRow.status_lines`): the entry's dot in its own column,
## the words wrapping under the words.
func _status_block(lines: Array, index: int) -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	for entry_variant in lines:
		block.add_child(_status_line(entry_variant, index))
	return block

func _status_line(entry: Dictionary, index: int) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.set_meta(HudProductionVocab.DETAIL_STATUS_META, entry["state"])
	var words := ProductionWidgets.note(String(entry["text"]), HudStyle.INK)
	match entry["kind"]:
		ProductionOrderRow.LINE_REASON:
			words.set_meta(HudCraftingVocab.ORDER_REASON_META, index)
		ProductionOrderRow.LINE_FORECAST:
			words.set_meta(HudCraftingVocab.ORDER_SHORT_TO_FINISH_META, index)
		_:
			words.set_meta(HudProductionVocab.ORDER_STATE_WORDS_META, true)
	var dot := ProductionWidgets.state_dot(entry["state"])
	# The words beside it say it all: no hover of its own.
	dot.tooltip_text = ""
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	# As tall as one line of the words, so the dot stands by the first.
	dot.custom_minimum_size.y = words.get_theme_font("font").get_height(HudProductionVocab.SMALL_FONT_SIZE) \
		if words.get_theme_font("font") != null else HudProductionVocab.STATE_DOT_TARGET
	line.add_child(dot)
	line.add_child(words)
	return line

## One setting: its caption in the caption column, its value starting at the value edge.
func _detail_line(caption: String, content: Control) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var words := ProductionWidgets.label(caption, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	words.custom_minimum_size = Vector2(HudProductionVocab.DETAIL_LABEL_WIDTH, 0.0)
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(words)
	content.set_meta(HudProductionVocab.DETAIL_VALUE_META, caption)
	line.add_child(content)
	return line

func _detail_text(caption: String, text: String, ink: Color = HudStyle.INK) -> Control:
	return _detail_line(caption, ProductionWidgets.note(text, ink))

## **WHAT AN OPEN ITEM SHOWS**, in two blocks with a hairline between: how it stands (a line per entry, and Skip where
## it applies), then its settings in two columns. How many is the row's own stepper.
func _item_detail(index: int, order: Dictionary, bench: Dictionary, book: ProductionBook) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.DETAIL_BLOCK_SEPARATION)
	var status := _status_block(ProductionOrderRow.status_lines(order), index)
	if _skip_applies(index, order, bench):
		# The amber underlined link, as the bench has always drawn it.
		var skip := HudWidgets.build_inline_link(HudCraftingVocab.AUTO_SKIP_LINK, HudStyle.WARN,
			func() -> void: auto_skip_requested.emit())
		ProductionWidgets.raise_to_floor(skip)
		skip.set_meta(HudCraftingVocab.AUTO_SKIP_META, true)
		skip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		status.add_child(skip)
	column.add_child(status)
	column.add_child(ProductionWidgets.section_rule())
	column.add_child(_settings(index, order, book))
	return column

func _settings(index: int, order: Dictionary, book: ProductionBook) -> Control:
	var settings := VBoxContainer.new()
	settings.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	settings.add_child(_detail_line(HudProductionVocab.DETAIL_PRIORITY, _priority_picker(index, order)))
	var crew := HFlowContainer.new()
	crew.add_theme_constant_override("h_separation", HudProductionVocab.ROW_SEPARATION)
	crew.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	crew.add_child(ProductionWidgets.label(_crew_words(order, book), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK))
	var marks := _crew_bar(order, book)
	if marks != null:
		crew.add_child(marks)
	settings.add_child(_detail_line(HudProductionVocab.DETAIL_CRAFTERS, crew))
	var recipe := book.recipe(String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")))
	var label := String(recipe.get(HudCraftingVocab.RECIPE_LABEL_KEY, ""))
	if label != "":
		settings.add_child(_detail_text(HudProductionVocab.DETAIL_RECIPE, label))
	var grade := String(order.get(HudCraftingVocab.ORDER_OUTPUT_GRADE_KEY, ""))
	if grade != "":
		settings.add_child(_detail_text(HudProductionVocab.DETAIL_GRADE, grade))
	var aside := _drawn_total(order.get(HudCraftingVocab.ORDER_DRAWN_INPUTS_KEY, []))
	if aside > 0.0:
		settings.add_child(_detail_text(HudProductionVocab.DETAIL_SET_ASIDE, ProductionWidgets.amount_text(aside)))
	var lent := int(order.get(HudCraftingVocab.ORDER_LENT_TO_HUNT_KEY, 0))
	if lent > 0:
		settings.add_child(_detail_text(HudProductionVocab.DETAIL_LENT, HudProductionVocab.DETAIL_LENT_FORMAT % lent))
	if _is_spare(order):
		var spare := _detail_text(HudProductionVocab.DETAIL_SPARE_CAPTION, HudProductionVocab.DETAIL_SPARE)
		spare.set_meta(HudProductionVocab.DETAIL_SPARE_META, index)
		settings.add_child(spare)
	return settings

## The three levels, each as wide as its word.
func _priority_picker(index: int, order: Dictionary) -> Control:
	var picker := ProductionWidgets.raise_to_floor(HudWidgets.build_work_priority_picker(func(level_pick: String) -> void:
		_set_priority(index, HudWorkVocab.work_priority_of(level_pick)),
		HudWorkVocab.work_priority_of(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL)),
		false))
	for grid in picker.find_children("*", "GridContainer", true, false):
		for cell in grid.get_children():
			(cell as Control).size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	picker.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return picker

## `2 at the loom · 1 by hand`, or `None yet`.
func _crew_words(order: Dictionary, book: ProductionBook) -> String:
	var at_tool := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0))
	var by_hand := int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
	var parts: Array[String] = []
	if at_tool > 0:
		parts.append(HudProductionVocab.DETAIL_CREW_AT_TOOL_FORMAT % [at_tool,
			_tool_name(String(order.get(HudCraftingVocab.ORDER_BENCH_TOOL_KEY, "")), book)])
	if by_hand > 0:
		parts.append(HudProductionVocab.DETAIL_CREW_BY_HAND_FORMAT % by_hand)
	return HudProductionVocab.DETAIL_CREW_SEPARATOR.join(parts) if not parts.is_empty() \
		else HudProductionVocab.DETAIL_CREW_NONE

## **ONE KIT ORDER, drawn where its first part sits**, in the same row design as an item. Dot: working when any part
## is staffed, else the most severe part's state. Bar: `(done + Σ count × part fraction) / total`, count: made of
## total, status: the first part blocked at danger (named), else the longest estimate when every unfinished part
## has a rate, else Queued. ↑ and ✕ act on the whole kit. Open, its parts follow as the same rows.
func _kit_block(kit_order: int, orders: Array, keys: Array, bench: Dictionary, band: Dictionary,
		book: ProductionBook, first: bool, unit: Dictionary) -> Array:
	var record := {}
	for record_variant in bench.get(HudCraftingVocab.BENCH_KIT_ORDERS_KEY, []):
		if record_variant is Dictionary and int((record_variant as Dictionary).get(
				HudCraftingVocab.KIT_ORDER_ID_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			record = record_variant
	var kit_id := String(record.get(HudCraftingVocab.KIT_ORDER_KIT_ID_KEY, ""))
	var need := ProductionKits.need_in(band, kit_id)
	var done := int(record.get(HudCraftingVocab.KIT_ORDER_DONE_KEY, 0))
	var made := done
	var total := done
	var work_done := float(done)
	var part_indices: Array[int] = []
	var parts: Array = []
	var any_worked := false
	# What stops the part that speaks for a stopped kit, a reason an entry: the first part at the worst severity (danger
	# before neutral).
	var part_stops: Array[Dictionary] = []
	var stopped_part := ""
	var all_rated := true
	var longest := 0
	for index in range(orders.size()):
		if not (orders[index] is Dictionary) or int((orders[index] as Dictionary).get(
				HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) != kit_order:
			continue
		var order: Dictionary = orders[index]
		var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
		var part_made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
		part_indices.append(index)
		parts.append(order)
		made += part_made
		total += count
		work_done += float(count) * ProductionBenchRows.progress_fraction(order)
		if ProductionStates.state_of_order(order) == ProductionStates.WORKING:
			any_worked = true
		var stops := ProductionOrderRow.stops_of(order)
		if not stops.is_empty() and (part_stops.is_empty()
				or (stops[0]["severity"] == HudCraftingVocab.SEVERITY_DANGER and part_stops[0]["severity"] != stops[0]["severity"])):
			part_stops = stops
			stopped_part = ProductionBenchRows.order_name(order, book)
		if part_made < count:
			var turns := ProductionOrderRow.turns_left(order)
			if turns <= 0:
				all_rated = false
			longest = maxi(longest, turns)
	var dot := ProductionStates.WORKING if any_worked else ProductionStates.worst_of(parts)
	if dot == ProductionStates.IDLE:
		dot = ProductionStates.QUEUED
	var status: Array[Dictionary] = []
	if dot == ProductionStates.WORKING:
		# The longest part's estimate, only when every unfinished part has one; a stopped part is still named.
		status.append(ProductionOrderRow.status_line(ProductionOrderRow.working_words(longest if all_rated else 0),
			ProductionStates.WORKING, ProductionOrderRow.LINE_STATE))
	for stop in part_stops:
		status.append(ProductionOrderRow.status_line(
			HudProductionVocab.ROW_PART_REASON_FORMAT % [stopped_part, String(stop["text"])],
			ProductionStates.SHORT_INPUT if stop["severity"] == HudCraftingVocab.SEVERITY_DANGER else ProductionStates.SHORT_HANDS,
			ProductionOrderRow.LINE_REASON))
	if status.is_empty():
		status.append(ProductionOrderRow.status_line(HudProductionVocab.STATE_TIP_QUEUED, ProductionStates.QUEUED,
			ProductionOrderRow.LINE_STATE))
	var key := _kit_key(kit_order)
	var open := _open_key == key
	var kit_name := ProductionKits.kit_name(need, kit_id)
	var kits := int(record.get(HudCraftingVocab.KIT_ORDER_KITS_KEY, 0))
	var kits_made := int(record.get(HudCraftingVocab.KIT_ORDER_KITS_MADE_KEY, 0))
	var buttons := _kit_stepper(kit_order, kits, kits_made)
	var spec := {
		"key": key, "inset": HudProductionVocab.GROUP_INDENT, "caret": _caret_of(open), "dot": dot, "open": open, "grip": true,
		"icon": ProductionMakeListView.kit_icon(kit_id, need), "name": kit_name,
		"bar": clampf(work_done / float(total), 0.0, 1.0) if total > 0 else 0.0, "bar_ink": HudStyle.SIGNAL,
		"count": HudProductionVocab.ROW_COUNT_FORMAT % [kits_made, kits], "minus": buttons["minus"], "plus": buttons["plus"],
		"step": buttons["step"],
		"dot_tip": ProductionOrderRow.joined(status),
	}
	unit["name"] = kit_name
	unit["icon"] = spec["icon"]
	if not first:
		spec["up"] = _up_button(HudCraftingVocab.KIT_ORDER_RAISE_TOOLTIP, HudCraftingVocab.KIT_ORDER_RAISE_META,
			kit_order, func() -> void: _raise_kit(kit_order))
	spec["remove"] = _remove_button(HudCraftingVocab.KIT_ORDER_REMOVE_TOOLTIP, HudCraftingVocab.KIT_ORDER_REMOVE_META,
		kit_order, func() -> void: kit_remove_requested.emit(kit_order))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ORDER_LIST_SEPARATION)
	var row := ProductionOrderRow.line(spec, level, func() -> void: _toggle_top(key), content_width)
	_wash(row, key)
	column.add_child(row)
	if open:
		column.add_child(_indented(_status_block(status, KIT_STATUS_INDEX)))
		for index in part_indices:
			column.add_child(_part_row(kit_order, index, orders[index], keys[index], band, book))
	var block := ProductionOrderRow.block(column, open)
	block.set_meta(HudCraftingVocab.KIT_ORDER_BOX_META, kit_order)
	return [row, block]

## One part of an open kit: the same row, shifted right as a whole with a guide line down its left, its count
## as plain text, no ↑ or ✕ (their slots stay) and nothing to open: its full reason is on the hover.
func _part_row(kit_order: int, index: int, order: Dictionary, key: String, band: Dictionary,
		book: ProductionBook) -> Control:
	var row := ProductionOrderRow.line(_order_spec(index, order, key, band, book, false, kit_order), level, Callable(), content_width)
	row.set_meta(HudCraftingVocab.KIT_ORDER_PART_META, index)
	return row

# ---- suggestions -----------------------------------------------------------------------------------

## What to make next, in the sim's own order (never re-sorted or capped). Absent when nobody is going without.
## Coming-up-only entries sit under a small subhead, drawn only when one exists.
func _suggestions(band: Dictionary, book: ProductionBook) -> Control:
	var suggestions: Array = band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, [])
	if suggestions.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.SUGGESTION_SEPARATION)
	section.add_child(ProductionWidgets.section_heading(HudProductionVocab.SECTION_SUGGESTED))
	if _picker_item != "" and not _picker_still_valid(band, suggestions, book):
		_picker_item = ""
	var skipped: Array = (band.get(HudCraftingVocab.BAND_BENCH_KEY, {}) as Dictionary).get(
		HudCraftingVocab.BENCH_AUTO_SKIPPED_KEY, [])
	var coming_up_head_drawn := false
	for suggestion_variant in suggestions:
		if not (suggestion_variant is Dictionary):
			continue
		var suggestion: Dictionary = suggestion_variant
		var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
		if ProductionSuggestionText.is_coming_up_only(suggestion) and not coming_up_head_drawn:
			coming_up_head_drawn = true
			section.add_child(ProductionWidgets.cap(HudCraftingVocab.SUGGESTIONS_COMING_UP_HEAD))
		var offers := ProductionMakePicker.offers_for(band, item_id, book)
		var row := _suggestion_row(suggestion, band, offers, skipped.has(item_id), book)
		if _picker_item != item_id:
			section.add_child(row)
			continue
		# The open picker stands close under its row, set in under the name.
		var entry := VBoxContainer.new()
		entry.add_theme_constant_override("separation", HudProductionVocab.ORDER_LIST_SEPARATION)
		entry.add_child(row)
		entry.add_child(_under_name(_recipe_picker(item_id, ProductionSuggestionText.item_name(item_id, offers), offers,
			int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0)), book)))
		section.add_child(entry)
	return section

## Set in to the name's left edge in a Make-next row.
func _under_name(content: Control) -> Control:
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left",
		int(HudProductionVocab.ROW_ICON_SIZE) + ProductionOrderRow.separation(level))
	pad.add_child(content)
	return pad

## **ONE SUGGESTION**: icon | `<Item> ×N` over the consequence | Make.
## The sources, the shortfall and the Auto-skipped note ride the hover; a refused item says why under its name.
func _suggestion_row(suggestion: Dictionary, band: Dictionary, offers: Array, skipped: bool,
		book: ProductionBook) -> Control:
	var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
	var count := int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0))
	var coming_up_only := ProductionSuggestionText.is_coming_up_only(suggestion)
	var material := ProductionSuggestionText.is_material(offers)
	var tip := ProductionSuggestionText.coming_up_tooltip(suggestion) if coming_up_only \
		else ProductionSuggestionText.tooltip(suggestion, material, book, _band_name_of)
	var status: String
	var ink: Color
	if coming_up_only:
		# NEUTRAL: nobody is without it yet, so no amber - only when the stock runs out.
		status = ProductionSuggestionText.wear_out_text(suggestion)
		ink = HudStyle.INK_DIM
	else:
		status = ProductionSuggestionText.consequence(suggestion, offers, book, herd_label_for_id, _band_name_of)
		var upcoming := int(suggestion.get(HudCraftingVocab.SUGGESTION_UPCOMING_COUNT_KEY, 0))
		if upcoming > 0:
			status += HudCraftingVocab.SUGGESTION_WEARING_OUT_NOTE_FORMAT % upcoming
		# AMBER: people are working short right now. A bench tool is an opportunity and nobody is short.
		ink = HudStyle.INK_DIM if not ProductionSuggestionText.bench_source(suggestion).is_empty() else HudStyle.WARN
	var short_text := ProductionSuggestionText.shortfall_text(
		suggestion.get(HudCraftingVocab.SUGGESTION_SHORTFALLS_KEY, []),
		HudCraftingVocab.SUGGESTION_SHORTFALL_TAIL_FORMAT, count)
	if skipped:
		tip = HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(PackedStringArray([tip, ProductionSuggestionText.auto_skipped_note(offers)]))
	elif short_text != "":
		tip = HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(PackedStringArray([tip, short_text]))
	# A refused item keeps its row: a dead Make, and the offer's own reason in the status column.
	if not ProductionMakePicker.any_queueable(offers) and not offers.is_empty():
		var reason := String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_REASON_KEY, ""))
		if reason != "":
			status = reason
			ink = HudStyle.INK_FAINT
	var chips: Array = []
	var tribe_mark := HudCraftingVocab.for_tribe_mark(
		int(suggestion.get(HudCraftingVocab.SUGGESTION_FOR_TRIBE_COUNT_KEY, 0)), count, TribeRoster.is_ward(band))
	if tribe_mark != "":
		chips.append(ProductionWidgets.label(tribe_mark, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE, HudStyle.INK_DIM))
	var spec := {
		"key": item_id, "icon": ProductionWidgets.icon_for(item_id),
		"name": HudCraftingVocab.SUGGESTION_TITLE_FORMAT % [ProductionSuggestionText.item_name(item_id, offers), count],
		"chips": chips, "status": status, "status_ink": ink, "status_tip": tip,
		"action": _queue_button(item_id, count, offers),
		"dim": HudCraftingVocab.AUTO_SKIPPED_DIM_ALPHA if skipped else 1.0,
	}
	var row := ProductionOrderRow.suggestion_line(spec, level)
	row.set_meta(HudCraftingVocab.SUGGESTION_META, item_id)
	return row

## **SKIP LIVES ON A WAITING AUTO HEAD** (never the chief's: the server refuses that skip) only when what stops it is a shortage (`danger`): the server's skip
## check ignores the crew prompt, so a link on `No spare hands` would be refused.
func _skip_applies(index: int, order: Dictionary, bench: Dictionary) -> bool:
	return bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false)) \
		and index == HudCraftingVocab.ORDER_HEAD_INDEX \
		and bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)) \
		and not bool(order.get(HudCraftingVocab.ORDER_BY_CHIEF_KEY, false)) \
		and String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, "")) != "" \
		and String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) == HudCraftingVocab.SEVERITY_DANGER

## The crew's marks, `null` where there is nobody to draw and no room for anybody.
func _crew_bar(order: Dictionary, book: ProductionBook) -> Control:
	var at_tool := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0))
	var by_hand := int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
	var room := maxi(int(order.get(HudCraftingVocab.ORDER_CREW_CAP_KEY, 0)) - at_tool - by_hand, 0)
	if at_tool + by_hand + room == 0:
		return null
	var tool_id := String(order.get(HudCraftingVocab.ORDER_BENCH_TOOL_KEY, ""))
	var bar := CrewSplitMarks.build(0, at_tool, by_hand, _tool_name(tool_id, book), 0, false, 0, room)
	bar.custom_minimum_size.x = maxf(bar.custom_minimum_size.x, HudCraftingVocab.ORDER_CREW_BAR_WIDTH)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.align_start = true
	return bar

## The bench tool's on-screen name — the display name of the recipe that makes it, lower-cased.
func _tool_name(tool_id: String, book: ProductionBook) -> String:
	if tool_id == "":
		return ""
	for recipe_variant in book.recipes:
		if not (recipe_variant is Dictionary):
			continue
		for output_variant in (recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
			if output_variant is Dictionary and String((output_variant as Dictionary).get(
					HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, "")) == tool_id:
				var recipe_name := String((recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
				if recipe_name != "":
					return recipe_name.to_lower()
	return tool_id

## **QUEUE** — live when any recipe of the item is `queueable`, short of material or not. One recipe queues
## the suggestion's whole count at once; several open the recipe picker under the row.
func _queue_button(item_id: String, count: int, offers: Array) -> Control:
	var button := Button.new()
	button.text = HudCraftingVocab.SUGGESTION_QUEUE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudCraftingVocab.SUGGESTION_QUEUE_META, item_id)
	button.disabled = count < 1 or not ProductionMakePicker.any_queueable(offers)
	if button.disabled:
		return button
	if offers.size() == 1:
		var recipe_id := String((offers[0] as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
		button.pressed.connect(func() -> void: enqueue_requested.emit(recipe_id, count))
	else:
		button.pressed.connect(func() -> void:
			_picker_item = "" if _picker_item == item_id else item_id
			_picker_choice = ProductionMakePicker.default_choice(offers)
			view_changed.emit())
	return button

func _recipe_picker(item_id: String, item_name: String, offers: Array, count: int, book: ProductionBook) -> Control:
	if not ProductionMakePicker.choice_is_queueable(offers, _picker_choice):
		_picker_choice = ProductionMakePicker.default_choice(offers)
	return ProductionMakePicker.build(item_name, offers, book, _picker_choice, count, false,
		func(recipe_id: String) -> void: _picker_choice = recipe_id,
		Callable(),
		func() -> void:
			var chosen := _picker_choice
			_picker_item = ""
			if chosen != "":
				enqueue_requested.emit(chosen, count)
			view_changed.emit(),
		func() -> void:
			_picker_item = ""
			view_changed.emit(),
		HudCraftingVocab.PICKER_START, ProductionWidgets.icon_for(item_id))

## The picker's suggestion must still be published and still have several recipes to choose between.
func _picker_still_valid(band: Dictionary, suggestions: Array, book: ProductionBook) -> bool:
	for suggestion in suggestions:
		if suggestion is Dictionary and String((suggestion as Dictionary).get(
				HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, "")) == _picker_item:
			return ProductionMakePicker.offers_for(band, _picker_item, book).size() > 1
	return false

## Σ of a `{material_id, amount}` list.
static func _drawn_total(rows: Variant) -> float:
	var total := 0.0
	if rows is Array:
		for row in rows:
			if row is Dictionary:
				total += float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0))
	return total

## `fibre 3.2 · hide 1.0` — a `{material_id, amount}` list in words, for a tooltip.
static func _drawn_clauses(rows: Variant) -> String:
	var clauses: Array[String] = []
	if rows is Array:
		for row in rows:
			if row is Dictionary:
				clauses.append(HudCraftingVocab.ASIDE_CLAUSE_FORMAT % [
					String((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_MATERIAL_ID_KEY, "")),
					ProductionWidgets.amount_text(float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0)))])
	return HudCraftingVocab.ASIDE_SEPARATOR.join(clauses)

static func _crew_of(order: Dictionary) -> int:
	return int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0)) \
		+ int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
