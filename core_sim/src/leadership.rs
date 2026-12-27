//! **A chief emerges from work that needs an organiser** (`docs/plan_labor_at_scale.md` -> "How a
//! chief emerges: work that needs an organiser"). Rationale: `.claude/rules/core_sim/leadership.md`.
//!
//! Every resident band carries a [`BandLeadership`]: practice banked **per source** and, once the
//! band has earned one, the [`BandLeader`] view of whoever holds its post. A band banks points by doing things that logically need
//! someone organising them -- finishing a Cultivate or a Tame, splitting in two on command, walking
//! after a herd, growing into a larger settlement stage. When the sum reaches the next leader's
//! threshold ([`leader_threshold`]), [`advance_leadership`] raises one: the band's first takes its
//! post, every later one joins its people's pool (`crate::leaders`). The band goes on earning.
//!
//! **The kind is fixed at emergence** by the sign of the band's own culture on the
//! `HierarchicalEgalitarian` axis: below zero a [`LeaderKind::Chief`], at or above it (ties go
//! egalitarian) an [`LeaderKind::ElderCouncil`]. The axis drifting afterwards does not flip it.

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    belief::BeliefRegistry,
    components::{BandId, LaborAllocation, LeadershipReading, PopulationCohort, ResidentBand},
    culture::{CultureManager, CultureOwner, CultureTraitAxis},
    demographics_config::DemographicsConfigHandle,
    food_orders::{OrderReadings, OrderVerdict},
    intensification::LadderConfigHandle,
    intensification::RungDef,
    leaders::{self, LeaderHome, LeaderId, LeaderParams, LeaderSpecialty, NewLeader},
    leadership_config::{LeadershipConfig, LeadershipConfigHandle},
    mobility::HerdFollowSteps,
    resources::{CommandEventEntry, CommandEventKind, CommandEventLog, SimulationTick},
    scalar::{scalar_from_f32, Scalar},
    settlement,
    settlement_stage_config::SettlementStageConfigHandle,
    systems::band_label,
    tile_improvement::TileImprovementRegistry,
    wellbeing_config::{LeadershipMoraleConfig, WellbeingConfigHandle},
};

/// The axis value below which a band's leader is a chief. A named constant because the cut is the
/// *meaning* of the axis (negative = hierarchical), not a tuning lever; a value equal to it goes to
/// the council.
const CHIEF_BELOW_AXIS_VALUE: f32 = 0.0;

/// Wire code for "no leader" on `PopulationCohortState.leaderKind`.
pub const LEADER_KIND_NONE: u8 = 0;
/// Wire code for [`LeaderKind::Chief`].
pub const LEADER_KIND_CHIEF: u8 = 1;
/// Wire code for [`LeaderKind::ElderCouncil`].
pub const LEADER_KIND_ELDER_COUNCIL: u8 = 2;

/// What kind of leadership a band accepted.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LeaderKind {
    /// One person the band follows. Emerges where the band's culture leans hierarchical.
    Chief,
    /// A council of elders with one named speaker. Emerges where the culture leans egalitarian.
    ElderCouncil,
}

impl LeaderKind {
    /// The kind a band with `axis_value` on `HierarchicalEgalitarian` accepts.
    pub fn for_axis_value(axis_value: f32) -> Self {
        if axis_value < CHIEF_BELOW_AXIS_VALUE {
            LeaderKind::Chief
        } else {
            LeaderKind::ElderCouncil
        }
    }

    /// The `kind=` token a feed line carries.
    pub fn as_str(self) -> &'static str {
        match self {
            LeaderKind::Chief => "chief",
            LeaderKind::ElderCouncil => "elder_council",
        }
    }

    /// The wire code (`PopulationCohortState.leaderKind`).
    pub fn wire_code(self) -> u8 {
        match self {
            LeaderKind::Chief => LEADER_KIND_CHIEF,
            LeaderKind::ElderCouncil => LEADER_KIND_ELDER_COUNCIL,
        }
    }
}

/// The band's view of whoever holds its post. A council also has a named person -- its speaker --
/// in `name`. `kind` belongs to the post: every later holder keeps it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BandLeader {
    pub id: LeaderId,
    pub name: String,
    pub kind: LeaderKind,
    /// The turn this person took the post.
    pub since_turn: u64,
}

