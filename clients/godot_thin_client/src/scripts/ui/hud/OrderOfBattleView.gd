class_name OrderOfBattleView
extends Control

## **THE ORDER OF BATTLE, A WORK SCREEN ON THE PANEL STAGE** (issue #981, `docs/plan_battles.md`, "The panel"): a card
## holding a top bar (the people, the three figures, the PROBLEM STEPPER, March on…, Recall…, Close), the org chart on
## the left (`ArmyChart`, filling the space) and the fixed-width detail column on the right (`ArmyDetailColumn`). The
## stage reparents this node into a slot and hands it the room (`room_bounds`, `refit`); the node is the room's size, takes
## NO clicks of its own (only the card does), so the map, docks and orb stay live around it. It is never wider than the
## stage: the chart yields, the detail column keeps its width, and the top bar scrolls sideways when the room is too narrow.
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
signal battle_order_requested(battle_id: int, group_key: String, fields: Dictionary)
signal battle_requested(unit_id: int)
signal place_requested(tile: Vector2i)
signal problem_step_requested(delta: int)
signal march_requested
signal recall_requested
signal close_requested
signal menu_toggled
signal rename_started
signal rename_saved(unit_name: String)
signal rename_cancelled
signal draft_edited(text: String)
## A leader, headquarters or range control of the detail column (`ArmyLeaderCards.ACT_*`).
signal leadership_action(action: String, id: int)
signal chooser_confirmed
signal chooser_cancelled
signal station_requested
signal station_band_picked(band_id: int)
## SEND MODES (attack, help, march, recall): a box ticked on the chart, the bar's button and its ✕.
signal send_toggled(unit_id: int)
signal send_confirmed
signal send_left
## MUSTER POINTS: the top bar's button, the send picker's answer (a point id, `NO_POINT` or `PICK_NEW`) and the manager list's intents.
signal muster_toggled
signal muster_picked(point_id: int)
signal muster_default_requested(point_id: int)
signal muster_rename_started(point_id: int)
signal muster_rename_saved(point_id: int, point_name: String)
signal muster_rename_cancelled
signal muster_draft_edited(text: String)
signal muster_remove_requested(point_id: int)
signal muster_new_requested
signal muster_add_saved(point_name: String)
signal muster_add_cancelled

var _chart: ArmyChart = null
var _detail_head: VBoxContainer = null
var _detail_scroll: ScrollContainer = null
var _detail_host: VBoxContainer = null
var _detail: ArmyDetailColumn = null
## What the scroll last showed (tab, menu, chooser): it goes back to the top when this changes, and stays put otherwise.
var _detail_shown: Array = []
var _top_bar: HBoxContainer = null
var _top_holder: Control = null
var _top_scroll_box: ScrollContainer = null
var _send_holder: VBoxContainer = null
var _card_column: VBoxContainer = null
var _margin: MarginContainer = null
var _card: PanelContainer = null
## The muster points list, a popover over the card under its top-bar button (absent while shut).
var _muster_list: MusterManager = null

## The stage's region, set by `StageController` when it adopts this node.
var room_bounds: Control = null

func _ready() -> void:
	name = HudArmyVocab.VIEW_NAME
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var margin := MarginContainer.new()
	_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	resized.connect(_fit_width)
	resized.connect(_place_muster_list)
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
	_chart.send_toggled.connect(func(id: int) -> void: send_toggled.emit(id))
	body.add_child(_chart)
	var divider := Panel.new()
	divider.custom_minimum_size = Vector2(HudBattleVocab.CARD_RULE_THICKNESS, 0.0)
	divider.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	body.add_child(divider)
	# The unit's header and the tabs stand above the scroll, so neither leaves the screen.
	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(HudArmyVocab.DETAIL_COLUMN_WIDTH, 0.0)
	side.add_theme_constant_override("separation", 0)
	body.add_child(side)
	var head_pad := MarginContainer.new()
	head_pad.add_theme_constant_override("margin_left", HudArmyVocab.DETAIL_COLUMN_PADDING_H)
	head_pad.add_theme_constant_override("margin_right", HudArmyVocab.DETAIL_COLUMN_PADDING_H)
	head_pad.add_theme_constant_override("margin_top", HudArmyVocab.DETAIL_COLUMN_PADDING_V)
	side.add_child(head_pad)
	_detail_head = VBoxContainer.new()
	_detail_head.name = HudArmyVocab.DETAIL_HEAD_NAME
	_detail_head.add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	head_pad.add_child(_detail_head)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.name = "DetailScroll"
	_detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	side.add_child(_detail_scroll)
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
	return minf(viewport_width - 2.0 * float(HudArmyVocab.VIEW_STAGE_MARGIN), HudArmyVocab.VIEW_MAX_WIDTH)

