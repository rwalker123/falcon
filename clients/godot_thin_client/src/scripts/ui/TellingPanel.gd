class_name TellingPanel
extends Control

## The Telling: the story written by hand on a hide, a cave wall or a scroll that floats at the top
## right of the free room (`.claude/rules/client/telling-panel.md`).
##
## This node holds the entries, the telling being written, and the open / rolled-up state. One leaf is
## `TellingInk`'s, the painted surface is `TellingSurface`'s, every constant is `HudTellingVocab`'s.
## The node itself takes no mouse; only the picture, its two arrows and the small roll do.

const HudStyle := preload("res://src/scripts/ui/HudStyle.gd")
const Vocab := preload("res://src/scripts/ui/hud/hud_telling_vocab.gd")

# ---- the kinds this panel OWNS ---------------------------------------------
const KIND_NARRATIVE_BEAT := "narrative_beat"
const KIND_NARRATIVE_FORK := "narrative_fork"

## The single definition of the dock/telling split. `EventDockPanel` asks this rather than keeping
## its own list, so a kind can never land in both surfaces or in neither.
static func handles_kind(kind: String) -> bool:
	return kind == KIND_NARRATIVE_BEAT or kind == KIND_NARRATIVE_FORK

## The voice should read these lines / stop. `HudLayer` relays both to the narrator.
signal page_shown(lines: PackedStringArray)
signal narration_stopped

## Retention. The server's own `commandEvents` ring is 32, so a backfill is partial by nature.
const ENTRY_LIMIT := 40
## Older than any telling.
const NO_TICK := -1000000
const OPENING_TICK := 0
## How the sim marks a passing remark (hunger, growth, a gathering) in an event's `detail`.
const AMBIENT_TOKEN := "tier=ambient"

# ---- the maturing voice's accents (`NarrativeForkPanel` wears them too) ----------------------------
const MEDIUM_ORAL := Vocab.MEDIUM_ORAL
## **BUILT IN `apply_palette`, NOT HERE** — the accents are themed `HudStyle` colours, which are
## `static var`s: a `const` table is a parse error against one, and a static-var initializer would
## freeze at whatever palette was loaded before the theme was installed.
static var MEDIUM_ACCENTS := {}

## Called by `HudPalette.apply()` after `HudStyle.apply_palette`.
static func apply_palette() -> void:
	MEDIUM_ACCENTS = {
		Vocab.MEDIUM_ORAL: HudStyle.WARN,
		Vocab.MEDIUM_PAINTED: HudStyle.VOICE_PIGMENT,
		Vocab.MEDIUM_WRITTEN: HudStyle.VOICE_INK,
	}

static func accent_for(medium_id: String) -> Color:
	return MEDIUM_ACCENTS.get(medium_id, MEDIUM_ACCENTS[MEDIUM_ORAL])

## SHUT: rolled up (or nothing told). OPENING: unrolling before the first stroke. WRITING: a line is
## being written or still being read. HOLDING / FADING: between two leaves. RESTING: the telling is
## done and will roll up. SHOWN: reopened or turned to by hand; stays until clicked. WAITING: a new
## telling whose writing a card covers (`bind_cover`); the small roll shows and nothing is told yet.
enum State {SHUT, OPENING, WRITING, HOLDING, FADING, RESTING, SHOWN, WAITING}

var _entries: Array = []  # {tick, text, signature}, in ingest order
var _signatures: Dictionary = {}
## False until the first batch after construction or a world reset: that batch is history.
var _primed := false
var _medium_id: String = MEDIUM_ORAL
## The tick of the newest telling, and of the oldest leaf in it: ticks that arrive while a telling
## waits join it rather than replacing it.
var _tick := NO_TICK
var _first_tick := NO_TICK
## The entry on the leaf.
var _current: Dictionary = {}
var _state: State = State.SHUT
var _waited := 0.0
var _rest_left := 0.0

## `func(text) -> Dictionary`, the narrator's `line_progress`.
var _voice_progress: Callable
## `func(rect) -> bool`: whether something is drawn over `rect` that a new telling waits for.
var _covers: Callable
var _stand: Callable = Callable()
var _release_queued := false
## The roll was clicked while waiting: this telling starts whatever covers it.
var _asked := false
var _room: Control = null
var _card_region: Control = null
var _card_stack: Control = null
var _strip: Control = null

