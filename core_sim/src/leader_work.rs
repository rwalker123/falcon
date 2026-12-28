//! **What a leader gives a band, tribe or city** (`.claude/rules/core_sim/leadership.md` -> "What a
//! leader gives a band, tribe or city"): work of a kind goes better where a leader of that
//! experience leads. The army's help is its own (`crate::leader_help`).
//!
//! One seam answers "how much better does this kind of work go here",
//! [`BandLeadership::work_help`]; every consumer asks it. The figures are struck by
//! [`refresh_leader_work`] at the end of a turn and after an assignment, and held until the next, so
//! the turn works the figure the last published frame forecast with.

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    city::{CityId, CityRegistry},
    components::{BandBench, BandId, ResidentBand},
    leaders::{Leader, LeaderHome, LeaderRegistry, LeaderSpecialty},
    leadership::BandLeadership,
    leadership_config::{LeadershipConfig, LeadershipConfigHandle},
    tribe::{TribeId, TribeRegistry},
};

/// One kind's help at a band, by where it comes from.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct WorkHelp {
    /// The band's own leader's.
    pub from_band_leader: f64,
    /// Its settled tribe leader's, at the level share.
    pub from_tribe_leader: f64,
}

impl WorkHelp {
    pub fn total(self) -> f64 {
        self.from_band_leader + self.from_tribe_leader
    }
}

/// A post that helps work: a band's or a tribe's. A city's post is its tribe's.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WorkPost {
    Band(BandId),
    Tribe(TribeId),
}

/// **Whether a leader is at home in `post`**: the home is the post itself, a band of that tribe or
/// city, or the tribe or city that band is in. A unit home counts as where the leader goes back to
/// when the unit is gone.
pub fn at_home(
    leader: &Leader,
    post: WorkPost,
    tribes: Option<&TribeRegistry>,
    cities: Option<&CityRegistry>,
) -> bool {
    let home = match leader.home {
        LeaderHome::Unit(_) => leader.unit_fallback,
        home => Some(home),
    };
    let Some(home) = home else {
        return false;
    };
    let tribe_of = |band| tribes.and_then(|tribes| tribes.tribe_of(band).map(|tribe| tribe.id));
    let city_of = |band| cities.and_then(|cities| cities.city_of(band).map(|city| city.id));
    let city_on = |tribe| -> Option<CityId> {
        cities.and_then(|cities| cities.city_of_tribe(tribe).map(|city| city.id))
    };
    match (home, post) {
        (LeaderHome::Band(home), WorkPost::Band(band)) => home == band,
        (LeaderHome::Band(home), WorkPost::Tribe(id)) => {
            tribe_of(home) == Some(id)
                || city_of(home).is_some_and(|city| city_on(id) == Some(city))
        }
        (LeaderHome::Tribe(home), WorkPost::Band(band)) => tribe_of(band) == Some(home),
        (LeaderHome::Tribe(home), WorkPost::Tribe(id)) => home == id,
        (LeaderHome::City(home), WorkPost::Band(band)) => city_of(band) == Some(home),
        (LeaderHome::City(home), WorkPost::Tribe(id)) => city_on(id) == Some(home),
        (LeaderHome::Unit(_), _) => false,
    }
}

/// **One leader's own work help for a kind**: their experience in that kind only, more at home.
/// Fighting is helped by the army's own rule, so Military gives none here.
pub fn work_help_of(
    config: &LeadershipConfig,
    leader: &Leader,
    specialty: LeaderSpecialty,
    at_home: bool,
) -> f64 {
    if specialty == LeaderSpecialty::Military {
        return 0.0;
    }
    let home = if at_home { config.work_home_bonus } else { 1.0 };
    leader.experience_in(specialty) * config.work_help_per_experience * home
}

/// **Strike every resident band's work help**, each bench's, and each tribe leader's Civic help
/// (the tribe's reach reads it). An acting tribe leader gives the tribe nothing.
pub fn refresh_leader_work(
    config: Res<LeadershipConfigHandle>,
    people: Res<LeaderRegistry>,
    mut tribes: Option<ResMut<TribeRegistry>>,
    cities: Option<Res<CityRegistry>>,
    mut bands: Query<(&BandId, &mut BandLeadership, Option<&mut BandBench>), With<ResidentBand>>,
) {
    let config = config.get();
    let cities = cities.as_deref();
    // Each settled tribe leader's own help, by kind.
    let mut from_tribe: BTreeMap<TribeId, BTreeMap<LeaderSpecialty, f64>> = BTreeMap::new();
    if let Some(registry) = tribes.as_deref() {
        for tribe in registry.iter() {
            if tribe.leader.acting {
                continue;
            }
            let Some(leader) = people.get(tribe.leader.id) else {
                continue;
            };
            let home = at_home(leader, WorkPost::Tribe(tribe.id), Some(registry), cities);
            from_tribe.insert(
                tribe.id,
                LeaderSpecialty::ALL
                    .into_iter()
                    .map(|kind| (kind, work_help_of(&config, leader, kind, home)))
                    .collect(),
            );
        }
    }
    for (band, mut leadership, bench) in bands.iter_mut() {
        let registry = tribes.as_deref();
        let own = leadership
            .leader
            .as_ref()
            .and_then(|held| people.get(held.id))
            .map(|leader| {
                (
                    leader,
                    at_home(leader, WorkPost::Band(*band), registry, cities),
                )
            });
        let above = registry
            .and_then(|registry| registry.tribe_of(*band))
            .and_then(|tribe| from_tribe.get(&tribe.id));
        let mut struck = BTreeMap::new();
        for kind in LeaderSpecialty::ALL {
            let from_band_leader = own.map_or(0.0, |(leader, home)| {
                work_help_of(&config, leader, kind, home)
            });
            let tribes_own = above.and_then(|kinds| kinds.get(&kind)).copied();
            // Civic is a leader's own reach: it is never shared down a level or summed.
            let share = if kind == LeaderSpecialty::Civic {
                1.0
            } else {
                config.work_level_share
            };
            let help = WorkHelp {
                from_band_leader,
                from_tribe_leader: tribes_own.unwrap_or(0.0) * share,
            };
            if help.total() > 0.0 {
                struck.insert(kind, help);
            }
        }
        if leadership.work_help != struck {
            leadership.work_help = struck;
        }
        if let Some(mut bench) = bench {
            let help = leadership.work_help(LeaderSpecialty::Engineer) as f32;
            if bench.leader_help != help {
                bench.leader_help = help;
            }
        }
    }
    if let Some(registry) = tribes.as_deref_mut() {
        let ids: Vec<TribeId> = registry.iter().map(|tribe| tribe.id).collect();
        for id in ids {
            let help = from_tribe
                .get(&id)
                .and_then(|kinds| kinds.get(&LeaderSpecialty::Civic))
                .copied()
                .unwrap_or(0.0);
            if let Some(tribe) = registry.get_mut(id) {
                tribe.civic_help = help;
            }
        }
    }
}

/// [`refresh_leader_work`] over a world, after a command or a load moves a post.
pub fn refresh_leader_work_world(world: &mut World) {
    if world.contains_resource::<LeaderRegistry>()
        && world.contains_resource::<LeadershipConfigHandle>()
    {
        bevy::ecs::system::RunSystemOnce::run_system_once(world, refresh_leader_work);
    }
}
