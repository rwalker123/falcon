class_name WorkListController
extends RefCounted

## **The Work page**: builds `WorkListModel` for the list's subject, stands `WorkListView` in the panel's
## work host, and turns a press into the panel that answers it. It sends no command of its own.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const HudPlacesVocab := preload("res://src/scripts/ui/hud/hud_places_vocab.gd")
const MORALE_COLUMN := "morale"

## What the map lights, `""` for nothing.
signal pointed(kind_id: String)
## The hexes the map rings: a pointed row's places, else the open places panel's; none for neither.
signal places_lit(tiles: Array)

var view: WorkListView = null

var _panel: BandCityPanel = null
var _bandpanel: BandPanelController = null
var _labor: HudBandLaborState = null
var _topbar: FactionReadouts = null
var _jobs: JobController = null
var _stage: StageController = null
var _item_names: Dictionary = {}
var _key := ""
var _was_shown := false
var _queued := false


func setup(parts: Dictionary) -> void:
	_bandpanel = parts["bandpanel"]
	_labor = parts["labor"]
	_topbar = parts["topbar"]
	_jobs = parts["jobs"]
	_stage = parts["stage"]
	_make_view()
	_jobs.closed.connect(func() -> void:
		if is_instance_valid(view):
			view.set_open(""))


func set_item_names(names: Dictionary) -> void:
	_item_names = names
	request_refresh()


func _make_view() -> void:
	view = WorkListView.new()
	view.asked.connect(_on_asked)
	view.pointed.connect(func(action: WorkListModel.Action) -> void:
		# A row with places rings them alone; one without lights its kind.
		var own := [] if action == null else _tiles_of(action.places)
		_pointed_places = own
		_light()
		pointed.emit("" if action == null or not own.is_empty() else map_kind(action.kind_id)))


## The list that hosts the page, `null` for none.
func bind(panel: BandCityPanel) -> void:
	if panel == _panel:
		return
	if _panel != null and is_instance_valid(_panel):
		_panel.zones_set.disconnect(request_refresh)
		_panel.zones_resized.disconnect(request_refresh)
		_panel.shown_zone_changed.disconnect(request_refresh)
		_panel.hands_activated.disconnect(_on_hands_activated)
		_panel.work_page_host().resized.disconnect(request_refresh)
	# A list that was freed took the page's view with it.
	if not is_instance_valid(view):
		_make_view()
	elif view.get_parent() != null:
		view.get_parent().remove_child(view)
	_panel = panel
	_key = ""
	_was_shown = false
	if panel == null:
		return
	panel.work_page_host().add_child(view)
	panel.zones_set.connect(request_refresh)
	panel.zones_resized.connect(request_refresh)
	panel.shown_zone_changed.connect(request_refresh)
	panel.hands_activated.connect(_on_hands_activated)
	# Whatever changes the page's room, the list is laid out again.
	panel.work_page_host().resized.connect(request_refresh)
	request_refresh()


func _on_hands_activated() -> void:
	_answer(open_free_hands)


func request_refresh() -> void:
	if _queued:
		return
	_queued = true
	_run_queued.call_deferred()


func _run_queued() -> void:
	if _queued:
		refresh()


## The model as the page now says it, also with the page not on screen.
func refresh() -> void:
	_queued = false
	if _panel == null or not is_instance_valid(_panel):
		return
	var shown := _panel.shows_zone(BandCityPanel.ZONE_WORK)
	var subject := _bandpanel.list_subject()
	var key := String(subject.get("key", ""))
	# A new opening of the page starts at its first page, in the default order.
	if key != _key or (shown and not _was_shown):
		view.reopen()
		_key = key
	_was_shown = shown
	var bands := bands_read(subject.get("bands", []))
	_push_badge(bands)
	var model := Model.build(bands, _options(subject), view.opening)
	view.show_model(model, _panel.zone_size(BandCityPanel.ZONE_WORK))


## What a caller from outside named (`BandPanelController.WANT_*`): the panel that answers it.
func open_wanted(band_entity: int, wanted: String) -> void:
	var band := _labor.player_band_by_entity(band_entity)
	if band.is_empty():
		return
	var read := Reads.read_band(context(), band)
	if wanted == BandPanelController.WANT_FOOD:
		if read.order_of(Reads.KIND_FOOD) != null:
			_jobs.open_kind(band_entity, Reads.KIND_FOOD)
		else:
			_jobs.open_places(band_entity, Reads.KIND_FOOD)
	elif wanted == BandPanelController.WANT_BUILDINGS:
		_open_store(band, read)
	else:
		var tail := wanted.trim_prefix(BandPanelController.WANT_PLACE)
		for place: Reads.Place in read.places:
			if tail == "%s:%s" % [place.labor_kind, place.herd_id] \
					or tail == "%s:%d,%d" % [place.labor_kind, place.x, place.y]:
				open_place(place)
				return