var _picture: TellingSurface = null
var _ink: TellingInk = null
var _roll: TellingSurface = null
var _prev: Button = null
var _next: Button = null
var _timer: Timer = null
var _tween: Tween = null


func _init() -> void:
	name = "TellingPanel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picture = _new_surface("TellingPicture")
	_picture.gui_input.connect(_on_picture_input)
	_ink = TellingInk.new()
	_ink.name = "TellingInk"
	_picture.add_child(_ink)
	_prev = _new_arrow("TellingPrev", Vocab.ARROW_PREV_GLYPH, -1)
	_next = _new_arrow("TellingNext", Vocab.ARROW_NEXT_GLYPH, 1)
	_roll = _new_surface("TellingRoll")
	_roll.tooltip_text = Vocab.ROLL_TOOLTIP
	_roll.gui_input.connect(_on_roll_input)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_on_timer)
	add_child(_timer)
	set_process(false)


func _new_surface(node_name: String) -> TellingSurface:
	var surface := TellingSurface.new()
	surface.name = node_name
	surface.mouse_filter = Control.MOUSE_FILTER_STOP
	surface.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	surface.visible = false
	add_child(surface)
	return surface


func _new_arrow(node_name: String, glyph: String, step: int) -> Button:
	var arrow := Button.new()
	arrow.name = node_name
	arrow.text = glyph
	arrow.focus_mode = Control.FOCUS_NONE
	arrow.visible = false
	arrow.add_theme_font_override("font", Vocab.FALLBACK_FONT)
	for style in ["normal", "hover", "pressed", "focus", "disabled"]:
		arrow.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	arrow.pressed.connect(_turn.bind(step))
	_picture.add_child(arrow)
	return arrow


func _ready() -> void:
	# Again here: the engine switches processing on at ready for a script with `_process`.
	set_process(false)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_viewport().size_changed.connect(_queue_place)
	_apply_surface()


# ---- wiring ------------------------------------------------------------------

## The room the surface floats in, and what it keeps clear of: the right dock's region and card stack,
## and the stage's strip across the top.
func bind_room(room: Control, card_region: Control, card_stack: Container, strip: Control) -> void:
	_room = room
	_card_region = card_region
	_card_stack = card_stack
	_strip = strip
	strip.item_rect_changed.connect(_queue_place)
	strip.visibility_changed.connect(_queue_place)
	room.item_rect_changed.connect(_queue_place)
	card_region.visibility_changed.connect(_queue_place)
	card_stack.sort_children.connect(_queue_place)
	_queue_place()


## `stand` answers `{small, top, corner}`: whether the layout is the small one, its room's top, and the turn
## corner's rect, which the open surface keeps left of.
func bind_stand(stand: Callable) -> void:
	_stand = stand


func bind_voice(progress: Callable) -> void:
	_voice_progress = progress


func bind_cover(covers: Callable) -> void:
	_covers = covers


## What covers the writing may have moved or gone. A waiting telling is released after this frame's
## work, so a snapshot that closes the card and brings a newer tick has joined it first.
func recheck_cover() -> void:
	if _state != State.WAITING or _release_queued:
		return
	_release_queued = true
	_release.call_deferred()


# ---- public API --------------------------------------------------------------

