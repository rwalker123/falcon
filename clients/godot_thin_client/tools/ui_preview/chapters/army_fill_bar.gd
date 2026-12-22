extends RefCounted

## **THE SOLDIER FILL BAR** (#1052): each order-of-battle box shows a thin bar -- fit soldiers, wounded, places still to fill --
## in place of the `N of M soldiers` line. A unit with no one standing wears the warning border and a dimmed symbol, and its
## detail column drops the readiness gauge. In attack mode an all-wounded box is dimmed with `All wounded`.

const EXPECTED_CHECKPOINTS := 14

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")

const GUARD := 2
const PLATOON := 20
const FULL := 30
const PART := 31
const WOUNDED_ALL := 32
const FOUGHT := 33
const ENEMY := 900
const WANT := 6
## The sim tick a fixture battle resolved on, and the HUD turns around it: the result's snapshot is stamped tick + 1.
const BATTLE_TICK := 40
const TURN_OF_RESULT := BATTLE_TICK + 1
const TURN_AFTER := BATTLE_TICK + 2

func _ten(id: int, ordinal: String, warriors: int, wounded: int, want: int = WANT) -> Dictionary:
	var unit: Dictionary = ArmyFx._unit(id, PLATOON, "squad", 0, "Squad", ordinal + " Squad", "", warriors, false, GUARD, [])
	unit["soldiers_want"] = want
	unit["wounded"] = wounded
	return unit

func _units() -> Array:
	var fought := _ten(FOUGHT, "4th", 5, 1)
	fought["has_battle"] = true
	fought["strength_last_battle"] = 6
	fought["strength"] = 6
	fought["fallen_last_battle"] = 1
	fought["last_battle_turn"] = BATTLE_TICK
	var guard: Dictionary = ArmyFx._unit(GUARD, ArmyFx.ROOT, "guard", 2, "Hundred", "Rushford tribe Guard", "", 17, true, GUARD, [])
	var platoon: Dictionary = ArmyFx._unit(PLATOON, GUARD, "unit", 1, "Platoon", "1st Platoon", "", 17, false, GUARD, [])
	return [ArmyFx._root(17, []), guard, platoon, _ten(FULL, "1st", 6, 0), _ten(PART, "2nd", 3, 1),
		_ten(WOUNDED_ALL, "3rd", 2, 2), fought]

func _box(view: Node, id: int) -> Node:
	return view.find_child("Unit_%d" % id, true, false)

func _bar(view: Node, id: int) -> Control:
	var box := _box(view, id)
	return box.find_child(HudArmyVocab.FILL_BAR_NAME, true, false) as Control if box != null else null

