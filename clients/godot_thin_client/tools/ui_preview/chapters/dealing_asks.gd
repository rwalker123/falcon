extends RefCounted

## ASKS FROM OTHER PEOPLES AND THE ANSWERS TO OURS (issue #844): every kind of incoming ask as a card on the stage with its
## buttons and the command each answer sends, End Turn held by the orb's rows, two asks at once, an ask put aside and
## brought back (with the Peoples tab open), one answered elsewhere, our own bands' offers staying quiet; the answers panel
## with each answer word, its timing, its de-duplication, joining and re-asking, twelve rows, and its two actions; the event
## bar's rungs; and the marks the Shared sites card leads with against the ones the Peoples row draws.
##
## Appended LAST, after `warn_off`, and it hands the HUD back as it found it.

const EXPECTED_CHECKPOINTS := 196

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const FixtureHerd := preload("res://tools/ui_preview/fixtures_herd.gd")
const RUNG_FX := preload("res://tools/ui_preview/fixtures_rung.gd")

const TURN := 70
const PANEL_RESERVER := &"band_panel"
const NARROW_RESERVER := &"ask_narrow_probe"
## Includes the left column's width, which a stage screen does not have taken from it.
const NARROW_LEFT_RESERVE := 1000.0
const CHAPTER_CANVAS := Vector2i(1920, 1080)
const ULTRAWIDE := Vector2i(3840, 1050)
const ULTRAWIDE_SETTLE_FRAMES := 4
const THEIRS := 1
const THEIRS_TWO := 2
const THEIR_NAME := "Sarnavi"
const THEIR_TWO_NAME := "Duanek"
const THEIR_BAND := 4410
const SOURCE_X := 66
const SOURCE_Y := 12
const OTHER_X := 67
const OTHER_Y := 12
const FIRST_ID := 801
const OUR_TRIBE := 7
const OUR_TRIBE_NAME := "Ashfell"
const LAST_TURN := 1
const MANY_TURNS := 3
const TWELVE := 12
const HERD_ID := "herd-9"
const HERD_SPECIES := "Red deer"
const SIX_ROWS := 6
const LIST_SETTLE_FRAMES := 3
const SEVEN_ROWS := 7
const LIST_EPSILON := 1.5
const EDGE_EPSILON := 2.0
const CENTRE_TOLERANCE := 16.0
const NO_ART_MATERIAL := "mystery_ore"
const NO_ART_AMOUNT := 2.0
const SEQ_BASE := 5000
const HEIGHT_TOLERANCE := 1.5
const PAY_FOOD := 30.0
const STAY_TURNS := 5

var h
var _commands: Array = []


