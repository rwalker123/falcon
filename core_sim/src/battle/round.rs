//! **The round engine** — one round of a battle, and a turn's worth of rounds. Pure: a [`Battle`] and
//! its context in, the battle mutated and a report out; nothing is read from the world and nothing
//! here holds a number of its own (every tunable is [`BattleConfig`], every distance is
//! [`crate::movement`]).
//!
//! A round wraps [`crate::combat::resolve_fight`] and never reshapes it (`docs/plan_battles.md` → "Each
//! round is a list of engagements"). The brawl's engagement list is one fight per defending group
//! against the attackers' share of blows for that group:
//!
//! - **Blows are shared by headcount.** A defending group's share of the attackers' blows is its
//!   standing over the defence's total; a group on **Regroup** counts only
//!   [`BattleConfig::regroup_blow_share`] of its headcount, and gives back only that share of its own
//!   damage, because it is falling back rather than fighting.
//! - **Hidden people take a stray share.** While the defence holds, the camp's non-fighters take
//!   [`BattleConfig::stray_share`] of the attackers' blows; the rest go at the fighters. Once the
//!   defence is routed no round is fought, so the success action (not this module) is what reaches
//!   them.
//! - **Damage is banked on each group's [`DamageLedger`](crate::combat::DamageLedger)**, so what does not finish a body carries
//!   between rounds and turns. `resolve_fight`'s own `victor` and `disengaged` are never read.
//! - **A group breaks as one** when its losses reach the break point of its stances, weighted by
//!   headcount. A side routs when no group on it still fights; both sides routing in one round spares
//!   the camp.
//! - **Pursuit** strikes a group that broke this round with a reduced round, but only if the
//!   pursuer out-strides it ([`crate::movement::outpaces`]).

use bevy::math::UVec2;

use crate::battle::{
    is_fighting_group, Battle, BattleGroup, BattleOutcome, GroupKind, GroupOrder, Pursuit, Stance,
};
use crate::combat::{
    resolve_fight, CombatStats, CombatTuning, Contingent, ContingentId, ContingentResult,
    FightPayload, Force, ForceId, Posture, NEUTRAL_LANDING,
};
use crate::combat_config::BattleConfig;
use crate::movement::{outpaces, MovementGrid, MovementTuning, Mover};

/// The two forces of one `resolve_fight` call, by id.
const SIDE_A: u64 = 0;
const SIDE_B: u64 = 1;
/// Mixes a call's index into the round's seed so every call draws from its own stream. The 64-bit
/// golden-ratio increment: odd, so the multiply is a bijection.
const SEED_STRIDE: u64 = 0x9E37_79B9_7F4A_7C15;
/// The killed share of a group's losses when the resolver reported none to read it from (the ledger
/// finished a body out of banked damage on a round whose own rows came to zero).
const NO_SPLIT_KILLED_SHARE: f32 = 1.0;

/// The bodies the two kinds of fighter are: durability, and the stats a weapon's values replace
/// `attack` and `defense` on.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Bodies {
    /// People — the `person` creature row.
    pub people: CombatStats,
    /// The attacking pack — its species' `combat` profile.
    pub pack: CombatStats,
}

impl Bodies {
    fn of(&self, kind: GroupKind) -> CombatStats {
        match kind {
            GroupKind::Army | GroupKind::Militia => self.people,
            GroupKind::Pack => self.pack,
        }
    }
}

/// Everything a round reads that is not the battle itself.
#[derive(Debug, Clone, Copy)]
pub struct RoundContext<'a> {
    pub bodies: Bodies,
    pub combat: &'a CombatTuning,
    pub battle: &'a BattleConfig,
    pub movement: MovementTuning,
    pub grid: MovementGrid,
    /// The camp's hex — where the brawl is fought.
    pub camp: UVec2,
    /// The pack species' `speed`.
    pub pack_speed: f32,
    /// The camp's hidden non-fighters (people in camp who are neither army nor militia).
    pub hidden: f32,
    /// Rollback-stable: composed by the caller from `(map_seed, tick, battle id)`.
    pub seed: u64,
}

impl RoundContext<'_> {
    fn mover(&self, kind: GroupKind) -> Mover {
        match kind {
            GroupKind::Army | GroupKind::Militia => Mover::People,
            GroupKind::Pack => Mover::Beast {
                speed: self.pack_speed,
            },
        }
    }
}