## The stage's fit: take the region's rect (the stage root sits at the canvas origin, so global is local).
func refit() -> void:
	if room_bounds == null:
		return
	var room := room_bounds.get_global_rect()
	position = room.position
	size = room.size
	_fit_width()

## Sets the side margins so the card is `card_width_for` wide and centred. Top and bottom keep `VIEW_MARGIN`.
func _fit_width() -> void:
	var side := maxi(int((size.x - card_width_for(size.x)) * 0.5), HudArmyVocab.VIEW_STAGE_MARGIN)
	for edge in ["left", "right"]:
		_margin.add_theme_constant_override("margin_" + edge, side)
	for edge in ["top", "bottom"]:
		_margin.add_theme_constant_override("margin_" + edge, HudArmyVocab.VIEW_STAGE_MARGIN)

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

## The unit's header and the tabs, above the scroll.
func detail_head() -> Control:
	return _detail_head

func top_bar() -> Control:
	return _top_bar

## `model`: `units`, `folds`, `selected`, `tab`, `learning`, `item_names`, `bands`, `chooser`, `problem_index`, `menu_open`,
## `renaming`, `draft`, `leadership`, `distance`, `problems`.
func render(model: Dictionary) -> void:
	_render_top_bar(model)
	_render_send_bar(model)
	_render_muster_list(model)
	_chart.set_model(model)
	_render_detail(model)

# ---- the top bar -----------------------------------------------------------------------------------------------

## The figures sit in a sideways scroll, so a narrow stage never widens the card and the buttons and Close stay put.
func _top_scroll() -> Control:
	if _top_scroll_box == null:
		_top_scroll_box = ScrollContainer.new()
		_top_scroll_box.name = "TopBarScroll"
		_top_scroll_box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_top_scroll_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_top_scroll_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return _top_scroll_box

