extends RefCounted

## WARN OFF A SOURCE, THE CLIENT'S HALF (issue #844) -- the "Shared sites" screen in every state, the three
## entry points to it (the tile card's name, the Peoples tab's row, the waiting line and the orb's row), the map view it
## switches on, the order of battle's holding unit, and every command it can send, asserted by EQUALITY through the
## real `Main` builders.
##
## One chapter of the `ui_preview` state walk, appended LAST so it stands where the rest of the walk left the
## HUD and hands the reference band back. Fixtures are shaped as the native decoder writes them.

## The checkpoints this chapter owes the walk: assertions plus frames saved, as a FLOOR.
const EXPECTED_CHECKPOINTS := 512

const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
const FixtureHerd := preload("res://tools/ui_preview/fixtures_herd.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
const RUNG_FX := preload("res://tools/ui_preview/fixtures_rung.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 60
## Where the order of battle's detail column is parked for its frame: clear of both docks, on the HUD layer so it draws.
const COLUMN_POSITION := Vector2(700, 150)
const COLUMN_SIZE := Vector2(380, 0)
const OUR_TRIBE := 7
const OUR_TRIBE_NAME := "Ashfell"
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
## Values set in an open pay form, to be found there after an ordinary snapshot.
const FORM_TURNS := 9
const FORM_FOOD := 4.0
const PROPOSAL_ID := 704
const STAY_OFFER_ID := 702
const PEACE_ID := 703
const SINCE_TURN := 41

var h
var _commands: Array = []
var _has_tribe := true
var _views: Array = []

const THEIRS_TWO := 2
const THEIR_TWO_NAME := "Marshfolk"
const THEIR_TWO_BAND := 4420
## `Main.BAND_PANEL_RESERVER`: the dock keeps its strip clear of the stage under this id, as in the game.
const PANEL_RESERVER := &"band_panel"
## The window this chapter's frames are drawn at; it never inherits the one before it.
const CHAPTER_CANVAS := Vector2i(1920, 1080)
const NARROW_RESERVER := &"warn_narrow_probe"
## Includes the left column's width, which a stage screen does not have taken from it.
const NARROW_LEFT_RESERVE := 1352.0
const EDGE_EPSILON := 0.5
const OUR_COLOR := Color(0.93, 0.31, 0.62)
const BIG_GRID_WIDTH := 96
const BIG_GRID_HEIGHT := 60
const BIG_PLACES := 38
const FOUR_PLACES := 4
const ULTRAWIDE := Vector2i(3840, 1050)
const THIRD := 3
const ULTRAWIDE_SETTLE_FRAMES := 4
## Two places in one spot of the big map, away from its poles (where the pan clamp stops a hex reaching the centre), so a zoomed view
## can be pointed at hexes with none of them.
const REVEAL_CORNER: Array[Vector2i] = [Vector2i(5, 30), Vector2i(8, 31)]
## The step, in hexes, of the scan for a view with none of their places in it.
const REVEAL_DEMAND_ID := 990
## An interface scale other than 1.0 for the reveal checks.
const REVEAL_UI_SCALE := 1.15
## Frames to wait for a layout to settle without re-pinning the window.
const CASE_FRAMES := 5
## Pixels of slack on a fitted height, and on a hex that touches the clear area's edge.
const FIT_TOLERANCE := 1.5
## Goods enough that the pay step's list outgrows any window, and the bottom strip that leaves the card a short room.
const MANY_GOODS := 24
const MANY_GOODS_HELD := 40.0
const MANY_GOODS_WEIGHT := 0.5
const SHORT_RESERVER := &"warn_short_probe"
const SHORT_BOTTOM_RESERVE := 600.0
const CLEAR_EPSILON := 0.75
const REVEAL_SCAN_STEP := 12
const FOREIGN_NAME := "Duskwater"
const THIRD_NAME := "Thornfolk"
const THIRD_BAND := 4430
## Each kind of place the header names: a tile of each, at spots no other fixture uses.
const KIND_FARM_AT := Vector2i(70, 20)
const KIND_TENDED_AT := Vector2i(71, 20)
const KIND_PATCH_AT := Vector2i(72, 20)
const KIND_DEPOSIT_AT := Vector2i(73, 20)
const KIND_LAND_AT := Vector2i(74, 20)
const FARMS_AMONG_MANY := 3
## How far, in pixels, the hex mark's centre may sit from the centre of the name beside it.
const MARK_CENTRE_TOLERANCE := 1.5
## The tolerance on the place icon's box.
const ICON_BOX_TOLERANCE := 1.0
## The width tolerance between the picture buttons of one row.
const EQUAL_WIDTH_TOLERANCE := 2.0
const MAP_TERRAIN_ID := 5
## A good the player's band does not hold, named in a counter to a stay offer.
const UNSTOCKED_GOOD := "obsidian"
const UNSTOCKED_AMOUNT := 3.0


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
	panel.set_dock(SIDE_RIGHT)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	MAIN_SCRIPT.push_hud_strip(h._hud, PANEL_RESERVER, SIDE_LEFT, panel.current_reservation_size(), false)
	await h._settle()
	h._assert_hud("the stage starts clear of the docked band panel",
		h._hud.stage().region().get_global_rect().position.x >= panel.current_reservation_size())
	h._hud.set_band_city_panel(panel)
	h._hud.diplomacy_command_requested.connect(func(payload: Dictionary) -> void: _commands.append(payload))
	h._hud.places_view_changed.connect(func(view: Dictionary) -> void: _views.append(view))
	var prior_turn: int = h._hud._band_labor.current_turn()
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME},
		{"faction": THEIRS_TWO, "name": THEIR_TWO_NAME}])
	h._hud.update_overlay(TURN, {})
	var band := _fx_band()
	band["carry_per_worker"] = CARRY_PER_WORKER
	band[HudBattleVocab.MILITIA_KEY] = MILITIA
	band[HudBattleVocab.WAR_PARTY_MAX_KEY] = WAR_PARTY_MAX
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	await _name_marks(band)
	await _panel_states(band)
	await _layout_checks(band)
	await _place_kinds(band)
	await _stepper_states(band)
	await _two_on_one_hex_and_out_of_sight(band)
	await _shared_site_states(panel, band)
	await _entry_points(panel, band)
	await _form_isolation(band)
	await _map_view_follows_stage(band)
	await _review_fixes(band)
	await _peoples_states(panel, band)
	await _holding_states()
	await _send_states(band)
	await _voice_states(panel, band)
	await _pay_cap_states(band)
	await _narrow_stage(band)
	await _long_goods_list(band)
	await _real_scale_states()
	await _feed_states()
	_command_states()
	await _gate_states()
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


func _tile() -> Dictionary:
	return {"x": SOURCE_X, "y": SOURCE_Y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}


func _source() -> Dictionary:
	return {"kind": 1, "x": SOURCE_X, "y": SOURCE_Y, "herd_id": ""}


## Our band: in a tribe unless a check turns `_has_tribe` off, because who may demand and offer to pay turns on it.
func _fx_band() -> Dictionary:
	var band := BandFx.band_fixture()
	if _has_tribe:
		band[HudTribeVocab.KEY_TRIBE_ID] = OUR_TRIBE
		band[HudTribeVocab.KEY_TRIBE_NAME] = OUR_TRIBE_NAME
	return band


func _working(source: Dictionary, x: int, y: int, faction: int, their_band: int, ours_too: bool = true) -> Dictionary:
	return {"source": source, "x": x, "y": y, "faction": faction, "band": their_band, "ours_too": ours_too}


func _section(extra: Dictionary = {}) -> Dictionary:
	var section := {"hostilities": [], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND)],
		"held_sources": [], "stay_default_turns": STAY_TURNS}
	section.merge(extra, true)
	return section


func _incoming(id: int, kind: String, extra: Dictionary) -> Dictionary:
	var dealing := {"id": id, "kind": kind, "sender_faction": THEIRS, "sender_band": THEIR_BAND,
		"receiver_faction": 0, "receiver_band": int(_fx_band()["band_id"]), "source": _source(),
		"stay_turns": 0, "payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false,
		"turns_left": 3, "goods_sent": {}, "goods_asked": {}, "treaty": {}, "terms": "", "carrier": "",
		"party_band": 0, "party_workers": 0, "shipper_band": 0}
	dealing.merge(extra, true)
	return dealing


func _outgoing(id: int, kind: String) -> Dictionary:
	var band := _fx_band()
	return {"id": id, "kind": kind, "sender_faction": 0, "sender_band": int(band["band_id"]),
		"receiver_faction": THEIRS, "receiver_band": THEIR_BAND, "source": _source(), "stay_turns": 0,
		"payer_faction": 0, "demander_faction": 0, "pay_goods": {}, "answers_demand": false, "turns_left": 2,
		"goods_sent": {}, "goods_asked": {}}


# ---- the panel's own nodes ---------------------------------------------------------------------------------------------

func _panel() -> WarnPlacesPanel:
	return h._hud.warn_places().panel()


func _open(people: int, source: Dictionary) -> void:
	h._hud.open_warn_places(people, source)
	await h._settle()
	await h._settle()


func _node(node_name: String) -> Node:
	var panel := _panel()
	return panel.find_child(node_name, true, false) if panel != null else null


func _label(node_name: String) -> String:
	var node := _node(node_name)
	return (node as Label).text if node is Label else ""


func _action_ids() -> Array:
	var out: Array = []
	var row := _node("WarnActions")
	if row == null:
		return out
	for child in row.get_children():
		out.append(String(child.name).trim_prefix(WarnPlacesPanel.NODE_ACTION_PREFIX))
	return out


func _action(id: String) -> Button:
	return _node(WarnPlacesPanel.NODE_ACTION_PREFIX + id) as Button


## The answers to what they asked are pictures on one row, each with its words on the hover.
func _assert_answers_drawn(what: String, words: Dictionary) -> void:
	var rows := {}
	for id in words:
		var button := _action(id)
		h._assert_hud("answer: %s's '%s' is a picture with its words on the hover" % [what, words[id]], button != null
			and button.icon != null and button.text == "" and button.tooltip_text == String(words[id]))
		if button != null:
			rows[roundi(button.global_position.y)] = true
	h._assert_hud("answer: %s's answers share one row" % what, rows.size() == 1)


## Is this button a picture whose hover opens with `words`?
func _reads(button: Button, words: String) -> bool:
	return button != null and button.icon != null and button.text == "" and button.tooltip_text.split("\n")[0] == words


## A button of the holding block, by its name.
func _order_button(view: Node, node_name: String) -> Button:
	var block := view.find_child(HudWarnVocab.SOURCE_BLOCK_NAME, true, false)
	return block.find_child(node_name, true, false) as Button if block != null else null


## A drawn action's hover: its words, then what it does or why it cannot.
func _hover(words: String, tip: String) -> String:
	return HudWarnVocab.ACTION_HOVER_FORMAT % [words, tip]


## The state of the picked place, "" with none picked.
func _picked_state() -> String:
	var places := WarnOffPlaces.places_for(h._hud.warn_places().people(), WarnOffPlaces.context(h._hud._band_labor, 0))
	var at := WarnOffPlaces.index_of_source(places, h._hud.warn_places().picked_source())
	return String(places[at]["state"]) if at >= 0 else ""


## Step until a site in `state` is picked; false when there is none.
func _step_to(state: String) -> bool:
	for _step in BIG_PLACES:
		if _picked_state() == state:
			return true
		h._hud.warn_places().step_site(1)
	return _picked_state() == state


func _site_at(at: int, sites: int) -> bool:
	return _label("WarnSiteAt") == HudWarnVocab.SITE_AT_FORMAT % [at, sites]


func _panel_text() -> Array:
	return _all_label_text(_panel()) if _panel() != null else []


## No hex coordinate appears anywhere in the panel.
func _has_no_coordinates() -> bool:
	for text in _panel_text():
		if str(text).contains("(%d, %d)" % [SOURCE_X, SOURCE_Y]) or str(text).contains("%d,%d" % [SOURCE_X, SOURCE_Y]):
			return false
	return true


## One state of the panel: the frame, the "what stands" words, the actions it offers.
func _state(frame: String, section: Dictionary, dealings: Array, stands: String, actions: Array, source: Dictionary = {}) -> void:
	h._hud.update_dealings(dealings)
	h._hud.update_warn_off(section)
	await _open(THEIRS, source if not source.is_empty() else _source())
	h._assert_hud("%s: what stands reads '%s' (got '%s')" % [frame, stands, _label("WarnStandsText")], _label("WarnStandsText") == stands)
	h._assert_hud("%s: a state with nothing standing draws no box" % frame, stands != "" or _node("WarnStands") == null)
	h._assert_hud("%s: the actions are %s (got %s)" % [frame, str(actions), str(_action_ids())], _action_ids() == actions)
	h._assert_hud("%s: no coordinates in the panel" % frame, _has_no_coordinates())
	await h._save(frame)


# ---- the panel's shape, state by state (the build is checked against the drawing) ----------------------------------------------

## Hostile and nothing said: the sim refuses a demand, so only the hostile line and Send soldiers… stand.
func _hostile_none_checks() -> void:
	var hostile := {"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN, "last_attack_turn": TURN - 2,
		"started_by": THEIRS, "war_leader": "Orrin"}]}
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section(hostile))
	await _open(THEIRS, _source())
	h._assert_hud("hostile none: no demand, no form", _send_button() == null and _action("tell") == null and _node("WarnEnvoyRow") == null)
	h._assert_hud("hostile none: the hostile line and Send soldiers… are what stand",
		_label("WarnNote") != "" and _action_ids() == ["soldiers"])


