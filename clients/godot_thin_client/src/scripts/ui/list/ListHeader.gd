class_name ListHeader
extends VBoxContainer

## **What the page is about**, on two lines: what it belongs to and the free hands, then `‹ name ›` with
## its place in the walk and, for a people or a city, `Rename`. Every line keeps its height, whatever it
## holds.

signal cycled(delta: int)
signal subject_pressed
## The free hands: where can they go?
signal hands_pressed
signal parent_pressed
signal name_entered(new_name: String)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

const NAME_SIZE := 28
const LINE_SEPARATION := 2
const ROW_SEPARATION := 6
const PREV_STEP := -1
const NEXT_STEP := 1
const ARROW_WIDTH := 28.0
const FIELD_PADDING := 6
const RENAME_WORD := "Rename"
const RENAME_TIP := "Give it a new name"
const PREV_TIP := "Previous"
const NEXT_TIP := "Next"
const JUMP_TIP := "Jump to this band on the map"
const COUNT_FORMAT := "%d of %d"
const HANDS_FREE_FORMAT := "%s hands free"
const HANDS_NONE_FORMAT := "%s hands, none free"

var _parent_link: LookStyle.LookLink = null
var _hands_link: LookStyle.LookLink = null
var _subject_row: HBoxContainer = null
var _prev: LookStyle.LookLink = null
var _name_link: LookStyle.LookLink = null
var _next: LookStyle.LookLink = null
var _count: Label = null
var _rename_link: LookStyle.LookLink = null
var _rename_field: LineEdit = null
var _rename_name := ""
var _rename_key := ""
var _jumpable := true
var _detail := ""
## The words' width. Read off the list, never off this line: a line measured by its own width could only grow.
var _room := 0.0


func _init() -> void:
	name = "ListHeader"
	theme = LookStyle.theme()
	add_theme_constant_override("separation", LINE_SEPARATION)
	_build_belongs_row()
	_build_subject_row()


func _build_belongs_row() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", ROW_SEPARATION)
	add_child(row)
	_parent_link = _word("", LookStyle.SIDE_SIZE)
	_parent_link.name = "ParentLink"
	_parent_link.set_meta(HudTribeVocab.BREADCRUMB_META, true)
	_parent_link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_parent_link.clip_text = true
	_parent_link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_parent_link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_parent_link.add_theme_color_override("font_color", LookStyle.QUIET)
	_parent_link.pressed.connect(func() -> void: parent_pressed.emit())
	row.add_child(_parent_link)
	_hands_link = _word("", LookStyle.SIDE_SIZE)
	_hands_link.name = "HandsLink"
	_hands_link.add_theme_font_override("font", LookStyle.strong_font())
	_hands_link.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hands_link.pressed.connect(func() -> void:
		if not _hands_link.plain:
			hands_pressed.emit())
	row.add_child(_hands_link)
	set_parent_name("", "")


func _build_subject_row() -> void:
	_subject_row = HBoxContainer.new()
	_subject_row.add_theme_constant_override("separation", ROW_SEPARATION)
	add_child(_subject_row)
	_prev = _arrow(LookStyle.PREV_GLYPH, PREV_TIP, PREV_STEP)
	_prev.name = "PrevLink"
	_subject_row.add_child(_prev)
	_name_link = _word("", NAME_SIZE)
	_name_link.name = "SubjectName"
	_name_link.add_theme_font_override("font", LookStyle.heading_font())
	_name_link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_name_link.clip_text = true
	_name_link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name_link.pressed.connect(func() -> void:
		if _jumpable:
			subject_pressed.emit())
	_subject_row.add_child(_name_link)
	_next = _arrow(LookStyle.NEXT_GLYPH, NEXT_TIP, NEXT_STEP)
	_next.name = "NextLink"
	_subject_row.add_child(_next)
	_count = LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
	_count.name = "SubjectCount"
	_subject_row.add_child(_count)
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_subject_row.add_child(spacer)
	_rename_link = _word(RENAME_WORD, LookStyle.NOTE_SIZE)
	_rename_link.name = "RenameLink"
	_rename_link.tooltip_text = RENAME_TIP
	_rename_link.visible = false
	_rename_link.pressed.connect(open_rename)
	_subject_row.add_child(_rename_link)


func _word(word: String, size_px: int) -> LookStyle.LookLink:
	var button := LookStyle.link(word, Callable(), size_px)
	button.focus_mode = Control.FOCUS_NONE
	return button


func _arrow(glyph: String, tip: String, step: int) -> LookStyle.LookLink:
	var button := _word(glyph, LookStyle.STEPPER_GLYPH_SIZE)
	button.plain = true
	button.tooltip_text = tip
	button.custom_minimum_size.x = ARROW_WIDTH
	button.pressed.connect(func() -> void: cycled.emit(step))
	return button