func _render_top_bar(model: Dictionary) -> void:
	if _top_bar != null:
		_top_bar.remove_child(_top_scroll())
		_top_holder.remove_child(_top_bar)
		_top_bar.queue_free()
		for old in _top_scroll_box.get_children():
			_top_scroll_box.remove_child(old)
			old.queue_free()
	var units: Array = model.get("units", [])
	var learning: Dictionary = model.get("learning", {})
	_top_bar = HBoxContainer.new()
	_top_bar.add_theme_constant_override("separation", HudArmyVocab.VIEW_TOPBAR_SEPARATION)
	_top_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_holder.add_child(_top_bar)
	_top_bar.add_child(_top_scroll())
	var figures := HBoxContainer.new()
	figures.add_theme_constant_override("separation", HudArmyVocab.VIEW_TOPBAR_SEPARATION)
	_top_scroll_box.add_child(figures)
	var title := VBoxContainer.new()
	title.add_theme_constant_override("separation", 0)
	figures.add_child(title)
	title.add_child(_text(HudArmyVocab.PANEL_TITLE, HudStyle.INK_FAINT, HudArmyVocab.VIEW_TITLE_FONT_SIZE))
	var root: Dictionary = ArmyTree.index(units).get(ArmyTree.root_id(units), {})
	var people := _text(String(root.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK, HudArmyVocab.VIEW_PEOPLE_FONT_SIZE)
	people.name = "PeopleName"
	title.add_child(people)
	var leadership: LeaderController = model.get("leadership")
	figures.add_child(ArmyFigures.build(units, learning, true, Callable(),
		leadership.free_military_count() if leadership != null else ArmyFigures.NO_LEADERSHIP))
	var problems: Array = model.get("problems", [])
	if not problems.is_empty():
		_top_bar.add_child(_build_stepper(units, problems, int(model.get("problem_index", -1))))
	var any_home := ArmyTree.squads_under(units, ArmyTree.root_id(units)).any(
		func(squad: Dictionary) -> bool: return ArmySendPick.can_march(squad))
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
	var muster := _icon_button(HudMusterVocab.MANAGER_BUTTON_NAME, HudMusterVocab.MANAGER_BUTTON_MARK, "ghost", HudMusterVocab.MANAGER_BUTTON_TOOLTIP)
	muster.pressed.connect(func() -> void: muster_toggled.emit())
	_top_bar.add_child(muster)
	_top_bar.add_child(_separator())
	_top_bar.add_child(_close_button())

## `‹ ⚠ 2 of 5 Squads short ›`, in an amber-edged box.
func _build_stepper(units: Array, problems: Array, index: int) -> Control:
	var box := PanelContainer.new()
	box.name = HudArmyVocab.PROBLEM_STEPPER_NAME
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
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
	var text := _link(HudArmyVocab.PROBLEM_TEXT_NAME, ArmyReport.stepper_text(units, problems, index), HudArmyVocab.PROBLEM_TEXT_TOOLTIP)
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

# ---- the send bar (attack and help mode) ------------------------------------------------------------------------

## **THE SEND BAR**, pinned under the top bar while a send mode is on: `<mark> Attack · <army> · 9–15` (or `Call for help ·
## <camp>`), the tally (`16 soldiers`, and `vs 9–15` in attack), the arrival line, then the ONE filled action
## button and ✕. **A VIEW STATE ONLY**: the holder exists only while a mode is on and is freed the moment it ends, so a
## normal open carries no send node.
func _render_send_bar(model: Dictionary) -> void:
	var ctx := ArmySendPick.context_of(model)
	if ctx.is_empty():
		if _send_holder != null:
			_card_column.remove_child(_send_holder)
			_send_holder.queue_free()
			_send_holder = null
		return
	if _send_holder == null:
		_send_holder = VBoxContainer.new()
		_send_holder.add_theme_constant_override("separation", 0)
		_card_column.add_child(_send_holder)
		_card_column.move_child(_send_holder, _top_holder.get_index() + 1)
	for child in _send_holder.get_children():
		_send_holder.remove_child(child)
		child.queue_free()
	var mode := String(ctx["mode"])
	var attack := mode == HudArmyVocab.MODE_ATTACK
	var bar := ArmySendPick.bar_of(model.get("units", []), ctx)
	var frame := PanelContainer.new()
	frame.name = HudArmyVocab.SEND_BAR_NAME
	frame.custom_minimum_size = Vector2(0.0, HudArmyVocab.SEND_BAR_MIN_HEIGHT)
	var tone := _send_tone(ctx)
	var style := HudStyle.chip_stylebox(tone.darkened(HudArmyVocab.SEND_BAR_DARKEN))
	style.set_content_margin(SIDE_LEFT, HudArmyVocab.SEND_BAR_PADDING_H)
	style.set_content_margin(SIDE_RIGHT, HudArmyVocab.SEND_BAR_PADDING_H)
	style.set_content_margin(SIDE_TOP, HudArmyVocab.SEND_BAR_PADDING_V)
	style.set_content_margin(SIDE_BOTTOM, HudArmyVocab.SEND_BAR_PADDING_V)
	style.set_corner_radius_all(0)
	frame.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.SEND_BAR_SEPARATION)
	frame.add_child(row)
	row.add_child(_send_title(model, ctx, attack, tone))
	row.add_child(_send_tally(model, bar, mode))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	# THE MUSTER PICKER is the modes that go somewhere new (attack, march, a site); help sends to a camp already held and a
	# recall sends units home, so they carry none.
	if [HudArmyVocab.MODE_ATTACK, HudArmyVocab.MODE_MARCH, HudArmyVocab.MODE_SITE].has(mode):
		row.add_child(MusterManager.picker(model.get("muster", {}), func(id: int) -> void: muster_picked.emit(id)))
	row.add_child(_send_go(bar, mode, tone, bool(model.get("armed", false))))
	var leave := _button(HudArmyVocab.SEND_LEAVE_NAME, HudArmyVocab.SEND_LEAVE_TEXT, "ghost", _leave_tip(mode))
	leave.pressed.connect(func() -> void: send_left.emit())
	row.add_child(leave)
	_send_holder.add_child(frame)

