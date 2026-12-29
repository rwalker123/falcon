class_name ArmyLeaderCards
extends RefCounted

## **THE LEADERSHIP AND LOCATION CARDS OF THE ARMY'S DETAIL COLUMN** (#956,
## `.claude/rules/client/leaders.md`; board `docs/prototypes/leaders/Army.dc.html`). All-`static`: the column hands in
## `ctx` (`units`, `unit`, `bands`, `leadership`, `distance`) and `act(action, id)`, which every control calls. Every
## range, reach and percent drawn here is a wire field.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

const ACT_CHOOSE := "choose"
const ACT_DETAILS := "details"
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

## A button that is its icon alone; the hover names it.
static func _icon_button(node_name: String, mark: String, tip: String, press: Callable) -> Button:
	var button := _button(node_name, "", "ghost", press)
	button.icon = HudSprites.for_mark(mark)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.expand_icon = true
	button.add_theme_constant_override("icon_max_width", V.LOCATION_ICON_SIZE)
	button.custom_minimum_size = V.LOCATION_BUTTON_SIZE
	button.tooltip_text = tip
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

## One group of the column: the framed block under its small-cap title. Returns the frame; add to `body(frame)`.
static func card(node_name: String, title: String, border: Color = HudStyle.LINE) -> PanelContainer:
	var panel := _frame(node_name, border)
	var head := _label(title, HudStyle.INK_DIM, V.CAP_FONT_SIZE)
	head.name = V.CARD_TITLE_NAME
	body(panel).add_child(head)
	return panel

static func body(panel: PanelContainer) -> VBoxContainer:
	return panel.get_child(0) as VBoxContainer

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

# ---- leadership --------------------------------------------------------------------------------------------------

