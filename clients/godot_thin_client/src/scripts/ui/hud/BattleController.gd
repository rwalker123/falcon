class_name BattleController
extends RefCounted

## **THE BATTLES CLUSTER** (`docs/plan_battles.md`) -- the controller half of `BattlePanel`: it owns
## the card node, holds the battles the server has sent, decides which one the battle panel shows, and
## turns the panel's signals into the `battle_order` commands.
##
## Built on the `CraftingPanelController` idiom: `HudLayer` holds one as `_battles`, hands it the shared
## `HudBandLaborState` BY REFERENCE, a HOST `Node` and the floating room, keeps thin delegators for the
## entry points reached by name, and RELAYS this controller's two signals onto its own so `Main` can
## format the command and end the event dock's battle focus.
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
## The battle panel appeared, was re-rendered or went: a sibling card stacked under it must re-place.
signal battle_panel_layout_changed
## The empty militia row's link was pressed: open this camp's band (relayed by `HudLayer`).
signal militia_setting_requested(band_id: int)

const NO_BATTLE := 0

var _band_labor: HudBandLaborState = null
var _host: Node = null
var _stage: StageController = null

var _battle_panel: BattlePanel = null

## Last known state of each battle by id, and the ids the player has closed.
var _battles: Dictionary = {}
var _dismissed: Dictionary = {}
var _shown_id: int = NO_BATTLE
## The viewer's own units (the army section), so a unit group is told mine from theirs and named.
var _units: Array = []

func setup(host: Node, band_labor: HudBandLaborState, stage: StageController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage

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
	# The battle is the game asking: on a busy stage it WAITS (the strip's badge), and `_render_battle_panel` runs when
	# it takes the stage. Asked on every render, which for a held or waiting question only refreshes the entry.
	var held := _stage.is_open(HudStageVocab.ID_BATTLE)
	_stage.ask(HudStageVocab.ID_BATTLE, _battle_panel, HudStageVocab.TITLE_BATTLE, _render_battle_panel,
		_on_stage_closed, true, func() -> void: pass)
	if held:
		_render_battle_panel()

func _render_battle_panel() -> void:
	if _shown_id == NO_BATTLE or not _battles.has(_shown_id):
		return
	var battle: Dictionary = _battles[_shown_id]
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	# A battle in the open has no camp (0): it is "the open", never "Band 0".
	var camp_name := "" if _is_field(battle) else _camp_name(camp)
	_battle_panel.render({
		BattlePanel.PAYLOAD_BATTLE: battle,
		BattlePanel.PAYLOAD_CAMP_NAME: camp_name,
		BattlePanel.PAYLOAD_CAMP_MINE: not _band_by_id(camp).is_empty(),
		BattlePanel.PAYLOAD_MY_UNITS: _my_units(),
		BattlePanel.PAYLOAD_MILITIA: int(_band_by_id(camp).get(HudBattleVocab.MILITIA_KEY, 0)),
		BattlePanel.PAYLOAD_CAMP_ID: camp,
	})
	battle_panel_layout_changed.emit()

## The player's close, or the loss of the battle: the panel goes, the battle is not reopened, and the
## event dock is told to give the player's settings back.
func close_battle_panel() -> void:
	if _shown_id == NO_BATTLE:
		return
	# Leaving through the stage runs `_on_stage_closed`, which is this method again once the history is settled.
	if _stage.is_open(HudStageVocab.ID_BATTLE):
		_stage.close(HudStageVocab.ID_BATTLE)
		return
	_dismissed[_shown_id] = true
	var held: Dictionary = _battles.get(_shown_id, {})
	if String(held.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING)) \
			!= HudBattleVocab.OUTCOME_ONGOING:
		_battles.erase(_shown_id)
	_close_shown()

## The stage put the battle panel away (Back on its leftmost tab, or its own ✕): the player's close.
func _on_stage_closed() -> void:
	close_battle_panel()

func _close_shown() -> void:
	_stage.withdraw(HudStageVocab.ID_BATTLE)
	_shown_id = NO_BATTLE
	if _battle_panel != null and is_instance_valid(_battle_panel):
		_battle_panel.dismiss()
	battle_panel_layout_changed.emit()
	battle_panel_closed.emit()

func is_battle_open() -> bool:
	return _battle_panel != null and is_instance_valid(_battle_panel) and _battle_panel.is_open()

func battle_panel() -> BattlePanel:
	return _battle_panel

func _ensure_battle_panel() -> void:
	if _battle_panel != null and is_instance_valid(_battle_panel):
		return
	_battle_panel = BattlePanel.new()
	_battle_panel.centre_vertically = true
	_host.add_child(_battle_panel)
	_battle_panel.closed.connect(close_battle_panel)
	_battle_panel.order_requested.connect(_on_order_requested)
	_battle_panel.pursue_requested.connect(_on_pursue_requested)
	_battle_panel.front_requested.connect(_on_front_requested)
	_battle_panel.militia_setting_requested.connect(func(band: int) -> void: militia_setting_requested.emit(band))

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

func _is_field(battle: Dictionary) -> bool:
	return String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD

func _group_of(key: String) -> Dictionary:
	var battle: Dictionary = _battles.get(_shown_id, {})
	for group in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		if HudBattleVocab.group_key(group) == key:
			return group
	return {}

func _command_payload(group: String) -> Dictionary:
	if _shown_id == NO_BATTLE or not _battles.has(_shown_id):
		return {}
	var battle: Dictionary = _battles[_shown_id]
	var camp := int(battle.get(HudBattleVocab.BATTLE_CAMP_KEY, HudConst.NO_BAND_ID))
	if _is_field(battle):
		# No camp: the verb still names a band that exists, so it names the ordered unit's own band.
		var unit_id := HudBattleVocab.unit_of_key(group) if HudBattleVocab.is_unit_key(group) else HudArmyVocab.NO_UNIT
		camp = ArmyTree.band_of(ArmyTree.index(_units), unit_id)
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

# ---- shared ------------------------------------------------------------------

## A world boundary: nothing of the old world's battles survives.
func reset_world_state() -> void:
	_battles.clear()
	_dismissed.clear()
	if _shown_id != NO_BATTLE:
		_close_shown()

func _band_by_id(band_id: int) -> Dictionary:
	if _band_labor == null:
		return {}
	for band in _band_labor.player_bands():
		if int((band as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return band
	return {}
