//! ⛔ **AN ORDERED MATERIAL IS KEPT ON HAND BY THE CHIEF, OR CREWED BY THE PLAYER** (#860 / #874,
//! `docs/plan_labor_at_scale.md` -> "Band orders - the chief").
//!
//! # ⛔ AN ORDER BELONGS TO A BAND WITH A LEADER
//!
//! Before a leader the player crews work directly. When a leader arrives, the first managing pass
//! gives the band an order for every kind `labor_config.band_orders.ordered_kinds` lists that it has
//! none for: owner [`OrderOwner::Chief`], at `starting_target[kind]`, priority Normal, and one feed
//! line per band says so ([`LaborAllocation::unannounced_takeover`], drained by
//! `leadership::announce_chief_takeover`). There is no "none": a target is always above zero, and who
//! works the kind is the order's owner. The chief's rows are the ones [`LaborAllocation::order_rows`] lists
//! under the order, for a material as for food - a row not listed is the player's whoever owns the
//! order, hand commands on it work, and what it brings in counts toward the order's want. A hand
//! command on a LISTED row is refused ([`order_refusal`]). *Crew it yourself* ([`release_order`])
//! hands every listed row to the player where it stands (one stand: [`release_row`]); *Hand it to the
//! chief* ([`claim_order`]) takes every row of the kind back over (one stand: [`claim_row`]). An order the player released stays the player's -
//! arrival only creates missing orders.
//!
//! The sim owns the chief's dig row - one per band per ordered material, on a site the game picks -
//! and staffs it from the deficit ([`crate::staffing`]'s `extract_input`).
//!
//! This module owns what is not staffing: the site the game picks ([`manage_dig_rows`]), the three
//! order transitions and the refusals the commands share.
//!
//! # The cargo rule: a row never moves or goes while anything of it is out
//!
//! A row is **pinned** ([`row_is_pinned`]) while its party is out, a walk carries its cargo home or a
//! build is declared on its site. A pinned row stays where it is until the next pass that finds it
//! unpinned moves or removes it. A release removes no row, so nothing is stranded there either.

use bevy::math::UVec2;

use crate::components::{
    BandEquipment, BandOrder, BuildSource, LaborAllocation, LaborTarget, OrderOwner,
    SourcePriority, DEFAULT_ESCAPEMENT_FLOOR, STRIP_IT_BARE,
};
use crate::extraction::{
    deposit_payoff, deposit_reachable, tile_deposit_capacity, tile_deposit_regrowth,
    working_default_kit, DEPOSIT_EMPTY, NO_DEPOSIT_GEAR,
};
use crate::extraction_config::{ExtractionConfig, NEVER_RENEWS, NO_DEPOSIT};
use crate::intensification::NO_DEPOSIT_FLOOR;
use crate::leadership::{BandLeadership, LeaderKind};
use crate::staffing::CampSite;
use crate::take_claims::ClaimSources;

/// The kind id of the food order: turns of food on hand over what the band eats in a turn.
pub const FOOD_KIND: &str = "food";
/// The kind id of the fodder order: turns of hay on hand over what the band's pens need.
pub const FODDER_KIND: &str = "fodder";

/// Whether `kind` is carried out by forage and hunt rows rather than by dig rows.
pub fn is_row_kind(kind: &str) -> bool {
    kind == FOOD_KIND || kind == FODDER_KIND
}

/// **A ROW'S IDENTITY** for [`LaborAllocation::order_rows`]: `f:<x>,<y>` for a forage patch,
/// `h:<herd id>` for a herd, `d:<material>:<x>,<y>` for a working (a dig row of one material on one
/// tile). `None` for any other row.
pub fn source_key(target: &LaborTarget) -> Option<String> {
    match target {
        LaborTarget::Forage { tile, .. } => Some(format!("f:{},{}", tile.x, tile.y)),
        LaborTarget::Hunt { fauna_id, .. } => Some(format!("h:{fauna_id}")),
        LaborTarget::Extract { tile, material, .. } => Some(dig_key(material, tile.x, tile.y)),
        LaborTarget::Band { branch, .. } => Some(band_improvement_key(branch.as_str())),
        LaborTarget::Tile { tile, branch } => {
            Some(tile_improvement_key(branch.as_str(), tile.x, tile.y))
        }
        _ => None,
    }
}

/// The [`source_key`] of the band's own improvement of `branch` (the drying rack).
pub fn band_improvement_key(branch: &str) -> String {
    format!("b:{branch}")
}

/// The [`source_key`] of the tile improvement of `branch` at `(x, y)` (the storage pit).
pub fn tile_improvement_key(branch: &str, x: u32, y: u32) -> String {
    format!("t:{branch}:{x},{y}")
}

/// The [`source_key`] of the working of `material` at `(x, y)`.
pub fn dig_key(material: &str, x: u32, y: u32) -> String {
    format!("d:{material}:{x},{y}")
}

