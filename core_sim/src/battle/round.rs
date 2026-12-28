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

use crate::battle::front::{
    effective, is_present, order_landing, place, side_surprised, Placement,
};
use crate::battle::skill::after_a_round;
use crate::battle::{
    is_fighting_group, Battle, BattleGroup, BattleOutcome, Cohort, GroupKind, GroupOrder, Pursuit,
    Stance, FRESH,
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
    pub(crate) fn of(&self, kind: GroupKind) -> CombatStats {
        match kind {
            GroupKind::Army | GroupKind::Militia | GroupKind::Unit => self.people,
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
    /// How fast people tire at the front (the `person` row's `tire_rate`).
    pub people_tire_rate: f32,
    /// How fast the pack's species tires at the front (its `tire_rate`).
    pub pack_tire_rate: f32,
    /// The camp's hidden non-fighters (people in camp who are neither army nor militia).
    pub hidden: f32,
    /// Rollback-stable: composed by the caller from `(map_seed, tick, battle id)`.
    pub seed: u64,
    /// The turn being fought (the tick; the clock [`Battle::started_turn`] uses). Stamped on every
    /// [`crate::battle::RoundLogEntry`] the turn adds.
    pub turn: u64,
}

impl RoundContext<'_> {
    /// The multiplier on `battle.tiredness_per_round` a group of `kind` tires at.
    fn tire_rate(&self, kind: GroupKind) -> f32 {
        match kind {
            GroupKind::Army | GroupKind::Militia | GroupKind::Unit => self.people_tire_rate,
            GroupKind::Pack => self.pack_tire_rate,
        }
    }

    fn mover(&self, kind: GroupKind) -> Mover {
        match kind {
            GroupKind::Army | GroupKind::Militia | GroupKind::Unit => Mover::People,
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
    /// The striking group's index in the battle's group list.
    pub index: usize,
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

/// `(group, block, cohort)` of a contingent id the engine built (`"g:b:k"`).
fn origin(id: &ContingentId) -> Option<(usize, usize, usize)> {
    let mut parts = id.as_str().split(':');
    let g = parts.next()?.parse().ok()?;
    let b = parts.next()?.parse().ok()?;
    let k = parts.next()?.parse().ok()?;
    Some((g, b, k))
}

/// One side of a clash: groups (by index) with the share of their headcount that takes part and the
/// landing multiplier they fight at ([`Contingent::landing`] — a falling-back group or a pursuit
/// round lands fewer blows, it does not field fewer people), and the share of the damage dealt to
/// them that is kept (`0` to leave a side unscathed, as a pursuit does).
struct Side {
    groups: Vec<(usize, f32, f32)>,
    received: f32,
    /// Fights surprised (round 1 of a surprised side): the cohorts land at `surprise_landing`.
    surprised: bool,
}

/// Damage and strikes gathered over a round's clashes, before the ledgers settle them.
struct Tally {
    /// Damage taken, by `[group][block][cohort]`.
    damage: Vec<Vec<Vec<f32>>>,
    killed_rows: Vec<f32>,
    down_rows: Vec<f32>,
    /// Strikes landed, by `[group][block]` (wear is per block).
    strikes: Vec<Vec<f32>>,
}

impl Tally {
    fn new(battle: &Battle) -> Self {
        Self {
            damage: battle
                .groups
                .iter()
                .map(|g| {
                    g.contingents
                        .iter()
                        .map(|b| vec![0.0; b.cohorts.len()])
                        .collect()
                })
                .collect(),
            killed_rows: vec![0.0; battle.groups.len()],
            down_rows: vec![0.0; battle.groups.len()],
            strikes: battle
                .groups
                .iter()
                .map(|g| vec![0.0; g.contingents.len()])
                .collect(),
        }
    }

    fn record(
        &mut self,
        (group, block, cohort): (usize, usize, usize),
        row: &ContingentResult,
        received: f32,
    ) {
        self.damage[group][block][cohort] += row.damage_dealt * received;
        self.killed_rows[group] += row.killed * received;
        self.down_rows[group] += (row.killed + row.wounded) * received;
        self.strikes[group][block] += row.strikes_landed;
    }
}

fn force_of(
    battle: &Battle,
    ctx: &RoundContext,
    placement: &Placement,
    side: &Side,
    id: u64,
) -> Force {
    let mut contingents = Vec::new();
    for &(gi, scale, landing) in &side.groups {
        let group = &battle.groups[gi];
        let body = ctx.bodies.of(group.kind);
        for (bi, block) in group.contingents.iter().enumerate() {
            for (ki, cohort) in block.cohorts.iter().enumerate() {
                // **Who is engaged is the placement's headcount** (`battle/front.rs`): a waiting
                // fighter is left out of the clash, so it deals nothing and is not struck. The
                // side's `scale` is its share of the clash.
                let engaged = placement.engaged[gi][bi][ki].min(cohort.standing);
                if engaged <= 0.0 {
                    continue;
                }
                // **`landing` is the one seam situational factors enter through**; skill, tiredness
                // and surprise come from `front::effective`, a Regroup order and a pursuit round
                // pass their share in `landing`.
                let eff = effective(group, block, cohort.tiredness, ctx.battle, side.surprised);
                let mut contingent = Contingent::new(
                    ContingentId(format!("{gi}:{bi}:{ki}")),
                    engaged * scale,
                    CombatStats {
                        attack: eff.attack,
                        defense: eff.defense,
                        ..body
                    },
                );
                contingent.landing = landing * eff.landing;
                contingents.push(contingent);
            }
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
fn clash(
    battle: &Battle,
    ctx: &RoundContext,
    placement: &Placement,
    tally: &mut Tally,
    seed: u64,
    (a, b): (&Side, &Side),
) {
    let payload = FightPayload {
        sides: vec![
            force_of(battle, ctx, placement, a, SIDE_A),
            force_of(battle, ctx, placement, b, SIDE_B),
        ],
        terrain: Vec::new(),
        seed,
    };
    let outcome = resolve_fight(&payload, ctx.combat);
    for row in &outcome.results {
        let side = if row.force == ForceId(SIDE_A) { a } else { b };
        let Some(from) = origin(&row.kind) else {
            continue;
        };
        tally.record(from, row, side.received);
    }
}

/// Settle a tally onto the groups: each group's gathered damage goes through its ledger, and the
/// bodies it finishes come off its cohorts in proportion to the damage each took. Returns the bodies
/// removed from each cohort, `[group][block][cohort]`.
fn settle(
    battle: &mut Battle,
    ctx: &RoundContext,
    tally: &Tally,
    report: &mut RoundReport,
) -> Vec<Vec<Vec<f32>>> {
    let mut removed_by_cohort: Vec<Vec<Vec<f32>>> = battle
        .groups
        .iter()
        .map(|g| {
            g.contingents
                .iter()
                .map(|b| vec![0.0; b.cohorts.len()])
                .collect()
        })
        .collect();
    for (gi, group) in battle.groups.iter_mut().enumerate() {
        let total: f32 = tally.damage[gi].iter().flatten().sum();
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
        // **Whole soldiers only.** `down` is already a whole number of bodies (the ledger keeps the
        // unfinished damage, as a fraction, from round to round); it is shared out over the cohorts
        // by the damage each took, every share a whole number no larger than who stands there.
        let damage: Vec<f32> = group
            .contingents
            .iter()
            .enumerate()
            .flat_map(|(bi, b)| (0..b.cohorts.len()).map(move |ki| tally.damage[gi][bi][ki]))
            .collect();
        let room: Vec<f32> = group
            .contingents
            .iter()
            .flat_map(|b| b.cohorts.iter().map(|c| c.standing))
            .collect();
        let shares = apportion_whole(down, &damage, &room);
        let removed: f32 = shares.iter().sum();
        let mut flat = shares.into_iter();
        for (bi, block) in group.contingents.iter_mut().enumerate() {
            for (ki, cohort) in block.cohorts.iter_mut().enumerate() {
                let taken = flat.next().unwrap_or(0.0);
                cohort.standing -= taken;
                removed_by_cohort[gi][bi][ki] = taken;
            }
        }
        // The killed share of those whole losses is whole too: the fraction a round cannot make
        // into a soldier is carried on the group to the next round.
        let killed_owed = removed * killed_share + group.killed_carry;
        let killed = killed_owed.floor().min(removed);
        group.killed_carry = killed_owed - killed;
        let wounded = removed - killed;
        group.killed += killed;
        group.wounded += wounded;
        report.losses[gi].killed += killed;
        report.losses[gi].wounded += wounded;
    }
    removed_by_cohort
}

/// **Share `total` whole bodies over cohorts by `weights`** (largest remainder): every share is a
/// whole number, no share exceeds its cohort's `room`, and the shares sum to `total` unless nobody
/// has room left, in which case the surplus is dropped. A cohort struck for nothing takes nothing
/// unless the others are full.
fn apportion_whole(total: f32, weights: &[f32], room: &[f32]) -> Vec<f32> {
    let total = total.floor();
    // A cohort can only give up whole bodies: a fraction of room is no room.
    let room: Vec<f32> = room.iter().map(|r| r.floor()).collect();
    let weight_sum: f32 = weights.iter().sum();
    let mut shares = vec![0.0_f32; weights.len()];
    let mut remainders = vec![0.0_f32; weights.len()];
    if weight_sum > 0.0 {
        for (i, w) in weights.iter().enumerate() {
            let quota = total * w / weight_sum;
            shares[i] = quota.floor().min(room[i]);
            remainders[i] = quota - quota.floor();
        }
    }
    let mut order: Vec<usize> = (0..weights.len()).collect();
    order.sort_by(|&a, &b| remainders[b].total_cmp(&remainders[a]));
    let mut left = total - shares.iter().sum::<f32>();
    // The surplus goes to the struck cohorts first, and only when they are full to the rest.
    for struck in [true, false] {
        while left >= 1.0 {
            let mut gave = false;
            for &i in &order {
                if left >= 1.0 && (weights[i] > 0.0) == struck && room[i] - shares[i] >= 1.0 {
                    shares[i] += 1.0;
                    left -= 1.0;
                    gave = true;
                }
            }
            if !gave {
                break;
            }
        }
    }
    shares
}

fn note_strikes(battle: &Battle, tally: &Tally, report: &mut RoundReport) {
    for (gi, group) in battle.groups.iter().enumerate() {
        for (block, strikes) in group.contingents.iter().zip(&tally.strikes[gi]) {
            if *strikes > 0.0 {
                report.strikes.push(StrikeTally {
                    group: group.kind,
                    index: gi,
                    weapon: block.weapon.clone(),
                    tier: block.tier.clone(),
                    strikes: *strikes,
                });
            }
        }
    }
}

/// The loss share at which a group breaks: its stances' break points, weighted by who stands in each.
///
/// No group breaks before it has lost `break_min_losses` of its people: the share is raised to that
/// many bodies of the start headcount (and capped at 1).
pub(crate) fn break_point(group: &BattleGroup, config: &BattleConfig) -> f32 {
    floored_break_point(break_share(group, config), group.start_count, config)
}

/// A break share raised to `battle.break_min_losses` bodies of `start_count` (capped at 1); a group
/// with no start headcount keeps `share`. The one floor statement, shared with the peacetime card.
pub(crate) fn floored_break_point(share: f32, start_count: f32, config: &BattleConfig) -> f32 {
    if start_count <= 0.0 {
        return share;
    }
    share.max(config.break_min_losses / start_count).min(1.0)
}

/// The break share before the floor: the group's own override, else its stances' weighted points
/// raised by its leaders' `hold`.
fn break_share(group: &BattleGroup, config: &BattleConfig) -> f32 {
    if let Some(own) = group.break_point {
        return own;
    }
    let standing = group.standing();
    if standing <= 0.0 {
        return config.break_point_defence * (1.0 + group.lead.hold);
    }
    let blend: f32 = group
        .contingents
        .iter()
        .map(|b| {
            let point = match b.stance {
                Stance::Defence => config.break_point_defence,
                Stance::Attack => config.break_point_attack,
            };
            point * b.standing() / standing
        })
        .sum();
    blend * (1.0 + group.lead.hold)
}

/// A group's share of the blows its side takes: the headcount it has engaged, cut to the regroup
/// share while it falls back.
fn blow_weight(group: &BattleGroup, engaged: f32, config: &BattleConfig) -> f32 {
    match group.order {
        GroupOrder::Regroup => engaged * config.regroup_blow_share,
        GroupOrder::Hold | GroupOrder::Retreat => engaged,
    }
}

/// Who has been left standing: `None` while both sides still have a group on the field.
fn standing_outcome(battle: &Battle) -> Option<BattleOutcome> {
    let holds = |defends: bool| {
        battle
            .groups
            .iter()
            .any(|g| g.defends() == defends && is_fighting_group(g))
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
        .any(|g| !g.kind.defends() && g.kind != GroupKind::Unit && g.order == GroupOrder::Retreat);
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

    // A Unit group ordered to retreat leaves the field alone: broken, it fights no more, and the
    // battle goes on with whoever else stands (`standing_outcome` ends it when no attacker does).
    for group in &mut battle.groups {
        if group.kind == GroupKind::Unit && group.order == GroupOrder::Retreat {
            group.broken = true;
        }
    }
    if let Some(outcome) = standing_outcome(battle) {
        battle.outcome = Some(outcome);
        report.outcome = Some(outcome);
        return report;
    }

    battle.rounds_fought += 1;
    let round = battle.rounds_fought;
    let seed = mix(ctx.seed, u64::from(round));
    let mut call = 0_u64;
    let mut next_seed = || {
        call += 1;
        mix(seed, call)
    };

    // **Who is on the front this round** - the places close combat gives each side, filled by each
    // group's front order. A waiting fighter takes no part in any clash below.
    let placement = place(battle, ctx);
    let engaged_in = |gi: usize| placement.group_total(gi) > 0.0;
    let defenders: Vec<usize> = (0..battle.groups.len())
        .filter(|&i| {
            battle.groups[i].defends()
                && is_present(battle, &battle.groups[i], round)
                && engaged_in(i)
        })
        .collect();
    let attackers: Vec<usize> = (0..battle.groups.len())
        .filter(|&i| {
            !battle.groups[i].defends()
                && is_present(battle, &battle.groups[i], round)
                && engaged_in(i)
        })
        .collect();
    let broke_before: Vec<f32> = battle
        .groups
        .iter()
        .map(|g| break_point(g, ctx.battle))
        .collect();
    let was_fighting: Vec<bool> = battle.groups.iter().map(is_fighting_group).collect();

    let weights: Vec<f32> = defenders
        .iter()
        .map(|&i| blow_weight(&battle.groups[i], placement.group_total(i), ctx.battle))
        .collect();
    let weight_total: f32 = weights.iter().sum();
    let defenders_engaged: f32 = defenders.iter().map(|&d| placement.group_total(d)).sum();
    let hidden_in_play = ctx.hidden > 0.0;
    let reaching_fighters = if hidden_in_play {
        1.0 - ctx.battle.stray_share
    } else {
        1.0
    };
    let defence_surprised = side_surprised(battle, true, round);
    let attack_surprised = side_surprised(battle, false, round);

    let mut tally = Tally::new(battle);
    for (&gi, weight) in defenders.iter().zip(&weights) {
        if attackers.is_empty() {
            break;
        }
        // A group's share of the attackers' blows; with every group's weight at zero the blows fall
        // by the headcount engaged alone.
        let share = if weight_total > 0.0 {
            weight / weight_total
        } else {
            placement.group_total(gi) / defenders_engaged
        };
        // A group falling back lands only `regroup_blow_share` of its blows - through `landing`, so
        // the whole engaged group still stands in the clash.
        let landing = order_landing(&battle.groups[gi], ctx.battle);
        let a = Side {
            groups: vec![(gi, 1.0, landing)],
            received: 1.0,
            surprised: defence_surprised,
        };
        let b = Side {
            groups: attackers
                .iter()
                .map(|&i| {
                    // A Unit group on Regroup is honoured like a defender's: it takes and gives
                    // back only `regroup_blow_share` of the blows.
                    let group = &battle.groups[i];
                    let falling_back =
                        group.kind == GroupKind::Unit && group.order == GroupOrder::Regroup;
                    let held = if falling_back {
                        ctx.battle.regroup_blow_share
                    } else {
                        1.0
                    };
                    (i, share * reaching_fighters * held, NEUTRAL_LANDING)
                })
                .collect(),
            received: 1.0,
            surprised: attack_surprised,
        };
        clash(battle, ctx, &placement, &mut tally, next_seed(), (&a, &b));
    }
    if hidden_in_play && ctx.battle.stray_share > 0.0 {
        stray_blows(
            battle,
            ctx,
            &placement,
            &mut tally,
            next_seed(),
            &attackers,
            &mut report,
        );
    }
    note_strikes(battle, &tally, &mut report);
    let removed = settle(battle, ctx, &tally, &mut report);
    tire_and_teach(battle, ctx, &placement, &removed, &was_fighting);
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
    battle: &mut Battle,
    ctx: &RoundContext,
    placement: &Placement,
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
        surprised: side_surprised(battle, false, battle.rounds_fought),
    };
    let payload = FightPayload {
        sides: vec![hidden, force_of(&*battle, ctx, placement, &strays, SIDE_B)],
        terrain: Vec::new(),
        seed,
    };
    for row in resolve_fight(&payload, ctx.combat).results {
        if row.force == ForceId(SIDE_A) {
            // **Whole people only**: the fraction the strays' blows leave is carried on the
            // battle to the next round. No more people fall in a turn than hide in the camp
            // (`ctx.hidden` is fixed for the turn, so earlier rounds' losses come off the room), and
            // a whole loss the cap trims is dropped, never carried.
            let mut room = (ctx.hidden.floor() - battle.hidden_lost_this_turn).max(0.0);
            let killed_owed = row.killed + battle.hidden_killed_carry;
            let killed = killed_owed.floor().min(room);
            battle.hidden_killed_carry = killed_owed - killed_owed.floor();
            room -= killed;
            let wounded_owed = row.wounded + battle.hidden_wounded_carry;
            let wounded = wounded_owed.floor().min(room);
            battle.hidden_wounded_carry = wounded_owed - wounded_owed.floor();
            battle.hidden_lost_this_turn += killed + wounded;
            report.hidden_killed += killed;
            report.hidden_wounded += wounded;
            battle.hidden_killed += killed;
            battle.hidden_wounded += wounded;
        } else if let Some(from) = origin(&row.kind) {
            tally.record(from, &row, strays.received);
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
    let everyone = Placement::everyone(battle);
    for (n, &quarry) in newly_broken.iter().enumerate() {
        let quarry_kind = battle.groups[quarry].kind;
        let quarry_defends = battle.groups[quarry].defends();
        let chasers: Vec<usize> = (0..battle.groups.len())
            .filter(|&i| {
                let g = &battle.groups[i];
                g.defends() != quarry_defends
                    && is_fighting_group(g)
                    && g.pursuit == Pursuit::Pursue
                    && outpaces(
                        &[ctx.mover(g.kind)],
                        &[ctx.mover(quarry_kind)],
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
            surprised: false,
        };
        let b = Side {
            groups: chasers
                .iter()
                .map(|&i| (i, 1.0, ctx.battle.pursuit_blow_share))
                .collect(),
            received: 0.0,
            surprised: false,
        };
        clash(
            battle,
            ctx,
            &everyone,
            &mut tally,
            mix(seed, n as u64),
            (&a, &b),
        );
        note_strikes(battle, &tally, report);
        let before = (battle.groups[quarry].killed, battle.groups[quarry].wounded);
        settle(battle, ctx, &tally, report);
        report.losses[quarry].pursued +=
            battle.groups[quarry].killed - before.0 + battle.groups[quarry].wounded - before.1;
    }
}

/// **After a round: tiredness and skill.** A group on Regroup recovers `recovery_regroup` in every
/// cohort. Otherwise the engaged part of each cohort gains `tiredness_per_round x tire_rate` and the
/// waiting part recovers `recovery_waiting`, so a cohort splits in two and the list is merged back
/// ([`crate::battle::Contingent::merge_cohorts`]). A people's group that was engaged learns from it
/// (`skill::after_a_round`).
fn tire_and_teach(
    battle: &mut Battle,
    ctx: &RoundContext,
    placement: &Placement,
    removed: &[Vec<Vec<f32>>],
    was_fighting: &[bool],
) {
    let cfg = ctx.battle;
    for (gi, group) in battle.groups.iter_mut().enumerate() {
        if !was_fighting[gi] {
            continue;
        }
        let gain = cfg.tiredness_per_round * ctx.tire_rate(group.kind);
        let regroup = group.order == GroupOrder::Regroup;
        for (bi, block) in group.contingents.iter_mut().enumerate() {
            let mut next = Vec::with_capacity(block.cohorts.len() * 2);
            for (ki, cohort) in block.cohorts.iter().enumerate() {
                let engaged = (placement.engaged[gi][bi][ki] - removed[gi][bi][ki])
                    .clamp(0.0, cohort.standing);
                // A group falling back recovers at the regroup rate instead of tiring.
                let engaged_tiredness = if regroup {
                    (cohort.tiredness - cfg.recovery_regroup).max(FRESH)
                } else {
                    (cohort.tiredness + gain).min(1.0)
                };
                next.push(Cohort {
                    standing: engaged,
                    tiredness: engaged_tiredness,
                });
                next.push(Cohort {
                    standing: cohort.standing - engaged,
                    tiredness: (cohort.tiredness - cfg.recovery_waiting).max(FRESH),
                });
            }
            block.cohorts = next;
            block.merge_cohorts();
        }
        if (group.kind.defends() || group.kind == GroupKind::Unit)
            && placement.group_total(gi) > 0.0
        {
            group.skill = after_a_round(group.skill, cfg);
        }
    }
}

/// **Overnight**: between one turn's rounds and the next, every fighter recovers
/// `battle.recovery_overnight` of its tiredness.
pub fn rest_overnight(battle: &mut Battle, config: &BattleConfig) {
    for group in &mut battle.groups {
        for block in &mut group.contingents {
            block.recover(config.recovery_overnight);
        }
    }
}

/// **Fight a turn's rounds** ([`BattleConfig::rounds_per_turn`]), stopping early when the battle
/// ends. A battle unsettled at the limit carries over with its damage on the ledgers. Each round
/// appends one [`crate::battle::RoundLogEntry`] stamped with `ctx.turn`; the log is never cleared,
/// so it holds every round of the battle.
pub fn fight_turn(battle: &mut Battle, ctx: &RoundContext) -> Vec<RoundReport> {
    let mut reports = Vec::new();
    battle.hidden_lost_this_turn = 0.0;
    for _ in 0..ctx.battle.rounds_per_turn {
        if battle.outcome.is_some() {
            break;
        }
        reports.push(fight_round(battle, ctx));
        battle.round_log.push(crate::battle::RoundLogEntry {
            round: battle.rounds_fought,
            turn: ctx.turn,
            groups: battle
                .groups
                .iter()
                .map(|group| crate::battle::RoundLogGroup {
                    standing: group.standing(),
                    killed: group.killed,
                    wounded: group.wounded,
                    broken: group.broken,
                })
                .collect(),
            hidden_killed: battle.hidden_killed,
            hidden_wounded: battle.hidden_wounded,
        });
    }
    reports
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::battle::muster::{muster, pack_group, Bare, MusterInput, Weapon};
    use crate::battle::{BattleGroup, Battles};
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
            militia: if kind == GroupKind::Militia {
                count
            } else {
                0.0
            },
            weapons: &weapons,
            bare: Bare {
                attack: PERSON.attack,
                defense: PERSON.defense,
            },
            army_order: GroupOrder::Hold,
            front: crate::battle::FrontOrder::default(),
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
            people_tire_rate: 1.0,
            pack_tire_rate: 1.0,
            hidden,
            seed: 7,
            turn: 1,
        }
    }

    fn lost(group: &BattleGroup) -> f32 {
        group.killed + group.wounded
    }

    /// The wolf's shipped `body_mass` (`fauna_config.json`): it sets the close-combat cap's size factor.
    const WOLF_BODY_MASS: f32 = 5.3;

    fn is_whole(x: f32) -> bool {
        x.fract() == 0.0
    }

    fn assert_whole_battle(b: &Battle, reports: &[RoundReport]) {
        for group in &b.groups {
            assert!(is_whole(group.killed) && is_whole(group.wounded));
            for block in &group.contingents {
                for cohort in &block.cohorts {
                    assert!(is_whole(cohort.standing), "cohort {}", cohort.standing);
                }
            }
        }
        for r in reports {
            assert!(is_whole(r.hidden_killed) && is_whole(r.hidden_wounded));
            for l in &r.losses {
                assert!(is_whole(l.killed), "killed {}", l.killed);
                assert!(is_whole(l.wounded), "wounded {}", l.wounded);
            }
        }
    }

    #[test]
    fn a_real_wolf_against_a_big_camp_kills_and_wounds_whole_soldiers() {
        let combat = CombatTuning::default();
        let cfg = config();
        let wolf = CombatStats {
            body_mass: WOLF_BODY_MASS,
            ..WOLF
        };
        let mut ctx = context(&combat, &cfg, WOLF_SPEED, 7.0);
        ctx.bodies.pack = wolf;
        for seed in 0..8 {
            ctx.seed = seed;
            let mut b = open(vec![
                group_of(GroupKind::Army, 25.0, true),
                pack_group(6.0, wolf),
            ]);
            let reports = fight_turn(&mut b, &ctx);
            assert_whole_battle(&b, &reports);
        }
    }

    #[test]
    fn a_surprised_odd_sized_side_fights_whole_fighters() {
        let combat = CombatTuning::default();
        let cfg = config();
        let wolf = CombatStats {
            body_mass: WOLF_BODY_MASS,
            ..WOLF
        };
        let mut ctx = context(&combat, &cfg, WOLF_SPEED, 5.0);
        ctx.bodies.pack = wolf;
        for seed in 0..8 {
            ctx.seed = seed;
            let mut b = open(vec![
                group_of(GroupKind::Army, 7.0, true),
                group_of(GroupKind::Militia, 5.0, true),
                pack_group(6.0, wolf),
            ]);
            b.surprise = Surprise {
                defence: true,
                attack: false,
            };
            b.rounds_fought = SURPRISE_ROUND;
            let placed = place(&b, &ctx);
            assert!(is_whole(placed.group_total(0)), "{}", placed.group_total(0));
            let reports = fight_turn(&mut b, &ctx);
            assert_whole_battle(&b, &reports);
        }
    }

    #[test]
    fn apportion_whole_hands_out_whole_shares_from_fractional_rooms() {
        let shares = apportion_whole(5.0, &[1.0, 0.0], &[3.5, 3.5]);
        assert!(shares.iter().all(|s| is_whole(*s)), "{shares:?}");
        assert!(shares.iter().sum::<f32>() <= 5.0, "{shares:?}");
        assert!(shares.iter().zip([3.0, 3.0]).all(|(s, r)| *s <= r));
        let shares = apportion_whole(4.7, &[2.0, 1.0, 1.0], &[0.6, 1.9, 7.2]);
        assert!(shares.iter().all(|s| is_whole(*s)), "{shares:?}");
        assert!(shares.iter().sum::<f32>() <= 4.0, "{shares:?}");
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

    /// A group of `count` people attacking as a marching unit.
    fn unit_group(count: f32) -> BattleGroup {
        let mut group = group_of(GroupKind::Army, count, false);
        group.kind = GroupKind::Unit;
        group.unit = Some(crate::army::UnitId(1));
        group
    }

    #[test]
    fn a_unit_group_on_regroup_takes_a_reduced_share_of_the_blows() {
        let combat = CombatTuning::default();
        let cfg = config();
        let hold = unit_group(100.0);
        let mut back = unit_group(100.0);
        back.order = GroupOrder::Regroup;
        let mut b = open(vec![group_of(GroupKind::Army, 200.0, false), hold, back]);
        fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        let held = lost(&b.groups[1]);
        let fell_back = lost(&b.groups[2]);
        assert!(held > 0.0);
        assert!(
            (fell_back / held - cfg.regroup_blow_share).abs() < 0.05,
            "regroup took {fell_back} against {held}"
        );
    }

    #[test]
    fn a_unit_group_that_retreats_leaves_alone_and_the_camp_holds_when_none_remain() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut leaving = unit_group(10.0);
        leaving.order = GroupOrder::Retreat;
        let staying = unit_group(10.0);
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, false),
            leaving,
            staying,
        ]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert!(b.groups[1].broken, "the retreating group is out");
        assert!(
            !b.groups[2].broken && r.fought,
            "the other goes on fighting"
        );
        assert_eq!(lost(&b.groups[1]), 0.0, "and was never struck");

        let mut alone = unit_group(10.0);
        alone.order = GroupOrder::Retreat;
        let mut b = open(vec![group_of(GroupKind::Army, 10.0, false), alone]);
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 0.0));
        assert_eq!(r.outcome, Some(BattleOutcome::CampHeld));
        assert!(!r.fought);
    }

    #[test]
    fn the_hidden_take_only_a_stray_share_while_the_defence_holds() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, false),
            pack_group(100.0, WOLF),
        ]);
        // The strays' share is under one person a round: it is carried on the battle, and only a
        // whole person ever falls.
        let r = fight_round(&mut b, &context(&combat, &cfg, WOLF_SPEED, 10.0));
        let hidden = r.hidden_killed + r.hidden_wounded;
        let owed = hidden + b.hidden_killed_carry + b.hidden_wounded_carry;
        let fighters = lost(b.group(GroupKind::Army).unwrap());
        assert!(owed > 0.0, "strays reach the camp");
        assert_eq!(hidden, hidden.floor(), "and only whole people fall");
        assert!(
            owed < fighters,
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
        let second_ctx = RoundContext { turn: 2, ..ctx };
        let second = fight_turn(&mut b, &second_ctx);
        assert_eq!(second.len(), 1);
        assert_eq!(b.rounds_fought, 2);
        assert_eq!(b.round_log.len(), 2, "the log keeps the first turn's round");
        assert_eq!(
            b.round_log
                .iter()
                .map(|e| (e.round, e.turn))
                .collect::<Vec<_>>(),
            vec![(1, ctx.turn), (2, 2)]
        );
        assert!(b.group(GroupKind::Army).unwrap().ledger.pending() > banked);
    }

    #[test]
    fn the_round_log_keeps_the_whole_battle_across_turns() {
        let combat = CombatTuning::default();
        let cfg = config();
        let mut b = open(vec![
            group_of(GroupKind::Army, 400.0, false),
            pack_group(2.0, WOLF),
        ]);
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        for turn in [ctx.turn, ctx.turn + 1] {
            if b.outcome.is_some() {
                break;
            }
            fight_turn(&mut b, &RoundContext { turn, ..ctx });
        }
        assert_eq!(b.round_log.len(), b.rounds_fought as usize);
        for (index, entry) in b.round_log.iter().enumerate() {
            assert_eq!(entry.round as usize, index + 1);
            assert!(entry.groups.len() <= b.groups.len());
        }
        assert!(b.round_log.windows(2).all(|w| w[0].turn <= w[1].turn));
        let turns: std::collections::BTreeSet<u64> = b.round_log.iter().map(|e| e.turn).collect();
        if b.rounds_fought > cfg.rounds_per_turn {
            assert_eq!(turns.len(), 2, "both turns' rows are kept");
        }
    }

    // ---- The battle layer: front order, rotation, tiredness, skill, surprise (#850) ----------

    use crate::battle::{
        fatigue_multiplier, Contingent as Block, FrontOrder, Surprise, SURPRISE_ROUND,
    };
    use crate::combat::{StrikeDraw, EXPECTED_STRIKES};

    /// A combat tuning that reads every roll at its expectation, so a comparison between two
    /// battles is exact rather than a draw.
    fn expectation() -> CombatTuning {
        CombatTuning {
            draw: StrikeDraw::Quantile {
                sigmas: EXPECTED_STRIKES,
            },
            ..CombatTuning::default()
        }
    }

    /// An army of unequal blocks `(attack, defense, count)`, all on defence and fresh.
    fn army_of(blocks: &[(f32, f32, f32)], front: FrontOrder) -> BattleGroup {
        let mut army = group_of(GroupKind::Army, 1.0, false);
        army.contingents = blocks
            .iter()
            .map(|&(attack, defense, count)| {
                Block::fresh(None, None, Stance::Defence, count, attack, defense)
            })
            .collect();
        army.start_count = blocks.iter().map(|b| b.2).sum();
        army.front = front;
        army
    }

    fn engaged_by_block(placement: &Placement) -> Vec<f32> {
        placement.engaged[0]
            .iter()
            .map(|cohorts| cohorts.iter().sum())
            .collect()
    }

    /// Three blocks of three against one wolf (four places): a glass cannon, a sturdy hitter, and a
    /// defender with no attack.
    fn front_fixture(front: FrontOrder) -> (Battle, CombatTuning, BattleConfig) {
        let blocks = [(6.0, 0.0, 3.0), (3.0, 12.0, 3.0), (0.0, 12.0, 3.0)];
        let b = open(vec![army_of(&blocks, front), pack_group(1.0, WOLF)]);
        (b, expectation(), config())
    }

    #[test]
    fn strike_hard_puts_the_highest_damage_cohort_in_front() {
        let (b, combat, cfg) = front_fixture(FrontOrder::StrikeHard);
        let placed = engaged_by_block(&place(&b, &context(&combat, &cfg, WOLF_SPEED, 0.0)));
        assert_eq!(placed, vec![3.0, 1.0, 0.0], "glass cannon, then sturdy");
    }

    #[test]
    fn wear_them_down_puts_a_sturdy_hitter_ahead_of_a_glass_cannon_and_a_zero_attack_last() {
        let (b, combat, cfg) = front_fixture(FrontOrder::WearThemDown);
        let placed = engaged_by_block(&place(&b, &context(&combat, &cfg, WOLF_SPEED, 0.0)));
        assert_eq!(placed, vec![1.0, 3.0, 0.0], "sturdy first, glass next");
        assert_eq!(placed[2], 0.0, "a defender with no attack ranks last");
    }

    /// People with bare hands against two wolves: eight places, the rest wait.
    fn crowd(people: f32) -> Battle {
        open(vec![
            group_of(GroupKind::Army, people, false),
            pack_group(2.0, WOLF),
        ])
    }

    #[test]
    fn those_who_wait_take_no_damage_and_deal_none_and_fresh_cohorts_rotate_in() {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        let mut crowded = crowd(20.0);
        let mut exact = crowd(8.0);
        let first = fight_round(&mut crowded, &ctx);
        let exact_first = fight_round(&mut exact, &ctx);
        // Only the eight at the front fought: the same round as a camp of exactly eight.
        assert_eq!(first.losses[1], exact_first.losses[1], "the pack's loss");
        assert_eq!(first.strikes, exact_first.strikes, "and the blows landed");
        let army = crowded.group(GroupKind::Army).unwrap();
        let waiting = army.contingents[0]
            .cohorts
            .iter()
            .find(|c| c.tiredness == 0.0)
            .expect("the waiting cohort is still fresh");
        assert_eq!(waiting.standing, 12.0, "the waiting twelve took nothing");
        let tired = army.contingents[0]
            .cohorts
            .iter()
            .find(|c| c.tiredness > 0.0)
            .expect("the front tired");
        assert!((tired.tiredness - cfg.tiredness_per_round).abs() < 1e-6);
        // Next round the fresh cohort outranks the tired one and steps in.
        let next = place(&crowded, &ctx);
        let by_cohort: Vec<(f32, f32)> = army.contingents[0]
            .cohorts
            .iter()
            .zip(&next.engaged[0][0])
            .map(|(c, e)| (c.tiredness, *e))
            .collect();
        for (tiredness, engaged) in by_cohort {
            if tiredness == 0.0 {
                assert_eq!(engaged, 8.0, "the fresh cohort fills the places");
            } else {
                assert_eq!(engaged, 0.0, "the tired cohort stands back");
            }
        }
    }

    /// Everything the group took, in damage: whole bodies and what the ledger holds.
    fn damage_taken(group: &BattleGroup) -> f32 {
        (group.killed + group.wounded) * PERSON.durability + group.ledger.pending()
    }

    /// Rounds the whole-soldier test fights: enough that damage builds up across several of them.
    const WHOLE_SOLDIER_ROUNDS: usize = 6;

    #[test]
    fn a_battle_kills_and_wounds_whole_soldiers_and_loses_no_damage_beyond_the_carry() {
        let combat = CombatTuning::default();
        let cfg = config();
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        let mut b = open(vec![
            group_of(GroupKind::Army, 8.0, false),
            pack_group(6.0, WOLF),
        ]);
        let mut killed_and_wounded = 0.0;
        for _ in 0..WHOLE_SOLDIER_ROUNDS {
            let r = fight_round(&mut b, &ctx);
            for (gi, loss) in r.losses.iter().enumerate() {
                assert_eq!(loss.killed, loss.killed.floor(), "round killed, group {gi}");
                assert_eq!(
                    loss.wounded,
                    loss.wounded.floor(),
                    "round wounded, group {gi}"
                );
            }
            for group in &b.groups {
                for block in &group.contingents {
                    for cohort in &block.cohorts {
                        assert_eq!(cohort.standing, cohort.standing.floor(), "standing");
                    }
                }
                assert!(
                    (0.0..1.0).contains(&group.killed_carry),
                    "the carry stays under one soldier"
                );
            }
            killed_and_wounded = lost(&b.groups[0]);
            if r.outcome.is_some() {
                break;
            }
        }
        assert!(killed_and_wounded > 0.0, "liveness: someone went down");
        for group in &b.groups {
            // Every point of damage is either a whole body down or banked in the ledger, and the
            // bank is under one body: the whole losses are within one soldier of the damage dealt.
            let durability = if group.kind == GroupKind::Pack {
                WOLF.durability
            } else {
                PERSON.durability
            };
            assert!(group.ledger.pending() < durability, "under one body banked");
            assert_eq!(lost(group), lost(group).floor(), "whole losses");
            assert_eq!(group.start_count - lost(group), group.standing());
        }
    }

    #[test]
    fn the_surplus_goes_to_struck_cohorts_before_unstruck_ones() {
        let shares = apportion_whole(10.0, &[0.9, 0.1, 0.0], &[5.0, 5.0, 5.0]);
        assert_eq!(shares.iter().sum::<f32>(), 10.0, "every body is placed");
        assert_eq!(
            shares[2], 0.0,
            "the unstruck cohort loses no one while others have room"
        );
        assert_eq!(shares[..2], [5.0, 5.0]);
        // When the struck cohorts are full, the rest take the surplus.
        let shares = apportion_whole(8.0, &[1.0, 0.0], &[5.0, 5.0]);
        assert_eq!(shares, vec![5.0, 3.0]);
    }

    /// People hiding in the camp in the hidden-cap test.
    const FEW_HIDDEN: f32 = 2.0;

    #[test]
    fn the_hidden_cap_is_per_turn_and_the_carries_stay_under_one() {
        let combat = CombatTuning::default();
        let mut cfg = config();
        cfg.rounds_per_turn = 6;
        let mut b = open(vec![
            group_of(GroupKind::Army, 1000.0, false),
            pack_group(60.0, WOLF),
        ]);
        let ctx = context(&combat, &cfg, WOLF_SPEED, FEW_HIDDEN);
        let mut total = 0.0;
        let reports = fight_turn(&mut b, &ctx);
        // The battle's own tally and its last round-log row are the sum of the rounds' hidden losses.
        let killed: f32 = reports.iter().map(|r| r.hidden_killed).sum();
        let wounded: f32 = reports.iter().map(|r| r.hidden_wounded).sum();
        assert_eq!((b.hidden_killed, b.hidden_wounded), (killed, wounded));
        let last = b.round_log.last().expect("rounds were logged");
        assert_eq!((last.hidden_killed, last.hidden_wounded), (killed, wounded));
        assert!(b
            .round_log
            .windows(2)
            .all(|w| w[0].hidden_killed <= w[1].hidden_killed
                && w[0].hidden_wounded <= w[1].hidden_wounded));
        for r in reports {
            total += r.hidden_killed + r.hidden_wounded;
            assert!((0.0..1.0).contains(&b.hidden_killed_carry));
            assert!((0.0..1.0).contains(&b.hidden_wounded_carry));
        }
        assert!(total > 0.0, "the strays reached the hidden");
        assert!(total <= FEW_HIDDEN, "no more fall than hide: {total}");
        assert_eq!(total, total.floor());
    }

    #[test]
    fn a_bigger_group_outlasts_a_smaller_one_of_the_same_kit_through_rotation() {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        let (mut small, mut big) = (crowd(8.0), crowd(24.0));
        for _ in 0..3 {
            fight_round(&mut small, &ctx);
            fight_round(&mut big, &ctx);
        }
        assert!(
            damage_taken(big.group(GroupKind::Army).unwrap())
                < damage_taken(small.group(GroupKind::Army).unwrap()),
            "rotation spreads the strain over fresh fighters"
        );
    }

    #[test]
    fn leaders_raise_the_side_a_group_is_on_and_its_break_point() {
        let cfg = config();
        let lead = crate::battle::Lead {
            both: 0.0,
            attacking: 0.1,
            defending: 0.2,
            hold: 0.5,
        };
        for (kind, attack, defense) in [(GroupKind::Unit, 1.1, 1.0), (GroupKind::Army, 1.0, 1.2)] {
            // The muster builds an army; the attacking case is that army as a unit marching out.
            let mut plain = group_of(GroupKind::Army, 10.0, false);
            plain.kind = kind;
            let mut led = plain.clone();
            led.lead = lead;
            let of = |g: &BattleGroup| effective(g, &g.contingents[0], 0.0, &cfg, false);
            assert!(
                (of(&led).attack - of(&plain).attack * attack).abs() < 1e-5,
                "{kind:?}"
            );
            assert!(
                (of(&led).defense - of(&plain).defense * defense).abs() < 1e-5,
                "{kind:?}"
            );
            let share = break_share(&plain, &cfg);
            assert!(
                (break_share(&led, &cfg) - share * 1.5).abs() < 1e-6,
                "{kind:?}"
            );
            // A group with its own break point keeps it.
            led.break_point = Some(share);
            assert_eq!(break_share(&led, &cfg), share);
        }
    }

    #[test]
    fn tiredness_floors_and_overnight_rest_recovers_it() {
        let cfg = config();
        assert_eq!(
            fatigue_multiplier(1.0, cfg.tiredness_floor),
            cfg.tiredness_floor
        );
        assert_eq!(fatigue_multiplier(0.0, cfg.tiredness_floor), 1.0);
        let combat = expectation();
        let ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        let harmless = CombatStats {
            attack: 0.0,
            ..WOLF
        };
        let mut b = open(vec![
            group_of(GroupKind::Army, 6.0, false),
            pack_group(400.0, harmless),
        ]);
        for _ in 0..20 {
            fight_round(&mut b, &ctx);
        }
        let army = b.group(GroupKind::Army).unwrap();
        assert!(army.mean_tiredness() <= 1.0, "tiredness never passes 1");
        assert!(army.mean_tiredness() > 0.9, "a long fight tires everyone");
        let eff = effective(army, &army.contingents[0], 1.0, &cfg, false);
        assert!(
            (eff.landing - cfg.tiredness_floor).abs() < 1e-6,
            "an exhausted group still fights, at the floor"
        );
        let before = army.mean_tiredness();
        rest_overnight(&mut b, &cfg);
        let after = b.group(GroupKind::Army).unwrap().mean_tiredness();
        assert!(
            (before - after - cfg.recovery_overnight).abs() < 1e-4,
            "{before} -> {after}"
        );
        rest_overnight(&mut b, &cfg);
        assert_eq!(b.group(GroupKind::Army).unwrap().mean_tiredness(), 0.0);
    }

    #[test]
    fn wolves_tire_faster_than_people_at_equal_engagement() {
        let combat = expectation();
        let cfg = config();
        let wolf_rate = crate::fauna_config::FaunaConfig::builtin()
            .species_by_display("Grey Wolf Pack")
            .expect("the shipped wolf")
            .tire_rate;
        let person_rate = crate::creatures_config::CreaturesConfig::builtin().person_tire_rate();
        assert!(wolf_rate > person_rate);
        let mut ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        ctx.people_tire_rate = person_rate;
        ctx.pack_tire_rate = wolf_rate;
        // Everyone on both sides is engaged: eight people, two wolves, room for all.
        let mut b = open(vec![
            group_of(GroupKind::Army, 8.0, false),
            pack_group(2.0, WOLF),
        ]);
        fight_round(&mut b, &ctx);
        let people = b.group(GroupKind::Army).unwrap().mean_tiredness();
        let wolves = b.group(GroupKind::Pack).unwrap().mean_tiredness();
        assert!(
            wolves > people && people > 0.0,
            "wolves {wolves} against people {people}"
        );
    }

    #[test]
    fn a_regrouping_group_recovers_its_waiting_at_the_waiting_rate_and_its_engaged_at_the_regroup_rate(
    ) {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        let mut b = crowd(20.0);
        for block in &mut b.groups[0].contingents {
            for cohort in &mut block.cohorts {
                cohort.tiredness = 0.5;
            }
        }
        b.groups[0].order = GroupOrder::Regroup;
        fight_round(&mut b, &ctx);
        let cohorts = &b.group(GroupKind::Army).unwrap().contingents[0].cohorts;
        let at = |t: f32| cohorts.iter().any(|c| (c.tiredness - t).abs() < 1e-6);
        assert!(
            at(0.5 - cfg.recovery_waiting),
            "waiting at the waiting rate"
        );
        assert!(
            at(0.5 - cfg.recovery_regroup),
            "engaged at the regroup rate, and not tired"
        );
        assert!(cfg.recovery_regroup < cfg.recovery_waiting);
    }

    #[test]
    fn battle_teaches_the_people_and_never_the_beasts() {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        let mut b = crowd(8.0);
        fight_round(&mut b, &ctx);
        let first = b.group(GroupKind::Army).unwrap().skill;
        assert!(first > 0.0, "a round fought teaches");
        fight_round(&mut b, &ctx);
        let second = b.group(GroupKind::Army).unwrap().skill - first;
        assert!(second > 0.0 && second < first, "less each time");
        assert_eq!(b.group(GroupKind::Pack).unwrap().skill, 0.0);
    }

    #[test]
    fn a_skilled_army_beats_the_same_army_unskilled() {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        let run = |skill: f32| {
            let mut army = group_of(GroupKind::Army, 8.0, true);
            army.skill = skill;
            let mut b = open(vec![army, pack_group(40.0, WOLF)]);
            fight_round(&mut b, &ctx);
            (
                damage_taken(b.group(GroupKind::Army).unwrap()),
                damage_taken(b.group(GroupKind::Pack).unwrap()),
            )
        };
        let (raw_taken, raw_dealt) = run(0.0);
        let (skilled_taken, skilled_dealt) = run(cfg.skill_max);
        assert!(skilled_dealt > raw_dealt, "it lands more and harder");
        assert!(skilled_taken < raw_taken, "and is harder to hit");
    }

    /// Ten people, six of them a militia, against two wolves; the camp was caught unready.
    fn surprised_camp() -> Battle {
        let mut b = open(vec![
            group_of(GroupKind::Army, 10.0, false),
            group_of(GroupKind::Militia, 6.0, true),
            pack_group(20.0, WOLF),
        ]);
        b.surprise = Surprise {
            defence: true,
            attack: false,
        };
        b
    }

    #[test]
    fn a_surprised_camp_fights_round_one_with_part_of_its_force_and_its_militia_joins_in_round_two()
    {
        let combat = expectation();
        let cfg = config();
        let ctx = context(&combat, &cfg, SLOW_SPEED, 0.0);
        let mut b = surprised_camp();
        b.rounds_fought = SURPRISE_ROUND;
        let one = place(&b, &ctx);
        let army = one.group_total(0);
        assert!(
            army <= cfg.surprise_ready_share * 10.0 + 1e-6 && army > 0.0,
            "part of the army: {army}"
        );
        assert_eq!(one.group_total(1), 0.0, "the militia has not arrived");
        b.rounds_fought = SURPRISE_ROUND + 1;
        assert!(place(&b, &ctx).group_total(1) > 0.0, "round two: it fights");

        // The same camp not surprised lands more in round one.
        let mut ready = surprised_camp();
        ready.surprise = Surprise::default();
        let mut caught = surprised_camp();
        fight_round(&mut ready, &ctx);
        let report = fight_round(&mut caught, &ctx);
        assert!(
            damage_taken(caught.group(GroupKind::Pack).unwrap())
                < damage_taken(ready.group(GroupKind::Pack).unwrap()),
            "a surprised camp lands less"
        );
        assert!(
            report.strikes.iter().all(|s| s.group != GroupKind::Militia),
            "no militia blow in round one"
        );
        // Surprise is round one only: a later round is the ordinary fight.
        let mut later = surprised_camp();
        later.rounds_fought = 4;
        let mut plain = surprised_camp();
        plain.surprise = Surprise::default();
        plain.rounds_fought = 4;
        assert_eq!(place(&later, &ctx), place(&plain, &ctx));
    }

    /// The floor: no group breaks before it has lost `break_min_losses` people.
    #[test]
    fn no_group_breaks_before_it_has_lost_the_minimum_number_of_people() {
        let cfg = config();
        let floor = cfg.break_min_losses;
        let point = |count: f32, own: Option<f32>| {
            let mut g = group_of(GroupKind::Militia, count, true);
            g.break_point = own;
            break_point(&g, &cfg)
        };
        // Two people: one wound is 50% of the group, below the point, so it fights on.
        assert!(point(2.0, None) > 1.0 / 2.0);
        assert_eq!(point(2.0, None), 1.0, "both must be down");
        // Three to five: the share (0.35) asks for one or two; the floor makes it two.
        for count in [3.0_f32, 4.0, 5.0] {
            assert!(point(count, None) >= floor / count - 1e-6, "{count}");
            assert!(
                point(count, None) > 1.0 / count,
                "one loss never breaks {count}"
            );
        }
        // A big group keeps the share as it stands; a per-group override is floored too.
        assert_eq!(point(40.0, None), cfg.break_point_defence);
        assert_eq!(point(40.0, Some(0.01)), floor / 40.0);
        assert_eq!(point(1.0, Some(0.2)), 1.0, "capped at every body");
        let mut empty = group_of(GroupKind::Militia, 0.0, true);
        empty.start_count = 0.0;
        assert_eq!(break_point(&empty, &cfg), cfg.break_point_defence);
    }

    /// A surprised camp's militia is absent in round 1: it is struck by nothing and takes no loss,
    /// however the blows fall, and is struck in round 2. (An unsurprised camp's militia fights from
    /// round 1, which is the usual reason a militia loss shows in round 1: the pack had been seen.)
    #[test]
    fn a_surprised_camps_militia_takes_no_loss_in_round_one() {
        let combat = CombatTuning::default();
        let cfg = config();
        let ctx = context(&combat, &cfg, WOLF_SPEED, 0.0);
        for seed in 0..20_u64 {
            let mut b = surprised_camp();
            let ctx = RoundContext { seed, ..ctx };
            let report = fight_round(&mut b, &ctx);
            let militia = b.group(GroupKind::Militia).unwrap();
            assert_eq!(militia.killed + militia.wounded, 0.0, "seed {seed}");
            assert_eq!(report.losses[1].killed + report.losses[1].wounded, 0.0);
        }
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
