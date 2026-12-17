extends RefCounted

## Battle and TOE fixtures, shaped as the native decoder writes them (`dict/battles.rs`,
## `dict/population.rs`). Shared by the `ui_preview` `battles` chapter and `band_panel_preview`'s
## real-input checks, so the two cannot disagree about what a battle row looks like.

## Tiredness the fixture groups carry unless a state names one: well under the amber line.
const FRESH_TIREDNESS := 0.2
## A tired army: past the amber line (`BATTLE_TIRED_WARN_SHARE`).
const TIRED_ARMY := 0.75
const BATTLE_ID := 7
## The Strength a standing fighter adds in a fixture group (the sim's `strength` of the group).
const STRENGTH_PER_STANDING := 4
const WOLF := "wolf"

## A pack contingent: the standing count at one attack figure, which the header's strength sums.
static func _contingent(standing: float, attack: float) -> Dictionary:
	return {"standing": standing, "attack": attack}

static func _group(kind: String, start: float, standing: float, killed: float, wounded: float,
		broken: bool, order: String, pursue: bool) -> Dictionary:
	return {
		HudBattleVocab.GROUP_KIND_KEY: kind,
		HudBattleVocab.GROUP_START_KEY: start,
		HudBattleVocab.GROUP_STANDING_KEY: standing,
		HudBattleVocab.GROUP_KILLED_KEY: killed,
		HudBattleVocab.GROUP_WOUNDED_KEY: wounded,
		HudBattleVocab.GROUP_BROKEN_KEY: broken,
		HudBattleVocab.GROUP_ORDER_KEY: order,
		HudBattleVocab.GROUP_PURSUE_KEY: pursue,
		HudBattleVocab.GROUP_FRONT_KEY: HudBattleVocab.FRONT_STRIKE_HARD,
		HudBattleVocab.GROUP_TIREDNESS_KEY: FRESH_TIREDNESS,
		HudBattleVocab.GROUP_SKILL_TIER_KEY: HudBattleVocab.SKILL_RAW,
		HudBattleVocab.GROUP_STRENGTH_KEY: roundi(standing * STRENGTH_PER_STANDING),
	}

## The loss share at which each group breaks, as the wire's `breakPoint` states it (every group carries
## one, the pack included). Deliberately three different values so a tick drawn off the wrong group's
## figure fails rather than coinciding.
const ARMY_BREAK_POINT := 0.5
const MILITIA_BREAK_POINT := 0.35
const PACK_BREAK_POINT := 0.2
## The pack's standing Strength (its two contingents, 3 x 4 + 2 x 6).
const PACK_STRENGTH := 24

## One camp battle. `outcome` is `HudBattleVocab.OUTCOME_*`. Every group carries `break_point`, the shape
## the decoded dict has.
static func battle(camp_band_id: int, outcome: String, army_order: String, army_pursue: bool,
		militia_broken: bool, surprised_defence: bool = false, surprised_attack: bool = false,
		army_tiredness: float = FRESH_TIREDNESS, army_front: String = HudBattleVocab.FRONT_STRIKE_HARD,
		militia_front: String = HudBattleVocab.FRONT_WEAR_DOWN) -> Dictionary:
	var army := _group(HudBattleVocab.GROUP_ARMY, 8.0, 6.0, 1.0, 2.0, false, army_order, army_pursue)
	army[HudBattleVocab.GROUP_BREAK_POINT_KEY] = ARMY_BREAK_POINT
	army[HudBattleVocab.GROUP_TIREDNESS_KEY] = army_tiredness
	army[HudBattleVocab.GROUP_FRONT_KEY] = army_front
	army[HudBattleVocab.GROUP_SKILL_TIER_KEY] = HudBattleVocab.SKILL_TRAINED
	var militia := _group(HudBattleVocab.GROUP_MILITIA, 6.0, 1.0, 4.0, 1.0, militia_broken,
		HudBattleVocab.ORDER_HOLD, false)
	militia[HudBattleVocab.GROUP_BREAK_POINT_KEY] = MILITIA_BREAK_POINT
	militia[HudBattleVocab.GROUP_FRONT_KEY] = militia_front
	var pack := _group(HudBattleVocab.GROUP_PACK, 9.0, 5.0, 3.0, 1.0, false, "", false)
	pack[HudBattleVocab.GROUP_BREAK_POINT_KEY] = PACK_BREAK_POINT
	pack["contingents"] = [_contingent(3.0, 4.0), _contingent(2.0, 6.0)]
	pack[HudBattleVocab.GROUP_STRENGTH_KEY] = PACK_STRENGTH
	return {
		HudBattleVocab.BATTLE_ID_KEY: BATTLE_ID,
		HudBattleVocab.BATTLE_CAMP_KEY: camp_band_id,
		HudBattleVocab.BATTLE_ATTACKER_KEY: WOLF,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 3,
		HudBattleVocab.BATTLE_OUTCOME_KEY: outcome,
		HudBattleVocab.BATTLE_GROUPS_KEY: [army, militia, pack],
		HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY: surprised_defence,
		HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY: surprised_attack,
	}

