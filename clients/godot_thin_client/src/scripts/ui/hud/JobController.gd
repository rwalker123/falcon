class_name JobController
extends RefCounted

## **Which job is open, and whether its big view is.** It gathers the facts (`DrawerComposeController`'s
## data functions), hands them to `JobModel`, and answers the presses with calls on
## `DrawerComposeController`. The bottom panel is `LandPanelController`'s; the big view is its own `BigView`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const PLACES = preload("res://src/scripts/ui/hud/hud_places_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
## The presses in the big view of what is picked that open something else.
const LEAVES_ABOUT := [V.ACT_VERB, V.ACT_PARTY_MOVE, V.ACT_ATTACK, V.ACT_BATTLE, V.ACT_PEOPLE, V.ACT_DOOR,
	V.ACT_ROAD, V.ACT_HERD]

## The presses that compose nothing and send nothing.
const LEAVES_COMPOSED := [J.OP_BIG, J.OP_CLOSE_BIG, J.OP_BACK, J.OP_STEP, J.OP_RUNG, J.OP_BUILD_PANEL]

## The open job's hex should be left in sight on the map.
signal hex_wanted
## The open job went.
signal closed

var view: BigView = null
## The party forms, which share the big view's place.
var forms: BandFormController = null

var _layout: ScreenLayoutController = null
var _selection: HudSelectionState = null
var _dcc: DrawerComposeController = null
var _rung: RungCardController = null
var _card: SelectionCardController = null
var _bandpanel: BandPanelController = null
var _orders: BandOrdersController = null
var _supply: SupplyController = null
var _labor: HudBandLaborState = null
var _topbar: FactionReadouts = null
var _panel: LandPanelController = null
var _item_names: Dictionary = {}

## The open job's subject key (`x,y:material` for a working, `herd:<id>` for a herd, `patch:<x>,<y>` for
## a patch, `tile:<x>,<y>:<branch>` for a tile improvement), `""` with none.
var _subject := ""
var _hex := Vector2i(-1, -1)
## What was picked when the job first stood on its hex; a different pick closes it.
var _picked: Array = []
var _big := false
## The big view's idle places are unfolded.
var _all_places := false
var _section := ""
var _dragging := false
## The rung a crop is being picked for, `""` with none.
var _declaring := ""
## A goal pressed and not yet in a snapshot: `{row, value}`, `row` the Stores row it was pressed on.
var _goal_held: Dictionary = {}
## `Run by` (true for the leader) and an order's priority, pressed and not yet answered.
var _run_by_held := HeldPress.new()
var _hands_asked := false
var _priority_held := HeldPress.new()
## A store's goals pressed and not yet in a snapshot (`{good: value}`), the improvement row they were
## pressed on, and the order its full goods list opened in.
var _store_pending: Dictionary = {}
var _store_pressed_on: Dictionary = {}
var _store_order: Array = []
## A first build sent and not yet in a snapshot: `{bands, tribe}`.
var _sent: Dictionary = {}
var _gathered: Dictionary = {}
var _model: Dictionary = {}
var _compose: ComposeState = null
## The buildings panel, which draws a tile job in `view`'s place while it hosts it.
var buildings: BuildingsController = null
## The panels a Work row opens that are no one place's job.
var places: PlacesJobs = null
var _hosted := false
var _hosting_next := false
## Jobs opened so far: each opening is measured afresh.
var _opened := 0
## The hex under the job was picked by a press on the list, not by the player.
var _from_list := false
## The ladder stop stepped to (a key of `RungStops`) and the crop picked for it, `""` for the first.
var _stop := ""
var _crop := J.NO_CROP_CHOSEN
var _wild := WildBuilds.new()


## `parts` is every collaborator by name: the HUD builds it once.
func setup(parts: Dictionary) -> void:
	_layout = parts["layout"]
	_selection = parts["selection"]
	_dcc = parts["drawercompose"]
	_rung = parts["rung"]
	_card = parts["card"]
	_bandpanel = parts["bandpanel"]
	_orders = parts["orders"]
	_supply = parts["supply"]
	_labor = parts["labor"]
	_topbar = parts["topbar"]
	_panel = parts["landpanel"]
	_compose = parts["compose"]
	view = BigView.new()
	view.height_wanted.connect(_on_height)
	var hud: CanvasLayer = parts["hud"]
	hud.add_child(view)
	forms = BandFormController.new()
	forms.setup(hud, _layout, _bandpanel, self, parts["stage"])
	hud.move_child(view, _panel.view.get_index() + 1)
	view.visible = false
	view.action_requested.connect(on_action)
	view.closed.connect(close_big)
	_wild.setup(_dcc, _rung, _topbar, _labor, _selection)
	buildings = BuildingsController.new()
	buildings.setup(self, _panel, _selection)
	hud.add_child(buildings.view)
	hud.move_child(buildings.view, view.get_index() + 1)
	buildings.view.height_wanted.connect(_on_height)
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


func _is_herd() -> bool:
	return _subject.begins_with(J.HERD_SUBJECT)


func _is_patch() -> bool:
	return _subject.begins_with(J.PATCH_SUBJECT)


func _herd_id() -> String:
	return _subject.trim_prefix(J.HERD_SUBJECT)


func _is_tile() -> bool:
	return _subject.begins_with(J.TILE_SUBJECT)


func _is_road() -> bool:
	return _subject.begins_with(J.ROAD_SUBJECT)


func _is_work() -> bool:
	return _subject.begins_with(PLACES.SUBJECT)


# ---- the Work page's panels -----------------------------------------------------

func open_places(band_entity: int, kind_id: String) -> void:
	places.open_places(band_entity, kind_id)


func open_bands(bands: Array[int], kind_id: String, order_kind: String, rule: int) -> void:
	places.open_bands(bands, kind_id, order_kind, rule)


func open_crew(bands: Array[int], key: String) -> void:
	places.open_crew(bands, key)


func open_works(bands: Array[int], list: String) -> void:
	places.open_works(bands, list)


func open_roads(band_entity: int) -> void:
	places.open_roads(band_entity)


func open_offer(band_entity: int, kind_id: String) -> void:
	places.open_offer(band_entity, kind_id)


## The road on `(x, y)`, its hex picked first.
func open_road_at(x: int, y: int) -> void:
	_bandpanel.focus_labor_source(x, y)
	close()
	_dcc.orders.open_road_job(_selection.tile_info(), 0)


## The camp at `at` is picked where nothing is.
func ensure_pick(at: Vector2i) -> void:
	if _selection.tile_info().is_empty():
		_bandpanel.focus_labor_source(at.x, at.y)


## Draw the open job afresh.
func redraw() -> void:
	_panel.refresh()


# ---- the buildings panel --------------------------------------------------------

## `subject` is the job a `Build` was pressed in: what was composed there goes with it into the panel, which
## sends it. Any other way in starts fresh.
func open_buildings(side: String, subject: String = "") -> void:
	if subject == "" or subject != _subject:
		close()
	else:
		view.visible = false
	buildings.open(side, subject)


## What can be built on the hex at `at`, with the choice for `branch` picked where it is offered.
func open_buildings_at(at: Vector2i, branch: String) -> void:
	close()
	# The named hex, whatever was picked before.
	_bandpanel.focus_labor_source(at.x, at.y)
	buildings.open(J.SIDE_BUILD, branch)


