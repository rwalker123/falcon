//! **The `tribes` section of a scenario** (`.claude/rules/core_sim/leadership.md` -> "Scenario
//! section"): a tribe that stands at load instead of being earned over about eighteen turns.
//!
//! `"tribes": [{ "bands": ["home", "east", "south"] }]` on a faction. Each entry is founded in
//! `finish_scenario` through the game's own formation body ([`crate::tribe::found_scenario_tribe`],
//! the one `advance_tribes` runs for a group of close bands), so the id, the name, the promoted
//! leader, the scouting range and the `TribeFormed` line are the game's. What the game would have to
//! earn first the load establishes (one belief anchor, a tie both ways, a full points bank), so the
//! next turn keeps the tribe.

use std::collections::{BTreeMap, BTreeSet};

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use super::bands::{banked_kind, check_leader_banks, unique_keys, FactionSection, ScenarioSetup};
use super::{ScenarioContext, ScenarioRefusal};
use crate::belief::BeliefRegistry;
use crate::components::{BandId, SourcePriority};
use crate::ladder_ids::BranchId;
use crate::tribe::{found_scenario_tribe, MIN_TRIBE_BANDS};
use crate::tribe_names::{check_new_name, TribeNameAllocator};

/// One tribe the file founds.
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct TribeEntry {
    /// The scenario ids of the member bands, all of this faction.
    pub bands: Vec<String>,
    /// Optional: the tribe's own name (and its city's), bare, on the `tribe_rename` verb's rules.
    /// Absent mints one.
    pub name: Option<String>,
    /// Optional: the works the tribe owns at load, each replayed through the `tribe_work` verb after
    /// the tribe is founded. Absent adds none.
    pub works: Option<Vec<WorkEntry>>,
    /// Optional: `true` stands the tribe's city at load, formed by the game's own `advance_cities`
    /// right after the tribes and their settlement stages are resolved, so the world opens (and
    /// publishes) with the city, its wards and its Mayor. The tribe must already meet the city row
    /// (members, settlement thresholds); a tribe that does not is refused. Absent leaves the city to
    /// form on a later turn, or never. `false` is refused: leave the key out.
    pub city: Option<bool>,
    /// Optional: points banked toward the tribe's next leader of each kind but Civic, by the kind's
    /// name: each at least 0. A kind left out starts empty.
    #[serde(
        default,
        deserialize_with = "unique_keys",
        skip_serializing_if = "BTreeMap::is_empty"
    )]
    #[schemars(with = "BTreeMap<String, f64>")]
    pub leader_banks: BTreeMap<String, f64>,
}

/// One tribe work, in the shape of the `tribe_work` command: a member band names it, as a player's
/// command does.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct WorkEntry {
    /// The member band the command is addressed to (a scenario band id of THIS tribe).
    #[schemars(extend("x-pick" = "band"))]
    pub band: String,
    /// A ladder branch: a tile-kind branch or the route branch.
    pub branch: String,
    /// The work's tile.
    #[schemars(extend("x-pick" = "tile"))]
    pub at: [u32; 2],
    /// The rung the work declares a build to (`route:dirt_road`); `null` keeps what stands.
    pub target_rung: Option<String>,
    /// `high`, `normal` or `low`; `null` is the verb's default.
    pub priority: Option<String>,
}