## The store the food card names: a rack's offer, a pit or granary on the buildings panel of the band's
## camp, at that choice.
func _open_store(band: Dictionary, read: Reads.Band) -> void:
	var save := HudStorageVocab.best_save_row(band)
	if save.is_empty():
		if not read.offered.is_empty():
			_jobs.open_offer(read.entity, read.offered[0].kind_id)
		return
	var rung := String(save.get(HudStorageVocab.RUNG_KEY, ""))
	var branch := HudStorageVocab.rung_branch(rung)
	if bool(save.get(HudStorageVocab.TILE_KEPT_KEY, false)):
		_jobs.open_buildings_at(SourceForecast.band_tile(band), branch)
		if _jobs.is_open():
			return
	_jobs.open_offer(read.entity,
		Reads.building_kind(branch, rung.get_slice(HudStorageVocab.RUNG_ID_SEPARATOR, 1)))


## The page name's hover: how many places, and how many of them want attention.
func _push_badge(bands: Array[Reads.Band]) -> void:
	var count := 0
	var troubled := 0
	var danger := false
	var places: Array = []
	for band: Reads.Band in bands:
		places.append_array(band.places)
	for work: Array in Reads.works_of(places):
		var place: Reads.Place = work[0]
		count += 1
		var worst := place.worst()
		if worst != null:
			troubled += 1
			danger = danger or worst.kind == Reads.Warn.LOST or worst.kind == Reads.Warn.STARVING_PEN
	var words := ""
	if troubled > 0:
		words = HudPlacesVocab.ATTENTION_ONE if troubled == 1 else HudPlacesVocab.ATTENTION_MANY % troubled
	elif count > 0:
		words = HudPlacesVocab.PLACES_ONE if count == 1 else HudPlacesVocab.PLACES_MANY % count
	_panel.set_tab_badge(BandCityPanel.ZONE_WORK, words, danger)


func context() -> Reads.Context:
	var ctx := Reads.Context.new()
	ctx.labor = _labor
	ctx.rungs = _topbar.ladder_rungs()
	ctx.item_names = _item_names
	return ctx


func bands_read(bands: Array) -> Array[Reads.Band]:
	return Reads.read_bands(context(), bands)


func options() -> Model.Options:
	return _options(_bandpanel.list_subject())


func _options(subject: Dictionary) -> Model.Options:
	var out := Model.Options.new()
	out.group = bool(subject.get("group", false))
	out.group_noun = String(subject.get("noun", out.group_noun))
	out.faction_page = bool(subject.get("faction", false))
	out.item_names = _item_names
	out.rungs = _topbar.ladder_rungs()
	return out


func _on_asked(action: WorkListModel.Action) -> void:
	view.set_open(action.row_id)
	_answer(func() -> void: _open_asked(action))
	# A row never stays lit where nothing opened.
	if not _jobs.is_open():
		view.set_open("")


## A press on the list means the player wants what it opens: the stage makes way for it, the list keeps
## its subject, and what opens is marked as the list's.
func _answer(press: Callable) -> void:
	_stage.make_way()
	_bandpanel.keeping_subject(press)
	if _jobs.is_open():
		_jobs.mark_from_list()


func _open_asked(action: WorkListModel.Action) -> void:
	match action.press:
		Model.Press.MORALE:
			_bandpanel.jump_to_band_entity(action.band)
			_jobs.open_about(J.ABOUT_COLUMN_ID % MORALE_COLUMN)
		Model.Press.PLACE:
			if action.group:
				open_crewed(action.places)
			else:
				open_place(action.places[0])
		Model.Press.WORKS:
			_jobs.open_works(action.bands, action.kind_id)
		Model.Press.PLACES:
			_jobs.open_places(action.band, action.kind_id)
			# Nowhere giving food is worked: where one could be.
			if not _jobs.is_open() and action.kind_id == Reads.KIND_FOOD:
				_jobs.places.open_free(action.band, true)
		Model.Press.ORDER:
			_jobs.open_kind(action.band, action.order_kind)
		Model.Press.BUILD_OFFER:
			_jobs.open_offer(action.band, action.kind_id)
		Model.Press.ROADS:
			_jobs.open_roads(action.band)
		Model.Press.BANDS:
			_jobs.open_bands(action.bands, action.kind_id, action.order_kind, action.rule)
		Model.Press.HANDS:
			if action.bands.size() > 1 or _options(_bandpanel.list_subject()).group:
				open_free_hands()
			else:
				open_free(action.band)


