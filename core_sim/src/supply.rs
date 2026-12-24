//! Supply network — **who is in reach of whom**. Each turn `balance_supply_networks` joins bands
//! **of one people** within `reach_tiles` **hex steps** of each other that hold a live tie in
//! [`crate::connections::ConnectionLedger`] into supply networks (connected components), publishes
//! each band's links, and opens the books. It moves **nothing**: since L1 (#1075) goods move only in
//! [`crate::logistics_pass`], because a player queued a move or a chief band asked and another gave.
//! (It used to equalise every commodity toward a per-capita share for free; that is gone.) Runs in
//! `TurnStage::Logistics`, before the pass.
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
//! # The LINK is faction-blind; what a delivery may cross is policy
//!
//! Two questions, deliberately separated. *Does a logistics link exist between these two bands?* is
//! the arc's edge and asks nothing about faction — see [`tie_is_live`]. *May goods be delivered
//! across it?* is this rider's own policy, and the answer is **only within one
//! people** — see [`pools_freely`] (the name kept from the retired pooling). The connection primitive's discipline ("no faction field on the
//! edge, no faction branch inside `connections.rs`") governs the edge, not what every rider decides
//! to do with one.
//! `docs/plan_settlement_population.md`.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use bevy::math::UVec2;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    components::{BandId, PopulationCohort, ResidentBand, Tile},
    connections::ConnectionLedger,
    grid_utils::hex_distance_wrapped,
    orders::FactionId,
    resources::{SimulationConfig, TileRegistry},
    supply_network_config::SupplyNetworkConfigHandle,
};

/// Per-turn supply-network membership: `entity → network id`, plus each band's own supply links
/// and its component's span. Recomputed every turn by `balance_supply_networks`. `id >= 1` is a
/// stable-per-snapshot id shared by every band in the same multi-band connected component; a band
/// absent from the map (singleton/isolated) reads `0`, no links and a span of `0`.
///
/// **Checkpoint state, carried per band** (`sim_state::BandRecord::supply`, one
/// [`BandSupplyMembership`] each, keyed by `BandId` rather than `Entity`). Nothing *steers* off it —
/// the link pass rebuilds it from scratch next turn — but the capture **publishes** it
/// (`supplyNetworkId`, `poolingLinks` — the wire name kept from the retired pooling — `supplyNetworkSpanTiles`), and a restored world is captured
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

    /// **This band's own supply links this turn** (the method name is kept from the retired pooling), in the other band's id order — every link the
    /// link pass formed with it, not every member of its component (a network is a chain as often as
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
    /// for it. An empty reading inserts nothing, which is exactly how the link pass leaves a band in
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

/// **ONE SUPPLY LINK, seen from one of its two ends** (the name kept from the retired pooling) — a row of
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

/// **What one supply link is worth, read once off the tiles between its camps** — the distance and
/// the rung holding it. One trace per link, shared by the span and the published link list, so the
/// two cannot be read off different paths.
struct LinkReading {
    ends: (usize, usize),
    distance_tiles: u32,
    rung: Option<crate::intensification::RungId>,
}

/// A band in a single-member component is not part of a shared network.
const MIN_NETWORK_MEMBERS: usize = 2;
/// First multi-band network's id (singletons read `0`).
const FIRST_NETWORK_ID: u32 = 1;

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
/// unit, so `reach_tiles: 3` did not mean three hexes. Hex distance widens the link at the diagonals
/// and is a **gameplay change**, deliberately taken so the shipped lever means what it says.
///
/// **Either direction, not both.** A connection is directed — *who found whom* — and whether a
/// rider requires mutuality is the rider's business (`connections.rs`). This rider does not:
/// a link is one undirected thing, and requiring both edges would make the commonest delivery
/// in the game depend on two independent sight sweeps agreeing on the same turn.
///
/// **A parked tie forms no link.** `strength == NO_TIE` is the keystone's *"at zero nothing
/// flows"*: the edge still exists — we know such a people exist — and it carries nothing.
fn tie_is_live(ledger: &ConnectionLedger, a: BandId, b: BandId) -> bool {
    ledger.tie_is_live(a, b)
}

/// **The link policy — a delivery over a link is a same-faction affordance.** (The name is kept
/// from the retired free per-capita pooling, which was the same affordance.)
///
/// The link is faction-blind ([`tie_is_live`]): any two connected neighbours have one. What rides
/// over it is this rider's decision, and a free delivery only makes sense within one people — a
/// parent band feeding the splinter it just calved has one interest at both ends. Between two
/// peoples the same move is not trade at all; it is your larder draining into a stranger's because
/// they camped nearby. Consent and price are a *priced exchange*'s to model (#546) and a shipment's
/// to carry (#517), so the link pass must not pre-empt that design with an accidental default that
/// would activate silently the day a second faction lands.
///
/// **It gates the UNION, not a delivery over an already-built component**, and that is the
/// non-obvious part. Partitioning each component by faction afterwards would let bands A and C of
/// one people — each within reach of a foreign band B, and neither within reach of the other — land
/// in one component and link *through* B, relaying goods across a stranger's camp. Gating the union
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

