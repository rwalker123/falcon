class_name LandPanel
extends Control

## **The bottom panel over the map**: the painting under its fades, the heading line with the names on the
## hex, the verbs and `✕`, and the columns. It draws what `LandPanelModel` says and reports presses; it
## decides nothing. Nodes are patched in place, so a snapshot under the pointer does not flash and a press
## in progress is kept. Only the part from the heading line down takes the mouse.

signal action_requested(action: Dictionary, source: Control)
signal closed
## The map's work groups for the band it has selected (`MapView.work_groups_changed`).
signal work_groups_given(data: Dictionary)
## A work group looked at (`""` for none) and one pinned by a press, which the map draws.
signal work_kind_looked(kind_id: String)
signal work_kind_pinned(kind_id: String)

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const HudJobVocabRef = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const ACTION_META := &"land_action"
const FADE_SHADER := """
shader_type canvas_item;
#include "res://assets/overlay/glass_fade.gdshaderinc"
uniform vec2 local_offset = vec2(0.0);
varying vec2 local;
void vertex() {
	local = VERTEX + local_offset;
}
void fragment() {
	COLOR.a *= edge_fade(local) * pane_alpha;
}
"""
const BAND_SHADER := """
shader_type canvas_item;
#include "res://assets/overlay/glass_fade.gdshaderinc"
varying vec2 local;
void vertex() {
	local = VERTEX;
}
void fragment() {
	COLOR = vec4(tint, edge_fade(local));
}
"""

## Harnesses turn the painting's cross-fade off.
static var cross_fade := true
## The `kind` of the heading name that stands for the ground.
const NAME_KIND_LAND := "land"

var _text_left := 0.0
var _text_width := 0.0
var _model: Dictionary = {}

var _art: Control = null
var _paintings: Array[TextureRect] = []
var _painting_path := ""
var _band: ColorRect = null
var _blocker: Control = null
## Holds the words at the panel's own coordinates, inside `_blocker`.
var _content: Control = null
var _heading_row: Control = null
var _go: Button = null
var _verb_row: HBoxContainer = null
var _close: Button = null
var _columns: Array[Column] = []
var _things: ThingsRow = null
var _job: JobRow = null
## A row never shown, which measures a job's parts.
var _gauge: JobRow = null
## The hex row's picture height and widths, as this selection has held them.
var _slots := HeldSlots.new()
var _band_row: BandRow = null


func _init() -> void:
	name = "LandPanel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = LookStyle.theme()
	_art = Control.new()
	_art.name = "Painting"
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.clip_contents = true
	_art.position = V.PAINTING_BOX.position
	_art.size = V.PAINTING_BOX.size
	add_child(_art)
	_band = ColorRect.new()
	_band.name = "PaintingShade"
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.material = _shade_material()
	add_child(_band)
	_blocker = Control.new()
	_blocker.name = "Blocker"
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.mouse_force_pass_scroll_events = false
	add_child(_blocker)
	# Everything from the heading line down is the blocker's child, so a press or a wheel on a word the
	# word itself does not take stops there instead of reaching the map.
	_content = Control.new()
	_content.name = "Content"
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blocker.add_child(_content)
	# Placed by hand: the names and the quiet words stand on one baseline, which a box would not give.
	_heading_row = Control.new()
	_heading_row.name = "Heading"
	_heading_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_heading_row)
	_verb_row = HBoxContainer.new()
	_verb_row.name = "Verbs"
	_verb_row.alignment = BoxContainer.ALIGNMENT_END
	_verb_row.add_theme_constant_override("separation", V.VERB_GAP)
	_content.add_child(_verb_row)
	_close = LookStyle.close_button(func() -> void: closed.emit())
	_close.name = "Close"
	_content.add_child(_close)


static func _shade_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = BAND_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("tint", LookStyle.BROWN)
	material.set_shader_parameter("x_stops", V.BAND_FADE_X)
	material.set_shader_parameter("x_alphas", V.PAINTING_FADE_ALPHAS)
	material.set_shader_parameter("y_stops", V.BAND_Y_STOPS)
	material.set_shader_parameter("y_alphas", V.BAND_Y_ALPHAS)
	return material


static func _fade_material(box: Vector2) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = FADE_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("pane_size", box)
	material.set_shader_parameter("x_stops", V.PAINTING_FADE_X)
	material.set_shader_parameter("x_alphas", V.PAINTING_FADE_ALPHAS)
	material.set_shader_parameter("y_stops", V.PAINTING_FADE_Y)
	material.set_shader_parameter("y_alphas", V.PAINTING_FADE_ALPHAS)
	return material


## Stand in `panel` (screen px) with the words inside `text` (screen px).
func place(panel: Rect2, text: Rect2) -> void:
	position = panel.position
	size = panel.size
	_text_left = text.position.x - panel.position.x
	_text_width = text.size.x
	var top := text.position.y - panel.position.y
	_blocker.position = Vector2(0.0, top)
	_blocker.size = Vector2(panel.size.x, maxf(panel.size.y - top, 0.0))
	# The words are written at the full panel's own heights, so a shorter panel moves them up as one.
	_content.position = Vector2(0.0, -V.CONTENT_TEXT_TOP)
	# A panel wider than the usual one carries its painting with it.
	var most := maxf(V.PAINTING_BOX.size.x, panel.size.x - V.PAINTING_BOX.position.x) \
		if panel.size.x > ScreenLayout.PANEL_WIDTH else V.PAINTING_BOX.size.x
	var box := Rect2(V.PAINTING_BOX.position,
		Vector2(minf(most, panel.size.x - V.PAINTING_BOX.position.x), V.PAINTING_BOX.size.y))
	_art.size = box.size
	# A panel cut down to its text has the fade over the whole of it.
	var band_top := V.BAND_TOP if _has_painting_room() else 0.0
	_band.position = Vector2(box.position.x, band_top)
	_band.size = Vector2(box.size.x, maxf((box.end.y if _has_painting_room() else panel.size.y) - band_top, 0.0))
	(_band.material as ShaderMaterial).set_shader_parameter("pane_size", _band.size)
	_art.visible = _has_painting_room()
	_layout_model()


## A panel cut down to its text shows no painting.
func _has_painting_room() -> bool:
	return size.y >= ScreenLayout.PANEL_HEIGHT


