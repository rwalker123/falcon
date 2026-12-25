//! **ONE POOL OF LEADERS PER PEOPLE, AND THE POSTS THEY HOLD** (#956). Rationale:
//! `.claude/rules/core_sim/leadership.md`.
//!
//! A leader is a person with a durable [`LeaderId`]. They hold at most one [`LeaderPost`] (a band's
//! or a tribe's) or wait in the pool (`post: None`), and a post has at most one holder. **Every
//! change of holder goes through this module**: nothing else writes `Leader::post`,
//! `BandLeadership::leader` or a tribe's leader, so the registry and the posts cannot disagree
//! ([`check_agreement`] is the statement of that).

use std::collections::BTreeMap;

use bevy::{ecs::system::SystemParam, prelude::*};
use serde::{Deserialize, Serialize};

use crate::{
    city::CityId,
    components::{BandId, BandName, PopulationCohort, ResidentBand},
    leader_names::{LeaderNameCatalog, LeaderNameCatalogHandle},
    leadership::{BandLeader, BandLeadership, LeaderKind},
    orders::FactionId,
    resources::{
        CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
    },
    systems::band_label,
    tribe::{Tribe, TribeId, TribeLeader, TribeRegistry},
};

/// The first id a leader takes. `0` is the wire's "no leader".
pub const FIRST_LEADER_ID: u64 = 1;

/// The experience of a leader raised to fill a post with nobody to fill it from.
const UNTRIED_EXPERIENCE: f64 = 0.0;

/// A leader's durable identity. Allocated from [`LeaderRegistry`]; never reused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct LeaderId(pub u64);

/// What a leader was earned by, and what their experience is counted under.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LeaderSpecialty {
    /// Organising work.
    Civic,
}

impl LeaderSpecialty {
    /// The wire token.
    pub fn token(self) -> &'static str {
        match self {
            LeaderSpecialty::Civic => "civic",
        }
    }

    /// How a leader of this specialty is named.
    pub fn title(self) -> &'static str {
        match self {
            LeaderSpecialty::Civic => "Civic Leader",
        }
    }
}

/// Where a leader was earned: their affiliation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LeaderHome {
    Band(BandId),
    Tribe(TribeId),
    City(CityId),
}

/// A post a leader can hold.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LeaderPost {
    Band(BandId),
    Tribe(TribeId),
}

/// One leader.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Leader {
    pub id: LeaderId,
    pub name: String,
    pub faction: FactionId,
    pub specialty: LeaderSpecialty,
    pub home: LeaderHome,
    /// Points earned in each specialty.
    pub experience: BTreeMap<LeaderSpecialty, f64>,
    pub earned_turn: u64,
    /// The post held; `None` is the pool.
    pub post: Option<LeaderPost>,
}

impl Leader {
    /// The sum of the leader's experience, the figure "most experienced" compares.
    pub fn total_experience(&self) -> f64 {
        self.experience.values().sum()
    }

    /// Experience in one specialty.
    pub fn experience_in(&self, specialty: LeaderSpecialty) -> f64 {
        self.experience.get(&specialty).copied().unwrap_or(0.0)
    }
}

/// **The most experienced of `leaders`**: the largest total experience, ties to the lowest id.
pub fn most_experienced<'a>(leaders: impl IntoIterator<Item = &'a Leader>) -> Option<&'a Leader> {
    leaders.into_iter().max_by(|a, b| {
        a.total_experience()
            .total_cmp(&b.total_experience())
            .then_with(|| b.id.cmp(&a.id))
    })
}

/// How a new leader is named: the catalog's permutation under the map seed, indexed by leader id.
#[derive(Clone, Copy)]
pub struct LeaderNaming<'a> {
    pub catalog: &'a LeaderNameCatalog,
    pub map_seed: u64,
}

/// What a turn system needs to move leaders about.
#[derive(SystemParam)]
pub struct LeaderParams<'w> {
    pub registry: ResMut<'w, LeaderRegistry>,
    names: Res<'w, LeaderNameCatalogHandle>,
    config: Res<'w, SimulationConfig>,
}