/// The practice the next leader costs a place that has already earned `earned`.
pub fn leader_threshold(config: &LeadershipConfig, earned: u32) -> f64 {
    config.practice_threshold * (1.0 + config.practice_growth_per_leader * f64::from(earned))
}

/// **A band's need for a leader, banked per source, and the holder of its post.** Spawned (default)
/// on every resident band. State, not derived: the practice is banked across turns.
#[derive(Component, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct BandLeadership {
    /// From finished Cultivate, Sow, Tame, Corral, storage and monument builds (`RungDef::directed_work`).
    pub from_builds: f64,
    /// From commanded band splits, credited to both bands.
    pub from_splits: f64,
    /// From hexes walked following a herd.
    pub from_herd: f64,
    /// From settlement stages reached, each paid once.
    pub from_stages: f64,
    /// From the band's becoming a member of a tribe, paid once ever
    /// (`LeadershipConfig::practice_per_tribe_joined`): someone has to speak for the band in the tribe.
    pub from_tribe: f64,
    /// Whether the tribe credit has been paid: leaving and rejoining, or joining another tribe, is
    /// not paid again.
    pub tribe_paid: bool,
    /// The highest settlement stage index already paid for (0 = the first stage, never paid). A band
    /// that shrinks and regrows is not paid again.
    pub stages_paid: u32,
    /// How many leaders this band has earned. `0`: it cannot be given one.
    pub leaders_earned: u32,
    /// The turn the band's first leader emerged.
    pub first_leader_turn: Option<u64>,
    /// Points earned since the post's holder was last given their experience.
    pub unposted_experience: f64,
    /// Points earned for the band's TRIBE by finished tribe works, not yet in the tribe's bank.
    pub pending_tribe_practice: f64,
    /// Written only by `crate::leaders`.
    pub leader: Option<BandLeader>,
    /// **Military points** banked by the band's militia and war parties, which have no lasting unit
    /// (`battle::aftermath`). A bank of its own, priced by its own count.
    pub military_practice: f64,
    /// Military leaders the band has raised.
    pub military_leaders_earned: u32,
}

impl BandLeadership {
    /// Total banked, the figure compared with the next leader's threshold.
    pub fn practice(&self) -> f64 {
        self.from_builds + self.from_splits + self.from_herd + self.from_stages + self.from_tribe
    }

    /// The practice the band's next leader costs.
    pub fn threshold(&self, config: &LeadershipConfig) -> f64 {
        leader_threshold(config, self.leaders_earned)
    }

    /// Points earned by the band are also experience for whoever holds its post.
    fn experience(&mut self, points: f64) {
        if self.leader.is_some() {
            self.unposted_experience += points;
        }
    }

    /// A finished build of `rung` counts if the rung is flagged `directed_work`.
    pub fn credit_directed_build(&mut self, config: &LeadershipConfig, rung: &RungDef) {
        if rung.directed_work {
            self.from_builds += config.practice_per_directed_build;
            self.experience(config.practice_per_directed_build);
        }
    }

    /// A commanded split: called once for the parent and once for the new band.
    pub fn credit_split(&mut self, config: &LeadershipConfig) {
        self.from_splits += config.practice_per_split;
        self.experience(config.practice_per_split);
    }

    /// `hexes` stepped this turn while following a herd.
    pub fn credit_herd_hexes(&mut self, config: &LeadershipConfig, hexes: u32) {
        let points = f64::from(hexes) * config.practice_per_herd_hex;
        self.from_herd += points;
        self.experience(points);
    }

    /// The band became a member of a tribe: paid once ever, and only while it has no leader.
    pub fn credit_tribe_joined(&mut self, config: &LeadershipConfig) {
        if self.leader.is_none() && !self.tribe_paid {
            self.from_tribe += config.practice_per_tribe_joined;
            self.tribe_paid = true;
        }
    }

    /// The band now stands in settlement stage `stage_index`; each stage above the highest already
    /// paid is paid, so reaching two at once pays both and regrowing pays nothing.
    pub fn credit_stages(&mut self, config: &LeadershipConfig, stage_index: u32) {
        if stage_index > self.stages_paid {
            let points =
                f64::from(stage_index - self.stages_paid) * config.practice_per_stage_reached;
            self.from_stages += points;
            self.experience(points);
            self.stages_paid = stage_index;
        }
    }

