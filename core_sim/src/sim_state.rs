//! `SimState` — the simulation's **checkpoint**, and a different thing from `WorldSnapshot`.
//!
//! `WorldSnapshot` is the **client view**: fog-filtered herds, derived rasters, display-only
//! forecast fields, everything shaped by what a player needs to see. It was also, until this
//! module, the thing rollback restored from — and that is the root defect behind every divergence
//! this arc measured. Thirteen mutable resources had no representation in it at all, because no
//! client ever needed them, and nothing failed when they were left out.
//!
//! So the two are now separate. `WorldSnapshot` stays exactly what it is and stops pretending;
//! `SimState` carries what a turn actually reads.
//!
//! ## Three rules this format holds
//!
//! **1. No `Entity` crosses a checkpoint.** Restoring despawns and respawns everything, so bevy
//! hands back fresh generations. Every reference here is a *stable sim id*: tiles and settlements
//! by `(x, y)`, power nodes by the tile they ride on, bands by [`BandId`]. The `Entity` fields
//! inside cloned components are overwritten on restore and are
//! set to [`Entity::PLACEHOLDER`] at capture so nothing can read a stale one by accident.
//!
//! **2. No config.** Four sim-state types hold configuration —
//! [`InfluentialRoster::checkpoint`], [`KnowledgeLedger::checkpoint`],
//! [`CultureManager::checkpoint`] and [`ActiveCrisisLedger::checkpoint`] exist precisely to leave it
//! behind. Cloning them whole would capture the tuning that was live when the checkpoint was taken,
//! so a rollback would silently reinstall it: hot-reload a config, roll back, and the reload is
//! undone with nothing logged. The first three re-attach whatever config is live now by leaving a
//! field alone; the crisis ledger holds its config **by value inside each entry**, so it carries
//! archetype and modifier *ids* and re-resolves them against the catalogs live at restore.
//!
//! **3. Capture is a pure function of the world.** [`capture_sim_state`] takes `&World` and
//! reads nothing else — no change detection, no retained deltas, no assumption that it ran last
//! turn. That is what keeps "materialize a checkpoint every Nth turn" a scheduling change rather
//! than a rewrite.
//!
//! ## Serialization is deliberately absent
//!
//! Nothing here derives `Serialize`. The checkpoint is an in-memory `Clone`, which is all an
//! in-process rollback needs, and it is what let this land without a 59-type serde migration whose
//! only consumer would be a save-file feature that does not exist yet. Two facts about that
//! migration, established by measurement and worth not rediscovering:
//!
//! - **17 sim-state maps are keyed by `FactionId`, `UVec2` or tuples**, which `serde_json` cannot
//!   represent — it admits only string keys. The repo's only serde codec today is JSON, in
//!   `sim_schema`.
//! - The sim-state closure is **119 types** and contains **no trait objects, function pointers,
//!   closures, raw pointers, interior mutability, lock types or manual `Drop` impls**. The only
//!   constructs serde could not derive through were a `SmallRng` (deleted — the roster draws from
//!   derived seeds now) and `Entity` (rule 1 above).

use bevy::prelude::*;
use bevy::utils::HashMap;
use serde::{Deserialize, Serialize};

use crate::{
    belief::BeliefRegistry,
    components::{
        BandBench, BandEquipment, BandId, BandName, BandTravel, DemographicFlowAccumulator,
        Expedition, LaborAllocation, PopulationCohort, PowerNode, ResidentBand, StartingUnit, Tile,
    },
    connections::{ConnectionLedger, GatheringLedger},
    crisis::{
        ActiveCrisisLedger, ActiveCrisisLedgerCheckpoint, CrisisOverlayCache, CrisisTelemetry,
    },
    crisis_config::{CrisisArchetypeCatalogHandle, CrisisModifierCatalogHandle},
    culture::{CultureManager, CultureManagerCheckpoint},
    espionage::{
        CounterIntelBudgets, EspionageMissionState, EspionageRoster, FactionSecurityPolicies,
    },
    extraction::DepositRegistry,
    fauna::HerdRegistry,
    food::FoodModuleTag,
    forage::ForageRegistry,
    graze::GrazeRegistry,
    great_discovery::{GreatDiscoveryLedger, GreatDiscoveryReadiness, GreatDiscoveryTelemetry},
    influencers::{InfluencerImpacts, InfluentialRoster, InfluentialRosterCheckpoint},
    knowledge_ledger::{KnowledgeLedger, KnowledgeLedgerCheckpoint},
    leaders::LeaderRegistry,
    leadership::BandLeadership,
    mobility::MobilityScore,
    resources::{
        BandIdAllocator, BandNameAllocator, CapabilityFlags, CommandEventLog, CorruptionLedgers,
        CorruptionTelemetry, DiscoveryProgressLedger, FactionHospitality, FactionInventory,
        PendingCrisisSeeds, PendingCrisisSpawns, SentimentAxisBias, SimulationTick, TradeTelemetry,
    },
    routes::RoadRegistry,
    sedentarization::SedentarizationScore,
    settlement::SettlementStages,
    sites::{DiscoveredSites, SiteTag},
    starting_loadout::StartingLoadout,
    supply::{BandSupplyMembership, SupplyNetworkMembership},
    telling::BeatLedger,
    tile_improvement::TileImprovementRegistry,
    tribe::TribeRegistry,
    victory::VictoryState,
    visibility::{VisibilityLedger, VisibilitySweepTracker},
};

/// One tile, keyed by its position.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TileRecord {
    pub tile: Tile,
    /// The tile's power node, if it has one. Carries `base_generation` / `base_demand`, which no
    /// `WorldSnapshot` ever did — restore used to set `base = current`, so the next turn re-applied
    /// modifiers to an already-modified base and every node drifted immediately.
    pub power: Option<PowerNode>,
    /// Worldgen tile tags. Restore never rebuilt these, which is why a restored world reported
    /// `forage_patches[].per_worker_yield == 0`.
    pub food_module: Option<FoodModuleTag>,
    pub site: Option<SiteTag>,
}

/// An in-flight expedition, with its home band named by id rather than by entity.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExpeditionRecord {
    pub home_band: BandId,
    pub expedition: Expedition,
}

