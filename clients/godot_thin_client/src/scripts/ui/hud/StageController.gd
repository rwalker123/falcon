class_name StageController
extends RefCounted

## **THE STAGE** (`docs/plan_panel_stage.md`, `.claude/rules/client/panel-framework.md` -> "The stage"): the ONE place
## the HUD's opened screens and the game's questions are shown. A surface hands its node to the stage and never
## positions itself; the stage owns the region (the room between the docks, below the strip), the history (the
## surfaces held in the order opened, one showing), the strip (`‹ Back`, one tab per held surface, the waiting badge)
## and the waiting queue (a question that arrives while the stage is busy does not take it).
##
## **WHAT A SURFACE IS TO THE STAGE**: an id, a `Control` node, a title for its tab, a `closer` Callable (how the
## owner puts its surface away) and, for a question, a `present` Callable (how the owner renders and shows it when
## it takes the stage). The node is moved into a per-surface SLOT the stage owns, and the stage toggles the SLOT's
## visibility -- not the node's -- so a surface held behind the showing one is still "open" to its owner
## (`node.visible` keeps meaning open) yet not drawn.
##
## **THE STAGE SUPPLIES THE ROOM**: `region()` is the `Control` surfaces measure their fit against (an
## `AutoSizingPanel`'s `room_bounds`), so the card's own fit and centring run against the stage and not against the
## HUD. It is a `RefCounted` and cannot `add_child`: it parents its nodes into the HUD CanvasLayer `host`.

## The node name every strip tab starts with.
const TAB_NAME_PREFIX := "StageTab_"

## The held surfaces, the showing one or the waiting questions changed: the orb's rows and the strip follow.
signal changed
## The stage stepped aside for a map pick, or came back. A surface that paints on the map follows it.
signal suspended_changed
## A surface was asked for by name: opened, or brought forward.
signal called_up
## The badge was pressed: `Hud` opens the orb's attention list.
signal waiting_requested

const HudStyle := preload("res://src/scripts/ui/HudStyle.gd")

var _host: Node = null
var _floating_room: Control = null
var _center_room: Control = null
var _root: Control = null
var _strip: PanelContainer = null
var _strip_row: HBoxContainer = null
var _region: Control = null
## `Callable(Rect2) -> Rect2`: cuts the room clear of the screen's corner.
var _room_cut: Callable = Callable()

## History, in the order opened: `{id, node, kind, title, closer, present, slot}`.
var _history: Array[Dictionary] = []
var _showing: int = -1
## Questions waiting for the stage: `queued` auto-take it when it empties, `parked` were sent back with "not now"
## and only a click on their row or the badge brings them.
var _queued: Array[Dictionary] = []
## True while a map pick is on (armed or the passive pre-select): the whole stage is hidden, the history untouched, and
## a question that arrives waits instead of taking the stage.
var _suspended := false
var _parked: Array[Dictionary] = []

func setup(host: Node, floating_room: Control, center_room: Control) -> void:
	_host = host
	_floating_room = floating_room
	_center_room = center_room
	_root = Control.new()
	_root.name = "Stage"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_host.add_child(_root)
	_region = Control.new()
	_region.name = "StageRegion"
	_region.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_region)
	_strip = PanelContainer.new()
	_strip.name = "StageStrip"
	_strip.visible = false
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.content_margin_left = HudStageVocab.STRIP_PAD_X
	box.content_margin_right = HudStageVocab.STRIP_PAD_X
	box.content_margin_top = 0
	box.content_margin_bottom = 0
	_strip.add_theme_stylebox_override("panel", box)
	_strip_row = HBoxContainer.new()
	_strip_row.add_theme_constant_override("separation", HudStageVocab.STRIP_SEPARATION)
	_strip.add_child(_strip_row)
	_root.add_child(_strip)
	refit_room()

func set_room_cut(cut: Callable) -> void:
	_room_cut = cut

# ---- the region -----------------------------------------------------------------------------------------------------

## The room surfaces fit and centre themselves in: the stage rect with the strip taken off its top.
## Step the stage aside for a map pick (`true`) and bring it back as it was (`false`). Nothing is closed or re-ordered;
## a question that queued meanwhile takes an EMPTY stage on resume, as it would have had it arrived a moment later.
func set_suspended(suspended: bool) -> void:
	if suspended == _suspended or _root == null:
		return
	_suspended = suspended
	_root.visible = not suspended
	suspended_changed.emit()
	if suspended:
		return
	if _history.is_empty() and not _queued.is_empty():
		_enter(_queued.pop_front())
	else:
		refit_room()

