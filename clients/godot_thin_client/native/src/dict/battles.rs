//! `battles` section -- the viewer's own camp battles (`docs/plan_battles.md`), plus the Warrior
//! card's TOE rows, which are the same `BattleToeRow` table carried on the cohort.
//!
//! A whole-section replace on BOTH paths: the sim re-sends the list when it changes, so presence on a
//! delta is the change signal and present-and-EMPTY means "no battle now". A settled battle rides one
//! frame with its `outcome` set and is gone the next; the client keeps its last state itself.

use flatbuffers::{ForwardsUOffset, Vector};
use godot::prelude::*;
use shadow_scale_flatbuffers::shadow_scale::sim as fb;

/// `[{stance, item, count, attack, defense}]` -- one row per (stance, weapon); `item` is `""` for
/// bare hands. Headcounts are the sim's muster, never a client sum.
pub(crate) fn toe_rows_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::BattleToeRow<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("stance", row.stance().unwrap_or_default());
        let _ = dict.insert("item", row.item().unwrap_or_default());
        let _ = dict.insert("count", f64::from(row.count()));
        let _ = dict.insert("attack", f64::from(row.attack()));
        let _ = dict.insert("defense", f64::from(row.defense()));
        array.push(&dict.to_variant());
    }
    array
}

fn contingents_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::BattleContingentState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for block in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("weapon", block.weapon().unwrap_or_default());
        let _ = dict.insert("tier", block.tier().unwrap_or_default());
        let _ = dict.insert("stance", block.stance().unwrap_or_default());
        let _ = dict.insert("standing", f64::from(block.standing()));
        let _ = dict.insert("attack", f64::from(block.attack()));
        let _ = dict.insert("defense", f64::from(block.defense()));
        // The block's standing-weighted mean tiredness, 0 (fresh) to 1.
        let _ = dict.insert("tiredness", f64::from(block.tiredness()));
        array.push(&dict.to_variant());
    }
    array
}

fn groups_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::BattleGroupState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for group in list {
        let mut dict = VarDictionary::new();
        // "army", "militia" or "pack".
        let _ = dict.insert("kind", group.kind().unwrap_or_default());
        let _ = dict.insert("start_count", f64::from(group.startCount()));
        let _ = dict.insert("standing", f64::from(group.standing()));
        let _ = dict.insert("killed", f64::from(group.killed()));
        let _ = dict.insert("wounded", f64::from(group.wounded()));
        let _ = dict.insert("broken", group.broken());
        let _ = dict.insert("break_point", f64::from(group.breakPoint()));
        // "hold", "regroup" or "retreat"; empty on the pack.
        let _ = dict.insert("order", group.order().unwrap_or_default());
        let _ = dict.insert("pursue", group.pursue());
        // "strike_hard" or "wear_down"; the group's standing-weighted mean tiredness (0 fresh .. 1);
        // its skill level (0 for a pack) and tier word ("raw" .. "veteran").
        let _ = dict.insert("front_order", group.frontOrder().unwrap_or_default());
        let _ = dict.insert("tiredness", f64::from(group.tiredness()));
        let _ = dict.insert("skill", f64::from(group.skill()));
        let _ = dict.insert("skill_tier", group.skillTier().unwrap_or_default());
        let _ = dict.insert("contingents", &contingents_to_array(group.contingents()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{id, camp, attacker, species, started_turn, rounds_fought, outcome, groups}]`. `outcome` is
/// `""` while the fighting goes on, else `camp_held`, `camp_taken` or `spared`.
pub(crate) fn battles_to_array(list: Vector<'_, ForwardsUOffset<fb::BattleState<'_>>>) -> VarArray {
    let mut array = VarArray::new();
    for battle in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", battle.id() as i64);
        let _ = dict.insert("camp", battle.camp() as i64);
        let _ = dict.insert("attacker", battle.attacker().unwrap_or_default());
        let _ = dict.insert("species", battle.species().unwrap_or_default());
        let _ = dict.insert("started_turn", battle.startedTurn() as i64);
        let _ = dict.insert("rounds_fought", i64::from(battle.roundsFought()));
        let _ = dict.insert("outcome", battle.outcome().unwrap_or_default());
        let _ = dict.insert("groups", &groups_to_array(battle.groups()));
        // Which sides were caught unready when the battle opened.
        let _ = dict.insert("surprised_defence", battle.surprisedDefence());
        let _ = dict.insert("surprised_attack", battle.surprisedAttack());
        array.push(&dict.to_variant());
    }
    array
}
