extends RefCounted

## **THE VICTORY CHOICE LIVES ON THE BATTLE RESULT PANEL**: a war party that took a camp waits on `unit_victory
## raid|raze|conquer|withdraw`, and the player answers it where the result is shown -- reached from the turn orb. Staged here:
## an onlooker's battle leaving the orb, the four orders (and their countdown) on the panel only while the viewer's own
## occupation row names the camp, the battle held while that row stands, the verdict's `You took` headline and the
## `Nobody stood to fight.` line, the orb's one row per occupation (its Jump reopening the panel), and the order-of-battle
## tree listing a war party under a people with no guard.
##
## Appended LAST in `CHAPTERS`, so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 3

const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 60
## The turns the victory choice waits for (the row's `decide_by_turn` less its `since_turn`).
const WAIT_TURNS := 3
const CAMP_NAME := "Cinderford"
const WAR_PARTY_ID := 9
const WAR_PARTY_WARRIORS := 6

var h
var _sent: Array = []

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	h._hud.update_overlay(TURN, {})
	await _onlooker_leaves_the_orb()
	await _panel_choice()
	await _nobody_stood()
	_orb_row()
	await _oob_tree()
	await _kept_on_the_wire()

## The viewer's own occupation row: its unit holds `FOREIGN_CAMP` and waits `WAIT_TURNS` turns for an order.
func _occupation() -> Array:
	return [{"band": BattleFx.FOREIGN_CAMP, "band_name": CAMP_NAME, "faction": 0, "unit": BattleFx.MY_UNIT,
		"unit_name": BattleFx.MY_UNIT_NAME, "people_name": "Cindermen", "since_turn": TURN, "decide_by_turn": TURN + WAIT_TURNS}]

func _units() -> Array:
	var units := ArmyFx.marching()
	units[4] = ArmyFx.away(units[4], HudArmyVocab.STATUS_AWAITING_VICTORY, BattleFx.FOREIGN_CAMP, CAMP_NAME, 3)
	return units

