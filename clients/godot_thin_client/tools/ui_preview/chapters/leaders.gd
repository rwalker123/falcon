extends RefCounted

## **THE LEADER SCREENS** (#956, `.claude/rules/client/leaders.md`): the block and NEXT LEADER bar on the Band
## tab, the tribe page and the city page; the picker and the assign panel with their fill strip; the faction
## page's Leaders tab; the turn orb's two rows; the event dock's lines; a faction of 110 places and 174
## leaders; and the sheets at 3840x1050. Rows are shaped as the native decoder shapes them. Appended LAST so no
## earlier frame moves.

const NeedV = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
const BAND_PANEL_RESERVER := &"band_panel"
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const Lead := preload("res://tools/ui_preview/fixtures_leadership.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")

const EXPECTED_CHECKPOINTS := 415

const TURN := 7
const TICK := TURN - 1
## The life news arrives on a later turn than anything before it.
const LATE_TURN := TURN + 40
const STAGE_YOUNG := "young_adult"
const STAGE_MIDDLE := "middle_aged"
const TRIBE_ID := 7
const CITY_TRIBE_ID := 9
const CITY_ID := 3
const LONG_NAME := "Greyfen-upon-the-Long-and-Winding-Reedwater"
## A tribe / city name at the rename's cap (`HudTribeVocab.RENAME_MAX_LENGTH`), unbroken.
const CAP_NAME := "Abcdefghijklmnopqrstuvwx"
const NETHER := 8101
const STILL := 8102
const PINE := 8103
const SALT := 8104
const ASHE := 8105
const BARE := 8106
const UNIT_HOME := 4401
const WIDE_SIZE := Vector2i(3840, 1050)
## The player's window, for what the detail column shows without scrolling.
const PLAYER_HEIGHT_SIZE := Vector2i(3840, 1050)
const STRESS_TRIBES := 8
const STRESS_TRIBE_BANDS := 10
const STRESS_LONE_BANDS := 22
const STRESS_LEADERS := 174
const STRESS_PLACES := 110
## The wire's title per specialty (`LeaderSpecialty::title`).
const TITLES := {"civic": "Civic Leader", "military": "Military Leader", "religious": "Religious Leader",
	"engineer": "Engineer", "education": "Education Leader"}
## The fixture's help per point of experience, and more at home.
const HELP_PER_POINT := 0.005
const HOME_BONUS := 1.25

var h
var _sent: Array = []
var _panel: BandCityPanel = null

func _leader(id: int, name: String, exp_points: float, home_kind: int, home_id: int, home_name: String,
		post_kind: int = V.POST_POOL, post_id: int = 0, specialty: String = "civic") -> Dictionary:
	return {"id": id, "name": name, "specialty": specialty, "specialty_word": TITLES[specialty],
		"experience": exp_points, "experience_by_kind": [_kind_points(specialty, exp_points)],
		"home_kind": home_kind, "home_id": home_id, "home_name": home_name, "post_kind": post_kind, "post_id": post_id, "post_name": "",
		"earned_turn": 1, "since_turn": 1, "stage": STAGE_MIDDLE}

func _kind_points(specialty: String, points: float) -> Dictionary:
	var help := 0.0 if specialty == "military" else points * HELP_PER_POINT
	return {"specialty": specialty, "specialty_word": TITLES[specialty], "points": points, "help": help,
		"help_at_home": help * HOME_BONUS}

func _bank(specialty: String, practice: float, need: float) -> Dictionary:
	return {"specialty": specialty, "specialty_word": TITLES[specialty], "practice": practice, "threshold": need}

func _help(specialty: String, from_band: float, from_tribe: float) -> Dictionary:
	return {"specialty": specialty, "specialty_word": TITLES[specialty], "help": from_band + from_tribe,
		"from_band_leader": from_band, "from_tribe_leader": from_tribe}

func _band(id: int, band_name: String, leader_id: int, leader_name: String, extra: Dictionary = {}) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"entity": id, "band_id": id, "name": band_name, "id": band_name, "faction": 0,
		"leader_id": leader_id, "leader_name": leader_name, "leader_kind": 1 if leader_id > 0 else 0,
		"leaders_earned": 1 if leader_id > 0 else 0, "leadership_practice": 6.0,
		"leadership_threshold": 20.0 if leader_id > 0 else 10.0, "leadership_from_builds": 4.0,
		"leadership_from_splits": 2.0, "leadership_from_herd": 0.0, "leadership_from_stages": 0.0,
		"leader_reach": 60.0 if leader_id > 0 else 0.0, "leader_load": 45.0,
		"tribe_id": 0, "tribe_name": "", "tribe_member_names": [], "tribe_member_bands": [],
		"tribe_leader_id": 0, "tribe_leader_acting": false, "tribe_leader_acting_turns_left": 0,
		"tribe_leadership_practice": 0.0, "tribe_leadership_threshold": 0.0, "city_id": 0,
		"leader_banks": [_bank("civic", 6.0, 20.0 if leader_id > 0 else 10.0), _bank("military", 5.0, 10.0),
			_bank("religious", 2.0, 10.0), _bank("engineer", 8.0, 10.0)],
		"tribe_leader_banks": [], "leader_help": []}, true)
	band.merge(extra, true)
	return band

func _tribe(leader_id: int, acting: bool) -> Dictionary:
	return {"tribe_id": TRIBE_ID, "tribe_name": "Reedwater tribe", "tribe_member_names": ["Netherford", "Stillmere"],
		"tribe_member_bands": [NETHER, STILL], "tribe_levy_ceiling": 3, "tribe_works": [], "tribe_proposal": {},
		"tribe_leader_id": leader_id, "tribe_leader_name": "Orrin", "tribe_leader_kind": 1,
		"tribe_leader_acting": acting, "tribe_leader_acting_turns_left": 3 if acting else 0,
		"tribe_leadership_practice": 7.0, "tribe_leadership_threshold": 20.0,
		"tribe_leader_banks": [_bank("civic", 7.0, 20.0), _bank("religious", 4.0, 10.0)]}

func _city() -> Dictionary:
	return {"tribe_id": CITY_TRIBE_ID, "tribe_name": "Highmoor tribe", "tribe_member_names": ["Pinewold", "Saltmarch"],
		"tribe_member_bands": [PINE, SALT], "tribe_levy_ceiling": 3, "tribe_works": [], "tribe_proposal": {},
		"city_id": CITY_ID, "city_name": "Highmoor", "city_ward_bands": [PINE, SALT],
		"city_ward_names": ["Pinewold", "Saltmarch"], "city_mayor_name": "Tamsin",
		"city_mayor_kind": HudTribeVocab.MAYOR_KIND_MAYOR, "city_stage_id": "village", "city_stage_label": "Village",
		"city_stage_icon": "🏘", "city_failing_turns": 0, "city_grace_turns": 20, "city_short_of": 0,
		"ward_focus": 0, "tribe_leader_id": 7, "tribe_leader_name": "Tamsin", "tribe_leader_kind": 1,
		"tribe_leader_acting": false, "tribe_leader_acting_turns_left": 0, "tribe_leadership_practice": 12.0,
		"tribe_leadership_threshold": 20.0,
		"tribe_leader_banks": [_bank("civic", 12.0, 20.0), _bank("religious", 3.0, 10.0), _bank("education", 6.0, 10.0)]}

func _roster(acting: bool = true) -> Array:
	var tribe := _tribe(1, acting)
	if not acting:
		tribe = _tribe(2, false)
	var still := tribe.duplicate()
	# Religious from the tribe leader alone, Crafting from both, Teaching too small to show. An acting tribe
	# leader gives nothing.
	var above := 0.0 if acting else 1.0
	still["leader_help"] = [_help("religious", 0.0, 0.1 * above), _help("engineer", 0.25, 0.06 * above),
		_help("education", 0.002, 0.0)]
	return [
		_band(NETHER, "Netherford", 1, "Orrin", tribe),
		_band(STILL, "Stillmere", 3, "Sela", still),
		_band(PINE, "Pinewold", 7, "Tamsin", _city()),
		_band(SALT, "Saltmarch", 5, "Bram", _city()),
		_band(ASHE, "Ashfell", 6, "Mara"),
		_band(BARE, LONG_NAME, 0, ""),
	]

func _leaders(acting: bool = true) -> Array:
	var out := [
		_leader(1, "Orrin", 31.0, V.HOME_BAND, NETHER, "Netherford", V.POST_BAND, NETHER),
		_leader(2, "Hale", 44.0, V.HOME_BAND, STILL, "Stillmere",
			V.POST_POOL if acting else V.POST_TRIBE, 0 if acting else TRIBE_ID),
		_leader(3, "Sela", 18.0, V.HOME_BAND, STILL, "Stillmere", V.POST_BAND, STILL),
		_leader(4, "Ivo", 12.0, V.HOME_BAND, NETHER, "Netherford", V.POST_POOL, 0, "engineer"),
		_leader(5, "Bram", 9.0, V.HOME_BAND, SALT, "Saltmarch", V.POST_BAND, SALT),
		_leader(6, "Mara", 22.0, V.HOME_BAND, ASHE, "Ashfell", V.POST_BAND, ASHE, "military"),
		_leader(7, "Tamsin", 52.0, V.HOME_CITY, CITY_ID, "Highmoor", V.POST_BAND, PINE),
		_leader(8, "Corin", 3.0, V.HOME_BAND, BARE, LONG_NAME),
		_leader(9, "Wen", 27.0, V.HOME_BAND, ASHE, "Ashfell", V.POST_POOL, 0, "education"),
		_leader(10, "Rusk", 6.0, V.HOME_TRIBE, TRIBE_ID, "Reedwater tribe", V.POST_POOL, 0, "religious"),
	]
	if acting:
		# The stand-in: the tribe's post is Orrin's while he keeps his band.
		out[0]["post_kind"] = V.POST_BAND
	return out

# ---- reading what is on screen --------------------------------------------------------------------------------

func _texts(root: Node) -> String:
	var parts: Array[String] = []
	_collect(root, parts)
	return " | ".join(parts)

func _collect(node: Node, parts: Array[String]) -> void:
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button and (node as Button).text != "":
		parts.append((node as Button).text)
	elif node is RichTextLabel:
		parts.append((node as RichTextLabel).get_parsed_text())
	for child in node.get_children():
		_collect(child, parts)

func _all_meta(root: Node, meta: String, out: Array = []) -> Array:
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_all_meta(child, meta, out)
	return out

## The names behind the portraits in the sheet's head.
func _head_faces(sheet: LeaderSheet) -> Array:
	return sheet._head.find_children("*", "LeaderPortrait", true, false).map(func(face): return face._leader_name)

func _by_meta(root: Node, meta: String, value: Variant) -> Node:
	for node in _all_meta(root, meta):
		if node.get_meta(meta) == value:
			return node
	return null

func _controller() -> LeaderController:
	return h._hud._leaders

func _sheet() -> LeaderSheet:
	return _controller().sheet()

func _publish(leaders: Array, roster: Array) -> void:
	h._hud.update_leaders(leaders)
	h._hud.update_band_alerts(roster)

func _settle_twice() -> void:
	await h._settle()
	await h._settle()

func _band_row(roster: Array, id: int) -> Dictionary:
	for band in roster:
		if int(band["band_id"]) == id:
			return band
	return {}

func _block_texts() -> String:
	var blocks := _all_meta(_panel, String(HudWorkVocab.BAND_LEADER_BLOCK_META))
	return "" if blocks.is_empty() else _texts(blocks[0])

func _press_block_button() -> void:
	var buttons := _all_meta(_panel, V.BLOCK_BUTTON_META)
	if not buttons.is_empty():
		(buttons[0] as Button).pressed.emit()

func _press(node: Node) -> void:
	if node is Button and not (node as Button).disabled:
		(node as Button).pressed.emit()

func _sheet_apply() -> Button:
	var found := _all_meta(_sheet(), V.APPLY_META)
	return found[0] if not found.is_empty() else null

func _sheet_inside_window() -> bool:
	var cards := _sheet().find_children("*", "PanelContainer", true, false)
	if cards.is_empty():
		return false
	var rect: Rect2 = (cards[0] as Control).get_global_rect()
	return _sheet().get_global_rect().grow(1.0).encloses(rect)

# ---- the run ----------------------------------------------------------------------------------------------------

