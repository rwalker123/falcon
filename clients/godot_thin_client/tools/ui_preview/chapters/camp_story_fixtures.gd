extends RefCounted

## Fixtures for the camp-under-attack story, shaped as the native decoder writes them (`dict/battles.rs`).
## Pure static data: the `camp_story` chapter feeds them to the real HUD.

const CAMP_X := 40
const CAMP_Y := 12
const ENEMY_UNIT := 77
const ENEMY_NAME := "Spear company"
const ENEMY_PEOPLE := "Riverfolk"
const ENEMY_SIZE := 14
const HOME_WARRIORS := 8
## The camp's Strength as the sim states it (`camp_strength`): its home guard plus the militia it would call, weapon-weighted.
const CAMP_STRENGTH := 21
## The home Squads' Strength alone (`guard_strength`), without the militia.
const GUARD_STRENGTH := 15
const ENEMY_STRENGTH_LOW := 24
const ENEMY_STRENGTH_HIGH := 32
const HOME_UNIT_ID := 3
const CAMP_WORKERS := 40
const ROUND_COUNT := 3
const SOLE_ROUND := 1
## The synthetic key the server gives an enemy recon party in the sighted list (2^62 + a band id).
const SCOUTS_UNIT := (1 << 62) + 9
const SCOUTS_NAME := "Riverfolk recon"
const SCOUTS_HANDS := 3
const WOUNDED := 12
const UNFIT := 3
const UNABLE := 1
const SCOUTS_X_OFFSET := 4
const SCOUTS_Y_OFFSET := 2

static func camp() -> Dictionary:
	var band := BandFx_band()
	band["current_x"] = CAMP_X
	band["current_y"] = CAMP_Y
	band["working_age"] = CAMP_WORKERS + HOME_WARRIORS
	# Every hand on a job (no idle worker), as a playtest scenario opens: recon may still take one (the sim's
	# `spare_workers`, working hands less soldiers).
	band["idle_workers"] = 0
	band["spare_workers"] = CAMP_WORKERS
	band["morale"] = 0.82
	band["camp_strength"] = CAMP_STRENGTH
	band["guard_strength"] = GUARD_STRENGTH
	return band

static func BandFx_band() -> Dictionary:
	return preload("res://tools/ui_preview/fixtures_band.gd").band_fixture()

## `standing` is the unit's whole row, `wounded` of whom are out of the fight (the wire's `warriors` / `wounded`).
static func units(band_id: int, standing: int, full: int, fallen: int, has_battle: bool, status: String,
		wounded: int = 0) -> Array:
	var home := {
		"id": HOME_UNIT_ID, "parent": 2, "kind": "squad", "level": 0, "level_word": "Squad", "name": "Ashfell Squad",
		"leader": "", "home_band": band_id, "has_home_band": true, "station_band": band_id, "has_station": true,
		"walking_to": 0, "walk_turns_left": 0, "soldiers_want": full, "warriors": standing, "own_orders": false,
		"orders_from": 2, "defence_share": 0.6, "front_order": "strike_hard", "pursue": false, "requested": [],
		"status": status, "target_band": 0, "target_name": "", "food_turns": 0, "in_supply": false,
		"battle": 0, "morale": 1.0, "fatigue": 0.0, "routed": false,
		"fallen_last_battle": fallen, "strength_last_battle": standing + fallen + 3, "last_battle_turn": 4, "has_battle": has_battle,
		"break_point": 0.5, "wounded": wounded,
	}
	var drafted := home.duplicate()
	drafted["id"] = 4
	drafted["kind"] = "squad"
	drafted["name"] = "1st Squad"
	drafted["has_home_band"] = false
	drafted["has_station"] = false
	drafted["warriors"] = 0
	drafted["wounded"] = 0
	drafted["fallen_last_battle"] = full
	drafted["strength_last_battle"] = full
	drafted["soldiers_want"] = full
	drafted["has_battle"] = true
	drafted["status"] = "home"
	drafted["routed"] = true
	var band_unit := home.duplicate()
	band_unit["id"] = 2
	band_unit["kind"] = "guard"
	band_unit["level"] = 1
	band_unit["level_word"] = "Platoon"
	band_unit["has_home_band"] = false
	band_unit["has_station"] = false
	band_unit["soldiers_want"] = 0
	band_unit["parent"] = 1
	band_unit["name"] = "Saltmarch Platoon"
	band_unit["has_battle"] = false
	band_unit["wounded"] = 0
	# The wire always carries the people's box (`root`) the guard hangs from; the chart draws the armies under it.
	var root := band_unit.duplicate()
	root["id"] = 1
	root["parent"] = 0
	root["kind"] = "root"
	root["level"] = 0
	root["level_word"] = ""
	root["name"] = "The Reed people"
	return [root, band_unit, home, drafted]

