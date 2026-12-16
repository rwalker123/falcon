class_name ForceCard
extends PanelContainer

## **THE FORCE CARD** (`docs/plan_battles.md`, "Decided: Strength, Readiness and the force card (#1003)"): the whole of another
## people's force on one hex, opened from the tile card's army row or a "See their army ›" link when that hex holds two or more of
## its in-sight army units. A single unit still opens `EnemyArmyCard`.
##
## Top to bottom: who they are (the leader every unit shares when every unit is made out and has one, else `<people> army`),
## what they are doing, their Strength (the SUM of the units' ranges, known only when every unit's is), the soldiers (summed),
## their Readiness (Strength-weighted over the units whose Readiness is known) and the units as rows, indented by chain of
## command: leaders as header rows, a unit's row clickable to open that unit's own card, and the units not made out folded into
## one dashed row at the bottom. A view over `members` (sighted entries of one hex): it holds no game state, emits one signal per
## press, and `SubjectDrawerController` relays them. The Attack / Send recon row is pinned by the drawer like the single card's.

signal attack_requested(unit: int)
signal recon_requested(unit: int)
signal recall_requested(unit: int)
## A unit row was pressed: open that unit's own enemy-army card.
signal unit_requested(unit: int)

const CARD_PADDING := 10
const SECTION_GAP := 8
const TITLE_FONT := 14
const SUB_FONT := 11
const SMALL_FONT := 10
const BODY_FONT := 12
const BIG_FONT := 28
const BUTTON_FONT := 13
const BUTTON_HEIGHT := 34.0
const STATUS_RADIUS := 5
const STATUS_PAD_H := 10
const STATUS_PAD_V := 5
const BG_DARKEN := 0.62
const ROW_HEIGHT := 28.0
const ROW_GAP := 4
const ROW_PAD := 5
const INDENT := 10.0
const MARK_WIDTH := 20.0
const MARK_FONT := 10
const RANGE_WIDTH := 46.0
const BAR_WIDTH := 34.0
const BAR_HEIGHT := 8.0
const DASH := 5.0
const DASH_GAP := 3.0
const DASH_WIDTH := 1.2
const UNKNOWN_PAD := 7
## A learned-order mark on a unit row: the glyph square, the stance bar, and the gap between marks.
const ORDER_MARK_SIZE := 14.0
const ORDER_STANCE_BAR := Vector2(18.0, 6.0)
const ORDER_MARK_GAP := 3
## Every unit row reserves this slot for all three marks, so the bar and range columns line up whether or not a row has any.
const ORDER_SLOT_WIDTH := ORDER_STANCE_BAR.x + 2.0 * ORDER_MARK_SIZE + 2.0 * ORDER_MARK_GAP

## `render`'s `camp` / `recon` arguments are the single card's (`EnemyArmyCard.RECON_*_KEY`).
var actions := HBoxContainer.new()

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	actions.name = "ForceActions"
	actions.add_theme_constant_override("separation", SECTION_GAP)
	actions.visible = false

## Rebuild the card for `members` (the force's sighted entries) at `turn`.
func render(members: Array, turn: int, camp: Dictionary, recon: Dictionary) -> void:
	for child in get_children():
		child.queue_free()
		remove_child(child)
	name = "ForceCard"
	modulate = Color.WHITE
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.set_content_margin_all(CARD_PADDING)
	add_theme_stylebox_override("panel", box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", SECTION_GAP)
	add_child(column)
	if members.is_empty():
		return
	var lead: Dictionary = members[0]
	column.add_child(_header(members, lead))
	var status := HudArmyVocab.enemy_status(lead, turn, String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, "")))
	column.add_child(_status_band(status))
	column.add_child(_strength(members, camp))
	column.add_child(_readiness(members))
	column.add_child(_rows(members))
	_fill_actions(ArmyTree.force_target(members), recon)

# ---- header ---------------------------------------------------------------------------------------------------------

## The title: the leader every unit shares, else `<people> army`; the subtitle `<people> · N units seen`.
static func title_of(members: Array) -> String:
	var leader := ArmyTree.force_leader(members)
	var people := people_of(members)
	if not leader.is_empty() and String(leader.get(HudArmyVocab.CHAIN_NAME_KEY, "")) != "":
		return String(leader.get(HudArmyVocab.CHAIN_NAME_KEY, ""))
	return HudArmyVocab.FORCE_TITLE_FORMAT % people