func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	_panel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(_panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(_panel)
	# No army from an earlier chapter: its units would be places on the sheet.
	h._hud.update_army([])
	h._hud.leader_command_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	_panel.set_active_tab(BandCityPanel.ZONE_BAND)

	await _rules()
	await _band_block()
	await _band_kinds()
	await _kind_rules()
	await _kind_details()
	await _tribe_and_city()
	await _picker()
	await _holder_row()
	await _headers()
	await _leaders_tab()
	await _assign()
	await _orb()
	await _events()
	await _stress()
	await _ultrawide()
	await _army_screens()
	await _stages()
	await _statistics()
	await _away_from_camp()

	_controller().reset_world_state()
	h._hud.update_band_alerts([])
	h._hud.set_band_city_panel(null)
	_panel.queue_free()
	await h._settle()

# ---- statistics and the units a headquarters handles (#956) -----------------------------------------------------

## A Company of two Platoons of six Squads. The first Platoon has more units with soldiers than its leader
## handles, the second has fewer. Pool leaders differ in command so a headquarters' order shows.
func _stat_world() -> Array:
	var units := Lead.tree(2, [6, 2])
	var leaders: Array = []
	var platoons := Lead.ids_at(units, 1)
	var squads := Lead.ids_at(units, 0)
	Lead.post(units, leaders, platoons[0], 16.0)
	Lead.post(units, leaders, platoons[1], 12.0)
	Lead.post(units, leaders, squads[0], 9.0)
	Lead.post(units, leaders, 0, 30.0, squads[1])
	Lead.post(units, leaders, 0, 8.0, squads[2])
	Lead.post(units, leaders, 0, 5.0, squads[3])
	Lead.post(units, leaders, 0, 24.0, squads[4])
	Lead.rate(leaders, 1, [0.4, 0.7, 0.3], 4, 6)
	Lead.rate(leaders, 2, [0.6, 0.2, 0.5], 5, 7)
	Lead.rate(leaders, 3, [0.2, 0.9, 0.6], 3, 4)
	Lead.rate(leaders, 4, [0.1, 1.0, 0.8], 3, 4)
	Lead.rate(leaders, 5, [0.8, 0.3, 0.4], 6, 5)
	Lead.rate(leaders, 6, [0.9, 0.1, 0.2], 6, 8)
	var index := ArmyTree.index(units)
	index[platoons[0]].merge({"hq_units": 6, "hq_units_limit": 4}, true)
	index[platoons[1]].merge({"hq_units": 3, "hq_units_limit": 4}, true)
	Lead.wire_helpers(units)
	return [units, leaders]

func _stat_bars(root: Node) -> Array:
	return root.find_children(V.STATS_NAME + "*", "HBoxContainer", true, false) if root != null else []

## Every bar block under `root` draws `defs` by the wire's names, its hovers, and no digit.
func _bars_read(root: Node, defs: Array) -> bool:
	var blocks := _stat_bars(root)
	return not blocks.is_empty() and blocks.all(func(block: Node):
		var labels := block.find_children("*", "Label", true, false)
		var bars := block.find_children("*", "ProgressBar", true, false)
		return (labels.map(func(l): return l.text) == defs.map(func(d): return d["name"])
			and labels.map(func(l): return l.tooltip_text) == defs.map(func(d): return d["description"])
			and bars.map(func(b): return b.tooltip_text) == defs.map(func(d): return d["description"])
			and bars.all(func(b): return not b.show_percentage)
			and labels.all(func(l): return range(10).all(func(digit): return not l.text.contains(str(digit)))))  )

## The left edge of each bar block under the holder and every list row.
func _bar_lefts(sheet: LeaderSheet) -> Array:
	var out := {}
	for block in _stat_bars(sheet._card):
		out[roundi((block as Control).global_position.x)] = true
	return out.keys()

func _units_count_label() -> Label:
	return _find_named(V.HQ_UNITS_NAME) as Label

func _statistics() -> void:
	h._hud.forecast_query().set_sender(_send_query)
	_panel.visible = false
	h._hud.update_band_alerts(_army_bands())
	var world := _stat_world()
	var platoons := Lead.ids_at(world[0], 1)
	var squads := Lead.ids_at(world[0], 0)
	h._hud.update_leader_statistics(Lead.STATISTICS)
	await _publish_army(world[0], world[1])

	_controller().open_details(1)
	await _settle_twice()
	h._assert_hud("statistics: details draw the wire's names and hovers, no figure",
		_bars_read(_sheet()._card, Lead.STATISTICS))
	h._assert_hud("statistics: a statistic's hover reaches it", await _hover_tip(
		_stat_bars(_sheet()._card)[0].find_children("*", "ProgressBar", true, false)[1]) == Lead.STATISTICS[1]["description"])
	await h._save("leaders_stats_details")
	_sheet().close()

	_controller().open_picker(LeaderRules.unit_key(squads[0]))
	await _settle_twice()
	await _open_all()
	var sheet := _sheet()
	h._assert_hud("statistics: the picker draws them on every row and the holder's",
		_stat_bars(_holder(sheet)).size() == 1 and _bars_read(sheet._card, Lead.STATISTICS)
		and _stat_bars(sheet._list).size() == _all_meta(sheet._list, V.ROW_META).size() - 1)
	h._assert_hud("statistics: the bars line up down the list (%s)" % str(_bar_lefts(sheet)),
		_bar_lefts(sheet).size() == 1 and _columns_match(sheet, 4))
	var row := _all_meta(sheet._list, V.ROW_META)[0] as Control
	h._assert_hud("statistics: three lines fit the row (%d)" % int(row.size.y), int(row.size.y) == V.PICK_ROW_HEIGHT)
	h._assert_hud("statistics: a hover works over the row button", await _hover_tip(
		_stat_bars(row)[0].find_children("*", "Label", true, false)[0]) == Lead.STATISTICS[0]["description"])
	await h._save("leaders_stats_picker")
	sheet.close()

	_oob().open_view(platoons[0])
	await _settle_twice()
	var count := _units_count_label()
	h._assert_hud("units below: 6 of 4 Squads is amber (%s)" % (count.text if count != null else "none"),
		count != null and count.text == "6 of 4 Squads"
		and count.get_theme_color("font_color") == HudStyle.WARN
		and count.tooltip_text == V.HQ_UNITS_TIP % ["Harn Oakfist", "4 units"])
	await h._save("leaders_stats_over_limit")
	_oob().select_unit(platoons[1])
	await _settle_twice()
	count = _units_count_label()
	h._assert_hud("units below: 3 of 4 is not amber", count != null and count.text == "3 of 4 Squads"
		and count.get_theme_color("font_color") == HudStyle.INK_DIM)

	_controller().open_picker(LeaderRules.unit_key(platoons[1]))
	await _settle_twice()
	await _open_all()
	var order: Array = _all_meta(sheet._list, V.ROW_META).map(func(r): return int(r.get_meta(V.ROW_META)))
	# The pool: units handled, then command range, though leader 4 has the most experience.
	h._assert_hud("picker: a headquarters orders by command (%s)" % str(order),
		order.filter(func(id): return id >= 4) == [6, 5, 7, 4] or order.filter(func(id): return id >= 4) == [6, 5, 4, 7])
	_press(_by_meta(sheet, V.ROW_META, 6))
	await _settle_twice()
	await _answer_ranges()
	h._assert_hud("picker: the footer says what the chosen leader handles",
		_texts(sheet).contains(V.FOOT_HANDLES_FORMAT % "5 units"))
	await h._save("leaders_stats_hq_picker")
	sheet.close()

	_controller().open_assign(6)
	await _settle_twice()
	h._assert_hud("statistics: the assign panel's head draws them", _bars_read(sheet._card, Lead.STATISTICS))
	await h._save("leaders_stats_assign")
	sheet.close()

	# Five statistics no code has heard of; a leader with no rows among them.
	var five := _stat_world()
	for id in range(1, 7):
		Lead.rate(five[1], id, [0.2, 0.4, 0.6, 0.8, 1.0], id, id, Lead.MADE_UP_STATISTICS)
	h._hud.update_leader_statistics(Lead.MADE_UP_STATISTICS)
	await _publish_army(five[0], five[1])
	_controller().open_picker(LeaderRules.unit_key(squads[0]))
	await _settle_twice()
	await _open_all()
	h._assert_hud("statistics: five draw in two columns, lined up, the row unchanged",
		_bars_read(sheet._card, Lead.MADE_UP_STATISTICS) and _stat_bars(sheet._list)[0].get_child_count() == 2
		and _bar_lefts(sheet).size() == 1
		and int((_all_meta(sheet._list, V.ROW_META)[0] as Control).size.y) == V.PICK_ROW_HEIGHT)
	h._assert_hud("statistics: a leader with no rows draws none",
		_stat_bars(_by_meta(sheet, V.ROW_META, 7)).is_empty())
	await h._save("leaders_stats_five")
	sheet.close()
	_controller().open_details(1)
	await _settle_twice()
	await h._save("leaders_stats_five_details")
	_sheet().close()
	_controller().open_details(7)
	await _settle_twice()
	h._assert_hud("statistics: details of a leader with no rows draw none", _stat_bars(_sheet()._card).is_empty())
	_sheet().close()

	h._canvas_size = PLAYER_HEIGHT_SIZE
	await h._ensure_canvas()
	h._hud.update_leader_statistics(Lead.STATISTICS)
	await _publish_army(world[0], world[1])
	_oob().select_unit(platoons[0])
	await _settle_twice()
	await h._save("leaders_stats_over_limit_1050")
	_controller().open_picker(LeaderRules.unit_key(platoons[1]))
	await _settle_twice()
	await _open_all()
	await h._save("leaders_stats_hq_picker_1050")
	sheet.close()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()

	_oob().close()
	_oob().map_view_controller().close()
	h._hud.forecast_query().set_sender(Callable())
	h._hud.update_army([])
	h._hud.update_leaders([])
	h._hud.update_leader_statistics([])
	_panel.visible = true
	await _settle_twice()

# ---- off camp, a stuck leader, and the footer (#956) ------------------------------------------------------------

const AWAY_BAND_LEADER := 90
const AWAY_CIVIC := 91

## A Company of two Platoons. The first Platoon's headquarters has a leader; a pool leader, a Squad leader in camp
## and a marching Squad leader stand by; Pinewold has a leader of its own.
func _away_world() -> Array:
	var units := Lead.tree(2, [2, 2])
	var leaders: Array = []
	var platoons := Lead.ids_at(units, 1)
	var squads := Lead.ids_at(units, 0)
	Lead.post(units, leaders, platoons[0], 16.0)
	Lead.post(units, leaders, 0, 24.0, squads[0])
	Lead.post(units, leaders, squads[2], 9.0)
	Lead.post(units, leaders, squads[3], 7.0)
	Lead.move_tree(units, squads[3], Lead.FIELD_HEX, true)
	leaders.append(_leader(AWAY_BAND_LEADER, "Sela Vane", 12.0, V.HOME_BAND, Lead.CAMP_A, "Pinewold", V.POST_BAND,
		Lead.CAMP_A, "military"))
	(ArmyTree.index(units)[platoons[0]] as Dictionary).merge({"hq_units": 2, "hq_units_limit": 4}, true)
	leaders.append(_leader(AWAY_CIVIC, "Odo Penn", 40.0, V.HOME_BAND, Lead.CAMP_B, "Thornbury"))
	Lead.wire_helpers(units)
	return [units, leaders]

func _away_bands() -> Array:
	var bands := _army_bands()
	bands[0].merge({"leader_id": AWAY_BAND_LEADER, "leader_name": "Sela Vane", "leader_kind": 1, "leaders_earned": 1},
		true)
	return bands

## Stand a unit's headquarters, or a soldier unit itself, on `hex`, arrived.
func _stand(units: Array, unit_id: int, hex: Vector2i) -> void:
	var row: Dictionary = ArmyTree.index(units)[unit_id]
	var keys := ["hq_x", "hq_y"] if ArmyLeadership.has_hq(row) else ["x", "y"]
	row[keys[0]] = hex.x
	row[keys[1]] = hex.y
	if ArmyLeadership.has_hq(row):
		row.merge({"hq_goal_kind": "hex", "hq_goal_band": 0, "hq_goal_x": hex.x, "hq_goal_y": hex.y}, true)

func _row_of(sheet: LeaderSheet, meta: String, value: Variant) -> Button:
	return _by_meta(sheet._list, meta, value) as Button

func _footer_reads(sheet: LeaderSheet) -> String:
	return (_all_meta(sheet, V.RESULT_META)[0] as Label).text

func _away_from_camp() -> void:
	h._hud.forecast_query().set_sender(_send_query)
	_panel.visible = false
	h._hud.update_band_alerts(_away_bands())
	var world := _away_world()
	var units: Array = world[0]
	var platoon: int = Lead.ids_at(units, 1)[0]
	var company: int = Lead.ids_at(units, 2)[0]
	var squads := Lead.ids_at(units, 0)
	var sheet := _sheet()

	# The headquarters on open ground, nobody beside it.
	_stand(units, platoon, Lead.FIELD_HEX + Vector2i(3, 0))
	await _publish_army(units, world[1])
	_oob().open_view(platoon)
	await _settle_twice()
	h._assert_hud("away: a led headquarters off camp says why and cannot be chosen for",
		_texts(_oob().view_node().detail()).contains(V.NOTE_AWAY) and _find_named(V.CHOOSE_UNIT_NAME) == null
		and not _controller().can_take(platoon))
	await h._save("leaders_away_headquarters")
	_controller().open_details(1)
	await _settle_twice()
	h._assert_hud("away: its leader's details offer no change", _all_meta(sheet, V.DETAILS_REPLACE_META).is_empty()
		and _all_meta(sheet, V.DETAILS_POOL_META).is_empty() and _texts(sheet).contains(V.NOTE_AWAY))
	sheet.close()
	_controller().open_assign(1)
	await _settle_twice()
	h._assert_hud("away: its leader cannot be assigned anywhere", _row_of(sheet, V.PLACE_ROW_META,
		LeaderRules.unit_key(company)).disabled and _texts(sheet).contains(V.ROW_AWAY))
	sheet.close()

	# Empty, off camp: nobody takes it, and Auto-fill passes it by.
	var empty := units.duplicate(true)
	(ArmyTree.index(empty)[platoon] as Dictionary).merge({"leader_id": 0, "leader": ""}, true)
	await _publish_army(empty, world[1])
	var posts := ArmyLeadership.empty_posts(empty, company, _controller().camps()).map(func(u): return ArmyTree.id_of(u))
	_oob().select_unit(platoon)
	await _settle_twice()
	h._assert_hud("away: an empty headquarters off camp offers no Choose and is not in Auto-fill (%s)" % str(posts),
		not posts.has(platoon) and _find_named(V.CHOOSE_UNIT_NAME) == null
		and _texts(_oob().view_node().detail()).contains(V.NOTE_AWAY_NOBODY))
	await h._save("leaders_away_headquarters_empty")
	_controller().open_assign(2)
	await _settle_twice()
	h._assert_hud("away: a pool leader cannot take it", _row_of(sheet, V.PLACE_ROW_META,
		LeaderRules.unit_key(platoon)) == null or _row_of(sheet, V.PLACE_ROW_META, LeaderRules.unit_key(platoon)).disabled)
	sheet.close()

	# The same headquarters on a camp hex.
	_stand(empty, platoon, Lead.CAMP_HEX_A)
	await _publish_army(empty, world[1])
	posts = ArmyLeadership.empty_posts(empty, company, _controller().camps()).map(func(u): return ArmyTree.id_of(u))
	_oob().select_unit(platoon)
	await _settle_twice()
	h._assert_hud("at camp: the same headquarters offers Choose and Auto-fill takes it", posts.has(platoon)
		and _find_named(V.CHOOSE_UNIT_NAME) != null and _controller().can_take(platoon))

	# Off camp with a leader standing on its hex.
	var near := units.duplicate(true)
	_stand(near, squads[2], ArmyLeadership.hex_of(ArmyTree.index(near)[platoon]))
	await _publish_army(near, world[1])
	_controller().open_details(1)
	await _settle_twice()
	h._assert_hud("beside: the holder can be replaced and not sent home",
		not _all_meta(sheet, V.DETAILS_REPLACE_META).is_empty() and _all_meta(sheet, V.DETAILS_POOL_META).is_empty()
		and _texts(sheet).contains(V.NOTE_AWAY_POOL))
	sheet.close()
	_controller().open_picker(LeaderRules.unit_key(platoon))
	await _settle_twice()
	await _open_all()
	var offered: Array = _all_meta(sheet._list, V.ROW_META).map(func(r): return int(r.get_meta(V.ROW_META)))
	h._assert_hud("beside: the picker offers only who stands there (%s)" % str(offered), offered == [3]
		and not _row_of(sheet, V.ROW_META, 3).disabled and _texts(sheet).contains(V.PICK_AWAY_SUB))
	await h._save("leaders_away_beside_picker")
	sheet.close()

	# A marching leader, for a band and a tribe, in both modes.
	await _publish_army(units, world[1])
	_controller().open_picker(LeaderRules.band_key(Lead.CAMP_A))
	await _settle_twice()
	await _open_all()
	h._assert_hud("marching: greyed in a band's picker", _row_of(sheet, V.ROW_META, 4).disabled
		and _texts(_row_of(sheet, V.ROW_META, 4)).contains(V.ROW_MARCHING))
	await h._save("leaders_away_band_picker")
	sheet.close()
	_controller().open_assign(4)
	await _settle_twice()
	_press(_by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(ArmyFx.TRIBE_ID)))
	await _settle_twice()
	var band_row := _row_of(sheet, V.PLACE_ROW_META, LeaderRules.band_key(Lead.CAMP_A))
	h._assert_hud("marching: a band is greyed on the assign panel", band_row != null and band_row.disabled
		and _texts(band_row).contains(V.ROW_MARCHING))
	await h._save("leaders_away_band_assign")
	sheet.close()

	# A Civic leader's row weighs their own kind.
	_controller().open_assign(AWAY_CIVIC)
	await _settle_twice()
	_press(_by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(ArmyFx.TRIBE_ID)))
	await _settle_twice()
	var civic_row := _row_of(sheet, V.PLACE_ROW_META, LeaderRules.band_key(Lead.CAMP_A))
	h._assert_hud("kinds: a band row reads the difference in the leader's own kind (%s)" % _texts(civic_row),
		_texts(civic_row).contains(V.DIFF_KIND_MORE_FORMAT % [40, V.SPECIALTY_CHIPS["civic"]]))
	sheet.close()

	# The footer follows the fill chips, both ways and in both modes. Leader 3 leaves a Squad for Pinewold.
	var pooled := V.RESULT_POOL_FORMAT % "Sela Vane"
	for mode in ["pick", "assign"]:
		if mode == "pick":
			_controller().open_picker(LeaderRules.band_key(Lead.CAMP_A))
			await _settle_twice()
			await _open_all()
			_press(_row_of(sheet, V.ROW_META, 3))
		else:
			_controller().open_assign(3)
			await _settle_twice()
			_press(_by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(ArmyFx.TRIBE_ID)))
			await _settle_twice()
			_press(_row_of(sheet, V.PLACE_ROW_META, LeaderRules.band_key(Lead.CAMP_A)))
		await _settle_twice()
		h._assert_hud("footer %s: with nobody filling, the holder goes to the pool" % mode,
			_footer_reads(sheet).contains(pooled))
		_press(_by_meta(sheet, V.FILL_META, AWAY_BAND_LEADER))
		await _settle_twice()
		h._assert_hud("footer %s: a holder taking the post left behind is not said to" % mode,
			not _footer_reads(sheet).contains(pooled))
		await h._save("leaders_away_footer_%s" % mode)
		_press(_by_meta(sheet, V.FILL_META, V.FILL_NOBODY))
		await _settle_twice()
		h._assert_hud("footer %s: and back again" % mode, _footer_reads(sheet).contains(pooled))
		sheet.close()

	_oob().close()
	_oob().map_view_controller().close()
	h._hud.forecast_query().set_sender(Callable())
	h._hud.update_army([])
	h._hud.update_leaders([])
	h._hud.update_band_alerts([])
	_panel.visible = true
	await _settle_twice()

# ---- life stages, old age and succession (#956) -----------------------------------------------------------------

## The roster's leaders with the ids in `old` Old, those in `young` Young Adult and the rest Middle Aged.
func _staged(old: Array, young: Array = [], acting: bool = false) -> Array:
	var out := _leaders(acting)
	for leader in out:
		if old.has(int(leader["id"])):
			leader["stage"] = V.STAGE_OLD
		elif young.has(int(leader["id"])):
			leader["stage"] = STAGE_YOUNG
	return out

func _life_event(kind: String, seq: int, label: String, detail: String) -> Dictionary:
	return {"kind": kind, "tick": LATE_TURN - 1, "seq": seq, "faction": 0, "label": label, "detail": detail}

## Every stage drawn under `root` is its leader's stage word and nothing more, in amber for Old alone.
func _stages_drawn(root: Node, leaders: Array, ids: Array) -> bool:
	var by_id := LeaderRules.index_leaders(leaders)
	var seen := {}
	for node in _all_meta(root, V.STAGE_META):
		var label := node as Label
		var id := int(label.get_meta(V.STAGE_META))
		var stage := String(by_id[id]["stage"])
		if label.text != V.STAGE_WORDS[stage] \
				or label.get_theme_color("font_color").is_equal_approx(HudStyle.WARN) != (stage == V.STAGE_OLD):
			return false
		seen[id] = true
	return ids.all(func(id): return seen.has(id))

