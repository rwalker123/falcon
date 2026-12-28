//! **What a leader gives, and how far their word travels** (`.claude/rules/core_sim/leadership.md`
//! -> "Military leaders", `battles.md` -> "Headquarters").
//!
//! [`command_range`], [`reach_factor`] and [`help_of`] are the one statement of each rule, pure.
//! [`CommandView`] gathers what they read (where everyone stands, the roads, the media each people
//! knows) so the battle, the wire and the `command_range` query answer from the same places.

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};

use bevy::math::UVec2;
use bevy::prelude::World;

use crate::army::{OrderOfBattle, StationPlan, UnitId, UnitKind};
use crate::battle::Lead;
use crate::city::{CityId, CityRegistry};
use crate::command_config::{CommandConfig, CommandConfigHandle, CommandMedium};
use crate::components::{
    BandId, Expedition, ExpeditionMission, LaborAllocation, LaborTarget, PopulationCohort,
    ResidentBand, Tile,
};
use crate::grid_utils::hex_neighbors_wrapped;
use crate::intensification::{knows_lesson, LadderConfigHandle};
use crate::leaders::{Leader, LeaderHome, LeaderId, LeaderPost, LeaderRegistry, LeaderSpecialty};
use crate::leadership::over_load_factor;
use crate::orders::FactionId;
use crate::resources::DiscoveryProgressLedger;
use crate::routes::{road_reach_for, ForeignRoads, RoadRegistry, Walker};
use crate::tribe::{TribeId, TribeRegistry};

/// Word distance is walked in whole thousandths of a hex, so a half-price road step stays exact.
const MILLIHEX: u32 = 1000;
/// The share of a unit's own leader's help that reaches it.
const OWN_REACH: f32 = 1.0;

/// **How far a headquarters' word carries**, in hexes of word travel: the level's range and the
/// `extra_hexes` of its leader's statistics, times the medium.
pub fn command_range(
    config: &CommandConfig,
    level: u8,
    extra_hexes: u32,
    medium_multiplier: f32,
) -> u32 {
    let steps = i32::from(level.saturating_sub(1));
    let base = (config.range_first * config.range_growth.powi(steps)).round();
    ((base + extra_hexes as f32) * medium_multiplier)
        .round()
        .max(0.0) as u32
}

/// **How much of a headquarters' help reaches `distance` hexes of word away**: all of it within
/// `range`, falling evenly to none at `range_fade_multiple` times the range.
pub fn reach_factor(config: &CommandConfig, distance: f32, range: u32) -> f32 {
    let full = range as f32;
    if distance <= full {
        return 1.0;
    }
    let gone = full * config.range_fade_multiple;
    if distance >= gone {
        return 0.0;
    }
    (gone - distance) / (gone - full)
}

/// **What of a leader's gift arrives**: x `home_bonus` at home, x `level_share` per level up, x
/// reach. The one carrying rule, for the general help and for every statistic that travels.
pub fn carried(config: &CommandConfig, at_home: bool, levels_up: u8, reach: f32) -> f32 {
    let home = if at_home { config.home_bonus } else { 1.0 };
    home * config.level_share.powi(i32::from(levels_up)) * reach
}

/// **One leader's help**: `(military + other_kind_share x other) x help_per_experience`, carried
/// ([`carried`]), as a share added to attack and defence.
pub fn help_of(
    config: &CommandConfig,
    military: f64,
    other: f64,
    at_home: bool,
    levels_up: u8,
    reach: f32,
) -> f32 {
    let points = military + config.other_kind_share * other;
    (points * config.help_per_experience) as f32 * carried(config, at_home, levels_up, reach)
}

/// **Everything one leader sends a soldier unit**: their help and the statistics that travel,
/// carried the same way.
pub fn lead_from(
    config: &CommandConfig,
    leader: &Leader,
    at_home: bool,
    levels_up: u8,
    reach: f32,
) -> Lead {
    let (military, other) = experience_split(leader);
    let gifts = config.gifts(&leader.deeds);
    let carry = carried(config, at_home, levels_up, reach);
    Lead {
        both: help_of(config, military, other, at_home, levels_up, reach),
        attacking: gifts.attacking as f32 * carry,
        defending: gifts.defending as f32 * carry,
        hold: gifts.hold as f32 * carry,
    }
}

