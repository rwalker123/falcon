//! **`Craft`** — the seat's bench runs itself (`bench_auto`, `bench_auto_skip`). Every own
//! resident band is judged each turn:
//!
//! - **Auto-craft runs only on a reserve.** It is on while the band holds its reserve (the
//!   steady-book projection survives and lasts the plan's `runway_turns`:
//!   [`reserve_reading`], the reading *make room for the build* uses) and off otherwise — its hands
//!   are for the larder. With no food goals in the plan the test is the old one, not
//!   [`short_of_food`]. A toggle is sent only when it changes the bench's own published state.
//! - **A stuck order is skipped.** An auto order at the head of the queue, with every order on the
//!   bench short of an input (the engine refuses a skip while any order is workable), that has
//!   waited `tuning.craft_skip_after_turns` consecutive turns is skipped so auto-craft moves on to
//!   the next suggestion.
//!
//! **A duty, not a bid**: like `Dealings`, always on, every proposal `standing` with an empty
//! `Cost` (a bench verb spends no worker and claims no row, band or move). Intents are
//! `craft:auto:<band>` and `craft:skip:<band>`.
//!
//! **The waiting streak is keyed by tick**: a turn extends a band's streak only when the previous
//! turn it was seen waiting is the one before, so a rewind (a tick at or behind the last seen)
//! can never be mistaken for a continuation.

use std::collections::BTreeMap;

use sim_runtime::{BenchOrderState, CommandPayload, PopulationCohortState};

use super::food::{reserve_reading, short_of_food};
use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_CRAFT};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::profile::FoodFloors;
use crate::specialists::food::ledger::Reassignment;
use crate::view::{SeatMemory, SeatView};

/// The intent classes (`craft:auto:<band>`, `craft:skip:<band>`).
pub const INTENT_AUTO: &str = "auto";
pub const INTENT_SKIP: &str = "skip";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;
/// `BenchOrderState::blocked_severity` of an order short of an input (the CraftOffer vocabulary).
const SEVERITY_SHORT: &str = "danger";

/// A band's run of turns its head auto order has waited short of materials.
#[derive(Debug, Clone, Copy)]
struct Waiting {
    /// The last tick the band was seen waiting.
    last_tick: u64,
    /// Consecutive turns, counting that one.
    turns: u32,
}

pub struct Craft {
    faction: u32,
    /// The profile's food levers: `runway_floor_turns` (the short-of-food test, used when the plan
    /// carries no food goals) and `projection_horizon_turns` (the reserve's projection).
    floors: FoodFloors,
    /// `tuning.craft_skip_after_turns`.
    skip_after_turns: u32,
    waiting: BTreeMap<u64, Waiting>,
}

impl Craft {
    pub fn new(faction: u32, floors: FoodFloors, skip_after_turns: u32) -> Self {
        Self {
            faction,
            floors,
            skip_after_turns,
            waiting: BTreeMap::new(),
        }
    }

    /// **Would the engine take a skip?** `auto_craft_skip` refuses while ANY order on the bench is
    /// workable (`BenchIsWorking`) and when the head is not auto (`HeadNotAuto`). The frame's
    /// reading of "workable" is the order's `blocked_severity`: an order short of an input with
    /// nothing in flight is `danger` and not workable, while a workable order reads `neutral`
    /// ("No spare hands this turn", crewless) or nothing (crewed). So the bench is stuck only
    /// when **every** order is `danger` and the head is auto. A crewless workable order beside a
    /// short head is working as far as the engine is concerned: skipping it was refused.
    /// The frame is last turn's resolution; the engine judges the order against the stores as the
    /// command lands, so a turn's difference can still refuse a skip the frame allowed.
    fn head_is_stuck(band: &PopulationCohortState) -> bool {
        let orders = &band.bench.orders;
        let not_workable = |order: &BenchOrderState| order.blocked_severity == SEVERITY_SHORT;
        orders.first().is_some_and(|head| head.auto) && orders.iter().all(not_workable)
    }

