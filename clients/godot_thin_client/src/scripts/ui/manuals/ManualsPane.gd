extends VBoxContainer
class_name ManualsPane

## **The Manuals pane's body: a grouped, filterable document list and a one-section-at-a-time reader**
## (`.claude/rules/client/manuals-viewer.md`). `MenuShell` builds one inside its pane body and asks it
## only two things afterwards: `back()` when Escape arrives (so the reader closes before the menu does)
## and nothing else -- the pane owns its own navigation and holds no handle to anything outside it.
##
## **ONE SECTION AT A TIME is not a nicety.** The design document is 171 KB across ~125 headings; one
## `RichTextLabel` holding it all would lay out for seconds and scroll forever. A document is split on
## `## ` headings (`MarkdownBBCode.split_sections`) and only the chosen section is converted and shown.
##
## The pane lives inside the shell's pane `ScrollContainer`, so the reader's label is `fit_content`
## and the shell's scroll does the scrolling; a section change scrolls that container back to the top.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

const BODY_SIZE := 14
const NOTE_SIZE := 11
const EYEBROW_SIZE := 11
const TITLE_SIZE := 16
const SECTION_GAP := 10
const LIST_GAP := 4
const NAV_GAP := 8
## Caption the filter field shows empty.
const FILTER_PLACEHOLDER := "Filter documents"
const BACK_LABEL := "← Documents"
const PREV_LABEL := "◀ Previous"
const NEXT_LABEL := "Next ▶"
const EXTERNAL_SUFFIX := "   ↗ opens in browser"
const NO_MATCH_LINE := "No documents match."
const NO_DOCS_LINE := "No manual is installed."
const UNREADABLE_LINE := "This document could not be read."
const POSITION_FORMAT := "%d / %d"
## Fonts tried, in order, for inline code and fenced blocks (the first one the OS has wins).
const MONO_FONT_NAMES := ["Menlo", "Consolas", "DejaVu Sans Mono", "Liberation Mono", "Courier New", "monospace"]
## Where the shell's scroll lands after a section change.
const SCROLL_TOP := 0

## Test/harness seam: when non-empty, these are the entries listed instead of `ManualLibrary.all_docs()`.
var docs_override: Array = []

var _docs: Array = []
var _list_root: VBoxContainer = null
var _reader_root: VBoxContainer = null
var _filter: LineEdit = null
var _entry_rows: Array = []   # [{button, group, search}]
var _group_heads: Dictionary = {}   # group -> Label
var _empty_note: Label = null

var _doc: Dictionary = {}
var _title := ""
var _sections: Array = []
var _anchors: Dictionary = {}
var _index := 0
var _outline: OptionButton = null
var _doc_title: Label = null
var _body: RichTextLabel = null
var _position_labels: Array = []
var _prev_buttons: Array = []
var _next_buttons: Array = []
var _mono: SystemFont = null


func _ready() -> void:
	add_theme_constant_override("separation", SECTION_GAP)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_docs = docs_override if not docs_override.is_empty() else ManualLibrary.all_docs()
	_build_list()
	_build_reader()
	show_list()


# ---- public ------------------------------------------------------------------------------------

## True while a document is open (so Escape means "back to the list", not "close the menu").
func is_reading() -> bool:
	return _reader_root != null and _reader_root.visible


func show_list() -> void:
	_doc = {}
	_reader_root.visible = false
	_list_root.visible = true


## Escape: close the reader if one is open. Returns whether it consumed the key.
func back() -> bool:
	if not is_reading():
		return false
	show_list()
	return true


func open_doc(doc: Dictionary, section_index: int = 0, anchor: String = "") -> void:
	if bool(doc.get("external", false)):
		_open_external(doc)
		return
	var text := ManualLibrary.read_text(String(doc["path"]))
	_doc = doc
	if text.is_empty():
		_title = String(doc.get("title", ""))
		_sections = [{"title": _title, "slug": "", "body": UNREADABLE_LINE, "overview": true}]
		_anchors = {}
	else:
		var parsed := MarkdownBBCode.split_sections(text)
		_title = String(parsed["title"]) if String(parsed["title"]) != "" else String(doc.get("title", ""))
		_sections = parsed["sections"]
		_anchors = parsed["anchors"]
		if _sections.is_empty():
			_sections = [{"title": _title, "slug": "", "body": "", "overview": true}]
	_doc_title.text = _title
	_fill_outline()
	_list_root.visible = false
	_reader_root.visible = true
	if anchor != "" and _anchors.has(anchor):
		section_index = int(_anchors[anchor])
	open_section(section_index)


