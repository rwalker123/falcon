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

pub use crate::logistics_config::{Purpose, PurposeTiers};

use serde::{Deserialize, Serialize};

use crate::{
    components::{BandId, FODDER, FOOD},
    logistics_config::LogisticsConfig,
    orders::FactionId,
};

/// **GOODS ARE JUDGED IN HUNDREDTHS** (Ray's rule): "do I have enough", "how many units short" and
/// "how many can I spare" are asked of the FINAL have and need of a comparison rounded to two decimals.
/// The stock stored, a rate, wear and every term on the way stay exact; only the two figures a verdict
/// is struck between are rounded. This is the one home of the rule: the shortfall, the giveable, the
/// bench's draw and every other "enough?" read it, so they can never disagree (a band the shortfall
/// calls covered always has what the draw asks).
pub const GOODS_STEPS_PER_UNIT: i64 = 100;

/// A figure in hundredths of a unit, rounded to the nearest.
pub fn goods_hundredths(figure: f32) -> i64 {
    (figure * GOODS_STEPS_PER_UNIT as f32).round() as i64
}

/// A figure rounded to two decimals.
pub fn round_goods(figure: f32) -> f32 {
    goods_hundredths(figure) as f32 / GOODS_STEPS_PER_UNIT as f32
}

/// **Is `have` enough for `need`?** Both rounded to two decimals first.
pub fn has_enough(have: f32, need: f32) -> bool {
    goods_hundredths(have) >= goods_hundredths(need)
}

/// **THE WHOLE UNITS `have` LACKS of `need`**, rounded up, on the rounded figures: 0 exactly when
/// [`has_enough`].
pub fn lack_units(need: f32, have: f32) -> u32 {
    let lack = goods_hundredths(need) - goods_hundredths(have);
    if lack <= 0 {
        return 0;
    }
    ((lack + GOODS_STEPS_PER_UNIT - 1) / GOODS_STEPS_PER_UNIT) as u32
}

/// **THE LACK, in units to two decimals** (`need - have` on the rounded figures): the figure a row
/// prints. Only meaningful when `!has_enough`, where it is at least 0.01.
pub fn lack_amount(need: f32, have: f32) -> f32 {
    (goods_hundredths(need) - goods_hundredths(have)).max(0) as f32 / GOODS_STEPS_PER_UNIT as f32
}

/// **A LACK AS A PLAYER READS IT**: one decimal, but two when it is under a tenth so a real lack never
/// prints as 0.0 (a lack is at least a hundredth).
pub fn lack_text(lack: f32) -> String {
    if lack < ONE_DECIMAL_FLOOR {
        format!("{lack:.2}")
    } else {
        format!("{lack:.1}")
    }
}

/// A lack under this prints at two decimals.
const ONE_DECIMAL_FLOOR: f32 = 0.1;

/// **THE WHOLE PASSES OF `per_pass` UNITS THAT COVER `amount`**, rounded up, on the rounded figures (a
/// pass makes at least a hundredth).
pub fn passes_for(amount: f32, per_pass: f32) -> f32 {
    let per_pass = goods_hundredths(per_pass).max(1);
    let amount = goods_hundredths(amount).max(0);
    ((amount + per_pass - 1) / per_pass) as f32
}

/// **THE WHOLE UNITS `have` HOLDS ABOVE `keep`**, rounded down, on the rounded figures.
pub fn spare_units(have: f32, keep: f32) -> u32 {
    let spare = goods_hundredths(have) - goods_hundredths(keep);
    if spare <= 0 {
        return 0;
    }
    (spare / GOODS_STEPS_PER_UNIT) as u32
}

/// **A flow this small is no flow**: a net rate at or above this is treated as not falling, so float
/// dust never reads as a runout.
const NO_FLOW: f32 = 1e-6;

/// **A FIGURE IN WHOLE UNITS, ROUNDED UP**, at two decimals: the `ceil` every ask and brief figure is
/// stated in.
pub fn whole_units(figure: f32) -> u32 {
    lack_units(figure, 0.0)
}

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
    /// Fodder that only tamed herds draw: it helps them grow and nothing goes without it.
    HelpsGrowth,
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
            StoreStatus::HelpsGrowth => 7,
        }
    }
}