## The selection was let go: the next one is measured afresh, whatever it is.
func forget_layout() -> void:
	_slots.begin(null)
	for row: JobRow in [_job, _gauge]:
		if row != null:
			row.forget()


## The words' width `facts` would take with nothing shrunk or left out, 0 where its layout does not ask.
func wanted_width(facts: Dictionary) -> float:
	match String(facts.get(V.LAYOUT, "")):
		V.LAYOUT_THINGS:
			return LandPanelModel.things_wanted_width(String(facts.get("heading", "")),
				facts.get("panel_quiet", []), facts.get(V.ITEMS, []))
		V.LAYOUT_JOB:
			_make_gauge()
			_gauge.show_parts(facts.get("parts", []), ScreenLayout.BAND_TEXT_WIDTH * 2.0,
				facts.get(V.HELD_KEY, []))
			return _gauge.parts_width()
	return 0.0


## The row that measures parts without being seen.
func _make_gauge() -> void:
	if _gauge != null:
		return
	_gauge = JobRow.new()
	_gauge.visible = false
	add_child(_gauge)


## Whether `parts` stand in the words' width, shrunk as the row would shrink them.
func _parts_fit(parts: Array, key: Array) -> bool:
	_make_gauge()
	_gauge.forget()
	_gauge.show_parts(parts, _text_width, key)
	return _gauge.narrowest_width() <= _text_width


## The words' width, in px.
func text_width() -> float:
	return _text_width


## How many columns the text holds at the layout's limit.
func column_limit(small: bool) -> int:
	var most := V.MAX_COLUMNS_SMALL if small else V.MAX_COLUMNS
	var fit := int(floor(_text_width / (V.MIN_COLUMN_WIDTH + V.COLUMN_GAP)))
	return clampi(fit, 1, most)


func show_model(model: Dictionary) -> void:
	_shown_page = 0
	_model = model
	_layout_model()


func model() -> Dictionary:
	return _model


## The control that stands for `column_id`'s name, for a sheet or popup to hang from.
func column_control(column_id: String) -> Control:
	for column in _columns:
		if column.visible and column.column_id == column_id:
			return column
	return null


func _layout_model() -> void:
	if _model.is_empty() or _text_width <= 0.0:
		return
	_set_painting(_model.get("painting", {}))
	var verbs_left := _set_verbs(_model.get("verbs", []))
	var things := String(_model.get(V.LAYOUT, "")) == V.LAYOUT_THINGS
	var stacked := things and bool(_model.get("wide", false))
	_set_heading(float(_model.get("head_width", 0.0)) if stacked else verbs_left - _text_left - V.HEADING_GAP,
		stacked)
	_set_columns(_model.get("columns", []), int(_model.get("page", 0)), int(_model.get("pages", 1)))
	_set_things(things)
	_set_job(String(_model.get(V.LAYOUT, "")) == V.LAYOUT_JOB)
	_set_band(String(_model.get(V.LAYOUT, "")) == V.LAYOUT_CREW)
	# A press on the panel never takes the keyboard from the map; a thing is reached by it, and lets go
	# after a mouse press.
	for node: Node in _content.find_children("*", "BaseButton", true, false):
		if not (node is ThingsRow.Thing or node.has_meta(JobRow.KEYS_META)):
			(node as BaseButton).focus_mode = Control.FOCUS_NONE


func _set_things(shown: bool) -> void:
	if _things == null:
		_things = ThingsRow.new()
		_things.pressed.connect(func(action: Dictionary, source: Control) -> void:
			action_requested.emit(action, source))
		_content.add_child(_things)
	_things.visible = shown
	if not shown:
		_things.show_things([], false, 0.0)
		return
	var wide := bool(_model.get("wide", false))
	var left := _text_left + (float(_model.get("head_width", 0.0)) + V.THINGS_HEAD_GAP if wide else 0.0)
	_things.position = Vector2(left, ThingsRow.art_top(not wide))
	_slots.begin([_model.get(V.HELD_KEY, []), _model.get("page", 0), float(_model.get("things_room", 0.0))])
	var tall := float(_model.get("art_tall", 0.0))
	_things.show_things(_model.get(V.ITEMS, []), not wide, float(_model.get("things_room", 0.0)), true,
		_slots.least("tall", tall) if tall > 0.0 else 0.0, _slots)


func _set_job(shown: bool) -> void:
	if _job == null:
		_job = JobRow.new()
		_job.pressed.connect(func(action: Dictionary, source: Control) -> void:
			action_requested.emit(action, source))
		_content.add_child(_job)
	_job.visible = shown
	_job.position = Vector2(_text_left, HudJobVocabRef.PARTS_TOP)
	var parts: Array = _model.get("parts", []) if shown else []
	var key: Array = _model.get(V.HELD_KEY, [])
	# A party's goods fold to the width, and a new load is another row to lay out.
	if PartyPanelModel.is_party(parts):
		var held := key
		parts = PartyPanelModel.fitted(parts, func(tried: Array) -> bool: return _parts_fit(tried, held))
		key = held + [parts.map(func(data: Dictionary) -> String: return String(data["id"]))]
	_job.show_parts(parts, _text_width, key)


func set_work_groups(data: Dictionary) -> void:
	work_groups_given.emit(data)


func _set_band(shown: bool) -> void:
	if _band_row == null:
		_band_row = BandRow.new()
		_band_row.pressed.connect(func(action: Dictionary, source: Control) -> void:
			action_requested.emit(action, source))
		_band_row.looked.connect(func(kind_id: String, on: bool) -> void:
			work_kind_looked.emit(kind_id if on else ""))
		_content.add_child(_band_row)
	_band_row.visible = shown
	if not shown:
		return
	_band_row.position = Vector2(_text_left, HudJobVocabRef.PARTS_TOP)
	var paged := _band_row.show_band(_model.get(V.GROUPS, []), _model.get(V.STATS, {}),
		int(_model.get("page", 0)), _text_width, _word_size())
	# The row stands on the foot a job's parts stand on.
	_band_row.position.y = HudJobVocabRef.PARTS_TOP + HudJobVocabRef.PARTS_HEIGHT - _band_row.size.y
	if int(paged["pages"]) > 1:
		_set_pager(int(paged["page"]), int(paged["pages"]))
		_pager.position = _band_row.position + _band_row.pager_at()