## What a row's layout is held against: this opening of the job that is open, `""` for none.
func mark_from_list() -> void:
	_from_list = true


func is_from_list() -> bool:
	return is_open() and _from_list


## The player has seen the hex's own panel, so what opens from it goes back to it.
func forget_from_list() -> void:
	_from_list = false


func held_subject() -> String:
	return "%d:%s" % [_opened, _subject] if is_open() else ""


func is_hosted() -> bool:
	return is_open() and _hosted


## The job `subject` names, drawn by the buildings panel. It is opened as its own row press opens it.
func host(subject: String) -> void:
	_hosting_next = true
	if subject.begins_with(J.TILE_SUBJECT) and subject != _subject:
		# A tile job composes on the band that works it, which its own opening picks.
		_dcc.orders.open_tile_job(_selection.tile_info(), subject.get_slice(":", 2))
	elif subject != _subject or not _hosted:
		# Not `open`: the hex stays what is picked, whatever the job is on.
		if subject != _subject:
			_forget_composed()
		_take(subject)
		var tile := _selection.tile_info()
		_hex = Vector2i(int(tile.get("x", -1)), int(tile.get("y", -1)))
		_layout.set_big_open(_big)
		_panel.close_form()
	_hosting_next = false
	_panel.refresh()


## The wild things' builds on the picked hex (`WildBuilds.choices`).
func wild_choices(keep: String) -> Array:
	return _wild.choices(keep)


## The panel over the hex with no job of its own: what is picked cannot be built here.
func host_refused() -> void:
	var tile := _selection.tile_info()
	_hosting_next = true
	open(J.BUILDINGS_SUBJECT + "%d,%d" % [int(tile.get("x", -1)), int(tile.get("y", -1))])
	_hosting_next = false
	_panel.refresh()


## The hosted job made large on its own, with everything it can set.
func open_full() -> void:
	if not is_hosted():
		return
	_hosted = false
	buildings.leave()
	view.to_top()
	_panel.refresh()


func open_herd(herd_id: String) -> void:
	open(J.HERD_SUBJECT + herd_id)


func _is_kind() -> bool:
	return _subject.begins_with(J.KIND_SUBJECT)


## A band's whole order of `kind`. The panel is drawn only over a picked hex, so with nothing picked the
## band's camp is picked first.
## Every hand the band has on an order's good, the leader's and the player's own.
func hands_on(band_entity: int, kind: String) -> int:
	var facts := _dcc.reads.kind_facts(J.KIND_SUBJECT + "%d:%s" % [band_entity, kind])
	if facts.is_empty():
		return 0
	var sum := 0
	for source: Dictionary in facts["sources"]:
		sum += int((source["row"] as Dictionary).get("workers", 0))
	return sum


func open_kind(band_entity: int, kind: String) -> void:
	var subject := J.KIND_SUBJECT + "%d:%s" % [band_entity, kind]
	var facts := _dcc.reads.kind_facts(subject)
	if facts.is_empty():
		return
	if _selection.tile_info().is_empty():
		var band: Dictionary = facts["band"]
		_bandpanel.focus_labor_source(int(band.get("current_x", -1)), int(band.get("current_y", -1)))
	_forget_composed()
	open(subject)


## `‹ ›` may have composed another of the hex's jobs on the way here.
func _forget_composed() -> void:
	_dcc.orders.herd_forget()
	_dcc.orders.patch_forget()
	_dcc.orders.deposit_forget()


## The job's facts as last read; a harness reads them.
func facts() -> Dictionary:
	return _gathered.get("facts", {})


## The open job was asked for to send hands: its small panel carries the count stepper, where the player sets it.
func show_hands() -> void:
	if _subject == "":
		return
	_hands_asked = true
	redraw()


func open(subject: String) -> void:
	# The same job opened for itself leaves the buildings panel that was showing it.
	if subject != _subject or _hosted != _hosting_next:
		_take(subject)
		# A herd's job stands on the herd's own selection, so a herd not picked yet is picked.
		if _is_herd() and String(_selection.herd().get("id", "")) != _herd_id():
			_card.choose_name("herd", _herd_id())
		# A store's job is asked for from the Work tab, a tribe's page and events too, so its hex is picked.
		var tile := _selection.tile_info()
		if _is_tile() and Vector2i(int(tile.get("x", -1)), int(tile.get("y", -1))) != _hex:
			_bandpanel.focus_labor_source(_hex.x, _hex.y)
		hex_wanted.emit()
	_layout.set_big_open(_big)
	_panel.close_form()


## The picked herd's job, taken up by the panel as it draws the pick. Nothing is sent.
func adopt_herd(herd_id: String) -> void:
	_take(J.HERD_SUBJECT + herd_id)
	# Remember the pick now, so that a pick made before the next pass still closes the job.
	_holds_herd()
	hex_wanted.emit()


## Whether the open job is the picked herd itself, which Esc lets go with the hex.
func is_picked_herd() -> bool:
	return is_open() and _is_herd() and String(_selection.herd().get("id", "")) == _herd_id()


func _take(subject: String) -> void:
	if places != null:
		places.forget_walk()
	_opened += 1
	_subject = subject
	_picked = []
	if _hosted and not _hosting_next:
		buildings.leave()
	_hosted = _hosting_next
	_big = _hosting_next
	_section = ""
	_dragging = false
	_declaring = ""
	_goal_held = {}
	_run_by_held.forget()
	_hands_asked = false
	_priority_held.forget()
	_all_places = false
	_store_pending = {}
	_store_order = []
	_sent = {}
	_stop = ""
	_crop = J.NO_CROP_CHOSEN
	var at := subject.trim_prefix(J.PATCH_SUBJECT).trim_prefix(J.TILE_SUBJECT).trim_prefix(J.ROAD_SUBJECT) \
		.trim_prefix(J.BUILDINGS_SUBJECT) \
		.get_slice(":", 0).split(",")
	_hex = Vector2i(int(at[0]), int(at[1])) if at.size() == 2 else Vector2i(-1, -1)


# ---- the big view of what is picked -------------------------------------------

func is_about() -> bool:
	return _subject == J.ABOUT_SUBJECT


## The panel stays the picked thing's own: only the big view opens, over what is picked. `section` is where it
## opens; asked for again with none, it closes.
func open_about(section: String = "") -> void:
	if is_about():
		if section == "":
			close()
		else:
			view.show_section(section)
		return
	close()
	_subject = J.ABOUT_SUBJECT
	_picked = []
	_big = true
	_section = section
	_layout.set_big_open(true)
	_panel.close_form()
	view.show_section(section)


## Redraws it from the panel's fresh facts; closes it once something else is picked.
func show_about() -> void:
	if not _holds_pick() or _panel.facts().is_empty():
		close()
		return
	_model = JobModelAbout.about(_panel.about_data())
	places.add_about_foot(_model, _panel.about_band())
	_show_big()


## A press in it is the panel's own; one that opens something else closes it first.
func _about_action(action: Dictionary, source: Control) -> void:
	if action.get(V.ACTION, "") == PLACES.ACT_UNASSIGN_ALL:
		places.unassign_all(int(action["band"]))
		return
	if LEAVES_ABOUT.has(action.get(V.ACTION, "")):
		close()
	_panel.on_action(action, source)
	# Another thing on the hex: the view stays, and is that thing's.
	if action.get(V.ACTION, "") == V.ACT_SELECT:
		if is_about():
			_picked = []
			view.to_top()
			_panel.request_refresh()
		else:
			open_about()


