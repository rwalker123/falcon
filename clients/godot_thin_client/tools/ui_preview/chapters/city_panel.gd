extends RefCounted

## A CITY GROWS OUT OF A TRIBE (#865, `docs/plan_city_from_tribe.md` §9, `.claude/rules/client/tribe-panel.md`): the
## city replaces its wards in the Band panel's switcher, owns a page (the tribe page in city mode, with a Wards list
## and a focus selector per ward), drills into a ward with a breadcrumb and an Alderman / Mayor, stands in for its
## wards on the `Band:` picker, and offers a band that can join it on the turn orb.
##
## One chapter of the `ui_preview` state walk, appended after `tribe_panel`. Every claim is made against fixture
## dicts shaped as the native decoder shapes them (`city_id`, `city_name`, `city_ward_bands`, `city_mayor_*`,
## `city_failing_turns`, `city_short_of`, `ward_focus`, `city_join_*`). Commands are asserted through the real
## emitters and `Main.format_tribe_command` / `format_chief_proposal`.

const EXPECTED_CHECKPOINTS := 40

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const NodeQuery := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"

var h

const CITY_ID := 3
const THEIRS := 1
const THEIR_NAME := "Brackfolk"
const CITY_NAME := "Reedwater"
const CITY_TITLE := CITY_NAME + " City"
const TRIBE_ID := 7
const PINEWOLD := {"name": "Pinewold", "band_id": 11, "entity": 1101, "x": 10, "y": 36}
const GREYFEN := {"name": "Greyfen", "band_id": 12, "entity": 1102, "x": 44, "y": 28}
const SALTMARCH := {"name": "Saltmarch", "band_id": 13, "entity": 1103, "x": 46, "y": 30}
const ASHFELL := {"name": "Ashfell", "band_id": 14, "entity": 1104, "x": 60, "y": 12}
const MAYOR := "Tamsin"
const ALDERMAN := "Orrin"
## Pinewold is the seat (its leader is the Mayor); the other two wards are led by aldermen.
const FOCUS_CRAFTS := 2
const FOCUS_LEARNING := 3
const FOCUS_BELIEF := 4
const FACTION := 0
const GRACE_TURNS := 20
const FAILING_TURNS := 6
const SHORT_GRANARY := 2
const SHORT_GRANARY_AND_BELIEF := 2 | 8
const JOIN_TURNS_LEFT := 4
## The walk: the faction page, the city, Ashfell.
const EXPECTED_SWITCHER_COUNT := 3

func _member(spec: Dictionary, as_ward: bool) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"name": spec["name"], "id": spec["name"], "band_id": spec["band_id"],
		"entity": spec["entity"], "current_x": spec["x"], "current_y": spec["y"],
		"pos": [spec["x"], spec["y"]], "leader_kind": 1, "leader_name": ALDERMAN}, true)
	if as_ward:
		band.merge({
			"tribe_id": TRIBE_ID, "tribe_name": "Reedwater tribe",
			"tribe_member_names": ["Pinewold", "Greyfen", "Saltmarch"], "tribe_member_bands": [11, 12, 13],
			"tribe_levy_ceiling": 3, "tribe_works": [], "tribe_proposal": {},
			"city_id": CITY_ID, "city_name": CITY_NAME,
			"city_ward_bands": [11, 12, 13], "city_ward_names": ["Pinewold", "Greyfen", "Saltmarch"],
			"city_mayor_name": MAYOR, "city_mayor_kind": HudTribeVocab.MAYOR_KIND_MAYOR,
			"city_stage_id": "village", "city_stage_label": "Village", "city_stage_icon": "🏘",
			"city_failing_turns": 0, "city_grace_turns": GRACE_TURNS, "city_short_of": 0,
			"ward_focus": 0,
		}, true)
		if spec["band_id"] == PINEWOLD["band_id"]:
			band["leader_name"] = MAYOR
	else:
		band.merge({"tribe_id": 0, "tribe_name": "", "tribe_member_names": [], "tribe_member_bands": [],
			"tribe_levy_ceiling": 0, "tribe_works": [], "tribe_proposal": {}, "city_id": 0,
			"city_join_offer": true, "city_join_turns": 10, "city_join_target": CITY_ID,
			"city_join_target_name": CITY_NAME, "city_join_turns_left": JOIN_TURNS_LEFT}, true)
	return band

func _roster(failing: bool = false, short_of: int = SHORT_GRANARY) -> Array:
	var wards := [_member(PINEWOLD, true), _member(GREYFEN, true), _member(SALTMARCH, true)]
	wards[1]["ward_focus"] = FOCUS_CRAFTS
	if failing:
		for ward in wards:
			ward["city_failing_turns"] = FAILING_TURNS
			ward["city_short_of"] = short_of
	return [wards[0], wards[1], wards[2], _member(ASHFELL, false)]

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

