class_name ThingsRow
extends Control

## **The hex's things**: each a picture on a common foot line with its caption under it, one button for
## both. The pointer or the keyboard on one brightens it, rings it gold and names what a press does on a
## dark tag over it. Nodes are patched in place; the row decides nothing and reports the press.

signal pressed(action: Dictionary, source: Control)
## The pointer or the keyboard came to a thing (`on`) or left it.
signal looked(id: String, on: bool)

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

var _things: Array[Thing] = []
var _tag: PanelContainer = null
var _tag_words: Label = null
var _narrow := false


func _init() -> void:
	name = "Things"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag = PanelContainer.new()
	_tag.name = "ActionTag"
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.z_index = 1
	var box := StyleBoxFlat.new()
	box.bg_color = V.TAG_COLOUR
	box.content_margin_left = V.TAG_PAD.x
	box.content_margin_right = V.TAG_PAD.x
	box.content_margin_top = V.TAG_PAD.y
	box.content_margin_bottom = V.TAG_PAD.y
	_tag.add_theme_stylebox_override("panel", box)
	_tag_words = LookStyle.text(LookStyle.SIDE_SIZE)
	_tag.add_child(_tag_words)
	_tag.visible = false
	add_child(_tag)


static func art_height(narrow: bool) -> float:
	return V.THING_ART_HEIGHT_NARROW if narrow else V.THING_ART_HEIGHT


static func art_top(narrow: bool) -> float:
	return V.THING_ART_TOP_NARROW if narrow else V.THING_ART_TOP


static func _wide_of(text: String, font: Font, size_px: int) -> float:
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x) if text != "" else 0.0


## The caption's words as `[name, figure, side]`, the short name where the long one does not fit.
static func caption_of(item: Dictionary) -> Array:
	var name_words := String(item.get("name", ""))
	var short := String(item.get("short", ""))
	if short != "" and _wide_of(name_words, LookStyle.text_font(), V.THING_CAPTION_SIZE) > V.THING_NAME_MOST:
		name_words = short
	return [name_words, String(item.get("figure", "")), String(item.get("side", ""))]


## The caption's words in the order they stand: a counted thing says its figure first.
static func in_order(item: Dictionary, parts: Array) -> Array:
	return [parts[1], parts[0], parts[2]] if bool(item.get("figure_first", false)) else parts


static func _arts(item: Dictionary) -> Array:
	var key := String(item.get("art", ""))
	return item.get("arts", [key] if key != "" else [])


## The px the pictures of `item` take side by side, each over the last by `THING_STACK_STEP`.
static func art_width(item: Dictionary, tall: float) -> float:
	var total := 0.0
	var arts := _arts(item)
	for index in arts.size():
		var wide := ObjectPicture.width_for(String(arts[index]), tall, V.THING_ART_MOST)
		total += wide if index == arts.size() - 1 else wide * V.THING_STACK_STEP
	return total


static func caption_size(item: Dictionary) -> int:
	return int(item.get("caption_size", V.THING_CAPTION_SIZE))


static func _caption_width(name_words: String, item: Dictionary) -> float:
	var total := 0.0
	var shown := 0
	var size_px := caption_size(item)
	for part: Array in [[name_words, LookStyle.text_font()], [String(item.get("figure", "")),
			LookStyle.strong_font()], [String(item.get("side", "")), LookStyle.text_font()]]:
		var wide := _wide_of(part[0], part[1], size_px)
		# The name alone gives way; a figure is never cut.
		if shown == 0 and part[0] == name_words:
			wide = minf(wide, V.THING_NAME_MOST)
		if wide <= 0.0:
			continue
		total += wide + (V.THING_CAPTION_GAP if shown > 0 else 0)
		shown += 1
	return total


