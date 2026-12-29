//! The flat world payloads (`WorldSnapshot` / `WorldDelta`), their header, and the
//! JSON codecs plus the on-disk [`MapExport`]. Bincode appears only inside
//! [`hash_snapshot`] as bytes to hash — there is no bincode codec and no bincode
//! decode path. Since #393 that helper has exactly one caller
//! (`integration_tests/tests/determinism.rs`) and is **off every publication path**:
//! nothing hashes a snapshot per frame any more, and the header carries no hash.

use crate::state::army::{
    ArmyLearningState, AttackWalkState, MusterPointState, MusterWalkState, OccupationState,
    SightedArmyState, StationWalkState, UnitState,
};
use crate::state::battles::BattleState;
use crate::state::campaign::{
    CampaignLabel, CampaignProfileState, CommandEventState, FactionNameState, FactionPolicyState,
    LineageConstantsState, OpeningLoadoutState, PendingForksState, StanceState,
    VictorySnapshotState, VoiceMediumState,
};
use crate::state::connections::ConnectionState;
use crate::state::culture::{
    AxisBiasState, CultureLayerState, CultureTensionState, InfluentialIndividualState,
    SentimentTelemetryState,
};
use crate::state::dealings::DealingState;
use crate::state::economy::FactionInventoryState;
use crate::state::goodwill::{GoodwillCutsState, GoodwillState};
use crate::state::governance::{
    CorruptionLedger, CrisisOverlayState, CrisisTelemetryState, PowerNodeState, PowerTelemetryState,
};
use crate::state::knowledge::{
    ContactLessonState, DiscoveredSitesState, DiscoveryProgressEntry,
    GreatDiscoveryDefinitionState, GreatDiscoveryProgressState, GreatDiscoveryState,
    GreatDiscoveryTelemetryState, KnowledgeLedgerEntryState, KnowledgeMetricsState,
    KnowledgeTimelineEventState,
};
use crate::state::leaders::{LeaderState, LeaderStatisticDef};
use crate::state::map::{
    ClimateBandsState, ElevationOverlayState, FloatRasterState, ScalarRasterState,
    StartMarkerState, TemperatureSurvivabilityState, TerrainOverlayState, TerrainSample, TileState,
};
use crate::state::population::{
    GenerationState, PopulationCohortState, PopulationDemographicsState,
};
use crate::state::routes::{RouteState, TileImprovementState};
use crate::state::subsistence::{
    CharacteristicBandState, CraftKnowledgeState, DepositState, FoodModuleState, ForagePatchState,
    HerdTelemetryState, IntensificationKnowledgeState, KitOptionState, LadderBranchState,
    LadderKnowledgeState, LadderRungState, MaterialDefState, MobilityState, RecipeDefState,
    SedentarizationState, StockWarningState,
};
use crate::state::trade_history::TradeRecordState;
use crate::state::treaties::{StandingLinkState, TreatyState};
use crate::state::warn_off::WarnOffState;
use ahash::RandomState;
use serde::{Deserialize, Serialize};
use std::hash::{BuildHasher, Hasher};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SnapshotHeader {
    pub tick: u64,
    pub tile_count: u32,
    pub population_count: u32,
    pub power_count: u32,
    pub influencer_count: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub campaign_label: Option<CampaignLabel>,
    #[serde(default)]
    pub wrap_horizontal: bool,
    /// Build identifier of the server binary (see `snapshot.fbs`). Set by core_sim.
    #[serde(default)]
    pub server_build: String,
    /// Monotonic world-build counter (see `snapshot.fbs`). Incremented on every world (re)build,
    /// identical for every snapshot within one world; a client uses it to ignore a stale world the
    /// snapshot server replays to reconnecting subscribers. Set by core_sim.
    #[serde(default)]
    pub world_epoch: u32,
    /// Monotonic **publication** counter, reset with `world_epoch` (see `snapshot.fbs`). Counts
    /// frames, not ticks — `recapture_and_broadcast` publishes mid-tick on every world-mutating
    /// command, so several frames share a tick and tick-continuity cannot detect a gap. Set by
    /// core_sim.
    #[serde(default)]
    pub frame_seq: u64,
    /// Delta only: the [`Self::frame_seq`] this delta applies to. `0` on a full snapshot, which is
    /// always applicable. See `docs/plan_delta_streaming.md` §3.3 for the client's contract.
    #[serde(default)]
    pub base_frame_seq: u64,
}

impl SnapshotHeader {
    pub fn new(
        tick: u64,
        tile_count: usize,
        population_count: usize,
        power_count: usize,
        influencer_count: usize,
    ) -> Self {
        Self {
            tick,
            tile_count: tile_count as u32,
            population_count: population_count as u32,
            power_count: power_count as u32,
            influencer_count: influencer_count as u32,
            campaign_label: None,
            wrap_horizontal: false,
            server_build: String::new(),
            world_epoch: 0,
            frame_seq: 0,
            base_frame_seq: 0,
        }
    }

