//! **LOGISTICS, SLICE L1** (#1075, `docs/plan_logistics.md` §3.1, §3.2, §3.4, §3.5, §9): holders, asks
//! and gives. The pure half: what a band holds of each good, what it will run short of, what it can
//! spare, and who is served first. The pass that moves goods on these figures is
//! [`crate::logistics_pass`]; the player's verbs are in [`crate::logistics_commands`].
//!
//! # What replaced the pooling
//!
//! Bands used to equalise every commodity toward a per-capita share for free, every turn. Now goods
//! move only because someone decided to: the player queued a move, a **chief band** asked for what
//! it runs short of and another chief band gave it, or a chief's ask the player answered. A band
//! **without a leader** never asks and never gives on its own; the player moves its goods.
//!
//! # The forecast
//!
//! `forecast = stock + net x look`, `short = ceil(use x safety - forecast)` (a kit: `ceil(hands -
//! forecast)`). The raw forecast may go negative — that is how a band at 6 food falling 3.2 a turn
//! reads 22 short at look 5 and safety 2 — and is floored at zero only for display.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::{
    components::{BandId, FODDER, FOOD},
    logistics_config::LogisticsConfig,
    orders::FactionId,
};

/// **A summed `f32` may sit this far above a whole number and still be that number** — the
/// `ceil(12.0000001)` that would ask for a unit nobody is short of. A thousandth of a unit, far
/// below any quantity a band holds or moves.
const WHOLE_UNIT_TOLERANCE: f32 = 1e-3;

/// **A flow this small is no flow**: a net rate at or above this is treated as not falling, so float
/// dust never reads as a runout.
const NO_FLOW: f32 = 1e-6;

/// What a good with no run-out publishes on the wire (`StoreRowState.runout`).
pub const NO_RUNOUT: f32 = -1.0;

/// What an ask with no snooze publishes on the wire (`OpenAskState.snoozedUntil`).
pub const NOT_SNOOZED: i64 = -1;

/// **THE THREE GROUPS A STORES ROW BELONGS TO** (`StoreRowState.group`). Fodder rides the food group
/// (it is the other ordered, turns-of-use kind); materials are the crafting stock; kit is equipment.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum GoodGroup {
    Food,
    Material,
    Kit,
}

impl GoodGroup {
    /// The wire's word for the group.
    pub fn wire_word(self) -> &'static str {
        match self {
            GoodGroup::Food => "food",
            GoodGroup::Material => "material",
            GoodGroup::Kit => "kit",
        }
    }
}

/// **HOW PRESSING A NEED IS** (`docs/plan_logistics.md` §3.5): *going hungry* is the survival floor
/// and is always served first; *slipping* is anything else short; *routine* is a holder filling to a
/// goal. Declared most urgent first, so `Ord` sorts the urgent ahead.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Urgency {
    Hungry,
    Slipping,
    Routine,
}

impl Urgency {
    /// The wire's `ubyte`, in declaration order.
    pub fn wire_code(self) -> u8 {
        match self {
            Urgency::Hungry => 0,
            Urgency::Slipping => 1,
            Urgency::Routine => 2,
        }
    }
}

/// **THE HEADLINE A STORES ROW READS** (`StoreRowState.status`), first match wins in this order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum StoreStatus {
    /// Food that runs out inside the survival floor.
    Hungry,
    /// Short by the look-ahead's forecast.
    Short,
    /// A leader band holding less than its goal, and not short.
    BelowGoal,
    /// Something above what the band must hold: giveable at the routine rule.
    Spare,
    /// No use, no goal and no hands: nothing is asking for it.
    Unused,
    /// Draining but not short: the client reads "lasts N turns".
    Falling,
    /// Holding its own.
    KeptUp,
}

