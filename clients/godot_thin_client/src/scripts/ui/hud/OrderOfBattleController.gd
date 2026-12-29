class_name OrderOfBattleController
extends RefCounted

## **THE ORDER OF BATTLE CLUSTER** (`docs/plan_battles.md`, "The order of battle" and "The panel") -- the controller for
## its TWO surfaces. It holds the `army` section the server sent, the VIEW state of the full screen view (which unit is
## selected, the tab, which branches are folded, where the problem stepper is, the open menu / rename / leader card, the
## "Who marches?" chooser) and turns the surfaces' intents into `unit_order_requested` payloads. `HudLayer` holds one as
## `_order_of_battle`, keeps thin delegators for the entry points `Main` reaches by name, and RELAYS the one signal so
## `Main` can spell the command.
##
## **TWO SURFACES, ONE ENTRY POINT** (issue #981). The faction page's Army zone is a REPORT (`OrderOfBattlePanel`: three
## figures, a row per army, a line per army with a problem, a button) and the FULL VIEW (`OrderOfBattleView`) is where
## every command lives. **`open_view(unit_id, problems_of)` is the one way in**: B, the tab's button, its rows and its
## problem lines, the tribe page's guard link and a click on one of the player's own units on a hex all call it.
##
## **THE VIEW IS REBUILT ONLY WHEN THE LIST MOVED.** The server re-sends the whole `army` section on change, and a
## rebuild would drop the text typed into the rename field, so an identical list is ignored (`Array ==` is a deep
## compare); the draft is kept here besides, so a render never loses it.

## One `HudArmyVocab.VERB_*` command: `{ verb, faction, ...fields }`, spelled by `Main.format_unit_order`.
signal unit_order_requested(payload: Dictionary)
## The unit card's "Open battle" link (relayed by `HudLayer` to `BattleController.reopen`).
signal battle_requested(unit_id: int)
## A unit's order line was pressed: the view has closed, show this tile on the map.
signal place_requested(tile: Vector2i)

## The Military tab's learned figure was pressed: the HUD opens the knowledge screen.
signal knowledge_requested

## A press in the unit detail's "In this battle" block: `(battle id, unit_<id> group key, {order|pursue|front})`. `HudLayer`
## routes it to `BattleController.order_group`, which builds the `battle_order` payload the battle panel used to.
signal battle_order_requested(battle_id: int, group_key: String, fields: Dictionary)

## The muster points' outline model, `{points, visible}`: `HudLayer` relays it so `Main` can hand it to the map.
signal muster_map_changed(model: Dictionary)

## The selected headquarters' command range for the map (`ArmyMapController.range_changed`).
signal command_range_changed(model: Dictionary)
## The map should go to `hex` and light the player's army standing there.
signal locate_requested(hex: Vector2i)

## **LEADERS AND HEADQUARTERS** (#956): the `LeaderController` (rows, the sheet, the `command_range` question), the
## map card and move pick (`ArmyMapController`), and `Callable(from, to) -> int` hex distance.
var _leadership: LeaderController = null
var _map: ArmyMapController = ArmyMapController.new()
var _distance: Callable = Callable()

## **THE MUSTER POINTS CLUSTER** (`MusterController`): the points, the send picker's choice and the manager list. The picker
## shows in attack mode and the March on... chooser only, never in help mode.
var _muster: MusterController = MusterController.new()
var _host: Node = null
var _stage: StageController = null
var _panel: OrderOfBattlePanel = null
var _view: OrderOfBattleView = null
var _units: Array = []
var _item_names: Dictionary = {}
## The view's state. It lives only while the view is open and is fresh at each open.
var _view_open: bool = false
var _selected: int = HudArmyVocab.NO_UNIT
var _tab: String = HudArmyVocab.TAB_UNIT
## `{unit id: true}` for each folded unit.
var _folds: Dictionary = {}
## Where the problem stepper stands: `-1` before the first step, else an index into `ArmyReport.problem_squads`.
var _problem_index: int = -1
var _menu_open: bool = false
var _renaming: bool = false
var _draft: String = ""
## A unit the chart should centre on once it has rendered (a step, a row, a click on a hex).
var _centre_request: int = HudArmyVocab.NO_UNIT
## The Station… chooser: `{}` when shut, else `{mode, unit, band}`.
var _chooser: Dictionary = {}
## The bands of other peoples this people knows: a `Callable() -> Array` of `[{band_id, label, tile}]`, set by the
## HUD (`HudBandLaborState.known_foreign_bands`). A march's map click resolves its tile against them;
## `refresh_targets` re-renders on change.
const NO_TILE := Vector2i(-1, -1)

var _targets_provider: Callable = Callable()
## `(source) -> Vector2i` of the hex a source stands on now, `NO_TILE` for a herd out of sight.
var _source_tile_provider: Callable = Callable()
var _targets: Array = []
## The band cohorts: a `Callable() -> Array` of the viewer's bands (`HudBandLaborState.player_bands`), and the slice
## each Squad's stepper tooltip reads, `{band_id: {name, working_age}}`, held to skip a no-op re-render.
var _bands_provider: Callable = Callable()
## The HUD's current turn (`HudBandLaborState.current_turn`): a `Callable() -> int`, which a box's battle line is told against.
var _turn_provider: Callable = Callable()
## `Callable(unit_id) -> {id, group}` (or `{}`): the unit's live battle group (`BattleController.battle_group_of_unit`).
var _battle_group_provider: Callable = Callable()
## `{unit id: {want, turn}}`: a Squad's want as the player just set it, shown until a snapshot carries the same want (or
## the turn moves on and the sim has had its say).
var _pending_wants: Dictionary = {}
var _band_slices: Dictionary = {}
## A `+ New <size>` on its way: `{parent, known}`, `known` the ids under that parent at the press. The first other id
## to appear there is the new unit, and is selected. Dropped when the player selects anything else.
var _pending_new: Dictionary = {}
## The snapshot's `army.station_walks` (`[{from_band, to_band, turns}]`): the turns a unit takes between two member bands.
var _station_walks: Array = []
## **SEND MODES** (help, attack, march, recall): the view opened to pick SEVERAL units for one errand. The four are exclusive
## and each is `{}` (recall: `false`) when off. Help (`HudArmyVocab.HELP_*_KEY`): the camp and army a threat card's "Call for
## help →" opened the view for. Attack: `{enemy}`, the sighted army an `Attack` button aimed the view at. March:
## `{source, target_band, label}`: March on… has an empty `source` and `label` (the target is a map click), Send soldiers…
## at a site names both. Recall: the units that are away.
var _help: Dictionary = {}
var _attack: Dictionary = {}
var _march: Dictionary = {}
var _recall: bool = false
## The snapshot's `attack_walks` (`[{unit, enemy_unit, turns}]`): the server's estimate of the turns each unit needs to reach
## each army in sight.
var _attack_walks: Array = []
## The pick set of a send mode, `{leaf id: true}`. It exists only while a mode is on and is emptied the moment one ends; the
## selection (`_selected`) only focuses the detail column and never decides what is sent.
var _send_picks: Dictionary = {}
## The snapshot's `muster_points`: a whole-section replace.
func update_muster_points(list: Variant) -> void:
	_muster.update_points(list)