static func people_of(members: Array) -> String:
	var people := String((members[0] as Dictionary).get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")).strip_edges() if not members.is_empty() else ""
	return people if people != "" else HudArmyVocab.SIGHTED_CARD_PEOPLE_FALLBACK

func _header(members: Array, _lead: Dictionary) -> Control:
	var names := VBoxContainer.new()
	names.name = "Header"
	names.add_theme_constant_override("separation", 0)
	var title := _label(title_of(members), TITLE_FONT, HudStyle.INK, "Name")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	names.add_child(title)
	names.add_child(_label(HudArmyVocab.FORCE_SUBTITLE_FORMAT % [people_of(members), members.size()], SUB_FONT,
		HudStyle.INK_DIM, "People"))
	return names

func _status_band(status: Dictionary) -> Control:
	var ink := HudStyle.INK_DIM
	match String(status["tone"]):
		HudArmyVocab.ENEMY_TONE_AMBER:
			ink = HudStyle.WARN
		HudArmyVocab.ENEMY_TONE_DANGER:
			ink = HudStyle.DANGER
		HudArmyVocab.ENEMY_TONE_GREY:
			ink = HudStyle.INK_FAINT
	var panel := PanelContainer.new()
	panel.name = "StatusBand"
	var style := StyleBoxFlat.new()
	style.bg_color = ink.darkened(BG_DARKEN)
	style.set_corner_radius_all(STATUS_RADIUS)
	style.content_margin_left = STATUS_PAD_H
	style.content_margin_right = STATUS_PAD_H
	style.content_margin_top = STATUS_PAD_V
	style.content_margin_bottom = STATUS_PAD_V
	panel.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SECTION_GAP)
	var text := _label(String(status["text"]), BODY_FONT, ink, "StatusText")
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(text)
	if String(status["detail"]) != "":
		var detail := _label(String(status["detail"]), SUB_FONT, ink, "StatusDetail")
		detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(detail)
	panel.add_child(row)
	return panel

# ---- strength and readiness -----------------------------------------------------------------------------------------

func _strength(members: Array, camp: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.name = "Strength"
	column.add_theme_constant_override("separation", 2)
	var total := ArmyTree.force_strength(members)
	if bool(total["known"]):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", SECTION_GAP)
		row.add_child(_label(HudArmyVocab.grouped_range(int(total["low"]), int(total["high"])), BIG_FONT, HudStyle.INK,
			"StrengthRange"))
		var unit := _label(HudArmyVocab.ENEMY_STRENGTH_UNIT, BODY_FONT, HudStyle.INK_DIM, "StrengthUnit")
		unit.size_flags_vertical = Control.SIZE_SHRINK_END
		row.add_child(unit)
		column.add_child(row)
		column.add_child(EnemyArmyCard.strength_bar(int(total["low"]), int(total["high"]), camp))
	else:
		column.add_child(_label(HudArmyVocab.ENEMY_STRENGTH_UNKNOWN, TITLE_FONT, HudStyle.INK_DIM, "StrengthUnknown"))
		var hint := _label(HudArmyVocab.ENEMY_STRENGTH_HINT_FORMAT % HudArmyVocab.intel_weapons_tiles, SUB_FONT,
			HudStyle.INK_FAINT, "StrengthHint")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(hint)
	var low := 0
	var high := 0
	for variant in members:
		low += HudArmyVocab.sighted_low(variant)
		high += HudArmyVocab.sighted_high(variant)
	var soldiers := _label(HudArmyVocab.ENEMY_SOLDIERS_FORMAT % HudArmyVocab.grouped_range(low, high), BODY_FONT,
		HudStyle.INK_DIM, "SoldiersLine")
	column.add_child(soldiers)
	return column

## The force's Readiness: the Strength-weighted mean over the units that have one; the chips sum their wounded and say Tired
## when any is.
func _readiness(members: Array) -> Control:
	var mean := HudArmyVocab.weighted_readiness(members, HudArmyVocab.SIGHTED_READINESS_KEY,
		HudArmyVocab.SIGHTED_HAS_READINESS_KEY, HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY)
	var wounded := 0
	var tired := false
	for variant in members:
		var entry: Dictionary = variant
		if not bool(entry.get(HudArmyVocab.SIGHTED_HAS_READINESS_KEY, false)):
			continue
		wounded += int(entry.get(HudArmyVocab.SIGHTED_WOUNDED_KEY, 0))
		tired = tired or float(entry.get(HudArmyVocab.SIGHTED_FATIGUE_KEY, 0.0)) > 0.0
	return ReadinessBlock.build({"known": mean["known"], "readiness": mean["value"],
		"chips": HudArmyVocab.readiness_chips(wounded, tired)})

# ---- the units ------------------------------------------------------------------------------------------------------

func _rows(members: Array) -> Control:
	var column := VBoxContainer.new()
	column.name = "Units"
	column.add_theme_constant_override("separation", ROW_GAP)
	var scale_max := 1.0
	for variant in members:
		var entry: Dictionary = variant
		if bool(entry.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)):
			scale_max = maxf(scale_max, float(entry.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0)))
	for row_variant in ArmyTree.force_rows(members):
		var row: Dictionary = row_variant
		match String(row["kind"]):
			"leader":
				column.add_child(_leader_row(row))
			"unit":
				column.add_child(_unit_row(row, scale_max))
			"unknown":
				column.add_child(_unknown_row(row["armies"]))
	return column

