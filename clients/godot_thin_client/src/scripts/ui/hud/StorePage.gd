class_name StorePage
extends PanelContainer

## **THE STORE PAGE** (#1077): the one page for a tile store of ours that stands, is being built or is falling in, and for a
## standing monument (no list of goods), a WORK SURFACE ON THE STAGE (`HudStageVocab.ID_STORE`, shown by `SupplyController.open_store_page`).
## The node IS the card: no scrim, no full-window catcher, so the map and the docks beside it stay live. The stage sets `room_bounds` to
## its region and calls `refit()`, which sizes and centres the card in it. Top to bottom: the title (`Storehouse · 50 / 200`), who owns it and the workers
## on it, its state, who may use it; the ladder chip; what it holds, one row per good with its goal beside it (a tribe's store only:
## a band's own shows what it holds); and the footer, Fetch and Stop, or `Take over` / `Send workers` while nobody does. **ONLY THE LIST OF GOODS
## SCROLLS**: the head and footer stay put, `Add a good` stays under the list, and the page grows with its content up to the stage
## region's height less `STORE_PAGE_REGION_MARGIN`.
##
## The goals are `store_goal <f> <x> <y> <branch> <good> <n|clear>`: the most of a good the store takes from the tribe's bands; unset
## takes whatever they can spare, 0 takes none. The sim refuses a goal for a tribe with no leader, so then the steppers are ABSENT (the
## goal reads as text), not disabled. The page PLANS nothing: every press emits one verb, shows the new face at once and drops it when
## the next snapshot (`refresh`) brings the real one. Rebuilt whole on every change. The chip, who-for picker and footer commands come
## in on the view as callables (`SupplyController.store_view`), so this node holds no commands of its own but the goals.

signal goal_requested(good: String, value: int, clear: bool)
## The page was put away (by the stage's closer, whatever route closed it).
signal closed
## The ✕ or a command's follow-through asks to leave: the owner closes the stage entry (which runs `put_away`).
signal close_requested
## The content was rebuilt (a goal pressed, a good added, a snapshot): the stage refits the page to its region.
signal rebuilt

## The stage region the card sizes and centres itself in (`StageController._attach` sets it).
var room_bounds: Control = null

var _view: Dictionary = {}
var _names: Dictionary = {}
var _count_names: Dictionary = {}
## `{good: goal}` shown ahead of the snapshot (`GOAL_UNSET` for a clear).
var _pending: Dictionary = {}
var _shift_held := false
## A tribe goods store lists EVERY good it can take (a store takes any good by default): the order the rows were fixed in when the page
## opened, held goods most first, then goods with a goal and none held, then the rest, each by name. It is not re-sorted while the page
## is open, so a press on a row never moves it from under the pointer; a good that first appears while open is appended.
var _order: Array = []

## Not shown until opened; set here and not in `_ready`, which runs when the stage first parents the page, after `open`.
func _init() -> void:
	visible = false

func _ready() -> void:
	name = HudStoresVocab.STORE_PAGE_NAME
	mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(HudStoresVocab.SHEET_PADDING)
	add_theme_stylebox_override("panel", style)

func is_open() -> bool:
	return visible

func set_names(names: Dictionary) -> void:
	_names = names

func set_count_names(count_names: Dictionary) -> void:
	_count_names = count_names

## `view`: see `SupplyController.store_view`.
func open(view: Dictionary) -> void:
	_view = view
	_pending = {}
	_order = _opening_order(view.get("improvement", {})) if _lists_every_good() else []
	visible = true
	_rebuild()

func refresh(view: Dictionary) -> void:
	_view = view
	_pending = {}
	if visible:
		if view.is_empty():
			close()
		else:
			_rebuild()

## Leave: the owner closes the stage entry, whose closer runs `put_away`. With no owner listening the page puts itself away.
func close() -> void:
	if not visible:
		return
	if close_requested.get_connections().is_empty():
		put_away()
	else:
		close_requested.emit()

## The stage's closer: the page is not open any more and holds nothing of the last sitting.
func put_away() -> void:
	if not visible:
		return
	visible = false
	_pending = {}
	_order = []
	for child in get_children():
		child.queue_free()
	closed.emit()

func view() -> Dictionary:
	return _view

