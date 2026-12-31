class_name HexCard
extends PanelContainer

## The hex card — the graphical hover card that replaced the plain tooltip (`docs/plan_work_trails.md`
## §3). A real `Control` filled from the model `HexCardRows.build` returns: a header (terrain, coords dim
## on the right), a row of tag pills, then one row per thing on the hex — icon, name, state, right-hand
## figure, a thin bar and a dim second line. Text never wraps; a long second line ellipses and the model
## keeps it whole. It never takes the pointer. It is rebuilt when the hovered hex changes, not per frame.

const V := preload("res://src/scripts/ui/hud/hud_hex_card_vocab.gd")

## Card width at interface scale 1.
const CARD_WIDTH := 340.0
## The fill's opacity: the map shows through a little, and the text stays readable over its markers.
const FILL_ALPHA := 0.82
## Gap between the hovered hex and the card, and between the card and the work bar.
const PLACE_GAP := 10.0
const MARGIN_H := 12
const MARGIN_V := 9
const SECTION_GAP := 7
const ROW_GAP := 2
const ROW_ITEM_GAP := 6
const TAG_GAP := 5
const TAG_PAD_H := 7
const TAG_PAD_V := 1
const TAG_RADIUS := 9
const TAG_ICON_SIZE := 14
const ROW_ICON_SIZE := 18
const NAME_ICON_SIZE := 14
const BAR_HEIGHT := 4.0
const BAR_TRACK_ALPHA := 0.22
const FIGURE_MIN_WIDTH := 44.0
const HEADER_FONT_SIZE := 15
const BODY_FONT_SIZE := 13
const SUB_FONT_SIZE := 11
const TAG_FONT_SIZE := 11
const BORDER_ALPHA := 0.9

## A bar that draws a filled fraction of a track. Inner so the card stays one script.
class ThinBar extends Control:
	var fraction := 0.0
	var color := Color.WHITE
	func _draw() -> void:
		var track := color
		track.a = HexCard.BAR_TRACK_ALPHA
		draw_rect(Rect2(Vector2.ZERO, size), track)
		draw_rect(Rect2(Vector2.ZERO, Vector2(size.x * fraction, size.y)), color)

var _model: Dictionary = {}
var _box: VBoxContainer
## The last `place` arguments, so the card can re-place itself once its content has laid out.
var _placed := false
var _place_hex_rect := Rect2()
var _place_bounds := Rect2()
var _place_avoid := Rect2()
var _refit_queued := false

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100
	visible = false
	var style := HudStyle.card_stylebox()
	style.bg_color = Color(HudStyle.PANEL_SOLID, FILL_ALPHA)
	style.border_color.a = BORDER_ALPHA
	style.shadow_size = 0
	style.content_margin_left = MARGIN_H
	style.content_margin_right = MARGIN_H
	style.content_margin_top = MARGIN_V
	style.content_margin_bottom = MARGIN_V
	add_theme_stylebox_override("panel", style)
	custom_minimum_size = Vector2(CARD_WIDTH, 0.0)
	_box = VBoxContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", SECTION_GAP)
	add_child(_box)
	# The tag row is an HFlowContainer, which reports its height only after its first sort, at the end of
	# the frame `show_model` built it in. Sized before that, the card is one tag row short. Godot grows a
	# Control to a LARGER minimum only when the minimum CHANGES, so moving between two hexes whose cards
	# are the same height left the short card standing with its last bar hanging off the bottom. So the
	# card measures again once that sort has run (`place` queues it), and on any later minimum change.
	minimum_size_changed.connect(_refit)

## Show `model` (a `HexCardRows.build` result).
func show_model(model: Dictionary) -> void:
	_model = model
	for child in _box.get_children():
		_box.remove_child(child)
		child.queue_free()
	_box.add_child(_header(model))
	var tags: Array = model.get(V.MODEL_TAGS, [])
	if not tags.is_empty():
		_box.add_child(_tag_row(tags))
	var rows: Array = model.get(V.MODEL_ROWS, [])
	if not rows.is_empty():
		var column := VBoxContainer.new()
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_theme_constant_override("separation", SECTION_GAP)
		for row in rows:
			column.add_child(_row(row))
		_box.add_child(column)
	visible = true
	size = get_combined_minimum_size()