/// **WHO MADE OR USED A SHOWN FLOW** of a good (`GoodFlowState.source`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum FlowSource {
    /// The band's work: what its rows bring in, and the wear its work puts on gear.
    Work,
    /// The band's people eating.
    People,
    /// The band's herds feeding on hay.
    Herds,
    /// The band's bench: what it makes, and what it takes in.
    Bench,
    /// The standing keeping of the band's holdings.
    Upkeep,
    /// The keeping of the roads under the band.
    Roads,
    /// The band's declared builds.
    Builds,
    /// Battle: the wear fighting puts on gear.
    Fighting,
    /// **The open air** (#1077): the spare gear and material that wore out lying about. It is no
    /// ask - nobody is short of what the weather took - so it sits in the shown use and net but not
    /// in the figures an ask, a shortage or a giveable is struck on.
    Weather,
}

impl FlowSource {
    /// The wire's word for the source.
    pub fn wire_word(self) -> &'static str {
        match self {
            FlowSource::Work => "work",
            FlowSource::People => "people",
            FlowSource::Herds => "herds",
            FlowSource::Bench => "bench",
            FlowSource::Upkeep => "upkeep",
            FlowSource::Roads => "roads",
            FlowSource::Builds => "builds",
            FlowSource::Fighting => "fighting",
            FlowSource::Weather => "weather",
        }
    }
}

/// One source's part of a good's per-turn made or used figure.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GoodFlow {
    pub source: FlowSource,
    pub amount: f32,
}

/// The flows among `entries` that move anything (above [`NO_FLOW`]), in the order given.
pub fn flows(entries: &[(FlowSource, f32)]) -> Vec<GoodFlow> {
    entries
        .iter()
        .filter(|(_, amount)| *amount > NO_FLOW)
        .map(|&(source, amount)| GoodFlow { source, amount })
        .collect()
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
    /// Per-turn use: food and fodder drawn, a material's standing draw and what the bench takes in, a
    /// kit's wear in units, and the weather's. The sum of [`Self::used`].
    pub use_per_turn: f32,
    /// **The part of [`Self::use_per_turn`] the open air took** (#1077): in the shown use and net,
    /// out of the asked ones, and not use - a good only the weather touches reads Unused.
    pub weather: f32,
    /// **Spare units (or amount) under a goods store's roof** (#1077), shown on the stores row.
    pub sheltered: f32,
    /// **Spare units (or amount) lying in the open** (#1077), shown on the stores row.
    pub open: f32,
    /// Per-turn made less used (`0` when neither is known), the bench included: the sum of
    /// [`Self::made`] less [`Self::use_per_turn`].
    pub net: f32,
    /// What makes the good each turn, by source.
    pub made: Vec<GoodFlow>,
    /// What uses the good each turn, by source.
    pub used: Vec<GoodFlow>,
    /// A kit's hands: the units the band's workers need of it. `0` for any other good.
    pub hands: f32,
    /// **THE PART OF [`Self::hands`] THE BAND IS REALLY GOING WITHOUT** (a kit): [`Self::hands`] itself
    /// for a band with a leader; for a leaderless band only the people at work now on a job that uses
    /// the item, plus the idle people who would work a job if they had it
    /// ([`crate::logistics_pass::kit_needed_now`]). The shortfall and its purpose read this; the
    /// giveable, the goal and the published hands keep reading the plan. `0` for any other good.
    pub needed_now: f32,
    /// A kit's whole units that BREAK within the look-ahead at the band's current wear rate
    /// ([`crate::components::BandEquipment::breaking_within`]). `0` for any other good.
    pub breaking: f32,
    /// **THE UNITS THE BAND'S OWN BENCH WILL HAVE FINISHED FOR ITS OWN PEOPLE BY THE LOOK-AHEAD'S END**
    /// (a kit): its crewed orders' per-turn output times the look-ahead, but never more than the
    /// units those orders still owe, and without the units made for other bands (a Neighbour order's,
    /// and what an agreed request takes off another order). [`Self::net`] stays the per-turn rate for
    /// the row and the runout; the forecast and the shortfall read this. `0` for any other good.
    pub coming: f32,
    /// **UNITS THE BENCH HAS FINISHED AND PARKED, NOT YET STOCKED** (a kit): `advance_crafting` parks a
    /// finished unit on [`crate::components::BandBench::finished`] and `deliver_bench_output` stocks it
    /// at the top of the next turn, so the turn's frame holds it in neither [`Self::stock`] nor
    /// [`Self::coming`]. Counted as stock in the shortfall and the short before the bench, never shown as
    /// stock, and without the units agreed for other bands. `0` for any other good.
    pub parked: f32,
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
    /// A material's units its bench orders and declared builds still have to DRAW, gross of stock and
    /// less what the queue will itself make and what the per-turn figure already counts. `0` for any
    /// other good. A shortage that is only this reads as a [`Purpose::Build`] ask.
    pub committed: f32,
    /// **THE USE THE ASK IS STRUCK ON** (a material): the standing draw less the declared builds'
    /// last draw, which [`Self::committed`] carries whole as a one-off need, and without the bench,
    /// whose need `committed` carries too. A build's draw read as endless use would be asked for again
    /// every turn (a build with 1 stone left that drew 3 would read short `3 x 1 + 3 x 5`). Every
    /// other good: equal to `use_per_turn`. The shortfall, the giveable, the urgency and the default
    /// goal read this pair; the row's SHOWN figures (`use_per_turn`, `net`, forecast, runout,
    /// Falling / Unused) read the other.
    pub asked_use: f32,
    /// [`Self::net`] on the same footing as [`Self::asked_use`].
    pub asked_net: f32,
    /// **THE NET AN ASK'S RUNOUT IS STRUCK ON**: the made less the standing draw (the builds' last
    /// draw included), without the bench, which is asked for whole through [`Self::committed`].
    /// Every good but a material: equal to `net`.
    pub ask_runout_net: f32,
    /// A kit's hands that only declared builds want (their builders' lines). `0` for any other good.
    pub build_hands: f32,
    /// A kit's hands that are warriors' (the warrior take row's weapon line). `0` for any other good.
    pub army_hands: f32,
    /// A kit's hands that are the militia's (their draw, and the militiamen no weapon arms): a
    /// shortage that is this and the work's alike ranks at the smaller of the two tiers. `0` for any
    /// other good.
    pub militia_hands: f32,
    /// **A BENCH TOOL** (a kit): an item that bounds a craft line. It stays with its band: nothing
    /// gives it away and no store is filled from it ([`giveable`] reads `0`); only the player's own
    /// `supply_move` sends one.
    pub bench_tool: bool,
}

