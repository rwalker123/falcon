//! **A world as bytes, and back into a process where no worldgen has run.**
//!
//! [`crate::sim_state::restore_sim_state`] restores into the *same live `World`*, which still holds
//! the map worldgen built — the rasters, the province assignment, the curated gathering sites. A
//! save file has no such world underneath it, and `.claude/rules/core_sim/checkpoints.md` records
//! that the world-static bucket's reason carries exactly that expiry. This module collects it.
//!
//! ## The blob
//!
//! ```text
//! [ SAVE_MAGIC : 8 bytes ][ SaveHeader : one CBOR document ][ gzip( SavePayload : one CBOR doc ) ]
//! ```
//!
//! Three parts in that order so a **slot list can be built without decoding the payload**: the menu
//! reads the magic, then one small header carrying the turn number, the campaign label and the world
//! identity. Paying a full world decode per row to render a list is the thing the split exists to
//! avoid, and `ciborium` reads exactly one document from a reader, so the two documents cost nothing
//! to separate.
//!
//! **Only the payload is compressed**, which is the same split for the same reason: a header the
//! listing has to inflate before reading is a header the listing pays a decompressor for. Measured
//! on a 160x104 world, the payload goes 20,766,409 -> 1,257,874 bytes at
//! [`PAYLOAD_COMPRESSION_LEVEL`] — CBOR writes a field-name string per field per tile, so the
//! redundancy is enormous and gzip finds essentially all of it.
//!
//! ## Version mismatch is a refusal, not an attempt
//!
//! The repo ships no back-compat, so there is no migration code here **on purpose**. The point of
//! [`SAVE_FORMAT_VERSION`] is that a stale save is *rejected by a typed error naming both versions*
//! rather than fed to a decoder that will mis-read it into a plausible wrong world. The version is
//! checked before the payload is looked at.
//!
//! ## What is saved, and what is not
//!
//! Three different treatments, because "the world-static resources" is not one kind of thing:
//!
//! | Treatment | Resources | Why |
//! |---|---|---|
//! | **Saved** | [`ElevationField`], [`MoistureRaster`], [`HydrologyState`], [`ProvinceMap`], [`FoodSiteRegistry`], [`FoodSiteWaterBiasReport`], [`StartLocation`], [`WorldGenSeed`] | Ground truth that nothing can recompute — re-running worldgen would produce a *different map* if any tuning moved |
//! | **Rebuilt from the restored entities** | `TileRegistry`, `PowerTopology` | Both were `Entity`-bearing; a handle cannot cross a process. `restore_sim_state` already rebuilds the registry in its pass 4a |
//! | **Re-derived** | `BiomePalette` | A pure function of (preset, world seed, tile count), all three of which the save carries |
//! | **Re-resolved from live config by id** | [`StartProfileLookup`], `ActiveStartProfile`, `CampaignLabel`, `GreatDiscoveryRegistry` | Config in disguise. Saving them would reinstall the tuning that was live at capture, which is the second construction rule. `StartProfileLookup` is the *id itself*, and it rides in [`SaveHeader`] (`world.start_profile_id`) because a slot row needs it without a payload — so a copy in the payload would be a second authority for one string |
//!
//! `GenerationRegistry` and `GreatDiscoveryRegistry` need no work at all: `build_headless_app` fills
//! both from live config before any world exists, so a freshly built app already has them.

use std::io::{BufWriter, Cursor, Read};

use bevy::prelude::*;
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::{
    biome_palette::BiomePalette,
    config_fingerprint::ConfigFingerprint,
    heightfield::ElevationField,
    hydrology::HydrologyState,
    map_preset::MapPresetsHandle,
    mapgen::WorldGenSeed,
    orders::{FactionRegistry, TurnQueue},
    power::PowerTopology,
    provinces::ProvinceMap,
    resources::{
        FoodSiteRegistry, FoodSiteWaterBiasReport, MoistureRaster, SimulationConfig, StartLocation,
        TileRegistry,
    },
    sim_state::{capture_sim_state, restore_sim_state, SimState},
    start_profile::{
        resolve_active_profile, ActiveStartProfile, CampaignLabel, StartArchetypeAssignment,
        StartProfileLookup, StartProfileOverrides, StartProfilesHandle,
    },
};

/// Leading bytes of every save, checked before anything is decoded.
///
/// A fixed constant rather than a hash of anything: its only job is to answer *"is this one of
/// ours"* for a file the player picked, so that a JPEG produces "not a save" rather than a CBOR
/// parse error from somewhere in the middle of a world.
pub const SAVE_MAGIC: [u8; 8] = *b"SHDWSAV\x01";