    /// The price of the band's next Military Leader.
    pub fn military_threshold(&self, config: &LeadershipConfig) -> f64 {
        leader_threshold(config, self.military_leaders_earned)
    }

    /// Whether any military point has been banked or Military Leader earned.
    pub fn has_military_record(&self) -> bool {
        self.military_practice > 0.0 || self.military_leaders_earned > 0
    }

    /// Whether the band has banked enough practice for its next leader.
    pub fn ready(&self, config: &LeadershipConfig) -> bool {
        self.practice() >= self.threshold(config)
    }

    /// **Pay for the next leader**: when ready, the threshold comes out of the bank (each source
    /// keeps its share of the remainder), `leaders_earned` rises, and the points paid are returned.
    pub fn earn(&mut self, config: &LeadershipConfig) -> Option<f64> {
        if !self.ready(config) {
            return None;
        }
        let paid = self.threshold(config);
        let kept = (self.practice() - paid) / self.practice();
        self.from_builds *= kept;
        self.from_splits *= kept;
        self.from_herd *= kept;
        self.from_stages *= kept;
        self.from_tribe *= kept;
        self.leaders_earned += 1;
        Some(paid)
    }
}

/// The feed line for a leader's emergence: a short label and the space-delimited detail.
pub fn emergence_entry(
    tick: u64,
    faction: crate::orders::FactionId,
    band: BandId,
    leader: &BandLeader,
) -> CommandEventEntry {
    emergence_entry_in(tick, faction, band, leader, None)
}

/// [`emergence_entry`] for a band that may be a ward: **a ward's leader takes the city title**
/// (#865) - "Orrin is alderman" / "The ward council forms; Orrin speaks for it" - and the detail
/// carries `city=<id>` beside the unchanged `kind=` token, so the client words it.
pub fn emergence_entry_in(
    tick: u64,
    faction: crate::orders::FactionId,
    band: BandId,
    leader: &BandLeader,
    city: Option<crate::city::CityId>,
) -> CommandEventEntry {
    let label = match (leader.kind, city.is_some()) {
        (LeaderKind::Chief, false) => format!("{} is chief", leader.name),
        (LeaderKind::Chief, true) => format!("{} is alderman", leader.name),
        (LeaderKind::ElderCouncil, false) => {
            format!("The elders' council forms; {} speaks for it", leader.name)
        }
        (LeaderKind::ElderCouncil, true) => {
            format!("The ward council forms; {} speaks for it", leader.name)
        }
    };
    let mut detail = format!("kind={} name={}", leader.kind.as_str(), leader.name);
    if let Some(city) = city {
        detail.push_str(&format!(" city={}", city.0));
    }
    CommandEventEntry::new(
        tick,
        CommandEventKind::LeaderEmerged,
        faction,
        label,
        Some(detail),
    )
    .with_band(band)
}

/// **How much a leader runs well, and how much it actually runs** (`docs/plan_labor_at_scale.md` ->
/// "A leader can only run so much well"). `reach` and `load` are in the leader's own unit: people
/// for a band leader, member bands for a tribe leader. Past the reach an order is carried out
/// worse, never refused: [`Self::orders_carried_out`] is the factor tax, aid and tribe staffing
/// apply. A pure function of current state and config, so nothing here is saved.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LeaderReach {
    /// What the leader runs well (`reach_chief_people` or `reach_paramount_bands`).
    pub reach: f64,
    /// What the leader actually runs: the band's people, or the tribe's member bands.
    pub load: f64,
}

impl LeaderReach {
    /// The share of an order carried out, in `(0, 1]`: all of it within the reach, and past it the
    /// reach in full plus `over_reach_efficiency` of the excess, over the whole load.
    pub fn orders_carried_out(&self, config: &LeadershipConfig) -> f64 {
        if self.load <= self.reach {
            return 1.0;
        }
        (self.reach + config.over_reach_efficiency * (self.load - self.reach)) / self.load
    }
}

/// A band leader's reach (chief or elders' council alike): `reach_chief_people` against the band's
/// total people.
pub fn band_leader_reach(config: &LeadershipConfig, people: f64) -> LeaderReach {
    LeaderReach {
        reach: config.reach_chief_people,
        load: people,
    }
}

