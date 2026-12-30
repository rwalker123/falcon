use super::*;

use std::collections::BTreeMap;
use std::sync::OnceLock;

#[derive(SystemParam)]
pub(crate) struct GreatDiscoverySnapshotParam<'w, 's> {
    ledger: Res<'w, GreatDiscoveryLedger>,
    readiness: Res<'w, GreatDiscoveryReadiness>,
    registry: Res<'w, GreatDiscoveryRegistry>,
    // **`GreatDiscoveryTelemetry` is deliberately NOT here.** Its two counters are world-level
    // server metrics (`SimulationMetrics.great_discovery_candidates` / `_active`); the frame's
    // counters are derived per viewer from the ledger and the readiness map instead, so the numbers
    // agree with the lists they sit above. See `snapshot_telemetry`.
    #[system_param(ignore)]
    _marker: std::marker::PhantomData<&'s ()>,
}

#[derive(SystemParam)]
pub struct SnapshotContext<'w, 's> {
    /// Every walk estimate on the wire is a path over the viewer's ground.
    pub travel: crate::travel::Travel<'w, 's>,
    pub movement: Res<'w, crate::movement_config::MovementConfigHandle>,
    pub config: Res<'w, SimulationConfig>,
    pub tick: Res<'w, SimulationTick>,
    /// The monotonic world-build counter, stamped onto the snapshot header so a client can tell a
    /// freshly-generated world from a stale one the snapshot server replays. Always present (the
    /// idle boot app inserts a default `0`; the server overwrites it per world (re)build).
    pub world_epoch: Res<'w, WorldEpoch>,
    pub overlays: Res<'w, SnapshotOverlaysConfigHandle>,
    pub metrics: Res<'w, SimulationMetrics>,
    pub crisis_overlay: Res<'w, CrisisOverlayCache>,
    pub start_location: Res<'w, StartLocation>,
    pub herds: Res<'w, HerdTelemetry>,
    /// Authoritative herd sim state — read to fill in what the lossy display `herds` telemetry
    /// lacks (carrying capacity, the yield forecast). The registry itself is not published; the
    /// checkpoint carries it (`SimState::herds`).
    pub herd_registry: Res<'w, HerdRegistry>,
    /// Authoritative depletable-forage sim state — read for the per-tile `forage_patches` readout
    /// and the "is there a patch here?" tile flag. Not published; the checkpoint carries it.
    pub forage_registry: Res<'w, ForageRegistry>,
    /// Authoritative graze/pasture sim state — read for the per-tile `TileState.graze_*` readout
    /// (graze is on nearly every land tile, so a per-patch list would be the wrong shape — see
    /// `graze.rs`). Not published as a registry; the checkpoint carries it.
    pub graze_registry: Res<'w, GrazeRegistry>,
    /// Belief on every place — read for the per-tile `TileState.belief` readout (graze's per-tile
    /// shape, for graze's reason). Not published as a registry; the checkpoint carries it.
    pub belief: Res<'w, crate::belief::BeliefRegistry>,
    /// The Telling's narrative memory — read for the client-facing fork tier, stance and voice
    /// readouts. The ledger itself is not published; the checkpoint carries it.
    pub beat_ledger: Res<'w, BeatLedger>,
    pub elevation: Res<'w, ElevationField>,
    pub moisture: Option<Res<'w, MoistureRaster>>,
    #[allow(dead_code)]
    pub map_presets: Res<'w, MapPresetsHandle>,
    pub campaign_label: Option<Res<'w, CampaignLabel>>,
    pub start_profiles: Res<'w, StartProfilesHandle>,
    /// The profile this campaign is actually running — where the opening loadout's pick list and
    /// pre-fill live. `Option` on `campaign_label`'s rule: a hand-rolled test `World` need not have
    /// chosen a campaign.
    pub active_profile: Option<Res<'w, crate::start_profile::ActiveStartProfile>>,
    /// The opening outfitting window's live state. `Option` for the same reason.
    pub starting_loadout: Option<Res<'w, crate::starting_loadout::StartingLoadout>>,
    /// The kit each open outfitting window's work wants. `Option` for the same reason.
    pub work_kit_wants: Option<Res<'w, crate::staffing::WorkKitWants>>,
    /// The units of each item every band's work would use - the stores rows' kit need.
    pub work_kit_hands: Option<Res<'w, crate::staffing::WorkKitHands>>,
    /// Each people's Hospitality setting — published as the viewer's own row only. `Option` for the
    /// same reason as the two above.
    pub hospitality: Option<Res<'w, crate::resources::FactionHospitality>>,
    /// The treaties in force — published filtered to the ones the viewer's people is party to, and
    /// read by every walk the capture draws (a road reads full for a treaty partner). `Option` for
    /// the reason the policies above are.
    pub treaties: Option<Res<'w, crate::treaties::Treaties>>,
    /// The pending dealings — published filtered to the viewer's people (addressed to them or sent
    /// by them). `Option` for the reason the policies above are.
    pub pending_dealings: Option<Res<'w, crate::dealings::PendingDealings>>,
    /// The warn-off books (`docs/plan_warn_off.md`) - published as the pairs the viewer's people is
    /// party to. `Option` for the reason the policies above are.
    pub hostilities: Option<Res<'w, crate::hostility::Hostilities>>,
    pub refused_demands: Option<Res<'w, crate::warn_off::RefusedDemands>>,
    pub leave_promises: Option<Res<'w, crate::warn_off::LeavePromises>>,
    pub stay_contracts: Option<Res<'w, crate::warn_off::StayContracts>>,
    /// Every people's past trades — published as the viewer's own people's records only.
    pub trade_history: Option<Res<'w, crate::trade_history::TradeHistory>>,
    /// Every battle in the world - published as the battles at the viewer's own camps.
    pub battles: Option<Res<'w, crate::battle::Battles>>,
    /// The order of battle - published as the viewer's own army's units, and read for each own
    /// band's Warrior card (its Home unit's orders).
    pub order_of_battle: Option<Res<'w, crate::army::OrderOfBattle>>,
    /// The enemy armies each people has in sight - published as the viewer's own list.
    pub sighted_armies: Option<Res<'w, crate::army::sighting::SightedArmies>>,
    /// The wild packs each people has in sight - read for each own band's pack-watch pair.
    pub sighted_packs: Option<Res<'w, crate::army::pack_sighting::SightedPacks>>,
    /// The naming ladders and the Home unit's name.
    pub army_config: Option<Res<'w, crate::army_config::ArmyConfigHandle>>,
    /// What other peoples are known to think of each viewer — published as the viewer's own rows.
    pub known_goodwill: Option<Res<'w, crate::goodwill::KnownGoodwill>>,
    /// Every people's live opinion of every other — published as the viewer's OWN rows only (what
    /// its own people think), never another people's.
    pub goodwill: Option<Res<'w, crate::goodwill::Goodwill>>,
    /// Every people's live word of every other — the word half of the viewer's OWN rows.
    pub peoples_word: Option<Res<'w, crate::word::PeoplesWord>>,
    /// The diplomacy levers — the word cuts the goodwill rows are drawn with. `Option` on the same
    /// rule: a hand-rolled world reads the builtin.
    pub diplomacy_config: Option<Res<'w, crate::diplomacy_config::DiplomacyConfigHandle>>,
    /// Every faction's name — published world-visible. `Option` for the reason the two above are.
    pub faction_names: Option<Res<'w, crate::faction_names::FactionNames>>,
    pub victory: Res<'w, VictoryState>,
    pub faction_inventory: Res<'w, FactionInventory>,
    pub sedentarization: Res<'w, SedentarizationScore>,
    /// What each people keeps on its books (#712). `Option` on `faction_names' rule.
    pub books: Option<Res<'w, crate::writing::FactionBooks>>,
    pub goods_weather: Option<Res<'w, crate::weathering::GoodsWeather>>,
    /// What practice credited each people last turn - the pace on the knowledge rows and the craft
    /// rows. `Option` on `faction_names' rule: a hand-rolled world reads as nobody practicing.
    pub knowledge_practice: Option<Res<'w, crate::knowledge_practice::KnowledgePracticeThisTurn>>,
    pub mobility: Res<'w, crate::mobility::MobilityScore>,
    pub discovered_sites: Res<'w, DiscoveredSites>,
    pub sites_config: Res<'w, SitesConfigHandle>,
    pub food_sites: Res<'w, FoodSiteRegistry>,
    pub command_events: Res<'w, CommandEventLog>,
    pub capability_flags: Res<'w, CapabilityFlags>,
    pub visibility_ledger: Res<'w, crate::visibility::VisibilityLedger>,
    /// The directed ties contact left behind. Published filtered to the viewer's own edges; the
    /// checkpoint carries the ledger itself.
    pub connections: Res<'w, crate::connections::ConnectionLedger>,
    /// The knowledge-tag table — each teachable discovery's id and `observability`, read for the
    /// knowledge rider's readout (`crate::knowledge_contact`). `Option` on `faction_names`' rule; a
    /// hand-rolled capture world reads the builtin.
    pub knowledge_tags: Option<Res<'w, crate::start_profile::StartProfileKnowledgeTagsHandle>>,
    /// The knowledge rider's channel rates. `Option` for the same reason.
    pub knowledge_contact:
        Option<Res<'w, crate::knowledge_contact_config::KnowledgeContactConfigHandle>>,
    /// Every road in the world. Published filtered to the roads the viewer has explored; the
    /// checkpoint carries the ledger itself.
    pub roads: Res<'w, crate::routes::RoadRegistry>,
    /// Every improvement on a tile-kind branch. Published filtered to the tiles the viewer has
    /// explored; the checkpoint carries the registry itself.
    pub tile_improvements: Res<'w, crate::tile_improvement::TileImprovementRegistry>,
    /// Every band's chief-proposal state; the capture publishes each own band's offer. `Option` for
    /// the hand-rolled capture worlds that never install it.
    pub chief_proposals: Option<Res<'w, crate::chief_proposals::ChiefProposalBook>>,
    /// Every live working on a deposit. Published filtered to the workings the viewer has explored;
    /// the checkpoint carries the registry itself. **Sparse and lazy** — a working exists only from
    /// the turn a band first put a crew on it.
    pub deposits: Res<'w, crate::extraction::DepositRegistry>,
    /// The deposits table. Read at capture because a working's capacity, its ground's renewal rate
    /// and everything struck against them are **pure functions of the tile** and are deliberately
    /// not stored on the source (`extraction::DepositSource`).
    pub extraction: Res<'w, crate::extraction_config::ExtractionConfigHandle>,
    /// Tile coords → tile entity, so a road's path can be priced through the same
    /// `TerrainDefinition::infrastructure_cost` sum the bill and the decay read.
    pub tile_registry: Res<'w, crate::resources::TileRegistry>,
    /// The single viewer a world with **no claimed seat** captures for — see
    /// [`SnapshotAudiences::capture_list`].
    pub viewer_faction: Res<'w, crate::visibility::ViewerFaction>,
    /// The seats this world publishes a frame to, one capture pass each.
    pub audiences: Res<'w, SnapshotAudiences>,
    pub demographics: Res<'w, DemographicsConfigHandle>,
    pub wellbeing: Res<'w, crate::wellbeing_config::WellbeingConfigHandle>,
    pub labor: Res<'w, crate::labor_config::LaborConfigHandle>,
    /// The flora roster. Read at capture so each forage patch can publish the **named plants its
    /// biome's capacity is made of** (`ForagePatchState::composition`) — derived from the roster's
    /// precomputed per-biome share table, never from per-patch state.
    pub flora: Res<'w, FloraConfigHandle>,
    /// The intensification ladder. Read at capture because both food webs' **pre-commit yield
    /// forecasts** quote the investment rungs' dipped ceiling (`Cultivate` / `Corral`) off the
    /// rung's `yield_fraction_while_building` — the same seam the take pays with, so forecast ==
    /// actual (see `core_sim/CLAUDE.md` → The Intensification Ladder).
    pub ladder: Res<'w, crate::intensification::LadderConfigHandle>,
    /// The per-tile flora quote memo — what grows on each patch tile and what each plant there would
    /// pay once committed to. `ResMut` because the capture is the thing that fills it: the quotes are
    /// a pure function of ground and config, so they are derived once per tile per world rather than
    /// re-derived every turn (#410). See `snapshot/flora_quotes.rs` for the input set the memo keys
    /// on and why it is not sim state.
    pub flora_quotes: ResMut<'w, FloraQuoteCache>,
    /// Fauna tuning (ecology / hunt / market / husbandry). Read at capture for each herd's
    /// **pre-commit yield forecast** (`fauna::hunt_forecast` — the client's live "Expected yield" +
    /// worker-stepper cap and the exported per-policy `hunt_policy_ceilings`) and the per-cohort
    /// hunt throughput.
    pub fauna: Res<'w, crate::fauna_config::FaunaConfigHandle>,
    pub expedition: Res<'w, crate::expedition_config::ExpeditionConfigHandle>,
    /// The base human's intrinsic combat profile — the **unequipped** attack tier the minimal TOE's
    /// hunting kit lifts a band off (`docs/plan_hunt_through_combat.md` §4.8).
    pub creatures: Res<'w, crate::creatures_config::CreaturesConfigHandle>,
    /// The TOE kit table — the equipped attack tier, the unequipped haul tier, and the durability
    /// dials each band's `BandEquipment` wear is measured against.
    pub equipment: Res<'w, crate::equipment_config::EquipmentConfigHandle>,
    /// Resolver tuning — read so a herd's pre-commit forecast resolves the SAME fight the take will
    /// (`docs/plan_hunt_through_combat.md` §4).
    pub combat: Res<'w, crate::combat_config::CombatConfigHandle>,
    /// The materials table and the recipe book — read at capture for the two per-world catalogues
    /// and for every band's craft offers. The refusal is resolved here, not on the client, so the
    /// capture needs both tables in hand.
    pub materials: Res<'w, crate::materials_config::MaterialsConfigHandle>,
    pub recipes: Res<'w, crate::recipes_config::RecipesConfigHandle>,
    pub settlement_stage: Res<'w, crate::settlement_stage_config::SettlementStageConfigHandle>,
    /// Each band's and tribe's resolved settlement stage (`crate::settlement`).
    pub settlement_stages: Option<Res<'w, crate::settlement::SettlementStages>>,
    /// The practice threshold a band's leader emerges at (`crate::leadership`), echoed on each
    /// cohort row so the client can say "N of M". `Option` so a hand-rolled capture world that never
    /// installed it reads the builtin.
    pub leadership_config: Option<Res<'w, crate::leadership_config::LeadershipConfigHandle>>,
    /// Every pair's scoring and every band's standing toward a tribe (`crate::tribe`), published on
    /// the own cohort rows. `Option` so a hand-rolled capture world that never installed it
    /// publishes the defaults.
    pub tribes: Option<Res<'w, crate::tribe::TribeRegistry>>,
    /// What each tribe's leader proposes now (`crate::tribe_proposals`), published on every member
    /// band's row. `Option` for the same reason as `tribes`.
    pub tribe_proposals: Option<Res<'w, crate::tribe_proposals::TribeProposalBook>>,
    /// Every city and every band's join clock (`crate::city`), published on every own row.
    pub cities: Option<Res<'w, crate::city::CityRegistry>>,
    /// Every leader of every people (`crate::leaders`); the viewer's own are published.
    pub leader_registry: Option<Res<'w, crate::leaders::LeaderRegistry>>,
    /// The leaders' help and headquarters levers, and the knowledge a medium of word is held by.
    /// `Option` for the hand-rolled capture worlds that install neither.
    pub command_config: Option<Res<'w, crate::command_config::CommandConfigHandle>>,
    pub supply_membership: Res<'w, SupplyNetworkMembership>,
    /// The supply-network tuning — read for the base of a band's **ferry reach**
    /// ([`crate::carry::move_ferry_reach_tiles`]), echoed on every cohort. `Option` so a
    /// hand-rolled capture world that never installed it reads the builtin.
    pub supply_network: Option<Res<'w, crate::supply_network_config::SupplyNetworkConfigHandle>>,
    /// The logistics levers and the open asks of the last pass (L1). `Option`: a hand-built world has none.
    pub logistics_config: Option<Res<'w, crate::logistics_config::LogisticsConfigHandle>>,
    pub logistics_state: Option<Res<'w, crate::logistics::LogisticsState>>,
    /// Every band's standing toward its people's heart (`systems::independence`), published on its
    /// cohort row. `Option` so a hand-rolled capture world that never installed it publishes no
    /// reading.
    pub hearts: Option<Res<'w, crate::systems::HeartLedger>>,
    /// Every band's standing under another people's culture pull (`systems::culture_pressure`),
    /// published on its cohort row. `Option` for `hearts`' reason.
    pub culture_pressure: Option<Res<'w, crate::systems::CulturePressureLedger>>,
    /// The culture levers: the joining clock's length, which the `turnsToNext` readout counts down.
    pub culture_config:
        Option<Res<'w, crate::culture_corruption_config::CultureCorruptionConfigHandle>>,
    pub pipeline_config: Res<'w, TurnPipelineConfigHandle>,
    /// How to write the capture result: record a new ring entry (turn path) or refresh the latest
    /// broadcast in place (post-command re-capture). Bundled here to keep `capture_snapshot` within
    /// Bevy's 16-arg system limit.
    pub capture_mode: Res<'w, SnapshotCaptureMode>,
}

#[derive(Clone)]
pub struct StoredSnapshot {
    pub tick: u64,
    pub snapshot: Arc<WorldSnapshot>,
    pub delta: Arc<WorldDelta>,
    /// `None` on every turn but the world's first — see [`StoredSnapshot::encode_flat`].
    pub encoded_snapshot_flat: Option<Arc<Vec<u8>>>,
}

impl StoredSnapshot {
    /// **A ring entry stores no encoded bytes at all on a steady-state turn.** The flat socket is
    /// the only socket ([`crate::network::SnapshotServer::deliver`]), and what it delivers per
    /// turn — the flat delta — is built by `publish` for immediate sending rather than retained:
    /// 256 ring entries holding a delta nobody re-reads cost ~24% of an 80×52 turn for nothing. The
    /// on-demand feed paths (`update_axis_bias` / `update_influencers` / `update_corruption`) build
    /// theirs the same way, locally, and return it.
    ///
    /// So the one encoding left here is `encode.flat_snapshot`, on a world's **first** publication
    /// only, profiled separately so the log says what it costs (see [`crate::turn_profile`]).
    fn new(snapshot: Arc<WorldSnapshot>, delta: Arc<WorldDelta>, flat_snapshot: bool) -> Self {
        // Only the world's FIRST publication pays for a flat snapshot; every later turn broadcasts
        // the flat delta instead. This is the 44%-of-a-turn line item from #384, and it is now the
        // baseline's cost rather than every turn's.
        let encoded_snapshot_flat = flat_snapshot.then(|| {
            let _s = crate::turn_profile::publish_scope("publish.encode.flat_snapshot");
            Arc::new(encode_snapshot_flatbuffer(snapshot.as_ref()))
        });
        Self {
            tick: snapshot.header.tick,
            snapshot,
            delta,
            encoded_snapshot_flat,
        }
    }

    /// The flat snapshot for this entry, encoding it if this turn did not — under delta streaming
    /// almost no entry carries one, and paying for every entry to serve the few ever asked for is
    /// exactly the dead work `.claude/rules/core_sim/turn-profiling.md` records removing once
    /// already.
    ///
    /// **This is a read of stored bytes, not a publication, so no broadcast path may use it.** The
    /// header here carries the sequence number this entry was published under, which goes stale the
    /// moment anything else publishes. Rollback and `Command::Resync` — the two paths that used to
    /// call it — go through [`SnapshotHistory::publish_full_frame_for`] (or its `_for_all` twin,
    /// which a rollback uses to rewind every seat), which claims a live one. The
    /// remaining callers are integration tests asserting on encoded content rather than on sequence.
    pub fn encode_flat(&self) -> Arc<Vec<u8>> {
        match self.encoded_snapshot_flat.as_ref() {
            Some(bytes) => Arc::clone(bytes),
            None => Arc::new(encode_snapshot_flatbuffer(self.snapshot.as_ref())),
        }
    }
}

/// Which kind of publication a `publish` call is: a resolved turn, or a mid-tick recapture after a
/// world-mutating command. They differ only in whether the baseline is committed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Publication {
    Turn,
    Recapture,
}

/// **ONE SEAT'S publication state**: its diff baselines, its rollback ring, its publication
/// sequence and its event cursor.
///
/// **One of these per audience, never one per world.** Every field here is a statement about *what
/// this client currently holds* — `Whole`'s `held` flag, `Indexed`'s per-row guard, the `frame_seq`
/// a delta chain names as its `base_frame_seq`, and the `command_events` cursor. Two seats sharing
/// one set would each take the other's frames as their own baseline: gaps in a delta chain that
/// never converges, and an event feed that skips whatever the other seat was sent
/// (`.claude/rules/core_sim/event-feed.md`).
///
/// **This is not a Bevy resource and the turn thread never touches it.** It lives behind the mutex
/// inside [`crate::snapshot::SnapshotHistory`], which is the ECS-facing handle, and is mutated
/// almost exclusively by the publisher thread (#393). The exceptions are the rare, human-paced
/// paths — rollback, `Resync`, the auxiliary feed deltas — which the handle runs inline *after*
/// draining the publisher's queue, so they can never interleave with a frame in flight.
pub(crate) struct SeatPublishState {
    capacity: usize,
    pub last_snapshot: Option<Arc<WorldSnapshot>>,
    pub last_delta: Option<Arc<WorldDelta>>,
    pub encoded_snapshot_flat: Option<Arc<Vec<u8>>>,
    /// The flat DELTA broadcast on the client's socket every turn after the first.
    pub encoded_delta_flat: Option<Arc<Vec<u8>>>,
    /// `frameSeq` of the last frame published for this world. Fresh per world, because a rebuild
    /// constructs a brand-new `App` and therefore a brand-new history — which is also what makes
    /// "first publication" simply mean `frame_seq == 0`.
    frame_seq: u64,
    tiles: Indexed<u64, TileState>,
    populations: Indexed<u64, PopulationCohortState>,
    power: Indexed<u64, PowerNodeState>,
    power_metrics: Whole<PowerTelemetryState>,
    generations: Indexed<u16, GenerationState>,
    influencers: Indexed<u32, InfluentialIndividualState>,
    culture_layers: Indexed<u32, CultureLayerState>,
    culture_tensions: Whole<Vec<CultureTensionState>>,
    discovery_progress: Indexed<(u32, u32), DiscoveryProgressEntry>,
    great_discoveries: Indexed<(u32, u16), GreatDiscoveryState>,
    great_discovery_definitions: Whole<HashMap<u16, GreatDiscoveryDefinitionState>>,
    great_discovery_progress: Indexed<(u32, u16), GreatDiscoveryProgressState>,
    great_discovery_telemetry: Whole<GreatDiscoveryTelemetryState>,
    knowledge_ledger: Indexed<u64, KnowledgeLedgerEntryState>,
    knowledge_metrics: Whole<KnowledgeMetricsState>,
    knowledge_timeline: Whole<Vec<KnowledgeTimelineEventState>>,
    crisis_telemetry: Whole<CrisisTelemetryState>,
    crisis_overlay: Whole<CrisisOverlayState>,
    start_marker: Whole<Option<StartMarkerState>>,
    axis_bias: Whole<AxisBiasState>,
    sentiment: Whole<SentimentTelemetryState>,
    terrain_overlay: Whole<TerrainOverlayState>,
    sentiment_raster: Whole<ScalarRasterState>,
    corruption_raster: Whole<ScalarRasterState>,
    visibility_raster: Whole<ScalarRasterState>,
    /// Last published `SimulationConfig::fog_enabled`, so the auxiliary (axis-bias / sentiment)
    /// deltas below echo the live setting instead of the `bool` derived default (`false`).
    fog_enabled: bool,
    /// Last published `fog_off_allowed`, echoed by the auxiliary deltas for the same reason.
    fog_off_allowed: bool,
    culture_raster: Whole<ScalarRasterState>,
    military_raster: Whole<ScalarRasterState>,
    moisture_raster: Whole<FloatRasterState>,
    elevation_overlay: Whole<ElevationOverlayState>,
    climate_bands: Whole<ClimateBandsState>,
    temperature_survivability: Whole<TemperatureSurvivabilityState>,
    corruption: Whole<CorruptionLedger>,
    victory: Whole<VictorySnapshotState>,
    capability_flags: Whole<u32>,
    faction_inventory: Whole<Vec<SchemaFactionInventoryState>>,
    sedentarization: Whole<Vec<SchemaSedentarizationState>>,
    discovered_sites: Whole<Vec<SchemaDiscoveredSitesState>>,
    connections: Whole<Vec<ConnectionState>>,
    contact_lessons: Whole<Vec<ContactLessonState>>,
    routes: Whole<Vec<RouteState>>,
    dealings: Whole<Vec<DealingState>>,
    treaties: Whole<Vec<TreatyState>>,
    standing_links: Whole<Vec<StandingLinkState>>,
    treaty_peoples: Whole<Vec<u32>>,
    trade_history: Whole<Vec<TradeRecordState>>,
    battles: Whole<Vec<BattleState>>,
    army: Whole<Vec<UnitState>>,
    sighted_armies: Whole<Vec<SightedArmyState>>,
    occupations: Whole<Vec<OccupationState>>,
    army_learning: Whole<ArmyLearningState>,
    station_walks: Whole<Vec<StationWalkState>>,
    attack_walks: Whole<Vec<AttackWalkState>>,
    muster_points: Whole<Vec<MusterPointState>>,
    muster_walks: Whole<Vec<MusterWalkState>>,
    leaders: Whole<Vec<LeaderState>>,
    leader_statistics: Whole<Vec<LeaderStatisticDef>>,
    goodwill: Whole<Vec<GoodwillState>>,
    own_goodwill: Whole<Vec<GoodwillState>>,
    goodwill_cuts: Whole<GoodwillCutsState>,
    warn_off: Whole<WarnOffState>,
    tile_improvements: Whole<Vec<TileImprovementState>>,
    demographics: Whole<Vec<SchemaPopulationDemographicsState>>,
    forage_patches: Whole<Vec<ForagePatchState>>,
    /// The live workings, diffed as a whole vector exactly like [`Self::forage_patches`].
    deposits: Whole<Vec<DepositState>>,
    intensification_knowledge: Whole<Vec<IntensificationKnowledgeState>>,
    /// The ladder's knowledge ROSTER — a per-world constant, so it diffs out on every turn after the
    /// first exactly as `kits` does.
    ladder_knowledge: Whole<Vec<LadderKnowledgeState>>,
    /// The subject areas' DISPLAY ORDER — a per-world constant beside the roster above, and diffed
    /// whole for the same reason.
    ladder_areas: Whole<Vec<String>>,
    campaign_profiles: Whole<Vec<CampaignProfileState>>,
    /// The event log's baseline is a **cursor**, not a copy of the ring: the highest `seq` the
    /// client has been sent. See `snapshot::diff_appended`.
    ///
    /// It carries no [`Whole`] flag, and cannot want one: `held` exists for a section that can be
    /// changed and changed *back* within a tick, and an append-only log has no "back". A held frame
    /// leaves the cursor where the turn left it, so every later frame in the tick re-ships every row
    /// since that turn — the restatement is structural, not a flag.
    command_events: u64,
    command_events_retention_turns: Whole<u32>,
    lineage_constants: Whole<LineageConstantsState>,
    pending_forks: Whole<Vec<PendingForksState>>,
    stance_axes: Whole<Vec<StanceState>>,
    voice_medium: Whole<Vec<VoiceMediumState>>,
    /// The opening outfitting window. In practice near-constant — it moves twice in a campaign, when
    /// the loadout is applied and when the first turn shuts it — so it diffs out on every other
    /// frame exactly as the kit roster does.
    opening_loadout: Whole<OpeningLoadoutState>,
    /// The viewer's own faction policies (Hospitality). Moves only on a `set_hospitality`, so it
    /// diffs out on almost every frame.
    faction_policies: Whole<Vec<FactionPolicyState>>,
    /// Every faction's name. A per-world constant, so it diffs out after the first frame.
    faction_names: Whole<Vec<FactionNameState>>,
    herds: Whole<Vec<HerdTelemetryState>>,
    food_modules: Whole<Vec<FoodModuleState>>,
    /// The kit roster and the two per-job defaults — per-world constants, so in practice they diff
    /// out on every frame after the first and are re-sent only when the world is rebuilt on new
    /// tuning. Diffed rather than always-sent for exactly that reason.
    kits: Whole<Vec<KitOptionState>>,
    default_hunt_kit_id: Whole<String>,
    default_forage_kit_id: Whole<String>,
    /// The two band-wide roles' defaults, diffed like the two above — per-world constants that
    /// re-send only on a world rebuild.
    default_scout_kit_id: Whole<String>,
    /// The ranging party's default, diffed like the four above — a per-world constant.
    default_expedition_kit_id: Whole<String>,
    default_extract_kit_id: Whole<String>,
    /// The serialized TOE config the Workbench's designer pages print — a per-world constant like
    /// the roster above, and diffed for the same reason: it is the largest string on the section
    /// and nothing about it changes between world rebuilds.
    equipment_config_json: Whole<String>,
    /// The crafting catalogues — per-world constants like the roster above, diffed for the same
    /// reason: they are re-sent only when the world is rebuilt on new tuning.
    materials: Whole<Vec<MaterialDefState>>,
    characteristic_bands: Whole<Vec<CharacteristicBandState>>,
    stock_warning: Whole<StockWarningState>,
    recipes: Whole<Vec<RecipeDefState>>,
    /// **Not** a per-world constant — a craft is *learned* — so this one really does change, and is
    /// diffed whole exactly like the ladder's own knowledge rows.
    craft_knowledge: Whole<Vec<CraftKnowledgeState>>,
    /// The route branch's rung catalog — a per-world constant, diffed out on every frame after the
    /// first exactly as the ladder's knowledge roster is.
    ladder_rungs: Whole<Vec<LadderRungState>>,
    /// The two deposit branches' rung catalog — the same kind of per-world constant, on the same
    /// seam.
    ladder_branches: Whole<Vec<LadderBranchState>>,
    /// The mobility score, per faction (#800) - `sedentarization`'s roaming counterpart.
    mobility: Whole<Vec<SchemaMobilityState>>,
    history: VecDeque<StoredSnapshot>,
}

/// How many threads the publisher's diff fan-out may use.
///
/// Deliberately a small fixed number rather than `num_cpus`. The publisher runs **concurrently with
/// the next turn** by construction, so a pool as wide as the machine buys its own milliseconds by
/// taking cores from the simulation it is racing — and the simulation is the half that has to keep
/// scaling as systems are added. Today the sim is ~5% of a turn, so a greedy publisher costs nothing
/// visible; sizing the pool now is what stops that from being discovered later, in a profile nobody
/// takes.
///
/// Four covers the three map-sized sections (tiles, culture layers, power) plus a worker for the
/// tail of small ones, which is where the work-stealing has something to steal.
const DIFF_POOL_THREADS: usize = 4;

/// The publisher's own rayon pool, built once per process.
///
/// Process-wide rather than per world: `cargo test` runs many worlds at once, each with its own
/// publisher thread, and one bounded pool shared between them is the point — a pool *per* world
/// would multiply the core budget by the number of worlds and defeat the bound.
static DIFF_POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();

/// Run `work` on the publisher's bounded pool, falling back to the caller's thread if the pool could
/// not be built. A pool that failed to construct is not a reason to stop publishing.
fn in_diff_pool<R: Send>(work: impl FnOnce() -> R + Send) -> R {
    let pool = DIFF_POOL.get_or_init(|| {
        rayon::ThreadPoolBuilder::new()
            .num_threads(DIFF_POOL_THREADS)
            .thread_name(|index| format!("snapshot-diff-{index}"))
            .build()
            .map_err(|err| log::error!("snapshot diff pool unavailable, diffing serially: {err}"))
            .ok()
    });
    match pool {
        Some(pool) => pool.install(work),
        None => work(),
    }
}