func _input(event: InputEvent) -> void:
	if event is InputEventWithModifiers:
		_shift_held = (event as InputEventWithModifiers).shift_pressed

func _label(text: String, size: int, ink: Color, wrap: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

## The bands' own goods under the roof, by good, most first (`Spears 10, Hide 6`): the line's hover. `""` where none is published.
static func sheltered_tip(improvement: Dictionary, names: Dictionary) -> String:
	var kept: Array = []
	for entry in improvement.get("stored_goods", []):
		if entry is Dictionary and float((entry as Dictionary).get("sheltered", 0.0)) > 0.0:
			kept.append(entry)
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["sheltered"]) > float(b["sheltered"]))
	var parts: PackedStringArray = []
	for entry in kept:
		parts.append(HudWorkVocab.STORE_GOODS_LINE_FORMAT % [HudStoresVocab.good_title(String(entry["good"]), names),
			maxi(roundi(float(entry["sheltered"])), 1)])
	return HudStoresVocab.STORE_PAGE_SHELTERED_SEPARATOR.join(parts)

## What the store holds and what has a goal: `[{good, held, goal}]`, held goods most first, then goal-only goods by name.
static func rows_of(improvement: Dictionary) -> Array:
	var goals := {}
	for goal in improvement.get("store_goals", []):
		if goal is Dictionary:
			goals[String((goal as Dictionary).get("good", ""))] = int((goal as Dictionary).get("value", 0))
	var rows: Array = []
	var seen := {}
	# A food store has the one row, Food, held or not.
	if not HudWorkVocab.is_goods_store(improvement):
		return [{"good": HudStoresVocab.GOOD_FOOD, "held": SupplyPlan.held_of(improvement, HudStoresVocab.GOOD_FOOD),
			"goal": int(goals.get(HudStoresVocab.GOOD_FOOD, HudStoresVocab.GOAL_UNSET))}]
	for good in SupplyPlan.held_goods(improvement):
		seen[String(good)] = true
		rows.append({"good": String(good), "held": SupplyPlan.held_of(improvement, String(good)),
			"goal": int(goals.get(String(good), HudStoresVocab.GOAL_UNSET))})
	var rest: Array = []
	for good in goals:
		if not seen.has(good):
			rest.append(String(good))
	rest.sort()
	for good in rest:
		rows.append({"good": good, "held": 0, "goal": int(goals.get(good, HudStoresVocab.GOAL_UNSET))})
	return rows

## Does this page list every good the store can take (a goods store of our tribe, which offers goals), not just what it holds?
func _lists_every_good() -> bool:
	return bool(_view.get("holds_goods", false)) and bool(_view.get("goals", false)) \
		and HudWorkVocab.is_goods_store(_view.get("improvement", {}))

## The order a full list opens in: what is held (most first), what has a goal and none held (by name), then every other good the
## rosters know (by name). Fodder is cargo, not a good a store keeps, and a bench tool is listed only where one really lies in the store.
func _opening_order(improvement: Dictionary) -> Array:
	var held_ids: Array = []
	var goal_ids: Array = []
	var seen := {}
	for row in rows_of(improvement):
		var good := String((row as Dictionary)["good"])
		seen[good] = true
		(held_ids if int((row as Dictionary)["held"]) > 0 else goal_ids).append(good)
	var rest: Array = []
	var ids := {}
	for id in MaterialCarry.ids():
		ids[String(id)] = true
	for id in _names:
		ids[String(id)] = true
	ids.erase(HudConst.CARGO_ITEM_FODDER)
	for tool in _view.get("bench_tools", []):
		ids.erase(String(tool))
	for id in ids:
		if not seen.has(id):
			rest.append(id)
	var by_name := func(a: String, b: String) -> bool:
		return HudStoresVocab.good_title(a, _names) < HudStoresVocab.good_title(b, _names)
	goal_ids.sort_custom(by_name)
	rest.sort_custom(by_name)
	return held_ids + goal_ids + rest

## The rows to draw: every good in `_order` where the page lists every good, else what is held or has a goal.
func _rows(improvement: Dictionary) -> Array:
	var rows := rows_of(improvement)
	if not _lists_every_good():
		return rows
	var by_good := {}
	for row in rows:
		by_good[String((row as Dictionary)["good"])] = row
		if not _order.has(String((row as Dictionary)["good"])):
			_order.append(String((row as Dictionary)["good"]))
	var out: Array = []
	for good in _order:
		out.append(by_good.get(good, {"good": good, "held": 0, "goal": HudStoresVocab.GOAL_UNSET}))
	return out

