class_name OrderOfBattleController
extends RefCounted

## **THE ORDER OF BATTLE CLUSTER** (`docs/plan_battles.md`, "The order of battle") -- the controller half
## of `OrderOfBattlePanel`: it holds the `army` section the server sent, the VIEW state (which unit the
## chart is centred on, which is selected, the tab, the draft form) and turns the panel's intents into
## `unit_order_requested` payloads. Built on the `BattleController` idiom: `HudLayer` holds one as
## `_order_of_battle`, hands it a HOST `Node` and the floating room, keeps thin delegators for the
## entry points `Main` reaches by name, and RELAYS the one signal so `Main` can spell the command.
##
## **THE PANEL IS REBUILT ONLY WHEN THE LIST MOVED.** The server re-sends the whole `army` section on
## change, and a rebuild would drop the text typed into the draft or rename field, so an identical list
## is ignored (`Array ==` is a deep compare).

## One `HudArmyVocab.VERB_*` command: `{ verb, faction, ...fields }`, spelled by `Main.format_unit_order`.
signal unit_order_requested(payload: Dictionary)
## The Home guard's "Militia when attacked" was picked: `{ faction, band_id, militia }`, spelled by
## `Main.format_warrior_settings` -- the band's own setting, not a unit's order.
signal warrior_settings_requested(payload: Dictionary)
## The panel was closed by the player.
signal order_of_battle_closed

var _host: Node = null
var _room_bounds: Control = null
var _overlay_room: Control = null
var _panel: OrderOfBattlePanel = null
var _units: Array = []
var _item_names: Dictionary = {}
var _open: bool = false
var _focus: int = HudArmyVocab.NO_UNIT
var _selected: int = HudArmyVocab.NO_UNIT
var _tab: String = HudArmyVocab.TAB_ORDERS
var _draft_open: bool = false
var _draft_warriors: int = 1
var _draft_name: String = ""
## The "March on…" picker's source: a `Callable() -> Array` of `[{band_id, label}]`, set by the HUD
## (`HudBandLaborState.known_foreign_bands`). Re-asked at render; `refresh_targets` re-renders on change.
var _targets_provider: Callable = Callable()
var _targets: Array = []
## The band cohorts' militia state: a `Callable() -> Array` of the viewer's bands (`HudBandLaborState.player_bands`),
## and the slice of each band the Home guard's militia rows read, `{band_id: {...}}`, held to skip a no-op re-render.
var _bands_provider: Callable = Callable()
var _band_slices: Dictionary = {}
## The armies of other peoples the viewer's people has sighted (`ArmySection.sighted`), a whole-section
## replace, and the attack picker an army-sighted row's `Attack` button opens.
var _sighted: Array = []
var _picker: AttackPickerPanel = null
var _picker_enemy: int = 0
var _picker_near_unit: int = 0
var _picker_near_band: int = 0
## The card this panel sits BELOW, a `Callable() -> Control` set by the HUD (the battle panel, so a player who
## opens the chart mid-battle sees both). A callable rather than a reference: the two controllers never hold each other.
var _stack_below_provider: Callable = Callable()

func setup(host: Node, room_bounds: Control = null, overlay_room: Control = null) -> void:
	_host = host
	_room_bounds = room_bounds
	_overlay_room = overlay_room

func set_targets_provider(provider: Callable) -> void:
	_targets_provider = provider

