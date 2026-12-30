//! **A city grows out of a tribe** (#865, `docs/plan_city_from_tribe.md`).
//!
//! A city is a **layer on top of a tribe** (or of a lone chiefed band), the way a tribe is a layer on
//! its bands: every band keeps its larder, bench, leader and rows. The city adds who its **wards**
//! are, its Mayor (the seat ward's leader, promoted), shared use of its wards' stores
//! (`fixed_store::owned_stores_in_reach`), wards that stay put, and the titles on screen.
//!
//! * **Forming**: `advance_settlements` re-checks the city row over each *linked group* of a tribe's
//!   members and parks the winning group in `SettlementStages::city_candidates`; [`advance_cities`]
//!   founds the city from it.
//! * **Holding**: the city holds while its wards meet the city row; each turn they do not, a counter
//!   rises, and at `leadership_config.city_decay_grace_turns` the layer comes off.
//! * **Joining**: a band of the city's people that is linked and stays put starts a clock; offered
//!   after `city_join_offer_turns`, joined on its own after `city_join_auto_turns` more.
//!
//! Schedule: `.after(advance_settlements).before(advance_tribe_levy)`.

use std::collections::{BTreeMap, BTreeSet};

use bevy::ecs::system::SystemParam;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    belief::BeliefRegistry,
    belief_config::BeliefConfigHandle,
    components::{
        BandId, BandName, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand, Tile,
    },
    connections::ConnectionLedger,
    demographics_config::DemographicsConfigHandle,
    intensification::{LadderConfig, LadderConfigHandle},
    leaders::{LeaderId, LeaderSpecialty},
    leadership::{BandLeader, BandLeadership, LeaderKind},
    leadership_config::LeadershipConfigHandle,
    orders::FactionId,
    resources::{
        CommandEventEntry, CommandEventKind, CommandEventLog, DiscoveryProgressLedger,
        SimulationConfig, SimulationTick, TileRegistry,
    },
    settlement::{self, SettlementStages},
    settlement_stage_config::SettlementStageConfigHandle,
    supply::{bands_link, LinkEnd},
    supply_network_config::{SupplyNetworkConfig, SupplyNetworkConfigHandle},
    systems::band_label,
    tile_improvement::TileImprovementRegistry,
    tribe::{TribeId, TribeRegistry},
    tribe_names::{bare_name, TribeNaming},
};

/// The first id a city takes. `0` is the wire's "not a ward" (`cityId`).
pub const FIRST_CITY_ID: u64 = 1;

/// A city's durable identity. Allocated from [`CityRegistry`]; never reused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct CityId(pub u64);

/// What kind of leadership a city follows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CityLeaderKind {
    /// The seat ward's chief, promoted.
    Mayor,
    /// The seat ward's elders' council, promoted.
    CityAssembly,
}

impl CityLeaderKind {
    /// The city-level kind a seat band's own leader kind is promoted to.
    pub fn promoted_from(kind: LeaderKind) -> Self {
        match kind {
            LeaderKind::Chief => CityLeaderKind::Mayor,
            LeaderKind::ElderCouncil => CityLeaderKind::CityAssembly,
        }
    }

    /// The `kind=` token a feed line carries.
    pub fn as_str(self) -> &'static str {
        match self {
            CityLeaderKind::Mayor => "mayor",
            CityLeaderKind::CityAssembly => "city_assembly",
        }
    }

    /// The wire code (`sim_schema::CITY_LEADER_*`).
    pub fn wire_code(self) -> u8 {
        match self {
            CityLeaderKind::Mayor => sim_schema::CITY_LEADER_MAYOR,
            CityLeaderKind::CityAssembly => sim_schema::CITY_LEADER_ASSEMBLY,
        }
    }
}

/// The person a city follows: its tribe's leader (acting included), or a lone band's own.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CityLeader {
    pub id: LeaderId,
    pub name: String,
    pub kind: CityLeaderKind,
    /// The turn this person became the city's leader.
    pub since_turn: u64,
    /// The seat band the city is led from.
    pub band: BandId,
}

impl CityLeader {
    /// Who leads a city seated on `seat`: the tribe's leader where the city stands on a tribe, else
    /// the seat band's own. `standing` keeps the turn an unchanged person took the city.
    fn of(
        seat: BandId,
        tribe: Option<&crate::tribe::Tribe>,
        seat_leader: Option<&BandLeader>,
        standing: Option<&CityLeader>,
        turn: u64,
    ) -> Option<Self> {
        let (id, name, kind) = match tribe {
            Some(tribe) => (
                tribe.leader.id,
                tribe.leader.name.clone(),
                tribe.leader.kind.band_kind(),
            ),
            None => {
                let leader = seat_leader?;
                (leader.id, leader.name.clone(), leader.kind)
            }
        };
        Some(Self {
            id,
            name,
            kind: CityLeaderKind::promoted_from(kind),
            since_turn: standing
                .filter(|held| held.id == id)
                .map_or(turn, |held| held.since_turn),
            band: seat,
        })
    }
}

/// **What a ward's spare workers go toward** (`city_focus`). Each feeds one existing seam.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Default, Serialize, Deserialize)]
pub enum WardFocus {
    #[default]
    None,
    /// The ward's chief keeps `specialization_food_extra_turns` more food on hand.
    Food,
    /// Auto-craft keeps the ward's bench queued up to its crafter cap.
    Crafts,
    /// Spare hands teach the lessons the city's people practise.
    Learning,
    /// Spare hands add belief at the gathering place.
    Belief,
}