func _goal_of(row: Dictionary) -> int:
	return int(_pending.get(String(row["good"]), row["goal"]))

func _rebuild() -> void:
	var kept_scroll := _scroll_value()
	for child in get_children():
		remove_child(child)
		child.queue_free()
	if _view.is_empty():
		return
	var improvement: Dictionary = _view.get("improvement", {})
	custom_minimum_size.x = minf(HudStoresVocab.STORE_SHEET_WIDTH, _room().size.x)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	add_child(column)
	column.add_child(_header())
	for key in ["owner_line", "state_line", "reach_line", "sheltered_line"]:
		var text := String(_view.get(key, ""))
		if text != "":
			var line := _label(text, HudStoresVocab.BODY_FONT_SIZE, HudStyle.WARN if key == "state_line" and bool(_view.get("state_warn", false)) \
				else HudStyle.INK_DIM, true)
			line.set_meta("store_page_" + key, text)
			if key == "sheltered_line":
				line.set_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META, text)
				line.tooltip_text = sheltered_tip(improvement, _names)
				line.mouse_filter = Control.MOUSE_FILTER_PASS
			column.add_child(line)
	var chip_factory: Variant = _view.get("chip", null)
	if chip_factory is Callable and (chip_factory as Callable).is_valid():
		var chip: Control = (chip_factory as Callable).call()
		if chip != null:
			chip.set_meta(HudStoresVocab.STORE_PAGE_CHIP_META, true)
			column.add_child(chip)
	var scroll: ScrollContainer = null
	var holds_goods := bool(_view.get("holds_goods", false))
	if holds_goods:
		var led := bool(_view.get("led", false))
		var goals := bool(_view.get("goals", false))
		if goals:
			var hint := _label(HudStoresVocab.STORE_SHEET_HINT if led else HudStoresVocab.STORE_SHEET_NO_LEADER,
				HudStoresVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM if led else HudStyle.WARN, true)
			hint.set_meta("store_goal_hint", led)
			column.add_child(hint)
		scroll = ScrollContainer.new()
		scroll.name = "GoodsScroll"
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.set_meta(HudStoresVocab.STORE_PAGE_LIST_SCROLL_META, true)
		var list := VBoxContainer.new()
		list.name = "GoodsList"
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_theme_constant_override("separation", 4)
		scroll.add_child(list)
		column.add_child(scroll)
		for row in _rows(improvement):
			list.add_child(_row(row as Dictionary, led and goals, goals))
	column.add_child(_footer())
	_after_build.call_deferred(scroll, kept_scroll)

## The room the card sizes itself in: the stage's region (`room_bounds`), the viewport where none is set (a page built outside the stage).
func _room() -> Rect2:
	if room_bounds != null and is_instance_valid(room_bounds):
		return room_bounds.get_global_rect()
	return get_viewport_rect() if is_inside_tree() else Rect2(Vector2.ZERO, Vector2(HudStoresVocab.STORE_SHEET_WIDTH, 720.0))

## **THE PAGE GROWS WITH ITS CONTENT, THEN ONLY THE LIST SCROLLS, INSIDE THE STAGE REGION.** The list's own height is its content's while
## that fits in the region less the margin (so a short list leaves no empty scroll area); past it the list takes what is left and scrolls.
## The stage calls this when it shows the page, when a dock moves, the event bar appears or grows and when the window resizes; the page
## asks for it (`rebuilt`) after every rebuild, once the labels have wrapped at the card's width. A refit never rebuilds: the scroll
## position is the player's.
func refit() -> void:
	if not visible or _view.is_empty() or get_child_count() == 0:
		return
	var column := get_child(0) as Control
	var scroll: ScrollContainer = null
	for node in find_children("*", "ScrollContainer", true, false):
		if (node as Node).has_meta(HudStoresVocab.STORE_PAGE_LIST_SCROLL_META):
			scroll = node as ScrollContainer
	var room := _room()
	var width := minf(HudStoresVocab.STORE_SHEET_WIDTH, room.size.x)
	custom_minimum_size = Vector2(width, 0.0)
	size = Vector2(width, 0.0)
	if scroll != null:
		var list := scroll.get_child(0) as Control
		scroll.custom_minimum_size.y = 0.0
		var fixed := column.get_combined_minimum_size().y + get_theme_stylebox("panel").get_minimum_size().y
		var left := room.size.y - 2.0 * HudStoresVocab.STORE_PAGE_REGION_MARGIN - fixed
		scroll.custom_minimum_size.y = clampf(list.get_combined_minimum_size().y, 0.0, maxf(left, 0.0))
	size = Vector2(width, 0.0)
	global_position = room.position + Vector2(maxf((room.size.x - size.x) * 0.5, 0.0), maxf((room.size.y - size.y) * 0.5, 0.0))

