class_name PlaytestChatPanel
extends PanelContainer

## **THE THREAD VIEW** of the in-game playtest report (issue #1102): a NON-modal side panel on the right
## edge showing the open thread - the developer's messages (with a thumbnail of the marked frame when
## there is one) and Claude's replies rendered from Markdown - with a text field underneath for
## text-only follow-ups. The game stays playable beneath it. Pure view: it reads message files and
## emits intent; `PlaytestReport` owns the thread and the polling.

## Share of the window width the panel takes, up to MAX_WIDTH (so an ultrawide does not stretch it).
const WIDTH_FRACTION := 0.33
const MAX_WIDTH := 560.0
const MARGIN := 10
## The panel ends this far above the window's bottom edge: the turn orb's cluster plus a gap, so the orb
## in the bottom-right corner stays clickable while the chat is open.
const ORB_CLEARANCE := TurnOrb.CLUSTER_HEIGHT + float(MARGIN)
const GAP := 8
const NOTE_MIN_HEIGHT := 64.0
const THUMB_MAX_WIDTH := 220.0
const FONT_SIZE := 13
const AUTHOR_FONT_SIZE := 11
const TITLE_FONT_SIZE := 14
const BUTTON_MIN_WIDTH := 64.0
const WAITING_TEXT := "Waiting for Claude..."
const EMPTY_TEXT := "New thread - press F1 to mark up the screen, or type below."
const AUTHOR_RAY_LABEL := "You"
const AUTHOR_CLAUDE_LABEL := "Claude"

signal text_submitted(text: String)
signal new_requested
signal side_requested
signal close_requested
signal run_requested(steps_path: String)

const STEP_ACTIVE_COLOR := Color(1.0, 0.85, 0.1, 1.0)
const RUN_BUTTON_TEXT := "Run steps"

var _list: VBoxContainer
var _scroll: ScrollContainer
var _input: TextEdit
var _title: Label
var _thumb_cache: Dictionary = {}
## Step-script rows: steps path -> its step Labels, so a run can highlight the current one.
var _step_labels: Dictionary = {}
var _run_buttons: Array[Button] = []
var _running := false
var _active_path := ""
var _active_index := -1
## Plain text of the rendered Claude replies, in order - what a harness reads back.
var rendered_claude_texts: Array[String] = []

func _ready() -> void:
	get_viewport().size_changed.connect(_fit_width)
	_fit_width()

## A third of the window, capped: anchored to the right edge with a fixed left offset.
func _fit_width() -> void:
	var window_width := get_viewport_rect().size.x
	offset_left = -minf(window_width * WIDTH_FRACTION, MAX_WIDTH)

func _init() -> void:
	name = "PlaytestChatPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	anchor_left = 1.0
	offset_bottom = -ORB_CLEARANCE
	add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, MARGIN)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", GAP)
	margin.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", GAP)
	column.add_child(header)
	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", TITLE_FONT_SIZE)
	header.add_child(_title)
	header.add_child(_button("New", func() -> void: new_requested.emit()))
	header.add_child(_button("Side issue", func() -> void: side_requested.emit()))
	header.add_child(_button("×", func() -> void: close_requested.emit()))

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", GAP)
	_scroll.add_child(_list)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GAP)
	column.add_child(row)
	_input = TextEdit.new()
	_input.name = "Input"
	_input.placeholder_text = "Reply, ask, or say 'fix it' / 'file it'"
	_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input.custom_minimum_size = Vector2(0.0, NOTE_MIN_HEIGHT)
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.add_theme_font_size_override("font_size", FONT_SIZE)
	row.add_child(_input)
	var send := _button("Send", submit)
	send.name = "SendButton"
	row.add_child(send)