impl StoreStatus {
    /// The wire's `ubyte`, in declaration order.
    pub fn wire_code(self) -> u8 {
        match self {
            StoreStatus::Hungry => 0,
            StoreStatus::Short => 1,
            StoreStatus::BelowGoal => 2,
            StoreStatus::Spare => 3,
            StoreStatus::Unused => 4,
            StoreStatus::Falling => 5,
            StoreStatus::KeptUp => 6,
        }
    }
}

/// **EVERYTHING THE FORECAST NEEDS TO KNOW ABOUT ONE GOOD AT ONE BAND** — read off the band by
/// [`crate::logistics_pass::band_goods`], never typed by a caller.
#[derive(Debug, Clone, PartialEq)]
pub struct GoodInputs {
    /// `provisions`, `fodder`, a material id or an equipment item id.
    pub good: String,
    pub group: GoodGroup,
    /// Whether this is the larder: the only good that can put a band at the survival floor.
    pub is_larder: bool,
    /// Units held (a material summed over ratings; a kit the live units).
    pub stock: f32,
    /// Per-turn use: food and fodder drawn, a material's standing draw, a kit's wear in units.
    pub use_per_turn: f32,
    /// Per-turn made less used (`0` when neither is known).
    pub net: f32,
    /// A kit's hands: the units the band's workers need of it. `0` for any other good.
    pub hands: f32,
    /// A kit's whole units that BREAK within the look-ahead at the band's current wear rate
    /// ([`crate::components::BandEquipment::breaking_within`]). `0` for any other good.
    pub breaking: f32,
    /// The safety buffer for this good, in turns of use.
    pub safety_turns: f32,
    /// Whether the band has a chief or an elders' council. Only a leader band has a goal and asks.
    pub has_leader: bool,
    /// A leader band's goal, in units. `None` for a leaderless band.
    pub goal_units: Option<f32>,
    /// Whether the goal is stated in turns of use (food and fodder).
    pub goal_in_turns: bool,
    /// The goal as stored: turns for food and fodder, units otherwise.
    pub goal_value: u32,
    /// People one unit of a kit arms (`workers_per_unit`); `1` for any other good.
    pub workers_per_unit: f32,
    /// The band's head count: how many go hungry when the larder runs out.
    pub people: f32,
}

impl GoodInputs {
    fn is_kit(&self) -> bool {
        self.group == GoodGroup::Kit
    }
}

/// **ONE GOOD AT ONE BAND, FORECAST** — every figure the stores row publishes and the pass reads.
#[derive(Debug, Clone, PartialEq)]
pub struct GoodFigures {
    pub inputs: GoodInputs,
    /// `stock + net x look`, floored at zero (display).
    pub forecast: f32,
    /// Turns until the stock hits zero while it is falling, `None` otherwise.
    pub runout: Option<f32>,
    /// Units short by the look-ahead's end, `0` when not short.
    pub short: u32,
    /// The urgency of the shortage (`Routine` when not short).
    pub urgency: Urgency,
    pub status: StoreStatus,
    /// What this band would give an asker at each urgency, in whole units.
    pub give_hungry: u32,
    pub give_slipping: u32,
    pub give_routine: u32,
    /// People who go without while this good is short (priority input).
    pub people_without: f32,
}

impl GoodFigures {
    /// What this band would give an asker at `urgency`.
    pub fn give_at(&self, urgency: Urgency) -> u32 {
        match urgency {
            Urgency::Hungry => self.give_hungry,
            Urgency::Slipping => self.give_slipping,
            Urgency::Routine => self.give_routine,
        }
    }
}

/// `stock + net x look` — may go negative (see the module doc).
pub fn raw_forecast(stock: f32, net: f32, look: u32) -> f32 {
    stock + net * look as f32
}

/// Turns until the stock hits zero, `None` when it is not falling.
pub fn runout_turns(stock: f32, net: f32) -> Option<f32> {
    if net >= -NO_FLOW {
        return None;
    }
    Some((stock / -net).max(0.0))
}

