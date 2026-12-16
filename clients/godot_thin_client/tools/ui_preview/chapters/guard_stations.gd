extends RefCounted

## **STATIONING A GUARD'S UNITS AT A MEMBER BAND** (#983, `docs/prototypes/guard_stations/`): the order-of-battle full view
## says where each box stands (`at <band>`, amber `→ <band>` while it walks, `<n> bands` for a container spread out), the
## detail column's **Stationed at** row carries **Station…**, and the chooser lists the tribe's bands with what holds them,
## the walk in turns, a greyed band every unit already stands at, and an amber line for each band the move would leave
## with only its militia. The tribe page's Guard and Defence boxes are asserted in `tribe_panel.gd`.
##
## One chapter of the `ui_preview` state walk, appended after the order-of-battle chapters so no earlier frame moves.
## Fixtures are shaped as the native decoder shapes them (`station_band`, `has_station`, `walking_to`, `walk_turns_left`,
## `station_walks`, and the cohort's `militia`).

const EXPECTED_CHECKPOINTS := 67

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TRIBE := 3
const GUARD := 2
const PLATOON_ONE := 20
const PLATOON_TWO := 21
const SQUAD_ONE := 30
const SQUAD_TWO := 31
const SQUAD_THREE := 32
const SQUAD_FOUR := 33
const SQUAD_FIVE := 34
const RUSHFORD := 7
const MILLSTONE := 8
const DUSKMERE := 9
const ASHBY := 10
const BANDS := [
	{"name": "Rushford", "band_id": RUSHFORD, "militia": 8},
	{"name": "Millstone", "band_id": MILLSTONE, "militia": 6},
	{"name": "Duskmere", "band_id": DUSKMERE, "militia": 6},
	{"name": "Ashby", "band_id": ASHBY, "militia": 4},
]
## The walk between two bands, as the prototype spells it: 1 + (|a - b| mod 3) turns.
const WALK_BASE := 1
const WALK_MOD := 3
const FIVE_WALKS := 1

var h
var sent: Array = []

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var oob = h._hud.order_of_battle()
	_feed()
	await _view(oob)
	await _detail(oob)
	await _chooser(oob)
	await _help_mode(oob)
	_at_names_the_station(oob)
	oob.close()
	h._hud.update_army([])
	h._hud.update_station_walks([])
	h._hud.update_band_alerts([])
	await h._settle()

func _feed() -> void:
	var bands: Array = []
	for spec in BANDS:
		var band := BandFx.band_fixture()
		band.merge({"name": spec["name"], "id": spec["name"], "band_id": spec["band_id"], "entity": 9000 + int(spec["band_id"]),
			"tribe_id": TRIBE, "tribe_name": "Rushford people", "militia": spec["militia"], "stationed_soldiers": 0}, true)
		bands.append(band)
	h._hud.update_band_alerts(bands)
	h._hud.update_army(_units())
	h._hud.update_army_learning(ArmyFx.learning())
	h._hud.update_station_walks(_feed_walks())

func _feed_walks() -> Array:
	var walks: Array = []
	for spec_from in BANDS:
		for spec_to in BANDS:
			var from_id := int(spec_from["band_id"])
			var to_id := int(spec_to["band_id"])
			if from_id != to_id:
				walks.append({"from_band": from_id, "to_band": to_id, "turns": WALK_BASE + absi(from_id - to_id) % WALK_MOD})
	return walks

func _squad(id: int, parent: int, ordinal: String, soldiers: int, at: int) -> Dictionary:
	var squad: Dictionary = ArmyFx._unit(id, parent, "squad", 0, "Squad", ordinal + " Squad", "", soldiers, false, GUARD, [])
	squad["home_band"] = at
	squad["station_band"] = at
	return squad