## The wire's pack naming: kind "pack", the species' display name, and its lowercase one-animal / plural names.
const PACK_ANIMAL := "grey wolf"
const PACK_ANIMALS := "grey wolves"
const PACK_NAME := "Grey Wolf Pack"

## A camp battle against a pack of wild animals, as the decoder sends it (`attacker_kind` "pack" + the animal names).
static func pack_battle(camp_band_id: int, outcome: String) -> Dictionary:
	var out := battle(camp_band_id, outcome, HudBattleVocab.ORDER_HOLD, true, false)
	out[HudBattleVocab.BATTLE_ATTACKER_KIND_KEY] = HudBattleVocab.ATTACKER_KIND_PACK
	out[HudBattleVocab.BATTLE_ATTACKER_NAME_KEY] = PACK_NAME
	out[HudBattleVocab.BATTLE_ATTACKER_ANIMAL_KEY] = PACK_ANIMAL
	out[HudBattleVocab.BATTLE_ATTACKER_ANIMALS_KEY] = PACK_ANIMALS
	return out

static func toe_row(stance: String, item: String, count: float, attack: float, defense: float) -> Dictionary:
	return {
		HudBattleVocab.TOE_ROW_STANCE_KEY: stance,
		HudBattleVocab.TOE_ROW_ITEM_KEY: item,
		HudBattleVocab.TOE_ROW_COUNT_KEY: count,
		HudBattleVocab.TOE_ROW_ATTACK_KEY: attack,
		HudBattleVocab.TOE_ROW_DEFENSE_KEY: defense,
	}

## The TOE rows a band with an armed and a bare-handed army (an empty `item` is bare hands) and a
## militia of workers.
static func with_toe(band: Dictionary, armed_short: float, militia_short: float) -> Dictionary:
	var out := band.duplicate(true)
	out[HudBattleVocab.ARMY_TOE_KEY] = [
		toe_row("defence", "spear", 5.0, 6.0, 2.0),
		toe_row("defence", "", 3.0, 1.0, 1.0),
	]
	out[HudBattleVocab.MILITIA_TOE_KEY] = [
		toe_row("defence", "", 4.0, 1.0, 1.0),
	]
	out[HudBattleVocab.ARMED_COUNT_KEY] = 5.0
	out[HudBattleVocab.ARMED_SHORT_KEY] = armed_short
	out[HudBattleVocab.MILITIA_SHORT_KEY] = militia_short
	return out


## The camp a unit marches on in the attacker-side battle (not one of the viewer's bands).
const FOREIGN_CAMP := 31
const FOREIGN_CAMP_NAME := "Cinderford"
## The viewer's unit that attacks it, and the rival unit that attacks the viewer's camp.
const MY_UNIT := 5
const MY_UNIT_NAME := "2nd Squad"
const RIVAL_UNIT := 900
const RIVAL_UNIT_NAME := "Riverfolk Spears"
const RIVAL_FACTION := 2
const UNIT_BATTLE_ID := 9

