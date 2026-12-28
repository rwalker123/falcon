class_name LeaderController
extends RefCounted

## **THE LEADER SCREENS' ONE CONTROLLER** (#956, `.claude/rules/client/leaders.md`): it holds the player's
## `leaders` rows and places each snapshot, owns the `LeaderSheet` (picker and assign panel), answers the
## leader block / NEXT LEADER bar for the Band tab and the tribe / city page, builds the faction page's
## Leaders tab, feeds the turn orb's leader rows, and is the only emitter of `assign_leader`
## (`command_requested`, which `HudLayer` relays and `Main.format_leader_command` renders). There is no
## optimistic write: the next snapshot says where everyone is.

signal command_requested(payload: Dictionary)
## A `unit_station` / `unit_headquarters` order from the station dialog (`HudArmyVocab.VERB_*`).
signal order_requested(payload: Dictionary)
## Show a unit in the order of battle; move its headquarters on the map.
signal unit_requested(unit_id: int)
signal move_requested(unit_id: int)
## A `command_range` answer landed.
signal range_answered
## The leader or place rows moved.
signal world_changed

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

var _popover_host: Callable
var _orb: TurnOrbController = null
var _panel_controller: BandPanelController = null
var _sheet: LeaderSheet = null
## The statistics the leader rows are read against, in wire order.
var _statistics: Array = []
var _leaders: Array = []
var _bands: Array = []
var _places: Array = []
var _by_key: Dictionary = {}
var _by_id: Dictionary = {}
var _units: Array = []
var _query: ForecastQuery = null
## Stamped into every `command_range` key: a snapshot that moved the army asks again.
var _revision := 0
var _turn := 0
## The turn each unit was first seen without the leader it lost: `{unit id: turn}`, while it has none.
var _lost_on: Dictionary = {}

var _tab_filter := V.TYPE_ALL
var _tab_query := ""
var _tab_highlight := V.NO_LEADER
var _tab_field: LineEdit = null
var _tab_highlighted: Control = null

func setup(popover_host: Callable, orb: TurnOrbController, panel_controller: BandPanelController) -> void:
	_popover_host = popover_host
	_orb = orb
	_panel_controller = panel_controller
	if _orb != null:
		_orb.leader_row_requested.connect(on_orb_row)

## The `leaders` section's configured statistics, sent ahead of the list they describe.
func set_statistics(rows: Array) -> void:
	_statistics = rows

## The `leaders` section: the whole list, the player's own.
func set_leaders(rows: Array) -> void:
	_leaders = rows
	_refresh_world()

## The player's resident bands, each snapshot.
func set_bands(player_bands: Array) -> void:
	_bands = player_bands
	_refresh_world()

## The `army` section's units.
func set_units(units: Array) -> void:
	_units = units
	_refresh_world()

## The snapshot's turn, which reaches the HUD before its `army` and `leaders` sections.
func set_turn(turn: int) -> void:
	if turn == _turn:
		return
	_turn = turn
	_push_orb_rows()

func set_query(query: ForecastQuery) -> void:
	_query = query

func reset_world_state() -> void:
	close_sheet()
	_leaders = []
	_statistics = []
	_bands = []
	_units = []
	_lost_on = {}
	_tab_filter = V.TYPE_ALL
	_tab_query = ""
	_tab_highlight = V.NO_LEADER
	_refresh_world()

func _refresh_world() -> void:
	_revision += 1
	_places = LeaderRules.build_places(_bands)
	_places.append_array(LeaderRules.unit_places(_units, camps()))
	_by_key = LeaderRules.index_places(_places)
	_by_id = LeaderRules.index_leaders(_leaders)
	_push_world_to_sheet()
	_note_lost_leaders()
	_push_orb_rows()
	world_changed.emit()

func _push_world_to_sheet() -> void:
	if _sheet != null:
		_sheet.set_world(HudConst.PLAYER_FACTION_ID, _leaders, _places, _units, _statistics, camps())

func _push_orb_rows() -> void:
	if _orb != null:
		_orb.set_leader_attention(needed_rows())