func is_suspended() -> bool:
	return _suspended

## The stage's root node, so the HUD can place it in its draw order.
func root() -> Control:
	return _root

func region() -> Control:
	return _region

## The stage rect: `floating_room` (the HUD pulled off every dock and overlay) intersected with `center_room` (the gap
## between the lateral columns). Before the layout settles `center_room` reports nothing, and the floating room stands.
func stage_rect() -> Rect2:
	var rect := Rect2()
	if _floating_room != null and is_instance_valid(_floating_room):
		rect = _floating_room.get_global_rect()
	if _center_room != null and is_instance_valid(_center_room):
		var centre := _center_room.get_global_rect()
		if centre.size.x > 0.0 and centre.size.y > 0.0:
			rect = rect.intersection(centre)
	return _room_cut.call(rect) if _room_cut.is_valid() else rect

## The room changed shape (a dock moved, the event bar appeared, the window resized): re-lay the strip and region and
## refit the showing surface. A re-FIT, never a re-render -- the scroll position is the player's.
func refit_room() -> void:
	if _root == null:
		return
	var rect := stage_rect()
	_size_strip(rect)
	var top := HudStageVocab.STRIP_HEIGHT + HudStageVocab.STRIP_GAP
	_region.position = rect.position + Vector2(0.0, top)
	_region.size = Vector2(rect.size.x, maxf(rect.size.y - top, 0.0))
	var entry := _showing_entry()
	if not entry.is_empty():
		_refit(entry)

func _refit(entry: Dictionary) -> void:
	var node: Control = entry["node"]
	if node == null or not is_instance_valid(node):
		return
	# A surface that wraps to the room is told how wide it is (a card of fixed-width labels re-renders to it).
	if node.has_method("set_room_width"):
		node.call("set_room_width", _region.size.x)
	if node.has_method("refit"):
		node.call("refit")
	else:
		_centre(node)

## Re-fit the showing surface `id` after its owner re-rendered it in place (a card whose content changed size).
func refit_surface(id: String) -> void:
	if is_showing(id):
		_refit(_history[_showing])

## A surface with no fit of its own (a plain container that is its content's size) is centred at its minimum size.
func _centre(node: Control) -> void:
	var room := _region.get_global_rect()
	node.size = node.get_combined_minimum_size()
	node.position = Vector2(
		room.position.x + maxf((room.size.x - node.size.x) * 0.5, 0.0),
		room.position.y + maxf((room.size.y - node.size.y) * 0.5, 0.0))

# ---- queries ----------------------------------------------------------------------------------------------------------

## Is `id` held (showing or behind)?
func is_open(id: String) -> bool:
	return _index_of(id) >= 0

func is_showing(id: String) -> bool:
	return _showing >= 0 and _showing < _history.size() and String(_history[_showing]["id"]) == id

func showing_id() -> String:
	var entry := _showing_entry()
	return "" if entry.is_empty() else String(entry["id"])

func is_empty() -> bool:
	return _history.is_empty()

## The held ids, in the order opened.
func history_ids() -> Array:
	return _history.map(func(e: Dictionary) -> String: return String(e["id"]))

## The questions waiting (queued, then parked), `[{id, title}]`: the strip's badge and the orb's rows.
func waiting() -> Array:
	var out: Array = []
	for entry in _queued + _parked:
		out.append({"id": String(entry["id"]), "title": String(entry["title"])})
	return out

func is_waiting(id: String) -> bool:
	return _find(_queued, id) >= 0 or _find(_parked, id) >= 0

## The strip's Back label right now, `""` when nothing is held.
func back_label() -> String:
	if _history.is_empty():
		return ""
	if _showing > 0:
		return HudStageVocab.BACK_LABEL
	var entry := _showing_entry()
	return HudStageVocab.NOT_NOW_LABEL if _is_parkable_question(entry) else HudStageVocab.CLOSE_LABEL

func strip() -> Control:
	return _strip

# ---- showing -------------------------------------------------------------------------------------------------------------

## The held surface `id` is called `title` from now on (the store page shown for another store): the strip's tab follows at once,
## whether the surface is in front or behind. Nothing is brought forward.
func set_title(id: String, title: String) -> void:
	var at := _index_of(id)
	if at < 0 or String(_history[at]["title"]) == title:
		return
	_history[at]["title"] = title
	_notify()

## A work screen the player opened. Appended and shown; one already held is brought forward.
func show_work(id: String, node: Control, title: String, closer: Callable) -> void:
	_adopt_entry(id, node, HudStageVocab.KIND_WORK, title, closer, Callable())
	called_up.emit()

