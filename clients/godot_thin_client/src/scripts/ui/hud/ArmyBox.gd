class_name ArmyBox
extends RefCounted

## **ONE UNIT'S BOX ON THE ORG CHART** (`docs/plan_battles.md`, "The panel"): all-`static`, a fixed size from the vocab.
## Line 1 is the unit's symbol with its level mark, its name (ellipsis) and a small leader disc (the portrait, or a
## dashed ring with no leader); line 2 is the soldier fill bar (`SoldierFillBar`), a READY dot when anything in it is marching and an amber ⚠ when
## anything in it has a problem. No place name is drawn: a unit NOT where its parent is gets one small mark right after its name
## (the garrison palisade, or an amber → while it walks; `ArmyStation.mark_of`), its tooltip saying where. A unit IN A BATTLE keeps today's troop bar and morale / tired readout as extra lines.
## The box takes no input: the chart hit-tests clicks itself so a drag that starts on a box still pans.

## `unit` an `army` row; `selected` draws the 2px SIGNAL border; `marching` / `problem` say what is under it; `where` is
## `ArmyStation.mark_of`'s answer (`{kind, tip}`). `help_badge` is the arrival chip of a send mode (`ArmySendPick.badge_of`).
## `send` is `{}` outside a send mode, else `{tick, dim, color}`: `tick` is `ArmySendPick.ALL` / `SOME` / `NONE` or "" (a box
## that cannot be ticked draws no square), `dim` fades the contents of a box that cannot go, and `color` is the mode's ink
## for the square and the outline of a ticked box. `range_state` is `ArmyLeadership.range_state`'s answer, "" = no mark.
static func build(unit: Dictionary, size: Vector2, selected: bool, marching: bool, problem: bool,
		current_turn: int, place_mark: Dictionary = {}, help_badge: Dictionary = {}, send: Dictionary = {},
		led: Dictionary = {}, range_state: String = "") -> PanelContainer:
	var id := ArmyTree.id_of(unit)
	var mustering := MusterBook.status_text(unit)
	var box := PanelContainer.new()
	box.name = HudArmyVocab.CHART_BOX_NODE_FORMAT % id
	box.custom_minimum_size = size
	box.size = size
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	var tick := String(send.get("tick", ""))
	var ticked := tick != "" and tick != ArmySendPick.NONE
	style.border_color = HudStyle.LINE
	var border := HudArmyVocab.BOX_BORDER_NORMAL
	if selected:
		style.border_color = HudStyle.SIGNAL
		border = HudArmyVocab.BOX_BORDER_PICKED
	if ticked:
		style.border_color = send.get("color", HudStyle.SIGNAL)
		border = HudArmyVocab.SEND_PICKED_BORDER
	# An empty unit (nobody standing) wears the warning border unless a pick or a tick already colours it.
	if SoldierFillBar.is_empty_unit(unit) and not selected and not ticked:
		style.border_color = HudStyle.WARN
		border = HudArmyVocab.BOX_BORDER_EMPTY
	# The selected headquarters' units: a tint and pale edge in full reach, an amber edge out of it.
	var within := String(led.get("within", ""))
	if not selected and not ticked:
		if within == ArmyLeadership.REACH_IN:
			style.bg_color = HudArmyVocab.BOX_IN_RANGE_BG
			style.border_color = HudLeaderVocab.SPLIT_IN_COLOR
		elif within != "" or bool(led.get("amber", false)):
			style.border_color = HudStyle.WARN.darkened(HudArmyVocab.BOX_AMBER_DARKEN)
	style.set_border_width_all(border)
	style.set_corner_radius_all(HudArmyVocab.BOX_CORNER_RADIUS)
	style.content_margin_left = HudArmyVocab.BOX_PADDING_H
	style.content_margin_right = HudArmyVocab.BOX_PADDING_H
	style.content_margin_top = HudArmyVocab.BOX_PADDING_V
	style.content_margin_bottom = HudArmyVocab.BOX_PADDING_V
	box.add_theme_stylebox_override("panel", style)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", HudArmyVocab.BOX_ROW_GAP)
	if bool(send.get("dim", false)):
		column.modulate = Color(1.0, 1.0, 1.0, HudArmyVocab.SEND_DIM_ALPHA)
	box.add_child(column)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var symbol := ArmySymbol.make(unit)
	if SoldierFillBar.is_empty_unit(unit):
		symbol.modulate = Color(1.0, 1.0, 1.0, HudArmyVocab.EMPTY_SYMBOL_ALPHA)
	head.add_child(symbol)
	var name_label := Label.new()
	name_label.name = "UnitName"
	name_label.text = String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_font_size_override("font_size", HudArmyVocab.BOX_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	if led.is_empty():
		head.add_child(name_label)
	else:
		var names := VBoxContainer.new()
		names.mouse_filter = Control.MOUSE_FILTER_IGNORE
		names.add_theme_constant_override("separation", 0)
		names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		names.add_child(name_label)
		var sub := Label.new()
		sub.name = "LeaderLine"
		sub.text = String(led["sub"])
		sub.clip_text = true
		sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sub.add_theme_font_size_override("font_size", HudArmyVocab.BOX_LEADER_FONT_SIZE)
		sub.add_theme_color_override("font_color", HudStyle.WARN if bool(led["amber"]) else HudStyle.INK_DIM)
		names.add_child(sub)
		head.add_child(names)
	var place := _place_mark(place_mark)
	if place != null:
		head.add_child(place)
	if range_state != "":
		var bars := RangeMark.new()
		bars.name = HudArmyVocab.BOX_RANGE_MARK_NAME
		bars.state = range_state
		bars.custom_minimum_size = Vector2(HudArmyVocab.BOX_RANGE_MARK_SIZE, HudArmyVocab.BOX_RANGE_MARK_SIZE)
		bars.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(bars)
	var disc: Control
	if led.is_empty():
		disc = InitialsDisc.make(String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")), HudArmyVocab.BOX_DISC_SIZE, true)
	else:
		var leader: Dictionary = led["leader"]
		disc = LeaderPortrait.make(HudConst.PLAYER_FACTION_ID, leader.is_empty(), false,
			String(leader.get(HudLeaderVocab.KEY_NAME, "")), int(led["era"]))
		disc.custom_minimum_size = Vector2(HudArmyVocab.BOX_DISC_SIZE, HudArmyVocab.BOX_DISC_SIZE)
	disc.name = "Portrait"
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(disc)
	column.add_child(head)

	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var fill := SoldierFillBar.build(unit)
	if fill != null:
		line.add_child(fill)
	else:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(spacer)
	if marching:
		var dot := Dot.new()
		dot.name = "MarchingDot"
		dot.custom_minimum_size = Vector2(HudArmyVocab.BOX_DOT_SIZE, HudArmyVocab.BOX_DOT_SIZE)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(dot)
	if problem:
		var warn := Label.new()
		warn.name = "ProblemMark"
		warn.text = HudArmyVocab.BOX_WARN_TEXT
		warn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		warn.add_theme_font_size_override("font_size", HudArmyVocab.BOX_SOLDIERS_FONT_SIZE)
		warn.add_theme_color_override("font_color", HudStyle.WARN)
		line.add_child(warn)
	if bool(help_badge.get("show", false)):
		line.add_child(_help_badge(help_badge))
	column.add_child(line)
	# A unit gathering at a muster hex says how many are in, on a line of its own (the right-aligned `at <band>` has no room).
	if mustering != "":
		var gather := Label.new()
		gather.name = HudMusterVocab.BOX_LINE_NAME
		gather.text = mustering
		gather.clip_text = true
		gather.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		gather.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gather.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
		gather.add_theme_color_override("font_color", HudStyle.WARN)
		column.add_child(gather)

	var troops := TroopStatusBar.build(unit, current_turn) if HudArmyVocab.shows_troops(unit, current_turn) else null
	if troops != null:
		column.add_child(troops)
	var readout := UnitBattleReadout.build(unit, current_turn)
	if readout != null:
		column.add_child(readout)
	if tick != "":
		var mark := SendTick.new()
		mark.name = HudArmyVocab.SEND_TICK_NAME
		mark.state = tick
		mark.tint = send.get("color", HudStyle.SIGNAL)
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(mark)
	return box

## SEND MODES ONLY: the small number (or ✓) saying when this unit would stand at the camp, green before the army, amber after.
## A box built without `help_badge` carries none of these nodes.
static func _help_badge(badge: Dictionary) -> Control:
	var neutral := bool(badge.get("neutral", false))
	var tint := HudStyle.HEALTHY if bool(badge.get("before", false)) else HudStyle.WARN
	if neutral:
		tint = HudStyle.INK_DIM
	var chip := PanelContainer.new()
	chip.name = HudArmyVocab.SEND_BADGE_NAME if neutral else HudArmyVocab.HELP_BADGE_NAME
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(HudArmyVocab.HELP_BADGE_RADIUS)
	style.content_margin_left = HudArmyVocab.HELP_BADGE_PADDING_H
	style.content_margin_right = HudArmyVocab.HELP_BADGE_PADDING_H
	style.content_margin_top = HudArmyVocab.HELP_BADGE_PADDING_V
	style.content_margin_bottom = HudArmyVocab.HELP_BADGE_PADDING_V
	chip.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.name = HudArmyVocab.HELP_BADGE_TEXT_NAME
	label.text = String(badge.get("text", ""))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", HudArmyVocab.HELP_BADGE_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.GROUND)
	chip.add_child(label)
	return chip

## The tooltip on a box: `name · size · led by <leader>` or `… · no leader`.
## The small mark after the name: the garrison palisade or the amber walking arrow, `null` when the unit is where its parent is.
static func _place_mark(model: Dictionary) -> Control:
	var kind := String(model.get("kind", ArmyStation.KIND_NONE))
	if kind == ArmyStation.KIND_NONE:
		return null
	var size := Vector2(HudArmyVocab.BOX_PLACE_MARK_SIZE, HudArmyVocab.BOX_PLACE_MARK_SIZE)
	var mark: Control
	if kind == ArmyStation.KIND_WALKING:
		var arrow := Label.new()
		arrow.text = HudArmyVocab.BOX_WALK_GLYPH
		arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		arrow.add_theme_font_size_override("font_size", HudArmyVocab.BOX_NAME_FONT_SIZE)
		arrow.add_theme_color_override("font_color", HudStyle.WARN)
		mark = arrow
	else:
		var palisade := TextureRect.new()
		palisade.texture = HudSprites.for_mark(HudArmyVocab.MARK_GARRISON)
		palisade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		palisade.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark = palisade
	mark.name = HudArmyVocab.BOX_PLACE_MARK_NAME
	mark.custom_minimum_size = size
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.tooltip_text = String(model.get("tip", ""))
	mark.set_meta("kind", kind)
	return mark

static func tooltip(unit: Dictionary, current_turn: int) -> String:
	var line := _tooltip_head(unit)
	if HudArmyVocab.shows_troops(unit, current_turn):
		var troops := HudCampStoryVocab.troop_status(unit, current_turn)
		if troops != "":
			line += "\n" + troops
	return line

static func _tooltip_head(unit: Dictionary) -> String:
	var leader := String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")).strip_edges()
	var unit_name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var word := String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	if leader == "":
		return HudArmyVocab.BOX_TIP_NO_LEADER_FORMAT % [unit_name, word]
	return HudArmyVocab.BOX_TIP_LEADER_FORMAT % [unit_name, word, leader]

## The tick square of a send mode, hung off the box's top-left corner. Empty = not picked; filled with a check = every
## eligible leaf under the box picked; filled with a dash = some of them. Drawn from lines, so no font has to carry a glyph.
class SendTick extends Control:
	var state: String = ArmySendPick.NONE
	var tint: Color = HudStyle.SIGNAL

	func _draw() -> void:
		var side := HudArmyVocab.SEND_TICK_SIZE
		var origin := Vector2(-float(HudArmyVocab.BOX_PADDING_H), -float(HudArmyVocab.BOX_PADDING_V)) \
			- Vector2.ONE * HudArmyVocab.SEND_TICK_OVERHANG
		var square := Rect2(origin, Vector2(side, side))
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(HudArmyVocab.SEND_TICK_RADIUS)
		if state == ArmySendPick.NONE:
			box.bg_color = HudStyle.PANEL_SOLID
			box.border_color = HudStyle.INK_DIM
			box.set_border_width_all(int(HudArmyVocab.SEND_TICK_BORDER))
			draw_style_box(box, square)
			return
		box.bg_color = tint
		draw_style_box(box, square)
		var inset := HudArmyVocab.SEND_TICK_INSET
		var mid := square.get_center()
		if state == ArmySendPick.SOME:
			draw_line(Vector2(square.position.x + inset, mid.y), Vector2(square.end.x - inset, mid.y), HudStyle.GROUND,
				HudArmyVocab.SEND_TICK_STROKE)
			return
		var check := PackedVector2Array([Vector2(square.position.x + inset, mid.y),
			Vector2(square.position.x + side * 0.42, square.end.y - inset),
			Vector2(square.end.x - inset, square.position.y + inset)])
		draw_polyline(check, HudStyle.GROUND, HudArmyVocab.SEND_TICK_STROKE)

## The range mark: three signal bars, all lit when every leader above gives all their help here, some lit when some do,
## none lit and amber when none does.
class RangeMark extends Control:
	var state: String = ArmyLeadership.RANGE_ALL

	func _draw() -> void:
		var bars := HudArmyVocab.BOX_RANGE_MARK_BARS
		var lit := int(HudArmyVocab.BOX_RANGE_MARK_LIT[state])
		var tint := HudStyle.WARN if lit == 0 else HudStyle.HEALTHY
		var gap := HudArmyVocab.BOX_RANGE_MARK_GAP
		var width := (size.x - gap * float(bars - 1)) / float(bars)
		for index in range(bars):
			var tall := size.y * float(index + 1) / float(bars)
			var bar := Rect2(Vector2(float(index) * (width + gap), size.y - tall), Vector2(width, tall))
			if index < lit:
				draw_rect(bar, tint)
			else:
				var line := HudArmyVocab.BOX_RANGE_MARK_OUTLINE
				draw_rect(bar.grow(-line * 0.5), tint if lit == 0 else HudStyle.INK_DIM, false, line)

## The READY dot: a unit with anything marching.
class Dot extends Control:
	func _draw() -> void:
		draw_circle(size * 0.5, minf(size.x, size.y) * 0.5, HudStyle.READY)
