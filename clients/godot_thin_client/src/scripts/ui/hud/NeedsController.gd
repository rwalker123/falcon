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
var _labor: HudBandLaborState = null
var _promised: Callable = Callable()
var _clear: Callable = Callable()
var _rows: Array = []
var _answered: Array = []
var _needs: Array[Need] = []
var _key := ""
var _index := 0
var _turn_number := 0
var _fight_words := ""
## `Offer.sent_key` -> what was said to it this turn: one approval a band a turn.
var _sent: Dictionary = {}
var _panel_open := false
var _panel_page := 0
var _view_open := false
var _view_key := ""
var _view_page := 0
var _detail_page := 0


## `parts` is `{host, orb, layout, bandpanel, labor, promised, clear}`.
func setup(parts: Dictionary) -> void:
	_orb = parts["orb"]
	_layout = parts["layout"]
	_bandpanel = parts["bandpanel"]
	_labor = parts["labor"]
	_promised = parts["promised"]
	_clear = parts["clear"]
	var host: Node = parts["host"]
	panel = NeedPanel.new()
	view = NeedsView.new()
	host.add_child(panel)
	host.add_child(view)
	turn = Turn.new(_orb)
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
	close_view()
	close_panel()
	_rows = []
	_answered = []
	_needs = []
	_key = ""
	_index = 0
	_sent = {}
	_fight_words = ""
	turn.reset()
	_draw_orb()


func set_turn(number: int) -> void:
	if number != _turn_number:
		_turn_number = number
		_sent = {}
		_rebuild()
	turn.set_turn(number)


## Ending the turn starts a fight at this band's camp; `NO_BAND` and `""` for none.
func set_fight(band_id: int, words: String) -> void:
	_fight_words = words
	turn.set_fight(band_id)


func needs() -> Array[Need]:
	return _needs


func current() -> Need:
	return Model.find(Model.open(_needs), _key)


func _rebuild() -> void:
	var ctx := Reads.Context.new()
	ctx.bands = _labor.player_bands()
	ctx.promised = _promised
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
	if turn.waits_for_others():
		words = V.WAITING_FOR_OTHERS
		brief = V.SHORT_OTHERS
		danger = false
	elif turn.word() == V.WORD_FIGHT:
		words = _fight_words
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
	var shown := current()
	if shown == null:
		return
	_panel_open = true
	_layout.set_need_open(true)
	turn.looked(shown)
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
	var chosen := Model.find(_needs, _view_key)
	if chosen != null and chosen.group != V.Group.ANSWERED:
		turn.looked(chosen)
	view.show_needs(_needs, _turn_number, _view_key, _view_page, _detail_page, _sent)
	_view_page = view.page()
	_detail_page = view.detail_page()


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
	if _view_open:
		if not _layout.big_asked():
			_yield_view()
		else:
			view.visible = _layout.big_open()
			view.place(_layout.rect(ScreenLayout.BIG), _layout.big_fit())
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
	if need.group == V.Group.ANSWERED:
		close_view()
		close_panel()
		change_requested.emit(need.kind, need.subject)
		return
	turn.looked(need)
	close_view()
	close_panel()
	if need.to_owner:
		var tail := "%s:%s" % [SourceForecast.LABOR_KIND_HUNT, need.herd_id] if need.herd_id != "" \
			else "%s:%d,%d" % [SourceForecast.LABOR_KIND_FORAGE, need.at.x, need.at.y]
		_bandpanel.show_work_tab(need.owner, BandPanelController.WANT_PLACE + tail)
	elif need.locates():
		focus_requested.emit(need.at.x, need.at.y, need.kind, need.subject)
	else:
		panel_requested.emit(need.kind, need.subject)


func _on_band(entity: int) -> void:
	close_view()
	close_panel()
	_bandpanel.jump_to_band_entity(entity)


func _on_offer(offer: Need.Offer, action: String) -> void:
	# A promised place asks before it is approved, and that question may be answered no.
	if offer.promised == "" or action != HudAttentionVocab.PROPOSAL_ACTION_APPROVE:
		_sent[offer.sent_key()] = V.SENT_APPROVED if action == HudAttentionVocab.PROPOSAL_ACTION_APPROVE \
			else V.SENT_LATER
	proposal_requested.emit(offer.payload(action))
	_draw_panel()
	_draw_view()


func _on_offers(offers: Array) -> void:
	for offer: Need.Offer in offers:
		if not _sent.has(offer.sent_key()):
			_on_offer(offer, HudAttentionVocab.PROPOSAL_ACTION_APPROVE)
