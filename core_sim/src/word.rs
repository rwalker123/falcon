//! A people's word — how far one people trusts another's promises (`docs/plan_borders.md`, "A
//! people's word", issue #1062).
//!
//! **Goodwill is how one people feels about another; the word is whether it trusts what the other
//! people says it will do.** One record per ordered pair `(holder, about)`, from −1 to +1,
//! starting at 0. Gifts, exchanges, stationed parties and links never move it; only keeping and
//! breaking promises do.
//!
//! **The entry is its reasons**, on [`crate::goodwill::GoodwillEntry`]'s rules: one `f32` per
//! reason ([`WordEntry`]), the total their sum, fade proportional on every component, a credit
//! that would carry the total past `[-1, +1]` scaled to land on the bound. `kept` is never below
//! zero; `broken` and `unpaid` are never above it.
//!
//! **What another people thinks of your word is learned the way its goodwill is** — it rides
//! [`crate::goodwill::GoodwillNews`] — except that a breach or an unpaid shipment is witnessed by
//! both peoples, so [`witness`] records it both ways at that moment.

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    diplomacy_config::DiplomacyConfigHandle,
    goodwill::{Goodwill, GoodwillNews, KnownGoodwill},
    orders::FactionId,
};

/// The lowest total a word can reach.
pub const WORD_FLOOR: f32 = -1.0;
/// The highest total a word can reach.
pub const WORD_CEILING: f32 = 1.0;

/// Which reason raised (or lowered) a word. One component of [`WordEntry`] each.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WordSource {
    /// A treaty stood another turn (never lifts `kept` above `word.kept_cap`).
    Kept,
    /// A treaty was ended (negative).
    Broken,
    /// An agreed payment was not made (negative).
    Unpaid,
}

/// **A word as its reasons.** The total is [`Self::total`], never stored.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct WordEntry {
    pub kept: f32,
    pub broken: f32,
    pub unpaid: f32,
}

impl WordEntry {
    /// The word: the sum of its reasons.
    pub fn total(&self) -> f32 {
        self.kept + self.broken + self.unpaid
    }

    fn component_mut(&mut self, source: WordSource) -> &mut f32 {
        match source {
            WordSource::Kept => &mut self.kept,
            WordSource::Broken => &mut self.broken,
            WordSource::Unpaid => &mut self.unpaid,
        }
    }

    /// Proportional fade on every component: `x -= x × fade`.
    fn fade(&mut self, fade_per_turn: f32) {
        for component in [&mut self.kept, &mut self.broken, &mut self.unpaid] {
            *component -= *component * fade_per_turn;
        }
    }

    fn is_zero(&self) -> bool {
        *self == Self::default()
    }
}

/// **Every word, keyed `(holder, about)`.** `SimState`. A self-pair is never stored:
/// [`Self::credit`], the one seam every source writes through, enforces it.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct PeoplesWord {
    entries: BTreeMap<(FactionId, FactionId), WordEntry>,
}

impl PeoplesWord {
    /// What `holder` makes of `about`'s word, as its reasons. Zero for a pair never credited.
    pub fn get(&self, holder: FactionId, about: FactionId) -> WordEntry {
        self.entries
            .get(&(holder, about))
            .copied()
            .unwrap_or_default()
    }

    /// **THE credit seam**, with [`Goodwill::credit`]'s rules: a self-pair and a non-finite or
    /// zero amount do nothing, and a credit that would carry the total past `[-1, +1]` is scaled
    /// so the total lands on the bound (existing components are never rescaled).
    pub fn credit(&mut self, holder: FactionId, about: FactionId, source: WordSource, amount: f32) {
        if holder == about || !amount.is_finite() || amount == 0.0 {
            return;
        }
        let entry = self.entries.entry((holder, about)).or_default();
        let total = entry.total();
        let landed = (total + amount).clamp(WORD_FLOOR, WORD_CEILING);
        *entry.component_mut(source) += landed - total;
        if entry.is_zero() {
            self.entries.remove(&(holder, about));
        }
    }

    /// **A turn of a treaty kept**: `per_turn` into `kept`, never lifting `kept` above `cap`.
    pub fn credit_kept(&mut self, holder: FactionId, about: FactionId, per_turn: f32, cap: f32) {
        let room = (cap - self.get(holder, about).kept).max(0.0);
        self.credit(holder, about, WordSource::Kept, per_turn.min(room));
    }

    /// Fade every entry once, proportionally; entries faded to nothing are dropped.
    pub fn fade(&mut self, fade_per_turn: f32) {
        for entry in self.entries.values_mut() {
            entry.fade(fade_per_turn);
        }
        self.entries.retain(|_, entry| !entry.is_zero());
    }

