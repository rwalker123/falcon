class_name WardsController
extends RefCounted

## **All wards / All bands, open or shut**: whose it is, the sort, the page, the picked line and the held
## order; its presses sent as the commands the ward's own page sends.

signal opened
signal shut
## The hex to light on the map, `V.LIT_NONE` for none.
signal lit(tile: Vector2i)

const V = preload("res://src/scripts/ui/hud/hud_wards_vocab.gd")
const Reads := preload("res://src/scripts/ui/hud/WardsReads.gd")
const Model := preload("res://src/scripts/ui/hud/WardsModel.gd")
const HOLDER := &"wards"

static var config_path_override := ""

var view: WardsView = null
var _layout: ScreenLayoutController = null
var _bandpanel: BandPanelController = null
var _labor: HudBandLaborState = null
var _worklist: WorkListController = null
var _panel: BandCityPanel = null
var _open := false
var _scope: Reads.Scope = null
var _governments: Array[Reads.Government] = []
var _order: Array[Model.Section] = []
var _sort := V.SORT_NEEDS
var _page := 0
var _selected := -1
var _held_focus: Dictionary = {}
## A focus stepped to and not yet sent: `{entity, dict, was, focus, token}`.
var _pending: Dictionary = {}
var _pending_step := 0
## The turn the order was made in.
var _turn := 0
var _turn_of := Callable()
var _queued := false
var _clear := Callable()


## `parts` is `{hud, layout, bandpanel, labor, worklist, clear, turn}`; `clear` puts away what else is open.
func setup(parts: Dictionary) -> void:
	_layout = parts["layout"]
	_bandpanel = parts["bandpanel"]
	_labor = parts["labor"]
	_worklist = parts["worklist"]
	_clear = parts["clear"]
	_turn_of = parts["turn"]
	view = WardsView.new()
	(parts["hud"] as Node).add_child(view)
	view.closed.connect(close)
	view.paged.connect(func(page: int) -> void:
		_page = page
		_draw())
	view.sorted.connect(_on_sort)
	view.picked.connect(_on_pick)
	view.opened.connect(_on_name)
	view.hovered.connect(_on_hover)
	view.focus_stepped.connect(_on_focus)
	view.unassign_pressed.connect(_on_unassign)
	view.name_sent.connect(_on_rename)
	_layout.layout_changed.connect(_on_layout)
	_layout.big_claimed.connect(func(holder: StringName) -> void:
		if holder != HOLDER and _open:
			_yield())


## The list whose head name opens the listing.
func bind(panel: BandCityPanel) -> void:
	if panel == _panel:
		return
	if _panel != null and is_instance_valid(_panel):
		_panel.listing_requested.disconnect(open)
		_panel.zones_set.disconnect(request_refresh)
	_panel = panel
	if panel != null:
		panel.listing_requested.connect(open)
		panel.zones_set.connect(request_refresh)


func is_open() -> bool:
	return _open


func sort() -> String:
	return _sort


## Opens over the list, on what the list's arrows step through.
func open() -> void:
	_clear.call()
	var subject := _bandpanel.list_subject()
	var bands: Array = subject.get("bands", [])
	var faction := bool(subject.get("faction", false)) or bands.is_empty()
	_scope = Reads.Scope.new() if faction else Reads.Scope.of_band(bands[0])
	_sort = _saved_sort()
	_page = 0
	_selected = -1
	_order = []
	_held_focus = {}
	_turn = int(_turn_of.call())
	view.forget()
	_open = true
	_layout.set_big_open(true, HOLDER)
	_layout.set_big_height(0.0)
	opened.emit()
	refresh()


## A new world: nothing of the old one is sent or kept.
func reset_world_state() -> void:
	_pending = {}
	close()
	_held_focus = {}
	_selected = -1
	_order = []
	_page = 0


func close() -> void:
	if not _open:
		return
	_send_focus()
	_open = false
	view.visible = false
	view.forget()
	lit.emit(V.LIT_NONE)
	shut.emit()
	_layout.set_big_open(false)


## Shut because another took the big view, which is left as that one set it.
func _yield() -> void:
	_send_focus()
	_open = false
	view.visible = false
	view.forget()
	lit.emit(V.LIT_NONE)
	shut.emit()


func request_refresh() -> void:
	if _queued or not _open:
		return
	_queued = true
	_run_queued.call_deferred()


func _run_queued() -> void:
	if _queued:
		refresh()


