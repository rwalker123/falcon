class_name LeaderSheet
extends Control

## **THE LEADER SHEET** (#956, `.claude/rules/client/leaders.md`): one modal card over a scrim in two modes -
## the picker ("Who leads X?") and the assign panel ("Where should X lead?") - with one fill strip and footer
## for both. Built once per open (so the search field keeps focus); the list, strip and footer are rebuilt
## on every choice and every snapshot, the list's scroll kept. The rules are `LeaderRules`', the words
## `HudLeaderVocab`'s. It sends nothing: it emits `apply_requested` and closes; the next snapshot is truth.

signal apply_requested(payload: Dictionary)
signal closed

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
const MODE_PICK := "pick"
const MODE_ASSIGN := "assign"

var _mode := MODE_PICK
## Picker: the place key. Assign: the leader id.
var _place_key := ""
var _leader_id := V.NO_LEADER
## Picker: the chosen leader. Assign: the chosen place key.
var _pick := V.NO_LEADER
var _target := ""
var _fill := V.NO_LEADER
var _fill_all := false
var _filter := V.TYPE_ALL
var _query := ""
var _open_groups: Dictionary = {}

var _faction := HudConst.PLAYER_FACTION_ID
var _leaders: Array = []
var _places: Array = []
var _by_key: Dictionary = {}
var _by_id: Dictionary = {}
var _max_exp := 1

var _card: PanelContainer = null
var _head: VBoxContainer = null
var _chips: HBoxContainer = null
var _scroll: ScrollContainer = null
var _list: VBoxContainer = null
var _fill_box: VBoxContainer = null
var _footer: HBoxContainer = null

func _ready() -> void:
	name = V.SHEET_NAME
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	resized.connect(_fit_card)

func is_open() -> bool:
	return visible

func mode() -> String:
	return _mode

func pick() -> int:
	return _pick

func target() -> String:
	return _target

## The world this sheet draws. Re-renders an open sheet; one whose subject has gone closes.
func set_world(faction: int, leaders: Array, places: Array) -> void:
	_faction = faction
	_leaders = leaders
	_places = places
	_by_key = LeaderRules.index_places(places)
	_by_id = LeaderRules.index_leaders(leaders)
	_max_exp = LeaderRules.max_experience(leaders)
	if not visible:
		return
	var gone := not _by_key.has(_place_key) if _mode == MODE_PICK else not _by_id.has(_leader_id)
	if gone:
		close()
		return
	_render()

func open_pick(place_key: String) -> void:
	if not _by_key.has(place_key):
		return
	_mode = MODE_PICK
	_place_key = place_key
	_pick = LeaderRules.default_pick(_by_key[place_key], _leaders, _places)
	_open()

func open_assign(leader_id: int) -> void:
	if not _by_id.has(leader_id):
		return
	_mode = MODE_ASSIGN
	_leader_id = leader_id
	_target = ""
	_query = ""
	_open_groups = {}
	_open()

func close() -> void:
	if not visible:
		return
	visible = false
	_clear()
	closed.emit()

func _open() -> void:
	_filter = V.TYPE_ALL
	_fill = V.NO_LEADER
	_fill_all = false
	visible = true
	_build_chrome()
	_render()
	_show_chosen_row()

func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()

## A press or wheel on the scrim never reaches the map; a press closes.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			close()
		accept_event()

# ---- chrome ----------------------------------------------------------------------------------------------------

