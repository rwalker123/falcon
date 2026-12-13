//! **Wounded people** (`docs/plan_battles.md` -> "Scouts and wounds";
//! `.claude/rules/core_sim/battles.md` -> "Wounds").
//!
//! One rule for everyone who is hurt, in a battle or on a hunt. A wounded person is out of work and
//! out of fighting for `war.wound_heal_turns` turns, still eats (they stay in the cohort's working
//! bracket, so the meal, the births and the head count are untouched), then heals. Of those who
//! heal, `war.wound_disability_share` are **unfit to fight** for good (they work, but are never a
//! warrior or militia), and of the unfit `war.wound_invalid_share` are **unable to work** too (they
//! are dependents like elders).
//!
//! The state is a [`WoundLedger`] on the cohort: the wounded in buckets by turns left (a bucket also
//! records how many of its people were warriors, which a unit's bar and the Warrior row read), and
//! two fractional accumulators so whole people move only on a whole-unit crossing, never by rounding
//! a share each turn.
//!
//! The pools every reader asks, each through ONE function on [`PopulationCohort`]:
//! [`PopulationCohort::work_pool`] (staffing and labor), [`PopulationCohort::fight_pool`] and
//! [`PopulationCohort::fighting_warriors`] (the warrior count, the militia call, a unit's strength).

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::combat_config::CombatConfigHandle;
use crate::components::{LaborAllocation, LaborTarget, PopulationCohort};
use crate::scalar::{scalar_from_f32, scalar_zero, Scalar};

/// Whole people in a fixed-point head count (floored, never negative).
pub fn whole_people(count: Scalar) -> u32 {
    (count.raw().max(0) / Scalar::SCALE) as u32
}

/// **The clock a fresh wound starts on**: `war.wound_heal_turns` turns out of work, counted from
/// the next turn (the heal pass runs at the head of the stage, so the wound of this turn needs one
/// pass more than the turns it is out).
pub fn wound_clock(heal_turns: u32) -> u32 {
    heal_turns + 1
}

/// People who share one healing clock.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WoundBucket {
    /// Heal passes left before these people heal (they heal on the pass that takes it to 0).
    pub turns_left: u32,
    /// How many people are in the bucket.
    pub people: Scalar,
    /// How many of them were warriors (a subset of `people`).
    pub warriors: Scalar,
}

/// **A cohort's wounds, and what they left behind.**
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct WoundLedger {
    /// The wounded, one bucket per distinct turns-left, soonest first.
    pub buckets: Vec<WoundBucket>,
    /// Fractional people on the way to becoming unfit to fight (whole people cross out of it).
    pub unfit_accrual: Scalar,
    /// People who can never fight (warrior or militia) again. Includes `unable_to_work`.
    pub unfit_to_fight: u32,
    /// Fractional people on the way to becoming unable to work.
    pub invalid_accrual: Scalar,
    /// People who can never work again: dependents like elders. A subset of `unfit_to_fight`.
    pub unable_to_work: u32,
}

/// What one heal pass did.
#[derive(Debug, Default, Clone, Copy, PartialEq)]
pub struct HealOutcome {
    /// People who healed this pass.
    pub healed: Scalar,
    /// Whole people who became unfit to fight.
    pub new_unfit: u32,
    /// Whole people who became unable to work.
    pub new_unable: u32,
}

impl WoundLedger {
    /// Everyone still wounded.
    pub fn wounded(&self) -> Scalar {
        self.buckets
            .iter()
            .fold(scalar_zero(), |sum, bucket| sum + bucket.people)
    }

    /// The wounded who were warriors.
    pub fn wounded_warriors(&self) -> Scalar {
        self.buckets
            .iter()
            .fold(scalar_zero(), |sum, bucket| sum + bucket.warriors)
    }

    /// Wound `people` (of whom `warriors` were warriors) for `turns` heal passes.
    pub fn add(&mut self, people: Scalar, warriors: Scalar, turns: u32) {
        if people <= scalar_zero() {
            return;
        }
        let warriors = warriors.clamp(scalar_zero(), people);
        match self.buckets.iter_mut().find(|b| b.turns_left == turns) {
            Some(bucket) => {
                bucket.people += people;
                bucket.warriors += warriors;
            }
            None => {
                self.buckets.push(WoundBucket {
                    turns_left: turns,
                    people,
                    warriors,
                });
                self.buckets.sort_by_key(|bucket| bucket.turns_left);
            }
        }
    }