func close() -> void:
	if _subject == "":
		return
	_forget_composed()
	_declaring = ""
	_compose.forget_run_by()
	_subject = ""
	_big = false
	if _hosted:
		_hosted = false
		buildings.leave()
	_gathered = {}
	_model = {}
	view.visible = false
	_layout.set_big_open(false)
	_panel.request_refresh()
	if places != null:
		places.unlight()
	closed.emit()


func open_big(section: String = "") -> void:
	if not is_open():
		return
	# An opening that names no section starts at page one, what is set, whatever stood open before.
	if section == "" or not _big:
		view.to_top()
	_big = true
	_section = section
	_layout.set_big_open(true)
	_panel.refresh()
	view.show_section(section)


func close_big() -> void:
	if is_about():
		close()
		return
	if not _big:
		return
	if _hosted:
		close()
		return
	_big = false
	_declaring = ""
	_layout.set_big_open(false)
	_panel.refresh()


# ---- what the panel and the big view draw -----------------------------------------

## Is the open job still the thing picked? Answers `false` while the selection has not reached its hex.
## Closes the job where the pick has moved off it.
func holds_selection() -> bool:
	if not is_open() or is_about():
		return false
	# A job the buildings panel hosts stands on the hex picked, whatever thing it is on.
	if _is_herd() and not _hosted:
		return _holds_herd()
	if _is_kind() or _is_work():
		return _holds_pick()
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


## A herd's job follows its herd from hex to hex: it closes when another thing is picked or the herd is gone.
func _holds_herd() -> bool:
	var picked := [_selection.subject(), _selection.unit().get("entity", -1), _selection.herd().get("id", ""),
		ArmyTree.occupant_key(_selection.army()), _selection.battle().get("id", 0)]
	if String(_selection.herd().get("id", "")) != _herd_id():
		if not _picked.is_empty() or not _selection.herd().is_empty():
			close()
		return false
	if _picked.is_empty():
		_picked = picked
		return true
	if picked != _picked:
		close()
		return false
	return true


## A kind's job stands on no hex of its own: it closes when another thing is picked. A moving thing is
## told by who it is, not where it stands.
func _holds_pick() -> bool:
	var tile := _selection.tile_info()
	if tile.is_empty():
		return false
	var key: Variant = [tile.get("x", -1), tile.get("y", -1)]
	match _selection.subject():
		HudSelectionState.SUBJECT_UNIT:
			key = _selection.unit().get("entity", -1)
		HudSelectionState.SUBJECT_HERD:
			key = _selection.herd().get("id", "")
		HudSelectionState.SUBJECT_ARMY:
			key = ArmyTree.occupant_key(_selection.army())
		HudSelectionState.SUBJECT_BATTLE:
			key = _selection.battle().get("id", 0)
	var picked := [_selection.subject(), key]
	if _picked.is_empty():
		_picked = picked
		return true
	if picked != _picked:
		close()
		return false
	return true


## `LandPanelModel`'s facts for the open job over the hex's own (`land`) and the panel's for what is picked
## (`panel`), `{}` once it cannot be shown.
func panel_facts(land: Dictionary, panel: Dictionary) -> Dictionary:
	if _subject.begins_with(J.BUILDINGS_SUBJECT):
		_show_refused()
		return {}
	if _is_work():
		return _work_panel_facts(land)
	if _is_herd():
		return _herd_panel_facts(land, panel)
	if _is_kind():
		return _kind_panel_facts(land)
	if _is_patch():
		return _patch_panel_facts(land)
	if _is_tile():
		return _tile_panel_facts(land)
	if _is_road():
		return _road_panel_facts(land)
	var facts := _dcc.deposit.deposit_facts(_subject, _dragging)
	if facts.is_empty():
		close()
		return {}
	_gathered = _gather(facts, land)
	_model = JobModel.deposit(_gathered)
	return _job_facts(land, land.get("painting", {}))


func _work_panel_facts(land: Dictionary) -> Dictionary:
	var out := places.land_facts(_subject, land)
	if out.is_empty():
		close()
		return {}
	_gathered = {}
	_model = places.big(_subject)
	if not _model.is_empty():
		_show_big()
	return out


func _herd_panel_facts(land: Dictionary, panel: Dictionary) -> Dictionary:
	var facts := _dcc.hunt.herd_facts(_herd_id(), _dragging)
	if facts.is_empty():
		close()
		return {}
	_gathered = _gather_herd(facts, panel)
	_model = JobModelHunt.herd(_gathered)
	# What the picked herd's own big view said of it, which no part of the job does.
	var said := _panel.herd_about_section(panel)
	if not said.is_empty():
		said[J.SIDE] = 0
		(_model["sections"] as Array).append(said)
	return _job_facts(land, panel.get("painting", {}))


func _patch_panel_facts(land: Dictionary) -> Dictionary:
	var facts := _dcc.forage.patch_facts(_subject, _dragging)
	if facts.is_empty():
		close()
		return {}
	_gathered = _gather_patch(facts, land)
	# A rung now declared, or one that stopped taking a crop, ends the pick. Work already banked on it
	# does not: that is the composed improvement, which a part-built rung carries undeclared.
	if _declaring != "" and (JobModel.in_flight_verb(_gathered["strip"]) == _declaring
			or RungLadder.crop_choices(facts["tile_info"], HudComposeVocab.FORAGE_FORECAST_PREFIX,
				_declaring).is_empty()):
		_declaring = ""
		_gathered["declaring"] = ""
	_model = JobModelGather.patch(_gathered)
	return _job_facts(land, land.get("painting", {}))


func _tile_panel_facts(land: Dictionary) -> Dictionary:
	var facts := _dcc.tile.tile_facts(_subject)
	if facts.is_empty():
		if _hosted:
			buildings.lost.call_deferred()
		else:
			close()
		return {}
	_gathered = _gather_tile(facts, land)
	_model = JobModelStore.store(_gathered)
	return _job_facts(land, _gathered["painting"])


func _gather_tile(facts: Dictionary, land: Dictionary) -> Dictionary:
	var branch := String(facts["branch"])
	facts["working_row"] = _labor.tile_assignment_of(facts["band"], int(facts["x"]), int(facts["y"]), branch)
	var ladder := _rung.tile_ladder()
	var track: Array = []
	if not ladder.is_empty():
		track = _rung.tile_track_rows(facts["band"], facts["tile_info"], branch, int(facts["crew"]))
		if not RungLadder.has_track(track):
			track = []
	var monument := HudTileVocab.catalog_min_belief(HudTileVocab.first_buildable(ladder, branch)) > HudTileVocab.BELIEF_NONE
	var goods: Array = []
	if bool(facts["standing"]):
		var improvement: Dictionary = facts["improvement"]
		# A pressed goal is shown until a snapshot replaces the row it was pressed on.
		if not _store_pending.is_empty() and not is_same(_store_pressed_on, improvement):
			_store_pending = {}
		if bool(facts["is_store"]):
			if _store_order.is_empty() and JobModelStore.lists_every_good(facts):
				_store_order = JobModelStore.opening_order(improvement, _item_names, facts["bench_tools"])
			goods = JobModelStore.goods_rows(facts, _store_order)
	elif not _sent.is_empty():
		# The press is held until the next snapshot; a band's refused one rolls its pending row back.
		var band: Dictionary = facts["band"]
		if is_same(_sent["bands"], _labor.current_player_bands()) and (bool(_sent["tribe"])
				or _labor.has_tile_row(band, int(facts["x"]), int(facts["y"]), branch)):
			facts["sent"] = true
		else:
			_sent = {}
	return {
		"facts": facts, "ladder": ladder, "track": track,
		"rows": JobModelStore.ladder_rows(track, _rung.max_builders_by_rung()),
		"goods": goods, "pending": _store_pending, "names": _item_names, "ground": land.get("heading", ""),
		"painting": HudPaintingVocab.for_store() if bool(facts["standing"]) and not monument \
			and HudStorageVocab.is_granary(facts["improvement"]) else land.get("painting", {}),
	}


