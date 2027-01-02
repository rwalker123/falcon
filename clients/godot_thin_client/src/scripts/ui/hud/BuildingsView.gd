class_name BuildingsView
extends Control

## **The buildings panel**: a heading, the two sides' words and `✕`; on the left the buildings as pictures,
## a page of them at a time; on the right the picked one, with the go button at the foot. It draws
## `BuildingsModel`'s Dictionary and reports presses.

signal picked(id: String)
signal side_chosen(side: String)
signal paged(page: int)
signal pressed(action: Dictionary)
signal job_opened
signal closed
signal height_wanted(height: float)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
## Marks a cell with its entry's id, a side word with its side, and a press with its action.
const CELL_META := &"building_cell"
## The node name of the list's pager.
const PAGER := "Pager"
const SIDE_META := &"building_side"
const ACTION_META := &"building_action"

var _model: Dictionary = {}
var _page := 0
var _pages := 1
## The list's pages stand over the button's line in the draw in hand.
var _lifted := false
var _fit: Dictionary = {}
var _room := 0.0
var _content: Control = null
var _modal_menu_open := false
var _crop_page := 0
var _who_page := 0


func _init() -> void:
	name = "BuildingsView"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false


## A panel opened afresh keeps nothing of the last one.
func forget() -> void:
	_model = {}
	_crop_page = 0
	_who_page = 0


func place(rect: Rect2, fit: Dictionary, room: float) -> void:
	var same := rect == get_rect() and fit == _fit and room == _room and _content != null
	position = rect.position
	size = rect.size
	_fit = fit
	_room = room
	if not same:
		_draw_model()
	height_wanted.emit(minf(J.BUILDINGS_HEIGHT, _room))


func show_panel(model: Dictionary, page_wanted: int) -> void:
	# An unchanged panel keeps its nodes, so a press in progress is not lost under a snapshot.
	var same := model == _model and page_wanted == _page and _content != null
	_model = model
	_page = page_wanted
	if not same:
		_draw_model()


func model() -> Dictionary:
	return _model


func page() -> int:
	return _page


func pages() -> int:
	return _pages


func turn(direction: int) -> void:
	var next := clampi(_page + direction, 0, _pages - 1)
	if next != _page:
		paged.emit(next)


func set_modal_menu_open(open: bool) -> void:
	_modal_menu_open = open


func _input(event: InputEvent) -> void:
	FocusShown.note(event)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _pages < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	var owner := KeyboardArbiter.owner_for(get_viewport(), _modal_menu_open)
	if direction == 0 or not KeyboardArbiter.allows(owner, KeyboardArbiter.CLASS_PAGE):
		return
	turn(direction)
	get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press != null and press.pressed and press.button_index in [MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN]:
		turn(1 if press.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
		accept_event()


# ---- drawing ------------------------------------------------------------------------

## Keyboard focus stays on the same press, found by its name, across a redraw.
func _draw_model() -> void:
	var held := ""
	if _content != null and is_inside_tree():
		var owner_now := get_viewport().gui_get_focus_owner()
		if owner_now != null and _content.is_ancestor_of(owner_now):
			held = String(owner_now.name)
	_redraw()
	if held == "" or _content == null:
		return
	for button: Node in _content.find_children("*", "BaseButton", true, false):
		if String(button.name) == held:
			FocusShown.grab(button as Control)
			return


func _redraw() -> void:
	if _content != null:
		remove_child(_content)
		_content.queue_free()
		_content = null
	if _model.is_empty() or _fit.is_empty() or size.x <= 0.0:
		return
	_content = Control.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content)
	var pad := float(_fit[ScreenLayout.FIT_PAD])
	var gap := float(_fit[ScreenLayout.FIT_GAP])
	var column := float(_fit[ScreenLayout.FIT_COLUMN])
	var width := column * 2.0 + gap if bool(_fit[ScreenLayout.FIT_TWO]) else column
	var right := pad + width
	_draw_heading(pad, right)
	var top := J.PAD_TOP + J.HEADING_ROW + J.UNDER_HEADING
	var foot := size.y - J.PAD_FOOT - J.FOOT_GO.y
	var room: float = foot - J.FRONT_GAP * 0.5 - top - (float(LookStyle.HIT_HEIGHT) if _lifted else 0.0)
	var detail_wide := floorf(minf(J.DETAIL_WIDTH, width * J.DETAIL_SHARE))
	_draw_grid(Rect2(pad, top, width - detail_wide - gap, room), foot)
	_draw_detail(Rect2(right - detail_wide, top, detail_wide, room))
	_draw_go(right, foot)
	# The foot is too full for the list's pages beside the button's line, so they stand over it.
	if not _lifted and _pager_covered():
		_lifted = true
		_redraw()
		_lifted = false


