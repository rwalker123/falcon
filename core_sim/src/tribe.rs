//! **A tribe is earned.** Every pair of bands that are *local* to one another (one people, one
//! belief-anchor tile, and a live connection tie in BOTH directions -- far kin in touch are local,
//! the supply network plays no part) has a **points bank**. While the pair is
//! local and at least one of the two bands has a leader, the bank fills each turn by the pair's
//! **rate**: the weighted sum of seven inputs in `[0, 1]` ([`CloseInputs`], [`points_per_turn`]) --
//! shared origin, culture likeness, the connection tie, belief on the shared urn, a kept monument on
//! it, acting as a tribe, and the pull of a settlement (a tribe at village stage or above). With no leader on either side the bank holds, so nothing counts toward
//! a tribe before a leader exists. A bank fades while the pair is not local. A pair is *close* when
//! its bank reaches `leadership_config.json -> tribe_score_threshold`. A tribe-candidate is a
//! connected component of close pairs within one (people, anchor) set, of [`MIN_TRIBE_BANDS`] or more
//! bands, at least one of which has a chief of its own.
//!
//! The [`TribeRegistry`] keeps a tribe's identity across turns (see [`resolve_matches`]), keeps it
//! led (a leader of its own, or a member band's leader acting until one is chosen; `crate::leaders`),
//! and tells the player when a tribe forms, gains or loses a band, or dissolves.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    belief::BeliefRegistry,
    belief_config::{BeliefConfig, BeliefConfigHandle},
    city::CityRegistry,
    components::{BandId, BandName, PopulationCohort, ResidentBand},
    components::{LaborAllocation, SourcePriority},
    connections::{ConnectionKey, ConnectionLedger, Sighting},
    culture::{max_axis_gap, CultureLayer, CultureManager, CultureOwner, CULTURE_TRAIT_SPAN},
    ladder_ids::{BranchId, RungId},
    leaders::{
        self, LeaderHome, LeaderId, LeaderParams, LeaderPost, LeaderRegistry, LeaderSpecialty,
        NewLeader,
    },
    leadership::{leader_threshold, BandLeader, BandLeadership, KindBank, LeaderKind},
    leadership_config::{LeadershipConfig, LeadershipConfigHandle},
    orders::FactionId,
    resources::{CommandEventEntry, CommandEventKind, CommandEventLog, SimulationTick},
    settlement::SettlementStages,
    settlement_stage_config::{SettlementStageConfig, SettlementStageConfigHandle},
    systems::band_label,
    tile_improvement::TileImprovementRegistry,
    tribe_names::{tribe_label, TribeNameAllocator, TribeNaming},
    wellbeing_config::WellbeingConfigHandle,
};

/// How many bands make "several": the definition of a tribe, not a tuning lever.
pub const MIN_TRIBE_BANDS: usize = 2;

/// **Does this people have a tribe, or a city?** The one predicate everything asks before a people may
/// talk about a place or make a treaty (#844). A city counts on its own, because a lone chiefed band
/// can found one with no tribe behind it (`City::tribe` is `None`).
pub fn has_tribe(world: &World, faction: FactionId) -> bool {
    has_tribe_or_city(
        world.get_resource::<TribeRegistry>(),
        world.get_resource::<CityRegistry>(),
        faction,
    )
}

/// [`has_tribe`] over the two registries, for a system that holds them as resources. An absent
/// registry holds nothing.
pub(crate) fn has_tribe_or_city(
    tribes: Option<&TribeRegistry>,
    cities: Option<&CityRegistry>,
    faction: FactionId,
) -> bool {
    tribes.is_some_and(|registry| registry.has_tribe(faction))
        || cities.is_some_and(|registry| registry.iter().any(|city| city.faction == faction))
}

/// The full width of a culture trait axis (`-span..=span`): the denominator that turns the one
/// culture-distance metric ([`max_axis_gap`]) into a likeness in `[0, 1]`.
const CULTURE_AXIS_RANGE: f32 = 2.0 * CULTURE_TRAIT_SPAN;

/// A tribe's durable identity. Allocated from [`TribeRegistry`]; never reused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct TribeId(pub u64);

/// The first id a formed tribe takes. `0` is the wire's "in no tribe" (`tribeId`), so it names none.
pub const FIRST_TRIBE_ID: u64 = 1;

/// What kind of leadership a tribe follows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TribeLeaderKind {
    /// One person, where the seat band follows a chief.
    ParamountChief,
    /// Where the seat band follows an elders' council; the named person is its speaker.
    CouncilOfChiefs,
}

impl TribeLeaderKind {
    /// The tribe-level kind a band's own leader kind is promoted to.
    pub fn promoted_from(kind: LeaderKind) -> Self {
        match kind {
            LeaderKind::Chief => TribeLeaderKind::ParamountChief,
            LeaderKind::ElderCouncil => TribeLeaderKind::CouncilOfChiefs,
        }
    }

    /// The band-level kind this one is the promotion of.
    pub fn band_kind(self) -> LeaderKind {
        match self {
            TribeLeaderKind::ParamountChief => LeaderKind::Chief,
            TribeLeaderKind::CouncilOfChiefs => LeaderKind::ElderCouncil,
        }
    }

    pub fn is_council(self) -> bool {
        matches!(self, TribeLeaderKind::CouncilOfChiefs)
    }

    /// The `kind=` token a feed line carries.
    pub fn as_str(self) -> &'static str {
        match self {
            TribeLeaderKind::ParamountChief => "paramount_chief",
            TribeLeaderKind::CouncilOfChiefs => "council_of_chiefs",
        }
    }
}

/// The tribe's view of who leads it. Written only by `crate::leaders`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TribeLeader {
    pub id: LeaderId,
    pub name: String,
    /// Fixed from the seat band's kind when the tribe forms.
    pub kind: TribeLeaderKind,
    /// The turn this person took the post, or began acting.
    pub since_turn: u64,
    /// A member band's leader standing in until one is chosen; they keep their band's post.
    pub acting: bool,
}

/// **How much of a member band's free hands the tribe may levy**: the ceiling the tribe leader
/// sets (`tribe_levy`). The share each level takes is `leadership_config.json` -> `levy_share_*`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum LevyCeiling {
    /// The tribe takes nothing from its bands.
    None,
    Low,
    #[default]
    Normal,
    High,
}

impl LevyCeiling {
    /// The share of a band's free hands this ceiling allows (`None` = 0).
    pub fn share(self, config: &LeadershipConfig) -> f64 {
        match self {
            LevyCeiling::None => NO_LEVY_SHARE,
            LevyCeiling::Low => config.levy_share_low,
            LevyCeiling::Normal => config.levy_share_normal,
            LevyCeiling::High => config.levy_share_high,
        }
    }

    /// The command token.
    pub fn token(self) -> &'static str {
        match self {
            LevyCeiling::None => "none",
            LevyCeiling::Low => "low",
            LevyCeiling::Normal => "normal",
            LevyCeiling::High => "high",
        }
    }

    /// Parse a command token (`none`, `low`, `normal`, `high`).
    pub fn parse(token: &str) -> Option<Self> {
        match token {
            "none" => Some(LevyCeiling::None),
            "low" => Some(LevyCeiling::Low),
            "normal" => Some(LevyCeiling::Normal),
            "high" => Some(LevyCeiling::High),
            _ => None,
        }
    }

    /// The wire code beside `sim_schema::TRIBE_LEVY_*` (0 is "not in a tribe").
    pub fn wire_code(self) -> u8 {
        match self {
            LevyCeiling::None => sim_schema::TRIBE_LEVY_NONE,
            LevyCeiling::Low => sim_schema::TRIBE_LEVY_LOW,
            LevyCeiling::Normal => sim_schema::TRIBE_LEVY_NORMAL,
            LevyCeiling::High => sim_schema::TRIBE_LEVY_HIGH,
        }
    }
}

