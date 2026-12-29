//! **A people sees a wild pack** (Predators Phase 4, `docs/plan_predators.md`; the pattern is
//! [`super::sighting`]). A wild carnivore with `aggression > 0` is *sighted* by a people when its tile
//! is `Active` on that people's map. It is not a unit, so it has its own set, never a `unit_attack`
//! target. The set remembers the turn a pack entered sight and which of the people's camps it has set
//! off for, and the sweep tells the people once on entry (`predator_sighted`) and once when a sighted
//! pack first sets off for one of its camps (`predator_closing`).

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use super::sighting::compass_word;
use crate::components::{BandId, BandName, PopulationCohort, ResidentBand, Tile};
use crate::fauna::HerdRegistry;
use crate::fauna_config::{capitalize_first, Diet, FaunaConfigHandle};
use crate::grid_utils::hex_distance_wrapped;
use crate::orders::{FactionId, FactionRegistry};
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::visibility::VisibilityLedger;

/// **One wild pack a people has sighted.**
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SightedPack {
    /// The species' display name when sighted.
    pub species: String,
    pub tile: UVec2,
    /// The turn it entered this people's sighted set (unchanged while it stays in).
    pub first_seen_turn: u64,
    /// The people's own camp the pack has set off for (its `Herd::raid_target`), filled only while the
    /// pack is in sight.
    pub closing_band: Option<BandId>,
}

/// **What each people has sighted of the wild packs**, as of the last Visibility stage. State, not
/// derived: the next turn's edge trigger reads it and `first_seen_turn` is a fact nothing rebuilds.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SightedPacks {
    pub by_people: BTreeMap<FactionId, BTreeMap<String, SightedPack>>,
}

impl SightedPacks {
    /// Every pack `people` has in sight, in herd-id order.
    pub fn of_people(&self, people: FactionId) -> impl Iterator<Item = (&String, &SightedPack)> {
        self.by_people.get(&people).into_iter().flatten()
    }

    /// The camp of `people`'s own that the pack `herd_id` has set off for, while they can see it.
    pub fn heading_for(&self, people: FactionId, herd_id: &str) -> Option<BandId> {
        self.by_people.get(&people)?.get(herd_id)?.closing_band
    }
}

/// One camp as the sweep reads it: its id, name, people and tile.
type Camp = (BandId, String, FactionId, UVec2);

