extends RefCounted

## Battle and TOE fixtures, shaped as the native decoder writes them (`dict/battles.rs`,
## `dict/population.rs`). Shared by the `ui_preview` `battles` chapter and `band_panel_preview`'s
## real-input checks, so the two cannot disagree about what a battle row looks like.

## Tiredness the fixture groups carry unless a state names one: well under the amber line.
const FRESH_TIREDNESS := 0.2
## A tired army: past the amber line (`BATTLE_TIRED_WARN_SHARE`).
const TIRED_ARMY := 0.75
const BATTLE_ID := 7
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
	}

## The loss share at which each group breaks, as the wire's `breakPoint` states it (every group carries
## one, the pack included). Deliberately three different values so a tick drawn off the wrong group's
## figure fails rather than coinciding.
const ARMY_BREAK_POINT := 0.5
const MILITIA_BREAK_POINT := 0.35
const PACK_BREAK_POINT := 0.2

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
