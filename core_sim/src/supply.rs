//! Supply network — throughput-limited goods sharing between **connected** bands standing near
//! each other.
//!
//! Every band is a small logistics node holding a local goods store (`PopulationCohort.stores`).
//! Each turn `balance_supply_networks` joins bands **of one people** that are within `reach_tiles`
//! **hex steps** of each other **and** hold a live tie in [`crate::connections::ConnectionLedger`]
//! into **supply
//! networks** (connected components) and moves each commodity toward a **per-capita balance** across
//! the network — capped at `throughput_per_turn` per node and losing `friction` in transit. So a
//! gatherer band automatically feeds a scouting band it's near, while a band that is detached, one
//! nobody has met, or one belonging to another people lives off its own larder. Runs in
//! `TurnStage::Logistics` (before `TurnStage::Population` consumes), so balanced larders are eaten
//! the same turn.
//!
//! # A logistics link is a rider on a CONNECTION
//!
//! The edge used to be derived implicitly from proximity alone, which made this the second
//! independent implementation of *"goods move between two bands"* beside a trade shipment's tie
//! gate. It is now the same object: proximity produces a connection, and over a short distance a
//! logistics link is cheap enough to **hold itself for free** — which is what `reach_tiles` means
//! now (`docs/plan_contact_and_logistics.md` §Q4). Beyond it a link needs a route to hold it open,
//! and that state belongs to the route ladder, not here: there is deliberately no `LogisticsLink`
//! component or resource.
//!
//! # The LINK is faction-blind; what the balancer POOLS OVER is policy
//!
//! Two questions, deliberately separated. *Does a logistics link exist between these two bands?* is
//! the arc's edge and asks nothing about faction — see [`tie_is_live`]. *Do they equalize their
//! larders for free across it?* is this rider's own policy, and the answer is **only within one
//! people** — see [`pools_freely`]. The connection primitive's discipline ("no faction field on the
//! edge, no faction branch inside `connections.rs`") governs the edge, not what every rider decides
//! to do with one.
//! `docs/plan_settlement_population.md`.

use std::cmp::min;
use std::collections::{BTreeMap, BTreeSet, HashMap};

use bevy::math::UVec2;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    components::{
        BandId, FoodMix, LaborAllocation, MaterialBatch, PopulationCohort, ResidentBand, Tile,
        TransferCause, TransferCrossing, TransferDirection, FODDER, FOOD,
    },
    connections::ConnectionLedger,
    grid_utils::hex_distance_wrapped,
    materials_config::BandKey,
    orders::FactionId,
    resources::{SimulationConfig, TileRegistry},
    scalar::{scalar_from_f32, scalar_one, scalar_zero, Scalar},
    supply_network_config::SupplyNetworkConfigHandle,
};

/// Per-turn supply-network membership: `entity → network id`, plus each band's own pooling links
/// and its component's span. Recomputed every turn by `balance_supply_networks`. `id >= 1` is a
/// stable-per-snapshot id shared by every band in the same multi-band connected component; a band
/// absent from the map (singleton/isolated) reads `0`, no links and a span of `0`.
///
/// **Checkpoint state, carried per band** (`sim_state::BandRecord::supply`, one
/// [`BandSupplyMembership`] each, keyed by `BandId` rather than `Entity`). Nothing *steers* off it —
/// the balancer rebuilds it from scratch next turn — but the capture **publishes** it
/// (`supplyNetworkId`, `poolingLinks`, `supplyNetworkSpanTiles`), and a restored world is captured
/// before any turn runs: a save load publishes its first frame straight off the restore, and a
/// rollback re-captures too. Left out, that frame drew every band as network 0 with no links and the
/// exchange network vanished from the map until the next turn. A restored frame must publish the
/// links the frame it restored did. **A resource and not a local** for the same reason: a recapture
/// between turns re-reads the turn's links rather than blanking them.
#[derive(Resource, Default)]
pub struct SupplyNetworkMembership {
    networks: HashMap<Entity, u32>,
    links: HashMap<Entity, Vec<PoolingLink>>,
    span_tiles: HashMap<Entity, u32>,
}

impl SupplyNetworkMembership {
    /// The network id for a band this turn: `0` when it is not in a multi-band network.
    pub fn network_of(&self, entity: Entity) -> u32 {
        self.networks.get(&entity).copied().unwrap_or(0)
    }

    /// **Every multi-band network's members**, by network id then entity order - what a reader
    /// that needs a network as a whole (the steady pooling term) walks.
    pub fn network_members(&self) -> BTreeMap<u32, Vec<Entity>> {
        let mut members: BTreeMap<u32, Vec<Entity>> = BTreeMap::new();
        for (&entity, &network) in &self.networks {
            members.entry(network).or_default().push(entity);
        }
        for list in members.values_mut() {
            list.sort_by_key(|entity| entity.to_bits());
        }
        members
    }

    /// **This band's own pooling links this turn**, in the other band's id order — every link the
    /// balancer formed with it, not every member of its component (a network is a chain as often as
    /// a star). Empty for a band in no network.
    pub fn pooling_links_of(&self, entity: Entity) -> &[PoolingLink] {
        self.links
            .get(&entity)
            .map(Vec::as_slice)
            .unwrap_or_default()
    }

    /// **The span this band's network formed at** — the longest hex distance among the links of its
    /// component, `0` for a band in no network. It is the distance the links *actually* reached,
    /// free reach and road-held reach alike, and deliberately not the `reach_tiles` lever.
    pub fn span_tiles_of(&self, entity: Entity) -> u32 {
        self.span_tiles.get(&entity).copied().unwrap_or(0)
    }

    /// **One band's whole membership, as the checkpoint carries it** — the three readings above in
    /// one record, so a band in no network captures as [`BandSupplyMembership::default`].
    pub(crate) fn membership_of(&self, entity: Entity) -> BandSupplyMembership {
        BandSupplyMembership {
            network_id: self.network_of(entity),
            links: self.pooling_links_of(entity).to_vec(),
            span_tiles: self.span_tiles_of(entity),
        }
    }

    /// **Put one band's checkpointed membership back**, under the entity the restore just spawned
    /// for it. An empty reading inserts nothing, which is exactly how the balancer leaves a band in
    /// no network — so a restored resource holds the same entries the captured one did.
    pub fn restore_band(&mut self, entity: Entity, membership: &BandSupplyMembership) {
        if membership.network_id != 0 {
            self.networks.insert(entity, membership.network_id);
        }
        if !membership.links.is_empty() {
            self.links.insert(entity, membership.links.clone());
        }
        if membership.span_tiles != 0 {
            self.span_tiles.insert(entity, membership.span_tiles);
        }
    }

    fn clear(&mut self) {
        self.networks.clear();
        self.links.clear();
        self.span_tiles.clear();
    }
}

/// **One band's supply-network membership, as a checkpoint carries it** — the per-band slice of
/// [`SupplyNetworkMembership`], with no `Entity` in it (every link names its far end by `BandId`).
/// The default is a band in no network: id `0`, no links, a span of `0`.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BandSupplyMembership {
    /// [`SupplyNetworkMembership::network_of`].
    pub network_id: u32,
    /// [`SupplyNetworkMembership::pooling_links_of`].
    pub links: Vec<PoolingLink>,
    /// [`SupplyNetworkMembership::span_tiles_of`].
    pub span_tiles: u32,
}

/// **ONE POOLING LINK, seen from one of its two ends** — a row of
/// [`SupplyNetworkMembership::pooling_links_of`], on the wire as `PopulationCohortState.poolingLinks`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PoolingLink {
    /// The band at the other end.
    pub band: BandId,
    /// Hex distance between the two camps this turn.
    pub distance_tiles: u32,
    /// **The rung holding the run** — the weakest tile of the path between the camps
    /// ([`crate::routes::path_lesson_rung`]), `None` where any tile on it has no kept road, which is
    /// every link held by the free reach over open ground.
    pub rung: Option<crate::intensification::RungId>,
}

/// **What one pooling link is worth, read once off the tiles between its camps** — the distance, the
/// rung holding it, and the friction its roads buy. One trace per link, shared by the friction
/// reading and the published link list, so the two cannot be read off different paths.
struct LinkReading {
    ends: (usize, usize),
    distance_tiles: u32,
    rung: Option<crate::intensification::RungId>,
    friction_multiplier: f32,
}

/// A band in a single-member component is not part of a shared network.
const MIN_NETWORK_MEMBERS: usize = 2;
/// First multi-band network's id (singletons read `0`).
const FIRST_NETWORK_ID: u32 = 1;