fn add_lead(into: &mut Lead, other: Lead, weight: f32) {
    into.both += other.both * weight;
    into.attacking += other.attacking * weight;
    into.defending += other.defending * weight;
    into.hold += other.hold * weight;
}

/// A leader's military experience and everything else they have.
pub fn experience_split(leader: &Leader) -> (f64, f64) {
    let military = leader.experience_in(LeaderSpecialty::Military);
    (military, (leader.total_experience() - military).max(0.0))
}

/// The word cost of one step, in thousandths: an open hex is one, a step between two kept built
/// roads costs `road_hex_cost`, discounted by how much of each road the walker is given.
fn step_cost(config: &CommandConfig, from: f32, to: f32) -> u32 {
    let share = from.min(to).clamp(0.0, 1.0);
    let hexes = 1.0 - (1.0 - config.road_hex_cost) * share;
    (hexes * MILLIHEX as f32).round() as u32
}

/// The map word travels over.
#[derive(Debug, Clone, Copy, Default)]
pub struct WordGrid {
    pub width: u32,
    pub height: u32,
    pub wrap: bool,
}

/// **Word distance from `from`** to every hex within `limit` hexes of word: the cheapest path, in
/// hexes. `roads` holds the share of each kept built road the walker is given.
pub fn word_distances(
    config: &CommandConfig,
    grid: WordGrid,
    roads: &BTreeMap<(u32, u32), f32>,
    from: UVec2,
    limit: f32,
) -> BTreeMap<(u32, u32), f32> {
    let limit = (limit.max(0.0) * MILLIHEX as f32).round() as u32;
    let mut best: BTreeMap<(u32, u32), u32> = BTreeMap::from([((from.x, from.y), 0)]);
    let mut open: BTreeSet<(u32, u32, u32)> = BTreeSet::from([(0, from.x, from.y)]);
    let road = |at: (u32, u32)| roads.get(&at).copied().unwrap_or(0.0);
    while let Some((cost, x, y)) = open.pop_first() {
        for next in hex_neighbors_wrapped(x, y, grid.width, grid.height, grid.wrap) {
            let total = cost + step_cost(config, road((x, y)), road(next));
            if total > limit || best.get(&next).is_some_and(|held| *held <= total) {
                continue;
            }
            best.insert(next, total);
            open.insert((total, next.0, next.1));
        }
    }
    best.into_iter()
        .map(|(at, cost)| (at, cost as f32 / MILLIHEX as f32))
        .collect()
}

/// Whether help from a leader arrives whole, fading, or not at all.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HelpReach {
    Full,
    Fading,
    Out,
}

impl HelpReach {
    pub fn of(reach: f32) -> Self {
        if reach >= OWN_REACH {
            Self::Full
        } else if reach > 0.0 {
            Self::Fading
        } else {
            Self::Out
        }
    }

    /// The wire word.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Full => "in",
            Self::Fading => "fading",
            Self::Out => "out",
        }
    }
}

/// One leader's help to one soldier-holding unit.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Helper {
    /// The unit the leader leads (the helped unit itself or one above it).
    pub unit: UnitId,
    pub leader: LeaderId,
    /// What reaches the unit from them.
    pub lead: Lead,
    pub reach: HelpReach,
}

/// What a guard's home is: its tribe's bands and the city standing on it.
#[derive(Debug, Clone, Default)]
pub struct GuardHome {
    pub bands: BTreeSet<BandId>,
    pub city: Option<CityId>,
}

/// **Where everyone stands**: the camps, the away parties and the levy rows.
#[derive(Debug, Clone, Default)]
pub struct Standing {
    /// Every resident band's people and camp hex.
    pub camps: BTreeMap<BandId, (FactionId, UVec2)>,
    /// The hex each away unit's party stands on.
    pub parties: BTreeMap<UnitId, UVec2>,
    /// Every band's Warrior (levy) row.
    pub rows: BTreeMap<BandId, u32>,
    /// Times a station walk's position.
    pub walks: StationPlan,
}

