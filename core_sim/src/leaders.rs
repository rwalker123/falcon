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
    army::{OrderOfBattle, UnitId, UnitKind},
    city::{CityId, CityRegistry},
    components::{BandId, BandName, PopulationCohort, ResidentBand},
    leader_help::Standing,
    leader_names::{LeaderNameCatalog, LeaderNameCatalogHandle},
    leadership::{BandLeader, BandLeadership, LeaderKind},
    leadership_config::{LeadershipConfig, LeadershipConfigHandle},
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
    /// Fighting.
    Military,
    /// Keeping and working a standing monument.
    Religious,
    /// Crafting.
    Engineer,
    /// Teaching.
    Education,
}

impl LeaderSpecialty {
    /// Every kind, in the order the wire lists them. Nothing else enumerates the kinds by hand.
    pub const ALL: [LeaderSpecialty; 5] = [
        LeaderSpecialty::Civic,
        LeaderSpecialty::Military,
        LeaderSpecialty::Religious,
        LeaderSpecialty::Engineer,
        LeaderSpecialty::Education,
    ];

    /// The wire token.
    pub fn token(self) -> &'static str {
        match self {
            LeaderSpecialty::Civic => "civic",
            LeaderSpecialty::Military => "military",
            LeaderSpecialty::Religious => "religious",
            LeaderSpecialty::Engineer => "engineer",
            LeaderSpecialty::Education => "education",
        }
    }

    /// How a leader of this specialty is named.
    pub fn title(self) -> &'static str {
        match self {
            LeaderSpecialty::Civic => "Civic Leader",
            LeaderSpecialty::Military => "Military Leader",
            LeaderSpecialty::Religious => "Religious Leader",
            LeaderSpecialty::Engineer => "Engineer",
            LeaderSpecialty::Education => "Education Leader",
        }
    }

    /// [`Self::title`] with its article, as a sentence names a leader of this kind.
    pub fn title_with_article(self) -> String {
        let article = match self {
            LeaderSpecialty::Civic | LeaderSpecialty::Military | LeaderSpecialty::Religious => "a",
            LeaderSpecialty::Engineer | LeaderSpecialty::Education => "an",
        };
        format!("{article} {}", self.title())
    }
}

/// The stage of life a leader is in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LeaderStage {
    YoungAdult,
    MiddleAged,
    Old,
}

impl LeaderStage {
    /// The wire id.
    pub fn token(self) -> &'static str {
        match self {
            LeaderStage::YoungAdult => "young_adult",
            LeaderStage::MiddleAged => "middle_aged",
            LeaderStage::Old => "old",
        }
    }

    /// The stage at `turn` of a leader who becomes middle aged on `middle_turn` and old on
    /// `old_turn`.
    fn at(turn: u64, middle_turn: i64, old_turn: i64) -> Self {
        let turn = turn_signed(turn);
        if turn >= old_turn {
            LeaderStage::Old
        } else if turn >= middle_turn {
            LeaderStage::MiddleAged
        } else {
            LeaderStage::YoungAdult
        }
    }
}

/// Where a leader was earned: their affiliation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LeaderHome {
    Band(BandId),
    Tribe(TribeId),
    City(CityId),
    Unit(UnitId),
}

/// A post a leader can hold.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LeaderPost {
    Band(BandId),
    Tribe(TribeId),
    Unit(UnitId),
}

/// **What a leader, or a bank of points, has behind it**, in battle points. A leader's statistics
/// are worked out from it by config ([`crate::command_config::CommandConfig::gifts`]).
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Deeds {
    pub attacked: f64,
    pub defended: f64,
    pub commanded: f64,
}

impl Deeds {
    /// Points earned fighting on the side that defends, or the one that attacks.
    pub fn fought(points: f64, defends: bool) -> Self {
        let mut deeds = Self::default();
        if defends {
            deeds.defended = points;
        } else {
            deeds.attacked = points;
        }
        deeds
    }

    /// Points earned commanding from a headquarters.
    pub fn commanding(points: f64) -> Self {
        Self {
            commanded: points,
            ..Self::default()
        }
    }

    pub fn add(&mut self, other: Self) {
        self.attacked += other.attacked;
        self.defended += other.defended;
        self.commanded += other.commanded;
    }

    /// All three figures times `factor`.
    pub fn scaled(self, factor: f64) -> Self {
        Self {
            attacked: self.attacked * factor,
            defended: self.defended * factor,
            commanded: self.commanded * factor,
        }
    }

    /// **Take `share` of these deeds** (held to `[0, 1]`), keeping the rest.
    pub fn take_share(&mut self, share: f64) -> Self {
        let share = share.clamp(0.0, 1.0);
        let taken = self.scaled(share);
        *self = self.scaled(1.0 - share);
        taken
    }

    /// The three figures weighted by `weights`, summed.
    pub fn weighted(&self, weights: &Self) -> f64 {
        self.attacked * weights.attacked
            + self.defended * weights.defended
            + self.commanded * weights.commanded
    }