func _road_panel_facts(land: Dictionary) -> Dictionary:
	var facts := _dcc.road.road_facts(_subject)
	if facts.is_empty():
		close()
		return {}
	# A press is held until the next snapshot restates the road.
	if not _sent.is_empty() and not is_same(_sent["road"], facts["road"]):
		_sent = {}
	var sent := String(_sent.get("verb", ""))
	facts["stop_sent"] = _sent.has("stop")
	facts["declared"] = bool(facts["declared"]) or sent != ""
	_gathered = {
		"facts": facts, "ground": land.get("heading", ""), "painting": land.get("painting", {}),
		"rows": JobModelRoad.ladder_rows(facts["track"], _rung.max_builders_by_rung(), facts["builders"], sent),
	}
	_model = JobModelRoad.road(_gathered)
	return _job_facts(land, _gathered["painting"])


func _kind_panel_facts(land: Dictionary) -> Dictionary:
	var facts := _dcc.reads.kind_facts(_subject)
	if facts.is_empty():
		close()
		return {}
	_gathered = _gather_kind(facts)
	_model = JobModelKind.kind(_gathered)
	return _job_facts(land, _gathered["painting"])


func _gather_kind(facts: Dictionary) -> Dictionary:
	var band: Dictionary = facts["band"]
	var kind := String(facts["kind"])
	var order: Dictionary = facts["order"]
	if not order.is_empty():
		facts["order"] = order.merged({"priority": _priority_held.shown(
			String(order.get("priority", HudOrdersVocab.PRIORITY_NORMAL)), _labor.current_player_bands())}, true)
	var places: Array = []
	var most: Dictionary = {}
	for source: Dictionary in facts["sources"]:
		var place := _place_of(source["row"], kind, band)
		place["yours"] = source["yours"]
		places.append(place)
		var workers := int((source["row"] as Dictionary).get("workers", 0))
		if most.is_empty() or workers > int((most["row"] as Dictionary).get("workers", 0)):
			most = place
	var row := HudStoresVocab.row_of(band, HudStoresVocab.good_of_order_kind(kind))
	# The held goal is dropped once a snapshot replaces the row it was pressed on.
	if not _goal_held.is_empty() and not is_same(_goal_held["row"], row):
		_goal_held = {}
	var wire := int(row.get("goal_value", 0))
	var shown := wire if wire > 0 else int((facts["order"] as Dictionary).get("target", 0))
	var led_band := HudOrdersVocab.has_leader(band)
	return {
		"facts": facts, "places": places, "all_places": _all_places, "row": row, "has_leader": led_band,
		"goal": {"offers": led_band and not row.is_empty() and _supply != null,
			"value": int(_goal_held.get("value", shown)), "wire": wire},
		"painting": _kind_painting(band, kind, most),
	}


## One row of the order as a place: its name, what it is, how far from `band`'s camp, and the press that
## opens its own job.
func _place_of(row: Dictionary, kind: String, band: Dictionary) -> Dictionary:
	var source := String(row.get("kind", ""))
	var x := int(row.get("target_x", -1))
	var y := int(row.get("target_y", -1))
	var name := ""
	var rung := ""
	var herd: Dictionary = {}
	var model := {"kind": source, "x": x, "y": y, "herd_id": BandOrdersSheets.herd_of(row),
		"material": String(row.get("material", ""))}
	var knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}
	var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
	match source:
		SourceForecast.LABOR_KIND_HUNT:
			herd = _labor.find_world_herd(model["herd_id"])
			name = _dcc.reads.herd_name(model["herd_id"])
			if not herd.is_empty():
				rung = _standing_rung(RungLadder.track(source, herd, HudComposeVocab.BARE_FORECAST_PREFIX,
					"", knowledge, band, labels), herd)
		SourceForecast.LABOR_KIND_FORAGE:
			var patch: Dictionary = _labor.forage_patch_lookup().get(Vector2i(x, y), {})
			name = ""
			if not patch.is_empty():
				# The wire's patch keys, spelled as a tile's, so the place is named as its job is.
				var as_tile := {}
				for key: String in patch:
					as_tile[HudComposeVocab.FORAGE_FORECAST_PREFIX + key] = patch[key]
				name = LandPanelModel.sentence_case(LandPanelController.plant_name(as_tile))
			if name == "":
				name = _orders.ground_name(x, y)
			if name == "":
				name = BandOrdersSheets.source_name(row, _dcc.reads.herd_name)
			if not patch.is_empty():
				rung = _standing_rung(RungLadder.track(source, patch, HudComposeVocab.BARE_FORECAST_PREFIX,
					"", knowledge, band, labels), patch)
		HudConst.LABOR_KIND_EXTRACT:
			var material := String(model["material"])
			name = _orders.ground_name(x, y)
			if name == "":
				name = BandOrdersSheets.material_source_name(row, material, _dcc.reads.herd_name)
			var deposit := _labor.find_deposit(x, y, material)
			if not deposit.is_empty():
				rung = HudDepositVocab.ground_name(_rung.deposit_ladder(), HudDepositVocab.rung_of(deposit))
		_:
			name = BandOrdersSheets.source_name(row, _dcc.reads.herd_name)
			model = {}
	var at := Vector2i(int(herd.get("x", x)), int(herd.get("y", y)))
	var camp := SourceForecast.band_tile(band)
	var away := -1 if at.x < 0 or at.y < 0 else SourceForecast.hex_distance_wrapped(camp.x, camp.y, at.x, at.y,
		_labor.grid_width(), _labor.wrap_horizontal())
	var way := "" if away <= 0 else SourceForecast.compass_bearing(camp.x, camp.y, at.x, at.y,
		_labor.grid_width(), _labor.wrap_horizontal())
	return {"row": row, "name": name, "rung": rung, "away": away, "way": way, "terrain": _orders.terrain_id_at(x, y), "herd": herd,
		"open": {} if model.is_empty() else JobModel.action(J.OP_PLACE, {"model": model})}


static func _standing_rung(track: Array, source: Dictionary) -> String:
	for row: Dictionary in JobModel.ladder_rows(track, source, HudComposeVocab.BARE_FORECAST_PREFIX, {}):
		if bool(row["current"]):
			return String(row["name"])
	return ""


