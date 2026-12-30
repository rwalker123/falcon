class_name StoreGoalSheet
extends Control

## **A TRIBE STORE'S GOALS** (#1077, piece 2): a modal card over a scrim, one row per good the store holds or has a goal for
## (the union), its stock, and the goal as a stepper whose unset face reads `Any`, with a way back to Any. The most of a good the
## store takes from the tribe's bands (`store_goal <f> <x> <y> <branch> <good> <n|clear>`); unset takes whatever the bands can
## spare, 0 takes none. The sim refuses a goal for a tribe with no leader, so then the steppers are ABSENT (the goal reads as text),
## not disabled. The sheet PLANS nothing: every press emits one verb through `goal_requested`, shows the new face at once and drops
## it when the next snapshot (`refresh`) brings the real one. Rebuilt whole on every change.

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
	name = "StoreGoalSheet"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func is_open() -> bool:
	return visible

func set_names(names: Dictionary) -> void:
	_names = names

func set_count_names(count_names: Dictionary) -> void:
	_count_names = count_names

## `view`: `{x, y, branch, improvement, kind, owner, led}`; see `SupplyController.store_view`.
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
	# Fodder is cargo, not a good a store keeps.
	ids.erase(HudConst.CARGO_ITEM_FODDER)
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
	card.custom_minimum_size = Vector2(HudStoresVocab.STORE_SHEET_WIDTH, HudStoresVocab.STORE_SHEET_HEIGHT)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(HudStoresVocab.SHEET_PADDING)
	card.add_theme_stylebox_override("panel", style)
	center.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	card.add_child(column)
	column.add_child(_header())
	var stored := HudWorkVocab.stored_line(improvement)
	if stored != "":
		var stored_label := _label(stored, HudStoresVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
		stored_label.set_meta("store_goal_stored", stored)
		column.add_child(stored_label)
	var led := bool(_view.get("led", false))
	var hint := _label(HudStoresVocab.STORE_SHEET_HINT if led else HudStoresVocab.STORE_SHEET_NO_LEADER,
		HudStoresVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM if led else HudStyle.WARN, true)
	hint.set_meta("store_goal_hint", led)
	column.add_child(hint)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.set_meta("store_goal_scroll", true)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	column.add_child(scroll)
	for row in rows_of(improvement, _added):
		list.add_child(_row(row as Dictionary, led))
	if led and HudWorkVocab.is_goods_store(improvement):
		column.add_child(_add_picker(improvement))
	_settle_scroll.call_deferred(scroll, kept_scroll, _reveal)
	_reveal = ""

## The scroll position of the list now on screen, so a press does not send the player back to the top.
func _scroll_value() -> int:
	for node in find_children("*", "ScrollContainer", true, false):
		if (node as Node).has_meta("store_goal_scroll"):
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
	var kind := String(_view.get("kind", ""))
	var owner := String(_view.get("owner", ""))
	var title_text := HudStoresVocab.STORE_SHEET_TITLE_FORMAT % [kind, owner] if owner != "" else kind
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

func _row(row: Dictionary, led: bool) -> Control:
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
