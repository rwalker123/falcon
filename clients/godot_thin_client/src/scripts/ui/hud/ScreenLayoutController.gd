class_name ScreenLayoutController
extends RefCounted

## **The live screen layout.** Gathers what `ScreenLayout.compute` needs (the canvas, the reserved edges,
## the events' height, the corner's size, whether the bottom panel is open), applies the corner and the
## events pane, and says when the rects changed. A surface reads `rect(key)`; nothing else computes one.
## Inputs coalesce into one pass a frame.

signal layout_changed
## Something asked for the big view, naming itself (`&""` for a job or a form).
signal big_claimed(holder: StringName)
## The detail card has just opened, which may cover the selected hex.
signal card_opened
signal card_closed
## A stage screen came or went: the bottom panel hides while one is showing.
signal panel_allowed_changed(allowed: bool)
## The word `Map` was pressed, in the small layout.
signal map_wanted
## Something that needs the screen came up while the map view was open.
signal map_view_close_wanted
## The map view opened or closed.
signal map_view_changed(open: bool)
## The ✕ beside the overlay's name, in the small layout.
signal map_overlay_cleared

## The pane behind the collapsed events.
const EVENTS_PANE := &"events"
## The pane behind the small map and the orb.
const CORNER_PANE := &"corner"
const BIG_PANE := &"big"
const LIST_PANE := &"list"
const MAP_WORD := "Map"
## The word's distance in from the corner's edge.
const MAP_LINK_INSET := 24.0
const CORNER_COVER_MARGIN := 8.0

var _host: CanvasLayer = null
var _glass: GlassLayer = null
var _corner: Control = null
## The small map's corner, which the small layout hides while the panel is open.
var _nav: Control = null
## `Map`, above the orb, where the small map is put away; pressing it opens the map view.
var _map_link: Button = null
## While an overlay is on, `Map` reads as its name and this takes it off.
var _map_clear: Button = null
## The map view is up: its panel stands at the list's place and only the orb keeps the corner.
var _map_view_open := false
var _turn: Control = null
## The stage screen showing has no room beside the small map, which hides until it goes.
var _map_yields := false
## id -> {edge, size}: every edge a docked surface takes from the screen, overlaid on the HUD or not.
var _reservations: Dictionary = {}
var _events_height := 0.0
var _events_glass := false
var _card_shown := false
## The player's own open state of the card, which a stage screen hiding it does not change.
var _card_asked := false
var _panel_open := false
## The panel shows what needs the player, over whatever is selected.
var _need_open := false
var _big_open := false
## Who holds it: a listing view names itself, the views of what is picked do not.
var _big_holder: StringName = &""
var _list_open := false
## The px the big view's content asks for, 0 for all the room; its foot stays where it is.
var _big_height := 0.0
var _big_room := Rect2()
var _panel_columns := true
var _panel_job := false
## The subject is our own band's row, which takes a wider panel.
var _panel_band := false
## The width the panel's row would take in one piece.
var _panel_want := 0.0
var _stage_showing := false
var _rects: Dictionary = {}
var _queued := false

## The glass goes in first, so everything else in the HUD layer draws over it.
func setup(host: CanvasLayer, corner: Control, nav: Control, turn: Control) -> void:
	_host = host
	_corner = corner
	_nav = nav
	_turn = turn
	_glass = GlassLayer.new()
	_glass.name = "Glass"
	_host.add_child(_glass)
	_host.move_child(_glass, 0)
	_map_link = LookStyle.link(MAP_WORD, Callable(), LookStyle.LINK_SIZE)
	_map_link.name = "MapLink"
	_map_link.focus_mode = Control.FOCUS_NONE
	_map_link.visible = false
	_map_link.pressed.connect(func() -> void: map_wanted.emit())
	_host.add_child(_map_link)
	_map_clear = LookStyle.close_button(func() -> void: map_overlay_cleared.emit())
	_map_clear.name = "MapLinkClear"
	_map_clear.focus_mode = Control.FOCUS_NONE
	_map_clear.tooltip_text = HudMapViewVocab.CLEAR_TIP
	_map_clear.visible = false
	_host.add_child(_map_clear)
	_corner.minimum_size_changed.connect(request)
	_corner.visibility_changed.connect(request)
	_host.get_viewport().size_changed.connect(request)
	apply_now()

