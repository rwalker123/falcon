class_name OrderOfBattleView
extends Control

## **THE ORDER OF BATTLE, FULL SCREEN** (issue #981, `docs/plan_battles.md`, "The panel"): a card over a dimmed map
## holding a top bar (the people, the three figures, the PROBLEM STEPPER, March on…, Recall…, Close), the org chart on
## the left (`ArmyChart`, filling the space) and the fixed-width detail column on the right (`ArmyDetailColumn`). It
## lives in its own `CanvasLayer` (`HudLayer.ARMY_VIEW_LAYER_INDEX`) so it covers the docks and the event bar.
##
## It renders the model `OrderOfBattleController` hands it and holds no game state: every control is an intent signal.
## **THE CHART OUTLIVES A RENDER** (pan and zoom are the chart's own), while the detail column is rebuilt each time.
## **THE CHART NEVER MOVES OR RESIZES WHEN THE DETAIL CHANGES**: the column's width is fixed, so a chooser, the menu or
## a tab swap only changes what is inside it.

signal unit_pressed(unit_id: int)
signal fold_toggled(unit_id: int)
signal ghost_pressed(parent_id: int)
signal tab_requested(tab: String)
signal command_requested(payload: Dictionary)
signal problem_step_requested(delta: int)
signal march_requested
signal recall_requested
signal close_requested
signal menu_toggled
signal rename_started
signal rename_saved(unit_name: String)
signal rename_cancelled
signal draft_edited(text: String)
signal leader_toggled
signal chooser_toggled(ids: Array, on: bool)
signal chooser_pick_requested
signal chooser_food_edited(text: String)
signal chooser_confirmed
signal chooser_cancelled
signal station_requested
signal station_band_picked(band_id: int)
signal help_station_requested
signal help_left

var _chart: ArmyChart = null
var _detail_scroll: ScrollContainer = null
var _detail_host: VBoxContainer = null
var _detail: ArmyDetailColumn = null
var _top_bar: HBoxContainer = null
var _top_holder: Control = null
var _help_holder: VBoxContainer = null
var _card_column: VBoxContainer = null
var _margin: MarginContainer = null
var _card: PanelContainer = null

func _ready() -> void:
	name = HudArmyVocab.VIEW_NAME
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var scrim := ColorRect.new()
	scrim.name = "Scrim"
	scrim.color = Color(HudStyle.GROUND.r, HudStyle.GROUND.g, HudStyle.GROUND.b, HudArmyVocab.VIEW_SCRIM_ALPHA)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var margin := MarginContainer.new()
	_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	resized.connect(_fit_width)
	var card := PanelContainer.new()
	card.name = HudArmyVocab.VIEW_CARD_NAME
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_corner_radius_all(HudArmyVocab.VIEW_CORNER_RADIUS)
	style.set_content_margin_all(0.0)
	card.add_theme_stylebox_override("panel", style)
	card.clip_contents = true
	_card = card
	margin.add_child(card)
	_fit_width()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	card.add_child(column)
	_top_holder = MarginContainer.new()
	_top_holder.name = HudArmyVocab.VIEW_TOPBAR_NAME
	_top_holder.add_theme_constant_override("margin_left", HudArmyVocab.VIEW_TOPBAR_PADDING_H)
	_top_holder.add_theme_constant_override("margin_right", HudArmyVocab.VIEW_TOPBAR_PADDING_H)
	_top_holder.add_theme_constant_override("margin_top", HudArmyVocab.VIEW_TOPBAR_PADDING_V)
	_top_holder.add_theme_constant_override("margin_bottom", HudArmyVocab.VIEW_TOPBAR_PADDING_V)
	column.add_child(_top_holder)
	_card_column = column
	column.add_child(_rule())
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	column.add_child(body)
	_chart = ArmyChart.new()
	_chart.unit_pressed.connect(func(id: int) -> void: unit_pressed.emit(id))
	_chart.fold_toggled.connect(func(id: int) -> void: fold_toggled.emit(id))
	_chart.ghost_pressed.connect(func(id: int) -> void: ghost_pressed.emit(id))
	body.add_child(_chart)
	var divider := Panel.new()
	divider.custom_minimum_size = Vector2(HudBattleVocab.CARD_RULE_THICKNESS, 0.0)
	divider.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	body.add_child(divider)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.name = "DetailScroll"
	_detail_scroll.custom_minimum_size = Vector2(HudArmyVocab.DETAIL_COLUMN_WIDTH, 0.0)
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	body.add_child(_detail_scroll)
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", HudArmyVocab.DETAIL_COLUMN_PADDING_H)
	pad.add_theme_constant_override("margin_right", HudArmyVocab.DETAIL_COLUMN_PADDING_H)
	pad.add_theme_constant_override("margin_top", HudArmyVocab.DETAIL_COLUMN_PADDING_V)
	pad.add_theme_constant_override("margin_bottom", HudArmyVocab.DETAIL_COLUMN_PADDING_V)
	_detail_scroll.add_child(pad)
	_detail_host = VBoxContainer.new()
	_detail_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_child(_detail_host)