## Whether `From` or the reason beside the button lies on the list's pager.
func _pager_covered() -> bool:
	var pager := _content.get_node_or_null(PAGER) as Control
	if pager == null:
		return false
	var taken := Rect2(pager.position, pager.get_combined_minimum_size()).grow_side(SIDE_RIGHT, J.ROW_GAP)
	for name_of: String in ["From", "Why"]:
		var part := _content.get_node_or_null(name_of) as Control
		if part != null and taken.intersects(Rect2(part.position, part.size)):
			return true
	return false


func _draw_heading(pad: float, right: float) -> void:
	var title := LookStyle.heading(String(_model["title"]))
	title.name = "Heading"
	title.add_theme_font_size_override("font_size", J.HEADING_FONT)
	title.position = Vector2(pad, J.PAD_TOP)
	_content.add_child(title)
	var ground := LookStyle.link(String(_model["ground"]), _press.bind(JobModel.action(J.OP_BACK)),
		LookStyle.SIDE_SIZE)
	ground.name = "Ground"
	ground.focus_mode = Control.FOCUS_NONE
	ground.position = Vector2(pad + title.get_combined_minimum_size().x + J.ROW_GAP * 2,
		J.PAD_TOP + J.HEADING_FONT * 0.3)
	_content.add_child(ground)
	var close := LookStyle.close_button(func() -> void: closed.emit())
	close.name = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.position = Vector2(right - LookStyle.CLOSE_HIT.x, J.PAD_TOP)
	_content.add_child(close)
	var words := FormParts.line(J.ROW_GAP * 2)
	words.name = "Sides"
	for side_id: String in _model["sides"]:
		var word := LookStyle.link(String(J.SIDE_WORDS[side_id]),
			func() -> void: side_chosen.emit(side_id), LookStyle.NAME_SIZE)
		word.marked = side_id == String(_model["side"])
		word.plain = not word.marked
		word.set_meta(SIDE_META, side_id)
		word.name = "Side_%s" % side_id
		words.add_child(word)
	_content.add_child(words)
	words.position = Vector2(close.position.x - J.ROW_GAP * 2 - words.get_combined_minimum_size().x, J.PAD_TOP)


## The buildings, as many to a row as `box` takes and as many rows as fit; the rest are pages.
func _draw_grid(box: Rect2, foot: float) -> void:
	var cells: Array = _model["cells"]
	var few := cells.size() <= J.GRID_FEW
	var cell := J.CELL_FEW if few else J.CELL
	var art := J.CELL_FEW_ART if few else J.CELL_ART
	var columns := clampi(int(box.size.x / cell.x), 1, J.GRID_FEW if few else J.GRID_COLUMNS)
	cell.x = floorf(box.size.x / columns)
	var per := columns * maxi(int(box.size.y / cell.y), 1)
	_pages = maxi(ceili(float(cells.size()) / per), 1)
	_page = clampi(_page, 0, _pages - 1)
	for index in range(_page * per, mini((_page + 1) * per, cells.size())):
		var at := index - _page * per
		var node := _cell(cells[index], cell, art)
		node.position = box.position + Vector2((at % columns) * cell.x, int(at / columns) * cell.y)
		_content.add_child(node)
	if _pages < 2:
		return
	var previous := LookStyle.link(LookStyle.PREV_GLYPH, turn.bind(-1), LookStyle.SIDE_SIZE)
	var next := LookStyle.link(LookStyle.NEXT_GLYPH, turn.bind(1), LookStyle.SIDE_SIZE)
	for button: Button in [previous, next]:
		button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
		button.focus_mode = Control.FOCUS_NONE
	previous.disabled = _page == 0
	next.disabled = _page == _pages - 1
	var pager := FormParts.pager(previous, _page, _pages, next)
	pager.add_theme_constant_override("separation", J.ROW_GAP * 2)
	pager.name = PAGER
	pager.position = Vector2(box.position.x, foot - LookStyle.HIT_HEIGHT if _lifted
		else foot + (J.FOOT_GO.y - LookStyle.HIT_HEIGHT) * 0.5)
	_content.add_child(pager)


