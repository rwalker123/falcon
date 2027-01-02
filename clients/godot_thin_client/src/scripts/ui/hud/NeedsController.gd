class_name NeedsController
extends RefCounted

## **What needs the player, shown**: the words and arrows beside the orb, one need in the bottom panel and
## `Needs you`. It holds which need is on show by its key, and sends each press on as the command or the
## view it always meant.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const Reads := preload("res://src/scripts/ui/hud/NeedsReads.gd")
const Model := preload("res://src/scripts/ui/hud/NeedsModel.gd")
const Turn := preload("res://src/scripts/ui/hud/TurnController.gd")
const HOLDER := &"needs"

## `Approve`, `Not now` or `Join now`, as the chief-proposal command reads it.
signal proposal_requested(payload: Dictionary)
signal supply_requested(payload: Dictionary)
## Go to a hex, with the kind and subject of what asked.
signal focus_requested(x: int, y: int, kind: String, subject: int)
## Open the panel or card of a thing no hex holds.
signal panel_requested(kind: String, subject: int)
## An answered one: change it, or open what was put away.
signal change_requested(kind: String, subject: int)
signal link_requested(kind: String, subject: int)
signal battle_card_requested(band_id: int)
signal advance_requested

var turn: Turn = null
var view: NeedsView = null
var panel: NeedPanel = null

var _orb: TurnOrb = null
var _layout: ScreenLayoutController = null
var _bandpanel: BandPanelController = null
var _jobs: JobController = null
var _labor: HudBandLaborState = null
var _promised: Callable = Callable()
var _clear: Callable = Callable()
## `func()`: put a stage screen and the map view aside, before a need is shown.
var _make_way: Callable = Callable()
var _rows: Array = []
var _answered: Array = []
var _needs: Array[Need] = []
var _key := ""
var _index := 0
var _turn_number := 0
## band id -> the words for the fight ending the turn would start at its camp.
var _fight_words: Dictionary = {}
## `Offer.sent_key` -> what was said to it this turn: one approval a band a turn.
var _sent: Dictionary = {}
var _panel_open := false
var _panel_page := 0
var _view_open := false
var _return_to_view := false
var _view_key := ""
var _view_page := 0
var _detail_page := 0


## `parts` is `{host, orb, layout, bandpanel, jobs, labor, promised, clear, make_way, flush}`.
func setup(parts: Dictionary) -> void:
	_orb = parts["orb"]
	_layout = parts["layout"]
	_bandpanel = parts["bandpanel"]
	_jobs = parts["jobs"]
	_labor = parts["labor"]
	_promised = parts["promised"]
	_clear = parts["clear"]
	_make_way = parts["make_way"]
	var host: Node = parts["host"]
	panel = NeedPanel.new()
	view = NeedsView.new()
	host.add_child(panel)
	host.add_child(view)
	turn = Turn.new(_orb)
	turn.flush = parts["flush"]
	turn.changed.connect(_draw_orb)
	turn.need_requested.connect(_on_turn_need)
	turn.battle_card_requested.connect(func(band_id: int) -> void: battle_card_requested.emit(band_id))
	turn.advance_requested.connect(func() -> void:
		close_panel()
		close_view()
		advance_requested.emit())
	_orb.line_pressed.connect(_on_line)
	_orb.stepped.connect(step)
	_orb.step_pressed.connect(open_view)
	panel.closed.connect(close_panel)
	panel.stepped.connect(step)
	panel.step_pressed.connect(open_view)
	panel.paged.connect(func(page: int) -> void:
		_panel_page = page
		_draw_panel())
	view.closed.connect(close_view)
	view.paged.connect(func(page: int) -> void:
		_view_page = page
		_draw_view())
	view.detail_paged.connect(func(page: int) -> void:
		_detail_page = page
		_draw_view())
	view.picked.connect(_on_pick)
	for sink in [panel.sink, view.sink]:
		sink.offer_pressed.connect(_on_offer)
		sink.offers_approved.connect(_on_offers)
		sink.opened.connect(open_need)
		sink.band_pressed.connect(_on_band)
		sink.place_pressed.connect(_on_place)
		sink.supply_pressed.connect(func(payload: Dictionary) -> void: supply_requested.emit(payload))
		sink.link_pressed.connect(func(need: Need) -> void:
			link_requested.emit(need.kind, need.subject)
			close_view()
			close_panel())
	_layout.layout_changed.connect(_on_layout)
	_layout.big_claimed.connect(func(holder: StringName) -> void:
		if holder != HOLDER and _view_open:
			_yield_view())