/// Strikes a block landed this round — what its weapon wears on.
#[derive(Debug, Clone, PartialEq)]
pub struct StrikeTally {
    pub group: GroupKind,
    pub weapon: Option<String>,
    pub tier: Option<String>,
    pub strikes: f32,
}

/// What one group lost this round.
#[derive(Debug, Clone, PartialEq)]
pub struct GroupLoss {
    pub kind: GroupKind,
    pub killed: f32,
    pub wounded: f32,
    /// The part of the above a pursuit round did.
    pub pursued: f32,
    /// The group broke this round.
    pub broke: bool,
}

/// What one round did.
#[derive(Debug, Clone, PartialEq)]
pub struct RoundReport {
    /// One entry per group, in the battle's order.
    pub losses: Vec<GroupLoss>,
    pub hidden_killed: f32,
    pub hidden_wounded: f32,
    pub strikes: Vec<StrikeTally>,
    /// Set when this round (or an order before it) ended the battle.
    pub outcome: Option<BattleOutcome>,
    /// Whether any blow was struck.
    pub fought: bool,
}

impl RoundReport {
    fn empty(battle: &Battle) -> Self {
        Self {
            losses: battle
                .groups
                .iter()
                .map(|g| GroupLoss {
                    kind: g.kind,
                    killed: 0.0,
                    wounded: 0.0,
                    pursued: 0.0,
                    broke: false,
                })
                .collect(),
            hidden_killed: 0.0,
            hidden_wounded: 0.0,
            strikes: Vec::new(),
            outcome: None,
            fought: false,
        }
    }
}

fn mix(seed: u64, call: u64) -> u64 {
    seed ^ call.wrapping_add(1).wrapping_mul(SEED_STRIDE)
}

fn origin(id: &ContingentId) -> Option<(usize, usize)> {
    let (g, c) = id.as_str().split_once(':')?;
    Some((g.parse().ok()?, c.parse().ok()?))
}

/// One side of a clash: groups (by index) with the share of their headcount that takes part and the
/// landing multiplier they fight at ([`Contingent::landing`] — a falling-back group or a pursuit
/// round lands fewer blows, it does not field fewer people), and the share of the damage dealt to
/// them that is kept (`0` to leave a side unscathed, as a pursuit does).
struct Side {
    groups: Vec<(usize, f32, f32)>,
    received: f32,
}

/// Damage and strikes gathered over a round's clashes, before the ledgers settle them.
struct Tally {
    damage: Vec<Vec<f32>>,
    killed_rows: Vec<f32>,
    down_rows: Vec<f32>,
    strikes: Vec<Vec<f32>>,
}

impl Tally {
    fn new(battle: &Battle) -> Self {
        let blank = |g: &BattleGroup| vec![0.0; g.contingents.len()];
        Self {
            damage: battle.groups.iter().map(blank).collect(),
            killed_rows: vec![0.0; battle.groups.len()],
            down_rows: vec![0.0; battle.groups.len()],
            strikes: battle.groups.iter().map(blank).collect(),
        }
    }

    fn record(&mut self, group: usize, block: usize, row: &ContingentResult, received: f32) {
        self.damage[group][block] += row.damage_dealt * received;
        self.killed_rows[group] += row.killed * received;
        self.down_rows[group] += (row.killed + row.wounded) * received;
        self.strikes[group][block] += row.strikes_landed;
    }
}

fn force_of(battle: &Battle, ctx: &RoundContext, side: &Side, id: u64) -> Force {
    let mut contingents = Vec::new();
    for &(gi, scale, landing) in &side.groups {
        let group = &battle.groups[gi];
        let body = ctx.bodies.of(group.kind);
        for (ci, block) in group.contingents.iter().enumerate() {
            if block.standing <= 0.0 {
                continue;
            }
            // **Who is engaged is the headcount the side's share puts on the clash** — `Contingent::new`
            // engages all of it; a later order that commits fewer (a front order) sets `engaged` here.
            // **`landing` is the one seam situational factors enter through**: a Regroup order and a
            // pursuit round pass their share of blows here. Skill, tiredness and surprise plug in at
            // this same line.
            let mut contingent = Contingent::new(
                ContingentId(format!("{gi}:{ci}")),
                block.standing * scale,
                CombatStats {
                    attack: block.attack,
                    defense: block.defense,
                    ..body
                },
            );
            contingent.landing = landing;
            contingents.push(contingent);
        }
    }
    Force {
        id: ForceId(id),
        posture: if id == SIDE_A {
            Posture::Defender
        } else {
            Posture::Aggressor
        },
        contingents,
    }
}