/// **THE STOCK LEFT AT THE LOOK-AHEAD'S END.** A kit loses only the whole items that break (a worn
/// item is still in hand until its durability runs out) and gains what its benches make; anything
/// else is [`raw_forecast`]. `use_per_turn` is a kit's wear, so `net + use_per_turn` is its output.
fn look_stock(inputs: &GoodInputs, cfg: &LogisticsConfig) -> f32 {
    if inputs.is_kit() {
        let made = inputs.net + inputs.use_per_turn;
        inputs.stock - inputs.breaking + made * cfg.look_ahead_turns as f32
    } else {
        raw_forecast(inputs.stock, inputs.net, cfg.look_ahead_turns)
    }
}

/// **WHAT A BAND IS SHORT OF**, in whole units, by the end of the look-ahead. A kit is short of the
/// hands it will go without; anything else of the safety buffer it will not hold.
pub fn shortfall(inputs: &GoodInputs, cfg: &LogisticsConfig) -> u32 {
    let forecast = look_stock(inputs, cfg);
    let wanted = if inputs.is_kit() {
        inputs.hands
    } else {
        inputs.use_per_turn * inputs.safety_turns
    };
    let short = wanted - forecast - WHOLE_UNIT_TOLERANCE;
    if short <= 0.0 {
        return 0;
    }
    short.ceil() as u32
}

/// **HOW PRESSING A SHORT GOOD IS** — *going hungry* only for the larder running out inside
/// `starving_turns` (or already below a turn's use); every other shortage is *slipping*.
pub fn urgency_of(inputs: &GoodInputs, short: u32, cfg: &LogisticsConfig) -> Urgency {
    if short == 0 {
        return Urgency::Routine;
    }
    if inputs.is_larder {
        let runs_out = runout_turns(inputs.stock, inputs.net)
            .is_some_and(|turns| turns <= cfg.starving_turns as f32);
        if runs_out || inputs.stock < inputs.use_per_turn {
            return Urgency::Hungry;
        }
    }
    Urgency::Slipping
}

/// **WHAT A BAND CAN GIVE** — the one rule every path uses (`supply_move` from a leader band,
/// `supply_fill`, a chief's ask, answer-for-me).
///
/// - A giver **with a leader** keeps its goal (and a kit's hands) plus what it will burn through
///   the look-ahead; to a **hungry** asker it keeps only the safety buffer of its own use (a chief
///   gives down to the bone when people are starving). A kit is never given below its hands.
/// - A giver **without a leader** keeps the safety buffer (a kit its hands) plus the same burn: it
///   has no goal to protect.
///
/// Whole units, floored. `stock` is passed so the pass can ask again after earlier gives.
pub fn giveable(inputs: &GoodInputs, stock: f32, asker: Urgency, cfg: &LogisticsConfig) -> u32 {
    let burn = if inputs.is_kit() {
        inputs.breaking
    } else {
        (-inputs.net * cfg.look_ahead_turns as f32).max(0.0)
    };
    let hold = if inputs.has_leader {
        if asker == Urgency::Hungry && !inputs.is_kit() {
            inputs.use_per_turn * inputs.safety_turns
        } else {
            let goal = inputs.goal_units.unwrap_or(0.0);
            let floor = if inputs.is_kit() {
                goal.max(inputs.hands)
            } else {
                goal
            };
            floor + burn
        }
    } else {
        let base = if inputs.is_kit() {
            inputs.hands
        } else {
            inputs.use_per_turn * inputs.safety_turns
        };
        base + burn
    };
    let spare = stock - hold + WHOLE_UNIT_TOLERANCE;
    if spare <= 0.0 {
        return 0;
    }
    spare.floor() as u32
}