## The px `item` takes of the row, its gap not counted, with pictures `tall` px (0: the row's own height).
static func slot_width(item: Dictionary, narrow: bool, tall: float = 0.0) -> float:
	var words := caption_of(item)
	var art := art_width(item, tall if tall > 0.0 else art_height(narrow))
	var warn := 0.0
	for key: String in ["warn", "under", "where"]:
		warn = maxf(warn, _wide_of(String(item.get(key, "")), LookStyle.text_font(), V.THING_WARN_SIZE))
	return maxf(maxf(art, _caption_width(words[0], item)), maxf(warn, V.THING_MIN_WIDTH))


## `items` split into pages that each fit `space` px.
static func pages(items: Array, narrow: bool, space: float, tall: float = 0.0) -> Array:
	var out: Array = []
	var used := 0.0
	for item: Dictionary in items:
		var wide := slot_width(item, narrow, tall)
		if out.is_empty() or used + wide > space:
			out.append([])
			used = 0.0
		(out.back() as Array).append(item)
		used += wide + V.THING_GAP
	return out


## The px `items` take side by side.
static func row_width(items: Array, narrow: bool, tall: float = 0.0) -> float:
	var total := 0.0
	for item: Dictionary in items:
		total += slot_width(item, narrow, tall) + (V.THING_GAP if total > 0.0 else 0.0)
	return total


## The picture height at which `items` stand on one page of `space` px: the row's own where they fit, else
## the largest down to the narrow one; the narrow one where nothing fits.
static func fitted_height(items: Array, narrow: bool, space: float) -> float:
	var tall := art_height(narrow)
	while tall > V.THING_ART_HEIGHT_NARROW and row_width(items, narrow, tall) > space:
		tall = maxf(tall - 1.0, V.THING_ART_HEIGHT_NARROW)
	return tall


## Stand `items` from the row's left edge, `room` px wide; without `warns` no line is kept under the captions.
func show_things(items: Array, narrow: bool, room: float, warns: bool = true, tall: float = 0.0,
		slots: HeldSlots = null) -> void:
	_narrow = narrow
	# A line for where each thing is comes out of the pictures' height, so the row stays its own size.
	var lines := V.THING_WARN_ROW if items.any(func(item: Dictionary) -> bool:
		return String(item.get("where", "")) != "") else 0.0
	var art_tall := art_height(narrow) - lines
	var shrunk := minf(tall if tall > 0.0 else art_height(narrow), art_tall)
	_tag.visible = false
	var height: float = V.THING_CAPTION_ROW + (V.THING_WARN_ROW if warns else 0) + art_height(narrow)
	size = Vector2(room, height)
	while _things.size() < items.size():
		var thing := Thing.new()
		thing.pressed_thing.connect(func(action: Dictionary, source: Control) -> void:
			pressed.emit(action, source))
		thing.looked.connect(_look)
		add_child(thing)
		_things.append(thing)
	var at := 0.0
	var reachable: Array[Thing] = []
	for index in _things.size():
		var thing := _things[index]
		thing.visible = index < items.size()
		if not thing.visible:
			continue
		var wide := slot_width(items[index], narrow, shrunk)
		# A figure that loses a digit moves nothing beside it.
		if slots != null:
			wide = slots.most(String(items[index].get("id", "")), wide)
		thing.position = Vector2(at, 0.0)
		thing.show_item(items[index], Vector2(wide, height), art_tall, shrunk)
		at += wide + V.THING_GAP
		if thing.openable:
			reachable.append(thing)
	move_child(_tag, get_child_count() - 1)
	for index in reachable.size():
		var thing := reachable[index]
		thing.focus_neighbor_left = thing.get_path_to(reachable[maxi(index - 1, 0)])
		thing.focus_neighbor_right = thing.get_path_to(reachable[mini(index + 1, reachable.size() - 1)])
	# A thing under the keyboard or the pointer keeps its tag across a snapshot.
	for thing in _things:
		if thing.visible and thing.is_looked_at():
			_look(thing, true)