/// One band, keyed by [`BandId`].
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BandRecord {
    pub id: BandId,
    /// The band's name. **Identity, restored with the id** — a checkpoint that forgot it would
    /// rename every band on rollback, which is the exact defect this field exists to remove. An
    /// expedition party's record carries its home band's name, the same string the party's own
    /// component holds.
    pub name: String,
    /// The cohort. Its `home` / `current_tile` are [`Entity::PLACEHOLDER`]; the real positions are
    /// the two fields below.
    pub cohort: PopulationCohort,
    pub home: UVec2,
    pub current: UVec2,
    /// `None` when the band carries no [`LaborAllocation`]. **Presence is state**: a restore that
    /// helpfully inserted a default allocation would give a band labor orders the original world
    /// never had.
    pub labor: Option<LaborAllocation>,
    /// **How worn this band's TOE is** (the minimal TOE — see [`BandEquipment`]). Carried
    /// unconditionally, like [`Self::flow_accumulator`]: a checkpoint that forgot how worn your
    /// spears were would silently re-stock them on rollback, which is the one thing a consumable
    /// kit must never do.
    pub equipment: BandEquipment,
    /// **What is on this band's crafting bench** — the job, its crew, its progress and the pile it
    /// has already drawn. Carried unconditionally, like [`Self::equipment`]: a checkpoint that
    /// forgot a half-finished craft would silently hand back the materials the bench had already
    /// cut, and re-fix a grade that the design says never moves.
    pub bench: BandBench,
    pub resident: bool,
    pub starting_unit: Option<StartingUnit>,
    /// A pending `move_band` order. **Carried**, because a checkpoint is lossless: a band that was
    /// mid-move at tick T was mid-move at tick T, and restoring it is what reproduces that world.
    /// The component's own doc once said a rollback cancels the travel — that described the
    /// consequence of it not being persisted, not an intent.
    pub travel: Option<BandTravel>,
    pub expedition: Option<ExpeditionRecord>,
    /// The fractional carry behind the band's birth, death and age-transition events. **Carried**, for
    /// the same reason as `travel`: a band that was two-thirds of the way to a birth at tick T was
    /// two-thirds of the way there at tick T, and dropping the remainder would re-time every
    /// demographic event after a restore.
    pub flow_accumulator: DemographicFlowAccumulator,
    /// **Which supply network this band stood in, its own supply links and the network's span**, as
    /// the last turn's `balance_supply_networks` left them. Recomputed every turn, so nothing a turn
    /// *steers* by — but the capture publishes it, and a restored world is captured before any turn
    /// runs (a load's first frame, a rollback's recapture). Dropped, that frame would draw every band
    /// as network 0 with no links. Carried here rather than as a resource because the resource is
    /// keyed by `Entity`; every link names its far end by [`BandId`] already.
    pub supply: BandSupplyMembership,
    /// **The band's practice at following a plan, and the leader it earned**
    /// (`crate::leadership`). Carried unconditionally: the leader is permanent, so a checkpoint that
    /// forgot it would let a band emerge a second one on rollback, under a different name.
    pub leadership: BandLeadership,
    /// **Whether the band is still on its founding walk** ([`crate::components::FoundingWalk`]):
    /// a commanded split's new band, until it completes its first move order. Carried, because a
    /// save taken mid-walk must keep laying a full trail for the rest of it.
    pub founding_walk: bool,
}