    /// Extend or restart the band's streak for `tick`; the turns waited including this one.
    fn note_waiting(&mut self, band: u64, tick: u64) -> u32 {
        let turns = match self.waiting.get(&band) {
            Some(seen) if seen.last_tick + 1 == tick => seen.turns + 1,
            Some(seen) if seen.last_tick == tick => seen.turns,
            _ => 1,
        };
        self.waiting.insert(
            band,
            Waiting {
                last_tick: tick,
                turns,
            },
        );
        turns
    }

    /// **Should the band's bench run itself?** Only while the band holds its reserve
    /// ([`reserve_reading`]: the steady-book projection survives and lasts the plan's
    /// `runway_turns`), the reading *make room for the build* uses; with no food goals in the plan,
    /// while it is not short of food. The reason names the reading.
    fn auto_wanted(&self, plan: &Plan, band: &PopulationCohortState) -> (bool, String) {
        match plan.food_goals() {
            Some(goals) => {
                let (holds, runway) = reserve_reading(
                    band,
                    &goals,
                    &Reassignment::NONE,
                    self.floors.projection_horizon_turns,
                );
                let verdict = if holds { "holds" } else { "does not hold" };
                (
                    holds,
                    format!(
                        "the band {verdict} its reserve (steady book ends with {runway:.1} turns of food, wanted {:.1})",
                        goals.runway_turns
                    ),
                )
            }
            None => {
                let short = short_of_food(band, self.floors.runway_floor_turns);
                (
                    !short,
                    format!(
                        "{:.1} turns of food against the floor of {:.1}",
                        band.turns_of_food, self.floors.runway_floor_turns
                    ),
                )
            }
        }
    }

    fn proposal(
        &self,
        class: &'static str,
        band: &PopulationCohortState,
        command: CommandPayload,
        reason: String,
    ) -> Proposal {
        Proposal {
            commands: vec![command],
            intent: intent_key(SPECIALIST_CRAFT, class, band.band_id),
            score: DUTY_SCORE,
            cost: Cost::default(),
            reason,
            memo: None,
            standing: true,
        }
    }
}

impl Specialist for Craft {
    fn id(&self) -> SpecialistId {
        SPECIALIST_CRAFT
    }

    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let tick = view.tick();
        let mut proposals = Vec::new();
        for band in view.own_bands(self.faction) {
            let (wanted, why) = self.auto_wanted(plan, band);
            let auto = band.bench.auto;
            if auto != wanted {
                proposals.push(self.proposal(
                    INTENT_AUTO,
                    band,
                    CommandPayload::BenchAuto {
                        faction_id: self.faction,
                        band_id: band.band_id,
                        enabled: wanted,
                    },
                    format!(
                        "bench auto-craft {}: {why}",
                        if wanted { "on" } else { "off" }
                    ),
                ));
            }
            if !(auto && wanted && Self::head_is_stuck(band)) {
                self.waiting.remove(&band.band_id);
                continue;
            }
            let turns = self.note_waiting(band.band_id, tick);
            if turns >= self.skip_after_turns {
                let why = band.bench.orders[0].blocked_reason.clone();
                self.waiting.remove(&band.band_id);
                proposals.push(self.proposal(
                    INTENT_SKIP,
                    band,
                    CommandPayload::BenchAutoSkip {
                        faction_id: self.faction,
                        band_id: band.band_id,
                    },
                    format!("bench auto order waited {turns} turns ({why}): skip"),
                ));
            }
        }
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::{FoodGoals, Goals, GroundRung};
    use crate::profile::AiProfiles;
    use crate::specialists::SPECIALIST_FOOD;
    use sim_runtime::{
        BenchState, CohortStoreState, WorldSnapshot, FIXED_POINT_SCALE, FOOD_CARGO_KEY,
    };

    const FACTION: u32 = 2;
    const BAND: u64 = 9001;
    const FLOOR: f32 = 4.0;
    /// The reserve the plan asks the band to hold, in turns.
    const RESERVE: f32 = 10.0;
    const NEED: f32 = 1.0;
    const SKIP_AFTER: u32 = 3;
    const FED: f32 = 12.0;
    const SHORT: f32 = 2.0;

