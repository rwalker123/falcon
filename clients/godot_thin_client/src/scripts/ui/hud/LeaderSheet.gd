class_name LeaderSheet
extends Control

## **THE LEADER SHEET** (#956, `.claude/rules/client/leaders.md`): one modal card over a scrim in five modes -
## one leader's details (`LeaderDetails` builds them), the picker ("Who leads X?"), the assign panel ("Where should X lead?"), an army's "Auto-fill leaders" and a
## headquarters' "Where should X stand?" - with one fill strip and footer. Built once per open (so the search field keeps focus); the list, strip and footer are rebuilt
## on every choice and every snapshot, the list's scroll kept. The rules are `LeaderRules`', the words
## `HudLeaderVocab`'s. It sends nothing: it emits `apply_requested` and closes; the next snapshot is truth.

signal apply_requested(payload: Dictionary)
## A `unit_station` / `unit_headquarters` order (`HudArmyVocab.VERB_*`), from the station dialog.
signal order_requested(payload: Dictionary)
signal closed

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
const MODE_PICK := "pick"
const MODE_ASSIGN := "assign"
const MODE_FILL := "fill"
const MODE_STATION := "station"
const MODE_DETAILS := "details"
const FILTER_LEVEL_PREFIX := "level:"
const CHOICE_BAND := "band"
const CHOICE_WITH := "with"
const STATION_WHOLE := "whole"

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
## The picker's sections, `{caption: open}`: set the first time each is drawn, then only by a press. Emptied on open
## and by a new filter or search.
var _open_sections: Dictionary = {}

## The configured leader statistics, in wire order.
var _statistics: Array = []
## The hexes of the player's camps (`ArmyLeadership.camps`).
var _camps: Dictionary = {}
var _faction := HudConst.PLAYER_FACTION_ID
var _leaders: Array = []
var _places: Array = []
var _by_key: Dictionary = {}
var _by_id: Dictionary = {}
var _max_exp := 1
var _units: Array = []
## `Callable(unit_id, leader_id, hex) -> ForecastQuery view`: the `command_range` question.
var _range: Callable = Callable()
## The unit the fill and station dialogs are about.
var _subject := 0
## Station: `{bands, walks, rows}` from the order of battle, the pick `{band|with: id}` and Headquarters only / whole.
var _station: Dictionary = {}
var _choice: Dictionary = {}
## Where each on-screen station row's figure goes: `{label, asks, row}`.
var _asks: Array = []

var _card: PanelContainer = null
var _head: VBoxContainer = null
var _chips: HBoxContainer = null
var _scroll: ScrollContainer = null
var _list: VBoxContainer = null
var _fill_box: VBoxContainer = null
## The picker's fixed LEADING NOW row, above the scrolling list, and the margins that hold its columns to the list's.
var _holder_box: VBoxContainer = null
var _holder_inset: MarginContainer = null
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
func set_world(faction: int, leaders: Array, places: Array, units: Array = [], statistics: Array = [],
		camps: Dictionary = {}) -> void:
	_faction = faction
	_leaders = leaders
	_places = places
	_units = units
	_statistics = statistics
	_camps = camps
	_by_key = LeaderRules.index_places(places)
	_by_id = LeaderRules.index_leaders(leaders)
	_max_exp = LeaderRules.max_experience(leaders)
	if not visible:
		return
	var gone := false
	match _mode:
		MODE_PICK:
			gone = not _by_key.has(_place_key)
		MODE_ASSIGN, MODE_DETAILS:
			gone = not _by_id.has(_leader_id)
		_:
			gone = not _by_key.has(LeaderRules.unit_key(_subject))
	if gone:
		close()
		return
	# Whoever was chosen has died, or now holds the post: the picker stays, with nobody chosen.
	if _mode == MODE_PICK and _pick != V.NO_LEADER \
			and (not _by_id.has(_pick) or _pick == int(_settled_holder(_by_key[_place_key]).get(V.KEY_ID, V.NO_LEADER))):
		_pick = V.NO_LEADER
	_render()

func open_pick(place_key: String) -> void:
	if not _by_key.has(place_key):
		return
	_mode = MODE_PICK
	_place_key = place_key
	_pick = V.NO_LEADER
	_query = ""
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

## One leader: who they are, what they lead, and what can be done about it.
func open_details(leader_id: int) -> void:
	if not _by_id.has(leader_id):
		return
	_mode = MODE_DETAILS
	_leader_id = leader_id
	_open()

func set_range_query(range_view: Callable) -> void:
	_range = range_view

## A `command_range` answer landed: the footer and the station rows read it again.
func refresh_answers() -> void:
	if not visible:
		return
	if _mode == MODE_STATION:
		_fill_station_answers()
	elif _mode == MODE_PICK or _mode == MODE_ASSIGN:
		_render_footer()

func open_fill(unit_id: int) -> void:
	if not _by_key.has(LeaderRules.unit_key(unit_id)):
		return
	_mode = MODE_FILL
	_subject = unit_id
	_open()

## `station`: `{bands: {id: {label, x, y}}, rows: ArmyStation.chooser_rows}`.
func open_station(unit_id: int, station: Dictionary) -> void:
	if not _by_key.has(LeaderRules.unit_key(unit_id)):
		return
	_mode = MODE_STATION
	_subject = unit_id
	_station = station
	_choice = {}
	_query = ""
	_open()

func subject() -> int:
	return _subject

func choice() -> Dictionary:
	return _choice

func choose(picked: Dictionary) -> void:
	_choice = picked
	_render_list(true)

## The leader settled in the post, `{}` for an empty post or a stand-in's.
func _settled_holder(place: Dictionary) -> Dictionary:
	return {} if bool(place["acting"]) else _by_id.get(int(place["leader"]), {})

func _is_unit_pick() -> bool:
	return _mode == MODE_PICK and _by_key.has(_place_key) and _by_key[_place_key]["kind"] == V.TYPE_UNIT

func _subject_unit() -> Dictionary:
	return (_by_key.get(LeaderRules.unit_key(_subject), {}) as Dictionary).get("unit", {})

func _soldier_word() -> String:
	return ArmyLeadership.soldier_word(_units)

func close() -> void:
	if not visible:
		return
	visible = false
	_clear()
	closed.emit()