func set_reservation(id: StringName, edge: int, size: float) -> void:
	if size <= 0.0:
		if not _reservations.erase(id):
			return
	else:
		var held: Dictionary = _reservations.get(id, {})
		if int(held.get("edge", -1)) == edge and is_equal_approx(float(held.get("size", 0.0)), size):
			return
		_reservations[id] = {"edge": edge, "size": size}
	request()

## `height` is how far the events draw down from the top of the room; `glass` is whether they stand on a
## pane (the collapsed rows do, the open log has its own backing).
func set_events(height: float, glass: bool) -> void:
	if is_equal_approx(height, _events_height) and glass == _events_glass:
		return
	_events_height = height
	_events_glass = glass
	request()

## The work list stands on the left, or does not.
func set_list_open(open: bool) -> void:
	if open == _list_open:
		return
	_list_open = open
	apply_now()


func set_panel_open(open: bool) -> void:
	if open == _panel_open:
		return
	_panel_open = open
	request()

func set_need_open(open: bool) -> void:
	if open == _need_open:
		return
	_need_open = open
	apply_now()


func need_open() -> bool:
	return _need_open


## Whether the panel's subject has columns: without any it is only its heading strip. A `job`'s pictures
## take a taller text block.
func set_panel_width(want: float) -> void:
	if is_equal_approx(want, _panel_want):
		return
	_panel_want = want
	apply_now()


func set_panel_columns(columns: bool, job: bool = false, band: bool = false) -> void:
	if columns == _panel_columns and job == _panel_job and band == _panel_band:
		return
	_panel_columns = columns
	_panel_job = job
	_panel_band = band
	request()

## The detail card stands at the left of the room.
## `shown` is whether it is drawn, `asked` whether the player has it open: `card_opened` / `card_closed`
## speak of the second alone.
## The big view: the panel, the card and the events give way to it. Opening one closes the map view, even
## where another was already waiting behind it. `holder` names a listing of everything; a job's names none.
func set_big_open(open: bool, holder: StringName = &"") -> void:
	if open:
		big_claimed.emit(holder)
		_big_holder = holder
	var changed := open != _big_open
	_big_open = open
	# Asked for before the map view goes: the layout that goes with it must find the big view wanted.
	if open and _map_view_open:
		map_view_close_wanted.emit()
	if changed:
		apply_now()


## Open and in sight: a stage screen or the map view parks it.
func big_open() -> bool:
	return _big_open and not _stage_showing and not _map_view_open


## A listing of everything is up: the card of what is picked has no place over it.
func listing_open() -> bool:
	return big_open() and _big_holder != &""


## Whether anything holds the big view, drawn or stood aside for the stage.
func big_asked() -> bool:
	return _big_open


## The most the big view may take, whatever it asks for.
func big_room() -> Rect2:
	return _big_room


func set_big_height(height: float) -> void:
	if is_equal_approx(height, _big_height):
		return
	_big_height = height
	apply_now()


func set_card_shown(shown: bool, asked: bool) -> void:
	if asked != _card_asked:
		_card_asked = asked
		if asked:
			card_opened.emit()
		else:
			card_closed.emit()
	if shown == _card_shown:
		return
	_card_shown = shown
	request()

func set_map_view_open(open: bool) -> void:
	if open == _map_view_open:
		return
	_map_view_open = open
	panel_allowed_changed.emit(panel_allowed())
	map_view_changed.emit(open)
	apply_now()


func map_view_open() -> bool:
	return _map_view_open