impl Standing {
    pub fn of_world(world: &World) -> Self {
        let mut out = Self::default();
        for entity in world.iter_entities() {
            let Some(cohort) = entity.get::<PopulationCohort>() else {
                continue;
            };
            let Some(at) = world.get::<Tile>(cohort.current_tile).map(|t| t.position) else {
                continue;
            };
            if entity.contains::<ResidentBand>() {
                if let Some(band) = entity.get::<BandId>() {
                    out.camps.insert(*band, (cohort.faction, at));
                    let row = entity
                        .get::<LaborAllocation>()
                        .map_or(0, |a| a.workers_on(&LaborTarget::Warrior));
                    out.rows.insert(*band, row);
                }
            } else if let Some(Expedition {
                mission: ExpeditionMission::Attack { unit, .. },
                ..
            }) = entity.get::<Expedition>()
            {
                out.parties.insert(*unit, at);
            }
        }
        out.time_walks(
            world
                .get_resource::<crate::resources::SimulationTick>()
                .map_or(0, |tick| tick.0),
            world.get_resource::<crate::resources::SimulationConfig>(),
            world.get_resource::<crate::labor_config::LaborConfigHandle>(),
        );
        out
    }

    /// Time station walks off the camps already read.
    pub fn time_walks(
        &mut self,
        tick: u64,
        sim: Option<&crate::resources::SimulationConfig>,
        labor: Option<&crate::labor_config::LaborConfigHandle>,
    ) {
        self.walks = StationPlan {
            tick,
            tiles: self
                .camps
                .iter()
                .map(|(band, (_, at))| (*band, *at))
                .collect(),
            grid_width: sim.map_or(0, |sim| sim.grid_size.x),
            wrap: sim.is_some_and(|sim| sim.map_topology.wrap_horizontal),
            tiles_per_turn: labor.map_or(1, |handle| handle.get().band_move_tiles_per_turn),
            headquarters_people: Vec::new(),
        };
    }

    /// **The hex a unit is at**: its headquarters for a unit that has one, else its party's while
    /// away, its walk's position while walking, its station camp at home.
    pub fn unit_tile(&self, oob: &OrderOfBattle, unit: UnitId) -> Option<UVec2> {
        let found = oob.get(unit)?;
        if let Some(headquarters) = &found.headquarters {
            return Some(headquarters.tile);
        }
        if found.is_away() {
            return self.parties.get(&unit).copied();
        }
        if let Some(walk) = found.station_walk {
            return self.walks.walk_position(&walk);
        }
        found
            .station_or_home()
            .and_then(|band| self.camps.get(&band))
            .map(|(_, at)| *at)
    }

    /// Whether `tile` is a camp of `faction`.
    pub fn is_camp_of(&self, faction: FactionId, tile: UVec2) -> bool {
        self.camps
            .values()
            .any(|(people, at)| *people == faction && *at == tile)
    }

    /// The headquarters people `unit` holds: its share of its home band's levy row.
    pub fn headquarters_people(&self, oob: &OrderOfBattle, unit: UnitId) -> u32 {
        oob.headquarters_people(unit, &self.rows)
    }

    /// **The soldiers each unit has standing**: the Squads' deal of the levy rows (headquarters
    /// people left out) and the away parties.
    pub fn soldier_actuals(&self, oob: &OrderOfBattle) -> BTreeMap<UnitId, u32> {
        let rows: BTreeMap<BandId, u32> = self
            .rows
            .iter()
            .map(|(band, row)| (*band, oob.soldier_row(*band, *row)))
            .collect();
        oob.squad_actuals(&rows)
    }
}