func _units() -> Array:
	var guard: Dictionary = ArmyFx._unit(GUARD, ArmyFx.ROOT, "guard", 2, "Hundred", "Rushford tribe Guard", "", 39, true, GUARD, [])
	guard["tribe"] = TRIBE
	var units: Array = [ArmyFx._root(39, []), guard,
		ArmyFx._unit(PLATOON_ONE, GUARD, "unit", 1, "Platoon", "1st Platoon", "", 26, false, GUARD, []),
		ArmyFx._unit(PLATOON_TWO, GUARD, "unit", 1, "Platoon", "2nd Platoon", "", 13, false, GUARD, []),
		_squad(SQUAD_ONE, PLATOON_ONE, "1st", 10, RUSHFORD),
		_squad(SQUAD_TWO, PLATOON_ONE, "2nd", 8, RUSHFORD),
		_squad(SQUAD_THREE, PLATOON_ONE, "3rd", 8, MILLSTONE),
		_squad(SQUAD_FOUR, PLATOON_TWO, "4th", 7, DUSKMERE),
		_squad(SQUAD_FIVE, PLATOON_TWO, "5th", 6, RUSHFORD)]
	var walker: Dictionary = units[units.size() - 1]
	walker["walking_to"] = DUSKMERE
	walker["walk_turns_left"] = FIVE_WALKS
	return units

func _label_in(root: Node, node_name: String) -> String:
	var label := root.find_child(node_name, true, false) as Label
	return label.text if label != null else ""

## The full view: a box walking, a container standing at two bands.
func _view(oob) -> void:
	oob.open_view(PLATOON_ONE)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var walker := view.find_child("Unit_%d" % SQUAD_FIVE, true, false)
	h._assert_hud("stations: a walking Squad's box reads `→ Duskmere` in amber (got '%s')" % _label_in(walker, "Where"),
		_label_in(walker, "Where") == "→ Duskmere")
	var where := walker.find_child("Where", true, false) as Label
	h._assert_hud("stations: …and in the warning ink", where.get_theme_color("font_color") == HudStyle.WARN)
	h._assert_hud("stations: a Squad that stands reads `at Rushford`",
		_label_in(view.find_child("Unit_%d" % SQUAD_ONE, true, false), "Where") == "at Rushford")
	h._assert_hud("stations: a container whose units stand at two bands reads `2 bands`",
		_label_in(view.find_child("Unit_%d" % PLATOON_ONE, true, false), "Where") == "2 bands")
	h._assert_hud("stations: a container whose units end at one band reads `at Duskmere`",
		_label_in(view.find_child("Unit_%d" % PLATOON_TWO, true, false), "Where") == "at Duskmere")
	var figure := view.find_child("FigureValue_walking", true, false) as Label
	h._assert_hud("stations: the top bar counts the units walking to a new station, amber (got '%s')" % (figure.text if figure != null else "none"),
		figure != null and figure.text == "1" and figure.get_theme_color("font_color") == HudStyle.WARN
		and _label_in(view, "FigureCaption_walking") == "walking to a new station")
	await h._save("stations_view")

## The detail column: the row for a container, then for a walking Squad.
func _detail(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("stations: a container's Stationed at row reads `2 bands` with a Station… button",
		_label_in(view, HudArmyVocab.STATION_AT_NAME) == "2 bands" and view.find_child(HudArmyVocab.STATION_BUTTON_NAME, true, false) != null)
	oob.select_unit(PLATOON_TWO)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: a container with a walker says `1 unit under it walking to a new station.` (got '%s')" % _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME),
		_label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME) == "1 unit under it walking to a new station.")
	oob.select_unit(SQUAD_FIVE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: a walking Squad stays where it stands until it arrives (got '%s')" % _label_in(view, HudArmyVocab.STATION_AT_NAME),
		_label_in(view, HudArmyVocab.STATION_AT_NAME) == "Rushford")
	var line := _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME)
	h._assert_hud("stations: and its amber line names the band and the turns (got '%s')" % line,
		line == "Walking to Duskmere · arrives in 1 turn. It defends no band on the way.")
	await h._save("stations_detail_walking")
	var tile_rows: Array = oob.armies_at(0, 0)
	h._assert_hud("stations: the tile card's row for a hex holding a walker names where it is bound (got '%s')" % [tile_rows[0].get("status", "") if not tile_rows.is_empty() else "none"],
		not tile_rows.is_empty() and String(tile_rows[0].get("status", "")) == "Walking to Duskmere · 1 turn")
	h._assert_hud("stations: the people's box and a war party are never offered the command",
		not ArmyStation.offers_station(oob.units(), oob.units()[0])
		and not ArmyStation.offers_station(oob.units(), {"id": 99, "kind": "war_party"}))