func open_section(section_index: int) -> void:
	if _sections.is_empty():
		return
	_index = clampi(section_index, 0, _sections.size() - 1)
	var s: Dictionary = _sections[_index]
	var heading := "# %s" % _title if bool(s["overview"]) else "## %s" % String(s["title"])
	_body.text = MarkdownBBCode.convert("%s\n\n%s" % [heading, String(s["body"])])
	_outline.select(_index)
	for label in _position_labels:
		(label as Label).text = POSITION_FORMAT % [_index + 1, _sections.size()]
	for b in _prev_buttons:
		(b as Button).disabled = _index <= 0
	for b in _next_buttons:
		(b as Button).disabled = _index >= _sections.size() - 1
	_scroll_to_top.call_deferred()


## Which section a `#slug` link would open, or -1. Exposed so a test can assert the anchor map.
func section_for_anchor(slug: String) -> int:
	return int(_anchors[slug]) if _anchors.has(slug) else -1


func current_section_index() -> int:
	return _index


func section_count() -> int:
	return _sections.size()


func current_bbcode() -> String:
	return _body.text if _body != null else ""


# ---- the list ----------------------------------------------------------------------------------

func _build_list() -> void:
	_list_root = VBoxContainer.new()
	_list_root.add_theme_constant_override("separation", SECTION_GAP)
	_list_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_list_root)

	if _docs.is_empty():
		_list_root.add_child(_note(NO_DOCS_LINE))
		return

	_filter = LineEdit.new()
	_filter.placeholder_text = FILTER_PLACEHOLDER
	_filter.clear_button_enabled = true
	_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	HudStyle.apply_line_edit(_filter)
	_filter.text_changed.connect(_apply_filter)
	_list_root.add_child(_filter)

	var current_group := ""
	var box: VBoxContainer = null
	for doc in _docs:
		var group := String(doc["group"])
		if group != current_group:
			current_group = group
			var head := Label.new()
			head.text = group.to_upper()
			head.add_theme_font_size_override("font_size", EYEBROW_SIZE)
			head.add_theme_color_override("font_color", HudStyle.INK_DIM)
			_list_root.add_child(head)
			_group_heads[group] = head
			box = VBoxContainer.new()
			box.add_theme_constant_override("separation", LIST_GAP)
			_list_root.add_child(box)
		var b := Button.new()
		var external := bool(doc.get("external", false))
		b.text = String(doc["title"]) + (EXTERNAL_SUFFIX if external else "")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(b, "ghost")
		b.pressed.connect(open_doc.bind(doc))
		box.add_child(b)
		_entry_rows.append({
			"button": b, "group": group,
			"search": (String(doc["title"]) + " " + String(doc["path"]).get_file()).to_lower(),
		})
	_empty_note = _note(NO_MATCH_LINE)
	_empty_note.visible = false
	_list_root.add_child(_empty_note)


func _apply_filter(text: String) -> void:
	var needle := text.strip_edges().to_lower()
	var shown_groups := {}
	var any := false
	for row in _entry_rows:
		var hit: bool = needle == "" or String(row["search"]).contains(needle)
		(row["button"] as Button).visible = hit
		if hit:
			shown_groups[row["group"]] = true
			any = true
	for group in _group_heads:
		(_group_heads[group] as Label).visible = shown_groups.has(group)
	_empty_note.visible = not any


# ---- the reader --------------------------------------------------------------------------------

