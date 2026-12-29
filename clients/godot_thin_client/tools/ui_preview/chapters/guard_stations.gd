extends RefCounted

## **STATIONING A GUARD'S UNITS AT A MEMBER BAND** (#983, `docs/prototypes/guard_stations/`): the order-of-battle full view
## says where each box stands (`at <band>`, amber `→ <band>` while it walks, `<n> bands` for a container spread out), the
## detail column's **Garrisoned at** row carries **Station…**, and the chooser lists the tribe's bands with what holds them,
## the walk in turns, a greyed band every unit already stands at, and an amber line for each band the move would leave
## with only its militia. The tribe page's Guard and Defence boxes are asserted in `tribe_panel.gd`.
##
## One chapter of the `ui_preview` state walk, appended after the order-of-battle chapters so no earlier frame moves.
## Fixtures are shaped as the native decoder shapes them (`station_band`, `has_station`, `walking_to`, `walk_turns_left`,
## `station_walks`, and the cohort's `militia`).

const EXPECTED_CHECKPOINTS := 79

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
			"tribe_id": TRIBE, "tribe_name": "Rushford people", "militia": spec["militia"], "stationed_soldiers": 0,
			"camp_strength": 0, "guard_strength": 0}, true)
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

## `home` is the camp that raised the Squad (the station when omitted); a Squad stationed elsewhere stands away from it.
func _squad(id: int, parent: int, ordinal: String, soldiers: int, at: int, home: int = -1) -> Dictionary:
	var squad: Dictionary = ArmyFx._unit(id, parent, "squad", 0, "Squad", ordinal + " Squad", "", soldiers, false, GUARD, [])
	squad["home_band"] = at if home < 0 else home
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
		_squad(SQUAD_THREE, PLATOON_ONE, "3rd", 8, MILLSTONE, RUSHFORD),
		_squad(SQUAD_FOUR, PLATOON_TWO, "4th", 7, DUSKMERE),
		_squad(SQUAD_FIVE, PLATOON_TWO, "5th", 6, RUSHFORD)]
	var walker: Dictionary = units[units.size() - 1]
	walker["walking_to"] = DUSKMERE
	walker["walk_turns_left"] = FIVE_WALKS
	return units

func _mark_of(view: Node, unit_id: int) -> Control:
	return view.find_child("Unit_%d" % unit_id, true, false).find_child(
		HudArmyVocab.BOX_PLACE_MARK_NAME, true, false) as Control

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
	var walk_mark := walker.find_child(HudArmyVocab.BOX_PLACE_MARK_NAME, true, false) as Label
	h._assert_hud("stations: a walking Squad's name is followed by an amber arrow, `Walking to Duskmere · 1 turn` (got '%s')"
		% (walk_mark.tooltip_text if walk_mark != null else "none"),
		walk_mark != null and walk_mark.tooltip_text == "Walking to Duskmere · 1 turn"
		and walk_mark.get_theme_color("font_color") == HudStyle.WARN)
	h._assert_hud("stations: the walking Squad's Platoon and the Guard carry no arrow (the walk is not propagated up)",
		not (_mark_of(view, PLATOON_TWO) is Label) and not (_mark_of(view, GUARD) is Label))
	h._assert_hud("stations: no box carries a place name any more", view.find_child("Where", true, false) == null)
	var millstone := _mark_of(view, SQUAD_THREE) as TextureRect
	h._assert_hud("stations: a Squad stationed away from the camp that raised it gets the palisade, `Garrisoned at Millstone`",
		millstone != null and millstone.tooltip_text == "Garrisoned at Millstone" and millstone.texture == HudSprites.for_mark(HudArmyVocab.MARK_GARRISON))
	h._assert_hud("stations: Squads stationed at their own camp show no mark",
		_mark_of(view, SQUAD_ONE) == null and _mark_of(view, SQUAD_TWO) == null and _mark_of(view, SQUAD_FOUR) == null)
	for parent in [PLATOON_ONE, GUARD]:
		var up := _mark_of(view, parent) as TextureRect
		h._assert_hud("stations: unit %d, above the away Squad, carries `Garrisoned at Millstone` (got '%s')"
			% [parent, up.tooltip_text if up != null else "none"], up != null and up.tooltip_text == "Garrisoned at Millstone")
	h._assert_hud("stations: a Platoon whose Squads stand at home (the walker not yet away) shows no mark",
		_mark_of(view, PLATOON_TWO) == null)
	var figure := view.find_child("FigureValue_walking", true, false) as Label
	h._assert_hud("stations: the top bar counts the units walking to a new garrison, amber (got '%s')" % (figure.text if figure != null else "none"),
		figure != null and figure.text == "1" and figure.get_theme_color("font_color") == HudStyle.WARN
		and _label_in(view, "FigureCaption_walking") == "walking to a new garrison")
	await h._save("stations_view")