## The snapshot's `muster_walks`: a whole-section replace.
func update_muster_walks(list: Variant) -> void:
	_muster.update_walks(list)

func muster() -> MusterController:
	return _muster

## The snapshot's `attack_walks`: a whole-section replace.
func update_attack_walks(list: Variant) -> void:
	if not (list is Array) or list == _attack_walks:
		return
	_attack_walks = list
	_render()

## The snapshot's `army_learning` (`{learned_word, next_word, battles_to_next, ...}`).
var _learning: Dictionary = {}
## The armies of other peoples the viewer's people has sighted (`ArmySection.sighted`), a whole-section
## replace.
var _sighted: Array = []
## The map pick's three seams, set by the HUD (`TargetingController`): arm `(mission, band, commit)`, ask whether
## one is armed `(mission) -> bool`, and take it down.
var _pick_arm: Callable = Callable()
var _pick_armed: Callable = Callable()
var _pick_disarm: Callable = Callable()

func setup(host: Node, stage: StageController) -> void:
	_muster.changed.connect(_render)
	_muster.command_requested.connect(_relay)
	_muster.map_changed.connect(func(model: Dictionary) -> void: muster_map_changed.emit(model))
	_host = host
	_stage = stage
	_map.setup(self, host, stage)
	_map.range_changed.connect(func(model: Dictionary) -> void: command_range_changed.emit(model))

func set_leader_controller(leadership: LeaderController) -> void:
	_leadership = leadership
	_map.set_leadership(leadership)
	leadership.world_changed.connect(func() -> void:
		_render()
		_map.refresh())
	leadership.range_answered.connect(_map.on_answered)
	leadership.order_requested.connect(_relay)
	leadership.unit_requested.connect(open_view)
	leadership.move_requested.connect(show_move)

func set_distance_provider(provider: Callable) -> void:
	_distance = provider

func distance(from: Vector2i, to: Vector2i) -> int:
	return int(_distance.call(from, to)) if _distance.is_valid() else 0

func map_view_controller() -> ArmyMapController:
	return _map

## Swap the order of battle for the unit's card on the map, with its hex and its army selected there.
func show_on_map(unit_id: int) -> void:
	close()
	_locate(unit_id)

## The card opens first, so a selection on the map retargets it (`show_unit`) instead of opening the full view, and is
## put back on `unit_id` after, since the map's army row is named after the unit above everyone on the hex.
func _locate(unit_id: int) -> void:
	var unit: Dictionary = ArmyTree.index(_units).get(unit_id, {})
	if unit.is_empty():
		return
	_map.show(unit_id)
	locate_requested.emit(ArmyLeadership.hex_of(unit))
	_selected = unit_id
	_map.show(unit_id)

## Move a unit's headquarters: the map card and the pick.
func show_move(unit_id: int) -> void:
	close()
	_selected = unit_id
	_map.begin_move(unit_id)

func send_headquarters(unit_id: int, hex: Vector2i) -> void:
	_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_HEADQUARTERS, HudArmyVocab.PAYLOAD_UNIT: unit_id,
		HudArmyVocab.PAYLOAD_X: hex.x, HudArmyVocab.PAYLOAD_Y: hex.y})

## One press on a leader, headquarters or range control of the detail column.
func _on_leadership(action: String, id: int) -> void:
	if _leadership == null:
		return
	match action:
		ArmyLeaderCards.ACT_CHOOSE:
			_leadership.open_picker(LeaderRules.unit_key(id))
		ArmyLeaderCards.ACT_DETAILS:
			_leadership.open_details(id)
		ArmyLeaderCards.ACT_MOVE:
			show_move(id)
		ArmyLeaderCards.ACT_FILL:
			_leadership.open_fill(id)
		ArmyLeaderCards.ACT_SWAP:
			if _map.is_open():
				open_view(id)
			else:
				show_on_map(id)
		ArmyLeaderCards.ACT_SELECT:
			if _map.is_open():
				_locate(id)
			else:
				_reveal(id)
				_centre_request = id
				select_unit(id)

## The detail column of one unit, for the map's card.
func build_detail(unit_id: int) -> ArmyDetailColumn:
	var column := ArmyDetailColumn.new()
	column.command_requested.connect(_on_detail_command)
	column.station_requested.connect(_open_station_chooser)
	column.leadership_action.connect(_on_leadership)
	var model := _model()
	model["unit"] = ArmyTree.index(_units).get(unit_id, {})
	model["on_map"] = true
	model["menu_open"] = false
	model["renaming"] = false
	model["chooser"] = {}
	column.build(model)
	return column

func set_source_tile_provider(provider: Callable) -> void:
	_source_tile_provider = provider

func set_targets_provider(provider: Callable) -> void:
	_targets_provider = provider

## A roster or connection update may have changed who the people knows: re-render only if the list moved.
func refresh_targets() -> void:
	if not is_open() or not _targets_provider.is_valid():
		return
	var latest: Array = _targets_provider.call()
	if latest != _targets:
		_render()

## The sighted set: keep attack mode honest (an army that left sight ends it, since the sim would refuse the order).
func update_sighted(list: Variant) -> void:
	if not (list is Array) or list == _sighted:
		return
	_sighted = list
	if not _attack.is_empty() and _sighted_army(int(_attack["enemy"])).is_empty():
		leave_send()
		return
	_render()

## One army row per people on one hex (`ArmyTree.armies_on_tile`): the tile panel's rows and the map's re-click stops.
func armies_at(x: int, y: int) -> Array:
	var labels: Dictionary = {}
	var slices := _slices_now()
	for band_id in slices:
		labels[band_id] = String((slices[band_id] as Dictionary).get("label", ""))
	return ArmyTree.armies_on_tile(_units, _sighted, x, y, labels)