func _after_build(scroll: ScrollContainer, kept_scroll: int) -> void:
	if not is_instance_valid(self) or not visible:
		return
	rebuilt.emit()
	refit()
	_settle_scroll.call_deferred(scroll, kept_scroll)

func _footer() -> Control:
	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.set_meta(HudStoresVocab.STORE_PAGE_FOOTER_META, true)
	footer.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	var who: Variant = _view.get("who_picker", null)
	if who is Callable and (who as Callable).is_valid():
		var picker: Control = (who as Callable).call()
		if picker != null:
			footer.add_child(picker)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	if bool(_view.get("can_fetch", false)):
		var fetch := Button.new()
		fetch.text = HudStoresVocab.FETCH_BUTTON
		fetch.tooltip_text = HudStoresVocab.FETCH_TIP
		fetch.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(fetch, "primary")
		fetch.set_meta("store_fetch", String(_view.get("branch", "")))
		fetch.pressed.connect(func() -> void:
			var go: Callable = _view.get("fetch", Callable())
			if go.is_valid():
				go.call())
		footer.add_child(fetch)
	var looked_after := bool(_view.get("looked_after", false))
	var action := Button.new()
	action.focus_mode = Control.FOCUS_NONE
	if looked_after:
		action.text = HudStoresVocab.STORE_PAGE_STOP
		action.tooltip_text = String(_view.get("stop_tip", ""))
		HudStyle.apply_button(action, "ghost")
		action.add_theme_color_override("font_color", HudStyle.DANGER)
		action.set_meta("store_page_stop", true)
		action.pressed.connect(func() -> void:
			var stop: Callable = _view.get("stop", Callable())
			if stop.is_valid():
				stop.call()
			close())
	else:
		var take_over := bool(_view.get("take_over", false))
		action.text = HudStoresVocab.STORE_PAGE_TAKE_OVER if take_over else HudStoresVocab.STORE_PAGE_SEND_WORKERS
		action.tooltip_text = HudStoresVocab.STORE_PAGE_TAKE_OVER_TIP if take_over else HudStoresVocab.STORE_PAGE_SEND_WORKERS_TIP
		HudStyle.apply_button(action, "primary")
		action.set_meta(HudStoresVocab.STORE_PAGE_TAKE_OVER_META if take_over else HudStoresVocab.STORE_PAGE_SEND_WORKERS_META, true)
		action.pressed.connect(func() -> void:
			var look: Callable = _view.get("keep", Callable())
			if look.is_valid():
				look.call()
			close())
	footer.add_child(action)
	return footer

## The scroll position of the list now on screen, so a press does not send the player back to the top.
func _scroll_value() -> int:
	for node in find_children("*", "ScrollContainer", true, false):
		if (node as Node).has_meta(HudStoresVocab.STORE_PAGE_LIST_SCROLL_META):
			return (node as ScrollContainer).scroll_vertical
	return 0

func _settle_scroll(scroll: ScrollContainer, value: int) -> void:
	if is_instance_valid(scroll):
		scroll.scroll_vertical = value