/// **Everything help is read from**, for one moment.
pub struct CommandView<'a> {
    pub config: &'a CommandConfig,
    pub oob: &'a OrderOfBattle,
    pub registry: &'a LeaderRegistry,
    pub standing: Standing,
    pub guards: BTreeMap<TribeId, GuardHome>,
    /// The share of each kept built road each people is given.
    pub roads: BTreeMap<FactionId, BTreeMap<(u32, u32), f32>>,
    /// The medium each people's word travels by.
    pub media: BTreeMap<FactionId, CommandMedium>,
    pub grid: WordGrid,
    /// Units whose leader died in a battle still under way.
    pub shaken: BTreeSet<UnitId>,
    leaders_by_unit: BTreeMap<UnitId, LeaderId>,
    /// The units directly under each headquarters that have a soldier standing.
    loads: BTreeMap<UnitId, u32>,
    /// Each unit's standing soldiers.
    actuals: BTreeMap<UnitId, u32>,
    /// Word distances per headquarters, walked once.
    walked: RefCell<BTreeMap<UnitId, HexDistances>>,
}

/// Word distance to each hex walked.
type HexDistances = BTreeMap<(u32, u32), f32>;

/// The parts of a view that come from resources.
pub struct ViewParts<'a> {
    pub config: &'a CommandConfig,
    pub oob: &'a OrderOfBattle,
    pub registry: &'a LeaderRegistry,
    pub tribes: Option<&'a TribeRegistry>,
    pub cities: Option<&'a CityRegistry>,
    pub roads: Option<&'a RoadRegistry>,
    pub treaties: Option<&'a crate::treaties::Treaties>,
    pub foreign: ForeignRoads,
    pub progress: Option<&'a DiscoveryProgressLedger>,
    /// The ledger bar a medium's knowledge is held at.
    pub knowledge_threshold: f32,
    pub grid: WordGrid,
}

impl<'a> CommandView<'a> {
    pub fn new(parts: ViewParts<'a>, standing: Standing, shaken: BTreeSet<UnitId>) -> Self {
        let ViewParts {
            config,
            oob,
            registry,
            tribes,
            cities,
            roads,
            treaties,
            foreign,
            progress,
            knowledge_threshold,
            grid,
        } = parts;
        let guards = tribes
            .map(|tribes| {
                tribes
                    .iter()
                    .map(|tribe| {
                        (
                            tribe.id,
                            GuardHome {
                                bands: tribe.members.clone(),
                                city: cities
                                    .and_then(|cities| cities.city_of_tribe(tribe.id))
                                    .map(|city| city.id),
                            },
                        )
                    })
                    .collect()
            })
            .unwrap_or_default();
        let leaders_by_unit: BTreeMap<UnitId, LeaderId> = registry
            .iter()
            .filter_map(|leader| match leader.post {
                Some(LeaderPost::Unit(unit)) => Some((unit, leader.id)),
                _ => None,
            })
            .collect();
        let peoples: BTreeSet<FactionId> = oob.units.values().map(|unit| unit.faction).collect();
        let media = peoples
            .iter()
            .filter_map(|people| {
                let best = config
                    .media
                    .iter()
                    .filter(|medium| {
                        medium.knowledge.as_deref().is_none_or(|lesson| {
                            progress.is_some_and(|ledger| {
                                knows_lesson(ledger, *people, lesson, knowledge_threshold)
                            })
                        })
                    })
                    .max_by(|a, b| a.range_multiplier.total_cmp(&b.range_multiplier))?;
                Some((*people, best.clone()))
            })
            .collect();
        // Roads are only walked for a people with a leader at some headquarters.
        let walking: BTreeSet<FactionId> = leaders_by_unit
            .keys()
            .filter_map(|unit| oob.get(*unit))
            .filter(|unit| unit.headquarters.is_some())
            .map(|unit| unit.faction)
            .collect();
        let roads = roads
            .map(|registry| {
                walking
                    .iter()
                    .map(|people| {
                        let access = crate::routes::RoadAccess {
                            walker: Walker {
                                people: *people,
                                treaties,
                            },
                            foreign,
                        };
                        let shares = registry
                            .iter()
                            .filter(|(_, road)| {
                                road.is_built() && road.keeper.is_some() && road.keeping_is_met()
                            })
                            .filter_map(|(tile, road)| {
                                let full = road.payoff().holds_link_to_tiles;
                                (full > 0).then(|| {
                                    let given = road_reach_for(road, &access);
                                    ((tile.x, tile.y), given as f32 / full as f32)
                                })
                            })
                            .collect();
                        (*people, shares)
                    })
                    .collect()
            })
            .unwrap_or_default();
        let actuals = standing.soldier_actuals(oob);
        let mut loads: BTreeMap<UnitId, u32> = BTreeMap::new();
        for unit in oob.units.values() {
            let Some(parent) = unit.parent else { continue };
            if oob.get(parent).is_some_and(|p| p.headquarters.is_some())
                && oob.soldiers_of(unit.id, &actuals) > 0
            {
                *loads.entry(parent).or_default() += 1;
            }
        }
        Self {
            config,
            oob,
            registry,
            standing,
            guards,
            roads,
            media,
            grid,
            shaken,
            leaders_by_unit,
            loads,
            actuals,
            walked: RefCell::default(),
        }
    }