func run(harness) -> void:
	h = harness
	var prior_canvas: Vector2i = h._canvas_size
	h._canvas_size = CHAPTER_CANVAS
	await h._settle()
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	MAIN_SCRIPT.push_hud_strip(h._hud, PANEL_RESERVER, SIDE_LEFT, panel.current_reservation_size(), false)
	h._hud.set_band_city_panel(panel)
	h._hud.diplomacy_command_requested.connect(func(payload: Dictionary) -> void: _commands.append(payload))
	var prior_turn: int = h._hud._band_labor.current_turn()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME},
		{"faction": THEIRS_TWO, "name": THEIR_TWO_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	await h._settle()
	await _every_kind()
	await _hold_and_rows()
	await _put_aside_and_back(panel)
	await _answered_elsewhere()
	await _own_bands_stay_quiet()
	await _peace_with_nothing()
	await _pay_and_place()
	await _wide_and_narrow()
	await _reply_words()
	await _reply_timing()
	await _reply_actions()
	await _reply_place_links()
	await _twelve_rows()
	await _asks_before_replies()
	_event_bar_rungs()
	await _marks_match()
	await _faces_on_the_card()
	await _envoy_walk()
	h._hud.warn_places().close()
	h._hud.reset_world_state()
	FactionNames.reset()
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	MAIN_SCRIPT.push_hud_strip(h._hud, PANEL_RESERVER, SIDE_LEFT, 0.0, false)
	await h.get_tree().process_frame
	h._hud.update_overlay(prior_turn, {})
	h._hud.update_band_alerts([BandFx.band_fixture()])
	h._hud.show_unit_selection(BandFx.band_fixture())
	h._canvas_size = prior_canvas
	await h._settle()


# ---- fixtures ----------------------------------------------------------------------------------------------------

func _source() -> Dictionary:
	return {"kind": 1, "x": SOURCE_X, "y": SOURCE_Y, "herd_id": ""}


func _other_source() -> Dictionary:
	return {"kind": 1, "x": OTHER_X, "y": OTHER_Y, "herd_id": ""}


## The world the replies' places are read from: a Farm at the first source and a herd of Red deer, so rows show real names.
func _real_places() -> void:
	var patch := {"x": SOURCE_X, "y": SOURCE_Y, "is_cultivated": true, "is_field": true}
	RUNG_FX.stamp_patch(patch)
	h._hud.update_forage_patches([patch])
	var herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	herd["x"] = OTHER_X
	herd["y"] = OTHER_Y
	herd["tile_info"]["x"] = OTHER_X
	herd["tile_info"]["y"] = OTHER_Y
	h._hud._band_labor.set_world_herds([herd])


func _herd_source() -> Dictionary:
	return {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}


func _fx_band() -> Dictionary:
	var band := BandFx.band_fixture()
	band[HudTribeVocab.KEY_TRIBE_ID] = OUR_TRIBE
	band[HudTribeVocab.KEY_TRIBE_NAME] = OUR_TRIBE_NAME
	return band


func _section() -> Dictionary:
	return {"hostilities": [], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [
			{"source": _source(), "x": SOURCE_X, "y": SOURCE_Y, "faction": THEIRS, "band": THEIR_BAND, "ours_too": true},
			{"source": _other_source(), "x": OTHER_X, "y": OTHER_Y, "faction": THEIRS, "band": THEIR_BAND, "ours_too": true}],
		"held_sources": [], "on_the_way": [], "stay_default_turns": STAY_TURNS}


## An ask from `THEIRS` to our band, shaped as the native decoder writes it.
func _ask(id: int, kind: String, extra: Dictionary = {}) -> Dictionary:
	var dealing := {"id": id, "kind": kind, "sender_faction": THEIRS, "sender_band": THEIR_BAND,
		"receiver_faction": 0, "receiver_band": int(_fx_band()["band_id"]), "source": _source(),
		"stay_turns": 0, "payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false,
		"turns_left": LAST_TURN, "goods_sent": {}, "goods_asked": {}, "treaty": {}, "terms": "", "carrier": "",
		"party_band": 0, "party_workers": 0, "shipper_band": 0}
	dealing.merge(extra, true)
	return dealing


func _goods(food: float) -> Dictionary:
	return {"food": food, "fodder": 0.0, "materials": []}


func _empty_goods() -> Dictionary:
	return {"food": 0.0, "fodder": 0.0, "materials": []}


func _push(dealings: Array) -> void:
	h._hud.update_dealings(dealings)
	h._hud.update_warn_off(_section())


func _stage() -> StageController:
	return h._hud.stage()


func _orb() -> TurnOrb:
	return h._hud._turnorb._turn_orb


func _ask_rows() -> Array:
	return _orb()._entries.filter(func(e: Variant) -> bool:
		return e is Dictionary and String(e.get("kind", "")) == HudAskVocab.ATTENTION_KIND)


func _card(id: int) -> DealingAskCard:
	return h._hud.asks().panel_for(id)


## Every goods row has art (food is the `food` mark) or the fallback dot sized like the art, never a hole.
func _assert_goods_icons(frame: String, id: int) -> void:
	var icons := _card(id).find_children(HudAskVocab.NODE_GOODS_ICON, "", true, false)
	var drawn := true
	for icon in icons:
		drawn = drawn and (icon as Control).custom_minimum_size.x >= HudAskVocab.GOODS_ICON_SIZE
	var first_is_food: bool = icons.is_empty() or (icons[0] is TextureRect
		and (icons[0] as TextureRect).texture == HudSprites.for_mark("food"))
	h._assert_hud("%s: every goods row has a mark box (%d) and food wears the food art" % [frame, icons.size()],
		drawn and first_is_food)


## `Show on map` is the map picture beside the place, and every answer is a picture on one row, its words on the hover.
func _assert_card_link(frame: String, id: int) -> void:
	var link := _card(id).find_child(HudAskVocab.NODE_PLACE_LINK, true, false) as Button
	if link != null:
		h._assert_hud("%s: Show on map is the map picture" % frame, _reads(link, HudAskVocab.PLACE_LINK)
			and link.icon == HudSprites.for_mark(HudWarnVocab.MARK_MAP))
	var box := _card(id).find_child(HudAskVocab.NODE_ACTIONS, true, false)
	var drawn := box is HBoxContainer and box.get_child_count() > 0
	for child in box.get_children():
		drawn = drawn and (child as Button).icon != null and (child as Button).text == "" and (child as Button).tooltip_text != ""
	h._assert_hud("%s: the answers are pictures on one row" % frame, drawn)


## Is this button a picture whose hover opens with `words`?
func _reads(button: Button, words: String) -> bool:
	return button != null and button.icon != null and button.text == "" and button.tooltip_text.split("\n")[0] == words


func _button_ids(id: int) -> Array:
	var out: Array = []
	var box := _card(id).find_child(HudAskVocab.NODE_ACTIONS, true, false)
	if box == null:
		return out
	for child in box.get_children():
		out.append(String(child.name).trim_prefix("Ask_"))
	return out


func _press(id: int, action: String) -> void:
	var button := _card(id).find_child(HudAskVocab.NODE_ACTION_FORMAT % action, true, false) as Button
	h._assert_hud("ask %d: the %s button exists" % [id, action], button != null)
	if button != null:
		button.pressed.emit()


func _card_texts(id: int) -> Array:
	var out: Array = []
	for node in _card(id).find_children("*", "Label", true, false):
		out.append((node as Label).text)
	return out


func _no_coordinates(id: int) -> bool:
	for text in _card_texts(id):
		if str(text).contains("%d,%d" % [SOURCE_X, SOURCE_Y]) or str(text).contains("(%d, %d)" % [SOURCE_X, SOURCE_Y]):
			return false
	return true


func _last_command() -> Dictionary:
	return _commands[_commands.size() - 1] if not _commands.is_empty() else {}


# ---- A: every kind ---------------------------------------------------------------------------------------------

func _every_kind() -> void:
	_real_places()
	var cases := [
		["demand", _ask(FIRST_ID, "demand"), ["leave", "pay", "refuse"], "want you to leave"],
		["stay_offer", _ask(FIRST_ID + 1, "stay_offer", {"pay_goods": _goods(PAY_FOOD), "stay_turns": STAY_TURNS, "source": _herd_source()}),
			["accept", "counter", "refuse"], "offer to pay to stay"],
		["peace", _ask(FIRST_ID + 2, "peace", {"goods_sent": _empty_goods()}), ["accept", "refuse"], "offer peace"],
		["treaty", _ask(FIRST_ID + 3, "treaty_proposal", {"treaty": {"road_rights": true, "hospitality": true, "bundles": []}}),
			["accept", "counter", "refuse"], "propose a treaty"],
		["offer", _ask(FIRST_ID + 4, "offer", {"goods_sent": _goods(PAY_FOOD), "terms": "open"}), ["accept", "refuse"],
			"offer a trade"],
		["gift", _ask(FIRST_ID + 5, "offer", {"goods_sent": _goods(PAY_FOOD), "terms": HudDealingsVocab.TERMS_GIFT}),
			["accept", "refuse"], "offer a gift"],
		["proposal", _ask(FIRST_ID + 6, "proposal", {"goods_sent": _goods(PAY_FOOD), "goods_asked": _goods(PAY_FOOD)}),
			["accept", "counter", "refuse"], "propose a trade"],
		["counter", _ask(FIRST_ID + 7, "counter", {"goods_sent": _goods(PAY_FOOD), "goods_asked": _goods(PAY_FOOD)}),
			["accept", "counter", "refuse"], "want a different trade"],
		["reply", _ask(FIRST_ID + 8, "reply", {"goods_sent": _goods(PAY_FOOD), "goods_asked": _goods(PAY_FOOD)}),
			["accept", "refuse"], "name a return"],
	]
	for case in cases:
		var dealing: Dictionary = case[1]
		var id := int(dealing["id"])
		_push([dealing])
		await h._settle()
		var frame := "ask_%s" % String(case[0])
		h._assert_hud("%s: the card takes the stage" % frame, _stage().showing_id() == HudStageVocab.ask_surface(id))
		h._assert_hud("%s: the buttons are %s (got %s)" % [frame, str(case[2]), str(_button_ids(id))], _button_ids(id) == case[2])
		h._assert_hud("%s: the headline says %s" % [frame, String(case[3])],
			_card_texts(id).has(String(case[3])) and _card_texts(id).has(THEIR_NAME))
		h._assert_hud("%s: no coordinates, no countdown, no silence line" % frame, _no_coordinates(id)
			and not str(_card_texts(id)).contains("refus") and not str(_card_texts(id)).contains("turn left"))
		_assert_goods_icons(frame, id)
		_assert_card_link(frame, id)
		var named := _card(id).find_child(HudAskVocab.NODE_WHO, true, false) as Label
		h._assert_hud("%s: the people's name wears its colour" % frame,
			named != null and named.get_theme_color("font_color") == WarnOffPlaces.people_color(THEIRS))
		await h._save(frame)
		_commands.clear()
		_press(id, "refuse")
		var refuse := _last_command()
		h._assert_hud("%s: Refuse sends answer_dealing refuse (got %s)" % [frame, str(refuse)],
			String(refuse.get("command", "")) == HudDealingsVocab.COMMAND_ANSWER_DEALING
			and int(refuse.get("dealing_id", 0)) == id and String(refuse.get("answer", "")) == "refuse")
		h._assert_hud("%s: the card stays until the dealing leaves the section" % frame, h._hud.asks().holds(id))
		if String(case[0]) in ["peace", "treaty", "gift", "proposal", "reply", "stay_offer"]:
			_commands.clear()
			_press(id, "accept")
			var accept := _last_command()
			h._assert_hud("%s: Accept sends answer_dealing accept (got %s)" % [frame, str(accept)],
				int(accept.get("dealing_id", 0)) == id and String(accept.get("answer", "")) == "accept")
		_push([])
		await h._settle()
	var unnamed := _goods(PAY_FOOD)
	unnamed["materials"] = [{"material_id": NO_ART_MATERIAL, "amount": NO_ART_AMOUNT}]
	_push([_ask(FIRST_ID + 11, "offer", {"goods_sent": unnamed, "terms": "open"})])
	await h._settle()
	_assert_goods_icons("ask_no_art", FIRST_ID + 11)
	h._assert_hud("ask_no_art: a good with no art draws the dot, not a hole",
		_card(FIRST_ID + 11).find_children(HudAskVocab.NODE_GOODS_ICON, "", true, false).size() == 2
		and not (_card(FIRST_ID + 11).find_children(HudAskVocab.NODE_GOODS_ICON, "", true, false)[1] is TextureRect))
	await h._save("ask_no_art")
	_push([])
	await h._settle()
	var offer := _ask(FIRST_ID + 4, "offer", {"goods_sent": _goods(PAY_FOOD), "terms": "open"})
	_push([offer])
	await h._settle()
	_press(FIRST_ID + 4, "accept")
	h._assert_hud("offer: Accept opens the answer sheet and puts the card aside",
		not _stage().is_open(HudStageVocab.ask_surface(FIRST_ID + 4)))
	h._assert_hud("offer: the row still holds the turn", h._hud.asks().holds(FIRST_ID + 4) and _orb().has_blocking_entry())
	_push([])
	await h._settle()


# ---- the hold, the rows, the overflow ----------------------------------------------------------------------------------

func _hold_and_rows() -> void:
	_push([_ask(FIRST_ID, "demand", {"turns_left": MANY_TURNS})])
	await h._settle()
	var rows := _ask_rows()
	h._assert_hud("hold: one row per ask (%d)" % rows.size(), rows.size() == 1)
	h._assert_hud("hold: with turns to go the row warns and does not block",
		String(rows[0]["severity"]) == HudAttentionVocab.ATTENTION_SEVERITY_WARN and not _orb().has_blocking_entry())
	_push([_ask(FIRST_ID, "demand", {"turns_left": LAST_TURN})])
	await h._settle()
	rows = _ask_rows()
	h._assert_hud("hold: on its last turn the row is critical and blocking",
		String(rows[0]["severity"]) == HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL and bool(rows[0].get("blocking", false)))
	h._assert_hud("hold: End Turn is held (the orb's advance is blocked: '%s')" % _orb()._advance_block_label(),
		_orb().has_blocking_entry() and _orb()._advance_block_label() != "")
	h._assert_hud("hold: the generic dealing row is gone, so there is exactly one row for the ask",
		_orb()._entries.filter(func(e: Variant) -> bool:
			return String(e.get("kind", "")) == HudDealingsVocab.ATTENTION_KIND_DEALING).is_empty())
	var two := [_ask(FIRST_ID, "demand"), _ask(FIRST_ID + 1, "peace", {"goods_sent": _empty_goods()})]
	_push(two)
	await h._settle()
	h._assert_hud("two asks: the first has the stage, the second waits",
		_stage().showing_id() == HudStageVocab.ask_surface(FIRST_ID)
		and _stage().is_waiting(HudStageVocab.ask_surface(FIRST_ID + 1)))
	h._assert_hud("two asks: one row each (%d)" % _ask_rows().size(), _ask_rows().size() == 2)
	await h._save("ask_two_waiting")
	var many: Array = []
	for index in 5:
		many.append(_ask(FIRST_ID + index, "peace",
			{"goods_sent": _empty_goods(), "turns_left": LAST_TURN if index == 4 else MANY_TURNS}))
	_push(many)
	await h._settle()
	var capped := _ask_rows()
	h._assert_hud("overflow: %d rows, the last standing for the rest (%d)" % [HudAskVocab.ATTENTION_MAX_ROWS + 1, capped.size()],
		capped.size() == HudAskVocab.ATTENTION_MAX_ROWS + 1)
	var overflow := capped.filter(func(e: Dictionary) -> bool:
		return String(e["label"]) == HudAskVocab.ATTENTION_OVERFLOW_LABEL_FORMAT % 2)
	h._assert_hud("overflow: it blocks because an ask it stands for does, and says how many",
		overflow.size() == 1 and bool(overflow[0].get("blocking", false)))
	_push([])
	await h._settle()
	h._assert_hud("hold: with every ask answered nothing holds the turn", not _orb().has_blocking_entry() and _ask_rows().is_empty())


# ---- put aside, brought back, with the Peoples tab open ------------------------------------------------------------------------

func _put_aside_and_back(panel: BandCityPanel) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	var id := FIRST_ID + 2
	var dealing := _ask(id, "peace", {"goods_sent": _empty_goods()})
	_push([dealing])
	await h._settle()
	_card(id).closed.emit()
	await h._settle()
	h._assert_hud("aside: the card is off the stage", not _stage().is_open(HudStageVocab.ask_surface(id)))
	h._assert_hud("aside: its row still holds the turn", _orb().has_blocking_entry() and _ask_rows().size() == 1)
	_push([dealing])
	await h._settle()
	h._assert_hud("aside: a later frame does not reopen it", not _stage().is_open(HudStageVocab.ask_surface(id)))
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, id)
	await h._settle()
	h._assert_hud("aside: Open brings the card back with the Peoples tab open",
		_stage().showing_id() == HudStageVocab.ask_surface(id) and panel._active_tab == BandCityPanel.ZONE_PEOPLES)
	await h._save("ask_brought_back")
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, id)
	h._assert_hud("aside: Open on a card already showing keeps it in front", _stage().showing_id() == HudStageVocab.ask_surface(id))
	_push([dealing, _ask(id + 1, "demand")])
	await h._settle()
	h._hud.open_warn_places(THEIRS, _source())
	await h._settle()
	h._assert_hud("aside: Shared sites is in front of the card", _stage().showing_id() == HudStageVocab.ID_WARN_PLACES)
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, id)
	await h._settle()
	h._assert_hud("aside: Open puts the card in front of the screen that covered it",
		_stage().showing_id() == HudStageVocab.ask_surface(id))
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, id + 1)
	await h._settle()
	h._assert_hud("aside: Open on a waiting ask takes the stage", _stage().showing_id() == HudStageVocab.ask_surface(id + 1))
	h._hud.warn_places().close()
	_push([])
	await h._settle()


