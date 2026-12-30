//! ⛔ **THE SIM STAFFS EVERY SOURCE FROM THE PLAYER'S FLOOR** (#871, `docs/plan_labor_at_scale.md`
//! "Decided").
//!
//! The player states the **source**, its **floor**, its **kit** and an optional **Max**; this module
//! decides the **crew**, every turn, with no smoothing. The hands are handed out by ONE function,
//! [`deal_closest_first`] (`staff_band` is its pure entry): **closest site first, each site fully
//! funded, and "full" is the STEADY crew**.
//!
//! 0. **Ahead of the list** - a lone band's scouts come off the top of the whole pool and shelf
//!    (kitted, then bare); a tribe member's scouts and its levy rows are dealt from the levy budget.
//! 1. **The band's own sites**, ordered by the player's priority group (High to Low), then by tier
//!    ([`tier_of`]), then by hex distance from camp (nearest first), then by row index. Each site is
//!    funded ([`fund_site`]) with every hand it can use before the next gets one, so when the hands
//!    run out the farther sites get nothing. **A food site (a forage or hunt row) is dealt WHOLE: the
//!    crafters of the kit its steady crew lacks ([`deal_gear_slices`], from the bench orders making that
//!    kit), then its steady crew** - the keepers, then kitted heads while the shelf arms one, then bare
//!    heads where a bare hand takes something, up to [`steady_heads`] (the hold crew struck as if every
//!    head held the kit, under the player's Max; a row the player set below Best is
//!    funded to [`drawdown_heads`] instead). The tiers, in the order they are dealt:
//!    - **not short of food**: the worked sites (food sites with their kit, stores, improvements and the
//!      bench orders kitting no food site, at camp), then **builds**, each to its builder cap, then the
//!      **new food sites** (a food row the chief lists that had no crew and no party last turn and holds
//!      no build);
//!    - **short of food**: the worked food sites, then the new food sites, then everything else (stores,
//!      non-food bench orders), then the builds;
//!
//! Whatever is left is idle. The Max caps every site: nothing puts a row's total above it. A crew is
//! sized `ceil(keep_hands + gather hands)`, rounded ONCE: the keeper keeps first and gathers with
//! what is left, so the fraction of a hand of keeping rides inside a gatherer's head.
//!
//! # Builds join the deal (#872)
//!
//! A declared build is a **build input** beside the row inputs (`StaffRowInput::is_build`), staffed
//! from the same pool and shelf: a site in the builds tier, funded to its cap (the rung's
//! `max_builders`). A bare-handed builder always contributes, and a
//! build that cannot progress has a cap of nothing and takes nobody. Levy builds keep the levy
//! step's own deal.
//!
//! # Two halves, so the deal can be tested without a world
//!
//! [`staff_band`] is a pure function over [`StaffRowInput`]s — every web's arithmetic arrives as a
//! closure (`hands`: the take hands that reach a target take with the first `k` of them armed) so the
//! deal is one algorithm for forage, hunt and extraction alike. [`staff_rows`] builds those
//! inputs from the world through the **same** primitives the walk takes with
//! ([`crate::take_claims::ClaimSources`], `forage_crew_take_room`, `CrewCurve`,
//! `deposit_crew_needed`, `KitCoverage::hands_to_reach`), and is callable from the turn and from a
//! command handler alike, which is how the snapshot shows the new crew the moment the player acts.
//!
//! # What is deliberately approximate
//!
//! - **Gear reserved for the standing pools and for site keeping** is not known at staffing time
//!   (it is settled later in the same turn), so the ledger is the band's whole live stock.
//! - **A source two bands work** sizes each band's keepers against the whole bill, not its crew
//!   share ([`crate::systems`] `SiteCrews`): the share is a function of the crews being decided.

use std::collections::BTreeMap;
use std::sync::Arc;

use glam::UVec2;

use crate::components::{
    BandEquipment, BandId, BuildCrew, BuildSource, LaborAllocation, LaborTarget, SourcePriority,
    StaffedCrew,
};
use crate::equipment_config::{KitChoice, KitCoverage, Quarry};
use crate::fauna::PartyResolution;
use crate::take_claims::{declared_on, planned_keep_hands, ClaimSources};

/// **HOW FAR ABOVE THE PEAK REGROWTH A CREW MUST TAKE TO DRAW A STOCK DOWN** — a relative margin,
/// because the target is *strictly* above the largest one-turn regrowth between the floor and
/// today's stock: a crew that takes exactly the peak holds the stock where it is. The client's
/// `crew_that_reaches` reaches the same place with `floor(peak ÷ per_worker) + 1` hands.
pub const REACH_STRICTLY_ABOVE_PEAK: f32 = 0.001;

/// **NO TAKE IS WANTED** — a source with nothing workable above its floor, a tile improvement or a
/// road pool (keepers only).
const NO_TAKE_WANTED: f32 = 0.0;

/// **NOBODY** — the empty crew.
const NOBODY: u32 = 0;
/// One head armed: the smallest party the beaters can work beside.
const ONE_ARMED_HEAD: u32 = 1;
/// The smallest crew a hunt row's curve is asked about: one hand.
const MIN_CURVE_WORKERS: u32 = 1;
/// The escapement floor of an unbounded room: nothing is held back, so the room does not clamp.
const NO_FLOOR: f32 = 0.0;

/// **ANY TAKE AT ALL NEEDS A HAND** - a source bounded by neither carry nor reach (a pen is a
/// larder, its engagement unbounded) reports no crew for a target, but nothing is taken by nobody.
const AT_LEAST_ONE_HAND: u32 = 1;

/// **NO HANDS** - the empty fractional crew.
const NO_HANDS: f32 = 0.0;

/// What the reach pass is aiming at on one row.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ReachTarget {
    /// Nothing to draw down — the row is below its floor, or keeps and takes nothing.
    Nothing,
    /// Draw the stock down at this take per turn (already strictly above the peak regrowth).
    Take(f32),
    /// A hand-crewed mined seam with no regrowth: there is no regrowth to out-take, so the target is
    /// the player's Max in heads - this many **take hands**. (A leader's keep-on-hand order sizes a
    /// mined seam by its deficit instead.)
    Heads(u32),
}

/// A hunt row's sustained take and the hands closure that reaches it with no room bound
/// ([`StaffRowInput::sustained`]).
pub struct SustainedTake<'a> {
    /// The regrowth at the floor, in biomass a turn.
    pub take: f32,
    /// [`StaffRowInput::hands`] with the room bound lifted.
    pub hands: Box<dyn Fn(f32, u32) -> Option<f32> + 'a>,
}

/// One staffed row, as the deal sees it.
pub struct StaffRowInput<'a> {
    /// The player's rank for the row ([`SourcePriority`]) — the order the deal serves rows in.
    pub priority: SourcePriority,
    /// The player's Max: the most heads the sim may put on the row. `None` is no max.
    pub max: Option<u32>,
    /// **The keeping hands the row owes its site, FRACTIONAL** - the turn's keeping takes exactly this
    /// much of the crew's work and the rest gathers, so the deal rounds `keep_hands + gather hands`
    /// once rather than ceiling the keeping and the gathering apart.
    pub keep_hands: f32,
    /// `T_hold` — the take per turn that holds the source at its floor (what regrows there).
    pub hold_take: f32,
    /// `T_reach` — the take a row set below Best, or a hand-crewed seam (`ReachTarget::Heads`), aims at.
    pub reach: ReachTarget,
    /// **THE USEFUL TAKE** - the room above the floor (clear-it-now): the take past which more hands
    /// add nothing. A row set below Best (`draws_down`) is funded to the crew that reaches it.
    pub useful_take: f32,
    /// The kit's items the band can still arm with, each with the people one unit arms.
    pub kit_items: Vec<(Arc<str>, u32)>,
    /// **The take hands that reach `target` take per turn when the first `k` of them are armed**
    /// and the rest bare. `None` where no such crew reaches it at all (a party that cannot wound the
    /// quarry). Fractional — the deal rounds once.
    pub hands: Box<dyn Fn(f32, u32) -> Option<f32> + 'a>,
    /// Whether an unarmed hand adds anything to the row's take (forage: a bare rate above nothing;
    /// hunt: a bare hunter can wound the quarry).
    pub bare_can_work: bool,
    /// Hex distance from camp to the row's site (a hunt row's herd at its current tile); Roadwork
    /// has no single site and reads 0. Orders the heads of a priority group, nearest first.
    pub distance: u32,
    /// **This input is a declared BUILD, not a source row** (#872). Its `max` is the most builders
    /// it can take (zero when it cannot progress), its `keepers` and takes are nothing, and a bare
    /// hand always contributes.
    pub is_build: bool,
    /// **This input is a crafting-bench ORDER** (#873): a site at camp (distance 0) in the deal's first
    /// tier, ahead of the group's steady crews, with no hold crew. Its `max` is the order's crew cap, its
    /// kit is the bench tool (one unit arms one crafter) and a bare hand works only where the
    /// material has a `hand_working` rate.
    pub is_bench: bool,
    /// **A BENCH ORDER ONLY SPARE HANDS MAY WORK** ([`crate::components::BenchOrder::is_spare_hands_only`]): dealt after every
    /// other site, from the hands left over, never ahead of one.
    pub spare_hands_only: bool,
    /// A build whose rung asks for no tool: every builder counts as kitted.
    pub kitless: bool,
    /// The tile the row's or build's hands stand on, when it is tile-bound.
    pub tile: Option<UVec2>,
    /// **THE ROW'S TAKE HANDS ARRIVE AS A WHOLE CREW** (a hunt: haul, reach and fight terms are each
    /// ceiled by [`crate::fauna::CrewCurve`]). Such a crew's last head has slack by
    /// construction, so the fraction of a hand of keeping rides in it exactly as it rides in a
    /// fractional gatherer's head: only the whole keepers add heads.
    pub whole_hands: bool,
    /// **THE SUSTAINED TAKE A HOLD CREW IS SIZED ON, where it is not the room.** A hunt row's hold
    /// crew takes the regrowth at the floor every turn, which can be more than the stock above the
    /// floor this turn (`hold_take` is bounded by that room). The keeping's fit in a hunter's slack
    /// is asked against this take with the room bound lifted, so a hand whose leftover reach cannot
    /// take the regrowth is not counted as holding it. `None` for every row that sizes on its own
    /// `hold_take`.
    pub sustained: Option<SustainedTake<'a>>,
    /// **A LEVY ROW OF THE BAND'S TRIBE** (#862): dealt in the levy step, ahead of the band's own sites,
    /// from the levy budget.
    pub levy: bool,
    /// **A NEW FOOD SITE** - a food row the chief lists that had no crew and no party last turn (and holds no
    /// build): the deal's last tier, dealt after the steady crews and the builds (before the builds while the
    /// band is short of food).
    pub new_site: bool,
    /// **A FOOD SITE** - a forage or hunt row: its slot in the deal carries the crafters of the kit its steady crew
    /// lacks ([`deal_gear_slices`]), then its steady crew.
    pub food_site: bool,
    /// **EVERY ITEM OF THE ROW'S KIT, live or not**, each with the people one unit arms: what the row's steady crew
    /// would want armed, which the lack of is the gear its slot's crafters make. Empty on a bench order and a build.
    pub kit_wants: Vec<(Arc<str>, u32)>,
    /// **WHAT A BENCH ORDER MAKES** (equipment item ids): the items whose lack at a food site the order's crafters
    /// are dealt for, in that site's slot. Empty on every row that is not a bench order.
    pub gear_makes: Vec<Arc<str>>,
    /// A bench order's `crafters_per_item`: the crafters one missing unit of its item takes.
    pub crafters_per_item: u32,
    /// **THE PLAYER SET THIS ROW'S FLOOR BELOW BEST** (Deplete, Eradicate, a lower floor): its full crew is the
    /// one that draws the stock down to that floor ([`drawdown_heads`]), not the steady crew. Never set on a chief's
    /// row, which is never worked below Best.
    pub draws_down: bool,
}

/// What the deal decided for one row, in the order the inputs came.
pub type RowStaffing = StaffedCrew;

/// The most heads a row may hold, given its Max.
fn cap_of(row: &StaffRowInput<'_>) -> u32 {
    row.max.unwrap_or(u32::MAX)
}

/// Whole units of `item` a row holding `heads` kitted heads has consumed.
pub(crate) fn units_for(heads: u32, people_per_unit: u32) -> u32 {
    heads.div_ceil(people_per_unit.max(1))
}

/// **THE MOST KITTED HEADS THE ROW COULD HOLD** — the heads it holds already plus what the units
/// still on the shelf arm, the scarcest item deciding (a kit is claimed whole).
fn kitted_capacity(row: &StaffRowInput<'_>, held: u32, shelf: &BTreeMap<Arc<str>, u32>) -> u32 {
    if row.kitless {
        return u32::MAX;
    }
    row.kit_items
        .iter()
        .map(|(item, people)| {
            let consumed = units_for(held, *people);
            let left = shelf.get(item).copied().unwrap_or(NOBODY);
            (consumed + left).saturating_mul((*people).max(1))
        })
        .min()
        .unwrap_or(NOBODY)
}

/// Move a row from `held` to `target` kitted heads, taking the difference off the shelf.
fn arm(row: &StaffRowInput<'_>, held: u32, target: u32, shelf: &mut BTreeMap<Arc<str>, u32>) {
    for (item, people) in &row.kit_items {
        let delta = units_for(target, *people).saturating_sub(units_for(held, *people));
        if let Some(units) = shelf.get_mut(item) {
            *units = units.saturating_sub(delta);
        }
    }
}

/// **The take hands, fractional,** that reach `target` with `armed` of them kitted; nothing where no
/// take is wanted or no crew reaches it.
fn gather_hands(row: &StaffRowInput<'_>, target: f32, armed: u32) -> f32 {
    if target <= NO_TAKE_WANTED {
        return NO_HANDS;
    }
    // A source bounded by neither carry nor reach reports no crew for a target, but nothing is taken
    // by nobody: a wanted take is at least one hand.
    (row.hands)(target, armed).map_or(NO_HANDS, |hands| {
        if hands > NO_HANDS {
            hands
        } else {
            AT_LEAST_ONE_HAND as f32
        }
    })
}

/// **THE WHOLE-HEAD KEEPERS OF A ROW** - the heads whose turn is entirely keeping.
fn whole_keepers(row: &StaffRowInput<'_>) -> u32 {
    row.keep_hands.max(NO_HANDS).floor() as u32
}

/// Whether the keeping leaves a fraction of a hand over, which rides inside a gatherer's head.
fn keeps_a_fraction(row: &StaffRowInput<'_>) -> bool {
    row.keep_hands > whole_keepers(row) as f32
}

/// **A ROW THAT HOLDS A TAKE** carries the keeping's fractional remainder in a gatherer's head; a row
/// with no hold take (a tile or band improvement, a source at its floor) gives that remainder a
/// keeper's head of its own so the improvement is still kept.
fn remainder_rides_with_a_gatherer(row: &StaffRowInput<'_>) -> bool {
    row.hold_take > NO_TAKE_WANTED
}

/// **WHETHER THE KEEPING'S FRACTION OF A HAND RIDES INSIDE A GATHERER'S HEAD**: the crew less the fraction still reaches
/// `target`, asked of a given hands closure.
fn keeping_fraction_fits_by(
    hands: &dyn Fn(f32, u32) -> Option<f32>,
    crew: f32,
    fraction: f32,
    target: f32,
    armed: u32,
) -> bool {
    fraction <= NO_HANDS || {
        let working = crew - fraction;
        working > NO_HANDS && hands(target * crew / working, armed).is_none_or(|need| need <= crew)
    }
}

fn crew_heads(row: &StaffRowInput<'_>, gather: f32, target: f32, armed: u32) -> u32 {
    crew_heads_by(row, gather, target, armed, &*row.hands)
}

/// [`crew_heads`] with the keeping's fit asked of `fit_hands`.
fn crew_heads_by(
    row: &StaffRowInput<'_>,
    gather: f32,
    target: f32,
    armed: u32,
    fit_hands: &dyn Fn(f32, u32) -> Option<f32>,
) -> u32 {
    if row.whole_hands && gather > NO_HANDS {
        let whole = whole_keepers(row);
        let crew = gather.ceil();
        let fraction = row.keep_hands.max(NO_HANDS) - whole as f32;
        let fits = keeping_fraction_fits_by(fit_hands, crew, fraction, target, armed);
        return whole + crew as u32 + u32::from(!fits);
    }
    (row.keep_hands.max(NO_HANDS) + gather).ceil() as u32
}

/// **THE BUDGET THE CHIEF'S FOOD LISTING DEALS FROM**: the pool less the scouts, less every row's keepers, less the
/// hands of the `older_jobs` ahead of the one asking (the listing passes what the jobs older than a candidate take).
pub fn deal_budget(pool: u32, scouts: u32, keepers: u32, older_jobs: u32) -> u32 {
    pool.saturating_sub(scouts)
        .saturating_sub(keepers)
        .saturating_sub(older_jobs)
}

/// **A ROW'S FULL PRICE IN CREWS' GEAR** - the one arithmetic the chief's food listing and the offer gate's listing both
/// read: for a crew of `heads`, the units each kit item wants (`people` heads per unit), the units the
/// shelf arms (`shelf_left` of the item) and the crafters the rest cost (`crafters_per_item`). The row's total price is
/// `heads + crafters`. Reads the shelf; the caller draws down what was [`FoodRowPrice::armed`].
pub struct FoodRowPrice {
    /// Units of each kit item the shelf arms.
    pub armed: Vec<(Arc<str>, u32)>,
    /// The units of each such item the crew lacks beyond the shelf: the order the chief queues for it.
    pub lack_units: Vec<(Arc<str>, u32)>,
    /// Crafters the unarmed units cost.
    pub crafters: u32,
}

/// See [`FoodRowPrice`].
pub fn price_food_row(
    heads: u32,
    kit_wants: &[(Arc<str>, u32)],
    shelf_left: &dyn Fn(&Arc<str>) -> u32,
    crafters_per_item: &dyn Fn(&Arc<str>) -> u32,
) -> FoodRowPrice {
    let mut price = FoodRowPrice {
        armed: Vec::new(),
        lack_units: Vec::new(),
        crafters: NOBODY,
    };
    for (item, people) in kit_wants {
        let wanted = units_for(heads, *people);
        let armed = wanted.min(shelf_left(item));
        let crafters = crafters_per_item(item).saturating_mul(wanted - armed);
        if crafters > NOBODY {
            price.lack_units.push((Arc::clone(item), wanted - armed));
        }
        price.armed.push((Arc::clone(item), armed));
        price.crafters = price.crafters.saturating_add(crafters);
    }
    price
}

/// The crew that holds the source at its floor, keepers included. A row with a sustained take (a
/// hunt) is sized on it: the hands that take the regrowth at the floor, the keeping's fraction
/// riding in a hunter's slack only where the slack reaches that regrowth.
fn hold_heads(row: &StaffRowInput<'_>, armed: u32) -> u32 {
    let heads = match &row.sustained {
        Some(sustained) if sustained.take > row.hold_take => {
            let gather = (sustained.hands)(sustained.take, armed).map_or(NO_HANDS, f32::ceil);
            crew_heads_by(row, gather, sustained.take, armed, &*sustained.hands)
        }
        _ => crew_heads(
            row,
            gather_hands(row, row.hold_take, armed),
            row.hold_take,
            armed,
        ),
    };
    if row.hold_take > NO_TAKE_WANTED {
        heads.max(AT_LEAST_ONE_HAND)
    } else {
        heads
    }
}

/// The take hands the reach target needs.
fn reach_gather(row: &StaffRowInput<'_>, armed: u32) -> f32 {
    match row.reach {
        ReachTarget::Nothing => NO_HANDS,
        ReachTarget::Take(target) => gather_hands(row, target, armed),
        ReachTarget::Heads(heads) => heads as f32,
    }
}

/// The take the reach target aims at, where it is a take (a `Heads` reach is whole heads, not a take).
fn reach_take(row: &StaffRowInput<'_>) -> f32 {
    match row.reach {
        ReachTarget::Take(target) => target,
        ReachTarget::Nothing | ReachTarget::Heads(_) => NO_TAKE_WANTED,
    }
}

/// **The crew that draws the stock down to the row's floor** (the take past which more hands add nothing: the room above
/// the floor), keepers included, never under the hold crew.
fn drawdown_heads(row: &StaffRowInput<'_>, armed: u32) -> u32 {
    let hold = gather_hands(row, row.hold_take, armed);
    let room = match row.reach {
        ReachTarget::Heads(heads) => heads as f32,
        ReachTarget::Nothing | ReachTarget::Take(_) => gather_hands(row, row.useful_take, armed),
    };
    crew_heads(
        row,
        room.max(reach_gather(row, armed)).max(hold),
        row.useful_take.max(reach_take(row)).max(row.hold_take),
        armed,
    )
    .max(hold_heads(row, armed))
}

/// **THE CREW A SITE IS FUNDED TO**: at Best or higher the steady crew - the hold crew struck as if every head
/// held the row's kit ([`hold_heads`] over [`EVERY_HEAD_ARMED`]), keepers included, no extra hands to draw the stock
/// down. A row the player set below Best (`draws_down`) is funded to the crew that draws the stock down to its floor,
/// struck the same way (kitted). A head that is bare does not grow the crew.
fn steady_heads(row: &StaffRowInput<'_>) -> u32 {
    let hold = if row.draws_down {
        drawdown_heads(row, EVERY_HEAD_ARMED)
    } else {
        hold_heads(row, EVERY_HEAD_ARMED)
    };
    match row.reach {
        // A hand-crewed seam's count is the player's own crew, not a draw-down target.
        ReachTarget::Heads(heads) => hold.max(crew_heads(
            row,
            heads as f32,
            row.hold_take,
            EVERY_HEAD_ARMED,
        )),
        ReachTarget::Nothing | ReachTarget::Take(_) => hold,
    }
}

/// Tiers of the hand-out within a priority group (see [`deal_closest_first`]); the order of the numbers is
/// the order of the deal. A band that is not short of food deals its worked sites (a food site carrying its kit's
/// crafters, the stores, the bench orders that kit no food site), then its builds, then its new food sites.
const TIER_STEADY: u8 = 0;
const TIER_BUILD: u8 = 1;
const TIER_NEW_FOOD: u8 = 2;
/// A band short of food deals its food sites whole - the worked ones, then the new ones - before anything else.
const TIER_SHORT_WORKED_FOOD: u8 = 0;
const TIER_SHORT_NEW_FOOD: u8 = 1;
/// ... then the stores and the bench orders that kit no food site, then the builds.
const TIER_SHORT_OTHER: u8 = 2;
const TIER_SHORT_BUILD: u8 = 3;

/// **THE TIER OF A SITE** within its priority group (see the constants above).
fn tier_of(row: &StaffRowInput<'_>, food_short: bool) -> u8 {
    if food_short {
        if is_a_build(row) {
            TIER_SHORT_BUILD
        } else if row.new_site {
            TIER_SHORT_NEW_FOOD
        } else if row.food_site && !row.is_bench {
            TIER_SHORT_WORKED_FOOD
        } else {
            TIER_SHORT_OTHER
        }
    } else if is_a_build(row) {
        TIER_BUILD
    } else if row.new_site {
        TIER_NEW_FOOD
    } else {
        TIER_STEADY
    }
}

/// The builds' tier for a band that is, or is not, short of food.
fn build_tier_of(food_short: bool) -> u8 {
    if food_short {
        TIER_SHORT_BUILD
    } else {
        TIER_BUILD
    }
}

/// The tier of a bench order's own remainder (what is left of its crew after the food sites' slots took theirs).
fn bench_tier_of(food_short: bool) -> u8 {
    if food_short {
        TIER_SHORT_OTHER
    } else {
        TIER_STEADY
    }
}