func _collect_meta(root: Node, meta: String, out: Array = []) -> Array:
	if root == null:
		return out
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_collect_meta(child, meta, out)
	return out

func _labels_text(root: Node) -> String:
	var parts: Array[String] = []
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
		elif node is RichTextLabel:
			parts.append((node as RichTextLabel).get_parsed_text())
		stack.append_array(node.get_children())
	return " | ".join(parts)

func _count_text() -> String:
	return String(_panel()._count_label.text)

func _orb_buttons(face: String) -> Array:
	var found: Array = []
	var stack: Array = [h._hud.turn_orb._popover]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Button and (node as Button).text == face:
			found.append(node)
		stack.append_array(node.get_children())
	return found

func run(harness) -> void:
	h = harness
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_BOTTOM)
	h._hud.set_band_city_panel(panel)
	var roster := _roster()
	h._hud.update_band_alerts(roster)
	var bandpanel = h._hud._bandpanel

	# ---- THE SWITCHER ------------------------------------------------------------------------------------
	var subjects := TribeRoster.subjects(roster)
	h._assert_hud("three wards collapse to ONE city entry beside the lone band (%d subjects)" % subjects.size(),
		subjects.size() == 2 and String(subjects[0][TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY
			and String(subjects[0][TribeRoster.SUBJECT_NAME]) == CITY_TITLE
			and (subjects[0][TribeRoster.SUBJECT_MEMBERS] as Array).size() == 3
			and String(subjects[1][TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_BAND)
	bandpanel.render_city(CITY_ID)
	await h._settle()
	h._assert_hud("the switcher walks [faction page, Reedwater City, Ashfell] (%d)" % bandpanel._cycler_count(),
		bandpanel._cycler_count() == EXPECTED_SWITCHER_COUNT and _count_text() == "2 / 3")
	h._assert_hud("the city page's title is the city's name (%s)" % _panel()._name_label.text,
		_panel()._name_label.text == CITY_TITLE)
	var sub := _panel()._position_label.text
	h._assert_hud("…and its sub line reads `3 wards`, with no leader in it (%s)" % sub, sub == "3 wards")
	h._assert_hud("a city of one says `1 ward`", HudFormat.city_subtitle(1) == "1 ward")
	h._assert_hud("a ward's walk entry is the city's, not a tribe page",
		not _panel()._breadcrumb_row.visible and _collect_meta(_panel(), HudTribeVocab.CITY_PAGE_META).size() == 1
			and _collect_meta(_panel(), HudTribeVocab.TRIBE_PAGE_META).is_empty())
	var wards_text := _labels_text(_panel())
	h._assert_hud("the Wards list names each ward as `<name> ward`, each with a focus selector",
		wards_text.to_lower().contains("wards") and wards_text.contains("Greyfen ward") and wards_text.contains("Pinewold ward")
			and _collect_meta(_panel(), HudTribeVocab.NAME_LINK_META).size() == 3
			and _collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_PICKER_META).size() == 3)
	h._assert_hud("a healthy city draws no failing line",
		_collect_meta(_panel(), HudTribeVocab.CITY_FAILING_META).is_empty())
	var pickers := _collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_PICKER_META)
	h._assert_hud("Greyfen's selector reads Crafts, the others None (%s)" % [(pickers[1] as OptionButton).text],
		(pickers[1] as OptionButton).text == "Crafts" and (pickers[0] as OptionButton).text == "None"
			and (pickers[1] as OptionButton).item_count == 5)
	h._assert_hud("the city page's People legend counts wards, and no `tribe` word is on it",
		wards_text.contains("3 wards") and not wards_text.contains("3 bands") and not wards_text.contains("tribe"))
	var labels: Array = []
	for zone in panel._zone_order():
		labels.append(panel._tab_label_text(zone))
	h._assert_hud("the city page's tabs read City, Work, Military (%s)" % str(labels),
		labels == [HudTribeVocab.CITY_ZONE_TAB, HudWorkVocab.ZONE_TAB_WORK, HudWorkVocab.ZONE_TAB_ARMY,
			HudWorkVocab.ZONE_TAB_PEOPLES])
	var own_zone := panel.block_host(BandCityPanel.ZONE_BAND, null)
	h._assert_hud("…and its City zone holds no Guard and no Defence box",
		own_zone != null and own_zone.find_child(HudTribeVocab.GUARD_BOX_NODE, true, false) == null
			and _collect_meta(own_zone, HudTribeVocab.DEFENCE_BOX_META).is_empty())
	var city_guard := panel.block_host(BandCityPanel.ZONE_ARMY, null).find_child(HudTribeVocab.GUARD_BOX_NODE, true, false)
	var city_defence := _collect_meta(_panel(), HudTribeVocab.DEFENCE_BOX_META)
	h._assert_hud("the city page has a Guard box in city words and one Defence box per ward, each named `<name> ward`",
		city_guard != null and city_guard.tooltip_text == HudBattleVocab.GUARD_BOX_TIP_CITY
			and city_defence.size() == 3 and wards_text.contains("3 wards")
			and _collect_meta(_panel(), HudTribeVocab.DEFENCE_NAME_META).size() == 3
			and String((_collect_meta(_panel(), HudTribeVocab.DEFENCE_NAME_META)[0] as Node).get_meta(
				HudTribeVocab.DEFENCE_NAME_META)).ends_with(" ward")
			and _collect_meta(_panel(), HudTribeVocab.LEVY_PICKER_META).size() == 1)
	await h._save("city_page")
	for edge in [SIDE_LEFT, SIDE_BOTTOM]:
		panel.set_dock(edge)
		for zone in panel._zone_order():
			panel.set_active_tab(zone)
			bandpanel.rerender()
			await h._settle()
			await h._settle()
			if edge == SIDE_LEFT:
				await h._save("city_tab_%s_narrow" % String(zone))
		if edge == SIDE_LEFT:
			panel.set_active_tab(BandCityPanel.ZONE_BAND)
	bandpanel.rerender()
	await h._settle()
	pickers = _collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_PICKER_META)

	# ---- a focus nobody carries out -------------------------------------------------------------------
	h._assert_hud("a ward on None or Crafts carries no mark",
		_collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_NOBODY_META).is_empty())
	var unmanned := _roster()
	unmanned[0].merge({"ward_focus": FOCUS_LEARNING, "idle_workers": 0}, true)
	unmanned[1].merge({"ward_focus": FOCUS_LEARNING, "idle_workers": 6}, true)
	unmanned[2].merge({"ward_focus": FOCUS_BELIEF, "idle_workers": 0}, true)
	h._hud.update_band_alerts(unmanned)
	bandpanel.render_city(CITY_ID)
	panel.set_active_tab(BandCityPanel.ZONE_WORK)
	await h._settle()
	var tips: Array = []
	for mark in _collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_NOBODY_META):
		tips.append((mark as Control).tooltip_text)
	h._assert_hud("Learning and Belief wear the mark with no idle workers, and Learning with 6 idle does not (%s)" % str(tips),
		tips == [HudTribeVocab.WARD_FOCUS_NOBODY_TIPS[FOCUS_LEARNING], HudTribeVocab.WARD_FOCUS_NOBODY_TIPS[FOCUS_BELIEF]])
	await h._save("city_focus_nobody")
	h._hud.update_band_alerts(_roster())
	bandpanel.render_city(CITY_ID)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()
	pickers = _collect_meta(_panel(), HudTribeVocab.WARD_FOCUS_PICKER_META)

	# ---- the focus selector sends city_focus ----------------------------------------------------------
	var lines: Array = []
	var record := func(p: Dictionary) -> void: lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", "")))
	h._hud.tribe_command_requested.connect(record)
	(pickers[2] as OptionButton).item_selected.emit(4)
	(pickers[0] as OptionButton).item_selected.emit(1)
	h._hud.tribe_command_requested.disconnect(record)
	h._assert_hud("picking Belief on Saltmarch and Food on Pinewold sends `city_focus 0 13 belief` and `city_focus 0 11 food` (%s)"
			% str(lines), lines == ["city_focus 0 13 belief", "city_focus 0 11 food"])

	# ---- FAILING --------------------------------------------------------------------------------------
	h._hud.update_band_alerts(_roster(true))
	bandpanel.render_city(CITY_ID)
	await h._settle()
	var failing := _collect_meta(_panel(), HudTribeVocab.CITY_FAILING_META)
	h._assert_hud("a failing city states what it is short of and the turns left in one amber line (%s)"
			% [String(failing[0].get_meta(HudTribeVocab.CITY_FAILING_META)) if not failing.is_empty() else "none"],
		failing.size() == 1
			and String(failing[0].get_meta(HudTribeVocab.CITY_FAILING_META))
				== "Failing: short of a granary · 14 turns left")
	h._assert_hud("several shortfalls read `A and B`, and the last turn is singular",
		TribePage.failing_text({"city_failing_turns": 3, "city_grace_turns": 20,
			"city_short_of": SHORT_GRANARY_AND_BELIEF}) == "Failing: short of a granary and belief · 17 turns left"
		and TribePage.failing_text({"city_failing_turns": 19, "city_grace_turns": 20, "city_short_of": 1})
			== "Failing: short of enough people · 1 turn left"
		and TribePage.failing_text({"city_failing_turns": 0, "city_grace_turns": 20, "city_short_of": 1}) == "")
	await h._save("city_page_failing")
	h._hud.update_band_alerts(roster)

	# ---- DRILL-IN -------------------------------------------------------------------------------------
	h._hud.show_unit_selection(roster[1])
	await h._settle()
	h._assert_hud("a ward's panel is titled `Greyfen ward` under `‹ Reedwater City` (%s | %s)"
			% [_panel()._name_label.text, _panel()._breadcrumb_link.text],
		_panel()._name_label.text == "Greyfen ward" and _panel()._breadcrumb_row.visible
			and _panel()._breadcrumb_link.text == "‹ Reedwater City")
	h._assert_hud("while drilled in the cycler counts the city's wards (%s)" % _count_text(), _count_text() == "2 / 3")
	var leader_text := _leader_text()
	h._assert_hud("the leader block names the ward's head an Alderman (%s)" % leader_text,
		leader_text.contains("Alderman Orrin") and not leader_text.contains("Chief"))
	var ward_text := _labels_text(_panel())
	h._assert_hud("a ward says city, not tribe: `Reedwater City · 3 wards` and `set by the city`",
		ward_text.contains("Reedwater City · 3 wards") and ward_text.contains("set by the city")
			and not ward_text.contains("Tribe:") and not ward_text.contains("the tribe"))
	await h._save("city_drilled_ward")
	h._hud.show_unit_selection(roster[0])
	await h._settle()
	leader_text = _leader_text()
	h._assert_hud("the seat ward's head is the Mayor (%s)" % leader_text, leader_text.contains("Mayor Tamsin"))
	h._assert_hud("a ward council reads `Ward council — X speaks` and the seat's assembly `City assembly — X speaks`",
		HudFormat.band_leader_phrase({"leader_name": "Orrin", "leader_kind": 2, "city_id": CITY_ID,
				"city_mayor_name": "Tamsin"}) == "Ward council — Orrin speaks"
			and HudFormat.band_leader_phrase({"leader_name": "Tamsin", "leader_kind": 2, "city_id": CITY_ID,
				"city_mayor_name": "Tamsin"}) == "City assembly — Tamsin speaks"
			and HudFormat.band_leader_phrase({"leader_name": "Orrin", "leader_kind": 1}) == "Chief Orrin")
	await h._save("city_drilled_seat")
	# The breadcrumb's first half returns to the city page.
	_panel().breadcrumb_activated.emit()
	await h._settle()
	h._assert_hud("the breadcrumb returns to the city's page", _panel()._name_label.text == CITY_TITLE
		and not _collect_meta(_panel(), HudTribeVocab.CITY_PAGE_META).is_empty())
	h._hud.show_unit_selection(roster[3])
	await h._settle()
	h._assert_hud("the join clock shows on the unjoined band's own panel (%s)" % _labels_text(_panel()).substr(0, 0),
		_labels_text(_panel()).contains("Can join Reedwater City — joins in 4 turns unless it moves")
			and not _panel()._breadcrumb_row.visible)
	await h._save("city_join_band_tab")

	# ---- THE PEOPLES TAB: the city's page answers for every ward and holds the whole diplomacy ---------------
	h._hud.update_band_alerts(roster)
	FactionNames.update([{"faction": FACTION, "name": CITY_NAME}, {"faction": THEIRS, "name": THEIR_NAME}])
	h._hud.update_goodwill({"known": [{"other_faction": THEIRS, "total": 0.6, "reported_turn": 58, "components": []}],
		"own": [{"other_faction": THEIRS, "total": 0.1, "components": []}], "cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": [THEIRS]})
	h._hud.update_dealings([{"id": 910, "kind": HudDealingsVocab.KIND_TREATY_PROPOSAL, "sender_faction": THEIRS, "sender_band": 4410,
		"receiver_faction": FACTION, "receiver_band": int(GREYFEN["band_id"]), "source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""},
		"stay_turns": 0, "payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false, "turns_left": 3,
		"goods_sent": {}, "goods_asked": {}, "treaty": {"road_rights": true, "hospitality": false, "bundles": []}, "terms": "",
		"carrier": "", "party_band": 0, "party_workers": 0, "shipper_band": 0}])
	bandpanel.render_city(CITY_ID)
	_panel().set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()
	await h._settle()
	h._assert_hud("city peoples: the city's page holds the answer waiting on a ward and the diplomacy",
		_labels_text(_panel()).contains("Proposes") and NodeQuery.find_button_by_text(_panel(), HudDealingsVocab.TREATY_PROPOSE_LABEL) != null
		and not NodeQuery.find_button_by_text(_panel(), HudDealingsVocab.TREATY_PROPOSE_LABEL).disabled)
	h._assert_hud("city peoples: the badge counts what waits, hot",
		String(_panel()._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("text", "")) == "1"
		and bool(_panel()._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("hot", false)))
	await h._save("city_peoples")
	h._hud.update_dealings([])
	h._hud.update_treaties({})
	h._hud.update_goodwill({})
	FactionNames.reset()
	bandpanel.render_city(CITY_ID)
	await h._settle()

	# ---- THE `Band:` PICKER ---------------------------------------------------------------------------
	var closed := TribePicker.entries(roster, false)
	var opened := TribePicker.entries(roster, true)
	h._assert_hud("the picker lists `Reedwater City` and Ashfell when closed (%s)" % str(closed.map(func(e): return e["label"])),
		closed.map(func(e): return e["label"]) == [CITY_TITLE, "Ashfell"])
	h._assert_hud("…and the wards indented as `<name> ward` once the fold opens",
		opened.map(func(e): return e["label"]) == [CITY_TITLE, "Pinewold ward", "Greyfen ward",
			"Saltmarch ward", "Ashfell"] and int(opened[1]["indent"]) == 1 and int(opened[0]["indent"]) == 0)
	h._assert_hud("a picked city's face is `Reedwater City`, a picked ward's `Greyfen ward`",
		TribePicker.face_of(roster, {}, TRIBE_ID) == CITY_TITLE
			and TribePicker.face_of(roster, roster[1], HudTribeVocab.NO_TRIBE) == "Greyfen ward")
	var row := TribePicker.build_row(roster, roster[1], HudTribeVocab.NO_TRIBE, true,
		func(_entity: int) -> void: pass, func(_tribe: int) -> void: pass, func() -> void: pass)
	var picker_host := PanelContainer.new()
	picker_host.custom_minimum_size = Vector2(360, 0)
	picker_host.add_child(row)
	h._hud.add_child(picker_host)
	picker_host.position = Vector2(500, 150)
	await h._settle()
	h._assert_hud("the `Band:` row draws the ward's face and the city-wording fold",
		_labels_text(picker_host).contains("Greyfen ward"))
	await h._save("city_picker")
	picker_host.queue_free()

	# ---- THE ORB: the join offer -----------------------------------------------------------------------
	var orb_lines: Array = []
	var orb_record := func(p: Dictionary) -> void: orb_lines.append(String(MAIN_SCRIPT.format_chief_proposal(p).get("line", "")))
	h._hud.chief_proposal_requested.connect(orb_record)
	h._hud.update_band_alerts(roster)
	h._hud.turn_orb.open_popover()
	await h._settle()
	h._assert_hud("the orb carries one `Greyfen can join` style row for Ashfell",
		NodeQuery.has_label_containing(h._hud.turn_orb._popover, "Ashfell can join Reedwater"))
	h._assert_hud("…with the clock line and exactly one button, Join now, and no Not now",
		NodeQuery.has_label_containing(h._hud.turn_orb._popover, "joins in 4 turns unless it moves")
			and _orb_buttons("Join now").size() == 1 and _orb_buttons("Not now").is_empty())
	await h._save("city_orb_join_offer")
	(_orb_buttons("Join now")[0] as Button).pressed.emit()
	h._hud.chief_proposal_requested.disconnect(orb_record)
	h._assert_hud("Join now sends `city_join 0 14`, never a proposal answer (%s)" % str(orb_lines),
		orb_lines == ["city_join 0 14"])
	h._assert_hud("a ward never raises an offer, and a band with no offer raises none",
		h._hud._attention.city_join_attention([roster[0], roster[1]]).is_empty()
			and h._hud._attention.city_join_attention([_no_offer()]).is_empty())

	# ---- leave the harness as it was ---------------------------------------------------------------
	bandpanel._city_page_id = HudTribeVocab.NO_CITY

func _no_offer() -> Dictionary:
	var band := _member(ASHFELL, false)
	band["city_join_offer"] = false
	return band

func _leader_text() -> String:
	var found := _collect_meta(_panel(), HudWorkVocab.BAND_LEADER_BLOCK_META)
	return _labels_text(found[0]) if not found.is_empty() else ""