/// The share a `none` ceiling takes.
const NO_LEVY_SHARE: f64 = 0.0;

/// **A WORK THE TRIBE OWNS**: a tile improvement (a tile-kind branch) the tribe wants kept and,
/// with a `target_rung`, built. The tribe pass turns it into levy rows on member band lists.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TribeWork {
    pub tile: UVec2,
    pub branch: BranchId,
    /// The rung the tribe wants it raised to; `None` keeps what stands.
    pub target_rung: Option<RungId>,
    pub priority: SourcePriority,
}

impl TribeWork {
    /// Whether two works name one site.
    pub fn same_site(&self, tile: UVec2, branch: BranchId) -> bool {
        self.tile == tile && self.branch == branch
    }
}

/// One tribe.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Tribe {
    pub id: TribeId,
    pub faction: FactionId,
    /// "<its own name> tribe" (`crate::tribe_names`): minted at formation, changed only by
    /// `tribe_rename`, or taken from the city its bands are wards of.
    pub name: String,
    pub members: BTreeSet<BandId>,
    /// The member band the tribe is led from.
    pub seat: BandId,
    pub leader: TribeLeader,
    /// The tribe's own leadership bank, filled by finished tribe works.
    pub practice: f64,
    /// Civic leaders the tribe's bank has paid for.
    pub leaders_earned: u32,
    /// The bank of every other kind the tribe earns, filled by what its bands park for it.
    pub banks: BTreeMap<LeaderSpecialty, KindBank>,
    /// The settled leader's own Civic help, which widens the tribe's reach (`crate::leader_work`).
    pub civic_help: f64,
    pub since_turn: u64,
    /// The works the tribe owns, in the order they were added.
    pub works: Vec<TribeWork>,
    /// The most of a member's free hands the tribe may levy.
    pub levy: LevyCeiling,
    /// The tribe's one scouting range, in tiles past the local range; every member's Scout row
    /// carries it and each band scouts its own stretch of the tribe's edge.
    pub scouting_range: u32,
    /// The bands whose levy row for each work (index-aligned with `works`) fell short of the work's
    /// want when last staffed: the overflow the next pass hands to the next nearest member. Derived
    /// by the labor pass's own readings, kept so the pass is one turn behind.
    pub carriers: Vec<Vec<LevyCarrier>>,
}

/// A member band carrying a levy row for one work this turn, and what the work asked of it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct LevyCarrier {
    pub band: BandId,
    /// The Max this carrier's row carries (`None`: the nearest member, uncapped).
    pub max: Option<u32>,
    /// The heads on this carrier's row as the last staffing left them.
    pub workers: u32,
}

impl Tribe {
    /// The points banked toward the tribe's next leader of `specialty`.
    pub fn practice_of(&self, specialty: LeaderSpecialty) -> f64 {
        match specialty {
            LeaderSpecialty::Civic => self.practice,
            _ => self.banks.get(&specialty).map_or(0.0, |bank| bank.practice),
        }
    }

    /// The leaders of `specialty` the tribe has earned.
    pub fn earned_of(&self, specialty: LeaderSpecialty) -> u32 {
        match specialty {
            LeaderSpecialty::Civic => self.leaders_earned,
            _ => self.banks.get(&specialty).map_or(0, |bank| bank.earned),
        }
    }

    fn bank_points(&mut self, specialty: LeaderSpecialty, points: f64) {
        match specialty {
            LeaderSpecialty::Civic => self.practice += points,
            _ => self.banks.entry(specialty).or_default().practice += points,
        }
    }

    /// Pay for the next leader of `specialty` when its bank covers it.
    fn pay_for(&mut self, config: &LeadershipConfig, specialty: LeaderSpecialty) -> Option<f64> {
        match specialty {
            LeaderSpecialty::Civic => {
                let price = leader_threshold(config, self.leaders_earned);
                (self.practice >= price).then(|| {
                    self.practice -= price;
                    self.leaders_earned += 1;
                    price
                })
            }
            _ => self.banks.get_mut(&specialty)?.pay(config),
        }
    }
}

/// An unordered pair of bands, lower id first: the key a points bank is kept under.
pub type BandPair = (BandId, BandId);

fn band_pair(a: BandId, b: BandId) -> BandPair {
    if a <= b {
        (a, b)
    } else {
        (b, a)
    }
}

/// Why a band is or is not in reach of a tribe this turn.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TribeStanding {
    /// In at least one local pair: same people, same anchor, a live two-way tie.
    Local,
    /// No belief anchor to share.
    NoUrn,
    /// Has an anchor and kin of its people on the same anchor, but holds no live two-way tie to
    /// any of them: the tie lapsed, or never formed.
    OutOfTouch,
    /// Has an anchor and no other band of its people on it.
    Alone,
}

/// **Every tribe, every pair's points bank, and how many tribes each people has formed.**
/// Checkpoint state: identity, the leader and the banks persist across turns and nothing
/// rebuilds them. Keyed by [`BandId`], never `Entity`.
#[derive(Resource, Default, Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TribeRegistry {
    tribes: BTreeMap<TribeId, Tribe>,
    /// Each pair's banked points in `(0, tribe_score_threshold]`: filled by the pair's rate while
    /// it is local and at least one of the two has a leader, held while it is local with none,
    /// faded while it is not local, never reset. A pair absent has none.
    points: BTreeMap<BandPair, f64>,
    next_id: u64,
    /// Cumulative formations per people, the total the Telling diffs into
    /// `tribes.formed_this_turn`.
    formed: BTreeMap<FactionId, u64>,
    /// This turn's scoring, rebuilt from scratch each turn: the inputs of every local pair. Kept
    /// here (checkpoint state) so a snapshot published right after a load still shows progress.
    scores: BTreeMap<BandPair, CloseInputs>,
    /// Each resident band's standing this turn, rebuilt each turn.
    standing: BTreeMap<BandId, TribeStanding>,
}

impl TribeRegistry {
    /// Every local pair `band` is in, as `(partner, inputs)`, partner id ascending.
    pub fn pairs_of(&self, band: BandId) -> impl Iterator<Item = (BandId, &CloseInputs)> {
        let mut found: Vec<(BandId, &CloseInputs)> = self
            .scores
            .iter()
            .filter_map(|(pair, score)| {
                if pair.0 == band {
                    Some((pair.1, score))
                } else if pair.1 == band {
                    Some((pair.0, score))
                } else {
                    None
                }
            })
            .collect();
        found.sort_by_key(|(partner, _)| *partner);
        found.into_iter()
    }

    /// The band's standing this turn, if it was resident when last scored.
    pub fn standing_of(&self, band: BandId) -> Option<TribeStanding> {
        self.standing.get(&band).copied()
    }

    pub fn iter(&self) -> impl Iterator<Item = &Tribe> {
        self.tribes.values()
    }

    pub fn get(&self, id: TribeId) -> Option<&Tribe> {
        self.tribes.get(&id)
    }

    pub fn len(&self) -> usize {
        self.tribes.len()
    }

    pub fn is_empty(&self) -> bool {
        self.tribes.is_empty()
    }

    /// Whether the registry holds a tribe of that people's. Cities are not asked here: a gate asks
    /// [`has_tribe`], which counts them.
    pub fn has_tribe(&self, faction: FactionId) -> bool {
        self.tribes.values().any(|tribe| tribe.faction == faction)
    }

    /// The tribe `band` belongs to, if any.
    pub fn tribe_of(&self, band: BandId) -> Option<&Tribe> {
        self.tribes.values().find(|t| t.members.contains(&band))
    }

    /// The tribe `band` belongs to, mutably.
    pub fn tribe_of_mut(&mut self, band: BandId) -> Option<&mut Tribe> {
        self.tribes.values_mut().find(|t| t.members.contains(&band))
    }

    pub fn get_mut(&mut self, id: TribeId) -> Option<&mut Tribe> {
        self.tribes.get_mut(&id)
    }

