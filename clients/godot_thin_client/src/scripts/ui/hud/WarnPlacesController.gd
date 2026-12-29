class_name WarnPlacesController
extends RefCounted

## **THE "SHARED SITES" SCREEN'S CONTROLLER** (issue #844): owns the panel node, the player's pick (which people, which
## place) and the form's draft, builds the panel's payload from `WarnOffPlaces`, and tells the map
## what to paint. The map is a SIDE EFFECT of the stage: the places view is on only while this screen is SHOWING (not
## held behind another tab, not suspended for a map pick), so the view follows the stage, never the other way round.
##
## The form (the demand, pay-to-stay and counter sheets) is `BandPanelController`'s own `_fill_warn_sheet`, run by a
## SECOND instance built as the form host (`become_warn_form_host`), which keeps its draft apart from the dock's.
## Commands leave that instance's `diplomacy_command_requested`; `Hud` relays it like the dock's.

## The map's places view changed: `{active, us, people, places, picked, worked}`, `active` false when it is off.
signal places_view_changed(view: Dictionary)
## A place was picked from the panel: select this hex on the map and bring it into view.
signal place_tile_requested(x: int, y: int, clear: Rect2)

const ACT_LEAVE := "leave"
const ACT_PAY := "pay"
## The two buttons of a shared site nobody has spoken about: tell them to leave (sent at once), and the pay step.
const ACT_TELL := "tell"
const ACT_STAY := "stay"
const ACT_REFUSE := "refuse"
const ACT_ACCEPT := "accept"
const ACT_COUNTER := "counter"
const ACT_SOLDIERS := "soldiers"
const ACT_OOB := "oob"

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _stage: StageController = null
var _form: BandPanelController = null
var _warn: WarnOffController = null
var _oob: OrderOfBattleController = null
var _panel: WarnPlacesPanel = null

var _people := HudConst.NO_FACTION_ID
var _pick: Dictionary = {}
## The form on show: `HudWarnVocab.SHEET_*`, or "" for none.
var _sheet := ""
var _sheet_dealing := 0
var _last_view: Dictionary = {"active": false}


func setup(host: Node, band_labor: HudBandLaborState, stage: StageController, form: BandPanelController,
		warn: WarnOffController, oob: OrderOfBattleController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_form = form
	_warn = warn
	_oob = oob
	_form.become_warn_form_host()
	_form.warn_form_changed.connect(render)
	_form.warn_form_sent.connect(_on_form_sent)
	_stage.changed.connect(_follow_stage)
	_stage.suspended_changed.connect(_follow_stage)


# ---- opening ----------------------------------------------------------------------------------------------------------

## Open on `people`, on the place `source` when it is given, else on the site that matters first (`_pick_first`).
func open_for(people: int, source: Dictionary = {}) -> void:
	_people = people
	_pick = source
	_sheet = ""
	_sheet_dealing = 0
	_present()
	_settle_pick()
	if _pick.is_empty():
		_pick_first()
	# `_present` published the view before the first pick was made; publish again so the map draws the picked outline.
	_publish()
	render()
	_reveal_pick()


## Open on the place an incoming dealing is about.
func open_dealing(dealing: Dictionary) -> void:
	open_for(int(dealing.get("sender_faction", HudConst.NO_FACTION_ID)), Dictionary(dealing.get("source", {})))


func close() -> void:
	if _stage != null and _stage.is_open(HudStageVocab.ID_WARN_PLACES):
		_stage.close(HudStageVocab.ID_WARN_PLACES)
		return
	_pick = {}
	_sheet = ""
	_form.clear_warn_form()
	if _panel != null and is_instance_valid(_panel):
		_panel.dismiss()
	_publish()


func is_open() -> bool:
	return _stage != null and _stage.is_open(HudStageVocab.ID_WARN_PLACES)


func is_showing() -> bool:
	return _stage != null and _stage.is_showing(HudStageVocab.ID_WARN_PLACES)


## The form host, for the harness's reads of its draft.
func form() -> BandPanelController:
	return _form


func panel() -> WarnPlacesPanel:
	return _panel


func people() -> int:
	return _people


func picked_source() -> Dictionary:
	return _pick


## A world boundary: the screen goes and so does its draft.
func reset() -> void:
	_people = HudConst.NO_FACTION_ID
	_pick = {}
	_sheet = ""
	_form.clear_warn_form()


func _present() -> void:
	_ensure_panel()
	_stage.show_work(HudStageVocab.ID_WARN_PLACES, _panel, HudStageVocab.TITLE_WARN_PLACES, close)


func _ensure_panel() -> void:
	if _panel != null and is_instance_valid(_panel):
		return
	_panel = WarnPlacesPanel.new()
	_host.add_child(_panel)
	_panel.step_requested.connect(step)
	_panel.site_step_requested.connect(step_site)
	_panel.chip_pressed.connect(press_chip)
	_panel.action_pressed.connect(press_action)
	_panel.cancel_pressed.connect(press_cancel)
	_panel.close_pressed.connect(close)


# ---- keeping live -----------------------------------------------------------------------------------------------------

## The labor model changed (`warn_off`, dealings, herds, bands): redraw in place, keeping the people, the pick and the draft.
func on_labor_changed(_reason: StringName) -> void:
	if not is_open():
		return
	_settle_pick()
	_settle_sheet()
	render()
	_publish()


## The open Pay to stay form belongs to the dealing it was opened on (none for an unasked offer). When the picked place's
## dealing is no longer that one (answered, withdrawn, or a new one arrived), the form goes, so nothing is sent on a dead
## dealing and the buttons the place now offers show.
func _settle_sheet() -> void:
	if _sheet == "":
		return
	var dealing: Dictionary = _picked_place(_places()).get("dealing", {})
	if int(dealing.get("id", 0)) != _sheet_dealing:
		_sheet = ""
		_sheet_dealing = 0
		_form.clear_warn_form()


## The pick survives a refresh only while its place is still one of this people's.
func _settle_pick() -> void:
	if _pick.is_empty():
		return
	if WarnOffPlaces.index_of_source(_places(), _pick) < 0:
		_pick = {}
		_sheet = ""
		_form.clear_warn_form()


func _ctx() -> Dictionary:
	return WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID)