/// **What a material batch is balanced AS** — one material at one per-axis band.
///
/// This is the whole of "materials never pool as a scalar": the balancer is run once per *rating*,
/// not once per material, so a mammoth hide (`toughness excellent`) and a hare pelt
/// (`toughness poor`) are two different commodities to it and can never be averaged into each
/// other. Inside one rating the exact readings **are** blended, and that is the store's own merge
/// rule — the same thing that happens when two of the band's own hunts land in the same band.
type MaterialKey = (String, BandKey);

/// One band participating in the supply network this turn (a snapshot taken before any transfers,
/// so all flows resolve against the turn's opening stores).
struct Node {
    entity: Entity,
    /// **The endpoint's identity.** A cohort with no [`BandId`] has nothing to tie, so it is never
    /// collected as a node at all and simply never joins a network.
    band: BandId,
    /// **Whose people this band is** — read by [`pools_freely`], never by the link rule.
    faction: FactionId,
    pos: UVec2,
    /// Per-capita balancing weight = population.
    weight: Scalar,
    /// Opening goods store (commodity → quantity), sorted for determinism. Food is one `FOOD` row
    /// carrying the larder's total — the balancer moves a quantity; [`Self::food`] says what it is.
    stores: Vec<(String, Scalar)>,
    /// **Opening larder by keeping class** (#706) — what a send is made of: a sender gives the
    /// proportional mix of what it holds, and a receiver gets the proportional mix of what its
    /// network's senders gave.
    food: FoodMix,
    /// Opening **material** batches, keyed by rating. Sorted for determinism, exactly as `stores` is.
    materials: BTreeMap<MaterialKey, MaterialBatch>,
}

impl Node {
    /// The link test's view of this node.
    fn end(&self) -> LinkEnd {
        LinkEnd {
            band: self.band,
            faction: self.faction,
            pos: self.pos,
        }
    }

    fn store_of(&self, commodity: &str) -> Scalar {
        self.stores
            .iter()
            .find(|(k, _)| k == commodity)
            .map(|(_, v)| *v)
            .unwrap_or_else(scalar_zero)
    }

    fn material_amount(&self, key: &MaterialKey) -> Scalar {
        self.materials
            .get(key)
            .map(|batch| batch.amount)
            .unwrap_or_else(scalar_zero)
    }
}

/// **The link rule.** An undirected logistics link exists between two resident bands iff they are
/// within `reach_tiles` **hex steps** of each other ([`crate::grid_utils::hex_distance_wrapped`])
/// *and* the ledger holds a live tie (`strength > NO_TIE`) in at least one direction.
///
/// **Reach is measured in hex distance, like every other radius in the sim** — `band_work_range`,
/// the hunt leash, a predator's prey-sensing disk. It was squared Euclidean on offset coordinates
/// until the route branch, which is *stricter than it reads* at the diagonals: two camps 3 hex
/// steps apart at
/// `(53,15)`/`(56,14)` measure `3² + 1² = 10` against a threshold of `9` and were excluded by one
/// unit, so `reach_tiles: 3` did not mean three hexes. Hex distance widens pooling at the diagonals
/// and is a **gameplay change**, deliberately taken so the shipped lever means what it says.
///
/// **Either direction, not both.** A connection is directed — *who found whom* — and whether a
/// rider requires mutuality is the rider's business (`connections.rs`). This rider does not:
/// pooling is one undirected mechanism, and requiring both edges would make the commonest traffic
/// in the game depend on two independent sight sweeps agreeing on the same turn.
///
/// **A parked tie does not pool.** `strength == NO_TIE` is the keystone's *"at zero nothing
/// flows"*: the edge still exists — we know such a people exist — and it carries nothing.
fn tie_is_live(ledger: &ConnectionLedger, a: BandId, b: BandId) -> bool {
    ledger.tie_is_live(a, b)
}

/// **The pooling policy — free per-capita equalization is a same-faction affordance.**
///
/// The link is faction-blind ([`tie_is_live`]): any two connected neighbours have one. What rides
/// over it is this rider's decision, and free equalization only makes sense within one people — a
/// parent band feeding the splinter it just calved has one interest at both ends. Between two
/// peoples the same move is not trade at all; it is your larder draining into a stranger's because
/// they camped nearby. Consent and price are a *priced exchange*'s to model (#546) and a shipment's
/// to carry (#517), so the balancer must not pre-empt that design with an accidental default that
/// would activate silently the day a second faction lands.
///
/// **It gates the UNION, not the balancing of an already-built component**, and that is the
/// non-obvious part. Partitioning each component by faction afterwards would let bands A and C of
/// one people — each within reach of a foreign band B, and neither within reach of the other — land
/// in one component and pool *through* B, relaying goods across a stranger's camp. Gating the union
/// reproduces exactly the pairing the proximity-only network had, with no relay.
fn pools_freely(a: FactionId, b: FactionId) -> bool {
    a == b
}

/// One end of a link test: a band, its people and the tile it stands on.
#[derive(Debug, Clone, Copy)]
pub struct LinkEnd {
    pub band: BandId,
    pub faction: FactionId,
    pub pos: UVec2,
}

/// ⛔ **THE ONE FOOD-SHARING LINK TEST** - are these two bands linked? Both ends one people
/// ([`pools_freely`]), the distance inside the pair's free reach or the reach the road between
/// them holds open ([`link_holds`]), and a live tie ([`tie_is_live`]).
///
/// **Two readers, one test**: [`balance_supply_networks`] unions the pairs it passes into supply
/// networks (the larder pooling), and a city's ward set (`crate::city`) is the connected set of its
/// bands this passes pairwise - so what a ward may share and what pools can never drift apart.
/// `free_reach` is the pair's free reach before roads (`SupplyNetworkConfig::local_range`).
#[allow(clippy::too_many_arguments)] // The geometry a hex distance needs, plus the two reaches.
pub fn bands_link(
    roads: &crate::routes::RoadRegistry,
    access: &crate::routes::RoadAccess<'_>,
    ledger: &ConnectionLedger,
    a: &LinkEnd,
    b: &LinkEnd,
    free_reach: u32,
    widest_route_reach: u32,
    width: u32,
    height: u32,
    wrap: bool,
) -> bool {
    pools_freely(a.faction, b.faction)
        && link_holds(
            roads,
            access,
            a.pos,
            b.pos,
            free_reach,
            widest_route_reach,
            width,
            height,
            wrap,
        )
        && tie_is_live(ledger, a.band, b.band)
}

/// ⛔ **CAN THESE TWO CAMPS POOL AT THIS DISTANCE — THE FREE REACH, **OR** WHAT THE ROAD BETWEEN
/// THEM HOLDS OPEN?**
///
/// ```text
/// hex_distance(a, b) <= max(reach_tiles, path_reach_tiles(roads, trace_path(a, b, ..)))
/// ```
///
/// **Purely additive**: a pair inside `reach_tiles` pools exactly as it does today, and the other two
/// gates ([`pools_freely`], [`tie_is_live`]) are untouched. This is the first consumer
/// `RungRoutePayoff::holds_link_to_tiles` has ever had — the reach the client was rendering in the
/// future tense — and it is what makes the top rungs a **capability** rather than a discount: without
/// a road two bands six tiles apart cannot pool at all.
///
/// **Reach takes the run's weakest tile** ([`crate::routes::path_reach_tiles`]), so one bare tile in
/// an otherwise paved run holds nothing open — a link goods must get *through* is not
/// most-of-the-way-there.
///
/// **Cost**: the trace only runs once the free test has already failed **and** the pair is within
/// `widest_route_reach`, so a game with no roads — the shipped turn-1 state — traces nothing.
#[allow(clippy::too_many_arguments)] // The geometry a hex distance needs, plus the two reaches.
fn link_holds(
    roads: &crate::routes::RoadRegistry,
    access: &crate::routes::RoadAccess<'_>,
    a: UVec2,
    b: UVec2,
    free_reach: u32,
    widest_route_reach: u32,
    width: u32,
    height: u32,
    wrap: bool,
) -> bool {
    hex_distance_wrapped(a, b, width, wrap)
        <= free_pooling_reach_tiles(
            roads,
            access,
            a,
            b,
            free_reach,
            widest_route_reach,
            width,
            height,
            wrap,
        )
}

