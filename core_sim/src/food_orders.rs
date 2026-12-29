//! ⛔ **THE CHIEF'S FOOD AND FODDER ORDERS** (#860, `docs/plan_labor_at_scale.md` -> "Band orders - the
//! chief"). The food order keeps N turns of food on hand, the fodder order N turns of hay for the
//! band's pens; both are carried out by forage and hunt rows the chief places, ranks and floors.
//!
//! This is the forage/hunt twin of [`crate::keep_on_hand::manage_dig_rows`], and it writes the same
//! seam: a row's [`KeepShare`] on [`LaborAllocation::keep_shares`], which `staffing` reads. Where the
//! two differ:
//!
//! - **Currency.** A material order is in units; these are in **turns** (`target`, `onHand`) over a
//!   per-turn **draw** (`PopulationCohort::last_food_need`, `LaborAllocation::last_fodder_need`). The
//!   want is `draw + (target - turns) * draw / keep_on_hand_refill_turns` below the target and **the
//!   draw itself at or above it** - the band eats every turn, so the keep-up crew still works.
//! - **Which sources.** Every known forage patch and huntable herd, not range-gated: past the apron
//!   the row posts a party and the walk is priced by the caravan forecast net of the transit rot of
//!   the food it carries, so a source whose food would rot on the way home is no candidate. Each is probed through
//!   the staffing's own reading ([`crate::staffing::probe_source`]) so a herd the band's kit cannot
//!   wound is no candidate. Ranked **closest to camp first** (wrap-aware hex distance, a herd at its current
//!   tile; ties by the net food (or fodder) a hand brings home through the caravan forecast over the walk past
//!   the apron, then the most the source gives a turn, then the source key), so a near site never loses to a
//!   far one; each is given a share up to its **cap** - what it gives at the
//!   floor without being drawn down plus its stock above the floor over `keep_on_hand_refill_turns`,
//!   never more than a full tile crew takes ([`crate::staffing::SourceProbe::cap`]; the floor stays the
//!   floor) - until the want is covered **or the heads the listed set takes reach the heads
//!   the chief has to deal** ([`FoodInputs::pool`] less the heads the other rows keep; a listed
//!   source takes its share's hands at the probe's per-hand rate, rounded up, at least one). The source that crosses the line is
//!   still listed; the rest are not, and what they would have asked is
//!   [`LaborAllocation::keep_unlisted_heads`], so the order still reads its full want. The per-hand
//!   rate the heads are counted at is the probe's, struck over the band's own kit. The sum of every
//!   candidate's cap against the want ([`LaborAllocation::keep_reach`]) and the pool it read
//!   ([`LaborAllocation::order_pool`]) are what the published `limit` reads; `keep_sustainable`
//!   stays regrowth only.
//! - **The floor.** Best (`DEFAULT_ESCAPEMENT_FLOOR`) below the target, the Learning floor
//!   (`band_orders.learning_floor`) at or above it. Never lower than Best.
//! - **Whole basket.** A chief's forage row has an empty take selection.
//! - **One patch, one order.** A candidate belongs to the order whose product it gives more of per
//!   hand (fodder only when strictly more). The orders are filled in Priority order (food first on a
//!   tie); what the other rows - the other order's and the player's - brought in of this order's
//!   product last turn (`last_yields`) is subtracted from this order's want first.
//! - **Improvements stay.** A row on a tended patch, a field, a tamed herd or a pen is never retired
//!   by the chief, even at a zero share, so its keepers keep coming; a pinned row ([`source_pinned`])
//!   neither moves nor goes. The chief never starts a build.
//! - **Rows are the chief's or the player's one by one.** [`LaborAllocation::order_rows`] lists the
//!   rows the chief works; a row absent from it is the player's whoever owns the kind - the chief
//!   leaves it alone and counts what it brings in.

use bevy::math::UVec2;

use crate::components::{
    BandOrder, BuildSource, KeepShare, LaborAllocation, LaborTarget, SourcePriority, TakeSelection,
    DEFAULT_ESCAPEMENT_FLOOR,
};
use crate::fauna::Herd;
use crate::keep_on_hand::{
    is_row_kind, site_held, source_key, DigSiteInputs, FODDER_KIND, FOOD_KIND,
};
use crate::staffing::{deal_budget, price_food_row, probe_source};

/// What the food and fodder orders read of the band beyond its allocation.
pub struct FoodInputs<'a> {
    /// The staffing's sources and the band's gear and camp (shared with the dig pass).
    pub site: &'a DigSiteInputs<'a>,
    /// Whether the band's people have discovered the tile (fog, or no fog).
    pub tile_known: &'a dyn Fn(UVec2) -> bool,
    /// Whether the band can see the herd now.
    pub herd_known: &'a dyn Fn(&Herd) -> bool,
    /// The hands the sim may staff ([`crate::staffing::staffable_pool`]): the working people less the
    /// walkers and every crew the player set by hand.
    pub pool: u32,
    /// **The hands the bench claims from that pool** ([`crate::components::BandBench::claimed_total`]):
    /// per order the larger of what the last staffing's deal gave it (before any posted party kept the
    /// hands it stood on) and the crew the kit step sized it to. The chief's head budget is the pool less these, so he never lists more sources
    /// than the staffing will crew once the bench has taken its share. **The claim of an order making
    /// gear for the chief's own source rows is not netted off the pool** - the listing prices that
    /// gear itself ([`GearCrafters`]) - so such an order never makes him retire a row he works.
    pub bench_hands: u32,
    /// **The hands the declared builds ask for** ([`LaborAllocation::builders_wanted`]: each build's
    /// published cap, read from the last staffing before the turn's staffing clears the crews). They
    /// come off the chief's head budget beside the dig rows, so he lists no more sources than the
    /// hands left once the builders are dealt.
    pub build_heads: u32,
    /// **The crafters the bench's gear for the chief's source rows takes**: what each item costs to
    /// make and what the bench already claims for it. Each listed source costs its harvesters plus
    /// the crafters of the gear its harvesters lack.
    pub gear: &'a GearCrafters,
    /// The band's readings the two orders are judged on.
    pub readings: OrderReadings,
    /// How food keeps: the table a pack's transit rot is struck against.
    pub keeping: &'a crate::demographics_config::KeepingConfig,
}

/// **THE BAND'S FOOD AND FODDER STOCKS AND PER-TURN NEEDS**: the figures the sim already keeps - the
/// food the band can reach (its larder plus the food in the stores it owns within reach,
/// [`OrderReadings::of`]) over what the people eat a turn (`PopulationCohort::last_food_need`), the
/// hay store (`FODDER`) over what the pens need beyond their pasture
/// (`LaborAllocation::last_fodder_need`).
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct OrderReadings {
    pub food_stock: f32,
    pub food_need: f32,
    pub fodder_stock: f32,
}

