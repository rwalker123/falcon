extends RefCounted

## EARLY DIPLOMACY, THE CLIENT'S SECOND HALF (issue #233, slice C2) — the Peoples tab's regard words and
## treaty rows, End treaty, the per-people hospitality toggle and its breach confirm, the treaty sheet (over a
## road and by an envoy), a counter that names new agreed trade, and an envoy's row in the Parties zone.
##
## One chapter of the `ui_preview` state walk, appended after `dealings` and handing the reference band
## back like it. Its fixtures are the Dealings chapter's own (`DEALINGS`): the same three peoples, the
## same ties and dealings, shaped as the native decoder writes them, plus the goodwill / treaty / policy
## rows this slice reads. Every command is asserted by EQUALITY through the real `Main` builders.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
const EXPECTED_CHECKPOINTS := 97

const DEALINGS := preload("res://tools/ui_preview/chapters/dealings.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

var h
var _fx
## The peoples the sim names as treaty-capable (`treaty_peoples`): the sheets are composed against these; the greyed case narrows it.
var _treaty_peoples: Array = [DEALINGS.BRACK_FACTION, DEALINGS.THORN_FACTION, DEALINGS.MOOR_FACTION, DEALINGS.ASH_FACTION]

const PANEL_RESERVER := &"band_panel"

## What each people thinks of the player (`known`, as of a turn) and what the player thinks of it (`own`).
## The cuts are the sim's: below -0.2 wary, above 0.2 friendly.
const CUT_WARY := -0.2
const CUT_FRIENDLY := 0.2
const BRACK_THINKS := 0.6
const THORN_THINKS := -0.5
const BRACK_WE_THINK := 0.1
const THORN_WE_THINK := 0.5
const MOOR_WE_THINK := 0.0
## Brackwater's reasons: gifts and a road warm it, a broken treaty chills it.
const BRACK_GIFTS := 0.8
const BRACK_LINK := 0.2
const BRACK_BREACH := -0.4
const THORN_BREACH := -0.6
## The word's cuts (the sim's) and each people's word, `own` = THEIR word to us, `known` = OUR word to them.
## Brackfolk trust us not yet (a 0.02 reason, still shown), Thornfolk's word is doubted but they trust ours.
const CUT_WORD_DOUBTED := -0.2
const CUT_WORD_TRUSTED := 0.1
const BRACK_WORD_KEPT := 0.12
const BRACK_OUR_WORD_KEPT := 0.02
const THORN_WORD_BROKEN := -0.3
const THORN_WORD_UNPAID := -0.03
const THORN_OUR_WORD_KEPT := 0.15
## The turn the treaty with Brackfolk was formed.
const TREATY_FORMED := 44

## A bundle the sheets compose: a shipment of flint, paid in food.
const BUNDLE_FLINT := 2.0
const BUNDLE_FOOD := 5.0
const COUNTER_BUNDLE_HIDE := 3.0
const COUNTER_BUNDLE_FOOD := 1.0
## The envoy the Thornfolk sheet sends, and the party that walks one in the Parties zone.
const ENVOY_PEOPLE := 2
## What one worker carries and what the home band's larder holds in the peace sheet's goods states.
const PEACE_CARRY_PER_WORKER := 4.0
const PEACE_LARDER := 60.0
const ENVOY_PARTY_ENTITY := 7391
## How long a tooltip needs to appear (the engine's own delay) and the margin the harness waits past it.
const TOOLTIP_WAIT_SECONDS := 1.0
## The widest a tab badge reads (two digits), for the tab-bar fit claim.
const TAB_WIDEST_BADGE := "88"

var _commands: Array = []

## Our people's tribe: the treaty strip, the places row and the waiting answers are on its page.
const OUR_TRIBE := 7
const OUR_TRIBE_NAME := "Ashfell"
## A second band of the tribe, standing where it sees Thornfolk, and a treaty proposal addressed to it alone.
const SECOND_ENTITY := 1299
const SECOND_NAME := "Stonebank"
const SECOND_PROPOSAL := 990


func run(harness) -> void:
	h = harness
	_fx = DEALINGS.new()
	_fx.h = harness
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_RIGHT)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.set_band_city_panel(panel)
	h._hud.diplomacy_command_requested.connect(func(payload: Dictionary) -> void: _commands.append(payload))

	var prior_turn: int = h._hud._band_labor.current_turn()
	FactionNames.update([
		{"faction": 0, "name": "Ashfolk"}, {"faction": DEALINGS.BRACK_FACTION, "name": DEALINGS.BRACK_PEOPLE},
		{"faction": DEALINGS.THORN_FACTION, "name": DEALINGS.THORN_PEOPLE},
		{"faction": DEALINGS.MOOR_FACTION, "name": DEALINGS.MOOR_PEOPLE}])
	h._hud.update_overlay(DEALINGS.TURN, {})
	h._hud.update_connections(_fx._ties())
	h._hud.update_band_alerts([_tribal_home()])
	h._hud.update_faction_policies([_policy([{"other_faction": DEALINGS.THORN_FACTION, "open": false}])])
	h._hud.update_treaties(_treaties(true))
	h._hud.update_goodwill(_goodwill())
	h._hud.update_dealings(_fx._dealings())
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()

	await _peoples_states(panel)
	await _action_states(panel)
	panel.set_dock(SIDE_RIGHT)
	await h._settle()
	await _sheet_states(panel)
	await _counter_states(panel)
	panel.set_dock(SIDE_LEFT)
	await h._settle()
	await _envoy_row_states(panel)
	await _tribe_page_states(panel)
	_command_states()

	# Hand the reference band back, so a chapter appended after this one starts where the rest do.
	h._hud.reset_world_state()
	FactionNames.reset()
	h._hud.set_band_city_panel(null)
	h._hud.set_reserved_inset(PANEL_RESERVER, SIDE_LEFT, 0.0)
	h._hud.set_reserved_inset(PANEL_RESERVER, SIDE_RIGHT, 0.0)
	panel.queue_free()
	await h.get_tree().process_frame
	h._hud.update_overlay(prior_turn, {})
	h._hud.update_connections([])
	h._hud.update_band_alerts([BandFx.band_fixture()])
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()


# ---- (a) THE PEOPLES TAB: regard and treaty rows --------------------------------------------------