impl WardFocus {
    /// The wire code (`sim_schema::WARD_FOCUS_*`).
    pub fn wire_code(self) -> u8 {
        match self {
            WardFocus::None => sim_schema::WARD_FOCUS_NONE,
            WardFocus::Food => sim_schema::WARD_FOCUS_FOOD,
            WardFocus::Crafts => sim_schema::WARD_FOCUS_CRAFTS,
            WardFocus::Learning => sim_schema::WARD_FOCUS_LEARNING,
            WardFocus::Belief => sim_schema::WARD_FOCUS_BELIEF,
        }
    }

    /// Parse a command token (`none`, `food`, `crafts`, `learning`, `belief`) or its wire code.
    pub fn parse(token: &str) -> Option<Self> {
        match token {
            "none" => Some(WardFocus::None),
            "food" => Some(WardFocus::Food),
            "crafts" => Some(WardFocus::Crafts),
            "learning" => Some(WardFocus::Learning),
            "belief" => Some(WardFocus::Belief),
            _ => None,
        }
    }

    /// The command token.
    pub fn token(self) -> &'static str {
        match self {
            WardFocus::None => "none",
            WardFocus::Food => "food",
            WardFocus::Crafts => "crafts",
            WardFocus::Learning => "learning",
            WardFocus::Belief => "belief",
        }
    }
}

/// **A band's wait to join a city**: the turns it has been linked and staying put.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct JoinClock {
    pub city: CityId,
    /// Turns on the clock (the first turn a band is a candidate reads `1`).
    pub turns: u32,
    /// Where the band stood when last counted: a move resets the clock.
    pub at: UVec2,
}

/// One city.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct City {
    pub id: CityId,
    pub faction: FactionId,
    /// The tribe's name without its " tribe" suffix (a lone band's city mints its own,
    /// `crate::tribe_names`), changed only by `tribe_rename`.
    pub name: String,
    /// The band the city is led from: its largest chiefed ward.
    pub seat: BandId,
    /// The tribe the city's wards belong to, re-read each turn.
    pub tribe: Option<TribeId>,
    pub wards: BTreeSet<BandId>,
    /// Where each ward stands (wards do not move; read by the store reach rule).
    pub ward_tiles: BTreeMap<BandId, UVec2>,
    /// Each ward's people as of the last turn (the head-count share a store reading divides by).
    pub ward_people: BTreeMap<BandId, u32>,
    pub mayor: CityLeader,
    pub since_turn: u64,
    /// Consecutive turns the wards missed the city row.
    pub failing_turns: u32,
    /// The settlement stage index the wards resolve to (an index into the stage config).
    pub stage: u32,
    /// The city-row criteria the wards miss (`sim_schema::CITY_SHORT_*` bits).
    pub short_of: u8,
    /// The focus the city set on each ward.
    pub focus: BTreeMap<BandId, WardFocus>,
}

impl City {
    /// The city's people: every ward's head-count.
    pub fn people(&self) -> u32 {
        self.ward_people.values().sum()
    }

    /// The share of the city's stores a ward reads as its own: `ward_people / city_people`.
    pub fn share_of(&self, band: BandId) -> f64 {
        let total = self.people();
        if total == 0 {
            return 1.0;
        }
        f64::from(self.ward_people.get(&band).copied().unwrap_or(0)) / f64::from(total)
    }

    /// The focus the city set on `band` (none by default).
    pub fn focus_of(&self, band: BandId) -> WardFocus {
        self.focus.get(&band).copied().unwrap_or_default()
    }
}

/// **Every city and every band's join clock.** Checkpoint state: identity, the failing clock and
/// the join clocks persist across turns. Keyed by [`BandId`], never `Entity`.
#[derive(Resource, Default, Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CityRegistry {
    cities: BTreeMap<CityId, City>,
    join_clocks: BTreeMap<BandId, JoinClock>,
    next_id: u64,
    /// The ledger progress each people's lessons stood at when last read, so a turn's practice is
    /// the rise since (`teaching`); never includes the teaching's own boost.
    pub teach_marks: BTreeMap<FactionId, BTreeMap<u32, crate::scalar::Scalar>>,
}

impl CityRegistry {
    pub fn iter(&self) -> impl Iterator<Item = &City> {
        self.cities.values()
    }

    pub fn get(&self, id: CityId) -> Option<&City> {
        self.cities.get(&id)
    }

    pub fn get_mut(&mut self, id: CityId) -> Option<&mut City> {
        self.cities.get_mut(&id)
    }

    pub fn len(&self) -> usize {
        self.cities.len()
    }

    pub fn is_empty(&self) -> bool {
        self.cities.is_empty()
    }

    /// The city `band` is a ward of.
    pub fn city_of(&self, band: BandId) -> Option<&City> {
        self.cities.values().find(|city| city.wards.contains(&band))
    }

    /// The wards of city `id`.
    pub fn wards_of(&self, id: CityId) -> Option<&BTreeSet<BandId>> {
        self.cities.get(&id).map(|city| &city.wards)
    }

    /// Whether `band` is a ward of some city.
    pub fn is_ward(&self, band: BandId) -> bool {
        self.city_of(band).is_some()
    }

    /// The city that stands on `tribe`: one whose wards belong to it.
    pub fn city_of_tribe(&self, tribe: TribeId) -> Option<&City> {
        self.cities.values().find(|city| city.tribe == Some(tribe))
    }

    /// What a feed line calls `tribe`: "Velmar City" once a city stands on it, else "the Velmar tribe".
    pub fn title_of_tribe(&self, tribe: &crate::tribe::Tribe) -> String {
        match self.city_of_tribe(tribe.id) {
            Some(city) => format!("{}{}", city.name, crate::tribe_names::CITY_NAME_SUFFIX),
            None => format!("the {}", tribe.name),
        }
    }

    /// The city `band`'s tribe-mates are wards of (a band that is not itself a ward).
    pub fn city_standing_on_band(&self, band: BandId) -> Option<&City> {
        self.city_of(band)
    }