## The units on one hex (`ArmyTree.units_on_tile`): my own placed units and the sighted armies of other peoples.
func units_at(x: int, y: int) -> Array:
	return ArmyTree.units_on_tile(_units, _sighted, x, y)

## A click on one of the player's own units on a hex: the full view with that unit selected and centred.
func show_unit(unit_id: int) -> void:
	# With the map card up, a click on a unit retargets the card.
	if _map.is_open():
		_selected = unit_id
		_map.show(unit_id)
		return
	open_view(unit_id)

## The armies that can be TARGETED: in sight now. A last-seen entry is drawn on the map and shown on its card but
## never offered as a target (the server refuses `unit_attack` on it, `not_sighted`).
func _targetable() -> Array:
	var out: Array = []
	for army in _sighted:
		if bool((army as Dictionary).get("in_sight", true)):
			out.append(army)
	return out

func _sighted_army(unit_id: int) -> Dictionary:
	for army in _targetable():
		if int((army as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == unit_id:
			return army
	return {}

# ---- attack mode -------------------------------------------------------------------------------------------

## **ATTACK MODE**: an army-sighted row's `Attack` opens the full view aimed at `enemy_unit`. The near unit (else the first
## unit standing at `near_band` that can go) starts ticked, revealed and centred. Opening it ends help mode.
func open_attack(enemy_unit: int, near_unit: int, near_band: int) -> void:
	if _sighted_army(enemy_unit).is_empty():
		return
	_begin_send()
	_attack = {"enemy": enemy_unit}
	_muster.preselect_default()
	var focus := HudArmyVocab.NO_UNIT
	var ctx := _send_context()
	# Unit id 0 is the NO_UNIT sentinel, and `squads_under(units, 0)` walks from the root: the WHOLE army. Ask only
	# for a real near unit, else nothing is ticked on its account.
	var near: Array = []
	if near_unit != HudArmyVocab.NO_UNIT:
		near = ArmySendPick.pickable_leaves(_units, near_unit, ctx)
	if not near.is_empty():
		focus = near_unit
	elif near_unit != HudArmyVocab.NO_UNIT or near_band != HudConst.NO_BAND_ID:
		for squad_variant in ArmyTree.squads_of_band(_units, near_band):
			var squad_id := ArmyTree.id_of(squad_variant)
			near = ArmySendPick.pickable_leaves(_units, squad_id, ctx)
			if not near.is_empty():
				focus = squad_id
				break
	for id in near:
		_send_picks[int(id)] = true
	open_view(focus)

func attack() -> Dictionary:
	return _attack

func send_picks() -> Dictionary:
	return _send_picks

func attack_walks() -> Array:
	return _attack_walks

## Whether a send mode (attack, help, march or recall) is on.
func in_send_mode() -> bool:
	return not _attack.is_empty() or not _help.is_empty() or not _march.is_empty() or _recall

## Whether the mode on is a march at a named site.
func _is_site() -> bool:
	return not _march.is_empty() and not Dictionary(_march.get("source", {})).is_empty()

func march() -> Dictionary:
	return _march

func recall_mode() -> bool:
	return _recall

## Ends whichever send mode is on and drops its picks. Attack, march and recall leave the view open; help and a march at a
## site close it, since the view was opened only to pick who goes.
func leave_send() -> void:
	if not _help.is_empty() or _is_site():
		close()
		return
	_end_modes()
	disarm_pick()
	_render()

func _end_modes() -> void:
	_help = {}
	_attack = {}
	_march = {}
	_recall = false
	_send_picks = {}

## A press on a box in a send mode: tick (or untick) every leaf under it that can go, and focus the box for the detail
## column. A box with nothing that can go only focuses (the chart routes that to `select_unit`).
func toggle_send(unit_id: int) -> void:
	if not in_send_mode() or not ArmyTree.index(_units).has(unit_id):
		return
	_send_picks = ArmySendPick.toggled(_send_picks, ArmySendPick.pickable_leaves(_units, unit_id, _send_context()))
	_selected = unit_id
	_chooser = {}
	_reset_detail_state()
	_render()

## The bar's button. Attack: one `unit_attack` per ticked leaf, then the mode ends (the units now read `Marching on the …`). Help: one
## `unit_station` per ticked leaf, then the view closes (the call stays in reach on the card and the turn orb). March: arms
## the map pick (pressed again it takes it down). Site: one `unit_march` per leaf, then the view closes. Recall: one
## `unit_recall` per leaf, then the mode ends.
func confirm_send() -> void:
	if _send_picks.is_empty():
		return
	if _recall:
		for id in _send_picks:
			_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RECALL, HudArmyVocab.PAYLOAD_UNIT: int(id)})
		leave_send()
		return
	if not _march.is_empty():
		if _is_site():
			_commit_source_march()
		else:
			_toggle_march_pick()
		return
	if not _attack.is_empty():
		var enemy := int(_attack["enemy"])
		for id in _send_picks:
			var order := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK, HudArmyVocab.PAYLOAD_UNIT: int(id),
				HudArmyVocab.PAYLOAD_ENEMY: enemy}
			order.merge(_muster.payload_for())
			_relay(order)
		_select_sent()
		leave_send()
		return
	var band := int(_help.get(HudArmyVocab.HELP_BAND_KEY, 0))
	for id in _send_picks:
		_send_station(int(id), band)
	leave_send()

## The mode's context over the live fields (`ArmySendPick.context_of` of the send part of the model).
func _send_context() -> Dictionary:
	return ArmySendPick.context_of(_send_fields())

func _send_fields() -> Dictionary:
	return {"attack": _attack, "attack_walks": _attack_walks, "attack_target": _sighted_army(int(_attack.get("enemy", 0))),
		"send_picks": _send_picks, "help": _help, "march": _march, "recall": _recall, "muster": _muster.model(),
		"bands": _slices_now(), "station_walks": _station_walks}

## Picks that stopped being a unit that can go (a snapshot moved it, or it already answered) are dropped.
func _settle_send() -> void:
	if not in_send_mode():
		_send_picks = {}
		return
	_send_picks = ArmySendPick.settled(_units, _send_picks, _send_context())

func set_pick_hooks(arm: Callable, armed: Callable, disarm: Callable) -> void:
	_muster.set_pick_hooks(arm, armed, _origin_band)
	_pick_arm = arm
	_pick_armed = armed
	_pick_disarm = disarm