func _peoples_states(panel: BandCityPanel) -> void:
	await h._save("treaties_peoples")
	var block := panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false) as Control
	h._assert_hud("peoples: the Peoples tab carries a diplomacy block", block != null)
	var rows := _people_rows(block)
	h._assert_hud("peoples: one block per people the wire names, ascending (%s)" % [_row_factions(rows)],
		_row_factions(rows) == [DEALINGS.BRACK_FACTION, DEALINGS.THORN_FACTION, DEALINGS.MOOR_FACTION])
	var brack := _people_row(rows, DEALINGS.BRACK_FACTION)
	var thorn := _people_row(rows, DEALINGS.THORN_FACTION)
	var moor := _people_row(rows, DEALINGS.MOOR_FACTION)
	var b_they := _face(brack, RegardFace.SIDE_THEIRS)
	var b_we := _face(brack, RegardFace.SIDE_OURS)
	h._assert_hud("peoples: friendly Brackfolk show a smile in their colour, and ours is a flat mouth in ours",
		b_they != null and b_they.spec()["mood"] == HudDealingsVocab.WORD_FRIENDLY
		and b_they.spec()["color"] == WarnOffPlaces.people_color(DEALINGS.BRACK_FACTION)
		and b_we != null and b_we.spec()["mood"] == HudDealingsVocab.WORD_NEUTRAL
		and b_we.spec()["color"] == WarnOffPlaces.people_color(HudConst.PLAYER_FACTION_ID))
	var t_they := _face(thorn, RegardFace.SIDE_THEIRS)
	h._assert_hud("peoples: wary Thornfolk wear the lidded frown, and we think well of them",
		t_they != null and t_they.spec()["mood"] == HudDealingsVocab.WORD_WARY
		and _face(thorn, RegardFace.SIDE_OURS).spec()["mood"] == HudDealingsVocab.WORD_FRIENDLY)
	var m_they := _face(moor, RegardFace.SIDE_THEIRS)
	h._assert_hud("peoples: a people nobody has reported on is an outlined `?` (not heard), never a default neutral",
		m_they != null and m_they.spec()["mood"] == RegardFace.MOOD_UNKNOWN
		and m_they.tooltip_text == HudDealingsVocab.THEY_UNKNOWN_TIP)
	var m_we := _face(moor, RegardFace.SIDE_OURS)
	h._assert_hud("peoples: …but with no `own` row our face is neutral (a total of zero) and says nothing has moved it",
		m_we != null and m_we.spec()["mood"] == HudDealingsVocab.WORD_NEUTRAL
		and m_we.tooltip_text.contains(HudDealingsVocab.GOODWILL_REASONS_NONE)
		and m_we.tooltip_text.contains(HudDealingsVocab.WE_FEEL_FORMAT[HudDealingsVocab.WORD_NEUTRAL] % DEALINGS.MOOR_PEOPLE))
	var theirs: RegardFace = b_they
	h._assert_hud("peoples: the hover says as of which turn and WHY, in words (\"%s\")" % theirs.tooltip_text.replace("\n", " | "),
		theirs != null and theirs.tooltip_text.contains("on turn %d" % (DEALINGS.RESOLVED - 2))
			and theirs.tooltip_text.contains("+0.8 gifts") and theirs.tooltip_text.contains("-0.4 a broken treaty")
			and theirs.tooltip_text.contains("+0.2 a road between us"))
	h._assert_hud("peoples: …strongest reason first", theirs != null
		and theirs.tooltip_text.find("gifts") < theirs.tooltip_text.find("a road between us"))
	h._assert_hud("peoples: the labels They:, We: and the word line are gone",
		not _text(brack).contains("They:") and not _text(brack).contains("We:") and not _text(brack).contains("word"))
	h._assert_hud("peoples: …and no raw number stands on the row itself",
		not _text(brack).contains("0.6") and not _text(brack).contains("0.8"))
	h._assert_hud("peoples: a treaty in force reads its terms in words",
		_text(brack).contains("Road rights") and _text(brack).contains("Hospitality")
			and _text(brack).contains("Agreed trade: 2.0 flint for 5.0 food"))
	h._assert_hud("peoples: …and says since when on its hover",
		_label_with(brack, "Road rights").tooltip_text.contains("In force since turn %d" % TREATY_FORMED))
	h._assert_hud("peoples: a people with no treaty reads `No treaty`", _text(thorn).contains("No treaty"))
	h._assert_hud("peoples: End treaty is offered where a treaty stands, and only there",
		_action(brack, HudDealingsVocab.PEOPLE_ACTION_END) != null
			and _action(thorn, HudDealingsVocab.PEOPLE_ACTION_END) == null
			and _action(moor, HudDealingsVocab.PEOPLE_ACTION_END) == null)
	h._assert_hud("peoples: every people can be proposed to",
		_action(brack, HudDealingsVocab.PEOPLE_ACTION_PROPOSE) != null
			and _action(thorn, HudDealingsVocab.PEOPLE_ACTION_PROPOSE) != null
			and _action(moor, HudDealingsVocab.PEOPLE_ACTION_PROPOSE) != null)
	var brack_hospitality := _action(brack, HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	var thorn_hospitality := _action(thorn, HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	var moor_hospitality := _action(moor, HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	h._assert_hud("peoples: the hospitality toggle shows the sim's state: treaty-held open, override closed, default open",
		brack_hospitality.text == HudDealingsVocab.HOSPITALITY_OPEN_LABEL
			and thorn_hospitality.text == HudDealingsVocab.HOSPITALITY_CLOSED_LABEL
			and moor_hospitality.text == HudDealingsVocab.HOSPITALITY_OPEN_LABEL)
	h._assert_hud("peoples: …and each hover says whose word it is",
		brack_hospitality.tooltip_text == HudDealingsVocab.HOSPITALITY_TREATY_TOOLTIP
			and thorn_hospitality.tooltip_text == HudDealingsVocab.HOSPITALITY_OVERRIDE_TOOLTIP
			and moor_hospitality.tooltip_text == HudDealingsVocab.HOSPITALITY_DEFAULT_TOOLTIP)
	for row in rows:
		h._assert_hud("peoples: every block is two lines of copy (the name with its faces, the treaty) and a strip (%s)" % _text(row).left(30),
			_copy_lines(row) == 2)
	_word_states(brack, thorn, moor)
	h._assert_hud("peoples: the tribe's page holds the diplomacy and no ties list (that is a band's)",
		not _text(panel).contains(HudDealingsVocab.BANDS_SECTION.to_upper())
			and not _text(panel).contains(HudDealingsVocab.BANDS_SECTION))
	# A real hover: the engine's own tooltip, drawn over the row.
	await _hover(theirs)
	await h._save("treaties_peoples_hover")
	_unhover()


## The faces: ring from each side's word (`known` row's word is OUR word on THEIR face, `own` row's THEIR word on OURS),
## sides never swapped, hovers silent at `untested` and naming the right side at `doubted`.
func _word_states(brack: Control, thorn: Control, moor: Control) -> void:
	var b_they := _face(brack, RegardFace.SIDE_THEIRS)
	var b_we := _face(brack, RegardFace.SIDE_OURS)
	h._assert_hud("faces: Brackfolk: their ring is none (our word is untested to them), ours is gold (their word is trusted)",
		b_they.spec()["ring"] == RegardFace.RING_NONE and b_we.spec()["ring"] == RegardFace.RING_TRUSTED)
	var t_they := _face(thorn, RegardFace.SIDE_THEIRS)
	var t_we := _face(thorn, RegardFace.SIDE_OURS)
	h._assert_hud("faces: Thornfolk: their ring is gold (they trust our word), ours is broken (we doubt theirs)",
		t_they.spec()["ring"] == RegardFace.RING_TRUSTED and t_we.spec()["ring"] == RegardFace.RING_DOUBTED)
	h._assert_hud("faces: the hover names the right side (\"%s\")" % t_we.tooltip_text.replace("\n", " | "),
		t_we.tooltip_text.contains("You doubt their word.") and not t_we.tooltip_text.contains("They doubt")
		and t_they.tooltip_text.contains("They trust your word.") and not t_they.tooltip_text.contains("You trust"))
	h._assert_hud("faces: reasons are signed, strongest first (broken before unpaid)",
		t_we.tooltip_text.contains("-0.30 a broken treaty") and t_we.tooltip_text.contains("-0.03 unpaid shipments")
		and t_we.tooltip_text.find("a broken treaty") < t_we.tooltip_text.find("unpaid shipments"))
	h._assert_hud("faces: at `untested` the hover is silent about the word",
		not b_they.tooltip_text.contains("word") and not _face(moor, RegardFace.SIDE_OURS).tooltip_text.contains("word"))
	h._assert_hud("faces: a 0.02 reason on an untested word is not shown", not b_they.tooltip_text.contains("kept treaties"))
	var sizes := {}
	for row in [brack, thorn, moor]:
		var they := _face(row, RegardFace.SIDE_THEIRS)
		var we := _face(row, RegardFace.SIDE_OURS)
		sizes[snappedf(they.get_global_rect().end.x, 0.5)] = true
		sizes[snappedf(we.get_global_rect().end.x, 0.5)] = true
		h._assert_hud("faces: theirs then ours, one size", they.get_global_rect().position.x < we.get_global_rect().position.x
			and they.custom_minimum_size == RegardFace.box_size() and we.custom_minimum_size == RegardFace.box_size())
	h._assert_hud("faces: aligned down the list whatever the rings (%d right edges)" % sizes.size(), sizes.size() == 2)

# ---- (b) END TREATY, THE BORDER TOGGLE, AND THEIR CONFIRMS ----------------------------------------

func _action_states(panel: BandCityPanel) -> void:
	var rows := _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	# ---- End treaty confirms, and says what a breach costs --------------------------------------------
	_commands.clear()
	var end := _action(_people_row(rows, DEALINGS.BRACK_FACTION), HudDealingsVocab.PEOPLE_ACTION_END)
	end.emit_signal("pressed")
	await h._settle()
	var dialog := _dialog()
	h._assert_hud("end: End treaty asks first", dialog != null and _commands.is_empty())
	h._assert_hud("end: …the prompt names the people and says it costs their goodwill (\"%s\")" % (dialog.dialog_text if dialog != null else ""),
		dialog != null and dialog.dialog_text == HudDealingsVocab.TREATY_END_CONFIRM_FORMAT % DEALINGS.BRACK_PEOPLE
			and dialog.dialog_text.contains("trust your word much less"))
	await h._save("treaties_end_confirm")
	if dialog != null:
		dialog.emit_signal("confirmed")
	h._assert_hud("end: confirming emits ONE command", _commands.size() == 1)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		h._assert_hud("end: …spelled `end_treaty 0 1` (got `%s`)" % line,
			line == "end_treaty 0 %d" % DEALINGS.BRACK_FACTION)
	await _drop_dialog()

	# ---- the hospitality toggle: a plain flip fires on the press ----------------------------------------------
	_commands.clear()
	var thorn_hospitality := _action(_people_row(rows, DEALINGS.THORN_FACTION), HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	thorn_hospitality.emit_signal("pressed")
	h._assert_hud("hospitality: opening to a people we had closed to asks nothing and emits ONE command",
		_commands.size() == 1 and _dialog() == null)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		h._assert_hud("hospitality: …spelled `set_hospitality 0 open 2` (got `%s`)" % line,
			line == "set_hospitality 0 open %d" % DEALINGS.THORN_FACTION)
	_commands.clear()
	var moor_hospitality := _action(_people_row(rows, DEALINGS.MOOR_FACTION), HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	moor_hospitality.emit_signal("pressed")
	h._assert_hud("hospitality: closing to a people with no treaty asks nothing", _commands.size() == 1 and _dialog() == null)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		h._assert_hud("hospitality: …spelled `set_hospitality 0 closed 3` (got `%s`)" % line,
			line == "set_hospitality 0 closed %d" % DEALINGS.MOOR_FACTION)

	# ---- closing against a treaty that holds them open is a breach, and asks ----------------------------
	_commands.clear()
	var brack_hospitality := _action(_people_row(rows, DEALINGS.BRACK_FACTION), HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	brack_hospitality.emit_signal("pressed")
	await h._settle()
	var breach := _dialog()
	h._assert_hud("hospitality: closing to the people whose treaty holds them open asks first",
		breach != null and _commands.is_empty())
	h._assert_hud("hospitality: …and says it ends the treaty, a breach that costs their goodwill (\"%s\")" % (breach.dialog_text if breach != null else ""),
		breach != null and breach.dialog_text == HudDealingsVocab.HOSPITALITY_BREACH_CONFIRM_FORMAT % DEALINGS.BRACK_PEOPLE
			and breach.dialog_text.contains("ends your treaty") and breach.dialog_text.contains("trust your word much less"))
	await h._save("treaties_hospitality_breach_confirm")
	if breach != null:
		breach.emit_signal("confirmed")
	h._assert_hud("hospitality: confirming emits ONE command", _commands.size() == 1)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		h._assert_hud("hospitality: …spelled `set_hospitality 0 closed 1` (got `%s`)" % line,
			line == "set_hospitality 0 closed %d" % DEALINGS.BRACK_FACTION)
	await _drop_dialog()
	# Cancelling leaves nothing sent.
	_commands.clear()
	brack_hospitality.emit_signal("pressed")
	await h._settle()
	var again := _dialog()
	if again != null:
		again.emit_signal("canceled")
	h._assert_hud("hospitality: cancelling the breach sends nothing", _commands.is_empty())
	await _drop_dialog()


# ---- (c) THE TREATY SHEET: over a road, by an envoy, and with nobody to send to ---------------------

func _sheet_states(panel: BandCityPanel) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	var rows := _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))

	# ---- over the road: Brackwater has a published standing link ----------------------------------------
	_action(_people_row(rows, DEALINGS.BRACK_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
	await h._settle()
	await h._save("treaties_sheet_road")
	var form := _form()
	h._assert_hud("sheet: Propose a treaty opens the treaty sheet in the band's drawer",
		form != null and String(form.get_meta(HudWidgets.VERB_FORM_META, "")) == HudDealingsVocab.COMPOSE_MISSION_TREATY)
	var text := _text(form)
	h._assert_hud("sheet: …titled with the people", text.contains(HudDealingsVocab.TREATY_SHEET_TITLE_FORMAT % DEALINGS.BRACK_PEOPLE))
	_assert_no_send_choices("road", form)
	var send := Q.find_meta_node(form, HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("sheet: Propose is greyed with no term, and the reason stands beside it in the quiet ink",
		send != null and send.disabled and send.text == HudDealingsVocab.TREATY_PROPOSE_BUTTON
			and send.tooltip_text == HudDealingsVocab.TREATY_NEEDS_TERMS
			and _find_label(form, HudDealingsVocab.TREATY_NEEDS_TERMS) != null
			and _find_label(form, HudDealingsVocab.TREATY_NEEDS_TERMS).get_theme_color("font_color") == LookStyle.QUIET)
	var road: CheckBox = _fx._check_named(form, HudDealingsVocab.SHEET_TREATY_ROAD)
	if road != null:
		road.button_pressed = true
	await h._settle()
	_press_meta(HudDealingsVocab.TREATY_ADD_BUNDLE_META)
	await h._settle()
	h._assert_hud("sheet: Add agreed trade adds a bundle block with both lists",
		_has(_form(), HudDealingsVocab.TREATY_BUNDLE_HEAD_FORMAT % 1)
			and _has(_form(), HudDealingsVocab.TREATY_BUNDLE_SENT_SECTION)
			and _has(_form(), HudDealingsVocab.TREATY_BUNDLE_PAID_SECTION))
	var empty_send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("sheet: a bundle that carries nothing greys the send, reason beside it in amber",
		empty_send != null and empty_send.disabled
			and empty_send.tooltip_text == HudDealingsVocab.TREATY_BUNDLE_NEEDS_SENT
			and _find_label(_form(), HudDealingsVocab.TREATY_BUNDLE_NEEDS_SENT) != null)
	_add_leg_good(0, "material:flint")
	await h._settle()
	await _set_leg(0, "material:flint", BUNDLE_FLINT)
	await h._settle()
	_add_leg_good(1, "food")
	await h._settle()
	await _set_leg(0, "food", BUNDLE_FOOD)
	await h._settle()
	await h._save("treaties_sheet_road_filled")
	var filled := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("sheet: with a term and a bundle that carries something, Propose is live",
		filled != null and not filled.disabled and filled.text == HudDealingsVocab.TREATY_PROPOSE_BUTTON
			and filled.tooltip_text == HudWarnVocab.TIP_SEND_ROAD_FORMAT % _sender_name())
	_commands.clear()
	if filled != null:
		filled.emit_signal("pressed")
	h._assert_hud("sheet: Propose emits ONE command and closes the sheet", _commands.size() == 1 and _form() == null)
	if _commands.size() == 1:
		var formatted := MAIN_SCRIPT.format_diplomacy_command(_commands[0])
		var home_id := BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.HOME_ENTITY
		var brack_id := BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.BRACK_ENTITY
		var flint := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(BUNDLE_FLINT))
		var food := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(BUNDLE_FOOD))
		var want := "propose_treaty 0 %d %d road_rights bundle give material flint %s ask food %s" % [
			home_id, brack_id, flint, food]
		h._assert_hud("sheet: …`%s` (got `%s`)" % [want, String(formatted.get("line", ""))],
			String(formatted.get("line", "")) == want)
		h._assert_hud("sheet: …and the receipt names the terms in words",
			String(formatted.get("message", "")).contains("Road rights")
				and String(formatted.get("message", "")).contains("Agreed trade: 2.0 flint for 5.0 food"))

	# ---- by an envoy: Thornfolk have no road, but a band of theirs is named ----------------------------
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	_action(_people_row(rows, DEALINGS.THORN_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
	await h._settle()
	await h._save("treaties_sheet_envoy")
	var envoy_text := _text(_form())
	h._assert_hud("sheet: with no road the target is the known band of theirs (%s), unseen on the sheet" % DEALINGS.THORN_NAME,
		String(h._hud._bandpanel._send_route(int(h._hud._bandpanel.verb_band().get("band_id", -1)), DEALINGS.THORN_FACTION, {})["label"])
			== DEALINGS.THORN_NAME and not envoy_text.contains(DEALINGS.THORN_NAME + "."))
	_assert_no_send_choices("envoy", _form())
	var envoy_hospitality: CheckBox = _fx._check_named(_form(), HudDealingsVocab.SHEET_TREATY_HOSPITALITY)
	if envoy_hospitality != null:
		envoy_hospitality.button_pressed = true
	await h._settle()
	var envoy_road: CheckBox = _fx._check_named(_form(), HudDealingsVocab.SHEET_TREATY_ROAD)
	if envoy_road != null:
		envoy_road.button_pressed = true
	await h._settle()
	await h._settle()
	await h._save("treaties_sheet_envoy_filled")
	var envoy_send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("sheet: the envoy's send reads `Propose treaty` too, is live, and its hover says who goes",
		envoy_send != null and envoy_send.text == HudDealingsVocab.TREATY_PROPOSE_BUTTON and not envoy_send.disabled
			and envoy_send.tooltip_text == HudWarnVocab.TIP_SEND_ENVOY_FORMAT % _sender_name())
	_commands.clear()
	if envoy_send != null:
		envoy_send.emit_signal("pressed")
	h._assert_hud("sheet: Send envoy emits ONE command", _commands.size() == 1)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		var want := "send_envoy 0 %d %d %d road_rights hospitality" % [
			BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.HOME_ENTITY, HudWarnVocab.ENVOY_PARTY,
			BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.THORN_ENTITY]
		h._assert_hud("sheet: …`%s` (got `%s`)" % [want, line], line == want)

	# ---- nobody of theirs is known: the send is greyed with its reason ------------------------------------
	# Moorfolk has no tie of any strength (live or parked) on this frame, so the people knows no band of theirs.
	var parked_ties: Array = []
	for tie_variant in _fx._ties():
		var tie: Dictionary = (tie_variant as Dictionary).duplicate()
		if int(tie.get("subject_faction", -1)) == DEALINGS.MOOR_FACTION:
			continue
		parked_ties.append(tie)
	h._hud.update_connections(parked_ties)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	_action(_people_row(rows, DEALINGS.MOOR_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
	await h._settle()
	var moor_road: CheckBox = _fx._check_named(_form(), HudDealingsVocab.SHEET_TREATY_ROAD)
	if moor_road != null:
		moor_road.button_pressed = true
	await h._settle()
	await h._save("treaties_sheet_no_target")
	var moor_send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("sheet: with no band of theirs known the send is greyed, reason in amber beside it",
		moor_send != null and moor_send.disabled and moor_send.tooltip_text == HudDealingsVocab.TREATY_ENVOY_NO_TARGET
			and _find_label(_form(), HudDealingsVocab.TREATY_ENVOY_NO_TARGET) != null)
	h._hud.close_verb_form() if h._hud.has_method("close_verb_form") else null
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()

	# ---- a people known ONLY by a remembered tie: listed, and an envoy can go to its band -----------------
	FactionNames.update([
		{"faction": 0, "name": "Ashfolk"}, {"faction": DEALINGS.BRACK_FACTION, "name": DEALINGS.BRACK_PEOPLE},
		{"faction": DEALINGS.THORN_FACTION, "name": DEALINGS.THORN_PEOPLE},
		{"faction": DEALINGS.MOOR_FACTION, "name": DEALINGS.MOOR_PEOPLE},
		{"faction": DEALINGS.ASH_FACTION, "name": DEALINGS.ASH_PEOPLE}])
	var remembered_ties: Array = _fx._ties()
	remembered_ties.append(_fx._tie(DEALINGS.ASH_ENTITY, DEALINGS.ASH_NAME, DEALINGS.ASH_SEEN,
		DEALINGS.ASH_FACTION))
	h._hud.update_connections(remembered_ties)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	var ash_row = _people_row(rows, DEALINGS.ASH_FACTION)
	h._assert_hud("remembered: a people met only through a live tie is listed on the Peoples tab",
		ash_row != null)
	if ash_row != null:
		_action(ash_row, HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
		await h._settle()
		var ash_road: CheckBox = _fx._check_named(_form(), HudDealingsVocab.SHEET_TREATY_ROAD)
		if ash_road != null:
			ash_road.button_pressed = true
		await h._settle()
		await h._save("treaties_sheet_remembered")
		var ash_send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
		h._assert_hud("remembered: the envoy goes to the remembered band, named, send live",
			ash_send != null and not ash_send.disabled
				and String(h._hud._bandpanel._send_route(int(h._hud._bandpanel.verb_band().get("band_id", -1)),
				DEALINGS.ASH_FACTION, {})["label"]) == DEALINGS.ASH_NAME)
		h._hud.close_verb_form() if h._hud.has_method("close_verb_form") else null
	# ...and a people known ONLY through a PARKED tie (strength 0) is offered too: the sim's launch aim accepts
	# any edge from any band of the sender's people, so the envoy surface asks what the people knows.
	var parked_envoy_ties: Array = _fx._ties()
	parked_envoy_ties.append(_fx._tie(DEALINGS.ASH_ENTITY, DEALINGS.ASH_NAME, DEALINGS.ASH_SEEN,
		DEALINGS.ASH_FACTION, 0.0))
	h._hud.update_connections(parked_envoy_ties)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	h._assert_hud("parked: the people known only through a parked tie is an envoy destination",
		h._hud._band_labor.known_bands_of_people(DEALINGS.ASH_FACTION).size() == 1
			and h._hud._band_labor.remembered_factions().has(DEALINGS.ASH_FACTION))
	h._hud.update_connections(_fx._ties())
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()


# ---- (d) A COUNTER THAT NAMES NEW AGREED TRADE -----------------------------------------------------

func _counter_states(panel: BandCityPanel) -> void:
	# A treaty proposal waits on the Peoples tab, beside the treaties in force.
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.show_unit_selection(_tribal_home())
	_to_tribe_page()
	await h._settle()
	var block := panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) as Control
	var counter: Button = _fx._action(_fx._row(_fx._rows(block), DEALINGS.TREATY_IN), HudDealingsVocab.ANSWER_COUNTER)
	h._assert_hud("counter: a treaty proposal offers Counter", counter != null)
	if counter == null:
		return
	counter.emit_signal("pressed")
	await h._settle()
	await h._save("treaties_counter")
	var text := _text(_form())
	h._assert_hud("counter: the sheet keeps the published terms ticked and offers agreed trade of our own",
		text.contains(HudDealingsVocab.SHEET_TREATY_ROAD) and text.contains(HudDealingsVocab.TREATY_ADD_BUNDLE)
			and text.contains(HudDealingsVocab.TREATY_SHEET_ADD_HINT))
	_press_meta(HudDealingsVocab.TREATY_ADD_BUNDLE_META)
	await h._settle()
	_add_leg_good(0, "material:hide")
	await h._settle()
	await _set_leg(0, "material:hide", COUNTER_BUNDLE_HIDE)
	await h._settle()
	_add_leg_good(1, "food")
	await h._settle()
	await _set_leg(0, "food", COUNTER_BUNDLE_FOOD)
	await h._settle()
	await h._save("treaties_counter_bundle")
	var send: Array = _fx._find_meta_all(_form(), HudDealingsVocab.SHEET_ACTION_META)
	h._assert_hud("counter: the counter's send is live with a bundle that carries something",
		send.size() == 1 and not (send[0] as Button).disabled)
	_commands.clear()
	if send.size() == 1:
		(send[0] as Button).emit_signal("pressed")
	h._assert_hud("counter: Send counter emits ONE command", _commands.size() == 1)
	if _commands.size() == 1:
		var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		var flint := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(DEALINGS.PROPOSAL_FLINT))
		var food := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(DEALINGS.PROPOSAL_FOOD))
		var hide := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(COUNTER_BUNDLE_HIDE))
		var small_food := MAIN_SCRIPT.cargo_wire_text(MAIN_SCRIPT.cargo_wire_amount(COUNTER_BUNDLE_FOOD))
		var want := "answer_dealing 0 %d counter road_rights hospitality bundle give material flint %s ask food %s bundle give material hide %s ask food %s" % [
			DEALINGS.TREATY_IN, flint, food, hide, small_food]
		h._assert_hud("counter: …the kept terms then the new bundle, one grammar (got `%s`)" % line, line == want)


# ---- (e) AN ENVOY'S ROW IN THE PARTIES ZONE --------------------------------------------------------

func _envoy_row_states(panel: BandCityPanel) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_PARTIES)
	h._hud.update_band_alerts([_tribal_home(), _envoy_party()])
	h._hud.show_unit_selection(_tribal_home())
	await h._settle()
	await h._save("treaties_envoy_party")
	var text := _text(panel)
	h._assert_hud("envoy: the Parties row names who it is for and what it carries (\"%s\")" % text.left(0),
		text.contains(DEALINGS.THORN_NAME) and text.contains("Road rights") and text.contains("Hospitality"))
	var row_button := _find_party_button(panel)
	h._assert_hud("envoy: …and its hover states the proposal whole",
		row_button != null and row_button.tooltip_text.contains(
			HudDealingsVocab.ENVOY_TERMS_FORMAT % "Road rights · Hospitality"))
	h._assert_hud("envoy: …under the envoy's own mark, not the scout's",
		row_button != null and HudFormat.expedition_mission_mark("envoy") == "envoy"
			and HudFormat.expedition_mission_glyph("envoy") == HudFormat.PANEL_EXPEDITION_ENVOY_GLYPH)
	# ---- the six tabs fit the strip, with EVERY badge showing at its widest -----------------------------
	# The Dealings tab once made six; at the old padding the bar overran the side dock's strip and the card
	# widened past its reserved edge (the dock's border then ran through the tab bar and the rows).
	var interior := BandCityPanel.PANEL_WIDTH - BandCityPanel.PANEL_CHROME_H
	h._assert_hud("tabs: the six-tab bar fits the strip's interior as the badges stand (%.0f of %.0f)" % [
		panel._tab_bar.get_combined_minimum_size().x, interior],
		panel._tab_bar.get_combined_minimum_size().x <= interior)
	for zone in [BandCityPanel.ZONE_WORK, BandCityPanel.ZONE_PARTIES, BandCityPanel.ZONE_STORES,
			BandCityPanel.ZONE_TRADE, BandCityPanel.ZONE_PEOPLES]:
		panel.set_tab_badge(zone, TAB_WIDEST_BADGE, false)
	await h._settle()
	h._assert_hud("tabs: ...and with all five badges at two digits (%.0f of %.0f)" % [
		panel._tab_bar.get_combined_minimum_size().x, interior],
		panel._tab_bar.get_combined_minimum_size().x <= interior)
	await _tab_geometry(panel)
	h._hud.update_band_alerts([_tribal_home()])
	h._hud.show_unit_selection(_tribal_home())
	await h._settle()



## **THE TAB SHAPE** (`PanelTabs`): equal widths filling the row, the icon above the word, the badge clear of the word,
## no word clipped, and nothing moving when another tab opens.
func _tab_geometry(panel: BandCityPanel) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()
	await h._save("tabs_band_six_badged")
	var tabs: Array = panel._tab_bar.get_children()
	var interior := BandCityPanel.PANEL_WIDTH - BandCityPanel.PANEL_CHROME_H
	var rects: Array = []
	var faults: Array[String] = []
	for node in tabs:
		var tab := node as Control
		var rect := tab.get_global_rect()
		rects.append(rect)
		var word := tab.find_child(PanelTabs.WORD_NAME, true, false) as Label
		var mark := tab.find_child(PanelTabs.ICON_NAME, true, false) as Control
		var badge := tab.find_child(PanelTabs.BADGE_NAME, true, false) as Control
		var word_width := word.get_theme_font("font").get_string_size(word.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			PanelTabs.WORD_FONT_SIZE).x
		if word.size.x < word_width or not rect.grow(0.5).encloses(word.get_global_rect()):
			faults.append("%s: word clipped" % word.text)
		if mark == null or mark.get_global_rect().end.y > word.get_global_rect().position.y + 0.5 \
				or absf(mark.get_global_rect().get_center().x - rect.get_center().x) > 1.0:
			faults.append("%s: icon not centred above the word" % word.text)
		if badge != null and (badge.get_global_rect().intersects(word.get_global_rect())
				or not rect.grow(0.5).encloses(badge.get_global_rect())):
			faults.append("%s: badge on the word or outside the tab" % word.text)
	h._assert_hud("tabs: six, each with its icon above its word and its badge clear of it (%d, %s)" % [tabs.size(), str(faults)],
		tabs.size() == 6 and faults.is_empty())
	var widths: Array = rects.map(func(r): return (r as Rect2).size.x)
	h._assert_hud("tabs: equal widths filling the row (%s of %.0f)" % [str(widths), interior],
		widths.max() - widths.min() <= 1.0
			and absf((rects[-1] as Rect2).end.x - (rects[0] as Rect2).position.x - panel._tab_bar.size.x) <= 1.0)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()
	var after: Array = []
	for node in panel._tab_bar.get_children():
		after.append((node as Control).get_global_rect())
	h._assert_hud("tabs: the open tab is the size of a closed one, so selecting moves nothing", after == rects)

# ---- (f) THE TRIBE'S PAGE: answers for every band, the greyed treaty, the sheets and their sending band ----------------------------

func _second_band() -> Dictionary:
	var band: Dictionary = _tribal_home()
	band["name"] = SECOND_NAME
	band["id"] = SECOND_NAME
	band["entity"] = SECOND_ENTITY
	band = BandFx.with_band_id(band)
	band["pos"] = [DEALINGS.THORN_SEEN.x, DEALINGS.THORN_SEEN.y]
	return band


func _tribe_page_states(panel: BandCityPanel) -> void:
	var home := _tribal_home()
	var second := _second_band()
	var second_id := int(second["band_id"])
	var home_id := int(home["band_id"])
	var ties: Array = _fx._ties()
	var near: Dictionary = _fx._tie(DEALINGS.THORN_ENTITY, DEALINGS.THORN_NAME, DEALINGS.THORN_SEEN, DEALINGS.THORN_FACTION)
	near["observer_band_id"] = second_id
	ties.append(near)
	var proposal: Dictionary = _fx._dealing(SECOND_PROPOSAL, HudDealingsVocab.KIND_TREATY_PROPOSAL, DEALINGS.MOOR_FACTION,
		DEALINGS.MOOR_ENTITY, 0, SECOND_ENTITY, _fx._goods(), _fx._goods(), 0, 0,
		{"road_rights": true, "hospitality": false, "bundles": []})
	var waiting: Array = _fx._dealings()
	waiting.append(proposal)
	h._hud.update_band_alerts([home, second])
	h._hud.update_connections(ties)
	h._hud.update_dealings(waiting)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.show_unit_selection(home)
	await h._settle()

	# ---- what waits, for every band of the people, through the same rows ----
	_to_tribe_page()
	await h._settle()
	var block := panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) as Control
	var rows: Array = _fx._rows(block)
	h._assert_hud("tribe page: an answer for either band stands on it, each through the same row",
		_fx._row(rows, DEALINGS.TREATY_IN) != null and _fx._row(rows, SECOND_PROPOSAL) != null
		and _fx._action(_fx._row(rows, SECOND_PROPOSAL), HudDealingsVocab.ANSWER_ACCEPT) != null)
	var owed: int = DealingsRoster.group_awaiting_count([home_id, second_id], h._hud._band_labor)
	h._assert_hud("tribe page: the Peoples badge is the number waiting, hot (%d)" % owed,
		owed >= 2 and String(panel._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("text", "")) == str(owed)
		and bool(panel._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("hot", false)))
	var people_rows := _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	h._assert_hud("tribe page: every tribe's page shows the same people", _row_factions(people_rows).size() >= 3)
	_fx._action(_fx._row(rows, SECOND_PROPOSAL), HudDealingsVocab.ANSWER_REFUSE).emit_signal("pressed")
	h._assert_hud("tribe page: answering for the second band is the same command as on its own page",
		not _commands.is_empty())
	_commands.clear()
	# A band's own page, with a tribe, carries neither the answers nor the strip.
	h._hud.show_unit_selection(second)
	await h._settle()
	h._assert_hud("band page with a tribe: no answers wait on it and its block has no strip",
		panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.HOSPITALITY_OPEN_LABEL) == null)
	await h._save("treaties_band_peoples_read_only")

	# ---- Propose a treaty is greyed for a people the sim does not list, with the true reason on the hover ----
	_treaty_peoples = [DEALINGS.BRACK_FACTION, DEALINGS.THORN_FACTION]
	h._hud.update_treaties(_treaties(true))
	_to_tribe_page()
	await h._settle()
	people_rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	var moor_propose := _action(_people_row(people_rows, DEALINGS.MOOR_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE)
	h._assert_hud("greyed: a people the sim does not list has Propose a treaty greyed, not hidden",
		moor_propose != null and moor_propose.disabled
		and not _action(_people_row(people_rows, DEALINGS.BRACK_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).disabled
		and not _action(_people_row(people_rows, DEALINGS.THORN_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).disabled)
	h._assert_hud("greyed: with a live tie to them the hover says they have no tribe, in two lines (got '%s')" % (moor_propose.tooltip_text if moor_propose != null else ""),
		moor_propose != null and moor_propose.tooltip_text == HudDealingsVocab.TREATY_NO_TRIBE_REASON
		and moor_propose.tooltip_text.split("\n").size() == 2)
	await _hover(moor_propose)
	await h._save("treaties_greyed_no_tribe")
	_unhover()
	var parked: Array = []
	for tie_variant in ties:
		var tie: Dictionary = (tie_variant as Dictionary).duplicate()
		if int(tie.get("subject_faction", -1)) == DEALINGS.MOOR_FACTION:
			tie["strength"] = 0.0
		parked.append(tie)
	h._hud.update_connections(parked)
	await h._settle()
	people_rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	moor_propose = _action(_people_row(people_rows, DEALINGS.MOOR_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE)
	h._assert_hud("greyed: with no live tie to any band of theirs the hover says none of our bands is in touch (got '%s')" % (moor_propose.tooltip_text if moor_propose != null else ""),
		moor_propose != null and moor_propose.disabled and moor_propose.tooltip_text == HudDealingsVocab.TREATY_NO_TOUCH_REASON)
	await _hover(moor_propose)
	await h._save("treaties_greyed_no_touch")
	_unhover()
	h._hud.update_connections(ties)
	_treaty_peoples = [DEALINGS.BRACK_FACTION, DEALINGS.THORN_FACTION, DEALINGS.MOOR_FACTION, DEALINGS.ASH_FACTION]
	h._hud.update_treaties(_treaties(true))
	_to_tribe_page()
	await h._settle()

	# ---- the sheet: the nearest member that knows them by default, the page stays the tribe's, a re-render keeps it ----
	people_rows = _people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false))
	var bandpanel: BandPanelController = h._hud._bandpanel
	_action(_people_row(people_rows, DEALINGS.THORN_FACTION), HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
	await h._settle()
	h._assert_hud("from tribe: Propose a treaty opens the sheet and the page stays the tribe's",
		_form() != null and bandpanel._tribe_page_id == OUR_TRIBE and bandpanel.is_faction_page())
	h._assert_hud("from tribe: the default sender is the member nearest a band of theirs it knows (%s)" % SECOND_NAME,
		int(bandpanel.verb_band().get("band_id", -1)) == second_id)
	_assert_no_send_choices("from tribe", _form())
	await h._save("treaties_sheet_from_tribe")
	bandpanel.rerender()
	await h._settle()
	h._assert_hud("from tribe: the sheet survives a re-render of the same page, with the same sender",
		_form() != null and bandpanel._tribe_page_id == OUR_TRIBE and int(bandpanel.verb_band().get("band_id", -1)) == second_id)
	await _sender_rules(bandpanel, home, second)
	h._hud.close_verb_form()
	await h._settle()
	await _sheet_through_the_map(bandpanel, home, second)
	_to_tribe_page()
	await h._settle()
	h._assert_hud("from tribe: closing the sheet leaves the tribe's page", bandpanel._tribe_page_id == OUR_TRIBE and _form() == null)
	_action(_people_row(_people_rows(panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false)), DEALINGS.BRACK_FACTION),
		HudDealingsVocab.PEOPLE_ACTION_PROPOSE).emit_signal("pressed")
	await h._settle()
	h._assert_hud("from tribe: with a standing link to them the default sender is the member that has it",
		int(bandpanel.verb_band().get("band_id", -1)) == home_id)
	h._hud.close_verb_form()
	# The peace sheet is the same control and the same rule.
	h._hud.update_warn_off({"hostilities": [{"other_faction": DEALINGS.THORN_FACTION, "since_turn": 40, "last_attack_turn": 58,
		"started_by": DEALINGS.THORN_FACTION, "war_leader": ""}], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [], "held_sources": [], "stay_default_turns": 5})
	await h._settle()
	var peace := Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL)
	h._assert_hud("from tribe: a hostile people reads Offer peace… on the tribe's page", peace != null)
	if peace != null:
		peace.emit_signal("pressed")
		await h._settle()
		h._assert_hud("from tribe: the peace sheet is a form of its own and the page stays the tribe's",
			_form() != null and bandpanel._tribe_page_id == OUR_TRIBE)
		_assert_no_send_choices("peace from tribe", _form())
		await h._save("treaties_peace_sheet_from_tribe")
		h._assert_hud("peace: Paid by is on the sheet with two bands that could pay",
			_form().find_child("WarnPaidByPicker", true, false) != null)
		await _peace_rules(bandpanel, home, second)
		h._hud.close_verb_form()
	h._hud.update_warn_off({})
	h._hud.update_band_alerts([_tribal_home()])
	h._hud.update_connections(_fx._ties())
	h._hud.update_dealings(_fx._dealings())
	h._hud.show_unit_selection(_tribal_home())
	await h._settle()


## The peace sheet's send: by road with no goods, an envoy sized from the goods, each good capped by the free hands.
func _peace_rules(bandpanel: BandPanelController, home: Dictionary, second: Dictionary) -> void:
	var labor: HudBandLaborState = h._hud._band_labor
	var carry := PEACE_CARRY_PER_WORKER
	var carrying := home.duplicate()
	carrying["carry_per_worker"] = carry
	carrying["stores"] = {"provisions": PEACE_LARDER}
	var companion := second.duplicate()
	companion["carry_per_worker"] = carry
	h._hud.update_band_alerts([carrying, companion])
	var home_id := int(home["band_id"])
	bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, DEALINGS.BRACK_FACTION, {}, home_id, 0, "")
	await h._settle()
	var hands := labor.orderable_hands(carrying)
	h._assert_hud("peace: the home band has free hands to carry goods (%d)" % hands, hands >= 2)
	_assert_no_send_choices("peace road", _form())
	var send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("peace: with a road the send's hover says word goes by road, and what they may answer",
		send != null and not send.disabled and send.tooltip_text == HudWarnVocab.TIP_SEND_ROAD_FORMAT % _sender_name())
	_commands.clear()
	if send != null:
		send.emit_signal("pressed")
	var bare := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) if _commands.size() == 1 else ""
	h._assert_hud("peace: a road and no goods sends no envoy (got `%s`)" % bare,
		bare.begins_with("propose_peace ") and not bare.contains("envoy=") and not bare.contains(" give"))
	# Goods ride only with an envoy: the party is the fewest who can carry them.
	var parties: Array = []
	for load in [carry * 0.5, carry * 1.5, carry * 2.5]:
		bandpanel._trade_food = load
		parties.append(bandpanel.peace_party_for(carrying, bandpanel._trade_cargo_rows(carrying)))
	h._assert_hud("peace: the party grows with the goods, 1 then 2 then 3 (got %s)" % str(parties), parties == [1, 2, 3])
	bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, DEALINGS.BRACK_FACTION, {}, home_id, 0, "")
	bandpanel._trade_food = carry * 1.5
	bandpanel.rerender()
	await h._settle()
	await h._save("treaties_peace_sheet_goods")
	_assert_no_send_choices("peace goods", _form())
	h._assert_hud("peace: with goods the send's hover says someone goes to ask them",
		(Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button).tooltip_text
			== HudWarnVocab.TIP_SEND_ENVOY_FORMAT % _sender_name())
	h._assert_hud("peace: the pack meter is not on the sheet", not _text(_form()).contains("Pack"))
	var rows: Array = bandpanel._trade_cargo_rows(carrying)
	var ceiling: float = bandpanel._trade_good_max(carrying, rows, bandpanel._trade_cargo_goods(carrying, rows)[0])
	h._assert_hud("peace: a good's + stops at what the free hands carry together (%.1f of %.1f)" % [ceiling, hands * carry],
		is_equal_approx(ceiling, minf(PEACE_LARDER, hands * carry)))
	_commands.clear()
	(Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button).emit_signal("pressed")
	var line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) if _commands.size() == 1 else ""
	h._assert_hud("peace: goods send `envoy=2 give ...` (got `%s`)" % line, line.contains("envoy=2") and line.contains(" give"))
	# Changing who pays keeps the goods picked.
	bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, DEALINGS.BRACK_FACTION, {}, home_id, 0, "")
	bandpanel._trade_food = carry
	bandpanel._pick_warn_band(int(second["band_id"]))
	await h._settle()
	h._assert_hud("peace: changing Paid by keeps the goods picked and moves the sender",
		is_equal_approx(bandpanel._trade_food, carry) and int(bandpanel.verb_band().get("band_id", -1)) == int(second["band_id"]))
	bandpanel.rerender()
	await h._settle()
	h._assert_hud("peace: a re-render leaves the sender where the player put it",
		int(bandpanel.verb_band().get("band_id", -1)) == int(second["band_id"]))
	# With one band of ours there is nobody to choose between.
	h._hud.update_band_alerts([carrying])
	bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, DEALINGS.BRACK_FACTION, {}, home_id, 0, "")
	await h._settle()
	h._assert_hud("peace: Paid by is hidden with one band", _form().find_child("WarnPaidByPicker", true, false) == null)
	# A payer with a road but no free hand: goods are greyed with their reason, an empty offer still goes.
	var handless := carrying.duplicate()
	handless["working_age"] = 0
	handless["idle_workers"] = 0
	h._hud.update_band_alerts([handless])
	bandpanel.open_warn_sheet(HudWarnVocab.SHEET_PEACE, DEALINGS.BRACK_FACTION, {}, home_id, 0, "")
	await h._settle()
	var empty_send := Q.find_meta_node(_form(), HudDealingsVocab.TREATY_SEND_META) as Button
	h._assert_hud("peace: no free hand greys the goods with a reason, the empty offer still goes by road",
		_text(_form()).contains(HudWarnVocab.NO_HANDS_FOR_GOODS) and empty_send != null and not empty_send.disabled)
	await h._save("treaties_peace_sheet_no_hands")
	h._hud.update_band_alerts([carrying, companion])
	h._hud.close_verb_form()


