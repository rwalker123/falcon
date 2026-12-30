class_name StorePage
extends Control

## **THE STORE PAGE** (#1077): the one modal page for a tile store of ours that stands, is being built or is falling in, and for a
## standing monument (no list of goods). Over a scrim, top to bottom: the title (`Storehouse · 50 / 200`), who owns it and the workers
## on it, its state, who may use it; the ladder chip; what it holds, one row per good with its goal beside it (a tribe's store only:
## a band's own shows what it holds); and the footer, Fetch and Stop, or `Take over` / `Send workers` while nobody does. **ONLY THE LIST OF GOODS
## SCROLLS**: the head and footer stay put, `Add a good` stays under the list, and the page grows with its content up to the window's
## height less `STORE_PAGE_WINDOW_MARGIN`.
##
## The goals are `store_goal <f> <x> <y> <branch> <good> <n|clear>`: the most of a good the store takes from the tribe's bands; unset
## takes whatever they can spare, 0 takes none. The sim refuses a goal for a tribe with no leader, so then the steppers are ABSENT (the
## goal reads as text), not disabled. The page PLANS nothing: every press emits one verb, shows the new face at once and drops it when
## the next snapshot (`refresh`) brings the real one. Rebuilt whole on every change. The chip, who-for picker and footer commands come
## in on the view as callables (`SupplyController.store_view`), so this node holds no commands of its own but the goals.

signal goal_requested(good: String, value: int, clear: bool)
signal closed

var _view: Dictionary = {}
var _names: Dictionary = {}
var _count_names: Dictionary = {}
## `{good: goal}` shown ahead of the snapshot (`GOAL_UNSET` for a clear).
var _pending: Dictionary = {}
var _shift_held := false
## Goods the player added from the picker this sitting: shown at 0 held until the sim publishes a goal for them.
var _added: Array = []
## The row to scroll into view after the next rebuild (the good just added).
var _reveal := ""

func _ready() -> void:
	name = HudStoresVocab.STORE_PAGE_NAME
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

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
	_added = []
	_reveal = ""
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

func close() -> void:
	if not visible:
		return
	visible = false
	_pending = {}
	_added = []
	for child in get_children():
		child.queue_free()
	closed.emit()

func view() -> Dictionary:
	return _view

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		close()
		accept_event()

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
static func rows_of(improvement: Dictionary, added: Array = []) -> Array:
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
	for good in added:
		if not seen.has(good) and not rest.has(good):
			rest.append(String(good))
	rest.sort()
	for good in rest:
		rows.append({"good": good, "held": 0, "goal": int(goals.get(good, HudStoresVocab.GOAL_UNSET))})
	return rows

## Every material and equipment item the rosters know that has no row yet, `[{good, label}]` sorted by name.
func addable_goods(improvement: Dictionary) -> Array:
	var have := {}
	for row in rows_of(improvement, _added):
		have[String((row as Dictionary)["good"])] = true
	var ids := {}
	for id in MaterialCarry.ids():
		ids[String(id)] = true
	for id in _names:
		ids[String(id)] = true
	# Fodder is cargo, not a good a store keeps, and the sim refuses a goal for a bench tool.
	ids.erase(HudConst.CARGO_ITEM_FODDER)
	for tool in _view.get("bench_tools", []):
		ids.erase(String(tool))
	var out: Array = []
	for id in ids:
		if not have.has(id):
			out.append({"good": id, "label": HudStoresVocab.good_title(id, _names)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["label"]) < String(b["label"]))
	return out