/// ⛔ **THE ONE SUPPLY LINK TEST** - are these two bands linked? Both ends one people
/// ([`pools_freely`]), the distance inside the pair's free reach or the reach the road between
/// them holds open ([`link_holds`]), and a live tie ([`tie_is_live`]).
///
/// **Two readers, one test**: [`balance_supply_networks`] unions the pairs it passes into supply
/// networks, and a city's ward set (`crate::city`) is the connected set of its
/// bands this passes pairwise - so what a ward may share and what links can never drift apart.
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

/// ⛔ **CAN THESE TWO CAMPS LINK AT THIS DISTANCE — THE FREE REACH, **OR** WHAT THE ROAD BETWEEN
/// THEM HOLDS OPEN?**
///
/// ```text
/// hex_distance(a, b) <= max(reach_tiles, path_reach_tiles(roads, trace_path(a, b, ..)))
/// ```
///
/// **Purely additive**: a pair inside `reach_tiles` links exactly as it does today, and the other two
/// gates ([`pools_freely`], [`tie_is_live`]) are untouched. This is the first consumer
/// `RungRoutePayoff::holds_link_to_tiles` has ever had — the reach the client was rendering in the
/// future tense — and it is what makes the top rungs a **capability** rather than a discount: without
/// a road two bands six tiles apart cannot link at all.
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
/// **One producer, two readers.** The link test is literally `distance <= this`, so what a road
/// does for a caravan and what it does for two camps linking can never drift apart — and the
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
/// a supply link.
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

/// Iterative path-halving union-find root lookup.
fn find(parent: &mut [usize], mut i: usize) -> usize {
    while parent[i] != i {
        parent[i] = parent[parent[i]];
        i = parent[i];
    }
    i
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

/// The bands [`balance_supply_networks`] links between — named because the tuple carries a
/// [`BandId`] (the endpoint identity the link rule reads) beside the cohort and an inline query is
/// what `clippy::type_complexity` exists to stop, exactly as `VisionCohorts` is named next door.
type SupplyBands<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static mut PopulationCohort,
        Option<&'static BandId>,
    ),
    With<ResidentBand>,
>;

/// **WHAT THE LINK RULE READS** - every input of [`form_links`], by reference, so the turn's system
/// (off its params) and a command's rebuild ([`rebuild_supply_links`], off the world) run one rule.
pub struct LinkInputs<'a> {
    pub cfg: &'a crate::supply_network_config::SupplyNetworkConfig,
    pub ladder: &'a crate::intensification::LadderConfig,
    pub ledger: &'a ConnectionLedger,
    pub roads: &'a crate::routes::RoadRegistry,
    pub treaties: &'a crate::treaties::Treaties,
    pub foreign: crate::routes::ForeignRoads,
    pub discovery: Option<&'a crate::resources::DiscoveryProgressLedger>,
    pub tribes: Option<&'a crate::tribe::TribeRegistry>,
    pub width: u32,
    pub height: u32,
    pub wrap: bool,
}

