//! Campaign-section state: campaign profiles, victory, command events, and The Telling.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct CampaignLabel {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub profile_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title_loc_key: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub subtitle: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub subtitle_loc_key: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct CampaignProfileState {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title_loc_key: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub subtitle: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub subtitle_loc_key: Option<String>,
    #[serde(default)]
    pub starting_units: Vec<CampaignStartingUnitState>,
    #[serde(default)]
    pub inventory: Vec<CampaignInventoryEntryState>,
    #[serde(default)]
    pub knowledge_tags: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub primary_food_module: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub secondary_food_module: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct CampaignInventoryEntryState {
    pub item: String,
    pub quantity: i64,
}

/// Which ticks one narrative beat has fired on (`core_sim::telling::BeatLedger`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatFiredState {
    #[serde(default)]
    pub beat: String,
    #[serde(default)]
    pub ticks: Vec<u64>,
}

/// One `signal → value` pair in the beat ledger's edge state (or one `axis → value` pair of the
/// stance vector — the same shape, keyed differently). `value` is **fixed-point raw**
/// (`Scalar::SCALE` = 1.0), so a rollback restores bit-exact samples.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatSignalValueState {
    #[serde(default)]
    pub signal: String,
    /// Fixed-point raw (`Scalar::SCALE` = 1.0).
    #[serde(default)]
    pub value: i64,
}

/// One signal's rolling sample history, oldest first, capped at `trend.max_history_turns`.
/// Samples are **fixed-point raw** (`Scalar::SCALE` = 1.0).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatSignalHistoryState {
    #[serde(default)]
    pub signal: String,
    #[serde(default)]
    pub samples: Vec<i64>,
}

/// When a wardrobe entry was last used (the novelty memory).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatWardrobeUsageState {
    #[serde(default)]
    pub wardrobe: String,
    #[serde(default)]
    pub last_used_tick: u64,
}

/// Serde mirror of The Telling's `BeatLedger` — the narrative memory (what fired, what the signals
/// read last turn, which dressings are stale). Every map crosses as a sorted `Vec` so the record is
/// stable.
///
/// **Rollback does not go through this type.** `SimState` clones `BeatLedger` whole, so the
/// narrative memory is rewound by the checkpoint and a rollback past a beat lets that beat fire
/// again — the behaviour this record used to be responsible for, now carried by the clone. The
/// `BeatLedger::{to_state, from_state}` pair survives as the ledger's **serde form**, reached only
/// by tests today; see `.claude/rules/core_sim/checkpoints.md`.
///
/// Per-turn scratch (the tier budget counters) is deliberately absent — it is genuinely not a
/// `BeatLedger` field, so a ledger built from this record starts neutral. Sim-side only; not on the
/// FlatBuffers client stream (beats reach the client as `CommandEvent`s). See
/// `docs/plan_the_telling.md` §3.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatLedgerState {
    #[serde(default)]
    pub fired: Vec<BeatFiredState>,
    #[serde(default)]
    pub edge_state: Vec<BeatSignalValueState>,
    #[serde(default)]
    pub history: Vec<BeatSignalHistoryState>,
    #[serde(default)]
    pub wardrobe_usage: Vec<BeatWardrobeUsageState>,
    #[serde(default)]
    pub flags: Vec<String>,
    /// The player's **declared stance offsets** (the fork tier's write-back). Only the offsets are
    /// stored — the effective stance is `normalize(signal) + offset`, recomputed each turn.
    #[serde(default)]
    pub stance: Vec<BeatSignalValueState>,
    /// Forks posted and not yet answered.
    #[serde(default)]
    pub pending_forks: Vec<BeatPendingForkState>,
    /// Beat id → the choice id the player took, so later beats can call back to what was decided.
    #[serde(default)]
    pub answers: Vec<BeatAnswerState>,
    /// Beat id → the tick a `once` beat's guard lifts (the defer branch's `rearm_after_turns`).
    #[serde(default)]
    pub rearm: Vec<BeatRearmState>,
    /// The memory threads — durable nouns later beats can call back to. Flat and kind-grouped by
    /// construction (the ledger iterates a `BTreeMap<kind, Vec<Thread>>`), so the record is stable.
    #[serde(default)]
    pub threads: Vec<BeatThreadState>,
    /// Faction → the narrator's **attained** medium. Persisted because it is monotone: a people
    /// that learned to write does not forget, so the live evaluation takes the max against this.
    #[serde(default)]
    pub mediums: Vec<BeatVoiceMediumState>,
}

/// One memory thread: a noun **snapshotted at first sight and never re-resolved**, so a callback
/// still lands after the herd went extinct or the site fell four hundred turns behind.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatThreadState {
    pub kind: String,
    /// Dedupe identity — the resolved noun's `name`.
    pub key: String,
    pub name: String,
    #[serde(default)]
    pub plural: String,
    #[serde(default)]
    pub adjective: String,
    #[serde(default)]
    pub first_seen_tick: u64,
    /// The eviction clock: least recently *referenced* is what gets dropped, not oldest first-seen.
    #[serde(default)]
    pub last_referenced_tick: u64,
}