/// **WHO KEEPS A BAND'S ORDERS, AS THE REFUSALS AND THE FEED NAME THEM**: the chief by name, or the
/// band's elders.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Keeper {
    /// "Orrin" or "Bitterbrook's elders".
    pub subject: String,
    /// Whether the subject takes the plural verb ("keep", "take").
    pub plural: bool,
}

impl Keeper {
    /// The keeper of a band with a leader, `None` for a leaderless band. `band_name` is the band's
    /// own name (a council is named for it).
    pub fn of(leadership: Option<&BandLeadership>, band_name: &str) -> Option<Self> {
        let leader = leadership?.leader.as_ref()?;
        Some(match leader.kind {
            LeaderKind::Chief => Self {
                subject: leader.name.clone(),
                plural: false,
            },
            LeaderKind::ElderCouncil => Self {
                subject: format!("{band_name}'s elders"),
                plural: true,
            },
        })
    }

    /// `verb` conjugated for the subject: "keeps" for a chief, "keep" for the elders.
    fn verb(&self, singular: &str, plural: &str) -> String {
        if self.plural { plural } else { singular }.to_string()
    }
}

/// **THE REFUSAL FOR A HAND COMMAND ON A KIND A CHIEF KEEPS ON HAND** (`assign_labor extract`,
/// `stop_labor`, `work_priority`), naming the keeper. `None` when the band crews the kind by hand.
pub fn order_refusal(
    allocation: &LaborAllocation,
    kind: &str,
    keeper: Option<&Keeper>,
) -> Option<String> {
    if !allocation.chief_owns(kind) {
        return None;
    }
    let keeper = keeper?;
    Some(format!(
        "{} {} {kind} on hand - choose Crew it yourself to work it by hand.",
        keeper.subject,
        keeper.verb("keeps", "keep")
    ))
}

/// **THE REFUSAL FOR AN ORDER ON A BAND WITH NO LEADER.**
pub fn leaderless_refusal(kind: &str, band_label: &str) -> String {
    format!("{band_label} has no leader yet - crew {kind} by hand.")
}

/// **THE FEED LINE FOR A CHIEF'S ARRIVAL**: what he takes over and keeps. `taken` is the kind and
/// its opening target, for every kind the arrival created an order for.
pub fn takeover_line(keeper: &Keeper, band_name: &str, taken: &[(String, u32)]) -> String {
    // Food and fodder read in turns, a material as an amount; the turns come first.
    let mut ordered: Vec<&(String, u32)> = taken.iter().collect();
    ordered.sort_by_key(|(kind, _)| !is_row_kind(kind));
    let parts: Vec<String> = ordered
        .iter()
        .map(|(kind, target)| {
            if is_row_kind(kind) {
                format!("{target} turns of {kind}")
            } else {
                format!("{target} {kind}")
            }
        })
        .collect();
    let (last, rest) = parts
        .split_last()
        .map_or((String::new(), &[][..]), |(last, rest)| {
            (last.clone(), rest)
        });
    let keeps = if rest.is_empty() {
        last
    } else {
        format!("{} and {last}", rest.join(", "))
    };
    let keep = keeper.verb("keeps", "keep");
    if keeper.plural {
        format!(
            "{} take over the band's work: they {keep} {keeps} on hand.",
            keeper.subject
        )
    } else {
        format!(
            "{} is chief of {band_name} \u{2014} he takes over the band's work: he {keep} {keeps} on hand.",
            keeper.subject
        )
    }
}

/// **WHY A `band_order ... set` IS REFUSED**, or `None` when it stands: a kind that takes no order
/// and a target of zero (there is no "none" - the owner says who works the kind).
pub fn set_refusal(ordered: bool, kind: &str, target: u32) -> Option<String> {
    if !ordered {
        return Some(format!(
            "{kind} takes no order - it is crewed by hand with assign_labor."
        ));
    }
    (target == 0).then(|| {
        format!(
            "A {kind} order needs a target above zero - choose Crew it yourself to work it by hand."
        )
    })
}

/// **SET THE TARGET AND PRIORITY OF A KIND'S ORDER.** A kind with no order yet starts as the
/// chief's, and adopts the band's existing rows of it as his arrival would; an existing order keeps
/// its owner.
pub fn set_order(
    allocation: &mut LaborAllocation,
    kind: &str,
    target: u32,
    priority: SourcePriority,
) {
    if !allocation.orders.contains_key(kind) {
        allocation.adopt_pending.insert(kind.to_string());
    }
    allocation
        .orders
        .entry(kind.to_string())
        .and_modify(|order| {
            order.target = target;
            order.priority = priority;
        })
        .or_insert(BandOrder {
            target,
            priority,
            owner: OrderOwner::Chief,
        });
}

