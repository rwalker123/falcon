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
        let _ = dict.insert("unit_id", group.unitId() as i64);
        // The unit's own name and people on a Unit group (empty / 0 on an army or militia group).
        let _ = dict.insert("unit_name", group.unitName().unwrap_or_default());
        let _ = dict.insert("unit_faction", i64::from(group.unitFaction()));
        let _ = dict.insert("strength", i64::from(group.strength()));
        let _ = dict.insert("contingents", &contingents_to_array(group.contingents()));
        array.push(&dict.to_variant());
    }
    array
}

fn round_log_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::BattleRoundState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for round in list {
        let mut groups = VarArray::new();
        if let Some(rows) = round.groups() {
            for row in rows {
                let mut group = VarDictionary::new();
                let _ = group.insert("standing", f64::from(row.standing()));
                let _ = group.insert("killed", f64::from(row.killed()));
                let _ = group.insert("wounded", f64::from(row.wounded()));
                let _ = group.insert("broken", row.broken());
                groups.push(&group.to_variant());
            }
        }
        let mut dict = VarDictionary::new();
        let _ = dict.insert("round", i64::from(round.round()));
        // The tick the round was fought (the clock `started_turn` is on).
        let _ = dict.insert("turn", round.turn() as i64);
        // The camp's hidden dead and wounded, cumulative after this round (as each group's ledger is).
        let _ = dict.insert("hidden_killed", f64::from(round.hiddenKilled()));
        let _ = dict.insert("hidden_wounded", f64::from(round.hiddenWounded()));
        let _ = dict.insert("groups", &groups);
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
        let _ = dict.insert("attacker_kind", battle.attackerKind().unwrap_or_default());
        let _ = dict.insert("attacker_faction", battle.attackerFaction());
        let _ = dict.insert("has_attacker_faction", battle.hasAttackerFaction());
        let _ = dict.insert("attacker_unit", battle.attackerUnit() as i64);
        let _ = dict.insert("attacker_name", battle.attackerName().unwrap_or_default());
        // A pack attacker's species named by its animal, lowercase ("grey wolf" / "grey wolves"); empty for a unit.
        let _ = dict.insert(
            "attacker_animal",
            battle.attackerAnimal().unwrap_or_default(),
        );
        let _ = dict.insert(
            "attacker_animals",
            battle.attackerAnimals().unwrap_or_default(),
        );
        // Where it is fought: "camp" or "field" (a battle in the open: `camp` is 0, `field_x`/`field_y` is the hex).
        let _ = dict.insert("site_kind", battle.siteKind().unwrap_or_default());
        let _ = dict.insert("field_x", i64::from(battle.fieldX()));
        let _ = dict.insert("field_y", i64::from(battle.fieldY()));
        // This turn's rounds for the replay: `[{round, groups: [{standing, killed, wounded, broken}]}]`, the
        // groups in the same order as `groups`.
        let _ = dict.insert("round_log", &round_log_to_array(battle.roundLog()));
        // The camp's non-combatants lost over the whole battle (0 in the open).
        let _ = dict.insert("hidden_killed", f64::from(battle.hiddenKilled()));
        let _ = dict.insert("hidden_wounded", f64::from(battle.hiddenWounded()));
        // The camp the battle is fought at: its band's people (valid when `has_camp_faction`), its name and its
        // hex. The sim sets all of these for EVERY camp battle (`has_camp_faction = camp.is_some()`), the viewer's
        // own camp included, so `has_camp_faction` is not an onlooker test: a field battle reads false / "" / 0,0,
        // and whether the viewer is an onlooker comes from comparing `camp_faction` with the viewer's own.
        let _ = dict.insert("camp_faction", i64::from(battle.campFaction()));
        let _ = dict.insert("has_camp_faction", battle.hasCampFaction());
        let _ = dict.insert("camp_name", battle.campName().unwrap_or_default());
        let _ = dict.insert("camp_x", i64::from(battle.campX()));
        let _ = dict.insert("camp_y", i64::from(battle.campY()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{item, requested, is_default, has}]` -- one equipment row of a unit.
fn unit_items_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::UnitItemState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("item", row.item().unwrap_or_default());
        let _ = dict.insert("requested", i64::from(row.requested()));
        let _ = dict.insert("is_default", row.isDefault());
        let _ = dict.insert("has", i64::from(row.has()));
        array.push(&dict.to_variant());
    }
    array
}

/// The `army` section -- the viewer's own order of battle (`docs/plan_battles.md`, "The order of
/// battle"): `[{id, parent, kind, level, level_word, name, leader, home_band, has_home_band, warriors,
/// soldiers_want, tribe, has_tribe, government, own_orders, orders_from, defence_share, front_order,
/// pursue, requested}]`. `kind` is `root`, `guard`, `unit`, `squad` or `war_party`; `parent` 0 means none. A whole-section replace on BOTH paths.
pub(crate) fn army_to_array(list: Vector<'_, ForwardsUOffset<fb::UnitState<'_>>>) -> VarArray {
    let mut array = VarArray::new();
    for unit in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", unit.id() as i64);
        let _ = dict.insert("parent", unit.parent() as i64);
        let _ = dict.insert("kind", unit.kind().unwrap_or_default());
        let _ = dict.insert("level", i64::from(unit.level()));
        let _ = dict.insert("level_word", unit.levelWord().unwrap_or_default());
        let _ = dict.insert("name", unit.name().unwrap_or_default());
        let _ = dict.insert("leader", unit.leader().unwrap_or_default());
        // The band a Squad lives at / a war party is drawn from (when `has_home_band`).
        let _ = dict.insert("home_band", unit.homeBand() as i64);
        let _ = dict.insert("has_home_band", unit.hasHomeBand());
        // Actual soldiers and the want the levy is asked for, both summed up the tree.
        let _ = dict.insert("warriors", i64::from(unit.warriors()));
        let _ = dict.insert("soldiers_want", i64::from(unit.soldiersWant()));
        // The tribe a guard serves (when `has_tribe`) and its government word.
        let _ = dict.insert("tribe", unit.tribe() as i64);
        let _ = dict.insert("has_tribe", unit.hasTribe());
        let _ = dict.insert("government", unit.government().unwrap_or_default());
        let _ = dict.insert("own_orders", unit.ownOrders());
        let _ = dict.insert("orders_from", unit.ordersFrom() as i64);
        let _ = dict.insert("defence_share", f64::from(unit.defenceShare()));
        let _ = dict.insert("front_order", unit.frontOrder().unwrap_or_default());
        let _ = dict.insert("pursue", unit.pursue());
        let _ = dict.insert("requested", &unit_items_to_array(unit.requested()));
        let _ = dict.insert("status", unit.status().unwrap_or_default());
        let _ = dict.insert("target_band", unit.targetBand() as i64);
        let _ = dict.insert("target_name", unit.targetName().unwrap_or_default());
        // The chased army's id (0 for a band target; then `target_band` is 0 and `target_name` the army's name).
        let _ = dict.insert("target_unit", unit.targetUnit() as i64);
        // The hex the unit stands on: its party's tile while away, its camp's at home.
        let _ = dict.insert("x", i64::from(unit.x()));
        let _ = dict.insert("y", i64::from(unit.y()));
        let _ = dict.insert("food_turns", f64::from(unit.foodTurns()));
        let _ = dict.insert("in_supply", unit.inSupply());
        let _ = dict.insert("battle", unit.battle() as i64);
        let _ = dict.insert("morale", unit.morale());
        let _ = dict.insert("fatigue", unit.fatigue());
        let _ = dict.insert("routed", unit.routed());
        // Troop status: warriors killed in its last battle, that battle's turn
        // (`has_battle` says whether it has fought one -- turn 0 is a valid turn), and the loss share it breaks at.
        let _ = dict.insert("fallen_last_battle", i64::from(unit.fallenLastBattle()));
        let _ = dict.insert("last_battle_turn", unit.lastBattleTurn() as i64);
        let _ = dict.insert("left_home_turn", unit.leftHomeTurn() as i64);
        // The unit's leader, what leaders add, and its headquarters (#956).
        let _ = dict.insert("leader_id", unit.leaderId() as i64);
        let _ = dict.insert("hq_people", i64::from(unit.hqPeople()));
        let _ = dict.insert("hq_want", i64::from(unit.hqWant()));
        let _ = dict.insert("hq_x", i64::from(unit.hqX()));
        let _ = dict.insert("hq_y", i64::from(unit.hqY()));
        let _ = dict.insert("hq_goal_band", unit.hqGoalBand() as i64);
        let _ = dict.insert("hq_goal_unit", unit.hqGoalUnit() as i64);
        let _ = dict.insert("hq_goal_x", i64::from(unit.hqGoalX()));
        let _ = dict.insert("hq_goal_y", i64::from(unit.hqGoalY()));
        let _ = dict.insert("hq_turns_left", i64::from(unit.hqTurnsLeft()));
        let _ = dict.insert("command_range", i64::from(unit.commandRange()));
        let _ = dict.insert("hq_enemy_distance", i64::from(unit.hqEnemyDistance()));
        let _ = dict.insert("lost_leader", unit.lostLeader());
        let _ = dict.insert("hq_enemy_near", unit.hqEnemyNear());
        let _ = dict.insert("hq_units", i64::from(unit.hqUnits()));
        let _ = dict.insert("hq_units_limit", i64::from(unit.hqUnitsLimit()));
        let _ = dict.insert("leader_points", f64::from(unit.leaderPoints()));
        let _ = dict.insert("leader_price", f64::from(unit.leaderPrice()));
        let _ = dict.insert("help_percent", f64::from(unit.helpPercent()));
        let _ = dict.insert("shaken", unit.shaken());
        let _ = dict.insert("has_headquarters", unit.hasHeadquarters());
        let _ = dict.insert("hq_exposed", unit.hqExposed());
        let _ = dict.insert("hq_goal_kind", unit.hqGoalKind().unwrap_or_default());
        let _ = dict.insert("command_medium", unit.commandMedium().unwrap_or_default());
        let mut helpers = VarArray::new();
        if let Some(rows) = unit.helpers() {
            for row in rows {
                let mut helper = VarDictionary::new();
                let _ = helper.insert("unit", row.unit() as i64);
                let _ = helper.insert("leader_id", row.leaderId() as i64);
                let _ = helper.insert("percent", f64::from(row.percent()));
                let _ = helper.insert("reach", row.reach().unwrap_or_default());
                helpers.push(&helper.to_variant());
            }
        }
        let _ = dict.insert("helpers", &helpers);
        let _ = dict.insert("has_battle", unit.hasBattle());
        let _ = dict.insert("strength_last_battle", i64::from(unit.strengthLastBattle()));
        let _ = dict.insert("break_point", f64::from(unit.breakPoint()));
        // Warriors of this unit out of the fight while they heal: they still hold a place on the row.
        let _ = dict.insert("wounded", i64::from(unit.wounded()));
        // Strength (soldiers on the roll, weapon-weighted) and Readiness (fit share x freshness, with its word).
        let _ = dict.insert("strength", i64::from(unit.strength()));
        let _ = dict.insert("readiness", f64::from(unit.readiness()));
        let _ = dict.insert("readiness_word", unit.readinessWord().unwrap_or_default());
        let _ = dict.insert("near_breaking", unit.nearBreaking());
        // Where a Squad stands (`has_station`; band id 0 is real), the band it is walking to (0 = not walking) and
        // the turns left. A container leaves all three 0: the client folds its leaves.
        let _ = dict.insert("station_band", unit.stationBand() as i64);
        let _ = dict.insert("has_station", unit.hasStation());
        let _ = dict.insert("walking_to", unit.walkingTo() as i64);
        let _ = dict.insert("walk_turns_left", i64::from(unit.walkTurnsLeft()));
        // The muster hex the unit gathers at (`has_muster`; hex 0,0 is real) and its group's count there.
        let _ = dict.insert("has_muster", unit.hasMuster());
        let _ = dict.insert("muster_x", i64::from(unit.musterX()));
        let _ = dict.insert("muster_y", i64::from(unit.musterY()));
        let _ = dict.insert("muster_in", i64::from(unit.musterIn()));
        let _ = dict.insert("muster_of", i64::from(unit.musterOf()));
        // The source the unit marches on or holds (`kind` 0 = none) and the people whose crew is scattered
        // there (`has_target_source_faction`; faction 0 is real); whether `unit_source raze` / `take` would be
        // accepted now; and the band `take` defaults to (0 = none). docs/plan_warn_off.md.
        let _ = dict.insert(
            "target_source",
            &super::dealings::warn_source_to_dict(unit.targetSource()),
        );
        let _ = dict.insert(
            "target_source_faction",
            i64::from(unit.targetSourceFaction()),
        );
        let _ = dict.insert("has_target_source_faction", unit.hasTargetSourceFaction());
        let _ = dict.insert("can_raze", unit.canRaze());
        let _ = dict.insert("can_take", unit.canTake());
        let _ = dict.insert("take_band", unit.takeBand() as i64);
        array.push(&dict.to_variant());
    }
    array
}

/// `{learned_level, learned_word, next_word, battles_fought, battles_to_next, battles_per_size,
/// guard_cap_tribe, guard_cap_city, ladder}` (caps are ladder indices; `ladder` is every
/// word of the people's naming ladder, an Array of String, index = level) -- what the viewer's people
/// has learned of unit sizes (`next_word` empty at the top of its ladder; `battles_per_size` is the
/// battles each size takes to learn).
pub(crate) fn army_learning_to_dict(learning: fb::ArmyLearning<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("learned_level", i64::from(learning.learnedLevel()));
    let _ = dict.insert("learned_word", learning.learnedWord().unwrap_or_default());
    let _ = dict.insert("next_word", learning.nextWord().unwrap_or_default());
    let _ = dict.insert("battles_fought", i64::from(learning.battlesFought()));
    let _ = dict.insert("battles_to_next", i64::from(learning.battlesToNext()));
    let _ = dict.insert("battles_per_size", i64::from(learning.battlesPerSize()));
    let _ = dict.insert("guard_cap_tribe", i64::from(learning.guardCapTribe()));
    let _ = dict.insert("guard_cap_city", i64::from(learning.guardCapCity()));
    let _ = dict.insert(
        "intel_weapons_tiles",
        i64::from(learning.intelWeaponsTiles()),
    );
    let _ = dict.insert(
        "intel_wounded_tiles",
        i64::from(learning.intelWoundedTiles()),
    );
    let _ = dict.insert("readiness_fresh_at", f64::from(learning.readinessFreshAt()));
    let _ = dict.insert("readiness_worn_at", f64::from(learning.readinessWornAt()));
    let _ = dict.insert(
        "near_breaking_morale",
        f64::from(learning.nearBreakingMorale()),
    );
    let ladder = learning
        .ladder()
        .map(crate::dict::strings_to_variant_array)
        .unwrap_or_default();
    let _ = dict.insert("ladder", &ladder);
    dict
}

/// `[{unit, faction, unit_name, people_name, x, y, size_low, size_high, certainty, weapons.., first_seen_turn}]` -- the other peoples' armies the
/// viewer's people has sighted ("Sighting is a decision"), a whole-section replace on both paths.
pub(crate) fn sighted_to_array(
    list: Vector<'_, ForwardsUOffset<fb::SightedArmyState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for army in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("unit", army.unit() as i64);
        let _ = dict.insert("faction", i64::from(army.faction()));
        let _ = dict.insert("unit_name", army.unitName().unwrap_or_default());
        let _ = dict.insert("people_name", army.peopleName().unwrap_or_default());
        let _ = dict.insert("x", i64::from(army.x()));
        let _ = dict.insert("y", i64::from(army.y()));
        let _ = dict.insert("first_seen_turn", army.firstSeenTurn() as i64);
        let _ = dict.insert("level", i64::from(army.level()));
        let _ = dict.insert("level_word", army.levelWord().unwrap_or_default());
        let _ = dict.insert("status", army.status().unwrap_or_default());
        let _ = dict.insert("prev_x", i64::from(army.prevX()));
        let _ = dict.insert("prev_y", i64::from(army.prevY()));
        let _ = dict.insert("in_sight", army.inSight());
        let _ = dict.insert("last_seen_turn", army.lastSeenTurn() as i64);
        // The viewer's camp it is closing on (`toward_band_name` empty = not closing; then the rest are 0).
        let _ = dict.insert("toward_band", army.towardBand() as i64);
        let _ = dict.insert(
            "toward_band_name",
            army.towardBandName().unwrap_or_default(),
        );
        let _ = dict.insert("hexes_away", i64::from(army.hexesAway()));
        let _ = dict.insert("turns_to_reach", i64::from(army.turnsToReach()));
        // What was sighted: "army" or "scouts" (an enemy recon party following an army).
        let _ = dict.insert("kind", army.kind().unwrap_or_default());
        // What scouting has learned ("What a sighting tells"): the count range, the certainty, and each
        // fact with its own has-flag and the turn it was last read.
        let _ = dict.insert("size_low", i64::from(army.sizeLow()));
        let _ = dict.insert("size_high", i64::from(army.sizeHigh()));
        let _ = dict.insert("certainty", f64::from(army.certainty()));
        let _ = dict.insert("weapons", &sighted_weapons_to_array(army.weapons()));
        let _ = dict.insert("has_weapons", army.hasWeapons());
        let _ = dict.insert("weapons_seen_turn", army.weaponsSeenTurn() as i64);
        let _ = dict.insert("wounded", i64::from(army.wounded()));
        let _ = dict.insert("has_wounded", army.hasWounded());
        let _ = dict.insert("wounded_seen_turn", army.woundedSeenTurn() as i64);
        let _ = dict.insert("followed_turns", i64::from(army.followedTurns()));
        let _ = dict.insert("has_stance", army.hasStance());
        let _ = dict.insert("defence_share", f64::from(army.defenceShare()));
        let _ = dict.insert("has_front", army.hasFront());
        let _ = dict.insert("front_order", army.frontOrder().unwrap_or_default());
        let _ = dict.insert("has_pursue", army.hasPursue());
        let _ = dict.insert("pursue", army.pursue());
        let _ = dict.insert("orders_seen_turn", army.ordersSeenTurn() as i64);
        // Strength range (weapons seen), Readiness (within the wounded range) and the chain of command (once made out).
        let _ = dict.insert("has_strength", army.hasStrength());
        let _ = dict.insert("strength_low", i64::from(army.strengthLow()));
        let _ = dict.insert("strength_high", i64::from(army.strengthHigh()));
        let _ = dict.insert("has_readiness", army.hasReadiness());
        let _ = dict.insert("readiness", f64::from(army.readiness()));
        let _ = dict.insert("readiness_word", army.readinessWord().unwrap_or_default());
        let _ = dict.insert("fatigue", f64::from(army.fatigue()));
        let _ = dict.insert("made_out", army.madeOut());
        let _ = dict.insert("chain", &sighted_chain_to_array(army.chain()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{unit, name, level, level_word}]` -- the units above a sighted army, parent first.
fn sighted_chain_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::SightedLeaderState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for leader in list.into_iter().flatten() {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("unit", leader.unit() as i64);
        let _ = dict.insert("name", leader.name().unwrap_or_default());
        let _ = dict.insert("level", i64::from(leader.level()));
        let _ = dict.insert("level_word", leader.levelWord().unwrap_or_default());
        array.push(&dict.to_variant());
    }
    array
}

/// `[{item, name, count}]` -- the weapons a sighted army was read carrying.
fn sighted_weapons_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::SightedWeaponState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for weapon in list.into_iter().flatten() {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("item", weapon.item().unwrap_or_default());
        let _ = dict.insert("name", weapon.name().unwrap_or_default());
        let _ = dict.insert("count", i64::from(weapon.count()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{from_band, to_band, turns}]` -- the turns a Squad takes to walk between two member bands of a guard's tribe.
pub(crate) fn station_walks_to_array(
    list: Vector<'_, ForwardsUOffset<fb::StationWalkState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("from_band", row.fromBand() as i64);
        let _ = dict.insert("to_band", row.toBand() as i64);
        let _ = dict.insert("turns", i64::from(row.turns()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{unit, enemy_unit, turns}]` -- the turns each of the viewer's units takes to reach each army in
/// sight now (an estimate: the army moves).
pub(crate) fn attack_walks_to_array(
    list: Vector<'_, ForwardsUOffset<fb::AttackWalkState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("unit", row.unit() as i64);
        let _ = dict.insert("enemy_unit", row.enemyUnit() as i64);
        let _ = dict.insert("turns", i64::from(row.turns()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{id, name, x, y, is_default}]` -- the viewer's muster points.
pub(crate) fn muster_points_to_array(
    list: Vector<'_, ForwardsUOffset<fb::MusterPointState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", i64::from(row.id()));
        let _ = dict.insert("name", row.name().unwrap_or_default());
        let _ = dict.insert("x", i64::from(row.x()));
        let _ = dict.insert("y", i64::from(row.y()));
        let _ = dict.insert("is_default", row.isDefault());
        array.push(&dict.to_variant());
    }
    array
}

/// `[{unit, point, turns}]` -- the turns each of the viewer's units takes to reach each of its muster
/// points.
pub(crate) fn muster_walks_to_array(
    list: Vector<'_, ForwardsUOffset<fb::MusterWalkState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("unit", row.unit() as i64);
        let _ = dict.insert("point", i64::from(row.point()));
        let _ = dict.insert("turns", i64::from(row.turns()));
        array.push(&dict.to_variant());
    }
    array
}

/// `[{band, band_name, faction, unit, unit_name, people_name, since_turn, decide_by_turn}]` -- the viewer's
/// camps an enemy unit holds, awaiting its victory order.
pub(crate) fn occupations_to_array(
    list: Vector<'_, ForwardsUOffset<fb::OccupationState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("band", row.band() as i64);
        let _ = dict.insert("band_name", row.bandName().unwrap_or_default());
        let _ = dict.insert("faction", i64::from(row.faction()));
        let _ = dict.insert("unit", row.unit() as i64);
        let _ = dict.insert("unit_name", row.unitName().unwrap_or_default());
        let _ = dict.insert("people_name", row.peopleName().unwrap_or_default());
        let _ = dict.insert("since_turn", row.sinceTurn() as i64);
        let _ = dict.insert("decide_by_turn", row.decideByTurn() as i64);
        array.push(&dict.to_variant());
    }
    array
}
