class_name ArmyMapController
extends RefCounted

## **THE ARMY ON THE MAP** (#956, `.claude/rules/client/leaders.md`): the unit card the order of battle swaps to
## ("Show on the map"), the headquarters' Move… pick and the command range drawn under both. Owned by
## `OrderOfBattleController`, which builds the card's column.
##
## The range is the `command_range` answer for the hex drawn from: the headquarters' own, or the hovered one while a
## move is armed. Nothing here computes a reach.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
## A hover asks only after the pointer has rested this long on a hex.
const HOVER_SETTLE_SECONDS := 0.15
const CARD_WIDTH := 330.0
const CARD_MARGIN := 16.0
const CARD_PADDING := 14
## Room left above the card for the pick banner while a move is armed.
const MOVE_BANNER_CLEARANCE := 36.0
const CARD_NAME := "ArmyMapCard"

## `{}` = draw nothing, else `{unit, hex, full, fading, amber, target}`.
signal range_changed(model: Dictionary)

var _oob: OrderOfBattleController = null
var _host: Node = null
var _stage: StageController = null
var _leadership: LeaderController = null
var _unit: int = HudArmyVocab.NO_UNIT
var _card: PanelContainer = null
var _scroll: ScrollContainer = null
## The map view has the screen: the card is built but not shown.
var _aside := false
## The move pick: the unit moving, and the hex hovered / already asked about.
var _moving: int = HudArmyVocab.NO_UNIT
var _hover_hex := Vector2i(-1, -1)
var _asked_hex := Vector2i(-1, -1)
var _hover_wet := false
var _last_range: Dictionary = {}

var _arm: Callable = Callable()
var _armed: Callable = Callable()
var _disarm: Callable = Callable()
var _rehover: Callable = Callable()

func setup(oob: OrderOfBattleController, host: Node, stage: StageController) -> void:
	_oob = oob
	_host = host
	_stage = stage

func set_leadership(leadership: LeaderController) -> void:
	_leadership = leadership

## `arm(band, mission, commit, hover)`, `armed(mission)`, `disarm(mission)`, `rehover()`.
func set_pick_hooks(arm: Callable, armed: Callable, disarm: Callable, rehover: Callable) -> void:
	_arm = arm
	_armed = armed
	_disarm = disarm
	_rehover = rehover

func is_open() -> bool:
	return _unit != HudArmyVocab.NO_UNIT

func unit_id() -> int:
	return _unit

func moving_unit() -> int:
	return _moving

func card() -> Control:
	return _card

func set_aside(aside: bool) -> void:
	_aside = aside
	if _card != null and is_instance_valid(_card):
		_card.visible = not aside

func show(unit_id: int) -> void:
	if not ArmyTree.index(_oob.units()).has(unit_id):
		return
	_unit = unit_id
	refresh()

func close() -> void:
	if _moving != HudArmyVocab.NO_UNIT:
		stop_move()
	_unit = HudArmyVocab.NO_UNIT
	if _card != null and is_instance_valid(_card):
		_card.get_parent().remove_child(_card)
		_card.queue_free()
	_card = null
	_emit_range()

## Rebuild the card and the range from what the client holds now.
func refresh() -> void:
	if not is_open():
		return
	if not ArmyTree.index(_oob.units()).has(_unit):
		close()
		return
	_build_card()
	_emit_range()

func _ensure_card() -> void:
	if _card != null and is_instance_valid(_card):
		return
	_card = PanelContainer.new()
	_card.name = CARD_NAME
	_card.visible = not _aside
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(CARD_PADDING)
	_card.add_theme_stylebox_override("panel", style)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size.x = CARD_WIDTH - 2.0 * CARD_PADDING
	_card.add_child(_scroll)
	_host.add_child(_card)

func _build_card() -> void:
	_ensure_card()
	var scroll_at := _scroll.scroll_vertical
	for child in _scroll.get_children():
		_scroll.remove_child(child)
		child.queue_free()
	var column := _oob.build_detail(_unit)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(column)
	_scroll.set_deferred("scroll_vertical", scroll_at)
	_fit.call_deferred()

