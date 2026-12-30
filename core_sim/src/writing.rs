//! **WRITING - the third ceiling caps management, not people** (`docs/plan_civilization_steps.md`
//! -> "Writing: the third ceiling caps management, not people", `.claude/rules/core_sim/campaign.md`
//! -> "The books").
//!
//! A people keeps **books** on the things that hold goods in nobody's hands:
//!
//! | On the books | Counted by |
//! |---|---|
//! | A fixed store on or above `management.books_from_rung` (a granary, not a pit) | [`crate::fixed_store::granaries_on_the_books`] |
//! | A supply link a delivery crossed this turn | `logistics_pass::advance_logistics` |
//!
//! `kept` is their sum and `room` is `management.books_room`, or `books_room_with_writing` once the
//! people knows `writing` (a VALUE the stat takes, never a bonus). Over room, the fraction
//! `miscount_share x (kept - room) / kept` of the FOOD moving through the books goes missing.
//!
//! The reading is **recomputed every turn** by the supply pass and held in [`FactionBooks`]; it is
//! carried in `SimState` because the snapshot publishes it. `writing` itself is learned through [`crate::intensification::LadderKnowledge::ledger_credit`], the seam
//! `ritual` and `messengers` use, once per people per turn ([`credit_writing_practice`]).

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::{Res, ResMut, Resource};
use serde::{Deserialize, Serialize};

use crate::{
    intensification::{knows, LadderConfigHandle, LadderKnowledge},
    ladder_ids::BranchId,
    orders::FactionId,
    resources::DiscoveryProgressLedger,
    scalar::scalar_from_f32,
    supply_network_config::ManagementConfig,
};

/// The writing lesson's name in `intensification_ladder.json` (`knowledge.lesson_costs`,
/// `standalone_knowledges`) and in `start_profile_knowledge_tags.json`.
pub const WRITING_KNOWLEDGE: &str = "writing";

/// The discovery-ledger id of the writing lesson: the id after `granaries`' (2026), which follows
/// `messengers`' (2025).
pub const WRITING_DISCOVERY_ID: u32 = 2027;

/// One store on the books, named by its tile and branch (the improvement registry's own key).
pub type StoreKey = (u32, u32, BranchId);

/// **Does `faction` hold the writing lesson?** The ladder's one knowledge gate ([`knows`]).
pub fn knows_writing(
    ledger: &DiscoveryProgressLedger,
    faction: FactionId,
    knowledge: &LadderKnowledge,
) -> bool {
    knows(
        ledger,
        faction,
        WRITING_DISCOVERY_ID,
        knowledge.completion_threshold,
    )
}

/// **One people's books this turn.**
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct BooksReading {
    /// Granaries on the books plus routes that shipped goods.
    pub kept: u32,
    /// What the people keeps without loss (3, or 9 once it knows writing).
    pub room: u32,
    /// Granaries on the books.
    pub granaries: u32,
    /// Supply links a delivery crossed this turn.
    pub routes: u32,
    /// The share of food moving through the books that goes missing this turn.
    pub miscount_fraction: f32,
}

impl BooksReading {
    /// **A reading from its counts**: the room, the fraction.
    pub fn of(config: &ManagementConfig, granaries: u32, routes: u32, knows_writing: bool) -> Self {
        let kept = granaries + routes;
        let room = config.room(knows_writing);
        Self {
            kept,
            room,
            granaries,
            routes,
            miscount_fraction: config.miscount_fraction(kept, room),
        }
    }

    /// Whether the books are over room.
    pub fn over_room(&self) -> bool {
        self.kept > self.room
    }
}

/// **EVERY PEOPLE'S BOOKS THIS TURN** - rewritten by `supply::balance_supply_networks` at the top
/// of the Logistics stage, read by `fixed_store::deposit_into_stores` and the snapshot, and used by
/// [`credit_writing_practice`]. **Checkpoint state, not derived**: it is rebuilt every turn, but the
/// snapshot publishes it (`SedentarizationState.books*`) and a save load publishes its first frame
/// with no turn in between, so `readings` and `on_books` ride `SimState`. `touched` is within-turn
/// scratch (cleared by `begin_turn`, written by the deposit systems, read only by
/// [`credit_writing_practice`] after them in the same turn), so it is not carried.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct FactionBooks {
    readings: BTreeMap<FactionId, BooksReading>,
    on_books: BTreeMap<FactionId, BTreeSet<StoreKey>>,
    #[serde(skip)]
    touched: BTreeSet<StoreKey>,
}

impl FactionBooks {
    /// **Start a turn's books**: the readings and the granaries on the books replace last turn's, and
    /// the stores that saw traffic start over.
    pub fn begin_turn(
        &mut self,
        readings: BTreeMap<FactionId, BooksReading>,
        on_books: BTreeMap<FactionId, BTreeSet<StoreKey>>,
    ) {
        self.readings = readings;
        self.on_books = on_books;
        self.touched.clear();
    }

    /// **Count the routes a turn's deliveries crossed** (the logistics pass, which knows them only
    /// after planning): the reading is struck again with `routes`, the granaries unchanged.
    pub fn count_routes(
        &mut self,
        config: &crate::supply_network_config::ManagementConfig,
        faction: FactionId,
        routes: u32,
        knows_writing: bool,
    ) {
        let granaries = self.on_books.get(&faction).map_or(0, |s| s.len() as u32);
        self.readings.insert(
            faction,
            BooksReading::of(config, granaries, routes, knows_writing),
        );
    }

    /// `faction`'s reading (all zero for a people with nothing on the books).
    pub fn reading(&self, faction: FactionId) -> BooksReading {
        self.readings.get(&faction).copied().unwrap_or_default()
    }

