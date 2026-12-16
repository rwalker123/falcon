class_name CampThreatCard
extends PanelContainer

## **THE WARNING AND THE GATES CARDS** (`docs/plan_battles.md`, "Camp under attack"): one card, two modes.
##
## `MODE_WARNING` is the pinned alert for a sighted army heading for a camp: what we saw, what we do not know, the
## odds if it comes to a fight, and three buttons (ready the militia, send scouts to follow, "they mean no harm").
## `MODE_GATES` is the standoff: the army has stopped at the gates, it attacks next turn, and four answer cards
## (hold, call up the militia, send the guard out, move the band away) move the odds bar as the player picks.
##
## A view over a model Dictionary (`render`): it holds no game state and emits one signal per press, which
## `CampStoryController` turns into the commands. Colours are `HudStyle`'s; the words are `HudCampStoryVocab`'s.

signal scouts_requested
signal ignore_requested
signal choice_picked(choice: String)
## The "See their army ›" link: the sighted unit whose enemy-army card to open.
signal see_army_requested(unit: int)

const MODE_WARNING := "warning"
const MODE_GATES := "gates"

# ---- the model's keys ------------------------------------------------------------------------------------------
const M_MODE := "mode"
const M_HEADLINE := "headline"
const M_SAW := "saw"
const M_SUB := "sub"
const M_ODDS := "odds"
const M_THEM_TEXT := "them_text"
## The sighted unit the card is about (the link opens its card); absent or 0 hides the link.
const M_ARMY_UNIT := "army_unit"
const M_SCOUTS_DONE := "scouts_done"
const M_SCOUTS_FREE := "scouts_free"
const M_IGNORED := "ignored"
const M_CHOICE := "choice"
const M_CHOICE_SUBS := "choice_subs"
## The answer on record (a reopened card): that button is outlined and every button is live so another can replace it.
const M_ANSWER := "answer"

var _mode := MODE_WARNING
## The width of the stage's region (`0.0` = not told): a stage surface is never wider than the stage, so the card's
## nominal width yields to it and its wrapped text follows.
var _room_width := 0.0
var _model: Dictionary = {}
var _title_label: Label = null
var _pulse := 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(false)

func _process(delta: float) -> void:
	if _title_label == null:
		return
	_pulse += delta * HudCampStoryVocab.PULSE_RATE
	var wave := 0.5 + 0.5 * sin(_pulse)
	_title_label.modulate.a = lerpf(HudCampStoryVocab.PULSE_MIN_ALPHA, 1.0, wave)

func mode() -> String:
	return _mode

## The stage tells the card how much width it has; the card re-renders at that width when it changed.
func set_room_width(width: float) -> void:
	if is_equal_approx(width, _room_width):
		return
	_room_width = width
	if not _model.is_empty():
		render(_model)

## The card's width: its nominal one, or the stage's when that is narrower.
func _width() -> float:
	var nominal := HudCampStoryVocab.GATES_CARD_WIDTH if _mode == MODE_GATES else HudCampStoryVocab.WARNING_CARD_WIDTH
	return minf(nominal, _room_width) if _room_width > 0.0 else nominal

func render(model: Dictionary) -> void:
	_model = model
	_mode = String(model.get(M_MODE, MODE_WARNING))
	for child in get_children():
		child.queue_free()
		remove_child(child)
	name = "CampThreatCard_" + _mode
	var gates := _mode == MODE_GATES
	custom_minimum_size = Vector2(_width(), 0.0)
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.border_color = HudStyle.DANGER if gates else HudStyle.WARN
	box.set_border_width_all(1)
	box.set_corner_radius_all(HudCampStoryVocab.CARD_RADIUS)
	box.set_content_margin_all(HudCampStoryVocab.CARD_PADDING)
	add_theme_stylebox_override("panel", box)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	add_child(column)
	_title_label = _label(HudCampStoryVocab.GATES_TITLE if gates else HudCampStoryVocab.WARNING_TITLE,
		HudCampStoryVocab.TITLE_FONT_SIZE, HudStyle.DANGER if gates else HudStyle.WARN, "Title")
	column.add_child(_title_label)
	column.add_child(_label(String(model.get(M_HEADLINE, "")), HudCampStoryVocab.HEADLINE_FONT_SIZE, HudStyle.INK,
		"Headline", true))
	var army_unit := int(model.get(M_ARMY_UNIT, 0))
	if army_unit > 0:
		column.add_child(_build_see_army(army_unit))
	if gates:
		column.add_child(_label(String(model.get(M_SUB, "")), HudCampStoryVocab.BODY_FONT_SIZE, HudStyle.INK_DIM, "Sub",
			true))
		column.add_child(_build_choices(model))
		column.add_child(_label(HudCampStoryVocab.GATES_ODDS_TITLE, HudCampStoryVocab.SMALL_FONT_SIZE,
			HudStyle.INK_DIM, "OddsTitle"))
	else:
		column.add_child(_build_two_columns(model))
		column.add_child(_label(HudCampStoryVocab.ODDS_TITLE, HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM,
			"OddsTitle"))
	column.add_child(_build_odds(model))
	if not gates:
		column.add_child(_build_buttons(model))
		column.add_child(_label(_hint(model), HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM, "Hint", true))
	set_process(gates)