/// Resolve one clash of `a` against `b` through `combat::resolve_fight`, gathering what each side
/// suffers (kept per its `received` share) and the strikes each landed.
fn clash(battle: &Battle, ctx: &RoundContext, tally: &mut Tally, seed: u64, a: &Side, b: &Side) {
    let payload = FightPayload {
        sides: vec![
            force_of(battle, ctx, a, SIDE_A),
            force_of(battle, ctx, b, SIDE_B),
        ],
        terrain: Vec::new(),
        seed,
    };
    let outcome = resolve_fight(&payload, ctx.combat);
    for row in &outcome.results {
        let side = if row.force == ForceId(SIDE_A) { a } else { b };
        let Some((group, block)) = origin(&row.kind) else {
            continue;
        };
        tally.record(group, block, row, side.received);
    }
}

/// Settle a tally onto the groups: each group's gathered damage goes through its ledger, and the
/// bodies it finishes come off its blocks in proportion to the damage each block took.
fn settle(battle: &mut Battle, ctx: &RoundContext, tally: &Tally, report: &mut RoundReport) {
    for (gi, group) in battle.groups.iter_mut().enumerate() {
        let total: f32 = tally.damage[gi].iter().sum();
        if total <= 0.0 {
            continue;
        }
        let body = ctx.bodies.of(group.kind);
        let down = group.ledger.strike(total, &body, group.standing());
        let killed_share = if tally.down_rows[gi] > 0.0 {
            tally.killed_rows[gi] / tally.down_rows[gi]
        } else {
            NO_SPLIT_KILLED_SHARE
        };
        let mut removed = 0.0;
        for (block, damage) in group.contingents.iter_mut().zip(&tally.damage[gi]) {
            let taken = (down * damage / total).min(block.standing);
            block.standing -= taken;
            removed += taken;
        }
        group.killed += removed * killed_share;
        group.wounded += removed * (1.0 - killed_share);
        report.losses[gi].killed += removed * killed_share;
        report.losses[gi].wounded += removed * (1.0 - killed_share);
    }
}

fn note_strikes(battle: &Battle, tally: &Tally, report: &mut RoundReport) {
    for (gi, group) in battle.groups.iter().enumerate() {
        for (block, strikes) in group.contingents.iter().zip(&tally.strikes[gi]) {
            if *strikes > 0.0 {
                report.strikes.push(StrikeTally {
                    group: group.kind,
                    weapon: block.weapon.clone(),
                    tier: block.tier.clone(),
                    strikes: *strikes,
                });
            }
        }
    }
}

/// The loss share at which a group breaks: its stances' break points, weighted by who stands in each.
pub(crate) fn break_point(group: &BattleGroup, config: &BattleConfig) -> f32 {
    if let Some(own) = group.break_point {
        return own;
    }
    let standing = group.standing();
    if standing <= 0.0 {
        return config.break_point_defence;
    }
    group
        .contingents
        .iter()
        .map(|b| {
            let point = match b.stance {
                Stance::Defence => config.break_point_defence,
                Stance::Attack => config.break_point_attack,
            };
            point * b.standing / standing
        })
        .sum()
}

/// A group's share of the blows its side takes: its headcount, cut to the regroup share while it
/// falls back.
fn blow_weight(group: &BattleGroup, config: &BattleConfig) -> f32 {
    match group.order {
        GroupOrder::Regroup => group.standing() * config.regroup_blow_share,
        GroupOrder::Hold | GroupOrder::Retreat => group.standing(),
    }
}