func band_row() -> BandRow:
	return _band_row


func job_row() -> JobRow:
	return _job


func things_row() -> ThingsRow:
	return _things


## Where a word's baseline falls in a button `height` tall.
static func _baseline_in(height: float, font: Font, size_px: int) -> float:
	# A button is never lower than its line of type, whatever height it was given.
	return (maxf(height, font.get_height(size_px)) - font.get_height(size_px)) * 0.5 + font.get_ascent(size_px)


## The one baseline of the heading line: its names', which the quiet words and the verbs stand on.
static func _heading_baseline() -> float:
	return V.HEADING_TOP + _baseline_in(V.HEADING_HEIGHT, LookStyle.heading_font(), LookStyle.HEADING_SIZE)


# ---- painting ---------------------------------------------------------------

func _set_painting(painting: Dictionary) -> void:
	var path := String(painting.get(HudPaintingVocab.PATH, ""))
	var shade := float(painting.get(HudPaintingVocab.SHADE, 1.0))
	# The dark fade stands behind the words with or without a painting over it.
	_band.visible = true
	if path == _painting_path:
		if not _paintings.is_empty():
			_frame_painting(_paintings.back(), float(painting.get(HudPaintingVocab.FOCUS_Y, 0.5)))
		return
	_painting_path = path
	for old in _paintings:
		_retire(old)
	_paintings.clear()
	if path == "":
		return
	var picture := TextureRect.new()
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.texture = HudPaintingVocab.texture(path)
	picture.self_modulate = Color(shade, shade, shade)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_SCALE
	_art.add_child(picture)
	_frame_painting(picture, float(painting.get(HudPaintingVocab.FOCUS_Y, 0.5)))
	_paintings.append(picture)
	if cross_fade and is_inside_tree():
		(picture.material as ShaderMaterial).set_shader_parameter("pane_alpha", 0.0)
		_fade(picture, 0.0, 1.0)


func _frame_painting(picture: TextureRect, focus_y: float) -> void:
	picture.size = V.PAINTING_SIZE * maxf(_art.size.x / V.PAINTING_SIZE.x, 1.0)
	picture.position = Vector2(0.0, _art.size.y * 0.5 - picture.size.y * focus_y)
	if picture.material == null:
		picture.material = _fade_material(_art.size)
	var material := picture.material as ShaderMaterial
	# The fade is the box's, so it is read in the box's frame.
	material.set_shader_parameter("pane_size", _art.size)
	material.set_shader_parameter("local_offset", picture.position)


func _retire(picture: TextureRect) -> void:
	if not cross_fade or not is_inside_tree():
		picture.queue_free()
		return
	_fade(picture, 1.0, 0.0)


func _fade(picture: TextureRect, from: float, to: float) -> void:
	var material := picture.material as ShaderMaterial
	var tween := picture.create_tween()
	tween.tween_method(func(value: float) -> void: material.set_shader_parameter("pane_alpha", value),
		from, to, V.PAINTING_FADE_SECONDS)
	if to <= 0.0:
		tween.finished.connect(picture.queue_free)


# ---- verbs --------------------------------------------------------------------

## Lays the verbs out right-aligned before `✕`; answers where the leftmost starts.
func _set_verbs(verbs: Array) -> float:
	var right := _text_left + _text_width
	_close.position = Vector2(right - LookStyle.CLOSE_HIT.x, V.CLOSE_TOP)
	# A `go` verb is the Build panel's filled press, not a word.
	var pressed_go: Array = verbs.filter(func(verb: Dictionary) -> bool: return bool(verb.get("go", false)))
	verbs = verbs.filter(func(verb: Dictionary) -> bool: return not bool(verb.get("go", false)))
	while _verb_row.get_child_count() > verbs.size():
		var extra := _verb_row.get_child(_verb_row.get_child_count() - 1)
		_verb_row.remove_child(extra)
		extra.queue_free()
	for index in verbs.size():
		var verb: Dictionary = verbs[index]
		if index >= _verb_row.get_child_count():
			_verb_row.add_child(_make_verb())
		var button := _verb_row.get_child(index) as LookStyle.LookLink
		button.text = String(verb["word"])
		button.set_meta(ACTION_META, verb.get("action", {}))
		var enabled := bool(verb.get("enabled", true))
		LookStyle.set_link_enabled(button, enabled, String(verb.get("reason", "")))
		if enabled:
			button.tooltip_text = String(verb.get("tooltip", ""))
		button.add_theme_font_size_override("font_size", _word_size())
		var active := button.get_child(0) as ColorRect
		active.visible = bool(verb.get("active", false))
	var width := _verb_row.get_combined_minimum_size().x
	var verbs_end := _close.position.x - V.CLOSE_GAP
	_verb_row.position = Vector2(verbs_end - width,
		roundf(_heading_baseline() - _baseline_in(V.VERB_HEIGHT, LookStyle.text_font(), _word_size())))
	_verb_row.size = Vector2(width, V.VERB_HEIGHT)
	return _set_go(pressed_go, verbs_end - width)


## The one filled press, as the Build panel draws it; returns where the words beside it end.
func _set_go(verbs: Array, right: float) -> float:
	if _go == null:
		_go = Button.new()
		_go.name = "Go"
		_go.pressed.connect(func() -> void:
			action_requested.emit(_go.get_meta(ACTION_META, {}), _go))
		_content.add_child(_go)
	_go.visible = not verbs.is_empty()
	if verbs.is_empty():
		return right
	var verb: Dictionary = verbs[0]
	_go.text = String(verb["word"])
	_go.set_meta(ACTION_META, verb.get("action", {}))
	FormParts.dress_go(_go, HudJobVocabRef.FOOT_GO_FONT)
	# The Build panel's button, at its size, under the close mark at the panel's right.
	_go.size = HudJobVocabRef.FOOT_GO
	_go.position = Vector2(_text_left + _text_width - _go.size.x, V.CLOSE_TOP + LookStyle.CLOSE_HIT.y)
	return right


## The verbs' size: our own band's are larger than another subject's.
func _word_size() -> int:
	if String(_model.get(V.LAYOUT, "")) != V.LAYOUT_CREW:
		return LookStyle.VERB_SIZE
	return V.BAND_WORD_SIZE_SMALL if bool(_model.get(V.SMALL, false)) else V.BAND_WORD_SIZE