/// **CREW IT YOURSELF**: the order's owner becomes the player and the chief's rows of `kind` stay
/// where they stand and become the player's. Each row's Max is the crew it was staffed with (at
/// least one, so a never-renewing dig keeps the count the hand-crew rule needs); its priority is
/// kept. No row is removed, so the cargo rule is not involved. A no-op where the player already
/// owns it or no order exists.
pub fn release_order(allocation: &mut LaborAllocation, kind: &str) {
    let Some(order) = allocation.orders.get_mut(kind) else {
        return;
    };
    if order.owner == OrderOwner::Player {
        return;
    }
    order.owner = OrderOwner::Player;
    let keys: Vec<String> = allocation
        .order_rows
        .iter()
        .filter(|(_, listed)| listed.as_str() == kind)
        .map(|(key, _)| key.clone())
        .collect();
    for key in keys {
        release_row(allocation, &key);
    }
}

/// **CREW THIS ROW YOURSELF** (one row of any order, the kind staying the chief's): the row leaves
/// [`LaborAllocation::order_rows`], its Max is the crew it was staffed with (at least one), and its
/// floor and selection stay. A no-op for a row the chief does not list.
pub fn release_row(allocation: &mut LaborAllocation, key: &str) {
    allocation.handed_rows.remove(key);
    if allocation.order_rows.remove(key).is_none() {
        return;
    }
    for row in allocation.assignments.iter_mut() {
        if source_key(&row.target).is_some_and(|held| held == key) {
            row.max_workers = Some(row.workers.max(MIN_RELEASED_CREW));
        }
    }
}

/// **HAND THIS ROW BACK TO THE CHIEF**: list the row under the `kind` order; the next managing pass
/// clears its Max and sets its floor and selection. A no-op where the band holds no such row.
pub fn claim_row(allocation: &mut LaborAllocation, key: &str, kind: &str) {
    let held = allocation
        .assignments
        .iter()
        .any(|row| source_key(&row.target).is_some_and(|held| held == key));
    if held {
        allocation
            .order_rows
            .insert(key.to_string(), kind.to_string());
        allocation.handed_rows.insert(key.to_string());
    }
}

/// The fewest hands a released row's Max can name: a never-renewing dig is staffed by its count,
/// and a count of zero is no crew.
const MIN_RELEASED_CREW: u32 = 1;

/// **HAND IT TO THE CHIEF**: the order's owner becomes the chief at its current target (or
/// `starting_target` where it never had one) and the next managing pass takes over every row of the
/// kind exactly as it does on his arrival.
pub fn claim_order(allocation: &mut LaborAllocation, kind: &str, starting_target: u32) {
    allocation
        .orders
        .entry(kind.to_string())
        .and_modify(|order| order.owner = OrderOwner::Chief)
        .or_insert(BandOrder {
            target: starting_target,
            priority: SourcePriority::default(),
            owner: OrderOwner::Chief,
        });
    allocation.adopt_pending.insert(kind.to_string());
}

/// **THE FLOOR AN `extract` ROW CARRIES WHEN NOBODY NAMED ONE** - nothing is left standing on a finite
/// body (the player's floor protects regrowth, and rock has none), the shared default on a deposit
/// that renews.
fn dig_floor(ground_rate: f32) -> f32 {
    if ground_rate > NEVER_RENEWS {
        DEFAULT_ESCAPEMENT_FLOOR
    } else {
        STRIP_IT_BARE
    }
}

/// **THE DISCOVERED TILES THAT HOLD `material`** - the fog gate `deposit_states` publishes by.
pub fn discovered_deposit_tiles<'a>(
    config: &ExtractionConfig,
    material: &str,
    faction: crate::orders::FactionId,
    visibility: Option<&crate::visibility::VisibilityLedger>,
    fog_enabled: bool,
    tiles: impl Iterator<Item = &'a crate::components::Tile>,
) -> Vec<UVec2> {
    tiles
        .filter(|tile| tile_deposit_capacity(config, material, tile) > NO_DEPOSIT)
        .filter(|tile| {
            !fog_enabled
                || visibility.is_some_and(|ledger| {
                    ledger.is_discovered(faction, tile.position.x, tile.position.y)
                })
        })
        .map(|tile| tile.position)
        .collect()
}

/// **WHETHER THE CHIEF IS ALREADY WORKING A SITE** - read off his listed row there and the staffing
/// the last deal stamped on it, so no new saved field. Declared worst to best: the derived order is
/// the ranking's order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Held {
    /// No listed row of his stands on the site.
    Not,
    /// His listed row stands there with nobody on it (a store at its target, where nobody cuts, keeps
    /// the place).
    Standing,
    /// His listed row had hands or a party out last turn.
    Crewed,
}

/// The chief's hold on the site of `key`: [`Held::Crewed`] when his listed row there had hands (its
/// keepers included) or a party last turn, [`Held::Standing`] when it is listed with nobody on it,
/// [`Held::Not`] otherwise.
pub(crate) fn site_held(allocation: &LaborAllocation, key: &str, material: &str) -> Held {
    allocation
        .assignments
        .iter()
        .filter(|row| source_key(&row.target).as_deref() == Some(key))
        .filter(|row| allocation.row_order(&row.target) == Some(material))
        .map(|row| {
            if row.staffing.total() > 0 || row.party.is_some() {
                Held::Crewed
            } else {
                Held::Standing
            }
        })
        .max()
        .unwrap_or(Held::Not)
}