    /// The leader of `unit`.
    pub fn leader_of(&self, unit: UnitId) -> Option<&'a Leader> {
        self.leaders_by_unit
            .get(&unit)
            .and_then(|id| self.registry.get(*id))
    }

    fn medium_multiplier(&self, faction: FactionId) -> f32 {
        self.media
            .get(&faction)
            .map_or(1.0, |medium| medium.range_multiplier)
    }

    /// The word a people's medium is called.
    pub fn medium_word(&self, faction: FactionId) -> String {
        self.media
            .get(&faction)
            .map_or_else(String::new, |medium| medium.word.clone())
    }

    /// **The command range of `unit`'s headquarters** under `leader` (`None` = no leader).
    pub fn range_of(&self, unit: UnitId, leader: Option<&Leader>) -> u32 {
        let Some(found) = self.oob.get(unit) else {
            return 0;
        };
        command_range(
            self.config,
            found.level,
            leader.map_or(0, |l| self.config.gifts(&l.deeds).whole_range_hexes()),
            self.medium_multiplier(found.faction),
        )
    }

    /// The units directly under the headquarters of `unit` with a soldier standing.
    pub fn headquarters_load(&self, unit: UnitId) -> u32 {
        self.loads.get(&unit).copied().unwrap_or(0)
    }

    /// **How many units the headquarters of `unit` handles** under `leader` (`None` = nobody);
    /// `0` for a unit with no headquarters.
    pub fn headquarters_limit(&self, unit: UnitId, leader: Option<&Leader>) -> u32 {
        if self.oob.get(unit).is_none_or(|u| u.headquarters.is_none()) {
            return 0;
        }
        self.config.headquarters_units
            + leader.map_or(0, |l| self.config.gifts(&l.deeds).whole_units())
    }

    /// The share of what `leader` sends down from the headquarters of `unit` that arrives, past
    /// the units it handles.
    fn headquarters_factor(&self, unit: UnitId, leader: &Leader) -> f32 {
        over_load_factor(
            f64::from(self.headquarters_limit(unit, Some(leader))),
            f64::from(self.headquarters_load(unit)),
            f64::from(self.config.over_units_share),
        ) as f32
    }

    /// The word distances from `from` for `faction`, out to where help from `range` is gone.
    pub fn distances_from(
        &self,
        faction: FactionId,
        from: UVec2,
        range: u32,
    ) -> BTreeMap<(u32, u32), f32> {
        let empty = BTreeMap::new();
        word_distances(
            self.config,
            self.grid,
            self.roads.get(&faction).unwrap_or(&empty),
            from,
            range as f32 * self.config.range_fade_multiple,
        )
    }

    /// **How much of the help of the headquarters of `unit` reaches `target`** (0 while it has no
    /// people).
    pub fn headquarters_reach(&self, unit: UnitId, leader: &Leader, target: UnitId) -> f32 {
        if self.standing.headquarters_people(self.oob, unit) == 0 {
            return 0.0;
        }
        let (Some(found), Some(at)) = (
            self.oob.get(unit),
            self.standing.unit_tile(self.oob, target),
        ) else {
            return 0.0;
        };
        let Some(from) = found.headquarters.as_ref().map(|h| h.tile) else {
            return 0.0;
        };
        let range = self.range_of(unit, Some(leader));
        let mut walked = self.walked.borrow_mut();
        let distances = walked
            .entry(unit)
            .or_insert_with(|| self.distances_from(found.faction, from, range));
        distances
            .get(&(at.x, at.y))
            .map_or(0.0, |d| reach_factor(self.config, *d, range))
    }

    /// **Whether a leader posted to `post` is at home**: earned in that unit, below it or above it
    /// in its own chain, or by the tribe, city or band the guard serves.
    pub fn at_home(&self, leader: &Leader, post: UnitId) -> bool {
        let guard = self
            .oob
            .guard_above(post)
            .and_then(|id| self.oob.get(id))
            .and_then(|unit| unit.tribe);
        let home = guard.and_then(|tribe| self.guards.get(&tribe));
        match leader.home {
            LeaderHome::Unit(earned) => {
                self.oob.is_within(earned, post) || self.oob.is_within(post, earned)
            }
            LeaderHome::Tribe(tribe) => guard == Some(tribe),
            LeaderHome::City(city) => home.is_some_and(|h| h.city == Some(city)),
            LeaderHome::Band(band) => home.is_some_and(|h| h.bands.contains(&band)),
        }
    }

    /// **Every leader helping a soldier-holding unit**: its own, then each above it below the root,
    /// nearest first.
    pub fn helpers_of(&self, unit: UnitId) -> Vec<Helper> {
        let mut out = Vec::new();
        let Some(found) = self.oob.get(unit).filter(|u| u.holds_soldiers()) else {
            return out;
        };
        let mut at = Some(found);
        while let Some(node) = at.filter(|n| n.kind != UnitKind::Root) {
            if let Some(leader) = self.leader_of(node.id) {
                let (reach, factor) = if node.id == unit {
                    (OWN_REACH, 1.0)
                } else {
                    (
                        self.headquarters_reach(node.id, leader, unit),
                        self.headquarters_factor(node.id, leader),
                    )
                };
                let mut lead = Lead::default();
                add_lead(
                    &mut lead,
                    lead_from(
                        self.config,
                        leader,
                        self.at_home(leader, node.id),
                        node.level.saturating_sub(found.level),
                        reach,
                    ),
                    factor,
                );
                out.push(Helper {
                    unit: node.id,
                    leader: leader.id,
                    lead,
                    reach: HelpReach::of(reach),
                });
            }
            at = node.parent.and_then(|id| self.oob.get(id));
        }
        out
    }

    /// **Every leader above a headquarters and how much of their help gets to its hex**, nearest
    /// first. Nobody fights at a headquarters, so this is where it stands and adds to no battle.
    pub fn leaders_over(&self, headquarters: UnitId) -> Vec<(UnitId, LeaderId, HelpReach)> {
        let mut out = Vec::new();
        let mut above = self.oob.get(headquarters).and_then(|unit| unit.parent);
        while let Some(node) = above
            .and_then(|id| self.oob.get(id))
            .filter(|n| n.kind != UnitKind::Root)
        {
            if let Some(leader) = self.leader_of(node.id) {
                let reach = self.headquarters_reach(node.id, leader, headquarters);
                out.push((node.id, leader.id, HelpReach::of(reach)));
            }
            above = node.parent;
        }
        out
    }

    /// **What `unit` fights at above its own skill**: what every leader over it sends; a shaken
    /// unit loses its own leader's part and has `shaken_penalty` off its general help.
    pub fn lead_of(&self, unit: UnitId) -> Lead {
        let shaken = self.shaken.contains(&unit);
        let mut lead = Lead::default();
        for helper in self.helpers_of(unit) {
            if !(shaken && helper.unit == unit) {
                add_lead(&mut lead, helper.lead, 1.0);
            }
        }
        if shaken {
            lead.both -= self.config.shaken_penalty;
        }
        lead
    }

    /// **What `unit`'s break point is raised by**: its own lead's, and for a unit made of others
    /// the soldier-weighted mean over the soldier units under it.
    pub fn hold_of(&self, unit: UnitId) -> f32 {
        if self.oob.get(unit).is_some_and(|u| u.holds_soldiers()) {
            return self.lead_of(unit).hold;
        }
        let under: Vec<(UnitId, u32)> = self
            .oob
            .soldier_units_under(unit)
            .into_iter()
            .map(|id| (id, self.actuals.get(&id).copied().unwrap_or(0)))
            .collect();
        Leads(
            under
                .iter()
                .map(|(id, _)| (*id, self.lead_of(*id)))
                .collect(),
        )
        .group(&under)
        .hold
    }

    /// **What `unit` would get from its leaders with `leader` in its own post** (`None` = nobody):
    /// everyone above it but `leader`, who can hold one post, plus `leader`'s own help.
    pub fn help_under(&self, unit: UnitId, leader: Option<&Leader>) -> f32 {
        let above: f32 = self
            .helpers_of(unit)
            .iter()
            .filter(|helper| {
                helper.unit != unit && leader.is_none_or(|leader| leader.id != helper.leader)
            })
            .map(|helper| helper.lead.both)
            .sum();
        above
            + leader.map_or(0.0, |leader| {
                let (military, other) = experience_split(leader);
                help_of(
                    self.config,
                    military,
                    other,
                    self.at_home(leader, unit),
                    0,
                    OWN_REACH,
                )
            })
    }

    /// Every soldier-holding unit's lead, taken from where everyone stands now.
    pub fn leads(&self) -> Leads {
        Leads(
            self.oob
                .units
                .values()
                .filter(|unit| unit.holds_soldiers())
                .map(|unit| (unit.id, self.lead_of(unit.id)))
                .filter(|(_, lead)| *lead != Lead::default())
                .collect(),
        )
    }
}