    /// Seat a tribe in the registry as it stands (a fixture's way to a formed tribe without the
    /// turns of points a real one earns). Allocates no id: the tribe brings its own.
    pub fn insert(&mut self, tribe: Tribe) {
        self.next_id = self.next_id.max(tribe.id.0 + 1);
        self.tribes.insert(tribe.id, tribe);
    }

    /// Whether two bands are members of one tribe.
    pub fn share_a_tribe(&self, a: BandId, b: BandId) -> bool {
        self.tribe_of(a)
            .is_some_and(|tribe| tribe.members.contains(&b))
    }

    /// The banked points of a pair of bands (`0.0` with none).
    pub fn points(&self, a: BandId, b: BandId) -> f64 {
        self.points.get(&band_pair(a, b)).copied().unwrap_or(0.0)
    }

    /// Every tribe `faction` has formed, cumulative.
    pub fn formed_by(&self, faction: FactionId) -> u64 {
        self.formed.get(&faction).copied().unwrap_or(0)
    }

    /// **Ids start at [`FIRST_TRIBE_ID`]**: the wire's `tribeId` reads `0` as "in no tribe", so a
    /// formed tribe must never be numbered `0` (the first tribe once was, and every client treated it
    /// as no tribe at all).
    fn allocate(&mut self) -> TribeId {
        let id = TribeId(self.next_id.max(FIRST_TRIBE_ID));
        self.next_id = id.0 + 1;
        id
    }
}

/// One set of bands of one people: a local bucket or a tribe candidate.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BandGroup {
    pub faction: FactionId,
    pub members: BTreeSet<BandId>,
}

impl BandGroup {
    fn lowest(&self) -> Option<BandId> {
        self.members.iter().next().copied()
    }
}

/// **Match last turn's tribes to this turn's groups**, returning `tribe -> index into groups`.
/// A tribe absent from the result dissolves; a group no tribe maps to forms a new tribe.
///
/// 1. Each tribe (ascending id) picks its best group of its own people: the one holding the most
///    of its previous members; ties go to the group whose lowest band id is lowest. A tribe none
///    of whose members is in any group has no pick.
/// 2. Where several tribes picked one group, the one with more previous members in it keeps it
///    (ties to the lower tribe id). The losers dissolve -- they do not try a second group.
///
/// `keepers` names, for a tribe a city stands on, the band (the city's seat) whose group the tribe
/// keeps **whatever the member counts** (#865): the city's side keeps the id when the tribe splits.
pub fn resolve_matches(
    tribes: &BTreeMap<TribeId, Tribe>,
    groups: &[BandGroup],
    keepers: &BTreeMap<TribeId, BandId>,
) -> BTreeMap<TribeId, usize> {
    // group index -> (overlap, tribe) of the best claimant so far.
    let mut winner: BTreeMap<usize, (usize, TribeId)> = BTreeMap::new();
    for (id, tribe) in tribes {
        let best = groups
            .iter()
            .enumerate()
            .filter(|(_, g)| g.faction == tribe.faction)
            .map(|(index, g)| {
                // The city's seat's group outranks every other claim on it.
                let kept = keepers.get(id).is_some_and(|seat| g.members.contains(seat));
                let overlap = if kept {
                    usize::MAX
                } else {
                    tribe.members.intersection(&g.members).count()
                };
                (overlap, index, g)
            })
            .filter(|(overlap, _, _)| *overlap > 0)
            .min_by_key(|(overlap, _, g)| (std::cmp::Reverse(*overlap), g.lowest()));
        let Some((overlap, index, _)) = best else {
            continue;
        };
        // Tribes arrive in ascending id, so on an equal overlap the earlier claimant stands.
        match winner.get(&index) {
            Some((held, _)) if *held >= overlap => {}
            _ => {
                winner.insert(index, (overlap, *id));
            }
        }
    }
    winner
        .into_iter()
        .map(|(index, (_, tribe))| (tribe, index))
        .collect()
}

/// The sets of bands that could be local to one another: same people, same belief-anchor tile. Only
/// sets of [`MIN_TRIBE_BANDS`] or more are returned. Whether two of a set are actually local also
/// takes a live two-way tie ([`local_pairs`]).
pub fn local_buckets(
    rows: impl IntoIterator<Item = (BandId, FactionId, Option<UVec2>)>,
) -> Vec<BandGroup> {
    let mut keyed: BTreeMap<(FactionId, (u32, u32)), BTreeSet<BandId>> = BTreeMap::new();
    for (band, faction, anchor) in rows {
        let Some(anchor) = anchor else { continue };
        keyed
            .entry((faction, (anchor.x, anchor.y)))
            .or_default()
            .insert(band);
    }
    keyed
        .into_iter()
        .filter(|(_, members)| members.len() >= MIN_TRIBE_BANDS)
        .map(|((faction, _), members)| BandGroup { faction, members })
        .collect()
}

/// Every unordered pair inside the buckets that `tied` holds a live two-way tie for: the pairs that
/// are local this turn.
fn local_pairs(buckets: &[BandGroup], tied: impl Fn(BandId, BandId) -> bool) -> BTreeSet<BandPair> {
    let mut pairs = BTreeSet::new();
    for bucket in buckets {
        let members: Vec<BandId> = bucket.members.iter().copied().collect();
        for (i, a) in members.iter().enumerate() {
            for b in &members[i + 1..] {
                if tied(*a, *b) {
                    pairs.insert((*a, *b));
                }
            }
        }
    }
    pairs
}

/// **This turn's tribe candidates**: within each bucket, the connected components of the close
/// pairs that hold [`MIN_TRIBE_BANDS`] or more bands, at least one of them chiefed.
pub fn close_groups(
    buckets: &[BandGroup],
    close: impl Fn(BandId, BandId) -> bool,
    chiefed: impl Fn(BandId) -> bool,
) -> Vec<BandGroup> {
    let mut groups = Vec::new();
    for bucket in buckets {
        let mut unvisited: BTreeSet<BandId> = bucket.members.clone();
        while let Some(&start) = unvisited.iter().next() {
            let mut component = BTreeSet::from([start]);
            let mut frontier = vec![start];
            unvisited.remove(&start);
            while let Some(band) = frontier.pop() {
                let linked: Vec<BandId> = unvisited
                    .iter()
                    .copied()
                    .filter(|other| close(band, *other))
                    .collect();
                for other in linked {
                    unvisited.remove(&other);
                    component.insert(other);
                    frontier.push(other);
                }
            }
            if component.len() >= MIN_TRIBE_BANDS && component.iter().any(|b| chiefed(*b)) {
                groups.push(BandGroup {
                    faction: bucket.faction,
                    members: component,
                });
            }
        }
    }
    groups
}

/// How alike two cultures are, in `[0, 1]` (1 identical, 0 opposite): one minus the one
/// culture-distance metric ([`max_axis_gap`], the largest per-axis gap) over the full axis range.
pub fn likeness(a: &CultureLayer, b: &CultureLayer) -> f64 {
    let gap = max_axis_gap(a.traits.values(), b.traits.values()).to_f32();
    f64::from((1.0 - gap / CULTURE_AXIS_RANGE).clamp(0.0, 1.0))
}

/// The seven inputs to a pair's points rate, each in `[0, 1]`.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct CloseInputs {
    /// 1 when the two bands' founding lines share an origin band, else 0.
    pub origin: f64,
    /// How alike their own culture layers are ([`likeness`]); 0 when either has no layer.
    pub likeness: f64,
    /// The stronger direction of the connection tie between them (`FULL_TIE` = 1).
    pub tie: f64,
    /// The anchor weight of the belief standing on their shared urn; 0 when not local.
    pub belief: f64,
    /// 1 while a monument stands kept on their shared urn ([`kept_monument`]), else 0.
    pub monument: f64,
    /// [`acting_as_a_tribe`].
    pub acting: f64,
    /// The pull of a settlement: the larger of the two bands' tribe stage readings
    /// ([`SettlementStageConfig::pull_strength`]), 0 for a band in no tribe or one below the pull
    /// stage.
    pub settlement: f64,
}

