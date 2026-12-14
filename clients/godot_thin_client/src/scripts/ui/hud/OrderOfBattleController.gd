class_name OrderOfBattleController
extends RefCounted

## **THE ORDER OF BATTLE CLUSTER** (`docs/plan_battles.md`, "The order of battle") -- the controller half
## of `OrderOfBattlePanel`: it holds the `army` section the server sent, the VIEW state (which unit the
## chart is centred on, which is selected, the tab, the draft form) and turns the panel's intents into
## `unit_order_requested` payloads. `HudLayer` holds one as `_order_of_battle`, keeps thin delegators for the
## entry points `Main` reaches by name, and RELAYS the one signal so `Main` can spell the command.
##
## **THE PANEL LIVES ON THE FACTION PAGE** (issue #968): it is the content of the page's `army` zone, not a floating
## card. `BandPanelController` asks `build_zone()` for a fresh panel on every faction-page render (the Band/City
## panel owns and frees its zones), and `open()` asks the page to show that zone (`zone_requested`). A state change
## re-renders the CURRENT panel in place, so a click never rebuilds the page.
##
## **THE PANEL IS REBUILT ONLY WHEN THE LIST MOVED.** The server re-sends the whole `army` section on
## change, and a rebuild would drop the text typed into the draft or rename field, so an identical list
## is ignored (`Array ==` is a deep compare).

## One `HudArmyVocab.VERB_*` command: `{ verb, faction, ...fields }`, spelled by `Main.format_unit_order`.
signal unit_order_requested(payload: Dictionary)
## `open()` was called (the B key, the tribe page's guard link): the faction page should show its army zone.
signal zone_requested
## `close()` was called: the faction page may leave its army zone (the narrow shell goes back to Work).
signal zone_released

var _host: Node = null
var _stage: StageController = null
var _panel: OrderOfBattlePanel = null
var _units: Array = []
## The player asked for the zone (`open()`) and has not put it away (`close()`). The zone itself lives and dies with
## the faction page's render; this is the player's intent.
var _wanted: bool = false
var _item_names: Dictionary = {}
var _focus: int = HudArmyVocab.NO_UNIT
var _selected: int = HudArmyVocab.NO_UNIT
var _tab: String = HudArmyVocab.TAB_ORDERS
var _view: String = HudArmyVocab.VIEW_DETAIL
## The "Who marches?" / "Who comes home?" chooser: `{}` when shut, else `{mode, picked, target, food}`.
var _chooser: Dictionary = {}
## The bands of other peoples this people knows: a `Callable() -> Array` of `[{band_id, label, tile}]`, set by the
## HUD (`HudBandLaborState.known_foreign_bands`). A march's map click resolves its tile against them;
## `refresh_targets` re-renders on change.
var _targets_provider: Callable = Callable()
var _targets: Array = []
## The band cohorts: a `Callable() -> Array` of the viewer's bands (`HudBandLaborState.player_bands`), and the slice
## each Squad's stepper note reads, `{band_id: {name, working_age}}`, held to skip a no-op re-render.
var _bands_provider: Callable = Callable()
var _band_slices: Dictionary = {}
## The snapshot's `army_learning` (`{learned_word, next_word, battles_to_next, ...}`).
var _learning: Dictionary = {}
## The armies of other peoples the viewer's people has sighted (`ArmySection.sighted`), a whole-section
## replace, and the attack picker an army-sighted row's `Attack` button opens.
var _sighted: Array = []
var _picker: AttackPickerPanel = null
var _picker_enemy: int = 0
var _picker_near_unit: int = 0
var _picker_near_band: int = 0
## The map pick's three seams, set by the HUD (`TargetingController`): arm `(mission, band, commit)`, ask whether
## one is armed `(mission) -> bool`, and take it down.
var _pick_arm: Callable = Callable()
var _pick_armed: Callable = Callable()
var _pick_disarm: Callable = Callable()

func setup(host: Node, stage: StageController) -> void:
	_host = host
	_stage = stage

func set_targets_provider(provider: Callable) -> void:
	_targets_provider = provider

## A roster or connection update may have changed who the people knows: re-render only if the list moved.
func refresh_targets() -> void:
	if not is_open() or not _targets_provider.is_valid():
		return
	var latest: Array = _targets_provider.call()
	if latest != _targets:
		_render()

## The sighted set: re-render the chart's pickers, and keep the attack picker honest (an army that left
## sight closes it, since the sim would refuse the order).
func update_sighted(list: Variant) -> void:
	if not (list is Array) or list == _sighted:
		return
	_sighted = list
	_render()
	if _picker_open():
		if _sighted_army(_picker_enemy).is_empty():
			close_attack_picker()
		else:
			_render_picker()

