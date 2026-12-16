class_name EnemyArmyCard
extends PanelContainer

## **THE ENEMY-ARMY CARD — THE SCOUTING REPORT** (`docs/plan_battles.md`, "Decided: what a sighting tells (#971)").
##
## One read-only card for another people's sighted army, reached from the tile card's army row and from the warning and
## At-the-gates cards' *See their army ›*. Top to bottom: who they are and how well we know them, what they are doing,
## how strong (the Strength range that narrows, against our camp's Strength at the camp they close on), the soldiers line
## (the count and the commonest weapons seen), how fit they are (Readiness: a gauge, a word and the reasons) and their orders
## as far as recon has followed them. A fact not yet learned is a placeholder saying how to learn it, never a blank. An army
## out of sight is the same card, faded.
##
## A view over a sighted-army Dictionary (`render`): it holds no game state and emits one signal per press, which
## `SubjectDrawerController` relays. The words are `HudArmyVocab`'s (`ENEMY_*`), the colours `HudStyle`'s.

signal attack_requested(unit: int)
signal recon_requested(unit: int)
signal recall_requested(unit: int)

## `render`'s `camp` argument: `{name, soldiers}` of OUR camp the army closes on / stands at the gates of, `{}` otherwise.
## `render`'s `recon` argument: `{following: bool, free: bool}` -- one of our recon parties follows this army / a hand is
## free to send as recon.
const RECON_FOLLOWING_KEY := "following"
const RECON_FREE_KEY := "free"

# ---- sizes ----------------------------------------------------------------------------------------------------------
const CARD_PADDING := 10
const SECTION_GAP := 8
const SYMBOL_HALF := 14.0
const SYMBOL_BOX_WIDTH := 44.0
const SYMBOL_PAD := 2.0
const MARK_FONT := 10
const MARK_GAP := 2.0
const TITLE_FONT := 14
const SUB_FONT := 11
const SMALL_FONT := 10
const BODY_FONT := 12
const BIG_FONT := 28
const BUTTON_FONT := 13
const BUTTON_HEIGHT := 34.0
const EYE_SIZE := Vector2(24.0, 14.0)
const PIP_COUNT := 5
const PIP_SIZE := Vector2(4.0, 6.0)
const PIP_GAP := 2.0
const EYE_PIPS_GAP := 3.0
const STATUS_RADIUS := 5
const STATUS_PAD_H := 10
const STATUS_PAD_V := 5
const STATUS_ARROW := Vector2(12.0, 12.0)
const TILE_RADIUS := 6
const TILE_GAP := 6
const TILE_BG_LIGHTEN := 0.04
const COUNT_ROW_HEIGHT := 26.0
const SOLDIERS_FONT := 12
const UNKNOWN_FONT := 18
const TILE_PAD := 7
const TRACK_HEIGHT := 14.0
const TRACK_DOT := 5.0
const TRACK_LINE := 3.0
const TRACK_MARGIN := 10.0
const ORDER_GLYPH_HEIGHT := 26.0
const STANCE_BAR := Vector2(64.0, 10.0)
const UNKNOWN_FADE := 0.55
const FADED_MODULATE := Color(0.72, 0.72, 0.72, 0.82)
const BG_DARKEN := 0.62
const HEADER_WASH := 0.06
const RECON_ICON := 14.0
const STROKE := 1.6
const STROKE_FINE := 1.2

# ---- palette (all `HudStyle`) ---------------------------------------------------------------------------------------
static func _ink() -> Color: return HudStyle.INK
static func _dim() -> Color: return HudStyle.INK_DIM
static func _faint() -> Color: return HudStyle.INK_FAINT
static func _tile_bg() -> Color: return HudStyle.PANEL_SOLID.lightened(TILE_BG_LIGHTEN)
static func _tile_line() -> Color: return HudStyle.LINE

## The action row (Attack / Send recon / Recall recon). It is NOT inside the card: the drawer mounts it under its scrolling
## body so the buttons stay in view however tall the card is. `render` fills it; it is hidden when there is nothing to press.
var actions := HBoxContainer.new()

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	actions.name = "EnemyArmyActions"
	actions.add_theme_constant_override("separation", SECTION_GAP)
	actions.visible = false

