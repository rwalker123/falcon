class_name PlaytestGhost
extends Control

## The visible half of a step run (issue #1102): a ghost cursor that glides to the target, a ring around the
## target Control or hex, and a caption beside it. Draws only; takes no input.

const CURSOR_COLOR := Color(1.0, 0.85, 0.1, 1.0)
const RING_COLOR := Color(1.0, 0.85, 0.1, 0.95)
const RING_WIDTH := 3.0
const RING_GROW := 6.0
const CURSOR_SIZE := 18.0
const CAPTION_FONT_SIZE := 16
const CAPTION_OFFSET := Vector2(22.0, 22.0)
const CAPTION_MARGIN := 8.0

var cursor := Vector2.ZERO
var cursor_visible := false
var ring_rect := Rect2()
var ring_poly := PackedVector2Array()
var caption := ""
var caption_anchor := Vector2.ZERO

func _init() -> void:
	name = "PlaytestGhost"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func clear() -> void:
	cursor_visible = false
	ring_rect = Rect2()
	ring_poly = PackedVector2Array()
	caption = ""
	queue_redraw()

## Glide the cursor to `target` over `seconds`; the caller awaits the returned tween's `finished`.
func glide_to(target: Vector2, seconds: float) -> Tween:
	if not cursor_visible:
		cursor = target
	cursor_visible = true
	var tween := create_tween()
	tween.tween_property(self, "cursor", target, seconds).set_trans(Tween.TRANS_SINE)
	return tween

func _process(_delta: float) -> void:
	if cursor_visible or caption != "":
		queue_redraw()

func _draw() -> void:
	if ring_rect.size != Vector2.ZERO:
		draw_rect(ring_rect.grow(RING_GROW), RING_COLOR, false, RING_WIDTH)
	if ring_poly.size() > 1:
		var closed := ring_poly.duplicate()
		closed.append(ring_poly[0])
		draw_polyline(closed, RING_COLOR, RING_WIDTH, true)
	if cursor_visible:
		var arrow := PackedVector2Array([cursor, cursor + Vector2(0.0, CURSOR_SIZE),
			cursor + Vector2(CURSOR_SIZE * 0.3, CURSOR_SIZE * 0.75), cursor + Vector2(CURSOR_SIZE * 0.7, CURSOR_SIZE * 0.7)])
		draw_colored_polygon(arrow, CURSOR_COLOR)
		draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[3], arrow[0]]), Color.BLACK, 1.5)
	if caption != "":
		var font := ThemeDB.fallback_font
		var text_size := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_FONT_SIZE)
		var at := caption_anchor + CAPTION_OFFSET
		at.x = clampf(at.x, CAPTION_MARGIN, maxf(size.x - text_size.x - CAPTION_MARGIN, CAPTION_MARGIN))
		at.y = clampf(at.y, text_size.y + CAPTION_MARGIN, maxf(size.y - CAPTION_MARGIN, CAPTION_MARGIN))
		var pad := Vector2(CAPTION_MARGIN, CAPTION_MARGIN * 0.5)
		draw_rect(Rect2(at - Vector2(pad.x, text_size.y) , text_size + pad * 2.0), Color(0, 0, 0, 0.8))
		draw_string(font, at, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_FONT_SIZE, CURSOR_COLOR)
