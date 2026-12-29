class_name StoreWearingGoods
extends Control

## **THE GOODS WEARING OUT, as their art** (#1077): a row of marks that shows as many as fit the width it is given, then `+N` for the
## rest. It lays its children out by hand (a plain `Control`, minimum width 0), so a long list never widens the dock; it re-fits on every
## resize. Each mark carries `HudStoresVocab.WEARING_GOOD_META` (the good's id) and a hover with the good's name and how many lie in the open.

var _goods: Array = []
var _ink := Color.WHITE
var _marks: Array[Control] = []
var _more: Label = null

## `goods`: `[{good, tip}]`, most wear first.
func setup(goods: Array, ink: Color) -> void:
	_goods = goods
	_ink = ink
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	custom_minimum_size = Vector2(0.0, HudStoresVocab.CELL_ICON_SIZE)
	clip_contents = true
	for entry in goods:
		var mark := _mark(entry as Dictionary)
		_marks.append(mark)
		add_child(mark)
	_more = Label.new()
	_more.add_theme_font_size_override("font_size", HudStoresVocab.SMALL_FONT_SIZE)
	_more.add_theme_color_override("font_color", ink)
	_more.set_meta(HudStoresVocab.WEARING_MORE_META, true)
	_more.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_more)
	resized.connect(_fit)
	_fit.call_deferred()

func _mark(entry: Dictionary) -> Control:
	var side := HudStoresVocab.CELL_ICON_SIZE
	var texture := ProductionWidgets.icon_for(String(entry["good"]))
	var mark: Control
	if texture != null:
		var rect := TextureRect.new()
		rect.texture = texture
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark = rect
	else:
		# A good with no art stays a name's first letter, so it is still one mark per good.
		var label := Label.new()
		label.text = String(entry["good"]).substr(0, 1).to_upper()
		label.add_theme_font_size_override("font_size", HudStoresVocab.SMALL_FONT_SIZE)
		label.add_theme_color_override("font_color", _ink)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mark = label
	mark.size = Vector2(side, side)
	mark.custom_minimum_size = Vector2(side, side)
	mark.mouse_filter = Control.MOUSE_FILTER_STOP
	mark.tooltip_text = String(entry["tip"])
	mark.set_meta(HudStoresVocab.WEARING_GOOD_META, String(entry["good"]))
	return mark

## How many marks are showing, after the last fit.
func shown_count() -> int:
	return _marks.filter(func(m: Control) -> bool: return m.visible).size()

func more_text() -> String:
	return _more.text if _more != null and _more.visible else ""

func _fit() -> void:
	if _more == null:
		return
	var side := HudStoresVocab.CELL_ICON_SIZE
	var step := side + HudStoresVocab.WEARING_GOOD_GAP
	var font := ThemeDB.fallback_font
	var total := _marks.size()
	# Every mark if they all fit; otherwise as many as leave room for the `+N` beside them.
	var fit := int(floorf((size.x + HudStoresVocab.WEARING_GOOD_GAP) / step))
	var shown := total
	if fit < total:
		shown = 0
		for count in range(total, -1, -1):
			var more_w := font.get_string_size(HudStoresVocab.WEARING_MORE_CELL_FORMAT % (total - count), HORIZONTAL_ALIGNMENT_LEFT, -1.0,
				HudStoresVocab.SMALL_FONT_SIZE).x
			if float(count) * step + more_w <= size.x:
				shown = count
				break
	for index in total:
		var mark := _marks[index]
		mark.visible = index < shown
		mark.position = Vector2(float(index) * step, (size.y - side) * 0.5)
	_more.visible = shown < total
	if _more.visible:
		_more.text = HudStoresVocab.WEARING_MORE_CELL_FORMAT % (total - shown)
		_more.position = Vector2(float(shown) * step, (size.y - _more.get_minimum_size().y) * 0.5)