func _note_lost_leaders() -> void:
	var still: Dictionary = {}
	for unit in _units:
		if bool((unit as Dictionary).get("lost_leader", false)):
			var id := ArmyTree.id_of(unit)
			still[id] = _lost_on.get(id, _turn)
	_lost_on = still

func leaders() -> Array:
	return _leaders

func places() -> Array:
	return _places

# ---- the sheet -------------------------------------------------------------------------------------------------

func sheet() -> LeaderSheet:
	if _sheet == null:
		_sheet = LeaderSheet.new()
		var host: Node = _popover_host.call()
		host.add_child(_sheet)
		_sheet.apply_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
		_sheet.order_requested.connect(func(payload: Dictionary) -> void: order_requested.emit(payload))
		_sheet.set_range_query(range_view)
		_push_world_to_sheet()
	return _sheet

func is_sheet_open() -> bool:
	return _sheet != null and _sheet.visible

func close_sheet() -> void:
	if _sheet != null:
		_sheet.close()

func open_picker(place_key: String) -> void:
	sheet().open_pick(place_key)

func open_details(leader_id: int) -> void:
	sheet().open_details(leader_id)

func open_assign(leader_id: int) -> void:
	sheet().open_assign(leader_id)

func open_fill(unit_id: int) -> void:
	sheet().open_fill(unit_id)

func open_station(unit_id: int, station: Dictionary) -> void:
	sheet().open_station(unit_id, station)

# ---- what the army's screens read ----------------------------------------------------------------------------------

func leader_row(leader_id: int) -> Dictionary:
	return _by_id.get(leader_id, {})

func units() -> Array:
	return _units

func unit_place(unit_id: int) -> Dictionary:
	return _by_key.get(LeaderRules.unit_key(unit_id), {})

func at_home_in_unit(leader: Dictionary, unit_id: int) -> bool:
	var place := unit_place(unit_id)
	return not place.is_empty() and LeaderRules.at_home(leader, place, _places, _by_key)

func free_military_count() -> int:
	return ArmyLeadership.free_military(_leaders).size()

func face_era(leader: Dictionary) -> int:
	return LeaderRules.era_for(leader, _by_key)

# ---- the command range question --------------------------------------------------------------------------------------

const RANGE_SUBJECT_PREFIX := ForecastQuery.KIND_COMMAND_RANGE + ":"

## **THE ONE WAY RANGE, REACH AND PERCENT ARE LEARNED**: `command_range` for `unit_id` under `leader_id` (0 = its
## own) from `hex`, as a `ForecastQuery` view. Asked once per question and per snapshot.
func range_view(unit_id: int, leader_id: int, hex: Vector2i) -> Dictionary:
	if _query == null:
		return {"state": ForecastQuery.STATE_PENDING, "answer": {}}
	var subject := "%s%d:%d:%d,%d" % [RANGE_SUBJECT_PREFIX, unit_id, leader_id, hex.x, hex.y]
	var key := "%s@%d" % [subject, _revision]
	_query.ask(ForecastQuery.KIND_COMMAND_RANGE, subject, key, {"faction_id": HudConst.PLAYER_FACTION_ID,
		"unit": unit_id, "leader": leader_id, "x": hex.x, "y": hex.y})
	return _query.view(subject, key)

func on_answered(subject: String) -> void:
	if not subject.begins_with(RANGE_SUBJECT_PREFIX):
		return
	if _sheet != null:
		_sheet.refresh_answers()
	range_answered.emit()

# ---- the leader block and the NEXT LEADER bar ------------------------------------------------------------------

