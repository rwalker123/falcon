class_name WarnPlacesPanel
extends AutoSizingPanel

## **WHERE THEY WORK** (issue #844): the stage work screen for one other people's places, the hexes they work that you
## also care about, and what you can do about each. It is a free-floating card, so it is an `AutoSizingPanel`
## (`.claude/rules/client/panel-framework.md`): it hugs the LEFT of the stage region, takes the height its content needs,
## and scrolls its body when the region is shorter. The map keeps every click beside it (root `IGNORE`, card `STOP`).
##
## It draws a PAYLOAD (the `P_*` keys) the controller builds and presses leave as signals; it holds no model. The
## colour key and the hex swatches are `WarnHexMark`s over `WarnOffPlaces.LOOKS`, the table the map's places view reads.

signal step_requested(delta: int)
signal state_pressed(state: String)
signal chip_pressed(index: int)
signal action_pressed(action: String)
signal switch_pressed(sheet: String)
signal back_pressed
signal close_pressed

const P_PEOPLE := "people"
const P_NAME := "name"
const P_US := "us"
const P_INDEX := "index"
const P_TOTAL := "total"
const P_COUNTS := "counts"
const P_PICKED_STATE := "picked_state"
const P_CHIPS := "chips"
const P_PLACE := "place"
const P_EMPTY := "empty"
const P_NEAREST := "nearest"
const P_OURS := "ours"
const P_STANDS := "stands"
const P_SWITCH := "switch"
const P_ACTIONS := "actions"
const P_NOTE := "note"
## A dim line where nothing can be done here: `WarnDim`.
const P_DIM := "dim"
const P_FORM := "form"
## True when the form replaces an answer's buttons: the panel then offers `‹ Back`.
const P_BACK := "back"

const NODE_COUNT_PREFIX := "Count_"
const NODE_ACTION_PREFIX := "Action_"
const NODE_SWITCH_PREFIX := "Switch_"
const NODE_CHIP_PREFIX := "Chip_"
const NODE_BACK := "WarnBack"

var _card: PanelContainer = null
var _top: VBoxContainer = null
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
var _fit_pending := false
var _room_width := 0.0


func _ready() -> void:
	super()
	name = HudWarnVocab.PANEL_NAME
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	target_width = HudWarnVocab.PANEL_WIDTH
	max_width = HudWarnVocab.PANEL_WIDTH
	min_height = HudWarnVocab.PANEL_MIN_HEIGHT
	bottom_margin = HudWarnVocab.PANEL_MARGIN
	centred_in_room = false
	visible = false
	_card = PanelContainer.new()
	_card.name = "WarnPlacesCard"
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)
	var pad := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, HudWarnVocab.PANEL_PADDING)
	_card.add_child(pad)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudWarnVocab.PANEL_SEPARATION)
	pad.add_child(column)
	_top = VBoxContainer.new()
	_top.name = "WarnTop"
	_top.add_theme_constant_override("separation", HudWarnVocab.PANEL_SEPARATION)
	column.add_child(_top)
	_scroll = ScrollContainer.new()
	_scroll.name = "WarnScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.name = "WarnBody"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", HudWarnVocab.PANEL_SEPARATION)
	var body_theme := Theme.new()
	body_theme.default_font_size = HudWarnVocab.BODY_FONT_SIZE
	_body.theme = body_theme
	_scroll.add_child(_body)


# ---- public ---------------------------------------------------------------------------------------------------------

## Draw `payload` (the `P_*` keys) and fit the card to the room.
func render(payload: Dictionary) -> void:
	var keep := _scroll.scroll_vertical
	_clear(_top)
	_detach_form()
	_clear(_body)
	_build_top(payload)
	_build_body(payload)
	visible = true
	refit()
	_scroll.scroll_vertical = keep


func dismiss() -> void:
	visible = false
	_detach_form()
	_clear(_top)
	_clear(_body)


func is_open() -> bool:
	return visible


func card() -> PanelContainer:
	return _card


## The part of `region` the card leaves clear: right of the card (and a margin), the region's whole height.
static func clear_rect(region: Rect2) -> Rect2:
	var margin := float(HudWarnVocab.PANEL_MARGIN)
	var card_width := minf(maxf(region.size.x - margin * 2.0, 0.0), HudWarnVocab.PANEL_WIDTH)
	var left := region.position.x + margin + card_width + margin
	return Rect2(left, region.position.y, maxf(region.end.x - left, 0.0), region.size.y)