/// **What each unit fights at above its skill this turn**; a unit not listed reads nothing.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Leads(pub BTreeMap<UnitId, Lead>);

impl Leads {
    pub fn unit(&self, unit: UnitId) -> Lead {
        self.0.get(&unit).copied().unwrap_or_default()
    }

    /// **A pooled group's lead**: the soldier-weighted mean of each share over its units (nothing
    /// with none).
    pub fn group(&self, units: &[(UnitId, u32)]) -> Lead {
        let total: u32 = units.iter().map(|(_, heads)| *heads).sum();
        let mut mean = Lead::default();
        if total == 0 {
            return mean;
        }
        for (unit, heads) in units {
            add_lead(&mut mean, self.unit(*unit), *heads as f32 / total as f32);
        }
        mean
    }
}

/// The resources a view is built from, for a system.
#[derive(bevy::ecs::system::SystemParam)]
pub struct CommandReads<'w> {
    config: Option<bevy::prelude::Res<'w, CommandConfigHandle>>,
    registry: Option<bevy::prelude::Res<'w, LeaderRegistry>>,
    tribes: Option<bevy::prelude::Res<'w, TribeRegistry>>,
    cities: Option<bevy::prelude::Res<'w, CityRegistry>>,
    roads: Option<bevy::prelude::Res<'w, RoadRegistry>>,
    treaties: Option<bevy::prelude::Res<'w, crate::treaties::Treaties>>,
    diplomacy: Option<bevy::prelude::Res<'w, crate::diplomacy_config::DiplomacyConfigHandle>>,
    ladder: Option<bevy::prelude::Res<'w, LadderConfigHandle>>,
    progress: Option<bevy::prelude::Res<'w, DiscoveryProgressLedger>>,
}