/// A tribe leader's reach (paramount chief or council of chiefs alike): `reach_paramount_bands`
/// against the number of member bands.
pub fn tribe_leader_reach(config: &LeadershipConfig, member_bands: usize) -> LeaderReach {
    LeaderReach {
        reach: config.reach_paramount_bands,
        load: member_bands as f64,
    }
}

/// The factor a tribe member band's orders arrive at: the tribe leader's own
/// [`LeaderReach::orders_carried_out`], times `over_reach_efficiency` again when the band has no
/// leader of its own (the same lossy shape as over-reach).
pub fn tribe_orders_carried_out_for_member(
    config: &LeadershipConfig,
    tribe: &LeaderReach,
    member_has_own_leader: bool,
) -> f64 {
    let carried = tribe.orders_carried_out(config);
    if member_has_own_leader {
        carried
    } else {
        carried * config.over_reach_efficiency
    }
}

/// **What the band's judgement of its leader came to this turn**: the signed morale term and what it
/// was priced from.
#[derive(Debug, Clone, Copy, Default)]
pub struct LeaderJudgement {
    /// The `MoraleContributions::leadership` term.
    pub term: Scalar,
    /// The counts the drift and the Telling read.
    pub reading: LeadershipReading,
}

/// **THE BAND JUDGES ITS LEADER BY WHAT HE DELIVERS** (`.claude/rules/core_sim/leadership.md`): the
/// morale term of a band that has a leader. The leader is credited and blamed for the band's overall
/// results, whoever crews the rows - a player-crewed order counts exactly like a chief-owned one.
///
/// - **Every order the band holds** is read through [`crate::food_orders::OrderReadings::figures`]
///   (the band-orders wire's own figures) and judged: met adds `popularity_per_met_order`, falling
///   (below target and the take below the draw) subtracts `strain_per_falling_order x patience`,
///   below target but filling reads `0`. A fodder order with no consumers is not judged.
/// - **Going short at the meal** subtracts `starvation_strain x hunger_share x patience`, where
///   `deficit_fraction` is the band's real starvation deficit this turn - never income against
///   consumption.
/// - **Patience** scales only the negative parts: `axis_over_span` is the band's
///   Hierarchical<->Egalitarian value over the culture span (`None` with no culture layer reads
///   patience 1).
///
/// The order readings are one turn old: the labor pass resolves after `simulate_population`, so they
/// show what the last turn's take and larder were - accepted, and the same lag the fertility
/// food-flow reading has.
pub fn judge_leader(
    config: &LeadershipMoraleConfig,
    allocation: Option<&LaborAllocation>,
    cohort: &PopulationCohort,
    axis_over_span: Option<f32>,
    deficit_fraction: f32,
    met_builds: u32,
    reachable_store_food: f32,
) -> LeaderJudgement {
    let patience = config.patience(axis_over_span.unwrap_or(NEUTRAL_AXIS));
    let mut reading = LeadershipReading::default();
    if let Some(allocation) = allocation {
        let readings = OrderReadings::of(cohort, reachable_store_food);
        let material_on_hand = |kind: &str| cohort.stores.material_total(kind).to_f32();
        for (kind, order) in &allocation.orders {
            let figures = readings.figures(kind, order, allocation, &material_on_hand);
            match figures.verdict() {
                Some(OrderVerdict::Met) => reading.met_orders += 1,
                Some(OrderVerdict::Falling) => reading.falling_orders += 1,
                Some(OrderVerdict::Rising) | None => {}
            }
        }
    }
    // **A build the leader proposed and the player approved counts once, as an order met, when it
    // completes** (`chief_proposals`): the same popularity and the same drift as a met order.
    reading.met_orders += met_builds;
    reading.hungry = deficit_fraction > 0.0;
    let popularity = reading.met_orders as f32 * config.popularity_per_met_order;
    let strain = reading.falling_orders as f32 * config.strain_per_falling_order * patience;
    let hunger = config.starvation_strain * config.hunger_share(deficit_fraction) * patience;
    LeaderJudgement {
        term: scalar_from_f32(popularity - strain - hunger),
        reading,
    }
}

/// The axis reading of a band with no culture layer: neutral, so patience is `1`.
const NEUTRAL_AXIS: f32 = 0.0;