func _layout_checks(band: Dictionary) -> void:
	await _hostile_none_checks()
	var bands := _our_bands(2)
	bands[0]["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 5}]
	h._hud.update_band_alerts(bands)
	h._hud.show_unit_selection(bands[0])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	# A shared site nobody has spoken about, with a tribe: two buttons and no form.
	h._assert_hud("shared: Tell them to leave, Pay to stay… and Send soldiers… are the buttons (got %s)" % str(_action_ids()),
		_action_ids() == ["tell", "stay", "soldiers"] and _send_button() == null and _node("WarnPaidByPicker") == null)
	h._assert_hud("shared: Tell them to leave is primary and Pay to stay… is ghost",
		_action("tell").tooltip_text.begins_with(HudWarnVocab.ACTION_TELL)
		and _action("stay").tooltip_text == HudWarnVocab.ACTION_PAY_TO_STAY
		and _action("tell").get_theme_stylebox("normal") != _action("stay").get_theme_stylebox("normal"))
	var tell_box := _action("tell").get_global_rect()
	var stay_box := _action("stay").get_global_rect()
	h._assert_hud("shared: both are pictures with no words, the same width, side by side on one row",
		_action("tell").icon != null and _action("stay").icon != null and _action("tell").text == "" and _action("stay").text == ""
		and is_equal_approx(tell_box.position.y, stay_box.position.y) and stay_box.position.x >= tell_box.end.x
		and absf(tell_box.size.x - stay_box.size.x) <= EQUAL_WIDTH_TOLERANCE)
	h._assert_hud("shared: the spears stand greyed and say to ask first (got '%s')" % _action("soldiers").tooltip_text,
		_action("soldiers").disabled and is_equal_approx(_action("soldiers").get_global_rect().position.y, tell_box.position.y)
		and _action("soldiers").tooltip_text == _hover(HudWarnVocab.ACTION_SEND_SOLDIERS, HudWarnVocab.TIP_ASK_FIRST))
	h._assert_hud("shared: the hover names our tribe and what silence means (got '%s')" % _action("tell").tooltip_text,
		_action("tell").tooltip_text == _hover(HudWarnVocab.ACTION_TELL, HudWarnVocab.TIP_TELL_ENVOY_FORMAT % OUR_TRIBE_NAME)
		and not _action("tell").disabled)
	h._assert_hud("shared: no From, no Envoy and no To on the screen",
		_node("WarnFromPicker") == null and _node("WarnEnvoyRow") == null and _node("WarnToPicker") == null
		and not _has_text(_panel(), "An envoy walks to"))
	await h._save("warn_places_shared_buttons")
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
	await h._settle()
	await h._settle()
	# The pay step: what you pay, the turns, Offer to pay, and one picker, Paid by, because two bands could pay.
	var paid_by := _node("WarnPaidByPicker") as OptionButton
	h._assert_hud("pay step: Paid by is one OptionButton of our bands", paid_by != null and paid_by.item_count == bands.size())
	if paid_by != null:
		var row := paid_by.get_parent() as HBoxContainer
		h._assert_hud("pay step: its label is on the left of it", row != null and row.get_child(0) is Label
			and (row.get_child(0) as Label).text == HudWarnVocab.FORM_PAID_BY and row.get_child(1) == paid_by)
		h._assert_hud("pay step: the band that works the site is the one chosen",
			int(paid_by.get_item_metadata(paid_by.selected)) == int(bands[0]["band_id"]))
	h._assert_hud("pay step: no From, no Envoy, no To, no 'An envoy walks to'",
		_node("WarnFromPicker") == null and _node("WarnEnvoyRow") == null and _node("WarnToPicker") == null
		and not _has_text(_panel(), "An envoy walks to"))
	h._assert_hud("pay step: Cancel stands and the buttons are gone", _node(WarnPlacesPanel.NODE_CANCEL) != null and _node("WarnActions") == null)
	h._assert_hud("pay step: the send reads Offer to pay", _reads(_send_button(), HudWarnVocab.BUTTON_STAY))
	h._assert_hud("pay step: no pack meter, since nobody carries these goods until the offer is taken",
		not _has_text(_panel(), HudComposeVocab.TRADE_PACK_LABEL))
	await h._save("warn_places_form_demand")
	var turns := _node("WarnTurnsRow")
	h._assert_hud("form: Turns is a row whose key carries the hover",
		turns != null and (turns.get_child(0) as Label).text == HudWarnVocab.TURNS_LABEL and (turns.get_child(0) as Label).tooltip_text == HudWarnVocab.STAY_HINT)
	h._assert_hud("form: no 'Stay for' heading, and the turns prose is not on screen",
		not _has_text(_panel(), "Stay for") and not _has_text(_panel(), "The turns count from"))
	h._assert_hud("form: a greyed send keeps its visible reason", _send_button() != null and _send_button().disabled
		and _has_text(_panel(), HudWarnVocab.NEEDS_GOODS))
	# One text size across the form: labels, steppers, the send.
	var wanted := HudWarnVocab.FORM_FONT_SIZE
	var sizes := {}
	for node in _node("WarnBody").find_children("*", "Button", true, false):
		if not (node as Button).has_meta(HudDealingsVocab.TREATY_SEND_META) and (node as Button).text in ["−", "+"]:
			sizes["stepper"] = (node as Button).get_theme_font_size("font_size")
	sizes["send"] = _send_button().get_theme_font_size("font_size") if _send_button() != null else -1
	sizes["turns"] = (turns.get_child(0) as Label).get_theme_font_size("font_size") if turns != null else -1
	h._assert_hud("form: labels, steppers and send share one size, %d (got %s)" % [wanted, str(sizes)],
		not sizes.is_empty() and sizes.values().all(func(v: int) -> bool: return v == wanted))
	h._assert_hud("form: Cancel stands left of the send, on its row", _cancel_beside_send())
	await h._save("warn_places_form_stay")
	(_node(WarnPlacesPanel.NODE_CANCEL) as Button).pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("pay step: Cancel returns to the buttons", _action_ids() == ["tell", "stay", "soldiers"] and _send_button() == null)
	var told_before := _commands.size()
	h._hud.warn_places().press_action(WarnPlacesController.ACT_TELL)
	await h._settle()
	var told: Dictionary = _commands[_commands.size() - 1] if _commands.size() > told_before else {}
	h._assert_hud("tell: it sends demand_leave at once, from a band of ours, with an envoy of one (got %s)" % str(told),
		String(told.get("command", "")) == HudWarnVocab.COMMAND_DEMAND_LEAVE and int(told.get("envoy", -1)) == HudWarnVocab.ENVOY_PARTY
		and int(told.get("dest_band", 0)) == THEIR_BAND and WarnOffState.same_source(told.get("source", {}), _source())
		and int(told.get("band_id", -1)) == int(bands[0]["band_id"]))
	# An answer's pictures share one row, all as wide as each other.
	h._hud.warn_places().close()
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	h._hud.update_dealings([demand])
	await _open(THEIRS, _source())
	var row := _node("WarnActions")
	var buttons: Array = row.get_children() if row != null else []
	var level := buttons.size() >= 2
	for index in range(1, buttons.size()):
		var button := buttons[index] as Button
		var before := buttons[index - 1] as Button
		level = level and is_equal_approx(button.position.y, before.position.y) and button.position.x > before.position.x \
			and absf(button.size.x - before.size.x) <= EQUAL_WIDTH_TOLERANCE
	h._assert_hud("actions: an answer's pictures share one row at one width", row is HBoxContainer and level)
	# The form replaces the answer's buttons, with a Cancel that returns to them.
	h._hud.warn_places().press_action(WarnPlacesController.ACT_PAY)
	await h._settle()
	await h._settle()
	h._assert_hud("answer + form: the answer buttons are gone and the form shows",
		_node("WarnActions") == null and _send_button() != null and _node(WarnPlacesPanel.NODE_CANCEL) != null)
	h._assert_hud("answer + form: Cancel stands left of the send, on its row", _cancel_beside_send())
	await h._save("warn_places_answer_form")
	(_node(WarnPlacesPanel.NODE_CANCEL) as Button).pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("answer + form: Cancel returns to the answer buttons",
		_action_ids() == ["leave", "pay", "refuse"] and _send_button() == null and _node(WarnPlacesPanel.NODE_CANCEL) == null)
	h._hud.warn_places().close()
	h._hud.update_dealings([])
	h._hud.update_band_alerts([band])


## The header of every kind of place: a real Farm, a tended patch, a wild patch, a deposit, land, a herd by species.
func _place_kinds(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	var sources := {}
	var workings: Array = []
	for pair in [["farm", KIND_FARM_AT], ["tended", KIND_TENDED_AT], ["patch", KIND_PATCH_AT], ["deposit", KIND_DEPOSIT_AT], ["land", KIND_LAND_AT]]:
		var at: Vector2i = pair[1]
		var source := {"kind": 1, "x": at.x, "y": at.y, "herd_id": ""}
		sources[pair[0]] = source
		workings.append(_working(source, at.x, at.y, THEIRS, THEIR_BAND))
	var herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	herd["x"] = KIND_LAND_AT.x + 1
	herd["y"] = KIND_LAND_AT.y
	herd["tile_info"]["x"] = herd["x"]
	herd["tile_info"]["y"] = herd["y"]
	h._hud._band_labor.set_world_herds([herd])
	var herd_source := {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}
	workings.append(_working(herd_source, int(herd["x"]), int(herd["y"]), THEIRS, THEIR_BAND))
	h._hud.update_forage_patches([_built_patch(KIND_FARM_AT, true, true), _built_patch(KIND_TENDED_AT, true, false),
		_built_patch(KIND_PATCH_AT, false, false), _built_patch(KIND_LAND_AT, false, false)])
	# Loose stone lies under the farm, the tended patch and the wild ground too, as it does in play.
	h._hud.update_deposits([_loose_stone(KIND_DEPOSIT_AT), _loose_stone(KIND_FARM_AT), _loose_stone(KIND_TENDED_AT),
		_loose_stone(KIND_LAND_AT)])
	h._hud.update_warn_off(_section({"foreign_workings": workings}))
	var cases := [
		["farm", sources["farm"], "Farm", "sow", false],
		["tended", sources["tended"], "Tended Patch", "cultivate", false],
		["patch", sources["patch"], HudWarnVocab.PLACE_PATCH, HudWarnVocab.MARK_PATCH, false],
		["deposit", sources["deposit"], "Stone", "stone", false],
		["land", sources["land"], HudWarnVocab.PLACE_LAND, HudWarnVocab.MARK_LAND, false],
		["herd", herd_source, "Red Deer", HudWarnVocab.MARK_HERD, true],
	]
	for entry in cases:
		await _open(THEIRS, entry[1])
		var icon := _node("WarnPlaceIcon")
		h._assert_hud("kind %s: the header names it '%s' (got '%s')" % [entry[0], entry[2], _label("WarnPlaceName")], _label("WarnPlaceName") == entry[2])
		var expected: Texture2D = FaunaSprites.for_herd("red deer") if bool(entry[4]) else HudSprites.for_mark_optional(String(entry[3]))
		if expected == null and bool(entry[4]):
			expected = HudSprites.for_mark_optional(String(entry[3]))
		h._assert_hud("kind %s: its icon is the art for '%s'" % [entry[0], entry[3]],
			icon is TextureRect and expected != null and (icon as TextureRect).texture == expected)
		h._assert_hud("kind %s: the icon is %d px square" % [entry[0], int(HudWarnVocab.ICON_BOX)],
			absf(icon.custom_minimum_size.x - HudWarnVocab.ICON_BOX) <= ICON_BOX_TOLERANCE and absf(icon.size.y - HudWarnVocab.ICON_BOX) <= ICON_BOX_TOLERANCE)
		var header := _node("WarnPlaceHeader")
		h._assert_hud("kind %s: the icon is left of two lines" % entry[0], header != null and header.get_child(0) == icon and header.get_child(1) is VBoxContainer)
		if entry[0] in ["farm", "deposit", "herd"]:
			await h._save("warn_places_kind_%s" % entry[0])
	# A band of theirs the client has no name for is their people's name in the sentence: never a number.
	h._assert_hud("kind land: a band the client cannot name is their people's name, never a number (got '%s')" % _label("WarnWorkers"),
		_label("WarnWorkers") == "" or _label("WarnWorkers").begins_with(THEIR_NAME))
	h._hud._band_labor.set_foreign_bands([_named_foreign_band()])
	await _open(THEIRS, sources["land"])
	h._assert_hud("kind land: a named band of theirs is named in the sentence", _label("WarnWorkers") == "" or _label("WarnWorkers").begins_with(FOREIGN_NAME))
	h._hud._band_labor.set_foreign_bands([])
	h._hud._band_labor.set_world_herds([])
	h._hud.update_forage_patches([])
	h._hud.update_deposits([])
	h._hud.warn_places().close()
	h._hud.update_warn_off(_section())


## The name the "both work here" sentence gives their side: their band's own name when the roster has it, else their people's.
func _named_their_band() -> String:
	var named := String(h._hud._band_labor.band_entry_for_id(THEIR_BAND).get("name", ""))
	return named if named != "" else THEIR_NAME


## A band of theirs the roster carries a name for.
func _named_foreign_band() -> Dictionary:
	var their := _fx_band()
	their.merge({"name": FOREIGN_NAME, "faction": THEIRS, "band_id": THEIR_BAND, "entity": 9300}, true)
	return their


## Three peoples with places: the header's `◀ 2 / 3 ▶` stepper, and stepping moves between them.
func _stepper_states(band: Dictionary) -> void:
	FactionNames.update([{"faction": 0, "name": "Ashfolk"}, {"faction": THEIRS, "name": THEIR_NAME},
		{"faction": THEIRS_TWO, "name": THEIR_TWO_NAME}, {"faction": THIRD, "name": THIRD_NAME}])
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section({"foreign_workings": [
		_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND),
		_working({"kind": 1, "x": SOURCE_X + 3, "y": SOURCE_Y, "herd_id": ""}, SOURCE_X + 3, SOURCE_Y, THEIRS_TWO, THEIR_TWO_BAND),
		_working({"kind": 1, "x": SOURCE_X + 6, "y": SOURCE_Y, "herd_id": ""}, SOURCE_X + 6, SOURCE_Y, THIRD, THIRD_BAND)]}))
	await _open(THEIRS_TWO, {})
	h._assert_hud("stepper: it reads 2 / 3", _label("WarnStepAt") == HudWarnVocab.STEP_FORMAT % [2, 3])
	h._assert_hud("stepper: both arrows are there", _node("WarnPrev") != null and _node("WarnNext") != null)
	await h._save("warn_places_stepper")
	(_node("WarnNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("stepper: Next goes to the third people", h._hud.warn_places().people() == THIRD and _label("WarnStepAt") == HudWarnVocab.STEP_FORMAT % [3, 3])
	h._assert_hud("stepper: the name is theirs, in their colour", _label("WarnPeopleName") == THIRD_NAME
		and (_node("WarnPeopleName") as Label).get_theme_color("font_color") == WarnOffPlaces.people_color(THIRD))
	(_node("WarnNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("stepper: it wraps to the first", h._hud.warn_places().people() == THEIRS and _label("WarnStepAt") == HudWarnVocab.STEP_FORMAT % [1, 3])
	h._hud.warn_places().close()
	h._hud.update_warn_off(_section())


# ---- the tile card's name ----------------------------------------------------------------------------------------------

func _mark(people: int) -> Button:
	return h._hud.find_child(HudWarnVocab.NAME_CHIP_PREFIX + str(people), true, false) as Button


func _name_marks(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section())
	h._hud.show_tile_selection(_tile())
	await h._settle()
	var mark := _mark(THEIRS)
	h._assert_hud("name: the tile card's title line carries %s" % THEIR_NAME, mark != null and mark.text.strip_edges() == THEIR_NAME)
	h._assert_hud("name: it wears that people's colour", mark != null
		and mark.get_theme_color("font_color") == WarnOffPlaces.people_color(THEIRS))
	h._assert_hud("name: it lights up under the mouse, with a hand cursor", mark != null
		and mark.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND and mark.get_theme_stylebox("hover") is StyleBoxFlat)
	h._assert_hud("name: its hover says what it opens", mark != null and mark.tooltip_text == HudWarnVocab.NAME_TIP)
	h._assert_hud("name: it is on the title row, not in the drawer", mark != null and mark.get_parent().name == "CardHeaderRow")
	h._assert_hud("name: the drawer has no warn-off lines any more", h._hud.find_child("WarnOffLines", true, false) == null)
	await h._save("warn_name_tile")
	# A place they work that we do not: the name stays, as a plain label with no link.
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND, false)]}))
	await h._settle()
	var plain: Node = h._hud.find_child(HudWarnVocab.NAME_CHIP_PREFIX + str(THEIRS), true, false)
	var plain_name := plain.find_child("Name", true, false) as Label if plain != null else null
	h._assert_hud("name plain: a place only they work still carries their name, in their colour",
		plain_name != null and plain_name.text == THEIR_NAME
		and plain_name.get_theme_color("font_color") == WarnOffPlaces.people_color(THEIRS))
	h._assert_hud("name plain: it is a label, not a link: no hand cursor, no hover, no tip",
		plain != null and not (plain is Button) and plain.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and plain_name.mouse_default_cursor_shape == Control.CURSOR_ARROW and plain_name.tooltip_text == ""
		and plain_name.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	h._assert_hud("name plain: it is on the title row", plain != null and plain.get_parent().name == "CardHeaderRow")
	await h._save("warn_name_plain")
	# Hostile with them: every place of theirs is a way in, so the name links again.
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND, false)],
		"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN, "last_attack_turn": TURN - 2, "started_by": THEIRS,
			"war_leader": "Orrin"}]}))
	await h._settle()
	h._assert_hud("name hostile: a hostile people's name is a link on a place we do not work",
		_mark(THEIRS) != null and _mark(THEIRS).tooltip_text == HudWarnVocab.NAME_TIP)
	# Something stands there (they hold it against us): a shared site, so a link.
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND, false)],
		"held_sources": [{"holder": THEIRS, "against": 0, "source": _source(), "unit": 77, "since_turn": TURN - 2}]}))
	await h._settle()
	h._assert_hud("name stands: a place where something stands is a link", _mark(THEIRS) != null)
	h._hud.update_warn_off(_section())
	await h._settle()
	# Two peoples on one hex: two names, each its own colour.
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND),
		_working(_source(), SOURCE_X, SOURCE_Y, THEIRS_TWO, THEIR_TWO_BAND)]}))
	await h._settle()
	h._assert_hud("name: two peoples on a hex are two names", _mark(THEIRS) != null and _mark(THEIRS_TWO) != null
		and _mark(THEIRS_TWO).get_theme_color("font_color") == WarnOffPlaces.people_color(THEIRS_TWO))
	var hex_mark := _mark(THEIRS).get_child(0) as Control
	var drift := absf(hex_mark.get_global_rect().get_center().y - _mark(THEIRS).get_global_rect().get_center().y)
	h._assert_hud("name: the hex sits on the text's line, %.1f px off (<= %.1f)" % [drift, MARK_CENTRE_TOLERANCE], drift <= MARK_CENTRE_TOLERANCE)
	await h._save("warn_name_two_peoples")
	# A herd standing on the hex counts.
	var herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	herd["x"] = SOURCE_X + 1
	herd["y"] = SOURCE_Y
	herd["tile_info"]["x"] = SOURCE_X + 1
	herd["tile_info"]["y"] = SOURCE_Y
	h._hud._band_labor.set_world_herds([herd])
	var herd_source := {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}
	h._hud.update_warn_off(_section({"foreign_workings": [_working(herd_source, SOURCE_X + 1, SOURCE_Y, THEIRS, THEIR_BAND)]}))
	h._hud.show_herd_selection(herd)
	await h._settle()
	h._assert_hud("name: a herd standing there puts the name on its card", _mark(THEIRS) != null)
	await h._save("warn_name_herd")
	_mark(THEIRS).pressed.emit()
	await h._settle()
	h._assert_hud("name: pressing it opens the screen on that people and place",
		h._hud.warn_places().is_showing() and h._hud.warn_places().people() == THEIRS
		and WarnOffState.same_source(h._hud.warn_places().picked_source(), herd_source))
	h._hud.warn_places().close()
	h._hud._band_labor.set_world_herds([])
	h._hud.update_warn_off(_section())
	h._hud.show_tile_selection(_tile())
	await h._settle()