## Merge a batch of server command-event dicts (`{tick, kind, label, detail}`), keeping the narrative
## kinds and de-duplicating by signature. A full snapshot carries the server's whole ring, so this is
## also the backfill path; the panel is reset only at a WORLD boundary (`reset`). `turn` is the turn
## of the snapshot the batch came on.
##
## The first batch after construction or a reset is history, and only shows the small roll. The one
## exception is a game still on its opening turn whose newest telling is the opening: that one is
## new, and starts from its first line.
func ingest_events(events_variant: Variant, turn: int) -> void:
	if not (events_variant is Array):
		return
	var backfill := not _primed
	_primed = true
	var added: Array = []
	var newest := NO_TICK
	for entry_variant in (events_variant as Array):
		if not (entry_variant is Dictionary):
			continue
		var event: Dictionary = entry_variant
		var kind := String(event.get("kind", "")).strip_edges()
		var line := String(event.get("label", "")).strip_edges()
		if not handles_kind(kind) or line.is_empty():
			continue
		var tick := int(event.get("tick", -1))
		var detail := String(event.get("detail", "")).strip_edges()
		# A passing remark repeats in the same words: told once a session (a reload recalls only 20 turns).
		var signature := line if detail.split(" ").has(AMBIENT_TOKEN) \
			else "%d|%s|%s|%s" % [tick, kind, line, detail]
		if _signatures.has(signature):
			continue
		_signatures[signature] = true
		var entry := {"tick": tick, "text": line, "signature": signature}
		_entries.append(entry)
		added.append(entry)
		newest = maxi(newest, tick)
	if added.is_empty():
		return
	while _entries.size() > ENTRY_LIMIT:
		_entries.pop_front()
	var replaces := newest > _tick
	_tick = maxi(_tick, newest)
	if replaces and _state != State.WAITING:
		_first_tick = _tick
	var joining := added.filter(func(entry: Dictionary) -> bool: return entry["tick"] == _tick)
	var opening := turn <= OPENING_TICK + 1 and _tick == OPENING_TICK
	if (backfill and not opening) or joining.is_empty():
		_refresh()
		return
	if _state == State.WAITING:
		# Nothing is lost: what waits is told first, and this follows as further leaves.
		_refresh()
	elif replaces or _state == State.SHUT or _state == State.SHOWN:
		# The newest telling wins; a rolled-up or hand-turned one opens on what just joined.
		_start_telling(joining.front())
	elif _state == State.RESTING:
		_timer.stop()
		_hold()
	# Otherwise it is being written, and the new line is simply the next leaf.


func reset() -> void:
	_entries.clear()
	_signatures.clear()
	_primed = false
	_tick = NO_TICK
	_first_tick = NO_TICK
	_current = {}
	_state = State.SHUT
	_asked = false
	_stop_motion()
	_ink.clear()
	_picture.visible = false
	_roll.visible = false
	narration_stopped.emit()


func set_voice_medium(medium_id: String) -> void:
	var resolved := medium_id.strip_edges()
	if not Vocab.MEDIA.has(resolved):
		resolved = MEDIUM_ORAL
	if resolved == _medium_id:
		return
	_medium_id = resolved
	var done := _ink.written()
	var leaf := _ink.text()
	_apply_surface()
	if not leaf.is_empty():
		_ink.set_leaf(leaf, Vocab.row(_medium_id))
		_ink.write_to(done)
	_refresh()
	# Each medium's writing box is its own.
	recheck_cover()


# ---- the telling ---------------------------------------------------------------

func _telling() -> Array:
	return _entries.filter(func(entry: Dictionary) -> bool:
		return entry["tick"] >= _first_tick and entry["tick"] <= _tick)


## The leaves the arrows walk.
func _book() -> Array:
	return _entries if Vocab.row(_medium_id)[Vocab.KEY_READS_ALL] else _telling()


func _next_leaf() -> Dictionary:
	var telling := _telling()
	var at := telling.find(_current)
	if at < 0 or at + 1 >= telling.size():
		return {}
	return telling[at + 1]


func _start_telling(entry: Dictionary) -> void:
	var was_open := is_open()
	_stop_motion()
	narration_stopped.emit()
	_current = entry
	_ink.clear()
	_asked = false
	if _is_covered():
		_wait()
	else:
		_open_telling(was_open)


func _open_telling(was_open: bool) -> void:
	_state = State.OPENING
	if was_open:
		_apply_open(_open_seconds())
	else:
		_open_motion()
	_timer.start(Vocab.REOPENED_PAUSE_SECONDS if was_open else Vocab.OPENING_PAUSE_SECONDS)
	_refresh()


func _wait() -> void:
	_stop_motion()
	_state = State.WAITING
	_refresh()


func _release() -> void:
	_release_queued = false
	if _state != State.WAITING or _is_covered():
		return
	if not _telling().has(_current):
		_current = _telling().front()
	_open_telling(false)