/// **A pair's points per turn**: the weighted sum of its inputs. The one pure place the weights are
/// applied, so the opening numbers can be pinned without a world.
pub fn points_per_turn(config: &LeadershipConfig, inputs: &CloseInputs) -> f64 {
    config.tribe_weight_origin * inputs.origin
        + config.tribe_weight_likeness * inputs.likeness
        + config.tribe_weight_tie * inputs.tie
        + config.tribe_weight_belief * inputs.belief
        + config.tribe_weight_monument * inputs.monument
        + config.tribe_weight_acting * inputs.acting
        + config.tribe_weight_settlement * inputs.settlement
}

/// What a tribe levied this turn against what it could have: the heads on its levy rows and its
/// members' tribe scouts, and the members' working hands.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct TribeLevyReading {
    pub levied: u32,
    pub pool: u32,
}

/// **The pull of a settlement on a pair** ([`CloseInputs::settlement`]): the larger of the two
/// bands' tribe-stage readings ([`SettlementStageConfig::pull_strength`], `0` below the pull stage),
/// `0` for a band in no tribe. Read off last turn's resolved stages. It only enters the rate, and a
/// pair banks only while one side has a leader, so it never starts a tribe on its own.
fn settlement_pull(
    registry: &TribeRegistry,
    settlements: &SettlementStages,
    config: &SettlementStageConfig,
    a: BandId,
    b: BandId,
) -> f64 {
    let pull = |band: BandId| {
        registry
            .tribe_of(band)
            .and_then(|tribe| settlements.of_tribe(tribe.id))
            .map_or(0.0, |stage| config.pull_strength(stage))
    };
    pull(a).max(pull(b))
}

/// The reading of "acting as a tribe" a pair earns from the levy its tribe raised, in `[0, 1]`:
/// `levied / (tribe_acting_full_share x pool)`, clamped. `None` is a pair not in one tribe (reads 0),
/// and so is a tribe with no hands.
pub fn acting_as_a_tribe(levy: Option<TribeLevyReading>, full_share: f64) -> f64 {
    let Some(levy) = levy else {
        return NOT_ACTING;
    };
    if levy.pool == 0 {
        return NOT_ACTING;
    }
    (f64::from(levy.levied) / (full_share * f64::from(levy.pool))).clamp(NOT_ACTING, FULL_ACTING)
}

/// The reading at full acting.
const FULL_ACTING: f64 = 1.0;

/// The reading while the tribe levies nothing.
const NOT_ACTING: f64 = 0.0;

/// Whether two bands' founding lines share an origin band: both descend from one starting band.
fn shares_origin(a: &BTreeSet<u64>, b: &BTreeSet<u64>) -> bool {
    a.intersection(b).next().is_some()
}

/// What the system reads of one resident band.
struct BandFacts {
    size: u32,
    name: String,
    /// The band's belief anchor tile.
    anchor: Option<UVec2>,
    /// The origin bands of the band's founding lines.
    origins: BTreeSet<u64>,
    /// The band's own leader, if it has accepted one.
    leader: Option<BandLeader>,
    /// The heads on the band's levy rows, and its scouts (counted only for a tribe member).
    levy_heads: u32,
    scout_heads: u32,
    /// The band's staffable pool.
    pool: u32,
    /// The range its Scout row carries (0 with no row).
    scouting_range: u32,
}

/// The largest of `bands` (most people; ties to the lowest id) among those still resident.
fn largest_band<'a>(
    bands: impl IntoIterator<Item = &'a BandId>,
    facts: &BTreeMap<BandId, BandFacts>,
) -> Option<BandId> {
    bands
        .into_iter()
        .filter_map(|band| facts.get(band).map(|f| (f.size, *band)))
        .min_by_key(|(size, band)| (std::cmp::Reverse(*size), *band))
        .map(|(_, band)| band)
}

/// The largest chiefed band among `bands` (most people; ties to the lowest id), with its leader.
fn largest_chiefed<'a>(
    bands: impl IntoIterator<Item = &'a BandId>,
    facts: &'a BTreeMap<BandId, BandFacts>,
) -> Option<(BandId, &'a BandLeader)> {
    bands
        .into_iter()
        .filter_map(|band| {
            let f = facts.get(band)?;
            Some((f.size, *band, f.leader.as_ref()?))
        })
        .min_by_key(|(size, band, _)| (std::cmp::Reverse(*size), *band))
        .map(|(_, band, leader)| (band, leader))
}

/// The feed line for a tribe's formation, naming who takes it over and when.
fn tribe_formed_label(tribe: &Tribe, acting_turns: u32) -> String {
    format!(
        "{} forms; {} takes over in {}",
        tribe.name,
        tribe.leader.name,
        leaders::turns_phrase(acting_turns)
    )
}

fn tribe_entry(
    tick: u64,
    kind: CommandEventKind,
    tribe: &Tribe,
    band: BandId,
    label: String,
    detail: String,
) -> CommandEventEntry {
    CommandEventEntry::new(tick, kind, tribe.faction, label, Some(detail)).with_band(band)
}

/// The inputs of a pair that need no shared urn: origin, likeness and tie.
fn pair_inputs(
    facts: &BTreeMap<BandId, BandFacts>,
    culture: &CultureManager,
    ledger: &ConnectionLedger,
    a: BandId,
    b: BandId,
) -> CloseInputs {
    let layers = (
        culture.band_layer_by_owner(CultureOwner::from_band(a)),
        culture.band_layer_by_owner(CultureOwner::from_band(b)),
    );
    let tie = ledger
        .edges_between(a, b)
        .iter()
        .flatten()
        .map(|connection| f64::from(connection.strength.to_f32()))
        .fold(0.0, f64::max);
    CloseInputs {
        origin: f64::from(u8::from(shares_origin(
            &facts[&a].origins,
            &facts[&b].origins,
        ))),
        likeness: match layers {
            (Some(la), Some(lb)) => likeness(la, lb),
            _ => 0.0,
        },
        tie,
        ..CloseInputs::default()
    }
}

/// The belief anchor a bucket's bands share.
fn bucket_anchor(bucket: &BandGroup, facts: &BTreeMap<BandId, BandFacts>) -> Option<UVec2> {
    bucket
        .members
        .iter()
        .find_map(|member| facts.get(member).and_then(|f| f.anchor))
}

/// The anchor weight of the belief standing on a shared urn: the weight belief already uses
/// (`CultureConfig::anchor_weight`), read at the anchor.
fn anchor_weight(
    anchor: Option<UVec2>,
    belief: &BeliefRegistry,
    wellbeing: &crate::wellbeing_config::WellbeingConfig,
) -> f64 {
    anchor.map_or(0.0, |anchor| {
        f64::from(wellbeing.culture.anchor_weight(belief.get(anchor)))
    })
}

/// **A kept monument on the shared urn**: 1 while the anchor tile's improvement HOLDS a rung that
/// `belief_config.json -> improvement_belief` lists, else 0. The list is the one that already says
/// which rungs make a place a place of belief (the monument), so the engine names no rung here
/// either. Held, not built: a half-raised monument reads 0, and an unkept one that has slipped back
/// to its root reads 0 the turn it slips.
pub fn kept_monument(
    anchor: Option<UVec2>,
    improvements: &TileImprovementRegistry,
    belief: &BeliefConfig,
) -> f64 {
    let Some(anchor) = anchor else {
        return NO_MONUMENT;
    };
    let kept = improvements.holds_monument(anchor, belief);
    if kept {
        MONUMENT_KEPT
    } else {
        NO_MONUMENT
    }
}

/// The monument input's two readings.
const MONUMENT_KEPT: f64 = 1.0;
const NO_MONUMENT: f64 = 0.0;

