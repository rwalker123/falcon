//! Population-section FlatBuffers serialization.

use crate::codec::subsistence::{
    create_build_toe, create_upkeep_toe, decode_build_toe, decode_material_payoffs,
    decode_upkeep_toe,
};
use crate::codec::{
    create_known_fragments, decode_known_fragments, decode_rows, decode_scalars, decode_strings,
    map_rows, map_rows_if_present, text, unknown_enum, DecodeError, FbBuilder,
};
use crate::state::campaign::{OpeningKitDefaultState, OpeningMaterialDefaultState};
use crate::state::population::{
    AccessibleStockpileEntryState, AccessibleStockpileState, BandImprovementState,
    BandKitCrewState, BandKitTiersState, BandLoadoutSupplyRowState, BandLoadoutWindowState,
    BandOrderState, BenchKitOrderState, BenchOrderForState, BenchOrderState, BenchState,
    BreedingMemberState, BreedingPeopleState, CharacteristicReadingState, ChiefProposalState,
    CohortStoreState, CraftOfferState, CraftSuggestionSourceState, CraftSuggestionState,
    CulturePressureState, DrawnInputState, EquipmentBatchState, GenerationState, GoodFlowState,
    HarvestTaskState, HeldStoreState, KeepRaiseState, KeepingMealState, KeepingSpoilState,
    KitItemConditionState, KitNeedItemState, KitNeedRecipeState, KitNeedState, KitToeLineState,
    LaborAssignmentState, LeaderBankState, LeaderHelpState, MaterialAmountState,
    MaterialBatchState, MaterialShortfallState, OpenAskState, OpenStoreRefState, PoolCrewLineState,
    PoolToeLineState, PoolingLinkState, PopulationCohortState, PopulationDemographicsState,
    ScoutTaskState, SettlementProgressState, SettlementStageViewState, SourcePriorityState,
    StorageSaveState, StoreRowState, TransferCrossingState, TribeClosenessState, TribePairState,
    TribeProposalState, TribeWorkState, WorkKitWantState,
};
use crate::state::subsistence::BuildLegState;
use crate::world::{WorldDelta, WorldSnapshot};
use flatbuffers::{ForwardsUOffset, WIPOffset};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

pub(crate) fn serialize_population_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
) -> WIPOffset<fb::PopulationSection<'a>> {
    let populations = create_populations(builder, &snapshot.populations);
    let demographics = create_demographics(builder, &snapshot.demographics);
    let generations = create_generations(builder, &snapshot.generations);
    fb::PopulationSection::create(
        builder,
        &fb::PopulationSectionArgs {
            populations: Some(populations),
            demographics: Some(demographics),
            generations: Some(generations),
            removedPopulations: None,
            removedGenerations: None,
        },
    )
}

pub(crate) fn serialize_population_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
) -> WIPOffset<fb::PopulationSection<'a>> {
    let populations = create_populations(builder, &delta.populations);
    let removed_populations = builder.create_vector(&delta.removed_populations);
    let demographics = delta
        .demographics
        .as_ref()
        .map(|entries| create_demographics(builder, entries));
    let generations = create_generations(builder, &delta.generations);
    let removed_generations = builder.create_vector(&delta.removed_generations);
    fb::PopulationSection::create(
        builder,
        &fb::PopulationSectionArgs {
            populations: Some(populations),
            demographics,
            generations: Some(generations),
            removedPopulations: Some(removed_populations),
            removedGenerations: Some(removed_generations),
        },
    )
}

fn create_demographics<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[PopulationDemographicsState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::PopulationDemographicsState<'a>>>> {
    let mut entries = Vec::with_capacity(states.len());
    for state in states {
        let entry = fb::PopulationDemographicsState::create(
            builder,
            &fb::PopulationDemographicsStateArgs {
                faction: state.faction,
                children: state.children,
                working: state.working,
                elders: state.elders,
            },
        );
        entries.push(entry);
    }
    builder.create_vector(&entries)
}