func _leader_row(row: Dictionary) -> Control:
	var leader: Dictionary = row["leader"]
	var line := HBoxContainer.new()
	line.name = "Leader_%d" % int(leader.get(HudArmyVocab.CHAIN_UNIT_KEY, 0))
	line.add_theme_constant_override("separation", ROW_GAP)
	line.add_child(_indent(int(row["depth"])))
	line.add_child(_mark(int(leader.get(HudArmyVocab.CHAIN_LEVEL_KEY, 0))))
	var name_label := _label(String(leader.get(HudArmyVocab.CHAIN_NAME_KEY, "")), SUB_FONT, HudStyle.INK_DIM, "LeaderName")
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	return line

func _unit_row(row: Dictionary, scale_max: float) -> Control:
	var army: Dictionary = row["army"]
	var unit := int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	var button := Button.new()
	button.name = "Unit_%d" % unit
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0.0, ROW_HEIGHT)
	button.tooltip_text = HudArmyVocab.SIGHTED_SEE_ARMY_TOOLTIP
	HudStyle.apply_link_button(button, HudStyle.INK)
	button.pressed.connect(func() -> void: unit_requested.emit(unit))
	var line := HBoxContainer.new()
	line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	line.offset_left = ROW_PAD
	line.offset_right = -ROW_PAD
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", ROW_GAP)
	line.add_child(_indent(int(row["depth"])))
	line.add_child(_mark(int(army.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))))
	var name_label := _label(String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")), BODY_FONT, HudStyle.INK, "UnitName")
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(name_label)
	var bar := StrengthBar.new()
	bar.name = "UnitBar"
	bar.compact = true
	bar.scale_max = scale_max
	bar.custom_minimum_size = Vector2(BAR_WIDTH, BAR_HEIGHT)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var has := bool(army.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false))
	var range_text := ""
	if has:
		bar.low = int(army.get(HudArmyVocab.SIGHTED_STRENGTH_LOW_KEY, 0))
		bar.high = int(army.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0))
		range_text = HudArmyVocab.grouped_range(bar.low, bar.high)
	else:
		range_text = HudArmyVocab.ENEMY_SOLDIERS_FORMAT % HudArmyVocab.grouped_range(HudArmyVocab.sighted_low(army),
			HudArmyVocab.sighted_high(army))
	line.add_child(bar)
	var range_label := _label(range_text, SUB_FONT, HudStyle.INK_DIM, "UnitRange")
	range_label.custom_minimum_size = Vector2(RANGE_WIDTH, 0.0)
	range_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	range_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(range_label)
	line.add_child(_order_marks(army))
	button.add_child(line)
	return button

## One small mark per order learned of this unit -- stance (the split bar), front line and pursuit (the single card's glyphs),
## each with the single card's own tooltip sentence. An order not learned shows nothing. The slot is always `ORDER_SLOT_WIDTH` wide.
func _order_marks(army: Dictionary) -> Control:
	var marks := HBoxContainer.new()
	marks.name = "OrderMarks"
	marks.add_theme_constant_override("separation", ORDER_MARK_GAP)
	marks.custom_minimum_size = Vector2(ORDER_SLOT_WIDTH, 0.0)
	marks.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_STANCE_KEY, false)):
		var share := clampf(float(army.get(HudArmyVocab.SIGHTED_DEFENCE_KEY, 0.0)), 0.0, 1.0)
		var bar := EnemyArmyCard.StanceBar.new()
		bar.name = "StanceMark"
		bar.share = share
		bar.custom_minimum_size = ORDER_STANCE_BAR
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.tooltip_text = HudArmyVocab.ENEMY_STANCE_TOOLTIP_FORMAT % roundi(share * HudArmyVocab.DEFENCE_PERCENT_SCALE)
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		marks.add_child(bar)
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_FRONT_KEY, false)):
		var front_key := String(army.get(HudArmyVocab.SIGHTED_FRONT_KEY, ""))
		marks.add_child(_glyph("FrontMark", EnemyArmyCard.GlyphBox.WEAR_DOWN if front_key == HudBattleVocab.FRONT_WEAR_DOWN
			else EnemyArmyCard.GlyphBox.STRIKE_HARD, String(HudBattleVocab.FRONT_LABELS.get(front_key, front_key))))
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_PURSUE_KEY, false)):
		var chase := bool(army.get(HudArmyVocab.SIGHTED_PURSUE_KEY, false))
		marks.add_child(_glyph("PursuitMark", EnemyArmyCard.GlyphBox.PURSUE if chase else EnemyArmyCard.GlyphBox.LET_GO,
			HudArmyVocab.ORDERS_PURSUE_ON if chase else HudArmyVocab.ORDERS_PURSUE_OFF))
	return marks