## The places a player can reach on this screen: the shared sites, and every other place too while we are hostile.
func _places() -> Array:
	return WarnOffPlaces.reachable(WarnOffPlaces.places_for(_people, _ctx()), _hostile())


func _hostile() -> bool:
	return _band_labor.warn_off().is_hostile(_people)


func _picked_place(places: Array) -> Dictionary:
	var at := WarnOffPlaces.index_of_source(places, _pick) if not _pick.is_empty() else -1
	return places[at] if at >= 0 else {}


# ---- the pick -----------------------------------------------------------------------------------------------------------

func step(delta: int) -> void:
	var peoples := WarnOffPlaces.peoples_with_places(_ctx())
	if peoples.size() < 2:
		return
	var at := peoples.find(_people)
	_people = peoples[posmod(at + delta, peoples.size())]
	_pick = {}
	_sheet = ""
	_form.clear_warn_form()
	_pick_first()
	render()
	_publish()
	_reveal_pick()


## The part of the stage the player can see the map in: right of the card, in HUD canvas units. The map is asked to bring a
## hex wholly into it, so a pick is never left under the card.
func clear_area() -> Rect2:
	return WarnPlacesPanel.clear_rect(_stage.region().get_global_rect())


## Pick the site the screen opens on: the nearest that waits on our answer, else the nearest shared site. Nothing where there is none.
func _pick_first() -> void:
	var sites := WarnOffPlaces.stepping_order(_places())
	if not sites.is_empty():
		_pick = (sites[0] as Dictionary)["source"]


## Bring the site the screen opened on onto the map (a hex already in view stays put). The stage lays itself out a frame after it opens, so the clear area is read then.
func _reveal_pick() -> void:
	await _host.get_tree().process_frame
	if is_open():
		_show_pick_on_map()


## The site stepper was pressed: the next (or previous) shared site, wrapping. With none picked it starts from that end.
func step_site(delta: int) -> void:
	var sites := WarnOffPlaces.stepping_order(_places())
	if sites.is_empty():
		return
	var at := WarnOffPlaces.index_of_source(sites, _pick) if not _pick.is_empty() else -1
	if at < 0 and delta < 0:
		at = 0
	_choose(sites[posmod(at + delta, sites.size())])


## A name chip: another place on the same hex.
func press_chip(index: int) -> void:
	var places := _places()
	if index >= 0 and index < places.size():
		_choose(places[index])