impl OrderReadings {
    /// **THE ONE READING OF A BAND'S ORDER FIGURES**: the food on hand is the larder (`FOOD`) plus
    /// `reachable_store_food`, the food in the stores the band owns within reach
    /// ([`crate::fixed_store::reachable_stores`], the helper the runway reads); the fodder is the hay
    /// store, which no pit holds.
    pub fn of(cohort: &crate::components::PopulationCohort, reachable_store_food: f32) -> Self {
        Self {
            food_stock: cohort.stores.get(crate::components::FOOD).to_f32() + reachable_store_food,
            food_need: cohort.last_food_need,
            fodder_stock: cohort.stores.get(crate::components::FODDER).to_f32(),
        }
    }

    /// The per-turn draw the `kind` order keeps up with, in the kind's units.
    pub fn draw(&self, kind: &str, allocation: &LaborAllocation) -> f32 {
        match kind {
            FOOD_KIND => self.food_need,
            FODDER_KIND => allocation.last_fodder_need,
            material => allocation.material_draw(material),
        }
    }

    /// What the band holds of the kind, in the kind's own units.
    pub fn stock(&self, kind: &str) -> Option<f32> {
        match kind {
            FOOD_KIND => Some(self.food_stock),
            FODDER_KIND => Some(self.fodder_stock),
            _ => None,
        }
    }

    /// Turns of cover: stock over the per-turn draw, `0` where nothing is drawn.
    pub fn turns(&self, kind: &str, allocation: &LaborAllocation) -> f32 {
        let draw = self.draw(kind, allocation);
        match self.stock(kind) {
            Some(stock) if draw > NOTHING => stock / draw,
            _ => NOTHING,
        }
    }
}

const NOTHING: f32 = 0.0;

/// **ONE ORDER'S FIGURES** - the four numbers the band-orders wire publishes for an order
/// (`BandOrderState`'s `on_hand`, `target`, `take`, `draw`) and whether the order has anyone to feed.
/// [`OrderReadings::figures`] is the ONE place they are read, so the wire and the leadership morale
/// term (`simulate_population`) judge an order on the same figures.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OrderFigures {
    /// What the band holds of the kind: turns of cover for food and fodder, units for a material.
    pub on_hand: f32,
    /// The stock the order wants kept, in the same unit as `on_hand`.
    pub target: f32,
    /// What the order's rows brought in last turn, in the order's per-turn units.
    pub take: f32,
    /// What the band draws of the kind each turn.
    pub draw: f32,
    /// Whether anything draws on the kind: always for food and materials, and for fodder only while
    /// the band pens a herd that eats hay.
    pub has_consumers: bool,
}

/// How a band's order stands: the verdict its people judge the leader on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OrderVerdict {
    /// The stock is at or above the target.
    Met,
    /// Below the target and what comes in is below what is drawn: the stock is running down.
    Falling,
    /// Below the target but filling.
    Rising,
}

impl OrderFigures {
    /// The order's standing, `None` for an order with no consumers (it is not being judged).
    pub fn verdict(&self) -> Option<OrderVerdict> {
        if !self.has_consumers {
            return None;
        }
        Some(if self.on_hand >= self.target {
            OrderVerdict::Met
        } else if self.take < self.draw {
            OrderVerdict::Falling
        } else {
            OrderVerdict::Rising
        })
    }
}

/// **THE TURNS AN ORDER WANTS KEPT**: its target, and for the food order of a food-focus ward the
/// extra turns its city asks (`LaborAllocation::food_focus_turns`, #865). Every reader of the
/// food order's target goes through here, so the chief's want, the leader's judgement and the wire's
/// line agree.
pub fn order_target_turns(kind: &str, order: &BandOrder, allocation: &LaborAllocation) -> f32 {
    let extra = if kind == FOOD_KIND {
        allocation.food_focus_turns
    } else {
        0
    };
    (order.target + extra) as f32
}

impl OrderReadings {
    /// The figures of the order `order` for `kind`. `material_on_hand` is the band's store total of a
    /// material kind, in units.
    pub fn figures(
        &self,
        kind: &str,
        order: &BandOrder,
        allocation: &LaborAllocation,
        material_on_hand: &dyn Fn(&str) -> f32,
    ) -> OrderFigures {
        OrderFigures {
            on_hand: if is_row_kind(kind) {
                self.turns(kind, allocation)
            } else {
                material_on_hand(kind)
            },
            target: order_target_turns(kind, order, allocation),
            take: allocation.order_take(kind),
            draw: self.draw(kind, allocation),
            has_consumers: kind != FODDER_KIND || allocation.last_fodder_need > NOTHING,
        }
    }
}

/// **IS THE BAND'S FOOD ORDER FALLING?** - the one judgement leadership, the wire's order line and the
/// chief's proposals share: the `food` order reads [`OrderVerdict::Falling`] through
/// [`OrderReadings::figures`] (below target and what comes in is below what is drawn). `false` for a
/// band holding no food order.
pub fn food_order_is_falling(
    cohort: &crate::components::PopulationCohort,
    allocation: &LaborAllocation,
    reachable_store_food: f32,
) -> bool {
    let Some(order) = allocation.order_for(FOOD_KIND) else {
        return false;
    };
    let readings = OrderReadings::of(cohort, reachable_store_food);
    let on_hand = |kind: &str| cohort.stores.material_total(kind).to_f32();
    readings
        .figures(FOOD_KIND, order, allocation, &on_hand)
        .verdict()
        == Some(OrderVerdict::Falling)
}

/// Whether a forage or hunt row stands on an improvement (a tended patch, a field, a tamed or
/// corralled herd), which the chief never retires.
pub fn row_is_improvement(
    sources: &crate::take_claims::ClaimSources<'_>,
    target: &LaborTarget,
) -> bool {
    match target {
        LaborTarget::Forage { tile, .. } => sources
            .forage
            .patch(*tile)
            .is_some_and(|patch| patch.ladder_position() > NOTHING),
        LaborTarget::Hunt { fauna_id, .. } => sources
            .herds
            .find(fauna_id)
            .is_some_and(|herd| herd.is_corralled() || herd.ladder_position() > NOTHING),
        // A storage build the chief ordered (a drying rack, a pit) is an improvement: it is kept.
        LaborTarget::Band { .. } | LaborTarget::Tile { .. } => true,
        _ => false,
    }
}

/// The tile a forage or hunt row's source stands on: the patch's tile, the herd's current tile.
pub fn source_tile(
    sources: &crate::take_claims::ClaimSources<'_>,
    target: &LaborTarget,
) -> Option<UVec2> {
    match target {
        LaborTarget::Forage { tile, .. } => Some(*tile),
        LaborTarget::Hunt { fauna_id, .. } => sources.herd(fauna_id).map(|herd| herd.position()),
        _ => None,
    }
}