## Top left of the room between the docks, as tall as its content up to that room.
func _fit() -> void:
	if _card == null or not is_instance_valid(_card) or _scroll.get_child_count() == 0:
		return
	var room := Rect2(Vector2.ZERO, _card.get_viewport_rect().size)
	if _stage != null and _stage.region() != null and _stage.region().size.x > 0.0:
		room = _stage.region().get_global_rect()
	var top := CARD_MARGIN + (MOVE_BANNER_CLEARANCE if _moving != HudArmyVocab.NO_UNIT else 0.0)
	var tallest := room.size.y - top - CARD_MARGIN - 2.0 * CARD_PADDING
	var content := (_scroll.get_child(0) as Control).get_combined_minimum_size().y
	_scroll.custom_minimum_size.y = minf(content, tallest)
	_card.reset_size()
	_card.position = room.position + Vector2(CARD_MARGIN, top)

# ---- the move pick -----------------------------------------------------------------------------------------------

func begin_move(unit_id: int) -> void:
	var unit: Dictionary = ArmyTree.index(_oob.units()).get(unit_id, {})
	if unit.is_empty() or not ArmyLeadership.has_hq(unit) or not _arm.is_valid():
		return
	_unit = unit_id
	_moving = unit_id
	_hover_hex = Vector2i(-1, -1)
	_asked_hex = Vector2i(-1, -1)
	_hover_wet = false
	var word := ArmyLeadership.soldier_word(_oob.units())
	var at := ArmyLeadership.hex_of(unit)
	_arm.call({"current_x": at.x, "current_y": at.y,
		HudArmyVocab.PICK_TITLE_KEY: V.MOVE_TITLE_FORMAT % ArmyLeadership.title_of(unit),
		HudArmyVocab.PICK_PROMPT_KEY: V.MOVE_PROMPT_FORMAT % V.plural(word)},
		HudArmyVocab.PICK_MISSION_HEADQUARTERS, commit_move, hover_move)
	refresh()

func stop_move() -> void:
	_moving = HudArmyVocab.NO_UNIT
	_hover_hex = Vector2i(-1, -1)
	if _disarm.is_valid():
		_disarm.call(HudArmyVocab.PICK_MISSION_HEADQUARTERS)

## The targeting layer moved: a pick put away from outside (Esc, Cancel) ends the move.
func on_targeting_changed() -> void:
	if _moving != HudArmyVocab.NO_UNIT and _armed.is_valid() \
			and not bool(_armed.call(HudArmyVocab.PICK_MISSION_HEADQUARTERS)):
		_moving = HudArmyVocab.NO_UNIT
		_hover_hex = Vector2i(-1, -1)
		_emit_range()

static func _is_water(tile_info: Dictionary) -> bool:
	return (int(tile_info.get("tags_mask", 0)) & MapView.PASTURE_WATER_TAG) != 0