func _stages() -> void:
	_controller().reset_world_state()
	h._hud.update_overlay(LATE_TURN, {})
	var roster := _roster(false)
	# Old: Sela (Stillmere), Hale (the tribe), Tamsin (Pinewold, and the city's Mayor) and Ivo (the pool).
	# Young Adult: Orrin (Netherford) and Rusk (the pool). The rest are Middle Aged.
	var leaders := _staged([3, 2, 7, 4], [1, 10])
	_publish(leaders, roster)
	h._hud._bandpanel.render_band(_band_row(roster, NETHER))
	_panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await _settle_twice()
	h._assert_hud("stage: a block says nothing of a leader who is not Old (%s)" % _block_texts(),
		not V.STAGE_WORDS.values().any(func(word): return _block_texts().contains(word))
		and _door(_panel, 1) != null and not _door(_panel, 1).tooltip_text.contains(V.OLD_TIP))
	h._hud._bandpanel.render_band(_band_row(roster, STILL))
	await _settle_twice()
	var door := _door(_panel, 3)
	h._assert_hud("stage: an Old leader's block says Old (%s)" % _block_texts(),
		_block_texts().contains(V.STAGE_WORDS[V.STAGE_OLD]))
	h._assert_hud("stage: ...and its hover says what to do", door != null
		and door.tooltip_text.contains(V.OLD_TIP))
	await h._save("leaders_old_block")
	_press(door)
	await _settle_twice()
	h._assert_hud("stage: the details say Old in amber (%s)" % _texts(_sheet()),
		_texts(_sheet()).contains("Civic Leader · ") and _stages_drawn(_sheet(), leaders, [3]))
	await h._save("leaders_old_details")
	_controller().open_details(1)
	await _settle_twice()
	h._assert_hud("stage: Young Adult in the line's own ink", _stages_drawn(_sheet(), leaders, [1]))
	await h._save("leaders_young_details")
	_controller().open_details(9)
	await _settle_twice()
	h._assert_hud("stage: Middle Aged in the line's own ink", _stages_drawn(_sheet(), leaders, [9]))
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	await _open_all()
	h._assert_hud("stage: the picker's rows", _stages_drawn(_sheet(), leaders, [1, 3, 4, 9, 10]))
	_press(_by_meta(_sheet(), V.ROW_META, 3))
	await _settle_twice()
	h._assert_hud("stage: the fill chips", not _all_meta(_sheet()._fill_box, V.STAGE_META).is_empty()
		and _stages_drawn(_sheet()._fill_box, leaders, []))
	await h._save("leaders_old_picker")
	_controller().open_assign(4)
	await _settle_twice()
	h._assert_hud("stage: the assign panel's head and holders", _stages_drawn(_sheet(), leaders, [4, 1, 3]))
	await h._save("leaders_old_assign")
	_sheet().close()
	h._hud._bandpanel.render_faction()
	_panel.set_active_tab(BandCityPanel.ZONE_LEADERS)
	await _settle_twice()
	h._assert_hud("stage: the Leaders tab's rows", _stages_drawn(_panel, leaders, [1, 3, 4, 9, 10]))
	var named := _by_meta(_panel, V.STAGE_META, 3).get_parent().get_parent().get_child(0) as Label
	h._assert_hud("stage: ...beside a name drawn whole", named.text == "Sela"
		and named.size.x >= named.get_minimum_size().x)
	await h._save("leaders_old_tab_narrow")
	await _settle_twice()
	await _settle_twice()
	await h._save("leaders_old_tab_wide")
	await _settle_twice()
	h._hud._bandpanel.show_tribe(TRIBE_ID)
	await _settle_twice()
	h._assert_hud("stage: the tribe page's block", _door(_panel, 2) != null
		and _door(_panel, 2).tooltip_text.contains(V.OLD_TIP))
	await h._save("leaders_old_tribe")
	h._hud._bandpanel.show_tribe(CITY_TRIBE_ID)
	await _settle_twice()
	h._assert_hud("stage: the city page's block", _door(_panel, 7) != null
		and _door(_panel, 7).tooltip_text.contains(V.OLD_TIP))
	await h._save("leaders_old_city")
	await _life_orb(leaders, roster)
	await _life_dock(leaders, roster)
	await _dying_sheets(leaders, roster)
	await _old_unit()
	_controller().reset_world_state()

func _life_orb(leaders: Array, roster: Array) -> void:
	_publish(leaders, roster)
	h._hud.ingest_command_events([
		_life_event(V.EVENT_OLD, 9001, "Sela, chief of Stillmere, has grown old.",
			"leader=3 name=Sela post=band band=%d" % STILL),
		_life_event(V.EVENT_OLD, 9002, "Ivo, who has no post, has grown old.", "leader=4 name=Ivo post=pool"),
		_life_event(V.EVENT_DIED, 9003,
			"Old Orrin, chief of Netherford, has died of old age. Orrin leads now.",
			"leader=40 name=Old Orrin cause=age post=band band=%d next=1 next_name=Orrin" % NETHER),
		_life_event(V.EVENT_DIED, 9007, "Ness, chief of Ashfell, has died suddenly. Mara leads now.",
			"leader=44 name=Ness cause=sudden post=band band=%d next=6 next_name=Mara" % ASHE),
		_life_event(V.EVENT_DIED, 9004, "Una, who led the Reedwater tribe, has died of old age.",
			"leader=41 name=Una cause=age post=tribe tribe=%d" % TRIBE_ID),
		_life_event(V.EVENT_DIED, 9005, "Dov, who led 1st Platoon, has died suddenly.",
			"leader=42 name=Dov cause=sudden post=unit unit=5"),
		_life_event(V.EVENT_DIED, 9006, "Fen, who had no post, has died suddenly.",
			"leader=43 name=Fen cause=sudden post=pool"),
	])
	await _settle_twice()
	Probe.open(h._hud)
	await _settle_twice()
	var old := _orb_button("Sela has grown old")
	var died := _orb_button("Old Orrin has died")
	h._assert_hud("orb: a leader grown old is news, no need", old == null)
	h._assert_hud("orb: the dead chief, who leads now and Replace…", died != null
		and _texts(died).contains("Orrin leads Netherford band now") and _texts(died).contains(V.REPLACE_BUTTON))
	var sudden := _orb_button("Ness has died")
	h._assert_hud("orb: a sudden death of a chief reads as one of old age does", sudden != null
		and _texts(sudden).contains("Mara leads Ashfell band now") and _texts(sudden).contains(V.REPLACE_BUTTON))
	h._assert_hud("orb: no row for a pool, tribe or unit death, nor a pool leader grown old",
		_orb_button("Ivo has grown old") == null and _orb_button("Una has died") == null
		and _orb_button("Dov has died") == null and _orb_button("Fen has died") == null)
	await h._save("leaders_old_orb")
	_orb_button("Old Orrin has died").pressed.emit()
	await _settle_twice()
	h._assert_hud("orb: Replace… opens the picker on that band",
		_texts(_sheet()).contains("Who leads Netherford band?"))
	_sheet().close()
	h._hud.update_overlay(LATE_TURN + 1, {})
	h._hud.ingest_command_events([])
	await _settle_twice()
	Probe.open(h._hud)
	await _settle_twice()
	h._assert_hud("orb: neither row is said the turn after",
		_orb_button("Sela has grown old") == null and _orb_button("Old Orrin has died") == null)
	Probe.close(h._hud)
	h._hud.update_overlay(LATE_TURN, {})

func _life_dock(leaders: Array, roster: Array) -> void:
	_publish(leaders, roster)
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	# The row count is a persisted preference; this claim needs all four.
	dock.set_recent_count(5)
	await _settle_twice()
	var asked: Array = []
	dock.leader_place_link_requested.connect(func(post: String, place_id: int, leader_id: int) -> void:
		asked.append([post, place_id, leader_id]))
	dock.ingest_events([
		_life_event(V.EVENT_OLD, 9101, "Sela, chief of Stillmere, has grown old.",
			"leader=3 name=Sela post=band band=%d" % STILL),
		_life_event(V.EVENT_OLD, 9102, "Ivo, who has no post, has grown old.", "leader=4 name=Ivo post=pool"),
		_life_event(V.EVENT_DIED, 9103, "Una, who led the Reedwater tribe, has died of old age.",
			"leader=41 name=Una cause=age post=tribe tribe=%d" % TRIBE_ID),
		_life_event(V.EVENT_DIED, 9104, "Ness, chief of Ashfell, has died suddenly. Mara leads now.",
			"leader=44 name=Ness cause=sudden post=band band=%d next=6 next_name=Mara" % ASHE),
	])
	await _settle_twice()
	var text := _texts(dock)
	h._assert_hud("dock: the sim's sentences, without ids (%s)" % text,
		text.contains("has grown old") and text.contains("has died suddenly") and not text.contains("leader="))
	await h._save("leaders_old_events")
	for link in dock.find_children("LeaderPlaceLink*", "Button", true, false):
		(link as Button).pressed.emit()
	asked.sort_custom(func(a, b): return str(a) < str(b))
	h._assert_hud("dock: Show asks for the place led or a living pool leader, never a dead one (%s)" % str(asked),
		asked == [["band", STILL, 3], ["band", ASHE, 0], ["pool", 0, 4], ["tribe", TRIBE_ID, 0]])
	dock.queue_free()
	await _settle_twice()
	await _death_rungs()
	h._hud.show_leader_place("pool", 0, 4)
	await _settle_twice()
	h._assert_hud("dock: a pool leader is shown on the Leaders tab", _controller().highlighted_row() != null
		and int(_controller().highlighted_row().get_meta(V.TAB_ROW_META)) == 4)
	h._hud.show_leader_place("tribe", TRIBE_ID, 0)
	await _settle_twice()
	h._assert_hud("dock: a tribe's line opens its page", _door(_panel, 2) != null)
	h._hud.show_leader_place("band", STILL, 3)
	await _settle_twice()
	h._assert_hud("dock: a band's line opens that band", _door(_panel, 3) != null)

## The four rungs a death can take.
func _death_rungs() -> void:
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	dock.set_recent_count(5)
	await _settle_twice()
	dock.ingest_events([
		_life_event(V.EVENT_DIED, 9201, "Una, who led the Reedwater tribe, has died of old age.",
			"leader=41 name=Una cause=age post=tribe tribe=%d" % TRIBE_ID),
		_life_event(V.EVENT_DIED, 9202, "Ness, chief of Ashfell, has died suddenly. Mara leads now.",
			"leader=44 name=Ness cause=sudden post=band band=%d next=6 next_name=Mara" % ASHE),
		_life_event(V.EVENT_DIED, 9203, "Fen, who had no post, has died suddenly.",
			"leader=43 name=Fen cause=sudden post=pool"),
		_life_event(V.EVENT_DIED, 9204, "Ilsa, who led 2nd Platoon, has died in battle",
			"hex=11,7 leader=45 name=Ilsa unit=8 unit_name=2nd Platoon cause=battle"),
	])
	await _settle_twice()
	var rungs := {}
	for event in dock._events:
		rungs[String(event["label"]).get_slice(",", 0)] = event["rung"]
	h._assert_hud("dock: old age notable, sudden alert, sudden in the pool notable, battle alert (%s)" % str(rungs),
		rungs == {"Una": HudEventVocab.RUNG_NOTABLE, "Ness": HudEventVocab.RUNG_ALERT,
			"Fen": HudEventVocab.RUNG_NOTABLE, "Ilsa": HudEventVocab.RUNG_ALERT})
	await h._save("leaders_death_rungs")
	dock.queue_free()
	await _settle_twice()

## A sheet open on a leader who dies when the turn ends.
func _dying_sheets(leaders: Array, roster: Array) -> void:
	var without := func(id: int) -> Array:
		return leaders.filter(func(l): return int(l["id"]) != id)
	for opener in [func(): _controller().open_details(3), func(): _controller().open_assign(3)]:
		_publish(leaders, roster)
		opener.call()
		await _settle_twice()
		_publish(without.call(3), roster)
		await _settle_twice()
		h._assert_hud("dying: the details or assign sheet closes", not _sheet().is_open())
	_publish(leaders, roster)
	_controller().open_picker(LeaderRules.band_key(STILL))
	await _settle_twice()
	_press(_by_meta(_sheet(), V.ROW_META, 4))
	await _settle_twice()
	_publish(without.call(4), roster)
	await _settle_twice()
	h._assert_hud("dying: the picker stays, without the dead", _sheet().is_open()
		and _sheet().mode() == LeaderSheet.MODE_PICK and _by_meta(_sheet(), V.ROW_META, 4) == null
		and not _texts(_sheet()).contains("Ivo"))
	_sheet().close()

func _old_unit() -> void:
	_panel.visible = false
	h._hud.update_band_alerts(_army_bands())
	var world := _guard_world()
	for leader in world[1]:
		leader["stage"] = V.STAGE_OLD
	await _publish_army(world[0], world[1])
	_oob().open_view(Lead.ids_at(world[0], 0)[1])
	await _settle_twice()
	var warning := _find_named("LeaderOld") as Label
	var door := _door(_oob().view_node().detail(), 1)
	h._assert_hud("stage: the unit page says Old", warning != null and warning.text == V.STAGE_WORDS[V.STAGE_OLD]
		and door != null and door.tooltip_text.contains(V.OLD_TIP))
	await h._save("leaders_old_unit")
	_oob().close()
	h._hud.update_army([])
	h._hud.update_leaders([])
	_panel.visible = true
	await _settle_twice()

## The pure rules, and the line each choice puts on the wire.
func _rules() -> void:
	var places := LeaderRules.build_places(_roster())
	var by_key := LeaderRules.index_places(places)
	var leaders := _leaders()
	var by_id := LeaderRules.index_leaders(leaders)
	var tribe: Dictionary = by_key[LeaderRules.tribe_key(TRIBE_ID)]
	h._assert_hud("places: a city, a tribe and every band", places.size() == 8)
	h._assert_hud("at home: a band of the tribe is home to the tribe's post",
		LeaderRules.at_home(by_id[4], tribe, places, by_key))
	h._assert_hud("at home: the tribe is home to its bands",
		LeaderRules.at_home(by_id[10], by_key[LeaderRules.band_key(STILL)], places, by_key))
	h._assert_hud("at home: a city home is its tribe's post",
		LeaderRules.at_home(by_id[7], by_key[LeaderRules.tribe_key(CITY_TRIBE_ID)], places, by_key))
	h._assert_hud("at home: another band is not home",
		not LeaderRules.at_home(by_id[9], by_key[LeaderRules.band_key(STILL)], places, by_key))
	# A leader earned in a unit is at home with the tribe its guard serves, and with that tribe's bands.
	var squad := {"key": LeaderRules.unit_key(UNIT_HOME), "parent": "", "tribe": TRIBE_ID}
	var with_unit := by_key.duplicate()
	with_unit[squad["key"]] = squad
	var veteran := _leader(31, "Vet", 5.0, V.HOME_UNIT, UNIT_HOME, "1st Squad")
	h._assert_hud("at home: a unit's leader in its guard's tribe and that tribe's bands, nowhere else",
		LeaderRules.at_home(veteran, tribe, places, with_unit)
		and LeaderRules.at_home(veteran, by_key[LeaderRules.band_key(STILL)], places, with_unit)
		and not LeaderRules.at_home(veteran, by_key[LeaderRules.tribe_key(CITY_TRIBE_ID)], places, with_unit))
	var choices := LeaderRules.fill_choices(tribe, by_id[3], leaders, places)
	h._assert_hud("leaving a band post offers the pool to fill it",
		(choices["list"] as Array).size() == 5 and int((choices["list"] as Array)[0]["id"]) == 2)
	h._assert_hud("a leader from the pool leaves nothing to fill",
		LeaderRules.fill_choices(tribe, by_id[2], leaders, places).is_empty())
	var only := [by_id[3]]
	h._assert_hud("an empty pool offers someone new",
		(LeaderRules.fill_choices(tribe, by_id[3], only, places)["list"] as Array).is_empty())
	var help := LeaderRules.help_most(by_id[7], LeaderRules.assignable(by_id[7], places), by_id, places)
	h._assert_hud("help most: settled posts only, weaker holders only", not help.is_empty() and help.all(
		func(p): return (not bool(p["acting"])
			and LeaderRules.experience_in(by_id[p["leader"]], V.SPECIALTY_CIVIC) < 52.0)))
	h._assert_hud("a band that has earned no leader cannot be picked",
		not LeaderRules.pickable(by_key[LeaderRules.band_key(BARE)]))
	var band_line := MAIN_SCRIPT.format_leader_command(
		LeaderRules.command(0, 9, by_key[LeaderRules.band_key(STILL)], V.NO_LEADER))
	h._assert_hud("the band line (%s)" % band_line.get("line", ""), band_line.get("line", "") == "assign_leader 0 9 band=8102")
	var tribe_line := MAIN_SCRIPT.format_leader_command(LeaderRules.command(0, 3, tribe, 4))
	h._assert_hud("the tribe line with fill (%s)" % tribe_line.get("line", ""),
		tribe_line.get("line", "") == "assign_leader 0 3 tribe=7 fill=4")

func _band_block() -> void:
	var roster := _roster()
	_publish(_leaders(), roster)
	h._hud._bandpanel.render_band(_band_row(roster, STILL))
	await _settle_twice()
	var text := _block_texts()
	h._assert_hud("the block names the leader (%s)" % text, text.contains("Sela") and text.contains("Chief · Civic Leader"))
	h._assert_hud("...with its reach line and no Replace on the row", not text.contains("Replace…") and text.contains("45")
		and _by_meta(_panel, V.DOOR_META, 3) != null)
	h._assert_hud("...and the NEXT LEADER row is headed", _texts(_panel).contains("NEXT LEADER"))
	await h._save("leaders_band_block")
	await _band_leader_details()

## The kind cells on screen, in order.
func _cells() -> Array:
	return _all_meta(_panel, V.BANK_KIND_META)

func _cell_keys() -> Array:
	return _cells().map(func(c): return String(c.get_meta(V.BANK_KIND_META)))

func _kind_cell(key: String) -> Control:
	return _by_meta(_panel, V.BANK_KIND_META, key) as Control

## The cells sit on one line, all the same size, evenly spaced from the left, and the row says nothing.
func _assert_row(what: String, keys: Array) -> void:
	h._assert_hud("%s: cells %s (%s)" % [what, keys, _cell_keys()], _cell_keys() == keys)
	var cells := _cells()
	if cells.is_empty():
		h._assert_hud("%s: one row" % what, false)
		return
	var first: Rect2 = (cells[0] as Control).get_global_rect()
	var one_row := cells.all(func(c): return is_equal_approx((c as Control).get_global_rect().position.y,
		first.position.y) and (c as Control).size.is_equal_approx(first.size))
	var step := first.size.x + V.BANK_CELL_GAP
	var spaced := range(cells.size()).all(func(i): return absf((cells[i] as Control).get_global_rect().position.x
		- first.position.x - step * i) < 1.0)
	h._assert_hud("%s: one row, same size, evenly spaced" % what, one_row and spaced)
	h._assert_hud("%s: no words in the row" % what, cells.all(func(c): return _texts(c) == ""))

