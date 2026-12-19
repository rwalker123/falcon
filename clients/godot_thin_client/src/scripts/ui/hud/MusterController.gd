class_name MusterController
extends RefCounted

## **THE MUSTER POINTS CLUSTER** (`docs/plan_battles.md`, "Muster points"): the points the snapshot carries
## (`muster_points`) and the turns each unit takes to reach each (`muster_walks`), the point the send bar's picker has chosen,
## and the state of the manager list (open, a rename in progress, a new point waiting for its name). `OrderOfBattleController`
## holds one as `_muster`, forwards the snapshot sections and the pick hooks, and re-renders on `changed`; the commands leave on
## `command_requested` (the controller stamps the faction and relays them) and the map's outline model on `map_changed`, which
## `HudLayer` relays so `Main` can hand it to `MapView`.
##
## **THE PICKER IS PRESELECTED, NEVER STICKY.** A send mode (attack, March on...) calls `preselect_default` when it opens: the
## starred point, else None. Choosing a point changes no tick. **THE ORDER CARRIES THE HEX** (`payload_for`), never the point's
## id, so renaming or deleting a point later changes no order already given.

## Something the view shows changed: re-render.
signal changed
## One `HudMusterVocab.VERB_*` command, without its faction.
signal command_requested(payload: Dictionary)
## The map's outline model, `{points, visible}`, whenever it differs from the last one sent.
signal map_changed(model: Dictionary)

const NO_TILE := Vector2i(-1, -1)

var _points: Array = []
var _walks: Array = []
var _gathering: bool = false
var _view_open: bool = false
var _choice: int = HudMusterVocab.NO_POINT
var _manager_open: bool = false
var _editing: int = HudMusterVocab.NO_POINT
var _draft: String = ""
## `{tile, name}` once a hex has been picked for a new point and its name is being typed, else `{}`.
var _adding: Dictionary = {}
## The hex of a point just sent, and whether the picker should choose it once the snapshot carries it.
var _awaiting: Vector2i = NO_TILE
var _choose_awaited: bool = false
## Whether the map pick now armed (or just committed) was started from the send picker rather than the manager.
var _pick_for_picker: bool = false
var _last_map: Dictionary = {}
## The map pick's three seams and the banner's subject, set by the HUD through the order of battle.
var _pick_arm: Callable = Callable()
var _pick_armed: Callable = Callable()
var _origin: Callable = Callable()

func set_pick_hooks(arm: Callable, armed: Callable, origin: Callable) -> void:
	_pick_arm = arm
	_pick_armed = armed
	_origin = origin

# ---- the snapshot ---------------------------------------------------------------------------------------------

## The snapshot's `muster_points`: a whole-section replace.
func update_points(list: Variant) -> void:
	if not (list is Array) or list == _points:
		return
	_points = list
	if _choice != HudMusterVocab.NO_POINT and MusterBook.point_of(_points, _choice).is_empty():
		_choice = HudMusterVocab.NO_POINT
	if _awaiting != NO_TILE:
		var made := MusterBook.point_at(_points, _awaiting)
		if not made.is_empty():
			if _choose_awaited:
				_choice = int(made.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT))
			_awaiting = NO_TILE
			_choose_awaited = false
	_push_map()
	changed.emit()

## The snapshot's `muster_walks`: a whole-section replace.
func update_walks(list: Variant) -> void:
	if not (list is Array) or list == _walks:
		return
	_walks = list
	changed.emit()

## The army section: the outlines stay up while any unit has a muster hex.
func update_units(units: Array) -> void:
	var gathering := MusterBook.any_unit_gathering(units)
	if gathering == _gathering:
		return
	_gathering = gathering
	_push_map()

## The order of battle opened or closed: the outlines show while it is open.
func set_view_open(open: bool) -> void:
	if open == _view_open:
		return
	_view_open = open
	if not open:
		_manager_open = false
		_editing = HudMusterVocab.NO_POINT
		_adding = {}
		_draft = ""
	_push_map()

func reset_world_state() -> void:
	_points = []
	_walks = []
	_gathering = false
	_view_open = false
	_choice = HudMusterVocab.NO_POINT
	_manager_open = false
	_editing = HudMusterVocab.NO_POINT
	_adding = {}
	_draft = ""
	_awaiting = NO_TILE
	_push_map()

func _push_map() -> void:
	var model := {"points": _points, "visible": _view_open or _gathering}
	if model == _last_map:
		return
	_last_map = model
	map_changed.emit(model)

# ---- what the view reads --------------------------------------------------------------------------------------

func points() -> Array:
	return _points

func walks() -> Array:
	return _walks

func choice() -> int:
	return _choice

func is_manager_open() -> bool:
	return _manager_open

## `{points, walks, choice, open, editing, draft, adding}`.
func model() -> Dictionary:
	return {"points": _points, "walks": _walks, "choice": _choice, "open": _manager_open, "editing": _editing,
		"draft": _draft, "adding": _adding}

## The chosen point, `{}` for None.
func chosen_point() -> Dictionary:
	return MusterBook.point_of(_points, _choice)

