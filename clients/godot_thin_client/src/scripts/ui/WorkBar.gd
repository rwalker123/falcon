class_name WorkBar
extends Control

## **THE WORK BAR — the selected band's hands by kind of work, bottom-centre** (`docs/plan_work_trails.md`
## section 2). One compact bar: the band's stage icon, name and total hands on the left; one chip per kind
## on the token ring (hands, a staffed bar, the kind's main income); the eye on the right.
##
## ⛔ **IT DERIVES NOTHING.** Every figure comes from `WorkOverlayModel.build_kinds`, the same model the map
## draws from. **IT NEVER GROWS WITH THE NUMBER OF SITES, only with the number of kinds.**
##
## ⛔ **THE GEOMETRY IS ARITHMETIC IN A PUBLIC FUNCTION** — `place()` spends fixed chip and gap widths, so
## the bar's rect is known in the same frame it is asked for (Control layout is deferred a frame). The
## structure is the retired source list's: a `CanvasLayer` of its own below every docked HUD surface, made
## and owned by `MapView`.

## Hovering a chip highlights its kind; leaving clears it.
signal kind_hovered(kind_id: String)
signal kind_unhovered()
## Clicking a chip pins its highlight (and again clears it) — `MapView` owns the pin.
signal kind_pressed(kind_id: String)
## The eye: held = the overlay is hidden.
signal eye_held(held: bool)

## A map annotation: above the map (layer 0), below `Main.HUD_LAYER` (101), the minimap (102) and the
## picker popovers (105) — 100 is the last index under all of them.
const LAYER_INDEX := 100

# ---- geometry (every one is spent arithmetically in `place`) -----------------------------------
const PAD := 8.0
const BAR_HEIGHT := 52.0
const LEFT_WIDTH := 150.0
const CHIP_WIDTH := 96.0
const CHIP_GAP := 6.0
## A chip narrower than this cannot hold its figures, and shows its icon and hands alone.
const CHIP_MIN_WIDTH := 64.0
## The icon-and-hands chip. Narrower than this and the bar is hidden rather than drawn squeezed.
const CHIP_COMPACT_WIDTH := 52.0
const EYE_WIDTH := 34.0
const SECTION_GAP := 8.0
## Clear of the build stamp that rides the bottom edge, and of the screen edges the minimap and the turn
## orb occupy on either side of centre.
const BOTTOM_CLEARANCE := 64.0
const SIDE_CLEARANCE := 12.0
## Between the bar and the bottom panel when that is open under it.
const PANEL_CLEARANCE := 8.0
const ICON_SIDE := 16.0
const STAGE_ICON_SIDE := 24.0
const NAME_FONT_SIZE := 12
const SUB_FONT_SIZE := 10
const HANDS_FONT_SIZE := 13
const RATE_FONT_SIZE := 10
const STAFFED_BAR_HEIGHT := 3.0
const STAFFED_TRACK_ALPHA := 0.35
const PINNED_BORDER_WIDTH := 2
## Inside a chip: the margin, the row gap and the label's trailing allowance.
const CHIP_PAD := 4.0
const CHIP_ROW_GAP := 8.0
const CHIP_LABEL_TRAIL := 10.0
const CHIP_HANDS_TOP := 1.0
const NAME_TOP_NUDGE := 2.0
const HANDS_HEIGHT_EXTRA := 4.0

var canvas_layer: CanvasLayer = null

var _background: Panel = null
var _stage_icon: TextureRect = null
var _name_label: Label = null
var _total_label: Label = null
var _eye: Button = null
var _chips: Array[Button] = []
var _chip_parts: Array[Dictionary] = []
var _kinds: Array[Dictionary] = []
var _pinned := HudWorkTrailsVocab.KIND_NONE
## The bar's rect in canvas units after the last `place`, for a harness and for the hex card to stay clear.
var _rect := Rect2()