## The place with the most hands, else the band.
func _kind_painting(band: Dictionary, kind: String, most: Dictionary) -> Dictionary:
	var painting := {}
	if not most.is_empty():
		var herd: Dictionary = most["herd"]
		if not herd.is_empty():
			painting = HudPaintingVocab.for_herd(String(herd.get("label", herd.get("species", ""))),
				RungQuotes.is_enclosed(herd))
		else:
			painting = LandPanelModel.land_painting(int(most["terrain"]), false, kind == J.STONE)
	if painting.is_empty():
		painting = HudPaintingVocab.for_band(String(HudFormat.settlement_stage_view(band)["id"]))
	return painting


func _job_facts(land: Dictionary, painting: Dictionary) -> Dictionary:
	_model = JobNotes.say(_model)
	var type := _job_type()
	JobParts.apply(_model, _gathered, type, land, _compose.run_by_leader(_subject), _hands_asked)
	if type != JobParts.TYPE_KIND:
		RungStops.shape(_model, _gathered, type, _wild.catalog(), _stop, _crop, _subject)
	var run_by := JobParts.run_by_of(_model)
	if not run_by.is_empty():
		JobParts.show_run_by(run_by, bool(_run_by_held.shown(run_by["led"], _labor.current_player_bands())),
			_gathered["facts"], type)
	if [JobParts.TYPE_PATCH, JobParts.TYPE_HERD, JobParts.TYPE_DEPOSIT].has(type):
		_model["front"] = JobBigFront.front(_model, _gathered, type)
	else:
		_model["front"] = JobPlaceFront.front(_model, _gathered, type)
	var out := {
		"kind": "job", "heading": _model["title"], "heading_action": JobModel.action(J.OP_BIG),
		"quiet": _model["panel_quiet"], "names": _herd_names(), "verbs": _model["panel_verbs"],
		"columns": _model["columns"],
		"painting": painting, V.LAYOUT: V.LAYOUT_JOB, "parts": _model["parts"],
	}
	var keys := [] if _is_kind() else _step_keys(land)
	var walk := places.walk_step() if places != null else {}
	if not walk.is_empty():
		out["heading_step"] = walk
	elif keys.size() > 1:
		var index := keys.find(_subject)
		out["heading_step"] = {
			"prev": JobModel.action(J.OP_STEP, {"key": keys[posmod(index - 1, keys.size())]}),
			"next": JobModel.action(J.OP_STEP, {"key": keys[posmod(index + 1, keys.size())]})}
	_show_big()
	return out


## The other things on the hex, which a herd's heading keeps so each stays one press away.
func _herd_names() -> Array:
	if not _is_herd():
		return []
	var names: Array = (_gathered.get("panel", {}) as Dictionary).get("names", [])
	return names.map(func(entry: Dictionary) -> Dictionary:
		return entry.merged({"text": _model["title"]}, true) if bool(entry.get("lit", false)) else entry)


func _job_type() -> String:
	if _is_herd():
		return JobParts.TYPE_HERD
	if _is_kind():
		return JobParts.TYPE_KIND
	if _is_patch():
		return JobParts.TYPE_PATCH
	if _is_tile():
		return JobParts.TYPE_STORE
	return JobParts.TYPE_ROAD if _is_road() else JobParts.TYPE_DEPOSIT


## The plants on the hex, its herds, then the workings in the order their columns stand.
func _step_keys(land: Dictionary) -> Array:
	var keys: Array = []
	var tile := _selection.tile_info()
	# Ground that can only be farmed has no plants to step to: `Build` is its one door.
	if _dcc.forage.forage_door_open(tile) and not _panel.farm_only(tile):
		keys.append(_dcc.forage.patch_subject(tile))
	for herd: Dictionary in _selection.roster_herds():
		if _dcc.hunt.herd_compose_available(herd):
			keys.append(J.HERD_SUBJECT + String(herd.get("id", "")))
	var columns: Array = (land.get("columns", []) as Array).duplicate()
	var order: Array = range(columns.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(columns[a].get("rank", V.RANK_PLAIN))
		var rb := int(columns[b].get("rank", V.RANK_PLAIN))
		return ra < rb if ra != rb else a < b)
	for index: int in order:
		var open_action: Dictionary = (columns[index] as Dictionary).get("name_action", {})
		if String(open_action.get(V.ACTION, "")) == V.ACT_ROAD:
			keys.append(_dcc.road.road_subject(int(tile.get("x", -1)), int(tile.get("y", -1)), int(open_action["index"])))
			continue
		if String(open_action.get(V.ACTION, "")) != V.ACT_DOOR:
			continue
		var parts := HudDisclosureVocab.parse_door_meta(String(open_action.get("meta", "")))
		if parts.is_empty():
			continue
		if String(parts[0]) == HudDisclosureVocab.DOOR_KIND_DEPOSIT:
			keys.append(String(parts[1]))
		elif String(parts[0]) == HudDisclosureVocab.DOOR_KIND_TILE:
			keys.append(_dcc.tile.tile_job_subject(int(tile.get("x", -1)), int(tile.get("y", -1)), String(parts[1])))
	if not keys.has(_subject):
		keys.append(_subject)
	return keys


## The crew a working's ladder is read for. A build ordered on the panel sends the crew out first, so
## nobody there yet refuses nothing.
func _cutters(strip: Dictionary) -> int:
	var staffed := int((strip.get(WorkStrip.M_ROW, {}) as Dictionary).get("workers", 0))
	return HudTileVocab.CREW_DEFAULT if _hosted and staffed <= 0 else staffed


func _gather(facts: Dictionary, land: Dictionary) -> Dictionary:
	var band: Dictionary = facts["band"]
	var deposit: Dictionary = facts["deposit"]
	var tile: Vector2i = facts["tile"]
	var material: String = facts["material"]
	var source := _bandpanel.source_strip_row(band, HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "",
		material, deposit)
	var strip := {}
	var crew_clauses: Array[String] = []
	if not source.is_empty():
		var row: Dictionary = source["row"]
		strip = WorkStrip.model_from_row(row)
		crew_clauses = HudWorkVocab.site_crew_clauses(int(row.get("workers", 0)),
			int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0)), facts["crew_label"])
	var knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}
	var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
	var track: Array = []
	if not (facts["ladder"] as Array).is_empty():
		track = RungLadder.deposit_track(deposit, facts["ladder"], knowledge, labels,
			# A build ordered on the panel sends the crew out first, so nobody there yet refuses nothing.
			_cutters(strip),
			SourceForecast.build_crew_staffed(deposit, SourceForecast.BARE_SOURCE_PREFIX), band)
		if not RungLadder.has_track(track):
			track = []
	var reply: Dictionary = facts["curve_reply"]
	var deal := HudDepositVocab.deal_value(facts["next_entry"], deposit, reply,
		HudDepositVocab.curve_row(reply, facts["staffed_crew"]) if bool(facts["curve_ready"]) else {})
	return _with_reason({
		"facts": facts, "take": _dcc.deposit.deposit_yield(facts), "strip": strip, "crew_words": HudWorkVocab.CREW_BAR_CLAUSE_SEPARATOR.join(crew_clauses),
		"crew_clauses": crew_clauses,
		"track": track, "deal": deal, "preview": _dcc.reads.staffing_line(facts),
		"bands": _dcc.deposit.deposit_bands(tile), "items": _item_names,
		"floor_takes": _dcc.deposit.deposit_floor_hovers(facts),
		"ground": land.get("heading", ""), "painting": land.get("painting", {}),
	})