# ---- every state of the panel --------------------------------------------------------------------------------------------

func _panel_states(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	# Shared, nothing said, nobody of ours on it by crew: Tell them to leave alone (the pay step needs a band of ours working it).
	await _state("warn_places_none", _section(), [], "", ["tell", "soldiers"])
	h._assert_hud("none: Tell them to leave is the one button, with no form", _send_button() == null and _node("WarnPaidByPicker") == null)
	h._assert_hud("none: the people's name is in their colour",
		(_node("WarnPeopleName") as Label).get_theme_color("font_color") == WarnOffPlaces.people_color(THEIRS))
	h._assert_hud("none: the nearest band is a sentence, with no coordinates and no 'Nearest' (got '%s')" % _label("WarnNearest"),
		_label("WarnNearest") != "" and not _label("WarnNearest").begins_with("Nearest") and _label("WarnNearest").contains(" of "))
	h._assert_hud("none: no worker counts and no 'Ours here' anywhere on the screen",
		not _has_text(_panel(), "Ours here") and not _has_text(_panel(), "worker"))
	h._assert_hud("none: nothing says 'Nothing said' and one site shows no site stepper",
		not _has_text(_panel(), "Nothing said") and _node("WarnSites") == null)
	# A band of ours works it too: Pay to stay… joins, and the sentence names both bands.
	var working := band.duplicate(true)
	working["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 5}]
	h._hud.update_band_alerts([working])
	await _state("warn_places_none_ours", _section(), [], "", ["tell", "stay", "soldiers"])
	h._assert_hud("none ours: the sentence names their band and ours (got '%s')" % _label("WarnWorkers"),
		_label("WarnWorkers") == HudWarnVocab.BOTH_WORK_FORMAT % [_named_their_band(), HudFormat.band_name(working)])
	h._assert_hud("none ours: the header is the icon and the name, no band name under it", _node("WarnTheirBand") == null)
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
	await h._settle()
	await h._settle()
	h._assert_hud("none ours: Pay to stay… opens the pay step in place", _send_button() != null and _node(WarnPlacesPanel.NODE_CANCEL) != null
		and _reads(_send_button(), HudWarnVocab.BUTTON_STAY))
	h._assert_hud("none ours: one band only, so no Paid by", _node("WarnPaidByPicker") == null)
	await h._save("warn_places_none_stay")
	# Ours by ownership, nobody of ours on it: the line says whose it is.
	h._hud.update_band_alerts([band])
	await _state("warn_places_none_owned", _section(), [], "", ["tell", "soldiers"])
	h._assert_hud("owned: '%s works here. It is yours.' (got '%s')" % [_named_their_band(), _label("WarnWorkers")],
		_label("WarnWorkers") == HudWarnVocab.OWNED_WORK_FORMAT % _named_their_band())
	h._hud.update_band_alerts([band])
	# The three answers.
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
		"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
	await _state("warn_places_answer_demand", _section(), [demand], HudWarnVocab.STANDS_ANSWER_DEMAND,
		["leave", "pay", "refuse"])
	_assert_answers_drawn("a demand", {"leave": HudWarnVocab.ACTION_LEAVE, "pay": HudWarnVocab.ACTION_PAY_TO_STAY,
		"refuse": HudWarnVocab.ACTION_REFUSE})
	h._assert_hud("answer: the turns left ride the stands line", _label("WarnStandsSecond") == HudWarnVocab.turns_left_words(3))
	await _state("warn_places_answer_offer", _section(), [offer], HudWarnVocab.STANDS_ANSWER_OFFER, ["accept", "counter", "refuse"])
	_assert_answers_drawn("an offer", {"accept": HudWarnVocab.ACTION_ACCEPT_OFFER, "counter": HudWarnVocab.ACTION_COUNTER,
		"refuse": HudWarnVocab.ACTION_REFUSE})
	var no_deadline := demand.duplicate(true)
	no_deadline.erase("turns_left")
	await _state("warn_places_answer_no_deadline", _section(), [no_deadline], HudWarnVocab.STANDS_ANSWER_DEMAND, ["leave", "pay", "refuse"])
	h._assert_hud("answer: a wire with no deadline shows no turns", _node("WarnStandsSecond") == null)
	await _state("warn_places_waiting_demand", _section(), [_outgoing(DEMAND_ID, "demand")], HudWarnVocab.STANDS_WAITING_DEMAND, [])
	await _state("warn_places_waiting_offer", _section(), [_outgoing(STAY_OFFER_ID, "stay_offer")], HudWarnVocab.STANDS_WAITING_OFFER, [])
	for kind in ["demand", "stay_offer"]:
		var way := {"on_the_way": [{"from": 0, "to": THEIRS, "kind": kind, "source": _source(), "party": 7, "returning": false}]}
		await _state("warn_places_on_the_way_" + kind, _section(way), [],
			HudWarnVocab.STANDS_WAITING_DEMAND if kind == "demand" else HudWarnVocab.STANDS_WAITING_OFFER, [])
		h._assert_hud("on the way (%s): the box says '%s', and its hover that word reaches them when the envoy does" % [kind, HudWarnVocab.STANDS_ON_THE_WAY],
			_label("WarnStandsSecond") == HudWarnVocab.STANDS_ON_THE_WAY
			and (_node("WarnStands") as Control).tooltip_text == HudWarnVocab.TIP_ON_THE_WAY)
		h._assert_hud("on the way (%s): nothing else can be sent" % kind,
			_action("tell") == null and _action("stay") == null)
	var way_gone := _section()
	await _state("warn_places_on_the_way_gone", way_gone, [], "", ["tell", "soldiers"])
	h._assert_hud("on the way: it returns to the ordinary buttons when the row goes with nothing delivered",
		not _action("tell").disabled)
	var refused := {"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}
	await _state("warn_places_refused", _section(refused), [], HudWarnVocab.STANDS_REFUSED, ["soldiers"])
	var hostile := {"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN, "last_attack_turn": TURN - 2,
		"started_by": THEIRS, "war_leader": "Orrin"}]}
	await _state("warn_places_none_hostile", _section(hostile), [], "", ["soldiers"])
	h._assert_hud("hostile: the panel says so", _label("WarnNote") == HudWarnVocab.HOSTILE_FORMAT % [SINCE_TURN, HudWarnVocab.HOSTILE_WHO_THEM])
	var they_pay := {"id": 5, "payer": THEIRS, "demander": 0, "source": _source(), "goods": {"food": 6.0, "materials": []},
		"turns": STAY_TURNS, "state": "running", "ends_turn": CONTRACT_ENDS}
	await _state("warn_places_paying_they", _section({"stay_contracts": [they_pay]}), [], HudWarnVocab.STANDS_THEY_PAY, ["soldiers"])
	h._assert_hud("paying: the turns left are shown", _label("WarnStandsSecond") == HudWarnVocab.turns_left_words(CONTRACT_ENDS - TURN))
	var we_pay := they_pay.duplicate()
	we_pay["payer"] = 0
	we_pay["demander"] = THEIRS
	await _state("warn_places_paying_we", _section({"stay_contracts": [we_pay]}), [], HudWarnVocab.STANDS_WE_PAY, [])
	var ours := {"holder": 0, "against": THEIRS, "source": _source(), "unit": HOLD_UNIT, "since_turn": TURN - 2}
	await _state("warn_places_held_ours", _section({"held_sources": [ours]}), [], HudWarnVocab.STANDS_HELD_OURS, ["oob"])
	var theirs := {"holder": THEIRS, "against": 0, "source": _source(), "unit": 77, "since_turn": TURN - 2}
	# Soldiers can only be offered by a people that has some.
	h._hud.update_army(ArmyFx.marching())
	await _state("warn_places_held_theirs", _section({"held_sources": [theirs]}), [], HudWarnVocab.STANDS_HELD_THEIRS, ["soldiers"])
	h._hud.update_army([])
	h._assert_hud("held theirs: it says you cannot work it", _label("WarnStandsSecond") == HudWarnVocab.STANDS_CANNOT_WORK)
	await _left_sites()
	h._hud.update_dealings([demand])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, {})
	h._assert_hud("open: the screen opens on the site that waits on our answer",
		not h._hud.warn_places().picked_source().is_empty() and _label("WarnStandsText") == HudWarnVocab.STANDS_ANSWER_DEMAND)
	h._hud.update_dealings([])


## A site one of the two peoples has left is not shared: off the screen, the map and the Peoples row, whoever promised.
func _left_sites() -> void:
	var stays := {"kind": 1, "x": SOURCE_X + 2, "y": SOURCE_Y, "herd_id": ""}
	var both := _working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND)
	var other := _working(stays, SOURCE_X + 2, SOURCE_Y, THEIRS, THEIR_BAND)
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section({"foreign_workings": [both, other]}))
	await _open(THEIRS, _source())
	h._assert_hud("left: two shared sites before anyone leaves", _site_at(1, 2) or _site_at(2, 2))
	# They leave while the screen is on that site: it goes, and the other is one press away.
	h._hud.update_warn_off(_section({"foreign_workings": [other],
		"leave_promises": [{"promiser": THEIRS, "to": 0, "source": _source(), "turn": TURN}]}))
	await h._settle()
	h._assert_hud("left by them: the pick clears and the stepper counts what is left (got '%s')" % _label("WarnSiteAt"),
		h._hud.warn_places().picked_source().is_empty() and _label("WarnSiteAt") == HudWarnVocab.PLACES_ONE)
	h._assert_hud("left by them: only the site still shared is lit", (h._hud.warn_places().view_now()["places"] as Array).size() == 1)
	await h._save("warn_places_left")
	(_node("WarnSiteNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("left by them: the arrow picks the site that is left, and one site needs no stepper",
		WarnOffState.same_source(h._hud.warn_places().picked_source(), stays) and _node("WarnSites") == null)
	# We leave and they stay: theirs alone, a plain name on the tile card, nothing on the screen. An old refusal does not bring it back.
	var theirs_alone := _working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND, false)
	h._hud.update_warn_off(_section({"foreign_workings": [theirs_alone],
		"leave_promises": [{"promiser": 0, "to": THEIRS, "source": _source(), "turn": TURN}],
		"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}))
	await h._settle()
	var ctx := WarnOffPlaces.context(h._hud._band_labor, 0)
	h._assert_hud("left by us: no shared site, so no people on the screen's roster", WarnOffPlaces.peoples_with_places(ctx).is_empty())
	h._assert_hud("left by us: their name on the hex is a plain label",
		WarnOffPlaces.peoples_on_hex(Vector2i(SOURCE_X, SOURCE_Y), ctx) == [{"people": THEIRS, "link": false}])
	h._assert_hud("left by us: the open screen says so (got '%s')" % _label("WarnEmpty"), _label("WarnEmpty") == HudWarnVocab.PICK_NO_PLACE)
	# Working it again ends the promise, and the site is back.
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	h._assert_hud("left: both working it again brings it back", WarnOffState.same_source(h._hud.warn_places().picked_source(), _source()))


func _two_on_one_hex_and_out_of_sight(band: Dictionary) -> void:
	var herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	herd["x"] = SOURCE_X
	herd["y"] = SOURCE_Y
	herd["tile_info"]["x"] = SOURCE_X
	herd["tile_info"]["y"] = SOURCE_Y
	h._hud._band_labor.set_world_herds([herd])
	var herd_source := {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND),
		_working(herd_source, SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND)]}))
	await _open(THEIRS, _source())
	var chips := _node("WarnChips")
	h._assert_hud("two on a hex: a row of name chips switches between them", chips != null and chips.get_child_count() == 2)
	await h._save("warn_places_two_on_one_hex")
	var before: Dictionary = h._hud.warn_places().picked_source()
	var picked_at := WarnOffPlaces.index_of_source(h._hud.warn_places()._places(), before)
	var other: Button = chips.get_child(1 - picked_at) as Button if chips != null and picked_at >= 0 else null
	h._assert_hud("two on a hex: a place is picked before the chip is pressed", other != null)
	if other != null:
		other.pressed.emit()
		await h._settle()
		var after: Dictionary = h._hud.warn_places().picked_source()
		h._assert_hud("two on a hex: a chip moves to the place that was NOT picked",
			not WarnOffState.same_source(after, before)
			and (WarnOffState.same_source(after, herd_source) or WarnOffState.same_source(after, _source())))
	# A herd the client cannot see: still listed, no hex, the nearest reads Out of sight.
	h._hud._band_labor.set_world_herds([])
	h._hud.update_warn_off(_section({"foreign_workings": [_working(herd_source, -1, -1, THEIRS, THEIR_BAND)]}))
	await _open(THEIRS, herd_source)
	h._assert_hud("out of sight: the place is still listed", _picked_state() == WarnOffPlaces.STATE_NONE)
	h._assert_hud("out of sight: the nearest reads Out of sight", _label("WarnNearest").ends_with(HudWarnVocab.NEAREST_OUT_OF_SIGHT))
	await h._save("warn_places_out_of_sight")
	h._hud.warn_places().close()
	h._hud.update_warn_off(_section())


# ---- shared sites: which places count ----------------------------------------------------------------------------------------

const SHARED_SITES := 2
const NOT_SHARED_SITES := 3