## The hex an order should gather at: `{PAYLOAD_MUSTER: hex}` with a point chosen, `{}` with None.
func payload_for() -> Dictionary:
	var point := chosen_point()
	if point.is_empty():
		return {}
	return {HudMusterVocab.PAYLOAD_MUSTER: MusterBook.tile_of(point)}

## Whether the map pick that places a point is armed (the view steps aside while it is).
func is_picking() -> bool:
	return _pick_armed.is_valid() and bool(_pick_armed.call(HudMusterVocab.PICK_MISSION))

# ---- the send picker ------------------------------------------------------------------------------------------

## A send mode opened: the picker starts on the default point, None when there is none.
func preselect_default() -> void:
	_choice = MusterBook.default_id(_points)

## The picker's answer: a point, None, or `+ New on the map`.
func choose(id: int) -> void:
	if id == HudMusterVocab.PICK_NEW:
		_begin_pick(true)
		return
	_choice = id
	changed.emit()

# ---- the manager list -----------------------------------------------------------------------------------------

func toggle_manager() -> void:
	_manager_open = not _manager_open
	if not _manager_open:
		_editing = HudMusterVocab.NO_POINT
		_adding = {}
		_draft = ""
	changed.emit()

func begin_new() -> void:
	_begin_pick(false)

func _begin_pick(for_picker: bool) -> void:
	if not _pick_arm.is_valid():
		return
	_pick_for_picker = for_picker
	_pick_arm.call(HudMusterVocab.PICK_MISSION, _origin.call() if _origin.is_valid() else {"name": ""}, _commit_pick)
	changed.emit()

## The map click: the hex is kept, the manager opens on its name field (prefilled), and the pick comes down.
func _commit_pick(target: Dictionary) -> String:
	var tile: Vector2i = target.get(TargetingController.PICK_TILE_KEY, NO_TILE)
	_editing = HudMusterVocab.NO_POINT
	_adding = {"tile": tile, "name": MusterBook.default_name(_points)}
	_draft = String(_adding["name"])
	_manager_open = true
	changed.emit()
	return TargetingController.PICK_COMMITTED

func draft_edited(text: String) -> void:
	_draft = text
	if not _adding.is_empty():
		_adding["name"] = text

func save_add(text: String) -> void:
	var point_name := text.strip_edges()
	if _adding.is_empty() or point_name == "":
		return
	var tile: Vector2i = _adding["tile"]
	_awaiting = tile
	_choose_awaited = _pick_for_picker
	# A point started from the send picker finishes the job: the list goes away and the picker lands on it once it is carried.
	if _pick_for_picker:
		_manager_open = false
	_adding = {}
	_draft = ""
	command_requested.emit({HudArmyVocab.VERB_KEY: HudMusterVocab.VERB_ADD, HudMusterVocab.PAYLOAD_X: tile.x,
		HudMusterVocab.PAYLOAD_Y: tile.y, HudArmyVocab.PAYLOAD_NAME: point_name})
	changed.emit()

func cancel_add() -> void:
	_adding = {}
	_draft = ""
	changed.emit()

func start_rename(id: int) -> void:
	var point := MusterBook.point_of(_points, id)
	if point.is_empty():
		return
	_adding = {}
	_editing = id
	_draft = String(point.get(HudMusterVocab.POINT_NAME_KEY, ""))
	changed.emit()

func save_rename(id: int, text: String) -> void:
	var point_name := text.strip_edges()
	_editing = HudMusterVocab.NO_POINT
	_draft = ""
	if point_name != "":
		command_requested.emit({HudArmyVocab.VERB_KEY: HudMusterVocab.VERB_RENAME, HudMusterVocab.PAYLOAD_POINT: id,
			HudArmyVocab.PAYLOAD_NAME: point_name})
	changed.emit()

func cancel_rename() -> void:
	_editing = HudMusterVocab.NO_POINT
	_draft = ""
	changed.emit()

func remove(id: int) -> void:
	if _choice == id:
		_choice = HudMusterVocab.NO_POINT
	command_requested.emit({HudArmyVocab.VERB_KEY: HudMusterVocab.VERB_REMOVE, HudMusterVocab.PAYLOAD_POINT: id})
	changed.emit()

## The star: `id` becomes the default, `NO_POINT` clears it.
func set_default(id: int) -> void:
	command_requested.emit({HudArmyVocab.VERB_KEY: HudMusterVocab.VERB_DEFAULT, HudMusterVocab.PAYLOAD_POINT: id})

## Whether `escape` would do something: a rename, a new name or the open list.
func has_escape_step() -> bool:
	return _editing != HudMusterVocab.NO_POINT or not _adding.is_empty() or _manager_open

## Esc: puts away a rename or a new name first, then the list. False when nothing of the cluster was open.
func escape() -> bool:
	if _editing != HudMusterVocab.NO_POINT or not _adding.is_empty():
		_editing = HudMusterVocab.NO_POINT
		_adding = {}
		_draft = ""
		changed.emit()
		return true
	if _manager_open:
		toggle_manager()
		return true
	return false
