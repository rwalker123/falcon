extends RefCounted

## **SENDING SEVERAL UNITS AT AN ARMY** (#987): `Attack` on a sighted army opens the order of battle in ATTACK MODE, aimed at
## that army. Every box that can go wears a tick square, a click anywhere on a box ticks it (a parent ticks its leaves), the
## send bar tallies the picks against the enemy's count and says when they arrive, and ONE button sends one `unit_attack` per
## ticked unit. The mode is a separate pick set that dies with the mode: outside it the chart behaves as ever.
##
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`. Help mode's multi-select is
## asserted in `guard_stations.gd`, beside its fixtures.

const EXPECTED_CHECKPOINTS := 24

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const GUARD := 2
const PLATOON_ONE := 20
const PLATOON_TWO := 21
const SQUAD_ONE := 30
const SQUAD_TWO := 31
const SQUAD_THREE := 32
const SQUAD_FOUR := 33
const SQUAD_FIVE := 34
const SQUAD_BATTLE := 35
const ENEMY := 900
const ENEMY_NAME := "Riverfolk Spears"
const ENEMY_LOW := 9
const ENEMY_HIGH := 15
const ENEMY_FACTION := 2
## The server's estimate (turns) for each unit to reach the Spears.
const WALKS := {SQUAD_ONE: 2, SQUAD_TWO: 2, SQUAD_THREE: 3, SQUAD_FOUR: 1, SQUAD_FIVE: 2}
const FIGHT_UNIT := 7

var h
var sent: Array = []

func _squad(id: int, parent: int, ordinal: String, soldiers: int) -> Dictionary:
	return ArmyFx._unit(id, parent, "squad", 0, "Squad", ordinal + " Squad", "", soldiers, false, GUARD, [])

func _units() -> Array:
	var guard: Dictionary = ArmyFx._unit(GUARD, ArmyFx.ROOT, "guard", 2, "Hundred", "Rushford tribe Guard", "", 44, true, GUARD, [])
	var fighting := _squad(SQUAD_BATTLE, PLATOON_TWO, "6th", 5)
	fighting["battle"] = FIGHT_UNIT
	fighting["status"] = "engaged"
	return [ArmyFx._root(44, []), guard,
		ArmyFx._unit(PLATOON_ONE, GUARD, "unit", 1, "Platoon", "1st Platoon", "", 26, false, GUARD, []),
		ArmyFx._unit(PLATOON_TWO, GUARD, "unit", 1, "Platoon", "2nd Platoon", "", 18, false, GUARD, []),
		_squad(SQUAD_ONE, PLATOON_ONE, "1st", 10), _squad(SQUAD_TWO, PLATOON_ONE, "2nd", 8),
		_squad(SQUAD_THREE, PLATOON_ONE, "3rd", 8), _squad(SQUAD_FOUR, PLATOON_TWO, "4th", 7),
		ArmyFx.away(_squad(SQUAD_FIVE, PLATOON_TWO, "5th", 6), "marching", 31, "Cinderford", 4), fighting]

func _sighted() -> Array:
	return [{"unit": ENEMY, "faction": ENEMY_FACTION, "unit_name": ENEMY_NAME, "people_name": "Riverfolk", "x": 14, "y": 9,
		"size_low": ENEMY_LOW, "size_high": ENEMY_HIGH, "first_seen_turn": 40, "in_sight": true}]

func _walks() -> Array:
	var rows: Array = []
	for unit in WALKS:
		rows.append({"unit": unit, "enemy_unit": ENEMY, "turns": WALKS[unit]})
	return rows

func _lines() -> Array:
	return sent.map(func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", "")))

func _press(view: Node, unit_id: int) -> void:
	var chart: ArmyChart = (view as OrderOfBattleView).chart()
	chart._click(chart.box_screen_rect(unit_id).get_center())

func _tick(view: Node, unit_id: int) -> String:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var tick := box.find_child(HudArmyVocab.SEND_TICK_NAME, true, false) if box != null else null
	return String(tick.state) if tick != null else ""

func _text(view: Node, node_name: String) -> String:
	var label := view.find_child(node_name, true, false) as Label
	return label.text if label != null else ""

func _badge(view: Node, unit_id: int) -> String:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var chip := box.find_child(HudArmyVocab.SEND_BADGE_NAME, true, false) if box != null else null
	return (chip.find_child(HudArmyVocab.HELP_BADGE_TEXT_NAME, true, false) as Label).text if chip != null else ""

func _tick_count(view: Node) -> int:
	return view.find_children(HudArmyVocab.SEND_TICK_NAME, "", true, false).size()

func _go(view: Node) -> Button:
	return view.find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var oob = h._hud.order_of_battle()
	oob.close()
	h._hud.update_army(_units())
	h._hud.update_sighted_armies(_sighted())
	h._hud.update_attack_walks(_walks())
	await _open(oob)
	await _multi(oob)
	await _empty_and_send(oob)
	await _no_bleed(oob)
	await _ends(oob)
	oob.close()
	h._hud.update_army([])
	h._hud.update_sighted_armies([])
	h._hud.update_attack_walks([])
	await h._settle()

## Opening: the near unit is ticked, the bar names THEIR army and tallies against it.
func _open(oob) -> void:
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("attack: Attack opens the view aimed at the army with the near unit ticked",
		oob.is_open() and oob.attack() == {"enemy": ENEMY} and oob.send_picks() == {SQUAD_ONE: true} and oob.help().is_empty())
	h._assert_hud("attack: the bar names the army and its count apart (got '%s' '%s')" % [_text(view, "SendTitle"), _text(view, "SendCount")],
		_text(view, HudArmyVocab.SEND_TITLE_NAME) == "Attack · Riverfolk Spears" and _text(view, HudArmyVocab.SEND_COUNT_NAME) == "· 9–15")
	h._assert_hud("attack: the tally reads 10 soldiers against 9–15, arriving in 2 turns (got %s %s %s)"
			% [_text(view, "SendTallyNumber"), _text(view, HudArmyVocab.SEND_VERSUS_NAME), _text(view, HudArmyVocab.SEND_ARRIVAL_NAME)],
		_text(view, "SendTallyNumber") == "10" and _text(view, HudArmyVocab.SEND_VERSUS_NAME) == "9–15"
		and _text(view, HudArmyVocab.SEND_ARRIVAL_NAME) == "Arrive in 2 turns")
	h._assert_hud("attack: the Attack button is live and filled in the danger ink",
		_go(view).text == "Attack" and not _go(view).disabled
		and (_go(view).get_theme_stylebox("normal") as StyleBoxFlat).bg_color == HudStyle.DANGER)
	h._assert_hud("attack: ticked leaf shows all, its parent the dash, an unticked one empty (%s %s %s)"
			% [_tick(view, SQUAD_ONE), _tick(view, PLATOON_ONE), _tick(view, SQUAD_TWO)],
		_tick(view, SQUAD_ONE) == "all" and _tick(view, PLATOON_ONE) == "some" and _tick(view, SQUAD_TWO) == "none")
	h._assert_hud("attack: a box shows its turns, a parent its slowest leaf (leaf '%s', 1st Platoon '%s')" % [_badge(view, SQUAD_ONE), _badge(view, PLATOON_ONE)],
		_badge(view, SQUAD_ONE) == "2" and _badge(view, PLATOON_ONE) == "3")
	var fight := view.find_child("Unit_%d" % SQUAD_BATTLE, true, false)
	var tip: String = view.chart()._get_tooltip(view.chart().box_screen_rect(SQUAD_BATTLE).get_center())
	h._assert_hud("attack: a unit in a fight cannot go: no tick, dimmed, one short phrase in its tooltip",
		_tick(view, SQUAD_BATTLE) == "" and fight != null and fight.get_child(0).modulate.a < 1.0
		and tip.contains(HudArmyVocab.SEND_CANNOT_ATTACK_TIP) and _tick(view, ArmyFx.ROOT) == "")
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_open")

## A parent ticks its leaves, a half-ticked parent shows the dash, staggered arrivals warn.
func _multi(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	_press(view, PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: a click on a parent ticks every leaf under it and focuses it",
		oob.send_picks() == {SQUAD_ONE: true, SQUAD_TWO: true, SQUAD_THREE: true} and oob.selected_id() == PLATOON_ONE
		and _tick(view, PLATOON_ONE) == "all")
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	var arrival := view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) as Label
	h._assert_hud("attack: 33 soldiers picked, a half-ticked parent shows the dash (got %s, %s)" % [_text(view, "SendTallyNumber"), _tick(view, PLATOON_TWO)],
		_text(view, "SendTallyNumber") == "33" and _tick(view, PLATOON_TWO) == "some" and _tick(view, SQUAD_FIVE) == "none")
	h._assert_hud("attack: arrivals that differ read amber with the warning mark and the stagger sentence (got '%s' / '%s')" % [arrival.text, arrival.tooltip_text],
		arrival.text == "⚠ Arrive over 1–3 turns" and arrival.get_theme_color("font_color") == HudStyle.WARN
		and arrival.tooltip_text == "4th Squad arrives first and fights alone until the rest join.")
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: a second click on a ticked box unticks it", not oob.send_picks().has(SQUAD_FOUR) and _tick(view, SQUAD_FOUR) == "none")
	_press(view, SQUAD_FOUR)
	await h._settle()
	oob.view_node().chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_multi")

## Nothing ticked: the one instruction and a greyed button. Then two ticked, one press, two orders.
func _empty_and_send(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	(view.find_child(HudArmyVocab.SEND_CLEAR_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: Clear unticks all; the bar says what to do and the button is off",
		oob.send_picks().is_empty() and _text(view, HudArmyVocab.SEND_EMPTY_NAME) == "Pick units on the chart"
		and _go(view).disabled and view.find_child(HudArmyVocab.SEND_CLEAR_NAME, true, false) == null
		and view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) == null)
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_empty")
	_press(view, SQUAD_ONE)
	_press(oob.view_node(), SQUAD_TWO)
	await h._settle()
	sent.clear()
	_go(oob.view_node()).pressed.emit()
	await h._settle()
	h._assert_hud("attack: two ticked leaves send exactly two `unit_attack` lines (%s)" % [_lines()],
		_lines() == ["unit_attack 0 %d %d" % [SQUAD_ONE, ENEMY], "unit_attack 0 %d %d" % [SQUAD_TWO, ENEMY]])
	h._assert_hud("attack: the mode ends, picks are cleared and the view stays open",
		oob.attack().is_empty() and oob.send_picks().is_empty() and oob.is_open())

## After the mode, the chart is the plain chart: a press selects and ticks nothing.
func _no_bleed(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("no bleed: no tick square or send bar remains", _tick_count(view) == 0
		and view.find_child(HudArmyVocab.SEND_BAR_NAME, true, false) == null)
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("no bleed: a press selects only; the pick set stays empty and no tick appears",
		oob.selected_id() == SQUAD_FOUR and oob.send_picks().is_empty() and _tick_count(view) == 0)
	(view.find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("no bleed: March on… still opens its own chooser", not oob.chooser().is_empty() and oob.send_picks().is_empty())
	oob.escape()
	await h._settle()

## Esc, a mode switch and an army leaving sight each end the mode.
func _ends(oob) -> void:
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	oob.escape()
	await h._settle()
	h._assert_hud("attack: Esc leaves the mode first, the view stays open, picks cleared",
		oob.attack().is_empty() and oob.send_picks().is_empty() and oob.is_open() and _tick_count(oob.view_node()) == 0)
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	oob.open_help({HudArmyVocab.HELP_BAND_KEY: 7, HudArmyVocab.HELP_CAMP_KEY: "Rushford", HudArmyVocab.HELP_ARMY_KEY: "x",
		HudArmyVocab.HELP_TURNS_KEY: 3})
	await h._settle()
	h._assert_hud("attack: opening help mode ends attack mode and drops its picks",
		oob.attack().is_empty() and not oob.help().is_empty() and oob.send_picks().is_empty())
	oob.leave_send()
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	h._hud.update_sighted_armies([])
	await h._settle()
	h._assert_hud("attack: the army leaving sight ends the mode and the banner goes",
		oob.attack().is_empty() and oob.is_open() and oob.view_node().find_child(HudArmyVocab.SEND_BAR_NAME, true, false) == null)
	h._hud.update_sighted_armies(_sighted())
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	oob.close()
	oob.open_view()
	await h._settle()
	h._assert_hud("attack: closing the view ends the mode; a normal open carries no send node",
		oob.attack().is_empty() and oob.send_picks().is_empty() and _tick_count(oob.view_node()) == 0)