## Rebuild the card for `army` (a `sighted` entry) at `turn`.
func render(army: Dictionary, turn: int, camp: Dictionary, recon: Dictionary) -> void:
	for child in get_children():
		child.queue_free()
		remove_child(child)
	name = "EnemyArmyCard"
	var in_sight := bool(army.get("in_sight", true))
	var scouts := String(army.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS
	modulate = Color.WHITE if in_sight else FADED_MODULATE
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.set_content_margin_all(CARD_PADDING)
	add_theme_stylebox_override("panel", box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", SECTION_GAP)
	add_child(column)
	column.add_child(_header(army, turn))
	var status := HudArmyVocab.enemy_status(army, turn, String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, "")))
	column.add_child(_status_band(status))
	column.add_child(_strength(army, scouts, camp))
	if not scouts:
		column.add_child(_readiness(army, turn))
	if not scouts:
		column.add_child(_orders(army))
	_fill_actions(army, scouts, recon, in_sight)

# ---- header ---------------------------------------------------------------------------------------------------------

func _header(army: Dictionary, turn: int) -> Control:
	var row := HBoxContainer.new()
	row.name = "Header"
	row.add_theme_constant_override("separation", SECTION_GAP)
	var symbol := SymbolBox.new()
	symbol.spec = UnitSymbolRenderer.sighted_spec(army, turn, HudArmyVocab.sighted_low(army))
	symbol.custom_minimum_size = Vector2(SYMBOL_BOX_WIDTH, symbol.total_height())
	row.add_child(symbol)
	var names := VBoxContainer.new()
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_theme_constant_override("separation", 0)
	var title := _label(String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")), TITLE_FONT, _ink(), "Name")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	names.add_child(title)
	var people := String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")).strip_edges()
	if people == "":
		people = HudArmyVocab.SIGHTED_CARD_PEOPLE_FALLBACK
	var level_word := String(army.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	names.add_child(_label(people if level_word == "" else "%s · %s" % [people, level_word], SUB_FONT, _dim(), "People"))
	row.add_child(names)
	var eye := EyeBox.new()
	eye.name = "Certainty"
	eye.lit = roundi(clampf(float(army.get(HudArmyVocab.SIGHTED_CERTAINTY_KEY, 0.0)), 0.0, 1.0) * PIP_COUNT)
	eye.custom_minimum_size = Vector2(EYE_SIZE.x, EYE_SIZE.y + EYE_PIPS_GAP + PIP_SIZE.y)
	eye.tooltip_text = HudArmyVocab.SIGHTED_CARD_CERTAINTY_TOOLTIP
	eye.mouse_filter = Control.MOUSE_FILTER_PASS
	eye.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(eye)
	return row

# ---- status band ----------------------------------------------------------------------------------------------------

func _status_band(status: Dictionary) -> Control:
	var tone := String(status["tone"])
	var ink := _dim()
	match tone:
		HudArmyVocab.ENEMY_TONE_AMBER:
			ink = HudStyle.WARN
		HudArmyVocab.ENEMY_TONE_DANGER:
			ink = HudStyle.DANGER
		HudArmyVocab.ENEMY_TONE_GREY:
			ink = _faint()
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
	var arrow := GlyphBox.new()
	arrow.kind = GlyphBox.ARROW
	arrow.ink = ink
	arrow.custom_minimum_size = STATUS_ARROW
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(arrow)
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

# ---- strength -------------------------------------------------------------------------------------------------------

## The headline: the Strength range in large type with the word beside it, the bar under it (solid to low, striped to high,
## our camp's Strength as the blue mark), then the soldiers line. With no weapons read yet it says there is not enough to
## judge and how to learn it, and draws no bar. A recon party (`scouts`) has no Strength: it reads its hands, as before.
func _strength(army: Dictionary, scouts: bool, camp: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.name = "Strength"
	column.add_theme_constant_override("separation", 2)
	var low := HudArmyVocab.sighted_low(army)
	var high := HudArmyVocab.sighted_high(army)
	var known := bool(army.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)) and not scouts
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SECTION_GAP)
	if scouts:
		row.add_child(_label(HudArmyVocab.range_text(low, high), BIG_FONT, _ink(), "Count"))
		var hands := _label(HudArmyVocab.ENEMY_COUNT_UNIT_HANDS, BODY_FONT, _dim(), "CountUnit")
		hands.size_flags_vertical = Control.SIZE_SHRINK_END
		row.add_child(hands)
		column.add_child(row)
		return column
	if known:
		var s_low := int(army.get(HudArmyVocab.SIGHTED_STRENGTH_LOW_KEY, 0))
		var s_high := int(army.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0))
		row.add_child(_label(HudArmyVocab.grouped_range(s_low, s_high), BIG_FONT, _ink(), "StrengthRange"))
		var unit := _label(HudArmyVocab.ENEMY_STRENGTH_UNIT, BODY_FONT, _dim(), "StrengthUnit")
		unit.size_flags_vertical = Control.SIZE_SHRINK_END
		row.add_child(unit)
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(spacer)
		var note := _label(HudArmyVocab.ENEMY_COUNT_EXACT if low >= high else HudArmyVocab.ENEMY_COUNT_GUESS,
			SMALL_FONT, _faint(), "CountNote")
		note.size_flags_vertical = Control.SIZE_SHRINK_END
		row.add_child(note)
		column.add_child(row)
		column.add_child(strength_bar(s_low, s_high, camp))
	else:
		column.add_child(_label(HudArmyVocab.ENEMY_STRENGTH_UNKNOWN, TITLE_FONT, _dim(), "StrengthUnknown"))
		var hint := _label(HudArmyVocab.ENEMY_STRENGTH_HINT_FORMAT % HudArmyVocab.intel_weapons_tiles, SUB_FONT, _faint(),
			"StrengthHint")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(hint)
	var soldiers := _label(HudArmyVocab.soldiers_line(army), SOLDIERS_FONT, _dim(), "SoldiersLine")
	soldiers.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(soldiers)
	return column