/// **DELIVERY DRIFTS THE BAND TOWARD HIERARCHICAL**: each met order moves the band's culture MODIFIER
/// on the Hierarchical<->Egalitarian axis `drift_per_met_order` toward hierarchical (the modifier,
/// never the resolved value - the baseline relaxes back to the province, only the modifier persists).
/// Failing orders do not drift the band the other way, and the leader's kind stays what it was at
/// emergence. Reads `last_leadership`, which `simulate_population` parked this turn; called at the
/// foot of [`advance_leadership`], the one leadership system that already holds the culture manager.
fn apply_delivery_drift(
    per_met_order: f32,
    culture: &mut CultureManager,
    bands: &Query<LeadershipBandItems, With<ResidentBand>>,
) {
    if per_met_order <= 0.0 {
        return;
    }
    let mut delivering: Vec<_> = bands
        .iter()
        .filter(|(_, cohort, _, _, _)| cohort.last_leadership.met_orders > 0)
        .map(|(band, cohort, _, _, _)| (*band, cohort.last_leadership.met_orders))
        .collect();
    delivering.sort_by_key(|(band, _)| *band);
    for (band, met) in delivering {
        culture.drift_band_toward_hierarchical(
            CultureOwner::from_band(band),
            scalar_from_f32(per_met_order * met as f32),
        );
    }
}

/// What the leadership pass reads of a resident band: its identity, cohort, leadership, name and
/// allocation (the last two only to tell a chief's takeover).
type LeadershipBandItems = (
    &'static BandId,
    &'static PopulationCohort,
    &'static mut BandLeadership,
    Option<&'static crate::components::BandName>,
    Option<&'static mut crate::components::LaborAllocation>,
);

/// **Bank this turn's passive practice, then give every ready band its leader.** Runs right after
/// `advance_labor_allocation` in the same turn, so a build finished this turn counts this turn.
///
/// Two sources are read here off the band's state: the hexes it walked following a herd
/// (`HerdFollowSteps`, which `advance_band_movement` filled earlier this turn and `mobility_tick`
/// drains later -- this system is ordered between the two, so it reads the same measure the mobility
/// score does without recomputing it) and the settlement stage the band stands in this turn (its own
/// people, store rung, larder and owned-store food, and anchor belief, read by the same
/// `settlement::read_bands` / `band_stage` that `advance_settlements` uses, so a fresh world's first
/// turn already counts it).
///
/// A band with no culture layer yet banks but waits to emerge: the kind is fixed forever, so it is
/// not read off a default. Bands are visited in id order so the feed order is deterministic.
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_leadership(
    tick: Res<SimulationTick>,
    config: Res<LeadershipConfigHandle>,
    mut people: LeaderParams,
    stage_config: Res<SettlementStageConfigHandle>,
    ladder: Res<LadderConfigHandle>,
    demographics: Res<DemographicsConfigHandle>,
    belief: Res<BeliefRegistry>,
    improvements: Option<Res<TileImprovementRegistry>>,
    mut culture: ResMut<CultureManager>,
    wellbeing: Res<WellbeingConfigHandle>,
    follow_steps: Option<Res<HerdFollowSteps>>,
    mut event_log: ResMut<CommandEventLog>,
    mut bands: Query<LeadershipBandItems, With<ResidentBand>>,
    mut proposals: ResMut<crate::chief_proposals::ChiefProposalBook>,
    cities: Res<crate::city::CityRegistry>,
) {
    let config = config.get();
    // Every band's OWN stage as of this turn -- the same reading `advance_settlements` makes, via
    // the one shared `settlement::read_bands` / `band_stage`.
    let stage_config = stage_config.get();
    let ladder = ladder.get();
    let demographics = demographics.get();
    let readings = settlement::read_bands(
        bands.iter().map(|(band, cohort, ..)| (band, cohort)),
        improvements.as_deref(),
        &ladder,
        &demographics.keeping,
    );
    // Bands that ended or changed hands since the last pass take their holders with them.
    let peoples = bands
        .iter()
        .map(|(band, cohort, ..)| (*band, cohort.faction))
        .collect();
    let (registry, naming) = people.split();
    leaders::reconcile(registry, &peoples);
    let mut ordered: Vec<_> = bands.iter_mut().collect();
    ordered.sort_by_key(|(band, _, _, _, _)| **band);
    for (band, cohort, leadership, _, _) in ordered.iter_mut() {
        if let Some(steps) = follow_steps.as_deref() {
            leadership.credit_herd_hexes(&config, steps.hexes_of(**band));
        }
        // The band's OWN stage as of this turn (read over itself, never the tribe's).
        if let Some(reading) = readings.get(*band) {
            let index = settlement::band_stage(reading, &belief, &ladder, &stage_config);
            leadership.credit_stages(&config, index);
        }
        leaders::flush_experience(registry, leadership);
        if !leadership.ready(&config) {
            continue;
        }
        if leadership.leader.is_some() {
            // A later leader joins the pool.
            let Some(paid) = leadership.earn(&config) else {
                continue;
            };
            let id = registry.mint(
                naming,
                NewLeader {
                    faction: cohort.faction,
                    specialty: LeaderSpecialty::Civic,
                    home: LeaderHome::Band(**band),
                    experience: paid,
                    turn: tick.0,
                },
            );
            if let Some(leader) = registry.get(id) {
                event_log.push(leaders::risen_entry(
                    tick.0,
                    leader,
                    &band_label(**band),
                    **band,
                    format!("band={}", band.0),
                ));
            }
            continue;
        }
        // The first one's post takes its kind from the band's culture, so a band with no layer yet
        // waits rather than reading a default.
        let Some(layer) = culture.band_layer_by_owner(CultureOwner::from_band(**band)) else {
            continue;
        };
        let axis_value =
            layer.traits.values()[CultureTraitAxis::HierarchicalEgalitarian.index()].to_f32();
        let Some(paid) = leadership.earn(&config) else {
            continue;
        };
        let leader = leaders::raise_first_band_leader(
            registry,
            naming,
            leadership,
            **band,
            cohort.faction,
            LeaderSpecialty::Civic,
            axis_value,
            paid,
            tick.0,
        );
        event_log.push(emergence_entry_in(
            tick.0,
            cohort.faction,
            **band,
            &leader,
            cities.city_of(**band).map(|city| city.id),
        ));
    }
    drop(ordered);
    apply_delivery_drift(
        wellbeing.get().leadership.drift_per_met_order,
        &mut culture,
        &bands,
    );
    // The completions credited this turn are what the next judgement counts; the ones this turn's
    // drift just read are spent.
    proposals.rotate_met_builds();
    announce_chief_takeover(tick.0, &mut event_log, &mut bands);
}