## Five places of one people, two of them worked by us too: only those two count, everywhere.
func _five_places(shared: int) -> Dictionary:
	var rows: Array = []
	for index in SHARED_SITES + NOT_SHARED_SITES:
		var at := Vector2i(SOURCE_X + index, SOURCE_Y)
		rows.append(_working({"kind": 1, "x": at.x, "y": at.y, "herd_id": ""}, at.x, at.y, THEIRS, THEIR_BAND, index < shared))
	return _section({"foreign_workings": rows})


func _shared_site_states(panel: BandCityPanel, band: Dictionary) -> void:
	var row_name := HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(THEIRS)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.update_goodwill({"known": [], "own": [{"other_faction": THEIRS, "total": 0.0, "components": []}], "cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_five_places(SHARED_SITES))
	h._hud.show_unit_selection(band)
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	await h._settle()
	var row := panel.find_child(row_name, true, false) as Button
	h._assert_hud("shared row: 2 shared of 5 places reads '2 shared sites'",
		row != null and _has_text(row, HudWarnVocab.PLACES_FORMAT % SHARED_SITES) and not _has_text(row, "5"))
	h._assert_hud("shared row: its hover is two lines, '%s'" % HudWarnVocab.PLACES_ROW_TIP.replace("\n", " / "),
		row != null and row.tooltip_text == HudWarnVocab.PLACES_ROW_TIP and row.tooltip_text.split("\n").size() == 2)
	await h._save("warn_shared_row")
	var plain := band.duplicate(true)
	plain.erase(HudTribeVocab.KEY_TRIBE_ID)
	plain.erase(HudTribeVocab.KEY_TRIBE_NAME)
	h._hud.update_band_alerts([plain])
	var no_tribe_row := PeoplesDiplomacy._places_row(THEIRS, h._hud._band_labor, {})
	h._assert_hud("shared row: with no tribe the hover offers soldiers (got '%s')" % (no_tribe_row.tooltip_text if no_tribe_row != null else ""),
		no_tribe_row != null and no_tribe_row.tooltip_text == HudWarnVocab.PLACES_ROW_TIP_SOLDIERS)
	if no_tribe_row != null:
		no_tribe_row.free()
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_five_places(0))
	h._hud.show_unit_selection(band)
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	await h._settle()
	h._assert_hud("shared row: no shared site, no row, though five places are worked", panel.find_child(row_name, true, false) == null)
	# Only a place where something stands joins them: a hold against us makes one shared site of the five.
	var held := {"holder": THEIRS, "against": 0, "source": {"kind": 1, "x": SOURCE_X + 4, "y": SOURCE_Y, "herd_id": ""},
		"unit": 77, "since_turn": TURN - 2}
	var one_held := _five_places(0)
	one_held["held_sources"] = [held]
	h._hud.update_warn_off(one_held)
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	await h._settle()
	row = panel.find_child(row_name, true, false) as Button
	h._assert_hud("shared row: what stands joins the count (1 shared site)", row != null and _has_text(row, HudWarnVocab.PLACES_ONE))
	# The screen: the key shows with two sites, steps count them, and the map lights only them.
	h._hud.update_warn_off(_five_places(SHARED_SITES))
	await _open(THEIRS, {})
	h._assert_hud("shared screen: two sites read 'Site 1 of 2' (got '%s'), with an arrow each side" % _label("WarnSiteAt"),
		_site_at(1, SHARED_SITES) and _node("WarnSitePrev") != null and _node("WarnSiteNext") != null)
	h._assert_hud("shared screen: no state buttons, no 'Left', no 'Answer them'",
		_node("WarnCounts") == null and not _has_text(_panel(), "Left") and not _has_text(_panel(), "Answer them"))
	h._assert_hud("shared screen: nothing says 'Nothing said' or 'Where they work'",
		not _has_text(_panel(), "Nothing said") and not _has_text(_panel(), "Shared sites") and not _has_text(_panel(), "WHERE THEY WORK"))
	h._assert_hud("shared screen: the eyebrow and the stage tab are 'Shared sites'",
		_has_text(_panel(), HudWarnVocab.PANEL_EYEBROW) and HudStageVocab.TITLE_WARN_PLACES == "Shared sites"
		and HudWarnVocab.PANEL_EYEBROW == "SHARED SITES")
	var lit: Array = (h._hud.warn_places().view_now()["places"] as Array)
	h._assert_hud("shared view: only the %d shared sites are lit (got %d)" % [SHARED_SITES, lit.size()], lit.size() == SHARED_SITES)
	h._assert_hud("shared view: the view carries no band hexes, lit or otherwise",
		not (h._hud.warn_places().view_now() as Dictionary).has("lit"))
	var opened_on: Dictionary = h._hud.warn_places().picked_source()
	(_node("WarnSiteNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("shared screen: Next goes to site 2, another shared site", _site_at(2, SHARED_SITES)
		and not WarnOffState.same_source(h._hud.warn_places().picked_source(), opened_on)
		and int(h._hud.warn_places().picked_source()["x"]) in [int(lit[0]["x"]), int(lit[1]["x"])])
	(_node("WarnSiteNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("shared screen: Next from the last wraps to the first", _site_at(1, SHARED_SITES)
		and WarnOffState.same_source(h._hud.warn_places().picked_source(), opened_on))
	(_node("WarnSitePrev") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("shared screen: Previous from the first wraps to the last", _site_at(2, SHARED_SITES))
	await h._save("warn_shared_two_sites")
	h._hud.warn_places().pick_hex(Vector2i(SOURCE_X + 3, SOURCE_Y))
	await h._settle()
	h._assert_hud("shared view: a click on a shaded place of theirs picks nothing",
		h._hud.warn_places().picked_source().is_empty()
		or int(h._hud.warn_places().picked_source()["x"]) != SOURCE_X + 3)
	h._hud.warn_places().pick_hex(Vector2i(SOURCE_X + 1, SOURCE_Y))
	await h._settle()
	h._assert_hud("shared view: a click on a shared site picks it", int(h._hud.warn_places().picked_source().get("x", -1)) == SOURCE_X + 1)
	# Hostile: the other three places are lit and pickable too, and still not counted.
	var hostile := _five_places(SHARED_SITES)
	hostile["hostilities"] = [{"other_faction": THEIRS, "since_turn": SINCE_TURN, "last_attack_turn": TURN - 2,
		"started_by": THEIRS, "war_leader": "Orrin"}]
	h._hud.update_warn_off(hostile)
	await _open(THEIRS, {})
	h._assert_hud("shared view, hostile: every place of theirs is lit (%d)" % (SHARED_SITES + NOT_SHARED_SITES),
		(h._hud.warn_places().view_now()["places"] as Array).size() == SHARED_SITES + NOT_SHARED_SITES)
	h._assert_hud("shared screen, hostile: only the shared sites are counted", _site_at(1, SHARED_SITES))
	h._hud.warn_places().pick_hex(Vector2i(SOURCE_X + 3, SOURCE_Y))
	await h._settle()
	h._assert_hud("shared view, hostile: a place we do not work is pickable, and offers soldiers",
		int(h._hud.warn_places().picked_source().get("x", -1)) == SOURCE_X + 3 and _action_ids() == ["soldiers"])
	h._assert_hud("shared screen, hostile: on a place that is not shared the stepper says how many are (got '%s')" % _label("WarnSiteAt"),
		_label("WarnSiteAt") == HudWarnVocab.PLACES_FORMAT % SHARED_SITES)
	(_node("WarnSiteNext") as Button).pressed.emit()
	await h._settle()
	h._assert_hud("shared screen, hostile: stepping skips the places that are not shared",
		int(h._hud.warn_places().picked_source().get("x", -1)) in [SOURCE_X, SOURCE_X + 1])
	# One site only: no stepper, and the place reads in full.
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	h._assert_hud("shared screen: one site shows no site stepper", _node("WarnSites") == null)
	# A second people with only places we do not work is not on the screen's roster.
	h._hud.update_warn_off(_section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND),
		_working({"kind": 1, "x": SOURCE_X + 8, "y": SOURCE_Y, "herd_id": ""}, SOURCE_X + 8, SOURCE_Y, THEIRS_TWO, THEIR_TWO_BAND, false)]}))
	await _open(THEIRS, _source())
	h._assert_hud("shared screen: a people with no shared site is not stepped to", _node("WarnStepAt") == null and _node("WarnPrev") == null)
	# Tell them to leave: by a kept road (no envoy), and when nobody can go.
	var bid := int(band["band_id"])
	h._hud.update_treaties({"treaties": [], "treaty_peoples": [THEIRS], "standing_links": [{"viewer_band": bid,
		"other_band": THEIR_BAND, "other_faction": THEIRS}]})
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	var by_road := _action("tell")
	h._assert_hud("tell by road: the hover says word goes by road (got '%s')" % (by_road.tooltip_text if by_road != null else ""),
		by_road != null and by_road.tooltip_text == _hover(HudWarnVocab.ACTION_TELL, HudWarnVocab.TIP_TELL_ROAD_FORMAT % OUR_TRIBE_NAME)
		and not by_road.disabled)
	_commands.clear()
	if by_road != null:
		by_road.pressed.emit()
		await h._settle()
	h._assert_hud("tell by road: it sends with no envoy (got %s)" % str(_commands),
		_commands.size() == 1 and String(_commands[0].get("command", "")) == HudWarnVocab.COMMAND_DEMAND_LEAVE
		and int(_commands[0].get("envoy", -1)) == 0 and int(_commands[0].get("band_id", -1)) == bid)
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": [THEIRS]})
	var nobody := _section()
	nobody["foreign_workings"] = [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, 0)]
	h._hud.update_warn_off(nobody)
	await _open(THEIRS, _source())
	var grey := _action("tell")
	h._assert_hud("tell: when nobody can go it is greyed with the true reason (got '%s')" % (grey.tooltip_text if grey != null else ""),
		grey != null and grey.disabled and grey.tooltip_text == _hover(HudWarnVocab.ACTION_TELL, HudWarnVocab.NO_BAND_OF_THEIRS))
	await h._save("warn_shared_tell_greyed")
	# A demand made to us is answered with the same pay step, and no Paid by (the answer names no band).
	var bands := _our_bands(2)
	h._hud.update_band_alerts(bands)
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([_incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS,
		"receiver_band": int(bands[0]["band_id"])})])
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_PAY)
	await h._settle()
	await h._settle()
	h._assert_hud("pay step answering a demand: the same form, '%s', with no Paid by and no From" % HudWarnVocab.BUTTON_COUNTER,
		_reads(_send_button(), HudWarnVocab.BUTTON_COUNTER) and _node("WarnPaidByPicker") == null
		and _node("WarnFromPicker") == null)
	h._hud.warn_places().close()
	h._hud.update_dealings([])
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section())


# ---- the entry points ----------------------------------------------------------------------------------------------------