func _choose(place: Dictionary) -> void:
	_pick = place["source"]
	_sheet = ""
	_sheet_dealing = 0
	_form.clear_warn_form()
	_show_pick_on_map()
	render()
	_publish()


func _show_pick_on_map() -> void:
	var place := _picked_place(_places())
	if not place.is_empty() and int(place["x"]) >= 0:
		place_tile_requested.emit(int(place["x"]), int(place["y"]), clear_area())


## The map was clicked on `hex`. A hex holding a place of theirs picks it; any other hex clears the pick.
func pick_hex(hex: Vector2i) -> void:
	if not is_open():
		return
	var places := _places()
	var here := WarnOffPlaces.places_at(places, hex)
	if here.is_empty():
		if _pick.is_empty():
			return
		_pick = {}
		_sheet = ""
		_form.clear_warn_form()
	else:
		var keep := WarnOffPlaces.index_of_source(here, _pick) if not _pick.is_empty() else -1
		if keep >= 0:
			return
		_pick = (here[0] as Dictionary)["source"]
		_sheet = ""
		_sheet_dealing = 0
		_form.clear_warn_form()
	render()
	_publish()


func _on_form_sent() -> void:
	_sheet = ""
	_sheet_dealing = 0
	render()


# ---- what the buttons do ----------------------------------------------------------------------------------------------------

## `Cancel` on the pay step: back to the buttons.
func press_cancel() -> void:
	_sheet = ""
	_sheet_dealing = 0
	_form.clear_warn_form()
	render()


func press_action(action: String) -> void:
	var places := _places()
	var place := _picked_place(places)
	if place.is_empty():
		return
	var dealing: Dictionary = place.get("dealing", {})
	match action:
		ACT_LEAVE:
			_form.answer_dealing(dealing, HudDealingsVocab.ANSWER_ACCEPT)
		ACT_ACCEPT:
			_form.answer_dealing(dealing, HudDealingsVocab.ANSWER_ACCEPT)
		ACT_REFUSE:
			_form.answer_dealing(dealing, HudDealingsVocab.ANSWER_REFUSE)
		ACT_TELL:
			_form.send_demand_now(_people, place["source"])
		ACT_STAY:
			_sheet = HudWarnVocab.SHEET_STAY
			_sheet_dealing = 0
			_form.set_warn_form(_sheet, _people, place["source"], 0, _paid_by_default(place))
			render()
		ACT_PAY, ACT_COUNTER:
			_sheet = HudWarnVocab.SHEET_STAY
			_sheet_dealing = int(dealing.get("id", 0))
			_form.set_warn_form(_sheet, _people, place["source"], _sheet_dealing)
			render()
		ACT_SOLDIERS:
			_warn.send_soldiers(place["source"], _people)
		ACT_OOB:
			_oob.open_view(int(place.get("unit", HudArmyVocab.NO_UNIT)))


## The band that pays by default: ours that works the site, when it knows them; else `NO_BAND_ID` (the form then takes the
## band that would carry word to them).
func _paid_by_default(place: Dictionary) -> int:
	var band := int(place.get("our_band", HudConst.NO_BAND_ID))
	if band < 0:
		return HudConst.NO_BAND_ID
	for tie in _band_labor.connections_for_band(band):
		if int((tie as Dictionary).get("subject_faction", HudConst.NO_FACTION_ID)) == _people:
			return band
	return HudConst.NO_BAND_ID


# ---- drawing --------------------------------------------------------------------------------------------------------------

func render() -> void:
	if not is_open() or _panel == null or not is_instance_valid(_panel):
		return
	var ctx := _ctx()
	var places := _places()
	var peoples := WarnOffPlaces.peoples_with_places(ctx)
	var sites := WarnOffPlaces.stepping_order(places)
	var payload := {
		WarnPlacesPanel.P_PEOPLE: _people,
		WarnPlacesPanel.P_NAME: FactionMark.faction_name(_people),
		WarnPlacesPanel.P_REGARD: RegardFace.specs(_band_labor, _people),
		WarnPlacesPanel.P_INDEX: maxi(peoples.find(_people), 0),
		WarnPlacesPanel.P_TOTAL: peoples.size(),
		WarnPlacesPanel.P_SITES: sites.size(),
		WarnPlacesPanel.P_SITE_AT: WarnOffPlaces.index_of_source(sites, _pick) + 1 if not _pick.is_empty() else 0,
	}
	var place := _picked_place(places)
	if place.is_empty():
		payload[WarnPlacesPanel.P_EMPTY] = HudWarnVocab.PICK_NOTHING if not places.is_empty() else HudWarnVocab.PICK_NO_PLACE
	else:
		_fill_place(payload, place, places, ctx)
	_panel.render(payload)