## What `LeaderBlock.build` draws for a place, `{}` when the place or its leader's row is not ours.
func _view(place: Dictionary) -> Dictionary:
	var id := int(place["leader"])
	var leader: Dictionary = _by_id.get(id, {})
	if id != V.NO_LEADER and leader.is_empty():
		return {}
	var band: Dictionary = place["band"]
	var is_band: bool = place["kind"] == V.TYPE_BAND
	var council := int(band.get("leader_kind", 0)) == HudFormat.LEADER_KIND_ELDER_COUNCIL if is_band \
		else int(band.get(V.KEY_TRIBE_LEADER_KIND, 0)) == HudFormat.TRIBE_LEADER_COUNCIL
	return {"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)), "leader_id": id,
		"name": String(leader.get(V.KEY_NAME, "")), "title": place["title"], "kind": place["kind"],
		"kind_word": String(leader.get(V.KEY_SPECIALTY_WORD, "")), "council": council,
		"era": LeaderPortrait.ERA_CITY if int(place["city_id"]) != HudTribeVocab.NO_CITY else LeaderPortrait.ERA_EARLY,
		"acting": bool(place["acting"]), "turns": int(place["turns"]),
		"old": not leader.is_empty() and LeaderRules.is_old(leader)}

## The Band tab's block for a band that HAS a leader (with `lines`, the reach), plus its NEXT LEADER bars;
## `[]` for a band with none, which keeps the chief-progress block the caller draws.
func band_blocks(band: Dictionary, lines: Array, tooltip: String) -> Array[Control]:
	var out: Array[Control] = []
	var key := LeaderRules.band_key(int(band.get("band_id", HudConst.NO_BAND_ID)))
	if not _by_key.has(key):
		return out
	var place: Dictionary = _by_key[key]
	var view := _view(place)
	if view.is_empty() or int(place["leader"]) == V.NO_LEADER:
		return out
	var help: Array = band.get(V.KEY_LEADER_HELP, [])
	var help_line := LeaderBlock.help_line(help)
	if help_line != "":
		lines = lines + [{"text": help_line, "color": HudStyle.INK_DIM}]
		var whose := LeaderBlock.help_tip(help, String(view["name"]),
			String(leader_row(int(band.get(V.KEY_TRIBE_LEADER_ID, V.NO_LEADER))).get(V.KEY_NAME, "")))
		if whose != "":
			tooltip = whose if tooltip == "" else tooltip + "\n" + whose
	out.append(LeaderBlock.build(view, func() -> void: open_picker(key),
		func() -> void: open_details(int(place["leader"])), lines, tooltip))
	var bank := LeaderBlock.build_kinds(LeaderBlock.band_kinds(band, true))
	if bank != null:
		out.append(bank)
	return out

## The tribe page's (and city page's) block and NEXT LEADER row.
func government_blocks(tribe_id: int) -> Array[Control]:
	var out: Array[Control] = []
	var key := LeaderRules.tribe_key(tribe_id)
	if not _by_key.has(key):
		return out
	var place: Dictionary = _by_key[key]
	var view := _view(place)
	if view.is_empty():
		return out
	out.append(LeaderBlock.build(view, func() -> void: open_picker(key),
		func() -> void: open_details(int(place["leader"]))))
	var in_city: bool = place["kind"] == V.TYPE_CITY
	var bank := LeaderBlock.build_kinds(LeaderBlock.kinds((place["band"] as Dictionary).get(V.KEY_TRIBE_LEADER_BANKS, []),
		[], V.BANK_TIP_CITY if in_city else V.BANK_TIP_TRIBE, in_city))
	if bank != null:
		out.append(bank)
	return out

# ---- the faction page's Leaders tab ----------------------------------------------------------------------------

## The tab's column. A search field that held the keyboard hands it, with its caret, to the new one.
func tab_column() -> VBoxContainer:
	var typing := is_instance_valid(_tab_field) and _tab_field.has_focus()
	var caret := _tab_field.caret_column if typing else 0
	var built := LeaderTab.build({"faction": HudConst.PLAYER_FACTION_ID, "leaders": _leaders,
		"places": _places, "filter": _tab_filter, "query": _tab_query, "highlight": _tab_highlight},
		_on_tab_filter, _on_tab_query, open_assign, open_details)
	_tab_field = built["field"]
	_tab_highlighted = built["highlighted"]
	if typing:
		_restore_focus.call_deferred(_tab_field, caret)
	return built["column"]

func _restore_focus(field: LineEdit, caret: int) -> void:
	if is_instance_valid(field) and field.is_inside_tree():
		field.grab_focus()
		field.caret_column = caret