/// **A SITE'S STANDING IN THE RANKING** - most NET per hand (what one hand brings home after the
/// walk), then the site the chief already works ([`Held`]), then the most the tile can give a turn,
/// then tile order. There is no "shortest walk" key: distance is already inside the net figure, and
/// inside the apron it is nothing. `Held` sits ahead of `gives` because a renewing stand's `gives`
/// is its cap, which falls as a turn's cutting draws the stock down: without it the worked stand lost
/// the tie to its untouched neighbours and the chief cut a different hex every turn.
#[derive(Debug, Clone, Copy, PartialEq)]
struct SiteRank {
    tile: UVec2,
    /// Whether the chief already works this site; set by the managing pass, [`Held::Not`] from
    /// [`rank_site`].
    held: Held,
    /// What one hand cuts a turn at the site (the working's yield plus the best live kit's take),
    /// before any walk.
    per_hand: f32,
    /// **What one hand brings HOME a turn**: [`Self::per_hand`] through the work-party caravan
    /// forecast ([`crate::work_party::forecast_caravan`]) over the walk to the site, at the haul
    /// carry of the band's best live kit. Equal to `per_hand` inside the apron.
    net_per_hand: f32,
    /// **The most the tile can give a turn**: [`Self::cap`] where the stand renews, and what is
    /// still reachable in the ground where it never does (stone ranks by stock left).
    gives: f32,
    /// The floor the chief works this site at: Best where it regrows, strip-it-bare where it never does.
    floor: f32,
    /// What the site gives a turn at that floor without drawing it down - unbounded for a deposit
    /// that never regrows.
    sustainable: f32,
    /// The most the chief may ask of the site a turn: [`Self::sustainable`] plus the stock standing
    /// above the site's floor spread over `keep_on_hand_refill_turns`. The chief never draws the site
    /// below its floor, so this is never more than the stock above it. Unbounded for a deposit that
    /// never regrows.
    cap: f32,
}

impl SiteRank {
    /// Whether `self` ranks strictly ahead of `other`.
    fn beats(&self, other: &SiteRank) -> bool {
        if self.net_per_hand != other.net_per_hand {
            return self.net_per_hand > other.net_per_hand;
        }
        if self.held != other.held {
            return self.held > other.held;
        }
        if self.gives != other.gives {
            return self.gives > other.gives;
        }
        (self.tile.y, self.tile.x) < (other.tile.y, other.tile.x)
    }
}

/// What a site that never regrows gives "without drawing it down": there is nothing to draw it
/// down from, so its share is whatever the want is.
const UNBOUNDED_SITE: f32 = f32::INFINITY;
/// No take.
const NO_TAKE: f32 = 0.0;
/// The one hand a site's net per-hand figure is struck for.
const ONE_HAND: u32 = 1;

/// What the ranking reads: the claim sources, the band's gear and where it camps.
pub struct DigSiteInputs<'a> {
    pub sources: &'a ClaimSources<'a>,
    pub band_kit: &'a BandEquipment,
    pub camp: Option<&'a CampSite>,
    /// **The walk from camp to a tile** ([`crate::work_party::resolve_walk`]).
    pub walk_to: &'a dyn Fn(UVec2) -> crate::work_party::Walk,
    /// **The hands the band could field** ([`crate::components::available_workers`]): the head count a
    /// source is probed at, so the shelf's kit covers the share of that crew it would in the deal.
    pub hands: u32,
    /// **The band's pack** - the faction's carry config ([`crate::carry::CarryConfig::for_faction`]), whose
    /// porter lift is what a far party's pack is struck from.
    pub carry: &'a crate::carry::CarryConfig,
    /// **The fence on the chief's sites**: the band's local range in hex steps
    /// ([`crate::supply_network_config::SupplyNetworkConfig::local_range`]). A site the chief picks (a
    /// store's dig site, a food row, a build proposal's site) lies within it of camp; a player's row is
    /// never fenced.
    pub fence_tiles: u32,
}

impl DigSiteInputs<'_> {
    /// Whether `tile` lies inside the chief's fence (a world with no camp has no fence).
    pub fn inside_fence(&self, tile: UVec2) -> bool {
        self.camp
            .is_none_or(|camp| camp.distance_to(tile) <= self.fence_tiles)
    }

    /// Hex steps from camp to `tile` (zero with no camp).
    pub fn distance(&self, tile: UVec2) -> u32 {
        self.camp.map_or(0, |camp| camp.distance_to(tile))
    }
}