## The subject's name. `detail` is what else there is to say of it, on the name's hover. A `rename_name`
## offers `Rename`; `rename_key` names the page, and a field already open for it keeps what was typed.
func set_subject(subject_name: String, detail: String, rename_name: String = "", rename_key: String = "") -> void:
	if rename_key != _rename_key or rename_name == "":
		close_rename()
	_rename_name = rename_name
	_rename_key = rename_key
	_detail = detail
	_name_link.text = subject_name
	_dress_name()
	_rename_link.visible = rename_name != "" and _rename_field == null
	_fit_name()


## Whether the name and the hands lead to the band's place on the map.
func set_jumpable(jumpable: bool) -> void:
	_jumpable = jumpable
	_dress_name()


func _dress_name() -> void:
	var lines := PackedStringArray()
	if _jumpable:
		lines.append(JUMP_TIP)
	if _name_link.text != "":
		lines.append(_name_link.text)
	if _detail != "":
		lines.append(_detail)
	_name_link.tooltip_text = "\n".join(lines)
	_dress_link(_name_link, _jumpable)


func _dress_link(link: LookStyle.LookLink, pressable: bool) -> void:
	link.plain = not pressable
	link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if pressable else Control.CURSOR_ARROW
	link.queue_redraw()


## What the subject belongs to; `""` leaves the place empty.
func set_parent_name(parent_name: String, tip: String) -> void:
	_parent_link.plain = false
	_parent_link.queue_redraw()
	_parent_link.text = parent_name
	_parent_link.tooltip_text = tip
	_parent_link.disabled = parent_name == ""
	_parent_link.mouse_default_cursor_shape = Control.CURSOR_ARROW if parent_name == "" \
		else Control.CURSOR_POINTING_HAND


func set_page_kind(words: String) -> void:
	_parent_link.text = words
	_parent_link.tooltip_text = words
	_parent_link.disabled = false
	_dress_link(_parent_link, false)


## Where the subject stands in the walk; no walk says nothing.
func set_walk(index: int, count: int) -> void:
	_count.text = COUNT_FORMAT % [index + 1, count] if count > 0 else ""
	_fit_name()


## The free hands of everyone the page is about, out of all of their `total`.
func set_hands(total: int, free: int) -> void:
	_hands_link.text = HANDS_FREE_FORMAT % HudArmyVocab.grouped(free) if free > 0 \
		else HANDS_NONE_FORMAT % HudArmyVocab.grouped(total)
	_dress_link(_hands_link, free > 0)


func set_room(width: float) -> void:
	if width == _room:
		return
	_room = width
	_fit_name()


## The name takes what its word needs, out of what the rest of its line leaves.
func _fit_name() -> void:
	if _room <= 0.0:
		return
	var font := _name_link.get_theme_font("font")
	var natural := ceilf(font.get_string_size(_name_link.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		_name_link.get_theme_font_size("font_size")).x)
	var others := 0.0
	var shown := 0
	for child: Control in _subject_row.get_children():
		if not child.visible:
			continue
		shown += 1
		if child != _name_link and child != _rename_field:
			others += child.get_combined_minimum_size().x
	var room := _room - others - float(ROW_SEPARATION * maxi(shown - 1, 0))
	_name_link.custom_minimum_size.x = clampf(natural, 0.0, maxf(room, 0.0))


func open_rename() -> void:
	if _rename_field != null or _rename_name == "":
		return
	var field := LineEdit.new()
	field.name = "RenameField"
	field.text = _rename_name
	field.max_length = HudTribeVocab.RENAME_MAX_LENGTH
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_override("font", LookStyle.text_font())
	field.add_theme_font_size_override("font_size", LookStyle.SIDE_SIZE)
	field.add_theme_color_override("font_color", LookStyle.INK)
	var box := StyleBoxFlat.new()
	box.bg_color = LookStyle.SELECTED_WASH
	box.content_margin_left = FIELD_PADDING
	box.content_margin_right = FIELD_PADDING
	for state in ["normal", "focus", "read_only"]:
		field.add_theme_stylebox_override(state, box)
	field.text_submitted.connect(_submit_rename)
	field.gui_input.connect(_on_field_input)
	_rename_field = field
	_name_link.visible = false
	_rename_link.visible = false
	_subject_row.add_child(field)
	_subject_row.move_child(field, _name_link.get_index())
	field.grab_focus()
	field.select_all()


func _on_field_input(event: InputEvent) -> void:
	if KeyboardArbiter.is_escape_key(event):
		_rename_field.accept_event()
		close_rename()


func _submit_rename(text: String) -> void:
	var new_name := text.strip_edges()
	var changed := new_name != "" and new_name != _rename_name
	close_rename()
	if changed:
		name_entered.emit(new_name)


## Take the field down. Focus is let go first: a focused LineEdit freed in place keeps the keyboard.
func close_rename() -> void:
	if _rename_field == null:
		return
	var field := _rename_field
	_rename_field = null
	field.release_focus()
	field.get_parent().remove_child(field)
	field.queue_free()
	_name_link.visible = true
	_rename_link.visible = _rename_name != ""