func _onlooker_leaves_the_orb() -> void:
	var battles: BattleController = h._hud.battles()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	var watched := BattleFx.onlooker_camp_battle(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	h._hud.update_battles([watched])
	await h._settle()
	var camp_tile := Vector2i(BattleFx.ONLOOKER_CAMP_X, BattleFx.ONLOOKER_CAMP_Y)
	h._assert_hud("onlooker: a settled battle of other peoples leaves no turn-orb row (%d rows)" % orb._battle_rows.size(),
		orb._battle_rows.is_empty())
	h._assert_hud("onlooker: its mark, hex click and tile-card entry stay",
		battles.battle_marks().size() == 1 and battles.battles_on_tile(camp_tile).size() == 1
		and battles.reopen(int(watched[HudBattleVocab.BATTLE_ID_KEY])))
	battles.close_battle_panel()
	h._hud.update_battles([])
	await h._settle()
	battles.reset_world_state()

func _panel_choice() -> void:
	var battles: BattleController = h._hud.battles()
	h._hud.update_army(_units())
	var taken := BattleFx.unit_attacks(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var id := int(taken[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([taken])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("choice: with no occupation row of the viewer's the panel shows no victory orders",
		panel != null and panel.find_child(HudCampStoryVocab.VICTORY_BLOCK_NAME, true, false) == null)
	# A row of another people's (faction 1) is not the viewer's choice either.
	var rival_row := _occupation()
	rival_row[0]["faction"] = 1
	h._hud.update_occupations(rival_row)
	await h._settle()
	h._assert_hud("choice: another people's occupation row puts no orders on the panel",
		panel.find_child(HudCampStoryVocab.VICTORY_BLOCK_NAME, true, false) == null)
	h._hud.update_occupations(_occupation())
	await h._settle()
	var shown := true
	for order in HudArmyVocab.VICTORY_ORDERS:
		var button := panel.find_child(HudCampStoryVocab.VICTORY_BUTTON_PREFIX + String(order), true, false) as Button
		shown = shown and button != null and button.text == HudArmyVocab.VICTORY_LABELS[order] \
			and button.tooltip_text == HudArmyVocab.VICTORY_TOOLTIPS[order]
	h._assert_hud("choice: Raid, Raze, Conquer and Withdraw sit under the verdict with their tooltips", shown)
	var default_line := panel.find_child(HudCampStoryVocab.VICTORY_DEFAULT_NAME, true, false) as Label
	h._assert_hud("choice: the default and the turns left are stated (%s)" % (default_line.text if default_line != null else "-"),
		default_line != null and default_line.text == "Raids by itself if you give no order · decides in 3 turns")
	await h._save("victory_choice_panel")
	_sent.clear()
	(panel.find_child("Victory_raze", true, false) as Button).pressed.emit()
	var line := String(MAIN_SCRIPT.format_unit_order(_sent[0]).get("line", "")) if _sent.size() == 1 else ""
	h._assert_hud("choice: Raze sends `unit_victory 0 5 raze` (got %s)" % line, line == "unit_victory 0 5 raze")
	# The server sends a settled battle for ONE frame; the choice outlasts the turn, so the battle is held while the row is.
	battles.close_battle_panel()
	h._hud.update_battles([])
	h._hud.update_overlay(TURN + 1, {})
	await h._settle()
	h._assert_hud("choice: the next turn still holds the battle while the occupation row stands",
		battles.holds(id) and battles.reopen(id))
	await h._settle()
	h._assert_hud("choice: and its panel still carries the orders",
		battles.battle_panel().find_child(HudCampStoryVocab.VICTORY_BLOCK_NAME, true, false) != null)
	h._hud.update_occupations([])
	await h._settle()
	h._assert_hud("choice: once the order is given the buttons go and the battle drops by the normal rule",
		not battles.holds(id) and battles.battle_ids().is_empty())

func _nobody_stood() -> void:
	var battles: BattleController = h._hud.battles()
	h._hud.update_army(_units())
	var taken := BattleFx.unit_attacks(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var contested := HudCampStoryVocab.verdict(taken, CAMP_NAME, false, 0, {BattleFx.MY_UNIT: BattleFx.MY_UNIT_NAME})
	h._assert_hud("verdict: the attacker's headline reads '%s'" % contested["head"], contested["head"] == "YOU TOOK CINDERFORD")
	h._assert_hud("verdict: with defenders it still counts who faced whom (%s)" % contested["why"],
		String(contested["why"]).contains("faced 11"))
	var empty := taken.duplicate(true)
	for group_variant in empty[HudBattleVocab.BATTLE_GROUPS_KEY]:
		var group: Dictionary = group_variant
		if String(group[HudBattleVocab.GROUP_KIND_KEY]) != HudBattleVocab.GROUP_UNIT:
			group[HudBattleVocab.GROUP_START_KEY] = 0.0
			group[HudBattleVocab.GROUP_STANDING_KEY] = 0.0
			group[HudBattleVocab.GROUP_KILLED_KEY] = 0.0
			group[HudBattleVocab.GROUP_WOUNDED_KEY] = 0.0
	h._hud.update_battles([empty])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	var head := panel.find_child("OutcomeLine", true, false) as Label
	var why := panel.find_child("VerdictWhy", true, false) as Label
	h._assert_hud("verdict: the panel's headline is '%s'" % (head.text if head != null else "-"),
		head != null and head.text == "YOU TOOK CINDERFORD")
	h._assert_hud("verdict: with nobody on the other side the line reads 'Nobody stood to fight.' (%s)" % (why.text if why != null else "-"),
		why != null and why.text == "Nobody stood to fight.")
	await h._save("victory_nobody_stood")
	battles.close_battle_panel()
	h._hud.update_battles([])
	await h._settle()
	battles.reset_world_state()

## The orb's row for a war party waiting on its victory order: one per own occupation, never the generic awaiting row.
func _orb_row() -> void:
	var battles: BattleController = h._hud.battles()
	h._hud.update_army(_units())
	var taken := BattleFx.unit_attacks(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var id := int(taken[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([taken])
	h._hud.update_occupations(_occupation())
	battles.close_battle_panel()
	var party := {"entity": 77, "is_expedition": true, "expedition_mission": HudExpeditionVocab.EXPEDITION_MISSION_ATTACK,
		"expedition_phase": HudExpeditionVocab.EXPEDITION_PHASE_AWAITING, "current_x": 3, "current_y": 4}
	# The turn is TURN + 1 here (the choice outlasted the turn it was made in), so two turns are left of the three.
	var rows: Array = h._hud._attention.build_band_attention([], [party])
	var awaiting: Array = rows.filter(func(row: Dictionary) -> bool:
		return String(row.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_AWAITING_ORDERS)
	h._assert_hud("orb: a war party gets exactly one awaiting row, the occupation's (%d rows)" % awaiting.size(),
		awaiting.size() == 1 and String(awaiting[0]["label"]) == "Cinderford: choose what to do")
	h._assert_hud("orb: its detail names the four orders and the countdown (%s)" % String(awaiting[0]["detail"]),
		String(awaiting[0]["detail"]) == "Raid, Raze, Conquer or Withdraw · decides in 2 turns"
		and String(awaiting[0]["severity"]) == HudAttentionVocab.ATTENTION_SEVERITY_WARN)
	h._assert_hud("orb: the row carries its battle as the panel subject",
		int(awaiting[0].get(HudAttentionVocab.ATTENTION_PANEL_SUBJECT, -1)) == id)
	h._hud._attention.on_turn_orb_focus(int(awaiting[0]["x"]), int(awaiting[0]["y"]), String(awaiting[0]["kind"]), id)
	h._assert_hud("orb: Jump reopens the battle panel", battles.is_battle_open())
	battles.close_battle_panel()
	h._hud.update_occupations([])
	h._hud.update_battles([])
	battles.reset_world_state()

func _oob_tree() -> void:
	var oob = h._hud.order_of_battle()
	var root := ArmyFx._unit(ArmyFx.ROOT, 0, "root", 0, "", "The Reed people", "", WAR_PARTY_WARRIORS, true, ArmyFx.ROOT, [])
	var party := ArmyFx._unit(WAR_PARTY_ID, ArmyFx.ROOT, "war_party", 0, "", "Reed Raiders", "", WAR_PARTY_WARRIORS, true,
		WAR_PARTY_ID, [])
	h._hud.update_army([root, party])
	oob.open_view(WAR_PARTY_ID)
	await h._settle()
	var chart: ArmyChart = oob.view_node().chart()
	h._assert_hud("oob: a war party under the root is a box in the tree",
		chart.has_box(WAR_PARTY_ID) and not chart._empty_label.visible)
	h._assert_hud("oob: it counts as an army, so the empty-state line is not shown", ArmyReport.armies([root, party]).size() == 1)
	await h._save("oob_war_party_only")
	h._hud.update_army([root])
	await h._settle()
	h._assert_hud("oob: with no unit but the root the empty-state line stays", chart._empty_label.visible)
	oob.close()
	h._hud.update_army([])

## One frame as `Main` applies it: the turn first, then the battles, then the occupations.
func _frame(turn: int, battles: Array, occupations: Array) -> void:
	h._hud.update_overlay(turn, {})
	h._hud.update_battles(battles)
	h._hud.update_occupations(occupations)

func _has_victory_block(battles: BattleController) -> bool:
	var panel: BattlePanel = battles.battle_panel()
	return panel != null and panel.find_child(HudCampStoryVocab.VICTORY_BLOCK_NAME, true, false) != null

## **A SETTLED CAMP BATTLE STAYS ON THE WIRE WHILE ITS CAMP IS OCCUPIED**, byte-identical each frame: asked once, never
## re-asked or re-badged, reachable every turn; a fresh client that first sees it late still gets it; it goes with the row.
func _kept_on_the_wire() -> void:
	var battles: BattleController = h._hud.battles()
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	battles.reset_world_state()
	h._hud.update_army(_units())
	var taken := BattleFx.unit_attacks(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	var id := int(taken[HudBattleVocab.BATTLE_ID_KEY])
	var surface := HudStageVocab.battle_surface(id)
	var first := TURN + 20
	_frame(first, [taken], _occupation())
	await h._settle()
	h._assert_hud("kept: first sight asks the stage once, with the victory block",
		stage.is_open(surface) and _has_victory_block(battles))
	battles.close_battle_panel()
	var marks_first := battles.battle_marks().size()
	var every_turn_ok := true
	var no_dupes := true
	for step in range(1, WAIT_TURNS + 1):
		_frame(first + step, [taken], _occupation())
		await h._settle()
		every_turn_ok = every_turn_ok and not stage.is_open(surface) and not stage.is_waiting(surface) and battles.holds(id) \
			and battles.battle_ids().size() == 1 and battles.battle_marks().size() == marks_first
		no_dupes = no_dupes and orb._battle_rows.is_empty()
		every_turn_ok = every_turn_ok and battles.reopen(id) and _has_victory_block(battles)
		battles.close_battle_panel()
	h._assert_hud("kept: on three later frames it is neither re-asked nor parked, its marks do not multiply, and reopens with the victory block",
		every_turn_ok)
	h._assert_hud("kept: a later turn adds no battle row to the orb (the occupation's row is the way)", no_dupes)
	_frame(first + WAIT_TURNS + 1, [], [])
	await h._settle()
	h._assert_hud("kept: occupation and battle gone leave no battle, mark or row",
		battles.battle_ids().is_empty() and battles.battle_marks().is_empty() and orb._battle_rows.is_empty()
		and not stage.is_open(surface))
	# A fresh client (restart / save load): it never saw the settling frame.
	battles.reset_world_state()
	h._hud.update_army(_units())
	_frame(first + 2, [taken], _occupation())
	await h._settle()
	h._assert_hud("fresh: a battle first seen late is held, asked once and carries the victory block",
		battles.holds(id) and stage.is_open(surface) and _has_victory_block(battles))
	battles.close_battle_panel()
	_frame(first + 3, [taken], _occupation())
	await h._settle()
	h._assert_hud("fresh: the next frame does not ask again, and Open reaches the victory block",
		not stage.is_open(surface) and battles.reopen(id) and _has_victory_block(battles)
		and battles.camp_battle_place(BattleFx.FOREIGN_CAMP).get("id", -1) == id)
	battles.close_battle_panel()
	_frame(first + 4, [], [])
	await h._settle()
	h._assert_hud("fresh: the row and the battle leaving takes its rows and marks away",
		battles.battle_ids().is_empty() and battles.battle_marks().is_empty() and orb._battle_rows.is_empty())
	battles.reset_world_state()