func _make_verb() -> Button:
	var button := LookStyle.link("", Callable(), LookStyle.VERB_SIZE)
	button.custom_minimum_size.y = V.VERB_HEIGHT
	button.pressed.connect(_press.bind(button))
	var mark := ColorRect.new()
	mark.color = LookStyle.GOLD
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	mark.offset_top = -V.ACTIVE_UNDERLINE
	button.add_child(mark)
	return button


func _press(button: Control) -> void:
	var action: Dictionary = button.get_meta(ACTION_META, {})
	if not action.is_empty():
		action_requested.emit(action, button)


# ---- heading ------------------------------------------------------------------

## The names standing on the hex, or the one heading, then the quiet words. What does not fit gives way:
## names to "N more", quiet words by being left off.
func _set_heading(width: float, stacked: bool = false) -> void:
	var parts: Array = []
	var names: Array = _model.get("names", [])
	# A danger word keeps its room. To make it: the other names give way, then "N more" (the card lists
	# everything), then a word's long form, which goes to its hover.
	var held := 0.0
	for quiet: Dictionary in _model.get("quiet", []):
		if quiet.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER:
			held += _heading_width({"text": quiet["text"], "big": false}) + V.HEADING_GAP
	if names.size() > 1:
		var shown := _names_that_fit(names, width - held)
		for index in shown:
			var entry: Dictionary = names[index]
			var lit := bool(entry.get("lit", false))
			var step: Dictionary = _model.get("heading_step", {}) if lit else {}
			if not step.is_empty():
				parts.append(_arrow_part(LookStyle.PREV_GLYPH, step.get("prev", {})))
			parts.append({"text": String(entry["text"]), "action": (_model.get("heading_action", {}) if lit
				else entry.get("action", {})), "tone": LookStyle.Tone.INK if lit else LookStyle.Tone.QUIET,
				"tooltip": String(entry.get("tooltip", "")), "big": true,
				# The ground under the one picked is said in the quiet size.
				"aside": not lit and String(entry.get("kind", "")) == NAME_KIND_LAND})
			if not step.is_empty():
				parts.append(_arrow_part(LookStyle.NEXT_GLYPH, step.get("next", {})))
		var lit_row := 0.0
		for part: Dictionary in parts:
			lit_row += _heading_width(part) + V.HEADING_GAP
		var more_width := _heading_width({"text": V.MORE % (names.size() - shown.size()), "big": true})
		if shown.size() < names.size() and lit_row + more_width + held <= width:
			parts.append({"text": V.MORE % (names.size() - shown.size()), "action": {V.ACTION: V.ACT_MORE},
				"tone": LookStyle.Tone.QUIET, "tooltip": "", "big": true})
	else:
		var step: Dictionary = _model.get("heading_step", {})
		if not step.is_empty():
			parts.append(_arrow_part(LookStyle.PREV_GLYPH, step.get("prev", {})))
		parts.append({"text": String(_model.get("heading", "")), "action": _model.get("heading_action", {}),
			"tone": LookStyle.Tone.INK, "tooltip": String(_model.get("heading_tooltip", "")), "big": true})
		if not step.is_empty():
			parts.append(_arrow_part(LookStyle.NEXT_GLYPH, step.get("next", {})))
	var used := 0.0
	for part: Dictionary in parts:
		used += _heading_width(part) + V.HEADING_GAP
	# Stacked, the quiet words have a line of their own, under the names.
	if stacked:
		used = 0.0
	var tight := used + held > width
	# The quiet words read as one comma-joined list.
	var listed := 0
	for quiet: Dictionary in _model.get("quiet", []):
		var part := {"text": String(quiet["text"]), "action": quiet.get("action", {}),
			"tone": quiet.get("tone", LookStyle.Tone.QUIET), "tooltip": String(quiet.get("tooltip", "")),
			"big": false}
		# A switch (`chosen`) is underlined gold when on and plain quiet ink when off.
		if quiet.has("color"):
			part["color"] = quiet["color"]
		if quiet.has("strong"):
			part["strong"] = true
		if quiet.has("chosen"):
			part["chosen"] = quiet["chosen"]
			part["plain"] = not bool(quiet["chosen"])
			if bool(quiet["chosen"]):
				part["tone"] = LookStyle.Tone.INK
		if tight and quiet.has("short"):
			part["text"] = String(quiet["short"])
			part["tooltip"] = "%s\n%s" % [quiet["text"], part["tooltip"]]
		var wide := _heading_width(part)
		if used + wide > width and quiet.has("short") and String(part["text"]) != String(quiet["short"]):
			part["text"] = String(quiet["short"])
			part["tooltip"] = "%s\n%s" % [quiet["text"], part["tooltip"]]
			wide = _heading_width(part)
		if stacked:
			if bool(_model.get(V.JOINED, false)) and not parts.is_empty() and bool(parts.back().get("under", false)):
				parts.back()["text"] = String(parts.back()["text"]) + V.CLIMATE_JOIN.strip_edges()
			part["under"] = true
			used += wide + V.QUIET_GAP
			parts.append(part)
			continue
		var danger: bool = part["tone"] == LookStyle.Tone.DANGER
		if danger:
			held -= _heading_width({"text": quiet["text"], "big": false}) + V.HEADING_GAP
		# A danger word is never left off, and the others keep clear of the room it will need.
		elif used + wide + held > width:
			continue
		if listed > 0 and (String(_model.get(V.LAYOUT, "")) != V.LAYOUT_THINGS or bool(_model.get(V.JOINED, false))):
			var before: Dictionary = parts.back()
			used += _heading_width({"text": V.CLIMATE_JOIN.strip_edges(), "big": false})
			before["text"] = String(before["text"]) + V.CLIMATE_JOIN.strip_edges()
			before["joined"] = true
		listed += 1
		used += wide + V.HEADING_GAP
		parts.append(part)
	while _heading_row.get_child_count() > parts.size():
		var extra := _heading_row.get_child(_heading_row.get_child_count() - 1)
		_heading_row.remove_child(extra)
		extra.queue_free()
	var baseline := _heading_baseline()
	var x := 0.0
	var under_x := 0.0
	var under_y := 0.0
	for index in parts.size():
		var part: Dictionary = parts[index]
		var button: Button = null
		if index < _heading_row.get_child_count():
			button = _heading_row.get_child(index) as Button
		else:
			button = _make_heading_button()
			_heading_row.add_child(button)
		_dress_heading(button, part)
		button.size = Vector2(_heading_width(part), V.HEADING_HEIGHT)
		var big := _headed(part)
		var own := _baseline_in(V.HEADING_HEIGHT, LookStyle.heading_font() if big else LookStyle.text_font(),
			LookStyle.HEADING_SIZE if big else LookStyle.SIDE_SIZE)
		if stacked and bool(part.get("under", false)):
			# The words keep to the heading's column and never run under a picture: they wrap in it.
			var column := float(_model.get("head_width", 0.0))
			if button.size.x > column:
				button.clip_text = true
				button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				button.size.x = column
			if under_x > 0.0 and under_x + button.size.x > column:
				under_x = 0.0
				under_y += V.NAME_ROW
			button.position = Vector2(under_x, V.THINGS_IDLE_TOP - V.HEADING_TOP + under_y)
			under_x += button.size.x + V.QUIET_GAP
			continue
		button.position = Vector2(x, (V.THINGS_NAME_TOP - V.HEADING_TOP) if stacked
			else roundf(baseline - V.HEADING_TOP - own))
		x += button.size.x + (V.QUIET_GAP if bool(part.get("joined", false)) or bool(part.get("strong", false))
			else V.HEADING_GAP)
	_heading_row.position = Vector2(_text_left, V.HEADING_TOP)
	_heading_row.size = Vector2(maxf(width, 0.0), V.HEADING_HEIGHT)