# ---- what is known ------------------------------------------------------------------------------------

## The producers' rows and the answered ones, whole.
func set_rows(rows: Array, answered: Array) -> void:
	_rows = rows
	_answered = answered
	_rebuild()


## A new world: both surfaces shut and nothing held.
func reset() -> void:
	_return_to_view = false
	close_view()
	close_panel()
	_rows = []
	_answered = []
	_needs = []
	_key = ""
	_index = 0
	_sent = {}
	_fight_words = {}
	turn.reset()
	_draw_orb()


func set_turn(number: int) -> void:
	if number != _turn_number:
		_turn_number = number
		_sent = {}
		_rebuild()
	turn.set_turn(number)


## Ending the turn fights at each of these camps: `[{band_id, words}]`.
func set_fights(fights: Array) -> void:
	_fight_words = {}
	var band_ids: Array[int] = []
	for fight: Dictionary in fights:
		band_ids.append(int(fight["band_id"]))
		_fight_words[int(fight["band_id"])] = String(fight["words"])
	turn.set_fights(band_ids)


## The turn order was refused or never left.
func turn_refused() -> void:
	turn.refused()


func needs() -> Array[Need]:
	return _needs


func current() -> Need:
	return Model.find(Model.open(_needs), _key)


func _rebuild() -> void:
	var ctx := Reads.Context.new()
	ctx.bands = _labor.player_bands()
	ctx.promised = _promised
	ctx.grid_width = _labor.grid_width()
	ctx.wraps = _labor.wrap_horizontal()
	_needs = Model.build(Reads.needs(_rows, _answered, ctx))
	var open := Model.open(_needs)
	var at := Model.place(open, _key, _index)
	var held := _key
	_index = maxi(at, 0)
	_key = "" if at < 0 else open[at].key
	if _key != held:
		_panel_page = 0
	turn.set_needs(_needs)
	if _panel_open and open.is_empty():
		close_panel()
	_draw_orb()
	_draw_panel()
	_draw_view()


# ---- beside the orb -----------------------------------------------------------------------------------

func _draw_orb() -> void:
	var open := Model.open(_needs)
	var shown := current()
	var words := "" if shown == null else shown.title
	var brief := "" if shown == null else V.short_words(shown.kind)
	var danger := shown != null and shown.danger
	if turn.unsent():
		words = V.TURN_NOT_SENT
		brief = V.SHORT_NOT_SENT
		danger = false
	elif turn.waits_for_others():
		words = V.WAITING_FOR_OTHERS
		brief = V.SHORT_OTHERS
		danger = false
	elif turn.word() == V.WORD_FIGHT:
		words = String(_fight_words.get(turn.fight_band(), ""))
		brief = V.SHORT_FIGHT
		danger = true
	_orb.set_arrows_shown(not (_panel_open and _ultrawide()))
	# Another subject's panel keeps its width; the need's own arrows stay by the orb.
	var form := TurnOrb.Form.FULL
	if _layout.stage_showing():
		form = TurnOrb.Form.BARE
	# The small layout has no room for a wide corner beside any panel, the need's own included.
	elif _layout.panel_drawn() and (not _panel_open or _layout.is_small()):
		form = TurnOrb.Form.COMPACT
	_orb.set_small(_layout.is_small())
	_orb.set_form(form)
	_orb.set_panel_edge(_layout.rect(ScreenLayout.PANEL).end.x if form == TurnOrb.Form.COMPACT else 0.0)
	_orb.show_need(words, brief, danger, _index, open.size())