// ---------------------------------------------------------------------------------------------
// The snapshot's SECTIONS: one group of collections per subsystem, each diffed as a unit and
// spawned as one task by `SeatPublishState::publish`. A section is a `*Parts` output struct, an
// optional `*Baselines` borrow bundle, and a `diff_*` function between them.
//
// The partition is SEMANTIC, not cost-balanced. A cost-balanced one has to be re-measured every
// time a subsystem grows or a raster is added; a semantic one keeps its meaning as the weights
// move, and the scheduler is what balances it — `rayon::scope` work-steals, so an unequal section
// is absorbed rather than baked into the partition.
//
// ADDING A SNAPSHOT COLLECTION IS: a baseline field, a line in its section's `*Parts`, a line in
// its section's `diff_*`, a line in the assembly. No new task, no re-balancing, no measurement.
// That registration property is what this shape is for.
//
// Two rules hold for every section, and both are load-bearing:
//
// * A section reads and writes ONLY its own baselines. That is what makes the `&mut` borrows
//   disjoint by construction and the tasks free of shared mutable state. A section needing another
//   section's baseline would mean the partition is wrong, not that a lock is needed.
// * NO `crate::turn_profile::publish_scope` inside a section. The publisher profiler's accumulator
//   is thread-local, so a span opened on a pool worker folds into an accumulator nothing ever
//   drains — the label would vanish from the frame's profile and leak into the next frame on that
//   worker. The single `publish.diff` scope stays on the publisher thread, around the whole
//   fan-out.
// ---------------------------------------------------------------------------------------------

#[derive(Debug, Default)]
struct TileParts {
    sent: Vec<TileState>,
    removed: Vec<u64>,
}