    fn order(auto: bool, blocked: &str, severity: &str) -> BenchOrderState {
        BenchOrderState {
            auto,
            blocked_reason: blocked.to_owned(),
            blocked_severity: severity.to_owned(),
            ..Default::default()
        }
    }

    fn view_at(
        tick: u64,
        turns_of_food: f32,
        auto: bool,
        orders: Vec<BenchOrderState>,
    ) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = tick;
        snapshot.populations = vec![PopulationCohortState {
            band_id: BAND,
            faction: FACTION,
            turns_of_food,
            bench: BenchState {
                auto,
                orders,
                ..Default::default()
            },
            ..Default::default()
        }];
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn run(craft: &mut Craft, view: &SeatView) -> Vec<Proposal> {
        craft
            .propose(
                view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals
    }

    fn stuck() -> Vec<BenchOrderState> {
        vec![order(true, "Short 0.4 bone", SEVERITY_SHORT)]
    }

    fn floors() -> FoodFloors {
        FoodFloors {
            runway_floor_turns: FLOOR,
            ..AiProfiles::builtin().profile("forager").unwrap().food
        }
    }

    fn craft() -> Craft {
        Craft::new(FACTION, floors(), SKIP_AFTER)
    }

    /// A plan whose food goals want `RESERVE` turns in hand.
    fn goals_plan() -> Plan {
        let mut plan = Plan::pass_through(0);
        plan.goals.insert(
            SPECIALIST_FOOD,
            Goals::Food(FoodGoals {
                net_income_per_turn: 1.0,
                runway_turns: RESERVE,
                ground_rung: GroundRung::Tended,
            }),
        );
        plan
    }

    /// A band with `stock` food, eating `NEED`, earning nothing steady: its book lasts
    /// `stock - horizon` turns past the projection.
    fn view_with_stock(tick: u64, stock: f32, auto: bool) -> SeatView {
        let mut view = view_at(tick, stock / NEED, auto, vec![]);
        let band = &mut view.snapshot.populations[0];
        band.food_need = NEED;
        band.stores = vec![CohortStoreState {
            item: FOOD_CARGO_KEY.to_owned(),
            quantity: (stock * FIXED_POINT_SCALE as f32) as i64,
        }];
        view
    }

    fn run_plan(craft: &mut Craft, view: &SeatView, plan: &Plan) -> Vec<Proposal> {
        craft
            .propose(view, plan, &SeatMemory::default(), &GroundReadings::new())
            .proposals
    }

    /// **Auto-craft is on only while the band holds its reserve** — not merely while it is above
    /// the runway floor: 45 turns of food clears the floor of 4 but the steady book, projected
    /// over the horizon, ends under the reserve of 10.
    #[test]
    fn with_food_goals_auto_is_on_only_while_the_reserve_is_held() {
        let horizon = floors().projection_horizon_turns as f32;
        let held = horizon + RESERVE + 20.0;
        let thin = horizon + RESERVE - 5.0;
        assert!(thin / NEED > FLOOR, "fed by the old reading");
        let plan = goals_plan();
        let mut craft = craft();
        let on = run_plan(&mut craft, &view_with_stock(1, held, false), &plan);
        assert!(matches!(
            on[0].commands[0],
            CommandPayload::BenchAuto { enabled: true, .. }
        ));
        assert!(
            on[0].reason.contains("holds its reserve"),
            "{}",
            on[0].reason
        );
        assert!(run_plan(&mut craft, &view_with_stock(2, held, true), &plan).is_empty());
        let off = run_plan(&mut craft, &view_with_stock(3, thin, true), &plan);
        assert!(matches!(
            off[0].commands[0],
            CommandPayload::BenchAuto { enabled: false, .. }
        ));
        assert!(
            off[0].reason.contains("does not hold its reserve"),
            "{}",
            off[0].reason
        );
        assert!(run_plan(&mut craft, &view_with_stock(4, thin, false), &plan).is_empty());
    }

    #[test]
    fn a_fed_band_turns_auto_on_and_a_short_one_turns_it_off() {
        let mut craft = craft();
        let on = run(&mut craft, &view_at(1, FED, false, vec![]));
        assert_eq!(on.len(), 1);
        assert_eq!(on[0].intent, "craft:auto:9001");
        assert!(on[0].standing);
        assert!(matches!(
            on[0].commands[0],
            CommandPayload::BenchAuto { enabled: true, .. }
        ));
        let off = run(&mut craft, &view_at(2, SHORT, true, vec![]));
        assert!(matches!(
            off[0].commands[0],
            CommandPayload::BenchAuto { enabled: false, .. }
        ));
    }

    #[test]
    fn a_toggle_matching_the_benchs_state_is_never_sent() {
        let mut craft = craft();
        assert!(run(&mut craft, &view_at(1, FED, true, vec![])).is_empty());
        assert!(run(&mut craft, &view_at(2, SHORT, false, vec![])).is_empty());
    }

    #[test]
    fn a_head_order_waiting_short_of_materials_is_skipped_after_the_lever() {
        let mut craft = craft();
        for tick in 1..SKIP_AFTER as u64 {
            assert!(run(&mut craft, &view_at(tick, FED, true, stuck())).is_empty());
        }
        let skip = run(&mut craft, &view_at(SKIP_AFTER as u64, FED, true, stuck()));
        assert_eq!(skip.len(), 1);
        assert_eq!(skip[0].intent, "craft:skip:9001");
        assert!(matches!(
            skip[0].commands[0],
            CommandPayload::BenchAutoSkip { band_id: BAND, .. }
        ));
        // The streak starts over after a skip.
        assert!(run(
            &mut craft,
            &view_at(SKIP_AFTER as u64 + 1, FED, true, stuck())
        )
        .is_empty());
    }

    /// **The engine refuses a skip while any order is workable**, a crewless one included: the
    /// frame reads it `neutral`, never `danger`.
    #[test]
    fn a_workable_order_anywhere_on_the_bench_holds_the_skip() {
        let mut craft = craft();
        let mut orders = stuck();
        orders.push(order(false, "No spare hands this turn", "neutral"));
        for tick in 1..=SKIP_AFTER as u64 + 2 {
            assert!(run(&mut craft, &view_at(tick, FED, true, orders.clone())).is_empty());
        }
        // A crewed (unblocked) order too.
        let mut orders = stuck();
        orders.push(order(false, "", ""));
        for tick in 10..=SKIP_AFTER as u64 + 12 {
            assert!(run(&mut craft, &view_at(tick, FED, true, orders.clone())).is_empty());
        }
        // Every order short of an input: the engine takes the skip.
        let mut all_short = stuck();
        all_short.push(order(false, "Short 1 fibre", SEVERITY_SHORT));
        for tick in 20..20 + SKIP_AFTER as u64 - 1 {
            assert!(run(&mut craft, &view_at(tick, FED, true, all_short.clone())).is_empty());
        }
        let skip = run(
            &mut craft,
            &view_at(20 + SKIP_AFTER as u64 - 1, FED, true, all_short),
        );
        assert_eq!(skip.len(), 1);
    }

    #[test]
    fn a_broken_streak_a_rewind_or_a_player_order_never_skips() {
        let mut craft = craft();
        run(&mut craft, &view_at(1, FED, true, stuck()));
        run(&mut craft, &view_at(2, FED, true, stuck()));
        // The order moved for a turn: the streak is forgotten.
        run(&mut craft, &view_at(3, FED, true, vec![]));
        assert!(run(&mut craft, &view_at(4, FED, true, stuck())).is_empty());
        // A rewind to an earlier tick restarts it too.
        let mut craft = self::craft();
        run(&mut craft, &view_at(5, FED, true, stuck()));
        run(&mut craft, &view_at(6, FED, true, stuck()));
        assert!(run(&mut craft, &view_at(2, FED, true, stuck())).is_empty());
        // A player's order at the head is never skipped.
        let mut craft = self::craft();
        let player = vec![order(false, "Short 1 bone", SEVERITY_SHORT)];
        for tick in 1..=SKIP_AFTER as u64 + 1 {
            assert!(run(&mut craft, &view_at(tick, FED, true, player.clone())).is_empty());
        }
    }
}