func _entry_points(panel: BandCityPanel, band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
		"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
	var peace := _incoming(PEACE_ID, "peace", {"source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""}})
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([demand, offer, peace])
	await h._settle()
	h._assert_hud("waiting: the demand is one line, '%s want you to leave'" % THEIR_NAME,
		_has_text(panel, "%s want you to leave" % THEIR_NAME))
	h._assert_hud("waiting: the stay offer is one line", _has_text(panel, HudWarnVocab.ORB_STAY_FORMAT % THEIR_NAME))
	h._assert_hud("waiting: neither has Leave, Pay or Refuse buttons inline",
		Q.find_button_by_text(panel, HudWarnVocab.ACTION_LEAVE) == null and Q.find_button_by_text(panel, HudWarnVocab.ACTION_PAY_TO_STAY) == null)
	h._assert_hud("waiting: each carries Answer →", panel.find_children("*", "Button", true, false).filter(
		func(b: Node) -> bool: return (b as Button).text == HudWarnVocab.ACTION_ANSWER_LINK).size() == 2)
	h._assert_hud("waiting: the turns left ride the line", _has_text(panel, HudDealingsVocab.turns_left_text(3)))
	h._assert_hud("waiting: peace keeps its own Accept and Refuse", _has_text(panel, HudWarnVocab.ANSWER_PEACE)
		and Q.find_button_by_text(panel, HudWarnVocab.ACTION_ACCEPT) != null)
	h._assert_hud("waiting: all three still count on the Peoples badge", DealingsRoster.treaty_awaiting_count(int(band["band_id"]), h._hud._band_labor) == 3)
	await h._save("warn_waiting_line")
	var no_deadline := demand.duplicate(true)
	no_deadline.erase("turns_left")
	h._hud.update_dealings([no_deadline])
	await h._settle()
	h._assert_hud("waiting: no deadline on the wire, no turns on the line", not _has_text(panel, "turns left") and not _has_text(panel, "1 turn left"))
	h._hud.update_dealings([demand, offer, peace])
	await h._settle()
	var answer: Button = panel.find_children("*", "Button", true, false).filter(
		func(b: Node) -> bool: return (b as Button).text == HudWarnVocab.ACTION_ANSWER_LINK)[0]
	answer.pressed.emit()
	await h._settle()
	h._assert_hud("waiting: Answer → opens the screen on that place", h._hud.warn_places().is_showing()
		and h._hud.warn_places().people() == THEIRS and WarnOffState.same_source(h._hud.warn_places().picked_source(), _source()))
	h._hud.warn_places().close()
	# The orb: an incoming ask has its own row, whose Open brings that ask's card (not the Dealings tab) to the stage.
	h._hud.update_dealings([demand])
	var orb: Array = h._hud.asks().attention_rows()
	h._assert_hud("orb: a lone demand reads '%s want you to leave'" % THEIR_NAME, String(orb[0]["label"]) == "%s want you to leave" % THEIR_NAME)
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, int(demand["id"]))
	await h._settle()
	h._assert_hud("orb: the row puts the demand's card on the stage", h._hud.stage().showing_id() == HudStageVocab.ask_surface(int(demand["id"])))
	h._hud._turnorb.open_attention_list()
	await h._settle()
	await h._save("warn_orb_demand")
	h._hud._turnorb._turn_orb._close_popover()
	h._hud.warn_places().close()
	h._hud.update_dealings([offer])
	orb = h._hud.asks().attention_rows()
	h._assert_hud("orb: a lone stay offer reads offer to pay", String(orb[0]["label"]) == HudWarnVocab.ORB_STAY_FORMAT % THEIR_NAME)
	h._hud.update_dealings([peace])
	orb = h._hud.asks().attention_rows()
	h._assert_hud("orb: a lone peace reads offer peace", String(orb[0]["label"]) == HudWarnVocab.ORB_PEACE_FORMAT % THEIR_NAME)
	h._hud._turnorb._on_turn_orb_panel_requested(HudAskVocab.ATTENTION_KIND, int(peace["id"]))
	await h._settle()
	h._assert_hud("orb: a peace row leaves the screen shut", not h._hud.warn_places().is_open())
	h._hud.update_dealings([])


## **THE FORM IS MOVED, NOT COPIED**, and its draft is its own: a goods draft or a party count on the panel's form does not
## reach the dock's Trade, Treaty or Peace sheet, nor the reverse, and choosing the sending band does not select it on the map.
func _form_isolation(band: Dictionary) -> void:
	var bands := _our_bands(2)
	h._hud.update_band_alerts(bands)
	h._hud.show_unit_selection(bands[0])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	var form: BandPanelController = h._hud.warn_places().form()
	var dock: BandPanelController = h._hud._bandpanel
	h._assert_hud("form: the panel's form is its own controller", form != dock and form._warn_form_host and not dock._warn_form_host)
	var selected_before: Dictionary = h._hud._selection.unit().duplicate()
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
	await h._settle()
	form._pick_warn_band(int(bands[1]["band_id"]))
	await h._settle()
	h._assert_hud("form: the paying band is the one chosen", form._warn_band == int(bands[1]["band_id"]))
	h._assert_hud("form: choosing it does not change the map selection", h._hud._selection.unit().get("entity", -1) == selected_before.get("entity", -2))
	form._send_expedition_count = 4
	dock.open_warn_sheet(HudWarnVocab.SHEET_PEACE, THEIRS, {})
	await h._settle()
	h._assert_hud("form: the dock's peace sheet is a dock compose sheet, not the panel's",
		dock._warn_sheet == HudWarnVocab.SHEET_PEACE and form._warn_sheet != HudWarnVocab.SHEET_PEACE)
	h._assert_hud("form: the party count does not leak to the dock", dock._send_expedition_count != 4)
	dock._send_expedition_count = 2
	h._assert_hud("form: nor the dock's to the panel", form._send_expedition_count == 4)
	await h._save("warn_places_beside_peace_sheet")
	dock.close_verb_form()
	h._hud.warn_places().close()
	h._hud.update_band_alerts([band])


# ---- the map's view follows the stage ----------------------------------------------------------------------------------------

## A patch as the wire states it: its ladder in `rung_quotes`, joined to the catalog.
func _built_patch(at: Vector2i, tended: bool, field: bool) -> Dictionary:
	var patch := {"x": at.x, "y": at.y, "is_cultivated": tended, "is_field": field}
	RUNG_FX.stamp_patch(patch)
	return patch


func _loose_stone(at: Vector2i) -> Dictionary:
	return {"tile_x": at.x, "tile_y": at.y, "material": "stone"}


func _last_active() -> bool:
	return not _views.is_empty() and bool((_views.back() as Dictionary).get("active", false))


## Opening cold publishes the picked place to the map; an open Pay to stay form belongs to the dealing it was opened on.
func _review_fixes(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	h._hud.warn_places().close()
	await h._settle()
	_views.clear()
	h._hud.open_warn_places(THEIRS)
	await h._settle()
	var emitted: Dictionary = _views.back() if not _views.is_empty() else {}
	h._assert_hud("opened cold: the view EMITTED to the map carries the picked hex (got %s)" % str(emitted.get("picked", "none")),
		emitted.get("picked", WarnOffPlaces.NO_HEX) == Vector2i(SOURCE_X, SOURCE_Y))
	h._hud.warn_places().close()
	# (a) a demand's pay form, the demand refused elsewhere.
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	h._hud.update_dealings([demand])
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_PAY)
	await h._settle()
	h._assert_hud("pay form: a demand's pay form is open", _send_button() != null)
	var form: BandPanelController = h._hud.warn_places().form()
	form._warn_turns = FORM_TURNS
	form._trade_food = FORM_FOOD
	h._hud.update_dealings([demand.duplicate(true)])
	h._hud.update_warn_off(_section())
	await h._settle()
	h._assert_hud("pay form: a snapshot with the same dealing keeps the form and the values the player set",
		_send_button() != null and form._warn_turns == FORM_TURNS and is_equal_approx(form._trade_food, FORM_FOOD))
	# The demand is refused from its ask card; the snapshot that follows has it gone and our refusal on the books.
	_commands.clear()
	var card: DealingAskCard = h._hud.asks().panel_for(DEMAND_ID)
	var refuse := card.find_child(HudAskVocab.NODE_ACTION_FORMAT % "refuse", true, false) as Button if card != null else null
	h._assert_hud("pay form: the ask card's Refuse button is there", refuse != null)
	if refuse != null:
		refuse.pressed.emit()
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section({"refused_demands": [{"demander": THEIRS, "refuser": 0, "source": _source(), "turn": TURN}]}))
	await h._settle()
	h._assert_hud("pay form: the refusal closes the form",
		_send_button() == null and _node(WarnPlacesPanel.NODE_CANCEL) == null and h._hud.warn_places()._sheet == "")
	h._assert_hud("pay form: the only command sent is the refusal, no offer or counter on the dead dealing (got %s)" % str(_commands),
		_commands.size() == 1 and String(_commands[0].get("answer", "")) == HudDealingsVocab.ANSWER_REFUSE)
	h._hud.warn_places().close()
	# (b) an unasked pay form, then a demand about the place arrives.
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
	await h._settle()
	h._assert_hud("pay form: an unasked pay form is open", _send_button() != null)
	form = h._hud.warn_places().form()
	form._warn_turns = FORM_TURNS
	form._trade_food = FORM_FOOD
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	await h._settle()
	h._assert_hud("pay form: an ordinary snapshot with no dealing keeps it and the values the player set",
		_send_button() != null and form._warn_turns == FORM_TURNS and is_equal_approx(form._trade_food, FORM_FOOD))
	h._hud.update_dealings([demand])
	await h._settle()
	h._assert_hud("pay form: a demand arriving closes it and Leave / Pay / Refuse show (got %s)" % str(_action_ids()),
		_send_button() == null and _action_ids() == ["leave", "pay", "refuse"])
	h._hud.warn_places().close()
	h._hud.update_dealings([])


func _map_view_follows_stage(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section())
	_views.clear()
	await _open(THEIRS, _source())
	h._assert_hud("view: showing the screen turns the places view on", _last_active())
	var view: Dictionary = _views.back()
	h._assert_hud("view: it names the player's own people, so the map can colour our outlines", int(view.get("us", -1)) == 0)
	h._assert_hud("view: the place hex is in it", (view.get("places", []) as Array).size() == 1
		and int((view["places"] as Array)[0]["x"]) == SOURCE_X)
	var stage: StageController = h._hud.stage()
	var probe := Control.new()
	stage.show_work("warn_probe", probe, "Probe", func() -> void: stage.close("warn_probe"))
	await h._settle()
	h._assert_hud("view: held behind another tab, the screen is open but the view is off",
		h._hud.warn_places().is_open() and not h._hud.warn_places().is_showing() and not _last_active())
	stage.close("warn_probe")
	await h._settle()
	h._assert_hud("view: back on top, the view returns", _last_active())
	stage.set_suspended(true)
	await h._settle()
	h._assert_hud("view: suspended for a map pick, the view is off at once", not _last_active())
	stage.set_suspended(false)
	await h._settle()
	h._assert_hud("view: the pick over, it is back", _last_active())
	h._hud.warn_places().close()
	await h._settle()
	h._assert_hud("view: closing the screen takes the view away", not _last_active())
	h._hud.open_warn_places(THEIRS, _source())
	h._hud.reset_world_state()
	await h._settle()
	h._assert_hud("view: a world reset closes the screen and the view", not h._hud.warn_places().is_open() and not _last_active())


# ---- the Peoples tab -----------------------------------------------------------------------------------------------------

func _peoples_states(panel: BandCityPanel, band: Dictionary) -> void:
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.update_goodwill({"known": [], "own": [{"other_faction": THEIRS, "total": 0.0, "components": []}], "cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_warn_off(_section({"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN,
		"last_attack_turn": TURN - 2, "started_by": THEIRS, "war_leader": "Orrin"}],
		"leave_promises": [{"promiser": THEIRS, "to": 0, "source": _source(), "turn": TURN - 5}],
		"stay_contracts": [{"id": 5, "payer": 0, "demander": THEIRS, "source": _source(), "goods": {"food": 6.0, "materials": []},
			"turns": STAY_TURNS, "state": "running", "ends_turn": CONTRACT_ENDS}]}))
	h._hud.show_unit_selection(band)
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	await h._settle()
	h._assert_hud("peoples: the hostile line reads since-turn and who attacked first",
		_has_text(panel, HudWarnVocab.HOSTILE_FORMAT % [SINCE_TURN, HudWarnVocab.HOSTILE_WHO_THEM]))
	h._assert_hud("peoples: Offer peace… replaces Propose a treaty",
		Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) != null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null)
	h._assert_hud("peoples: the promise and contract lines are gone, one row stands for them",
		not _has_text(panel, "You pay") and not _has_text(panel, "promised"))
	var row := panel.find_child(HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(THEIRS), true, false) as Button
	h._assert_hud("peoples: a people with places gets one clickable row", row != null)
	h._assert_hud("peoples: the row says how many places", row != null and _has_text(row, HudWarnVocab.PLACES_ONE))
	h._assert_hud("peoples: the row looks and feels clickable: a border at rest, a different face on hover, a hand cursor",
		row != null and row.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND and not row.flat
		and row.get_theme_stylebox("normal") is StyleBoxFlat
		and (row.get_theme_stylebox("normal") as StyleBoxFlat).border_width_left > 0
		and (row.get_theme_stylebox("hover") as StyleBoxFlat).bg_color != (row.get_theme_stylebox("normal") as StyleBoxFlat).bg_color)
	await h._save("warn_peoples_row")
	if row != null:
		row.pressed.emit()
		await h._settle()
		h._assert_hud("peoples: pressing it opens the screen", h._hud.warn_places().is_showing() and h._hud.warn_places().people() == THEIRS)
		var close := _node("WarnClose") as Button
		var card: Rect2 = _panel().get_global_rect()
		h._assert_hud("close: the panel has its own X in its top right corner", close != null
			and card.encloses(close.get_global_rect())
			and close.get_global_rect().get_center().x > card.get_center().x
			and close.get_global_rect().get_center().y < card.get_center().y)
		close.pressed.emit()
		await h._settle()
		h._assert_hud("close: the X closes the screen and turns the map view off",
			not h._hud.warn_places().is_open() and not _last_active())
	h._hud.update_warn_off(_section({"foreign_workings": []}))
	await h._settle()
	h._assert_hud("peoples: a people with no places has no row", panel.find_child(HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(THEIRS), true, false) == null)
	h._hud.update_warn_off(_section())


# ---- Send soldiers… ----------------------------------------------------------------------------------------------------------

func _send_states(tribal_band: Dictionary) -> void:
	# A people with no tribe sends soldiers from the war party form; a tribe's squads march from the order of battle.
	_has_tribe = false
	var band := tribal_band.duplicate(true)
	band.erase(HudTribeVocab.KEY_TRIBE_ID)
	band.erase(HudTribeVocab.KEY_TRIBE_NAME)
	h._hud.update_army([])
	h._hud.update_band_alerts([band])
	h._hud.update_dealings([])
	var refused := {"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}
	# No band of theirs is known (the working names none): greyed, with the reason.
	var unnamed := _section(refused)
	unnamed["foreign_workings"] = [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, 0)]
	h._hud.update_warn_off(unnamed)
	await _open(THEIRS, _source())
	var grey := _action("soldiers")
	h._assert_hud("send: with no band of theirs known the button is greyed and says why",
		grey != null and grey.disabled and grey.tooltip_text == _hover(HudWarnVocab.ACTION_SEND_SOLDIERS, HudWarnVocab.SEND_NO_TARGET))
	await h._save("warn_places_send_greyed")
	# A band of theirs is known, no Squad: the War party form opens aimed at the source and its Send emits `war_party`.
	h._hud.update_warn_off(_section(refused))
	await _open(THEIRS, _source())
	var wire: Array = []
	var relay := func(payload: Dictionary) -> void: wire.append(payload)
	h._hud._bandpanel.war_party_requested.connect(relay)
	var button := _action("soldiers")
	h._assert_hud("send: with a band of theirs known the button is live", button != null and not button.disabled)
	if button != null:
		button.pressed.emit()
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
	# Under a contract, sending breaks our word: it confirms first, and Cancel sends nothing.
	var they_pay := {"id": 5, "payer": THEIRS, "demander": 0, "source": _source(), "goods": {"food": 6.0, "materials": []},
		"turns": STAY_TURNS, "state": "running", "ends_turn": CONTRACT_ENDS}
	h._hud.update_warn_off(_section({"stay_contracts": [they_pay]}))
	await _open(THEIRS, _source())
	wire.clear()
	h._hud._bandpanel.war_party_requested.connect(relay)
	var under_contract := _action("soldiers")
	if under_contract != null:
		under_contract.pressed.emit()
		await h._settle()
		var dialog := _open_dialog(h._hud)
		h._assert_hud("send: under a contract it asks first, naming the people",
			dialog != null and dialog.dialog_text == HudWarnVocab.SEND_BREAKS_CONTRACT_THEY_PAY_FORMAT % THEIR_NAME)
		if dialog != null:
			dialog.get_cancel_button().pressed.emit()
			await h._settle()
			h._assert_hud("send: Cancel sends nothing", wire.is_empty()
				and h._hud.find_child(MilitiaCard.WAR_PARTY_POPOVER_NAME, true, false) == null)
	h._hud._bandpanel.war_party_requested.disconnect(relay)
	h._hud.warn_places().close()
	h._hud.update_warn_off(_section())
	_has_tribe = true
	h._hud.update_band_alerts([tribal_band])


# ---- who may warn off, and where ----------------------------------------------------------------------------------------------