## One army row per people on one hex (`ArmyTree.armies_on_tile`): the tile panel's rows and the map's re-click stops.
func armies_at(x: int, y: int) -> Array:
	return ArmyTree.armies_on_tile(_units, _sighted, x, y)

## The units on one hex (`ArmyTree.units_on_tile`): my own placed units and the sighted armies of other peoples.
func units_at(x: int, y: int) -> Array:
	return ArmyTree.units_on_tile(_units, _sighted, x, y)

## Open the chart on `unit_id`: focused under its parent (so the box is on screen), the unit selected.
func show_unit(unit_id: int) -> void:
	open()
	focus_unit(ArmyTree.focus_target(_units, unit_id))
	select_unit(unit_id)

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

# ---- the attack picker -------------------------------------------------------------------------------------

## An army-sighted row's `Attack`: open the picker for `enemy_unit`, `near_unit` (else `near_band`'s home guard)
## preselected.
func open_attack_picker(enemy_unit: int, near_unit: int, near_band: int) -> void:
	if _sighted_army(enemy_unit).is_empty():
		return
	_picker_enemy = enemy_unit
	_picker_near_unit = near_unit
	_picker_near_band = near_band
	_render_picker()

func close_attack_picker() -> void:
	# A picker held on the stage leaves through it, which runs this again as its closer.
	if _stage.is_open(HudStageVocab.ID_ATTACK_PICKER):
		_stage.close(HudStageVocab.ID_ATTACK_PICKER)
		return
	_picker_enemy = 0
	if _picker != null and is_instance_valid(_picker):
		_picker.dismiss()

func attack_picker() -> AttackPickerPanel:
	return _picker

func _picker_open() -> bool:
	return _picker_enemy != 0 and _picker != null and is_instance_valid(_picker) and _picker.is_open()

func _render_picker() -> void:
	if _picker_enemy == 0:
		return
	if _picker == null or not is_instance_valid(_picker):
		_picker = AttackPickerPanel.new()
		_picker.centre_vertically = true
		_host.add_child(_picker)
		_picker.closed.connect(close_attack_picker)
		_picker.attack_confirmed.connect(_on_attack_confirmed)
	# A re-render of a held picker (a sighted update) refreshes it where it is; it does not bring it forward.
	if not _stage.is_open(HudStageVocab.ID_ATTACK_PICKER):
		_stage.show_work(HudStageVocab.ID_ATTACK_PICKER, _picker, HudStageVocab.TITLE_ATTACK_PICKER, close_attack_picker)
	var candidates := ArmyTree.attack_candidates(_units)
	var pre := _picker_near_unit
	var ids: Array = candidates.map(func(u: Dictionary) -> int: return int(u.get(HudArmyVocab.UNIT_ID_KEY, 0)))
	if not ids.has(pre):
		pre = HudArmyVocab.NO_UNIT
		for squad_variant in ArmyTree.squads_of_band(_units, _picker_near_band):
			if ids.has(ArmyTree.id_of(squad_variant)):
				pre = ArmyTree.id_of(squad_variant)
				break
	var army := _sighted_army(_picker_enemy)
	var heading := HudArmyVocab.ATTACK_HEADING_UNKNOWN
	if not army.is_empty():
		heading = HudArmyVocab.ATTACK_HEADING_FORMAT % [String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
			int(army.get(HudArmyVocab.SIGHTED_SIZE_KEY, 0))]
	_picker.render({
		AttackPickerPanel.PAYLOAD_ENEMY: _picker_enemy,
		AttackPickerPanel.PAYLOAD_HEADING: heading,
		AttackPickerPanel.PAYLOAD_CANDIDATES: candidates,
		AttackPickerPanel.PAYLOAD_PRESELECTED: pre,
	})

func _on_attack_confirmed(unit_id: int, enemy_unit: int) -> void:
	if unit_id == HudArmyVocab.NO_UNIT or enemy_unit == 0:
		return
	_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK, HudArmyVocab.PAYLOAD_UNIT: unit_id,
		HudArmyVocab.PAYLOAD_ENEMY: enemy_unit})
	close_attack_picker()

func set_pick_hooks(arm: Callable, armed: Callable, disarm: Callable) -> void:
	_pick_arm = arm
	_pick_armed = armed
	_pick_disarm = disarm

## The pick was armed or taken down (a click, Esc, another verb): the chooser's button says which.
func refresh_pick_state() -> void:
	if not _chooser.is_empty():
		_render()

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
	_settle_view()
	_render()

## The snapshot's `army_learning`: what the people has learned of army size, and the battles to the next word.
func update_learning(learning: Variant) -> void:
	if not (learning is Dictionary) or learning == _learning:
		return
	_learning = learning
	_render()