    /// Sets the server build identifier reported to clients.
    pub fn with_server_build(mut self, build: impl Into<String>) -> Self {
        self.server_build = build.into();
        self
    }

    /// Creates a header with wrap_horizontal set.
    pub fn with_wrap_horizontal(mut self, wrap: bool) -> Self {
        self.wrap_horizontal = wrap;
        self
    }
}

fn default_fog_off_allowed() -> bool {
    true
}

fn default_fog_enabled() -> bool {
    true
}

/// The **client view** of a world, and nothing else. Every field here exists because something
/// downstream renders or exports it; simulation state a turn reads lives on `core_sim::SimState`,
/// which is what a rollback restores. Adding a field that no client, export or delta consumes
/// costs a capture and a diff on every turn of every game to produce a value nobody reads —
/// see `.claude/rules/core_sim/checkpoints.md`.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct WorldSnapshot {
    pub header: SnapshotHeader,
    pub tiles: Vec<TileState>,
    pub populations: Vec<PopulationCohortState>,
    pub power: Vec<PowerNodeState>,
    pub power_metrics: PowerTelemetryState,
    pub great_discovery_definitions: Vec<GreatDiscoveryDefinitionState>,
    pub great_discoveries: Vec<GreatDiscoveryState>,
    pub great_discovery_progress: Vec<GreatDiscoveryProgressState>,
    pub great_discovery_telemetry: GreatDiscoveryTelemetryState,
    pub knowledge_ledger: Vec<KnowledgeLedgerEntryState>,
    pub knowledge_timeline: Vec<KnowledgeTimelineEventState>,
    pub knowledge_metrics: KnowledgeMetricsState,
    pub crisis_telemetry: CrisisTelemetryState,
    pub crisis_overlay: CrisisOverlayState,
    pub victory: VictorySnapshotState,
    #[serde(default)]
    pub capability_flags: u32,
    #[serde(default)]
    pub campaign_profiles: Vec<CampaignProfileState>,
    #[serde(default)]
    pub command_events: Vec<CommandEventState>,
    /// How many turns of `command_events` the sim keeps — the depth of the event dock's history.
    /// Anything older was evicted by the window, not lost on the wire.
    #[serde(default)]
    pub command_events_retention_turns: u32,
    /// The lineage constants (`CampaignSection.lineagePeoplePerLine` / `lineageFreeBreedingAt`).
    #[serde(default)]
    pub lineage_constants: LineageConstantsState,
    /// The Telling's fork tier, per faction: what is on the table right now.
    #[serde(default)]
    pub pending_forks: Vec<PendingForksState>,
    /// The Telling's effective stance per faction and axis.
    #[serde(default)]
    pub stance_axes: Vec<StanceState>,
    /// The Telling's narrator medium per faction (presentational — see `VoiceMediumState`).
    #[serde(default)]
    pub voice_medium: Vec<VoiceMediumState>,
    /// The turn-one outfitting window, as the picker draws it — see [`OpeningLoadoutState`].
    #[serde(default)]
    pub opening_loadout: OpeningLoadoutState,
    /// The viewer's own faction policies (Hospitality) — see [`FactionPolicyState`].
    #[serde(default)]
    pub faction_policies: Vec<FactionPolicyState>,
    /// Every faction's name — world-visible, see [`FactionNameState`].
    #[serde(default)]
    pub faction_names: Vec<FactionNameState>,
    #[serde(default)]
    pub herds: Vec<HerdTelemetryState>,
    #[serde(default)]
    pub food_modules: Vec<FoodModuleState>,
    #[serde(default)]
    pub faction_inventory: Vec<FactionInventoryState>,
    #[serde(default)]
    pub sedentarization: Vec<SedentarizationState>,
    #[serde(default)]
    pub discovered_sites: Vec<DiscoveredSitesState>,
    #[serde(default)]
    pub demographics: Vec<PopulationDemographicsState>,
    /// Per-tile depletable-forage cultivation/ecology display state (Intensification Phase 1a).
    #[serde(default)]
    pub forage_patches: Vec<ForagePatchState>,
    /// **The deposits under the viewer's eye** — one row per `(tile, material)` on a **discovered**
    /// tile whose ground holds that material, with the registry's live working merged in where one
    /// stands and an opening state derived where none does. So a row says *the land holds this*,
    /// never *somebody has worked it* — see [`DepositState`]. Diffed as a whole vector like
    /// [`Self::forage_patches`].
    #[serde(default)]
    pub deposits: Vec<DepositState>,
    /// Per-faction progress on every ladder knowledge, `0..1`. Sparse in FACTIONS (a faction that
    /// has learned nothing is absent) and never in knowledges.
    #[serde(default)]
    pub intensification_knowledge: Vec<IntensificationKnowledgeState>,
    /// **What there IS to learn** — the ladder's knowledge roster, derived from
    /// `intensification_ladder.json` and carrying no faction. A per-world constant, so it is
    /// published once and diffed whole like [`Self::kits`]. It is what lets a client build its
    /// knowledge columns without a hard-coded node list.
    #[serde(default)]
    pub ladder_knowledge: Vec<LadderKnowledgeState>,
    /// **The subject areas, in display order** — the headings the knowledge screen groups
    /// [`Self::ladder_knowledge`]'s domains under, off `intensification_ladder.json`'s `areas`. A
    /// per-world constant, so it is published once and diffed whole beside the roster.
    ///
    /// It rides rather than being inferred from the rows: areas are peers, so first-seen order off
    /// the roster would reshuffle the whole screen whenever a rung was added. An area with no
    /// domains is never drawn.
    #[serde(default)]
    pub ladder_areas: Vec<String>,
    /// **The kit roster** (`equipment.json`'s `kits`) — every kit a party may be sent out with, in
    /// file order, with the tiers each grants. A per-world constant, published once so the client's
    /// picker needs no second copy of the TOE table.
    #[serde(default)]
    pub kits: Vec<KitOptionState>,
    /// The kit each verb uses when the player names none. Both always name a roster entry.
    #[serde(default)]
    pub default_hunt_kit_id: String,
    #[serde(default)]
    pub default_forage_kit_id: String,
    /// The two band-wide roles' defaults. They had no kit axis until the roster gained wayfinding
    /// gear and clubs; both always name a roster entry now, like the two above.
    #[serde(default)]
    pub default_scout_kit_id: String,
    /// **The ranging party's default** — what `send_expedition` / `send_trade_expedition` launch
    /// with when the player names no kit. Its own default beside the four above because a
    /// provisioned party feeds itself by gathering *and* by hunting, and one kit arms both.
    #[serde(default)]
    pub default_expedition_kit_id: String,
    /// **The deposit crew's default** — what an `extract` row is sent out with when the player names
    /// no kit (`default_kits.extract`). A typed field so no gameplay readout has to read it out of
    /// `equipment_config_json`.
    #[serde(default)]
    pub default_extract_kit_id: String,
    /// **The whole effective TOE config, `serde_json`-serialized** — the designer surface's
    /// read-only catalogue, so the Workbench can print keys nobody wrote client code for. A
    /// per-world constant. Empty string = the sim failed to serialize it. **Only the Workbench may
    /// read it**; a gameplay readout that wants one of these numbers gets a typed field of its own.
    /// See `snapshot.fbs` → `SubsistenceSection.equipmentConfigJson`.
    #[serde(default)]
    pub equipment_config_json: String,
    /// **The materials catalogue** (`materials.json`) — a per-world constant, published so the panel
    /// can name a material's craft and axes without a second copy of the table.
    #[serde(default)]
    pub materials: Vec<MaterialDefState>,
    /// **The shared rating vocabulary, once** — not per material. See [`CharacteristicBandState`].
    #[serde(default)]
    pub characteristic_bands: Vec<CharacteristicBandState>,
    /// When a stock reads as running out; a per-world constant.
    #[serde(default)]
    pub stock_warning: StockWarningState,
    /// **The recipe book** (`recipes.json`) — a per-world constant. The band-relative half is each
    /// cohort's own `craft_offers`.
    #[serde(default)]
    pub recipes: Vec<RecipeDefState>,
    /// **Per faction, per craft.** Not a per-world constant — a craft is *learned* — so it is diffed
    /// as a whole vector each frame.
    #[serde(default)]
    pub craft_knowledge: Vec<CraftKnowledgeState>,
    /// **The ladder's rung catalog** - every rung of every branch of `intensification_ladder.json`,
    /// grouped by branch and in climb order within it, so a client can draw a ladder of rungs
    /// nothing has built yet. A per-world constant, diffed whole like [`Self::ladder_knowledge`].
    /// See [`LadderRungState`].
    #[serde(default)]
    pub ladder_rungs: Vec<LadderRungState>,
    /// **The ladder's branches** - the grouping [`Self::ladder_rungs`] is drawn under, in the same
    /// order. A per-world constant, diffed whole beside it. See [`LadderBranchState`].
    #[serde(default)]
    pub ladder_branches: Vec<LadderBranchState>,
    /// **Per faction: the mobility score** (#800), the roaming counterpart of `sedentarization` and
    /// viewer-scoped the same way. Diffed whole each frame.
    #[serde(default)]
    pub mobility: Vec<MobilityState>,
    pub moisture_raster: FloatRasterState,
    pub elevation_overlay: ElevationOverlayState,
    /// Climate-band cut points (`docs/plan_climate_authority.md` §8.3), a per-map constant.
    #[serde(default)]
    pub climate_bands: ClimateBandsState,
    /// The cold/heat mortality model's constants (issue #614), a per-run constant published on the
    /// same cadence as [`Self::climate_bands`] — and a *different* set of thresholds from it.
    #[serde(default)]
    pub temperature_survivability: TemperatureSurvivabilityState,
    pub start_marker: Option<StartMarkerState>,
    pub terrain: TerrainOverlayState,
    pub sentiment_raster: ScalarRasterState,
    pub corruption_raster: ScalarRasterState,
    pub culture_raster: ScalarRasterState,
    pub military_raster: ScalarRasterState,
    #[serde(default)]
    pub visibility_raster: ScalarRasterState,
    /// The server-owned fog-of-war master switch (`SimulationConfig::fog_enabled`), published so the
    /// client renders the sim's decision rather than a local flag. Serde defaults it TRUE to match
    /// the FlatBuffers field default; note the struct's *derived* `Default` still yields `false`, so
    /// every constructor sets it explicitly (`capture.rs`, the `sim_runtime` placeholder snapshot,
    /// the xtask fixture).
    #[serde(default = "default_fog_enabled")]
    pub fog_enabled: bool,
    /// Whether the server would accept `set_fog off` right now (false while more than one seat is
    /// occupied). Same default and constructor caveat as `fog_enabled`.
    #[serde(default = "default_fog_off_allowed")]
    pub fog_off_allowed: bool,
    pub axis_bias: AxisBiasState,
    pub sentiment: SentimentTelemetryState,
    pub generations: Vec<GenerationState>,
    pub corruption: CorruptionLedger,
    pub influencers: Vec<InfluentialIndividualState>,
    pub culture_layers: Vec<CultureLayerState>,
    pub culture_tensions: Vec<CultureTensionState>,
    pub discovery_progress: Vec<DiscoveryProgressEntry>,
    /// **The viewer's own directed ties** (`docs/plan_contact_and_logistics.md` §Q2) — a raw
    /// primitive carrying no rider's opinion, filtered to edges whose *observer* band belongs to
    /// the viewer faction. Ordered by `(observer, subject)`, the ledger's own key order.
    #[serde(default)]
    pub connections: Vec<ConnectionState>,
    /// **The roads in the ground the viewer can see** (`docs/plan_standing_upkeep.md` §4.13b) — one
    /// row per road **TILE**, fog-filtered to the tiles the viewer faction has explored. Ordered by
    /// `(y, x)`, the registry's own row-major key order.
    #[serde(default)]
    pub routes: Vec<RouteState>,
    /// **The improvements standing on tile-kind branches the viewer can see** - one row per
    /// `(tile, branch)`, fog-filtered to explored tiles like [`Self::routes`], ordered by the
    /// registry's own `(y, x, branch)` key. See [`TileImprovementState`].
    #[serde(default)]
    pub tile_improvements: Vec<TileImprovementState>,
    /// **What the viewer's people is learning by contact this turn** — one row per discovery, the
    /// strongest source (`docs/plan_contact_and_logistics.md` §Settled by #531). Ordered by
    /// discovery id. Rides `KnowledgeSection.contactLessons`.
    #[serde(default)]
    pub contact_lessons: Vec<ContactLessonState>,
    /// **The pending dealings the viewer is party to** (`docs/plan_early_diplomacy.md` §1) — the
    /// ones addressed to the viewer's people and the ones the viewer's people sent, ordered by id.
    /// Another pair's dealings are theirs to know. Rides `DealingsSection`.
    #[serde(default)]
    pub dealings: Vec<DealingState>,
    /// **The treaties the viewer's people is party to** (`docs/plan_early_diplomacy.md` §3), in the
    /// other people's id order. Another pair's treaties are theirs to know. Rides `TreatySection`.
    #[serde(default)]
    pub treaties: Vec<TreatyState>,
    /// **The standing links between the viewer's bands and other peoples' bands** — every pair a
    /// kept road joins end to end, what `propose_treaty` needs. Rides `TreatySection`.
    #[serde(default)]
    pub standing_links: Vec<StandingLinkState>,
    /// **The other peoples the viewer could make a treaty with now as far as tribes go**: every people
    /// with a tribe that has a resident band one of the viewer's bands holds a live tie with, ascending.
    /// Rides `TreatySection`.
    #[serde(default)]
    pub treaty_peoples: Vec<u32>,
    /// **The viewer's people's trade history**, oldest first (`docs/plan_early_diplomacy.md` §1).
    /// Another people's trades are theirs to know. Rides `TradeHistorySection`.
    #[serde(default)]
    pub trade_history: Vec<TradeRecordState>,
    /// **The battles at the viewer's camps** (`docs/plan_battles.md`): the unsettled ones and any that
    /// ended this turn. Another people's camps are theirs to know. Rides `BattlesSection`.
    #[serde(default)]
    pub battles: Vec<BattleState>,
    /// **The viewer's own army's order of battle** (`docs/plan_battles.md`, "rival bands"): every
    /// unit of the viewer's faction, in id order. Another people's army is theirs to know. Rides
    /// `ArmySection`.
    #[serde(default)]
    pub army: Vec<UnitState>,
    /// **The viewer's people's leaders**, id order. Rides `LeaderSection`.
    #[serde(default)]
    pub leaders: Vec<LeaderState>,
    /// The configured leader statistics, by id. Rides `LeaderSection`.
    #[serde(default)]
    pub leader_statistics: Vec<LeaderStatisticDef>,
    /// **The armies of other peoples the viewer's people has sighted** (`docs/plan_battles.md`,
    /// "Armies that meet on the way"), in unit-id order. Viewer-scoped. Rides `ArmySection`.
    #[serde(default)]
    pub sighted_armies: Vec<SightedArmyState>,
    /// **The viewer's bands held by an enemy unit awaiting its victory order**. Viewer-scoped. Rides
    /// `ArmySection`.
    #[serde(default)]
    pub occupations: Vec<OccupationState>,
    /// **What the viewer's people has learned of unit sizes.** Rides `ArmySection`.
    #[serde(default)]
    pub army_learning: ArmyLearningState,
    /// **The walks between a guard's member bands.** Viewer-scoped. Rides `ArmySection`.
    #[serde(default)]
    pub station_walks: Vec<StationWalkState>,
    /// **The turns each of the viewer's units takes to reach each army in sight now** (an estimate:
    /// the army moves). Viewer-scoped. Rides `ArmySection`.
    #[serde(default)]
    pub attack_walks: Vec<AttackWalkState>,
    pub muster_points: Vec<MusterPointState>,
    pub muster_walks: Vec<MusterWalkState>,
    /// **What other peoples are known to think of the viewer's**, as last reported
    /// (`docs/plan_early_diplomacy.md` §2). Ordered by the other people's id. Rides
    /// `GoodwillSection`.
    #[serde(default)]
    pub goodwill: Vec<GoodwillState>,
    /// **What the viewer's own people think of each other people right now** — the live opinion, one
    /// row per other people the viewer holds an entry about (`other_faction` is the one thought
    /// about). The viewer's own opinion is its own to know, so unlike `goodwill` this is never
    /// carried news: `reported_turn` is the current turn. An AI weighs a proposal on it; a client
    /// shows "what we think of them". Rides `GoodwillSection`.
    #[serde(default)]
    pub own_goodwill: Vec<GoodwillState>,
    /// The word cuts the client draws `goodwill` with — published, never restated client-side.
    #[serde(default)]
    pub goodwill_cuts: GoodwillCutsState,
    /// The warn-off state the viewer's people is party to, and the foreign workings in its sight.
    /// Rides `WarnOffSection`.
    #[serde(default)]
    pub warn_off: WarnOffState,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct WorldDelta {
    pub header: SnapshotHeader,
    pub tiles: Vec<TileState>,
    pub removed_tiles: Vec<u64>,
    pub populations: Vec<PopulationCohortState>,
    pub removed_populations: Vec<u64>,
    pub power: Vec<PowerNodeState>,
    pub removed_power: Vec<u64>,
    pub power_metrics: Option<PowerTelemetryState>,
    pub great_discovery_definitions: Option<Vec<GreatDiscoveryDefinitionState>>,
    pub great_discoveries: Vec<GreatDiscoveryState>,
    pub great_discovery_progress: Vec<GreatDiscoveryProgressState>,
    pub great_discovery_telemetry: Option<GreatDiscoveryTelemetryState>,
    pub knowledge_ledger: Vec<KnowledgeLedgerEntryState>,
    pub removed_knowledge_ledger: Vec<u64>,
    pub knowledge_metrics: Option<KnowledgeMetricsState>,
    pub victory: Option<VictorySnapshotState>,
    pub capability_flags: Option<u32>,
    /// **Append-only**: the rows appended since the client's cursor, not the whole retained ring.
    /// `None` means nothing new fired this frame. See `core_sim::snapshot::diff_appended` for why
    /// a dropped delta is still safe (`WorldCache::accepts` → `resync_needed` → full snapshot).
    pub command_events: Option<Vec<CommandEventState>>,
    /// `None` means unchanged — an ordinary whole-section diff, unlike the events themselves.
    pub command_events_retention_turns: Option<u32>,
    /// `None` means unchanged.
    ///
    /// Boxed so the delta stays within clippy's `large_enum_variant` margin of the snapshot in
    /// [`crate::codec::FramePayload`].
    pub lineage_constants: Option<Box<LineageConstantsState>>,
    /// The campaign profile roster. `None` means unchanged.
    ///
    /// This was absent from `WorldDelta` entirely until delta streaming — harmless while the
    /// client only ever saw the field on a full snapshot, and a silent hole the moment deltas
    /// became the steady-state carrier (`docs/plan_delta_streaming.md` §2.4). The FlatBuffers
    /// slot always existed on the shared `CampaignSection`; only this side and the codec were
    /// missing.
    pub campaign_profiles: Option<Vec<CampaignProfileState>>,
    pub pending_forks: Option<Vec<PendingForksState>>,
    pub stance_axes: Option<Vec<StanceState>>,
    pub voice_medium: Option<Vec<VoiceMediumState>>,
    /// The opening outfitting window. `None` means unchanged — an ordinary whole-section diff, so a
    /// steady-state delta re-sends it only when the window's budgets or its `open` flag move.
    pub opening_loadout: Option<OpeningLoadoutState>,
    /// The viewer's own faction policies. `None` means unchanged — a whole-section diff.
    pub faction_policies: Option<Vec<FactionPolicyState>>,
    /// Every faction's name. `None` means unchanged — a whole-section diff.
    pub faction_names: Option<Vec<FactionNameState>>,
    /// The knowledge timeline, sent as a whole section. `None` means unchanged.
    ///
    /// Not a diff list: it carries no `removed_*` counterpart and the capture path replaces it
    /// wholesale, so `Some(vec![])` has to be able to say "the timeline is now empty" — see
    /// [`WorldDelta::culture_tensions`] for the bug a bare `Vec` caused on the sibling field.
    pub knowledge_timeline: Option<Vec<KnowledgeTimelineEventState>>,
    pub crisis_telemetry: Option<CrisisTelemetryState>,
    pub crisis_overlay: Option<CrisisOverlayState>,
    pub herds: Option<Vec<HerdTelemetryState>>,
    pub food_modules: Option<Vec<FoodModuleState>>,
    pub faction_inventory: Option<Vec<FactionInventoryState>>,
    pub sedentarization: Option<Vec<SedentarizationState>>,
    pub discovered_sites: Option<Vec<DiscoveredSitesState>>,
    pub demographics: Option<Vec<PopulationDemographicsState>>,
    pub forage_patches: Option<Vec<ForagePatchState>>,
    /// The live workings; diffed as a whole vector like [`Self::forage_patches`]. `None` means
    /// unchanged.
    #[serde(default)]
    pub deposits: Option<Vec<DepositState>>,
    pub intensification_knowledge: Option<Vec<IntensificationKnowledgeState>>,
    /// The ladder knowledge roster; a per-world constant, so a delta re-sends it only when the world
    /// is rebuilt. `None` means unchanged.
    #[serde(default)]
    pub ladder_knowledge: Option<Vec<LadderKnowledgeState>>,
    /// The subject areas' display order; a per-world constant, so a delta re-sends it only when the
    /// world is rebuilt. `None` means unchanged.
    #[serde(default)]
    pub ladder_areas: Option<Vec<String>>,
    /// The kit roster; a per-world constant, so a delta re-sends it only when the world is rebuilt.
    /// `None` means unchanged.
    #[serde(default)]
    pub kits: Option<Vec<KitOptionState>>,
    #[serde(default)]
    pub default_hunt_kit_id: Option<String>,
    #[serde(default)]
    pub default_forage_kit_id: Option<String>,
    #[serde(default)]
    pub default_scout_kit_id: Option<String>,
    #[serde(default)]
    pub default_expedition_kit_id: Option<String>,
    #[serde(default)]
    pub default_extract_kit_id: Option<String>,
    /// The serialized TOE config; a per-world constant, so a delta re-sends it only when the world
    /// is rebuilt. `None` means unchanged.
    #[serde(default)]
    pub equipment_config_json: Option<String>,
    /// The crafting catalogues; per-world constants, so a delta re-sends them only on a world
    /// rebuild. `None` means unchanged.
    #[serde(default)]
    pub materials: Option<Vec<MaterialDefState>>,
    #[serde(default)]
    pub characteristic_bands: Option<Vec<CharacteristicBandState>>,
    #[serde(default)]
    pub stock_warning: Option<StockWarningState>,
    #[serde(default)]
    pub recipes: Option<Vec<RecipeDefState>>,
    /// Per-faction craft progress — diffed whole like the ladder's own knowledge rows, not held as a
    /// world constant. `None` means unchanged.
    #[serde(default)]
    pub craft_knowledge: Option<Vec<CraftKnowledgeState>>,
    /// The ladder's rung catalog; a per-world constant, so a delta re-sends it only when the
    /// world is rebuilt. `None` means unchanged.
    #[serde(default)]
    pub ladder_rungs: Option<Vec<LadderRungState>>,
    /// The ladder's branches; a per-world constant, so a delta re-sends it only when the world is
    /// rebuilt. `None` means unchanged.
    #[serde(default)]
    pub ladder_branches: Option<Vec<LadderBranchState>>,
    /// The mobility score (#800), diffed whole. `None` means unchanged.
    #[serde(default)]
    pub mobility: Option<Vec<MobilityState>>,
    pub moisture_raster: Option<FloatRasterState>,
    pub elevation_overlay: Option<ElevationOverlayState>,
    /// Climate-band cut points; a per-map constant, so a delta re-sends it only when the map is
    /// (re)generated. `None` means unchanged.
    #[serde(default)]
    pub climate_bands: Option<ClimateBandsState>,
    /// The cold/heat mortality model's constants; a per-run constant, so a delta re-sends it only
    /// when the tuning changes. `None` means unchanged.
    #[serde(default)]
    pub temperature_survivability: Option<TemperatureSurvivabilityState>,
    pub start_marker: Option<StartMarkerState>,
    pub axis_bias: Option<AxisBiasState>,
    pub sentiment: Option<SentimentTelemetryState>,
    pub sentiment_raster: Option<ScalarRasterState>,
    pub corruption_raster: Option<ScalarRasterState>,
    pub culture_raster: Option<ScalarRasterState>,
    pub military_raster: Option<ScalarRasterState>,
    pub visibility_raster: Option<ScalarRasterState>,
    /// Carried on EVERY delta, not diffed: the FlatBuffers field defaults to `true` when absent, so
    /// an omitted value would silently re-enable fog on the client one delta after it was turned off.
    #[serde(default = "default_fog_enabled")]
    pub fog_enabled: bool,
    /// Carried on EVERY delta like `fog_enabled`; see `WorldSnapshot::fog_off_allowed`.
    #[serde(default = "default_fog_off_allowed")]
    pub fog_off_allowed: bool,
    pub generations: Vec<GenerationState>,
    pub removed_generations: Vec<u16>,
    pub corruption: Option<CorruptionLedger>,
    pub influencers: Vec<InfluentialIndividualState>,
    pub removed_influencers: Vec<u32>,
    pub terrain: Option<TerrainOverlayState>,
    pub culture_layers: Vec<CultureLayerState>,
    pub removed_culture_layers: Vec<u32>,
    /// The culture-tension roster, sent as a whole section. `None` means unchanged.
    ///
    /// This is `Option` rather than a bare `Vec` because tensions have no `removed_culture_tensions`
    /// counterpart, so the list is only ever replaced wholesale. While it was a bare `Vec`, "nothing
    /// changed" and "the last tension just resolved" were the same bytes on the wire and the client
    /// had to guess — reading it as a replacement blanked the tension list on every delta, reading it
    /// as unchanged left a genuinely-emptied list stale until the next full snapshot. The codec now
    /// writes the FlatBuffers vector only for `Some`, so absence carries the distinction.
    pub culture_tensions: Option<Vec<CultureTensionState>>,
    pub discovery_progress: Vec<DiscoveryProgressEntry>,
    /// `None` = unchanged this frame. A whole-vector diff like the other `Whole` sections; a
    /// section with no delta twin is permanently stale on a delta-fed client.
    pub connections: Option<Vec<ConnectionState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    pub routes: Option<Vec<RouteState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub tile_improvements: Option<Vec<TileImprovementState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub contact_lessons: Option<Vec<ContactLessonState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub dealings: Option<Vec<DealingState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub treaties: Option<Vec<TreatyState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub standing_links: Option<Vec<StandingLinkState>>,
    /// `None` = unchanged this frame; restated whole with the treaty section when it moves.
    #[serde(default)]
    pub treaty_peoples: Option<Vec<u32>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub trade_history: Option<Vec<TradeRecordState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub battles: Option<Vec<BattleState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub army: Option<Vec<UnitState>>,
    #[serde(default)]
    pub leaders: Option<Vec<LeaderState>>,
    #[serde(default)]
    pub leader_statistics: Option<Vec<LeaderStatisticDef>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub sighted_armies: Option<Vec<SightedArmyState>>,
    /// `None` = unchanged this frame.
    #[serde(default)]
    pub occupations: Option<Vec<OccupationState>>,
    /// `None` = unchanged this frame.
    #[serde(default)]
    pub army_learning: Option<ArmyLearningState>,
    /// `None` = unchanged this frame.
    #[serde(default)]
    pub station_walks: Option<Vec<StationWalkState>>,
    /// `None` = unchanged this frame.
    #[serde(default)]
    pub attack_walks: Option<Vec<AttackWalkState>>,
    pub muster_points: Option<Vec<MusterPointState>>,
    pub muster_walks: Option<Vec<MusterWalkState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub goodwill: Option<Vec<GoodwillState>>,
    /// `None` = unchanged this frame, on `connections`' own rules.
    #[serde(default)]
    pub own_goodwill: Option<Vec<GoodwillState>>,
    /// `None` = unchanged this frame.
    #[serde(default)]
    pub goodwill_cuts: Option<GoodwillCutsState>,
    /// `None` = unchanged this frame; `Some` restates every warn-off list.
    #[serde(default)]
    pub warn_off: Option<WarnOffState>,
}