## The banner's hover: `{text, warn}` for the hex under the pointer.
func hover_move(tile_info: Dictionary) -> Variant:
	var unit: Dictionary = ArmyTree.index(_oob.units()).get(_moving, {})
	var hex := Vector2i(int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))
	if unit.is_empty() or hex.x < 0 or hex.y < 0:
		return ""
	_hover_wet = _is_water(tile_info)
	if hex != _hover_hex:
		_hover_hex = hex
		_settle_hover(hex)
	if _hover_wet:
		return ""
	var text := ""
	var warn := ""
	if _asked_hex == hex:
		var view := _leadership.range_view(_moving, 0, hex)
		if String(view.get("state", "")) == ForecastQuery.STATE_READY:
			var answer: Dictionary = view["answer"]
			if bool(answer.get("no_way", false)):
				return {HudArmyVocab.PICK_HOVER_TEXT: "", HudArmyVocab.PICK_HOVER_WARN: HudArmyVocab.NO_WAY_TEXT}
			var away := V.turns(int(answer.get("turns_away", 0)))
			text = V.MOVE_HOVER_BARE_FORMAT % away
			var within: int = (answer.get("units_in", []) as Array).size()
			var total: int = within + (answer.get("units_fading", []) as Array).size() \
				+ (answer.get("units_out", []) as Array).size()
			if ArmyLeadership.leader_id(unit) != V.NO_LEADER:
				text = V.MOVE_HOVER_FORMAT % [away, within, V.counted(total, ArmyLeadership.soldier_word(_oob.units()))]
			if bool(answer.get("has_enemy", false)):
				var near := int(answer.get("enemy_distance", 0))
				warn = V.MOVE_ENEMY_HERE if near == 0 else V.MOVE_ENEMY_FORMAT % V.hexes(near)
	return {HudArmyVocab.PICK_HOVER_TEXT: text, HudArmyVocab.PICK_HOVER_WARN: warn}

## Ask once the pointer has rested on `hex`.
func _settle_hover(hex: Vector2i) -> void:
	if _host == null or not _host.is_inside_tree():
		return
	await _host.get_tree().create_timer(HOVER_SETTLE_SECONDS, true, false, true).timeout
	if _moving == HudArmyVocab.NO_UNIT or hex != _hover_hex or _hover_wet:
		return
	_asked_hex = hex
	_emit_range()
	if _rehover.is_valid():
		_rehover.call()

## The click: `""` when the order went, else the refusal shown at the cursor.
func commit_move(target: Dictionary) -> String:
	var hex: Vector2i = target.get(TargetingController.PICK_TILE_KEY, Vector2i(-1, -1))
	if hex.x < 0 or hex.y < 0 or (hex == _hover_hex and _hover_wet):
		return V.MOVE_REFUSAL
	_oob.send_headquarters(_moving, hex)
	_moving = HudArmyVocab.NO_UNIT
	_hover_hex = Vector2i(-1, -1)
	_emit_range.call_deferred()
	return TargetingController.PICK_COMMITTED

# ---- the range on the map ---------------------------------------------------------------------------------------

## A `command_range` answer landed.
func on_answered() -> void:
	_emit_range()
	if _moving != HudArmyVocab.NO_UNIT and _rehover.is_valid():
		_rehover.call()

func _range_model() -> Dictionary:
	if not is_open() or _leadership == null:
		return {}
	var units := _oob.units()
	var by_id := ArmyTree.index(units)
	var unit: Dictionary = by_id.get(_unit, {})
	if unit.is_empty() or not ArmyLeadership.has_hq(unit):
		return {}
	var hex := ArmyLeadership.hex_of(unit)
	var moving := _moving != HudArmyVocab.NO_UNIT and _asked_hex == _hover_hex and _asked_hex.x >= 0
	if moving:
		hex = _asked_hex
	elif ArmyLeadership.leader_id(unit) == V.NO_LEADER or ArmyLeadership.is_empty_hq(unit):
		return {"unit": _unit, "hex": hex, "full": [], "fading": [], "amber": [], "target": false}
	var model := {"unit": _unit, "hex": hex, "full": [], "fading": [], "amber": [], "target": moving}
	var view := _leadership.range_view(_unit, 0, hex)
	if String(view.get("state", "")) != ForecastQuery.STATE_READY:
		return model
	var answer: Dictionary = view["answer"]
	model["full"] = answer.get("full", [])
	model["fading"] = answer.get("fading", [])
	var amber: Array = []
	for id in (answer.get("units_fading", []) as Array) + (answer.get("units_out", []) as Array):
		if by_id.has(int(id)):
			amber.append(ArmyLeadership.hex_of(by_id[int(id)]))
	model["amber"] = amber
	return model

func _emit_range() -> void:
	var model := _range_model()
	if model != _last_range:
		_last_range = model
		range_changed.emit(model)