/// The map's tiles: the largest single collection, one entry per hex.
fn diff_tiles(
    baseline: &mut Indexed<u64, TileState>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> TileParts {
    let (sent, removed) = diff_new_tiles(baseline, &snapshot.tiles, write);
    TileParts { sent, removed }
}

#[derive(Debug, Default)]
struct CultureParts {
    sent: Vec<CultureLayerState>,
    removed: Vec<u32>,
    tensions: Option<Vec<CultureTensionState>>,
}

/// Culture: the per-tile layer grid (map-sized, on the published-state deadband) and the tension
/// roster that rides with it.
fn diff_culture(
    layers: &mut Indexed<u32, CultureLayerState>,
    tensions: &mut Whole<Vec<CultureTensionState>>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> CultureParts {
    let (sent, removed) = diff_new_culture_layers(layers, &snapshot.culture_layers, write);
    CultureParts {
        sent,
        removed,
        tensions: diff_whole(tensions, &snapshot.culture_tensions, write),
    }
}

#[derive(Debug, Default)]
struct PowerParts {
    sent: Vec<PowerNodeState>,
    removed: Vec<u64>,
    metrics: Option<PowerTelemetryState>,
}

/// Power: one node per tile, so map-sized like the two above, plus the grid's telemetry block.
fn diff_power(
    nodes: &mut Indexed<u64, PowerNodeState>,
    metrics: &mut Whole<PowerTelemetryState>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> PowerParts {
    let (sent, removed) = diff_new(nodes, &snapshot.power, |state| state.entity, write);
    PowerParts {
        sent,
        removed,
        metrics: diff_whole(metrics, &snapshot.power_metrics, write),
    }
}

/// Every whole-map raster and overlay. Each is one `Vec` the size of the map, so the comparison is
/// cheap and the clone — taken only when it differs — is not.
#[derive(Debug, Default)]
struct RasterParts {
    terrain: Option<TerrainOverlayState>,
    moisture: Option<FloatRasterState>,
    elevation: Option<ElevationOverlayState>,
    climate_bands: Option<ClimateBandsState>,
    temperature_survivability: Option<TemperatureSurvivabilityState>,
    sentiment: Option<ScalarRasterState>,
    corruption: Option<ScalarRasterState>,
    culture: Option<ScalarRasterState>,
    military: Option<ScalarRasterState>,
    visibility: Option<ScalarRasterState>,
}

/// The baselines the raster section owns, borrowed disjointly out of [`SeatPublishState`].
struct RasterBaselines<'a> {
    terrain: &'a mut Whole<TerrainOverlayState>,
    moisture: &'a mut Whole<FloatRasterState>,
    elevation: &'a mut Whole<ElevationOverlayState>,
    climate_bands: &'a mut Whole<ClimateBandsState>,
    temperature_survivability: &'a mut Whole<TemperatureSurvivabilityState>,
    sentiment: &'a mut Whole<ScalarRasterState>,
    corruption: &'a mut Whole<ScalarRasterState>,
    culture: &'a mut Whole<ScalarRasterState>,
    military: &'a mut Whole<ScalarRasterState>,
    visibility: &'a mut Whole<ScalarRasterState>,
}

fn diff_rasters(
    baseline: RasterBaselines<'_>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> RasterParts {
    RasterParts {
        terrain: diff_whole(baseline.terrain, &snapshot.terrain, write),
        moisture: diff_whole(baseline.moisture, &snapshot.moisture_raster, write),
        elevation: diff_whole(baseline.elevation, &snapshot.elevation_overlay, write),
        // A per-map constant: it changes only on (re)generation, so the delta re-sends it just then.
        climate_bands: diff_whole(baseline.climate_bands, &snapshot.climate_bands, write),
        // A per-run constant on the same footing: it changes only when the tuning does.
        temperature_survivability: diff_whole(
            baseline.temperature_survivability,
            &snapshot.temperature_survivability,
            write,
        ),
        sentiment: diff_whole(baseline.sentiment, &snapshot.sentiment_raster, write),
        corruption: diff_whole(baseline.corruption, &snapshot.corruption_raster, write),
        culture: diff_whole(baseline.culture, &snapshot.culture_raster, write),
        military: diff_whole(baseline.military, &snapshot.military_raster, write),
        visibility: diff_whole(baseline.visibility, &snapshot.visibility_raster, write),
    }
}

#[derive(Debug, Default)]
struct KnowledgeParts {
    ledger: Vec<KnowledgeLedgerEntryState>,
    removed_ledger: Vec<u64>,
    metrics: Option<KnowledgeMetricsState>,
    timeline: Option<Vec<KnowledgeTimelineEventState>>,
    discovery_progress: Vec<DiscoveryProgressEntry>,
    great_discoveries: Vec<GreatDiscoveryState>,
    great_discovery_progress: Vec<GreatDiscoveryProgressState>,
    great_discovery_definitions: Option<Vec<GreatDiscoveryDefinitionState>>,
    great_discovery_telemetry: Option<GreatDiscoveryTelemetryState>,
}

/// The baselines the knowledge section owns.
struct KnowledgeBaselines<'a> {
    ledger: &'a mut Indexed<u64, KnowledgeLedgerEntryState>,
    metrics: &'a mut Whole<KnowledgeMetricsState>,
    timeline: &'a mut Whole<Vec<KnowledgeTimelineEventState>>,
    discovery_progress: &'a mut Indexed<(u32, u32), DiscoveryProgressEntry>,
    great_discoveries: &'a mut Indexed<(u32, u16), GreatDiscoveryState>,
    great_discovery_progress: &'a mut Indexed<(u32, u16), GreatDiscoveryProgressState>,
    great_discovery_definitions: &'a mut Whole<HashMap<u16, GreatDiscoveryDefinitionState>>,
    great_discovery_telemetry: &'a mut Whole<GreatDiscoveryTelemetryState>,
}

/// Knowledge, espionage and great discoveries.
///
/// `discovery_progress`, `great_discoveries` and `great_discovery_progress` have no `removed_*`
/// counterpart on the wire, so their removals are dropped after the baseline has been pruned — the
/// entry leaves the baseline, the client simply is not told (it never was).
fn diff_knowledge(
    baseline: KnowledgeBaselines<'_>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> KnowledgeParts {
    let (ledger, removed_ledger) = diff_new(
        baseline.ledger,
        &snapshot.knowledge_ledger,
        |entry| encode_ledger_key(FactionId(entry.owner_faction), entry.discovery_id),
        write,
    );
    let (discovery_progress, _) = diff_new(
        baseline.discovery_progress,
        &snapshot.discovery_progress,
        |entry| (entry.faction, entry.discovery),
        write,
    );
    let (great_discoveries, _) = diff_new(
        baseline.great_discoveries,
        &snapshot.great_discoveries,
        |state| (state.faction, state.id),
        write,
    );
    let (great_discovery_progress, _) = diff_new(
        baseline.great_discovery_progress,
        &snapshot.great_discovery_progress,
        |state| (state.faction, state.discovery),
        write,
    );
    KnowledgeParts {
        ledger,
        removed_ledger,
        metrics: diff_whole(baseline.metrics, &snapshot.knowledge_metrics, write),
        timeline: diff_whole(baseline.timeline, &snapshot.knowledge_timeline, write),
        discovery_progress,
        great_discoveries,
        great_discovery_progress,
        great_discovery_definitions: diff_whole_indexed(
            baseline.great_discovery_definitions,
            &snapshot.great_discovery_definitions,
            |state| state.id,
            write,
        ),
        great_discovery_telemetry: diff_whole(
            baseline.great_discovery_telemetry,
            &snapshot.great_discovery_telemetry,
            write,
        ),
    }
}

#[derive(Debug, Default)]
struct CrisisParts {
    telemetry: Option<CrisisTelemetryState>,
    overlay: Option<CrisisOverlayState>,
    victory: Option<VictorySnapshotState>,
}

/// Crisis and victory — the two whole-section telemetry blocks that decide how a campaign ends.
fn diff_crisis(
    telemetry: &mut Whole<CrisisTelemetryState>,
    overlay: &mut Whole<CrisisOverlayState>,
    victory: &mut Whole<VictorySnapshotState>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> CrisisParts {
    CrisisParts {
        telemetry: diff_whole(telemetry, &snapshot.crisis_telemetry, write),
        overlay: diff_whole(overlay, &snapshot.crisis_overlay, write),
        victory: diff_whole(victory, &snapshot.victory, write),
    }
}

#[derive(Debug, Default)]
struct CampaignParts {
    profiles: Option<Vec<CampaignProfileState>>,
    command_events: Option<Vec<CommandEventState>>,
    command_events_retention_turns: Option<u32>,
    lineage_constants: Option<LineageConstantsState>,
    pending_forks: Option<Vec<PendingForksState>>,
    stance_axes: Option<Vec<StanceState>>,
    voice_medium: Option<Vec<VoiceMediumState>>,
    opening_loadout: Option<OpeningLoadoutState>,
    faction_policies: Option<Vec<FactionPolicyState>>,
    faction_names: Option<Vec<FactionNameState>>,
    faction_inventory: Option<Vec<SchemaFactionInventoryState>>,
    sedentarization: Option<Vec<SchemaSedentarizationState>>,
    discovered_sites: Option<Vec<SchemaDiscoveredSitesState>>,
    connections: Option<Vec<ConnectionState>>,
    contact_lessons: Option<Vec<ContactLessonState>>,
    routes: Option<Vec<RouteState>>,
    dealings: Option<Vec<DealingState>>,
    treaties: Option<Vec<TreatyState>>,
    standing_links: Option<Vec<StandingLinkState>>,
    treaty_peoples: Option<Vec<u32>>,
    trade_history: Option<Vec<TradeRecordState>>,
    battles: Option<Vec<BattleState>>,
    army: Option<Vec<UnitState>>,
    sighted_armies: Option<Vec<SightedArmyState>>,
    occupations: Option<Vec<OccupationState>>,
    army_learning: Option<ArmyLearningState>,
    station_walks: Option<Vec<StationWalkState>>,
    attack_walks: Option<Vec<AttackWalkState>>,
    muster_points: Option<Vec<MusterPointState>>,
    muster_walks: Option<Vec<MusterWalkState>>,
    leaders: Option<Vec<LeaderState>>,
    leader_statistics: Option<Vec<LeaderStatisticDef>>,
    goodwill: Option<Vec<GoodwillState>>,
    own_goodwill: Option<Vec<GoodwillState>>,
    goodwill_cuts: Option<GoodwillCutsState>,
    warn_off: Option<WarnOffState>,
    tile_improvements: Option<Vec<TileImprovementState>>,
    demographics: Option<Vec<SchemaPopulationDemographicsState>>,
    intensification_knowledge: Option<Vec<IntensificationKnowledgeState>>,
    ladder_knowledge: Option<Vec<LadderKnowledgeState>>,
    ladder_areas: Option<Vec<String>>,
    start_marker: Option<StartMarkerState>,
}

/// The baselines the campaign section owns.
struct CampaignBaselines<'a> {
    profiles: &'a mut Whole<Vec<CampaignProfileState>>,
    command_events: &'a mut u64,
    command_events_retention_turns: &'a mut Whole<u32>,
    lineage_constants: &'a mut Whole<LineageConstantsState>,
    pending_forks: &'a mut Whole<Vec<PendingForksState>>,
    stance_axes: &'a mut Whole<Vec<StanceState>>,
    voice_medium: &'a mut Whole<Vec<VoiceMediumState>>,
    opening_loadout: &'a mut Whole<OpeningLoadoutState>,
    faction_policies: &'a mut Whole<Vec<FactionPolicyState>>,
    faction_names: &'a mut Whole<Vec<FactionNameState>>,
    faction_inventory: &'a mut Whole<Vec<SchemaFactionInventoryState>>,
    sedentarization: &'a mut Whole<Vec<SchemaSedentarizationState>>,
    discovered_sites: &'a mut Whole<Vec<SchemaDiscoveredSitesState>>,
    connections: &'a mut Whole<Vec<ConnectionState>>,
    contact_lessons: &'a mut Whole<Vec<ContactLessonState>>,
    routes: &'a mut Whole<Vec<RouteState>>,
    dealings: &'a mut Whole<Vec<DealingState>>,
    treaties: &'a mut Whole<Vec<TreatyState>>,
    standing_links: &'a mut Whole<Vec<StandingLinkState>>,
    treaty_peoples: &'a mut Whole<Vec<u32>>,
    trade_history: &'a mut Whole<Vec<TradeRecordState>>,
    battles: &'a mut Whole<Vec<BattleState>>,
    army: &'a mut Whole<Vec<UnitState>>,
    sighted_armies: &'a mut Whole<Vec<SightedArmyState>>,
    occupations: &'a mut Whole<Vec<OccupationState>>,
    army_learning: &'a mut Whole<ArmyLearningState>,
    station_walks: &'a mut Whole<Vec<StationWalkState>>,
    attack_walks: &'a mut Whole<Vec<AttackWalkState>>,
    muster_points: &'a mut Whole<Vec<MusterPointState>>,
    muster_walks: &'a mut Whole<Vec<MusterWalkState>>,
    leaders: &'a mut Whole<Vec<LeaderState>>,
    leader_statistics: &'a mut Whole<Vec<LeaderStatisticDef>>,
    goodwill: &'a mut Whole<Vec<GoodwillState>>,
    own_goodwill: &'a mut Whole<Vec<GoodwillState>>,
    goodwill_cuts: &'a mut Whole<GoodwillCutsState>,
    warn_off: &'a mut Whole<WarnOffState>,
    tile_improvements: &'a mut Whole<Vec<TileImprovementState>>,
    demographics: &'a mut Whole<Vec<SchemaPopulationDemographicsState>>,
    intensification_knowledge: &'a mut Whole<Vec<IntensificationKnowledgeState>>,
    ladder_knowledge: &'a mut Whole<Vec<LadderKnowledgeState>>,
    ladder_areas: &'a mut Whole<Vec<String>>,
    start_marker: &'a mut Whole<Option<StartMarkerState>>,
}

/// Campaign and the Telling: the profile roster, the stance vector, the fork queue, and the
/// per-faction readouts the campaign panels render.
fn diff_campaign(
    baseline: CampaignBaselines<'_>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> CampaignParts {
    CampaignParts {
        profiles: diff_whole(baseline.profiles, &snapshot.campaign_profiles, write),
        // The one append-only section: rows above the cursor, never the whole ring.
        command_events: diff_appended(baseline.command_events, &snapshot.command_events, write),
        command_events_retention_turns: diff_whole(
            baseline.command_events_retention_turns,
            &snapshot.command_events_retention_turns,
            write,
        ),
        lineage_constants: diff_whole(
            baseline.lineage_constants,
            &snapshot.lineage_constants,
            write,
        ),
        pending_forks: diff_whole(baseline.pending_forks, &snapshot.pending_forks, write),
        stance_axes: diff_whole(baseline.stance_axes, &snapshot.stance_axes, write),
        voice_medium: diff_whole(baseline.voice_medium, &snapshot.voice_medium, write),
        opening_loadout: diff_whole(baseline.opening_loadout, &snapshot.opening_loadout, write),
        faction_policies: diff_whole(baseline.faction_policies, &snapshot.faction_policies, write),
        faction_names: diff_whole(baseline.faction_names, &snapshot.faction_names, write),
        faction_inventory: diff_whole(
            baseline.faction_inventory,
            &snapshot.faction_inventory,
            write,
        ),
        sedentarization: diff_whole(baseline.sedentarization, &snapshot.sedentarization, write),
        discovered_sites: diff_whole(baseline.discovered_sites, &snapshot.discovered_sites, write),
        connections: diff_whole(baseline.connections, &snapshot.connections, write),
        contact_lessons: diff_whole(baseline.contact_lessons, &snapshot.contact_lessons, write),
        routes: diff_whole(baseline.routes, &snapshot.routes, write),
        dealings: diff_whole(baseline.dealings, &snapshot.dealings, write),
        treaties: diff_whole(baseline.treaties, &snapshot.treaties, write),
        standing_links: diff_whole(baseline.standing_links, &snapshot.standing_links, write),
        treaty_peoples: diff_whole(baseline.treaty_peoples, &snapshot.treaty_peoples, write),
        trade_history: diff_whole(baseline.trade_history, &snapshot.trade_history, write),
        battles: diff_whole(baseline.battles, &snapshot.battles, write),
        army: diff_whole(baseline.army, &snapshot.army, write),
        sighted_armies: diff_whole(baseline.sighted_armies, &snapshot.sighted_armies, write),
        occupations: diff_whole(baseline.occupations, &snapshot.occupations, write),
        army_learning: diff_whole(baseline.army_learning, &snapshot.army_learning, write),
        station_walks: diff_whole(baseline.station_walks, &snapshot.station_walks, write),
        attack_walks: diff_whole(baseline.attack_walks, &snapshot.attack_walks, write),
        muster_points: diff_whole(baseline.muster_points, &snapshot.muster_points, write),
        muster_walks: diff_whole(baseline.muster_walks, &snapshot.muster_walks, write),
        leaders: diff_whole(baseline.leaders, &snapshot.leaders, write),
        leader_statistics: diff_whole(
            baseline.leader_statistics,
            &snapshot.leader_statistics,
            write,
        ),
        goodwill: diff_whole(baseline.goodwill, &snapshot.goodwill, write),
        own_goodwill: diff_whole(baseline.own_goodwill, &snapshot.own_goodwill, write),
        goodwill_cuts: diff_whole(baseline.goodwill_cuts, &snapshot.goodwill_cuts, write),
        warn_off: diff_whole(baseline.warn_off, &snapshot.warn_off, write),
        tile_improvements: diff_whole(
            baseline.tile_improvements,
            &snapshot.tile_improvements,
            write,
        ),
        demographics: diff_whole(baseline.demographics, &snapshot.demographics, write),
        intensification_knowledge: diff_whole(
            baseline.intensification_knowledge,
            &snapshot.intensification_knowledge,
            write,
        ),
        ladder_knowledge: diff_whole(baseline.ladder_knowledge, &snapshot.ladder_knowledge, write),
        ladder_areas: diff_whole(baseline.ladder_areas, &snapshot.ladder_areas, write),
        // `Option` on both sides, so the delta carries the INNER option: `None` here means
        // unchanged, and a marker that was cleared arrives as `Some(None)` flattened to `None` —
        // the same conflation this field has always had.
        start_marker: diff_whole(baseline.start_marker, &snapshot.start_marker, write).flatten(),
    }
}

#[derive(Debug, Default)]
struct SubsistenceParts {
    herds: Option<Vec<HerdTelemetryState>>,
    forage_patches: Option<Vec<ForagePatchState>>,
    deposits: Option<Vec<DepositState>>,
    food_modules: Option<Vec<FoodModuleState>>,
    kits: Option<Vec<KitOptionState>>,
    default_hunt_kit_id: Option<String>,
    default_forage_kit_id: Option<String>,
    default_scout_kit_id: Option<String>,
    default_expedition_kit_id: Option<String>,
    default_extract_kit_id: Option<String>,
    equipment_config_json: Option<String>,
    materials: Option<Vec<MaterialDefState>>,
    characteristic_bands: Option<Vec<CharacteristicBandState>>,
    stock_warning: Option<StockWarningState>,
    recipes: Option<Vec<RecipeDefState>>,
    craft_knowledge: Option<Vec<CraftKnowledgeState>>,
    ladder_rungs: Option<Vec<LadderRungState>>,
    ladder_branches: Option<Vec<LadderBranchState>>,
    mobility: Option<Vec<SchemaMobilityState>>,
}

/// Fauna and flora: the herd roster, the forage patches, and the food-module map.
#[allow(clippy::too_many_arguments)] // one baseline slot per diffed section
fn diff_subsistence(
    herds: &mut Whole<Vec<HerdTelemetryState>>,
    forage_patches: &mut Whole<Vec<ForagePatchState>>,
    deposits: &mut Whole<Vec<DepositState>>,
    food_modules: &mut Whole<Vec<FoodModuleState>>,
    kits: &mut Whole<Vec<KitOptionState>>,
    default_hunt_kit_id: &mut Whole<String>,
    default_forage_kit_id: &mut Whole<String>,
    default_scout_kit_id: &mut Whole<String>,
    default_expedition_kit_id: &mut Whole<String>,
    default_extract_kit_id: &mut Whole<String>,
    equipment_config_json: &mut Whole<String>,
    materials: &mut Whole<Vec<MaterialDefState>>,
    characteristic_bands: &mut Whole<Vec<CharacteristicBandState>>,
    stock_warning: &mut Whole<StockWarningState>,
    recipes: &mut Whole<Vec<RecipeDefState>>,
    craft_knowledge: &mut Whole<Vec<CraftKnowledgeState>>,
    ladder_rungs: &mut Whole<Vec<LadderRungState>>,
    ladder_branches: &mut Whole<Vec<LadderBranchState>>,
    mobility: &mut Whole<Vec<SchemaMobilityState>>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> SubsistenceParts {
    SubsistenceParts {
        herds: diff_whole(herds, &snapshot.herds, write),
        forage_patches: diff_whole(forage_patches, &snapshot.forage_patches, write),
        deposits: diff_whole(deposits, &snapshot.deposits, write),
        food_modules: diff_whole(food_modules, &snapshot.food_modules, write),
        kits: diff_whole(kits, &snapshot.kits, write),
        default_hunt_kit_id: diff_whole(default_hunt_kit_id, &snapshot.default_hunt_kit_id, write),
        default_forage_kit_id: diff_whole(
            default_forage_kit_id,
            &snapshot.default_forage_kit_id,
            write,
        ),
        default_scout_kit_id: diff_whole(
            default_scout_kit_id,
            &snapshot.default_scout_kit_id,
            write,
        ),
        default_expedition_kit_id: diff_whole(
            default_expedition_kit_id,
            &snapshot.default_expedition_kit_id,
            write,
        ),
        default_extract_kit_id: diff_whole(
            default_extract_kit_id,
            &snapshot.default_extract_kit_id,
            write,
        ),
        equipment_config_json: diff_whole(
            equipment_config_json,
            &snapshot.equipment_config_json,
            write,
        ),
        materials: diff_whole(materials, &snapshot.materials, write),
        characteristic_bands: diff_whole(
            characteristic_bands,
            &snapshot.characteristic_bands,
            write,
        ),
        stock_warning: diff_whole(stock_warning, &snapshot.stock_warning, write),
        recipes: diff_whole(recipes, &snapshot.recipes, write),
        craft_knowledge: diff_whole(craft_knowledge, &snapshot.craft_knowledge, write),
        ladder_rungs: diff_whole(ladder_rungs, &snapshot.ladder_rungs, write),
        ladder_branches: diff_whole(ladder_branches, &snapshot.ladder_branches, write),
        mobility: diff_whole(mobility, &snapshot.mobility, write),
    }
}

#[derive(Debug, Default)]
struct PeopleParts {
    populations: Vec<PopulationCohortState>,
    removed_populations: Vec<u64>,
    generations: Vec<GenerationState>,
    removed_generations: Vec<u16>,
    influencers: Vec<InfluentialIndividualState>,
    removed_influencers: Vec<u32>,
    axis_bias: Option<AxisBiasState>,
    sentiment: Option<SentimentTelemetryState>,
    corruption: Option<CorruptionLedger>,
    capability_flags: Option<u32>,
}

/// The baselines the people-and-network section owns.
struct PeopleBaselines<'a> {
    populations: &'a mut Indexed<u64, PopulationCohortState>,
    generations: &'a mut Indexed<u16, GenerationState>,
    influencers: &'a mut Indexed<u32, InfluentialIndividualState>,
    axis_bias: &'a mut Whole<AxisBiasState>,
    sentiment: &'a mut Whole<SentimentTelemetryState>,
    corruption: &'a mut Whole<CorruptionLedger>,
    capability_flags: &'a mut Whole<u32>,
}

/// People and the networks between them: cohorts, generations, influencers, and the faction-wide
/// scalars that ride with them.
fn diff_people(
    baseline: PeopleBaselines<'_>,
    snapshot: &WorldSnapshot,
    write: Baseline,
) -> PeopleParts {
    let (populations, removed_populations) = diff_new(
        baseline.populations,
        &snapshot.populations,
        |state| state.entity,
        write,
    );
    let (generations, removed_generations) = diff_new(
        baseline.generations,
        &snapshot.generations,
        |state| state.id,
        write,
    );
    let (influencers, removed_influencers) = diff_new(
        baseline.influencers,
        &snapshot.influencers,
        |state| state.id,
        write,
    );
    PeopleParts {
        populations,
        removed_populations,
        generations,
        removed_generations,
        influencers,
        removed_influencers,
        axis_bias: diff_whole(baseline.axis_bias, &snapshot.axis_bias, write),
        sentiment: diff_whole(baseline.sentiment, &snapshot.sentiment, write),
        corruption: diff_whole(baseline.corruption, &snapshot.corruption, write),
        capability_flags: diff_whole(baseline.capability_flags, &snapshot.capability_flags, write),
    }
}

impl SeatPublishState {
    pub(crate) fn with_capacity(capacity: usize) -> Self {
        Self {
            capacity,
            last_snapshot: None,
            last_delta: None,
            encoded_snapshot_flat: None,
            encoded_delta_flat: None,
            frame_seq: 0,
            tiles: Indexed::default(),
            populations: Indexed::default(),
            power: Indexed::default(),
            power_metrics: Whole::default(),
            generations: Indexed::default(),
            influencers: Indexed::default(),
            culture_layers: Indexed::default(),
            culture_tensions: Whole::default(),
            discovery_progress: Indexed::default(),
            great_discoveries: Indexed::default(),
            great_discovery_definitions: Whole::default(),
            great_discovery_progress: Indexed::default(),
            great_discovery_telemetry: Whole::default(),
            knowledge_ledger: Indexed::default(),
            knowledge_metrics: Whole::default(),
            knowledge_timeline: Whole::default(),
            crisis_telemetry: Whole::default(),
            crisis_overlay: Whole::default(),
            start_marker: Whole::default(),
            axis_bias: Whole::default(),
            sentiment: Whole::default(),
            terrain_overlay: Whole::default(),
            sentiment_raster: Whole::default(),
            corruption_raster: Whole::default(),
            visibility_raster: Whole::default(),
            fog_enabled: true,
            fog_off_allowed: true,
            culture_raster: Whole::default(),
            military_raster: Whole::default(),
            moisture_raster: Whole::default(),
            elevation_overlay: Whole::default(),
            climate_bands: Whole::default(),
            temperature_survivability: Whole::default(),
            corruption: Whole::default(),
            victory: Whole::default(),
            capability_flags: Whole::default(),
            faction_inventory: Whole::default(),
            sedentarization: Whole::default(),
            discovered_sites: Whole::default(),
            connections: Whole::default(),
            contact_lessons: Whole::default(),
            routes: Whole::default(),
            dealings: Whole::default(),
            treaties: Whole::default(),
            standing_links: Whole::default(),
            treaty_peoples: Whole::default(),
            trade_history: Whole::default(),
            battles: Whole::default(),
            army: Whole::default(),
            sighted_armies: Whole::default(),
            occupations: Whole::default(),
            army_learning: Whole::default(),
            station_walks: Whole::default(),
            attack_walks: Whole::default(),
            muster_points: Whole::default(),
            muster_walks: Whole::default(),
            leaders: Whole::default(),
            leader_statistics: Whole::default(),
            goodwill: Whole::default(),
            own_goodwill: Whole::default(),
            goodwill_cuts: Whole::default(),
            warn_off: Whole::default(),
            tile_improvements: Whole::default(),
            demographics: Whole::default(),
            forage_patches: Whole::default(),
            deposits: Whole::default(),
            intensification_knowledge: Whole::default(),
            ladder_knowledge: Whole::default(),
            ladder_areas: Whole::default(),
            campaign_profiles: Whole::default(),
            // A fresh world has sent nothing, so every event ever pushed is "appended since".
            command_events: 0,
            command_events_retention_turns: Whole::default(),
            lineage_constants: Whole::default(),
            pending_forks: Whole::default(),
            stance_axes: Whole::default(),
            voice_medium: Whole::default(),
            opening_loadout: Whole::default(),
            faction_policies: Whole::default(),
            faction_names: Whole::default(),
            herds: Whole::default(),
            food_modules: Whole::default(),
            kits: Whole::default(),
            materials: Whole::default(),
            characteristic_bands: Whole::default(),
            stock_warning: Whole::default(),
            recipes: Whole::default(),
            craft_knowledge: Whole::default(),
            ladder_rungs: Whole::default(),
            ladder_branches: Whole::default(),
            mobility: Whole::default(),
            default_hunt_kit_id: Whole::default(),
            default_forage_kit_id: Whole::default(),
            default_scout_kit_id: Whole::default(),
            default_expedition_kit_id: Whole::default(),
            default_extract_kit_id: Whole::default(),
            equipment_config_json: Whole::default(),
            history: VecDeque::new(),
        }
    }

    pub(crate) fn set_capacity(&mut self, capacity: usize) {
        self.capacity = capacity.max(1);
        self.prune();
    }

    pub(crate) fn len(&self) -> usize {
        self.history.len()
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.history.is_empty()
    }

    pub(crate) fn latest_entry(&self) -> Option<StoredSnapshot> {
        self.history.back().cloned()
    }

    pub(crate) fn entry(&self, tick: u64) -> Option<StoredSnapshot> {
        self.history
            .iter()
            .find(|entry| entry.tick == tick)
            .cloned()
    }

    /// Hash, diff, encode and record one captured world, returning the frame to put on the wire.
    ///
    /// [`Publication::Turn`] is a resolved turn: diff against the committed baseline, commit the
    /// new baseline, push a rollback ring entry.
    ///
    /// [`Publication::Recapture`] is a mid-tick re-capture after a world-mutating command. Same
    /// diff, but it deliberately does **not** commit the baseline or push a ring entry (the
    /// rollback ring stays one-entry-per-tick). That is what makes these deltas *cumulative*: each
    /// one is `baseline(last turn) → now`, so each is a superset of the last, applying them in
    /// order is idempotent, and missing an intermediate one is harmless. It also means the next
    /// turn's delta still carries everything the command changed.
    ///
    /// ⛔ **The one exception is a seat's FIRST publication, which is a baseline whatever the
    /// kind** — there is no baseline to hold and therefore nothing cumulative to lose. Stated at
    /// the top of the body, with why a held baseline made a fresh seat's stream unrecoverable.
    ///
    /// It used to re-encode a FULL flat snapshot instead — per world-mutating command, so a player
    /// assigning labor to three sources and moving a band paid four full encodes, which is the
    /// cost that arc removed from the turn path re-entering by the side door.
    ///
    /// **The return value states the publication rule** — the full flat frame when this world has
    /// one pending, otherwise the flat delta — in the one place that knows which was produced.
    /// It used to live in `network::broadcast_latest`, reading the two fields back off this struct
    /// after the fact; keeping it here is what stops a later turn re-broadcasting a stale full
    /// snapshot.
    pub(crate) fn publish(
        &mut self,
        snapshot: WorldSnapshot,
        kind: Publication,
    ) -> Option<Arc<Vec<u8>>> {
        // No content hash is stamped. `WorldSnapshot::finalize` used to run here and bincode-encode
        // the whole world to produce a header stamp — ~1.0 ms a frame for a value nothing read.
        // Retired in #393 rather than merely moved off the turn thread, because moving dead work
        // still pays for it.

        // ⛔ **A SEAT'S FIRST PUBLICATION IS ITS BASELINE, WHATEVER THE [`Publication`] KIND.**
        //
        // `frame_seq == 0` means this client holds nothing, so there is no baseline to hold and
        // nothing cumulative to preserve — the two properties the recapture path's `Baseline::Hold`
        // exists to protect. What a held baseline would give a fresh seat instead is a delta naming
        // `base_frame_seq == 0`, a frame the client cannot apply: it drops it, asks for a resync, and
        // `publish_full_frame_for` answers `resync.no_world` because the recapture pushed no ring
        // entry either. That is a live game reporting itself gone, and it is reachable in normal play
        // — a command-link reconnect drops the seat's state (`sync_seat_delivery`) and the next
        // world-mutating command recaptures onto the fresh one.
        //
        // Stated here, once, rather than at each path that can create a state, so the property holds
        // by construction instead of by every creation path remembering to force a turn first.
        let first_publication = self.frame_seq == 0;

        // The baselines are mutated IN PLACE by the fan-out below, so the recapture path states its
        // intent up front rather than by declining to store a returned map: a mid-tick recapture
        // holds the baseline where the last resolved turn left it, which is what makes its deltas
        // cumulative.
        let write = match kind {
            Publication::Turn => Baseline::Advance,
            // A first publication advances for the reason above; every later recapture holds.
            Publication::Recapture if first_publication => Baseline::Advance,
            Publication::Recapture => Baseline::Hold,
        };

        // Destructure the baselines into disjoint `&mut` borrows, one bundle per section. This is
        // what lets the sections run concurrently without a lock: each borrow names different fields
        // of the same struct, so the compiler proves the disjointness the partition claims.
        let SeatPublishState {
            tiles: tiles_baseline,
            culture_layers: culture_layers_baseline,
            culture_tensions: culture_tensions_baseline,
            power: power_baseline,
            power_metrics: power_metrics_baseline,
            terrain_overlay,
            moisture_raster,
            elevation_overlay,
            climate_bands,
            temperature_survivability,
            sentiment_raster,
            corruption_raster,
            culture_raster,
            military_raster,
            visibility_raster,
            knowledge_ledger,
            knowledge_metrics,
            knowledge_timeline,
            discovery_progress,
            great_discoveries,
            great_discovery_progress,
            great_discovery_definitions,
            great_discovery_telemetry,
            crisis_telemetry,
            crisis_overlay,
            victory,
            campaign_profiles,
            command_events,
            command_events_retention_turns,
            lineage_constants,
            pending_forks,
            stance_axes,
            voice_medium,
            opening_loadout,
            faction_policies,
            faction_names,
            faction_inventory,
            sedentarization,
            discovered_sites,
            connections,
            contact_lessons,
            routes,
            dealings,
            treaties,
            standing_links,
            treaty_peoples,
            trade_history,
            battles,
            army,
            sighted_armies,
            occupations,
            army_learning,
            station_walks,
            attack_walks,
            muster_points,
            muster_walks,
            leaders,
            leader_statistics,
            goodwill,
            own_goodwill,
            goodwill_cuts,
            warn_off,
            tile_improvements,
            demographics,
            intensification_knowledge,
            ladder_knowledge,
            ladder_areas,
            start_marker,
            herds,
            forage_patches,
            deposits,
            food_modules,
            kits,
            materials,
            characteristic_bands,
            stock_warning,
            recipes,
            craft_knowledge,
            ladder_rungs,
            ladder_branches,
            mobility,
            default_hunt_kit_id,
            default_forage_kit_id,
            default_scout_kit_id,
            default_expedition_kit_id,
            default_extract_kit_id,
            equipment_config_json,
            populations,
            generations,
            influencers,
            axis_bias,
            sentiment,
            corruption,
            capability_flags,
            fog_enabled,
            fog_off_allowed,
            ..
        } = &mut *self;

        let mut tile_parts = TileParts::default();
        let mut culture_parts = CultureParts::default();
        let mut power_parts = PowerParts::default();
        let mut raster_parts = RasterParts::default();
        let mut knowledge_parts = KnowledgeParts::default();
        let mut crisis_parts = CrisisParts::default();
        let mut campaign_parts = CampaignParts::default();
        let mut subsistence_parts = SubsistenceParts::default();
        let mut people_parts = PeopleParts::default();

        // The one scope over the whole fan-out, opened and closed on the publisher thread — see the
        // section registry above for why no task may open one of its own.
        let diff_scope = crate::turn_profile::publish_scope("publish.diff");
        let captured = &snapshot;
        in_diff_pool(|| {
            rayon::scope(|scope| {
                scope.spawn(|_| tile_parts = diff_tiles(tiles_baseline, captured, write));
                scope.spawn(|_| {
                    culture_parts = diff_culture(
                        culture_layers_baseline,
                        culture_tensions_baseline,
                        captured,
                        write,
                    )
                });
                scope.spawn(|_| {
                    power_parts =
                        diff_power(power_baseline, power_metrics_baseline, captured, write)
                });
                scope.spawn(|_| {
                    raster_parts = diff_rasters(
                        RasterBaselines {
                            terrain: terrain_overlay,
                            moisture: moisture_raster,
                            elevation: elevation_overlay,
                            climate_bands,
                            temperature_survivability,
                            sentiment: sentiment_raster,
                            corruption: corruption_raster,
                            culture: culture_raster,
                            military: military_raster,
                            visibility: visibility_raster,
                        },
                        captured,
                        write,
                    )
                });
                scope.spawn(|_| {
                    knowledge_parts = diff_knowledge(
                        KnowledgeBaselines {
                            ledger: knowledge_ledger,
                            metrics: knowledge_metrics,
                            timeline: knowledge_timeline,
                            discovery_progress,
                            great_discoveries,
                            great_discovery_progress,
                            great_discovery_definitions,
                            great_discovery_telemetry,
                        },
                        captured,
                        write,
                    )
                });
                scope.spawn(|_| {
                    crisis_parts =
                        diff_crisis(crisis_telemetry, crisis_overlay, victory, captured, write)
                });
                scope.spawn(|_| {
                    campaign_parts = diff_campaign(
                        CampaignBaselines {
                            profiles: campaign_profiles,
                            command_events,
                            command_events_retention_turns,
                            lineage_constants,
                            pending_forks,
                            stance_axes,
                            voice_medium,
                            opening_loadout,
                            faction_policies,
                            faction_names,
                            faction_inventory,
                            sedentarization,
                            discovered_sites,
                            connections,
                            contact_lessons,
                            routes,
                            dealings,
                            treaties,
                            standing_links,
                            treaty_peoples,
                            trade_history,
                            battles,
                            army,
                            sighted_armies,
                            occupations,
                            army_learning,
                            station_walks,
                            attack_walks,
                            muster_points,
                            muster_walks,
                            leaders,
                            leader_statistics,
                            goodwill,
                            own_goodwill,
                            goodwill_cuts,
                            warn_off,
                            tile_improvements,
                            demographics,
                            intensification_knowledge,
                            ladder_knowledge,
                            ladder_areas,
                            start_marker,
                        },
                        captured,
                        write,
                    )
                });
                scope.spawn(|_| {
                    subsistence_parts = diff_subsistence(
                        herds,
                        forage_patches,
                        deposits,
                        food_modules,
                        kits,
                        default_hunt_kit_id,
                        default_forage_kit_id,
                        default_scout_kit_id,
                        default_expedition_kit_id,
                        default_extract_kit_id,
                        equipment_config_json,
                        materials,
                        characteristic_bands,
                        stock_warning,
                        recipes,
                        craft_knowledge,
                        ladder_rungs,
                        ladder_branches,
                        mobility,
                        captured,
                        write,
                    )
                });
                scope.spawn(|_| {
                    people_parts = diff_people(
                        PeopleBaselines {
                            populations,
                            generations,
                            influencers,
                            axis_bias,
                            sentiment,
                            corruption,
                            capability_flags,
                        },
                        captured,
                        write,
                    )
                });
            });
        });

        // Carried on EVERY delta rather than diffed (the wire default is `true`, so an omitted value
        // would silently re-enable fog one delta after it was turned off), but the baseline still
        // tracks it for the auxiliary feed deltas.
        if write == Baseline::Advance {
            *fog_enabled = snapshot.fog_enabled;
            *fog_off_allowed = snapshot.fog_off_allowed;
        }

        // The wire layout is the `.fbs` schema's; the order here is grouped by section so the
        // assembly reads as the inverse of the fan-out.
        let delta = WorldDelta {
            header: snapshot.header.clone(),
            tiles: tile_parts.sent,
            removed_tiles: tile_parts.removed,
            culture_layers: culture_parts.sent,
            removed_culture_layers: culture_parts.removed,
            culture_tensions: culture_parts.tensions,
            power: power_parts.sent,
            removed_power: power_parts.removed,
            power_metrics: power_parts.metrics,
            terrain: raster_parts.terrain,
            moisture_raster: raster_parts.moisture,
            elevation_overlay: raster_parts.elevation,
            climate_bands: raster_parts.climate_bands,
            temperature_survivability: raster_parts.temperature_survivability,
            sentiment_raster: raster_parts.sentiment,
            corruption_raster: raster_parts.corruption,
            culture_raster: raster_parts.culture,
            military_raster: raster_parts.military,
            visibility_raster: raster_parts.visibility,
            knowledge_ledger: knowledge_parts.ledger,
            removed_knowledge_ledger: knowledge_parts.removed_ledger,
            knowledge_metrics: knowledge_parts.metrics,
            knowledge_timeline: knowledge_parts.timeline,
            discovery_progress: knowledge_parts.discovery_progress,
            great_discoveries: knowledge_parts.great_discoveries,
            great_discovery_progress: knowledge_parts.great_discovery_progress,
            great_discovery_definitions: knowledge_parts.great_discovery_definitions,
            great_discovery_telemetry: knowledge_parts.great_discovery_telemetry,
            crisis_telemetry: crisis_parts.telemetry,
            crisis_overlay: crisis_parts.overlay,
            victory: crisis_parts.victory,
            campaign_profiles: campaign_parts.profiles,
            command_events: campaign_parts.command_events,
            command_events_retention_turns: campaign_parts.command_events_retention_turns,
            lineage_constants: campaign_parts.lineage_constants.map(Box::new),
            pending_forks: campaign_parts.pending_forks,
            stance_axes: campaign_parts.stance_axes,
            voice_medium: campaign_parts.voice_medium,
            opening_loadout: campaign_parts.opening_loadout,
            faction_policies: campaign_parts.faction_policies,
            faction_names: campaign_parts.faction_names,
            faction_inventory: campaign_parts.faction_inventory,
            sedentarization: campaign_parts.sedentarization,
            discovered_sites: campaign_parts.discovered_sites,
            connections: campaign_parts.connections,
            contact_lessons: campaign_parts.contact_lessons,
            routes: campaign_parts.routes,
            dealings: campaign_parts.dealings,
            treaties: campaign_parts.treaties,
            standing_links: campaign_parts.standing_links,
            treaty_peoples: campaign_parts.treaty_peoples,
            trade_history: campaign_parts.trade_history,
            battles: campaign_parts.battles,
            army: campaign_parts.army,
            sighted_armies: campaign_parts.sighted_armies,
            occupations: campaign_parts.occupations,
            army_learning: campaign_parts.army_learning,
            station_walks: campaign_parts.station_walks,
            attack_walks: campaign_parts.attack_walks,
            muster_points: campaign_parts.muster_points,
            muster_walks: campaign_parts.muster_walks,
            leaders: campaign_parts.leaders,
            leader_statistics: campaign_parts.leader_statistics,
            goodwill: campaign_parts.goodwill,
            own_goodwill: campaign_parts.own_goodwill,
            goodwill_cuts: campaign_parts.goodwill_cuts,
            warn_off: campaign_parts.warn_off,
            tile_improvements: campaign_parts.tile_improvements,
            demographics: campaign_parts.demographics,
            intensification_knowledge: campaign_parts.intensification_knowledge,
            ladder_knowledge: campaign_parts.ladder_knowledge,
            ladder_areas: campaign_parts.ladder_areas,
            start_marker: campaign_parts.start_marker,
            herds: subsistence_parts.herds,
            forage_patches: subsistence_parts.forage_patches,
            deposits: subsistence_parts.deposits,
            food_modules: subsistence_parts.food_modules,
            kits: subsistence_parts.kits,
            materials: subsistence_parts.materials,
            characteristic_bands: subsistence_parts.characteristic_bands,
            stock_warning: subsistence_parts.stock_warning,
            recipes: subsistence_parts.recipes,
            craft_knowledge: subsistence_parts.craft_knowledge,
            ladder_rungs: subsistence_parts.ladder_rungs,
            ladder_branches: subsistence_parts.ladder_branches,
            mobility: subsistence_parts.mobility,
            default_hunt_kit_id: subsistence_parts.default_hunt_kit_id,
            default_forage_kit_id: subsistence_parts.default_forage_kit_id,
            default_scout_kit_id: subsistence_parts.default_scout_kit_id,
            default_expedition_kit_id: subsistence_parts.default_expedition_kit_id,
            default_extract_kit_id: subsistence_parts.default_extract_kit_id,
            equipment_config_json: subsistence_parts.equipment_config_json,
            populations: people_parts.populations,
            removed_populations: people_parts.removed_populations,
            generations: people_parts.generations,
            removed_generations: people_parts.removed_generations,
            influencers: people_parts.influencers,
            removed_influencers: people_parts.removed_influencers,
            axis_bias: people_parts.axis_bias,
            sentiment: people_parts.sentiment,
            corruption: people_parts.corruption,
            capability_flags: people_parts.capability_flags,
            fog_enabled: snapshot.fog_enabled,
            fog_off_allowed: snapshot.fog_off_allowed,
        };

        drop(diff_scope);

        // Claim this frame's place in the publication sequence. `base_frame_seq == 0` means no
        // frame has been published for this world yet, so this turn is the BASELINE and must go
        // out as a full snapshot — a first-turn delta is not equivalent to one, because a field
        // that happens to equal its default compares unchanged and is never sent.
        let (frame_seq, base_frame_seq) = self.next_publication();
        debug_assert_eq!(
            first_publication,
            base_frame_seq == 0,
            "`first_publication` is read before the sequence is claimed and must mean the same thing after"
        );
        let mut snapshot = snapshot;
        snapshot.header.frame_seq = frame_seq;
        let mut delta = delta;
        delta.header.frame_seq = frame_seq;
        delta.header.base_frame_seq = base_frame_seq;
        let snapshot_arc = Arc::new(snapshot);
        let delta_arc = Arc::new(delta);
        let stored =
            StoredSnapshot::new(snapshot_arc.clone(), delta_arc.clone(), first_publication);
        let encoded_delta_flat = {
            let _s = crate::turn_profile::publish_scope("publish.encode.flat_delta");
            Arc::new(encode_delta_flatbuffer(delta_arc.as_ref()))
        };

        if kind == Publication::Recapture && !first_publication {
            // Re-baseline the ring's CURRENT entry so a rollback to this tick restores the
            // post-command world, then stop: no baseline commit, no new ring entry.
            self.last_snapshot = Some(snapshot_arc);
            self.last_delta = Some(delta_arc);
            self.encoded_snapshot_flat = None;
            self.encoded_delta_flat = Some(encoded_delta_flat.clone());
            if let Some(back) = self.history.back_mut() {
                back.snapshot = stored.snapshot.clone();
                // **And DROP the entry's cached encoding, which describes the pre-recapture world.**
                // Refreshing `snapshot` without clearing this left `StoredSnapshot`'s two views of one
                // entry disagreeing: `.snapshot` saw the command's mutation and `.encode_flat()` — which
                // returns these bytes when present — still answered with the world's FIRST publication.
                // Its only callers are tests asserting on encoded content, so the cost was silent: a
                // wire-level assertion read a frame from before the fixture had finished building, and
                // passed or failed on the wrong world. `None` rather than a re-encode on purpose — a
                // recapture must not pay the full-snapshot encoding #384 took off the turn path, and
                // `encode_flat` already encodes on demand for the rare reader that wants one. Symmetric
                // with `self.encoded_snapshot_flat = None` on the line above, for the same reason.
                back.encoded_snapshot_flat = None;
            }
            return Some(encoded_delta_flat);
        }

        // Every baseline this frame advances was advanced in place by the fan-out above, under
        // `Baseline::Advance`. What is left here is the publication bookkeeping.
        self.last_snapshot = Some(snapshot_arc);
        self.last_delta = Some(delta_arc);
        // `None` on every turn but the world's first, which is what makes `broadcast_latest`'s
        // "full frame if there is one, else the delta" a statement of the publication rule rather
        // than a preference — and what stops a later turn re-broadcasting a stale full snapshot.
        self.encoded_snapshot_flat = stored.encoded_snapshot_flat.clone();
        self.encoded_delta_flat = Some(encoded_delta_flat.clone());
        self.history.push_back(stored);
        self.prune();

        // The publication rule: a world's first frame goes out whole, every later one as a delta.
        Some(
            self.encoded_snapshot_flat
                .clone()
                .unwrap_or(encoded_delta_flat),
        )
    }

    /// Claim the next publication sequence, returning `(frame_seq, base_frame_seq)`.
    ///
    /// Counts **publications, not ticks**: `recapture_and_broadcast` publishes mid-tick on every
    /// world-mutating command, so several frames share a tick and tick-continuity could not detect
    /// a gap (`docs/plan_delta_streaming.md` §3.1).
    fn next_publication(&mut self) -> (u64, u64) {
        let base = self.frame_seq;
        self.frame_seq = base + 1;
        (self.frame_seq, base)
    }

    pub(crate) fn reset_to_entry(&mut self, entry: &StoredSnapshot) {
        self.tiles.reset(
            entry
                .snapshot
                .tiles
                .iter()
                .map(|state| (state.entity, state.clone()))
                .collect(),
        );
        self.populations.reset(
            entry
                .snapshot
                .populations
                .iter()
                .map(|state| (state.entity, state.clone()))
                .collect(),
        );
        self.power.reset(
            entry
                .snapshot
                .power
                .iter()
                .map(|state| (state.entity, state.clone()))
                .collect(),
        );
        self.generations.reset(
            entry
                .snapshot
                .generations
                .iter()
                .map(|state| (state.id, state.clone()))
                .collect(),
        );
        self.influencers.reset(
            entry
                .snapshot
                .influencers
                .iter()
                .map(|state| (state.id, state.clone()))
                .collect(),
        );
        self.culture_layers.reset(
            entry
                .snapshot
                .culture_layers
                .iter()
                .map(|state| (state.id, state.clone()))
                .collect(),
        );
        self.corruption.reset(entry.snapshot.corruption.clone());
        self.axis_bias.reset(entry.snapshot.axis_bias.clone());
        self.sentiment.reset(entry.snapshot.sentiment.clone());
        self.terrain_overlay.reset(entry.snapshot.terrain.clone());
        self.sentiment_raster
            .reset(entry.snapshot.sentiment_raster.clone());
        self.corruption_raster
            .reset(entry.snapshot.corruption_raster.clone());
        self.visibility_raster
            .reset(entry.snapshot.visibility_raster.clone());
        self.fog_enabled = entry.snapshot.fog_enabled;
        self.fog_off_allowed = entry.snapshot.fog_off_allowed;
        self.culture_raster
            .reset(entry.snapshot.culture_raster.clone());
        self.military_raster
            .reset(entry.snapshot.military_raster.clone());
        self.moisture_raster
            .reset(entry.snapshot.moisture_raster.clone());
        self.culture_tensions
            .reset(entry.snapshot.culture_tensions.clone());
        self.discovery_progress.reset(
            entry
                .snapshot
                .discovery_progress
                .iter()
                .map(|state| ((state.faction, state.discovery), state.clone()))
                .collect(),
        );
        self.victory.reset(entry.snapshot.victory.clone());
        self.faction_inventory
            .reset(entry.snapshot.faction_inventory.clone());
        self.sedentarization
            .reset(entry.snapshot.sedentarization.clone());
        self.discovered_sites
            .reset(entry.snapshot.discovered_sites.clone());
        self.connections.reset(entry.snapshot.connections.clone());
        self.contact_lessons
            .reset(entry.snapshot.contact_lessons.clone());
        self.routes.reset(entry.snapshot.routes.clone());
        self.dealings.reset(entry.snapshot.dealings.clone());
        self.treaties.reset(entry.snapshot.treaties.clone());
        self.standing_links
            .reset(entry.snapshot.standing_links.clone());
        self.treaty_peoples
            .reset(entry.snapshot.treaty_peoples.clone());
        self.trade_history
            .reset(entry.snapshot.trade_history.clone());
        self.battles.reset(entry.snapshot.battles.clone());
        self.army.reset(entry.snapshot.army.clone());
        self.sighted_armies
            .reset(entry.snapshot.sighted_armies.clone());
        self.occupations.reset(entry.snapshot.occupations.clone());
        self.army_learning
            .reset(entry.snapshot.army_learning.clone());
        self.station_walks
            .reset(entry.snapshot.station_walks.clone());
        self.attack_walks.reset(entry.snapshot.attack_walks.clone());
        self.muster_points
            .reset(entry.snapshot.muster_points.clone());
        self.muster_walks.reset(entry.snapshot.muster_walks.clone());
        self.leaders.reset(entry.snapshot.leaders.clone());
        self.leader_statistics
            .reset(entry.snapshot.leader_statistics.clone());
        self.goodwill.reset(entry.snapshot.goodwill.clone());
        self.own_goodwill.reset(entry.snapshot.own_goodwill.clone());
        self.goodwill_cuts
            .reset(entry.snapshot.goodwill_cuts.clone());
        self.warn_off.reset(entry.snapshot.warn_off.clone());
        self.tile_improvements
            .reset(entry.snapshot.tile_improvements.clone());
        self.demographics.reset(entry.snapshot.demographics.clone());
        self.forage_patches
            .reset(entry.snapshot.forage_patches.clone());
        self.deposits.reset(entry.snapshot.deposits.clone());
        self.intensification_knowledge
            .reset(entry.snapshot.intensification_knowledge.clone());
        self.ladder_knowledge
            .reset(entry.snapshot.ladder_knowledge.clone());
        self.ladder_areas.reset(entry.snapshot.ladder_areas.clone());
        self.campaign_profiles
            .reset(entry.snapshot.campaign_profiles.clone());
        // Rewind the cursor to the newest event the restored frame carries — a rollback un-sends
        // everything after it, and a cursor left ahead would suppress the re-send.
        self.command_events = entry
            .snapshot
            .command_events
            .iter()
            .map(|state| state.seq)
            .max()
            .unwrap_or(0);
        self.command_events_retention_turns
            .reset(entry.snapshot.command_events_retention_turns);
        self.lineage_constants
            .reset(entry.snapshot.lineage_constants);
        self.pending_forks
            .reset(entry.snapshot.pending_forks.clone());
        self.stance_axes.reset(entry.snapshot.stance_axes.clone());
        self.voice_medium.reset(entry.snapshot.voice_medium.clone());
        self.opening_loadout
            .reset(entry.snapshot.opening_loadout.clone());
        self.faction_policies
            .reset(entry.snapshot.faction_policies.clone());
        self.faction_names
            .reset(entry.snapshot.faction_names.clone());
        self.herds.reset(entry.snapshot.herds.clone());
        self.food_modules.reset(entry.snapshot.food_modules.clone());
        self.kits.reset(entry.snapshot.kits.clone());
        self.materials.reset(entry.snapshot.materials.clone());
        self.characteristic_bands
            .reset(entry.snapshot.characteristic_bands.clone());
        self.stock_warning.reset(entry.snapshot.stock_warning);
        self.recipes.reset(entry.snapshot.recipes.clone());
        self.craft_knowledge
            .reset(entry.snapshot.craft_knowledge.clone());
        self.ladder_rungs.reset(entry.snapshot.ladder_rungs.clone());
        self.ladder_branches
            .reset(entry.snapshot.ladder_branches.clone());
        self.mobility.reset(entry.snapshot.mobility.clone());
        self.default_hunt_kit_id
            .reset(entry.snapshot.default_hunt_kit_id.clone());
        self.default_forage_kit_id
            .reset(entry.snapshot.default_forage_kit_id.clone());
        self.default_scout_kit_id
            .reset(entry.snapshot.default_scout_kit_id.clone());
        self.default_expedition_kit_id
            .reset(entry.snapshot.default_expedition_kit_id.clone());
        self.default_extract_kit_id
            .reset(entry.snapshot.default_extract_kit_id.clone());
        self.equipment_config_json
            .reset(entry.snapshot.equipment_config_json.clone());
        self.great_discoveries.reset(
            entry
                .snapshot
                .great_discoveries
                .iter()
                .map(|state| ((state.faction, state.id), state.clone()))
                .collect(),
        );
        self.great_discovery_progress.reset(
            entry
                .snapshot
                .great_discovery_progress
                .iter()
                .map(|state| ((state.faction, state.discovery), state.clone()))
                .collect(),
        );
        self.great_discovery_telemetry
            .reset(entry.snapshot.great_discovery_telemetry.clone());
        self.knowledge_ledger.reset(
            entry
                .snapshot
                .knowledge_ledger
                .iter()
                .map(|state| {
                    (
                        encode_ledger_key(FactionId(state.owner_faction), state.discovery_id),
                        state.clone(),
                    )
                })
                .collect(),
        );
        self.knowledge_metrics
            .reset(entry.snapshot.knowledge_metrics.clone());
        self.knowledge_timeline
            .reset(entry.snapshot.knowledge_timeline.clone());
        self.crisis_telemetry
            .reset(entry.snapshot.crisis_telemetry.clone());
        self.crisis_overlay
            .reset(entry.snapshot.crisis_overlay.clone());
        self.elevation_overlay
            .reset(entry.snapshot.elevation_overlay.clone());
        self.start_marker.reset(entry.snapshot.start_marker.clone());
        self.capability_flags.reset(entry.snapshot.capability_flags);

        self.last_snapshot = Some(entry.snapshot.clone());
        self.last_delta = Some(entry.delta.clone());
        self.encoded_snapshot_flat = entry.encoded_snapshot_flat.clone();
        // Defensive: a delta encoded against the baseline we just rewound past describes a
        // transition that no longer happened, and it names a `base_frame_seq` the client can no
        // longer be holding. No call site can reach it today — every `broadcast_latest` follows a
        // `publish`, which overwrites this — but leaving a frame here that is only safe because of
        // ordering elsewhere is a trap, and dropping it is free.
        self.encoded_delta_flat = None;

        while let Some(back) = self.history.back() {
            if back.tick > entry.tick {
                self.history.pop_back();
            } else {
                break;
            }
        }
    }

    /// Publish `entry` as a full flat frame, **claiming a fresh publication sequence number** for it
    /// exactly as any other publication does.
    ///
    /// Two callers, and both re-baseline the client on a whole world: **rollback** (the world moved
    /// backwards) and **`Command::Resync`** (the client could not apply a delta and asked for a
    /// complete world instead).
    ///
    /// **Neither may reuse a number stored on the ring entry.** The counter is deliberately never
    /// rewound — it numbers publications, not ticks, and replaying a number would make two different
    /// frames indistinguishable to the client. A frame stamped with a *stale* number leaves the
    /// client baselined behind the server: the next `next_publication` names the current number as
    /// its base, `WorldCache::accepts` rejects that delta, and the client asks for a resync. Stamping
    /// a live number makes the client's applied seq equal the server's current one, which is exactly
    /// what the next delta's `base_frame_seq` will name.
    ///
    /// It matters most on the **resync** path, because resync is the *recovery* path: a resync answer
    /// carrying a stale number opens the very sequence gap it was sent to close, and the client can
    /// only heal once some later publication refreshes the ring entry. Any publication at all dates
    /// the number stored on an entry: a mid-tick recapture claims one on every world-mutating command,
    /// and an auxiliary delta (`update_axis_bias` and friends) claims one without touching the ring
    /// at all.
    ///
    /// `base_frame_seq` stays `0`: a full snapshot names no base, matching the baseline path.
    ///
    /// The stored `encoded_snapshot_flat`, if the entry had one, cannot be reused — its header
    /// carries the old number — so this always re-encodes.
    pub(crate) fn publish_full_frame(&mut self, entry: &StoredSnapshot) -> Arc<Vec<u8>> {
        let (frame_seq, _base_frame_seq) = self.next_publication();
        let mut snapshot = entry.snapshot.as_ref().clone();
        snapshot.header.frame_seq = frame_seq;
        snapshot.header.base_frame_seq = 0;
        // No profiling scope, deliberately: this runs INLINE on the caller's thread (rollback and
        // `Resync` both hold the publisher's queue drained), and a `publish_scope` there would
        // accumulate into a thread-local nothing ever drains. Both call sites already log the
        // frame's size and tick.
        let encoded = Arc::new(encode_snapshot_flatbuffer(&snapshot));
        // This IS the latest flat frame for the world now, and it is the only encoding of it that
        // carries the live sequence number — so anything that later reaches for "the newest full
        // frame" (`broadcast_latest`) sends this one rather than the entry's stale-seq bytes.
        self.last_snapshot = Some(Arc::new(snapshot));
        self.encoded_snapshot_flat = Some(encoded.clone());
        encoded
    }

    pub(crate) fn update_axis_bias(&mut self, bias: AxisBiasState) -> Option<Arc<Vec<u8>>> {
        if self.axis_bias.baseline() == &bias {
            return None;
        }

        // An auxiliary feed delta publishes this section whole and commits it in the same breath,
        // so it re-baselines rather than assigning: whatever a held frame left outstanding on this
        // section is superseded by the value going out here.
        self.axis_bias.reset(bias.clone());

        let header = self
            .last_snapshot
            .as_ref()
            .map(|snapshot| snapshot.header.clone())
            .unwrap_or_default();

        let delta = WorldDelta {
            header,
            tiles: Vec::new(),
            removed_tiles: Vec::new(),
            populations: Vec::new(),
            removed_populations: Vec::new(),
            power: Vec::new(),
            removed_power: Vec::new(),
            power_metrics: None,
            great_discovery_definitions: None,
            great_discoveries: Vec::new(),
            great_discovery_progress: Vec::new(),
            great_discovery_telemetry: None,
            knowledge_ledger: Vec::new(),
            removed_knowledge_ledger: Vec::new(),
            knowledge_metrics: None,
            victory: None,
            capability_flags: None,
            campaign_profiles: None,
            command_events: None,
            command_events_retention_turns: None,
            lineage_constants: None,
            pending_forks: None,
            stance_axes: None,
            voice_medium: None,
            opening_loadout: None,
            faction_policies: None,
            faction_names: None,
            herds: None,
            food_modules: None,
            kits: None,
            materials: None,
            characteristic_bands: None,
            stock_warning: None,
            recipes: None,
            craft_knowledge: None,
            ladder_rungs: None,
            ladder_branches: None,
            mobility: None,
            default_hunt_kit_id: None,
            default_forage_kit_id: None,
            default_scout_kit_id: None,
            default_expedition_kit_id: None,
            default_extract_kit_id: None,
            equipment_config_json: None,
            faction_inventory: None,
            sedentarization: None,
            discovered_sites: None,
            connections: None,
            contact_lessons: None,
            routes: None,
            dealings: None,
            treaties: None,
            standing_links: None,
            treaty_peoples: None,
            trade_history: None,
            battles: None,
            army: None,
            sighted_armies: None,
            occupations: None,
            army_learning: None,
            station_walks: None,
            attack_walks: None,
            muster_points: None,
            muster_walks: None,
            leaders: None,
            leader_statistics: None,
            goodwill: None,
            own_goodwill: None,
            goodwill_cuts: None,
            warn_off: None,
            tile_improvements: None,
            demographics: None,
            forage_patches: None,
            deposits: None,
            intensification_knowledge: None,
            ladder_knowledge: None,
            ladder_areas: None,
            knowledge_timeline: None,
            crisis_telemetry: None,
            crisis_overlay: None,
            moisture_raster: None,
            elevation_overlay: None,
            climate_bands: None,
            temperature_survivability: None,
            start_marker: None,
            axis_bias: Some(bias.clone()),
            sentiment: None,
            sentiment_raster: None,
            corruption_raster: None,
            culture_raster: None,
            military_raster: None,
            generations: Vec::new(),
            removed_generations: Vec::new(),
            corruption: None,
            influencers: Vec::new(),
            removed_influencers: Vec::new(),
            terrain: None,
            culture_layers: Vec::new(),
            removed_culture_layers: Vec::new(),
            culture_tensions: None,
            discovery_progress: Vec::new(),
            visibility_raster: None,
            fog_enabled: self.fog_enabled,
            fog_off_allowed: self.fog_off_allowed,
        };

        // An on-demand feed frame is a PUBLICATION like any other, so it takes the next sequence
        // number. Skipping it would leave the client's `base_frame_seq` check comparing against a
        // frame it never saw and rejecting every subsequent turn delta.
        let (frame_seq, base_frame_seq) = self.next_publication();
        let mut delta = delta;
        delta.header.frame_seq = frame_seq;
        delta.header.base_frame_seq = base_frame_seq;
        let delta_arc = Arc::new(delta);
        // Built for the caller to broadcast immediately and deliberately NOT stored: a ring entry
        // holding a delta nobody re-reads is the per-turn encode this arc removed, re-added by the
        // side door (see `StoredSnapshot::new`).
        let encoded_delta_flat = Arc::new(encode_delta_flatbuffer(delta_arc.as_ref()));
        self.last_delta = Some(delta_arc.clone());

        if let Some(previous_snapshot) = self.last_snapshot.take() {
            let mut snapshot = (*previous_snapshot).clone();
            snapshot.axis_bias = bias.clone();
            let encoded_snapshot_flat = Arc::new(encode_snapshot_flatbuffer(&snapshot));
            let snapshot_arc = Arc::new(snapshot);
            self.last_snapshot = Some(snapshot_arc.clone());
            self.encoded_snapshot_flat = Some(encoded_snapshot_flat.clone());
            if let Some(back) = self.history.back_mut() {
                back.snapshot = snapshot_arc;
                back.encoded_snapshot_flat = Some(encoded_snapshot_flat);
            }
        }

        if let Some(back) = self.history.back_mut() {
            back.delta = delta_arc.clone();
        }

        Some(encoded_delta_flat)
    }

    /// Publish an auxiliary **influencer** frame: a delta carrying only the roster change, plus a
    /// refresh of `last_snapshot` and the back ring entry so a rollback to this tick restores it.
    ///
    /// Like its siblings ([`Self::update_axis_bias`], [`Self::update_corruption`]) it does **not**
    /// push a new ring entry or touch the delta baselines (`self.tiles`/`populations`/…), so the
    /// ring stays one-entry-per-tick and the next turn's delta re-sends the change harmlessly.
    /// Never advances the turn or the `TurnQueue`.
    pub(crate) fn update_influencers(
        &mut self,
        states: Vec<InfluentialIndividualState>,
    ) -> Option<Arc<Vec<u8>>> {
        // The influencer baseline IS advanced here — it is this frame's whole subject — while every
        // other baseline is left alone, which is what the doc comment above means by not touching
        // them. Nothing to publish when the roster did not move.
        let (added, removed) = diff_new(
            &mut self.influencers,
            &states,
            |state| state.id,
            Baseline::Advance,
        );
        if added.is_empty() && removed.is_empty() {
            return None;
        }

        let mut header = self
            .last_snapshot
            .as_ref()
            .map(|snapshot| snapshot.header.clone())
            .unwrap_or_default();
        header.influencer_count = states.len() as u32;

        let delta = WorldDelta {
            header,
            tiles: Vec::new(),
            removed_tiles: Vec::new(),
            populations: Vec::new(),
            removed_populations: Vec::new(),
            power: Vec::new(),
            removed_power: Vec::new(),
            power_metrics: None,
            great_discovery_definitions: None,
            great_discoveries: Vec::new(),
            great_discovery_progress: Vec::new(),
            great_discovery_telemetry: None,
            knowledge_ledger: Vec::new(),
            removed_knowledge_ledger: Vec::new(),
            knowledge_metrics: None,
            victory: None,
            capability_flags: None,
            campaign_profiles: None,
            command_events: None,
            command_events_retention_turns: None,
            lineage_constants: None,
            pending_forks: None,
            stance_axes: None,
            voice_medium: None,
            opening_loadout: None,
            faction_policies: None,
            faction_names: None,
            herds: None,
            food_modules: None,
            kits: None,
            materials: None,
            characteristic_bands: None,
            stock_warning: None,
            recipes: None,
            craft_knowledge: None,
            ladder_rungs: None,
            ladder_branches: None,
            mobility: None,
            default_hunt_kit_id: None,
            default_forage_kit_id: None,
            default_scout_kit_id: None,
            default_expedition_kit_id: None,
            default_extract_kit_id: None,
            equipment_config_json: None,
            faction_inventory: None,
            sedentarization: None,
            discovered_sites: None,
            connections: None,
            contact_lessons: None,
            routes: None,
            dealings: None,
            treaties: None,
            standing_links: None,
            treaty_peoples: None,
            trade_history: None,
            battles: None,
            army: None,
            sighted_armies: None,
            occupations: None,
            army_learning: None,
            station_walks: None,
            attack_walks: None,
            muster_points: None,
            muster_walks: None,
            leaders: None,
            leader_statistics: None,
            goodwill: None,
            own_goodwill: None,
            goodwill_cuts: None,
            warn_off: None,
            tile_improvements: None,
            demographics: None,
            forage_patches: None,
            deposits: None,
            intensification_knowledge: None,
            ladder_knowledge: None,
            ladder_areas: None,
            knowledge_timeline: None,
            crisis_telemetry: None,
            crisis_overlay: None,
            moisture_raster: None,
            elevation_overlay: None,
            climate_bands: None,
            temperature_survivability: None,
            start_marker: None,
            axis_bias: None,
            sentiment: None,
            sentiment_raster: None,
            corruption_raster: None,
            culture_raster: None,
            military_raster: None,
            generations: Vec::new(),
            removed_generations: Vec::new(),
            corruption: None,
            influencers: added,
            removed_influencers: removed,
            terrain: None,
            culture_layers: Vec::new(),
            removed_culture_layers: Vec::new(),
            culture_tensions: None,
            discovery_progress: Vec::new(),
            visibility_raster: None,
            fog_enabled: self.fog_enabled,
            fog_off_allowed: self.fog_off_allowed,
        };

        // An on-demand feed frame is a PUBLICATION like any other, so it takes the next sequence
        // number. Skipping it would leave the client's `base_frame_seq` check comparing against a
        // frame it never saw and rejecting every subsequent turn delta.
        let (frame_seq, base_frame_seq) = self.next_publication();
        let mut delta = delta;
        delta.header.frame_seq = frame_seq;
        delta.header.base_frame_seq = base_frame_seq;
        let delta_arc = Arc::new(delta);
        // Built for the caller to broadcast immediately and deliberately NOT stored: a ring entry
        // holding a delta nobody re-reads is the per-turn encode this arc removed, re-added by the
        // side door (see `StoredSnapshot::new`).
        let encoded_delta_flat = Arc::new(encode_delta_flatbuffer(delta_arc.as_ref()));
        self.last_delta = Some(delta_arc.clone());

        if let Some(previous_snapshot) = self.last_snapshot.take() {
            let mut snapshot = (*previous_snapshot).clone();
            snapshot.influencers = states.clone();
            snapshot.header.influencer_count = states.len() as u32;
            let encoded_snapshot_flat = Arc::new(encode_snapshot_flatbuffer(&snapshot));
            let snapshot_arc = Arc::new(snapshot);
            self.last_snapshot = Some(snapshot_arc.clone());
            self.encoded_snapshot_flat = Some(encoded_snapshot_flat.clone());
            if let Some(back) = self.history.back_mut() {
                back.snapshot = snapshot_arc.clone();
                back.encoded_snapshot_flat = Some(encoded_snapshot_flat.clone());
            }
        }

        if let Some(back) = self.history.back_mut() {
            back.delta = delta_arc.clone();
        }

        Some(encoded_delta_flat)
    }

    pub(crate) fn update_corruption(&mut self, ledger: CorruptionLedger) -> Option<Arc<Vec<u8>>> {
        if self.corruption.baseline() == &ledger {
            return None;
        }

        // Re-baselines for the same reason as `update_axis_bias` above.
        self.corruption.reset(ledger.clone());

        let header = self
            .last_snapshot
            .as_ref()
            .map(|snapshot| snapshot.header.clone())
            .unwrap_or_default();

        let delta = WorldDelta {
            header,
            tiles: Vec::new(),
            removed_tiles: Vec::new(),
            populations: Vec::new(),
            removed_populations: Vec::new(),
            power: Vec::new(),
            removed_power: Vec::new(),
            power_metrics: None,
            great_discovery_definitions: None,
            great_discoveries: Vec::new(),
            great_discovery_progress: Vec::new(),
            great_discovery_telemetry: None,
            knowledge_ledger: Vec::new(),
            removed_knowledge_ledger: Vec::new(),
            knowledge_metrics: None,
            victory: None,
            capability_flags: None,
            campaign_profiles: None,
            command_events: None,
            command_events_retention_turns: None,
            lineage_constants: None,
            pending_forks: None,
            stance_axes: None,
            voice_medium: None,
            opening_loadout: None,
            faction_policies: None,
            faction_names: None,
            herds: None,
            food_modules: None,
            kits: None,
            materials: None,
            characteristic_bands: None,
            stock_warning: None,
            recipes: None,
            craft_knowledge: None,
            ladder_rungs: None,
            ladder_branches: None,
            mobility: None,
            default_hunt_kit_id: None,
            default_forage_kit_id: None,
            default_scout_kit_id: None,
            default_expedition_kit_id: None,
            default_extract_kit_id: None,
            equipment_config_json: None,
            faction_inventory: None,
            sedentarization: None,
            discovered_sites: None,
            connections: None,
            contact_lessons: None,
            routes: None,
            dealings: None,
            treaties: None,
            standing_links: None,
            treaty_peoples: None,
            trade_history: None,
            battles: None,
            army: None,
            sighted_armies: None,
            occupations: None,
            army_learning: None,
            station_walks: None,
            attack_walks: None,
            muster_points: None,
            muster_walks: None,
            leaders: None,
            leader_statistics: None,
            goodwill: None,
            own_goodwill: None,
            goodwill_cuts: None,
            warn_off: None,
            tile_improvements: None,
            demographics: None,
            forage_patches: None,
            deposits: None,
            intensification_knowledge: None,
            ladder_knowledge: None,
            ladder_areas: None,
            knowledge_timeline: None,
            crisis_telemetry: None,
            crisis_overlay: None,
            moisture_raster: None,
            elevation_overlay: None,
            climate_bands: None,
            temperature_survivability: None,
            start_marker: None,
            axis_bias: None,
            sentiment: None,
            sentiment_raster: None,
            corruption_raster: None,
            culture_raster: None,
            military_raster: None,
            generations: Vec::new(),
            removed_generations: Vec::new(),
            corruption: Some(ledger.clone()),
            influencers: Vec::new(),
            removed_influencers: Vec::new(),
            terrain: None,
            culture_layers: Vec::new(),
            removed_culture_layers: Vec::new(),
            culture_tensions: None,
            discovery_progress: Vec::new(),
            visibility_raster: None,
            fog_enabled: self.fog_enabled,
            fog_off_allowed: self.fog_off_allowed,
        };

        // An on-demand feed frame is a PUBLICATION like any other, so it takes the next sequence
        // number. Skipping it would leave the client's `base_frame_seq` check comparing against a
        // frame it never saw and rejecting every subsequent turn delta.
        let (frame_seq, base_frame_seq) = self.next_publication();
        let mut delta = delta;
        delta.header.frame_seq = frame_seq;
        delta.header.base_frame_seq = base_frame_seq;
        let delta_arc = Arc::new(delta);
        // Built for the caller to broadcast immediately and deliberately NOT stored: a ring entry
        // holding a delta nobody re-reads is the per-turn encode this arc removed, re-added by the
        // side door (see `StoredSnapshot::new`).
        let encoded_delta_flat = Arc::new(encode_delta_flatbuffer(delta_arc.as_ref()));
        self.last_delta = Some(delta_arc.clone());

        if let Some(previous_snapshot) = self.last_snapshot.take() {
            let mut snapshot = (*previous_snapshot).clone();
            snapshot.corruption = ledger.clone();
            let encoded_snapshot_flat = Arc::new(encode_snapshot_flatbuffer(&snapshot));
            let snapshot_arc = Arc::new(snapshot);
            self.last_snapshot = Some(snapshot_arc.clone());
            self.encoded_snapshot_flat = Some(encoded_snapshot_flat.clone());
            if let Some(back) = self.history.back_mut() {
                back.snapshot = snapshot_arc.clone();
                back.encoded_snapshot_flat = Some(encoded_snapshot_flat.clone());
            }
        }

        if let Some(back) = self.history.back_mut() {
            back.delta = delta_arc.clone();
        }

        Some(encoded_delta_flat)
    }

    fn prune(&mut self) {
        while self.history.len() > self.capacity {
            self.history.pop_front();
        }
    }
}

/// **Publication for the whole world: the sink, the last frame's profile, and ONE
/// [`SeatPublishState`] per audience.**
///
/// The split is the seat model on the publication side (`docs/plan_multiplayer_seats.md` §4.3). What
/// lives here is what is true of the *world* whatever the seat count — where a frame goes, and what
/// the last one cost. What lives in a [`SeatPublishState`] is what is true of *one client's stream*.
///
/// **A seat's state is created by its first publication and dropped when the seat is released**
/// ([`Self::drop_audience`]). Both directions matter: a fresh state has `frame_seq == 0`, which is
/// what makes a joining seat's first frame a full baseline rather than a delta against rows it never
/// received; and a stale one left behind by a disconnect would baseline the *next* occupant of that
/// seat against a world it has not been sent.
pub(crate) struct PublishState {
    /// The ring depth every seat's history is built with. Held here because it is one world-level
    /// setting, applied to each seat.
    capacity: usize,
    /// Where a published frame goes. `None` until the server attaches its socket, which is the
    /// normal state in tests and for the idle boot app — publication still happens, it simply has
    /// no audience.
    pub sink: Option<Arc<dyn FrameSink>>,
    /// The last published frame's own phase breakdown, drained from the publisher thread's
    /// accumulator (`turn_profile::publish_take`) and parked here because a thread-local cannot be
    /// read from the side that wants it. Empty until the first frame.
    ///
    /// **World-level, and it describes the last frame published for ANY seat** — the publisher is
    /// one thread behind one FIFO, so "the last frame" is unambiguous even with several seats, and
    /// the profile of one seat's frame is the profile of the work a seat costs.
    pub last_publish_profile: Vec<crate::turn_profile::PhaseTiming>,
    /// One publication state per audience, ordered by seat so "the primary audience" is a stable
    /// answer rather than whichever seat happened to publish first.
    seats: BTreeMap<FactionId, SeatPublishState>,
}

impl PublishState {
    pub(crate) fn with_capacity(capacity: usize) -> Self {
        Self {
            capacity,
            sink: None,
            last_publish_profile: Vec::new(),
            seats: BTreeMap::new(),
        }
    }

    /// The seat's publication state, created empty on first use — see the struct doc for why a
    /// fresh one is the right answer for a seat that has just joined.
    fn seat_mut(&mut self, seat: FactionId) -> &mut SeatPublishState {
        let capacity = self.capacity;
        self.seats
            .entry(seat)
            .or_insert_with(|| SeatPublishState::with_capacity(capacity))
    }

    fn seat(&self, seat: FactionId) -> Option<&SeatPublishState> {
        self.seats.get(&seat)
    }

    /// **The audience every seat-blind accessor answers for**: the lowest-numbered seat that has
    /// published. With one client — single player, every test, the idle boot app — there is exactly
    /// one, which is what keeps those accessors meaning what they always meant.
    pub(crate) fn primary_audience(&self) -> Option<FactionId> {
        self.seats.keys().copied().next()
    }

    fn primary(&self) -> Option<&SeatPublishState> {
        self.seats.values().next()
    }

    /// The seats this world has published to, in seat order.
    pub(crate) fn audiences(&self) -> Vec<FactionId> {
        self.seats.keys().copied().collect()
    }

    /// **Forget a seat's publication state**, so the next connection to claim it is baselined on a
    /// full frame rather than on rows the previous occupant received.
    pub(crate) fn drop_audience(&mut self, seat: FactionId) {
        self.seats.remove(&seat);
    }

    /// **The audiences are whatever the last capture published for.** Anything else is state for a
    /// seat nothing is captured for any more, and keeping it would answer `latest_entry` with a view
    /// no client is being sent.
    ///
    /// It is what makes a **seatless** world single-viewer in fact and not just by convention: with
    /// no claim, the capture list is the one `ViewerFaction`, so moving that resource — which
    /// `export_map` and the redaction tests do — replaces the audience rather than adding one
    /// beside it.
    pub(crate) fn retain_audiences(&mut self, audiences: &[FactionId]) {
        self.seats.retain(|seat, _| audiences.contains(seat));
    }

    pub(crate) fn publish(
        &mut self,
        seat: FactionId,
        snapshot: WorldSnapshot,
        kind: Publication,
    ) -> Option<Arc<Vec<u8>>> {
        self.seat_mut(seat).publish(snapshot, kind)
    }

    pub(crate) fn capacity(&self) -> usize {
        self.capacity
    }

    pub(crate) fn set_capacity(&mut self, capacity: usize) {
        self.capacity = capacity.max(1);
        for seat in self.seats.values_mut() {
            seat.set_capacity(capacity);
        }
    }

    pub(crate) fn len(&self) -> usize {
        self.primary().map(|seat| seat.len()).unwrap_or(0)
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.primary().map(|seat| seat.is_empty()).unwrap_or(true)
    }

    pub(crate) fn latest_entry(&self) -> Option<StoredSnapshot> {
        self.primary().and_then(|seat| seat.latest_entry())
    }

    pub(crate) fn latest_entry_for(&self, seat: FactionId) -> Option<StoredSnapshot> {
        self.seat(seat).and_then(|seat| seat.latest_entry())
    }

    pub(crate) fn entry(&self, tick: u64) -> Option<StoredSnapshot> {
        self.primary().and_then(|seat| seat.entry(tick))
    }

    pub(crate) fn last_snapshot(&self) -> Option<Arc<WorldSnapshot>> {
        self.primary().and_then(|seat| seat.last_snapshot.clone())
    }

    pub(crate) fn last_delta(&self) -> Option<Arc<WorldDelta>> {
        self.primary().and_then(|seat| seat.last_delta.clone())
    }

    pub(crate) fn encoded_snapshot_flat(&self) -> Option<Arc<Vec<u8>>> {
        self.primary()
            .and_then(|seat| seat.encoded_snapshot_flat.clone())
    }

    pub(crate) fn encoded_delta_flat(&self) -> Option<Arc<Vec<u8>>> {
        self.primary()
            .and_then(|seat| seat.encoded_delta_flat.clone())
    }

    /// Rewind ONE seat's baselines to a frame it published. The seat-addressed half of
    /// [`Self::reset_all_to_latest_entry`], for a caller that has the entry in hand.
    pub(crate) fn reset_to_entry_for(&mut self, seat: FactionId, entry: &StoredSnapshot) {
        self.seat_mut(seat).reset_to_entry(entry);
    }

    /// **Rewind EVERY seat's baselines to its own latest frame** — the rollback path.
    ///
    /// Each seat rewinds to *its* entry and never to another's: an entry is one viewer's world, so
    /// re-baselining seat B on seat A's frame would hand B the rows A is entitled to and withhold
    /// the ones B is. The sequence is deliberately **not** rewound (see
    /// [`SeatPublishState::publish_full_frame`]).
    pub(crate) fn reset_all_to_latest_entry(&mut self) {
        for seat in self.seats.values_mut() {
            let Some(entry) = seat.latest_entry() else {
                continue;
            };
            seat.reset_to_entry(&entry);
        }
    }

    /// Publish one seat's latest frame whole, on a fresh sequence number — the `Resync` answer, for
    /// **the asking seat**.
    pub(crate) fn publish_full_frame_for(&mut self, seat: FactionId) -> Option<Arc<Vec<u8>>> {
        let state = self.seats.get_mut(&seat)?;
        let entry = state.latest_entry()?;
        Some(state.publish_full_frame(&entry))
    }

    /// [`Self::publish_full_frame_for`] every audience — what a rollback owes, since it moved the
    /// world under all of them at once.
    pub(crate) fn publish_full_frame_for_all(&mut self) -> Vec<(FactionId, Arc<Vec<u8>>)> {
        let audiences = self.audiences();
        audiences
            .into_iter()
            .filter_map(|seat| self.publish_full_frame_for(seat).map(|frame| (seat, frame)))
            .collect()
    }

    pub(crate) fn update_axis_bias(
        &mut self,
        bias: AxisBiasState,
    ) -> Vec<(FactionId, Arc<Vec<u8>>)> {
        self.per_seat(|seat| seat.update_axis_bias(bias.clone()))
    }

    pub(crate) fn update_influencers(
        &mut self,
        states: Vec<InfluentialIndividualState>,
    ) -> Vec<(FactionId, Arc<Vec<u8>>)> {
        self.per_seat(|seat| seat.update_influencers(states.clone()))
    }

    pub(crate) fn update_corruption(
        &mut self,
        ledger: CorruptionLedger,
    ) -> Vec<(FactionId, Arc<Vec<u8>>)> {
        self.per_seat(|seat| seat.update_corruption(ledger.clone()))
    }

    /// Run one auxiliary-feed delta per audience, keeping the seat each frame belongs to beside it.
    /// Each seat diffs against its **own** baseline, so a section unchanged for one seat and changed
    /// for another publishes for exactly the seats it moved for.
    fn per_seat(
        &mut self,
        mut build: impl FnMut(&mut SeatPublishState) -> Option<Arc<Vec<u8>>>,
    ) -> Vec<(FactionId, Arc<Vec<u8>>)> {
        self.seats
            .iter_mut()
            .filter_map(|(seat, state)| build(state).map(|frame| (*seat, frame)))
            .collect()
    }
}

/// **The kit roster for the wire** — one row per `equipment.json` kit, carrying the tiers that kit
/// grants a party whose components are all **fresh** (`BandEquipment::start_stocked`).
///
/// The tiers are resolved through the **same three seams** the take path reads
/// (`hunter_profile` / `hunt_per_worker_biomass_capacity` / `forage_per_worker_biomass_capacity`),
/// so the picker's numbers cannot drift from what sending that kit actually buys. It is a fresh-kit
/// statement on purpose: what a given band's *wear* then does to those tiers is that band's own row.
fn kit_roster_states(
    equipment: &crate::equipment_config::EquipmentConfig,
    labor: &crate::labor_config::LaborConfig,
    kit_levers: &crate::snapshot::population::BandKitLevers<'_>,
) -> Vec<KitOptionState> {
    let fresh = BandEquipment::start_stocked(equipment);
    equipment
        .kits()
        .iter()
        .map(|definition| {
            let choice = equipment
                .kit(&definition.id)
                .expect("a roster entry resolves by its own id");
            // **Through the same seam the per-band rows resolve through** — this one over `fresh`,
            // `population_state`'s `kit_tiers` over the band's live ledger. One arithmetic.
            let tiers = equipment.resolve_kit_tiers(
                kit_levers.person_intrinsic,
                kit_levers.carry,
                labor.forage.per_worker_biomass_capacity,
                labor.scout.vantage_range as f32,
                kit_levers.equipped_expedition_sight_range,
                &choice,
                &fresh,
            );
            KitOptionState {
                id: definition.id.clone(),
                display_name: definition.display_name.clone(),
                jobs: definition
                    .jobs
                    .iter()
                    .map(|job| job.as_str().to_string())
                    .collect(),
                attack: tiers.attack,
                hunt_carry_per_worker_biomass: tiers.hunt_carry_per_worker_biomass,
                forage_carry_per_worker_biomass: tiers.forage_carry_per_worker_biomass,
                // **The scout vantage's tier.** Not what a *band* currently sees — a fresh kit's
                // reach, exactly like the three above, so the picker renders the kit and not the
                // band that happens to be selected.
                scout_vantage_range: tiers.scout_vantage_range,
                // **What a DETACHED PARTY carrying this kit observes at**, the launch sheet's gear
                // line. Not the vantage's number read twice: the two are different observers with
                // different bare readings, so a sheet quoting the vantage's would tell a bare
                // ranging party it sees one tile when it sees six.
                expedition_sight_range: tiers.expedition_sight_range,
                // **The retired multiplier's slot, held at its neutral** — the stat is an
                // additive per-worker contribution now (`buildWorkPerWorker` beside it), and a
                // number in these units would read as a rate on a field the client renders as one.
                build_rate: sim_schema::RETIRED_BUILD_RATE,
                build_work_per_worker: tiers.build_work_per_worker,
                // **WHICH WEB THAT WORTH IS FOR**, `""` for a kit carrying no build tool. The pair
                // is one reading: a hoe is worth `+0.5` per worker per turn on a Cultivate and
                // nothing at all on a `Tame`, so a picker greys the kit where the branches disagree
                // rather than quoting an uplift the sim will never pay.
                build_work_branch: tiers
                    .build_work_branch
                    .map(|branch| branch.as_str().to_string())
                    .unwrap_or_default(),
                // **AND WHICH RUNG OF THAT WEB**, `""` for a tool bound to none. The roster row is
                // what a PICKER reads, so leaving the bound off here — while the band's resolved
                // row carries it — is what lets a `pave` be offered the grading kit: both road kits
                // would look unbound and the earliest in file order would win.
                build_work_rung: tiers
                    .build_work_rung
                    .map(|rung| rung.wire_key())
                    .unwrap_or_default(),
                // **The attack's size window**, so the client's pre-launch gate resolves this kit
                // against the quarry in front of it rather than against the kit's best case. `0` on
                // either end is unbounded, which every weapon but the passive device is.
                attack_min_body_mass: tiers.attack_min_body_mass,
                attack_max_body_mass: tiers.attack_max_body_mass,
                dispersion: tiers.dispersion,
                exposure: tiers.exposure,
                // **WHICH ITEMS THIS KIT CARRIES** — the definition's `uses` list verbatim, in config
                // order, off the *definition* rather than the resolved `KitChoice` so the published
                // order is the roster's own. The tiers above are numbers and name no item, so without
                // this a durability readout has to guess which component produced them — and the
                // guess was `attack → "spears"`, which quoted a Trapping party the spears' condition.
                item_ids: definition.uses.clone(),
            }
        })
        .collect()
}

/// **The effective TOE config as one JSON string** — the Workbench designer surface's read-only
/// catalogue, and the one place this schema ships a blob instead of typed fields.
///
/// Serializing the **struct**, never the file, is what makes it honest twice over: it states what
/// the sim is actually running (an `EQUIPMENT_CONFIG_PATH` override included), and the file's
/// `_comment*` keys are not struct fields so they never reach the wire.
///
/// A designer page must not be able to fail a frame, so a serialization error publishes the empty
/// string and warns — the client renders "no catalogue" and every other section still ships.
fn serialize_equipment_config(equipment: &crate::equipment_config::EquipmentConfig) -> String {
    match serde_json::to_string(equipment) {
        Ok(json) => json,
        Err(error) => {
            tracing::warn!(
                target: "core_sim::snapshot",
                %error,
                "equipment config could not be serialized for the designer surface"
            );
            String::new()
        }
    }
}

pub(crate) type PopulationSnapshotQuery<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static PopulationCohort,
        Option<&'static LaborAllocation>,
        Option<&'static BandTravel>,
        Option<&'static Expedition>,
        Option<&'static BandId>,
        Option<&'static BandName>,
        Option<&'static BandEquipment>,
        Option<&'static crate::components::BandBench>,
        // The band's leader and banked practice (`crate::leadership`), published on its own row.
        Option<&'static crate::leadership::BandLeadership>,
    ),