pub fn hash_snapshot(snapshot: &WorldSnapshot) -> u64 {
    let encoded = bincode::serialize(snapshot).expect("snapshot serialization for hashing");
    let mut hasher = RandomState::with_seeds(0, 0, 0, 0).build_hasher();
    hasher.write(&encoded);
    hasher.finish()
}

pub fn encode_snapshot_json(snapshot: &WorldSnapshot) -> serde_json::Result<String> {
    serde_json::to_string(snapshot)
}

pub fn decode_snapshot_json(data: &str) -> serde_json::Result<WorldSnapshot> {
    serde_json::from_str(data)
}

pub fn encode_delta_json(delta: &WorldDelta) -> serde_json::Result<String> {
    serde_json::to_string(delta)
}

pub fn decode_delta_json(data: &str) -> serde_json::Result<WorldDelta> {
    serde_json::from_str(data)
}

/// A self-describing on-disk export of a running game's map: the full
/// [`WorldSnapshot`] plus the resolved worldgen seed and preset needed to
/// reproduce it. Written by the `export_map` command and consumed as a test
/// fixture (see [`decode_map_export_json`]). Wrapping the snapshot rather than
/// adding a seed to [`SnapshotHeader`] keeps the wire schema untouched while
/// giving offline consumers everything in one file.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MapExport {
    /// Resolved worldgen seed the running game was generated from.
    pub seed: u64,
    /// Preset id the map was generated with (empty when none was active).
    pub preset: String,
    /// Terrain grid width in tiles; mirrors `snapshot.terrain.width` so the
    /// row-major `(x, y)` indexing of the samples is self-documenting.
    pub width: u32,
    /// Terrain grid height in tiles; mirrors `snapshot.terrain.height`.
    pub height: u32,
    /// Full world snapshot captured at export time.
    pub snapshot: WorldSnapshot,
}

