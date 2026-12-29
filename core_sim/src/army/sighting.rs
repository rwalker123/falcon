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
use crate::battle::muster::Weapon;
use crate::battle::strength::{readiness_word, roster_reading, strength, Wielder};
use crate::battle::system::weapons_on_hand;
use crate::battle::FrontOrder;
use crate::combat::{CombatStats, CombatTuning};
use crate::combat_config::CombatConfigHandle;
use crate::components::{
    BandEquipment, BandId, BandName, Expedition, ExpeditionMission, LaborAllocation, LaborTarget,
    PopulationCohort, ResidentBand, Tile,
};
use crate::creatures_config::CreaturesConfigHandle;
use crate::equipment_config::EquipmentConfig;
use crate::equipment_config::EquipmentConfigHandle;
use crate::faction_names::FactionNames;
use crate::grid_utils::hex_distance_wrapped;
use crate::hashing::splitmix64;
use crate::orders::{FactionId, FactionRegistry};
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::snapshot::army::HOME_STATUS;
use crate::travel::{Goal, Travel, Traveller};
use crate::visibility::VisibilityLedger;

/// The level word and status a recon party is shown under.
const RECON_WORD: &str = "recon";
const RECON_STATUS: &str = "following";
/// The level word, status and name suffix a headquarters is shown under.
const HEADQUARTERS_WORD: &str = "headquarters";

/// A recon party's player-facing name: its home band's, then "recon".
pub fn recon_name(band_name: &str) -> String {
    if band_name.is_empty() {
        RECON_WORD.to_string()
    } else {
        format!("{band_name} {RECON_WORD}")
    }
}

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

/// What a sighting is of: an army (a march's unit) or a recon party (scouts following an army).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
pub enum SightKind {
    #[default]
    Army,
    Scouts,
    /// A headquarters standing outside its people's camps; `size` is its people.
    Headquarters,
}

impl SightKind {
    /// The wire word (`SightedArmyState.kind`).
    pub fn as_str(self) -> &'static str {
        match self {
            SightKind::Army => "army",
            SightKind::Scouts => "scouts",
            SightKind::Headquarters => "headquarters",
        }
    }
}

/// The first key a recon party is filed under in [`SightedArmies`] (a unit id is never this large:
/// units are minted from 1). A recon party's key is this plus its durable `BandId`, so one map holds
/// both kinds and `unit_attack` takes either.
pub const RECON_KEY_BASE: u64 = 1 << 62;

/// The key a recon party is sighted under.
pub fn recon_key(party: BandId) -> UnitId {
    UnitId(RECON_KEY_BASE + party.0)
}

/// The first key a headquarters is filed under: below the recon keys, above every unit id.
pub const HQ_KEY_BASE: u64 = 1 << 61;

/// The key a unit's headquarters is sighted under.
pub fn hq_key(unit: UnitId) -> UnitId {
    UnitId(HQ_KEY_BASE + unit.0)
}

/// The unit whose headquarters a sighted key names, when it names one.
pub fn hq_unit_of(key: UnitId) -> Option<UnitId> {
    key.0
        .checked_sub(HQ_KEY_BASE)
        .filter(|_| key.0 < RECON_KEY_BASE)
        .map(UnitId)
}

/// The recon party a sighted key names, when it names one.
pub fn recon_party_of(key: UnitId) -> Option<BandId> {
    key.0.checked_sub(RECON_KEY_BASE).map(BandId)
}

/// **The one who-sees-what rule**, read by the sweep for every observer (an away unit, a recon
/// party, a camp). `distance` is the hexes from the observer to the sighted party. An army is seen
/// within `war.unit_sight_tiles`; a recon party is small and keeps to cover, so it is seen only
/// within `war.unit_sight_tiles - war.scout_conceal_tiles`.
pub fn seen_from(kind: SightKind, distance: u32, war: &crate::combat_config::WarConfig) -> bool {
    match kind {
        SightKind::Army => distance <= war.unit_sight_tiles,
        SightKind::Scouts | SightKind::Headquarters => {
            distance + war.scout_conceal_tiles <= war.unit_sight_tiles
        }
    }
}