func _answered_elsewhere() -> void:
	var id := FIRST_ID + 3
	_push([_ask(id, "demand")])
	await h._settle()
	h._assert_hud("elsewhere: the card is up", h._hud.asks().holds(id))
	_push([])
	await h._settle()
	h._assert_hud("elsewhere: gone from the section, the card and its row go", not h._hud.asks().holds(id)
		and _ask_rows().is_empty() and not _stage().is_open(HudStageVocab.ask_surface(id)))


func _own_bands_stay_quiet() -> void:
	var own := _ask(FIRST_ID + 4, "offer", {"goods_sent": _goods(PAY_FOOD), "terms": "open", "sender_faction": 0,
		"receiver_faction": 0, "sender_band": int(_fx_band()["band_id"]) + 1})
	_push([own])
	await h._settle()
	h._assert_hud("own bands: no card for an offer between our bands", not h._hud.asks().holds(FIRST_ID + 4) and _stage().is_empty())
	h._assert_hud("own bands: the quiet Trade row stays and holds nothing",
		not _orb().has_blocking_entry() and _orb()._entries.any(func(e: Variant) -> bool:
			return String(e.get("kind", "")) == HudDealingsVocab.ATTENTION_KIND_DEALING))
	_push([])
	await h._settle()


# ---- the empty goods list ----------------------------------------------------------------------------------------------------

