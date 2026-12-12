class_name BattleController
extends RefCounted

## **THE BATTLES CLUSTER** (`docs/plan_battles.md`) -- the controller half of `BattlePanel` and
## `ToePanel`: it owns both card nodes, holds the battles the server has sent, decides which one the
## battle panel shows, and turns the panels' signals into the `battle_order` commands.
##
## Built on the `CraftingPanelController` idiom: `HudLayer` holds one as `_battles`, hands it the shared
## `HudBandLaborState` BY REFERENCE, a HOST `Node` and the floating room, keeps thin delegators for the
## entry points reached by name, and RELAYS this controller's two signals onto its own so `Main` can
## format the command and end the event dock's battle focus. The Warrior card's TOE link reaches
## `open_toe` through `HudLayer`'s wiring, so the two controllers never hold each other.
##
## **THE SERVER SENDS A SETTLED BATTLE FOR EXACTLY ONE FRAME**, so this controller keeps the last
## state of every battle it has seen: a battle that vanishes after carrying an outcome stays up, with
## that outcome in the header, until the player closes the panel. A battle that vanishes WITHOUT an
## outcome (a rollback, a new world) is dropped and the panel closes.
##
## **CLOSING IS THE PLAYER'S, AND IT IS REMEMBERED**: a closed battle is not reopened by the next
## snapshot. Closing emits `battle_panel_closed`, which `Main` turns into the event dock's
## `end_battle_focus` so the player's own dock settings come back.

## One group's order for the next turn: { faction, band_id, group, order } -- plus `pursue` when the
## press was the pursue mark (the group's CURRENT order rides along because the verb requires one).
signal battle_order_requested(payload: Dictionary)
## The battle panel was closed, by the player or because its battle is gone.
signal battle_panel_closed

const NO_BATTLE := 0

var _band_labor: HudBandLaborState = null
var _host: Node = null
var _room_bounds: Control = null

var _battle_panel: BattlePanel = null
var _toe_panel: ToePanel = null

## Last known state of each battle by id, and the ids the player has closed.
var _battles: Dictionary = {}
var _dismissed: Dictionary = {}
var _shown_id: int = NO_BATTLE
var _toe_band_id: int = HudConst.NO_BAND_ID
var _item_names: Dictionary = {}
## The viewer's own units (the army section), so a unit group is told mine from theirs and named.
var _units: Array = []

func setup(host: Node, band_labor: HudBandLaborState, room_bounds: Control = null) -> void:
	_host = host
	_band_labor = band_labor
	_room_bounds = room_bounds

## Item id -> display name, for the TOE's weapon column.
func set_item_display_names(names: Dictionary) -> void:
	_item_names = names
	if is_toe_open():
		render_toe()

# ---- the battle panel -----------------------------------------------------------

## The army section, whole. A unit group of the battle is the viewer's when its unit is in this list.
func update_army(list: Variant) -> void:
	if not (list is Array):
		return
	_units = list
	if _shown_id != NO_BATTLE:
		render_battle()

## The snapshot's `battles` section: a whole-section replace, so an absent battle is a settled or gone one.
func update_battles(list: Variant) -> void:
	if not (list is Array):
		return
	var present: Dictionary = {}
	for entry in (list as Array):
		var battle: Dictionary = entry
		var id := int(battle.get(HudBattleVocab.BATTLE_ID_KEY, NO_BATTLE))
		if id == NO_BATTLE:
			continue
		present[id] = true
		var is_new := not _battles.has(id)
		_battles[id] = battle
		if is_new and not _dismissed.has(id):
			_shown_id = id
	for id in _battles.keys():
		if present.has(id):
			continue
		var held: Dictionary = _battles[id]
		if String(held.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING)) \
				== HudBattleVocab.OUTCOME_ONGOING:
			_battles.erase(id)
			if id == _shown_id:
				_close_shown()
	for id in _dismissed.keys():
		if not present.has(id) and not _battles.has(id):
			_dismissed.erase(id)
	if _shown_id != NO_BATTLE:
		render_battle()