    /// The fraction of food moving through `faction`'s books that goes missing this turn.
    pub fn miscount_fraction(&self, faction: FactionId) -> f32 {
        self.reading(faction).miscount_fraction
    }

    /// Whether `store` is a granary (or better) on `faction`'s books.
    pub fn is_on_books(&self, faction: FactionId, store: StoreKey) -> bool {
        self.on_books
            .get(&faction)
            .is_some_and(|stores| stores.contains(&store))
    }

    /// Record that `store` had a deposit or a draw this turn.
    pub fn touch(&mut self, store: StoreKey) {
        self.touched.insert(store);
    }

    /// How many of `faction`'s granaries on the books carried traffic this turn.
    pub fn granaries_with_traffic(&self, faction: FactionId) -> u32 {
        self.on_books.get(&faction).map_or(0, |stores| {
            stores
                .iter()
                .filter(|key| self.touched.contains(*key))
                .count() as u32
        })
    }

    /// Every people with a reading this turn.
    pub fn factions(&self) -> impl Iterator<Item = FactionId> + '_ {
        self.readings.keys().copied()
    }
}

/// **The practice a people's books pay toward `writing` this turn**: each thing on the books that
/// carried traffic (a route that shipped, a granary with a deposit or a draw) is worth
/// `writing_lesson_per_thing`, times `writing_lesson_over_room_multiplier` while over room. Zero
/// things is zero practice.
pub fn writing_practice(
    knowledge: &LadderKnowledge,
    reading: &BooksReading,
    granaries_with_traffic: u32,
) -> f32 {
    let things_active = reading.routes + granaries_with_traffic;
    if things_active == 0 {
        return 0.0;
    }
    let pace = if reading.over_room() {
        knowledge.writing_lesson_over_room_multiplier
    } else {
        1.0
    };
    things_active as f32 * knowledge.writing_lesson_per_thing * pace
}

/// **ANY PRACTICE TOWARD WRITING, through the one seam.** A practice at or below zero credits
/// nothing.
pub fn credit_writing_progress(
    knowledge: &LadderKnowledge,
    faction: FactionId,
    practice: f32,
    ledger: &mut DiscoveryProgressLedger,
    record: &mut crate::knowledge_practice::KnowledgePracticeThisTurn,
) {
    if practice <= 0.0 {
        return;
    }
    let Some(amount) = knowledge.ledger_credit(WRITING_KNOWLEDGE, practice) else {
        return;
    };
    ledger.add_progress(faction, WRITING_DISCOVERY_ID, scalar_from_f32(amount));
    // The books are the PEOPLE's, not one band's, so no band is named.
    record.record_practice(faction, None, WRITING_DISCOVERY_ID, amount);
}

/// **KEEPING BOOKS TEACHES WRITING** - once per people per turn, after the deposits (Population
/// stage, behind `deposit_into_stores`): the things on the books that carried traffic pay
/// [`writing_practice`] through the ledger seam.
pub fn credit_writing_practice(
    books: Res<FactionBooks>,
    ladder: Res<LadderConfigHandle>,
    mut discovery: ResMut<DiscoveryProgressLedger>,
    mut record: ResMut<crate::knowledge_practice::KnowledgePracticeThisTurn>,
) {
    let ladder = ladder.get();
    for faction in books.factions().collect::<Vec<_>>() {
        let practice = writing_practice(
            &ladder.knowledge,
            &books.reading(faction),
            books.granaries_with_traffic(faction),
        );
        credit_writing_progress(
            &ladder.knowledge,
            faction,
            practice,
            &mut discovery,
            &mut record,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn room_is_a_value_writing_swaps_in() {
        let cfg = ManagementConfig::default();
        assert_eq!(BooksReading::of(&cfg, 2, 1, false).room, 3);
        assert_eq!(BooksReading::of(&cfg, 2, 1, true).room, 9);
    }

    #[test]
    fn within_room_nothing_goes_missing_and_over_room_the_excess_share_does() {
        let cfg = ManagementConfig::default();
        assert_eq!(BooksReading::of(&cfg, 2, 1, false).miscount_fraction, 0.0);
        assert_eq!(BooksReading::of(&cfg, 0, 0, false).miscount_fraction, 0.0);
        // kept 6, room 3: 0.25 x 3 / 6.
        let over = BooksReading::of(&cfg, 4, 2, false);
        assert!((over.miscount_fraction - 0.125).abs() < 1e-6);
        assert_eq!(BooksReading::of(&cfg, 4, 2, true).miscount_fraction, 0.0);
    }

    /// Practice is nothing with nothing on the books in use, and the over-room multiplier doubles
    /// the same traffic.
    #[test]
    fn practice_is_zero_with_nothing_on_the_books_and_doubled_over_room() {
        let ladder = crate::intensification::LadderConfig::builtin();
        let knowledge = &ladder.knowledge;
        let cfg = ManagementConfig::default();
        let idle = BooksReading::of(&cfg, 0, 0, false);
        assert_eq!(writing_practice(knowledge, &idle, 0), 0.0);
        // Kept granaries that saw no traffic teach nothing.
        let kept_idle = BooksReading::of(&cfg, 2, 0, false);
        assert_eq!(writing_practice(knowledge, &kept_idle, 0), 0.0);
        // Two routes shipping, within room.
        let within = BooksReading::of(&cfg, 0, 2, false);
        let base = writing_practice(knowledge, &within, 0);
        assert!(base > 0.0, "liveness: traffic must teach");
        // The same two shipping with the books over room.
        let over = BooksReading::of(&cfg, 4, 2, false);
        assert!(over.over_room());
        let strained = writing_practice(knowledge, &over, 0);
        assert!(
            (strained - base * knowledge.writing_lesson_over_room_multiplier).abs() < 1e-6,
            "over room multiplies the practice: {strained} against {base}"
        );
    }
}