## The link under the headline, aligned left: opens the enemy-army card for the unit.
func _build_see_army(unit: int) -> Control:
	var link := HudWidgets.build_inline_link(HudArmyVocab.SIGHTED_SEE_ARMY_TEXT, HudStyle.VOICE_INK,
		func() -> void: see_army_requested.emit(unit))
	link.name = "SeeArmyLink"
	link.tooltip_text = HudArmyVocab.SIGHTED_SEE_ARMY_TOOLTIP
	link.add_theme_font_size_override("font_size", HudCampStoryVocab.BODY_FONT_SIZE)
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return link

func _hint(model: Dictionary) -> String:
	if bool(model.get(M_IGNORED, false)):
		return HudCampStoryVocab.HINT_IGNORED
	if bool(model.get(M_SCOUTS_DONE, false)):
		return HudCampStoryVocab.HINT_SCOUTS
	return HudCampStoryVocab.HINT_DEFAULT

## `wrap_width` is the width a wrapped label asks for (`0.0` = the card's whole inner width); a label in a column asks for
## the column's, or the row's minimum would be the sum of full-width labels.
func _label(text: String, font_size: int, ink: Color, node_name: String, wrap: bool = false,
		wrap_width: float = 0.0) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(
			wrap_width if wrap_width > 0.0 else _width() - 2.0 * HudCampStoryVocab.CARD_PADDING, 0.0)
	return label

## "WHAT WE SAW" and "WHAT WE DON'T KNOW", side by side.
func _build_two_columns(model: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCampStoryVocab.CARD_PADDING)
	for part in [[HudCampStoryVocab.SAW_TITLE, String(model.get(M_SAW, "")), "Saw"],
			[HudCampStoryVocab.DONT_KNOW_TITLE, HudCampStoryVocab.DONT_KNOW_TEXT, "DontKnow"]]:
		var col := VBoxContainer.new()
		col.name = String(part[2])
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.custom_minimum_size = Vector2((_width() - 3.0 * HudCampStoryVocab.CARD_PADDING)
			* 0.5, 0.0)
		col.add_child(_label(String(part[0]), HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM, "Heading"))
		col.add_child(_label(String(part[1]), HudCampStoryVocab.BODY_FONT_SIZE, HudStyle.INK, "Body", true,
			col.custom_minimum_size.x))
		row.add_child(col)
	return row

func _build_odds(model: Dictionary) -> Control:
	var odds: Dictionary = model.get(M_ODDS, {})
	var column := VBoxContainer.new()
	column.name = "Odds"
	var bar := OddsBar.new()
	bar.name = "OddsBar"
	bar.you = float(odds.get("you", 1.0))
	bar.them_known = bool(odds.get("them_known", false))
	bar.them_low = float(odds.get("them_low", 0.0))
	bar.them_high = float(odds.get("them_high", 0.0))
	bar.tooltip_text = HudCampStoryVocab.ODDS_BAR_TOOLTIP if bar.them_known \
		else HudCampStoryVocab.ODDS_BAR_UNKNOWN_TOOLTIP % HudArmyVocab.intel_weapons_tiles
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.BAR_HEIGHT)
	column.add_child(bar)
	var captions := HBoxContainer.new()
	var you := _label(String(odds.get("you_text", "")), HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.VOICE_INK, "YouText")
	you.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	captions.add_child(you)
	captions.add_child(_label(String(model.get(M_THEM_TEXT, "")), HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.DANGER,
		"ThemText"))
	column.add_child(captions)
	return column