func _command_states() -> void:
	var terms := {"road_rights": true, "hospitality": false, "bundles": []}
	h._assert_hud("commands: a treaty proposal with no terms builds nothing",
		MAIN_SCRIPT.format_propose_treaty({"band_id": 1, "destination_band_id": 2,
			"terms": {"road_rights": false, "hospitality": false, "bundles": []}}).is_empty())
	h._assert_hud("commands: …nor one with no destination",
		MAIN_SCRIPT.format_propose_treaty({"band_id": 1, "terms": terms}).is_empty())
	h._assert_hud("commands: an envoy with no party builds nothing",
		MAIN_SCRIPT.format_send_envoy({"band_id": 1, "destination_band_id": 2, "party_workers": 0,
			"terms": terms}).is_empty())
	h._assert_hud("commands: ending a treaty with nobody builds nothing", MAIN_SCRIPT.format_end_treaty({}).is_empty())
	h._assert_hud("commands: a per-people hospitality with no people builds nothing",
		MAIN_SCRIPT.format_set_hospitality({"open": true}).is_empty())
	h._assert_hud("commands: …nor with no state", MAIN_SCRIPT.format_set_hospitality({"other_faction": 2}).is_empty())


# ---- the sheets ask neither who sends, nor where, nor how many ---------------------------------------