## The Strength bar with its one tooltip sentence; `camp` (`{name, strength}`) puts our camp's Strength on it as the blue mark.
static func strength_bar(low: int, high: int, camp: Dictionary) -> StrengthBar:
	var bar := StrengthBar.new()
	bar.name = "StrengthBar"
	bar.low = low
	bar.high = high
	var camp_name := String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, ""))
	var mine := int(camp.get(HudArmyVocab.ENEMY_RECON_STRENGTH_KEY, -1))
	if camp_name != "" and mine >= 0:
		bar.mine = mine
		bar.mine_label = HudArmyVocab.ENEMY_CAMP_TICK_FORMAT % [camp_name, mine]
	bar.custom_minimum_size = Vector2(0.0, COUNT_ROW_HEIGHT)
	bar.tooltip_text = HudArmyVocab.ENEMY_STRENGTH_TOOLTIP_CAMP_FORMAT % camp_name if bar.mine >= 0 \
		else HudArmyVocab.ENEMY_STRENGTH_TOOLTIP
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	return bar

# ---- readiness ------------------------------------------------------------------------------------------------------

## The Readiness block for one sighted army, with the turn it was read stamped when that was not this turn.
func _readiness(army: Dictionary, turn: int) -> Control:
	var known := bool(army.get(HudArmyVocab.SIGHTED_HAS_READINESS_KEY, false))
	var seen := int(army.get(HudArmyVocab.SIGHTED_WOUNDED_SEEN_KEY, turn))
	return ReadinessBlock.build({
		"known": known,
		"readiness": float(army.get(HudArmyVocab.SIGHTED_READINESS_KEY, 0.0)),
		"tier": HudArmyVocab.readiness_tier_of_word(String(army.get(HudArmyVocab.SIGHTED_READINESS_WORD_KEY, ""))),
		"chips": HudArmyVocab.readiness_chips(int(army.get(HudArmyVocab.SIGHTED_WOUNDED_KEY, 0)),
			float(army.get(HudArmyVocab.SIGHTED_FATIGUE_KEY, 0.0)) > 0.0),
		"seen_turn": seen if known and seen < turn else -1,
	})

# ---- their orders ---------------------------------------------------------------------------------------------------