## The listing as the newest state has it, in the order held since it opened.
func refresh() -> void:
	_queued = false
	if not _open:
		return
	var bands := _labor.player_bands()
	_governments = Reads.governments(_worklist.context(), bands, _scope)
	if _governments.is_empty():
		close()
		return
	for government: Reads.Government in _governments:
		for entry: Reads.Entry in government.members:
			if _held_focus.has(entry.entity):
				entry.focus = int((_held_focus[entry.entity] as HeldPress).shown(entry.focus, bands))
			if entry.entity == _pending.get("entity", -1):
				entry.focus = int(_pending["focus"])
	# A new turn sorts and groups afresh; within one the lines stand still.
	var turn := int(_turn_of.call())
	if turn != _turn:
		_turn = turn
		_order = []
		view.follow_picked()
	_order = Model.order_of(_governments, _sort) if _order.is_empty() \
		else Model.keep_order(_order, _governments, _sort)
	_draw()


func _draw() -> void:
	if not _open:
		return
	var bare_names: Dictionary = {}
	for government: Reads.Government in _governments:
		bare_names[Model.key_of(government)] = government.bare_name
	_place()
	view.show_model(Model.build(_governments, _scope, _order, _sort, _selected), _page, bare_names)


func _place() -> void:
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())


func _on_layout() -> void:
	if not _open:
		return
	if not _layout.big_asked():
		_yield()
		return
	_place()


func _entry(entity: int) -> Reads.Entry:
	for government: Reads.Government in _governments:
		for entry: Reads.Entry in government.members:
			if entry.entity == entity:
				return entry
	return null


func _on_sort(direction: int) -> void:
	_sort = V.SORTS[posmod(V.SORTS.find(_sort) + direction, V.SORTS.size())]
	_save_sort(_sort)
	_send_focus()
	_page = 0
	_order = Model.order_of(_governments, _sort)
	_draw()


func _on_pick(entity: int) -> void:
	if entity != _selected:
		_send_focus()
	_selected = entity
	_page = view.page()
	_draw()


## A name goes to that band's own page.
func _on_name(entity: int) -> void:
	close()
	_bandpanel.jump_to_band_entity(entity)


func _on_hover(entity: int) -> void:
	var entry := _entry(entity)
	lit.emit(V.LIT_NONE if entry == null else entry.at)


func _on_focus(direction: int) -> void:
	var entry := _entry(_selected)
	if entry == null or not entry.is_ward:
		return
	var at := 0
	for index in HudTribeVocab.WARD_FOCUSES.size():
		if int(HudTribeVocab.WARD_FOCUSES[index]["focus"]) == entry.focus:
			at = index
	var spec: Dictionary = HudTribeVocab.WARD_FOCUSES[posmod(at + direction, HudTribeVocab.WARD_FOCUSES.size())]
	# What the server was last told, across every step not yet sent.
	var was := int(_pending.get("was", entry.focus))
	_pending = {"entity": entry.entity, "dict": entry.dict, "was": was, "focus": int(spec["focus"]),
		"token": String(spec["token"])}
	_pending_step += 1
	var step := _pending_step
	view.get_tree().create_timer(V.FOCUS_REST_SECONDS, true, false, true).timeout.connect(func() -> void:
		if step == _pending_step:
			_send_focus())
	entry.focus = int(spec["focus"])
	_draw()


## A focus still resting goes out now.
func send_held() -> void:
	_send_focus()


func _send_focus() -> void:
	if _pending.is_empty():
		return
	var pending := _pending
	_pending = {}
	if int(pending["focus"]) == int(pending["was"]):
		return
	var held: HeldPress = _held_focus.get(pending["entity"])
	if held == null:
		held = HeldPress.new()
		_held_focus[pending["entity"]] = held
	held.hold(int(pending["focus"]), _labor.player_bands())
	_bandpanel.send_ward_focus(pending["dict"], String(pending["token"]))


func _on_unassign() -> void:
	var entry := _entry(_selected)
	if entry != null and entry.worked > 0:
		_bandpanel.confirm_unassign_all(entry.dict, entry.worked)


func _on_rename(government_key: String, new_name: String) -> void:
	for government: Reads.Government in _governments:
		if Model.key_of(government) == government_key:
			_bandpanel.send_rename(government.member_dicts, new_name)


static func _config_path() -> String:
	return config_path_override if config_path_override != "" else V.CONFIG_PATH


static func _saved_sort() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(_config_path()) != OK:
		return V.SORT_NEEDS
	var saved := String(cfg.get_value(V.CONFIG_SECTION, V.CONFIG_KEY_SORT, V.SORT_NEEDS))
	return saved if V.SORTS.has(saved) else V.SORT_NEEDS


static func _save_sort(value: String) -> void:
	var cfg := ConfigFile.new()
	cfg.load(_config_path())
	cfg.set_value(V.CONFIG_SECTION, V.CONFIG_KEY_SORT, value)
	cfg.save(_config_path())