/// **One enemy army a people has sighted.**
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SightedArmy {
    /// An army, or a recon party (`size` is then its working hands).
    pub kind: SightKind,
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
    /// **The camp of this people it is closing on**: it moved this sweep and its distance to that
    /// camp fell. The nearest such camp; `None` when it is not closing on any. Read off observed
    /// movement only, never off the unit's real target.
    pub toward_band: Option<BandId>,
    /// That camp's name (empty when `toward_band` is `None`).
    pub toward_band_name: String,
    /// Hexes from the army to that camp.
    pub hexes_away: u32,
    /// Turns the army needs to reach that camp at its march pace (`0` when not closing).
    pub turns_to_reach: u32,
    /// **What the viewing people has learned of it** (`0..=1`). Kept across a last-seen gap while the
    /// entry survives; a dropped entry starts again at 0. Nothing is learned while out of sight.
    #[serde(default)]
    pub certainty: f32,
    /// The published count range, recomputed on each in-sight sweep and frozen while last seen. The
    /// true `size` stays server-side: only this range reaches the wire.
    #[serde(default)]
    pub size_low: u32,
    #[serde(default)]
    pub size_high: u32,
    /// The party's weapon units on hand per `(item, tier)`, as last read (nearest eye within
    /// `war.intel_weapons_tiles`), and the turn it was read. The wire sums them by item.
    #[serde(default)]
    pub weapons: Vec<SightedWeapon>,
    #[serde(default)]
    pub weapons_seen_turn: Option<u64>,
    /// The party's wounded, as last read (nearest eye within `war.intel_wounded_tiles`), and when.
    #[serde(default)]
    pub wounded: u32,
    #[serde(default)]
    pub wounded_seen_turn: Option<u64>,
    /// Sweeps on which one of the viewer's recon parties followed this unit while it was in sight.
    /// Never reset: what is learned stays.
    #[serde(default)]
    pub followed_turns: u32,
    /// The unit's effective orders as last read off a following recon party, and when. Army entries
    /// only; each is revealed once `followed_turns` reaches its `war.intel_*_follow_turns`.
    #[serde(default)]
    pub stance: Option<f32>,
    #[serde(default)]
    pub front: Option<FrontOrder>,
    #[serde(default)]
    pub pursue: Option<bool>,
    #[serde(default)]
    pub orders_seen_turn: Option<u64>,
    /// **The Strength range the people reads of it**, held once its weapons have been seen
    /// (`weapons_seen_turn`): soldiers at `size_low` / `size_high` armed from the weapons seen, the
    /// rest bare-handed at both ends (a weapons read is the army's whole stock). The true size never
    /// enters it.
    #[serde(default)]
    pub strength_low: u32,
    #[serde(default)]
    pub strength_high: u32,
    /// **Readiness as last read** (nearest eye within `war.intel_wounded_tiles`, so it shares
    /// `wounded_seen_turn`): the stored value and word, and the tiredness it was read at.
    #[serde(default)]
    pub readiness: f32,
    #[serde(default)]
    pub readiness_word: String,
    #[serde(default)]
    pub fatigue: f32,
    /// Whether the entry's certainty has reached `war.intel_units_certainty`: the chain of command
    /// is "made out". Held with the chain.
    #[serde(default)]
    pub made_out: bool,
    /// **The chain of command above the unit**, parent first, up to (not including) its people's
    /// root. Empty until made out.
    #[serde(default)]
    pub chain: Vec<SightedLeader>,
}

/// One weapon stock a people has read: units of an `(item, tier)`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SightedWeapon {
    pub item: String,
    pub tier: String,
    pub count: u32,
}

/// One unit above a sighted unit in its chain of command.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SightedLeader {
    pub unit: UnitId,
    pub name: String,
    pub level: u32,
    pub level_word: String,
}

