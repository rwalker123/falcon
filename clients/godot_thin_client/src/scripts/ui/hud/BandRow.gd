class_name BandRow
extends Control

## **Our own band's row**: a person for each kind of work with its count and one word, paged where they do
## not all fit (a `ThingsRow`), and food and morale at the right end, each its figure over its words with
## its picture beside. It draws the model and reports presses and which group is looked at.

signal pressed(action: Dictionary, source: Control)
signal looked(kind_id: String, on: bool)

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

var _groups: ThingsRow = null
var _stats: Control = null
var _looked := ""
var _pager_at := Vector2.ZERO


func _init() -> void:
	name = "BandRow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_groups = ThingsRow.new()
	_groups.name = "Groups"
	_groups.pressed.connect(func(action: Dictionary, source: Control) -> void: pressed.emit(action, source))
	_groups.looked.connect(_on_looked)
	add_child(_groups)
	_stats = Control.new()
	_stats.name = "Stats"
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stats)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_on_looked(_looked, false))


func _on_looked(id: String, on: bool) -> void:
	if on:
		_looked = id
		looked.emit(id, true)
	elif _looked == id and id != "":
		_looked = ""
		looked.emit(id, false)


## Lays `groups` and `stats` into `width` px, the captions `words` px high; answers `{page, pages}` of the
## groups. A group marked `last` keeps its place at the end of every page; the others page. Before paging,
## the figures shrink.
func show_band(groups: Array, stats: Dictionary, page: int, width: float, words: int) -> Dictionary:
	var stat_items := _stat_items(stats)
	var items: Array = []
	var last: Array = []
	for group: Dictionary in groups:
		var item := {"id": group["id"], "name": "", "figure": group["figure"], "side": group["word"],
			"art": group["art"], "action": group["action"], "tooltip": group["tooltip"],
			"lit": group["pinned"], "danger_figure": group.get("falling", false), "caption_size": words}
		(last if group.get("last", false) else items).append(item)
	var narrow := width < V.THINGS_WIDE_FROM
	var stats_wide := _set_stats(stat_items, ThingsRow.art_height(narrow))
	var room := width - stats_wide - (V.BAND_STAT_GAP if stats_wide > 0.0 else 0.0)
	var pages := _pages_of(items, last, narrow, room)
	if pages.size() > 1 and not narrow:
		var small_pages := _pages_of(items, last, true, room)
		if small_pages.size() == 1:
			narrow = true
			pages = small_pages
			stats_wide = _set_stats(stat_items, ThingsRow.art_height(narrow))
	if pages.size() > 1:
		pages = _pages_of(items, last, narrow, room - V.THINGS_PAGER_WIDTH)
	_stats.position = Vector2(width - stats_wide, 0.0)
	var shown := clampi(page, 0, maxi(pages.size() - 1, 0))
	var on_page: Array = (pages[shown] if not pages.is_empty() else []) + last
	_groups.show_things(on_page, narrow, ThingsRow.row_width(on_page, narrow), false)
	# A group the page left behind is no longer looked at.
	if _looked != "" and not on_page.any(func(item: Dictionary) -> bool: return item["id"] == _looked):
		_on_looked(_looked, false)
	size = Vector2(width, _groups.size.y)
	_pager_at = Vector2(room - V.THINGS_PAGER_WIDTH, ThingsRow.art_height(narrow) * 0.5)
	return {"page": shown, "pages": maxi(pages.size(), 1)}


## `items` in pages of `room` px, each page keeping room for `last`.
static func _pages_of(items: Array, last: Array, narrow: bool, room: float) -> Array:
	var kept := ThingsRow.row_width(last, narrow) + (V.THING_GAP if not last.is_empty() else 0.0)
	return ThingsRow.pages(items, narrow, room - kept)


## Where the pager stands, in this row's frame.
func pager_at() -> Vector2:
	return _pager_at


func group_buttons() -> Array:
	return _groups.things()


func stat_figures() -> Array:
	return _stats.get_children().filter(func(stat: Stat) -> bool: return stat.visible)


## Stand the stats side by side, as tall as a group's picture; answers their width.
func _set_stats(items: Array, art_tall: float) -> float:
	while _stats.get_child_count() < items.size():
		_stats.add_child(Stat.new())
	var at := 0.0
	for index in _stats.get_child_count():
		var stat := _stats.get_child(index) as Stat
		stat.visible = index < items.size()
		if not stat.visible:
			continue
		at += V.BAND_STATS_BETWEEN if at > 0.0 else 0.0
		stat.position = Vector2(at, 0.0)
		at += stat.show_item(items[index], art_tall)
	return at


static func _stat_items(stats: Dictionary) -> Array:
	if stats.is_empty():
		return []
	var food: Dictionary = stats["food"]
	var morale: Dictionary = stats["morale"]
	var trend := String(morale["trend"])
	return [
		{"id": "food", "figure": food["words"], "side": V.OF_FOOD,
			"art": HudObjectVocab.GOODS_FOOD, "danger_figure": food["critical"], "tooltip": V.FOOD},
		{"id": "morale", "figure": morale["words"],
			"side": V.MORALE_SIDE if trend == "" else V.MORALE_TREND % trend, "art": "",
			"danger_figure": morale["critical"], "tooltip": V.MORALE},
	]


## One figure over its words, the picture to their left where it has one.
class Stat:
	extends Control

	var item: Dictionary = {}
	var _picture: ObjectPicture = null
	var _figure: Label = null
	var _side: Label = null

	func _init() -> void:
		_picture = ObjectPicture.new()
		add_child(_picture)
		_figure = LookStyle.text(LookStyle.FIGURE_SIZE)
		_figure.add_theme_font_override("font", LookStyle.strong_font())
		add_child(_figure)
		_side = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
		add_child(_side)

	## Draws `data` `tall` px high; answers its width.
	func show_item(data: Dictionary, tall: float) -> float:
		item = data
		name = "Stat_%s" % String(data["id"])
		tooltip_text = String(data["tooltip"])
		var art := String(data["art"])
		# The picture is no taller than the figure and its words.
		var art_tall := minf(tall, V.BAND_STAT_FIGURE_ROW + V.THING_CAPTION_ROW)
		var art_wide := ObjectPicture.width_for(art, art_tall, V.THING_ART_MOST) if art != "" else 0.0
		_picture.visible = art != ""
		_picture.position = Vector2(0.0, (tall - art_tall) * 0.5)
		_picture.show_art(art, Vector2(art_wide, art_tall))
		_figure.text = String(data["figure"])
		_figure.add_theme_color_override("font_color",
			LookStyle.DANGER if bool(data["danger_figure"]) else LookStyle.INK)
		_side.text = String(data["side"])
		var left := art_wide + V.BAND_STAT_ART_GAP if art != "" else 0.0
		var top := (tall - V.BAND_STAT_FIGURE_ROW - V.THING_CAPTION_ROW) * 0.5
		var wide := 0.0
		for label: Label in [_figure, _side]:
			label.size = label.get_minimum_size()
			wide = maxf(wide, label.size.x)
		_figure.position = Vector2(left, top)
		_side.position = Vector2(left, top + V.BAND_STAT_FIGURE_ROW)
		size = Vector2(left + wide, tall)
		accessibility_name = "%s %s" % [_figure.text, _side.text]
		return size.x