    /// Seat a city in the registry as it stands (a fixture's way to a formed city).
    pub fn insert(&mut self, city: City) {
        self.next_id = self.next_id.max(city.id.0 + 1);
        self.cities.insert(city.id, city);
    }

    /// The join clock of `band`.
    pub fn join_clock(&self, band: BandId) -> Option<&JoinClock> {
        self.join_clocks.get(&band)
    }

    fn allocate(&mut self) -> CityId {
        let id = CityId(self.next_id.max(FIRST_CITY_ID));
        self.next_id = id.0 + 1;
        id
    }

    /// **Set the focus of ward `band`**: `Err` names the refusal token.
    pub fn set_focus(&mut self, band: BandId, focus: WardFocus) -> Result<(), &'static str> {
        let Some(city) = self.cities.values_mut().find(|c| c.wards.contains(&band)) else {
            return Err("band_not_a_ward");
        };
        if focus == WardFocus::None {
            city.focus.remove(&band);
        } else {
            city.focus.insert(band, focus);
        }
        Ok(())
    }
}

/// What the city systems read of one resident band.
#[derive(Debug, Clone)]
pub struct BandView {
    pub end: LinkEnd,
    pub anchor: Option<UVec2>,
    /// Holds a `move_with_herd` hunt row: never a ward, never joins.
    pub following: bool,
    pub size: u32,
    pub name: String,
    pub leader: Option<BandLeader>,
}

/// Whether `allocation` holds a migratory-herd row (a band following a herd).
pub fn follows_a_herd(allocation: &LaborAllocation) -> bool {
    allocation.assignments.iter().any(|row| {
        matches!(
            row.target,
            LaborTarget::Hunt {
                move_with_herd: true,
                ..
            }
        )
    })
}

/// What the city code reads of one band row.
pub type CityBandParts = (
    &'static BandId,
    &'static PopulationCohort,
    Option<&'static BandName>,
    Option<&'static BandLeadership>,
    Option<&'static LaborAllocation>,
);

/// Read every resident band into a [`BandView`], keyed by id.
pub fn read_views<'a>(
    bands: impl Iterator<
        Item = (
            &'a BandId,
            &'a PopulationCohort,
            Option<&'a BandName>,
            Option<&'a BandLeadership>,
            Option<&'a LaborAllocation>,
        ),
    >,
    tiles: &Query<&Tile>,
) -> BTreeMap<BandId, BandView> {
    bands
        .filter_map(|(band, cohort, name, leadership, allocation)| {
            let tile = tiles.get(cohort.current_tile).ok()?;
            Some((
                *band,
                BandView {
                    end: LinkEnd {
                        band: *band,
                        faction: cohort.faction,
                        pos: tile.position,
                    },
                    anchor: cohort.belief_anchor,
                    following: allocation.is_some_and(follows_a_herd),
                    size: cohort.size,
                    name: name
                        .map(|n| n.0.clone())
                        .unwrap_or_else(|| band_label(*band)),
                    leader: leadership.and_then(|l| l.leader.clone()),
                },
            ))
        })
        .collect()
}

/// **THE LINK ENVIRONMENT** both city readers (`advance_settlements`, [`advance_cities`]) test
/// pairs against: the roads, the ties, the supply reach levers. One bundle so the two cannot read
/// different worlds.
#[derive(SystemParam)]
pub struct LinkWorld<'w> {
    supply: Res<'w, SupplyNetworkConfigHandle>,
    ledger: Res<'w, ConnectionLedger>,
    roads: Res<'w, crate::routes::RoadRegistry>,
    ladder: Res<'w, LadderConfigHandle>,
    rights: crate::routes::RoadRights<'w>,
    discovery: Option<Res<'w, DiscoveryProgressLedger>>,
    tile_registry: Res<'w, TileRegistry>,
    sim_config: Res<'w, SimulationConfig>,
}

impl LinkWorld<'_> {
    /// A pair tester over this world.
    pub fn linker(&self) -> Linker<'_> {
        let ladder = self.ladder.get();
        Linker {
            roads: &self.roads,
            ledger: &self.ledger,
            rights: &self.rights,
            discovery: self.discovery.as_deref(),
            cfg: self.supply.get(),
            foreign: self.rights.foreign(&ladder),
            widest: crate::routes::max_route_reach_tiles(&ladder),
            ladder,
            width: self.tile_registry.width,
            height: self.tile_registry.height,
            wrap: self.sim_config.map_topology.wrap_horizontal,
        }
    }
}

/// The pair test: [`crate::supply::bands_link`] with the reach a pair of one tribe holds.
pub struct Linker<'a> {
    roads: &'a crate::routes::RoadRegistry,
    ledger: &'a ConnectionLedger,
    rights: &'a crate::routes::RoadRights<'a>,
    discovery: Option<&'a DiscoveryProgressLedger>,
    cfg: std::sync::Arc<SupplyNetworkConfig>,
    foreign: crate::routes::ForeignRoads,
    widest: u32,
    ladder: std::sync::Arc<LadderConfig>,
    width: u32,
    height: u32,
    wrap: bool,
}

impl Linker<'_> {
    /// Whether `a` and `b` are linked as two bands of one tribe are (the free reach a tribe holds,
    /// widened by any road between them, and a live tie).
    pub fn linked(&self, a: &LinkEnd, b: &LinkEnd) -> bool {
        let knows = self.discovery.is_some_and(|ledger| {
            crate::messengers::knows_messengers(ledger, a.faction, &self.ladder.knowledge)
        });
        let free = self.cfg.local_range(knows, true);
        bands_link(
            self.roads,
            &self.rights.access(a.faction, self.foreign),
            self.ledger,
            a,
            b,
            free,
            self.widest,
            self.width,
            self.height,
            self.wrap,
        )
    }
}