/// ⛔ **HOW FAR A LINK BETWEEN THESE TWO POINTS HOLDS ITSELF OPEN FOR FREE** — `reach_tiles`, or
/// what the road between them widens it to, whichever is greater. The number [`link_holds`] tests a
/// distance against, published because it has a **second reader**: how far a road widens it is how
/// much of a work party's walk the road takes away (`crate::work_party::resolve_walk`), which is
/// what makes a worn trail promote a far posting into a near one.
///
/// **One producer, two readers.** The pooling test is literally `distance <= this`, so what a road
/// does for a caravan and what it does for two camps pooling can never drift apart — and the
/// weakest-tile rule ([`crate::routes::path_reach_tiles`]) applies identically to both.
///
/// **Cost**: the trace only runs once the free test has failed **and** the pair is within
/// `widest_route_reach`, so a game with no roads traces nothing.
#[allow(clippy::too_many_arguments)] // The geometry a hex distance needs, plus the two reaches.
pub fn free_pooling_reach_tiles(
    roads: &crate::routes::RoadRegistry,
    access: &crate::routes::RoadAccess<'_>,
    a: UVec2,
    b: UVec2,
    free_reach: u32,
    widest_route_reach: u32,
    width: u32,
    height: u32,
    wrap: bool,
) -> u32 {
    let distance = hex_distance_wrapped(a, b, width, wrap);
    if distance <= free_reach || distance > widest_route_reach {
        return free_reach;
    }
    let path = crate::routes::trace_path(a, b, width, height, wrap, roads);
    free_reach.max(crate::routes::path_reach_tiles(roads, &path, access))
}

/// ⛔ **HOW FAR PEOPLE WALK — THE ONE ROAD-AWARE "WITHIN REACH" TEST** for a band's people on foot.
///
/// Two points are within walking reach when `hex_distance − road_bonus <= base_reach`
/// (`wellbeing_config.json` → `migration.base_reach`), where the road bonus is the one every other
/// distance-shortener reads: [`free_pooling_reach_tiles`] `− reach_tiles`, the work party's walk
/// seam. So a road between two points does for people on foot what it does for a caravan and for
/// pooling.
///
/// **Two readers, one notion of distance**: `advance_population_migration` asks it whether a
/// destination band is near enough to move camp to, and `simulate_population`'s culture morale term
/// asks it whether a band stands near enough to its ancestors' place (`belief.md` → "The culture
/// morale term"). A paved road therefore lengthens how far a band can stand from its dead exactly as
/// it lengthens how far its people will move.
///
/// **Cost**: no road can shorten a walk by more than `widest_route_reach − reach_tiles`, so a pair
/// past `base_reach` plus that bonus is out of reach without tracing a path, and a pair inside plain
/// `base_reach` is in reach without one. A game with no roads traces nothing.
#[derive(Debug, Clone, Copy)]
pub struct WalkReach {
    /// `migration.base_reach` — hex steps people walk with no road.
    pub base_reach: f32,
    /// `supply_network_config.reach_tiles` — the free reach the road bonus is measured above.
    pub free_reach: u32,
    /// [`crate::routes::max_route_reach_tiles`] — the widest reach any road rung holds open.
    pub widest_route_reach: u32,
    pub width: u32,
    pub height: u32,
    pub wrap: bool,
    /// What a foreigner's walk over a built road is worth (`diplomacy_config.json` → `roads`), so a
    /// walk reads a road as **its people** would ([`crate::routes::road_reach_for`]).
    pub foreign: crate::routes::ForeignRoads,
}

impl WalkReach {
    /// **The one construction** every reader uses: `base_reach` (`migration.base_reach`) over the
    /// supply network's free reach and the widest reach any road rung holds open, on this grid.
    pub fn for_people(
        base_reach: f32,
        supply: &crate::supply_network_config::SupplyNetworkConfig,
        ladder: &crate::intensification::LadderConfig,
        foreign: crate::routes::ForeignRoads,
        width: u32,
        height: u32,
        wrap: bool,
    ) -> Self {
        Self {
            base_reach,
            free_reach: supply.reach_tiles,
            widest_route_reach: crate::routes::max_route_reach_tiles(ladder),
            width,
            height,
            wrap,
            foreign,
        }
    }

    /// **The ancestors' reach region for one band of `faction`**: every tile it could stand on and
    /// still count as near `anchor`, under the treaties in force — [`Self::region_around`] with the
    /// band's own people as the walker. The one place the snapshot's `belief_reach` and control's
    /// reach term both ask it, so the published outline and the control it feeds cannot drift.
    pub fn belief_region(
        &self,
        roads: &crate::routes::RoadRegistry,
        faction: FactionId,
        treaties: &crate::treaties::Treaties,
        anchor: UVec2,
    ) -> Vec<UVec2> {
        self.region_around(roads, crate::routes::Walker::new(faction, treaties), anchor)
    }

    /// No road can shorten a walk by more than this many hex steps.
    fn max_road_bonus(&self) -> u32 {
        self.widest_route_reach.saturating_sub(self.free_reach)
    }

    /// The farthest hex distance [`Self::within`] can ever accept — `base_reach` plus the widest
    /// road bonus, the same bound its early-out refuses past.
    pub fn max_reach_tiles(&self) -> u32 {
        (self.base_reach + self.max_road_bonus() as f32).floor() as u32
    }

    /// Whether `b` is within walking reach of `a` over the roads in `roads`, **as `walker`'s people
    /// read those roads** (a foreigner's walk over a built road is worth a share of it unless a
    /// road-rights treaty joins the two peoples).
    pub fn within(
        &self,
        roads: &crate::routes::RoadRegistry,
        walker: crate::routes::Walker<'_>,
        a: UVec2,
        b: UVec2,
    ) -> bool {
        let distance = hex_distance_wrapped(a, b, self.width, self.wrap);
        if distance as f32 <= self.base_reach {
            return true;
        }
        // Past plain reach: only a road can bring it in, and only within the widest bonus.
        if distance > self.max_reach_tiles() {
            return false;
        }
        let access = crate::routes::RoadAccess {
            walker,
            foreign: self.foreign,
        };
        let road_bonus = free_pooling_reach_tiles(
            roads,
            &access,
            a,
            b,
            self.free_reach,
            self.widest_route_reach,
            self.width,
            self.height,
            self.wrap,
        )
        .saturating_sub(self.free_reach);
        distance.saturating_sub(road_bonus) as f32 <= self.base_reach
    }

    /// **Every tile a band could stand on and still be within reach of `target`**, row-major —
    /// exactly the tiles `t` for which `self.within(roads, t, target)` holds, with the standing tile
    /// FIRST as every reader calls it. Bounded: the candidates are the hex disk of
    /// [`Self::max_reach_tiles`] around `target`, the same bound `within` refuses past.
    pub fn region_around(
        &self,
        roads: &crate::routes::RoadRegistry,
        walker: crate::routes::Walker<'_>,
        target: UVec2,
    ) -> Vec<UVec2> {
        let mut region: Vec<UVec2> = crate::grid_utils::hex_range_tiles(
            target,
            self.max_reach_tiles(),
            self.width,
            self.height,
            self.wrap,
        )
        .into_iter()
        .filter(|&standing| self.within(roads, walker, standing, target))
        .collect();
        region.sort_by_key(|tile| (tile.y, tile.x));
        region
    }
}

/// ⛔ **WHAT A COMPONENT'S POOLING LOSES IN TRANSIT, as a multiple of the base friction — DERIVED
/// FROM THE TILES, never stored** (`docs/plan_standing_upkeep.md` §4.13b).
///
/// For each pooling link in this component, walk the tiles between its two camps
/// ([`crate::routes::trace_path`]) and **average** what the roads on them are worth
/// ([`crate::routes::path_friction_multiplier`]): you genuinely lose less over the roaded stretch of
/// a haul, so **a partly-built road pays partly**. That is the per-tile model's own answer, and it is
/// what the retired *"best road binding the network"* rule could not express — reading a path of
/// tiles, *best* would call a thirty-tile dirt road with one paved tile a paved road.
///
/// ⛔ **THE COMPONENT TAKES ITS BEST LINK, AND THAT IS FORCED RATHER THAN GENEROUS.**
/// [`balance_commodity`] pools a whole component against **one** friction scalar and has no path
/// model, so any per-component reading is an approximation of the same thing. Under a *worst*-link
/// reading, a component that gained a new unroaded neighbour would see its friction **rise** — a
/// band punished for having walked somewhere, and *"a rung can only widen the set of links and lower
/// a loss, never the reverse"* broken outright. Each link's own reading is monotone-improving in the
/// roads beneath it, and a minimum of monotone-improving readings is monotone-improving too.
///
/// A component with no link of its own — which a singleton cannot have — pools at exactly today's
/// friction, so there is no early-game regression, by construction.
fn component_friction(links: &[LinkReading], members: &[usize]) -> f32 {
    links
        .iter()
        .filter(|link| members.contains(&link.ends.0) && members.contains(&link.ends.1))
        .map(|link| link.friction_multiplier)
        .fold(crate::intensification::FRICTION_UNCHANGED, f32::min)
}

