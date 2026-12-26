//! Dealings-section state: the pending offers between peoples
//! (`docs/plan_early_diplomacy.md` §1, issue #233).
//!
//! **Viewer-scoped**: a frame carries the dealings addressed to the viewer's people and the ones the
//! viewer's people sent — another pair's dealings are theirs to know.

use serde::{Deserialize, Serialize};

use crate::state::population::MaterialBatchState;

/// **A goods list** — food, hay and material batches, the shipment's own cargo representation.
/// Never a summed value: food and hay are two accounts that never convert, and each material keeps
/// every rating (the band store's [`MaterialBatchState`] row, readings and all).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct DealingGoodsState {
    pub food: f32,
    pub fodder: f32,
    pub materials: Vec<MaterialBatchState>,
}

/// **One pending dealing** — addressed to a people, answered by `answer_dealing`, expiring on
/// silence.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct DealingState {
    /// Monotonic, never reused; the key `answer_dealing` addresses it by.
    pub id: u64,
    /// `"offer"`, `"proposal"`, `"counter"` or `"treaty_proposal"`.
    pub kind: String,
    pub sender_faction: u32,
    /// The band that sent it (the party's home band) — a durable id a client swaps its own label in
    /// for.
    pub sender_band: u64,
    pub receiver_faction: u32,
    pub receiver_band: u64,
    /// What was sent.
    pub goods_sent: DealingGoodsState,
    /// What is asked or returned. Empty on a stage-2 offer: the receiver names the return in its
    /// answer.
    pub goods_asked: DealingGoodsState,
    /// How many resolves it stays open for, counting the next one: `1` = answer this turn or
    /// silence refuses it.
    pub turns_left: u32,
    /// **Stage 4 (`proposal` / `counter`):** the band whose party will walk — the original proposer,
    /// whichever end is speaking. `0` on an offer. `goods_sent` is then what it SENDS and
    /// `goods_asked` what it asks BACK, from the shipper's point of view, as unrated lines.
    pub shipper_band: u64,
    /// How many workers the party carries: the shipper's on a proposal or counter, the waiting
    /// party's on an offer (what bounds the return it can walk home).
    pub party_workers: u32,
    /// **A treaty proposal's terms** (kind `"treaty_proposal"`) — the full terms asked for. Empty on
    /// every other kind.
    #[serde(default)]
    pub treaty: crate::state::treaties::TreatyTermsState,
    /// **Who carries a treaty proposal**: `"road"` or `"envoy"`; empty on every other kind.
    #[serde(default)]
    pub carrier: String,
    /// The waiting party's band id (an offer, a reply, an envoy's treaty proposal); `0` when none.
    #[serde(default)]
    pub party_band: u64,
    /// `"gift"` or `"offer"` on an offer-kind dealing (a gift takes no return); `""` otherwise.
    #[serde(default)]
    pub terms: String,
    /// **Warn-off dealings** (kinds `"demand"`, `"stay_offer"`, `"peace"`): the place a demand or
    /// stay offer is about (`kind` 0 on a peace dealing).
    #[serde(default)]
    pub source: crate::state::warn_off::WarnSourceState,
    /// A stay offer's turns; `0` on every other kind.
    #[serde(default)]
    pub stay_turns: u32,
    /// A stay offer's payer and demander; `0` on every other kind.
    #[serde(default)]
    pub payer_faction: u32,
    #[serde(default)]
    pub demander_faction: u32,
    /// A stay offer's pay, as unrated lines; empty on every other kind.
    #[serde(default)]
    pub pay_goods: DealingGoodsState,
    /// Whether a stay offer answers a demand.
    #[serde(default)]
    pub answers_demand: bool,
}