## A job not yet worked that nobody would go to says why (`JobReason`), in place of the staffing line and
## the gear line, so there is one reason and it is true.
func _with_reason(gathered: Dictionary) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var view: Dictionary = facts.get("preview_view", {})
	if bool(facts.get("is_working", false)) \
			or bool(facts.get("needs_hunt", false)) or bool(facts.get("row_is_chiefs", false)) \
			or (facts.has("take_tile") and JobModelGather.is_new_farm(facts)):
		return gathered
	# The reason's room stands on every job not yet worked, so a press that brings one moves nothing.
	gathered["reason_room"] = true
	if String(view.get("state", "")) != ForecastQuery.STATE_READY or int(facts.get("staffed_crew", 0)) > 0:
		return gathered
	gathered["reason"] = JobReason.of(gathered, int((view.get("answer", {}) as Dictionary).get("idle_before", 0)))
	gathered["preview"] = {}
	if facts.has("gear_short"):
		facts["gear_short"] = ""
	return gathered


func _gather_herd(facts: Dictionary, panel: Dictionary) -> Dictionary:
	var band: Dictionary = facts["band"]
	var herd: Dictionary = facts["herd"]
	var tile: Vector2i = facts["tile"]
	var source := _bandpanel.source_strip_row(band, SourceForecast.LABOR_KIND_HUNT, tile.x, tile.y,
		facts["herd_id"], "", herd)
	var strip := {}
	var crew_clauses: Array[String] = []
	var ring := {}
	var row: Dictionary = source.get("row", {})
	if not source.is_empty():
		if bool(row.get("need_row", false)):
			row["need_from"] = _bandpanel.muster_from_line(band)
		strip = WorkStrip.model_from_row(row)
		crew_clauses = HudWorkVocab.site_crew_clauses(int(row.get("workers", 0)),
			int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0)), facts["crew_label"])
		var extending := bool(row.get("ring_in_flight", false))
		if extending or bool(row.get("ring_offered", false)):
			ring = RungLadder.ring_row(herd, HudComposeVocab.BARE_FORECAST_PREFIX, band)
			ring["tooltip"] = String(strip.get(WorkStrip.M_RUNG_TIP, ""))
			if extending:
				ring["progress"] = float(row.get("ring_progress", 0.0))
	var knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}
	var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
	return _with_reason({
		"facts": facts, "take": _dcc.hunt.herd_yield(facts), "strip": strip, "crew_words": HudWorkVocab.CREW_BAR_CLAUSE_SEPARATOR.join(crew_clauses),
		"crew_clauses": crew_clauses,
		"track": RungLadder.track(SourceForecast.LABOR_KIND_HUNT, herd, HudComposeVocab.BARE_FORECAST_PREFIX,
			String(row.get("improvement", "")), knowledge, band, labels),
		"ring": ring, "builders": _rung.max_builders_by_rung(), "preview": _dcc.reads.staffing_line(facts),
		"care": _panel.herd_care_lines(herd), "bands": _dcc.deposit.deposit_bands(tile), "items": _item_names,
		"floor_takes": _dcc.hunt.herd_floor_hovers(facts), "dragging": _dragging, "panel": panel, "painting": panel.get("painting", {}),
	})


func _gather_patch(facts: Dictionary, land: Dictionary) -> Dictionary:
	var band: Dictionary = facts["band"]
	var tile_info: Dictionary = facts["tile_info"]
	var x: int = facts["x"]
	var y: int = facts["y"]
	var source := _bandpanel.source_strip_row(band, SourceForecast.LABOR_KIND_FORAGE, x, y, "", "", tile_info)
	var row: Dictionary = source.get("row", {})
	var strip := {}
	var crew_clauses: Array[String] = []
	if not source.is_empty():
		strip = WorkStrip.model_from_row(row)
		crew_clauses = HudWorkVocab.site_crew_clauses(int(row.get("workers", 0)),
			int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0)), facts["crew_label"])
	var knowledge: Dictionary = _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}
	var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
	var column := {}
	for candidate: Dictionary in land.get("columns", []):
		if String(candidate.get("id", "")) == J.LAND_FORAGE:
			column = candidate
	return _with_reason({
		"facts": facts, "take": _dcc.forage.patch_yield(facts), "strip": strip, "crew_words": HudWorkVocab.CREW_BAR_CLAUSE_SEPARATOR.join(crew_clauses),
		"crew_clauses": crew_clauses,
		"track": RungLadder.track(SourceForecast.LABOR_KIND_FORAGE, tile_info,
			HudComposeVocab.FORAGE_FORECAST_PREFIX, String(row.get("improvement", "")), knowledge, band, labels),
		"builders": _rung.max_builders_by_rung(), "preview": _dcc.reads.staffing_line(facts),
		"bands": _dcc.deposit.deposit_bands(Vector2i(x, y)), "items": _item_names,
		"floor_takes": _dcc.forage.patch_floor_hovers(facts), "dragging": _dragging,
		"name": column.get("name", land.get("heading", "")), "ground": land.get("heading", ""),
		"column": column, "declaring": _declaring, "painting": land.get("painting", {}),
	})


func _show_refused() -> void:
	_gathered = {}
	_model = {}
	view.visible = false
	buildings.show_job({}, {})
	_place()


func _show_big() -> void:
	if not is_big_open():
		view.visible = false
		return
	if _hosted:
		view.visible = false
		buildings.show_job(_gathered, _model)
		_place()
		return
	view.visible = true
	# The people's own pages are not a job: nothing on them is set, and each is measured as it comes.
	if not is_about():
		_model[V.HELD_KEY] = [held_subject(), JobRow.state_of(_model.get("parts", []))]
	_model["awaited"] = (_model.get("parts", []) as Array).any(func(part: Dictionary) -> bool:
		return bool(part.get("awaited", false)))
	view.show_job(_model)
	_place()


func _place() -> void:
	if view != null and is_hosted():
		view.visible = false
		buildings.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit(), _layout.big_room().size.y,
			_layout.big_open())
		return
	if view == null or not is_big_open():
		if view != null:
			view.visible = false
		return
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit(), _layout.big_room().size.y)


func _on_height(height: float) -> void:
	if (view.visible or (is_hosted() and buildings.view.visible)) and is_big_open():
		_layout.set_big_height(height)


# ---- presses ---------------------------------------------------------------------

## The facts a press is composed on: a job that composes settings is redrawn first, so nothing changed
## since the last draw is sent back over. A held dial is left as it is.
func _pressed_facts(action: Dictionary) -> Dictionary:
	var op := String(action.get(J.OP, ""))
	var composes := not (_is_kind() or _is_tile() or _is_road())
	if composes and not facts().is_empty() and not LEAVES_COMPOSED.has(op):
		_dragging = op == J.OP_FLOOR and not bool(action.get("committed", true))
		if not _dragging:
			_panel.refresh()
	return facts()


## A Max press's starting figure: a step is taken from the Max the job holds now.
static func _max_of(action: Dictionary, facts: Dictionary) -> int:
	return int(facts["max"]) if action.has("direction") else int(action["value"])


## The kit a step starts from: the one the job holds now, where the drawn list has it.
static func _kit_stepped(action: Dictionary, facts: Dictionary) -> String:
	var ids: Array = action["ids"]
	var index := ids.find(String(facts["kit_id"]))
	if index < 0:
		index = int(action["index"])
	return String(ids[posmod(index + int(action["direction"]), ids.size())])