## The places a band could put free hands to.
func open_free(band_entity: int) -> void:
	_bandpanel.jump_to_band_entity(band_entity)
	_jobs.places.open_free(band_entity)


## The page's bands with free hands; on a band's own page, its places to work.
func open_free_hands() -> void:
	var subject := _bandpanel.list_subject()
	var reads := bands_read(subject.get("bands", []))
	var idle: Array[int] = []
	for read: Reads.Band in reads:
		if read.idle > 0:
			idle.append(read.entity)
	if not bool(subject.get("group", false)):
		if not idle.is_empty():
			open_free(idle[0])
	elif not idle.is_empty():
		_jobs.open_bands(idle, "", "", Trouble.Rule.HANDS_FREE)


var _pointed_places: Array = []
var _open_places: Array = []


static func _tiles_of(places: Array) -> Array:
	var out: Array = []
	for place: Reads.Place in places:
		var tile := Vector2i(place.x, place.y)
		if place.x >= 0 and place.y >= 0 and not out.has(tile):
			out.append(tile)
	return out


## The places of the panel that is open, which stay lit while it is.
func show_places(tiles: Array) -> void:
	_open_places = tiles
	_light()


func _light() -> void:
	places_lit.emit(_pointed_places if not _pointed_places.is_empty() else _open_places)


## The map's work kind a row's kind lights: it counts food as one and buildings as the build.
static func map_kind(kind_id: String) -> String:
	if kind_id == Model.LIST_BUILDS:
		return HudWorkTrailsVocab.KIND_BUILD
	if Reads.FOOD_KINDS.has(kind_id):
		return Reads.KIND_FOOD
	if kind_id.begins_with(Reads.BUILDING_KIND_PREFIX):
		return HudWorkTrailsVocab.KIND_BUILD
	return kind_id


## A thing pressed on a page of several bands: its job by hex, for the tribe where the tribe keeps it,
## else on the band that runs it.
func open_work(model: Dictionary) -> void:
	var kind := String(model.get("kind", ""))
	if kind == HudConst.LABOR_KIND_TILE and _bandpanel.open_shared_work(int(model["x"]), int(model["y"]),
			String(model["branch"])):
		return
	_bandpanel.jump_to_band_entity(int(model["entity"]))
	if kind == HudConst.LABOR_KIND_ROADWORK:
		_jobs.open_road_at(int(model["x"]), int(model["y"]))
	elif kind == HudConst.LABOR_KIND_BAND:
		_jobs.open_offer(int(model["entity"]), String(model["kind_id"]))
	else:
		_bandpanel.open_source(model)


## A work's job from a group page: its one band's, or the list of the bands on it. A work the tribe
## keeps has one job for all of them.
func open_crewed(places: Array) -> void:
	var first: Reads.Place = places[0]
	var bands: Array[int] = []
	for place: Reads.Place in places:
		if not bands.has(place.band):
			bands.append(place.band)
	if bands.size() < 2:
		open_work(place_model(first))
	elif not (first.labor_kind == HudConst.LABOR_KIND_TILE
			and _bandpanel.open_shared_work(first.x, first.y, first.branch)):
		_jobs.open_crew(bands, first.work_key())


## One place's own job, by what it is.
func open_place(place: Reads.Place) -> void:
	if place.labor_kind == HudConst.LABOR_KIND_ROADWORK:
		_jobs.open_road_at(place.x, place.y)
	elif place.labor_kind == HudConst.LABOR_KIND_BAND:
		_jobs.open_offer(place.band, place.kind_id)
	else:
		_bandpanel.open_source(place_model(place))


## The source a place is, as `BandPanelController.open_source` takes it.
static func place_model(place: Reads.Place) -> Dictionary:
	return {"kind": place.labor_kind, "x": place.x, "y": place.y, "herd_id": place.herd_id,
		"material": place.material, "branch": place.branch, "kind_id": place.kind_id, "entity": place.band}