func _header() -> Control:
	var row := HBoxContainer.new()
	var title_text := String(_view.get("title", ""))
	var title := _label(title_text, HudStoresVocab.TITLE_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.set_meta("store_goal_title", title_text)
	row.add_child(title)
	var close_button := Button.new()
	close_button.text = HudStoresVocab.CLOSE_GLYPH
	close_button.tooltip_text = HudStoresVocab.CLOSE_TIP
	close_button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(close_button, "ghost")
	close_button.pressed.connect(close)
	close_button.set_meta(HudStoresVocab.STORE_SHEET_CLOSE_META, true)
	row.add_child(close_button)
	return row

## One good: its stock, and its goal where the page offers goals (steppers while `led`, text without a leader).
func _row(row: Dictionary, led: bool, goals: bool) -> Control:
	var good := String(row["good"])
	var goal := _goal_of(row)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.y = HudStoresVocab.STORE_SHEET_ROW_HEIGHT
	panel.add_theme_stylebox_override("panel", HudStyle.readout_stylebox())
	panel.set_meta("store_goal_row", good)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	panel.add_child(line)
	var mark := HudWidgets.good_mark(ProductionWidgets.icon_for(good), HudStoresVocab.ICON_SIZE)
	line.add_child(mark)
	var name_label := _label(HudStoresVocab.good_title(good, _names), HudStoresVocab.BODY_FONT_SIZE + 1, HudStyle.INK)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(name_label)
	var stock := _label(HudStoresVocab.STORE_SHEET_STOCK_FORMAT % int(row["held"]), HudStoresVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	stock.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_STOCK_WIDTH
	stock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(stock)
	# A good the store takes by default and has none of, with no limit set, is dimmed (its mark, name and count; never the buttons).
	if goals and int(row["held"]) == 0 and goal == HudStoresVocab.GOAL_UNSET:
		panel.set_meta(HudStoresVocab.STORE_SHEET_DIM_META, true)
		for part in [mark, name_label, stock]:
			(part as CanvasItem).modulate.a = HudStoresVocab.STORE_SHEET_DIM_ALPHA
	# A bench tool lying in the store has no goal to set (the sim takes none) but can still be fetched.
	if not goals or (_view.get("bench_tools", []) as Array).has(good):
		return panel
	var face := HudStoresVocab.goal_words(goal)
	if not led:
		var read_only := _label(face, HudStoresVocab.BODY_FONT_SIZE + 1, HudStyle.INK_DIM)
		read_only.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_VALUE_WIDTH
		read_only.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		read_only.set_meta("store_goal_value", face)
		line.add_child(read_only)
		return panel
	var less := Button.new()
	less.text = HudWorkVocab.STEPPER_MINUS_FACE
	less.focus_mode = Control.FOCUS_NONE
	less.disabled = goal == 0
	HudStyle.apply_button(less, "ghost")
	less.set_meta("store_goal_less", good)
	# From Any a press keeps the good out (None); from a number it steps down to 0 at the lowest.
	less.pressed.connect(func() -> void: _send(good, 0 if goal < 0 else maxi(goal - _step_size(), 0), false))
	line.add_child(less)
	var value := _label(face, HudStoresVocab.BODY_FONT_SIZE + 2, HudStyle.INK if goal >= 0 else HudStyle.INK_DIM)
	value.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_VALUE_WIDTH
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.set_meta("store_goal_value", face)
	line.add_child(value)
	var more := Button.new()
	more.text = HudWorkVocab.STEPPER_PLUS_FACE
	more.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(more, "ghost")
	more.set_meta("store_goal_more", good)
	# From Any the first step lands one step above what is held, so the store keeps taking until it has that much.
	more.pressed.connect(func() -> void: _send(good, (int(row["held"]) if goal < 0 else goal) + _step_size(), false))
	line.add_child(more)
	if goal >= 0:
		var any := Button.new()
		any.text = HudStoresVocab.GOAL_ANY
		any.tooltip_text = HudStoresVocab.STORE_SHEET_ANY_TIP
		any.focus_mode = Control.FOCUS_NONE
		any.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_ANY_WIDTH
		HudStyle.apply_button(any, "ghost")
		any.set_meta("store_goal_any", good)
		any.pressed.connect(func() -> void: _send(good, HudStoresVocab.GOAL_UNSET, true))
		line.add_child(any)
	else:
		var spacer := Control.new()
		spacer.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_ANY_WIDTH
		line.add_child(spacer)
	return panel

## Read when the button is pressed, not when the row was built: Shift may be pressed after the sheet was drawn.
func _step_size() -> int:
	return HudStoresVocab.STEP_SHIFT if _shift_held else 1

func _send(good: String, value: int, clear: bool) -> void:
	_pending[good] = HudStoresVocab.GOAL_UNSET if clear else value
	goal_requested.emit(good, value, clear)
	_rebuild()
