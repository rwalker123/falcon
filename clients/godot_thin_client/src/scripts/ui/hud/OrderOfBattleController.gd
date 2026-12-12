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