func _on_tab_filter(kind: String) -> void:
	_tab_filter = kind
	_panel_controller.rerender()

func _on_tab_query(text: String) -> void:
	if text == _tab_query:
		return
	_tab_query = text
	_panel_controller.rerender()

## Open the faction page on the Leaders tab with one leader's row shown and lit.
func show_in_tab(leader_id: int) -> void:
	_tab_filter = V.TYPE_ALL
	_tab_query = ""
	_tab_highlight = leader_id
	_panel_controller.show_leaders_tab()

## The lit row, for the panel to scroll to; `null` when none.
func highlighted_row() -> Control:
	return _tab_highlighted if is_instance_valid(_tab_highlighted) else null

# ---- the turn orb ------------------------------------------------------------------------------------------------

## One row per tribe or city whose leader only stands in, then the army's: a unit that lost its leader, on the turn it
## did and again while a Military Leader is free to take the post; a guard's top headquarters with none while one is
## free; and an exposed headquarters. None blocks.
func needed_rows() -> Array:
	var rows: Array = []
	var free_count := free_military_count()
	for place in _places:
		if not bool(place["acting"]) or not _by_id.has(int(place["leader"])):
			continue
		var leader: Dictionary = _by_id[int(place["leader"])]
		rows.append(_orb_row(V.ORB_NEEDED_KIND, HudAttentionVocab.ATTENTION_SEVERITY_WARN,
			V.ORB_NEEDED_FORMAT % place["name"],
			V.takes_over(String(leader[V.KEY_NAME]), int(place["turns"])), int(place["id"]), V.CHOOSE_BUTTON))
	var word := ArmyLeadership.soldier_word(_units)
	for problem in ArmyLeadership.problems(_units, free_count):
		var unit: Dictionary = problem[ArmyLeadership.PROBLEM_UNIT]
		var id := ArmyTree.id_of(unit)
		var unit_name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
		match String(problem[ArmyLeadership.PROBLEM_TYPE]):
			V.PROBLEM_LOST:
				if int(_lost_on.get(id, _turn)) != _turn and not (free_count > 0 and can_take(id)):
					continue
				var path := ArmyLeadership.path_names(_units, id)
				rows.append(_orb_row(V.ORB_LOST_KIND, HudAttentionVocab.ATTENTION_SEVERITY_WARN,
					V.ORB_LOST_FORMAT % unit_name,
					V.JOIN.join(PackedStringArray(path)) if not path.is_empty()
						else String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")),
					id, V.CHOOSE_BUTTON if can_take(id) else V.ORB_SHOW))
			V.PROBLEM_NONE:
				rows.append(_orb_row(V.ORB_EMPTY_KIND, HudAttentionVocab.ATTENTION_SEVERITY_WARN,
					V.ORB_EMPTY_FORMAT % unit_name, V.ORB_EMPTY_DETAIL_FORMAT % V.plural(word), id,
					V.CHOOSE_BUTTON if can_take(id) else V.ORB_SHOW))
			V.PROBLEM_EXPOSED:
				var near := int(unit.get("hq_enemy_distance", 0))
				rows.append(_orb_row(V.ORB_EXPOSED_KIND, HudAttentionVocab.ATTENTION_SEVERITY_WARN,
					V.headquarters_name(unit_name),
					V.ORB_EXPOSED_HERE_FORMAT % word if near == 0 else V.ORB_EXPOSED_DETAIL_FORMAT % [V.hexes(near), word],
					id, V.MOVE_BUTTON_TEXT))
	return rows

## The hexes of the player's camps (`ArmyLeadership.camps`).
func camps() -> Dictionary:
	return ArmyLeadership.camps(_bands)

## Whether somebody can take a unit's post now.
func can_take(unit_id: int) -> bool:
	var place := unit_place(unit_id)
	return not place.is_empty() and not _leaders.is_empty() and not ArmyLeadership.is_fixed(_units, place["unit"], camps())