impl CommandReads<'_> {
    /// Every unit's lead for this turn; nothing where no unit has a leader and none is shaken.
    pub fn leads(
        &self,
        oob: &OrderOfBattle,
        grid: WordGrid,
        standing: Standing,
        shaken: BTreeSet<UnitId>,
    ) -> Leads {
        let (Some(registry), Some(ladder)) = (self.registry.as_deref(), self.ladder.as_deref())
        else {
            return Leads::default();
        };
        let led = registry
            .iter()
            .any(|leader| matches!(leader.post, Some(LeaderPost::Unit(_))));
        if !led && shaken.is_empty() {
            return Leads::default();
        }
        let config = self
            .config
            .as_deref()
            .map_or_else(CommandConfig::builtin, CommandConfigHandle::get);
        let ladder = ladder.get();
        let parts = ViewParts {
            config: &config,
            oob,
            registry,
            tribes: self.tribes.as_deref(),
            cities: self.cities.as_deref(),
            roads: self.roads.as_deref(),
            treaties: self.treaties.as_deref(),
            foreign: crate::routes::foreign_roads(self.diplomacy.as_deref(), &ladder),
            progress: self.progress.as_deref(),
            knowledge_threshold: ladder.knowledge.completion_threshold,
            grid,
        };
        CommandView::new(parts, standing, shaken).leads()
    }
}