/// **The linked groups of `members`**: the connected components of the pairs the linker passes, over
/// bands of one people holding one gathering place (anchor), herd-followers excluded. Ascending by
/// lowest band id.
pub fn linked_groups(
    members: impl IntoIterator<Item = BandId>,
    views: &BTreeMap<BandId, BandView>,
    linker: &Linker<'_>,
) -> Vec<BTreeSet<BandId>> {
    let mut unvisited: BTreeSet<BandId> = members
        .into_iter()
        .filter(|band| views.get(band).is_some_and(|view| !view.following))
        .collect();
    let mut groups = Vec::new();
    while let Some(&start) = unvisited.iter().next() {
        let mut component = BTreeSet::from([start]);
        let mut frontier = vec![start];
        unvisited.remove(&start);
        while let Some(band) = frontier.pop() {
            let near: Vec<BandId> = unvisited
                .iter()
                .copied()
                .filter(|other| {
                    let (a, b) = (&views[&band], &views[other]);
                    a.anchor == b.anchor && linker.linked(&a.end, &b.end)
                })
                .collect();
            for other in near {
                unvisited.remove(&other);
                component.insert(other);
                frontier.push(other);
            }
        }
        groups.push(component);
    }
    groups
}

/// The largest chiefed band of `bands` (most people, ties lowest id) with its leader.
pub fn largest_chiefed<'a, 'b>(
    bands: impl IntoIterator<Item = &'b BandId>,
    views: &'a BTreeMap<BandId, BandView>,
) -> Option<(BandId, &'a BandLeader)> {
    bands
        .into_iter()
        .filter_map(|band| {
            let view = views.get(band)?;
            Some((view.size, *band, view.leader.as_ref()?))
        })
        .min_by_key(|(size, band, _)| (std::cmp::Reverse(*size), *band))
        .map(|(_, band, leader)| (band, leader))
}

/// **THE SEAT**: the band the city is led from. It moves with the tribe's leader: that leader's band
/// while it is a chiefed ward, else the largest chiefed ward (a lone band: itself).
fn seat_of<'a, 'b>(
    wards: impl IntoIterator<Item = &'b BandId> + Clone,
    views: &'a BTreeMap<BandId, BandView>,
    tribe: Option<&crate::tribe::Tribe>,
) -> Option<(BandId, &'a BandLeader)> {
    let led = tribe.and_then(|tribe| {
        let band = tribe.seat;
        wards
            .clone()
            .into_iter()
            .any(|ward| *ward == band)
            .then(|| {
                views
                    .get(&band)?
                    .leader
                    .as_ref()
                    .map(|leader| (band, leader))
            })
            .flatten()
    });
    led.or_else(|| largest_chiefed(wards, views))
}

/// **Re-read every standing city's Mayor** after a command moved leaders between turns.
pub fn sync_mayors(world: &mut World) {
    let turn = world.resource::<SimulationTick>().0;
    let mut query = world.query::<(&BandId, &BandLeadership)>();
    let leaders: BTreeMap<BandId, BandLeader> = query
        .iter(world)
        .filter_map(|(band, leadership)| Some((*band, leadership.leader.clone()?)))
        .collect();
    let Some(mut registry) = world.remove_resource::<CityRegistry>() else {
        return;
    };
    let tribes = world.resource::<TribeRegistry>();
    for city in registry.cities.values_mut() {
        let tribe = city.tribe.and_then(|tribe| tribes.get(tribe));
        if let Some(mayor) = CityLeader::of(
            city.seat,
            tribe,
            leaders.get(&city.seat),
            Some(&city.mayor),
            turn,
        ) {
            city.mayor = mayor;
        }
    }
    world.insert_resource(registry);
}

fn city_entry(
    tick: u64,
    kind: CommandEventKind,
    city: &City,
    band: BandId,
    label: String,
    detail: String,
) -> CommandEventEntry {
    CommandEventEntry::new(tick, kind, city.faction, label, Some(detail)).with_band(band)
}

/// What [`advance_cities`] reads of the world beyond the registries.
#[derive(SystemParam)]
pub struct CityInputs<'w, 's> {
    tick: Res<'w, SimulationTick>,
    config: Res<'w, LeadershipConfigHandle>,
    stage_config: Res<'w, SettlementStageConfigHandle>,
    ladder: Res<'w, LadderConfigHandle>,
    demographics: Res<'w, DemographicsConfigHandle>,
    belief: Res<'w, BeliefRegistry>,
    tribes: Res<'w, TribeRegistry>,
    stages: Res<'w, SettlementStages>,
    improvements: Option<Res<'w, TileImprovementRegistry>>,
    tiles: Query<'w, 's, &'static Tile>,
    store_world: settlement::StoreCreditWorld<'w, 's>,
}

