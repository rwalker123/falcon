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

static func _round(n: int, you: Array, them: Array, you_broke: bool, them_broke: bool) -> Dictionary:
	var groups: Array = []
	for stand in you:
		groups.append({"kind": "army", "standing": float(stand), "broken": you_broke})
	for stand in them:
		groups.append({"kind": "unit", "standing": float(stand), "broken": them_broke})
	return {"round": n, "groups": groups}

## A settled camp battle with a round log: the camp's army (8) and militia (6) against a unit (14).
static func battle(camp_id: int, outcome: String, rounds: int) -> Dictionary:
	var fx := preload("res://tools/ui_preview/fixtures_battle.gd")
	var out: Dictionary = fx.unit_attacked(camp_id)
	out[HudBattleVocab.BATTLE_OUTCOME_KEY] = outcome
	out[HudBattleVocab.BATTLE_ROUNDS_KEY] = rounds
	var log: Array = []
	if rounds == SOLE_ROUND:
		log.append(_round(1, [4, 3], [0], false, true))
	else:
		log.append(_round(1, [7, 5], [11], false, false))
		log.append(_round(2, [5, 3], [6], false, false))
		log.append(_round(3, [3, 1], [0], outcome != HudBattleVocab.OUTCOME_CAMP_TAKEN,
			outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN))
	out["round_log"] = log
	return out

static func occupations(band_id: int, band_name: String, decide_by: int) -> Array:
	return [{"band": band_id, "band_name": band_name, "faction": 1, "unit": ENEMY_UNIT,
		"unit_name": ENEMY_NAME, "people_name": ENEMY_PEOPLE, "since_turn": 5, "decide_by_turn": decide_by}]
