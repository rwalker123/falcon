class_name JobRow
extends Control

## **A job's one row of parts**: its people, what they bring, up to two spins, the next improvement and the
## one go button at the right end. Parts that do not fit leave in `JobParts.DROP_ORDER`; all of them are in
## the big view. Nodes are patched in place; the row decides nothing and reports the press.

signal pressed(action: Dictionary, source: Control)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
## Marks a button of this row the keyboard may stand on.
const KEYS_META := &"job_row_keys"

## By part id.
var _parts: Dictionary = {}
var _shown: Array = []


func _init() -> void:
	name = "JobRow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## The parts drawn, left to right.
func shown_parts() -> Array:
	return _shown.duplicate()


func part(id: String) -> Part:
	var found: Part = _parts.get(id)
	return found if found != null and found.visible else null


## Every part at the full heights where they fit; else the pictures shrink, and only then do parts leave,
## the least needed first.
func show_parts(parts: Array, width: float) -> void:
	size = Vector2(width, J.PARTS_HEIGHT)
	var small := width < V.THINGS_WIDE_FROM
	var made: Array[Part] = []
	var by_data: Dictionary = {}
	var wanted := {}
	for data: Dictionary in parts:
		var id := String(data["id"])
		var node: Part = _parts.get(id)
		if node == null:
			node = _make(String(data[JobParts.PART]))
			node.name = "Part_%s" % id.validate_node_name()
			node.reported.connect(func(action: Dictionary, source: Control) -> void:
				pressed.emit(action, source))
			add_child(node)
			_parts[id] = node
		node.id = id
		by_data[id] = data
		wanted[id] = true
		made.append(node)
	for id: String in _parts:
		(_parts[id] as Part).visible = wanted.has(id)
	var droppables: Array[String] = [""]
	droppables.append_array(JobParts.DROP_ORDER)
	for droppable: String in droppables:
		for index in range(made.size() - 1, -1, -1):
			var id: String = made[index].id
			if droppable != "" and (id == droppable or id.begins_with("%s:" % droppable)):
				made[index].visible = false
				made.remove_at(index)
		var fits := false
		for scale: float in J.PART_SCALES:
			for node in made:
				node.show_part(by_data[node.id], small, scale)
			fits = _width_of(made, J.PARTS_GAP_MIN) <= width
			if fits:
				break
		if fits:
			break
	var between := maxi(made.size() - 1, 1)
	var gap := clampf((width - _width_of(made, 0.0)) / between, J.PARTS_GAP_MIN, J.PARTS_GAP)
	var at := 0.0
	var keys: Array[Control] = []
	_shown = []
	for node in made:
		if node.id == JobParts.GO:
			at = width - node.size.x
		node.position = Vector2(at, 0.0)
		at += node.size.x + gap
		_shown.append(node.id)
		keys.append_array(node.keys())
	for index in keys.size():
		var button := keys[index]
		button.set_meta(KEYS_META, true)
		button.focus_mode = Control.FOCUS_ALL
		button.focus_neighbor_left = button.get_path_to(keys[maxi(index - 1, 0)])
		button.focus_neighbor_right = button.get_path_to(keys[mini(index + 1, keys.size() - 1)])


static func _width_of(made: Array[Part], gap: float) -> float:
	var total := 0.0
	for node in made:
		total += node.size.x
	return total + gap * maxi(made.size() - 1, 0)


static func _make(kind: String) -> Part:
	match kind:
		JobParts.CREW:
			return Crew.new()
		JobParts.YIELD:
			return Yield.new()
		JobParts.SPIN:
			return Spin.new()
		JobParts.NEXT:
			return Next.new()
		JobParts.WORDS:
			return Words.new()
	return Go.new()


static func _wide(text: String, font: Font, size_px: int) -> float:
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x) if text != "" else 0.0


## A flat button that keeps the keyboard only when the keyboard put it there.
static func plain_button() -> Button:
	var button := Button.new()
	LookStyle._dress_button(button, LookStyle.text_font(), LookStyle.SIDE_SIZE)
	button.set_meta(KEYS_META, true)
	var by_mouse := [false]
	button.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			by_mouse[0] = true
		elif event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction:
			by_mouse[0] = false)
	button.pressed.connect(func() -> void:
		if by_mouse[0]:
			button.release_focus())
	return button