## Station…: the chooser, a greyed band, a band left bare, and the order it sends.
func _chooser(oob) -> void:
	oob.select_unit(SQUAD_THREE)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	(view.find_child(HudArmyVocab.STATION_BUTTON_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: Station… opens the chooser in the detail column",
		view.detail().find_child("Chooser", true, false) != null)
	var here := view.find_child(HudArmyVocab.STATION_ROW_NODE_FORMAT % MILLSTONE, true, false) as Button
	h._assert_hud("stations: the band it already stands at is greyed and cannot be picked", here != null and here.disabled)
	var rows := view.find_children("StationBand_*", "Button", true, false)
	h._assert_hud("stations: one row per member band (%d)" % rows.size(), rows.size() == BANDS.size())
	var go := view.find_child(HudArmyVocab.STATION_GO_NAME, true, false) as Button
	h._assert_hud("stations: Go reads `Pick a band` and is off until a band is picked", go.text == "Pick a band" and go.disabled)
	h._assert_hud("stations: Rushford shows the soldiers standing there beside its militia",
		_row_text(view, RUSHFORD).contains("18 soldiers · 8 militia"))
	h._assert_hud("stations: a band's row reads the longest walk there in turns (got '%s')" % _row_text(view, RUSHFORD),
		_row_text(view, RUSHFORD).contains("2 turns' walk"))
	h._assert_hud("stations: a band holding no soldiers shows its militia alone (got '%s')" % _row_text(view, ASHBY),
		_row_text(view, ASHBY).contains("4 militia") and not _row_text(view, ASHBY).contains("soldiers"))
	await h._save("stations_chooser")
	(view.find_child(HudArmyVocab.STATION_ROW_NODE_FORMAT % RUSHFORD, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	var bare := view.find_child("StationBare", true, false) as Label
	h._assert_hud("stations: leaving Millstone with only its militia says so in amber (got '%s')" % (bare.text if bare != null else "none"),
		bare != null and bare.text == "Millstone keeps only its 6 militia.")
	go = view.find_child(HudArmyVocab.STATION_GO_NAME, true, false) as Button
	h._assert_hud("stations: Go names the unit and the band (got '%s')" % go.text,
		go.text == "Station 3rd Squad at Rushford" and not go.disabled)
	await h._save("stations_chooser_picked")
	sent.clear()
	go.pressed.emit()
	await h._settle()
	h._assert_hud("stations: Go sends `unit_station 0 <unit> <band>`",
		sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_station 0 %d %d" % [SQUAD_THREE, RUSHFORD])
	h._assert_hud("stations: and closes the chooser", oob.chooser().is_empty())
	(oob.view_node().find_child(HudArmyVocab.STATION_BUTTON_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("stations: the chooser opens again", not oob.chooser().is_empty())
	oob.escape()
	await h._settle()
	h._assert_hud("stations: Esc puts the chooser away and leaves the view open", oob.chooser().is_empty() and oob.is_open())
	h._assert_hud("stations: station_walks rows answer the walk between two bands",
		ArmyStation.walk_turns([{"from_band": 1, "to_band": 2, "turns": 3}], 1, 2) == 3)
	await _walking_chooser(oob)

## The chooser for a unit already walking Rushford -> Duskmere: the sim walks it from the band it set out from, so every
## row is timed from Rushford and Rushford itself is the turn-back.
func _walking_chooser(oob) -> void:
	oob.select_unit(SQUAD_FIVE)
	await h._settle()
	(oob.view_node().find_child(HudArmyVocab.STATION_BUTTON_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("stations: a walking unit's set-out band reads `turns back` (got '%s')" % _row_text(view, RUSHFORD),
		_row_text(view, RUSHFORD).contains(HudArmyVocab.STATION_WALK_BACK))
	h._assert_hud("stations: another band is timed from the set-out band, 1 turn from Rushford to Ashby, not 2 from Duskmere (got '%s')" % _row_text(view, ASHBY),
		_row_text(view, ASHBY).contains(HudArmyVocab.STATION_WALK_ONE))
	h._assert_hud("stations: the band it is walking to keeps `stationed here` (got '%s')" % _row_text(view, DUSKMERE),
		_row_text(view, DUSKMERE).contains(HudArmyVocab.STATION_HERE))
	await h._save("stations_chooser_walking")
	oob.escape()
	await h._settle()

func _row_text(view: Node, band_id: int) -> String:
	var row := view.find_child("StationRowBox_%d" % band_id, true, false)
	var parts: Array[String] = []
	for label in row.find_children("*", "Label", true, false):
		parts.append((label as Label).text)
	return " | ".join(parts)

## The explicitly named nodes under `root` (auto-named ones differ run to run), sorted: a view's node set.
func _node_names(root: Node) -> Array:
	var out: Array = []
	for node in root.find_children("*", "", true, false):
		if not String(node.name).begins_with("@"):
			out.append("%s:%s" % [node.get_class(), node.name])
	out.sort()
	return out

func _fill(button: Button) -> Color:
	return (button.get_theme_stylebox("normal") as StyleBoxFlat).bg_color

func _answer_text(button: Button) -> String:
	return button.text

## The badge on a chart box: `{text, fill}`, `{}` when the box carries none.
func _badge(view: Node, unit_id: int) -> Dictionary:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var chip := box.find_child(HudArmyVocab.HELP_BADGE_NAME, true, false) if box != null else null
	if chip == null:
		return {}
	return {"text": (chip.find_child(HudArmyVocab.HELP_BADGE_TEXT_NAME, true, false) as Label).text,
		"fill": ((chip as PanelContainer).get_theme_stylebox("panel") as StyleBoxFlat).bg_color}

func _range(view: Node) -> Label:
	return view.find_child(HudArmyVocab.HELP_RANGE_NAME, true, false) as Label

## Units for help mode: the 4th Squad stands at Ashby (3 turns from Millstone) so 2nd Platoon's leaves differ (3 and 2).
func _help_units() -> Array:
	var units := _units()
	for unit in units:
		if int(unit["id"]) == SQUAD_FOUR:
			unit["station_band"] = ASHBY
			unit["home_band"] = ASHBY
	return units

func _help_nodes(view: Node) -> int:
	var count := 0
	for node_name in [HudArmyVocab.HELP_BANNER_NAME, HudArmyVocab.HELP_ANSWER_NAME,
			HudArmyVocab.HELP_LEAVE_NAME, HudArmyVocab.HELP_RANGE_NAME, HudArmyVocab.HELP_BADGE_NAME]:
		if view.find_child(node_name, true, false) != null:
			count += 1
	return count

## Call for help's order of battle (the threat cards' link) is a VIEW STATE of the shared panel: a banner `Call for help ·
## <camp>` with the `Answer call for help` button (filled green before the army, amber after, with a range line under it and a turns badge on each chart box; `Answered ✓` once every
## leaf stands at or walks to the camp) and a ✕. The button sends the same `unit_station` the chooser does. Outside the mode
## the panel carries no help node and the same node set as ever, however it was reached or left.
func _help_mode(oob) -> void:
	oob.close()
	h._hud.update_army(_units())
	h._hud.update_station_walks(_feed_walks())
	oob.open_view(PLATOON_ONE)
	await h._settle()
	var normal_all := _node_names(oob.view_node())
	var normal_detail := _node_names(oob.view_node().detail())
	h._assert_hud("help mode: a normal open carries no help node", _help_nodes(oob.view_node()) == 0)
	await h._save("oob_normal_open")
	var request := {HudArmyVocab.HELP_BAND_KEY: MILLSTONE, HudArmyVocab.HELP_CAMP_KEY: "Millstone",
		HudArmyVocab.HELP_ARMY_KEY: "Rookhollow tribe Guard", HudArmyVocab.HELP_TURNS_KEY: 3}
	h._hud.update_army(_help_units())
	oob.open_help(request)
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var banner := view.find_child(HudArmyVocab.HELP_BANNER_TEXT_NAME, true, false) as Label
	h._assert_hud("help mode: the banner reads only the camp (got '%s')" % (banner.text if banner != null else "none"),
		banner != null and banner.text == "Call for help · Millstone")
	h._assert_hud("help mode: the chart is not filtered (every box still there)",
		view.find_child("Unit_%d" % SQUAD_ONE, true, false) != null and view.find_child("Unit_%d" % SQUAD_FOUR, true, false) != null)
	h._assert_hud("help mode: the detail column carries no help block (same node set as a normal open)",
		_node_names(view.detail()) == normal_detail)
	var answer := view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	h._assert_hud("help mode: the button reads Answer call for help and is live (got '%s')" % (_answer_text(answer) if answer != null else "none"),
		answer != null and _answer_text(answer) == "Answer call for help" and not answer.disabled)
	h._assert_hud("help mode: the button carries no number and the tooltip holds the sentence (got '%s')" % answer.tooltip_text,
		not _answer_text(answer).contains("2") and answer.tooltip_text == "Reaches Millstone in 2 turns, before them")
	h._assert_hud("help mode: before the army the button is filled green", _fill(answer) == HudStyle.HEALTHY)
	var green := _fill(answer)
	var range_line := _range(view)
	h._assert_hud("help mode: the range line under it reads '2 turns' (leaves 2, 2; the one standing is excluded), in green (got '%s')" % (range_line.text if range_line != null else "none"),
		range_line != null and range_line.text == "2 turns" and range_line.get_theme_color("font_color") == HudStyle.HEALTHY)
	var one := _badge(view, SQUAD_ONE)
	var plat1 := _badge(view, PLATOON_ONE)
	var stands := _badge(view, SQUAD_THREE)
	h._assert_hud("help mode: a leaf's badge is its turns in green (got %s)" % [one],
		one.get("text", "") == "2" and one.get("fill", Color.BLACK) == HudStyle.HEALTHY)
	h._assert_hud("help mode: a parent whose leaves agree shows that number (got %s)" % [plat1],
		plat1.get("text", "") == "2" and plat1.get("fill", Color.BLACK) == HudStyle.HEALTHY)
	h._assert_hud("help mode: a unit already standing there shows a green ✓ (got %s)" % [stands],
		stands.get("text", "") == "✓" and stands.get("fill", Color.BLACK) == HudStyle.HEALTHY)
	var plat2 := _badge(view, PLATOON_TWO)
	h._assert_hud("help mode: a parent whose leaves differ (3 and 2) shows the SLOWEST, amber, equal to the army's 3 (got %s; leaf 5th %s)" % [plat2, _badge(view, SQUAD_FIVE)],
		plat2.get("text", "") == "3" and plat2.get("fill", Color.BLACK) == HudStyle.WARN
		and _badge(view, SQUAD_FIVE).get("text", "") == "2" and _badge(view, SQUAD_FIVE).get("fill", Color.BLACK) == HudStyle.HEALTHY)
	h._assert_hud("help mode: the people's box, which cannot go, shows no badge", _badge(view, oob.units()[0]["id"]).is_empty())
	await h._save("help_mode_before")
	oob.select_unit(PLATOON_TWO)
	await h._settle()
	view = oob.view_node()
	answer = view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	range_line = _range(view)
	h._assert_hud("help mode: leaves that differ read '2–3 turns' in amber and the button is amber (got '%s')" % (range_line.text if range_line != null else "none"),
		range_line != null and range_line.text == "2–3 turns" and range_line.get_theme_color("font_color") == HudStyle.WARN
		and _fill(answer) == HudStyle.WARN)
	await h._save("help_mode_range")
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	answer = view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	sent.clear()
	answer.pressed.emit()
	await h._settle()
	h._assert_hud("help mode: the button sends `unit_station 0 <unit> <camp>` (%s)" % [sent],
		sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_station 0 %d %d" % [PLATOON_ONE, MILLSTONE])
	h._assert_hud("help mode: the order leaves the mode on", not oob.help().is_empty() and oob.is_open())
	oob.select_unit(SQUAD_THREE)
	await h._settle()
	view = oob.view_node()
	answer = view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	h._assert_hud("help mode: a unit already there reads Answered ✓, disabled, muted green, no range line (got '%s')" % _answer_text(answer),
		_answer_text(answer) == "Answered ✓" and answer.disabled and _range(view) == null
		and _fill(answer) == HudStyle.HEALTHY.darkened(HudArmyVocab.HELP_ANSWERED_DARKEN)
		and answer.tooltip_text == "Stands at Millstone")
	await h._save("help_mode_answered")
	# The army already at the gates: every walk is after it, so amber.
	request[HudArmyVocab.HELP_TURNS_KEY] = 0
	oob.open_help(request)
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	answer = view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	h._assert_hud("help mode: at the gates the button is filled amber, not green, and the tooltip says after (got '%s')" % answer.tooltip_text,
		_fill(answer) == HudStyle.WARN and _fill(answer) != green
		and answer.tooltip_text == "Reaches Millstone in 2 turns, after them")
	await h._save("help_mode_after")
	oob.select_unit(oob.units()[0]["id"])
	await h._settle()
	view = oob.view_node()
	answer = view.find_child(HudArmyVocab.HELP_ANSWER_NAME, true, false) as Button
	h._assert_hud("help mode: the people's box greys the button, the tooltip says why (got '%s')" % answer.tooltip_text,
		answer.disabled and answer.tooltip_text == "Millstone is not one of this guard's camps"
		and _fill(answer) == HudStyle.PANEL_SOLID.lightened(HudArmyVocab.HELP_DISABLED_LIGHTEN))
	await h._save("help_mode_disabled")
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	(oob.view_node().find_child(HudArmyVocab.HELP_LEAVE_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: ✕ leaves it, the view stays open with no help node and the normal node set",
		oob.help().is_empty() and oob.is_open() and _help_nodes(view) == 0 and _node_names(view) == normal_all
		and _node_names(view.detail()) == normal_detail)
	await h._save("oob_after_help")
	oob.open_help(request)
	oob.close()
	oob.open_view(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: Close, then a normal open, shows no help node and the same node set",
		oob.help().is_empty() and _help_nodes(view) == 0 and _node_names(view) == normal_all
		and _node_names(view.detail()) == normal_detail)
	oob.open_help(request)
	await h._settle()
	oob.escape()
	await h._settle()
	h._assert_hud("help mode: Esc closes the view and leaves the mode", not oob.is_open() and oob.help().is_empty())
	oob.open_view(PLATOON_ONE)
	await h._settle()
	h._assert_hud("help mode: opened normally after Esc, no help node", _help_nodes(oob.view_node()) == 0)
	# The card's link reads Call for help ✓ once a unit of ours walks to the camp (read off the unit rows).
	h._assert_hud("help mode: a unit walking to Duskmere answers a call there, not at Millstone",
		ArmyStation.walking_to_band(oob.units(), DUSKMERE) and not ArmyStation.walking_to_band(oob.units(), MILLSTONE))

## `At <band>` names where a unit STANDS (its station), as its chart box does, not the band it is based at.
func _at_names_the_station(oob) -> void:
	var units: Array = oob.units()
	var bands: Dictionary = {}
	for spec in BANDS:
		bands[int(spec["band_id"])] = {"name": spec["name"]}
	var by_id := ArmyTree.index(units)
	var squad: Dictionary = (by_id[SQUAD_ONE] as Dictionary).duplicate()
	squad["home_band"] = RUSHFORD
	squad["station_band"] = MILLSTONE
	squad["has_station"] = true
	h._assert_hud("stations: a unit based at Rushford but stationed at Millstone reads `At Millstone` (got '%s')" % ArmyTree.home_name(units, squad, bands),
		ArmyTree.home_name(units, squad, bands) == "Millstone")
	squad["has_station"] = false
	h._assert_hud("stations: with no station it reads its home band (got '%s')" % ArmyTree.home_name(units, squad, bands),
		ArmyTree.home_name(units, squad, bands) == "Rushford")