/// An empty row of one good: nothing held, made, used or asked for. `workers_per_unit` is `1`, one
/// person a unit, which only a kit overrides.
impl Default for GoodInputs {
    fn default() -> Self {
        Self {
            good: String::new(),
            group: GoodGroup::Material,
            is_larder: false,
            stock: 0.0,
            use_per_turn: 0.0,
            weather: 0.0,
            sheltered: 0.0,
            open: 0.0,
            net: 0.0,
            made: Vec::new(),
            used: Vec::new(),
            hands: 0.0,
            needed_now: 0.0,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 0.0,
            has_leader: false,
            goal_units: None,
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 0.0,
            committed: 0.0,
            asked_use: 0.0,
            asked_net: 0.0,
            ask_runout_net: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            bench_tool: false,
        }
    }
}

impl GoodInputs {
    fn is_kit(&self) -> bool {
        self.group == GoodGroup::Kit
    }

    /// Fodder drawn only by herds nothing starves (a tamed herd's gap): used, yet asked for as nothing.
    fn only_helps_growth(&self) -> bool {
        self.group == GoodGroup::Food
            && !self.is_larder
            && self.use_per_turn > NO_FLOW
            && self.asked_use <= NO_FLOW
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
    /// Units short if the band's own bench made nothing: for a kit the whole shortfall before the
    /// bench's coming units, for any other good equal to `short` (a material's bench output is netted
    /// through `committed`). Never below `short`.
    pub short_before_bench: u32,
    /// The urgency of the shortage (`Routine` when not short).
    pub urgency: Urgency,
    pub status: StoreStatus,
    /// What this band would give an asker at each urgency, in whole units.
    pub give_hungry: u32,
    pub give_slipping: u32,
    pub give_routine: u32,
    /// People who go without while this good is short (priority input).
    pub people_without: f32,
    /// Why the band wants it (an ask's rank key).
    pub purpose: Purpose,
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
/// else is [`raw_forecast`]. A kit's gain is [`GoodInputs::coming`], the units its own bench still
/// owes it, not the per-turn output run on for the whole look-ahead.
fn look_stock(inputs: &GoodInputs, net: f32, cfg: &LogisticsConfig) -> f32 {
    if inputs.is_kit() {
        inputs.stock - inputs.breaking + inputs.parked + inputs.coming
    } else {
        raw_forecast(inputs.stock, net, cfg.look_ahead_turns)
    }
}

/// **THE KIT UNITS A BAND IS REALLY GOING WITHOUT** ([`GoodInputs::needed_now`]): a band with a
/// leader reads the whole plan (`planned`); a leaderless band only what its people at work and its
/// idle people who would work are short of (`counted`, from [`crate::logistics_pass::kit_needed_now`]),
/// never above the plan.
pub fn needed_now_of(has_leader: bool, planned: f32, counted: f32) -> f32 {
    if has_leader {
        planned
    } else {
        counted.min(planned)
    }
}

/// **WHAT A BAND IS SHORT OF**, in whole units, by the end of the look-ahead. A kit is short of the
/// hands it will go without; anything else of the safety buffer it will not hold.
pub fn shortfall(inputs: &GoodInputs, cfg: &LogisticsConfig) -> u32 {
    let forecast = look_stock(inputs, inputs.asked_net, cfg);
    let wanted = if inputs.is_kit() {
        inputs.needed_now
    } else {
        inputs.asked_use * inputs.safety_turns + inputs.committed
    };
    lack_units(wanted, forecast)
}

/// **WHAT A BAND WOULD BE SHORT OF IF ITS OWN BENCH MADE NOTHING**, in whole units. A kit reads the
/// stock (the parked units included) less what breaks against the hands it will go without; any other good is `short`.
pub fn shortfall_before_bench(inputs: &GoodInputs, short: u32) -> u32 {
    if !inputs.is_kit() {
        return short;
    }
    lack_units(
        inputs.needed_now,
        inputs.stock - inputs.breaking + inputs.parked,
    )
    .max(short)
}

/// **HOW PRESSING A SHORT GOOD IS** — *going hungry* only for the larder running out inside
/// `starving_turns` (or already below a turn's use); every other shortage is *slipping*.
pub fn urgency_of(inputs: &GoodInputs, short: u32, cfg: &LogisticsConfig) -> Urgency {
    if short == 0 {
        return Urgency::Routine;
    }
    if inputs.is_larder {
        let runs_out = runout_turns(inputs.stock, inputs.asked_net)
            .is_some_and(|turns| turns <= cfg.starving_turns as f32);
        if runs_out || inputs.stock < inputs.asked_use {
            return Urgency::Hungry;
        }
    }
    Urgency::Slipping
}

/// **WHAT A BAND CAN GIVE** — the one rule every path uses (`supply_move` from a leader band,
/// `supply_fill`, a chief's ask).
///
/// - A giver **with a leader** keeps its goal (and a kit's hands) plus what it will burn through
///   the look-ahead; to a **hungry** asker it keeps only the safety buffer of its own use (a chief
///   gives down to the bone when people are starving). A kit is never given below its hands.
/// - A giver **without a leader** keeps the safety buffer (a kit its hands) plus the same burn: it
///   has no goal to protect.
///
/// Whole units, floored. `stock` is passed so the pass can ask again after earlier gives. A **bench tool** is
/// never giveable (`0` at every urgency).
pub fn giveable(inputs: &GoodInputs, stock: f32, asker: Urgency, cfg: &LogisticsConfig) -> u32 {
    // **A bench tool stays with its band**, whoever asks and however urgently.
    if inputs.bench_tool {
        return 0;
    }
    let burn = if inputs.is_kit() {
        inputs.breaking
    } else {
        (-inputs.asked_net * cfg.look_ahead_turns as f32).max(0.0)
    };
    let hold = if inputs.has_leader {
        if asker == Urgency::Hungry && !inputs.is_kit() {
            inputs.asked_use * inputs.safety_turns + inputs.committed
        } else {
            let goal = inputs.goal_units.unwrap_or(0.0);
            let floor = if inputs.is_kit() {
                goal.max(inputs.hands)
            } else {
                goal
            };
            floor + inputs.committed + burn
        }
    } else {
        let base = if inputs.is_kit() {
            inputs.hands
        } else {
            inputs.asked_use * inputs.safety_turns
        };
        base + inputs.committed + burn
    };
    spare_units(stock, hold)
}

/// **WHY A SHORT GOOD IS WANTED**: a kit only declared builds want, or a material short only because
/// of what the bench and builds still draw, is a [`Purpose::Build`]; everything else is work gear.
fn purpose_of(inputs: &GoodInputs, short: u32, cfg: &LogisticsConfig) -> Purpose {
    if short == 0 {
        return Purpose::WorkGear;
    }
    if inputs.is_kit() {
        let wanted = inputs.needed_now > NO_FLOW;
        let only_builds = wanted && has_enough(inputs.build_hands, inputs.needed_now);
        let only_warriors = wanted && has_enough(inputs.army_hands, inputs.needed_now);
        if only_builds {
            return Purpose::Build;
        }
        if only_warriors {
            return Purpose::ArmyGear;
        }
        // **The militia's weapons** (#1077): a kit short for them and for work (or the army) alike
        // ranks at the smaller of the tiers; short for them alone, at theirs.
        if inputs.militia_hands > NO_FLOW {
            let militia_only = wanted && has_enough(inputs.militia_hands, inputs.needed_now);
            if militia_only {
                return Purpose::MilitiaGear;
            }
            let other = if wanted
                && inputs.army_hands > NO_FLOW
                && has_enough(inputs.army_hands + inputs.militia_hands, inputs.needed_now)
            {
                Purpose::ArmyGear
            } else {
                Purpose::WorkGear
            };
            return if cfg.purpose_tiers.of(Purpose::MilitiaGear) < cfg.purpose_tiers.of(other) {
                Purpose::MilitiaGear
            } else {
                other
            };
        }
        return Purpose::WorkGear;
    }
    if inputs.committed > NO_FLOW {
        let without = GoodInputs {
            committed: 0.0,
            ..inputs.clone()
        };
        if shortfall(&without, cfg) == 0 {
            return Purpose::Build;
        }
    }
    Purpose::WorkGear
}

/// **ONE GOOD, FORECAST** — the whole row.
pub fn forecast_good(inputs: GoodInputs, cfg: &LogisticsConfig) -> GoodFigures {
    let forecast = look_stock(&inputs, inputs.net, cfg).max(0.0);
    // **The weather is no drain a stock runs out through** (#1077): it takes a share of what is left
    // each turn, so it never empties a stock, and a runout read through it would promise an end it
    // does not have.
    let runout = runout_turns(inputs.stock, inputs.net + inputs.weather);
    let short = shortfall(&inputs, cfg);
    let short_before_bench = shortfall_before_bench(&inputs, short);
    let urgency = urgency_of(&inputs, short, cfg);
    let give_hungry = giveable(&inputs, inputs.stock, Urgency::Hungry, cfg);
    let give_slipping = giveable(&inputs, inputs.stock, Urgency::Slipping, cfg);
    let give_routine = giveable(&inputs, inputs.stock, Urgency::Routine, cfg);
    let purpose = purpose_of(&inputs, short, cfg);
    let people_without = match (short, inputs.is_kit(), urgency) {
        (0, _, _) => 0.0,
        (units, true, _) => units as f32 * inputs.workers_per_unit,
        (_, false, Urgency::Hungry) => inputs.people,
        _ => 0.0,
    };
    let below_goal = inputs.has_leader
        && inputs
            .goal_units
            .is_some_and(|goal| goal > 0.0 && !has_enough(inputs.stock, goal));
    let unused = inputs.use_per_turn - inputs.weather <= NO_FLOW
        && inputs.goal_units.unwrap_or(0.0) <= 0.0
        && inputs.hands <= NO_FLOW
        && inputs.committed <= NO_FLOW;
    let status = if short > 0 && urgency == Urgency::Hungry {
        StoreStatus::Hungry
    } else if short > 0 {
        StoreStatus::Short
    } else if below_goal {
        StoreStatus::BelowGoal
    } else if inputs.only_helps_growth() {
        StoreStatus::HelpsGrowth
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
        short_before_bench,
        urgency,
        status,
        give_hungry,
        give_slipping,
        give_routine,
        people_without,
        purpose,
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
            let extra = lack_units(
                hands * cfg.kit_wear_per_turn * cfg.bench_lead_turns as f32,
                0.0,
            ) as f32;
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
    /// Why the asker wants it; its tier (`LogisticsConfig::purpose_tiers`) ranks the ask after the
    /// survival floor and before the people going without.
    pub purpose: Purpose,
    /// **What the asker's steps 3 and 4 fill up to**: `want` for every good but a chief's kit, whose
    /// stock ask counts what his own bench has in flight less (`want_stock >= want`,
    /// `docs/plan_logistics.md` §3.2). The open ask the player sees is still `want`.
    pub want_stock: u32,
    /// The asker's camp, the last tie-break before the band number so that a band's number never
    /// decides who is served (two camps swapping numbers serve alike).
    pub at: (u32, u32),
}

/// **WHO IS SERVED FIRST** (`docs/plan_logistics.md` §3.5): the survival floor (hungry first), then
/// the purpose tier (`LogisticsConfig::purpose_tiers`, smaller first), then the people going without
/// (most first), then urgency, then run-out (fewest turns first), then the asker's camp position, then
/// band id and good for a stable tie. The ask list is sorted by this and walked in order.
pub fn priority_order(a: &Ask, b: &Ask, tiers: &PurposeTiers) -> std::cmp::Ordering {
    let hungry = |ask: &Ask| ask.urgency != Urgency::Hungry;
    let runout = |ask: &Ask| ask.runout.unwrap_or(f32::INFINITY);
    hungry(a)
        .cmp(&hungry(b))
        .then(tiers.of(a.purpose).cmp(&tiers.of(b.purpose)))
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
    /// The open store the goods come out of `(x, y, branch)`, in place of a band: `from` then repeats
    /// `to` (the receiver carries the load home) and nothing is "leaving" any band (#1077).
    pub store: Option<(u32, u32, crate::intensification::BranchId)>,
}

/// **ONE CHIEF'S REQUEST THAT A NEIGHBOUR'S BENCH MAKE KIT FOR HIM** (#1079, part F): what no stock
/// fills and his own bench will not make in time. Held on the maker's [`BenchBrief`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MakeRequest {
    /// The asker, who is given the kit when it is made.
    pub for_band: BandId,
    pub item: String,
    pub units: u32,
    /// People of the asker going without the item: the request's rank.
    pub people_without: f32,
    pub purpose: Purpose,
    /// **Whether the maker has agreed to make it.** True for a chief's bench and for every maker of an AI people. For a
    /// human people's leaderless bench it is true only while that bench holds an order whose units are shared to this
    /// asker (the player placed it), or it agreed last pass and the made unit waits parked or on the shelf above `keep`.
    /// Only an accepted request comes off the open ask, shows as `making`, holds a hand and is delivered.
    pub accepted: bool,
}

/// **WHAT THE LAST PASS TOLD ONE BAND'S BENCH** (`LogisticsState::benches`): saved, because commands
/// between turns restaff the bench and read it. Rebuilt by every pass; a band whose brief is empty is
/// absent, and an absent brief reads as nothing told - the bench's own need only.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct BenchBrief {
    /// Kit units other bands in reach would give this chief, per item (netted off his bench's need).
    pub spares: BTreeMap<String, u32>,
    /// A chief band's goal per kit item, in units: what his spare kit is made up to.
    pub kit_goals: BTreeMap<String, u32>,
    /// Per kit item a chief band has hands for (or one a neighbour asked of it): `ceil(hands)`.
    pub hands: BTreeMap<String, u32>,
    /// Per the same items: `ceil(hands + breaking)`, the units the band keeps. A neighbour's kit made
    /// here is delivered down to this figure and counted as made for him above it, so a made item is
    /// never neither delivered nor re-made.
    pub keep: BTreeMap<String, u32>,
    /// What neighbours asked this band's bench to make for them.
    pub make_for: Vec<MakeRequest>,
}

impl BenchBrief {
    /// Nothing told: such a brief is not stored.
    pub fn is_empty(&self) -> bool {
        self.spares.is_empty()
            && self.kit_goals.is_empty()
            && self.hands.is_empty()
            && self.keep.is_empty()
            && self.make_for.is_empty()
    }