func _orders(army: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.name = "Orders"
	var style := StyleBoxFlat.new()
	style.bg_color = _tile_bg()
	style.border_color = _tile_line()
	style.set_border_width_all(1)
	style.set_corner_radius_all(TILE_RADIUS)
	style.set_content_margin_all(TILE_PAD)
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", TILE_GAP)
	var followed := int(army.get(HudArmyVocab.SIGHTED_FOLLOWED_KEY, 0))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", TILE_GAP)
	var title := _label(HudArmyVocab.ENEMY_ORDERS_HEADER, SMALL_FONT, _dim(), "OrdersTitle")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var recon_mark := HudSprites.for_mark("scout")
	if recon_mark != null:
		var icon := TextureRect.new()
		icon.texture = recon_mark
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = Vector2(RECON_ICON, RECON_ICON)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(icon)
	var follow_text := HudArmyVocab.ENEMY_ORDERS_FOLLOW_PROMPT
	if followed > 0:
		follow_text = HudArmyVocab.ENEMY_ORDERS_FOLLOWED_ONE if followed == 1 \
			else HudArmyVocab.ENEMY_ORDERS_FOLLOWED_FORMAT % followed
	head.add_child(_label(follow_text, SUB_FONT, _dim(), "Followed"))
	column.add_child(head)
	var has_stance := bool(army.get(HudArmyVocab.SIGHTED_HAS_STANCE_KEY, false))
	var has_front := bool(army.get(HudArmyVocab.SIGHTED_HAS_FRONT_KEY, false))
	var has_pursue := bool(army.get(HudArmyVocab.SIGHTED_HAS_PURSUE_KEY, false))
	var track := TrackBox.new()
	track.name = "Track"
	track.known = [has_stance, has_front, has_pursue]
	track.custom_minimum_size = Vector2(0.0, TRACK_HEIGHT)
	column.add_child(track)
	var columns := HBoxContainer.new()
	columns.name = "OrderColumns"
	columns.add_theme_constant_override("separation", TILE_GAP)
	var share := clampf(float(army.get(HudArmyVocab.SIGHTED_DEFENCE_KEY, 0.0)), 0.0, 1.0)
	var stance_label := HudArmyVocab.ORDERS_STANCE_FORMAT % roundi(share * HudArmyVocab.DEFENCE_PERCENT_SCALE)
	var stance := _order_column(has_stance, HudArmyVocab.ENEMY_ORDERS_STANCE_LABEL, stance_label, "Stance")
	if has_stance:
		var bar := StanceBar.new()
		bar.share = share
		bar.custom_minimum_size = STANCE_BAR
		bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.tooltip_text = HudArmyVocab.ENEMY_STANCE_TOOLTIP_FORMAT % roundi(share * HudArmyVocab.DEFENCE_PERCENT_SCALE)
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		(stance.get_meta("glyph") as Control).add_child(bar)
	columns.add_child(stance)
	var front_key := String(army.get(HudArmyVocab.SIGHTED_FRONT_KEY, ""))
	var front := _order_column(has_front, HudArmyVocab.ENEMY_ORDERS_FRONT_LABEL,
		String(HudBattleVocab.FRONT_LABELS.get(front_key, front_key)), "Front")
	if has_front:
		var glyph := GlyphBox.new()
		glyph.kind = GlyphBox.WEAR_DOWN if front_key == HudBattleVocab.FRONT_WEAR_DOWN else GlyphBox.STRIKE_HARD
		glyph.ink = _ink()
		glyph.custom_minimum_size = Vector2(ORDER_GLYPH_HEIGHT, ORDER_GLYPH_HEIGHT)
		(front.get_meta("glyph") as Control).add_child(glyph)
	columns.add_child(front)
	var chase := bool(army.get(HudArmyVocab.SIGHTED_PURSUE_KEY, false))
	var pursue := _order_column(has_pursue, HudArmyVocab.ENEMY_ORDERS_PURSUE_LABEL,
		HudArmyVocab.ORDERS_PURSUE_ON if chase else HudArmyVocab.ORDERS_PURSUE_OFF, "Pursuit")
	if has_pursue:
		var glyph := GlyphBox.new()
		glyph.kind = GlyphBox.PURSUE if chase else GlyphBox.LET_GO
		glyph.ink = _ink()
		glyph.custom_minimum_size = Vector2(ORDER_GLYPH_HEIGHT, ORDER_GLYPH_HEIGHT)
		(pursue.get_meta("glyph") as Control).add_child(glyph)
	columns.add_child(pursue)
	column.add_child(columns)
	panel.add_child(column)
	return panel

## One of the three order columns: a glyph slot over a label. Unknown dims the whole column and shows a `?` over the plain
## label; the caller puts a known order's glyph in the `glyph` meta slot.
func _order_column(known: bool, plain: String, known_text: String, node_name: String) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.name = node_name
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 2)
	var slot := CenterContainer.new()
	slot.custom_minimum_size = Vector2(0.0, ORDER_GLYPH_HEIGHT)
	if not known:
		slot.add_child(_label(HudArmyVocab.ENEMY_ORDERS_UNKNOWN_MARK, UNKNOWN_FONT, _faint(), "Unknown"))
		column.modulate.a = UNKNOWN_FADE
	column.add_child(slot)
	var label := _label(known_text if known else plain, SMALL_FONT, _dim(), "Label")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(label)
	column.set_meta("glyph", slot)
	return column