/// The seeded draw that places an enemy's true count inside its published range: a pure function of
/// `(map_seed, viewing people, enemy unit)`, so it is rollback-stable and never moves turn to turn.
/// In `[0, 1)`.
pub fn range_draw(map_seed: u64, people: FactionId, unit: UnitId) -> f32 {
    /// Bits of the draw kept: an `f32` mantissa's worth, so the quotient is exact and below 1.
    const DRAW_BITS: u32 = 24;
    let mixed = splitmix64(splitmix64(map_seed ^ u64::from(people.0)) ^ unit.0);
    (mixed >> (u64::BITS - DRAW_BITS)) as f32 / (1u64 << DRAW_BITS) as f32
}

/// The least a range's low end may read for an army that holds anyone.
const MIN_PUBLISHED_LOW: u32 = 1;

/// **The count range a people publishes of an army of `size`**: `w = round(size x spread x (1 -
/// certainty))` on each side, the true count placed inside by `draw` (`[0, 1)`). At certainty 1 it
/// is `(size, size)`; `low <= size <= high` always, and a real army (`size >= 1`) is never published
/// as holding none: `low` is floored at `MIN_PUBLISHED_LOW`.
pub fn count_range(size: u32, certainty: f32, spread: f32, draw: f32) -> (u32, u32) {
    let half = (size as f32 * spread * (1.0 - certainty.clamp(0.0, 1.0))).round() as u32;
    let width = half * 2;
    let below = (width as f32 * draw).round() as u32;
    let floor = size.min(MIN_PUBLISHED_LOW);
    let low = size.saturating_sub(below.min(width)).max(floor);
    let high = (low + width).max(size);
    (low, high)
}

/// The certainty an eye `distance` hexes away adds in one sweep.
pub fn certainty_gain(distance: u32, war: &crate::combat_config::WarConfig) -> f32 {
    war.intel_gain_per_turn * war.intel_gain_falloff.powi(distance.max(1) as i32 - 1)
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

    /// **Where `people` last had report of `unit`**: the live tile while it is in sight (or a recon
    /// party follows it), else the tile it was last seen at, until the entry fades. `None` once the
    /// army is no longer known. **The one function** a march toward "where the army was" asks:
    /// reports that are delayed by distance or communications (#1051) change what it returns and
    /// nothing that calls it.
    pub fn last_reported_tile(&self, people: FactionId, unit: UnitId) -> Option<UVec2> {
        self.entry(people, unit).map(|army| army.tile)
    }

    /// Every army `people` has sighted or last seen, in unit-id order.
    pub fn of_people(&self, people: FactionId) -> impl Iterator<Item = (&UnitId, &SightedArmy)> {
        self.by_people.get(&people).into_iter().flatten()
    }
}

/// What the sweep reads of a party: its expedition, cohort, ids and gear.
type PartyRow = (
    &'static Expedition,
    &'static PopulationCohort,
    Option<&'static BandId>,
    Option<&'static BandName>,
    Option<&'static BandEquipment>,
);

/// What the Strength and Readiness reads need beyond the sweep's own inputs.
#[derive(bevy::ecs::system::SystemParam)]
pub struct StrengthReads<'w, 's> {
    battles: Option<Res<'w, crate::battle::Battles>>,
    /// The levy rows a headquarters' people are read from.
    rows: Query<'w, 's, (&'static BandId, &'static LaborAllocation), With<ResidentBand>>,
    creatures: Option<Res<'w, CreaturesConfigHandle>>,
    movement: Res<'w, crate::movement_config::MovementConfigHandle>,
    /// The path an approaching army would take, over the ground the viewer knows.
    travel: Travel<'w, 's>,
}