/// What the tribe system reads of each resident band: entity, id, people, name and leadership.
type TribeBandParts = (
    Entity,
    &'static BandId,
    &'static PopulationCohort,
    Option<&'static BandName>,
    Option<&'static mut BandLeadership>,
    Option<&'static LaborAllocation>,
);

/// **Score the pairs, then keep the tribes: match, form, change membership, dissolve.** Runs at the
/// end of the Population stage, after the belief anchors and the leaders of the turn are settled.
/// Locality reads the [`ConnectionLedger`], which `advance_connections` writes in the Visibility
/// stage, after this one: the ties are as the previous turn's contact left them, so locality (and a
/// lapse) runs one turn behind contact. Bands and tribes are visited in id order, so identity and
/// the feed are deterministic.
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_tribes(
    tick: Res<SimulationTick>,
    config: Res<LeadershipConfigHandle>,
    culture: Res<CultureManager>,
    ledger: Res<ConnectionLedger>,
    belief: Res<BeliefRegistry>,
    belief_config: Res<BeliefConfigHandle>,
    improvements: Res<TileImprovementRegistry>,
    wellbeing: Res<WellbeingConfigHandle>,
    stage_config: Res<SettlementStageConfigHandle>,
    settlements: Res<SettlementStages>,
    cities: Res<CityRegistry>,
    mut registry: ResMut<TribeRegistry>,
    mut event_log: ResMut<CommandEventLog>,
    mut people: LeaderParams,
    mut naming_tribes: TribeNaming,
    mut bands: Query<TribeBandParts, With<ResidentBand>>,
) {
    let turn = tick.0;
    let config = config.get();
    let wellbeing = wellbeing.get();
    let belief_config = belief_config.get();
    let stage_config = stage_config.get();
    // Bands that ended or changed hands this turn take their holders with them before anyone is
    // picked to lead a tribe.
    let peoples = bands
        .iter()
        .map(|(_, band, cohort, ..)| (*band, cohort.faction))
        .collect();
    leaders::reconcile(&mut people.registry, &peoples);
    bank_tribe_works(&mut registry, &mut people.registry, &mut bands);
    let mut facts: BTreeMap<BandId, BandFacts> = BTreeMap::new();
    let mut rows = Vec::new();
    let mut entities: BTreeMap<BandId, Entity> = BTreeMap::new();
    for (entity, band, cohort, name, leadership, allocation) in bands.iter() {
        entities.insert(*band, entity);
        let (levy_heads, scout_heads, pool, scouting_range) =
            allocation.map_or((0, 0, 0, 0), |allocation| {
                let levy: u32 = allocation
                    .assignments
                    .iter()
                    .filter(|row| {
                        row.for_tribe.is_some()
                            && !matches!(row.target, crate::components::LaborTarget::Scout)
                    })
                    .map(|row| row.workers)
                    .sum();
                let scouts: u32 = allocation
                    .assignments
                    .iter()
                    .filter(|row| matches!(row.target, crate::components::LaborTarget::Scout))
                    .map(|row| row.workers)
                    .sum();
                (
                    levy,
                    scouts,
                    crate::staffing::staffable_pool(allocation, cohort.work_pool()),
                    allocation.scouting_range_tiles(),
                )
            });
        facts.insert(
            *band,
            BandFacts {
                size: cohort.size,
                name: name
                    .map(|n| n.0.clone())
                    .unwrap_or_else(|| band_label(*band)),
                anchor: cohort.belief_anchor,
                origins: cohort
                    .founding_lines
                    .iter()
                    .map(|line| line.origin_band)
                    .collect(),
                leader: leadership.and_then(|l| l.leader.clone()),
                levy_heads,
                scout_heads,
                pool,
                scouting_range,
            },
        );
        rows.push((*band, cohort.faction, cohort.belief_anchor));
    }

    // 1. Score every local pair's inputs, then bank points: a local pair with a leader on at least
    //    one side adds its rate (clamped at the threshold), a local pair with none holds, a pair
    //    that is not local fades; never reset. An exhausted bank or one naming a band that is gone
    //    is pruned.
    let buckets = local_buckets(rows);
    let local = local_pairs(&buckets, |a, b| ledger.tied_both_ways(a, b));
    let threshold = config.tribe_score_threshold;
    let fade = threshold / config.tribe_points_fade_turns;
    let has_leader = |band: &BandId| facts.get(band).is_some_and(|f| f.leader.is_some());
    // What each standing tribe levied this turn: its levy rows' heads and its members' scouts, over
    // its members' working hands.
    let levy_readings: BTreeMap<TribeId, TribeLevyReading> = registry
        .tribes
        .values()
        .map(|tribe| {
            let mut reading = TribeLevyReading::default();
            for member in &tribe.members {
                if let Some(f) = facts.get(member) {
                    reading.levied += f.levy_heads + f.scout_heads;
                    reading.pool += f.pool;
                }
            }
            (tribe.id, reading)
        })
        .collect();
    let mut scores: BTreeMap<BandPair, CloseInputs> = BTreeMap::new();
    for bucket in &buckets {
        let anchor = bucket_anchor(bucket, &facts);
        let urn_belief = anchor_weight(anchor, &belief, &wellbeing);
        let monument = kept_monument(anchor, &improvements, &belief_config);
        let members: Vec<BandId> = bucket.members.iter().copied().collect();
        for (i, a) in members.iter().enumerate() {
            for b in &members[i + 1..] {
                if !local.contains(&(*a, *b)) {
                    continue;
                }
                let same_tribe = registry
                    .tribe_of(*a)
                    .filter(|tribe| tribe.members.contains(b))
                    .and_then(|tribe| levy_readings.get(&tribe.id).copied());
                let mut inputs = pair_inputs(&facts, &culture, &ledger, *a, *b);
                inputs.belief = urn_belief;
                inputs.monument = monument;
                inputs.acting = acting_as_a_tribe(same_tribe, config.tribe_acting_full_share);
                inputs.settlement = settlement_pull(&registry, &settlements, &stage_config, *a, *b);
                scores.insert((*a, *b), inputs);
            }
        }
    }
    for pair in &local {
        if has_leader(&pair.0) || has_leader(&pair.1) {
            let rate = points_per_turn(&config, &scores[pair]);
            let entry = registry.points.entry(*pair).or_insert(0.0);
            *entry = (*entry + rate).min(threshold);
        }
    }
    registry.points.retain(|pair, value| {
        if !local.contains(pair) {
            *value = (*value - fade).max(0.0);
        }
        *value > 0.0 && facts.contains_key(&pair.0) && facts.contains_key(&pair.1)
    });

    // 2. The close pairs (a full bank), then the candidate groups: close components with a chief.
    let close_pairs: BTreeSet<BandPair> = registry
        .points
        .iter()
        .filter(|(pair, value)| local.contains(pair) && **value >= threshold)
        .map(|(pair, _)| *pair)
        .collect();
    let local_bands: BTreeSet<BandId> = local.iter().flat_map(|pair| [pair.0, pair.1]).collect();
    let in_a_bucket: BTreeSet<BandId> = buckets
        .iter()
        .flat_map(|bucket| bucket.members.iter().copied())
        .collect();
    let standing = facts
        .iter()
        .map(|(band, f)| {
            let standing = if local_bands.contains(band) {
                TribeStanding::Local
            } else if f.anchor.is_none() {
                TribeStanding::NoUrn
            } else if in_a_bucket.contains(band) {
                TribeStanding::OutOfTouch
            } else {
                TribeStanding::Alone
            };
            (*band, standing)
        })
        .collect();
    registry.scores = scores;
    registry.standing = standing;
    // **A city splits its tribe** (#865): wards of one city are close to one another whatever
    // their banks hold, and a pair across the city's edge (one ward, one not) is not close at all --
    // its bank is untouched, so nothing is lost when the city falls.
    let groups = close_groups(
        &buckets,
        |a, b| match (cities.city_of(a), cities.city_of(b)) {
            (Some(x), Some(y)) => x.id == y.id,
            (None, None) => close_pairs.contains(&band_pair(a, b)),
            _ => false,
        },
        |band| facts.get(&band).is_some_and(|f| f.leader.is_some()),
    );
    // The tribe a city stands on keeps its identity on the city's side.
    let keepers: BTreeMap<TribeId, BandId> = cities
        .iter()
        .filter_map(|city| Some((city.tribe?, city.seat)))
        .filter(|(tribe, _)| registry.tribes.contains_key(tribe))
        .collect();
    let matches = resolve_matches(&registry.tribes, &groups, &keepers);
    let band_exists = |band: BandId| facts.contains_key(&band);

    // 3. Existing tribes: update the matched, dissolve the rest.
    // Bands that became members of a tribe this turn, by founding or by joining.
    let mut joiners: BTreeSet<BandId> = BTreeSet::new();
    let previous: Vec<TribeId> = registry.tribes.keys().copied().collect();
    for id in previous {
        let Some(&index) = matches.get(&id) else {
            let tribe = registry.tribes.remove(&id).expect("listed above");
            leaders::release_tribe_post(&mut people.registry, id);
            if let Some(band) = largest_band(tribe.members.iter(), &facts) {
                event_log.push(tribe_entry(
                    turn,
                    CommandEventKind::TribeDissolved,
                    &tribe,
                    band,
                    format!("The {} breaks up", tribe.name),
                    format!("tribe={}", tribe.id.0),
                ));
            }
            continue;
        };
        let group = &groups[index];
        let tribe = registry.tribes.get_mut(&id).expect("listed above");
        let joined: Vec<BandId> = group.members.difference(&tribe.members).copied().collect();
        let left: Vec<BandId> = tribe.members.difference(&group.members).copied().collect();
        tribe.members = group.members.clone();
        // A tribe of a city's wards goes by the city's name.
        if let Some(city) = city_name_of(&cities, &tribe.members) {
            tribe.name = tribe_label(city);
        }
        // The seat left: the largest led member takes its place.
        if !tribe.members.contains(&tribe.seat) {
            if let Some((band, _)) = largest_chiefed(tribe.members.iter(), &facts) {
                tribe.seat = band;
            }
        }
        let tribe = tribe.clone();
        for band in joined {
            joiners.insert(band);
            event_log.push(tribe_entry(
                turn,
                CommandEventKind::TribeBandJoined,
                &tribe,
                band,
                format!("{} joins the {}", band_label(band), tribe.name),
                format!("tribe={} band={}", tribe.id.0, band.0),
            ));
        }
        for band in left {
            // A band that no longer exists did not leave; it is gone.
            if !band_exists(band) {
                continue;
            }
            event_log.push(tribe_entry(
                turn,
                CommandEventKind::TribeBandLeft,
                &tribe,
                band,
                format!("{} leaves the {}", band_label(band), tribe.name),
                format!("tribe={} band={}", tribe.id.0, band.0),
            ));
        }
    }

    // 4. New tribes: every group no tribe kept.
    let claimed: BTreeSet<usize> = matches.values().copied().collect();
    for (index, group) in groups.iter().enumerate() {
        if claimed.contains(&index) {
            continue;
        }
        if found_tribe(
            &mut registry,
            &mut people.registry,
            &mut event_log,
            turn,
            group.faction,
            &group.members,
            &facts,
            config.acting_leader_turns,
            || {
                city_name_of(&cities, &group.members)
                    .map_or_else(|| naming_tribes.mint(), str::to_string)
            },
        )
        .is_some()
        {
            joiners.extend(group.members.iter().copied());
        }
    }
    // **Someone has to speak for the band in the tribe**: each leaderless band that became a member
    // banks a once-ever share of the practice toward a leader of its own.
    for (_, band, _, _, leadership, _) in bands.iter_mut() {
        if let Some(mut leadership) = leadership.filter(|_| joiners.contains(band)) {
            leadership.credit_tribe_joined(&config);
        }
    }

    // 5. Keep every tribe led, promote an acting leader whose wait is over, and raise the leaders
    //    the tribes' works have paid for.
    let mut holders: BTreeMap<BandId, LeaderId> = facts
        .iter()
        .filter_map(|(band, f)| Some((*band, f.leader.as_ref()?.id)))
        .collect();
    let (people, making) = people.split();
    let ids: Vec<TribeId> = registry.tribes.keys().copied().collect();
    for id in ids {
        let tribe = registry.tribes.get_mut(&id).expect("listed above");
        let members = leaders::member_leaders(tribe, |band| holders.get(&band).copied());
        if leaders::uphold_tribe_post(people, tribe, &members, turn).is_some() {
            event_log.push(leaders::tribe_posted_entry(
                turn,
                tribe,
                &cities.title_of_tribe(tribe),
                config.acting_leader_turns,
            ));
        }
        let waited = turn.saturating_sub(tribe.leader.since_turn);
        if tribe.leader.acting && waited >= u64::from(config.acting_leader_turns) {
            let chosen = tribe.leader.id;
            let vacated = people.get(chosen).and_then(|leader| match leader.post {
                Some(LeaderPost::Band(band)) => Some(band),
                _ => None,
            });
            leaders::settle_in_tribe(people, tribe, chosen, turn);
            event_log.push(leaders::tribe_posted_entry(
                turn,
                tribe,
                &cities.title_of_tribe(tribe),
                config.acting_leader_turns,
            ));
            if let Some(band) = vacated {
                if let Some((_, _, _, _, Some(mut leadership), _)) = entities
                    .get(&band)
                    .and_then(|entity| bands.get_mut(*entity).ok())
                {
                    leaders::flush_experience(people, &mut leadership);
                    let taken = leaders::fill_band_post(
                        people,
                        making,
                        &mut leadership,
                        band,
                        tribe.faction,
                        turn,
                    );
                    if let Some(taken) = taken {
                        holders.insert(band, taken.id);
                        event_log.push(leaders::band_posted_entry(
                            turn,
                            tribe.faction,
                            band,
                            &taken,
                        ));
                    }
                }
            }
        }
        // Each bank raises at most one leader a turn, into the pool.
        for specialty in LeaderSpecialty::ALL {
            let Some(paid) = tribe.pay_for(&config, specialty) else {
                continue;
            };
            let home = cities
                .city_of_tribe(id)
                .map_or(LeaderHome::Tribe(id), |city| LeaderHome::City(city.id));
            let risen = people.mint(
                making,
                NewLeader {
                    faction: tribe.faction,
                    specialty,
                    home,
                    experience: paid,
                    turn,
                },
            );
            if let Some(leader) = people.get(risen) {
                event_log.push(leaders::risen_entry(
                    turn,
                    leader,
                    &format!("the {}", tribe.name),
                    tribe.seat,
                    format!("tribe={}", tribe.id.0),
                ));
            }
        }
    }
}