>;

/// Every tile's terrain tags, indexed by grid position rather than hashed — the fresh-water rule
/// (`forage::tile_is_fresh_watered`) reads a tile's SIX neighbours, so this is ~6 lookups per patch
/// tile and a `HashMap` probe per neighbour was most of what the refusal sweep cost.
///
/// The cell stays `Option<TerrainTags>`: "no tile there" and "a tile carrying no tags" are different
/// readings, and this capture does not conflate absent with zero (the `seasonal_weights` convention).
struct TerrainTagGrid {
    width: u32,
    tags: Vec<Option<sim_runtime::TerrainTags>>,
}

impl TerrainTagGrid {
    /// Sized from the world's own `grid_size`, so it is exactly one cell per tile the query can yield.
    fn new(grid_size: UVec2) -> Self {
        Self {
            width: grid_size.x,
            tags: vec![None; (grid_size.x as usize) * (grid_size.y as usize)],
        }
    }

    fn index(&self, pos: UVec2) -> Option<usize> {
        if pos.x >= self.width {
            return None;
        }
        let index = (pos.y as usize) * (self.width as usize) + (pos.x as usize);
        (index < self.tags.len()).then_some(index)
    }

    fn set(&mut self, pos: UVec2, tags: sim_runtime::TerrainTags) {
        if let Some(index) = self.index(pos) {
            self.tags[index] = Some(tags);
        }
    }

    /// `None` for an off-map coord as well as for an unwritten cell — a neighbour walk runs off the
    /// edge of a non-wrapping map, and that must read as "no tile", not panic. A tile that simply
    /// carries no tags is `Some(TerrainTags::empty())`, never `None`; that is the whole point of the
    /// `Option`.
    fn get(&self, pos: UVec2) -> Option<sim_runtime::TerrainTags> {
        self.index(pos).and_then(|index| self.tags[index])
    }
}

/// The two readings of [`crate::fauna::herd_default_hunt_kit`]'s source axis, named so the
/// per-species quote table says which half it is building rather than passing a bare `true`.
const HERD_ON_THE_RANGE: bool = false;
const HERD_IN_A_PEN: bool = true;

/// **Assemble one quarry's [`QuotedParty`]** — the fight tier and the kit id, both resolved from the
/// *same* `kit` against the *same* `wear`, so a herd row cannot publish one kit's id beside another
/// kit's attack.
///
/// **The hunter profile is passed in rather than resolved here**, because which of the two named
/// resolvers applies is the caller's decision and must stay visible at the call site: a per-species
/// party resolves [`crate::equipment_config::EquipmentConfig::hunter_profile_against`], the
/// no-species fallback resolves `hunter_profile_unbounded`. Folding that choice in here would be a
/// third resolver that picks for you, which is exactly what the two names exist to prevent.
fn quoted_party_for(
    equipment: &crate::equipment_config::EquipmentConfig,
    combat: &crate::combat_config::CombatConfig,
    kit: &crate::equipment_config::KitChoice,
    wear: &BandEquipment,
    hunter: crate::combat::CombatStats,
) -> QuotedParty {
    QuotedParty {
        // **UNIFORM, and deliberately so.** These rows are priced against the fresh *reference*
        // ledger (`BandEquipment::start_stocked`), which states liveness and not counts — the row
        // describes what a kit buys against this quarry, not how much of that kit any band owns.
        // A band's own coverage reaches its take through `advance_labor_allocation`.
        party: crate::fauna::HuntingParty::uniform(
            hunter,
            combat.tuning(),
            combat.hunt_injury_damage_per_animal * equipment.exposure(kit, wear),
            equipment.dispersion(kit, wear),
        ),
        kit_id: kit.id().to_string(),
    }
}

