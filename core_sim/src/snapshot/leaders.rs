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
    leaders::{LeaderHome, LeaderPost, LeaderRegistry, LeaderSpecialty},
    orders::FactionId,
    tribe::{TribeId, TribeRegistry},
};

use super::population::BandNameLookup;

/// Every leader of `viewer`'s people, in id order. `band_post_turns` says when each band's holder
/// took its post.
pub(crate) fn leader_states(
    registry: &LeaderRegistry,
    viewer: FactionId,
    band_names: &BandNameLookup,
    band_post_turns: &HashMap<BandId, u64>,
    tribes: Option<&TribeRegistry>,
    cities: Option<&CityRegistry>,
    unit_name: &dyn Fn(UnitId) -> String,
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
                civic_experience: leader.experience_in(LeaderSpecialty::Civic) as f32,
                military_experience: leader.experience_in(LeaderSpecialty::Military) as f32,
                home_kind,
                home_id,
                home_name,
                post_kind,
                post_id,
                post_name,
                earned_turn: leader.earned_turn,
                since_turn,
            }
        })
        .collect()
}