/// **ONE GOOD, FORECAST** — the whole row.
pub fn forecast_good(inputs: GoodInputs, cfg: &LogisticsConfig) -> GoodFigures {
    let forecast = look_stock(&inputs, cfg).max(0.0);
    let runout = runout_turns(inputs.stock, inputs.net);
    let short = shortfall(&inputs, cfg);
    let urgency = urgency_of(&inputs, short, cfg);
    let give_hungry = giveable(&inputs, inputs.stock, Urgency::Hungry, cfg);
    let give_slipping = giveable(&inputs, inputs.stock, Urgency::Slipping, cfg);
    let give_routine = giveable(&inputs, inputs.stock, Urgency::Routine, cfg);
    let people_without = match (short, inputs.is_kit(), urgency) {
        (0, _, _) => 0.0,
        (units, true, _) => units as f32 * inputs.workers_per_unit,
        (_, false, Urgency::Hungry) => inputs.people,
        _ => 0.0,
    };
    let below_goal = inputs.has_leader
        && inputs
            .goal_units
            .is_some_and(|goal| goal > 0.0 && inputs.stock + WHOLE_UNIT_TOLERANCE < goal);
    let unused = inputs.use_per_turn <= NO_FLOW
        && inputs.goal_units.unwrap_or(0.0) <= 0.0
        && inputs.hands <= NO_FLOW;
    let status = if short > 0 && urgency == Urgency::Hungry {
        StoreStatus::Hungry
    } else if short > 0 {
        StoreStatus::Short
    } else if below_goal {
        StoreStatus::BelowGoal
    } else if give_routine > 0 {
        StoreStatus::Spare
    } else if unused {
        StoreStatus::Unused
    } else if runout.is_some() {
        StoreStatus::Falling
    } else {
        StoreStatus::KeptUp
    };
    GoodFigures {
        inputs,
        forecast,
        runout,
        short,
        urgency,
        status,
        give_hungry,
        give_slipping,
        give_routine,
        people_without,
    }
}

/// **A LEADER BAND'S GOAL FOR ONE GOOD, IN UNITS** — the order's target for an ordered kind (food
/// and fodder in turns of use, a material in units), else the band's own `goals` entry, else the
/// default: a material `max(1, round(use x default_goal_turns_material))`, a kit
/// `hands + ceil(hands x kit_wear_per_turn x bench_lead_turns)`.
///
/// Returns `(goal in units, whether it is stated in turns, the stored value)`.
#[allow(clippy::too_many_arguments)] // one good's figures, its three goal sources and the config
pub fn goal_for(
    good: &str,
    group: GoodGroup,
    use_per_turn: f32,
    hands: f32,
    order_target: Option<f32>,
    stored_goal: Option<u32>,
    cfg: &LogisticsConfig,
    starting_target: Option<u32>,
) -> (f32, bool, u32) {
    let in_turns = is_turns_kind(good);
    // An order's target wins, then the band's own stored goal, then the chief's opening target for
    // an ordered kind with no order yet.
    let ordered = order_target.or_else(|| {
        stored_goal
            .is_none()
            .then_some(starting_target.map(|target| target as f32))
            .flatten()
    });
    if let Some(target) = ordered {
        let units = if in_turns {
            target * use_per_turn
        } else {
            target
        };
        return (units, in_turns, target.round() as u32);
    }
    if let Some(units) = stored_goal {
        return (units as f32, false, units);
    }
    match group {
        GoodGroup::Kit => {
            let extra = (hands * cfg.kit_wear_per_turn * cfg.bench_lead_turns as f32
                - WHOLE_UNIT_TOLERANCE)
                .ceil()
                .max(0.0);
            let units = hands + extra;
            (units, false, units.round() as u32)
        }
        _ => {
            let units = (use_per_turn * cfg.default_goal_turns_material as f32)
                .round()
                .max(1.0);
            (units, false, units as u32)
        }
    }
}