/// Bumped whenever the encoded shape of [`SaveHeader`] or [`SavePayload`] changes.
///
/// There is no migration path by design — see the module note. A save from a different version is
/// refused with [`SaveError::VersionMismatch`].
///
/// **A field added to `SimState` is a shape change and must bump this**, which is the case that
/// actually arises: `SimState` gained `crisis_overlay` and the old blobs stopped being decodable.
/// Without a bump, `ciborium` fails on the missing field somewhere inside a world and the player is
/// told their save is `unreadable` — a sentence that describes corruption rather than the truth,
/// which is that this build reads a newer format. The bump is what turns that into an error naming
/// both versions.
///
/// | version | shape |
/// |---|---|
/// | 1 | the initial format |
/// | 2 | `SimState.crisis_overlay` added — a load published an empty crisis heatmap |
/// | 3 | `WorldStatics.start_profile` removed — written into every payload and never read back |
/// | 4 | the transfer counters on `PopulationCohort` and `LaborAllocation` became `TransferLedger` structs, and each gained a fodder twin — two `f32` totals per account replaced by four magnitudes split by link |
/// | 5 | `SimState.starting_loadout` became a **map of per-band windows** — one `open`/budget triple replaced by a `BandId`-keyed table carrying each band's supply and its standing take |
/// | 6 | `WorldStatics.factions` (`FactionRegistry`) gained `control` — the roster now carries how each faction is driven, and that map has no serde default, so without the bump a version-5 blob dies on the missing field inside the decoder and reads as `unreadable` rather than as the wrong version |
/// | 7 | `WorldStatics.start_location` (`StartLocation`) became a **per-faction map** — one `Option<UVec2>` replaced by a `FactionId`-keyed table, because worldgen now places every registered faction at its own start, and a rival founding a settlement must not move your marker |
/// | 8 | `SimState.victory` (`VictoryState.modes`) became a **per-faction map** — one mode list replaced by a `FactionId`-keyed table, because a victory threshold measures one people and the world's totals were scoring everybody's; `SimulationMetrics` gained its per-faction twins in the same change |
/// | 9 | `LaborAllocation` gained `last_pool_toe` — the five standing pools' settled tables of equipment, which the wire publishes as `PopulationCohortState.poolToe`. A band's whole allocation rides `BandRecord::labor`, so a version-8 blob has no such field and a bincode decode of one runs off the end of the record rather than reporting a version |
/// | 10 | `LaborAllocation` gained `last_pool_crew` — the four keeping pools' crew accounts, each a pair (`keepers` the turn settled the pool at, and how many of them its bill did not consume), which the wire publishes as `PopulationCohortState.poolCrew`. A band's whole allocation rides `BandRecord::labor`, so a version-9 blob has no such field and a decode of one runs off the end of the record rather than reporting a version |
/// | 11 | `BandBench` gained `last_started` — which recipe the band last started for each thing it makes, the fact the crafting ledger suggests from when an item has several recipes. The whole bench rides `BandRecord::bench`, so a version-10 blob has no such field |
/// | 12 | `LaborAllocation` gained `last_transfer_crossings` and `PopulationCohort` its per-turn twin `last_turn_transfer_crossings` — the cause-keyed crossings list beneath the transfer ledgers (issue #731), which the wire publishes as `PopulationCohortState.transferCrossings`. Both ride `BandRecord`, so a version-11 blob has no such field. In the same version `ExpeditionMission::Trade` gained `destination_faction` (it rides `ExpeditionRecord`), which a returned shipment's `TransferCause::ShipmentReturned` row names |
/// | 13 | `BandRecord` gained `supply` — the band's supply-network id, its own supply links (`poolingLinks` on the wire, name kept from the retired pooling) and its network's span, which the capture publishes as `PopulationCohortState.supplyNetworkId` / `poolingLinks` / `supplyNetworkSpanTiles`. The live resource is keyed by `Entity`, so it rides each band's record; a version-12 blob has no such field |
/// | 14 | Defection (#512): `SimState` gained `border_policies` (`FactionBorderPolicies`, each people's Open Borders setting) and `faction_names` (`FactionNames`, every faction's minted name — the save wins, so a pool edit never renames a saved world's factions), `Expedition` gained `defection_pull` (it rides `ExpeditionRecord`), and `PopulationCohort` lost `migration` with the whole-band knowledge migration it queued and gained `last_food_need` (what the meal was measured against, beside what was eaten). All three move `BandRecord`/`ExpeditionRecord`/`SimState`, so a version-13 blob does not decode |
/// | 15 | Site crews (#751): `BuildDeclaration` gained `priority` (the Build mark), `LaborAllocation` lost `last_quarrywork_demand` / `last_quarrywork_supplied` with the retired `quarrywork` pool and gained `last_keeping_issued` (the site crews' keeping-tool issues), `LaborTarget` lost `Agriculture` / `Husbandry` / `Quarrywork`, `ForagePatch` / `Herd` / `DepositSource` gained `upkeep_hands` and `upkeep_toe` (each people's keeping-tool lines), `PublishedBuildLeg` gained `starts_after` / `work_per_turn` and `DepositSource` gained `build_pace` (the keeping forecast's pace), and `ForagePatch` / `Road` / `DepositSource` gained `peak_rung` (the highest rung achieved since the position last stood at its base, which gates the loss Alert). All of them ride `BandRecord` or the registries in `SimState`, so a version-14 blob does not decode |
/// | 16 | `BandBench` gained `finished` — equipment the bench completed, parked until the top of the next turn stocks it into `BandEquipment` (issue #720). The whole bench rides `BandRecord::bench`, so a version-15 blob has no such field |
/// | 17 | `PopulationCohort` gained `founding_lines` — the set of unrelated families the band descends from (issue #687, `crate::lineage`), which the wire publishes as `PopulationCohortState.foundingLines`. The cohort rides `BandRecord`, so a version-16 blob has no such field |
/// | 18 | Food spoilage (#706): `LocalStore` holds food **by keeping class** in its own `food` map (`FoodMix`) instead of a `provisions` scalar among its goods, `PopulationCohort` gained `last_food_spoiled` (the turn's rot, the ledger identity's `spoiled` term), `WorkParty` / `Walker` gained `load_classes` / `classes` (what a caravan's load and each pack are made of) and `WorkParty` its forecast's `spoiled_rate_home` / `transit_keeps_turns`, and `LaborAllocation` gained `homeward` (stood-down parties still walking home, which outlive their rows); `WorkParty` gained `load_goods` and `fodder_rate_home` / `materials_rate_home`, and `Walker` `bulk` / `goods` (a far forage pack's fodder and materials). Every band store, expedition cargo and posting rides `BandRecord` / `ExpeditionRecord`, so a version-17 blob does not decode |
/// | 19 | `CommandEventEntry` gained `band` — the one band an event is about (`0` = none), which the wire publishes as `CommandEventState.band`; a refused `set_starting_loadout` names its band there (issue #723). The event log rides `SimState.command_events`, so a version-18 blob has no such field |
/// | 20 | `SimState` gained `belief` — the `BeliefRegistry`, belief on every place (issue #697, `crate::belief`). A version-19 blob has no such field |
/// | 21 | Band carry (#732): `LoadoutSupply::Grant` lost `kit_budget` / `material_budget` for one optional `carry_budget` (a load in `CarryLoad` units; `None` = the band's own carry, read live), `LoadoutSupply::Parent` gained the take's `carry_budget`, `LoadoutWindow` gained `dowry` (a splinter's food share and what has crossed), and `LaborAllocation` gained `last_food_left_behind` — the food ledger's long-move term. |
/// | 22 | The bench became a queue (#776): `BandBench` lost `recipe_id` / `progress` / `drawn` / `items_completed` for `orders` — an ordered list of `BenchOrder { recipe_id, count, made, progress, drawn }`, each carrying its own pass in flight — `KeepingIssue` gained `required` (a site crew's claim beside its issue, which the craft suggestions read), and `BandTravel` gained `departed` (whether a move order has taken its first step, where a long move sheds). All ride `BandRecord`, so a version-21 blob does not decode |
/// | 23 | The breeding ceiling (#688): `FertilityFactors` gained `ceiling` (the fourth fertility factor) and `PopulationCohort` gained `last_breeding` (the band's breeding population and its ceiling, `crate::lineage::BreedingReading`), which the wire publishes as `PopulationCohortState.fertilityCeiling` / `breedingPopulation` / `breedingCeiling`. The cohort rides `BandRecord`, so a version-22 blob has no such fields |
/// | 24 | `PopulationCohort` gained `belief_anchor` — the one belief tile a band remembers as its ancestors' place, which the culture morale term reads (issue #699, `.claude/rules/core_sim/belief.md` → "The culture morale term"). The cohort rides `BandRecord`, so a version-23 blob has no such field |
/// | 25 | `PopulationCohort` gained `last_belief_relay_hops` — the kin-relay hop count the culture term was priced from this turn (issue #699), which the wire publishes as `PopulationCohortState.beliefRelayHops`. The cohort rides `BandRecord`, so a version-24 blob has no such field |
/// | 26 | Independence (#284): `FactionRegistry` moved from `WorldStatics.factions` to `SimState.factions` — the roster grows mid-game when a cut-off group of bands becomes its own people, so it rewinds with the turn — and `SimState` gained `hearts` (`HeartLedger`, every band's standing toward its people's heart). `CommandEventKind` gained `BandBrokeAway` and `LostTouch`, appended. |
/// | 27 | The ancestor pull (#701): `CultureManagerCheckpoint` gained `applied_band_pull` (the pull the last reconcile applied to each band, which the wire publishes as `PopulationCohortState.cultureAncestorPull`) and `SedentarizationEntry` gained `belief_points` (the belief input's raw points, published as `SedentarizationState.beliefPoints`). A version-26 blob has neither |
/// | 28 | Predators name themselves (#701 follow-up): `Herd` gained `predator_eaten_this_turn` and `predator_eaten_by` — what predators drew off the herd this turn and which species drew most — which `BuildGate::PredatorsAteGrowth` is judged on and the herd telemetry publishes as `predatorEaten` / `predatorEatenBy`. The herd rides the checkpoint, so a version-27 blob has neither |
/// | 29 | Food rots at the end of its shelf life (#706): `FoodMix` holds each keeping class as age-stamped `FoodBatch` lots (`class -> [{age, amount}]`, oldest first) instead of one amount per class, so every band's larder, every party pack and every in-flight cargo serializes its lots; `LaborTarget::Hunt` gained `move_with_herd` (migration mode, #797), required on a decode. |
/// | 30 | Another people's lines count only while in touch (#691): `SimState` gained `free_breeding` (`FreeBreedingPeoples`, the peoples whose breeding the head-count freed for good), and `BreedingReading` (carried on `PopulationCohort::last_breeding`) gained the `members` and `peoples` rows the wire publishes as `PopulationCohortState.breedingMembers` / `breedingPeoples`. A version-29 blob has neither. |
/// | 31 | Culture over a connection (#702): `CultureManagerCheckpoint` gained `applied_contact_pull` (each band's strongest contact-drift pull, published as `PopulationCohortState.cultureDriftSourceBand` / `cultureDriftAxis` / `cultureDriftDelta`). A version-30 blob lacks it |
/// | 32 | Break-away warning (#702): `CultureManagerCheckpoint` gained `break_away_risk` (the bands that may break away over their culture, published as `PopulationCohortState.cultureBreakAwayRisk`). A version-31 blob lacks it |
/// | 33 | Auto-craft (#779): `BandBench` gained `auto` (the per-band toggle) and `auto_skipped` (the item ids the player skipped while auto waited on them), and `BenchOrder` gained `auto` (whether auto-craft queued it); `LaborAllocation` gained `last_queued_build_toe` (the tools each queued build behind the head will need, which the craft suggestions read). The bench rides `BandRecord::bench` and the allocation `BandRecord::labor`, so a version-32 blob has none of them |
/// | 34 | Hunting by need (#798): `LaborAssignment` gained `muster_crew` — the hands a need row (a hunt row in migration mode) sends next turn, the fact the labor pass restamps at its foot. A version-30 blob has no such field. and `planned_crew` — the meal-sized crew the row would send, sending or waiting, which the craft suggestions equip ahead of the hunt. A version-33 blob has neither. |
/// | 35 | Breeding shed (#690): `BreedingReading` (carried on `PopulationCohort::last_breeding`) gained `faction`, the people the pre-pass grouped the band as, so the shed can skip a band that changed people later in the turn. |
/// | 36 | `WorldIdentity` gained `archetype_counts` — the per-archetype rival counts the world was built with (`(archetype id, count)` in catalog order), so a load rebuilds the transient faction-to-archetype assignment and a later `ResetMap` carries the same split. A version-35 header lacks it |
/// | 37 | Rejoining walks: `HomewardWalk` gained `rejoins_row` — a stood-down walk whose row survived (its source drifted back inside the apron) keeps its hands on that row and rejoins it when it lands, instead of being counted a second time as a plain walker. `LaborAllocation::homeward` rides the allocation, so a version-36 blob does not decode |
/// | 38 | The wear forecast (#778): `BandEquipment` gained `wear_window` - the condition each item was charged, per turn, over the last `equipment.json` `wear_forecast.window_turns` turns, which the "coming up" craft suggestions average into a rate. The ledger rides `BandRecord::equipment`, so a version-37 blob lacks it |
/// | 39 | Stationed party (#774): `Expedition` gained `station_reports` (the reports a stationed party has sent home and not yet landed, each with its landing turn) and `ExpeditionMission` / `ExpeditionPhase` gained `Station` / `Stationed`; `PopulationCohort` gained `fed_party_workers` (the working-age people a band fed out in the field at the turn's meal). All of them ride `ExpeditionRecord` / `BandRecord`, so a version-38 blob does not decode |
/// | 40 | A traveling party aims at what its people know: `Expedition` gained `aim` (the tile a Station / Trade party is walking toward, `None` for every other verb), riding `ExpeditionRecord` whole, so a version-39 blob does not decode |
/// | 41 | `LaborAllocation` gained `last_pool_toe_head` — the queue entry the builders' `last_pool_toe` lines were struck for, which the wire compares with the live head before publishing them; it rides `BandRecord::labor` whole, so a version-40 blob does not decode |
/// | 42 | The mobility score (#800): `SimState` gained `mobility` (`MobilityScore`, per-faction EMA score and its two raw point components), which the wire publishes as `MobilityState`; a version-41 blob has none, so it does not decode |
/// | 43 | The sedentarization score itemized: `SedentarizationEntry` gained `domestication_points`, `surplus_points`, `land_points` and `population_points` beside `belief_points` (each input's raw pre-EMA points), which the wire publishes as `SedentarizationState.domesticationPoints` / `surplusPoints` / `landPoints` / `populationPoints`. A version-42 blob has none |
/// | 44 | Whole-kit orders (#780): `BenchOrder` gained `kit_order` (the kit order a part belongs to, `0` = none) and `BandBench` gained `kit_orders` (each live kit order's id, kit, kit count and made-so-far) and `next_kit_order` (the id counter). They ride `BandRecord::bench`, so a version-43 blob does not decode |
/// | 45 | Culture pressure (#820): `SimState` gained `culture_pressure` (`CulturePressureLedger`, every people's culture strength and every band's standing under another people's pull, with the asked / forced clocks). `CommandEventKind` gained `CulturePull`, appended. A version-44 blob has neither |
/// | 46 | The ladder's identities are config strings (#175): `RungStanding` (stamped on every `ForagePatch`, `Herd`, `Road` and `DepositSource`) holds `held` / `raising` as `RungId` (serialised as the `branch:id` wire key, not an enum variant) and gained `held_order`, `traits` and `raising_traits`; `BuildJob::Rung(Improvement)` became `BuildJob::Climb(RungId)`; the plant branch's third rung is renamed `plant:field` -> `plant:farm`; `SimState` carries `tile_improvements`, `LaborTarget::Tile` joins the labor rows and `BuildSource::Tile` the queue's sources; a `Herd` carries `breeding_gain` (the regrowth multiplier its owner's Selective breeding lesson gives it). A version-45 blob names its rungs as enum variants, so it does not decode |
/// | 47 | Offers (#233): `SimState` gained `pending_dealings` (`PendingDealings`, the pending-dealing book and its next-id counter), `FactionBorderPolicies` gained `accept_own_gifts` (each people's standing answer to a gift from its own people), `ExpeditionMission::Trade` gained `terms` (`ShipmentTerms`: gift, offer, agreed with its return and dealing, or returned), `Dealing` gained `agreement` (a proposal's or counter's legs and ends) and `party_workers` (an offer's waiting party's workers), `Expedition` gained `scout_pack` (a scout's strangers order, chosen stranger, resume tile, spent flag, handover and returned flag), `SimState` gained `goodwill` (`Goodwill`, each people's opinion of each other as per-source components) and `known_goodwill` (`KnownGoodwill`, what other peoples are known to think of each viewer), and `Expedition` / `StationReport` gained `goodwill_news` / `goodwill` (the opinions a party carries home), and treaties (#233): `SimState` gained `treaties` (`Treaties`, each unordered pair of peoples' road-rights / open-borders / agreed-trade terms), `FactionBorderPolicies` gained its per-people `overrides`, `Dealing` gained `treaty` (a treaty proposal's terms and carrier), `ShipmentTerms` gained `Envoy` (the terms an envoy posts and, once answered, the answer it carries home) and `Expedition` gained `exchange_return` (what an agreed-trade bundle paid, walking home), and `Connection` / `Sighting` gained `subject_faction` (the people the subject belonged to when last seen — clock 1, beside `subject_name`; the ledger rides `SimState`, and a party's `pending_contacts` / `station_reports` sightings ride `ExpeditionRecord`) — and trade history (#233): `SimState` gained `trade_history` (`TradeHistory`, each people's past trades, capped per people), `ForagePatch` / `Herd` gained `builder_band` (the band whose work last advanced the build meter), and `Dealing` gained the `reply` kind (an accepted offer the sender takes or declines) — the mission and the party ride `ExpeditionRecord` whole, so a version-46 blob does not decode |
/// | 48 | A chief emerges (#859): `BandRecord` gained `leadership` (`BandLeadership`: the practice a band has banked from directed work that succeeded, and its `BandLeader` -- name, kind and the turn it emerged -- once it has one). `CommandEventKind` gained `LeaderEmerged`, appended. A version-47 blob has neither |
/// | 49 | The storage branches (#708): `TileImprovementRegistry` gained `bands` (`BandImprovementRegistry`, the improvements a band holds at its camp, keyed `(BandId, branch)`), `LaborTarget::Band` joins the labor rows and `BuildSource::Band` the queue's sources, `SourceKind` gained `Band`, and the ladder gained the `camp_stores` and `food_stores` branches. A version-48 blob has no band registry and names no such branch, so it does not decode |
/// | 50 | Kept food teaches storage (#708): `PopulationCohort` gained `last_food_kept`, the food the band's meal ate from lots it had kept at least `storage_kept_age_turns`, which `rot_band_larders` reads beside the rot to pay the storage lesson. A version-49 blob has no such field and is refused. |
/// | 51 | Kept food counts larder time (#708): `FoodBatch` gained `stored`, the turns a lot has sat in the band's own larder, separate from its spoilage `age` (which a caravan pack's walk advances). The kept rule reads `stored`, so a far hunt's meat is not kept at its first meal. A version-50 blob has no such field and is refused. |
/// | 52 | Gatherings (#698): `SimState` gained `gatherings` (`GatheringLedger`, the cumulative count of gatherings each people has held, which the Telling diffs into `gatherings.held_this_turn`). `CommandEventKind` gained `GatheringHeld`. A version-51 blob has no such field |
/// | 53 | The sim staffs every source from the player's floor (#871): `LaborAssignment` gained `max_workers` (the most the player allows on the row; `None` = no Max) and `staffing` (`StaffedCrew`: the keepers, kitted and bare hands the passes put on the row and the hold, reach and useful crews they were sized to). A staffed row's `workers` is the sim's count, restaffed every turn from the Max. The allocation rides `BandRecord::labor`, so a version-52 blob does not decode |
/// | 54 | The dig row shows its load (#871): `WorkParty` gained `pack_units` (the units of the row's material one pack carries) and `load_home_in` (turns to the next landing, counting the wait for a pack to fill), stamped each turn and published on `LaborAssignment`. A version-53 blob has neither and is refused. |
/// | 55 | Builds join the site's crew (#872): the build queue is gone. `LaborAllocation` gained `builds` (each declared build as a `BuildDeclaration`: its source and its job, with no order and no head) and `build_crews` (the hands each build was dealt this turn, kitted and bare, with the rung's cap) and lost `build_queue`, `last_pool_toe`, `last_queued_build_toe` and the `Builders` row; `LaborTarget::Builders` and `BuildQueueEntry` are deleted, and `last_build_toe` carries each build's own tool line. The allocation rides `BandRecord::labor`, so a version-54 blob does not decode |
/// | 56 | Tribes (#861): `SimState` gained `tribes` (`TribeRegistry`: every tribe with its id, people, name, member bands and leader, and the cumulative tribes each people has formed, which the Telling diffs into `tribes.formed_this_turn`). `CommandEventKind` gained `TribeFormed`, `TribeBandJoined`, `TribeBandLeft` and `TribeDissolved`, appended. A version-55 blob has neither |
/// | 57 | Scouting is a range (#875): `LaborAssignment` gained `scouting_range` (the tiles past the local range the player asked to see; the Scout row exists exactly while it is above zero) and `scouting_reach` (the tiles the staffed scouts reach), and `PopulationCohort` gained `predators_kept_off` (the wild predator packs the band's watched ring kept off this turn). The Scout row's crew is the sim's, restaffed every turn. The allocation rides `BandRecord::labor`, so a version-56 blob does not decode |
/// | 58 | Cohesion (#700): `PopulationCohort` gained `last_cohesion` (`CohesionReading`: the band's opening head-count and the cohesion ceiling the cohesion morale term was priced from, published as `PopulationCohortState.cohesionHeadcount` / `cohesionCeiling`), and `MoraleContributions` gained `cohesion` and `fresh_water` (published as `moraleCohesion` / `moraleFreshWater`) — both ride `BandRecord::cohort`, so a save and a rollback keep the reading the frame shows. |
/// | 59 | The storage pit is its band's second larder (#709): `TileImprovement` gained `owner` (the band that owns it as a store), `contents` (the aged food lots it holds) and `spoiled_this_turn`; `PopulationCohort` gained `last_food_into_store` / `last_food_from_store` (the food ledger's two store terms). The improvement registry rides `SimState::tile_improvements` and the cohort rides `BandRecord::cohort`, so a version-58 blob does not decode |
/// | 60 | A camp-kill hunt is held to the kit items that bind a kill: `StaffedCrew` gained `camp_kill` (the hunt's herd stood within the apron when it was staffed) and `bare_idle` (an unarmed hand adds nothing on the row, which makes its kit ask the hold crew). It rides `LaborAssignment::staffing` on `BandRecord::labor`, so a version-59 blob does not decode |
/// | 61 | Mined materials are kept on hand (#874): `LaborAllocation` gained `keep_on_hand` (the band's per-material target and priority), `last_road_material_bill`, `last_build_material_draw` (two seams of the band's material draw, read by next turn's staffing) and `last_keep_site`; it rides `BandRecord`, so a version-60 blob does not decode |
/// | 62 | Band orders (#860): `LaborAllocation::keep_on_hand` and `keep_owned` are replaced by `orders` (per kind id, a `BandOrder`: target, priority and `OrderOwner` Chief or Player) and gained `unannounced_takeover` (the kinds a chief's arrival took over that the feed has not said yet); it rides `BandRecord`, so a version-61 blob does not decode |
/// | 63 | Materials are ordered stand by stand (#860): a dig row joins `LaborAllocation::order_rows` (key `d:<material>:<x>,<y>`), and a chief-owned material's chief rows are the ones listed there; a version-62 blob read its dig rows as the chief's by ownership alone, so it does not decode |
/// | 64 | Band orders publish what holds them up (#860): `LaborAllocation` gained `keep_reach` (per order kind, what its chief-available sites can give a turn against its want) and `order_pool` (the hands the sim may staff, as the last managing pass read them); a version-63 blob does not decode |
/// | 65 | A row's crew targets are capped at its tile's room (#860): `StaffedCrew` gained `tile_short` (the heads the tile could not fit), which rides the row's staffing; a version-64 blob does not decode |
/// | 66 | A tribe's closeness is a points bank that fills only while a leader exists (#861): `TribeRegistry::shared_history` is replaced by per-pair `points` (banked points on the `tribe_score_threshold` scale, faded by `tribe_points_fade_turns`); a version-65 blob does not decode |
/// | 67 | The animal ladder pays as it is built: `RungStanding` (stamped on every `ForagePatch`, `Herd`, `Road` and `DepositSource`) gained `built`, the fraction of the raising rung's job banked whatever its partial-credit mode, which a herd's handling terms read. A version-66 blob lacks it |
/// | 68 | The bench runs several orders at once (#873): `BandBench` gained `first_call` (where the staffable hands went before pass 2: scouts, keepers, builders, High-order crafters, hold crews) and `hold_losses` (which High order took a row's hold-crew hands), which a crewless order's published reason names; a version-67 blob lacks it |
/// | 69 | A split's founding walk lays a full trail (`docs/plan_far_kin.md`): `BandRecord` gained `founding_walk` (the band is on its founding walk until its first move order completes) and `Expedition` gained `launch_tile` (the tile a party left from, which a delivery between kin measures its trip from for the messengers lesson). A version-68 blob lacks both and is refused. |
/// | 70 | The band judges its leader (#710): `MoraleContributions` gained `leadership` (published as `moraleLeadership`), and `PopulationCohort` gained `last_leadership` (`LeadershipReading`: the met and falling order counts and the hunger flag the culture drift and the Telling read); a version-69 blob lacks them |
/// | 71 | A chief proposes a build and the player approves it: `SimState` gained `chief_proposals` (`ChiefProposalBook`: per band the idle streak, the "Not now" timers, the approved builds awaiting completion, the leader's pending order-met credits and the proposal on offer); a version-70 blob lacks it |
/// | 72 | A tribe levies its bands (#862): `Tribe` gained `works`, `levy`, `scouting_range` and `carriers`, and `LaborAssignment` gained `for_tribe` and `scouting_stretch`; a version-71 blob lacks them |
/// | 73 | A scenario can name the plants of a tile: `Tile` gained `flora_override` (sorted, deduplicated species keys, `None` where worldgen set nothing), which `forage::tile_flora_composition` realizes the biome's basket from instead of the seeded subset. The tile rides `TileRecord`, so a version-72 blob lacks it |
/// | 74 | Food ages at the source: a work party's load is `WorkParty::load`, FIFO `Lot`s (age, cargo, bulk, classes, goods) in place of the four load scalars, and a `Walker` carries its pack's `lots` in place of `cargo` / `classes` / `bulk` / `goods`; a `HomewardWalk`'s `classes` became `aged` (food by the age it had kept when the walk began). A version-73 blob does not decode. |
/// | 75 | Settlements are derived (#176): `SimState` gained `settlement_stages` (`SettlementStages`: each band's own stage and each tribe's, the edge gate of the city event) and lost `settlements` (the `Settlement` / `TownCenter` components are deleted); `SedentarizationEntry` lost `stage`; `CommandEventKind` lost `FoundSettlement` and `SedentarizationPrompt` and gained `SettlementStageReached`; the `food_stores:granary` rung exists. A version-74 blob does not decode |
/// | 76 | The tribe leader proposes tribe works (#863): `SimState` gained `tribe_proposals` (`TribeProposalBook`: per tribe the "Not now" timers and the proposal on offer); a version-75 blob lacks it |
/// | 77 | A tribe member's unwatched side passes to the other members: `LaborAllocation` gained `scout_lending` (`ScoutLending`: the band's own scouts and tiles, what it could still lend, and the heads lent and borrowed); a version-76 blob lacks it |
/// | 78 | Belief carries its sources (#703): `BeliefRegistry` holds per-tile `BeliefSources` (`deaths`, `gatherings`, `improvements`) in place of one scalar, so `SimState.belief` changes shape. A version-77 blob does not decode |
/// | 79 | The Telling hears a stalled band (`lineage.breeding_capped`): `BreedingReading` (carried on `PopulationCohort::last_breeding`) gained `capped` (true when the breeding ceiling cut that turn's births). A version-78 blob does not decode |
/// | 80 | The chief's listing leaves room for the bench: `BenchOrder` gained `crew_dealt` (the crew the staffing's deal gave the order before a posted party kept its hands) and `crew_kit_wanted` (the crew the kit step sized it to), which `BandBench::claimed_total` sums into the chief's hand check and the food order's head budget, and `BuildCrew` gained `tool_crafters_short` (the build in turn waits on a kit order that is under its crew); a version-79 blob lacks it |
/// | 81 | The chief's jobs are dealt in the order they were taken on: `LaborAllocation` gained `commit_order` (the keys of the declared builds and the chief's listed food rows, oldest first); a version-80 blob lacks it |
/// | 82 | A chief food row is held at the crew it was taken on at, and the builds the chief took on are told from the player's: `LaborAllocation` gained `commit_crews` and `chief_builds`; a version-81 blob lacks them |
/// | 83 | A new-ground offer may retire the poorest chief food sites: `BandProposals` gained `retires` (the source keys of the rows the offer on screen retires); a version-82 blob lacks it |
/// | 84 | The band's hands are dealt closest site first: `LaborAllocation` lost `commit_order`, `commit_crews` and `chief_builds`, `BuildCrew` lost `fed_first` and `tool_crafters_short`, `BandBench` lost `first_call` and `hold_losses`, `BenchOrder` lost `crew_dealt` and `crew_kit_wanted`; a version-83 blob carries them |
/// | 85 | The chief's land warning: `BandProposals` gained `advice` and `land_shortfall_turns`; a version-84 blob lacks them |
/// | 86 | A band with no leader is staffed by main's passes again (`leaderless_staffing`): `BuildCrew` regained `fed_first`, `BandBench` regained `first_call` and `hold_losses`; a version-85 blob lacks them |
/// | 87 | A hex has no worker cap: `StaffedCrew` lost `tile_short` (the heads a tile could not fit); a version-86 blob carries it |
/// | 88 | The books reading is checkpoint state (#712): `SimState` gained `books` (`FactionBooks`: per people its `BooksReading` and the granaries on its books), which the snapshot publishes as `SedentarizationState.books*`, so a loaded world's first frame carries it; a version-87 blob lacks it |
/// | 89 | A city grows out of a tribe (#865): `SimState` gained `cities` (`CityRegistry`: every city with its wards, seat, mayor, failing clock and ward focus, every band's join clock, the teaching marks) `SettlementStages` gained `city_candidates`, and `LaborAllocation.food_focus_turns` is saved (a ward focus's extra food turns, read before `advance_ward_focus` restamps it); a version-88 blob lacks them |
/// | 90 | A settlement's progress toward its next stage: `SettlementStages` gained `progress_tribes` and `progress_bands` (`StageProgress`: the people, store rung, food and belief the next row asks and the settlement holds, parked by `advance_settlements`, published on `PopulationCohortState.settlementProgress`); a version-89 blob lacks them |
/// | 91 | Battles (#850): `SimState` gained `battles` (`Battles`, every battle and its id counter), `BattleGroup` gained `break_point`, `LaborAllocation` gained the Warrior card's `army_defence_share`, `militia_call` and `pursue`, and `FaunaConfig` species gained `speed` / `battle_success` (config only); a version-90 blob lacks them |
/// | 92 | Battles layer (#850): `Contingent` holds `cohorts` (standing and tiredness) instead of one `standing`, `BattleGroup` gained `front` and `skill`, `Battle` gained `surprise`, `Herd` gained `previous_pos`, and `LaborAllocation` gained `front_order` and the band's `skill` (`BandSkill`); a version-91 blob lacks them |
/// | 93 | The order of battle (#850): `SimState` gained `order_of_battle` (`Unit`s, the per-faction ladders and the id counter), and `LaborAllocation` lost `army_defence_share`, `pursue` and `front_order` to the band's Home unit's orders; a version-92 blob lacks the first and carries the others |
/// | 94 | War between peoples (#850): a drafted `Unit` gained `march` (`UnitMarch`: the band it is sent against, its name and the march phase), and `ExpeditionMission` gained `Attack` (the party that carries an away unit, so an `ExpeditionRecord` can hold it); a version-93 blob lacks the first and cannot name the second |
/// | 95 | War between peoples, the sim half (#850): `Battle.attacker` became `Attacker` (`Pack { herd }` or `Unit { faction, unit }`, where it was the herd id string); `GroupKind` gained `Unit`; `BattleGroup` gained `unit` (the unit that fights as the group); `MarchPhase` gained `Engaged`, `AwaitingVictory { since_turn }` and `Returning` beside `Marching` and `Arrived`; `CommandEventKind` gained `CampRaided`, `CampRazed` and `CampConquered`; `TransferCause` gained `Plunder` (wire code 11); a version-94 blob holds a pack attacker as a bare string and lacks the rest |
/// | 96 | Armies that meet on the way (#850): `Battle.camp` became `Battle.site` (`BattleSite::Camp(band)` or `Field { tile }`), `BattleGroup` gained `holds_side`, and `MarchPhase` gained `Meeting { returning }`; a version-95 blob names its camp as a bare band id |
/// | 97 | Sighting is a decision (#850): `SimState` gained `sighted_armies` (`SightedArmies`), `UnitMarch.target` and `ExpeditionMission::Attack.target` became `MarchTarget` (`Band` or `Army { faction, unit }`), `Unit` gained `sally`, and `CommandEventKind` gained `ArmySighted`; a version-96 blob names a march target as a bare band id |
/// | 98 | Last-seen armies (#850): `SightedArmy` gained `prev_tile`, `level`, `level_word`, `status`, `in_sight` and `last_seen_turn`, and `SightedArmies` gained `positions` (every away unit's tile as of the last sweep); a version-97 blob lacks them |
/// | 99 | Camp under attack (#850): `MarchPhase` gained `AtGates { since_turn }`, `Unit` gained `full_strength` and `last_battle` (`LastBattle`), `Battle` gained `round_log`, `ScoutPack` gained `follow` (`ScoutFollow`), and `PopulationCohort` gained `pending_war_shock`; `CommandEventKind` gained `ArmyClosing` and `ArmyAtGates`; a version-98 blob lacks them |
/// | 100 | Scouts and wounds (#850): `PopulationCohort` gained `wounds` (`WoundLedger`: wounded buckets by turns left, the unfit and unable-to-work counts and their fractional accrual), `SightedArmy` gained `kind` (army or recon party) `scouts_sighted` joined the event kinds and `MarchTarget` gained `Recon`; a version-99 blob lacks them |
/// | 101 | Governments raise soldiers (#968): the order of battle is one tree under the people's box (`UnitKind` is `Root`, `Guard`, `Unit`, `Squad`, `WarParty`; `Band` and `Home` are gone), a `Unit` gained `level`, `band` (home band), `tribe`, `city` and `sent`, `OrderOfBattle` gained `learned` and `battles_fought` per faction, `LaborAllocation` gained `militia` (a count, replacing `MilitiaCall`), and the Warrior row is a levy row dealt from the tribe or city levy; a version-100 blob lacks them |
/// | 102 | A fork answer is a setting until the turn resolves (#970): `PendingFork` gained `answered` (the recorded choice id, `None` until answered); a version-101 blob lacks it |
/// | 103 | The army view (#981): `LastBattle` gained `strength` (the soldiers the unit fielded going into it); a version-102 blob lacks it |
/// | 104 | Battles kill whole soldiers (#981): a battle group gained `killed_carry` and a battle gained `hidden_killed_carry` / `hidden_wounded_carry` / `hidden_lost_this_turn` (the fraction of a person's death carried to the next round); a version-103 blob lacks it |
/// | 105 | The raid food forfeit is retired (#981): `LaborAllocation` lost `last_raid_forfeit`; a version-104 blob carries it |
/// | 106 | Armies assemble before they march (#969): `MarchPhase` gained `Assembling { since_turn }`, the phase a raised unit spends its first turn in at its own camp; a version-105 blob lacks it |
/// | 107 | What a sighting tells (#971): `SightedArmy` gained `certainty`, the published count range, the weapons / wounded read and when, `followed_turns` and the orders a following recon party learned; a version-106 blob lacks them |
/// | 108 | A chase resumes the march (#1005): `UnitMarch` gained `resume`, the camp (and its name) a unit turned aside from to chase an army or a recon party; a version-107 blob lacks it |
/// | 109 | What a people practised this turn (#1002): `SimState` gained `knowledge_practice` (`KnowledgePracticeThisTurn`), the per-faction, per-knowledge practice credit and the practising bands for the current turn; a version-108 blob lacks it |
/// | 110 | Strength, Readiness and the force card (#1003): `SightedArmy.weapons` keeps the tier (`SightedWeapon`) and `SightedArmy` gained the learned Strength range, Readiness (value, word, fatigue), `made_out` and the chain of command; a version-109 blob lacks them |
/// | 111 | A guard's Squads stand at any member band of their government (#983): `Unit` gained `station` (the band it stands at, `None` at home) and `station_walk` (the walk under way: `from`, the camp it set out from, and `since_turn`); a version-110 blob lacks them |
/// | 112 | One battle count and the last camp battle (#974, #975): a battle gained `hidden_killed` / `hidden_wounded` (the camp's hidden people lost over its life, whole) and each round-log row the same, cumulative; `PopulationCohort` gained `last_camp_battle` (`LastCampBattle`: the battle id, its latest turn, the camp side's dead and wounded, the militia's, the heal turn); a version-111 blob lacks them |
/// | 113 | Emergent raids (#365): `Herd` gained `hunger` and `raid_target`, and `SimState` gained `sighted_packs` (`SightedPacks`); a version-112 blob lacks them |
/// | 114 | Muster points (#987): `OrderOfBattle` gained `muster` (each people's `MusterBook`: its points and its default) and `UnitMarch` gained `muster` (the hex a unit gathers at) and `by_report` (heading for the army's last reported tile); a version-113 blob lacks them |
/// | 115 | Battle round log (#1047): `RoundLogEntry` gained `turn` (the tick the round was fought on), and `Battle::round_log` now holds every round of the battle instead of the latest turn's; a version-114 blob lacks the stamp |
/// | 116 | A camp's settled battle outlives its turn while the camp is occupied: `Battle` gained `carried` (set once it has outlived its settling turn, so nothing credits or witnesses it twice); a version-115 blob lacks it |
/// | 117 | The trip stamp: `Unit` gained `left_home_turn` (the tick its current trip away began); a version-116 blob lacks it |
/// | 118 | Hospitality rename (#1061): the per-people "Open Borders" setting is now Hospitality — `SimState::border_policies` (`FactionBorderPolicies`) became `hospitality` (`FactionHospitality`), and the treaty term `open_borders` (`TreatyTerms`, a saved treaty) became `hospitality`; serialized field names changed, so an older save is rejected. |
/// | 119 | A people's word (#1062): `SimState` gained `peoples_word` (`PeoplesWord`, each people's trust in each other's promises as per-reason components), and `GoodwillNews` gained `word` (the word a carried opinion reports); a version-118 blob lacks both |
/// | 120 | A guard's battle in the order of battle (#1049): `Battle` gained `defenders` (the units whose soldiers make up the camp's Army group, and the heads each fielded); a version-119 blob lacks it |
/// | 121 | Logistics L1 (#1075): `SimState` gained `logistics` (`LogisticsState`: snoozes, queued moves, open asks) and `LaborAllocation` gained `goals` (a leader band's goals per good); `TransferCause` gained `Delivered`; a version-118 blob lacks them |
/// | 122 | The chief's orders are told from the Auto fill's: `BenchOrder` gained `by_chief` (set where the chief queues the gear his crews lack, always with `auto`), which the wire publishes as `BenchOrder.byChief`. The bench rides `BandRecord::bench`, so a version-121 blob lacks it |
/// | 123 | A kit order's count is the whole kit's: `KitOrder` lost `done` for `parts` (`KitPart { recipe_id, finished_made }`, one per item of the kit, what a finished and off-queue part made), so a raised kit count can put a finished part back with its `made`; `done` on the wire (`BenchKitOrder.done`) is their sum, and `BenchKitOrder.kitsMade` is the lowest made across the parts. The bench rides `BandRecord::bench`, so a version-122 blob does not decode |
/// | 124 | What the logistics pass tells each bench (#1079): `LogisticsState` gained `benches` (`BenchBrief` per band: the spares neighbours would give, the kit goals, the hands and what a band keeps, the requests to make kit for others, each with the maker's `accepted`) and `BenchOrder` gained `purpose` (`ChiefOrderPurpose`: Need, Neighbour, Spare); a version-123 blob lacks them |
/// | 125 | A tribe member's chief credit and the fodder an animal pen goes without (#1079): `BandLeadership` gained `from_tribe` and `tribe_paid` (the once-ever practice a chiefless band banks on becoming a tribe member) and `LaborAllocation` gained `last_pen_fodder_need` (the penned part of the fodder need); a version-124 blob lacks them |
/// | 126 | Fighting wear is told from work wear (#1156): `BandEquipment` gained `battle_wear_window`, the part of each turn's wear charged in battle. The ledger rides `BandRecord::equipment`, so a version-125 blob lacks it |
/// | 127 | One leader pool (#956): `SimState` gained `leaders` (`LeaderRegistry`); `BandLeadership` gained `leaders_earned`, `first_leader_turn`, `unposted_experience` and `pending_tribe_practice`, its `BandLeader` an `id`; `Tribe` gained `seat`, `practice` and `leaders_earned`, its `TribeLeader` `id` and `acting` (and lost `band`); `CityLeader` gained `id`. `CommandEventKind` gained `LeaderRose` and `LeaderPosted`, appended; a version-126 blob lacks them |
/// | 128 | Military leaders and headquarters (#956): `Unit` gained `headquarters`, `military_points`, `military_leaders`, `left_behind` and `lost_leader`, and lost its `leader` name; `BandLeadership` gained `military_practice` and `military_leaders_earned`; `Leader` gained `unit_fallback`, with unit posts and homes; `BattleGroup` gained `lead` and `Battle` `shaken`; `MarchTarget` gained `Headquarters` and `SightKind` `Headquarters`; `CommandEventKind` gained `LeaderDied` and `HeadquartersOverrun`, appended. A version-127 blob lacks them |
/// | 129 | A tribe's own name (#956): `SimState` gained `tribe_names` (`TribeNameAllocator`, the world's one tribe-and-city name counter and the names it may not hand out again). A version-128 blob does not decode |
/// | 130 | Religious, Engineer and Education leaders (#956): `BandLeadership` and `Tribe` gained `banks` (a `KindBank` per kind but Civic), replacing `military_practice` and `military_leaders_earned`; `unposted_experience` and `pending_tribe_practice` are kept per kind; `LeaderSpecialty` gained three kinds, appended; and for what a leader gives work, `BandLeadership::work_help`, `BandBench::leader_help`, `Tribe::civic_help` and `TileImprovement::keeper_help`. A version-129 blob lacks them |
/// | 131 | Leaders age and die (#956): `Leader` gained `born_turn`, `dies_turn` and `notice_given`; `CommandEventKind` gained `LeaderOld`, appended. A version-130 blob lacks them |
/// | 132 | Leaders have life stages (#956): `Leader` lost `born_turn`, `dies_turn` and `notice_given` and gained `stage`, `middle_turn` and `old_turn`. A version-131 blob has the old fields |
/// | 133 | Leader statistics (#956): `Leader` and `Unit` gained `deeds`, `BandLeadership` gained `military_deeds`, and `BattleGroup.lead` became `Lead` (four shares). A version-132 blob lacks them |
/// | 134 | Warn-off state (#844): `SimState` gained `hostilities` (`Hostilities`, each pair of peoples at war with its since and last-attack turns, who began it and its war leader), `refused_demands`, `leave_promises` and `stay_contracts`; `Dealing` gained a `warn` payload and `DealingKind` the `Demand`, `StayOffer` and `Peace` kinds; `ShipmentTerms::Envoy` carries an `errand` (was `proposed`) and `ShipmentTerms::StayPayment` names a contract; `MarchTarget` gained `Source { faction, source }` and `MarchPhase` gained `HoldingSource { since_turn }` and `UnitMarch` gained `crew` (what the scattered crew was doing, so a take reopens that row) (soldiers sent at a source); a version-133 blob lacks them |
/// | 135 | Walking goes by travel time (#1059, #282): `BandTravel` gained `progress` (`TravelProgress`), `UnitMarch` and `Headquarters` gained `progress`, `StationWalk` became `{ from, to, at, progress, moved_turn }`, `Road` gained `travel_kept`, and `SimState` lost the visibility sweep's previous positions — a version-134 blob does not decode |
/// | 136 | A march recorded after the turn's roads pass waits in the log until the next turn: `SimState` gained `route_traffic` (`RouteTrafficLog`), and `BandTravel` gained `told_no_way` (a band following a herd it cannot reach has been told); a version-135 blob lacks both |
/// | 137 | Leave the kill: `LaborTarget::Hunt` gained `leave_kill`; a version-136 blob lacks it |
/// | 138 | Goods weather and the goods store (#1077): `SimState` gained `goods_weather`, and `TileImprovement` gained `goods_materials` / `goods_items`, the goods a long move left in a storehouse; stage 2 of the same issue: `TileImprovement.owner` became `StoreOwner` (band or tribe) with `store_goals`, `QueuedMove` gained `store` (the store a queued move draws from) and `TransferCrossing` gained `store` (the store tile of a store crossing). A version-137 blob lacks them |
/// | 139 | A slipped rung is declared again by the sim (#1077): `LaborAllocation` gained `repairs` (the declared builds the sim declared) and `repairs_stopped` (repairs the player unqueued, held until the rung is finished and slips again). A version-138 blob lacks them |
/// | 140 | The chief's militia weapon order (#1077): `ChiefOrderPurpose` gained `Militia`, the purpose of a bench order made for the weapons the militia draw. A version-139 blob has no such order |
/// | 141 | A tribe's offer says what it is for (#1077): the saved `TribeProposalState` gained `title` and `purpose`, and `text` became the short ask ("Build it at (x, y)?"), not the leader's sentence. A version-140 blob lacks them |
/// | 142 | A falling store's life left (#1077): `TileImprovement` gained `fell_from`, the rung its current fall began from, kept while the fall loses rungs and cleared when it stands whole at its peak again. |
pub const SAVE_FORMAT_VERSION: u32 = 142;