/// **What the members' works and wards earn for the tribe**: move what they parked for their tribe
/// into its own banks, and give a settled leader the same as experience in each kind.
fn bank_tribe_works(
    registry: &mut TribeRegistry,
    people: &mut LeaderRegistry,
    bands: &mut Query<TribeBandParts, With<ResidentBand>>,
) {
    let mut pending: BTreeMap<BandId, BTreeMap<LeaderSpecialty, f64>> = BTreeMap::new();
    for (_, band, _, _, leadership, _) in bands.iter_mut() {
        let Some(mut leadership) = leadership else {
            continue;
        };
        if !leadership.pending_tribe_practice.is_empty() {
            pending.insert(
                *band,
                std::mem::take(&mut leadership.pending_tribe_practice),
            );
        }
    }
    for tribe in registry.tribes.values_mut() {
        for specialty in LeaderSpecialty::ALL {
            let earned: f64 = tribe
                .members
                .iter()
                .filter_map(|band| pending.get(band)?.get(&specialty))
                .sum();
            if earned <= 0.0 {
                continue;
            }
            tribe.bank_points(specialty, earned);
            if !tribe.leader.acting {
                people.add_experience(tribe.leader.id, specialty, earned);
            }
        }
    }
}

/// The name of the city any of `members` is a ward of.
fn city_name_of<'a>(cities: &'a CityRegistry, members: &BTreeSet<BandId>) -> Option<&'a str> {
    members
        .iter()
        .find_map(|band| cities.city_of(*band))
        .map(|city| city.name.as_str())
}