/// **WHAT ONE HAND BRINGS HOME A TURN FROM `tile`** - the one ranking helper the chief's dig sites and
/// food sources share. `cargo_per_hand` is what a hand lands (units of the cargo) and `bulk_per_hand`
/// what it cuts (what a pack is measured in); both are the material's units on a deposit, and a
/// source's food units and biomass on the food webs. Inside the apron there is no walk and the answer
/// is `cargo_per_hand`; past it the figure is the work-party caravan forecast
/// ([`crate::work_party::forecast_caravan`]) for one hand posted over [`DigSiteInputs::walk_to`]'s
/// walk, at a pack of `pack_bulk`. `rot` is the cargo's transit rot: a food source passes the classes
/// its packs carry, so a walk that outlasts a class's shelf life lands none of it; a deposit passes
/// [`crate::work_party::NO_TRANSIT_ROT`] (a material keeps).
pub(crate) fn caravan_net_per_hand(
    inputs: &DigSiteInputs<'_>,
    tile: UVec2,
    pack_bulk: f32,
    cargo_per_hand: f32,
    bulk_per_hand: f32,
    rot: Option<&crate::work_party::TransitRot<'_>>,
) -> f32 {
    let (walk_tiles, walk_turns) = match (inputs.walk_to)(tile) {
        crate::work_party::Walk::Apron => return cargo_per_hand,
        // Nobody can get there, so it brings nothing home.
        crate::work_party::Walk::NoWay => return NO_TAKE,
        crate::work_party::Walk::Party { tiles, turns } => (tiles, turns),
    };
    let mut party = crate::work_party::WorkParty::posted(tile, walk_tiles, walk_turns);
    party.restamp(tile, ONE_HAND, walk_tiles, walk_turns);
    crate::work_party::forecast_caravan(
        &party,
        inputs.sources.labor.yield_average_horizon_turns,
        pack_bulk,
        rot,
        |present| {
            Some(crate::work_party::SourceTake {
                cargo: cargo_per_hand * present as f32,
                bulk: bulk_per_hand * present as f32,
            })
        },
    )
    .rate_home
}

/// The rank of digging `material` at `tile`, `None` where nothing is reachable there.
fn rank_site(inputs: &DigSiteInputs<'_>, tile: UVec2, material: &str) -> Option<SiteRank> {
    let sources = inputs.sources;
    if (inputs.walk_to)(tile) == crate::work_party::Walk::NoWay {
        return None;
    }
    let (working, ground) = sources.working(tile, material)?;
    let payoff = deposit_payoff(working.standing(), sources.ladder);
    let capacity = tile_deposit_capacity(sources.extraction, material, &ground);
    let ground_rate = tile_deposit_regrowth(sources.extraction, material, &ground);
    let reachable = deposit_reachable(
        working.stock,
        capacity,
        ground_rate,
        &payoff,
        dig_floor(ground_rate),
    );
    if reachable <= DEPOSIT_EMPTY {
        return None;
    }
    let equipment = sources.equipment;
    let rung = working.rung();
    let rung_key = rung.wire_key();
    // The best live kit's addition to a cut, and the best pack lift any live kit gives a porter
    // (the bare porter's where none is live): a sled drags the cut home on every rung, whichever kit
    // the row ends up carrying.
    let branch_kits = equipment.deposit_kits_for(rung.branch);
    let live_kits: Vec<_> = branch_kits
        .iter()
        .filter(|kit| {
            kit.uses()
                .all(|item| kit.item_live(item, inputs.band_kit, equipment))
        })
        .collect();
    let best_kit = live_kits
        .iter()
        .map(|kit| {
            equipment.deposit_take_per_worker(kit, inputs.band_kit, rung.branch, Some(&rung_key))
        })
        .fold(NO_DEPOSIT_GEAR, f32::max);
    // The pack is the best carrier lift a live kit makes of a worker, else the porter's.
    let pack = live_kits
        .iter()
        .map(|kit| equipment.hunt_per_worker_biomass_capacity(inputs.carry, kit, inputs.band_kit))
        .fold(crate::carry::per_worker_carry(inputs.carry), f32::max);
    let floor = dig_floor(ground_rate);
    let (sustainable, cap) = if ground_rate > NEVER_RENEWS {
        let rate = ground_rate * payoff.regrowth_multiplier;
        let floor_stock =
            crate::extraction::deposit_effective_floor(capacity, ground_rate, &payoff, floor);
        let sustainable = (crate::extraction::deposit_regrowth(
            floor_stock,
            capacity,
            rate,
            sources.extraction.seed_fraction,
        ) - floor_stock)
            .max(NO_TAKE);
        let above_floor = (working.stock - floor_stock).max(NO_TAKE);
        let refill = sources.labor.keep_on_hand_refill_turns as f32;
        (sustainable, sustainable + above_floor / refill)
    } else {
        (UNBOUNDED_SITE, UNBOUNDED_SITE)
    };
    let per_hand = payoff.yield_per_worker_turn + best_kit;
    let net_per_hand = match sources.materials.material(material) {
        Some(def) => caravan_net_per_hand(
            inputs,
            tile,
            crate::work_party::material_pack(pack, def.weight),
            per_hand,
            per_hand,
            crate::work_party::NO_TRANSIT_ROT,
        ),
        None => per_hand,
    };
    let gives = if cap.is_finite() { cap } else { reachable };
    Some(SiteRank {
        tile,
        held: Held::Not,
        per_hand,
        net_per_hand,
        gives,
        floor,
        sustainable,
        cap,
    })
}