/// **ONE FEED LINE PER BAND WHEN A CHIEF TAKES OVER** (#860): the managing pass
/// (`keep_on_hand::manage_dig_rows`) queues the kinds an arrival created orders for on
/// [`crate::components::LaborAllocation::unannounced_takeover`]; this drains the queue into one
/// `Extraction`-kind line per band (`"Orrin is chief of Bitterbrook - he takes over the stone
/// digging and keeps 30 on hand."`), filed under the band like the emergence line. It is not a
/// `LeaderEmerged` row: the turn orb reads that kind's `kind=`/`name=` detail as a new leader. Called
/// at the foot of [`advance_leadership`], which follows the labor pass that fills the queue, so it
/// shares that system's ordering.
fn announce_chief_takeover(
    tick: u64,
    event_log: &mut CommandEventLog,
    bands: &mut Query<LeadershipBandItems, With<ResidentBand>>,
) {
    let mut announcing: Vec<_> = bands
        .iter_mut()
        .filter(|(_, _, _, _, allocation)| {
            allocation
                .as_ref()
                .is_some_and(|allocation| !allocation.unannounced_takeover.is_empty())
        })
        .collect();
    announcing.sort_by_key(|(band, _, _, _, _)| **band);
    for (band, cohort, leadership, name, allocation) in announcing.iter_mut() {
        let Some(allocation) = allocation.as_mut() else {
            continue;
        };
        let kinds = std::mem::take(&mut allocation.unannounced_takeover);
        let band_name = name
            .as_ref()
            .map_or_else(|| format!("Band {}", band.0), |name| name.0.clone());
        let Some(keeper) = crate::keep_on_hand::Keeper::of(Some(&**leadership), &band_name) else {
            continue;
        };
        // Fodder is left out of the line while the band pens no herd that eats hay.
        let pens_hay = allocation.last_fodder_need > 0.0;
        let taken: Vec<(String, u32)> = kinds
            .into_iter()
            .filter(|kind| pens_hay || kind != crate::keep_on_hand::FODDER_KIND)
            .filter_map(|kind| {
                let target = allocation.order_for(&kind)?.target;
                Some((kind, target))
            })
            .collect();
        if taken.is_empty() {
            continue;
        }
        let label = crate::keep_on_hand::takeover_line(&keeper, &band_name, &taken);
        event_log.push(
            CommandEventEntry::new(
                tick,
                CommandEventKind::Extraction,
                cohort.faction,
                label,
                Some(format!(
                    "status=applied action=band_order order=takeover kinds={}",
                    taken
                        .iter()
                        .map(|(kind, _)| kind.as_str())
                        .collect::<Vec<_>>()
                        .join(",")
                )),
            )
            .with_band(**band),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config() -> LeadershipConfig {
        LeadershipConfig::default()
    }

    #[test]
    fn joining_a_tribe_pays_once_ever_and_adds_to_the_practice() {
        let config = config();
        let mut band = BandLeadership::default();
        band.credit_tribe_joined(&config);
        assert_eq!(band.from_tribe, config.practice_per_tribe_joined);
        assert_eq!(band.practice(), config.practice_per_tribe_joined);
        // Leaving and rejoining, or joining another tribe, is the same call again: it pays nothing.
        band.credit_tribe_joined(&config);
        assert_eq!(band.from_tribe, config.practice_per_tribe_joined);
        // 6 from work + the tribe credit reaches the threshold.
        band.from_builds = 6.0;
        assert!(band.practice() >= config.practice_threshold);
        assert!(band.ready(&config));
    }

    #[test]
    fn a_band_with_a_leader_is_paid_nothing_for_joining() {
        let config = config();
        let mut band = BandLeadership {
            leader: Some(BandLeader {
                id: LeaderId(1),
                name: "Orrin".into(),
                kind: LeaderKind::Chief,
                since_turn: 1,
            }),
            ..Default::default()
        };
        band.credit_tribe_joined(&config);
        assert_eq!(band.from_tribe, 0.0);
        assert!(!band.tribe_paid);
    }

    #[test]
    fn a_zero_lever_pays_nothing_for_joining() {
        let config = LeadershipConfig {
            practice_per_tribe_joined: 0.0,
            ..config()
        };
        let mut band = BandLeadership::default();
        band.credit_tribe_joined(&config);
        assert_eq!(band.practice(), 0.0);
    }

    #[test]
    fn orders_are_whole_within_and_at_the_reach_and_for_no_load() {
        let config = config();
        for load in [0.0, 3.0, 4.0] {
            let reach = LeaderReach { reach: 4.0, load };
            assert_eq!(reach.orders_carried_out(&config), 1.0);
        }
    }

    #[test]
    fn over_the_reach_the_excess_is_carried_out_at_the_efficiency() {
        let config = LeadershipConfig {
            over_reach_efficiency: 0.5,
            ..config()
        };
        let reach = LeaderReach {
            reach: 4.0,
            load: 5.0,
        };
        assert!((reach.orders_carried_out(&config) - 0.9).abs() < 1e-12);
    }

    #[test]
    fn a_chiefless_member_multiplies_by_the_efficiency() {
        let config = config();
        let tribe = tribe_leader_reach(&config, 2);
        assert_eq!(
            tribe_orders_carried_out_for_member(&config, &tribe, true),
            1.0
        );
        assert_eq!(
            tribe_orders_carried_out_for_member(&config, &tribe, false),
            config.over_reach_efficiency
        );
    }

    #[test]
    fn the_constructors_read_the_levers_for_their_level() {
        let config = config();
        let band = band_leader_reach(&config, 200.0);
        assert_eq!(band.reach, config.reach_chief_people);
        assert_eq!(band.load, 200.0);
        let tribe = tribe_leader_reach(&config, 6);
        assert_eq!(tribe.reach, config.reach_paramount_bands);
        assert_eq!(tribe.load, 6.0);
    }

    #[test]
    fn kind_follows_the_sign_and_zero_goes_to_the_council() {
        assert_eq!(LeaderKind::for_axis_value(-0.01), LeaderKind::Chief);
        assert_eq!(LeaderKind::for_axis_value(0.0), LeaderKind::ElderCouncil);
        assert_eq!(LeaderKind::for_axis_value(0.4), LeaderKind::ElderCouncil);
    }

    /// A leadership record with `practice` banked from builds.
    fn banked(practice: f64) -> BandLeadership {
        BandLeadership {
            from_builds: practice,
            ..BandLeadership::default()
        }
    }

    #[test]
    fn each_leader_costs_more_and_takes_its_threshold_out_of_the_bank() {
        let config = config();
        let mut leadership = BandLeadership::default();
        assert_eq!(leadership.earn(&config), None);
        leadership = banked(config.practice_threshold);
        leadership.from_splits = config.practice_per_split;
        leadership.credit_tribe_joined(&config);
        let over = config.practice_per_split + config.practice_per_tribe_joined;
        assert_eq!(leadership.earn(&config), Some(config.practice_threshold));
        assert!((leadership.practice() - over).abs() < 1e-9);
        assert_eq!(leadership.leaders_earned, 1);
        assert_eq!(
            leadership.threshold(&config),
            config.practice_threshold * (1.0 + config.practice_growth_per_leader)
        );
        assert_eq!(leadership.earn(&config), None);
    }

    #[test]
    fn the_sources_sum_to_the_practice() {
        let config = config();
        let mut leadership = BandLeadership::default();
        leadership.credit_split(&config);
        leadership.credit_herd_hexes(&config, 4);
        leadership.credit_stages(&config, 1);
        leadership.credit_tribe_joined(&config);
        assert_eq!(leadership.from_splits, config.practice_per_split);
        assert_eq!(leadership.from_herd, 4.0 * config.practice_per_herd_hex);
        assert_eq!(leadership.from_stages, config.practice_per_stage_reached);
        assert_eq!(
            leadership.practice(),
            leadership.from_builds
                + leadership.from_splits
                + leadership.from_herd
                + leadership.from_stages
                + leadership.from_tribe
        );
    }

    #[test]
    fn each_stage_pays_once_and_two_at_once_pay_both() {
        let config = config();
        let mut leadership = BandLeadership::default();
        leadership.credit_stages(&config, 0);
        assert_eq!(leadership.from_stages, 0.0, "the first stage is never paid");
        leadership.credit_stages(&config, 1);
        assert_eq!(leadership.from_stages, config.practice_per_stage_reached);
        // Shrinking and regrowing into the same stage pays nothing more.
        leadership.credit_stages(&config, 0);
        leadership.credit_stages(&config, 1);
        assert_eq!(leadership.from_stages, config.practice_per_stage_reached);
        // Jumping two stages at once pays each.
        let mut jumped = BandLeadership::default();
        jumped.credit_stages(&config, 2);
        assert_eq!(jumped.from_stages, 2.0 * config.practice_per_stage_reached);
    }

    #[test]
    fn only_directed_work_rungs_credit_a_finished_build() {
        let config = config();
        let ladder = crate::intensification::LadderConfig::builtin();
        let credited = |verb: &str| {
            let rung = ladder
                .rungs
                .iter()
                .find(|rung| rung.verb.as_deref() == Some(verb))
                .unwrap_or_else(|| panic!("the shipped ladder has a {verb} rung"));
            let mut leadership = BandLeadership::default();
            leadership.credit_directed_build(&config, rung);
            leadership.practice()
        };
        for verb in [
            "cultivate",
            "sow",
            "tame",
            "corral",
            "dig",
            "store",
            "raise",
        ] {
            assert_eq!(credited(verb), config.practice_per_directed_build, "{verb}");
        }
        for verb in ["grade", "pave", "fell", "coppice", "quarry"] {
            assert_eq!(credited(verb), 0.0, "{verb} is not directed work");
        }
    }

    #[test]
    fn a_led_band_keeps_earning_toward_its_next_leader() {
        let config = config();
        let mut leadership = banked(config.practice_threshold);
        assert!(leadership.earn(&config).is_some());
        leadership.credit_split(&config);
        leadership.credit_herd_hexes(&config, 9);
        assert_eq!(
            leadership.practice(),
            config.practice_per_split + 9.0 * config.practice_per_herd_hex
        );
    }
}