func things() -> Array:
	return _things.filter(func(thing: Thing) -> bool: return thing.visible)


func tag_text() -> String:
	return _tag_words.text if _tag.visible else ""


func _look(thing: Thing, on: bool) -> void:
	var words := String(thing.item.get("hover", ""))
	thing.set_lit((on and thing.openable) or bool(thing.item.get("lit", false)))
	looked.emit(String(thing.item.get("id", "")), on)
	if not on or not thing.openable or words == "":
		_tag.visible = false
		return
	_tag_words.text = words
	_tag.visible = true
	_tag.reset_size()
	var wide := _tag.get_combined_minimum_size().x
	var left := clampf(thing.position.x + (thing.size.x - wide) * 0.5, 0.0, maxf(size.x - wide, 0.0))
	_tag.position = Vector2(left, -V.TAG_HEIGHT - V.TAG_LIFT)


## One thing: the picture, the caption, the line of warning, and the press.
class Thing:
	extends Button

	signal pressed_thing(action: Dictionary, source: Control)
	signal looked(thing: Thing, on: bool)

	var item: Dictionary = {}
	var openable := false
	var picture: ObjectPicture = null
	## The pictures after the first of a thing that is several.
	var _more: Array[ObjectPicture] = []
	var _name: Label = null
	var _figure: Label = null
	var _side: Label = null
	var _warn: Label = null
	var _where: Label = null
	var _hovered := false
	var _by_mouse := false

	func _init() -> void:
		for style in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
			add_theme_stylebox_override(style, StyleBoxEmpty.new())
		picture = ObjectPicture.new()
		add_child(picture)
		_name = LookStyle.text(V.THING_CAPTION_SIZE)
		_name.clip_text = true
		_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		add_child(_name)
		_figure = LookStyle.text(V.THING_CAPTION_SIZE)
		_figure.add_theme_font_override("font", LookStyle.strong_font())
		add_child(_figure)
		_side = LookStyle.text(V.THING_CAPTION_SIZE, LookStyle.Tone.QUIET)
		add_child(_side)
		_warn = LookStyle.text(V.THING_WARN_SIZE)
		add_child(_warn)
		_where = LookStyle.text(V.THING_WARN_SIZE, LookStyle.Tone.QUIET)
		_where.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(_where)
		mouse_entered.connect(func() -> void:
			_hovered = true
			looked.emit(self, true))
		mouse_exited.connect(func() -> void:
			_hovered = false
			looked.emit(self, has_focus()))
		focus_entered.connect(func() -> void: looked.emit(self, true))
		focus_exited.connect(func() -> void: looked.emit(self, _hovered))
		pressed.connect(_on_pressed)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			_by_mouse = true
		elif event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction:
			_by_mouse = false

	func _on_pressed() -> void:
		# A mouse press never keeps the keyboard from the map.
		if _by_mouse:
			release_focus()
		var action: Dictionary = item.get("action", {})
		if not action.is_empty():
			pressed_thing.emit(action, self)

	func is_looked_at() -> bool:
		return _hovered or has_focus(true)

	func set_lit(on: bool) -> void:
		picture.set_lit(on)
		for other in _more:
			other.set_lit(on)

	## The pictures, `tall` px and standing on the row's foot line `art_tall` px down.
	func _show_art(data: Dictionary, box: Vector2, art_tall: float, tall: float) -> void:
		var arts := ThingsRow._arts(data)
		while _more.size() < arts.size() - 1:
			var other := ObjectPicture.new()
			add_child(other)
			move_child(other, _more.size() + 1)
			_more.append(other)
		var lit := bool(data.get("lit", false)) or (openable and is_looked_at())
		var at := 0.0 if arts.size() < 2 else (box.x - ThingsRow.art_width(data, tall)) * 0.5
		for index in _more.size() + 1:
			var node := picture if index == 0 else _more[index - 1]
			node.visible = index == 0 or index < arts.size()
			if not node.visible:
				continue
			var art := String(arts[index]) if index < arts.size() else ""
			var wide := box.x if arts.size() < 2 else ObjectPicture.width_for(art, tall, V.THING_ART_MOST)
			node.set_lit(lit)
			node.faded = bool(data.get("dim", false))
			node.position = Vector2(at, art_tall - tall)
			node.show_art(art, Vector2(wide, tall))
			at += wide * V.THING_STACK_STEP

	func show_item(data: Dictionary, box: Vector2, art_tall: float, shrunk: float) -> void:
		item = data
		name = "Thing_%s" % String(data.get("id", "")).validate_node_name()
		openable = not (data.get("action", {}) as Dictionary).is_empty()
		# The minimum first: a node patched to a narrower slot must be free to shrink.
		custom_minimum_size = box
		size = box
		disabled = not openable
		focus_mode = Control.FOCUS_ALL if openable else Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if openable else Control.CURSOR_ARROW
		# A name too long for its line is whole on the hover.
		var whole := String(data.get("name", ""))
		tooltip_text = String(data.get("tooltip", ""))
		if ThingsRow._wide_of(whole, LookStyle.text_font(), V.THING_CAPTION_SIZE) > V.THING_NAME_MOST:
			tooltip_text = HudFormat.join_tooltip_lines([whole, tooltip_text] as Array[String])
		_show_art(data, box, art_tall, shrunk)
		var words := ThingsRow.caption_of(data)
		var labels: Array[Label] = [_name, _figure, _side]
		var total := 0.0
		var widths: Array[float] = []
		var shown := 0
		for index in labels.size():
			var label := labels[index]
			label.add_theme_font_size_override("font_size", ThingsRow.caption_size(data))
			label.text = words[index]
			label.visible = words[index] != ""
			var wide: float = label.get_minimum_size().x if label.visible else 0.0
			if label == _name and label.visible:
				wide = minf(ThingsRow._wide_of(label.text, LookStyle.text_font(), ThingsRow.caption_size(data)),
					V.THING_NAME_MOST)
			widths.append(wide)
			if label.visible:
				total += wide + (V.THING_CAPTION_GAP if shown > 0 else 0)
				shown += 1
		var at := (box.x - total) * 0.5
		for index: int in ThingsRow.in_order(data, [0, 1, 2]):
			if not labels[index].visible:
				continue
			labels[index].position = Vector2(at, art_tall)
			labels[index].size = Vector2(widths[index], V.THING_CAPTION_ROW)
			at += widths[index] + V.THING_CAPTION_GAP
		_figure.add_theme_color_override("font_color",
			LookStyle.DANGER if bool(data.get("danger_figure", false)) else LookStyle.INK)
		var warned := String(data.get("warn", ""))
		_warn.text = warned if warned != "" else String(data.get("under", ""))
		_warn.visible = _warn.text != ""
		_warn.add_theme_color_override("font_color", LookStyle.QUIET if warned == ""
			else LookStyle.DANGER if bool(data.get("danger", false)) else LookStyle.INK)
		_warn.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_where.text = String(data.get("where", ""))
		_where.visible = _where.text != ""
		_where.position = Vector2(0.0, art_tall + V.THING_CAPTION_ROW)
		_where.size = Vector2(box.x, V.THING_WARN_ROW)
		_warn.position = Vector2(0.0, art_tall + V.THING_CAPTION_ROW
			+ (V.THING_WARN_ROW if _where.visible else 0.0))
		_warn.size = Vector2(box.x, V.THING_WARN_ROW)
		var said := PackedStringArray()
		for part: String in ThingsRow.in_order(data, words):
			if part != "":
				said.append(part)
		var line := " ".join(said)
		for extra: String in [_where.text, _warn.text, String(data.get("hover", ""))]:
			if extra != "":
				line += ", %s" % extra
		accessibility_name = line
