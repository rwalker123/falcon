use super::*;

use crate::{
    diplomacy_config::DiplomacyConfig,
    goodwill::{Goodwill, KnownGoodwill},
    word::{PeoplesWord, WordEntry},
};

/// The word columns of a row.
fn with_word(mut row: GoodwillState, word: WordEntry) -> GoodwillState {
    row.word_kept = word.kept;
    row.word_broken = word.broken;
    row.word_unpaid = word.unpaid;
    row.word_total = word.total();
    row
}

/// **What other peoples are known to think of the viewer's** (`docs/plan_early_diplomacy.md` §2):
/// the viewer's own rows of the carried-news ledger, one per other people, in that people's id
/// order. Each row is the opinion as its reasons plus their sum, and the turn it was observed —
/// never the live opinion, which the other people's own frame alone would know.
pub(crate) fn goodwill_states(known: &KnownGoodwill, viewer: FactionId) -> Vec<GoodwillState> {
    known
        .for_viewer(viewer)
        .map(|(other, news)| {
            with_word(
                GoodwillState {
                    other_faction: other.0,
                    gifts: news.components.gifts,
                    exchanges: news.components.exchanges,
                    stationed: news.components.stationed,
                    link: news.components.link,
                    treaty: news.components.treaty,
                    breach: news.components.breach,
                    demanded: news.components.demanded,
                    attacked: news.components.attacked,
                    total: news.components.total(),
                    reported_turn: news.turn,
                    ..Default::default()
                },
                news.word,
            )
        })
        .collect()
}

/// **What the viewer's own people think of each other people, right now**: every opinion and every
/// word the viewer's people hold, one row per other people in that people's id order — the union of
/// the two ledgers, so a pair with a word and no opinion (or the reverse) still has its row — with
/// `reported_turn` the current turn (it is live, not carried). The viewer's opinion is its own to
/// know; no other people's opinion is ever published here.
pub(crate) fn own_goodwill_states(
    goodwill: &Goodwill,
    word: Option<&PeoplesWord>,
    viewer: FactionId,
    tick: u64,
) -> Vec<GoodwillState> {
    let mut others: std::collections::BTreeSet<FactionId> = goodwill
        .iter()
        .filter(|((holder, _), _)| *holder == viewer)
        .map(|((_, about), _)| *about)
        .collect();
    if let Some(word) = word {
        others.extend(
            word.iter()
                .filter(|((holder, _), _)| *holder == viewer)
                .map(|((_, about), _)| *about),
        );
    }
    others
        .into_iter()
        .map(|about| {
            let entry = goodwill.get(viewer, about);
            with_word(
                GoodwillState {
                    other_faction: about.0,
                    gifts: entry.gifts,
                    exchanges: entry.exchanges,
                    stationed: entry.stationed,
                    link: entry.link,
                    treaty: entry.treaty,
                    breach: entry.breach,
                    demanded: entry.demanded,
                    attacked: entry.attacked,
                    total: entry.total(),
                    reported_turn: tick,
                    ..Default::default()
                },
                word.map(|word| word.get(viewer, about)).unwrap_or_default(),
            )
        })
        .collect()
}

/// **The word cuts**, off the config, so the client never restates them.
pub(crate) fn goodwill_cuts(config: &DiplomacyConfig) -> GoodwillCutsState {
    GoodwillCutsState {
        wary_below: config.goodwill.wary_below,
        friendly_above: config.goodwill.friendly_above,
        word_doubted_below: config.word.doubted_below,
        word_trusted_above: config.word.trusted_above,
    }
}
