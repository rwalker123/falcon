//! **WHAT PRACTICE TAUGHT EACH PEOPLE LAST TURN** — the pace the knowledge screen quotes
//! (`.claude/rules/core_sim/intensification.md` → "The practice record").
//!
//! The ledger says how far a knowledge has come; it cannot say how fast. This resource is the rate:
//! for each `(people, discovery)`, the ledger progress that PRACTICE credited during the turn just
//! resolved and the distinct bands whose practice produced it.
//!
//! ⛔ **PRACTICE ONLY.** Contact lessons ([`crate::knowledge_contact`]) are published on their own
//! wire list with their own channel, so they never land here; neither do start profiles, migrated
//! knowledge, great discoveries or debug grants — none of those is a band doing the thing.
//!
//! **Cleared at the top of every turn** by [`clear_practice_record`], before any practice system
//! runs, so at capture it holds exactly the turn just resolved. It rides the checkpoint
//! (`SimState::knowledge_practice`) because a restored world is captured before it runs a turn, and
//! a pace that read `0` there would be a flicker the player sees on every load.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::{ResMut, Resource};
use serde::{Deserialize, Serialize};

use crate::{components::BandId, orders::FactionId};

/// One `(people, discovery)`'s practice over the last turn.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct PracticeRecord {
    /// Ledger progress (`0..1` units, i.e. after `LadderKnowledge::ledger_credit`) practice credited.
    pub credit: f32,
    /// The distinct bands whose practice produced it. A credit with no band in hand (faction-level
    /// practice) adds to `credit` and to no band.
    pub bands: BTreeSet<BandId>,
}

/// The turn's practice record, keyed by the people and the discovery id the ledger is keyed by.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct KnowledgePracticeThisTurn {
    entries: BTreeMap<(FactionId, u32), PracticeRecord>,
}

impl KnowledgePracticeThisTurn {
    /// **THE ONE WRITER** — called beside every place practice credits the ledger. `amount` is the
    /// ledger progress actually credited; a non-positive one records nothing.
    pub fn record_practice(
        &mut self,
        faction: FactionId,
        band: Option<BandId>,
        discovery_id: u32,
        amount: f32,
    ) {
        if amount <= 0.0 {
            return;
        }
        let entry = self.entries.entry((faction, discovery_id)).or_default();
        entry.credit += amount;
        if let Some(band) = band {
            entry.bands.insert(band);
        }
    }

    /// Names `band` among those practicing `discovery_id`, once a credit for it has been recorded
    /// (a no-op before, so a band can never be a practitioner of something that taught nothing).
    pub fn join_practice(&mut self, faction: FactionId, band: BandId, discovery_id: u32) {
        if let Some(entry) = self.entries.get_mut(&(faction, discovery_id)) {
            entry.bands.insert(band);
        }
    }

    /// What practice credited `faction` toward `discovery_id` last turn, if anything.
    pub fn get(&self, faction: FactionId, discovery_id: u32) -> Option<&PracticeRecord> {
        self.entries.get(&(faction, discovery_id))
    }

    /// Ledger progress practice credited last turn; `0.0` when none.
    pub fn credit(&self, faction: FactionId, discovery_id: u32) -> f32 {
        self.get(faction, discovery_id)
            .map_or(0.0, |record| record.credit)
    }

    /// How many distinct bands practiced it last turn.
    pub fn practitioners(&self, faction: FactionId, discovery_id: u32) -> u32 {
        self.get(faction, discovery_id)
            .map_or(0, |record| record.bands.len() as u32)
    }

    /// Forget the previous turn.
    pub fn clear(&mut self) {
        self.entries.clear();
    }
}

/// Opens the turn's record, scheduled before the first stage so every practice system fills a fresh
/// one.
pub fn clear_practice_record(mut record: ResMut<KnowledgePracticeThisTurn>) {
    record.clear();
}

#[cfg(test)]
mod tests {
    use super::*;

    const PEOPLE: FactionId = FactionId(1);
    const DISCOVERY: u32 = 7;

    #[test]
    fn credit_accumulates_and_bands_dedup() {
        let mut record = KnowledgePracticeThisTurn::default();
        record.record_practice(PEOPLE, Some(BandId(1)), DISCOVERY, 0.25);
        record.record_practice(PEOPLE, Some(BandId(1)), DISCOVERY, 0.25);
        record.record_practice(PEOPLE, Some(BandId(2)), DISCOVERY, 0.125);
        record.record_practice(PEOPLE, None, DISCOVERY, 0.125);
        assert_eq!(record.credit(PEOPLE, DISCOVERY), 0.75);
        assert_eq!(record.practitioners(PEOPLE, DISCOVERY), 2);
        assert_eq!(record.credit(FactionId(2), DISCOVERY), 0.0);
    }

    #[test]
    fn nothing_credited_records_nothing() {
        let mut record = KnowledgePracticeThisTurn::default();
        record.record_practice(PEOPLE, Some(BandId(1)), DISCOVERY, 0.0);
        assert_eq!(record, KnowledgePracticeThisTurn::default());
    }

    #[test]
    fn the_turn_clear_resets_it() {
        let mut record = KnowledgePracticeThisTurn::default();
        record.record_practice(PEOPLE, Some(BandId(1)), DISCOVERY, 0.5);
        record.clear();
        assert_eq!(record.credit(PEOPLE, DISCOVERY), 0.0);
        assert_eq!(record.practitioners(PEOPLE, DISCOVERY), 0);
    }
}