static func _unit_group(unit_id: int, start: float, standing: float, killed: float, wounded: float,
		broken: bool, order: String, pursue: bool) -> Dictionary:
	var group := _group(HudBattleVocab.GROUP_UNIT, start, standing, killed, wounded, broken, order, pursue)
	group[HudBattleVocab.GROUP_UNIT_ID_KEY] = unit_id
	group[HudBattleVocab.GROUP_UNIT_NAME_KEY] = MY_UNIT_NAME if unit_id == MY_UNIT else RIVAL_UNIT_NAME
	group[HudBattleVocab.GROUP_UNIT_FACTION_KEY] = 0 if unit_id == MY_UNIT else RIVAL_FACTION
	group[HudBattleVocab.GROUP_BREAK_POINT_KEY] = ARMY_BREAK_POINT
	group[HudBattleVocab.GROUP_SKILL_TIER_KEY] = HudBattleVocab.SKILL_TRAINED
	group["contingents"] = [_contingent(standing, 5.0)]
	group[HudBattleVocab.GROUP_STRENGTH_KEY] = roundi(standing * 5.0)
	return group

## **The viewer's unit attacks another people's camp.** The camp is not the viewer's: its army and militia
## are the enemy's, the unit group is the viewer's own.
static func unit_attacks(outcome: String = HudBattleVocab.OUTCOME_ONGOING) -> Dictionary:
	var mine := _unit_group(MY_UNIT, 8.0, 6.0, 1.0, 1.0, false, HudBattleVocab.ORDER_HOLD, true)
	var army := _group(HudBattleVocab.GROUP_ARMY, 7.0, 4.0, 2.0, 1.0, false, HudBattleVocab.ORDER_HOLD, false)
	army[HudBattleVocab.GROUP_BREAK_POINT_KEY] = ARMY_BREAK_POINT
	var militia := _group(HudBattleVocab.GROUP_MILITIA, 4.0, 3.0, 1.0, 0.0, false, HudBattleVocab.ORDER_HOLD, false)
	militia[HudBattleVocab.GROUP_BREAK_POINT_KEY] = MILITIA_BREAK_POINT
	return {
		HudBattleVocab.BATTLE_ID_KEY: UNIT_BATTLE_ID,
		HudBattleVocab.BATTLE_CAMP_KEY: FOREIGN_CAMP,
		HudBattleVocab.BATTLE_ATTACKER_KEY: "unit-%d" % MY_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_KIND_KEY: HudBattleVocab.ATTACKER_KIND_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY: 0,
		HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY: true,
		HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY: MY_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_NAME_KEY: MY_UNIT_NAME,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 2,
		HudBattleVocab.BATTLE_OUTCOME_KEY: outcome,
		HudBattleVocab.BATTLE_GROUPS_KEY: [mine, army, militia],
		HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY: false,
		HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY: false,
	}

## **Another people's unit attacks the viewer's camp.** The camp's army and militia are the viewer's; the
## unit group is the attacker's (its unit is not in the viewer's army section).
static func unit_attacked(camp_band_id: int) -> Dictionary:
	var army := _group(HudBattleVocab.GROUP_ARMY, 8.0, 6.0, 1.0, 1.0, false, HudBattleVocab.ORDER_HOLD, true)
	army[HudBattleVocab.GROUP_BREAK_POINT_KEY] = ARMY_BREAK_POINT
	army[HudBattleVocab.GROUP_SKILL_TIER_KEY] = HudBattleVocab.SKILL_TRAINED
	var militia := _group(HudBattleVocab.GROUP_MILITIA, 6.0, 4.0, 2.0, 0.0, false, HudBattleVocab.ORDER_HOLD, false)
	militia[HudBattleVocab.GROUP_BREAK_POINT_KEY] = MILITIA_BREAK_POINT
	var theirs := _unit_group(RIVAL_UNIT, 10.0, 7.0, 2.0, 1.0, false, HudBattleVocab.ORDER_HOLD, false)
	return {
		HudBattleVocab.BATTLE_ID_KEY: UNIT_BATTLE_ID + 1,
		HudBattleVocab.BATTLE_CAMP_KEY: camp_band_id,
		HudBattleVocab.BATTLE_ATTACKER_KEY: "unit-%d" % RIVAL_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_KIND_KEY: HudBattleVocab.ATTACKER_KIND_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY: RIVAL_FACTION,
		HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY: true,
		HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY: RIVAL_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_NAME_KEY: RIVAL_UNIT_NAME,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 1,
		HudBattleVocab.BATTLE_OUTCOME_KEY: HudBattleVocab.OUTCOME_ONGOING,
		HudBattleVocab.BATTLE_GROUPS_KEY: [army, militia, theirs],
		HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY: false,
		HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY: false,
	}