func _assert_tip(what: String, key: String, lines: Array) -> void:
	var cell := _kind_cell(key)
	var tip: String = "" if cell == null else await _hover_tip(cell)
	h._assert_hud("%s: %s hovers (%s)" % [what, key, tip.replace("\n", " / ")], tip == "\n".join(PackedStringArray(lines)))

## What the pointer resting on `target` would be told: the engine's own hovered control, then up the tree as a
## tooltip is looked up.
func _hover_tip(target: Control) -> String:
	var above := target.get_parent()
	while above != null and not above is ScrollContainer:
		above = above.get_parent()
	if above != null:
		(above as ScrollContainer).ensure_control_visible(target)
		await h._settle()
	var motion := InputEventMouseMotion.new()
	motion.position = target.get_global_rect().get_center()
	motion.global_position = motion.position
	h.get_viewport().push_input(motion, true)
	var control: Control = h.get_viewport().gui_get_hovered_control()
	while control != null:
		if control.get_tooltip() != "":
			return control.get_tooltip()
		if control.mouse_filter == Control.MOUSE_FILTER_STOP:
			return ""
		control = control.get_parent() as Control
	return ""

## The NEXT LEADER row and what a leader gives, on the Band tab, the tribe page and the city page.
func _band_kinds() -> void:
	_publish(_leaders(false), _roster(false))
	h._hud._bandpanel.render_band(_band_row(_roster(false), STILL))
	await _settle_twice()
	_assert_row("band", ["civic", "military", "religious", "engineer"])
	await h._save("leaders_band_kinds")
	await _assert_tip("band", "civic", ["Civic", "6 of 20", V.BANK_TIP_BAND, "builds 4 · splits 2"])
	await _assert_tip("band", "military", ["Military", "5 of 10", V.BANK_TIP_MILITARY])
	await _assert_tip("band", "religious", ["Religious", "2 of 10", V.BANK_TIP_RELIGIOUS])
	await _assert_tip("band", "engineer", ["Engineer", "8 of 10", V.BANK_TIP_ENGINEER])
	var text := _block_texts()
	h._assert_hud("help: one line under the reach, the small share left out (%s)" % text,
		text.contains("Belief +10% · Crafting +31%") and not text.contains("Teaching")
		and text.find("45") < text.find("Belief +10%"))
	var door := _door(_panel, 3)
	h._assert_hud("help: hover says whose, for the kind both give (%s)" % (door.tooltip_text if door != null else ""),
		door != null and door.tooltip_text.contains("Crafting +31%: Sela 25%, Hale 6%")
		and not door.tooltip_text.contains("Belief +10%:"))
	h._hud._bandpanel.render_band(_band_row(_roster(false), PINE))
	await _settle_twice()
	await _assert_tip("ward", "religious", ["Religious", "2 of 10", V.BANK_TIP_RELIGIOUS_CITY])
	h._hud._bandpanel.render_band(_band_row(_roster(false), BARE))
	await _settle_twice()
	_assert_row("no leader", ["military", "religious", "engineer"])
	h._assert_hud("no leader: the progress block, no button and no head",
		_all_meta(_panel, V.BLOCK_BUTTON_META).is_empty() and not _texts(_panel).contains(V.BANK_HEAD))
	await h._save("leaders_band_none")
	var helped: Dictionary = _band_row(_roster(false), BARE).duplicate(true)
	helped["leader_help"] = [{"specialty": "engineer", "specialty_word": "Engineer", "help": 0.12,
		"from_band_leader": 0.0, "from_tribe_leader": 0.12}]
	h._hud._bandpanel.render_band(helped)
	await _settle_twice()
	h._assert_hud("no leader: its tribe's leader still helps, and the block says so (%s)" % _block_texts(),
		_block_texts().contains("Crafting +12%"))
	h._assert_hud("a foreign band, which carries no banks, draws no row",
		LeaderBlock.build_kinds(LeaderBlock.band_kinds({}, false), "") == null)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await _settle_twice()
	_assert_row("tribe", ["civic", "religious"])
	await _assert_tip("tribe", "civic", ["Civic", "7 of 20", V.BANK_TIP_TRIBE])
	await _assert_tip("tribe", "religious", ["Religious", "4 of 10", V.BANK_TIP_RELIGIOUS])
	h._hud._bandpanel.render_city(CITY_ID)
	await _settle_twice()
	_assert_row("city", ["civic", "religious", "education"])
	await _assert_tip("city", "civic", ["Civic", "12 of 20", V.BANK_TIP_CITY])
	await _assert_tip("city", "religious", ["Religious", "3 of 10", V.BANK_TIP_RELIGIOUS_CITY])
	await _assert_tip("city", "education", ["Education", "6 of 10", V.BANK_TIP_EDUCATION])

## Who the picker offers first, and where a leader would help most, by kind.
func _kind_rules() -> void:
	var civic := _leader(21, "Civil", 10.0, V.HOME_BAND, NETHER, "Netherford")
	var maker := _leader(22, "Maker", 50.0, V.HOME_BAND, NETHER, "Netherford", V.POST_POOL, 0, "engineer")
	maker["experience_by_kind"].append(_kind_points("civic", 2.0))
	maker["experience"] = 52.0
	h._assert_hud("a band fills by Civic experience, then in all", LeaderRules.by_organising(civic, maker)
		and not LeaderRules.by_organising(maker, civic))
	var places := LeaderRules.build_places(_roster(false))
	var by_key := LeaderRules.index_places(places)
	var leaders := _leaders(false)
	# Sela's post already has more of an Engineer's kind; Tamsin's has more in all and none of it.
	leaders[2]["experience_by_kind"].append(_kind_points("engineer", 40.0))
	var by_id := LeaderRules.index_leaders(leaders)
	var mover := _leader(23, "Forge", 30.0, V.HOME_BAND, BARE, LONG_NAME, V.POST_POOL, 0, "engineer")
	var offered := LeaderRules.help_most(mover, [by_key[LeaderRules.band_key(PINE)],
		by_key[LeaderRules.band_key(STILL)]], by_id, places).map(func(p): return String(p["key"]))
	h._assert_hud("help most: an Engineer is measured in Engineering (%s)" % [offered],
		offered == [LeaderRules.band_key(PINE)])

## The details panel's experience: a line per kind, the leader's own first, and what each gives where they lead.
func _detail_cells() -> Array:
	var grids := _sheet().find_children(V.DETAILS_KINDS_NAME, "GridContainer", true, false)
	if grids.is_empty():
		return []
	return grids[0].get_children().map(func(label): return (label as Label).text)

## Each column starts at one x.
func _columns_aligned() -> bool:
	var grids := _sheet().find_children(V.DETAILS_KINDS_NAME, "GridContainer", true, false)
	if grids.is_empty():
		return false
	var labels: Array = grids[0].get_children()
	return range(labels.size()).all(func(i): return is_equal_approx((labels[i] as Control).global_position.x,
		(labels[i % LeaderDetails.KIND_COLUMNS] as Control).global_position.x))

func _kind_details() -> void:
	var leaders := _leaders(false)
	leaders[2]["experience_by_kind"] = [_kind_points("engineer", 40.0), _kind_points("military", 5.0),
		_kind_points("civic", 18.0)]
	leaders[1]["experience_by_kind"].append(_kind_points("religious", 20.0))
	var roster := _roster(false)
	_band_row(roster, NETHER)["leader_help"] = [_help("religious", 0.0, 0.07)]
	_publish(leaders, roster)
	_controller().open_details(3)
	await _settle_twice()
	h._assert_hud("details: a band leader's columns, own kind first (%s)" % [_detail_cells()], _detail_cells()
		== ["Civic", "18", "Reach +11%", "Engineer", "40", "Crafting +25%", "Military", "5", ""]
		and _columns_aligned() and _sheet_inside_window())
	await h._save("leaders_details_band_kinds")
	_controller().open_details(2)
	await _settle_twice()
	h._assert_hud("details: a tribe leader reads what the tribe's bands get (%s)" % [_detail_cells()],
		_detail_cells() == ["Civic", "44", "Reach +28%", "Religious", "20", "Belief +7%"])
	await h._save("leaders_details_tribe")
	_controller().open_details(4)
	await _settle_twice()
	h._assert_hud("details: a pool leader reads what they give at home (%s)" % [_detail_cells()],
		_detail_cells() == ["Engineer", "12", "Crafting +8% at home"]
		and _texts(_sheet()).contains("Engineer"))
	await h._save("leaders_details_pool_engineer")
	_sheet().close()

func _door(root: Node, leader_id: int) -> Button:
	return _by_meta(root, V.DOOR_META, leader_id) as Button

func _sheet_button(meta: String) -> Button:
	var found := _all_meta(_sheet(), meta)
	return found[0] if not found.is_empty() else null

## The Band tab's leader opens their details; Replace… there reaches the picker.
func _band_leader_details() -> void:
	var door := _door(_panel, 3)
	h._assert_hud("details: the band's leader is one button that says who it opens",
		door != null and door.tooltip_text.begins_with("Open Sela")
		and door.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND)
	_press(door)
	await _settle_twice()
	var text := _texts(_sheet())
	h._assert_hud("details: a band leader (%s)" % text, _sheet().is_open() and _sheet().mode() == LeaderSheet.MODE_DETAILS
		and text.contains("Sela") and text.contains("Civic Leader") and _detail_cells() == ["Civic", "18", "Reach +11%"]
		and text.contains("Leads Stillmere band")
		and text.contains("From Stillmere band · at home"))
	h._assert_hud("details: ...with Replace… alone, and the card inside the window",
		_sheet_button(V.DETAILS_REPLACE_META) != null and _sheet_button(V.DETAILS_POOL_META) == null
		and _sheet_button(V.DETAILS_ASSIGN_META) == null and _sheet_inside_window())
	await h._save("leaders_details_band")
	_press(_sheet_button(V.DETAILS_REPLACE_META))
	await _settle_twice()
	h._assert_hud("details: Replace… reaches the picker", _sheet().mode() == LeaderSheet.MODE_PICK
		and _texts(_sheet()).contains("Who leads Stillmere band?"))
	_sheet().close()

## A pool leader opens from the Leaders tab and is assigned from there.
func _pool_leader_details() -> void:
	_press(_door(_panel, 4))
	await _settle_twice()
	h._assert_hud("details: a pool leader is offered Assign…", _texts(_sheet()).contains("In the pool")
		and _sheet_button(V.DETAILS_ASSIGN_META) != null and _sheet_button(V.DETAILS_REPLACE_META) == null)
	await h._save("leaders_details_pool")
	_press(_sheet_button(V.DETAILS_ASSIGN_META))
	await _settle_twice()
	h._assert_hud("details: ...which opens where they should lead",
		_texts(_sheet()).contains("Where should Ivo lead?"))
	_sheet().close()

## A Squad's leader: their own figure, Send to the pool with the command it always sent, and Esc.
func _unit_leader_details(squad: int) -> void:
	var detail := _oob().view_node().detail()
	h._assert_hud("details: the unit row carries no Replace or pool button, only the door",
		not _texts(detail).contains("Replace…") and not _texts(detail).contains(V.SEND_TO_POOL)
		and _door(detail, 1) != null)
	_press(_door(detail, 1))
	await _settle_twice()
	var text := _texts(_sheet())
	h._assert_hud("details: a unit leader (%s)" % text, text.contains("Leads Squad") or text.contains("Leads 2nd Squad"))
	h._assert_hud("details: ...with their own figure and both buttons", text.contains("Help in battle +12%")
		and _sheet_button(V.DETAILS_REPLACE_META) != null and _sheet_button(V.DETAILS_POOL_META) != null)
	await h._save("leaders_details_unit")
	var before := _orders.size()
	_press(_sheet_button(V.DETAILS_POOL_META))
	await h._settle()
	h._assert_hud("details: Send to the pool sends the pool command and closes", _orders.size() == before + 1
		and Main_line(_orders[-1]) == "assign_leader 0 1 pool" and not _sheet().is_open())
	_press(_door(_oob().view_node().detail(), 1))
	await _settle_twice()
	var claimed := MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false,
		h._hud.is_leader_sheet_open())
	h._hud.close_leader_sheet()
	h._assert_hud("details: Esc is claimed by the sheet and leaves the order of battle open",
		claimed == MAIN_SCRIPT.ESC_LEADER_SHEET and not _sheet().is_open() and _oob().is_open() and squad > 0)

func _tribe_and_city() -> void:
	_publish(_leaders(true), _roster(true))
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await _settle_twice()
	var text := _block_texts()
	h._assert_hud("acting: an empty post, who takes over and Choose (%s)" % text,
		text.contains("No tribe leader") and text.contains("Orrin takes over in 3 turns") and text.contains("Choose…")
		and not text.contains("Replace…"))
	var faces := _panel.find_children("*", "Control", true, false).filter(func(n): return n is LeaderPortrait)
	h._assert_hud("...with the empty frame and no face",
		faces.size() == 1 and (faces[0] as LeaderPortrait).is_empty_slot())
	h._assert_hud("...and no title for the stand-in",
		not text.contains("Paramount") and not text.contains("paramount"))
	await h._save("leaders_tribe_acting")
	_publish(_leaders(false), _roster(false))
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await _settle_twice()
	text = _block_texts()
	h._assert_hud("settled: title, and the leader opens (%s)" % text,
		text.contains("Hale") and text.contains("Paramount chief · Civic Leader")
		and not text.contains("Replace…") and _by_meta(_panel, V.DOOR_META, 2) != null)
	await h._save("leaders_tribe_settled")
	h._hud._bandpanel.render_city(CITY_ID)
	await _settle_twice()
	text = _block_texts()
	h._assert_hud("the city reads its Mayor (%s)" % text, text.contains("Tamsin") and text.contains("Mayor · Civic Leader"))
	h._assert_hud("...with the city's row", _cells().size() == 3)
	await h._save("leaders_city")
	var standing := _roster(true)
	for band in standing:
		if int(band["tribe_id"]) == CITY_TRIBE_ID:
			band["tribe_leader_acting"] = true
			band["tribe_leader_acting_turns_left"] = 1
	_publish(_leaders(true), standing)
	h._hud._bandpanel.render_city(CITY_ID)
	await _settle_twice()
	text = _block_texts()
	h._assert_hud("an acting city reads its empty post (%s)" % text, text.contains("No city leader")
		and text.contains("Tamsin takes over in 1 turn") and not text.contains("Mayor"))
	await h._save("leaders_city_acting")
	var seat := _band_row(standing, PINE)
	h._assert_hud("...and the seat ward claims no city title",
		not HudFormat.band_leader_phrase(seat).contains("Mayor") and not LeaderRules.is_seat(seat)
		and LeaderRules.index_places(LeaderRules.build_places(standing))[LeaderRules.band_key(PINE)]["title"]
			== V.TITLE_ALDERMAN)