class Part:
	extends Control

	signal reported(action: Dictionary, source: Control)

	var id := ""
	var data: Dictionary = {}

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS

	## The buttons the keyboard walks, left to right.
	func keys() -> Array[Control]:
		var out: Array[Control] = []
		return out

	func show_part(new_data: Dictionary, _small: bool, _scale: float) -> void:
		data = new_data
		tooltip_text = String(data.get("tooltip", ""))

	func _label(size_px: int, tone: LookStyle.Tone = LookStyle.Tone.INK, strong: bool = false) -> Label:
		var label := LookStyle.text(size_px, tone)
		if strong:
			label.add_theme_font_override("font", LookStyle.strong_font())
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		return label

	## `label` on the line `top` with `text`, at `x`; answers its width.
	static func _put(label: Label, text: String, x: float, top: float) -> float:
		label.text = text
		label.visible = text != ""
		if text == "":
			return 0.0
		label.reset_size()
		label.position = Vector2(x, top)
		return label.get_minimum_size().x

	static func _tint(label: Label, danger: bool) -> void:
		label.add_theme_color_override("font_color", LookStyle.DANGER if danger else LookStyle.INK)

	## The minimum first: a part laid again at a smaller height must be free to shrink.
	func _fit(box: Vector2) -> void:
		custom_minimum_size = box
		size = box

	func _send(action: Dictionary, source: Control) -> void:
		if not action.is_empty():
			reported.emit(action, source)


## A press over the whole part, where it has one.
class Pressable:
	extends Part

	var button: Button = null

	func _init() -> void:
		super()
		button = JobRow.plain_button()
		button.pressed.connect(func() -> void: _send(data.get("action", {}), button))
		add_child(button)

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		if not button.disabled:
			out.append(button)
		return out

	func _dress(box: Vector2, said: String) -> void:
		custom_minimum_size = box
		size = box
		button.position = Vector2.ZERO
		button.size = box
		var open := not (data.get("action", {}) as Dictionary).is_empty()
		button.disabled = not open
		button.focus_mode = Control.FOCUS_ALL if open else Control.FOCUS_NONE
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if open else Control.CURSOR_ARROW
		button.tooltip_text = tooltip_text
		button.accessibility_name = said
		move_child(button, get_child_count() - 1)


class Crew:
	extends Pressable

	var pictures: Array[ObjectPicture] = []
	var _figure: Label = null
	var _side: Label = null
	var _warn: Label = null
	var _rule: ColorRect = null

	func _init() -> void:
		super()
		for index in HudObjectVocab.CREW_MOST:
			var picture := ObjectPicture.new()
			add_child(picture)
			pictures.append(picture)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_side = _label(J.PART_WORD_SIZE)
		_warn = _label(J.PART_WARN_SIZE)
		_rule = ColorRect.new()
		_rule.color = LookStyle.UNDERLINE
		_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_rule)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var arts: Array = data["arts"]
		var count := int(data["count"])
		var at := 0.0
		for index in pictures.size():
			var picture := pictures[index]
			picture.visible = index < count and index < arts.size()
			if not picture.visible:
				continue
			var art := String(arts[index])
			var tall := J.PART_ART_HEIGHT * scale * HudObjectVocab.height_factor(art)
			var wide := ObjectPicture.width_for(art, tall, J.CREW_ART_MOST * scale)
			picture.missing = index >= int(data["lit"])
			picture.position = Vector2(at, J.PART_ART_HEIGHT - tall)
			picture.show_art(art, Vector2(wide, tall))
			at += wide - J.CREW_OVERLAP * scale
		var art_width := at + J.CREW_OVERLAP * scale
		var x := art_width + J.PART_BESIDE_GAP
		var figure := _put(_figure, String(data["figure"]), x, J.BESIDE_TOP)
		# With no figure the words stand where it would, level with the people.
		var under := J.BESIDE_TOP + (J.BESIDE_FIGURE if figure > 0.0 else J.BESIDE_FIGURE * 0.5)
		var side := _put(_side, String(data["side"]), x, under)
		var warn := _put(_warn, String(data.get("warn", "")), x, under + J.PART_LINE)
		_tint(_warn, bool(data.get("danger", false)))
		var words := maxf(figure, side)
		var underlined := bool(data.get("link", false))
		_rule.visible = underlined
		_rule.position = Vector2(x, under + J.PART_LINE - 1.0)
		_rule.size = Vector2(side, 1.0)
		var said := "%s %s" % [data["figure"], data["side"]]
		if _warn.visible:
			said += ", %s" % data["warn"]
		_dress(Vector2(x + maxf(words, warn), J.PARTS_HEIGHT), said.strip_edges())