/// The simulation's state at one tick.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SimState {
    pub tick: SimulationTick,
    pub tiles: Vec<TileRecord>,
    pub bands: Vec<BandRecord>,

    // --- resources, cloned whole ---
    pub band_ids: BandIdAllocator,
    /// The per-faction name counters. Checkpoint state for the same reason [`BandIdAllocator`] is:
    /// restore the bands but not the counters and the next band founded after a rollback is minted
    /// a name a living band already answers to.
    pub band_names: BandNameAllocator,
    /// The world's one tribe-and-city name counter and the names it may not hand out again.
    pub tribe_names: crate::tribe_names::TribeNameAllocator,
    pub beat_ledger: BeatLedger,
    pub capability_flags: CapabilityFlags,
    pub command_events: CommandEventLog,
    /// Every directed tie between bands, with its three clocks. **State, not derived**: a
    /// connection's strength is raised and drained over turns and nothing rebuilds it, so a
    /// checkpoint that dropped it would restore a world that had forgotten everyone it had met.
    /// Its `ContactsThisTurn` twin is genuinely derived and is deliberately not here.
    pub connections: ConnectionLedger,
    /// How many gatherings each people has held (`connections::GatheringLedger`), the cumulative
    /// total the Telling diffs into `gatherings.held_this_turn`. **State, not derived**: nothing
    /// rebuilds a count of past meetings, and a restore that dropped it would read the whole
    /// history as one turn of new gatherings.
    pub gatherings: GatheringLedger,
    /// Every tribe, with its members, name and leader, and how many each people has formed
    /// (`tribe::TribeRegistry`). **State, not derived**: a tribe's identity and its leader persist
    /// across turns, and the Telling diffs the formation count.
    pub tribes: TribeRegistry,
    /// Every leader of every people (`leaders::LeaderRegistry`, #956). **State, not derived**: who
    /// they are, their experience and the post each holds.
    pub leaders: LeaderRegistry,
    /// Every settlement's stage (`settlement::SettlementStages`). **State, not derived**: the
    /// stored stage is the edge gate of the stage-reached event, and the capture publishes it
    /// before a restored world has run a turn.
    pub settlement_stages: SettlementStages,
    /// Every city and every band's join clock (`city::CityRegistry`, #865). **State, not derived**:
    /// a city's identity, its failing clock and the join clocks persist across turns.
    pub cities: crate::city::CityRegistry,
    /// Every road in the world, one record per tile, with its keeper and its position on the route
    /// branch. **State, not derived** — for a stronger reason than the ties above it: a road is *in
    /// the ground* and outlives the bands that wore it in, so there is nothing to rebuild one
    /// **from**. A checkpoint that dropped it would restore a world whose roads had never been
    /// walked, with every band's links silently back at the unrouted reach. Its
    /// `RouteTrafficLog` twin is genuinely derived — written and drained inside one stage — and is
    /// deliberately not here, which is `ContactsThisTurn`'s arrangement exactly.
    pub roads: RoadRegistry,
    /// Every improvement standing on a tile-kind branch, with its keeper and its position. **State,
    /// not derived**, for the road's reason: it is in the ground, and nothing can rebuild it.
    pub tile_improvements: TileImprovementRegistry,
    pub corruption: CorruptionLedgers,
    pub corruption_telemetry: CorruptionTelemetry,
    pub counter_intel: CounterIntelBudgets,
    pub crisis_telemetry: CrisisTelemetry,
    pub discovered_sites: DiscoveredSites,
    pub discovery_progress: DiscoveryProgressLedger,
    /// What practice credited each people last turn - the pace the knowledge screen quotes. **State,
    /// not derived**: a restored world is captured before it runs a turn, so a checkpoint that
    /// dropped it would publish a pace of zero on every load (`knowledge_practice`).
    pub knowledge_practice: crate::knowledge_practice::KnowledgePracticeThisTurn,
    pub espionage_missions: EspionageMissionState,
    pub espionage_roster: EspionageRoster,
    pub faction_inventory: FactionInventory,
    pub security_policies: FactionSecurityPolicies,
    /// Each people's Hospitality setting. Mutated only by `set_hospitality`, which is still state
    /// a rollback has to put back — the same reason `security_policies` rides here.
    pub hospitality: FactionHospitality,
    /// **Every pending dealing, and the counter its next id comes from** (`crate::dealings`). State:
    /// the goods of a dealing in flight have already left the sender, so a restore that dropped the
    /// book would strand a party in a camp with nobody waiting on it, and one that dropped the
    /// counter would re-issue an id a client still holds. Restored whole.
    pub pending_dealings: crate::dealings::PendingDealings,
    /// **Every battle in the world and the counter its next id comes from** (`crate::battle`). State:
    /// a battle in flight carries damage, orders and broken groups nothing can rebuild, and a
    /// restore that dropped the counter would re-issue an id a client still holds. Restored whole.
    pub battles: crate::battle::Battles,
    /// **The order of battle** (`crate::army`): the drafted units, their orders and requests, the
    /// faction ladders and the counter unit ids come from. State: nothing rebuilds a drafted unit.
    pub order_of_battle: crate::army::OrderOfBattle,
    /// **What each people has sighted of other peoples' armies** (`crate::army::sighting`). State:
    /// the next turn's edge trigger and `first_seen_turn` read it, and `unit_attack` is judged
    /// against it before any turn runs after a load.
    pub sighted_armies: crate::army::sighting::SightedArmies,
    /// **What each people has sighted of the wild packs** (`crate::army::pack_sighting`). State: the
    /// edge triggers and `first_seen_turn` read it, so a load must not re-announce every pack.
    pub sighted_packs: crate::army::pack_sighting::SightedPacks,
    /// **What each people thinks of each other, as its reasons** (`crate::goodwill`). State: credits
    /// accumulate over turns and nothing rebuilds them.
    pub goodwill: crate::goodwill::Goodwill,
    /// **What other peoples are known to think of each viewer**, and the turn it was reported.
    /// State for the same reason, and because the report clock must not move backwards across a
    /// restore.
    pub known_goodwill: crate::goodwill::KnownGoodwill,
    /// **How far each people trusts each other's promises, as its reasons** (`crate::word`).
    /// State: kept, broken and unpaid word accumulate over turns and nothing rebuilds them.
    pub peoples_word: crate::word::PeoplesWord,
    /// **Every treaty in force, keyed by the unordered pair of peoples** (`crate::treaties`). State:
    /// a treaty is a standing promise, so a restore that dropped it would quietly cancel it for
    /// both peoples.
    pub treaties: crate::treaties::Treaties,
    /// **Every hostility between two peoples** (`crate::hostility`). State: it gates what the two may
    /// ask of each other and cools on a clock nothing rebuilds.
    pub hostilities: crate::hostility::Hostilities,
    /// **Demands a people refused or ignored** (`crate::warn_off`). State.
    pub refused_demands: crate::warn_off::RefusedDemands,
    /// **Promises to leave a source** (`crate::warn_off`). State: automatic staffing honors them.
    pub leave_promises: crate::warn_off::LeavePromises,
    /// **Pay-to-stay contracts** (`crate::warn_off`). State: the goods may already be walking.
    pub stay_contracts: crate::warn_off::StayContracts,
    /// **Every people's past trades, newest last** (`crate::trade_history`). State: the event feed keeps
    /// twenty turns, so this is the only record of an older trade, and nothing rebuilds it.
    pub trade_history: crate::trade_history::TradeHistory,
    /// Every faction's name. **The save wins**: minted once by worldgen, then carried, so a pool
    /// edit never renames a saved world's factions.
    pub faction_names: crate::faction_names::FactionNames,
    /// **The roster itself.** It was a world static while it was built once per world; a cut-off
    /// group of bands now becomes a people of its own mid-game (`systems::independence`), so the
    /// roster moves with the turn and a rollback must put it back. Left out, a rewind past a
    /// break-away kept the grown roster and the replay grew it a second time — two peoples for one
    /// break, under two ids.
    pub factions: crate::orders::FactionRegistry,
    /// Every band's standing toward its people's heart (`systems::independence`). **State, not
    /// derived**: the lost-touch line is an edge read off the previous turn's reading, and the
    /// capture publishes the readings before a restored world has run a turn.
    pub hearts: crate::systems::HeartLedger,
    /// Every people's culture strength and every band's standing under another people's pull
    /// (`systems::culture_pressure`, #820). **State, not derived**: the asked / forced clocks run
    /// across turns, the `culture_pull` line is an edge read off the previous turn's entry, and the
    /// capture publishes the rows before a restored world has run a turn.
    pub culture_pressure: crate::systems::CulturePressureLedger,
    /// Every band's chief-proposal state (`chief_proposals`): the idle streaks, the "Not now" timers,
    /// the approved builds awaiting completion, the leader's pending order-met credits and the
    /// proposal on offer. **State, not derived**: the timers and the streak run across turns and the
    /// capture publishes the offer before a restored world has run a turn.
    pub chief_proposals: crate::chief_proposals::ChiefProposalBook,
    /// Every tribe's leader-proposal state (`tribe_proposals`, #863): the "Not now" timers and the
    /// proposal on offer. **State, not derived**: the timers run across turns and the capture
    /// publishes the offer before a restored world has run a turn.
    pub tribe_proposals: crate::tribe_proposals::TribeProposalBook,
    /// The peoples whose breeding the head-count freed for good (`lineage::FreeBreedingPeoples`,
    /// issue #691). **State, not derived**: the latch outlives the population that earned it, so
    /// nothing in a restored world can rebuild it.
    pub free_breeding: crate::lineage::FreeBreedingPeoples,
    /// **THE LIVE WORKINGS ON THE TWO DEPOSIT BRANCHES.**
    ///
    /// ⛔ **THE STOCK IS THE ONLY THING HERE THAT IS NOT DERIVABLE, and it is why this is state at
    /// all.** A deposit's capacity, its regrowth rate and its material's characteristics are all
    /// pure functions of the tile (`extraction.json`), re-read every turn — so retuning the table
    /// reaches a restored working and a restored working cannot carry stale terrain figures. What a
    /// checkpoint has to hold is **how much has been taken out** and **how far up the ladder the
    /// working has been raised**, neither of which anything can recompute.
    ///
    /// A registry entry exists only where a band has put a crew on one, so an untouched map
    /// checkpoints an empty map here — which is exactly right: a deposit nobody has worked stands
    /// at its capacity, and that is a derivation.
    pub deposits: DepositRegistry,
    pub forage: ForageRegistry,
    pub graze: GrazeRegistry,
    /// Belief on every place. **State, not derived**, for the road's reason: belief is in the
    /// ground and outlives the bands whose dead put it there, and it only ever grows — so there is
    /// nothing to rebuild it **from**. A checkpoint that dropped it would restore a world whose
    /// places had never buried anyone.
    pub belief: BeliefRegistry,
    pub great_discoveries: GreatDiscoveryLedger,
    pub great_discovery_readiness: GreatDiscoveryReadiness,
    pub great_discovery_telemetry: GreatDiscoveryTelemetry,
    pub herds: HerdRegistry,
    pub influencer_impacts: InfluencerImpacts,
    pub pending_crisis_seeds: PendingCrisisSeeds,
    pub pending_crisis_spawns: PendingCrisisSpawns,
    pub sedentarization: SedentarizationScore,
    /// The mobility score (#800) - `SedentarizationScore`'s roaming counterpart. State: the EMA
    /// remembers the legs walked, which nothing can recompute.
    pub mobility: MobilityScore,
    /// The opening outfitting window. **State, not derived**: nothing rebuilds it — the budget is a
    /// fact about the band that spawned, and `open` is a fact about whether a turn has run — so a
    /// checkpoint that dropped it would restore a turn-one world the player could no longer outfit,
    /// or re-open a window a later turn had already shut.
    pub starting_loadout: StartingLoadout,
    pub sentiment_bias: SentimentAxisBias,
    pub trade_telemetry: TradeTelemetry,
    pub victory: VictoryState,
    pub visibility: VisibilityLedger,
    /// Four resources whose *names* say derived, carried anyway.
    ///
    /// "Derived" is only safe if nothing **publishes** the value before the system that rebuilds it
    /// next runs. These four fail that test: `capture_snapshot` reads `SimulationMetrics.crisis`
    /// for the published crisis telemetry, `PowerGridState` for `power_metrics`,
    /// `HerdTelemetry` for the display herd list and `CrisisOverlayCache` for the crisis overlay —
    /// all in the same turn, and all written by systems that will not have run again by the time a
    /// restored world is next captured. `HerdTelemetry` is the sharpest case: it is a mid-system
    /// snapshot of herd biomass, not a pure function of `HerdRegistry`, so rebuilding it from the
    /// registry produces a *different* number rather than a stale one.
    ///
    /// **`CrisisOverlayCache` is the one a save load caught rather than a rollback.** A rollback
    /// republishes a stored ring entry, so the gap never showed; a load has no ring, and
    /// `publish_baseline_snapshot` captures the client's very first frame straight off the restored
    /// world with no turn in between. Left out, that frame carried a `0x0` heatmap against the live
    /// world's full-size one, and the client only got the real raster a turn later. It is not
    /// rebuildable at restore time either — the rebuild `advance`s every live crisis.
    pub metrics: crate::metrics::SimulationMetrics,
    pub power_grid: crate::power::PowerGridState,
    pub herd_telemetry: crate::fauna::HerdTelemetry,
    pub crisis_overlay: CrisisOverlayCache,
    /// **`FactionBooks` (#712) is the same failure in the supply arc**: rebuilt every turn by
    /// `balance_supply_networks`, but published as `SedentarizationState.books*` and read by the
    /// fixed-store deposits, so a load's first frame needs the reading. Only `readings` and
    /// `on_books` ride; the within-turn `touched` scratch restores empty.
    pub books: crate::writing::FactionBooks,
    /// **The logistics state (#1075)**: the snoozed asks, the queued
    /// moves not yet carried, and the open asks the last pass left (published, so a load's first
    /// frame needs them).
    pub logistics: crate::logistics::LogisticsState,

    // --- resources whose config is deliberately left behind ---
    /// The live crises, named by the archetype id each was seeded from. **Not the ledger itself**:
    /// an `ActiveCrisis` holds its `CrisisArchetypeRuntime` by value, so cloning the ledger would
    /// carry `crisis_archetypes.json` into the checkpoint and a rollback would reinstall it.
    pub active_crises: ActiveCrisisLedgerCheckpoint,
    pub culture: CultureManagerCheckpoint,
    pub influencers: InfluentialRosterCheckpoint,
    pub knowledge: KnowledgeLedgerCheckpoint,

    /// Previous-turn positions for the visibility corridor sweep, re-keyed from `Entity` to
    /// [`BandId`] so they survive the respawn.
    pub sweep_positions: Vec<(BandId, UVec2)>,
}