/// A faction's attained narrator medium, sim-side (the client-facing twin is [`VoiceMediumState`]).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatVoiceMediumState {
    pub faction: u32,
    pub medium_id: String,
    #[serde(default)]
    pub medium_index: u32,
}

/// A faction's narrator **medium** on the client stream: oral saga → painted chronicle → written
/// record. Presentational — it changes how the telling *looks*; it does **not** select different
/// copy (see `core_sim/src/telling/medium.rs`).
///
/// `mediumId` is a string (the `species` / `policy` / `register` convention) so adding a medium
/// needs no schema change.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct VoiceMediumState {
    pub faction: u32,
    pub medium_id: String,
    #[serde(default)]
    pub medium_index: u32,
}

/// A faction's **policy settings** on the client stream — one row per faction, and a frame carries
/// the viewer's own row only. Today it holds **Open Borders** (`docs/plan_band_fission.md`
/// §Defection): whether another people's leavers, and defecting parties, may join this faction's
/// bands. Every faction starts open.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct FactionPolicyState {
    pub faction: u32,
    pub open_borders: bool,
    /// **The standing answer to a gift from this people's own people**
    /// (`docs/plan_early_diplomacy.md` §1): on (the default), such a shipment lands on arrival;
    /// off, it waits to be answered like any other dealing.
    pub accept_own_gifts: bool,
    /// **The viewer's overrides toward single peoples** (`set_open_borders … <other_faction>`), in
    /// the other people's id order. An override beats the default `open_borders` for that people; an
    /// open-borders treaty term beats the override.
    #[serde(default)]
    pub border_overrides: Vec<BorderOverrideState>,
    /// **Logistics (L1, #1075)**: whether `supply_answer_for_me` is on for this people.
    #[serde(default)]
    pub answer_for_me: bool,
}

/// One per-people Open Borders override.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BorderOverrideState {
    pub other_faction: u32,
    pub open: bool,
}

/// **A faction's name** on the client stream — what its people call themselves. World-visible:
/// every faction's row rides every frame. Event labels say `Faction N` and carry the id as
/// `from=`/`to=`; a client substitutes this name by joining on that id.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct FactionNameState {
    pub faction: u32,
    pub name: String,
}

/// One register's rendering of a player-visible narrative string.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatVoiceLineState {
    pub register: String,
    pub text: String,
}

/// One answer offered by a pending fork, rendered at post time in every register.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatForkChoiceState {
    pub choice_id: String,
    #[serde(default)]
    pub is_defer: bool,
    #[serde(default)]
    pub label: Vec<BeatVoiceLineState>,
    /// The line pushed to the feed once this choice is taken. Rendered at post time so the nouns
    /// stay pinned to the moment the fork fired.
    #[serde(default)]
    pub echo: Vec<BeatVoiceLineState>,
}

/// A fork awaiting an answer. Every register is rendered up front, because the register is a live
/// user toggle — storing a single string would freeze the fork in whichever voice was active when
/// it fired.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BeatPendingForkState {
    pub beat_id: String,
    #[serde(default)]
    pub wardrobe_id: String,
    #[serde(default)]
    pub faction: u32,
    #[serde(default)]
    pub posted_tick: u64,
    #[serde(default)]
    pub narration: Vec<BeatVoiceLineState>,
    #[serde(default)]
    pub choices: Vec<BeatForkChoiceState>,
    /// The sampled signals behind the question ("the voice never lies"), fixed-point like every
    /// other persisted number.
    #[serde(default)]
    pub gloss: Vec<BeatSignalValueState>,
    /// The recorded answer awaiting turn resolution; empty when unanswered.
    #[serde(default)]
    pub answered: String,
}