/// **Form, hold, decay and grow every city.** Cities and bands are visited in id order, so identity
/// and the feed are deterministic.
pub fn advance_cities(
    inputs: CityInputs,
    links: LinkWorld,
    mut registry: ResMut<CityRegistry>,
    mut event_log: ResMut<CommandEventLog>,
    mut naming: TribeNaming,
    bands: Query<CityBandParts, With<ResidentBand>>,
) {
    let turn = inputs.tick.0;
    let config = inputs.config.get();
    let stage_config = inputs.stage_config.get();
    let ladder = inputs.ladder.get();
    let demographics = inputs.demographics.get();
    let views = read_views(bands.iter(), &inputs.tiles);
    let credit = inputs.store_world.credit(
        inputs.improvements.as_deref(),
        bands.iter().map(|(band, cohort, ..)| (band, cohort)),
    );
    let readings = settlement::read_bands(
        bands.iter().map(|(band, cohort, ..)| (band, cohort)),
        inputs.improvements.as_deref(),
        &credit,
        &ladder,
        &demographics.keeping,
    );
    let linker = links.linker();
    let city_index = stage_config.city_index();

    // 1. Standing cities: re-read the wards, the seat, the mayor and the decay clock.
    let ids: Vec<CityId> = registry.cities.keys().copied().collect();
    for id in ids {
        let mut city = registry.cities.remove(&id).expect("listed above");
        let present: BTreeSet<BandId> = city
            .wards
            .iter()
            .copied()
            .filter(|band| views.contains_key(band))
            .collect();
        let groups = linked_groups(present.iter().copied(), &views, &linker);
        let chosen = groups
            .iter()
            .find(|group| group.contains(&city.seat))
            .or_else(|| {
                groups
                    .iter()
                    .max_by_key(|group| group.iter().map(|b| views[b].size).sum::<u32>())
            })
            .cloned()
            .unwrap_or_default();
        let Some((seat, leader)) = seat_of(
            chosen.iter(),
            &views,
            city.tribe.and_then(|tribe| inputs.tribes.get(tribe)),
        ) else {
            // A city needs a leader: no chiefed ward left, the layer comes off.
            for band in present.iter() {
                event_log.push(city_entry(
                    turn,
                    CommandEventKind::WardLeft,
                    &city,
                    *band,
                    format!("{} is cut off from {}", views[band].name, city.name),
                    format!("city={} band={}", city.id.0, band.0),
                ));
            }
            fall(&mut registry, &mut event_log, turn, &city, &views);
            continue;
        };
        for band in city.wards.difference(&chosen) {
            if views.contains_key(band) {
                event_log.push(city_entry(
                    turn,
                    CommandEventKind::WardLeft,
                    &city,
                    *band,
                    format!("{} is cut off from {}", views[band].name, city.name),
                    format!("city={} band={}", city.id.0, band.0),
                ));
            }
        }
        city.wards = chosen;
        city.focus.retain(|band, _| city.wards.contains(band));
        city.seat = seat;
        let tribe = inputs.tribes.tribe_of(seat);
        if let Some(mayor) = CityLeader::of(seat, tribe, Some(leader), Some(&city.mayor), turn) {
            city.mayor = mayor;
        }
        city.ward_tiles = city
            .wards
            .iter()
            .map(|band| (*band, views[band].end.pos))
            .collect();
        city.ward_people = city
            .wards
            .iter()
            .map(|band| (*band, views[band].size))
            .collect();
        city.tribe = tribe.map(|tribe| tribe.id);
        let ward_inputs = settlement::inputs_over(
            city.wards.iter().copied(),
            &readings,
            &inputs.belief,
            &ladder,
        );
        let stage = settlement_stage(&ward_inputs, &stage_config, &ladder);
        city.stage = stage as u32;
        city.short_of = stage_config
            .stages
            .get(city_index)
            .map_or(0, |def| def.criteria.shortfall(&ward_inputs, &ladder));
        if stage >= city_index {
            city.failing_turns = 0;
        } else {
            city.failing_turns += 1;
        }
        if city.failing_turns >= config.city_decay_grace_turns {
            fall(&mut registry, &mut event_log, turn, &city, &views);
            continue;
        }
        registry.cities.insert(id, city);
    }

    // 2. Joining: a linked, stay-put band of the city's people runs a clock.
    advance_join_clocks(
        &mut registry,
        &mut event_log,
        turn,
        &views,
        &linker,
        config.city_join_offer_turns + config.city_join_auto_turns,
    );

    // 3. Forming: every candidate group no city stands on founds one.
    for candidate in &inputs.stages.city_candidates {
        if candidate.members.iter().any(|band| registry.is_ward(*band)) {
            continue;
        }
        if candidate
            .tribe
            .is_some_and(|tribe| registry.city_of_tribe(tribe).is_some())
        {
            continue;
        }
        let Some((seat, leader)) = seat_of(
            candidate.members.iter(),
            &views,
            candidate.tribe.and_then(|tribe| inputs.tribes.get(tribe)),
        ) else {
            continue;
        };
        let Some(first) = candidate.members.iter().find_map(|band| views.get(band)) else {
            continue;
        };
        let name = candidate
            .tribe
            .and_then(|tribe| inputs.tribes.get(tribe))
            .map(|tribe| bare_name(&tribe.name).to_string());
        let Some(mayor) = CityLeader::of(
            seat,
            candidate.tribe.and_then(|tribe| inputs.tribes.get(tribe)),
            Some(leader),
            None,
            turn,
        ) else {
            continue;
        };
        // Named once the city is certain, so a refused candidate takes no name from the pool.
        let name = name.unwrap_or_else(|| naming.mint());
        let id = registry.allocate();
        let city = City {
            id,
            faction: first.end.faction,
            name,
            seat,
            tribe: candidate.tribe,
            wards: candidate.members.clone(),
            ward_tiles: candidate
                .members
                .iter()
                .map(|band| (*band, views[band].end.pos))
                .collect(),
            ward_people: candidate
                .members
                .iter()
                .map(|band| (*band, views[band].size))
                .collect(),
            mayor,
            since_turn: turn,
            failing_turns: 0,
            stage: city_index as u32,
            short_of: 0,
            focus: BTreeMap::new(),
        };
        for band in &city.wards {
            registry.join_clocks.remove(band);
        }
        registry.cities.insert(id, city);
    }
}

/// The settlement stage index `inputs` resolve to.
fn settlement_stage(
    inputs: &crate::settlement_stage_config::SettlementStageInputs,
    config: &crate::settlement_stage_config::SettlementStageConfig,
    ladder: &LadderConfig,
) -> usize {
    crate::settlement_stage_config::stage_index(inputs, &config.stages, ladder).unwrap_or(0)
}