## The detail column: the row for a container, then for a walking Squad.
func _detail(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("stations: a container's Garrisoned at line reads `Garrisoned at 2 bands` with a Garrison button",
		_label_in(view, HudArmyVocab.STATION_AT_NAME) == "Garrisoned at 2 bands" and view.find_child(HudArmyVocab.STATION_BUTTON_NAME, true, false) != null)
	oob.select_unit(PLATOON_TWO)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: a container with a walker says `1 unit under it walking to a new garrison` (got '%s')" % _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME),
		_label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME) == "1 unit under it walking to a new garrison")
	oob.select_unit(SQUAD_FIVE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: a walking Squad stays where it stands until it arrives (got '%s')" % _label_in(view, HudArmyVocab.STATION_AT_NAME),
		_label_in(view, HudArmyVocab.STATION_AT_NAME) == "Garrisoned at Rushford")
	var line := _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME)
	h._assert_hud("stations: and its amber line names the band and the turns (got '%s')" % line,
		line == "Walking to Duskmere · 1 turn")
	await h._save("stations_detail_walking")
	# An army heading for Duskmere: the same walk answers its call, on the Squad and on the container above it.
	h._hud.update_sighted_armies([{"unit": 900, "status": "marching", "in_sight": true, "toward_band": DUSKMERE,
		"toward_band_name": "Duskmere", "x": 0, "y": 0}])
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: walking to a threatened camp reads as answering its call (got '%s')" % _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME),
		_label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME) == "Answering Duskmere's call · 1 turn")
	await h._save("stations_detail_answering")
	sent.clear()
	(view.find_child(HudArmyVocab.TURN_BACK_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("stations: Turn back stations the walker at the band it set out from",
		sent.size() == 1 and String(MAIN_SCRIPT.format_unit_order(sent[0]).get("line", "")) == "unit_station 0 %d %d" % [SQUAD_FIVE, RUSHFORD])
	sent.clear()
	oob.select_unit(PLATOON_TWO)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("stations: a container says it too (got '%s')" % _label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME),
		_label_in(view, HudArmyVocab.STATION_WALK_LINE_NAME) == "1 unit under it answering Duskmere's call")
	(view.find_child(HudArmyVocab.TURN_BACK_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("stations: and turns back only the walker under it",
		sent.size() == 1 and int(sent[0][HudArmyVocab.PAYLOAD_UNIT]) == SQUAD_FIVE)
	h._hud.update_sighted_armies([])
	h._hud.stage().withdraw(HudStageVocab.ID_CAMP_WARNING)
	oob.select_unit(SQUAD_FIVE)
	await h._settle()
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
	h._assert_hud("stations: Garrison opens the chooser in the detail column",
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
	# No row from Millstone to Ashby: there is no way through, so Ashby cannot be picked.
	h._hud.update_station_walks(_feed_walks().filter(func(row: Dictionary) -> bool:
		return not (int(row["from_band"]) == MILLSTONE and int(row["to_band"]) == ASHBY)))
	await h._settle()
	view = oob.view_node()
	var sealed := view.find_child(HudArmyVocab.STATION_ROW_NODE_FORMAT % ASHBY, true, false) as Button
	h._assert_hud("stations: a band with no way through is greyed and cannot be picked", sealed != null and sealed.disabled)
	h._assert_hud("stations: and its row says so, never `no walk` (got '%s')" % _row_text(view, ASHBY),
		_row_text(view, ASHBY).contains(HudArmyVocab.NO_WAY_TEXT)
		and not _row_text(view, ASHBY).contains(HudArmyVocab.STATION_WALK_NONE))
	await h._save("stations_chooser_no_way")
	h._hud.update_station_walks(_feed_walks())
	await h._settle()
	view = oob.view_node()
	(view.find_child(HudArmyVocab.STATION_ROW_NODE_FORMAT % RUSHFORD, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	var bare := view.find_child("StationBare", true, false) as Label
	h._assert_hud("stations: leaving Millstone with only its militia says so in amber (got '%s')" % (bare.text if bare != null else "none"),
		bare != null and bare.text == "Millstone keeps only its 6 militia.")
	go = view.find_child(HudArmyVocab.STATION_GO_NAME, true, false) as Button
	h._assert_hud("stations: Go names the unit and the band (got '%s')" % go.text,
		go.text == "Garrison 3rd Squad at Rushford" and not go.disabled)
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
	h._assert_hud("stations: the band it is walking to keeps `garrisoned here` (got '%s')" % _row_text(view, DUSKMERE),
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

## The badge on a chart box: `{text, fill}`, `{}` when the box carries none.
func _badge(view: Node, unit_id: int) -> Dictionary:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var chip := box.find_child(HudArmyVocab.HELP_BADGE_NAME, true, false) if box != null else null
	if chip == null:
		return {}
	return {"text": (chip.find_child(HudArmyVocab.HELP_BADGE_TEXT_NAME, true, false) as Label).text,
		"fill": ((chip as PanelContainer).get_theme_stylebox("panel") as StyleBoxFlat).bg_color}

func _arrival(view: Node) -> Label:
	return view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) as Label

## A click on a chart box, through the chart's own hit test (the way a player's press reaches it).
func _press(view: Node, unit_id: int) -> void:
	var chart: ArmyChart = (view as OrderOfBattleView).chart()
	chart._click(chart.box_screen_rect(unit_id).get_center())

## The tick square on a chart box: its state (`all` / `some` / `none`), "" when the box carries none.
func _tick(view: Node, unit_id: int) -> String:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var tick := box.find_child(HudArmyVocab.SEND_TICK_NAME, true, false) if box != null else null
	return String(tick.state) if tick != null else ""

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
	for node_name in [HudArmyVocab.SEND_BAR_NAME, HudArmyVocab.SEND_GO_NAME, HudArmyVocab.SEND_LEAVE_NAME,
			HudArmyVocab.SEND_ARRIVAL_NAME, HudArmyVocab.SEND_TICK_NAME, HudArmyVocab.HELP_BADGE_NAME, HudArmyVocab.SEND_BADGE_NAME]:
		if view.find_child(node_name, true, false) != null:
			count += 1
	return count

func _go(view: Node) -> Button:
	return view.find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button

## Call for help's order of battle (the threat cards' link) is a SEND MODE of the shared view: a bar `Call for help · <camp>`
## over the chart, a tick square on every box that can go (a click anywhere on a box ticks it, a parent ticks its leaves),
## a turns badge on each, the tally and arrival line, and ONE button, `Answer call for help`, that sends one `unit_station`
## per ticked unit. Outside the mode the view carries no send node, however it was reached or left.
func _help_mode(oob) -> void:
	oob.close()
	h._hud.update_army(_units())
	h._hud.update_station_walks(_feed_walks())
	oob.open_view(PLATOON_ONE)
	await h._settle()
	var normal_all := _node_names(oob.view_node())
	var normal_detail := _node_names(oob.view_node().detail())
	h._assert_hud("help mode: a normal open carries no send node", _help_nodes(oob.view_node()) == 0)
	await h._save("oob_normal_open")
	_press(oob.view_node(), SQUAD_ONE)
	await h._settle()
	h._assert_hud("help mode: outside a mode a box press only selects, no pick set and no tick square",
		oob.selected_id() == SQUAD_ONE and oob.send_picks().is_empty() and _help_nodes(oob.view_node()) == 0)
	var request := {HudArmyVocab.HELP_BAND_KEY: MILLSTONE, HudArmyVocab.HELP_CAMP_KEY: "Millstone",
		HudArmyVocab.HELP_ARMY_KEY: "Rookhollow tribe Guard", HudArmyVocab.HELP_TURNS_KEY: 3}
	h._hud.update_army(_help_units())
	oob.open_help(request)
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var title := view.find_child(HudArmyVocab.SEND_TITLE_NAME, true, false) as Label
	h._assert_hud("help mode: the bar reads only the camp (got '%s')" % (title.text if title != null else "none"),
		title != null and title.text == "Call for help · Millstone")
	h._assert_hud("help mode: the chart is not filtered (every box still there)",
		view.find_child("Unit_%d" % SQUAD_ONE, true, false) != null and view.find_child("Unit_%d" % SQUAD_FOUR, true, false) != null)
	h._assert_hud("help mode: the detail column carries no help block (same node set as a normal open)",
		_node_names(view.detail()) == normal_detail)
	var go := _go(view)
	h._assert_hud("help mode: nothing ticked, the instruction shows and the button is off (got '%s')" % [go.text],
		view.find_child(HudArmyVocab.SEND_EMPTY_NAME, true, false) != null and go.text == "Answer call for help" and go.disabled)
	h._assert_hud("help mode: every box that can go carries an empty tick square; the one standing there and the people's box carry none (%s %s %s)" % [_tick(view, SQUAD_ONE), _tick(view, PLATOON_ONE), _tick(view, SQUAD_THREE)],
		_tick(view, SQUAD_ONE) == "none" and _tick(view, PLATOON_ONE) == "none" and _tick(view, SQUAD_THREE) == ""
		and _tick(view, oob.units()[0]["id"]) == "")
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
	# Two leaves ticked, one press sends two orders.
	_press(view, SQUAD_ONE)
	await h._settle()
	view = oob.view_node()
	_press(view, SQUAD_TWO)
	await h._settle()
	view = oob.view_node()
	var tally := view.find_child("SendTallyNumber", true, false) as Label
	var arrival := _arrival(view)
	h._assert_hud("help mode: a click ticks the box (and focuses it); two ticked read 18 soldiers arriving in '2 turns', green (got %s / %s)"
			% [tally.text if tally != null else "none", arrival.text if arrival != null else "none"],
		oob.send_picks() == {SQUAD_ONE: true, SQUAD_TWO: true} and oob.selected_id() == SQUAD_TWO and tally != null and tally.text == "18"
		and arrival != null and arrival.text == "2 turns" and arrival.get_theme_color("font_color") == HudStyle.HEALTHY
		and _tick(view, SQUAD_ONE) == "all" and _tick(view, PLATOON_ONE) == "all")
	h._assert_hud("help mode: the button is live and filled green before the army, the tooltip holds the sentence",
		not _go(view).disabled and _fill(_go(view)) == HudStyle.HEALTHY and _arrival(view).tooltip_text == "Reaches Millstone in 2 turns, before them")
	await h._save("help_mode_multi")
	sent.clear()
	_go(view).pressed.emit()
	await h._settle()
	var lines: Array = sent.map(func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", "")))
	h._assert_hud("help mode: one press sends one `unit_station` per ticked unit (%s)" % [lines],
		lines == ["unit_station 0 %d %d" % [SQUAD_ONE, MILLSTONE], "unit_station 0 %d %d" % [SQUAD_TWO, MILLSTONE]])
	h._assert_hud("help mode: sending closes the view and spends the picks", oob.help().is_empty() and oob.send_picks().is_empty() and not oob.is_open())
	oob.open_help(request)
	await h._settle()
	# A parent ticks every leaf under it that can still go.
	_press(oob.view_node(), PLATOON_TWO)
	await h._settle()
	view = oob.view_node()
	arrival = _arrival(view)
	h._assert_hud("help mode: ticking a parent ticks its leaves; leaves that differ read '2–3 turns' in amber, button amber (got '%s')" % (arrival.text if arrival != null else "none"),
		oob.send_picks() == {SQUAD_FOUR: true, SQUAD_FIVE: true} and arrival != null and arrival.text == "2–3 turns"
		and arrival.get_theme_color("font_color") == HudStyle.WARN and _fill(_go(view)) == HudStyle.WARN)
	await h._save("help_mode_range")
	_press(view, SQUAD_FIVE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: a parent with only some leaves ticked shows the dash (%s)" % _tick(view, PLATOON_TWO),
		_tick(view, PLATOON_TWO) == "some" and _tick(view, SQUAD_FIVE) == "none" and _tick(view, SQUAD_FOUR) == "all")
	for picked in oob.send_picks().keys():
		_press(oob.view_node(), int(picked))
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: unticking every box greys the button and the bar carries no Clear",
		oob.send_picks().is_empty() and _go(view).disabled and view.find_child("SendClear", true, false) == null)
	# The army already at the gates: every walk is after it, so amber.
	request[HudArmyVocab.HELP_TURNS_KEY] = 0
	oob.open_help(request)
	_press(oob.view_node(), PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: at the gates the button is amber and the tooltip says after (got '%s')" % _arrival(view).tooltip_text,
		_fill(_go(view)) == HudStyle.WARN and _arrival(view).tooltip_text == "Reaches Millstone in 2 turns, after them")
	await h._save("help_mode_after")
	_press(oob.view_node(), SQUAD_THREE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: a box already standing at the camp only focuses: nothing new ticked, its tooltip says why",
		oob.selected_id() == SQUAD_THREE and oob.send_picks().has(SQUAD_THREE) == false
		and view.chart()._get_tooltip(view.chart().box_screen_rect(SQUAD_THREE).get_center()).contains("Already answered."))
	oob.select_unit(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	(view.find_child(HudArmyVocab.SEND_LEAVE_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("help mode: ✕ closes the view, clears the picks and sends nobody",
		oob.help().is_empty() and oob.send_picks().is_empty() and not oob.is_open() and sent.size() == 2)
	# The help fixture stands units elsewhere (a place mark is drawn from where a unit stands against its parent), so the
	# normal-open node set is compared against the normal fixture again.
	h._hud.update_army(_units())
	oob.open_view(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: a normal open after ✕ has no send node and the normal node set",
		oob.help().is_empty() and oob.send_picks().is_empty() and oob.is_open() and _help_nodes(view) == 0
		and _node_names(view) == normal_all and _node_names(view.detail()) == normal_detail)
	await h._save("oob_after_help")
	oob.open_help(request)
	oob.close()
	h._hud.update_army(_units())
	oob.open_view(PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("help mode: Close, then a normal open, shows no send node and the same node set",
		oob.help().is_empty() and _help_nodes(view) == 0 and _node_names(view) == normal_all
		and _node_names(view.detail()) == normal_detail)
	oob.open_help(request)
	await h._settle()
	oob.escape()
	await h._settle()
	h._assert_hud("help mode: Esc closes the view like the ✕", not oob.is_open() and oob.help().is_empty())
	await h._settle()
	oob.open_view(PLATOON_ONE)
	await h._settle()
	h._assert_hud("help mode: opened normally after Esc, no send node", _help_nodes(oob.view_node()) == 0)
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