fn create_populations<'a>(
    builder: &mut FbBuilder<'a>,
    cohorts: &[PopulationCohortState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::PopulationCohortState<'a>>>> {
    let offsets: Vec<_> = cohorts
        .iter()
        .map(|cohort| {
            let knowledge = if cohort.knowledge_fragments.is_empty() {
                None
            } else {
                Some(create_known_fragments(builder, &cohort.knowledge_fragments))
            };
            let stores = if cohort.stores.is_empty() {
                None
            } else {
                let entries: Vec<_> = cohort
                    .stores
                    .iter()
                    .map(|entry| {
                        let item = builder.shared_string(&entry.item);
                        fb::CohortStore::create(
                            builder,
                            &fb::CohortStoreArgs {
                                item: Some(item),
                                quantity: entry.quantity,
                            },
                        )
                    })
                    .collect();
                Some(builder.create_vector(&entries))
            };
            let settlement_stage = create_stage_view(builder, &cohort.settlement_stage);
            let tribe_settlement_stage = create_stage_view(builder, &cohort.tribe_settlement_stage);
            let tribe_member_bands = builder.create_vector(&cohort.tribe_member_bands);
            let tribe_proposal = create_tribe_proposal(builder, &cohort.tribe_proposal);
            let city_name = builder.shared_string(&cohort.city_name);
            let city_ward_bands = builder.create_vector(&cohort.city_ward_bands);
            let city_ward_names: Vec<_> = cohort
                .city_ward_names
                .iter()
                .map(|name| builder.shared_string(name))
                .collect();
            let city_ward_names = builder.create_vector(&city_ward_names);
            let city_mayor_name = builder.shared_string(&cohort.city_mayor_name);
            let city_join_target_name = builder.shared_string(&cohort.city_join_target_name);
            let city_stage = create_stage_view(builder, &cohort.city_stage);
            let settlement_progress =
                create_settlement_progress(builder, &cohort.settlement_progress);
            let levy_government = builder.shared_string(&cohort.levy_government);
            let army_skill_tier = builder.shared_string(&cohort.army_skill_tier);
            let militia_skill_tier = builder.shared_string(&cohort.militia_skill_tier);
            let army_toe = crate::codec::battles::create_toe_rows(builder, &cohort.army_toe);
            let militia_toe = crate::codec::battles::create_toe_rows(builder, &cohort.militia_toe);
            let harvest = cohort.harvest_task.as_ref().map(|task| {
                let module = builder.shared_string(&task.module);
                let band_label = builder.shared_string(&task.band_label);
                let kind = builder.shared_string(&task.kind);
                fb::HarvestTask::create(
                    builder,
                    &fb::HarvestTaskArgs {
                        kind: Some(kind),
                        module: Some(module),
                        bandLabel: Some(band_label),
                        targetTile: task.target_tile,
                        targetX: task.target_x,
                        targetY: task.target_y,
                        travelRemaining: task.travel_remaining,
                        travelTotal: task.travel_total,
                        gatherRemaining: task.gather_remaining,
                        gatherTotal: task.gather_total,
                        provisionsReward: task.provisions_reward,
                        tradeGoodsReward: task.trade_goods_reward,
                        startedTick: task.started_tick,
                    },
                )
            });
            let scout = cohort.scout_task.as_ref().map(|task| {
                let band_label = builder.shared_string(&task.band_label);
                fb::ScoutTask::create(
                    builder,
                    &fb::ScoutTaskArgs {
                        bandLabel: Some(band_label),
                        targetTile: task.target_tile,
                        targetX: task.target_x,
                        targetY: task.target_y,
                        travelRemaining: task.travel_remaining,
                        travelTotal: task.travel_total,
                        revealRadius: task.reveal_radius,
                        revealDuration: task.reveal_duration,
                        moraleGain: task.morale_gain,
                        startedTick: task.started_tick,
                    },
                )
            });
            let activity = Some(builder.shared_string(&cohort.activity));
            // Always written, even when empty: a field the sim leaves out and a field the sim says
            // is blank must not be the same frame.
            let band_name = Some(builder.shared_string(&cohort.name));
            // **THIS BAND'S OUTFITTING WINDOW** — built before the parent table, like every other
            // nested table above: FlatBuffers forbids writing a child while a parent is open.
            // `None` for a band with nothing to outfit, which is the ordinary state after turn one.
            let loadout_window = cohort.loadout_window.as_ref().map(|window| {
                let kits: Vec<_> = window
                    .kits
                    .iter()
                    .map(|row| {
                        let kit_id = builder.shared_string(&row.kit_id);
                        fb::OpeningKitDefault::create(
                            builder,
                            &fb::OpeningKitDefaultArgs {
                                kitId: Some(kit_id),
                                count: row.count,
                            },
                        )
                    })
                    .collect();
                let kits = builder.create_vector(&kits);
                let materials: Vec<_> = window
                    .materials
                    .iter()
                    .map(|row| {
                        let material_id = builder.shared_string(&row.material_id);
                        fb::OpeningMaterialDefault::create(
                            builder,
                            &fb::OpeningMaterialDefaultArgs {
                                materialId: Some(material_id),
                                units: row.units,
                            },
                        )
                    })
                    .collect();
                let materials = builder.create_vector(&materials);
                let mut supply_row = |rows: &[crate::state::BandLoadoutSupplyRowState]| {
                    let rows: Vec<_> = rows
                        .iter()
                        .map(|row| {
                            let id = builder.shared_string(&row.id);
                            fb::BandLoadoutSupplyRow::create(
                                builder,
                                &fb::BandLoadoutSupplyRowArgs {
                                    id: Some(id),
                                    units: row.units,
                                },
                            )
                        })
                        .collect();
                    builder.create_vector(&rows)
                };
                let parent_item_supply = supply_row(&window.parent_item_supply);
                let parent_material_supply = supply_row(&window.parent_material_supply);
                let mut encode_wants = |wants: &[WorkKitWantState]| {
                    let rows: Vec<_> = wants
                        .iter()
                        .map(|want| {
                            let kit = builder.shared_string(&want.kit);
                            fb::WorkKitWant::create(
                                builder,
                                &fb::WorkKitWantArgs {
                                    kit: Some(kit),
                                    count: want.count,
                                    priority: match want.priority {
                                        SourcePriorityState::Normal => fb::SourcePriority::Normal,
                                        SourcePriorityState::High => fb::SourcePriority::High,
                                        SourcePriorityState::Low => fb::SourcePriority::Low,
                                    },
                                },
                            )
                        })
                        .collect();
                    builder.create_vector(&rows)
                };
                let work_kit_wants = encode_wants(&window.work_kit_wants);
                let parent_work_kit_wants = encode_wants(&window.parent_work_kit_wants);
                fb::BandLoadoutWindowState::create(
                    builder,
                    &fb::BandLoadoutWindowStateArgs {
                        open: window.open,
                        kits: Some(kits),
                        materials: Some(materials),
                        parentBandId: window.parent_band_id,
                        parentItemSupply: Some(parent_item_supply),
                        parentMaterialSupply: Some(parent_material_supply),
                        carryCapacity: window.carry_capacity,
                        foodShare: window.food_share,
                        foodCarried: window.food_carried,
                        foodFixed: window.food_fixed,
                        workKitWants: Some(work_kit_wants),
                        parentWorkKitWants: Some(parent_work_kit_wants),
                        goodsAllowance: window.goods_allowance,
                    },
                )
            });
            let labor_assignments = if cohort.labor_assignments.is_empty() {
                None
            } else {
                let entries: Vec<_> = cohort
                    .labor_assignments
                    .iter()
                    .map(|assignment| {
                        let kind = builder.shared_string(&assignment.kind);
                        let fauna_id = if assignment.fauna_id.is_empty() {
                            None
                        } else {
                            Some(builder.shared_string(&assignment.fauna_id))
                        };
                        // The second axis (issue #442). Absent rather than `""` when the crew is
                        // building nothing, matching how `policy`/`faunaId` treat an empty value.
                        let improvement = if assignment.improvement.is_empty() {
                            None
                        } else {
                            Some(builder.shared_string(&assignment.improvement))
                        };
                        // An unprojected row ships no vector at all, so the client can tell "no
                        // schedule" from "a schedule of zeros" (a real famine forecast).
                        let arrival_schedule = if assignment.arrival_schedule.is_empty() {
                            None
                        } else {
                            Some(builder.create_vector(&assignment.arrival_schedule))
                        };
                        // The kit this crew works under. Absent rather than `""` on a band-wide
                        // role, matching how `improvement`/`faunaId` treat an empty value — the
                        // FlatBuffers default for an absent string is `""`, so the two readings
                        // coincide for a consumer.
                        // **Built before the parent table opens**, the ordinary FlatBuffers rule.
                        let material_yield = crate::codec::subsistence::create_material_payoffs(
                            builder,
                            &assignment.material_yield,
                        );
                        // **A far forage row's materials home rate** (#706), built before the
                        // parent table opens.
                        let materials_rate_home =
                            crate::codec::subsistence::create_material_payoffs(
                                builder,
                                &assignment.materials_rate_home,
                            );
                        // **THE GOOD-SIDE SHORTFALL PAIR**, built here for the same reason: the
                        // child vectors have to close before the parent table opens.
                        let material_upkeep_demand =
                            crate::codec::subsistence::create_material_payoffs(
                                builder,
                                &assignment.material_upkeep_demand,
                            );
                        let material_upkeep_supplied =
                            crate::codec::subsistence::create_material_payoffs(
                                builder,
                                &assignment.material_upkeep_supplied,
                            );
                        // The crop this crew asked for — `None` rather than an empty string, the
                        // `fauna_id`/`improvement` convention: an absent string is "no selection",
                        // which is what `""` means here.
                        let species = if assignment.species.is_empty() {
                            None
                        } else {
                            Some(builder.shared_string(&assignment.species))
                        };
                        let kit_id = if assignment.kit_id.is_empty() {
                            None
                        } else {
                            Some(builder.shared_string(&assignment.kit_id))
                        };
                        // The deposit this crew is on — `None` on every row that is not
                        // `extract`, the `fauna_id` convention: an absent string is "no selection".
                        let branch = builder.shared_string(&assignment.branch);
                        let order_kind = builder.shared_string(&assignment.order_kind);
                        let hands_to_bench = builder.shared_string(&assignment.hands_to_bench);
                        let material = if assignment.material.is_empty() {
                            None
                        } else {
                            Some(builder.shared_string(&assignment.material))
                        };
                        // The plants this crew carries home. **Absent rather than an empty vector**
                        // when the crew named none, the `species`/`faunaId` convention: an absent
                        // vector reads as empty, and empty *is* "the whole basket".
                        let take_species = if assignment.take_species.is_empty() {
                            None
                        } else {
                            let keys: Vec<_> = assignment
                                .take_species
                                .iter()
                                .map(|species| builder.shared_string(species))
                                .collect();
                            Some(builder.create_vector(&keys))
                        };
                        // **WHICH KIT ITEMS ARE SHORT, BY NAME** — absent rather than an empty
                        // vector when the row claims nothing, the `take_species` convention.
                        let kit_toe = if assignment.kit_toe.is_empty() {
                            None
                        } else {
                            let lines: Vec<_> = assignment
                                .kit_toe
                                .iter()
                                .map(|line| {
                                    let item_id = builder.shared_string(&line.item_id);
                                    fb::KitToeLine::create(
                                        builder,
                                        &fb::KitToeLineArgs {
                                            itemId: Some(item_id),
                                            required: line.required,
                                            filled: line.filled,
                                        },
                                    )
                                })
                                .collect();
                            Some(builder.create_vector(&lines))
                        };
                        fb::LaborAssignment::create(
                            builder,
                            &fb::LaborAssignmentArgs {
                                kind: Some(kind),
                                workers: assignment.workers,
                                targetX: assignment.target_x,
                                targetY: assignment.target_y,
                                faunaId: fauna_id,
                                actualYield: assignment.actual_yield,
                                sustainableYield: assignment.sustainable_yield,
                                workersNeeded: assignment.workers_needed,
                                wastedYield: assignment.wasted_yield,
                                // **What `actualYield` is made of** — the cull and the milk, on one
                                // row. See `LaborAssignmentState::meat_yield`.
                                meatYield: assignment.meat_yield,
                                standingYield: assignment.standing_yield,
                                overdraws: assignment.overdraws,
                                realizedYield: assignment.realized_yield,
                                arrivalSchedule: arrival_schedule,
                                // The band the two scalars above sit in the middle of — appended
                                // last, after `floor`, so the slots stay positional.
                                actualYieldLow: assignment.actual_yield_low,
                                actualYieldHigh: assignment.actual_yield_high,
                                // The improvement axis — appended (append-only wire).
                                improvement,
                                // THE HARVEST FLOOR — where this crew stops, as a fraction of `K`.
                                // The authority `policy` is a label for; appended last.
                                floor: assignment.floor,
                                // THE KIT this crew is working under — appended last.
                                kitId: kit_id,
                                // THE FEED CURRENCY (#449) — the second account beside
                                // `actualYield`, carried so a hay Field stops reading `+0.00`.
                                // Appended last.
                                fodderYield: assignment.fodder_yield,
                                // THE MATERIAL ACCOUNT (arc #527) — the third, and the only one a
                                // cash Field or an inedible quarry pays into. Appended last. An
                                // EMPTY vector is "no row", never "zero".
                                materialYield: Some(material_yield),
                                // THE GOOD-SIDE SHORTFALL — both terms, never their difference, so
                                // a work-row note can name the missing GOOD. Appended last.
                                materialUpkeepDemand: Some(material_upkeep_demand),
                                materialUpkeepSupplied: Some(material_upkeep_supplied),
                                // There is no `improvementWorkers` / `maintainWorkers`: the build and the keeping are
                                // band-level standing roles (`docs/plan_standing_upkeep.md` §2.5)
                                // and arrive as ordinary rows of this list. A reader that still
                                // inserts either key is publishing a per-source crew the sim has
                                // stopped having.
                                // THE CROP THIS CREW ASKED FOR — the player's stated intent, which
                                // the patch's own `committedSpecies` cannot stand in for: that one
                                // is set only once a crew has worked the ground. Appended last.
                                species,
                                // WHICH PLANTS THIS CREW CARRIES HOME — appended last. Empty is
                                // "the whole basket", which is what every crew took before this.
                                takeSpecies: take_species,
                                // **HOW MANY HANDS THIS QUARRY CAN USE, FIGHT INCLUDED** — the
                                // plateau of the sim's own crew-take curve, published so the Work
                                // board's `+` gate reads it instead of dividing by a fightless
                                // reach. `0` on every non-hunt row. Appended last.
                                huntUsefulWorkers: assignment.hunt_useful_workers,
                                // **THE PLAYER'S OWN RANK ON THIS ROW** — mapped rather than cast,
                                // because the wire numbering puts the DEFAULT at 0 (so it costs no
                                // bytes) while the shedding order runs Low → Normal → High. Appended
                                // last.
                                priority: match assignment.priority {
                                    SourcePriorityState::Normal => fb::SourcePriority::Normal,
                                    SourcePriorityState::High => fb::SourcePriority::High,
                                    SourcePriorityState::Low => fb::SourcePriority::Low,
                                },
                                // **WHICH DEPOSIT THIS CREW IS WORKING** — the other half of a
                                // working's key, because one tile can hold two. Absent rather than
                                // an empty string, the `species`/`faunaId` convention. Appended
                                // last.
                                material,
                                // **HOW FAR THIS ROW'S GEAR REACHES** — workers on it holding a
                                // COMPLETE kit, over the `workers` already on the row. Appended
                                // last.
                                kitWorkersHolding: assignment.kit_workers_holding,
                                // **THE WORK PARTY** — where this row's workers are standing when
                                // it is not where the band is, who is on the road, how far the
                                // walk is, and the rate arriving home. `partyWorkers == 0` is the
                                // ordinary local row. Appended last.
                                partyX: assignment.party_x,
                                partyY: assignment.party_y,
                                partyWorkers: assignment.party_workers,
                                huntersOnTheRoad: assignment.hunters_on_the_road,
                                walkTiles: assignment.walk_tiles,
                                walkOutRemaining: assignment.walk_out_remaining,
                                nextLoadHomeIn: assignment.next_load_home_in,
                                netRateHome: assignment.net_rate_home,
                                // **HOW MANY CUTTERS THIS WORKING CAN USE, GEAR INCLUDED** — the
                                // deposit crew curve's plateau. Appended last.
                                usefulCutters: assignment.useful_cutters,
                                // **WHICH KIT ITEMS ARE SHORT, BY NAME** — the row's claim and
                                // its settled units per item. Appended last.
                                kitToe: kit_toe,
                                // **THIS ROW'S OWN KEEPING HANDS**. Appended last.
                                keepHands: assignment.keep_hands,
                                // **WHAT THE WALK HOME LOSES** (#706). Appended last.
                                spoiledRateHome: assignment.spoiled_rate_home,
                                transitKeepsTurns: assignment.transit_keeps_turns,
                                // **A FAR FORAGE ROW'S OTHER ACCOUNTS, HOME** (#706). Appended last.
                                fodderRateHome: assignment.fodder_rate_home,
                                materialsRateHome: Some(materials_rate_home),
                                // THIS ROW'S HANDS STILL WALKING HOME. Appended last.
                                homewardWorkers: assignment.homeward_workers,
                                homewardAllHomeIn: assignment.homeward_all_home_in,
                                homewardFood: assignment.homeward_food,
                                moveWithHerd: assignment.move_with_herd,
                                leaveKill: assignment.leave_kill,
                                musterCrew: assignment.muster_crew,
                                lentToHunt: assignment.lent_to_hunt,
                                turnsUntilHunt: assignment.turns_until_hunt,
                                turnsToKill: assignment.turns_to_kill,
                                killProgress: assignment.kill_progress,
                                needRunway: assignment.need_runway,
                                rejoiningWorkers: assignment.rejoining_workers,
                                rejoiningAllHomeIn: assignment.rejoining_all_home_in,
                                rejoiningFood: assignment.rejoining_food,
                                branch: Some(branch),
                                maxWorkers: assignment.max_workers,
                                holdCrew: assignment.hold_crew,
                                reachCrew: assignment.reach_crew,
                                usefulCrew: assignment.useful_crew,
                                keepersStaffed: assignment.keepers_staffed,
                                kittedStaffed: assignment.kitted_staffed,
                                bareStaffed: assignment.bare_staffed,
                                loadUnits: assignment.load_units,
                                packUnits: assignment.pack_units,
                                loadHomeIn: assignment.load_home_in,
                                scoutingRange: assignment.scouting_range,
                                scoutingReach: assignment.scouting_reach,
                                forTribe: assignment.for_tribe,
                                scoutingStretch: assignment.scouting_stretch,
                                scoutsLent: assignment.scouts_lent,
                                scoutsBorrowed: assignment.scouts_borrowed,
                                bareIdle: assignment.bare_idle,
                                orderKind: Some(order_kind),
                                chiefOwned: assignment.chief_owned,
                                handsToBench: Some(hands_to_bench),
                                eatenShortfall: assignment.eaten_shortfall,
                            },
                        )
                    })
                    .collect();
                Some(builder.create_vector(&entries))
            };
            // Always written: this cohort's tiers are always quoted at *some* roster kit, and a
            // consumer comparing a selection against an absent string would read every band as a
            // mismatch.
            let kit_id = builder.shared_string(&cohort.kit_id);
            // The band's maintenance fund mode — a string, so a third mode needs no schema change.
            let upkeep_fund_mode = Some(builder.shared_string(&cohort.upkeep_fund_mode));
            // **The TOE, one row per item.** Built before the cohort table like every other nested
            // vector: FlatBuffers forbids writing a child table while a parent is open.
            let kit_item_conditions = {
                let rows: Vec<_> = cohort
                    .kit_item_conditions
                    .iter()
                    .map(|condition| {
                        let item_id = builder.shared_string(&condition.item_id);
                        fb::KitItemCondition::create(
                            builder,
                            &fb::KitItemConditionArgs {
                                itemId: Some(item_id),
                                remaining: condition.remaining,
                                // **Ownership, stated.** `remaining == 0` means the band owns none,
                                // not "owns one that is dry" — a batch with no units left is
                                // removed — so no client has to infer ownership from a zero.
                                count: condition.count,
                                // **And how many people those units actually reach** — a unit arms
                                // one worker, so "owns 87 units" and "10 of 17 armed" are different
                                // facts and a client may not divide one into the other.
                                workersHolding: condition.workers_holding,
                                // **Its denominator**, so the pair is one sentence and only the
                                // hunt is not the one job with a head count on the wire.
                                workersOnQuotedJob: condition.workers_on_quoted_job,
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            // **EACH STANDING POOL'S TABLE OF EQUIPMENT** — nested vector, built before the parent
            // table like the two around it.
            //
            // **Absent rather than an empty vector** when no pool requires anything, the
            // `buildQueue` convention: an absent vector reads as empty, and empty *is* "no pool has
            // a tool out". Every row the sim does write is a real requirement — the capture drops
            // the `required == 0` lines — so a reader never has to filter.
            let pool_toe = if cohort.pool_toe.is_empty() {
                None
            } else {
                let rows: Vec<_> = cohort
                    .pool_toe
                    .iter()
                    .map(|line| {
                        let pool = builder.shared_string(&line.pool);
                        let item_id = builder.shared_string(&line.item_id);
                        fb::PoolToeLine::create(
                            builder,
                            &fb::PoolToeLineArgs {
                                pool: Some(pool),
                                itemId: Some(item_id),
                                required: line.required,
                                // **Both terms, never their difference** — the client's `N of M`
                                // phrasing is the pair, and a shortfall a reader subtracts for
                                // itself cannot tell a met line from an absent one.
                                filled: line.filled,
                            },
                        )
                    })
                    .collect();
                Some(builder.create_vector(&rows))
            };
            // **EACH KEEPING POOL'S CREW ACCOUNT** — nested vector, built before the parent table
            // like the one above, and **absent rather than empty** on the same `buildQueue`
            // convention: a band that staffs no keeping pool at all writes no rows.
            //
            // ⛔ **A ZERO IS A ROW.** Unlike `poolToe`, a line is not a requirement — a pool that
            // employed every hand it has says so with `0`, and dropping it would be
            // indistinguishable from a pool the band does not staff.
            let pool_crew = if cohort.pool_crew.is_empty() {
                None
            } else {
                let rows: Vec<_> = cohort
                    .pool_crew
                    .iter()
                    .map(|line| {
                        let pool = builder.shared_string(&line.pool);
                        fb::PoolCrewLine::create(
                            builder,
                            &fb::PoolCrewLineArgs {
                                pool: Some(pool),
                                // **After the top-up, in keepers** — see
                                // `PoolCrewLineState::idle_keepers`.
                                idleKeepers: line.idle_keepers,
                                // **The head count it was struck against**, without which the
                                // figure above has no basis — see `PoolCrewLineState::keepers`.
                                keepers: line.keepers,
                            },
                        )
                    })
                    .collect();
                Some(builder.create_vector(&rows))
            };
            // **WHAT CROSSED THIS BAND'S STORE, BY CAUSE, and ITS OWN SUPPLY LINKS (`pooling_links`)** — nested
            // vectors, built before the parent table like the one above.
            let transfer_crossings = create_transfer_crossings(builder, &cohort.transfer_crossings);
            let pooling_links = create_pooling_links(builder, &cohort.pooling_links);
            let store_rows = create_store_rows(builder, &cohort.store_rows);
            let leader_banks = create_leader_banks(builder, &cohort.leader_banks);
            let tribe_leader_banks = create_leader_banks(builder, &cohort.tribe_leader_banks);
            let leader_help = create_leader_help(builder, &cohort.leader_help);
            let open_asks = create_open_asks(builder, &cohort.open_asks);
            // **What each offered kit grants THIS band** — the resolved answer, so the client does no
            // tier stepping. Nested vector, built before the parent table like the one above.
            let kit_tiers = {
                let rows: Vec<_> = cohort
                    .kit_tiers
                    .iter()
                    .map(|tiers| {
                        let kit_id = builder.shared_string(&tiers.kit_id);
                        // Which web this kit's build gear serves — `""` for a kit carrying none.
                        let build_work_branch = builder.shared_string(&tiers.build_work_branch);
                        // Which rung of that web — `""` for a tool bound to none, i.e. all of them.
                        let build_work_rung = builder.shared_string(&tiers.build_work_rung);
                        fb::BandKitTiers::create(
                            builder,
                            &fb::BandKitTiersArgs {
                                kitId: Some(kit_id),
                                attack: tiers.attack,
                                huntCarryPerWorkerBiomass: tiers.hunt_carry_per_worker_biomass,
                                forageCarryPerWorkerBiomass: tiers.forage_carry_per_worker_biomass,
                                attackMinBodyMass: tiers.attack_min_body_mass,
                                attackMaxBodyMass: tiers.attack_max_body_mass,
                                dispersion: tiers.dispersion,
                                exposure: tiers.exposure,
                                scoutVantageRange: tiers.scout_vantage_range,
                                buildRate: tiers.build_rate,
                                buildWorkPerWorker: tiers.build_work_per_worker,
                                buildWorkSaturatingCrew: tiers.build_work_saturating_crew,
                                huntCarrySaturatingCrew: tiers.hunt_carry_saturating_crew,
                                forageCarrySaturatingCrew: tiers.forage_carry_saturating_crew,
                                huntCarryBarePerWorkerBiomass: tiers
                                    .hunt_carry_bare_per_worker_biomass,
                                forageCarryBarePerWorkerBiomass: tiers
                                    .forage_carry_bare_per_worker_biomass,
                                buildWorkBranch: Some(build_work_branch),
                                buildWorkRung: Some(build_work_rung),
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            // --- CRAFTING & MATERIALS ------------------------------------------------------------
            // All four built before the parent table, like every nested vector above: FlatBuffers
            // forbids writing a child table while a parent is open.
            //
            // **The refusal is already resolved into words here.** Nothing below is an input to a
            // client-side derivation — `reason`, `severity`, `outputGrade`, the shortfall numbers
            // and the life wording are the sim's answers, for the same reason `kitTiers` is.
            let material_batches = {
                let rows: Vec<_> = cohort
                    .material_batches
                    .iter()
                    .map(|batch| {
                        let material_id = builder.shared_string(&batch.material_id);
                        let variety_name = builder.shared_string(&batch.variety_name);
                        // The EXACT reading and its band name both — the band is the merge key and
                        // the panel's word, the value is what crafting actually reads.
                        let readings: Vec<_> = batch
                            .readings
                            .iter()
                            .map(|reading| {
                                let axis = builder.shared_string(&reading.axis);
                                let band_name = builder.shared_string(&reading.band_name);
                                fb::CharacteristicReading::create(
                                    builder,
                                    &fb::CharacteristicReadingArgs {
                                        axis: Some(axis),
                                        value: reading.value,
                                        bandName: Some(band_name),
                                    },
                                )
                            })
                            .collect();
                        let readings = builder.create_vector(&readings);
                        fb::MaterialBatchState::create(
                            builder,
                            &fb::MaterialBatchStateArgs {
                                materialId: Some(material_id),
                                amount: batch.amount,
                                readings: Some(readings),
                                varietyName: Some(variety_name),
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            let bench = {
                let set_aside = create_drawn_inputs(builder, &cohort.bench.set_aside);
                let orders = create_bench_orders(builder, &cohort.bench.orders);
                let kit_orders = create_bench_kit_orders(builder, &cohort.bench.kit_orders);
                let auto_skipped: Vec<_> = cohort
                    .bench
                    .auto_skipped
                    .iter()
                    .map(|item| builder.shared_string(item))
                    .collect();
                let auto_skipped = builder.create_vector(&auto_skipped);
                let auto_wait_reason = builder.shared_string(&cohort.bench.auto_wait_reason);
                fb::BenchState::create(
                    builder,
                    &fb::BenchStateArgs {
                        workers: cohort.bench.workers,
                        orders: Some(orders),
                        auto: cohort.bench.auto,
                        autoSkipped: Some(auto_skipped),
                        lentToHunt: cohort.bench.lent_to_hunt,
                        kitOrders: Some(kit_orders),
                        setAside: Some(set_aside),
                        autoWaitReason: Some(auto_wait_reason),
                    },
                )
            };
            let craft_offers = {
                let rows: Vec<_> = cohort
                    .craft_offers
                    .iter()
                    .map(|offer| {
                        let recipe_id = builder.shared_string(&offer.recipe_id);
                        let display_name = builder.shared_string(&offer.display_name);
                        let group = builder.shared_string(&offer.group);
                        let output_item_id = builder.shared_string(&offer.output_item_id);
                        let output_material_id = builder.shared_string(&offer.output_material_id);
                        let reason = builder.shared_string(&offer.reason);
                        let severity = builder.shared_string(&offer.severity);
                        let output_grade = builder.shared_string(&offer.output_grade);
                        let recipe_label = builder.shared_string(&offer.recipe_label);
                        let makes = builder.shared_string(&offer.makes);
                        let lasts = builder.shared_string(&offer.lasts);
                        let shortfalls = create_shortfalls(builder, &offer.shortfalls);
                        fb::CraftOffer::create(
                            builder,
                            &fb::CraftOfferArgs {
                                recipeId: Some(recipe_id),
                                displayName: Some(display_name),
                                group: Some(group),
                                outputItemId: Some(output_item_id),
                                available: offer.available,
                                reason: Some(reason),
                                severity: Some(severity),
                                shortfalls: Some(shortfalls),
                                outputGrade: Some(output_grade),
                                onBench: offer.on_bench,
                                recipeLabel: Some(recipe_label),
                                makes: Some(makes),
                                lasts: Some(lasts),
                                suggested: offer.suggested,
                                ownedAtTier: offer.owned_at_tier,
                                queueable: offer.queueable,
                                outputMaterialId: Some(output_material_id),
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            let craft_suggestions = create_craft_suggestions(builder, &cohort.craft_suggestions);
            let equipment_batches = {
                let rows: Vec<_> = cohort
                    .equipment_batches
                    .iter()
                    .map(|batch| {
                        let item_id = builder.shared_string(&batch.item_id);
                        let tier_id = builder.shared_string(&batch.tier_id);
                        let grade = builder.shared_string(&batch.grade);
                        let quantum_noun = builder.shared_string(&batch.quantum_noun);
                        let life = builder.shared_string(&batch.life);
                        let life_severity = builder.shared_string(&batch.life_severity);
                        fb::EquipmentBatchState::create(
                            builder,
                            &fb::EquipmentBatchStateArgs {
                                itemId: Some(item_id),
                                tierId: Some(tier_id),
                                grade: Some(grade),
                                count: batch.count,
                                remaining: batch.remaining,
                                quantaLeft: batch.quanta_left,
                                quantumNoun: Some(quantum_noun),
                                life: Some(life),
                                lifeSeverity: Some(life_severity),
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            // **How the band's gear divides its hunters** — one row per crew, built before the
            // parent table like every other nested vector. Never empty: a uniform band is one row.
            let hunt_crews = {
                let rows: Vec<_> = cohort
                    .hunt_crews
                    .iter()
                    .map(|crew| {
                        let item_ids: Vec<_> = crew
                            .item_ids
                            .iter()
                            .map(|id| builder.shared_string(id))
                            .collect();
                        let item_ids = builder.create_vector(&item_ids);
                        fb::BandKitCrew::create(
                            builder,
                            &fb::BandKitCrewArgs {
                                workers: crew.workers,
                                hunterAttack: crew.hunter_attack,
                                itemIds: Some(item_ids),
                            },
                        )
                    })
                    .collect();
                builder.create_vector(&rows)
            };
            let expedition_mission = if cohort.expedition_mission.is_empty() {
                None
            } else {
                Some(builder.shared_string(&cohort.expedition_mission))
            };
            let expedition_phase = if cohort.expedition_phase.is_empty() {
                None
            } else {
                Some(builder.shared_string(&cohort.expedition_phase))
            };
            // The destination NAME a shipment is bound for — absent rather than empty for every
            // non-trade cohort, absent rather than empty.
            let expedition_destination_name = if cohort.expedition_destination_name.is_empty() {
                None
            } else {
                Some(builder.shared_string(&cohort.expedition_destination_name))
            };
            // The shipment's material rows. **Built before the parent table opens**, the ordinary
            // FlatBuffers rule; empty in, empty out, which is the "no row" reading the field's own
            // contract rests on.
            let expedition_cargo_materials = crate::codec::subsistence::create_material_payoffs(
                builder,
                &cohort.expedition_cargo_materials,
            );
            let belief_reach_x = if cohort.belief_reach_x.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.belief_reach_x))
            };
            let belief_relay_reach_x = if cohort.belief_relay_reach_x.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.belief_relay_reach_x))
            };
            let belief_relay_reach_y = if cohort.belief_relay_reach_y.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.belief_relay_reach_y))
            };
            let culture_traits = (!cohort.culture_traits.is_empty())
                .then(|| builder.create_vector(&cohort.culture_traits));
            let breeding_members = create_breeding_members(builder, &cohort.breeding_members);
            let breeding_peoples = create_breeding_peoples(builder, &cohort.breeding_peoples);
            let hunt_meals = create_hunt_meals(builder, &cohort.hunt_meals);
            let spoil_ahead = create_spoil_ahead(builder, &cohort.spoil_ahead);
            let held_stores = create_held_stores(builder, &cohort.held_stores);
            let storage_saves = create_storage_saves(builder, &cohort.storage_saves);
            let open_stores = create_open_stores(builder, &cohort.open_stores);
            let chief_proposals = create_chief_proposals(builder, &cohort.chief_proposals);
            let kit_needs = create_kit_needs(builder, &cohort.kit_needs);
            let materials_free = create_material_amounts(builder, &cohort.materials_free);
            let culture_pressures = create_culture_pressures(builder, &cohort.culture_pressures);
            let band_orders = create_band_orders(builder, &cohort.band_orders);
            let envoy_terms = crate::codec::treaties::create_terms(builder, &cohort.envoy_terms);
            let leader_name = builder.shared_string(&cohort.leader_name);
            let band_improvements = create_band_improvements(builder, &cohort.band_improvements);
            let tribe_weights = create_tribe_closeness(builder, &cohort.tribe_weights);
            let tribe_pairs = create_tribe_pairs(builder, &cohort.tribe_pairs);
            let tribe_works = create_tribe_works(builder, &cohort.tribe_works);
            let tribe_name = builder.shared_string(&cohort.tribe_name);
            let tribe_member_names: Vec<_> = cohort
                .tribe_member_names
                .iter()
                .map(|name| builder.shared_string(name))
                .collect();
            let tribe_member_names = builder.create_vector(&tribe_member_names);
            let tribe_leader_name = builder.shared_string(&cohort.tribe_leader_name);
            let culture_ancestor_pull = (!cohort.culture_ancestor_pull.is_empty())
                .then(|| builder.create_vector(&cohort.culture_ancestor_pull));
            let belief_reach_y = if cohort.belief_reach_y.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.belief_reach_y))
            };
            let pending_reveal_x = if cohort.pending_reveal_x.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.pending_reveal_x))
            };
            let pending_reveal_y = if cohort.pending_reveal_y.is_empty() {
                None
            } else {
                Some(builder.create_vector(&cohort.pending_reveal_y))
            };
            // **THE STANDING MATERIAL BILL'S THREE VECTORS**, built before the parent table opens.
            let material_upkeep_need = crate::codec::subsistence::create_material_payoffs(
                builder,
                &cohort.material_upkeep_need,
            );
            let material_upkeep_income = crate::codec::subsistence::create_material_payoffs(
                builder,
                &cohort.material_upkeep_income,
            );
            let material_store =
                crate::codec::subsistence::create_material_payoffs(builder, &cohort.material_store);
            let material_store_panels_build = crate::codec::subsistence::create_material_payoffs(
                builder,
                &cohort.material_store_panels_build,
            );
            let material_store_panels_upkeep = crate::codec::subsistence::create_material_payoffs(
                builder,
                &cohort.material_store_panels_upkeep,
            );
            let accessible_stockpile_fb = cohort.accessible_stockpile.as_ref().map(|stockpile| {
                let entries = if stockpile.entries.is_empty() {
                    None
                } else {
                    Some(create_accessible_stockpile_entries(
                        builder,
                        &stockpile.entries,
                    ))
                };
                fb::AccessibleStockpile::create(
                    builder,
                    &fb::AccessibleStockpileArgs {
                        radius: stockpile.radius,
                        entries,
                    },
                )
            });
            fb::PopulationCohortState::create(
                builder,
                &fb::PopulationCohortStateArgs {
                    bandId: cohort.band_id,
                    entity: cohort.entity,
                    home: cohort.home,
                    currentX: cohort.current_x,
                    currentY: cohort.current_y,
                    isTraveling: cohort.is_traveling,
                    size: cohort.size,
                    morale: cohort.morale,
                    generation: cohort.generation,
                    faction: cohort.faction,
                    knowledgeFragments: knowledge,
                    harvestTask: harvest,
                    scoutTask: scout,
                    accessibleStockpile: accessible_stockpile_fb,
                    // The raw fixed-point brackets are gone from here on purpose — see
                    // `childrenCount` / `eldersCount` at the end of these args.
                    stores,
                    ageTurns: cohort.age_turns,
                    turnsOfFood: cohort.turns_of_food,
                    activity,
                    laborAssignments: labor_assignments,
                    idleWorkers: cohort.idle_workers,
                    workingAge: cohort.working_age,
                    workRange: cohort.work_range,
                    watchedRadius: cohort.watched_radius,
                    isExpedition: cohort.is_expedition,
                    expeditionMission: expedition_mission,
                    expeditionPhase: expedition_phase,
                    homeBandEntity: cohort.home_band_entity,
                    expeditionAnnounced: cohort.expedition_announced,
                    pendingRevealX: pending_reveal_x,
                    pendingRevealY: pending_reveal_y,
                    expeditionCarryCap: cohort.expedition_carry_cap,
                    // Appended after every earlier-shipped field (append-only wire discipline).
                    travelTargetX: cohort.travel_target_x,
                    travelTargetY: cohort.travel_target_y,
                    supplyNetworkId: cohort.supply_network_id,
                    moraleDelta: cohort.morale_delta,
                    moraleCause: cohort.morale_cause,
                    outputMultiplier: cohort.output_multiplier,
                    discontentFraction: cohort.discontent_fraction,
                    lastEmigrated: cohort.last_emigrated,
                    lastImmigrated: cohort.last_immigrated,
                    grievance: cohort.grievance,
                    moraleSettling: cohort.morale_settling,
                    moraleTerrain: cohort.morale_terrain,
                    moraleClimate: cohort.morale_climate,
                    moraleUnrest: cohort.morale_unrest,
                    settlementStage: Some(settlement_stage),
                    foodIncome: cohort.food_income,
                    foodConsumption: cohort.food_consumption,
                    huntPerWorkerProvisions: cohort.hunt_per_worker_provisions,
                    bandMoveTilesPerTurn: cohort.band_move_tiles_per_turn,
                    fodderStore: cohort.fodder_store,
                    // The birth path's itemized breakdown, the parallel of the morale contributions
                    // above (append-only wire discipline — these follow every earlier field).
                    fertilityHunger: cohort.fertility_hunger,
                    fertilityReserve: cohort.fertility_reserve,
                    fertilityTrend: cohort.fertility_trend,
                    // The TOE's resolved tiers. Kit condition rides `kitItemConditions` below — one
                    // row per item, so a config that adds an item needs no schema edit.
                    hunterAttack: cohort.hunter_attack,
                    huntCarryPerWorkerBiomass: cohort.hunt_carry_per_worker_biomass,
                    forageCarryPerWorkerBiomass: cohort.forage_carry_per_worker_biomass,
                    // The kit the two HUNT tiers above are resolved through — appended last. A pen
                    // is quoted on `huntCarryPerWorkerBiomass` as well (issue #543), so there is no
                    // third field to read against this id.
                    kitId: Some(kit_id),
                    // The projections' horizon, so the client can put a number on their
                    // "never completed" sentinels — appended after the kit.
                    expeditionForecastHorizonTurns: cohort.expedition_forecast_horizon_turns,
                    kitItemConditions: Some(kit_item_conditions),
                    kitTiers: Some(kit_tiers),
                    // The remaining resolved tiers, one per role the expanded roster gave a kit
                    // axis. Each answers for its OWN job's default on a resident band, so neither
                    // may be read against `kitId`.
                    scoutVantageRange: cohort.scout_vantage_range,
                    warriorAttack: cohort.warrior_attack,
                    // The two split floors — appended last. Both are always written; a zero
                    // `parent_min_workers` is a real setting ("the parent may give everything"),
                    // not an absent one.
                    foundingMinWorkers: cohort.founding_min_workers,
                    foundingParentMinWorkers: cohort.founding_parent_min_workers,
                    // Crafting & materials — appended last. Always written: an absent vector and an
                    // empty one read the same to a consumer, and `bench` is a real state even when
                    // the bench is idle (`recipeId == ""`).
                    materialBatches: Some(material_batches),
                    bench: Some(bench),
                    craftOffers: Some(craft_offers),
                    equipmentBatches: Some(equipment_batches),
                    // **The age brackets in WHOLE PEOPLE** — appended last, and the only reading of
                    // them that crosses. The raw fixed-point `children`/`working`/`elders` have no
                    // wire field: the fraction is an internal
                    // growth accumulator, so a client rounding it invented a second answer beside
                    // `workingAge`. `childrenCount + workingAge + eldersCount == size`.
                    childrenCount: cohort.children_count,
                    eldersCount: cohort.elders_count,
                    // The partly-equipped party — appended last. Always written, and never empty:
                    // a client must not have to tell "no crews" from "one crew holding nothing".
                    huntCrews: Some(hunt_crews),
                    // **The shipment a trade party is carrying** — appended last. The key and its
                    // display twin, then the two accounts a band store holds. All four are the
                    // absent/zero default for every other mission.
                    expeditionDestinationBand: cohort.expedition_destination_band,
                    expeditionDestinationName: expedition_destination_name,
                    expeditionCargoFood: cohort.expedition_cargo_food,
                    expeditionCargoMaterials: Some(expedition_cargo_materials),
                    // The food ledger's transfer pair — appended last. Always written; a `0` is a
                    // real reading ("nothing crossed"), not an absent one.
                    transferReceived: cohort.transfer_received,
                    transferSent: cohort.transfer_sent,
                    // One person's shipment pack — appended last. Always written: it is a global
                    // lever, so every cohort carries the same positive number.
                    carryPerWorker: cohort.carry_per_worker,
                    // The transfer pair a client renders — appended last, always written. Per-turn
                    // state, so unlike the accumulating pair above it survives the sim's
                    // after-every-command recapture; on a turn frame the two read the same number.
                    transferReceivedTurn: cohort.transfer_received_turn,
                    transferSentTurn: cohort.transfer_sent_turn,
                    // How this band splits a maintenance pool it cannot stretch — appended last,
                    // always written, because "the sim did not state a mode" and "spread" must not
                    // be the same frame.
                    upkeepFundMode: upkeep_fund_mode,
                    // THE BAND'S OWN BUILD QUEUE — appended last. The rank is the index, so this
                    // vector's ORDER is the payload; a reader must not re-sort it.
                    // The band's hay ledger — appended last, always written. `fodderNeed` is the
                    // GAP the pens' own footprints leave, `fodderIncome` the raw harvest beside it,
                    // and the runway is `turnsOfFood`'s own function and sentinel over the two.
                    fodderNeed: cohort.fodder_need,
                    fodderIncome: cohort.fodder_income,
                    turnsOfFodder: cohort.turns_of_fodder,
                    // The band's STANDING MATERIAL BILL — appended last, always written. The sim
                    // sums it and a client must not: herd rows are fog-filtered, so a client-side
                    // total drops a pen out of sight the band still owes for.
                    materialUpkeepNeed: Some(material_upkeep_need),
                    materialUpkeepIncome: Some(material_upkeep_income),
                    materialStore: Some(material_store),
                    // The band's ROADWORK bill — appended last, always written, and summed by the
                    // sim for `fodderNeed`'s reason: route rows are fog-filtered, so a road out of
                    // sight would drop out of any client-side total the band still owes.
                    roadworkDemand: cohort.roadwork_demand,
                    roadworkSupplied: cohort.roadwork_supplied,
                    roadworkShortfall: cohort.roadwork_shortfall,
                    // WHAT MOVED THE GOODS — appended last, always written, and per-turn like the
                    // pair they refine. `local + route` is the whole of `transferReceived` /
                    // `transferSent` above in each direction, so a `0` here is a real reading
                    // ("nothing crossed by that link") and never an absent one.
                    transferLocalReceivedTurn: cohort.transfer_local_received_turn,
                    transferLocalSentTurn: cohort.transfer_local_sent_turn,
                    transferRouteReceivedTurn: cohort.transfer_route_received_turn,
                    transferRouteSentTurn: cohort.transfer_route_sent_turn,
                    // The same four for HAY, all four live: a shipment carries a `fodder` line, so
                    // the `route` arm books a real crossing. Always written, because a field the sim
                    // leaves out and a field the sim says is zero must not be the same frame.
                    fodderTransferLocalReceivedTurn: cohort.fodder_transfer_local_received_turn,
                    fodderTransferLocalSentTurn: cohort.fodder_transfer_local_sent_turn,
                    fodderTransferRouteReceivedTurn: cohort.fodder_transfer_route_received_turn,
                    fodderTransferRouteSentTurn: cohort.fodder_transfer_route_sent_turn,
                    // The shipment's THIRD account and the lever that prices it — appended last,
                    // always written. `0` is a real reading on both: "this shipment carries no hay"
                    // and "hay is weightless".
                    expeditionCargoFodder: cohort.expedition_cargo_fodder,
                    carryFodderWeight: cohort.expedition_trade_fodder_carry_weight,
                    // THE BAND'S NAME — appended last. The sim owns it; a client that counts rows
                    // instead disagrees with itself the moment two screens filter differently.
                    name: band_name,
                    // THIS BAND'S OUTFITTING WINDOW — appended last. `None` is the ordinary state:
                    // a window shuts on the turn advance, so most frames carry none at all.
                    loadoutWindow: loadout_window,
                    // THE FIVE STANDING POOLS' TABLES OF EQUIPMENT — appended last. A pool row's
                    // `kitId` publishes empty and this is where its tools are stated instead; a
                    // line exists only where the pool requires something.
                    poolToe: pool_toe,
                    // WHAT EACH KEEPING POOL DID NOT USE — appended last. The sim's own reading,
                    // struck after the bare-hand top-up; a client must not derive it.
                    poolCrew: pool_crew,
                    // THE CAUSE-KEYED CROSSINGS, THE BAND'S OWN SUPPLY LINKS (`poolingLinks`) AND ITS NETWORK'S
                    // SPAN — appended last (issue #731).
                    transferCrossings: Some(transfer_crossings),
                    poolingLinks: Some(pooling_links),
                    supplyNetworkSpanTiles: cohort.supply_network_span_tiles,
                    foodNeed: cohort.food_need,
                    foodShortfall: cohort.food_shortfall,
                    foundingLines: cohort.founding_lines,
                    // THE FOOD THAT ROTTED THIS TURN — appended last (#706).
                    foodSpoiled: cohort.food_spoiled,
                    // THE BAND'S STOOD-DOWN PARTIES, WALKING HOME — appended last (#706).
                    homewardWorkers: cohort.homeward_workers,
                    homewardFood: cohort.homeward_food,
                    homewardFoodSpoils: cohort.homeward_food_spoils,
                    homewardNextLoadIn: cohort.homeward_next_load_in,
                    homewardAllHomeIn: cohort.homeward_all_home_in,
                    // THE LONG MOVE — appended last (#732).
                    moveFerryReachTiles: cohort.move_ferry_reach_tiles,
                    longMoveLeavesFood: cohort.long_move_leaves_food,
                    longMoveLeavesItems: cohort.long_move_leaves_items,
                    longMoveLeavesMaterials: cohort.long_move_leaves_materials,
                    longMoveStoresFood: cohort.long_move_stores_food,
                    longMoveStoresItems: cohort.long_move_stores_items,
                    longMoveStoresMaterials: cohort.long_move_stores_materials,
                    goodsWeathering: cohort.goods_weathering,
                    storehouseBuildMinSaved: cohort.storehouse_build_min_saved,
                    openStores: Some(open_stores),
                    fetchRoom: cohort.fetch_room,
                    foodLeftBehind: cohort.food_left_behind,
                    // WHAT TO MAKE NEXT — appended last. Always written; empty is a real answer.
                    craftSuggestions: Some(craft_suggestions),
                    // THE BREEDING CEILING — appended last (#688).
                    fertilityCeiling: cohort.fertility_ceiling,
                    breedingPopulation: cohort.breeding_population,
                    breedingCeiling: cohort.breeding_ceiling,
                    moraleCulture: cohort.morale_culture,
                    hasBeliefAnchor: cohort.has_belief_anchor,
                    beliefAnchorX: cohort.belief_anchor_x,
                    beliefAnchorY: cohort.belief_anchor_y,
                    beliefReachX: belief_reach_x,
                    beliefReachY: belief_reach_y,
                    beliefRelayHops: cohort.belief_relay_hops,
                    beliefRelayReachX: belief_relay_reach_x,
                    beliefRelayReachY: belief_relay_reach_y,
                    // THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART — appended last (#284).
                    cutOff: cohort.cut_off,
                    heartBond: cohort.heart_bond,
                    heartLastContactTurn: cohort.heart_last_contact_turn,
                    independenceGrievanceThreshold: cohort.independence_grievance_threshold,
                    cultureTraits: culture_traits,
                    cultureAncestorPull: culture_ancestor_pull,
                    breedingMembers: Some(breeding_members),
                    breedingPeoples: Some(breeding_peoples),
                    cultureDriftSourceBand: cohort.culture_drift_source_band,
                    cultureDriftAxis: cohort.culture_drift_axis,
                    cultureDriftDelta: cohort.culture_drift_delta,
                    cultureBreakAwayRisk: cohort.culture_break_away_risk,
                    idleMustered: cohort.idle_mustered,
                    huntMeals: Some(hunt_meals),
                    commRangeTiles: cohort.comm_range_tiles,
                    kitNeeds: Some(kit_needs),
                    materialsFree: Some(materials_free),
                    culturePressures: Some(culture_pressures),
                    envoyTerms: Some(envoy_terms),
                    leaderName: Some(leader_name),
                    leaderKind: cohort.leader_kind,
                    leadershipPractice: cohort.leadership_practice,
                    leadershipThreshold: cohort.leadership_threshold,
                    leadershipFromBuilds: cohort.leadership_from_builds,
                    leadershipFromSplits: cohort.leadership_from_splits,
                    leadershipFromHerd: cohort.leadership_from_herd,
                    leadershipFromStages: cohort.leadership_from_stages,
                    bandImprovements: Some(band_improvements),
                    tribeThreshold: cohort.tribe_threshold,
                    tribeWeights: Some(tribe_weights),
                    tribePairs: Some(tribe_pairs),
                    tribeLevyCeiling: cohort.tribe_levy_ceiling,
                    tribeScoutingRange: cohort.tribe_scouting_range,
                    tribeWorks: Some(tribe_works),
                    tribeName: Some(tribe_name),
                    tribeMemberNames: Some(tribe_member_names),
                    tribeLeaderName: Some(tribe_leader_name),
                    tribeLeaderKind: cohort.tribe_leader_kind,
                    scoutingRangeMax: cohort.scouting_range_max,
                    predatorsKeptOff: cohort.predators_kept_off,
                    leaderReach: cohort.leader_reach,
                    leaderLoad: cohort.leader_load,
                    tribeLeaderReach: cohort.tribe_leader_reach,
                    tribeLeaderLoad: cohort.tribe_leader_load,
                    ordersCarriedOut: cohort.orders_carried_out,
                    leaderOrdersCarriedOut: cohort.leader_orders_carried_out,
                    beliefAnchorWeight: cohort.belief_anchor_weight,
                    moraleCohesion: cohort.morale_cohesion,
                    cohesionHeadcount: cohort.cohesion_headcount,
                    cohesionCeiling: cohort.cohesion_ceiling,
                    moraleFreshWater: cohort.morale_fresh_water,
                    moraleWar: cohort.morale_war,
                    foodIntoStore: cohort.food_into_store,
                    foodFromStore: cohort.food_from_store,
                    foodInStoresInReach: cohort.food_in_stores_in_reach,
                    bandOrders: Some(band_orders),
                    moraleLeadership: cohort.morale_leadership,
                    spoilAhead: Some(spoil_ahead),
                    storageSaves: Some(storage_saves),
                    storageBuildMinSaved: cohort.storage_build_min_saved,
                    heldStores: Some(held_stores),
                    chiefProposals: Some(chief_proposals),
                    tribeSettlementStage: Some(tribe_settlement_stage),
                    tribeId: cohort.tribe_id,
                    tribeMemberBands: Some(tribe_member_bands),
                    tribeProposal: Some(tribe_proposal),
                    foodMiscounted: cohort.food_miscounted,
                    leaderId: cohort.leader_id,
                    leadersEarned: cohort.leaders_earned,
                    tribeLeaderId: cohort.tribe_leader_id,
                    tribeLeaderActing: cohort.tribe_leader_acting,
                    tribeLeaderActingTurnsLeft: cohort.tribe_leader_acting_turns_left,
                    tribeLeadershipPractice: cohort.tribe_leadership_practice,
                    tribeLeadershipThreshold: cohort.tribe_leadership_threshold,
                    leaderBanks: Some(leader_banks),
                    tribeLeaderBanks: Some(tribe_leader_banks),
                    leaderHelp: Some(leader_help),
                    cityId: cohort.city_id,
                    cityName: Some(city_name),
                    cityWardBands: Some(city_ward_bands),
                    cityWardNames: Some(city_ward_names),
                    cityMayorName: Some(city_mayor_name),
                    cityMayorKind: cohort.city_mayor_kind,
                    cityStage: Some(city_stage),
                    cityFailingTurns: cohort.city_failing_turns,
                    cityGraceTurns: cohort.city_grace_turns,
                    cityShortOf: cohort.city_short_of,
                    cityJoinTurns: cohort.city_join_turns,
                    cityJoinOffer: cohort.city_join_offer,
                    cityJoinTarget: cohort.city_join_target,
                    wardFocus: cohort.ward_focus,
                    cityJoinTargetName: Some(city_join_target_name),
                    cityJoinTurnsLeft: cohort.city_join_turns_left,
                    settlementProgress: Some(settlement_progress),
                    militia: cohort.militia,
                    leviedSoldiers: cohort.levied_soldiers,
                    levyGovernment: Some(levy_government),
                    armyToe: Some(army_toe),
                    militiaToe: Some(militia_toe),
                    armedCount: cohort.armed_count,
                    armedShort: cohort.armed_short,
                    militiaShort: cohort.militia_short,
                    armySkill: cohort.army_skill,
                    armySkillTier: Some(army_skill_tier),
                    militiaSkill: cohort.militia_skill,
                    militiaSkillTier: Some(militia_skill_tier),
                    wounded: cohort.wounded,
                    unfitToFight: cohort.unfit_to_fight,
                    unableToWork: cohort.unable_to_work,
                    expeditionFollowUnit: cohort.expedition_follow_unit,
                    warPartyMax: cohort.war_party_max,
                    spareWorkers: cohort.spare_workers,
                    campStrength: cohort.camp_strength,
                    guardStrength: cohort.guard_strength,
                    stationedSoldiers: cohort.stationed_soldiers,
                    hasLastBattle: cohort.has_last_battle,
                    lastBattleId: cohort.last_battle_id,
                    lastBattleTurn: cohort.last_battle_turn,
                    lastBattleKilled: cohort.last_battle_killed,
                    lastBattleWounded: cohort.last_battle_wounded,
                    lastBattleMilitiaKilled: cohort.last_battle_militia_killed,
                    lastBattleMilitiaWounded: cohort.last_battle_militia_wounded,
                    lastBattleHealTurn: cohort.last_battle_heal_turn,
                    militiaCanAnswer: cohort.militia_can_answer,
                    packsInSight: cohort.packs_in_sight,
                    packClosing: cohort.pack_closing,
                    packHeadingForBand: cohort.pack_heading_for_band,
                    materialStorePanelsBuild: Some(material_store_panels_build),
                    materialStorePanelsUpkeep: Some(material_store_panels_upkeep),
                    storeRows: Some(store_rows),
                    openAsks: Some(open_asks),
                    leadershipFromTribe: cohort.leadership_from_tribe,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// A list of set-aside material amounts - `BenchOrder.drawnInputs` and `BenchState.setAside`.
fn create_drawn_inputs<'a>(
    builder: &mut FbBuilder<'a>,
    inputs: &[DrawnInputState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::DrawnInput<'a>>>> {
    let rows: Vec<_> = inputs
        .iter()
        .map(|input| {
            let material_id = builder.shared_string(&input.material_id);
            fb::DrawnInput::create(
                builder,
                &fb::DrawnInputArgs {
                    materialId: Some(material_id),
                    amount: input.amount,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `BenchState.orders` - the bench's queue, in queue order.
fn create_bench_orders<'a>(
    builder: &mut FbBuilder<'a>,
    orders: &[BenchOrderState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BenchOrder<'a>>>> {
    let rows: Vec<_> = orders
        .iter()
        .map(|order| {
            let recipe_id = builder.shared_string(&order.recipe_id);
            let blocked_reason = builder.shared_string(&order.blocked_reason);
            let blocked_severity = builder.shared_string(&order.blocked_severity);
            let short_to_finish = create_shortfalls(builder, &order.short_to_finish);
            let display_name = builder.shared_string(&order.display_name);
            let teaches = builder.shared_string(&order.teaches);
            let output_grade = builder.shared_string(&order.output_grade);
            let bench_tool = builder.shared_string(&order.bench_tool);
            let drawn_inputs = create_drawn_inputs(builder, &order.drawn_inputs);
            let for_bands: Vec<_> = order
                .for_bands
                .iter()
                .map(|row| {
                    fb::BenchOrderFor::create(
                        builder,
                        &fb::BenchOrderForArgs {
                            bandId: row.band_id,
                            units: row.units,
                        },
                    )
                })
                .collect();
            let for_bands = builder.create_vector(&for_bands);
            let blocked_reasons: Vec<_> = order
                .blocked_reasons
                .iter()
                .map(|reason| builder.shared_string(reason))
                .collect();
            let blocked_reasons = builder.create_vector(&blocked_reasons);
            fb::BenchOrder::create(
                builder,
                &fb::BenchOrderArgs {
                    recipeId: Some(recipe_id),
                    count: order.count,
                    made: order.made,
                    progress: order.progress,
                    drawn: order.drawn,
                    blockedReason: Some(blocked_reason),
                    blockedSeverity: Some(blocked_severity),
                    shortToFinish: Some(short_to_finish),
                    auto: order.auto,
                    byChief: order.by_chief,
                    purpose: order.purpose,
                    forBands: Some(for_bands),
                    blockedReasons: Some(blocked_reasons),
                    kitOrder: order.kit_order,
                    // Mapped rather than cast: the wire puts the DEFAULT at `0` while the shedding
                    // order runs Low -> Normal -> High.
                    priority: match order.priority {
                        SourcePriorityState::Normal => fb::SourcePriority::Normal,
                        SourcePriorityState::High => fb::SourcePriority::High,
                        SourcePriorityState::Low => fb::SourcePriority::Low,
                    },
                    crewAtTool: order.crew_at_tool,
                    crewByHand: order.crew_by_hand,
                    crewCap: order.crew_cap,
                    crewPerItem: order.crew_per_item,
                    itemsInFlight: order.items_in_flight,
                    displayName: Some(display_name),
                    teaches: Some(teaches),
                    work: order.work,
                    ratePerTurn: order.rate_per_turn,
                    outputGrade: Some(output_grade),
                    benchTool: Some(bench_tool),
                    drawnInputs: Some(drawn_inputs),
                    lentToHunt: order.lent_to_hunt,
                    forTribe: order.for_tribe,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `BenchState.kitOrders` — the live whole-kit orders, oldest first.
fn create_bench_kit_orders<'a>(
    builder: &mut FbBuilder<'a>,
    kit_orders: &[BenchKitOrderState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BenchKitOrder<'a>>>> {
    let rows: Vec<_> = kit_orders
        .iter()
        .map(|kit| {
            let kit_id = builder.shared_string(&kit.kit_id);
            fb::BenchKitOrder::create(
                builder,
                &fb::BenchKitOrderArgs {
                    id: kit.id,
                    kitId: Some(kit_id),
                    kits: kit.kits,
                    done: kit.done,
                    kitsMade: kit.kits_made,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// A list of material amounts — a recipe's per-pass inputs, or the band's free stock.
fn create_material_amounts<'a>(
    builder: &mut FbBuilder<'a>,
    amounts: &[MaterialAmountState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::MaterialAmount<'a>>>> {
    let rows: Vec<_> = amounts
        .iter()
        .map(|row| {
            let material_id = builder.shared_string(&row.material_id);
            fb::MaterialAmount::create(
                builder,
                &fb::MaterialAmountArgs {
                    materialId: Some(material_id),
                    amount: row.amount,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `PopulationCohortState.kitNeeds` — every orderable kit's standing (#780).
fn create_kit_needs<'a>(
    builder: &mut FbBuilder<'a>,
    needs: &[KitNeedState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::KitNeed<'a>>>> {
    let rows: Vec<_> = needs
        .iter()
        .map(|need| {
            let kit_id = builder.shared_string(&need.kit_id);
            let display_name = builder.shared_string(&need.display_name);
            let jobs: Vec<_> = need
                .jobs
                .iter()
                .map(|job| builder.shared_string(job))
                .collect();
            let jobs = builder.create_vector(&jobs);
            let items: Vec<_> = need
                .items
                .iter()
                .map(|item| {
                    let item_id = builder.shared_string(&item.item_id);
                    let recipes: Vec<_> = item
                        .recipes
                        .iter()
                        .map(|recipe| {
                            let recipe_id = builder.shared_string(&recipe.recipe_id);
                            let inputs = create_material_amounts(builder, &recipe.inputs);
                            fb::KitNeedRecipe::create(
                                builder,
                                &fb::KitNeedRecipeArgs {
                                    recipeId: Some(recipe_id),
                                    outputPerPass: recipe.output_per_pass,
                                    inputs: Some(inputs),
                                },
                            )
                        })
                        .collect();
                    let recipes = builder.create_vector(&recipes);
                    fb::KitNeedItem::create(
                        builder,
                        &fb::KitNeedItemArgs {
                            itemId: Some(item_id),
                            workersPerUnit: item.workers_per_unit,
                            have: item.have,
                            queued: item.queued,
                            recipes: Some(recipes),
                            claimed: item.claimed,
                            short: item.short,
                            finished: item.finished,
                        },
                    )
                })
                .collect();
            let items = builder.create_vector(&items);
            fb::KitNeed::create(
                builder,
                &fb::KitNeedArgs {
                    kitId: Some(kit_id),
                    displayName: Some(display_name),
                    jobs: Some(jobs),
                    people: need.people,
                    items: Some(items),
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `PopulationCohortState.craftSuggestions` — the ranked list, each with its per-consumer lines.
fn create_craft_suggestions<'a>(
    builder: &mut FbBuilder<'a>,
    suggestions: &[CraftSuggestionState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::CraftSuggestion<'a>>>> {
    let rows: Vec<_> = suggestions
        .iter()
        .map(|suggestion| {
            let sources: Vec<_> = suggestion
                .sources
                .iter()
                .map(|source| {
                    let kind = builder.shared_string(&source.kind);
                    let job = builder.shared_string(&source.job);
                    let fauna_id = builder.shared_string(&source.fauna_id);
                    let material = builder.shared_string(&source.material);
                    fb::CraftSuggestionSource::create(
                        builder,
                        &fb::CraftSuggestionSourceArgs {
                            kind: Some(kind),
                            job: Some(job),
                            targetX: source.target_x,
                            targetY: source.target_y,
                            faunaId: Some(fauna_id),
                            material: Some(material),
                            missingUnits: source.missing_units,
                            workersWithout: source.workers_without,
                            workPerTurn: source.work_per_turn,
                            forTribe: source.for_tribe,
                            askedBand: source.asked_band,
                        },
                    )
                })
                .collect();
            let sources = builder.create_vector(&sources);
            let item_id = builder.shared_string(&suggestion.item_id);
            let display_name = builder.shared_string(&suggestion.display_name);
            let reason = builder.shared_string(&suggestion.reason);
            let shortfalls = create_shortfalls(builder, &suggestion.shortfalls);
            fb::CraftSuggestion::create(
                builder,
                &fb::CraftSuggestionArgs {
                    itemId: Some(item_id),
                    count: suggestion.count,
                    workersWithout: suggestion.workers_without,
                    workPerTurn: suggestion.work_per_turn,
                    sources: Some(sources),
                    shortfalls: Some(shortfalls),
                    upcomingCount: suggestion.upcoming_count,
                    expiresInTurns: suggestion.expires_in_turns,
                    leadTurns: suggestion.lead_turns,
                    displayName: Some(display_name),
                    reason: Some(reason),
                    benchTurnsSaved: suggestion.bench_turns_saved,
                    benchBuildTurns: suggestion.bench_build_turns,
                    forTribeCount: suggestion.for_tribe_count,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// **What a draw is short, as numbers** — shared by the bench and by every craft offer, so the two
/// cannot state a shortfall in two different shapes.
fn create_shortfalls<'a>(
    builder: &mut FbBuilder<'a>,
    shortfalls: &[MaterialShortfallState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::MaterialShortfall<'a>>>> {
    let rows: Vec<_> = shortfalls
        .iter()
        .map(|shortfall| {
            let material_id = builder.shared_string(&shortfall.material_id);
            fb::MaterialShortfall::create(
                builder,
                &fb::MaterialShortfallArgs {
                    materialId: Some(material_id),
                    required: shortfall.required,
                    held: shortfall.held,
                    short: shortfall.short,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

fn create_accessible_stockpile_entries<'a>(
    builder: &mut FbBuilder<'a>,
    entries: &[AccessibleStockpileEntryState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::AccessibleStockpileEntry<'a>>>> {
    let offsets: Vec<_> = entries
        .iter()
        .map(|entry| {
            let item = builder.shared_string(&entry.item);
            fb::AccessibleStockpileEntry::create(
                builder,
                &fb::AccessibleStockpileEntryArgs {
                    item: Some(item),
                    quantity: entry.quantity,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_generations<'a>(
    builder: &mut FbBuilder<'a>,
    generations: &[GenerationState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::GenerationState<'a>>>> {
    let offsets: Vec<_> = generations
        .iter()
        .map(|generation| {
            let name = builder.shared_string(generation.name.as_str());
            fb::GenerationState::create(
                builder,
                &fb::GenerationStateArgs {
                    id: generation.id,
                    name: Some(name),
                    biasKnowledge: generation.bias_knowledge,
                    biasTrust: generation.bias_trust,
                    biasEquity: generation.bias_equity,
                    biasAgency: generation.bias_agency,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

// ---------------------------------------------------------------------------
// Decoders — the inverse of every `create_*` above, in the same order. The cohort literal is
// EXHAUSTIVE on purpose: a field appended to `PopulationCohortState` and `create_populations`
// does not compile until its line exists here.
// ---------------------------------------------------------------------------

pub(crate) fn decode_population_section(
    section: fb::PopulationSection<'_>,
    snapshot: &mut WorldSnapshot,
) -> Result<(), DecodeError> {
    snapshot.populations = decode_rows(section.populations(), decode_population)?;
    snapshot.demographics = map_rows(section.demographics(), decode_demographics);
    snapshot.generations = map_rows(section.generations(), decode_generation);
    Ok(())
}

pub(crate) fn decode_population_section_delta(
    section: fb::PopulationSection<'_>,
    delta: &mut WorldDelta,
) -> Result<(), DecodeError> {
    delta.populations = decode_rows(section.populations(), decode_population)?;
    delta.removed_populations = decode_scalars(section.removedPopulations());
    delta.demographics = map_rows_if_present(section.demographics(), decode_demographics);
    delta.generations = map_rows(section.generations(), decode_generation);
    delta.removed_generations = decode_scalars(section.removedGenerations());
    Ok(())
}

fn decode_demographics(state: fb::PopulationDemographicsState<'_>) -> PopulationDemographicsState {
    PopulationDemographicsState {
        faction: state.faction(),
        children: state.children(),
        working: state.working(),
        elders: state.elders(),
    }
}

fn to_state_source_priority(
    priority: fb::SourcePriority,
) -> Result<SourcePriorityState, DecodeError> {
    Ok(match priority {
        fb::SourcePriority::Normal => SourcePriorityState::Normal,
        fb::SourcePriority::High => SourcePriorityState::High,
        fb::SourcePriority::Low => SourcePriorityState::Low,
        other => return Err(unknown_enum("SourcePriority", other.0)),
    })
}

fn decode_labor_assignment(
    assignment: fb::LaborAssignment<'_>,
) -> Result<LaborAssignmentState, DecodeError> {
    Ok(LaborAssignmentState {
        kind: text(assignment.kind()),
        workers: assignment.workers(),
        target_x: assignment.targetX(),
        target_y: assignment.targetY(),
        // Absent-when-empty strings and vectors read back as the empty value they stood for.
        fauna_id: text(assignment.faunaId()),
        // The deposit this crew is on — the `fauna_id` convention one web over: an absent string is
        // "no selection", and only an `extract` row ever carries one.
        material: text(assignment.material()),
        floor: assignment.floor(),
        species: text(assignment.species()),
        take_species: decode_strings(assignment.takeSpecies()),
        actual_yield: assignment.actualYield(),
        sustainable_yield: assignment.sustainableYield(),
        workers_needed: assignment.workersNeeded(),
        wasted_yield: assignment.wastedYield(),
        meat_yield: assignment.meatYield(),
        standing_yield: assignment.standingYield(),
        overdraws: assignment.overdraws(),
        realized_yield: assignment.realizedYield(),
        arrival_schedule: decode_scalars(assignment.arrivalSchedule()),
        fodder_yield: assignment.fodderYield(),
        actual_yield_low: assignment.actualYieldLow(),
        actual_yield_high: assignment.actualYieldHigh(),
        improvement: text(assignment.improvement()),
        kit_id: text(assignment.kitId()),
        material_yield: decode_material_payoffs(assignment.materialYield()),
        material_upkeep_demand: decode_material_payoffs(assignment.materialUpkeepDemand()),
        material_upkeep_supplied: decode_material_payoffs(assignment.materialUpkeepSupplied()),
        hunt_useful_workers: assignment.huntUsefulWorkers(),
        priority: to_state_source_priority(assignment.priority())?,
        kit_workers_holding: assignment.kitWorkersHolding(),
        party_x: assignment.partyX(),
        party_y: assignment.partyY(),
        party_workers: assignment.partyWorkers(),
        hunters_on_the_road: assignment.huntersOnTheRoad(),
        walk_tiles: assignment.walkTiles(),
        walk_out_remaining: assignment.walkOutRemaining(),
        next_load_home_in: assignment.nextLoadHomeIn(),
        net_rate_home: assignment.netRateHome(),
        useful_cutters: assignment.usefulCutters(),
        kit_toe: map_rows(assignment.kitToe(), |line| KitToeLineState {
            item_id: text(line.itemId()),
            required: line.required(),
            filled: line.filled(),
        }),
        keep_hands: assignment.keepHands(),
        spoiled_rate_home: assignment.spoiledRateHome(),
        transit_keeps_turns: assignment.transitKeepsTurns(),
        fodder_rate_home: assignment.fodderRateHome(),
        materials_rate_home: decode_material_payoffs(assignment.materialsRateHome()),
        homeward_workers: assignment.homewardWorkers(),
        homeward_all_home_in: assignment.homewardAllHomeIn(),
        homeward_food: assignment.homewardFood(),
        move_with_herd: assignment.moveWithHerd(),
        leave_kill: assignment.leaveKill(),
        muster_crew: assignment.musterCrew(),
        lent_to_hunt: assignment.lentToHunt(),
        turns_until_hunt: assignment.turnsUntilHunt(),
        turns_to_kill: assignment.turnsToKill(),
        kill_progress: assignment.killProgress(),
        need_runway: assignment.needRunway(),
        rejoining_workers: assignment.rejoiningWorkers(),
        rejoining_all_home_in: assignment.rejoiningAllHomeIn(),
        rejoining_food: assignment.rejoiningFood(),
        branch: text(assignment.branch()),
        max_workers: assignment.maxWorkers(),
        hold_crew: assignment.holdCrew(),
        reach_crew: assignment.reachCrew(),
        useful_crew: assignment.usefulCrew(),
        keepers_staffed: assignment.keepersStaffed(),
        kitted_staffed: assignment.kittedStaffed(),
        bare_staffed: assignment.bareStaffed(),
        load_units: assignment.loadUnits(),
        pack_units: assignment.packUnits(),
        load_home_in: assignment.loadHomeIn(),
        scouting_range: assignment.scoutingRange(),
        scouting_reach: assignment.scoutingReach(),
        for_tribe: assignment.forTribe(),
        scouting_stretch: assignment.scoutingStretch(),
        scouts_lent: assignment.scoutsLent(),
        scouts_borrowed: assignment.scoutsBorrowed(),
        bare_idle: assignment.bareIdle(),
        order_kind: text(assignment.orderKind()),
        chief_owned: assignment.chiefOwned(),
        hands_to_bench: text(assignment.handsToBench()),
        eaten_shortfall: assignment.eatenShortfall(),
    })
}

fn decode_loadout_supply_rows(
    rows: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::BandLoadoutSupplyRow<'_>>>>,
) -> Vec<BandLoadoutSupplyRowState> {
    map_rows(rows, |row| BandLoadoutSupplyRowState {
        id: text(row.id()),
        units: row.units(),
    })
}

fn decode_loadout_window(
    window: fb::BandLoadoutWindowState<'_>,
) -> Result<BandLoadoutWindowState, DecodeError> {
    Ok(BandLoadoutWindowState {
        open: window.open(),
        kits: map_rows(window.kits(), |row| OpeningKitDefaultState {
            kit_id: text(row.kitId()),
            count: row.count(),
        }),
        materials: map_rows(window.materials(), |row| OpeningMaterialDefaultState {
            material_id: text(row.materialId()),
            units: row.units(),
        }),
        parent_band_id: window.parentBandId(),
        parent_item_supply: decode_loadout_supply_rows(window.parentItemSupply()),
        parent_material_supply: decode_loadout_supply_rows(window.parentMaterialSupply()),
        carry_capacity: window.carryCapacity(),
        food_share: window.foodShare(),
        food_carried: window.foodCarried(),
        food_fixed: window.foodFixed(),
        work_kit_wants: decode_work_kit_wants(window.workKitWants())?,
        parent_work_kit_wants: decode_work_kit_wants(window.parentWorkKitWants())?,
        goods_allowance: window.goodsAllowance(),
    })
}

fn decode_work_kit_wants(
    rows: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::WorkKitWant<'_>>>>,
) -> Result<Vec<WorkKitWantState>, DecodeError> {
    rows.map(|wants| {
        wants
            .iter()
            .map(|want| {
                Ok(WorkKitWantState {
                    kit: text(want.kit()),
                    count: want.count(),
                    priority: to_state_source_priority(want.priority())?,
                })
            })
            .collect::<Result<Vec<_>, DecodeError>>()
    })
    .transpose()
    .map(Option::unwrap_or_default)
}

fn decode_drawn_inputs(
    rows: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::DrawnInput<'_>>>>,
) -> Vec<DrawnInputState> {
    map_rows(rows, |input| DrawnInputState {
        material_id: text(input.materialId()),
        amount: input.amount(),
    })
}

fn decode_bench(bench: fb::BenchState<'_>) -> Result<BenchState, DecodeError> {
    Ok(BenchState {
        workers: bench.workers(),
        orders: bench
            .orders()
            .map(|rows| {
                rows.iter()
                    .map(|order| {
                        Ok(BenchOrderState {
                            recipe_id: text(order.recipeId()),
                            count: order.count(),
                            made: order.made(),
                            progress: order.progress(),
                            drawn: order.drawn(),
                            blocked_reason: text(order.blockedReason()),
                            blocked_severity: text(order.blockedSeverity()),
                            short_to_finish: decode_shortfalls(order.shortToFinish()),
                            auto: order.auto(),
                            by_chief: order.byChief(),
                            purpose: order.purpose(),
                            for_bands: order
                                .forBands()
                                .map(|rows| {
                                    rows.iter()
                                        .map(|row| BenchOrderForState {
                                            band_id: row.bandId(),
                                            units: row.units(),
                                        })
                                        .collect()
                                })
                                .unwrap_or_default(),
                            blocked_reasons: decode_strings(order.blockedReasons()),
                            kit_order: order.kitOrder(),
                            priority: to_state_source_priority(order.priority())?,
                            crew_at_tool: order.crewAtTool(),
                            crew_by_hand: order.crewByHand(),
                            crew_cap: order.crewCap(),
                            crew_per_item: order.crewPerItem(),
                            items_in_flight: order.itemsInFlight(),
                            display_name: text(order.displayName()),
                            teaches: text(order.teaches()),
                            work: order.work(),
                            rate_per_turn: order.ratePerTurn(),
                            output_grade: text(order.outputGrade()),
                            bench_tool: text(order.benchTool()),
                            drawn_inputs: decode_drawn_inputs(order.drawnInputs()),
                            lent_to_hunt: order.lentToHunt(),
                            for_tribe: order.forTribe(),
                        })
                    })
                    .collect::<Result<Vec<_>, DecodeError>>()
            })
            .transpose()?
            .unwrap_or_default(),
        auto: bench.auto(),
        auto_skipped: decode_strings(bench.autoSkipped()),
        lent_to_hunt: bench.lentToHunt(),
        kit_orders: map_rows(bench.kitOrders(), |kit| BenchKitOrderState {
            id: kit.id(),
            kit_id: text(kit.kitId()),
            kits: kit.kits(),
            done: kit.done(),
            kits_made: kit.kitsMade(),
        }),
        set_aside: decode_drawn_inputs(bench.setAside()),
        auto_wait_reason: text(bench.autoWaitReason()),
    })
}

fn decode_population(
    cohort: fb::PopulationCohortState<'_>,
) -> Result<PopulationCohortState, DecodeError> {
    Ok(PopulationCohortState {
        entity: cohort.entity(),
        band_id: cohort.bandId(),
        home: cohort.home(),
        current_x: cohort.currentX(),
        current_y: cohort.currentY(),
        is_traveling: cohort.isTraveling(),
        size: cohort.size(),
        // The raw fixed-point brackets have no wire field (see `childrenCount` / `eldersCount` in
        // `create_populations`); nothing was sent.
        children: 0,
        working: 0,
        elders: 0,
        stores: map_rows(cohort.stores(), |entry| CohortStoreState {
            item: text(entry.item()),
            quantity: entry.quantity(),
        }),
        age_turns: cohort.ageTurns(),
        turns_of_food: cohort.turnsOfFood(),
        activity: text(cohort.activity()),
        labor_assignments: decode_rows(cohort.laborAssignments(), decode_labor_assignment)?,
        idle_workers: cohort.idleWorkers(),
        working_age: cohort.workingAge(),
        work_range: cohort.workRange(),
        watched_radius: cohort.watchedRadius(),
        is_expedition: cohort.isExpedition(),
        expedition_mission: text(cohort.expeditionMission()),
        expedition_phase: text(cohort.expeditionPhase()),
        travel_target_x: cohort.travelTargetX(),
        travel_target_y: cohort.travelTargetY(),
        home_band_entity: cohort.homeBandEntity(),
        expedition_announced: cohort.expeditionAnnounced(),
        pending_reveal_x: decode_scalars(cohort.pendingRevealX()),
        pending_reveal_y: decode_scalars(cohort.pendingRevealY()),
        expedition_carry_cap: cohort.expeditionCarryCap(),
        supply_network_id: cohort.supplyNetworkId(),
        morale_delta: cohort.moraleDelta(),
        morale_cause: cohort.moraleCause(),
        output_multiplier: cohort.outputMultiplier(),
        discontent_fraction: cohort.discontentFraction(),
        last_emigrated: cohort.lastEmigrated(),
        last_immigrated: cohort.lastImmigrated(),
        grievance: cohort.grievance(),
        morale_settling: cohort.moraleSettling(),
        morale_terrain: cohort.moraleTerrain(),
        morale_climate: cohort.moraleClimate(),
        morale_unrest: cohort.moraleUnrest(),
        morale: cohort.morale(),
        generation: cohort.generation(),
        faction: cohort.faction(),
        knowledge_fragments: decode_known_fragments(cohort.knowledgeFragments()),
        harvest_task: cohort.harvestTask().map(|task| HarvestTaskState {
            kind: text(task.kind()),
            module: text(task.module()),
            band_label: text(task.bandLabel()),
            target_tile: task.targetTile(),
            target_x: task.targetX(),
            target_y: task.targetY(),
            travel_remaining: task.travelRemaining(),
            travel_total: task.travelTotal(),
            gather_remaining: task.gatherRemaining(),
            gather_total: task.gatherTotal(),
            provisions_reward: task.provisionsReward(),
            trade_goods_reward: task.tradeGoodsReward(),
            started_tick: task.startedTick(),
        }),
        scout_task: cohort.scoutTask().map(|task| ScoutTaskState {
            band_label: text(task.bandLabel()),
            target_tile: task.targetTile(),
            target_x: task.targetX(),
            target_y: task.targetY(),
            travel_remaining: task.travelRemaining(),
            travel_total: task.travelTotal(),
            reveal_radius: task.revealRadius(),
            reveal_duration: task.revealDuration(),
            morale_gain: task.moraleGain(),
            started_tick: task.startedTick(),
        }),
        accessible_stockpile: cohort.accessibleStockpile().map(|stockpile| {
            AccessibleStockpileState {
                radius: stockpile.radius(),
                entries: map_rows(stockpile.entries(), |entry| AccessibleStockpileEntryState {
                    item: text(entry.item()),
                    quantity: entry.quantity(),
                }),
            }
        }),
        settlement_stage: decode_stage_view(cohort.settlementStage()),
        tribe_settlement_stage: decode_stage_view(cohort.tribeSettlementStage()),
        tribe_id: cohort.tribeId(),
        tribe_member_bands: cohort
            .tribeMemberBands()
            .map(|bands| bands.iter().collect())
            .unwrap_or_default(),
        tribe_proposal: decode_tribe_proposal(cohort.tribeProposal()),
        food_miscounted: cohort.foodMiscounted(),
        city_id: cohort.cityId(),
        city_name: text(cohort.cityName()),
        city_ward_bands: cohort
            .cityWardBands()
            .map(|bands| bands.iter().collect())
            .unwrap_or_default(),
        city_ward_names: cohort
            .cityWardNames()
            .map(|names| names.iter().map(str::to_string).collect())
            .unwrap_or_default(),
        city_mayor_name: text(cohort.cityMayorName()),
        city_mayor_kind: cohort.cityMayorKind(),
        city_stage: decode_stage_view(cohort.cityStage()),
        city_failing_turns: cohort.cityFailingTurns(),
        city_grace_turns: cohort.cityGraceTurns(),
        city_short_of: cohort.cityShortOf(),
        city_join_turns: cohort.cityJoinTurns(),
        city_join_offer: cohort.cityJoinOffer(),
        city_join_target: cohort.cityJoinTarget(),
        ward_focus: cohort.wardFocus(),
        city_join_target_name: text(cohort.cityJoinTargetName()),
        city_join_turns_left: cohort.cityJoinTurnsLeft(),
        settlement_progress: decode_settlement_progress(cohort.settlementProgress()),
        militia: cohort.militia(),
        levied_soldiers: cohort.leviedSoldiers(),
        levy_government: text(cohort.levyGovernment()),
        army_toe: crate::codec::battles::decode_toe_rows(cohort.armyToe()),
        militia_toe: crate::codec::battles::decode_toe_rows(cohort.militiaToe()),
        armed_count: cohort.armedCount(),
        armed_short: cohort.armedShort(),
        militia_short: cohort.militiaShort(),
        army_skill: cohort.armySkill(),
        army_skill_tier: text(cohort.armySkillTier()),
        militia_skill: cohort.militiaSkill(),
        militia_skill_tier: text(cohort.militiaSkillTier()),
        wounded: cohort.wounded(),
        unfit_to_fight: cohort.unfitToFight(),
        unable_to_work: cohort.unableToWork(),
        expedition_follow_unit: cohort.expeditionFollowUnit(),
        war_party_max: cohort.warPartyMax(),
        spare_workers: cohort.spareWorkers(),
        camp_strength: cohort.campStrength(),
        guard_strength: cohort.guardStrength(),
        stationed_soldiers: cohort.stationedSoldiers(),
        has_last_battle: cohort.hasLastBattle(),
        last_battle_id: cohort.lastBattleId(),
        last_battle_turn: cohort.lastBattleTurn(),
        last_battle_killed: cohort.lastBattleKilled(),
        last_battle_wounded: cohort.lastBattleWounded(),
        last_battle_militia_killed: cohort.lastBattleMilitiaKilled(),
        last_battle_militia_wounded: cohort.lastBattleMilitiaWounded(),
        last_battle_heal_turn: cohort.lastBattleHealTurn(),
        militia_can_answer: cohort.militiaCanAnswer(),
        packs_in_sight: cohort.packsInSight(),
        pack_closing: cohort.packClosing(),
        pack_heading_for_band: cohort.packHeadingForBand(),
        material_store_panels_build: decode_material_payoffs(cohort.materialStorePanelsBuild()),
        material_store_panels_upkeep: decode_material_payoffs(cohort.materialStorePanelsUpkeep()),
        store_rows: map_rows(cohort.storeRows(), |row| StoreRowState {
            good: text(row.good()),
            group: text(row.group()),
            stock: row.stock(),
            use_per_turn: row.usePerTurn(),
            net: row.net(),
            forecast: row.forecast(),
            runout: row.runout(),
            goal: row.goal(),
            goal_turns: row.goalTurns(),
            goal_value: row.goalValue(),
            hands: row.hands(),
            short: row.short(),
            status: row.status(),
            urgency: row.urgency(),
            give_hungry: row.giveHungry(),
            give_slipping: row.giveSlipping(),
            give_routine: row.giveRoutine(),
            people_without: row.peopleWithout(),
            committed: row.committed(),
            making: row.making(),
            maker_band: row.makerBand(),
            coming: row.coming(),
            leaving: row.leaving(),
            short_before_bench: row.shortBeforeBench(),
            made: decode_good_flows(row.made()),
            used: decode_good_flows(row.used()),
            sheltered: row.sheltered(),
            open: row.open(),
            in_stores: row.inStores(),
        }),
        leadership_from_tribe: cohort.leadershipFromTribe(),
        open_asks: map_rows(cohort.openAsks(), |row| OpenAskState {
            good: text(row.good()),
            want: row.want(),
            urgency: row.urgency(),
            runout: row.runout(),
            snoozed_until: row.snoozedUntil(),
        }),
        food_income: cohort.foodIncome(),
        food_consumption: cohort.foodConsumption(),
        hunt_per_worker_provisions: cohort.huntPerWorkerProvisions(),
        band_move_tiles_per_turn: cohort.bandMoveTilesPerTurn(),
        fodder_store: cohort.fodderStore(),
        fertility_hunger: cohort.fertilityHunger(),
        fertility_reserve: cohort.fertilityReserve(),
        fertility_trend: cohort.fertilityTrend(),
        kit_item_conditions: map_rows(cohort.kitItemConditions(), |condition| {
            KitItemConditionState {
                item_id: text(condition.itemId()),
                remaining: condition.remaining(),
                count: condition.count(),
                workers_holding: condition.workersHolding(),
                workers_on_quoted_job: condition.workersOnQuotedJob(),
            }
        }),
        kit_tiers: map_rows(cohort.kitTiers(), |tiers| BandKitTiersState {
            kit_id: text(tiers.kitId()),
            attack: tiers.attack(),
            hunt_carry_per_worker_biomass: tiers.huntCarryPerWorkerBiomass(),
            forage_carry_per_worker_biomass: tiers.forageCarryPerWorkerBiomass(),
            attack_min_body_mass: tiers.attackMinBodyMass(),
            attack_max_body_mass: tiers.attackMaxBodyMass(),
            dispersion: tiers.dispersion(),
            exposure: tiers.exposure(),
            scout_vantage_range: tiers.scoutVantageRange(),
            build_rate: tiers.buildRate(),
            build_work_per_worker: tiers.buildWorkPerWorker(),
            build_work_saturating_crew: tiers.buildWorkSaturatingCrew(),
            build_work_branch: text(tiers.buildWorkBranch()),
            build_work_rung: text(tiers.buildWorkRung()),
            hunt_carry_saturating_crew: tiers.huntCarrySaturatingCrew(),
            forage_carry_saturating_crew: tiers.forageCarrySaturatingCrew(),
            hunt_carry_bare_per_worker_biomass: tiers.huntCarryBarePerWorkerBiomass(),
            forage_carry_bare_per_worker_biomass: tiers.forageCarryBarePerWorkerBiomass(),
        }),
        hunter_attack: cohort.hunterAttack(),
        hunt_carry_per_worker_biomass: cohort.huntCarryPerWorkerBiomass(),
        forage_carry_per_worker_biomass: cohort.forageCarryPerWorkerBiomass(),
        kit_id: text(cohort.kitId()),
        expedition_forecast_horizon_turns: cohort.expeditionForecastHorizonTurns(),
        scout_vantage_range: cohort.scoutVantageRange(),
        warrior_attack: cohort.warriorAttack(),
        founding_min_workers: cohort.foundingMinWorkers(),
        founding_parent_min_workers: cohort.foundingParentMinWorkers(),
        material_batches: map_rows(cohort.materialBatches(), |batch| MaterialBatchState {
            material_id: text(batch.materialId()),
            amount: batch.amount(),
            readings: map_rows(batch.readings(), |reading| CharacteristicReadingState {
                axis: text(reading.axis()),
                value: reading.value(),
                band_name: text(reading.bandName()),
            }),
            variety_name: text(batch.varietyName()),
        }),
        bench: cohort
            .bench()
            .map(decode_bench)
            .transpose()?
            .unwrap_or_default(),
        craft_offers: map_rows(cohort.craftOffers(), |offer| CraftOfferState {
            recipe_id: text(offer.recipeId()),
            display_name: text(offer.displayName()),
            group: text(offer.group()),
            output_item_id: text(offer.outputItemId()),
            available: offer.available(),
            reason: text(offer.reason()),
            severity: text(offer.severity()),
            shortfalls: decode_shortfalls(offer.shortfalls()),
            output_grade: text(offer.outputGrade()),
            on_bench: offer.onBench(),
            recipe_label: text(offer.recipeLabel()),
            makes: text(offer.makes()),
            lasts: text(offer.lasts()),
            suggested: offer.suggested(),
            owned_at_tier: offer.ownedAtTier(),
            queueable: offer.queueable(),
            output_material_id: text(offer.outputMaterialId()),
        }),
        equipment_batches: map_rows(cohort.equipmentBatches(), |batch| EquipmentBatchState {
            item_id: text(batch.itemId()),
            tier_id: text(batch.tierId()),
            grade: text(batch.grade()),
            count: batch.count(),
            remaining: batch.remaining(),
            quanta_left: batch.quantaLeft(),
            quantum_noun: text(batch.quantumNoun()),
            life: text(batch.life()),
            life_severity: text(batch.lifeSeverity()),
        }),
        children_count: cohort.childrenCount(),
        elders_count: cohort.eldersCount(),
        hunt_crews: map_rows(cohort.huntCrews(), |crew| BandKitCrewState {
            workers: crew.workers(),
            hunter_attack: crew.hunterAttack(),
            item_ids: decode_strings(crew.itemIds()),
        }),
        expedition_destination_band: cohort.expeditionDestinationBand(),
        expedition_destination_name: text(cohort.expeditionDestinationName()),
        expedition_cargo_food: cohort.expeditionCargoFood(),
        expedition_cargo_materials: decode_material_payoffs(cohort.expeditionCargoMaterials()),
        transfer_received: cohort.transferReceived(),
        transfer_sent: cohort.transferSent(),
        carry_per_worker: cohort.carryPerWorker(),
        transfer_received_turn: cohort.transferReceivedTurn(),
        transfer_sent_turn: cohort.transferSentTurn(),
        upkeep_fund_mode: text(cohort.upkeepFundMode()),
        fodder_need: cohort.fodderNeed(),
        fodder_income: cohort.fodderIncome(),
        turns_of_fodder: cohort.turnsOfFodder(),
        material_upkeep_need: decode_material_payoffs(cohort.materialUpkeepNeed()),
        material_upkeep_income: decode_material_payoffs(cohort.materialUpkeepIncome()),
        material_store: decode_material_payoffs(cohort.materialStore()),
        roadwork_demand: cohort.roadworkDemand(),
        roadwork_supplied: cohort.roadworkSupplied(),
        roadwork_shortfall: cohort.roadworkShortfall(),
        pool_toe: map_rows(cohort.poolToe(), |line| PoolToeLineState {
            pool: text(line.pool()),
            item_id: text(line.itemId()),
            required: line.required(),
            filled: line.filled(),
        }),
        // The keeping pools' crew accounts (issue #715) — what each pool's bill left standing.
        pool_crew: map_rows(cohort.poolCrew(), |line| PoolCrewLineState {
            pool: text(line.pool()),
            idle_keepers: line.idleKeepers(),
            keepers: line.keepers(),
        }),
        transfer_local_received_turn: cohort.transferLocalReceivedTurn(),
        transfer_local_sent_turn: cohort.transferLocalSentTurn(),
        transfer_route_received_turn: cohort.transferRouteReceivedTurn(),
        transfer_route_sent_turn: cohort.transferRouteSentTurn(),
        fodder_transfer_local_received_turn: cohort.fodderTransferLocalReceivedTurn(),
        fodder_transfer_local_sent_turn: cohort.fodderTransferLocalSentTurn(),
        fodder_transfer_route_received_turn: cohort.fodderTransferRouteReceivedTurn(),
        fodder_transfer_route_sent_turn: cohort.fodderTransferRouteSentTurn(),
        expedition_cargo_fodder: cohort.expeditionCargoFodder(),
        expedition_trade_fodder_carry_weight: cohort.carryFodderWeight(),
        name: text(cohort.name()),
        loadout_window: cohort
            .loadoutWindow()
            .map(decode_loadout_window)
            .transpose()?,
        transfer_crossings: map_rows(cohort.transferCrossings(), |crossing| {
            TransferCrossingState {
                commodity: text(crossing.commodity()),
                readings: map_rows(crossing.readings(), |reading| CharacteristicReadingState {
                    axis: text(reading.axis()),
                    value: reading.value(),
                    band_name: text(reading.bandName()),
                }),
                direction: crossing.direction(),
                link: crossing.link(),
                cause: crossing.cause(),
                counterparty_band_id: crossing.counterpartyBandId(),
                counterparty_name: text(crossing.counterpartyName()),
                counterparty_faction: crossing.counterpartyFaction(),
                party_id: crossing.partyId(),
                amount: crossing.amount(),
                has_store: crossing.hasStore(),
                store_x: crossing.storeX(),
                store_y: crossing.storeY(),
            }
        }),
        pooling_links: map_rows(cohort.poolingLinks(), |link| PoolingLinkState {
            band_id: link.bandId(),
            distance_tiles: link.distanceTiles(),
            rung_id: text(link.rungId()),
        }),
        supply_network_span_tiles: cohort.supplyNetworkSpanTiles(),
        food_need: cohort.foodNeed(),
        food_shortfall: cohort.foodShortfall(),
        founding_lines: cohort.foundingLines(),
        food_spoiled: cohort.foodSpoiled(),
        homeward_workers: cohort.homewardWorkers(),
        homeward_food: cohort.homewardFood(),
        homeward_food_spoils: cohort.homewardFoodSpoils(),
        homeward_next_load_in: cohort.homewardNextLoadIn(),
        homeward_all_home_in: cohort.homewardAllHomeIn(),
        move_ferry_reach_tiles: cohort.moveFerryReachTiles(),
        long_move_leaves_food: cohort.longMoveLeavesFood(),
        long_move_leaves_items: cohort.longMoveLeavesItems(),
        long_move_leaves_materials: cohort.longMoveLeavesMaterials(),
        long_move_stores_food: cohort.longMoveStoresFood(),
        long_move_stores_items: cohort.longMoveStoresItems(),
        long_move_stores_materials: cohort.longMoveStoresMaterials(),
        goods_weathering: cohort.goodsWeathering(),
        storehouse_build_min_saved: cohort.storehouseBuildMinSaved(),
        open_stores: map_rows(cohort.openStores(), |row| OpenStoreRefState {
            x: row.x(),
            y: row.y(),
            branch: text(row.branch()),
        }),
        fetch_room: cohort.fetchRoom(),
        food_left_behind: cohort.foodLeftBehind(),
        craft_suggestions: map_rows(cohort.craftSuggestions(), |suggestion| {
            CraftSuggestionState {
                item_id: text(suggestion.itemId()),
                count: suggestion.count(),
                workers_without: suggestion.workersWithout(),
                work_per_turn: suggestion.workPerTurn(),
                sources: map_rows(suggestion.sources(), |source| CraftSuggestionSourceState {
                    kind: text(source.kind()),
                    job: text(source.job()),
                    target_x: source.targetX(),
                    target_y: source.targetY(),
                    fauna_id: text(source.faunaId()),
                    material: text(source.material()),
                    missing_units: source.missingUnits(),
                    workers_without: source.workersWithout(),
                    work_per_turn: source.workPerTurn(),
                    for_tribe: source.forTribe(),
                    asked_band: source.askedBand(),
                }),
                shortfalls: decode_shortfalls(suggestion.shortfalls()),
                upcoming_count: suggestion.upcomingCount(),
                expires_in_turns: suggestion.expiresInTurns(),
                lead_turns: suggestion.leadTurns(),
                display_name: text(suggestion.displayName()),
                reason: text(suggestion.reason()),
                bench_turns_saved: suggestion.benchTurnsSaved(),
                bench_build_turns: suggestion.benchBuildTurns(),
                for_tribe_count: suggestion.forTribeCount(),
            }
        }),
        fertility_ceiling: cohort.fertilityCeiling(),
        breeding_population: cohort.breedingPopulation(),
        breeding_ceiling: cohort.breedingCeiling(),
        morale_culture: cohort.moraleCulture(),
        has_belief_anchor: cohort.hasBeliefAnchor(),
        belief_anchor_x: cohort.beliefAnchorX(),
        belief_anchor_y: cohort.beliefAnchorY(),
        belief_reach_x: decode_scalars(cohort.beliefReachX()),
        belief_reach_y: decode_scalars(cohort.beliefReachY()),
        belief_relay_hops: cohort.beliefRelayHops(),
        belief_relay_reach_x: decode_scalars(cohort.beliefRelayReachX()),
        belief_relay_reach_y: decode_scalars(cohort.beliefRelayReachY()),
        cut_off: cohort.cutOff(),
        heart_bond: cohort.heartBond(),
        heart_last_contact_turn: cohort.heartLastContactTurn(),
        independence_grievance_threshold: cohort.independenceGrievanceThreshold(),
        culture_traits: decode_scalars(cohort.cultureTraits()),
        culture_ancestor_pull: decode_scalars(cohort.cultureAncestorPull()),
        culture_drift_source_band: cohort.cultureDriftSourceBand(),
        culture_drift_axis: cohort.cultureDriftAxis(),
        culture_drift_delta: cohort.cultureDriftDelta(),
        culture_break_away_risk: cohort.cultureBreakAwayRisk(),
        breeding_members: map_rows(cohort.breedingMembers(), |member| BreedingMemberState {
            band_id: member.bandId(),
            lines: member.lines(),
            people: member.people(),
            fading: member.fading(),
        }),
        breeding_peoples: map_rows(cohort.breedingPeoples(), |people| BreedingPeopleState {
            faction: people.faction(),
            lines: people.lines(),
            fading: people.fading(),
        }),
        idle_mustered: cohort.idleMustered(),
        hunt_meals: map_rows(cohort.huntMeals(), |meal| KeepingMealState {
            keeping: text(meal.keeping()),
            food: meal.food(),
        }),
        comm_range_tiles: cohort.commRangeTiles(),
        kit_needs: map_rows(cohort.kitNeeds(), |need| KitNeedState {
            kit_id: text(need.kitId()),
            display_name: text(need.displayName()),
            jobs: decode_strings(need.jobs()),
            people: need.people(),
            items: map_rows(need.items(), |item| KitNeedItemState {
                item_id: text(item.itemId()),
                workers_per_unit: item.workersPerUnit(),
                have: item.have(),
                queued: item.queued(),
                claimed: item.claimed(),
                short: item.short(),
                finished: item.finished(),
                recipes: map_rows(item.recipes(), |recipe| KitNeedRecipeState {
                    recipe_id: text(recipe.recipeId()),
                    output_per_pass: recipe.outputPerPass(),
                    inputs: decode_material_amounts(recipe.inputs()),
                }),
            }),
        }),
        materials_free: decode_material_amounts(cohort.materialsFree()),
        culture_pressures: map_rows(cohort.culturePressures(), |row| CulturePressureState {
            faction: row.faction(),
            pressure: row.pressure(),
            phase: row.phase(),
            close: row.close(),
            turns_to_next: row.turnsToNext(),
        }),
        envoy_terms: crate::codec::treaties::decode_terms(cohort.envoyTerms()),
        leader_name: text(cohort.leaderName()),
        leader_kind: cohort.leaderKind(),
        leadership_practice: cohort.leadershipPractice(),
        leadership_threshold: cohort.leadershipThreshold(),
        leadership_from_builds: cohort.leadershipFromBuilds(),
        leadership_from_splits: cohort.leadershipFromSplits(),
        leadership_from_herd: cohort.leadershipFromHerd(),
        leadership_from_stages: cohort.leadershipFromStages(),
        band_improvements: map_rows(cohort.bandImprovements(), |row| BandImprovementState {
            branch: text(row.branch()),
            current_rung: text(row.currentRung()),
            build_destination_rung: text(row.buildDestinationRung()),
            build_legs: map_rows(row.buildLegs(), |leg| BuildLegState {
                rung: text(leg.rung()),
                work_remaining: leg.workRemaining(),
                turns_remaining: leg.turnsRemaining(),
            }),
            build_turns_remaining: row.buildTurnsRemaining(),
            build_blocked_reason: text(row.buildBlockedReason()),
            upkeep_demand: row.upkeepDemand(),
            upkeep_supplied: row.upkeepSupplied(),
            upkeep_shortfall: row.upkeepShortfall(),
            neglect_turns: row.neglectTurns(),
            has_neglect_grace: row.hasNeglectGrace(),
            neglect_grace_remaining: row.neglectGraceRemaining(),
            upkeep_workers_needed: row.upkeepWorkersNeeded(),
            upkeep_hands: row.upkeepHands(),
            upkeep_tools_short: row.upkeepToolsShort(),
            upkeep_toe: decode_upkeep_toe(row.upkeepToe()),
            builders_staffed: row.buildersStaffed(),
            builders_kitted: row.buildersKitted(),
            builders_cap: row.buildersCap(),
            build_toe: decode_build_toe(row.buildToe()),
            is_queued: row.isQueued(),
            build_fraction: row.buildFraction(),
            is_repair: row.isRepair(),
        }),
        tribe_threshold: cohort.tribeThreshold(),
        tribe_weights: cohort
            .tribeWeights()
            .map(decode_tribe_closeness)
            .unwrap_or_default(),
        tribe_pairs: map_rows(cohort.tribePairs(), |row| TribePairState {
            partner_band: row.partnerBand(),
            partner_name: text(row.partnerName()),
            points: row.points(),
            contribution: row
                .contribution()
                .map(decode_tribe_closeness)
                .unwrap_or_default(),
            partner_has_leader: row.partnerHasLeader(),
        }),
        tribe_name: text(cohort.tribeName()),
        tribe_member_names: decode_strings(cohort.tribeMemberNames()),
        tribe_leader_name: text(cohort.tribeLeaderName()),
        tribe_leader_kind: cohort.tribeLeaderKind(),
        scouting_range_max: cohort.scoutingRangeMax(),
        predators_kept_off: cohort.predatorsKeptOff(),
        leader_reach: cohort.leaderReach(),
        leader_load: cohort.leaderLoad(),
        tribe_leader_reach: cohort.tribeLeaderReach(),
        tribe_leader_load: cohort.tribeLeaderLoad(),
        orders_carried_out: cohort.ordersCarriedOut(),
        leader_orders_carried_out: cohort.leaderOrdersCarriedOut(),
        leader_id: cohort.leaderId(),
        leaders_earned: cohort.leadersEarned(),
        tribe_leader_id: cohort.tribeLeaderId(),
        tribe_leader_acting: cohort.tribeLeaderActing(),
        tribe_leader_acting_turns_left: cohort.tribeLeaderActingTurnsLeft(),
        tribe_leadership_practice: cohort.tribeLeadershipPractice(),
        tribe_leadership_threshold: cohort.tribeLeadershipThreshold(),
        leader_banks: map_rows(cohort.leaderBanks(), decode_leader_bank),
        tribe_leader_banks: map_rows(cohort.tribeLeaderBanks(), decode_leader_bank),
        leader_help: map_rows(cohort.leaderHelp(), decode_leader_help),
        belief_anchor_weight: cohort.beliefAnchorWeight(),
        morale_cohesion: cohort.moraleCohesion(),
        cohesion_headcount: cohort.cohesionHeadcount(),
        cohesion_ceiling: cohort.cohesionCeiling(),
        morale_fresh_water: cohort.moraleFreshWater(),
        morale_war: cohort.moraleWar(),
        morale_leadership: cohort.moraleLeadership(),
        tribe_levy_ceiling: cohort.tribeLevyCeiling(),
        tribe_scouting_range: cohort.tribeScoutingRange(),
        tribe_works: map_rows(cohort.tribeWorks(), |row| TribeWorkState {
            x: row.x(),
            y: row.y(),
            branch: text(row.branch()),
            target_rung: text(row.targetRung()),
            priority: match row.priority() {
                fb::SourcePriority::High => SourcePriorityState::High,
                fb::SourcePriority::Low => SourcePriorityState::Low,
                _ => SourcePriorityState::Normal,
            },
            bands: row
                .bands()
                .map(|bands| bands.iter().collect())
                .unwrap_or_default(),
            workers: row.workers(),
        }),
        spoil_ahead: map_rows(cohort.spoilAhead(), |row| KeepingSpoilState {
            keeping: text(row.keeping()),
            food: row.food(),
        }),
        storage_build_min_saved: cohort.storageBuildMinSaved(),
        held_stores: map_rows(cohort.heldStores(), |row| HeldStoreState {
            rung: text(row.rung()),
            keeping: text(row.keeping()),
            shelf_life_turns: row.shelfLifeTurns(),
        }),
        chief_proposals: map_rows(cohort.chiefProposals(), |row| ChiefProposalState {
            build_key: text(row.buildKey()),
            rung: text(row.rung()),
            branch: text(row.branch()),
            verb: text(row.verb()),
            phrase: text(row.phrase()),
            has_tile: row.hasTile(),
            tile_x: row.tileX(),
            tile_y: row.tileY(),
            reason: text(row.reason()),
            food_saved: row.foodSaved(),
            idle: row.idle(),
            idle_turns: row.idleTurns(),
            escalation: row.escalation(),
            keep_raises: map_rows(row.keepRaises(), |raise| KeepRaiseState {
                material: text(raise.material()),
                from: raise.from(),
                to: raise.to(),
            }),
            text: text(row.text()),
            trigger: text(row.trigger()),
            feedable: row.feedable(),
            mouths: row.mouths(),
        }),
        storage_saves: map_rows(cohort.storageSaves(), |row| StorageSaveState {
            rung: text(row.rung()),
            keeping: text(row.keeping()),
            food_saved: row.foodSaved(),
            lesson_known: row.lessonKnown(),
            declared: row.declared(),
            material_id: text(row.materialId()),
            material_needed: row.materialNeeded(),
            material_on_hand: row.materialOnHand(),
            tile_kept: row.tileKept(),
            goods_saved: row.goodsSaved(),
            build_work: row.buildWork(),
            upkeep_work: row.upkeepWork(),
        }),
        food_into_store: cohort.foodIntoStore(),
        food_from_store: cohort.foodFromStore(),
        food_in_stores_in_reach: cohort.foodInStoresInReach(),
        band_orders: map_rows(cohort.bandOrders(), |row| BandOrderState {
            kind: text(row.kind()),
            target: row.target(),
            priority: match row.priority() {
                fb::SourcePriority::High => SourcePriorityState::High,
                fb::SourcePriority::Low => SourcePriorityState::Low,
                _ => SourcePriorityState::Normal,
            },
            chief_owned: row.chiefOwned(),
            draw: row.draw(),
            on_hand: row.onHand(),
            has_site: row.hasSite(),
            site_x: row.siteX(),
            site_y: row.siteY(),
            has_consumers: row.hasConsumers(),
            hold_heads: row.holdHeads(),
            hold_wanted: row.holdWanted(),
            refill_heads: row.refillHeads(),
            refill_wanted: row.refillWanted(),
            take: row.take(),
            sustainable: row.sustainable(),
            limit: text(row.limit()),
            limit_item: text(row.limitItem()),
            land_gives: row.landGives(),
            limit_count: row.limitCount(),
        }),
    })
}

/// `PopulationCohortState.transferCrossings` — one row per crossing, a material's reading in the
/// `MaterialBatchState.readings` shape.
fn create_transfer_crossings<'a>(
    builder: &mut FbBuilder<'a>,
    crossings: &[TransferCrossingState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::TransferCrossingState<'a>>>> {
    let rows: Vec<_> = crossings
        .iter()
        .map(|crossing| {
            let commodity = builder.shared_string(&crossing.commodity);
            let counterparty_name = builder.shared_string(&crossing.counterparty_name);
            let readings: Vec<_> = crossing
                .readings
                .iter()
                .map(|reading| {
                    let axis = builder.shared_string(&reading.axis);
                    let band_name = builder.shared_string(&reading.band_name);
                    fb::CharacteristicReading::create(
                        builder,
                        &fb::CharacteristicReadingArgs {
                            axis: Some(axis),
                            value: reading.value,
                            bandName: Some(band_name),
                        },
                    )
                })
                .collect();
            let readings = builder.create_vector(&readings);
            fb::TransferCrossingState::create(
                builder,
                &fb::TransferCrossingStateArgs {
                    commodity: Some(commodity),
                    readings: Some(readings),
                    direction: crossing.direction,
                    link: crossing.link,
                    cause: crossing.cause,
                    counterpartyBandId: crossing.counterparty_band_id,
                    counterpartyName: Some(counterparty_name),
                    counterpartyFaction: crossing.counterparty_faction,
                    partyId: crossing.party_id,
                    amount: crossing.amount,
                    hasStore: crossing.has_store,
                    storeX: crossing.store_x,
                    storeY: crossing.store_y,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `PopulationCohortState.breedingMembers`.
fn create_breeding_members<'a>(
    builder: &mut FbBuilder<'a>,
    members: &[BreedingMemberState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BreedingMemberState<'a>>>> {
    let rows: Vec<_> = members
        .iter()
        .map(|member| {
            fb::BreedingMemberState::create(
                builder,
                &fb::BreedingMemberStateArgs {
                    bandId: member.band_id,
                    lines: member.lines,
                    people: member.people,
                    fading: member.fading,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `PopulationCohortState.breedingPeoples`.
fn create_breeding_peoples<'a>(
    builder: &mut FbBuilder<'a>,
    peoples: &[BreedingPeopleState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BreedingPeopleState<'a>>>> {
    let rows: Vec<_> = peoples
        .iter()
        .map(|people| {
            fb::BreedingPeopleState::create(
                builder,
                &fb::BreedingPeopleStateArgs {
                    faction: people.faction,
                    lines: people.lines,
                    fading: people.fading,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// A `SettlementStageView` table.
fn create_stage_view<'a>(
    builder: &mut FbBuilder<'a>,
    stage: &SettlementStageViewState,
) -> WIPOffset<fb::SettlementStageView<'a>> {
    let id = builder.shared_string(&stage.id);
    let label = builder.shared_string(&stage.label);
    let icon = builder.shared_string(&stage.icon);
    fb::SettlementStageView::create(
        builder,
        &fb::SettlementStageViewArgs {
            id: Some(id),
            label: Some(label),
            icon: Some(icon),
        },
    )
}

/// A `SettlementProgressState` table.
fn create_settlement_progress<'a>(
    builder: &mut FbBuilder<'a>,
    progress: &SettlementProgressState,
) -> WIPOffset<fb::SettlementProgressState<'a>> {
    let stage_id = builder.shared_string(&progress.stage_id);
    let stage_label = builder.shared_string(&progress.stage_label);
    let stage_icon = builder.shared_string(&progress.stage_icon);
    let store_need_rung = builder.shared_string(&progress.store_need_rung);
    let store_need_label = builder.shared_string(&progress.store_need_label);
    let store_have_label = builder.shared_string(&progress.store_have_label);
    fb::SettlementProgressState::create(
        builder,
        &fb::SettlementProgressStateArgs {
            stageId: Some(stage_id),
            stageLabel: Some(stage_label),
            stageIcon: Some(stage_icon),
            people: progress.people,
            peopleNeed: progress.people_need,
            peopleLinked: progress.people_linked,
            storeNeedRung: Some(store_need_rung),
            storeNeedLabel: Some(store_need_label),
            storeHaveLabel: Some(store_have_label),
            storeMet: progress.store_met,
            storeBuildFraction: progress.store_build_fraction,
            food: progress.food,
            foodNeed: progress.food_need,
            belief: progress.belief,
            beliefNeed: progress.belief_need,
        },
    )
}

/// A `SettlementProgressState` table.
fn decode_settlement_progress(
    progress: Option<fb::SettlementProgressState<'_>>,
) -> SettlementProgressState {
    progress
        .map(|p| SettlementProgressState {
            stage_id: text(p.stageId()),
            stage_label: text(p.stageLabel()),
            stage_icon: text(p.stageIcon()),
            people: p.people(),
            people_need: p.peopleNeed(),
            people_linked: p.peopleLinked(),
            store_need_rung: text(p.storeNeedRung()),
            store_need_label: text(p.storeNeedLabel()),
            store_have_label: text(p.storeHaveLabel()),
            store_met: p.storeMet(),
            store_build_fraction: p.storeBuildFraction(),
            food: p.food(),
            food_need: p.foodNeed(),
            belief: p.belief(),
            belief_need: p.beliefNeed(),
        })
        .unwrap_or_default()
}

/// A `TribeProposalState` table.
fn create_tribe_proposal<'a>(
    builder: &mut FbBuilder<'a>,
    proposal: &TribeProposalState,
) -> WIPOffset<fb::TribeProposalState<'a>> {
    let key = builder.shared_string(&proposal.key);
    let kind = builder.shared_string(&proposal.kind);
    let text = builder.shared_string(&proposal.text);
    let title = builder.shared_string(&proposal.title);
    let purpose = builder.shared_string(&proposal.purpose);
    fb::TribeProposalState::create(
        builder,
        &fb::TribeProposalStateArgs {
            key: Some(key),
            kind: Some(kind),
            text: Some(text),
            tileX: proposal.tile_x,
            tileY: proposal.tile_y,
            forBand: proposal.for_band,
            title: Some(title),
            purpose: Some(purpose),
        },
    )
}

fn decode_tribe_proposal(proposal: Option<fb::TribeProposalState<'_>>) -> TribeProposalState {
    proposal
        .map(|proposal| TribeProposalState {
            key: text(proposal.key()),
            kind: text(proposal.kind()),
            text: text(proposal.text()),
            tile_x: proposal.tileX(),
            tile_y: proposal.tileY(),
            for_band: proposal.forBand(),
            title: text(proposal.title()),
            purpose: text(proposal.purpose()),
        })
        .unwrap_or_default()
}

fn decode_stage_view(stage: Option<fb::SettlementStageView<'_>>) -> SettlementStageViewState {
    stage
        .map(|stage| SettlementStageViewState {
            id: text(stage.id()),
            label: text(stage.label()),
            icon: text(stage.icon()),
        })
        .unwrap_or_default()
}

/// A `TribeClosenessState` table.
fn create_tribe_closeness<'a>(
    builder: &mut FbBuilder<'a>,
    inputs: &TribeClosenessState,
) -> WIPOffset<fb::TribeClosenessState<'a>> {
    fb::TribeClosenessState::create(
        builder,
        &fb::TribeClosenessStateArgs {
            origin: inputs.origin,
            likeness: inputs.likeness,
            tie: inputs.tie,
            belief: inputs.belief,
            monument: inputs.monument,
            acting: inputs.acting,
            settlement: inputs.settlement,
        },
    )
}

fn decode_tribe_closeness(table: fb::TribeClosenessState<'_>) -> TribeClosenessState {
    TribeClosenessState {
        origin: table.origin(),
        likeness: table.likeness(),
        tie: table.tie(),
        belief: table.belief(),
        monument: table.monument(),
        acting: table.acting(),
        settlement: table.settlement(),
    }
}

/// `PopulationCohortState.tribePairs`.
fn create_tribe_pairs<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[TribePairState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::TribePairState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let partner_name = builder.shared_string(&row.partner_name);
            let contribution = create_tribe_closeness(builder, &row.contribution);
            fb::TribePairState::create(
                builder,
                &fb::TribePairStateArgs {
                    partnerBand: row.partner_band,
                    partnerName: Some(partner_name),
                    points: row.points,
                    contribution: Some(contribution),
                    partnerHasLeader: row.partner_has_leader,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.tribeWorks`.
fn create_tribe_works<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[TribeWorkState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::TribeWorkState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let branch = builder.shared_string(&row.branch);
            let target_rung = builder.shared_string(&row.target_rung);
            let bands = builder.create_vector(&row.bands);
            fb::TribeWorkState::create(
                builder,
                &fb::TribeWorkStateArgs {
                    x: row.x,
                    y: row.y,
                    branch: Some(branch),
                    targetRung: Some(target_rung),
                    priority: match row.priority {
                        SourcePriorityState::Normal => fb::SourcePriority::Normal,
                        SourcePriorityState::High => fb::SourcePriority::High,
                        SourcePriorityState::Low => fb::SourcePriority::Low,
                    },
                    bands: Some(bands),
                    workers: row.workers,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.bandImprovements`.
fn create_band_improvements<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[BandImprovementState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BandImprovementState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let branch = builder.shared_string(&row.branch);
            let current_rung = builder.shared_string(&row.current_rung);
            let build_destination_rung = builder.shared_string(&row.build_destination_rung);
            let leg_offsets: Vec<_> = row
                .build_legs
                .iter()
                .map(|leg: &BuildLegState| {
                    let rung = builder.shared_string(&leg.rung);
                    fb::BuildLegState::create(
                        builder,
                        &fb::BuildLegStateArgs {
                            rung: Some(rung),
                            workRemaining: leg.work_remaining,
                            turnsRemaining: leg.turns_remaining,
                        },
                    )
                })
                .collect();
            let build_legs = builder.create_vector(&leg_offsets);
            let build_blocked_reason = builder.shared_string(&row.build_blocked_reason);
            let upkeep_toe = create_upkeep_toe(builder, &row.upkeep_toe);
            let build_toe = create_build_toe(builder, &row.build_toe);
            fb::BandImprovementState::create(
                builder,
                &fb::BandImprovementStateArgs {
                    branch: Some(branch),
                    currentRung: Some(current_rung),
                    buildDestinationRung: Some(build_destination_rung),
                    buildLegs: Some(build_legs),
                    buildTurnsRemaining: row.build_turns_remaining,
                    buildBlockedReason: Some(build_blocked_reason),
                    upkeepDemand: row.upkeep_demand,
                    upkeepSupplied: row.upkeep_supplied,
                    upkeepShortfall: row.upkeep_shortfall,
                    neglectTurns: row.neglect_turns,
                    hasNeglectGrace: row.has_neglect_grace,
                    neglectGraceRemaining: row.neglect_grace_remaining,
                    upkeepWorkersNeeded: row.upkeep_workers_needed,
                    upkeepHands: row.upkeep_hands,
                    upkeepToolsShort: row.upkeep_tools_short,
                    upkeepToe: upkeep_toe,
                    buildersStaffed: row.builders_staffed,
                    buildersKitted: row.builders_kitted,
                    buildersCap: row.builders_cap,
                    buildToe: build_toe,
                    isQueued: row.is_queued,
                    buildFraction: row.build_fraction,
                    isRepair: row.is_repair,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.culturePressures`.
fn create_culture_pressures<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[CulturePressureState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::CulturePressureState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            fb::CulturePressureState::create(
                builder,
                &fb::CulturePressureStateArgs {
                    faction: row.faction,
                    pressure: row.pressure,
                    phase: row.phase,
                    close: row.close,
                    turnsToNext: row.turns_to_next,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.leaderBanks` and `tribeLeaderBanks`.
fn create_leader_banks<'a>(
    builder: &mut FbBuilder<'a>,
    banks: &[LeaderBankState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::LeaderBankState<'a>>>> {
    let offsets: Vec<_> = banks
        .iter()
        .map(|bank| {
            let specialty = builder.shared_string(&bank.specialty);
            let specialty_word = builder.shared_string(&bank.specialty_word);
            fb::LeaderBankState::create(
                builder,
                &fb::LeaderBankStateArgs {
                    specialty: Some(specialty),
                    specialtyWord: Some(specialty_word),
                    practice: bank.practice,
                    threshold: bank.threshold,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `StoreRowState.made` / `used`.
fn create_good_flows<'a>(
    builder: &mut FbBuilder<'a>,
    flows: &[GoodFlowState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::GoodFlowState<'a>>>> {
    let offsets: Vec<_> = flows
        .iter()
        .map(|flow| {
            let source = builder.shared_string(&flow.source);
            fb::GoodFlowState::create(
                builder,
                &fb::GoodFlowStateArgs {
                    source: Some(source),
                    amount: flow.amount,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_leader_bank(row: fb::LeaderBankState<'_>) -> LeaderBankState {
    LeaderBankState {
        specialty: text(row.specialty()),
        specialty_word: text(row.specialtyWord()),
        practice: row.practice(),
        threshold: row.threshold(),
    }
}

/// `PopulationCohortState.leaderHelp`.
fn create_leader_help<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[LeaderHelpState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::LeaderHelpState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let specialty = builder.shared_string(&row.specialty);
            let specialty_word = builder.shared_string(&row.specialty_word);
            fb::LeaderHelpState::create(
                builder,
                &fb::LeaderHelpStateArgs {
                    specialty: Some(specialty),
                    specialtyWord: Some(specialty_word),
                    help: row.help,
                    fromBandLeader: row.from_band_leader,
                    fromTribeLeader: row.from_tribe_leader,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_leader_help(row: fb::LeaderHelpState<'_>) -> LeaderHelpState {
    LeaderHelpState {
        specialty: text(row.specialty()),
        specialty_word: text(row.specialtyWord()),
        help: row.help(),
        from_band_leader: row.fromBandLeader(),
        from_tribe_leader: row.fromTribeLeader(),
    }
}

fn decode_good_flows(
    flows: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::GoodFlowState<'_>>>>,
) -> Vec<GoodFlowState> {
    map_rows(flows, |flow| GoodFlowState {
        source: text(flow.source()),
        amount: flow.amount(),
    })
}

/// `PopulationCohortState.storeRows`.
fn create_store_rows<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[StoreRowState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::StoreRowState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let good = builder.shared_string(&row.good);
            let group = builder.shared_string(&row.group);
            let made = create_good_flows(builder, &row.made);
            let used = create_good_flows(builder, &row.used);
            fb::StoreRowState::create(
                builder,
                &fb::StoreRowStateArgs {
                    good: Some(good),
                    group: Some(group),
                    stock: row.stock,
                    usePerTurn: row.use_per_turn,
                    net: row.net,
                    forecast: row.forecast,
                    runout: row.runout,
                    goal: row.goal,
                    goalTurns: row.goal_turns,
                    goalValue: row.goal_value,
                    hands: row.hands,
                    short: row.short,
                    status: row.status,
                    urgency: row.urgency,
                    giveHungry: row.give_hungry,
                    giveSlipping: row.give_slipping,
                    giveRoutine: row.give_routine,
                    peopleWithout: row.people_without,
                    committed: row.committed,
                    making: row.making,
                    makerBand: row.maker_band,
                    coming: row.coming,
                    leaving: row.leaving,
                    shortBeforeBench: row.short_before_bench,
                    made: Some(made),
                    used: Some(used),
                    sheltered: row.sheltered,
                    open: row.open,
                    inStores: row.in_stores,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.openAsks`.
fn create_open_asks<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[OpenAskState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::OpenAskState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let good = builder.shared_string(&row.good);
            fb::OpenAskState::create(
                builder,
                &fb::OpenAskStateArgs {
                    good: Some(good),
                    want: row.want,
                    urgency: row.urgency,
                    runout: row.runout,
                    snoozedUntil: row.snoozed_until,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.bandOrders`.
fn create_band_orders<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[BandOrderState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::BandOrderState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let kind = builder.shared_string(&row.kind);
            let limit = builder.shared_string(&row.limit);
            let limit_item = builder.shared_string(&row.limit_item);
            fb::BandOrderState::create(
                builder,
                &fb::BandOrderStateArgs {
                    kind: Some(kind),
                    target: row.target,
                    priority: match row.priority {
                        SourcePriorityState::Normal => fb::SourcePriority::Normal,
                        SourcePriorityState::High => fb::SourcePriority::High,
                        SourcePriorityState::Low => fb::SourcePriority::Low,
                    },
                    chiefOwned: row.chief_owned,
                    draw: row.draw,
                    onHand: row.on_hand,
                    hasSite: row.has_site,
                    siteX: row.site_x,
                    siteY: row.site_y,
                    hasConsumers: row.has_consumers,
                    holdHeads: row.hold_heads,
                    holdWanted: row.hold_wanted,
                    refillHeads: row.refill_heads,
                    refillWanted: row.refill_wanted,
                    take: row.take,
                    sustainable: row.sustainable,
                    limit: Some(limit),
                    limitItem: Some(limit_item),
                    landGives: row.land_gives,
                    limitCount: row.limit_count,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.spoilAhead`.
fn create_spoil_ahead<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[KeepingSpoilState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::KeepingSpoil<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let keeping = builder.shared_string(&row.keeping);
            fb::KeepingSpoil::create(
                builder,
                &fb::KeepingSpoilArgs {
                    keeping: Some(keeping),
                    food: row.food,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.heldStores`.
fn create_held_stores<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[HeldStoreState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::HeldStore<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let rung = builder.shared_string(&row.rung);
            let keeping = builder.shared_string(&row.keeping);
            fb::HeldStore::create(
                builder,
                &fb::HeldStoreArgs {
                    rung: Some(rung),
                    keeping: Some(keeping),
                    shelfLifeTurns: row.shelf_life_turns,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.chiefProposals`.
fn create_chief_proposals<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[ChiefProposalState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::ChiefProposal<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let raises: Vec<_> = row
                .keep_raises
                .iter()
                .map(|raise| {
                    let material = builder.shared_string(&raise.material);
                    fb::KeepRaise::create(
                        builder,
                        &fb::KeepRaiseArgs {
                            material: Some(material),
                            from: raise.from,
                            to: raise.to,
                        },
                    )
                })
                .collect();
            let keep_raises = builder.create_vector(&raises);
            let build_key = builder.shared_string(&row.build_key);
            let rung = builder.shared_string(&row.rung);
            let branch = builder.shared_string(&row.branch);
            let verb = builder.shared_string(&row.verb);
            let phrase = builder.shared_string(&row.phrase);
            let reason = builder.shared_string(&row.reason);
            let text = builder.shared_string(&row.text);
            let trigger = builder.shared_string(&row.trigger);
            fb::ChiefProposal::create(
                builder,
                &fb::ChiefProposalArgs {
                    buildKey: Some(build_key),
                    rung: Some(rung),
                    branch: Some(branch),
                    verb: Some(verb),
                    phrase: Some(phrase),
                    hasTile: row.has_tile,
                    tileX: row.tile_x,
                    tileY: row.tile_y,
                    reason: Some(reason),
                    foodSaved: row.food_saved,
                    idle: row.idle,
                    idleTurns: row.idle_turns,
                    escalation: row.escalation,
                    keepRaises: Some(keep_raises),
                    text: Some(text),
                    trigger: Some(trigger),
                    feedable: row.feedable,
                    mouths: row.mouths,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.storageSaves`.
fn create_storage_saves<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[StorageSaveState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::StorageSave<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let rung = builder.shared_string(&row.rung);
            let keeping = builder.shared_string(&row.keeping);
            let material_id = builder.shared_string(&row.material_id);
            fb::StorageSave::create(
                builder,
                &fb::StorageSaveArgs {
                    rung: Some(rung),
                    keeping: Some(keeping),
                    foodSaved: row.food_saved,
                    lessonKnown: row.lesson_known,
                    declared: row.declared,
                    materialId: Some(material_id),
                    materialNeeded: row.material_needed,
                    materialOnHand: row.material_on_hand,
                    tileKept: row.tile_kept,
                    goodsSaved: row.goods_saved,
                    buildWork: row.build_work,
                    upkeepWork: row.upkeep_work,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.openStores`.
fn create_open_stores<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[OpenStoreRefState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::OpenStoreRef<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let branch = builder.shared_string(&row.branch);
            fb::OpenStoreRef::create(
                builder,
                &fb::OpenStoreRefArgs {
                    x: row.x,
                    y: row.y,
                    branch: Some(branch),
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

/// `PopulationCohortState.huntMeals`.
fn create_hunt_meals<'a>(
    builder: &mut FbBuilder<'a>,
    meals: &[KeepingMealState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::KeepingMeal<'a>>>> {
    let rows: Vec<_> = meals
        .iter()
        .map(|meal| {
            let keeping = builder.shared_string(&meal.keeping);
            fb::KeepingMeal::create(
                builder,
                &fb::KeepingMealArgs {
                    keeping: Some(keeping),
                    food: meal.food,
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// `PopulationCohortState.poolingLinks`.
fn create_pooling_links<'a>(
    builder: &mut FbBuilder<'a>,
    links: &[PoolingLinkState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::PoolingLinkState<'a>>>> {
    let rows: Vec<_> = links
        .iter()
        .map(|link| {
            let rung_id = builder.shared_string(&link.rung_id);
            fb::PoolingLinkState::create(
                builder,
                &fb::PoolingLinkStateArgs {
                    bandId: link.band_id,
                    distanceTiles: link.distance_tiles,
                    rungId: Some(rung_id),
                },
            )
        })
        .collect();
    builder.create_vector(&rows)
}

/// The inverse of [`create_material_amounts`].
fn decode_material_amounts(
    amounts: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::MaterialAmount<'_>>>>,
) -> Vec<MaterialAmountState> {
    map_rows(amounts, |row| MaterialAmountState {
        material_id: text(row.materialId()),
        amount: row.amount(),
    })
}

/// The inverse of [`create_shortfalls`].
fn decode_shortfalls(
    shortfalls: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::MaterialShortfall<'_>>>>,
) -> Vec<MaterialShortfallState> {
    map_rows(shortfalls, |shortfall| MaterialShortfallState {
        material_id: text(shortfall.materialId()),
        required: shortfall.required(),
        held: shortfall.held(),
        short: shortfall.short(),
    })
}

fn decode_generation(generation: fb::GenerationState<'_>) -> GenerationState {
    GenerationState {
        id: generation.id(),
        name: text(generation.name()),
        bias_knowledge: generation.biasKnowledge(),
        bias_trust: generation.biasTrust(),
        bias_equity: generation.biasEquity(),
        bias_agency: generation.biasAgency(),
    }
}

#[cfg(test)]
mod enum_round_trip_tests {
    use super::*;

    /// Every rank the encoder can write, the decoder reads back as the same rank — including
    /// `Normal`, the wire's `0`, which the client's own decoder cannot distinguish from a dropped
    /// field and which therefore has no coverage anywhere but here and `crafting_wire`.
    #[test]
    fn every_source_priority_round_trips() {
        for priority in [
            SourcePriorityState::Normal,
            SourcePriorityState::High,
            SourcePriorityState::Low,
        ] {
            let wire = match priority {
                SourcePriorityState::Normal => fb::SourcePriority::Normal,
                SourcePriorityState::High => fb::SourcePriority::High,
                SourcePriorityState::Low => fb::SourcePriority::Low,
            };
            assert_eq!(to_state_source_priority(wire).expect("known"), priority);
        }
    }
}