## The painted overlay's short name, `""` with none.
func set_map_overlay(label: String) -> void:
	var word := label if label != "" else MAP_WORD
	if word == _map_link.text:
		return
	_map_link.text = word
	apply_now()


## While a command is being aimed the map view is not offered.
func set_aiming(aiming: bool) -> void:
	LookStyle.set_link_enabled(_map_link, not aiming, HudMapViewVocab.AIMING_REASON)


func stage_showing() -> bool:
	return _stage_showing


func set_stage_showing(showing: bool) -> void:
	if showing == _stage_showing:
		return
	_stage_showing = showing
	if showing and _map_view_open:
		map_view_close_wanted.emit()
	panel_allowed_changed.emit(panel_allowed())
	request()

## False while a stage screen or the map view is showing: the panel, its pane and the detail card hide.
func panel_allowed() -> bool:
	return not _stage_showing and not _map_view_open

## The panel is up: asked for, and no stage screen over it.
func panel_shown() -> bool:
	return (_panel_open or _need_open) and panel_allowed()

## The panel is drawn: up, and not given up to a card that needs the whole room.
func panel_drawn() -> bool:
	return panel_shown() and not card_fills() and not big_open()

func card_shown() -> bool:
	return _card_shown

func card_fills() -> bool:
	return bool(_rects.get(ScreenLayout.CARD_FILLS, false))

func card_over_events() -> bool:
	return bool(_rects.get(ScreenLayout.CARD_OVER_EVENTS, false))

## `room` cut so a stage screen keeps off the corner: beside the small map while that leaves a wide
## surface, otherwise above the turn orb alone, with the small map hidden while the screen shows.
func stage_cut(room_rect: Rect2) -> Rect2:
	var corner := rect(ScreenLayout.CORNER)
	var yields := false
	var cut := room_rect
	if _corner.visible and corner.has_area():
		var nav := _nav.get_combined_minimum_size()
		var turn := _turn.get_combined_minimum_size()
		var stand := Vector2(maxf(nav.x, turn.x), nav.y + turn.y)
		if room_rect.intersects(Rect2(corner.end - stand, stand)):
			var beside := corner.end.x - stand.x - room_rect.position.x
			if beside >= HudStageVocab.BESIDE_MAP_MIN_WIDTH:
				cut.size.x = beside
			else:
				yields = true
				cut.size.y = maxf(corner.end.y - turn.y - room_rect.position.y, 0.0)
	if yields != _map_yields:
		_map_yields = yields
		request()
	return cut

## How far in from a surface's left edge its words start.
func lead() -> float:
	return float(_rects.get(ScreenLayout.LEAD, ScreenLayout.text_inset(false)))

func events_height() -> float:
	return _events_height

func rect(key: String) -> Rect2:
	return _rects.get(key, Rect2())

func is_small() -> bool:
	return bool(_rects.get(ScreenLayout.SMALL, false))

## The part of the panel that hides the map and takes the mouse: the heading line down. Empty when closed.
func panel_solid_rect() -> Rect2:
	if not panel_drawn():
		return Rect2()
	var panel := rect(ScreenLayout.PANEL)
	var top := rect(ScreenLayout.PANEL_TEXT).position.y
	return Rect2(panel.position.x, top, panel.size.x, panel.end.y - top)

## The events rows as drawn. Empty while they are hidden.
func events_rect() -> Rect2:
	return rect(ScreenLayout.EVENTS) if _events_height > 0.0 else Rect2()

## The parts that hide a hex from the map: the events with their fading foot, the panel's words and the
## open detail card.
func covered_rects() -> Array[Rect2]:
	if _map_view_open:
		return [rect(ScreenLayout.LIST_SOLID), _corner_solid_rect()]
	var events := events_rect()
	if events.has_area() and _events_glass:
		events.size.y += GlassLayer.EVENTS_FOOT
	if card_over_events():
		events = Rect2()
	var card := rect(ScreenLayout.SHEET) if _card_shown else Rect2()
	var panel := rect(ScreenLayout.PANEL_HIDES) if panel_drawn() else Rect2()
	if big_open():
		events = Rect2()
		card = Rect2()
		panel = rect(ScreenLayout.BIG)
	var list := Rect2() if big_open() else rect(ScreenLayout.LIST_SOLID)
	return [list, events, panel, card, _corner_solid_rect()]