func _open() -> void:
	_filter = V.TYPE_ALL
	_open_sections = {}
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
	if _mode == MODE_ASSIGN or _mode == MODE_STATION or _is_unit_pick():
		var search := LineEdit.new()
		search.placeholder_text = V.ASSIGN_UNIT_SEARCH if _mode == MODE_ASSIGN and not _units.is_empty() \
			else V.ASSIGN_SEARCH_PLACEHOLDER
		if _mode == MODE_STATION:
			search.placeholder_text = V.STATION_SEARCH
		elif _mode == MODE_PICK:
			search.placeholder_text = V.PICK_SEARCH_PLACEHOLDER
		search.set_meta(V.SEARCH_META, true)
		HudStyle.apply_line_edit(search)
		search.text_changed.connect(func(text: String) -> void:
			_query = text
			_open_sections = {}
			_render_list(false))
		column.add_child(search)
	_chips = HBoxContainer.new()
	_chips.add_theme_constant_override("separation", V.GAP)
	column.add_child(_chips)
	_holder_inset = MarginContainer.new()
	column.add_child(_holder_inset)
	_holder_box = VBoxContainer.new()
	_holder_box.add_theme_constant_override("separation", V.TIGHT_GAP)
	_holder_inset.add_child(_holder_box)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# The details card is as tall as what it says.
	if _mode == MODE_DETAILS:
		_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", V.TIGHT_GAP)
	_scroll.add_child(_list)
	# The list loses the scrollbar's width when it has one, and the fixed row above it has to lose the same.
	_list.resized.connect(_fit_holder)
	_scroll.resized.connect(_fit_holder)
	_scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _ask_visible())
	_fill_box = VBoxContainer.new()
	column.add_child(_fill_box)
	# The details card has neither chips nor a fill strip, and an empty row still takes its separation.
	_chips.visible = _mode != MODE_DETAILS
	_fill_box.visible = _mode != MODE_DETAILS
	_footer = HBoxContainer.new()
	_footer.add_theme_constant_override("separation", V.GAP)
	column.add_child(_footer)
	_fit_card()

## The fixed size, capped to the window.
func _fit_card() -> void:
	if not is_instance_valid(_card):
		return
	if _mode == MODE_DETAILS:
		_card.custom_minimum_size = Vector2(minf(V.DETAILS_SHEET_WIDTH, size.x - V.SHEET_MARGIN * 2.0), 0.0)
		return
	var height := V.PICK_SHEET_HEIGHT if _mode == MODE_PICK and not _is_unit_pick() else V.ASSIGN_SHEET_HEIGHT
	# A unit's picker is wider by its statistics, so the columns beside them keep their room however many there are.
	var width := V.SHEET_WIDTH + (_stats_width() if _is_unit_pick() else 0.0)
	_card.custom_minimum_size = Vector2(minf(width, size.x - V.SHEET_MARGIN * 2.0),
		minf(height, size.y - V.SHEET_MARGIN * 2.0))

## The room a row's bars take, measured off a row holding every statistic.
func _stats_width() -> float:
	var every := _statistics.map(func(def): return {V.KEY_ID: def[V.KEY_ID], V.KEY_FILL: 0.0})
	var probe := LeaderStatBars.build({V.KEY_STATISTICS: every}, _statistics)
	if probe == null:
		return 0.0
	add_child(probe)
	var width := probe.get_combined_minimum_size().x + V.ROW_GAP
	remove_child(probe)
	probe.free()
	return width