impl LeaderParams<'_> {
    /// The registry, mutably, beside the naming a new leader takes.
    pub fn split(&mut self) -> (&mut LeaderRegistry, LeaderNaming<'_>) {
        (
            &mut self.registry,
            LeaderNaming {
                catalog: self.names.catalog(),
                map_seed: self.config.map_seed,
            },
        )
    }
}

/// What a new leader is made of.
#[derive(Debug, Clone, Copy)]
pub struct NewLeader {
    pub faction: FactionId,
    pub specialty: LeaderSpecialty,
    pub home: LeaderHome,
    pub experience: f64,
    pub turn: u64,
}

/// **Every leader of every people.** Checkpoint state, keyed by ids and never `Entity`.
#[derive(Resource, Default, Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LeaderRegistry {
    leaders: BTreeMap<LeaderId, Leader>,
    next_id: u64,
}

impl LeaderRegistry {
    pub fn get(&self, id: LeaderId) -> Option<&Leader> {
        self.leaders.get(&id)
    }

    /// Every leader, id order.
    pub fn iter(&self) -> impl Iterator<Item = &Leader> {
        self.leaders.values()
    }

    pub fn len(&self) -> usize {
        self.leaders.len()
    }

    pub fn is_empty(&self) -> bool {
        self.leaders.is_empty()
    }

    /// The leaders of `faction` waiting in the pool, id order.
    pub fn pool_of(&self, faction: FactionId) -> impl Iterator<Item = &Leader> {
        self.iter()
            .filter(move |leader| leader.faction == faction && leader.post.is_none())
    }

    /// Make a person and put them in the pool.
    pub fn mint(&mut self, naming: LeaderNaming<'_>, new: NewLeader) -> LeaderId {
        let id = LeaderId(self.next_id.max(FIRST_LEADER_ID));
        self.next_id = id.0 + 1;
        self.leaders.insert(
            id,
            Leader {
                id,
                name: naming.catalog.name_for_leader(naming.map_seed, id),
                faction: new.faction,
                specialty: new.specialty,
                home: new.home,
                experience: BTreeMap::from([(new.specialty, new.experience)]),
                earned_turn: new.turn,
                post: None,
            },
        );
        id
    }

    /// Add `points` of experience to a leader.
    pub fn add_experience(&mut self, id: LeaderId, specialty: LeaderSpecialty, points: f64) {
        if let Some(leader) = self.leaders.get_mut(&id) {
            *leader.experience.entry(specialty).or_insert(0.0) += points;
        }
    }

    fn set_post(&mut self, id: LeaderId, post: Option<LeaderPost>) {
        if let Some(leader) = self.leaders.get_mut(&id) {
            leader.post = post;
        }
    }

