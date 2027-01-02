class_name ListPageNames
extends HBoxContainer

## **The list's page names**, words alone, the open one on the light wash. What a page is waiting on is
## its name's hover, and a page with something in real danger has its name in red.

signal picked(page: StringName)

const NAME_FORMAT := "Tab_%s"
const OPEN_META := &"list_page_open"
## Six names stand across the narrow list only at the smallest size the look allows.
const NARROW_SIZE := 18
const SIZE := 20

var _narrow := false
var _pages: Array[Dictionary] = []


func _init() -> void:
	name = "PageNames"
	add_theme_constant_override("separation", 0)
	theme = LookStyle.theme()


## `pages` is `{id, word, hover, danger, open}` in the order drawn.
func show_pages(pages: Array[Dictionary], narrow: bool) -> void:
	if pages == _pages and narrow == _narrow:
		return
	_pages = pages.duplicate(true)
	_narrow = narrow
	for child in get_children():
		remove_child(child)
		child.queue_free()
	for page in pages:
		add_child(_build(page))


func _build(page: Dictionary) -> Button:
	var id: StringName = page["id"]
	var open: bool = page["open"]
	var danger: bool = page["danger"]
	var button := LookStyle.link(String(page["word"]), Callable(), NARROW_SIZE if _narrow else SIZE)
	button.plain = true
	button.name = NAME_FORMAT % id
	button.set_meta(OPEN_META, open)
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = String(page["hover"])
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ink := LookStyle.DANGER if danger else (LookStyle.INK if open else LookStyle.QUIET)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, ink)
	if open:
		var wash := StyleBoxFlat.new()
		wash.bg_color = LookStyle.SELECTED_WASH
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			button.add_theme_stylebox_override(state, wash)
	# Deferred: the press rebuilds this row.
	button.pressed.connect(func() -> void: picked.emit.call_deferred(id))
	return button