func render_battle() -> void:
	if _shown_id == NO_BATTLE or not _battles.has(_shown_id):
		return
	_ensure_battle_panel()
	var battle: Dictionary = _battles[_shown_id]
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	_battle_panel.render({
		BattlePanel.PAYLOAD_BATTLE: battle,
		BattlePanel.PAYLOAD_CAMP_NAME: _camp_name(camp),
		BattlePanel.PAYLOAD_CAMP_MINE: not _band_by_id(camp).is_empty(),
		BattlePanel.PAYLOAD_MY_UNITS: _my_units(),
	})
	_refit_toe_under_battle()

## The player's close, or the loss of the battle: the panel goes, the battle is not reopened, and the
## event dock is told to give the player's settings back.
func close_battle_panel() -> void:
	if _shown_id == NO_BATTLE:
		return
	_dismissed[_shown_id] = true
	var held: Dictionary = _battles.get(_shown_id, {})
	if String(held.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING)) \
			!= HudBattleVocab.OUTCOME_ONGOING:
		_battles.erase(_shown_id)
	_close_shown()

func _close_shown() -> void:
	_shown_id = NO_BATTLE
	if _battle_panel != null and is_instance_valid(_battle_panel):
		_battle_panel.dismiss()
	_refit_toe_under_battle()
	battle_panel_closed.emit()

## The TOE sits below an open battle panel, so it re-places whenever the battle panel appears,
## changes size or goes. Queued after the battle panel's own refit, which waits the same frame.
func _refit_toe_under_battle() -> void:
	if _toe_panel != null and is_instance_valid(_toe_panel):
		_toe_panel.stack_below = _battle_panel
		_toe_panel.refit()

func is_battle_open() -> bool:
	return _battle_panel != null and is_instance_valid(_battle_panel) and _battle_panel.is_open()

func battle_panel() -> BattlePanel:
	return _battle_panel

func _ensure_battle_panel() -> void:
	if _battle_panel != null and is_instance_valid(_battle_panel):
		return
	_battle_panel = BattlePanel.new()
	_battle_panel.room_bounds = _room_bounds
	_host.add_child(_battle_panel)
	_battle_panel.closed.connect(close_battle_panel)
	_battle_panel.order_requested.connect(_on_order_requested)
	_battle_panel.pursue_requested.connect(_on_pursue_requested)
	_battle_panel.front_requested.connect(_on_front_requested)

## `{unit id: name}` for the viewer's own units.
func _my_units() -> Dictionary:
	var out: Dictionary = {}
	for unit_variant in _units:
		var unit: Dictionary = unit_variant
		out[int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))] = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return out

## The camp's name: the viewer's own band by name, else the band an own unit marched on (the unit
## records the name it was sent against), else the roster's name for a band the people knows.
func _camp_name(camp: int) -> String:
	if _band_labor != null:
		var label := _band_labor.host_label_for_id(camp)
		if label != "":
			return label
	for unit_variant in _units:
		var unit: Dictionary = unit_variant
		if int(unit.get(HudArmyVocab.UNIT_TARGET_BAND_KEY, HudConst.NO_BAND_ID)) == camp \
				and String(unit.get(HudArmyVocab.UNIT_TARGET_NAME_KEY, "")) != "":
			return String(unit[HudArmyVocab.UNIT_TARGET_NAME_KEY])
	return HudBattleVocab.BATTLE_CAMP_FALLBACK_FORMAT % camp

func _on_order_requested(group: String, order: String) -> void:
	var payload := _command_payload(group)
	if payload.is_empty():
		return
	payload["order"] = order
	battle_order_requested.emit(payload)

## The pursue mark toggles the group's pursuit. The verb requires an order, so the group's current one
## rides along unchanged.
func _on_pursue_requested(group: String, on: bool) -> void:
	var payload := _command_payload(group)
	if payload.is_empty():
		return
	payload["order"] = String(_group_of(group).get(HudBattleVocab.GROUP_ORDER_KEY, HudBattleVocab.ORDER_HOLD))
	payload["pursue"] = on
	battle_order_requested.emit(payload)