/// Read a checkpoint out of the world.
///
/// Pure: it takes `&World` and consults nothing else, so it is correct whether it runs every turn
/// or every hundredth.
pub fn capture_sim_state(world: &World) -> SimState {
    let mut tiles: Vec<TileRecord> = world
        .iter_entities()
        .filter_map(|entity| {
            let tile = entity.get::<Tile>()?;
            Some(TileRecord {
                tile: tile.clone(),
                power: entity.get::<PowerNode>().cloned(),
                food_module: entity.get::<FoodModuleTag>().cloned(),
                site: entity.get::<SiteTag>().cloned(),
            })
        })
        .collect();
    tiles.sort_by_key(|record| (record.tile.position.y, record.tile.position.x));

    // Tile entity -> position, so a band can name its home/current tile by coordinate.
    let tile_positions: HashMap<Entity, UVec2> = world
        .iter_entities()
        .filter_map(|entity| Some((entity.id(), entity.get::<Tile>()?.position)))
        .collect();

    // Band entity -> id, so an expedition's `home_band` and the sweep tracker can name bands.
    let band_ids_by_entity: HashMap<Entity, BandId> = world
        .iter_entities()
        .filter_map(|entity| Some((entity.id(), *entity.get::<BandId>()?)))
        .collect();

    let supply = world.resource::<SupplyNetworkMembership>();
    let mut bands: Vec<BandRecord> = world
        .iter_entities()
        .filter_map(|entity| {
            let cohort = entity.get::<PopulationCohort>()?;
            let id = *entity.get::<BandId>()?;
            // A band's `home` is always a tile in production — worldgen sets it, and an expedition
            // clones it from the band it left. If it ever is not, the checkpoint would record
            // `(0, 0)` and a rollback would put the band on a corner of the map with nothing said,
            // which is the quietly-plausible-and-wrong failure this whole format exists to remove.
            // Loud instead: a debug build stops, a release build says so and carries on.
            let home = tile_positions.get(&cohort.home).copied().unwrap_or_else(|| {
                log::error!(
                    "checkpoint.capture.band_home_is_not_a_tile band={} — recording (0, 0)",
                    id.0
                );
                debug_assert!(
                    false,
                    "band {} has a `home` that is not a tile; a checkpoint cannot key it by position",
                    id.0
                );
                UVec2::ZERO
            });
            let current = tile_positions
                .get(&cohort.current_tile)
                .copied()
                .unwrap_or(home);
            let mut stored = cohort.clone();
            stored.home = Entity::PLACEHOLDER;
            stored.current_tile = Entity::PLACEHOLDER;
            let expedition = entity.get::<Expedition>().map(|expedition| {
                let mut stored = expedition.clone();
                let home_band = band_ids_by_entity
                    .get(&expedition.home_band)
                    .copied()
                    .unwrap_or(BandId(0));
                stored.home_band = Entity::PLACEHOLDER;
                ExpeditionRecord {
                    home_band,
                    expedition: stored,
                }
            });
            Some(BandRecord {
                id,
                name: entity
                    .get::<BandName>()
                    .map(|name| name.0.clone())
                    .unwrap_or_default(),
                cohort: stored,
                home,
                current,
                labor: entity.get::<LaborAllocation>().cloned(),
                equipment: entity.get::<BandEquipment>().cloned().unwrap_or_default(),
                bench: entity.get::<BandBench>().cloned().unwrap_or_default(),
                resident: entity.contains::<ResidentBand>(),
                starting_unit: entity.get::<StartingUnit>().cloned(),
                travel: entity.get::<BandTravel>().copied(),
                expedition,
                flow_accumulator: entity
                    .get::<DemographicFlowAccumulator>()
                    .copied()
                    .unwrap_or_default(),
                supply: supply.membership_of(entity.id()),
                leadership: entity.get::<BandLeadership>().cloned().unwrap_or_default(),
                founding_walk: entity.contains::<crate::components::FoundingWalk>(),
            })
        })
        .collect();
    bands.sort_by_key(|record| record.id);

    let sweep = world.resource::<VisibilitySweepTracker>();
    let mut sweep_positions: Vec<(BandId, UVec2)> = band_ids_by_entity
        .iter()
        .filter_map(|(entity, id)| sweep.previous(*entity).map(|position| (*id, position)))
        .collect();
    sweep_positions.sort_by_key(|(id, _)| *id);

    SimState {
        tick: *world.resource::<SimulationTick>(),
        tiles,
        bands,
        band_ids: *world.resource::<BandIdAllocator>(),
        band_names: world.resource::<BandNameAllocator>().clone(),
        tribe_names: world
            .resource::<crate::tribe_names::TribeNameAllocator>()
            .clone(),
        active_crises: world.resource::<ActiveCrisisLedger>().checkpoint(),
        beat_ledger: world.resource::<BeatLedger>().clone(),
        capability_flags: *world.resource::<CapabilityFlags>(),
        command_events: world.resource::<CommandEventLog>().clone(),
        connections: world.resource::<ConnectionLedger>().clone(),
        gatherings: world.resource::<GatheringLedger>().clone(),
        tribes: world.resource::<TribeRegistry>().clone(),
        leaders: world.resource::<LeaderRegistry>().clone(),
        settlement_stages: world.resource::<SettlementStages>().clone(),
        cities: world.resource::<crate::city::CityRegistry>().clone(),
        roads: world.resource::<RoadRegistry>().clone(),
        tile_improvements: world.resource::<TileImprovementRegistry>().clone(),
        corruption: world.resource::<CorruptionLedgers>().clone(),
        corruption_telemetry: world.resource::<CorruptionTelemetry>().clone(),
        counter_intel: world.resource::<CounterIntelBudgets>().clone(),
        crisis_telemetry: world.resource::<CrisisTelemetry>().clone(),
        discovered_sites: world.resource::<DiscoveredSites>().clone(),
        discovery_progress: world.resource::<DiscoveryProgressLedger>().clone(),
        knowledge_practice: world
            .resource::<crate::knowledge_practice::KnowledgePracticeThisTurn>()
            .clone(),
        espionage_missions: world.resource::<EspionageMissionState>().clone(),
        espionage_roster: world.resource::<EspionageRoster>().clone(),
        faction_inventory: world.resource::<FactionInventory>().clone(),
        security_policies: world.resource::<FactionSecurityPolicies>().clone(),
        hospitality: world.resource::<FactionHospitality>().clone(),
        pending_dealings: world
            .get_resource::<crate::dealings::PendingDealings>()
            .cloned()
            .unwrap_or_default(),
        battles: world
            .get_resource::<crate::battle::Battles>()
            .cloned()
            .unwrap_or_default(),
        order_of_battle: world
            .get_resource::<crate::army::OrderOfBattle>()
            .cloned()
            .unwrap_or_default(),
        sighted_armies: world
            .get_resource::<crate::army::sighting::SightedArmies>()
            .cloned()
            .unwrap_or_default(),
        sighted_packs: world
            .get_resource::<crate::army::pack_sighting::SightedPacks>()
            .cloned()
            .unwrap_or_default(),
        goodwill: world
            .get_resource::<crate::goodwill::Goodwill>()
            .cloned()
            .unwrap_or_default(),
        known_goodwill: world
            .get_resource::<crate::goodwill::KnownGoodwill>()
            .cloned()
            .unwrap_or_default(),
        peoples_word: world
            .get_resource::<crate::word::PeoplesWord>()
            .cloned()
            .unwrap_or_default(),
        treaties: world
            .get_resource::<crate::treaties::Treaties>()
            .cloned()
            .unwrap_or_default(),
        hostilities: world
            .get_resource::<crate::hostility::Hostilities>()
            .cloned()
            .unwrap_or_default(),
        refused_demands: world
            .get_resource::<crate::warn_off::RefusedDemands>()
            .cloned()
            .unwrap_or_default(),
        leave_promises: world
            .get_resource::<crate::warn_off::LeavePromises>()
            .cloned()
            .unwrap_or_default(),
        stay_contracts: world
            .get_resource::<crate::warn_off::StayContracts>()
            .cloned()
            .unwrap_or_default(),
        trade_history: world
            .get_resource::<crate::trade_history::TradeHistory>()
            .cloned()
            .unwrap_or_default(),
        faction_names: world
            .get_resource::<crate::faction_names::FactionNames>()
            .cloned()
            .unwrap_or_default(),
        factions: world.resource::<crate::orders::FactionRegistry>().clone(),
        hearts: world
            .get_resource::<crate::systems::HeartLedger>()
            .cloned()
            .unwrap_or_default(),
        culture_pressure: world
            .get_resource::<crate::systems::CulturePressureLedger>()
            .cloned()
            .unwrap_or_default(),
        chief_proposals: world
            .get_resource::<crate::chief_proposals::ChiefProposalBook>()
            .cloned()
            .unwrap_or_default(),
        tribe_proposals: world
            .get_resource::<crate::tribe_proposals::TribeProposalBook>()
            .cloned()
            .unwrap_or_default(),
        free_breeding: world
            .get_resource::<crate::lineage::FreeBreedingPeoples>()
            .cloned()
            .unwrap_or_default(),
        deposits: world.resource::<DepositRegistry>().clone(),
        forage: world.resource::<ForageRegistry>().clone(),
        graze: world.resource::<GrazeRegistry>().clone(),
        belief: world.resource::<BeliefRegistry>().clone(),
        great_discoveries: world.resource::<GreatDiscoveryLedger>().clone(),
        great_discovery_readiness: world.resource::<GreatDiscoveryReadiness>().clone(),
        great_discovery_telemetry: world.resource::<GreatDiscoveryTelemetry>().clone(),
        herds: world.resource::<HerdRegistry>().clone(),
        influencer_impacts: world.resource::<InfluencerImpacts>().clone(),
        pending_crisis_seeds: world.resource::<PendingCrisisSeeds>().clone(),
        pending_crisis_spawns: world.resource::<PendingCrisisSpawns>().clone(),
        sedentarization: world.resource::<SedentarizationScore>().clone(),
        mobility: world.resource::<MobilityScore>().clone(),
        starting_loadout: world.resource::<StartingLoadout>().clone(),
        sentiment_bias: world.resource::<SentimentAxisBias>().clone(),
        trade_telemetry: world.resource::<TradeTelemetry>().clone(),
        victory: world.resource::<VictoryState>().clone(),
        visibility: world.resource::<VisibilityLedger>().clone(),
        metrics: world
            .resource::<crate::metrics::SimulationMetrics>()
            .clone(),
        power_grid: world.resource::<crate::power::PowerGridState>().clone(),
        herd_telemetry: world.resource::<crate::fauna::HerdTelemetry>().clone(),
        crisis_overlay: world.resource::<CrisisOverlayCache>().clone(),
        books: world
            .get_resource::<crate::writing::FactionBooks>()
            .cloned()
            .unwrap_or_default(),
        logistics: world
            .get_resource::<crate::logistics::LogisticsState>()
            .cloned()
            .unwrap_or_default(),
        culture: world.resource::<CultureManager>().checkpoint(),
        influencers: world.resource::<InfluentialRoster>().checkpoint(),
        knowledge: world.resource::<KnowledgeLedger>().checkpoint(),
        sweep_positions,
    }
}