/// **THE DEAL** — see the module doc. `pool` is the hands the sim may staff;
/// `shelf` the band's live units per item (taken off as rows are armed).
pub fn staff_band(
    rows: &[StaffRowInput<'_>],
    pool: u32,
    shelf: &mut BTreeMap<Arc<str>, u32>,
) -> Vec<RowStaffing> {
    staff_passes(rows, pool, shelf)
}

/// [`staff_band`] for a band `food_short` of food: its new food sites are dealt before its builds.
pub fn staff_band_short_of_food(
    rows: &[StaffRowInput<'_>],
    pool: u32,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    food_short: bool,
) -> Vec<RowStaffing> {
    deal_closest_first(rows, pool, shelf, &ScoutPlan::default(), food_short).out
}

/// **THE BAND'S SCOUTING RANGE AS THE DEAL SEES IT** (#875) - the tiles past the local range the
/// player asked to see, what one scout of each kind adds, and the wayfinding items a kitted scout
/// is armed with. Plain values, like [`StaffRowInput`]: the world half resolves them
/// ([`scout_plan`]).
#[derive(Debug, Clone, Default)]
pub struct ScoutPlan {
    /// **A tribe member's levy** (#862): the budget its tribe may take from the band's free hands.
    /// `Some` for every band in a tribe - its scouts and its levy rows are dealt ahead of the band's
    /// own sites, from the budget - and `None` for a band in no tribe (scouts off the top of the pool, no levy rows).
    pub levy: Option<LevyPlan>,
    /// **The share of the tribe's scouting edge this band covers** (`UNSTRETCHED` for a band in no
    /// tribe): the stretch needs `stretch x range` scout-tiles and the reach the crew buys is
    /// divided by it. `0` = no scouts.
    pub stretch: f32,
    /// Tiles past the local range the band should see. `0` = no scouts.
    pub range: u32,
    /// Tiles one **kitted** scout adds (the scout row's kit at its equipped vantage tier).
    pub kitted_tiles: u32,
    /// Tiles one **bare** scout adds (the bare vantage tier).
    pub bare_tiles: u32,
    /// The scout row's kit items the band can still arm with, each with the people one unit arms.
    /// Empty for kit `none`, so no scout is kitted.
    pub kit_items: Vec<(Arc<str>, u32)>,
}

/// **A TRIBE'S LEVY ON ONE MEMBER BAND** (#862): the budget is `floor(share x factor x hands_left)`
/// where `hands_left` is the whole pool - at least one head while `share > 0` and a hand is
/// left. `share` is the tribe's ceiling, `factor` the share of its orders the tribe leader's reach
/// carries to this member ([`crate::leadership::tribe_orders_carried_out_for_member`]).
#[derive(Debug, Clone, PartialEq)]
pub struct LevyPlan {
    pub share: f64,
    pub factor: f64,
    /// The builds the tribe levies the band for: a road work's tile (a road has no labor row to say
    /// so) and a tile work's levied rungs. A declared build that passes
    /// [`crate::tribe_levy::build_is_levied`] is dealt in the levy step; any other is the band's own.
    pub builds: crate::tribe_levy::LeviedBuilds,
}

impl LevyPlan {
    /// Whether a declared build is the tribe's levy build.
    pub fn levies_build(&self, allocation: &LaborAllocation, source: &BuildSource) -> bool {
        crate::tribe_levy::build_is_levied(&self.builds, allocation, source)
    }
}

/// The levy budget: `floor(share x factor x hands_left)`, at least one head while the ceiling allows
/// any and a hand is left, never more than the hands left.
pub fn levy_budget(share: f64, factor: f64, hands_left: u32) -> u32 {
    if share <= NO_SHARE || hands_left == NOBODY {
        return NOBODY;
    }
    ((share * factor * f64::from(hands_left)).floor() as u32)
        .max(AT_LEAST_ONE_HAND)
        .min(hands_left)
}

/// A ceiling that takes nothing.
const NO_SHARE: f64 = 0.0;

/// **WHO THE SCOUT STEP PLACED AND HOW FAR THEY REACH** - the Scout row's crew and the tiles past
/// the local range its heads see.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ScoutCrew {
    pub kitted: u32,
    pub bare: u32,
    /// `kitted x kitted_tiles + bare x bare_tiles`: every tile the crew's sight covers, which can
    /// pass the range when the last scout's sight overshoots it.
    pub reach: u32,
}

impl ScoutCrew {
    /// Every scout placed.
    pub fn total(&self) -> u32 {
        self.kitted + self.bare
    }
}

/// **THE SCOUT STEP** - kitted scouts first (the shelf can arm them, up to the heads the range
/// needs at the kitted tier), then bare ones for what is left of the range, each out of the pool
/// that remains. A tier that rounds to no tiles contributes nobody, so the step cannot loop on it.
fn deal_scouts(
    plan: &ScoutPlan,
    pool_left: &mut u32,
    budget: Option<&mut u32>,
    shelf: &mut BTreeMap<Arc<str>, u32>,
) -> ScoutCrew {
    // A member enclosed by the others (stretch 0) watches no edge of its own: no scouts.
    if plan.range == NOBODY || plan.stretch <= NO_STRETCH {
        return ScoutCrew::default();
    }
    let allowed = budget.as_deref().copied().unwrap_or(u32::MAX);
    // The stretch needs `stretch x range` scout-tiles (a lone band's `1.0` is the range itself).
    let needed = scout_tiles_needed(plan.stretch, plan.range);
    let arming = scout_arming_input(plan);
    let (kitted, bare) = place_scouts(
        needed,
        plan.kitted_tiles,
        plan.bare_tiles,
        kitted_capacity(&arming, NOBODY, shelf).min(*pool_left),
        (*pool_left).min(allowed),
    );
    arm(&arming, NOBODY, kitted, shelf);
    *pool_left -= kitted + bare;
    if let Some(budget) = budget {
        *budget -= kitted + bare;
    }
    let seen = kitted
        .saturating_mul(plan.kitted_tiles)
        .saturating_add(bare.saturating_mul(plan.bare_tiles));
    ScoutCrew {
        kitted,
        bare,
        reach: scouting_reach_of(seen, needed, plan.range, plan.stretch),
    }
}

/// The scout-tiles a stretch of the tribe's edge needs: `ceil(stretch x range)`.
pub fn scout_tiles_needed(stretch: f32, range: u32) -> u32 {
    (stretch * range as f32).ceil() as u32
}

/// **THE ONE RULE FOR HOW MANY SCOUTS TO PLACE TOWARD `needed` SCOUT-TILES**: kitted heads first
/// (`min(kitted_limit, ceil(needed / kitted_tiles), heads_limit)`), then bare for what is left, all
/// within `heads_limit`. A tier that adds no tiles contributes nobody. The band's own stretch
/// ([`deal_scouts`]) and the scouts a member lends toward another's side
/// ([`crate::tribe_levy::apply_scout_lending`]) both place through it. Returns `(kitted, bare)`.
pub fn place_scouts(
    needed: u32,
    kitted_tiles: u32,
    bare_tiles: u32,
    kitted_limit: u32,
    heads_limit: u32,
) -> (u32, u32) {
    let kitted_wanted = if kitted_tiles == NOBODY {
        NOBODY
    } else {
        needed.div_ceil(kitted_tiles)
    };
    let kitted = kitted_limit.min(kitted_wanted).min(heads_limit);
    let still_to_reach = needed.saturating_sub(kitted.saturating_mul(kitted_tiles));
    let bare_wanted = if bare_tiles == NOBODY {
        NOBODY
    } else {
        still_to_reach.div_ceil(bare_tiles)
    };
    (kitted, bare_wanted.min(heads_limit - kitted))
}

/// **THE REACH `seen` SCOUT-TILES BUY A STRETCH THAT NEEDS `needed`**: at or past `needed` the reach
/// is the range plus the raw surplus (a lone band's overshoot); short of it, the scout-tiles spread
/// over the share of the edge (always under the range, so the two meet). `0` with no range or a
/// stretch that covers none of the edge.
pub fn scouting_reach_of(seen: u32, needed: u32, range: u32, stretch: f32) -> u32 {
    if range == NOBODY || stretch <= NO_STRETCH {
        return NOBODY;
    }
    if seen >= needed {
        range + (seen - needed)
    } else {
        (seen as f32 / stretch).floor() as u32
    }
}

/// A stretch that covers none of the tribe's edge.
const NO_STRETCH: f32 = 0.0;

/// The scout row seen as an input that only arms: `kitted_capacity` and `arm` read nothing else.
fn scout_arming_input(plan: &ScoutPlan) -> StaffRowInput<'static> {
    StaffRowInput {
        new_site: false,
        food_site: false,
        kit_wants: Vec::new(),
        gear_makes: Vec::new(),
        crafters_per_item: NOBODY,
        draws_down: false,
        priority: SourcePriority::default(),
        max: None,
        keep_hands: NO_HANDS,
        hold_take: NO_TAKE_WANTED,
        reach: ReachTarget::Nothing,
        useful_take: NO_TAKE_WANTED,
        kit_items: plan.kit_items.clone(),
        hands: Box::new(|_, _| Some(0.0)),
        bare_can_work: false,
        distance: NOBODY,
        is_build: false,
        is_bench: false,
        spare_hands_only: false,
        kitless: false,
        tile: None,
        whole_hands: false,
        sustained: None,
        levy: false,
    }
}

/// A declared build (a bench order joins the deal like a build but is not one).
fn is_a_build(row: &StaffRowInput<'_>) -> bool {
    row.is_build && !row.is_bench
}