## The bar's tone: attack and a site wear the danger tone, help the warning one, march and recall the plain signal one.
func _send_tone(ctx: Dictionary) -> Color:
	if ArmySendPick.is_strike(ctx):
		return HudStyle.DANGER
	return HudStyle.WARN if String(ctx["mode"]) == HudArmyVocab.MODE_HELP else HudStyle.SIGNAL

func _leave_tip(mode: String) -> String:
	match mode:
		HudArmyVocab.MODE_ATTACK:
			return HudArmyVocab.SEND_LEAVE_ATTACK_TOOLTIP
		HudArmyVocab.MODE_MARCH:
			return HudArmyVocab.SEND_LEAVE_MARCH_TOOLTIP
		HudArmyVocab.MODE_RECALL:
			return HudArmyVocab.SEND_LEAVE_RECALL_TOOLTIP
	return HudArmyVocab.SEND_LEAVE_HELP_TOOLTIP

func _send_title_text(model: Dictionary, ctx: Dictionary) -> String:
	match String(ctx["mode"]):
		HudArmyVocab.MODE_ATTACK:
			var army: Dictionary = model.get("attack_target", {})
			return HudArmyVocab.SEND_ATTACK_TITLE_FORMAT % String(army.get(HudArmyVocab.SIGHTED_NAME_KEY,
				HudArmyVocab.SEND_ATTACK_TARGET_FALLBACK))
		HudArmyVocab.MODE_MARCH:
			return HudArmyVocab.SEND_MARCH_TITLE
		HudArmyVocab.MODE_SITE:
			return HudArmyVocab.SEND_SITE_TITLE_FORMAT % String(ctx.get("label", ""))
		HudArmyVocab.MODE_RECALL:
			return HudArmyVocab.SEND_RECALL_TITLE
	return HudArmyVocab.SEND_HELP_TITLE_FORMAT % String(ctx.get("camp", ""))

## Left: the mode and whose errand it is. An attack names THEIR army and, dim, how many they are.
func _send_title(model: Dictionary, ctx: Dictionary, attack: bool, tone: Color) -> Control:
	var group := HBoxContainer.new()
	group.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	group.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if attack:
		var mark := TextureRect.new()
		mark.name = HudArmyVocab.SEND_MARK_NAME
		mark.texture = HudSprites.for_mark(HudArmyVocab.MARK_STRIKE_HARD)
		mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark.custom_minimum_size = Vector2(HudArmyVocab.SEND_MARK_SIZE, HudArmyVocab.SEND_MARK_SIZE)
		mark.modulate = tone
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		group.add_child(mark)
	var army: Dictionary = model.get("attack_target", {})
	var title := _text(_send_title_text(model, ctx), HudStyle.INK, HudArmyVocab.SEND_TITLE_FONT_SIZE)
	title.name = HudArmyVocab.SEND_TITLE_NAME
	group.add_child(title)
	if attack and not army.is_empty():
		var count := _text(HudArmyVocab.SEND_COUNT_FORMAT % HudArmyVocab.sighted_count_text(army), HudStyle.INK_DIM,
			HudArmyVocab.SEND_TITLE_FONT_SIZE)
		count.name = HudArmyVocab.SEND_COUNT_NAME
		group.add_child(count)
	return group