/// gzip level for the payload document.
///
/// **6, not 9.** Measured on a 160x104 world: level 6 takes the payload to 1,257,874 bytes and
/// level 9 to 1,221,708 — 2.9% smaller for materially more CPU, on a blob the autosave hook rewrites
/// on a cadence. The size that mattered was the 16.5x, and level 6 has all of it.
pub const PAYLOAD_COMPRESSION_LEVEL: u32 = 6;

/// How much CBOR to accumulate before handing it to the deflater. See
/// [`append_compressed_payload`] for the 57x this is worth.
const PAYLOAD_WRITE_BUFFER_BYTES: usize = 64 * 1024;

/// Which world this is, so a loader can say what it is about to open — and so a save cannot be
/// silently opened against a build whose map would come out different.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorldIdentity {
    pub world_seed: u64,
    pub map_preset_id: String,
    pub width: u32,
    pub height: u32,
    pub start_profile_id: String,
    /// **The per-archetype rival counts the world was built with**, `(archetype id, count)` in
    /// catalog order - a world-build parameter like the preset, seed and size. A load rebuilds the
    /// transient `StartArchetypeAssignment` from it, so a later `ResetMap` carries the same split.
    pub archetype_counts: Vec<(String, u32)>,
}

/// Everything needed to render a save-slot row, plus the version and fingerprint gates.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SaveHeader {
    pub format_version: u32,
    pub world: WorldIdentity,
    /// The tick the payload holds — "the world at tick N" in the sense
    /// `.claude/rules/core_sim/checkpoints.md` fixes: immediately after the Nth turn resolved.
    pub turn: u64,
    /// The campaign's display title, **as a string rather than a `CampaignLabel`**. The label is
    /// re-resolved from `start_profile_id` on load (it is config), but a slot list has to draw a row
    /// without loading anything, and for that it needs the text that was on screen when the save was
    /// written.
    pub campaign_title: String,
    /// The tuning this world booted on, per config file. Stored, not compared — a load-time warning
    /// needs a load path to warn from.
    pub config_fingerprint: ConfigFingerprint,
}