/// Iterative path-halving union-find root lookup.
fn find(parent: &mut [usize], mut i: usize) -> usize {
    while parent[i] != i {
        parent[i] = parent[parent[i]];
        i = parent[i];
    }
    i
}

/// Pure per-commodity balancer for one supply network (no ECS). Given each member's population
/// `weights` and current `stores` of a single commodity, return the net change to apply to each
/// member (index-aligned): surplus nodes above their per-capita fair share ship (capped at
/// `throughput`), `friction` is lost in transit, and the remaining pool is split among deficit
/// nodes in proportion to how much each is short. Net change over the network is
/// `-friction × amount shipped`.
///
/// ⛔ **THE DEAD-BAND IS A FRACTION OF THE NODE'S OWN `fair` SHARE, RESOLVED HERE, PER COMMODITY
/// AND PER MEMBER** — which is the whole of why this signature takes `min_transfer_fraction` and not
/// a quantity. One balancer serves food (held in the hundreds) and a single `(material, rating)`
/// pile (held in fractions of a unit), and an absolute floor cannot be the noise threshold for both:
/// at `0.5` it was the noise threshold for food and a **wall** for every material, dropping a
/// computed move silently every turn.
///
/// The denominator is `fair`, not `total`, because `total` makes the threshold grow with member
/// count while the `send` / `want` it is compared against does not: twelve camps holding what two
/// camps hold per head would have to clear a bar six times higher for the same shortfall. Against
/// `fair` the rule is member-count free by construction — twelve equal camps and two equal camps at
/// the same per-capita stock resolve the *same* dead-band. See
/// [`crate::supply_network_config::SupplyNetworkConfig::min_transfer_fraction`].
fn balance_commodity(
    weights: &[Scalar],
    stores: &[Scalar],
    throughput: Scalar,
    friction: Scalar,
    min_transfer_fraction: Scalar,
) -> Vec<Scalar> {
    let n = weights.len();
    let mut deltas = vec![scalar_zero(); n];
    let total_weight = weights.iter().copied().fold(scalar_zero(), |a, b| a + b);
    if total_weight <= scalar_zero() {
        return deltas;
    }
    let total = stores.iter().copied().fold(scalar_zero(), |a, b| a + b);
    let mut sends = vec![scalar_zero(); n];
    let mut wants = vec![scalar_zero(); n];
    for i in 0..n {
        let fair = total * (weights[i] / total_weight);
        // The dead-band is a fraction of *this node's* fair share — the same quantity `send` and
        // `want` are measured against — so adding members never raises the bar one node's move has
        // to clear. An empty network reads as a zero threshold, which is the right reading for it.
        let min_transfer = fair * min_transfer_fraction;
        if stores[i] > fair {
            let send = min(stores[i] - fair, throughput);
            if send >= min_transfer {
                sends[i] = send;
            }
        } else {
            let want = min(fair - stores[i], throughput);
            if want >= min_transfer {
                wants[i] = want;
            }
        }
    }
    let total_sends = sends.iter().copied().fold(scalar_zero(), |a, b| a + b);
    let total_wants = wants.iter().copied().fold(scalar_zero(), |a, b| a + b);
    if total_sends <= scalar_zero() || total_wants <= scalar_zero() {
        return deltas;
    }
    let pool = total_sends * (scalar_one() - friction);
    // Receivers can absorb at most `total_wants` in aggregate (each capped at its own want),
    // so only `deliverable` actually arrives; senders must ship `deliverable / (1 - friction)`
    // to deliver it — never more, or the surplus is destroyed beyond friction.
    let deliverable = min(pool, total_wants);
    let one_minus_friction = scalar_one() - friction;
    let shipped = if one_minus_friction > scalar_zero() {
        min(deliverable / one_minus_friction, total_sends)
    } else {
        scalar_zero()
    };
    let ship_ratio = shipped / total_sends; // total_sends > 0 here (guarded above); ≤ 1
    for i in 0..n {
        if sends[i] > scalar_zero() {
            deltas[i] = -(sends[i] * ship_ratio);
        } else if wants[i] > scalar_zero() {
            deltas[i] = min(deliverable * (wants[i] / total_wants), wants[i]);
        }
    }
    deltas
}

/// **Open this turn's books** (#712): a reading for every people with a granary or a shipping route,
/// at the room its knowledge of writing gives it.
fn open_books(
    books: &mut crate::writing::FactionBooks,
    management: &crate::supply_network_config::ManagementConfig,
    on_books: BTreeMap<FactionId, BTreeSet<crate::writing::StoreKey>>,
    routes: &BTreeMap<FactionId, u32>,
    discovery: Option<&crate::resources::DiscoveryProgressLedger>,
    knowledge: &crate::intensification::LadderKnowledge,
) {
    let peoples: BTreeSet<FactionId> = on_books.keys().chain(routes.keys()).copied().collect();
    let readings = peoples
        .into_iter()
        .map(|faction| {
            let knows = discovery
                .is_some_and(|ledger| crate::writing::knows_writing(ledger, faction, knowledge));
            let granaries = on_books
                .get(&faction)
                .map_or(0, |stores| stores.len() as u32);
            let routes = routes.get(&faction).copied().unwrap_or(0);
            (
                faction,
                crate::writing::BooksReading::of(management, granaries, routes, knows),
            )
        })
        .collect();
    books.begin_turn(readings, on_books);
}

/// The bands [`balance_supply_networks`] pools between — named because the tuple grew a fourth
/// member ([`BandId`], the endpoint identity the link rule reads) and an inline four-tuple query is
/// what `clippy::type_complexity` exists to stop, exactly as `VisionCohorts` is named next door.
type SupplyBands<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static mut PopulationCohort,
        Option<&'static BandId>,
        Option<&'static mut LaborAllocation>,
    ),
    With<ResidentBand>,
>;