func setup(parent: Node, layer_index: int = LAYER_INDEX) -> void:
	canvas_layer = CanvasLayer.new()
	canvas_layer.layer = layer_index
	canvas_layer.name = "WorkBarLayer"
	parent.add_child(canvas_layer)
	canvas_layer.add_child(self)
	name = "WorkBar"
	# A click on the bar must not fall through to the map (`MapView` reads clicks in `_unhandled_input`).
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_background = Panel.new()
	var box: StyleBoxFlat = HudStyle.card_stylebox()
	box.content_margin_left = 0
	box.content_margin_right = 0
	box.content_margin_top = 0
	box.content_margin_bottom = 0
	_background.add_theme_stylebox_override("panel", box)
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_stage_icon = TextureRect.new()
	_stage_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_stage_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_stage_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage_icon)
	_name_label = _label(NAME_FONT_SIZE, HudStyle.INK)
	_total_label = _label(SUB_FONT_SIZE, HudStyle.INK_DIM)
	_eye = Button.new()
	HudStyle.apply_button(_eye, "ghost")
	_eye.text = HudWorkTrailsVocab.EYE_GLYPH
	_eye.tooltip_text = HudWorkTrailsVocab.EYE_TOOLTIP
	_eye.focus_mode = Control.FOCUS_NONE
	_eye.mouse_filter = Control.MOUSE_FILTER_STOP
	_eye.button_down.connect(func() -> void: eye_held.emit(true))
	_eye.button_up.connect(func() -> void: eye_held.emit(false))
	add_child(_eye)