/// Take the city layer off: the feed line, and every join clock aimed at it.
fn fall(
    registry: &mut CityRegistry,
    event_log: &mut CommandEventLog,
    turn: u64,
    city: &City,
    views: &BTreeMap<BandId, BandView>,
) {
    registry
        .join_clocks
        .retain(|_, clock| clock.city != city.id);
    let band = if views.contains_key(&city.seat) {
        Some(city.seat)
    } else {
        city.wards.iter().find(|b| views.contains_key(b)).copied()
    };
    if let Some(band) = band {
        event_log.push(city_entry(
            turn,
            CommandEventKind::CityFell,
            city,
            band,
            format!("{} is no longer a city", city.name),
            format!("city={}", city.id.0),
        ));
    }
}

/// **Run the join clocks.** A band that is not a ward, of the city's people, on its gathering place,
/// linked to a ward and not following a herd is a candidate; its clock rises each turn it stays put
/// and resets when it moves, loses the link or takes up a herd.
fn advance_join_clocks(
    registry: &mut CityRegistry,
    event_log: &mut CommandEventLog,
    turn: u64,
    views: &BTreeMap<BandId, BandView>,
    linker: &Linker<'_>,
    join_after: u32,
) {
    let mut next: BTreeMap<BandId, JoinClock> = BTreeMap::new();
    let mut joiners: Vec<(CityId, BandId)> = Vec::new();
    for (band, view) in views {
        if view.following || registry.is_ward(*band) {
            continue;
        }
        let city = registry.cities.values().find(|city| {
            city.faction == view.end.faction
                && views
                    .get(&city.seat)
                    .is_some_and(|seat| seat.anchor == view.anchor)
                && city
                    .wards
                    .iter()
                    .filter_map(|ward| views.get(ward))
                    .any(|ward| linker.linked(&ward.end, &view.end))
        });
        let Some(city) = city else { continue };
        let turns = match registry.join_clocks.get(band) {
            Some(clock) if clock.city == city.id && clock.at == view.end.pos => clock.turns + 1,
            _ => 1,
        };
        if turns >= join_after {
            joiners.push((city.id, *band));
        } else {
            next.insert(
                *band,
                JoinClock {
                    city: city.id,
                    turns,
                    at: view.end.pos,
                },
            );
        }
    }
    registry.join_clocks = next;
    for (city, band) in joiners {
        join_ward(registry, event_log, turn, city, band, views);
    }
}

/// Make `band` a ward of `city`, with the feed line.
fn join_ward(
    registry: &mut CityRegistry,
    event_log: &mut CommandEventLog,
    turn: u64,
    city: CityId,
    band: BandId,
    views: &BTreeMap<BandId, BandView>,
) {
    let Some(view) = views.get(&band) else { return };
    let Some(city) = registry.cities.get_mut(&city) else {
        return;
    };
    city.wards.insert(band);
    city.ward_tiles.insert(band, view.end.pos);
    city.ward_people.insert(band, view.size);
    let entry = city_entry(
        turn,
        CommandEventKind::WardJoined,
        city,
        band,
        format!("{} becomes a ward of {}", view.name, city.name),
        format!("city={} band={}", city.id.0, band.0),
    );
    registry.join_clocks.remove(&band);
    event_log.push(entry);
}

/// The refusal a city command gives (the tribe commands' own shape: a stable token and the player's
/// sentence).
pub type CityRefusal = crate::tribe_levy::TribeRefusal;

fn refuse<T>(token: &'static str, message: impl Into<String>) -> Result<T, CityRefusal> {
    Err(CityRefusal {
        token,
        message: message.into(),
    })
}

/// A resident band of `faction` named `band`: its name, or the refusal.
fn own_band(
    world: &mut World,
    faction: FactionId,
    band: BandId,
) -> Result<(String, u32), CityRefusal> {
    let mut bands = world
        .query_filtered::<(&BandId, &PopulationCohort, Option<&BandName>), With<ResidentBand>>();
    bands
        .iter(world)
        .find(|(id, cohort, _)| **id == band && cohort.faction == faction)
        .map(|(_, cohort, name)| {
            (
                name.map(|n| n.0.clone())
                    .unwrap_or_else(|| band_label(band)),
                cohort.size,
            )
        })
        .ok_or(CityRefusal {
            token: "no_such_band",
            message: format!("{} is not one of your bands.", band_label(band)),
        })
}

/// **`city_focus <faction> <band> <focus>`'s sim half**: the city sets `band`'s focus. Returns the
/// feed echo.
pub fn city_focus(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    focus: &str,
) -> Result<String, CityRefusal> {
    let (name, _) = own_band(world, faction, band)?;
    let Some(focus) = WardFocus::parse(focus) else {
        return refuse(
            "unknown_focus",
            format!("`{focus}` is not a focus (none, food, crafts, learning or belief)."),
        );
    };
    let mut registry = world.resource_mut::<CityRegistry>();
    let city_name = registry.city_of(band).map(|city| city.name.clone());
    if registry.set_focus(band, focus).is_err() {
        return refuse(
            "band_not_a_ward",
            format!("{name} is not a ward of a city."),
        );
    }
    Ok(match focus {
        WardFocus::None => format!("{name}'s spare workers have no focus."),
        _ => format!(
            "{name}'s spare workers go toward {} for {}.",
            focus.token(),
            city_name.unwrap_or_default()
        ),
    })
}