func _peace_with_nothing() -> void:
	var peace := _ask(FIRST_ID + 5, "peace", {"goods_sent": _empty_goods()})
	var bid := int(peace["receiver_band"])
	var words := DealingsRoster.what_text(peace, DealingsRoster.DIRECTION_INCOMING, bid, h._hud._band_labor)
	h._assert_hud("peace: an offer with an empty goods dict reads 'They offer peace' (got '%s')" % words,
		words == HudWarnVocab.ANSWER_PEACE)
	var with_goods := _ask(FIRST_ID + 5, "peace", {"goods_sent": _goods(PAY_FOOD)})
	var goods_words := DealingsRoster.what_text(with_goods, DealingsRoster.DIRECTION_INCOMING, bid, h._hud._band_labor)
	h._assert_hud("peace: with goods it still names them (got '%s')" % goods_words, goods_words.begins_with("They offer peace, with"))
	_push([peace])
	await h._settle()
	h._assert_hud("peace: the card shows no goods and no terms line",
		_card(FIRST_ID + 5).find_child(HudAskVocab.NODE_GOODS, true, false) == null
		and _card(FIRST_ID + 5).find_child(HudAskVocab.NODE_TERMS, true, false) == null)
	_push([])
	await h._settle()


# ---- the place, Show on map, Pay to stay -----------------------------------------------------------------------------------

func _pay_and_place() -> void:
	var id := FIRST_ID + 6
	_push([_ask(id, "demand")])
	await h._settle()
	var card := _card(id)
	h._assert_hud("place: the demand card heads the place as Shared sites does",
		card.find_child(WarnPlaceHeader.NODE_HEADER, true, false) != null
		and card.find_child(WarnPlaceHeader.NODE_NEAREST, true, false) != null
		and card.find_child(HudAskVocab.NODE_PLACE_LINK, true, false) != null)
	(card.find_child(HudAskVocab.NODE_PLACE_LINK, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("place: Show on map opens Shared sites on that place",
		_stage().showing_id() == HudStageVocab.ID_WARN_PLACES
		and WarnOffState.same_source(h._hud.warn_places().picked_source(), _source()))
	h._hud.warn_places().close()
	_press(id, "pay")
	await h._settle()
	h._assert_hud("place: Pay to stay opens Shared sites with the pay form",
		_stage().showing_id() == HudStageVocab.ID_WARN_PLACES and h._hud.warn_places()._sheet == HudWarnVocab.SHEET_STAY)
	h._hud.warn_places().close()
	_push([])
	await h._settle()
	var stay := _ask(id + 1, "stay_offer", {"pay_goods": _goods(PAY_FOOD), "stay_turns": STAY_TURNS})
	_push([stay])
	await h._settle()
	_press(id + 1, "counter")
	await h._settle()
	h._assert_hud("place: a stay offer's Counter opens the Shared sites form",
		_stage().showing_id() == HudStageVocab.ID_WARN_PLACES and h._hud.warn_places()._sheet == HudWarnVocab.SHEET_STAY)
	h._hud.warn_places().close()
	_push([])
	await h._settle()


func _wide_and_narrow() -> void:
	var id := FIRST_ID + 7
	_push([_ask(id, "stay_offer", {"pay_goods": _goods(PAY_FOOD), "stay_turns": STAY_TURNS})])
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, NARROW_LEFT_RESERVE, false)
	await h._settle()
	var region: Rect2 = h._hud.stage().region().get_global_rect()
	var rect := _card(id).get_global_rect()
	h._assert_hud("narrow: the card lies inside the stage",
		rect.position.x >= region.position.x - HEIGHT_TOLERANCE and rect.end.x <= region.end.x + HEIGHT_TOLERANCE
		and rect.end.y <= region.end.y + HEIGHT_TOLERANCE)
	await h._save("ask_narrow")
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, 0.0, false)
	h.get_window().borderless = true
	h.get_window().size = ULTRAWIDE
	for _frame in ULTRAWIDE_SETTLE_FRAMES:
		await h.get_tree().process_frame
	_stage().refit_room()
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	var wide_region: Rect2 = h._hud.stage().region().get_global_rect()
	var wide_card := _card(id).get_global_rect()
	h._assert_hud("ultrawide: the card keeps its width (%.0f)" % wide_card.size.x,
		wide_card.size.x <= HudAskVocab.PANEL_WIDTH + HEIGHT_TOLERANCE)
	h._assert_hud("ultrawide: the card stays centred in the stage (card %.0f, stage %.0f)"
		% [wide_card.get_center().x, wide_region.get_center().x],
		absf(wide_card.get_center().x - wide_region.get_center().x) <= CENTRE_TOLERANCE)
	var wide_image: Image = h.get_viewport().get_texture().get_image()
	if wide_image == null:
		push_warning("ui_preview: null image (dummy renderer?) -- skipping ask_ultrawide.png")
	else:
		h._assert_hud("ultrawide: the frame is %s (got %s)" % [str(ULTRAWIDE), str(wide_image.get_size())],
			wide_image.get_size() == ULTRAWIDE)
		if wide_image.save_png("%s/ask_ultrawide.png" % h.OUT_DIR) != OK:
			h._fail("failed to save ask_ultrawide")
		else:
			print("ui_preview: saved ask_ultrawide.png")
	h.get_window().borderless = false
	h._pin_canvas(h.get_window())
	await h._settle()
	_push([])
	await h._settle()


# ---- B: the answers --------------------------------------------------------------------------------------------------------

func _event(seq: int, tick: int, kind: String, detail: String, faction: int = 0) -> Dictionary:
	return {"seq": seq, "tick": tick, "kind": kind, "faction": faction, "label": "", "detail": detail}


func _replies() -> DealingReplyController:
	return h._hud.replies()


func _words() -> Array:
	var out: Array = []
	var panel := _replies().panel()
	if panel == null:
		return out
	for node in panel.find_children(HudReplyVocab.NODE_WORD, "Label", true, false):
		out.append((node as Label).text.substr(2))
	return out


