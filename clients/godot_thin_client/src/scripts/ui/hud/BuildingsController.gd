class_name BuildingsController
extends RefCounted

## **The buildings panel of one hex**: which side, which building and which page. The picked building is
## its own tile job in `JobController`, which hands the job's facts here and composes every press; this
## holds no command of its own.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

var view: BuildingsView = null
var _jobs: JobController = null
var _panel: LandPanelController = null
var _selection: HudSelectionState = null

var _side := J.SIDE_BUILD
var _pick := ""
## The job of the picked entry.
var _subject := ""
var _page := 0
## The picked choice as last listed: a build just sent stays shown until the snapshot has it.
var _sent_entry: Dictionary = {}
var _gathered: Dictionary = {}
var _model: Dictionary = {}


func setup(jobs: JobController, panel: LandPanelController, selection: HudSelectionState) -> void:
	_jobs = jobs
	_panel = panel
	_selection = selection
	view = BuildingsView.new()
	view.visible = false
	view.picked.connect(_on_picked)
	view.side_chosen.connect(_on_side)
	view.paged.connect(_on_page)
	view.pressed.connect(func(action: Dictionary) -> void: _jobs.on_action(action))
	view.job_opened.connect(func() -> void: _jobs.open_full())
	view.closed.connect(func() -> void: _jobs.close())


func open(side_wanted: String) -> void:
	_side = side_wanted
	_pick = ""
	_page = 0
	_sent_entry = {}
	_gathered = {}
	_model = {}
	view.forget()
	_repick()


func side() -> String:
	return _side


func pick() -> String:
	return _pick


func _sides() -> Dictionary:
	var both := BuildingsModel.sides(_panel.hex_buildings(_selection.tile_info()))
	(both[J.SIDE_BUILD] as Array).append_array(_jobs.wild_choices(_subject))
	return both


## Pick the choice `subject` names, where the panel lists it.
func show_subject(subject: String) -> void:
	for entry: Dictionary in _sides()[J.SIDE_BUILD]:
		if String(entry["subject"]) == subject:
			_side = J.SIDE_BUILD
			_go(String(entry["id"]))


## The first of this side, else of the other; with neither there is no panel.
func _repick() -> void:
	var both := _sides()
	if (both[_side] as Array).is_empty():
		_side = J.SIDE_BUILD if _side == J.SIDE_STANDING else J.SIDE_STANDING
		_page = 0
	if (both[_side] as Array).is_empty():
		_jobs.close()
		return
	_go(String((both[_side] as Array)[0]["id"]))


func _go(id: String) -> void:
	_pick = id
	var entry := BuildingsModel.entry_of(_sides()[_side], id)
	_sent_entry = {}
	_subject = String(entry.get("subject", ""))
	if String(entry.get("refused", "")) != "":
		_jobs.host_refused()
	else:
		_jobs.host(_subject)


func _on_picked(id: String) -> void:
	if id != _pick:
		_go(id)


func _on_side(side_wanted: String) -> void:
	if side_wanted == _side:
		return
	_side = side_wanted
	_page = 0
	_pick = ""
	_repick()


func _on_page(page: int) -> void:
	_page = page
	_render()


## The picked job's facts and words, read afresh.
func show_job(gathered: Dictionary, model: Dictionary) -> void:
	_gathered = gathered
	_model = model
	if _pick != "":
		_render()


## The picked building's job has nothing to show any more.
func lost() -> void:
	_pick = ""
	_repick()


func _render() -> void:
	var both := _sides()
	var mine := _jobs.subject_key() == _subject
	if _side == J.SIDE_BUILD:
		var listed := BuildingsModel.entry_of(both[J.SIDE_BUILD], _pick)
		if not listed.is_empty():
			_sent_entry = listed
		elif mine and bool((_gathered.get("facts", {}) as Dictionary).get("sent", false)) \
				and not _sent_entry.is_empty():
			(both[J.SIDE_BUILD] as Array).push_front(_sent_entry)
		elif not BuildingsModel.entry_of(both[J.SIDE_STANDING], _pick).is_empty():
			# What was built belongs to Standing once the snapshot has it.
			_side = J.SIDE_STANDING
			_page = 0
	if BuildingsModel.entry_of(both[_side], _pick).is_empty():
		lost.call_deferred()
		return
	view.show_panel(BuildingsModel.panel(both, _side, _pick, _gathered if mine else {}, _model,
		_panel.land_heading(_selection.tile_info())), _page)
	_page = view.page()


func place(rect: Rect2, fit: Dictionary, room: float, shown: bool) -> void:
	view.visible = shown
	if shown:
		view.place(rect, fit, room)


func leave() -> void:
	view.visible = false
	_pick = ""
	_gathered = {}
	_model = {}