## The pick was armed or taken down (a click, Esc, another verb): re-render so the chooser shows its armed state. (The
## view stepping aside for a map click is the stage's `set_suspended`, not done here.)
func refresh_pick_state() -> void:
	if is_open():
		_render()

func _pick_is_armed() -> bool:
	return _pick_armed.is_valid() and bool(_pick_armed.call(HudArmyVocab.PICK_MISSION_MARCH))

func set_battle_group_provider(provider: Callable) -> void:
	_battle_group_provider = provider

## The battles moved: re-render the open view so the "In this battle" lit states follow the snapshot.
func refresh_battles() -> void:
	if is_open():
		_render()

func set_turn_provider(provider: Callable) -> void:
	_turn_provider = provider

func set_bands_provider(provider: Callable) -> void:
	_bands_provider = provider

## A snapshot may have moved a band's working-age count: re-render only if a slice changed.
func refresh_bands() -> void:
	var latest := _slices_now()
	if latest == _band_slices:
		return
	_band_slices = latest
	_render()

func _slices_now() -> Dictionary:
	var out: Dictionary = {}
	if not _bands_provider.is_valid():
		return out
	for band_variant in _bands_provider.call():
		var band: Dictionary = band_variant
		var id := int(band.get("band_id", HudConst.NO_BAND_ID))
		out[id] = {
			"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
			"name": HudFormat.band_name(band),
			"working_age": int(band.get(HudBattleVocab.WORKING_AGE_KEY, 0)),
			# What the Station… chooser and a box's `at <band>` read: the band or ward as the tribe page names it, the
			# militia that defends it alone, and the tribe it belongs to.
			"label": TribeRoster.band_label(band),
			"militia": MilitiaCard.militia_of(band),
			"tribe_id": TribeRoster.tribe_id_of(band),
			"is_ward": TribeRoster.is_ward(band),
			"x": SourceForecast.band_tile(band).x,
			"y": SourceForecast.band_tile(band).y,
		}
	return out

func set_item_display_names(names: Dictionary) -> void:
	_item_names = names
	_render()

# ---- the snapshot --------------------------------------------------------------------------------------

## The snapshot's `army` section: a whole-section replace.
func update_army(list: Variant) -> void:
	if not (list is Array):
		return
	if list == _units:
		return
	_units = list
	_muster.update_units(_units)
	_settle_pending_wants()
	_settle_view()
	_settle_pending_new()
	_render()
	_map.refresh()

## The snapshot's `army.station_walks`: a whole-section replace.
func update_station_walks(list: Variant) -> void:
	if not (list is Array) or list == _station_walks:
		return
	_station_walks = list
	_render()

## The snapshot's `army_learning`: what the people has learned of army size, and the battles to the next word.
func update_learning(learning: Variant) -> void:
	if not (learning is Dictionary) or learning == _learning:
		return
	_learning = learning
	_render()

## Keep the view on units that still exist: a gone unit's fold is dropped and a gone selection falls back to the first
## army.
func _settle_view() -> void:
	var by_id := ArmyTree.index(_units)
	for id in _folds.keys():
		if not by_id.has(id):
			_folds.erase(id)
	if not by_id.has(_selected):
		_selected = _first_army()
		_renaming = false
		_menu_open = false
	if _problem_index >= ArmyReport.problem_squads(_units).size():
		_problem_index = -1
	if _units.is_empty() or (String(_chooser.get("mode", "")) == HudArmyVocab.CHOOSER_MODE_STATION
			and not by_id.has(int(_chooser.get("unit", HudArmyVocab.NO_UNIT)))):
		_chooser = {}

func _first_army() -> int:
	var armies := ArmyReport.armies(_units)
	return ArmyTree.id_of(armies[0]) if not armies.is_empty() else HudArmyVocab.NO_UNIT

# ---- opening and closing -------------------------------------------------------------------------------

## **THE ONE WAY IN.** Open the full view. `unit_id` selects that unit, unfolds the branches above it and centres the
## chart on it; `problems_of` (an army's id) starts the problem stepper at that army's first problem Squad. With neither,
## the view opens at Fit on what was last selected (else the first army). Opening an open view moves it the same way.
func open_view(unit_id: int = HudArmyVocab.NO_UNIT, problems_of: int = HudArmyVocab.NO_UNIT) -> void:
	_map.close()
	var was_open := is_open()
	_ensure_view()
	_view_open = true
	# A work screen on the stage: opened again it comes forward; the owner's refresh below is the re-render.
	if not _stage.is_showing(HudStageVocab.ID_ARMY):
		_stage.show_work(HudStageVocab.ID_ARMY, _view, HudStageVocab.TITLE_ARMY, close)
	_muster.set_view_open(true)
	if not was_open:
		_folds = ArmyReport.default_folds(_units, ArmyReport.leaf_capacity(_chart_width()))
		_problem_index = -1
		_tab = HudArmyVocab.TAB_UNIT
		_view.chart().request_fit()
		# A selection the default folds hide would show a detail column for a box nobody can see.
		if _is_folded_away(_selected):
			_selected = _first_army()
	_chooser = {}
	_reset_detail_state()
	var by_id := ArmyTree.index(_units)
	if problems_of != HudArmyVocab.NO_UNIT:
		var problems := _problems()
		var under := ArmyTree.descendants(_units, problems_of)
		under[problems_of] = true
		for index in range(problems.size()):
			if under.has(ArmyTree.id_of(problems[index][ArmyLeadership.PROBLEM_UNIT])):
				_go_to_problem(problems, index)
				return
	if by_id.has(unit_id):
		_reveal(unit_id)
		_selected = unit_id
		_centre_request = unit_id
	elif not by_id.has(_selected):
		_selected = _first_army()
	_render()

## The view opened on a unit's Orders: a battle's link, whose Hold / Regroup / Retreat are there.
func open_orders(unit_id: int) -> void:
	open_view(unit_id)
	select_tab(HudArmyVocab.TAB_ORDERS)

## **HELP MODE**: the view opened for one camp under threat. The chart is the usual one with a tick on every box that can
## go; the send bar names the camp, tallies the ticked units and says when they would stand there. `request` is
## `CampStoryController.help_requested`'s.
func open_help(request: Dictionary) -> void:
	_begin_send()
	_help = request.duplicate()
	open_view()

func help() -> Dictionary:
	return _help

func _send_station(unit_id: int, band_id: int) -> void:
	_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_STATION, HudArmyVocab.PAYLOAD_UNIT: unit_id,
		HudArmyVocab.PAYLOAD_BAND: band_id})