## The card's width at a viewport this wide: the whole width less the margins, never more than `VIEW_MAX_WIDTH`.
static func card_width_for(viewport_width: float) -> float:
	return minf(viewport_width - 2.0 * float(HudArmyVocab.VIEW_MARGIN), HudArmyVocab.VIEW_MAX_WIDTH)

## Sets the side margins so the card is `card_width_for` wide and centred. Top and bottom keep `VIEW_MARGIN`.
func _fit_width() -> void:
	var side := maxi(int((size.x - card_width_for(size.x)) * 0.5), HudArmyVocab.VIEW_MARGIN)
	for edge in ["left", "right"]:
		_margin.add_theme_constant_override("margin_" + edge, side)
	for edge in ["top", "bottom"]:
		_margin.add_theme_constant_override("margin_" + edge, HudArmyVocab.VIEW_MARGIN)

func card() -> Control:
	return _card

func _rule() -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudBattleVocab.CARD_RULE_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	return rule

func chart() -> ArmyChart:
	return _chart

func detail() -> ArmyDetailColumn:
	return _detail

func top_bar() -> Control:
	return _top_bar

## `model`: `units`, `folds`, `selected`, `tab`, `learning`, `item_names`, `bands`, `chooser`, `problem_index`, `menu_open`,
## `renaming`, `draft`, `leader_open`.
func render(model: Dictionary) -> void:
	_render_top_bar(model)
	_render_help_banner(model)
	_chart.set_model(model)
	_render_detail(model)

# ---- the top bar -----------------------------------------------------------------------------------------------