/// **`city_join <faction> <band>`'s sim half**: join `band` to the city whose offer it holds now.
pub fn city_join(
    world: &mut World,
    faction: FactionId,
    band: BandId,
) -> Result<String, CityRefusal> {
    let offer_turns = world
        .resource::<LeadershipConfigHandle>()
        .get()
        .city_join_offer_turns;
    let turn = world.resource::<SimulationTick>().0;
    let (name, size) = own_band(world, faction, band)?;
    let Some(clock) = world.resource::<CityRegistry>().join_clock(band).copied() else {
        return refuse("no_join_offer", format!("{name} has no city to join."));
    };
    if clock.turns < offer_turns {
        return refuse("no_join_offer", format!("{name} has no city to join yet."));
    }
    let mut event_log = world
        .remove_resource::<CommandEventLog>()
        .expect("the command event log");
    let mut registry = world
        .remove_resource::<CityRegistry>()
        .expect("the city registry");
    let mut echo = String::new();
    if let Some(city) = registry.cities.get_mut(&clock.city) {
        city.wards.insert(band);
        city.ward_tiles.insert(band, clock.at);
        city.ward_people.insert(band, size);
        echo = format!("{name} becomes a ward of {}", city.name);
        event_log.push(city_entry(
            turn,
            CommandEventKind::WardJoined,
            city,
            band,
            echo.clone(),
            format!("city={} band={}", city.id.0, band.0),
        ));
    }
    registry.join_clocks.remove(&band);
    world.insert_resource(registry);
    world.insert_resource(event_log);
    Ok(echo)
}

/// The belief a rites-focus ward's spare hands add in one turn: `per_worker x half x n / (n + half)`,
/// so each extra hand adds less and the curve flattens at `per_worker x half`.
pub fn rites_belief(per_worker: f64, half_saturation: f64, spare_hands: u32) -> f32 {
    let n = f64::from(spare_hands);
    (per_worker * half_saturation * n / (n + half_saturation)) as f32
}

/// What [`advance_ward_focus`] reads and writes of each resident band.
type WardFocusBands = (
    &'static BandId,
    &'static PopulationCohort,
    &'static mut LaborAllocation,
    Option<&'static crate::components::BandBench>,
    Option<&'static mut BandLeadership>,
);

/// **THE WARD FOCUSES** (`city_focus`, #865): each feeds one existing seam, every rate a Workbench
/// lever. Runs right after [`advance_cities`], at the end of the stage, off the hands the labor pass
/// left spare (`BandWorkforce::idle`).
///
/// * **Food**: stamps `LaborAllocation::food_focus_turns`, which the food order's target reads
///   (`food_orders::order_target_turns`) - the ward's chief crews more sources and the surplus
///   reaches the city's stores by the deposit rule.
/// * **Crafts**: read by `auto_craft` (`crafts_focus_depth`), nothing to stamp.
/// * **Learning**: each lesson whose ledger progress rose since last turn gains
///   `teaching_share_per_teacher x teachers` of that rise on top, through the ledger (the one
///   practice-to-ledger seam). It never teaches a lesson nobody practised: knowledge still comes from
///   doing. The mark the rise is read against is struck AFTER the boost, so a boost is never taught again.
/// * **Belief**: [`rites_belief`] at the ward's gathering place, through the one belief seam the kept
///   monument pays through (`BeliefRegistry::credit_improvement`).
///
/// **The hands on two of these earn leader points** (`leadership`), banked to the city's tribe, or to
/// the ward itself where the city stands on no tribe: the belief rites add while the gathering place
/// holds a standing monument (Religious), and the lesson progress the teachers added (Education,
/// shared over the wards by their teacher heads).
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_ward_focus(
    config: Res<LeadershipConfigHandle>,
    mut registry: ResMut<CityRegistry>,
    mut belief: ResMut<BeliefRegistry>,
    mut discovery: ResMut<DiscoveryProgressLedger>,
    mut practice: ResMut<crate::knowledge_practice::KnowledgePracticeThisTurn>,
    monuments: MonumentReading,
    tribes: Option<Res<TribeRegistry>>,
    mut bands: Query<WardFocusBands, With<ResidentBand>>,
) {
    let config = config.get();
    // What each ward's hands earned toward a leader this turn.
    let mut earned: BTreeMap<BandId, Vec<(LeaderSpecialty, f64)>> = BTreeMap::new();
    let mut rites: Vec<(BandId, UVec2, f32)> = Vec::new();
    // Each people's teachers, a ward's leaders' help counting each hand for more.
    let mut teachers: BTreeMap<FactionId, f64> = BTreeMap::new();
    // The wards with hands on teaching, per people: the bands the teaching boost is practice OF.
    let mut teaching_wards: BTreeMap<FactionId, Vec<BandId>> = BTreeMap::new();
    // Each teaching ward's teacher heads, per people: how the Education points are shared.
    let mut teaching_heads: BTreeMap<FactionId, BTreeMap<BandId, f64>> = BTreeMap::new();
    for (band, cohort, mut allocation, bench, leadership) in bands.iter_mut() {
        let help = |kind| {
            leadership
                .as_ref()
                .map_or(0.0, |leadership| leadership.work_help(kind))
        };
        let focus = registry
            .city_of(*band)
            .map_or(WardFocus::None, |city| city.focus_of(*band));
        let extra = if focus == WardFocus::Food {
            config.specialization_food_extra_turns
        } else {
            0
        };
        if allocation.food_focus_turns != extra {
            allocation.food_focus_turns = extra;
        }
        let idle =
            crate::components::BandWorkforce::resolve(Some(cohort), Some(&allocation), bench)
                .idle();
        match focus {
            WardFocus::Belief => {
                if let Some(anchor) = cohort.belief_anchor {
                    let amount = rites_belief(
                        config.rites_belief_per_worker,
                        config.rites_half_saturation,
                        idle,
                    ) * (1.0 + help(LeaderSpecialty::Religious) as f32);
                    if amount > 0.0 {
                        rites.push((*band, anchor, amount));
                        if monuments.stands_at(anchor) {
                            earned.entry(*band).or_default().push((
                                LeaderSpecialty::Religious,
                                f64::from(amount) * config.practice_per_rites_belief,
                            ));
                        }
                    }
                }
            }
            WardFocus::Learning => {
                let taught_by = f64::from(idle) * (1.0 + help(LeaderSpecialty::Education));
                *teachers.entry(cohort.faction).or_default() += taught_by;
                if idle > 0 {
                    teaching_wards
                        .entry(cohort.faction)
                        .or_default()
                        .push(*band);
                    teaching_heads
                        .entry(cohort.faction)
                        .or_default()
                        .insert(*band, taught_by);
                }
            }
            WardFocus::None | WardFocus::Food | WardFocus::Crafts => {}
        }
    }
    rites.sort_by_key(|(band, ..)| *band);
    for (_, anchor, amount) in rites {
        belief.credit_improvement(anchor, amount);
    }

    // Teaching: the rise in each lesson since the mark, plus the teachers' share of it.
    let factions: BTreeSet<FactionId> = registry.iter().map(|city| city.faction).collect();
    registry
        .teach_marks
        .retain(|faction, _| factions.contains(faction));
    for faction in factions {
        let heads = teachers.get(&faction).copied().unwrap_or(0.0);
        let mut lessons: Vec<u32> = discovery
            .progress
            .get(&faction)
            .map(|map| map.keys().copied().collect())
            .unwrap_or_default();
        lessons.sort_unstable();
        // The first reading only strikes the marks; after it, a lesson with no mark yet has
        // never been practised, so its mark is nothing.
        let first_reading = !registry.teach_marks.contains_key(&faction);
        let marks = registry.teach_marks.entry(faction).or_default();
        // The lesson progress the teachers added, in whole lessons.
        let mut taught = 0.0;
        for lesson in lessons {
            let now = discovery.get_progress(faction, lesson);
            let mark = if first_reading {
                None
            } else {
                Some(
                    marks
                        .get(&lesson)
                        .copied()
                        .unwrap_or_else(crate::scalar::Scalar::zero),
                )
            };
            if let Some(mark) = mark {
                let rise = (now - mark).to_f32();
                let boost = rise * config.teaching_share_per_teacher as f32 * heads as f32;
                if rise > 0.0 && boost > 0.0 {
                    discovery.add_progress(faction, lesson, crate::scalar::scalar_from_f32(boost));
                    taught += f64::from((discovery.get_progress(faction, lesson) - now).to_f32());
                    // The wards' teaching is the people's practice: each teaching ward is a
                    // practitioner of what its teachers sped up.
                    practice.record_practice(faction, None, lesson, boost);
                    for ward in teaching_wards.get(&faction).into_iter().flatten() {
                        practice.join_practice(faction, *ward, lesson);
                    }
                }
            }
            marks.insert(lesson, discovery.get_progress(faction, lesson));
        }
        let points = taught * config.practice_per_lesson_taught;
        for (ward, share) in teaching_heads.get(&faction).into_iter().flatten() {
            earned
                .entry(*ward)
                .or_default()
                .push((LeaderSpecialty::Education, points * share / heads));
        }
    }
    bank_ward_points(&registry, tribes.as_deref(), earned, &mut bands);
}