# ---- buttons --------------------------------------------------------------------------------------------------------

func _fill_actions(army: Dictionary, scouts: bool, recon: Dictionary, in_sight: bool) -> void:
	for child in actions.get_children():
		child.queue_free()
		actions.remove_child(child)
	actions.visible = in_sight
	if not in_sight:
		return
	var unit := int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	var row := actions
	var attack := Button.new()
	attack.name = "ArmyAttackButton"
	attack.text = HudArmyVocab.SIGHTED_CARD_ATTACK_TEXT
	attack.tooltip_text = HudArmyVocab.SIGHTED_CARD_ATTACK_TOOLTIP
	_style_button(attack, "armed")
	attack.pressed.connect(func() -> void: attack_requested.emit(unit))
	row.add_child(attack)
	if not scouts:
		var following := bool(recon.get(RECON_FOLLOWING_KEY, false))
		var free := bool(recon.get(RECON_FREE_KEY, true))
		var button := Button.new()
		button.name = "ArmyReconButton"
		button.text = HudArmyVocab.ENEMY_BUTTON_RECALL if following else HudArmyVocab.ENEMY_BUTTON_RECON
		button.tooltip_text = HudArmyVocab.ENEMY_BUTTON_RECALL_TOOLTIP if following \
			else (HudArmyVocab.ENEMY_BUTTON_RECON_TOOLTIP if free else HudArmyVocab.ENEMY_BUTTON_RECON_NONE_FREE)
		button.disabled = not following and not free
		_style_button(button, "ghost")
		button.pressed.connect(func() -> void: recall_requested.emit(unit) if following else recon_requested.emit(unit))
		row.add_child(button)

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

# =====================================================================================================================
#  THE DRAWN PARTS
# =====================================================================================================================

