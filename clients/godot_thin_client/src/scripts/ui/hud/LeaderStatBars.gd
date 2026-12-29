class_name LeaderStatBars
extends RefCounted

## **A LEADER'S STATISTICS AS BARS** (#956, `.claude/rules/client/leaders.md`): the one builder every screen uses.
## Which statistics there are, their names, descriptions and order are the `leaders` section's `statistics`; a
## leader row carries only `{id, fill}` against them. All-`static`, and nothing here knows a statistic by name.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

## The leader's statistics in `defs` order: a name and a fill bar each, no figure, the wire's description on hover.
## `V.STAT_LINES_PER_COLUMN` to a column. `null` for a leader with no rows.
static func build(leader: Dictionary, defs: Array) -> Control:
	var fills := {}
	for row in leader.get(V.KEY_STATISTICS, []):
		fills[String(row[V.KEY_ID])] = float(row[V.KEY_FILL])
	var drawn := defs.filter(func(def): return fills.has(String(def[V.KEY_ID])))
	if drawn.is_empty():
		return null
	var columns := HBoxContainer.new()
	columns.name = V.STATS_NAME
	columns.mouse_filter = Control.MOUSE_FILTER_PASS
	columns.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	columns.add_theme_constant_override("separation", V.STAT_COLUMN_GAP)
	var grid: GridContainer = null
	for i in drawn.size():
		if i % V.STAT_LINES_PER_COLUMN == 0:
			grid = GridContainer.new()
			grid.columns = 2
			grid.mouse_filter = Control.MOUSE_FILTER_PASS
			grid.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			grid.add_theme_constant_override("h_separation", V.STAT_NAME_GAP)
			grid.add_theme_constant_override("v_separation", 0)
			columns.add_child(grid)
		var id := String(drawn[i][V.KEY_ID])
		var tip := String(drawn[i].get(V.KEY_DESCRIPTION, ""))
		var name_label := LeaderSheet._label(String(drawn[i][V.KEY_NAME]), V.STAT_FONT_SIZE, HudStyle.INK_DIM)
		name_label.tooltip_text = tip
		grid.add_child(name_label)
		var fill_bar := bar(1.0, float(fills[id]))
		fill_bar.custom_minimum_size = Vector2(V.STAT_BAR_WIDTH, V.STAT_BAR_HEIGHT)
		fill_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		fill_bar.mouse_filter = Control.MOUSE_FILTER_PASS
		fill_bar.tooltip_text = tip
		fill_bar.set_meta(V.STAT_META, id)
		grid.add_child(fill_bar)
	return columns

## A figureless bar in the leader screens' look, which the experience bar shares.
static func bar(max_value: float, value: float) -> ProgressBar:
	var out := ProgressBar.new()
	out.show_percentage = false
	out.step = 0.0
	out.max_value = max_value
	out.value = value
	var back := StyleBoxFlat.new()
	back.bg_color = HudStyle.LINE_SOFT
	var front := StyleBoxFlat.new()
	front.bg_color = HudStyle.SIGNAL
	out.add_theme_stylebox_override("background", back)
	out.add_theme_stylebox_override("fill", front)
	return out