## Middle: `16 soldiers` (and `vs 9–15` in attack) over the arrival line, or the one instruction while nothing is ticked.
func _send_tally(model: Dictionary, bar: Dictionary, mode: String) -> Control:
	var attack := mode == HudArmyVocab.MODE_ATTACK
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if int(bar["picked"]) == 0:
		var empty := _text(HudArmyVocab.SEND_EMPTY_TEXT, HudStyle.INK_DIM, HudArmyVocab.NAME_FONT_SIZE)
		empty.name = HudArmyVocab.SEND_EMPTY_NAME
		column.add_child(empty)
		return column
	var line := HBoxContainer.new()
	line.name = HudArmyVocab.SEND_TALLY_NAME
	line.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var number := _text(str(int(bar["soldiers"])), HudStyle.INK, HudArmyVocab.SEND_TALLY_FONT_SIZE)
	number.name = "SendTallyNumber"
	line.add_child(number)
	var unit := _text(HudArmyVocab.SEND_SOLDIERS_TEXT, HudStyle.INK_DIM, HudArmyVocab.NAME_FONT_SIZE)
	unit.size_flags_vertical = Control.SIZE_SHRINK_END
	line.add_child(unit)
	var army: Dictionary = model.get("attack_target", {})
	if attack and not army.is_empty():
		var versus := _text(HudArmyVocab.SEND_VERSUS_TEXT, HudStyle.INK_DIM, HudArmyVocab.NAME_FONT_SIZE)
		versus.size_flags_vertical = Control.SIZE_SHRINK_END
		line.add_child(versus)
		var theirs := _text(HudArmyVocab.sighted_count_text(army), HudStyle.DANGER, HudArmyVocab.SEND_TALLY_FONT_SIZE)
		theirs.name = HudArmyVocab.SEND_VERSUS_NAME
		line.add_child(theirs)
	column.add_child(line)
	if String(bar["arrival"]) != "":
		var warn := bool(bar["arrival_warn"])
		var text := String(bar["arrival"])
		if warn and attack:
			text = HudArmyVocab.SEND_ARRIVE_WARN_MARK + " " + text
		var ink := HudStyle.INK_DIM
		if warn:
			ink = HudStyle.WARN
		elif mode == HudArmyVocab.MODE_HELP:
			ink = HudStyle.HEALTHY
		var arrival := _text(text, ink, HudArmyVocab.NAME_FONT_SIZE)
		arrival.name = HudArmyVocab.SEND_ARRIVAL_NAME
		if String(bar["arrival_tip"]) != "":
			HudWidgets.set_label_tooltip(arrival, String(bar["arrival_tip"]))
		column.add_child(arrival)
	return column

## Right: THE action. Solid fill in the mode's tone, so it cannot be mistaken for disabled chrome; greyed only while nothing
## is ticked.
func _send_go(bar: Dictionary, mode: String, tone: Color, armed: bool) -> Button:
	var no_way := bool(bar["no_way"])
	var live := int(bar["picked"]) > 0 and not no_way
	var text := HudArmyVocab.SEND_GO_HELP_TEXT
	var tip := HudArmyVocab.SEND_GO_HELP_TOOLTIP
	match mode:
		HudArmyVocab.MODE_ATTACK:
			text = HudArmyVocab.SEND_GO_ATTACK_TEXT
			tip = HudArmyVocab.SEND_GO_ATTACK_TOOLTIP
		HudArmyVocab.MODE_MARCH:
			text = HudArmyVocab.PICK_BUTTON_ARMED_TEXT if armed else HudArmyVocab.PICK_BUTTON_TEXT
			tip = HudArmyVocab.PICK_BUTTON_TOOLTIP
		HudArmyVocab.MODE_SITE:
			text = HudWarnVocab.SEND_GO
			tip = HudArmyVocab.SEND_GO_SITE_TOOLTIP
		HudArmyVocab.MODE_RECALL:
			text = HudArmyVocab.SEND_GO_RECALL_TEXT
			tip = HudArmyVocab.RECALL_TOOLTIP
	if not live:
		tip = HudArmyVocab.NO_WAY_TEXT if no_way else HudArmyVocab.SEND_GO_NONE_TOOLTIP
	var go := _button(HudArmyVocab.SEND_GO_NAME, text, "primary", tip)
	go.custom_minimum_size = Vector2(HudArmyVocab.SEND_GO_MIN_WIDTH, HudArmyVocab.SEND_GO_MIN_HEIGHT)
	go.disabled = not live
	var fill := tone if live else HudStyle.PANEL_SOLID.lightened(HudArmyVocab.SEND_DISABLED_LIGHTEN)
	if live and mode == HudArmyVocab.MODE_HELP:
		fill = HudStyle.HEALTHY if bool(bar["arrival_before"]) else HudStyle.WARN
	var ink := HudStyle.GROUND if live else HudStyle.INK_FAINT
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var box := go.get_theme_stylebox(state).duplicate() as StyleBoxFlat
		box.bg_color = fill
		go.add_theme_stylebox_override(state, box)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color"]:
		go.add_theme_color_override(key, ink)
	go.pressed.connect(func() -> void: send_confirmed.emit())
	return go

# ---- the detail column ----------------------------------------------------------------------------------------------