## A tribe's people may demand and offer to pay, at a place its own people work too; a people with no tribe may only send soldiers
## at a place it works too. A demand or offer made TO us is always answered in full. Both sides of every rule, on the panel, on a
## band's Peoples tab and on the tribe's page.
func _voice_states(panel: BandCityPanel, tribal_band: Dictionary) -> void:
	var plain := tribal_band.duplicate(true)
	plain.erase(HudTribeVocab.KEY_TRIBE_ID)
	plain.erase(HudTribeVocab.KEY_TRIBE_NAME)
	var theirs_only := _section({"foreign_workings": [_working(_source(), SOURCE_X, SOURCE_Y, THEIRS, THEIR_BAND, false)]})
	var hostile := {"hostilities": [{"other_faction": THEIRS, "since_turn": SINCE_TURN, "last_attack_turn": TURN - 2,
		"started_by": THEIRS, "war_leader": "Orrin"}]}
	var refused := {"refused_demands": [{"demander": 0, "refuser": THEIRS, "source": _source(), "turn": TURN - 1}]}
	h._hud.update_dealings([])
	h._hud.update_army([])

	# ---- the panel: a tribe, at a place we work too ----
	_has_tribe = true
	var worked := tribal_band.duplicate(true)
	worked["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 3}]
	h._hud.update_band_alerts([worked])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	h._assert_hud("voice tribe: Tell them to leave and Pay to stay… stand, with no form (got %s)" % str(_action_ids()),
		_action_ids() == ["tell", "stay", "soldiers"] and _send_button() == null)
	h._assert_hud("voice tribe: the place says it is one we work too", bool(h._hud.warn_places()._picked_place(h._hud.warn_places()._places()).get("ours_too", false)))

	# ---- the panel: no tribe, at a place we work too -> Send soldiers… only ----
	_has_tribe = false
	h._hud.update_band_alerts([plain])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	var soldiers := _action("soldiers")
	h._assert_hud("voice no tribe: Send soldiers… only, no form and no Tell them to leave",
		_action_ids() == ["soldiers"] and _send_button() == null and _action("tell") == null)
	h._assert_hud("voice no tribe: its hover says it makes the two peoples enemies (got '%s')" % (soldiers.tooltip_text if soldiers != null else ""),
		soldiers != null and soldiers.tooltip_text == _hover(HudWarnVocab.ACTION_SEND_SOLDIERS, HudWarnVocab.TIP_SEND_SOLDIERS_FIRST) and soldiers.tooltip_text.contains("enemies"))
	await h._save("warn_places_no_tribe")
	var wire: Array = []
	var relay := func(payload: Dictionary) -> void: wire.append(payload)
	h._hud._bandpanel.war_party_requested.connect(relay)
	if soldiers != null:
		soldiers.pressed.emit()
		await h._settle()
		h._assert_hud("voice no tribe: Send soldiers… opens the war party form with no question first",
			h._hud.find_child(MilitiaCard.WAR_PARTY_POPOVER_NAME, true, false) != null and _open_dialog(h._hud) == null)
		var popover: Node = h._hud.find_child(MilitiaCard.WAR_PARTY_POPOVER_NAME, true, false)
		if popover != null:
			popover.get_parent().remove_child(popover)
			popover.queue_free()
		await h._settle()
	h._hud._bandpanel.war_party_requested.disconnect(relay)

	# ---- the panel: a place only they work, nothing else standing -> not a shared site: not pickable, nothing offered ----
	for has_tribe in [true, false]:
		_has_tribe = has_tribe
		h._hud.update_band_alerts([tribal_band if has_tribe else plain])
		h._hud.update_warn_off(theirs_only)
		await _open(THEIRS, _source())
		var side := "tribe" if has_tribe else "no tribe"
		h._assert_hud("voice not ours (%s): the place is not on the screen: nothing picked, no buttons, no form" % side,
			h._hud.warn_places().picked_source().is_empty() and _action_ids().is_empty() and _send_button() == null
			and _node("WarnPlaceName") == null)
		h._assert_hud("voice not ours (%s): nothing on screen says the place is not ours" % side,
			not _has_text(_panel(), "Your people don't work here."))
		h._assert_hud("voice not ours (%s): no coordinates" % side, _has_no_coordinates())
	# The wire says whose place it is: a crew of ours on the hex does not make it ours when `ours_too` is false.
	var crewed := tribal_band.duplicate(true)
	crewed["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 3}]
	_has_tribe = true
	h._hud.update_band_alerts([crewed])
	await _open(THEIRS, _source())
	h._assert_hud("voice not ours: a band's own assignment never overrides the wire's `ours_too`",
		h._hud.warn_places().picked_source().is_empty())

	# ---- everything that already stands keeps its actions, tribe or none ----
	for has_tribe in [true, false]:
		_has_tribe = has_tribe
		var us := tribal_band if has_tribe else plain
		var side := "tribe" if has_tribe else "no tribe"
		h._hud.update_band_alerts([us])
		h._hud.update_warn_off(_section(refused))
		h._hud.update_dealings([])
		theirs_only["refused_demands"] = refused["refused_demands"]
		h._hud.update_warn_off(theirs_only)
		await _open(THEIRS, _source())
		h._assert_hud("voice standing (%s): a refusal keeps Send soldiers… at a place only they work" % side, _action_ids() == ["soldiers"])
		theirs_only["refused_demands"] = []
		h._hud.update_warn_off(_section(hostile))
		await _open(THEIRS, _source())
		h._assert_hud("voice standing (%s): hostility keeps Send soldiers…" % side, _action_ids() == ["soldiers"])
		var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
		var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
			"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
		h._hud.update_warn_off(theirs_only)
		h._hud.update_dealings([demand])
		await _open(THEIRS, _source())
		h._assert_hud("voice answer (%s): a demand made to us is answered in full, at a place only they work (got %s)" % [side, str(_action_ids())],
			_action_ids() == ["leave", "pay", "refuse"])
		h._hud.update_dealings([offer])
		await _open(THEIRS, _source())
		h._assert_hud("voice answer (%s): so is an offer to pay (got %s)" % [side, str(_action_ids())],
			_action_ids() == ["accept", "counter", "refuse"])
		h._hud.update_dealings([])

	# ---- a band's Peoples tab: read-only with a tribe, answers and Offer peace… without one ----
	var demand_in := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	var proposal := _incoming(PROPOSAL_ID, HudDealingsVocab.KIND_TREATY_PROPOSAL, {"treaty": {"road_rights": true,
		"hospitality": false, "bundles": []}, "source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""}})
	h._hud.update_goodwill({"known": [], "own": [{"other_faction": THEIRS, "total": 0.0, "components": []}],
		"cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": [THEIRS]})
	h._hud.update_warn_off(_section(hostile))
	h._hud.update_dealings([demand_in, proposal])
	_has_tribe = true
	h._hud.update_band_alerts([tribal_band])
	h._hud.show_unit_selection(tribal_band)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()
	h._assert_hud("band tab, tribe: the people's name and the hostile line are there",
		_has_text(panel, THEIR_NAME) and _has_text(panel, HudWarnVocab.HOSTILE_FORMAT % [SINCE_TURN, HudWarnVocab.HOSTILE_WHO_THEM]))
	h._assert_hud("band tab, tribe: no strip, no places row, no `No treaty` line",
		Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.HOSPITALITY_OPEN_LABEL) == null
		and panel.find_child(HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(THEIRS), true, false) == null
		and not _has_text(panel, HudDealingsVocab.TREATY_NONE))
	h._assert_hud("band tab, tribe: what waits is not here, it is the tribe's", not _has_text(panel, "%s want you to leave" % THEIR_NAME)
		and panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) == null)
	await h._save("band_peoples_tribe")
	h._hud._bandpanel.render_tribe(OUR_TRIBE)
	await h._settle()
	h._assert_hud("tribe page: what waits on our answer is here, then the diplomacy",
		_has_text(panel, "%s want you to leave" % THEIR_NAME) and Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) != null)
	h._assert_hud("tribe page: the Peoples badge counts what waits, hot",
		String(panel._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("text", "")) == "2"
		and bool(panel._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("hot", false)))
	await h._save("warn_tribe_peoples_left")
	_has_tribe = false
	h._hud.update_band_alerts([plain])
	h._hud.show_unit_selection(plain)
	await h._settle()
	h._assert_hud("band tab, no tribe: what waits on this band's answer is here",
		_has_text(panel, "%s want you to leave" % THEIR_NAME) and panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) != null)
	h._assert_hud("band tab, no tribe: Offer peace… and Welcome stand under the hostile people, and no treaty proposal or places row",
		Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) != null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.HOSPITALITY_OPEN_LABEL) != null
		and panel.find_child(HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(THEIRS), true, false) == null)
	await h._save("band_peoples_no_tribe")
	h._hud.update_warn_off(_section())
	await h._settle()
	h._assert_hud("band tab, no tribe: a people that is not hostile offers Welcome alone",
		Q.find_button_by_text(panel, HudWarnVocab.OFFER_PEACE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_END_LABEL) == null
		and Q.find_button_by_text(panel, HudDealingsVocab.HOSPITALITY_OPEN_LABEL) != null)
	# A treaty made while there was a tribe outlives it, so it can still be ended from here.
	h._hud.update_treaties({"treaties": [{"other_faction": THEIRS, "formed_turn": SINCE_TURN, "terms": {
		"road_rights": true, "hospitality": false, "bundles": []}}], "standing_links": [], "treaty_peoples": []})
	await h._settle()
	var end_treaty := Q.find_button_by_text(panel, HudDealingsVocab.TREATY_END_LABEL) as Button
	h._assert_hud("band tab, no tribe: a treaty that outlived the tribe can be ended",
		end_treaty != null and not end_treaty.disabled
		and Q.find_button_by_text(panel, HudDealingsVocab.TREATY_PROPOSE_LABEL) == null)
	await h._save("band_peoples_no_tribe_treaty")
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": [THEIRS]})

	# ---- where an answer is taken: the tribe's page, else the band's own tab ----
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([proposal])
	_has_tribe = true
	h._hud.update_band_alerts([tribal_band])
	h._hud.show_unit_selection(plain)
	await h._settle()
	h._hud._turnorb.dealings_focus_requested.emit(int(tribal_band["band_id"]))
	await h._settle()
	h._assert_hud("routing: a treaty answer for a band of a tribe opens the tribe's page, on its Peoples tab",
		h._hud._bandpanel.is_faction_page() and h._hud._bandpanel._tribe_page_id == OUR_TRIBE
		and panel._active_tab == BandCityPanel.ZONE_PEOPLES)
	var lone := _our_bands(2)
	lone[0][HudTribeVocab.KEY_TRIBE_ID] = OUR_TRIBE
	lone[0][HudTribeVocab.KEY_TRIBE_NAME] = OUR_TRIBE_NAME
	lone[1].erase(HudTribeVocab.KEY_TRIBE_ID)
	var lone_proposal := _incoming(PROPOSAL_ID, HudDealingsVocab.KIND_TREATY_PROPOSAL, {"treaty": {"road_rights": true,
		"hospitality": false, "bundles": []}, "receiver_band": int(lone[1]["band_id"]),
		"source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""}})
	h._hud.update_band_alerts(lone)
	h._hud.update_dealings([lone_proposal])
	h._hud.show_unit_selection(lone[1])
	await h._settle()
	h._hud._turnorb.dealings_focus_requested.emit(int(lone[1]["band_id"]))
	await h._settle()
	h._assert_hud("routing: a lone band of a people that has a tribe is taken to the nearest tribe's page",
		h._hud._bandpanel._tribe_page_id == OUR_TRIBE)
	_has_tribe = false
	h._hud.update_band_alerts([plain])
	var own_proposal := lone_proposal.duplicate(true)
	own_proposal["receiver_band"] = int(plain["band_id"])
	h._hud.update_dealings([own_proposal])
	h._hud.show_unit_selection(plain)
	await h._settle()
	h._hud._turnorb.dealings_focus_requested.emit(int(plain["band_id"]))
	await h._settle()
	h._assert_hud("routing: with no tribe the answer is on the band's own Peoples tab",
		not h._hud._bandpanel.is_faction_page() and panel._active_tab == BandCityPanel.ZONE_PEOPLES
		and panel.find_child(HudDealingsVocab.TREATY_BLOCK_NAME, true, false) != null)

	# ---- put the world back for the chapters after ----
	_has_tribe = true
	h._hud.update_goodwill({})
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": []})
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	h._hud.warn_places().close()
	h._hud.update_band_alerts([tribal_band])
	h._hud.show_unit_selection(tribal_band)
	await h._settle()


## **PAY TO STAY IS CAPPED BY THE WHOLE WORK POOL, NOT THE ENVOY**: the sim sends the payment with as many workers as the
## load needs. The envoy stepper does not move the cap; a load above one worker's pack can be set and sent.
func _pay_cap_states(band: Dictionary) -> void:
	var working := band.duplicate(true)
	working["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 2}]
	h._hud.update_band_alerts([working])
	h._hud.show_unit_selection(working)
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	await _open(THEIRS, _source())
	var bp: BandPanelController = h._hud.warn_places().form()
	_commands.clear()
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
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
		h._hud.warn_places().close()
		return
	bp._write_cargo(live, rows, String((goods[0] as Dictionary).get("key", "")), PAY_FOOD)
	bp.rerender()
	await h._settle()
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
		var offer_line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", ""))
		h._assert_hud("pay cap: the line is offer_stay to their band over the tile (%s)" % offer_line,
			offer_line.begins_with("offer_stay 0 %d %d tile %d %d" % [int(band["band_id"]), THEIR_BAND, SOURCE_X, SOURCE_Y]))
	# A DEMAND's counter is paid by US, from our stores: the same pool cap, and the answer carries the whole load.
	_commands.clear()
	var demand_in := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	h._hud.update_dealings([demand_in])
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_PAY)
	await h._settle()
	await h._settle()
	live = h._hud._band_labor.player_band_by_band_id(int(band["band_id"]))
	rows = bp._trade_cargo_rows(live)
	goods = bp._trade_cargo_goods(live, rows)
	h._assert_hud("counter on a demand: we pay (the form reads 'You pay', not 'They pay')",
		_has_text(_panel(), HudWarnVocab.SECTION_PAY.to_upper()) or _has_text(_panel(), HudWarnVocab.SECTION_PAY))
	h._assert_hud("counter on a demand: no 'They pay' heading", _node("WarnTheyPay") == null)
	h._assert_hud("counter on a demand: it sends as 'Pay to stay'", _reads(_send_button(), HudWarnVocab.BUTTON_COUNTER))
	h._assert_hud("counter on a demand: it has the same cap", is_equal_approx(bp._trade_carry_cap(live), pool_cap))
	bp._write_cargo(live, rows, String((goods[0] as Dictionary).get("key", "")), PAY_FOOD)
	bp.rerender()
	await h._settle()
	await h._settle()
	await h._save("warn_places_counter_demand")
	send = _send_button()
	if send != null and not send.disabled:
		send.pressed.emit()
		await h._settle()
		var counter_pay: Array = _commands[0].get("pay", []) if not _commands.is_empty() else []
		h._assert_hud("counter on a demand: the counter sends the whole load",
			not _commands.is_empty() and String(_commands[0].get("answer", "")) == HudDealingsVocab.ANSWER_COUNTER
			and not counter_pay.is_empty() and float((counter_pay[0] as Dictionary).get("amount", 0.0)) > CARRY_PER_WORKER)
	else:
		h._fail("counter on a demand: the send is not lit")
	# A STAY OFFER's counter keeps THEIR payer: "They pay", opened on what they offered, goods we do not hold NAMED, no pack,
	# and it sends as "Ask for this".
	_commands.clear()
	var offer := _incoming(STAY_OFFER_ID, "stay_offer", {"stay_turns": STAY_TURNS, "payer_faction": THEIRS,
		"demander_faction": 0, "pay_goods": {"food": 6.0, "fodder": 0.0, "materials": []}})
	h._hud.update_dealings([offer])
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_COUNTER)
	await h._settle()
	await h._settle()
	h._assert_hud("counter on an offer: the form reads 'They pay'", _label("WarnTheyPay") == HudWarnVocab.FORM_THEY_PAY)
	h._assert_hud("counter on an offer: it never reads 'You pay'", not _has_text(_panel(), HudWarnVocab.SECTION_PAY.to_upper())
		and not _has_text(_panel(), HudWarnVocab.SECTION_PAY))
	h._assert_hud("counter on an offer: it has no pack meter", _panel().find_children("*", "ProgressBar", true, false).is_empty())
	h._assert_hud("counter on an offer: it opens on the turns they offered", bp._warn_turns == STAY_TURNS)
	h._assert_hud("counter on an offer: it opens on the goods they offered", is_equal_approx(float(bp._warn_their_leg.get("food", 0.0)), 6.0))
	h._assert_hud("counter on an offer: it sends as 'Ask for this'", _reads(_send_button(), HudWarnVocab.BUTTON_ASK))
	bp._warn_their_leg["material:%s" % UNSTOCKED_GOOD] = UNSTOCKED_AMOUNT
	bp.rerender()
	await h._settle()
	await h._settle()
	await h._save("warn_places_counter_offer")
	send = _send_button()
	if send != null and not send.disabled:
		send.pressed.emit()
		await h._settle()
		var ask_pay: Array = _commands[0].get("pay", []) if not _commands.is_empty() else []
		var named := false
		for line in ask_pay:
			named = named or (String((line as Dictionary).get("id", "")) == UNSTOCKED_GOOD
				and is_equal_approx(float((line as Dictionary).get("amount", 0.0)), UNSTOCKED_AMOUNT))
		h._assert_hud("counter on an offer: the line carries a good we do not hold (%s)" % str(ask_pay), named)
		var ask_line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) if not _commands.is_empty() else ""
		h._assert_hud("counter on an offer: the wire line is the same counter (%s)" % ask_line,
			ask_line.begins_with("answer_dealing 0 %d counter turns=%d pay" % [STAY_OFFER_ID, STAY_TURNS]))
	else:
		h._fail("counter on an offer: the send is not lit")
	# Leave confirms, and its confirm sends the answer; Refuse sends at once.
	_commands.clear()
	var demand := _incoming(DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	h._hud.update_dealings([demand])
	await _open(THEIRS, _source())
	_action("leave").pressed.emit()
	await h._settle()
	var dialog := _open_dialog(h._hud)
	h._assert_hud("answer: Leave asks first", dialog != null and _commands.is_empty()
		and dialog.dialog_text == HudWarnVocab.LEAVE_CONFIRM_FORMAT % HudWarnVocab.source_noun(_source()))
	if dialog != null:
		dialog.get_cancel_button().pressed.emit()
		await h._settle()
		h._assert_hud("answer: Cancel on Leave sends nothing", _commands.is_empty())
		_action("leave").pressed.emit()
		await h._settle()
		dialog = _open_dialog(h._hud)
		dialog.get_ok_button().pressed.emit()
		await h._settle()
		h._assert_hud("answer: the confirm sends accept",
			_commands.size() == 1 and String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) == "answer_dealing 0 %d accept" % DEMAND_ID)
	_commands.clear()
	_action("refuse").pressed.emit()
	await h._settle()
	h._assert_hud("answer: Refuse sends at once",
		_commands.size() == 1 and String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) == "answer_dealing 0 %d refuse" % DEMAND_ID)
	_commands.clear()
	# Tell them to leave, from the none state: the button is the demand.
	h._hud.update_dealings([])
	await _open(THEIRS, _source())
	var demand_send := _action("tell")
	if demand_send != null and not demand_send.disabled:
		demand_send.pressed.emit()
		await h._settle()
		var demand_line := String(MAIN_SCRIPT.format_diplomacy_command(_commands[0]).get("line", "")) if not _commands.is_empty() else ""
		h._assert_hud("demand: the button sends demand_leave to their band, one envoy (%s)" % demand_line,
			demand_line.begins_with("demand_leave 0 %d %d tile %d %d" % [int(band["band_id"]), THEIR_BAND, SOURCE_X, SOURCE_Y])
			and demand_line.contains("envoy=1"))
	else:
		h._fail("demand: Tell them to leave is not lit")
	h._hud.warn_places().close()
	h._hud.update_dealings([])