func _fill_place(payload: Dictionary, place: Dictionary, places: Array, ctx: Dictionary) -> void:
	var here := Vector2i(int(place["x"]), int(place["y"]))
	var chips: Array = []
	if here != WarnOffPlaces.NO_HEX:
		for index in places.size():
			var other: Dictionary = places[index]
			if Vector2i(int(other["x"]), int(other["y"])) == here:
				chips.append({"index": index, "label": String(other["name"]),
					"on": WarnOffState.same_source(other["source"], place["source"])})
	payload[WarnPlacesPanel.P_CHIPS] = chips
	payload[WarnPlacesPanel.P_PLACE] = place
	payload[WarnPlacesPanel.P_NEAREST] = nearest_words(place)
	payload[WarnPlacesPanel.P_WORKERS] = _who_works(place)
	var state := String(place["state"])
	var on_the_way: bool = not (place.get("on_the_way", {}) as Dictionary).is_empty()
	if state != WarnOffPlaces.STATE_NONE:
		payload[WarnPlacesPanel.P_STANDS] = _stands(place)
	var actions: Array = []
	var hostile: bool = (ctx["warn"] as WarnOffState).is_hostile(_people)
	var dealing: Dictionary = place.get("dealing", {})
	var may_send := _warn.send_block(place["source"], _people) == ""
	match state:
		WarnOffPlaces.STATE_ANSWER:
			if String(dealing.get("kind", "")) == HudWarnVocab.KIND_DEMAND:
				actions.append(_drawn(_act(ACT_LEAVE, HudWarnVocab.ACTION_LEAVE, "primary"), HudWarnVocab.MARK_LEAVE))
				actions.append(_drawn(_act(ACT_PAY, HudWarnVocab.ACTION_PAY_TO_STAY, "ghost"), HudWarnVocab.MARK_PAY))
			else:
				actions.append(_drawn(_act(ACT_ACCEPT, HudWarnVocab.ACTION_ACCEPT_OFFER, "primary"), HudWarnVocab.MARK_ACCEPT))
				actions.append(_drawn(_act(ACT_COUNTER, HudWarnVocab.ACTION_COUNTER, "ghost"), HudWarnVocab.MARK_PAY))
			actions.append(_drawn(_act(ACT_REFUSE, HudWarnVocab.ACTION_REFUSE, "ghost"), HudWarnVocab.MARK_REFUSE))
			if _sheet != "":
				actions = []
				payload[WarnPlacesPanel.P_FORM] = _form.build_warn_form()
		WarnOffPlaces.STATE_NONE, WarnOffPlaces.STATE_REFUSED:
			if state == WarnOffPlaces.STATE_NONE and not hostile:
				if not _band_labor.has_tribe():
					actions.append(_soldiers_action(place, HudWarnVocab.TIP_SEND_SOLDIERS_FIRST))
				elif _sheet == HudWarnVocab.SHEET_STAY:
					payload[WarnPlacesPanel.P_FORM] = _form.build_warn_form()
				else:
					_sheet = ""
					actions.append(_tell_action(place))
					if int(place.get("our_band", -1)) >= 0:
						actions.append(_drawn(_act(ACT_STAY, HudWarnVocab.ACTION_PAY_TO_STAY, "ghost"), HudWarnVocab.MARK_PAY))
					actions.append(_soldiers_later())
			if state == WarnOffPlaces.STATE_REFUSED or hostile:
				actions.append(_soldiers_action(place))
		WarnOffPlaces.STATE_WAITING:
			if on_the_way:
				_sheet = ""
		WarnOffPlaces.STATE_PAYING:
			if int((place.get("contract", {}) as Dictionary).get("payer", -1)) != int(ctx["us"]):
				actions.append(_soldiers_action(place))
		WarnOffPlaces.STATE_HELD_OURS:
			actions.append(_drawn(_act(ACT_OOB, HudWarnVocab.ACTION_ORDER_OF_BATTLE, "ghost",
				HudWarnVocab.TIP_ORDER_OF_BATTLE), HudWarnVocab.MARK_ORDER_OF_BATTLE))
		WarnOffPlaces.STATE_HELD_THEIRS:
			if may_send:
				actions.append(_soldiers_action(place))
	if hostile and (state == WarnOffPlaces.STATE_NONE or state == WarnOffPlaces.STATE_REFUSED):
		payload[WarnPlacesPanel.P_NOTE] = _hostile_text()
	payload[WarnPlacesPanel.P_ACTIONS] = actions