/// The units shaken in any battle still under way.
pub fn shaken_units(battles: Option<&crate::battle::Battles>) -> BTreeSet<UnitId> {
    battles
        .into_iter()
        .flat_map(|battles| battles.by_id.values())
        .filter(|battle| battle.outcome.is_none())
        .flat_map(|battle| battle.shaken.iter().copied())
        .collect()
}

/// **The view of a world as it stands** (commands, the query, the wire's tests). `None` for a world
/// with no army or leaders.
pub fn view_of_world<'w>(world: &'w World, config: &'w CommandConfig) -> Option<CommandView<'w>> {
    let ladder = world.get_resource::<LadderConfigHandle>()?.get();
    let sim = world.get_resource::<crate::resources::SimulationConfig>()?;
    let parts = ViewParts {
        config,
        oob: world.get_resource::<OrderOfBattle>()?,
        registry: world.get_resource::<LeaderRegistry>()?,
        tribes: world.get_resource::<TribeRegistry>(),
        cities: world.get_resource::<CityRegistry>(),
        roads: world.get_resource::<RoadRegistry>(),
        treaties: world.get_resource::<crate::treaties::Treaties>(),
        foreign: crate::routes::foreign_roads(
            world.get_resource::<crate::diplomacy_config::DiplomacyConfigHandle>(),
            &ladder,
        ),
        progress: world.get_resource::<DiscoveryProgressLedger>(),
        knowledge_threshold: ladder.knowledge.completion_threshold,
        grid: WordGrid {
            width: sim.grid_size.x,
            height: sim.grid_size.y,
            wrap: sim.map_topology.wrap_horizontal,
        },
    };
    let shaken = shaken_units(world.get_resource::<crate::battle::Battles>());
    Some(CommandView::new(parts, Standing::of_world(world), shaken))
}

/// The command config of a world (the builtin where none is installed).
pub fn config_of_world(world: &World) -> std::sync::Arc<CommandConfig> {
    world
        .get_resource::<CommandConfigHandle>()
        .map_or_else(CommandConfig::builtin, CommandConfigHandle::get)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_range_grows_by_level_statistics_and_medium() {
        let config = CommandConfig::default();
        let by_level: Vec<u32> = (1..=7)
            .map(|level| command_range(&config, level, 0, 1.0))
            .collect();
        assert_eq!(by_level, vec![3, 5, 7, 10, 15, 23, 34]);
        assert_eq!(command_range(&config, 1, 2, 1.0), 5);
        assert_eq!(command_range(&config, 1, 0, 2.0), 6);
    }

    #[test]
    fn help_is_whole_within_the_range_half_at_one_and_a_half_and_gone_at_twice() {
        let config = CommandConfig::default();
        assert_eq!(reach_factor(&config, 10.0, 10), 1.0);
        assert_eq!(reach_factor(&config, 15.0, 10), 0.5);
        assert_eq!(reach_factor(&config, 20.0, 10), 0.0);
    }

    #[test]
    fn a_road_stretches_the_range_along_itself_and_nowhere_else() {
        let config = CommandConfig::default();
        let grid = WordGrid {
            width: 30,
            height: 10,
            wrap: false,
        };
        let from = UVec2::new(2, 4);
        let roads: BTreeMap<(u32, u32), f32> = (2..=20).map(|x| ((x, 4), 1.0)).collect();
        let distances = word_distances(&config, grid, &roads, from, 6.0);
        assert_eq!(distances.get(&(14, 4)), Some(&6.0), "12 road hexes cost 6");
        let open = word_distances(&config, grid, &BTreeMap::new(), from, 6.0);
        assert!(!open.contains_key(&(14, 4)));
        assert_eq!(open.get(&(8, 4)), Some(&6.0));
    }
}