## Every text the card shows, joined — what a harness reads in place of the old tooltip's one Label.
func text_dump() -> String:
	var parts: PackedStringArray = []
	parts.append(String(_model.get(V.MODEL_HEADER, "")))
	parts.append(String(_model.get(V.MODEL_COORDS, "")))
	for tag in _model.get(V.MODEL_TAGS, []):
		parts.append(String(tag[V.TAG_TEXT]))
	for row in _model.get(V.MODEL_ROWS, []):
		for key in [V.ROW_NAME, V.ROW_STATE, V.ROW_FIGURE, V.ROW_SUB_FULL]:
			var text := String(row.get(key, ""))
			if text != "":
				parts.append(text)
	return "\n".join(parts)

## The model the card is showing (rows carry the `action` slot #1031 fills).
func model() -> Dictionary:
	return _model

## Place beside `hex_rect` (viewport coordinates): right of it, flipped left near the edge, clamped
## inside `bounds` (the part of the screen nothing covers) and clear of `avoid` (the work bar) when
## that is a real rect.
func place(hex_rect: Rect2, bounds: Rect2, avoid: Rect2) -> void:
	_placed = true
	_place_hex_rect = hex_rect
	_place_bounds = bounds
	_place_avoid = avoid
	if not _refit_queued:
		_refit_queued = true
		_refit_after_sort.call_deferred()
	_place_now()

## Size the card to its minimum and put it beside the stored hex. Queues nothing, so a refit can call it.
func _place_now() -> void:
	var hex_rect := _place_hex_rect
	var bounds := _place_bounds
	var avoid := _place_avoid
	var card := get_combined_minimum_size()
	size = card
	var pos := Vector2(hex_rect.end.x + PLACE_GAP, hex_rect.get_center().y - card.y * 0.5)
	if pos.x + card.x > bounds.end.x:
		pos.x = hex_rect.position.x - PLACE_GAP - card.x
	pos.x = clampf(pos.x, bounds.position.x, maxf(bounds.end.x - card.x, bounds.position.x))
	pos.y = clampf(pos.y, bounds.position.y, maxf(bounds.end.y - card.y, bounds.position.y))
	if avoid.size != Vector2.ZERO and Rect2(pos, card).intersects(avoid):
		pos.y = maxf(avoid.position.y - PLACE_GAP - card.y, bounds.position.y)
	position = pos

## The deferred re-measure `place` queues: it runs after the containers built this frame have sorted.
func _refit_after_sort() -> void:
	_refit_queued = false
	_refit()

func _refit() -> void:
	if not visible:
		return
	if _placed:
		_place_now()
	else:
		size = get_combined_minimum_size()

