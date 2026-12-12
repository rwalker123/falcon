//! **Sighting is a decision** (`docs/plan_battles.md` -> "Armies that meet on the way";
//! `.claude/rules/core_sim/battles.md` -> "Sighting an army"). Contact already fights; this module
//! says which of another people's away armies a people *knows is out there*, tells it once when one
//! comes into sight, and holds the set `unit_attack` is judged against.
//!
//! An enemy away unit is sighted by a people when its tile is `Active` on that people's map, or when
//! it stands within `war.unit_sight_tiles` hexes of any of that people's own away units. An away
//! unit's own sight never reveals its people's map (`Without<Expedition>` in `calculate_visibility`);
//! it feeds this set and nothing else.

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use super::{OrderOfBattle, UnitId};
use crate::army_config::ArmyConfigHandle;
use crate::combat_config::CombatConfigHandle;
use crate::components::{
    available_workers, BandId, BandName, Expedition, ExpeditionMission, PopulationCohort,
    ResidentBand, Tile,
};
use crate::faction_names::FactionNames;
use crate::grid_utils::hex_distance_wrapped;
use crate::orders::{FactionId, FactionRegistry};
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::snapshot::army::HOME_STATUS;
use crate::visibility::VisibilityLedger;

/// Height of one hex row against the width of one hex (`sqrt(3) / 2`), for the compass reading.
const HEX_ROW_HEIGHT: f32 = 0.866_025_4;
/// A column offset an odd row sits at under the odd-r layout.
const ODD_ROW_SHIFT: f32 = 0.5;
/// Degrees one compass word covers.
const COMPASS_SECTOR_DEGREES: f32 = 45.0;
/// Degrees in a full turn.
const FULL_TURN_DEGREES: f32 = 360.0;
/// The eight compass words, counter-clockwise from east.
const COMPASS_WORDS: [&str; 8] = [
    "east",
    "north-east",
    "north",
    "north-west",
    "west",
    "south-west",
    "south",
    "south-east",
];

/// **One enemy army a people has sighted.**
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SightedArmy {
    /// The enemy unit's people.
    pub faction: FactionId,
    /// The unit's resolved name when last sighted.
    pub name: String,
    /// The people's name.
    pub people_name: String,
    pub tile: UVec2,
    /// The unit's warriors.
    pub size: u32,
    /// The turn it entered this people's sighted set (unchanged while it stays in).
    pub first_seen_turn: u64,
    /// The unit's level index (as `UnitState.level`) and its people's ladder word for it.
    pub level: u32,
    pub level_word: String,
    /// The unit's status word (as `UnitState.status`).
    pub status: String,
    /// The tile it stood on at the previous sweep (`tile` if it did not move).
    pub prev_tile: UVec2,
    /// In sight now. `false` is a **last-seen** entry: the unit is still away but out of sight, kept
    /// at its last known tile, size and level for `war.last_seen_fade_turns`. Never a target.
    pub in_sight: bool,
    /// The last turn it was in sight.
    pub last_seen_turn: u64,
}

/// **What each people has sighted of other peoples' armies**, as of the last Visibility stage.
/// State, not derived: the next turn's edge trigger reads it, a command is judged against it before
/// any turn runs, and `first_seen_turn` is a fact nothing rebuilds.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SightedArmies {
    pub by_people: BTreeMap<FactionId, BTreeMap<UnitId, SightedArmy>>,
    /// Every away unit's tile as of the last sweep, sighted or not: the tile `prev_tile` reads.
    pub positions: BTreeMap<UnitId, UVec2>,
}

impl SightedArmies {
    /// The sighted army `unit`, if `people` has it in sight now (a last-seen entry is not).
    pub fn get(&self, people: FactionId, unit: UnitId) -> Option<&SightedArmy> {
        self.entry(people, unit).filter(|army| army.in_sight)
    }

    /// The entry for `unit`, in sight or last seen.
    pub fn entry(&self, people: FactionId, unit: UnitId) -> Option<&SightedArmy> {
        self.by_people.get(&people)?.get(&unit)
    }

    /// Every army `people` has sighted or last seen, in unit-id order.
    pub fn of_people(&self, people: FactionId) -> impl Iterator<Item = (&UnitId, &SightedArmy)> {
        self.by_people.get(&people).into_iter().flatten()
    }
}

/// An away unit as the sweep reads it.
struct Away {
    unit: UnitId,
    faction: FactionId,
    pos: UVec2,
    size: u32,
}