## Whether something is drawn over where the current medium writes on the picture.
func _is_covered() -> bool:
	if _asked or not _covers.is_valid():
		return false
	_lay_out()
	return _covers.call(_writing_rect())


## Where the current medium writes on the open picture.
func _writing_rect() -> Rect2:
	var box: Rect2 = Vocab.row(_medium_id)[Vocab.KEY_BOX]
	return Rect2(global_position + _picture.position + box.position * _picture.size, box.size * _picture.size)


func _begin_leaf() -> void:
	_state = State.WRITING
	_waited = 0.0
	_set_leaf()
	page_shown.emit(PackedStringArray([_current["text"]]))
	set_process(true)
	_refresh()


func _set_leaf() -> void:
	_ink.set_leaf(_current["text"], Vocab.row(_medium_id))


func _hold() -> void:
	_state = State.HOLDING
	set_process(false)
	_timer.start(Vocab.LEAF_HOLD_SECONDS)
	_refresh()


func _fade() -> void:
	_state = State.FADING
	_tween = create_tween()
	_tween.tween_method(_ink.set_fade, 1.0, 0.0, Vocab.FADE_SECONDS)
	_tween.tween_callback(_after_fade)


func _after_fade() -> void:
	var leaf := _next_leaf()
	if leaf.is_empty():
		_ink.set_fade(1.0)
		_rest()
		return
	_current = leaf
	_begin_leaf()


func _rest() -> void:
	_state = State.RESTING
	set_process(false)
	_rest_left = Vocab.REST_SECONDS
	_timer.start(Vocab.REST_TICK_SECONDS)
	_refresh()


func _on_timer() -> void:
	match _state:
		State.OPENING:
			# Nothing is written or spoken yet, so a card opened during the pause still holds it.
			if _is_covered():
				_wait()
			else:
				_begin_leaf()
		State.HOLDING:
			_fade()
		State.RESTING:
			if _picture.get_global_rect().has_point(get_global_mouse_position()):
				_rest_left = Vocab.REST_SECONDS
			else:
				_rest_left -= Vocab.REST_TICK_SECONDS
			if _rest_left > 0.0:
				_timer.start(Vocab.REST_TICK_SECONDS)
			else:
				_roll_up()


# ---- pacing ------------------------------------------------------------------

func _process(delta: float) -> void:
	_step(delta)


## One frame of writing: follow the voice, or go at the silent pace where there is none.
func _step(delta: float) -> void:
	if _state != State.WRITING:
		set_process(false)
		return
	var progress := _progress_of(_current["text"])
	var voice: String = progress[HudNarratorVocab.STATE_KEY]
	var position := _ink.written()
	match voice:
		HudNarratorVocab.LINE_SPEAKING:
			position = maxf(position, progress[HudNarratorVocab.POSITION_KEY])
		HudNarratorVocab.LINE_DONE:
			position = _ink.length()
		HudNarratorVocab.LINE_WAITING:
			if _waited < Vocab.VOICE_WAIT_SECONDS:
				_waited += delta
			else:
				position = silent_advance(_ink.text(), position, delta)
		_:
			position = silent_advance(_ink.text(), position, delta)
	_ink.write_to(position)
	if _ink.is_complete() and (voice == HudNarratorVocab.LINE_OFF or voice == HudNarratorVocab.LINE_DONE):
		if _next_leaf().is_empty():
			_rest()
		else:
			_hold()


func _progress_of(text: String) -> Dictionary:
	if not _voice_progress.is_valid():
		return {HudNarratorVocab.STATE_KEY: HudNarratorVocab.LINE_OFF}
	return _voice_progress.call(text)


## The character position `delta` seconds further on from `position` at the silent pace, where a
## mark takes as long as several characters.
static func silent_advance(text: String, position: float, delta: float) -> float:
	var at := position
	var budget := delta * Vocab.CHARS_PER_SECOND
	while budget > 0.0 and at < text.length():
		var index := int(at)
		var mark := text[index]
		var weight := 1.0
		if Vocab.STOP_MARKS.contains(mark):
			weight = Vocab.STOP_WEIGHT
		elif Vocab.COMMA_MARKS.contains(mark):
			weight = Vocab.COMMA_WEIGHT
		var left := (index + 1.0 - at) * weight
		if budget < left:
			return at + budget / weight
		budget -= left
		at = index + 1.0
	return at