/// [`staff_band`] with no scouts, no levy and a band that is not short of food.
fn staff_passes(
    rows: &[StaffRowInput<'_>],
    pool: u32,
    shelf: &mut BTreeMap<Arc<str>, u32>,
) -> Vec<RowStaffing> {
    deal_closest_first(rows, pool, shelf, &ScoutPlan::default(), false).out
}

/// **WHAT THE DEAL GAVE** each input, the scouts and what is left of the levy budget.
struct Dealt {
    out: Vec<RowStaffing>,
    scout: ScoutCrew,
    /// What is left of the levy budget (0 with no levy).
    levy_left: u32,
}

/// **CLOSEST SITE FIRST, EACH FULLY FUNDED - THE ONE DEAL OF THE BAND'S HANDS.** Every staffed thing
/// the band does is a work site (a forage / hunt / extract / tile row, a build's builders, a bench
/// order's crafters). The sites are ordered by the player's priority group (High to Low), then by
/// tier ([`tier_of`]: the bench, the steady crews, the builds, the new food sites - the last two swapped while the band
/// is short of food), then by hex distance from camp (a bench order and a band-kind build stand at camp: distance 0),
/// then by row; each is funded with every hand it can use before the next gets one:
///
/// - **a source row**: its keepers, then kitted heads while the shelf arms one, then bare heads
///   where a bare hand takes something, up to its steady crew ([`steady_heads`]) under its Max;
/// - **a build**: kitted builders then bare, up to its builder cap (a build that cannot progress has
///   a cap of nothing and takes nobody, so the next site is funded);
/// - **a bench order**: kitted crafters then bare, up to its crew cap.
///
/// When the hands run out the farther sites get nothing. Scouts and the tribe's levy are not
/// sites: they are dealt ahead of the list.
fn deal_closest_first(
    rows: &[StaffRowInput<'_>],
    pool: u32,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    scouts: &ScoutPlan,
    food_short: bool,
) -> Dealt {
    let mut order: Vec<usize> = (0..rows.len()).collect();
    order.sort_by_key(|&i| {
        (
            std::cmp::Reverse(rows[i].priority),
            tier_of(&rows[i], food_short),
            rows[i].distance,
            // At camp a bench order's remainder is dealt before the sites standing on the camp hex.
            !rows[i].is_bench,
            i,
        )
    });

    let mut out: Vec<RowStaffing> = vec![StaffedCrew::default(); rows.len()];
    // ## What each row would aim at ignoring the pool and the other rows - published after the Max.
    for &i in &order {
        let row = &rows[i];
        let steady = steady_heads(row).min(cap_of(row));
        out[i].hold_crew = steady;
        out[i].reach_crew = steady;
        out[i].useful_crew = steady;
    }
    let mut ledger = Ledger {
        levy: rows.iter().map(|row| row.levy).collect(),
        levy_budget: NOBODY,
        out,
        pool_left: pool,
        cap_left: rows.iter().map(cap_of).collect(),
    };

    // ## Ahead of the list: a lone band's scouts come off the top of the whole pool; a tribe
    // member's scouts and levy rows are dealt from the tribe's budget, struck over the whole pool.
    let scout_crew;
    match &scouts.levy {
        None => scout_crew = deal_scouts(scouts, &mut ledger.pool_left, None, shelf),
        Some(plan) => {
            ledger.levy_budget = levy_budget(plan.share, plan.factor, ledger.pool_left);
            let mut budget = ledger.levy_budget;
            scout_crew = deal_scouts(scouts, &mut ledger.pool_left, Some(&mut budget), shelf);
            ledger.levy_budget = budget;
            for &i in order.iter().filter(|&&i| rows[i].levy) {
                fund_site(rows, &mut ledger, shelf, i);
            }
        }
    }
    // ## The list: the band's own sites, closest first, each in full.
    // The crafters of each bench order the food sites' kit lacks are reserved for those sites' slots; the rest of an
    // order's crew (it kits no food site) is a site of its own at camp.
    let mut reserved = reserve_site_gear(rows, &order, &ledger.out, shelf);
    for &i in order.iter().filter(|&&i| !rows[i].levy) {
        let row = &rows[i];
        if row.is_bench {
            // A spare-only order waits for the end of the deal (below); the crafters a food site's missing kit
            // reserved on it are still dealt in that site's slot, as for any bench order.
            if !row.spare_hands_only {
                let own = ledger.cap_left[i].saturating_sub(reserved[i]);
                fund_crafting_heads(rows, &mut ledger, shelf, i, own);
            }
            continue;
        }
        // A food site is dealt WHOLE: the crafters of the kit its steady crew lacks, then the steady crew.
        if row.food_site && !is_a_build(row) {
            deal_gear_slices(rows, &mut ledger, shelf, &mut reserved, i);
        }
        fund_site(rows, &mut ledger, shelf, i);
    }
    // ## Last: the orders only spare hands may work (a neighbour's gear, spare kit to the chief's goal), from
    // the hands every other site left, in the order's own rank.
    for &i in order
        .iter()
        .filter(|&&i| rows[i].is_bench && rows[i].spare_hands_only && !rows[i].levy)
    {
        fund_crafting_heads(rows, &mut ledger, shelf, i, u32::MAX);
    }
    Dealt {
        levy_left: ledger.levy_budget,
        out: ledger.out,
        scout: scout_crew,
    }
}

/// **FUND ONE SITE IN FULL** (see [`deal_closest_first`]): every hand the site can use, or what is
/// left of the pool, the Max and the levy budget allow.
fn fund_site(
    rows: &[StaffRowInput<'_>],
    ledger: &mut Ledger,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    i: usize,
) {
    let row = &rows[i];
    if row.is_bench || is_a_build(row) {
        fund_crafting_heads(rows, ledger, shelf, i, u32::MAX);
        return;
    }
    // The keepers are part of the site's crew: the whole keepers, then the head that carries the
    // keeping's fractional remainder.
    while ledger.out[i].keepers < whole_keepers(row) && ledger.deal_head(i, true, HeadKind::Keeper)
    {
    }
    if keeps_a_fraction(row) {
        let held = ledger.out[i].kitted;
        let kind = if !remainder_rides_with_a_gatherer(row) {
            HeadKind::Keeper
        } else if kitted_capacity(row, held, shelf) > held {
            HeadKind::Kitted
        } else if row.bare_can_work {
            HeadKind::Bare
        } else {
            HeadKind::Keeper
        };
        if ledger.deal_head(i, true, kind) && matches!(kind, HeadKind::Kitted) {
            arm(row, held, held + 1, shelf);
        }
    }
    let kept = ledger.out[i].keepers;
    let steady = steady_heads(row);
    // Kitted heads up to the crew the units the shelf still arms would need (re-struck as the shelf
    // drains, once per reading).
    loop {
        let held = ledger.out[i].kitted;
        let gatherers = held + ledger.out[i].bare;
        let kmax = kitted_capacity(row, held, shelf);
        if !(held < kmax
            && gatherers < steady.saturating_sub(kept)
            && ledger.deal_head(i, true, HeadKind::Kitted))
        {
            break;
        }
        arm(row, held, held + 1, shelf);
    }
    // Then bare heads where an unarmed worker adds value.
    if row.bare_can_work {
        let useful = steady.saturating_sub(kept);
        while ledger.out[i].kitted + ledger.out[i].bare < useful
            && ledger.deal_head(i, true, HeadKind::Bare)
        {}
    }
}

/// **SEAT UP TO `limit` HEADS ON A BENCH ORDER OR A BUILD**: kitted heads while the shelf arms one, then bare - a
/// bare-handed builder always contributes, a bare crafter only where the material has a hand-working rate. Returns the
/// heads seated.
fn fund_crafting_heads(
    rows: &[StaffRowInput<'_>],
    ledger: &mut Ledger,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    i: usize,
    limit: u32,
) -> u32 {
    let row = &rows[i];
    let mut seated = NOBODY;
    while seated < limit && deal_armed_head(rows, ledger, shelf, i) {
        seated += 1;
    }
    while seated < limit && ledger.deal_head(i, row.is_build || row.bare_can_work, HeadKind::Bare) {
        seated += 1;
    }
    seated
}

/// **WHAT A FOOD SITE'S KIT LACKS**, per item, for the units its steady crew wants armed (`hold_crew`) less what the
/// shelf holds: `(item, missing units)` in kit order.
fn kit_lack(
    row: &StaffRowInput<'_>,
    hold_crew: u32,
    shelf: &BTreeMap<Arc<str>, u32>,
) -> Vec<(Arc<str>, u32)> {
    row.kit_wants
        .iter()
        .map(|(item, people)| {
            let held = shelf.get(item).copied().unwrap_or(NOBODY);
            (
                Arc::clone(item),
                units_for(hold_crew, *people).saturating_sub(held),
            )
        })
        .collect()
}

/// **THE CRAFTERS EACH BENCH ORDER OWES THE FOOD SITES' SLOTS**: walking the food sites in the deal's order with a copy
/// of the shelf (each site arming what it can, as the deal will), what each site's kit lacks is the crafters of the
/// order making that item - `crafters_per_item` a unit, up to the order's crew cap. What the sites do not lack leaves
/// the order's crew to be a bench site of its own.
fn reserve_site_gear(
    rows: &[StaffRowInput<'_>],
    order: &[usize],
    out: &[RowStaffing],
    shelf: &BTreeMap<Arc<str>, u32>,
) -> Vec<u32> {
    let mut reserved = vec![NOBODY; rows.len()];
    let mut left = shelf.clone();
    for &site in order.iter().filter(|&&i| {
        rows[i].food_site && !rows[i].is_bench && !is_a_build(&rows[i]) && !rows[i].levy
    }) {
        for (item, missing) in kit_lack(&rows[site], out[site].hold_crew, &left) {
            let held = left.get(&item).copied().unwrap_or(NOBODY);
            let wanted = units_for(out[site].hold_crew, people_per_unit(&rows[site], &item));
            left.insert(Arc::clone(&item), held - wanted.min(held));
            let mut missing = missing;
            for bench in (0..rows.len()).filter(|&b| {
                rows[b].is_bench && !rows[b].levy && rows[b].gear_makes.contains(&item)
            }) {
                if missing == NOBODY {
                    break;
                }
                let room = cap_of(&rows[bench]).saturating_sub(reserved[bench]);
                let crafters = missing
                    .saturating_mul(rows[bench].crafters_per_item)
                    .min(room);
                reserved[bench] += crafters;
                missing =
                    missing.saturating_sub(units_for(crafters, rows[bench].crafters_per_item));
            }
        }
    }
    reserved
}

/// The people one unit of `item` arms in `row`'s kit.
fn people_per_unit(row: &StaffRowInput<'_>, item: &Arc<str>) -> u32 {
    row.kit_wants
        .iter()
        .find(|(want, _)| want == item)
        .map_or(AT_LEAST_ONE_HAND, |(_, people)| *people)
}

/// **THE HEADS A FOOD SITE'S OWN CREW IS STILL OWED THAT ARE NOT BARE**: its keepers and the heads the shelf arms,
/// read by dealing the site on a copy of the ledger and the shelf - the one function the crew deal runs, so the
/// reserve and the crew cannot disagree (the shelf's kit capacity of a multi-item kit is its scarcest item, the
/// site's Max and the pool bound it). A site that cannot work bare and arms nobody owes none.
fn unbare_heads_owed(
    rows: &[StaffRowInput<'_>],
    ledger: &Ledger,
    shelf: &BTreeMap<Arc<str>, u32>,
    site: usize,
) -> u32 {
    let mut ledger = ledger.clone();
    let mut shelf = shelf.clone();
    let seated = ledger.out[site];
    fund_site(rows, &mut ledger, &mut shelf, site);
    let dealt = ledger.out[site];
    (dealt.keepers + dealt.kitted).saturating_sub(seated.keepers + seated.kitted)
}

/// **THE KIT CRAFTERS OF A FOOD SITE'S SLOT**: for each item of the site's kit its steady crew would want armed and the
/// shelf (as the sites before it left it) cannot, the crafters of the bench orders making that item -
/// `crafters_per_item` for each missing unit, up to what [`reserve_site_gear`] set aside on each order - are dealt before
/// the site's own crew. **They come off the hands the site's bare heads would have been, never off a head the site's own
/// crew is owed unbare** ([`unbare_heads_owed`]): a crafter is seated only while the pool left after it still covers the
/// site's keepers and the heads the shelf arms, so a standing armed party is never cut to seat the crafters of the kit
/// its larger crew lacks.
fn deal_gear_slices(
    rows: &[StaffRowInput<'_>],
    ledger: &mut Ledger,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    reserved: &mut [u32],
    site: usize,
) {
    let crew = ledger.out[site].hold_crew;
    for (item, mut missing) in kit_lack(&rows[site], crew, shelf) {
        for order in 0..rows.len() {
            if missing == NOBODY {
                break;
            }
            let bench = &rows[order];
            if !bench.is_bench || bench.levy || !bench.gear_makes.contains(&item) {
                continue;
            }
            let wanted = missing
                .saturating_mul(bench.crafters_per_item)
                .min(reserved[order]);
            let mut seated = NOBODY;
            while seated < wanted {
                let owed = unbare_heads_owed(rows, ledger, shelf, site);
                let mut trial = ledger.clone();
                let mut trial_shelf = shelf.clone();
                if fund_crafting_heads(rows, &mut trial, &mut trial_shelf, order, 1) == NOBODY
                    || trial.pool_left < owed
                {
                    break;
                }
                *ledger = trial;
                *shelf = trial_shelf;
                seated += 1;
            }
            reserved[order] -= seated;
            missing = missing.saturating_sub(units_for(seated, bench.crafters_per_item));
        }
    }
}

/// One kitted head on row `i` when the shelf arms one more; whether it was seated.
fn deal_armed_head(
    rows: &[StaffRowInput<'_>],
    ledger: &mut Ledger,
    shelf: &mut BTreeMap<Arc<str>, u32>,
    i: usize,
) -> bool {
    let row = &rows[i];
    let held = ledger.out[i].kitted;
    if kitted_capacity(row, held, shelf) <= held || !ledger.deal_head(i, true, HeadKind::Kitted) {
        return false;
    }
    arm(row, held, held + 1, shelf);
    true
}

/// Which segment of a row's crew a head joins.
#[derive(Clone, Copy)]
enum HeadKind {
    Keeper,
    Kitted,
    Bare,
}

/// The deal's running state: each row's crew so far, the pool and each row's room under its Max.
#[derive(Clone)]
struct Ledger {
    /// Which inputs are levy rows (dealt from [`Self::levy_budget`]).
    levy: Vec<bool>,
    /// The levy heads still to deal (every head on a levy row counts against it).
    levy_budget: u32,
    out: Vec<RowStaffing>,
    pool_left: u32,
    cap_left: Vec<u32>,
}

impl Ledger {
    /// Seat one head on row `i` when `wanted` and the pool and the Max allow it.
    fn deal_head(&mut self, i: usize, wanted: bool, kind: HeadKind) -> bool {
        if !wanted || self.pool_left == NOBODY || self.cap_left[i] == NOBODY {
            return false;
        }
        if self.levy[i] && self.levy_budget == NOBODY {
            return false;
        }
        match kind {
            HeadKind::Keeper => self.out[i].keepers += 1,
            HeadKind::Kitted => self.out[i].kitted += 1,
            HeadKind::Bare => self.out[i].bare += 1,
        }
        self.pool_left -= 1;
        self.cap_left[i] -= 1;
        if self.levy[i] {
            self.levy_budget -= 1;
        }
        true
    }
}

// ---------------------------------------------------------------------------------------------
// The world half
// ---------------------------------------------------------------------------------------------

/// **WHAT STAFFING READS BESIDE THE CLAIM SOURCES** — the tile-improvement and road registries (a
/// tile row's and the Roadwork pool's keepers), and the band they are staffed for.
pub struct StaffingWorld<'a> {
    pub sources: &'a ClaimSources<'a>,
    pub tile_improvements: &'a crate::tile_improvement::TileImprovementRegistry,
    pub roads: &'a crate::routes::RoadRegistry,
    pub band: Option<BandId>,
    /// **The tile the band stands on** and the map it stands on, which a row's distance is measured
    /// from. `None` reads every row at distance 0.
    pub camp: Option<CampSite>,
    /// **Whether a declared build can make progress this turn** — not complete, not gated, not stalled
    /// on materials. A build that cannot gets no builders.
    pub build_can_progress: &'a dyn Fn(&crate::components::BuildDeclaration) -> bool,
    /// **WHAT THE BAND'S STORE HOLDS OF A MATERIAL** - the "on hand" a keep-on-hand target is
    /// judged against (`LocalStore::material_total`: the store only, not loads at the site).
    pub on_hand: &'a dyn Fn(&str) -> f32,
    /// **THE TRIBE'S LEVY ON THIS BAND** (#862): `Some` for a band in a tribe (see [`LevyPlan`]).
    pub levy: Option<LevyPlan>,
    /// **THE BENCH'S ORDERS** as the deal needs them ([`crate::systems::bench_plan`]): which are
    /// workable, their crew caps and their tool.
    pub bench: &'a crate::systems::BenchPlan,
    /// **PRICE EACH COMMITTED FOOD ROW AT THE CREW IT HOLDS, NEVER LESS** (the offer's gate only): the admission counts the
    /// row at `max(its sizing now, the crew it was taken on at)` where the labor pass counts it at the lesser.
    pub commit_floor: bool,
}

/// **A TILE AS A MAP KEY** — `(y, x)`, row-major like every registry keyed by tile (`UVec2` is not
/// `Ord`), so iteration is an order and not an accident.
pub type TileKey = (u32, u32);

/// The map key of a tile position.
pub fn tile_key(tile: UVec2) -> TileKey {
    (tile.y, tile.x)
}

/// **THE TILE A DECLARED BUILD'S BUILDERS STAND ON** — its site, `None` for a band improvement (it
/// sits on the band, not on a tile of the map).
pub fn build_site_tile(source: &BuildSource, herds: &crate::fauna::HerdRegistry) -> Option<UVec2> {
    match source {
        BuildSource::Patch(tile) | BuildSource::Road(tile) => Some(*tile),
        BuildSource::Deposit { tile, .. } | BuildSource::Tile { tile, .. } => Some(*tile),
        BuildSource::Herd(id) => herds.find(id).map(|herd| herd.position()),
        BuildSource::Band { .. } => None,
    }
}

/// Where the band's camp is, and the grid the hex distance wraps over.
#[derive(Debug, Clone)]
pub struct CampSite {
    pub position: UVec2,
    pub grid_width: u32,
    pub wrap_horizontal: bool,
    /// What the band's people know of the ground its parties walk.
    pub ground: std::sync::Arc<crate::travel::Ground>,
}

impl CampSite {
    /// Hex steps from camp to `site`, the metric the work-party walk is measured in.
    pub(crate) fn distance_to(&self, site: UVec2) -> u32 {
        crate::grid_utils::hex_distance_wrapped(
            self.position,
            site,
            self.grid_width,
            self.wrap_horizontal,
        )
    }
}

/// **THE HANDS THE SIM MAY STAFF** — the working people less the hands still walking home
/// and every crew the player set by hand (Warrior, Builders and a need row's muster). The Scout
/// row is the sim's: it is dealt from this pool FIRST (`deal_scouts`), off the top, ahead of every site.
pub fn staffable_pool(allocation: &LaborAllocation, available: u32) -> u32 {
    let player_set: u32 = allocation
        .assignments
        .iter()
        .filter(|row| !row.target.is_sim_staffed())
        .map(|row| row.workers)
        .sum();
    available
        .saturating_sub(allocation.walking_home())
        .saturating_sub(player_set)
}

/// **IS THIS ROW A CAMP-KILL HUNT?** - a hunt row whose herd, at its current tile, stands within
/// `band_work_range` of the camp (`work_party::party_begins_past`, the threshold that decides
/// whether a party posts). Such a row hauls nothing, so it is held to the kit items that bind a kill
/// ([`crate::components::LaborAssignment::binding_kit`]). `false` with no camp to measure from.
fn is_camp_kill(world: &StaffingWorld<'_>, target: &LaborTarget) -> bool {
    world.camp.as_ref().is_some_and(|camp| {
        crate::hunt_by_need::camp_kill_hunt(
            target,
            world.sources.herds,
            Some(camp.position),
            world.sources.labor,
            &camp.ground,
        )
    })
}

/// The kit's items still serving the band, each with the people one unit arms.
fn live_kit_items(
    kit: &KitChoice,
    band_kit: &BandEquipment,
    world: &StaffingWorld<'_>,
) -> Vec<(Arc<str>, u32)> {
    let equipment = world.sources.equipment;
    kit.uses()
        .filter(|item| kit.item_live(item, band_kit, equipment))
        .filter_map(|item| {
            let def = equipment.item(item)?;
            Some((Arc::<str>::from(item), def.workers_per_unit))
        })
        .collect()
}

/// **THE GEAR A CHIEF'S ROW ON `target` WANTS**: every item of the job's default kit, each with the
/// people one unit arms - what [`probe_source`] reads the source's crew through. The food listing
/// prices the crafters of the units the shelf cannot arm from it.
pub(crate) fn source_gear_wants(
    sources: &ClaimSources<'_>,
    target: &LaborTarget,
) -> Vec<(Arc<str>, u32)> {
    all_kit_items(
        &sources.equipment.default_kit(target.kit_job()),
        sources.equipment,
    )
}

/// **EVERY ITEM OF A KIT**, live or not, each with the people one unit arms.
fn all_kit_items(
    kit: &KitChoice,
    equipment: &crate::equipment_config::EquipmentConfig,
) -> Vec<(Arc<str>, u32)> {
    kit.uses()
        .filter_map(|item| {
            let def = equipment.item(item)?;
            Some((Arc::<str>::from(item), def.workers_per_unit))
        })
        .collect()
}

/// **THE HANDS A HUNT ROW WANTS, READ OFF THE CREW CURVE** (`fauna::CrewCurve`) - shared by both
/// staffings. A curve is resolved per (floor, armed) and memoised, because the hands closures are
/// asked many times a deal. Each crew is armed from the units this deal has on the shelf.
pub(crate) struct HuntHands<'a> {
    sources: &'a ClaimSources<'a>,
    band_kit: &'a BandEquipment,
    kit: KitChoice,
    items: Vec<(Arc<str>, u32)>,
    priority: SourcePriority,
    workers: u32,
    herd: std::rc::Rc<crate::fauna::Herd>,
    floor: f32,
    curves: std::rc::Rc<std::cell::RefCell<CurveMemo>>,
    /// Content hashes of the herd and the band's gear: what the shared curve memo is keyed on.
    herd_fingerprint: u64,
    gear_fingerprint: u64,
}

/// **THE CURVES THIS TURN HAS ALREADY RESOLVED**, shared by every staffing probe on the thread: the
/// staffing rebuilds its sources for every probe, so a per-probe memo never hits. A curve is a
/// function of the herd's state, the band's gear, the configs, the kit, the rank, the crew bound, the
/// floor and the units armed, and the key carries each of them (the state and the gear by content
/// hash, the configs by identity), so a curve is never read for inputs it was not struck from. The
/// memo is emptied at the top of every turn's labor pass and whenever it reaches
/// [`SHARED_CURVES_MAX_ENTRIES`].
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct SharedCurveKey {
    herd: u64,
    gear: u64,
    configs: (usize, usize, usize, usize),
    drives_known: bool,
    kit: String,
    priority: SourcePriority,
    floor_bits: u32,
    armed_units: Vec<u32>,
}

/// How many distinct curves the shared memo holds before it starts over.
const SHARED_CURVES_MAX_ENTRIES: usize = 16_384;

thread_local! {
    static SHARED_CURVES: std::cell::RefCell<
        std::collections::HashMap<SharedCurveKey, std::rc::Rc<crate::fauna::CrewCurve>>,
    > = std::cell::RefCell::new(std::collections::HashMap::new());
}

/// Empty the shared curve memo: called as a turn's labor pass opens.
pub fn clear_shared_curves() {
    SHARED_CURVES.with(|memo| memo.borrow_mut().clear());
}

/// A hasher fed straight from a `Debug` rendering, so a fingerprint allocates no string.
struct HashWriter(std::collections::hash_map::DefaultHasher);

impl std::fmt::Write for HashWriter {
    fn write_str(&mut self, text: &str) -> std::fmt::Result {
        std::hash::Hasher::write(&mut self.0, text.as_bytes());
        Ok(())
    }
}

/// A content hash of a value's debug rendering.
fn debug_fingerprint(value: &impl std::fmt::Debug) -> u64 {
    use std::fmt::Write;
    let mut writer = HashWriter(std::collections::hash_map::DefaultHasher::new());
    let _ = write!(writer, "{value:?}");
    std::hash::Hasher::finish(&writer.0)
}

/// A content hash of a herd's state: every field a crew curve can read. Its route, its step and
/// its position are the herd's walk, which the curve never reads, so they stay out (rendering them
/// is what made the whole-herd debug hash cost more than the curve it saved).
fn herd_fingerprint(herd: &crate::fauna::Herd) -> u64 {
    use std::hash::Hash;
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    herd.id.hash(&mut hasher);
    herd.species.hash(&mut hasher);
    for stat in [
        herd.biomass,
        herd.carrying_capacity,
        herd.fodder_per_biomass,
        herd.regrowth_rate,
        herd.body_mass,
        herd.taming_cost_multiplier,
        herd.breeding_gain,
    ] {
        stat.to_bits().hash(&mut hasher);
    }
    herd.pen_radius.hash(&mut hasher);
    debug_fingerprint(&(
        &herd.size_class,
        &herd.husbandry_ceiling,
        &herd.ecology_phase,
        &herd.owner,
        &herd.builder_band,
        &herd.corralled_at,
    ))
    .hash(&mut hasher);
    std::hash::Hasher::finish(&hasher)
}

/// A curve is keyed by its floor and the units of each kit item the armed heads hold: two armed
/// counts that arm the same units are one curve.
type CurveMemo = std::collections::HashMap<(u32, Vec<u32>), std::rc::Rc<crate::fauna::CrewCurve>>;

impl<'a> HuntHands<'a> {
    #[allow(clippy::too_many_arguments)] // the row's own inputs
    pub(crate) fn new(
        sources: &'a ClaimSources<'a>,
        band_kit: &'a BandEquipment,
        kit: &KitChoice,
        items: Vec<(Arc<str>, u32)>,
        priority: SourcePriority,
        crew: f32,
        herd: &crate::fauna::Herd,
        floor: f32,
    ) -> Self {
        Self {
            sources,
            band_kit,
            kit: kit.clone(),
            items,
            priority,
            workers: (crew.ceil() as u32).max(MIN_CURVE_WORKERS),
            herd: std::rc::Rc::new(herd.clone()),
            floor,
            curves: std::rc::Rc::default(),
            herd_fingerprint: herd_fingerprint(herd),
            gear_fingerprint: debug_fingerprint(band_kit),
        }
    }

    /// Whether a bare hand beside the heads the band's own gear arms still adds a viable rise: the
    /// curve's plateau at the row's floor reaches past the armed heads. The armed heads are what the
    /// kit's scarcest item arms from the band's live stock (at least one: a lone armed head is the
    /// smallest party the beaters can work beside).
    pub(crate) fn beaters_add(&self) -> bool {
        let equipment = self.sources.equipment;
        let held = self
            .items
            .iter()
            .map(|(item, people)| {
                self.band_kit
                    .live_units(item, equipment)
                    .saturating_mul((*people).max(1))
            })
            .min()
            .unwrap_or(NOBODY);
        // The staffing arms heads only up to the crew the kit alone would field (the all-armed plateau).
        let kitted_crew = self.curve(self.floor, u32::MAX).plateau();
        let armed = held.min(kitted_crew).max(ONE_ARMED_HEAD).min(self.workers);
        self.curve(self.floor, armed).plateau() > armed
    }

    /// The hands closure for a room bound: the take sizes on the room, the sustained take's fit on none.
    pub(crate) fn within(&self, room_bound: f32) -> Box<dyn Fn(f32, u32) -> Option<f32> + 'a> {
        // An unbounded room is the curve at floor `0`: the room stops clamping, and the reach and
        // the fight size the crew.
        let curve_floor = if room_bound.is_finite() {
            self.floor
        } else {
            NO_FLOOR
        };
        let this = Self {
            sources: self.sources,
            band_kit: self.band_kit,
            kit: self.kit.clone(),
            items: self.items.clone(),
            priority: self.priority,
            workers: self.workers,
            herd: self.herd.clone(),
            floor: self.floor,
            curves: self.curves.clone(),
            herd_fingerprint: self.herd_fingerprint,
            gear_fingerprint: self.gear_fingerprint,
        };
        Box::new(move |target, armed| {
            let curve = this.curve(curve_floor, armed);
            // The whole room is the curve's plateau: the hands past which the take stops rising.
            let crew = if room_bound.is_finite() && target >= room_bound {
                Some(curve.plateau()).filter(|hands| *hands > NOBODY)
            } else {
                curve.hands_for(target)
            };
            crew.map(|crew| crew as f32)
        })
    }

    fn curve(&self, floor: f32, armed: u32) -> std::rc::Rc<crate::fauna::CrewCurve> {
        let key = (
            floor.to_bits(),
            self.items
                .iter()
                .map(|(_, people)| units_for(armed, *people))
                .collect::<Vec<u32>>(),
        );
        if let Some(curve) = self.curves.borrow().get(&key) {
            return curve.clone();
        }
        let sources = self.sources;
        let shared_key = SharedCurveKey {
            herd: self.herd_fingerprint,
            gear: self.gear_fingerprint,
            configs: (
                std::ptr::from_ref(sources.fauna) as usize,
                std::ptr::from_ref(sources.equipment) as usize,
                std::ptr::from_ref(sources.combat) as usize,
                std::ptr::from_ref(sources.labor) as usize,
            ),
            drives_known: sources.drives_known,
            kit: format!(
                "{}:{:?}",
                self.kit.id(),
                self.kit.uses().collect::<Vec<_>>()
            ),
            priority: self.priority,
            floor_bits: floor.to_bits(),
            armed_units: key.1.clone(),
        };
        if let Some(curve) = SHARED_CURVES.with(|memo| {
            memo.borrow()
                .get(&shared_key)
                .and_then(|curve| curve.for_bound(self.workers))
        }) {
            self.curves.borrow_mut().insert(key, curve.clone());
            return curve;
        }
        let equipment = sources.equipment;
        let coverage_of = |_crew: u32, workers: f32, _useful: f32| {
            equipment.coverage_from_units(&self.kit, workers, self.band_kit, |item| {
                self.items
                    .iter()
                    .find(|(id, _)| id.as_ref() == item)
                    .map_or(0.0, |(_, people)| units_for(armed, *people) as f32)
            })
        };
        let curve = std::rc::Rc::new(crate::fauna::CrewCurve::resolve(
            &crate::fauna::HuntCrewCurveInputs {
                herd: &self.herd,
                fauna: sources.fauna,
                equipment,
                kit: &self.kit,
                wear: self.band_kit,
                other_rows: &[],
                muster: None,
                priority: self.priority,
                intrinsic: sources.person,
                tuning: sources.combat.tuning(),
                hunt_injury_damage_per_animal: sources.combat.hunt_injury_damage_per_animal,
                range_sigmas: sources.combat.forecast_range_sigmas,
                floor,
                carry: sources.carry,
                drives_known: sources.drives_known,
                max_workers: self.workers,
                keeping: None,
                camp_kill: false,
            },
            &self.herd,
            &coverage_of,
        ));
        SHARED_CURVES.with(|memo| {
            let mut memo = memo.borrow_mut();
            if memo.len() >= SHARED_CURVES_MAX_ENTRIES {
                memo.clear();
            }
            // Keep the deeper curve: it answers every bound a shallower one does.
            if memo
                .get(&shared_key)
                .is_none_or(|held| held.resolved_bound() < self.workers)
            {
                memo.insert(shared_key, curve.clone());
            }
        });
        self.curves.borrow_mut().insert(key, curve.clone());
        curve
    }
}

/// A coverage closure: the crews when the first `k` heads are armed and the rest bare.
fn coverage_with<'a>(
    equipment: &'a crate::equipment_config::EquipmentConfig,
    kit: KitChoice,
    band_kit: &'a BandEquipment,
    items: Vec<(Arc<str>, u32)>,
    crew: f32,
) -> impl Fn(u32) -> KitCoverage + 'a {
    move |armed: u32| {
        equipment.coverage_from_units(&kit, crew, band_kit, |item| {
            items
                .iter()
                .find(|(id, _)| id.as_ref() == item)
                .map_or(0.0, |(_, people)| units_for(armed, *people) as f32)
        })
    }
}

/// **THE KEEPING BILL A TILE OR BAND IMPROVEMENT OWES**: the stamped bill in the turn's own deal; in the offer gate
/// (`commit_floor`) the live demand, the bill next turn's billing pass will stamp - a rung completed this turn leaves
/// the stamp one turn stale, and the gate prices next turn's known costs.
fn keeping_bill(world: &StaffingWorld<'_>, stamped_basis: f32, live_demand: f32) -> f32 {
    if world.commit_floor {
        live_demand
    } else {
        stamped_basis
    }
}

/// The keepers a tile improvement owes.
fn tile_keepers(
    world: &StaffingWorld<'_>,
    band_kit: &BandEquipment,
    target: &LaborTarget,
    crew: u32,
) -> f32 {
    let LaborTarget::Tile { tile, branch } = target else {
        return 0.0;
    };
    world
        .tile_improvements
        .get(*tile, *branch)
        .map_or(0.0, |improvement| {
            crate::systems::prospective_keep_hands(
                world.sources.equipment,
                band_kit,
                improvement.held_rung(),
                keeping_bill(
                    world,
                    improvement.keeping_basis(world.sources.ladder),
                    improvement.upkeep_demand(world.sources.ladder),
                ),
                crew,
            )
        })
}

/// The keepers a band improvement owes: the tile kind's reading, off the band's own record.
fn band_keepers(
    world: &StaffingWorld<'_>,
    band_kit: &BandEquipment,
    target: &LaborTarget,
    crew: u32,
) -> f32 {
    let LaborTarget::Band { band, branch } = target else {
        return 0.0;
    };
    world
        .tile_improvements
        .bands()
        .get(*band, *branch)
        .map_or(0.0, |improvement| {
            crate::systems::prospective_keep_hands(
                world.sources.equipment,
                band_kit,
                improvement.held_rung(),
                keeping_bill(
                    world,
                    improvement.keeping_basis(world.sources.ladder),
                    improvement.upkeep_demand(world.sources.ladder),
                ),
                crew,
            )
        })
}

/// The keepers the Roadwork pool owes: its kept roads' bills at the as-if-equipped rate, summed.
fn roadwork_keepers(world: &StaffingWorld<'_>, band_kit: &BandEquipment, crew: u32) -> f32 {
    let Some(band) = world.band else {
        return 0.0;
    };
    world
        .roads
        .kept_by(band)
        .map(|(tile, road)| {
            let remoteness = road.keeper_remoteness;
            let measure = (world.sources.ground_of)(tile).map_or(0.0, |ground| {
                crate::routes::road_upkeep_measure(ground.terrain, remoteness)
            });
            crate::systems::prospective_keep_hands(
                world.sources.equipment,
                band_kit,
                road.held_rung(),
                crate::routes::road_keeping_basis(road, measure, world.sources.ladder),
                crew,
            )
        })
        .sum()
}

/// The staffed rows of an allocation as the deal sees them, with the kit each resolved to.
struct StaffInputs<'a> {
    /// The staffed source rows, then the declared builds (`rows[targets.len()..]`).
    rows: Vec<StaffRowInput<'a>>,
    targets: Vec<LaborTarget>,
    /// Each staffed row's resolved kit, in `rows` order.
    kits: Vec<KitChoice>,
    /// Whether each staffed row is a camp-kill hunt ([`is_camp_kill`]), in `rows` order.
    camp_kills: Vec<bool>,
    /// The declared builds, in the order they follow the source rows.
    builds: Vec<BuildMeta>,
    /// The band's scouting range (`range` 0 when it has no Scout row).
    scouts: ScoutPlan,
    /// The queue index of each bench order input, in the order they follow the builds in `rows`.
    bench_orders: Vec<usize>,
}

/// What a build input carries beyond the deal's view of it.
struct BuildMeta {
    source: BuildSource,
    /// The effective cap published beside the crew.
    cap: u32,
    /// Every item of the rung's build kit, live or not, each with the people one unit arms.
    kit: Vec<(Arc<str>, u32)>,
    /// Whether the tribe levies the build: its gear is the tribe's to suggest, not the chief's to queue.
    levied: bool,
}

/// **WHAT STAFFING DECIDED FOR A BAND** — the crew of every staffed source row and of every
/// declared build.
#[derive(Debug, Clone, Default)]
pub struct StaffedBand {
    pub rows: Vec<(LaborTarget, StaffedCrew)>,
    pub builds: Vec<(BuildSource, BuildCrew)>,
    /// The Scout row's crew and the tiles past the local range it reaches (default with no Scout
    /// row). Kept apart from `rows` so the settle trim, which takes hands off source rows and
    /// builds, can never leave `reach` describing scouts it removed.
    pub scout: ScoutCrew,
    /// **Every bench order's staffing**, one per queue index: workable orders carry what the deal
    /// dealt, the rest nothing and a cap of zero.
    pub bench: Vec<BenchStaffed>,
    /// What the band could still lend a tribe member's unwatched side once everything is staffed.
    pub scout_offer: ScoutOffer,
    /// **Each row's and each build's distance from camp**, parallel to [`Self::rows`] and
    /// [`Self::builds`]: the settle trim takes the farthest site's hand first.
    pub row_distance: Vec<u32>,
    pub build_distance: Vec<u32>,
    /// **Each row's tier and the builds' tier** ([`tier_of`]): the settle trim takes the last tier's hand first.
    pub row_tier: Vec<u8>,
    pub build_tier: u8,
    /// The tier of the bench orders' crews ([`bench_tier_of`]).
    pub bench_tier: u8,
    /// **The declared builds that cannot progress this turn** (a refusing gate, a materials stall, a
    /// finished climb): the deal gives them nobody by construction, so a crew of nobody is no shortfall.
    pub stalled_builds: Vec<BuildSource>,
}

/// **WHAT A TRIBE MEMBER HAS LEFT TO LEND SCOUTS WITH** once its own stretch, levy rows and builds
/// are staffed: what one scout of each kind adds, the kitted heads the shelf can still arm, the
/// levy budget the deal left and the heads actually free. Stamped onto the allocation by
/// [`StaffedBand::apply_to`] ([`crate::components::ScoutLending`]); the tribe's lending step reads it.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ScoutOffer {
    pub kitted_tiles: u32,
    pub bare_tiles: u32,
    pub spare_kitted: u32,
    /// What is left of the levy budget (0 outside a tribe).
    pub levy_left: u32,
    /// `min(levy_left, hands free after every crew)`: set by [`staff_rows_settled`].
    pub spare_heads: u32,
}

/// **WHAT THE DEAL DECIDED FOR ONE BENCH ORDER.**
#[derive(Debug, Clone, Copy)]
pub struct BenchStaffed {
    /// The order's queue index.
    pub order: usize,
    /// Who the deal seated on it: the crafters holding the tool and the ones working by hand.
    pub crew: crate::components::BenchCrew,
    /// The cap the deal used.
    pub cap: u32,
    /// The order's rank.
    pub priority: SourcePriority,
    /// Only spare hands may work it ([`crate::components::BenchOrder::is_spare_hands_only`]): its crew
    /// is the first the settle trim takes back.
    pub spare_hands_only: bool,
}

impl StaffedBand {
    /// **Every crafter the staffing seated on the bench.**
    pub fn bench_total(&self) -> u32 {
        self.bench.iter().map(|order| order.crew.total()).sum()
    }

    /// **WRITE THE BENCH'S CREWS ONTO THE BENCH** - each order's crew and cap, restamped every
    /// staffing. The turn, the command restaff and the preview's copy all go through it.
    pub fn apply_bench(&self, bench: &mut crate::components::BandBench) {
        // The closest-first deal has no first call and no hold-crew loss; only the leaderless passes
        // write them, so a band that gained a leader must not keep the last leaderless values.
        bench.first_call = crate::components::FirstCall::default();
        bench.hold_losses.clear();
        for staffed in &self.bench {
            if let Some(order) = bench.orders.get_mut(staffed.order) {
                order.crew = staffed.crew;
                order.crew_cap = staffed.cap;
            }
        }
    }

    /// **WRITE THE WHOLE STAFFING ONTO AN ALLOCATION** - the staffed rows, the Scout row's crew and
    /// reach, and the builds' crews. The one place the turn, the command restaff and the preview's
    /// copy all apply a staffing, so they cannot differ.
    pub fn apply_to(self, allocation: &mut LaborAllocation, lost_people: u32) {
        allocation.apply_staffing(self.rows, lost_people);
        allocation.apply_scouting(self.scout);
        allocation
            .scout_lending
            .stamp_own(self.scout, self.scout_offer);
        allocation.apply_build_crews(self.builds);
        allocation.cap_keep_build_sites();
    }
}

/// **STAFF EVERY STAFFED ROW AND EVERY DECLARED BUILD OF `allocation`** — the world half of the
/// deal. `pool` is [`staffable_pool`]; `available` the band's whole working crew, the bound keepers
/// are sized against. Returns each staffed row's crew keyed by its target, for
/// [`LaborAllocation::apply_staffing`], and each build's crew keyed by its source, for
/// [`LaborAllocation::apply_build_crews`].
pub fn staff_rows<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    pool: u32,
    available: u32,
) -> StaffedBand {
    let equipment = world.sources.equipment;
    let inputs = build_staff_inputs(world, allocation, band_kit, available);
    let source_rows = inputs.targets.len();
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    for (item, _) in inputs
        .rows
        .iter()
        .flat_map(|row| row.kit_items.iter().chain(row.kit_wants.iter()))
        .chain(inputs.scouts.kit_items.iter())
    {
        shelf
            .entry(Arc::clone(item))
            .or_insert_with(|| band_kit.live_units(item, equipment));
    }
    let Dealt {
        out: mut staffed,
        scout,
        levy_left,
    } = deal_closest_first(
        &inputs.rows,
        pool,
        &mut shelf,
        &inputs.scouts,
        allocation.food_short,
    );
    let build_end = source_rows + inputs.builds.len();
    for ((crew, camp_kill), (row, target)) in staffed
        .iter_mut()
        .zip(&inputs.camp_kills)
        .zip(inputs.rows.iter().zip(&inputs.targets))
    {
        crew.camp_kill = *camp_kill;
        // Only a take row has a bare rate to be idle: a tile, band or roadwork row is not asked a
        // take kit at all.
        crew.bare_idle = !row.bare_can_work
            && matches!(
                target,
                LaborTarget::Forage { .. } | LaborTarget::Hunt { .. } | LaborTarget::Extract { .. }
            );
    }
    let builds = inputs
        .builds
        .iter()
        .zip(&staffed[source_rows..])
        .zip(&inputs.rows[source_rows..])
        .map(|((meta, crew), _row)| {
            (
                meta.source.clone(),
                BuildCrew {
                    kitted: crew.kitted,
                    bare: crew.bare,
                    cap: meta.cap,
                    fed_first: false,
                },
            )
        })
        .collect();
    let mut bench: Vec<BenchStaffed> = (0..world.bench.orders.len())
        .map(|order| BenchStaffed {
            order,
            crew: crate::components::BenchCrew::default(),
            cap: 0,
            priority: world.bench.orders[order].priority,
            spare_hands_only: world.bench.orders[order].spare_hands_only,
        })
        .collect();
    for (offset, &order) in inputs.bench_orders.iter().enumerate() {
        let crew = &staffed[build_end + offset];
        bench[order].crew = crate::components::BenchCrew {
            at_tool: crew.kitted,
            by_hand: crew.bare,
        };
        bench[order].cap = world.bench.orders[order].crew_cap;
    }
    let scout_offer = ScoutOffer {
        kitted_tiles: inputs.scouts.kitted_tiles,
        bare_tiles: inputs.scouts.bare_tiles,
        spare_kitted: kitted_capacity(&scout_arming_input(&inputs.scouts), NOBODY, &shelf),
        levy_left,
        spare_heads: NOBODY,
    };
    let row_distance = inputs.rows[..source_rows]
        .iter()
        .map(|row| row.distance)
        .collect();
    let build_distance = inputs.rows[source_rows..build_end]
        .iter()
        .map(|row| row.distance)
        .collect();
    let stalled_builds = inputs
        .builds
        .iter()
        .enumerate()
        .filter(|(offset, _)| inputs.rows[source_rows + offset].max == Some(NOBODY))
        .map(|(_, meta)| meta.source.clone())
        .collect();
    let row_tier = inputs.rows[..source_rows]
        .iter()
        .map(|row| tier_of(row, allocation.food_short))
        .collect();
    let build_tier = build_tier_of(allocation.food_short);
    let bench_tier = bench_tier_of(allocation.food_short);
    StaffedBand {
        row_distance,
        build_distance,
        row_tier,
        build_tier,
        bench_tier,
        stalled_builds,
        rows: inputs
            .targets
            .into_iter()
            .zip(staffed)
            .take(source_rows)
            .collect(),
        builds,
        scout,
        bench,
        scout_offer,
    }
}

/// **STAFF THE ROWS, THEN MAKE SURE NO HAND IS COMMITTED TWICE** - [`staff_rows`] sizes the pool as if
/// every hand a staffed row holds were free, but the hands a far party loses (and the rejoining
/// walkers a smaller row can no longer take back) leave the row and WALK HOME, and a walking hand is
/// not free for the near row that was just given it. Applying the crews to a copy shows what is left
/// committed once the walks exist; while that is more than the band has, one hand comes off the
/// lowest-priority row that can lose it without shrinking a standing party (which would only cut
/// more hands loose). The near row waits for the hands to arrive, and nothing is committed twice.
///
/// `lost_people` is the head count the band no longer has (discarded off the cut walks, never walked
/// home), exactly as [`LaborAllocation::apply_staffing`] takes it.
pub fn staff_rows_settled<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    pool: u32,
    available: u32,
    lost_people: u32,
) -> StaffedBand {
    let no_levy = crate::tribe_levy::LeviedBuilds::default();
    let levied = world.levy.as_ref().map_or(&no_levy, |plan| &plan.builds);
    let staffed = staff_rows(world, allocation, band_kit, pool, available);
    settle_trim(allocation, levied, staffed, available, lost_people)
}

/// The settle trim: while the hands committed exceed the people, one hand comes off the job that can lose it.
fn settle_trim(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    mut staffed: StaffedBand,
    available: u32,
    lost_people: u32,
) -> StaffedBand {
    loop {
        let mut after = allocation.clone();
        staffed.clone().apply_to(&mut after, lost_people);
        let committed = after.assigned_total() + staffed.bench_total() + after.walking_home();
        // The scouts the band can lend are the hands free once every crew is seated, within what
        // the levy budget has left: it never trims its own rows to lend.
        staffed.scout_offer.spare_heads = staffed
            .scout_offer
            .levy_left
            .min(available.saturating_sub(committed));
        if committed <= available || !trim_one_hand(allocation, levied, &mut staffed) {
            recall_for_short_sites(allocation, &mut staffed, lost_people);
            return staffed;
        }
    }
}