func step(direction: int) -> void:
	var open := Model.open(_needs)
	if open.is_empty():
		return
	# The first press of an arrow shows the one already named; the next ones move.
	var next := posmod(_index + direction, open.size()) if _panel_open else _index
	_index = next
	_key = open[next].key
	_panel_page = 0
	show_panel()


func _on_line() -> void:
	if turn.word() == V.WORD_FIGHT:
		turn.press()
		return
	if current() != null:
		show_panel()


# ---- the bottom panel ---------------------------------------------------------------------------------

func is_panel_open() -> bool:
	return _panel_open


func show_panel() -> void:
	if current() == null:
		return
	_make_way.call()
	if current() == null:
		return
	_panel_open = true
	_layout.set_need_open(true)
	# A card that fills the window leaves the panel no room: `Needs you` shows it instead.
	if _layout.card_fills():
		open_view()
		return
	_draw_orb()
	_draw_panel()


func close_panel() -> void:
	if not _panel_open:
		return
	_panel_open = false
	panel.visible = false
	_layout.glass().clear_pane(NeedPanel.PANE)
	_layout.set_need_open(false)
	_draw_orb()


func _draw_panel() -> void:
	if not _panel_open:
		return
	var shown := current()
	var drawn := shown != null and _layout.panel_drawn()
	panel.visible = drawn
	if not drawn:
		_layout.glass().clear_pane(NeedPanel.PANE)
		return
	var rect := _layout.rect(ScreenLayout.PANEL)
	panel.place(rect, _layout.rect(ScreenLayout.PANEL_TEXT))
	_layout.glass().set_pane(NeedPanel.PANE, rect, _layout.panel_fades())
	var step_words := V.STEP_FORMAT % [_index + 1, Model.open(_needs).size()] if _ultrawide() else ""
	panel.show_need(shown, _panel_page, _sent, step_words, _painting(shown))
	_panel_page = panel.page()
	turn.looked(shown)


func _painting(need: Need) -> String:
	var entity := need.offers[0].entity if not need.offers.is_empty() else need.owner
	for band_variant in _labor.player_bands():
		var band: Dictionary = band_variant
		if int(band.get("entity", -1)) == entity or entity < 0:
			var stage := String(band.get("settlement_stage_id", ""))
			if stage == "":
				stage = String(HudFormat.settlement_stage_view(band).get("id", ""))
			return String(HudPaintingVocab.for_band(stage).get(HudPaintingVocab.PATH, ""))
	return ""


func _ultrawide() -> bool:
	var canvas := _orb.get_viewport_rect().size
	return canvas.x >= canvas.y * V.ULTRAWIDE_ASPECT


# ---- Needs you ----------------------------------------------------------------------------------------

func is_view_open() -> bool:
	return _view_open


func open_view() -> void:
	_clear.call()
	close_panel()
	_view_open = true
	_view_key = _key
	_view_page = 0
	_detail_page = 0
	_layout.set_big_open(true, HOLDER)
	_layout.set_big_height(0.0)
	var chosen := Model.find(_needs, _view_key)
	if chosen == null and not _needs.is_empty():
		_view_key = _needs[0].key
	_draw_view()


func close_view() -> void:
	if not _view_open:
		return
	_view_open = false
	view.visible = false
	_layout.set_big_open(false)


## Shut because another took the big view, which is left as that one set it.
func _yield_view() -> void:
	_view_open = false
	view.visible = false


func _draw_view() -> void:
	if not _view_open:
		return
	if Model.find(_needs, _view_key) == null and not _needs.is_empty():
		_view_key = _needs[0].key
	view.visible = _layout.big_open()
	view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())
	view.show_needs(_needs, _turn_number, _view_key, _view_page, _detail_page, _sent)
	_view_page = view.page()
	_detail_page = view.detail_page()
	_see_chosen()


func _see_chosen() -> void:
	var chosen := Model.find(_needs, _view_key)
	if view.visible and chosen != null and chosen.group != V.Group.ANSWERED:
		turn.looked(chosen)