/// **THE LEAST STONE (OR TIMBER) A STORE'S SITE MUST HOLD**: the largest `min_deposit_capacity` any rung
/// of the deposit's branch asks of the ground - the quarry's on the extraction branch, the coppice's
/// on forestry. [`NO_DEPOSIT_FLOOR`] where the branch has no such rung, so any deposit of the
/// material is a site.
pub fn store_site_floor(
    ladder: &crate::intensification::LadderConfig,
    extraction: &ExtractionConfig,
    material: &str,
) -> f32 {
    let Some(deposit) = extraction.deposit(material) else {
        return NO_DEPOSIT_FLOOR;
    };
    ladder
        .rungs_of(deposit.branch)
        .iter()
        .filter_map(|rung| rung.site_requirement.as_ref())
        .map(|site| site.min_deposit_capacity)
        .fold(NO_DEPOSIT_FLOOR, f32::max)
}

/// Whether the ground at `tile` can hold the working rung of `material`'s branch ("can a quarry ever
/// go here"); a small loose scatter cannot, and is never a store's site.
fn site_can_hold_the_working(inputs: &DigSiteInputs<'_>, tile: UVec2, material: &str) -> bool {
    let sources = inputs.sources;
    (sources.ground_of)(tile).is_some_and(|ground| {
        tile_deposit_capacity(sources.extraction, material, &ground)
            >= store_site_floor(sources.ladder, sources.extraction, material)
    })
}

/// Whether the working at `tile` holds a rung of its branch (an improvement), which stays with its
/// band rather than going to the nearest one.
pub fn working_is_improved(inputs: &DigSiteInputs<'_>, tile: UVec2, material: &str) -> bool {
    inputs
        .sources
        .working(tile, material)
        .is_some_and(|(working, _)| {
            working.ladder_position() > crate::intensification::RUNG_UNSTARTED
        })
}

/// **IS THE ROW PINNED** - its party is out, a walk carries its cargo home, or a build is declared on
/// its site. A pinned row neither moves nor goes.
fn row_is_pinned(allocation: &LaborAllocation, target: &LaborTarget) -> bool {
    let LaborTarget::Extract { tile, material, .. } = target else {
        return false;
    };
    let party_out = allocation
        .assignments
        .iter()
        .any(|row| row.target.same_source(target) && row.party.is_some());
    let cargo_walking = allocation
        .homeward
        .iter()
        .any(|walk| walk.target.same_source(target));
    let build_declared = allocation.builds.iter().any(|build| {
        matches!(
            &build.source,
            BuildSource::Deposit { tile: at, material: held } if at == tile && held == material
        )
    });
    party_out || cargo_walking || build_declared
}