#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn capture_snapshot(
    ctx: SnapshotContext,
    tiles: Query<(Entity, &Tile, Option<&FoodModuleTag>)>,
    populations: PopulationSnapshotQuery,
    power_nodes: Query<(Entity, &PowerNode)>,
    power_grid: Res<PowerGridState>,
    knowledge_ledger: Res<KnowledgeLedger>,
    registry: Res<GenerationRegistry>,
    roster: Res<InfluentialRoster>,
    axis_bias: Res<SentimentAxisBias>,
    corruption_ledgers: Res<CorruptionLedgers>,
    corruption_telemetry: Res<CorruptionTelemetry>,
    discovery_progress: Res<DiscoveryProgressLedger>,
    gds: GreatDiscoverySnapshotParam,
    culture: Res<CultureManager>,
    mut history: ResMut<SnapshotHistory>,
    // **Who relays the ancestors' reach** — resident bands only, `simulate_population`'s own filter,
    // so a detached party in `populations` is never a relayer.
    resident_bands: Query<Entity, With<crate::components::ResidentBand>>,
) {
    // Whole-capture profiling. `snapshot.build` covers assembling the `WorldSnapshot` and CONTAINS
    // its `snapshot.build.*` sub-scopes — the profiler's labels nest flat, so a parent includes its
    // children (see `crate::turn_profile`). Hashing, history diffing and encoding are separate
    // top-level labels below.
    let build_scope = crate::turn_profile::scope("snapshot.build");
    // Config resolution before any world data is read: destructuring the context, `.get()`ing the
    // hot-reloadable config handles, and composing the morale-pressure struct the tile sweep needs.
    // O(1) in world size — it touches no entity.
    let prelude_scope = crate::turn_profile::scope("snapshot.build.prelude");
    let SnapshotContext {
        mut travel,
        movement,
        config,
        tick,
        world_epoch,
        overlays,
        metrics,
        crisis_overlay,
        start_location,
        herds,
        herd_registry,
        forage_registry,
        graze_registry,
        belief,
        beat_ledger,
        elevation,
        moisture,
        map_presets: _,
        campaign_label,
        start_profiles,
        active_profile,
        starting_loadout,
        work_kit_wants,
        work_kit_hands,
        hospitality,
        treaties,
        pending_dealings,
        hostilities,
        refused_demands,
        leave_promises,
        stay_contracts,
        trade_history,
        battles,
        order_of_battle,
        sighted_armies,
        sighted_packs,
        army_config,
        known_goodwill,
        goodwill,
        peoples_word,
        diplomacy_config,
        faction_names,
        victory,
        faction_inventory,
        sedentarization,
        books,
        goods_weather,
        knowledge_practice,
        mobility,
        discovered_sites,
        sites_config,
        food_sites,
        command_events,
        capability_flags,
        visibility_ledger,
        connections,
        knowledge_tags,
        knowledge_contact,
        roads,
        tile_improvements,
        chief_proposals,
        deposits,
        extraction,
        tile_registry,
        viewer_faction,
        audiences,
        demographics,
        wellbeing,
        labor,
        flora,
        ladder,
        mut flora_quotes,
        fauna,
        expedition,
        creatures,
        equipment,
        combat,
        materials,
        recipes,
        settlement_stage,
        settlement_stages,
        leadership_config,
        tribes,
        tribe_proposals,
        leader_registry,
        cities,
        command_config,
        supply_membership,
        supply_network,
        logistics_config,
        logistics_state,
        hearts,
        culture_pressure,
        culture_config,
        pipeline_config,
        capture_mode,
    } = ctx;
    let overlays_config = overlays.get();
    // The joining clock's length (`culture.joining.turns`), for each cohort's `turnsToNext`. A
    // hand-rolled capture world with no handle reads the builtin.
    let culture_levers = culture_config.map_or_else(
        crate::culture_corruption_config::CultureCorruptionConfigHandle::load_builtin,
        |handle| handle.clone(),
    );
    let joining_levers = culture_levers.config().culture().joining().clone();

    let population_cfg = pipeline_config.config().population();
    // Same place-based morale config the sim uses, so `habitability` matches the applied drain.
    let morale_pressure_cfg = MoralePressureConfig {
        ambient_temperature: config.ambient_temperature,
        temperature_morale_penalty: config.temperature_morale_penalty,
        temperature_morale_tolerance: config.temperature_morale_tolerance,
        attrition_penalty_scale: population_cfg.attrition_penalty_scale(),
        attrition_morale_tolerance: population_cfg.attrition_morale_tolerance(),
        hardness_penalty_scale: population_cfg.hardness_penalty_scale(),
    };

    // Forage potential (per-tile) is read from the biome table here, so the labor config is resolved
    // ahead of the tile loop (it is reused for the labor/expedition readouts further down).
    let labor_config = labor.get();
    let flora_config = flora.get();
    let ladder_config = ladder.get();
    // Resolved ahead of the tile loop like the three above, because the loop picks the
    // deposit-bearing ground out with it (`extraction::tile_holds_a_deposit`).
    let extraction_config = extraction.get();
    let mut tile_states: Vec<TileState> = Vec::new();
    let mut food_module_states: Vec<FoodModuleState> = Vec::new();
    // Per-tile seasonal gather weight, keyed by coord — the same `FoodModuleTag::seasonal_weight` the
    // Forage arm of `advance_labor_allocation` folds into `forage_take`'s worker cap. The forage
    // patch forecast (below) needs it to report a per-worker yield that matches what the sim pays.
    let mut seasonal_weights: HashMap<UVec2, f32> = HashMap::new();
    // The same season read as WILD ground (no improvement standing): what a row publishes where the
    // viewer may not read the improvement (`snapshot_forage_patches`).
    let mut wild_seasonal_weights: HashMap<UVec2, f32> = HashMap::new();
    // Per-tile terrain tags, grid-indexed — what the fresh-water half of the `plant:farm` rung's
    // site rule reads about a tile's NEIGHBOURS (`forage::tile_is_fresh_watered`). Collected in this
    // pass so the patch sweep below reads a finished grid rather than walking the world again.
    let mut tile_tags = TerrainTagGrid::new(config.grid_size);
    // The patch tiles, picked out of the one full sweep — the subset BOTH readouts below are about,
    // so `forage_registry.patch()` is asked once per tile instead of once per readout. Borrowing out
    // of `tiles.iter()` is sound here: the query is read-only and outlives every use of this vec.
    let mut patch_tiles: Vec<&Tile> = Vec::new();
    // **The ground that holds a deposit**, picked out of the same sweep and on `patch_tiles`' own
    // borrow rule. The wire pass needs the *tiles*, not the registry, because a deposit row
    // describes the land and stands on ground nobody has worked — see
    // `snapshot::deposits::deposit_states`.
    let mut deposit_tiles: Vec<&Tile> = Vec::new();
    drop(prelude_scope);
    {
        // Sweep 1 of 2 — the ONLY walk of the full tile query.
        let _s = crate::turn_profile::scope("snapshot.build.tiles");
        let wellbeing_for_tiles = wellbeing.get();
        for (entity, tile, food_module) in tiles.iter() {
            // **Sacred ground** — the band's own adoption line and saturating weight, derived here
            // from live config so the client restates neither.
            let tile_belief = belief.sources(tile.position);
            let belief_weight = wellbeing_for_tiles
                .culture
                .sacred_weight(tile_belief.total());
            tile_states.push(tile_state(
                entity,
                tile,
                &morale_pressure_cfg,
                graze_registry.patch(tile.position),
                &labor_config.forage,
                tile_belief,
                belief_weight,
            ));
            tile_tags.set(tile.position, tile.terrain_tags);
            if let Some(module) = food_module {
                let wild_refused = crate::forage::wild_ground_refuses_gathering(
                    &ladder_config,
                    &labor_config.forage,
                    tile,
                    food_sites.is_site(tile.position),
                );
                wild_seasonal_weights.insert(
                    tile.position,
                    crate::forage::gather_season(module.seasonal_weight, None, wild_refused),
                );
                // Gathering is site-bound: a wild patch on ground the wild rung refuses has no
                // gather season, exactly as the labor arm reads it (`forage::gather_season`).
                seasonal_weights.insert(
                    tile.position,
                    crate::forage::gather_season(
                        module.seasonal_weight,
                        forage_registry.patch(tile.position),
                        crate::forage::wild_ground_refuses_gathering(
                            &ladder_config,
                            &labor_config.forage,
                            tile,
                            food_sites.is_site(tile.position),
                        ),
                    ),
                );
            }
            if forage_registry.patch(tile.position).is_some() {
                patch_tiles.push(tile);
            }
            if crate::extraction::tile_holds_a_deposit(&extraction_config, tile) {
                deposit_tiles.push(tile);
            }
        }
    }
    // Sweep 2 of 2 — the patch tiles only, both per-patch readouts built in ONE walk of the subset
    // sweep 1 picked out. It cannot fold into sweep 1: `tile_is_fresh_watered` reads a tile's
    // NEIGHBOURS' tags, so it needs the finished `tile_tags` grid. Held as an explicit guard rather
    // than a wrapping block so the (long) composition closure below keeps its indentation.
    //
    // **Why the ground under each patch will not take seed** (`sow_site_refusals`) — the
    // `plant:farm` rung's own `site_requirement`, resolved through the SAME
    // `RungSiteRequirement::refusal` seam the `sow` command (`validate_sow`) and the labor arm's
    // placement gate use, so the wire, the rejection and the sim can never disagree about which
    // ground is farmable. Only refusals are stored: a coord absent from the map is ground that takes
    // seed (the `seasonal_weights` convention).
    //
    // **What grows on each patch tile** (the flora quote memo) — the named plants its forage capacity
    // decomposes into and what each would pay once committed to, resolved through the ONE
    // `forage::tile_flora_composition` seam (the twin of `tile_forage_capacity`), so a navigable
    // hex's *two* capacity terms are both named and the wire cannot disagree with the table.
    //
    // **The quotes are a pure function of ground and config, so this sweep only DERIVES the ones
    // whose ground it has not already seen** (#410). Every tile still passes through the memo, which
    // re-derives the moment its terrain moves or a config is reloaded — see
    // `snapshot/flora_quotes.rs`, which owns the input set and the invalidation.
    //
    // Patches only, for both — the client asks "why can't I sow *here*?" / "what grows here?" of a
    // tile it is looking at, and a patch is on every food-bearing tile there is (see
    // core_sim/CLAUDE.md → the Field).
    let patches_scope = crate::turn_profile::scope("snapshot.build.patches");
    // **Every plant rung that gates on the ground** - the ones whose `site_requirement` can refuse a
    // tile. Found by asking the ladder, never by naming a rung, so a fourth step with a requirement
    // of its own is refused on the wire the moment it is configured.
    let site_gated_rungs: Vec<&crate::intensification::RungDef> = ladder_config
        .rungs_of(ladder_config.branch_of_kind(crate::intensification::SourceKind::Patch))
        .into_iter()
        .filter(|rung| rung.site_requirement.is_some())
        .collect();
    let grid = config.grid_size;
    let wrap_horizontal = config.map_topology.wrap_horizontal;
    // **A refusal is a fact about a TILE AND A PEOPLE**: a rung's `site_relaxations` loosen its site
    // rule for a faction that holds the lesson, so the wire's refusal differs between viewers. The
    // sweep therefore runs once per DISTINCT set of held site lessons among the audiences (almost
    // always one), and each viewer's pass reads the set it holds.
    let held_site_lessons = |faction: FactionId| -> Vec<&str> {
        ladder_config
            .rungs
            .iter()
            .flat_map(|rung| rung.site_relaxations.iter())
            .map(|relaxation| relaxation.knowledge.as_str())
            .filter(|name| {
                crate::intensification::knows_lesson(
                    &discovery_progress,
                    faction,
                    name,
                    ladder_config.knowledge.completion_threshold,
                )
            })
            .collect()
    };
    let mut lesson_sets: Vec<Vec<&str>> = audiences
        .capture_list(viewer_faction.0)
        .into_iter()
        .map(held_site_lessons)
        .collect();
    lesson_sets.sort();
    lesson_sets.dedup();
    let mut rung_site_refusals: HashMap<
        Vec<&str>,
        HashMap<(UVec2, RungId), crate::forage::SiteVerdict>,
    > = lesson_sets
        .iter()
        .map(|set| (set.clone(), HashMap::new()))
        .collect();
    // **The size of the land under each patch** — the tile's own forage `K`, through the one
    // `forage::tile_forage_capacity` seam. Every plant upkeep figure the patch row publishes is
    // quoted per **tender-load** of it (`forage::patch_tender_loads`), the plant twin of a herd's
    // keeper-load, so the row needs the ground and not just the patch. Collected in this sweep for
    // the same reason `sow_site_refusals` is: the tiles are here and the readout is not.
    let mut tile_capacities: HashMap<UVec2, f32> = HashMap::new();
    let mut flora_sweep = flora_quotes.sweep(
        &flora_config,
        &labor_config,
        &ladder_config,
        config.map_seed,
        grid,
    );
    for tile in patch_tiles.iter().copied() {
        tile_capacities.insert(
            tile.position,
            crate::forage::tile_forage_capacity(&labor_config.forage, tile),
        );
        let fresh_water = tile_is_fresh_watered(tile, grid.x, grid.y, wrap_horizontal, |coord| {
            tile_tags.get(coord)
        });
        for (lessons, refusals) in &mut rung_site_refusals {
            for rung in &site_gated_rungs {
                if let Some(verdict) = crate::forage::rung_site_verdict(
                    rung,
                    tile,
                    &labor_config.forage,
                    food_sites.is_site(tile.position),
                    fresh_water,
                    // **A plant rung asks nothing of a deposit**, so the term cannot refuse it:
                    // every rung off the two deposit branches leaves `min_deposit_capacity` at this
                    // neutral.
                    crate::intensification::NO_DEPOSIT_FLOOR,
                    crate::belief::NO_BELIEF,
                    &|name| lessons.contains(&name),
                ) {
                    refusals.insert((tile.position, rung.rung_id()), verdict);
                }
            }
        }
        flora_sweep.quotes(tile);
    }
    drop(patches_scope);

    // Everything that finishes the tile vector once both sweeps are done: the food-module site
    // list, the per-tile culture-layer stamp (one `local_layer_by_owner` lookup per tile), the sort
    // into entity order, and the entity → coord index the population/expedition readouts join
    // against. Per tile, plus per food site.
    let tile_index_scope = crate::turn_profile::scope("snapshot.build.tile_index");
    for site in food_sites.sites() {
        food_module_states.push(FoodModuleState {
            x: site.position.x,
            y: site.position.y,
            module: site.module.as_str().to_string(),
            kind: site.kind.as_str().to_string(),
            seasonal_weight: site.seasonal_weight,
        });
    }
    for tile in tile_states.iter_mut() {
        // Keyed on the tile's POSITION, because that is what `attach_local` files a local layer
        // under (`CultureOwner::from_tile`). Keying on `tile.entity` — the entity bits — looks up a
        // disjoint range (`from_tile` always sets bit 63), so it missed on every tile of every
        // snapshot and `culture_layer` shipped as a uniform `0`.
        let owner = CultureOwner::from_tile(UVec2::new(tile.x, tile.y));
        if let Some(layer) = culture.local_layer_by_owner(owner) {
            tile.culture_layer = layer.id;
        }
    }
    tile_states.sort_unstable_by_key(|state| state.entity);
    let tile_positions: HashMap<u64, UVec2> = tile_states
        .iter()
        .map(|state| (state.entity, UVec2::new(state.x, state.y)))
        .collect();
    drop(tile_index_scope);

    // ⛔ **ONE FRAME PER SEAT, AND EVERYTHING ABOVE THIS LINE IS SHARED BETWEEN THEM.**
    //
    // A published frame is one viewer's world (`factions.md` → "Which frame sections are
    // viewer-scoped"), so a second seat needs a second frame and not a second copy of the first.
    // What it does **not** need is a second sweep of the map: the tile states, the flora-quote memo,
    // the patch subset and the coord index above are pure functions of ground and config, so they
    // are built once and read by every pass below.
    //
    // **The split is where the measurement put it, not where the section table suggests.** The
    // sections below are ~73% of `snapshot.build` at 80×52 and `forage_patches` alone is ~52%, so
    // hoisting more of the world-level work would buy a fraction of what sharing the *patch rows*
    // does — which is why `WildRowMemo` exists one loop down rather than a world/viewer split of the
    // whole capture. See `.claude/rules/core_sim/turn-profiling.md` → "One frame per seat".
    //
    // The frames are collected and handed off **after** the loop so `snapshot.build` measures
    // building: a handoff can block on the publisher's bounded queue, and a block folded into the
    // build label would read as capture getting slower with the seat count.
    let mut captures: Vec<(FactionId, WorldSnapshot)> = Vec::new();
    let capture_list = audiences.capture_list(viewer_faction.0);
    // ⛔ **THE LAST PASS TAKES THE SHARED SECTIONS; THE ONES BEFORE IT COPY THEM.** A frame owns its
    // rows (the wire type is an owned `Vec`), so a shared section has to be copied into all but one
    // of them — and which one gets the original is free to choose. Choosing the last makes the
    // **single-audience** capture move `tile_states` into its frame exactly as it did before seats
    // existed, so the shipped single-player turn pays nothing at all for the loop around it.
    let mut passes_left = capture_list.len();
    // **The rows a patch publishes to every viewer alike**, derived by the first pass and cloned by
    // the rest — and, inside it, the two membership indices over EVERY faction's bands that decide which
    // rows those are. `None` with a single audience, which is what keeps a single-player turn paying
    // for none of it (see [`crate::snapshot::subsistence::WildRowMemo`]).
    let mut wild_rows = (capture_list.len() > 1).then(|| {
        crate::snapshot::subsistence::WildRowMemo::new(
            crate::snapshot::subsistence::resolve_queued_build_sources(
                populations
                    .iter()
                    .filter_map(|(_, _, allocation, ..)| allocation),
            ),
            crate::snapshot::subsistence::resolve_worked_sources(
                populations
                    .iter()
                    .filter_map(|(_, _, allocation, ..)| allocation),
            ),
        )
    });
    for viewer in capture_list.iter().copied() {
        passes_left -= 1;
        // The per-cohort readout: two walks of the population query (the coord index, then the states),
        // each of which derives travel/scout/expedition figures rather than copying them. Per cohort,
        // and the expedition-delivery forecast inside it is a forward sim per in-flight party.
        let populations_scope = crate::turn_profile::scope("snapshot.build.populations");
        let demographics_config = demographics.get();
        let wellbeing_config = wellbeing.get();
        let settlement_stage_config = settlement_stage.get();
        // The practice a leader emerges at, echoed per cohort (global config, the `band_work_range`
        // idiom). A hand-rolled capture world with no handle reads the builtin.
        let leadership_cfg = leadership_config.as_ref().map_or_else(
            crate::leadership_config::LeadershipConfig::builtin,
            |handle| handle.get(),
        );
        let leadership_threshold = leadership_cfg.practice_threshold as f32;
        // Global labor config today (identical for every band); the work-range ring is surfaced
        // per-band so the client reads it off the selected band (future-proof if bands diverge).
        let band_work_range = labor_config.band_work_range;
        // Expedition levers echoed per-cohort — same idiom as `band_work_range`: global config today,
        // surfaced per-band so the client reads them off the selected band. Populated for EVERY cohort
        // (the outfit UI lives on the resident-band panel, not on the expedition).
        let expedition_cfg = expedition.get();
        let logistics_cfg = logistics_config
            .as_deref()
            .map(|handle| handle.get())
            .unwrap_or_default();
        let supply_network_cfg = supply_network
            .as_deref()
            .map(|handle| handle.get())
            .unwrap_or_else(crate::supply_network_config::SupplyNetworkConfig::builtin);
        // **What a band's stores preserve** (#708) - one scene for the capture, asked per band, so the
        // runway and the hunt meal read the shelf lives the turn's rot used.
        let preservation_scene = crate::spoilage::PreservationScene {
            keeping: &demographics_config.keeping,
            ladder: &ladder_config,
            improvements: &tile_improvements,
            reach_tiles: supply_network_cfg.reach_tiles,
            grid: (tile_registry.width, config.map_topology.wrap_horizontal),
            cities: cities.as_deref(),
        };
        // **The stores open to people this turn** (#1077): the residents' camps decide which a band
        // owns or is near, and what a short band may fetch from them (`inStores`).
        let resident_camps: Vec<(BandId, FactionId, UVec2)> = populations
            .iter()
            .filter_map(|(_, cohort, _, _, expedition, band_id, ..)| {
                let band = band_id.copied()?;
                let at = tile_positions
                    .get(&cohort.current_tile.to_bits())
                    .copied()?;
                expedition.is_none().then_some((band, cohort.faction, at))
            })
            .collect();
        let open_stores = crate::fixed_store::open_stores_over(
            &preservation_scene,
            tribes.as_deref(),
            &resident_camps,
        );
        // **The baskets of the tiles that hold a patch**, for splitting a forage row's income by keeping
        // class (`band_spoilage::income_by_class`): the flora realisation off the tile, as the labor
        // arm reads it.
        let patch_compositions: HashMap<UVec2, Vec<crate::flora_config::FloraShare>> = patch_tiles
            .iter()
            .map(|tile| {
                (
                    tile.position,
                    crate::forage::tile_flora_composition(
                        &flora_config,
                        &labor_config.forage,
                        tile,
                        config.map_seed,
                    )
                    .into_owned(),
                )
            })
            .collect();
        // **How far a band's people walk** — the one `WalkReach` the culture morale term and
        // migration read, built here from the same levers so each band's published anchor reach
        // region is exactly the set of tiles that term would call near.
        let treaties_in_force = treaties.as_deref().unwrap_or(&crate::treaties::NO_TREATIES);
        let walk = crate::supply::WalkReach::for_people(
            wellbeing_config.migration.base_reach,
            &supply_network_cfg,
            &ladder_config,
            crate::routes::foreign_roads(diplomacy_config.as_deref(), &ladder_config),
            tile_registry.width,
            tile_registry.height,
            config.map_topology.wrap_horizontal,
        );
        // **Kin relay the reach** — the ONE relay search (`crate::belief_relay`) over every resident
        // band, in the order `simulate_population` hands it, struck on THIS frame's positions for the
        // relayed region each own band publishes. The hop count is not read off it: the frame
        // publishes the one the turn's term was priced from (`last_belief_relay_hops`).
        let (belief_relay, relay_index) = {
            let mut input: Vec<((u64, u64), Entity, crate::belief_relay::RelayBand)> = populations
                .iter()
                .filter(|(entity, ..)| resident_bands.contains(*entity))
                .filter_map(|(entity, cohort, _, _, _, band_id, _, _, _, _)| {
                    let standing = tile_positions
                        .get(&cohort.current_tile.to_bits())
                        .copied()?;
                    Some((
                        crate::belief_relay::relay_order_key(band_id.copied(), entity),
                        entity,
                        crate::belief_relay::RelayBand {
                            faction: cohort.faction,
                            standing,
                            anchor: cohort.belief_anchor,
                        },
                    ))
                })
                .collect();
            input.sort_by_key(|(key, _, _)| *key);
            let bands: Vec<crate::belief_relay::RelayBand> =
                input.iter().map(|(_, _, band)| *band).collect();
            let index: HashMap<Entity, usize> = input
                .iter()
                .enumerate()
                .map(|(index, (_, entity, _))| (*entity, index))
                .collect();
            (
                crate::belief_relay::resolve_belief_relay(&bands, &walk, &roads, treaties_in_force),
                index,
            )
        };
        let fauna_config = fauna.get();
        // **The minimal TOE levers**, resolved once for every cohort: the kit table plus the two
        // *equipped* tiers that live outside `equipment.json` (one home per fact) — the bare-handed
        // `person` profile and `labor_config`'s kitted haul rate. What varies per band is only its
        // `BandEquipment` wear, which `population_state` resolves against these.
        // **The pack as the VIEWER's people carry it** (#799, travois). Only the viewer's own bands
        // get full rows (a foreign band's row is redacted above this), so one faction's resolved
        // config serves every row builder — capacity, the long-move forecast, the shipment cap and
        // the `carryPerWorker` echo all read the same number the turn's shed does.
        let viewer_carry = expedition_cfg
            .carry
            .for_faction(crate::intensification::knows(
                &discovery_progress,
                viewer,
                crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
                ladder_config.knowledge.completion_threshold,
            ));
        let equipment_config = equipment.get();
        let combat_config = combat.get();
        let kit_levers = crate::snapshot::population::BandKitLevers {
            config: &equipment_config,
            person_intrinsic: creatures.get().person(),
            carry: &viewer_carry,
            baseline_gather_rate: labor_config.forage.per_worker_biomass_capacity,
            equipped_vantage_range: labor_config.scout.vantage_range as f32,
            scouting_range_max: labor_config.scout.range_past_local_max,
            // The detached party's *equipped* observation radius, beside the posted vantage's — the
            // second axis the one wayfinding item lifts.
            equipped_expedition_sight_range: expedition_cfg.observe_sight_range as f32,
            battle: &combat_config.battle,
            tuning: combat_config.tuning(),
        };
        // **The crafting readout's config half, resolved ONCE for the capture.** `craftOffers` is
        // bands × recipes, and everything that is a function of the recipe alone — its group, its bench
        // material, the tool that bounds it, the material's own word — is a constant across that
        // product. Hoisting it is what keeps the per-band pass to the band's own three questions.
        let materials_config = materials.get();
        let recipes_config = recipes.get();
        let craft_offer_plans = crate::snapshot::crafting::plan_craft_offers(
            &recipes_config,
            &equipment_config,
            &materials_config,
        );
        let knowledge_threshold = ladder_config.knowledge.completion_threshold;
        // **Per FACTION, not per band** — every band of a faction knows the same crafts, so a per-band
        // resolution would be one discovery-ledger walk per band for one answer.
        let known_crafts_by_faction: std::collections::HashMap<
            crate::orders::FactionId,
            std::collections::BTreeMap<String, bool>,
        > = populations
            .iter()
            .map(|(_, cohort, _, _, _, _, _, _, _, _)| cohort.faction)
            .collect::<std::collections::BTreeSet<_>>()
            .into_iter()
            .map(|faction| {
                (
                    faction,
                    crate::snapshot::crafting::known_crafts(
                        &materials_config,
                        &discovery_progress,
                        faction,
                        knowledge_threshold,
                    ),
                )
            })
            .collect();
        // **A faction with no ledger row knows nothing**, which is the opening state of every campaign:
        // none of the three crafts ships known. An empty map is that answer, and it is a `static` rather
        // than a per-band allocation because the fallback is taken on the first turn of every game.
        static NO_CRAFTS_KNOWN: std::sync::LazyLock<std::collections::BTreeMap<String, bool>> =
            std::sync::LazyLock::new(std::collections::BTreeMap::new);
        let expedition_levers = ExpeditionLevers {
            // **The config, not a resolved number.** Shipment carry has two rules resolved off it —
            // the per-worker echo the outfit UI multiplies, and a live party's own cap — and the row
            // builder runs both, so a term that scales with the party rather than with a worker cannot
            // slip past one of them.
            carry: &viewer_carry,
            materials: &materials_config,
            carry_fodder_weight: expedition_cfg.carry.fodder_carry_weight,
            // **The EQUIPPED reference rate, resolved through the item table's default tier** — an
            // outfitting lever is quoted for a party that leaves kitted, and `labor_config`'s key is the
            // sledless baseline now.
            hunt_per_worker_provisions: hunt_per_worker_provisions(
                viewer_carry.equipped_reference_lift(&equipment_config),
                &fauna_config,
            ),
            finish_forecast_horizon_turns: labor_config.finish_forecast_horizon_turns,
            settle_min_founding_workers: expedition_cfg.settle.min_founding_workers,
            settle_parent_min_workers: expedition_cfg.settle.parent_min_workers,
            move_ferry_reach_tiles: crate::carry::move_ferry_reach_tiles(&supply_network_cfg),
            comm_range_tiles: expedition_cfg.effective_comm_range(),
        };
        // **EVERY OPEN OUTFITTING WINDOW**, resolved once — a take's cap is a fact about its PARENT's
        // ledger, so this is a lookup rather than a per-band walk. Empty on every turn after the windows
        // shut, which is almost every frame.
        let loadout_windows = starting_loadout
            .as_deref()
            .map(|windows| {
                crate::snapshot::population::band_loadout_windows(
                    windows,
                    work_kit_wants.as_deref(),
                    &equipment_config,
                    &viewer_carry,
                    populations.iter().filter_map(
                        |(entity, cohort, _, _, _, band_id, _, equipment, _, _)| {
                            band_id.map(|band| (entity, *band, equipment, cohort))
                        },
                    ),
                    populations.iter().filter_map(
                        |(_, cohort, _, _, expedition, _, _, _, _, _)| {
                            expedition.map(|expedition| (expedition.home_band, cohort))
                        },
                    ),
                )
            })
            .unwrap_or_default();
        // ⛔ **WIRE-LEVEL FOG FOR PEOPLE — the SAME seam the herd list uses.**
        //
        // `HerdSnapshotInputs::herd_is_visible` asks `VisibilityLedger::is_visible(viewer, x, y)` and
        // short-circuits on `fog_enabled`; this asks the identical question, so there is one notion of
        // *"the viewer can see this"* rather than a second one free to drift from it. `Active`, not
        // `Discovered`, for the herd list's reason: ground you saw two hundred turns ago says nothing
        // about where a band is camped today, and a band wanders.
        //
        // **Fails CLOSED.** A band whose tile does not resolve to a position, and an absent faction map
        // (before the first `calculate_visibility`, or the turn after a rollback clears the ledger),
        // both read as not-visible — matching `visibility_raster_from_ledger`, which emits an
        // all-unexplored raster in the same state.
        let foreign_band_is_visible = |position: Option<UVec2>| -> bool {
            visibility_ledger.is_in_sight(config.fog_enabled, viewer, position)
        };
        // **Every live band's name, by id** — a crossing names its counterparty off this, and a
        // shipment's counterparty may be a band the viewer holds no row for.
        let band_names: crate::snapshot::population::BandNameLookup = populations
            .iter()
            .filter_map(|(_, _, _, _, _, band_id, band_name, _, _, _)| {
                Some((
                    *band_id?,
                    band_name.map(|name| name.0.clone()).unwrap_or_default(),
                ))
            })
            .collect();
        // **Every live band's head-count, by id** -- the order a tribe's members are listed in.
        let band_sizes: crate::snapshot::population::BandSizeLookup = populations
            .iter()
            .filter_map(|(_, cohort, _, _, _, band_id, ..)| Some((*band_id?, cohort.size)))
            .collect();
        // **Every live band with a leader of its own**, for a tribe pair row's `partnerHasLeader`.
        let band_leaders: crate::snapshot::population::BandLeaderLookup = populations
            .iter()
            .filter_map(|(_, _, _, _, _, band_id, _, _, _, leadership)| {
                let has_leader = leadership.is_some_and(|l| l.leader.is_some());
                band_id.copied().filter(|_| has_leader)
            })
            .collect();
        // **When each live band's holder took its post**, for the leader rows.
        let band_post_turns: std::collections::HashMap<BandId, u64> = populations
            .iter()
            .filter_map(|(_, _, _, _, _, band_id, _, _, _, leadership)| {
                Some((*band_id?, leadership?.leader.as_ref()?.since_turn))
            })
            .collect();
        // **The ground under a tile**, for an `extract` row's crew curve (`usefulCutters`).
        let ground_of = |pos: UVec2| {
            tile_registry
                .index(pos.x, pos.y)
                .and_then(|entity| tiles.get(entity).ok())
                .map(|(_, tile, _)| tile.clone())
        };
        // **A tile's gathering season**, off the sweep's own map — what a forage row's take-kit claim
        // is planned at, exactly as the turn reads it ([`crate::take_claims`]).
        let season_of = |pos: UVec2| {
            seasonal_weights
                .get(&pos)
                .map_or(crate::forage::NO_FORAGE_SEASON, |weight| {
                    weight.max(crate::forage::NO_FORAGE_SEASON)
                })
        };
        // **What each of the viewer's camps fields**: the soldiers standing there wherever their home
        // is, armed from their home shelves (`battle::garrison`), the army the Warrior card previews.
        let garrisons: std::collections::BTreeMap<BandId, crate::battle::garrison::Force> = {
            {
                let oob = order_of_battle.as_deref();
                let mut homes = crate::battle::garrison::Homes::default();
                let mut shelves: std::collections::BTreeMap<
                    BandId,
                    Vec<crate::battle::muster::Weapon>,
                > = std::collections::BTreeMap::new();
                for (_, cohort, allocation, _, expedition, band_id, _, gear, ..) in
                    populations.iter()
                {
                    let (Some(id), Some(allocation)) = (band_id, allocation) else {
                        continue;
                    };
                    if cohort.faction != viewer || expedition.is_some() {
                        continue;
                    }
                    let row = allocation.workers_on(&crate::components::LaborTarget::Warrior);
                    let soldiers = oob.map_or(row, |tree| tree.soldier_row(*id, row));
                    homes.push(*id, row, cohort.fighting_warriors(soldiers));
                    if let Some(gear) = gear {
                        shelves.insert(
                            *id,
                            crate::battle::camp_weapons(&equipment_config, gear, allocation),
                        );
                    }
                }
                let deployed = crate::battle::garrison::deployment(oob, &homes);
                let shelf = |band: BandId| shelves.get(&band).cloned().unwrap_or_default();
                homes
                    .row
                    .keys()
                    .map(|id| {
                        (
                            *id,
                            crate::battle::garrison::force_at(*id, &deployed, &shelf),
                        )
                    })
                    .collect()
            }
        };
        // What each people knows of the ground its work parties walk, and each band's own pace.
        let movement_levers = movement.get();
        let walk_grounds: std::collections::BTreeMap<FactionId, _> = populations
            .iter()
            .map(|(_, cohort, ..)| cohort.faction)
            .collect::<std::collections::BTreeSet<_>>()
            .into_iter()
            .map(|faction| {
                let class = crate::travel::Traveller::WorkParty.class();
                (faction, travel.ground(faction, class))
            })
            .collect();
        let mut population_states: Vec<PopulationCohortState> = populations
            .iter()
            .filter_map(
                |(
                    entity,
                    cohort,
                    allocation,
                    travel,
                    expedition,
                    band_id,
                    band_name,
                    equipment,
                    bench,
                    leadership,
                )| {
                    let current_pos = tile_positions.get(&cohort.current_tile.to_bits()).copied();
                    // ⛔ **THE THREE TIERS — resolved FIRST, so nothing below it is even computed for a
                    // band the viewer is not entitled to.** See
                    // [`crate::snapshot::population::redacted_population_state`].
                    //
                    //   1. **your own band** — the full row, unchanged;
                    //   2. **a foreign band standing where you can see** — a redacted row, because the
                    //      client colours foreign markers by faction and draws them, so the row has to
                    //      exist;
                    //   3. **a foreign band anywhere else** — no row at all.
                    //
                    // **`fog_enabled` moves the line between 2 and 3 and NEVER between 1 and 2.** Fog
                    // decides what you can *see*; it is not an entitlement switch, so turning it off
                    // reveals where the rival's camps are and still says nothing about their insides.
                    if cohort.faction != viewer {
                        if !foreign_band_is_visible(current_pos) {
                            return None;
                        }
                        // A foreign army on the march, or a recon party following one, is published
                        // as its `ArmySection.sighted` entry, never as a band row a client would draw
                        // as a camp.
                        if expedition.is_some_and(|party| {
                            matches!(
                                party.mission,
                                crate::components::ExpeditionMission::Attack { .. }
                            ) || party.scout_pack.follow.is_some()
                        }) {
                            return None;
                        }
                        return Some(crate::snapshot::population::redacted_population_state(
                            entity,
                            band_id,
                            band_name,
                            cohort,
                            current_pos,
                            &settlement_stage_config,
                        ));
                    }
                    // A band is "traveling" while a `move_band` order is still en route to its target.
                    let is_traveling = travel
                        .map(|t| current_pos.map(|p| p != t.target).unwrap_or(true))
                        .unwrap_or(false);
                    // The `BandTravel` destination (for the client's target-hex display); `None` → 0,0.
                    let travel_target = travel.map(|t| t.target);
                    // Derived, never checkpointed: a road built, an anchor moved or a kin band
                    // walked off is re-read here on the next capture and rides that frame's delta.
                    let belief_reach: Vec<UVec2> = cohort
                        .belief_anchor
                        .map(|anchor| {
                            walk.belief_region(&roads, cohort.faction, treaties_in_force, anchor)
                        })
                        .unwrap_or_default();
                    // The relayed REGION is "where could this band walk NOW and be tied in", so it
                    // is struck on the frame's positions; the hop count is the turn's own reading
                    // off the cohort, never recounted here.
                    let belief_relay_region: Vec<UVec2> = match relay_index.get(&entity) {
                        Some(&index) if cohort.belief_anchor.is_some() => {
                            let direct: std::collections::BTreeSet<(u32, u32)> =
                                belief_reach.iter().map(|tile| (tile.y, tile.x)).collect();
                            let region: std::collections::BTreeSet<(u32, u32)> = belief_relay
                                .relayers_without(index, &walk, &roads, treaties_in_force)
                                .into_iter()
                                .flat_map(|relayer| {
                                    walk.region_around(
                                        &roads,
                                        crate::routes::Walker::new(
                                            cohort.faction,
                                            treaties_in_force,
                                        ),
                                        relayer,
                                    )
                                })
                                .map(|tile| (tile.y, tile.x))
                                .filter(|key| !direct.contains(key))
                                .collect();
                            region.into_iter().map(|(y, x)| UVec2::new(x, y)).collect()
                        }
                        _ => Vec::new(),
                    };
                    // The band's own culture layer and the pull its last reconcile applied.
                    let band_owner = band_id.map(|id| crate::culture::CultureOwner::from_band(*id));
                    let culture_traits: Vec<f32> = band_owner
                        .and_then(|owner| culture.band_layer_by_owner(owner))
                        .map(|layer| layer.traits.values().iter().map(|v| v.to_f32()).collect())
                        .unwrap_or_default();
                    let culture_ancestor_pull: Vec<f32> = band_owner
                        .and_then(|owner| culture.applied_band_pull(owner))
                        .map(|pull| pull.iter().map(|v| v.to_f32()).collect())
                        .unwrap_or_default();
                    // The formed tribe is published to every member, chiefless ones included.
                    let tribe_membership = expedition
                        .is_none()
                        .then(|| {
                            band_id.zip(tribes.as_deref()).and_then(|(band, registry)| {
                                crate::snapshot::population::tribe_membership(
                                    registry,
                                    *band,
                                    &band_names,
                                    &band_sizes,
                                    settlement_stages.as_deref(),
                                    tribe_proposals.as_deref(),
                                    &leadership_cfg,
                                    cities.as_deref(),
                                    tick.0,
                                )
                            })
                        })
                        .flatten();
                    // The city the band is a ward of, and the join clock of one that is not.
                    let (city, city_join) = if expedition.is_none() {
                        band_id
                            .zip(cities.as_deref())
                            .map(|(band, registry)| {
                                let join = crate::snapshot::population::city_join_reading(
                                    registry,
                                    *band,
                                    leadership_cfg.city_join_offer_turns,
                                    leadership_cfg.city_join_offer_turns
                                        + leadership_cfg.city_join_auto_turns,
                                );
                                (
                                    crate::snapshot::population::city_membership(
                                        registry,
                                        *band,
                                        &band_names,
                                        leadership_cfg.city_decay_grace_turns,
                                    ),
                                    join,
                                )
                            })
                            .unwrap_or((None, None))
                    } else {
                        (None, None)
                    };
                    // The builds this band's tribe levies it for (the staffing plan's own reading).
                    let levied = band_id
                        .zip(tribes.as_deref())
                        .map(|(band, registry)| {
                            crate::tribe_levy::band_levied_builds(registry, &ladder_config, *band)
                        })
                        .unwrap_or_default();
                    // Reach: only an own band row (a party carries its home band's id and
                    // leadership, so it is excluded), the defaults otherwise.
                    let reach = if expedition.is_none() {
                        crate::snapshot::population::reach_readout(
                            &leadership_cfg,
                            leadership.is_some_and(|l| l.leader.is_some()),
                            cohort.size,
                            tribe_membership.as_ref().map(|t| t.member_count),
                            leadership
                                .and_then(|l| {
                                    l.work_help.get(&crate::leaders::LeaderSpecialty::Civic)
                                })
                                .map_or(0.0, |help| help.from_band_leader),
                            leadership
                                .and_then(|l| {
                                    l.work_help.get(&crate::leaders::LeaderSpecialty::Civic)
                                })
                                .map_or(0.0, |help| help.from_tribe_leader),
                        )
                    } else {
                        crate::snapshot::population::ReachReadout::default()
                    };
                    let belief_anchor_weight = cohort.belief_anchor.map_or(0.0, |anchor| {
                        wellbeing_config.culture.anchor_weight(belief.get(anchor))
                    });
                    let held_now = preservation_scene.held_by(band_id.copied());
                    let reachable_now = if expedition.is_none() {
                        crate::fixed_store::reachable_stores(
                            &preservation_scene,
                            band_id.copied(),
                            cohort.faction,
                            current_pos,
                        )
                    } else {
                        crate::fixed_store::ReachableStores::none()
                    };
                    // **The band's spoilage forecast and what storage would save** — own resident
                    // bands only; a party's pack is not a larder.
                    let band_weather = band_id
                        .zip(goods_weather.as_deref())
                        .map(|(band, weather)| weather.lines_of(*band).clone())
                        .unwrap_or_default();
                    let shelter_terms = crate::weathering::ShelterTerms {
                        equipment: &equipment_config,
                        materials: &materials_config,
                        weathering: &logistics_cfg.weathering,
                        item_weight: expedition_cfg.carry.item_carry_weight,
                    };
                    let spoilage = match (expedition.is_none(), allocation) {
                        (true, Some(allocation)) => crate::band_spoilage::band_spoilage_of(
                            &crate::band_spoilage::BandSpoilInputs {
                                cohort,
                                allocation,
                                band: band_id.copied(),
                                at: current_pos,
                                demographics: &demographics_config,
                                fauna: &fauna_config,
                                flora: &flora_config,
                                labor: &labor_config,
                                herds: &herd_registry,
                                forage: &forage_registry,
                                composition: &|tile| patch_compositions.get(&tile).cloned(),
                                ladder: &ladder_config,
                                improvements: &tile_improvements,
                                held: &held_now,
                                stores: &reachable_now,
                                has_leader: leadership.is_some_and(|l| l.leader.is_some()),
                                weather: &band_weather,
                                shelter: &shelter_terms,
                                knows: &|id| {
                                    crate::intensification::knows(
                                        &discovery_progress,
                                        cohort.faction,
                                        id,
                                        ladder_config.knowledge.completion_threshold,
                                    )
                                },
                            },
                        ),
                        _ => crate::band_spoilage::BandSpoilage::default(),
                    };
                    // **The chief's build proposal** (own resident bands only, like the spoilage beside it).
                    let chief_proposals: Vec<_> = match (expedition.is_none(), band_id) {
                        (true, Some(band)) => chief_proposals
                            .as_deref()
                            .map(|book| book.published(*band))
                            .unwrap_or_default(),
                        _ => Vec::new(),
                    };
                    let camp_orders = match (expedition.is_none(), band_id) {
                        (true, Some(band)) => Some(order_of_battle.as_deref().map_or_else(
                            || crate::army::UnitOrders::opening(&combat_config.battle),
                            |oob| oob.camp_orders(*band, &combat_config.battle),
                        )),
                        _ => None,
                    };
                    let levy_government = match (expedition.is_none(), band_id) {
                        (true, Some(band)) => order_of_battle
                            .as_deref()
                            .and_then(|oob| oob.levy_government(*band))
                            .unwrap_or_default()
                            .to_string(),
                        _ => String::new(),
                    };
                    let garrison = match (expedition.is_none(), band_id) {
                        (true, Some(band)) => garrisons.get(band).cloned(),
                        _ => None,
                    };
                    Some(population_state(PopulationStateInputs {
                        order_of_battle: order_of_battle.as_deref(),
                        camp_orders,
                        garrison,
                        levy_government,
                        chief_proposals,
                        spoilage,
                        belief_reach,
                        belief_anchor_weight,
                        belief_relay_region,
                        held_preservation: preservation_scene.held_by(band_id.copied()),
                        reachable_stores: if expedition.is_none() {
                            crate::fixed_store::reachable_stores(
                                &preservation_scene,
                                band_id.copied(),
                                cohort.faction,
                                current_pos,
                            )
                        } else {
                            crate::fixed_store::ReachableStores::none()
                        },
                        culture_traits,
                        culture_ancestor_pull,
                        culture_drift: band_owner
                            .and_then(|owner| culture.applied_contact_pull(owner))
                            .copied(),
                        culture_break_away_risk: band_owner
                            .is_some_and(|owner| culture.break_away_risk(owner)),
                        entity,
                        band_id,
                        band_name,
                        leadership,
                        leadership_threshold: leadership.map_or(leadership_threshold, |l| {
                            l.threshold(&leadership_cfg) as f32
                        }),
                        leader_banks: leadership.zip(band_id).map_or_else(Vec::new, |(l, band)| {
                            let lone_city_ward = cities
                                .as_deref()
                                .and_then(|cities| cities.city_of(*band))
                                .is_some_and(|city| city.tribe.is_none());
                            crate::leadership::bank_readings(
                                &leadership_cfg,
                                crate::leadership::BankPlace::Band { lone_city_ward },
                                |specialty| (l.practice_of(specialty), l.earned_of(specialty)),
                            )
                        }),
                        // Own bands with a leader only (a foreign row returned redacted above); a
                        // chiefless band and a party row, which carries its home band's id,
                        // publish the defaults.
                        tribe: expedition
                            .is_none()
                            .then(|| {
                                band_id.zip(tribes.as_deref()).and_then(|(band, registry)| {
                                    crate::snapshot::population::tribe_progress(
                                        registry,
                                        &leadership_cfg,
                                        *band,
                                        &band_names,
                                        &band_leaders,
                                    )
                                })
                            })
                            .flatten(),
                        tribe_membership,
                        city,
                        city_join,
                        levied,
                        settlement_stage: band_id
                            .zip(settlement_stages.as_deref())
                            .and_then(|(band, stages)| stages.of_band(*band)),
                        settlement_progress: if expedition.is_none() {
                            band_id
                                .zip(settlement_stages.as_deref())
                                .map(|(band, stages)| {
                                    let tribe = tribes
                                        .as_deref()
                                        .and_then(|registry| registry.tribe_of(*band))
                                        .map(|tribe| tribe.id);
                                    crate::snapshot::population::settlement_progress_view(
                                        stages.progress_of(*band, tribe),
                                        &settlement_stage_config,
                                        &ladder_config,
                                    )
                                })
                                .unwrap_or_default()
                        } else {
                            Default::default()
                        },
                        reach,
                        cohort,
                        allocation,
                        expedition,
                        current_position: current_pos,
                        is_traveling,
                        demographics: &demographics_config,
                        wellbeing: &wellbeing_config,
                        supply_membership: &supply_membership,
                        band_names: &band_names,
                        work_range: band_work_range,
                        pack_watch: crate::snapshot::population::PackWatch::of(
                            sighted_packs.as_deref(),
                            cohort.faction,
                            band_id.copied(),
                            current_pos,
                            fauna_config.predators.pursuit_radius,
                            config.grid_size.x,
                            config.map_topology.wrap_horizontal,
                        ),
                        expedition_levers: &expedition_levers,
                        move_pace: crate::movement::group_pace(
                            crate::movement::traveller_for(expedition),
                            &movement_levers,
                            &equipment_config,
                            expedition.and(equipment),
                            cohort.work_pool(),
                        ) as f32
                            / crate::travel::TRAVEL_UNITS_PER_HEX as f32,
                        settlement_stage_config: &settlement_stage_config,
                        travel_target,
                        equipment,
                        kit_levers: &kit_levers,
                        // The take model's roster and the fight's dials, for each hunt row's
                        // `hunt_useful_workers`.
                        hunt_crew_levers: &crate::snapshot::population::HuntCrewLevers {
                            fauna: &fauna_config,
                            combat: &combat_config,
                            // The bare carry rate a **corralled** row's collection curve is resolved
                            // against; a stalked row's kill curve never reads it.
                            carry: &viewer_carry,
                            ladder: &ladder_config,
                            drives_known: crate::intensification::knows(
                                &discovery_progress,
                                cohort.faction,
                                crate::roaming_skills::DRIVES_DISCOVERY_ID,
                                knowledge_threshold,
                            ),
                        },
                        bench,
                        // **This band's outfitting window**, or `None` when it has nothing to outfit.
                        loadout_window: band_id
                            .and_then(|band| loadout_windows.get(&band.0))
                            .cloned(),
                        // What this band's work would use of each item, as the pass last struck it.
                        work_kit_units: band_id
                            .zip(work_kit_hands.as_deref())
                            .map(|(band, hands)| hands.of(*band))
                            .unwrap_or_default(),
                        heart: band_id.and_then(|band| {
                            hearts.as_deref().and_then(|ledger| ledger.reading(*band))
                        }),
                        logistics: &logistics_cfg,
                        spares: if leadership.is_some_and(|l| l.leader.is_some()) {
                            band_id
                                .zip(logistics_state.as_deref())
                                .and_then(|(band, state)| state.benches.get(band))
                                .map(|brief| brief.spares.clone())
                                .unwrap_or_default()
                        } else {
                            Default::default()
                        },
                        requests: band_id
                            .zip(logistics_state.as_deref())
                            .and_then(|(band, state)| state.benches.get(band))
                            .cloned()
                            .unwrap_or_default(),
                        making_for: band_id
                            .zip(logistics_state.as_deref())
                            .map(|(band, state)| {
                                crate::logistics_pass::making_for(&state.benches, *band)
                            })
                            .unwrap_or_default(),
                        weather: band_id
                            .zip(goods_weather.as_deref())
                            .filter(|_| cohort.faction == viewer)
                            .map(|(band, weather)| weather.lines_of(*band).clone())
                            .unwrap_or_default(),
                        goods_weathering: band_id
                            .zip(goods_weather.as_deref())
                            .filter(|_| cohort.faction == viewer)
                            .map_or(0.0, |(band, weather)| weather.lost_weight_of(*band)),
                        cache_rooms: match (
                            expedition.is_none() && cohort.faction == viewer,
                            band_id,
                            tile_positions.get(&cohort.current_tile.to_bits()),
                        ) {
                            (true, Some(band), Some(at)) => crate::goods_cache::rooms_of(
                                &crate::fixed_store::owned_stores_in_reach(
                                    &preservation_scene,
                                    *band,
                                    cohort.faction,
                                    *at,
                                ),
                                preservation_scene.improvements,
                                &viewer_carry,
                                &materials_config,
                            ),
                            _ => Vec::new(),
                        },
                        in_stores: match (
                            expedition.is_none() && cohort.faction == viewer,
                            band_id,
                            tile_positions.get(&cohort.current_tile.to_bits()),
                        ) {
                            (true, Some(band), Some(at)) => {
                                let mut held: BTreeMap<String, f32> = BTreeMap::new();
                                for store in open_stores.iter().filter(|store| {
                                    crate::fixed_store::may_fetch_over(
                                        tribes.as_deref(),
                                        crate::fixed_store::StoreReach::of(&supply_network_cfg),
                                        preservation_scene.grid,
                                        store,
                                        *band,
                                        cohort.faction,
                                        *at,
                                    )
                                    .is_some()
                                }) {
                                    for (good, amount) in &store.held {
                                        *held.entry(good.clone()).or_default() += amount;
                                    }
                                }
                                held
                            }
                            _ => Default::default(),
                        },
                        open_stores: match (
                            expedition.is_none() && cohort.faction == viewer,
                            band_id,
                            tile_positions.get(&cohort.current_tile.to_bits()),
                        ) {
                            (true, Some(band), Some(at)) => crate::fixed_store::fetchable_over(
                                &open_stores,
                                tribes.as_deref(),
                                crate::fixed_store::StoreReach::of(&supply_network_cfg),
                                preservation_scene.grid,
                                *band,
                                cohort.faction,
                                *at,
                            )
                            .into_iter()
                            .map(|(_, store)| sim_schema::OpenStoreRefState {
                                x: store.tile.x,
                                y: store.tile.y,
                                branch: store.branch.as_str().to_string(),
                            })
                            .collect(),
                            _ => Vec::new(),
                        },
                        fetch_room: match (
                            expedition.is_none() && cohort.faction == viewer,
                            band_id.zip(logistics_state.as_deref()),
                        ) {
                            (true, Some((band, state))) => crate::logistics_pass::fetch_room(
                                cohort,
                                &state.queued,
                                *band,
                                &equipment_config,
                                &viewer_carry,
                                &materials_config,
                            ),
                            _ => 0.0,
                        },
                        queued_goods: if cohort.faction == viewer {
                            band_id
                                .zip(logistics_state.as_deref())
                                .map(|(band, state)| {
                                    crate::logistics_pass::queued_figures(&state.queued, *band)
                                })
                                .unwrap_or_default()
                        } else {
                            Default::default()
                        },
                        open_asks: if expedition.is_none()
                            && leadership.is_some_and(|l| l.leader.is_some())
                            && cohort.faction == viewer
                        {
                            band_id
                                .zip(logistics_state.as_deref())
                                .map(|(band, state)| {
                                    state
                                        .open_asks
                                        .get(&viewer)
                                        .into_iter()
                                        .flatten()
                                        .filter(|ask| ask.band == *band)
                                        .map(crate::logistics_pass::open_ask_state)
                                        .collect()
                                })
                                .unwrap_or_default()
                        } else {
                            Vec::new()
                        },
                        band_improvements: band_id
                            .map(|band| {
                                crate::snapshot::population::band_improvement_rows(
                                    tile_improvements.bands(),
                                    *band,
                                    allocation,
                                    viewer_faction.0,
                                    &ladder_config,
                                )
                            })
                            .unwrap_or_default(),
                        band_orders: allocation
                            .filter(|_| leadership.is_some_and(|l| l.leader.is_some()))
                            .map(|allocation| {
                                crate::snapshot::population::band_order_rows(
                                    allocation,
                                    &|kind| cohort.stores.material_total(kind).to_f32(),
                                    &crate::food_orders::OrderReadings::of(
                                        cohort,
                                        reachable_now.total().to_f32(),
                                    ),
                                )
                            })
                            .unwrap_or_default(),
                        culture_pressures: band_id
                            .zip(culture_pressure.as_deref())
                            .map(|(band, ledger)| {
                                crate::snapshot::population::culture_pressure_rows(
                                    ledger,
                                    *band,
                                    &joining_levers,
                                )
                            })
                            .unwrap_or_default(),
                        // **This band's faction decides which crafts are known**, so the memo is keyed
                        // per faction and resolved lazily — one entry per faction that owns a band,
                        // not one per band.
                        craft_inputs: &crate::snapshot::crafting::BandCraftInputs {
                            ladder: &ladder_config,
                            materials: &materials_config,
                            equipment: &equipment_config,
                            plans: &craft_offer_plans,
                            known_crafts: known_crafts_by_faction
                                .get(&cohort.faction)
                                .unwrap_or(&NO_CRAFTS_KNOWN),
                            recipes: &recipes_config,
                            // **The ladder's reference job**, resolved once per capture — an equipment
                            // life gauge quotes a build's wear in *gardens' worth*, not in bare work
                            // units, and the garden is the `plant:tended` rung's own `work_cost`.
                            reference_build_cost: ladder_config.reference_build_cost(),
                            // **The two equipped values the item table does not hold**, off the same
                            // levers the role cards resolve the wayfinding gear's reach from — so a
                            // craft offer's `makes` and a Scout card quote one number.
                            equipped_elsewhere: crate::snapshot::crafting::EquippedElsewhere {
                                scout_vantage_range: kit_levers.equipped_vantage_range,
                                expedition_sight_range: kit_levers.equipped_expedition_sight_range,
                            },
                        },
                        build_sources: &crate::snapshot::population::BuildSourceInputs {
                            forage: &forage_registry,
                            herds: &herd_registry,
                            roads: &roads,
                            tile_improvements: &tile_improvements,
                            deposits: &deposits,
                            extraction: &extraction_config,
                            labor: &labor_config,
                            materials: &materials_config,
                            ladder: &ladder_config,
                            ground_of: &ground_of,
                            season_of: &season_of,
                            map_seed: config.map_seed,
                            flora: &flora_config,
                            grid: (tile_registry.width, config.map_topology.wrap_horizontal),
                            walk_ground: walk_grounds.get(&cohort.faction).map(|ground| &**ground),
                        },
                    }))
                },
            )
            .collect();
        population_states.sort_unstable_by_key(|state| state.entity);
        drop(populations_scope);

        // Power nodes plus the grid-wide metrics aggregate. Per power node.
        let power_scope = crate::turn_profile::scope("snapshot.build.power");
        let mut power_states: Vec<PowerNodeState> = power_nodes
            .iter()
            .map(|(entity, node)| power_state(entity, node))
            .collect();
        power_states.sort_unstable_by_key(|state| state.entity);

        let power_metrics = power_metrics_from_grid(&power_grid);
        drop(power_scope);
        // The culture layer/tension lists, copied off `CultureManager`. Per culture layer, and the
        // local layers are one-per-owned-tile, so this one tracks the map.
        let culture_scope = crate::turn_profile::scope("snapshot.build.culture");
        let mut culture_layer_states: Vec<CultureLayerState> = Vec::new();
        if let Some(global_layer) = culture.global_layer() {
            culture_layer_states.push(culture_layer_state(global_layer));
        }
        for layer in culture.regional_layers() {
            culture_layer_states.push(culture_layer_state(layer));
        }
        for layer in culture.local_layers() {
            culture_layer_states.push(culture_layer_state(layer));
        }
        culture_layer_states.sort_unstable_by_key(|state| state.id);

        let mut culture_tension_states: Vec<CultureTensionState> = culture
            .active_tensions()
            .into_iter()
            .map(culture_tension_state)
            .collect();
        culture_tension_states.sort_unstable_by(|a, b| {
            (a.layer_id, a.kind as u8, a.timer).cmp(&(b.layer_id, b.kind as u8, b.timer))
        });

        drop(culture_scope);

        // Ledger-shaped readouts that walk a resource, not the world: the knowledge ledger's three
        // payload vectors, the generation registry, and the influential roster. Per ledger entry.
        let ledgers_scope = crate::turn_profile::scope("snapshot.build.ledgers");
        let KnowledgeSnapshotPayload {
            entries: knowledge_ledger_states,
            timeline: knowledge_timeline_states,
            metrics: knowledge_metrics_state,
        } = knowledge_ledger.snapshot_payload(viewer);

        let mut generation_states: Vec<GenerationState> =
            registry.profiles().iter().map(generation_state).collect();
        generation_states.sort_unstable_by_key(|state| state.id);

        let mut influencer_states: Vec<InfluentialIndividualState> = roster.states();
        influencer_states.sort_unstable_by_key(|state| state.id);
        drop(ledgers_scope);

        // The discovery ladder's four readouts plus its telemetry. Per catalogued discovery — a content
        // count, so it grows when the catalog does, never with the map.
        let discovery_scope = crate::turn_profile::scope("snapshot.build.discovery");
        let discovery_states = discovery_progress_entries(&discovery_progress, viewer);
        let great_discovery_definition_states = snapshot_definitions(&gds.registry);
        let great_discovery_states = snapshot_discoveries(&gds.ledger, viewer);
        let great_discovery_progress_states = snapshot_progress(&gds.readiness, viewer);
        let great_discovery_telemetry_state =
            snapshot_telemetry(&gds.ledger, &gds.readiness, viewer);
        drop(discovery_scope);

        // The contiguous full-grid raster block: terrain, sentiment, corruption, culture,
        // military, visibility. The moisture/elevation overlays are built further down (they need
        // state assembled in between), so they re-enter this same label there — hence `rasters` reports
        // two calls per capture.
        let raster_scope = crate::turn_profile::scope("snapshot.build.rasters");
        let terrain_overlay = terrain_overlay_from_tiles(&tile_states, config.grid_size);
        let sentiment_raster =
            sentiment_raster_from_populations(&tile_states, &population_states, config.grid_size);
        let corruption_raster = corruption_raster_from_simulation(CorruptionRasterInputs {
            tiles: &tile_states,
            populations: &population_states,
            power_nodes: &power_states,
            corruption_signals: CorruptionSignals {
                ledger: corruption_ledgers.ledger(),
                telemetry: &corruption_telemetry,
            },
            grid_size: config.grid_size,
            overlays: overlays_config.as_ref(),
        });
        let culture_raster = culture_raster_from_layers(
            &tile_states,
            culture.as_ref(),
            config.grid_size,
            overlays_config.as_ref(),
        );
        let military_raster = military_raster_from_state(
            &tile_states,
            &population_states,
            &power_states,
            config.grid_size,
            overlays_config.as_ref(),
        );
        let visibility_raster = visibility_raster_from_ledger(
            &visibility_ledger,
            viewer,
            config.grid_size,
            config.fog_enabled,
        );
        drop(raster_scope);

        // The four sentiment axes and their itemised driver lists — a derived attribution built by
        // walking the policy/incident/influencer sources and formatting a label per non-zero
        // contribution. Per (influencer + corruption exposure) × 4 axes, so it tracks roster size.
        let sentiment_scope = crate::turn_profile::scope("snapshot.build.sentiment");
        let policy_axes = axis_bias.policy_values();
        let incident_axes = axis_bias.incident_values();
        let influencer_axes = roster.sentiment_totals();
        let combined_axes = axis_bias.combined();

        let policy_raw = policy_axes.map(Scalar::raw);
        let incident_raw = incident_axes.map(Scalar::raw);
        let influencer_raw = influencer_axes.map(Scalar::raw);
        let combined_raw = combined_axes.map(Scalar::raw);

        let mut axis_drivers: [Vec<SentimentDriverState>; 4] = std::array::from_fn(|_| Vec::new());

        for idx in 0..4 {
            let value = policy_raw[idx];
            if value != 0 {
                axis_drivers[idx].push(SentimentDriverState {
                    category: SentimentDriverCategory::Policy,
                    label: format!("Policy Lever ({})", AXIS_NAMES[idx]),
                    value,
                    weight: Scalar::one().raw(),
                });
            }
        }

        let mut incident_driver_totals = [0i64; 4];
        for record in corruption_telemetry.exposures_this_turn.iter() {
            if record.trust_delta == 0 {
                continue;
            }
            let idx = 1usize;
            incident_driver_totals[idx] += record.trust_delta;
            axis_drivers[idx].push(SentimentDriverState {
                category: SentimentDriverCategory::Incident,
                label: format!(
                    "Corruption Exposure #{} ({:?})",
                    record.incident_id, record.subsystem
                ),
                value: record.trust_delta,
                weight: Scalar::one().raw(),
            });
        }

        for idx in 0..4 {
            let remainder = incident_raw[idx] - incident_driver_totals[idx];
            if remainder != 0 {
                axis_drivers[idx].push(SentimentDriverState {
                    category: SentimentDriverCategory::Incident,
                    label: format!("Incident Carryover ({})", AXIS_NAMES[idx]),
                    value: remainder,
                    weight: Scalar::one().raw(),
                });
            }
        }

        for state in &influencer_states {
            let contributions = [
                state.sentiment_knowledge,
                state.sentiment_trust,
                state.sentiment_equity,
                state.sentiment_agency,
            ];
            let label_base = influencer_label(state);
            let weight = influencer_driver_weight(state);
            for (idx, value) in contributions.iter().enumerate() {
                if *value == 0 {
                    continue;
                }
                axis_drivers[idx].push(SentimentDriverState {
                    category: SentimentDriverCategory::Influencer,
                    label: format!("{} · {}", label_base, AXIS_NAMES[idx]),
                    value: *value,
                    weight,
                });
            }
        }

        let mut drivers_iter = axis_drivers.into_iter();
        let knowledge_drivers = drivers_iter.next().unwrap_or_default();
        let trust_drivers = drivers_iter.next().unwrap_or_default();
        let equity_drivers = drivers_iter.next().unwrap_or_default();
        let agency_drivers = drivers_iter.next().unwrap_or_default();

        let sentiment_state = SentimentTelemetryState {
            knowledge: SentimentAxisTelemetry {
                policy: policy_raw[0],
                incidents: incident_raw[0],
                influencers: influencer_raw[0],
                total: combined_raw[0],
                drivers: knowledge_drivers,
            },
            trust: SentimentAxisTelemetry {
                policy: policy_raw[1],
                incidents: incident_raw[1],
                influencers: influencer_raw[1],
                total: combined_raw[1],
                drivers: trust_drivers,
            },
            equity: SentimentAxisTelemetry {
                policy: policy_raw[2],
                incidents: incident_raw[2],
                influencers: influencer_raw[2],
                total: combined_raw[2],
                drivers: equity_drivers,
            },
            agency: SentimentAxisTelemetry {
                policy: policy_raw[3],
                incidents: incident_raw[3],
                influencers: influencer_raw[3],
                total: combined_raw[3],
                drivers: agency_drivers,
            },
        };

        let axis_bias_state = axis_bias_state_from_resource(&axis_bias);
        drop(sentiment_scope);

        // The crisis heatmap + annotations, cloned wholesale out of the overlay resource. A full-map
        // `Vec` copy, so it belongs with the rasters in shape even though it is not built here.
        let crisis_scope = crate::turn_profile::scope("snapshot.build.crisis");
        let crisis_telemetry_state = crisis_telemetry_state_from_metrics(&metrics.crisis);
        let crisis_overlay_state = CrisisOverlayState {
            heatmap: crisis_overlay.raster.clone(),
            annotations: crisis_overlay.annotations.clone(),
        };
        drop(crisis_scope);

        // Counts, build id and campaign label. O(1).
        let header_scope = crate::turn_profile::scope("snapshot.build.header");
        let mut header = SnapshotHeader::new(
            tick.0,
            tile_states.len(),
            population_states.len(),
            power_states.len(),
            influencer_states.len(),
        );
        header.wrap_horizontal = config.map_topology.wrap_horizontal;
        header.server_build = crate::BUILD_ID.to_string();
        header.world_epoch = world_epoch.0;

        if let Some(label_res) = campaign_label.as_ref() {
            let label = label_res.as_ref();
            header.campaign_label = Some(label.to_snapshot());
        }

        // **The VIEWER's start.** `StartMarkerState` is a single `{x, y}` on the wire and stays one: a
        // frame is captured for one viewer, so the marker it carries is that viewer's own opening
        // ground. A world with one faction publishes exactly what it always has.
        let start_marker_state = start_location
            .position_for(viewer)
            .map(|pos| StartMarkerState { x: pos.x, y: pos.y });
        drop(header_scope);

        // Second entry into `snapshot.build.rasters` (see the block above) — the two remaining
        // full-grid overlays, which could not be built with the others.
        let raster_scope = crate::turn_profile::scope("snapshot.build.rasters");
        let moisture_overlay_state = moisture_overlay_from_resource(
            moisture.as_ref().map(|res| res.as_ref()),
            config.grid_size,
        );

        let elevation_overlay_state =
            elevation_overlay_from_field(elevation.as_ref(), config.grid_size);
        drop(raster_scope);
        // The remaining readouts, each a resource → wire-state conversion. Split into `herds`,
        // `forage_patches` and `readouts` because the first two are the ones with a world-sized
        // denominator (herds; forage patches ≈ food-bearing tiles) while the rest are per-faction or
        // per-content-item.
        let readouts_scope = crate::turn_profile::scope("snapshot.build.readouts");
        // The climate-band cut points ride the snapshot beside the other worldgen overlays
        // (`docs/plan_climate_authority.md` §8.3): the sim owns them, the client renders the band it is
        // told. A per-map constant read straight off the active `ClimateConfig`.
        // The lineage constants the breeding ceiling is measured in (issue #691), read straight off
        // the live demographics config so a client's split preview never restates them.
        let lineage_constants_state = {
            let lineage = &demographics_config.lineage;
            LineageConstantsState {
                people_per_line: u32::from(lineage.people_per_line.get()),
                free_breeding_at: lineage.free_breeding_at.get(),
            }
        };
        let climate_bands_state = ClimateBandsState {
            polar_max_temp: config.climate.polar_max_temp,
            boreal_max_temp: config.climate.boreal_max_temp,
            temperate_max_temp: config.climate.temperate_max_temp,
        };
        // The cold/heat mortality model the population system actually kills from (issue #614), read
        // straight off the live configs so the client states the survivable range the SIM enforces
        // rather than inferring one from the climate bands above — which are a different, unrelated set
        // of thresholds. Mirrors the cold block of `systems::population`.
        let temperature_survivability_state = TemperatureSurvivabilityState {
            cold_onset_temp: demographics_config.cold.onset_temp,
            cold_mortality_scale: demographics_config.cold.mortality_scale,
            cold_max_mortality: demographics_config.cold.max_mortality,
            heat_onset_temp: demographics_config.heat.onset_temp,
            heat_mortality_scale: demographics_config.heat.mortality_scale,
            heat_max_mortality: demographics_config.heat.max_mortality,
        };
        let campaign_profiles_state: Vec<_> = snapshot_profiles(&start_profiles)
            .into_iter()
            .map(|entry| entry.to_schema())
            .collect();
        // The client's DISPLAY herd list, fog-filtered for the viewer faction — the same ledger and the
        // same faction `visibility_raster` below is rendered from, so the two can never disagree about
        // whether a herd is on visible ground. The unfiltered sim record is the `HerdRegistry` itself,
        // which the checkpoint carries; the snapshot is the view only.
        //
        // Per herd, and derived rather than copied: each entry resolves distance/reach/visibility
        // against the viewer's fog before it is emitted.
        let herds_scope = crate::turn_profile::scope("snapshot.build.herds");
        // **The kit each herd's tables are priced at, resolved once PER SPECIES × SOURCE AXIS.** The
        // default is a pure function of quarry × roster × *is this herd penned*
        // (`fauna::herd_default_hunt_kit`), so resolving it per herd would re-score the same roster for
        // every herd of the same animal; each map is keyed by the display name the herd's own `species`
        // string carries. **Two maps rather than one**, because the axis is a property of the herd and
        // the species is a property of the roster: the range map answers every wild/pastoral herd and
        // the pen map answers a corralled one, so a lookup is still one probe.
        // A fresh ledger to price every kit against — a herd row describes the KIT, not any band's wear
        // on it, and the default itself is resolved at the fresh tier for the same reason.
        let quoted_wear = BandEquipment::start_stocked(&equipment_config);
        let quote_species = |species: &crate::fauna_config::SpeciesDef, corralled: bool| {
            let kit = crate::fauna::herd_default_hunt_kit(
                &equipment_config,
                kit_levers.person_intrinsic,
                species,
                corralled,
                kit_levers.carry,
            );
            (
                species.display_name.clone(),
                quoted_party_for(
                    &equipment_config,
                    &combat_config,
                    &kit,
                    &quoted_wear,
                    // **BOUNDED, against this species** — one party per herd is still one party,
                    // but it now knows what it is hunting, so a mass-bounded weapon is priced only
                    // where it can actually hold the animal. This is what a per-herd resolution
                    // buys that the single unbounded party could not express.
                    equipment_config.hunter_profile_against(
                        kit_levers.person_intrinsic,
                        &kit,
                        &quoted_wear,
                        species.body_mass,
                    ),
                ),
            )
        };
        let quoted_parties: HashMap<String, QuotedParty> = fauna_config
            .species
            .values()
            .map(|species| quote_species(species, HERD_ON_THE_RANGE))
            .collect();
        let penned_parties: HashMap<String, QuotedParty> = fauna_config
            .species
            .values()
            .map(|species| quote_species(species, HERD_IN_A_PEN))
            .collect();
        // **The fallback for a herd whose species the roster cannot resolve** — the hunt job's default,
        // resolved UNBOUNDED because there is no quarry to test a bound against. `EquipmentConfig::
        // validate` rejects a mass-bounded attack in that kit for exactly this reason, so the unbounded
        // resolution here cannot quote a weapon against animals it could not touch.
        let fallback_kit = equipment_config.default_kit(crate::equipment_config::KitJob::Hunt);
        let quoted_fallback = quoted_party_for(
            &equipment_config,
            &combat_config,
            &fallback_kit,
            &quoted_wear,
            equipment_config.hunter_profile_unbounded(
                kit_levers.person_intrinsic,
                &fallback_kit,
                &quoted_wear,
            ),
        );
        // **WHICH SOURCES THE VIEWER HAS QUEUED**, resolved once for both source tables. It is read
        // off the bands' **queues**, not off the patch/herd scratch beside it: an entry queued since
        // the last turn is answered by a recapture in the same dispatch, so a turn-written field
        // would show it a whole turn late.
        //
        // ⛔ **THE VIEWER'S OWN BANDS, AND THAT IS WHAT MAKES BOTH INDICES A BOUNDARY.** They key purely
        // by tile and herd id, so an unfiltered walk resolved *every* faction's queue onto the shared
        // source tables — a rival mid-build on ground the viewer has never walked published
        // `isField: false, fieldProgress: 0` beside their kit id, their finish date and their queue
        // position. The improvement standing on a tile follows the **ground** and is legible where the
        // viewer has explored; who is raising it, with what, and where it sits in their line is the
        // **builder's** internal state, the same category as the larder and bench a foreign band's row
        // already withholds. Their membership is also what the two source tables gate the stamped
        // scratch on, so this filter is the single seam behind both readings
        // (`factions.md` → "The improvement follows the ground; the BUILDER'S state follows the
        // builder").
        let build_kit_ids = crate::snapshot::subsistence::resolve_queued_build_sources(
            populations
                .iter()
                .filter(|(_, cohort, ..)| cohort.faction == viewer)
                .filter_map(|(_, _, allocation, ..)| allocation),
        );
        // **WHICH SOURCES THE VIEWER'S BANDS WORK**, the second membership, on the same rule one
        // account over: a row is a property of the band, so it is read off the rows rather than off
        // the patch/herd scratch, and a row staffed since the last turn is answered by a recapture in
        // the same dispatch. **Filtered to the viewer's bands** on the rule above.
        let upkeep_kit_ids = crate::snapshot::subsistence::resolve_worked_sources(
            populations
                .iter()
                .filter(|(_, cohort, ..)| cohort.faction == viewer)
                .filter_map(|(_, _, allocation, ..)| allocation),
        );
        // **Every faction's camps** (the tiles its resident bands stand on) - what a pastoral herd's
        // `K` is struck over, the same list `advance_herds` steers `drift_to_owner` by.
        let mut owner_camps: std::collections::BTreeMap<FactionId, Vec<UVec2>> =
            std::collections::BTreeMap::new();
        for (entity, cohort, ..) in populations.iter() {
            if !resident_bands.contains(entity) {
                continue;
            }
            if let Some(position) = tile_positions.get(&cohort.current_tile.to_bits()) {
                owner_camps
                    .entry(cohort.faction)
                    .or_default()
                    .push(*position);
            }
        }
        // **Each herd's keeping band's camp**, the same map `advance_herds` steers by.
        let keeper_camps = crate::fauna::keeper_camp_tiles(populations.iter().filter_map(
            |(entity, cohort, allocation, _, _, band_id, ..)| {
                if !resident_bands.contains(entity) {
                    return None;
                }
                let position = tile_positions.get(&cohort.current_tile.to_bits())?;
                Some((*band_id?, cohort.faction, *position, allocation?))
            },
        ));
        let herd_states = herd_snapshot_entries(HerdSnapshotInputs {
            current_turn: tick.0,
            telemetry: &herds,
            registry: &herd_registry,
            fauna: &fauna_config,
            ladder: &ladder_config,
            // **The EQUIPPED reference haul rate, off the item table's default tier** — a herd row has
            // no band to resolve a sled tier against, and `labor_config`'s key is the sledless baseline
            // since the carries moved onto their tiers.
            equipped_haul_rate: viewer_carry.equipped_reference_lift(&equipment_config),
            grid_size: config.grid_size,
            wrap_horizontal: config.map_topology.wrap_horizontal,
            // **The graze layer the destination-capacity quote is struck over** — the same registry the
            // live `K` is summed from, so the two are one seam at two standings.
            graze: &graze_registry,
            owner_camps: &owner_camps,
            keeper_camps: &keeper_camps,
            visibility: &visibility_ledger,
            viewer,
            herd_lore_known: crate::intensification::knows(
                &discovery_progress,
                viewer,
                crate::roaming_skills::HERD_LORE_DISCOVERY_ID,
                knowledge_threshold,
            ),
            fog_enabled: config.fog_enabled,
            // **THIS QUARRY'S own default kit, deliberately** — the herd row is a fact about the herd
            // and has no band to ask, but it can ask the *animal*, so each species' row is quoted at
            // the kit its compose sheet opens on and **publishes which**. A fresh kit
            // (`BandEquipment::start_stocked`), because the row describes the kit rather than
            // any band's wear on it.
            //
            // **This prices the per-worker YIELD row only.** The two pre-launch estimate tables that
            // used to be quoted here are gone — `crate::forecast_query` answers them per band, per kit,
            // per exact party and floor, on demand — and with them went the sled tier only they read
            // and `range_sigmas`.
            parties: &quoted_parties,
            penned_parties: &penned_parties,
            fallback_party: &quoted_fallback,
            build_kits: &build_kit_ids,
            upkeep_kits: &upkeep_kit_ids,
            sighted_packs: sighted_packs.as_deref(),
        });
        drop(herds_scope);
        let faction_inventory_state = snapshot_faction_inventory(&faction_inventory, viewer);
        let sedentarization_state =
            snapshot_sedentarization(&sedentarization, books.as_deref(), viewer);
        let discovered_sites_state =
            snapshot_discovered_sites(&discovered_sites, &sites_config, viewer);
        // **Faction is a property of the ENDPOINT** — resolved here, once, so the connection ledger
        // itself never carries one. An edge whose observer band is gone resolves to nothing and is
        // filtered out rather than published against a guessed faction.
        let band_factions: HashMap<BandId, FactionId> = populations
            .iter()
            .filter_map(|(_, cohort, _, _, _, band_id, _, _, _, _)| {
                band_id.map(|band| (*band, cohort.faction))
            })
            .collect();
        let connections_state =
            crate::snapshot::connections::connection_states(&connections, &band_factions, viewer);
        // **What the viewer's people is learning by contact** — the knowledge rider's own rule,
        // evaluated here off the same checkpointed inputs the turn system reads, so a loaded world's
        // first frame carries it with no derived resource to go missing
        // (`crate::knowledge_contact` → "One rule, two callers").
        let contact_lessons_state = crate::snapshot::knowledge::contact_lesson_states(
            &crate::snapshot::knowledge::ContactLessonInputs {
                bands: populations
                    .iter()
                    .filter_map(|(_, cohort, _, _, _, band_id, _, _, _, _)| {
                        band_id.map(|band| crate::knowledge_contact::ContactBand {
                            band: *band,
                            faction: cohort.faction,
                            tile: tiles
                                .get(cohort.current_tile)
                                .ok()
                                .map(|(_, tile, _)| tile.position),
                        })
                    })
                    .collect(),
                landings: populations
                    .iter()
                    .flat_map(|(_, cohort, _, _, _, band_id, _, _, _, _)| {
                        band_id.into_iter().flat_map(|band| {
                            crate::knowledge_contact::trade_landings(
                                *band,
                                &cohort.last_turn_transfer_crossings,
                            )
                        })
                    })
                    .collect(),
                connections: &connections,
                roads: &roads,
                progress: &discovery_progress,
                tags: knowledge_tags
                    .as_deref()
                    .map(|handle| handle.get())
                    .unwrap_or_else(crate::start_profile::StartProfileKnowledgeTags::builtin),
                knowledge: &ladder_config.knowledge,
                config: knowledge_contact
                    .as_deref()
                    .map(|handle| handle.get())
                    .unwrap_or_else(
                        crate::knowledge_contact_config::KnowledgeContactConfig::builtin,
                    ),
            },
            viewer,
        );
        // **THE ROADS THE VIEWER HAS EXPLORED** — fog-gated on `Discovered` rather than the herd list's
        // `Active`, because a road does not wander off. See `snapshot::routes::route_states`.
        let route_states = crate::snapshot::routes::route_states(
            &roads,
            &visibility_ledger,
            viewer,
            config.fog_enabled,
            &ladder_config,
            &build_kit_ids,
            |pos| {
                tile_registry
                    .index(pos.x, pos.y)
                    .and_then(|entity| tiles.get(entity).ok())
                    .map(|(_, tile, _)| tile.terrain)
            },
        );
        // **THE PENDING DEALINGS THE VIEWER IS PARTY TO** — addressed to their people or sent by
        // them; another pair's dealings are theirs to know.
        let party_terms: HashMap<BandId, &'static str> = populations
            .iter()
            .filter_map(|(_, _, _, _, expedition, band_id, ..)| {
                Some((*band_id?, crate::dealings::expedition_terms(expedition?)))
            })
            .collect();
        let dealing_states = pending_dealings
            .as_deref()
            .map(|pending| {
                crate::snapshot::dealings::dealing_states(
                    pending,
                    viewer,
                    tick.0,
                    &materials_config,
                    &party_terms,
                )
            })
            .unwrap_or_default();
        // **THE BATTLES AT THE VIEWER'S CAMPS** - another people's camps are theirs to know.
        let battle_states = battles
            .as_deref()
            .map(|battles| {
                let own_bands: std::collections::BTreeSet<BandId> = populations
                    .iter()
                    .filter(|(_, cohort, ..)| cohort.faction == viewer)
                    .filter_map(|(_, _, _, _, _, band_id, _, _, _, _)| band_id.copied())
                    .collect();
                // Every camp band's people, name and tile, for naming the camp side and placing it.
                let camps: std::collections::BTreeMap<BandId, crate::snapshot::battles::CampInfo> =
                    populations
                        .iter()
                        .filter_map(|(_, cohort, _, _, _, band_id, band_name, ..)| {
                            let band = *band_id?;
                            Some((
                                band,
                                crate::snapshot::battles::CampInfo {
                                    faction: cohort.faction,
                                    name: band_name.map(|n| n.0.clone()).unwrap_or_default(),
                                    tile: tile_positions
                                        .get(&cohort.current_tile.to_bits())
                                        .copied(),
                                },
                            ))
                        })
                        .collect();
                let visible = |tile: UVec2| foreign_band_is_visible(Some(tile));
                // The attacking units' names, whichever people they belong to.
                let unit_names = order_of_battle
                    .as_deref()
                    .map(|oob| {
                        let army_cfg = army_config
                            .as_deref()
                            .map(|handle| handle.get())
                            .unwrap_or_default();
                        let band_names: std::collections::BTreeMap<BandId, String> = populations
                            .iter()
                            .filter_map(|(_, _, _, _, _, band_id, band_name, ..)| {
                                Some((*band_id?, band_name?.0.clone()))
                            })
                            .collect();
                        let names = crate::army::ArmyNames::new(
                            &army_cfg,
                            faction_names.as_deref(),
                            band_names,
                        );
                        crate::snapshot::battles::attacker_names(battles, oob, &names)
                    })
                    .unwrap_or_default();
                crate::snapshot::battles::battle_states(
                    battles,
                    Some(&*herd_registry),
                    &crate::snapshot::battles::BattleViewer {
                        faction: viewer,
                        own_bands: &own_bands,
                        camps: &camps,
                        visible: &visible,
                        oob: order_of_battle.as_deref(),
                        unit_names: &unit_names,
                        person: creatures.get().person(),
                        tuning: &combat_config.tuning(),
                        fauna: Some(&fauna_config),
                    },
                    &combat_config.battle,
                )
            })
            .unwrap_or_default();
        // **THE VIEWER'S CAMPS UNDER OCCUPATION** - enemy units awaiting their victory order.
        let occupation_states = order_of_battle
            .as_deref()
            .map(|oob| {
                let army_cfg = army_config
                    .as_deref()
                    .map(|handle| handle.get())
                    .unwrap_or_default();
                let band_names: std::collections::BTreeMap<BandId, String> = populations
                    .iter()
                    .filter_map(|(_, _, _, _, _, band_id, band_name, ..)| {
                        Some((*band_id?, band_name?.0.clone()))
                    })
                    .collect();
                let own_bands: std::collections::BTreeSet<BandId> = populations
                    .iter()
                    .filter(|(_, cohort, ..)| cohort.faction == viewer)
                    .filter_map(|(_, _, _, _, _, band_id, ..)| band_id.copied())
                    .collect();
                let names = crate::army::ArmyNames::new(
                    &army_cfg,
                    faction_names.as_deref(),
                    band_names.clone(),
                );
                crate::snapshot::army::occupation_states(
                    oob,
                    viewer,
                    &own_bands,
                    &band_names,
                    &names,
                    u64::from(combat_config.war.victory_order_wait_turns),
                )
            })
            .unwrap_or_default();
        // **THE ARMIES THE VIEWER SIGHTS** - the viewer's own people's set only.
        let sighted_states: Vec<SightedArmyState> = sighted_armies
            .as_deref()
            .map(|set| {
                set.of_people(viewer)
                    .map(|(unit, army)| SightedArmyState {
                        unit: unit.0,
                        faction: army.faction.0,
                        unit_name: army.name.clone(),
                        people_name: army.people_name.clone(),
                        x: army.tile.x,
                        y: army.tile.y,
                        first_seen_turn: army.first_seen_turn,
                        level: army.level,
                        level_word: army.level_word.clone(),
                        status: army.status.clone(),
                        prev_x: army.prev_tile.x,
                        prev_y: army.prev_tile.y,
                        in_sight: army.in_sight,
                        last_seen_turn: army.last_seen_turn,
                        toward_band: army.toward_band.map_or(0, |band| band.0),
                        toward_band_name: army.toward_band_name.clone(),
                        hexes_away: army.hexes_away,
                        turns_to_reach: army.turns_to_reach,
                        kind: army.kind.as_str().to_string(),
                        size_low: army.size_low,
                        size_high: army.size_high,
                        certainty: army.certainty,
                        weapons: {
                            let mut by_item: std::collections::BTreeMap<&str, u32> =
                                std::collections::BTreeMap::new();
                            for held in &army.weapons {
                                *by_item.entry(held.item.as_str()).or_default() += held.count;
                            }
                            by_item
                                .into_iter()
                                .map(|(item, count)| sim_runtime::SightedWeaponState {
                                    item: item.to_string(),
                                    name: equipment_config.item_display_name(item).to_string(),
                                    count,
                                })
                                .collect()
                        },
                        has_strength: army.weapons_seen_turn.is_some(),
                        strength_low: army.strength_low,
                        strength_high: army.strength_high,
                        has_readiness: army.wounded_seen_turn.is_some(),
                        readiness: army.readiness,
                        readiness_word: army.readiness_word.clone(),
                        fatigue: army.fatigue,
                        made_out: army.made_out,
                        chain: army
                            .chain
                            .iter()
                            .map(|leader| sim_runtime::SightedLeaderState {
                                unit: leader.unit.0,
                                name: leader.name.clone(),
                                level: leader.level,
                                level_word: leader.level_word.clone(),
                            })
                            .collect(),
                        has_weapons: army.weapons_seen_turn.is_some(),
                        weapons_seen_turn: army.weapons_seen_turn.unwrap_or_default(),
                        wounded: army.wounded,
                        has_wounded: army.wounded_seen_turn.is_some(),
                        wounded_seen_turn: army.wounded_seen_turn.unwrap_or_default(),
                        followed_turns: army.followed_turns,
                        has_stance: army.stance.is_some(),
                        defence_share: army.stance.unwrap_or_default(),
                        has_front: army.front.is_some(),
                        front_order: army
                            .front
                            .map(|front| crate::battle::orders::front_word(front).to_string())
                            .unwrap_or_default(),
                        has_pursue: army.pursue.is_some(),
                        pursue: army.pursue.unwrap_or_default(),
                        orders_seen_turn: army.orders_seen_turn.unwrap_or_default(),
                    })
                    .collect()
            })
            .unwrap_or_default();
        // **What every walk on the wire is timed from**: each own camp's tile, the movement config,
        // and each away unit's own pace and travel time in hand.
        let movement_config = movement.get();
        let camp_tiles: std::collections::BTreeMap<BandId, UVec2> = populations
            .iter()
            .filter(|(_, cohort, _, _, expedition, band_id, ..)| {
                cohort.faction == viewer && expedition.is_none() && band_id.is_some()
            })
            .filter_map(|(_, cohort, _, _, _, band_id, ..)| {
                Some((
                    *band_id?,
                    tile_positions
                        .get(&cohort.current_tile.to_bits())
                        .copied()?,
                ))
            })
            .collect();
        let away_walkers: std::collections::BTreeMap<crate::army::UnitId, (u32, u32)> = populations
            .iter()
            .filter(|(_, cohort, ..)| cohort.faction == viewer)
            .filter_map(|(_, cohort, _, walking, expedition, _, _, gear, ..)| {
                let crate::components::ExpeditionMission::Attack { unit, .. } =
                    &expedition?.mission
                else {
                    return None;
                };
                let pace = crate::movement::group_pace(
                    crate::travel::Traveller::FightingParty,
                    &movement_config,
                    &equipment_config,
                    gear,
                    cohort.work_pool(),
                );
                let leftover = walking.map(|held| held.progress.leftover).or_else(|| {
                    order_of_battle
                        .as_deref()
                        .and_then(|oob| oob.get(*unit))
                        .and_then(|unit| unit.march.as_ref())
                        .map(|march| march.progress.leftover)
                });
                Some((*unit, (pace, leftover.unwrap_or(0))))
            })
            .collect();
        let walk_turns_left: std::collections::BTreeMap<crate::army::UnitId, u32> = order_of_battle
            .as_deref()
            .into_iter()
            .flat_map(|oob| oob.units.values())
            .filter(|unit| unit.faction == viewer)
            .filter_map(|unit| {
                let walk = unit.station_walk.as_ref()?;
                let to = *camp_tiles.get(&walk.to)?;
                let traveller = crate::travel::Traveller::StationedUnit;
                let turns = travel.turns(
                    viewer,
                    traveller.class(),
                    walk.at,
                    crate::travel::Goal::Reach(to),
                    traveller.pace(&movement_config),
                    walk.progress.leftover,
                )?;
                Some((unit.id, turns.max(1)))
            })
            .collect();
        let mut walk_turns = |unit: Option<crate::army::UnitId>,
                              traveller: crate::travel::Traveller,
                              from: UVec2,
                              goal: crate::travel::Goal| {
            let (pace, leftover) = unit
                .and_then(|unit| away_walkers.get(&unit).copied())
                .unwrap_or((traveller.pace(&movement_config), 0));
            travel.turns(viewer, traveller.class(), from, goal, pace, leftover)
        };
        // **THE VIEWER'S OWN ARMY** - the order of battle of the viewer's faction only.
        let mut army_states = order_of_battle
            .as_deref()
            .map(|oob| {
                let own_bands: std::collections::BTreeMap<BandId, crate::snapshot::army::OwnBand> =
                    populations
                        .iter()
                        .filter(|(_, cohort, _, _, expedition, band_id, ..)| {
                            cohort.faction == viewer && expedition.is_none() && band_id.is_some()
                        })
                        .filter_map(
                            |(
                                _,
                                cohort,
                                allocation,
                                _,
                                _,
                                band_id,
                                band_name,
                                band_equipment,
                                ..,
                            )| {
                                let allocation = allocation?;
                                Some((
                                    *band_id?,
                                    crate::snapshot::army::OwnBand {
                                        at: tile_positions
                                            .get(&cohort.current_tile.to_bits())
                                            .copied()
                                            .unwrap_or_default(),
                                        name: band_name.map_or_else(String::new, |n| n.0.clone()),
                                        wounded: crate::wounds::whole_people(
                                            cohort.wounds.wounded_warriors(),
                                        ),
                                        rows: crate::warn_soldiers::held_rows(allocation),
                                        warriors: allocation
                                            .workers_on(&crate::components::LaborTarget::Warrior),
                                        stock: band_equipment
                                            .map(|wear| {
                                                crate::army::requested::stock_by_item(
                                                    &crate::battle::camp_weapons(
                                                        &equipment_config,
                                                        wear,
                                                        allocation,
                                                    ),
                                                )
                                            })
                                            .unwrap_or_default(),
                                        weapons: band_equipment
                                            .map(|wear| {
                                                crate::battle::camp_weapons(
                                                    &equipment_config,
                                                    wear,
                                                    allocation,
                                                )
                                            })
                                            .unwrap_or_default(),
                                    },
                                ))
                            },
                        )
                        .collect();
                let army_cfg = army_config
                    .as_deref()
                    .map(|handle| handle.get())
                    .unwrap_or_default();
                // **Each away unit's supply**, read off its party through the one seam
                // (`army::march::unit_supply`): the party's pack, its weapons, its people's upkeep.
                let supplies: std::collections::BTreeMap<
                    crate::army::UnitId,
                    crate::army::march::UnitSupply,
                > = populations
                    .iter()
                    .filter(|(_, cohort, ..)| cohort.faction == viewer)
                    .filter_map(|(_, cohort, _, _, expedition, _, _, gear, ..)| {
                        let crate::components::ExpeditionMission::Attack { unit, .. } =
                            &expedition?.mission
                        else {
                            return None;
                        };
                        let weapons = gear.map_or(0, |gear| {
                            crate::army::march::weapons_held(&equipment_config, gear)
                        });
                        let need = crate::army::march::party_need_per_turn(
                            cohort.work_pool() as f32,
                            expedition_cfg.provision_upkeep_per_worker,
                        );
                        Some((
                            *unit,
                            crate::army::march::unit_supply(
                                cohort.stores.get(crate::components::FOOD).to_f32(),
                                need,
                                weapons,
                            ),
                        ))
                    })
                    .collect();
                let away_at: std::collections::BTreeMap<crate::army::UnitId, UVec2> = populations
                    .iter()
                    .filter(|(_, cohort, ..)| cohort.faction == viewer)
                    .filter_map(|(_, cohort, _, _, expedition, ..)| {
                        let crate::components::ExpeditionMission::Attack { unit, .. } =
                            &expedition?.mission
                        else {
                            return None;
                        };
                        let at = tile_positions.get(&cohort.current_tile.to_bits())?;
                        Some((*unit, *at))
                    })
                    .collect();
                let away_wounded: std::collections::BTreeMap<crate::army::UnitId, u32> =
                    populations
                        .iter()
                        .filter(|(_, cohort, ..)| cohort.faction == viewer)
                        .filter_map(|(_, cohort, _, _, expedition, ..)| {
                            let crate::components::ExpeditionMission::Attack { unit, .. } =
                                &expedition?.mission
                            else {
                                return None;
                            };
                            Some((
                                *unit,
                                crate::wounds::whole_people(cohort.wounds.wounded_warriors()),
                            ))
                        })
                        .collect();
                // **Each away unit's weapons**: everything its party's own pack holds.
                let away_weapons: std::collections::BTreeMap<
                    crate::army::UnitId,
                    Vec<crate::battle::muster::Weapon>,
                > = populations
                    .iter()
                    .filter(|(_, cohort, ..)| cohort.faction == viewer)
                    .filter_map(|(_, _, _, _, expedition, _, _, gear, ..)| {
                        let crate::components::ExpeditionMission::Attack { unit, .. } =
                            &expedition?.mission
                        else {
                            return None;
                        };
                        Some((
                            *unit,
                            gear.map(|gear| {
                                crate::battle::system::weapons_on_hand(
                                    &equipment_config,
                                    gear,
                                    &std::collections::BTreeMap::new(),
                                )
                            })
                            .unwrap_or_default(),
                        ))
                    })
                    .collect();
                // **WHAT THE VIEWER'S HOLDING UNITS STAND ON**: whether a raze has anything to wreck
                // (the verb's own `built_on`, over the same registries) and where the source stands.
                let shared_deposits = |against: FactionId| {
                    crate::warn_soldiers::deposits_worked_by_others(
                        populations
                            .iter()
                            .filter(|(_, _, _, _, expedition, band_id, ..)| {
                                expedition.is_none() && band_id.is_some()
                            })
                            .filter_map(|(_, cohort, allocation, ..)| {
                                Some((cohort.faction, allocation?))
                            }),
                        against,
                    )
                };
                let held_readings: std::collections::BTreeMap<
                    crate::army::UnitId,
                    crate::snapshot::army::HeldReading,
                > = crate::warn_soldiers::held_sources(oob)
                    .into_iter()
                    .filter(|held| held.holder == viewer)
                    .map(|held| {
                        let tile = match &held.source {
                            crate::warn_off::SourceRef::Tile { x, y } => Some(UVec2::new(*x, *y)),
                            crate::warn_off::SourceRef::Herd { id } => herd_registry
                                .herds
                                .iter()
                                .find(|herd| herd.id == *id)
                                .map(|herd| herd.position()),
                        };
                        let can_raze = !crate::warn_soldiers::built_on_registries(
                            Some(&*forage_registry),
                            Some(&*deposits),
                            Some(&*tile_improvements),
                            Some(&*herd_registry),
                            &shared_deposits(held.against),
                            held.against,
                            &held.source,
                        )
                        .is_empty();
                        // The work a take would open there: the one the verb's first order names.
                        let wanted = crate::warn_soldiers::wanted_work(
                            &crate::warn_soldiers::row_orders_in(
                                Some(&*forage_registry),
                                Some(&*deposits),
                                Some(&*tile_improvements),
                                &[held.holder, held.against],
                                &held.source,
                                held.crew.as_ref(),
                            ),
                        );
                        (
                            held.unit,
                            crate::snapshot::army::HeldReading {
                                can_raze,
                                tile,
                                wanted,
                            },
                        )
                    })
                    .collect();
                let army_person = creatures.get().person();
                let army_tuning = combat_config.tuning();
                let in_battle = battles
                    .as_deref()
                    .map(|battles| {
                        crate::snapshot::battles::unit_battle_readings(
                            battles,
                            oob,
                            &combat_config.battle,
                        )
                    })
                    .unwrap_or_default();
                crate::snapshot::army::unit_states(
                    oob,
                    viewer,
                    &own_bands,
                    &crate::snapshot::army::ArmyInputs {
                        config: &army_cfg,
                        faction_names: faction_names.as_deref(),
                        battle: &combat_config.battle,
                        equipment: &equipment_config,
                        supplies: &supplies,
                        in_battle: &in_battle,
                        away_at: &away_at,
                        away_wounded: &away_wounded,
                        away_weapons: &away_weapons,
                        person: &army_person,
                        tuning: &army_tuning,
                        war: &combat_config.war,
                        walk_turns_left: &walk_turns_left,
                        grid: crate::movement::MovementGrid {
                            width: config.grid_size.x,
                            wrap: config.map_topology.wrap_horizontal,
                        },
                        holds: &held_readings,
                    },
                )
            })
            .unwrap_or_default();
        // **EACH UNIT'S LEADER, HELP AND HEADQUARTERS**, from the view the battle reads.
        if let (Some(oob), Some(registry)) =
            (order_of_battle.as_deref(), leader_registry.as_deref())
        {
            let standing = crate::leader_help::Standing {
                camps: populations
                    .iter()
                    .filter_map(|(_, cohort, _, _, expedition, band_id, ..)| {
                        let at = tile_positions.get(&cohort.current_tile.to_bits())?;
                        expedition
                            .is_none()
                            .then_some((*band_id?, (cohort.faction, *at)))
                    })
                    .collect(),
                parties: populations
                    .iter()
                    .filter_map(|(_, cohort, _, _, expedition, ..)| {
                        let crate::components::ExpeditionMission::Attack { unit, .. } =
                            &expedition?.mission
                        else {
                            return None;
                        };
                        Some((*unit, *tile_positions.get(&cohort.current_tile.to_bits())?))
                    })
                    .collect(),
                rows: populations
                    .iter()
                    .filter_map(|(_, _, allocation, _, expedition, band_id, ..)| {
                        let row = allocation?.workers_on(&crate::components::LaborTarget::Warrior);
                        expedition.is_none().then_some((*band_id?, row))
                    })
                    .collect(),
            };
            let command_cfg = command_config.as_deref().map_or_else(
                crate::command_config::CommandConfig::builtin,
                crate::command_config::CommandConfigHandle::get,
            );
            let leadership = leadership_config.as_deref().map_or_else(
                crate::leadership_config::LeadershipConfig::builtin,
                |handle| handle.get(),
            );
            let view = crate::leader_help::CommandView::new(
                crate::leader_help::ViewParts {
                    config: &command_cfg,
                    oob,
                    registry,
                    tribes: tribes.as_deref(),
                    cities: cities.as_deref(),
                    roads: Some(&roads),
                    treaties: treaties.as_deref(),
                    foreign: crate::routes::foreign_roads(
                        diplomacy_config.as_deref(),
                        &ladder_config,
                    ),
                    progress: Some(&discovery_progress),
                    knowledge_threshold: ladder_config.knowledge.completion_threshold,
                    grid: crate::leader_help::WordGrid {
                        width: config.grid_size.x,
                        height: config.grid_size.y,
                        wrap: config.map_topology.wrap_horizontal,
                    },
                },
                standing,
                crate::leader_help::shaken_units(battles.as_deref()),
            );
            let enemies: Vec<UVec2> = sighted_states
                .iter()
                .filter(|army| army.in_sight)
                .map(|army| UVec2::new(army.x, army.y))
                .collect();
            crate::snapshot::command::fill_command(
                &mut army_states,
                &view,
                &leadership,
                &enemies,
                &mut walk_turns,
                &combat_config.battle,
            );
        }
        // **THE WALKS BETWEEN A GUARD'S MEMBER BANDS**, each the path between the two camps.
        let station_walk_states = order_of_battle
            .as_deref()
            .zip(tribes.as_deref())
            .map(|(oob, registry)| {
                let members = registry
                    .iter()
                    .map(|tribe| (tribe.id, tribe.members.clone()))
                    .collect();
                crate::snapshot::army::station_walk_states(
                    oob,
                    viewer,
                    &members,
                    &camp_tiles,
                    &mut walk_turns,
                )
            })
            .unwrap_or_default();
        // **THE WALKS FROM EACH OF THE VIEWER'S UNITS TO EACH ARMY IN SIGHT**, timed off the tiles
        // the published unit rows already carry.
        let attack_walk_states = crate::snapshot::army::attack_walk_states(
            &army_states,
            &sighted_states,
            &mut walk_turns,
        );
        // **THE VIEWER'S MUSTER POINTS AND THE WALKS FROM EACH OF ITS UNITS TO EACH.**
        let muster_point_states = order_of_battle
            .as_deref()
            .map(|oob| crate::snapshot::army::muster_point_states(oob, viewer))
            .unwrap_or_default();
        let muster_walk_states = crate::snapshot::army::muster_walk_states(
            &army_states,
            &muster_point_states,
            &mut walk_turns,
        );
        let leader_command_config = command_config.as_deref().map_or_else(
            crate::command_config::CommandConfig::builtin,
            crate::command_config::CommandConfigHandle::get,
        );
        let leader_statistics = crate::snapshot::leaders::statistic_defs(&leader_command_config);
        // **THE VIEWER'S PEOPLE'S LEADERS**, and the posts they hold.
        let leader_states = leader_registry
            .as_deref()
            .map(|registry| {
                crate::snapshot::leaders::leader_states(
                    registry,
                    viewer,
                    &band_names,
                    &band_post_turns,
                    tribes.as_deref(),
                    cities.as_deref(),
                    &|unit| {
                        army_states
                            .iter()
                            .find(|state| state.id == unit.0)
                            .map(|state| state.name.clone())
                            .unwrap_or_default()
                    },
                    &leadership_cfg,
                    &leader_command_config,
                )
            })
            .unwrap_or_default();
        // **WHAT THE VIEWER'S PEOPLE HAS LEARNED OF UNIT SIZES.**
        let army_learning_state = order_of_battle
            .as_deref()
            .map(|oob| {
                let army_cfg = army_config
                    .as_deref()
                    .map(|handle| handle.get())
                    .unwrap_or_default();
                crate::snapshot::army::learning_state(oob, viewer, &army_cfg, &combat_config.war)
            })
            .unwrap_or_default();
        // **THE VIEWER'S PEOPLE'S TRADE HISTORY**, oldest first — another people's trades are theirs to
        // know.
        let trade_history_states = trade_history
            .as_deref()
            .map(|history| crate::snapshot::trade_history::trade_history_states(history, viewer))
            .unwrap_or_default();
        // **THE TREATIES THE VIEWER'S PEOPLE IS PARTY TO**, and the standing links its bands hold
        // with other peoples' bands it knows (`docs/plan_early_diplomacy.md` §3). Another pair's
        // treaties are theirs to know.
        let treaty_states = crate::snapshot::treaties::treaty_states(treaties_in_force, viewer);
        let (standing_link_states, treaty_peoples_states) = {
            let floor = diplomacy_config.as_deref().map_or_else(
                || {
                    crate::diplomacy_config::DiplomacyConfig::builtin()
                        .offers
                        .standing_link_floor(&ladder_config)
                },
                |handle| handle.get().offers.standing_link_floor(&ladder_config),
            );
            let bands: Vec<(BandId, FactionId, UVec2)> = populations
                .iter()
                .filter(|(entity, ..)| resident_bands.contains(*entity))
                .filter_map(|(_, cohort, _, _, _, band_id, _, _, _, _)| {
                    let standing = tile_positions
                        .get(&cohort.current_tile.to_bits())
                        .copied()?;
                    Some((*band_id?, cohort.faction, standing))
                })
                .collect();
            let links = crate::snapshot::treaties::standing_link_states(
                &bands,
                viewer,
                &roads,
                &connections,
                (
                    tile_registry.width,
                    tile_registry.height,
                    config.map_topology.wrap_horizontal,
                ),
                floor,
            );
            // The peoples a treaty could be proposed to as far as tribes go (the client greys the
            // proposal for the rest).
            let peoples = crate::snapshot::treaties::treaty_peoples(
                &bands,
                viewer,
                &connections,
                |faction| {
                    crate::tribe::has_tribe_or_city(tribes.as_deref(), cities.as_deref(), faction)
                },
            );
            (links, peoples)
        };
        // **WHAT OTHER PEOPLES ARE KNOWN TO THINK OF THE VIEWER'S** — the viewer's own rows of the
        // carried-news ledger, never the live opinion (`docs/plan_early_diplomacy.md` §2).
        let goodwill_states = known_goodwill
            .as_deref()
            .map(|known| crate::snapshot::goodwill::goodwill_states(known, viewer))
            .unwrap_or_default();
        // **WHAT THE VIEWER'S OWN PEOPLE THINK OF EACH OTHER** — live, because it is the viewer's own
        // opinion: the AI weighs a proposal on it and a client shows "what we think of them".
        let own_goodwill_states = goodwill
            .as_deref()
            .map(|opinions| {
                crate::snapshot::goodwill::own_goodwill_states(
                    opinions,
                    peoples_word.as_deref(),
                    viewer,
                    tick.0,
                )
            })
            .unwrap_or_default();
        // **THE WARN-OFF BOOKS AND WHAT THE VIEWER SEES WORKED** (`docs/plan_warn_off.md`): the pairs
        // the viewer's people is party to, plus every source in its sight another people works. A
        // working band's id rides only where that band's own row is already in the frame.
        let warn_off_state = {
            let diplomacy = diplomacy_config
                .as_deref()
                .map(|handle| handle.get())
                .unwrap_or_else(crate::diplomacy_config::DiplomacyConfig::builtin);
            let mut state = crate::snapshot::warn_off::book_states(
                viewer,
                hostilities.as_deref(),
                refused_demands.as_deref(),
                leave_promises.as_deref(),
                stay_contracts.as_deref(),
                diplomacy.stay.default_turns,
            );
            let published_bands: std::collections::BTreeSet<u64> = population_states
                .iter()
                .filter(|row| row.faction != viewer.0)
                .map(|row| row.band_id)
                .collect();
            state.held_sources = order_of_battle
                .as_deref()
                .map(|oob| crate::snapshot::warn_off::held_source_states(oob, viewer))
                .unwrap_or_default();
            state.on_the_way = crate::snapshot::warn_off::on_the_way_states(
                viewer,
                populations
                    .iter()
                    .filter_map(|(_, cohort, _, _, expedition, band_id, ..)| {
                        Some((cohort.faction, *band_id?, expedition?))
                    }),
            );
            state.foreign_workings = crate::snapshot::warn_off::foreign_working_states(
                viewer,
                populations.iter().filter_map(
                    |(_, cohort, allocation, _, expedition, band_id, ..)| {
                        let allocation = allocation?;
                        // A detached party works no source of its own.
                        expedition
                            .is_none()
                            .then_some(crate::snapshot::warn_off::WorkingBand {
                                faction: cohort.faction,
                                band: band_id.copied(),
                                allocation,
                            })
                    },
                ),
                &forage_registry,
                &herd_registry,
                &tile_improvements,
                leave_promises.as_deref(),
                &published_bands,
                |tile| visibility_ledger.is_in_sight(config.fog_enabled, viewer, Some(tile)),
            );
            state
        };
        let goodwill_cuts_state = crate::snapshot::goodwill::goodwill_cuts(
            &diplomacy_config
                .as_deref()
                .map(|handle| handle.get())
                .unwrap_or_else(crate::diplomacy_config::DiplomacyConfig::builtin),
        );
        // **THE TILE IMPROVEMENTS THE VIEWER HAS EXPLORED** - the road list's gate, for the road's
        // reason: an improvement is in the ground and does not wander off. The builder's scratch is
        // withheld unless one of the viewer's own bands has it queued.
        // **Which stores their owner band can reach this turn** (#711) - resident bands only (a party
        // carries its home band's id and owns nothing), through the meal's own reach helper.
        let stores_in_reach = crate::fixed_store::stores_in_reach_of(
            &preservation_scene,
            populations
                .iter()
                .filter_map(|(_, cohort, _, _, expedition, band_id, ..)| {
                    let band = band_id.copied()?;
                    let at = tile_positions
                        .get(&cohort.current_tile.to_bits())
                        .copied()?;
                    expedition.is_none().then_some((band, cohort.faction, at))
                }),
        );
        let default_weather = crate::weathering::GoodsWeather::default();
        let tile_improvement_states = crate::snapshot::routes::tile_improvement_states(
            &tile_improvements,
            &visibility_ledger,
            viewer,
            config.fog_enabled,
            &ladder_config,
            &demographics_config.keeping,
            &build_kit_ids,
            &stores_in_reach,
            &crate::snapshot::routes::StoreGoodsContext {
                weather: goods_weather.as_deref().unwrap_or(&default_weather),
                carry: &expedition_cfg.carry,
                materials: &materials_config,
                open_stores: &open_stores,
            },
        );
        // **THE DEPOSITS THE VIEWER HAS EXPLORED** — the road list's `Discovered` gate, because a
        // quarry does not wander off either, over the deposit-bearing ground sweep 1 picked out. See
        // `snapshot::deposits::deposit_states`: a row is about the LAND, so it stands whether or not
        // anybody has opened a working on it.
        let deposit_states = crate::snapshot::deposits::deposit_states(
            &deposits,
            &visibility_ledger,
            viewer,
            config.fog_enabled,
            &ladder_config,
            &extraction_config,
            &equipment_config,
            &build_kit_ids,
            tick.0,
            deposit_tiles.iter().copied(),
        );
        let demographics_state = snapshot_demographics(&population_states);
        // Per forage patch — one per food-bearing tile — and every entry re-derives the rung ladder's
        // quotes for that patch, so this one is both map-sized and derivation-heavy.
        let forage_patches_scope = crate::turn_profile::scope("snapshot.build.forage_patches");
        let forage_patches_state = snapshot_forage_patches(
            &forage_registry,
            &labor_config.forage,
            // The gather twin of the herd row's haul rate above — the basket's equipped tier, because a
            // patch has no band either.
            equipment_config.equipped_reference(
                crate::equipment_config::EquipmentStat::ForageCarry,
                labor_config.forage.per_worker_biomass_capacity,
            ),
            &flora_config,
            &ladder_config,
            &seasonal_weights,
            &wild_seasonal_weights,
            rung_site_refusals
                .get(&held_site_lessons(viewer))
                .expect("every audience's lesson set was swept"),
            &tile_capacities,
            &flora_quotes,
            &build_kit_ids,
            &upkeep_kit_ids,
            tick.0,
            viewer,
            &visibility_ledger,
            config.fog_enabled,
            wild_rows.as_mut(),
        );
        drop(forage_patches_scope);
        let no_practice = crate::knowledge_practice::KnowledgePracticeThisTurn::default();
        let intensification_knowledge_state = snapshot_intensification_knowledge(
            &discovery_progress,
            &ladder_config,
            knowledge_practice.as_deref().unwrap_or(&no_practice),
            viewer,
        );
        let ladder_knowledge_state = snapshot_ladder_knowledge(&ladder_config);
        // **THE SUBJECT AREAS' DISPLAY ORDER** — beside the roster and on the same per-world seam,
        // published rather than inferred from the rows (see `snapshot_ladder_areas`).
        let ladder_areas_state = snapshot_ladder_areas(&ladder_config);
        // **THE LADDER'S RUNG CATALOG AND ITS BRANCHES** - what any source may become, beside what
        // there is to learn. Per-world constants like the roster above, so they diff out after the
        // first frame.
        let ladder_rung_state = snapshot_ladder_rungs(&ladder_config);
        let ladder_branch_state = snapshot_ladder_branches(&ladder_config);
        let mobility_state = snapshot_mobility(&mobility, viewer);
        let command_events_state = command_events_to_state(&command_events, viewer);
        // The Telling's client-facing fork tier + stance readout (BTree-backed, so already ordered).
        let pending_forks_state = snapshot_pending_forks(&beat_ledger, viewer);
        let stance_axes_state = snapshot_stance_axes(&beat_ledger, viewer);
        let voice_medium_state = snapshot_voice_medium(&beat_ledger, viewer);
        // The viewer's own Hospitality row — another people's hospitality is theirs to know.
        let faction_policies_state: Vec<FactionPolicyState> = vec![FactionPolicyState {
            faction: viewer.0,
            hospitality: hospitality
                .as_deref()
                .map(|policies| policies.default_open(viewer))
                .unwrap_or(true),
            accept_own_gifts: hospitality
                .as_deref()
                .map(|policies| policies.accepts_own_gifts(viewer))
                .unwrap_or(true),
            // The viewer's per-people overrides of that default — its own settings only.
            hospitality_overrides: hospitality
                .as_deref()
                .map(|policies| {
                    policies
                        .overrides_of(viewer)
                        .into_iter()
                        .map(|(other, open)| HospitalityOverrideState {
                            other_faction: other.0,
                            open,
                        })
                        .collect()
                })
                .unwrap_or_default(),
        }];
        // Every faction's name, world-visible, in id order.
        let faction_names_state: Vec<FactionNameState> = faction_names
            .as_deref()
            .map(|names| {
                names
                    .iter()
                    .map(|(faction, name)| FactionNameState {
                        faction: faction.0,
                        name: name.to_string(),
                    })
                    .collect()
            })
            .unwrap_or_default();
        let victory_snapshot_state = victory_snapshot_from_resource(&victory, viewer);
        let capability_bits = capability_flags.bits();
        drop(readouts_scope);

        // The struct literal itself. Every field the publisher compares whole-section is `.clone()`d
        // into it, so this is a second full copy of the rasters, the herd list, the forage patches and
        // the crisis heatmap — proportional to the assembled snapshot's own byte size.
        let assemble_scope = crate::turn_profile::scope("snapshot.build.assemble");
        // **THE KIT ROSTER, once per world** — the picker's list plus the tiers each kit grants, so the
        // client renders real numbers without a second copy of the TOE table. A per-world constant, so
        // it diffs out on every frame after the first.
        let kit_states = kit_roster_states(&equipment_config, &labor_config, &kit_levers);
        let equipment_config_json = serialize_equipment_config(&equipment_config);
        // **The three per-world catalogues plus the learned one.** The first three are `Whole` baselines
        // like the kit roster and diff out on every frame after the first; `craft_knowledge` genuinely
        // moves, because a craft is learned by making things.
        let material_catalogue =
            crate::snapshot::crafting::material_catalogue(&materials_config, &equipment_config);
        let characteristic_band_catalogue =
            crate::snapshot::crafting::characteristic_band_catalogue(&materials_config);
        let recipe_catalogue =
            crate::snapshot::crafting::recipe_catalogue(&recipes_config, &equipment_config);
        let craft_knowledge_states = crate::snapshot::crafting::craft_knowledge_states(
            &materials_config,
            &discovery_progress,
            &ladder_config.knowledge,
            knowledge_practice.as_deref().unwrap_or(&no_practice),
            viewer,
        );
        // **The opening loadout picker's row.** A world with no chosen campaign publishes the default —
        // a shut window with no budget — which is exactly what such a world has.
        let opening_loadout_state = match (starting_loadout.as_deref(), active_profile.as_deref()) {
            (Some(_), Some(profile)) => crate::snapshot::campaign::snapshot_opening_loadout(
                profile.profile(),
                &recipes_config,
                &crate::snapshot::crafting::known_crafts(
                    &materials_config,
                    &discovery_progress,
                    viewer,
                    knowledge_threshold,
                ),
                &expedition.get().carry,
            ),
            _ => OpeningLoadoutState::default(),
        };
        let assembled = WorldSnapshot {
            header,
            kits: kit_states,
            materials: material_catalogue,
            characteristic_bands: characteristic_band_catalogue,
            stock_warning: StockWarningState {
                danger_turns: logistics_cfg.stock_warning.danger_turns,
                warn_turns: logistics_cfg.stock_warning.warn_turns,
                ring_turns: logistics_cfg.stock_warning.ring_turns,
            },
            recipes: recipe_catalogue,
            craft_knowledge: craft_knowledge_states,
            equipment_config_json,
            default_hunt_kit_id: equipment_config
                .default_kit_id(crate::equipment_config::KitJob::Hunt)
                .to_string(),
            default_forage_kit_id: equipment_config
                .default_kit_id(crate::equipment_config::KitJob::Forage)
                .to_string(),
            default_scout_kit_id: equipment_config
                .default_kit_id(crate::equipment_config::KitJob::Scout)
                .to_string(),
            // **The ranging party's default** — the launch verbs' answer when the player names no kit,
            // published beside the four role defaults for the same reason they are: the client's launch
            // sheet has to open on the kit the sim will actually resolve.
            default_expedition_kit_id: equipment_config
                .default_kit_id(crate::equipment_config::KitJob::Expedition)
                .to_string(),
            // **The deposit crew's default** — what an `extract` row resolves when the player names
            // no kit, typed on the wire so no readout reaches into `equipment_config_json` for it.
            default_extract_kit_id: equipment_config
                .default_kit_id(crate::equipment_config::KitJob::Extraction)
                .to_string(),
            // See `passes_left` — the last audience takes the shared tile rows rather than copying
            // them, which is what keeps a one-seat capture identical to the pre-seat one.
            tiles: if passes_left == 0 {
                std::mem::take(&mut tile_states)
            } else {
                tile_states.clone()
            },
            populations: population_states,
            power: power_states,
            power_metrics: power_metrics.clone(),
            terrain: terrain_overlay.clone(),
            sentiment_raster: sentiment_raster.clone(),
            corruption_raster: corruption_raster.clone(),
            culture_raster: culture_raster.clone(),
            military_raster: military_raster.clone(),
            visibility_raster: visibility_raster.clone(),
            fog_enabled: config.fog_enabled,
            fog_off_allowed: audiences.fog_off_allowed(),
            moisture_raster: moisture_overlay_state.clone(),
            elevation_overlay: elevation_overlay_state.clone(),
            climate_bands: climate_bands_state,
            temperature_survivability: temperature_survivability_state,
            start_marker: start_marker_state.clone(),
            victory: victory_snapshot_state.clone(),
            herds: herd_states.clone(),
            food_modules: food_module_states.clone(),
            campaign_profiles: campaign_profiles_state,
            faction_inventory: faction_inventory_state.clone(),
            sedentarization: sedentarization_state.clone(),
            discovered_sites: discovered_sites_state.clone(),
            connections: connections_state.clone(),
            contact_lessons: contact_lessons_state,
            routes: route_states.clone(),
            dealings: dealing_states,
            treaties: treaty_states,
            standing_links: standing_link_states,
            treaty_peoples: treaty_peoples_states,
            trade_history: trade_history_states,
            battles: battle_states,
            army: army_states,
            sighted_armies: sighted_states,
            occupations: occupation_states,
            army_learning: army_learning_state,
            station_walks: station_walk_states,
            attack_walks: attack_walk_states,
            muster_points: muster_point_states,
            muster_walks: muster_walk_states,
            leaders: leader_states,
            leader_statistics,
            goodwill: goodwill_states,
            own_goodwill: own_goodwill_states,
            goodwill_cuts: goodwill_cuts_state,
            warn_off: warn_off_state,
            tile_improvements: tile_improvement_states.clone(),
            demographics: demographics_state.clone(),
            forage_patches: forage_patches_state.clone(),
            deposits: deposit_states.clone(),
            intensification_knowledge: intensification_knowledge_state.clone(),
            ladder_knowledge: ladder_knowledge_state.clone(),
            ladder_areas: ladder_areas_state.clone(),
            ladder_rungs: ladder_rung_state.clone(),
            ladder_branches: ladder_branch_state.clone(),
            mobility: mobility_state.clone(),
            command_events: command_events_state.clone(),
            command_events_retention_turns: command_events.retention_turns() as u32,
            lineage_constants: lineage_constants_state,
            pending_forks: pending_forks_state.clone(),
            stance_axes: stance_axes_state.clone(),
            voice_medium: voice_medium_state.clone(),
            opening_loadout: opening_loadout_state.clone(),
            faction_policies: faction_policies_state.clone(),
            faction_names: faction_names_state.clone(),
            capability_flags: capability_bits,
            axis_bias: axis_bias_state,
            sentiment: sentiment_state,
            generations: generation_states,
            corruption: corruption_ledgers.ledger().clone(),
            influencers: influencer_states,
            culture_layers: culture_layer_states,
            culture_tensions: culture_tension_states,
            discovery_progress: discovery_states,
            great_discovery_definitions: great_discovery_definition_states.clone(),
            great_discoveries: great_discovery_states,
            great_discovery_progress: great_discovery_progress_states,
            great_discovery_telemetry: great_discovery_telemetry_state,
            knowledge_ledger: knowledge_ledger_states,
            knowledge_timeline: knowledge_timeline_states,
            knowledge_metrics: knowledge_metrics_state,
            crisis_telemetry: crisis_telemetry_state.clone(),
            crisis_overlay: crisis_overlay_state.clone(),
        };
        drop(assemble_scope);
        captures.push((viewer, assembled));
    }
    drop(build_scope);

    // **The turn thread's last act on these snapshots.** Hashing, diffing, encoding and the socket
    // write are all pure functions of the world just assembled and of publication's own state, so
    // they run on the publisher thread (#393) and turn latency stops depending on them. What is
    // left here is a move onto a bounded channel, once per seat.
    //
    // Turn path: record a fresh ring entry (`update`). Post-command re-capture path
    // (`SnapshotCaptureMode::refresh_in_place`): refresh the latest broadcast + back ring entry in
    // place so a mid-turn command's world mutation reaches the client now, without pushing a ring
    // entry / advancing the turn.
    //
    // **The order is the audience order and it is FIFO from here on** — one publisher behind one
    // queue — so each seat's own frames stay in the order they were built, which is the property a
    // delta chain rests on (`snapshot::publish`).
    let _handoff_scope = crate::turn_profile::scope("snapshot.handoff");
    // Queued ahead of the frames and applied in the same FIFO order, so it costs no round trip to
    // the publisher: publication keeps state for exactly the seats this capture built a frame for.
    history.retain_audiences(capture_list.clone());
    for (viewer, assembled) in captures {
        if capture_mode.refresh_in_place {
            history.refresh_latest(viewer, assembled);
        } else {
            history.update(viewer, assembled);
        }
    }
}