## A front pick re-ranks the group's fighters. The verb requires an order, so the group's current one
## rides along unchanged.
func _on_front_requested(group: String, front: String) -> void:
	var payload := _command_payload(group)
	if payload.is_empty():
		return
	payload["order"] = String(_group_of(group).get(HudBattleVocab.GROUP_ORDER_KEY, HudBattleVocab.ORDER_HOLD))
	payload["front"] = front
	battle_order_requested.emit(payload)

func _group_of(key: String) -> Dictionary:
	var battle: Dictionary = _battles.get(_shown_id, {})
	for group in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		if HudBattleVocab.group_key(group) == key:
			return group
	return {}

func _command_payload(group: String) -> Dictionary:
	if _shown_id == NO_BATTLE or not _battles.has(_shown_id):
		return {}
	var camp := int((_battles[_shown_id] as Dictionary).get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	var band := _band_by_id(camp)
	var payload := {
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": camp,
		"group": group,
	}
	if HudBattleVocab.is_unit_key(group):
		payload["group"] = HudBattleVocab.GROUP_UNIT
		payload["unit_id"] = HudBattleVocab.unit_of_key(group)
	return payload

# ---- the TOE panel --------------------------------------------------------------

## The Warrior card's TOE link: `{band_id}`. A second press on the open band's link closes it.
func open_toe(payload: Dictionary) -> void:
	var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
	if band_id == HudConst.NO_BAND_ID:
		return
	if is_toe_open() and band_id == _toe_band_id:
		close_toe()
		return
	_toe_band_id = band_id
	render_toe()

func close_toe() -> void:
	_toe_band_id = HudConst.NO_BAND_ID
	if _toe_panel != null and is_instance_valid(_toe_panel):
		_toe_panel.dismiss()

func is_toe_open() -> bool:
	return _toe_band_id != HudConst.NO_BAND_ID and _toe_panel != null \
		and is_instance_valid(_toe_panel) and _toe_panel.is_open()

func toe_panel() -> ToePanel:
	return _toe_panel

func render_toe() -> void:
	if _toe_band_id == HudConst.NO_BAND_ID:
		return
	var band := _band_by_id(_toe_band_id)
	if band.is_empty():
		close_toe()
		return
	_ensure_toe_panel()
	_toe_panel.render({
		ToePanel.PAYLOAD_ARMY_ROWS: band.get(HudBattleVocab.ARMY_TOE_KEY, []),
		ToePanel.PAYLOAD_MILITIA_ROWS: band.get(HudBattleVocab.MILITIA_TOE_KEY, []),
		ToePanel.PAYLOAD_MILITIA_CALL: band.get(HudBattleVocab.MILITIA_CALL_KEY, HudBattleVocab.MILITIA_CALL_NONE),
		ToePanel.PAYLOAD_MILITIA_SHORT: band.get(HudBattleVocab.MILITIA_SHORT_KEY, 0),
		ToePanel.PAYLOAD_ITEM_NAMES: _item_names,
	})

func _ensure_toe_panel() -> void:
	if _toe_panel != null and is_instance_valid(_toe_panel):
		return
	_toe_panel = ToePanel.new()
	_toe_panel.room_bounds = _room_bounds
	_toe_panel.stack_below = _battle_panel
	_host.add_child(_toe_panel)
	_toe_panel.closed.connect(close_toe)

# ---- shared ------------------------------------------------------------------

## Per-snapshot: the TOE reads the cohort, which moved. The battle panel reads only `battles`.
func refresh_snapshot() -> void:
	if _toe_band_id != HudConst.NO_BAND_ID:
		render_toe()

func refit_room() -> void:
	if is_toe_open():
		_toe_panel.refit()
	if is_battle_open():
		_battle_panel.refit()

## A world boundary: nothing of the old world's battles survives.
func reset_world_state() -> void:
	_battles.clear()
	_dismissed.clear()
	close_toe()
	if _shown_id != NO_BATTLE:
		_close_shown()

func _band_by_id(band_id: int) -> Dictionary:
	if _band_labor == null:
		return {}
	for band in _band_labor.player_bands():
		if int((band as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return band
	return {}