/// Pass 1: a tribe is two or more bands of this faction, each listed once in the whole faction.
pub(super) fn check(
    factions: &[FactionSection],
    ctx: &ScenarioContext,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for (i, section) in factions.iter().enumerate() {
        let declared: BTreeSet<&str> = section.bands.iter().map(|band| band.id.as_str()).collect();
        let mut claimed: BTreeMap<&str, usize> = BTreeMap::new();
        // `soldiers` is a government's guard: a band with none (in no tribe) has a militia alone.
        let in_a_tribe: BTreeSet<&str> = section
            .tribes
            .iter()
            .flatten()
            .flat_map(|entry| entry.bands.iter().map(String::as_str))
            .collect();
        match section.army_sizes_learned {
            Some(0) => refusals.push(ScenarioRefusal::new(
                format!("factions[{i}].army_sizes_learned"),
                "an army that has learned no size beyond the first leaves the key out",
            )),
            Some(_) if in_a_tribe.is_empty() => refusals.push(ScenarioRefusal::new(
                format!("factions[{i}].army_sizes_learned"),
                "a guard grows only for a tribe or city: the faction needs a `tribes` entry",
            )),
            _ => {}
        }
        for (j, band) in section.bands.iter().enumerate() {
            match band.soldiers {
                Some(0) => refusals.push(ScenarioRefusal::new(
                    format!("factions[{i}].bands[{j}].soldiers"),
                    "a band that stands no soldiers leaves the key out",
                )),
                Some(_) if !in_a_tribe.contains(band.id.as_str()) => {
                    refusals.push(ScenarioRefusal::new(
                        format!("factions[{i}].bands[{j}].soldiers"),
                        "soldiers are a tribe's or city's guard: the band must be listed in a `tribes` entry",
                    ))
                }
                _ => {}
            }
        }
        for (k, entry) in section.tribes.iter().flatten().enumerate() {
            check_leader_banks(
                &entry.leader_banks,
                &format!("factions[{i}].tribes[{k}].leader_banks"),
                refusals,
            );
            let at = format!("factions[{i}].tribes[{k}]");
            if entry.city == Some(false) {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.city"),
                    "a tribe that stands no city leaves the key out",
                ));
            }
            if entry.bands.len() < MIN_TRIBE_BANDS {
                refusals.push(ScenarioRefusal::new(
                    format!("{at}.bands"),
                    format!("a tribe is {MIN_TRIBE_BANDS} or more bands"),
                ));
            }
            let mut within: BTreeSet<&str> = BTreeSet::new();
            for (j, band) in entry.bands.iter().enumerate() {
                let path = format!("{at}.bands[{j}]");
                if !declared.contains(band.as_str()) {
                    refusals.push(ScenarioRefusal::new(
                        path,
                        format!("'{band}' is not a band of this faction"),
                    ));
                } else if !within.insert(band.as_str()) {
                    refusals.push(ScenarioRefusal::new(
                        path,
                        format!("'{band}' is listed twice in this tribe"),
                    ));
                } else if let Some(first) = claimed.insert(band.as_str(), k) {
                    refusals.push(ScenarioRefusal::new(
                        path,
                        format!("'{band}' is already in factions[{i}].tribes[{first}]"),
                    ));
                }
            }
            for (w, work) in entry.works.iter().flatten().enumerate() {
                let path = format!("{at}.works[{w}]");
                if !entry.bands.contains(&work.band) {
                    refusals.push(ScenarioRefusal::new(
                        format!("{path}.band"),
                        format!("'{}' is not a member of this tribe", work.band),
                    ));
                }
                if ctx.ladder.branch_def(BranchId::new(&work.branch)).is_none() {
                    refusals.push(ScenarioRefusal::new(
                        format!("{path}.branch"),
                        format!("'{}' is not a ladder branch", work.branch),
                    ));
                }
            }
        }
    }
}

/// **Found every faction's tribes**, after the leaders are appointed (a tribe needs a chief among
/// its members) and before labor. The shared anchor is the strongest place of belief on the map
/// (a `tiles[].belief` entry, or the dead the build turn buried): a tribe is a people gathered
/// around one, so a file with none is refused. Refusals are collected.
pub(super) fn apply(world: &mut World, setup: &ScenarioSetup, refusals: &mut Vec<ScenarioRefusal>) {
    let mut founded = false;
    // Every name the file gives is held before any tribe is founded, so no minted one takes it.
    for name in setup
        .factions
        .iter()
        .flat_map(|faction| faction.tribes.iter().flatten())
        .filter_map(|entry| entry.name.as_deref())
    {
        world.resource_mut::<TribeNameAllocator>().take(name);
    }
    for faction_setup in &setup.factions {
        for (k, entry) in faction_setup.tribes.iter().flatten().enumerate() {
            let at = format!("factions[{}].tribes[{k}]", faction_setup.file_index);
            let members: BTreeSet<BandId> = entry
                .bands
                .iter()
                .filter_map(|id| setup.spawned.get(id).copied())
                .collect();
            let anchor = world
                .resource::<BeliefRegistry>()
                .iter()
                .fold(None::<(UVec2, f32)>, |best, (tile, belief)| match best {
                    Some((_, held)) if held >= belief => best,
                    _ => Some((tile, belief)),
                })
                .map(|(tile, _)| tile);
            let Some(anchor) = anchor else {
                refusals.push(ScenarioRefusal::new(
                    &at,
                    "a tribe gathers around a place of belief: give a `tiles` entry a `belief`",
                ));
                continue;
            };
            let name = match entry
                .name
                .as_deref()
                .map(|raw| check_new_name(world, faction_setup.faction, None, None, raw))
            {
                None => None,
                Some(Ok(name)) => Some(name),
                Some(Err(refusal)) => {
                    refusals.push(ScenarioRefusal::new(format!("{at}.name"), refusal.message));
                    continue;
                }
            };
            if let Err(reason) = found_scenario_tribe(
                world,
                faction_setup.faction,
                &members,
                anchor,
                name.as_deref(),
            ) {
                refusals.push(ScenarioRefusal::new(&at, reason));
                continue;
            }
            founded = true;
            set_leader_banks(world, &members, entry);
            replay_works(world, setup, faction_setup.faction, entry, &at, refusals);
        }
    }
    // A tribe founded here has no resolved stage yet: resolve it now, through the game's own system,
    // so the world opens (and publishes) with its settlement's stage rather than a turn late.
    if founded {
        world.run_system_once(crate::advance_settlements);
    }
    stand_cities(world, setup, refusals);
}