/// How many published frames the publisher keeps.
///
/// **One.** This ring used to be `SimulationConfig::checkpoint_history_turns` deep — 256 full
/// `WorldSnapshot`s, which measured at **1.68 GB** resident on an 80×52 map and had never been
/// measured before the checkpoint arc put a number beside it. Its only historical reader was
/// rollback, fetching the stored view at the target tick to re-baseline the client; rollback now
/// recaptures that frame from the world it just restored, which carries the same information
/// (`a_rollback_across_a_command_reproduces_the_world_that_tick_had`) and cannot disagree with it.
///
/// What remains needs only the latest entry: `latest_entry` for resync and `export_map`, and the
/// delta baseline, which tracks the previous publication rather than the ring.
/// `SimulationConfig::checkpoint_history_turns` now governs the rollback history of
/// [`crate::sim_state::SimState`]s alone — one depth knob, one history of worlds. It is set once at
/// construction (`build_headless_app`) rather than re-asserted every turn.
pub(crate) const PUBLICATION_RING_DEPTH: usize = 1;

/// The most occupied seats a world can have and still accept a solo-only verb such as `set_fog off`.
const MOST_SEATS_FOR_FOG_OFF: usize = 1;

/// **WHO THIS WORLD PUBLISHES TO — one seat per frame, one frame per seat.**
///
/// The server rewrites it from [`crate::seats::SeatRegistry`] whenever a seat is claimed or
/// released; nothing else may. It is **session state, not world state** — who is sitting in a seat
/// is a fact about this process's sockets — so it is a plain resource that no checkpoint carries
/// (`docs/plan_multiplayer_seats.md` §4.5).
#[derive(bevy::prelude::Resource, Debug, Clone, Default)]
pub struct SnapshotAudiences {
    seats: Vec<FactionId>,
}