const SEND_CHOICE_WORDS := ["From", "Send to", "Envoy", "Goes by road", "There's no road", "An envoy walks", "Over the road"]

## Neither the treaty nor the peace sheet names a From row, a target row, an Envoy stepper or a route sentence.
func _assert_no_send_choices(tag: String, form: Node) -> void:
	var text := _text(form)
	var found: Array = []
	for word in SEND_CHOICE_WORDS:
		if text.contains(word):
			found.append(word)
	h._assert_hud("%s: no From, Send to, Envoy or route sentence on the sheet (found %s)" % [tag, str(found)], found.is_empty())
	# The section label uppercases itself, so the heading is matched without regard to case.
	h._assert_hud("%s: no heading names a sending band" % tag, not _has(form, "· from"))
	h._assert_hud("%s: no sender picker and no party stepper" % tag,
		form.find_child("WarnFromPicker", true, false) == null and form.find_child("WarnEnvoyRow", true, false) == null)


## The name the send's hover gives the sender: its tribe or city.
func _sender_name() -> String:
	var band: Dictionary = h._hud._bandpanel.verb_band()
	return h._hud._bandpanel._government_name(band)


## THE MAP ANSWERS A SHEET'S JUMP LIKE A CLICK: a sending band whose hex is not selected has its hex clicked, which selects the hex
## and then whoever stands first on it. Neither sheet may lose its page, its sender or itself to that, even with another band first.
func _sheet_through_the_map(bandpanel: BandPanelController, home: Dictionary, second: Dictionary) -> void:
	var panel: BandCityPanel = bandpanel._panel
	var placed: Array = []
	for band in [home, second]:
		var stood: Dictionary = (band as Dictionary).duplicate(true)
		stood["current_x"] = int(stood["pos"][0])
		stood["current_y"] = int(stood["pos"][1])
		placed.append(stood)
	h._hud.update_band_alerts(placed)
	for first_there in [placed[1], placed[0]]:
		var tag := "itself" if first_there == placed[1] else "another band"
		var clicks: Array = []
		var clicked := func(x: int, y: int) -> void:
			var tile := {"x": x, "y": y}
			clicks.append(tile)
			h._hud.show_tile_selection(tile)
			var unit: Dictionary = (first_there as Dictionary).duplicate(true)
			unit["tile_info"] = tile
			h._hud.show_unit_selection(unit)
		h._hud.alert_focus_requested.connect(clicked)
		for sheet in ["treaty", "peace"]:
			# The panel last showed the other band, so nothing but the sheet can hold the page.
			h._hud.show_unit_selection(placed[0])
			_to_tribe_page()
			clicks.clear()
			await h._settle()
			if sheet == "treaty":
				bandpanel._on_people_propose_pressed(DEALINGS.THORN_FACTION)
			else:
				bandpanel._on_people_offer_peace_pressed(DEALINGS.THORN_FACTION)
			await h._settle()
			h._assert_hud("map jump, %s first on the hex: the %s sheet opens and the page stays the tribe's (page %d, %d jumps)" % [tag, sheet, bandpanel._tribe_page_id, clicks.size()],
				not clicks.is_empty() and _form() != null and bandpanel._tribe_page_id == OUR_TRIBE
				and panel.find_child(HudDealingsVocab.PEOPLES_BLOCK_NAME, true, false) != null)
			h._assert_hud("map jump, %s first on the hex: the %s sheet's sender is the band selected" % [tag, sheet],
				int(bandpanel.verb_band().get("band_id", -1)) == int(second["band_id"])
				and int(h._hud._selection.unit().get("band_id", -1)) == int(second["band_id"]))
			h._hud.close_verb_form()
			await h._settle()
		h._hud.alert_focus_requested.disconnect(clicked)
	# The player's own click on the band is still the way to its page.
	_to_tribe_page()
	h._hud.show_unit_selection(placed[1])
	await h._settle()
	h._assert_hud("map jump: a band the player clicks still brings up its own page", bandpanel._tribe_page_id == HudTribeVocab.NO_TRIBE)
	h._hud.update_band_alerts([home, second])