/// **The tribe `leader_banks` setter**: exactly the file's points in each kind it names.
fn set_leader_banks(world: &mut World, members: &BTreeSet<BandId>, entry: &TribeEntry) {
    let mut registry = world.resource_mut::<crate::tribe::TribeRegistry>();
    let Some(id) = members
        .iter()
        .find_map(|band| registry.tribe_of(*band).map(|tribe| tribe.id))
    else {
        return;
    };
    let Some(tribe) = registry.get_mut(id) else {
        return;
    };
    for (name, points) in &entry.leader_banks {
        if let Some(specialty) = banked_kind(name) {
            tribe.banks.entry(specialty).or_default().practice = *points;
        }
    }
}

/// **Stand the cities the file names** (`city: true`): the game's own formation pass
/// ([`crate::city::advance_cities`], the one every turn runs) is run once at load over the tribes
/// just founded and their resolved settlement stages, so the city's name, seat, Mayor and wards are
/// the game's. A flagged tribe the pass did not form a city for is refused at `tribes[k].city`.
fn stand_cities(world: &mut World, setup: &ScenarioSetup, refusals: &mut Vec<ScenarioRefusal>) {
    let flagged = |entry: &TribeEntry| entry.city == Some(true);
    if !setup
        .factions
        .iter()
        .any(|faction| faction.tribes.iter().flatten().any(flagged))
    {
        return;
    }
    world.run_system_once(crate::city::advance_cities);
    for faction_setup in &setup.factions {
        for (k, entry) in faction_setup.tribes.iter().flatten().enumerate() {
            if !flagged(entry) {
                continue;
            }
            let standing = entry
                .bands
                .iter()
                .filter_map(|id| setup.spawned.get(id).copied())
                .any(|band| world.resource::<crate::city::CityRegistry>().is_ward(band));
            if !standing {
                refusals.push(ScenarioRefusal::new(
                    format!("factions[{}].tribes[{k}].city", faction_setup.file_index),
                    "this tribe does not meet the city row at load: no city stands on it \
                     (check the settlement thresholds, the granary and the belief of its wards)",
                ));
            }
        }
    }
}

/// **Replay a tribe's works** through the `tribe_work` verb body the server runs, in file order. The
/// first refusal stops this tribe's works at `factions[i].tribes[k].works[w]`, with the verb's message.
fn replay_works(
    world: &mut World,
    setup: &ScenarioSetup,
    faction: crate::orders::FactionId,
    entry: &TribeEntry,
    at: &str,
    refusals: &mut Vec<ScenarioRefusal>,
) {
    for (w, work) in entry.works.iter().flatten().enumerate() {
        let path = format!("{at}.works[{w}]");
        let Some(band) = setup.spawned.get(&work.band).copied() else {
            continue;
        };
        let priority = match work.priority.as_deref() {
            None => None,
            Some(token) => match SourcePriority::from_token(token) {
                Some(priority) => Some(priority),
                None => {
                    refusals.push(ScenarioRefusal::new(
                        format!("{path}.priority"),
                        format!(
                            "Unknown work priority '{token}' - expected {}, {} or {}.",
                            SourcePriority::High.as_str(),
                            SourcePriority::Normal.as_str(),
                            SourcePriority::Low.as_str()
                        ),
                    ));
                    return;
                }
            },
        };
        if let Err(refusal) = crate::tribe_levy::tribe_work(
            world,
            faction,
            band,
            &work.branch,
            UVec2::new(work.at[0], work.at[1]),
            work.target_rung.as_deref(),
            priority,
        ) {
            refusals.push(ScenarioRefusal::new(path, refusal.message));
            return;
        }
    }
}