func _cell(data: Dictionary, box: Vector2, art_tall: float) -> Button:
	var button := Button.new()
	for style in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = LookStyle.GOLD
	ring.set_border_width_all(LookStyle.FOCUS_BORDER)
	button.add_theme_stylebox_override("focus", ring)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.size = box
	button.name = "Cell_%s" % String(data["id"]).validate_node_name()
	button.set_meta(CELL_META, String(data["id"]))
	var stack := FormParts.stack(0.0)
	stack.size = box
	var picture := FormParts.picture(String(data["art"]), art_tall)
	picture.modulate.a = J.REFUSED_ALPHA if bool(data["dim"]) else 1.0
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(picture)
	var chosen := String(data["id"]) == String(_model["pick"])
	var named := FormParts.line(J.ROW_GAP * 0.5)
	named.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	named.add_child(FormParts.words(String(data["name"]),
		LookStyle.Tone.QUIET if bool(data["dim"]) else LookStyle.Tone.INK))
	if String(data["hands"]) != "":
		var hands := FormParts.words(String(data["hands"]), LookStyle.Tone.INK)
		hands.add_theme_font_override("font", LookStyle.strong_font())
		named.add_child(hands)
	stack.add_child(named)
	var line := ColorRect.new()
	line.color = LookStyle.GOLD if chosen else Color.TRANSPARENT
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.custom_minimum_size = Vector2(named.get_combined_minimum_size().x, J.CHOSEN_LINE)
	line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	stack.add_child(line)
	if String(data["warn"]) != "":
		var warn := FormParts.words(String(data["warn"]),
			LookStyle.Tone.DANGER if bool(data["danger"]) else LookStyle.Tone.INK, LookStyle.NOTE_SIZE)
		warn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		stack.add_child(warn)
	button.add_child(stack)
	button.pressed.connect(func() -> void: picked.emit(String(data["id"])))
	return button