/// **Found one tribe of `members`**, the one body both a group's formation in [`advance_tribes`]
/// and a scenario's `tribes` entry run: the id, the name (`bare_name`, then "tribe"; asked for only
/// when a tribe is founded, so a refused group takes no name from the pool), the
/// acting leader (the most experienced member-band leader, whose band is the seat), the opening
/// scouting range, the `formed` count and the `TribeFormed` feed line. `None` when no member is
/// resident or none is led.
#[allow(clippy::too_many_arguments)]
fn found_tribe(
    registry: &mut TribeRegistry,
    people: &mut LeaderRegistry,
    event_log: &mut CommandEventLog,
    turn: u64,
    faction: FactionId,
    members: &BTreeSet<BandId>,
    facts: &BTreeMap<BandId, BandFacts>,
    acting_turns: u32,
    bare_name: impl FnOnce() -> String,
) -> Option<TribeId> {
    let largest = largest_band(members.iter(), facts)?;
    let led: Vec<(BandId, LeaderId)> = members
        .iter()
        .filter_map(|band| Some((*band, facts.get(band)?.leader.as_ref()?.id)))
        .collect();
    let (seat, acting) = leaders::acting_candidate(people, &led)?;
    let kind = TribeLeaderKind::promoted_from(facts[&seat].leader.as_ref()?.kind);
    let id = registry.allocate();
    let mut tribe = Tribe {
        id,
        faction,
        name: tribe_label(&bare_name()),
        members: members.clone(),
        seat,
        leader: TribeLeader {
            id: acting,
            name: String::new(),
            kind,
            since_turn: turn,
            acting: true,
        },
        practice: 0.0,
        leaders_earned: 0,
        banks: BTreeMap::new(),
        civic_help: 0.0,
        since_turn: turn,
        works: Vec::new(),
        levy: LevyCeiling::default(),
        // The tribe opens at the largest range any member already scouts.
        scouting_range: members
            .iter()
            .filter_map(|member| facts.get(member))
            .map(|f| f.scouting_range)
            .max()
            .unwrap_or(0),
        carriers: Vec::new(),
    };
    leaders::act_for_tribe(people, &mut tribe, acting, turn);
    *registry.formed.entry(faction).or_insert(0) += 1;
    event_log.push(tribe_entry(
        turn,
        CommandEventKind::TribeFormed,
        &tribe,
        largest,
        tribe_formed_label(&tribe, acting_turns),
        format!(
            "tribe={} kind={} leader={} acting=1",
            tribe.id.0,
            tribe.leader.kind.as_str(),
            tribe.leader.name
        ),
    ));
    registry.tribes.insert(id, tribe);
    Some(id)
}