    /// Take every bucket one pass nearer healing; the ones that reach 0 heal. The healed feed the
    /// two accumulators, and whole people cross into `unfit_to_fight` / `unable_to_work`.
    pub fn heal(&mut self, disability_share: f32, invalid_share: f32) -> HealOutcome {
        let mut healed = scalar_zero();
        for bucket in &mut self.buckets {
            bucket.turns_left = bucket.turns_left.saturating_sub(1);
            if bucket.turns_left == 0 {
                healed += bucket.people;
            }
        }
        self.buckets.retain(|bucket| bucket.turns_left > 0);
        self.unfit_accrual += healed * scalar_from_f32(disability_share);
        let unfit = whole_people(self.unfit_accrual);
        self.unfit_accrual -= Scalar::from_u32(unfit);
        self.unfit_to_fight += unfit;
        self.invalid_accrual += Scalar::from_u32(unfit) * scalar_from_f32(invalid_share);
        let unable = whole_people(self.invalid_accrual);
        self.invalid_accrual -= Scalar::from_u32(unable);
        self.unable_to_work += unable;
        HealOutcome {
            healed,
            new_unfit: unfit,
            new_unable: unable,
        }
    }

    /// Keep the ledger inside a head count: the wounded scale down together when they outnumber
    /// the working bracket, and the permanent ones cannot exceed it.
    pub fn clamp_to(&mut self, working: Scalar) {
        let wounded = self.wounded();
        if wounded > working {
            let keep = working.max(scalar_zero()).raw() as f64 / wounded.raw() as f64;
            for bucket in &mut self.buckets {
                bucket.people = Scalar::from_raw((bucket.people.raw() as f64 * keep) as i64);
                bucket.warriors = Scalar::from_raw((bucket.warriors.raw() as f64 * keep) as i64);
            }
            self.buckets.retain(|bucket| bucket.people > scalar_zero());
        }
        let whole = whole_people(working);
        self.unfit_to_fight = self.unfit_to_fight.min(whole);
        self.unable_to_work = self.unable_to_work.min(self.unfit_to_fight);
    }

    /// Fold another ledger in (a party folding home): wounds keep their clocks.
    pub fn absorb(&mut self, other: &WoundLedger) {
        for bucket in &other.buckets {
            self.add(bucket.people, bucket.warriors, bucket.turns_left);
        }
        self.unfit_accrual += other.unfit_accrual;
        self.unfit_to_fight += other.unfit_to_fight;
        self.invalid_accrual += other.invalid_accrual;
        self.unable_to_work += other.unable_to_work;
    }

    /// Nobody wounded, nobody permanently hurt, nothing accrued.
    pub fn is_clear(&self) -> bool {
        self.buckets.is_empty()
            && self.unfit_to_fight == 0
            && self.unable_to_work == 0
            && self.unfit_accrual == scalar_zero()
            && self.invalid_accrual == scalar_zero()
    }
}

impl PopulationCohort {
    /// **Everyone still wounded.**
    pub fn wounded(&self) -> Scalar {
        self.wounds.wounded()
    }

    /// **Hands staffing and labor may place**: the working bracket less those who can never work and
    /// less the wounded (a wounded warrior keeps his place on the Warrior row, where he does not
    /// fight, so only the wounded who were not warriors leave the pool).
    pub fn work_pool(&self) -> u32 {
        let off = Scalar::from_u32(self.wounds.unable_to_work)
            + (self.wounds.wounded() - self.wounds.wounded_warriors());
        whole_people(self.working - off)
    }

    /// **People who can fight**: the working bracket less the wounded and the unfit.
    pub fn fight_pool_scalar(&self) -> Scalar {
        (self.working - self.wounds.wounded() - Scalar::from_u32(self.wounds.unfit_to_fight))
            .max(scalar_zero())
    }

    /// Whole people who can fight (see [`Self::fight_pool_scalar`]).
    pub fn fight_pool(&self) -> u32 {
        whole_people(self.fight_pool_scalar())
    }

    /// **The Warrior row's fighting strength**: the row less its wounded, within the fight pool.
    pub fn fighting_warriors(&self, row: u32) -> f32 {
        let standing = (row as f32 - self.wounds.wounded_warriors().to_f32()).max(0.0);
        standing.min(self.fight_pool_scalar().to_f32())
    }