/// Where a standing monument is read from: the improvements and the rungs that count as one.
#[derive(SystemParam)]
pub struct MonumentReading<'w> {
    improvements: Option<Res<'w, TileImprovementRegistry>>,
    belief: Res<'w, BeliefConfigHandle>,
}

impl MonumentReading<'_> {
    fn stands_at(&self, tile: UVec2) -> bool {
        self.improvements
            .as_deref()
            .is_some_and(|improvements| improvements.holds_monument(tile, &self.belief.get()))
    }
}

/// **The focus is the city's order, so what it earns is the city's tribe's**, parked on a ward that
/// is a member of that tribe (`tribe::advance_tribes` banks it next turn). A city on no tribe banks
/// it on the ward itself.
fn bank_ward_points(
    registry: &CityRegistry,
    tribes: Option<&TribeRegistry>,
    earned: BTreeMap<BandId, Vec<(LeaderSpecialty, f64)>>,
    bands: &mut Query<WardFocusBands, With<ResidentBand>>,
) {
    let mut parked: BTreeMap<BandId, Vec<(LeaderSpecialty, f64)>> = BTreeMap::new();
    let mut banked: BTreeMap<BandId, Vec<(LeaderSpecialty, f64)>> = BTreeMap::new();
    for (ward, grants) in earned {
        let city = registry.city_of(ward);
        let tribe = city
            .and_then(|city| city.tribe)
            .and_then(|id| tribes?.get(id));
        match tribe {
            Some(tribe) => {
                let carrier = if tribe.members.contains(&ward) {
                    Some(ward)
                } else {
                    city.and_then(|city| {
                        city.wards
                            .iter()
                            .copied()
                            .find(|other| tribe.members.contains(other))
                    })
                };
                if let Some(carrier) = carrier {
                    parked.entry(carrier).or_default().extend(grants);
                }
            }
            None => banked.entry(ward).or_default().extend(grants),
        }
    }
    for (band, _, _, _, leadership) in bands.iter_mut() {
        let Some(mut leadership) = leadership else {
            continue;
        };
        for (specialty, points) in parked.remove(band).into_iter().flatten() {
            leadership.park_for_tribe(specialty, points);
        }
        for (specialty, points) in banked.remove(band).into_iter().flatten() {
            leadership.bank_points(specialty, points);
        }
    }
}

/// **"A city does not move"** (#865): the refusal sentence for a ward ordered to move or to follow a
/// herd, `None` for a band that is not a ward.
pub fn ward_stays_put_refusal(world: &World, band: BandId, name: &str) -> Option<String> {
    let registry = world.get_resource::<CityRegistry>()?;
    let city = registry.city_of(band)?;
    Some(format!(
        "{name} is a ward of {} \u{2014} a city does not move.",
        city.name
    ))
}