## One sighted army heading for `band_id`, `away` hexes off (0 away and `at_gates` = at the gates).
static func sighted(band_id: int, away: int, at_gates: bool) -> Array:
	return [{
		"unit": ENEMY_UNIT, "faction": 1, "unit_name": ENEMY_NAME, "people_name": ENEMY_PEOPLE,
		"x": CAMP_X - away, "y": CAMP_Y, "size_low": ENEMY_SIZE, "size_high": ENEMY_SIZE, "first_seen_turn": 3, "in_sight": true,
		"status": "at_gates" if at_gates else "marching",
		"toward_band": band_id, "toward_band_name": String(camp().get("name", "")),
		"hexes_away": away, "turns_to_reach": maxi(away - 1, 1), "kind": "army",
		"has_strength": true, "strength_low": ENEMY_STRENGTH_LOW, "strength_high": ENEMY_STRENGTH_HIGH,
		"has_readiness": false, "readiness": 0.0, "readiness_word": "", "fatigue": 0.0, "made_out": false, "chain": [],
	}]

## An enemy recon party in sight, as the sighted list carries it (`kind` scouts, `size_low`/`size_high` its working hands).
static func scouts() -> Dictionary:
	return {
		"unit": SCOUTS_UNIT, "faction": 1, "unit_name": SCOUTS_NAME, "people_name": ENEMY_PEOPLE,
		"x": CAMP_X - SCOUTS_X_OFFSET, "y": CAMP_Y + SCOUTS_Y_OFFSET, "size_low": SCOUTS_HANDS, "size_high": SCOUTS_HANDS, "first_seen_turn": 3,
		"in_sight": true, "level": 0, "level_word": "recon", "status": "following", "kind": "scouts",
		"toward_band": 0, "toward_band_name": "", "hexes_away": 0, "turns_to_reach": 0,
	}

## One of the viewer's own scout parties that follows the sighted army (`expedition_follow_unit` is the army's key).
static func recon_party(band_id: int) -> Dictionary:
	var party := camp().duplicate(true)
	party["is_expedition"] = true
	party["expedition_mission"] = "scout"
	party["expedition_phase"] = "outbound"
	party["expedition_follow_unit"] = ENEMY_UNIT
	party["name"] = String(camp().get("name", ""))
	party["home_band_entity"] = band_id
	return party

## One group's ledger after a round: `standing`, cumulative `killed`, cumulative `wounded`.
static func _led(standing: int, killed: int, wounded: int, broken: bool = false) -> Dictionary:
	return {"standing": float(standing), "killed": float(killed), "wounded": float(wounded), "broken": broken}

## The tick a fixture battle begins on; each round row is stamped with the tick it was fought on (the sim's `turn`).
const STARTED_TURN := 10

## One round-log entry: the groups (camp army, camp militia, the attacking unit) and the camp's hidden people lost so far.
static func _round(n: int, army: Dictionary, militia: Dictionary, them: Dictionary, hidden_killed: int,
		hidden_wounded: int) -> Dictionary:
	return {"round": n, "turn": STARTED_TURN, "groups": [army, militia, them], "hidden_killed": float(hidden_killed),
		"hidden_wounded": float(hidden_wounded)}

