extends Control
class_name KnowledgeToken

## **ONE KNOWLEDGE, AS A ROUND TOKEN** — the knowledge screen's only drawn control (the docstring on
## `KnowledgePanel` says why the rest are plain containers). The three states are three drawings, so a
## player reads them before they read a word:
##
## - **known** — a solid amber disc with a dark glyph;
## - **learning** — a dark disc with an amber ring filled to the progress;
## - **not begun** — a dashed outline and a dim glyph, DRAWN rather than hidden.
##
## On top of the state: a blue `NEW` badge (learned this turn), a teal `◇` at the corner (known, and
## nothing uses it yet), and a blue ring around the one being read. The glyph is the knowledge's own
## initial — there is no per-knowledge art, and a letter is a handle that cannot be wrong for a
## knowledge the config adds tomorrow.
##
## **A TOKEN IS A READING, NEVER A BUTTON IN THE TECH-TREE SENSE**: pressing one selects it for the
## reading panel and does nothing else. It is a `Control` with `gui_input` rather than a `Button`
## because a `Button` ignores the stylebox a flat state would give it (see `knowledge-panel.md`).
##
## Everything it draws comes off the node dictionary (`KnowledgeRoster`) and the `HudKnowledgeVocab`
## geometry; the colours are `HudStyle`'s, read at draw time because that palette is themed.

## The token was pressed — the knowledge's key.
signal pressed(key: String)

var _node: Dictionary = {}
var _diameter: float = HudKnowledgeVocab.TOKEN_DIAMETER
var _glyph_size: int = HudKnowledgeVocab.TOKEN_GLYPH_FONT_SIZE
var _selected: bool = false
## Whether the `NEW` badge and the `◇` mark are drawn. A list row states both in its own figure, so it
## draws neither on the small token.
var _marks: bool = true

## Configure and (re)draw. `diameter` is the disc; the control's own box is exactly that, and the
## selection ring, the badge and the mark are drawn just outside it.
func configure(node: Dictionary, diameter: float, glyph_size: int, selected: bool, marks: bool) -> void:
	_node = node
	_diameter = diameter
	_glyph_size = glyph_size
	_selected = selected
	_marks = marks
	custom_minimum_size = Vector2(diameter, diameter)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = String(node.get(HudKnowledgeVocab.NODE_LABEL, ""))
	set_meta(HudKnowledgeVocab.NODE_META, String(node.get(HudKnowledgeVocab.NODE_KEY, "")))
	queue_redraw()

func node_key() -> String:
	return String(_node.get(HudKnowledgeVocab.NODE_KEY, ""))

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			pressed.emit(node_key())

func _draw() -> void:
	if _node.is_empty():
		return
	var centre := size * 0.5
	var radius := _diameter * 0.5
	var amber := HudKnowledgeVocab.ink_amber()
	var state := String(_node.get(HudKnowledgeVocab.NODE_STATE, HudKnowledgeVocab.NODE_STATE_NOT_BEGUN))
	var glyph_ink := HudStyle.INK_FAINT
	match state:
		HudKnowledgeVocab.NODE_STATE_KNOWN:
			draw_circle(centre, radius, amber)
			glyph_ink = HudKnowledgeVocab.ink_on_amber()
		HudKnowledgeVocab.NODE_STATE_LEARNING:
			draw_circle(centre, radius, HudKnowledgeVocab.learning_fill())
			# The ring: a faint full track, and the amber arc over it to the progress, from twelve o'clock.
			var ring_radius := radius - HudKnowledgeVocab.TOKEN_RING_WIDTH * 0.5
			draw_arc(centre, ring_radius, 0.0, TAU, HudKnowledgeVocab.TOKEN_ARC_POINTS, HudStyle.LINE,
				HudKnowledgeVocab.TOKEN_RING_WIDTH, true)
			var fraction := clampf(float(_node.get(HudKnowledgeVocab.NODE_PROGRESS, 0.0)), 0.0, 1.0)
			if fraction > 0.0:
				draw_arc(centre, ring_radius, -PI * 0.5, -PI * 0.5 + TAU * fraction,
					HudKnowledgeVocab.TOKEN_ARC_POINTS, amber, HudKnowledgeVocab.TOKEN_RING_WIDTH, true)
			glyph_ink = HudStyle.INK
		_:
			_draw_dashed_outline(centre, radius - HudKnowledgeVocab.TOKEN_OUTLINE_WIDTH * 0.5)
	var art := HudKnowledgeVocab.art_for_node(_node)
	if art != null:
		_draw_art(art, centre, glyph_ink)
	else:
		_draw_glyph(centre, glyph_ink)
	if _selected:
		draw_arc(centre, radius + HudKnowledgeVocab.TOKEN_SELECTION_GAP, 0.0, TAU,
			HudKnowledgeVocab.TOKEN_ARC_POINTS, HudKnowledgeVocab.ink_new(),
			HudKnowledgeVocab.TOKEN_SELECTION_WIDTH, true)
	if not _marks:
		return
	if bool(_node.get(HudKnowledgeVocab.NODE_UNSPENT, false)):
		_draw_text(HudKnowledgeVocab.READY_MARK, HudKnowledgeVocab.READY_MARK_FONT_SIZE,
			Vector2(size.x + HudKnowledgeVocab.READY_MARK_INSET, size.y), HudKnowledgeVocab.ink_ready(), false)
	if bool(_node.get(HudKnowledgeVocab.NODE_NEW, false)):
		_draw_new_badge()