/// **A SHORT GOOD, AS AN ASK** — what a leader band wants of its neighbours.
#[derive(Debug, Clone, PartialEq)]
pub struct Ask {
    pub band: BandId,
    pub good: String,
    pub want: u32,
    pub urgency: Urgency,
    pub runout: Option<f32>,
    pub people_without: f32,
    /// The asker's camp, the last tie-break before the band number so that a band's number never
    /// decides who is served (two camps swapping numbers serve alike).
    pub at: (u32, u32),
}

/// **WHO IS SERVED FIRST** (`docs/plan_logistics.md` §3.5): the survival floor (hungry first), then
/// the people going without (most first), then urgency, then run-out (fewest turns first), then band
/// id and good for a stable tie. The ask list is sorted by this and walked in order.
pub fn priority_order(a: &Ask, b: &Ask) -> std::cmp::Ordering {
    let hungry = |ask: &Ask| ask.urgency != Urgency::Hungry;
    let runout = |ask: &Ask| ask.runout.unwrap_or(f32::INFINITY);
    hungry(a)
        .cmp(&hungry(b))
        .then(b.people_without.total_cmp(&a.people_without))
        .then(a.urgency.cmp(&b.urgency))
        .then(runout(a).total_cmp(&runout(b)))
        .then(a.at.cmp(&b.at))
        .then(a.band.cmp(&b.band))
        .then(a.good.cmp(&b.good))
}

/// The two ordered kinds that are stated in turns of use.
pub fn is_turns_kind(good: &str) -> bool {
    good == FOOD || good == FODDER
}

/// A snoozed ask: hidden from the player until `until_turn`, unless it worsens.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Snooze {
    pub faction: FactionId,
    pub band: BandId,
    pub good: String,
    pub until_turn: u64,
    pub urgency: Urgency,
    pub short: u32,
}

/// Which verb queued a move: a `supply_fill` (every giver gives no more than [`giveable`]) or a
/// `supply_move` (a leaderless giver may send up to its stock).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum QueuedKind {
    Fill,
    Move,
}

/// A `supply_move` or `supply_fill` the player queued for this turn's pass.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct QueuedMove {
    pub kind: QueuedKind,
    pub faction: FactionId,
    pub from: BandId,
    pub to: BandId,
    pub good: String,
    pub amount: u32,
}

/// One chief's unfilled ask, as published (`OpenAskState`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct OpenAsk {
    pub band: BandId,
    pub good: String,
    pub want: u32,
    pub urgency: Urgency,
    pub runout: Option<f32>,
    pub snoozed_until: Option<u64>,
}