/// The compass word for the direction from `from` to `to` on the odd-r hex grid (row 0 is north).
pub fn compass_word(from: UVec2, to: UVec2, width: u32, wrap: bool) -> &'static str {
    let mut dx = to.x as f32 - from.x as f32;
    if wrap {
        let half = width as f32 / 2.0;
        if dx > half {
            dx -= width as f32;
        } else if dx < -half {
            dx += width as f32;
        }
    }
    let shift = |tile: UVec2| {
        if tile.y % 2 == 1 {
            ODD_ROW_SHIFT
        } else {
            0.0
        }
    };
    dx += shift(to) - shift(from);
    let north = (from.y as f32 - to.y as f32) * HEX_ROW_HEIGHT;
    let degrees = north.atan2(dx).to_degrees().rem_euclid(FULL_TURN_DEGREES);
    let sector = (degrees / COMPASS_SECTOR_DEGREES).round() as usize % COMPASS_WORDS.len();
    COMPASS_WORDS[sector]
}

/// **Rebuild every people's sighted set and tell each of what just came into sight.** Runs at the
/// end of the Visibility stage, after the sweep has settled this turn's `Active` tiles.
#[allow(clippy::too_many_arguments)]
pub fn advance_sightings(
    tick: Res<SimulationTick>,
    config: Res<SimulationConfig>,
    combat: Res<CombatConfigHandle>,
    army_config: Res<ArmyConfigHandle>,
    visibility: Res<VisibilityLedger>,
    registry: Res<FactionRegistry>,
    faction_names: Option<Res<FactionNames>>,
    oob: Res<OrderOfBattle>,
    mut sighted: ResMut<SightedArmies>,
    mut events: ResMut<CommandEventLog>,
    parties: Query<(&Expedition, &PopulationCohort)>,
    bands: Query<(&BandId, &BandName, &PopulationCohort), With<ResidentBand>>,
    tiles: Query<&Tile>,
) {
    let (width, wrap) = (config.grid_size.x, config.map_topology.wrap_horizontal);
    let (sight, fade) = {
        let war = &combat.get().war;
        (war.unit_sight_tiles, u64::from(war.last_seen_fade_turns))
    };

    let mut aways: Vec<Away> = parties
        .iter()
        .filter_map(|(expedition, cohort)| {
            let ExpeditionMission::Attack { unit, .. } = &expedition.mission else {
                return None;
            };
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            let size = oob
                .units
                .get(unit)
                .map_or(available_workers(cohort.working), |u| u.warriors);
            Some(Away {
                unit: *unit,
                faction: cohort.faction,
                pos,
                size,
            })
        })
        .collect();
    aways.sort_by_key(|away| away.unit);

    let resident: Vec<(BandId, String, FactionId, UVec2)> = bands
        .iter()
        .filter_map(|(id, name, cohort)| {
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            Some((*id, name.0.clone(), cohort.faction, pos))
        })
        .collect();
    let army_cfg = army_config.get();
    let names = super::ArmyNames::new(
        &army_cfg,
        faction_names.as_deref(),
        resident
            .iter()
            .map(|(id, name, ..)| (*id, name.clone()))
            .collect(),
    );

    let mut next: BTreeMap<FactionId, BTreeMap<UnitId, SightedArmy>> = BTreeMap::new();
    for &people in registry.factions() {
        let own: Vec<&Away> = aways.iter().filter(|a| a.faction == people).collect();
        let mut set: BTreeMap<UnitId, SightedArmy> = BTreeMap::new();
        for enemy in aways.iter().filter(|a| a.faction != people) {
            let previous = sighted.entry(people, enemy.unit);
            let on_map =
                !config.fog_enabled || visibility.is_visible(people, enemy.pos.x, enemy.pos.y);
            let by_unit = own
                .iter()
                .any(|a| hex_distance_wrapped(a.pos, enemy.pos, width, wrap) <= sight);
            if !(on_map || by_unit) {
                // Out of sight but still away: a last-seen entry, kept for the fade turns.
                if let Some(last) = previous {
                    if tick.0.saturating_sub(last.last_seen_turn) <= fade {
                        let mut kept = last.clone();
                        kept.in_sight = false;
                        set.insert(enemy.unit, kept);
                    }
                }
                continue;
            }
            let was_in_sight = previous.is_some_and(|p| p.in_sight);
            let first_seen_turn = previous
                .filter(|p| p.in_sight)
                .map_or(tick.0, |p| p.first_seen_turn);
            let army = SightedArmy {
                faction: enemy.faction,
                name: oob.unit_name(enemy.unit, &names),
                people_name: names.faction_name(enemy.faction),
                tile: enemy.pos,
                size: enemy.size,
                first_seen_turn,
                level: oob.level_of(enemy.unit),
                level_word: oob.level_word(enemy.unit, &army_cfg).to_string(),
                status: oob
                    .units
                    .get(&enemy.unit)
                    .and_then(|u| u.march.as_ref())
                    .map_or(HOME_STATUS, |march| march.phase.as_str())
                    .to_string(),
                prev_tile: sighted
                    .positions
                    .get(&enemy.unit)
                    .copied()
                    .unwrap_or(enemy.pos),
                in_sight: true,
                last_seen_turn: tick.0,
            };
            if !was_in_sight {
                events.push(sighting_event(
                    tick.0, people, enemy.unit, &army, &own, &resident, &oob, &names, width, wrap,
                ));
            }
            set.insert(enemy.unit, army);
        }
        if !set.is_empty() {
            next.insert(people, set);
        }
    }
    sighted.by_people = next;
    sighted.positions = aways.iter().map(|away| (away.unit, away.pos)).collect();
}