func _picker() -> void:
	_publish(_leaders(true), _roster(true))
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await _settle_twice()
	_press_block_button()
	await _settle_twice()
	var sheet := _sheet()
	var text := _texts(sheet)
	h._assert_hud("Replace… opens the picker", sheet.is_open() and text.contains("Who leads Reedwater tribe?"))
	h._assert_hud("...saying who stands in, with no portrait", text.contains("Orrin takes over in 3 turns")
		and _head_faces(sheet).is_empty())
	h._assert_hud("...grouped", text.contains("LEADING ITS BANDS") and text.contains("IN THE POOL")
		and text.contains("LEADING ELSEWHERE"))
	h._assert_hud("sections: the pool first and open, the rest closed (%s)" % str(_sections(sheet)),
		_sections(sheet) == [[V.PICK_GROUP_POOL, true], [V.PICK_GROUP_BANDS, false], [V.PICK_GROUP_ELSEWHERE, false]])
	h._assert_hud("...at the top, with nobody chosen and no fill strip", _opens_unchosen(sheet))
	await h._save("leaders_picker_stand_in")
	await _open_all()
	h._assert_hud("...offering everyone", _all_meta(sheet, V.ROW_META).size() == 10)
	_press(_by_meta(sheet, V.ROW_META, 1))
	await _settle_twice()
	text = _texts(sheet)
	h._assert_hud("...the stand-in among them", _sheet_apply().text == "Make Orrin paramount chief")
	h._assert_hud("the card stays inside the window", _sheet_inside_window())
	h._assert_hud("a fill strip asks who takes Netherford",
		text.contains("Who leads Netherford band in Orrin’s place?") and _all_meta(sheet, V.FILL_META).size() == V.FILL_TOP)
	await h._save("leaders_picker_formed")
	_press(_by_meta(sheet, V.FILL_META, 9))
	await h._settle()
	_press(_all_meta(sheet, V.FILL_MORE_META)[0])
	await _settle_twice()
	h._assert_hud("All N in the pool… lists the whole pool", _all_meta(sheet, V.FILL_META).size() == 5)
	await h._save("leaders_picker_fill_all")
	_press(_by_meta(sheet, V.ROW_META, 3))
	await _settle_twice()
	h._assert_hud("picking another band's chief asks for that band",
		_texts(sheet).contains("Who leads Stillmere band in Sela’s place?"))
	_press(_by_meta(sheet, V.FILL_META, 4))
	await _settle_twice()
	await h._save("leaders_picker_fill")
	_sent.clear()
	_press(_sheet_apply())
	await h._settle()
	h._assert_hud("Make sends the post and the fill, then closes", _sent.size() == 1 and not sheet.is_open()
		and MAIN_SCRIPT.format_leader_command(_sent[0])["line"] == "assign_leader 0 3 tribe=7 fill=4")
	_controller().open_picker(LeaderRules.band_key(STILL))
	await _settle_twice()
	text = _texts(sheet)
	h._assert_hud("a band's picker shows who leads now, with no portrait or pool line in its head",
		text.contains(V.PICK_GROUP_NOW) and _holder(sheet) != null and _head_faces(sheet).is_empty()
		and not text.contains("would go to the pool"))
	await _open_all()
	await h._save("leaders_picker_holder")
	_press(_by_meta(sheet, V.ROW_META, 6))
	await h._settle()
	_press(_by_meta(sheet, V.FILL_META, 3))
	await h._settle()
	h._assert_hud("...and the displaced holder may fill the post left", _by_meta(sheet, V.FILL_META, 3) != null)
	await h._save("leaders_picker_band")
	sheet.close()
	# An empty pool: the one case the strip can say "Someone new".
	var posted := _leaders(false).filter(func(l): return LeaderRules.held_key(l) != "")
	var posted_acting := _leaders(true).filter(func(l): return LeaderRules.held_key(l) != "")
	_publish(posted, _roster(false))
	_controller().open_picker(LeaderRules.band_key(STILL))
	await h._settle()
	await _open_all()
	_press(_by_meta(sheet, V.ROW_META, 6))
	await _settle_twice()
	_press(_by_meta(sheet, V.FILL_META, 3))
	await h._settle()
	h._assert_hud("...the holder fills before anyone new", _by_meta(sheet, V.FILL_META, V.FILL_NEW) == null)
	_controller().open_picker(LeaderRules.tribe_key(CITY_TRIBE_ID))
	await h._settle()
	sheet.close()
	var roster := _roster(true)
	_publish(posted_acting, roster)
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	_press(_by_meta(sheet, V.ROW_META, 1))
	await _settle_twice()
	h._assert_hud("an empty pool offers Someone new", _by_meta(sheet, V.FILL_META, V.FILL_NEW) != null
		and _texts(sheet).contains("Very inexperienced"))
	await h._save("leaders_picker_someone_new")
	_sent.clear()
	_press(_sheet_apply())
	await h._settle()
	h._assert_hud("...which sends no fill", _sent.size() == 1 and not (_sent[0] as Dictionary).has("fill"))

## A picker as it opens: at the top, nobody chosen, no fill strip.
func _opens_unchosen(sheet: LeaderSheet) -> bool:
	return sheet.pick() == V.NO_LEADER and _sheet_apply().disabled and _sheet_apply().text == V.PUT_IN_CHARGE_NONE \
		and _all_meta(sheet, V.FILL_META).is_empty() and sheet._scroll.scroll_vertical == 0

func _holder(sheet: LeaderSheet) -> Control:
	var found := _all_meta(sheet._holder_box, V.HOLDER_ROW_META)
	return found[0] if not found.is_empty() else null

## The left edges of a picker row's columns.
func _column_lefts(row: Node, count: int) -> Array:
	var line: Node = row.find_children("*", "HBoxContainer", false, false)[0]
	return line.get_children().slice(0, count).map(func(column: Control): return roundi(column.get_global_rect().position.x))

## The holder's first `count` columns sit where the first list row's do.
func _columns_match(sheet: LeaderSheet, count: int) -> bool:
	var rows := _all_meta(sheet._list, V.ROW_META)
	return _holder(sheet) != null and not rows.is_empty() \
		and _column_lefts(_holder(sheet), count) == _column_lefts(rows[0], count)

## The ids of the list's rows under the caption starting with `label`, in order.
func _group_ids(sheet: LeaderSheet, label: String) -> Array:
	var out: Array = []
	var inside := false
	for child in sheet._list.get_children():
		if child.has_meta(V.ROW_META):
			if inside:
				out.append(int(child.get_meta(V.ROW_META)))
		else:
			inside = child.get_meta(V.PICK_SECTION_LABEL_META, "") == label
	return out

## The picker's sections in order: `[caption, open]`.
func _sections(sheet: LeaderSheet) -> Array:
	return _all_meta(sheet._list, V.PICK_SECTION_META).map(func(head): return [
		head.get_meta(V.PICK_SECTION_LABEL_META), not head.get_meta(V.PICK_SECTION_META)])

func _section(sheet: LeaderSheet, label: String) -> Control:
	return _by_meta(sheet._list, V.PICK_SECTION_LABEL_META, label) as Control

## A click on a section's caption, away from its triangle.
func _click_section(label: String) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_section(_sheet(), label).gui_input.emit(click)
	await _settle_twice()

func _open_all() -> void:
	for section in _sections(_sheet()):
		if not section[1]:
			await _click_section(section[0])

## The triangle and the line both fold; a fold holds through a choice and a snapshot, and a filter starts afresh.
func _section_folds() -> void:
	var sheet := _sheet()
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	var free := _group_ids(sheet, V.PICK_GROUP_POOL)
	await _click_section(V.PICK_GROUP_BANDS)
	h._assert_hud("sections: a click on the line opens it", not _group_ids(sheet, V.PICK_GROUP_BANDS).is_empty())
	_press(_by_meta(_section(sheet, V.PICK_GROUP_POOL), HudTribeVocab.FOLD_META, true))
	await _settle_twice()
	h._assert_hud("sections: the triangle closes it, its count still there", _group_ids(sheet, V.PICK_GROUP_POOL).is_empty()
		and _texts(_section(sheet, V.PICK_GROUP_POOL)).contains(str(free.size())))
	_press(_by_meta(sheet, V.ROW_META, 3))
	await _settle_twice()
	_publish(_leaders(false), _roster(false))
	await _settle_twice()
	h._assert_hud("sections: a choice and a snapshot leave them as they were", sheet.pick() == 3
		and _sections(sheet).slice(0, 2) == [[V.PICK_GROUP_POOL, false], [V.PICK_GROUP_BANDS, true]])
	var kinds := _all_meta(sheet._chips, V.CHIP_META).map(func(chip): return chip.get_meta(V.CHIP_META))
	kinds.erase(V.TYPE_ALL)
	h._assert_hud("sections: the picker has kinds to pick", not kinds.is_empty())
	for kind in kinds:
		_press(_by_meta(sheet, V.CHIP_META, kind))
		await _settle_twice()
		h._assert_hud("sections: picking %s opens every section with one" % kind,
			_sections(sheet).all(func(section): return section[1]))
	sheet.close()
	var posted := _leaders(false).filter(func(l): return LeaderRules.held_key(l) != "")
	_publish(posted, _roster(false))
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	h._assert_hud("sections: with nobody in the pool the next one is open", _sections(sheet)[0] == [V.PICK_GROUP_BANDS, true])
	sheet.close()
	_publish(_leaders(false), _roster(false))

## LEADING NOW for each kind of post, the order under it, and what is chosen when the picker opens.
func _holder_row() -> void:
	var roster := _roster(false)
	_publish(_leaders(false), roster)
	var sheet := _sheet()
	for post in [[LeaderRules.band_key(STILL), 3, "band"], [LeaderRules.tribe_key(TRIBE_ID), 2, "tribe"],
			[LeaderRules.tribe_key(CITY_TRIBE_ID), 7, "city"]]:
		_controller().open_picker(String(post[0]))
		await _settle_twice()
		h._assert_hud("sections: the %s picker opens on the pool alone (%s)" % [post[2], str(_sections(sheet))],
			_sections(sheet)[0] == [V.PICK_GROUP_POOL, true]
			and _sections(sheet).slice(1).all(func(section): return not section[1]))
		await h._save("leaders_sections_%s" % post[2])
		await _open_all()
		var row := _holder(sheet)
		h._assert_hud("holder row: the %s's leader, outside the list and its chips" % post[2], row != null
			and int(row.get_meta(V.HOLDER_ROW_META)) == int(post[1]) and _by_meta(sheet._list, V.ROW_META, post[1]) == null
			and _texts(sheet._chips).contains("All %d" % _all_meta(sheet, V.ROW_META).size()))
		h._assert_hud("holder row: %s columns, experience too, on the list's" % post[2], _columns_match(sheet, 4)
			and _texts(row).contains(V.EXPERIENCE_WORD))
		h._assert_hud("holder row: %s row is not pressable" % post[2], not (row is Button)
			and row.find_children("*", "Button", true, false).is_empty())
		h._assert_hud("holder row: %s picker opens with nobody chosen and no fill strip" % post[2],
			sheet.pick() == V.NO_LEADER and _sheet_apply().disabled and _sheet_apply().text == V.PUT_IN_CHARGE_NONE
			and _all_meta(sheet, V.FILL_META).is_empty() and _texts(sheet).contains(V.PICK_ONE))
		for chip in _all_meta(sheet._chips, V.CHIP_META):
			_press(_by_meta(sheet, V.CHIP_META, chip.get_meta(V.CHIP_META)))
			await h._settle()
			h._assert_hud("holder row: %s row survives a filter" % post[2], _holder(sheet) != null)
		await h._save("leaders_holder_%s" % post[2])
		sheet.close()
	await _section_folds()
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	await _open_all()
	_press(_by_meta(sheet, V.ROW_META, 3))
	await _settle_twice()
	h._assert_hud("holder row: choosing someone arms the button", not _sheet_apply().disabled
		and _sheet_apply().text == "Make Sela paramount chief")
	h._assert_hud("footer: a holder who takes the band left behind does not go to the pool",
		not _texts(sheet).contains("Hale goes to the pool."))
	# A leader of 30 from elsewhere beats one of 6 at home; at home wins a near tie; a Military Leader comes last.
	var ordered := _leaders(false).filter(func(l): return LeaderRules.held_key(l) != "")
	ordered.append_array([
		_leader(41, "Away30", 30.0, V.HOME_BAND, ASHE, "Ashfell"),
		_leader(42, "Home6", 6.0, V.HOME_BAND, STILL, "Stillmere"),
		_leader(43, "Away22", 22.0, V.HOME_BAND, ASHE, "Ashfell"),
		_leader(44, "Home20", 20.0, V.HOME_BAND, STILL, "Stillmere"),
		_leader(45, "Soldier", 90.0, V.HOME_BAND, STILL, "Stillmere", V.POST_POOL, 0, "military"),
	])
	_publish(ordered, roster)
	_controller().open_picker(LeaderRules.band_key(STILL))
	await _settle_twice()
	h._assert_hud("order: by what they would give there (%s)" % str(_group_ids(sheet, V.PICK_GROUP_POOL)),
		_group_ids(sheet, V.PICK_GROUP_POOL) == [41, 44, 43, 42, 45])
	_press(_by_meta(sheet, V.ROW_META, 41))
	await _settle_twice()
	h._assert_hud("footer: a pick says who goes to the pool", _texts(sheet).contains("Sela goes to the pool."))
	await h._save("leaders_holder_pick")
	sheet.close()
	var empty := _band_row(roster, STILL).duplicate()
	empty["leader_id"] = 0
	_publish(ordered, [empty])
	_controller().open_picker(LeaderRules.band_key(STILL))
	await _settle_twice()
	h._assert_hud("holder row: none on an empty post, which opens on the pool with nobody chosen",
		_holder(sheet) == null and not _texts(sheet).contains(V.PICK_GROUP_NOW)
		and _sections(sheet)[0] == [V.PICK_GROUP_POOL, true] and _opens_unchosen(sheet))
	sheet.close()
	_publish(_leaders(true), _roster(true))
	_controller().open_picker(LeaderRules.tribe_key(TRIBE_ID))
	await _settle_twice()
	h._assert_hud("holder row: none for a stand-in, whose post opens like any empty one", _holder(sheet) == null
		and _opens_unchosen(sheet))
	await _open_all()
	h._assert_hud("holder row: a stand-in stays a row to pick", _by_meta(sheet, V.ROW_META, 1) != null)
	sheet.close()

## **THE HEADER SAYS WHAT IT IS SHOWING**: the typed title at each level, no leader in the name's
## hover, a 24-character name inside the list, and `Rename`.
func _headers() -> void:
	_publish(_leaders(false), _roster(false))
	var panel = h._hud._bandpanel
	panel.render_band(_band_row(_roster(false), STILL))
	await _settle_twice()
	h._assert_hud("a band's title (%s)" % _panel._header._name_link.text, _panel._header._name_link.text == "Stillmere band"
		and not _panel._header._rename_link.visible)
	await h._save("leaders_header_band")
	panel.render_band(_band_row(_roster(false), PINE))
	await _settle_twice()
	h._assert_hud("a ward's title and breadcrumb (%s)" % _panel._header._name_link.text,
		_panel._header._name_link.text == "Pinewold ward" and _panel._header._parent_link.text == "Ward of Highmoor City")
	await h._save("leaders_header_ward")
	panel.render_tribe(TRIBE_ID)
	await _settle_twice()
	h._assert_hud("a tribe's title and second line (%s | %s)" % [_panel._header._name_link.text, _panel._header._detail],
		_panel._header._name_link.text == "Reedwater tribe" and _panel._header._detail.begins_with("2 bands")
		and _panel._header._rename_link.visible)
	h._assert_hud("the header offers the word `Rename` for it (%s)" % _panel._header._rename_link.text,
		_panel._header._rename_link.text == ListHeader.RENAME_WORD)
	panel.render_city(CITY_ID)
	await _settle_twice()
	h._assert_hud("a city's title and second line (%s | %s)" % [_panel._header._name_link.text, _panel._header._detail],
		_panel._header._name_link.text == "Highmoor City" and _panel._header._detail == "2 wards")
	panel.render_faction()
	await _settle_twice()
	h._assert_hud("the faction page has no Rename", not _panel._header._rename_link.visible)
	await h._save("leaders_header_people")
	await _rename()
	await _cap_name()

func _rename() -> void:
	var panel = h._hud._bandpanel
	var lines: Array = []
	var record := func(payload: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_tribe_command(payload).get("line", "")))
	h._hud.tribe_command_requested.connect(record)
	panel.render_tribe(TRIBE_ID)
	await _settle_twice()
	_panel._header._rename_link.pressed.emit()
	await _settle_twice()
	var field: LineEdit = _panel._header._rename_field
	h._assert_hud("`Rename` opens a field holding the bare name", field != null and field.text == "Reedwater"
		and field.has_focus() and field.max_length == HudTribeVocab.RENAME_MAX_LENGTH)
	field.text = "Velmar"
	h._hud.update_band_alerts(_roster(false))
	await _settle_twice()
	h._assert_hud("a snapshot keeps the typed name", _panel._header._rename_field != null and _panel._header._rename_field.text == "Velmar")
	h._assert_hud("the field stays clear of the line below", _panel._header._rename_field.get_global_rect().end.y
		<= _panel._page_area.get_global_rect().position.y + 0.5)
	await h._save("leaders_header_rename")
	_panel._header._rename_field.text_submitted.emit("Velmar")
	await h._settle()
	h._assert_hud("Enter sends the rename (%s)" % str(lines), lines == ["tribe_rename 0 %d Velmar" % NETHER]
		and _panel._header._rename_field == null)
	panel.render_city(CITY_ID)
	await _settle_twice()
	_panel._header._rename_link.pressed.emit()
	await _settle_twice()
	_panel._header._rename_field.text = "Other"
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	h.get_viewport().push_input(escape)
	await h._settle()
	h._assert_hud("Esc puts the title back and sends nothing", _panel._header._rename_field == null
		and _panel._header._name_link.visible and _panel._header._name_link.text == "Highmoor City" and lines.size() == 1
		and h.get_viewport().gui_get_focus_owner() == null)
	h._hud.tribe_command_requested.disconnect(record)

## A name at the cap: the list keeps its width and `Rename` stays on it.
func _cap_name() -> void:
	var roster := _roster(false)
	for band in roster:
		if int(band["tribe_id"]) == TRIBE_ID:
			band["tribe_name"] = CAP_NAME + " tribe"
	_publish(_leaders(false), roster)
	h._hud._bandpanel.render_tribe(TRIBE_ID)
	await _settle_twice()
	var card := _panel.card_rect()
	h._assert_hud("a 24-character name keeps the list at its width (%d)" % int(card.size.x),
		card.size.x <= ScreenLayout.LIST_SOLID_WIDTH + 0.5
		and card.grow(0.5).encloses(_panel._header._rename_link.get_global_rect())
		and _panel._header._name_link.tooltip_text.contains(CAP_NAME + " tribe"))
	await h._save("leaders_header_cap_name")

## All plus the five kinds, each drawn whole inside `root`'s chip row.
func _assert_chips(root: Node, what: String) -> void:
	var chips := _all_meta(root, V.CHIP_META)
	var whole := chips.all(func(chip):
		var button := chip as Button
		var row := (button.get_parent() as Control).get_global_rect().grow(1.0)
		return row.encloses(button.get_global_rect()) and button.size.x >= button.get_combined_minimum_size().x - 1.0)
	var inside: Rect2 = (root as Control).get_global_rect() if root is Control else Rect2()
	if root is Control and inside.size.x > 0.0:
		whole = whole and chips.all(func(chip): return (chip as Control).get_global_rect().end.x <= inside.end.x + 1.0)
	h._assert_hud("%s: five kinds and All, none clipped (%d)" % [what, chips.size()], chips.size() == 6 and whole)