impl MapExport {
    /// Build an export from a captured snapshot, deriving the grid dimensions
    /// from the terrain overlay so callers cannot desync `width`/`height` from
    /// the sample buffer.
    pub fn from_snapshot(seed: u64, preset: impl Into<String>, snapshot: WorldSnapshot) -> Self {
        let width = snapshot.terrain.width;
        let height = snapshot.terrain.height;
        Self {
            seed,
            preset: preset.into(),
            width,
            height,
            snapshot,
        }
    }

    /// Return the terrain sample at row-major `(x, y)`, or `None` when the
    /// coordinate is outside the grid. This is the canonical way for offline
    /// consumers (tests, inspection) to reference a hex by coordinate.
    pub fn tile_at(&self, x: u32, y: u32) -> Option<&TerrainSample> {
        // Use the terrain overlay's own dimensions as canonical rather than the
        // top-level `width`/`height` mirrors: a hand-edited or corrupted export
        // could desync the mirrors from the sample buffer, and indexing off a
        // stale mirror would silently return the wrong (but in-bounds) tile.
        let width = self.snapshot.terrain.width;
        let height = self.snapshot.terrain.height;
        if x >= width || y >= height {
            return None;
        }
        let idx = (y as usize) * (width as usize) + (x as usize);
        self.snapshot.terrain.samples.get(idx)
    }
}