## The stage tells a surface how wide its region is.
func set_room_width(width: float) -> void:
	_room_width = width


## Place against the region now (the left edge, the top, the width the region allows) and size the height to the content once the
## layout has run. A wrapped label that has not been laid out is as wide as one pixel and wants a line per word, so a height measured
## in the frame the content was built would be the ceiling's; one frame on the minimum sizes are real, and a second fit settles the
## heights that depend on the width.
func refit() -> void:
	if not visible or _fit_pending or not is_inside_tree():
		return
	_fit_pending = true
	_place_now()
	await get_tree().process_frame
	if visible:
		_fit_now()
	await get_tree().process_frame
	_fit_pending = false
	if visible:
		_fit_now()


func _place_now() -> void:
	var room := available_room(HudWarnVocab.PANEL_MARGIN)
	var width := minf(room.size.x, HudWarnVocab.PANEL_WIDTH)
	target_width = width
	max_width = width
	fit_width(0.0, 0.0)
	position = room.position


func _fit_now() -> void:
	var room := available_room(HudWarnVocab.PANEL_MARGIN)
	_place_now()
	min_height = minf(HudWarnVocab.PANEL_MIN_HEIGHT, room.size.y)
	max_height = room.size.y
	fit_to_content(_body.get_combined_minimum_size().y, _chrome_height(), _scroll)


## What the card's content wants, top and body and the card's own padding and frame: the height a fit gives it.
func content_height() -> float:
	return _body.get_combined_minimum_size().y + _chrome_height()


## The height around the scrolling body: the fixed top, the padding, the gap, and the card's frame.
func _chrome_height() -> float:
	return _top.get_combined_minimum_size().y + float(HudWarnVocab.PANEL_PADDING * 2 + HudWarnVocab.PANEL_SEPARATION) \
		+ _card.get_theme_stylebox("panel").get_minimum_size().y


# ---- the fixed top: eyebrow, the people, the key ------------------------------------------------------------------