func _leaders_tab() -> void:
	_publish(_leaders(true), _roster(true))
	var bandpanel = h._hud._bandpanel
	bandpanel.render_faction()
	_panel.set_active_tab(BandCityPanel.ZONE_LEADERS)
	await _settle_twice()
	var text := _texts(_panel)
	h._assert_hud("the Leaders tab groups pool and leading", text.contains("IN THE POOL") and text.contains("LEADING"))
	h._assert_hud("...one row per leader", _all_meta(_panel, V.TAB_ROW_META).size() == 10)
	h._assert_hud("...Assign from the pool, Move from a post",
		(_by_meta(_panel, V.TAB_BUTTON_META, 4) as Button).text == "Assign"
		and (_by_meta(_panel, V.TAB_BUTTON_META, 3) as Button).text == "Move")
	_assert_chips(_panel, "the Leaders tab")
	await h._save("leaders_tab_left")
	await _pool_leader_details()
	var field: LineEdit = _all_meta(_panel, V.SEARCH_META)[0]
	field.grab_focus()
	field.text = "still"
	field.caret_column = field.text.length()
	field.text_changed.emit(field.text)
	await _settle_twice()
	field = _all_meta(_panel, V.SEARCH_META)[0]
	h._assert_hud("search keeps the field focused and filters", field.has_focus() and field.text == "still"
		and _all_meta(_panel, V.TAB_ROW_META).size() == 2)
	# A snapshot landing mid-word keeps the keyboard too.
	h._hud.update_band_alerts(_roster(true))
	await _settle_twice()
	field = _all_meta(_panel, V.SEARCH_META)[0]
	h._assert_hud("...through a snapshot", field.has_focus() and field.caret_column == 5)
	field.release_focus()
	_controller()._on_tab_query("")
	bandpanel.render_faction()
	await _settle_twice()
	await _settle_twice()
	h._assert_hud("the bottom dock shows the tab's rows", _all_meta(_panel, V.TAB_ROW_META).size() == 10)
	await h._save("leaders_tab_bottom")
	await _settle_twice()

func _assign() -> void:
	_publish(_leaders(true), _roster(true))
	h._hud._bandpanel.render_faction()
	_panel.set_active_tab(BandCityPanel.ZONE_LEADERS)
	await _settle_twice()
	_press(_by_meta(_panel, V.TAB_BUTTON_META, 2))
	await _settle_twice()
	var sheet := _sheet()
	var text := _texts(sheet)
	h._assert_hud("Assign opens Where should Hale lead?", sheet.is_open() and text.contains("Where should Hale lead?")
		and text.contains("Civic Leader · experience 44 ·  | Middle Aged |  · from Stillmere band"))
	h._assert_hud("...with what needs a leader and where they would help",
		text.contains("NEEDS A LEADER") and text.contains("WHERE THEY WOULD HELP MOST") and text.contains("EVERYWHERE"))
	var open_post := _by_meta(sheet, V.PLACE_ROW_META, LeaderRules.tribe_key(TRIBE_ID))
	h._assert_hud("a stand-in's post reads as nobody's, with no difference (%s)" % _texts(open_post),
		_texts(open_post).contains("No leader") and _texts(open_post).contains("Orrin takes over in 3 turns")
		and not _texts(open_post).contains("experience"))
	h._assert_hud("...the tree closed", _by_meta(sheet, V.PLACE_ROW_META, LeaderRules.band_key(NETHER)) == null
		or not _by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(TRIBE_ID)) == null)
	h._assert_hud("...and nothing to make yet", _sheet_apply() == null and text.contains("Pick a place."))
	await h._save("leaders_assign_default")
	_press(_by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(TRIBE_ID)))
	await _settle_twice()
	h._assert_hud("a branch opens to its bands", _by_meta(sheet, V.PLACE_ROW_META, LeaderRules.band_key(STILL)) != null)
	var scroll: ScrollContainer = sheet.find_children("*", "ScrollContainer", true, false)[0]
	scroll.scroll_vertical = 100000
	await _settle_twice()
	var bare := _by_meta(sheet, V.PLACE_ROW_META, LeaderRules.band_key(BARE)) as Button
	h._assert_hud("a band that has earned no leader is dimmed and not pickable",
		bare != null and bare.disabled and _texts(bare).contains("Earns its first one: 6 of 10"))
	await h._save("leaders_assign_branch")
	_press(_by_meta(sheet, V.PLACE_ROW_META, LeaderRules.band_key(STILL)))
	await _settle_twice()
	h._assert_hud("a pick says who goes to the pool", _texts(sheet).contains("Sela goes to the pool.")
		and _sheet_apply().text == "Make Hale chief")
	await h._save("leaders_assign_picked")
	var field: LineEdit = _all_meta(sheet, V.SEARCH_META)[0]
	field.grab_focus()
	field.text = "ash"
	field.text_changed.emit("ash")
	await _settle_twice()
	h._assert_hud("search finds by place and leader and keeps the field", field.has_focus()
		and _texts(sheet).contains("FOUND") and _all_meta(sheet, V.PLACE_ROW_META).size() == 1)
	await h._save("leaders_assign_search")
	field.text = "zzz"
	field.text_changed.emit("zzz")
	await h._settle()
	h._assert_hud("...or says there is nothing by that name", _texts(sheet).contains("NOTHING BY THAT NAME"))
	field.release_focus()
	_press(_all_meta(sheet, V.CLOSE_META)[0])
	await h._settle()
	h._assert_hud("close puts the sheet away", not sheet.is_open())
	_controller().open_assign(3)
	await _settle_twice()
	h._assert_hud("a leader in a band post states it", _texts(sheet).contains("leads Stillmere band now"))
	_press(_by_meta(sheet, V.PLACE_ROW_META, LeaderRules.tribe_key(TRIBE_ID)))
	await _settle_twice()
	h._assert_hud("a stand-in keeps their band", _texts(sheet).contains("Orrin stays with Netherford band."))
	await h._save("leaders_assign_move")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	sheet._gui_input(click)
	h._assert_hud("a press on the scrim closes", not sheet.is_open())
	_controller().open_assign(3)
	h._assert_hud("Esc is claimed by the leader sheet", MAIN_SCRIPT.escape_claimant(false, false,
		false, false, false, false, false, h._hud.is_leader_sheet_open()) == MAIN_SCRIPT.ESC_LEADER_SHEET)
	h._hud.close_leader_sheet()

func _risen_event(id: int, name: String, place: String, band_id: int, seq: int,
		kind: String = "a Civic Leader") -> Dictionary:
	return {"kind": V.EVENT_ROSE, "tick": TICK, "seq": seq, "faction": 0,
		"label": "%s, %s, has risen in %s" % [name, kind, place],
		"detail": "leader=%d name=%s band=%d" % [id, name, band_id], "band": band_id}

## A stand-in button for the need saying `label`, carrying its words; pressing it opens the need. `null`
## where nothing needs it, news included.
func _orb_button(label: String) -> Button:
	for entry: Dictionary in Probe.entries(h._hud):
		if entry["need"] != null and String(entry["label"]).contains(label):
			var button: Button = entry["button"]
			button.text = "%s\n%s\n%s" % [entry["label"], entry["detail"], entry["jump"]]
			return button
	return null

func _orb() -> void:
	_publish(_leaders(true), _roster(true))
	h._hud._bandpanel.render_band(_band_row(_roster(true), STILL))
	h._hud.update_overlay(TURN, {})
	h._hud.ingest_command_events([_risen_event(8, "Corin", LONG_NAME, BARE, 901)])
	await _settle_twice()
	Probe.open(h._hud)
	await _settle_twice()
	var needed := _orb_button("Reedwater tribe needs a leader")
	var risen := _orb_button("Corin, Civic Leader")
	h._assert_hud("the orb asks for the tribe's leader", needed != null
		and _texts(needed).contains("Orrin takes over in 3 turns") and _texts(needed).contains("Choose…"))
	h._assert_hud("...and the leader who rose is news, no need", risen == null)
	await h._save("leaders_orb")
	needed.pressed.emit()
	await _settle_twice()
	h._assert_hud("Choose… opens the tribe's picker", _sheet().is_open()
		and _texts(_sheet()).contains("Who leads Reedwater tribe?"))
	_sheet().close()
func _events() -> void:
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_recent_count(5)
	dock.set_band_labels({str(STILL): "Stillmere"})
	dock.ingest_events([
		_risen_event(9, "Wen", "Ashfell", ASHE, 911),
		_risen_event(4, "Ivo", "Ashfell", ASHE, 914, "an Engineer"),
		_risen_event(10, "Rusk", "Ashfell", ASHE, 915, "a Religious Leader"),
		{"kind": V.EVENT_POSTED, "tick": TICK, "seq": 912, "faction": 0, "label": "Ivo now leads Band 8102",
			"detail": "leader=4 name=Ivo band=%d" % STILL, "band": STILL},
	])
	await _settle_twice()
	var text := _texts(dock)
	h._assert_hud("a risen line joins them to the pool (%s)" % text,
		text.contains("Wen, Civic Leader, has risen in Ashfell and joined the pool"))
	h._assert_hud("...whichever article the sim wrote",
		text.contains("Ivo, Engineer, has risen in Ashfell and joined the pool")
		and text.contains("Rusk, Religious Leader, has risen in Ashfell and joined the pool"))
	h._assert_hud("a posted line names the band", text.contains("Ivo now leads Stillmere"))
	h._assert_hud("...and prints no ids", not text.contains("leader="))
	await h._save("leaders_events")
	dock.queue_free()
	await h._settle()

## 110 places and 174 leaders.
func _stress_world() -> Array:
	var bands: Array = []
	var leaders: Array = []
	var next_band := 20000
	var next_leader := 500
	for t in range(STRESS_TRIBES):
		var tribe_name := (LONG_NAME if t == 0 else "Tribe%02d" % t) + " tribe"
		var members: Array = []
		for i in range(STRESS_TRIBE_BANDS):
			members.append(next_band + i)
		var tribe_leader := next_leader
		next_leader += 1
		leaders.append(_leader(tribe_leader, "Head%02d" % t, 40.0 + t, V.HOME_TRIBE, 100 + t, tribe_name,
			V.POST_TRIBE, 100 + t))
		for i in range(STRESS_TRIBE_BANDS):
			var band_name := LONG_NAME if i == 0 else "Camp%d-%d" % [t, i]
			var earned := i != STRESS_TRIBE_BANDS - 1
			var id := next_leader if earned else 0
			if earned:
				leaders.append(_leader(id, "Chief%03d" % id, float(id % 37), V.HOME_BAND, next_band, band_name,
					V.POST_BAND, next_band))
				next_leader += 1
			bands.append(_band(next_band, band_name, id, "Chief%03d" % id if earned else "", {"tribe_id": 100 + t,
				"tribe_name": tribe_name, "tribe_member_bands": members, "tribe_leader_id": tribe_leader,
				"tribe_leader_kind": 1, "tribe_leadership_practice": 3.0, "tribe_leadership_threshold": 20.0}))
			next_band += 1
	for i in range(STRESS_LONE_BANDS):
		var id := next_leader
		next_leader += 1
		leaders.append(_leader(id, "Chief%03d" % id, float(id % 41), V.HOME_BAND, next_band, "Lone%02d" % i,
			V.POST_BAND, next_band))
		bands.append(_band(next_band, "Lone%02d" % i, id, "Chief%03d" % id))
		next_band += 1
	while leaders.size() < STRESS_LEADERS:
		leaders.append(_leader(next_leader, "Free%03d" % next_leader, float(next_leader % 53), V.HOME_BAND,
			20000 + leaders.size() % 40, "Camp0-%d" % (1 + leaders.size() % 8)))
		next_leader += 1
	return [leaders, bands]

func _stress() -> void:
	var world := _stress_world()
	var leaders: Array = world[0]
	var bands: Array = world[1]
	_publish(leaders, bands)
	h._assert_hud("the stress world holds %d places" % STRESS_PLACES, _controller().places().size() == STRESS_PLACES)
	var started := Time.get_ticks_msec()
	_controller().open_picker(LeaderRules.tribe_key(100))
	var pick_ms := Time.get_ticks_msec() - started
	await _settle_twice()
	var sheet := _sheet()
	await _open_all()
	h._assert_hud("the picker lists %d leaders but the holder (%d ms)" % [STRESS_LEADERS, pick_ms],
		_all_meta(sheet, V.ROW_META).size() == STRESS_LEADERS - 1)
	h._assert_hud("...inside the window", _sheet_inside_window())
	var list_scroll: ScrollContainer = sheet._scroll
	h._assert_hud("...at the top, with nobody chosen", sheet.pick() == V.NO_LEADER and list_scroll.scroll_vertical == 0)
	h._assert_hud("holder row: its columns sit on the list's beside a scrollbar",
		list_scroll.get_v_scroll_bar().visible and _columns_match(sheet, 4))
	var holder_y := _holder(sheet).get_global_rect().position.y
	await h._save("leaders_picker_174")
	list_scroll.scroll_vertical = int(list_scroll.get_v_scroll_bar().max_value)
	await _settle_twice()
	h._assert_hud("holder row: it stays put while the list scrolls", list_scroll.scroll_vertical > 0
		and is_equal_approx(_holder(sheet).get_global_rect().position.y, holder_y))
	sheet.close()
	started = Time.get_ticks_msec()
	_controller().open_assign(int(leaders[leaders.size() - 1]["id"]))
	var assign_ms := Time.get_ticks_msec() - started
	await _settle_twice()
	h._assert_hud("the assign panel builds only its sections and closed groups (%d rows, %d ms)"
		% [_all_meta(sheet, V.PLACE_ROW_META).size(), assign_ms],
		_all_meta(sheet, V.PLACE_ROW_META).size() <= STRESS_LONE_BANDS + V.HELP_MOST_COUNT)
	_press(_by_meta(sheet, V.GROUP_ROW_META, LeaderRules.tribe_key(100)))
	await _settle_twice()
	var scroll: ScrollContainer = sheet.find_children("*", "ScrollContainer", true, false)[0]
	var row := _by_meta(sheet, V.PLACE_ROW_META, LeaderRules.band_key(20000)) as Control
	scroll.ensure_control_visible(row)
	await _settle_twice()
	h._assert_hud("a long name stays inside its row", _sheet_inside_window()
		and row.get_global_rect().size.x <= scroll.get_global_rect().size.x)
	await h._save("leaders_assign_110")
	sheet.close()
	h._hud._bandpanel.render_faction()
	_panel.set_active_tab(BandCityPanel.ZONE_LEADERS)
	await _settle_twice()
	h._assert_hud("the tab lists all %d" % STRESS_LEADERS, _all_meta(_panel, V.TAB_ROW_META).size() == STRESS_LEADERS)
	await h._save("leaders_tab_174")

## The sheet in a 3840x1050 viewport: capped width, centred.
func _ultrawide() -> void:
	var viewport := SubViewport.new()
	viewport.size = WIDE_SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	h.add_child(viewport)
	_publish(_leaders(false), _roster(false))
	for mode in ["pick", "assign"]:
		var sheet := LeaderSheet.new()
		viewport.add_child(sheet)
		sheet.set_world(0, _controller().leaders(), _controller().places())
		if mode == "pick":
			sheet.open_pick(LeaderRules.tribe_key(TRIBE_ID))
		else:
			sheet.open_assign(2)
		await _settle_twice()
		var card: Control = sheet.find_children("*", "PanelContainer", true, false)[0]
		var rect := card.get_global_rect()
		h._assert_hud("3840x1050 %s: capped and centred (%s)" % [mode, str(rect)],
			is_equal_approx(rect.size.x, V.SHEET_WIDTH) and absf(rect.get_center().x - WIDE_SIZE.x * 0.5) <= 1.0
			and rect.size.y <= WIDE_SIZE.y)
		if mode == "pick":
			h._assert_hud("3840x1050 pick: the holder row's columns sit on the list's", _columns_match(sheet, 4))
		RenderingServer.force_draw()
		await h.get_tree().process_frame
		var image := viewport.get_texture().get_image()
		h._assert_hud("3840x1050 %s: frame written" % mode, image != null
			and image.save_png("%s/leaders_wide_%s.png" % [h.OUT_DIR, mode]) == OK)
		sheet.queue_free()
		await h.get_tree().process_frame
	viewport.queue_free()

# ---- army leaders and headquarters (#956) -----------------------------------------------------------------------

var _asks: Array = []
var _army: Array = []
var _army_leaders: Array = []
var _orders: Array = []

func _send_query(request_id: int, ask: Dictionary) -> bool:
	_asks.append([request_id, ask])
	return true

## Answer every `command_range` question asked so far.
func _answer_ranges(no_way: bool = false) -> void:
	var replies: Array = []
	for entry in _asks:
		var reply: Dictionary = Lead.answer(_army, entry[1])
		reply["no_way"] = no_way
		reply["request_id"] = entry[0]
		replies.append(reply)
	_asks.clear()
	h._hud.forecast_query().deliver(replies)
	await _settle_twice()

func _army_bands() -> Array:
	var tribe := {"tribe_id": ArmyFx.TRIBE_ID, "tribe_name": "Reed", "tribe_member_bands": [Lead.CAMP_A, Lead.CAMP_B]}
	var a := tribe.duplicate()
	a.merge({"current_x": Lead.CAMP_HEX_A.x, "current_y": Lead.CAMP_HEX_A.y})
	var b := tribe.duplicate()
	b.merge({"current_x": Lead.CAMP_HEX_B.x, "current_y": Lead.CAMP_HEX_B.y})
	return [_band(Lead.CAMP_A, "Pinewold", 0, "", a), _band(Lead.CAMP_B, "Thornbury", 0, "", b)]