    pub fn is_empty(&self) -> bool {
        *self == Self::default()
    }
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
    /// Where a leader earned in a unit is at home once that unit is gone: its guard's tribe, else
    /// its home band. Refreshed while the unit stands.
    pub unit_fallback: Option<LeaderHome>,
    /// The stage of life they are in, which sets their chance of dying ([`death_chance`]). Moved on
    /// by [`LeaderRegistry::advance_stages`].
    pub stage: LeaderStage,
    /// The turns they become middle aged and old; either may be before the world began.
    pub middle_turn: i64,
    pub old_turn: i64,
    /// What they have done, which their statistics are read from.
    pub deeds: Deeds,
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

/// **The best of `leaders` at one kind of work**: the most experience in `specialty`, then
/// [`most_experienced`].
pub fn best_in<'a>(
    leaders: impl IntoIterator<Item = &'a Leader>,
    specialty: LeaderSpecialty,
) -> Option<&'a Leader> {
    leaders.into_iter().max_by(|a, b| {
        a.experience_in(specialty)
            .total_cmp(&b.experience_in(specialty))
            .then_with(|| a.total_experience().total_cmp(&b.total_experience()))
            .then_with(|| b.id.cmp(&a.id))
    })
}

/// A turn number on the signed scale births are kept on.
fn turn_signed(turn: u64) -> i64 {
    i64::try_from(turn).unwrap_or(i64::MAX)
}

/// The salts that keep a leader's draws apart from each other and from [`death_draw`].
const AGE_AT_APPEARING_SALT: u64 = 0x6C65_6164_6167_6531;
const MIDDLE_AGE_SALT: u64 = 0x6C65_6164_6D69_6464;
const OLD_AGE_SALT: u64 = 0x6C65_6164_6F6C_6461;
const TURN_DEATH_SALT: u64 = 0x6C65_6164_7475_726E;

/// **The levers a new leader's life is drawn from**: how old they are when they appear, and the ages
/// middle age and old age begin.
#[derive(Debug, Clone, Copy)]
pub struct LeaderClock {
    youngest: u32,
    oldest: u32,
    middle_age: u32,
    old_age: u32,
    stage_spread: f64,
}

impl LeaderClock {
    pub fn new(leadership: &LeadershipConfig) -> Self {
        Self {
            youngest: leadership.leader_age_youngest,
            oldest: leadership.leader_age_oldest,
            middle_age: leadership.leader_middle_age,
            old_age: leadership.leader_old_age,
            stage_spread: leadership.leader_stage_spread,
        }
    }

    /// [`Self::new`] off a world's config; `None` for a world without it.
    pub fn of_world(world: &World) -> Option<Self> {
        Some(Self::new(
            &world.get_resource::<LeadershipConfigHandle>()?.get(),
        ))
    }

    /// `(middle_turn, old_turn)` of leader `id`, appearing on `turn`: a pure function of the seed
    /// and the id. Whole turns, with old age after both middle age and the day they appear.
    fn draw(&self, seed: u64, id: LeaderId, turn: u64) -> (i64, i64) {
        let span = u64::from(self.oldest.saturating_sub(self.youngest)) + 1;
        let age = i64::from(self.youngest)
            + ((unit_draw(seed ^ AGE_AT_APPEARING_SALT, id) * span as f64) as u64).min(span - 1)
                as i64;
        let begins = |usual: u32, salt: u64| {
            let sway = 2.0 * unit_draw(seed ^ salt, id) - 1.0;
            (f64::from(usual) * (1.0 + self.stage_spread * sway)).round() as i64
        };
        let middle = begins(self.middle_age, MIDDLE_AGE_SALT);
        let old = begins(self.old_age, OLD_AGE_SALT)
            .max(middle.saturating_add(1))
            .max(age.saturating_add(1));
        let born = turn_signed(turn).saturating_sub(age);
        (born.saturating_add(middle), born.saturating_add(old))
    }
}

/// What a new leader is made with: a name off the catalog's permutation under the map seed, indexed
/// by leader id, and stages of life drawn from the same two.
#[derive(Clone, Copy)]
pub struct LeaderMaking<'a> {
    pub catalog: &'a LeaderNameCatalog,
    pub map_seed: u64,
    pub clock: LeaderClock,
}

/// What a turn system needs to move leaders about.
#[derive(SystemParam)]
pub struct LeaderParams<'w> {
    pub registry: ResMut<'w, LeaderRegistry>,
    names: Res<'w, LeaderNameCatalogHandle>,
    config: Res<'w, SimulationConfig>,
    leadership: Res<'w, LeadershipConfigHandle>,
}

