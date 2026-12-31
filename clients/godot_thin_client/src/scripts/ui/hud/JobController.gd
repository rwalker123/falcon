class_name JobController
extends RefCounted

## **Which job is open, and whether its big view is.** It gathers the facts (`DrawerComposeController`'s
## data functions), hands them to `JobModel`, and answers the presses with calls on
## `DrawerComposeController`. The bottom panel is `LandPanelController`'s; the big view is its own `BigView`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

## The open job's hex should be left in sight on the map.
signal hex_wanted

var view: BigView = null

var _layout: ScreenLayoutController = null
var _selection: HudSelectionState = null
var _dcc: DrawerComposeController = null
var _rung: RungCardController = null
var _bandpanel: BandPanelController = null
var _topbar: FactionReadouts = null
var _panel: LandPanelController = null
var _item_names: Dictionary = {}

## The working's subject key (`x,y:material`), `""` with no job open.
var _subject := ""
var _hex := Vector2i(-1, -1)
## What was picked when the job first stood on its hex; a different pick closes it.
var _picked: Array = []
var _big := false
var _section := ""
var _dragging := false
var _gathered: Dictionary = {}
var _model: Dictionary = {}


## `parts` is every collaborator by name: the HUD builds it once.
func setup(parts: Dictionary) -> void:
	_layout = parts["layout"]
	_selection = parts["selection"]
	_dcc = parts["drawercompose"]
	_rung = parts["rung"]
	_bandpanel = parts["bandpanel"]
	_topbar = parts["topbar"]
	_panel = parts["landpanel"]
	view = BigView.new()
	var hud: CanvasLayer = parts["hud"]
	hud.add_child(view)
	hud.move_child(view, _panel.view.get_index() + 1)
	view.visible = false
	view.action_requested.connect(on_action)
	view.closed.connect(close_big)
	_layout.layout_changed.connect(_place)


func set_item_names(names: Dictionary) -> void:
	_item_names = names


# ---- open and close -----------------------------------------------------------

func is_open() -> bool:
	return _subject != ""


func is_big_open() -> bool:
	return is_open() and _big


func subject_key() -> String:
	return _subject


func model() -> Dictionary:
	return _model


## The job's facts as last read; a harness reads them.
func facts() -> Dictionary:
	return _gathered.get("facts", {})


func open(subject: String) -> void:
	if subject != _subject:
		_subject = subject
		_picked = []
		_big = false
		_section = ""
		_dragging = false
		var at := subject.get_slice(":", 0).split(",")
		_hex = Vector2i(int(at[0]), int(at[1])) if at.size() == 2 else Vector2i(-1, -1)
		hex_wanted.emit()
	_layout.set_big_open(_big)
	_panel.set_card_open(false)
	_panel.refresh()


func close() -> void:
	if _subject == "":
		return
	_subject = ""
	_dcc.deposit_forget()
	_big = false
	_gathered = {}
	_model = {}
	view.visible = false
	_layout.set_big_open(false)
	_panel.request_refresh()


func open_big(section: String = "") -> void:
	if not is_open():
		return
	_big = true
	_section = section
	_layout.set_big_open(true)
	_panel.refresh()
	view.show_section(section)


func close_big() -> void:
	if not _big:
		return
	_big = false
	_layout.set_big_open(false)
	_panel.refresh()


# ---- what the panel and the big view draw -----------------------------------------

## Is the open job still the thing picked? Answers `false` while the selection has not reached its hex.
## Closes the job where the pick has moved off it.
func holds_selection() -> bool:
	if not is_open():
		return false
	var tile := _selection.tile_info()
	var at := Vector2i(int(tile.get("x", -1)), int(tile.get("y", -1)))
	var picked := [at, _selection.subject(), _selection.unit().get("entity", -1),
		_selection.herd().get("id", ""), ArmyTree.occupant_key(_selection.army()),
		_selection.battle().get("id", 0)]
	if at != _hex:
		if not _picked.is_empty():
			close()
		return false
	if _picked.is_empty():
		_picked = picked
		return true
	if picked != _picked:
		close()
		return false
	return true


## `LandPanelModel`'s facts for the open job over the hex's own (`land`), `{}` once it cannot be shown.
func panel_facts(land: Dictionary) -> Dictionary:
	var facts := _dcc.deposit_facts(_subject, _dragging)
	if facts.is_empty():
		close()
		return {}
	_gathered = _gather(facts, land)
	_model = JobModel.deposit(_gathered)
	var out := {
		"kind": "job", "heading": _model["title"], "heading_action": JobModel.action(J.OP_BIG),
		"quiet": _model["quiet"], "names": [], "verbs": _model["verbs"], "columns": _model["columns"],
		"painting": land.get("painting", {}),
	}
	var keys := _step_keys(land)
	if keys.size() > 1:
		var index := keys.find(_subject)
		out["heading_step"] = {
			"prev": JobModel.action(J.OP_STEP, {"key": keys[posmod(index - 1, keys.size())]}),
			"next": JobModel.action(J.OP_STEP, {"key": keys[posmod(index + 1, keys.size())]})}
	_show_big()
	return out