func _draw_detail(box: Rect2) -> void:
	var detail: Dictionary = _model["detail"]
	if detail.is_empty():
		return
	if _model.has("who"):
		_draw_who(box, _model["who"])
		return
	var stack := FormParts.stack(J.DETAIL_GAP)
	stack.name = "Detail"
	stack.position = box.position
	stack.size = Vector2(box.size.x, 0.0)
	stack.tooltip_text = String(detail.get("tooltip", ""))
	stack.mouse_filter = Control.MOUSE_FILTER_PASS
	_content.add_child(stack)
	var rung: Dictionary = _model.get("rung", {})
	var spun := not rung.is_empty() and not bool(detail.get("link", false))
	# With crops to choose under it, the picture stands beside the spinner to leave them the height.
	var crowded := spun and not (_model.get("crops", []) as Array).is_empty()
	var tall := J.DETAIL_SMALL_ART if crowded \
		else clampf(box.size.y - J.DETAIL_REST, J.DETAIL_ART_LEAST, J.DETAIL_ART)
	var big := FormParts.picture(String(detail["art"]), tall)
	big.faded = bool(detail.get("dim", false))
	big.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if crowded:
		var head := FormParts.line(J.ROW_GAP)
		head.add_child(big)
		_draw_rung(head, rung)
		stack.add_child(head)
	else:
		stack.add_child(big)
	if spun:
		if not crowded:
			_draw_rung(stack, rung)
	elif bool(detail.get("link", false)):
		var name_link := LookStyle.link(String(detail["name"]), func() -> void: job_opened.emit(),
			LookStyle.HEADING_SIZE)
		name_link.name = "Name"
		name_link.add_theme_font_override("font", LookStyle.heading_font())
		name_link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		stack.add_child(name_link)
	else:
		var name_words := LookStyle.heading(String(detail["name"]))
		name_words.name = "Name"
		stack.add_child(name_words)
	var stop: Dictionary = detail.get("stop", {})
	if not stop.is_empty():
		var word := LookStyle.link(String(stop["word"]), _press.bind(stop["action"]), LookStyle.NOTE_SIZE)
		word.name = "StopBuilding"
		word.tooltip_text = String(stop.get("tooltip", ""))
		word.set_meta(ACTION_META, stop["action"])
		word.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		stack.add_child(word)
	if String(detail.get("figure", "")) != "" or String(detail.get("side", "")) != "":
		var said := FormParts.line(J.ROW_GAP)
		said.name = "Figure"
		said.add_child(LookStyle.figure(String(detail.get("figure", ""))))
		var side_words := FormParts.words(String(detail.get("side", "")))
		side_words.size_flags_vertical = Control.SIZE_SHRINK_END
		said.add_child(side_words)
		stack.add_child(said)
	var bar: Dictionary = detail.get("bar", {})
	if not bar.is_empty():
		var shown := LookStyle.bar(float(bar["value"]), float(bar["max"]))
		shown.custom_minimum_size = Vector2(box.size.x, LookStyle.BAR_MARK_SIZE.y)
		stack.add_child(shown)
	_draw_materials(stack, detail.get("materials", []))
	var note := String(detail.get("note", ""))
	if note != "":
		var label := FormParts.words(note, LookStyle.Tone.DANGER if bool(detail.get("note_danger", false))
			else LookStyle.Tone.INK)
		label.name = "Note"
		_wrap(label, box.size.x)
		stack.add_child(label)
	_draw_crops(stack, box.size.x)
	var keepers: Dictionary = detail.get("keepers", {})
	if not keepers.is_empty():
		var row := _beside(HudObjectVocab.STORE_CREW[0], J.DETAIL_PERSON_ART)
		row.name = "Keepers"
		var words := FormParts.stack(0.0)
		words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		words.add_child(FormParts.words(String(keepers["words"]), LookStyle.Tone.INK))
		if String(keepers["short"]) != "":
			words.add_child(FormParts.words(String(keepers["short"])))
		row.add_child(words)
		stack.add_child(row)
	var next: Dictionary = detail.get("next", {})
	if not next.is_empty():
		_draw_next(stack, next, rung, box.size.x)
	if not crowded:
		_give_up_height(stack, big, String(detail["art"]), tall, box.size.y)


## A column too tall for its room takes the height from its big picture, so nothing reaches the button's line.
func _give_up_height(stack: Control, big: ObjectPicture, art: String, tall: float, room: float) -> void:
	var over := stack.get_combined_minimum_size().y - room
	if over <= 0.0 or art == "":
		return
	var shorter := maxf(tall - over, J.DETAIL_SMALL_ART)
	big.custom_minimum_size = Vector2(ObjectPicture.width_for(art, shorter, FormParts.F.ART_MOST), shorter)
	big.size = big.custom_minimum_size
	big.show_art(art, big.size)