func _render_top_bar(model: Dictionary) -> void:
	if _top_bar != null:
		_top_holder.remove_child(_top_bar)
		_top_bar.queue_free()
	var units: Array = model.get("units", [])
	var learning: Dictionary = model.get("learning", {})
	_top_bar = HBoxContainer.new()
	_top_bar.add_theme_constant_override("separation", HudArmyVocab.VIEW_TOPBAR_SEPARATION)
	_top_holder.add_child(_top_bar)
	var title := VBoxContainer.new()
	title.add_theme_constant_override("separation", 0)
	_top_bar.add_child(title)
	title.add_child(_text(HudArmyVocab.PANEL_TITLE, HudStyle.INK_FAINT, HudArmyVocab.VIEW_TITLE_FONT_SIZE))
	var root: Dictionary = ArmyTree.index(units).get(ArmyTree.root_id(units), {})
	var people := _text(String(root.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK, HudArmyVocab.VIEW_PEOPLE_FONT_SIZE)
	people.name = "PeopleName"
	title.add_child(people)
	_top_bar.add_child(ArmyFigures.build(units, learning, true))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_bar.add_child(spacer)
	var problems := ArmyReport.problem_squads(units)
	if not problems.is_empty():
		_top_bar.add_child(_build_stepper(units, int(model.get("problem_index", -1))))
	var any_home := ArmyTree.squads_under(units, ArmyTree.root_id(units)).any(
		func(squad: Dictionary) -> bool: return OrderOfBattleRoot.squad_can_act(squad, HudArmyVocab.CHOOSER_MODE_MARCH))
	var away := ArmyTree.marching_squads(units)
	var march_note := HudArmyVocab.ROOT_MARCH_NOTE if any_home else HudArmyVocab.ROOT_MARCH_NONE_NOTE
	var march := _icon_button("March", HudArmyVocab.MARK_MARCH, "primary", HudArmyVocab.ROOT_TOOLTIP_FORMAT % [HudArmyVocab.ROOT_MARCH_TEXT, march_note])
	march.disabled = not any_home
	march.pressed.connect(func() -> void: march_requested.emit())
	_top_bar.add_child(march)
	var recall_note := (HudArmyVocab.ROOT_RECALL_FORMAT % ArmyTree.root_status(units, ArmyReport.squad_word(units)).trim_suffix(" marching")) \
		if not away.is_empty() else HudArmyVocab.ROOT_RECALL_NONE_NOTE
	var recall := _icon_button("Recall", HudArmyVocab.MARK_RECALL, "ghost", HudArmyVocab.ROOT_TOOLTIP_FORMAT % [HudArmyVocab.ROOT_RECALL_TEXT, recall_note])
	recall.disabled = away.is_empty()
	recall.pressed.connect(func() -> void: recall_requested.emit())
	_top_bar.add_child(recall)
	_top_bar.add_child(_separator())
	_top_bar.add_child(_close_button())

## `‹ ⚠ 2 of 5 Squads short ›`, in an amber-edged box.
func _build_stepper(units: Array, index: int) -> Control:
	var box := PanelContainer.new()
	box.name = HudArmyVocab.PROBLEM_STEPPER_NAME
	var style := HudStyle.chip_stylebox(HudStyle.WARN.darkened(0.45))
	style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	style.set_border_width_all(HudArmyVocab.PROBLEM_STEPPER_BORDER)
	style.set_content_margin_all(HudArmyVocab.PROBLEM_STEPPER_PADDING)
	box.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ZOOM_BAR_SEPARATION)
	box.add_child(row)
	var previous := _link(HudArmyVocab.PROBLEM_PREV_NAME, HudArmyVocab.PROBLEM_PREV_TEXT, HudArmyVocab.PROBLEM_PREV_TOOLTIP)
	previous.pressed.connect(func() -> void: problem_step_requested.emit(-1))
	row.add_child(previous)
	var text := _link(HudArmyVocab.PROBLEM_TEXT_NAME, ArmyReport.stepper_text(units, index), HudArmyVocab.PROBLEM_TEXT_TOOLTIP)
	text.pressed.connect(func() -> void: problem_step_requested.emit(1))
	row.add_child(text)
	var next := _link(HudArmyVocab.PROBLEM_NEXT_NAME, HudArmyVocab.PROBLEM_NEXT_TEXT, HudArmyVocab.PROBLEM_NEXT_TOOLTIP)
	next.pressed.connect(func() -> void: problem_step_requested.emit(1))
	row.add_child(next)
	return box

