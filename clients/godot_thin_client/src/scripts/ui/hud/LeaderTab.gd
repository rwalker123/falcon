class_name LeaderTab
extends RefCounted

## **THE FACTION PAGE'S LEADERS TAB** (#956, `.claude/rules/client/leaders.md`): the kind chips, the search
## field and the IN THE POOL / LEADING rows, each a block of the zone's one column so the bottom dock flows
## them and the side dock stacks them. A row never lists places: `Assign` / `Move` opens the assign panel.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

## `view`: `{faction, leaders, places, filter, query, highlight}`. `on_filter(kind)`, `on_query(text)`,
## `on_assign(leader_id)`, `on_open(leader_id)` (the row's portrait and name). Returns `{column, field, highlighted}`.
static func build(view: Dictionary, on_filter: Callable, on_query: Callable, on_assign: Callable,
		on_open: Callable) -> Dictionary:
	var leaders: Array = view["leaders"]
	var by_key := LeaderRules.index_places(view["places"])
	var filter := String(view["filter"])
	var column := HudWidgets.make_zone_column()
	var head := HudWidgets.make_zone_block()
	var chips := HFlowContainer.new()
	for entry in LeaderRules.kind_chips(leaders):
		var kind := String(entry["kind"])
		var chip := Button.new()
		chip.text = String(entry["label"])
		chip.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(chip, "primary" if kind == filter else "ghost")
		HudWidgets.compact(chip, V.SMALL_FONT_SIZE, V.CHIP_PADDING_V)
		chip.set_meta(V.CHIP_META, kind)
		chip.pressed.connect(func() -> void: on_filter.call_deferred(kind))
		chips.add_child(chip)
	head.add_child(chips)
	var field := LineEdit.new()
	field.text = String(view["query"])
	field.placeholder_text = V.TAB_SEARCH_PLACEHOLDER
	field.set_meta(V.SEARCH_META, true)
	HudStyle.apply_line_edit(field)
	field.text_changed.connect(func(text: String) -> void: on_query.call_deferred(text))
	head.add_child(field)
	column.add_child(head)
	var highlighted: Control = null
	for group in LeaderRules.tab_groups(leaders, by_key, filter, String(view["query"])):
		var cap := LeaderSheet._cap("%s  %d" % [group["label"], (group["rows"] as Array).size()])
		FlowColumns.keep_with_next(cap)
		column.add_child(cap)
		for leader in group["rows"]:
			var row := _row(int(view["faction"]), leader, view["places"], by_key, int(view["highlight"]), on_assign,
				on_open)
			if int(leader[V.KEY_ID]) == int(view["highlight"]):
				highlighted = row
			column.add_child(row)
	return {"column": column, "field": field, "highlighted": highlighted}

static func _row(faction: int, leader: Dictionary, places: Array, by_key: Dictionary, highlight: int,
		on_assign: Callable, on_open: Callable) -> Control:
	var id := int(leader[V.KEY_ID])
	var panel := PanelContainer.new()
	panel.set_meta(V.TAB_ROW_META, id)
	panel.custom_minimum_size.y = V.TAB_ROW_HEIGHT
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(id == highlight))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", V.ROW_GAP)
	panel.add_child(line)
	var portrait := LeaderPortrait.make(faction, false, false, String(leader[V.KEY_NAME]),
		LeaderRules.era_for(leader, by_key))
	var face := HBoxContainer.new()
	face.add_theme_constant_override("separation", V.ROW_GAP)
	face.add_child(LeaderSheet._boxed(portrait, V.TAB_PORTRAIT))
	var words := LeaderSheet._stack(0.0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The life stage sits beside the name, which is never cut for it: the line under it already runs out of room.
	var named := HBoxContainer.new()
	named.add_theme_constant_override("separation", V.ROW_GAP)
	named.add_child(LeaderSheet._label(String(leader[V.KEY_NAME]), V.BODY_FONT_SIZE, HudStyle.INK))
	named.add_child(LeaderSheet.stage_line("", leader, V.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	words.add_child(named)
	var held := LeaderRules.held_key(leader)
	var where := LeaderRules.where(leader, by_key) if by_key.has(held) \
		else V.TAB_FROM_FORMAT % LeaderRules.home_label(leader, places, by_key)
	# What a leader is and where wraps, so no name is cut.
	var sub := LeaderSheet._label(V.TAB_ROW_SUB_FORMAT % [leader[V.KEY_SPECIALTY_WORD], where],
		V.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(sub)
	face.add_child(words)
	var door := LeaderBlock.door(face, String(leader[V.KEY_NAME]), id, func() -> void: on_open.call(id))
	door.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(door)
	var experience := LeaderSheet._label(str(LeaderRules.experience(leader)), V.BODY_FONT_SIZE, HudStyle.INK)
	experience.tooltip_text = V.EXPERIENCE_WORD
	line.add_child(experience)
	var button := Button.new()
	button.text = V.ASSIGN_BUTTON if held == "" else V.MOVE_BUTTON
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(button, "ghost")
	HudWidgets.compact(button, V.SMALL_FONT_SIZE, V.CHIP_PADDING_V)
	button.set_meta(V.TAB_BUTTON_META, id)
	button.pressed.connect(func() -> void: on_assign.call(id))
	line.add_child(button)
	return panel