## The solid part of the corner's glass, and a little around it: its faded lead hides no hex.
func _corner_solid_rect() -> Rect2:
	if not _corner_pane_rect().has_area():
		return Rect2()
	var from := rect(ScreenLayout.CORNER).position - Vector2.ONE * CORNER_COVER_MARGIN
	return Rect2(from, rect(ScreenLayout.ROOM).end - from)

## The bottom panel's glass: solid under all of its words, and to its own edge where a docked panel
## stands against that edge.
func panel_fades() -> Dictionary:
	var panel := rect(ScreenLayout.PANEL)
	var text := rect(ScreenLayout.PANEL_TEXT)
	var room := rect(ScreenLayout.ROOM)
	var wide := maxf(panel.size.x, 1.0)
	var canvas := _host.get_viewport().get_visible_rect().size
	var against_left := room.position.x > 0.0
	var against_right := room.end.x < canvas.x and is_equal_approx(panel.end.x, room.end.x)
	return GlassLayer.bottom_panel_fades((text.position.x - panel.position.x) / wide,
		(text.end.x - panel.position.x) / wide, (text.position.y - panel.position.y) / maxf(panel.size.y, 1.0),
		against_left, against_right)

func glass() -> GlassLayer:
	return _glass

func request() -> void:
	if _queued:
		return
	_queued = true
	apply_now.call_deferred()

func apply_now() -> void:
	_queued = false
	if _host == null or not _host.is_inside_tree():
		return
	var canvas := _host.get_viewport().get_visible_rect().size
	var insets := {}
	for reservation: Dictionary in _reservations.values():
		var edge := int(reservation["edge"])
		insets[edge] = float(insets.get(edge, 0.0)) + float(reservation["size"])
	var nav := Vector2.ZERO
	if _corner.visible and not (_stage_showing and _map_yields) and not _map_view_open:
		nav = _nav.get_combined_minimum_size()
	var turn := Vector2.ZERO
	if _corner.visible:
		turn = _turn.get_combined_minimum_size()
	var rects := ScreenLayout.compose(canvas, insets, _events_height, nav, turn,
		_corner.get_theme_constant("separation"), _map_word_size(),
		panel_shown(), _card_shown and not _map_view_open, _panel_columns or _need_open,
		GlassLayer.EVENTS_FOOT if _events_glass else 0.0,
		big_open(), _panel_job and not _need_open, _panel_band and not _need_open,
		0.0 if _need_open else _panel_want, _list_open or _map_view_open)
	_big_room = rects[ScreenLayout.BIG]
	if _big_height > 0.0 and _big_room.size.y > _big_height:
		rects[ScreenLayout.BIG] = Rect2(_big_room.position.x, _big_room.end.y - _big_height,
			_big_room.size.x, _big_height)
	var offered := bool(rects[ScreenLayout.MAP_OFFERED]) and not _map_view_open
	_nav.visible = bool(rects[ScreenLayout.NAV_SHOWN])
	_map_link.visible = offered
	_map_clear.visible = offered and _map_link.text != MAP_WORD
	_apply_big(bool(rects[ScreenLayout.SMALL]))
	var link_size := _map_word_size() if offered else Vector2.ZERO
	var stand := rects[ScreenLayout.CORNER] as Rect2
	_corner.position = stand.position + Vector2(0.0, link_size.y)
	_corner.size = stand.size - Vector2(0.0, link_size.y)
	_map_link.position = Vector2(stand.end.x - link_size.x - MAP_LINK_INSET, stand.position.y)
	_map_link.size = Vector2(_map_link.get_combined_minimum_size().x, link_size.y)
	_map_clear.position = _map_link.position + Vector2(_map_link.size.x, 0.0)
	_map_clear.size = Vector2(_map_clear.get_combined_minimum_size().x, link_size.y)
	_rects = rects
	_hold_wheel()
	_apply_list_pane()
	_apply_events_pane()
	_apply_corner_pane()
	_apply_big_pane()
	layout_changed.emit()