func _act(id: String, text: String, variant: String, tip: String = "") -> Dictionary:
	return {"id": id, "text": text, "variant": variant, "tip": tip}


## The action as a picture: `mark` stands for its words, which lead its hover.
func _drawn(action: Dictionary, mark: String) -> Dictionary:
	action["mark"] = mark
	return action


## Tell them to leave: sent at once by the band that would carry it. Greyed with the true reason when nobody can go; its hover
## names our tribe or city and how the word travels.
func _tell_action(place: Dictionary) -> Dictionary:
	var plan := _form.demand_plan(_people, place["source"])
	var reason := String(plan["reason"])
	var tip := reason
	if reason == "":
		tip = (HudWarnVocab.TIP_TELL_ROAD_FORMAT if bool(plan["by_road"]) else HudWarnVocab.TIP_TELL_ENVOY_FORMAT) \
			% String(plan["government"])
	var action := _act(ACT_TELL, HudWarnVocab.ACTION_TELL, "primary", tip)
	action["disabled"] = reason != ""
	return _drawn(action, HudWarnVocab.MARK_TELL)


## "Rookhollow and Duskmere both work here." / "Rookhollow works here. It is yours." / "" where we do not work it.
func _who_works(place: Dictionary) -> String:
	if not bool(place.get("ours_too", false)) or not bool(place.get("they_work", false)):
		return ""
	var theirs := _their_band_name(place)
	if theirs == "":
		theirs = FactionMark.faction_name(_people)
	var band := _band_labor.player_band_by_band_id(int(place.get("our_band", -1)))
	if band.is_empty():
		return HudWarnVocab.OWNED_WORK_FORMAT % theirs
	return HudWarnVocab.BOTH_WORK_FORMAT % [theirs, HudFormat.band_name(band)]


func _soldiers_action(place: Dictionary, tip: String = HudWarnVocab.TIP_SEND_SOLDIERS) -> Dictionary:
	var blocked := _warn.send_block(place["source"], _people)
	var action := _act(ACT_SOLDIERS, HudWarnVocab.ACTION_SEND_SOLDIERS, "ghost", blocked if blocked != "" else tip)
	action["disabled"] = blocked != ""
	return _drawn(action, HudWarnVocab.MARK_SOLDIERS)


## Before they have refused, the sim lets no soldiers drive a crew out: the spears stand greyed, saying what comes first.
func _soldiers_later() -> Dictionary:
	var action := _act(ACT_SOLDIERS, HudWarnVocab.ACTION_SEND_SOLDIERS, "ghost", HudWarnVocab.TIP_ASK_FIRST)
	action["disabled"] = true
	return _drawn(action, HudWarnVocab.MARK_SOLDIERS)


func _hostile_text() -> String:
	var hostility := _band_labor.warn_off().hostility_with(_people)
	return PeoplesDiplomacy.hostile_text(hostility)


## The name of the band of theirs that works the place, as the sim named it: the roster's own name, else the name a tie
## remembers. A band the client has no name for gives `""`, never an id or a hex.
func _their_band_name(place: Dictionary) -> String:
	var band := int(place.get("band", 0))
	if band <= 0:
		return ""
	var name := String(_band_labor.band_entry_for_id(band).get("name", ""))
	if name != "":
		return name
	return String(_band_labor.freshest_tie_to(band).get("subject_name", ""))


## "3 hexes west of Duskmere": the line under the place, or "Out of sight" when its hex is unknown.
func nearest_words(place: Dictionary) -> String:
	return WarnPlaceHeader.nearest_words(place)