## The big view's `Who`, on the panel's right side: the bands, a page of them at a time.
func _draw_who(box: Rect2, who: Dictionary) -> void:
	var stack := FormParts.stack(0.0)
	stack.name = "Who"
	stack.position = box.position
	stack.size = Vector2(box.size.x, 0.0)
	_content.add_child(stack)
	stack.add_child(LookStyle.heading(String(who["title"])))
	var rows: Array = who["rows"]
	# The heading and the pager each keep a row.
	var per := maxi(int(box.size.y / J.WHO_ROW_HEIGHT) - J.WHO_ROWS_KEPT, 1)
	var pages := ceili(float(rows.size()) / per)
	_who_page = clampi(_who_page, 0, maxi(pages - 1, 0))
	var index := _who_page * per
	for row: Dictionary in rows.slice(index, index + per):
		var line := FormParts.stack(0.0)
		var choices := LookStyle.choices()
		choices.picked.connect(func(meta: Variant) -> void: _press(meta))
		choices.set_words([{"word": row["name"], "chosen": row["chosen"], "meta": row["action"]}])
		for button: Node in choices.find_children("*", "BaseButton", true, false):
			button.name = "Band_%d" % index
		line.add_child(choices)
		line.add_child(FormParts.words(J.CLAUSE_JOIN.join(PackedStringArray([String(row["idle"]),
			String(row["distance"])].filter(func(part: String) -> bool: return part != ""))),
			LookStyle.Tone.QUIET, LookStyle.NOTE_SIZE))
		stack.add_child(line)
		index += 1
	if pages < 2:
		return
	var previous := LookStyle.link(LookStyle.PREV_GLYPH, _turn_who.bind(-1, pages), LookStyle.SIDE_SIZE)
	var next := LookStyle.link(LookStyle.NEXT_GLYPH, _turn_who.bind(1, pages), LookStyle.SIDE_SIZE)
	previous.disabled = _who_page == 0
	next.disabled = _who_page == pages - 1
	for button: Button in [previous, next]:
		button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
		button.focus_mode = Control.FOCUS_NONE
	stack.add_child(FormParts.pager(previous, _who_page, pages, next))


func _turn_who(direction: int, pages: int) -> void:
	_who_page = clampi(_who_page + direction, 0, pages - 1)
	_draw_model.call_deferred()


func _draw_materials(stack: Control, materials: Array) -> void:
	if materials.is_empty():
		return
	var row := FormParts.line(J.ROW_GAP * 2)
	row.name = "Materials"
	for entry: Dictionary in materials:
		var one := _beside(String(entry["art"]), J.DETAIL_SMALL_ART)
		one.tooltip_text = String(entry["name"])
		one.mouse_filter = Control.MOUSE_FILTER_PASS
		var count := LookStyle.figure(String(entry["count"]))
		count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		one.add_child(count)
		row.add_child(one)
	stack.add_child(row)


## The standing building's next rung: its picture, the spinner and what it costs.
func _draw_next(stack: Control, next: Dictionary, rung: Dictionary, wide: float) -> void:
	var row := _beside(String(next["art"]), J.DETAIL_SMALL_ART)
	row.name = "Next"
	row.tooltip_text = String(next.get("tooltip", ""))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var words := FormParts.stack(0.0)
	_draw_rung(words, rung)
	var cost := FormParts.words(String(next["cost"]))
	_wrap(cost, wide - J.DETAIL_SMALL_ART * 2.0)
	words.add_child(cost)
	row.add_child(words)
	stack.add_child(row)


func _draw_rung(stack: Control, rung: Dictionary) -> void:
	var spinner := RungSpinner.new()
	spinner.show_card(rung)
	spinner.reported.connect(_press)
	spinner.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	stack.add_child(spinner)


## The plants a stop can commit, each its picture and one number, a page of them at a time.
func _draw_crops(stack: Control, wide: float) -> void:
	var crops: Array = _model.get("crops", [])
	if crops.is_empty():
		return
	var pages := ceili(float(crops.size()) / J.CROPS_A_PAGE)
	_crop_page = clampi(_crop_page, 0, pages - 1)
	var row := FormParts.line(J.ROW_GAP * 2)
	row.name = "Crops"
	var cell := floorf((wide - J.ROW_GAP * 2 * (J.CROPS_A_PAGE - 1)) / J.CROPS_A_PAGE)
	for crop: Dictionary in crops.slice(_crop_page * J.CROPS_A_PAGE, (_crop_page + 1) * J.CROPS_A_PAGE):
		row.add_child(_crop_cell(crop, cell))
	stack.add_child(row)
	if pages < 2:
		return
	var previous := LookStyle.link(LookStyle.PREV_GLYPH, _turn_crops.bind(-1, pages), LookStyle.SIDE_SIZE)
	var next := LookStyle.link(LookStyle.NEXT_GLYPH, _turn_crops.bind(1, pages), LookStyle.SIDE_SIZE)
	previous.disabled = _crop_page == 0
	next.disabled = _crop_page == pages - 1
	for button: Button in [previous, next]:
		button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
		button.focus_mode = Control.FOCUS_NONE
	var pager := FormParts.pager(previous, _crop_page, pages, next)
	pager.name = "CropPages"
	stack.add_child(pager)