func _reply_words() -> void:
	h._hud.reset_world_state()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME},
		{"faction": THEIRS_TWO, "name": THEIR_TWO_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	h._hud.update_warn_off(_section())
	_real_places()
	var tile := "source=tile:%d,%d" % [SOURCE_X, SOURCE_Y]
	h._hud.ingest_command_events([
		_event(SEQ_BASE + 1, TURN, "dealing", "status=left with=%d %s by=%d" % [THEIRS, tile, THEIRS]),
		_event(SEQ_BASE + 2, TURN, "dealing", "status=accepted dealing=7 kind=demand destination=12 with=%d %s" % [THEIRS, tile]),
		_event(SEQ_BASE + 3, TURN, "dealing", "status=refused dealing=8 kind=demand destination=12 with=%d %s" % [THEIRS, tile]),
		_event(SEQ_BASE + 4, TURN - 1, "dealing",
			"status=expired dealing=9 kind=stay_offer destination=12 with=%d source=herd:%s" % [THEIRS_TWO, HERD_ID]),
		_event(SEQ_BASE + 5, TURN - 1, "dealing", "status=countered dealing=10 kind=proposal destination=12 with=%d" % THEIRS_TWO),
		_event(SEQ_BASE + 6, TURN - 1, "dealing", "status=failed dealing=11 kind=exchange destination=12 with=%d" % THEIRS),
		_event(SEQ_BASE + 7, TURN - 1, "dealing",
			"status=withdrawn kind=demand carrier=envoy destination=12 reported=envoy with=%d %s" % [THEIRS, tile]),
		_event(SEQ_BASE + 8, TURN - 1, "dealing",
			"status=withdrawn dealing=12 kind=treaty_proposal destination=12 with=%d reason=link_broken" % THEIRS),
		_event(SEQ_BASE + 9, TURN - 1, "treaty", "status=accepted dealing=13 kind=treaty_proposal destination=12 with=%d" % THEIRS),
		_event(SEQ_BASE + 10, TURN, "dealing", "status=posted dealing=14 kind=demand carrier=road destination=12 %s" % tile),
		_event(SEQ_BASE + 11, TURN, "dealing",
			"status=refused dealing=15 kind=offer destination=12 from=%d sender=%d band=3" % [THEIRS, THEIRS], THEIRS),
		_event(SEQ_BASE + 12, TURN, "dealing", "status=settled dealing=16 kind=exchange destination=12 with=%d" % THEIRS),
		_event(SEQ_BASE + 13, TURN, "dealing", "status=left with=%d %s by=0" % [THEIRS, tile]),
		_event(SEQ_BASE + 14, TURN - 2, "dealing", "status=refused dealing=17 kind=offer destination=12 with=%d" % THEIRS),
	])
	_replies().flush_now()
	await h._settle()
	var expected := ["Left", "Refused", "No answer", "Want something else", "Fell through", "Nothing said", "Road broken", "Agreed"]
	h._assert_hud("replies: the words in arrival order, the demand's accepted, posted, receiver copies, settled, our own leaving and an old line left out (got %s)" % str(_words()),
		_words() == expected)
	h._assert_hud("replies: one panel on the stage",
		_stage().showing_id() == HudStageVocab.ID_REPLIES and _replies().row_count() == expected.size())
	var panel := _replies().panel()
	var word_nodes := panel.find_children(HudReplyVocab.NODE_WORD, "Label", true, false)
	h._assert_hud("replies: Left is healthy, Refused danger, the rest warn",
		(word_nodes[0] as Label).get_theme_color("font_color") == HudStyle.HEALTHY
		and (word_nodes[1] as Label).get_theme_color("font_color") == HudStyle.DANGER
		and (word_nodes[2] as Label).get_theme_color("font_color") == HudStyle.WARN)
	h._assert_hud("replies: the people's name wears its colour",
		(panel.find_children(HudReplyVocab.NODE_WHO, "Label", true, false)[0] as Label).get_theme_color("font_color")
		== WarnOffPlaces.people_color(THEIRS))
	await _settle_frames()
	_assert_place_rows("words")
	await h._save("replies_words")
	var before := _replies().row_count()
	h._hud.ingest_command_events([_event(SEQ_BASE + 1, TURN, "dealing", "status=left with=%d %s by=%d" % [THEIRS, tile, THEIRS])])
	_replies().flush_now()
	h._assert_hud("replies: a line seen again is not taken twice", _replies().row_count() == before)


func _answered_has_replies() -> bool:
	return _orb()._answered.any(func(e: Variant) -> bool: return String(e.get("label", "")) == HudStageVocab.TITLE_REPLIES)


func _reply_timing() -> void:
	var count := _replies().row_count()
	h._hud.ingest_command_events([_event(SEQ_BASE + 20, TURN, "dealing",
		"status=refused dealing=20 kind=offer destination=12 with=%d" % THEIRS_TWO)])
	_replies().flush_now()
	await h._settle()
	h._assert_hud("timing: a reply while the panel is open joins it",
		_replies().row_count() == count + 1 and _stage().showing_id() == HudStageVocab.ID_REPLIES)
	_replies().panel().closed.emit()
	await h._settle()
	h._assert_hud("timing: closed, the panel is off the stage and the orb has a way back",
		not _stage().is_open(HudStageVocab.ID_REPLIES) and _answered_has_replies())
	h._hud.ingest_command_events([_event(SEQ_BASE + 21, TURN - 1, "dealing",
		"status=expired dealing=21 kind=offer destination=12 with=%d" % THEIRS)])
	_replies().flush_now()
	await h._settle()
	h._assert_hud("timing: after it was closed a new reply asks again with the turn's rows",
		_stage().showing_id() == HudStageVocab.ID_REPLIES and _replies().row_count() == count + 2)
	_replies().panel().closed.emit()
	await h._settle()
	h._hud.update_overlay(TURN + 1, {})
	await h._settle()
	h._assert_hud("timing: the turn changing drops the panel and the way back",
		_replies().row_count() == 0 and not _stage().is_open(HudStageVocab.ID_REPLIES) and not _answered_has_replies())
	h._hud.ingest_command_events([_event(SEQ_BASE + 22, TURN, "dealing",
		"status=refused dealing=22 kind=offer destination=12 with=%d" % THEIRS)])
	_replies().flush_now()
	h._assert_hud("timing: last turn's mid-turn line is still this turn's resolution", _replies().row_count() == 1)
	h._hud.ingest_command_events([_event(SEQ_BASE + 23, TURN - 1, "dealing",
		"status=refused dealing=23 kind=offer destination=12 with=%d" % THEIRS)])
	_replies().flush_now()
	h._assert_hud("timing: an older line is ignored", _replies().row_count() == 1)
	h._hud.update_overlay(TURN, {})
	await h._settle()


func _reply_actions() -> void:
	h._hud.reset_world_state()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	_real_places()
	var tile := "source=tile:%d,%d" % [SOURCE_X, SOURCE_Y]
	var proposal := _ask(FIRST_ID + 9, "proposal", {"goods_sent": _goods(PAY_FOOD), "goods_asked": _goods(PAY_FOOD)})
	_push([proposal])
	await h._settle()
	h._hud.asks().put_aside(FIRST_ID + 9)
	h._hud.ingest_command_events([
		_event(SEQ_BASE + 30, TURN, "dealing", "status=refused dealing=30 kind=demand destination=12 with=%d %s" % [THEIRS, tile]),
		_event(SEQ_BASE + 31, TURN, "dealing", "status=countered dealing=31 kind=proposal destination=12 with=%d" % THEIRS)])
	_replies().flush_now()
	await h._settle()
	var panel := _replies().panel()
	var soldiers := panel.find_child("%s_0" % HudReplyVocab.NODE_ACTION, true, false) as Button
	var answer := panel.find_child("%s_1" % HudReplyVocab.NODE_ACTION, true, false) as Button
	var block: String = h._hud._warn_off.send_block(_source(), THEIRS)
	h._assert_hud("actions: Send soldiers is on the refused demand, greyed with its reason as Shared sites does",
		_reads(soldiers, HudWarnVocab.ACTION_SEND_SOLDIERS) and soldiers.disabled == (block != "")
		and (block == "" or soldiers.tooltip_text.ends_with(block)))
	h._assert_hud("actions: Answer is on the counter while their ask stands",
		_reads(answer, HudReplyVocab.ANSWER_LABEL))
	await _settle_frames()
	_assert_list_fits("two answers, one with a button", 2)
	_assert_place_rows("two answers")
	await h._save("replies_actions")
	_stage().not_now(HudStageVocab.ID_REPLIES)
	await h._settle()
	answer.pressed.emit()
	await h._settle()
	h._assert_hud("actions: Answer brings that people's ask forward",
		_stage().showing_id() == HudStageVocab.ask_surface(FIRST_ID + 9))
	_push([])
	await h._settle()
	_replies().reopen()
	await h._settle()
	h._assert_hud("actions: with the ask gone the link is gone",
		_replies().panel().find_child("%s_1" % HudReplyVocab.NODE_ACTION, true, false) == null)
	var name_link := _replies().panel().find_child(HudReplyVocab.NODE_WHAT, true, false)
	h._assert_hud("actions: a place's name is a link", name_link is Button)
	if name_link is Button:
		(name_link as Button).pressed.emit()
		await h._settle()
		h._assert_hud("actions: it shows the place on Shared sites", _stage().showing_id() == HudStageVocab.ID_WARN_PLACES)
	h._hud.warn_places().close()
	await h._settle()


func _settle_frames() -> void:
	await h._settle()
	for _frame in LIST_SETTLE_FRAMES:
		await h.get_tree().process_frame


func _list() -> ScrollContainer:
	return _replies().panel().find_child(HudReplyVocab.NODE_LIST, true, false) as ScrollContainer


## Every visible row lies wholly in the list; at `ROWS_MAX_VISIBLE` rows or fewer nothing scrolls, past it the list ends on
## a whole row and scrolls.
func _assert_list_fits(tag: String, count: int) -> void:
	var list := _list()
	var column: Control = list.get_child(0).get_child(0)
	var shown := mini(count, HudReplyVocab.ROWS_MAX_VISIBLE)
	var rect := list.get_global_rect()
	var inside := true
	for index in shown:
		var row_rect := (column.get_child(index) as Control).get_global_rect()
		inside = inside and row_rect.position.y >= rect.position.y - LIST_EPSILON and row_rect.end.y <= rect.end.y + LIST_EPSILON
	h._assert_hud("rows %s: the %d visible rows lie wholly in the list (list %s)" % [tag, shown, str(rect)], inside)
	var scrolls := column.get_combined_minimum_size().y > list.size.y + LIST_EPSILON
	h._assert_hud("rows %s: %s" % [tag, "the list scrolls" if count > HudReplyVocab.ROWS_MAX_VISIBLE else "no scroll"],
		scrolls == (count > HudReplyVocab.ROWS_MAX_VISIBLE))
	var bar := list.get_v_scroll_bar()
	if scrolls:
		var word := _replies().panel().find_child(HudReplyVocab.NODE_WORD, true, false) as Control
		h._assert_hud("rows %s: a gap keeps the scrollbar off the answer word" % tag,
			word.get_global_rect().end.x + HudReplyVocab.SCROLLBAR_GAP - LIST_EPSILON <= bar.get_global_rect().position.x)


## A place's name sits left, right beside its icon, in body type, and is still a link.
func _assert_place_rows(tag: String) -> void:
	var links: Array = _replies().panel().find_children(HudReplyVocab.NODE_WHAT, "Button", true, false)
	h._assert_hud("place %s: there are place links" % tag, not links.is_empty())
	for link_variant in links:
		var link := link_variant as Button
		var icon := link.get_parent().find_child(HudReplyVocab.NODE_ICON, false, false) as Control
		var gap := link.get_global_rect().position.x - icon.get_global_rect().end.x
		h._assert_hud("place %s: '%s' starts within the gap of its icon (%.1f)" % [tag, link.text, gap],
			gap >= -LIST_EPSILON and gap <= float(HudWarnVocab.HEADER_GAP) + EDGE_EPSILON)
		h._assert_hud("place %s: '%s' is body size, left aligned, a pointing-hand link" % [tag, link.text],
			link.get_theme_font_size("font_size") == HudReplyVocab.BODY_FONT_SIZE
			and link.alignment == HORIZONTAL_ALIGNMENT_LEFT and link.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND
			and link.get_theme_color("font_hover_color") == HudStyle.SIGNAL)


func _reply_rows_of(count: int, with_buttons: bool) -> Array:
	var tile := "source=tile:%d,%d" % [SOURCE_X, SOURCE_Y]
	var events: Array = []
	for index in count:
		var id := 100 + index
		if with_buttons:
			events.append(_event(SEQ_BASE + 100 + index, TURN, "dealing",
				"status=refused dealing=%d kind=demand destination=12 with=%d %s" % [id, THEIRS, tile]))
		else:
			events.append(_event(SEQ_BASE + 100 + index, TURN, "dealing",
				"status=refused dealing=%d kind=offer destination=12 with=%d" % [id, THEIRS]))
	return events


## A "they left" reply's place link: Shared sites no longer lists a place they left, so the link goes to that hex on the map;
## a herd no longer in view has no hex, so no link.
func _reply_place_links() -> void:
	h._hud.reset_world_state()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	h._hud.update_warn_off(_section())
	_real_places()
	var tile := "source=tile:%d,%d" % [SOURCE_X, SOURCE_Y]
	h._hud.ingest_command_events([
		_event(SEQ_BASE + 40, TURN, "dealing", "status=left with=%d %s by=%d" % [THEIRS, tile, THEIRS]),
		_event(SEQ_BASE + 41, TURN, "dealing", "status=left with=%d source=herd:%s by=%d" % [THEIRS, HERD_ID, THEIRS])])
	_replies().flush_now()
	await h._settle()
	var links: Array = _replies().panel().find_children(HudReplyVocab.NODE_WHAT, "Button", true, false)
	h._assert_hud("place links: while both places are listed both names are links (%d)" % links.size(), links.size() == 2)
	# They leave both places, and the herd is out of view.
	var left := _section()
	left["foreign_workings"] = []
	h._hud.update_warn_off(left)
	h._hud._band_labor.set_world_herds([])
	_replies().refresh()
	await h._settle()
	links = _replies().panel().find_children(HudReplyVocab.NODE_WHAT, "Button", true, false)
	h._assert_hud("place links: a herd no longer in view has no link, the tile's name still does (%d)" % links.size(), links.size() == 1)
	var focused: Array = []
	var focus := func(x: int, y: int) -> void: focused.append(Vector2i(x, y))
	h._hud.alert_focus_requested.connect(focus)
	var before: String = _stage().showing_id()
	(links[0] as Button).pressed.emit()
	await h._settle()
	h._hud.alert_focus_requested.disconnect(focus)
	h._assert_hud("place links: a place no longer listed goes to its hex on the map, not to Shared sites (%s)" % str(focused),
		focused == [Vector2i(SOURCE_X, SOURCE_Y)] and _stage().showing_id() == before
		and not h._hud.warn_places().is_open())
	h._hud.update_warn_off(_section())


func _twelve_rows() -> void:
	var heights: Array = []
	for count in [1, 2, SIX_ROWS, SEVEN_ROWS, TWELVE]:
		for with_buttons in [false, true]:
			h._hud.reset_world_state()
			FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
			h._hud.update_overlay(TURN, {})
			h._hud.update_band_alerts([_fx_band()])
			h._hud.update_warn_off(_section())
			_real_places()
			h._hud.ingest_command_events(_reply_rows_of(count, with_buttons))
			_replies().flush_now()
			await _settle_frames()
			_assert_list_fits("%d%s" % [count, " with buttons" if with_buttons else ""], count)
			if with_buttons:
				_assert_place_rows("%d rows" % count)
			if count >= SIX_ROWS and with_buttons:
				heights.append(_replies().panel().size.y)
			if count == TWELVE and with_buttons:
				await h._save("replies_twelve")
	h._assert_hud("twelve: the card is as tall past the cap as at it (%s)" % str(heights),
		absf(float(heights[0]) - float(heights[heights.size() - 1])) <= HEIGHT_TOLERANCE)


func _asks_before_replies() -> void:
	h._hud.reset_world_state()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	_push([_ask(FIRST_ID + 10, "peace", {"goods_sent": _empty_goods()})])
	h._hud.ingest_command_events([_event(SEQ_BASE + 200, TURN, "dealing",
		"status=refused dealing=40 kind=offer destination=12 with=%d" % THEIRS)])
	await h.get_tree().process_frame
	await h._settle()
	h._assert_hud("both at once: the ask takes the stage and the answers wait",
		_stage().showing_id() == HudStageVocab.ask_surface(FIRST_ID + 10) and _stage().is_waiting(HudStageVocab.ID_REPLIES))
	await h._save("ask_before_replies")
	_push([])
	await h._settle()


# ---- C: the event bar --------------------------------------------------------------------------------------------------------

func _event_bar_rungs() -> void:
	var notable := {
		"them leaving": ["dealing", "status=left with=1 source=tile:3,3 by=1"],
		"a promise broken": ["dealing", "status=promise_broken with=1 source=tile:3,3 by=1"],
		"a payment made": ["dealing", "status=paid kind=stay_offer with=1 source=herd:55"],
		"a payment failed": ["dealing", "status=payment_failed with=1 source=tile:3,3 by=1"],
		"a payment lost": ["dealing", "status=payment_lost with=1 source=tile:3,3 by=1"],
		"a treaty accepted": ["treaty", "status=accepted dealing=7 kind=treaty_proposal destination=12 with=9"],
		"a treaty refused": ["treaty", "status=refused dealing=7 kind=treaty_proposal destination=12 with=9"],
		"a treaty expired": ["treaty", "status=expired dealing=7 kind=treaty_proposal destination=12 with=9"],
		"a treaty countered": ["treaty", "status=countered dealing=7 kind=treaty_proposal destination=12 with=9"],
		"a dealing countered": ["dealing", "status=countered dealing=7 kind=proposal destination=12 with=9"],
		"an envoy home": ["dealing", "status=accepted kind=treaty_proposal carrier=envoy destination=12 reported=envoy with=9"],
	}
	for label in notable:
		var pair: Array = notable[label]
		h._assert_hud("event bar: %s is Notable" % label, HudEventVocab.is_notable_dealing_line(pair[0], pair[1]))
	var routine := {
		"our own leaving": ["dealing", "status=left with=1 source=tile:3,3 by=0"],
		"a post": ["dealing", "status=posted dealing=7 kind=demand carrier=road destination=12 source=tile:3,3"],
		"a settled trade": ["dealing", "status=settled dealing=7 kind=exchange destination=12 with=9"],
		"a treaty ending": ["treaty", "status=ended with=1 breaker=0"],
	}
	for label in routine:
		var pair: Array = routine[label]
		h._assert_hud("event bar: %s stays Routine" % label, not HudEventVocab.is_notable_dealing_line(pair[0], pair[1]))


# ---- the marks ---------------------------------------------------------------------------------------------------------

func _marks_match() -> void:
	var us := HudConst.PLAYER_FACTION_ID
	var panel := WarnPlacesPanel.new()
	h.add_child(panel)
	for state in WarnOffPlaces.ROW_STATES:
		var row_mark := WarnHexMark.for_state(String(state), us, THEIRS)
		panel.render({WarnPlacesPanel.P_PEOPLE: THEIRS, WarnPlacesPanel.P_NAME: THEIR_NAME,
			WarnPlacesPanel.P_PLACE: {"name": "Land", "mark": "land", "species": "", "x": SOURCE_X, "y": SOURCE_Y, "near": {}},
			WarnPlacesPanel.P_NEAREST: "", WarnPlacesPanel.P_STANDS: {"text": "x", "second": "y", "state": String(state)},
			WarnPlacesPanel.P_ACTIONS: [], WarnPlacesPanel.P_CHIPS: []})
		var card_mark := panel.find_child(WarnPlacesPanel.NODE_STANDS_MARK, true, false) as WarnHexMark
		h._assert_hud("marks: %s: the card's mark has the row's state, fill and edge" % String(state),
			card_mark != null and card_mark.state() == row_mark.state() and card_mark.fill_kind() == row_mark.fill_kind()
			and card_mark.edge_kind() == row_mark.edge_kind() and card_mark.fill_color() == row_mark.fill_color()
			and card_mark.edge_color() == row_mark.edge_color())
		h._assert_hud("marks: %s: it is the card's one size and centred on its line" % String(state),
			card_mark != null and card_mark.custom_minimum_size == WarnHexMark.CARD_MARK_SIZE
			and card_mark.size_flags_vertical == Control.SIZE_SHRINK_CENTER)
	var outline := panel.find_child(WarnPlacesPanel.NODE_PEOPLE_MARK, true, false) as WarnHexMark
	h._assert_hud("marks: the people's name leads with their outline hex, in their colour",
		outline != null and outline.edge_color() == WarnOffPlaces.people_color(THEIRS) and outline.state() == ""
		and outline.custom_minimum_size == WarnHexMark.CARD_MARK_SIZE)
	panel.queue_free()
	await h.get_tree().process_frame


# ---- the faces beside the people's name ---------------------------------------------------------------------------------------

const CUT_WARY := -0.2
const CUT_FRIENDLY := 0.2
const CUT_WORD_DOUBTED := -0.2
const CUT_WORD_TRUSTED := 0.1
## The contrast the feature ink must keep against every colour the game gives a people.
const MIN_INK_CONTRAST := 4.0
const PEOPLE_COLOURS_CHECKED := 40


func _row(faction: int, total: float, word_total: float) -> Dictionary:
	return {"other_faction": faction, "gifts": 0.0, "exchanges": 0.0, "stationed": 0.0, "link": 0.0, "treaty": 0.0,
		"breach": 0.0, "total": total, "reported_turn": TURN - 2, "word_kept": 0.0, "word_broken": 0.0,
		"word_unpaid": 0.0, "word_total": word_total}


func _luminance(color: Color) -> float:
	var parts: Array = []
	for channel in [color.r, color.g, color.b]:
		parts.append(channel / 12.92 if channel <= 0.03928 else pow((channel + 0.055) / 1.055, 2.4))
	return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]