## The guard link on the tribe page, or the tab's button: the view on whatever was last selected.
func open() -> void:
	open_view()

## The B key: opens the full view, or puts it away when it is already up.
func toggle() -> void:
	if is_open() and _stage.is_showing(HudStageVocab.ID_ARMY):
		close()
	elif is_open():
		_stage.bring_forward(HudStageVocab.ID_ARMY)
	else:
		open_view()

## Whether something is open INSIDE the showing view that Esc puts away first (a rename in progress, the chooser, the muster
## list, a send mode). With none, Esc is the stage's Back like every surface (`Main.escape_claimant`).
func has_escape_step() -> bool:
	if _map.is_open() and _map.moving_unit() == HudArmyVocab.NO_UNIT \
			and not (_leadership != null and _leadership.is_sheet_open()):
		return true
	if not is_open() or not _stage.is_showing(HudStageVocab.ID_ARMY):
		return false
	return _renaming or not _chooser.is_empty() or _muster.has_escape_step() or in_send_mode()

## Esc: puts away what is open INSIDE the view (see `has_escape_step`). Only help mode closes the
## view with it; otherwise that is the stage's Back.
func escape() -> void:
	if _map.is_open() and not is_open():
		_map.close()
	elif _renaming:
		_cancel_rename()
	elif not _chooser.is_empty():
		_close_chooser()
	elif _muster.escape():
		return
	elif in_send_mode():
		leave_send()

## Put the view away. A held surface leaves through the stage, which runs this again as its closer once the history is
## updated; the work below is the owner's half.
func close() -> void:
	if _stage != null and _stage.is_open(HudStageVocab.ID_ARMY):
		_stage.close(HudStageVocab.ID_ARMY)
		return
	_view_open = false
	_muster.set_view_open(false)
	_end_modes()
	_pending_wants.clear()
	_pending_new = {}
	_chooser = {}
	_reset_detail_state()
	disarm_pick()
	if _view != null and is_instance_valid(_view):
		var slot := _view.get_parent()
		_view.queue_free()
		if slot != null and String(slot.name).begins_with(HudStageVocab.SLOT_PREFIX):
			slot.queue_free()
	_view = null

## True while the full view is up.
func is_open() -> bool:
	return _view_open and _view != null and is_instance_valid(_view) and not _view.is_queued_for_deletion()

## The Military tab's summary panel (the faction page's army zone), when the page has built one.
func panel() -> OrderOfBattlePanel:
	return _panel

## The full view node, for the harnesses' assertions (null while it is closed).
func view_node() -> OrderOfBattleView:
	return _view if is_open() else null

## The army section's units, as last received.
func units() -> Array:
	return _units

func selected_id() -> int:
	return _selected

func current_tab() -> String:
	return _tab

func folds() -> Dictionary:
	return _folds

func problem_index() -> int:
	return _problem_index

func is_renaming() -> bool:
	return _renaming

func chooser() -> Dictionary:
	return _chooser

func reset_world_state() -> void:
	_map.close()
	_sighted = []
	close()
	_units = []
	_muster.reset_world_state()
	_station_walks = []
	_attack_walks = []
	_selected = HudArmyVocab.NO_UNIT
	_tab = HudArmyVocab.TAB_UNIT
	_folds = {}
	_problem_index = -1
	_learning = {}

func _ensure_view() -> void:
	if _view != null and is_instance_valid(_view) and not _view.is_queued_for_deletion():
		return
	_view = OrderOfBattleView.new()
	_view.unit_pressed.connect(select_unit)
	_view.fold_toggled.connect(toggle_fold)
	_view.ghost_pressed.connect(_on_ghost_pressed)
	_view.tab_requested.connect(select_tab)
	_view.command_requested.connect(_on_detail_command)
	_view.battle_order_requested.connect(func(id: int, key: String, fields: Dictionary) -> void:
		battle_order_requested.emit(id, key, fields))
	_view.battle_requested.connect(func(unit_id: int) -> void: battle_requested.emit(unit_id))
	_view.place_requested.connect(_show_place)
	_view.problem_step_requested.connect(step_problem)
	_view.march_requested.connect(open_march)
	_view.recall_requested.connect(open_recall)
	_view.close_requested.connect(close)
	_view.menu_toggled.connect(_toggle_menu)
	_view.rename_started.connect(_start_rename)
	_view.rename_saved.connect(_save_rename)
	_view.rename_cancelled.connect(_cancel_rename)
	_view.draft_edited.connect(func(text: String) -> void: _draft = text)
	_view.leadership_action.connect(_on_leadership)
	_view.chooser_confirmed.connect(_on_chooser_confirmed)
	_view.chooser_cancelled.connect(_close_chooser)
	_view.station_requested.connect(_open_station_chooser)
	_view.station_band_picked.connect(_on_station_pick)
	_view.send_toggled.connect(toggle_send)
	_view.send_confirmed.connect(confirm_send)
	_view.send_left.connect(leave_send)
	_view.muster_toggled.connect(_muster.toggle_manager)
	_view.muster_picked.connect(_muster.choose)
	_view.muster_default_requested.connect(_muster.set_default)
	_view.muster_rename_started.connect(_muster.start_rename)
	_view.muster_rename_saved.connect(_muster.save_rename)
	_view.muster_draft_edited.connect(_muster.draft_edited)
	_view.muster_rename_cancelled.connect(_muster.cancel_rename)
	_view.muster_remove_requested.connect(_muster.remove)
	_view.muster_new_requested.connect(_muster.begin_new)
	_view.muster_add_saved.connect(_muster.save_add)
	_view.muster_add_cancelled.connect(_muster.cancel_add)
	# Not parented here: `StageController.show_work` adopts it into its slot (`open_view`).

## The width the chart has at 100% -- the viewport less the view's margins and the detail column -- so the folds a view
## opens with can be worked out before the first layout pass.
func _chart_width() -> float:
	var viewport := _host.get_viewport() if _host != null else null
	var width := viewport.get_visible_rect().size.x if viewport != null else 0.0
	if _stage != null and _stage.region() != null and _stage.region().size.x > 0.0:
		width = _stage.region().size.x
	return OrderOfBattleView.card_width_for(width) - HudArmyVocab.DETAIL_COLUMN_WIDTH

# ---- view state, driven by the view's intents -------------------------------------------------------------

func _reset_detail_state() -> void:
	_menu_open = false
	_renaming = false
	_draft = ""

