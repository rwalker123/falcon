//! Warn-off state (`docs/plan_warn_off.md`, issue #844): the hostilities, refused demands, leave
//! promises and pay-to-stay contracts the viewer's people is party to, and the sources in the
//! viewer's sight that another people works.
//!
//! **Viewer-scoped.** A third people's pairs are theirs to know. A foreign working states the
//! source, the people and (only when that band's own row is already published) the band: never its
//! hands, rungs, progress or yields.

use serde::{Deserialize, Serialize};

use crate::state::dealings::DealingGoodsState;

/// No source (a peace dealing names none).
pub const WARN_SOURCE_NONE: u8 = 0;
/// A tile source: `x` and `y` name it.
pub const WARN_SOURCE_TILE: u8 = 1;
/// A herd source: `herd_id` names it.
pub const WARN_SOURCE_HERD: u8 = 2;

/// A pay-to-stay contract still waiting for its goods to arrive.
pub const STAY_STATE_AWAITING_PAYMENT: &str = "awaiting_payment";
/// A pay-to-stay contract that was paid and is running.
pub const STAY_STATE_RUNNING: &str = "running";

/// **A source a people can be warned off**: a tile, or a herd by id.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct WarnSourceState {
    /// `WARN_SOURCE_NONE`, `WARN_SOURCE_TILE` or `WARN_SOURCE_HERD`.
    pub kind: u8,
    pub x: u32,
    pub y: u32,
    pub herd_id: String,
}

/// **One hostility the viewer's people is party to.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct HostilityState {
    pub other_faction: u32,
    pub since_turn: u64,
    pub last_attack_turn: u64,
    pub started_by: u32,
    /// The attacker's war leader's name; empty when the attack had none.
    pub war_leader: String,
}

/// **A demand one of the pair refused or ignored.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct RefusedDemandState {
    pub demander: u32,
    pub refuser: u32,
    pub source: WarnSourceState,
    pub turn: u64,
}

/// **A promise to leave a source.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct LeavePromiseState {
    pub promiser: u32,
    pub to: u32,
    pub source: WarnSourceState,
    pub turn: u64,
}

/// **One pay-to-stay contract the viewer's people is party to.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct StayContractState {
    pub id: u64,
    pub payer: u32,
    pub demander: u32,
    pub source: WarnSourceState,
    pub goods: DealingGoodsState,
    pub turns: u32,
    /// `STAY_STATE_AWAITING_PAYMENT` or `STAY_STATE_RUNNING`.
    pub state: String,
    /// The turn a running contract lapses on; `0` while it awaits payment.
    pub ends_turn: u64,
}

/// **Another people working a source the viewer has in sight now.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct ForeignWorkingState {
    pub source: WarnSourceState,
    /// The tile the source stands on (a herd's current tile).
    pub x: u32,
    pub y: u32,
    pub faction: u32,
    /// The working band, only when that band's own row is already published to the viewer; else `0`.
    pub band: u64,
    /// Whether the viewer's own people works or owns this source (`works_source`), so the client never
    /// re-derives it.
    pub ours_too: bool,
}

/// **One source soldiers hold**, seen by the holding people and the people held against only.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct HeldSourceState {
    pub holder: u32,
    pub against: u32,
    pub source: WarnSourceState,
    pub unit: u64,
    pub since_turn: u64,
}

/// **One envoy still walking with a message about a source**: the sending people's own rows only.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct WarnOnTheWayState {
    pub from: u32,
    pub to: u32,
    /// `demand` or `stay_offer`, as `DealingState.kind` reads.
    pub kind: String,
    pub source: WarnSourceState,
    /// The envoy party's band id.
    pub party: u64,
    /// The envoy has delivered and walks home with an answer the sender has not heard.
    pub returning: bool,
}

/// **The warn-off section**, restated whole when any list moves.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct WarnOffState {
    pub hostilities: Vec<HostilityState>,
    pub refused_demands: Vec<RefusedDemandState>,
    pub leave_promises: Vec<LeavePromiseState>,
    pub stay_contracts: Vec<StayContractState>,
    pub foreign_workings: Vec<ForeignWorkingState>,
    /// `diplomacy.stay.default_turns`, echoed so a client never restates it.
    pub stay_default_turns: u32,
    /// Sources soldiers hold, for the holder and the people held against only.
    pub held_sources: Vec<HeldSourceState>,
    /// The viewer's own envoys still walking with a demand or a stay offer.
    pub on_the_way: Vec<WarnOnTheWayState>,
}