# ---- the player ---------------------------------------------------------------

func _on_picture_input(event: InputEvent) -> void:
	if not _is_left_press(event) or not is_open():
		return
	_picture.accept_event()
	if _state == State.WRITING and not _ink.is_complete():
		_ink.finish()
		return
	_roll_up()
	narration_stopped.emit()


func _on_roll_input(event: InputEvent) -> void:
	if not _is_left_press(event) or is_open():
		return
	_roll.accept_event()
	if _state == State.WAITING:
		_asked = true
		_open_telling(false)
		_refresh()
		return
	var telling := _telling()
	if telling.is_empty():
		return
	_stop_motion()
	_current = telling.back()
	_state = State.SHOWN
	_set_leaf()
	_ink.finish()
	_open_motion()
	_refresh()


static func _is_left_press(event: InputEvent) -> bool:
	return event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
		and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT


## Turn to the leaf `step` away: shown fully written, and read aloud.
func _turn(step: int) -> void:
	var book := _book()
	var at := book.find(_current)
	if at < 0 or at + step < 0 or at + step >= book.size():
		return
	_stop_motion()
	_current = book[at + step]
	_state = State.SHOWN
	_set_leaf()
	_ink.finish()
	_apply_open(_open_seconds())
	_refresh()
	page_shown.emit(PackedStringArray([_current["text"]]))


func _roll_up() -> void:
	_stop_motion()
	_state = State.SHUT
	_refresh()
	_apply_shut(0.0)
	_roll.visible = true
	_tween = create_tween()
	_tween.tween_method(_apply_shut, 0.0, _shut_seconds(), _shut_seconds())
	_tween.tween_callback(_after_shut)


func _after_shut() -> void:
	_picture.visible = false
	_ink.idle()


# ---- look --------------------------------------------------------------------

func _apply_surface() -> void:
	var row := Vocab.row(_medium_id)
	_picture.set_surface(row[Vocab.KEY_SURFACE], row[Vocab.KEY_ROLLS_SHUT])
	_roll.set_surface(row[Vocab.KEY_SMALL], false)
	var ink: Color = row[Vocab.KEY_INK]
	for arrow: Button in [_prev, _next]:
		arrow.add_theme_color_override("font_color", ink)
		for state in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			arrow.add_theme_color_override(state, Color(ink, Vocab.ARROW_HOVER_ALPHA))


## Arrows and the small roll, for the state the panel is in.
func _refresh() -> void:
	var readable := _state == State.RESTING or _state == State.SHOWN
	var book := _book()
	var at := book.find(_current)
	_prev.visible = readable and at > 0
	_next.visible = readable and at >= 0 and at + 1 < book.size()
	if not is_open() and (_tween == null or not _tween.is_running()):
		_picture.visible = false
		_roll.visible = not _entries.is_empty()
		_roll.modulate.a = 1.0
		_roll.scale = Vector2.ONE
		_ink.idle()


## Stop whatever is timed: the pauses, the writing, and any motion.
func _stop_motion() -> void:
	_timer.stop()
	set_process(false)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	_ink.set_fade(1.0)


func _open_motion() -> void:
	_picture.visible = true
	_apply_open(0.0)
	_tween = create_tween()
	_tween.tween_method(_apply_open, 0.0, _open_seconds(), _open_seconds())


static func _ending(timing: Array) -> float:
	return float(timing[0]) + float(timing[1])


## 0 to 1 through one `[delay, duration]` entry at `time`.
static func _phase(time: float, timing: Array, easing: Tween.EaseType, trans := Tween.TRANS_CUBIC) -> float:
	var through := clampf(time - float(timing[0]), 0.0, float(timing[1]))
	return Tween.interpolate_value(0.0, 1.0, through, float(timing[1]), trans, easing)


static func _linear(time: float, timing: Array) -> float:
	return _phase(time, timing, Tween.EASE_IN, Tween.TRANS_LINEAR)


func _open_seconds() -> float:
	return maxf(_ending(Vocab.OPEN_INK), _ending(Vocab.OPEN_SHEET))