/// **A SITE IS FUNDED BEFORE THE FARTHER ONES, SO THE FARTHER ONES GIVE THE HANDS IT STILL LACKS.**
/// After the trim, a source row short of its steady crew while a lower-ranked row (a lower priority
/// group, or the same group and farther) still holds hands: the hands already walking home cover
/// that shortfall as they arrive; any shortfall past them is met by recalling the farthest row's
/// hands (they walk home, or are freed, and the closer site is dealt them next turn). No hand is
/// recalled that no closer site is short of. **A levy row is neither side of the recall**: the
/// guard's Warrior row and any row dealt from the tribe's levy budget are a set-count army dealt
/// ahead of the list, so a hand recalled from one goes straight back to it next turn (the recall
/// would only strip the guard, never deliver the hand), and such a row's own shortfall is no
/// closer-site want. The scout row is kept apart from `rows` and is never touched. The settle trim
/// ([`trim_one_hand`]) still cuts levy heads first when the band is over-committed.
fn recall_for_short_sites(
    allocation: &LaborAllocation,
    staffed: &mut StaffedBand,
    lost_people: u32,
) {
    let priority_of = |target: &LaborTarget| {
        allocation
            .assignments
            .iter()
            .find(|row| row.target.same_source(target))
            .map_or(SourcePriority::default(), |row| row.priority)
    };
    let levy_row = |target: &LaborTarget| {
        matches!(target, LaborTarget::Warrior)
            || allocation
                .assignments
                .iter()
                .any(|row| row.for_tribe.is_some() && row.target.same_source(target))
    };
    loop {
        let sites: Vec<(usize, SourcePriority, (u8, u32))> = staffed
            .rows
            .iter()
            .enumerate()
            .filter(|(_, (target, _))| !levy_row(target))
            .map(|(index, (target, _))| {
                let distance = staffed.row_distance.get(index).copied().unwrap_or(NOBODY);
                let tier = staffed.row_tier.get(index).copied().unwrap_or(TIER_STEADY);
                (index, priority_of(target), (tier, distance))
            })
            .collect();
        // The farthest row of the lowest group, in the deal's own order (tier, then distance), that holds hands.
        let Some(&(far, far_priority, far_place)) = sites
            .iter()
            .filter(|(index, _, _)| staffed.rows[*index].1.total() > NOBODY)
            .min_by_key(|(index, priority, place)| (*priority, std::cmp::Reverse(*place), *index))
        else {
            return;
        };
        let short: u32 = sites
            .iter()
            .filter(|&&(index, priority, place)| {
                !staffed.rows[index].1.bare_idle
                    && (priority > far_priority || (priority == far_priority && place < far_place))
            })
            .map(|&(index, _, _)| {
                let crew = &staffed.rows[index].1;
                crew.useful_crew.saturating_sub(crew.total())
            })
            .sum();
        let mut after = allocation.clone();
        staffed.clone().apply_to(&mut after, lost_people);
        if short <= after.walking_home() {
            return;
        }
        take_one_row_hand(&mut staffed.rows[far].1);
    }
}

/// **TAKE ONE HAND OFF THE BAND'S WORK**, or answer `false` when nothing can give one. The deal
/// funds the closest site first, so the trim takes from the other end: the lowest priority group's
/// **farthest** site gives its hand first (a levy head before the band's own, a source row's hand
/// before a builder's or a crafter's at equal distance, by the deal's order reversed). A hand cut
/// from a row below its party only walks home (it is still committed), so the trim takes the hand
/// the cut made unavailable from the site the deal had funded with it; [`recall_for_short_sites`]
/// then recalls the far hands the closer, short sites need.
fn trim_one_hand(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    staffed: &mut StaffedBand,
) -> bool {
    use std::cmp::Reverse;
    let standing = |target: &LaborTarget| -> u32 {
        allocation
            .assignments
            .iter()
            .find(|row| row.target.same_source(target))
            .map_or(NOBODY, |row| {
                row.party
                    .as_ref()
                    .map_or(NOBODY, |party| party.workers)
                    .max(allocation.rejoining_to(target))
            })
    };
    let priority_of = |target: &LaborTarget| {
        allocation
            .assignments
            .iter()
            .find(|row| row.target.same_source(target))
            .map_or(SourcePriority::default(), |row| row.priority)
    };
    let levy_row = |target: &LaborTarget| {
        allocation
            .assignments
            .iter()
            .any(|row| row.for_tribe.is_some() && row.target.same_source(target))
    };
    let levy_build =
        |source: &BuildSource| crate::tribe_levy::build_is_levied(levied, allocation, source);
    // (a spare-only crew first, priority, levy first, last tier first, farthest first, index): the least.
    type Key = (
        Reverse<bool>,
        SourcePriority,
        Reverse<bool>,
        Reverse<u8>,
        Reverse<u32>,
        Reverse<usize>,
    );
    let mut best: Option<(Key, usize)> = None;
    let mut consider = |key: Key, at: usize| {
        if best.as_ref().is_none_or(|(held, _)| key < *held) {
            best = Some((key, at));
        }
    };
    let rows = staffed.rows.len();
    let builds = staffed.builds.len();
    for (index, (target, crew)) in staffed.rows.iter().enumerate() {
        if crew.total() > standing(target) {
            let distance = staffed.row_distance.get(index).copied().unwrap_or(NOBODY);
            consider(
                (
                    Reverse(false),
                    priority_of(target),
                    Reverse(levy_row(target)),
                    Reverse(staffed.row_tier.get(index).copied().unwrap_or(TIER_STEADY)),
                    Reverse(distance),
                    Reverse(index),
                ),
                index,
            );
        }
    }
    for (index, (source, crew)) in staffed.builds.iter().enumerate() {
        if crew.total() > NOBODY {
            let distance = staffed.build_distance.get(index).copied().unwrap_or(NOBODY);
            consider(
                (
                    Reverse(false),
                    build_site_priority(allocation, source),
                    Reverse(levy_build(source)),
                    Reverse(staffed.build_tier),
                    Reverse(distance),
                    Reverse(index),
                ),
                rows + index,
            );
        }
    }
    for (index, order) in staffed.bench.iter().enumerate() {
        if order.crew.total() > NOBODY {
            // A bench order stands at camp: distance 0.
            consider(
                (
                    Reverse(order.spare_hands_only),
                    order.priority,
                    Reverse(false),
                    Reverse(staffed.bench_tier),
                    Reverse(NOBODY),
                    Reverse(index),
                ),
                rows + builds + index,
            );
        }
    }
    let Some((_, at)) = best else {
        return false;
    };
    if at < rows {
        take_one_row_hand(&mut staffed.rows[at].1);
    } else if at < rows + builds {
        take_one_builder(&mut staffed.builds[at - rows].1);
    } else {
        take_one_bench_hand(&mut staffed.bench[at - rows - builds].crew);
    }
    true
}

/// **THE RANK OF A DECLARED BUILD'S SITE** - the row working the source, the Roadwork row for a
/// road, the band improvement's row when it has one, else Normal. A build has no mark of its own.
/// The one reading the staffing deal, the settle trim and the labor pass all share.
pub fn build_site_priority(allocation: &LaborAllocation, source: &BuildSource) -> SourcePriority {
    allocation
        .assignments
        .iter()
        .find(|row| match source {
            BuildSource::Road(_) => matches!(row.target, LaborTarget::Roadwork),
            _ => source.names(&row.target),
        })
        .map_or(SourcePriority::default(), |row| row.priority)
}

/// Take one hand off a staffed row's crew: bare first, then kitted, then a keeper.
fn take_one_row_hand(crew: &mut StaffedCrew) {
    if crew.bare > NOBODY {
        crew.bare -= 1;
    } else if crew.kitted > NOBODY {
        crew.kitted -= 1;
    } else {
        crew.keepers -= 1;
    }
}

/// Take one crafter off a bench order's crew: bare first, then the tool-holders.
fn take_one_bench_hand(crew: &mut crate::components::BenchCrew) {
    if crew.by_hand > NOBODY {
        crew.by_hand -= 1;
    } else {
        crew.at_tool = crew.at_tool.saturating_sub(1);
    }
}

/// Take one builder off a build's crew: bare first, then kitted.
fn take_one_builder(crew: &mut BuildCrew) {
    if crew.bare > NOBODY {
        crew.bare -= 1;
    } else {
        crew.kitted -= 1;
    }
}

/// **THE NUMBER OF UNITS OF EACH ITEM ON THE SHELF WHEN THE BAND'S WORK IS PRICED AT "AS MANY AS IT
/// WANTS"** — far above any crew a band fields, so no row is ever short of kit in that run, yet small
/// enough that unit and head arithmetic in `u32` and `f32` stays exact.
pub const UNLIMITED_SHELF_UNITS: u32 = 1 << 20;

/// One kit the band's work wants, in the unit the outfit picker orders in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KitWant {
    /// The `equipment.json` kit id.
    pub kit: String,
    /// Whole kits the rows using it would arm.
    pub count: u32,
    /// The highest rank among the rows wanting it.
    pub priority: SourcePriority,
    /// The nearest wanting row's distance from camp (orders equal ranks).
    pub distance: u32,
}

/// **WHAT THE BAND'S WORK WANTS TO BE OUTFITTED WITH**, and the crews that run produced.
#[derive(Debug, Clone, Default)]
pub struct WorkKitPlan {
    pub wants: Vec<KitWant>,
    /// Units of each equipment ITEM the crews of the run arm (`units_for` per row, summed over the
    /// rows using the item, the scout row included) - what the band's work would use against an
    /// unlimited shelf, the figure logistics reads a kit's need from.
    pub item_units: BTreeMap<String, u32>,
    /// Every staffed row's crew (keepers and steady heads) in the unlimited-shelf run - the crews the
    /// wants are read off - keyed by its target.
    pub crews: Vec<(LaborTarget, StaffedCrew)>,
}

/// **STOCK THE UNLIMITED SHELF WITH THE TOOLS THE BAND'S KEEPERS CARRY** - a site's keepers are
/// armed from the rung's own requirement (`pool_toe`), not from the row's take kit, so a shelf
/// stocked from the take kits alone has no hoes for a patch's keepers and prices them bare. Both
/// work-kit plans ([`work_kit_plan`] and `leaderless_staffing::work_kit_plan`) stock through this.
pub fn stock_keeping_tools(
    sources: &ClaimSources<'_>,
    allocation: &LaborAllocation,
    unlimited: &mut BandEquipment,
) {
    let equipment = sources.equipment;
    for row in allocation
        .assignments
        .iter()
        .filter(|row| row.target.is_sim_staffed())
    {
        let declared = declared_on(allocation, &row.target);
        let Some(keeping) = crate::take_claims::planned_keeping(sources, declared, &row.target)
        else {
            continue;
        };
        let toe = equipment.pool_toe(keeping.rung.branch, Some(&keeping.rung.wire_key()));
        for tool in toe.tools() {
            if unlimited.count_of(&tool.item) != NOBODY {
                continue;
            }
            if let Some(def) = equipment.item(&tool.item) {
                unlimited.stock(
                    &tool.item,
                    UNLIMITED_SHELF_UNITS,
                    &def.default_tier().id,
                    None,
                );
            }
        }
    }
}

/// **THE TOOL UNITS A BAND'S KEEPERS WOULD USE** - per item, over every row of `crews` (target and
/// the heads the plan dealt it): the units the uncontended settlement of each site's own keeping
/// claim issues against `unlimited` ([`crate::systems::prospective_keeping_issue`]), the figure
/// the labor pass's keeping lines (`last_keeping_issued`) state once keepers are seated. The take
/// kit's `item_units` leave them out, and the settled lines only hold them once the turn has
/// struck the keeping bills, so without this the pass saw the hoes of a band's farmers as spare
/// on the first pass of a world.
pub fn keeping_tool_units<'t>(
    sources: &ClaimSources<'_>,
    allocation: &LaborAllocation,
    unlimited: &BandEquipment,
    crews: impl IntoIterator<Item = (&'t LaborTarget, u32)>,
    into: &mut BTreeMap<String, u32>,
) {
    for (target, heads) in crews {
        let declared = declared_on(allocation, target);
        let Some(keeping) = crate::take_claims::planned_keeping(sources, declared, target) else {
            continue;
        };
        for (item, units) in crate::systems::prospective_keeping_issue(
            sources.equipment,
            unlimited,
            keeping.rung,
            keeping.demand,
            heads,
        ) {
            *into.entry(item).or_default() += units as u32;
        }
    }
}

/// **RUN THE DEAL AGAINST AN UNLIMITED SHELF** over the band's real rows, pool, Maxes, floors and
/// priorities, and read off the kitted heads each row gets - the crews that last. The band's own ledger is replaced by one
/// holding [`UNLIMITED_SHELF_UNITS`] fresh units of every item any row's kit references, so the
/// answer does not move as the player picks an outfit, only as the work changes. A row's heads
/// become whole kits (`units_for`: a kit is claimed whole, the scarcest item deciding) and are
/// summed over the rows using that kit.
pub fn work_kit_plan<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    pool: u32,
    available: u32,
) -> WorkKitPlan {
    let equipment = world.sources.equipment;
    let mut unlimited = BandEquipment::default();
    for row in allocation
        .assignments
        .iter()
        .filter(|row| row.target.is_sim_staffed())
    {
        for item in row.kit_choice(equipment).uses() {
            if unlimited.count_of(item) != NOBODY {
                continue;
            }
            if let Some(def) = equipment.item(item) {
                unlimited.stock(item, UNLIMITED_SHELF_UNITS, &def.default_tier().id, None);
            }
        }
    }
    stock_keeping_tools(world.sources, allocation, &mut unlimited);
    let inputs = build_staff_inputs(world, allocation, &unlimited, available);
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    for row in &inputs.rows {
        for (item, _) in &row.kit_items {
            shelf.insert(Arc::clone(item), UNLIMITED_SHELF_UNITS);
        }
    }
    for (item, _) in &inputs.scouts.kit_items {
        shelf.insert(Arc::clone(item), UNLIMITED_SHELF_UNITS);
    }
    let Dealt {
        out: staffed,
        scout,
        ..
    } = deal_closest_first(
        &inputs.rows,
        pool,
        &mut shelf,
        &inputs.scouts,
        allocation.food_short,
    );
    let mut wants: BTreeMap<String, KitWant> = BTreeMap::new();
    let mut item_units: BTreeMap<String, u32> = BTreeMap::new();
    // The Scout row wants one kit per kitted scout its range needs, ranked at its own Priority.
    if let Some(row) = allocation
        .assignments
        .iter()
        .find(|row| matches!(row.target, LaborTarget::Scout))
    {
        let kits_needed = inputs
            .scouts
            .kit_items
            .iter()
            .map(|(_, people)| units_for(scout.kitted, *people))
            .max()
            .unwrap_or(NOBODY);
        for (item, people) in &inputs.scouts.kit_items {
            *item_units.entry(item.to_string()).or_default() += units_for(scout.kitted, *people);
        }
        if kits_needed > NOBODY {
            let kit = row.kit_choice(equipment);
            let want = wants
                .entry(kit.id().to_string())
                .or_insert_with(|| KitWant {
                    kit: kit.id().to_string(),
                    count: NOBODY,
                    priority: row.priority,
                    distance: NOBODY,
                });
            want.count = want.count.saturating_add(kits_needed);
            want.priority = want.priority.max(row.priority);
            want.distance = NOBODY;
        }
    }
    for ((row, kit), crew) in inputs.rows.iter().zip(&inputs.kits).zip(&staffed) {
        for (item, people) in &row.kit_items {
            *item_units.entry(item.to_string()).or_default() += units_for(crew.kitted, *people);
        }
        let kits_needed = row
            .kit_items
            .iter()
            .map(|(_, people)| units_for(crew.kitted, *people))
            .max()
            .unwrap_or(NOBODY);
        if kits_needed == NOBODY {
            continue;
        }
        let want = wants
            .entry(kit.id().to_string())
            .or_insert_with(|| KitWant {
                kit: kit.id().to_string(),
                count: NOBODY,
                priority: row.priority,
                distance: row.distance,
            });
        want.count = want.count.saturating_add(kits_needed);
        want.priority = want.priority.max(row.priority);
        want.distance = want.distance.min(row.distance);
    }
    keeping_tool_units(
        world.sources,
        allocation,
        &unlimited,
        inputs
            .targets
            .iter()
            .zip(&staffed)
            .map(|(target, crew)| (target, crew.total())),
        &mut item_units,
    );
    let mut wants: Vec<KitWant> = wants.into_values().collect();
    wants.sort_by(|a, b| {
        b.priority
            .cmp(&a.priority)
            .then(a.distance.cmp(&b.distance))
            .then_with(|| a.kit.cmp(&b.kit))
    });
    WorkKitPlan {
        wants,
        item_units,
        crews: inputs.targets.into_iter().zip(staffed).collect(),
    }
}

/// The staffed rows of `allocation` as the deal reads them, over `band_kit`.
fn build_staff_inputs<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    available: u32,
) -> StaffInputs<'a> {
    let sources = world.sources;
    let equipment = sources.equipment;
    let crew_bound = available.max(1);
    let crew_float = crew_bound as f32;

    let mut rows: Vec<StaffRowInput<'a>> = Vec::new();
    let mut targets: Vec<LaborTarget> = Vec::new();
    let mut staffed_kits: Vec<KitChoice> = Vec::new();
    let mut staffed_camp_kills: Vec<bool> = Vec::new();
    // **THE ONE KIT A ROW IS HELD TO** - a camp-kill hunt's is narrowed to the items that bind a
    // kill, read off the herd's tile as the passes see it, not off a stamp from an earlier staffing.
    let camp_kills: Vec<bool> = allocation
        .assignments
        .iter()
        .map(|row| is_camp_kill(world, &row.target))
        .collect();
    let kits: Vec<KitChoice> = allocation
        .assignments
        .iter()
        .zip(&camp_kills)
        .map(|(row, camp_kill)| {
            let kit = row.kit_choice(equipment);
            if *camp_kill {
                equipment.camp_kill_kit(&kit)
            } else {
                kit
            }
        })
        .collect();
    let items: Vec<Vec<(Arc<str>, u32)>> = allocation
        .assignments
        .iter()
        .zip(&kits)
        .map(|(row, kit)| {
            if row.target.is_staffed() {
                live_kit_items(kit, band_kit, world)
            } else {
                Vec::new()
            }
        })
        .collect();

    for (idx, row) in allocation.assignments.iter().enumerate() {
        if !row.target.is_staffed() {
            continue;
        }
        let kit = &kits[idx];
        let kit_items = items[idx].clone();
        let target = row.target.clone();
        let declared = declared_on(allocation, &target);
        let mut input = StaffRowInput {
            new_site: false,
            food_site: false,
            kit_wants: Vec::new(),
            gear_makes: Vec::new(),
            crafters_per_item: NOBODY,
            draws_down: false,
            priority: row.priority,
            max: row.max_workers,
            keep_hands: NO_HANDS,
            hold_take: NO_TAKE_WANTED,
            useful_take: NO_TAKE_WANTED,
            reach: ReachTarget::Nothing,
            kit_items,
            hands: Box::new(|_, _| Some(0.0)),
            bare_can_work: false,
            distance: NOBODY,
            is_build: false,
            is_bench: false,
            spare_hands_only: false,
            kitless: false,
            tile: crate::systems::party_source_position(&target, sources.herds),
            whole_hands: false,
            sustained: None,
            levy: row.for_tribe.is_some(),
        };
        input.new_site = row.staffing.total() == NOBODY
            && row.party.is_none()
            && BuildSource::of(&target)
                .and_then(|source| allocation.build_declaration(&source))
                .is_none()
            && matches!(
                allocation.row_order(&target),
                Some(crate::keep_on_hand::FOOD_KIND | crate::keep_on_hand::FODDER_KIND)
            );
        if let (Some(camp), Some(site)) = (
            &world.camp,
            crate::systems::party_source_position(&target, sources.herds),
        ) {
            input.distance = camp.distance_to(site);
        }
        let far_posting = world.camp.is_some() && !camp_kills[idx];
        let leaves_kill = crate::work_party::leaves_the_kill(&target, far_posting);
        match &target {
            LaborTarget::Forage {
                tile,
                floor,
                take_species,
                ..
            } => {
                input.keep_hands =
                    planned_keep_hands(sources, band_kit, declared, &target, crew_bound);
                input.draws_down = *floor < crate::components::DEFAULT_ESCAPEMENT_FLOOR;
                forage_input(
                    world,
                    band_kit,
                    kit,
                    *tile,
                    *floor,
                    take_species,
                    crew_float,
                    &mut input,
                );
                if allocation.row_order(&target).is_some() {
                    apply_chief_share(
                        &mut input,
                        allocation
                            .keep_share(allocation.row_order(&target).unwrap_or_default(), *tile),
                    );
                }
            }
            LaborTarget::Hunt {
                fauna_id, floor, ..
            } => {
                input.keep_hands =
                    planned_keep_hands(sources, band_kit, declared, &target, crew_bound);
                input.draws_down = *floor < crate::components::DEFAULT_ESCAPEMENT_FLOOR;
                hunt_input(
                    world, band_kit, kit, fauna_id, *floor, crew_float, &mut input,
                );
                // A hunt that leaves its kill is crewed to the kill, never to a food order's share.
                if allocation.row_order(&target).is_some() && !leaves_kill {
                    apply_chief_share(&mut input, allocation.keep_share_of_herd(fauna_id));
                }
            }
            LaborTarget::Extract {
                tile,
                material,
                floor,
            } => {
                input.keep_hands =
                    planned_keep_hands(sources, band_kit, declared, &target, crew_bound);
                input.draws_down = allocation.row_order(&target).is_none()
                    && *floor < crate::components::DEFAULT_ESCAPEMENT_FLOOR;
                extract_input(
                    world, allocation, band_kit, kit, *tile, material, *floor, crew_float,
                    &mut input,
                );
            }
            LaborTarget::Tile { .. } => {
                input.keep_hands = tile_keepers(world, band_kit, &target, crew_bound);
            }
            LaborTarget::Band { .. } => {
                // It stands at the camp: distance 0, and the row is never a work party.
                input.keep_hands = band_keepers(world, band_kit, &target, crew_bound);
            }
            LaborTarget::Roadwork => {
                input.keep_hands = roadwork_keepers(world, band_kit, crew_bound);
            }
            // **A tribe's guard levy row**: its want is the Max, every head is a bare hand (a
            // soldier consumes no kit here: what a Squad fights with is picked at the muster).
            LaborTarget::Warrior => {
                input.kit_items = Vec::new();
                input.bare_can_work = true;
                input.reach = ReachTarget::Heads(row.max_workers.unwrap_or(NOBODY));
            }
            LaborTarget::Scout => continue,
        }
        // A hunt that leaves its kill brings no food in, so it is not dealt as a food site.
        input.food_site = matches!(
            target,
            LaborTarget::Forage { .. } | LaborTarget::Hunt { .. }
        ) && !leaves_kill;
        if input.food_site {
            input.kit_wants = all_kit_items(kit, equipment);
        }
        rows.push(input);
        targets.push(target);
        staffed_kits.push(kit.clone());
        staffed_camp_kills.push(camp_kills[idx]);
    }
    let builds = build_inputs(world, allocation, band_kit, &mut rows);
    let bench_orders = bench_inputs(world, &mut rows);
    StaffInputs {
        rows,
        targets,
        kits: staffed_kits,
        camp_kills: staffed_camp_kills,
        builds,
        scouts: scout_plan(world, allocation, band_kit),
        bench_orders,
    }
}

/// **THE BENCH'S WORKABLE ORDERS AS PASS INPUTS** (#873), in rank order (priority High to Low, then
/// queue order). Each carries its own priority, a Max of its crew cap, the bench tool as a one-person
/// kit and distance 0 (the bench stands at camp). Returns each input's queue index.
fn bench_inputs<'a>(world: &StaffingWorld<'a>, rows: &mut Vec<StaffRowInput<'a>>) -> Vec<usize> {
    let mut queue_indices = Vec::new();
    for &index in &world.bench.rank {
        let plan = &world.bench.orders[index];
        if !plan.workable {
            continue;
        }
        rows.push(StaffRowInput {
            new_site: false,
            food_site: false,
            kit_wants: Vec::new(),
            gear_makes: plan.kit.makes.clone(),
            crafters_per_item: plan.per_item,
            draws_down: false,
            priority: plan.priority,
            max: Some(plan.crew_cap),
            keep_hands: NO_HANDS,
            hold_take: NO_TAKE_WANTED,
            useful_take: NO_TAKE_WANTED,
            reach: ReachTarget::Nothing,
            kit_items: plan
                .tool_item
                .iter()
                .map(|item| (Arc::clone(item), ONE_CRAFTER_PER_TOOL))
                .collect(),
            hands: Box::new(|_, _| Some(0.0)),
            bare_can_work: plan.bare_can_work,
            distance: NOBODY,
            is_build: false,
            is_bench: true,
            spare_hands_only: plan.spare_hands_only,
            whole_hands: false,
            sustained: None,
            levy: false,
            kitless: false,
            tile: None,
        });
        queue_indices.push(index);
    }
    queue_indices
}

/// **EVERY HEAD ARMED** - the shelf a probe sizes a row's full-kit crew against.
const EVERY_HEAD_ARMED: u32 = u32::MAX;

/// **ONE BENCH TOOL ARMS ONE CRAFTER** - a tool is held by one hand at a time.
const ONE_CRAFTER_PER_TOOL: u32 = 1;

/// **THE BAND'S SCOUTING RANGE, RESOLVED** (#875) - the Scout row's range, what a kitted and a bare
/// scout each add (the equipped and the bare vantage tier, both through
/// [`crate::equipment_config::EquipmentConfig::scout_vantage_range`]) and the wayfinding items the
/// band can still arm a scout with. The default plan (`range` 0) when there is no Scout row.
fn scout_plan(
    world: &StaffingWorld<'_>,
    allocation: &LaborAllocation,
    band_kit: &BandEquipment,
) -> ScoutPlan {
    let Some(row) = allocation
        .assignments
        .iter()
        .find(|row| matches!(row.target, LaborTarget::Scout))
    else {
        return ScoutPlan {
            levy: world.levy.clone(),
            stretch: crate::components::UNSTRETCHED,
            ..ScoutPlan::default()
        };
    };
    let equipment = world.sources.equipment;
    let equipped = world.sources.labor.scout.vantage_range as f32;
    let kit = row.kit_choice(equipment);
    let tiles = |kit: &KitChoice| {
        equipment
            .scout_vantage_range(equipped, kit, band_kit)
            .max(0.0)
            .round() as u32
    };
    ScoutPlan {
        levy: world.levy.clone(),
        stretch: row.scouting_stretch,
        range: row.scouting_range,
        kitted_tiles: tiles(&kit),
        bare_tiles: tiles(&equipment.no_kit()),
        kit_items: live_kit_items(&kit, band_kit, world),
    }
}

/// **THE DECLARED BUILDS AS BUILD INPUTS**, pushed after the source rows. Each is ranked by its
/// site's one Priority, sits at its site's distance from camp, is capped by the in-flight rung's
/// `max_builders` (zero when it cannot progress) and is armed from the rung's build tools.
fn build_inputs<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    rows: &mut Vec<StaffRowInput<'a>>,
) -> Vec<BuildMeta> {
    let sources = world.sources;
    let equipment = sources.equipment;
    let ladder = sources.ladder;
    let mut metas = Vec::new();
    for declaration in &allocation.builds {
        let source = &declaration.source;
        let rung = crate::systems::build_rung_in_flight(
            declaration,
            sources.forage,
            sources.herds,
            world.roads,
            world.tile_improvements,
            sources.deposits,
            ladder,
        );
        let rung_cap = ladder
            .rung_by_id(rung)
            .and_then(|def| def.build.as_ref())
            .map_or(NOBODY, |build| build.max_builders);
        let priority = build_site_priority(allocation, source);
        // A build on a site the tribe levies is the tribe's: dealt in the levy step, and capped by
        // the carrying row's Max (the overflow shortfall) when it has one.
        let levy_site = world
            .levy
            .as_ref()
            .is_some_and(|plan| plan.levies_build(allocation, source));
        let levy_cap = allocation
            .assignments
            .iter()
            .find(|row| row.for_tribe.is_some() && source.names(&row.target))
            .filter(|_| levy_site)
            .and_then(|row| row.max_workers);
        let tile = build_site_tile(source, sources.herds);
        let distance = match (&world.camp, tile) {
            (Some(camp), Some(site)) => camp.distance_to(site),
            _ => NOBODY,
        };
        let toe = equipment.pool_toe(rung.branch, Some(&rung.wire_key()));
        let kit_items = live_kit_items(toe.kit(), band_kit, world);
        let can_progress = rung_cap > NOBODY && (world.build_can_progress)(declaration);
        rows.push(StaffRowInput {
            new_site: false,
            food_site: false,
            kit_wants: Vec::new(),
            gear_makes: Vec::new(),
            crafters_per_item: NOBODY,
            draws_down: false,
            priority,
            max: Some(if can_progress {
                levy_cap.map_or(rung_cap, |cap| cap.min(rung_cap))
            } else {
                NOBODY
            }),
            keep_hands: NO_HANDS,
            hold_take: NO_TAKE_WANTED,
            useful_take: NO_TAKE_WANTED,
            reach: ReachTarget::Nothing,
            kit_items,
            hands: Box::new(|_, _| Some(0.0)),
            bare_can_work: true,
            distance,
            is_build: true,
            is_bench: false,
            spare_hands_only: false,
            kitless: toe.tools().is_empty(),
            tile,
            whole_hands: false,
            sustained: None,
            levy: levy_site,
        });
        metas.push(BuildMeta {
            source: source.clone(),
            cap: rung_cap,
            kit: all_kit_items(toe.kit(), equipment),
            levied: levy_site,
        });
    }
    metas
}