func _on_pick(key: String) -> void:
	_view_key = key
	_detail_page = 0
	var open := Model.open(_needs)
	for index in open.size():
		if open[index].key == key:
			_key = key
			_index = index
	_draw_orb()
	_draw_view()


func _on_layout() -> void:
	if _return_to_view and not _layout.stage_showing():
		_return_to_view = false
		open_view.call_deferred()
	if _view_open:
		if not _layout.big_asked():
			_yield_view()
		else:
			view.visible = _layout.big_open()
			view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())
			_see_chosen()
	_draw_orb()
	_draw_panel()


# ---- presses ------------------------------------------------------------------------------------------

## The press on the orb that opens something: the question, the kit, or a new danger.
func _on_turn_need(need: Need) -> void:
	if need == null:
		return
	var open := Model.open(_needs)
	var at := open.find(need)
	if at >= 0:
		_key = need.key
		_index = at
		_panel_page = 0
	if need.danger and need.group != V.Group.BLOCKING:
		show_panel()
	else:
		open_need(need)
	_draw_orb()


## Where its link goes.
func open_need(need: Need) -> void:
	var from_view := _view_open
	_return_to_view = false
	close_view()
	close_panel()
	_make_way.call()
	if need.kind == V.NOBODY_ENTRY_KIND:
		_bandpanel.jump_to_band_entity(need.owner)
		_bandpanel.show_stores_tab()
		return
	if need.group == V.Group.ANSWERED:
		change_requested.emit(need.kind, need.subject)
		# Putting the question down again comes back to the list it was opened from.
		_return_to_view = from_view and _layout.stage_showing()
		return
	if need.to_owner:
		var tail := need.place_tail if need.place_tail != "" \
		else "%s:%s" % [SourceForecast.LABOR_KIND_HUNT, need.herd_id] if need.herd_id != "" \
			else "%s:%d,%d" % [SourceForecast.LABOR_KIND_FORAGE, need.at.x, need.at.y]
		_bandpanel.show_work_tab(need.owner, BandPanelController.WANT_PLACE + tail)
		_jobs.show_hands()
	elif need.locates():
		_go_as_owner(need)
	else:
		panel_requested.emit(need.kind, need.subject)
	# Seen once what it opens is up.
	turn.looked(need)


## To the need's hex, with the band it belongs to as the subject whoever was selected before.
func _go_as_owner(need: Need) -> void:
	var owned := not _labor.player_band_by_entity(need.owner).is_empty()
	if owned:
		_bandpanel.jump_to_band_entity(need.owner)
	focus_requested.emit(need.at.x, need.at.y, need.kind, need.subject)
	if owned and int(_labor.panel_band().get("entity", -1)) != need.owner:
		_bandpanel.render_band(_labor.player_band_by_entity(need.owner))


func _on_band(entity: int) -> void:
	close_view()
	close_panel()
	_bandpanel.jump_to_band_entity(entity)


## An offer's place, shown on the map.
func _on_place(offer: Need.Offer) -> void:
	close_view()
	close_panel()
	_make_way.call()
	focus_requested.emit(offer.site.x, offer.site.y, "", 0)


func _on_offer(offer: Need.Offer, action: String) -> void:
	# A promised place asks before it is approved, and that question may be answered no.
	if offer.promised == "" or action != HudAttentionVocab.PROPOSAL_ACTION_APPROVE:
		match action:
			HudAttentionVocab.PROPOSAL_ACTION_APPROVE:
				_sent[offer.sent_key()] = V.SENT_APPROVED
			HudTribeVocab.ORB_JOIN_ACTION:
				_sent[offer.sent_key()] = V.SENT_JOINED
			_:
				_sent[offer.sent_key()] = V.SENT_LATER
	proposal_requested.emit(offer.payload(action))
	_draw_panel()
	_draw_view()


func _on_offers(offers: Array) -> void:
	for offer: Need.Offer in offers:
		if not _sent.has(offer.sent_key()):
			_on_offer(offer, HudAttentionVocab.PROPOSAL_ACTION_APPROVE)
