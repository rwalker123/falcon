class_name WarnPlacesPanel
extends AutoSizingPanel

## **SHARED SITES** (issue #844): the stage work screen for the places you and one other people both work (and any place
## where something stands between you), and what you can do about each. It is a free-floating card, so it is an `AutoSizingPanel`
## (`.claude/rules/client/panel-framework.md`): it hugs the LEFT of the stage region, takes the height its content needs,
## and scrolls its body when the region is shorter. The map keeps every click beside it (root `IGNORE`, card `STOP`).
## With the pay step open only the GOODS scroll: the site and the form's questions are fixed above them, and Cancel and the
## send are fixed below. A room too short for that scrolls the site and the questions with the goods.
##
## It draws a PAYLOAD (the `P_*` keys) the controller builds and presses leave as signals; it holds no model. The
## lit hexes on the map are the list of sites; the card holds one site and steps through them.

signal step_requested(delta: int)
signal site_step_requested(delta: int)
signal chip_pressed(index: int)
signal action_pressed(action: String)
signal cancel_pressed
signal close_pressed

## `{known: spec, own: spec}` of `RegardFace.specs`, or absent before the sim has published its cuts.
const P_REGARD := "regard"
const P_PEOPLE := "people"
const P_NAME := "name"
const P_INDEX := "index"
const P_TOTAL := "total"
const P_CHIPS := "chips"
const P_PLACE := "place"
const P_EMPTY := "empty"
const P_NEAREST := "nearest"
## How many shared sites there are, and which one is picked, from 1 (0 while none is): `◀ Site 1 of 3 ▶`.
const P_SITES := "sites"
const P_SITE_AT := "site_at"
## Who works the place: `X and Y both work here.` ("" when nothing is said).
const P_WORKERS := "workers"
const P_STANDS := "stands"
const P_ACTIONS := "actions"
const P_NOTE := "note"
## The pay step, in the `FORM_*` parts (`{}` when no band of ours can pay); it replaces the buttons, and `Cancel` returns to them.
const P_FORM := "form"
const FORM_HEAD := "head"
const FORM_GOODS := "goods"
const FORM_FOOT := "foot"
## The send's own row inside `FORM_FOOT`: `Cancel` goes first in it.
const FORM_ROW := "row"

const NODE_ACTION_PREFIX := "Action_"
const NODE_CHIP_PREFIX := "Chip_"
const NODE_CANCEL := "WarnCancel"
## The hex marks the card leads with: before the people's name, before what stands, before the envoy button.
const NODE_PEOPLE_MARK := "WarnPeopleMark"
const NODE_STANDS_MARK := "WarnStandsMark"
const NODE_ACTION_MARK := "WarnActionMark"

var _card: PanelContainer = null
var _top: VBoxContainer = null
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
## The picked place and the form's questions: in the body, or fixed under the top while the pay step is open (`_seat_details`).
var _details: VBoxContainer = null
var _foot: VBoxContainer = null
var _form_open := false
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
	_details = _column("WarnDetails", body_theme)
	_body.add_child(_details)
	_foot = _column("WarnFoot", body_theme)
	_foot.visible = false
	column.add_child(_foot)


# ---- public ---------------------------------------------------------------------------------------------------------

## Draw `payload` (the `P_*` keys) and fit the card to the room.
func render(payload: Dictionary) -> void:
	var keep := _scroll.scroll_vertical
	_wipe()
	_form_open = payload.has(P_FORM)
	_build_top(payload)
	_build_body(payload)
	_seat_details(_form_open)
	visible = true
	refit()
	_scroll.scroll_vertical = keep


func dismiss() -> void:
	visible = false
	_form_open = false
	_wipe()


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
	if _form_open:
		_seat_details(true)
		_seat_details(_chrome_height() + HudWarnVocab.FORM_GOODS_MIN_HEIGHT <= room.size.y)
	fit_to_content(_body.get_combined_minimum_size().y, _chrome_height(), _scroll)


## What the card's content wants, top and body and the card's own padding and frame: the height a fit gives it.
func content_height() -> float:
	return _body.get_combined_minimum_size().y + _chrome_height()


## The height around the scrolling body: the fixed top, the fixed foot, the padding, the gaps, and the card's frame.
func _chrome_height() -> float:
	var foot := _foot.get_combined_minimum_size().y + float(HudWarnVocab.PANEL_SEPARATION) if _foot.visible else 0.0
	return _top.get_combined_minimum_size().y + float(HudWarnVocab.PANEL_PADDING * 2 + HudWarnVocab.PANEL_SEPARATION) \
		+ foot + _card.get_theme_stylebox("panel").get_minimum_size().y


## Put the picked place (and the form's questions) under the fixed top, or first in the scrolling body.
func _seat_details(pinned: bool) -> void:
	var seat := _top if pinned else _body
	if _details.get_parent() == seat:
		return
	_details.get_parent().remove_child(_details)
	seat.add_child(_details)
	if not pinned:
		_body.move_child(_details, 0)