## Their unit's symbol: the diamond in their colour, the function icon and the level mark, drawn by the map's renderer.
class SymbolBox extends Control:
	var spec: Dictionary = {}

	## The mark text the renderer plates above the frame (`""` for none).
	func _mark_text() -> String:
		var level := int(spec.get(UnitSymbolRenderer.SPEC_LEVEL, UnitSymbolRenderer.LEVEL_UNKNOWN))
		if level == UnitSymbolRenderer.LEVEL_UNKNOWN:
			return ""
		return UnitSymbolRenderer.TEAM_MARK_TEXT if level == UnitSymbolRenderer.LEVEL_TEAM \
			else UnitSymbolRenderer.style.level_text(level)

	func _reach() -> float:
		return UnitSymbolRenderer.style.frame_half_height(EnemyArmyCard.SYMBOL_HALF, true)

	func _mark_height() -> float:
		return float(EnemyArmyCard.MARK_FONT) + EnemyArmyCard.MARK_GAP if _mark_text() != "" else 0.0

	## The diamond's centre, below the small level mark; the box is exactly tall enough for mark + diamond.
	func _centre_y() -> float:
		return EnemyArmyCard.SYMBOL_PAD + _mark_height() + _reach()

	func total_height() -> float:
		return _centre_y() + _reach() + EnemyArmyCard.SYMBOL_PAD

	## The map's symbol (their colour, the diamond, the function icon) with the level mark drawn small above it instead of
	## on the map's plate, which is a fixed pixel size made for the map and reads as a pill at header size.
	func _draw() -> void:
		var bare := spec.duplicate()
		bare[UnitSymbolRenderer.SPEC_LEVEL] = UnitSymbolRenderer.LEVEL_UNKNOWN
		var centre := Vector2(size.x * 0.5, _centre_y())
		UnitSymbolRenderer.draw_symbol(self, bare, centre, EnemyArmyCard.SYMBOL_HALF, UnitSymbolRenderer.LOD_MID)
		var mark := _mark_text()
		if mark != "":
			var font := get_theme_default_font()
			var width := font.get_string_size(mark, HORIZONTAL_ALIGNMENT_LEFT, -1, EnemyArmyCard.MARK_FONT).x
			draw_string(font, Vector2(centre.x - width * 0.5, EnemyArmyCard.SYMBOL_PAD + EnemyArmyCard.MARK_FONT - 1.0),
				mark, HORIZONTAL_ALIGNMENT_LEFT, -1, EnemyArmyCard.MARK_FONT, HudStyle.INK_DIM)

## The eye of how well we know them, with `lit` of five pips beneath.
class EyeBox extends Control:
	var lit := 0

	func _draw() -> void:
		var ink := HudStyle.WARN
		var eye := EnemyArmyCard.EYE_SIZE
		var left := (size.x - eye.x) * 0.5
		var mid := Vector2(left + eye.x * 0.5, eye.y * 0.5)
		var outline := PackedVector2Array()
		var steps := 12
		for i in range(steps + 1):
			var t := float(i) / float(steps)
			outline.append(Vector2(left + eye.x * t, mid.y - sin(t * PI) * eye.y * 0.5))
		for i in range(steps, -1, -1):
			var t := float(i) / float(steps)
			outline.append(Vector2(left + eye.x * t, mid.y + sin(t * PI) * eye.y * 0.5))
		draw_polyline(outline, ink, EnemyArmyCard.STROKE, true)
		draw_circle(mid, eye.y * 0.26, ink)
		var width := EnemyArmyCard.PIP_COUNT * EnemyArmyCard.PIP_SIZE.x + (EnemyArmyCard.PIP_COUNT - 1) * EnemyArmyCard.PIP_GAP
		var x := (size.x - width) * 0.5
		var y := eye.y + EnemyArmyCard.EYE_PIPS_GAP
		for i in range(EnemyArmyCard.PIP_COUNT):
			draw_rect(Rect2(x, y, EnemyArmyCard.PIP_SIZE.x, EnemyArmyCard.PIP_SIZE.y),
				ink if i < lit else HudStyle.INK_FAINT.darkened(EnemyArmyCard.BG_DARKEN))
			x += EnemyArmyCard.PIP_SIZE.x + EnemyArmyCard.PIP_GAP

## The recon track: three dots, one per order, filled for each one learned.
class TrackBox extends Control:
	var known: Array = []

	func _draw() -> void:
		var count := known.size()
		if count == 0:
			return
		var y := size.y * 0.5
		var left := EnemyArmyCard.TRACK_MARGIN
		var span := size.x - 2.0 * EnemyArmyCard.TRACK_MARGIN
		var step := span / float(count - 1) if count > 1 else 0.0
		var off := HudStyle.INK_FAINT.darkened(EnemyArmyCard.BG_DARKEN)
		for i in range(count - 1):
			var learned: bool = bool(known[i]) and bool(known[i + 1])
			draw_line(Vector2(left + step * i, y), Vector2(left + step * (i + 1), y), HudStyle.WARN if learned else off,
				EnemyArmyCard.TRACK_LINE)
		for i in range(count):
			var centre := Vector2(left + step * i, y)
			if bool(known[i]):
				draw_circle(centre, EnemyArmyCard.TRACK_DOT, HudStyle.WARN)
			else:
				draw_circle(centre, EnemyArmyCard.TRACK_DOT, HudStyle.PANEL_SOLID)
				draw_arc(centre, EnemyArmyCard.TRACK_DOT, 0.0, TAU, 16, off, EnemyArmyCard.STROKE)