class Yield:
	extends Part

	var picture: ObjectPicture = null
	var _figure: Label = null
	var _side: Label = null
	var _warn: Label = null

	func _init() -> void:
		super()
		picture = ObjectPicture.new()
		add_child(picture)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_side = _label(J.PART_WORD_SIZE)
		_warn = _label(J.PART_WARN_SIZE)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var art := String(data["art"])
		var tall := J.PART_GOODS_HEIGHT * scale
		var art_width := ObjectPicture.width_for(art, tall, V.THING_ART_MOST * scale)
		var x := art_width + J.PART_BESIDE_GAP
		var figure := _put(_figure, String(data["figure"]), x, J.BESIDE_TOP)
		var under := J.BESIDE_TOP + (J.BESIDE_FIGURE if figure > 0.0 else J.BESIDE_FIGURE * 0.5)
		var side := _put(_side, String(data["side"]), x, under)
		var warn := _put(_warn, String(data.get("warn", "")), x, under + J.PART_LINE)
		_tint(_warn, bool(data.get("danger", false)))
		picture.missing = bool(data.get("grey", false))
		picture.position = Vector2(0.0, J.PART_ART_HEIGHT - tall)
		picture.show_art(art, Vector2(art_width, tall))
		_fit(Vector2(x + maxf(maxf(figure, side), warn), J.PARTS_HEIGHT))


## `label` over `‹ value ›`.
class Spin:
	extends Part

	var lower: Button = null
	var raise: Button = null
	var value_label: Label = null
	var _title: Label = null
	var _open: Button = null

	func _init() -> void:
		super()
		_title = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		lower = _arrow(LookStyle.PREV_GLYPH, "prev")
		_open = JobRow.plain_button()
		_open.pressed.connect(func() -> void: _send(data.get("open", {}), _open))
		add_child(_open)
		raise = _arrow(LookStyle.NEXT_GLYPH, "next")
		value_label = _label(J.SPIN_VALUE_SIZE, LookStyle.Tone.INK, true)

	func _arrow(glyph: String, side: String) -> Button:
		var arrow := JobRow.plain_button()
		arrow.text = glyph
		arrow.add_theme_font_size_override("font_size", LookStyle.STEPPER_GLYPH_SIZE)
		arrow.custom_minimum_size = LookStyle.STEPPER_HIT
		arrow.pressed.connect(func() -> void: _send(data.get(side, {}), arrow))
		add_child(arrow)
		return arrow

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		for arrow: Button in [lower, _open, raise]:
			if arrow.visible and not arrow.disabled:
				out.append(arrow)
		return out

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var glyphs: Array = data.get("glyphs", [LookStyle.PREV_GLYPH, LookStyle.NEXT_GLYPH])
		var prev: Dictionary = data.get("prev", {})
		var next: Dictionary = data.get("next", {})
		var steps := not (prev.is_empty() and next.is_empty())
		var value := String(data["value"])
		# The arrows hug the word. Room for the widest value is kept only where that moves them little.
		var own := JobRow._wide(value, LookStyle.strong_font(), J.SPIN_VALUE_SIZE)
		var wide := own
		for said: Variant in data.get("widest", []) as Array:
			wide = maxf(wide, JobRow._wide(String(said), LookStyle.strong_font(), J.SPIN_VALUE_SIZE))
		if wide - own > J.SPIN_RESERVE_MOST:
			wide = own
		wide += V.PICK_AIR
		var hit := LookStyle.STEPPER_HIT
		var title := _put(_title, String(data["label"]), 0.0, J.SPIN_LABEL_TOP)
		# The `‹` glyph's own left edge stands under the label's, its press reaching a little further.
		var inset := maxf((hit.x - JobRow._wide(String(glyphs[0]), LookStyle.text_font(),
			LookStyle.STEPPER_GLYPH_SIZE)) * 0.5, 0.0)
		var index := 0
		for arrow: Button in [lower, raise]:
			var action: Dictionary = prev if index == 0 else next
			arrow.text = String(glyphs[index])
			arrow.visible = steps
			arrow.disabled = action.is_empty()
			arrow.tooltip_text = tooltip_text
			arrow.accessibility_name = "%s %s, %s" % [data["label"], value, "previous" if index == 0 else "next"]
			arrow.size = hit
			index += 1
		var left: float = hit.x - inset if steps else 0.0
		lower.position = Vector2(-inset, J.SPIN_ROW_TOP)
		value_label.text = value
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if steps else HORIZONTAL_ALIGNMENT_LEFT
		value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		value_label.position = Vector2(left, J.SPIN_ROW_TOP)
		value_label.size = Vector2(wide, hit.y)
		var opens := not (data.get("open", {}) as Dictionary).is_empty()
		_open.visible = opens
		_open.disabled = not opens
		_open.position = value_label.position
		_open.size = value_label.size
		_open.accessibility_name = "%s %s" % [data["label"], value]
		raise.position = Vector2(left + wide, J.SPIN_ROW_TOP)
		var total := maxf(left + wide + (hit.x if steps else 0.0), title)
		_fit(Vector2(total, J.PARTS_HEIGHT))