func _faces_on_the_card() -> void:
	h._hud.update_goodwill({"known": [_row(THEIRS, -0.5, CUT_WORD_TRUSTED + 0.05)],
		"own": [_row(THEIRS, 0.5, CUT_WORD_DOUBTED - 0.1)],
		"cuts": {"wary_below": CUT_WARY, "friendly_above": CUT_FRIENDLY,
			"word_doubted_below": CUT_WORD_DOUBTED, "word_trusted_above": CUT_WORD_TRUSTED}})
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	h._hud.open_warn_places(THEIRS, _source())
	await h._settle()
	var panel: WarnPlacesPanel = h._hud.warn_places().panel()
	var card: Array = panel.find_children("*", "Control", true, false).filter(func(n: Node) -> bool: return n is RegardFace)
	var specs := RegardFace.specs(h._hud._band_labor, THEIRS)
	h._assert_hud("faces: the card shows two faces beside the name, theirs then ours (%d)" % card.size(), card.size() == 2
		and (card[0] as RegardFace).spec() == specs[RegardFace.SIDE_THEIRS]
		and (card[1] as RegardFace).spec() == specs[RegardFace.SIDE_OURS])
	h._assert_hud("faces: sides are never swapped (their ring gold, ours broken)",
		specs[RegardFace.SIDE_THEIRS]["ring"] == RegardFace.RING_TRUSTED and specs[RegardFace.SIDE_OURS]["ring"] == RegardFace.RING_DOUBTED
		and specs[RegardFace.SIDE_THEIRS]["mood"] == HudDealingsVocab.WORD_WARY
		and specs[RegardFace.SIDE_OURS]["mood"] == HudDealingsVocab.WORD_FRIENDLY)
	var title := panel.find_child("WarnPeopleName", true, false) as Control
	h._assert_hud("faces: they sit right of the name and clear of the card's edge",
		(card[0] as Control).get_global_rect().position.x >= title.get_global_rect().position.x
		and (card[1] as Control).get_global_rect().end.x <= panel.card().get_global_rect().end.x)
	var ink_luminance := _luminance(RegardFace.FEATURE_INK)
	var worst := 99.0
	for id in PEOPLE_COLOURS_CHECKED:
		var fill := _luminance(WarnOffPlaces.people_color(id))
		worst = minf(worst, (maxf(fill, ink_luminance) + 0.05) / (minf(fill, ink_luminance) + 0.05))
	h._assert_hud("faces: the feature ink keeps %.1f:1 on every people colour (worst %.2f)" % [MIN_INK_CONTRAST, worst],
		worst >= MIN_INK_CONTRAST)
	await h._save("warn_places_faces")
	h._hud.warn_places().close()
	h._hud.update_goodwill({"known": [], "own": [], "cuts": {}})
	await h._settle()