func _build_reader() -> void:
	_reader_root = VBoxContainer.new()
	_reader_root.add_theme_constant_override("separation", SECTION_GAP)
	_reader_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reader_root.visible = false
	add_child(_reader_root)

	_doc_title = Label.new()
	_doc_title.add_theme_font_size_override("font_size", TITLE_SIZE)
	_doc_title.add_theme_color_override("font_color", HudStyle.INK)
	_doc_title.clip_text = true
	_reader_root.add_child(_doc_title)

	_reader_root.add_child(_nav_row(true))

	_body = RichTextLabel.new()
	_body.bbcode_enabled = true
	_body.fit_content = true
	_body.scroll_active = false
	_body.selection_enabled = true
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_font_size_override("normal_font_size", BODY_SIZE)
	_body.add_theme_font_size_override("bold_font_size", BODY_SIZE)
	_body.add_theme_font_size_override("italics_font_size", BODY_SIZE)
	_body.add_theme_font_size_override("mono_font_size", BODY_SIZE - 1)
	_body.add_theme_color_override("default_color", HudStyle.INK_DIM)
	_mono = SystemFont.new()
	_mono.font_names = PackedStringArray(MONO_FONT_NAMES)
	_body.add_theme_font_override("mono_font", _mono)
	_body.meta_clicked.connect(_on_meta_clicked)
	_reader_root.add_child(_body)

	_reader_root.add_child(_nav_row(false))


## The nav strip, built twice (above and below the text): a long section scrolls its top controls away,
## and a reader who has reached the end should not have to scroll back to turn the page.
func _nav_row(with_outline: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", NAV_GAP)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if with_outline:
		var back_button := Button.new()
		back_button.text = BACK_LABEL
		HudStyle.apply_button(back_button, "ghost")
		back_button.pressed.connect(show_list)
		row.add_child(back_button)
		_outline = OptionButton.new()
		_outline.focus_mode = Control.FOCUS_NONE
		_outline.fit_to_longest_item = false
		_outline.clip_text = true
		_outline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_option_button(_outline)
		_outline.item_selected.connect(open_section)
		row.add_child(_outline)
	else:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(spacer)
	var prev := Button.new()
	prev.text = PREV_LABEL
	HudStyle.apply_button(prev, "ghost")
	prev.pressed.connect(func() -> void: open_section(_index - 1))
	row.add_child(prev)
	_prev_buttons.append(prev)
	var pos := Label.new()
	pos.add_theme_font_size_override("font_size", NOTE_SIZE)
	pos.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	row.add_child(pos)
	_position_labels.append(pos)
	var next := Button.new()
	next.text = NEXT_LABEL
	HudStyle.apply_button(next, "ghost")
	next.pressed.connect(func() -> void: open_section(_index + 1))
	row.add_child(next)
	_next_buttons.append(next)
	return row


func _fill_outline() -> void:
	_outline.clear()
	for k in _sections.size():
		_outline.add_item(String((_sections[k] as Dictionary)["title"]), k)


# ---- links -------------------------------------------------------------------------------------

func _on_meta_clicked(meta: Variant) -> void:
	var target := String(meta)
	var lower := target.to_lower()
	if lower.begins_with("http://") or lower.begins_with("https://"):
		OS.shell_open(target)
		return
	if target.begins_with("#"):
		var at := section_for_anchor(target.substr(1).to_lower())
		if at >= 0:
			open_section(at)
		return
	var doc: Variant = ManualLibrary.resolve_link(_docs, String(_doc.get("path", "")), target)
	if doc is Dictionary:
		open_doc(doc as Dictionary, 0, ManualLibrary.link_anchor(target).to_lower())
	# Anything else (an unknown scheme, a path outside the list) does nothing: a dead link is better
	# than handing an arbitrary string to the OS.


func _open_external(doc: Dictionary) -> void:
	OS.shell_open(String(doc.get("external_uri", doc.get("path", ""))))


# ---- small ------------------------------------------------------------------------------------

func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", BODY_SIZE)
	l.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	return l


func _scroll_to_top() -> void:
	var node: Node = get_parent()
	while node != null:
		if node is ScrollContainer:
			(node as ScrollContainer).scroll_vertical = SCROLL_TOP
			return
		node = node.get_parent()