## Keep the chart on units that still exist; fall back to the root when one is gone.
func _settle_view() -> void:
	var by_id := ArmyTree.index(_units)
	var root := ArmyTree.root_id(_units)
	if not by_id.has(_focus):
		_focus = root
	if not by_id.has(_selected):
		_selected = _focus
	if _units.is_empty():
		_chooser = {}

# ---- opening and closing -------------------------------------------------------------------------------

## The guard link, a tribe page or the hotkey. Opens on the people's box (the root), on the faction page's army zone.
func open() -> void:
	_wanted = true
	_settle_view()
	zone_requested.emit()
	_render()

## The B key: opens the zone on the faction page, or puts it away when it is already up.
func toggle() -> void:
	if is_open():
		close()
	else:
		open()

func close() -> void:
	_wanted = false
	_chooser = {}
	disarm_pick()
	zone_released.emit()

## True while the faction page holds the zone and it is on screen.
func is_open() -> bool:
	return _wanted and _panel != null and is_instance_valid(_panel) and _panel.is_open()

func panel() -> OrderOfBattlePanel:
	return _panel

## The army section's units, as last received.
func units() -> Array:
	return _units

func focus_id() -> int:
	return _focus

func selected_id() -> int:
	return _selected

func current_tab() -> String:
	return _tab

func reset_world_state() -> void:
	_sighted = []
	close_attack_picker()
	_units = []
	_focus = HudArmyVocab.NO_UNIT
	_selected = HudArmyVocab.NO_UNIT
	_tab = HudArmyVocab.TAB_ORDERS
	_chooser = {}
	_learning = {}
	_wanted = false
	disarm_pick()

# ---- view state, driven by the panel's intents -----------------------------------------------------------

func select_unit(unit_id: int) -> void:
	if unit_id == _selected or not ArmyTree.index(_units).has(unit_id):
		return
	_selected = unit_id
	_chooser = {}
	_render()

func focus_unit(unit_id: int) -> void:
	if not ArmyTree.index(_units).has(unit_id):
		return
	_focus = unit_id
	_selected = unit_id
	_chooser = {}
	_render()

## A box press: in Overview it opens that unit in Detail; in Detail it only selects.
func _on_select(unit_id: int) -> void:
	if _view == HudArmyVocab.VIEW_OVERVIEW:
		_on_overview_pressed(unit_id)
	else:
		select_unit(unit_id)

func select_tab(tab: String) -> void:
	if not HudArmyVocab.TABS.has(tab):
		return
	_tab = tab
	_render()

func _show_leader(unit_id: int) -> void:
	if ArmyTree.index(_units).has(unit_id):
		_selected = unit_id
	_tab = HudArmyVocab.TAB_LEADER
	_chooser = {}
	_render()

func set_view(view: String) -> void:
	if not HudArmyVocab.VIEWS.has(view) or view == _view:
		return
	_view = view
	_render()

## A box in the Overview was pressed: show that unit in Detail.
func _on_overview_pressed(unit_id: int) -> void:
	_view = HudArmyVocab.VIEW_DETAIL
	focus_unit(ArmyTree.focus_target(_units, unit_id))
	select_unit(unit_id)
	_render()

func view() -> String:
	return _view

func chooser() -> Dictionary:
	return _chooser

# ---- March on… / Recall… ----------------------------------------------------------------------------------

func _open_chooser(mode: String) -> void:
	var picked: Dictionary = {}
	for squad in ArmyTree.squads_under(_units, ArmyTree.root_id(_units)):
		if OrderOfBattleRoot.squad_can_act(squad, mode):
			picked[ArmyTree.id_of(squad)] = true
	_chooser = {"mode": mode, "picked": picked, "food": ""}
	_render()

func _on_chooser_toggled(ids: Array, on: bool) -> void:
	var picked: Dictionary = _chooser.get("picked", {})
	for id in ids:
		if on:
			picked[int(id)] = true
		else:
			picked.erase(int(id))
	_chooser["picked"] = picked
	_render()

func _on_chooser_food(text: String) -> void:
	_chooser["food"] = text

func _close_chooser() -> void:
	_chooser = {}
	disarm_pick()
	_render()

func disarm_pick() -> void:
	if _pick_disarm.is_valid():
		_pick_disarm.call(HudArmyVocab.PICK_MISSION_MARCH)