func _apply_open(time: float) -> void:
	_picture.visible = true
	var grown := _phase(time, Vocab.OPEN_GROW, Tween.EASE_OUT)
	_picture.scale = Vector2.ONE * lerpf(Vocab.SHUT_SCALE, 1.0, grown)
	_picture.rotation_degrees = lerpf(Vocab.SHUT_ANGLE_DEGREES, 0.0, grown)
	_picture.modulate.a = _linear(time, Vocab.OPEN_APPEAR)
	_picture.set_sheet(_phase(time, Vocab.OPEN_SHEET, Tween.EASE_OUT)
		if Vocab.row(_medium_id)[Vocab.KEY_ROLLS_SHUT] else 1.0)
	_set_writing_alpha(_linear(time, Vocab.OPEN_INK))
	var gone := _linear(time, Vocab.OPEN_ROLL_GONE)
	_roll.visible = gone < 1.0
	_roll.modulate.a = 1.0 - gone
	_roll.scale = Vector2.ONE * lerpf(1.0, Vocab.ROLL_SHUT_SCALE, gone)


func _shut_seconds() -> float:
	var rolls: bool = Vocab.row(_medium_id)[Vocab.KEY_ROLLS_SHUT]
	var gone: Array = Vocab.SHUT_GONE_ROLLED if rolls else Vocab.SHUT_GONE
	return float(gone[0]) + Vocab.ROLL_GROW_SECONDS


func _apply_shut(time: float) -> void:
	var rolls: bool = Vocab.row(_medium_id)[Vocab.KEY_ROLLS_SHUT]
	var shrink: Array = Vocab.SHUT_SHRINK_ROLLED if rolls else Vocab.SHUT_SHRINK
	var gone: Array = Vocab.SHUT_GONE_ROLLED if rolls else Vocab.SHUT_GONE
	_picture.visible = true
	_set_writing_alpha(1.0 - _linear(time, Vocab.SHUT_INK))
	_picture.set_sheet(1.0 - _phase(time, Vocab.SHUT_SHEET, Tween.EASE_IN) if rolls else 1.0)
	var shrunk := _phase(time, shrink, Tween.EASE_IN)
	_picture.scale = Vector2.ONE * lerpf(1.0, Vocab.SHUT_SCALE, shrunk)
	_picture.rotation_degrees = lerpf(0.0, Vocab.SHUT_ANGLE_DEGREES, shrunk)
	_picture.modulate.a = 1.0 - _linear(time, gone)
	var arrived := _linear(time, [gone[0], Vocab.ROLL_GROW_SECONDS])
	_roll.modulate.a = arrived
	_roll.scale = Vector2.ONE * lerpf(Vocab.ROLL_SHUT_SCALE, 1.0, arrived)


func _set_writing_alpha(alpha: float) -> void:
	_ink.modulate.a = alpha
	_prev.modulate.a = alpha
	_next.modulate.a = alpha


# ---- place -------------------------------------------------------------------

func _queue_place() -> void:
	place.call_deferred()


func place() -> void:
	_lay_out()
	recheck_cover()