## Who leads and what that gives: the leader, then a soldier unit's help in battle or a headquarters' command range
## and the units below it, and a soldier unit's next Military Leader last.
static func leadership_card(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	var leader: Dictionary = leadership.leader_row(ArmyLeadership.leader_id(unit))
	var lost := bool(unit.get("lost_leader", false)) and leader.is_empty()
	var panel := card(V.BLOCK_NAME, V.CAP_LEADERSHIP, HudStyle.WARN.darkened(0.3) if lost else HudStyle.LINE)
	var column := body(panel)
	var row := _row()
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
	var old := not leader.is_empty() and LeaderRules.is_old(leader)
	if old:
		var warning := _line(V.STAGE_WORDS[V.STAGE_OLD], HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		warning.name = "LeaderOld"
		words.add_child(warning)
	row.add_child(words)
	if leader.is_empty():
		column.add_child(row)
		if not ArmyLeadership.is_fixed(units, unit, leadership.camps()):
			row.add_child(_button(V.CHOOSE_UNIT_NAME, V.CHOOSE_BUTTON, "primary",
				func() -> void: act.call(ACT_CHOOSE, id)))
	else:
		var leader_id := ArmyLeadership.leader_id(unit)
		column.add_child(LeaderBlock.door(row, String(leader.get(V.KEY_NAME, "")), leader_id,
			func() -> void: act.call(ACT_DETAILS, leader_id), LeaderBlock.old_tip() if old else ""))
	var note := ""
	if bool(unit.get("shaken", false)):
		note = V.NOTE_SHAKEN
	elif ArmyLeadership.in_battle(unit):
		note = V.NOTE_IN_BATTLE
	elif ArmyLeadership.is_marching(unit) and not leader.is_empty():
		note = V.NOTE_MARCH_LED
	elif ArmyLeadership.is_marching(unit) and ArmyLeadership.party(units, unit).is_empty():
		note = V.NOTE_MARCH_NOBODY
	elif not ArmyLeadership.is_marching(unit) and not ArmyLeadership.is_walking(unit) \
			and ArmyLeadership.is_fixed(units, unit, leadership.camps()):
		note = V.NOTE_AWAY_NOBODY if leader.is_empty() else V.NOTE_AWAY
	if note != "":
		var line := _wrapped(note, HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		line.name = "LeaderNote"
		column.add_child(line)
	if ArmyLeadership.has_hq(unit):
		if ArmyLeadership.leader_id(unit) != V.NO_LEADER:
			_section(column, _range(ctx))
		var below := reports(ctx, act)
		if below != null:
			_section(column, below)
		# Under the units it covers: beside `Choose…` it reads as a second way to pick this unit's own leader.
		var fill := fill_button(ctx, act)
		if fill != null:
			column.add_child(fill)
	elif ArmyTree.holds_soldiers(unit):
		_section(column, _helpers(ctx, leadership, act))
	# A soldier unit counts toward its next Military Leader, on the bar a band's NEXT LEADER uses.
	if ArmyTree.holds_soldiers(unit):
		var points := float(unit.get("leader_points", 0.0))
		var bank := LeaderBlock.build_bank(V.BANK_HEAD_UNIT, points, float(unit.get("leader_price", 0.0)),
			LeaderBlock.military_sources(points), V.BANK_TIP_UNIT)
		if bank != null:
			_section(column, bank)
	return panel

static func _section(column: VBoxContainer, content: Control) -> void:
	column.add_child(_rule())
	column.add_child(content)

# ---- location --------------------------------------------------------------------------------------------------

## The unit's status (`At Ashby`, `Marching · supplied`, `2 Squads marching`), the word for one that is out.
static func status_label(units: Array, unit: Dictionary, bands: Dictionary) -> Label:
	var status := _wrapped(ArmyReport.status_text(units, unit, bands), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	status.name = HudArmyVocab.STATUS_NAME
	if HudArmyVocab.is_away(unit):
		status.add_theme_color_override("font_color", HudStyle.WARN if ArmyReport.is_out_of_supply(unit) else HudStyle.READY)
		HudWidgets.set_label_tooltip(status, HudArmyVocab.status_line(unit))
	return status

## Where the unit is, in words, and each place said once: the place a headquarters or a station names, or for a
## unit that is itself out, where it is bound (`Marching on Ashby`) and what food it carries; then the status, only
## where it says something more (how many Squads are out).
static func _place_lines(ctx: Dictionary) -> Array:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var bands: Dictionary = ctx["bands"]
	var out_marching := ArmyReport.is_marching(units, ArmyTree.id_of(unit))
	var text := ""
	if HudArmyVocab.is_away(unit):
		text = HudArmyVocab.status_line(unit)
	elif ArmyLeadership.has_hq(unit):
		if not (ArmyLeadership.is_marching(unit) and out_marching):
			text = _spot(ctx)
	elif not (ArmyLeadership.is_marching(unit) and out_marching):
		var where := ArmyStation.detail_where(units, ArmyTree.id_of(unit), bands)
		if where != "":
			text = V.STATIONED_FORMAT % where
	var lines: Array = []
	if text != "":
		var place := _wrapped(text, HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
		place.name = HudArmyVocab.STATION_AT_NAME
		lines.append(place)
	if text == "" or (out_marching and not ArmyTree.holds_soldiers(unit)):
		lines.append(status_label(units, unit, bands))
	if HudArmyVocab.is_away(unit):
		lines.append(UnitDetailView.supply_row(unit))
	return lines

## A headquarters' place in words.
static func _spot(ctx: Dictionary) -> String:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var bands: Dictionary = ctx["bands"]
	if ArmyLeadership.is_marching(unit):
		return V.SPOT_MARCHING
	var goal := String(unit.get("hq_goal_kind", ArmyLeadership.GOAL_CAMP))
	var camp := ArmyStation.band_label(bands, int(unit.get("hq_goal_band", 0)))
	var left := int(unit.get("hq_turns_left", 0))
	if left > 0:
		if goal == ArmyLeadership.GOAL_CAMP and camp != "":
			return V.SPOT_WALKING_FORMAT % [camp, V.turns(left)]
		return V.SPOT_MOVING_FORMAT % V.turns(left)
	if goal == ArmyLeadership.GOAL_CAMP and camp != "":
		return V.HQ_AT_FORMAT % camp
	if goal == "with":
		var beside: Dictionary = ArmyTree.index(units).get(int(unit.get("hq_goal_unit", 0)), {})
		if not beside.is_empty():
			return V.HQ_WITH_FORMAT % ArmyLeadership.title_of(beside)
	return V.HQ_IN_FIELD

## Where the unit is: the place in words, what threatens it, any walk under way, then Move…, Station… and the swap
## between the map and the order of battle together.
static func location_card(ctx: Dictionary, act: Callable) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	var hq := ArmyLeadership.has_hq(unit)
	var marching := ArmyLeadership.is_marching(unit)
	var panel := card(V.HQ_BLOCK_NAME, V.CAP_LOCATION)
	var column := body(panel)
	for line in _place_lines(ctx):
		column.add_child(line)
	if hq:
		# The Soldiers card counts everybody at the headquarters in the unit; this one's own are said only when others
		# below it have some too.
		var people := int(unit.get("hq_people", 0))
		if people != people_at_headquarters(units, id):
			column.add_child(_label(V.STAFF_FORMAT % V.people(people), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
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
	var buttons := HFlowContainer.new()
	buttons.name = V.LOCATION_BUTTONS_NAME
	buttons.add_theme_constant_override("h_separation", HudArmyVocab.COLUMN_SEPARATION)
	buttons.add_theme_constant_override("v_separation", HudArmyVocab.ROW_SEPARATION)
	column.add_child(buttons)
	if hq and not (marching and ArmyLeadership.leader_id(unit) == V.NO_LEADER):
		buttons.add_child(_icon_button(V.MOVE_NAME, V.MOVE_MARK, V.MOVE_BUTTON_TOOLTIP, func() -> void: act.call(ACT_MOVE, id)))
	var can_station := not marching and not ArmyLeadership.in_battle(unit) if hq else ArmyStation.offers_station(units, unit)
	if can_station:
		buttons.add_child(_icon_button(HudArmyVocab.STATION_BUTTON_NAME, HudArmyVocab.MARK_GARRISON,
			HudArmyVocab.STATION_BUTTON_TOOLTIP, func() -> void: act.call(ACT_STATION, id)))
	var on_map := bool(ctx.get("on_map", false))
	buttons.add_child(_icon_button(V.SWAP_NAME, HudArmyVocab.MARK_ORDER_OF_BATTLE if on_map else HudArmyVocab.MARK_MAP,
		V.SHOW_ORDER_OF_BATTLE if on_map else V.SHOW_ON_MAP, func() -> void: act.call(ACT_SWAP, id)))
	return panel

## A block's title line, in the NEXT LEADER head's style: the small-cap label, its figure large at the right.
static func _head(cap: String, figure: String) -> Control:
	var row := _row()
	var title := _line(cap, HudStyle.INK_DIM, V.CAP_FONT_SIZE)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(title)
	var number := _label(figure, HudStyle.INK, V.RANGE_FONT_SIZE)
	number.name = "BigFigure"
	row.add_child(number)
	return row

## The range figure, the medium word, and the split of the units under it by the reach their own rows state.
static func _range(ctx: Dictionary) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var column := VBoxContainer.new()
	column.name = V.RANGE_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	column.tooltip_text = V.RANGE_TIP
	column.add_child(_head(V.CAP_COMMAND_RANGE, V.hexes(int(unit.get("command_range", 0)))))
	column.add_child(_label(String(unit.get("command_medium", "")), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	if ArmyLeadership.is_empty_hq(unit):
		var nobody := _wrapped(V.RANGE_EMPTY, HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		nobody.name = "RangeEmpty"
		column.add_child(nobody)
		return column
	var counts := ArmyLeadership.split(ArmyLeadership.reach_under(units, ArmyTree.id_of(unit)))
	var whole := int(counts[ArmyLeadership.REACH_IN])
	var fading := int(counts[ArmyLeadership.REACH_FADING])
	var out := int(counts[ArmyLeadership.REACH_OUT])
	if whole + fading + out == 0:
		return column
	var bar := HBoxContainer.new()
	bar.name = "RangeSplit"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_constant_override("separation", V.SPLIT_GAP)
	var parts := PackedStringArray()
	for segment in [[whole, V.SPLIT_IN_COLOR, V.SPLIT_IN_COLOR, V.SPLIT_IN_FORMAT],
			[fading, V.SPLIT_FADING_COLOR, V.SPLIT_IN_COLOR, V.SPLIT_FADING_FORMAT],
			[out, Color(0, 0, 0, 0), HudStyle.WARN, V.SPLIT_OUT_FORMAT]]:
		if int(segment[0]) == 0:
			continue
		parts.append(String(segment[3]) % int(segment[0]))
		var part := Panel.new()
		# A Panel stops the pointer by default, which would swallow the block's tooltip.
		part.mouse_filter = Control.MOUSE_FILTER_IGNORE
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

## A soldier unit: the percent it fights at, and one row per helper.
static func _helpers(ctx: Dictionary, leadership: LeaderController, act: Callable) -> Control:
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var column := VBoxContainer.new()
	column.name = V.HELPERS_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	column.tooltip_text = V.HELP_TIP_FORMAT % _level_word(unit)
	var helpers: Array = unit.get("helpers", [])
	column.add_child(_head(V.CAP_HELP_IN_BATTLE, V.PERCENT_FORMAT % roundi(float(unit.get("help_percent", 0.0)))))
	if helpers.is_empty():
		var none := _wrapped(V.NO_HELP, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		none.name = "NoHelp"
		column.add_child(none)
		return column
	var by_id := ArmyTree.index(units)
	var distance: Callable = ctx.get("distance", Callable())
	for helper in helpers:
		var other: Dictionary = by_id.get(int(helper.get("unit", HudArmyVocab.NO_UNIT)), {})
		if other.is_empty():
			continue
		var other_id := ArmyTree.id_of(other)
		var own := other_id == ArmyTree.id_of(unit)
		var out := String(helper.get("reach", ArmyLeadership.REACH_IN)) != ArmyLeadership.REACH_IN and not own
		var leader_name := String(leadership.leader_row(int(helper.get("leader_id", 0))).get(V.KEY_NAME, ""))
		var title := leader_name
		var sub := V.HELPER_LEADS_FORMAT % _level_word(unit)
		var tip := V.HELPER_OWN_TIP_FORMAT % leader_name
		if not own:
			title = V.HELPER_TITLE_FORMAT % [leader_name,
				V.away(ArmyLeadership.hex_of(other), ArmyLeadership.hex_of(unit), distance)]
			if out:
				title += V.HELPER_EMPTY if ArmyLeadership.is_empty_hq(other) else V.HELPER_OUT
			sub = V.LEADS_UNIT_FORMAT % String(other.get(HudArmyVocab.UNIT_NAME_KEY, ""))
			tip = V.HELPER_OTHER_TIP_FORMAT % [leader_name, V.hexes(int(other.get("command_range", 0)))]
		var button := Button.new()
		button.name = "Helper_%d" % other_id
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size.y = V.UNIT_ROW_HEIGHT
		button.tooltip_text = tip
		HudStyle.apply_button(button, "ghost")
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
		var title_line := _line(title, HudStyle.WARN if out else HudStyle.INK, HudArmyVocab.SMALL_FONT_SIZE)
		title_line.name = "HelperTitle"
		words.add_child(title_line)
		var sub_line := _line(sub, HudStyle.INK_DIM, V.SMALL_FONT_SIZE)
		sub_line.name = "HelperSub"
		words.add_child(sub_line)
		row.add_child(words)
		var figure := _label(V.PERCENT_FORMAT % roundi(float(helper.get("percent", 0.0))), HudStyle.INK,
			HudArmyVocab.SMALL_FONT_SIZE)
		figure.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(figure)
		column.add_child(button)
	return column

# ---- soldiers and the units below --------------------------------------------------------------------------------

## The people at the headquarters of the unit and of every unit below it.
static func people_at_headquarters(units: Array, id: int) -> int:
	var under := ArmyTree.descendants(units, id)
	under[id] = true
	return ArmyLeadership.at_headquarters(units.filter(func(u): return under.has(ArmyTree.id_of(u))))

## `M at headquarters`, for a unit with one (the soldiers row counts the soldiers); `null` without.
static func at_headquarters_line(units: Array, unit: Dictionary) -> Label:
	if not ArmyLeadership.has_hq(unit):
		return null
	var line := _wrapped(V.AT_HEADQUARTERS_FORMAT % people_at_headquarters(units, ArmyTree.id_of(unit)), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	line.name = "SoldierSub"
	return line

static func fill_button(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var id := ArmyTree.id_of(unit)
	if not ArmyLeadership.has_hq(unit) or leadership.free_military_count() == 0 \
			or ArmyLeadership.empty_posts(units, id, leadership.camps()).is_empty():
		return null
	return _button(V.AUTO_FILL_NAME, V.AUTO_FILL_BUTTON, "primary", func() -> void: act.call(ACT_FILL, id))

## The heading's count: how many units there are, or under a leader how many of those they handle have soldiers,
## amber when over.
static func _units_count(leadership: LeaderController, unit: Dictionary, kids: Array) -> Label:
	var word := _level_word(kids[0])
	var leader: Dictionary = leadership.leader_row(ArmyLeadership.leader_id(unit))
	if leader.is_empty():
		return _label(V.counted(kids.size(), word), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	var has := int(unit.get(V.UNIT_HQ_UNITS_KEY, 0))
	var limit := int(unit.get(V.UNIT_HQ_LIMIT_KEY, 0))
	var label := _label(V.HQ_UNITS_FORMAT % [has, V.counted(limit, word)],
		HudStyle.WARN if has > limit else HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	label.name = V.HQ_UNITS_NAME
	HudWidgets.set_label_tooltip(label, V.HQ_UNITS_TIP % [leader[V.KEY_NAME], V.counted(limit, V.UNIT_WORD)])
	return label

## UNITS BELOW: the direct units of a headquarters, each with its leader.
static func reports(ctx: Dictionary, act: Callable) -> Control:
	var leadership: LeaderController = ctx["leadership"]
	var units: Array = ctx["units"]
	var unit: Dictionary = ctx["unit"]
	var kids := ArmyTree.children_of(units, ArmyTree.id_of(unit))
	if not ArmyLeadership.has_hq(unit) or kids.is_empty():
		return null
	var column := VBoxContainer.new()
	column.name = V.UNITS_BELOW_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var head := _row()
	head.add_child(_line("UNITS BELOW", HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	head.add_child(_units_count(leadership, unit, kids))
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