    /// Units a neighbour asked this bench to make of `item`, over every request it has agreed to.
    pub fn made_for_others(&self, item: &str) -> u32 {
        self.make_for
            .iter()
            .filter(|request| request.accepted && request.item == item)
            .map(|request| request.units)
            .sum()
    }

    /// Units per item the bench has agreed to make for other bands ([`Self::made_for_others`] for every item).
    pub fn made_for_others_by_item(&self) -> BTreeMap<String, f32> {
        let mut by_item: BTreeMap<String, f32> = BTreeMap::new();
        for request in self.make_for.iter().filter(|request| request.accepted) {
            *by_item.entry(request.item.clone()).or_default() += request.units as f32;
        }
        by_item
    }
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
    pub snoozes: Vec<Snooze>,
    pub queued: Vec<QueuedMove>,
    /// The chiefs' asks the pass could not fill, per faction.
    pub open_asks: BTreeMap<FactionId, Vec<OpenAsk>>,
    /// **What the pass told each band's bench** (#1079), rebuilt by every pass; bands with an empty
    /// brief are absent.
    pub benches: BTreeMap<BandId, BenchBrief>,
}

impl LogisticsState {
    /// The brief a band's bench reads: empty for a band the pass told nothing.
    pub fn brief_of(&self, band: BandId) -> BenchBrief {
        self.benches.get(&band).cloned().unwrap_or_default()
    }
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
            needed_now: 0.0,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 2.0,
            has_leader: leader,
            goal_units: leader.then_some(0.0),
            goal_in_turns: true,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 20.0,
            committed: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: use_per_turn,
            asked_net: net,
            ask_runout_net: net,
            ..GoodInputs::default()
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
            needed_now: hands,
            breaking: (wear * cfg().look_ahead_turns as f32).floor(),
            coming: 0.0,
            parked: 0.0,
            safety_turns: 0.0,
            has_leader: false,
            goal_units: None,
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 4.0,
            people: 20.0,
            committed: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: wear,
            asked_net: -wear,
            ask_runout_net: -wear,
            ..GoodInputs::default()
        }
    }

    /// Units the bench finished and parked count against the short, with and without the bench's own
    /// coming units, and for a band with a leader as for one without.
    #[test]
    fn parked_units_cover_the_short_and_the_short_before_the_bench() {
        for leader in [false, true] {
            let mut spears = kit(0.0, 3.0, 0.0);
            spears.has_leader = leader;
            let figures = forecast_good(spears.clone(), &cfg());
            assert_eq!((figures.short, figures.short_before_bench), (3, 3));
            spears.parked = 3.0;
            let figures = forecast_good(spears, &cfg());
            assert_eq!(
                (
                    figures.short,
                    figures.short_before_bench,
                    figures.inputs.stock
                ),
                (0, 0, 0.0),
                "leader {leader}: parked covers both, the stock stays the real stock"
            );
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
            purpose: Purpose::WorkGear,
            band: BandId(band),
            good: FOOD.to_string(),
            want: 1,
            want_stock: 1,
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
        asks.sort_by(|a, b| priority_order(a, b, &PurposeTiers::default()));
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

    fn material(stock: f32, committed: f32, leader: bool) -> GoodInputs {
        GoodInputs {
            good: "stone".to_string(),
            group: GoodGroup::Material,
            is_larder: false,
            stock,
            use_per_turn: 0.0,
            net: 0.0,
            hands: 0.0,
            needed_now: 0.0,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 1.0,
            has_leader: leader,
            goal_units: leader.then_some(0.0),
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 10.0,
            committed,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: 0.0,
            asked_net: 0.0,
            ask_runout_net: 0.0,
            ..GoodInputs::default()
        }
    }

    #[test]
    fn committed_inputs_make_a_material_short_and_are_kept_by_the_giver() {
        let cfg = cfg();
        let short = forecast_good(material(0.0, 3.0, false), &cfg);
        assert_eq!(short.short, 3);
        assert_eq!(short.purpose, Purpose::Build);
        // A giver holding 5 with 3 committed can give 2, not 5.
        let giver = material(5.0, 3.0, false);
        assert_eq!(giveable(&giver, 5.0, Urgency::Slipping, &cfg), 2);
        // A band with nothing committed and no use is unused; committed makes it not.
        assert_ne!(
            forecast_good(material(0.0, 0.0, false), &cfg).status,
            StoreStatus::Short
        );
        assert_ne!(short.status, StoreStatus::Unused);
    }

    /// Needs the sweep asks for, and the finest step of the haves it tries (a thousandth, finer than
    /// the hundredth the rule judges at, so every rounding edge is crossed).
    const SWEEP_NEEDS: [f32; 5] = [0.3, 1.0, 1.25, 2.0, 3.0];
    const SWEEP_STEPS_PER_UNIT: u32 = 1000;
    const SWEEP_MAX_UNITS: u32 = 4;

    /// **THE PROPERTY WHOSE ABSENCE WAS THE BUG**: the shortfall is 0 exactly when the draw's own test
    /// (`has_enough`, the one `pass_is_affordable` asks) succeeds, over a sweep of haves and needs, and
    /// a lack that is stated is never read as 0.00.
    #[test]
    fn the_shortfall_is_zero_exactly_when_the_draw_succeeds() {
        let cfg = cfg();
        for need in SWEEP_NEEDS {
            for step in 0..=SWEEP_STEPS_PER_UNIT * SWEEP_MAX_UNITS {
                let have = step as f32 / SWEEP_STEPS_PER_UNIT as f32;
                let figures = forecast_good(material(have, need, false), &cfg);
                assert_eq!(
                    figures.short == 0,
                    has_enough(have, need),
                    "have {have} need {need}: short {}",
                    figures.short
                );
                assert_eq!(lack_units(need, have) == 0, has_enough(have, need));
                if !has_enough(have, need) {
                    assert!(
                        lack_amount(need, have) >= 1.0 / GOODS_STEPS_PER_UNIT as f32 - f32::EPSILON,
                        "a stated lack is at least a hundredth: have {have} need {need}"
                    );
                    assert_ne!(lack_text(lack_amount(need, have)), "0.0");
                    assert_ne!(lack_text(lack_amount(need, have)), "0.00");
                }
            }
        }
    }

    /// The edges Ray's rule names: 0.9995 and 0.995 of a unit are enough for one, 0.994 is short.
    #[test]
    fn two_decimals_judge_the_edges() {
        assert!(has_enough(0.9995, 1.0));
        assert!(has_enough(0.995, 1.0));
        assert!(!has_enough(0.994, 1.0));
        assert_eq!(lack_units(1.0, 0.994), 1);
        assert_eq!(lack_text(lack_amount(1.0, 0.994)), "0.01");
        assert_eq!(lack_text(1.5), "1.5");
        assert_eq!(spare_units(2.995, 1.0), 2);
        assert_eq!(spare_units(2.994, 1.0), 1);
    }

    #[test]
    fn purpose_tiers_order_asks_and_shipped_tiers_keep_work_before_build() {
        let tiers = PurposeTiers::default();
        let ask = |band: u64, purpose| Ask {
            band: BandId(band),
            good: "x".to_string(),
            want: 1,
            want_stock: 1,
            urgency: Urgency::Slipping,
            runout: None,
            people_without: if purpose == Purpose::Build { 9.0 } else { 1.0 },
            purpose,
            at: (0, 0),
        };
        let mut asks = [ask(1, Purpose::Build), ask(2, Purpose::WorkGear)];
        asks.sort_by(|a, b| priority_order(a, b, &tiers));
        assert_eq!(
            asks[0].band,
            BandId(2),
            "work gear outranks a bigger build want"
        );
        let raised = PurposeTiers { build: 0, ..tiers };
        asks.sort_by(|a, b| priority_order(a, b, &raised));
        assert_eq!(
            asks[0].band,
            BandId(1),
            "equal tiers fall back to people going without"
        );
    }

    #[test]
    fn a_builds_draw_is_asked_once_not_as_endless_use() {
        let cfg = cfg();
        // A build with 1 stone left drew 3 last turn: shown use 3, asked use 0, committed 1.
        let mut stone = material(0.0, 1.0, false);
        stone.use_per_turn = 3.0;
        stone.net = -3.0;
        let figures = forecast_good(stone.clone(), &cfg);
        assert_eq!(figures.short, 1, "only the one stone left is asked for");
        assert_eq!(
            figures.inputs.use_per_turn, 3.0,
            "the row still shows the draw"
        );
        assert!(figures.runout.is_none() || figures.runout == Some(0.0));
        // A giver holds back exactly the remaining pile once.
        let mut giver = stone;
        giver.stock = 10.0;
        assert_eq!(giveable(&giver, 10.0, Urgency::Slipping, &cfg), 9);
    }

    /// **A kit only the warriors want is an army-gear ask**; one a build or a mixed crew wants is not.
    #[test]
    fn a_kit_only_warriors_want_is_army_gear() {
        let cfg = cfg();
        let mut clubs = kit(0.0, 6.0, 0.0);
        clubs.good = "clubs".to_string();
        clubs.army_hands = 6.0;
        assert_eq!(
            forecast_good(clubs.clone(), &cfg).purpose,
            Purpose::ArmyGear
        );
        // Warriors and workers both want it: work gear.
        clubs.army_hands = 2.0;
        assert_eq!(
            forecast_good(clubs.clone(), &cfg).purpose,
            Purpose::WorkGear
        );
        // A build's hands win over an army that is not the whole want.
        clubs.army_hands = 0.0;
        clubs.build_hands = 6.0;
        assert_eq!(forecast_good(clubs, &cfg).purpose, Purpose::Build);
        // Nothing short: no purpose to speak of.
        let mut held = kit(6.0, 6.0, 0.0);
        held.army_hands = 6.0;
        assert_eq!(forecast_good(held, &cfg).purpose, Purpose::WorkGear);
    }

    /// **A BENCH TOOL STAYS WITH ITS BAND**: nothing of it is giveable at any urgency, leader or not.
    #[test]
    fn a_bench_tool_is_never_giveable() {
        for leader in [true, false] {
            let tool = GoodInputs {
                good: "bone_awl".to_string(),
                group: GoodGroup::Kit,
                stock: 5.0,
                has_leader: leader,
                goal_units: leader.then_some(0.0),
                bench_tool: true,
                ..GoodInputs::default()
            };
            let gear = GoodInputs {
                bench_tool: false,
                ..tool.clone()
            };
            for urgency in [Urgency::Routine, Urgency::Slipping, Urgency::Hungry] {
                assert_eq!(giveable(&tool, 5.0, urgency, &cfg()), 0);
                assert!(
                    giveable(&gear, 5.0, urgency, &cfg()) > 0,
                    "liveness: the same stock of gear is giveable"
                );
            }
        }
    }
}