func _publish_army(units: Array, leaders: Array) -> void:
	_army = units
	_army_leaders = leaders
	h._hud.update_leaders(leaders)
	h._hud.update_army(units)
	await _settle_twice()

func _oob() -> OrderOfBattleController:
	return h._hud.order_of_battle()

func _find_named(node_name: String) -> Node:
	var view := _oob().view_node()
	return view.detail().find_child(node_name, true, false) if view != null and view.detail() != null else null

## A guard of one Platoon: a Squad-and-headquarters world with one leader in the pool.
func _guard_world() -> Array:
	var units := Lead.tree(1, [3])
	var leaders: Array = []
	var squads := Lead.ids_at(units, 0)
	Lead.post(units, leaders, squads[1], 14.0)
	Lead.post(units, leaders, 0, 20.0, squads[0])
	Lead.wire_helpers(units)
	return [units, leaders]

## Two Companies under a Battalion: leaders, a marching Platoon, one outlying camp, a lost leader.
func _city_world() -> Array:
	var units := Lead.tree(3, [3, 2, 2])
	var leaders: Array = []
	var battalion: int = Lead.ids_at(units, 3)[0]
	var companies := Lead.ids_at(units, 2)
	var platoons := Lead.ids_at(units, 1)
	var squads := Lead.ids_at(units, 0)
	Lead.post(units, leaders, battalion, 31.0)
	Lead.post(units, leaders, companies[0], 22.0)
	Lead.post(units, leaders, platoons[0], 16.0)
	Lead.post(units, leaders, platoons[2], 12.0)
	Lead.post(units, leaders, squads[0], 9.0)
	Lead.post(units, leaders, 0, 18.0, platoons[1])
	Lead.post(units, leaders, 0, 7.0, squads[2])
	Lead.move_tree(units, platoons[1], Lead.FIELD_HEX, true)
	Lead.move_tree(units, squads[squads.size() - 1], Lead.CAMP_HEX_B, false)
	for unit in units:
		if int(unit["id"]) == companies[1]:
			unit["lost_leader"] = true
	Lead.wire_helpers(units, {battalion: {squads[squads.size() - 1]: "fading", squads[squads.size() - 2]: "out",
		squads[0]: "fading", companies[1]: "out"}})
	return [units, leaders]

func _army_screens() -> void:
	h._hud.forecast_query().set_sender(_send_query)
	if not h._hud.unit_order_requested.is_connected(_record_order):
		h._hud.unit_order_requested.connect(_record_order)
		h._hud.leader_command_requested.connect(_record_order)
	_panel.visible = false
	h._hud.update_band_alerts(_army_bands())
	await _guard_frames()
	await _city_frames()
	await _level_frames()
	await _map_frames()
	await _feed_frames()
	_oob().close()
	_oob().map_view_controller().close()
	h._hud.forecast_query().set_sender(Callable())
	h._hud.update_army([])
	h._hud.update_leaders([])
	_panel.visible = true
	await _settle_twice()

func _record_order(payload: Dictionary) -> void:
	_orders.append(payload)

func _guard_frames() -> void:
	var world := _guard_world()
	await _publish_army(world[0], world[1])
	var squads := Lead.ids_at(world[0], 0)
	var platoon: int = Lead.ids_at(world[0], 1)[0]
	_oob().open_view(squads[1])
	await _settle_twice()
	h._assert_hud("army: a led Squad shows its leader, percent and helper", _texts(_oob().view_node().detail())
		.contains("Harn Oakfist") and _find_named(V.HELPERS_NAME) != null and _find_named("LeaderCard") == null)
	await h._save("leaders_army_squad")
	await _squad_help(world[0], squads[1])
	_assert_groups("a Squad")
	h._assert_hud("groups: help is inside Leadership, Garrison and Show on the map inside Location",
		_inside(V.BLOCK_NAME, V.HELPERS_NAME) and _inside(V.HQ_BLOCK_NAME, HudArmyVocab.STATION_BUTTON_NAME)
		and _inside(V.HQ_BLOCK_NAME, V.SWAP_NAME))
	_assert_place("Garrisoned at Pinewold")
	await _empty_squad(world, squads[1])
	await _unit_holder_row(squads[1])
	await _unit_leader_details(squads[1])
	_oob().select_unit(platoon)
	await _settle_twice()
	h._assert_hud("army: a headquarters with no leader says so and names no range",
		_texts(_oob().view_node().detail()).contains(V.HQ_NO_LEADER_SUB) and _find_named(V.RANGE_NAME) == null)
	await h._save("leaders_army_headquarters_empty")
	_assert_groups("a headquarters")
	h._assert_hud("groups: its count at headquarters is with the soldiers, its units below with its leadership",
		_inside(V.SOLDIERS_CARD_NAME, "SoldierSub") and _inside(V.BLOCK_NAME, V.UNITS_BELOW_NAME))
	_assert_place("Headquarters at Pinewold")
	_controller().open_picker(LeaderRules.unit_key(platoon))
	await _settle_twice()
	h._assert_hud("picker: a unit opens with nobody chosen", _sheet().is_open() and _sheet_apply().disabled)
	_press(_by_meta(_sheet(), V.ROW_META, 2))
	await _settle_twice()
	await _answer_ranges()
	h._assert_hud("picker: the footer states the asked range", _texts(_sheet()).contains("Command range 4 hexes:"))
	await h._save("leaders_army_picker")
	_sheet_apply().pressed.emit()
	h._assert_hud("picker: the command names the unit",
		not _orders.is_empty() and Main_line(_orders[-1]) == "assign_leader 0 2 unit=%d" % platoon)
	_controller().open_assign(2)
	await _settle_twice()
	h._assert_hud("assign: units are offered under EVERY ARMY", _texts(_sheet()).contains(V.CAP_EVERY_ARMY))
	_press(_by_meta(_sheet(), V.PLACE_ROW_META, LeaderRules.unit_key(platoon)))
	await _settle_twice()
	await _answer_ranges()
	await h._save("leaders_army_assign")
	_sheet().close()

## A led unit's picker: the holder's row with experience, through a search and every filter.
func _unit_holder_row(squad: int) -> void:
	_controller().open_picker(LeaderRules.unit_key(squad))
	await _settle_twice()
	var sheet := _sheet()
	h._assert_hud("holder row: a unit's leader, with experience, nobody chosen", _holder(sheet) != null
		and _texts(_holder(sheet)).contains(V.EXPERIENCE_WORD) and sheet.pick() == V.NO_LEADER
		and _columns_match(sheet, 3))
	await h._save("leaders_holder_unit")
	var search: LineEdit = _all_meta(sheet, V.SEARCH_META)[0]
	search.text_changed.emit("a")
	await _settle_twice()
	h._assert_hud("sections: a search opens every section with a match", not _sections(sheet).is_empty()
		and _sections(sheet).all(func(section): return section[1]))
	search.text_changed.emit("nobody at all")
	await h._settle()
	h._assert_hud("holder row: a search never hides it", _holder(sheet) != null
		and _all_meta(sheet, V.ROW_META).is_empty())
	sheet.close()

## The named groups of the column, top to bottom.
func _assert_groups(what: String) -> void:
	var tops: Array = []
	for node_name in [V.BLOCK_NAME, V.SOLDIERS_CARD_NAME, V.HQ_BLOCK_NAME]:
		var group := _find_named(node_name) as Control
		tops.append(group.global_position.y if group != null else -INF)
	var tabs := _oob().view_node().find_child("UnitTabs", true, false) as Control
	h._assert_hud("groups: %s reads the tabs, then Leadership, Soldiers, Location (%s)" % [what, str(tops)],
		tabs != null and tops[0] > tabs.global_position.y and tops[1] > tops[0] and tops[2] > tops[1])

func _inside(group: String, node_name: String) -> bool:
	var found := _find_named(node_name)
	return found != null and _find_named(group).is_ancestor_of(found)

## The place is one line, and no status line says it again.
func _assert_place(words: String) -> void:
	var line := _find_named(HudArmyVocab.STATION_AT_NAME) as Label
	h._assert_hud("groups: the place is named once (%s)" % (line.text if line != null else "none"),
		line != null and line.text == words and _find_named(HudArmyVocab.STATUS_NAME) == null)

func _empty_squad(world: Array, squad: int) -> void:
	var units: Array = (world[0] as Array).duplicate(true)
	var unit: Dictionary = ArmyTree.index(units)[squad]
	unit["warriors"] = 0
	unit["soldiers_want"] = 6
	await _publish_army(units, world[1])
	h._assert_hud("groups: an empty Squad's fill bar is with its soldiers",
		_inside(V.SOLDIERS_CARD_NAME, HudArmyVocab.FILL_BAR_NAME))
	await h._save("leaders_army_squad_empty")
	await _publish_army(world[0], world[1])

## The marching Platoon: its status is its place.
func _marching(units: Array) -> void:
	_oob().select_unit(int(Lead.ids_at(units, 1)[1]))
	await _settle_twice()
	var bound := _find_named(HudArmyVocab.STATION_AT_NAME) as Label
	h._assert_hud("groups: a marching unit's Location says where it is bound and who is out (%s)"
		% (bound.text if bound != null else "none"), bound != null and bound.text == "Marching on Cinderford"
		and _inside(V.HQ_BLOCK_NAME, HudArmyVocab.STATUS_NAME)
		and _inside(V.HQ_BLOCK_NAME, UnitDetailView.SUPPLY_ROW_NAME) and _find_named("StatusLine") == null)
	await h._save("leaders_army_marching")

## At the player's window height: the Leadership card of the headquarters with the most units below, and whether
## Soldiers is still on screen under it.
func _column_at_player_height(units: Array) -> void:
	var most := 0
	var most_units := -1
	for unit in units:
		var below := ArmyTree.children_of(units, int(unit["id"])).size()
		if ArmyLeadership.has_hq(unit) and int(unit["leader_id"]) != 0 and below > most_units:
			most = int(unit["id"])
			most_units = below
	h._canvas_size = PLAYER_HEIGHT_SIZE
	await h._ensure_canvas()
	_oob().select_unit(most)
	await _settle_twice()
	var leadership := _find_named(V.BLOCK_NAME) as Control
	var soldiers := _find_named(V.SOLDIERS_CARD_NAME) as Control
	var scroll := _oob().view_node().find_child("DetailScroll", true, false) as ScrollContainer
	scroll.scroll_vertical = 0
	await _settle_twice()
	print("leaders: %d units below, Leadership %d px, Soldiers ends %d, column ends %d, window %s" % [most_units,
		int(leadership.size.y), int(soldiers.get_global_rect().end.y), int(scroll.get_global_rect().end.y),
		str(h.get_window().size)])
	var strip: Rect2 = h._hud.stage().strip().get_global_rect()
	var card: Rect2 = _oob().view_node().card().get_global_rect()
	h._assert_hud("3840x1050: the stage strip is as wide as the card and sits over it (strip %s, card %s)" % [strip, card],
		h._hud.stage().stage_rect().size.x > HudStageVocab.STRIP_MAX_WIDTH
		and is_equal_approx(strip.size.x, HudStageVocab.STRIP_MAX_WIDTH) and absf(card.size.x - strip.size.x) <= 1.0
		and absf(strip.position.x - card.position.x) <= 1.0)
	await h._save("leaders_army_headquarters_1050")
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	await _settle_twice()

## The help block of a Squad under its own leader.
func _squad_help(units: Array, squad: int) -> void:
	var help := _find_named(V.HELPERS_NAME) as Control
	var percent := V.PERCENT_FORMAT % roundi(float(ArmyTree.index(units)[squad]["help_percent"]))
	h._assert_hud("help: titled, with its figure (%s)" % _texts(help),
		_texts(help).begins_with("HELP IN BATTLE | %s" % percent))
	var row := help.find_child("Helper_%d" % squad, false, false) as Control
	var name := String(_army_leaders[0]["name"])
	h._assert_hud("help: the own leader's row is name over what they lead",
		row != null and _texts(row) == "%s | Leads this Squad | %s" % [name, percent])
	h._assert_hud("details: the door leaves the leader's name at its own size",
		(_find_named("LeaderName") as Label).get_theme_font_size("font_size") == HudBattleVocab.CARD_ROW_FONT_SIZE)
	h._assert_hud("help: no bar in a helper row", row.find_children("*", "ColorRect", true, false).is_empty())
	h._assert_hud("help: the row and the title hover",
		await _hover_tip(row) == "Grows as %s gains experience" % name
		and await _hover_tip(help.get_child(0)) == V.HELP_TIP_FORMAT % "Squad")
	h._assert_hud("help: the unit counts toward a Military Leader",
		_texts(_oob().view_node().detail()).contains("NEXT MILITARY LEADER"))

## A Squad helped from a headquarters stationed away, too far for the full help.
func _other_help(units: Array) -> void:
	var squads := Lead.ids_at(units, 0)
	var far: int = squads[squads.size() - 1]
	var battalion: int = Lead.ids_at(units, 3)[0]
	_oob().select_unit(far)
	await _settle_twice()
	var help := _find_named(V.HELPERS_NAME) as Control
	var row := help.find_child("Helper_%d" % battalion, false, false) as Control
	var title := row.find_child("HelperTitle", true, false) as Label
	var sub := row.find_child("HelperSub", true, false) as Label
	h._assert_hud("help: another unit's row says who, how far and what they lead (%s / %s)" % [title.text, sub.text],
		title.text.contains(" hexes away") and title.text.ends_with(V.HELPER_OUT)
		and title.get_theme_color("font_color") == HudStyle.WARN
		and sub.text == "Leads %s" % _unit_name(battalion))
	await h._save("leaders_army_squad_helpers")
	var tip := await _hover_tip(row)
	h._assert_hud("help: its hover states the headquarters' range (%s)" % tip,
		tip.contains("Full within 9 hexes of their headquarters, less further out."))
	_oob().select_unit(battalion)
	await _settle_twice()

## A led headquarters whose people are gone: it is the problem, and nothing under it is called too far.
func _empty_headquarters(units: Array, battalion: int) -> void:
	var top: Dictionary = ArmyTree.index(units)[battalion]
	var people := int(top["hq_people"])
	var kept: Array = []
	for unit in units:
		for row in unit.get("helpers", []):
			if int(row["unit"]) == battalion:
				kept.append([row, row["reach"]])
				row["reach"] = ArmyLeadership.REACH_OUT
	top["hq_people"] = 0
	_oob().select_unit(battalion)
	await _settle_twice()
	var found := ArmyLeadership.problems(units, 0)
	var empty := found.filter(func(p): return p[ArmyLeadership.PROBLEM_TYPE] == V.PROBLEM_EMPTY)
	h._assert_hud("empty headquarters: it is one problem, on the headquarters itself",
		empty.size() == 1 and ArmyTree.id_of(empty[0][ArmyLeadership.PROBLEM_UNIT]) == battalion)
	var only_it: Array = units.filter(func(u):
		var above := ArmyLeadership.rows_above(u)
		return ArmyTree.holds_soldiers(u) and not above.is_empty() \
			and above.all(func(row): return int(row["unit"]) == battalion))
	h._assert_hud("empty headquarters: no Squad under it alone is out of command range (%d)" % only_it.size(),
		only_it.all(func(u): return not ArmyLeadership.is_out_of_range(u, ArmyTree.index(units))))
	var block := _texts(_find_named(V.RANGE_NAME))
	h._assert_hud("empty headquarters: the range says nobody is there (%s)" % block,
		block.contains(V.RANGE_EMPTY) and not block.contains("too far"))
	var box := _oob().view_node().find_child(HudArmyVocab.CHART_BOX_NODE_FORMAT % battalion, true, false)
	h._assert_hud("empty headquarters: its box says so", _texts(box).contains(V.BOX_EMPTY))
	await h._save("leaders_army_empty_headquarters")
	var squads := Lead.ids_at(units, 0)
	_oob().select_unit(squads[squads.size() - 1])
	await _settle_twice()
	var title := _find_named(V.HELPERS_NAME).find_child("Helper_%d" % battalion, false, false) \
		.find_child("HelperTitle", true, false) as Label
	h._assert_hud("empty headquarters: a Squad's helper row says nobody is there (%s)" % title.text,
		title.text.ends_with(V.HELPER_EMPTY))
	top["hq_people"] = people
	for pair in kept:
		pair[0]["reach"] = pair[1]
	_oob().select_unit(battalion)
	await _settle_twice()

func Main_line(payload: Dictionary) -> String:
	if payload.has(HudArmyVocab.VERB_KEY):
		return String(MAIN_SCRIPT.format_unit_order(payload).get("line", ""))
	return String(MAIN_SCRIPT.format_leader_command(payload).get("line", ""))

func _orders_line(unit: Dictionary, own: bool, from: int) -> String:
	unit["own_orders"] = own
	unit["orders_from"] = from
	_oob().select_unit(int(unit["id"]))
	_oob().select_tab(HudArmyVocab.TAB_ORDERS)
	await _settle_twice()
	var line := _find_named("OrdersSource") as Label
	return line.text if line != null else ""