func run(harness) -> void:
	var h = harness
	var oob = h._hud.order_of_battle()
	# attack_mode leaves a muster-point pick armed, which hides the view: drop it first.
	h._hud.cancel_active_targeting()
	oob.close()
	h._hud.update_overlay(TURN_OF_RESULT, {})
	h._hud.update_army(_units())
	h._hud.update_sighted_armies([{"unit": ENEMY, "faction": 2, "unit_name": "Riverfolk Spears", "people_name": "Riverfolk",
		"x": 14, "y": 9, "size_low": 9, "size_high": 15, "first_seen_turn": 40, "in_sight": true}])
	h._hud.update_attack_walks([{"unit": FULL, "enemy_unit": ENEMY, "turns": 2}, {"unit": PART, "enemy_unit": ENEMY, "turns": 2}])
	oob.open_view(PART)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	await h._save("fill_bar_chart")
	h._assert_hud("fill bar: every unit box carries a bar",
		_bar(view, FULL) != null and _bar(view, PART) != null and _bar(view, WOUNDED_ALL) != null and _bar(view, FOUGHT) != null)
	h._assert_hud("fill bar: a full Ten reads '6 of 6 soldiers.' (got '%s')" % _bar(view, FULL).tooltip_text,
		_bar(view, FULL).tooltip_text == "6 of 6 soldiers.")
	h._assert_hud("fill bar: 3 of 6 reads the levy sentence (got '%s')" % _bar(view, PART).tooltip_text,
		_bar(view, PART).tooltip_text == "3 of 6 soldiers. More come from the bands each turn, as the levy allows.")
	h._assert_hud("fill bar: the share is fit over want (2 fit of 6 -> 1/3 for 3 on roll, 1 wounded)",
		is_equal_approx(_bar(view, PART).fit_share, 2.0 / 6.0) and is_equal_approx(_bar(view, PART).wounded_share, 1.0 / 6.0))
	h._assert_hud("fill bar: the all-wounded unit has no fit share",
		_bar(view, WOUNDED_ALL).fit_share == 0.0 and SoldierFillBar.is_empty_unit(_units()[5]))
	h._assert_hud("fill bar: the last-battle troop bar stays under the fill bar",
		_box(view, FOUGHT).find_child("TroopBar", true, false) != null)
	h._assert_hud("fill bar: the old count line is gone", _box(view, FULL).find_child("Warriors", true, false) == null)
	oob.select_unit(WOUNDED_ALL)
	await h._settle()
	await h._save("fill_bar_detail_empty")
	h._assert_hud("fill bar: an empty unit's detail drops the readiness gauge",
		view.find_child(HudArmyVocab.READINESS_NAME, true, false) == null)
	h._assert_hud("fill bar: the detail column carries the bar under the name", view.find_child(HudArmyVocab.FILL_BAR_NAME, true, false) != null)
	h._assert_hud("fill bar: ArmyTree.can_attack refuses an all-wounded unit",
		not ArmyTree.can_attack(_units(), _units()[5]) and ArmyTree.can_attack(_units(), _units()[4]))
	h._hud.show_attack_mode(ENEMY, FULL, 0)
	await h._settle()
	await h._settle()
	await h._save("fill_bar_attack")
	h._assert_hud("fill bar: attack mode names the refusal 'All wounded'",
		HudArmyVocab.SEND_ALL_WOUNDED_TIP == "All wounded" and ArmySendPick.refusal_of(_units(), WOUNDED_ALL,
			{"mode": HudArmyVocab.MODE_ATTACK, "enemy": ENEMY, "attack_walks": [], "picks": {}, "muster": {}}) == "All wounded")
	oob.close()
	await _last_battle_bar(h, oob)
	h._hud.update_attack_walks([])
	h._hud.update_sighted_armies([])
	h._hud.update_army([])
	await h._settle()

## **The last-battle troop bar is not forever.** In a battle, away after one, or through the turn the result lands on
## (HUD turn = resolve tick + 1): shown. Home and a turn later: gone, and the chart is back to its plain box height.
func _last_battle_bar(h, oob) -> void:
	var cases := [
		["home, the turn the battle result lands", HudArmyVocab.STATUS_HOME, 0, TURN_OF_RESULT, true],
		["home, a turn after the result", HudArmyVocab.STATUS_HOME, 0, TURN_AFTER, false],
		["returning home after an earlier battle", "returning", 0, TURN_AFTER + 5, true],
		["marching after an earlier battle", "marching", 0, TURN_AFTER + 5, true],
		["in a battle now (earlier last battle)", HudArmyVocab.STATUS_HOME, 9, TURN_AFTER + 5, true],
		# Sixth column: `left_home_turn`, the turn the current trip began. The battle was on trip A when it is <= the
		# battle's tick; a later march (> the tick) is a new trip and the old battle's bar stays gone.
		["still away on the trip that fought it", "marching", 0, TURN_AFTER + 5, true, BATTLE_TICK],
		["came home, marched again on a later turn", "marching", 0, TURN_AFTER + 5, false, BATTLE_TICK + 3],
		["came home, returning on a later trip", "returning", 0, TURN_AFTER + 5, false, BATTLE_TICK + 3],
	]
	for entry in cases:
		var units := _units()
		var fought: Dictionary = units[6]
		fought["status"] = entry[1]
		fought["battle"] = entry[2]
		fought["left_home_turn"] = int(entry[5]) if entry.size() > 5 else 0
		h._hud.update_overlay(int(entry[3]), {})
		h._hud.update_army(units)
		oob.open_view(FOUGHT)
		await h._settle()
		var view: OrderOfBattleView = oob.view_node()
		var shown := _box(view, FOUGHT).find_child("TroopBar", true, false) != null
		h._assert_hud("troop bar: %s -> %s" % [entry[0], "shown" if entry[4] else "gone"], shown == entry[4])
		if not entry[4]:
			var layout := ArmyLayout.compute(units, {}, FOUGHT, {}, int(entry[3]))
			h._assert_hud("troop bar: with none shown the box is back to its plain height",
				is_equal_approx(float(layout["box_height"]), HudArmyVocab.BOX_HEIGHT))
		if entry[0] == "home, a turn after the result":
			await h._save("troop_bar_gone_at_home")
		oob.close()
	h._hud.update_overlay(TURN_OF_RESULT, {})