func _add_good(good: String) -> void:
	if not _added.has(good):
		_added.append(good)
	_reveal = good
	_rebuild()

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
	var scrim := ColorRect.new()
	scrim.color = HudStoresVocab.SCRIM_COLOR
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var card := PanelContainer.new()
	card.name = "Card"
	card.custom_minimum_size = Vector2(HudStoresVocab.STORE_SHEET_WIDTH, 0.0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(HudStoresVocab.SHEET_PADDING)
	card.add_theme_stylebox_override("panel", style)
	center.add_child(card)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	card.add_child(column)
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
		for row in rows_of(improvement, _added):
			list.add_child(_row(row as Dictionary, led and goals, goals))
		if goals and led and HudWorkVocab.is_goods_store(improvement):
			column.add_child(_add_picker(improvement))
	column.add_child(_footer())
	_fit.call_deferred(card, column, scroll, kept_scroll, _reveal)
	_reveal = ""

## **THE PAGE GROWS WITH ITS CONTENT, THEN ONLY THE LIST SCROLLS.** The list's own height is its content's while that fits under the
## window less the margin (so a short list leaves no empty scroll area); past it the list takes what is left and scrolls. Run a frame
## after the build, once the labels have wrapped at the page's width.
func _fit(card: Control, column: Control, scroll: ScrollContainer, kept_scroll: int, reveal: String) -> void:
	if not is_instance_valid(card) or not is_instance_valid(column):
		return
	if scroll == null or not is_instance_valid(scroll):
		return
	var list := scroll.get_child(0) as Control
	scroll.custom_minimum_size.y = 0.0
	var card_style := card.get_theme_stylebox("panel")
	var chrome := card_style.get_minimum_size().y
	var fixed := column.get_combined_minimum_size().y + chrome
	var room := get_viewport_rect().size.y - HudStoresVocab.STORE_PAGE_WINDOW_MARGIN - fixed
	scroll.custom_minimum_size.y = clampf(list.get_combined_minimum_size().y, 0.0, maxf(room, 0.0))
	_settle_scroll.call_deferred(scroll, kept_scroll, reveal)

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
			close()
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

func _settle_scroll(scroll: ScrollContainer, value: int, reveal: String) -> void:
	if not is_instance_valid(scroll):
		return
	scroll.scroll_vertical = value
	if reveal == "":
		return
	for row in scroll.find_children("*", "PanelContainer", true, false):
		if (row as Node).has_meta("store_goal_row") and String((row as Node).get_meta("store_goal_row")) == reveal:
			scroll.ensure_control_visible(row as Control)

## `Add a good`: one picker below the list (not inside the scroll), every good with no row yet by name and mark.
func _add_picker(improvement: Dictionary) -> Control:
	var entries: Array = []
	for good in addable_goods(improvement):
		var id := String((good as Dictionary)["good"])
		entries.append({"label": (good as Dictionary)["label"], HudWidgets.MENU_ENTRY_ICON: ProductionWidgets.icon_for(id),
			"on_pick": func() -> void: _add_good.call_deferred(id)})
	var picker := HudWidgets.build_option_picker(entries, HudWidgets.NO_ENTRY_SELECTED, HudStoresVocab.STORE_SHEET_ADD_FACE,
		HudStoresVocab.STORE_SHEET_ADD_TIP)
	picker.set_meta("store_goal_add", entries.size())
	# Thirty-odd goods would run the list off the screen: cap its height so it scrolls instead.
	var popup := picker.get_popup()
	popup.about_to_popup.connect(func() -> void:
		popup.max_size = Vector2i(popup.max_size.x, int(get_viewport_rect().size.y * HudStoresVocab.STORE_SHEET_PICKER_HEIGHT_SHARE)))
	picker.disabled = entries.is_empty()
	return picker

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
	line.add_child(HudWidgets.good_mark(ProductionWidgets.icon_for(good), HudStoresVocab.ICON_SIZE))
	var name_label := _label(HudStoresVocab.good_title(good, _names), HudStoresVocab.BODY_FONT_SIZE + 1, HudStyle.INK)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(name_label)
	var stock := _label(HudStoresVocab.STORE_SHEET_STOCK_FORMAT % int(row["held"]), HudStoresVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	stock.custom_minimum_size.x = HudStoresVocab.STORE_SHEET_STOCK_WIDTH
	stock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(stock)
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