func _build_chrome() -> void:
	_clear()
	var scrim := ColorRect.new()
	scrim.color = V.SCRIM_COLOR
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_card = PanelContainer.new()
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(V.SHEET_PADDING)
	_card.add_theme_stylebox_override("panel", style)
	center.add_child(_card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", V.SHEET_SEPARATION)
	_card.add_child(column)
	_head = VBoxContainer.new()
	column.add_child(_head)
	if _mode == MODE_ASSIGN:
		var search := LineEdit.new()
		search.placeholder_text = V.ASSIGN_SEARCH_PLACEHOLDER
		search.set_meta(V.SEARCH_META, true)
		HudStyle.apply_line_edit(search)
		search.text_changed.connect(func(text: String) -> void:
			_query = text
			_render_list(false))
		column.add_child(search)
	_chips = HBoxContainer.new()
	_chips.add_theme_constant_override("separation", V.GAP)
	column.add_child(_chips)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", V.TIGHT_GAP)
	_scroll.add_child(_list)
	_fill_box = VBoxContainer.new()
	column.add_child(_fill_box)
	_footer = HBoxContainer.new()
	_footer.add_theme_constant_override("separation", V.GAP)
	column.add_child(_footer)
	_fit_card()

## The fixed size, capped to the window.
func _fit_card() -> void:
	if not is_instance_valid(_card):
		return
	var height := V.PICK_SHEET_HEIGHT if _mode == MODE_PICK else V.ASSIGN_SHEET_HEIGHT
	_card.custom_minimum_size = Vector2(minf(V.SHEET_WIDTH, size.x - V.SHEET_MARGIN * 2.0),
		minf(height, size.y - V.SHEET_MARGIN * 2.0))

func _render() -> void:
	_render_head()
	_render_chips()
	_render_list(true)

func _render_head() -> void:
	_empty(_head)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", V.ROW_GAP)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", V.TIGHT_GAP)
	if _mode == MODE_PICK:
		var place: Dictionary = _by_key[_place_key]
		words.add_child(_clipped(V.PICK_TITLE_FORMAT % place["name"], V.TITLE_FONT_SIZE, HudStyle.INK))
		var now := _now_line(place)
		if now != "":
			words.add_child(_clipped(now, V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	else:
		var leader: Dictionary = _by_id[_leader_id]
		row.add_child(_face(leader, V.ASSIGN_PORTRAIT_FACE))
		words.add_child(_clipped(V.ASSIGN_TITLE_FORMAT % leader[V.KEY_NAME], V.TITLE_FONT_SIZE, HudStyle.INK))
		var sub := V.ASSIGN_SUB_FORMAT % [leader[V.KEY_SPECIALTY_WORD], LeaderRules.experience(leader),
			leader[V.KEY_HOME_NAME]]
		var held := LeaderRules.held_key(leader)
		if _by_key.has(held):
			sub += V.ASSIGN_SUB_LEADS_FORMAT % _by_key[held]["name"]
		words.add_child(_clipped(sub, V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	row.add_child(words)
	var close_button := _button(V.CLOSE_GLYPH, "ghost", close)
	close_button.tooltip_text = V.CLOSE_TIP
	close_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close_button.set_meta(V.CLOSE_META, true)
	row.add_child(close_button)
	_head.add_child(row)

func _now_line(place: Dictionary) -> String:
	if not _by_id.has(int(place["leader"])):
		return ""
	var current: Dictionary = _by_id[int(place["leader"])]
	if not bool(place["acting"]):
		return V.PICK_NOW_FORMAT % current[V.KEY_NAME]
	var held := LeaderRules.held_key(current)
	if not _by_key.has(held):
		return ""
	return V.PICK_NOW_ACTING_FORMAT % [current[V.KEY_NAME], _by_key[held]["name"]]

func _render_chips() -> void:
	_empty(_chips)
	var entries: Array = []
	if _mode == MODE_PICK:
		entries = LeaderRules.kind_chips(LeaderRules.pick_candidates(_by_key[_place_key], _leaders))
	else:
		var places := LeaderRules.assignable(_by_id[_leader_id], _places)
		entries.append({"kind": V.TYPE_ALL, "label": V.CHIP_ALL_FORMAT % places.size()})
		for kind in [V.TYPE_CITY, V.TYPE_TRIBE, V.TYPE_BAND]:
			var count := places.filter(func(p): return p["kind"] == kind).size()
			if count > 0:
				entries.append({"kind": kind, "label": V.CHIP_KIND_FORMAT % [V.TYPE_LABELS[kind], count]})
	for entry in entries:
		var kind := String(entry["kind"])
		var chip := _button(String(entry["label"]), "primary" if kind == _filter else "ghost", func() -> void:
			_filter = kind
			_render_chips()
			_render_list(false))
		chip.set_meta(V.CHIP_META, kind)
		HudWidgets.compact(chip, V.SMALL_FONT_SIZE, V.CHIP_PADDING_V)
		_chips.add_child(chip)

## The list, then the strip and footer that read the choice. `keep_scroll` holds the reader's place; otherwise the
## list opens on the chosen row.
func _render_list(keep_scroll: bool) -> void:
	var offset := _scroll.scroll_vertical
	_empty(_list)
	if _mode == MODE_PICK:
		_pick_list()
	else:
		_assign_list()
	_render_fill()
	_render_footer()
	if keep_scroll:
		_restore_scroll.call_deferred(offset)
	else:
		_show_chosen_row()

## Bring the chosen row into view, a frame on, once the rows have their places.
func _show_chosen_row() -> void:
	_scroll.scroll_vertical = 0
	await get_tree().process_frame
	if not is_instance_valid(_scroll) or _mode != MODE_PICK:
		return
	for row in _list.get_children():
		if int(row.get_meta(V.ROW_META, V.NO_LEADER)) == _pick:
			_scroll.ensure_control_visible(row)
			return

func _restore_scroll(offset: int) -> void:
	if is_instance_valid(_scroll):
		_scroll.scroll_vertical = offset

# ---- the picker's list ------------------------------------------------------------------------------------------

func _pick_list() -> void:
	var place: Dictionary = _by_key[_place_key]
	var shown := LeaderRules.pick_candidates(place, _leaders)
	if _filter != V.TYPE_ALL:
		shown = shown.filter(func(l): return String(l[V.KEY_SPECIALTY]) == _filter)
	for group in LeaderRules.pick_groups(place, shown, _places):
		_list.add_child(_cap("%s  %d" % [group["label"], (group["rows"] as Array).size()]))
		for leader in group["rows"]:
			_list.add_child(_pick_row(place, leader))

func _pick_row(place: Dictionary, leader: Dictionary) -> Control:
	var id := int(leader[V.KEY_ID])
	var row := _row_button(id == _pick, V.PICK_ROW_HEIGHT, func() -> void:
		_pick = id
		_fill = V.NO_LEADER
		_render_list(true))
	row.set_meta(V.ROW_META, id)
	var line := _row_line(row)
	line.add_child(_face(leader, V.PICK_PORTRAIT))
	var who := _stack(V.PICK_NAME_WIDTH)
	who.add_child(_clipped(String(leader[V.KEY_NAME]), V.NAME_FONT_SIZE, HudStyle.INK))
	who.add_child(_clipped(String(leader[V.KEY_SPECIALTY_WORD]), V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	line.add_child(who)
	var where := _stack(0.0)
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	where.add_child(_clipped(LeaderRules.where(leader, _by_key), V.BODY_FONT_SIZE, HudStyle.INK))
	var home := LeaderRules.at_home(leader, place, _places, _by_key)
	where.add_child(_clipped(V.FROM_FORMAT % leader[V.KEY_HOME_NAME] + (V.AT_HOME if home else ""),
		V.SMALL_FONT_SIZE, HudStyle.HEALTHY if home else HudStyle.INK_DIM))
	line.add_child(where)
	line.add_child(_experience(leader))
	return row

func _experience(leader: Dictionary) -> Control:
	var column := _stack(V.PICK_EXP_WIDTH)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var word := _label(V.EXPERIENCE_WORD, V.CAP_FONT_SIZE, HudStyle.INK_DIM)
	word.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(word)
	head.add_child(_label(str(LeaderRules.experience(leader)), V.SMALL_FONT_SIZE, HudStyle.INK))
	column.add_child(head)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = _max_exp
	bar.value = LeaderRules.experience(leader)
	bar.custom_minimum_size.y = V.BAR_HEIGHT
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := StyleBoxFlat.new()
	back.bg_color = HudStyle.LINE_SOFT
	var front := StyleBoxFlat.new()
	front.bg_color = HudStyle.SIGNAL
	bar.add_theme_stylebox_override("background", back)
	bar.add_theme_stylebox_override("fill", front)
	column.add_child(bar)
	return column

# ---- the assign panel's list --------------------------------------------------------------------------------------

func _assign_list() -> void:
	var leader: Dictionary = _by_id[_leader_id]
	var places := LeaderRules.assignable(leader, _places)
	var needle := _query.strip_edges().to_lower()
	if needle != "" or _filter != V.TYPE_ALL:
		var found := places.filter(func(p):
			if _filter != V.TYPE_ALL and p["kind"] != _filter:
				return false
			if needle == "":
				return true
			var current: Dictionary = _by_id.get(int(p["leader"]), {})
			return String(p["name"]).to_lower().contains(needle) \
				or String(current.get(V.KEY_NAME, "")).to_lower().contains(needle))
		if found.is_empty():
			_list.add_child(_cap(V.CAP_NONE_FOUND))
			return
		_list.add_child(_cap("%s  %d" % [V.CAP_FOUND, found.size()]))
		for place in found:
			_list.add_child(_place_row(leader, place, true, 0.0))
		return
	_section(leader, V.CAP_NEEDS, LeaderRules.needs_leader(leader, places))
	_section(leader, V.CAP_HELP, LeaderRules.help_most(leader, places, _by_id, _places))
	_list.add_child(_cap("%s  %d" % [V.CAP_EVERYWHERE, places.size()]))
	for root in LeaderRules.roots(leader, _places):
		if root["kind"] == V.TYPE_BAND:
			if places.has(root):
				_list.add_child(_place_row(leader, root, true, 0.0))
			continue
		var kids := LeaderRules.children(String(root["key"]), places)
		_list.add_child(_group_row(leader, root, kids.size()))
		if _open_groups.has(root["key"]):
			if places.has(root):
				_list.add_child(_place_row(leader, root, false, V.ASSIGN_TREE_INDENT))
			for kid in kids:
				_list.add_child(_place_row(leader, kid, false, V.ASSIGN_TREE_INDENT))

func _section(leader: Dictionary, title: String, rows: Array) -> void:
	if rows.is_empty():
		return
	_list.add_child(_cap(title))
	for place in rows:
		_list.add_child(_place_row(leader, place, true, 0.0))

func _group_row(leader: Dictionary, root: Dictionary, count: int) -> Control:
	var key := String(root["key"])
	var opened := _open_groups.has(key)
	var row := _row_button(false, V.ASSIGN_GROUP_HEIGHT, func() -> void:
		if _open_groups.has(key):
			_open_groups.erase(key)
		else:
			_open_groups[key] = true
		_render_list(true))
	row.set_meta(V.GROUP_ROW_META, key)
	var line := _row_line(row)
	var arrow := _label(V.ARROW_OPEN if opened else V.ARROW_CLOSED, V.BODY_FONT_SIZE, HudStyle.INK_DIM)
	arrow.custom_minimum_size.x = V.ARROW_WIDTH
	line.add_child(arrow)
	var title := _clipped(String(root["name"]), V.BODY_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(title)
	var text := ""
	if root["kind"] == V.TYPE_CITY:
		text = V.GROUP_WARDS_ONE if count == 1 else V.GROUP_WARDS_FORMAT % count
	else:
		text = V.GROUP_BANDS_ONE if count == 1 else V.GROUP_BANDS_FORMAT % count
	var home := LeaderRules.at_home(leader, root, _places, _by_key)
	line.add_child(_label(text + (V.GROUP_HOME if home else ""), V.SMALL_FONT_SIZE,
		HudStyle.HEALTHY if home else HudStyle.INK_DIM))
	return row

## `with_parent` names the tribe / city after the title on a row shown outside its branch.
func _place_row(leader: Dictionary, place: Dictionary, with_parent: bool, indent: float) -> Control:
	var key := String(place["key"])
	var can := LeaderRules.pickable(place)
	var row := _row_button(key == _target, V.ASSIGN_ROW_HEIGHT, func() -> void:
		_target = key
		_fill = V.NO_LEADER
		_render_list(true))
	row.disabled = not can
	if not can:
		row.modulate.a = V.UNPICKABLE_ALPHA
	row.set_meta(V.PLACE_ROW_META, key)
	var line := _row_line(row)
	line.offset_left = V.ROW_PADDING + indent
	var who := _stack(V.ASSIGN_NAME_WIDTH - indent)
	who.add_child(_clipped(String(place["name"]), V.BODY_FONT_SIZE, HudStyle.INK))
	var sub := V.cap(String(place["title"]))
	if with_parent and _by_key.has(place["parent"]):
		sub += V.JOIN + String(_by_key[place["parent"]]["name"])
	var home := LeaderRules.at_home(leader, place, _places, _by_key)
	who.add_child(_clipped(sub + (V.AT_HOME if home else ""), V.SMALL_FONT_SIZE,
		HudStyle.HEALTHY if home else HudStyle.INK_DIM))
	line.add_child(who)
	var current: Dictionary = _by_id.get(int(place["leader"]), {})
	if current.is_empty():
		var gap := Control.new()
		gap.custom_minimum_size.x = V.ASSIGN_WHO_PORTRAIT_SLOT
		line.add_child(gap)
	else:
		line.add_child(_face(current, V.ASSIGN_PORTRAIT))
	var holder := _stack(0.0)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_child(_clipped(String(current.get(V.KEY_NAME, V.NO_LEADER_NAME)), V.BODY_FONT_SIZE, HudStyle.INK))
	var holder_sub := ""
	if bool(place["acting"]):
		holder_sub = V.BLOCK_ACTING_SUB
	elif not current.is_empty():
		holder_sub = V.WHO_EXP_FORMAT % [current[V.KEY_SPECIALTY_WORD], LeaderRules.experience(current)]
	elif not bool(place["earned"]):
		holder_sub = V.EARNS_FIRST_FORMAT % [int(floor(minf(place["practice"], place["need"]))),
			int(round(place["need"]))]
	holder.add_child(_clipped(holder_sub, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	line.add_child(holder)
	if not current.is_empty():
		var diff := LeaderRules.experience(leader) - LeaderRules.experience(current)
		var text := V.DIFF_SAME
		if diff > 0:
			text = V.DIFF_MORE_FORMAT % diff
		elif diff < 0:
			text = V.DIFF_LESS_FORMAT % -diff
		line.add_child(_label(text, V.SMALL_FONT_SIZE, HudStyle.HEALTHY if diff > 0 else HudStyle.INK_DIM))
	return row

# ---- the chosen pair, the fill strip and the footer ----------------------------------------------------------------

## `[place, leader]` for the current choice, or `[]` while there is none.
func _chosen() -> Array:
	var place_key := _place_key if _mode == MODE_PICK else _target
	var leader_id := _pick if _mode == MODE_PICK else _leader_id
	if not _by_key.has(place_key) or not _by_id.has(leader_id):
		return []
	var place: Dictionary = _by_key[place_key]
	if _mode == MODE_ASSIGN and not LeaderRules.pickable(place):
		return []
	return [place, _by_id[leader_id]]

func _choices() -> Dictionary:
	var pair := _chosen()
	if pair.is_empty():
		return {}
	return LeaderRules.fill_choices(pair[0], pair[1], _leaders, _places)

func _render_fill() -> void:
	_empty(_fill_box)
	var choices := _choices()
	if choices.is_empty():
		return
	var from: Dictionary = choices["from"]
	var list: Array = choices["list"]
	var chosen := LeaderRules.fill_of(choices, _fill)
	_fill_box.add_theme_constant_override("separation", V.GAP)
	_fill_box.add_child(_clipped(V.FILL_TITLE_FORMAT % [from["name"], _chosen()[1][V.KEY_NAME]], V.BODY_FONT_SIZE,
		HudStyle.INK))
	var shown: Array = list if _fill_all else list.slice(0, V.FILL_TOP)
	if not _fill_all and chosen > 0 and not shown.any(func(l): return int(l[V.KEY_ID]) == chosen):
		shown[shown.size() - 1] = _by_id[chosen]
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var width := V.FILL_CHIP_WIDE if _fill_all else V.FILL_CHIP_WIDTH
	for leader in shown:
		var home := LeaderRules.at_home(leader, from, _places, _by_key)
		var sub := V.FILL_SUB_FORMAT % [V.SPECIALTY_CHIPS.get(leader[V.KEY_SPECIALTY],
			leader[V.KEY_SPECIALTY_WORD]), LeaderRules.experience(leader)] + (V.HOME_SHORT if home else "")
		flow.add_child(_fill_chip(int(leader[V.KEY_ID]), _face(leader, V.FILL_PORTRAIT),
			String(leader[V.KEY_NAME]), sub, width, chosen))
	if list.is_empty():
		flow.add_child(_fill_chip(V.FILL_NEW, _boxed(LeaderPortrait.make(_faction, true, false), V.FILL_PORTRAIT),
			V.FILL_NEW_NAME, V.FILL_NEW_SUB, V.FILL_CHIP_WIDE, chosen))
	if _fill_all:
		# As tall as its chips, up to the cap, past which it scrolls.
		var scroll := ScrollContainer.new()
		var cap := minf(V.FILL_SCROLL_HEIGHT, size.y * V.FILL_SCROLL_SHARE)
		flow.resized.connect(func() -> void:
			scroll.custom_minimum_size.y = minf(flow.get_combined_minimum_size().y, cap))
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.add_child(flow)
		_fill_box.add_child(scroll)
	else:
		_fill_box.add_child(flow)
	if list.size() > V.FILL_TOP:
		var more := _button(V.FILL_BEST_FORMAT % V.FILL_TOP if _fill_all else V.FILL_ALL_FORMAT % list.size(),
			"ghost", func() -> void:
				_fill_all = not _fill_all
				_render_fill())
		more.set_meta(V.FILL_MORE_META, true)
		more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		HudWidgets.compact(more, V.SMALL_FONT_SIZE, V.CHIP_PADDING_V)
		_fill_box.add_child(more)

func _fill_chip(id: int, face: Control, title: String, sub: String, width: float, chosen: int) -> Button:
	var chip := _row_button(id == chosen, V.FILL_CHIP_HEIGHT, func() -> void:
		_fill = id
		_render_fill())
	chip.custom_minimum_size.x = width
	chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	chip.set_meta(V.FILL_META, id)
	var line := _row_line(chip)
	line.add_child(face)
	var words := _stack(0.0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(_clipped(title, V.BODY_FONT_SIZE, HudStyle.INK))
	words.add_child(_clipped(sub, V.CAP_FONT_SIZE, HudStyle.INK_DIM))
	line.add_child(words)
	return chip

func _render_footer() -> void:
	_empty(_footer)
	var pair := _chosen()
	var result := _label(_result_line(pair), V.BODY_FONT_SIZE, HudStyle.INK_DIM)
	result.set_meta(V.RESULT_META, true)
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.add_child(result)
	var not_now := _button(V.NOT_NOW, "ghost", close)
	not_now.set_meta(V.NOT_NOW_META, true)
	_footer.add_child(not_now)
	if _mode == MODE_ASSIGN and pair.is_empty():
		return
	var face_text := V.PICK_CHOOSE
	if not pair.is_empty():
		face_text = V.MAKE_FORMAT % [pair[1][V.KEY_NAME], pair[0]["title"]]
	var apply := _button(face_text, "primary", _apply)
	apply.disabled = pair.is_empty()
	apply.set_meta(V.APPLY_META, true)
	_footer.add_child(apply)

## The assign panel's consequence line; the picker says it in its head instead.
func _result_line(pair: Array) -> String:
	if _mode == MODE_PICK:
		return ""
	if pair.is_empty():
		return V.RESULT_PICK
	var place: Dictionary = pair[0]
	var current: Dictionary = _by_id.get(int(place["leader"]), {})
	if current.is_empty():
		return ""
	if not bool(place["acting"]):
		return V.RESULT_POOL_FORMAT % current[V.KEY_NAME]
	var held := LeaderRules.held_key(current)
	if int(current[V.KEY_ID]) == _leader_id or not _by_key.has(held):
		return ""
	return V.RESULT_STAYS_FORMAT % [current[V.KEY_NAME], _by_key[held]["name"]]

func _apply() -> void:
	var pair := _chosen()
	if pair.is_empty():
		return
	var choices := _choices()
	var fill := V.NO_LEADER if choices.is_empty() else LeaderRules.fill_of(choices, _fill)
	var payload := LeaderRules.command(_faction, int(pair[1][V.KEY_ID]), pair[0], fill)
	close()
	apply_requested.emit(payload)

# ---- widgets -----------------------------------------------------------------------------------------------------

func _empty(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()

static func _label(text: String, size_px: int, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	return label

## A one-line label that ellipsizes, its whole text on hover.
static func _clipped(text: String, size_px: int, ink: Color) -> Label:
	var label := _label(text, size_px, ink)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.tooltip_text = text
	return label

static func _cap(text: String) -> Label:
	return _label(text, V.CAP_FONT_SIZE, HudStyle.INK_DIM)

static func _stack(width: float) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = width
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	return column

static func _button(text: String, variant: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, variant)
	button.pressed.connect(func() -> void: on_press.call())
	return button

## A whole-row button; its content is the `_row_line` laid over it.
func _row_button(selected: bool, height: float, on_press: Callable) -> Button:
	var button := Button.new()
	button.custom_minimum_size.y = height
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_PASS
	HudStyle.apply_button(button, "primary" if selected else "ghost")
	# The press is deferred: it rebuilds the list this very button lives in.
	button.pressed.connect(func() -> void: on_press.call_deferred())
	return button

static func _row_line(row: Button) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	line.offset_left = V.ROW_PADDING
	line.offset_right = -V.ROW_PADDING
	line.add_theme_constant_override("separation", V.ROW_GAP)
	row.add_child(line)
	return line

func _face(leader: Dictionary, side: float) -> Control:
	var portrait := LeaderPortrait.make(_faction, false, false, String(leader[V.KEY_NAME]),
		LeaderRules.era_for(leader, _by_key))
	return _boxed(portrait, side)

## `LeaderPortrait` draws at its own fixed side; a smaller face is that square scaled inside a box of the
## size wanted.
static func _boxed(portrait: Control, side: float) -> Control:
	var box := Control.new()
	box.custom_minimum_size = Vector2(side, side)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.scale = Vector2.ONE * (side / LeaderPortrait.PORTRAIT_SIZE)
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.size = Vector2.ONE * LeaderPortrait.PORTRAIT_SIZE
	box.add_child(portrait)
	return box
