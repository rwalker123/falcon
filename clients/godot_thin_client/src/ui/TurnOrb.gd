extends Control
class_name TurnOrb

## **The turn orb and what stands beside it**, drawing only: the painted ring of hearth stones with the
## turn and one word, the words for the need on show, and `‹ 1 of 6 ›`. It signals presses; what they do
## is `TurnController`'s.

signal pressed
signal line_pressed
signal stepped(direction: int)
signal step_pressed
## The number has re-formed: the turn in flight is over.
signal settled
## Time passed while a turn is in flight.
signal waited(delta: float)

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const RING_LIT := preload("res://assets/turn/ring_lit.png")
const RING_COLD := preload("res://assets/turn/ring_cold.png")

## The embers: bright to end the turn, cold while waiting, red for danger.
enum Glow { LIT, COLD, DANGER }
## How much of the corner it takes: the line and the arrows beside the disc, the disc under one line that
## reaches left as far as it needs, or the disc alone.
enum Form { FULL, COMPACT, BARE }
const DANGER_TINT := Color(1.0, 0.62, 0.52)

## A row that names no subject within its panel.
const PANEL_SUBJECT_NONE := 0

const ORB_SIZE := 136.0
## The painting's stones stop this share of the way in from its own edge.
const FACE_INSET := 22.0
const CLUSTER_WIDTH := 390.0
const LINE_ROOM := 60.0
## The room the corner takes over a panel: the ring overhangs it into the gap the panel's words leave, so a
## panel's row is as wide as it was.
const COMPACT_WIDTH := 120.0
const CLUSTER_HEIGHT := LINE_ROOM + ORB_SIZE
const EDGE_MARGIN := 10.0
const EDGE_MARGIN_RIGHT := 16.0
const PAGER_GAP := 6
const HEAD_SIZE := 20
const WORD_SIZE := 22
const HEAD_BASELINE := 62.0
const WORD_BASELINE := 90.0
const HOVER_WASH := Color(1.0, 0.92, 0.75, 0.10)

const RESOLVE_MAX_STEP_SEC := 0.05
const RESOLVE_SCATTER_SEC := 0.30
const RESOLVE_REFORM_SEC := 0.34
const RESOLVE_ORBIT_PERIOD := 1.6
const RESOLVE_ORBIT_RADIUS := 44.0
const RESOLVE_DIGIT_FONT_SIZE := 22
const GLYPH_OPTICAL_CENTRE_ASCENT_FRACTION := 0.35
const ANIM_NONE := 0
const ANIM_SCATTER := 1
const ANIM_ORBIT := 2
const ANIM_REFORM := 3

var _turn := 0
var _word := V.WORD_END
var _glow: Glow = Glow.LIT
var _arrows := true
var _form: Form = Form.FULL
var _small := false
var _count := 0
var _words := ""
var _brief := ""
## Where the panel beside a compact corner ends, in canvas px.
var _panel_edge := 0.0

var _line: LookStyle.LookLink = null
var _pager: HBoxContainer = null
var _previous: Button = null
var _next: Button = null
var _step: LookStyle.LookLink = null
var _orb_area: Control = null
var _face: Button = null
var _art: TextureRect = null
var _overlay: Control = null

var _resolving := false
var _resolve_from_turn := 0
var _resolve_answered := false
var _anim_phase := ANIM_NONE
var _anim_time := 0.0
var _orbit_phase := 0.0