## A roster or connection update may have changed who the people knows: re-render only if the list moved.
func refresh_targets() -> void:
	if not _open or not _targets_provider.is_valid():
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
		_picker.room_bounds = _room_bounds
		_picker.overlay_room = _overlay_room
		_host.add_child(_picker)
		_picker.closed.connect(close_attack_picker)
		_picker.attack_confirmed.connect(_on_attack_confirmed)
	var candidates := ArmyTree.attack_candidates(_units)
	var pre := _picker_near_unit
	var ids: Array = candidates.map(func(u: Dictionary) -> int: return int(u.get(HudArmyVocab.UNIT_ID_KEY, 0)))
	if not ids.has(pre):
		var home := ArmyTree.home_unit(_units, _picker_near_band)
		pre = int(home.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	var army := _sighted_army(_picker_enemy)
	var heading := HudArmyVocab.ATTACK_HEADING_UNKNOWN
	if not army.is_empty():
		heading = HudArmyVocab.ATTACK_HEADING_FORMAT % [String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
			int(army.get(HudArmyVocab.SIGHTED_SIZE_KEY, 0))]
	_picker.stack_below = _panel if (_panel != null and is_instance_valid(_panel) and _panel.visible) else null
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

func set_stack_below_provider(provider: Callable) -> void:
	_stack_below_provider = provider

## The card above this one appeared, changed size or went: re-place under it.
func refit_under_sibling() -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	_apply_stack_below()
	if is_open():
		_panel.refit()

func _apply_stack_below() -> void:
	_panel.stack_below = _stack_below_provider.call() if _stack_below_provider.is_valid() else null

func set_bands_provider(provider: Callable) -> void:
	_bands_provider = provider

## A snapshot may have moved a band's militia call or muster: re-render only if a slice changed.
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
			HudBattleVocab.MILITIA_CALL_KEY: String(band.get(HudBattleVocab.MILITIA_CALL_KEY, HudBattleVocab.MILITIA_CALL_NONE)),
			HudBattleVocab.MILITIA_TOE_KEY: band.get(HudBattleVocab.MILITIA_TOE_KEY, []),
			HudBattleVocab.MILITIA_SHORT_KEY: int(band.get(HudBattleVocab.MILITIA_SHORT_KEY, 0)),
			HudBattleVocab.MILITIA_SKILL_TIER_KEY: String(band.get(HudBattleVocab.MILITIA_SKILL_TIER_KEY, HudBattleVocab.SKILL_RAW)),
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

## Keep the chart on units that still exist; fall back to the root when one is gone.
func _settle_view() -> void:
	var by_id := ArmyTree.index(_units)
	var root := ArmyTree.root_id(_units)
	if not by_id.has(_focus):
		_focus = root
	if not by_id.has(_selected):
		_selected = _focus
	if _selected_kind() != HudArmyVocab.KIND_DRAFTED and _selected_kind() != HudArmyVocab.KIND_HOME \
			and _selected_kind() != HudArmyVocab.KIND_BAND:
		_draft_open = false

func _selected_kind() -> String:
	return String((ArmyTree.index(_units).get(_selected, {}) as Dictionary).get(HudArmyVocab.UNIT_KIND_KEY, ""))

# ---- opening and closing -------------------------------------------------------------------------------

## The Warrior card's link (`{band_id}`) or the hotkey (no band). A second press on the link of the band
## the chart is already centred on closes the panel.
func open(band_id: int = HudConst.NO_BAND_ID) -> void:
	var target := ArmyTree.band_unit(_units, band_id) if band_id != HudConst.NO_BAND_ID else {}
	if not target.is_empty():
		var target_id := int(target.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
		if _open and _focus == target_id:
			close()
			return
		_focus = target_id
		_selected = target_id
		_draft_open = false
	_open = true
	_settle_view()
	_render()

func toggle() -> void:
	if _open:
		close()
	else:
		open()

func close() -> void:
	_open = false
	if _panel != null and is_instance_valid(_panel):
		_panel.dismiss()
	order_of_battle_closed.emit()

func is_open() -> bool:
	return _open and _panel != null and is_instance_valid(_panel) and _panel.is_open()

func panel() -> OrderOfBattlePanel:
	return _panel

func focus_id() -> int:
	return _focus

func selected_id() -> int:
	return _selected

func current_tab() -> String:
	return _tab

func refit_room() -> void:
	if is_open():
		_panel.refit()

func reset_world_state() -> void:
	_sighted = []
	close_attack_picker()
	_units = []
	_focus = HudArmyVocab.NO_UNIT
	_selected = HudArmyVocab.NO_UNIT
	_tab = HudArmyVocab.TAB_ORDERS
	_draft_open = false
	_draft_name = ""
	if _open:
		close()

# ---- view state, driven by the panel's intents -----------------------------------------------------------

func select_unit(unit_id: int) -> void:
	if unit_id == _selected or not ArmyTree.index(_units).has(unit_id):
		return
	_selected = unit_id
	_draft_open = false
	_render()

func focus_unit(unit_id: int) -> void:
	if not ArmyTree.index(_units).has(unit_id):
		return
	_focus = unit_id
	_selected = unit_id
	_draft_open = false
	_render()

func select_tab(tab: String) -> void:
	if not HudArmyVocab.TABS.has(tab):
		return
	_tab = tab
	_render()

func _show_leader(unit_id: int) -> void:
	if ArmyTree.index(_units).has(unit_id):
		_selected = unit_id
	_tab = HudArmyVocab.TAB_LEADER
	_draft_open = false
	_render()

func _toggle_draft(open_form: bool) -> void:
	_draft_open = open_form
	if not open_form:
		_draft_name = ""
		_draft_warriors = 1
	_render()

func _edit_draft(warriors: int, draft_name: String) -> void:
	_draft_warriors = warriors
	_draft_name = draft_name

## A command from the panel: stamp the faction and hand it on. The unit list is not edited here -- the
## next `army` section carries the result.
func _relay(payload: Dictionary) -> void:
	var stamped := payload.duplicate()
	stamped["faction"] = HudConst.PLAYER_FACTION_ID
	unit_order_requested.emit(stamped)

func _on_militia_requested(band_id: int, call: String) -> void:
	var slice: Dictionary = _band_slices.get(band_id, {})
	warrior_settings_requested.emit({
		"faction": int(slice.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": band_id,
		"militia": call,
	})

# ---- rendering -------------------------------------------------------------------------------------------

func _render() -> void:
	if not _open:
		return
	_ensure_panel()
	if _targets_provider.is_valid():
		_targets = _targets_provider.call()
	_band_slices = _slices_now()
	_panel.render({
		"march_targets": _targets,
		"bands": _band_slices,
		"sighted": _targetable(),
		"units": _units, "focus": _focus, "selected": _selected, "tab": _tab,
		"item_names": _item_names, "draft_open": _draft_open,
		"draft_warriors": _draft_warriors, "draft_name": _draft_name,
	})

func _ensure_panel() -> void:
	if _panel != null and is_instance_valid(_panel):
		return
	_panel = OrderOfBattlePanel.new()
	_panel.room_bounds = _room_bounds
	_panel.overlay_room = _overlay_room
	_apply_stack_below()
	_host.add_child(_panel)
	_panel.closed.connect(close)
	_panel.select_requested.connect(select_unit)
	_panel.focus_requested.connect(focus_unit)
	_panel.tab_requested.connect(select_tab)
	_panel.leader_requested.connect(_show_leader)
	_panel.draft_toggled.connect(_toggle_draft)
	_panel.draft_edited.connect(_edit_draft)
	_panel.command_requested.connect(_relay)
	_panel.militia_requested.connect(_on_militia_requested)