## A camp battle with a round log, the camp's army (8) and militia (6) against a unit (14). Every ledger is cumulative
## and the battle's own groups carry the LAST round's, as the server writes them. A one-round battle is the Rushford
## fight: yours 7 dead (6 fighters + 1 hidden) and 1 wounded, theirs 4 dead and 1 wounded.
static func battle(camp_id: int, outcome: String, rounds: int) -> Dictionary:
	var fx := preload("res://tools/ui_preview/fixtures_battle.gd")
	var out: Dictionary = fx.unit_attacked(camp_id)
	out[HudBattleVocab.BATTLE_OUTCOME_KEY] = outcome
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = rounds
	out[HudBattleVocab.BATTLE_STARTED_TURN_KEY] = STARTED_TURN
	var log: Array = []
	if rounds == SOLE_ROUND:
		log.append(_round(1, _led(4, 3, 1), _led(3, 3, 0), _led(9, 4, 1, true), 1, 0))
	else:
		var taken := outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN
		log.append(_round(1, _led(7, 0, 1), _led(5, 1, 0), _led(11, 2, 1), 0, 0))
		log.append(_round(2, _led(5, 1, 2), _led(3, 2, 1), _led(6, 6, 2), 1, 0))
		# The camp is taken when the camp's own groups broke, held when the attacking unit did.
		var them_last := _led(5, 7, 2) if taken else _led(0, 11, 3, true)
		log.append(_round(3, _led(3, 3, 2, taken), _led(1, 4, 1, taken), them_last, 2, 1))
	out["round_log"] = log
	var last: Dictionary = log[log.size() - 1]
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	var starts := [8.0, 6.0, float(ENEMY_SIZE)]
	for index in range(groups.size()):
		var ledger: Dictionary = last["groups"][index]
		groups[index][HudBattleVocab.GROUP_START_KEY] = starts[index]
		groups[index][HudBattleVocab.GROUP_STANDING_KEY] = ledger["standing"]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
		groups[index][HudBattleVocab.GROUP_BROKEN_KEY] = ledger["broken"]
	out["hidden_killed"] = last["hidden_killed"]
	out["hidden_wounded"] = last["hidden_wounded"]
	return out

## **A LARGE BATTLE**: the camp's army (40) and militia (70) against a unit of 150, five rounds, held. The per-round deltas are
## `[killed, wounded]` for the army, the militia and the attackers; the log's ledgers are cumulative over them, standing is
## what is left of the start, and the camp's hidden people (non-combatants) fall in rounds 3 to 5. The whole fight is hundreds
## of people, so a panel that draws one figure per person cannot show it.
const LARGE_ARMY := 40
const LARGE_MILITIA := 70
const LARGE_THEM := 150
const LARGE_DELTAS := [
	[[2, 4], [4, 5], [10, 8]],
	[[3, 4], [5, 3], [12, 9]],
	[[2, 3], [6, 4], [15, 6]],
	[[1, 2], [3, 1], [20, 10]],
	[[0, 1], [1, 1], [8, 4]],
]
const LARGE_HIDDEN_KILLED := [0, 0, 2, 2, 3]
const LARGE_HIDDEN_WOUNDED := [0, 0, 0, 1, 1]
static func large_battle(camp_id: int, outcome: String = HudBattleVocab.OUTCOME_CAMP_HELD) -> Dictionary:
	var fx := preload("res://tools/ui_preview/fixtures_battle.gd")
	var out: Dictionary = fx.unit_attacked(camp_id)
	out[HudBattleVocab.BATTLE_OUTCOME_KEY] = outcome
	out[HudBattleVocab.BATTLE_STARTED_TURN_KEY] = STARTED_TURN
	var starts := [float(LARGE_ARMY), float(LARGE_MILITIA), float(LARGE_THEM)]
	var killed := [0, 0, 0]
	var hurt := [0, 0, 0]
	var log: Array = []
	for round_index in range(LARGE_DELTAS.size()):
		var ledgers: Array = []
		for side in range(3):
			killed[side] += int(LARGE_DELTAS[round_index][side][0])
			hurt[side] += int(LARGE_DELTAS[round_index][side][1])
			var last := round_index == LARGE_DELTAS.size() - 1
			ledgers.append(_led(int(starts[side]) - killed[side] - hurt[side], killed[side], hurt[side],
				last and outcome == HudBattleVocab.OUTCOME_CAMP_HELD and side == 2))
		log.append(_round(round_index + 1, ledgers[0], ledgers[1], ledgers[2], LARGE_HIDDEN_KILLED[round_index],
			LARGE_HIDDEN_WOUNDED[round_index]))
	out["round_log"] = log
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = log.size()
	var final: Dictionary = log[log.size() - 1]
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	for index in range(groups.size()):
		var ledger: Dictionary = final["groups"][index]
		groups[index][HudBattleVocab.GROUP_START_KEY] = starts[index]
		groups[index][HudBattleVocab.GROUP_STANDING_KEY] = ledger["standing"]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
		groups[index][HudBattleVocab.GROUP_BROKEN_KEY] = ledger["broken"]
	out["hidden_killed"] = final["hidden_killed"]
	out["hidden_wounded"] = final["hidden_wounded"]
	return out