func _render() -> void:
	_fit_card()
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
	if _mode == MODE_DETAILS:
		words.add_child(LeaderDetails.head(_by_id[_leader_id], _details_world()))
	elif _mode == MODE_FILL or _mode == MODE_STATION:
		var unit := _subject_unit()
		var title := V.FILL_DIALOG_TITLE_FORMAT % unit.get(HudArmyVocab.UNIT_NAME_KEY, "")
		var sub_text := V.FILL_DIALOG_SUB
		if _mode == MODE_STATION:
			var whole := _filter == STATION_WHOLE
			title = V.STATION_TITLE_FORMAT % (unit.get(HudArmyVocab.UNIT_NAME_KEY, "") if whole \
				else ArmyLeadership.title_of(unit))
			sub_text = V.STATION_SUB_FORMAT % V.hexes(int(unit.get("command_range", 0))) \
				if ArmyLeadership.leader_id(unit) != V.NO_LEADER else V.STATION_NO_RANGE_SUB
		words.add_child(_clipped(title, V.TITLE_FONT_SIZE, HudStyle.INK))
		words.add_child(_clipped(sub_text, V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	elif _mode == MODE_PICK:
		var place: Dictionary = _by_key[_place_key]
		words.add_child(_clipped(V.PICK_TITLE_FORMAT % place["name"], V.TITLE_FONT_SIZE, HudStyle.INK))
		var now := _now_line(place)
		if now != "":
			words.add_child(_clipped(now, V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	else:
		var leader: Dictionary = _by_id[_leader_id]
		row.add_child(_face(leader, V.ASSIGN_PORTRAIT_FACE))
		words.add_child(_clipped(V.ASSIGN_TITLE_FORMAT % leader[V.KEY_NAME], V.TITLE_FONT_SIZE, HudStyle.INK))
		var home_name := LeaderRules.home_label(leader, _places, _by_key)
		var sub := V.ASSIGN_SUB_FORMAT % [leader[V.KEY_SPECIALTY_WORD], LeaderRules.experience(leader)]
		var rest := V.ASSIGN_SUB_FROM_FORMAT % home_name if home_name != "" else ""
		var held := LeaderRules.held_key(leader)
		if _by_key.has(held):
			rest += V.ASSIGN_SUB_LEADS_FORMAT % _by_key[held]["name"]
		words.add_child(stage_line(sub, leader, V.BODY_FONT_SIZE, HudStyle.INK_DIM, rest))
	row.add_child(words)
	if _mode == MODE_ASSIGN:
		var stats := LeaderStatBars.build(_by_id[_leader_id], _statistics)
		if stats != null:
			row.add_child(stats)
	var close_button := _button(V.CLOSE_GLYPH, "ghost", close)
	close_button.tooltip_text = V.CLOSE_TIP
	close_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close_button.set_meta(V.CLOSE_META, true)
	row.add_child(close_button)
	_head.add_child(row)

## The picker's second line: a stand-in's turns, or what limits a unit's choice. A settled holder has their own row.
func _now_line(place: Dictionary) -> String:
	if place["kind"] == V.TYPE_UNIT:
		if _is_field(place):
			return V.PICK_FIELD_SUB
		if _is_off(place):
			return V.PICK_AWAY_SUB
		if not _by_id.has(int(place["leader"])):
			return V.PICK_NO_LEADER_SUB
	if not bool(place["acting"]) or not _by_id.has(int(place["leader"])):
		return ""
	return V.takes_over(String(_by_id[int(place["leader"])][V.KEY_NAME]), int(place["turns"]))

func _render_chips() -> void:
	_empty(_chips)
	var entries: Array = []
	if _mode == MODE_FILL or _mode == MODE_DETAILS:
		return
	if _mode == MODE_STATION:
		var unit := _subject_unit()
		entries = [{"kind": V.TYPE_ALL, "label": V.STATION_HQ_ONLY},
			{"kind": STATION_WHOLE, "label": V.STATION_WHOLE_FORMAT % unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")}]
	elif _mode == MODE_PICK:
		entries = LeaderRules.kind_chips(_candidates(_by_key[_place_key]))
	else:
		var places := LeaderRules.assignable(_by_id[_leader_id], _places)
		entries.append({"kind": V.TYPE_ALL, "label": V.CHIP_ALL_FORMAT % places.size()})
		for kind in [V.TYPE_CITY, V.TYPE_TRIBE, V.TYPE_BAND]:
			var count := places.filter(func(p): return p["kind"] == kind).size()
			if count > 0:
				entries.append({"kind": kind, "label": V.CHIP_KIND_FORMAT % [V.TYPE_LABELS[kind], count]})
		for level in _levels(places):
			var of_level: Array = places.filter(func(p): return p["kind"] == V.TYPE_UNIT and p["level"] == level)
			entries.append({"kind": FILTER_LEVEL_PREFIX + str(level),
				"label": V.CHIP_KIND_FORMAT % [V.plural(String(of_level[0]["level_word"])), of_level.size()]})
	for entry in entries:
		var kind := String(entry["kind"])
		var chip := _button(String(entry["label"]), "primary" if kind == _filter else "ghost", func() -> void:
			_filter = kind
			_open_sections = {}
			if _mode == MODE_STATION:
				_choice = {}
				_render_head()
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
	_render_holder()
	_asks = []
	match _mode:
		MODE_DETAILS:
			_list.add_child(LeaderDetails.body(_by_id[_leader_id], _details_world()))
		MODE_PICK:
			_pick_list()
		MODE_ASSIGN:
			_assign_list()
		MODE_FILL:
			_fill_list()
		MODE_STATION:
			_station_list()
			_ask_after_layout.call_deferred()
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

# ---- one leader's details -----------------------------------------------------------------------------------------

func _details_world() -> Dictionary:
	return {"faction": _faction, "places": _places, "by_key": _by_key, "units": _units,
		"statistics": _statistics, "camps": _camps}

func _details_footer() -> void:
	var leader: Dictionary = _by_id[_leader_id]
	var actions := LeaderDetails.actions(leader, _details_world())
	var note := _label(String(actions["note"]), V.BODY_FONT_SIZE, HudStyle.WARN)
	note.name = V.DETAILS_NOTE_NAME
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.add_child(note)
	var id := _leader_id
	if bool(actions["pool"]):
		var pool := _button(V.SEND_TO_POOL, "ghost", func() -> void:
			apply_requested.emit(LeaderRules.pool_command(_faction, id))
			close())
		pool.set_meta(V.DETAILS_POOL_META, id)
		_footer.add_child(pool)
	if bool(actions["replace"]):
		var key := LeaderRules.held_key(leader)
		# Deferred: the picker rebuilds the card this button lives in.
		var replace := _button(V.REPLACE_BUTTON, "primary", func() -> void: open_pick.call_deferred(key))
		replace.set_meta(V.DETAILS_REPLACE_META, id)
		_footer.add_child(replace)
	if bool(actions["assign"]):
		var assign := _button(V.ASSIGN_ELLIPSIS_BUTTON, "primary", func() -> void: open_assign.call_deferred(id))
		assign.set_meta(V.DETAILS_ASSIGN_META, id)
		_footer.add_child(assign)

# ---- the picker's list ------------------------------------------------------------------------------------------

func _is_field(place: Dictionary) -> bool:
	return place["kind"] == V.TYPE_UNIT and ArmyLeadership.is_marching(place["unit"])

## Whether `place` is a unit standing off camp, not on a march.
func _is_off(place: Dictionary) -> bool:
	return place["kind"] == V.TYPE_UNIT and not ArmyLeadership.is_marching(place["unit"]) \
		and ArmyLeadership.is_off_camp(place["unit"], _camps)

## Who the picker offers: everyone but the settled holder; in the field only those marching on the same hex, and
## off camp only those standing there.
func _candidates(place: Dictionary) -> Array:
	var out := LeaderRules.pick_candidates(place, _leaders)
	if _is_field(place):
		var near := ArmyLeadership.party(_units, place["unit"])
		out = out.filter(func(l): return near.has(int(l[V.KEY_ID])))
	elif _is_off(place):
		var beside := ArmyLeadership.beside(_units, place["unit"])
		out = out.filter(func(l): return beside.has(int(l[V.KEY_ID])))
	return out

## Why `leader` cannot leave their post for `place` (`""` when they can): the unit they lead is fighting or walking,
## or it is marching or off camp and `place` is not a unit on its hex.
func _leader_stuck(leader: Dictionary, place: Dictionary) -> String:
	var held: Dictionary = _by_key.get(LeaderRules.held_key(leader), {})
	if held.is_empty() or held["kind"] != V.TYPE_UNIT:
		return ""
	var unit: Dictionary = held["unit"]
	if ArmyLeadership.in_battle(unit):
		return V.ROW_IN_BATTLE
	if ArmyLeadership.is_walking(unit):
		return V.ROW_MARCHING
	if place["kind"] == V.TYPE_UNIT and ArmyLeadership.hex_of(place["unit"]) == ArmyLeadership.hex_of(unit):
		return ""
	if ArmyLeadership.is_marching(unit):
		return V.ROW_MARCHING
	return V.ROW_AWAY if ArmyLeadership.is_off_camp(unit, _camps) else ""

## Why the pair cannot be made now (`""` when it can): the target unit's own state, then the leader's.
func _stuck(leader: Dictionary, place: Dictionary) -> String:
	if place["kind"] == V.TYPE_UNIT:
		var unit: Dictionary = place["unit"]
		var id := int(leader[V.KEY_ID])
		if ArmyLeadership.in_battle(unit):
			return V.ROW_IN_BATTLE
		if ArmyLeadership.is_walking(unit) or (ArmyLeadership.is_marching(unit) \
				and not ArmyLeadership.party(_units, unit).has(id)):
			return V.ROW_MARCHING
		if _is_off(place) and not ArmyLeadership.beside(_units, unit).has(id):
			return V.ROW_AWAY
	return _leader_stuck(leader, place)

func _pick_list() -> void:
	var place: Dictionary = _by_key[_place_key]
	var shown := _candidates(place)
	if _filter != V.TYPE_ALL:
		shown = shown.filter(func(l): return String(l[V.KEY_SPECIALTY]) == _filter)
	var needle := _query.strip_edges().to_lower()
	if needle != "":
		shown = shown.filter(func(l): return String(l[V.KEY_NAME]).to_lower().contains(needle))
	var together := V.PICK_GROUP_MARCHING if _is_field(place) else (V.PICK_GROUP_BESIDE if _is_off(place) else "")
	var groups := LeaderRules.unit_pick_groups(place, shown, _places, together) if _is_unit_pick() \
		else LeaderRules.pick_groups(place, shown, _places)
	if _is_unit_pick() and groups.is_empty():
		_list.add_child(_cap(V.PICK_NOBODY))
	var narrowed := _filter != V.TYPE_ALL or needle != ""
	for i in groups.size():
		var label := String(groups[i]["label"])
		var rows: Array = groups[i]["rows"]
		if not _open_sections.has(label):
			_open_sections[label] = i == 0 or narrowed \
				or rows.any(func(l): return int(l[V.KEY_ID]) == _pick)
		_list.add_child(_section_head(label, rows.size()))
		if _open_sections[label]:
			for leader in rows:
				_list.add_child(_pick_row(place, leader))

## A picker section's head, the faction Work tab's own. The whole line folds it, not only the triangle.
func _section_head(label: String, count: int) -> Control:
	var fold := func() -> void:
		_open_sections[label] = not _open_sections[label]
		_render_list(true)
	var head := FactionWorkView.section_head(label, count, not _open_sections[label], fold, HudStyle.INK_DIM,
		V.PICK_SECTION_META)
	head.set_meta(V.PICK_SECTION_LABEL_META, label)
	head.mouse_filter = Control.MOUSE_FILTER_PASS
	head.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	head.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			head.accept_event()
			fold.call_deferred())
	return head

## **LEADING NOW**: the settled holder, fixed above the list and outside its filter and search. Not a button.
func _render_holder() -> void:
	_empty(_holder_box)
	var holder := _settled_holder(_by_key[_place_key]) if _mode == MODE_PICK else {}
	_holder_inset.visible = not holder.is_empty()
	if holder.is_empty():
		return
	_holder_box.add_child(_cap(V.PICK_GROUP_NOW))
	var row := Control.new()
	row.custom_minimum_size.y = V.PICK_ROW_HEIGHT
	row.set_meta(V.HOLDER_ROW_META, int(holder[V.KEY_ID]))
	var back := Panel.new()
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var like := Button.new()
	HudStyle.apply_button(like, "ghost")
	back.add_theme_stylebox_override("panel", like.get_theme_stylebox("normal"))
	like.free()
	row.add_child(back)
	var line := _row_line(row)
	_pick_columns(line, _by_key[_place_key], holder)
	line.add_child(_experience(holder))
	_holder_box.add_child(row)
	_fit_holder.call_deferred()

func _fit_holder() -> void:
	if not is_instance_valid(_holder_inset) or not is_instance_valid(_list):
		return
	var left := roundi(_list.position.x)
	_holder_inset.add_theme_constant_override("margin_left", left)
	_holder_inset.add_theme_constant_override("margin_right", maxi(0, roundi(_scroll.size.x - _list.size.x) - left))

## The portrait, name and where-from columns a list row and the holder's row share.
func _pick_columns(line: HBoxContainer, place: Dictionary, leader: Dictionary) -> void:
	line.add_child(_face(leader, V.PICK_PORTRAIT))
	var who := _stack(V.PICK_NAME_WIDTH)
	who.add_child(_clipped(String(leader[V.KEY_NAME]), V.NAME_FONT_SIZE, HudStyle.INK))
	who.add_child(stage_line(String(leader[V.KEY_SPECIALTY_WORD]), leader, V.SMALL_FONT_SIZE,
		HudStyle.INK_DIM))
	line.add_child(who)
	var where := _stack(0.0)
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	where.add_child(_clipped(LeaderRules.where(leader, _by_key), V.BODY_FONT_SIZE, HudStyle.INK))
	var home := LeaderRules.at_home(leader, place, _places, _by_key)
	where.add_child(_clipped(V.FROM_FORMAT % LeaderRules.home_label(leader, _places, _by_key) + (V.AT_HOME if home else ""),
		V.SMALL_FONT_SIZE, HudStyle.HEALTHY if home else HudStyle.INK_DIM))
	line.add_child(where)
	if _is_unit_pick():
		var stats := LeaderStatBars.build(leader, _statistics)
		if stats != null:
			line.add_child(stats)

func _pick_row(place: Dictionary, leader: Dictionary) -> Control:
	var id := int(leader[V.KEY_ID])
	var row := _row_button(id == _pick, V.PICK_ROW_HEIGHT, func() -> void:
		_pick = id
		_fill = V.NO_LEADER
		_render_list(true))
	row.set_meta(V.ROW_META, id)
	var stuck := _stuck(leader, place)
	if stuck != "":
		row.disabled = true
		row.modulate.a = V.UNPICKABLE_ALPHA
	var line := _row_line(row)
	_pick_columns(line, place, leader)
	var current: Dictionary = _by_id.get(int(place["leader"]), {})
	var last: Control
	if stuck != "":
		last = _label(stuck, V.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	elif _is_unit_pick() and not current.is_empty():
		last = _difference(leader, current)
	else:
		last = _experience(leader)
	# A unit's last column is one width whatever it says, so the bars before it line up down the list.
	if _is_unit_pick() and last is Label:
		last.custom_minimum_size.x = V.PICK_EXP_WIDTH
		(last as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(last)
	return row

## The experience difference a move would make against the holder (an empty post counts as none).
func _difference(leader: Dictionary, current: Dictionary) -> Label:
	var diff := LeaderRules.experience(leader) - (LeaderRules.experience(current) if not current.is_empty() else 0)
	var text := V.DIFF_SAME
	if diff > 0:
		text = V.DIFF_MORE_FORMAT % diff
	elif diff < 0:
		text = V.DIFF_LESS_FORMAT % -diff
	return _label(text, V.SMALL_FONT_SIZE, HudStyle.HEALTHY if diff > 0 else HudStyle.INK_DIM)

## The same in the leader's own kind, which is what a band, tribe or city would gain: `+40 Engineer`.
func _kind_difference(leader: Dictionary, current: Dictionary) -> Label:
	var kind := String(leader[V.KEY_SPECIALTY])
	var diff := LeaderRules.counted_experience(leader, kind) - LeaderRules.counted_experience(current, kind)
	var text := V.DIFF_SAME
	if diff != 0:
		text = (V.DIFF_KIND_MORE_FORMAT if diff > 0 else V.DIFF_KIND_LESS_FORMAT) % [absi(diff),
			V.SPECIALTY_CHIPS.get(kind, leader[V.KEY_SPECIALTY_WORD])]
	return _label(text, V.SMALL_FONT_SIZE, HudStyle.HEALTHY if diff > 0 else HudStyle.INK_DIM)

func _experience(leader: Dictionary) -> Control:
	var column := _stack(V.PICK_EXP_WIDTH)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var word := _label(V.EXPERIENCE_WORD, V.CAP_FONT_SIZE, HudStyle.INK_DIM)
	word.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(word)
	head.add_child(_label(str(LeaderRules.experience(leader)), V.SMALL_FONT_SIZE, HudStyle.INK))
	column.add_child(head)
	var bar := LeaderStatBars.bar(_max_exp, LeaderRules.experience(leader))
	bar.custom_minimum_size.y = V.BAR_HEIGHT
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(bar)
	return column

# ---- the assign panel's list --------------------------------------------------------------------------------------

func _assign_list() -> void:
	var leader: Dictionary = _by_id[_leader_id]
	var places := LeaderRules.assignable(leader, _places)
	var needle := _query.strip_edges().to_lower()
	if needle != "" or _filter != V.TYPE_ALL:
		var found := places.filter(func(p):
			if _filter.begins_with(FILTER_LEVEL_PREFIX):
				if p["kind"] != V.TYPE_UNIT or str(p["level"]) != _filter.trim_prefix(FILTER_LEVEL_PREFIX):
					return false
			elif _filter != V.TYPE_ALL and p["kind"] != _filter:
				return false
			if needle == "":
				return true
			var current: Dictionary = _by_id.get(int(p["leader"]), {})
			var path := " ".join(PackedStringArray(ArmyLeadership.path_names(_units, int(p["id"])))) \
				if p["kind"] == V.TYPE_UNIT else ""
			return (String(p["name"]) + " " + path).to_lower().contains(needle) \
				or String(current.get(V.KEY_NAME, "")).to_lower().contains(needle))
		if found.is_empty():
			_list.add_child(_cap(V.CAP_NONE_FOUND))
			return
		_list.add_child(_cap("%s  %d" % [V.CAP_FOUND, found.size()]))
		for place in found:
			_list.add_child(_place_row(leader, place, true, 0.0))
		return
	_section(leader, V.CAP_NEEDS, LeaderRules.needs_leader(places))
	_section(leader, V.CAP_HELP, LeaderRules.help_most(leader, places, _by_id, _places))
	var civic := places.filter(func(p): return p["kind"] != V.TYPE_UNIT)
	if not civic.is_empty():
		_list.add_child(_cap("%s  %d" % [V.CAP_EVERYWHERE, civic.size()]))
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
	var armies := _places.filter(func(p): return p["kind"] == V.TYPE_UNIT and p["parent"] == "")
	if armies.is_empty():
		return
	_list.add_child(_cap("%s  %d" % [V.CAP_EVERY_ARMY, armies.size()]))
	for army in armies:
		var key := String(army["key"])
		var opened := _open_groups.has(key)
		_list.add_child(_army_row(army, opened))
		if not opened:
			continue
		for entry in _tree_below(army):
			if places.has(entry[0]):
				_list.add_child(_place_row(leader, entry[0], false, V.ASSIGN_TREE_INDENT * float(entry[1])))

## `[[place, depth]]` for a unit and everything under it, depth first.
func _tree_below(place: Dictionary) -> Array:
	var out: Array = [[place, 1]]
	var frontier: Array = [[place, 1]]
	while not frontier.is_empty():
		var at: Array = frontier.pop_back()
		var kids := LeaderRules.children(String(at[0]["key"]), _places)
		var index := out.find(at)
		for i in range(kids.size()):
			var entry := [kids[i], int(at[1]) + 1]
			out.insert(index + 1 + i, entry)
			frontier.append(entry)
	return out

func _army_row(army: Dictionary, opened: bool) -> Control:
	var key := String(army["key"])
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
	var title := _clipped(String(army["name"]), V.BODY_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(title)
	line.add_child(_label(V.UNIT_GROUP_FORMAT % [army["level_word"],
		V.counted(ArmyLeadership.soldiers_under(_units, int(army["id"])).size(), _soldier_word())],
		V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	return row

func _levels(places: Array) -> Array:
	var seen := {}
	for place in places:
		if place["kind"] == V.TYPE_UNIT:
			seen[place["level"]] = true
	var out := seen.keys()
	out.sort()
	out.reverse()
	return out

func _symbol(unit: Dictionary) -> Control:
	var symbol := ArmySymbol.make(unit)
	symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return symbol

## A unit's row in the assign panel: its symbol, name and place, who leads it, and the experience difference.
func _unit_row(leader: Dictionary, place: Dictionary, with_path: bool, indent: float) -> Control:
	var key := String(place["key"])
	var unit: Dictionary = place["unit"]
	var stuck := _stuck(leader, place)
	var row := _row_button(key == _target, V.ASSIGN_ROW_HEIGHT, func() -> void:
		_target = key
		_fill = V.NO_LEADER
		_render_list(true))
	row.disabled = stuck != ""
	if stuck != "":
		row.modulate.a = V.UNPICKABLE_ALPHA
	row.set_meta(V.PLACE_ROW_META, key)
	var line := _row_line(row)
	line.offset_left = V.ROW_PADDING + indent
	line.add_child(_symbol(unit))
	var who := _stack(maxf(V.UNIT_NAME_WIDTH - indent, V.UNIT_SYMBOL_WIDTH))
	who.add_child(_clipped(String(place["name"]), V.BODY_FONT_SIZE, HudStyle.INK))
	var sub := String(place["level_word"])
	if ArmyLeadership.has_hq(unit):
		sub += " " + V.HEADQUARTERS_WORD
	if with_path:
		for name in ArmyLeadership.path_names(_units, int(place["id"])):
			sub += V.JOIN + String(name)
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
	holder.add_child(_clipped(String(current.get(V.KEY_NAME, V.UNIT_NO_LEADER)), V.BODY_FONT_SIZE, HudStyle.INK))
	if not current.is_empty():
		holder.add_child(stage_line(_kind_experience(current), current, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	line.add_child(holder)
	if stuck != "":
		line.add_child(_label(stuck, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	else:
		line.add_child(_difference(leader, current))
	return row

func _kind_experience(leader: Dictionary) -> String:
	return V.WHO_EXP_FORMAT % [V.SPECIALTY_CHIPS.get(leader[V.KEY_SPECIALTY], leader[V.KEY_SPECIALTY_WORD]),
		LeaderRules.experience(leader)]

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
	if place["kind"] == V.TYPE_UNIT:
		return _unit_row(leader, place, with_parent, indent)
	var key := String(place["key"])
	var stuck := _leader_stuck(leader, place)
	var can := LeaderRules.pickable(place) and stuck == ""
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
	# A stand-in's post reads as empty: no face, no name, no experience difference.
	var standing_in := ""
	if bool(place["acting"]) and not current.is_empty():
		standing_in = String(current[V.KEY_NAME])
		current = {}
	if standing_in != "":
		line.add_child(_boxed(LeaderPortrait.make(_faction, true, false), V.ASSIGN_PORTRAIT))
	elif current.is_empty():
		var gap := Control.new()
		gap.custom_minimum_size.x = V.ASSIGN_WHO_PORTRAIT_SLOT
		line.add_child(gap)
	else:
		line.add_child(_face(current, V.ASSIGN_PORTRAIT))
	var holder := _stack(0.0)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var nobody := V.UNIT_NO_LEADER if standing_in != "" else V.NO_LEADER_NAME
	holder.add_child(_clipped(String(current.get(V.KEY_NAME, nobody)), V.BODY_FONT_SIZE, HudStyle.INK))
	var holder_sub := ""
	if standing_in != "":
		holder_sub = V.takes_over(standing_in, int(place["turns"]))
	elif not current.is_empty():
		holder_sub = V.WHO_EXP_FORMAT % [current[V.KEY_SPECIALTY_WORD], LeaderRules.experience(current)]
	elif not bool(place["earned"]):
		holder_sub = V.EARNS_FIRST_FORMAT % [int(floor(minf(place["practice"], place["need"]))),
			int(round(place["need"]))]
	if standing_in == "" and not current.is_empty():
		holder.add_child(stage_line(holder_sub, current, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	else:
		holder.add_child(_clipped(holder_sub, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	line.add_child(holder)
	if stuck != "":
		line.add_child(_label(stuck, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	elif not current.is_empty():
		# A Military Leader is weighed by all their experience, anyone else by their own kind's.
		line.add_child(_difference(leader, current) if String(leader[V.KEY_SPECIALTY]) == V.SPECIALTY_MILITARY
			else _kind_difference(leader, current))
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
	if _stuck(_by_id[leader_id], place) != "":
		return []
	return [place, _by_id[leader_id]]

func _choices() -> Dictionary:
	var pair := _chosen()
	if pair.is_empty():
		return {}
	return LeaderRules.fill_choices(pair[0], pair[1], _leaders, _places)

func _render_fill() -> void:
	_empty(_fill_box)
	if _mode != MODE_PICK and _mode != MODE_ASSIGN:
		return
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
	if not _fill_all and chosen > 0 and not shown.is_empty() and not shown.any(func(l): return int(l[V.KEY_ID]) == chosen):
		shown[shown.size() - 1] = _by_id[chosen]
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var width := V.FILL_CHIP_WIDE if _fill_all else V.FILL_CHIP_WIDTH
	# A unit may be left without a leader, and that is the first choice offered.
	if bool(choices.get("nobody", false)):
		flow.add_child(_fill_chip(V.FILL_NOBODY, _boxed(Control.new(), V.FILL_PORTRAIT), V.FILL_NOBODY_NAME,
			V.FILL_NOBODY_AWAY_SUB if bool(choices.get("away", false)) else V.FILL_NOBODY_SUB, width, chosen))
	for leader in shown:
		var home := LeaderRules.at_home(leader, from, _places, _by_key)
		var sub := V.FILL_SUB_FORMAT % [V.SPECIALTY_CHIPS.get(leader[V.KEY_SPECIALTY],
			leader[V.KEY_SPECIALTY_WORD]), LeaderRules.experience(leader)] + (V.HOME_SHORT if home else "")
		flow.add_child(_fill_chip(int(leader[V.KEY_ID]), _face(leader, V.FILL_PORTRAIT),
			String(leader[V.KEY_NAME]), sub, width, chosen,
			stage_line("", leader, V.CAP_FONT_SIZE, HudStyle.INK_DIM)))
	if list.is_empty() and not bool(choices.get("nobody", false)):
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

## `stage` is a leader's third line; the chips for nobody and someone new have none.
func _fill_chip(id: int, face: Control, title: String, sub: String, width: float, chosen: int,
		stage: Control = null) -> Button:
	var chip := _row_button(id == chosen, V.FILL_CHIP_HEIGHT, func() -> void:
		_fill = id
		_render_fill()
		_render_footer())
	chip.custom_minimum_size.x = width
	chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	chip.set_meta(V.FILL_META, id)
	var line := _row_line(chip)
	line.add_child(face)
	var words := _stack(0.0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(_clipped(title, V.BODY_FONT_SIZE, HudStyle.INK))
	words.add_child(_clipped(sub, V.CAP_FONT_SIZE, HudStyle.INK_DIM))
	if stage != null:
		words.add_child(stage)
	line.add_child(words)
	return chip

func _render_footer() -> void:
	_empty(_footer)
	if _mode == MODE_DETAILS:
		_details_footer()
		return
	var pair := _chosen() if _mode == MODE_PICK or _mode == MODE_ASSIGN else []
	var result := _label(_footer_text(pair), V.BODY_FONT_SIZE, HudStyle.INK_DIM)
	result.set_meta(V.RESULT_META, true)
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.add_child(result)
	var not_now := _button(V.NOT_NOW, "ghost", close)
	not_now.set_meta(V.NOT_NOW_META, true)
	_footer.add_child(not_now)
	var face_text := ""
	var enabled := true
	var act := _apply
	match _mode:
		MODE_FILL:
			var moves := _fill_moves()
			if moves.is_empty():
				return
			face_text = V.FILL_PLACE_ONE if moves.size() == 1 else V.FILL_PLACE_FORMAT % moves.size()
			act = _apply_fill
		MODE_STATION:
			enabled = not _choice.is_empty()
			face_text = V.STATION_GO_NONE
			if _choice.has(CHOICE_BAND):
				face_text = V.STATION_GO_FORMAT % _band_label(int(_choice[CHOICE_BAND]))
			elif _choice.has(CHOICE_WITH):
				face_text = V.STATION_WITH_GO_FORMAT % _by_key.get(LeaderRules.unit_key(int(_choice[CHOICE_WITH])),
					{}).get("name", "")
			act = _apply_station
		_:
			if _mode == MODE_ASSIGN and pair.is_empty():
				return
			enabled = not pair.is_empty()
			var unit_target: bool = _is_unit_pick() or (not pair.is_empty() and pair[0]["kind"] == V.TYPE_UNIT)
			face_text = V.PUT_IN_CHARGE_NONE if unit_target else V.PICK_CHOOSE
			if not pair.is_empty():
				face_text = V.PUT_IN_CHARGE_FORMAT % pair[1][V.KEY_NAME] if unit_target \
					else V.MAKE_FORMAT % [pair[1][V.KEY_NAME], pair[0]["title"]]
	var apply := _button(face_text, "primary", act)
	apply.disabled = not enabled
	apply.set_meta(V.APPLY_META, true)
	_footer.add_child(apply)

func _footer_text(pair: Array) -> String:
	match _mode:
		MODE_FILL:
			var left := ArmyLeadership.empty_posts(_units, _subject, _camps).size() - _fill_moves().size()
			if left <= 0:
				return V.FILL_LEFT_NONE
			return V.FILL_LEFT_ONE if left == 1 else V.FILL_LEFT_FORMAT % left
		MODE_STATION:
			if _choice.is_empty():
				return V.STATION_PICK
			return V.STATION_STAY_FORMAT % V.plural(_soldier_word()) if _filter != STATION_WHOLE else ""
	if not pair.is_empty() and pair[0]["kind"] == V.TYPE_UNIT:
		return _unit_result(pair)
	if _mode == MODE_PICK and pair.is_empty():
		return V.PICK_ONE
	return _result_line(pair)

## What the chosen pair would do, ASKED: the percent a soldier unit would fight at, or a headquarters' range and
## who is in it. Blank until the answer lands.
func _unit_result(pair: Array) -> String:
	var place: Dictionary = pair[0]
	var unit: Dictionary = place["unit"]
	if not _range.is_valid():
		return ""
	var view: Dictionary = _range.call(int(place["id"]), int(pair[1][V.KEY_ID]), ArmyLeadership.hex_of(unit))
	if String(view.get("state", "")) != ForecastQuery.STATE_READY:
		return ""
	var answer: Dictionary = view["answer"]
	var text := ""
	if ArmyLeadership.has_hq(unit):
		var whole: int = (answer.get("units_in", []) as Array).size()
		var total: int = whole + (answer.get("units_fading", []) as Array).size() \
			+ (answer.get("units_out", []) as Array).size()
		var counted := V.FOOT_ALL_FORMAT % V.counted(total, _soldier_word()) if whole == total \
			else V.FOOT_SOME_FORMAT % [whole, V.counted(total, _soldier_word())]
		text = V.FOOT_RANGE_FORMAT % [V.hexes(int(answer.get("range", 0))), counted]
		var limit := int(answer.get(V.ANSWER_UNITS_LIMIT, 0))
		if limit > 0:
			text += " " + V.FOOT_HANDLES_FORMAT % V.counted(limit, V.UNIT_WORD)
	else:
		text = V.FOOT_BATTLE_FORMAT % roundi(float(answer.get("help_percent", 0.0)))
	var pooled := _pooled_line(place)
	return text if pooled == "" else text + " " + pooled

## Who the chosen pair sends to the pool: the post's holder, unless they take the post left behind.
func _pooled_line(place: Dictionary) -> String:
	var current: Dictionary = _by_id.get(int(place["leader"]), {})
	if current.is_empty() or bool(place["acting"]):
		return ""
	var choices := _choices()
	if not choices.is_empty() and LeaderRules.fill_of(choices, _fill) == int(current[V.KEY_ID]):
		return ""
	return V.RESULT_POOL_FORMAT % current[V.KEY_NAME]

## The consequence line for a band, tribe or city.
func _result_line(pair: Array) -> String:
	if pair.is_empty():
		return V.RESULT_PICK
	var place: Dictionary = pair[0]
	var current: Dictionary = _by_id.get(int(place["leader"]), {})
	# A settled holder goes to the pool unless the fill gives them the post left behind.
	if _mode == MODE_PICK or current.is_empty() or not bool(place["acting"]):
		return _pooled_line(place)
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

# ---- auto-fill leaders ---------------------------------------------------------------------------------------------

## `[[post unit, leader]]`: free Military Leaders by experience into the empty posts in camp, biggest unit first.
func _fill_moves() -> Array:
	var free := ArmyLeadership.free_military(_leaders)
	var posts := ArmyLeadership.empty_posts(_units, _subject, _camps)
	var out: Array = []
	var count := mini(free.size(), posts.size())
	for i in count:
		# Each post takes the best still free in its own order: a headquarters by command.
		free.sort_custom(LeaderRules.unit_order(_by_key.get(LeaderRules.unit_key(ArmyTree.id_of(posts[i])), {})))
		out.append([posts[i], free.pop_front()])
	return out

func _fill_list() -> void:
	var moves := _fill_moves()
	_list.add_child(_cap("%s  %d" % [V.FILL_DIALOG_CAP, moves.size()]))
	for move in moves:
		var unit: Dictionary = move[0]
		var leader: Dictionary = move[1]
		var row := _row_button(false, V.UNIT_ROW_HEIGHT, func() -> void: pass)
		row.set_meta(V.FILL_ROW_META, ArmyTree.id_of(unit))
		var line := _row_line(row)
		line.add_child(_symbol(unit))
		var who := _stack(V.UNIT_NAME_WIDTH)
		who.add_child(_clipped(String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), V.BODY_FONT_SIZE, HudStyle.INK))
		var sub := String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
		if ArmyLeadership.has_hq(unit):
			sub += " " + V.HEADQUARTERS_WORD
		for name in ArmyLeadership.path_names(_units, ArmyTree.id_of(unit)):
			sub += V.JOIN + String(name)
		who.add_child(_clipped(sub, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
		line.add_child(who)
		line.add_child(_face(leader, V.ASSIGN_PORTRAIT))
		var holder := _stack(0.0)
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		holder.add_child(_clipped(String(leader[V.KEY_NAME]), V.BODY_FONT_SIZE, HudStyle.INK))
		holder.add_child(stage_line(_kind_experience(leader), leader, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
		line.add_child(holder)
		line.add_child(_difference(leader, {}))
		_list.add_child(row)

func _apply_fill() -> void:
	var moves := _fill_moves()
	close()
	for move in moves:
		apply_requested.emit(LeaderRules.command(_faction, int(move[1][V.KEY_ID]),
			{"kind": V.TYPE_UNIT, "id": ArmyTree.id_of(move[0])}, V.NO_LEADER))

# ---- where a headquarters stands -------------------------------------------------------------------------------

func _band(band_id: int) -> Dictionary:
	return (_station.get("bands", {}) as Dictionary).get(band_id, {})

func _band_label(band_id: int) -> String:
	return String(_band(band_id).get("label", ""))

func _band_hex(band_id: int) -> Vector2i:
	var band := _band(band_id)
	return Vector2i(int(band.get("x", -1)), int(band.get("y", -1)))

## The headquarters above (and, moving the whole unit, at) the subject that have a leader.
func _chain_headquarters() -> Array:
	var out: Array = []
	var chain := ArmyTree.chain_above(ArmyTree.index(_units), _subject)
	for unit in chain:
		if ArmyLeadership.has_hq(unit) and ArmyLeadership.leader_id(unit) != V.NO_LEADER:
			out.append(unit)
	return out

func _station_list() -> void:
	var unit := _subject_unit()
	var whole := _filter == STATION_WHOLE
	var needle := _query.strip_edges().to_lower()
	var rows: Array = (_station.get("rows", []) as Array).filter(func(r):
		return needle == "" or String(r["label"]).to_lower().contains(needle))
	_list.add_child(_cap("%s  %d" % [V.STATION_CAP_CAMPS, rows.size()]))
	var at := ArmyLeadership.hex_of(unit)
	for entry in rows:
		var band_id := int(entry["band"])
		var here: bool = ArmyLeadership.hq_in_camp(unit) and at == _band_hex(band_id)
		var sub := String(entry["walk"])
		if not whole:
			sub = V.STATION_HERE_NOW if here else _here_text(at, _band_hex(band_id))
		var asks: Array = []
		if not whole:
			asks.append([_subject, _band_hex(band_id)])
		else:
			for above in _chain_headquarters():
				asks.append([ArmyTree.id_of(above), ArmyLeadership.hex_of(above)])
		var off := here and not whole
		_station_row({CHOICE_BAND: band_id}, String(entry["label"]), sub, off, asks,
			_band_hex(band_id), not whole)
	if whole:
		return
	var beside := _units_beside()
	if beside.is_empty():
		return
	_list.add_child(_cap("%s  %d" % [V.STATION_CAP_UNITS, beside.size()]))
	for other in beside:
		var hex := ArmyLeadership.hex_of(other)
		var title := ArmyLeadership.title_of(other)
		# A Squad further down is named with the unit it belongs to.
		var parent := int(other.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		if parent != _subject:
			title += V.JOIN + String(ArmyTree.index(_units).get(parent, {}).get(HudArmyVocab.UNIT_NAME_KEY, ""))
		_station_row({CHOICE_WITH: ArmyTree.id_of(other)}, title, _here_text(at, hex), false,
			[[_subject, hex]], hex, true)

## One row per unit directly below; for units of units, their soldier units that are away or stationed out.
func _units_beside() -> Array:
	var kids := ArmyTree.children_of(_units, _subject)
	var out: Array = []
	for kid in kids:
		if ArmyTree.holds_soldiers(kid):
			out.append(kid)
			continue
		out.append(kid)
		for squad in ArmyTree.squads_under(_units, ArmyTree.id_of(kid)):
			if ArmyLeadership.is_marching(squad) or ArmyLeadership.hex_of(squad) != ArmyLeadership.hex_of(kid):
				out.append(squad)
	return out

## A place's second line before its answer lands: only the headquarters' own hex is known.
func _here_text(from: Vector2i, to: Vector2i) -> String:
	return V.STATION_HERE if from == to else ""

## A place's second line from its answer: the walk there, and an enemy near it.
static func _place_text(before: String, answer: Dictionary) -> String:
	var parts: Array[String] = []
	if before != "":
		parts.append(before)
	elif bool(answer.get("no_way", false)):
		return HudArmyVocab.NO_WAY_TEXT
	else:
		parts.append(V.STATION_AWAY_FORMAT % V.turns(int(answer.get("turns_away", 0))))
	if bool(answer.get("has_enemy", false)):
		var near := int(answer.get("enemy_distance", 0))
		parts.append(V.STATION_ENEMY_HERE if near == 0 else V.STATION_ENEMY_FORMAT % V.hexes(near))
	return V.JOIN.join(parts)

## `own`: the figure is the subject's own "X of Y in range"; else how many headquarters above reach the camp.
func _station_row(pick_value: Dictionary, title: String, sub: String, off: bool, asks: Array, hex: Vector2i,
		own: bool) -> void:
	var row := _row_button(_choice == pick_value, V.UNIT_ROW_HEIGHT, func() -> void: choose(pick_value))
	row.disabled = off
	if off:
		row.modulate.a = V.UNPICKABLE_ALPHA
	row.set_meta(V.STATION_ROW_META, pick_value)
	var line := _row_line(row)
	var who := _stack(0.0)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_child(_clipped(title, V.BODY_FONT_SIZE, HudStyle.INK))
	var place := _clipped(sub, V.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	who.add_child(place)
	line.add_child(who)
	var figure := _label("", V.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	figure.name = "Figure"
	line.add_child(figure)
	_list.add_child(row)
	if not asks.is_empty():
		_asks.append({"label": figure, "asks": asks, "row": row, "hex": hex, "own": own, "asked": false,
			"place": place, "sub": sub})

func _ask_after_layout() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	_ask_visible()

## Ask for the rows on screen only; the rest are asked as they scroll in.
func _ask_visible() -> void:
	if _mode != MODE_STATION or not is_instance_valid(_scroll):
		return
	var view := _scroll.get_global_rect()
	for entry in _asks:
		if is_instance_valid(entry["row"]) and view.intersects((entry["row"] as Control).get_global_rect()):
			entry["asked"] = true
	_fill_station_answers()

func _fill_station_answers() -> void:
	if not _range.is_valid():
		return
	for entry in _asks:
		if not bool(entry["asked"]) or not is_instance_valid(entry["label"]):
			continue
		var within := 0
		var count := 0
		var ready := true
		var total := 0
		for ask in entry["asks"]:
			var at: Vector2i = entry["hex"] if bool(entry["own"]) else ask[1]
			var view: Dictionary = _range.call(int(ask[0]), 0, at)
			if String(view.get("state", "")) != ForecastQuery.STATE_READY:
				ready = false
				continue
			var answer: Dictionary = view["answer"]
			if bool(entry["own"]):
				(entry["place"] as Label).text = _place_text(String(entry["sub"]), answer)
				within = (answer.get("units_in", []) as Array).size()
				total = within + (answer.get("units_fading", []) as Array).size() \
					+ (answer.get("units_out", []) as Array).size()
			else:
				count += 1
				if (answer.get("full", []) as Array).has(entry["hex"]):
					within += 1
		if not ready or (bool(entry["own"]) and _subject_leaderless()):
			continue
		(entry["label"] as Label).text = V.STATION_IN_RANGE_FORMAT % [within, V.counted(total, _soldier_word())] \
			if bool(entry["own"]) else V.STATION_HQ_RANGE_FORMAT % [within, count]

## A headquarters nobody leads reaches nobody, so its places state no range.
func _subject_leaderless() -> bool:
	return ArmyLeadership.leader_id(ArmyTree.index(_units).get(_subject, {})) == V.NO_LEADER

func _apply_station() -> void:
	if _choice.is_empty():
		return
	var unit := _subject
	var picked := _choice.duplicate()
	var whole := _filter == STATION_WHOLE
	close()
	if picked.has(CHOICE_WITH):
		order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_HEADQUARTERS, HudArmyVocab.PAYLOAD_UNIT: unit,
			HudArmyVocab.PAYLOAD_WITH: int(picked[CHOICE_WITH])})
		return
	var band := int(picked[CHOICE_BAND])
	if whole:
		order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_STATION, HudArmyVocab.PAYLOAD_UNIT: unit,
			HudArmyVocab.PAYLOAD_BAND: band})
	order_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_HEADQUARTERS, HudArmyVocab.PAYLOAD_UNIT: unit,
		HudArmyVocab.PAYLOAD_BAND: band})

# ---- widgets -----------------------------------------------------------------------------------------------------

## **A LINE WITH THE LEADER'S LIFE STAGE IN IT**: `before · stage · after`, the stage in the warning ink when they
## are Old. Only `after` gives way when the line is short of room, so the stage is never cut.
static func stage_line(before: String, leader: Dictionary, size_px: int, ink: Color,
		after: String = "") -> HBoxContainer:
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	line.add_theme_constant_override("separation", 0)
	if before != "":
		line.add_child(_label(before + V.JOIN, size_px, ink))
	var stage := _label(LeaderRules.stage_words(leader), size_px,
		HudStyle.WARN if LeaderRules.is_old(leader) else ink)
	stage.set_meta(V.STAGE_META, int(leader[V.KEY_ID]))
	line.add_child(stage)
	if after != "":
		var tail := _clipped(after, size_px, ink)
		tail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(tail)
	return line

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

static func _row_line(row: Control) -> HBoxContainer:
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