/// **A scenario's tribe**: found one tribe of `members` (resident bands of `faction`, at least one
/// with a leader of its own) through [`found_tribe`], and make true what the game would have to
/// earn first, so the next [`advance_tribes`] keeps it rather than dissolving it:
///
/// - every member holds the one belief anchor `anchor` (the locality check buckets by anchor);
/// - every pair holds a live tie both ways (a missing direction is inserted at the full tie, as a
///   long acquaintance would leave it);
/// - every pair's points bank is full, so the pair is close and the tribe is one component.
///
/// `name` is the file's bare name, already passed by [`crate::tribe_names::check_new_name`]; `None`
/// mints one.
///
/// `Err` is the refusal's text.
pub fn found_scenario_tribe(
    world: &mut World,
    faction: FactionId,
    members: &BTreeSet<BandId>,
    anchor: UVec2,
    name: Option<&str>,
) -> Result<TribeId, String> {
    let turn = world.resource::<SimulationTick>().0;
    let config = world.resource::<LeadershipConfigHandle>().get();
    let threshold = config.tribe_score_threshold;
    let mut facts: BTreeMap<BandId, BandFacts> = BTreeMap::new();
    let mut entities: Vec<Entity> = Vec::new();
    let mut query = world.query_filtered::<TribeBandParts, With<ResidentBand>>();
    for (entity, band, cohort, name, leadership, allocation) in query.iter(world) {
        if !members.contains(band) {
            continue;
        }
        if cohort.faction != faction {
            return Err(format!("band {} is not of this people", band.0));
        }
        entities.push(entity);
        facts.insert(
            *band,
            BandFacts {
                size: cohort.size,
                name: name
                    .map(|n| n.0.clone())
                    .unwrap_or_else(|| band_label(*band)),
                anchor: Some(anchor),
                origins: BTreeSet::new(),
                leader: leadership.and_then(|l| l.leader.clone()),
                levy_heads: 0,
                scout_heads: 0,
                pool: 0,
                scouting_range: allocation.map_or(0, |a| a.scouting_range_tiles()),
            },
        );
    }
    if facts.len() != members.len() {
        return Err("a member is not a resident band".to_string());
    }
    if largest_chiefed(members.iter(), &facts).is_none() {
        return Err(
            "no member has a leader, and a tribe needs a chief (give a band `leader: true`)"
                .to_string(),
        );
    }
    for entity in entities {
        if let Some(mut cohort) = world.get_mut::<PopulationCohort>(entity) {
            cohort.belief_anchor = Some(anchor);
        }
    }
    let ids: Vec<BandId> = members.iter().copied().collect();
    {
        let mut ledger = world.resource_mut::<ConnectionLedger>();
        for (i, a) in ids.iter().enumerate() {
            for b in &ids[i + 1..] {
                if ledger.tied_both_ways(*a, *b) {
                    continue;
                }
                for (observer, subject) in [(*a, *b), (*b, *a)] {
                    let sighting =
                        Sighting::new(UVec2::ZERO, turn, facts[&subject].name.clone(), faction);
                    ledger.insert_full_tie(ConnectionKey::new(observer, subject), &sighting, turn);
                }
            }
        }
    }
    // Every check above has passed, so the founding cannot waste the name it takes.
    let bare = match name {
        Some(name) => {
            world.resource_mut::<TribeNameAllocator>().take(name);
            name.to_string()
        }
        None => crate::tribe_names::mint_in_world(world),
    };
    let mut event_log = world
        .remove_resource::<CommandEventLog>()
        .expect("the command event log");
    let mut registry = world
        .remove_resource::<TribeRegistry>()
        .expect("the tribe registry");
    let mut people = world
        .remove_resource::<LeaderRegistry>()
        .expect("the leader registry");
    let found = found_tribe(
        &mut registry,
        &mut people,
        &mut event_log,
        turn,
        faction,
        members,
        &facts,
        config.acting_leader_turns,
        || bare,
    );
    for (i, a) in ids.iter().enumerate() {
        for b in &ids[i + 1..] {
            registry.points.insert(band_pair(*a, *b), threshold);
        }
    }
    world.insert_resource(registry);
    world.insert_resource(people);
    world.insert_resource(event_log);
    if found.is_some() {
        let config = world.resource::<LeadershipConfigHandle>().get();
        let mut query =
            world.query_filtered::<(&BandId, &mut BandLeadership), With<ResidentBand>>();
        for (band, mut leadership) in query.iter_mut(world) {
            if members.contains(band) {
                leadership.credit_tribe_joined(&config);
            }
        }
    }
    found.ok_or_else(|| "the tribe could not be founded".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn band(id: u64) -> BandId {
        BandId(id)
    }

    fn group(ids: &[u64]) -> BandGroup {
        BandGroup {
            faction: FactionId(0),
            members: ids.iter().copied().map(band).collect(),
        }
    }

    fn tribe(id: u64, ids: &[u64]) -> (TribeId, Tribe) {
        (
            TribeId(id),
            Tribe {
                id: TribeId(id),
                faction: FactionId(0),
                name: format!("T{id}"),
                members: ids.iter().copied().map(band).collect(),
                seat: band(ids[0]),
                practice: 0.0,
                leaders_earned: 0,
                banks: BTreeMap::new(),
                civic_help: 0.0,
                leader: TribeLeader {
                    id: LeaderId(1),
                    name: "Orrin".into(),
                    kind: TribeLeaderKind::CouncilOfChiefs,
                    since_turn: 1,
                    acting: false,
                },
                since_turn: 1,
                works: Vec::new(),
                levy: LevyCeiling::default(),
                scouting_range: 0,
                carriers: Vec::new(),
            },
        )
    }

    #[test]
    fn a_bands_leader_kind_is_promoted_one_to_one() {
        assert_eq!(
            TribeLeaderKind::promoted_from(LeaderKind::Chief),
            TribeLeaderKind::ParamountChief
        );
        assert_eq!(
            TribeLeaderKind::promoted_from(LeaderKind::ElderCouncil),
            TribeLeaderKind::CouncilOfChiefs
        );
    }

    #[test]
    fn a_split_keeps_the_tribe_on_the_majority_side() {
        let tribes = BTreeMap::from([tribe(0, &[1, 2, 3, 4, 5])]);
        let groups = [group(&[4, 5]), group(&[1, 2, 3])];
        let matches = resolve_matches(&tribes, &groups, &BTreeMap::new());
        assert_eq!(matches.get(&TribeId(0)), Some(&1));
    }

    #[test]
    fn an_even_split_goes_to_the_side_with_the_lowest_band() {
        let tribes = BTreeMap::from([tribe(0, &[1, 2, 3, 4])]);
        let groups = [group(&[3, 4]), group(&[1, 2])];
        assert_eq!(
            resolve_matches(&tribes, &groups, &BTreeMap::new()).get(&TribeId(0)),
            Some(&1)
        );
    }

    #[test]
    fn a_merge_goes_to_the_tribe_holding_more_and_the_other_dissolves() {
        let tribes = BTreeMap::from([tribe(0, &[1, 2]), tribe(1, &[3, 4, 5])]);
        let groups = [group(&[1, 2, 3, 4, 5])];
        let matches = resolve_matches(&tribes, &groups, &BTreeMap::new());
        assert_eq!(matches.len(), 1);
        assert_eq!(matches.get(&TribeId(1)), Some(&0));
    }

    #[test]
    fn a_merge_of_equals_goes_to_the_older_tribe() {
        let tribes = BTreeMap::from([tribe(0, &[1, 2]), tribe(1, &[3, 4])]);
        let groups = [group(&[1, 2, 3, 4])];
        let matches = resolve_matches(&tribes, &groups, &BTreeMap::new());
        assert_eq!(matches.get(&TribeId(0)), Some(&0));
        assert_eq!(matches.len(), 1);
    }

    #[test]
    fn buckets_skip_a_missing_anchor_another_anchor_another_people_and_a_lone_band() {
        let at = |x, y| Some(UVec2::new(x, y));
        let f = FactionId(0);
        let buckets = local_buckets([
            (band(1), f, at(2, 2)),
            (band(2), f, at(2, 2)),
            (band(3), f, at(5, 5)),
            (band(4), FactionId(1), at(2, 2)),
            (band(5), f, None),
        ]);
        assert_eq!(buckets, vec![group(&[1, 2])]);
    }

    #[test]
    fn a_bucket_pair_is_local_only_with_a_live_two_way_tie() {
        let buckets = [group(&[1, 2, 3])];
        let tied = |a: BandId, b: BandId| matches!(band_pair(a, b), (BandId(1), BandId(2)));
        assert_eq!(
            local_pairs(&buckets, tied),
            BTreeSet::from([(band(1), band(2))]),
            "band 3 holds no tie, so it pairs with nobody however near its anchor"
        );
    }

    #[test]
    fn candidates_are_close_components_with_a_chief_among_them() {
        let buckets = [group(&[1, 2, 3, 4, 5])];
        // 1-2-3 close in a chain, 4-5 close; only band 4 is chiefed.
        let bonded = |a: BandId, b: BandId| {
            matches!(
                band_pair(a, b),
                (BandId(1), BandId(2)) | (BandId(2), BandId(3)) | (BandId(4), BandId(5))
            )
        };
        let chiefed = |b: BandId| b == band(4);
        assert_eq!(
            close_groups(&buckets, bonded, chiefed),
            vec![group(&[4, 5])],
            "the chiefless chain is no tribe"
        );
        assert_eq!(
            close_groups(&buckets, bonded, |b| b == band(3)),
            vec![group(&[1, 2, 3])],
        );
    }

    /// The shipped weights, so the opening numbers are pinned as they ship.
    fn shipped() -> LeadershipConfig {
        LeadershipConfig::default()
    }

    fn inputs(origin: f64, likeness: f64, tie: f64, belief: f64) -> CloseInputs {
        CloseInputs {
            origin,
            likeness,
            tie,
            belief,
            monument: 0.0,
            acting: 0.0,
            settlement: 0.0,
        }
    }

    #[test]
    fn a_kin_alike_tied_pair_earns_eight_points_a_turn() {
        let config = shipped();
        // Shared origin 3 + identical culture 3 + full tie 2.
        assert_eq!(points_per_turn(&config, &inputs(1.0, 1.0, 1.0, 0.0)), 8.0);
        // A little belief on the urn adds a little.
        let with_belief = points_per_turn(&config, &inputs(1.0, 1.0, 1.0, 0.5));
        assert!(with_belief > 8.0 && with_belief < 9.0);
    }

    #[test]
    fn likeness_tie_and_origin_each_move_the_rate_by_their_weight() {
        let config = shipped();
        let base = points_per_turn(&config, &inputs(1.0, 1.0, 1.0, 0.0));
        assert_eq!(
            points_per_turn(&config, &inputs(1.0, 0.5, 1.0, 0.0)),
            base - 1.5
        );
        assert_eq!(
            points_per_turn(&config, &inputs(1.0, 1.0, 0.5, 0.0)),
            base - 1.0
        );
        assert_eq!(
            points_per_turn(&config, &inputs(0.0, 1.0, 1.0, 0.0)),
            base - 3.0
        );
    }

    #[test]
    fn a_kept_monument_raises_the_rate_by_its_weight() {
        let config = shipped();
        let fresh = inputs(1.0, 1.0, 1.0, 0.0);
        let with_monument = CloseInputs {
            monument: 1.0,
            ..fresh
        };
        assert_eq!(
            points_per_turn(&config, &with_monument),
            points_per_turn(&config, &fresh) + config.tribe_weight_monument
        );
    }

    #[test]
    fn acting_as_a_tribe_reads_the_levy_over_the_full_share_of_the_pool() {
        let full = shipped().tribe_acting_full_share;
        let reading =
            |levied, pool| acting_as_a_tribe(Some(TribeLevyReading { levied, pool }), full);
        assert_eq!(acting_as_a_tribe(None, full), 0.0, "a pair outside a tribe");
        assert_eq!(reading(0, 100), 0.0);
        assert_eq!(reading(5, 0), 0.0, "no hands at all reads nothing");
        let half = reading(10, 100);
        assert!((half - 10.0 / (full * 100.0)).abs() < 1e-12);
        assert_eq!(reading(100, 100), 1.0, "clamped at full acting");
    }

    #[test]
    fn origins_are_shared_when_any_origin_band_is_common() {
        let a = BTreeSet::from([1, 2]);
        assert!(shares_origin(&a, &BTreeSet::from([2, 9])));
        assert!(!shares_origin(&a, &BTreeSet::from([3])));
    }
}