## **THE BIGGEST FIGHT A PANEL HAS TO HOLD**: army 400 and militia 700 against 1500, two turns of three rounds, dead and
## wounded in the hundreds on both sides and every line broken on the last round.
const HUGE_STARTS := [400, 700, 1500]
const HUGE_PER_TURN := 3
const HUGE_ROUNDS := 6
## `[killed, wounded]` a round for the army, the militia and the attackers.
const HUGE_DELTA := [[24, 19], [41, 33], [88, 61]]
static func huge_battle(camp_id: int, outcome: String = HudBattleVocab.OUTCOME_CAMP_HELD) -> Dictionary:
	var fx := preload("res://tools/ui_preview/fixtures_battle.gd")
	var out: Dictionary = fx.unit_attacked(camp_id)
	out[HudBattleVocab.BATTLE_OUTCOME_KEY] = outcome
	out[HudBattleVocab.BATTLE_STARTED_TURN_KEY] = STARTED_TURN
	var log: Array = []
	for round_index in range(HUGE_ROUNDS):
		var ledgers: Array = []
		for side in range(HUGE_STARTS.size()):
			var killed: int = int(HUGE_DELTA[side][0]) * (round_index + 1)
			var hurt: int = int(HUGE_DELTA[side][1]) * (round_index + 1)
			ledgers.append(_led(int(HUGE_STARTS[side]) - killed - hurt, killed, hurt, round_index == HUGE_ROUNDS - 1))
		var row := _round(round_index + 1, ledgers[0], ledgers[1], ledgers[2], 0, 0)
		row["turn"] = STARTED_TURN + round_index / HUGE_PER_TURN
		log.append(row)
	out["round_log"] = log
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = log.size()
	var final: Dictionary = log[log.size() - 1]
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	for index in range(groups.size()):
		var ledger: Dictionary = final["groups"][index]
		groups[index][HudBattleVocab.GROUP_START_KEY] = float(HUGE_STARTS[index])
		groups[index][HudBattleVocab.GROUP_STANDING_KEY] = ledger["standing"]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
		groups[index][HudBattleVocab.GROUP_BROKEN_KEY] = ledger["broken"]
	out["hidden_killed"] = final["hidden_killed"]
	out["hidden_wounded"] = final["hidden_wounded"]
	return out

## The battle as it stood after its first `rounds` rounds (an earlier turn's frame): the log up to there and the groups'
## and hidden ledgers of that round.
static func at_round(full: Dictionary, rounds: int) -> Dictionary:
	var out: Dictionary = full.duplicate(true)
	var log: Array = (full["round_log"] as Array).slice(0, rounds)
	out["round_log"] = log
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = rounds
	var last: Dictionary = log[log.size() - 1]
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	for index in range(groups.size()):
		var ledger: Dictionary = last["groups"][index]
		groups[index][HudBattleVocab.GROUP_STANDING_KEY] = ledger["standing"]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
		groups[index][HudBattleVocab.GROUP_BROKEN_KEY] = ledger["broken"]
	out["hidden_killed"] = last["hidden_killed"]
	out["hidden_wounded"] = last["hidden_wounded"]
	return out

## The battle's NEXT turn, in the sim's shape: the log keeps EVERY round since the battle began, and the rounds after the
## first `earlier` are stamped one turn on from the start (rounds before them keep the starting turn).
static func later_turn(full: Dictionary, earlier: int) -> Dictionary:
	var out: Dictionary = full.duplicate(true)
	var log: Array = out["round_log"]
	for index in range(log.size()):
		(log[index] as Dictionary)["turn"] = STARTED_TURN + (1 if index >= earlier else 0)
	return out