/// Forage: a patch's regrowth at the floor and the peak between the floor and today's stock, turned
/// into hands over the basket rates.
#[allow(clippy::too_many_arguments)] // the row's own inputs
fn forage_input<'a>(
    world: &'a StaffingWorld<'a>,
    band_kit: &'a BandEquipment,
    kit: &KitChoice,
    tile: UVec2,
    floor: f32,
    take_species: &crate::components::TakeSelection,
    crew: f32,
    input: &mut StaffRowInput<'a>,
) {
    let sources = world.sources;
    let Some(patch) = sources.patch(tile) else {
        return;
    };
    let composition: Vec<crate::flora_config::FloraShare> = (sources.ground_of)(tile)
        .map(|ground| {
            crate::forage::tile_flora_composition(
                sources.flora,
                &sources.labor.forage,
                &ground,
                sources.map_seed,
            )
            .into_owned()
        })
        .unwrap_or_default();
    let room = crate::forage::crew_take_room(
        &patch,
        &composition,
        sources.flora,
        &sources.labor.forage,
        take_species,
        floor,
    );
    let equipment = sources.equipment;
    let season = (sources.season_of)(tile);
    let base = sources.labor.forage.per_worker_biomass_capacity;
    let per_hand = move |crew_kit: &KitChoice| {
        crate::forage::forage_per_worker_biomass(
            equipment.forage_per_worker_biomass_capacity(base, crew_kit, band_kit),
            season,
        )
    };
    let bare = per_hand(&equipment.no_kit());
    input.bare_can_work = bare > 0.0;
    // **GROUND THAT REFUSES GATHERING HAS NO TAKE TO STAFF.** A zero season is the gather seam's
    // answer for wild ground off a gathering site (`forage::gather_season`), so the row asks for no
    // take hands: hold, reach and useful takes stay at nothing and only the keepers (and any build on
    // the patch, dealt as a build) are dealt.
    if season <= crate::forage::NO_FORAGE_SEASON {
        input.bare_can_work = false;
        return;
    }
    let items = input.kit_items.clone();
    let coverage = coverage_with(equipment, kit.clone(), band_kit, items, crew);
    input.hands =
        Box::new(move |target, armed| Some(coverage(armed).hands_to_reach(target, per_hand, bare)));
    if room <= NO_TAKE_WANTED {
        return;
    }
    let share = crate::forage::selected_biomass_share(
        &crate::forage::patch_composition(
            &patch,
            &composition,
            sources.flora,
            &sources.labor.forage,
        ),
        take_species,
    );
    let ecology = crate::forage::patch_ecology(&patch, &sources.labor.forage);
    let capacity = patch.carrying_capacity;
    let reseed = sources.labor.forage.reseed_floor_fraction;
    let growth = |stock: f32| {
        crate::fauna::reseeding_logistic_regrowth(stock, capacity, ecology.regrowth_rate, reseed)
            - stock
    };
    let (low, high) = crate::fauna::floor_reach_band(floor, patch.biomass, capacity);
    let hold = growth(floor * capacity).max(0.0) * share;
    let peak = crate::fauna::peak_regrowth_between(capacity, low, high, growth) * share;
    input.hold_take = hold.min(room);
    input.useful_take = room;
    input.reach = ReachTarget::Take(reach_target(peak, room));
}

/// **A CHIEF'S FORAGE OR HUNT ROW IS STAFFED FROM ITS SHARE OF THE ORDER'S WANT** (#860): the hold and
/// reach the managing pass set aside (biomass), never past the room the row's floor leaves. A row the
/// pass gave no share (a pinned or improved row off the set, or at a zero want) is staffed to nobody -
/// its keepers still come.
fn apply_chief_share(input: &mut StaffRowInput<'_>, share: Option<crate::components::KeepShare>) {
    let room = input.useful_take;
    let (hold, take) = share.map_or((NO_TAKE_WANTED, NO_TAKE_WANTED), |share| {
        (share.hold, share.take)
    });
    input.hold_take = hold.min(room);
    input.useful_take = take.min(room);
    input.reach = if take <= NO_TAKE_WANTED {
        ReachTarget::Nothing
    } else {
        ReachTarget::Take(take.min(room))
    };
}

/// `T_reach`: strictly above the peak regrowth, never past the room, and the whole room where
/// nothing regrows to out-take.
fn reach_target(peak: f32, room: f32) -> f32 {
    if peak <= NO_TAKE_WANTED {
        room
    } else {
        (peak * (1.0 + REACH_STRICTLY_ABOVE_PEAK)).min(room)
    }
}

/// Hunt (and pens): the herd's regrowth at the floor on the meat side, the fight and the haul turned
/// into hands over the partly-armed party.
fn hunt_input<'a>(
    world: &'a StaffingWorld<'a>,
    band_kit: &'a BandEquipment,
    kit: &KitChoice,
    fauna_id: &str,
    floor: f32,
    crew: f32,
    input: &mut StaffRowInput<'a>,
) {
    let sources = world.sources;
    input.whole_hands = true;
    let Some(herd) = sources.herd(fauna_id) else {
        return;
    };
    let herd = herd.into_owned();
    let equipment = sources.equipment;
    let fauna = sources.fauna;
    let room = crate::fauna::hunt_crew_room(&herd, fauna, floor);
    let items = input.kit_items.clone();
    let coverage = coverage_with(equipment, kit.clone(), band_kit, items, crew);
    let party_of = move |cov: &KitCoverage, herd: &crate::fauna::Herd| {
        PartyResolution {
            equipment,
            coverage: cov,
            wear: band_kit,
            intrinsic: sources.person,
            tuning: sources.combat.tuning(),
            hunt_injury_damage_per_animal: sources.combat.hunt_injury_damage_per_animal,
            drives_known: sources.drives_known,
        }
        .party_against(Quarry::Mass(herd.body_mass))
    };
    let bare_party = party_of(&coverage(NOBODY), &herd);
    input.bare_can_work = !matches!(
        crate::fauna::FightRate::of(
            &bare_party,
            crate::fauna::herd_fight_stage(&herd, fauna).as_ref(),
            crate::fauna::UNCROWDED_BODIES,
        ),
        crate::fauna::FightRate::CannotWound
    );
    // ⛔ **THE CREW IS READ OFF THE CURVE** (`fauna::CrewCurve`), the one authority the wire's
    // plateau reads too.
    let curves = HuntHands::new(
        sources,
        band_kit,
        kit,
        input.kit_items.clone(),
        input.priority,
        crew,
        &herd,
        floor,
    );
    let hands_within = |room_bound: f32| curves.within(room_bound);
    // ⛔ **A BARE HAND WORKS WHERE IT CANNOT WOUND IF IT BEATS FOR AN ARMED ONE**: the roll lets an
    // unarmed hand widen the party's reach, and the curve counts it where the rise passes the
    // viable-hand floor. A row where a bare hand beside one armed head adds nothing stays bare-idle.
    input.bare_can_work = input.bare_can_work || curves.beaters_add();
    input.hands = hands_within(room);
    if room <= NO_TAKE_WANTED {
        return;
    }
    let capacity = crate::fauna::herd_capacity(&herd, fauna);
    let ecology = crate::fauna::herd_ecology(&herd, fauna);
    let meat = herd.meat_take_fraction();
    let growth = |stock: f32| crate::fauna::regrowth_delta_at(&herd, stock, capacity, &ecology);
    let (low, high) = crate::fauna::floor_reach_band(floor, herd.biomass, capacity);
    let hold = growth(floor * capacity).max(0.0) * meat;
    let peak = crate::fauna::peak_regrowth_between(capacity, low, high, growth) * meat;
    input.hold_take = hold.min(room);
    // **Only a KEPT herd sizes its hold crew on the regrowth** (the keeping's fraction rides a hunter's
    // slack only where the slack reaches it). A wild herd keeps nobody and takes its room this turn:
    // sizing it on a regrowth its room cannot yield dealt bare hands to a row that takes nothing.
    if hold > room && input.keep_hands > NO_HANDS {
        input.sustained = Some(SustainedTake {
            take: hold,
            hands: hands_within(f32::INFINITY),
        });
    }
    input.useful_take = room;
    input.reach = ReachTarget::Take(reach_target(peak, room));
}

/// Extraction: wood regrows and follows the general rule; stone (no regrowth) holds nothing and its
/// reach is the Max in heads.
#[allow(clippy::too_many_arguments)] // the row's own inputs
fn extract_input<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    kit: &KitChoice,
    tile: UVec2,
    material: &str,
    floor: f32,
    crew: f32,
    input: &mut StaffRowInput<'a>,
) {
    let sources = world.sources;
    let Some((working, ground)) = sources.working(tile, material) else {
        return;
    };
    let equipment = sources.equipment;
    let config = sources.extraction;
    let ladder = sources.ladder;
    let payoff = crate::extraction::deposit_payoff(working.standing(), ladder);
    let capacity = crate::extraction::tile_deposit_capacity(config, material, &ground);
    let ground_rate = crate::extraction::tile_deposit_regrowth(config, material, &ground);
    let room =
        crate::extraction::deposit_reachable(working.stock, capacity, ground_rate, &payoff, floor);
    let held = working.standing().held;
    let carry = crate::extraction::DepositCarry::of(sources.carry, sources.materials, material);
    let items = input.kit_items.clone();
    let coverage = coverage_with(equipment, kit.clone(), band_kit, items, crew);
    input.bare_can_work = payoff.yield_per_worker_turn > 0.0;
    let hands_payoff = payoff;
    input.hands = Box::new(move |target, armed| {
        Some(crate::extraction::deposit_crew_needed(
            target,
            held,
            &hands_payoff,
            &coverage(armed),
            equipment,
            band_kit,
            carry.as_ref(),
            0.0,
        ) as f32)
    });
    if room <= crate::extraction::DEPOSIT_EMPTY {
        return;
    }
    let listed = allocation
        .row_order(&LaborTarget::Extract {
            tile,
            material: material.to_string(),
            floor,
        })
        .is_some_and(|kind| kind == material && allocation.chief_owns(material));
    if listed {
        // **A MATERIAL A CHIEF KEEPS ON HAND IS STAFFED FROM ITS ROW'S SHARE OF THE WANT** (#860,
        // #874): the managing pass split the want (the draw plus the deficit spread over
        // `keep_on_hand_refill_turns`) across the sites, each up to what it gives at the order's
        // floor without drawing it down. At or above the target the shares are zero and nobody digs
        // (the row's keepers still come, `keep_hands`); a row off the set has no share and is staffed
        // to nobody. The order's priority ranks the row among the band's work.
        let Some(share) = allocation.keep_share(material, tile) else {
            return;
        };
        if share.take <= NO_TAKE_WANTED {
            return;
        }
        // The store's STEADY crew is its whole share: last turn's draw plus the catch-up
        // (`store_refill_aggressiveness`), the take the managing pass asked of this site.
        input.hold_take = share.take.min(room);
        input.useful_take = share.take.min(room);
        input.reach = ReachTarget::Take(share.take.min(room));
        return;
    }
    if ground_rate <= crate::extraction_config::NEVER_RENEWS {
        // A seam that never renews holds nothing; crewed by hand, its reach is the player's Max in heads.
        let wanted = input.max.map_or(NOBODY, |max| {
            max.saturating_sub(input.keep_hands.ceil() as u32)
        });
        input.reach = ReachTarget::Heads(wanted);
        return;
    }
    let rate = ground_rate * payoff.regrowth_multiplier;
    let seed = config.seed_fraction;
    let growth =
        |stock: f32| crate::extraction::deposit_regrowth(stock, capacity, rate, seed) - stock;
    let floor_stock =
        crate::extraction::deposit_effective_floor(capacity, ground_rate, &payoff, floor);
    let (low, high) = (floor_stock, working.stock.max(floor_stock));
    let hold = growth(floor_stock).max(0.0);
    let peak = crate::fauna::peak_regrowth_between(capacity, low, high, growth);
    input.hold_take = hold.min(room);
    input.useful_take = room;
    input.reach = ReachTarget::Take(reach_target(peak, room));
}

/// **WHAT A FORAGE OR HUNT SOURCE WOULD GIVE A CHIEF'S ROW** - the staffing's own reading of the
/// source ([`forage_input`] / [`hunt_input`], so the answer is the one the deal will use), probed
/// before any row exists.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct SourceProbe {
    /// Whether anyone the band can field takes anything from the source at the floor: there is room
    /// above it and a crew (kitted as the band is) reaches the take. A herd the kit cannot wound is
    /// not viable.
    pub viable: bool,
    /// What the source gives a turn at the floor without being drawn down, in biomass.
    pub sustainable: f32,
    /// The most the chief may ask of the source a turn, in biomass: its regrowth at the floor
    /// ([`Self::sustainable`]) plus the stock standing above the floor spread over the refill turns.
    /// The floor stays the floor - the chief never draws the source below it.
    pub cap: f32,
    /// What one hand of the best-kitted crew takes a turn (biomass), at the [`Self::cap`] take - the
    /// rate the band's kit and carry really give a worker on this source.
    pub per_hand: f32,
    /// The crew that holds the source at its floor, KITTED ([`hold_heads`] with every head armed): the crew a chief food
    /// row is priced at, the same figure the deal reads off the row once it stands.
    pub hold_crew: u32,
    /// Whether a bare-handed crew takes anything from the source (a gather needs its basket, a herd the kit that wounds it).
    pub bare_can_work: bool,
    /// Food units a unit of biomass is worth (`0` where the source pays none).
    pub food_rate: f32,
    /// Fodder units a unit of biomass is worth (`0` where the source pays none).
    pub fodder_rate: f32,
}

/// Probe the forage or hunt source `target` names at its own floor for a crew of up to `crew`
/// hands armed as far as the band's gear goes. `None` for any other target and for a source that is
/// gone.
pub(crate) fn probe_source(
    sources: &ClaimSources<'_>,
    band_kit: &BandEquipment,
    target: &LaborTarget,
    crew: f32,
    refill_turns: f32,
) -> Option<SourceProbe> {
    let tile_improvements = crate::tile_improvement::TileImprovementRegistry::default();
    let roads = crate::routes::RoadRegistry::default();
    let can_progress = |_: &crate::components::BuildDeclaration| false;
    let on_hand = |_: &str| 0.0_f32;
    let no_bench = crate::systems::BenchPlan::default();
    let world = StaffingWorld {
        sources,
        tile_improvements: &tile_improvements,
        roads: &roads,
        band: None,
        camp: None,
        build_can_progress: &can_progress,
        on_hand: &on_hand,
        levy: None,
        bench: &no_bench,
        commit_floor: false,
    };
    let kit = sources.equipment.default_kit(target.kit_job());
    let kit_items = live_kit_items(&kit, band_kit, &world);
    let mut input = StaffRowInput {
        new_site: false,
        food_site: false,
        kit_wants: Vec::new(),
        gear_makes: Vec::new(),
        crafters_per_item: NOBODY,
        draws_down: false,
        priority: SourcePriority::default(),
        max: None,
        keep_hands: NO_HANDS,
        hold_take: NO_TAKE_WANTED,
        useful_take: NO_TAKE_WANTED,
        reach: ReachTarget::Nothing,
        kit_items,
        hands: Box::new(|_, _| Some(0.0)),
        bare_can_work: false,
        distance: NOBODY,
        is_build: false,
        is_bench: false,
        spare_hands_only: false,
        kitless: false,
        tile: None,
        whole_hands: false,
        sustained: None,
        levy: false,
    };
    let (food_rate, fodder_rate) = match target {
        LaborTarget::Forage {
            tile,
            floor,
            take_species,
            ..
        } => {
            let patch = sources.patch(*tile)?;
            let composition: Vec<crate::flora_config::FloraShare> = (sources.ground_of)(*tile)
                .map(|ground| {
                    crate::forage::tile_flora_composition(
                        sources.flora,
                        &sources.labor.forage,
                        &ground,
                        sources.map_seed,
                    )
                    .into_owned()
                })
                .unwrap_or_default();
            let rates = (
                crate::forage::patch_provisions_per_biomass(
                    &patch,
                    &composition,
                    sources.flora,
                    &sources.labor.forage,
                ),
                crate::forage::patch_fodder_per_biomass(
                    &patch,
                    &composition,
                    sources.flora,
                    &sources.labor.forage,
                ),
            );
            forage_input(
                &world,
                band_kit,
                &kit,
                *tile,
                *floor,
                take_species,
                crew,
                &mut input,
            );
            rates
        }
        LaborTarget::Hunt {
            fauna_id, floor, ..
        } => {
            let herd = sources.herd(fauna_id)?;
            let food = sources
                .fauna
                .hunt_yield_for(&herd.species)
                .provisions_per_biomass;
            hunt_input(&world, band_kit, &kit, fauna_id, *floor, crew, &mut input);
            (food, 0.0)
        }
        _ => return None,
    };
    let sustainable = input.hold_take.max(NO_TAKE_WANTED);
    // The stock above the floor (`useful_take` is the room the floor leaves) is spread over the refill
    // turns; the floor itself is never drawn below.
    let cap = (sustainable + input.useful_take.max(NO_TAKE_WANTED) / refill_turns.max(1.0))
        .min(sustainable.max(input.useful_take));
    let armed = crew as u32;
    let hands = (input.hands)(cap, armed);
    let reaches = cap > NO_TAKE_WANTED && hands.is_some();
    let per_hand = hands
        .filter(|hands| *hands > NO_HANDS)
        .map_or(NO_TAKE_WANTED, |hands| {
            cap / hands.max(AT_LEAST_ONE_HAND as f32)
        });
    Some(SourceProbe {
        viable: reaches && input.useful_take > NO_TAKE_WANTED,
        sustainable,
        cap,
        per_hand,
        hold_crew: hold_heads(&input, EVERY_HEAD_ARMED),
        bare_can_work: input.bare_can_work,
        food_rate,
        fodder_rate,
    })
}

/// Where `band` is camped, read the way the labor pass reads it; `None` where the world has no map.
/// The tribe's levy plan for `band` as the command path reads it (`None` in no tribe).
fn levy_of_band(world: &bevy::prelude::World, band: bevy::prelude::Entity) -> Option<LevyPlan> {
    let id = *world.get::<BandId>(band)?;
    let registry = world.get_resource::<crate::tribe::TribeRegistry>()?;
    let config = world.get_resource::<crate::leadership_config::LeadershipConfigHandle>()?;
    let own_leader = world
        .get::<crate::leadership::BandLeadership>(band)
        .is_some_and(|leadership| leadership.leader.is_some());
    let ladder = world.get_resource::<crate::LadderConfigHandle>()?.get();
    crate::tribe_levy::levy_plan(registry, &config.get(), &ladder, id, own_leader)
}

pub(crate) fn camp_of(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> Option<CampSite> {
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let position = world
        .get::<crate::components::Tile>(cohort.current_tile)?
        .position;
    let grid_width = world
        .get_resource::<crate::resources::TileRegistry>()?
        .width;
    let wrap_horizontal = world
        .get_resource::<crate::resources::SimulationConfig>()?
        .map_topology
        .wrap_horizontal;
    let ground = crate::travel::TravelGrounds::in_world(world)
        .ground(cohort.faction, crate::travel::Traveller::WorkParty.class());
    Some(CampSite {
        position,
        grid_width,
        wrap_horizontal,
        ground,
    })
}

/// **WHETHER A BUILD OF THE BAND'S OWN IS STILL SHORT OF ITS BUILDERS AND COULD TAKE THEM** - read off
/// the band's last staffing: a declared build (not one on a site the tribe levies) whose published
/// crew is under its cap and which can make progress this turn (no refusing gate, no materials stall).
/// The chief waits on it before he offers another build.
pub fn band_has_a_build_short_of_builders(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> bool {
    with_band_staffing(world, band, |staffing, allocation, _, _, _| {
        allocation.builds.iter().any(|declaration| {
            let levied = staffing
                .levy
                .as_ref()
                .is_some_and(|plan| plan.levies_build(allocation, &declaration.source));
            // **A forageable site's harvest crew is part of "full"**: its chief row holds fewer heads
            // than the full harvest crew the food order asked for there (`keep_build_sites`).
            let harvest_short = match &declaration.source {
                BuildSource::Patch(tile) => {
                    let key = format!("f:{},{}", tile.x, tile.y);
                    allocation.keep_build_sites.get(&key).is_some_and(|wanted| {
                        let held = allocation
                            .assignments
                            .iter()
                            .find(|row| {
                                crate::keep_on_hand::source_key(&row.target).as_deref()
                                    == Some(key.as_str())
                            })
                            .map_or(0, |row| row.staffing.total());
                        held < *wanted
                    })
                }
                _ => false,
            };
            // **The tool crafters are the third part of "full"**: a kit order for the gear the build
            // (or its site's harvest crew) lacks that holds fewer crafters than the kit step sized it to.
            let builders_short = allocation
                .build_crews
                .iter()
                .find(|(source, _)| *source == declaration.source)
                .is_some_and(|(_, crew)| crew.total() < crew.cap);
            !levied
                && (builders_short || harvest_short)
                && (staffing.build_can_progress)(declaration)
        })
    })
    .unwrap_or(false)
}

/// **THE HANDS HELD FOR THE BAND'S JOBS**, priced by [`price_food_row`]: the heads held for the jobs the deal funds in
/// full (a build's builders, a food row's steady crew past its keepers) and the tool crafters held for the gear those
/// crews lack beyond the shelf.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct JobsReserved {
    pub heads: u32,
    pub crafters: u32,
}

/// **THE IMPROVEMENTS THE OFFER'S APPROVAL WOULD PLACE**, on a copy of the registry: a declared tile or band build whose
/// improvement the registry does not hold yet is placed at its branch's root the way `commit_approval` places it, so the
/// keepers its record owes ([`tile_keepers`], [`band_keepers`]) are in the gate's deals. `None` where nothing is missing.
fn staged_improvements(
    world: &bevy::prelude::World,
    faction: crate::FactionId,
    band: Option<BandId>,
    allocation: &LaborAllocation,
) -> Option<crate::tile_improvement::TileImprovementRegistry> {
    let registry = world.get_resource::<crate::tile_improvement::TileImprovementRegistry>()?;
    let ladder = world
        .get_resource::<crate::intensification::LadderConfigHandle>()?
        .get();
    let mut staged: Option<crate::tile_improvement::TileImprovementRegistry> = None;
    for declaration in &allocation.builds {
        match &declaration.source {
            BuildSource::Tile { tile, branch } if registry.get(*tile, *branch).is_none() => {
                staged.get_or_insert_with(|| registry.clone()).place_owned(
                    *tile,
                    *branch,
                    faction,
                    band.map(crate::tile_improvement::StoreOwner::Band),
                    &ladder,
                );
            }
            BuildSource::Band { band, branch }
                if registry.bands().get(*band, *branch).is_none() =>
            {
                staged
                    .get_or_insert_with(|| registry.clone())
                    .bands_mut()
                    .place(*band, *branch, &ladder);
            }
            _ => {}
        }
    }
    staged
}

/// **THE UNITS OF GEAR THE CHIEF'S JOBS LACK**, per item: the kit items his listed food rows (`keeps_food_up`) and the
/// builds declared on the band (the tribe's levied builds are its own to suggest) want at their full kitted crews (a row's hold crew, the crew the chief's listing sized it to,
/// under its Max; a build's builder cap), less what the shelf holds live. This is what the bench is asked to make; it never orders hands.
pub fn committed_gear_lacks<'a>(
    world: &'a StaffingWorld<'a>,
    allocation: &LaborAllocation,
    band_kit: &'a BandEquipment,
    available: u32,
) -> BTreeMap<Arc<str>, u32> {
    let equipment = world.sources.equipment;
    let inputs = build_staff_inputs(world, allocation, band_kit, available);
    let source_rows = inputs.targets.len();
    let mut wants: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    let mut want = |heads: u32, items: &[(Arc<str>, u32)]| {
        for (item, people) in items {
            *wants.entry(Arc::clone(item)).or_insert(NOBODY) += units_for(heads, *people);
        }
    };
    for (at, target) in inputs.targets.iter().enumerate() {
        if !allocation.keeps_food_up(target) {
            continue;
        }
        let row = &inputs.rows[at];
        let heads = hold_heads(row, EVERY_HEAD_ARMED).min(cap_of(row));
        want(heads, &all_kit_items(&inputs.kits[at], equipment));
    }
    for (offset, meta) in inputs.builds.iter().enumerate() {
        if meta.levied {
            continue;
        }
        let row = &inputs.rows[source_rows + offset];
        let heads = cap_of(row);
        want(heads, &meta.kit);
    }
    wants
        .into_iter()
        .filter_map(|(item, units)| {
            let lack = units.saturating_sub(band_kit.live_units(&item, equipment));
            (lack > NOBODY).then_some((item, lack))
        })
        .collect()
}

/// **WHAT THE PASS AND THE BAND'S OWN FIGURES TELL THE CHIEF'S GEAR SIZING**, per item a known recipe
/// makes: struck by [`GearFacts::strike`] from the band's saved brief, its stored goals, its live kit
/// and what its stock can draw. Plain values, so [`chief_gear_sizings`] is pure.
#[derive(Debug, Clone, Default)]
pub struct GearFacts {
    /// What the last pass told the bench (empty: nothing told).
    pub brief: crate::logistics::BenchBrief,
    /// The band's EXPLICIT stored goals ([`LaborAllocation::goals`]), in units.
    pub goals: BTreeMap<String, u32>,
    /// Live units the band holds, per item.
    pub live: BTreeMap<String, u32>,
    /// Items whose recipe can draw one item from the band's stock right now.
    pub drawable: std::collections::BTreeSet<String>,
    /// Whether the band has hands with nothing to do (the last staffing's idle plus the crews at
    /// spare-only orders).
    pub idle_hands: bool,
    /// **The militiamen no weapon arms** (#1077), on the item the militia are armed with
    /// (`army_weapon`): the militia's whole share of what the chief's bench makes, never the
    /// unlimited plan's.
    pub militia: BTreeMap<String, u32>,
}