/// **Rebuild every people's sighted packs and tell each of what just came into sight or set off for
/// one of its camps.** Runs in the Visibility stage beside `advance_sightings`, after the sweep has
/// settled this turn's `Active` tiles.
#[allow(clippy::too_many_arguments)]
pub fn advance_pack_sightings(
    tick: Res<SimulationTick>,
    config: Res<SimulationConfig>,
    fauna_config: Res<FaunaConfigHandle>,
    visibility: Res<VisibilityLedger>,
    registry: Res<FactionRegistry>,
    herds: Res<HerdRegistry>,
    mut sighted: ResMut<SightedPacks>,
    mut events: ResMut<CommandEventLog>,
    bands: Query<(&BandId, &BandName, &PopulationCohort), With<ResidentBand>>,
    tiles: Query<&Tile>,
) {
    let (width, wrap) = (config.grid_size.x, config.map_topology.wrap_horizontal);
    let fauna = fauna_config.get();
    let camps: Vec<Camp> = {
        let mut camps: Vec<Camp> = bands
            .iter()
            .filter_map(|(id, name, cohort)| {
                let pos = tiles.get(cohort.current_tile).ok()?.position;
                Some((*id, name.0.clone(), cohort.faction, pos))
            })
            .collect();
        camps.sort_by_key(|(id, ..)| *id);
        camps
    };
    // The wild packs worth sighting, in registry order.
    let packs: Vec<(&crate::fauna::Herd, &str)> = herds
        .herds
        .iter()
        .filter(|herd| herd.owner.is_none() && !herd.is_corralled())
        .filter_map(|herd| {
            let def = fauna.species_by_display(&herd.species)?;
            (def.diet == Diet::Carnivore && def.aggression > 0.0)
                .then_some((herd, fauna.species_key_by_display(&herd.species)?))
        })
        .collect();

    let mut next: BTreeMap<FactionId, BTreeMap<String, SightedPack>> = BTreeMap::new();
    for &people in registry.factions() {
        let own: Vec<&Camp> = camps.iter().filter(|(_, _, f, _)| *f == people).collect();
        let mut set: BTreeMap<String, SightedPack> = BTreeMap::new();
        for &(herd, key) in &packs {
            let pos = herd.current_pos;
            if config.fog_enabled && !visibility.is_visible(people, pos.x, pos.y) {
                continue;
            }
            let previous = sighted
                .by_people
                .get(&people)
                .and_then(|packs| packs.get(&herd.id));
            let closing_camp = herd
                .raid_target
                .and_then(|target| own.iter().find(|(id, ..)| *id == target).copied());
            let entry = SightedPack {
                species: herd.species.clone(),
                tile: pos,
                first_seen_turn: previous.map_or(tick.0, |p| p.first_seen_turn),
                closing_band: closing_camp.map(|(id, ..)| *id),
            };
            let nearest = || {
                own.iter()
                    .min_by_key(|(id, _, _, camp)| {
                        (hex_distance_wrapped(*camp, pos, width, wrap), *id)
                    })
                    .copied()
            };
            let animals = fauna
                .species_by_display(&herd.species)
                .map(|def| capitalize_first(def.animal_plural_or()))
                .unwrap_or_else(|| herd.species.clone());
            if previous.is_none() {
                events.push(pack_event(
                    CommandEventKind::PredatorSighted,
                    tick.0,
                    people,
                    herd,
                    (key, &animals),
                    nearest(),
                    (width, wrap),
                ));
            }
            if closing_camp.is_some() && previous.is_none_or(|p| p.closing_band.is_none()) {
                events.push(pack_event(
                    CommandEventKind::PredatorClosing,
                    tick.0,
                    people,
                    herd,
                    (key, &animals),
                    closing_camp,
                    (width, wrap),
                ));
            }
            set.insert(herd.id.clone(), entry);
        }
        if !set.is_empty() {
            next.insert(people, set);
        }
    }
    sighted.by_people = next;
}

/// The feed line for one pack: the species, where, and how far and which way from `camp` (the
/// people's nearest camp for a sighting, the camp it set off for for a closing).
fn pack_event(
    kind: CommandEventKind,
    tick: u64,
    people: FactionId,
    herd: &crate::fauna::Herd,
    (species_key, animals): (&str, &str),
    camp: Option<&Camp>,
    (width, wrap): (u32, bool),
) -> CommandEventEntry {
    let pos = herd.current_pos;
    let closing = kind == CommandEventKind::PredatorClosing;
    let mut label = match (closing, camp) {
        (true, Some((_, name, ..))) => {
            format!(
                "{animals} are heading for {name} from ({}, {})",
                pos.x, pos.y
            )
        }
        (true, None) => format!("{animals} are heading for camp from ({}, {})", pos.x, pos.y),
        (false, _) => format!("{animals} sighted at ({}, {})", pos.x, pos.y),
    };
    let mut detail = format!(
        "herd={} species={species_key} x={} y={}",
        herd.id, pos.x, pos.y
    );
    let mut entry_band = None;
    if let Some((id, name, _, camp_pos)) = camp {
        let distance = hex_distance_wrapped(*camp_pos, pos, width, wrap);
        let direction = compass_word(*camp_pos, pos, width, wrap);
        label.push_str(&format!("; {distance} hexes {direction} of {name}"));
        detail.push_str(&format!(
            " band={} band_name={} distance={distance}",
            id.0,
            name.replace(' ', "_")
        ));
        entry_band = Some(*id);
    }
    let entry = CommandEventEntry::new(tick, kind, people, label, Some(detail));
    match entry_band {
        Some(band) => entry.with_band(band),
        None => entry,
    }
}