## The one sender rule, with bands that have and lack a free hand.
func _sender_rules(bandpanel: BandPanelController, home: Dictionary, second: Dictionary) -> void:
	var home_id := int(home["band_id"])
	var second_id := int(second["band_id"])
	var members := [home.duplicate(), second.duplicate()]
	var nearer_hands: int = h._hud._band_labor.orderable_hands(members[1])
	var other_hands: int = h._hud._band_labor.orderable_hands(members[0])
	h._assert_hud("sender: both fixture bands have a free hand (%d, %d)" % [nearer_hands, other_hands], nearer_hands > 0 and other_hands > 0)
	h._assert_hud("sender: with a standing road to Brackwater the band that has it, though the other is nearer",
		bandpanel._sender_for_people(DEALINGS.BRACK_FACTION, members) == home_id)
	h._assert_hud("sender: the nearest band that knows Thornfolk and has a hand",
		bandpanel._sender_for_people(DEALINGS.THORN_FACTION, members) == second_id)
	var handless := (members[1] as Dictionary).duplicate()
	handless["working_age"] = 0
	h._assert_hud("sender: the nearest band without a free hand is passed over for one that has (%d hands)" % h._hud._band_labor.orderable_hands(handless),
		h._hud._band_labor.orderable_hands(handless) == 0
		and bandpanel._sender_for_people(DEALINGS.THORN_FACTION, [members[0], handless]) == home_id)
	var knowing_only: int = bandpanel._sender_for_people(DEALINGS.THORN_FACTION, [handless])
	h._assert_hud("sender: with nobody free the nearest that knows them is named, so the sheet gives the true reason",
		knowing_only == second_id)