/// The feed line for one army coming into `people`'s sight: who and where, how many, and how far
/// and which way from the people's nearest own unit (else its nearest band).
#[allow(clippy::too_many_arguments)]
fn sighting_event(
    tick: u64,
    people: FactionId,
    unit: UnitId,
    army: &SightedArmy,
    own: &[&Away],
    resident: &[(BandId, String, FactionId, UVec2)],
    oob: &OrderOfBattle,
    names: &super::ArmyNames<'_>,
    width: u32,
    wrap: bool,
) -> CommandEventEntry {
    let distance_to = |pos: UVec2| hex_distance_wrapped(pos, army.tile, width, wrap);
    let near_unit = own
        .iter()
        .min_by_key(|a| (distance_to(a.pos), a.unit))
        .map(|a| (a.unit, oob.unit_name(a.unit, names), a.pos));
    let near_band = resident
        .iter()
        .filter(|(_, _, faction, _)| *faction == people)
        .min_by_key(|(id, _, _, pos)| (distance_to(*pos), *id))
        .map(|(id, name, _, pos)| (*id, name.clone(), *pos));

    let mut label = format!(
        "{}: {} sighted at ({}, {}), {} warriors",
        army.people_name, army.name, army.tile.x, army.tile.y, army.size
    );
    let mut detail = format!(
        "unit={} faction={} x={} y={} size={}",
        unit.0, army.faction.0, army.tile.x, army.tile.y, army.size
    );
    let nearest = near_unit
        .map(|(id, name, pos)| (format!("unit={}", id.0), name, pos))
        .or_else(|| near_band.map(|(id, name, pos)| (format!("band={}", id.0), name, pos)));
    if let Some((token, name, pos)) = nearest {
        let distance = hex_distance_wrapped(pos, army.tile, width, wrap);
        let direction = compass_word(pos, army.tile, width, wrap);
        label.push_str(&format!("; {distance} hexes {direction} of {name}"));
        detail.push_str(&format!(
            " near_{token} near_name={} distance={distance} direction={direction}",
            name.replace(' ', "_")
        ));
    }
    CommandEventEntry::new(
        tick,
        CommandEventKind::ArmySighted,
        people,
        label,
        Some(detail),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compass_reads_the_four_cardinals_on_the_even_rows() {
        let from = UVec2::new(10, 10);
        assert_eq!(compass_word(from, UVec2::new(14, 10), 40, false), "east");
        assert_eq!(compass_word(from, UVec2::new(6, 10), 40, false), "west");
        assert_eq!(compass_word(from, UVec2::new(10, 4), 40, false), "north");
        assert_eq!(compass_word(from, UVec2::new(10, 16), 40, false), "south");
    }

    #[test]
    fn compass_goes_the_short_way_round_a_wrapped_map() {
        let from = UVec2::new(1, 10);
        assert_eq!(compass_word(from, UVec2::new(38, 10), 40, true), "west");
        assert_eq!(compass_word(from, UVec2::new(38, 10), 40, false), "east");
    }
}