impl GearFacts {
    /// Strike the facts for every item `gear` has a recipe for.
    #[allow(clippy::too_many_arguments)] // one band's kit, stock, three tables and its brief
    pub fn strike(
        gear: &crate::food_orders::GearCrafters,
        brief: crate::logistics::BenchBrief,
        allocation: &LaborAllocation,
        band_kit: &BandEquipment,
        store: &crate::components::LocalStore,
        recipes: &crate::recipes_config::RecipesConfig,
        materials: &crate::materials_config::MaterialsConfig,
        equipment: &crate::equipment_config::EquipmentConfig,
        idle_hands: bool,
        militia: &crate::battle::MilitiaNeed,
    ) -> Self {
        let mut facts = Self {
            brief,
            goals: allocation.goals.clone(),
            idle_hands,
            ..Self::default()
        };
        if let (Some(item), true) = (equipment.army_weapon.as_deref(), militia.short > 0) {
            facts.militia.insert(item.to_string(), militia.short);
        }
        for (item, recipe_id) in &gear.recipe_of {
            facts
                .live
                .insert(item.clone(), band_kit.live_units(item, equipment));
            if crate::systems::recipe_is_drawable(
                recipe_id, store, recipes, materials, equipment, band_kit,
            ) {
                facts.drawable.insert(item.clone());
            }
        }
        facts
    }
}

/// **WHAT THE CHIEF'S ORDER FOR ONE ITEM IS SIZED TO** (#1079, part E): his own people's need, what a
/// neighbour asked of his bench, or spare kit made up to his goal. The order is sized to
/// `need + neighbour`, or to `spare` when both are 0.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct GearSizing {
    pub need: u32,
    pub neighbour: u32,
    /// The militiamen no weapon arms (#1077): sized only when no need or neighbour is.
    pub militia: u32,
    pub spare: u32,
}

impl GearSizing {
    /// The units the order owes.
    pub fn units(&self) -> u32 {
        if self.need + self.neighbour > NOBODY {
            self.need + self.neighbour
        } else if self.militia > NOBODY {
            self.militia
        } else {
            self.spare
        }
    }

    /// Why the order exists: need first, then a neighbour's, then the militia's, else spare.
    pub fn purpose(&self) -> crate::components::ChiefOrderPurpose {
        use crate::components::ChiefOrderPurpose;
        if self.need > NOBODY {
            ChiefOrderPurpose::Need
        } else if self.neighbour > NOBODY {
            ChiefOrderPurpose::Neighbour
        } else if self.militia > NOBODY {
            ChiefOrderPurpose::Militia
        } else {
            ChiefOrderPurpose::Spare
        }
    }
}

/// **THE PRIORITY A CHIEF'S ORDER OPENS AT**: Normal for a need, Low for the two stock-keeping orders,
/// which only hands with nothing else to do work ([`crate::components::BenchOrder::is_spare_hands_only`]).
pub fn opening_priority(purpose: crate::components::ChiefOrderPurpose) -> SourcePriority {
    match purpose {
        crate::components::ChiefOrderPurpose::Need => SourcePriority::Normal,
        crate::components::ChiefOrderPurpose::Neighbour
        | crate::components::ChiefOrderPurpose::Spare
        | crate::components::ChiefOrderPurpose::Militia => SourcePriority::Low,
    }
}

/// **THE ONE FUNCTION THAT SIZES THE CHIEF'S GEAR ORDERS** - the labor pass and [`queue_chief_gear`]
/// both call it. For every item a known recipe makes:
///
/// - `need = committed lack`: people going without are need, whoever they are; then
///   capped at `goal - live` when the band has an EXPLICIT stored goal, then less the spares
///   neighbours would give;
/// - `neighbour = units neighbours asked of this bench, less max(0, live - keep)` (the same `keep` the
///   delivery gives down to, so a made item is neither undelivered nor re-made);
/// - `spare = max(0, max(kit goal, brief hands) - live)`, only when this item's need and neighbour are 0, no item on this
///   bench has a neighbour's order, one item can be drawn from stock now, and the band has idle hands
///   or the Spare order already stands.
pub fn chief_gear_sizings(
    gear: &crate::food_orders::GearCrafters,
    lacks: &BTreeMap<Arc<str>, u32>,
    facts: &GearFacts,
    bench: &crate::components::BandBench,
) -> BTreeMap<String, GearSizing> {
    use crate::components::ChiefOrderPurpose;
    let brief = &facts.brief;
    let mut sizings: BTreeMap<String, GearSizing> = gear
        .recipe_of
        .keys()
        .map(|item| {
            let live = facts.live.get(item).copied().unwrap_or(NOBODY);
            let lack = lacks.get(item.as_str()).copied().unwrap_or(NOBODY);
            let mut need = lack;
            if let Some(goal) = facts.goals.get(item) {
                need = need.min(goal.saturating_sub(live));
            }
            need = need.saturating_sub(brief.spares.get(item).copied().unwrap_or(NOBODY));
            let keep = brief.keep.get(item).copied().unwrap_or(NOBODY);
            let neighbour = brief
                .made_for_others(item)
                .saturating_sub(live.saturating_sub(keep));
            (
                item.clone(),
                GearSizing {
                    need,
                    neighbour,
                    militia: facts.militia.get(item).copied().unwrap_or(NOBODY),
                    spare: NOBODY,
                },
            )
        })
        .collect();
    let any_neighbour = sizings.values().any(|sizing| sizing.neighbour > NOBODY);
    for (item, sizing) in &mut sizings {
        if sizing.need > NOBODY
            || sizing.neighbour > NOBODY
            || sizing.militia > NOBODY
            || any_neighbour
        {
            continue;
        }
        let live = facts.live.get(item).copied().unwrap_or(NOBODY);
        let standing = bench.orders.iter().any(|order| {
            order.by_chief && order.purpose == ChiefOrderPurpose::Spare && {
                gear.recipe_of.get(item) == Some(&order.recipe_id)
            }
        });
        if facts.drawable.contains(item) && (facts.idle_hands || standing) {
            let goal = brief.kit_goals.get(item).copied().unwrap_or(NOBODY);
            let hands = brief.hands.get(item).copied().unwrap_or(NOBODY);
            sizing.spare = goal.max(hands).saturating_sub(live);
        }
    }
    sizings
}

/// **THE CHIEF QUEUES THE GEAR HIS JOBS LACK, BEFORE THE DEAL**: a bench order for every item a known recipe makes, sized by
/// [`chief_gear_sizings`] and queued by [`crate::auto_craft::ensure_gear_order`] whether or not the band's auto-craft is on
/// (the job is his). An item no known recipe makes queues nothing. `resize_autos` says whether an Auto-fill order on an item
/// the chief has nothing to size is cut to what is in flight (the labor pass does; a command's restaff with nothing lacking
/// leaves it standing). Returns whether the bench changed.
pub fn queue_chief_gear_orders(
    bench: &mut crate::components::BandBench,
    recipes: &crate::recipes_config::RecipesConfig,
    gear: &crate::food_orders::GearCrafters,
    lacks: &BTreeMap<Arc<str>, u32>,
    facts: &GearFacts,
    resize_autos: bool,
) -> bool {
    let sizings = chief_gear_sizings(gear, lacks, facts, bench);
    let mut changed = false;
    // Every item a known recipe makes, not only the ones lacking: an item nobody lacks any more cuts its order to
    // what is already in flight, so no crafter is held for kit nobody needs.
    for (item, recipe_id) in &gear.recipe_of {
        let sizing = sizings.get(item).copied().unwrap_or_default();
        let chiefs_own = bench
            .orders
            .iter()
            .any(|order| order.by_chief && gear.recipe_of.get(item) == Some(&order.recipe_id));
        if !resize_autos && sizing.units() == 0 && !chiefs_own {
            continue;
        }
        changed |= crate::auto_craft::ensure_gear_order(bench, recipes, item, recipe_id, sizing);
    }
    changed
}