/// Encode a [`MapExport`] as pretty-printed JSON (human-readable for offline
/// inspection).
pub fn encode_map_export_json(export: &MapExport) -> serde_json::Result<String> {
    serde_json::to_string_pretty(export)
}

/// Decode a [`MapExport`] previously written by [`encode_map_export_json`].
pub fn decode_map_export_json(data: &str) -> serde_json::Result<MapExport> {
    serde_json::from_str(data)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `hash_snapshot` is the only content hash left, and its **only caller is
    /// `integration_tests/tests/determinism.rs`** — the per-frame `WorldSnapshot::finalize` stamp was
    /// retired in #393 because nothing read the stamp, and the header no longer carries one. So pin
    /// the property that caller depends on: it is deterministic across calls, and it depends on the
    /// content.
    #[test]
    fn hash_snapshot_is_deterministic_and_depends_on_content() {
        let mut snapshot = WorldSnapshot {
            fog_enabled: true,
            ..Default::default()
        };
        snapshot.header.tick = 7;
        snapshot.header.population_count = 3;

        let expected = hash_snapshot(&snapshot);
        assert_ne!(expected, 0, "a real hash of real content");
        assert_eq!(hash_snapshot(&snapshot), expected, "deterministic");

        snapshot.header.tick = 8;
        assert_ne!(
            hash_snapshot(&snapshot),
            expected,
            "it must actually depend on the content, or the equality above proves nothing"
        );
    }
}