func _build_top(payload: Dictionary) -> void:
	var us := int(payload.get(P_US, HudConst.PLAYER_FACTION_ID))
	var people := int(payload.get(P_PEOPLE, HudConst.NO_FACTION_ID))
	var head := HBoxContainer.new()
	_top.add_child(head)
	var eyebrow := _text(HudWarnVocab.PANEL_EYEBROW, HudWarnVocab.EYEBROW_FONT_SIZE, HudStyle.INK_DIM)
	eyebrow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	eyebrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(eyebrow)
	var close := Button.new()
	close.name = "WarnClose"
	close.text = HudWarnVocab.CLOSE_GLYPH
	close.tooltip_text = HudWarnVocab.CLOSE_TIP
	HudStyle.apply_link_button(close)
	close.pressed.connect(func() -> void: close_pressed.emit())
	head.add_child(close)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP)
	_top.add_child(row)
	var title := _text(String(payload.get(P_NAME, "")), HudWarnVocab.NAME_FONT_SIZE, WarnOffPlaces.people_color(people))
	title.name = "WarnPeopleName"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	row.add_child(title)
	var total := int(payload.get(P_TOTAL, 1))
	if total > 1:
		row.add_child(_step_button(HudWarnVocab.STEP_PREV, -1, "WarnPrev"))
		var at := _text(HudWarnVocab.STEP_FORMAT % [int(payload.get(P_INDEX, 0)) + 1, total],
			HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
		at.name = "WarnStepAt"
		row.add_child(at)
		row.add_child(_step_button(HudWarnVocab.STEP_NEXT, 1, "WarnNext"))
	var grid := GridContainer.new()
	grid.name = "WarnCounts"
	grid.columns = HudWarnVocab.COUNT_GRID_COLUMNS
	grid.add_theme_constant_override("h_separation", HudWarnVocab.COUNT_GRID_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudWarnVocab.COUNT_GRID_SEPARATION)
	_top.add_child(grid)
	var counts: Dictionary = payload.get(P_COUNTS, {})
	var lit := String(payload.get(P_PICKED_STATE, ""))
	for state in WarnOffPlaces.LEGEND_ORDER:
		var n := int(counts.get(state, 0))
		if n > 0:
			grid.add_child(_count_button(state, n, us, people, state == lit))


func _step_button(glyph: String, delta: int, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = glyph
	button.flat = true
	button.tooltip_text = HudWarnVocab.STEP_TIP
	HudStyle.apply_link_button(button)
	button.pressed.connect(func() -> void: step_requested.emit(delta))
	return button


func _count_button(state: String, n: int, us: int, people: int, lit: bool) -> Button:
	var button := Button.new()
	button.name = NODE_COUNT_PREFIX + state
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = HudWarnVocab.COUNT_BUTTON_HEIGHT
	button.tooltip_text = String(HudWarnVocab.STATE_TIPS.get(state, ""))
	HudStyle.apply_button(button, "ghost")
	if lit:
		for item in ["normal", "hover", "pressed", "focus"]:
			var box := button.get_theme_stylebox(item).duplicate() as StyleBoxFlat
			if box != null:
				box.border_color = HudStyle.INK
				box.set_border_width_all(HudWarnVocab.COUNT_LIT_BORDER)
				button.add_theme_stylebox_override(item, box)
	var content := HBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = HudWarnVocab.COUNT_PADDING
	content.offset_right = -HudWarnVocab.COUNT_PADDING
	content.add_theme_constant_override("separation", HudWarnVocab.COUNT_PADDING)
	content.alignment = BoxContainer.ALIGNMENT_BEGIN
	content.add_child(WarnHexMark.for_state(state, us, people))
	var number := _text(str(n), HudWarnVocab.COUNT_FONT_SIZE, HudStyle.INK)
	number.name = "Number"
	number.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content.add_child(number)
	var word := _text(String(HudWarnVocab.STATE_WORDS.get(state, state)), HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
	word.name = "Word"
	word.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content.add_child(word)
	button.add_child(content)
	button.pressed.connect(func() -> void: state_pressed.emit(state))
	return button


# ---- the scrolling body: the picked place -------------------------------------------------------------------------

func _build_body(payload: Dictionary) -> void:
	var place: Dictionary = payload.get(P_PLACE, {})
	if place.is_empty():
		var empty := _text(String(payload.get(P_EMPTY, "")), HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
		empty.name = "WarnEmpty"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.add_child(empty)
		return
	var chips: Array = payload.get(P_CHIPS, [])
	if chips.size() > 1:
		var flow := HFlowContainer.new()
		flow.name = "WarnChips"
		_body.add_child(flow)
		for chip in chips:
			flow.add_child(_chip(chip))
	_body.add_child(_place_header(place))
	var nearest := String(payload.get(P_NEAREST, ""))
	if nearest != "":
		_body.add_child(_wrapped(HudWarnVocab.NEAREST_LABEL + "  " + nearest, HudStyle.INK_DIM, "WarnNearest"))
	var ours := String(payload.get(P_OURS, ""))
	if ours != "":
		var us_color := WarnOffPlaces.people_color(int(payload.get(P_US, HudConst.PLAYER_FACTION_ID)))
		_body.add_child(_wrapped(HudWarnVocab.OURS_LABEL + "  " + ours, us_color, "WarnOurs"))
	var stands: Dictionary = payload.get(P_STANDS, {})
	if not stands.is_empty():
		_body.add_child(_stands(stands))
	var note := String(payload.get(P_NOTE, ""))
	if note != "":
		_body.add_child(_wrapped(note, HudStyle.DANGER, "WarnNote"))
	var dim := String(payload.get(P_DIM, ""))
	if dim != "":
		_body.add_child(_wrapped(dim, HudStyle.INK_DIM, "WarnDim"))
	var switch: Array = payload.get(P_SWITCH, [])
	if not switch.is_empty():
		_body.add_child(_switch(switch))
	if bool(payload.get(P_BACK, false)):
		_body.add_child(_back_button())
	var form: Control = payload.get(P_FORM)
	if form != null:
		_body.add_child(form)
	var actions: Array = payload.get(P_ACTIONS, [])
	if not actions.is_empty():
		var column := VBoxContainer.new()
		column.name = "WarnActions"
		column.add_theme_constant_override("separation", HudWarnVocab.ACTION_SEPARATION)
		_body.add_child(column)
		for action in actions:
			column.add_child(_action(action))


## The picked place's header: its icon at `ICON_BOX` left of two lines, the name over their band's name.
func _place_header(place: Dictionary) -> HBoxContainer:
	var head := HBoxContainer.new()
	head.name = "WarnPlaceHeader"
	head.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP * 2)
	var icon := _place_icon(place)
	icon.name = "WarnPlaceIcon"
	head.add_child(icon)
	var lines := VBoxContainer.new()
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lines.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lines.add_theme_constant_override("separation", 0)
	head.add_child(lines)
	var name_label := _text(String(place.get("name", "")), HudWarnVocab.PLACE_NAME_FONT_SIZE, HudStyle.INK)
	name_label.name = "WarnPlaceName"
	name_label.clip_text = true
	lines.add_child(name_label)
	var their_band := String(place.get("band_name", ""))
	if their_band != "":
		var band_label := _text(their_band, HudWarnVocab.DIM_FONT_SIZE, HudStyle.INK_DIM)
		band_label.name = "WarnTheirBand"
		band_label.clip_text = true
		lines.add_child(band_label)
	return head


func _back_button() -> Button:
	var button := Button.new()
	button.name = NODE_BACK
	button.text = HudWarnVocab.BACK_LABEL
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.tooltip_text = HudWarnVocab.BACK_TIP
	HudStyle.apply_link_button(button)
	button.pressed.connect(func() -> void: back_pressed.emit())
	return button


func _chip(chip: Dictionary) -> Button:
	var button := Button.new()
	button.name = NODE_CHIP_PREFIX + str(int(chip.get("index", 0)))
	button.text = String(chip.get("label", ""))
	button.add_theme_font_size_override("font_size", HudWarnVocab.NAME_CHIP_FONT_SIZE)
	HudStyle.apply_pill_toggle(button, bool(chip.get("on", false)))
	var index := int(chip.get("index", 0))
	button.pressed.connect(func() -> void: chip_pressed.emit(index))
	return button


func _stands(stands: Dictionary) -> PanelContainer:
	var box := PanelContainer.new()
	box.name = "WarnStands"
	var style := StyleBoxFlat.new()
	style.bg_color = HudStyle.READOUT_BG
	style.border_color = HudStyle.LINE
	style.set_border_width_all(HudWarnVocab.STAND_BORDER)
	style.set_content_margin_all(HudWarnVocab.STAND_PADDING)
	box.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudWarnVocab.STAND_PADDING)
	box.add_child(row)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(column)
	column.add_child(_wrapped(String(stands.get("text", "")), HudStyle.INK, "WarnStandsText"))
	var second := String(stands.get("second", ""))
	if second != "":
		var dim := _wrapped(second, HudStyle.INK_DIM, "WarnStandsSecond")
		dim.add_theme_font_size_override("font_size", HudWarnVocab.DIM_FONT_SIZE)
		column.add_child(dim)
	return box


func _switch(entries: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "WarnSwitch"
	row.add_theme_constant_override("separation", 0)
	for entry in entries:
		var button := Button.new()
		var sheet := String(entry.get("id", ""))
		button.name = NODE_SWITCH_PREFIX + sheet
		button.text = String(entry.get("text", ""))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(button, "primary" if bool(entry.get("on", false)) else "ghost")
		button.pressed.connect(func() -> void: switch_pressed.emit(sheet))
		row.add_child(button)
	return row


func _action(action: Dictionary) -> Button:
	var button := Button.new()
	var id := String(action.get("id", ""))
	button.name = NODE_ACTION_PREFIX + id
	button.text = String(action.get("text", ""))
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var variant := String(action.get("variant", "ghost"))
	HudStyle.apply_button(button, variant)
	var reason := String(action.get("tip", ""))
	button.tooltip_text = reason
	if bool(action.get("disabled", false)):
		button.disabled = true
		button.tooltip_text = reason
	else:
		button.pressed.connect(func() -> void: action_pressed.emit(id))
	return button


# ---- small builders -----------------------------------------------------------------------------------------------

func _text(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _wrapped(text: String, color: Color, node_name: String) -> Label:
	var label := _text(text, HudWarnVocab.BODY_FONT_SIZE, color)
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## The place's own art: a herd by its species, anything else by its mark; the client's glyph where it has no art.
func _place_icon(place: Dictionary) -> Control:
	var box := HudWarnVocab.ICON_BOX
	var species := String(place.get("species", ""))
	var texture: Texture2D = null
	var glyph := ""
	if species != "":
		texture = FaunaSprites.for_herd(species)
		glyph = FoodIcons.for_herd(species)
	if texture == null:
		texture = HudSprites.for_mark_optional(String(place.get("mark", "")))
	var control := HudWidgets.build_marker_icon(texture, glyph, box, HudWarnVocab.BODY_FONT_SIZE)
	control.custom_minimum_size = Vector2(box, box)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return control


## The form is the controller's node and outlives a redraw: take it out before its parent's children are freed.
func _detach_form() -> void:
	for child in _body.get_children():
		if child.has_meta(&"warn_form"):
			_body.remove_child(child)


func _clear(box: Control) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