func _turn_crops(direction: int, pages: int) -> void:
	_crop_page = clampi(_crop_page + direction, 0, pages - 1)
	_draw_model.call_deferred()


func _crop_cell(crop: Dictionary, wide: float) -> Button:
	var button := Button.new()
	for style in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	button.name = "Crop_%s" % String(crop["species"]).validate_node_name()
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.disabled = not bool(crop["enabled"])
	button.tooltip_text = HudFormat.join_tooltip_lines([String(crop["name"]), String(crop["gives"]),
		String(crop["price"])] as Array[String])
	var stack := FormParts.stack(0.0)
	stack.size = Vector2(wide, J.CROP_CELL_HEIGHT)
	var picture := FormParts.picture(HudObjectVocab.plant(String(crop["species"])), J.CROP_ART)
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.modulate.a = 1.0 if bool(crop["enabled"]) else J.REFUSED_ALPHA
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	stack.add_child(picture)
	var tone := LookStyle.Tone.INK if bool(crop["enabled"]) else LookStyle.Tone.QUIET
	var named := FormParts.words(LandPanelModel.sentence_case(String(crop["name"])), tone, LookStyle.NOTE_SIZE)
	_wrap(named, wide)
	named.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(named)
	if String(crop["one"]) != "":
		var figure := FormParts.words(String(crop["one"]), tone, LookStyle.NOTE_SIZE)
		figure.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		stack.add_child(figure)
	var line := ColorRect.new()
	line.color = LookStyle.GOLD if String(crop["species"]) == String(_model.get("crop", J.NO_CROP_CHOSEN)) else Color.TRANSPARENT
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.custom_minimum_size = Vector2(wide, J.CHOSEN_LINE)
	stack.add_child(line)
	button.add_child(stack)
	button.custom_minimum_size = Vector2(wide, J.CROP_CELL_HEIGHT)
	var action := JobModel.action(J.OP_CROP, {"species": crop["species"]})
	button.set_meta(ACTION_META, action)
	button.pressed.connect(_press.bind(action))
	return button


func _draw_go(right: float, foot: float) -> void:
	var go: Dictionary = _model["go"]
	if go.is_empty():
		return
	var button := Button.new()
	button.name = "Go"
	button.text = String(go["word"])
	FormParts.dress_go(button, J.FOOT_GO_FONT)
	button.disabled = not bool(go["enabled"])
	button.tooltip_text = String(go.get("reason", "")) if button.disabled else ""
	button.size = J.FOOT_GO
	button.position = Vector2(right - J.FOOT_GO.x, foot)
	button.set_meta(ACTION_META, go.get("action", {}))
	button.pressed.connect(_press.bind(go.get("action", {})))
	_content.add_child(button)
	var end := button.position.x - J.ROW_GAP * 2
	var from: Dictionary = _model.get("from", {})
	if not from.is_empty():
		var part := FromPart.new()
		part.show_from(from)
		part.reported.connect(_press)
		_content.add_child(part)
		part.size = part.get_combined_minimum_size()
		part.position = Vector2(end - part.size.x, foot + floorf((J.FOOT_GO.y - part.size.y) * 0.5))
		end = part.position.x - J.FOOT_WHY_GAP
	var said := String(go.get("said", ""))
	if said == "":
		return
	var why := FormParts.reason(said, false, Vector2(J.GO_REASON_WIDTH, J.FOOT_GO.y))
	why.name = "Why"
	why.position = Vector2(end - J.GO_REASON_WIDTH, foot)
	_content.add_child(why)


static func _beside(art: String, tall: float) -> HBoxContainer:
	var row := FormParts.line(J.ROW_GAP * 2)
	row.add_child(FormParts.picture(art, tall))
	return row


static func _wrap(label: Label, wide: float) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = wide


func _press(action: Dictionary) -> void:
	if not action.is_empty():
		pressed.emit(action)