/// Per-faction pending narrative forks, on the client stream (the `SedentarizationState` /
/// `DiscoveredSitesState` per-faction shape). Distinct from the sim-side `BeatPendingForkState`:
/// this is what the client renders and answers with `answer_fork`.
///
/// **The turn gate is client-side.** The server never blocks turn resolution on a pending fork —
/// it auto-resolves one to its defer choice after `beat_config.budget.fork_expire_turns`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PendingForksState {
    pub faction: u32,
    #[serde(default)]
    pub forks: Vec<PendingForkState>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PendingForkState {
    pub beat_id: String,
    #[serde(default)]
    pub wardrobe_id: String,
    #[serde(default)]
    pub posted_tick: u64,
    /// Every configured register, rendered when the fork fired.
    #[serde(default)]
    pub narration: Vec<VoiceLineState>,
    #[serde(default)]
    pub choices: Vec<ForkChoiceState>,
    #[serde(default)]
    pub gloss: Vec<GlossEntryState>,
    /// The choice id recorded for this fork and applied when the turn resolves; empty when
    /// unanswered.
    #[serde(default)]
    pub answered_choice: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct VoiceLineState {
    pub register: String,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct ForkChoiceState {
    pub choice_id: String,
    #[serde(default)]
    pub label: Vec<VoiceLineState>,
    /// Computed server-side (the choice writes nothing) so the client never has to know what
    /// makes a choice a defer.
    #[serde(default)]
    pub is_defer: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct GlossEntryState {
    pub signal: String,
    pub value: f64,
}

/// A faction's **effective** stance per axis: normalized backing signal + declared offset, in
/// `[-1, 1]`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct StanceState {
    pub faction: u32,
    #[serde(default)]
    pub axes: Vec<StanceAxisState>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct StanceAxisState {
    pub axis: String,
    pub value: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatAnswerState {
    pub beat: String,
    pub choice: String,
    /// The tick the fork was answered on. Load-bearing: the `answered` predicate's
    /// `min_turns_since` reads it, so a callback can mean "some time after you said that".
    #[serde(default)]
    pub tick: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BeatRearmState {
    pub beat: String,
    pub tick: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct CommandEventState {
    pub tick: u64,
    pub kind: String,
    pub faction: u32,
    pub label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    /// The log's monotonic append sequence for this row. Deltas ship only the rows above the
    /// client's cursor, so this is both the ordering key and the "have I seen this?" test — see
    /// `core_sim::snapshot::diff_appended`.
    #[serde(default)]
    pub seq: u64,
    /// The one band this row is about (a `BandId`), or `0` when it is not about a single band —
    /// the allocator never issues `0`. See `core_sim::resources::CommandEventEntry::band`.
    pub band: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct CampaignStartingUnitState {
    pub kind: String,
    pub count: u32,
    #[serde(default)]
    pub tags: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct VictoryModeSnapshotState {
    pub id: String,
    pub kind: String,
    pub progress: f32,
    pub threshold: f32,
    pub achieved: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct VictoryResultState {
    pub mode: String,
    pub faction: u32,
    pub tick: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct VictorySnapshotState {
    #[serde(default)]
    pub modes: Vec<VictoryModeSnapshotState>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub winner: Option<VictoryResultState>,
}

/// **The turn-one outfitting window, as the picker draws it.**
///
/// A spawning band owns nothing, so the opening window is the one source of a campaign's starting
/// gear and material. What lives here is the **campaign-wide** half — the profile's pick list, its
/// two pre-fills, and what this faction could bench today.
///
/// **The per-band half is [`super::PopulationCohortState::loadout_window`]**: whether *this* band's
/// window is open, and what caps it. Every band gets one, and a splinter's carry is not the
/// spawned band's, so `open` and the window's cap live there rather than being duplicated here.
/// What stays here is what is the same for every band: the two weights an order is measured in.
///
/// **The kit roster is deliberately absent** — it already rides
/// `SubsistenceSection.equipmentConfigJson`, and a recipe's input costs already ride the per-band
/// `craftOffers` rows. A second copy of either would be a second wire contract for one fact.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct OpeningLoadoutState {
    #[serde(default)]
    pub pickable_materials: Vec<String>,
    #[serde(default)]
    pub material_defaults: Vec<OpeningMaterialDefaultState>,
    /// **The recipes this faction can put on a bench right now** — every recipe whose
    /// `requires_knowledge` crafts are all learned. Published as ids so the client never has to sniff
    /// a refusal string to work out which bench tools are still gated.
    #[serde(default)]
    pub craftable_recipe_ids: Vec<String>,
    /// **What one expanded item unit weighs** in an outfitting order — `expedition_config.json`
    /// `carry.item_carry_weight`. A kit weighs the items it expands to. Appended last.
    #[serde(default)]
    pub item_carry_weight: f32,
    /// **What one material unit weighs** in an outfitting order — `carry.material_carry_weight`. An
    /// order's load is `item_carry_weight × Σ items + this × Σ material units`, checked against
    /// [`super::BandLoadoutWindowState::carry_capacity`]. Appended last.
    #[serde(default)]
    pub material_carry_weight: f32,
}

/// One pre-filled kit allocation — a suggestion the window opens on, never a grant.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct OpeningKitDefaultState {
    pub kit_id: String,
    pub count: u32,
}

/// One pre-filled material allocation — a suggestion the window opens on, never a grant.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct OpeningMaterialDefaultState {
    pub material_id: String,
    pub units: u32,
}

/// **The lineage constants the breeding ceiling is measured in** (issue #691) — echoed off the live
/// `demographics_config.json` → `lineage` at capture so a client's split preview never restates
/// config. A world constant, diffed whole.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct LineageConstantsState {
    /// `lineage.people_per_line` (`K`) — how many people one founding line carries.
    pub people_per_line: u32,
    /// `lineage.free_breeding_at` — the head-count at which a people breeds freely.
    pub free_breeding_at: u32,
}