## Top right of the room, left of any card showing in the right dock and below the stage's strip, scaled
## to the room and never past `FULL_SCALE`. The strip only moves it: its size does not change when a question arrives.
func _lay_out() -> void:
	if _room == null or not is_inside_tree():
		return
	var room := _room.get_global_rect()
	if room.size.x <= 0.0 or room.size.y <= 0.0:
		return
	var right := room.end.x
	if _card_region != null and _card_region.is_visible_in_tree():
		for child in _card_stack.get_children():
			var card := child as Control
			if card != null and card.visible:
				right = minf(right, card.get_global_rect().position.x)
	var top := room.position.y
	var stand: Dictionary = _stand.call() if _stand.is_valid() else {}
	if stand.get("small", false):
		top = stand["top"]
	if _strip != null and _strip.is_visible_in_tree():
		top = maxf(top, _strip.get_global_rect().end.y)
	var frame := Vocab.FRAME_SIZE
	var factor := minf(Vocab.FULL_SCALE, minf(room.size.x * Vocab.ROOM_WIDTH_SHARE / frame.x,
		room.size.y * Vocab.ROOM_HEIGHT_SHARE / frame.y))
	_picture.size = (frame * factor).round()
	_picture.position = Vector2(right - Vocab.MARGIN - _picture.size.x, top + Vocab.MARGIN).round()
	var corner: Rect2 = stand.get("corner", Rect2())
	if corner.has_area() and corner.intersects(Rect2(_picture.position, _picture.size)):
		_picture.position.x = roundf(corner.position.x - Vocab.MARGIN - _picture.size.x)
	var roll_side := roundf(maxf(Vocab.ROLL_MIN_SIZE, Vocab.ROLL_SIZE * factor))
	_roll.size = Vector2(roll_side, roll_side)
	_roll.position = Vector2(right - Vocab.MARGIN - roll_side, top + Vocab.MARGIN).round()
	_roll.pivot_offset = _roll.size / 2.0
	# The picture shrinks into the small roll.
	_picture.pivot_offset = _roll.position + _roll.pivot_offset - _picture.position
	_ink.size = _picture.size
	_ink.set_pixel_size(Vector2i((_picture.size * get_viewport().get_final_transform().get_scale()).round()))
	_place_arrow(_prev, Vocab.ARROW_PREV_RECT, factor)
	_place_arrow(_next, Vocab.ARROW_NEXT_RECT, factor)
	_picture.queue_redraw()


func _place_arrow(arrow: Button, fraction: Rect2, factor: float) -> void:
	arrow.add_theme_font_size_override("font_size", roundi(Vocab.ARROW_FONT_SIZE * factor))
	arrow.position = (fraction.position * _picture.size).round()
	arrow.size = (fraction.size * _picture.size).round()


# ---- ui_preview hooks (dev harness only) -----------------------------------
# The harness renders single frames with the clock frozen, so it parks the writing and the motion at a
# chosen point and steps the pacing by hand. Nothing in the live client calls these.

## Open with the writing parked at `position` characters on the leaf `leaf` of the book (the current
## one by default). At or past the end the leaf reads as shown, with its arrows.
func debug_park(position: float, leaf: int = -1) -> void:
	var book := _book()
	if leaf >= 0 and leaf < book.size():
		_current = book[leaf]
	elif _current.is_empty() or not book.has(_current):
		if book.is_empty():
			return
		_current = book.back()
	_stop_motion()
	_set_leaf()
	_ink.write_to(position)
	_state = State.SHOWN if _ink.is_complete() else State.WRITING
	_apply_open(_open_seconds())
	_refresh()


## Hold the rolling-up motion `time` seconds in.
func debug_shut_at(time: float) -> void:
	_stop_motion()
	_state = State.SHUT
	_refresh()
	_apply_shut(time)


func debug_roll_up() -> void:
	_roll_up()


func debug_turn(step: int) -> void:
	_turn(step)


## Fire whatever pause is running.
func debug_timeout() -> void:
	_timer.stop()
	_on_timer()


func debug_step(delta: float) -> void:
	_step(delta)


func debug_state() -> State:
	return _state


func is_open() -> bool:
	return _state != State.SHUT and _state != State.WAITING


func debug_tick() -> int:
	return _tick


func debug_entries() -> Array:
	return _entries.map(func(entry: Dictionary) -> String: return entry["text"])


func debug_leaf_text() -> String:
	return String(_current.get("text", ""))


func debug_leaf_index() -> int:
	return _book().find(_current)


func debug_written() -> float:
	return _ink.written()


func debug_is_idle() -> bool:
	return not is_processing() and _ink.is_idle()


## The picture while open, the small roll while shut; empty when nothing shows.
func surface_rect() -> Rect2:
	if _picture.visible and is_open():
		return Rect2(_picture.position, _picture.size)
	return Rect2(_roll.position, _roll.size) if _roll.visible else Rect2()


func debug_writing_rect() -> Rect2:
	return _writing_rect()


## Where the picture lies when open, whether or not it shows.
func debug_picture_rect() -> Rect2:
	return Rect2(global_position + _picture.position, _picture.size)


func debug_picture() -> Control:
	return _picture


func debug_roll() -> Control:
	return _roll


func debug_arrows() -> Array:
	return [_prev, _next]


func debug_ink() -> TellingInk:
	return _ink