## Whether a fold above `unit_id` hides its box.
func _is_folded_away(unit_id: int) -> bool:
	for ancestor in ArmyTree.chain_above(ArmyTree.index(_units), unit_id):
		if _folds.has(ArmyTree.id_of(ancestor)):
			return true
	return false

## Unfold every branch above `unit_id`, so its box is drawn.
func _reveal(unit_id: int) -> void:
	for ancestor in ArmyTree.chain_above(ArmyTree.index(_units), unit_id):
		_folds.erase(ArmyTree.id_of(ancestor))

## A box press: select only.
func select_unit(unit_id: int) -> void:
	if not ArmyTree.index(_units).has(unit_id):
		return
	_selected = unit_id
	_pending_new = {}
	_chooser = {}
	_reset_detail_state()
	_render()

func select_tab(tab: String) -> void:
	if not HudArmyVocab.TABS.has(tab):
		return
	_tab = tab
	_render()

func toggle_fold(unit_id: int) -> void:
	if not ArmyTree.index(_units).has(unit_id):
		return
	if _folds.has(unit_id):
		_folds.erase(unit_id)
	else:
		_folds[unit_id] = true
	_render()

## `+ New <size>`: the unit is made under `parent_id` (the selected unit) and the snapshot carries it back, where
## `_settle_pending_new` selects it.
func _on_ghost_pressed(parent_id: int) -> void:
	_pending_new = {"parent": parent_id, "known": _child_ids(parent_id)}
	_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_NEW, HudArmyVocab.PAYLOAD_UNIT: parent_id})

func _child_ids(parent_id: int) -> Array:
	var out: Array = []
	for unit in _units:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT)) == parent_id:
			out.append(ArmyTree.id_of(unit))
	return out

## Select the unit the player just added, on its Unit tab and with its branch open.
func _settle_pending_new() -> void:
	if _pending_new.is_empty():
		return
	if _selected != int(_pending_new["parent"]):
		_pending_new = {}
		return
	for id in _child_ids(int(_pending_new["parent"])):
		if (_pending_new["known"] as Array).has(id):
			continue
		_pending_new = {}
		_reveal(id)
		_selected = id
		_tab = HudArmyVocab.TAB_UNIT
		_chooser = {}
		_reset_detail_state()
		_centre_request = id
		return

## One step of the problem stepper (`+1` next, `-1` previous), in tree order: unfold the branch above the Squad, select
## it, centre the chart on it and show its Equipment.
func step_problem(delta: int) -> void:
	var problems := _problems()
	if problems.is_empty():
		return
	var count := problems.size()
	var next := (0 if delta > 0 else count - 1) if _problem_index < 0 else posmod(_problem_index + delta, count)
	_go_to_problem(problems, next)

## Equipment and supply problems first (tree order), then the leaders' (`ArmyReport.problems`).
func _problems() -> Array:
	return ArmyReport.problems(_units, _leadership.free_military_count() if _leadership != null else 0)

func _go_to_problem(problems: Array, index: int) -> void:
	_problem_index = index
	var id := ArmyTree.id_of(problems[index][ArmyLeadership.PROBLEM_UNIT])
	_reveal(id)
	_selected = id
	# A short or unsupplied Squad opens on its Equipment; a leader problem on its Unit tab.
	_tab = HudArmyVocab.TAB_EQUIPMENT if String(problems[index][ArmyLeadership.PROBLEM_TYPE]) == "" \
		else HudArmyVocab.TAB_UNIT
	_chooser = {}
	_reset_detail_state()
	_centre_request = id
	_render()

func _toggle_menu() -> void:
	_menu_open = not _menu_open
	_render()

func _start_rename() -> void:
	var unit: Dictionary = ArmyTree.index(_units).get(_selected, {})
	_renaming = true
	_menu_open = false
	_draft = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	_render()

func _save_rename(unit_name: String) -> void:
	_renaming = false
	_draft = ""
	if unit_name != "":
		_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RENAME, HudArmyVocab.PAYLOAD_UNIT: _selected,
			HudArmyVocab.PAYLOAD_NAME: unit_name})
	_render()

func _cancel_rename() -> void:
	_renaming = false
	_draft = ""
	_render()

## A command from the detail column. Move and Disband put the menu away.
func _on_detail_command(payload: Dictionary) -> void:
	if String(payload.get(HudArmyVocab.VERB_KEY, "")) == HudArmyVocab.VERB_RESIZE:
		_pending_wants[int(payload.get(HudArmyVocab.PAYLOAD_UNIT, 0))] = {
			"want": int(payload.get(HudArmyVocab.PAYLOAD_WARRIORS, 0)), "turn": _turn_now()}
	if [HudArmyVocab.VERB_MOVE, HudArmyVocab.VERB_DISBAND].has(String(payload.get(HudArmyVocab.VERB_KEY, ""))):
		_menu_open = false
	_relay(payload)
	_render()

# ---- March on… / Recall… / Send soldiers… -----------------------------------------------------------------

## Starts a send mode clean: any other mode, its picks, the Station… chooser and an armed map pick are dropped.
func _begin_send() -> void:
	_end_modes()
	_chooser = {}
	disarm_pick()

## **MARCH ON…**: the chart ticks who goes (`ArmySendPick.can_march`), the bar's button arms the map pick and the click on a
## band, an army or a site commits (`_commit_march`).
func open_march() -> void:
	_begin_send()
	_march = {"source": {}, "target_band": HudConst.NO_BAND_ID, "label": ""}
	_muster.preselect_default()
	_start_ticks(HudConst.NO_BAND_ID)

## **RECALL…**: the chart ticks the units that are away; the bar's button sends one `unit_recall` per leaf.
func open_recall() -> void:
	_begin_send()
	_recall = true
	_start_ticks(HudConst.NO_BAND_ID)

## **SEND SOLDIERS…** (#844): March aimed at a source another people works, named by `label`, with no map pick: the bar's
## Send emits one `unit_march … tile|herd` per ticked leaf and closes the view. `target_band` is a band of theirs the sim
## addresses the march to; `near_band` is our band nearest the place, whose soldiers start ticked.
func open_march_on_source(source: Dictionary, target_band: int, label: String, near_band: int = HudConst.NO_BAND_ID) -> void:
	_begin_send()
	_march = {"source": source, "target_band": target_band, "label": label}
	_muster.preselect_default()
	_start_ticks(near_band)