func _build_buttons(model: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	var scouts_done := bool(model.get(M_SCOUTS_DONE, false))
	var scouts_free := bool(model.get(M_SCOUTS_FREE, true))
	var scouts := _button("Scouts", HudCampStoryVocab.SCOUTS_DONE if scouts_done else HudCampStoryVocab.SCOUTS_TEXT,
		"ghost", HudCampStoryVocab.SCOUTS_TOOLTIP if scouts_free else HudCampStoryVocab.SCOUTS_NONE_FREE)
	var answer := String(model.get(M_ANSWER, ""))
	scouts.disabled = (scouts_done or not scouts_free) and answer == ""
	if answer == HudCampStoryVocab.CHOICE_RECON:
		HudStyle.outline_button(scouts, HudStyle.HEALTHY)
	scouts.pressed.connect(func() -> void: scouts_requested.emit())
	row.add_child(scouts)
	var ignored := bool(model.get(M_IGNORED, false))
	var ignore := _button("MeanNoHarm", HudCampStoryVocab.MEAN_NO_HARM_DONE if ignored
		else HudCampStoryVocab.MEAN_NO_HARM_TEXT, "ghost", HudCampStoryVocab.MEAN_NO_HARM_TOOLTIP)
	ignore.disabled = ignored and answer == ""
	if answer == HudCampStoryVocab.CHOICE_IGNORE:
		HudStyle.outline_button(ignore, HudStyle.HEALTHY)
	ignore.pressed.connect(func() -> void: ignore_requested.emit())
	row.add_child(ignore)
	return row

func _button(node_name: String, text: String, variant: String, tip: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", HudCampStoryVocab.BODY_FONT_SIZE)
	HudStyle.apply_button(button, variant)
	return button

## The four answers as a 2x2 grid of cards; the picked one is lit.
func _build_choices(model: Dictionary) -> Control:
	var grid := GridContainer.new()
	grid.name = "Choices"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", HudCampStoryVocab.CARD_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudCampStoryVocab.CARD_SEPARATION)
	var picked := String(model.get(M_CHOICE, HudCampStoryVocab.CHOICE_HOLD))
	var answer := String(model.get(M_ANSWER, ""))
	var subs: Dictionary = model.get(M_CHOICE_SUBS, {})
	for choice in HudCampStoryVocab.CHOICES:
		var card := Button.new()
		card.name = "Choice_" + String(choice)
		card.focus_mode = Control.FOCUS_NONE
		card.toggle_mode = false
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.CHOICE_MIN_HEIGHT)
		HudStyle.apply_button(card, "primary" if choice == picked else "ghost")
		if choice == answer:
			HudStyle.outline_button(card, HudStyle.HEALTHY)
		var inner := VBoxContainer.new()
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		inner.offset_left = HudCampStoryVocab.CARD_SEPARATION
		inner.offset_right = -HudCampStoryVocab.CARD_SEPARATION
		inner.offset_top = HudCampStoryVocab.CARD_SEPARATION * 0.5
		var title := _label(String(HudCampStoryVocab.CHOICE_TITLES[choice]), HudCampStoryVocab.BODY_FONT_SIZE + 1,
			HudStyle.INK, "ChoiceTitle")
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(title)
		var sub := _label(String(subs.get(choice, "")), HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM,
			"ChoiceSub", true)
		sub.custom_minimum_size = Vector2((_width() - 3.0 * HudCampStoryVocab.CARD_PADDING)
			* 0.5 - 2.0 * HudCampStoryVocab.CARD_SEPARATION, 0.0)
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(sub)
		card.add_child(inner)
		var chosen: String = choice
		card.pressed.connect(func() -> void: choice_picked.emit(chosen))
		grid.add_child(card)
	return grid

## Two parts side by side on one Strength scale: the viewer's blue, then theirs in red, solid to their low end and striped to
## their high end. With their Strength unknown, ours takes half the bar and theirs is a `?`.
class OddsBar extends Control:
	const STRIPE_STEP := 5.0
	const STRIPE_WIDTH := 1.2
	## Their part's empty ground is their red, darkened by this.
	const TRACK_DARKEN := 0.62
	const MARK_BASELINE_INSET := 2.0
	var you := 1.0
	var them_known := false
	var them_low := 0.0
	var them_high := 0.0

	func _draw() -> void:
		var mine := maxf(you, HudCampStoryVocab.ODDS_MIN)
		var total := mine + (them_high if them_known else mine)
		var you_w := size.x * mine / maxf(total, HudCampStoryVocab.ODDS_MIN)
		var round_box := StyleBoxFlat.new()
		round_box.set_corner_radius_all(HudCampStoryVocab.BAR_RADIUS)
		round_box.bg_color = HudStyle.LINE_SOFT if not them_known else HudStyle.DANGER.darkened(TRACK_DARKEN)
		draw_style_box(round_box, Rect2(Vector2.ZERO, size))
		if you > HudCampStoryVocab.ODDS_MIN:
			var blue := StyleBoxFlat.new()
			blue.bg_color = HudStyle.VOICE_INK
			blue.corner_radius_top_left = HudCampStoryVocab.BAR_RADIUS
			blue.corner_radius_bottom_left = HudCampStoryVocab.BAR_RADIUS
			draw_style_box(blue, Rect2(0.0, 0.0, you_w, size.y))
		if not them_known:
			var font := get_theme_default_font()
			var mark := HudCampStoryVocab.ODDS_UNKNOWN_MARK
			var width := font.get_string_size(mark, HORIZONTAL_ALIGNMENT_LEFT, -1, HudCampStoryVocab.ODDS_UNKNOWN_FONT).x
			draw_string(font, Vector2(you_w + (size.x - you_w - width) * 0.5, size.y - MARK_BASELINE_INSET), mark,
				HORIZONTAL_ALIGNMENT_LEFT, -1, HudCampStoryVocab.ODDS_UNKNOWN_FONT, HudStyle.INK_DIM)
			return
		var low_w := size.x * them_low / maxf(total, HudCampStoryVocab.ODDS_MIN)
		draw_rect(Rect2(you_w, 0.0, low_w, size.y), HudStyle.DANGER)
		var x := you_w + low_w + STRIPE_STEP * 0.5
		while x < size.x:
			draw_line(Vector2(x, 0.0), Vector2(x, size.y), HudStyle.DANGER, STRIPE_WIDTH)
			x += STRIPE_STEP