impl SnapshotAudiences {
    /// Replace the audience list. Order is the caller's; the capture publishes in it.
    pub fn set(&mut self, seats: Vec<FactionId>) {
        self.seats = seats;
    }

    pub fn seats(&self) -> &[FactionId] {
        &self.seats
    }

    /// Whether the server would accept `set_fog off` right now, published as
    /// `VisionSection.fogOffAllowed`. The verb is solo-only (`solo_only_verb` in `bin/server.rs`),
    /// so it is refused once more than [`MOST_SEATS_FOR_FOG_OFF`] seat is occupied; the list is
    /// built from the same claims as `SeatRegistry::is_shared`, so the two agree. World-wide: every
    /// seat's frame carries the same value.
    pub fn fog_off_allowed(&self) -> bool {
        self.seats.len() <= MOST_SEATS_FOR_FOG_OFF
    }

    /// **The seats one capture builds a frame for.**
    ///
    /// An **empty** list means the single [`crate::visibility::ViewerFaction`], and that is the
    /// shipped single-player path as much as it is the test path: a world nobody has claimed a seat
    /// in still publishes — the idle boot app, every library test, a server before its first claim —
    /// and it publishes exactly the one view it always did. It is *not* a fallback to faction 0's
    /// private world for a *connected but unseated* client: an unseated stream connection is
    /// delivered nothing at all (`.claude/rules/core_sim/snapshot-socket.md`).
    fn capture_list(&self, viewer: FactionId) -> Vec<FactionId> {
        if self.seats.is_empty() {
            vec![viewer]
        } else {
            self.seats.clone()
        }
    }
}