## Whose orders a unit goes by, on the Orders tab.
func _orders_givers(units: Array, battalion: int) -> void:
	var by_id := ArmyTree.index(units)
	var root := int(units[0]["id"])
	var names := func(id: int) -> String: return String((by_id[id] as Dictionary)["leader"])
	var top: Dictionary = by_id[battalion]
	h._assert_hud("orders: the people's orders are given by the guard's leader",
		await _orders_line(top, false, root) == HudArmyVocab.ORDERS_OF_FORMAT % names.call(battalion)
		and _find_named("OrdersFace") != null)
	var company: Dictionary = by_id[Lead.ids_at(units, 2)[0]]
	h._assert_hud("orders: a unit that follows names the leader above, not its own",
		await _orders_line(company, false, battalion) == HudArmyVocab.ORDERS_OF_FORMAT % names.call(battalion))
	await h._save("leaders_army_orders")
	h._assert_hud("orders: a unit with its own names its own leader",
		await _orders_line(company, true, int(company["id"])) == HudArmyVocab.ORDERS_OF_FORMAT % names.call(int(company["id"])))
	var bare: Dictionary = by_id[Lead.ids_at(units, 2)[1]]
	h._assert_hud("orders: with no leader the unit is named beside its symbol",
		await _orders_line(bare, true, int(bare["id"])) == HudArmyVocab.ORDERS_OF_FORMAT % _unit_name(int(bare["id"]))
		and _find_named("OrdersFace") == null)
	_oob().select_tab(HudArmyVocab.TAB_UNIT)
	_oob().select_unit(battalion)
	await _settle_twice()

func _chart_range(id: int) -> String:
	var box := _oob().view_node().find_child(HudArmyVocab.CHART_BOX_NODE_FORMAT % id, true, false)
	var mark := box.find_child(HudArmyVocab.BOX_RANGE_MARK_NAME, true, false) as ArmyBox.RangeMark if box != null else null
	return mark.state if mark != null else ""

## The chart's range marks: none on the top headquarters, one on every unit under a leader, headquarters included.
func _range_marks(units: Array, battalion: int) -> void:
	var companies := Lead.ids_at(units, 2)
	h._assert_hud("range mark: the top headquarters has none", _chart_range(battalion) == "")
	h._assert_hud("range mark: a headquarters in range of the one above it is full",
		_chart_range(companies[0]) == ArmyLeadership.RANGE_ALL)
	h._assert_hud("range mark: a headquarters out of range of the one above it is empty",
		_chart_range(companies[1]) == ArmyLeadership.RANGE_NONE)
	var squad: Dictionary = ArmyTree.index(units)[Lead.ids_at(units, 0)[0]]
	h._assert_hud("range mark: a Squad only some leaders reach whole is part filled",
		ArmyLeadership.range_state(squad) == ArmyLeadership.RANGE_SOME)
	var box := _oob().view_node().find_child(HudArmyVocab.CHART_BOX_NODE_FORMAT % companies[1], true, false) as Control
	var chart := box.get_parent().get_parent() as Control
	h._assert_hud("range mark: hovering the box names the leader and how far their full help goes",
		chart._get_tooltip(chart.get_global_transform().affine_inverse() * box.get_global_rect().get_center())
			.contains("full help within"))

func _city_frames() -> void:
	var world := _city_world()
	await _publish_army(world[0], world[1])
	var units: Array = world[0]
	var battalion: int = Lead.ids_at(units, 3)[0]
	var companies := Lead.ids_at(units, 2)
	_oob().open_view(battalion)
	await _settle_twice()
	h._assert_hud("army: a led headquarters shows its range and the split of its Squads",
		_find_named(V.RANGE_NAME) != null and _texts(_oob().view_node().detail()).contains("too far"))
	await h._save("leaders_army_city")
	_range_marks(units, battalion)
	await _orders_givers(units, battalion)
	var auto_fill := _find_named(V.AUTO_FILL_NAME) as Control
	h._assert_hud("army: Auto-fill leaders stands under the units it covers", auto_fill != null
		and auto_fill.get_global_rect().position.y >= (_find_named(V.UNITS_BELOW_NAME) as Control).get_global_rect().end.y)
	var range_block := _find_named(V.RANGE_NAME) as Control
	h._assert_hud("range: titled, with its figure", _texts(range_block).begins_with("COMMAND RANGE | 9 hexes"))
	h._assert_hud("range: the title and the split bar hover to what it means",
		await _hover_tip(range_block.get_child(0)) == V.RANGE_TIP
		and await _hover_tip(range_block.find_child("RangeSplit", false, false)) == V.RANGE_TIP)
	await _other_help(units)
	await _empty_headquarters(units, battalion)
	h._assert_hud("groups: the range and the units below are inside Leadership",
		_inside(V.BLOCK_NAME, V.RANGE_NAME) and _inside(V.BLOCK_NAME, V.UNITS_BELOW_NAME))
	await _marching(units)
	await _column_at_player_height(units)
	_oob().step_problem(1)
	await _settle_twice()
	await h._save("leaders_army_problem")
	var close := _oob().view_node().find_child("Close", true, false) as Control
	h._assert_hud("army: a named problem never pushes Close off the top bar",
		_oob().view_node().card().get_global_rect().encloses(close.get_global_rect()))
	var guarded: Dictionary = ArmyTree.index(units)[battalion]
	guarded["hq_enemy_near"] = true
	guarded["hq_enemy_distance"] = 2
	_oob().select_tab(HudArmyVocab.TAB_UNIT)
	_oob().select_unit(battalion)
	await _settle_twice()
	h._assert_hud("army: an enemy near a guarded headquarters is stated, not alarmed",
		_texts(_oob().view_node().detail()).contains("Enemy 2 hexes away")
		and not _texts(_oob().view_node().detail()).contains("to guard it"))
	guarded["hq_enemy_near"] = false
	guarded["hq_enemy_distance"] = 0
	_oob().select_unit(battalion)
	await _settle_twice()
	# Station: the headquarters alone, then the whole unit.
	_press(_find_named(HudArmyVocab.STATION_BUTTON_NAME))
	await _settle_twice()
	await _answer_ranges()
	h._assert_hud("station: the camps and the units it can stand with are listed",
		_sheet().is_open() and _texts(_sheet()).contains(V.STATION_CAP_CAMPS)
		and _texts(_sheet()).contains(V.STATION_CAP_UNITS) and _texts(_sheet()).contains("in range"))
	_press(_by_meta(_sheet(), V.STATION_ROW_META, {"band": Lead.CAMP_B}))
	await _settle_twice()
	await h._save("leaders_army_station")
	_sheet_apply().pressed.emit()
	h._assert_hud("station: headquarters only sends unit_headquarters band=",
		Main_line(_orders[-1]) == "unit_headquarters 0 %d band=%d" % [battalion, Lead.CAMP_B])
	_controller().open_fill(battalion)
	await _settle_twice()
	var placed := _all_meta(_sheet(), V.FILL_ROW_META).size()
	h._assert_hud("fill: the free Military Leaders are offered the empty posts", placed == 2)
	await h._save("leaders_army_fill")
	var before := _orders.size()
	_sheet_apply().pressed.emit()
	h._assert_hud("fill: one assign_leader per pair", _orders.size() - before == placed)
	Probe.open(h._hud)
	await _settle_twice()
	h._assert_hud("orb: the lost leader is listed with Choose",
		_orb_button(V.ORB_LOST_FORMAT % _unit_name(companies[1])) != null)
	await h._save("leaders_army_orb")
	Probe.close(h._hud)
	await _lost_row_turns(units, world[1], companies[1])
	await _unfilled_and_exposed_needs(units, world[1], companies)
	_controller().open_picker(LeaderRules.unit_key(companies[1]))
	await _settle_twice()
	await h._save("leaders_army_picker_company")
	_sheet().close()

## A lost leader is said on the turn it happens, then only while a Military Leader is free to take the post.
func _lost_row_turns(units: Array, leaders: Array, company: int) -> void:
	var label := V.ORB_LOST_FORMAT % _unit_name(company)
	var none_free := leaders.filter(func(leader: Dictionary) -> bool: return ArmyLeadership.free_military([leader]).is_empty())
	h._assert_hud("orb: the fixture has free Military Leaders to take away", none_free.size() < leaders.size())
	var unit: Dictionary = ArmyTree.index(units)[company]
	unit["lost_leader"] = false
	await _publish_army(units, none_free)
	h._hud.update_overlay(TURN + 1, {})
	unit["lost_leader"] = true
	await _publish_army(units, none_free)
	h._assert_hud("orb: the lost leader is said on the turn it happens, with nobody free", _needs_row(label))
	h._hud.update_overlay(TURN + 2, {})
	h._assert_hud("orb: and not again the turn after", not _needs_row(label))
	await _publish_army(units, leaders)
	h._assert_hud("orb: it is back once a Military Leader is free", _needs_row(label))
	h._hud.update_overlay(TURN + 3, {})
	h._assert_hud("orb: and stays while one is", _needs_row(label))

## A headquarters nobody was ever posted to and one the enemy stands near: each a need that says so, and its
## link goes to the unit's post or to the move order.
func _unfilled_and_exposed_needs(units: Array, leaders: Array, companies: Array) -> void:
	var list: Array = units.duplicate(true)
	var by_id := ArmyTree.index(list)
	var bare: Dictionary = by_id[companies[0]]
	bare.merge({"leader_id": V.NO_LEADER, "lost_leader": false, "has_headquarters": true,
		"kind": HudArmyVocab.KIND_GUARD, "status": "home"}, true)
	var near: Dictionary = by_id[companies[1]]
	near.merge({"leader_id": int((leaders[0] as Dictionary)["id"]), "lost_leader": false, "hq_exposed": true,
		"hq_enemy_distance": 2}, true)
	await _publish_army(list, leaders)
	Probe.open(h._hud)
	await _settle_twice()
	var controller := _controller()
	var asked: Array = []
	var unit_asked := func(id: int) -> void: asked.append(["unit", id])
	var move_asked := func(id: int) -> void: asked.append(["move", id])
	controller.unit_requested.connect(unit_asked)
	controller.move_requested.connect(move_asked)
	var none := _orb_button(V.ORB_EMPTY_FORMAT % _unit_name(companies[0]))
	h._assert_hud("needs: a headquarters nobody was posted to waits, `When you like`",
		none != null and _group_of(V.ORB_EMPTY_FORMAT % _unit_name(companies[0])) == NeedV.Group.WHEN_YOU_LIKE)
	if none != null:
		none.pressed.emit()
		await _settle_twice()
	h._assert_hud("…and its link opens that unit (%s)" % str(asked), asked.has(["unit", companies[0]]))
	_sheet().close()
	Probe.open(h._hud)
	await _settle_twice()
	var exposed_title := V.headquarters_name(_unit_name(companies[1]))
	var exposed := _orb_button(exposed_title)
	h._assert_hud("needs: a headquarters with the enemy near stands `In danger`",
		exposed != null and _group_of(exposed_title) == NeedV.Group.DANGER)
	asked.clear()
	if exposed != null:
		exposed.pressed.emit()
		await _settle_twice()
	h._assert_hud("…and its link starts the move (%s)" % str(asked), asked == [["move", companies[1]]])
	controller.unit_requested.disconnect(unit_asked)
	controller.move_requested.disconnect(move_asked)
	h._hud._targeting.cancel_active_targeting()
	h._hud.order_of_battle().close()
	Probe.close(h._hud)
	await _publish_army(units, leaders)

func _group_of(title: String) -> int:
	for entry: Dictionary in Probe.entries(h._hud):
		if entry["need"] != null and String(entry["label"]).contains(title):
			return entry["need"].group
	return -1

func _needs_row(label: String) -> bool:
	return _controller().needed_rows().any(func(row: Dictionary) -> bool: return String(row["label"]) == label)

## An Army: every level, 128 Squads; and the same at 3840x1050.
func _level_frames() -> void:
	var units := Lead.tree(7, [2, 2, 2, 2, 2, 2, 2])
	var leaders: Array = []
	for level in range(8):
		Lead.post(units, leaders, Lead.ids_at(units, level)[0], 30.0 - level)
	for n in range(6):
		Lead.post(units, leaders, 0, 25.0 - n, Lead.ids_at(units, 0)[n])
	Lead.wire_helpers(units)
	await _publish_army(units, leaders)
	_oob().open_view(Lead.ids_at(units, 7)[0])
	await _settle_twice()
	var chart: ArmyChart = _oob().view_node().chart()
	chart.fit()
	await _settle_twice()
	await h._save("leaders_army_nation")
	# The first of each level, unfolded: the whole size row.
	_oob().open_view(Lead.ids_at(units, 0)[0])
	await _settle_twice()
	await h._save("leaders_army_levels")
	var marks: Array = []
	for level in range(8):
		marks.append(ArmyTree.level_mark(level))
	h._assert_hud("marks: the NATO row for levels 0..7", marks == HudArmyVocab.LEVEL_MARKS and marks.size() == 8)
	_controller().open_assign(leaders.size())
	await _settle_twice()
	h._assert_hud("assign: 255 units stay behind closed armies",
		_all_meta(_sheet(), V.PLACE_ROW_META).size() <= V.HELP_MOST_COUNT + Lead.ids_at(units, 7).size() + _army_bands().size())
	await h._save("leaders_army_assign_nation")
	_sheet().close()

## The card on the map, and the move pick.
func _map_frames() -> void:
	var world := _city_world()
	await _publish_army(world[0], world[1])
	var battalion: int = Lead.ids_at(world[0], 3)[0]
	var models: Array = []
	var record := func(model: Dictionary) -> void: models.append(model)
	h._hud.command_range_changed.connect(record)
	# The map's half of the jump: the asked hex becomes the selected tile.
	var asked: Array = []
	var go := func(x: int, y: int) -> void:
		asked.append(Vector2i(x, y))
		h._hud.show_tile_selection({"x": x, "y": y, "terrain_label": "Prairie Steppe"})
	h._hud.alert_focus_requested.connect(go)
	_oob().open_view(battalion)
	await _settle_twice()
	_press(_find_named(V.SWAP_NAME))
	await _settle_twice()
	await _answer_ranges()
	h._hud.alert_focus_requested.disconnect(go)
	var selection: HudSelectionState = h._hud._selection
	h._assert_hud("map: Show on the map goes to the headquarters' hex and lights the army there (%s)" % [asked],
		asked == [ArmyLeadership.hex_of(ArmyTree.index(world[0])[battalion])] and selection.has_army()
		and String(selection.army()["side"]) == HudArmyVocab.SIDE_OWN
		and _oob().map_view_controller().unit_id() == battalion)
	var card := _oob().map_view_controller().card()
	h._assert_hud("map: Show on the map swaps to the card and draws the range", not _oob().is_open()
		and card != null and card.is_visible_in_tree() and not models.is_empty()
		and not (models[-1].get("full", []) as Array).is_empty()
		and not (models[-1].get("amber", []) as Array).is_empty())
	await h._save("leaders_army_map_card")
	_press(card.find_child(V.MOVE_NAME, true, false))
	await _settle_twice()
	var targeting: TargetingController = h._hud._targeting
	targeting.note_hover({"x": Lead.CAMP_HEX_B.x, "y": Lead.CAMP_HEX_B.y, "tags_mask": 0})
	await h.get_tree().create_timer(0.3, true, false, true).timeout
	await _answer_ranges()
	h._assert_hud("move: the banner names the headquarters and the hovered range",
		targeting.banner_text().contains("headquarters go?") and targeting.banner_text().contains("in range"))
	await h._save("leaders_army_move")
	targeting.note_hover({"x": 13, "y": 13, "tags_mask": 0})
	await h.get_tree().create_timer(0.3, true, false, true).timeout
	await _answer_ranges(true)
	h._assert_hud("move: a hex with no way to it says so, and gives no walk",
		targeting.banner_text().contains(HudArmyVocab.NO_WAY_TEXT) and not targeting.banner_text().contains("away"))
	var mover := _oob().map_view_controller()
	mover.hover_move({"x": 1, "y": 1, "tags_mask": MapView.PASTURE_WATER_TAG})
	h._assert_hud("move: water is refused",
		mover.commit_move({TargetingController.PICK_TILE_KEY: Vector2i(1, 1)}) == V.MOVE_REFUSAL)
	mover.hover_move({"x": 12, "y": 12, "tags_mask": 0})
	mover.commit_move({TargetingController.PICK_TILE_KEY: Vector2i(12, 12)})
	h._assert_hud("move: the click sends unit_headquarters at=",
		Main_line(_orders[-1]) == "unit_headquarters 0 %d at=12,12" % battalion)
	targeting.disarm_verb_picks()
	mover.close()
	h._hud.command_range_changed.disconnect(record)

func _feed_frames() -> void:
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await _settle_twice()
	dock.ingest_events([
		{"tick": TICK, "kind": "leader_died", "faction": 0, "seq": 8001,
			"label": "Ilsa Dorne, who led 2nd Platoon, has died in battle",
			"detail": "hex=11,7 leader=4 name=Ilsa Dorne unit=8 unit_name=2nd Platoon"},
		{"tick": TICK, "kind": "headquarters_overrun", "faction": 0, "seq": 8002,
			"label": "The headquarters of 1st Company is overrun",
			"detail": "side=owner unit=3 unit_name=1st Company people=3 hex=14,10"},
		{"tick": TICK, "kind": "headquarters_overrun", "faction": 0, "seq": 8003,
			"label": "The enemy headquarters of Ashen Host is overrun",
			"detail": "side=attacker unit=900 unit_name=Ashen Host people=4 hex=18,8"}])
	await _settle_twice()
	var rungs: Array = []
	for event in dock._events:
		rungs.append(event["rung"])
	h._assert_hud("feed: a death and our overrun are alerts, theirs is notable",
		rungs == [HudEventVocab.RUNG_ALERT, HudEventVocab.RUNG_ALERT, HudEventVocab.RUNG_NOTABLE])
	await h._save("leaders_army_events")
	dock.queue_free()
	await _settle_twice()

func _unit_name(unit_id: int) -> String:
	for unit in _army:
		if int(unit["id"]) == unit_id:
			return String(unit["name"])
	return ""