## One row per leader who joined the pool this turn and is still in it. A Military Leader's opens the assign panel.
func risen_rows(leader_ids: Array) -> Array:
	var rows: Array = []
	for id in leader_ids:
		var leader: Dictionary = _by_id.get(int(id), {})
		if leader.is_empty() or LeaderRules.held_key(leader) != "":
			continue
		rows.append(_orb_row(V.ORB_RISEN_KIND, HudAttentionVocab.ATTENTION_SEVERITY_INFO,
			V.ORB_RISEN_FORMAT % [leader[V.KEY_NAME], leader[V.KEY_SPECIALTY_WORD]],
			V.ORB_RISEN_DETAIL_FORMAT % LeaderRules.home_label(leader, _places, _by_key), int(id),
			V.ORB_ASSIGN if String(leader[V.KEY_SPECIALTY]) == V.SPECIALTY_MILITARY else V.ORB_SEE))
	return rows

## The turn's life news: a leader with a post who grew old (`old_ids`), and a band whose leader died of old age or
## suddenly (`deaths`: `{band_id, name, next_name}`). A dead tribe or unit leader's post has its own row.
func life_rows(old_ids: Array, deaths: Array) -> Array:
	var rows: Array = []
	for id in old_ids:
		var leader: Dictionary = _by_id.get(int(id), {})
		if leader.is_empty() or not _by_key.has(LeaderRules.held_key(leader)):
			continue
		var place: Dictionary = _by_key[LeaderRules.held_key(leader)]
		var choosable: bool = place["kind"] != V.TYPE_UNIT or can_take(int(place["id"]))
		rows.append(_orb_row(V.ORB_OLD_KIND, HudAttentionVocab.ATTENTION_SEVERITY_INFO,
			V.ORB_OLD_FORMAT % leader[V.KEY_NAME], LeaderRules.where(leader, _by_key), int(id),
			V.CHOOSE_BUTTON if choosable else V.ORB_SHOW))
	for death in deaths:
		var key := LeaderRules.band_key(int(death["band_id"]))
		if not _by_key.has(key):
			continue
		var next_name := String(death["next_name"])
		rows.append(_orb_row(V.ORB_DIED_KIND, HudAttentionVocab.ATTENTION_SEVERITY_INFO,
			V.ORB_DIED_FORMAT % death["name"],
			"" if next_name == "" else V.ORB_SUCCESSOR_FORMAT % [next_name, _by_key[key]["name"]],
			int(death["band_id"]), V.REPLACE_BUTTON))
	return rows

static func _orb_row(kind: String, severity: String, label: String, detail: String, subject: int,
		action: String) -> Dictionary:
	return {"kind": kind, "severity": severity, "blocking": false, "label": label, "detail": detail,
		"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		HudAttentionVocab.ATTENTION_PANEL_SUBJECT: subject, HudAttentionVocab.ATTENTION_ACTION_TEXT: action}

func on_orb_row(kind: String, subject: int) -> void:
	match kind:
		V.ORB_NEEDED_KIND:
			open_picker(LeaderRules.tribe_key(subject))
		V.ORB_LOST_KIND, V.ORB_EMPTY_KIND:
			unit_requested.emit(subject)
			if can_take(subject):
				open_picker(LeaderRules.unit_key(subject))
		V.ORB_EXPOSED_KIND:
			move_requested.emit(subject)
		V.ORB_OLD_KIND:
			_open_post_of(subject)
		V.ORB_DIED_KIND:
			open_picker(LeaderRules.band_key(subject))
		_:
			if String(leader_row(subject).get(V.KEY_SPECIALTY, "")) == V.SPECIALTY_MILITARY:
				open_assign(subject)
			else:
				show_in_tab(subject)

## The picker on the post `leader_id` holds; a unit is shown, and picked for only when it can be changed.
func _open_post_of(leader_id: int) -> void:
	var key := LeaderRules.held_key(leader_row(leader_id))
	if not _by_key.has(key):
		return
	var place: Dictionary = _by_key[key]
	if place["kind"] != V.TYPE_UNIT:
		open_picker(key)
		return
	unit_requested.emit(int(place["id"]))
	if can_take(int(place["id"])):
		open_picker(key)