impl LeaderParams<'_> {
    /// The registry, mutably, beside what a new leader is made with.
    pub fn split(&mut self) -> (&mut LeaderRegistry, LeaderMaking<'_>) {
        let clock = LeaderClock::new(&self.leadership.get());
        (
            &mut self.registry,
            LeaderMaking {
                catalog: self.names.catalog(),
                map_seed: self.config.map_seed,
                clock,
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
    pub fn mint(&mut self, making: LeaderMaking<'_>, new: NewLeader) -> LeaderId {
        let id = LeaderId(self.next_id.max(FIRST_LEADER_ID));
        self.next_id = id.0 + 1;
        let (middle_turn, old_turn) = making.clock.draw(making.map_seed, id, new.turn);
        self.leaders.insert(
            id,
            Leader {
                id,
                name: making.catalog.name_for_leader(making.map_seed, id),
                faction: new.faction,
                specialty: new.specialty,
                home: new.home,
                experience: BTreeMap::from([(new.specialty, new.experience)]),
                earned_turn: new.turn,
                post: None,
                unit_fallback: None,
                stage: LeaderStage::at(new.turn, middle_turn, old_turn),
                middle_turn,
                old_turn,
                deeds: Deeds::default(),
            },
        );
        id
    }

    /// **State when a leader's stages begin, as of `turn`** (a scenario's keys): the turns from it
    /// until middle age and old age, `0` or less for a stage already begun. What is left out keeps
    /// the draw, moved if need be to stay in order with what is stated. No line is written.
    pub fn set_stages(
        &mut self,
        id: LeaderId,
        turn: u64,
        middle_in: Option<i32>,
        old_in: Option<i32>,
    ) {
        let Some(leader) = self.leaders.get_mut(&id) else {
            return;
        };
        let from_now = |turns: i32| turn_signed(turn).saturating_add(i64::from(turns));
        if let Some(turns) = middle_in {
            leader.middle_turn = from_now(turns);
            leader.old_turn = leader.old_turn.max(leader.middle_turn.saturating_add(1));
        }
        if let Some(turns) = old_in {
            leader.old_turn = from_now(turns);
            leader.middle_turn = leader.middle_turn.min(leader.old_turn.saturating_sub(1));
        }
        leader.stage = LeaderStage::at(turn, leader.middle_turn, leader.old_turn);
    }

    /// The leaders who die on `turn`, id order: each one's draw for the turn falls under the chance
    /// of the stage they are in.
    pub fn dying(&self, seed: u64, turn: u64, config: &LeadershipConfig) -> Vec<LeaderId> {
        self.iter()
            .filter(|leader| {
                turn_draw(seed, turn, leader.id)
                    < death_chance(config, leader.stage, turn, leader.old_turn)
            })
            .map(|leader| leader.id)
            .collect()
    }

    /// **Move every leader on to the stage of `turn`**, returning those who became old, id order.
    pub fn advance_stages(&mut self, turn: u64) -> Vec<Leader> {
        let mut old = Vec::new();
        for leader in self.leaders.values_mut() {
            let stage = LeaderStage::at(turn, leader.middle_turn, leader.old_turn);
            if stage > leader.stage {
                leader.stage = stage;
                if stage == LeaderStage::Old {
                    old.push(leader.clone());
                }
            }
        }
        old
    }

    /// Add to what a leader has done.
    pub fn add_deeds(&mut self, id: LeaderId, deeds: Deeds) {
        if let Some(leader) = self.leaders.get_mut(&id) {
            leader.deeds.add(deeds);
        }
    }

    /// Add `points` of experience to a leader.
    pub fn add_experience(&mut self, id: LeaderId, specialty: LeaderSpecialty, points: f64) {
        if let Some(leader) = self.leaders.get_mut(&id) {
            *leader.experience.entry(specialty).or_insert(0.0) += points;
        }
    }

    /// **A leader dies**: the person is gone, and with them whatever post they held.
    pub fn die(&mut self, id: LeaderId) -> Option<Leader> {
        self.leaders.remove(&id)
    }

    /// Send a leader to the pool.
    pub fn release(&mut self, id: LeaderId) {
        self.set_post(id, None);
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
    making: LeaderMaking<'_>,
    leadership: &mut BandLeadership,
    band: BandId,
    faction: FactionId,
    specialty: LeaderSpecialty,
    axis_value: f32,
    experience: f64,
    turn: u64,
) -> BandLeader {
    let id = registry.mint(
        making,
        NewLeader {
            faction,
            specialty,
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

/// **FILL A VACATED BAND POST**: the pool leader of the band's people best at organising work, else
/// a new Civic leader raised from the band with no experience (which counts neither in
/// `leaders_earned` nor against the bank). A led band is never leaderless.
pub fn fill_band_post(
    registry: &mut LeaderRegistry,
    making: LeaderMaking<'_>,
    leadership: &mut BandLeadership,
    band: BandId,
    faction: FactionId,
    turn: u64,
) -> Option<BandLeader> {
    let kind = leadership.leader.as_ref()?.kind;
    let pooled = best_in(registry.pool_of(faction), LeaderSpecialty::Civic).map(|leader| leader.id);
    let id = pooled.unwrap_or_else(|| {
        registry.mint(
            making,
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
    let earned = std::mem::take(&mut leadership.unposted_experience);
    if let Some(leader) = &leadership.leader {
        for (specialty, points) in earned {
            registry.add_experience(leader.id, specialty, points);
        }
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
    let clock = LeaderClock::of_world(world)?;
    let mut leadership = world
        .get::<BandLeadership>(entity)
        .cloned()
        .unwrap_or_default();
    let mut registry = world.resource_mut::<LeaderRegistry>();
    dismiss_band_leader(&mut registry, &leadership);
    let id = registry.mint(
        LeaderMaking {
            catalog: &catalog,
            map_seed,
            clock,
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
pub fn tribe_post_stands(registry: &LeaderRegistry, tribe: &Tribe) -> bool {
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

/// **SETTLE THE UNIT POSTS AND UNIT HOMES AGAINST THE ARMY**: a unit removed, or now another
/// people's, sends its leader to the pool and leaves those earned in it at home with its guard's
/// tribe, else its home band.
pub fn reconcile_units(registry: &mut LeaderRegistry, oob: &OrderOfBattle) {
    let standing =
        |unit: UnitId, faction: FactionId| oob.get(unit).filter(|found| found.faction == faction);
    for leader in registry.leaders.values_mut() {
        if let Some(LeaderPost::Unit(unit)) = leader.post {
            if standing(unit, leader.faction).is_none() {
                leader.post = None;
            }
        }
        let LeaderHome::Unit(home) = leader.home else {
            continue;
        };
        match standing(home, leader.faction) {
            Some(unit) => {
                let guard = oob
                    .guard_above(home)
                    .and_then(|guard| oob.get(guard))
                    .and_then(|guard| guard.tribe)
                    .map(LeaderHome::Tribe);
                let band = unit
                    .band
                    .or_else(|| {
                        let squad = oob.soldier_units_under(home).first().copied()?;
                        oob.get(squad)?.band
                    })
                    .map(LeaderHome::Band);
                leader.unit_fallback = guard.or(band).or(leader.unit_fallback);
            }
            None => {
                if let Some(fallback) = leader.unit_fallback {
                    leader.home = fallback;
                }
            }
        }
    }
}

/// [`reconcile_units`] over a world.
pub fn reconcile_units_world(world: &mut World) {
    if !world.contains_resource::<LeaderRegistry>() {
        return;
    }
    world.resource_scope(|world, mut registry: Mut<LeaderRegistry>| {
        if let Some(oob) = world.get_resource::<OrderOfBattle>() {
            reconcile_units(&mut registry, oob);
        }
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
    let army = world.get_resource::<OrderOfBattle>();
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
            Some(LeaderPost::Unit(id)) => army
                .and_then(|army| army.get(id))
                .is_some_and(|unit| unit.faction == leader.faction),
        };
        if !agrees {
            return Err(format!("leader {:?} holds a post that disagrees", leader));
        }
    }
    let mut unit_posts = std::collections::BTreeSet::new();
    for leader in registry.iter() {
        if let Some(LeaderPost::Unit(unit)) = leader.post {
            if !unit_posts.insert(unit) {
                return Err(format!("unit {} has two leaders", unit.0));
            }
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
            "{}, {}, has risen in {place}",
            leader.name,
            leader.specialty.title_with_article()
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

/// The shortest wait a stand-in line names.
const SHORTEST_WAIT_TURNS: u32 = 1;

/// "1 turn" / "5 turns".
pub(crate) fn turns_phrase(turns: u32) -> String {
    match turns {
        1 => "1 turn".to_string(),
        _ => format!("{turns} turns"),
    }
}

/// A leader took a tribe's post (settled) or began acting for it. `place` is
/// `CityRegistry::title_of_tribe`.
pub fn tribe_posted_entry(
    tick: u64,
    tribe: &Tribe,
    place: &str,
    acting_turns: u32,
) -> CommandEventEntry {
    let leader = &tribe.leader;
    let verb = if leader.kind.is_council() {
        "speaks for"
    } else {
        "leads"
    };
    let label = if leader.acting {
        // What is left of the stand-in's wait; a wait that is up reads as the next turn.
        let waited = u32::try_from(tick.saturating_sub(leader.since_turn)).unwrap_or(u32::MAX);
        let left = acting_turns.saturating_sub(waited).max(SHORTEST_WAIT_TURNS);
        format!(
            "{} takes over {} in {}",
            leader.name,
            place,
            turns_phrase(left)
        )
    } else {
        format!("{} now {verb} {place}", leader.name)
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
// Life stages
// ---------------------------------------------------------------------------------------------

/// Where a leader stands, as the lines about their life name it.
#[derive(Debug, Clone)]
pub enum Station {
    Band {
        band: BandId,
        name: String,
        council: bool,
        /// The band is a city's ward, whose chief is its alderman.
        ward: bool,
    },
    Tribe {
        tribe: TribeId,
        /// "the Velmar tribe", or the city's title.
        title: String,
        council: bool,
        seat: Option<BandId>,
    },
    Unit {
        unit: UnitId,
        name: String,
        band: Option<BandId>,
    },
    Pool {
        home: Option<BandId>,
    },
}

impl Station {
    /// The clause that says who is meant, in the present for a notice and the past for a death.
    fn clause(&self, past: bool) -> String {
        let leads = if past { "led" } else { "leads" };
        let speaks = if past { "spoke for" } else { "speaks for" };
        match self {
            Station::Band {
                name,
                council: true,
                ..
            } => format!("who {speaks} {name}"),
            Station::Band { name, ward, .. } => {
                let title = if *ward { "alderman" } else { "chief" };
                format!("{title} of {name}")
            }
            Station::Tribe { title, council, .. } => {
                let verb = if *council { speaks } else { leads };
                format!("who {verb} {title}")
            }
            Station::Unit { name, .. } => format!("who {leads} {name}"),
            Station::Pool { .. } => {
                let has = if past { "had" } else { "has" };
                format!("who {has} no post")
            }
        }
    }

    /// `post=<kind>` and the post's id.
    fn detail(&self) -> String {
        match self {
            Station::Band { band, .. } => format!("post=band band={}", band.0),
            Station::Tribe { tribe, .. } => format!("post=tribe tribe={}", tribe.0),
            Station::Unit { unit, .. } => format!("post=unit unit={}", unit.0),
            Station::Pool { .. } => "post=pool".to_string(),
        }
    }

    /// The band the line is filed under.
    fn filed_under(&self) -> Option<BandId> {
        match self {
            Station::Band { band, .. } => Some(*band),
            Station::Tribe { seat, .. } => *seat,
            Station::Unit { band, .. } => *band,
            Station::Pool { home } => *home,
        }
    }

    fn entry(
        &self,
        tick: u64,
        kind: CommandEventKind,
        faction: FactionId,
        label: String,
        detail: String,
    ) -> CommandEventEntry {
        let entry = CommandEventEntry::new(tick, kind, faction, label, Some(detail));
        match self.filed_under() {
            Some(band) => entry.with_band(band),
            None => entry,
        }
    }
}

/// The `leader= name=` head and `post=` tail every line about a leader's life carries.
fn life_detail(leader: &Leader, station: &Station, cause: Option<&str>) -> String {
    let cause = cause.map_or_else(String::new, |cause| format!("cause={cause} "));
    format!(
        "leader={} name={} {cause}{}",
        leader.id.0,
        leader.name,
        station.detail()
    )
}

/// "<Name>, chief of <band>, has grown old."
pub fn old_entry(tick: u64, leader: &Leader, station: &Station) -> CommandEventEntry {
    let label = format!("{}, {}, has grown old.", leader.name, station.clause(false));
    station.entry(
        tick,
        CommandEventKind::LeaderOld,
        leader.faction,
        label,
        life_detail(leader, station, None),
    )
}

/// "<Name>, chief of <band>, has died of old age. <Next> leads now.", "has died suddenly" for one
/// not yet old: `next` is who took a band's post.
pub fn died_entry(
    tick: u64,
    leader: &Leader,
    station: &Station,
    next: Option<&BandLeader>,
) -> CommandEventEntry {
    let (how, cause) = if leader.stage == LeaderStage::Old {
        ("of old age", "age")
    } else {
        ("suddenly", "sudden")
    };
    let mut label = format!("{}, {}, has died {how}.", leader.name, station.clause(true));
    let mut detail = life_detail(leader, station, Some(cause));
    if let Some(next) = next {
        if next.kind.is_council() {
            label.push_str(&format!(" {} speaks for it now.", next.name));
        } else {
            label.push_str(&format!(" {} leads now.", next.name));
        }
        detail.push_str(&format!(" next={} next_name={}", next.id.0, next.name));
    }
    station.entry(
        tick,
        CommandEventKind::LeaderDied,
        leader.faction,
        label,
        detail,
    )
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
/// back to an acting one. `target` `None` is the pool, which only a unit's leader can be sent to:
/// a band, a tribe and a city are never left without one. Every post taken goes on the feed once,
/// here. A refusal changes nothing.
pub fn assign_leader(
    world: &mut World,
    faction: FactionId,
    leader: LeaderId,
    target: impl Into<Option<LeaderPost>>,
    fill: Option<LeaderId>,
) -> Result<(), LeaderRefusal> {
    let target = target.into();
    crate::army::sync_order_of_battle_world(world);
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
        None => match person.post {
            Some(LeaderPost::Unit(_)) => (String::new(), None),
            None => return refuse(format!("{} is already in the pool.", person.name)),
            Some(_) => {
                return refuse(format!(
                    "{} leads there until somebody takes over; choose who.",
                    person.name
                ))
            }
        },
        Some(LeaderPost::Unit(unit)) => {
            let Some(found) = world
                .resource::<OrderOfBattle>()
                .get(unit)
                .filter(|found| found.faction == faction)
            else {
                return refuse("That unit is not one of your people's.");
            };
            if !matches!(
                found.kind,
                UnitKind::Guard | UnitKind::Unit | UnitKind::Squad
            ) {
                return refuse("That unit cannot have a leader of its own.");
            }
            (
                crate::army::orders::describe(world, unit),
                holder_of(world.resource::<LeaderRegistry>(), LeaderPost::Unit(unit)),
            )
        }
        Some(LeaderPost::Band(band)) => {
            let Some((_, leadership, name)) = band_of(world, faction, band) else {
                return refuse("That band is not one of your people's.");
            };
            let Some(holder) = leadership
                .leader
                .as_ref()
                .filter(|_| leadership.ever_earned() > 0)
            else {
                return refuse(format!("{name} has not earned a leader yet."));
            };
            (name, Some(holder.id))
        }
        Some(LeaderPost::Tribe(id)) => {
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
    if target.is_some() && person.post == target {
        return refuse(format!("{} already leads {place}.", person.name));
    }
    check_move(world, &person, target)?;

    // The band post the leader leaves, and whether `fill` may take it.
    let source = person.post;
    let source_band = match source {
        Some(LeaderPost::Band(band)) => Some(band),
        _ => None,
    };
    let source_unit = match source {
        Some(LeaderPost::Unit(unit)) => Some(unit),
        _ => None,
    };
    if let Some(fill) = fill {
        if source_band.is_none() && source_unit.is_none() {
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
        if let Some(unit) = source_unit {
            // The replacement is at home, so the unit left behind has to be reachable.
            let mut replacement = world.resource::<LeaderRegistry>().get(fill).cloned();
            if let Some(replacement) = replacement.as_mut() {
                replacement.post = None;
                check_move(world, replacement, Some(LeaderPost::Unit(unit)))?;
            }
        }
    }

    // Move.
    world
        .resource_mut::<LeaderRegistry>()
        .set_post(leader, None);
    match target {
        None => {
            world
                .resource_mut::<CommandEventLog>()
                .push(CommandEventEntry::new(
                    tick,
                    CommandEventKind::LeaderPosted,
                    faction,
                    format!("{} is in the pool", person.name),
                    Some(format!("leader={} name={}", leader.0, person.name)),
                ));
        }
        Some(LeaderPost::Unit(unit)) => {
            seat_in_unit(world, unit, leader, tick);
        }
        Some(LeaderPost::Band(band)) => {
            let Some((entity, mut leadership, _)) = band_of(world, faction, band) else {
                return refuse("That band is not one of your people's.");
            };
            let Some(kind) = leadership.leader.as_ref().map(|holder| holder.kind) else {
                return refuse("That band has not earned a leader yet.");
            };
            let mut registry = world.resource_mut::<LeaderRegistry>();
            flush_experience(&mut registry, &mut leadership);
            let taken = seat_in_band(&mut registry, &mut leadership, band, leader, kind, tick);
            world.entity_mut(entity).insert(leadership);
            world
                .resource_mut::<CommandEventLog>()
                .push(band_posted_entry(tick, faction, band, &taken));
        }
        Some(LeaderPost::Tribe(id)) => {
            world.resource_scope(|world, mut tribes: Mut<TribeRegistry>| {
                if let Some(tribe) = tribes.get_mut(id) {
                    let mut registry = world.resource_mut::<LeaderRegistry>();
                    settle_in_tribe(&mut registry, tribe, leader, tick);
                    let acting_turns = world
                        .resource::<LeadershipConfigHandle>()
                        .get()
                        .acting_leader_turns;
                    let place = world.resource::<CityRegistry>().title_of_tribe(tribe);
                    let entry = tribe_posted_entry(tick, tribe, &place, acting_turns);
                    world.resource_mut::<CommandEventLog>().push(entry);
                }
            });
        }
    }
    if let Some(band) = source_band {
        if let Some((entity, mut leadership, _)) = band_of(world, faction, band) {
            let catalog = world.resource::<LeaderNameCatalogHandle>().get();
            let making = LeaderMaking {
                catalog: &catalog,
                map_seed: world.resource::<SimulationConfig>().map_seed,
                clock: LeaderClock::new(&world.resource::<LeadershipConfigHandle>().get()),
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
                _ => fill_band_post(&mut registry, making, &mut leadership, band, faction, tick),
            };
            world.entity_mut(entity).insert(leadership);
            if let Some(taken) = taken {
                world
                    .resource_mut::<CommandEventLog>()
                    .push(band_posted_entry(tick, faction, band, &taken));
            }
        }
    }
    if let (Some(unit), Some(fill)) = (source_unit, fill) {
        seat_in_unit(world, unit, fill, tick);
    }
    uphold_tribes(world, faction);
    crate::city::sync_mayors(world);
    crate::leader_work::refresh_leader_work_world(world);
    Ok(())
}

/// Whoever holds `post`: the one lookup of who stands in a post, for a unit's included.
pub(crate) fn holder_of(registry: &LeaderRegistry, post: LeaderPost) -> Option<LeaderId> {
    registry
        .iter()
        .find(|leader| leader.post == Some(post))
        .map(|leader| leader.id)
}

/// Whether `unit` is in a battle still being fought: a soldier unit by its own group or among a
/// camp's defenders, a headquarters by a battle on its hex.
fn unit_in_battle(world: &World, standing: &Standing, unit: UnitId) -> bool {
    let Some(found) = world.resource::<OrderOfBattle>().get(unit) else {
        return false;
    };
    if let Some(headquarters) = &found.headquarters {
        return crate::army::headquarters::battle_on_hex(world, standing, headquarters.tile);
    }
    world
        .get_resource::<crate::battle::Battles>()
        .is_some_and(|battles| {
            battles
                .by_id
                .values()
                .filter(|battle| battle.outcome.is_none())
                .any(|battle| {
                    battle.groups.iter().any(|g| g.unit == Some(unit))
                        || battle.defenders.iter().any(|(id, _)| *id == unit)
                })
        })
}

/// Whether `unit`, or its headquarters, is on a walk.
fn unit_walking(world: &World, standing: &Standing, unit: UnitId) -> bool {
    let oob = world.resource::<OrderOfBattle>();
    let Some(found) = oob.get(unit) else {
        return false;
    };
    match &found.headquarters {
        Some(headquarters) => crate::army::headquarters::goal_tile(oob, standing, headquarters)
            .is_some_and(|goal| goal != headquarters.tile),
        None => found.station_walk.is_some(),
    }
}

/// **Whether `person` can go from where they are to `target`** (`None` = the pool): word of a new post does not travel,
/// so a unit away from its people's camps is taken only by a leader standing with it, and a leader
/// out with a unit stays with it.
fn check_move(
    world: &mut World,
    person: &Leader,
    target: Option<LeaderPost>,
) -> Result<(), LeaderRefusal> {
    let present = match person.post {
        Some(LeaderPost::Unit(unit)) => Some(unit),
        _ => None,
    };
    let taken = match target {
        Some(LeaderPost::Unit(unit)) => Some(unit),
        _ => None,
    };
    if present.is_none() && taken.is_none() {
        return Ok(());
    }
    let standing = Standing::of_world(world);
    let oob = world.resource::<OrderOfBattle>();
    let taken_at = taken.and_then(|unit| standing.unit_tile(oob, unit));
    // Where the person is: with their unit, or in their band's camp; a pool leader is at home.
    let stands_at = match person.post {
        Some(LeaderPost::Unit(unit)) => standing.unit_tile(oob, unit),
        Some(LeaderPost::Band(band)) => standing.camps.get(&band).map(|(_, at)| *at),
        Some(LeaderPost::Tribe(tribe)) => world
            .get_resource::<TribeRegistry>()
            .and_then(|tribes| tribes.get(tribe))
            .and_then(|tribe| standing.camps.get(&tribe.seat))
            .map(|(_, at)| *at),
        None => None,
    };
    let beside = stands_at.is_some() && stands_at == taken_at;
    if taken.is_some_and(|unit| unit_in_battle(world, &standing, unit)) {
        return refuse("That unit is in a battle.");
    }
    if present.is_some_and(|unit| unit_in_battle(world, &standing, unit)) {
        return refuse(format!("{}'s unit is in a battle.", person.name));
    }
    if taken.is_some_and(|unit| unit_walking(world, &standing, unit))
        || present.is_some_and(|unit| unit_walking(world, &standing, unit))
    {
        return refuse("Nobody changes leader on the walk; wait until it arrives.");
    }
    let oob = world.resource::<OrderOfBattle>();
    let out = present.is_some_and(|unit| {
        oob.get(unit).is_some_and(|found| {
            found.is_away()
                || standing
                    .unit_tile(oob, unit)
                    .is_none_or(|at| !standing.is_camp_of(found.faction, at))
        })
    });
    if out && !beside {
        return refuse(format!("{} is out with their unit.", person.name));
    }
    let reachable = taken_at.is_none_or(|at| standing.is_camp_of(person.faction, at));
    if !reachable && !beside {
        return refuse(
            "That unit is away from your camps; only a leader standing with it can take it.",
        );
    }
    Ok(())
}

/// Seat `id` in `unit`'s post (its holder goes to the pool) and tell the feed.
fn seat_in_unit(world: &mut World, unit: UnitId, id: LeaderId, turn: u64) {
    let place = crate::army::orders::describe(world, unit);
    let band = world
        .resource::<OrderOfBattle>()
        .get(unit)
        .and_then(|u| u.band.or_else(|| u.headquarters.as_ref().map(|h| h.band)));
    world
        .resource_mut::<OrderOfBattle>()
        .mark_lost_leader(unit, false);
    let mut registry = world.resource_mut::<LeaderRegistry>();
    registry.vacate(LeaderPost::Unit(unit), id);
    registry.set_post(id, Some(LeaderPost::Unit(unit)));
    let Some(leader) = registry.get(id).cloned() else {
        return;
    };
    let mut entry = CommandEventEntry::new(
        turn,
        CommandEventKind::LeaderPosted,
        leader.faction,
        format!("{} now leads {place}", leader.name),
        Some(format!(
            "leader={} name={} unit={}",
            leader.id.0, leader.name, unit.0
        )),
    );
    if let Some(band) = band {
        entry = entry.with_band(band);
    }
    world.resource_mut::<CommandEventLog>().push(entry);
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
                let acting_turns = world
                    .resource::<LeadershipConfigHandle>()
                    .get()
                    .acting_leader_turns;
                let place = world.resource::<CityRegistry>().title_of_tribe(tribe);
                let tick = world.resource::<SimulationTick>().0;
                let entry = tribe_posted_entry(tick, tribe, &place, acting_turns);
                world.resource_mut::<CommandEventLog>().push(entry);
            }
        }
    });
}

/// A draw in `[0, 1)`, a pure function of `seed` and the leader.
fn unit_draw(seed: u64, leader: LeaderId) -> f64 {
    /// Bits of the draw kept: an `f64` mantissa's worth, so the quotient is exact and below 1.
    const DRAW_BITS: u32 = 53;
    let mixed = crate::hashing::splitmix64(crate::hashing::splitmix64(seed) ^ leader.0);
    (mixed >> (u64::BITS - DRAW_BITS)) as f64 / (1u64 << DRAW_BITS) as f64
}

/// **The chance a leader in `stage` dies on `turn`**: flat while young or middle aged; once old it
/// rises with each turn since `old_turn`, to at most certainty.
pub fn death_chance(
    config: &LeadershipConfig,
    stage: LeaderStage,
    turn: u64,
    old_turn: i64,
) -> f64 {
    match stage {
        LeaderStage::YoungAdult => config.leader_death_young,
        LeaderStage::MiddleAged => config.leader_death_middle,
        LeaderStage::Old => {
            let turns_old = turn_signed(turn).saturating_sub(old_turn).max(0);
            (config.leader_death_old + config.leader_death_old_rise * turns_old as f64).min(1.0)
        }
    }
}

/// **The draw a leader's death on one turn is decided by**: in `[0, 1)`, a pure function of `seed`,
/// the turn and the leader.
fn turn_draw(seed: u64, turn: u64, leader: LeaderId) -> f64 {
    let of_seed = crate::hashing::splitmix64(seed ^ TURN_DEATH_SALT);
    unit_draw(crate::hashing::splitmix64(of_seed ^ turn), leader)
}

/// **The draw a leader's death in battle is decided by**: in `[0, 1)`, a pure function of `seed` and
/// the leader.
pub fn death_draw(seed: u64, leader: LeaderId) -> f32 {
    /// Bits of the draw kept: an `f32` mantissa's worth, so the quotient is exact and below 1.
    const DRAW_BITS: u32 = 24;
    let mixed = crate::hashing::splitmix64(crate::hashing::splitmix64(seed) ^ leader.0);
    (mixed >> (u64::BITS - DRAW_BITS)) as f32 / (1u64 << DRAW_BITS) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEED: u64 = 77;
    const OTHER_SEED: u64 = 78;
    const APPEARS: u64 = 200;
    const PEOPLE: u64 = 2_000;
    const TURNS: u64 = 500;
    /// How far a measured share may sit from the chance it was drawn at, as a share of the chance.
    const TOLERANCE: f64 = 0.05;

    fn config() -> LeadershipConfig {
        LeadershipConfig::default()
    }

    fn ids() -> impl Iterator<Item = LeaderId> {
        (FIRST_LEADER_ID..FIRST_LEADER_ID + PEOPLE).map(LeaderId)
    }

    /// The turns after appearing that each of the first [`PEOPLE`] leaders becomes middle aged and
    /// old under `seed`.
    fn lives(seed: u64) -> Vec<(i64, i64)> {
        let clock = LeaderClock::new(&config());
        ids()
            .map(|id| {
                let (middle, old) = clock.draw(seed, id, APPEARS);
                (middle - turn_signed(APPEARS), old - turn_signed(APPEARS))
            })
            .collect()
    }

    #[test]
    fn the_stage_draws_are_deterministic_and_nobody_appears_old() {
        let drawn = lives(SEED);
        assert_eq!(drawn, lives(SEED));
        assert_ne!(drawn, lives(OTHER_SEED));
        assert!(drawn.iter().all(|(middle, old)| *old > 0 && middle < old));
        // Appearing at 25 to 50, middle age at 34 to 46 and old age at 51 to 69.
        let young = drawn.iter().filter(|(middle, _)| *middle > 0).count();
        assert!(young > 0 && young < drawn.len(), "both stages on appearing");
        assert_eq!(drawn.iter().map(|life| life.1).min(), Some(1));
        assert!(drawn.iter().all(|(_, old)| *old <= 44));
    }

    /// The share of [`PEOPLE`] x [`TURNS`] draws that fall under `chance`.
    fn share_dying(chance: f64) -> f64 {
        let dying = (0..TURNS)
            .flat_map(|turn| ids().map(move |id| turn_draw(SEED, turn, id)))
            .filter(|draw| *draw < chance)
            .count();
        dying as f64 / (PEOPLE * TURNS) as f64
    }

    #[test]
    fn each_stages_share_of_the_dead_is_its_chance() {
        let config = config();
        for chance in [
            config.leader_death_young,
            config.leader_death_middle,
            config.leader_death_old,
        ] {
            let share = share_dying(chance);
            assert!(
                (share - chance).abs() < chance * TOLERANCE,
                "{chance}: {share}"
            );
        }
        assert_eq!((share_dying(0.0), share_dying(1.0)), (0.0, 1.0));
    }

    #[test]
    fn the_draw_differs_by_turn_and_by_leader_and_replays() {
        let one = LeaderId(FIRST_LEADER_ID);
        let by_turn = || {
            (0..TURNS)
                .map(|turn| turn_draw(SEED, turn, one))
                .collect::<Vec<_>>()
        };
        assert_eq!(by_turn(), by_turn());
        assert!(by_turn().windows(2).all(|pair| pair[0] != pair[1]));
        // Turn and id are mixed apart: swapping them is another draw.
        assert_ne!(
            turn_draw(SEED, 3, LeaderId(5)),
            turn_draw(SEED, 5, LeaderId(3))
        );
    }

    #[test]
    fn an_old_leaders_chance_rises_each_turn_to_certainty() {
        let config = config();
        let chance = |turns_old: u64| {
            death_chance(
                &config,
                LeaderStage::Old,
                APPEARS + turns_old,
                turn_signed(APPEARS),
            )
        };
        assert_eq!(chance(0), config.leader_death_old);
        assert_eq!(
            chance(10),
            config.leader_death_old + 10.0 * config.leader_death_old_rise
        );
        assert_eq!(chance(100_000), 1.0);
    }
}