## The stance as a split bar: defence share in blue, attack in amber.
class StanceBar extends Control:
	var share := 0.0

	func _draw() -> void:
		var split := size.x * clampf(share, 0.0, 1.0)
		draw_rect(Rect2(0.0, 0.0, split, size.y), HudStyle.VOICE_INK)
		draw_rect(Rect2(split, 0.0, size.x - split, size.y), HudStyle.WARN)

## The small drawn marks: the status arrow, the two front orders and the two pursuit answers.
class GlyphBox extends Control:
	const ARROW := "arrow"
	const STRIKE_HARD := "strike_hard"
	const WEAR_DOWN := "wear_down"
	const PURSUE := "pursue"
	const LET_GO := "let_go"

	var kind := ""
	var ink := Color.WHITE

	func _draw() -> void:
		var w := size.x
		var h := size.y
		match kind:
			ARROW:
				draw_line(Vector2(0.0, h * 0.5), Vector2(w * 0.8, h * 0.5), ink, EnemyArmyCard.STROKE)
				draw_polyline(PackedVector2Array([Vector2(w * 0.45, h * 0.1), Vector2(w, h * 0.5), Vector2(w * 0.45, h * 0.9)]),
					ink, EnemyArmyCard.STROKE)
			STRIKE_HARD:
				draw_line(Vector2(w * 0.2, h * 0.8), Vector2(w * 0.75, h * 0.25), ink, EnemyArmyCard.STROKE * 1.4)
				draw_polyline(PackedVector2Array([Vector2(w * 0.6, h * 0.15), Vector2(w * 0.85, h * 0.15), Vector2(w * 0.85, h * 0.4)]),
					ink, EnemyArmyCard.STROKE * 1.4)
				draw_line(Vector2(w * 0.15, h * 0.7), Vector2(w * 0.3, h * 0.85), ink, EnemyArmyCard.STROKE * 1.4)
			WEAR_DOWN:
				draw_line(Vector2(w * 0.25, h * 0.1), Vector2(w * 0.75, h * 0.1), ink, EnemyArmyCard.STROKE * 1.4)
				draw_line(Vector2(w * 0.25, h * 0.9), Vector2(w * 0.75, h * 0.9), ink, EnemyArmyCard.STROKE * 1.4)
				draw_polyline(PackedVector2Array([Vector2(w * 0.3, h * 0.1), Vector2(w * 0.7, h * 0.5), Vector2(w * 0.3, h * 0.9)]),
					ink, EnemyArmyCard.STROKE * 1.4)
				draw_polyline(PackedVector2Array([Vector2(w * 0.7, h * 0.1), Vector2(w * 0.3, h * 0.5), Vector2(w * 0.7, h * 0.9)]),
					ink, EnemyArmyCard.STROKE * 1.4)
			PURSUE:
				var texture := HudSprites.for_mark("pursue")
				if texture != null:
					draw_texture_rect(texture, Rect2(Vector2.ZERO, size), false)
				else:
					draw_line(Vector2(w * 0.1, h * 0.5), Vector2(w * 0.7, h * 0.5), ink, EnemyArmyCard.STROKE * 1.4)
					draw_polyline(PackedVector2Array([Vector2(w * 0.5, h * 0.2), Vector2(w * 0.8, h * 0.5), Vector2(w * 0.5, h * 0.8)]),
						ink, EnemyArmyCard.STROKE * 1.4)
			LET_GO:
				draw_line(Vector2(w * 0.1, h * 0.5), Vector2(w * 0.7, h * 0.5), ink, EnemyArmyCard.STROKE * 1.4)
				draw_polyline(PackedVector2Array([Vector2(w * 0.5, h * 0.2), Vector2(w * 0.8, h * 0.5), Vector2(w * 0.5, h * 0.8)]),
					ink, EnemyArmyCard.STROKE * 1.4)
				draw_line(Vector2(w * 0.9, h * 0.2), Vector2(w * 0.9, h * 0.8), ink, EnemyArmyCard.STROKE * 1.4)