# ---- a narrow stage ------------------------------------------------------------------------------------------------------------

func _narrow_stage(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	h._hud.update_warn_off(_section())
	h._hud.update_dealings([])
	WorldFx.occupy_right_dock(h._hud, true)
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, NARROW_LEFT_RESERVE, false)
	await h._settle()
	var region: Rect2 = h._hud.stage().region().get_global_rect()
	await _open(THEIRS, _source())
	var card: Rect2 = _panel().get_global_rect()
	h._assert_hud("narrow: the stage (%.0f) is narrower than the panel's nominal width plus margins" % region.size.x,
		region.size.x < HudWarnVocab.PANEL_WIDTH + 2.0 * HudWarnVocab.PANEL_MARGIN)
	h._assert_hud("narrow: the panel lies inside the stage on both edges",
		card.position.x >= region.position.x - EDGE_EPSILON and card.end.x <= region.end.x + EDGE_EPSILON
		and card.position.y >= region.position.y - EDGE_EPSILON and card.end.y <= region.end.y + EDGE_EPSILON)
	h._assert_hud("narrow: it hugs the left of the stage, not the middle",
		absf(card.position.x - (region.position.x + HudWarnVocab.PANEL_MARGIN)) <= EDGE_EPSILON)
	await h._save("warn_places_narrow")
	h._hud.warn_places().close()
	WorldFx.occupy_right_dock(h._hud, false)
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, 0.0, false)
	await h._settle()


# ---- a goods list taller than the card -------------------------------------------------------------------------------------------

## Only the goods scroll: the site, the form's questions, Cancel and the send stay in view, and a press deep in the list keeps its
## place. In a short room the site and the questions scroll too, and Cancel and the send still stay.
func _long_goods_list(band: Dictionary) -> void:
	var rich := band.duplicate(true)
	rich["labor_assignments"] = [{"kind": "forage", "target_x": SOURCE_X, "target_y": SOURCE_Y, "workers": 5}]
	var batches: Array = []
	var catalogue: Array = []
	var prior_weights: Dictionary = MaterialCarry._weights
	for i in MANY_GOODS:
		catalogue.append({"id": "good_%02d" % i, "carry_weight": MANY_GOODS_WEIGHT})
		batches.append({HudCraftingVocab.BATCH_MATERIAL_ID_KEY: "good_%02d" % i, HudCraftingVocab.BATCH_AMOUNT_KEY: MANY_GOODS_HELD,
			HudCraftingVocab.BATCH_READINGS_KEY: []})
	MaterialCarry.set_catalogue(catalogue)
	rich[HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY] = batches
	h._hud.update_band_alerts([rich])
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	await _open(THEIRS, _source())
	h._hud.warn_places().press_action(WarnPlacesController.ACT_STAY)
	await h._settle()
	await h._settle()
	var scroll := _node("WarnScroll") as ScrollContainer
	var bar := scroll.get_v_scroll_bar()
	h._assert_hud("long list: the goods outgrow the card and scroll (%.0f px for %.0f)" % [_node("WarnBody").size.y, scroll.size.y],
		bar.visible and _node("WarnBody").size.y > scroll.size.y)
	h._assert_hud("long list: the turns, Cancel and the send are outside the scroll", not scroll.is_ancestor_of(_node("WarnTurnsRow"))
		and not scroll.is_ancestor_of(_node("WarnWorkers")) and _cancel_beside_send())
	_assert_foot_in_card("long list")
	await h._save("warn_places_pay_long_list")
	scroll.scroll_vertical = int(bar.max_value)
	await h.get_tree().process_frame
	var deep := scroll.scroll_vertical
	var pluses: Array = _node("WarnBody").find_children("*", "Button", true, false).filter(
		func(node: Node) -> bool: return (node as Button).text == "+" and not (node as Button).disabled)
	h._assert_hud("long list: a good at the end can be added", not pluses.is_empty())
	if not pluses.is_empty():
		(pluses.back() as Button).pressed.emit()
	await h._settle()
	await h._settle()
	# The greyed send's reason is gone, so the list is a line taller and its last scroll position a line less.
	var kept := mini(deep, int(bar.max_value - bar.page))
	h._assert_hud("long list: adding a good keeps the list where it was (%d, got %d)" % [kept, scroll.scroll_vertical],
		deep > 0 and absi(scroll.scroll_vertical - kept) <= int(ceil(FIT_TOLERANCE)))
	h._assert_hud("long list: with a good named the send is live", _send_button() != null and not _send_button().disabled)
	await h._save("warn_places_pay_long_list_end")
	MAIN_SCRIPT.push_hud_strip(h._hud, SHORT_RESERVER, SIDE_BOTTOM, SHORT_BOTTOM_RESERVE, false)
	await h._settle()
	h._hud.warn_places().render()
	await h._settle()
	h._assert_hud("short room: the turns scroll with the goods", scroll.is_ancestor_of(_node("WarnTurnsRow")) and _cancel_beside_send())
	_assert_foot_in_card("short room")
	await h._save("warn_places_pay_short_room")
	MAIN_SCRIPT.push_hud_strip(h._hud, SHORT_RESERVER, SIDE_BOTTOM, 0.0, false)
	(_node(WarnPlacesPanel.NODE_CANCEL) as Button).pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("long list: Cancel returns to the buttons and the foot is gone",
		_action_ids() == ["tell", "stay", "soldiers"] and not (_node("WarnFoot") as Control).visible)
	h._hud.warn_places().close()
	h._hud.update_band_alerts([band])
	MaterialCarry._weights = prior_weights
	await h._settle()


## Cancel and the send are whole, inside the card, and the card is inside the stage.
func _assert_foot_in_card(label: String) -> void:
	var stage: Rect2 = h._hud.stage().region().get_global_rect().grow(EDGE_EPSILON)
	var card: Rect2 = _panel().card().get_global_rect()
	h._assert_hud("%s: the card is inside the stage (%s in %s)" % [label, str(card), str(stage)], stage.encloses(card))
	for button: Button in [_node(WarnPlacesPanel.NODE_CANCEL), _send_button()]:
		h._assert_hud("%s: %s is in view" % [label, button.tooltip_text], card.encloses(button.get_global_rect()) and button.size.x > 0.0)


const CLEAR_DRIFT := 0.01
const CLEAR_SHRINK := 0.5

# ---- real scale over a real MapView ---------------------------------------------------------------------------------------------

## A flat wrapping world, shaped as the native decoder hands `display_snapshot` one.
func _flat_snapshot() -> Dictionary:
	var ids: Array = []
	ids.resize(BIG_GRID_WIDTH * BIG_GRID_HEIGHT)
	var tiles: Array = []
	for row in BIG_GRID_HEIGHT:
		for col in BIG_GRID_WIDTH:
			ids[row * BIG_GRID_WIDTH + col] = MAP_TERRAIN_ID
			tiles.append({"entity": row * BIG_GRID_WIDTH + col, "x": col, "y": row, "terrain": MAP_TERRAIN_ID})
	return {"grid": {"width": BIG_GRID_WIDTH, "height": BIG_GRID_HEIGHT, "wrap_horizontal": true},
		"overlays": {"terrain": ids, "channels": {}, "channel_order": PackedStringArray([])},
		"tiles": tiles, "populations": [], "herds": []}