static func _arrow_part(glyph: String, action: Dictionary) -> Dictionary:
	return {"text": glyph, "action": action, "tone": LookStyle.Tone.QUIET, "tooltip": "", "big": true,
		"plain": true}


## Whether a heading part wears the heading's face: a name, and not the ground under the one picked.
static func _headed(part: Dictionary) -> bool:
	return bool(part["big"]) and not bool(part.get("aside", false))


func _heading_width(part: Dictionary) -> float:
	var big := _headed(part)
	var font := LookStyle.heading_font() if big else LookStyle.text_font()
	if bool(part.get("strong", false)):
		font = LookStyle.strong_font()
	var size_px := LookStyle.HEADING_SIZE if big else LookStyle.SIDE_SIZE
	return ceilf(font.get_string_size(String(part["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x)


## Which names stand in the row: all, or as many as leave room for "N more"; the lit one is never left out.
func _names_that_fit(names: Array, width: float) -> Array:
	var widths: Array[float] = []
	var total := 0.0
	var lit := -1
	for index in names.size():
		var entry: Dictionary = names[index]
		var wide := _heading_width({"text": entry["text"], "big": true})
		widths.append(wide)
		total += wide + V.HEADING_GAP
		if bool(entry.get("lit", false)):
			lit = index
	if total <= width:
		return range(names.size())
	var room := width - _heading_width({"text": V.MORE % names.size(), "big": true}) - V.HEADING_GAP
	if lit >= 0:
		room -= widths[lit] + V.HEADING_GAP
	var shown: Array = []
	for index in names.size():
		if index == lit:
			shown.append(index)
			continue
		if widths[index] + V.HEADING_GAP > room:
			room = 0.0
			continue
		room -= widths[index] + V.HEADING_GAP
		shown.append(index)
	return shown


func _make_heading_button() -> Button:
	var button := LookStyle.link("", Callable(), LookStyle.SIDE_SIZE)
	button.custom_minimum_size.y = V.HEADING_HEIGHT
	button.pressed.connect(_press.bind(button))
	return button


func _dress_heading(button: Button, part: Dictionary) -> void:
	var big := _headed(part)
	button.text = String(part["text"])
	var face := LookStyle.heading_font() if big else LookStyle.text_font()
	button.add_theme_font_override("font", LookStyle.strong_font() if bool(part.get("strong", false)) else face)
	button.add_theme_font_size_override("font_size", LookStyle.HEADING_SIZE if big else LookStyle.SIDE_SIZE)
	var ink: Color = part.get("color", LookStyle.color_of(part["tone"]))
	for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color", "font_disabled_color"]:
		button.add_theme_color_override(colour, ink)
	var action: Dictionary = part.get("action", {})
	button.set_meta(ACTION_META, action)
	button.disabled = action.is_empty()
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW if action.is_empty() \
		else Control.CURSOR_POINTING_HAND
	button.tooltip_text = String(part.get("tooltip", ""))
	var link := button as LookStyle.LookLink
	link.marked = bool(part.get("chosen", false))
	link.plain = bool(part.get("plain", false))
	button.queue_redraw()


# ---- columns ------------------------------------------------------------------

func _set_columns(columns: Array, page: int, pages: int) -> void:
	# The pager stands on the column names' row, so the columns keep clear of its width.
	var pager_width := _set_pager(page, pages)
	var room := _text_width - (pager_width + V.COLUMN_GAP if pager_width > 0.0 else 0.0)
	var pitch := minf(V.MAX_COLUMN_PITCH, room / maxf(float(columns.size()), 1.0))
	var total := 0.0
	for data: Dictionary in columns:
		total += float(data.get("width", 0.0))
	var scale := minf(room / total, 1.0) if total > 0.0 else 0.0
	var at := _text_left
	while _columns.size() < columns.size():
		var column := Column.new()
		column.pressed.connect(func(action: Dictionary, source: Control) -> void:
			action_requested.emit(action, source))
		_content.add_child(column)
		_columns.append(column)
	for index in _columns.size():
		var column := _columns[index]
		column.visible = index < columns.size()
		if not column.visible:
			continue
		var own := float(columns[index].get("width", 0.0))
		var step := maxf(own * scale, float(columns[index].get("min_width", 0.0))) if own > 0.0 else pitch
		column.position = Vector2(at, V.COLUMN_TOP)
		column.show_column(columns[index], step - V.COLUMN_GAP)
		at += step


var _pager: HBoxContainer = null
var _shown_page := 0

## `‹ 1 of 2 ›` at the right end of the names' row, under `✕`; answers its width, `0` when there is none.
## The page the drawn pager stands on, held within its pages; 0 where nothing pages.
func page_count() -> int:
	return int(_model.get("pages", 1))


func shown_page() -> int:
	return _shown_page


func _set_pager(page: int, pages: int) -> float:
	_shown_page = page
	if _pager == null:
		_pager = HBoxContainer.new()
		_pager.name = "Pager"
		_pager.add_theme_constant_override("separation", LookStyle.PICK_GAP)
		for direction: int in [-1, 1]:
			var arrow := LookStyle.link(LookStyle.PREV_GLYPH if direction < 0 else LookStyle.NEXT_GLYPH,
				Callable(), LookStyle.STEPPER_GLYPH_SIZE)
			arrow.plain = true
			arrow.custom_minimum_size = Vector2(LookStyle.STEPPER_HIT.x * 0.6, V.NAME_ROW)
			arrow.set_meta(ACTION_META, {V.ACTION: V.ACT_PAGE, "direction": direction})
			arrow.pressed.connect(_press.bind(arrow))
			_pager.add_child(arrow)
		var words := LookStyle.text(LookStyle.LINK_SIZE, LookStyle.Tone.QUIET)
		words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_pager.add_child(words)
		_pager.move_child(words, 1)
		_content.add_child(_pager)
	_pager.visible = pages > 1
	if pages <= 1:
		return 0.0
	(_pager.get_child(1) as Label).text = V.PAGE_OF % [page + 1, pages]
	LookStyle.set_link_enabled(_pager.get_child(0) as Button, page > 0)
	LookStyle.set_link_enabled(_pager.get_child(2) as Button, page < pages - 1)
	var width := _pager.get_combined_minimum_size().x
	var top := V.COLUMN_TOP
	if String(_model.get(V.LAYOUT, "")) == V.LAYOUT_THINGS:
		top = V.THINGS_PAGER_TOP if bool(_model.get("wide", false)) else V.THINGS_PAGER_TOP_NARROW
	_pager.position = Vector2(_text_left + _text_width - width, top)
	_pager.size = Vector2(width, V.NAME_ROW)
	return width


## One column: name, figure with its side words, a bar, pips or stepper, and a note.
class Column:
	extends VBoxContainer

	signal pressed(action: Dictionary, source: Control)

	var column_id := ""
	var _data: Dictionary = {}
	var _name: LookStyle.LookLink = null
	var _figure_row: HBoxContainer = null
	var _figure: Label = null
	var _side: Label = null
	var _tail: Label = null
	var _tail_under: Label = null
	var _under_box: MarginContainer = null
	var _bar_slot: Control = null
	var _bar: LookStyle.LookBar = null
	var _pips: LookStyle.LookPips = null
	var _stepper_row: HBoxContainer = null
	var _stepper_word: Label = null
	var _stepper: LookStyle.LookStepper = null
	var _note: Label = null
	var _links: VBoxContainer = null
	var _choices: LookStyle.LookChoices = null
	var _pick: LookStyle.LookPick = null

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_constant_override("separation", V.COLUMN_ROW_GAP)
		_name = LookStyle.link("", Callable(), LookStyle.NAME_SIZE)
		_name.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_name.clip_text = true
		_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_name.custom_minimum_size.y = V.NAME_ROW
		# Quiet, so the figure under it leads; the underline still says it opens.
		for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
				"font_hover_pressed_color", "font_disabled_color"]:
			_name.add_theme_color_override(colour, LookStyle.QUIET)
		_name.pressed.connect(func() -> void:
			var action: Dictionary = _data.get("name_action", {})
			if not action.is_empty():
				pressed.emit(action, self))
		add_child(_name)
		_figure_row = HBoxContainer.new()
		_figure_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_figure_row.custom_minimum_size.y = V.FIGURE_ROW
		_figure_row.add_theme_constant_override("separation", V.FIGURE_SIDE_GAP)
		add_child(_figure_row)
		_figure = LookStyle.figure()
		_figure_row.add_child(_figure)
		# A row with no figure is as tall as one with, so what stands under it keeps the common line.
		_figure_row.custom_minimum_size.y = maxf(V.FIGURE_ROW,
			LookStyle.strong_font().get_height(LookStyle.FIGURE_SIZE))
		_side = LookStyle.text(LookStyle.SIDE_SIZE)
		_side.clip_text = true
		_side.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		# The words stand on the figure's baseline: down by the difference of the two faces' ascents.
		var drop := MarginContainer.new()
		drop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		drop.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		drop.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		drop.add_theme_constant_override("margin_top", roundi(
			LookStyle.strong_font().get_ascent(LookStyle.FIGURE_SIZE)
			- LookStyle.text_font().get_ascent(LookStyle.SIDE_SIZE)))
		var words := HBoxContainer.new()
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		words.add_theme_constant_override("separation", V.FIGURE_SIDE_GAP)
		words.add_child(_side)
		_tail = LookStyle.text(LookStyle.SIDE_SIZE)
		_tail.clip_text = true
		_tail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_tail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(_tail)
		drop.add_child(words)
		_figure.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_figure_row.add_child(drop)
		_tail_under = LookStyle.text(LookStyle.NOTE_SIZE)
		_tail_under.clip_text = true
		_tail_under.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_under_box = MarginContainer.new()
		_under_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_under_box.add_child(_tail_under)
		add_child(_under_box)
		_bar_slot = Control.new()
		_bar_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bar_slot.custom_minimum_size.y = V.EXTRA_ROW
		add_child(_bar_slot)
		_stepper_row = HBoxContainer.new()
		_stepper_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stepper_row.add_theme_constant_override("separation", V.STEPPER_WORD_GAP)
		add_child(_stepper_row)
		_stepper_word = LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, V.AT_MOST)
		_stepper_word.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_stepper_row.add_child(_stepper_word)
		_stepper = LookStyle.stepper()
		_stepper_row.add_child(_stepper)
		_note = LookStyle.text(LookStyle.NOTE_SIZE)
		_note.clip_text = true
		_note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		add_child(_note)
		_choices = LookStyle.choices(LookStyle.NOTE_SIZE)
		_choices.picked.connect(func(meta: Variant) -> void: pressed.emit(meta, _choices))
		add_child(_choices)
		_pick = LookStyle.pick()
		_pick.stepped.connect(func(direction: int) -> void:
			var pick: Dictionary = _data.get("pick", {})
			pressed.emit(pick.get("prev" if direction < 0 else "next", {}), self))
		_pick.opened.connect(func() -> void: pressed.emit((_data.get("pick", {}) as Dictionary).get("open", {}), self))
		add_child(_pick)
		_links = VBoxContainer.new()
		_links.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_links.add_theme_constant_override("separation", V.COLUMN_ROW_GAP)
		add_child(_links)

	## One link a line, under the name.
	func _set_links(links: Array) -> void:
		_links.visible = not links.is_empty()
		while _links.get_child_count() > links.size():
			var extra := _links.get_child(_links.get_child_count() - 1)
			_links.remove_child(extra)
			extra.queue_free()
		for index in links.size():
			if index >= _links.get_child_count():
				var made := LookStyle.link("", Callable(), LookStyle.SIDE_SIZE)
				made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
				made.custom_minimum_size.y = V.NAME_ROW
				made.pressed.connect(func() -> void:
					pressed.emit(made.get_meta(LandPanel.ACTION_META, {}), made))
				_links.add_child(made)
			var button := _links.get_child(index) as Button
			button.text = String(links[index]["text"])
			button.tooltip_text = String(links[index].get("tooltip", ""))
			button.set_meta(LandPanel.ACTION_META, links[index].get("action", {}))

	static func _fits(control: Control, text: String, width: float) -> bool:
		return control.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			control.get_theme_font_size("font_size")).x <= width

	func _step(amount: float) -> void:
		var stepper: Dictionary = _data.get("stepper", _data.get("nudge", {}))
		var action: Dictionary = (stepper.get("action", {}) as Dictionary).duplicate()
		if action.is_empty():
			return
		action["direction"] = int(amount)
		pressed.emit(action, self)

	## The `− +` under this column, on the count `press` describes. A `nudge` shows its number on the figure's line.
	func _bind_stepper(press: Dictionary, nudge: bool) -> void:
		var action: Dictionary = press.get("action", {})
		var identity := action.duplicate()
		for figure: String in ["value", "floor", "upper"]:
			identity.erase(figure)
		StepControl.bind(_stepper.lower_button, _stepper.raise_button, {
			"key": "%s%s" % [press.get("key", ""), identity], "value": press["value"], "stepped": _step,
			"least": press.get("least", action.get("floor", -INF)), "most": press.get("most", action.get("upper", INF)),
			"shows": _figure if nudge else _stepper.value_label, "format": press.get("format", func(value: float) -> String:
				return str(int(value)) if value > 0.0 else V.NO_MAX)})

	func show_column(data: Dictionary, width: float) -> void:
		_data = data
		column_id = String(data["id"])
		custom_minimum_size.x = width
		size = Vector2(width, 0.0)
		var tip := String(data.get("tooltip", ""))
		var openable := not (data.get("name_action", {}) as Dictionary).is_empty()
		_name.text = String(data["name"])
		# Too long for the column: the short name stands, with the whole one on hover.
		var name_short := String(data.get("name_short", ""))
		var cut := name_short != "" and not _fits(_name, _name.text, width)
		if cut:
			_name.text = name_short
			tip = String(data["name"]) if tip == "" else "%s\n%s" % [data["name"], tip]
		_name.custom_minimum_size.x = width
		# A name with nothing to open is plain ink with no underline.
		_name.disabled = not openable
		_name.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if openable else Control.CURSOR_ARROW
		_name.focus_mode = Control.FOCUS_ALL if openable else Control.FOCUS_NONE
		_name.tooltip_text = String(data.get("name_tooltip", "")) if String(data.get("name_tooltip", "")) != "" else tip
		_name.queue_redraw()
		var figure := String(data.get("figure", ""))
		var side := String(data.get("side", ""))
		_figure.text = figure
		_figure.visible = figure != ""
		_figure.add_theme_color_override("font_color", LookStyle.color_of(data.get("figure_tone", LookStyle.Tone.INK)))
		var side_short := String(data.get("side_short", ""))
		var figure_width := _figure.get_minimum_size().x + V.FIGURE_SIDE_GAP if figure != "" else 0.0
		var note := String(data.get("note", ""))
		_side.text = side
		if side != "" and not _fits(_side, side, width - figure_width):
			if side_short != "":
				_side.text = side_short
				tip = side if tip == "" else "%s\n%s" % [side, tip]
			elif note == "" and (data.get("stepper", {}) as Dictionary).is_empty():
				# With the line under the figure free, the words stand there.
				_side.text = ""
				note = side
		_side.add_theme_color_override("font_color", LookStyle.color_of(data.get("side_tone", LookStyle.Tone.INK)))
		var under := _set_tail(String(data.get("tail", "")), data.get("tail_tone", LookStyle.Tone.INK),
			width - figure_width, tip)
		var pips_lead := figure == "" and side == "" and not (data.get("pips", {}) as Dictionary).is_empty()
		_figure_row.visible = figure != "" or side != "" or pips_lead
		_hover(_side, tip if tip != "" else side)
		_hover(_figure, tip)
		var bar: Dictionary = data.get("bar", {})
		var pips: Dictionary = data.get("pips", {})
		var stepper: Dictionary = data.get("stepper", {})
		# A column has one line under the figure's: the stepper takes the place of the bar and the note,
		# whose words move to the hover.
		if not stepper.is_empty():
			bar = {}
			pips = {}
			if note != "":
				tip = note if tip == "" else "%s\n%s" % [note, tip]
				note = ""
				_hover(_side, tip)
				_hover(_figure, tip)
		var align := bool(data.get("align_foot", false))
		if align:
			_figure_row.visible = true
		_bar_slot.visible = not (bar.is_empty() and pips.is_empty()) \
			or ((bool(data.get("keep_bar_row", false)) or align) and not under)
		if not bar.is_empty():
			if _bar == null:
				_bar = LookStyle.bar(0.0, 1.0)
				_bar.asked.connect(func(fraction: float, committed: bool) -> void:
					var drag: Dictionary = (_data.get("drag", {}) as Dictionary).duplicate()
					if drag.is_empty():
						return
					drag["value"] = fraction
					drag["committed"] = committed
					pressed.emit(drag, self))
				_bar_slot.add_child(_bar)
			_bar.mark_ink = LookStyle.GOLD if bool(bar.get("goal", false)) else LookStyle.INK
			_bar.set_adjustable(not (data.get("drag", {}) as Dictionary).is_empty())
			_bar.set_values(float(bar["value"]), float(bar["max"]), float(bar["mark"]), bar["tone"])
			_bar.position = Vector2(0.0, V.BAR_PAD - (LookStyle.BAR_MARK_SIZE.y - LookStyle.BAR_HEIGHT) * 0.5)
			_bar.custom_minimum_size.x = minf(LookStyle.BAR_WIDTH, width - V.BAR_INSET)
			_bar.size = Vector2(_bar.custom_minimum_size.x, LookStyle.BAR_MARK_SIZE.y)
		if _bar != null:
			_bar.visible = not bar.is_empty()
		if not pips.is_empty():
			if _pips == null:
				_pips = LookStyle.pips()
				_bar_slot.add_child(_pips)
			var home: Control = _figure_row if pips_lead else _bar_slot
			if _pips.get_parent() != home:
				_pips.reparent(home, false)
				if pips_lead:
					home.move_child(_pips, 0)
			_pips.set_values(int(pips["filled"]), int(pips["count"]))
			_pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			if not pips_lead:
				_pips.position = Vector2(0.0, V.BAR_PAD)
		if _pips != null:
			_pips.visible = not pips.is_empty()
		# A `nudge` is a bare `− +` under the bar, whose figure stands on the line above.
		var nudge: Dictionary = data.get("nudge", {})
		_stepper_row.visible = not (stepper.is_empty() and nudge.is_empty())
		_stepper_word.visible = nudge.is_empty()
		_stepper.value_label.visible = nudge.is_empty()
		_stepper.lower_button.alignment = HORIZONTAL_ALIGNMENT_CENTER if nudge.is_empty() \
			else HORIZONTAL_ALIGNMENT_LEFT
		if not stepper.is_empty():
			var value := int(stepper["value"])
			_stepper.set_value(str(value) if value > 0 else V.NO_MAX)
			_stepper.set_bounds(bool(stepper["can_lower"]), bool(stepper["can_raise"]),
				V.LOWER_WHY, V.RAISE_WHY)
		elif not nudge.is_empty():
			_stepper.set_bounds(bool(nudge["can_lower"]), bool(nudge["can_raise"]))
		if not (stepper.is_empty() and nudge.is_empty()):
			_bind_stepper(nudge if stepper.is_empty() else stepper, stepper.is_empty())
		var choices: Array = data.get("choices", [])
		_choices.visible = not choices.is_empty()
		_choices.set_words(choices)
		var pick: Dictionary = data.get("pick", {})
		_pick.visible = not pick.is_empty()
		if not pick.is_empty():
			_pick.set_pick(String(pick.get("label", "")), bool(pick.get("can_step", false)),
				bool(pick.get("can_open", false)), width - V.PICK_AIR)
			_pick.name_button.tooltip_text = HudFormat.join_tooltip_lines(
				[String(pick.get("label", "")), String(pick.get("tooltip", ""))])
		# A long state line takes the bar's row too and runs to a second line.
		var wraps := bool(data.get("wrap_note", false)) and not _fits(_note, note, width)
		# A wrapped label measures its own height, so it is neither clipped nor trimmed.
		_note.clip_text = not wraps
		_note.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING if wraps else TextServer.OVERRUN_TRIM_ELLIPSIS
		_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wraps else TextServer.AUTOWRAP_OFF
		_note.max_lines_visible = V.WRAPPED_NOTE_LINES if wraps else -1
		if wraps:
			_bar_slot.visible = false
		_note.text = note
		_note.visible = note != ""
		_set_links(data.get("links", []))
		# With no bar over it the line stands where a stepper would, at its height.
		_note.custom_minimum_size = Vector2(width, 0.0 if _bar_slot.visible else LookStyle.STEPPER_HIT.y)
		if wraps:
			_note.custom_minimum_size.y = 0.0
		_note.add_theme_color_override("font_color", LookStyle.color_of(data.get("note_tone", LookStyle.Tone.INK)))
		_hover(_note, tip if tip != "" else note)
		# A second warning line takes its room from the other rows' spare height, or the column would pass
		# the panel's foot.
		if under:
			_note.custom_minimum_size.y = 0.0
		# With a stepper under it too, the warning line gives up the spare height round its letters.
		var tucked := under and not stepper.is_empty()
		_under_box.visible = under
		_under_box.add_theme_constant_override("margin_top", V.UNDER_TUCK_TOP if tucked else 0)
		_under_box.add_theme_constant_override("margin_bottom", V.UNDER_TUCK_FOOT if tucked else 0)
		reset_size()

	## `tail` after the words beside the figure; where the two do not fit, on the line under. Returns
	## whether it went under.
	func _set_tail(tail: String, tone: LookStyle.Tone, room: float, tip: String) -> bool:
		var beside := "%s," % _side.text
		var wide := _side.get_theme_font("font")
		var size_px := _side.get_theme_font_size("font_size")
		var fits := tail != "" and wide.get_string_size(beside, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x \
			+ V.FIGURE_SIDE_GAP + wide.get_string_size(tail, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x <= room
		if fits:
			_side.text = beside
		# Unclipped beside its tail, so it takes its own width; alone it takes the row.
		_side.clip_text = not fits
		_side.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING if fits \
			else TextServer.OVERRUN_TRIM_ELLIPSIS
		_side.size_flags_horizontal = Control.SIZE_FILL if fits else Control.SIZE_EXPAND_FILL
		_tail.visible = fits
		_tail.text = tail if fits else ""
		_tail_under.visible = tail != "" and not fits
		_tail_under.text = "" if fits else tail
		for label: Label in [_tail, _tail_under]:
			label.add_theme_color_override("font_color", LookStyle.color_of(tone))
			_hover(label, tip if tip != "" else tail)
		return _tail_under.visible

	func _hover(label: Label, text: String) -> void:
		label.tooltip_text = text
		label.mouse_filter = Control.MOUSE_FILTER_PASS if text != "" else Control.MOUSE_FILTER_IGNORE