## The bordered "what stands" line: `{text, second, mark}`.
func _stands(place: Dictionary) -> Dictionary:
	var turns := int(place.get("turns", WarnOffPlaces.NO_TURNS))
	var turn_words := HudWarnVocab.turns_left_words(turns) if turns != WarnOffPlaces.NO_TURNS else ""
	var dealing: Dictionary = place.get("dealing", {})
	var us := HudConst.PLAYER_FACTION_ID
	var text := ""
	var second := turn_words
	var tip := ""
	match String(place["state"]):
		WarnOffPlaces.STATE_ANSWER:
			var demand := String(dealing.get("kind", "")) == HudWarnVocab.KIND_DEMAND
			text = HudWarnVocab.STANDS_ANSWER_DEMAND if demand else HudWarnVocab.STANDS_ANSWER_OFFER
			if not demand:
				var goods := HudDealingsVocab.goods_text(Dictionary(dealing.get("pay_goods", {})))
				var stay := int(dealing.get("stay_turns", 0))
				second = HudWarnVocab.STANDS_OFFER_SECOND_FORMAT % [goods, stay] if stay > 0 else goods
				if turn_words != "":
					second += " · " + turn_words
		WarnOffPlaces.STATE_HELD_OURS:
			text = HudWarnVocab.STANDS_HELD_OURS
		WarnOffPlaces.STATE_HELD_THEIRS:
			text = HudWarnVocab.STANDS_HELD_THEIRS
			second = HudWarnVocab.STANDS_CANNOT_WORK
		WarnOffPlaces.STATE_PAYING:
			var contract: Dictionary = place.get("contract", {})
			var we_pay := int(contract.get("payer", -1)) == us
			text = HudWarnVocab.STANDS_WE_PAY if we_pay else HudWarnVocab.STANDS_THEY_PAY
			second = turn_words if turn_words != "" else HudWarnVocab.PAYMENT_ON_ITS_WAY
		WarnOffPlaces.STATE_WAITING:
			# Until the envoy arrives there is no dealing yet, and on the way home it is over: the walk itself says what was asked.
			var walk: Dictionary = place.get("on_the_way", {})
			var asked: Dictionary = dealing if walk.is_empty() else walk
			text = HudWarnVocab.STANDS_WAITING_DEMAND if String(asked.get("kind", "")) == HudWarnVocab.KIND_DEMAND \
				else HudWarnVocab.STANDS_WAITING_OFFER
			if not walk.is_empty():
				var home := bool(walk["returning"])
				second = HudWarnVocab.STANDS_COMING_HOME if home else HudWarnVocab.STANDS_ON_THE_WAY
				tip = HudWarnVocab.TIP_COMING_HOME if home else HudWarnVocab.TIP_ON_THE_WAY
			else:
				second = turn_words if turn_words != "" else HudWarnVocab.STANDS_WAITING_SECOND
		_:
			text = HudWarnVocab.STANDS_REFUSED
			second = ""
	return {"text": text, "second": second, "state": String(place["state"]), "tip": tip}


# ---- the map's view --------------------------------------------------------------------------------------------------------

func _follow_stage() -> void:
	if _stage == null:
		return
	if not is_open() and _panel != null and is_instance_valid(_panel) and _panel.is_open():
		_panel.dismiss()
	_publish()


## Tell the map what to paint: on only while the screen is SHOWING and the stage is not stepped aside.
func _publish() -> void:
	var view := {"active": false}
	if is_showing() and not _stage.is_suspended():
		view = view_now()
	if view == _last_view:
		return
	_last_view = view
	places_view_changed.emit(view)


## The view the map paints for this people now: places, the pick and our worked hexes. A lit hex is a place on this
## screen and nothing else, so a band's own hex is lit only when it stands on a place.
func view_now() -> Dictionary:
	var ctx := _ctx()
	var places := _places()
	var shown: Array = []
	for place in places:
		if int(place["x"]) >= 0:
			shown.append({"x": int(place["x"]), "y": int(place["y"]), "state": String(place["state"])})
	var picked := _picked_place(places)
	return {"active": true, "us": int(ctx["us"]), "people": _people, "places": shown,
		"picked": Vector2i(int(picked["x"]), int(picked["y"])) if not picked.is_empty() and int(picked["x"]) >= 0
			else WarnOffPlaces.NO_HEX,
		"worked": WarnOffPlaces.worked_hexes(ctx)}