    /// Send whoever holds `post` to the pool, unless that is `keep`.
    fn vacate(&mut self, post: LeaderPost, keep: LeaderId) {
        for leader in self.leaders.values_mut() {
            if leader.post == Some(post) && leader.id != keep {
                leader.post = None;
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// The band post
// ---------------------------------------------------------------------------------------------

/// Seat `id` in `band`'s post: the previous holder goes to the pool. The post keeps its kind.
fn seat_in_band(
    registry: &mut LeaderRegistry,
    leadership: &mut BandLeadership,
    band: BandId,
    id: LeaderId,
    kind: LeaderKind,
    turn: u64,
) -> BandLeader {
    registry.vacate(LeaderPost::Band(band), id);
    registry.set_post(id, Some(LeaderPost::Band(band)));
    let view = BandLeader {
        id,
        name: registry
            .get(id)
            .map(|leader| leader.name.clone())
            .unwrap_or_default(),
        kind,
        since_turn: turn,
    };
    leadership.leader = Some(view.clone());
    view
}

/// **A band's first leader**: minted and seated at once. The post's kind is fixed here, from the
/// band's own `HierarchicalEgalitarian` reading, and kept by every later holder.
#[allow(clippy::too_many_arguments)] // the person, the post and the reading that fixes its kind
pub fn raise_first_band_leader(
    registry: &mut LeaderRegistry,
    naming: LeaderNaming<'_>,
    leadership: &mut BandLeadership,
    band: BandId,
    faction: FactionId,
    axis_value: f32,
    experience: f64,
    turn: u64,
) -> BandLeader {
    let id = registry.mint(
        naming,
        NewLeader {
            faction,
            specialty: LeaderSpecialty::Civic,
            home: LeaderHome::Band(band),
            experience,
            turn,
        },
    );
    leadership.first_leader_turn = Some(turn);
    seat_in_band(
        registry,
        leadership,
        band,
        id,
        LeaderKind::for_axis_value(axis_value),
        turn,
    )
}

/// **FILL A VACATED BAND POST**: the most experienced leader of the band's people in the pool, else
/// a new Civic leader raised from the band with no experience (which counts neither in
/// `leaders_earned` nor against the bank). A led band is never leaderless.
pub fn fill_band_post(
    registry: &mut LeaderRegistry,
    naming: LeaderNaming<'_>,
    leadership: &mut BandLeadership,
    band: BandId,
    faction: FactionId,
    turn: u64,
) -> Option<BandLeader> {
    let kind = leadership.leader.as_ref()?.kind;
    let pooled = most_experienced(registry.pool_of(faction)).map(|leader| leader.id);
    let id = pooled.unwrap_or_else(|| {
        registry.mint(
            naming,
            NewLeader {
                faction,
                specialty: LeaderSpecialty::Civic,
                home: LeaderHome::Band(band),
                experience: UNTRIED_EXPERIENCE,
                turn,
            },
        )
    });
    Some(seat_in_band(registry, leadership, band, id, kind, turn))
}

/// Hand the points the band earned since the last hand-over to whoever holds its post.
pub fn flush_experience(registry: &mut LeaderRegistry, leadership: &mut BandLeadership) {
    let points = std::mem::take(&mut leadership.unposted_experience);
    if let Some(leader) = &leadership.leader {
        registry.add_experience(leader.id, LeaderSpecialty::Civic, points);
    }
}

/// Remove the person in a band's post from the world (a scenario resetting a build-turn leader).
pub fn dismiss_band_leader(registry: &mut LeaderRegistry, leadership: &BandLeadership) {
    if let Some(leader) = &leadership.leader {
        registry.leaders.remove(&leader.id);
    }
}

/// **Give a band a leader of its own outright**, as if it had earned one: a new person named `name`
/// (the catalog's when `None`) holds its post. The setter fixtures and tools use.
pub fn give_band_leader(
    world: &mut World,
    entity: Entity,
    name: Option<&str>,
    kind: LeaderKind,
    since_turn: u64,
) -> Option<LeaderId> {
    let band = *world.get::<BandId>(entity)?;
    let faction = world.get::<PopulationCohort>(entity)?.faction;
    let catalog = world.get_resource::<LeaderNameCatalogHandle>()?.get();
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let mut leadership = world
        .get::<BandLeadership>(entity)
        .cloned()
        .unwrap_or_default();
    let mut registry = world.resource_mut::<LeaderRegistry>();
    dismiss_band_leader(&mut registry, &leadership);
    let id = registry.mint(
        LeaderNaming {
            catalog: &catalog,
            map_seed,
        },
        NewLeader {
            faction,
            specialty: LeaderSpecialty::Civic,
            home: LeaderHome::Band(band),
            experience: UNTRIED_EXPERIENCE,
            turn: since_turn,
        },
    );
    if let (Some(name), Some(leader)) = (name, registry.leaders.get_mut(&id)) {
        leader.name = name.to_string();
    }
    leadership.leaders_earned = leadership.leaders_earned.max(1);
    leadership.first_leader_turn = Some(since_turn);
    seat_in_band(&mut registry, &mut leadership, band, id, kind, since_turn);
    world.entity_mut(entity).insert(leadership);
    Some(id)
}

// ---------------------------------------------------------------------------------------------
// The tribe post
// ---------------------------------------------------------------------------------------------

/// **Who would act for a tribe**: the most experienced leader holding one of its members' band
/// posts, with that band. `members` is each led member and its holder.
pub fn acting_candidate(
    registry: &LeaderRegistry,
    members: &[(BandId, LeaderId)],
) -> Option<(BandId, LeaderId)> {
    let id = most_experienced(members.iter().filter_map(|(_, id)| registry.get(*id)))?.id;
    members.iter().copied().find(|(_, held)| *held == id)
}

/// The tribe leader view of `id`.
fn tribe_leader_view(
    registry: &LeaderRegistry,
    tribe: &Tribe,
    id: LeaderId,
    turn: u64,
    acting: bool,
) -> TribeLeader {
    TribeLeader {
        id,
        name: registry
            .get(id)
            .map(|leader| leader.name.clone())
            .unwrap_or_default(),
        kind: tribe.leader.kind,
        since_turn: turn,
        acting,
    }
}

/// Seat `id` as the tribe's settled leader; the previous one goes to the pool. A band post `id`
/// held is left for the caller to fill.
pub fn settle_in_tribe(registry: &mut LeaderRegistry, tribe: &mut Tribe, id: LeaderId, turn: u64) {
    registry.vacate(LeaderPost::Tribe(tribe.id), id);
    registry.set_post(id, Some(LeaderPost::Tribe(tribe.id)));
    tribe.leader = tribe_leader_view(registry, tribe, id, turn, false);
}

/// `id`, a member band's leader, acts for the tribe: they keep their band's post.
pub fn act_for_tribe(registry: &mut LeaderRegistry, tribe: &mut Tribe, id: LeaderId, turn: u64) {
    registry.vacate(LeaderPost::Tribe(tribe.id), id);
    tribe.leader = tribe_leader_view(registry, tribe, id, turn, true);
}

/// A dissolved tribe's settled leader goes to the pool.
pub fn release_tribe_post(registry: &mut LeaderRegistry, tribe: TribeId) {
    for leader in registry.leaders.values_mut() {
        if leader.post == Some(LeaderPost::Tribe(tribe)) {
            leader.post = None;
        }
    }
}

/// Whether the tribe's leader view still names somebody who may hold it: the settled holder of the
/// tribe's post, or (acting) the holder of a member band's post.
fn tribe_post_stands(registry: &LeaderRegistry, tribe: &Tribe) -> bool {
    let Some(leader) = registry.get(tribe.leader.id) else {
        return false;
    };
    match (tribe.leader.acting, leader.post) {
        (false, Some(LeaderPost::Tribe(id))) => id == tribe.id,
        (true, Some(LeaderPost::Band(band))) => tribe.members.contains(&band),
        _ => false,
    }
}

/// **Keep the tribe led**: where its leader no longer stands, the most experienced member-band
/// leader acts for it and the clock restarts at `turn`. Returns the new acting leader.
pub fn uphold_tribe_post(
    registry: &mut LeaderRegistry,
    tribe: &mut Tribe,
    members: &[(BandId, LeaderId)],
    turn: u64,
) -> Option<LeaderId> {
    if tribe_post_stands(registry, tribe) {
        return None;
    }
    let (_, id) = acting_candidate(registry, members)?;
    act_for_tribe(registry, tribe, id, turn);
    Some(id)
}

/// Each member of `tribe` with a leader, and that leader.
pub fn member_leaders(
    tribe: &Tribe,
    leader_of: impl Fn(BandId) -> Option<LeaderId>,
) -> Vec<(BandId, LeaderId)> {
    tribe
        .members
        .iter()
        .filter_map(|band| Some((*band, leader_of(*band)?)))
        .collect()
}

// ---------------------------------------------------------------------------------------------
// Bands that change hands or end
// ---------------------------------------------------------------------------------------------

/// **SETTLE THE POSTS AGAINST THE BANDS**: a band gone takes its holder out of the world; a band
/// gone over to another people takes its holder with it. Pool leaders stay with their people.
/// `bands` is every band that can hold a post, with its people.
pub fn reconcile(registry: &mut LeaderRegistry, bands: &BTreeMap<BandId, FactionId>) {
    registry.leaders.retain(|_, leader| match leader.post {
        Some(LeaderPost::Band(band)) => match bands.get(&band) {
            Some(faction) => {
                leader.faction = *faction;
                true
            }
            None => false,
        },
        _ => true,
    });
}

/// [`reconcile`] over a world, for a command that reads the registry between turns.
pub fn reconcile_world(world: &mut World) {
    let mut query = world.query_filtered::<(&BandId, &PopulationCohort), With<BandLeadership>>();
    let bands: BTreeMap<BandId, FactionId> = query
        .iter(world)
        .map(|(band, cohort)| (*band, cohort.faction))
        .collect();
    if let Some(mut registry) = world.get_resource_mut::<LeaderRegistry>() {
        reconcile(&mut registry, &bands);
    }
}

/// **Whether the registry and the posts agree, both ways.** `Err` names the first disagreement.
pub fn check_agreement(world: &mut World) -> Result<(), String> {
    let mut query = world.query::<(&BandId, &PopulationCohort, &BandLeadership)>();
    let bands: BTreeMap<BandId, (FactionId, Option<LeaderId>)> = query
        .iter(world)
        .map(|(band, cohort, leadership)| {
            (
                *band,
                (cohort.faction, leadership.leader.as_ref().map(|l| l.id)),
            )
        })
        .collect();
    let registry = world.resource::<LeaderRegistry>();
    let tribes = world.resource::<TribeRegistry>();
    for leader in registry.iter() {
        let agrees = match leader.post {
            None => true,
            Some(LeaderPost::Band(band)) => bands
                .get(&band)
                .is_some_and(|held| *held == (leader.faction, Some(leader.id))),
            Some(LeaderPost::Tribe(id)) => tribes.get(id).is_some_and(|tribe| {
                !tribe.leader.acting
                    && tribe.leader.id == leader.id
                    && tribe.faction == leader.faction
            }),
        };
        if !agrees {
            return Err(format!("leader {:?} holds a post that disagrees", leader));
        }
    }
    for (band, (_, holder)) in &bands {
        let Some(holder) = holder else { continue };
        let post = registry.get(*holder).and_then(|leader| leader.post);
        if post != Some(LeaderPost::Band(*band)) {
            return Err(format!(
                "band {} names leader {} who holds {post:?}",
                band.0, holder.0
            ));
        }
    }
    for tribe in tribes.iter() {
        if !tribe_post_stands(registry, tribe) {
            return Err(format!(
                "tribe {} names a leader {:?} who does not stand",
                tribe.id.0, tribe.leader
            ));
        }
    }
    Ok(())
}

// ---------------------------------------------------------------------------------------------
// Feed lines
// ---------------------------------------------------------------------------------------------

/// "<Name>, a Civic Leader, has risen in <place>": a leader who joined the pool.
pub fn risen_entry(
    tick: u64,
    leader: &Leader,
    place: &str,
    band: BandId,
    origin: String,
) -> CommandEventEntry {
    CommandEventEntry::new(
        tick,
        CommandEventKind::LeaderRose,
        leader.faction,
        format!(
            "{}, a {}, has risen in {place}",
            leader.name,
            leader.specialty.title()
        ),
        Some(format!(
            "leader={} name={} {origin}",
            leader.id.0, leader.name
        )),
    )
    .with_band(band)
}

/// "<Name> now leads <band>": a leader took a band's post.
pub fn band_posted_entry(
    tick: u64,
    faction: FactionId,
    band: BandId,
    leader: &BandLeader,
) -> CommandEventEntry {
    CommandEventEntry::new(
        tick,
        CommandEventKind::LeaderPosted,
        faction,
        format!("{} now leads {}", leader.name, band_label(band)),
        Some(format!(
            "leader={} name={} band={}",
            leader.id.0, leader.name, band.0
        )),
    )
    .with_band(band)
}

/// A leader took a tribe's post (settled) or began acting for it.
pub fn tribe_posted_entry(tick: u64, tribe: &Tribe) -> CommandEventEntry {
    let leader = &tribe.leader;
    let verb = if leader.kind.is_council() {
        "speaks for"
    } else {
        "leads"
    };
    let label = if leader.acting {
        format!("{} {verb} the {} until you choose", leader.name, tribe.name)
    } else {
        format!("{} now {verb} the {}", leader.name, tribe.name)
    };
    CommandEventEntry::new(
        tick,
        CommandEventKind::LeaderPosted,
        tribe.faction,
        label,
        Some(format!(
            "leader={} name={} tribe={} acting={}",
            leader.id.0,
            leader.name,
            tribe.id.0,
            u8::from(leader.acting)
        )),
    )
    .with_band(tribe.seat)
}

// ---------------------------------------------------------------------------------------------
// The command
// ---------------------------------------------------------------------------------------------

/// A refused `assign_leader`: the sentence the feed carries.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LeaderRefusal(pub String);

fn refuse<T>(message: impl Into<String>) -> Result<T, LeaderRefusal> {
    Err(LeaderRefusal(message.into()))
}

/// The entity, leadership and name of `faction`'s resident band `band`.
fn band_of(
    world: &mut World,
    faction: FactionId,
    band: BandId,
) -> Option<(Entity, BandLeadership, String)> {
    let mut query = world.query_filtered::<(
        Entity,
        &BandId,
        &PopulationCohort,
        &BandLeadership,
        Option<&BandName>,
    ), With<ResidentBand>>();
    query
        .iter(world)
        .find(|(_, id, cohort, ..)| **id == band && cohort.faction == faction)
        .map(|(entity, _, _, leadership, name)| {
            (
                entity,
                leadership.clone(),
                name.map_or_else(|| band_label(band), |name| name.0.clone()),
            )
        })
}

/// **`assign_leader`**: put `leader` in `target`. The post's holder goes to the pool; a band post
/// the leader leaves is taken by `fill` (who must be in the pool once the leader has moved, so the
/// person just displaced is legal) and else by [`fill_band_post`]; a tribe whose leader leaves goes
/// back to an acting one. A refusal changes nothing. Returns the sentence that echoes the order.
pub fn assign_leader(
    world: &mut World,
    faction: FactionId,
    leader: LeaderId,
    target: LeaderPost,
    fill: Option<LeaderId>,
) -> Result<String, LeaderRefusal> {
    reconcile_world(world);
    let tick = world.resource::<SimulationTick>().0;
    let Some(person) = world
        .resource::<LeaderRegistry>()
        .get(leader)
        .filter(|person| person.faction == faction)
        .cloned()
    else {
        return refuse("That leader is not one of your people's.");
    };

    // The target, and who holds it now.
    let (place, displaced) = match target {
        LeaderPost::Band(band) => {
            let Some((_, leadership, name)) = band_of(world, faction, band) else {
                return refuse("That band is not one of your people's.");
            };
            let Some(holder) = leadership
                .leader
                .as_ref()
                .filter(|_| leadership.leaders_earned > 0)
            else {
                return refuse(format!("{name} has not earned a leader yet."));
            };
            (name, Some(holder.id))
        }
        LeaderPost::Tribe(id) => {
            let Some(tribe) = world
                .resource::<TribeRegistry>()
                .get(id)
                .filter(|tribe| tribe.faction == faction)
            else {
                return refuse("That tribe is not one of your people's.");
            };
            (
                format!("the {}", tribe.name),
                (!tribe.leader.acting).then_some(tribe.leader.id),
            )
        }
    };
    if person.post == Some(target) {
        return refuse(format!("{} already leads {place}.", person.name));
    }

    // The band post the leader leaves, and whether `fill` may take it.
    let source = person.post;
    let source_band = match source {
        Some(LeaderPost::Band(band)) => Some(band),
        _ => None,
    };
    if let Some(fill) = fill {
        if source_band.is_none() {
            return refuse(format!(
                "{} leaves no band without a leader, so there is nobody to replace.",
                person.name
            ));
        }
        let legal = fill != leader
            && world
                .resource::<LeaderRegistry>()
                .get(fill)
                .is_some_and(|candidate| {
                    candidate.faction == faction
                        && (candidate.post.is_none() || displaced == Some(fill))
                });
        if !legal {
            return refuse(
                "The replacement must be one of your people's leaders who holds no post.",
            );
        }
    }

    // Move.
    world
        .resource_mut::<LeaderRegistry>()
        .set_post(leader, None);
    match target {
        LeaderPost::Band(band) => {
            let Some((entity, mut leadership, _)) = band_of(world, faction, band) else {
                return refuse("That band is not one of your people's.");
            };
            let Some(kind) = leadership.leader.as_ref().map(|holder| holder.kind) else {
                return refuse("That band has not earned a leader yet.");
            };
            let mut registry = world.resource_mut::<LeaderRegistry>();
            flush_experience(&mut registry, &mut leadership);
            seat_in_band(&mut registry, &mut leadership, band, leader, kind, tick);
            world.entity_mut(entity).insert(leadership);
        }
        LeaderPost::Tribe(id) => {
            world.resource_scope(|world, mut tribes: Mut<TribeRegistry>| {
                if let Some(tribe) = tribes.get_mut(id) {
                    let mut registry = world.resource_mut::<LeaderRegistry>();
                    settle_in_tribe(&mut registry, tribe, leader, tick);
                    let entry = tribe_posted_entry(tick, tribe);
                    world.resource_mut::<CommandEventLog>().push(entry);
                }
            });
        }
    }
    if let Some(band) = source_band {
        if let Some((entity, mut leadership, _)) = band_of(world, faction, band) {
            let catalog = world.resource::<LeaderNameCatalogHandle>().get();
            let naming = LeaderNaming {
                catalog: &catalog,
                map_seed: world.resource::<SimulationConfig>().map_seed,
            };
            let mut registry = world.resource_mut::<LeaderRegistry>();
            flush_experience(&mut registry, &mut leadership);
            let taken = match (fill, leadership.leader.as_ref().map(|holder| holder.kind)) {
                (Some(fill), Some(kind)) => Some(seat_in_band(
                    &mut registry,
                    &mut leadership,
                    band,
                    fill,
                    kind,
                    tick,
                )),
                _ => fill_band_post(&mut registry, naming, &mut leadership, band, faction, tick),
            };
            world.entity_mut(entity).insert(leadership);
            if let Some(taken) = taken {
                world
                    .resource_mut::<CommandEventLog>()
                    .push(band_posted_entry(tick, faction, band, &taken));
            }
        }
    }
    uphold_tribes(world, faction);
    crate::city::sync_mayors(world);
    let echo = match target {
        LeaderPost::Band(band) => format!("{} now leads {}", person.name, band_label(band)),
        LeaderPost::Tribe(_) => format!("{} now leads {place}", person.name),
    };
    Ok(echo)
}

/// Keep every tribe of `faction` led after a command moved people about.
fn uphold_tribes(world: &mut World, faction: FactionId) {
    let mut query = world.query::<(&BandId, &BandLeadership)>();
    let holders: BTreeMap<BandId, LeaderId> = query
        .iter(world)
        .filter_map(|(band, leadership)| Some((*band, leadership.leader.as_ref()?.id)))
        .collect();
    // A pick made between turns began with the turn just played.
    let began = world.resource::<SimulationTick>().0.saturating_sub(1);
    world.resource_scope(|world, mut tribes: Mut<TribeRegistry>| {
        let ids: Vec<TribeId> = tribes
            .iter()
            .filter(|tribe| tribe.faction == faction)
            .map(|tribe| tribe.id)
            .collect();
        for id in ids {
            let Some(tribe) = tribes.get_mut(id) else {
                continue;
            };
            let members = member_leaders(tribe, |band| holders.get(&band).copied());
            let mut registry = world.resource_mut::<LeaderRegistry>();
            if uphold_tribe_post(&mut registry, tribe, &members, began).is_some() {
                let entry = tribe_posted_entry(world.resource::<SimulationTick>().0, tribe);
                world.resource_mut::<CommandEventLog>().push(entry);
            }
        }
    });
}
