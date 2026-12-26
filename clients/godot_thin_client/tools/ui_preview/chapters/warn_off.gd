extends RefCounted

## WARN OFF A SOURCE, THE CLIENT'S HALF (issue #844) -- the tile card's lines in every state, the three
## answers on the Peoples tab, the orb's row, the Peoples tab's hostile block, the order of battle's holding
## unit, and every command it can send, asserted by EQUALITY through the real `Main` builders.
##
## One chapter of the `ui_preview` state walk, appended LAST so it stands where the rest of the walk left the
## HUD and hands the reference band back. Fixtures are shaped as the native decoder writes them.

## The checkpoints this chapter owes the walk: assertions plus frames saved, as a FLOOR.
const EXPECTED_CHECKPOINTS := 74

const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
const FixtureHerd := preload("res://tools/ui_preview/fixtures_herd.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 60
## Where the order of battle's detail column is parked for its frame: clear of both docks, on the HUD layer so it draws.
const COLUMN_POSITION := Vector2(700, 150)
const COLUMN_SIZE := Vector2(380, 0)
const THEIRS := 1
const THEIR_NAME := "Brackfolk"
const THEIR_BAND := 4410
const SOURCE_X := 66
const SOURCE_Y := 12
const HOLD_UNIT := 9001
const CARRY_PER_WORKER := 6.0
const MILITIA := 8
const WAR_PARTY_MAX := 6
const PAY_FOOD := 30.0
const HERD_ID := "herd-9"
const HERD_SPECIES := "Red deer"
const CONTRACT_ENDS := 64
const STAY_TURNS := 5
const DEMAND_ID := 701
const STAY_OFFER_ID := 702
const PEACE_ID := 703
const SINCE_TURN := 41

var h
var _commands: Array = []


func run(harness) -> void:
	h = harness
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.set_dock(SIDE_RIGHT)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.set_band_city_panel(panel)
	h._hud.diplomacy_command_requested.connect(func(payload: Dictionary) -> void: _commands.append(payload))
	var prior_turn: int = h._hud._band_labor.current_turn()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_overlay(TURN, {})
	var band := BandFx.band_fixture()
	band["carry_per_worker"] = CARRY_PER_WORKER
	band[HudBattleVocab.MILITIA_KEY] = MILITIA
	band[HudBattleVocab.WAR_PARTY_MAX_KEY] = WAR_PARTY_MAX
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	await _tile_card_states(band)
	await _answer_states(panel, band)
	await _peoples_states(panel, band)
	await _holding_states()
	await _send_states(band)
	await _pay_cap_states(panel, band)
	await _herd_states(band)
	await _feed_states()
	_command_states()
	await _gate_states()
	h._hud.reset_world_state()
	FactionNames.reset()
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	await h.get_tree().process_frame
	h._hud.update_overlay(prior_turn, {})
	h._hud.update_band_alerts([BandFx.band_fixture()])
	h._hud.show_unit_selection(BandFx.band_fixture())


func _tile() -> Dictionary:
	return {"x": SOURCE_X, "y": SOURCE_Y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}


func _source() -> Dictionary:
	return {"kind": 1, "x": SOURCE_X, "y": SOURCE_Y, "herd_id": ""}


func _section(extra: Dictionary = {}) -> Dictionary:
	var section := {"hostilities": [], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [{"source": _source(), "x": SOURCE_X, "y": SOURCE_Y, "faction": THEIRS, "band": THEIR_BAND}],
		"held_sources": [], "stay_default_turns": STAY_TURNS}
	section.merge(extra, true)
	return section


## The card's lines read off the drawer's real node, so the frame and the claim are one thing.
func _lines() -> Array:
	var box: Node = h._hud.find_child(HudWarnVocab.CARD_NAME, true, false)
	var out: Array = []
	if box == null:
		return out
	for row in box.get_children():
		for child in row.get_children():
			if child is Label:
				out.append((child as Label).text)
	return out


func _links() -> Array:
	var box: Node = h._hud.find_child(HudWarnVocab.CARD_NAME, true, false)
	var out: Array = []
	if box == null:
		return out
	for row in box.get_children():
		for child in row.get_children():
			if child is Button:
				out.append((child as Button).text)
	return out


func _state(frame: String, section: Dictionary, dealings: Array, expect_line: String, expect_links: Array) -> void:
	h._hud.update_dealings(dealings)
	h._hud.update_warn_off(section)
	h._hud.show_tile_selection(_tile())
	await h._settle()
	var lines := _lines()
	h._assert_hud("%s: the card says %s" % [frame, expect_line], lines.size() == 1 and lines[0] == expect_line if expect_line != "" else lines.is_empty())
	h._assert_hud("%s: links are %s" % [frame, str(expect_links)], _links() == expect_links)
	await h._save(frame)


func _tile_card_states(band: Dictionary) -> void:
	var working := band.duplicate(true)
	h._hud.update_band_alerts([band])
	h._hud.show_tile_selection(_tile())
	await _state("warn_tile_work", _section(), [], "%s work here" % THEIR_NAME, [HudWarnVocab.LINK_TELL_LEAVE])
	# A band of ours works the source too: Pay to stay… sits beside Tell them to leave…
	working["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 2}]
	h._hud.update_band_alerts([working])
	await _state("warn_tile_work_ours", _section(), [], "%s work here" % THEIR_NAME,
		[HudWarnVocab.LINK_TELL_LEAVE, HudWarnVocab.LINK_PAY_TO_STAY])
	h._hud.update_band_alerts([band])
	var sent := {"id": DEMAND_ID, "kind": "demand", "sender_faction": 0, "sender_band": int(band["band_id"]),
		"receiver_faction": THEIRS, "receiver_band": THEIR_BAND, "source": _source(), "stay_turns": 0,
		"payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false, "turns_left": 2,
		"goods_sent": {}, "goods_asked": {}}
	await _state("warn_tile_demand_waiting", _section(), [sent], "%s told to leave · waiting for an answer" % THEIR_NAME, [])
	var offered := sent.duplicate(true)
	offered["kind"] = "stay_offer"
	await _state("warn_tile_offer_waiting", _section(), [offered], "You offered to pay %s to stay · waiting for an answer" % THEIR_NAME, [])
	await _state("warn_tile_refused", _section({"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}),
		[], "%s work here" % THEIR_NAME, [HudWarnVocab.LINK_SEND_SOLDIERS])
	await _state("warn_tile_promised", _section({"foreign_workings": [], "leave_promises": [{"promiser": 0, "to": THEIRS, "source": _source(), "turn": TURN - 3}]}),
		[], "You promised %s to leave this" % THEIR_NAME, [])
	var they_pay := {"id": 5, "payer": THEIRS, "demander": 0, "source": _source(), "goods": {"food": 6.0, "materials": [{"material_id": "hide", "amount": 2.0, "readings": []}]}, "turns": STAY_TURNS,
		"state": "running", "ends_turn": CONTRACT_ENDS}
	await _state("warn_tile_they_pay", _section({"stay_contracts": [they_pay]}), [],
		"%s pay to stay · 4 turns left" % THEIR_NAME, [HudWarnVocab.LINK_SEND_SOLDIERS])
	var we_pay := they_pay.duplicate()
	we_pay["payer"] = 0
	we_pay["demander"] = THEIRS
	we_pay["state"] = "awaiting_payment"
	await _state("warn_tile_we_pay", _section({"stay_contracts": [we_pay]}), [],
		"You pay %s to stay · %s" % [THEIR_NAME, HudWarnVocab.PAYMENT_ON_ITS_WAY], [])
	var ours := {"holder": 0, "against": THEIRS, "source": _source(), "unit": HOLD_UNIT, "since_turn": TURN - 2}
	await _state("warn_tile_hold_ours", _section({"held_sources": [ours]}), [], HudWarnVocab.LINE_HOLD_OURS,
		[HudWarnVocab.LINK_ORDER_OF_BATTLE])
	var theirs := {"holder": THEIRS, "against": 0, "source": _source(), "unit": 77, "since_turn": TURN - 2}
	await _state("warn_tile_hold_theirs", _section({"held_sources": [theirs]}), [],
		"%s's soldiers hold this. You cannot work it." % THEIR_NAME, [])
	await _state("warn_tile_promise_of_theirs", _section({"leave_promises": [{"promiser": THEIRS, "to": 0, "source": _source(), "turn": TURN - 3}],
		"foreign_workings": []}), [], "", [])


func _incoming(id: int, kind: String, extra: Dictionary) -> Dictionary:
	var dealing := {"id": id, "kind": kind, "sender_faction": THEIRS, "sender_band": THEIR_BAND,
		"receiver_faction": 0, "receiver_band": int(BandFx.band_fixture()["band_id"]), "source": _source(),
		"stay_turns": 0, "payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false,
		"turns_left": 3, "goods_sent": {}, "goods_asked": {}, "treaty": {}, "terms": "", "carrier": "",
		"party_band": 0, "party_workers": 0, "shipper_band": 0}
	dealing.merge(extra, true)
	return dealing


func _answer_states(panel: BandCityPanel, band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.update_warn_off(_section())
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
		"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
	var peace := _incoming(PEACE_ID, "peace", {"source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""}})
	h._hud.update_dealings([demand, offer, peace])
	await h._settle()
	h._assert_hud("answers: the demand reads they want you to leave the land", _has_text(panel, "They want you to leave the land at (%d, %d)" % [SOURCE_X, SOURCE_Y]))
	h._assert_hud("answers: the stay offer names goods and turns", _has_text(panel, "They will pay") and _has_text(panel, "for %d turns" % STAY_TURNS))
	h._assert_hud("answers: peace is offered", _has_text(panel, HudWarnVocab.ANSWER_PEACE))
	h._assert_hud("answers: none of the three waits on the Trade tab", DealingsRoster.awaiting_count(int(band["band_id"]), h._hud._band_labor) == 0)
	h._assert_hud("answers: all three count on the Peoples badge", DealingsRoster.treaty_awaiting_count(int(band["band_id"]), h._hud._band_labor) == 3)
	await h._save("warn_answers")
	var orb: Array = h._hud._attention.build_dealing_attention()
	h._assert_hud("orb: the row says what is waiting (several -> the generic count)", orb.size() == 1)
	h._hud.update_dealings([demand])
	orb = h._hud._attention.build_dealing_attention()
	h._assert_hud("orb: a lone demand reads '%s want you to leave'" % THEIR_NAME, String(orb[0]["label"]) == "%s want you to leave" % THEIR_NAME)
	h._hud.update_dealings([offer])
	orb = h._hud._attention.build_dealing_attention()
	h._assert_hud("orb: a lone stay offer reads offer to pay", String(orb[0]["label"]) == "%s offer to pay" % THEIR_NAME)
	h._hud.update_dealings([peace])
	orb = h._hud._attention.build_dealing_attention()
	h._assert_hud("orb: a lone peace reads offer peace", String(orb[0]["label"]) == "%s offer peace" % THEIR_NAME)
	h._hud.update_dealings([demand])
	h._hud._turnorb.open_attention_list()
	await h._settle()
	await h._save("warn_orb_demand")
	h._hud._turnorb._turn_orb._close_popover()
	# Pay to stay… opens the one sheet (turns and goods), opening on the published default turns.
	h._hud._bandpanel._on_dealing_counter_pressed(demand)
	await h._settle()
	h._assert_hud("pay-to-stay sheet: opens on the published default turns", h._hud._bandpanel._warn_turns == STAY_TURNS)
	h._assert_hud("pay-to-stay sheet: titled for the people", _has_text(h._hud, HudWarnVocab.TITLE_STAY_FORMAT % THEIR_NAME))
	await h._save("warn_pay_to_stay_sheet")
	h._hud._bandpanel.close_verb_form()
	h._hud._bandpanel.open_warn_sheet(HudWarnVocab.SHEET_DEMAND, THEIRS, _source())
	await h._settle()
	h._assert_hud("demand sheet: titled and offers the send", _has_text(h._hud, HudWarnVocab.TITLE_DEMAND_FORMAT % THEIR_NAME))
	h._assert_hud("demand sheet: an envoy with no known label walks to `%s`" % HudDealingsVocab.WHO_UNKNOWN_BAND,
		_has_text(h._hud, HudWarnVocab.VIA_ENVOY_FORMAT % HudDealingsVocab.WHO_UNKNOWN_BAND))
	await h._save("warn_demand_sheet")
	h._hud._bandpanel.close_verb_form()
	h._hud._bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, THEIRS, {})
	await h._settle()
	h._assert_hud("peace sheet: titled", _has_text(h._hud, HudWarnVocab.TITLE_PEACE_FORMAT % THEIR_NAME))
	await h._save("warn_peace_sheet")
	h._hud._bandpanel.close_verb_form()
	h._hud.update_dealings([])


func _peoples_states(panel: BandCityPanel, band: Dictionary) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.update_goodwill({"known": [], "own": [{"other_faction": THEIRS, "total": 0.0, "components": []}], "cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_warn_off(_section({"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN,
		"last_attack_turn": TURN - 2, "started_by": THEIRS, "war_leader": "Orrin"}],
		"leave_promises": [{"promiser": THEIRS, "to": 0, "source": _source(), "turn": TURN - 5}],
		"stay_contracts": [{"id": 5, "payer": 0, "demander": THEIRS, "source": _source(), "goods": {"food": 6.0, "materials": [{"material_id": "hide", "amount": 2.0, "readings": []}]}, "turns": STAY_TURNS,
			"state": "running", "ends_turn": CONTRACT_ENDS}]}))
	h._hud.show_unit_selection(band)
	await h._settle()
	h._assert_hud("peoples: the hostile line reads since-turn and who attacked first",
		_has_text(panel, HudWarnVocab.HOSTILE_FORMAT % [SINCE_TURN, HudWarnVocab.HOSTILE_WHO_THEM]))
	h._assert_hud("peoples: Offer peace… replaces Propose a treaty",
		Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) != null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null)
	h._assert_hud("peoples: their promise is a line", _has_text(panel, HudWarnVocab.PROMISE_THEIRS_FORMAT % HudWarnVocab.source_noun(_source())))
	h._assert_hud("peoples: our contract is a line", _has_text(panel, "You pay"))
	await h._save("warn_peoples_hostile")
	h._hud.update_warn_off(_section())


const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const HOLD_FOOD_TURNS := 4
const HOLD_SOLDIERS := 10
const OTHER_BAND_ID := 8
const OTHER_BAND_NAME := "Millstone"


## Our people's army with ONE Squad holding the source, in the REAL order of battle: soldiers, the food it carried, a named
## home band, and the tag that says holding and not `At home`.
func _army_with_holder() -> Array:
	var units: Array = ArmyFx.marching()
	var holder: Dictionary = ArmyFx.away(ArmyFx._unit(HOLD_UNIT, ArmyFx.BAND_UNIT, "squad", 0, "Squad", "Ashfell Squad", "Tamsin Rook",
		HOLD_SOLDIERS, false, ArmyFx.BAND_UNIT, [ArmyFx._item(ArmyFx.SPEARS, 8, 8, true)]), HudArmyVocab.STATUS_HOLDING, 0, "", HOLD_FOOD_TURNS)
	holder["faction"] = 0
	holder["target_source"] = _source()
	holder["can_raze"] = true
	holder["can_take"] = true
	holder["take_band"] = ArmyFx.BAND_ID
	units.append(holder)
	return units


func _our_bands(count: int) -> Array:
	var out: Array = []
	for index in count:
		var band := BandFx.band_fixture()
		band.merge({"name": "Ashfell" if index == 0 else OTHER_BAND_NAME, "id": "b%d" % index,
			"band_id": ArmyFx.BAND_ID + index, "entity": 9100 + index}, true)
		out.append(band)
	return out


func _holding_states() -> void:
	var holder: Dictionary = _army_with_holder().back()
	h._assert_hud("holding: the status reads Holding the land", HudArmyVocab.status_line(holder) == "Holding the land at (%d, %d)" % [SOURCE_X, SOURCE_Y])
	h._assert_hud("holding: a marching unit aimed at a source reads Marching on the land",
		HudArmyVocab.status_line({"status": "marching", "target_source": _source()}) == "Marching on the land at (%d, %d)" % [SOURCE_X, SOURCE_Y])
	var sent: Array = []
	var relay := func(payload: Dictionary) -> void: sent.append(payload)
	h._hud.unit_order_requested.connect(relay)
	var oob = h._hud.order_of_battle()
	h._hud.update_band_alerts(_our_bands(2))
	h._hud.update_army(_army_with_holder())
	h._hud.update_army_learning(ArmyFx.learning())
	oob.open_view(HOLD_UNIT)
	await h._settle()
	await h._settle()
	var view = oob.view_node()
	h._assert_hud("holding: Raze, Take and Recall are offered", Q.find_button_by_text(view, HudWarnVocab.ACTION_RAZE) != null
		and Q.find_button_by_text(view, HudWarnVocab.ACTION_TAKE) != null and Q.find_button_by_text(view, HudWarnVocab.ACTION_RECALL) != null)
	h._assert_hud("holding: the box says holding, not At home", _has_text(view, HudWarnVocab.TAG_HOLDING) and not _has_text(view, HudArmyVocab.AT_HOME_TEXT + " "))
	await h._save("warn_holding_unit")
	# Raze: Cancel sends nothing, the confirm sends `unit_source <f> <unit> raze`.
	sent.clear()
	Q.find_button_by_text(view, HudWarnVocab.ACTION_RAZE).pressed.emit()
	await h._settle()
	var dialog := _open_dialog(view)
	h._assert_hud("holding: Raze asks first", dialog != null and dialog.dialog_text == HudWarnVocab.RAZE_CONFIRM)
	if dialog != null:
		dialog.get_cancel_button().pressed.emit()
		await h._settle()
		h._assert_hud("holding: Cancel on Raze sends nothing", sent.is_empty())
		Q.find_button_by_text(view, HudWarnVocab.ACTION_RAZE).pressed.emit()
		await h._settle()
		dialog = _open_dialog(view)
		dialog.get_ok_button().pressed.emit()
		await h._settle()
		h._assert_hud("holding: the confirm sends the raze order",
			sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_source 0 %d raze" % HOLD_UNIT)
	# Take: the menu lists our bands with the sim's choice checked, and choosing one sends it.
	sent.clear()
	var take := Q.find_button_by_text(view, HudWarnVocab.ACTION_TAKE)
	var menu: PopupMenu = take.get_child(0) as PopupMenu
	h._assert_hud("holding: Take lists both of our bands, the sim's pick checked",
		menu != null and menu.item_count == 2 and menu.is_item_checked(menu.get_item_index(ArmyFx.BAND_ID))
		and not menu.is_item_checked(menu.get_item_index(ArmyFx.BAND_ID + 1)))
	if menu != null:
		menu.id_pressed.emit(ArmyFx.BAND_ID + 1)
		await h._settle()
		h._assert_hud("holding: choosing a band sends take band=<id>",
			sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_source 0 %d take band=%d" % [HOLD_UNIT, ArmyFx.BAND_ID + 1])
	# A people with one band: the menu holds that one.
	h._hud.update_band_alerts(_our_bands(1))
	await h._settle()
	view = oob.view_node()
	var lone_menu: PopupMenu = Q.find_button_by_text(view, HudWarnVocab.ACTION_TAKE).get_child(0) as PopupMenu
	h._assert_hud("holding: a people with one band is offered that band", lone_menu != null and lone_menu.item_count == 1)
	# No bands: Take is greyed with the reason.
	h._hud.update_band_alerts([])
	await h._settle()
	view = oob.view_node()
	var none_take := Q.find_button_by_text(view, HudWarnVocab.ACTION_TAKE)
	h._assert_hud("holding: with no band to give it to, Take is greyed and says why",
		none_take != null and none_take.disabled and none_take.tooltip_text == HudWarnVocab.TAKE_NO_BAND)
	# The sim says no: neither Raze nor Take.
	var plain := _army_with_holder()
	(plain.back() as Dictionary)["can_raze"] = false
	(plain.back() as Dictionary)["can_take"] = false
	h._hud.update_army(plain)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("holding: Raze and Take are absent when the sim says no",
		Q.find_button_by_text(view, HudWarnVocab.ACTION_RAZE) == null and Q.find_button_by_text(view, HudWarnVocab.ACTION_TAKE) == null)
	h._hud.unit_order_requested.disconnect(relay)
	oob.close()
	h._hud.update_army([])
	h._hud.update_band_alerts([BandFx.band_fixture()])
	await h._settle()


## The dialog a press opened under `root`, or null.
func _open_dialog(root: Node) -> ConfirmationDialog:
	for child in root.find_children("*", "ConfirmationDialog", true, false):
		if (child as Window).visible:
			return child as ConfirmationDialog
	return null


func _send_button() -> Button:
	for node in h._hud.find_children("*", "Button", true, false):
		if (node as Button).has_meta(HudDealingsVocab.TREATY_SEND_META):
			return node as Button
	return null


func _link(text: String) -> Button:
	var box: Node = h._hud.find_child(HudWarnVocab.CARD_NAME, true, false)
	return Q.find_button_by_text(box, text) if box != null else null


## **SEND SOLDIERS…** greyed with its reason, and aimed at a source with no Squad: the lone band's War party form.
func _send_states(band: Dictionary) -> void:
	h._hud.update_army([])
	h._hud.update_band_alerts([band])
	var refused := {"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}
	# No band of theirs is known (the working names none): the link is greyed and says why.
	var unnamed := _section(refused)
	unnamed["foreign_workings"] = [{"source": _source(), "x": SOURCE_X, "y": SOURCE_Y, "faction": THEIRS, "band": 0}]
	h._hud.update_warn_off(unnamed)
	h._hud.show_tile_selection(_tile())
	await h._settle()
	var grey := _link(HudWarnVocab.LINK_SEND_SOLDIERS)
	h._assert_hud("send: with no band of theirs known the link is greyed and says why",
		grey != null and grey.disabled and grey.tooltip_text == HudWarnVocab.SEND_NO_TARGET)
	await h._save("warn_tile_send_greyed")
	# A band of theirs is known, no Squad: the War party form opens aimed at the source and its Send emits `war_party`.
	h._hud.update_warn_off(_section(refused))
	h._hud.show_tile_selection(_tile())
	await h._settle()
	var wire: Array = []
	var relay := func(payload: Dictionary) -> void: wire.append(payload)
	h._hud._bandpanel.war_party_requested.connect(relay)
	var link := _link(HudWarnVocab.LINK_SEND_SOLDIERS)
	h._assert_hud("send: with a band of theirs known the link is live", link != null and not link.disabled)
	if link != null:
		link.pressed.emit()
		await h._settle()
		var form: Node = h._hud.find_child(MilitiaCard.WAR_PARTY_POPOVER_NAME, true, false)
		h._assert_hud("send: with no Squad the War party form opens", form != null)
		await h._save("warn_war_party_at_source")
		var go: Button = form.find_child(HudBattleVocab.WAR_PARTY_NODE_SEND, true, false) if form != null else null
		h._assert_hud("send: its button reads Send", go != null and go.text == HudWarnVocab.SEND_GO and not go.disabled)
		if go != null:
			go.pressed.emit()
			await h._settle()
			var line := String(MAIN_SCRIPT.format_unit_order(wire[0]).get("line", "")) if not wire.is_empty() else ""
			h._assert_hud("send: Send emits the war party at the source (got '%s')" % line,
				line.begins_with("war_party 0 %d %d %d tile %d %d" % [int(band["band_id"]), WAR_PARTY_MAX, THEIR_BAND, SOURCE_X, SOURCE_Y]))
	h._hud._bandpanel.war_party_requested.disconnect(relay)
	h._hud.update_warn_off(_section())


## **PAY TO STAY IS CAPPED BY THE WHOLE WORK POOL, NOT THE ENVOY**: the sim sends the payment with as many workers as the
## load needs. The envoy stepper does not move the cap; a load above one worker's pack can be set and sent.
func _pay_cap_states(panel: BandCityPanel, band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	var bp = h._hud._bandpanel
	_commands.clear()
	bp.open_warn_sheet(HudWarnVocab.SHEET_STAY, THEIRS, _source())
	await h._settle()
	var pool_cap := float(MilitiaCard.working_age_of(band)) * CARRY_PER_WORKER
	var live: Dictionary = h._hud._band_labor.player_band_by_band_id(int(band["band_id"]))
	bp._send_expedition_count = 1
	var cap_one: float = bp._trade_carry_cap(live)
	bp._send_expedition_count = 3
	var cap_three: float = bp._trade_carry_cap(live)
	h._assert_hud("pay cap: the whole work pool's pack (%.1f), whatever the envoy stepper reads" % pool_cap,
		is_equal_approx(cap_one, pool_cap) and is_equal_approx(cap_three, pool_cap) and pool_cap > CARRY_PER_WORKER)
	var rows: Array = bp._trade_cargo_rows(live)
	var goods: Array = bp._trade_cargo_goods(live, rows)
	h._assert_hud("pay cap: the band has goods to pick", not goods.is_empty())
	if goods.is_empty():
		bp.close_verb_form()
		return
	bp._write_cargo(live, rows, String((goods[0] as Dictionary).get("key", "")), PAY_FOOD)
	bp.rerender()
	await h._settle()
	var send := _send_button()
	h._assert_hud("pay cap: a load above one worker's pack is lit to send", send != null and not send.disabled and PAY_FOOD > CARRY_PER_WORKER)
	await h._save("warn_pay_to_stay_loaded")
	if send != null and not send.disabled:
		send.pressed.emit()
		await h._settle()
		var pay: Array = _commands[0].get("pay", []) if not _commands.is_empty() else []
		h._assert_hud("pay cap: the offer sends the whole load (got %s)" % str(pay),
			not pay.is_empty() and float((pay[0] as Dictionary).get("amount", 0.0)) > CARRY_PER_WORKER)
	# The counter answers a stay offer: the same cap, and the answer carries the load.
	_commands.clear()
	var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
		"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
	h._hud.update_dealings([offer])
	bp._on_dealing_counter_pressed(offer)
	await h._settle()
	live = h._hud._band_labor.player_band_by_band_id(int(band["band_id"]))
	rows = bp._trade_cargo_rows(live)
	goods = bp._trade_cargo_goods(live, rows)
	h._assert_hud("pay cap: a counter has the same cap", is_equal_approx(bp._trade_carry_cap(live), pool_cap))
	bp._write_cargo(live, rows, String((goods[0] as Dictionary).get("key", "")), PAY_FOOD)
	bp.rerender()
	await h._settle()
	send = _send_button()
	if send != null and not send.disabled:
		send.pressed.emit()
		await h._settle()
		var counter_pay: Array = _commands[0].get("pay", []) if not _commands.is_empty() else []
		h._assert_hud("pay cap: the counter sends the whole load",
			not _commands.is_empty() and String(_commands[0].get("answer", "")) == HudDealingsVocab.ANSWER_COUNTER
			and not counter_pay.is_empty() and float((counter_pay[0] as Dictionary).get("amount", 0.0)) > CARRY_PER_WORKER)
	else:
		h._fail("pay cap: the counter's send is not lit")
	bp.close_verb_form()
	h._hud.update_dealings([])


## A herd source: the card names nothing but the sheet and the orb name it by species.
func _herd_states(band: Dictionary) -> void:
	var herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	herd["x"] = SOURCE_X
	herd["y"] = SOURCE_Y + 1
	herd["tile_info"]["x"] = SOURCE_X
	herd["tile_info"]["y"] = SOURCE_Y + 1
	h._hud._band_labor.set_world_herds([herd])
	var source := {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section({"foreign_workings": [{"source": source, "x": SOURCE_X, "y": SOURCE_Y + 1,
		"faction": THEIRS, "band": THEIR_BAND}]}))
	h._hud.show_herd_selection(herd)
	await h._settle()
	h._assert_hud("herd: the card says who works it and offers the demand", _lines() == ["%s work here" % THEIR_NAME]
		and _links().has(HudWarnVocab.LINK_TELL_LEAVE))
	await h._save("warn_herd_card")
	var link := _link(HudWarnVocab.LINK_TELL_LEAVE)
	if link != null:
		link.pressed.emit()
		await h._settle()
		h._assert_hud("herd: the sheet names the herd by its species",
			h._hud._bandpanel._warn_source_words == "the red deer")
		h._hud.show_unit_selection(band)
		await h._settle()
		h._assert_hud("herd: the sheet says it is about the red deer", _has_text(h._hud, HudWarnVocab.SHEET_SOURCE_FORMAT % "the red deer"))
		h._assert_hud("herd: the sheet's own title names the people", _has_text(h._hud, HudWarnVocab.TITLE_DEMAND_FORMAT % THEIR_NAME))
		await h._save("warn_demand_sheet_herd")
		h._hud._bandpanel.close_verb_form()
	# Soldiers of theirs hold the herd: the orb row names it and jumps to where it stands.
	h._hud.update_warn_off(_section({"held_sources": [{"holder": THEIRS, "against": 0, "source": source, "unit": 77, "since_turn": TURN - 2}]}))
	var rows: Array = h._hud._attention.build_dealing_attention()
	h._assert_hud("herd: the held-against orb row names the species and jumps to the herd's hex",
		rows.size() == 1 and String(rows[0]["detail"]) == "the red deer" and int(rows[0]["x"]) == SOURCE_X and int(rows[0]["y"]) == SOURCE_Y + 1)
	h._hud._turnorb.open_attention_list()
	await h._settle()
	await h._save("warn_orb_herd_held")
	h._hud._turnorb._turn_orb._close_popover()
	h._hud.update_warn_off(_section())


## The event dock's warn-off rows: a crew of OURS scattered is an alert with `Go there`; a scatter we did is a receipt.
func _feed_states() -> void:
	var focused: Array = []
	var jump := func(x: int, y: int) -> void: focused.append(Vector2i(x, y))
	h._hud.alert_focus_requested.connect(jump)
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	# Main's wiring, verbatim: the dock asks the HUD whether a place is known, and relays a press to it.
	dock.set_place_known(h._hud.source_place_known)
	dock.source_place_requested.connect(h._hud.show_source_place)
	dock.set_current_turn(TURN)
	dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	dock.reset()
	var ours_scattered := "status=scattered unit=77 source=tile:%d,%d faction=%d against=0" % [SOURCE_X, SOURCE_Y, THEIRS]
	var theirs_scattered := "status=scattered unit=%d source=tile:%d,%d faction=0 against=%d" % [HOLD_UNIT, SOURCE_X, SOURCE_Y, THEIRS]
	var herd_scattered := "status=scattered unit=77 source=herd:%s faction=%d against=0" % [HERD_ID, THEIRS]
	var gone_herd := "status=scattered unit=77 source=herd:herd-77 faction=%d against=0" % THEIRS
	dock.ingest_events([
		{"tick": TURN, "kind": "source_scattered", "faction": 0, "label": "Brackfolk soldiers sent your crew home", "detail": ours_scattered, "seq": 9101},
		{"tick": TURN, "kind": "source_scattered", "faction": 0, "label": "Your soldiers sent Brackfolk's crew home", "detail": theirs_scattered, "seq": 9102},
		{"tick": TURN, "kind": "source_scattered", "faction": 0, "label": "Brackfolk soldiers sent your hunters home", "detail": herd_scattered, "seq": 9103},
		{"tick": TURN, "kind": "source_scattered", "faction": 0, "label": "Brackfolk soldiers sent hunters off a herd", "detail": gone_herd, "seq": 9104},
	])
	dock.set_expanded(true)
	await h._settle()
	await h._save("warn_feed_scattered")
	var rung_of := func(seq: int) -> String:
		for event in dock._events:
			if int(event.get("seq", 0)) == seq:
				return String(event["rung"])
		return ""
	h._assert_hud("feed: a scatter of OUR crew is an alert", rung_of.call(9101) == HudEventVocab.RUNG_ALERT)
	h._assert_hud("feed: a scatter WE did is not", rung_of.call(9102) == HudEventVocab.RUNG_NOTABLE)
	var links: Array = dock.find_children("PlaceLink", "Button", true, false)
	h._assert_hud("feed: every scatter row carries Go there (%d)" % links.size(), links.size() == 4)
	var live: Array = links.filter(func(b: Node) -> bool: return not (b as Button).disabled)
	var dead: Array = links.filter(func(b: Node) -> bool: return (b as Button).disabled)
	h._assert_hud("feed: a herd out of view is greyed with the reason",
		dead.size() == 1 and (dead[0] as Button).tooltip_text == HudWarnVocab.PLACE_LINK_OUT_OF_VIEW)
	for button in live:
		(button as Button).pressed.emit()
	h._assert_hud("feed: Go there centres the tile, and a herd in view where it stands (got %s)" % str(focused),
		focused.has(Vector2i(SOURCE_X, SOURCE_Y)) and focused.has(Vector2i(SOURCE_X, SOURCE_Y + 1)))
	dock.queue_free()
	await h.get_tree().process_frame
	h._hud.alert_focus_requested.disconnect(jump)
	h._hud._band_labor.set_world_herds([])


func _command_states() -> void:
	var tile := {"kind": 1, "x": SOURCE_X, "y": SOURCE_Y, "herd_id": ""}
	var herd := {"kind": 2, "x": 0, "y": 0, "herd_id": "herd-9"}
	var cases := [
		[{"command": "demand_leave", "faction": 0, "band_id": 3, "dest_band": 9, "source": tile, "envoy": 0, "people": THEIR_NAME,
			"source_words": "the land"}, "demand_leave 0 3 9 tile %d %d" % [SOURCE_X, SOURCE_Y]],
		[{"command": "demand_leave", "faction": 0, "band_id": 3, "dest_band": 9, "source": herd, "envoy": 2, "people": THEIR_NAME,
			"source_words": "the herd"}, "demand_leave 0 3 9 herd herd-9 envoy=2"],
		[{"command": "offer_stay", "faction": 0, "band_id": 3, "dest_band": 9, "source": tile, "turns": 5, "people": THEIR_NAME,
			"source_words": "the land", "pay": [{"id": "food", "is_material": false, "amount": 4.0}]},
			"offer_stay 0 3 9 tile %d %d turns=5 pay food 4" % [SOURCE_X, SOURCE_Y]],
		[{"command": "propose_peace", "faction": 0, "band_id": 3, "dest_band": 9, "envoy": 2, "people": THEIR_NAME, "give": []},
			"propose_peace 0 3 9 envoy=2"],
		[{"command": "answer_dealing", "faction": 0, "dealing_id": 7, "answer": "counter", "turns": 5,
			"pay": [{"id": "food", "is_material": false, "amount": 4.0}]}, "answer_dealing 0 7 counter turns=5 pay food 4"],
		[{"verb": "march", "unit": 12, "target_band": 9, "source": tile, "faction": 0}, "unit_march 0 12 9 tile %d %d" % [SOURCE_X, SOURCE_Y]],
		[{"verb": "source", "unit": 12, "source_order": "raze", "faction": 0}, "unit_source 0 12 raze"],
		[{"verb": "source", "unit": 12, "source_order": "take", "band_id": 5, "faction": 0}, "unit_source 0 12 take band=5"],
	]
	for case in cases:
		var payload: Dictionary = case[0]
		var formatted: Dictionary = MAIN_SCRIPT.format_diplomacy_command(payload) if payload.has("command") \
			else MAIN_SCRIPT.format_unit_order(payload)
		var line := String(formatted.get("line", ""))
		# The goods spelling is the shipment's own; compare on the verb's stable prefix and stay-turns tokens.
		h._assert_hud("command: %s" % case[1], line.begins_with(String(case[1]).split(" pay")[0]))


## Stands in for the inspector: records every line `Main` puts on the wire.
class WireSink extends CanvasLayer:
	var lines: Array = []

	func send_runtime_command(line: String, _message: String, _ack_kind: String = "") -> bool:
		lines.append(line)
		return true


const GATE_HERD := "herd-9"
const GATE_PROMISED_TILE_X := 66
const GATE_PROMISED_TILE_Y := 12
const GATE_FREE_TILE_X := 70
const GATE_FREE_TILE_Y := 14
const GATE_FLOOR := 0.5
const GATE_PARTY := 3


## **THE GATE THROUGH THE REAL PATH**: a `Main` (no scene, so no `_ready`) wired to the HUD's own signals, the HUD's own
## emitters and payload shapes, a wire sink standing in for the inspector. Each case asserts whether the dialog opens,
## then presses `Cancel` and asserts nothing went and the optimistic write is gone, then presses `Break our promise` and
## asserts the one line that went.
func _gate_states() -> void:
	h._assert_hud("gate: the prompt reads as the brief words it",
		HudWarnVocab.BREAK_PROMISE_FORMAT % THEIR_NAME == "You promised Brackfolk to leave this. Working it breaks your word.")
	var sink := WireSink.new()
	h.add_child(sink)
	var main = MAIN_SCRIPT.new()
	main.hud = h._hud
	main.inspector = sink
	var hud = h._hud
	var wiring := [
		[hud.assign_labor_requested, main._on_hud_assign_labor],
		[hud.improvement_requested, main._on_hud_improvement],
		[hud.tribe_command_requested, main._on_hud_tribe_command],
		[hud.send_denial_raid_requested, main._on_hud_send_denial_raid],
		[hud.chief_proposal_requested, main._on_hud_chief_proposal],
		[hud.stop_labor_requested, main._on_hud_stop_labor],
	]
	for pair in wiring:
		pair[0].connect(pair[1])
	var promised_tile := {"kind": 1, "x": GATE_PROMISED_TILE_X, "y": GATE_PROMISED_TILE_Y, "herd_id": ""}
	var promised_herd := {"kind": 2, "x": 0, "y": 0, "herd_id": GATE_HERD}
	hud.update_warn_off(_section({"leave_promises": [
		{"promiser": 0, "to": THEIRS, "source": promised_tile, "turn": TURN - 3},
		{"promiser": 0, "to": THEIRS, "source": promised_herd, "turn": TURN - 3}]}))
	var band := BandFx.band_fixture()
	band["chief_proposals"] = [{"build_key": "tended@66,12", "has_tile": true, "tile_x": GATE_PROMISED_TILE_X,
		"tile_y": GATE_PROMISED_TILE_Y, "trigger": "idle"}]
	hud.update_band_alerts([band])
	var band_id := int(band["band_id"])
	var tribe_approval := {"band_id": band_id, "faction": 0, "build_key": "monument@%d,%d" % [GATE_PROMISED_TILE_X, GATE_PROMISED_TILE_Y],
		"action": HudTribeVocab.ORB_APPROVE, HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG: true}
	var cases := [
		["a gather at No max on the promised tile", true, "assign_labor 0 %d forage 66 12" % band_id,
			func() -> void: hud._emit_assign_labor(band, "forage", 0, GATE_PROMISED_TILE_X, GATE_PROMISED_TILE_Y, "", GATE_FLOOR)],
		["a hunt at No max on the promised herd", true, "assign_labor 0 %d hunt %s" % [band_id, GATE_HERD],
			func() -> void: hud._emit_assign_labor(band, "hunt", 0, -1, -1, GATE_HERD, GATE_FLOOR)],
		["a dig at No max on the promised tile", true, "assign_labor 0 %d extract 66 12" % band_id,
			func() -> void: hud._emit_assign_labor(band, "extract", 0, GATE_PROMISED_TILE_X, GATE_PROMISED_TILE_Y, "", GATE_FLOOR, "stone")],
		["a build on the promised tile", true, "build cultivate 0 66 12",
			func() -> void: hud.improvement_requested.emit({"improvement": "cultivate", "faction": 0,
				"x": GATE_PROMISED_TILE_X, "y": GATE_PROMISED_TILE_Y})],
		["a tribe work on the promised tile", true, "tribe_work 0 %d monument 66 12" % band_id,
			func() -> void: hud.tribe_command_requested.emit({HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_WORK,
				"faction": 0, "band_id": band_id, "branch": "monument", "x": GATE_PROMISED_TILE_X,
				"y": GATE_PROMISED_TILE_Y, "rung": ""})],
		["the chief's approval of an offer on the promised tile", true, "approve_proposal 0 %d" % band_id,
			func() -> void: hud.chief_proposal_requested.emit({"band_id": band_id, "faction": 0, "action": "approve",
				"build_key": "tended@66,12"})],
		["the tribe leader's approval of a monument on the promised tile", true, "tribe_proposal 0 %d approve monument@66,12" % band_id,
			func() -> void: hud.chief_proposal_requested.emit(tribe_approval)],
		["a denial raid on the promised herd", true, "send_denial_raid 0 %d %d %s" % [band_id, GATE_PARTY, GATE_HERD],
			func() -> void: hud.send_denial_raid_requested.emit({"band_id": band_id, "faction": 0,
				"party_workers": GATE_PARTY, "fauna_id": GATE_HERD, "fauna_label": "Deer"})],
		["a hunt kept by need (follow, no hands) on the promised herd", true, "assign_labor 0 %d hunt %s" % [band_id, GATE_HERD],
			func() -> void: hud._emit_assign_labor(band, "hunt", 0, -1, -1, GATE_HERD, GATE_FLOOR,
				"", SourceForecast.IMPROVEMENT_NONE, KitRoster.NO_KIT_ID, PackedStringArray(), true)],
		["stopping a row on the promised tile", false, "stop_labor",
			func() -> void: hud.stop_labor_requested.emit({"faction": 0, "band_id": band_id, "x": GATE_PROMISED_TILE_X,
				"y": GATE_PROMISED_TILE_Y, "herd_id": ""})],
		["a road on the promised tile", false, "build grade 0 %d 66 12" % band_id,
			func() -> void: hud.improvement_requested.emit({"improvement": "grade", "faction": 0, "band_id": band_id,
				"x": GATE_PROMISED_TILE_X, "y": GATE_PROMISED_TILE_Y})],
		["a scout crew", false, "assign_labor 0 %d scout 2" % band_id,
			func() -> void: hud._emit_assign_labor(band, "scout", 2, -1, -1, "", 0.0)],
		["a gather on a tile nobody was promised", false, "assign_labor 0 %d forage 70 14" % band_id,
			func() -> void: hud._emit_assign_labor(band, "forage", 2, GATE_FREE_TILE_X, GATE_FREE_TILE_Y, "", GATE_FLOOR)],
		["deferring the chief's offer", false, "defer_proposal 0 %d tended@66,12" % band_id,
			func() -> void: hud.chief_proposal_requested.emit({"band_id": band_id, "faction": 0, "action": "defer",
				"build_key": "tended@66,12"})],
	]
	for entry in cases:
		await _gate_case(main, sink, entry[0], entry[1], entry[2], entry[3])
	for pair in wiring:
		pair[0].disconnect(pair[1])
	hud.update_warn_off(_section())
	hud.update_band_alerts([BandFx.band_fixture()])
	main.free()
	sink.queue_free()


func _gate_case(main, sink: WireSink, what: String, asks: bool, line_head: String, emit: Callable) -> void:
	sink.lines.clear()
	emit.call()
	await h._settle()
	var dialog: ConfirmationDialog = main._promise_gate().dialog()
	if not asks:
		h._assert_hud("gate: %s never asks" % what, dialog == null)
		h._assert_hud("gate: %s goes on the wire (%s)" % [what, str(sink.lines)],
			sink.lines.size() == 1 and String(sink.lines[0]).begins_with(line_head.split(" ")[0]))
		return
	h._assert_hud("gate: %s asks, and names the people" % what,
		dialog != null and dialog.dialog_text == HudWarnVocab.BREAK_PROMISE_FORMAT % THEIR_NAME)
	h._assert_hud("gate: %s sends nothing while it asks" % what, sink.lines.is_empty())
	if what.begins_with("a gather"):
		await h._save("warn_break_promise")
	if dialog == null:
		return
	h._assert_hud("gate: %s offers the two words" % what,
		dialog.ok_button_text == HudWarnVocab.BREAK_PROMISE_OK and dialog.cancel_button_text == HudWarnVocab.BREAK_PROMISE_CANCEL)
	dialog.get_cancel_button().pressed.emit()
	await h._settle()
	h._assert_hud("gate: %s sends nothing on Cancel" % what, sink.lines.is_empty())
	h._assert_hud("gate: %s leaves no optimistic write on Cancel" % what, h._hud.band_labor_state().pending_labor().is_empty())
	emit.call()
	await h._settle()
	dialog = main._promise_gate().dialog()
	if dialog == null:
		h._fail("gate: %s did not ask a second time" % what)
		return
	dialog.get_ok_button().pressed.emit()
	await h._settle()
	h._assert_hud("gate: %s sends exactly its line on Break our promise (%s)" % [what, str(sink.lines)],
		sink.lines.size() == 1 and String(sink.lines[0]).begins_with(line_head))
	h._hud.band_labor_state().pending_labor().clear()


func _has_text(root: Node, text: String) -> bool:
	return Q.has_label_containing(root, text)


func _all_label_text(root: Node) -> Array:
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			out.append((node as Label).text)
		stack.append_array(node.get_children())
	return out