## The hex a field battle is fought on.
const FIELD_X := 33
const FIELD_Y := 9
const FIELD_BATTLE_ID := 11

## **A battle in the open** (`siteKind` "field", camp 0): both sides are Unit groups, the viewer's own
## (`MY_UNIT`, in the army section) and the other people's (`RIVAL_UNIT`). `attacker_mine` says whose unit
## is the lower id, i.e. the attacking side; `outcome` is `HudBattleVocab.OUTCOME_*` (`camp_taken` = the
## attacking side prevailed).
static func field_battle(attacker_mine: bool, outcome: String = HudBattleVocab.OUTCOME_ONGOING) -> Dictionary:
	var mine := _unit_group(MY_UNIT, 8.0, 6.0, 1.0, 1.0, false, HudBattleVocab.ORDER_HOLD, true)
	var theirs := _unit_group(RIVAL_UNIT, 10.0, 7.0, 2.0, 1.0, false, HudBattleVocab.ORDER_HOLD, false)
	var attacker_unit := MY_UNIT if attacker_mine else RIVAL_UNIT
	return {
		HudBattleVocab.BATTLE_ID_KEY: FIELD_BATTLE_ID,
		HudBattleVocab.BATTLE_CAMP_KEY: 0,
		HudBattleVocab.BATTLE_SITE_KEY: HudBattleVocab.SITE_FIELD,
		HudBattleVocab.BATTLE_FIELD_X_KEY: FIELD_X,
		HudBattleVocab.BATTLE_FIELD_Y_KEY: FIELD_Y,
		HudBattleVocab.BATTLE_ATTACKER_KEY: "unit-%d" % attacker_unit,
		HudBattleVocab.BATTLE_ATTACKER_KIND_KEY: HudBattleVocab.ATTACKER_KIND_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY: 0 if attacker_mine else RIVAL_FACTION,
		HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY: true,
		HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY: attacker_unit,
		HudBattleVocab.BATTLE_ATTACKER_NAME_KEY: MY_UNIT_NAME if attacker_mine else RIVAL_UNIT_NAME,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 2,
		HudBattleVocab.BATTLE_OUTCOME_KEY: outcome,
		HudBattleVocab.BATTLE_GROUPS_KEY: [mine, theirs],
		HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY: false,
		HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY: false,
	}

# ---- an ONLOOKER's battles: two other peoples fight where the viewer can see, neither side its own ----------------

const ONLOOKER_BATTLE_ID := 21
const ONLOOKER_SECOND_BATTLE_ID := 22
const ONLOOKER_CAMP_BATTLE_ID := 23
const ONLOOKER_CAMP_BAND := 55
const ONLOOKER_CAMP_NAME := "Eastmarch"
const ONLOOKER_CAMP_FACTION := 3
## The unmet people's camp hex, on the wire (`camp_x` / `camp_y`); no band of the viewer's stands there.
const ONLOOKER_CAMP_X := 7
const ONLOOKER_CAMP_Y := 9
const ONLOOKER_ATTACKER_FACTION := 4
const ONLOOKER_CAMP_UNIT := 930
const ONLOOKER_ATTACKER_UNIT := 931
const ONLOOKER_CAMP_PEOPLE := "Ashfolk"
const ONLOOKER_ATTACKER_PEOPLE := "Reedwalkers"

static func _onlooker_unit(unit_id: int, faction: int, name: String, start: float, standing: float, killed: float,
		wounded: float) -> Dictionary:
	var group := _unit_group(unit_id, start, standing, killed, wounded, false, HudBattleVocab.ORDER_HOLD, false)
	group[HudBattleVocab.GROUP_UNIT_NAME_KEY] = name
	group[HudBattleVocab.GROUP_UNIT_FACTION_KEY] = faction
	return group