/// **THE LINK RULE, once**: clear `membership` and rebuild every link, network id and span from
/// `nodes`. Touches nothing but `membership` - the miscount reset and the books stay in
/// [`balance_supply_networks`].
fn form_links(
    inputs: &LinkInputs<'_>,
    mut nodes: Vec<Node>,
    membership: &mut SupplyNetworkMembership,
) {
    let LinkInputs {
        cfg,
        ladder,
        ledger,
        roads,
        treaties,
        foreign,
        discovery,
        tribes,
        width,
        height,
        wrap,
    } = *inputs;
    membership.clear();
    if nodes.len() < 2 {
        return;
    }
    // Deterministic node order for the union-find and all downstream iteration.
    nodes.sort_by_key(|node| node.entity.to_bits());

    // Union nodes that are linked ([`tie_is_live`]) *and* of one people ([`pools_freely`])
    // into supply networks. Rather than an O(n²) all-pairs scan, bin nodes into a spatial hash of
    // `cell_size`-tile cells (cell_size = reach, so any two nodes within reach fall in the same or
    // an adjacent cell), then compare each node only against candidates in its neighbouring cells.
    // **The bin key is position alone**: the bins are geometry, and both the tie and the link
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

    let widest_route_reach = crate::routes::max_route_reach_tiles(ladder);
    // The bins must cover the widest free reach any people holds, messengers' included.
    let cell_size = cfg
        .reach_tiles
        .max(cfg.reach_tiles_with_messengers)
        .max(cfg.reach_tiles_in_tribe)
        .max(widest_route_reach)
        .max(1);
    let messengers: BTreeSet<FactionId> = discovery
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
                        roads,
                        &crate::routes::RoadAccess {
                            walker: crate::routes::Walker::new(nodes[i].faction, treaties),
                            foreign,
                        },
                        ledger,
                        &nodes[i].end(),
                        &nodes[j].end(),
                        // Both nodes are one people here (`bands_link` short-circuits otherwise).
                        {
                            let free = cfg.pooling_reach(messengers.contains(&nodes[i].faction));
                            if tribes.is_some_and(|registry| {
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
                        // **THE LINKS THEMSELVES, kept for the per-link reading below.** A road's
                        // payoff is derived from *the tiles a journey crosses*, so a link's rung
                        // is read off its own run rather than off whatever roads its members
                        // happen to be camped on.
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

    // **Each link read ONCE off the tiles between its camps** — the rung and distance each end
    // publishes. One trace per link.
    let links: Vec<LinkReading> = links
        .into_iter()
        .map(|(i, j)| {
            let path =
                crate::routes::trace_path(nodes[i].pos, nodes[j].pos, width, height, wrap, roads);
            LinkReading {
                ends: (i, j),
                distance_tiles: hex_distance_wrapped(nodes[i].pos, nodes[j].pos, width, wrap),
                rung: crate::routes::path_lesson_rung(roads, &path),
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
}

/// **THE LINKS, REBUILT NOW** - a band split off this turn stands on its parent's hex under a
/// full tie, and the turn's own pass would not link them until End Turn. Runs the one link rule
/// ([`form_links`]) off the world and writes only the membership; a world without the link
/// inputs (a hand-rolled one) is left as it is.
pub fn rebuild_supply_links(world: &mut World) {
    let (Some(config), Some(ladder), Some(tile_registry), Some(sim_config)) = (
        world.get_resource::<SupplyNetworkConfigHandle>(),
        world.get_resource::<crate::intensification::LadderConfigHandle>(),
        world.get_resource::<TileRegistry>(),
        world.get_resource::<SimulationConfig>(),
    ) else {
        return;
    };
    let cfg = config.get();
    let ladder = ladder.get();
    let (width, height) = (tile_registry.width, tile_registry.height);
    let wrap = sim_config.map_topology.wrap_horizontal;
    let mut nodes: Vec<Node> = Vec::new();
    let mut query =
        world.query_filtered::<(Entity, &PopulationCohort, Option<&BandId>), With<ResidentBand>>();
    for (entity, cohort, band) in query.iter(world) {
        let (Some(tile), Some(&band)) = (world.get::<Tile>(cohort.current_tile), band) else {
            continue;
        };
        nodes.push(Node {
            entity,
            band,
            faction: cohort.faction,
            pos: tile.position,
        });
    }
    world.resource_scope(|world, mut membership: Mut<SupplyNetworkMembership>| {
        let (Some(ledger), Some(roads)) = (
            world.get_resource::<ConnectionLedger>(),
            world.get_resource::<crate::routes::RoadRegistry>(),
        ) else {
            return;
        };
        let foreign = crate::routes::foreign_roads(
            world.get_resource::<crate::diplomacy_config::DiplomacyConfigHandle>(),
            &ladder,
        );
        form_links(
            &LinkInputs {
                cfg: &cfg,
                ladder: &ladder,
                ledger,
                roads,
                treaties: world
                    .get_resource::<crate::treaties::Treaties>()
                    .unwrap_or(&crate::treaties::NO_TREATIES),
                foreign,
                discovery: world.get_resource::<crate::resources::DiscoveryProgressLedger>(),
                tribes: world.get_resource::<crate::tribe::TribeRegistry>(),
                width,
                height,
                wrap,
            },
            nodes,
            &mut membership,
        );
    });
}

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
    // and on the world's very first turn the ledger is empty, so nothing links on turn 1. Both are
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
    // **Whose feet are on the road**: a link is read as the linking people reads it, so a foreign
    // keeper's built road holds a share of its reach open unless a road-rights treaty joins the two.
    rights: crate::routes::RoadRights,
    // `With<ResidentBand>`: an expedition manages its own larder — its drop-off is the explicit
    // fold-back on arrival, not a passive supply-network leak — so it is excluded here.
    // The cohort is mutable only to reset `last_food_miscounted` each turn; the transfer ledger the
    // per-capita balancing once wrote (L1, #1075) is the logistics pass's now.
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
    for (_, mut cohort, _) in cohorts.iter_mut() {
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
    // Pass 1: snapshot each band's position, population weight, and opening stores.
    let mut nodes: Vec<Node> = Vec::new();
    for (entity, cohort, band) in cohorts.iter() {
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
        });
    }
    form_links(
        &LinkInputs {
            cfg: &cfg,
            ladder: &ladder,
            ledger: &ledger,
            roads: &roads,
            treaties: rights.treaties(),
            foreign,
            discovery: discovery.as_deref(),
            tribes: tribes.as_deref(),
            width,
            height,
            wrap,
        },
        nodes,
        &mut membership,
    );
    // **The books open here with no routes counted**; the logistics pass (`logistics_pass`) counts
    // the links its deliveries crossed once it has planned them, and re-strikes the reading.
    open_books(
        books,
        &cfg.management,
        granaries,
        &BTreeMap::new(),
        discovery.as_deref(),
        &ladder.knowledge,
    );
}
