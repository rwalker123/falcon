//! **The front** - who goes in each round (`docs/plan_battles.md` -> "The front: who goes in first").
//! Pure: a [`Battle`] and its [`RoundContext`] in, a [`Placement`] out.
//!
//! The places at the front are what close combat can put on the enemy: `close_combat_max x
//! size_factor` per enemy body standing ([`crate::combat::close_combat_cap`], the one statement of
//! the ring `blows_reaching` also reads). They are filled from the side's whole pool of cohorts,
//! ranked by **one function with one setting changed** ([`FrontOrder`]):
//!
//! - **Strike hard** - the expected damage of one round against this enemy.
//! - **Wear them down** - that, times how many rounds the fighter lasts at the front against the
//!   enemy's expected incoming damage per front body.
//!
//! Skill, tiredness, the order's share of blows and round-1 surprise all enter the ranking through
//! [`effective`], the same function the round's `Force` is built from, so a fresh cohort outranks a
//! tired one with no rotation rule of its own. Fighters not placed **wait**: they are left out of the
//! clash, deal nothing and are not struck.

use crate::battle::round::RoundContext;
use crate::battle::{
    fatigue_multiplier, is_fighting_group, Battle, BattleGroup, Contingent, FrontOrder, GroupKind,
    GroupOrder, SURPRISE_ROUND,
};
use crate::combat::{
    close_combat_cap, expected_damage_per_blow, size_factor, CombatStats, NEUTRAL_LANDING,
};
use crate::combat_config::BattleConfig;

/// The least incoming damage per front body the survival estimate divides by, so a fighter nobody
/// can hurt lasts a very long (finite) time instead of forever.
const INCOMING_FLOOR: f32 = 1e-6;

/// **How many of each cohort is engaged this round**, indexed `[group][block][cohort]`.
#[derive(Debug, Clone, PartialEq)]
pub struct Placement {
    pub engaged: Vec<Vec<Vec<f32>>>,
}

impl Placement {
    fn shaped(battle: &Battle, fill: impl Fn(f32) -> f32) -> Self {
        Self {
            engaged: battle
                .groups
                .iter()
                .map(|g| {
                    g.contingents
                        .iter()
                        .map(|b| b.cohorts.iter().map(|c| fill(c.standing)).collect())
                        .collect()
                })
                .collect(),
        }
    }

    /// Everyone standing is engaged - a pursuit round and a hidden-people stray strike.
    pub fn everyone(battle: &Battle) -> Self {
        Self::shaped(battle, |standing| standing)
    }

    /// Nobody is engaged.
    fn nobody(battle: &Battle) -> Self {
        Self::shaped(battle, |_| 0.0)
    }

    /// Fighters of group `gi` engaged this round.
    pub fn group_total(&self, gi: usize) -> f32 {
        self.engaged[gi].iter().flatten().sum()
    }
}

/// **What a cohort fights at**: the block's attack and defence with skill and tiredness applied, and
/// the landing factor tiredness and surprise leave it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Effective {
    pub attack: f32,
    pub defense: f32,
    /// Multiplier on the chance to land (the order's own share is the group's, applied by the caller).
    pub landing: f32,
}

/// **The one place skill, leaders' help, tiredness and surprise are applied.** Skill multiplies attack
/// and defence by `(1 + skill)` and the leaders' by `(1 + both)`, with `attacking` added to the
/// attack of a group on the attacking side and `defending` to the defence of one that defends;
/// a tired cohort fights at
/// `m = max(floor, 1 - tiredness)` - its landing and its defence are both `x m`; a surprised side
/// lands at `battle.surprise_landing` (round 1 only, so the caller passes `surprised` only then).
pub fn effective(
    group: &BattleGroup,
    block: &Contingent,
    tiredness: f32,
    config: &BattleConfig,
    surprised: bool,
) -> Effective {
    let skill = 1.0 + group.skill;
    let lead = &group.lead;
    let (attacking, defending) = if group.defends() {
        (0.0, lead.defending)
    } else {
        (lead.attacking, 0.0)
    };
    let m = fatigue_multiplier(tiredness, config.tiredness_floor);
    Effective {
        attack: block.attack * skill * (1.0 + lead.both + attacking),
        defense: block.defense * skill * (1.0 + lead.both + defending) * m,
        landing: m * if surprised {
            config.surprise_landing
        } else {
            NEUTRAL_LANDING
        },
    }
}

/// The share of blows a group's order lets it land.
pub fn order_landing(group: &BattleGroup, config: &BattleConfig) -> f32 {
    match group.order {
        GroupOrder::Regroup => config.regroup_blow_share,
        GroupOrder::Hold | GroupOrder::Retreat => NEUTRAL_LANDING,
    }
}

/// **Whether a group takes part this round.** A fighting group, except a surprised camp's militia in
/// round 1: it arrives a round late.
pub fn is_present(battle: &Battle, group: &BattleGroup, round: u32) -> bool {
    is_fighting_group(group)
        && !(group.kind == GroupKind::Militia && battle.surprise.defence && round == SURPRISE_ROUND)
}

/// Whether the side `defends` names fights surprised this round.
pub fn side_surprised(battle: &Battle, defends: bool, round: u32) -> bool {
    round == SURPRISE_ROUND && battle.surprise.of_side(defends)
}