func _ready() -> void:
	theme = LookStyle.theme()
	set_notify_transform(true)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_FILL
	var right := CLUSTER_WIDTH - EDGE_MARGIN_RIGHT
	_line = LookStyle.link("", func() -> void: line_pressed.emit(), LookStyle.NAME_SIZE)
	_line.name = "NeedLine"
	_line.focus_mode = Control.FOCUS_NONE
	_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_line.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_line.position = Vector2(0.0, EDGE_MARGIN)
	_line.clip_text = true
	add_child(_line)
	_orb_area = Control.new()
	_orb_area.name = "Orb"
	# A press on the painted ring, outside the face, stops here and never picks the hex under it.
	_orb_area.mouse_filter = Control.MOUSE_FILTER_STOP
	_orb_area.position = Vector2(right - ORB_SIZE, EDGE_MARGIN + LINE_ROOM)
	_orb_area.size = Vector2.ONE * ORB_SIZE
	add_child(_orb_area)
	_art = TextureRect.new()
	_art.name = "Ring"
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.size = _orb_area.size
	_orb_area.add_child(_art)
	_face = Button.new()
	_face.name = "Face"
	_face.focus_mode = Control.FOCUS_NONE
	for style in ["normal", "pressed", "disabled", "focus", "hover_pressed"]:
		_face.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	var wash := StyleBoxFlat.new()
	wash.bg_color = HOVER_WASH
	wash.set_corner_radius_all(int(ORB_SIZE))
	_face.add_theme_stylebox_override("hover", wash)
	_face.position = Vector2.ONE * FACE_INSET
	_face.size = Vector2.ONE * (ORB_SIZE - FACE_INSET * 2.0)
	_face.pressed.connect(func() -> void: pressed.emit())
	_orb_area.add_child(_face)
	_overlay = Control.new()
	_overlay.name = "Words"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.size = _orb_area.size
	_overlay.draw.connect(_on_overlay_draw)
	_orb_area.add_child(_overlay)
	_build_pager()
	_apply_width()
	set_process(false)
	show_need(_words, _brief, false, 0, 0)
	show_face(_word, _glow)


func _build_pager() -> void:
	_previous = LookStyle.link(LookStyle.PREV_GLYPH, func() -> void: stepped.emit(-1), LookStyle.SIDE_SIZE)
	_previous.name = "NeedPrev"
	_next = LookStyle.link(LookStyle.NEXT_GLYPH, func() -> void: stepped.emit(1), LookStyle.SIDE_SIZE)
	_next.name = "NeedNext"
	_step = LookStyle.link("", func() -> void: step_pressed.emit(), LookStyle.SIDE_SIZE)
	_step.name = "NeedStep"
	_pager = FormParts.line(PAGER_GAP)
	_pager.name = "NeedPager"
	_pager.mouse_filter = Control.MOUSE_FILTER_STOP
	for button: Button in [_previous, _step, _next]:
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(LookStyle.HIT_HEIGHT, LookStyle.HIT_HEIGHT)
		_pager.add_child(button)
	add_child(_pager)


## The arrows end where the orb starts, and take no more of the map than their own width: the gaps between
## them stop a press too.
func _place_pager() -> void:
	_pager.reset_size()
	if _flanked():
		_pager.position = Vector2(COMPACT_WIDTH - EDGE_MARGIN_RIGHT - _pager.size.x,
			EDGE_MARGIN + (LINE_ROOM - LookStyle.HIT_HEIGHT) * 0.5)
		return
	_pager.position = Vector2(CLUSTER_WIDTH - EDGE_MARGIN_RIGHT - ORB_SIZE - PAGER_GAP - _pager.size.x,
		EDGE_MARGIN + LINE_ROOM + ORB_SIZE * 0.5 - LookStyle.HIT_HEIGHT * 0.5)


## The small layout's corner over a panel: the arrows stand on the need's line, on either side of it.
func _flanked() -> bool:
	return _small and _form == Form.COMPACT and _arrows and _count > 0


func set_small(small: bool) -> void:
	if small == _small:
		return
	_small = small
	_place_line()
	_apply_pager()


## The one word a press does, and how the embers stand behind it.
func show_face(word: String, glow: Glow) -> void:
	_word = word
	_glow = glow
	if _art == null:
		return
	_art.texture = RING_COLD if glow == Glow.COLD else RING_LIT
	_art.modulate = DANGER_TINT if glow == Glow.DANGER else Color.WHITE
	_overlay.queue_redraw()


## The need on show: its words and where it stands among the open ones. Nothing is drawn for none, and
## nothing else moves.
func show_need(words: String, brief: String, danger: bool, index: int, count: int) -> void:
	_count = count
	_words = words
	_brief = brief
	if _line == null:
		return
	_line.tooltip_text = words
	var ink := LookStyle.DANGER if danger else LookStyle.INK
	for colour in ["font_color", "font_hover_color", "font_pressed_color"]:
		_line.add_theme_color_override(colour, ink)
	_step.text = V.STEP_FORMAT % [index + 1, count] if count > 0 else ""
	_place_line()
	_apply_pager()