/// **THE CRAFTERS THE GEAR FOR THE CHIEF'S SOURCE ROWS TAKES** - per equipment item, the crafters one
/// unit costs (`crafters_per_item` of the first recipe the band can work that makes it; no entry: the
/// band cannot make it, so nobody is counted) and the crafters the bench's orders for it claim (per order
/// the larger of `crew_dealt` and `crew_kit_wanted`, the figure [`crate::components::BandBench::claimed_total`]
/// sums), which the listing hands back to the pool and charges per listed source instead.
#[derive(Debug, Clone, Default)]
pub struct GearCrafters {
    /// Crafters per unit of the item.
    pub per_item: std::collections::BTreeMap<String, u32>,
    /// Crafters the bench's orders making the item claim.
    pub claimed: std::collections::BTreeMap<String, u32>,
    /// The recipe the chief queues to make the item (the first one the band can work); the same recipe `per_item` prices.
    pub recipe_of: std::collections::BTreeMap<String, String>,
    /// **The crafters the bench's orders for the item can seat** (the cap the last staffing stamped on each: nobody for an
    /// order short of its inputs). Only an item with an order is here; one with none is priced in full, as the order the chief
    /// queues for it is not yet seen.
    pub seats: std::collections::BTreeMap<String, u32>,
}

impl GearCrafters {
    /// Struck from the recipe book (what the band knows how to make) and the bench's orders.
    pub fn of(
        recipes: &crate::recipes_config::RecipesConfig,
        knows_craft: &dyn Fn(&str) -> bool,
        bench: Option<&crate::components::BandBench>,
    ) -> Self {
        let mut gear = Self::default();
        for (recipe_id, recipe) in recipes.recipes() {
            let Some(item) = recipe.output_equipment_id() else {
                continue;
            };
            if crate::crafting::first_unknown_craft(recipe, knows_craft).is_some() {
                continue;
            }
            if let std::collections::btree_map::Entry::Vacant(slot) =
                gear.per_item.entry(item.to_string())
            {
                slot.insert(recipe.crafters_per_item);
                gear.recipe_of
                    .insert(item.to_string(), recipe_id.to_string());
            }
        }
        // The crew at a spare-only order is free for any other work (`BandBench::claimed_total`), so it
        // is no claim on the listing's pool and no seat the listed sources' crafters may take.
        for order in bench
            .map_or(&[][..], |bench| bench.orders.as_slice())
            .iter()
            .filter(|order| !order.is_spare_hands_only())
        {
            let Some(item) = recipes
                .recipe(&order.recipe_id)
                .and_then(|recipe| recipe.output_equipment_id())
            else {
                continue;
            };
            *gear.claimed.entry(item.to_string()).or_insert(0) += order.crew.total();
            *gear.seats.entry(item.to_string()).or_insert(0) += order.crew_cap;
        }
        gear
    }

    /// The claim of the orders making any of `items`: what the listing prices itself instead of netting
    /// it off the pool.
    fn claimed_for(&self, items: &std::collections::BTreeSet<&str>) -> u32 {
        self.claimed
            .iter()
            .filter(|(item, _)| items.contains(item.as_str()))
            .map(|(_, crew)| *crew)
            .sum()
    }
}

/// **THE LISTING'S RUNNING GEAR BILL**: the shelf each item has left to arm listed sources. The crafters
/// a listed source adds are its own unarmed units' (the order the bench holds for the item is sized to
/// last turn's roster and is not charged again: its claim comes back to the pool in the listing).
struct GearBill<'a> {
    gear: &'a GearCrafters,
    shelf: std::collections::BTreeMap<String, u32>,
    /// The seats each item's orders have left for the crafters the listed sources add.
    seats_left: std::collections::BTreeMap<String, u32>,
}

impl<'a> GearBill<'a> {
    fn new(gear: &'a GearCrafters) -> Self {
        Self {
            gear,
            shelf: std::collections::BTreeMap::new(),
            seats_left: gear.seats.clone(),
        }
    }

    /// **WHETHER A BARE HAND AT `candidate` TAKES NOTHING AND THE SHELF CANNOT ARM ITS KITTED CREW**: the source wants gear
    /// (a basket for a gather) its bare crew cannot do without, and the shelf, as the listing has drawn it down, holds
    /// fewer units than `heads` need. Such a row lands no food next turn, so it does not cover the want.
    fn leaves_the_crew_unarmed(
        &self,
        site: &DigSiteInputs<'_>,
        candidate: &Candidate,
        heads: u32,
    ) -> bool {
        let equipment = site.sources.equipment;
        !candidate.bare_can_take
            && candidate.gear.iter().any(|(item, people)| {
                let on_shelf = self
                    .shelf
                    .get(&**item)
                    .copied()
                    .unwrap_or_else(|| site.band_kit.live_units(item, equipment));
                on_shelf < crate::staffing::units_for(heads, *people)
            })
    }

    /// The crafters listing `candidate` at `heads` hands adds, priced by [`price_food_row`] - the one arithmetic the
    /// offer gate's listing reads too - against the shelf as the listing has drawn it down (in listing order). An item
    /// nobody can make counts none. Returns the crafters and the heads the row is priced at (`heads`, the KITTED crew,
    /// once).
    fn add(&mut self, site: &DigSiteInputs<'_>, candidate: &Candidate, heads: u32) -> (u32, u32) {
        let equipment = site.sources.equipment;
        for (item, _) in &candidate.gear {
            self.shelf
                .entry(item.to_string())
                .or_insert_with(|| site.band_kit.live_units(item, equipment));
        }
        let price = price_food_row(
            heads,
            &candidate.gear,
            &|item| self.shelf.get(&**item).copied().unwrap_or(0),
            &|item| self.gear.per_item.get(&**item).copied().unwrap_or(0),
        );
        for (item, armed) in &price.armed {
            if let Some(left) = self.shelf.get_mut(&**item) {
                *left -= *armed;
            }
        }
        // A crafter is priced only where a bench seat stands for him: an item whose order cannot take a crafter (its inputs
        // are short) adds none, so the hands are not held in the budget for work nobody can do.
        let crafters = price
            .lack_units
            .iter()
            .map(|(item, units)| {
                let wanted = self
                    .gear
                    .per_item
                    .get(&**item)
                    .copied()
                    .unwrap_or(0)
                    .saturating_mul(*units);
                match self.seats_left.get_mut(&**item) {
                    Some(room) => {
                        let seated = wanted.min(*room);
                        *room -= seated;
                        seated
                    }
                    None => wanted,
                }
            })
            .sum();
        (crafters, heads)
    }
}