## What starts ticked, and the unit the view opens on: for a site the soldiers standing at `near_band`; else the selected unit's
## leaves when it is not the root and can go; else the only unit that can go; else nothing.
func _start_ticks(near_band: int) -> void:
	var ctx := _send_context()
	var root := ArmyTree.root_id(_units)
	var focus := HudArmyVocab.NO_UNIT
	var picked: Array = []
	if near_band != HudConst.NO_BAND_ID:
		for squad_variant in ArmyTree.squads_of_band(_units, near_band):
			var squad_id := ArmyTree.id_of(squad_variant)
			if ArmySendPick.pickable_leaves(_units, squad_id, ctx).is_empty():
				continue
			if focus == HudArmyVocab.NO_UNIT:
				focus = squad_id
			picked.append(squad_id)
	if picked.is_empty() and _selected != HudArmyVocab.NO_UNIT and _selected != root:
		picked = ArmySendPick.pickable_leaves(_units, _selected, ctx)
		if not picked.is_empty():
			focus = _selected
	if picked.is_empty():
		var all := ArmySendPick.pickable_leaves(_units, root, ctx)
		if all.size() == 1:
			picked = all
	for id in picked:
		_send_picks[int(id)] = true
	open_view(focus)

func _toggle_march_pick() -> void:
	if _send_picks.is_empty() or not _pick_arm.is_valid():
		return
	if _pick_is_armed():
		disarm_pick()
		_render()
		return
	_pick_arm.call(HudArmyVocab.PICK_MISSION_MARCH, _origin_band(), _commit_march)
	_render()

func _close_chooser() -> void:
	_chooser = {}
	_render()

func disarm_pick() -> void:
	if _pick_disarm.is_valid():
		_pick_disarm.call(HudArmyVocab.PICK_MISSION_MARCH)

## One `unit_march … tile|herd` per ticked leaf, with the muster the bar holds; the view then closes (it was opened only to
## pick who goes, and Shared sites is back on screen).
func _commit_source_march() -> void:
	for id in _send_picks:
		var payload := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_MARCH, HudArmyVocab.PAYLOAD_UNIT: int(id),
			HudArmyVocab.PAYLOAD_TARGET: int(_march["target_band"]),
			HudArmyVocab.PAYLOAD_SOURCE: _march["source"]}
		payload.merge(_muster.payload_for())
		_relay(payload)
	close()

## Whether the order of battle holds any Squad that can march (a people with none sends its lone band's war party).
func has_squads() -> bool:
	return not ArmyTree.squads_under(_units, ArmyTree.root_id(_units)).is_empty()

## A provider `(tile: Vector2i) -> {band, source, people}` for a source another people works where a reason to march stands.
var _source_provider: Callable = Callable()
## `(source, people, go: Callable)`: runs `go`, asking first when the march would break a deal (`WarnOffController.before_sending`).
var _source_gate: Callable = Callable()

func set_source_provider(provider: Callable, gate: Callable) -> void:
	_source_provider = provider
	_source_gate = gate

## The banner's subject: the people's box, standing on the first of its bands.
func _origin_band() -> Dictionary:
	var origin := {"name": String(ArmyTree.index(_units).get(ArmyTree.root_id(_units), {}).get(HudArmyVocab.UNIT_NAME_KEY, ""))}
	if _bands_provider.is_valid():
		for band_variant in _bands_provider.call():
			var band: Dictionary = band_variant
			origin["current_x"] = int(band.get("current_x", -1))
			origin["current_y"] = int(band.get("current_y", -1))
			break
	return origin

## What stands at a clicked tile that a march can go after: a sighted army in sight, else a band this people knows.
func _march_target_at(tile: Vector2i) -> Dictionary:
	var army := ArmyTree.sighted_in_sight_at(_sighted, tile)
	if not army.is_empty():
		return {"army": int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))}
	for target in _targets_provider.call() if _targets_provider.is_valid() else []:
		if (target as Dictionary).get("tile", Vector2i(-1, -1)) == tile:
			return {"band": int((target as Dictionary).get("band_id", HudConst.NO_BAND_ID))}
	# Order: army, camp, then a source another people works (on a camp's hex it is the camp).
	if _source_provider.is_valid():
		var source_target: Dictionary = _source_provider.call(tile)
		if not source_target.is_empty():
			return source_target
	return {}

## The map click. Answers `PICK_COMMITTED` when it found a target, else the refusal. A source passes the gate first; a player who
## says no there keeps the ticks and the send bar.
func _commit_march(target: Dictionary) -> String:
	var tile: Vector2i = target.get(TargetingController.PICK_TILE_KEY, Vector2i(-1, -1))
	var found := _march_target_at(tile)
	if found.is_empty():
		return HudArmyVocab.PICK_REFUSAL_MARCH
	if found.has("source"):
		_source_gate.call(found["source"], int(found["people"]), _send_march.bind(found))
	else:
		_send_march(found)
	return TargetingController.PICK_COMMITTED

## One `unit_march` / `unit_attack` per ticked leaf at `found` (`_march_target_at`'s answer).
func _send_march(found: Dictionary) -> void:
	for id in _send_picks:
		if found.has("army"):
			var attack := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK, HudArmyVocab.PAYLOAD_UNIT: int(id),
				HudArmyVocab.PAYLOAD_ENEMY: int(found["army"])}
			attack.merge(_muster.payload_for())
			_relay(attack)
		else:
			var payload := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_MARCH, HudArmyVocab.PAYLOAD_UNIT: int(id),
				HudArmyVocab.PAYLOAD_TARGET: int(found["band"])}
			if found.has("source"):
				payload[HudArmyVocab.PAYLOAD_SOURCE] = found["source"]
			payload.merge(_muster.payload_for())
			_relay(payload)
	_select_sent()
	_end_modes()
	_render()

## After a send, a unit that was sent is the one on show, on its Orders tab: that is where its order reads.
func _select_sent() -> void:
	if not _send_picks.has(_selected) and not _send_picks.is_empty():
		_selected = int(_send_picks.keys()[0])
		_reveal(_selected)
		_centre_request = _selected
	_tab = HudArmyVocab.TAB_ORDERS