/// Who has been left standing: `None` while both sides still have a group on the field.
fn standing_outcome(battle: &Battle) -> Option<BattleOutcome> {
    let holds = |defends: bool| {
        battle
            .groups
            .iter()
            .any(|g| g.kind.defends() == defends && is_fighting_group(g))
    };
    match (holds(true), holds(false)) {
        (true, true) => None,
        (false, true) => Some(BattleOutcome::CampTaken),
        (true, false) => Some(BattleOutcome::CampHeld),
        (false, false) => Some(BattleOutcome::Spared),
    }
}

/// An order that ends the battle before a blow is struck: the army giving up the camp, or the
/// attacker breaking off.
fn ordered_outcome(battle: &Battle) -> Option<BattleOutcome> {
    let army_retreats = battle
        .groups
        .iter()
        .any(|g| g.kind == GroupKind::Army && g.order == GroupOrder::Retreat);
    let attacker_retreats = battle
        .groups
        .iter()
        .any(|g| !g.kind.defends() && g.order == GroupOrder::Retreat);
    match (army_retreats, attacker_retreats) {
        (true, true) => Some(BattleOutcome::Spared),
        (true, false) => Some(BattleOutcome::CampTaken),
        (false, true) => Some(BattleOutcome::CampHeld),
        (false, false) => None,
    }
}

/// **Fight one round.** A battle already ended is returned untouched.
pub fn fight_round(battle: &mut Battle, ctx: &RoundContext) -> RoundReport {
    let mut report = RoundReport::empty(battle);
    if battle.outcome.is_some() {
        report.outcome = battle.outcome;
        return report;
    }
    if let Some(outcome) = ordered_outcome(battle).or_else(|| standing_outcome(battle)) {
        battle.outcome = Some(outcome);
        report.outcome = Some(outcome);
        return report;
    }

    battle.rounds_fought += 1;
    let seed = mix(ctx.seed, u64::from(battle.rounds_fought));
    let mut call = 0_u64;
    let mut next_seed = || {
        call += 1;
        mix(seed, call)
    };

    let defenders: Vec<usize> = (0..battle.groups.len())
        .filter(|&i| battle.groups[i].kind.defends() && is_fighting_group(&battle.groups[i]))
        .collect();
    let attackers: Vec<usize> = (0..battle.groups.len())
        .filter(|&i| !battle.groups[i].kind.defends() && is_fighting_group(&battle.groups[i]))
        .collect();
    let broke_before: Vec<f32> = battle
        .groups
        .iter()
        .map(|g| break_point(g, ctx.battle))
        .collect();
    let was_fighting: Vec<bool> = battle.groups.iter().map(is_fighting_group).collect();

    let weights: Vec<f32> = defenders
        .iter()
        .map(|&i| blow_weight(&battle.groups[i], ctx.battle))
        .collect();
    let weight_total: f32 = weights.iter().sum();
    let hidden_in_play = ctx.hidden > 0.0;
    let reaching_fighters = if hidden_in_play {
        1.0 - ctx.battle.stray_share
    } else {
        1.0
    };

    let mut tally = Tally::new(battle);
    for (&gi, weight) in defenders.iter().zip(&weights) {
        // A group's share of the attackers' blows; with every group's weight at zero the blows fall
        // by headcount alone.
        let share = if weight_total > 0.0 {
            weight / weight_total
        } else {
            battle.groups[gi].standing()
                / defenders
                    .iter()
                    .map(|&d| battle.groups[d].standing())
                    .sum::<f32>()
        };
        // A group falling back lands only `regroup_blow_share` of its blows — through `landing`, so
        // the whole group still stands in the clash.
        let landing = match battle.groups[gi].order {
            GroupOrder::Regroup => ctx.battle.regroup_blow_share,
            GroupOrder::Hold | GroupOrder::Retreat => NEUTRAL_LANDING,
        };
        let a = Side {
            groups: vec![(gi, 1.0, landing)],
            received: 1.0,
        };
        let b = Side {
            groups: attackers
                .iter()
                .map(|&i| (i, share * reaching_fighters, NEUTRAL_LANDING))
                .collect(),
            received: 1.0,
        };
        clash(battle, ctx, &mut tally, next_seed(), &a, &b);
    }
    if hidden_in_play && ctx.battle.stray_share > 0.0 {
        stray_blows(
            battle,
            ctx,
            &mut tally,
            next_seed(),
            &attackers,
            &mut report,
        );
    }
    note_strikes(battle, &tally, &mut report);
    settle(battle, ctx, &tally, &mut report);
    report.fought = true;

    // Breaking: a group that was fighting and now has lost its break point's share of its start
    // headcount is out, as one.
    let mut newly_broken = Vec::new();
    for (gi, group) in battle.groups.iter_mut().enumerate() {
        if was_fighting[gi] && group.standing() > 0.0 && group.loss_share() >= broke_before[gi] {
            group.broken = true;
            report.losses[gi].broke = true;
            newly_broken.push(gi);
        }
    }
    let outcome = standing_outcome(battle);
    if outcome != Some(BattleOutcome::Spared) {
        pursue(battle, ctx, &newly_broken, &mut report, next_seed());
    }
    battle.outcome = outcome;
    report.outcome = outcome;
    report
}