/// One forage patch or herd the chief could work.
struct Candidate {
    target: LaborTarget,
    key: String,
    tile: UVec2,
    herd: String,
    /// **Hex distance from camp to the source's tile** (a herd: where it stands now): the chief's ranking key.
    distance: u32,
    /// What one hand brings HOME a turn after the walk (`keep_on_hand::caravan_net_per_hand`);
    /// equal to [`Self::units_per_hand`] inside the apron.
    net_units_per_hand: f32,
    /// `Some(FODDER_KIND)` when the source gives more fodder than food per hand, else food.
    order: &'static str,
    /// The product's units per hand at the floor.
    units_per_hand: f32,
    /// The product's units the source gives a turn at the floor without being drawn down.
    sustainable_units: f32,
    /// The most of the product the chief may ask of the source a turn: [`Self::sustainable_units`]
    /// plus its stock above the floor spread over `keep_on_hand_refill_turns`.
    cap_units: f32,
    /// The product's units per biomass.
    rate: f32,
    /// A forageable patch with a build underway on it (Sow, Cultivate, Farm): the chief fills its
    /// full builder crew AND its full harvest crew before any other site is listed.
    build_site: bool,
    /// The gear the source's crew wants: each item of the job's default kit with the people one unit arms.
    gear: Vec<(std::sync::Arc<str>, u32)>,
    /// The kitted crew that holds the source at its floor ([`crate::staffing::SourceProbe::hold_crew`]): the heads the
    /// listing prices the row at.
    hold_crew: u32,
    /// Whether a bare-handed crew takes anything from the source ([`crate::staffing::SourceProbe::bare_can_work`]).
    bare_can_take: bool,
}

/// Retire the chief's row on `key` that a nearer band took the source from, unless its cargo is walking
/// home, a build is declared on it, or its party has begun hauling. **A party still walking out has
/// taken nothing**, so it is stood down (returned for the caller to walk home) rather than left to hold
/// the source beside the nearer band.
pub fn retire_listed_row(
    allocation: &mut LaborAllocation,
    key: &str,
) -> Option<(LaborTarget, crate::work_party::WorkParty)> {
    if !allocation.order_rows.contains_key(key) {
        return None;
    }
    let row = allocation
        .assignments
        .iter_mut()
        .find(|row| source_key(&row.target).is_some_and(|held| held == key))?;
    let target = row.target.clone();
    let fresh = row.party.take_if(|party| party.is_walking_out());
    if source_pinned(allocation, &target) {
        if let Some(row) = allocation
            .assignments
            .iter_mut()
            .find(|row| row.target.same_source(&target))
        {
            row.party = fresh;
        }
        return None;
    }
    allocation.drop_source_row(&target);
    allocation.order_rows.remove(key);
    allocation.handed_rows.remove(key);
    fresh.map(|party| (target, party))
}

/// Whether a forage or hunt row may neither move nor go: its party is out, a walk of its cargo is on
/// the road, or a build is declared on its source.
pub fn source_pinned(allocation: &LaborAllocation, target: &LaborTarget) -> bool {
    let party_out = allocation
        .assignments
        .iter()
        .any(|row| row.target.same_source(target) && row.party.is_some());
    let cargo_walking = allocation
        .homeward
        .iter()
        .any(|walk| walk.target.same_source(target));
    let build_declared = allocation
        .builds
        .iter()
        .any(|build| match (&build.source, target) {
            (BuildSource::Patch(at), LaborTarget::Forage { tile, .. }) => at == tile,
            (BuildSource::Herd(id), LaborTarget::Hunt { fauna_id, .. }) => id == fauna_id,
            _ => false,
        });
    party_out || cargo_walking || build_declared
}

/// **WHICH ORDER A SOURCE BELONGS TO** - fodder only when it gives STRICTLY more fodder than food per
/// hand, food otherwise. The one rule the chief's candidates and an approved proposal's new row read.
pub(crate) fn product_kind(food_per_hand: f32, fodder_per_hand: f32) -> &'static str {
    if fodder_per_hand > food_per_hand {
        FODDER_KIND
    } else {
        FOOD_KIND
    }
}

/// **THE SHARE OF WHAT A HAND CUTS ON THE PATCH AT `tile` THAT LANDS HOME** - the food order's own
/// net-per-hand over its raw per-hand, struck through the same caravan forecast (the walk past the apron,
/// the road bonus, the transit rot of the basket). `1` inside the apron, `0` where nothing lands, `None`
/// where the patch gives no candidate food at all. The proposals rank a build's gain by it.
pub(crate) fn patch_landed_share(
    site: &DigSiteInputs<'_>,
    keeping: &crate::demographics_config::KeepingConfig,
    tile: UVec2,
) -> Option<f32> {
    let crew = probe_crew(site.hands);
    let candidate = candidate_of_site(
        site,
        keeping,
        forage_target(tile, DEFAULT_ESCAPEMENT_FLOOR),
        tile,
        String::new(),
        crew,
        true,
    );
    match candidate {
        Some(found) if found.units_per_hand > NOTHING => {
            Some((found.net_units_per_hand / found.units_per_hand).clamp(NOTHING, 1.0))
        }
        Some(_) => None,
        // `candidate_of_site` drops a source nothing lands from: that is a share of nothing.
        None => Some(NOTHING),
    }
}

fn candidate_of(
    inputs: &FoodInputs<'_>,
    target: LaborTarget,
    tile: UVec2,
    herd: String,
    crew: f32,
    fodder_wanted: bool,
) -> Option<Candidate> {
    candidate_of_site(
        inputs.site,
        inputs.keeping,
        target,
        tile,
        herd,
        crew,
        fodder_wanted,
    )
}