/// An away unit as the sweep reads it.
struct Away {
    kind: SightKind,
    unit: UnitId,
    faction: FactionId,
    pos: UVec2,
    size: u32,
    /// The weapons the party holds, per tier.
    weapons: Vec<Weapon>,
    /// Its wounded.
    wounded: u32,
    /// Its mean tiredness (its group's, in a battle; `0` out of one).
    tiredness: f32,
    /// The unit a recon party is following, `None` for an army.
    follows: Option<UnitId>,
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
    equipment: Res<EquipmentConfigHandle>,
    mut sighted: ResMut<SightedArmies>,
    mut events: ResMut<CommandEventLog>,
    parties: Query<PartyRow>,
    bands: Query<(&BandId, &BandName, &PopulationCohort), With<ResidentBand>>,
    tiles: Query<&Tile>,
    mut reads: StrengthReads,
) {
    let (width, wrap) = (config.grid_size.x, config.map_topology.wrap_horizontal);
    let marching_pace = Traveller::FightingParty.pace(&reads.movement.get());
    let combat_cfg = combat.get();
    let war = &combat_cfg.war;
    let fade = u64::from(war.last_seen_fade_turns);
    let equipment = equipment.get();
    let party_weapons = |gear: Option<&BandEquipment>| -> Vec<Weapon> {
        gear.map(|wear| weapons_on_hand(&equipment, wear, &BTreeMap::new()))
            .unwrap_or_default()
    };
    let person = reads.creatures.as_deref().map_or_else(
        || crate::creatures_config::CreaturesConfig::builtin().person(),
        |h| h.get().person(),
    );
    let strength_tuning = combat_cfg.tuning();
    let in_battle = reads
        .battles
        .as_deref()
        .map(|battles| {
            crate::snapshot::battles::unit_battle_readings(battles, &oob, &combat_cfg.battle)
        })
        .unwrap_or_default();
    let tiredness_of = |unit: UnitId| in_battle.get(&unit).map_or(0.0, |f| f.fatigue);

    let mut aways: Vec<Away> = parties
        .iter()
        .filter_map(|(expedition, cohort, _, _, gear)| {
            let ExpeditionMission::Attack { unit, .. } = &expedition.mission else {
                return None;
            };
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            let size = oob.units.get(unit).map_or(cohort.work_pool(), |u| u.sent);
            Some(Away {
                kind: SightKind::Army,
                unit: *unit,
                faction: cohort.faction,
                pos,
                size,
                weapons: party_weapons(gear),
                wounded: cohort.wounds.wounded_warriors().to_u32(),
                tiredness: tiredness_of(*unit),
                follows: None,
            })
        })
        .collect();
    aways.sort_by_key(|away| away.unit);
    // Recon parties (scouts shadowing an army): observers like an away unit, and sighted in turn.
    let mut recon: Vec<(Away, String)> = parties
        .iter()
        .filter(|(expedition, ..)| expedition.scout_pack.follow.is_some())
        .filter_map(|(expedition, cohort, id, name, gear)| {
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            Some((
                Away {
                    kind: SightKind::Scouts,
                    unit: recon_key(*id?),
                    faction: cohort.faction,
                    pos,
                    size: cohort.work_pool(),
                    weapons: party_weapons(gear),
                    wounded: cohort.wounds.wounded().to_u32(),
                    tiredness: 0.0,
                    follows: expedition.scout_pack.follow.as_ref().map(|f| f.unit),
                },
                name.map(|n| n.0.clone()).unwrap_or_default(),
            ))
        })
        .collect();
    recon.sort_by_key(|(away, _)| away.unit);
    let recon_names: BTreeMap<UnitId, String> = recon
        .iter()
        .map(|(away, name)| (away.unit, recon_name(name)))
        .collect();

    let resident: Vec<(BandId, String, FactionId, UVec2)> = bands
        .iter()
        .filter_map(|(id, name, cohort)| {
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            Some((*id, name.0.clone(), cohort.faction, pos))
        })
        .collect();
    let army_cfg = army_config.get();
    // Headquarters standing outside their people's camps: seen, never seeing.
    let rows: BTreeMap<BandId, u32> = reads
        .rows
        .iter()
        .map(|(id, allocation)| (*id, allocation.workers_on(&LaborTarget::Warrior)))
        .collect();
    let headquarters: Vec<Away> = oob
        .units
        .values()
        .filter_map(|unit| {
            let pos = unit.headquarters.as_ref()?.tile;
            let size = oob.headquarters_people(unit.id, &rows);
            let in_camp = resident
                .iter()
                .any(|(_, _, faction, at)| *faction == unit.faction && *at == pos);
            (size > 0 && !in_camp).then(|| Away {
                kind: SightKind::Headquarters,
                unit: hq_key(unit.id),
                faction: unit.faction,
                pos,
                size,
                weapons: Vec::new(),
                wounded: 0,
                tiredness: 0.0,
                follows: None,
            })
        })
        .collect();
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
        // Everything of this people's that looks: its away units, its recon parties and its camps.
        let observers: Vec<UVec2> = own
            .iter()
            .map(|a| a.pos)
            .chain(
                recon
                    .iter()
                    .filter(|(a, _)| a.faction == people)
                    .map(|(a, _)| a.pos),
            )
            .chain(
                resident
                    .iter()
                    .filter(|(_, _, faction, _)| *faction == people)
                    .map(|(_, _, _, pos)| *pos),
            )
            .collect();
        let mut set: BTreeMap<UnitId, SightedArmy> = BTreeMap::new();
        let enemies = aways
            .iter()
            .chain(recon.iter().map(|(away, _)| away))
            .chain(headquarters.iter())
            .filter(|a| a.faction != people);
        for enemy in enemies {
            let previous = sighted.entry(people, enemy.unit);
            // An army shows on the people's map, or within an observer's sight; a recon party only
            // within the (cover-cut) sight of an observer.
            let on_map = enemy.kind == SightKind::Army
                && (!config.fog_enabled || visibility.is_visible(people, enemy.pos.x, enemy.pos.y));
            let by_unit = observers.iter().any(|pos| {
                seen_from(
                    enemy.kind,
                    hex_distance_wrapped(*pos, enemy.pos, width, wrap),
                    war,
                )
            });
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
            let scouts = enemy.kind == SightKind::Scouts;
            let headquarters_of = hq_unit_of(enemy.unit);
            let eye = observers
                .iter()
                .map(|pos| hex_distance_wrapped(*pos, enemy.pos, width, wrap))
                .min();
            let mut intel = learn(
                previous,
                enemy,
                people,
                eye,
                &Learning {
                    tick: tick.0,
                    war,
                    map_seed: config.map_seed,
                    oob: &oob,
                    battle: &combat_cfg.battle,
                    equipment: &equipment,
                    person: &person,
                    tuning: &strength_tuning,
                    names: &names,
                    army: &army_cfg,
                    followed: recon
                        .iter()
                        .any(|(a, _)| a.faction == people && a.follows == Some(enemy.unit)),
                },
            );
            let mut army = SightedArmy {
                kind: enemy.kind,
                faction: enemy.faction,
                name: if scouts {
                    recon_names.get(&enemy.unit).cloned().unwrap_or_default()
                } else if let Some(unit) = headquarters_of {
                    format!("{} {HEADQUARTERS_WORD}", oob.unit_name(unit, &names))
                } else {
                    oob.unit_name(enemy.unit, &names)
                },
                people_name: names.faction_name(enemy.faction),
                tile: enemy.pos,
                size: enemy.size,
                first_seen_turn,
                level: if scouts {
                    0
                } else if let Some(unit) = headquarters_of {
                    oob.get(unit).map_or(0, |unit| u32::from(unit.level))
                } else {
                    oob.get(enemy.unit).map_or(0, |unit| u32::from(unit.level))
                },
                level_word: if scouts {
                    RECON_WORD.to_string()
                } else if headquarters_of.is_some() {
                    HEADQUARTERS_WORD.to_string()
                } else {
                    oob.level_word(enemy.unit, &army_cfg).to_string()
                },
                status: if scouts {
                    RECON_STATUS.to_string()
                } else if headquarters_of.is_some() {
                    HEADQUARTERS_WORD.to_string()
                } else {
                    oob.units
                        .get(&enemy.unit)
                        .and_then(|u| u.march.as_ref())
                        .map_or(HOME_STATUS, |march| march.status_word())
                        .to_string()
                },
                prev_tile: sighted
                    .positions
                    .get(&enemy.unit)
                    .copied()
                    .unwrap_or(enemy.pos),
                in_sight: true,
                last_seen_turn: tick.0,
                toward_band: None,
                toward_band_name: String::new(),
                hexes_away: 0,
                turns_to_reach: 0,
                certainty: intel.certainty,
                size_low: intel.size_low,
                size_high: intel.size_high,
                weapons: std::mem::take(&mut intel.weapons),
                weapons_seen_turn: intel.weapons_seen_turn,
                wounded: intel.wounded,
                wounded_seen_turn: intel.wounded_seen_turn,
                followed_turns: intel.followed_turns,
                stance: intel.stance,
                front: intel.front,
                pursue: intel.pursue,
                orders_seen_turn: intel.orders_seen_turn,
                strength_low: intel.strength_low,
                strength_high: intel.strength_high,
                readiness: intel.readiness,
                readiness_word: std::mem::take(&mut intel.readiness_word),
                fatigue: intel.fatigue,
                made_out: intel.made_out,
                chain: std::mem::take(&mut intel.chain),
            };
            // Closing on a camp of this people: it moved this sweep and got nearer that camp.
            let closing = (army.prev_tile != army.tile && army.kind == SightKind::Army)
                .then(|| {
                    resident
                        .iter()
                        .filter(|(_, _, faction, _)| *faction == people)
                        .filter(|(_, _, _, pos)| {
                            hex_distance_wrapped(army.tile, *pos, width, wrap)
                                < hex_distance_wrapped(army.prev_tile, *pos, width, wrap)
                        })
                        .min_by_key(|(id, _, _, pos)| {
                            (hex_distance_wrapped(army.tile, *pos, width, wrap), *id)
                        })
                })
                .flatten();
            let walk = closing.and_then(|(id, name, _, pos)| {
                let turns = reads.travel.turns(
                    people,
                    Traveller::FightingParty.class(),
                    army.tile,
                    Goal::Reach(*pos),
                    marching_pace,
                    0,
                )?;
                Some((*id, name.clone(), *pos, turns))
            });
            if let Some((id, name, pos, turns)) = walk {
                army.toward_band = Some(id);
                army.toward_band_name = name;
                army.hexes_away = hex_distance_wrapped(army.tile, pos, width, wrap);
                army.turns_to_reach = turns;
            }
            let status_changed = previous.is_some_and(|p| p.in_sight && p.status != army.status);
            if !was_in_sight || status_changed {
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
    sighted.positions = aways
        .iter()
        .chain(recon.iter().map(|(away, _)| away))
        .chain(headquarters.iter())
        .map(|away| (away.unit, away.pos))
        .collect();
}

/// **The Strength range of a sighted unit** read from the weapons seen. A weapons read is the
/// army's whole stock, so the soldiers past it are bare-handed for certain: each end arms its own
/// head count (`low`, `high`) from the same seen weapons and the range comes from the count alone.
pub fn strength_range(
    low: u32,
    high: u32,
    seen: &[SightedWeapon],
    equipment: &EquipmentConfig,
    person: &CombatStats,
    tuning: &CombatTuning,
) -> (u32, u32) {
    let weapons: Vec<Weapon> = seen
        .iter()
        .map(|w| Weapon::from_config(equipment, &w.item, &w.tier, w.count as f32))
        .collect();
    let at =
        |count: u32| strength(count, &weapons, Wielder::Warrior, person, tuning).round() as u32;
    (at(low), at(high))
}

/// A unit's ancestors, parent first, up to (not including) its people's root.
fn chain_of_command(
    oob: &OrderOfBattle,
    enemy: &Away,
    names: &super::ArmyNames<'_>,
    army: &crate::army_config::ArmyConfig,
) -> Vec<SightedLeader> {
    let mut chain = Vec::new();
    if enemy.kind != SightKind::Army {
        return chain;
    }
    let mut at = oob.get(enemy.unit).and_then(|unit| unit.parent);
    while let Some(id) = at {
        let Some(unit) = oob.get(id) else { break };
        if unit.kind == super::UnitKind::Root {
            break;
        }
        chain.push(SightedLeader {
            unit: id,
            name: oob.unit_name(id, names),
            level: u32::from(unit.level),
            level_word: oob.level_word(id, army).to_string(),
        });
        at = unit.parent;
    }
    chain
}

/// What the sweep reads to update one entry's knowledge.
struct Learning<'a> {
    tick: u64,
    war: &'a crate::combat_config::WarConfig,
    map_seed: u64,
    oob: &'a OrderOfBattle,
    battle: &'a crate::combat_config::BattleConfig,
    equipment: &'a EquipmentConfig,
    person: &'a CombatStats,
    tuning: &'a CombatTuning,
    names: &'a super::ArmyNames<'a>,
    army: &'a crate::army_config::ArmyConfig,
    /// One of the viewing people's recon parties follows this unit.
    followed: bool,
}

/// **What a people knows of one sighted enemy after this in-sight sweep**: the previous entry's
/// facts (when it survives) refreshed by what the nearest eye (`eye` hexes away) can read.
fn learn(
    previous: Option<&SightedArmy>,
    enemy: &Away,
    people: FactionId,
    eye: Option<u32>,
    cx: &Learning<'_>,
) -> SightedArmy {
    let war = cx.war;
    let mut known = previous.cloned().unwrap_or_else(|| SightedArmy {
        kind: enemy.kind,
        faction: enemy.faction,
        name: String::new(),
        people_name: String::new(),
        tile: enemy.pos,
        size: enemy.size,
        first_seen_turn: cx.tick,
        level: 0,
        level_word: String::new(),
        status: String::new(),
        prev_tile: enemy.pos,
        in_sight: true,
        last_seen_turn: cx.tick,
        toward_band: None,
        toward_band_name: String::new(),
        hexes_away: 0,
        turns_to_reach: 0,
        certainty: 0.0,
        size_low: 0,
        size_high: 0,
        weapons: Vec::new(),
        weapons_seen_turn: None,
        wounded: 0,
        wounded_seen_turn: None,
        followed_turns: 0,
        stance: None,
        front: None,
        pursue: None,
        orders_seen_turn: None,
        strength_low: 0,
        strength_high: 0,
        readiness: 0.0,
        readiness_word: String::new(),
        fatigue: 0.0,
        made_out: false,
        chain: Vec::new(),
    });
    if let Some(distance) = eye {
        known.certainty = (known.certainty + certainty_gain(distance, war)).min(1.0);
        if distance <= war.intel_weapons_tiles {
            known.weapons = enemy
                .weapons
                .iter()
                .map(|w| SightedWeapon {
                    item: w.item.clone(),
                    tier: w.tier.clone(),
                    count: w.count.round() as u32,
                })
                .filter(|w| w.count > 0)
                .collect();
            known.weapons_seen_turn = Some(cx.tick);
        }
        if distance <= war.intel_wounded_tiles {
            known.wounded = enemy.wounded;
            known.wounded_seen_turn = Some(cx.tick);
            // Readiness is read off the TRUE roster at this moment, through the own-unit function.
            let reading = roster_reading(
                enemy.size,
                enemy.wounded,
                &enemy.weapons,
                cx.person,
                cx.tuning,
                enemy.tiredness,
                cx.battle.tiredness_floor,
            );
            known.readiness = reading.readiness;
            known.readiness_word = readiness_word(reading.readiness, war).to_string();
            known.fatigue = enemy.tiredness;
        }
    }
    let draw = range_draw(cx.map_seed, people, enemy.unit);
    (known.size_low, known.size_high) =
        count_range(enemy.size, known.certainty, war.intel_count_spread, draw);
    if known.weapons_seen_turn.is_some() {
        (known.strength_low, known.strength_high) = strength_range(
            known.size_low,
            known.size_high,
            &known.weapons,
            cx.equipment,
            cx.person,
            cx.tuning,
        );
    }
    if known.certainty >= war.intel_units_certainty {
        known.made_out = true;
        known.chain = chain_of_command(cx.oob, enemy, cx.names, cx.army);
    }
    if cx.followed && enemy.kind == SightKind::Army {
        known.followed_turns += 1;
        let (orders, _) = cx.oob.effective_orders(enemy.unit, cx.battle);
        let mut read = false;
        if known.followed_turns >= war.intel_stance_follow_turns {
            known.stance = Some(orders.defence_share);
            read = true;
        }
        if known.followed_turns >= war.intel_front_follow_turns {
            known.front = Some(orders.front);
            read = true;
        }
        if known.followed_turns >= war.intel_pursuit_follow_turns {
            known.pursue = Some(orders.pursue == crate::battle::Pursuit::Pursue);
            read = true;
        }
        if read {
            known.orders_seen_turn = Some(cx.tick);
        }
    }
    known
}

/// The label's count: `N` when the range is a point, else `L-H` (an en dash).
fn count_label(army: &SightedArmy) -> String {
    if army.size_low == army.size_high {
        army.size_low.to_string()
    } else {
        format!("{}\u{2013}{}", army.size_low, army.size_high)
    }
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

    let scouts = army.kind == SightKind::Scouts;
    let mut label = format!(
        "{}: {} sighted at ({}, {}), {} {}",
        army.people_name,
        army.name,
        army.tile.x,
        army.tile.y,
        count_label(army),
        if army.kind == SightKind::Army {
            "soldiers"
        } else {
            "people"
        }
    );
    let mut detail = format!(
        "unit={} faction={} x={} y={} size_low={} size_high={} kind={} status={}",
        unit.0,
        army.faction.0,
        army.tile.x,
        army.tile.y,
        army.size_low,
        army.size_high,
        army.kind.as_str(),
        army.status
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
    let kind = if scouts {
        CommandEventKind::ScoutsSighted
    } else if army.toward_band.is_some() {
        label.push_str(&format!(
            "; closing on {}, {} hexes away, {} turns",
            army.toward_band_name, army.hexes_away, army.turns_to_reach
        ));
        detail.push_str(&format!(
            " toward_band={} toward_name={} hexes_away={} turns_to_reach={}",
            army.toward_band.map_or(0, |b| b.0),
            army.toward_band_name.replace(' ', "_"),
            army.hexes_away,
            army.turns_to_reach
        ));
        CommandEventKind::ArmyClosing
    } else {
        CommandEventKind::ArmySighted
    };
    CommandEventEntry::new(tick, kind, people, label, Some(detail))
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
    fn a_range_holds_the_true_size_and_is_exact_at_full_certainty() {
        for size in [0u32, 1, 5, 8, 40] {
            for step in 0..=10u32 {
                let certainty = step as f32 / 10.0;
                for draw_step in 0..20u32 {
                    let draw = draw_step as f32 / 20.0;
                    let (low, high) = count_range(size, certainty, 0.5, draw);
                    assert!(low <= size && size <= high, "{size} in {low}..{high}");
                }
            }
            assert_eq!(count_range(size, 1.0, 0.5, 0.7), (size, size));
        }
    }

    #[test]
    fn a_real_army_is_never_published_as_none() {
        for size in [1u32, 2] {
            for draw_step in 0..20u32 {
                let (low, high) = count_range(size, 0.0, 0.5, draw_step as f32 / 20.0);
                assert!(
                    low >= 1 && low <= size && size <= high,
                    "{size}: {low}..{high}"
                );
            }
        }
        assert_eq!(count_range(0, 0.0, 0.5, 0.9), (0, 0));
    }

    #[test]
    fn the_draw_is_a_stable_unit_fraction() {
        let draw = range_draw(7, FactionId(1), UnitId(3));
        assert!((0.0..1.0).contains(&draw));
        assert_eq!(draw, range_draw(7, FactionId(1), UnitId(3)));
        assert_ne!(draw, range_draw(7, FactionId(2), UnitId(3)));
    }

    #[test]
    fn compass_goes_the_short_way_round_a_wrapped_map() {
        let from = UVec2::new(1, 10);
        assert_eq!(compass_word(from, UVec2::new(38, 10), 40, true), "west");
        assert_eq!(compass_word(from, UVec2::new(38, 10), 40, false), "east");
    }
}