// Every parameter is a distinct world resource or query this pass genuinely reads — the ECS's own
// signature, not a call site anyone types. It crossed the threshold when the route branch added the
// road ledger and the traffic log; the repo's convention for that is this allow, as on
// `terrain::def` and `handle_send_trade_expedition`.
#[allow(clippy::too_many_arguments)]
pub fn balance_supply_networks(
    config: Res<SupplyNetworkConfigHandle>,
    sim_config: Res<SimulationConfig>,
    tile_registry: Res<TileRegistry>,
    tiles: Query<&Tile>,
    // **The edge, read one stage early.** `advance_connections` runs later the same turn, in
    // `TurnStage::Visibility`, so this pass sees the ledger as of the *previous* turn's contacts —
    // and on the world's very first turn the ledger is empty, so nothing pools on turn 1. Both are
    // accepted and neither is worth reordering a stage for: bands open with
    // `startup.food_reserve_days` of their own food, and two bands standing within `reach_tiles`
    // see each other every turn, which pins their tie at `FULL_TIE` from turn 2 onward. The
    // alternative — supply seeding the ledger itself — would make a second producer of contact
    // that no sight sweep agrees with.
    ledger: Res<ConnectionLedger>,
    // **The roads, read one stage early — the same lag, for the same reason.** `advance_roads` runs
    // later in this stage, so the payoff below is read at each road tile's standing as of the
    // *previous* turn, exactly as the connection ledger above is. Both are accepted rather than
    // reordered: a supply pass that raised a road itself would be a second producer of a position.
    roads: Res<crate::routes::RoadRegistry>,
    // **The ladder, for the ROUTE PAYOFF's own numbers** — the widest reach any rung holds open
    // (`routes::max_route_reach_tiles`, which the binning below sizes its cells by) and the rate a
    // recorded link banks. Both are read through their seams rather than off a rung record.
    ladder: Res<crate::intensification::LadderConfigHandle>,
    mut route_traffic: ResMut<crate::routes::RouteTrafficLog>,
    // **Whose feet are on the road**: a link is read as the pooling people reads it, so a foreign
    // keeper's built road holds a share of its reach open unless a road-rights treaty joins the two.
    rights: crate::routes::RoadRights,
    // `With<ResidentBand>`: an expedition manages its own larder — its drop-off is the explicit
    // fold-back on arrival, not a passive supply-network leak — so it is excluded here.
    // **The food ledger's transfer terms ride here**, because this system is one of their writers:
    // a balancing move crosses two larders through neither income nor consumption
    // ([`LaborAllocation::last_food_transfers`]), and hay does the same into the fodder account
    // beside it. `Option`, matching how the sibling ledger terms are read at capture — a band without
    // an allocation reports zero for every one of them.
    mut cohorts: SupplyBands,
    mut membership: ResMut<SupplyNetworkMembership>,
    // **Which peoples know messengers** (`docs/plan_far_kin.md` §3): a pair of such a people links
    // out to `reach_tiles_with_messengers` instead of `reach_tiles`. This link test is the ONLY
    // reader - `WalkReach`, the work party's local range and the road bonus keep `reach_tiles`.
    // `None` (a hand-rolled world with no ledger) reads as nobody knows it.
    discovery: Option<Res<crate::resources::DiscoveryProgressLedger>>,
    // **Which bands share a tribe**: a same-tribe pair links out to
    // `max(its free reach, reach_tiles_in_tribe)`. This link test is the ONLY reader.
    tribes: Option<Res<crate::tribe::TribeRegistry>>,
    // **The books** (#712): the granaries a people keeps (read off the tile improvements) and the
    // routes that shipped goods (counted below) are what a people's management has to carry.
    improvements: Option<Res<crate::tile_improvement::TileImprovementRegistry>>,
    demographics: Option<Res<crate::demographics_config::DemographicsConfigHandle>>,
    mut books_res: Option<ResMut<crate::writing::FactionBooks>>,
) {
    // Recomputed from scratch every turn; a 0/1-band map (early return below) leaves it empty.
    membership.clear();
    let cfg = config.get();
    let ladder = ladder.get();
    // The miscount is rewritten each turn; the deposit pass adds the granary share to it later.
    for (_, mut cohort, _, _) in cohorts.iter_mut() {
        cohort.last_food_miscounted = 0.0;
    }
    // A hand-rolled world with no books resource reads into a throwaway ledger.
    let mut scratch_books = crate::writing::FactionBooks::default();
    let books = match books_res.as_deref_mut() {
        Some(books) => books,
        None => &mut scratch_books,
    };
    // A hand-rolled world with no demographics config keeps no granaries on the books.
    let granaries = improvements
        .as_deref()
        .zip(demographics.as_deref())
        .map(|(registry, demographics)| {
            crate::fixed_store::granaries_on_the_books(
                registry,
                &demographics.get().keeping,
                &ladder,
                cfg.management.books_from_rung,
            )
        })
        .unwrap_or_default();
    let foreign = rights.foreign(&ladder);
    let width = tile_registry.width;
    let height = tile_registry.height;
    let wrap = sim_config.map_topology.wrap_horizontal;
    let throughput = scalar_from_f32(cfg.throughput_per_turn);
    let friction = scalar_from_f32(cfg.friction).clamp(scalar_zero(), scalar_one());
    let min_transfer_fraction = scalar_from_f32(cfg.min_transfer_fraction);

    // Pass 1: snapshot each band's position, population weight, and opening stores.
    let mut nodes: Vec<Node> = Vec::new();
    for (entity, cohort, band, _) in cohorts.iter() {
        let Ok(tile) = tiles.get(cohort.current_tile) else {
            continue;
        };
        // No id, no identity to tie — and therefore no edge this band could ever be an endpoint of.
        let Some(&band) = band else {
            continue;
        };
        nodes.push(Node {
            entity,
            band,
            faction: cohort.faction,
            pos: tile.position,
            weight: cohort.total(),
            stores: cohort
                .stores
                .iter()
                .map(|(k, v)| (k.to_string(), v))
                .collect(),
            food: cohort.stores.food().clone(),
            materials: cohort
                .stores
                .materials()
                .flat_map(|(material, batches)| {
                    batches.iter().map(move |(band, batch)| {
                        ((material.to_string(), band.clone()), batch.clone())
                    })
                })
                .collect(),
        });
    }
    if nodes.len() < 2 {
        // No network forms, but a granary is still on the books.
        open_books(
            books,
            &cfg.management,
            granaries.clone(),
            &BTreeMap::new(),
            discovery.as_deref(),
            &ladder.knowledge,
        );
        return;
    }
    // Deterministic node order for the union-find and all downstream iteration.
    nodes.sort_by_key(|node| node.entity.to_bits());

    // Union nodes that are linked ([`tie_is_live`]) *and* pool with each other ([`pools_freely`])
    // into supply networks. Rather than an O(n²) all-pairs scan, bin nodes into a spatial hash of
    // `cell_size`-tile cells (cell_size = reach, so any two nodes within reach fall in the same or
    // an adjacent cell), then compare each node only against candidates in its neighbouring cells.
    // **The bin key is position alone**: the bins are geometry, and both the tie and the pooling
    // policy are pair predicates, so a foreign neighbour only ever widens the candidate net — which
    // is negligible at band counts.
    //
    // ⛔ **THE NEIGHBOURHOOD MUST BE A SUPERSET OF WHAT THE DISTANCE TEST ACCEPTS**, or pairs are
    // dropped silently. It is, and for the same reason `hex_range_tiles` may scan a bounding box:
    // every hex step changes the offset column and row by at most 1 (`HEX_NEIGHBOR_OFFSETS`), so a
    // node `reach` hex steps away is within `reach` columns and `reach` rows — the *same* offset
    // box the retired squared-Euclidean test implied (`dx² + dy² <= reach²` also gives
    // `|dx|, |dy| <= reach`). A delta of at most `cell_size` moves a floor-division cell index by at
    // most one, so ±1 cells cover it, and the ±2 in x below still covers the runt seam cell.
    // Changing the metric therefore did not change the required neighbourhood at all.
    //
    // ⛔ **AND THAT IS WHY THE CELL IS SIZED BY THE ROUTE PAYOFF TOO.** The distance test below
    // accepts a pair out to `max(reach_tiles, path_reach_tiles(..))`, so a road holding a link open
    // at 16 tiles against a cell size of 3 would drop long routed pairs **silently** — it fails as
    // *some long roads just don't work*, with nothing erroring anywhere.
    // `routes::max_route_reach_tiles` is the seam that answers it, so retuning a rung's reach moves
    // the neighbourhood with it and no call site moves.
    let count = nodes.len();
    let mut parent: Vec<usize> = (0..count).collect();

    let widest_route_reach = crate::routes::max_route_reach_tiles(&ladder);
    // The bins must cover the widest free reach any people holds, messengers' included.
    let cell_size = cfg
        .reach_tiles
        .max(cfg.reach_tiles_with_messengers)
        .max(cfg.reach_tiles_in_tribe)
        .max(widest_route_reach)
        .max(1);
    let messengers: BTreeSet<FactionId> = discovery
        .as_deref()
        .map(|ledger| {
            nodes
                .iter()
                .map(|node| node.faction)
                .filter(|faction| {
                    crate::messengers::knows_messengers(ledger, *faction, &ladder.knowledge)
                })
                .collect()
        })
        .unwrap_or_default();
    let num_cells_x = width.div_ceil(cell_size).max(1) as i32;
    let cell_of =
        |pos: UVec2| -> (i32, i32) { ((pos.x / cell_size) as i32, (pos.y / cell_size) as i32) };
    let mut bins: HashMap<(i32, i32), Vec<usize>> = HashMap::new();
    for (idx, node) in nodes.iter().enumerate() {
        let (cx, cy) = cell_of(node.pos);
        bins.entry((cx, cy)).or_default().push(idx);
    }
    // With horizontal wrap, a runt seam cell (when width isn't a multiple of cell_size) can leave
    // two within-reach nodes two cells apart across the seam, so search ±2 in x (folded into range)
    // when wrapping, ±1 otherwise. y never wraps.
    let x_offsets: &[i32] = if wrap {
        &[-2, -1, 0, 1, 2]
    } else {
        &[-1, 0, 1]
    };
    let mut links: Vec<(usize, usize)> = Vec::new();
    for i in 0..count {
        let (cx, cy) = cell_of(nodes[i].pos);
        let mut seen_cells: BTreeSet<(i32, i32)> = BTreeSet::new();
        for &dcy in &[-1, 0, 1] {
            for &dcx in x_offsets {
                let ncx = if wrap {
                    (cx + dcx).rem_euclid(num_cells_x)
                } else {
                    cx + dcx
                };
                let ncy = cy + dcy;
                if !seen_cells.insert((ncx, ncy)) {
                    continue; // wrap folding can repeat a cell on tiny maps
                }
                let Some(candidates) = bins.get(&(ncx, ncy)) else {
                    continue;
                };
                for &j in candidates {
                    if j <= i {
                        continue; // each unordered pair once; also skips self
                    }
                    if bands_link(
                        &roads,
                        &rights.access(nodes[i].faction, foreign),
                        &ledger,
                        &nodes[i].end(),
                        &nodes[j].end(),
                        // Both nodes are one people here (`bands_link` short-circuits otherwise).
                        {
                            let free = cfg.pooling_reach(messengers.contains(&nodes[i].faction));
                            if tribes.as_deref().is_some_and(|registry| {
                                registry.share_a_tribe(nodes[i].band, nodes[j].band)
                            }) {
                                cfg.tribe_pooling_reach(free)
                            } else {
                                free
                            }
                        },
                        widest_route_reach,
                        width,
                        height,
                        wrap,
                    ) {
                        // **THE COMMONEST TRAFFIC IN THE GAME, recorded where it is known.** Two
                        // camps pooling a larder are people walking between them, turn after turn —
                        // #532's *"it must not be the one case that produces no trail because nobody
                        // typed a command"*. The road is worn by `routes::advance_roads` later in
                        // this stage rather than here, so this turn's pooling cannot read a road
                        // this turn's pooling created.
                        route_traffic.walked(nodes[i].pos, nodes[j].pos, &ladder);
                        // **THE LINKS THEMSELVES, kept for the friction reading below.** A road's
                        // payoff is derived from *the tiles a journey crosses*, so a component's
                        // friction is read off its own pooling links rather than off whatever roads
                        // its members happen to be camped on.
                        links.push((i, j));
                        let (a, b) = (find(&mut parent, i), find(&mut parent, j));
                        if a != b {
                            parent[a] = b;
                        }
                    }
                }
            }
        }
    }
    let mut components: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for i in 0..count {
        let root = find(&mut parent, i);
        components.entry(root).or_default().push(i);
    }

    // **Each link read ONCE off the tiles between its camps** — the friction its roads buy (read per
    // component below) and the rung and distance each end publishes. One trace per link, which is
    // what the friction reading alone cost before the links were published.
    let links: Vec<LinkReading> = links
        .into_iter()
        .map(|(i, j)| {
            let path =
                crate::routes::trace_path(nodes[i].pos, nodes[j].pos, width, height, wrap, &roads);
            LinkReading {
                ends: (i, j),
                distance_tiles: hex_distance_wrapped(nodes[i].pos, nodes[j].pos, width, wrap),
                rung: crate::routes::path_lesson_rung(&roads, &path),
                friction_multiplier: crate::routes::path_friction_multiplier(&roads, &path),
            }
        })
        .collect();
    // **Every link is published from BOTH ends**, and each band's span is its component's longest
    // link — so a chain A–B–C reports the same span at A as at C, the figure a player reads as
    // "within N tiles" for the network they are in.
    let mut component_span: HashMap<usize, u32> = HashMap::new();
    for link in &links {
        let (i, j) = link.ends;
        for (me, other) in [(i, j), (j, i)] {
            membership
                .links
                .entry(nodes[me].entity)
                .or_default()
                .push(PoolingLink {
                    band: nodes[other].band,
                    distance_tiles: link.distance_tiles,
                    rung: link.rung,
                });
        }
        let root = find(&mut parent, i);
        let span = component_span.entry(root).or_default();
        *span = (*span).max(link.distance_tiles);
    }
    for band_links in membership.links.values_mut() {
        band_links.sort_by_key(|link| link.band);
    }
    for (root, members) in &components {
        let Some(&span) = component_span.get(root) else {
            continue;
        };
        for &m in members {
            membership.span_tiles.insert(nodes[m].entity, span);
        }
    }

    // Assign each multi-band component a stable id (BTreeMap root order → deterministic), then
    // record `entity → id` for its members so the snapshot can group bands by network. Singletons
    // get no entry and read 0.
    let mut next_network_id = FIRST_NETWORK_ID;
    for members in components.values() {
        if members.len() < MIN_NETWORK_MEMBERS {
            continue;
        }
        let network_id = next_network_id;
        next_network_id += 1;
        for &m in members {
            membership.networks.insert(nodes[m].entity, network_id);
        }
    }

    // Compute all transfers against the opening snapshot, then apply them once at the end.
    /// `(band, commodity, signed amount, what a RECEIVED food amount is made of)`.
    type CommodityTransfer = (Entity, String, Scalar, Option<FoodMix>);
    let mut applied: Vec<CommodityTransfer> = Vec::new();
    /// `(band, rating, signed amount, the reading a RECEIVED amount arrives at)`.
    type MaterialTransfer = (Entity, MaterialKey, Scalar, BTreeMap<String, f32>);
    let mut applied_materials: Vec<MaterialTransfer> = Vec::new();
    // The components that shipped goods this turn: a link only counts on the books if something
    // actually moved along its network.
    let mut shipping_roots: BTreeSet<usize> = BTreeSet::new();
    for (root, members) in &components {
        if members.len() < MIN_NETWORK_MEMBERS {
            continue;
        }
        let weights: Vec<Scalar> = members.iter().map(|&m| nodes[m].weight).collect();

        // ⛔ **THE FIRST THING A ROUTE RUNG HAS EVER BOUGHT, and it is DERIVED FROM THE TILES.**
        // See [`component_friction`]: each pooling link averages the roads on the tiles between its
        // two camps, so a **partly** roaded run pays partly.
        let friction = friction * scalar_from_f32(component_friction(&links, members));

        let mut commodities: BTreeSet<&str> = BTreeSet::new();
        for &m in members {
            for (item, _) in &nodes[m].stores {
                commodities.insert(item.as_str());
            }
        }
        for commodity in commodities {
            let stores: Vec<Scalar> = members
                .iter()
                .map(|&m| nodes[m].store_of(commodity))
                .collect();
            let deltas = balance_commodity(
                &weights,
                &stores,
                throughput,
                friction,
                min_transfer_fraction,
            );
            if deltas.iter().any(|delta| *delta < scalar_zero()) {
                shipping_roots.insert(*root);
            }
            // **What this network's food sends are MADE OF** (#706) — each sender gives the
            // proportional mix of its own opening larder, and the pot they make is what every
            // receiver is paid out of, in proportion. Friction is a share of the pot, so it takes
            // every class alike and the composition survives the trip.
            let shipped_food = if commodity == FOOD {
                let mut pot = FoodMix::default();
                for (k, &m) in members.iter().enumerate() {
                    if deltas[k] < scalar_zero() {
                        pot.merge(&nodes[m].food.proportional(-deltas[k]));
                    }
                }
                Some(pot)
            } else {
                None
            };
            for (k, &m) in members.iter().enumerate() {
                if deltas[k] != scalar_zero() {
                    let receipt = shipped_food
                        .as_ref()
                        .filter(|_| deltas[k] > scalar_zero())
                        .map(|pot| pot.split(deltas[k]));
                    applied.push((nodes[m].entity, commodity.to_string(), deltas[k], receipt));
                }
            }
        }

        // **Materials pool per RATING, never as a scalar.** One `balance_commodity` run per
        // `(material, band key)` — see [`MaterialKey`] — so the balancer never sees two different
        // ratings of one material as the same thing. What moves keeps its exact characteristics: a
        // sender's remaining half is untouched (an average does not move when a uniform part of it
        // is removed) and the shipped half arrives carrying the senders' own amount-weighted
        // reading, which the receiver then merges by the store's ordinary rule.
        let mut ratings: BTreeSet<&MaterialKey> = BTreeSet::new();
        for &m in members {
            ratings.extend(nodes[m].materials.keys());
        }
        for rating in ratings {
            let stores: Vec<Scalar> = members
                .iter()
                .map(|&m| nodes[m].material_amount(rating))
                .collect();
            let deltas = balance_commodity(
                &weights,
                &stores,
                throughput,
                friction,
                min_transfer_fraction,
            );
            if deltas.iter().any(|delta| *delta < scalar_zero()) {
                shipping_roots.insert(*root);
            }
            // The reading everything shipped this turn carries — the amount-weighted average of the
            // **senders'**, which is one rating's worth of readings and therefore cannot smear a
            // mammoth hide into a hare pelt. Resolved before any delta is applied, off the same
            // opening snapshot every other flow reads.
            let mut shipped_total = scalar_zero();
            let mut shipped_reading: BTreeMap<String, f32> = BTreeMap::new();
            for (k, &m) in members.iter().enumerate() {
                if deltas[k] >= scalar_zero() {
                    continue;
                }
                let sent = -deltas[k];
                let Some(batch) = nodes[m].materials.get(rating) else {
                    continue;
                };
                shipped_total += sent;
                for (axis, reading) in &batch.characteristics {
                    *shipped_reading.entry(axis.clone()).or_insert(0.0) += reading * sent.to_f32();
                }
            }
            if shipped_total > scalar_zero() {
                for value in shipped_reading.values_mut() {
                    *value /= shipped_total.to_f32();
                }
            }
            for (k, &m) in members.iter().enumerate() {
                if deltas[k] == scalar_zero() {
                    continue;
                }
                applied_materials.push((
                    nodes[m].entity,
                    rating.clone(),
                    deltas[k],
                    shipped_reading.clone(),
                ));
            }
        }
    }

    // **THE ROUTES ON THE BOOKS**: every pooling link whose network shipped goods this turn.
    let mut routes: BTreeMap<FactionId, u32> = BTreeMap::new();
    for link in &links {
        let root = find(&mut parent, link.ends.0);
        if shipping_roots.contains(&root) {
            *routes.entry(nodes[link.ends.0].faction).or_default() += 1;
        }
    }
    open_books(
        books,
        &cfg.management,
        granaries,
        &routes,
        discovery.as_deref(),
        &ladder.knowledge,
    );

    for (entity, commodity, delta, food_receipt) in applied {
        if let Ok((_, mut cohort, _, allocation)) = cohorts.get_mut(entity) {
            if commodity == FOOD {
                // A send leaves in the sender's own proportions — the live larder IS the opening
                // snapshot the pot was priced against, since nothing else moves it in this pass.
                // A receipt lands as its share of the pot.
                match food_receipt {
                    Some(receipt) => cohort.stores.add_food_mix(&receipt),
                    None => {
                        cohort.stores.take_food_mix(-delta);
                        // **A MISCOUNTED SEND**: the sender loses the extra the books got wrong,
                        // charged to the sender; the receivers are paid out of what was shipped.
                        let miscount = books.miscount_fraction(cohort.faction);
                        if miscount > 0.0 {
                            let extra = (-delta) * scalar_from_f32(miscount);
                            let lost = cohort.stores.take_food_mix(extra).total();
                            cohort.last_food_miscounted += lost.to_f32();
                        }
                    }
                }
            } else {
                cohort.stores.add(&commodity, delta);
            }
            // **TWO KEYS ARE COUNTED, AND THEY EACH HAVE THEIR OWN ACCOUNT.** `FOOD` closes the
            // larder identity; `FODDER` closes nothing but is what the hay rows and the fodder
            // runway read (`snapshot::population`), and a pooled store that nothing counted is
            // exactly why a receiving band's runway used to say it was draining while its hay rose.
            // Materials are booked per rating in the loop below, never here: a scalar total of hide
            // and bone is the retired trade axis under a new name.
            if commodity != FOOD && commodity != FODDER {
                continue;
            }
            if let Some(mut allocation) = allocation {
                // **Added, never assigned** — a band can balance against several neighbours in one
                // pass, and the ledger also carries what a command drew earlier in the same snapshot
                // window. `book_crossing` writes the ledger arm and the crossings row together.
                //
                // **The cause is [`TransferCause::Pooled`], so the link is `TransferLink::Local`**
                // — pooling is what bands standing near each other do without anybody carrying
                // anything. This pass is the bulk of that arm; a fission's dowry is the other writer.
                //
                // ⛔ **NO COUNTERPARTY, AND THAT IS AN INVARIANT.** The balancer moves each commodity
                // toward one per-capita share across the whole component: a receiver is paid out of
                // a pot every surplus member put into, so there is no "who gave it" to name.
                allocation.book_crossing(pooled_crossing(&commodity, delta));
            }
        }
    }

    for (entity, (material, band), delta, reading) in applied_materials {
        let Ok((_, mut cohort, _, allocation)) = cohorts.get_mut(entity) else {
            continue;
        };
        // **Booked per RATING, at the reading that moved** — a send at the sender's own batch
        // reading (a partial take leaves it unchanged), an arrival at the senders' blended one. The
        // same no-counterparty invariant as the commodity loop above.
        let crossing = if delta < scalar_zero() {
            let sent_reading = cohort
                .stores
                .material_batches(&material)
                .find(|(key, _)| **key == band)
                .map(|(_, batch)| batch.characteristics.clone())
                .unwrap_or_default();
            // A send comes out of exactly the batch it was priced against — never re-sorted, since
            // the rating is already named.
            let taken = cohort.stores.take_material_batch(&material, &band, -delta);
            TransferCrossing::material(
                &material,
                band,
                sent_reading,
                TransferDirection::Out,
                TransferCause::Pooled,
                taken.to_f32(),
            )
        } else {
            cohort
                .stores
                .deposit_material(&material, band.clone(), delta, &reading);
            TransferCrossing::material(
                &material,
                band,
                reading,
                TransferDirection::In,
                TransferCause::Pooled,
                delta.to_f32(),
            )
        };
        if let Some(mut allocation) = allocation {
            allocation.book_crossing(crossing);
        }
    }
}