/// Rebuild the world from a checkpoint.
///
/// ## Ordering
///
/// The passes below are ordered by *reference*, not by convenience, and the order is forced:
///
/// 1. tiles — everything else names a tile by position,
/// 2. bands — they resolve tile positions to the entities pass 1 created,
/// 3. expeditions and the visibility sweep — both name a **band** by [`BandId`], so they need the
///    map pass 2 built,
/// 4. resources, then the derived structures a system would otherwise rebuild a turn late.
///
/// There is no cycle: every reference points from a later pass to an earlier one. If a future
/// record needs something from a pass after it, that is a design problem to solve at the record,
/// not with a second resolution pass.
pub fn restore_sim_state(world: &mut World, state: &SimState) {
    // --- clear what the checkpoint owns -------------------------------------------------------
    for entity in owned_entities(world) {
        world.despawn(entity);
    }

    // --- pass 1: tiles ------------------------------------------------------------------------
    let mut tile_entities: HashMap<UVec2, Entity> = HashMap::with_capacity(state.tiles.len());
    for record in &state.tiles {
        let mut entity = world.spawn(record.tile.clone());
        if let Some(power) = &record.power {
            entity.insert(power.clone());
        }
        if let Some(tag) = &record.food_module {
            entity.insert(tag.clone());
        }
        if let Some(tag) = &record.site {
            entity.insert(tag.clone());
        }
        tile_entities.insert(record.tile.position, entity.id());
    }

    // --- pass 2: bands ------------------------------------------------------------------------
    let mut band_entities: HashMap<BandId, Entity> = HashMap::with_capacity(state.bands.len());
    for record in &state.bands {
        let Some(&home) = tile_entities.get(&record.home) else {
            warn!(
                target: "shadow_scale::sim_state",
                band = record.id.0,
                "checkpoint.restore.band_home_missing"
            );
            continue;
        };
        let current = tile_entities.get(&record.current).copied().unwrap_or(home);
        let mut cohort = record.cohort.clone();
        cohort.home = home;
        cohort.current_tile = current;

        let mut entity = world.spawn((
            cohort,
            record.id,
            // Unconditional, exactly like the id beside it: the name is what the band is called, and
            // a band restored nameless would be renamed by the client's fallback.
            BandName(record.name.clone()),
            record.flow_accumulator,
            record.equipment.clone(),
            record.bench.clone(),
            record.leadership.clone(),
        ));
        if let Some(labor) = &record.labor {
            entity.insert(labor.clone());
        }
        if record.resident {
            entity.insert(ResidentBand);
        }
        if let Some(marker) = &record.starting_unit {
            entity.insert(marker.clone());
        }
        if let Some(travel) = record.travel {
            entity.insert(travel);
        }
        if record.founding_walk {
            entity.insert(crate::components::FoundingWalk);
        }
        band_entities.insert(record.id, entity.id());
    }

    // --- pass 2b: supply-network membership --------------------------------------------------
    // Keyed by `Entity` in the live resource, so it is rebuilt against the entities pass 2 spawned.
    let mut supply = SupplyNetworkMembership::default();
    for record in &state.bands {
        if let Some(&entity) = band_entities.get(&record.id) {
            supply.restore_band(entity, &record.supply);
        }
    }
    world.insert_resource(supply);

    // --- pass 3a: expeditions -----------------------------------------------------------------
    for record in &state.bands {
        let (Some(expedition), Some(&entity)) = (&record.expedition, band_entities.get(&record.id))
        else {
            continue;
        };
        let Some(&home_band) = band_entities.get(&expedition.home_band) else {
            warn!(
                target: "shadow_scale::sim_state",
                band = record.id.0,
                home_band = expedition.home_band.0,
                "checkpoint.restore.expedition_home_missing"
            );
            continue;
        };
        let mut restored = expedition.expedition.clone();
        restored.home_band = home_band;
        world.entity_mut(entity).insert(restored);
    }

    // --- pass 3c: the visibility corridor sweep -----------------------------------------------
    let mut sweep = VisibilitySweepTracker::default();
    for (band, position) in &state.sweep_positions {
        if let Some(&entity) = band_entities.get(band) {
            sweep.record(entity, *position);
        }
    }
    world.insert_resource(sweep);

    // --- pass 4a: the tile registry -----------------------------------------------------------
    let grid_size = world
        .get_resource::<crate::resources::SimulationConfig>()
        .map(|config| config.grid_size)
        .unwrap_or_default();
    let registry_tiles: Vec<Entity> = state
        .tiles
        .iter()
        .filter_map(|record| tile_entities.get(&record.tile.position).copied())
        .collect();
    world.insert_resource(crate::resources::TileRegistry {
        tiles: registry_tiles,
        width: grid_size.x,
        height: grid_size.y,
    });

    // --- pass 4b: resources -------------------------------------------------------------------
    world.insert_resource(state.tick);
    world.insert_resource(state.band_ids);
    // **Installed outright, exactly as [`BandIdAllocator`] is one line above.** The checkpoint is the
    // authority on where every founding counter stood: the restore despawns each checkpoint-owned
    // band before respawning, so no living band holds a slot the checkpoint does not. Carrying a
    // higher live counter across would break the replay guarantee instead of protecting it — a band
    // re-founded while replaying the log from its origin has to re-mint the very name it held in the
    // run being replayed.
    world.insert_resource(state.band_names.clone());
    world.insert_resource(state.tribe_names.clone());
    world.insert_resource(state.beat_ledger.clone());
    world.insert_resource(state.capability_flags);
    // Installing the checkpoint's copy IS the truncation: the log is append-only, so the captured
    // copy is a prefix of the live one and everything appended after the checkpoint goes away.
    world.insert_resource(state.command_events.clone());
    world.insert_resource(state.connections.clone());
    world.insert_resource(state.gatherings.clone());
    world.insert_resource(state.tribes.clone());
    world.insert_resource(state.leaders.clone());
    world.insert_resource(state.settlement_stages.clone());
    world.insert_resource(state.roads.clone());
    world
        .resource_mut::<crate::routes::RoadRegistry>()
        .clear_build_scratch();
    world.insert_resource(state.tile_improvements.clone());
    world
        .resource_mut::<crate::tile_improvement::TileImprovementRegistry>()
        .clear_build_scratch();
    world.insert_resource(state.corruption.clone());
    world.insert_resource(state.corruption_telemetry.clone());
    world.insert_resource(state.counter_intel.clone());
    world.insert_resource(state.crisis_telemetry.clone());
    world.insert_resource(state.discovered_sites.clone());
    world.insert_resource(state.discovery_progress.clone());
    world.insert_resource(state.knowledge_practice.clone());
    world.insert_resource(state.espionage_missions.clone());
    world.insert_resource(state.espionage_roster.clone());
    world.insert_resource(state.faction_inventory.clone());
    world.insert_resource(state.security_policies.clone());
    world.insert_resource(state.hospitality.clone());
    world.insert_resource(state.pending_dealings.clone());
    world.insert_resource(state.battles.clone());
    world.insert_resource(state.order_of_battle.clone());
    world.insert_resource(state.sighted_armies.clone());
    world.insert_resource(state.sighted_packs.clone());
    world.insert_resource(state.goodwill.clone());
    world.insert_resource(state.known_goodwill.clone());
    world.insert_resource(state.peoples_word.clone());
    world.insert_resource(state.treaties.clone());
    world.insert_resource(state.hostilities.clone());
    world.insert_resource(state.refused_demands.clone());
    world.insert_resource(state.leave_promises.clone());
    world.insert_resource(state.stay_contracts.clone());
    world.insert_resource(state.trade_history.clone());
    world.insert_resource(state.faction_names.clone());
    world.insert_resource(state.factions.clone());
    world.insert_resource(state.hearts.clone());
    world.insert_resource(state.culture_pressure.clone());
    world.insert_resource(state.chief_proposals.clone());
    world.insert_resource(state.tribe_proposals.clone());
    world.insert_resource(state.cities.clone());
    world.insert_resource(state.free_breeding.clone());
    world.insert_resource(state.deposits.clone());
    world.insert_resource(state.forage.clone());
    world.insert_resource(state.graze.clone());
    world.insert_resource(state.belief.clone());
    world.insert_resource(state.great_discoveries.clone());
    world.insert_resource(state.great_discovery_readiness.clone());
    world.insert_resource(state.great_discovery_telemetry.clone());
    world.insert_resource(state.herds.clone());
    // **The per-turn build scratch is not state a restore may republish** - see
    // `HerdRegistry::clear_build_scratch`. Cleared on every source registry, load and rollback alike.
    world.resource_mut::<HerdRegistry>().clear_build_scratch();
    world
        .resource_mut::<crate::forage::ForageRegistry>()
        .clear_build_scratch();
    world
        .resource_mut::<crate::extraction::DepositRegistry>()
        .clear_build_scratch();
    world.insert_resource(state.influencer_impacts.clone());
    world.insert_resource(state.pending_crisis_seeds.clone());
    world.insert_resource(state.pending_crisis_spawns.clone());
    world.insert_resource(state.sedentarization.clone());
    world.insert_resource(state.mobility.clone());
    world.insert_resource(state.starting_loadout.clone());
    world.insert_resource(state.sentiment_bias.clone());
    world.insert_resource(state.trade_telemetry.clone());
    world.insert_resource(state.victory.clone());
    // The fog ledger is restored, not wiped. Wiping it used to be the only way to stop a rollback
    // leaking tiles discovered *after* the restore point, because `WorldSnapshot` did not carry the
    // ledger — but it also destroyed everything discovered *before* the checkpoint, permanently,
    // since fog memory is never re-derived. A checkpoint's ledger contains exactly what was known
    // then, which prevents the leak properly.
    world.insert_resource(state.visibility.clone());
    world.insert_resource(state.metrics.clone());
    world.insert_resource(state.power_grid.clone());
    world.insert_resource(state.herd_telemetry.clone());
    world.insert_resource(state.crisis_overlay.clone());
    world.insert_resource(state.books.clone());
    world.insert_resource(state.logistics.clone());

    // --- pass 4c: resources whose config must NOT come from the checkpoint --------------------
    // `restore_checkpoint` writes state and leaves the config field alone, so each of these keeps
    // whatever config is live now. That is the whole reason these four are not plain clones.
    //
    // The crisis ledger is the one that re-resolves by KEY rather than leaving a field alone: its
    // config sits by value inside each entry (`CrisisArchetypeRuntime`, `ModifierEffects`) rather
    // than behind a single handle, so the checkpoint carries ids and the catalogs live now supply
    // the tuning. Both catalogs are read before the ledger is borrowed mutably.
    let crisis_archetypes = world.resource::<CrisisArchetypeCatalogHandle>().get();
    let crisis_modifiers = world.resource::<CrisisModifierCatalogHandle>().get();
    world
        .resource_mut::<ActiveCrisisLedger>()
        .restore_checkpoint(&state.active_crises, &crisis_archetypes, &crisis_modifiers);
    world
        .resource_mut::<CultureManager>()
        .restore_checkpoint(&state.culture);
    world
        .resource_mut::<InfluentialRoster>()
        .restore_checkpoint(&state.influencers);
    world
        .resource_mut::<KnowledgeLedger>()
        .restore_checkpoint(&state.knowledge);

    // --- pass 4d: derived structures a system would otherwise rebuild a turn late -------------
    let herds = world.resource::<HerdRegistry>().clone();
    if let Some(mut density) = world.get_resource_mut::<crate::fauna::HerdDensityMap>() {
        density.rebuild(grid_size, &herds);
    }
    let effects = world.resource::<CultureManager>().compute_effects();
    world.insert_resource(effects);
}

/// The entities a checkpoint owns, and therefore the ones a restore replaces.
fn owned_entities(world: &mut World) -> Vec<Entity> {
    let mut owned: Vec<Entity> = Vec::new();
    let mut tiles = world.query_filtered::<Entity, With<Tile>>();
    owned.extend(tiles.iter(world));
    let mut cohorts = world.query_filtered::<Entity, With<PopulationCohort>>();
    owned.extend(cohorts.iter(world));
    owned
}

/// Set while a rollback is replaying turns forward from a checkpoint.
///
/// **A rollback is one publication and one history.** Replayed turns re-run the simulation, so they
/// must not also re-publish frames the client already applied, and must not push new entries into
/// the very rings the rollback is rewinding — a rollback that grew its own history could not
/// terminate. `capture_snapshot` and `record_checkpoint` are gated off this; `collect_metrics` and
/// `advance_tick`, which share their stage, are **not**, because the tick has to advance and
/// `SimulationMetrics` is checkpoint state the next turn reads.
#[derive(Resource, Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Replaying(pub bool);

/// Run condition: true on a normal turn, false while replaying forward.
pub fn not_replaying(replaying: Option<Res<Replaying>>) -> bool {
    !replaying.is_some_and(|replaying| replaying.0)
}