class Next:
	extends Pressable

	var picture: ObjectPicture = null
	var _top: Label = null
	var _name: Label = null
	var _rule: ColorRect = null

	func _init() -> void:
		super()
		picture = ObjectPicture.new()
		add_child(picture)
		_top = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		_name = _label(J.PART_NAME_SIZE)
		_rule = ColorRect.new()
		_rule.color = LookStyle.UNDERLINE
		_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_rule)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var art := String(data["art"])
		var tall := J.PART_NEXT_HEIGHT * scale
		var art_width := ObjectPicture.width_for(art, tall, V.THING_ART_MOST * scale)
		picture.position = Vector2(0.0, J.PART_ART_HEIGHT - tall)
		picture.show_art(art, Vector2(art_width, tall))
		var x := art_width + J.PART_BESIDE_GAP
		var top := _put(_top, String(data["label"]), x, J.SPIN_LABEL_TOP)
		var named := _put(_name, String(data["name"]), x, J.SPIN_ROW_TOP)
		_rule.position = Vector2(x, J.SPIN_ROW_TOP + _name.get_minimum_size().y - 1.0)
		_rule.size = Vector2(named, 1.0)
		_dress(Vector2(x + maxf(top, named), J.PARTS_HEIGHT), "%s %s" % [data["label"], data["name"]])


## A fact with no picture: a small label over its figure.
class Words:
	extends Pressable

	var _top: Label = null
	var _figure: Label = null
	var _under: Label = null

	func _init() -> void:
		super()
		_top = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_under = _label(J.PART_WARN_SIZE)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var top := _put(_top, String(data["label"]), 0.0, J.SPIN_LABEL_TOP)
		var figure := _put(_figure, String(data["figure"]), 0.0, J.SPIN_ROW_TOP - J.WORDS_FIGURE_LIFT)
		var under := _put(_under, String(data.get("under", "")), 0.0,
			J.SPIN_ROW_TOP - J.WORDS_FIGURE_LIFT + (J.BESIDE_FIGURE if figure > 0.0 else 0.0))
		_tint(_figure, bool(data.get("danger", false)) and _under.text == "")
		_tint(_under, bool(data.get("danger", false)))
		_dress(Vector2(maxf(maxf(top, figure), under), J.PARTS_HEIGHT),
			"%s %s %s" % [data["label"], data["figure"], data.get("under", "")])


## The one thing to do: a square straw button.
class Go:
	extends Part

	var button: Button = null
	## Why the button is dim, in words beside it.
	var why: Label = null

	func _init() -> void:
		super()
		why = _label(J.PART_WARN_SIZE, LookStyle.Tone.QUIET)
		why.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		why.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		button = JobRow.plain_button()
		button.name = "Go"
		button.pressed.connect(func() -> void: _send(data.get("action", {}), button))
		add_child(button)

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		if not button.disabled:
			out.append(button)
		return out

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var size_px := J.GO_SIZE_SMALL if small else J.GO_SIZE
		button.text = String(data["word"])
		button.add_theme_font_override("font", LookStyle.heading_font())
		button.add_theme_font_size_override("font_size", size_px)
		for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
				"font_hover_pressed_color", "font_disabled_color"]:
			button.add_theme_color_override(colour, J.GO_INK)
		for state: String in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			var box := StyleBoxFlat.new()
			box.bg_color = J.GO_STRAW.lightened(0.12) if state == "hover" else J.GO_STRAW
			if state == "disabled":
				box.bg_color = Color(J.GO_STRAW, J.GO_DISABLED_ALPHA)
			box.content_margin_left = J.GO_PAD
			box.content_margin_right = J.GO_PAD
			button.add_theme_stylebox_override(state, box)
		var enabled := bool(data.get("enabled", true))
		button.disabled = not enabled
		button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
		button.tooltip_text = String(data.get("reason", "")) if not enabled else tooltip_text
		button.accessibility_name = button.text
		var wide := maxf(J.GO_MIN_WIDTH_SMALL if small else J.GO_MIN_WIDTH,
			JobRow._wide(button.text, LookStyle.heading_font(), size_px) + J.GO_PAD * 2.0)
		var tall := J.GO_HEIGHT_SMALL if small else J.GO_HEIGHT
		var reason := "" if enabled else String(data.get("reason", ""))
		why.visible = reason != ""
		var said := 0.0
		if why.visible:
			said = J.GO_REASON_WIDTH_SMALL if small else J.GO_REASON_WIDTH
			why.text = reason
			why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			why.custom_minimum_size.x = said
			why.position = Vector2(0.0, 0.0)
			why.size = Vector2(said, J.PARTS_HEIGHT)
			said += J.PART_BESIDE_GAP
		button.position = Vector2(said, J.PART_ART_HEIGHT - J.GO_LIFT - tall)
		button.size = Vector2(wide, tall)
		_fit(Vector2(said + wide, J.PARTS_HEIGHT))