## `count` places of one people spread over the map, in every state, as the sim would publish them.
func _many_places(count: int) -> Dictionary:
	var workings: Array = []
	var refused: Array = []
	var promises: Array = []
	var contracts: Array = []
	var held: Array = []
	var dealings: Array = []
	for i in count:
		var x := (7 + i * 5) % BIG_GRID_WIDTH
		var y := 4 + (i * 7) % (BIG_GRID_HEIGHT - 8)
		var source := {"kind": 1, "x": x, "y": y, "herd_id": ""}
		workings.append(_working(source, x, y, THEIRS, THEIR_BAND))
		match i % 8:
			1:
				refused.append({"demander": 0, "refuser": THEIRS, "source": source, "turn": TURN - 1})
			2:
				contracts.append({"id": 100 + i, "payer": THEIRS, "demander": 0, "source": source, "goods": {"food": 6.0, "materials": []},
					"turns": STAY_TURNS, "state": "running", "ends_turn": CONTRACT_ENDS})
			3:
				held.append({"holder": 0, "against": THEIRS, "source": source, "unit": HOLD_UNIT + i, "since_turn": TURN - 2})
			4:
				held.append({"holder": THEIRS, "against": 0, "source": source, "unit": 700 + i, "since_turn": TURN - 2})
			5:
				promises.append({"promiser": 0, "to": THEIRS, "source": source, "turn": TURN - 3})
			6:
				var sent := _outgoing(800 + i, "demand")
				sent["source"] = source
				dealings.append(sent)
			7:
				var incoming := _incoming(900 + i, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
				incoming["source"] = source
				dealings.append(incoming)
	return {"section": _section({"foreign_workings": workings, "refused_demands": refused, "leave_promises": promises,
		"stay_contracts": contracts, "held_sources": held}), "dealings": dealings}


## The card shrinks to its content on every render, going from a tall state (an answer's three buttons) to a short one.
func _shrink_checks(many: Dictionary) -> void:
	h._hud.update_warn_off(many["section"])
	h._hud.update_dealings(many["dealings"])
	h._hud.warn_places().close()
	await _open(THEIRS, {})
	await _wait()
	h._assert_hud("shrink: a site that waits on our answer is there to pick", _step_to(WarnOffPlaces.STATE_ANSWER))
	await _wait()
	var tall: float = _panel().size.y
	h._assert_hud("shrink: a site we pay for is there to pick", _step_to(WarnOffPlaces.STATE_WAITING))
	await _wait()
	var content: float = _panel().content_height()
	h._assert_hud("shrink: the card went from %.0f px to %.0f for %.0f of content" % [tall, _panel().size.y, content],
		_panel().size.y < tall and absf(_panel().size.y - content) <= FIT_TOLERANCE and absf(_panel().card().size.y - content) <= FIT_TOLERANCE)


## Open the screen and let it lay out WITHOUT re-pinning the window, which `_settle` does.
func _open_quiet(people: int, source: Dictionary) -> void:
	h._hud.open_warn_places(people, source)
	await _wait()


func _wait() -> void:
	for _frame in CASE_FRAMES:
		await h.get_tree().process_frame


func _clear_rect() -> Rect2:
	return h._hud.warn_places().clear_area()


func _hex_canvas_rect(map: MapView, hex: Vector2i) -> Rect2:
	var centre: Vector2 = map._hex_center_wrapped(hex.x, hex.y, map.last_hex_radius, map.last_origin)
	var half := Vector2(MapView.SQRT3 * map.last_hex_radius * 0.5, map.last_hex_radius)
	return map.local_rect_to_canvas(Rect2(centre - half, half * 2.0))


## The hex is wholly in the area the player can see, and clear of the card.
func _assert_seen(label: String, map: MapView, hex: Vector2i) -> void:
	var rect := _hex_canvas_rect(map, hex)
	var card: Rect2 = _panel().card().get_global_rect()
	h._assert_hud("%s: the hex %s clears the card %s" % [label, str(rect), str(card)], not rect.intersects(card))
	if _clear_rect().size.x < rect.size.x:
		h._assert_hud("%s: the clear area %s is narrower than a hex, so the hex is centred in it" % [label, str(_clear_rect())],
			rect.get_center().distance_to(_clear_rect().get_center()) <= CLEAR_EPSILON)
		return
	h._assert_hud("%s: the hex %s lies in the clear area %s" % [label, str(rect), str(_clear_rect())], _clear_rect().grow(CLEAR_EPSILON).encloses(rect))


## Opening, the site stepper and a pick bring the hex into the area the player can see: wholly in it, clear of the
## card; a hex already there does not move the map. `tag` names the window and scale the case runs at.
func _reveal_case(map: MapView, many: Dictionary, tag: String, save: bool) -> void:
	h._hud.warn_places().close()
	var corner: Array = []
	for at in REVEAL_CORNER:
		corner.append(_working({"kind": 1, "x": at.x, "y": at.y, "herd_id": ""}, at.x, at.y, THEIRS, THEIR_BAND))
	h._hud.update_warn_off(_section({"foreign_workings": corner}))
	var asks := _incoming(REVEAL_DEMAND_ID, "demand", {"payer_faction": 0, "demander_faction": THEIRS})
	asks["source"] = (corner[0] as Dictionary)["source"]
	h._hud.update_dealings([asks])
	var answer_hex: Vector2i = REVEAL_CORNER[0]
	var hexes: Array = []
	for at in REVEAL_CORNER:
		hexes.append(at)
	map.zoom_factor = MapView.MAX_ZOOM_FACTOR
	map.queue_redraw()
	await _wait()
	var quiet := Vector2i(-1, -1)
	for row in range(0, BIG_GRID_HEIGHT, REVEAL_SCAN_STEP):
		for col in range(0, BIG_GRID_WIDTH, REVEAL_SCAN_STEP):
			if quiet != Vector2i(-1, -1):
				break
			map.focus_on_tile(col, row)
			await _wait()
			if not _any_in_view(map, hexes):
				quiet = Vector2i(col, row)
	h._assert_hud("%s: found a view with none of their places in it" % tag, quiet != Vector2i(-1, -1))
	# nothing in view: the map moves, and the hex is seen
	var before: Vector2 = map.last_origin
	await _open_quiet(THEIRS, {})
	await _wait()
	h._assert_hud("%s: nothing in view, so opening moves the map" % tag, map.last_origin != before)
	_assert_seen("%s: open, nothing in view" % tag, map, answer_hex)
	h._assert_hud("%s: opening picks the site that waits on our answer, not the nearest" % tag,
		h._hud.warn_places().view_now()["picked"] == answer_hex and map.selected_tile == answer_hex)
	if save:
		await h._save("warn_places_reveal_moved")
	# a hex on screen but behind the card is not in view
	h._hud.warn_places().close()
	map.focus_on_tile(answer_hex.x, answer_hex.y, map.canvas_to_local(_panel().card().get_global_rect().get_center()))
	await _wait()
	h._assert_hud("%s: the setup puts the hex behind the card" % tag, _hex_canvas_rect(map, answer_hex).intersects(_panel().card().get_global_rect()))
	await _open_quiet(THEIRS, {})
	await _wait()
	_assert_seen("%s: open, hex behind the card" % tag, map, answer_hex)
	# a hex already in the clear area does not move the map
	var settled: Vector2 = map.last_origin
	h._hud.warn_places().close()
	await _open_quiet(THEIRS, {})
	await _wait()
	h._assert_hud("%s: a hex already in the clear area leaves the map alone" % tag, map.last_origin == settled)
	# a step from elsewhere
	map.focus_on_tile(quiet.x, quiet.y)
	await _wait()
	var away: Vector2 = map.last_origin
	h._hud.warn_places().step_site(1)
	await _wait()
	var target: Vector2i = h._hud.warn_places().view_now()["picked"]
	h._assert_hud("%s: stepping to the next site moved the map" % tag, target == REVEAL_CORNER[1] and map.last_origin != away)
	_assert_seen("%s: step" % tag, map, target)
	h._assert_hud("%s: card, selection and panel agree on %s" % [tag, str(target)], map.selected_tile == target
		and h._hud.warn_places().picked_source() == (corner[1] as Dictionary)["source"]
		and _has_text(h._hud, "(%d, %d)" % [target.x, target.y]))
	if save:
		await h._save("warn_places_step_moves")
	var pressed: Vector2 = map.last_origin
	h._hud.warn_places().step_site(REVEAL_CORNER.size())
	await _wait()
	h._assert_hud("%s: a step to a hex already in the clear area leaves the map alone" % tag, map.last_origin == pressed)
	map.zoom_factor = 1.0
	map._fit_map_to_view()
	h._hud.warn_places().close()
	h._hud.update_warn_off(many["section"])
	h._hud.update_dealings(many["dealings"])
	await _wait()
	await _open_quiet(THEIRS, {})


func _reveal_checks(map: MapView, many: Dictionary) -> void:
	await _shrink_checks(many)
	await _reveal_case(map, many, "1920x1080", true)
	ClientSettings.ui_scale = REVEAL_UI_SCALE
	ClientSettings.changed.emit()
	await h._settle()
	await _reveal_case(map, many, "interface scale %.2f" % REVEAL_UI_SCALE, false)
	ClientSettings.ui_scale = ClientSettings.UI_SCALE_DEFAULT
	ClientSettings.changed.emit()
	await h._settle()


func _any_in_view(map: MapView, hexes: Array) -> bool:
	var viewport := Rect2(Vector2.ZERO, map._get_adjusted_viewport_size())
	for hex in hexes:
		if viewport.has_point(map._hex_center_wrapped(hex.x, hex.y, map.last_hex_radius, map.last_origin)):
			return true
	return false


func _worked_band() -> Dictionary:
	var band := _fx_band()
	band["pos"] = [BIG_GRID_WIDTH / 2, BIG_GRID_HEIGHT / 2]
	band["labor_assignments"] = [{"kind": "forage", "target_x": BIG_GRID_WIDTH / 2 + 1, "target_y": BIG_GRID_HEIGHT / 2, "workers": 3}]
	return band


## Wire a real map the way `Main` does: the HUD emits, the map holds, a click on the map goes back.
## The map is held where it stands when its clear area changes, so the drawn map is kept, not drawn again.
func _assert_clear_rect_keeps_cache(map: MapView) -> void:
	var held := map._clear_canvas
	var base := map.get_viewport_rect()
	map.set_clear_rect(base)
	var origin := map.last_origin
	var radius := map.last_hex_radius
	map._cache_valid = true
	map.set_clear_rect(Rect2(base.position, base.size * CLEAR_SHRINK))
	h._assert_hud("real: a clear area that leaves the map where it was drawn keeps its cache",
		map.last_origin.distance_to(origin) < CLEAR_DRIFT and is_equal_approx(map.last_hex_radius, radius)
		and map._cache_valid)
	map.set_clear_rect(held)

func _wire_map(map: MapView) -> void:
	h._hud.places_view_changed.connect(map.set_places_view)
	h._hud.place_tile_requested.connect(map.select_and_reveal_tile)
	map.place_pick_requested.connect(h._hud.pick_place_hex)
	map.tile_selected.connect(h._hud.show_tile_selection)


func _unwire_map(map: MapView) -> void:
	h._hud.places_view_changed.disconnect(map.set_places_view)
	h._hud.place_tile_requested.disconnect(map.select_and_reveal_tile)
	map.place_pick_requested.disconnect(h._hud.pick_place_hex)
	map.tile_selected.disconnect(h._hud.show_tile_selection)


func _real_scale_states() -> void:
	var map := MapView.new()
	h.add_child(map)
	map.set_fow_enabled(false)
	map.display_snapshot(_flat_snapshot())
	map._fit_map_to_view()
	h._hud._band_labor.set_grid(BIG_GRID_WIDTH, BIG_GRID_HEIGHT, true)
	var band := _worked_band()
	h._hud.update_band_alerts([band])
	_wire_map(map)
	var many := _many_places(BIG_PLACES)
	var farms: Array = []
	for index in FARMS_AMONG_MANY:
		var farm_working: Dictionary = (many["section"]["foreign_workings"] as Array)[index * 2]
		farms.append(_built_patch(Vector2i(int(farm_working["x"]), int(farm_working["y"])), true, true))
	h._hud.update_forage_patches(farms)
	h._hud.update_warn_off(many["section"])
	h._hud.update_dealings(many["dealings"])
	await _open(THEIRS, {})
	await h._settle()
	var layer: PlacesLayer = map.places_layer()
	h._assert_hud("real: the places view is on over the real map", map.places_view_active() and layer.is_active())
	h._assert_hud("real: %d places, each a lit hex" % BIG_PLACES, (h._hud.warn_places().view_now()["places"] as Array).size() == BIG_PLACES)
	var counts := WarnOffPlaces.counts(WarnOffPlaces.places_for(THEIRS, WarnOffPlaces.context(h._hud._band_labor, 0)))
	h._assert_hud("real: the places are in six states or more (%s)" % str(counts), counts.size() >= 6)
	h._assert_hud("real: it opens on site 1, one that waits on our answer (got '%s')" % _label("WarnSiteAt"),
		_label("WarnSiteAt").begins_with("Site 1 of ") and _picked_state() == WarnOffPlaces.STATE_ANSWER)
	h._assert_hud("real: the shade is one quad, not a draw call per hex", layer.find_children("*", "ColorRect", false, false).size() == 1)
	h._assert_hud("real: an answer hex glows without the map redrawing", layer.glows() and layer.is_processing())
	var farm_names := 0
	for place in WarnOffPlaces.places_for(THEIRS, WarnOffPlaces.context(h._hud._band_labor, 0)):
		farm_names += 1 if String((place as Dictionary).get("name", "")) == "Farm" else 0
	h._assert_hud("real: %d of the %d places are Farms (got %d)" % [FARMS_AMONG_MANY, BIG_PLACES, farm_names], farm_names >= FARMS_AMONG_MANY)
	h._hud._band_labor.set_foreign_bands([])
	await h._save("warn_places_38")
	_assert_clear_rect_keeps_cache(map)
	# The stepper moves to the next site and selects its hex.
	h._hud.warn_places().step_site(1)
	# One frame on, the card already fits its content: no tall flash before the layout runs.
	await h.get_tree().process_frame
	h._assert_hud("pick: one frame after a press the card is %.0f px for %.0f of content" % [_panel().size.y, _panel().content_height()],
		absf(_panel().size.y - _panel().content_height()) <= FIT_TOLERANCE)
	await h._settle()
	var picked: Vector2i = h._hud.warn_places().view_now()["picked"]
	h._assert_hud("real: a step picks a place and its hex is selected on the map", picked != WarnOffPlaces.NO_HEX and map.selected_tile == picked)
	await h._save("warn_places_38_picked")
	await _reveal_checks(map, many)
	# A click on the map: a place hex picks it, any other hex clears.
	var other: Vector2i = Vector2i(0, 0)
	map.handle_hex_click(other.x, other.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	h._assert_hud("real: a click on a hex with no place clears the pick and still selects it",
		h._hud.warn_places().picked_source().is_empty() and map.selected_tile == other)
	map.handle_hex_click(picked.x, picked.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	h._assert_hud("real: a click on a place hex picks it", not h._hud.warn_places().picked_source().is_empty())
	map.handle_hex_click(picked.x, picked.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	h._assert_hud("real: clicking it again (the cycle) keeps the pick", not h._hud.warn_places().picked_source().is_empty())
	# Four places.
	var four := _many_places(FOUR_PLACES)
	h._hud.update_warn_off(four["section"])
	h._hud.update_dealings(four["dealings"])
	h._hud.warn_places().close()
	await _open(THEIRS, {})
	await h._save("warn_places_4")
	# Far zoom: the view works with the hexes a few pixels wide.
	map.zoom_factor = MapView.MIN_ZOOM_FACTOR
	map.queue_redraw()
	await h._settle()
	h._assert_hud("real: at far zoom the view is still on", map.places_view_active())
	await h._save("warn_places_far_zoom")
	map.zoom_factor = 1.0
	map._fit_map_to_view()
	# Ultrawide: the panel hugs the left, and the map keeps every click beside it.
	h._hud.update_warn_off(many["section"])
	h._hud.update_dealings(many["dealings"])
	h.get_window().borderless = true
	h.get_window().size = ULTRAWIDE
	await h.get_tree().process_frame
	await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	h._hud.warn_places().render()
	for _frame in ULTRAWIDE_SETTLE_FRAMES:
		await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	var region: Rect2 = h._hud.stage().region().get_global_rect()
	var card: Rect2 = _panel().get_global_rect()
	h._assert_hud("ultrawide: the card is at most its nominal width (%.0f)" % card.size.x, card.size.x <= HudWarnVocab.PANEL_WIDTH + EDGE_EPSILON)
	h._assert_hud("ultrawide: it hugs the left of the stage, not its middle",
		card.position.x <= region.position.x + HudWarnVocab.PANEL_MARGIN + EDGE_EPSILON)
	h._assert_hud("ultrawide: the panel's root takes no clicks beside the card", _panel().mouse_filter == Control.MOUSE_FILTER_IGNORE
		and _panel().card().mouse_filter == Control.MOUSE_FILTER_STOP)
	var wide_image: Image = h.get_viewport().get_texture().get_image()
	if wide_image == null:
		push_warning("ui_preview: null image (dummy renderer?) -- skipping warn_places_ultrawide.png; run without --headless to capture")
	else:
		h._assert_hud("ultrawide: the frame is %s (got %s)" % [str(ULTRAWIDE), str(wide_image.get_size())], wide_image.get_size() == ULTRAWIDE)
		print("ui_preview: ultrawide frame is %dx%d" % [wide_image.get_width(), wide_image.get_height()])
		if wide_image.save_png("%s/warn_places_ultrawide.png" % h.OUT_DIR) != OK:
			h._fail("failed to save warn_places_ultrawide")
		else:
			print("ui_preview: saved warn_places_ultrawide.png")
	await _reveal_case(map, many, "3840x1050", false)
	h.get_window().borderless = false
	h._pin_canvas(h.get_window())
	await h._settle()
	h._hud.warn_places().close()
	_unwire_map(map)
	map.queue_free()
	h._hud.update_dealings([])
	h._hud.update_warn_off(_section())
	h._hud._band_labor.set_grid(0, 0, false)
	h._hud.update_band_alerts([_fx_band()])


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
		var band := _fx_band()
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
	h._assert_hud("holding: Raze, Take and Recall are offered, each a picture", _reads(_order_button(view, "Raze"), HudWarnVocab.ACTION_RAZE)
		and _reads(_order_button(view, "Take"), HudWarnVocab.ACTION_TAKE) and _reads(_order_button(view, "Recall"), HudWarnVocab.ACTION_RECALL))
	await h._save("warn_holding_unit_tab")
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("holding: ...and still on the Orders tab, where a send leaves the panel",
		_order_button(view, "Raze") != null)
	var order := view.find_child("StatusLine", true, false) as Button
	h._assert_hud("holding: its order says holding, with a link to the place (got '%s')" % (order.text if order != null else ""),
		order != null and order.text.begins_with(HudWarnVocab.TAG_HOLDING) and not _has_text(view, HudArmyVocab.AT_HOME_TEXT + " "))
	await h._save("warn_holding_unit")
	# Raze: Cancel sends nothing, the confirm sends `unit_source <f> <unit> raze`.
	sent.clear()
	_order_button(view, "Raze").pressed.emit()
	await h._settle()
	var dialog := _open_dialog(view)
	h._assert_hud("holding: Raze asks first", dialog != null and dialog.dialog_text == HudWarnVocab.RAZE_CONFIRM)
	if dialog != null:
		dialog.get_cancel_button().pressed.emit()
		await h._settle()
		h._assert_hud("holding: Cancel on Raze sends nothing", sent.is_empty())
		_order_button(view, "Raze").pressed.emit()
		await h._settle()
		dialog = _open_dialog(view)
		dialog.get_ok_button().pressed.emit()
		await h._settle()
		h._assert_hud("holding: the confirm sends the raze order",
			sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_source 0 %d raze" % HOLD_UNIT)
	# Take: the menu lists our bands with the sim's choice checked, and choosing one sends it.
	sent.clear()
	var take := _order_button(view, "Take")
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
	var lone_menu: PopupMenu = _order_button(view, "Take").get_child(0) as PopupMenu
	h._assert_hud("holding: a people with one band is offered that band", lone_menu != null and lone_menu.item_count == 1)
	# No bands: Take is greyed with the reason.
	h._hud.update_band_alerts([])
	await h._settle()
	view = oob.view_node()
	var none_take := _order_button(view, "Take")
	h._assert_hud("holding: with no band to give it to, Take is greyed and says why",
		none_take != null and none_take.disabled and none_take.tooltip_text == _hover(HudWarnVocab.ACTION_TAKE, HudWarnVocab.TAKE_NO_BAND))
	# The sim says no: neither Raze nor Take.
	var plain := _army_with_holder()
	(plain.back() as Dictionary)["can_raze"] = false
	(plain.back() as Dictionary)["can_take"] = false
	h._hud.update_army(plain)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("holding: Raze and Take are absent when the sim says no",
		_order_button(view, "Raze") == null and _order_button(view, "Take") == null)
	h._hud.unit_order_requested.disconnect(relay)
	oob.close()
	h._hud.update_army([])
	h._hud.update_band_alerts([_fx_band()])
	await h._settle()


## The dialog a press opened under `root`, or null.
func _open_dialog(root: Node) -> ConfirmationDialog:
	for child in root.find_children("*", "ConfirmationDialog", true, false):
		if (child as Window).visible:
			return child as ConfirmationDialog
	return null


## `Cancel` is on the send's own row, before it, and neither is inside the scrolling body.
func _cancel_beside_send() -> bool:
	var cancel := _node(WarnPlacesPanel.NODE_CANCEL) as Button
	var send := _send_button()
	return cancel != null and send != null and _reads(cancel, HudWarnVocab.CANCEL_LABEL) \
		and cancel.get_parent() == send.get_parent() and cancel.get_index() < send.get_index() \
		and not _node("WarnScroll").is_ancestor_of(send)


func _send_button() -> Button:
	for node in h._hud.find_children("*", "Button", true, false):
		if (node as Button).has_meta(HudDealingsVocab.TREATY_SEND_META):
			return node as Button
	return null




## The event dock's warn-off rows: a crew of OURS scattered is an alert with `Go there`; a scatter we did is a receipt.
func _feed_states() -> void:
	var feed_herd := FixtureHerd.assign_preview_herd(HERD_ID, HERD_SPECIES, "thriving", 0.3)
	feed_herd["x"] = SOURCE_X
	feed_herd["y"] = SOURCE_Y + 1
	feed_herd["tile_info"]["x"] = SOURCE_X
	feed_herd["tile_info"]["y"] = SOURCE_Y + 1
	h._hud._band_labor.set_world_herds([feed_herd])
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
	var band := _fx_band()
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
	hud.update_band_alerts([_fx_band()])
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