/// The map worldgen built, as ground truth rather than as a recipe.
///
/// **Re-running worldgen on load would be the bug**, not the saving of this: worldgen is a function
/// of config as well as seed, so a preset edited between the save and the load would silently
/// regenerate a *different map* under a population that remembers the old one.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WorldStatics {
    pub elevation: ElevationField,
    pub moisture: MoistureRaster,
    pub hydrology: HydrologyState,
    pub provinces: ProvinceMap,
    pub food_sites: FoodSiteRegistry,
    pub food_site_water_bias: FoodSiteWaterBiasReport,
    pub start_location: StartLocation,
    pub world_seed: WorldGenSeed,
}

/// The world itself: the checkpoint, plus the ground it stands on.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SavePayload {
    pub sim: SimState,
    pub statics: WorldStatics,
}

/// Why a blob is not a world.
#[derive(Debug, Error)]
pub enum SaveError {
    #[error("not a Shadow-Scale save: expected magic {expected:02x?}, found {found:02x?}")]
    BadMagic { expected: [u8; 8], found: Vec<u8> },
    #[error(
        "save is format version {found}, this build reads version {expected}; there is no \
         migration path — start a new campaign or use a matching build"
    )]
    VersionMismatch { expected: u32, found: u32 },
    #[error("the save header could not be decoded: {0}")]
    Header(#[source] ciborium::de::Error<std::io::Error>),
    #[error("the save payload could not be decoded: {0}")]
    Payload(#[source] ciborium::de::Error<std::io::Error>),
    #[error("the save could not be encoded: {0}")]
    Encode(#[source] ciborium::ser::Error<std::io::Error>),
    #[error("the save payload could not be decompressed: {0}")]
    Decompress(#[source] std::io::Error),
    #[error("the save payload could not be compressed: {0}")]
    Compress(#[source] std::io::Error),
}

/// Set on a world that is about to be loaded into, so `Startup`'s worldgen chain does not run.
///
/// **Absence means "generate a world"**, which is why the run condition below takes an `Option` —
/// every existing caller of `build_headless_app` keeps generating one, and nothing about the normal
/// path changes. This is the same shape as `sim_state::Replaying`: a flag whose only job is to make
/// one scheduled thing not happen.
#[derive(Resource, Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct SuppressWorldgen;

/// Run condition on the `Startup` worldgen chain: true unless a load suppressed it.
pub fn worldgen_wanted(suppressed: Option<Res<SuppressWorldgen>>) -> bool {
    suppressed.is_none()
}

/// Read the map worldgen built out of a live world.
pub fn capture_world_statics(world: &World) -> WorldStatics {
    WorldStatics {
        elevation: world.resource::<ElevationField>().clone(),
        moisture: world.resource::<MoistureRaster>().clone(),
        hydrology: world.resource::<HydrologyState>().clone(),
        provinces: world.resource::<ProvinceMap>().clone(),
        food_sites: world.resource::<FoodSiteRegistry>().clone(),
        food_site_water_bias: world.resource::<FoodSiteWaterBiasReport>().clone(),
        start_location: world.resource::<StartLocation>().clone(),
        world_seed: *world.resource::<WorldGenSeed>(),
    }
}

/// Build the header for a live world.
fn capture_header(world: &World, sim: &SimState) -> SaveHeader {
    let config = world.resource::<SimulationConfig>();
    let label = world.resource::<CampaignLabel>();
    SaveHeader {
        format_version: SAVE_FORMAT_VERSION,
        world: WorldIdentity {
            world_seed: world.resource::<WorldGenSeed>().0,
            map_preset_id: config.map_preset_id.clone(),
            width: config.grid_size.x,
            height: config.grid_size.y,
            start_profile_id: world.resource::<StartProfileLookup>().id.clone(),
            archetype_counts: config
                .start_profile_overrides
                .archetypes
                .iter()
                .zip(
                    config
                        .start_archetype_assignment
                        .counts(config.start_profile_overrides.archetypes.len()),
                )
                .map(|(archetype, count)| (archetype.id.clone(), count))
                .collect(),
        },
        turn: sim.tick.0,
        campaign_title: label
            .title
            .text_as_str()
            .unwrap_or(&label.profile_id)
            .to_string(),
        config_fingerprint: world.resource::<ConfigFingerprint>().clone(),
    }
}

/// Encode a live world as a save blob.
pub fn encode_save(world: &World) -> Result<Vec<u8>, SaveError> {
    let sim = capture_sim_state(world);
    let header = capture_header(world, &sim);
    let payload = SavePayload {
        sim,
        statics: capture_world_statics(world),
    };

    let mut bytes = Vec::from(SAVE_MAGIC);
    ciborium::into_writer(&header, &mut bytes).map_err(SaveError::Encode)?;
    append_compressed_payload(&mut bytes, &payload)?;
    Ok(bytes)
}

/// Encode the payload and gzip it onto the end of `bytes`.
///
/// **The `BufWriter` is not optional.** `ciborium` writes in very small pieces — a byte for most
/// headers, then the item — and `GzEncoder` deflates on every `write` call it receives. Streaming
/// CBOR straight into the encoder made a 160x104 save take **1083 ms**, against 19 ms to encode the
/// checkpoint and 86 ms to gzip it; almost all of that was per-call deflate overhead rather than any
/// work on the data. Buffering into `PAYLOAD_WRITE_BUFFER_BYTES` chunks removes it.
fn append_compressed_payload(bytes: &mut Vec<u8>, payload: &SavePayload) -> Result<(), SaveError> {
    let encoder = GzEncoder::new(Vec::new(), Compression::new(PAYLOAD_COMPRESSION_LEVEL));
    let mut buffered = BufWriter::with_capacity(PAYLOAD_WRITE_BUFFER_BYTES, encoder);
    ciborium::into_writer(payload, &mut buffered).map_err(SaveError::Encode)?;
    let encoder = buffered
        .into_inner()
        .map_err(|err| SaveError::Compress(err.into_error()))?;
    let compressed = encoder.finish().map_err(SaveError::Compress)?;
    bytes.extend_from_slice(&compressed);
    Ok(())
}

/// Check the magic and hand back everything after it.
fn strip_magic(bytes: &[u8]) -> Result<&[u8], SaveError> {
    if bytes.len() < SAVE_MAGIC.len() || bytes[..SAVE_MAGIC.len()] != SAVE_MAGIC {
        return Err(SaveError::BadMagic {
            expected: SAVE_MAGIC,
            found: bytes[..bytes.len().min(SAVE_MAGIC.len())].to_vec(),
        });
    }
    Ok(&bytes[SAVE_MAGIC.len()..])
}

/// **Read the header alone** — what a slot list calls, once per file, without touching the payload.
pub fn read_save_header(bytes: &[u8]) -> Result<SaveHeader, SaveError> {
    let mut cursor = Cursor::new(strip_magic(bytes)?);
    let header: SaveHeader = ciborium::from_reader(&mut cursor).map_err(SaveError::Header)?;
    check_version(&header)?;
    Ok(header)
}

/// The version gate. Separate from decoding so it can run **before** the payload is read.
fn check_version(header: &SaveHeader) -> Result<(), SaveError> {
    if header.format_version != SAVE_FORMAT_VERSION {
        return Err(SaveError::VersionMismatch {
            expected: SAVE_FORMAT_VERSION,
            found: header.format_version,
        });
    }
    Ok(())
}

/// Decode a whole save. The version is checked before the payload is looked at.
pub fn decode_save(bytes: &[u8]) -> Result<(SaveHeader, SavePayload), SaveError> {
    let body = strip_magic(bytes)?;
    let mut cursor = Cursor::new(body);
    let header: SaveHeader = ciborium::from_reader(&mut cursor).map_err(SaveError::Header)?;
    check_version(&header)?;

    // Everything the header did not consume is the gzipped payload document. Taking the cursor's
    // position is what keeps the two documents' boundary a fact about the encoding rather than a
    // length field that could disagree with it.
    let payload_start = cursor.position() as usize;
    let mut raw = Vec::new();
    GzDecoder::new(&body[payload_start..])
        .read_to_end(&mut raw)
        .map_err(SaveError::Decompress)?;
    let payload: SavePayload = ciborium::from_reader(raw.as_slice()).map_err(SaveError::Payload)?;
    Ok((header, payload))
}

/// Put a decoded save into a world that has never run worldgen.
///
/// ## Ordering, and why it is forced
///
/// 1. **`SimulationConfig`** — everything below reads the grid size from it, including
///    `restore_sim_state`'s `TileRegistry` pass.
/// 2. **The start profile**, re-resolved from the saved id against the catalog live *now*. This is
///    the "no config crosses a save" rule: the profile's contents are tuning, its id is not.
/// 3. **The world statics**, so the ground exists before anything stands on it.
/// 4. **`BiomePalette`**, re-derived from the preset, the saved seed and the tile count.
/// 5. **`restore_sim_state`**, which spawns the tiles, bands and settlements and rebuilds
///    `TileRegistry` from the entities it just created.
/// 6. **`PowerTopology`**, which is sized from the tiles pass 5 spawned.
pub fn apply_save(world: &mut World, header: &SaveHeader, payload: &SavePayload) {
    // --- 1: the config the rest of the load reads --------------------------------------------
    {
        let mut config = world.resource_mut::<SimulationConfig>();
        config.grid_size = UVec2::new(header.world.width, header.world.height);
        config.map_seed = header.world.world_seed;
        config.map_preset_id = header.world.map_preset_id.clone();
        config.start_profile_id = header.world.start_profile_id.clone();
    }

    // --- 2: the start profile, by id, from live config ----------------------------------------
    let profiles = world.resource::<StartProfilesHandle>().clone();
    let (profile, used_fallback) =
        resolve_active_profile(&profiles, &header.world.start_profile_id);
    if used_fallback {
        warn!(
            target: "shadow_scale::save",
            requested = %header.world.start_profile_id,
            fallback = %profile.id,
            "save.load.start_profile_missing"
        );
    }
    world
        .resource_mut::<SimulationConfig>()
        .start_profile_overrides = StartProfileOverrides::from_profile(&profile);
    world.insert_resource(CampaignLabel::from_profile(&profile));
    world.insert_resource(StartProfileLookup::new(profile.id.clone()));
    world.insert_resource(ActiveStartProfile::new(profile));

    // --- 3: the ground ------------------------------------------------------------------------
    let statics = &payload.statics;
    world.insert_resource(statics.elevation.clone());
    world.insert_resource(statics.moisture.clone());
    world.insert_resource(statics.hydrology.clone());
    world.insert_resource(statics.provinces.clone());
    world.insert_resource(statics.food_sites.clone());
    world.insert_resource(statics.food_site_water_bias.clone());
    world.insert_resource(statics.start_location.clone());
    world.insert_resource(statics.world_seed);

    // --- 4: the palette, re-derived rather than carried ---------------------------------------
    let tile_count = (header.world.width * header.world.height).max(1);
    let presets = world.resource::<MapPresetsHandle>().get();
    if let Some(preset) = presets.get(&header.world.map_preset_id) {
        world.insert_resource(BiomePalette::build(
            preset,
            statics.world_seed.0,
            tile_count,
        ));
    } else {
        // A preset-less map keeps worldgen's own unrestricted behaviour, which is what the absence
        // of the resource means — the palette clamp reads it as an `Option`.
        warn!(
            target: "shadow_scale::save",
            preset = %header.world.map_preset_id,
            "save.load.map_preset_missing"
        );
    }

    // --- 5: the checkpoint --------------------------------------------------------------------
    restore_sim_state(world, &payload.sim);
    // ⛔ **The queue is rebuilt from the RESTORED roster, here rather than in the caller.** The
    // roster is checkpoint state (`SimState::factions` — it grows when a people breaks away), so
    // this follows the restore. `TurnQueue` is server-side order intake, so it is not checkpoint
    // state and no payload carries it — but the app a load is applied into was built from whatever
    // start profile the *file* named, and its queue awaits that profile's factions. A two-faction
    // save opened on a one-faction profile would then resolve turns without ever awaiting faction
    // 1. The rollback path rebuilds it from the registry for the same reason; putting it beside the
    // registry restore is what keeps the next caller of `apply_save` from having to remember.
    let factions = world.resource::<FactionRegistry>().factions().to_vec();
    // **The assignment is rebuilt from the world-build counts the header recorded**, by archetype
    // id against the catalog live now (an id the catalog no longer carries counts for nothing), so
    // a later `ResetMap` carries the split the world was built with.
    {
        let mut config = world.resource_mut::<SimulationConfig>();
        let counts: Vec<u32> = config
            .start_profile_overrides
            .archetypes
            .iter()
            .map(|archetype| {
                header
                    .world
                    .archetype_counts
                    .iter()
                    .find(|(id, _)| *id == archetype.id)
                    .map_or(0, |(_, count)| *count)
            })
            .collect();
        config.start_archetype_assignment = StartArchetypeAssignment::from_counts(&counts);
    }
    world.insert_resource(TurnQueue::new(factions));

    // --- 6: the power grid's adjacency, sized from the tiles pass 5 spawned --------------------
    let node_count = world.resource::<TileRegistry>().tiles.len();
    let capacity = world.resource::<SimulationConfig>().power_line_capacity;
    world.insert_resource(PowerTopology::from_grid(
        node_count,
        header.world.width,
        header.world.height,
        capacity,
    ));
}

/// Decode a blob and build the app it describes — **without running worldgen**.
///
/// The returned `App` has not been `update()`d, so its `Startup` schedule has not run yet. When the
/// caller does update it, [`SuppressWorldgen`] keeps the generation chain from overwriting the map
/// this function just installed, and the turn schedule runs as normal.
pub fn load_save(bytes: &[u8]) -> Result<(App, SaveHeader), SaveError> {
    let (header, payload) = decode_save(bytes)?;
    let mut app = crate::build_headless_app();
    app.insert_resource(SuppressWorldgen);
    apply_save(&mut app.world, &header, &payload);
    Ok((app, header))
}