## **THE TARGET IS PICKED ON THE MAP.** The pick button arms the verb pick for the ticked Squads; the click on a
## band or an army commits (`_commit_march`), and a click on nothing posts a refusal and leaves the pick armed.
func _on_chooser_pick() -> void:
	if _chooser.is_empty() or Dictionary(_chooser.get("picked", {})).is_empty() or not _pick_arm.is_valid():
		return
	if _pick_armed.is_valid() and bool(_pick_armed.call(HudArmyVocab.PICK_MISSION_MARCH)):
		disarm_pick()
		_render()
		return
	_pick_arm.call(HudArmyVocab.PICK_MISSION_MARCH, _origin_band(), _commit_march)
	_render()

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
	for army in _targetable():
		if int((army as Dictionary).get("x", -1)) == tile.x and int((army as Dictionary).get("y", -1)) == tile.y:
			return {"army": int((army as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))}
	for target in _targets_provider.call() if _targets_provider.is_valid() else []:
		if (target as Dictionary).get("tile", Vector2i(-1, -1)) == tile:
			return {"band": int((target as Dictionary).get("band_id", HudConst.NO_BAND_ID))}
	return {}

## The map click: one `unit_march` / `unit_attack` per ticked Squad. Answers `PICK_COMMITTED` when the orders went, else the refusal.
func _commit_march(target: Dictionary) -> String:
	var tile: Vector2i = target.get(TargetingController.PICK_TILE_KEY, Vector2i(-1, -1))
	var found := _march_target_at(tile)
	if found.is_empty():
		return HudArmyVocab.PICK_REFUSAL_MARCH
	var food_text := String(_chooser.get("food", "")).strip_edges()
	var food := int(food_text) if food_text.is_valid_int() else 0
	for id in _chooser.get("picked", {}):
		if found.has("army"):
			_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_ATTACK, HudArmyVocab.PAYLOAD_UNIT: int(id),
				HudArmyVocab.PAYLOAD_ENEMY: int(found["army"])})
		else:
			var payload := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_MARCH, HudArmyVocab.PAYLOAD_UNIT: int(id),
				HudArmyVocab.PAYLOAD_TARGET: int(found["band"])}
			if food > 0:
				payload[HudArmyVocab.PAYLOAD_FOOD] = food
			_relay(payload)
	_chooser = {}
	_render()
	return TargetingController.PICK_COMMITTED

## Recall: one `unit_recall` per ticked Squad.
func _on_chooser_confirmed() -> void:
	for id in _chooser.get("picked", {}):
		_relay({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RECALL, HudArmyVocab.PAYLOAD_UNIT: int(id)})
	_chooser = {}
	_render()

## A command from the panel: stamp the faction and hand it on. The unit list is not edited here -- the
## next `army` section carries the result.
func _relay(payload: Dictionary) -> void:
	var stamped := payload.duplicate()
	stamped["faction"] = HudConst.PLAYER_FACTION_ID
	unit_order_requested.emit(stamped)

# ---- rendering -------------------------------------------------------------------------------------------

func _render() -> void:
	if _panel == null or not is_instance_valid(_panel) or _panel.is_queued_for_deletion():
		return
	_panel.render(_model())

func _model() -> Dictionary:
	if _targets_provider.is_valid():
		_targets = _targets_provider.call()
	_band_slices = _slices_now()
	var chooser := _chooser.duplicate()
	if not chooser.is_empty():
		chooser["armed"] = _pick_armed.is_valid() and bool(_pick_armed.call(HudArmyVocab.PICK_MISSION_MARCH))
	return {
		"bands": _band_slices,
		"sighted": _targetable(),
		"units": _units, "focus": _focus, "selected": _selected, "tab": _tab,
		"item_names": _item_names, "view": _view, "chooser": chooser, "learning": _learning,
	}

## **A FRESH PANEL FOR THE FACTION PAGE'S ARMY ZONE.** The Band/City panel owns and frees its zones on every render,
## so each call builds a new one and the controller keeps the latest; the old one is freed with its zone.
func build_zone() -> OrderOfBattlePanel:
	_panel = OrderOfBattlePanel.new()
	_panel.select_requested.connect(_on_select)
	_panel.focus_requested.connect(focus_unit)
	_panel.tab_requested.connect(select_tab)
	_panel.leader_requested.connect(_show_leader)
	_panel.command_requested.connect(_relay)
	_panel.view_requested.connect(set_view)
	_panel.march_requested.connect(func() -> void: _open_chooser(HudArmyVocab.CHOOSER_MODE_MARCH))
	_panel.recall_requested.connect(func() -> void: _open_chooser(HudArmyVocab.CHOOSER_MODE_RECALL))
	_panel.chooser_toggled.connect(_on_chooser_toggled)
	_panel.chooser_pick_requested.connect(_on_chooser_pick)
	_panel.chooser_food_edited.connect(_on_chooser_food)
	_panel.chooser_confirmed.connect(_on_chooser_confirmed)
	_panel.chooser_cancelled.connect(_close_chooser)
	_panel.render(_model())
	return _panel