/// **KEEP A CHIEF'S DIG ROWS WHERE HIS ORDERS SAY** - run before staffing, by the turn and by every
/// command restaff.
///
/// - **arrival**: a band with a leader gets an order (owner Chief, `starting_target`, Normal) for
///   every ordered kind it has none for, and the kinds are queued for the feed line.
/// - **per chief-owned material**: the order's **want** is the band's draw plus the deficit spread
///   over `keep_on_hand_refill_turns` (zero at or above the target). The candidate sites are ranked
///   ([`SiteRank`]: most NET per hand after the walk, then the site already worked, then the most the tile can give a turn, then tile order) and each gets a share, in
///   that order, of up to what it gives a turn at the order's floor without drawing it down, until
///   the want is covered; the best site is always in the set, so a band at target keeps its row. A
///   deposit that never regrows gives without bound, so it ends with one row. A row is created on each
///   set site that lacks one, a row on a set site stays, and a row on any other site is retired. Every
///   row takes the order's priority, loses its Max and is worked at no lower than the site's floor.
///   The shares ([`LaborAllocation::keep_shares`]) are what staffing reads, and the total the sites
///   give is [`LaborAllocation::keep_sustainable`].
/// - a kind the player owns, and a leaderless band, are not touched.
///
/// A pinned row ([`row_is_pinned`]) is never moved or removed; off the set it is staffed to nobody
/// until the pass that finds it unpinned.
pub fn manage_dig_rows(
    allocation: &mut LaborAllocation,
    inputs: &DigSiteInputs<'_>,
    has_leader: bool,
    candidate_tiles: &dyn Fn(&str) -> Vec<UVec2>,
    on_hand: &dyn Fn(&str) -> f32,
    rivals: &crate::source_holders::OtherBands,
) {
    allocation.last_keep_site.clear();
    allocation.keep_shares.clear();
    allocation.keep_sustainable.clear();
    allocation.keep_unlisted_heads.clear();
    allocation.keep_build_sites.clear();
    allocation.keep_reach.clear();
    if !has_leader {
        return;
    }
    let band_orders = &inputs.sources.labor.band_orders;
    for kind in &band_orders.ordered_kinds {
        if allocation.orders.contains_key(kind) {
            continue;
        }
        let Some(target) = band_orders.starting_target_for(kind) else {
            continue;
        };
        allocation.orders.insert(
            kind.clone(),
            BandOrder {
                target,
                priority: SourcePriority::default(),
                owner: OrderOwner::Chief,
            },
        );
        allocation.unannounced_takeover.push(kind.clone());
        allocation.adopt_pending.insert(kind.clone());
    }
    let chief_materials: Vec<(String, BandOrder)> = allocation
        .orders
        .iter()
        .filter(|(kind, order)| {
            order.owner == OrderOwner::Chief && inputs.sources.extraction.deposit(kind).is_some()
        })
        .map(|(kind, order)| (kind.clone(), *order))
        .collect();
    for (material, order) in chief_materials {
        // Adoption: a chief's arrival or a whole-kind claim lists every existing dig row of the
        // material under the order.
        if allocation.adopt_pending.remove(&material) {
            let keys: Vec<String> = allocation
                .assignments
                .iter()
                .filter(|row| {
                    matches!(&row.target, LaborTarget::Extract { material: held, .. } if *held == material)
                })
                .filter_map(|row| source_key(&row.target))
                .collect();
            for key in keys {
                allocation.order_rows.insert(key, material.clone());
            }
        }
        // A listed key whose row is gone is dropped from the roster.
        let stale: Vec<String> = allocation
            .order_rows
            .iter()
            .filter(|(key, listed)| {
                listed.as_str() == material
                    && !allocation
                        .assignments
                        .iter()
                        .any(|row| source_key(&row.target).as_deref() == Some(key.as_str()))
            })
            .map(|(key, _)| key.clone())
            .collect();
        for key in stale {
            allocation.order_rows.remove(&key);
        }
        allocation
            .handed_rows
            .retain(|key| allocation.order_rows.contains_key(key));
        let is_listed = |allocation: &LaborAllocation, target: &LaborTarget| {
            allocation.row_order(target) == Some(material.as_str())
        };
        // The player's stands of this material: a site the player crews is not a candidate.
        let player_sites: Vec<UVec2> = allocation
            .assignments
            .iter()
            .filter_map(|row| match &row.target {
                LaborTarget::Extract {
                    tile,
                    material: held,
                    ..
                } if *held == material && !is_listed(allocation, &row.target) => Some(*tile),
                _ => None,
            })
            .collect();
        let mut ranked: Vec<SiteRank> = candidate_tiles(&material)
            .into_iter()
            .filter(|tile| !player_sites.contains(tile))
            // **One band of a people per source**: a working another band of the chief's people
            // holds is no candidate, unless his own listed row there wins the duplicate.
            .filter(|tile| {
                let key = dig_key(&material, tile.x, tile.y);
                let mine_listed = allocation.assignments.iter().any(|row| {
                    source_key(&row.target).as_deref() == Some(key.as_str())
                        && is_listed(allocation, &row.target)
                });
                // An unimproved working follows the nearest-band rule like a patch or a herd; one
                // holding a rung keeps the first-holder rule (`improved`).
                !rivals.blocks_candidate(
                    &key,
                    *tile,
                    mine_listed,
                    working_is_improved(inputs, *tile, &material),
                )
            })
            // **The chief's fence and what a store's site must be able to hold**: inside the band's
            // local range, on ground that can take the branch's working rung (a quarry, a felling).
            .filter(|tile| inputs.inside_fence(*tile))
            .filter(|tile| site_can_hold_the_working(inputs, *tile, &material))
            .filter_map(|tile| rank_site(inputs, tile, &material))
            .map(|site| SiteRank {
                held: site_held(
                    allocation,
                    &dig_key(&material, site.tile.x, site.tile.y),
                    &material,
                ),
                ..site
            })
            .collect();
        // **Closest site first**: the nearest eligible site is filled to the store's ask before a
        // second; among equally distant sites the net-per-hand ranking decides, then the site the
        // chief already works (he stays with it until it cannot give the whole want, then the next
        // is added), then what the tile gives.
        ranked.sort_by(|a, b| {
            let (near_a, near_b) = (inputs.distance(a.tile), inputs.distance(b.tile));
            if near_a != near_b {
                near_a.cmp(&near_b)
            } else if a.beats(b) {
                std::cmp::Ordering::Less
            } else if b.beats(a) {
                std::cmp::Ordering::Greater
            } else {
                std::cmp::Ordering::Equal
            }
        });
        if let Some(best) = ranked.first() {
            allocation
                .last_keep_site
                .insert(material.clone(), best.tile);
        }
        // What the player's stands of the material brought in LAST TURN (`last_yields`, the one-turn
        // lag `material_draw` accepts), subtracted from the want before the chief's sites are dealt.
        let incoming: f32 = allocation
            .assignments
            .iter()
            .enumerate()
            .filter(|(_, row)| {
                matches!(&row.target, LaborTarget::Extract { material: held, .. } if *held == material)
                    && !is_listed(allocation, &row.target)
            })
            .filter_map(|(index, _)| allocation.last_yields.get(index))
            .flat_map(|yields| yields.materials.iter())
            .filter(|payoff| payoff.material == material)
            .map(|payoff| payoff.amount)
            .sum();
        // The want: last turn's draw (the steady take - every draw on the store, builds included) plus,
        // while the store stands below its target, the deficit times `store_refill_aggressiveness`.
        // At or above the target the baseline alone.
        let draw = allocation.material_draw(&material);
        let deficit = order.target as f32 - on_hand(&material);
        let gross_want =
            draw + deficit.max(NO_TAKE) * inputs.sources.labor.store_refill_aggressiveness;
        let want = (gross_want - incoming).max(NO_TAKE);
        let mut want_left = want;
        let mut draw_left = draw.min(want);
        let mut set: Vec<SiteRank> = Vec::new();
        for site in &ranked {
            if !set.is_empty() && want_left <= NO_TAKE {
                break;
            }
            let take = site.cap.min(want_left);
            let hold = take.min(draw_left);
            allocation.keep_shares.push((
                material.clone(),
                crate::components::KeepShare {
                    tile: site.tile,
                    herd: String::new(),
                    hold,
                    take,
                },
            ));
            want_left -= take;
            draw_left -= hold;
            set.push(*site);
        }
        let unbounded = ranked.iter().any(|site| !site.sustainable.is_finite());
        allocation.keep_reach.insert(
            material.clone(),
            crate::components::KeepReach {
                gives: (!ranked.iter().any(|site| !site.cap.is_finite()))
                    .then(|| ranked.iter().map(|site| site.cap).sum()),
                want,
            },
        );
        let sustainable = if unbounded {
            gross_want.max(draw)
        } else {
            ranked.iter().map(|site| site.sustainable).sum::<f32>() + incoming
        };
        allocation
            .keep_sustainable
            .insert(material.clone(), sustainable);

        // The chief's rows on a site of the set stay; a listed row anywhere else is retired unless it
        // is pinned. A row the player crews is never touched.
        let listed_rows: Vec<(UVec2, LaborTarget)> = allocation
            .assignments
            .iter()
            .filter(|row| is_listed(allocation, &row.target))
            .filter_map(|row| match &row.target {
                LaborTarget::Extract { tile, .. } => Some((*tile, row.target.clone())),
                _ => None,
            })
            .collect();
        let mut held_sites: Vec<UVec2> = Vec::new();
        for (tile, target) in listed_rows {
            // A duplicate this chief loses to another band of his people goes whatever the row is
            // (a row handed to him one at a time included); the cargo rule still holds.
            let lost = source_key(&target).is_some_and(|key| {
                rivals.outranks_my_listed_row(
                    &key,
                    tile,
                    working_is_improved(inputs, tile, &material),
                )
            });
            if !lost && set.iter().any(|site| site.tile == tile) && !held_sites.contains(&tile) {
                held_sites.push(tile);
            } else if !row_is_pinned(allocation, &target)
                && (lost
                    || !source_key(&target)
                        .is_some_and(|key| allocation.handed_rows.contains(&key)))
            {
                if let Some(key) = source_key(&target) {
                    allocation.order_rows.remove(&key);
                }
                allocation.drop_source_row(&target);
            }
        }
        for site in &set {
            if held_sites.contains(&site.tile) {
                continue;
            }
            if let Some((working, _)) = inputs.sources.working(site.tile, &material) {
                let kit = working_default_kit(inputs.sources.equipment, &working);
                let target = LaborTarget::Extract {
                    tile: site.tile,
                    material: material.clone(),
                    floor: site.floor,
                };
                let key = source_key(&target);
                allocation.set_staffed_row(target, None, Some(kit));
                if let Some(key) = key {
                    allocation.order_rows.insert(key, material.clone());
                }
            }
        }
        let mine: Vec<String> = allocation
            .order_rows
            .iter()
            .filter(|(_, listed)| listed.as_str() == material)
            .map(|(key, _)| key.clone())
            .collect();
        for row in allocation.assignments.iter_mut() {
            let Some(key) = source_key(&row.target) else {
                continue;
            };
            if !mine.contains(&key) {
                continue;
            }
            if let LaborTarget::Extract { tile, floor, .. } = &mut row.target {
                // **The chief never overdraws**: no row of his is worked below the site's floor.
                if let Some(site) = set.iter().find(|site| site.tile == *tile) {
                    *floor = floor.max(site.floor);
                }
            }
            row.priority = order.priority;
            row.max_workers = None;
        }
    }
}
