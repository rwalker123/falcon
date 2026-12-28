class_name ProductionRing
extends Control

## **A GOODS TILE'S ART AND ITS RING.** The art (or, with no art, the good's name) stands centred in a square
## box; while the stock is falling a ring round the box fills clockwise with `fraction` of a circle in `tint`.
## A `fraction` below zero draws no ring. The box is one size either way, so a tile never moves. On the picked
## (lit) tile the unfilled part of the ring is dark; elsewhere it is light.

var fraction: float
var tint: Color
var track: Color

func _init(art: Texture2D, name_text: String, ring_fraction: float, ring_tint: Color, picked: bool) -> void:
	fraction = ring_fraction
	tint = ring_tint
	track = HudStyle.GROUND if picked \
		else Color(HudStyle.INK_FAINT, HudProductionVocab.GOODS_RING_TRACK_ALPHA)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(HudProductionVocab.GOODS_RING_BOX, HudProductionVocab.GOODS_RING_BOX)
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	if fraction >= 0.0:
		set_meta(HudProductionVocab.RING_META, fraction)
	if art != null:
		var picture := TextureRect.new()
		picture.texture = art
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(picture)
		var inset := (HudProductionVocab.GOODS_RING_BOX - HudProductionVocab.GOODS_TILE_ICON_SIZE) * 0.5
		picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		picture.offset_left = inset
		picture.offset_top = inset
		picture.offset_right = -inset
		picture.offset_bottom = -inset
		return
	var words := ProductionWidgets.label(name_text, HudProductionVocab.GOODS_TILE_NAME_FONT_SIZE, HudStyle.INK_DIM)
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.max_lines_visible = HudProductionVocab.TILE_NAME_MAX_LINES
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(words)
	words.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _draw() -> void:
	if fraction < 0.0:
		return
	var centre := size * 0.5
	var radius := (minf(size.x, size.y) - HudProductionVocab.GOODS_RING_WIDTH) * 0.5
	draw_arc(centre, radius, 0.0, TAU, HudProductionVocab.GOODS_RING_SEGMENTS,
		track, HudProductionVocab.GOODS_RING_WIDTH, true)
	var start := -PI * 0.5
	var share := maxf(fraction, HudProductionVocab.GOODS_RING_MIN_FRACTION)
	draw_arc(centre, radius, start, start + TAU * share, HudProductionVocab.GOODS_RING_SEGMENTS, tint,
		HudProductionVocab.GOODS_RING_WIDTH, true)