## The not-begun outline: a ring broken into `TOKEN_DASH_COUNT` dashes, every other arc of the circle.
func _draw_dashed_outline(centre: Vector2, ring_radius: float) -> void:
	var step := TAU / float(HudKnowledgeVocab.TOKEN_DASH_COUNT)
	for dash in range(0, HudKnowledgeVocab.TOKEN_DASH_COUNT, 2):
		var start := step * float(dash)
		draw_arc(centre, ring_radius, start, start + step, HudKnowledgeVocab.TOKEN_ARC_POINTS / 8,
			HudStyle.INK_FAINT, HudKnowledgeVocab.TOKEN_OUTLINE_WIDTH, true)

## The knowledge's own mark, centred at `TOKEN_ART_FRACTION` of the diameter and tinted with the ink the
## letter would take, so it reads on amber (known), on the dark fill (learning) and on nothing (not begun).
func _draw_art(art: Texture2D, centre: Vector2, ink: Color) -> void:
	var edge := _diameter * HudKnowledgeVocab.TOKEN_ART_FRACTION
	draw_texture_rect(art, Rect2(centre - Vector2(edge, edge) * 0.5, Vector2(edge, edge)), false, ink)

func _draw_glyph(centre: Vector2, ink: Color) -> void:
	var label := String(_node.get(HudKnowledgeVocab.NODE_LABEL, ""))
	if label == "":
		return
	_draw_text(label.substr(0, 1).to_upper(), _glyph_size, centre, ink, true)

## The blue `NEW` pill, centred on the top edge and sitting just above it.
func _draw_new_badge() -> void:
	var font := get_theme_default_font()
	var text_size := font.get_string_size(HudKnowledgeVocab.BADGE_NEW, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		HudKnowledgeVocab.BADGE_FONT_SIZE)
	var box := Vector2(text_size.x + HudKnowledgeVocab.BADGE_PADDING_H * 2.0, HudKnowledgeVocab.BADGE_HEIGHT)
	var origin := Vector2((size.x - box.x) * 0.5, -HudKnowledgeVocab.BADGE_RISE)
	var style := StyleBoxFlat.new()
	style.bg_color = HudKnowledgeVocab.ink_new()
	style.set_corner_radius_all(HudKnowledgeVocab.BADGE_CORNER_RADIUS)
	draw_style_box(style, Rect2(origin, box))
	_draw_text(HudKnowledgeVocab.BADGE_NEW, HudKnowledgeVocab.BADGE_FONT_SIZE,
		origin + box * 0.5, HudStyle.GROUND, true)

## One string, centred on `anchor` (or hung from it as a baseline-left corner when `centred` is false).
func _draw_text(text: String, font_size: int, anchor: Vector2, ink: Color, centred: bool) -> void:
	var font := get_theme_default_font()
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var origin := anchor
	if centred:
		origin = anchor + Vector2(-text_size.x * 0.5,
			(font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5)
	draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, ink)
