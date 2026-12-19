//! **The line an onlooking people gets when a battle between two other peoples settles**
//! (`.claude/rules/core_sim/battles.md` -> "The wire").
//!
//! One [`CommandEventKind::BattleWitnessed`] per onlooker, filed the turn the battle settles, for a
//! camp battle with a marching attacker and for a field battle. A pack's raid on a camp and a recon
//! skirmish file none. Who counts as an onlooker is the wire's own test: not a participant
//! ([`participates`]) and its map holds the site tile in sight ([`VisibilityLedger::is_in_sight`]
//! over [`site_tile`]), so the feed and the wire cannot disagree about who watched.

use std::collections::{BTreeMap, BTreeSet};

use super::{Attacker, Battle, BattleOutcome, BattleSite, Battles};
use crate::army::OrderOfBattle;
use crate::components::BandId;
use crate::faction_names::FactionNames;
use crate::orders::FactionId;
use crate::resources::{CommandEventEntry, CommandEventKind, CommandEventLog};
use crate::snapshot::battles::{participates, site_tile, CampInfo};
use crate::visibility::VisibilityLedger;

/// What the witness pass reads: the world's peoples and how it sees.
pub(super) struct WitnessWorld<'a> {
    pub tick: u64,
    /// Every registered people: the candidates for an onlooker.
    pub peoples: &'a [FactionId],
    pub names: Option<&'a FactionNames>,
    /// Every camp band's people, name and tile, whichever people owns it.
    pub camps: &'a BTreeMap<BandId, CampInfo>,
    pub fog_enabled: bool,
    pub visibility: Option<&'a VisibilityLedger>,
}

/// File a witness line for every settled battle of the turn that a people watched without fighting.
pub(super) fn file_witness_lines(
    world: &WitnessWorld<'_>,
    battles: &Battles,
    oob: &OrderOfBattle,
    event_log: &mut CommandEventLog,
) {
    // A carried battle was witnessed on its settling turn.
    for battle in battles.by_id.values().filter(|b| !b.carried) {
        let (Some(outcome), Attacker::Unit { faction, .. }) = (battle.outcome, &battle.attacker)
        else {
            continue;
        };
        let Some(site) = site_tile(battle, world.camps) else {
            continue;
        };
        let (label, detail) = describe(world, battle, oob, *faction, outcome);
        for people in world.peoples {
            let own_bands: BTreeSet<BandId> = world
                .camps
                .iter()
                .filter(|(_, info)| info.faction == *people)
                .map(|(band, _)| *band)
                .collect();
            if participates(battle, *people, &own_bands, Some(oob)) {
                continue;
            }
            let seen = match world.visibility {
                Some(ledger) => ledger.is_in_sight(world.fog_enabled, *people, Some(site)),
                None => !world.fog_enabled,
            };
            if seen {
                event_log.push(CommandEventEntry::new(
                    world.tick,
                    CommandEventKind::BattleWitnessed,
                    *people,
                    label.clone(),
                    Some(detail.clone()),
                ));
            }
        }
    }
}

fn people_name(world: &WitnessWorld<'_>, faction: FactionId) -> String {
    world
        .names
        .and_then(|names| names.name(faction))
        .map_or_else(|| format!("Faction {}", faction.0), str::to_string)
}

/// The composed label and detail of one battle's witness line.
fn describe(
    world: &WitnessWorld<'_>,
    battle: &Battle,
    oob: &OrderOfBattle,
    attacker: FactionId,
    outcome: BattleOutcome,
) -> (String, String) {
    let attacker_name = people_name(world, attacker);
    let base = format!(
        "battle={} outcome={outcome:?} rounds={}",
        battle.id.0, battle.rounds_fought
    );
    match battle.site {
        BattleSite::Camp(camp) => {
            let info = world.camps.get(&camp);
            let camp_faction = info.map(|i| i.faction).unwrap_or(attacker);
            let camp_name = info
                .map(|i| i.name.clone())
                .filter(|name| !name.is_empty())
                .unwrap_or_else(|| crate::band_label(camp));
            let result = match outcome {
                BattleOutcome::CampTaken => "the camp fell",
                BattleOutcome::CampHeld => "the camp held",
                BattleOutcome::Spared => "both sides broke",
            };
            (
                format!(
                    "{attacker_name} attacked {camp_name} of the {}: {result}",
                    people_name(world, camp_faction)
                ),
                format!(
                    "{base} band={} attacker={} camp_faction={}",
                    camp.0, attacker.0, camp_faction.0
                ),
            )
        }
        BattleSite::Field { tile } => {
            let other = battle
                .groups
                .iter()
                .filter_map(|group| group.unit)
                .filter_map(|unit| oob.units.get(&unit).map(|u| u.faction))
                .find(|faction| *faction != attacker)
                .unwrap_or(attacker);
            let other_name = people_name(world, other);
            let result = match outcome {
                BattleOutcome::CampTaken => format!("the {attacker_name} prevailed"),
                BattleOutcome::CampHeld => format!("the {other_name} held"),
                BattleOutcome::Spared => "both sides broke".to_string(),
            };
            (
                format!(
                    "{attacker_name} and {other_name} fought at ({}, {}): {result}",
                    tile.x, tile.y
                ),
                format!(
                    "{base} field={},{} factions={},{}",
                    tile.x, tile.y, attacker.0, other.0
                ),
            )
        }
    }
}