func _glyph(node_name: String, kind: String, tip: String) -> Control:
	var glyph := EnemyArmyCard.GlyphBox.new()
	glyph.name = node_name
	glyph.kind = kind
	glyph.ink = HudStyle.INK
	glyph.custom_minimum_size = Vector2(ORDER_MARK_SIZE, ORDER_MARK_SIZE)
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	glyph.tooltip_text = tip
	glyph.mouse_filter = Control.MOUSE_FILTER_PASS
	return glyph

## The units not made out, folded into one dashed row: their summed Strength range, or "Not enough to judge" when any lacks one.
func _unknown_row(armies: Array) -> Control:
	var panel := DashedPanel.new()
	panel.name = "CantMakeOut"
	panel.tooltip_text = HudArmyVocab.FORCE_UNKNOWN_ROW_TOOLTIP
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", ROW_GAP)
	var title := _label(HudArmyVocab.FORCE_UNKNOWN_ROW_TITLE, SUB_FONT, HudStyle.INK_DIM, "UnknownTitle")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(title)
	var total := ArmyTree.force_strength(armies)
	line.add_child(_label(HudArmyVocab.grouped_range(int(total["low"]), int(total["high"])) if bool(total["known"])
		else HudArmyVocab.ENEMY_STRENGTH_UNKNOWN, SUB_FONT, HudStyle.INK_DIM, "UnknownRange"))
	panel.add_child(line)
	return panel

func _indent(depth: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(INDENT * float(depth), 0.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer

func _mark(level: int) -> Label:
	var mark := _label(ArmyTree.level_mark(level), MARK_FONT, HudStyle.INK_DIM, "Mark")
	mark.custom_minimum_size = Vector2(MARK_WIDTH, 0.0)
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return mark

# ---- buttons --------------------------------------------------------------------------------------------------------

## Attack and Send recon act on the force's largest unit (`ArmyTree.force_target`), the way the single card's do on its unit.
func _fill_actions(lead: Dictionary, recon: Dictionary) -> void:
	for child in actions.get_children():
		child.queue_free()
		actions.remove_child(child)
	actions.visible = true
	var unit := int(lead.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	var attack := Button.new()
	attack.name = "ArmyAttackButton"
	attack.text = HudArmyVocab.SIGHTED_CARD_ATTACK_TEXT
	attack.tooltip_text = HudArmyVocab.SIGHTED_CARD_ATTACK_TOOLTIP
	_style_button(attack, "armed")
	attack.pressed.connect(func() -> void: attack_requested.emit(unit))
	actions.add_child(attack)
	var following := bool(recon.get(EnemyArmyCard.RECON_FOLLOWING_KEY, false))
	var free := bool(recon.get(EnemyArmyCard.RECON_FREE_KEY, true))
	var button := Button.new()
	button.name = "ArmyReconButton"
	button.text = HudArmyVocab.ENEMY_BUTTON_RECALL if following else HudArmyVocab.ENEMY_BUTTON_RECON
	button.tooltip_text = HudArmyVocab.ENEMY_BUTTON_RECALL_TOOLTIP if following \
		else (HudArmyVocab.ENEMY_BUTTON_RECON_TOOLTIP if free else HudArmyVocab.ENEMY_BUTTON_RECON_NONE_FREE)
	button.disabled = not following and not free
	_style_button(button, "ghost")
	button.pressed.connect(func() -> void: recall_requested.emit(unit) if following else recon_requested.emit(unit))
	actions.add_child(button)

func _style_button(button: Button, variant: String) -> void:
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, BUTTON_HEIGHT)
	button.add_theme_font_size_override("font_size", BUTTON_FONT)
	HudStyle.apply_button(button, variant)

func _label(text: String, font_size: int, ink: Color, node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

## The "can't make them out" row: a padded box with a dashed outline.
class DashedPanel extends PanelContainer:
	func _init() -> void:
		var style := StyleBoxEmpty.new()
		style.set_content_margin_all(ForceCard.UNKNOWN_PAD)
		add_theme_stylebox_override("panel", style)

	func _draw() -> void:
		var ink := HudStyle.INK_FAINT
		var rect := Rect2(Vector2.ZERO, size)
		var corners := [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
		for i in range(4):
			var from: Vector2 = corners[i]
			var to: Vector2 = corners[(i + 1) % 4]
			var length := from.distance_to(to)
			var step := (to - from) / maxf(length, 1.0)
			var at := 0.0
			while at < length:
				var stop := minf(at + ForceCard.DASH, length)
				draw_line(from + step * at, from + step * stop, ink, ForceCard.DASH_WIDTH)
				at += ForceCard.DASH + ForceCard.DASH_GAP