## The game asks. The stage empty: the question takes it. Otherwise it WAITS (an orb row and the strip's badge) and
## `present` is not called until it takes the stage. Asked again while held, queued or parked it only refreshes the
## entry.
## `parker` is what the owner runs when the question is sent back unanswered (default: `closer`); it must NOT discard
## the question, which is what a battle panel's `closer` does.
## Answers whether the question is on the stage now.
func ask(id: String, node: Control, title: String, present: Callable, closer: Callable,
		parker: Callable = Callable()) -> bool:
	var held := _index_of(id)
	if held >= 0:
		_history[held]["node"] = node
		_history[held]["present"] = present
		_history[held]["closer"] = closer
		_history[held]["parker"] = parker
		return true
	var entry := _make_entry(id, node, HudStageVocab.KIND_QUESTION, title, closer, present)
	entry["parker"] = parker
	var parked_at := _find(_parked, id)
	if parked_at >= 0:
		_parked[parked_at] = entry
		_hold_out_of_view(entry)
		return false
	var queued_at := _find(_queued, id)
	if queued_at >= 0:
		_queued[queued_at] = entry
		_hold_out_of_view(entry)
		return false
	if _history.is_empty() and not _suspended:
		_enter(entry)
		return true
	_queued.append(entry)
	_hold_out_of_view(entry)
	_notify()
	return false

## A waiting question's node is parented into its slot, hidden: it has not taken the stage, and a visible node left
## in the HUD layer would draw wherever it was last put.
func _hold_out_of_view(entry: Dictionary) -> void:
	_attach(entry)
	var slot: Control = entry["slot"]
	if slot != null and is_instance_valid(slot):
		slot.visible = false

## Bring `id` forward: a held surface is shown; a waiting question takes the stage (appended to the history).
func bring_forward(id: String) -> void:
	var at := _index_of(id)
	if at >= 0:
		_show_index(at)
		called_up.emit()
		return
	take(id)

## A waiting question (queued or parked) takes the stage now: the orb row or the badge was pressed.
func take(id: String) -> void:
	var entry := _pull(_queued, id)
	if entry.is_empty():
		entry = _pull(_parked, id)
	if entry.is_empty():
		return
	_enter(entry)
	called_up.emit()

## Remove `id` from the stage, the queue and the parked list WITHOUT calling its closer: the question is gone (the army
## left, the fork was answered elsewhere).
func withdraw(id: String) -> void:
	var waiting := not _pull(_queued, id).is_empty()
	waiting = not _pull(_parked, id).is_empty() or waiting
	var at := _index_of(id)
	if at >= 0:
		_remove_at(at, "")
	elif waiting:
		_notify()

## Close `id`: off the history, then the owner's closer puts the surface away. A question's own ✕ is `not_now`, not this.
func close(id: String) -> void:
	var at := _index_of(id)
	if at < 0:
		return
	_remove_at(at, "closer")

## A question sent back to the orb's list unanswered: off the stage, parked (never auto-retaken), its closer run.
func not_now(id: String) -> void:
	var at := _index_of(id)
	if at < 0:
		return
	var entry: Dictionary = _history[at]
	_remove_at(at, "parker", false)
	if _is_parkable_question(entry):
		_parked.append(entry)
	_after_removal()

## **THE PLAYER WANTS WHAT IS UNDER THE STAGE** (a press on the list): every held question is put off as by
## `Not now`, every work screen closes as by its ✕, and no waiting question takes the emptied stage.
func make_way() -> void:
	# With nothing held there is nothing to put aside, and nothing to tell anyone.
	if _history.is_empty() and _queued.is_empty():
		return
	for entry: Dictionary in _queued:
		_parked.append(entry)
	_queued.clear()
	if _history.is_empty():
		_notify()
		return
	while not _history.is_empty():
		var entry: Dictionary = _history[_history.size() - 1]
		var question := _is_parkable_question(entry)
		_remove_at(_history.size() - 1, "parker" if question else "closer", false)
		if question:
			_parked.append(entry)
	_after_removal()

## **BACK**: show the tab to the left of the showing one and close nothing. On the leftmost tab it is `✕ Close` for a
## work screen and `‹ Not now` for a question. Answers whether anything handled it (Esc claims the key only then).
func back() -> bool:
	if _history.is_empty():
		return false
	if _showing > 0:
		_show_index(_showing - 1)
		return true
	var entry := _showing_entry()
	if _is_parkable_question(entry):
		not_now(String(entry["id"]))
	else:
		close(String(entry["id"]))
	return true