# ---- finders ---------------------------------------------------------------------------------------

func _people_rows(block: Node) -> Array:
	var rows: Array = []
	if block == null:
		return rows
	for child in block.get_children():
		if child is Control and (child as Control).has_meta(HudDealingsVocab.PEOPLE_ROW_META):
			rows.append(child)
	return rows

func _row_factions(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(int((row as Control).get_meta(HudDealingsVocab.PEOPLE_ROW_META)))
	return ids

func _people_row(rows: Array, faction: int) -> Control:
	for row in rows:
		if int((row as Control).get_meta(HudDealingsVocab.PEOPLE_ROW_META)) == faction:
			return row
	return null

func _text(root: Node) -> String:
	return _fx._text_of(root)

## Section labels are uppercased by their widget, so a needle is matched case-insensitively.
func _has(root: Node, needle: String) -> bool:
	return _text(root).to_lower().contains(needle.to_lower())

func _find_label(root: Node, needle: String) -> Label:
	return _fx._find_label(root, needle)

func _label_with(root: Node, needle: String) -> Label:
	return _fx._find_label(root, needle)

func _form() -> Control:
	return _fx._form()

## The regard face of one row (`known` = theirs, `own` = ours), or `null`.
func _face(row: Control, which: String) -> RegardFace:
	for node in _fx._find_meta_all(row, HudDealingsVocab.PEOPLE_GOODWILL_META):
		if node is RegardFace and String(node.get_meta(HudDealingsVocab.PEOPLE_GOODWILL_META)) == which:
			return node as RegardFace
	return null

## One action link of a people's strip, by its action id.
func _action(row: Control, action_id: String) -> Button:
	for node in _fx._find_meta_all(row, HudDealingsVocab.PEOPLE_ACTION_META):
		if node is Button and String(node.get_meta(HudDealingsVocab.PEOPLE_ACTION_META)) == action_id:
			return node as Button
	return null

## How many LINES OF COPY a block carries: its labels, ignoring the strip's links (controls).
func _copy_lines(row: Control) -> int:
	var lines := 0
	for child in row.get_children():
		if child is Label:
			lines += 1
		elif child is HBoxContainer and not (child as Control).has_meta(HudDealingsVocab.PEOPLE_ACTION_META):
			lines += 1
	return lines

## The first confirm dialog parented on the HUD, or `null`.
func _dialog() -> ConfirmationDialog:
	for child in h._hud.get_children():
		if child is ConfirmationDialog and not (child as ConfirmationDialog).is_queued_for_deletion():
			return child as ConfirmationDialog
	return null

func _drop_dialog() -> void:
	var dialog := _dialog()
	if dialog != null:
		dialog.queue_free()
	await h.get_tree().process_frame

func _press_meta(meta: StringName) -> void:
	var node := Q.find_meta_node(_form(), meta) as Button
	h._assert_hud("treaties: the sheet has a %s control" % meta, node != null)
	if node != null:
		node.emit_signal("pressed")

## `Add a good` on the Nth leg editor of the open sheet (0-based, in tree order).
func _add_leg_good(editor_index: int, key: String) -> void:
	var menus: Array = _fx._find_meta_all(_form(), HudDealingsVocab.LEG_ADD_META)
	h._assert_hud("treaties: the sheet has leg editor %d (%d found)" % [editor_index, menus.size()],
		editor_index < menus.size())
	if editor_index >= menus.size():
		return
	var popup := (menus[editor_index] as MenuButton).get_popup()
	var wanted := HudDealingsVocab.leg_label(key)
	for index in popup.item_count:
		if popup.get_item_text(index) == wanted:
			popup.id_pressed.emit(popup.get_item_id(index))
			return
	h._assert_hud("treaties: `Add a good` lists %s" % wanted, false)

## Step the `occurrence`th leg row keyed `key` (tree order across the sheet's editors) up to `amount`
## through its own `+`. Each press rebuilds the sheet, so the button is re-found and the sheet settled.
func _set_leg(occurrence: int, key: String, amount: float) -> void:
	var presses := int(round(amount / HudDealingsVocab.LEG_STEP)) - 1
	for _i in presses:
		var plus: Button = null
		var seen := 0
		for node in _fx._find_meta_all(_form(), HudDealingsVocab.LEG_STEP_META):
			if node is Button and String(node.get_meta(HudDealingsVocab.LEG_STEP_META)) == key \
					and (node as Button).text == HudWorkVocab.STEPPER_PLUS_FACE:
				if seen == occurrence:
					plus = node
					break
				seen += 1
		if plus == null:
			break
		plus.emit_signal("pressed")
		await h._settle()

## Park the real mouse over `control` and wait out the engine's tooltip delay, so the frame carries the
## tooltip the player would see.
func _hover(control: Control) -> void:
	if control == null:
		return
	var point := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		control.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), point)
	# The harness freezes `Engine.time_scale` at 0 for bit-identical frames, and the engine's tooltip
	# delay is a scaled timer: thaw the clock for the length of the hover and freeze it again, on a
	# timer that ignores the scale so the wait itself cannot hang.
	var frozen := Engine.time_scale
	Engine.time_scale = 1.0
	await h.get_tree().create_timer(TOOLTIP_WAIT_SECONDS, true, false, true).timeout
	Engine.time_scale = frozen
	await h._settle()