## The presses whose answer is only the server's are shown at once.
func _hold_press(action: Dictionary) -> void:
	match String(action.get(J.OP, "")):
		J.OP_RELEASE:
			_run_by_held.hold(false, _labor.current_player_bands())
		J.OP_CLAIM:
			_run_by_held.hold(true, _labor.current_player_bands())
		J.OP_PRIORITY when _is_kind():
			_priority_held.hold(String(action["level"]), _labor.current_player_bands())


func on_action(action: Dictionary, _source: Control = null) -> void:
	if is_about() and action.get(V.ACTION, "") != V.ACT_JOB:
		_about_action(action, _source)
		return
	if _is_work() or String(action.get(J.OP, "")) == PLACES.OP_WALK:
		places.act(action)
		return
	var facts := _pressed_facts(action)
	if facts.is_empty():
		return
	_hold_press(action)
	# The crew goes only with the press that orders the build.
	if [J.OP_BUILD, J.OP_EXTEND, J.OP_CROP_DECLARE].has(action.get(J.OP, "")) and not _only_asks(facts, action):
		facts = _work_first(facts, action)
	match String(action.get(J.OP, "")):
		J.OP_BUILDER:
			places.show_band(int(action["band_id"]))
			return
		J.OP_BENCH:
			places.open_bench(facts.get("band", {}))
			return
		J.OP_BIG:
			open_big(String(action.get("section", "")))
			return
		J.OP_CLOSE_BIG:
			close_big()
			return
		J.OP_BACK:
			var from_herd := is_picked_herd()
			close()
			# A picked herd would open again: back is to its ground.
			if from_herd:
				_card.choose_name("land", null)
			hex_wanted.emit()
			return
		J.OP_STEP:
			open(String(action["key"]))
			return
		J.OP_RUN_BY:
			_compose.set_run_by_leader(_subject, bool(action["leader"]))
			_panel.refresh()
			return
		J.OP_RUNG:
			_stop = String(action["key"])
			_panel.refresh()
			return
		J.OP_BUILD_PANEL:
			open_buildings(J.SIDE_BUILD, String(action["subject"]))
			return
		J.OP_CROP when _hosted:
			_crop = String(action["species"])
			_panel.refresh()
			return
		_ when _is_kind():
			_kind_action(action, facts)
			return
		_ when _is_herd():
			_herd_action(action, facts)
			return
		_ when _is_patch():
			_patch_action(action, facts)
			return
		_ when _is_tile():
			_tile_action(action, facts)
			return
		_ when _is_road():
			_road_action(action, facts)
			return
		J.OP_FLOOR:
			# A dial that has not moved off the committed row's floor sends nothing while it is held.
			_dragging = not bool(action.get("committed", true))
			var value := float(action.get("value", 0.0))
			if _dragging:
				_dcc.orders.deposit_drag_floor(value)
			else:
				_dcc.orders.deposit_set_floor(facts, value)
		J.OP_PRIORITY:
			_dcc.orders.deposit_set_priority(facts, String(action["level"]))
		J.OP_MAX:
			var held := _max_of(action, facts)
			var wanted := clampi(held + int(action.get("direction", 0)) * HudConst.WORKER_STEP,
				int(action["floor"]), int(action["upper"]))
			if wanted == held:
				return
			_dcc.orders.deposit_set_max(facts, wanted)
		J.OP_KIT:
			_dcc.orders.deposit_set_kit(facts, String(action["id"]))
		J.OP_KIT_STEP:
			_dcc.orders.deposit_set_kit(facts, _kit_stepped(action, facts))
		J.OP_BAND:
			_dcc.orders.deposit_set_band(int(action["entity"]))
		J.OP_START:
			_dcc.orders.deposit_start(facts)
		J.OP_STOP:
			_dcc.orders.deposit_stop(facts)
		J.OP_RELEASE:
			_dcc.orders.deposit_release(facts)
		J.OP_CLAIM:
			_dcc.orders.deposit_claim(facts, bool(action.get("whole", false)))
		J.OP_ORDER:
			_dcc.orders.deposit_open_order(facts)
			return
		J.OP_BUILD:
			_rung.declare_deposit(facts["band"], facts["deposit"], String(action["verb"]))
		J.OP_CANCEL:
			_rung.cancel_deposit(facts["band"], facts["deposit"])
		_:
			return
	_panel.refresh()


## A patch's build that commits a plant only opens its crop list.
func _only_asks(facts: Dictionary, action: Dictionary) -> bool:
	return _is_patch() and String(action.get(J.OP, "")) == J.OP_BUILD and not RungLadder.crop_choices(
		facts["tile_info"], HudComposeVocab.FORAGE_FORECAST_PREFIX, String(action["verb"])).is_empty()


## A build is refused on a source nobody works, so the crew is sent first, as `Start` sends it.
func _work_first(facts: Dictionary, action: Dictionary) -> Dictionary:
	if bool(facts.get("is_working", true)):
		return facts
	if _is_patch():
		if action.has("species") and String(action["species"]) != RungLadder.CROP_SIM_PICKS:
			_dcc.orders.patch_set_crop(facts, String(action["species"]))
		_dcc.orders.patch_start(self.facts())
	elif _is_herd():
		_dcc.orders.herd_start(facts)
	elif not (_is_tile() or _is_road() or _is_kind()):
		_dcc.orders.deposit_start(facts)
	else:
		return facts
	_panel.refresh()
	return self.facts()


func _kind_action(action: Dictionary, facts: Dictionary) -> void:
	var band: Dictionary = facts["band"]
	var kind := String(facts["kind"])
	var order: Dictionary = facts["order"]
	match String(action.get(J.OP, "")):
		J.OP_PRIORITY:
			_orders.send_set(band, kind, int(order.get("target", 0)), String(action["level"]))
		J.OP_RELEASE:
			_orders.send_release(band, kind)
		J.OP_CLAIM:
			_orders.send_claim(band, kind)
		J.OP_GOAL:
			var row: Dictionary = _gathered["row"]
			var shown := int(action["value"])
			var value := HudStoresVocab.stepped_goal(row, shown, int(action["direction"]))
			if value == shown:
				return
			_goal_held = {"row": row, "value": value}
			_supply.send_goal(band, HudStoresVocab.good_of_order_kind(kind), value)
		J.OP_ALL_PLACES:
			_all_places = bool(action["value"])
		J.OP_PLACE:
			close()
			_bandpanel.open_source(action["model"])
			return
		J.OP_SHOW:
			close()
			_bandpanel.show_source_on_map(HudConst.LABOR_KIND_EXTRACT, int(order.get("site_x", -1)),
				int(order.get("site_y", -1)), "")
			return
		_:
			return
	_panel.refresh()