fn candidate_of_site(
    site: &DigSiteInputs<'_>,
    keeping: &crate::demographics_config::KeepingConfig,
    target: LaborTarget,
    tile: UVec2,
    herd: String,
    crew: f32,
    fodder_wanted: bool,
) -> Option<Candidate> {
    let sources = site.sources;
    let refill = sources.labor.keep_on_hand_refill_turns as f32;
    let probe = probe_source(sources, site.band_kit, &target, crew, refill)?;
    if !probe.viable {
        return None;
    }
    let food_per_hand = probe.per_hand * probe.food_rate;
    let fodder_per_hand = probe.per_hand * probe.fodder_rate;
    // **Which order the source feeds**: the one `product_kind` names - except that where nothing draws
    // on hay (`fodder_wanted` false) a source giving ANY food is food: a crew there brings food home,
    // and the other order has no want to cap it.
    let (order, units_per_hand, rate) = if product_kind(food_per_hand, fodder_per_hand)
        == FODDER_KIND
        && (fodder_wanted || probe.food_rate <= NOTHING)
    {
        if !fodder_wanted {
            return None;
        }
        (FODDER_KIND, fodder_per_hand, probe.fodder_rate)
    } else if probe.food_rate > NOTHING {
        (FOOD_KIND, food_per_hand, probe.food_rate)
    } else {
        return None;
    };
    // The pack one hand carries home, in biomass, at the band's best live kit for the job: baskets
    // for a gather, the sled for a hunt (a herd's pack is seated in whole animals).
    let kit = sources.equipment.default_kit(target.kit_job());
    let pack = if herd.is_empty() {
        // The gather pack is the carrier lift a worker holding the kit makes (a held basket's
        // `forage_hold`, else the porter's), not the picking rate.
        sources
            .equipment
            .forage_pack_per_worker_biomass(site.carry, &kit, site.band_kit)
    } else {
        // A hunt's pack is the carrier lift a worker holding the kit makes (`carry::worker_lift`).
        let pack =
            sources
                .equipment
                .hunt_per_worker_biomass_capacity(site.carry, &kit, site.band_kit);
        sources.herd(&herd).map_or(pack, |found| {
            crate::work_party::hunt_pack_biomass(&found, sources.fauna, pack)
        })
    };
    // **A pack rots by its walk**: the food a far source's packs carry is struck by the keeping
    // classes it is made of (a herd's one class, a patch's basket), so a walk that outlasts a class's
    // shelf life lands none of it. Fodder is hay: it has no keeping class and does not rot.
    let rot = if order == FODDER_KIND {
        None
    } else if herd.is_empty() {
        let composition = (sources.ground_of)(tile)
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
        sources.patch(tile).map(|patch| {
            crate::work_party::TransitRot::of_patch(
                keeping,
                &patch,
                &composition,
                sources.flora,
                &sources.labor.forage,
                &crate::components::TakeSelection::EVERYTHING,
            )
        })
    } else {
        sources.herd(&herd).map(|found| {
            crate::work_party::TransitRot::of_herd(keeping, sources.fauna, &found.species)
        })
    };
    let net_units_per_hand = crate::keep_on_hand::caravan_net_per_hand(
        site,
        tile,
        pack,
        units_per_hand,
        probe.per_hand,
        rot.as_ref(),
    );
    // A source whose food rots on the walk home (nothing lands that keeps) feeds nobody: no candidate.
    if net_units_per_hand <= NOTHING {
        return None;
    }
    let gear = crate::staffing::source_gear_wants(sources, &target);
    Some(Candidate {
        key: source_key(&target)?,
        net_units_per_hand,
        target,
        tile,
        herd,
        distance: site.camp.map_or(0, |camp| camp.distance_to(tile)),
        order,
        units_per_hand,
        sustainable_units: probe.sustainable * rate,
        // No source is asked for more than the crew the band could field takes.
        cap_units: (probe.cap * rate).min(units_per_hand * crew),
        rate,
        build_site: false,
        gear,
        hold_crew: probe.hold_crew,
        bare_can_take: probe.bare_can_work,
    })
}

/// **THE HEAD COUNT A SOURCE IS PROBED AT**: the hands the band could field, never below one. It is
/// the crew the deal itself strikes kit coverage over, so the probe's per-hand rate is the one the
/// deal will see.
pub(crate) fn probe_crew(hands: u32) -> f32 {
    hands.max(MIN_PROBE_CREW) as f32
}

/// The fewest heads a probe prices a source at.
const MIN_PROBE_CREW: u32 = 1;

fn forage_target(tile: UVec2, floor: f32) -> LaborTarget {
    LaborTarget::Forage {
        tile,
        floor,
        species: None,
        take_species: TakeSelection::EVERYTHING,
    }
}

fn hunt_target(id: &str, floor: f32) -> LaborTarget {
    LaborTarget::Hunt {
        fauna_id: id.to_string(),
        floor,
        move_with_herd: false,
        leave_kill: false,
    }
}

/// **SHORT OF FOOD**: the food order reads Falling, or its want (the draw plus the deficit spread over
/// `refill` turns) exceeds what the sites the band already works brought in last turn - every food row
/// that is not the chief's listed row, plus the chief's own rows with a crew or a party out. The deal
/// then funds the food sites before the builds and the other orders' rows. Read the same whoever owns
/// the order.
fn food_is_short(
    allocation: &LaborAllocation,
    inputs: &FoodInputs<'_>,
    order: &BandOrder,
    refill: f32,
) -> bool {
    let kind = FOOD_KIND;
    let draw = inputs.readings.draw(kind, allocation);
    let turns = inputs.readings.turns(kind, allocation);
    let target_turns = order_target_turns(kind, order, allocation);
    let want = if draw > NOTHING {
        let deficit_units = if turns < target_turns {
            (target_turns - turns) * draw
        } else {
            NOTHING
        };
        draw + deficit_units / refill
    } else {
        NOTHING
    };
    let mut incoming = NOTHING;
    for (index, row) in allocation.assignments.iter().enumerate() {
        if matches!(row.target, LaborTarget::Extract { .. }) {
            continue;
        }
        let Some(key) = source_key(&row.target) else {
            continue;
        };
        if allocation.order_rows.get(&key).map(String::as_str) == Some(kind) {
            continue;
        }
        let Some(yields) = allocation.last_yields.get(index) else {
            continue;
        };
        incoming += yields.actual;
    }
    let worked_chief_take: f32 = allocation
        .assignments
        .iter()
        .enumerate()
        .filter(|(_, row)| row.staffing.total() > 0 || row.party.is_some())
        .filter(|(_, row)| allocation.row_order(&row.target) == Some(kind))
        .filter_map(|(index, _)| allocation.last_yields.get(index))
        .map(|yields| yields.actual)
        .sum();
    let falling = inputs
        .readings
        .figures(kind, order, allocation, &|_| NOTHING)
        .verdict()
        == Some(OrderVerdict::Falling);
    falling || want > incoming + worked_chief_take
}