/// **THE LOGISTICS STATE THAT STEERS LATER TURNS** — Entity-free, and saved (`SimState.logistics`).
///
/// `open_asks` is derived by every pass but is carried because the snapshot publishes it and a saved
/// world's first frame has no pass before it.
#[derive(bevy::prelude::Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct LogisticsState {
    /// Per faction, whether "answer for me" is on. A faction absent here reads its default: on for an
    /// AI faction, off for a human one ([`crate::logistics_pass::answer_for_me_on`]).
    pub answer_for_me: BTreeMap<FactionId, bool>,
    pub snoozes: Vec<Snooze>,
    pub queued: Vec<QueuedMove>,
    /// The chiefs' asks the pass could not fill, per faction.
    pub open_asks: BTreeMap<FactionId, Vec<OpenAsk>>,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cfg() -> LogisticsConfig {
        LogisticsConfig::builtin().as_ref().clone()
    }

    fn larder(stock: f32, use_per_turn: f32, net: f32, leader: bool) -> GoodInputs {
        GoodInputs {
            good: FOOD.to_string(),
            group: GoodGroup::Food,
            is_larder: true,
            stock,
            use_per_turn,
            net,
            hands: 0.0,
            breaking: 0.0,
            safety_turns: 2.0,
            has_leader: leader,
            goal_units: leader.then_some(0.0),
            goal_in_turns: true,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 20.0,
        }
    }

    /// The POC's hungry band: 6 food, falling 3.2 a turn, using 6. By the look-ahead's end the
    /// forecast is `6 - 16 = -10`, and the buffer is `6 x 2 = 12`, so it is `12 - (-10) = 22` short.
    #[test]
    fn a_band_at_six_food_falling_3_2_is_hungry_and_22_short() {
        let figures = forecast_good(larder(6.0, 6.0, -3.2, false), &cfg());
        assert_eq!(figures.short, 22);
        assert_eq!(figures.urgency, Urgency::Hungry);
        assert_eq!(figures.status, StoreStatus::Hungry);
        assert_eq!(
            figures.forecast, 0.0,
            "the raw forecast is -10, floored for display"
        );
        let runout = figures.runout.expect("falling");
        assert!((runout - 6.0 / 3.2).abs() < 1e-4);
    }

    /// A chief at 118 food using 5 a turn with a 10-turn goal holds 50 for routine asks (gives 68),
    /// and to a hungry asker holds only its 2-turn buffer of 10 (gives 108).
    #[test]
    fn a_chief_at_118_food_gives_68_routine_and_108_to_the_hungry() {
        let mut inputs = larder(118.0, 5.0, 0.0, true);
        let (goal, turns, value) = goal_for(
            FOOD,
            GoodGroup::Food,
            5.0,
            0.0,
            Some(10.0),
            None,
            &cfg(),
            None,
        );
        inputs.goal_units = Some(goal);
        inputs.goal_in_turns = turns;
        inputs.goal_value = value;
        let figures = forecast_good(inputs, &cfg());
        assert_eq!(figures.give_routine, 68);
        assert_eq!(figures.give_slipping, 68);
        assert_eq!(figures.give_hungry, 108);
        assert_eq!(figures.status, StoreStatus::Spare);
    }

    /// A giver whose stock is falling also holds back what it will burn in the look-ahead.
    #[test]
    fn a_falling_giver_holds_back_its_burn() {
        let inputs = larder(100.0, 5.0, -2.0, false);
        // Leaderless: buffer 10 + burn 10 held back.
        assert_eq!(giveable(&inputs, 100.0, Urgency::Routine, &cfg()), 80);
    }

    #[test]
    fn a_leaderless_band_has_no_goal_and_reads_spare_above_its_buffer() {
        let figures = forecast_good(larder(40.0, 5.0, 0.0, false), &cfg());
        assert_eq!(figures.give_routine, 30);
        assert_eq!(figures.status, StoreStatus::Spare);
    }

    fn kit(stock: f32, hands: f32, wear: f32) -> GoodInputs {
        GoodInputs {
            good: "spears".to_string(),
            group: GoodGroup::Kit,
            is_larder: false,
            stock,
            use_per_turn: wear,
            net: -wear,
            hands,
            breaking: (wear * cfg().look_ahead_turns as f32).floor(),
            safety_turns: 0.0,
            has_leader: false,
            goal_units: None,
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 4.0,
            people: 20.0,
        }
    }

    /// Hands go without by the end of the look-ahead: 6 hands, 5 held, wearing 0.2 a turn leaves
    /// `5 - 1 = 4` by the end, so 2 short and `2 x 4` people go without.
    #[test]
    fn a_kit_is_short_the_hands_it_will_go_without() {
        let figures = forecast_good(kit(5.0, 6.0, 0.2), &cfg());
        assert_eq!(figures.short, 2);
        assert_eq!(figures.status, StoreStatus::Short);
        assert_eq!(figures.people_without, 8.0);
        assert_eq!(figures.urgency, Urgency::Slipping);
    }

    /// **Fractional wear is not a missing item** (the playtest's "short 1" on six baskets for six
    /// hands, all at 96%): nothing breaks inside the look-ahead, so the band is not short. One unit
    /// breaking inside it is short by one.
    #[test]
    fn a_worn_kit_is_short_only_of_what_breaks() {
        let mut worn = kit(6.0, 6.0, 0.0192);
        worn.breaking = 0.0;
        let figures = forecast_good(worn, &cfg());
        assert_eq!(figures.short, 0);
        assert_ne!(figures.status, StoreStatus::Short);
        assert_eq!(figures.people_without, 0.0);
        assert_eq!(figures.forecast, 6.0);
        let mut breaking = kit(6.0, 6.0, 0.0192);
        breaking.breaking = 1.0;
        let figures = forecast_good(breaking, &cfg());
        assert_eq!(figures.short, 1);
        assert_eq!(figures.status, StoreStatus::Short);
    }

    /// Kit in hands is never given: a leaderless holder of 6 with 6 hands gives nothing, with 8
    /// gives 2 less its wear burn.
    #[test]
    fn kit_in_hands_is_never_given() {
        assert_eq!(
            giveable(&kit(6.0, 6.0, 0.0), 6.0, Urgency::Hungry, &cfg()),
            0
        );
        assert_eq!(
            giveable(&kit(8.0, 6.0, 0.0), 8.0, Urgency::Routine, &cfg()),
            2
        );
        let mut chief = kit(10.0, 6.0, 0.0);
        chief.has_leader = true;
        chief.goal_units = Some(9.0);
        assert_eq!(giveable(&chief, 10.0, Urgency::Routine, &cfg()), 1);
    }

    #[test]
    fn the_default_goals() {
        let cfg = cfg();
        // A material with no order: use x 5, whole units, at least 1.
        assert_eq!(
            goal_for(
                "hide",
                GoodGroup::Material,
                0.0,
                0.0,
                None,
                None,
                &cfg,
                None
            )
            .0,
            1.0
        );
        assert_eq!(
            goal_for(
                "hide",
                GoodGroup::Material,
                3.0,
                0.0,
                None,
                None,
                &cfg,
                None
            )
            .0,
            15.0
        );
        // A kit: hands + ceil(hands x 0.05 x 5) = 6 + ceil(1.5) = 8.
        assert_eq!(
            goal_for("spears", GoodGroup::Kit, 0.0, 6.0, None, None, &cfg, None).0,
            8.0
        );
        // A stored goal wins over the default; an order's target wins over both.
        assert_eq!(
            goal_for(
                "hide",
                GoodGroup::Material,
                3.0,
                0.0,
                None,
                Some(40),
                &cfg,
                None
            )
            .0,
            40.0
        );
        let (units, turns, value) = goal_for(
            FODDER,
            GoodGroup::Food,
            2.0,
            0.0,
            Some(7.0),
            None,
            &cfg,
            None,
        );
        assert_eq!((units, turns, value), (14.0, true, 7));
    }

    #[test]
    fn asks_are_served_hungry_first_then_most_people_then_soonest_out() {
        let ask = |band: u64, urgency, people, runout: Option<f32>| Ask {
            band: BandId(band),
            good: FOOD.to_string(),
            want: 1,
            urgency,
            runout,
            people_without: people,
            at: (band as u32, 0),
        };
        let mut asks = [
            ask(1, Urgency::Slipping, 50.0, Some(3.0)),
            ask(2, Urgency::Hungry, 10.0, Some(1.0)),
            ask(3, Urgency::Slipping, 80.0, Some(9.0)),
            ask(4, Urgency::Slipping, 80.0, Some(2.0)),
        ];
        asks.sort_by(priority_order);
        let order: Vec<u64> = asks.iter().map(|ask| ask.band.0).collect();
        assert_eq!(order, vec![2, 4, 3, 1]);
    }

    #[test]
    fn a_band_using_nothing_with_no_goal_reads_unused() {
        let mut inputs = larder(0.0, 0.0, 0.0, false);
        inputs.good = "bone".to_string();
        inputs.is_larder = false;
        inputs.group = GoodGroup::Material;
        let figures = forecast_good(inputs, &cfg());
        assert_eq!(figures.status, StoreStatus::Unused);
    }
}
