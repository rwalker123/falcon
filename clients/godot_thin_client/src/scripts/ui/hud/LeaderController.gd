class_name LeaderController
extends RefCounted

## **THE LEADER SCREENS' ONE CONTROLLER** (#956, `.claude/rules/client/leaders.md`): it holds the player's
## `leaders` rows and places each snapshot, owns the `LeaderSheet` (picker and assign panel), answers the
## leader block / NEXT LEADER bar for the Band tab and the tribe / city page, builds the faction page's
## Leaders tab, feeds the turn orb's leader rows, and is the only emitter of `assign_leader`
## (`command_requested`, which `HudLayer` relays and `Main.format_leader_command` renders). There is no
## optimistic write: the next snapshot says where everyone is.

signal command_requested(payload: Dictionary)

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

var _popover_host: Callable
var _orb: TurnOrbController = null
var _panel_controller: BandPanelController = null
var _sheet: LeaderSheet = null
var _leaders: Array = []
var _bands: Array = []
var _places: Array = []
var _by_key: Dictionary = {}
var _by_id: Dictionary = {}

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

## The `leaders` section: the whole list, the player's own.
func set_leaders(rows: Array) -> void:
	_leaders = rows
	_refresh_world()

## The player's resident bands, each snapshot.
func set_bands(player_bands: Array) -> void:
	_bands = player_bands
	_refresh_world()

func reset_world_state() -> void:
	close_sheet()
	_leaders = []
	_bands = []
	_tab_filter = V.TYPE_ALL
	_tab_query = ""
	_tab_highlight = V.NO_LEADER
	_refresh_world()

func _refresh_world() -> void:
	_places = LeaderRules.build_places(_bands)
	_by_key = LeaderRules.index_places(_places)
	_by_id = LeaderRules.index_leaders(_leaders)
	if _sheet != null:
		_sheet.set_world(HudConst.PLAYER_FACTION_ID, _leaders, _places)
	if _orb != null:
		_orb.set_leader_attention(needed_rows())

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
		_sheet.set_world(HudConst.PLAYER_FACTION_ID, _leaders, _places)
	return _sheet

func is_sheet_open() -> bool:
	return _sheet != null and _sheet.visible

func close_sheet() -> void:
	if _sheet != null:
		_sheet.close()

func open_picker(place_key: String) -> void:
	sheet().open_pick(place_key)

func open_assign(leader_id: int) -> void:
	sheet().open_assign(leader_id)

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
	return {"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"name": String(leader.get(V.KEY_NAME, "")), "title": place["title"],
		"kind_word": String(leader.get(V.KEY_SPECIALTY_WORD, "")), "council": council,
		"era": LeaderPortrait.ERA_CITY if int(place["city_id"]) != HudTribeVocab.NO_CITY else LeaderPortrait.ERA_EARLY,
		"acting": bool(place["acting"]), "turns": int(place["turns"])}

## The Band tab's block for a band that HAS a leader (with `lines`, the reach), plus its NEXT LEADER bar;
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
	out.append(LeaderBlock.build(view, func() -> void: open_picker(key), lines, tooltip))
	var bank := LeaderBlock.build_bank(float(place["practice"]), float(place["need"]),
		LeaderBlock.band_sources(band), V.BANK_TIP_BAND)
	if bank != null:
		out.append(bank)
	return out

## The tribe page's (and city page's) block and bar.
func government_blocks(tribe_id: int) -> Array[Control]:
	var out: Array[Control] = []
	var key := LeaderRules.tribe_key(tribe_id)
	if not _by_key.has(key):
		return out
	var place: Dictionary = _by_key[key]
	var view := _view(place)
	if view.is_empty():
		return out
	out.append(LeaderBlock.build(view, func() -> void: open_picker(key)))
	var practice := float(place["practice"])
	var bank := LeaderBlock.build_bank(practice, float(place["need"]), LeaderBlock.tribe_sources(practice),
		V.BANK_TIP_CITY if place["kind"] == V.TYPE_CITY else V.BANK_TIP_TRIBE)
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
		_on_tab_filter, _on_tab_query, open_assign)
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

## One row per tribe or city whose leader only stands in.
func needed_rows() -> Array:
	var rows: Array = []
	for place in _places:
		if not bool(place["acting"]) or not _by_id.has(int(place["leader"])):
			continue
		var leader: Dictionary = _by_id[int(place["leader"])]
		var turns := int(place["turns"])
		rows.append(_orb_row(V.ORB_NEEDED_KIND, HudAttentionVocab.ATTENTION_SEVERITY_WARN,
			V.ORB_NEEDED_FORMAT % place["name"],
			V.ORB_NEEDED_DETAIL_ONE % leader[V.KEY_NAME] if turns == 1
				else V.ORB_NEEDED_DETAIL_FORMAT % [leader[V.KEY_NAME], turns],
			int(place["id"]), V.CHOOSE_BUTTON))
	return rows

## One row per leader who joined the pool this turn and is still in it.
func risen_rows(leader_ids: Array) -> Array:
	var rows: Array = []
	for id in leader_ids:
		var leader: Dictionary = _by_id.get(int(id), {})
		if leader.is_empty() or LeaderRules.held_key(leader) != "":
			continue
		rows.append(_orb_row(V.ORB_RISEN_KIND, HudAttentionVocab.ATTENTION_SEVERITY_INFO,
			V.ORB_RISEN_FORMAT % [leader[V.KEY_NAME], leader[V.KEY_SPECIALTY_WORD]],
			V.ORB_RISEN_DETAIL_FORMAT % leader[V.KEY_HOME_NAME], int(id), V.ORB_SEE))
	return rows

static func _orb_row(kind: String, severity: String, label: String, detail: String, subject: int,
		action: String) -> Dictionary:
	return {"kind": kind, "severity": severity, "blocking": false, "label": label, "detail": detail,
		"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		HudAttentionVocab.ATTENTION_PANEL_SUBJECT: subject, HudAttentionVocab.ATTENTION_ACTION_TEXT: action}

func on_orb_row(kind: String, subject: int) -> void:
	if kind == V.ORB_NEEDED_KIND:
		open_picker(LeaderRules.tribe_key(subject))
	else:
		show_in_tab(subject)
