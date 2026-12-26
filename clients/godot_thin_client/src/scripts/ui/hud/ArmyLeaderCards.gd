class_name ArmyLeaderCards
extends RefCounted

## **THE LEADER, HEADQUARTERS AND COMMAND RANGE BLOCKS OF THE ARMY'S DETAIL COLUMN** (#956,
## `.claude/rules/client/leaders.md`; board `docs/prototypes/leaders/Army.dc.html`). All-`static`: the column hands in
## `ctx` (`units`, `unit`, `bands`, `leadership`, `distance`) and `act(action, id)`, which every control calls. Every
## range, reach and percent drawn here is a wire field.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

const ACT_CHOOSE := "choose"
const ACT_POOL := "pool"
const ACT_MOVE := "move"
const ACT_STATION := "station"
const ACT_SWAP := "swap"
const ACT_FILL := "fill"
const ACT_SELECT := "select"
const ACT_TURN_BACK := "turn_back"

static func _label(text: String, ink: Color, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

static func _line(text: String, ink: Color, size: int) -> Label:
	var label := _label(text, ink, size)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

static func _wrapped(text: String, ink: Color, size: int) -> Label:
	var label := _label(text, ink, size)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

static func _button(node_name: String, text: String, variant: String, press: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(button, variant)
	button.pressed.connect(func() -> void: press.call())
	return button

## A framed block and the column inside it.
static func _frame(node_name: String, border: Color) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = node_name
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.GROUND_2
	style.border_color = border
	style.set_content_margin_all(HudArmyVocab.LEADER_CARD_PADDING)
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	panel.add_child(column)
	return panel

static func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.COLUMN_SEPARATION)
	return row

static func _rule() -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudBattleVocab.CARD_RULE_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	return rule

## A leader's face at `side`; an empty post is the dashed ring.
static func face(leadership: LeaderController, leader: Dictionary, side: float) -> Control:
	var portrait := LeaderPortrait.make(HudConst.PLAYER_FACTION_ID, leader.is_empty(), false,
		String(leader.get(V.KEY_NAME, "")),
		leadership.face_era(leader) if not leader.is_empty() else LeaderPortrait.ERA_EARLY)
	portrait.custom_minimum_size = Vector2(side, side)
	portrait.size = Vector2(side, side)
	portrait.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return portrait

static func _level_word(unit: Dictionary) -> String:
	return String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))

# ---- the leader block ------------------------------------------------------------------------------------------