# ---- the envoy's walk home ---------------------------------------------------------------------------------------------------

func _state_of(source: Dictionary) -> String:
	var places := WarnOffPlaces.places_for(THEIRS, WarnOffPlaces.context(h._hud._band_labor, 0))
	var at := WarnOffPlaces.index_of_source(places, source)
	return String(places[at]["state"]) if at >= 0 else ""


func _on_the_way(returning: bool) -> Dictionary:
	var section := _section()
	section["on_the_way"] = [{"from": 0, "to": THEIRS, "kind": "stay_offer", "source": _source(), "party": 7,
		"returning": returning}]
	return section


func _plain_buttons() -> bool:
	var panel: WarnPlacesPanel = h._hud.warn_places().panel()
	return panel.find_child(WarnPlacesPanel.NODE_ACTION_PREFIX + "tell", true, false) != null \
		or panel.find_child(WarnPlacesPanel.NODE_ACTION_PREFIX + "stay", true, false) != null


func _envoy_walk() -> void:
	h._hud.reset_world_state()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts([_fx_band()])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_on_the_way(false))
	h._hud.open_warn_places(THEIRS, _source())
	await h._settle()
	var panel: WarnPlacesPanel = h._hud.warn_places().panel()
	var walking := panel.find_child("WarnStandsSecond", true, false) as Label
	h._assert_hud("envoy: walking out reads Envoy on the way, with the dashed mark",
		walking != null and walking.text == HudWarnVocab.STANDS_ON_THE_WAY
		and panel.find_child(WarnPlacesPanel.NODE_STANDS_MARK, true, false) != null and not _plain_buttons())
	# The envoy stands in their camp while the offer is pending: still waiting, no plain buttons.
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([_ask(FIRST_ID + 20, "stay_offer", {"sender_faction": 0, "receiver_faction": THEIRS,
		"receiver_band": THEIR_BAND, "sender_band": int(_fx_band()["band_id"]), "turns_left": 2})])
	await h._settle()
	h._hud.warn_places().render()
	await h._settle()
	h._assert_hud("envoy: waiting in their camp shows no plain buttons", not _plain_buttons())
	h._hud.update_dealings([])
	h._hud.update_warn_off(_on_the_way(true))
	h._hud.warn_places().render()
	await h._settle()
	var home := panel.find_child("WarnStandsSecond", true, false) as Label
	h._assert_hud("envoy: coming home reads Envoy coming home with its hover, still waiting and not the plain buttons",
		home != null and home.text == HudWarnVocab.STANDS_COMING_HOME
		and (panel.find_child("WarnStands", true, false) as Control).tooltip_text == HudWarnVocab.TIP_COMING_HOME and not _plain_buttons())
	var refused := _section()
	refused["refused_demands"] = [{"source": _source(), "faction": THEIRS}]
	h._assert_hud("envoy: a refused demand does not show while the envoy walks home",
		_state_of(_source()) == WarnOffPlaces.STATE_WAITING)
	await h._save("warn_places_envoy_home")
	h._hud.warn_places().close()
	await h._settle()
	h._hud.update_warn_off(refused)
	h._hud.ingest_command_events([_event(SEQ_BASE + 300, TURN, "dealing",
		"status=refused dealing=50 kind=stay_offer destination=12 reported=envoy with=%d source=tile:%d,%d" % [THEIRS, SOURCE_X, SOURCE_Y])])
	_replies().flush_now()
	await h._settle()
	h._assert_hud("envoy: the turn the row goes the answers panel says Refused",
		_stage().showing_id() == HudStageVocab.ID_REPLIES and _words() == ["Refused"])
	h._hud.warn_places().close()
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	await h._settle()