## The word's room: the word, and the ✕ while it is an overlay's name.
func _map_word_size() -> Vector2:
	var word := _map_link.get_combined_minimum_size()
	if _map_link.text == MAP_WORD:
		return word
	var clear := _map_clear.get_combined_minimum_size()
	return Vector2(word.x + clear.x, maxf(word.y, clear.y))


## A wheel over the small map, its rail or the orb stops there: it does not zoom the map under the corner.
## Read at every pass, since the small map is added after `setup`.
func _hold_wheel() -> void:
	for root: Control in [_nav, _turn]:
		for node: Node in [root] + root.find_children("*", "Control", true, false):
			(node as Control).mouse_force_pass_scroll_events = false

## The pane runs from the room's bottom right corner, solid from the corner's own top left.
func _apply_corner_pane() -> void:
	var pane := _corner_pane_rect()
	if not pane.has_area():
		_glass.clear_pane(CORNER_PANE)
		return
	_glass.set_pane(CORNER_PANE, pane, GlassLayer.corner_fades())

func _corner_pane_rect() -> Rect2:
	var stand := rect(ScreenLayout.CORNER)
	if _corner == null or not _corner.visible or not stand.has_area():
		return Rect2()
	var end := rect(ScreenLayout.ROOM).end
	var pane_size := (end - stand.position) / (Vector2.ONE - GlassLayer.CORNER_LEAD)
	return Rect2(end - pane_size, pane_size)


## The big view's columns (`ScreenLayout.big_fit`), `{}` while it is shut.
func big_fit() -> Dictionary:
	return _rects.get(ScreenLayout.BIG_FIT, {})


## The small layout has no corner under the big view.
func _apply_big(small: bool) -> void:
	var hide := big_open() and small
	_turn.modulate.a = 0.0 if hide else 1.0
	_turn.process_mode = Node.PROCESS_MODE_DISABLED if hide else Node.PROCESS_MODE_INHERIT


## The list's glass: solid to its words' edge, faded over the map after it. A big view covers it.
func _apply_list_pane() -> void:
	var pane := rect(ScreenLayout.LIST)
	if not pane.has_area() or big_open():
		_glass.clear_pane(LIST_PANE)
		return
	_glass.set_pane(LIST_PANE, pane,
		GlassLayer.side_fades(pane.size, pane.size.x - rect(ScreenLayout.LIST_SOLID).size.x))


func _apply_big_pane() -> void:
	var pane := rect(ScreenLayout.BIG)
	if not big_open() or not pane.has_area():
		_glass.clear_pane(BIG_PANE)
		return
	var fade := float(big_fit()[ScreenLayout.FIT_FADE])
	# The fade is added above the view, as far as its room goes: a view filling its room ends hard.
	var head := clampf(pane.position.y - _big_room.position.y, 0.0, GlassLayer.BIG_HEAD)
	pane = pane.grow_side(SIDE_TOP, head)
	_glass.set_pane(BIG_PANE, pane, GlassLayer.side_fades(pane.size, fade, head), GlassLayer.BIG_OPACITY)


func _apply_events_pane() -> void:
	var rows := events_rect()
	if rows.size.y <= 0.0 or not _events_glass or card_over_events() or big_open() or _map_view_open:
		_glass.clear_pane(EVENTS_PANE)
		return
	var pane := Rect2(rows.position, rows.size + Vector2(0.0, GlassLayer.EVENTS_FOOT))
	_glass.set_pane(EVENTS_PANE, pane,
		GlassLayer.events_fades(pane.size, lead()))