func set_panel_edge(x: float) -> void:
	_panel_edge = x


## Over a bottom panel the corner keeps to about the disc, so the panel's words keep their room: the
## arrows are put away and the line stands over the orb. Under a stage screen the disc stands alone.
func set_form(form: Form) -> void:
	if form == _form:
		return
	_form = form
	_apply_width()
	_place_line()
	_apply_pager()


func _apply_width() -> void:
	if _line == null:
		return
	var width := CLUSTER_WIDTH if _form == Form.FULL else COMPACT_WIDTH
	var right := width - EDGE_MARGIN_RIGHT
	var lead := 0.0 if _form == Form.BARE else LINE_ROOM
	custom_minimum_size = Vector2(width, lead + ORB_SIZE + EDGE_MARGIN * 2.0)
	_orb_area.position = Vector2(right - ORB_SIZE, EDGE_MARGIN + lead)
	_place_line()


## The line ends where the orb does. Beside a panel it is one line: the sentence while it clears the panel,
## else its short words.
func _place_line() -> void:
	if _line == null or _pager == null:
		return
	var flanked := _flanked()
	if (_line.get_parent() == _pager) != flanked:
		_line.reparent(_pager if flanked else self, false)
		(_pager if flanked else self).move_child(_line, 1 if flanked else 0)
	_step.visible = not flanked
	var compact := _form == Form.COMPACT
	var right := (CLUSTER_WIDTH if _form == Form.FULL else COMPACT_WIDTH) - EDGE_MARGIN_RIGHT
	_line.autowrap_mode = TextServer.AUTOWRAP_OFF if compact else TextServer.AUTOWRAP_WORD_SMART
	_line.clip_text = not compact
	var wide := right
	_line.text = _words
	if flanked:
		_line.text = _brief
		_line.visible = _words != ""
		_place_pager()
		return
	if compact:
		wide = _line_width(_words)
		if wide > ORB_SIZE and global_position.x + right - wide < _panel_edge:
			_line.text = _brief
			wide = _line_width(_brief)
		wide = maxf(wide, ORB_SIZE)
	_line.position = Vector2(right - wide, EDGE_MARGIN)
	_line.size = Vector2(wide, LINE_ROOM)
	_line.visible = _words != "" and _form != Form.BARE
	_place_pager()


func _line_width(words: String) -> float:
	var font := _line.get_theme_font("font")
	return ceilf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x)


## The corner has been laid out where it now stands.
func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_place_line()


## An ultrawide screen stands the arrows in the bottom panel instead.
func set_arrows_shown(shown: bool) -> void:
	_arrows = shown
	_place_line()
	_apply_pager()


func _apply_pager() -> void:
	if _pager != null:
		_pager.visible = _arrows and _count > 0 and (_form == Form.FULL or _flanked())


func set_turn(turn: int) -> void:
	_turn = turn
	if _resolving and turn != _resolve_from_turn and _anim_phase != ANIM_REFORM:
		if _anim_phase == ANIM_SCATTER:
			_resolve_answered = true
		else:
			_begin_reform()
	if _overlay != null:
		_overlay.queue_redraw()


func turn_number() -> int:
	return _turn


func word() -> String:
	return _word


func glow() -> Glow:
	return _glow


## The orb disc's rect in canvas coordinates.
func orb_rect() -> Rect2:
	return _orb_area.get_global_rect() if _orb_area != null else get_global_rect()


func face_button() -> Button:
	return _face


func line_button() -> Button:
	return _line


func is_resolving() -> bool:
	return _resolving


## An advance has gone out: the number scatters until the next turn arrives.
func begin_resolving() -> void:
	_resolving = true
	_resolve_from_turn = _turn
	_resolve_answered = false
	_anim_phase = ANIM_SCATTER
	_anim_time = 0.0
	_orbit_phase = 0.0
	set_process(true)
	_overlay.queue_redraw()