## A world boundary: nothing of the old world is held or waiting. Closers run so owners reset their own state.
func reset() -> void:
	_queued.clear()
	_parked.clear()
	while not _history.is_empty():
		_remove_at(_history.size() - 1, "closer", false)
	_after_removal()

# ---- internals ------------------------------------------------------------------------------------------------------------

func _is_parkable_question(entry: Dictionary) -> bool:
	return not entry.is_empty() and String(entry["kind"]) == HudStageVocab.KIND_QUESTION

func _showing_entry() -> Dictionary:
	if _showing >= 0 and _showing < _history.size():
		return _history[_showing]
	return {}

func _index_of(id: String) -> int:
	return _find(_history, id)

func _find(list: Array, id: String) -> int:
	for i in list.size():
		if String((list[i] as Dictionary)["id"]) == id:
			return i
	return -1

func _pull(list: Array, id: String) -> Dictionary:
	var at := _find(list, id)
	if at < 0:
		return {}
	var entry: Dictionary = list[at]
	list.remove_at(at)
	return entry

func _make_entry(id: String, node: Control, kind: String, title: String, closer: Callable,
		present: Callable) -> Dictionary:
	return {"id": id, "node": node, "kind": kind, "title": title, "closer": closer, "present": present,
		"slot": null}

func _adopt_entry(id: String, node: Control, kind: String, title: String, closer: Callable,
		present: Callable) -> void:
	var at := _index_of(id)
	if at >= 0:
		_history[at]["node"] = node
		_history[at]["closer"] = closer
		_history[at]["title"] = title
		_show_index(at)
		return
	_enter(_make_entry(id, node, kind, title, closer, present))

func _enter(entry: Dictionary) -> void:
	_attach(entry)
	_history.append(entry)
	var present: Callable = entry["present"]
	_show_index(_history.size() - 1)
	if present.is_valid():
		present.call()
	_refit(entry)

## Move the node into its own slot (once). The slot sits at the origin of the stage root, so a node's `position` stays
## in the canvas coordinates every surface already measures in.
func _attach(entry: Dictionary) -> void:
	var node: Control = entry["node"]
	if node == null or not is_instance_valid(node):
		return
	var slot: Control = entry["slot"]
	if slot == null or not is_instance_valid(slot):
		slot = Control.new()
		slot.name = HudStageVocab.SLOT_PREFIX + String(entry["id"])
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(slot)
		entry["slot"] = slot
	if node.get_parent() != slot:
		if node.get_parent() != null:
			node.reparent(slot, false)
		else:
			slot.add_child(node)
	if "room_bounds" in node:
		node.set("room_bounds", _region)

func _notify() -> void:
	_rebuild_strip()
	changed.emit()

func _show_index(index: int) -> void:
	_showing = index
	for i in _history.size():
		var slot: Control = _history[i]["slot"]
		if slot != null and is_instance_valid(slot):
			slot.visible = i == index
	_rebuild_strip()
	if index >= 0 and index < _history.size():
		_refit(_history[index])
	_notify()

func _remove_at(at: int, callback: String, settle: bool = true) -> void:
	var entry: Dictionary = _history[at]
	_history.remove_at(at)
	var slot: Control = entry["slot"]
	if slot != null and is_instance_valid(slot):
		slot.visible = false
	# **THE SHOWING ENTRY STAYS SHOWING unless it is the one removed**: an entry behind it only shifts its index; the
	# showing one falls back to the tab on its left (else the new first), the Back rule.
	if _history.is_empty():
		_showing = -1
	elif at == _showing:
		_showing = clampi(at - 1 if at > 0 else 0, 0, _history.size() - 1)
	elif at < _showing:
		_showing -= 1
	if callback != "":
		var run: Callable = entry.get(callback, Callable())
		if not run.is_valid() and callback == "parker":
			run = entry["closer"]
		if run.is_valid():
			run.call()
	if settle:
		_after_removal()

## Re-show what is left, then give the stage to the next waiting question when it is empty.
func _after_removal() -> void:
	if _history.is_empty():
		_showing = -1
		_rebuild_strip()
		if not _queued.is_empty():
			var next: Dictionary = _queued.pop_front()
			_enter(next)
			return
		_notify()
		return
	_show_index(clampi(_showing, 0, _history.size() - 1))

# ---- the strip ---------------------------------------------------------------------------------------------------------------

