extends RefCounted

## Battle and TOE fixtures, shaped as the native decoder writes them (`dict/battles.rs`,
## `dict/population.rs`). Shared by the `ui_preview` `battles` chapter and `band_panel_preview`'s
## real-input checks, so the two cannot disagree about what a battle row looks like.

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
	}

## One camp battle. `outcome` is `HudBattleVocab.OUTCOME_*`. The army carries a `break_point` share so
## the bar's tick is drawn; the militia and the pack do not, which is the wire's own shape today.
static func battle(camp_band_id: int, outcome: String, army_order: String, army_pursue: bool,
		militia_broken: bool) -> Dictionary:
	var army := _group(HudBattleVocab.GROUP_ARMY, 8.0, 6.0, 1.0, 2.0, false, army_order, army_pursue)
	army[HudBattleVocab.GROUP_BREAK_POINT_KEY] = 0.5
	var militia := _group(HudBattleVocab.GROUP_MILITIA, 6.0, 1.0, 4.0, 1.0, militia_broken,
		HudBattleVocab.ORDER_HOLD, false)
	var pack := _group(HudBattleVocab.GROUP_PACK, 9.0, 5.0, 3.0, 1.0, false, "", false)
	pack["contingents"] = [_contingent(3.0, 4.0), _contingent(2.0, 6.0)]
	return {
		HudBattleVocab.BATTLE_ID_KEY: BATTLE_ID,
		HudBattleVocab.BATTLE_CAMP_KEY: camp_band_id,
		HudBattleVocab.BATTLE_ATTACKER_KEY: WOLF,
		HudBattleVocab.BATTLE_ROUNDS_KEY: 3,
		HudBattleVocab.BATTLE_OUTCOME_KEY: outcome,
		HudBattleVocab.BATTLE_GROUPS_KEY: [army, militia, pack],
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
static func with_toe(band: Dictionary, armed_short: float) -> Dictionary:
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
	return out