## A battle of `turns` turns with `per_turn` rounds each, the camp's army (40) and militia (70) against a unit of 150, the
## log holding EVERY round oldest first, each row stamped with its turn and the round cumulative. The losses are a small
## fixed delta a round, so no group runs out in a long fight.
const MULTI_DELTA := [[0, 1], [1, 1], [3, 3]]
static func multi_turn_battle(camp_id: int, turns: int, per_turn: int, outcome: String = HudBattleVocab.OUTCOME_ONGOING) -> Dictionary:
	var fx := preload("res://tools/ui_preview/fixtures_battle.gd")
	var out: Dictionary = fx.unit_attacked(camp_id)
	out[HudBattleVocab.BATTLE_OUTCOME_KEY] = outcome
	out[HudBattleVocab.BATTLE_STARTED_TURN_KEY] = STARTED_TURN
	var starts := [float(LARGE_ARMY), float(LARGE_MILITIA), float(LARGE_THEM)]
	var killed := [0, 0, 0]
	var hurt := [0, 0, 0]
	var log: Array = []
	for round_index in range(turns * per_turn):
		var ledgers: Array = []
		for side in range(3):
			killed[side] += int(MULTI_DELTA[side][0])
			hurt[side] += int(MULTI_DELTA[side][1])
			ledgers.append(_led(int(starts[side]) - killed[side] - hurt[side], killed[side], hurt[side]))
		var row := _round(round_index + 1, ledgers[0], ledgers[1], ledgers[2], 0, 0)
		row["turn"] = STARTED_TURN + round_index / per_turn
		log.append(row)
	out["round_log"] = log
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = log.size()
	var final: Dictionary = log[log.size() - 1]
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	for index in range(groups.size()):
		var ledger: Dictionary = final["groups"][index]
		groups[index][HudBattleVocab.GROUP_START_KEY] = starts[index]
		groups[index][HudBattleVocab.GROUP_STANDING_KEY] = ledger["standing"]
		groups[index][HudBattleVocab.GROUP_KILLED_KEY] = ledger["killed"]
		groups[index][HudBattleVocab.GROUP_WOUNDED_KEY] = ledger["wounded"]
		groups[index][HudBattleVocab.GROUP_BROKEN_KEY] = ledger["broken"]
	out["hidden_killed"] = final["hidden_killed"]
	out["hidden_wounded"] = final["hidden_wounded"]
	return out

## The people a reinforcement brings (a fourth group, the camp's, joining on the battle's second turn).
const REINFORCEMENT_START := 20
## A two-turn fight in which a group JOINS on turn 2: the battle's `groups` gain a fourth (the camp's), turn 1's rows carry
## only the first three and turn 2's rows all four, the sim's shape (groups are only appended). Turn 1 has `per_turn` rounds
## and so does turn 2.
static func reinforced_battle(camp_id: int, per_turn: int) -> Dictionary:
	var out: Dictionary = multi_turn_battle(camp_id, 2, per_turn)
	var log: Array = out["round_log"]
	var killed := 0
	var hurt := 0
	for row_variant in log:
		var row: Dictionary = row_variant
		if int(row["turn"]) <= STARTED_TURN:
			continue
		hurt += 1
		(row["groups"] as Array).append(_led(REINFORCEMENT_START - killed - hurt, killed, hurt))
	var groups: Array = out[HudBattleVocab.BATTLE_GROUPS_KEY]
	var joiner: Dictionary = (groups[1] as Dictionary).duplicate(true)
	joiner[HudBattleVocab.GROUP_START_KEY] = float(REINFORCEMENT_START)
	joiner[HudBattleVocab.GROUP_STANDING_KEY] = float(REINFORCEMENT_START - killed - hurt)
	joiner[HudBattleVocab.GROUP_KILLED_KEY] = float(killed)
	joiner[HudBattleVocab.GROUP_WOUNDED_KEY] = float(hurt)
	groups.append(joiner)
	return out

static func occupations(band_id: int, band_name: String, decide_by: int) -> Array:
	return [{"band": band_id, "band_name": band_name, "faction": 1, "unit": ENEMY_UNIT,
		"unit_name": ENEMY_NAME, "people_name": ENEMY_PEOPLE, "since_turn": 5, "decide_by_turn": decide_by}]