/// The attackers' stray blows at the camp's hidden people.
fn stray_blows(
    battle: &Battle,
    ctx: &RoundContext,
    tally: &mut Tally,
    seed: u64,
    attackers: &[usize],
    report: &mut RoundReport,
) {
    let hidden = Force {
        id: ForceId(SIDE_A),
        posture: Posture::Defender,
        contingents: vec![Contingent::new(
            ContingentId("hidden".to_string()),
            ctx.hidden,
            // Non-fighters strike at no one: only their `defense` is read.
            CombatStats {
                attack: 0.0,
                ..ctx.bodies.people
            },
        )],
    };
    let strays = Side {
        groups: attackers
            .iter()
            .map(|&i| (i, ctx.battle.stray_share, NEUTRAL_LANDING))
            .collect(),
        received: 0.0,
    };
    let payload = FightPayload {
        sides: vec![hidden, force_of(battle, ctx, &strays, SIDE_B)],
        terrain: Vec::new(),
        seed,
    };
    for row in resolve_fight(&payload, ctx.combat).results {
        if row.force == ForceId(SIDE_A) {
            report.hidden_killed += row.killed;
            report.hidden_wounded += row.wounded;
        } else if let Some((group, block)) = origin(&row.kind) {
            tally.record(group, block, &row, strays.received);
        }
    }
}

/// Pursuit: each group that broke this round takes a reduced round from every opposing group set to
/// pursue that out-strides it. The fleeing group strikes no one back.
fn pursue(
    battle: &mut Battle,
    ctx: &RoundContext,
    newly_broken: &[usize],
    report: &mut RoundReport,
    seed: u64,
) {
    for (n, &quarry) in newly_broken.iter().enumerate() {
        let quarry_kind = battle.groups[quarry].kind;
        let chasers: Vec<usize> = (0..battle.groups.len())
            .filter(|&i| {
                let g = &battle.groups[i];
                g.kind.defends() != quarry_kind.defends()
                    && is_fighting_group(g)
                    && g.pursuit == Pursuit::Pursue
                    && outpaces(
                        ctx.mover(g.kind),
                        ctx.mover(quarry_kind),
                        ctx.camp,
                        ctx.camp,
                        ctx.movement,
                        ctx.grid,
                    )
            })
            .collect();
        if chasers.is_empty() {
            continue;
        }
        let mut tally = Tally::new(battle);
        let a = Side {
            groups: vec![(quarry, 1.0, NEUTRAL_LANDING)],
            received: 1.0,
        };
        let b = Side {
            groups: chasers
                .iter()
                .map(|&i| (i, 1.0, ctx.battle.pursuit_blow_share))
                .collect(),
            received: 0.0,
        };
        clash(battle, ctx, &mut tally, mix(seed, n as u64), &a, &b);
        note_strikes(battle, &tally, report);
        let before = (battle.groups[quarry].killed, battle.groups[quarry].wounded);
        settle(battle, ctx, &tally, report);
        report.losses[quarry].pursued +=
            battle.groups[quarry].killed - before.0 + battle.groups[quarry].wounded - before.1;
    }
}

