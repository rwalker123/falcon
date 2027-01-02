class_name EventLogController
extends RefCounted

## **All events, open or shut**: the ward filter, the chosen line and the pages. What is shown and on how
## many map lines is the dock's saved settings; a link is the dock's own.

signal opened
signal shut
signal place_wanted(x: int, y: int)

const V = preload("res://src/scripts/ui/hud/hud_event_log_vocab.gd")
const HOLDER := &"events"

var view: EventLogView = null
var _layout: ScreenLayoutController = null
var _labor: HudBandLaborState = null
var _dock: EventDockPanel = null
var _open := false
var _ward := 0
var _chosen := ""
var _page := 0
var _detail_page := 0
var _queued := false
## The newest turn drawn, so the page follows the chosen line when another arrives.
var _newest := 0
var _learned := Callable()
var _clear := Callable()


## `parts` is `{hud, layout, labor, clear}`; `clear` puts away what else is open.
func setup(parts: Dictionary) -> void:
	_layout = parts["layout"]
	_labor = parts["labor"]
	_clear = parts["clear"]
	_learned = parts["learned"]
	view = EventLogView.new()
	(parts["hud"] as Node).add_child(view)
	view.closed.connect(close)
	view.paged.connect(func(page: int) -> void:
		_page = page
		_draw())
	view.detail_paged.connect(func(page: int) -> void:
		_detail_page = page
		_draw())
	view.picked.connect(func(key: String) -> void:
		_chosen = key
		_page = view.page()
		_detail_page = 0
		_draw())
	view.level_stepped.connect(_on_level)
	view.channel_toggled.connect(_on_channel)
	view.ward_stepped.connect(_on_ward)
	view.lines_stepped.connect(_on_lines)
	view.link_pressed.connect(_on_link)
	view.show_place.connect(func(tile: Vector2i) -> void:
		close()
		place_wanted.emit(tile.x, tile.y))
	_layout.layout_changed.connect(_on_layout)
	_layout.big_claimed.connect(func(holder: StringName) -> void:
		if holder != HOLDER and _open:
			_leave())


func bind(dock: EventDockPanel) -> void:
	if _dock == dock:
		return
	_dock = dock
	dock.all_events_requested.connect(open)
	dock.changed.connect(request_refresh)
	dock.knowledge_requested.connect(_learned)


## What the client works out for itself and the player is told once: a finished discovery.
func announce(rows: Array, turn: int) -> void:
	if _dock == null or rows.is_empty():
		return
	_dock.ingest_events(rows.map(func(row: Dictionary) -> Dictionary:
		return {"tick": turn, "kind": row["kind"], "faction": HudConst.PLAYER_FACTION_ID, "label": row["label"],
			"detail": row["detail"]}))


func is_open() -> bool:
	return _open


func open() -> void:
	if _dock == null:
		return
	_clear.call()
	_ward = 0
	_chosen = ""
	_page = 0
	_detail_page = 0
	view.forget()
	_newest = 0
	_open = true
	_layout.set_big_open(true, HOLDER)
	_layout.set_big_height(0.0)
	opened.emit()
	# Opening is what marks the alerts read.
	_dock.mark_read()
	refresh()


func close() -> void:
	if not _open:
		return
	_leave()
	_layout.set_big_open(false)


## A new world: nothing chosen in the old one is kept.
func reset_world_state() -> void:
	close()
	_ward = 0
	_chosen = ""
	_page = 0
	_detail_page = 0
	_newest = 0


func _leave() -> void:
	_open = false
	view.visible = false
	view.forget()
	shut.emit()


func request_refresh() -> void:
	if _queued or not _open:
		return
	_queued = true
	_run_queued.call_deferred()


func _run_queued() -> void:
	if _queued:
		refresh()


func refresh() -> void:
	_queued = false
	_draw()


func _bands_by_id() -> Dictionary:
	var out: Dictionary = {}
	for band: Dictionary in _labor.player_bands():
		out[int(band.get("band_id", HudConst.NO_BAND_ID))] = band
	return out


## band id -> the hex of every other people's band we know of.
func _known_places() -> Dictionary:
	var out: Dictionary = {}
	for known: Dictionary in _labor.known_foreign_bands():
		out[int(known["band_id"])] = known["tile"]
	return out


func _draw() -> void:
	if not _open:
		return
	var bands := _bands_by_id()
	if not bands.has(_ward):
		_ward = 0
	var ctx := EventLogModel.Context.new()
	ctx.words = _dock.words
	ctx.bands = bands
	ctx.known = _known_places()
	ctx.links_of = _dock.links_of
	ctx.all = _dock.events()
	ctx.ward = _ward
	var pool: Array[Dictionary] = _dock.visible_events().filter(
		func(event: Dictionary) -> bool: return _ward == 0 or EventLogModel.band_of(event) == _ward)
	var model := EventLogModel.build(pool, ctx, _chosen)
	if model.selected != null:
		_chosen = model.selected.key
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())
	var newest := 0 if model.turns.is_empty() else model.turns[0].tick
	if _newest > 0 and newest > _newest:
		view.follow_chosen()
	_newest = newest
	view.show_model(model, _controls(bands), _page, _detail_page)
	_page = view.page()
	# What is shown while the view is open has been read.
	if _dock.has_unread_alert():
		_dock.mark_read()


func _ward_words(bands: Dictionary) -> Array[String]:
	var wards := bands.values().any(func(band: Dictionary) -> bool: return TribeRoster.is_ward(band))
	var out: Array[String] = [V.ALL_WARDS if wards else V.ALL_BANDS]
	for id: int in bands:
		out.append(String(_dock.words.band_labels.get(str(id), HudFormat.band_name(bands[id]))))
	return out


func _controls(bands: Dictionary) -> Dictionary:
	var words := _ward_words(bands)
	var channels: Dictionary = {}
	for channel: String in HudEventVocab.CHANNEL_ORDER:
		channels[channel] = _dock.channel_enabled(channel)
	return {"level": String(HudEventVocab.DETAIL_FLOOR_LABELS[_dock.detail_level()]), "channels": channels,
		"ward": words[0 if _ward == 0 else bands.keys().find(_ward) + 1], "wards": words,
		"lines": _dock.recent_count()}


func _on_layout() -> void:
	if not _open:
		return
	if not _layout.big_asked():
		_leave()
		return
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())


func _first_page() -> void:
	_page = 0
	_detail_page = 0


func _on_level(direction: int) -> void:
	var order := HudEventVocab.RUNG_ORDER
	_first_page()
	_dock.set_detail_level(String(order[posmod(order.find(_dock.detail_level()) + direction, order.size())]))
	refresh()


func _on_channel(channel: String) -> void:
	_first_page()
	_dock.set_channel_enabled(channel, not _dock.channel_enabled(channel))
	refresh()


func _on_ward(direction: int) -> void:
	var ids: Array = [0]
	ids.append_array(_bands_by_id().keys())
	_ward = ids[posmod(ids.find(_ward) + direction, ids.size())]
	_first_page()
	refresh()


func _on_lines(direction: int) -> void:
	_dock.set_recent_count(_dock.recent_count() + direction)
	refresh()


func _on_link(link: EventLinks.Link) -> void:
	if link.kind == EventLinks.KEEP:
		_dock.follow(link)
		refresh()
		return
	close()
	_dock.follow(link)