func _unhover() -> void:
	InputProbe.hover(h.get_viewport(), Vector2(-1.0, -1.0))

func _find_party_button(root: Node) -> Button:
	if root is Button and (root as Button).tooltip_text.contains(HudDealingsVocab.ENVOY_TERMS_FORMAT.split("%s")[0]):
		return root as Button
	for child in root.get_children():
		var found := _find_party_button(child)
		if found != null:
			return found
	return null


# ---- fixtures: shaped exactly as `dict/dealings.rs`, `dict/campaign.rs` and `dict/population.rs` write them

func _policy(overrides: Array) -> Dictionary:
	return {"faction": 0, "hospitality": true, "accept_own_gifts": true, "hospitality_overrides": overrides}

func _goodwill_row(faction: int, total: float, reported: int, parts: Dictionary = {}) -> Dictionary:
	var row := {"other_faction": faction, "gifts": 0.0, "exchanges": 0.0, "stationed": 0.0, "link": 0.0,
		"treaty": 0.0, "breach": 0.0, "total": total, "reported_turn": reported,
		"word_kept": 0.0, "word_broken": 0.0, "word_unpaid": 0.0, "word_total": 0.0}
	row.merge(parts, true)
	return row

func _goodwill() -> Dictionary:
	return {
		"known": [
			_goodwill_row(DEALINGS.BRACK_FACTION, BRACK_THINKS, DEALINGS.RESOLVED - 2,
				{"gifts": BRACK_GIFTS, "link": BRACK_LINK, "breach": BRACK_BREACH,
					"word_kept": BRACK_OUR_WORD_KEPT, "word_total": BRACK_OUR_WORD_KEPT}),
			_goodwill_row(DEALINGS.THORN_FACTION, THORN_THINKS, DEALINGS.RESOLVED - 4,
				{"breach": THORN_BREACH, "word_kept": THORN_OUR_WORD_KEPT, "word_total": THORN_OUR_WORD_KEPT}),
		],
		"own": [
			_goodwill_row(DEALINGS.BRACK_FACTION, BRACK_WE_THINK, DEALINGS.RESOLVED,
				{"word_kept": BRACK_WORD_KEPT, "word_total": BRACK_WORD_KEPT}),
			_goodwill_row(DEALINGS.THORN_FACTION, THORN_WE_THINK, DEALINGS.RESOLVED,
				{"word_broken": THORN_WORD_BROKEN, "word_unpaid": THORN_WORD_UNPAID,
				"word_total": THORN_WORD_BROKEN + THORN_WORD_UNPAID}),
			_goodwill_row(DEALINGS.MOOR_FACTION, MOOR_WE_THINK, DEALINGS.RESOLVED),
		],
		"cuts": {"wary_below": CUT_WARY, "friendly_above": CUT_FRIENDLY,
			"word_doubted_below": CUT_WORD_DOUBTED, "word_trusted_above": CUT_WORD_TRUSTED},
	}