/// **THE UNITS OF GEAR A CHIEF BAND'S JOBS LACK**, read off the world as the band stands (the pass's
/// [`crate::auto_craft::band_gear_lacks`] starts here).
pub fn chief_committed_gear_lacks(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> BTreeMap<Arc<str>, u32> {
    let Some(allocation) = world.get::<LaborAllocation>(band) else {
        return BTreeMap::new();
    };
    let bench = world.get::<crate::components::BandBench>(band);
    with_band_staffing_over(
        world,
        band,
        allocation.clone(),
        bench,
        None,
        false,
        false,
        None,
        |staffing, allocation, band_kit, _pool, available| {
            committed_gear_lacks(staffing, allocation, band_kit, available)
        },
    )
    .unwrap_or_default()
}

/// **WHAT A FACTION'S BAND KNOWS HOW TO MAKE**, as the chief's gear sizing and the pass's maker choice read it: per
/// equipment item, the first recipe whose crafts the people know ([`crate::food_orders::GearCrafters`], no bench orders).
pub fn band_gear_crafters(
    world: &bevy::prelude::World,
    faction: crate::FactionId,
    recipes: &crate::recipes_config::RecipesConfig,
) -> crate::food_orders::GearCrafters {
    crate::food_orders::GearCrafters::of(
        recipes,
        &|craft: &str| match (
            world.get_resource::<crate::DiscoveryProgressLedger>(),
            world.get_resource::<crate::intensification::LadderConfigHandle>(),
        ) {
            (Some(ledger), Some(ladder)) => {
                crate::crafting::craft_discovery_id(craft).is_some_and(|id| {
                    crate::intensification::knows(
                        ledger,
                        faction,
                        id,
                        ladder.get().knowledge.completion_threshold,
                    )
                })
            }
            _ => false,
        },
        None,
    )
}

/// [`queue_chief_gear_orders`] for the world-reading paths (the command restaff, the offer gate's deals): the lack is
/// read through [`with_band_staffing_over`] over `allocation` and `bench` as the deal will see them, and the orders are
/// queued into `bench`.
pub(crate) fn queue_chief_gear(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    allocation: &LaborAllocation,
    bench: &mut crate::components::BandBench,
    workers: Option<u32>,
    commit_floor: bool,
    staged_improvements: Option<&crate::tile_improvement::TileImprovementRegistry>,
) -> bool {
    let Some(cohort) = world.get::<crate::components::PopulationCohort>(band) else {
        return false;
    };
    let faction = cohort.faction;
    let recipes = world
        .get_resource::<crate::recipes_config::RecipesConfigHandle>()
        .map_or_else(
            crate::recipes_config::RecipesConfig::builtin,
            crate::recipes_config::RecipesConfigHandle::get,
        );
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(
            crate::materials_config::MaterialsConfig::builtin,
            crate::materials_config::MaterialsConfigHandle::get,
        );
    let gear = band_gear_crafters(world, faction, &recipes);
    let brief = crate::logistics_pass::band_brief(world, band);
    let idle_hands =
        crate::components::BandWorkforce::resolve(Some(cohort), Some(allocation), Some(&*bench))
            .idle()
            + bench.spare_crew_total()
            > NOBODY;
    let Some((lacks, facts)) = with_band_staffing_over(
        world,
        band,
        allocation.clone(),
        Some(&*bench),
        workers,
        commit_floor,
        workers.is_some(),
        staged_improvements,
        |staffing, allocation, band_kit, _pool, available| {
            let equipment = staffing.sources.equipment;
            (
                committed_gear_lacks(staffing, allocation, band_kit, available),
                GearFacts::strike(
                    &gear,
                    brief,
                    allocation,
                    band_kit,
                    &cohort.stores,
                    &recipes,
                    &materials,
                    equipment,
                    idle_hands,
                    &crate::logistics_pass::world_militia_need(world, band, equipment, band_kit),
                ),
            )
        },
    ) else {
        return false;
    };
    let resize_autos = !lacks.is_empty();
    queue_chief_gear_orders(bench, &recipes, &gear, &lacks, &facts, resize_autos)
}

/// **THE GATE IS THE DEAL**: whether the band, with `allocation` (its own plus the build an offer would declare), crews
/// every declared build that can progress to its full builder cap when the deal runs - both times it runs before the
/// player sees the next turn. The two are the approval's own restaff (the managing passes, then the closest-first deal,
/// [`restaff_band`]) and the turn's labor pass after it (the managing passes reading the crews the restaff stamped and
/// the bench it wrote, then the deal). Each is the code the game runs, on the state the game leaves: the gate calls
/// [`manage_over`] and [`staff_rows_settled`] and carries the bench the first staffing wrote into the second. A build
/// the deal leaves short of builders is farther than the sites the hands were spent on, and the offer is not made.
pub fn builds_held_in_full(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    allocation: LaborAllocation,
) -> bool {
    let Some(cohort) = world.get::<crate::components::PopulationCohort>(band) else {
        return true;
    };
    let band_id = world.get::<BandId>(band).copied();
    // The approval's restaff reads the rivals' rows as the world holds them; the labor pass after it runs
    // `settle_chief_sources` first, so its deal reads the rows that settle leaves.
    let rivals = crate::source_holders::SourceHolders::from_world(world)
        .with_reservations(world)
        .for_band(band_id, cohort.faction);
    let settled = settled_chief_allocations(world);
    let settled_rivals = crate::source_holders::SourceHolders::from_world_over(world, &settled)
        .with_reservations(world)
        .for_band(band_id, cohort.faction);
    let mut bench = world.get::<crate::components::BandBench>(band).cloned();
    let staged = staged_improvements(world, cohort.faction, band_id, &allocation);
    let expected = expected_workers_at_the_next_labor_pass(world, band);
    // The approval seeds the declared build's source before its restaff; the deal reads those yield rows.
    let mut allocation = allocation;
    crate::yield_seed::seed_new_builds(world, band, &mut allocation);
    let mut standing = allocation;
    for (deal, deal_rivals) in [&rivals, &settled_rivals].into_iter().enumerate() {
        // The approval's own restaff deals the hands the band has now; the labor pass after it deals the hands the
        // coming turn's demographics leave.
        let workers = (deal == LABOR_PASS_DEAL).then_some(expected).flatten();
        let Some(managed) =
            manage_over(world, band, standing, deal_rivals, bench.as_ref(), workers)
        else {
            return true;
        };
        if let Some(bench) = bench.as_mut() {
            queue_chief_gear(world, band, &managed, bench, workers, true, staged.as_ref());
        }
        let Some(staffed) = with_band_staffing_over(
            world,
            band,
            managed.clone(),
            bench.as_ref(),
            workers,
            true,
            workers.is_some(),
            staged.as_ref(),
            |staffing_world, allocation, kit, pool, available| {
                staff_rows_settled(staffing_world, allocation, kit, pool, available, NOBODY)
            },
        ) else {
            return true;
        };
        if let Some(bench) = bench.as_mut() {
            staffed.apply_bench(bench);
        }
        standing = managed;
        staffed.clone().apply_to(&mut standing, NOBODY);
        // **Held in full**: no build that can progress holds fewer builders than the rung's cap.
        if staffed.builds.iter().any(|(source, crew)| {
            !staffed.stalled_builds.contains(source) && crew.total() < crew.cap
        }) {
            return false;
        }
    }
    true
}

/// **THE WORKING-AGE HANDS THE BAND WILL HAVE AT THE NEXT LABOR PASS**: the sim's own demographic forecast
/// ([`crate::systems::expected_working_next_turn`]) over the band's brackets, the tile it lives on and the world's
/// population cap. `None` where any of those is not in the world, which reads as the hands it has now.
fn expected_workers_at_the_next_labor_pass(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> Option<u32> {
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let demographics =
        world.get_resource::<crate::demographics_config::DemographicsConfigHandle>()?;
    let cap = world
        .get_resource::<crate::resources::SimulationConfig>()?
        .population_cap;
    let temperature = world
        .get::<crate::components::Tile>(cohort.home)?
        .temperature;
    Some(crate::systems::expected_working_next_turn(
        cohort,
        temperature,
        cap,
        &demographics.get(),
    ))
}

/// Which of the gate's deals is the labor pass (the second).
const LABOR_PASS_DEAL: usize = 1;

/// **WHETHER THE BAND'S DECLARED BUILD ON `source` CAN MAKE PROGRESS** (open to builders: no refusing
/// gate, no materials stall, not already standing), by the one predicate staffing deals builders
/// through. `false` where the band declares no build there.
pub(crate) fn band_build_can_progress(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    source: &BuildSource,
) -> bool {
    with_band_staffing(world, band, |staffing, allocation, _, _, _| {
        allocation
            .builds
            .iter()
            .find(|declaration| declaration.source == *source)
            .is_some_and(|declaration| (staffing.build_can_progress)(declaration))
    })
    .unwrap_or(false)
}

/// Run `body` over a band's staffing context: the world as the labor pass reads it, regrow-first,
/// the band's allocation, its gear, the pool and the working crew. `None` where the band has no
/// cohort or allocation.
fn with_band_staffing<R>(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    body: impl FnOnce(&StaffingWorld<'_>, &LaborAllocation, &BandEquipment, u32, u32) -> R,
) -> Option<R> {
    let allocation = world.get::<LaborAllocation>(band)?.clone();
    with_band_staffing_over(
        world, band, allocation, None, None, false, false, None, body,
    )
}

/// [`with_band_staffing`] over an allocation the caller supplies instead of the one the band holds -
/// the seam the compose sheet's dry run (`staffing_preview`) staffs a COPY through. Everything but
/// the allocation is read from the world exactly as the command path reads it. `kit_next_turn` reads the shelf as the
/// coming turn's wear leaves it ([`BandEquipment::after_a_turns_wear`]), for the offer gate's deal of the next labor pass.
#[allow(clippy::too_many_arguments)] // the staffing context's own overrides plus the body that reads it
pub(crate) fn with_band_staffing_over<R>(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    allocation: LaborAllocation,
    bench_override: Option<&crate::components::BandBench>,
    workers_override: Option<u32>,
    commit_floor: bool,
    kit_next_turn: bool,
    staged_improvements: Option<&crate::tile_improvement::TileImprovementRegistry>,
    body: impl FnOnce(&StaffingWorld<'_>, &LaborAllocation, &BandEquipment, u32, u32) -> R,
) -> Option<R> {
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let faction = cohort.faction;
    let available = workers_override.unwrap_or_else(|| cohort.work_pool());
    let band_id = world.get::<BandId>(band).copied();
    let camp = camp_of(world, band);
    let pool = staffable_pool(&allocation, available);
    let equipment = world
        .get_resource::<crate::EquipmentConfigHandle>()
        .map_or_else(
            crate::equipment_config::EquipmentConfig::builtin,
            crate::EquipmentConfigHandle::get,
        );
    let band_kit = world
        .get::<BandEquipment>(band)
        .cloned()
        .unwrap_or_else(|| BandEquipment::start_stocked_for(&equipment, available as f32));
    let band_kit = if kit_next_turn {
        band_kit.after_a_turns_wear(&equipment)
    } else {
        band_kit
    };
    let no_improvements = crate::tile_improvement::TileImprovementRegistry::default();
    let no_roads = crate::routes::RoadRegistry::default();
    let no_discovery = crate::resources::DiscoveryProgressLedger::default();
    let no_sites = crate::resources::FoodSiteRegistry::default();
    let no_belief = crate::belief::BeliefRegistry::default();
    let stores = &cohort.stores;
    Some(crate::take_claims::with_world_sources(
        world,
        faction,
        |sources| {
            let tile_improvements = staged_improvements
                .or_else(|| {
                    world.get_resource::<crate::tile_improvement::TileImprovementRegistry>()
                })
                .unwrap_or(&no_improvements);
            let roads = world
                .get_resource::<crate::routes::RoadRegistry>()
                .unwrap_or(&no_roads);
            let grid = world
                .get_resource::<crate::resources::TileRegistry>()
                .map_or((0, 0), |tiles| (tiles.width, tiles.height));
            let wrap_horizontal = world
                .get_resource::<crate::resources::SimulationConfig>()
                .is_some_and(|config| config.map_topology.wrap_horizontal);
            let progress_context = crate::systems::BuildProgressContext {
                led: band_has_a_leader(world, band),
                sources,
                roads,
                tile_improvements,
                band_id,
                faction,
                discovery: world
                    .get_resource::<crate::resources::DiscoveryProgressLedger>()
                    .unwrap_or(&no_discovery),
                knowledge_threshold: sources.ladder.knowledge.completion_threshold,
                food_sites: world
                    .get_resource::<crate::resources::FoodSiteRegistry>()
                    .unwrap_or(&no_sites),
                grid,
                wrap_horizontal,
                stores,
                belief: world
                    .get_resource::<crate::belief::BeliefRegistry>()
                    .unwrap_or(&no_belief),
            };
            let can_progress = |declaration: &crate::components::BuildDeclaration| {
                crate::systems::declared_build_can_progress(
                    &progress_context,
                    &allocation,
                    declaration,
                )
            };
            let on_hand = |material: &str| stores.material_total(material).to_f32();
            let recipes = world
                .get_resource::<crate::recipes_config::RecipesConfigHandle>()
                .map_or_else(
                    crate::recipes_config::RecipesConfig::builtin,
                    crate::recipes_config::RecipesConfigHandle::get,
                );
            let bench_plan = bench_override
                .or_else(|| world.get::<crate::components::BandBench>(band))
                .map(|bench| {
                    crate::systems::bench_plan(
                        bench,
                        stores,
                        &recipes,
                        sources.materials,
                        sources.equipment,
                        &band_kit,
                    )
                })
                .unwrap_or_default();
            let staffing_world = StaffingWorld {
                sources,
                tile_improvements,
                roads,
                band: band_id,
                camp,
                build_can_progress: &can_progress,
                on_hand: &on_hand,
                levy: levy_of_band(world, band),
                bench: &bench_plan,
                commit_floor,
            };
            body(&staffing_world, &allocation, &band_kit, pool, available)
        },
    ))
}

/// **THE FENCE ON THE SITES `band`'S CHIEF PICKS**, in hex steps: the band's local range
/// ([`crate::supply_network_config::SupplyNetworkConfig::local_range`]), messengers and tribe
/// membership read off the world the way the labor pass reads them.
pub(crate) fn chief_fence_tiles(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    supply: &crate::supply_network_config::SupplyNetworkConfig,
) -> u32 {
    let faction = world
        .get::<crate::components::PopulationCohort>(band)
        .map(|cohort| cohort.faction);
    let knows_messengers = match (
        faction,
        world.get_resource::<crate::DiscoveryProgressLedger>(),
        world.get_resource::<crate::intensification::LadderConfigHandle>(),
    ) {
        (Some(faction), Some(ledger), Some(ladder)) => {
            crate::messengers::knows_messengers(ledger, faction, &ladder.get().knowledge)
        }
        _ => false,
    };
    let in_tribe = world
        .get::<BandId>(band)
        .zip(world.get_resource::<crate::tribe::TribeRegistry>())
        .is_some_and(|(id, tribes)| tribes.tribe_of(*id).is_some());
    supply.local_range(knows_messengers, in_tribe)
}

/// **THE CHIEF'S SITE READINGS FOR `band`** - the sources, the band's gear, its camp and the walk from
/// camp to a tile (road bonus included), exactly as the managing pass reads them, handed to `read`. The
/// proposals rank a build by what its site brings home after the walk through this.
pub(crate) fn with_dig_site_inputs<R>(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    read: impl FnOnce(&crate::keep_on_hand::DigSiteInputs<'_>) -> R,
) -> Option<R> {
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let faction = cohort.faction;
    let camp = camp_of(world, band);
    let equipment = world
        .get_resource::<crate::EquipmentConfigHandle>()
        .map_or_else(
            crate::equipment_config::EquipmentConfig::builtin,
            crate::EquipmentConfigHandle::get,
        );
    let available = cohort.work_pool();
    let band_kit = world
        .get::<BandEquipment>(band)
        .cloned()
        .unwrap_or_else(|| BandEquipment::start_stocked_for(&equipment, available as f32));
    let carry = crate::carry::faction_carry(world, faction);
    Some(crate::take_claims::with_world_sources(
        world,
        faction,
        |sources| {
            let supply = world
                .resource::<crate::supply_network_config::SupplyNetworkConfigHandle>()
                .get();
            let fence_tiles = chief_fence_tiles(world, band, &supply);
            let movement = world
                .resource::<crate::movement_config::MovementConfigHandle>()
                .get();
            let travel = std::cell::RefCell::new(crate::travel::TravelGrounds::in_world(world));
            let walk_to = |tile: UVec2| {
                camp.as_ref()
                    .map_or(crate::work_party::Walk::Apron, |camp| {
                        crate::work_party::resolve_walk(
                            &mut *travel.borrow_mut(),
                            faction,
                            camp.position,
                            tile,
                            sources.labor,
                            &movement,
                        )
                    })
            };
            let inputs = crate::keep_on_hand::DigSiteInputs {
                sources,
                band_kit: &band_kit,
                camp: camp.as_ref(),
                walk_to: &walk_to,
                hands: available,
                carry: &carry,
                fence_tiles,
            };
            read(&inputs)
        },
    ))
}

/// **THE BAND'S ALLOCATION WITH ITS KEEP-ON-HAND DIG ROWS PLACED** - [`crate::keep_on_hand::manage_dig_rows`]
/// run over a copy, read from the world the way a command restaff reads it. The caller writes it back
/// before staffing. `None` where the band has no cohort or allocation.
pub(crate) fn managed_dig_allocation(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> Option<LaborAllocation> {
    let allocation = world.get::<LaborAllocation>(band)?.clone();
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let rivals = crate::source_holders::SourceHolders::from_world(world)
        .with_reservations(world)
        .for_band(world.get::<BandId>(band).copied(), cohort.faction);
    manage_over(world, band, allocation, &rivals, None, None)
}

/// **THE MANAGING PASSES OVER `allocation`, AGAINST `rivals`' HOLDINGS** - the body
/// [`managed_dig_allocation`] and [`settle_chief_sources`] share.
fn manage_over(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    mut allocation: LaborAllocation,
    rivals: &crate::source_holders::OtherBands,
    bench_override: Option<&crate::components::BandBench>,
    workers_override: Option<u32>,
) -> Option<LaborAllocation> {
    let cohort = world.get::<crate::components::PopulationCohort>(band)?;
    let faction = cohort.faction;
    let available = workers_override.unwrap_or_else(|| cohort.work_pool());
    let has_leader = world
        .get::<crate::leadership::BandLeadership>(band)
        .is_some_and(|leadership| leadership.leader.is_some());
    let visibility = world.get_resource::<crate::visibility::VisibilityLedger>();
    let fog_enabled = world
        .get_resource::<crate::resources::SimulationConfig>()
        .is_none_or(|config| config.fog_enabled);
    let registry = world.get_resource::<crate::resources::TileRegistry>()?;
    // **The ONE reading of the chief's sites**: the proposals' ranking reads it through the same body.
    with_dig_site_inputs(world, band, |inputs| {
        let sources = inputs.sources;
        let tiles = || {
            (0..registry.height).flat_map(move |y| {
                (0..registry.width).filter_map(move |x| {
                    registry
                        .index(x, y)
                        .and_then(|entity| world.get::<crate::components::Tile>(entity))
                })
            })
        };
        let candidates = |material: &str| {
            crate::keep_on_hand::discovered_deposit_tiles(
                sources.extraction,
                material,
                faction,
                visibility,
                fog_enabled,
                tiles(),
            )
        };
        let pool = staffable_pool(&allocation, available);
        let build_heads = allocation.builders_wanted();
        let cohort_stores = &cohort.stores;
        let on_hand = |material: &str| cohort_stores.material_total(material).to_f32();
        crate::keep_on_hand::manage_dig_rows(
            &mut allocation,
            inputs,
            has_leader,
            &candidates,
            &on_hand,
            rivals,
        );
        let known_tile = |tile: UVec2| {
            !fog_enabled
                || visibility.is_some_and(|ledger| ledger.is_discovered(faction, tile.x, tile.y))
        };
        let known_herd = |herd: &crate::fauna::Herd| {
            let at = herd.position();
            !fog_enabled || visibility.is_some_and(|ledger| ledger.is_visible(faction, at.x, at.y))
        };
        let demographics = world
            .get_resource::<crate::demographics_config::DemographicsConfigHandle>()
            .map_or_else(
                crate::demographics_config::DemographicsConfig::builtin,
                crate::demographics_config::DemographicsConfigHandle::get,
            );
        let recipes = world
            .get_resource::<crate::recipes_config::RecipesConfigHandle>()
            .map_or_else(
                crate::recipes_config::RecipesConfig::builtin,
                crate::recipes_config::RecipesConfigHandle::get,
            );
        let gear = crate::food_orders::GearCrafters::of(
            &recipes,
            &|craft: &str| match (
                world.get_resource::<crate::DiscoveryProgressLedger>(),
                world.get_resource::<crate::intensification::LadderConfigHandle>(),
            ) {
                (Some(ledger), Some(ladder)) => crate::crafting::craft_discovery_id(craft)
                    .is_some_and(|id| {
                        crate::intensification::knows(
                            ledger,
                            faction,
                            id,
                            ladder.get().knowledge.completion_threshold,
                        )
                    }),
                _ => false,
            },
            bench_override.or_else(|| world.get::<crate::components::BandBench>(band)),
        );
        crate::food_orders::manage_food_orders(
            &mut allocation,
            &crate::food_orders::FoodInputs {
                gear: &gear,
                keeping: &demographics.keeping,
                site: inputs,
                tile_known: &known_tile,
                herd_known: &known_herd,
                pool,
                bench_hands: bench_override
                    .or_else(|| world.get::<crate::components::BandBench>(band))
                    .map_or(NOBODY, crate::components::BandBench::claimed_total),
                build_heads,
                readings: crate::food_orders::OrderReadings::of(
                    cohort,
                    crate::fixed_store::reachable_food_in_world(world, band),
                ),
            },
            has_leader,
            rivals,
        );
    })?;
    Some(allocation)
}

/// **EVERY CHIEF'S SOURCES, SETTLED TOGETHER BEFORE ANY BAND IS STAFFED** - the single pass that makes a
/// source two bands of one people could both work the nearest band's whatever the band numbers.
/// The labor pass settles bands one at a time, so a farther band that runs first would list a source
/// a nearer one is about to take. This runs every led band's managing passes against the holdings of
/// the round before (all bands at once, none ahead of another), retires the rows the nearest-band
/// rule takes away and lets the loser fall through to its next candidate, and repeats until no
/// listing moves (at most one round per led band: a conflict resolves in favour of the nearer band
/// every round). The settled rows are written back; the labor pass's own managing pass then finds
/// them already where it would put them.
pub fn settle_chief_sources(world: &mut bevy::prelude::World) {
    let settled = settled_chief_allocations(world);
    for (entity, allocation) in settled {
        if let Some(mut held) = world.get_mut::<LaborAllocation>(entity) {
            *held = allocation;
        }
    }
}

/// **EVERY LED BAND'S ALLOCATION AS [`settle_chief_sources`] LEAVES IT**, over a read of the world: the one body the turn's
/// settle writes back and the offer gate reads its rivals' holdings from, so the gate's rows are the turn's. Empty where
/// no people has two led bands (nothing is contested and nothing moves).
fn settled_chief_allocations(
    world: &bevy::prelude::World,
) -> std::collections::BTreeMap<bevy::prelude::Entity, LaborAllocation> {
    let mut led: Vec<(bevy::prelude::Entity, BandId, crate::orders::FactionId)> = world
        .iter_entities()
        .filter_map(|entity| {
            let cohort = entity.get::<crate::components::PopulationCohort>()?;
            let leadership = entity.get::<crate::leadership::BandLeadership>()?;
            leadership.leader.as_ref()?;
            entity.get::<LaborAllocation>()?;
            Some((entity.id(), *entity.get::<BandId>()?, cohort.faction))
        })
        .collect();
    led.sort_unstable_by_key(|(_, id, _)| id.0);
    let contested = led
        .iter()
        .any(|(_, _, faction)| led.iter().filter(|(_, _, other)| other == faction).count() > 1);
    if !contested {
        return std::collections::BTreeMap::new();
    }
    let mut settled: std::collections::BTreeMap<bevy::prelude::Entity, LaborAllocation> = led
        .iter()
        .filter_map(|(entity, ..)| Some((*entity, world.get::<LaborAllocation>(*entity)?.clone())))
        .collect();
    for _ in 0..led.len() {
        let holders = crate::source_holders::SourceHolders::from_world_over(world, &settled)
            .with_reservations(world);
        let next: std::collections::BTreeMap<_, _> = led
            .iter()
            .filter_map(|(entity, id, faction)| {
                let rivals = holders.for_band(Some(*id), *faction);
                let managed = manage_over(
                    world,
                    *entity,
                    settled.get(entity)?.clone(),
                    &rivals,
                    None,
                    None,
                )?;
                Some((*entity, managed))
            })
            .collect();
        let steady = next.iter().all(|(entity, managed)| {
            settled.get(entity).is_some_and(|before| {
                before.order_rows == managed.order_rows && before.assignments == managed.assignments
            })
        });
        settled = next;
        if steady {
            break;
        }
    }
    settled
}

/// **STAFF A COPY OF A BAND'S ALLOCATION THE WAY THE COMMAND PATH DOES** — `restaff_band`'s staffing
/// (`staff_rows_settled` with the band's bench and nobody lost, then `apply_staffing` and
/// `apply_build_crews`) run on `allocation` instead of the one the band holds, and returned rather
/// than written, with the crew the same passes gave each bench order. Nothing in the world changes.
/// `None` where the band has no cohort.
///
/// The one staffing the compose sheet's dry run (`staffing_preview`) and the command path share.
pub fn staff_allocation_copy(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
    allocation: LaborAllocation,
) -> Option<(LaborAllocation, Vec<BenchStaffed>)> {
    if !band_has_a_leader(world, band) {
        return crate::leaderless_staffing::staff_allocation_copy(world, band, allocation);
    }
    let staffed = with_band_staffing_over(
        world,
        band,
        allocation.clone(),
        None,
        None,
        false,
        false,
        None,
        |staffing_world, allocation, kit, pool, available| {
            staff_rows_settled(staffing_world, allocation, kit, pool, available, NOBODY)
        },
    )?;
    let bench = staffed.bench.clone();
    let mut staffed_allocation = allocation;
    staffed.apply_to(&mut staffed_allocation, NOBODY);
    Some((staffed_allocation, bench))
}

/// **RESTAFF ONE BAND OUTSIDE THE TURN** — what a command handler calls after it changed an input
/// the passes read (a floor, a kit, a Max, a priority, a stopped row), so the snapshot shows the new
/// crew the moment the player acts. It reads the world the way the labor pass does, regrow-first
/// ([`crate::fauna::ProjectionStart::BeforeRegrowth`]), and writes only the band's staffed rows; the next turn
/// restaffs from the live state and is the authority. While the band's outfitting window is open it
/// also refreshes the kit its work wants ([`WorkKitWants`]).
pub fn restaff_band(world: &mut bevy::prelude::World, band: bevy::prelude::Entity) {
    restaff_band_after_loss(world, band, NOBODY);
}

/// **THE STAFFED HANDS A BAND HOLDS PAST THE PEOPLE IT HAS** - what it commits (every row, the
/// bench and the walkers) less its working-age head count, capped at the hands the staffed rows
/// hold. This is the turn's `lost_to_staffed` for a command that removed people (a split) before
/// any shed ran: a hand-set row's excess is the next turn's shed to take, so it is not counted.
pub fn staffed_hands_lost(world: &bevy::prelude::World, band: bevy::prelude::Entity) -> u32 {
    let Some(allocation) = world.get::<LaborAllocation>(band) else {
        return NOBODY;
    };
    let Some(cohort) = world.get::<crate::components::PopulationCohort>(band) else {
        return NOBODY;
    };
    let bench_workers = world
        .get::<crate::components::BandBench>(band)
        .map_or(NOBODY, crate::components::BandBench::crew_total);
    let committed = allocation.assigned_total() + bench_workers + allocation.walking_home();
    let staffed_hands: u32 = allocation
        .assignments
        .iter()
        .filter(|row| row.target.is_sim_staffed())
        .map(|row| row.workers)
        .sum();
    committed
        .saturating_sub(cohort.work_pool())
        .min(staffed_hands)
}

/// **RESTAFF ONE BAND OUTSIDE THE TURN, AFTER IT LOST PEOPLE** - [`restaff_band`] for a command that
/// removed people from the band (a split). `lost_people` is the head count of the staffed hands
/// that left with them: a far party's share of those is discarded where it stands, exactly as the
/// turn does, rather than walked home as hands the band no longer has (they would count against
/// the pool until they "arrived").
pub fn restaff_band_after_loss(
    world: &mut bevy::prelude::World,
    band: bevy::prelude::Entity,
    lost_people: u32,
) {
    restaff_band_inner(
        world,
        band,
        lost_people,
        ManagingPasses::Run,
        Restaff::Command,
    );
}

/// **RESTAFF ONE BAND AT THE END OF THE TURN, AFTER A STEP FREED ITS HANDS** - the same staffing
/// [`restaff_band`] runs, minus the managing passes (`manage_dig_rows`, `manage_food_orders`). Those
/// passes may drop a managed row, and a row dropped now would take the turn's published yield with
/// it; the next turn's labour pass runs them at its head, so only the staffing is repeated here.
/// Called by `systems::restaff_freed_hands`.
pub fn restaff_band_end_of_turn(world: &mut bevy::prelude::World, band: bevy::prelude::Entity) {
    restaff_band_inner(world, band, NOBODY, ManagingPasses::Skip, Restaff::MidTurn);
}

/// **RESTAFF ONE BAND MID-TURN WITH THE MANAGING PASSES**, for a step that changed what the passes read after the labor pass
/// (an auto-craft order queued onto idle hands). It never cuts a chief build the labor pass held in full ([`Restaff::MidTurn`]).
pub fn restaff_band_mid_turn(world: &mut bevy::prelude::World, band: bevy::prelude::Entity) {
    restaff_band_inner(world, band, NOBODY, ManagingPasses::Run, Restaff::MidTurn);
}

/// **WHETHER A BAND HAS A LEADER** (a chief or an elders' council): the one switch between this module's staffing and
/// `leaderless_staffing`'s, read at every per-band entry where a band gets its workers.
pub(crate) fn band_has_a_leader(world: &bevy::prelude::World, band: bevy::prelude::Entity) -> bool {
    world
        .get::<crate::leadership::BandLeadership>(band)
        .is_some_and(|leadership| leadership.leader.is_some())
}

/// Whether a restaff re-runs the chief's managing passes before staffing.
#[derive(Clone, Copy, PartialEq, Eq)]
enum ManagingPasses {
    Run,
    Skip,
}

fn restaff_band_inner(
    world: &mut bevy::prelude::World,
    band: bevy::prelude::Entity,
    lost_people: u32,
    managing: ManagingPasses,
    during: Restaff,
) {
    // A band with no leader is restaffed by main's passes, whatever the moment.
    if !band_has_a_leader(world, band) {
        match managing {
            ManagingPasses::Run => {
                crate::leaderless_staffing::restaff_band_after_loss(world, band, lost_people)
            }
            ManagingPasses::Skip => {
                crate::leaderless_staffing::restaff_band_end_of_turn(world, band)
            }
        }
        return;
    }
    let managed = (managing == ManagingPasses::Run)
        .then(|| managed_dig_allocation(world, band))
        .flatten();
    let Some(base) = managed
        .clone()
        .or_else(|| world.get::<LaborAllocation>(band).cloned())
    else {
        return;
    };
    // The chief queues the gear his jobs' crews lack before the deal, so the crafters have a bench order to sit at.
    if let Some(mut bench) = world.get::<crate::components::BandBench>(band).cloned() {
        if queue_chief_gear(world, band, &base, &mut bench, None, false, None) {
            if let Some(mut live) = world.get_mut::<crate::components::BandBench>(band) {
                *live = bench;
            }
        }
    }
    let Some(staffed) = with_band_staffing_over(
        world,
        band,
        base,
        None,
        None,
        false,
        false,
        None,
        |staffing_world, allocation, kit, pool, available| {
            staff_rows_settled(
                staffing_world,
                allocation,
                kit,
                pool,
                available,
                lost_people,
            )
        },
    ) else {
        return;
    };
    // **A RESTAFF MID-TURN NEVER UNDOES THE TURN'S LABOR PASS**: the labor pass dealt every job its full crew on the state
    // it then read; a restaff after it (a freed hand, a bench order the auto-craft queued) reads a state the turn has
    // since moved on, and must not take builders off a build the pass held in full (the hands it would free come free again at
    // the next labor pass, which is the authority). The restaff is then not made at all.
    if during == Restaff::MidTurn {
        if let Some(held) = world.get::<LaborAllocation>(band) {
            if staffed_cuts_a_held_build(held, &staffed) {
                return;
            }
        }
    }
    if let Some(managed) = managed {
        if let Some(mut allocation) = world.get_mut::<LaborAllocation>(band) {
            *allocation = managed;
        }
    }
    if let Some(mut bench) = world.get_mut::<crate::components::BandBench>(band) {
        staffed.apply_bench(&mut bench);
    }
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(band) {
        staffed.apply_to(&mut allocation, lost_people);
    }
    // A member's staffing changed what it can lend and what it needs: the tribe re-derives who
    // lends to whom.
    crate::tribe_levy::refresh_scout_lending_for_band(world, band);
    refresh_band_work_kit_wants(world, band);
}

/// Whether a restaff is made at a command (the player's, an approval's) or mid-turn, after the labor pass.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Restaff {
    Command,
    MidTurn,
}

/// **WHETHER `staffed` WOULD CUT WHAT THE LABOR PASS HELD**: a chief build held in full left with fewer builders, or a
/// chief food row's standing party left with fewer hands than it stands on (the cut hands walk home).
fn staffed_cuts_a_held_build(held: &LaborAllocation, staffed: &StaffedBand) -> bool {
    let build_cut = held.build_crews.iter().any(|(source, crew)| {
        crew.cap > NOBODY
            && crew.total() >= crew.cap
            && staffed
                .builds
                .iter()
                .find(|(after, _)| after == source)
                .is_some_and(|(_, after)| after.total() < crew.total())
    });
    let party_cut = staffed.rows.iter().any(|(target, after)| {
        held.keeps_food_up(target)
            && held
                .assignments
                .iter()
                .find(|row| row.target.same_source(target))
                .and_then(|row| row.party.as_ref())
                .is_some_and(|party| after.total() < party.workers)
    });
    build_cut || party_cut
}

/// **THE KIT THE BAND'S WORK WANTS, PER BAND WITH AN OPEN OUTFITTING WINDOW, OR THAT IS THE PARENT OF
/// AN OPEN TAKE WINDOW** - derived each time the band restaffs (and at every recapture), never saved.
/// A band that is neither has no entry.
#[derive(bevy::prelude::Resource, Debug, Clone, Default)]
pub struct WorkKitWants {
    by_band: BTreeMap<BandId, Vec<KitWant>>,
}

impl WorkKitWants {
    /// What `band`'s work wants, in picker order; empty when nothing is wanted or the window is closed.
    pub fn of(&self, band: BandId) -> &[KitWant] {
        self.by_band.get(&band).map_or(&[], Vec::as_slice)
    }
}

/// Whether `id`'s work-kit wants are published: its own window is open, or it is the PARENT of an
/// open take window (the client's take bars draw what the parent's own work wants beside it).
pub fn wants_are_needed(windows: &crate::starting_loadout::StartingLoadout, id: BandId) -> bool {
    windows.is_open(id)
        || windows
            .iter()
            .any(|(_, window)| window.open && window.supply.parent() == Some(id))
}

/// **WHAT A BAND'S WORK WOULD USE AGAINST AN UNLIMITED SHELF** - the one figure the outfitting
/// window's wants and logistics' kit need are both read from. [`KitWant`]s are whole kits in picker
/// order; `item_units` is the units of each item.
#[derive(Debug, Clone, Default)]
pub struct WorkKitNeed {
    pub wants: Vec<KitWant>,
    pub item_units: BTreeMap<String, u32>,
}

/// The band's [`WorkKitNeed`], from the plan its leadership selects: the chief's staffing plan, or
/// the leaderless one for a band with no leader. `None` where the band has no cohort or allocation.
pub fn band_work_kit_need(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> Option<WorkKitNeed> {
    if band_has_a_leader(world, band) {
        with_band_staffing(
            world,
            band,
            |staffing_world, allocation, _, pool, available| {
                let plan = work_kit_plan(staffing_world, allocation, pool, available);
                WorkKitNeed {
                    wants: plan.wants,
                    item_units: plan.item_units,
                }
            },
        )
    } else {
        crate::leaderless_staffing::work_kit_need(world, band)
    }
}

/// **UNITS OF EACH ITEM EVERY BAND'S WORK WOULD USE** ([`WorkKitNeed::item_units`]), per band -
/// derived, never saved. Written by the logistics pass each turn and by every recapture, so the
/// snapshot's stores rows read the same figure the pass fills asks from.
#[derive(bevy::prelude::Resource, Debug, Clone, Default)]
pub struct WorkKitHands {
    by_band: BTreeMap<BandId, BTreeMap<String, u32>>,
}

impl WorkKitHands {
    /// What `band`'s work would use, per item; empty when unknown.
    pub fn of(&self, band: BandId) -> BTreeMap<String, u32> {
        self.by_band.get(&band).cloned().unwrap_or_default()
    }

    /// Record `band`'s figure.
    pub fn set(&mut self, band: BandId, units: BTreeMap<String, u32>) {
        self.by_band.insert(band, units);
    }
}

/// Recompute one band's wants while it needs them (`wants_are_needed`); drop them otherwise.
pub fn refresh_band_work_kit_wants(world: &mut bevy::prelude::World, band: bevy::prelude::Entity) {
    let Some(id) = world.get::<BandId>(band).copied() else {
        return;
    };
    let open = world
        .get_resource::<crate::starting_loadout::StartingLoadout>()
        .is_some_and(|windows| wants_are_needed(windows, id));
    let wants = if open {
        band_work_kit_need(world, band).map(|need| need.wants)
    } else {
        None
    };
    let Some(mut store) = world.get_resource_mut::<WorkKitWants>() else {
        return;
    };
    match wants {
        Some(wants) if !wants.is_empty() => {
            store.by_band.insert(id, wants);
        }
        _ => {
            store.by_band.remove(&id);
        }
    }
}

/// Recompute [`WorkKitHands`] for every band that has a plan.
pub fn refresh_work_kit_hands(world: &mut bevy::prelude::World) {
    if !world.contains_resource::<WorkKitHands>() {
        return;
    }
    let bands: Vec<(bevy::prelude::Entity, BandId)> = world
        .query::<(bevy::prelude::Entity, &BandId)>()
        .iter(world)
        .map(|(entity, id)| (entity, *id))
        .collect();
    for (entity, id) in bands {
        if let Some(need) = band_work_kit_need(world, entity) {
            world
                .resource_mut::<WorkKitHands>()
                .set(id, need.item_units);
        }
    }
}

/// The crews (keepers and steady heads) the band's staffed rows get against an
/// unlimited shelf - the run the wants are read off. `None` where the band has no cohort or allocation.
pub fn unlimited_shelf_crews(
    world: &bevy::prelude::World,
    band: bevy::prelude::Entity,
) -> Option<Vec<(LaborTarget, StaffedCrew)>> {
    if !band_has_a_leader(world, band) {
        return crate::leaderless_staffing::unlimited_shelf_crews(world, band);
    }
    with_band_staffing(
        world,
        band,
        |staffing_world, allocation, _, pool, available| {
            work_kit_plan(staffing_world, allocation, pool, available).crews
        },
    )
}

/// Recompute every open window's wants - the recapture hook.
pub fn refresh_work_kit_wants(world: &mut bevy::prelude::World) {
    refresh_work_kit_hands(world);
    if !world.contains_resource::<WorkKitWants>() {
        return;
    }
    if !world.contains_resource::<crate::starting_loadout::StartingLoadout>() {
        return;
    }
    let bands: Vec<(bevy::prelude::Entity, BandId)> = world
        .query::<(bevy::prelude::Entity, &BandId)>()
        .iter(world)
        .map(|(entity, id)| (entity, *id))
        .collect();
    let windows = world.resource::<crate::starting_loadout::StartingLoadout>();
    let open: Vec<bevy::prelude::Entity> = bands
        .into_iter()
        .filter(|(_, id)| wants_are_needed(windows, *id))
        .map(|(entity, _)| entity)
        .collect();
    let known: Vec<BandId> = world
        .resource::<WorkKitWants>()
        .by_band
        .keys()
        .copied()
        .collect();
    for id in known {
        let still_open = world
            .get_resource::<crate::starting_loadout::StartingLoadout>()
            .is_some_and(|windows| wants_are_needed(windows, id));
        if !still_open {
            world.resource_mut::<WorkKitWants>().by_band.remove(&id);
        }
    }
    for entity in open {
        refresh_band_work_kit_wants(world, entity);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[allow(clippy::too_many_arguments)] // a test row builder: one argument per row input
    fn linear_row<'a>(
        priority: SourcePriority,
        max: Option<u32>,
        keepers: u32,
        hold: f32,
        reach: f32,
        armed_rate: f32,
        bare_rate: f32,
        kit_items: Vec<(Arc<str>, u32)>,
    ) -> StaffRowInput<'a> {
        StaffRowInput {
            new_site: false,
            food_site: false,
            kit_wants: Vec::new(),
            gear_makes: Vec::new(),
            crafters_per_item: NOBODY,
            draws_down: false,
            priority,
            max,
            keep_hands: keepers as f32,
            hold_take: hold,
            useful_take: reach.max(hold),
            reach: if reach > 0.0 {
                ReachTarget::Take(reach)
            } else {
                ReachTarget::Nothing
            },
            kit_items,
            hands: Box::new(move |target, armed| {
                let armed_take = armed as f32 * armed_rate;
                if target <= armed_take {
                    return Some(target / armed_rate);
                }
                if bare_rate <= 0.0 {
                    return Some(armed as f32);
                }
                Some(armed as f32 + (target - armed_take) / bare_rate)
            }),
            bare_can_work: bare_rate > 0.0,
            distance: 0,
            is_build: false,
            is_bench: false,
            spare_hands_only: false,
            kitless: false,
            tile: None,
            whole_hands: false,
            sustained: None,
            levy: false,
        }
    }

    fn at(mut row: StaffRowInput<'_>, distance: u32) -> StaffRowInput<'_> {
        row.distance = distance;
        row
    }

    /// A bare-handed row whose useful take needs `heads` bare hands (rate 1 a head).
    fn bare_row<'a>(priority: SourcePriority, heads: f32) -> StaffRowInput<'a> {
        linear_row(priority, None, 0, heads, heads, 1.0, 1.0, Vec::new())
    }

    fn crews(out: &[RowStaffing]) -> Vec<u32> {
        out.iter().map(RowStaffing::total).collect()
    }

    fn shelf(units: u32) -> BTreeMap<Arc<str>, u32> {
        BTreeMap::from([(Arc::from("spears"), units)])
    }

    fn spears() -> Vec<(Arc<str>, u32)> {
        vec![(Arc::from("spears"), 1)]
    }

    #[test]
    fn a_site_is_funded_to_its_steady_crew_with_the_kit_first_and_never_past_the_max() {
        // Hold 4 is one hand at the armed rate 4: the steady crew is ONE head, kitted. The reach 8 and the
        // useful take 20 draw nobody extra down, and the second spear stays on the shelf.
        let mut row = linear_row(
            SourcePriority::Normal,
            None,
            0,
            4.0,
            8.0,
            4.0,
            1.0,
            spears(),
        );
        row.useful_take = 20.0;
        let rows = vec![row];
        let mut units = shelf(2);
        let out = staff_band(&rows, 100, &mut units);
        assert_eq!((out[0].kitted, out[0].bare), (1, 0), "one kitted head");
        assert_eq!(
            units[&Arc::<str>::from("spears")],
            1,
            "the other spear is unspent"
        );
        assert_eq!(
            out[0].useful_crew, 1,
            "the published crew is the steady crew the deal funds"
        );

        // A bare hand does not grow the crew: no spears, still one head.
        let mut none = shelf(0);
        let out = staff_band(&rows, 100, &mut none);
        assert_eq!((out[0].kitted, out[0].bare), (0, 1));

        let mut capped = linear_row(
            SourcePriority::Normal,
            Some(0),
            0,
            4.0,
            8.0,
            4.0,
            1.0,
            spears(),
        );
        capped.useful_take = 20.0;
        let mut units = shelf(2);
        let out = staff_band(&[capped], 100, &mut units);
        assert_eq!(out[0].total(), 0, "the Max caps the deal");
    }

    #[test]
    fn a_kitted_lower_priority_row_beats_a_bare_higher_priority_one() {
        // One spear. The High row is a hunt that needs 2 heads at the armed rate; the Low row also.
        let rows = vec![
            linear_row(SourcePriority::Low, None, 0, 4.0, 4.0, 4.0, 1.0, spears()),
            linear_row(SourcePriority::High, None, 0, 4.0, 4.0, 4.0, 1.0, spears()),
        ];
        let mut units = shelf(1);
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!(out[1].kitted, 1, "the High row is armed first");
        assert_eq!(out[0].kitted, 0, "the Low row is left the bare pass");
        assert_eq!(
            out[0].bare, 1,
            "the Low row's steady crew is one head, bare once the spear is spent"
        );
    }

    /// A declared build as the staffing sees it: a bare hand always builds, the rung caps the
    /// hands, and `tile` is shared with whatever else stands there.
    fn a_build<'a>(
        priority: SourcePriority,
        rung_cap: u32,
        tile: Option<UVec2>,
    ) -> StaffRowInput<'a> {
        StaffRowInput {
            new_site: false,
            food_site: false,
            kit_wants: Vec::new(),
            gear_makes: Vec::new(),
            crafters_per_item: NOBODY,
            draws_down: false,
            priority,
            max: Some(rung_cap),
            keep_hands: 0.0,
            hold_take: 0.0,
            useful_take: 0.0,
            reach: ReachTarget::Nothing,
            kit_items: Vec::new(),
            hands: Box::new(|_, _| Some(0.0)),
            bare_can_work: true,
            distance: 0,
            is_build: true,
            is_bench: false,
            spare_hands_only: false,
            kitless: true,
            tile,
            whole_hands: false,
            sustained: None,
            levy: false,
        }
    }

    /// A bench order as a pass input: its own priority, a Max of its crew cap, the bench tool as a
    /// one-person kit and distance 0.
    fn a_bench_order<'a>(
        priority: SourcePriority,
        cap: u32,
        tool: Option<&str>,
    ) -> StaffRowInput<'a> {
        let mut row = a_build(priority, cap, None);
        row.is_build = false;
        row.is_bench = true;
        row.kitless = false;
        row.kit_items = tool
            .into_iter()
            .map(|item| (Arc::<str>::from(item), 1))
            .collect();
        row
    }

    /// **A High bench order takes the kitted crafter ahead of a Normal source's steady crew**, and its
    /// second crafter too while a Normal source's heads wait.
    #[test]
    fn a_high_bench_order_takes_the_tool_ahead_of_a_normal_sources_reach_crew() {
        let tool: Vec<(Arc<str>, u32)> = vec![(Arc::from("loom"), 1)];
        let mut source = holding(SourcePriority::Normal, 0.0, 0.0);
        source.reach = ReachTarget::Take(16.0);
        source.kit_items = tool;
        let rows = vec![source, a_bench_order(SourcePriority::High, 2, Some("loom"))];
        let mut units: BTreeMap<Arc<str>, u32> = BTreeMap::new();
        units.insert(Arc::from("loom"), 2);
        let out = staff_band(&rows, 6, &mut units);
        assert_eq!(out[1].kitted, 2, "the High order holds both tools");
        assert_eq!(
            out[0].kitted, 0,
            "the Normal source's steady crew gets none"
        );
    }

    /// **A RUNG CAPS ITS BUILDERS** however many hands the band has idle.
    #[test]
    fn a_rung_never_takes_more_builders_than_its_cap() {
        const RUNG_CAP: u32 = 2;
        let rows = vec![a_build(SourcePriority::Normal, RUNG_CAP, None)];
        let out = staff_band(&rows, 20, &mut shelf(0));
        assert_eq!(out[0].total(), RUNG_CAP);
    }

    /// **A BUILD THAT CANNOT PROGRESS TAKES NOBODY** (its cap is stated as zero).
    #[test]
    fn a_build_that_cannot_progress_takes_nobody() {
        let rows = vec![
            a_build(SourcePriority::High, 0, None),
            a_build(SourcePriority::Low, 2, None),
        ];
        let out = staff_band(&rows, 10, &mut shelf(0));
        assert_eq!((out[0].total(), out[1].total()), (0, 2));
    }

    /// A row holding `hold` take per turn, one kitted hand taking `RATE` of it, bare hands 1.
    fn holding<'a>(priority: SourcePriority, hold: f32, keep_hands: f32) -> StaffRowInput<'a> {
        const RATE: f32 = 4.0;
        let mut row = linear_row(priority, None, 0, hold, hold, RATE, 1.0, spears());
        row.keep_hands = keep_hands;
        row
    }

    /// A Normal build does NOT beat a High row's hold crew; a Low build beats the Low hold crews but
    /// not the High and Normal ones.
    #[test]
    fn a_build_ranks_by_its_groups_priority_against_hold_crews() {
        let rows = vec![
            holding(SourcePriority::High, 12.0, 0.0),
            a_build(SourcePriority::Normal, 2, None),
        ];
        let out = staff_band(&rows, 3, &mut shelf(9));
        assert_eq!((out[0].total(), out[1].total()), (3, 0));

        let rows = vec![
            holding(SourcePriority::High, 4.0, 0.0),
            holding(SourcePriority::Normal, 4.0, 0.0),
            a_build(SourcePriority::Low, 2, None),
            holding(SourcePriority::Low, 16.0, 0.0),
        ];
        let out = staff_band(&rows, 3, &mut shelf(9));
        assert_eq!(
            crews(&out),
            vec![1, 1, 0, 1],
            "the Low hold crew (tier 2) comes before the Low build, behind the High and Normal ones"
        );
    }

    /// **THE KEEPING AND THE GATHERING ROUND ONCE**: 1.6 hands of keeping and 0.5 of gathering are
    /// ceil(2.1) = 3 heads, one of them a whole keeper.
    #[test]
    fn keeping_and_gathering_round_once() {
        let rows = vec![holding(SourcePriority::Normal, 2.0, 1.6)];
        let out = staff_band(&rows, 20, &mut shelf(10));
        assert_eq!(out[0].total(), 3);
        assert_eq!(out[0].keepers, 1);
        assert_eq!(out[0].keepers + out[0].kitted + out[0].bare, out[0].total());
        assert_eq!(out[0].hold_crew, 3);
    }

    /// A hunt-like row: its take hands arrive as a WHOLE crew (`ceil(target / rate)`), kitted with
    /// `item`, and no bare hand can work it.
    fn hunt_like<'a>(item: &str, take: f32, keep_hands: f32) -> StaffRowInput<'a> {
        const RATE: f32 = 0.6;
        let mut row = linear_row(
            SourcePriority::Normal,
            None,
            0,
            take,
            take,
            RATE,
            0.0,
            vec![(Arc::from(item), 1)],
        );
        row.hands = Box::new(|target, _| Some((target / RATE).ceil()));
        row.keep_hands = keep_hands;
        row.whole_hands = true;
        row
    }

    /// **A WHOLE HUNT CREW CARRIES THE KEEPING'S FRACTION IN ITS SLACK**: one hunter's take plus
    /// 0.0046 of a hand of keeping is one head, not `ceil(1.0046)` = two.
    #[test]
    fn a_whole_hunt_crew_carries_the_keeping_fraction_in_its_slack() {
        let rows = vec![hunt_like("traps", 0.5, 0.0046)];
        let mut units = BTreeMap::from([(Arc::from("traps"), 5)]);
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!(out[0].total(), 1);
        assert_eq!(out[0].hold_crew, 1);
        assert_eq!(out[0].reach_crew, 1);
        assert_eq!(out[0].useful_crew, 1);
        // Whole keepers still come as heads of their own: 1.5 keepers + 1 hunter = 2 heads.
        let rows = vec![hunt_like("traps", 0.2, 1.5)];
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!((out[0].keepers, out[0].total()), (1, 2));
    }

    /// **THE FRACTION RIDES ONLY WHERE IT FITS**: a need just under a whole head leaves too little
    /// slack for half a hand of keeping, so the row gets the extra head.
    #[test]
    fn keeping_that_does_not_fit_the_slack_adds_a_head() {
        // 0.58 at 0.6 a hand is 0.97 of a hand: one hunter, 0.03 of slack.
        let rows = vec![hunt_like("traps", 0.58, 0.5)];
        let mut units = BTreeMap::from([(Arc::from("traps"), 5)]);
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!(out[0].total(), 2);
        // 0.3 at 0.6 a hand is half a hand: the half a hand of keeping fits beside it.
        let rows = vec![hunt_like("traps", 0.3, 0.5)];
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!(out[0].total(), 1);
    }

    /// A row with nothing to take still keeps its improvement with a whole head.
    #[test]
    fn a_keeping_only_row_gets_a_whole_keeper_for_a_fraction() {
        let rows = vec![holding(SourcePriority::Normal, 0.0, 0.3)];
        let out = staff_band(&rows, 20, &mut shelf(10));
        assert_eq!((out[0].keepers, out[0].kitted, out[0].bare), (1, 0, 0));
    }

    #[test]
    fn the_max_caps_every_pass() {
        let rows = vec![linear_row(
            SourcePriority::Normal,
            Some(2),
            1,
            8.0,
            8.0,
            4.0,
            1.0,
            spears(),
        )];
        let mut units = shelf(5);
        let out = staff_band(&rows, 20, &mut units);
        assert_eq!(out[0].total(), 2);
        assert_eq!(out[0].keepers, 1);
        assert!(out[0].hold_crew <= 2 && out[0].reach_crew <= 2);
    }

    #[test]
    fn a_row_below_its_floor_gets_keepers_only() {
        let rows = vec![linear_row(
            SourcePriority::Normal,
            None,
            2,
            0.0,
            0.0,
            4.0,
            1.0,
            spears(),
        )];
        let mut units = shelf(5);
        let out = staff_band(&rows, 20, &mut units);
        assert_eq!((out[0].keepers, out[0].kitted, out[0].bare), (2, 0, 0));
    }

    #[test]
    fn a_hand_that_cannot_help_is_never_added() {
        // The quarry cannot be wounded bare-handed (deer): no bare heads, however large the pool.
        let mut row = linear_row(
            SourcePriority::Normal,
            None,
            0,
            4.0,
            4.0,
            4.0,
            0.0,
            spears(),
        );
        row.bare_can_work = false;
        let mut units = shelf(0);
        let out = staff_band(&[row], 50, &mut units);
        assert_eq!(out[0].bare, 0);
    }

    #[test]
    fn idle_is_what_the_passes_leave() {
        let rows = vec![linear_row(
            SourcePriority::Normal,
            None,
            0,
            2.0,
            2.0,
            1.0,
            1.0,
            Vec::new(),
        )];
        let mut units = shelf(0);
        let out = staff_band(&rows, 10, &mut units);
        assert_eq!(out[0].total(), 2);
        assert_eq!(10 - out[0].total(), 8, "the rest of the pool is idle");
    }

    #[test]
    fn the_pool_bounds_the_staffing_and_keepers_come_first() {
        let rows = vec![linear_row(
            SourcePriority::Normal,
            None,
            3,
            9.0,
            9.0,
            1.0,
            1.0,
            Vec::new(),
        )];
        let mut units = shelf(0);
        let out = staff_band(&rows, 4, &mut units);
        assert_eq!(out[0].keepers, 3);
        assert_eq!(out[0].total(), 4);
    }

    #[test]
    fn a_mined_seam_with_no_max_gets_nobody_and_with_a_max_gets_the_max() {
        let mut none = linear_row(
            SourcePriority::Normal,
            None,
            0,
            0.0,
            0.0,
            1.0,
            1.0,
            Vec::new(),
        );
        none.reach = ReachTarget::Heads(0);
        let mut capped = linear_row(
            SourcePriority::Normal,
            Some(3),
            0,
            0.0,
            0.0,
            1.0,
            1.0,
            Vec::new(),
        );
        capped.reach = ReachTarget::Heads(3);
        let mut units = shelf(0);
        let out = staff_band(&[none, capped], 10, &mut units);
        assert_eq!(out[0].total(), 0);
        assert_eq!(out[1].total(), 3);
    }

    #[test]
    fn a_max_on_one_row_hands_the_rest_to_the_other() {
        let mut capped = bare_row(SourcePriority::Normal, 8.0);
        capped.max = Some(1);
        let rows = vec![at(capped, 1), at(bare_row(SourcePriority::Normal, 8.0), 5)];
        let out = staff_band(&rows, 4, &mut shelf(0));
        assert_eq!(crews(&out), vec![1, 3]);
    }

    /// Tiles one kitted scout adds in the scout tests (the equipped vantage tier).
    const KITTED_TILES: u32 = 2;
    /// Tiles one bare scout adds (the bare vantage tier).
    const BARE_TILES: u32 = 1;

    fn wayfinding() -> Vec<(Arc<str>, u32)> {
        vec![(Arc::from("wayfinding"), 1)]
    }

    fn wayfinding_shelf(units: u32) -> BTreeMap<Arc<str>, u32> {
        BTreeMap::from([(Arc::from("wayfinding"), units)])
    }

    fn scouting(range: u32, kit_items: Vec<(Arc<str>, u32)>) -> ScoutPlan {
        ScoutPlan {
            range,
            kitted_tiles: KITTED_TILES,
            bare_tiles: BARE_TILES,
            kit_items,
            levy: None,
            stretch: crate::components::UNSTRETCHED,
        }
    }

    fn scout_step(plan: &ScoutPlan, pool: u32, units: u32) -> ScoutCrew {
        let mut pool_left = pool;
        deal_scouts(plan, &mut pool_left, None, &mut wayfinding_shelf(units))
    }

    #[test]
    fn kitted_scouts_are_placed_before_bare_ones() {
        // Range 5 at 2 tiles a kitted scout wants three kitted; the shelf arms two (4 tiles) and one
        // bare scout covers the last tile.
        let crew = scout_step(&scouting(5, wayfinding()), 10, 2);
        assert_eq!((crew.kitted, crew.bare, crew.reach), (2, 1, 5));
    }

    #[test]
    fn the_reach_is_every_tile_the_scouts_see() {
        // Range 1 wants one kitted scout, whose 2-tile sight reaches 2, not the 1 asked for.
        let crew = scout_step(&scouting(1, wayfinding()), 10, 1);
        assert_eq!((crew.kitted, crew.bare, crew.reach), (1, 0, 2));
    }

    #[test]
    fn a_kit_of_none_places_only_bare_scouts() {
        let crew = scout_step(&scouting(4, Vec::new()), 10, 5);
        assert_eq!((crew.kitted, crew.bare, crew.reach), (0, 4, 4));
    }

    #[test]
    fn a_range_of_nothing_places_nobody() {
        let crew = scout_step(&scouting(0, wayfinding()), 10, 5);
        assert_eq!(crew, ScoutCrew::default());
    }

    #[test]
    fn the_reach_comes_up_short_when_people_run_out() {
        // Range 9, three people, one wayfinding kit: one kitted (2 tiles) + two bare (2 tiles).
        let crew = scout_step(&scouting(9, wayfinding()), 3, 1);
        assert_eq!((crew.kitted, crew.bare, crew.reach), (1, 2, 4));
    }

    #[test]
    fn a_tier_that_rounds_to_no_tiles_contributes_nobody() {
        let mut plan = scouting(3, wayfinding());
        plan.kitted_tiles = 0;
        plan.bare_tiles = 0;
        assert_eq!(scout_step(&plan, 10, 5), ScoutCrew::default());
    }

    // ---------------------------------------------------------------------------------------
    // A tribe levies its bands (#862): the levy step
    // ---------------------------------------------------------------------------------------

    #[test]
    fn a_stretch_scales_the_scout_tiles_needed_and_a_zero_stretch_needs_none() {
        let plan = |stretch: f32| ScoutPlan {
            range: 4,
            kitted_tiles: 2,
            bare_tiles: 1,
            stretch,
            ..ScoutPlan::default()
        };
        let step = |stretch: f32| {
            let mut pool_left = 10;
            deal_scouts(&plan(stretch), &mut pool_left, None, &mut shelf(0))
        };
        assert_eq!(step(1.0).total(), 4);
        assert_eq!(
            step(0.5).total(),
            2,
            "half the edge needs half the scout-tiles"
        );
        assert_eq!(
            step(0.5).reach,
            4,
            "and two bare scouts reach the range over their half"
        );
        assert_eq!(
            step(0.0),
            ScoutCrew::default(),
            "an enclosed member scouts nothing"
        );
    }

    /// A small stretch's one bare scout is one scout-tile of surplus over the tiles needed, not a
    /// reach inflated by `1 / stretch` past the range.
    #[test]
    fn a_small_stretchs_scout_reaches_the_range_not_the_range_over_the_stretch() {
        const SMALL_STRETCH: f32 = 0.1;
        let plan = ScoutPlan {
            range: 1,
            kitted_tiles: 2,
            bare_tiles: 1,
            stretch: SMALL_STRETCH,
            ..ScoutPlan::default()
        };
        let mut pool_left = 10;
        let crew = deal_scouts(&plan, &mut pool_left, None, &mut shelf(0));
        assert_eq!(crew.total(), 1, "liveness: one bare scout");
        assert_eq!(crew.reach, 1);
    }

    #[test]
    fn at_equal_priority_a_levy_head_is_trimmed_before_the_bands_own() {
        use crate::components::{LaborAllocation, LaborTarget};
        use crate::ladder_ids::BranchId;
        let branch = BranchId::new("food_stores");
        let levy_target = LaborTarget::Tile {
            tile: UVec2::new(1, 1),
            branch,
        };
        let own_target = LaborTarget::Tile {
            tile: UVec2::new(2, 2),
            branch,
        };
        let mut allocation = LaborAllocation::default();
        allocation.set_staffed_row(levy_target.clone(), None, None);
        allocation.set_staffed_row(own_target.clone(), None, None);
        allocation
            .assignments
            .iter_mut()
            .find(|row| row.target.same_source(&levy_target))
            .unwrap()
            .for_tribe = Some(crate::tribe::TribeId(0));
        let crew = StaffedCrew {
            bare: 1,
            ..StaffedCrew::default()
        };
        // The levy row is FIRST: on index alone the later (own) row would go first.
        let mut staffed = StaffedBand {
            rows: vec![(levy_target, crew), (own_target, crew)],
            ..StaffedBand::default()
        };
        assert!(trim_one_hand(
            &allocation,
            &crate::tribe_levy::LeviedBuilds::default(),
            &mut staffed,
        ));
        assert_eq!(staffed.rows[0].1.total(), 0, "the levy head went");
        assert_eq!(staffed.rows[1].1.total(), 1, "the band's own head stayed");
    }

    /// The recall frees hands for closer short sites; a guard's or levied row's hand goes straight
    /// back to its row, so the recall takes from the next work site instead and never strips the guard.
    #[test]
    fn the_recall_leaves_a_levy_row_whole_and_takes_from_the_far_work_row() {
        use crate::components::{LaborAllocation, LaborTarget};
        use crate::ladder_ids::BranchId;
        const GUARD: u32 = 8;
        const FAR_CREW: u32 = 4;
        const SHORT_SITE_CREW: u32 = 5;
        const NEAR_DISTANCE: u32 = 1;
        const FAR_DISTANCE: u32 = 6;
        let branch = BranchId::new("food_stores");
        let short_site = LaborTarget::Tile {
            tile: UVec2::new(1, 1),
            branch,
        };
        let far_site = LaborTarget::Tile {
            tile: UVec2::new(9, 9),
            branch,
        };
        let mut allocation = LaborAllocation::default();
        allocation.set_staffed_row(short_site.clone(), None, None);
        allocation.set_staffed_row(far_site.clone(), None, None);
        allocation.set_staffed_row(LaborTarget::Warrior, None, None);
        let crew = |total: u32, useful: u32| StaffedCrew {
            bare: total,
            useful_crew: useful,
            ..StaffedCrew::default()
        };
        let staffed_with = || StaffedBand {
            rows: vec![
                (short_site.clone(), crew(0, SHORT_SITE_CREW)),
                (far_site.clone(), crew(FAR_CREW, FAR_CREW)),
                (LaborTarget::Warrior, crew(GUARD, GUARD)),
            ],
            row_distance: vec![NEAR_DISTANCE, FAR_DISTANCE, NEAR_DISTANCE - 1],
            row_tier: vec![
                TIER_SHORT_WORKED_FOOD,
                TIER_SHORT_NEW_FOOD,
                TIER_SHORT_OTHER,
            ],
            ..StaffedBand::default()
        };
        let mut staffed = staffed_with();
        recall_for_short_sites(&allocation, &mut staffed, NOBODY);
        assert_eq!(staffed.rows[2].1.total(), GUARD, "the guard keeps its row");
        assert_eq!(
            staffed.rows[1].1.total(),
            NOBODY,
            "the far work row gave its hands"
        );
        // The guard row marked as a tribe's levy row is exempt the same way.
        allocation
            .assignments
            .iter_mut()
            .find(|row| row.target.same_source(&far_site))
            .unwrap()
            .for_tribe = Some(crate::tribe::TribeId(0));
        let mut staffed = staffed_with();
        recall_for_short_sites(&allocation, &mut staffed, NOBODY);
        assert_eq!(
            staffed.rows[1].1.total(),
            FAR_CREW,
            "a levied row keeps its hands"
        );
        assert_eq!(staffed.rows[2].1.total(), GUARD, "the guard keeps its row");
    }

    // -----------------------------------------------------------------------------------------
    // The kit step
    // -----------------------------------------------------------------------------------------

    // ---- #1079 part E: the chief's need, neighbour and spare orders ----

    mod chief_orders {
        use super::*;
        use crate::components::{BandBench, ChiefOrderPurpose};
        use crate::logistics::MakeRequest;

        const ITEM: &str = "spears";
        const RECIPE: &str = "spears";

        fn gear() -> crate::food_orders::GearCrafters {
            let mut gear = crate::food_orders::GearCrafters::default();
            gear.recipe_of.insert(ITEM.to_string(), RECIPE.to_string());
            gear
        }

        fn facts(live: u32) -> GearFacts {
            GearFacts {
                live: BTreeMap::from([(ITEM.to_string(), live)]),
                drawable: std::collections::BTreeSet::from([ITEM.to_string()]),
                idle_hands: true,
                ..GearFacts::default()
            }
        }

        fn sized(lack: u32, facts: &GearFacts, bench: &BandBench) -> GearSizing {
            let lacks: BTreeMap<Arc<str>, u32> = if lack > 0 {
                BTreeMap::from([(Arc::from(ITEM), lack)])
            } else {
                BTreeMap::new()
            };
            chief_gear_sizings(&gear(), &lacks, facts, bench)[ITEM]
        }

        fn request(units: u32) -> MakeRequest {
            MakeRequest {
                for_band: BandId(9),
                item: ITEM.to_string(),
                units,
                people_without: 4.0,
                purpose: crate::logistics_config::Purpose::WorkGear,
                accepted: true,
            }
        }

        /// Need is the committed lack alone: the hands the brief names beyond the live units are
        /// spare kit, not need. Spares a neighbour holds are netted off the need.
        #[test]
        fn need_is_the_committed_lack_and_spares_are_netted() {
            let mut f = facts(2);
            f.brief.hands.insert(ITEM.to_string(), 6);
            let people_without = sized(0, &f, &BandBench::default());
            assert_eq!(
                (people_without.need, people_without.spare),
                (0, 4),
                "hands beyond the live units are a spare, never a need"
            );
            assert_eq!(sized(4, &f, &BandBench::default()).need, 4);
            f.brief.spares.insert(ITEM.to_string(), 3);
            assert_eq!(
                sized(4, &f, &BandBench::default()).need,
                1,
                "less the spares"
            );
            f.brief.spares.insert(ITEM.to_string(), 4);
            assert_eq!(
                sized(4, &f, &BandBench::default()).need,
                0,
                "a neighbour covering the need leaves the bench no need to queue"
            );
        }

        /// An explicit goal below the lack stops the bench there; a default goal does not cap.
        #[test]
        fn an_explicit_goal_caps_the_need() {
            let mut f = facts(2);
            f.brief.hands.insert(ITEM.to_string(), 8);
            assert_eq!(sized(6, &f, &BandBench::default()).need, 6, "no cap");
            f.goals.insert(ITEM.to_string(), 5);
            assert_eq!(sized(6, &f, &BandBench::default()).need, 3);
            f.goals.insert(ITEM.to_string(), 2);
            assert_eq!(sized(6, &f, &BandBench::default()).need, 0);
        }

        /// A neighbour's request is made to the units above what this band keeps.
        #[test]
        fn a_neighbours_request_is_made_above_what_the_band_keeps() {
            let mut f = facts(5);
            f.brief.keep.insert(ITEM.to_string(), 4);
            f.brief.make_for.push(request(3));
            let sizing = sized(0, &f, &BandBench::default());
            assert_eq!(
                (sizing.neighbour, sizing.purpose()),
                (2, ChiefOrderPurpose::Neighbour)
            );
            f.live.insert(ITEM.to_string(), 4);
            assert_eq!(sized(0, &f, &BandBench::default()).neighbour, 3);
        }

        /// Spare kit: to the goal, only with idle hands (or a standing order), a drawable item, and no
        /// need or neighbour order anywhere on the bench.
        #[test]
        fn spare_kit_is_made_to_the_goal_only_when_nothing_else_is_asked() {
            let mut f = facts(6);
            f.brief.kit_goals.insert(ITEM.to_string(), 8);
            let sizing = sized(0, &f, &BandBench::default());
            assert_eq!(
                (sizing.spare, sizing.purpose()),
                (2, ChiefOrderPurpose::Spare)
            );
            f.idle_hands = false;
            assert_eq!(
                sized(0, &f, &BandBench::default()).spare,
                0,
                "no idle hands, none made"
            );
            let mut standing = BandBench::default();
            let mut order = crate::components::BenchOrder::new(RECIPE, 2);
            order.auto = true;
            order.by_chief = true;
            order.purpose = ChiefOrderPurpose::Spare;
            standing.orders.push(order);
            assert_eq!(
                sized(0, &f, &standing).spare,
                2,
                "a standing order keeps going"
            );
            f.idle_hands = true;
            f.live.insert(ITEM.to_string(), 8);
            assert_eq!(
                sized(0, &f, &BandBench::default()).spare,
                0,
                "stops at the goal"
            );
            f.live.insert(ITEM.to_string(), 6);
            f.drawable.clear();
            assert_eq!(
                sized(0, &f, &BandBench::default()).spare,
                0,
                "nothing to draw"
            );
            f.drawable.insert(ITEM.to_string());
            assert_eq!(
                sized(3, &f, &BandBench::default()).spare,
                0,
                "a need leaves no spare"
            );
        }

        /// The order opens at Normal for a need and at Low otherwise; a need arriving turns a spare
        /// order to Normal, a player's changed priority is left alone.
        #[test]
        fn the_order_opens_low_for_spare_and_flips_with_its_purpose() {
            let recipes = crate::recipes_config::RecipesConfig::builtin();
            let mut f = facts(6);
            f.brief.kit_goals.insert(ITEM.to_string(), 8);
            let mut bench = BandBench::default();
            let mut lacks: BTreeMap<Arc<str>, u32> = BTreeMap::new();
            assert!(queue_chief_gear_orders(
                &mut bench,
                &recipes,
                &gear(),
                &lacks,
                &f,
                true
            ));
            let order = &bench.orders[0];
            assert_eq!(
                (order.purpose, order.priority, order.remaining()),
                (ChiefOrderPurpose::Spare, SourcePriority::Low, 2)
            );
            assert!(order.is_spare_hands_only());
            // A need arrives.
            lacks.insert(Arc::from(ITEM), 3);
            assert!(queue_chief_gear_orders(
                &mut bench,
                &recipes,
                &gear(),
                &lacks,
                &f,
                true
            ));
            let order = &bench.orders[0];
            assert_eq!(
                (order.purpose, order.priority, order.remaining()),
                (ChiefOrderPurpose::Need, SourcePriority::Normal, 3)
            );
            assert!(!order.is_spare_hands_only());
            // The player raised a Spare order: it stays where they put it when the purpose flips.
            let mut bench = BandBench::default();
            lacks.clear();
            queue_chief_gear_orders(&mut bench, &recipes, &gear(), &lacks, &f, true);
            bench.orders[0].priority = SourcePriority::High;
            lacks.insert(Arc::from(ITEM), 3);
            queue_chief_gear_orders(&mut bench, &recipes, &gear(), &lacks, &f, true);
            assert_eq!(bench.orders[0].priority, SourcePriority::High);
        }

        /// An order the Auto fill queued for a real shortage is never turned into a Low order, even
        /// when the sizing is only a neighbour's or a spare.
        #[test]
        fn an_auto_fills_order_is_never_made_low() {
            let recipes = crate::recipes_config::RecipesConfig::builtin();
            let mut bench = BandBench::default();
            bench.enqueue_auto(RECIPE, 4);
            let mut f = facts(6);
            f.brief.kit_goals.insert(ITEM.to_string(), 9);
            queue_chief_gear_orders(&mut bench, &recipes, &gear(), &BTreeMap::new(), &f, true);
            let order = &bench.orders[0];
            assert_eq!(
                (order.purpose, order.priority),
                (ChiefOrderPurpose::Need, SourcePriority::Normal)
            );
            assert!(!order.is_spare_hands_only());
        }
    }
}