## The workings on the hex, in the order their columns stand.
func _step_keys(land: Dictionary) -> Array:
	var keys: Array = []
	var columns: Array = (land.get("columns", []) as Array).duplicate()
	var order: Array = range(columns.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(columns[a].get("rank", V.RANK_PLAIN))
		var rb := int(columns[b].get("rank", V.RANK_PLAIN))
		return ra < rb if ra != rb else a < b)
	for index: int in order:
		var open_action: Dictionary = (columns[index] as Dictionary).get("name_action", {})
		if String(open_action.get(V.ACTION, "")) != V.ACT_DOOR:
			continue
		var parts := HudDisclosureVocab.parse_door_meta(String(open_action.get("meta", "")))
		if not parts.is_empty() and String(parts[0]) == HudDisclosureVocab.DOOR_KIND_DEPOSIT:
			keys.append(String(parts[1]))
	if not keys.has(_subject):
		keys.append(_subject)
	return keys


func _gather(facts: Dictionary, land: Dictionary) -> Dictionary:
	var band: Dictionary = facts["band"]
	var deposit: Dictionary = facts["deposit"]
	var tile: Vector2i = facts["tile"]
	var material: String = facts["material"]
	var source := _bandpanel.source_strip_row(band, HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "",
		material, deposit)
	var strip := {}
	var crew_words := ""
	if not source.is_empty():
		var row: Dictionary = source["row"]
		strip = WorkStrip.model_from_row(row)
		crew_words = HudWorkVocab.site_crew_words(int(row.get("workers", 0)),
			int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0)), facts["crew_label"])
	var knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}
	var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
	var track: Array = []
	if not (facts["ladder"] as Array).is_empty():
		track = RungLadder.deposit_track(deposit, facts["ladder"], knowledge, labels,
			int((strip.get(WorkStrip.M_ROW, {}) as Dictionary).get("workers", 0)),
			SourceForecast.build_crew_staffed(deposit, SourceForecast.BARE_SOURCE_PREFIX), band)
		if not RungLadder.has_track(track):
			track = []
	var reply: Dictionary = facts["curve_reply"]
	var deal := HudDepositVocab.deal_value(facts["next_entry"], deposit, reply,
		HudDepositVocab.curve_row(reply, facts["staffed_crew"]) if bool(facts["curve_ready"]) else {})
	return {
		"facts": facts, "take": _dcc.deposit_yield(facts), "strip": strip, "crew_words": crew_words,
		"track": track, "deal": deal, "preview": _dcc.deposit_preview_line(facts),
		"bands": _dcc.deposit_bands(tile), "items": _item_names,
		"floor_takes": _dcc.deposit_floor_hovers(facts),
		"ground": land.get("heading", ""), "painting": land.get("painting", {}),
	}


func _show_big() -> void:
	if not is_big_open():
		view.visible = false
		return
	view.visible = true
	view.show_job(_model)
	_place()


func _place() -> void:
	if view == null or not is_big_open():
		if view != null:
			view.visible = false
		return
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())


# ---- presses ---------------------------------------------------------------------

func on_action(action: Dictionary, _source: Control = null) -> void:
	var facts := facts()
	if facts.is_empty():
		return
	match String(action.get(J.OP, "")):
		J.OP_BIG:
			open_big(String(action.get("section", "")))
			return
		J.OP_CLOSE_BIG:
			close_big()
			return
		J.OP_BACK:
			close()
			hex_wanted.emit()
			return
		J.OP_STEP:
			open(String(action["key"]))
			return
		J.OP_FLOOR:
			# A dial that has not moved off the committed row's floor sends nothing while it is held.
			_dragging = not bool(action.get("committed", true))
			var value := float(action.get("value", 0.0))
			if _dragging:
				_dcc.deposit_drag_floor(value)
			else:
				_dcc.deposit_set_floor(facts, value)
		J.OP_PRIORITY:
			_dcc.deposit_set_priority(facts, String(action["level"]))
		J.OP_MAX:
			var wanted := clampi(int(action["value"]) + int(action.get("direction", 0)) * HudConst.WORKER_STEP,
				int(action["floor"]), int(action["upper"]))
			if wanted == int(action["value"]):
				return
			_dcc.deposit_set_max(facts, wanted)
		J.OP_KIT:
			_dcc.deposit_set_kit(facts, String(action["id"]))
		J.OP_KIT_STEP:
			var ids: Array = action["ids"]
			_dcc.deposit_set_kit(facts, String(ids[posmod(int(action["index"]) + int(action["direction"]), ids.size())]))
		J.OP_BAND:
			_dcc.deposit_set_band(int(action["entity"]))
		J.OP_START:
			_dcc.deposit_start(facts)
		J.OP_STOP:
			_dcc.deposit_stop(facts)
		J.OP_RELEASE:
			_dcc.deposit_release(facts)
		J.OP_CLAIM:
			_dcc.deposit_claim(facts, bool(action.get("whole", false)))
		J.OP_ORDER:
			_dcc.deposit_open_order(facts)
			return
		J.OP_BUILD:
			_rung.declare_deposit(facts["band"], facts["deposit"], String(action["verb"]))
		J.OP_CANCEL:
			_rung.cancel_deposit(facts["band"], facts["deposit"])
		_:
			return
	_panel.refresh()