func _header(model: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var title := _label(String(model.get(V.MODEL_HEADER, "")), HEADER_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	# The coords label must not clip: a clipping Label reports a zero minimum width, and the title's
	# EXPAND_FILL then squeezes it to nothing.
	var coords := _label(String(model.get(V.MODEL_COORDS, "")), SUB_FONT_SIZE, HudStyle.INK_DIM)
	coords.clip_text = false
	coords.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	coords.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(coords)
	return row

func _tag_row(tags: Array) -> Control:
	var flow := HFlowContainer.new()
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override("h_separation", TAG_GAP)
	flow.add_theme_constant_override("v_separation", TAG_GAP)
	for tag in tags:
		var pill := PanelContainer.new()
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = HudStyle.LINE_SOFT
		sb.set_corner_radius_all(TAG_RADIUS)
		sb.content_margin_left = TAG_PAD_H
		sb.content_margin_right = TAG_PAD_H
		sb.content_margin_top = TAG_PAD_V
		sb.content_margin_bottom = TAG_PAD_V
		pill.add_theme_stylebox_override("panel", sb)
		var inner := HBoxContainer.new()
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_theme_constant_override("separation", TAG_GAP)
		var icon := _icon(tag.get(V.TAG_ICON), String(tag.get(V.TAG_GLYPH, "")), TAG_ICON_SIZE, TAG_FONT_SIZE)
		if icon != null:
			inner.add_child(icon)
		var tag_label := _label(String(tag[V.TAG_TEXT]), TAG_FONT_SIZE, tag[V.TAG_COLOR])
		tag_label.clip_text = false
		tag_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		inner.add_child(tag_label)
		pill.add_child(inner)
		flow.add_child(pill)
	return flow

func _row(row: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", ROW_GAP)
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", ROW_ITEM_GAP)
	var icon := _icon(row.get(V.ROW_ICON), String(row.get(V.ROW_GLYPH, "")), ROW_ICON_SIZE, BODY_FONT_SIZE)
	if icon != null:
		line.add_child(icon)
	var name_label := _label(String(row[V.ROW_NAME]), BODY_FONT_SIZE, HudStyle.INK)
	line.add_child(name_label)
	var name_icon := _icon(row.get(V.ROW_NAME_ICON), "", NAME_ICON_SIZE, BODY_FONT_SIZE)
	if name_icon != null:
		# The rung icon sits right after the name; a spacer takes the slack so the figure stays right. The name
		# keeps its natural width (a clipping Label would report none).
		name_label.clip_text = false
		name_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		line.add_child(name_icon)
		var spacer := Control.new()
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(spacer)
	else:
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var figure := String(row.get(V.ROW_FIGURE, ""))
	if figure != "":
		var figure_label := _label(figure, BODY_FONT_SIZE, HudStyle.INK)
		figure_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		figure_label.custom_minimum_size.x = maxf(FIGURE_MIN_WIDTH, _text_width(figure, BODY_FONT_SIZE))
		figure_label.size_flags_horizontal = Control.SIZE_SHRINK_END
		line.add_child(figure_label)
	column.add_child(line)
	if float(row.get(V.ROW_BAR, V.NO_BAR)) >= 0.0:
		var bar := ThinBar.new()
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.custom_minimum_size = Vector2(0.0, BAR_HEIGHT)
		bar.fraction = float(row[V.ROW_BAR])
		bar.color = row[V.ROW_BAR_COLOR]
		column.add_child(bar)
	# The second line: the state word first (it is the row's attention mark and must not be cut), then the
	# dim sub text, which ellipses.
	var state := String(row.get(V.ROW_STATE, ""))
	var sub := String(row.get(V.ROW_SUB, ""))
	if state != "" or sub != "":
		var second := HBoxContainer.new()
		second.mouse_filter = Control.MOUSE_FILTER_IGNORE
		second.add_theme_constant_override("separation", ROW_ITEM_GAP)
		if state != "":
			var state_label := _label(state, SUB_FONT_SIZE, row[V.ROW_STATE_COLOR])
			state_label.clip_text = false
			state_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			second.add_child(state_label)
		if sub != "":
			var sub_label := _label(sub, SUB_FONT_SIZE, row[V.ROW_SUB_COLOR])
			sub_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			second.add_child(sub_label)
		column.add_child(second)
	return column

## A label that never wraps and ellipses past its width.
func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label

func _icon(texture: Variant, glyph: String, box: int, font_size: int) -> Control:
	if texture is Texture2D:
		var rect := TextureRect.new()
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.texture = texture
		rect.custom_minimum_size = Vector2(box, box)
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		return rect
	if glyph != "":
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.text = glyph
		label.add_theme_font_size_override("font_size", font_size)
		label.custom_minimum_size = Vector2(box, 0.0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		return label
	return null

func _text_width(text: String, font_size: int) -> float:
	var font := get_theme_default_font()
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