## Where a unit's order points, as far as the player knows: the army's last sighting, the source, or the camp. `NO_TILE` for a
## unit at home, one walking home, and a target out of the player's knowledge.
func _target_tile_of(unit: Dictionary) -> Vector2i:
	if not HudArmyVocab.is_away(unit) or String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, "")) == HudArmyVocab.STATUS_RETURNING:
		return NO_TILE
	var enemy := int(unit.get(HudArmyVocab.UNIT_TARGET_UNIT_KEY, 0))
	if enemy != 0:
		for army: Dictionary in _sighted:
			if int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == enemy:
				return Vector2i(int(army.get("x", NO_TILE.x)), int(army.get("y", NO_TILE.y)))
		return NO_TILE
	if HudArmyVocab.has_target_source(unit):
		return _source_tile_provider.call(unit["target_source"]) if _source_tile_provider.is_valid() else NO_TILE
	for target: Dictionary in _targets_provider.call() if _targets_provider.is_valid() else []:
		if int(target.get("band_id", HudConst.NO_BAND_ID)) == int(unit.get(HudArmyVocab.UNIT_TARGET_BAND_KEY, 0)):
			return target.get("tile", NO_TILE)
	return NO_TILE

## The view covers the middle of the map, so it closes before the map moves there.
func _show_place(tile: Vector2i) -> void:
	close()
	place_requested.emit(tile)

## **STATION…** (issue #983): the band chooser for the selected unit, in the detail column's place. One `unit_station` on
## confirm; the unit and every unit under it walk together (the sim spreads the order over the leaves).
func _open_station_chooser() -> void:
	var unit: Dictionary = ArmyTree.index(_units).get(_selected, {})
	# A headquarters is asked where it stands on the sheet; the map card asks the order of battle for a Squad's camp.
	if _leadership != null and ArmyLeadership.has_hq(unit):
		_leadership.open_station(_selected, {"bands": _slices_now(), "distance": _distance,
			"rows": ArmyStation.chooser_rows(_units, _selected, _slices_now(), _station_walks)})
		return
	if _map.is_open():
		open_view(_selected)
	if not ArmyStation.offers_station(_units, unit):
		return
	_chooser = {"mode": HudArmyVocab.CHOOSER_MODE_STATION, "unit": _selected, "band": HudArmyVocab.NO_STATION_PICK}
	_reset_detail_state()
	_render()

func _on_station_pick(band_id: int) -> void:
	if String(_chooser.get("mode", "")) != HudArmyVocab.CHOOSER_MODE_STATION:
		return
	_chooser["band"] = band_id
	_render()

## Station: the one `unit_station`.
func _on_chooser_confirmed() -> void:
	if String(_chooser.get("mode", "")) != HudArmyVocab.CHOOSER_MODE_STATION:
		return
	var band := int(_chooser.get("band", HudArmyVocab.NO_STATION_PICK))
	if band != HudArmyVocab.NO_STATION_PICK:
		_send_station(int(_chooser.get("unit", HudArmyVocab.NO_UNIT)), band)
	_chooser = {}
	_render()

## A command from the surfaces: stamp the faction and hand it on. The unit list is not edited here -- the
## next `army` section carries the result.
func _relay(payload: Dictionary) -> void:
	var stamped := payload.duplicate()
	stamped["faction"] = HudConst.PLAYER_FACTION_ID
	unit_order_requested.emit(stamped)

# ---- rendering -------------------------------------------------------------------------------------------

func _render() -> void:
	if _panel != null and is_instance_valid(_panel) and not _panel.is_queued_for_deletion():
		_panel.render({"units": _units, "learning": _learning, "item_names": _item_names, "bands": _band_slices})
	if not is_open():
		return
	_settle_send()
	_view.render(_model())
	if _centre_request != HudArmyVocab.NO_UNIT:
		_view.chart().request_centre(_centre_request)
		_centre_request = HudArmyVocab.NO_UNIT
	_view.focus_muster_field()

func _turn_now() -> int:
	return int(_turn_provider.call()) if _turn_provider.is_valid() else 0

## Drop a pending want once the snapshot carries it, or once the turn has moved past the press.
func _settle_pending_wants() -> void:
	var by_id := ArmyTree.index(_units)
	for id in _pending_wants.keys():
		var unit: Dictionary = by_id.get(id, {})
		var pending: Dictionary = _pending_wants[id]
		if unit.is_empty() or int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, -1)) == int(pending["want"]) \
				or _turn_now() != int(pending["turn"]):
			_pending_wants.erase(id)

## The units with the player's own pending wants laid over them, so the chart and the column both show the press.
func _shown_units() -> Array:
	if _pending_wants.is_empty():
		return _units
	var out: Array = []
	for unit_variant in _units:
		var unit: Dictionary = unit_variant
		var id := ArmyTree.id_of(unit)
		if _pending_wants.has(id):
			unit = unit.duplicate()
			unit[HudArmyVocab.UNIT_SOLDIERS_WANT_KEY] = int(_pending_wants[id]["want"])
		out.append(unit)
	return out

## The selected unit's live battle group (`{id, group}`), `{}` when it is in none.
func _battle_of_selected() -> Dictionary:
	if not _battle_group_provider.is_valid() or _selected == HudArmyVocab.NO_UNIT:
		return {}
	return _battle_group_provider.call(_selected)

func _model() -> Dictionary:
	if _targets_provider.is_valid():
		_targets = _targets_provider.call()
	_band_slices = _slices_now()
	return {
		"bands": _band_slices, "station_walks": _station_walks, "units": _shown_units(), "folds": _folds, "selected": _selected, "tab": _tab,
		"item_names": _item_names, "chooser": _chooser, "learning": _learning, "problem_index": _problem_index,
		"turn": int(_turn_provider.call()) if _turn_provider.is_valid() else 0, "menu_open": _menu_open, "renaming": _renaming, "draft": _draft, "leadership": _leadership,
		"distance": _distance, "problems": _problems(),
		"help": _help, "attack": _attack, "march": _march, "recall": _recall, "armed": _pick_is_armed(), "attack_walks": _attack_walks,
		"attack_target": _sighted_army(int(_attack.get("enemy", 0))), "send_picks": _send_picks,
		"muster": _muster.model(), "battle": _battle_of_selected(),
		"target_tile": _target_tile_of(ArmyTree.index(_units).get(_selected, {})),
		"threatened": ArmyStation.threatened_camps(_sighted, _bands_provider.call() if _bands_provider.is_valid() else []),
	}

## **A FRESH SUMMARY FOR THE FACTION PAGE'S ARMY ZONE.** The Band/City panel owns and frees its zones on every render,
## so each call builds a new one and the controller keeps the latest; the old one is freed with its zone.
func build_zone() -> OrderOfBattlePanel:
	_panel = OrderOfBattlePanel.new()
	_panel.open_requested.connect(open_view)
	_panel.knowledge_requested.connect(func() -> void: knowledge_requested.emit())
	_panel.render({"units": _units, "learning": _learning, "item_names": _item_names, "bands": _band_slices})
	return _panel