    /// **The most the Warrior row may hold**: the fit, plus the wounded warriors it keeps.
    pub fn warrior_row_cap(&self) -> u32 {
        self.fight_pool() + whole_people(self.wounds.wounded_warriors())
    }

    /// Wound `people` for `turns` passes (`warriors` of them were warriors), at most the workers
    /// there are left to wound. Returns the number actually wounded.
    pub fn apply_wounded(&mut self, people: Scalar, warriors: Scalar, turns: u32) -> Scalar {
        let room =
            (self.working - self.wounds.wounded() - Scalar::from_u32(self.wounds.unable_to_work))
                .max(scalar_zero());
        let taken = people.min(room).max(scalar_zero());
        if taken <= scalar_zero() {
            return scalar_zero();
        }
        let warriors = Scalar::from_raw(
            (warriors.raw() as f64 * taken.raw() as f64 / people.raw() as f64) as i64,
        );
        self.wounds.add(taken, warriors, turns);
        taken
    }
}

/// **Heal the wounded** (Population stage, before the meal). Each cohort's wounds take one pass; the
/// healed pay the disability and invalid shares, and the Warrior row is trimmed to the people who
/// can fight (the unfit leave their unit).
pub fn heal_wounded(
    combat: Res<CombatConfigHandle>,
    mut cohorts: Query<(&mut PopulationCohort, Option<&mut LaborAllocation>)>,
) {
    let war = &combat.get().war;
    for (mut cohort, allocation) in &mut cohorts {
        if cohort.wounds.is_clear() {
            continue;
        }
        let working = cohort.working;
        cohort.wounds.clamp_to(working);
        cohort
            .wounds
            .heal(war.wound_disability_share, war.wound_invalid_share);
        let cap = cohort.warrior_row_cap();
        if let Some(mut allocation) = allocation {
            if allocation.workers_on(&LaborTarget::Warrior) > cap {
                let available = cohort.work_pool();
                allocation.set_assignment(LaborTarget::Warrior, cap, available, None);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_wounded_heal_on_the_pass_that_takes_their_clock_to_zero() {
        let mut ledger = WoundLedger::default();
        ledger.add(Scalar::from_u32(4), scalar_zero(), 3);
        assert_eq!(ledger.heal(0.0, 0.0).healed, scalar_zero());
        assert_eq!(ledger.heal(0.0, 0.0).healed, scalar_zero());
        assert_eq!(ledger.wounded(), Scalar::from_u32(4));
        assert_eq!(ledger.heal(0.0, 0.0).healed, Scalar::from_u32(4));
        assert_eq!(ledger.wounded(), scalar_zero());
    }

    #[test]
    fn shares_cross_only_on_whole_people() {
        let mut ledger = WoundLedger::default();
        let (mut unfit, mut unable) = (0, 0);
        for _ in 0..10 {
            ledger.add(Scalar::from_u32(1), scalar_zero(), 1);
            let out = ledger.heal(0.2, 0.25);
            unfit += out.new_unfit;
            unable += out.new_unable;
        }
        assert_eq!(
            unfit, 2,
            "ten healed at 0.2 is two unfit, one whole at a time"
        );
        assert_eq!(unable, 0, "two unfit at 0.25 is half a person");
        for _ in 0..10 {
            ledger.add(Scalar::from_u32(1), scalar_zero(), 1);
            ledger.heal(0.2, 0.25);
        }
        assert_eq!(ledger.unfit_to_fight, 4);
        assert_eq!(ledger.unable_to_work, 1);
    }

    #[test]
    fn a_partial_wound_keeps_the_warrior_share() {
        let mut ledger = WoundLedger::default();
        ledger.add(Scalar::from_u32(4), Scalar::from_u32(2), 2);
        ledger.add(Scalar::from_u32(2), Scalar::from_u32(9), 2);
        assert_eq!(ledger.wounded(), Scalar::from_u32(6));
        assert_eq!(ledger.wounded_warriors(), Scalar::from_u32(4));
    }

    #[test]
    fn a_ledger_cannot_outnumber_the_people() {
        let mut ledger = WoundLedger::default();
        ledger.add(Scalar::from_u32(10), Scalar::from_u32(5), 2);
        ledger.unfit_to_fight = 9;
        ledger.unable_to_work = 8;
        ledger.clamp_to(Scalar::from_u32(5));
        assert_eq!(ledger.wounded(), Scalar::from_u32(5));
        assert_eq!(ledger.unfit_to_fight, 5);
        assert_eq!(ledger.unable_to_work, 5);
    }
}