func _label(font_size: int, ink: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.clip_text = true
	add_child(label)
	return label

## One chip slot: a flat button carrying hover, click and tooltip, with ignore-filtered children over it.
func _build_chip(index: int) -> void:
	var chip := Button.new()
	HudStyle.apply_link_button(chip, HudStyle.INK)
	chip.focus_mode = Control.FOCUS_NONE
	chip.mouse_filter = Control.MOUSE_FILTER_STOP
	chip.mouse_entered.connect(func() -> void: _on_chip_entered(index))
	chip.mouse_exited.connect(func() -> void: kind_unhovered.emit())
	chip.pressed.connect(func() -> void: _on_chip_pressed(index))
	add_child(chip)
	var icon := TextureRect.new()
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(icon)
	var hands := _chip_label(chip, HANDS_FONT_SIZE, HudStyle.INK)
	var rate := _chip_label(chip, RATE_FONT_SIZE, HudStyle.INK_DIM)
	var track := ColorRect.new()
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(track)
	var fill := ColorRect.new()
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(fill)
	_chips.append(chip)
	_chip_parts.append({"icon": icon, "hands": hands, "rate": rate, "track": track, "fill": fill})

func _chip_label(chip: Button, font_size: int, ink: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.clip_text = true
	chip.add_child(label)
	return label

func _on_chip_entered(index: int) -> void:
	if index < _kinds.size():
		kind_hovered.emit(String(_kinds[index][WorkOverlayModel.KIND_ID]))

func _on_chip_pressed(index: int) -> void:
	if index < _kinds.size():
		kind_pressed.emit(String(_kinds[index][WorkOverlayModel.KIND_ID]))

## The pinned kind, drawn as a lit border on its chip.
func set_pinned(kind_id: String) -> void:
	_pinned = kind_id

## Push this frame's model: the band's name and stage art and its kinds. Hidden with no kinds.
func update_model(band_name: String, stage_sprite: Texture2D, kinds: Array) -> void:
	if kinds.is_empty():
		visible = false
		_kinds.clear()
		return
	_kinds.clear()
	for kind in kinds:
		_kinds.append(kind)
	while _chips.size() < _kinds.size():
		_build_chip(_chips.size())
	_name_label.text = band_name
	var total := WorkOverlayModel.total_hands(_kinds)
	_total_label.text = HudWorkTrailsVocab.BAR_HANDS_ONE if total == 1 \
		else HudWorkTrailsVocab.BAR_HANDS_FORMAT % total
	_stage_icon.texture = stage_sprite
	_stage_icon.visible = stage_sprite != null
	for i in range(_chips.size()):
		_chips[i].visible = i < _kinds.size()
		if i < _kinds.size():
			_render_chip(i, _kinds[i])
	visible = true

func _render_chip(index: int, kind: Dictionary) -> void:
	var parts: Dictionary = _chip_parts[index]
	var icon: Texture2D = WorkOverlayModel.kind_icon(String(kind[WorkOverlayModel.KIND_ID]))
	(parts["icon"] as TextureRect).texture = icon
	(parts["icon"] as TextureRect).modulate = kind[WorkOverlayModel.KIND_COLOR]
	var hands_text := String(kind.get(WorkOverlayModel.KIND_HANDS_TEXT, ""))
	(parts["hands"] as Label).text = hands_text if hands_text != "" \
		else HudWorkTrailsVocab.CHIP_HANDS_FORMAT % int(kind[WorkOverlayModel.KIND_HANDS])
	(parts["rate"] as Label).text = String(kind[WorkOverlayModel.KIND_RATE_TEXT])
	(parts["rate"] as Label).add_theme_color_override("font_color",
		HudStyle.WARN if bool(kind.get(WorkOverlayModel.KIND_RATE_WARN, false)) else HudStyle.INK_DIM)
	var color: Color = kind[WorkOverlayModel.KIND_COLOR]
	var track: Color = color
	track.a = STAFFED_TRACK_ALPHA
	(parts["track"] as ColorRect).color = track
	(parts["fill"] as ColorRect).color = color
	var has_bar := bool(kind[WorkOverlayModel.KIND_HAS_WANTED])
	(parts["track"] as ColorRect).visible = has_bar
	(parts["fill"] as ColorRect).visible = has_bar
	_chips[index].tooltip_text = String(kind[WorkOverlayModel.KIND_TOOLTIP])
	var lit := String(kind[WorkOverlayModel.KIND_ID]) == _pinned
	var border := color if lit else Color(0, 0, 0, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0)
	style.border_color = border
	style.set_border_width_all(PINNED_BORDER_WIDTH if lit else 0)
	style.set_corner_radius_all(HudStyle.CARD_CORNER_RADIUS / 2)
	_chips[index].add_theme_stylebox_override("normal", style)

## The bar's width for `chips` chips — arithmetic, so `place` and a harness agree.
static func width_for(chips: int) -> float:
	return PAD * 2.0 + LEFT_WIDTH + SECTION_GAP + float(chips) * CHIP_WIDTH \
		+ float(maxi(chips - 1, 0)) * CHIP_GAP + SECTION_GAP + EYE_WIDTH

## The bar's width without the band's name and total.
static func bare_width_for(chips: int) -> float:
	return width_for(chips) - LEFT_WIDTH - SECTION_GAP

## Place the bar bottom-centre of `bounds`, `clearance` off its foot, beside `avoid` (what stands in the
## corner) when the two would meet, and lay out every child off the same arithmetic. Beside an open card
## (`beside_card`) a bar with no room for the band's name is not drawn.
func place(bounds: Rect2, clearance: float = BOTTOM_CLEARANCE, avoid: Rect2 = Rect2(),
		beside_card: bool = false) -> void:
	if _kinds.is_empty():
		return
	var count := _kinds.size()
	var room := maxf(bounds.size.x - SIDE_CLEARANCE * 2.0, 0.0)
	var left := bounds.position.x + SIDE_CLEARANCE
	var top := bounds.end.y - BAR_HEIGHT - clearance
	var wanted := minf(width_for(count), room)
	var centred := Rect2(bounds.position.x + (bounds.size.x - wanted) * 0.5, top, wanted, BAR_HEIGHT)
	var beside := avoid.has_area() and centred.intersects(avoid)
	if beside:
		room = minf(room, maxf(avoid.position.x - SIDE_CLEARANCE - left, 0.0))
	# A narrow bar drops the name and total first, then each chip's rate and staffed bar.
	var named := room >= width_for(count)
	var width := width_for(count) if named else minf(bare_width_for(count), room)
	var at := Vector2(bounds.position.x + (bounds.size.x - width) * 0.5, top)
	if beside:
		at.x = maxf(minf(at.x, avoid.position.x - SIDE_CLEARANCE - width), left)
	var chip_w := CHIP_WIDTH
	if not named:
		chip_w = minf((width - bare_width_for(count)) / float(count) + CHIP_WIDTH, CHIP_WIDTH)
	var compact := chip_w < CHIP_MIN_WIDTH
	canvas_layer.visible = chip_w >= CHIP_COMPACT_WIDTH and (named or not beside_card)
	position = at
	size = Vector2(width, BAR_HEIGHT)
	_rect = Rect2(position, size)
	_background.position = Vector2.ZERO
	_background.size = size
	var x := PAD
	_stage_icon.visible = named and _stage_icon.texture != null
	_name_label.visible = named
	_total_label.visible = named
	if named:
		_stage_icon.position = Vector2(x, (BAR_HEIGHT - STAGE_ICON_SIDE) * 0.5)
		_stage_icon.size = Vector2(STAGE_ICON_SIDE, STAGE_ICON_SIDE)
		var text_x := x + (STAGE_ICON_SIDE + SECTION_GAP * 0.5 if _stage_icon.visible else 0.0)
		var text_w := LEFT_WIDTH - (text_x - x)
		_name_label.position = Vector2(text_x, PAD * 0.5 + NAME_TOP_NUDGE)
		_name_label.size = Vector2(text_w, BAR_HEIGHT * 0.5 - NAME_TOP_NUDGE)
		_total_label.position = Vector2(text_x, BAR_HEIGHT * 0.5)
		_total_label.size = Vector2(text_w, BAR_HEIGHT * 0.5 - PAD * 0.5)
		x += LEFT_WIDTH + SECTION_GAP
	for i in range(_kinds.size()):
		var chip := _chips[i]
		chip.position = Vector2(x, PAD * 0.5)
		chip.size = Vector2(chip_w, BAR_HEIGHT - PAD)
		var parts: Dictionary = _chip_parts[i]
		var inner_h := BAR_HEIGHT - PAD
		(parts["icon"] as TextureRect).position = Vector2(CHIP_PAD, CHIP_PAD)
		(parts["icon"] as TextureRect).size = Vector2(ICON_SIDE, ICON_SIDE)
		(parts["hands"] as Label).position = Vector2(ICON_SIDE + CHIP_ROW_GAP, CHIP_HANDS_TOP)
		(parts["hands"] as Label).size = Vector2(chip_w - ICON_SIDE - CHIP_LABEL_TRAIL, ICON_SIDE + HANDS_HEIGHT_EXTRA)
		(parts["rate"] as Label).visible = not compact
		var staffed := not compact and bool(_kinds[i][WorkOverlayModel.KIND_HAS_WANTED])
		(parts["track"] as ColorRect).visible = staffed
		(parts["fill"] as ColorRect).visible = staffed
		(parts["track"] as ColorRect).position = Vector2(CHIP_PAD, ICON_SIDE + CHIP_ROW_GAP)
		(parts["track"] as ColorRect).size = Vector2(chip_w - CHIP_PAD * 2.0, STAFFED_BAR_HEIGHT)
		var kind: Dictionary = _kinds[i]
		var share := 1.0
		if bool(kind[WorkOverlayModel.KIND_HAS_WANTED]):
			share = clampf(float(kind[WorkOverlayModel.KIND_HANDS]) / float(kind[WorkOverlayModel.KIND_WANTED]), 0.0, 1.0)
		(parts["fill"] as ColorRect).position = Vector2(CHIP_PAD, ICON_SIDE + CHIP_ROW_GAP)
		(parts["fill"] as ColorRect).size = Vector2((chip_w - CHIP_PAD * 2.0) * share, STAFFED_BAR_HEIGHT)
		(parts["rate"] as Label).position = Vector2(CHIP_PAD, ICON_SIDE + CHIP_ROW_GAP + STAFFED_BAR_HEIGHT)
		(parts["rate"] as Label).size = Vector2(chip_w - CHIP_PAD * 2.0, inner_h - (ICON_SIDE + CHIP_ROW_GAP + STAFFED_BAR_HEIGHT))
		x += chip_w + CHIP_GAP
	_eye.position = Vector2(width - PAD - EYE_WIDTH, PAD * 0.5)
	_eye.size = Vector2(EYE_WIDTH, BAR_HEIGHT - PAD)

## The bar's rect in canvas units as last placed; `Rect2()` while hidden.
func placed_rect() -> Rect2:
	return _rect if visible and canvas_layer.visible else Rect2()

func chip_count() -> int:
	return _kinds.size()

func hide_bar() -> void:
	visible = false