func _link(node_name: String, text: String, tip: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_link_button(button, HudStyle.WARN)
	return button

func _close_button() -> Button:
	var close := _button("Close", HudArmyVocab.VIEW_CLOSE_TEXT, "ghost", HudArmyVocab.VIEW_CLOSE_TOOLTIP)
	close.custom_minimum_size = Vector2(HudArmyVocab.TOPBAR_BUTTON_SIZE, HudArmyVocab.TOPBAR_BUTTON_SIZE)
	close.pressed.connect(func() -> void: close_requested.emit())
	return close

## A thin vertical rule, between the action buttons and Close.
func _separator() -> Control:
	var rule := Panel.new()
	rule.name = "TopBarSeparator"
	rule.custom_minimum_size = Vector2(HudBattleVocab.CARD_RULE_THICKNESS, HudArmyVocab.TOPBAR_SEPARATOR_HEIGHT)
	rule.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	return rule

## An icon-only square button: the mark tinted to the variant's text ink, the name carried by the tooltip.
func _icon_button(node_name: String, mark: String, variant: String, tip: String) -> Button:
	var button := _button(node_name, "", variant, tip)
	button.icon = HudSprites.for_mark(mark)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.custom_minimum_size = Vector2(HudArmyVocab.TOPBAR_BUTTON_SIZE, HudArmyVocab.TOPBAR_BUTTON_SIZE)
	HudStyle.tint_button_icon(button, HudStyle.button_font_color(variant), HudArmyVocab.TOPBAR_ICON_SIZE)
	HudWidgets.trim_button_padding(button, HudArmyVocab.TOPBAR_ICON_PADDING, HudArmyVocab.TOPBAR_ICON_PADDING)
	return button

func _button(node_name: String, text: String, variant: String, tip: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(button, variant)
	return button

func _text(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

# ---- help mode's banner -----------------------------------------------------------------------------------------

## `Call for help · <camp>` over the chart, with the answer button and a ✕ that leaves help mode. **A VIEW STATE ONLY**: the
## holder exists only while help mode is on, and is freed the moment it ends, so a normal open carries no help node.
func _render_help_banner(model: Dictionary) -> void:
	var help: Dictionary = model.get("help", {})
	if help.is_empty():
		if _help_holder != null:
			_card_column.remove_child(_help_holder)
			_help_holder.queue_free()
			_help_holder = null
		return
	if _help_holder == null:
		_help_holder = VBoxContainer.new()
		_help_holder.add_theme_constant_override("separation", 0)
		_card_column.add_child(_help_holder)
		_card_column.move_child(_help_holder, _top_holder.get_index() + 1)
	for child in _help_holder.get_children():
		_help_holder.remove_child(child)
		child.queue_free()
	var frame := PanelContainer.new()
	frame.name = HudArmyVocab.HELP_BANNER_NAME
	var style := HudStyle.chip_stylebox(HudStyle.WARN.darkened(0.6))
	style.set_content_margin(SIDE_LEFT, HudArmyVocab.HELP_BANNER_PADDING_H)
	style.set_content_margin(SIDE_RIGHT, HudArmyVocab.HELP_BANNER_PADDING_H)
	style.set_content_margin(SIDE_TOP, HudArmyVocab.HELP_BANNER_PADDING_V)
	style.set_content_margin(SIDE_BOTTOM, HudArmyVocab.HELP_BANNER_PADDING_V)
	style.set_corner_radius_all(0)
	frame.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.HELP_ROW_SEPARATION)
	frame.add_child(row)
	var text := _text(HudArmyVocab.HELP_BANNER_FORMAT % String(help.get(HudArmyVocab.HELP_CAMP_KEY, "")),
		HudStyle.INK, HudArmyVocab.NAME_FONT_SIZE)
	text.name = HudArmyVocab.HELP_BANNER_TEXT_NAME
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	var line := ArmyStation.help_line(model.get("units", []), int(model.get("selected", HudArmyVocab.NO_UNIT)),
		int(help.get(HudArmyVocab.HELP_BAND_KEY, 0)), model.get("bands", {}), model.get("station_walks", []),
		int(help.get(HudArmyVocab.HELP_TURNS_KEY, 0)))
	row.add_child(_build_answer(line))
	var leave := _button(HudArmyVocab.HELP_LEAVE_NAME, HudArmyVocab.HELP_LEAVE_TEXT, "ghost", HudArmyVocab.HELP_LEAVE_TOOLTIP)
	leave.pressed.connect(func() -> void: help_left.emit())
	row.add_child(leave)
	_help_holder.add_child(frame)

## The banner's answer: the filled button with the range line under it (`3 turns` / `2–5 turns`, green when every leaf is
## before the army, else amber; absent when the unit cannot go or is answered).
func _build_answer(line: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	column.add_child(_build_answer_button(line))
	var range_line := String(line.get("range", ""))
	if range_line != "":
		var label := _text(range_line, HudStyle.HEALTHY if bool(line["before"]) else HudStyle.WARN, HudArmyVocab.NAME_FONT_SIZE)
		label.name = HudArmyVocab.HELP_RANGE_NAME
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(label)
	return column

## Text only, in the header buttons' own face and padding (`HudStyle.apply_button`), with the fill recoloured: green when the
## unit gets there before the army, amber after, a muted green with light ink once answered, grey when it cannot go.
func _build_answer_button(line: Dictionary) -> Button:
	var answered := bool(line["answered"])
	var can_go := bool(line["can_station"])
	var fill := HudStyle.HEALTHY if (answered or (can_go and bool(line["before"]))) else HudStyle.WARN
	var ink := HudStyle.GROUND
	if answered:
		fill = HudStyle.HEALTHY.darkened(HudArmyVocab.HELP_ANSWERED_DARKEN)
		ink = HudStyle.INK
	elif not can_go:
		fill = HudStyle.PANEL_SOLID.lightened(HudArmyVocab.HELP_DISABLED_LIGHTEN)
		ink = HudStyle.INK_FAINT
	var go := _button(HudArmyVocab.HELP_ANSWER_NAME,
		HudArmyVocab.HELP_ANSWERED_TEXT if answered else HudArmyVocab.HELP_ANSWER_TEXT, "primary", String(line["text"]))
	go.disabled = not can_go
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var box := go.get_theme_stylebox(state).duplicate() as StyleBoxFlat
		box.bg_color = fill
		go.add_theme_stylebox_override(state, box)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color"]:
		go.add_theme_color_override(key, ink)
	go.pressed.connect(func() -> void: help_station_requested.emit())
	return go

# ---- the detail column ----------------------------------------------------------------------------------------------

func _render_detail(model: Dictionary) -> void:
	var scroll_at := _detail_scroll.scroll_vertical
	if _detail != null:
		_detail_host.remove_child(_detail)
		_detail.queue_free()
	var units: Array = model.get("units", [])
	_detail = ArmyDetailColumn.new()
	_detail.tab_requested.connect(func(tab: String) -> void: tab_requested.emit(tab))
	_detail.command_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
	_detail.menu_toggled.connect(func() -> void: menu_toggled.emit())
	_detail.rename_started.connect(func() -> void: rename_started.emit())
	_detail.rename_saved.connect(func(text: String) -> void: rename_saved.emit(text))
	_detail.rename_cancelled.connect(func() -> void: rename_cancelled.emit())
	_detail.draft_edited.connect(func(text: String) -> void: draft_edited.emit(text))
	_detail.leader_toggled.connect(func() -> void: leader_toggled.emit())
	_detail.chooser_toggled.connect(func(ids: Array, on: bool) -> void: chooser_toggled.emit(ids, on))
	_detail.chooser_pick_requested.connect(func() -> void: chooser_pick_requested.emit())
	_detail.chooser_food_edited.connect(func(text: String) -> void: chooser_food_edited.emit(text))
	_detail.chooser_confirmed.connect(func() -> void: chooser_confirmed.emit())
	_detail.chooser_cancelled.connect(func() -> void: chooser_cancelled.emit())
	_detail.station_requested.connect(func() -> void: station_requested.emit())
	_detail.station_band_picked.connect(func(band_id: int) -> void: station_band_picked.emit(band_id))
	var detail_model := model.duplicate()
	detail_model["unit"] = ArmyTree.index(units).get(int(model.get("selected", HudArmyVocab.NO_UNIT)), {})
	_detail_host.add_child(_detail)
	_detail.build(detail_model)
	_detail_scroll.set_deferred("scroll_vertical", scroll_at)