# ---- the fixed top: eyebrow, the people, the site stepper ---------------------------------------------------------

func _build_top(payload: Dictionary) -> void:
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
	var outline := WarnHexMark.outline_of(people, WarnHexMark.CARD_MARK_SIZE)
	outline.name = NODE_PEOPLE_MARK
	row.add_child(outline)
	var title := _text(String(payload.get(P_NAME, "")), HudWarnVocab.NAME_FONT_SIZE, WarnOffPlaces.people_color(people))
	title.name = "WarnPeopleName"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	row.add_child(title)
	var regard: Dictionary = payload.get(P_REGARD, {})
	for side in [RegardFace.SIDE_THEIRS, RegardFace.SIDE_OURS]:
		if regard.has(side):
			row.add_child(RegardFace.build(regard[side]))
	var total := int(payload.get(P_TOTAL, 1))
	if total > 1:
		row.add_child(_step_button(HudWarnVocab.STEP_PREV, "WarnPrev", HudWarnVocab.STEP_TIP, func() -> void: step_requested.emit(-1)))
		var at := _text(HudWarnVocab.STEP_FORMAT % [int(payload.get(P_INDEX, 0)) + 1, total],
			HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
		at.name = "WarnStepAt"
		row.add_child(at)
		row.add_child(_step_button(HudWarnVocab.STEP_NEXT, "WarnNext", HudWarnVocab.STEP_TIP, func() -> void: step_requested.emit(1)))
	var sites := int(payload.get(P_SITES, 0))
	var site_at := int(payload.get(P_SITE_AT, 0))
	if sites >= HudWarnVocab.SITE_STEP_MIN or (sites > 0 and site_at == 0):
		_top.add_child(_site_stepper(site_at, sites))


## `◀ Site 1 of 3 ▶` across the card; with no site picked it says how many there are.
func _site_stepper(site_at: int, sites: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "WarnSites"
	row.add_child(_step_button(HudWarnVocab.STEP_PREV, "WarnSitePrev", HudWarnVocab.SITE_PREV_TIP,
		func() -> void: site_step_requested.emit(-1)))
	var words := HudWarnVocab.SITE_AT_FORMAT % [site_at, sites]
	if site_at == 0:
		words = HudWarnVocab.PLACES_ONE if sites == 1 else HudWarnVocab.PLACES_FORMAT % sites
	var at := _text(words, HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK)
	at.name = "WarnSiteAt"
	at.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	at.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(at)
	row.add_child(_step_button(HudWarnVocab.STEP_NEXT, "WarnSiteNext", HudWarnVocab.SITE_NEXT_TIP,
		func() -> void: site_step_requested.emit(1)))
	return row


func _step_button(glyph: String, node_name: String, tip: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = glyph
	button.flat = true
	button.tooltip_text = tip
	HudStyle.apply_link_button(button)
	button.pressed.connect(on_press)
	return button


# ---- the scrolling body: the picked place -------------------------------------------------------------------------

func _build_body(payload: Dictionary) -> void:
	var place: Dictionary = payload.get(P_PLACE, {})
	if place.is_empty():
		var empty := _text(String(payload.get(P_EMPTY, "")), HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
		empty.name = "WarnEmpty"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_details.add_child(empty)
		return
	var chips: Array = payload.get(P_CHIPS, [])
	if chips.size() > 1:
		var flow := HFlowContainer.new()
		flow.name = "WarnChips"
		_details.add_child(flow)
		for chip in chips:
			flow.add_child(_chip(chip))
	_details.add_child(_place_header(place))
	var nearest := String(payload.get(P_NEAREST, ""))
	if nearest != "":
		_details.add_child(WarnPlaceHeader.nearest_label(nearest))
	var workers := String(payload.get(P_WORKERS, ""))
	if workers != "":
		_details.add_child(_wrapped(workers, HudStyle.INK, "WarnWorkers"))
	var stands: Dictionary = payload.get(P_STANDS, {})
	if not stands.is_empty():
		_details.add_child(_stands(stands, int(payload.get(P_PEOPLE, HudConst.NO_FACTION_ID))))
	var note := String(payload.get(P_NOTE, ""))
	if note != "":
		_details.add_child(_wrapped(note, HudStyle.DANGER, "WarnNote"))
	if payload.has(P_FORM):
		_build_form(payload[P_FORM])
	var actions: Array = payload.get(P_ACTIONS, [])
	if not actions.is_empty():
		var drawn := actions.all(func(action: Dictionary) -> bool: return action.has("mark"))
		var column: BoxContainer = HBoxContainer.new() if drawn else VBoxContainer.new()
		column.name = "WarnActions"
		column.add_theme_constant_override("separation", HudWarnVocab.ACTION_SEPARATION)
		_body.add_child(column)
		for action in actions:
			column.add_child(_action(action))


## The picked place's header: its icon at `ICON_BOX` left of its name.
func _place_header(place: Dictionary) -> HBoxContainer:
	return WarnPlaceHeader.header(place)


## The pay step: its questions with the place, its goods in the scrolling body, and `Cancel` beside its send in the foot.
func _build_form(form: Dictionary) -> void:
	var cancel := Button.new()
	cancel.name = NODE_CANCEL
	cancel.text = HudWarnVocab.CANCEL_LABEL
	cancel.add_theme_font_size_override("font_size", HudWarnVocab.FORM_FONT_SIZE)
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(func() -> void: cancel_pressed.emit())
	_foot.visible = true
	if form.is_empty():
		_foot.add_child(cancel)
		return
	_details.add_child(form[FORM_HEAD])
	_body.add_child(form[FORM_GOODS])
	_foot.add_child(form[FORM_FOOT])
	var row: HBoxContainer = form[FORM_ROW]
	row.add_child(cancel)
	row.move_child(cancel, 0)


func _chip(chip: Dictionary) -> Button:
	var button := Button.new()
	button.name = NODE_CHIP_PREFIX + str(int(chip.get("index", 0)))
	button.text = String(chip.get("label", ""))
	button.add_theme_font_size_override("font_size", HudWarnVocab.NAME_CHIP_FONT_SIZE)
	HudStyle.apply_pill_toggle(button, bool(chip.get("on", false)))
	var index := int(chip.get("index", 0))
	button.pressed.connect(func() -> void: chip_pressed.emit(index))
	return button


func _stands(stands: Dictionary, people: int) -> PanelContainer:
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
	var state := String(stands.get("state", ""))
	if state != "":
		var mark := WarnHexMark.for_state(state, HudConst.PLAYER_FACTION_ID, people, WarnHexMark.CARD_MARK_SIZE)
		mark.name = NODE_STANDS_MARK
		row.add_child(mark)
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


func _action(action: Dictionary) -> Button:
	var button := Button.new()
	var id := String(action.get("id", ""))
	button.name = NODE_ACTION_PREFIX + id
	button.text = String(action.get("text", ""))
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var variant := String(action.get("variant", "ghost"))
	HudStyle.apply_button(button, variant)
	var mark_state := String(action.get("mark_state", ""))
	if mark_state != "":
		_lead_with_mark(button, mark_state, int(action.get("mark_people", HudConst.NO_FACTION_ID)))
	button.tooltip_text = String(action.get("tip", ""))
	if action.has("mark"):
		_draw_action(button, String(action["mark"]))
	if bool(action.get("disabled", false)):
		button.disabled = true
	else:
		button.pressed.connect(func() -> void: action_pressed.emit(id))
	return button


## The button as its picture in its own colours, its words the first line of the hover. The pictures of one place share a row.
func _draw_action(button: Button, mark: String) -> void:
	button.tooltip_text = button.text if button.tooltip_text == "" \
		else HudWarnVocab.ACTION_HOVER_FORMAT % [button.text, button.tooltip_text]
	button.text = ""
	button.icon = HudSprites.for_mark(mark)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.custom_minimum_size.y = HudWarnVocab.ACTION_ICON_HEIGHT
	HudStyle.tint_button_icon(button, Color.WHITE, HudWarnVocab.ACTION_ICON_SIZE)
	button.add_theme_color_override("icon_hover_color", Color.WHITE)
	HudWidgets.trim_button_padding(button, HudWarnVocab.ACTION_ICON_PADDING, HudWarnVocab.ACTION_ICON_PADDING)


## A button that leads with a state's hex: room in every box of the button's own, the mark vertically centred in it.
func _lead_with_mark(button: Button, state: String, people: int) -> void:
	for item in ["normal", "hover", "pressed", "focus", "disabled"]:
		var room := button.get_theme_stylebox(item).duplicate() as StyleBox
		room.content_margin_left = HudWarnVocab.STAND_PADDING + WarnHexMark.CARD_MARK_SIZE.x + HudWarnVocab.HEADER_GAP
		button.add_theme_stylebox_override(item, room)
	var mark := WarnHexMark.for_state(state, HudConst.PLAYER_FACTION_ID, people, WarnHexMark.CARD_MARK_SIZE)
	mark.name = NODE_ACTION_MARK
	mark.size = WarnHexMark.CARD_MARK_SIZE
	button.add_child(mark)
	button.resized.connect(func() -> void:
		mark.position = Vector2(HudWarnVocab.STAND_PADDING, (button.size.y - mark.size.y) * 0.5))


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


func _column(node_name: String, look: Theme) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = node_name
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", HudWarnVocab.PANEL_SEPARATION)
	box.theme = look
	return box


## Empty every part of the card, keeping `_details` itself: it goes back to the body, where the next draw finds it.
func _wipe() -> void:
	_details.get_parent().remove_child(_details)
	for box: VBoxContainer in [_top, _details, _body, _foot]:
		_clear(box)
	_body.add_child(_details)
	_foot.visible = false


func _clear(box: Control) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