/// One cohort in the pool of a side.
struct Candidate {
    group: usize,
    block: usize,
    cohort: usize,
    standing: f32,
    attack: f32,
    defense: f32,
    /// The whole chance-to-land multiplier: order x tiredness x surprise.
    landing: f32,
    order: FrontOrder,
}

/// The enemy as a ranking target: standing-weighted means over its cohorts.
struct Enemy {
    standing: f32,
    attack: f32,
    defense: f32,
    landing: f32,
}

fn candidates(
    battle: &Battle,
    ctx: &RoundContext,
    defends: bool,
    round: u32,
) -> (Vec<Candidate>, Option<GroupKind>) {
    let surprised = side_surprised(battle, defends, round);
    let mut out = Vec::new();
    let mut kind = None;
    for (gi, group) in battle.groups.iter().enumerate() {
        if group.defends() != defends || !is_present(battle, group, round) {
            continue;
        }
        kind.get_or_insert(group.kind);
        let order = order_landing(group, ctx.battle);
        for (bi, block) in group.contingents.iter().enumerate() {
            for (ki, cohort) in block.cohorts.iter().enumerate() {
                if cohort.standing <= 0.0 {
                    continue;
                }
                let eff = effective(group, block, cohort.tiredness, ctx.battle, surprised);
                out.push(Candidate {
                    group: gi,
                    block: bi,
                    cohort: ki,
                    standing: cohort.standing,
                    attack: eff.attack,
                    defense: eff.defense,
                    landing: eff.landing * order,
                    order: group.front,
                });
            }
        }
    }
    (out, kind)
}

fn enemy_of(pool: &[Candidate]) -> Enemy {
    let standing: f32 = pool.iter().map(|c| c.standing).sum();
    let mean = |f: &dyn Fn(&Candidate) -> f32| -> f32 {
        if standing <= 0.0 {
            0.0
        } else {
            pool.iter().map(|c| f(c) * c.standing).sum::<f32>() / standing
        }
    };
    Enemy {
        standing,
        attack: mean(&|c| c.attack),
        defense: mean(&|c| c.defense),
        landing: mean(&|c| c.landing),
    }
}

/// The places a side has at the front against `enemy_standing` bodies of `enemy_body`: whole
/// fighters, the fraction of a place being no place at all.
fn places(ctx: &RoundContext, enemy_standing: f32, enemy_body: &CombatStats) -> f32 {
    (enemy_standing.ceil()
        * close_combat_cap(
            ctx.combat.close_combat_max,
            size_factor(enemy_body, ctx.combat),
        ))
    .floor()
}

/// **Place both sides' fighters for this round.** Called with `battle.rounds_fought` already
/// counting the round being fought.
pub fn place(battle: &Battle, ctx: &RoundContext) -> Placement {
    let round = battle.rounds_fought;
    let mut placement = Placement::nobody(battle);
    let (mine_def, def_kind) = candidates(battle, ctx, true, round);
    let (mine_atk, atk_kind) = candidates(battle, ctx, false, round);
    for (defends, pool, kind, enemy_pool, enemy_kind) in [
        (true, &mine_def, def_kind, &mine_atk, atk_kind),
        (false, &mine_atk, atk_kind, &mine_def, def_kind),
    ] {
        let (Some(kind), Some(enemy_kind)) = (kind, enemy_kind) else {
            continue;
        };
        let body = ctx.bodies.of(kind);
        let enemy_body = ctx.bodies.of(enemy_kind);
        let enemy = enemy_of(enemy_pool);
        let pool_standing: f32 = pool.iter().map(|c| c.standing).sum();
        let mut capacity = places(ctx, enemy.standing, &enemy_body);
        if side_surprised(battle, defends, round) {
            capacity = capacity.min((ctx.battle.surprise_ready_share * pool_standing).floor());
        }
        let enemy_capacity = places(ctx, pool_standing, &body);
        let enemy_front = enemy.standing.min(enemy_capacity);
        let my_front = pool_standing.min(capacity).max(1.0);
        let enemy_profile = CombatStats {
            attack: enemy.attack,
            defense: enemy.defense,
            ..enemy_body
        };
        let mut ranked: Vec<(f32, &Candidate)> = pool
            .iter()
            .map(|c| {
                let me = CombatStats {
                    attack: c.attack,
                    defense: c.defense,
                    ..body
                };
                let strike = expected_damage_per_blow(&me, c.landing, &enemy_profile, ctx.combat);
                let score = match c.order {
                    FrontOrder::StrikeHard => strike,
                    FrontOrder::WearThemDown => {
                        let incoming = enemy_front
                            * expected_damage_per_blow(
                                &enemy_profile,
                                enemy.landing,
                                &me,
                                ctx.combat,
                            )
                            / my_front;
                        body.durability / incoming.max(INCOMING_FLOOR) * strike
                    }
                };
                (score, c)
            })
            .collect();
        ranked.sort_by(|(a, ca), (b, cb)| {
            b.total_cmp(a)
                .then_with(|| (ca.group, ca.block, ca.cohort).cmp(&(cb.group, cb.block, cb.cohort)))
        });
        let mut left = capacity;
        for (_, c) in ranked {
            if left <= 0.0 {
                break;
            }
            // Whole fighters only: a cohort is never split at a fraction.
            let take = c.standing.floor().min(left);
            placement.engaged[c.group][c.block][c.cohort] = take;
            left -= take;
        }
    }
    placement
}