/// Selects how [`capture_snapshot`] writes its result: the normal turn path records a fresh ring
/// entry (`false`); the post-command re-capture path refreshes the latest broadcast snapshot in
/// place (`true`) so a world-mutating command is reflected immediately without corrupting the
/// rollback ring. Toggled by the server around a `run_system_once(capture_snapshot)`.
#[derive(bevy::prelude::Resource, Debug, Clone, Copy, Default)]
pub struct SnapshotCaptureMode {
    pub refresh_in_place: bool,
}

/// **Publish a world's BASELINE frame: a full capture that pushes a ring entry, without advancing
/// the turn.**
///
/// The third thing, distinct from both of its neighbours:
///
/// | | ring entry | tick | first frame |
/// |---|---|---|---|
/// | `run_turn` | pushed | advanced by `advance_tick` | full |
/// | [`recapture_snapshot_in_place`] | **refreshed, never pushed** | held | delta |
/// | this | pushed | held | full |
///
/// The recapture row describes a seat that already holds a frame; a seat's *first* publication is a
/// baseline whatever the [`Publication`] kind (see `SeatPublishState::publish`).
///
/// It exists because a world can arrive **already resolved** — a save loaded into a fresh app. Such
/// a world must not run a turn (it would age the population it just restored), and a recapture is the
/// wrong statement of intent for it: a recapture *holds* the baseline and refreshes
/// `history.back_mut()`, so on a freshly built app the only thing standing between it and an unusable
/// frame is the first-publication rule. Before that rule existed the ring stayed empty,
/// `latest_entry()` stayed `None`, `Resync` answered `resync.no_world` forever, and the client's first
/// frame for the new epoch was a **delta** rather than the baseline its world-handoff gate waits for.
/// That was not a hypothetical: it is what a loaded game did.
///
/// `capture_snapshot` reads `SimulationTick` through a `Res` and never writes it — the advance lives
/// in `advance_tick`, a different system in the same stage — which is what makes "full capture
/// without a turn" expressible at all.
///
/// The frame reaches the socket without any further call: the publisher thread broadcasts every
/// `PublishRequest::Frame` it handles, whatever its [`Publication`] kind.
pub fn publish_baseline_snapshot(world: &mut World) {
    // Same gate, same reason as the recapture path below: a rollback is one publication, and
    // `run_system_once` bypasses the schedule's run conditions.
    if world
        .get_resource::<crate::sim_state::Replaying>()
        .is_some_and(|replaying| replaying.0)
    {
        return;
    }
    // Set explicitly rather than trusted to be false: this is the one property that decides between
    // `history.update` and `history.refresh_latest`, and a leaked `true` from an earlier path would
    // reproduce the exact defect this function exists to remove.
    world.resource_mut::<SnapshotCaptureMode>().refresh_in_place = false;
    crate::staffing::refresh_work_kit_wants(world);
    world.run_system_once(capture_snapshot);
}

/// Re-capture the current world into the latest broadcast snapshot **in place** — no ring-entry
/// push, no turn/`TurnQueue` advance. Runs [`capture_snapshot`] with
/// `SnapshotCaptureMode::refresh_in_place` toggled on, so a mid-turn command's world mutation
/// (expedition launch, `move_band`, `assign_labor`, …) is reflected in the client's snapshot
/// immediately. The server broadcasts the result afterward (`broadcast_latest`, off
/// `SnapshotHistory::encoded_snapshot_flat` / `encoded_delta_flat`). Kept in this module so `capture_snapshot`'s private `SystemParam` types stay internal.
pub fn recapture_snapshot_in_place(world: &mut World) {
    // **Nothing publishes while a rollback is replaying.** `capture_snapshot` is gated on
    // `not_replaying` in the turn schedule, but this path reaches it through `run_system_once`,
    // which invokes the system directly — run conditions are a schedule feature and do not apply.
    // So the schedule's gate covers the turn path and nothing else.
    //
    // The check is *here*, not at the call sites, for the same reason the command seam is uniform:
    // a curated list of "callers that must not publish during replay" is a thing to forget, and any
    // caller reaching this during replay is wrong by definition — a rollback is one publication.
    if world
        .get_resource::<crate::sim_state::Replaying>()
        .is_some_and(|replaying| replaying.0)
    {
        return;
    }
    world.resource_mut::<SnapshotCaptureMode>().refresh_in_place = true;
    crate::staffing::refresh_work_kit_wants(world);
    world.run_system_once(capture_snapshot);
    world.resource_mut::<SnapshotCaptureMode>().refresh_in_place = false;
}