func _render_detail(model: Dictionary) -> void:
	var shown := [model.get("tab"), model.get("menu_open", false), (model.get("chooser", {}) as Dictionary).get("mode", "")]
	var scroll_at := _detail_scroll.scroll_vertical if shown == _detail_shown else 0
	_detail_shown = shown
	for old in _detail_head.get_children():
		_detail_head.remove_child(old)
		old.queue_free()
	if _detail != null:
		_detail_host.remove_child(_detail)
		_detail.queue_free()
	var units: Array = model.get("units", [])
	_detail = ArmyDetailColumn.new()
	_detail.tab_requested.connect(func(tab: String) -> void: tab_requested.emit(tab))
	_detail.command_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
	_detail.battle_order_requested.connect(func(id: int, key: String, fields: Dictionary) -> void:
		battle_order_requested.emit(id, key, fields))
	_detail.battle_requested.connect(func(unit_id: int) -> void: battle_requested.emit(unit_id))
	_detail.place_requested.connect(func(tile: Vector2i) -> void: place_requested.emit(tile))
	_detail.menu_toggled.connect(func() -> void: menu_toggled.emit())
	_detail.rename_started.connect(func() -> void: rename_started.emit())
	_detail.rename_saved.connect(func(text: String) -> void: rename_saved.emit(text))
	_detail.rename_cancelled.connect(func() -> void: rename_cancelled.emit())
	_detail.draft_edited.connect(func(text: String) -> void: draft_edited.emit(text))
	_detail.leadership_action.connect(func(action: String, id: int) -> void: leadership_action.emit(action, id))
	_detail.chooser_confirmed.connect(func() -> void: chooser_confirmed.emit())
	_detail.chooser_cancelled.connect(func() -> void: chooser_cancelled.emit())
	_detail.station_requested.connect(func() -> void: station_requested.emit())
	_detail.station_band_picked.connect(func(band_id: int) -> void: station_band_picked.emit(band_id))
	var detail_model := model.duplicate()
	detail_model["unit"] = ArmyTree.index(units).get(int(model.get("selected", HudArmyVocab.NO_UNIT)), {})
	_detail_host.add_child(_detail)
	_detail.build(detail_model, _detail_head)
	_detail_scroll.set_deferred("scroll_vertical", scroll_at)

# ---- the muster points list -----------------------------------------------------------------------------------------

## The manager popover: built only while it is open, right-aligned under the top bar's `Muster points` button.
func _render_muster_list(model: Dictionary) -> void:
	if _muster_list != null:
		remove_child(_muster_list)
		_muster_list.queue_free()
		_muster_list = null
	var muster: Dictionary = model.get("muster", {})
	if not bool(muster.get("open", false)):
		return
	_muster_list = MusterManager.new()
	_muster_list.build(muster)
	_muster_list.default_requested.connect(func(id: int) -> void: muster_default_requested.emit(id))
	_muster_list.rename_started.connect(func(id: int) -> void: muster_rename_started.emit(id))
	_muster_list.rename_saved.connect(func(id: int, text: String) -> void: muster_rename_saved.emit(id, text))
	_muster_list.rename_cancelled.connect(func() -> void: muster_rename_cancelled.emit())
	_muster_list.draft_edited.connect(func(text: String) -> void: muster_draft_edited.emit(text))
	_muster_list.remove_requested.connect(func(id: int) -> void: muster_remove_requested.emit(id))
	_muster_list.new_requested.connect(func() -> void: muster_new_requested.emit())
	_muster_list.add_saved.connect(func(text: String) -> void: muster_add_saved.emit(text))
	_muster_list.add_cancelled.connect(func() -> void: muster_add_cancelled.emit())
	add_child(_muster_list)
	_place_muster_list()

## Right edge on the card's inner right edge, top just under the top bar.
func _place_muster_list() -> void:
	if _muster_list == null:
		return
	var side := _margin.get_theme_constant("margin_left")
	var left := size.x - float(side) - HudArmyVocab.VIEW_TOPBAR_PADDING_H - HudMusterVocab.MANAGER_WIDTH
	var top := float(HudArmyVocab.VIEW_STAGE_MARGIN) + _top_holder.get_combined_minimum_size().y + HudMusterVocab.MANAGER_GAP
	_muster_list.position = Vector2(left, top)

## The keyboard goes to the list's name field after a build (a rebuild loses it).
func focus_muster_field() -> void:
	if _muster_list != null:
		_muster_list.focus_field()

func muster_list() -> MusterManager:
	return _muster_list