## **A battle in the open between two OTHER peoples** (`camp` 0, both groups are units, neither the viewer's), on hex `(x, y)`.
static func onlooker_field_battle(x: int, y: int, id: int = ONLOOKER_BATTLE_ID,
		outcome: String = HudBattleVocab.OUTCOME_ONGOING) -> Dictionary:
	var camp_side := _onlooker_unit(ONLOOKER_CAMP_UNIT, ONLOOKER_CAMP_FACTION, "Ashfolk Spears", 9.0, 6.0, 2.0, 1.0)
	var attackers := _onlooker_unit(ONLOOKER_ATTACKER_UNIT, ONLOOKER_ATTACKER_FACTION, "Reed Raiders", 11.0, 7.0, 3.0, 1.0)
	return {
		HudBattleVocab.BATTLE_ID_KEY: id,
		HudBattleVocab.BATTLE_CAMP_KEY: 0,
		HudBattleVocab.BATTLE_SITE_KEY: HudBattleVocab.SITE_FIELD,
		HudBattleVocab.BATTLE_FIELD_X_KEY: x,
		HudBattleVocab.BATTLE_FIELD_Y_KEY: y,
		HudBattleVocab.BATTLE_ATTACKER_KEY: "unit-%d" % ONLOOKER_ATTACKER_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_KIND_KEY: HudBattleVocab.ATTACKER_KIND_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_FACTION_KEY: ONLOOKER_ATTACKER_FACTION,
		HudBattleVocab.BATTLE_HAS_ATTACKER_FACTION_KEY: true,
		HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY: ONLOOKER_ATTACKER_UNIT,
		HudBattleVocab.BATTLE_ATTACKER_NAME_KEY: "Reed Raiders",
		HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY: false,
		HudBattleVocab.BATTLE_CAMP_FACTION_KEY: 0,
		HudBattleVocab.BATTLE_CAMP_NAME_KEY: "",
		HudBattleVocab.BATTLE_CAMP_X_KEY: 0,
		HudBattleVocab.BATTLE_CAMP_Y_KEY: 0,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 2,
		HudBattleVocab.BATTLE_OUTCOME_KEY: outcome,
		HudBattleVocab.BATTLE_GROUPS_KEY: [camp_side, attackers],
		HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY: false,
		HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY: false,
	}

## **A camp of another people attacked by a third's unit**: the camp band is not the viewer's, the wire names its people and
## the band (`camp_faction`, `camp_name`).
static func onlooker_camp_battle(outcome: String = HudBattleVocab.OUTCOME_ONGOING) -> Dictionary:
	var army := _group(HudBattleVocab.GROUP_ARMY, 8.0, 6.0, 1.0, 1.0, false, HudBattleVocab.ORDER_HOLD, true)
	army[HudBattleVocab.GROUP_BREAK_POINT_KEY] = ARMY_BREAK_POINT
	var militia := _group(HudBattleVocab.GROUP_MILITIA, 6.0, 4.0, 2.0, 0.0, false, HudBattleVocab.ORDER_HOLD, false)
	militia[HudBattleVocab.GROUP_BREAK_POINT_KEY] = MILITIA_BREAK_POINT
	var attackers := _onlooker_unit(ONLOOKER_ATTACKER_UNIT, ONLOOKER_ATTACKER_FACTION, "Reed Raiders", 11.0, 7.0, 3.0, 1.0)
	var out := onlooker_field_battle(0, 0, ONLOOKER_CAMP_BATTLE_ID, outcome)
	out.erase(HudBattleVocab.BATTLE_SITE_KEY)
	out.erase(HudBattleVocab.BATTLE_FIELD_X_KEY)
	out.erase(HudBattleVocab.BATTLE_FIELD_Y_KEY)
	out[HudBattleVocab.BATTLE_CAMP_KEY] = ONLOOKER_CAMP_BAND
	out[HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY] = true
	out[HudBattleVocab.BATTLE_CAMP_FACTION_KEY] = ONLOOKER_CAMP_FACTION
	out[HudBattleVocab.BATTLE_CAMP_NAME_KEY] = ONLOOKER_CAMP_NAME
	out[HudBattleVocab.BATTLE_CAMP_X_KEY] = ONLOOKER_CAMP_X
	out[HudBattleVocab.BATTLE_CAMP_Y_KEY] = ONLOOKER_CAMP_Y
	out[HudBattleVocab.BATTLE_GROUPS_KEY] = [army, militia, attackers]
	return out