/// **A pooling move as a crossing** — the direction off the delta's sign, the magnitude off its
/// absolute value, and deliberately nothing else: see the no-counterparty invariant at the caller.
fn pooled_crossing(commodity: &str, delta: Scalar) -> TransferCrossing {
    let (direction, magnitude) = if delta > scalar_zero() {
        (TransferDirection::In, delta)
    } else {
        (TransferDirection::Out, -delta)
    };
    TransferCrossing::goods(
        commodity,
        direction,
        TransferCause::Pooled,
        magnitude.to_f32(),
    )
}

#[cfg(test)]
mod tests {
    use super::balance_commodity;
    use crate::scalar::{scalar_from_f32, Scalar};
    use crate::supply_network_config::SupplyNetworkConfig;

    fn s(v: f32) -> Scalar {
        scalar_from_f32(v)
    }

    /// **Read off the builtin, never typed again** — the two cases below are claims about the
    /// *shipped* dial, so a retune has to move them rather than leave them quietly describing a
    /// number nothing uses.
    fn shipped_min_transfer_fraction() -> f32 {
        SupplyNetworkConfig::builtin().min_transfer_fraction
    }

    /// Two equal bands, one full and one empty, equalize per-capita when throughput allows.
    #[test]
    fn equal_bands_equalize() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(100.0), s(0.0)],
            s(1000.0),
            s(0.0),
            s(0.0),
        );
        assert!(
            (d[0].to_f32() + 50.0).abs() < 1e-3,
            "surplus ships 50: {}",
            d[0].to_f32()
        );
        assert!(
            (d[1].to_f32() - 50.0).abs() < 1e-3,
            "deficit receives 50: {}",
            d[1].to_f32()
        );
    }

    /// Throughput caps how fast a gap closes — one turn moves only `throughput`, not the whole gap.
    #[test]
    fn throughput_limits_the_rate() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(100.0), s(0.0)],
            s(10.0),
            s(0.0),
            s(0.0),
        );
        assert!((d[0].to_f32() + 10.0).abs() < 1e-3);
        assert!((d[1].to_f32() - 10.0).abs() < 1e-3);
    }

    /// Friction is lost in transit — the network's total shrinks by `friction × shipped`.
    #[test]
    fn friction_is_lost_in_transit() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(100.0), s(0.0)],
            s(1000.0),
            s(0.2),
            s(0.0),
        );
        assert!((d[0].to_f32() + 50.0).abs() < 1e-3, "ships 50");
        assert!(
            (d[1].to_f32() - 40.0).abs() < 1e-3,
            "receives 40 after 20% friction"
        );
        let net = d[0].to_f32() + d[1].to_f32();
        assert!((net + 10.0).abs() < 1e-3, "10 lost to friction: {net}");
    }

    /// Balance is per-capita: a 3×-larger band's fair share is 3× as much food.
    #[test]
    fn balance_is_per_capita() {
        // weights 3 and 1, both holding 40 (total 80) → fair shares 60 and 20.
        let d = balance_commodity(
            &[s(3.0), s(1.0)],
            &[s(40.0), s(40.0)],
            s(1000.0),
            s(0.0),
            s(0.0),
        );
        let after0 = 40.0 + d[0].to_f32();
        let after1 = 40.0 + d[1].to_f32();
        assert!((after0 - 60.0).abs() < 1e-3, "big band → 60: {after0}");
        assert!((after1 - 20.0).abs() < 1e-3, "small band → 20: {after1}");
        // Per-capita holdings are equal.
        assert!(((after0 / 3.0) - (after1 / 1.0)).abs() < 1e-3);
    }

    /// A near-balanced network doesn't churn: a move below the dead-band is dropped. Each band's
    /// fair share of the 100 here is `50`, so `0.1` of it is the same `5.0` threshold this case was
    /// written against when the lever was an absolute quantity.
    #[test]
    fn min_transfer_dead_band() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(51.0), s(49.0)],
            s(1000.0),
            s(0.0),
            s(0.1),
        );
        assert!(d[0].to_f32().abs() < 1e-6, "no churn: {}", d[0].to_f32());
        assert!(d[1].to_f32().abs() < 1e-6);
    }

    /// ⛔ **THE DEAD-BAND AT FOOD'S SCALE STILL DOES ITS ONLY JOB.** The shipped `0.0025` was chosen
    /// to leave food where the retired absolute `0.5` had it, so the anti-churn case has to keep
    /// passing at the stocks two camps actually hold: two camps on 400 between them have a fair
    /// share of `200`, the threshold is exactly `0.5`, and a two-tenths imbalance is still noise.
    #[test]
    fn the_shipped_fraction_still_damps_churn_at_food_scale() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(200.2), s(199.8)],
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction()),
        );
        assert!(d[0].to_f32().abs() < 1e-6, "no churn: {}", d[0].to_f32());
        assert!(d[1].to_f32().abs() < 1e-6);
    }

    /// ⛔ **A SUB-UNIT MATERIAL PILE MOVES, AND UNDER THE RETIRED ABSOLUTE FLOOR IT DID NOT.**
    ///
    /// The regression this change exists for. One `(material, rating)` pile of bone — the scale a
    /// material really lives at, since bone lands in eight distinct rating piles across the shipped
    /// fauna roster — against a neighbour holding none. The balancer computed the move and the
    /// `0.5` floor dropped it, every turn, silently: a band could sit blocked on bone for a hoe
    /// while the camp three hexes away held some.
    ///
    /// **Both halves are asserted from one call site**, because the claim is comparative: the same
    /// stores ship under the shipped fraction and are dropped under a fraction that reproduces the
    /// retired `0.5` on this network. A test that only showed the move would not show what was wrong.
    #[test]
    fn a_sub_unit_material_pile_pools_where_the_absolute_floor_walled_it() {
        let holder = 0.75_f32;
        let shipped = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(holder), s(0.0)],
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction()),
        );
        assert!(
            (shipped[1].to_f32() - holder / 2.0).abs() < 1e-3,
            "the needy band is brought to its per-capita share: {}",
            shipped[1].to_f32()
        );
        assert!(shipped[0].to_f32() < 0.0, "and the holder ships it");

        // The threshold is a fraction of the node's own fair share — `holder / 2.0` for two equal
        // bands — so `0.5 / (holder / 2.0)` is the fraction that reproduces the retired absolute
        // floor on this network. Dividing by `holder` instead would denominate it in what the
        // network holds, which is the reading this test's own subject retired.
        let retired = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(holder), s(0.0)],
            s(50.0),
            s(0.0),
            s(0.5 / (holder / 2.0)),
        );
        assert!(
            retired.iter().all(|d| d.to_f32().abs() < 1e-6),
            "the retired absolute floor moved nothing: {retired:?}"
        );
    }

    /// ⛔ **TWELVE BANDS MEET THE SAME DEAD-BAND TWO BANDS DO.** The threshold gates a **per-node**
    /// move, so denominating it in `Σ stores` made it climb with member count while a node's fair
    /// share stood still: at the shipped fraction twelve camps resolved a `6.0` bar where two camps
    /// on the same stock per head resolved `1.0`, and a band `2.0` short of its share was zeroed out
    /// of both `sends` and `wants` on the larger network — exactly the case the relative form exists
    /// to serve. Against the node's own fair share the bar is `0.5` for both, by construction.
    ///
    /// **Four arms off one stock per head**, because the claim is comparative: the two-band and
    /// twelve-band networks move the same food under the shipped dial, and the twelve-band one is
    /// walled by the fraction that reproduces the retired `Σ stores` denominator on it (`× members`,
    /// since equal weights make `total` exactly `members × fair`) — a bar the two-band network's own
    /// `Σ stores` denominator never raised.
    #[test]
    fn twelve_bands_meet_the_same_dead_band_two_bands_do() {
        const MEMBERS: usize = 12;
        let per_capita = 200.0_f32;
        let imbalance = 2.0_f32;

        let two = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(per_capita + imbalance), s(per_capita - imbalance)],
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction()),
        );

        let weights = vec![s(1.0); MEMBERS];
        let mut stores = vec![s(per_capita); MEMBERS];
        stores[0] = s(per_capita + imbalance);
        stores[1] = s(per_capita - imbalance);
        let twelve = balance_commodity(
            &weights,
            &stores,
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction()),
        );

        assert!(
            (twelve[1].to_f32() - imbalance).abs() < 1e-2,
            "the short band is topped up on a twelve-band network: {}",
            twelve[1].to_f32()
        );
        assert!(
            (twelve[1].to_f32() - two[1].to_f32()).abs() < 1e-2,
            "member count moved the answer: two={} twelve={}",
            two[1].to_f32(),
            twelve[1].to_f32()
        );
        assert!(
            twelve[2..].iter().all(|d| d.to_f32().abs() < 1e-6),
            "the already-balanced members stay put: {twelve:?}"
        );

        // `fraction × members` is the threshold the retired `Σ stores` denominator resolved on this
        // network — the bar that grew with the roster.
        let network_denominated = balance_commodity(
            &weights,
            &stores,
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction() * MEMBERS as f32),
        );
        assert!(
            network_denominated.iter().all(|d| d.to_f32().abs() < 1e-6),
            "the network-denominated threshold walled the move: {network_denominated:?}"
        );
        // And on two bands that same denominator let it through, which is the asymmetry.
        let two_denominated = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(per_capita + imbalance), s(per_capita - imbalance)],
            s(50.0),
            s(0.0),
            s(shipped_min_transfer_fraction() * 2.0),
        );
        assert!(
            two_denominated[1].to_f32() > 0.0,
            "two bands were never walled by it: {}",
            two_denominated[1].to_f32()
        );
    }

    /// Aggregate send capacity can exceed one throughput-capped receiver's demand; the network must
    /// only lose `friction × shipped`, never destroy the un-absorbed surplus. (Regression: senders
    /// used to ship their full surplus even when receivers couldn't take it.)
    #[test]
    fn excess_supply_is_not_destroyed() {
        let friction = 0.05_f32;
        let d = balance_commodity(
            &[s(1.0), s(1.0), s(1.0)],
            &[s(40.0), s(40.0), s(0.0)],
            s(50.0), // throughput caps the single receiver
            s(friction),
            s(0.0),
        );
        let shipped: f32 = d
            .iter()
            .map(|x| x.to_f32())
            .filter(|&v| v < 0.0)
            .map(|v| -v)
            .sum();
        let net: f32 = d.iter().map(|x| x.to_f32()).sum();
        // Only friction is lost — not the un-absorbable surplus.
        assert!(
            (net + friction * shipped).abs() < 1e-2,
            "network should lose only friction×shipped; net={net}, shipped={shipped}"
        );
        // And the receiver actually gained something.
        assert!(
            d[2].to_f32() > 0.0,
            "receiver got nothing: {}",
            d[2].to_f32()
        );
    }

    /// An already-balanced network is a no-op.
    #[test]
    fn balanced_network_is_noop() {
        let d = balance_commodity(
            &[s(1.0), s(1.0)],
            &[s(50.0), s(50.0)],
            s(1000.0),
            s(0.0),
            s(0.0),
        );
        assert!(d.iter().all(|x| x.to_f32().abs() < 1e-6));
    }
}
