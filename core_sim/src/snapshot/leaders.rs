//! The viewer's people's leaders, as the wire's `LeaderState` rows.

use std::collections::HashMap;

use sim_schema::state::{
    LeaderState, LEADER_HOME_BAND, LEADER_HOME_CITY, LEADER_HOME_TRIBE, LEADER_HOME_UNIT,
    LEADER_POST_BAND, LEADER_POST_POOL, LEADER_POST_TRIBE, LEADER_POST_UNIT,
};

use crate::{
    army::UnitId,
    city::CityRegistry,
    components::BandId,
    leader_work::work_help_of,
    leaders::{LeaderHome, LeaderPost, LeaderRegistry, LeaderSpecialty},
    leadership_config::LeadershipConfig,
    orders::FactionId,
    tribe::{TribeId, TribeRegistry},
};

use super::population::BandNameLookup;

/// Every leader of `viewer`'s people, in id order. `band_post_turns` says when each band's holder
/// took its post.
#[allow(clippy::too_many_arguments)] // the registry, every name lookup a row reads and the help levers
pub(crate) fn leader_states(
    registry: &LeaderRegistry,
    viewer: FactionId,
    band_names: &BandNameLookup,
    band_post_turns: &HashMap<BandId, u64>,
    tribes: Option<&TribeRegistry>,
    cities: Option<&CityRegistry>,
    unit_name: &dyn Fn(UnitId) -> String,
    leadership_config: &LeadershipConfig,
) -> Vec<LeaderState> {
    let band_name = |band: BandId| {
        band_names
            .get(&band)
            .filter(|name| !name.is_empty())
            .cloned()
            .unwrap_or_else(|| crate::systems::band_label(band))
    };
    let tribe = |id: TribeId| tribes.and_then(|tribes| tribes.get(id));
    let tribe_name = |id| tribe(id).map_or_else(String::new, |tribe| tribe.name.clone());
    registry
        .iter()
        .filter(|leader| leader.faction == viewer)
        .map(|leader| {
            let (home_kind, home_id, home_name) = match leader.home {
                LeaderHome::Band(band) => (LEADER_HOME_BAND, band.0, band_name(band)),
                LeaderHome::Tribe(id) => (LEADER_HOME_TRIBE, id.0, tribe_name(id)),
                LeaderHome::Unit(id) => (LEADER_HOME_UNIT, id.0, unit_name(id)),
                LeaderHome::City(id) => (
                    LEADER_HOME_CITY,
                    id.0,
                    cities
                        .and_then(|cities| cities.get(id))
                        .map_or_else(String::new, |city| city.name.clone()),
                ),
            };
            let (post_kind, post_id, post_name, since_turn) = match leader.post {
                None => (LEADER_POST_POOL, 0, String::new(), 0),
                Some(LeaderPost::Unit(id)) => (LEADER_POST_UNIT, id.0, unit_name(id), 0),
                Some(LeaderPost::Band(band)) => (
                    LEADER_POST_BAND,
                    band.0,
                    band_name(band),
                    band_post_turns.get(&band).copied().unwrap_or_default(),
                ),
                Some(LeaderPost::Tribe(id)) => (
                    LEADER_POST_TRIBE,
                    id.0,
                    tribe_name(id),
                    tribe(id).map_or(0, |tribe| tribe.leader.since_turn),
                ),
            };
            LeaderState {
                id: leader.id.0,
                name: leader.name.clone(),
                specialty: leader.specialty.token().to_string(),
                specialty_word: leader.specialty.title().to_string(),
                experience: leader.total_experience() as f32,
                experience_by_kind: LeaderSpecialty::ALL
                    .into_iter()
                    .filter(|specialty| leader.experience_in(*specialty) > 0.0)
                    .map(|specialty| sim_schema::LeaderExperienceState {
                        specialty: specialty.token().to_string(),
                        specialty_word: specialty.title().to_string(),
                        points: leader.experience_in(specialty) as f32,
                        help: work_help_of(leadership_config, leader, specialty, false) as f32,
                        help_at_home: work_help_of(leadership_config, leader, specialty, true)
                            as f32,
                    })
                    .collect(),
                home_kind,
                home_id,
                home_name,
                post_kind,
                post_id,
                post_name,
                earned_turn: leader.earned_turn,
                since_turn,
                born_turn: leader.born_turn,
                old: leader.notice_given,
            }
        })
        .collect()
}