## Nothing is on its way after all: the number stands still at once and presses are taken.
func drop_resolving() -> void:
	if not _resolving:
		return
	_resolving = false
	_resolve_answered = false
	_anim_phase = ANIM_NONE
	_anim_time = 0.0
	set_process(false)
	_overlay.queue_redraw()


## No answer came: the number flies back as it was.
func give_up_resolving() -> void:
	if _resolving and _anim_phase != ANIM_REFORM:
		_begin_reform()


func _process(delta: float) -> void:
	waited.emit(delta)
	advance_animation(delta)


func _begin_reform() -> void:
	_anim_phase = ANIM_REFORM
	_anim_time = 0.0


## The animation's clocks and phases, public so a harness with frozen time can step it.
func advance_animation(delta: float) -> void:
	if _anim_phase == ANIM_NONE:
		return
	var step := minf(delta, RESOLVE_MAX_STEP_SEC)
	_orbit_phase = fposmod(_orbit_phase + step * TAU / RESOLVE_ORBIT_PERIOD, TAU)
	_anim_time += step
	if _anim_phase == ANIM_SCATTER and _anim_time >= RESOLVE_SCATTER_SEC:
		var overshoot := _anim_time - RESOLVE_SCATTER_SEC
		if _resolve_answered:
			_begin_reform()
		else:
			_anim_phase = ANIM_ORBIT
		_anim_time = overshoot
	elif _anim_phase == ANIM_REFORM and _anim_time >= RESOLVE_REFORM_SEC:
		_anim_phase = ANIM_NONE
		_anim_time = 0.0
		_resolving = false
		_resolve_answered = false
		set_process(false)
		_overlay.queue_redraw()
		settled.emit()
		return
	_overlay.queue_redraw()


func _on_overlay_draw() -> void:
	var head := LookStyle.heading_font()
	var words := LookStyle.text_font()
	var number := str(_turn) if _anim_phase == ANIM_NONE or _anim_phase == ANIM_REFORM else str(_resolve_from_turn)
	var lead := V.TURN_LEAD
	var lead_width := head.get_string_size(lead, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HEAD_SIZE).x
	var number_width := head.get_string_size(number, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HEAD_SIZE).x
	var x := (ORB_SIZE - lead_width - number_width) * 0.5
	_overlay.draw_string(head, Vector2(x, HEAD_BASELINE), lead, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HEAD_SIZE,
		LookStyle.QUIET)
	_draw_number(head, number, Vector2(x + lead_width, HEAD_BASELINE))
	var wide := words.get_string_size(_word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, WORD_SIZE).x
	var at := Vector2((ORB_SIZE - wide) * 0.5, WORD_BASELINE)
	_overlay.draw_string_outline(words, at, _word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, WORD_SIZE, 1, LookStyle.INK)
	_overlay.draw_string(words, at, _word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, WORD_SIZE, LookStyle.INK)


## The number at rest, or each of its figures on the way to and from the ring.
func _draw_number(font: Font, number: String, rest: Vector2) -> void:
	var k := 0.0
	match _anim_phase:
		ANIM_SCATTER:
			var left := 1.0 - clampf(_anim_time / RESOLVE_SCATTER_SEC, 0.0, 1.0)
			k = 1.0 - left * left * left
		ANIM_ORBIT:
			k = 1.0
		ANIM_REFORM:
			k = 1.0 - smoothstep(0.0, 1.0, clampf(_anim_time / RESOLVE_REFORM_SEC, 0.0, 1.0))
	var center := Vector2.ONE * ORB_SIZE * 0.5
	var from := rest
	for i in number.length():
		var code := number.unicode_at(i)
		var size_px := roundi(lerpf(HEAD_SIZE, RESOLVE_DIGIT_FONT_SIZE, k))
		var angle := _orbit_phase + i * TAU / number.length()
		var slot := center + RESOLVE_ORBIT_RADIUS * Vector2(cos(angle), sin(angle))
		var ring := slot - Vector2(font.get_char_size(code, size_px).x * 0.5,
			-font.get_ascent(size_px) * GLYPH_OPTICAL_CENTRE_ASCENT_FRACTION)
		_overlay.draw_char(font, from.lerp(ring, k), number.substr(i, 1), size_px, LookStyle.INK)
		from.x += font.get_char_size(code, HEAD_SIZE).x