/// **Fight a turn's rounds** ([`BattleConfig::rounds_per_turn`]), stopping early when the battle
/// ends. A battle unsettled at the limit carries over with its damage on the ledgers.
pub fn fight_turn(battle: &mut Battle, ctx: &RoundContext) -> Vec<RoundReport> {
    let mut reports = Vec::new();
    for _ in 0..ctx.battle.rounds_per_turn {
        if battle.outcome.is_some() {
            break;
        }
        reports.push(fight_round(battle, ctx));
    }
    reports
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::battle::muster::{muster, pack_group, Bare, MusterInput, Weapon};
    use crate::battle::{BattleGroup, Battles, MilitiaCall};
    use crate::combat_config::CombatConfig;
    use crate::components::BandId;
    use crate::equipment_config::WieldProfile;

    const PERSON: CombatStats = CombatStats {
        attack: 1.0,
        defense: 1.0,
        durability: 20.0,
        range: crate::combat::RangeBand::Melee,
        wariness: 0.0,
        full_strength: 1.0,
        crowd_falloff: 0.0,
        body_mass: 0.0,
    };
    const WOLF: CombatStats = CombatStats {
        attack: 3.0,
        defense: 3.0,
        durability: 20.0,
        range: crate::combat::RangeBand::Melee,
        wariness: 0.0,
        full_strength: 1.0,
        crowd_falloff: 0.0,
        body_mass: 0.0,
    };
    const WOLF_SPEED: f32 = 6.0;
    const SLOW_SPEED: f32 = 1.0;
    const FOOT: MovementTuning = MovementTuning {
        people_on_foot: 3.0,
    };
    const GRID: MovementGrid = MovementGrid {
        width: 40,
        wrap: false,
    };

    fn config() -> BattleConfig {
        CombatConfig::builtin().battle.clone()
    }

    fn spear() -> Weapon {
        let profile = |attack, defense| {
            Some(WieldProfile {
                attack,
                defense,
                full_strength: 2.0,
                crowd_falloff: 0.3,
            })
        };
        Weapon {
            item: "spear".to_string(),
            tier: "plain".to_string(),
            count: f32::MAX,
            warrior: profile(20.0, 2.8),
            militia: profile(12.0, 2.8),
        }
    }

    fn group_of(kind: GroupKind, count: f32, armed: bool) -> BattleGroup {
        let weapons = if armed { vec![spear()] } else { Vec::new() };
        let battle = config();
        let m = muster(&MusterInput {
            warriors: if kind == GroupKind::Army { count } else { 0.0 },
            defence_share: 1.0,
            workers_in_camp: if kind == GroupKind::Militia {
                count
            } else {
                0.0
            },
            militia_call: MilitiaCall::All,
            weapons: &weapons,
            bare: Bare {
                attack: PERSON.attack,
                defense: PERSON.defense,
            },
            army_order: GroupOrder::Hold,
            pursuit: Pursuit::Pursue,
            battle: &battle,
        });
        if kind == GroupKind::Army {
            m.army
        } else {
            m.militia
        }
    }

    fn open(groups: Vec<BattleGroup>) -> Battle {
        let mut battles = Battles::default();
        let id = battles.begin(BandId(1), "wolves".to_string(), 1, groups);
        battles.by_id.remove(&id).unwrap()
    }

    fn context<'a>(
        combat: &'a CombatTuning,
        battle: &'a BattleConfig,
        pack_speed: f32,
        hidden: f32,
    ) -> RoundContext<'a> {
        RoundContext {
            bodies: Bodies {
                people: PERSON,
                pack: WOLF,
            },
            combat,
            battle,
            movement: FOOT,
            grid: GRID,
            camp: UVec2::new(5, 5),
            pack_speed,
            hidden,
            seed: 7,
        }
    }

    fn lost(group: &BattleGroup) -> f32 {
        group.killed + group.wounded
    }

    #[test]
    fn spears_against_a_pack_hold_the_camp() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, true),
            pack_group(8.0, WOLF),
        ]);
        fight_turn(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert_eq!(b.outcome, Some(BattleOutcome::CampHeld));
        assert!(!is_fighting_group(b.group(GroupKind::Pack).unwrap()));
        assert!(lost(b.group(GroupKind::Army).unwrap()) < lost(b.group(GroupKind::Pack).unwrap()));
    }

    #[test]
    fn a_defence_that_cannot_hurt_the_pack_breaks_and_the_camp_is_taken() {
        let combat = CombatTuning::default();
        let cfg = config();
        // Bare hands (attack 1) are under the wolf's defence 3: the roll gives them a sliver of a chance, far under the wolf's.
        let mut b = open(vec![
            group_of(GroupKind::Army, 5.0, false),
            pack_group(20.0, WOLF),
        ]);
        let reports = fight_turn(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert_eq!(b.outcome, Some(BattleOutcome::CampTaken));
        assert!(reports
            .iter()
            .any(|r| r.losses[0].broke || r.outcome.is_some()));
        assert_eq!(lost(b.group(GroupKind::Pack).unwrap()), 0.0);
    }

    #[test]
    fn both_sides_breaking_in_one_round_spares_the_camp() {
        let combat = CombatTuning::default();
        let mut cfg = config();
        cfg.break_point_defence = 0.1;
        cfg.break_point_attack = 0.1;
        let evenly_matched = CombatStats {
            attack: 10.0,
            defense: 2.0,
            durability: 20.0,
            ..WOLF
        };
        let mut army = group_of(GroupKind::Army, 10.0, false);
        army.contingents[0].attack = evenly_matched.attack;
        army.contingents[0].defense = evenly_matched.defense;
        army.contingents[0].stance = Stance::Attack;
        let pack = pack_group(10.0, evenly_matched);
        let mut ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        ctx.bodies.people = evenly_matched;
        ctx.bodies.pack = evenly_matched;
        let mut b = open(vec![army, pack]);
        let r = fight_round(&mut b, &ctx);
        assert_eq!(r.outcome, Some(BattleOutcome::Spared));
        assert!(r.losses.iter().all(|l| l.broke));
    }

    #[test]
    fn a_retreat_order_gives_up_the_camp_without_a_blow() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut army = group_of(GroupKind::Army, 10.0, true);
        army.order = GroupOrder::Retreat;
        let mut b = open(vec![army, pack_group(8.0, WOLF)]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 5.0));
        assert_eq!(r.outcome, Some(BattleOutcome::CampTaken));
        assert!(!r.fought);
        assert_eq!(b.rounds_fought, 0);
        assert!(r.losses.iter().all(|l| l.killed == 0.0 && l.wounded == 0.0));
        assert_eq!(
            r.hidden_killed, 0.0,
            "the hidden are reached by the success action"
        );
    }

    /// A pack of `count` wolves broken in one round by eight spears, but not destroyed.
    fn broken_pack_battle(pursue: Pursuit) -> (Battle, BattleConfig) {
        let mut cfg = config();
        cfg.break_point_attack = 0.05;
        let mut army = group_of(GroupKind::Army, 8.0, true);
        army.pursuit = pursue;
        (open(vec![army, pack_group(100.0, WOLF)]), cfg)
    }

    #[test]
    fn people_pursuing_a_slower_broken_pack_strike_it_again() {
        let combat = CombatTuning::default();
        let (mut hold, cfg) = broken_pack_battle(Pursuit::Hold);
        fight_round(&mut hold, &context(&combat, &cfg, SLOW_SPEED, 0.0));
        let (mut chase, cfg) = broken_pack_battle(Pursuit::Pursue);
        let r = fight_round(&mut chase, &context(&combat, &cfg, SLOW_SPEED, 0.0));
        assert!(r.losses[1].broke, "the pack broke");
        assert!(r.losses[1].pursued > 0.0);
        assert!(
            lost(chase.group(GroupKind::Pack).unwrap())
                > lost(hold.group(GroupKind::Pack).unwrap())
        );
    }

    #[test]
    fn people_pursuing_a_faster_broken_pack_catch_nothing() {
        let combat = CombatTuning::default();
        let (mut hold, cfg) = broken_pack_battle(Pursuit::Hold);
        fight_round(&mut hold, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        let (mut chase, cfg) = broken_pack_battle(Pursuit::Pursue);
        let r = fight_round(&mut chase, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert!(r.losses[1].broke);
        assert_eq!(r.losses[1].pursued, 0.0);
        assert_eq!(
            lost(chase.group(GroupKind::Pack).unwrap()),
            lost(hold.group(GroupKind::Pack).unwrap())
        );
    }

    #[test]
    fn a_group_on_regroup_takes_a_reduced_share_of_the_blows() {
        let combat = CombatTuning::default();
        let cfg = config();
        let army = group_of(GroupKind::Army, 100.0, false);
        let mut militia = army.clone();
        militia.kind = GroupKind::Militia;
        militia.order = GroupOrder::Regroup;
        let mut b = open(vec![army, militia, pack_group(200.0, WOLF)]);
        fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        let held = lost(b.group(GroupKind::Army).unwrap());
        let fell_back = lost(b.group(GroupKind::Militia).unwrap());
        assert!(held > 0.0);
        let expected = cfg.regroup_blow_share;
        assert!(
            (fell_back / held - expected).abs() < 0.05,
            "regroup took {fell_back} against {held}"
        );
    }

    #[test]
    fn the_hidden_take_only_a_stray_share_while_the_defence_holds() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, false),
            pack_group(100.0, WOLF),
        ]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 10.0));
        let hidden = r.hidden_killed + r.hidden_wounded;
        let fighters = lost(b.group(GroupKind::Army).unwrap());
        assert!(hidden > 0.0, "strays reach the camp");
        assert!(
            hidden < fighters,
            "but only a share of what the fighters take"
        );
        let mut none = open(vec![
            group_of(GroupKind::Army, 10.0, false),
            pack_group(100.0, WOLF),
        ]);
        let r = fight_round(&mut none, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert_eq!(r.hidden_killed + r.hidden_wounded, 0.0);
    }

    #[test]
    fn a_routed_defence_is_not_fought_again_and_the_hidden_are_left_for_the_success_action() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut army = group_of(GroupKind::Army, 3.0, false);
        army.broken = true;
        let mut b = open(vec![army, pack_group(10.0, WOLF)]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 10.0));
        assert_eq!(r.outcome, Some(BattleOutcome::CampTaken));
        assert!(!r.fought);
        assert_eq!(r.hidden_killed + r.hidden_wounded, 0.0);
    }

    #[test]
    fn strikes_are_reported_by_the_weapon_that_landed_them() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, true),
            pack_group(8.0, WOLF),
        ]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        let spear_strikes: f32 = r
            .strikes
            .iter()
            .filter(|s| s.weapon.as_deref() == Some("spear"))
            .map(|s| s.strikes)
            .sum();
        assert_eq!(spear_strikes, 10.0, "ten spears each landed one strike");
        assert!(r
            .strikes
            .iter()
            .any(|s| s.group == GroupKind::Pack && s.weapon.is_none()));
    }

    #[test]
    fn an_unsettled_battle_carries_over_with_its_damage_on_the_ledgers() {
        let combat = CombatTuning::default();
        let mut cfg = config();
        cfg.rounds_per_turn = 1;
        // Bare-handed on both sides' gate: the army's defence 1 against the wolf's attack 3 takes
        // damage; the wolf's defence 3 shuts bare hands out, so nothing ends it in one round.
        let mut b = open(vec![
            group_of(GroupKind::Army, 200.0, false),
            pack_group(2.0, WOLF),
        ]);
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        let first = fight_turn(&mut b, &ctx);
        assert_eq!(first.len(), 1);
        assert_eq!(b.outcome, None);
        assert_eq!(b.rounds_fought, 1);
        let army = b.group(GroupKind::Army).unwrap();
        assert_eq!(lost(army), 0.0, "four damage is not yet a body");
        assert!(army.ledger.pending() > 0.0, "but it is banked");
        let banked = army.ledger.pending();
        let second = fight_turn(&mut b, &ctx);
        assert_eq!(second.len(), 1);
        assert_eq!(b.rounds_fought, 2);
        assert!(b.group(GroupKind::Army).unwrap().ledger.pending() > banked);
    }

    #[test]
    fn a_round_is_the_same_round_for_the_same_seed() {
        let combat = CombatTuning::default();
        let cfg = config();
        let build = || {
            open(vec![
                group_of(GroupKind::Army, 10.0, true),
                group_of(GroupKind::Militia, 6.0, true),
                pack_group(30.0, WOLF),
            ])
        };
        let (mut a, mut b) = (build(), build());
        let ctx = context(&combat, &cfg, WOLF_SPEED, 4.0);
        assert_eq!(fight_turn(&mut a, &ctx), fight_turn(&mut b, &ctx));
        assert_eq!(a, b);
    }
}