static func leader_block(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	var leader: Dictionary = leadership.leader_row(ArmyLeadership.leader_id(unit))
	var lost := bool(unit.get("lost_leader", false)) and leader.is_empty()
	var panel := _frame(V.BLOCK_NAME, HudStyle.WARN.darkened(0.3) if lost else HudStyle.LINE)
	var column: VBoxContainer = panel.get_child(0)
	var row := _row()
	column.add_child(row)
	row.add_child(face(leadership, leader, V.DETAIL_FACE))
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var title := _line(String(leader.get(V.KEY_NAME, V.UNIT_NO_LEADER)), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	title.name = "LeaderName"
	words.add_child(title)
	var sub := V.HQ_NO_LEADER_SUB if ArmyLeadership.has_hq(unit) else V.SOLDIER_NO_LEADER_SUB
	if not leader.is_empty():
		sub = V.UNIT_LEADER_SUB_FORMAT % [leader[V.KEY_SPECIALTY_WORD], LeaderRules.experience(leader)]
		if leadership.at_home_in_unit(leader, id):
			sub += V.AT_HOME
	var sub_label := _wrapped(sub, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub_label.name = "LeaderSub"
	words.add_child(sub_label)
	row.add_child(words)
	var fixed := ArmyLeadership.is_fixed(units, unit)
	if not fixed:
		var choose := _button(V.CHOOSE_UNIT_NAME, V.CHOOSE_BUTTON if leader.is_empty() else V.REPLACE_BUTTON,
			"primary" if leader.is_empty() else "ghost", func() -> void: act.call(ACT_CHOOSE, id))
		row.add_child(choose)
	var note := ""
	if bool(unit.get("shaken", false)):
		note = V.NOTE_SHAKEN
	elif ArmyLeadership.in_battle(unit):
		note = V.NOTE_IN_BATTLE
	elif ArmyLeadership.is_marching(unit) and not leader.is_empty():
		note = V.NOTE_MARCH_LED
	elif ArmyLeadership.is_marching(unit) and ArmyLeadership.party(units, unit).is_empty():
		note = V.NOTE_MARCH_NOBODY
	if note != "":
		var line := _wrapped(note, HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		line.name = "LeaderNote"
		column.add_child(line)
	if not leader.is_empty() and not ArmyLeadership.is_marching(unit) and not ArmyLeadership.is_walking(unit) \
			and not ArmyLeadership.in_battle(unit):
		var pool := _button(V.POOL_BUTTON_NAME, V.SEND_TO_POOL, "ghost",
			func() -> void: act.call(ACT_POOL, ArmyLeadership.leader_id(unit)))
		pool.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		column.add_child(pool)
	# A soldier unit counts toward its next leader, on the bar a band's NEXT LEADER uses.
	if ArmyTree.holds_soldiers(unit):
		var points := float(unit.get("leader_points", 0.0))
		var bank := LeaderBlock.build_bank(points, float(unit.get("leader_price", 0.0)),
			LeaderBlock.tribe_sources(points), V.BANK_TIP_UNIT)
		if bank != null:
			column.add_child(bank)
	return panel

# ---- headquarters / stationed, and command range -----------------------------------------------------------------

static func _spot(ctx: Dictionary) -> String:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var bands: Dictionary = ctx["bands"]
	if not ArmyLeadership.has_hq(unit):
		return ArmyStation.detail_where(units, ArmyTree.id_of(unit), bands)
	if ArmyLeadership.is_marching(unit):
		return V.SPOT_MARCHING
	var goal := String(unit.get("hq_goal_kind", ArmyLeadership.GOAL_CAMP))
	var camp := ArmyStation.band_label(bands, int(unit.get("hq_goal_band", 0)))
	var left := int(unit.get("hq_turns_left", 0))
	if left > 0:
		if goal == ArmyLeadership.GOAL_CAMP and camp != "":
			return V.SPOT_WALKING_FORMAT % [camp, V.turns(left)]
		return V.SPOT_MOVING_FORMAT % V.turns(left)
	if goal == ArmyLeadership.GOAL_CAMP:
		return camp
	if goal == "with":
		var beside: Dictionary = ArmyTree.index(units).get(int(unit.get("hq_goal_unit", 0)), {})
		if not beside.is_empty():
			return ArmyLeadership.title_of(beside)
	return V.SPOT_FIELD

static func place_block(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	var hq := ArmyLeadership.has_hq(unit)
	var soldiers := ArmyTree.holds_soldiers(unit)
	var marching := ArmyLeadership.is_marching(unit)
	var panel := _frame(V.HQ_BLOCK_NAME, HudStyle.LINE)
	var column: VBoxContainer = panel.get_child(0)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	column.add_child(words)
	var cap := V.CAP_HEADQUARTERS
	if not hq:
		cap = V.CAP_ON_THE_MOVE if marching or ArmyLeadership.is_walking(unit) else V.CAP_STATIONED
	words.add_child(_label(cap, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	var where := _line(_spot(ctx), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	where.name = HudArmyVocab.STATION_AT_NAME
	words.add_child(where)
	if hq:
		words.add_child(_label(V.STAFF_FORMAT % V.people(int(unit.get("hq_people", 0))), HudStyle.INK_DIM,
			HudArmyVocab.SMALL_FONT_SIZE))
		if bool(unit.get("hq_enemy_near", false)):
			var near := int(unit.get("hq_enemy_distance", 0))
			var open := bool(unit.get("hq_exposed", false))
			var word := ArmyLeadership.soldier_word(units)
			var near_text := V.ENEMY_HERE if near == 0 else V.ENEMY_NEAR_FORMAT % V.hexes(near)
			if open:
				near_text = V.EXPOSED_HERE_FORMAT % word if near == 0 else V.EXPOSED_FORMAT % [V.hexes(near), word]
			var danger := _wrapped(near_text, HudStyle.WARN if open else HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
			danger.name = "HqDanger"
			column.add_child(danger)
	var buttons := _row()
	column.add_child(buttons)
	if hq and not (marching and ArmyLeadership.leader_id(unit) == V.NO_LEADER):
		buttons.add_child(_button(V.MOVE_NAME, V.MOVE_BUTTON_TEXT, "ghost", func() -> void: act.call(ACT_MOVE, id)))
	var can_station := not marching and not ArmyLeadership.in_battle(unit) if hq else ArmyStation.offers_station(units, unit)
	if can_station:
		var station := _button(HudArmyVocab.STATION_BUTTON_NAME, V.STATION_BUTTON_TEXT, "ghost",
			func() -> void: act.call(ACT_STATION, id))
		station.tooltip_text = HudArmyVocab.STATION_BUTTON_TOOLTIP
		buttons.add_child(station)
	var walking := ArmyStation.walking_line(units, id, ctx["bands"], ctx.get("threatened", {}))
	if walking != "":
		var walk_row := _row()
		var line := _wrapped(walking, HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		line.name = HudArmyVocab.STATION_WALK_LINE_NAME
		walk_row.add_child(line)
		var back := _button(HudArmyVocab.TURN_BACK_NAME, HudArmyVocab.TURN_BACK_TEXT, "ghost",
			func() -> void: act.call(ACT_TURN_BACK, id))
		back.tooltip_text = HudArmyVocab.TURN_BACK_TOOLTIP
		walk_row.add_child(back)
		column.add_child(walk_row)
	if hq and ArmyLeadership.leader_id(unit) != V.NO_LEADER:
		column.add_child(_rule())
		column.add_child(_range(ctx))
	elif soldiers and not hq:
		column.add_child(_rule())
		column.add_child(_helpers(ctx, leadership, act))
	return panel

static func _big(figure: String, caption: String) -> Control:
	var row := _row()
	var number := _label(figure, HudStyle.INK, V.RANGE_FONT_SIZE)
	number.name = "BigFigure"
	row.add_child(number)
	var label := _wrapped(caption, HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	label.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(label)
	return row

## The range figure, the medium word, and the split of the units under it by the reach their own rows state.
static func _range(ctx: Dictionary) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var column := VBoxContainer.new()
	column.name = V.RANGE_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var range_hexes := int(unit.get("command_range", 0))
	column.add_child(_big(str(range_hexes), V.RANGE_UNIT_ONE if range_hexes == 1 else V.RANGE_UNIT_MANY))
	column.add_child(_label(String(unit.get("command_medium", "")), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	var counts := ArmyLeadership.split(ArmyLeadership.reach_under(units, ArmyTree.id_of(unit)))
	var whole := int(counts[ArmyLeadership.REACH_IN])
	var fading := int(counts[ArmyLeadership.REACH_FADING])
	var out := int(counts[ArmyLeadership.REACH_OUT])
	if whole + fading + out == 0:
		return column
	var bar := HBoxContainer.new()
	bar.name = "RangeSplit"
	bar.add_theme_constant_override("separation", V.SPLIT_GAP)
	var parts := PackedStringArray()
	for segment in [[whole, V.SPLIT_IN_COLOR, V.SPLIT_IN_COLOR, V.SPLIT_IN_FORMAT],
			[fading, V.SPLIT_FADING_COLOR, V.SPLIT_IN_COLOR, V.SPLIT_FADING_FORMAT],
			[out, Color(0, 0, 0, 0), HudStyle.WARN, V.SPLIT_OUT_FORMAT]]:
		if int(segment[0]) == 0:
			continue
		parts.append(String(segment[3]) % int(segment[0]))
		var part := Panel.new()
		part.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		part.size_flags_stretch_ratio = float(segment[0])
		part.custom_minimum_size.y = V.SPLIT_HEIGHT
		var box := StyleBoxFlat.new()
		box.bg_color = segment[1]
		box.border_color = segment[2]
		box.set_border_width_all(1)
		box.set_corner_radius_all(2)
		part.add_theme_stylebox_override("panel", box)
		bar.add_child(part)
	column.add_child(bar)
	var key := _wrapped(V.SPLIT_PREFIX_FORMAT % [V.plural(ArmyLeadership.soldier_word(units)),
		V.BOX_SEPARATOR.join(parts)], HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	key.name = "RangeSplitText"
	column.add_child(key)
	return column

## A soldier unit: the percent it fights at, and one bar per helper.
static func _helpers(ctx: Dictionary, leadership: LeaderController, act: Callable) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var column := VBoxContainer.new()
	column.name = V.HELPERS_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var helpers: Array = unit.get("helpers", [])
	column.add_child(_big(V.PERCENT_FORMAT % roundi(float(unit.get("help_percent", 0.0))), V.IN_BATTLE_FROM_LEADERS))
	if helpers.is_empty():
		var none := _wrapped(V.NO_HELP, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		none.name = "NoHelp"
		column.add_child(none)
		return column
	var top := 1.0
	for helper in helpers:
		top = maxf(top, float(helper.get("percent", 0.0)))
	var by_id := ArmyTree.index(units)
	var distance: Callable = ctx.get("distance", Callable())
	for helper in helpers:
		var other: Dictionary = by_id.get(int(helper.get("unit", HudArmyVocab.NO_UNIT)), {})
		if other.is_empty():
			continue
		var own := ArmyTree.id_of(other) == ArmyTree.id_of(unit)
		var out := String(helper.get("reach", ArmyLeadership.REACH_IN)) != ArmyLeadership.REACH_IN and not own
		var sub := V.HELPER_LEADS_FORMAT % _level_word(unit)
		if not own:
			var here := ArmyLeadership.hex_of(unit)
			var there := ArmyLeadership.hex_of(other)
			var away := V.SAME_HEX
			if here != there and distance.is_valid():
				away = V.hexes(int(distance.call(there, here)))
			sub = V.HELPER_SUB_FORMAT % [String(other.get(HudArmyVocab.UNIT_NAME_KEY, "")), away]
			if out:
				sub += V.HELPER_OUT
		var button := Button.new()
		button.name = "Helper_%d" % ArmyTree.id_of(other)
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size.y = V.UNIT_ROW_HEIGHT
		HudStyle.apply_button(button, "ghost")
		var other_id := ArmyTree.id_of(other)
		button.pressed.connect(func() -> void: act.call(ACT_SELECT, other_id))
		var row := _row()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.offset_left = V.ROW_PADDING
		row.offset_right = -V.ROW_PADDING
		button.add_child(row)
		var symbol := ArmySymbol.make(other)
		symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(symbol)
		var words := VBoxContainer.new()
		words.add_theme_constant_override("separation", 0)
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		words.add_child(_line(String(leadership.leader_row(int(helper.get("leader_id", 0))).get(V.KEY_NAME, "")),
			HudStyle.INK, HudArmyVocab.SMALL_FONT_SIZE))
		words.add_child(_line(sub, HudStyle.WARN if out else HudStyle.INK_DIM, V.SMALL_FONT_SIZE))
		var percent := float(helper.get("percent", 0.0))
		var bar := HBoxContainer.new()
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_theme_constant_override("separation", 0)
		var fill := ColorRect.new()
		fill.color = V.SPLIT_IN_COLOR
		fill.custom_minimum_size.y = V.HELPER_BAR_HEIGHT
		fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fill.size_flags_stretch_ratio = maxf(percent, top * 0.02)
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_child(fill)
		if percent < top:
			var rest := Control.new()
			rest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rest.size_flags_stretch_ratio = top - percent
			rest.mouse_filter = Control.MOUSE_FILTER_IGNORE
			bar.add_child(rest)
		words.add_child(bar)
		row.add_child(words)
		var figure := _label(V.PERCENT_FORMAT % roundi(percent), HudStyle.INK, HudArmyVocab.SMALL_FONT_SIZE)
		figure.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(figure)
		column.add_child(button)
	return column

# ---- under the soldiers row --------------------------------------------------------------------------------------

## `M at headquarters` for a unit with one (the soldiers row above counts the soldiers), and the swap between the map and the order of battle.
static func foot_row(ctx: Dictionary, act: Callable) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	var row := _row()
	var words := ""
	if ArmyLeadership.has_hq(unit):
		var under := ArmyTree.descendants(units, id)
		under[id] = true
		var at_hq := ArmyLeadership.at_headquarters(units.filter(func(u): return under.has(ArmyTree.id_of(u))))
		words = V.AT_HEADQUARTERS_FORMAT % at_hq
	var line := _wrapped(words, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	line.name = "SoldierSub"
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(line)
	row.add_child(_button(V.SWAP_NAME, V.SHOW_ORDER_OF_BATTLE if bool(ctx.get("on_map", false)) else V.SHOW_ON_MAP,
		"ghost", func() -> void: act.call(ACT_SWAP, id)))
	return row

static func fill_button(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	if not ArmyLeadership.has_hq(unit) or leadership.free_military_count() == 0 \
			or ArmyLeadership.empty_posts(units, id).is_empty():
		return null
	return _button(V.FILL_EMPTY_NAME, V.FILL_EMPTY_BUTTON, "primary", func() -> void: act.call(ACT_FILL, id))

## UNITS BELOW: the direct units of a headquarters, each with its leader.
static func reports(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var kids := ArmyTree.children_of(units, ArmyTree.id_of(unit))
	if not ArmyLeadership.has_hq(unit) or kids.is_empty():
		return null
	var column := VBoxContainer.new()
	column.name = "UnitsBelow"
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var head := _row()
	head.add_child(_line("UNITS BELOW", HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	head.add_child(_label(V.counted(kids.size(), _level_word(kids[0])), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	column.add_child(head)
	for kid in kids:
		var kid_id := ArmyTree.id_of(kid)
		var leader: Dictionary = leadership.leader_row(ArmyLeadership.leader_id(kid))
		var button := Button.new()
		button.name = "Below_%d" % kid_id
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size.y = V.UNIT_ROW_HEIGHT
		HudStyle.apply_button(button, "ghost")
		button.pressed.connect(func() -> void: act.call(ACT_SELECT, kid_id))
		var row := _row()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.offset_left = V.ROW_PADDING
		row.offset_right = -V.ROW_PADDING
		button.add_child(row)
		var symbol := ArmySymbol.make(kid)
		symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(symbol)
		var words := VBoxContainer.new()
		words.add_theme_constant_override("separation", 0)
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		words.add_child(_line(String(kid.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK, HudArmyVocab.SMALL_FONT_SIZE))
		words.add_child(_line(V.UNIT_NO_LEADER if leader.is_empty()
			else "%s · %d" % [leader[V.KEY_NAME], LeaderRules.experience(leader)], HudStyle.INK_DIM, V.SMALL_FONT_SIZE))
		row.add_child(words)
		row.add_child(face(leadership, leader, V.FILL_PORTRAIT))
		column.add_child(button)
	return column