func _button(text: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(BUTTON_MIN_WIDTH, 0.0)
	button.pressed.connect(on_press)
	return button

func input_has_focus() -> bool:
	return _input != null and _input.has_focus()

func focus_input() -> void:
	_input.call_deferred("grab_focus")

func set_input_text(text: String) -> void:
	_input.text = text

## Emit the field's text (if any) and clear it.
func submit() -> void:
	var text := _input.text.strip_edges()
	if text == "":
		return
	_input.text = ""
	text_submitted.emit(text)

## Rebuild the message list from `PlaytestThread.messages` rows. `title` names the thread.
func show_messages(title: String, rows: Array) -> void:
	_title.text = title
	for child in _list.get_children():
		child.queue_free()
	rendered_claude_texts.clear()
	_step_labels.clear()
	_run_buttons.clear()
	if rows.is_empty():
		_list.add_child(_note_label(EMPTY_TEXT))
	for row in rows:
		_list.add_child(_message_view(row))
	if not rows.is_empty() and rows[rows.size() - 1]["author"] == PlaytestThread.AUTHOR_RAY:
		_list.add_child(_note_label(WAITING_TEXT))
	_scroll_to_end.call_deferred()

func _scroll_to_end() -> void:
	await get_tree().process_frame
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)

func _note_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	return label

func _message_view(row: Dictionary) -> Control:
	var is_claude: bool = row["author"] == PlaytestThread.AUTHOR_CLAUDE
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", GAP / 2)
	var who := Label.new()
	who.text = AUTHOR_CLAUDE_LABEL if is_claude else AUTHOR_RAY_LABEL
	who.add_theme_font_size_override("font_size", AUTHOR_FONT_SIZE)
	who.add_theme_color_override("font_color", HudStyle.INK_DIM)
	box.add_child(who)
	if String(row["marked"]) != "":
		box.add_child(_thumbnail(String(row["marked"])))
	var text := PlaytestThread.read_text(String(row["text_path"]))
	var body := RichTextLabel.new()
	body.fit_content = true
	body.scroll_active = false
	body.selection_enabled = true
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("normal_font_size", FONT_SIZE)
	if is_claude:
		body.bbcode_enabled = true
		body.text = MarkdownBBCode.convert(text)
		rendered_claude_texts.append(text)
	else:
		body.bbcode_enabled = false
		body.text = text
	box.add_child(body)
	if is_claude and String(row.get("steps", "")) != "":
		box.add_child(_steps_view(String(row["steps"])))
	return box

func _steps_view(steps_path: String) -> Control:
	var box := VBoxContainer.new()
	box.name = "Steps"
	var parsed: Variant = JSON.parse_string(PlaytestThread.read_text(steps_path))
	var steps: Array = parsed.get("steps", []) if parsed is Dictionary else []
	var labels: Array = []
	for i in range(steps.size()):
		var step: Dictionary = steps[i] if steps[i] is Dictionary else {}
		var label := Label.new()
		var text := String(step.get("label", ""))
		label.text = "%d. %s" % [i + 1, text if text != "" else String(step.get("do", "?"))]
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", FONT_SIZE)
		label.add_theme_color_override("font_color", HudStyle.INK_DIM)
		box.add_child(label)
		labels.append(label)
	_step_labels[steps_path] = labels
	var run := _button(RUN_BUTTON_TEXT, func() -> void: run_requested.emit(steps_path))
	run.name = "RunSteps"
	run.disabled = _running
	box.add_child(run)
	_run_buttons.append(run)
	_apply_active()
	return box

## Run state from `PlaytestReport`: disables the Run buttons and lights the current step.
func set_running(running: bool) -> void:
	_running = running
	if not running:
		_active_path = ""
		_active_index = -1
	for button in _run_buttons:
		button.disabled = running
	_apply_active()

func set_active_step(steps_path: String, index: int) -> void:
	_active_path = steps_path
	_active_index = index
	_apply_active()

func _apply_active() -> void:
	for path in _step_labels:
		var labels: Array = _step_labels[path]
		for i in range(labels.size()):
			var lit: bool = path == _active_path and i == _active_index
			(labels[i] as Label).add_theme_color_override("font_color", STEP_ACTIVE_COLOR if lit else HudStyle.INK_DIM)

func _thumbnail(path: String) -> Control:
	if not _thumb_cache.has(path):
		var image := Image.load_from_file(path)
		_thumb_cache[path] = ImageTexture.create_from_image(image) if image != null else null
	var texture: Texture2D = _thumb_cache[path]
	var rect := TextureRect.new()
	rect.texture = texture
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	if texture != null:
		var aspect := float(texture.get_height()) / float(texture.get_width())
		rect.custom_minimum_size = Vector2(THUMB_MAX_WIDTH, THUMB_MAX_WIDTH * aspect)
	rect.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return rect
