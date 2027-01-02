class_name BandFormController
extends RefCounted

## **Opens, draws and presses the three party forms** in the big view: reads `BandPanelController`'s form
## state, has the form's own model make it, hands that to `BandFormView` and passes each press back.

var view: BandFormView = null

var _layout: ScreenLayoutController = null
var _bandpanel: BandPanelController = null
var _jobs: JobController = null
var _stage: StageController = null
## The stage stepped aside for the open form, and is owed its place back.
var _stage_aside := false
var _open := false
var _height := 0.0
## The room the form was last laid out in.
var _drawn_room := Vector2.ZERO


func setup(hud: CanvasLayer, layout: ScreenLayoutController, bandpanel: BandPanelController,
		jobs: JobController, stage: StageController) -> void:
	_stage = stage
	_layout = layout
	_bandpanel = bandpanel
	_jobs = jobs
	view = BandFormView.new()
	view.field_maker = bandpanel.build_cargo_field
	hud.add_child(view)
	view.acted.connect(_on_acted)
	view.closed.connect(bandpanel.close_verb_form)
	view.height_wanted.connect(_on_height)
	bandpanel.form_changed.connect(refresh)
	layout.layout_changed.connect(_on_layout)


func is_open() -> bool:
	return _open


## Redraw the open form from the live state, or take it down.
func refresh() -> void:
	var mission := _bandpanel.form_mission()
	if mission == "":
		_shut()
		return
	if not _open:
		_jobs.close()
		_stage_aside = _stage.showing_id() != "" and not _stage.is_suspended()
		if _stage_aside:
			_stage.set_suspended(true)
		_open = true
		_height = 0.0
		_layout.set_big_open(true)
		_layout.set_big_height(0.0)
	_draw()


func _shut() -> void:
	if not _open:
		return
	_open = false
	if _stage_aside:
		_stage_aside = false
		# Shut for the map pick, the stage stays aside: targeting brings it back when the pick ends.
		if not _bandpanel.map_has_the_screen():
			_stage.set_suspended(false)
	_bandpanel.begin_form_rebuild()
	view.shut()
	_bandpanel.end_form_rebuild()
	_layout.set_big_height(0.0)
	# A job that took the big view keeps it.
	if not _jobs.is_big_open():
		_layout.set_big_open(false)


## The room the form may take: the big view's column, at its full height.
func _room() -> Rect2:
	return _layout.big_room()


func _draw() -> void:
	var room := _room()
	if not room.has_area():
		# No room (the map view is up): the form is still hidden or moved.
		_place()
		return
	var state := _bandpanel.form_state()
	var model: Dictionary
	match _bandpanel.form_mission():
		HudComposeVocab.COMPOSE_MISSION_SCOUT:
			model = ScoutFormModel.build(state)
		HudComposeVocab.COMPOSE_MISSION_TRADE:
			model = TradeFormModel.build(state)
		_:
			model = SplitFormModel.build(state)
	_drawn_room = room.size
	_bandpanel.begin_form_rebuild()
	view.show_model(model, room.size, _tallest(state))
	_bandpanel.end_form_rebuild()
	_place()


## The form's fuller choices, which it opens tall enough for: a scouting party that gives goods shows
## their list, and a trade that proposes shows what it asks for.
func _tallest(state: Dictionary) -> Array:
	match _bandpanel.form_mission():
		HudComposeVocab.COMPOSE_MISSION_SCOUT:
			return [ScoutFormModel.build(_bandpanel.form_state_if(HudDealingsVocab.STRANGERS_GIVE, ""))]
		HudComposeVocab.COMPOSE_MISSION_TRADE:
			if bool(state.get("knows_any", false)) and String(state.get("propose_reason", "")) == "":
				return [TradeFormModel.build(_bandpanel.form_state_if("", HudDealingsVocab.TRADE_MODE_PROPOSE))]
	return []


## The window, the dock or the interface scale moved: drawn again where the room changed, else only moved.
func _on_layout() -> void:
	if _open and _room().size != _drawn_room:
		_draw()
	else:
		_place()


func _on_height(height: float) -> void:
	_height = height
	_layout.set_big_height(height)


func _place() -> void:
	if not _open:
		return
	var rect := _layout.rect(ScreenLayout.BIG)
	view.visible = _layout.big_open()
	view.position = rect.position
	view.size = rect.size


func _on_acted(op: String, arg: Variant) -> void:
	match op:
		"workers":
			_bandpanel.form_step_workers(int(arg))
		"kit":
			_bandpanel.form_step_kit(int(arg))
		"strangers":
			_bandpanel.form_set_strangers(String(arg))
		"mode":
			_bandpanel.form_set_mode(String(arg))
		"cargo":
			_bandpanel.form_step_cargo(String(arg[0]), float(arg[1]))
		"all":
			_bandpanel.form_max_cargo(String(arg))
		"grades":
			_bandpanel.form_toggle_grades(String(arg))
		"ask":
			_bandpanel.form_step_ask(String(arg[0]), int(arg[1]))
		"choose":
			_bandpanel.form_choose_destination()
		"go":
			_bandpanel.form_go()