/// **KEEP THE CHIEF'S FOOD AND FODDER ROWS WHERE HIS ORDERS SAY** - run right after
/// [`crate::keep_on_hand::manage_dig_rows`], before staffing, by the turn and by every command
/// restaff. See the module documentation.
pub fn manage_food_orders(
    allocation: &mut LaborAllocation,
    inputs: &FoodInputs<'_>,
    has_leader: bool,
    rivals: &crate::source_holders::OtherBands,
) {
    allocation.food_short = false;
    if !has_leader {
        allocation.order_pool = inputs.pool;
        return;
    }
    allocation.order_pool = inputs.pool.saturating_sub(inputs.bench_hands);
    let sources = inputs.site.sources;
    let refill = sources.labor.keep_on_hand_refill_turns as f32;
    let crew = probe_crew(inputs.pool);
    let best = DEFAULT_ESCAPEMENT_FLOOR;

    // **Whether the fodder order has anything to feed**: hay eaters and a chief-owned order. Where not, a
    // source giving ANY food is food whatever it gives of fodder, and a hay-only source is no candidate.
    let fodder_wanted = allocation.last_fodder_need > NOTHING && allocation.chief_owns(FODDER_KIND);

    // **A HUNT THAT LEAVES ITS KILL IS NEVER THE CHIEF'S**: it feeds nobody, so no food order lists
    // it, sizes it or drops it.
    let left_kills: std::collections::BTreeSet<String> = allocation
        .assignments
        .iter()
        .filter(|row| {
            let far_posting = inputs.site.camp.is_some_and(|camp| {
                !crate::hunt_by_need::camp_kill_hunt(
                    &row.target,
                    sources.herds,
                    Some(camp.position),
                    sources.labor,
                    &camp.ground,
                )
            });
            crate::work_party::leaves_the_kill(&row.target, far_posting)
        })
        .filter_map(|row| source_key(&row.target))
        .collect();
    for key in &left_kills {
        allocation.order_rows.remove(key);
        allocation.handed_rows.remove(key);
    }

    // Every candidate source, in a stable order.
    let mut candidates: Vec<Candidate> = Vec::new();
    let mut tiles: Vec<UVec2> = sources.forage.patches.keys().copied().collect();
    tiles.sort_by_key(|tile| (tile.y, tile.x));
    for tile in tiles {
        // **The chief's fence**: he only picks sites inside the band's local range.
        if !(inputs.tile_known)(tile) || !inputs.site.inside_fence(tile) {
            continue;
        }
        let Some(patch) = sources.forage.patch(tile) else {
            continue;
        };
        // **A crew must take something**: a patch still at the wild rung has the gather season the
        // wild rung's own site rule leaves it ([`crate::forage::gather_season`], zero off a gathering
        // site), so ground a player's `assign_labor forage` would refuse is no candidate. A Tended or
        // Farm patch the band holds off-site keeps its season and stays one.
        if !patch.is_cultivated() && (sources.season_of)(tile) <= NOTHING {
            continue;
        }
        if let Some(candidate) = candidate_of(
            inputs,
            forage_target(tile, best),
            tile,
            String::new(),
            crew,
            fodder_wanted,
        ) {
            candidates.push(candidate);
        }
    }
    for herd in sources.herds.entries() {
        let herbivore = sources
            .fauna
            .species_by_display(&herd.species)
            .is_some_and(|def| def.diet == crate::fauna_config::Diet::Herbivore);
        if !herbivore || !(inputs.herd_known)(herd) || !inputs.site.inside_fence(herd.position()) {
            continue;
        }
        if let Some(candidate) = candidate_of(
            inputs,
            hunt_target(&herd.id, best),
            herd.position(),
            herd.id.clone(),
            crew,
            fodder_wanted,
        ) {
            candidates.push(candidate);
        }
    }

    // **ONE BAND OF A PEOPLE PER SOURCE** (`source_holders`): a source another band of the chief's
    // people holds a row on is no candidate - unless the chief's own listed row there wins the
    // duplicate (the other band's row is chief-listed and the higher-numbered band's).
    candidates.retain(|candidate| {
        let mine_listed = allocation.order_rows.contains_key(&candidate.key)
            && allocation
                .assignments
                .iter()
                .any(|row| source_key(&row.target).is_some_and(|key| key == candidate.key));
        let improved = row_is_improvement(sources, &candidate.target);
        !rivals.blocks_candidate(&candidate.key, candidate.tile, mine_listed, improved)
    });

    // **The gear orders for his own source rows are priced in the listing, not netted off the pool**:
    // the bench's claim for the items his candidates' crews want comes back to the pool, and each
    // listed source then pays the crafters of the gear its harvesters lack. Build-tool orders and every
    // other order keep their claim off the pool.
    let gear_items: std::collections::BTreeSet<&str> = candidates
        .iter()
        .flat_map(|candidate| candidate.gear.iter().map(|(item, _)| &**item))
        .collect();
    let row_gear_claim = inputs.gear.claimed_for(&gear_items).min(inputs.bench_hands);
    let pool = inputs
        .pool
        .saturating_sub(inputs.bench_hands - row_gear_claim);
    allocation.order_pool = pool;

    // **A forageable site with a build underway is worked as one site**: builders and harvesters both.
    for candidate in candidates.iter_mut() {
        candidate.build_site = candidate.herd.is_empty()
            && allocation.builds.iter().any(
                |build| matches!(&build.source, BuildSource::Patch(at) if *at == candidate.tile),
            );
    }
    // **The order a source belongs to is re-read EVERY pass**: a row listed under the other order when
    // its product now says otherwise (a stamp made at approval, a crop since changed) moves. A row
    // filed under fodder kept its one head however much food the land gave.
    let refiled: Vec<(String, &'static str)> = allocation
        .order_rows
        .iter()
        .filter(|(_, kind)| is_row_kind(kind))
        .filter_map(|(key, kind)| {
            candidates
                .iter()
                .find(|candidate| {
                    candidate.key == *key
                        && candidate.order != kind.as_str()
                        && allocation.chief_owns(candidate.order)
                })
                .map(|candidate| (key.clone(), candidate.order))
        })
        .collect();
    for (key, order) in refiled {
        allocation.order_rows.insert(key, order.to_string());
    }

    // Adoption: a chief's arrival or a whole-kind claim lists the band's existing rows under the
    // order their product belongs to.
    let adopting: Vec<String> = allocation
        .adopt_pending
        .iter()
        .filter(|kind| is_row_kind(kind) && allocation.chief_owns(kind))
        .cloned()
        .collect();
    if !adopting.is_empty() {
        let rows: Vec<LaborTarget> = allocation
            .assignments
            .iter()
            .map(|row| row.target.clone())
            .collect();
        for target in rows {
            if matches!(target, LaborTarget::Extract { .. }) {
                continue;
            }
            let Some(key) = source_key(&target) else {
                continue;
            };
            if allocation.order_rows.contains_key(&key) || left_kills.contains(&key) {
                continue;
            }
            let order = candidates
                .iter()
                .find(|candidate| candidate.key == key)
                .map_or(FOOD_KIND, |candidate| candidate.order);
            if adopting.iter().any(|kind| kind == order) {
                allocation.order_rows.insert(key, order.to_string());
            }
        }
        for kind in &adopting {
            allocation.adopt_pending.remove(kind);
        }
    }

    // **SHORT OF FOOD whoever owns the order**: a food order the player holds is read exactly as the
    // chief's is (its rows are the player's, so every one counts as incoming); the chief's own is
    // read in the loop below, once the listing has settled its rows.
    if !allocation.chief_owns(FOOD_KIND) {
        if let Some(order) = allocation.order_for(FOOD_KIND).copied() {
            allocation.food_short = food_is_short(allocation, inputs, &order, refill);
        }
    }

    // The orders, in Priority order, food first on a tie.
    let mut orders: Vec<(&'static str, SourcePriority)> = [FOOD_KIND, FODDER_KIND]
        .into_iter()
        .filter(|kind| allocation.chief_owns(kind))
        .filter_map(|kind| Some((kind, allocation.order_for(kind)?.priority)))
        .collect();
    orders.sort_by_key(|order| std::cmp::Reverse(order.1));

    // The heads the chief has to deal across both orders, filled in the orders' own sequence: the
    // listing's budget (`deal_budget`: pool less scouts and keepers) less the builders. A player's forage or hunt row is
    // NOT subtracted: staffing deals every forage and hunt row from the one pool, round-robin, so
    // its last crew is a result of that deal, not a claim on hands.
    let scout_heads: u32 = allocation
        .assignments
        .iter()
        .filter(|row| matches!(row.target, LaborTarget::Scout))
        .map(|row| row.staffing.total())
        .sum();
    let keeper_heads: u32 = allocation
        .assignments
        .iter()
        .filter(|row| row.for_tribe.is_none() && !matches!(row.target, LaborTarget::Scout))
        .map(|row| row.staffing.keepers)
        .sum();
    // **The listing's budget, builds NOT taken off it**: "for sites you are already harvesting, the next priority is
    // builds" - a site the band already works keeps its steady crew before any build gets a hand, so the builders
    // come off what the worked rows leave (`build_reserve`, held back from the NEW sites only), exactly the order the
    // deal deals them in.
    let mut hands_left = deal_budget(pool, scout_heads, keeper_heads, 0);
    let build_reserve = inputs.build_heads;
    let mut gear_bill = GearBill::new(inputs.gear);

    for (kind, priority) in orders {
        let order = *allocation.order_for(kind).expect("a chief-owned order");
        let draw = inputs.readings.draw(kind, allocation);
        let turns = inputs.readings.turns(kind, allocation);
        let target_turns = order_target_turns(kind, &order, allocation);
        let below = turns < target_turns;
        let want = if draw > NOTHING {
            let deficit_units = if below {
                (target_turns - turns) * draw
            } else {
                NOTHING
            };
            draw + deficit_units / refill
        } else {
            NOTHING
        };
        let floor = if below {
            best
        } else {
            sources.labor.band_orders.learning_floor
        };

        // What every row that is not this order's chief row brought in of this product LAST TURN
        // (`last_yields`, the one-turn lag `material_draw` accepts): a row the band was too short of
        // hands to staff brought in nothing, and counting its site's sustainable take would leave the
        // other order short.
        let mut incoming = NOTHING;
        for (index, row) in allocation.assignments.iter().enumerate() {
            if matches!(row.target, LaborTarget::Extract { .. }) {
                continue;
            }
            let Some(key) = source_key(&row.target) else {
                continue;
            };
            if allocation.order_rows.get(&key).map(String::as_str) == Some(kind) {
                continue;
            }
            let Some(yields) = allocation.last_yields.get(index) else {
                continue;
            };
            incoming += if kind == FOOD_KIND {
                yields.actual
            } else {
                yields.fodder
            };
        }
        if kind == FOOD_KIND {
            allocation.food_short = food_is_short(allocation, inputs, &order, refill);
        }
        let mut want_left = (want - incoming).max(NOTHING);

        let mut ranked: Vec<&Candidate> = candidates
            .iter()
            .filter(|candidate| candidate.order == kind)
            .filter(|candidate| {
                // A source the player already works (or the other order does) is counted above.
                !allocation.assignments.iter().any(|row| {
                    source_key(&row.target).is_some_and(|key| key == candidate.key)
                        && allocation
                            .order_rows
                            .get(&candidate.key)
                            .map(String::as_str)
                            != Some(kind)
                })
            })
            .collect();
        // **Closest to camp first** (wrap-aware hex distance): the chief lists the sources nearest the camp
        // until the want is covered or the hands run out, so a near site never loses to a far one. Net food per
        // hand only breaks a tie at equal distance, then the patch he already works, then the most the source gives
        // a turn, then the key.
        ranked.sort_by(|a, b| {
            a.distance
                .cmp(&b.distance)
                .then(
                    b.net_units_per_hand
                        .partial_cmp(&a.net_units_per_hand)
                        .unwrap_or(std::cmp::Ordering::Equal),
                )
                .then_with(|| {
                    // The patch the chief already works comes first among equals ([`site_held`], shared
                    // with the wood and stone sites): a patch's cap falls as a turn's take draws it down.
                    site_held(allocation, &b.key, kind).cmp(&site_held(allocation, &a.key, kind))
                })
                .then(
                    b.cap_units
                        .partial_cmp(&a.cap_units)
                        .unwrap_or(std::cmp::Ordering::Equal),
                )
                .then(a.key.cmp(&b.key))
        });
        // Rows kept at no share whatever the listing (improvements, pinned rows) keep their last
        // staffing out of the budget, unless a candidate stands for them below.
        let kept_heads: u32 = allocation
            .order_rows
            .iter()
            .filter(|(key, listed)| {
                listed.as_str() == kind && !ranked.iter().any(|candidate| &candidate.key == *key)
            })
            .filter_map(|(key, _)| {
                allocation
                    .assignments
                    .iter()
                    .find(|row| source_key(&row.target).is_some_and(|held| &held == key))
            })
            .filter(|row| {
                row_is_improvement(sources, &row.target) || source_pinned(allocation, &row.target)
            })
            .map(|row| row.staffing.total())
            .sum();
        hands_left = hands_left.saturating_sub(kept_heads);
        let mut unlisted_heads: u32 = 0;
        // The steady crews of the worked rows still to be listed: a new site never takes the hands they need.
        let is_worked = |key: &String| {
            allocation.assignments.iter().any(|row| {
                source_key(&row.target).is_some_and(|held| &held == key)
                    && (row.staffing.total() > 0 || row.party.is_some())
            })
        };
        let heads_of = |candidate: &Candidate| {
            let party_hands = allocation
                .assignments
                .iter()
                .find(|row| source_key(&row.target).is_some_and(|held| held == candidate.key))
                .and_then(|row| row.party.as_ref())
                .map_or(0, |party| party.workers);
            candidate.hold_crew.max(party_hands)
        };
        let mut worked_pending: u32 = ranked
            .iter()
            .filter(|candidate| is_worked(&candidate.key))
            .map(|candidate| heads_of(candidate))
            .sum();
        allocation.keep_reach.insert(
            kind.to_string(),
            crate::components::KeepReach {
                gives: Some(ranked.iter().map(|candidate| candidate.cap_units).sum()),
                want: want_left,
            },
        );
        let mut set: Vec<&Candidate> = Vec::new();
        let mut shares: Vec<(String, KeepShare)> = Vec::new();
        for candidate in ranked {
            // A site with a build underway is filled to the FULL harvest crew the land gives at the
            // floor (the probe's cap, which honours the floor and draws the stock above it only over
            // the refill turns), whatever the want; the others stop when the want is covered.
            if want_left <= NOTHING && !candidate.build_site {
                break;
            }
            let units = if candidate.build_site {
                candidate.cap_units
            } else {
                candidate.cap_units.min(want_left)
            };
            // **A listed row's steady crew is its whole share**, struck with every head armed (`hold_heads` over
            // `EVERY_HEAD_ARMED`): the draw does not split it into a hold part and a refill part, so the crew the
            // listing prices, the gear order is sized to and the deal funds are one number.
            let hold_units = units;
            let take = units / candidate.rate.max(f32::EPSILON);
            // **A listed row is priced as the deal prices it** ([`price_food_row`], through the gear bill): its kitted hold
            // crew, floored by the hands its standing party already has - the steady crew the deal funds it at. A
            // build site's harvest row is the same row, so the site holds exactly what the deal reserves.
            let party_hands = allocation
                .assignments
                .iter()
                .find(|row| source_key(&row.target).is_some_and(|held| held == candidate.key))
                .and_then(|row| row.party.as_ref())
                .map_or(0, |party| party.workers);
            let heads = candidate.hold_crew.max(party_hands);
            // **A build site's crew is extra to the want**: it is listed whatever the want says, so what it
            // takes does not count toward covering the want - otherwise every build site the chief lists
            // covers the want sooner and pushes a lower-ranked row, and the party posted on it, off the list.
            // **A row whose crew cannot be armed lands no food**, so it does not cover the want either: the chief lists
            // the next site a bare crew can work, and the gear order he queues arms this one when it is made.
            let unarmed = gear_bill.leaves_the_crew_unarmed(inputs.site, candidate, heads);
            if !candidate.build_site && !unarmed {
                want_left = (want_left - units).max(NOTHING);
            }
            if candidate.build_site {
                allocation
                    .keep_build_sites
                    .insert(candidate.key.clone(), heads);
            }
            let worked = is_worked(&candidate.key);
            if worked {
                worked_pending = worked_pending.saturating_sub(heads);
            }
            // A new site gets only what the worked rows and the builds leave; a worked row, the whole budget.
            let available = if worked {
                hands_left
            } else {
                hands_left
                    .saturating_sub(worked_pending)
                    .saturating_sub(build_reserve)
            };
            if available == 0 {
                unlisted_heads += heads;
                continue;
            }
            // **The last row reached may cross the budget, priced at the hands left** (the deal funds it
            // with the hands left); `hands_left` is then nothing and no later row is listed.
            let (crafters, seated) = gear_bill.add(inputs.site, candidate, heads);
            hands_left = hands_left.saturating_sub(seated.saturating_add(crafters));
            shares.push((
                kind.to_string(),
                KeepShare {
                    tile: candidate.tile,
                    herd: candidate.herd.clone(),
                    hold: hold_units / candidate.rate.max(f32::EPSILON),
                    take,
                },
            ));
            set.push(candidate);
        }
        allocation.keep_shares.extend(shares);
        allocation
            .keep_unlisted_heads
            .insert(kind.to_string(), unlisted_heads);

        // The chief's existing rows of this order: in the set they stay, improvements and pinned
        // rows stay at no share, the rest go.
        let listed: Vec<String> = allocation
            .order_rows
            .iter()
            .filter(|(_, listed)| listed.as_str() == kind)
            .map(|(key, _)| key.clone())
            .collect();
        for key in listed {
            let Some(target) = allocation
                .assignments
                .iter()
                .find(|row| source_key(&row.target).is_some_and(|held| held == key))
                .map(|row| row.target.clone())
            else {
                allocation.order_rows.remove(&key);
                continue;
            };
            let in_set = set.iter().any(|candidate| candidate.key == key);
            let improvement = row_is_improvement(sources, &target);
            // A duplicate this chief loses is retired whatever the row is (an improvement, a row
            // handed to him one at a time): the other band keeps the ground. The cargo rule still
            // holds, so a pinned row waits to be unpinned.
            let lost_to_another_band = source_tile(sources, &target)
                .is_some_and(|tile| rivals.outranks_my_listed_row(&key, tile, improvement));
            if (lost_to_another_band
                || (!in_set && !improvement && !allocation.handed_rows.contains(&key)))
                && !source_pinned(allocation, &target)
            {
                allocation.drop_source_row(&target);
                allocation.order_rows.remove(&key);
            }
        }
        allocation
            .handed_rows
            .retain(|key| allocation.order_rows.contains_key(key));
        // A row for each set site that lacks one.
        for candidate in &set {
            let held = allocation
                .assignments
                .iter()
                .any(|row| source_key(&row.target).is_some_and(|key| key == candidate.key));
            if !held {
                let mut target = candidate.target.clone();
                set_floor(&mut target, floor);
                allocation.set_staffed_row(target, None, None);
            }
            allocation
                .order_rows
                .entry(candidate.key.clone())
                .or_insert_with(|| kind.to_string());
        }
        // The chief's rows: the order's priority and floor, the whole basket, no Max.
        let mine: Vec<String> = allocation
            .order_rows
            .iter()
            .filter(|(_, listed)| listed.as_str() == kind)
            .map(|(key, _)| key.clone())
            .collect();
        for row in allocation.assignments.iter_mut() {
            let Some(key) = source_key(&row.target) else {
                continue;
            };
            if !mine.contains(&key) {
                continue;
            }
            set_floor(&mut row.target, floor);
            if let LaborTarget::Forage { take_species, .. } = &mut row.target {
                *take_species = TakeSelection::EVERYTHING;
            }
            row.priority = priority;
            row.max_workers = None;
        }
        // Published: what the order's sources give a turn at the floor.
        let total: f32 = candidates
            .iter()
            .filter(|candidate| candidate.order == kind)
            .map(|candidate| candidate.sustainable_units)
            .sum();
        allocation
            .keep_sustainable
            .insert(kind.to_string(), total + incoming);
        if let Some(best_site) = set.first() {
            allocation
                .last_keep_site
                .insert(kind.to_string(), best_site.tile);
        }
    }
}

fn set_floor(target: &mut LaborTarget, new_floor: f32) {
    match target {
        LaborTarget::Forage { floor, .. } | LaborTarget::Hunt { floor, .. } => *floor = new_floor,
        _ => {}
    }
}