func _rebuild_strip() -> void:
	if _strip_row == null:
		return
	for child in _strip_row.get_children():
		_strip_row.remove_child(child)
		child.queue_free()
	_strip.visible = not _history.is_empty()
	if _history.is_empty():
		return
	var back_button := Button.new()
	back_button.name = "StageBack"
	back_button.text = back_label()
	back_button.add_theme_font_size_override("font_size", HudStageVocab.STRIP_FONT_SIZE)
	HudStyle.apply_link_button(back_button, HudStyle.INK_DIM)
	back_button.pressed.connect(back)
	_strip_row.add_child(back_button)
	for i in _history.size():
		_strip_row.add_child(_build_tab(i))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_strip_row.add_child(spacer)
	var held := _queued.size() + _parked.size()
	if held > 0:
		_strip_row.add_child(_build_badge(held))
	_size_strip(stage_rect())

## Centre the strip along the top of `rect`, no wider than `STRIP_MAX_WIDTH`. TRIM FIRST, then the minimum, then the size: a Control's size is clamped to
## its current minimum, so a stage that narrowed would keep the strip as wide as its untrimmed tabs.
func _size_strip(rect: Rect2) -> void:
	var width := minf(rect.size.x, HudStageVocab.STRIP_MAX_WIDTH)
	_fit_strip(width)
	_strip.position = rect.position + Vector2(floorf((rect.size.x - width) * 0.5), 0.0)
	_strip.custom_minimum_size = Vector2(width, HudStageVocab.STRIP_HEIGHT)
	_strip.size = Vector2(width, HudStageVocab.STRIP_HEIGHT)

## Titles too long for a strip `width` wide (two peoples' names in a narrow room) trim, their tooltip having them whole; while the
## strip fits, every tab is its title's own width.
func _fit_strip(width: float) -> void:
	if _strip_row == null:
		return
	var tabs: Array[Button] = []
	var spacer: Control = null
	for child in _strip_row.get_children():
		if child.name.begins_with(TAB_NAME_PREFIX):
			tabs.append(child as Button)
		elif not child is Button:
			spacer = child as Control
	for tab in tabs:
		tab.clip_text = false
		tab.size_flags_horizontal = Control.SIZE_FILL
		tab.tooltip_text = ""
	if spacer == null:
		return
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _strip_row.get_combined_minimum_size().x + 2.0 * HudStageVocab.STRIP_PAD_X <= width:
		return
	spacer.size_flags_horizontal = Control.SIZE_FILL
	for tab in tabs:
		tab.clip_text = true
		tab.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.tooltip_text = tab.text

func _build_tab(index: int) -> Button:
	var entry: Dictionary = _history[index]
	var lit := index == _showing
	var tab := Button.new()
	tab.name = TAB_NAME_PREFIX + String(entry["id"])
	tab.text = String(entry["title"])
	tab.add_theme_font_size_override("font_size", HudStageVocab.STRIP_FONT_SIZE)
	HudStyle.apply_link_button(tab, HudStyle.TRADE if lit else HudStyle.INK_DIM)
	if lit:
		var underline := StyleBoxFlat.new()
		underline.draw_center = false
		underline.border_color = HudStyle.TRADE
		underline.border_width_bottom = HudStageVocab.TAB_UNDERLINE_THICKNESS
		for item in ["normal", "hover", "pressed", "focus", "disabled"]:
			tab.add_theme_stylebox_override(item, underline)
	var id := String(entry["id"])
	tab.pressed.connect(func() -> void: bring_forward(id))
	return tab

func _build_badge(held: int) -> Button:
	var badge := Button.new()
	badge.name = "StageBadge"
	badge.text = HudStageVocab.WAITING_FORMAT % held
	badge.tooltip_text = HudStageVocab.WAITING_TOOLTIP
	badge.focus_mode = Control.FOCUS_NONE
	badge.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	badge.add_theme_font_size_override("font_size", HudStageVocab.BADGE_FONT_SIZE)
	badge.add_theme_color_override("font_color", HudStyle.GROUND)
	badge.add_theme_color_override("font_hover_color", HudStyle.GROUND)
	badge.add_theme_color_override("font_pressed_color", HudStyle.GROUND)
	var pill := StyleBoxFlat.new()
	pill.bg_color = HudStyle.DANGER
	pill.set_corner_radius_all(HudStageVocab.BADGE_RADIUS)
	pill.content_margin_left = HudStageVocab.BADGE_PAD_X
	pill.content_margin_right = HudStageVocab.BADGE_PAD_X
	pill.content_margin_top = HudStageVocab.BADGE_PAD_Y
	pill.content_margin_bottom = HudStageVocab.BADGE_PAD_Y
	for item in ["normal", "hover", "pressed", "focus"]:
		badge.add_theme_stylebox_override(item, pill)
	badge.pressed.connect(func() -> void: waiting_requested.emit())
	return badge