func _herd_action(action: Dictionary, facts: Dictionary) -> void:
	var band: Dictionary = facts["band"]
	var row: Dictionary = (_gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
	match String(action.get(J.OP, "")):
		J.OP_FLOOR:
			# A dial that has not moved off the committed row's floor sends nothing while it is held.
			_dragging = not bool(action.get("committed", true))
			var value := float(action.get("value", 0.0))
			if _dragging:
				_dcc.orders.herd_drag_floor(value)
			else:
				_dcc.orders.herd_set_floor(facts, value)
		J.OP_PRIORITY:
			_dcc.orders.herd_set_priority(facts, String(action["level"]))
		J.OP_MAX:
			var held := _max_of(action, facts)
			var wanted := clampi(held + int(action.get("direction", 0)) * HudConst.WORKER_STEP,
				int(action["floor"]), int(action["upper"]))
			if wanted == held:
				return
			_dcc.orders.herd_set_max(facts, wanted)
		J.OP_KIT:
			_dcc.orders.herd_set_kit(facts, String(action["id"]))
		J.OP_KIT_STEP:
			_dcc.orders.herd_set_kit(facts, _kit_stepped(action, facts))
		J.OP_BAND:
			_dcc.orders.herd_set_band(int(action["entity"]))
		J.OP_MOVE_CAMP:
			_dcc.orders.herd_set_move_camp(facts, bool(action["on"]))
		J.OP_LEAVE_KILL:
			_dcc.orders.herd_set_leave_kill(facts, bool(action["on"]))
		J.OP_START:
			_dcc.orders.herd_start(facts)
		J.OP_STOP:
			_dcc.orders.herd_stop(facts)
		J.OP_RELEASE:
			_dcc.orders.herd_release(facts)
		J.OP_CLAIM:
			_dcc.orders.herd_claim(facts)
		J.OP_ORDER:
			_dcc.orders.herd_open_order(facts)
			return
		J.OP_BUILD:
			_rung.declare_source(band, row, String(action["verb"]))
		J.OP_CANCEL:
			_rung.emit_unqueue(band, row)
		J.OP_EXTEND:
			_rung.extend_pen(band, facts["herd"])
		_:
			return
	_panel.refresh()


func _patch_action(action: Dictionary, facts: Dictionary) -> void:
	var band: Dictionary = facts["band"]
	var row: Dictionary = (_gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
	match String(action.get(J.OP, "")):
		J.OP_FLOOR:
			# A dial that has not moved off the committed row's floor sends nothing while it is held.
			_dragging = not bool(action.get("committed", true))
			var value := float(action.get("value", 0.0))
			if _dragging:
				_dcc.orders.patch_drag_floor(value)
			else:
				_dcc.orders.patch_set_floor(facts, value)
		J.OP_PRIORITY:
			_dcc.orders.patch_set_priority(facts, String(action["level"]))
		J.OP_MAX:
			var held := _max_of(action, facts)
			var wanted := clampi(held + int(action.get("direction", 0)) * HudConst.WORKER_STEP,
				int(action["floor"]), int(action["upper"]))
			if wanted == held:
				return
			_dcc.orders.patch_set_max(facts, wanted)
		J.OP_KIT:
			_dcc.orders.patch_set_kit(facts, String(action["id"]))
		J.OP_KIT_STEP:
			_dcc.orders.patch_set_kit(facts, _kit_stepped(action, facts))
		J.OP_BAND:
			_dcc.orders.patch_set_band(int(action["entity"]))
		J.OP_TAKE:
			_dcc.orders.patch_toggle_take(facts, String(action["species"]))
		J.OP_CROP:
			_dcc.orders.patch_set_crop(facts, String(action["species"]))
		J.OP_FARM:
			# Off the gathering sites the crew's own order names the crop and places the farm.
			_dcc.orders.patch_set_crop(facts, String(action["species"]))
			_panel.refresh()
			_dcc.orders.patch_start(self.facts())
		J.OP_CROP_DECLARE:
			var species := String(action["species"])
			_declaring = ""
			_dcc.orders.patch_note_declared(String(action["verb"]), species)
			_rung.declare_crop(band, row, String(action["verb"]), species)
		J.OP_START:
			_dcc.orders.patch_start(facts)
		J.OP_STOP:
			_dcc.orders.patch_stop(facts)
		J.OP_RELEASE:
			_dcc.orders.patch_release(facts)
		J.OP_CLAIM:
			_dcc.orders.patch_claim(facts)
		J.OP_ORDER:
			_dcc.orders.patch_open_order(facts)
			return
		J.OP_BUILD:
			var verb := String(action["verb"])
			# A rung that commits a crop asks which first.
			if _only_asks(facts, action):
				_declaring = verb
				open_big(J.SECTION_CROP)
				return
			_rung.declare_source(band, row, verb)
		J.OP_CANCEL:
			_rung.emit_unqueue(band, row)
		_:
			return
	_panel.refresh()


func _tile_action(action: Dictionary, facts: Dictionary) -> void:
	var branch := String(facts["branch"])
	var x: int = facts["x"]
	var y: int = facts["y"]
	match String(action.get(J.OP, "")):
		J.OP_FETCH:
			_dcc.orders.tile_fetch(facts)
			return
		J.OP_STOP:
			_dcc.orders.tile_stop(facts)
		J.OP_KEEP_UP:
			_dcc.orders.tile_keep_up(facts)
		J.OP_FIRST_BUILD:
			var sent := {"bands": _labor.current_player_bands(), "tribe": not (facts["tribe"] as Dictionary).is_empty()}
			if _dcc.orders.tile_first_build(facts):
				_sent = sent
		J.OP_BUILD when not bool(facts["standing"]) and String(action["verb"]) == String(facts["verb"]):
			# The first rung on bare ground is the heading's `Build`, crew line and all.
			_tile_action(JobModel.action(J.OP_FIRST_BUILD), facts)
			return
		J.OP_BUILD:
			var verb := String(action["verb"])
			# The rung being raised is only followed: the sim refuses a rung already stood at or above.
			if verb != RungLadder.tile_building_verb(_gathered["track"]):
				_rung.declare_tile(facts["band"], x, y, verb, branch, facts["tribe"])
		J.OP_CANCEL:
			_rung.cancel_tile(facts["band"], x, y, branch, facts["tribe"])
		J.OP_BAND:
			_dcc.orders.tile_set_band(facts, int(action["entity"]))
		J.OP_TRIBE:
			_dcc.orders.tile_set_tribe(facts, int(action["tribe_id"]))
		J.OP_STORE_GOAL:
			_send_store_goal(action, facts)
		_:
			return
	_panel.refresh()


func _road_action(action: Dictionary, facts: Dictionary) -> void:
	match String(action.get(J.OP, "")):
		J.OP_BUILD:
			var verb := String(action["verb"])
			if verb != String(_sent.get("verb", "")) and _dcc.orders.road_build(facts, verb):
				_sent["road"] = facts["road"]
				_sent["verb"] = verb
		J.OP_STOP:
			_dcc.orders.road_stop(facts)
			_sent["road"] = facts["road"]
			_sent["stop"] = true
		J.OP_CANCEL:
			places.stop_road(facts["keeper"], facts["tile_info"])
		J.OP_BAND:
			_dcc.orders.road_set_band(int(action["entity"]))
		J.OP_TRIBE:
			_dcc.orders.road_set_tribe(int(action["tribe_id"]))
		_:
			return
	_panel.refresh()


func _send_store_goal(action: Dictionary, facts: Dictionary) -> void:
	var good := String(action["good"])
	var clear := bool(action.get("clear", false))
	var value := 0
	if not clear:
		value = JobModelStore.stepped_goal(int(action["goal"]), int(action["held"]), int(action["direction"]))
	_store_pressed_on = facts["improvement"]
	_store_pending[good] = HudStoresVocab.GOAL_UNSET if clear else value
	_supply.send_store_goal(int(facts["x"]), int(facts["y"]), String(facts["branch"]), good, value, clear,
		String(facts["name"]))