## The home band, in our tribe: the Peoples tab that holds the whole diplomacy block is the tribe page's.
func _tribal_home() -> Dictionary:
	var band: Dictionary = _fx._home_band()
	band[HudTribeVocab.KEY_TRIBE_ID] = OUR_TRIBE
	band[HudTribeVocab.KEY_TRIBE_NAME] = OUR_TRIBE_NAME
	return band


## Show the tribe's page on its Peoples tab (the selection above put the band's own page up).
func _to_tribe_page() -> void:
	h._hud._bandpanel.render_tribe(OUR_TRIBE)


func _treaties(with_treaty: bool) -> Dictionary:
	var flint := {"material_id": "flint", "amount": BUNDLE_FLINT, "readings": [], "variety_name": ""}
	var treaties: Array = []
	if with_treaty:
		treaties.append({"other_faction": DEALINGS.BRACK_FACTION, "formed_turn": TREATY_FORMED, "terms": {
			"road_rights": true, "hospitality": true, "bundles": [{
				"sent": {"food": 0.0, "fodder": 0.0, "materials": [flint]},
				"returned": {"food": BUNDLE_FOOD, "fodder": 0.0, "materials": []}}]}})
	return {"treaties": treaties, "standing_links": [{
		"viewer_band": BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.HOME_ENTITY,
		"other_band": BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.BRACK_ENTITY,
		"other_faction": DEALINGS.BRACK_FACTION}],
		"treaty_peoples": _treaty_peoples}

func _envoy_party() -> Dictionary:
	return {
		"id": "Envoy %d" % ENVOY_PARTY_ENTITY,
		"name": DEALINGS.HOME_NAME,
		"size": ENVOY_PEOPLE,
		"entity": ENVOY_PARTY_ENTITY,
		"band_id": BandFx.FIXTURE_BAND_ID_OFFSET + ENVOY_PARTY_ENTITY,
		"faction": 0,
		"pos": [DEALINGS.HOME_TILE.x, DEALINGS.HOME_TILE.y],
		"current_x": DEALINGS.HOME_TILE.x,
		"current_y": DEALINGS.HOME_TILE.y,
		"home_band_entity": DEALINGS.HOME_ENTITY,
		"turns_of_food": 999.0,
		"stores": {},
		"is_expedition": true,
		"expedition_mission": "envoy",
		"expedition_phase": "outbound",
		"expedition_destination_band": BandFx.FIXTURE_BAND_ID_OFFSET + DEALINGS.THORN_ENTITY,
		"expedition_destination_name": "",
		"expedition_carry_cap": 0.0,
		"envoy_terms": {"road_rights": true, "hospitality": true, "bundles": []},
		"tile_info": {"x": DEALINGS.HOME_TILE.x, "y": DEALINGS.HOME_TILE.y, "terrain_label": "Prairie Steppe",
			"tags_text": "Fertile", "visibility_state": "active", "food_module": "", "food_module_label": "None"},
	}