    pub fn iter(&self) -> impl Iterator<Item = (&(FactionId, FactionId), &WordEntry)> {
        self.entries.iter()
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

/// **Credit a witnessed word event and tell both peoples at once.** `amount` lands on `holder`'s
/// word of `about` under `source`; then each people's [`KnownGoodwill`] row of the other is
/// replaced with what the other thinks of it as it stands now, stamped `turn`
/// ([`KnownGoodwill::record_witnessed`]) — both were there, so no party carries this news.
#[allow(clippy::too_many_arguments)]
pub fn witness(
    word: &mut PeoplesWord,
    goodwill: &Goodwill,
    known: &mut KnownGoodwill,
    holder: FactionId,
    about: FactionId,
    source: WordSource,
    amount: f32,
    turn: u64,
) {
    if holder == about {
        return;
    }
    word.credit(holder, about, source, amount);
    for (viewer, other) in [(holder, about), (about, holder)] {
        known.record_witnessed(
            viewer,
            other,
            GoodwillNews::of(goodwill, word, other, viewer, turn),
        );
    }
}

/// **Fade every word once**, in `TurnStage::Influence` beside [`crate::goodwill::fade_goodwill`].
pub fn fade_word(config: Res<DiplomacyConfigHandle>, mut word: ResMut<PeoplesWord>) {
    if word.is_empty() {
        return;
    }
    word.fade(config.get().word.fade_per_turn);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::goodwill::GoodwillSource;

    const A: FactionId = FactionId(0);
    const B: FactionId = FactionId(1);
    const EPSILON: f32 = 1e-5;

    #[test]
    fn a_self_pair_a_zero_and_a_non_finite_amount_are_never_stored() {
        let mut word = PeoplesWord::default();
        word.credit(A, A, WordSource::Kept, 0.1);
        word.credit(A, B, WordSource::Kept, 0.0);
        word.credit(A, B, WordSource::Kept, f32::NAN);
        word.credit(A, B, WordSource::Broken, f32::NEG_INFINITY);
        assert!(word.is_empty());
    }

    #[test]
    fn the_total_is_the_sum_of_the_reasons_and_each_credit_lands_in_its_own() {
        let mut word = PeoplesWord::default();
        word.credit(A, B, WordSource::Kept, 0.1);
        word.credit(A, B, WordSource::Unpaid, -0.05);
        let entry = word.get(A, B);
        assert!((entry.kept - 0.1).abs() < EPSILON);
        assert!((entry.unpaid + 0.05).abs() < EPSILON);
        assert!((entry.total() - 0.05).abs() < EPSILON);
        assert_eq!(word.get(B, A), WordEntry::default(), "ordered pair");
    }

    #[test]
    fn a_credit_past_a_bound_lands_exactly_on_it_without_rescaling_components() {
        let mut word = PeoplesWord::default();
        word.credit(A, B, WordSource::Broken, -0.7);
        word.credit(A, B, WordSource::Unpaid, -0.9);
        let entry = word.get(A, B);
        assert!((entry.total() - WORD_FLOOR).abs() < EPSILON);
        assert!((entry.broken + 0.7).abs() < EPSILON);
        assert!((entry.unpaid + 0.3).abs() < EPSILON);
    }

    #[test]
    fn kept_stops_at_its_cap_and_never_goes_past_it() {
        let mut word = PeoplesWord::default();
        for _ in 0..100 {
            word.credit_kept(A, B, 0.04, 0.2);
        }
        assert!((word.get(A, B).kept - 0.2).abs() < EPSILON);
        word.credit_kept(A, B, 0.04, 0.2);
        assert!((word.get(A, B).kept - 0.2).abs() < EPSILON);
    }

    #[test]
    fn fade_is_proportional_on_every_component_and_drops_what_reaches_nothing() {
        let mut word = PeoplesWord::default();
        word.credit(A, B, WordSource::Kept, 0.2);
        word.credit(A, B, WordSource::Broken, -0.5);
        let before = word.get(A, B);
        word.fade(0.1);
        let after = word.get(A, B);
        assert!((after.kept - before.kept * 0.9).abs() < EPSILON);
        assert!((after.broken - before.broken * 0.9).abs() < EPSILON);
        word.fade(1.0);
        assert!(word.is_empty());
    }

    #[test]
    fn a_witnessed_event_replaces_news_held_for_the_same_turn_on_both_sides() {
        let goodwill = {
            let mut goodwill = Goodwill::default();
            goodwill.credit(A, B, GoodwillSource::Gift, 0.1);
            goodwill
        };
        let mut word = PeoplesWord::default();
        let mut known = KnownGoodwill::default();
        // A treaty's refresh already stamped turn 7 with a clean word.
        for (viewer, other) in [(A, B), (B, A)] {
            known.record(
                viewer,
                other,
                GoodwillNews::of(&goodwill, &word, other, viewer, 7),
            );
        }
        witness(
            &mut word,
            &goodwill,
            &mut known,
            A,
            B,
            WordSource::Unpaid,
            -0.05,
            7,
        );
        // B learns what A makes of B's word; A holds B's view of A's.
        let b_knows = known.get(B, A).expect("B holds news of A");
        assert!(
            (b_knows.word.unpaid + 0.05).abs() < EPSILON,
            "same turn, replaced"
        );
        assert_eq!(b_knows.turn, 7);
        assert!(known.get(A, B).is_some());
    }
}
