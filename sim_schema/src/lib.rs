//! Wire-facing schema for the simulation: the flat world payloads and their codecs.
//!
//! The crate is partitioned along the **domain sections of `snapshot.fbs`**:
//!
//! - [`state`] — the world-state structs and enums, one module per section (Vision has none: its
//!   three rasters are `ScalarRasterState` fields on [`WorldSnapshot`] itself).
//! - [`world`] — the flat [`WorldSnapshot`] / [`WorldDelta`] payloads, their header, and the
//!   JSON codecs plus the on-disk [`MapExport`].
//! - [`codec`] — the FlatBuffers encoders **and decoders**, one module per section, each field's
//!   two directions side by side.
//! - [`apply_delta`] — `WorldSnapshot::apply_delta`, the merge that turns a decoded `WorldDelta`
//!   back into the snapshot the server captured; one rule per producer diff shape.
//! - [`fixture`] — the saturated fixture snapshot the codec round trip and the client decode guard
//!   both consume; not re-exported at the root, because nothing but a test should reach for it.
//!
//! Every state/world/codec item is re-exported at the crate root, so consumers keep using
//! `sim_schema::Foo`. When you add a snapshot field, append it to its section's `state` module
//! **and** that section's `codec` module (serializer and decoder both), and seed it in `fixture`
//! if it is repeated — see `sim_schema/README.md`.

pub mod apply_delta;
pub mod codec;
pub mod fixture;
pub mod state;
pub mod world;

pub use apply_delta::*;
pub use codec::*;
pub use state::*;
pub use world::*;

#[cfg(test)]
mod tests {
    use super::*;
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    /// One rung's quote, keyed the way the wire keys it (`branch:id`), every number defaulted.
    fn quote(rung_key: &str) -> RungQuoteState {
        RungQuoteState {
            rung_key: rung_key.to_string(),
            ..RungQuoteState::default()
        }
    }

    /// **The bench's auto-craft state rides the wire** (`BenchState.auto` / `autoSkipped`,
    /// `BenchOrder.auto`). Encode, decode, compare the decoded rows - an appended field that never
    /// reached the codec passes an in-process assertion and fails this one.
    #[test]
    fn the_benchs_auto_state_and_an_orders_auto_tag_ride_the_wire() {
        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                entity: 7,
                bench: BenchState {
                    auto: true,
                    auto_skipped: vec!["clubs".to_string(), "hoes".to_string()],
                    auto_wait_reason: "No idle hands to start Spears".to_string(),
                    orders: vec![
                        BenchOrderState {
                            recipe_id: "baskets".to_string(),
                            count: 2,
                            auto: true,
                            ..Default::default()
                        },
                        BenchOrderState {
                            recipe_id: "sled".to_string(),
                            count: 1,
                            auto: false,
                            ..Default::default()
                        },
                        BenchOrderState {
                            recipe_id: "spear".to_string(),
                            count: 3,
                            auto: true,
                            by_chief: true,
                            ..Default::default()
                        },
                    ],
                    ..Default::default()
                },
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };
        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let decoded = decode_snapshot_flatbuffer(&bytes).expect("the snapshot decodes");
        let bench = &decoded.populations[0].bench;
        assert!(bench.auto, "the toggle");
        assert_eq!(bench.auto_skipped, vec!["clubs", "hoes"], "the skipped ids");
        assert_eq!(
            bench.auto_wait_reason, "No idle hands to start Spears",
            "why auto is waiting"
        );
        assert_eq!(
            bench
                .orders
                .iter()
                .map(|order| order.auto)
                .collect::<Vec<_>>(),
            vec![true, false, true],
            "each order's own tag, not one value for the queue"
        );
        assert_eq!(
            bench
                .orders
                .iter()
                .map(|order| order.by_chief)
                .collect::<Vec<_>>(),
            vec![false, false, true],
            "the chief's order is told from the Auto fill's"
        );
    }

    /// **A row's hands given up to High bench orders ride the wire** (`LaborAssignment.handsToBench`).
    #[test]
    fn a_rows_hands_to_bench_ride_the_wire() {
        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                entity: 7,
                labor_assignments: vec![LaborAssignmentState {
                    hands_to_bench: "1 to the Spears order".to_string(),
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..Default::default()
        };
        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let decoded = decode_snapshot_flatbuffer(&bytes).expect("the snapshot decodes");
        assert_eq!(
            decoded.populations[0].labor_assignments[0].hands_to_bench,
            "1 to the Spears order"
        );
    }

    /// **Whole-kit orders ride the wire** (#780): `BenchOrder.kitOrder`, `BenchState.kitOrders`,
    /// `PopulationCohortState.kitNeeds` (four levels deep) and `materialsFree`. Decoded rows are
    /// compared, so a field that never reached the codec fails here.
    #[test]
    fn whole_kit_orders_and_kit_needs_ride_the_wire() {
        let kit_need = KitNeedState {
            kit_id: "big_game".to_string(),
            display_name: "Stalking kit".to_string(),
            jobs: vec!["hunt".to_string()],
            people: 6,
            items: vec![KitNeedItemState {
                item_id: "sled".to_string(),
                workers_per_unit: 6,
                have: 1,
                queued: 2,
                claimed: 3.0,
                short: 3,
                finished: 1,
                recipes: vec![KitNeedRecipeState {
                    recipe_id: "sled_framed".to_string(),
                    output_per_pass: 1.0,
                    inputs: vec![MaterialAmountState {
                        material_id: "hide".to_string(),
                        amount: 2.4,
                    }],
                }],
            }],
        };
        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                entity: 7,
                bench: BenchState {
                    orders: vec![BenchOrderState {
                        recipe_id: "sled".to_string(),
                        count: 1,
                        kit_order: 3,
                        ..Default::default()
                    }],
                    kit_orders: vec![BenchKitOrderState {
                        id: 3,
                        kit_id: "big_game".to_string(),
                        kits: 6,
                        done: 2,
                        kits_made: 1,
                    }],
                    ..Default::default()
                },
                kit_needs: vec![kit_need.clone()],
                materials_free: vec![MaterialAmountState {
                    material_id: "wood".to_string(),
                    amount: 4.5,
                }],
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };
        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let decoded = decode_snapshot_flatbuffer(&bytes).expect("the snapshot decodes");
        let cohort = &decoded.populations[0];
        assert_eq!(cohort.bench.orders[0].kit_order, 3);
        assert_eq!(
            cohort.bench.kit_orders,
            snapshot.populations[0].bench.kit_orders
        );
        assert_eq!(cohort.kit_needs, vec![kit_need]);
        assert_eq!(
            cohort.materials_free,
            snapshot.populations[0].materials_free
        );
    }

    /// A `WorldSnapshot` carrying exactly one herd — the rest of the world is irrelevant to the herd
    /// telemetry's wire encoding.
    fn snapshot_with_herd(herd: HerdTelemetryState) -> WorldSnapshot {
        WorldSnapshot {
            herds: vec![herd],
            ..WorldSnapshot::default()
        }
    }

    /// **The kit roster, its carry list, and every per-row kit id survive the wire.**
    ///
    /// Encode → decode through the generated reader, because a field appended behind an existing one
    /// is exactly the shape that silently fails to serialize — and every id here is what a consumer
    /// resolves a readout against, so an absent one reads as "quoted for nothing" rather than as a
    /// missing field.
    #[test]
    fn the_kit_roster_and_every_kit_id_ride_the_wire() {
        const BARE_HUNT_CARRY: f32 = 12.0;
        const BARE_FORAGE_CARRY: f32 = 1.6;
        const BARE_ATTACK: f32 = 1.0;
        const BARE_VANTAGE_RANGE: f32 = 1.0;
        // **The bare RANGING PARTY's reach, and deliberately not the vantage's.** A posted vantage
        // and a whole marching party are different observers, so a codec entry wired to the wrong
        // one of the two shows up here as a swapped number rather than as a coincidence.
        const BARE_EXPEDITION_SIGHT: f32 = 6.0;
        // The BAND-resolved twins of the above (`PopulationCohortState`), deliberately unlike the
        // roster's fresh-kit numbers: a band's row is its own wear resolved against its own job
        // defaults, and the two must never be read as one value.
        const BAND_VANTAGE_RANGE: f32 = 2.0;
        const BAND_WARRIOR_ATTACK: f32 = 6.0;

        let snapshot = WorldSnapshot {
            kits: vec![
                KitOptionState {
                    id: "none".to_string(),
                    display_name: "No kit".to_string(),
                    jobs: vec![
                        "hunt".to_string(),
                        "forage".to_string(),
                        "scout".to_string(),
                        "warrior".to_string(),
                    ],
                    attack: BARE_ATTACK,
                    hunt_carry_per_worker_biomass: BARE_HUNT_CARRY,
                    forage_carry_per_worker_biomass: BARE_FORAGE_CARRY,
                    scout_vantage_range: BARE_VANTAGE_RANGE,
                    expedition_sight_range: BARE_EXPEDITION_SIGHT,
                    // `none` carries nothing, so every multiplier reads its neutral and its attack —
                    // the bare hand's — is bounded by nothing.
                    attack_min_body_mass: 0.0,
                    attack_max_body_mass: 0.0,
                    dispersion: 1.0,
                    exposure: 1.0,
                    build_rate: RETIRED_BUILD_RATE,
                    // Carrying nothing ADDS nothing to a build — the additive stat's neutral is
                    // `0`, not the retired multiplier's `1`.
                    build_work_per_worker: 0.0,
                    // ...and names no web, because there is no tool here to serve one.
                    build_work_branch: String::new(),
                    // ...nor a rung, for the same reason.
                    build_work_rung: String::new(),
                    // Carrying nothing is a real answer, and an EMPTY vector is how it is said.
                    item_ids: Vec::new(),
                },
                // A second entry that actually carries gear, because the empty case above cannot
                // distinguish "this kit holds nothing" from "the field never reached the wire" —
                // and telling those apart is the entire reason `item_ids` exists.
                KitOptionState {
                    id: "big_game".to_string(),
                    display_name: "Big-game kit".to_string(),
                    jobs: vec!["hunt".to_string()],
                    item_ids: vec!["spears".to_string(), "sled".to_string()],
                    ..Default::default()
                },
            ],
            default_hunt_kit_id: "big_game".to_string(),
            default_forage_kit_id: "gathering".to_string(),
            default_scout_kit_id: "wayfinding".to_string(),
            default_expedition_kit_id: "ranging".to_string(),
            default_extract_kit_id: "stonework".to_string(),
            herds: vec![HerdTelemetryState {
                id: "herd_wild".to_string(),
                // The quarry's OWN default kit, deliberately not the snapshot's
                // `default_hunt_kit_id` above: a slot wired to the wrong string then shows up as a
                // swap rather than as a coincidence.
                default_kit_id: "trapping".to_string(),
                ..Default::default()
            }],
            populations: vec![PopulationCohortState {
                kit_id: "none".to_string(),
                // The band-resolved tiers the expanded roster added. Given values DISTINCT from
                // each other and from the roster row above, so a codec entry wired to the wrong
                // field shows up as a swapped number rather than as a coincidence.
                scout_vantage_range: BAND_VANTAGE_RANGE,
                warrior_attack: BAND_WARRIOR_ATTACK,
                labor_assignments: vec![LaborAssignmentState {
                    kind: "hunt".to_string(),
                    kit_id: "big_game".to_string(),
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let payload = envelope.payload_as_snapshot().expect("snapshot payload");

        let subsistence = payload.subsistence().expect("subsistence section present");
        assert_eq!(subsistence.defaultHuntKitId(), Some("big_game"));
        assert_eq!(subsistence.defaultForageKitId(), Some("gathering"));
        // The two band-wide roles' defaults ride the same way — they had no kit axis, and therefore
        // no default to name, until the roster gained wayfinding gear and clubs.
        assert_eq!(subsistence.defaultScoutKitId(), Some("wayfinding"));
        assert_eq!(subsistence.defaultExpeditionKitId(), Some("ranging"));
        assert_eq!(subsistence.defaultExtractKitId(), Some("stonework"));
        let option = subsistence.kits().expect("the roster is published").get(0);
        assert_eq!(option.id(), Some("none"));
        assert_eq!(option.displayName(), Some("No kit"));
        assert_eq!(option.attack(), BARE_ATTACK);
        assert_eq!(option.huntCarryPerWorkerBiomass(), BARE_HUNT_CARRY);
        assert_eq!(option.forageCarryPerWorkerBiomass(), BARE_FORAGE_CARRY);
        assert_eq!(option.scoutVantageRange(), BARE_VANTAGE_RANGE);
        assert_eq!(option.expeditionSightRange(), BARE_EXPEDITION_SIGHT);
        let jobs = option
            .jobs()
            .expect("a kit states the jobs it may be sent on");
        assert_eq!(jobs.len(), 4);
        assert_eq!(jobs.get(0), "hunt");
        assert_eq!(jobs.get(2), "scout");
        assert_eq!(jobs.get(3), "warrior");
        assert_eq!(
            option
                .itemIds()
                .expect("a kit states what it carries")
                .len(),
            0,
            "`none` carries nothing, and says so with an empty list"
        );

        // **WHICH ITEMS A KIT CARRIES, in config order.** Without this the client has to infer the
        // gear from the tiers — which it did, by hardcoding `attack → spears`, and so quoted a
        // Trapping party the SPEARS' durability.
        let kitted = subsistence.kits().expect("the roster is published").get(1);
        let items = kitted.itemIds().expect("a kit states what it carries");
        assert_eq!(items.len(), 2);
        assert_eq!(
            items.get(0),
            "spears",
            "the weapon comes first, as config has it"
        );
        assert_eq!(items.get(1), "sled");

        // The herd row still ships. The two `*_kit_id` disclaimers that used to be asserted here are
        // retired with the estimate tables they described: they told a client *"these rows were
        // priced at the hunt default, refuse to show them for any other kit"*, which is what you
        // publish when you cannot answer the question. The client asks now, and names the kit.
        let herd = subsistence.herds().expect("herds present").get(0);
        assert_eq!(herd.id(), Some("herd_wild"));
        assert_eq!(herd.defaultKitId(), Some("trapping"));

        let cohort = payload
            .population()
            .expect("population section present")
            .populations()
            .expect("populations present")
            .get(0);
        assert_eq!(cohort.kitId(), Some("none"));
        // Read off the DECODED cohort, not the in-process struct: a field that never reached the
        // codec still passes an in-process assertion, which is the failure this whole test exists
        // to catch for an appended slot.
        assert_eq!(cohort.scoutVantageRange(), BAND_VANTAGE_RANGE);
        assert_eq!(cohort.warriorAttack(), BAND_WARRIOR_ATTACK);
        let row = cohort
            .laborAssignments()
            .expect("labor rows present")
            .get(0);
        assert_eq!(row.kitId(), Some("big_game"));
    }

    /// **THE THREE RETREAT/HAZARD MULTIPLIERS READ `1` THROUGH ALL THREE DOORS.**
    ///
    /// `stay_fraction`, `dispersion` and `exposure` are multipliers whose neutral is `1`, and each is
    /// reachable by three separate defaulting mechanisms that have no compiler relationship to each
    /// other: the FlatBuffers schema's `= 1`, `serde`'s missing-field default, and the Rust `Default`
    /// impl. **Two of the three were `0` until this test was written**, which is the wrong answer in
    /// the *reassuring* direction — `dispersion 0` says the party scares nothing and `exposure 0` says
    /// nobody can be hurt, so a field arriving by any of these doors would have handed every kit the
    /// passive device's whole advantage. (`stay_fraction 0` fails loudly instead: the take is zero.)
    ///
    /// **Each door is sabotage-verified to fail ALONE** — flipping the `Default` impl, the
    /// `#[serde(default = …)]` attribute, or the schema's `= 1` fails exactly its own leg. The wire
    /// leg took two attempts to make real, and the failed one is worth knowing because it is the
    /// obvious way to write it: see the comment at door 3.
    #[test]
    fn the_retreat_and_hazard_multipliers_are_neutral_at_one_on_every_defaulting_path() {
        const NEUTRAL: f32 = 1.0;

        // Door 1 — the Rust `Default` impls, which `..Default::default()` fixtures ride.
        assert_eq!(HerdTelemetryState::default().stay_fraction, NEUTRAL);
        assert_eq!(KitOptionState::default().dispersion, NEUTRAL);
        assert_eq!(KitOptionState::default().exposure, NEUTRAL);
        // …and the sentinel pair beside them is NOT neutral-at-one: `0` means unbounded there, and a
        // well-meaning sweep that "fixed" these to 1.0 would silently bound every weapon at 1 kg.
        assert_eq!(KitOptionState::default().attack_min_body_mass, 0.0);
        assert_eq!(KitOptionState::default().attack_max_body_mass, 0.0);

        // Door 2 — `serde`, with the field absent. Built by serializing a state that states a
        // deliberately NON-neutral value and then DELETING the key, so the number read back cannot
        // have come from the object under test: it is `serde`'s own missing-field default or nothing.
        // (Most of these structs' other fields are required, so a hand-written JSON literal would be
        // a maintenance burden that goes stale on every appended field.)
        fn without_key<T: serde::Serialize, U: serde::de::DeserializeOwned>(
            value: T,
            key: &str,
        ) -> U {
            let mut json = serde_json::to_value(value).expect("the state serializes");
            let object = json.as_object_mut().expect("a state is a JSON object");
            assert!(
                object.remove(key).is_some(),
                "`{key}` was not on the serialized state — this test is checking a field that moved"
            );
            serde_json::from_value(json).expect("the state deserializes with the key absent")
        }

        let herd: HerdTelemetryState = without_key(
            HerdTelemetryState {
                stay_fraction: 0.3,
                ..Default::default()
            },
            "stay_fraction",
        );
        assert_eq!(herd.stay_fraction, NEUTRAL);
        let kit: KitOptionState = without_key(
            KitOptionState {
                dispersion: 0.3,
                ..Default::default()
            },
            "dispersion",
        );
        assert_eq!(kit.dispersion, NEUTRAL);
        let kit: KitOptionState = without_key(
            KitOptionState {
                exposure: 0.3,
                ..Default::default()
            },
            "exposure",
        );
        assert_eq!(kit.exposure, NEUTRAL);

        // Door 3 — the FlatBuffers schema's own `= 1`, read off a table where the field is GENUINELY
        // ABSENT. That last word is the whole design of this leg, and the obvious version of it does
        // not work: encoding a populated state and reading it back is vacuous here, because the
        // generated builder omits a field only while it EQUALS the schema default — flip the schema
        // to `= 0` and the encoder starts writing the `1.0` it was handed, so the read still answers
        // `1.0` and the check passes through the very change it was meant to catch (measured).
        //
        // So the tables below are built from `..Default::default()` ARGS, which take the schema's
        // numbers and therefore write no multiplier at all. What comes back is the vtable's answer
        // for a missing field, which is the schema default and nothing else.
        let mut fbb = flatbuffers::FlatBufferBuilder::new();
        let kit = fb::KitOption::create(&mut fbb, &fb::KitOptionArgs::default());
        fbb.finish_minimal(kit);
        let kit = flatbuffers::root::<fb::KitOption>(fbb.finished_data())
            .expect("a defaulted KitOption table reads back");
        assert_eq!(kit.dispersion(), NEUTRAL);
        assert_eq!(kit.exposure(), NEUTRAL);
        // …and the sentinel pair stays at its own schema default, for the reason given above.
        assert_eq!(kit.attackMinBodyMass(), 0.0);
        assert_eq!(kit.attackMaxBodyMass(), 0.0);

        let mut fbb = flatbuffers::FlatBufferBuilder::new();
        let herd = fb::HerdTelemetryState::create(&mut fbb, &fb::HerdTelemetryStateArgs::default());
        fbb.finish_minimal(herd);
        let herd = flatbuffers::root::<fb::HerdTelemetryState>(fbb.finished_data())
            .expect("a defaulted HerdTelemetryState table reads back");
        assert_eq!(herd.stayFraction(), NEUTRAL);
    }

    /// **The pen-as-a-managed-population fields survive the wire.** `penFedFraction` (`< 1` =
    /// starving) rides beside the **gross** pen-rung food yield in the herd's rung quotes. Encode → decode
    /// with the generated reader, so a field that silently failed to serialize cannot pass.
    ///
    /// **`penUpkeep` is retired** (off the wire): it was the FOOD the pen demanded per
    /// turn, drawn as a negative row against the pen's food yield. A pen eats grass and hay, so there is no
    /// food-unit running cost to draw and the fed fraction carries the whole of the feeding story.
    #[test]
    fn herd_fed_fraction_round_trips_on_the_wire() {
        const FED: f32 = 0.25;
        const CORRAL_YIELD: f32 = 3.6;
        const PASTORAL_YIELD: f32 = 1.8;

        let snapshot = snapshot_with_herd(HerdTelemetryState {
            id: "herd_pen".to_string(),
            species: "Red Deer".to_string(),
            rung_quotes: vec![
                RungQuoteState {
                    reached: true,
                    food_yield: CORRAL_YIELD,
                    ..quote("animal:pen")
                },
                RungQuoteState {
                    food_yield: PASTORAL_YIELD,
                    ..quote("animal:pastoral")
                },
            ],
            pen_fed_fraction: FED,
            ..Default::default()
        });

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let herd = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present")
            .herds()
            .expect("herds present")
            .get(0);
        let quotes = herd.rungQuotes().expect("the rung quotes");
        assert_eq!(quotes.get(0).rungKey(), Some("animal:pen"));
        assert!(quotes.get(0).reached());
        assert!((quotes.get(0).foodYield() - CORRAL_YIELD).abs() < 1e-6);
        assert!(!quotes.get(1).reached());
        assert!((quotes.get(1).foodYield() - PASTORAL_YIELD).abs() < 1e-6);
        assert!((herd.penFedFraction() - FED).abs() < 1e-6);
    }

    /// A herd that is **not** penned is never starving — it decodes to the neutral `= 1` schema
    /// default.
    #[test]
    fn an_unpenned_herd_defaults_to_fully_fed() {
        let snapshot = snapshot_with_herd(HerdTelemetryState {
            id: "herd_wild".to_string(),
            ..Default::default()
        });

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let herd = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present")
            .herds()
            .expect("herds present")
            .get(0);
        assert_eq!(herd.penFedFraction(), 1.0);
    }

    /// **The harvest FLOOR survives the wire, on the assignment.**
    ///
    /// A labor assignment carries a `floor` — the whole of what the player decides about pressure
    /// (`docs/plan_harvest_floor.md`). The four-value `policy` label that used to ride beside it has
    /// no field the encoder could write to at all.
    ///
    /// Encode → decode with the generated reader, so a field that silently failed to serialize cannot
    /// pass — the hazard when the authority is appended *behind* the label that used to be it.
    #[test]
    fn the_harvest_floor_rides_the_wire_on_the_assignment() {
        /// A floor no retired stance named, so a value that appears cannot be a defaulted label.
        const UNLABELLED_FLOOR: f32 = 0.42;

        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                labor_assignments: vec![LaborAssignmentState {
                    kind: "forage".to_string(),
                    floor: UNLABELLED_FLOOR,
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let cohort = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .population()
            .expect("population section present")
            .populations()
            .expect("cohorts present")
            .get(0);

        let assignment = cohort
            .laborAssignments()
            .expect("labor assignments present")
            .get(0);
        assert!(
            (assignment.floor() - UNLABELLED_FLOOR).abs() < 1e-6,
            "the assignment's floor is the authority and must cross verbatim: {}",
            assignment.floor()
        );
    }

    /// **The per-biomass yield VECTOR crosses the wire, on both food webs.**
    ///
    /// It is what makes the floor draggable (`docs/plan_harvest_floor.md` §5): with `biomass`, the
    /// carrying capacity and a rate, the client evaluates `max(0, B − f·K) × rate` at any floor,
    /// which the retired four ceiling rows could not express. **An inedible species is the case the
    /// pair still has to answer for** — a wolf reads `0` food, and what it is really worth is
    /// material batches this table does not carry, so the honest reading is a published zero rather
    /// than a missing field.
    #[test]
    fn the_per_biomass_yield_vector_rides_the_wire_on_both_webs() {
        const PATCH_FOOD_RATE: f32 = 0.058;
        const PATCH_FODDER_RATE: f32 = 0.004;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                id: "herd_wolf".to_string(),
                provisions_per_biomass: 0.0,
                ..Default::default()
            }],
            forage_patches: vec![ForagePatchState {
                provisions_per_biomass: PATCH_FOOD_RATE,
                fodder_per_biomass: PATCH_FODDER_RATE,
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present");

        let herd = subsistence.herds().expect("herds present").get(0);
        assert_eq!(
            herd.provisionsPerBiomass(),
            0.0,
            "a wolf is not food, and the wire says so rather than omitting the row"
        );

        let patch = subsistence.foragePatches().expect("patches present").get(0);
        assert!((patch.provisionsPerBiomass() - PATCH_FOOD_RATE).abs() < 1e-6);
        assert!((patch.fodderPerBiomass() - PATCH_FODDER_RATE).abs() < 1e-6);
    }

    /// **THE LADDER'S KNOWLEDGES CROSS AS A LIST, ROSTER AND PROGRESS APART** — and the pair is what
    /// replaced a field per knowledge, which is why the route branch's two lessons had nowhere to
    /// appear at all.
    ///
    /// Two claims, and they are different failures. The ROSTER carries what there is to learn and
    /// **no faction**, so a faction with no ledger row still has a screen to look at; the PROGRESS
    /// carries a faction's `0..1` per knowledge, joined back on `knowledgeId`. `storage` is the
    /// subject of both halves because it is the shipped `isStep: false` — a capability no rung waits on. Encode → decode through the generated reader, because a
    /// struct field that never reached the codec would still pass an in-process assertion.
    #[test]
    fn the_ladder_knowledges_cross_the_wire_as_a_roster_and_a_progress_list() {
        /// Partway to Storage — a learning meter, so a bool would lose the reading.
        const STORAGE_PROGRESS: f32 = 0.75;
        /// A known rung-gate beside it, so one row cannot be read off a neighbour's value.
        const PENNING_PROGRESS: f32 = 1.0;
        /// An order in the Herds column for the capability row.
        const PEN_RUNG_ORDER: u32 = 3;
        /// The subject areas' display order — a three-entry STAND-IN for the shipped six
        /// (`food`, `making`, `works`, `reach`, `lore`, `war`): the heading `animal` sits under
        /// comes first, and `making` and `works` ride behind it carrying no branch IN THIS FIXTURE,
        /// which is what exercises an area with nothing under it.
        const LADDER_AREAS: [&str; 3] = ["food", "making", "works"];

        let snapshot = WorldSnapshot {
            ladder_knowledge: vec![
                LadderKnowledgeState {
                    knowledge_id: "penning".to_string(),
                    display_name: "Penning".to_string(),
                    branch: "animal".to_string(),
                    order: 2,
                    is_step: true,
                    area: "food".to_string(),
                },
                LadderKnowledgeState {
                    knowledge_id: "storage".to_string(),
                    display_name: "Storage".to_string(),
                    branch: "animal".to_string(),
                    order: PEN_RUNG_ORDER,
                    is_step: false,
                    area: "food".to_string(),
                },
            ],
            ladder_areas: LADDER_AREAS.iter().map(|a| a.to_string()).collect(),
            intensification_knowledge: vec![IntensificationKnowledgeState {
                faction: 1,
                knowledges: vec![
                    LadderKnowledgeProgress {
                        knowledge_id: "penning".to_string(),
                        progress: PENNING_PROGRESS,
                        ..Default::default()
                    },
                    LadderKnowledgeProgress {
                        knowledge_id: "storage".to_string(),
                        progress: STORAGE_PROGRESS,
                        ..Default::default()
                    },
                ],
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present");

        let roster = subsistence.ladderKnowledge().expect("roster present");
        let fodder_row = roster.get(1);
        assert_eq!(fodder_row.knowledgeId(), Some("storage"));
        assert_eq!(fodder_row.displayName(), Some("Storage"));
        assert_eq!(fodder_row.branch(), Some("animal"));
        assert_eq!(fodder_row.order(), PEN_RUNG_ORDER);
        assert!(
            !fodder_row.isStep(),
            "no rung waits on Storage, so it is a capability rather than a step"
        );
        assert!(
            roster.get(0).isStep(),
            "a rung's `unlock_knowledge` names Penning, so it IS a step"
        );
        // **THE SUBJECT AREA, DECODED.** The heading a domain is filed under comes off the config,
        // never a client table — so it has to survive the wire, on the row and in the order beside
        // it. Both read back from the generated reader for the same reason the fields above do.
        assert_eq!(fodder_row.area(), Some("food"));
        assert_eq!(roster.get(0).area(), Some("food"));
        let areas = subsistence.ladderAreas().expect("area order present");
        assert_eq!(
            areas.iter().collect::<Vec<_>>(),
            LADDER_AREAS.to_vec(),
            "the display order crosses in the config's own order, headings no branch sits under and all"
        );

        let knowledge = subsistence
            .intensificationKnowledge()
            .expect("intensification knowledge present")
            .get(0);
        assert_eq!(knowledge.faction(), 1);
        let progress = knowledge.knowledges().expect("progress list present");
        assert_eq!(progress.get(0).knowledgeId(), Some("penning"));
        assert!((progress.get(0).progress() - PENNING_PROGRESS).abs() < 1e-6);
        assert_eq!(progress.get(1).knowledgeId(), Some("storage"));
        assert!(
            (progress.get(1).progress() - STORAGE_PROGRESS).abs() < 1e-6,
            "the fodder capability must cross verbatim: {}",
            progress.get(1).progress()
        );
    }

    /// **The per-worker BIOMASS throughput crosses the wire, on both food webs — and it survives on
    /// exactly the sources where the client's old derivation dies.**
    ///
    /// The vector above turns a floor into a *ceiling*; this turns that ceiling into a number of
    /// *people* (`ceil(room / (perWorkerBiomass × dip))`). The client used to recover it as
    /// `perWorkerYield ÷ provisionsPerBiomass` — exact, and `0 / 0` on the two sources that pay no
    /// food at all: a **wolf** herd and a sown **fibre/hay Field**. So the fixture makes both of
    /// those the subject: every food term is zero, and the throughput is still there and positive.
    #[test]
    fn the_per_worker_biomass_throughput_rides_the_wire_where_the_food_rate_cannot() {
        /// One hunter's biomass carry — the sled carrier row's lift (`expedition_config.json`).
        const HUNTER_CARRY: f32 = 40.0;
        /// One gatherer's biomass carry at full season — `per_worker_biomass_capacity × 1.0`.
        const GATHERER_CARRY: f32 = 8.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                id: "herd_wolf".to_string(),
                // A wolf: no food rate and no food throughput. `perWorkerYield / provisionsPerBiomass`
                // is `0 / 0` here, which is the whole reason this field exists.
                per_worker_yield: 0.0,
                provisions_per_biomass: 0.0,
                per_worker_biomass: HUNTER_CARRY,
                ..Default::default()
            }],
            forage_patches: vec![ForagePatchState {
                // A sown flax Field: pays fibre and nothing else, so every food term is zero while
                // the crew's throughput is real.
                per_worker_yield: 0.0,
                provisions_per_biomass: 0.0,
                per_worker_biomass: GATHERER_CARRY,
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present");

        let herd = subsistence.herds().expect("herds present").get(0);
        assert_eq!(
            herd.perWorkerYield(),
            0.0,
            "the fixture's premise: the food throughput a client would divide by is zero"
        );
        assert!(
            (herd.perWorkerBiomass() - HUNTER_CARRY).abs() < 1e-6,
            "a wolf's hunters still have a biomass throughput: {}",
            herd.perWorkerBiomass()
        );

        let patch = subsistence.foragePatches().expect("patches present").get(0);
        assert_eq!(
            patch.provisionsPerBiomass(),
            0.0,
            "the fixture's premise: a fibre Field pays no food"
        );
        assert!(
            (patch.perWorkerBiomass() - GATHERER_CARRY).abs() < 1e-6,
            "…and its gatherers still have a biomass throughput: {}",
            patch.perWorkerBiomass()
        );
    }

    /// **The ENGAGEMENT throughput crosses the wire, and a source with no engagement stage is
    /// distinguishable from one that has not stated it.**
    ///
    /// It is the third arm of the client's `min()` (`docs/plan_hunt_through_combat.md` §2): without it
    /// a compose sheet bounds a hunt by carry and stock alone and quotes a take the sim will never pay
    /// — measured at ~30× on a light-bodied species. The two readings are pinned **together** because
    /// they are the same number on the wire: a hunted herd's real rate, and the `0` a **pen** publishes
    /// for *"a penned animal is not stalked, drop this term"*.
    #[test]
    fn the_engagement_throughput_rides_the_wire_and_a_pen_states_it_has_none() {
        /// The shipped Wild Fowl rate — one hunter reaches ten birds a turn.
        const STALKED_ENGAGE_RATE: f32 = 10.0;
        /// The wire's finite reading of the sim's `f32::INFINITY`: no engagement stage at all.
        const NO_ENGAGEMENT_STAGE: f32 = 0.0;

        let snapshot = WorldSnapshot {
            herds: vec![
                HerdTelemetryState {
                    id: "herd_wild".to_string(),
                    engage_rate: STALKED_ENGAGE_RATE,
                    ..Default::default()
                },
                HerdTelemetryState {
                    id: "herd_pen".to_string(),
                    engage_rate: NO_ENGAGEMENT_STAGE,
                    ..Default::default()
                },
            ],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let herds = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present")
            .herds()
            .expect("herds present");

        assert!(
            (herds.get(0).engageRate() - STALKED_ENGAGE_RATE).abs() < 1e-6,
            "a hunted herd publishes its real reach: {}",
            herds.get(0).engageRate()
        );
        assert_eq!(
            herds.get(1).engageRate(),
            NO_ENGAGEMENT_STAGE,
            "…and a pen publishes none, which a reader treats as unbounded"
        );
    }

    /// **THE FORECAST'S BAND CROSSES THE WIRE**
    /// (`docs/plan_hunt_through_combat.md` §6.4).
    ///
    /// A forecast has no event seed, so `actualYield` is the take's **expectation** and the band is
    /// what the invariant now claims contains it. Asserted on the **decoded** FlatBuffers rather than
    /// the in-process struct, for the reason `IntensificationKnowledgeState::storage` already
    /// records: a field that never reached the codec still passes an in-process assertion.
    ///
    /// The **degenerate** row is pinned beside the widened one, because it is the shipped case —
    /// `wariness 0` and `hit_chance 1.0` make the band a point — and a reader must render one number
    /// there rather than a range of zero width.
    #[test]
    fn the_forecast_band_rides_the_wire() {
        /// A stochastic hunt: the point estimate with a band either side of it.
        const LIKELY_FOOD: f32 = 9.0;
        const LOW_FOOD: f32 = 6.0;
        const HIGH_FOOD: f32 = 11.0;
        /// The shipped case: no stochastic stage, so the band is the point estimate.
        const CERTAIN_FOOD: f32 = 4.0;

        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                entity: 1,
                labor_assignments: vec![
                    LaborAssignmentState {
                        kind: "hunt".to_string(),
                        actual_yield: LIKELY_FOOD,
                        actual_yield_low: LOW_FOOD,
                        actual_yield_high: HIGH_FOOD,
                        ..Default::default()
                    },
                    LaborAssignmentState {
                        kind: "hunt".to_string(),
                        actual_yield: CERTAIN_FOOD,
                        actual_yield_low: CERTAIN_FOOD,
                        actual_yield_high: CERTAIN_FOOD,
                        ..Default::default()
                    },
                ],
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let rows = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .population()
            .expect("population section present")
            .populations()
            .expect("cohorts present")
            .get(0)
            .laborAssignments()
            .expect("the assignments ride the cohort");

        let stochastic = rows.get(0);
        assert_eq!(
            (
                stochastic.actualYieldLow(),
                stochastic.actualYield(),
                stochastic.actualYieldHigh()
            ),
            (LOW_FOOD, LIKELY_FOOD, HIGH_FOOD),
            "the FOOD band and its point estimate must survive the codec"
        );

        let certain = rows.get(1);
        assert_eq!(
            (certain.actualYieldLow(), certain.actualYieldHigh()),
            (CERTAIN_FOOD, CERTAIN_FOOD),
            "the shipped roster has no stochastic stage, so its band is a point and a client renders \
             one number"
        );
    }

    /// **`fodderYield` crosses the wire** (issue #449) — the second account beside `actualYield`,
    /// without which a sown hay Field publishes its whole product as `+0.00`.
    ///
    /// Asserted on the **decoded** FlatBuffers rather than the in-process struct, for the reason
    /// `IntensificationKnowledgeState::storage` already records: a field that never reached the
    /// codec still passes an in-process assertion. Pinned **beside** the food account it must not be
    /// confused with — a codec that read fodder off the food slot would pass a single-field check —
    /// and against a **hunt** row, whose `0.0` is structural (no animal pays fodder).
    #[test]
    fn the_feed_currency_rides_the_wire_beside_the_food_account() {
        /// A sown hay Field's whole product: no provisions, real fodder.
        const HAY_FODDER: f32 = 3.25;
        /// The hunt's food, non-zero so the food slot is distinguishable too.
        const HUNT_FOOD: f32 = 9.0;

        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                entity: 1,
                labor_assignments: vec![
                    LaborAssignmentState {
                        kind: "forage".to_string(),
                        fodder_yield: HAY_FODDER,
                        ..Default::default()
                    },
                    LaborAssignmentState {
                        kind: "hunt".to_string(),
                        actual_yield: HUNT_FOOD,
                        ..Default::default()
                    },
                ],
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let rows = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .population()
            .expect("population section present")
            .populations()
            .expect("cohorts present")
            .get(0)
            .laborAssignments()
            .expect("the assignments ride the cohort");

        let hay = rows.get(0);
        assert_eq!(
            (hay.actualYield(), hay.fodderYield()),
            (0.0, HAY_FODDER),
            "the two accounts must survive the codec in their own slots"
        );

        let hunt = rows.get(1);
        assert_eq!(
            (hunt.actualYield(), hunt.fodderYield()),
            (HUNT_FOOD, 0.0),
            "no animal pays fodder, so a hunt row's zero is structural rather than unset"
        );
    }

    /// **`durability` crosses the wire** (`docs/plan_hunt_through_combat.md` §4.2/§6.5) — the term
    /// that turns the combat gate from *"you cannot"* into *"you cannot, and here is how long it
    /// would take"*.
    ///
    /// Pinned **beside `defense`**, because the two blur and must not: defense is whether a hit counts
    /// at all, durability is how many counting hits it takes. A decoder that read one for the other
    /// would pass a single-field check.
    #[test]
    fn a_herd_publishes_the_gate_and_the_attrition_denominator_separately() {
        /// The shipped megafauna row: a hide that stops a bare hand, and a body that soaks 500.
        const MEGAFAUNA_DEFENSE: f32 = 12.0;
        const MEGAFAUNA_DURABILITY: f32 = 500.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                id: "herd_mammoth".to_string(),
                defense: MEGAFAUNA_DEFENSE,
                durability: MEGAFAUNA_DURABILITY,
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let herd = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present")
            .herds()
            .expect("herds present")
            .get(0);

        assert_eq!(
            herd.defense(),
            MEGAFAUNA_DEFENSE,
            "the gate crosses the wire"
        );
        assert_eq!(
            herd.durability(),
            MEGAFAUNA_DURABILITY,
            "…and so does the attrition denominator beside it"
        );
    }

    /// **The sampled regrowth curve crosses the wire on both webs, and the two webs are NOT the same
    /// function.** That asymmetry is the load-bearing part: a patch is pure logistic with a reseed
    /// floor and no Allee term, so **no sample is negative**; a herd has critical depensation below
    /// `collapse_fraction`, so its **low samples are negative** and a client must render them as
    /// decline rather than clamping them.
    ///
    /// It is also why the curve is *sampled* instead of published as `r` + thresholds: two different
    /// functions re-implemented in a language with no tests over them would drift, and both would go
    /// on drawing a plausible chart. The exception this test guards is the boundary stated in
    /// `.claude/rules/core_sim/yield-forecast.md` — *terms where a closed form exists, answers where
    /// one does not*.
    #[test]
    fn the_sampled_regrowth_curve_is_non_negative_on_plants_and_negative_below_the_allee_point() {
        /// A herd's curve: negative in the Allee band, positive above it, peaking at `K/2`. The
        /// values are a hand-written stand-in for `fauna::net_biomass_delta`'s shape — this test is
        /// about the WIRE preserving sign and order, not about the model, which `core_sim` owns.
        const HERD_CURVE: [f32; 5] = [-3.0, -1.5, 6.0, 4.0, 0.0];
        /// A patch's curve: the `0.0` entry is the reseed floor's lift, so it is positive too.
        const PATCH_CURVE: [f32; 5] = [0.4, 1.8, 2.4, 1.6, 0.0];

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                id: "herd_aurochs".to_string(),
                regrowth_samples: HERD_CURVE.to_vec(),
                ..Default::default()
            }],
            forage_patches: vec![ForagePatchState {
                regrowth_samples: PATCH_CURVE.to_vec(),
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present");

        let herd = subsistence.herds().expect("herds present").get(0);
        let herd_curve: Vec<f32> = herd
            .regrowthSamples()
            .expect("the herd publishes a curve")
            .iter()
            .collect();
        assert_eq!(
            herd_curve,
            HERD_CURVE.to_vec(),
            "the herd's curve crosses sample-for-sample, signs intact"
        );
        assert!(
            herd_curve.iter().any(|sample| *sample < 0.0),
            "the Allee crash must survive the wire — a clamped curve cannot say a herd is dying"
        );

        let patch = subsistence.foragePatches().expect("patches present").get(0);
        let patch_curve: Vec<f32> = patch
            .regrowthSamples()
            .expect("the patch publishes a curve")
            .iter()
            .collect();
        assert_eq!(patch_curve, PATCH_CURVE.to_vec());
        assert!(
            patch_curve.iter().all(|sample| *sample >= 0.0),
            "plants have no Allee crash, so the plant curve never dips below zero"
        );
        assert!(
            patch_curve[0] > 0.0,
            "…and its first sample is the reseed floor's lift, not zero"
        );
    }

    /// **The ecology phase BANDS cross the wire on both webs, as an ordered pair.**
    ///
    /// `ecologyPhase` ships which band a source is in; these ship where the bands are, in the same
    /// units the harvest floor is in (fractions of `K`), which is what lets the chart draw them as
    /// the zones the floor line is dragged against. They are **per source** because a herd's cuts
    /// come from the rung it stands on — `herd_ecology` resolves wild / pastoral / pen — so the two
    /// tables carry genuinely different numbers rather than echoing one global pair.
    ///
    /// This pins the codec. That the published bands actually **bracket the published phase word**
    /// is pinned against the sim in `core_sim/tests/ecology_bands_on_the_wire.rs`, which is where
    /// the two halves can drift apart.
    #[test]
    fn the_ecology_phase_bands_ride_the_wire_on_both_webs() {
        /// A wild herd's cuts — the shipped `fauna_config` shape.
        const HERD_COLLAPSE: f32 = 0.15;
        const HERD_STRESSED: f32 = 0.40;
        /// A patch's cuts, deliberately different from the herd's so an encoder that crossed the two
        /// tables' fields would fail rather than pass by coincidence.
        const PATCH_COLLAPSE: f32 = 0.10;
        const PATCH_STRESSED: f32 = 0.35;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                id: "herd_boar".to_string(),
                collapse_fraction: HERD_COLLAPSE,
                stressed_fraction: HERD_STRESSED,
                ..Default::default()
            }],
            forage_patches: vec![ForagePatchState {
                collapse_fraction: PATCH_COLLAPSE,
                stressed_fraction: PATCH_STRESSED,
                ..Default::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("snapshot decodes");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("snapshot payload")
            .subsistence()
            .expect("subsistence section present");

        let herd = subsistence.herds().expect("herds present").get(0);
        assert!((herd.collapseFraction() - HERD_COLLAPSE).abs() < 1e-6);
        assert!((herd.stressedFraction() - HERD_STRESSED).abs() < 1e-6);

        let patch = subsistence.foragePatches().expect("patches present").get(0);
        assert!((patch.collapseFraction() - PATCH_COLLAPSE).abs() < 1e-6);
        assert!((patch.stressedFraction() - PATCH_STRESSED).abs() < 1e-6);

        assert!(
            herd.collapseFraction() != patch.collapseFraction(),
            "the two tables must carry their OWN cuts — a global echo would make this pass blind"
        );
    }

    /// **The three shipped crop roles reach the client as three distinct words.**
    ///
    /// `FloraShareInfo::role` is a display tag the client cannot re-derive — the payoffs beside it
    /// are rung-2/rung-3 numbers and read `0` for a plant that cannot climb here — so a codec that
    /// dropped it, or wrote one row's string for every row, would be invisible until a tile card
    /// painted every crop with the same icon. Asserted on the **encoded envelope** rather than the
    /// state structs, because it is the encoding that has to preserve the distinction.
    #[test]
    fn the_three_crop_roles_survive_the_wire_distinctly() {
        let roles = [
            ("wild_emmer", "staple"),
            ("cotton", "cash"),
            ("hay_grass", "fodder"),
        ];
        let snapshot = WorldSnapshot {
            forage_patches: vec![ForagePatchState {
                composition: roles
                    .iter()
                    .map(|(species, role)| FloraShareInfo {
                        species: (*species).to_string(),
                        role: (*role).to_string(),
                        ..FloraShareInfo::default()
                    })
                    .collect::<Vec<_>>()
                    .into(),
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let composition = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section")
            .foragePatches()
            .expect("the forage patches")
            .get(0)
            .composition()
            .expect("the patch's composition");

        assert_eq!(composition.len(), roles.len());
        for (index, (species, role)) in roles.iter().enumerate() {
            let share = composition.get(index);
            assert_eq!(share.species(), Some(*species));
            assert_eq!(
                share.role(),
                Some(*role),
                "{species} must ship its own role, not a neighbour's"
            );
        }
    }

    /// **THE PER-MATERIAL CASH QUOTE SURVIVES THE WIRE, and EMPTY stays EMPTY** (arc #527).
    ///
    /// `sowMaterialPayoff` / `cultivateMaterialPayoff` replaced the retired `sowTradePayoff` /
    /// `cultivateTradePayoff` with a **vector**, because a material yield is *which material and how
    /// much*, not one number. Two properties have to survive the codec and neither is checkable in
    /// process:
    ///
    /// 1. **Each rung carries its OWN rows** — the two fields exist precisely because a Field's
    ///    managed rate and a tended patch's MSY skim are different harvests, so a codec that wrote
    ///    one vector into both slots would silently quote a Field's number on the Cultivate row,
    ///    which is the exact defect issue #419 fixed for the fodder account.
    /// 2. **An empty quote decodes as empty** — the "no row" reading the field's contract rests on.
    ///    A nested vector that failed to serialize decodes as *absent*, which is the same shape, so
    ///    the populated row beside it is what keeps this from passing blind.
    #[test]
    fn the_per_material_cash_quote_survives_the_wire_per_rung() {
        /// A Field is its crop plus whatever the crew could not clear; the tended patch beside it
        /// is a weeded basket, so the two rungs legitimately quote different amounts of the same
        /// material.
        const SOW_FIBRE: f32 = 4.28;
        const CULTIVATE_FIBRE: f32 = 0.29;

        let snapshot = WorldSnapshot {
            forage_patches: vec![ForagePatchState {
                composition: vec![
                    FloraShareInfo {
                        species: "cotton".to_string(),
                        rung_quotes: vec![
                            RungShareQuoteState {
                                rung_key: "plant:tended".to_string(),
                                material_payoff: vec![MaterialPayoff {
                                    material_id: "fibre".to_string(),
                                    amount: CULTIVATE_FIBRE,
                                }],
                                ..RungShareQuoteState::default()
                            },
                            RungShareQuoteState {
                                rung_key: "plant:farm".to_string(),
                                material_payoff: vec![MaterialPayoff {
                                    material_id: "fibre".to_string(),
                                    amount: SOW_FIBRE,
                                }],
                                ..RungShareQuoteState::default()
                            },
                        ],
                        ..FloraShareInfo::default()
                    },
                    // A grain Field beside it: no material at all, and it must stay that way.
                    FloraShareInfo {
                        species: "wild_emmer".to_string(),
                        ..FloraShareInfo::default()
                    },
                ]
                .into(),
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let composition = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section")
            .foragePatches()
            .expect("the forage patches")
            .get(0)
            .composition()
            .expect("the patch's composition");

        let cotton = composition.get(0);
        let sow = codec::wire_share_rung_quote(cotton.rungQuotes(), "plant:farm")
            .and_then(|quote| quote.materialPayoff())
            .expect("the Sow quote survives the codec");
        let cultivate = codec::wire_share_rung_quote(cotton.rungQuotes(), "plant:tended")
            .and_then(|quote| quote.materialPayoff())
            .expect("the Cultivate quote survives the codec");
        assert_eq!((sow.len(), cultivate.len()), (1, 1));
        assert_eq!(sow.get(0).materialId(), Some("fibre"));
        assert_eq!(cultivate.get(0).materialId(), Some("fibre"));
        assert!((sow.get(0).amount() - SOW_FIBRE).abs() < 1e-6);
        assert!(
            (cultivate.get(0).amount() - CULTIVATE_FIBRE).abs() < 1e-6,
            "each rung must carry its OWN rows — a Field's number on the Cultivate row is the \
             defect the two fields exist to prevent"
        );

        let grain = composition.get(1);
        assert!(
            codec::wire_share_rung_quote(grain.rungQuotes(), "plant:farm")
                .and_then(|quote| quote.materialPayoff())
                .is_none_or(|rows| rows.is_empty()),
            "a food crop quotes NO ROW — never a zero-valued one"
        );
    }

    /// **THE SELECTIVE GATHER'S TWO FIELDS SURVIVE THE WIRE** — the crew's take selection on the
    /// assignment, and each composition entry's standing biomass on the patch row.
    ///
    /// Both are asserted on the **decoded** buffer rather than on the in-process state, because a
    /// field that never reached the codec still passes an in-process assertion — and both have an
    /// "absent means something" reading a codec bug would hide: an empty selection is *"take the
    /// whole basket"*, and an empty standing-biomass vector is *"this tile names no plants"*.
    #[test]
    fn the_selective_gathers_selection_and_standing_biomass_survive_the_wire() {
        /// Two plants standing, in the order a `BTreeSet` hands them over.
        const SELECTION: [&str; 2] = ["flax", "wild_emmer"];
        /// The biomass each composition entry accounts for — deliberately different numbers, so a
        /// codec that wrote one value twice cannot pass.
        const STANDING: [f32; 2] = [63.5, 27.25];
        /// What each of them converts at, food then fodder. The second plant pays **no food**, which
        /// is the reading a client must be able to see rather than infer.
        const PROVISIONS: [f32; 2] = [0.08, 0.0];
        const FODDER: [f32; 2] = [0.0, 0.2];
        /// What the first plant's biomass is made of — a real row beside a genuinely empty one.
        const FIBRE_RATE: f32 = 0.07;

        let snapshot = WorldSnapshot {
            forage_patches: vec![ForagePatchState {
                composition: vec![
                    FloraShareInfo {
                        species: "wild_emmer".to_string(),
                        ..FloraShareInfo::default()
                    },
                    FloraShareInfo {
                        species: "flax".to_string(),
                        ..FloraShareInfo::default()
                    },
                ]
                .into(),
                composition_standing_biomass: STANDING.to_vec(),
                // The per-species conversion rates, index-aligned with the same basket. Different
                // numbers again, and one of them a genuine `0` — a cash crop pays no food, and a
                // codec that dropped the vector would decode as absent, which is the same shape as
                // "this tile names no plants".
                composition_provisions_per_biomass: PROVISIONS.to_vec(),
                composition_fodder_per_biomass: FODDER.to_vec(),
                // The per-species MATERIAL rows: the first plant pays fibre, the second pays
                // nothing at all. **Empty is "no row"** — a nested vector that failed to serialize
                // decodes as *absent*, which is the same shape, so the empty entry is asserted to
                // survive as an entry.
                composition_material_per_biomass: vec![
                    SpeciesMaterialRates {
                        rows: vec![MaterialPayoff {
                            material_id: "fibre".to_string(),
                            amount: FIBRE_RATE,
                        }],
                    },
                    SpeciesMaterialRates::default(),
                ],
                ..ForagePatchState::default()
            }],
            populations: vec![PopulationCohortState {
                labor_assignments: vec![
                    LaborAssignmentState {
                        kind: "forage".to_string(),
                        take_species: SELECTION.iter().map(|key| key.to_string()).collect(),
                        ..LaborAssignmentState::default()
                    },
                    // The whole-basket row beside it: empty, and it must decode as empty rather
                    // than as a fabricated selection.
                    LaborAssignmentState {
                        kind: "forage".to_string(),
                        ..LaborAssignmentState::default()
                    },
                ],
                ..PopulationCohortState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let payload = envelope.payload_as_snapshot().expect("a snapshot payload");

        let rows = payload
            .population()
            .expect("a population section")
            .populations()
            .expect("the cohort list")
            .get(0)
            .laborAssignments()
            .expect("the labor rows");
        let named: Vec<&str> = rows
            .get(0)
            .takeSpecies()
            .expect("a named selection survives the codec")
            .iter()
            .collect();
        assert_eq!(named, SELECTION.to_vec());
        assert!(
            rows.get(1).takeSpecies().is_none_or(|keys| keys.is_empty()),
            "an unnamed selection is the whole basket — empty, never a fabricated list"
        );

        let standing = payload
            .subsistence()
            .expect("a subsistence section")
            .foragePatches()
            .expect("the forage patches")
            .get(0)
            .compositionStandingBiomass()
            .expect("the per-plant standing biomass survives the codec");
        assert_eq!(standing.len(), STANDING.len());
        for (index, expected) in STANDING.iter().enumerate() {
            assert!(
                (standing.get(index) - expected).abs() < 1e-6,
                "entry {index} of the standing biomass must be its own number"
            );
        }

        let patch = payload
            .subsistence()
            .expect("a subsistence section")
            .foragePatches()
            .expect("the forage patches")
            .get(0);
        let provisions = patch
            .compositionProvisionsPerBiomass()
            .expect("the per-species food rate survives the codec");
        let fodder = patch
            .compositionFodderPerBiomass()
            .expect("the per-species fodder rate survives the codec");
        assert_eq!((provisions.len(), fodder.len()), (2, 2));
        for (index, expected) in PROVISIONS.iter().enumerate() {
            assert!((provisions.get(index) - expected).abs() < 1e-6);
        }
        for (index, expected) in FODDER.iter().enumerate() {
            assert!((fodder.get(index) - expected).abs() < 1e-6);
        }
        assert_eq!(
            provisions.get(1),
            0.0,
            "a plant that pays no food publishes a real 0 — the vector is not a sparse list"
        );

        let materials = patch
            .compositionMaterialPerBiomass()
            .expect("the per-species material rows survive the codec");
        assert_eq!(
            materials.len(),
            2,
            "one entry per composition entry, empty rows included"
        );
        let first = materials.get(0).rows().expect("the first plant's rows");
        assert_eq!(first.len(), 1);
        assert_eq!(first.get(0).materialId(), Some("fibre"));
        assert!((first.get(0).amount() - FIBRE_RATE).abs() < 1e-6);
        assert!(
            materials.get(1).rows().is_none_or(|rows| rows.is_empty()),
            "a plant that pays no material keeps its ENTRY and publishes no row — an entry lost to \
             the codec is indistinguishable from that, which is why it is asserted by index"
        );
    }

    /// A species the roster does not name ships `""` — **unstated**, which a client must not read as
    /// `"staple"`. The empty-string convention is only worth anything if the encoder actually writes
    /// the field rather than leaving the slot absent.
    #[test]
    fn an_unstated_role_ships_as_an_empty_string_rather_than_a_default_category() {
        let snapshot = WorldSnapshot {
            forage_patches: vec![ForagePatchState {
                composition: vec![FloraShareInfo {
                    species: "a_plant_this_roster_forgot".to_string(),
                    ..FloraShareInfo::default()
                }]
                .into(),
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let role = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section")
            .foragePatches()
            .expect("the forage patches")
            .get(0)
            .composition()
            .expect("the patch's composition")
            .get(0)
            .role();

        assert_eq!(
            role,
            Some(""),
            "an unstated role is empty, never a category"
        );
    }

    /// **THE BUILD'S WORK PAIRS AND ITS TURNS ESTIMATE SURVIVE THE WIRE, on both webs.**
    ///
    /// Encoded → decoded through the generated reader, because a field appended behind an existing
    /// one is exactly the shape that silently fails to serialize — and each of these is the number
    /// the compose sheet quotes a rung's price and finish date from, so an absent one reads as
    /// "no build" rather than as a missing field.
    ///
    /// **`-1` is asserted positively**: it is the "no estimate" sentinel
    /// ([`NO_BUILD_TURNS_ESTIMATE`]), and a codec that dropped the field would decode the schema
    /// default — which is the same `-1` — so the live half is asserted beside it.
    #[test]
    fn the_build_work_pairs_and_the_turns_estimate_survive_the_wire() {
        const TAME_DONE: f32 = 18.0;
        const TAME_COST: f32 = 250.0;
        const CORRAL_DONE: f32 = 5.0;
        const CORRAL_COST: f32 = 75.0;
        const HERD_TURNS: i32 = 12;
        const CULTIVATION_DONE: f32 = 30.0;
        const CULTIVATION_COST: f32 = 50.0;
        const FIELD_DONE: f32 = 0.0;
        const FIELD_COST: f32 = 75.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                rung_quotes: vec![
                    RungQuoteState {
                        work_done: TAME_DONE,
                        work_cost: TAME_COST,
                        ..quote("animal:pastoral")
                    },
                    RungQuoteState {
                        work_done: CORRAL_DONE,
                        work_cost: CORRAL_COST,
                        ..quote("animal:pen")
                    },
                ],
                build_turns_remaining: HERD_TURNS,
                ..HerdTelemetryState::default()
            }],
            forage_patches: vec![ForagePatchState {
                rung_quotes: vec![
                    RungQuoteState {
                        work_done: CULTIVATION_DONE,
                        work_cost: CULTIVATION_COST,
                        ..quote("plant:tended")
                    },
                    RungQuoteState {
                        work_done: FIELD_DONE,
                        work_cost: FIELD_COST,
                        ..quote("plant:farm")
                    },
                ],
                build_turns_remaining: NO_BUILD_TURNS_ESTIMATE,
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section");

        let herd = subsistence.herds().expect("the herds").get(0);
        let herd_quotes = herd.rungQuotes().expect("the herd's rung quotes");
        assert_eq!(herd_quotes.get(0).workDone(), TAME_DONE);
        assert_eq!(
            herd_quotes.get(0).workCost(),
            TAME_COST,
            "a Tame's price carries the species' own cost multiplier"
        );
        assert_eq!(herd_quotes.get(1).workDone(), CORRAL_DONE);
        assert_eq!(herd_quotes.get(1).workCost(), CORRAL_COST);
        assert_eq!(herd.buildTurnsRemaining(), HERD_TURNS);

        let patch = subsistence
            .foragePatches()
            .expect("the forage patches")
            .get(0);
        let patch_quotes = patch.rungQuotes().expect("the patch's rung quotes");
        assert_eq!(patch_quotes.get(0).workDone(), CULTIVATION_DONE);
        assert_eq!(patch_quotes.get(0).workCost(), CULTIVATION_COST);
        assert_eq!(
            patch_quotes.get(1).workDone(),
            FIELD_DONE,
            "an unstarted rung banks nothing…"
        );
        assert_eq!(
            patch_quotes.get(1).workCost(),
            FIELD_COST,
            "…and still quotes its price, so the sheet can offer it"
        );
        assert_eq!(
            patch.buildTurnsRemaining(),
            NO_BUILD_TURNS_ESTIMATE,
            "no build in flight is -1, never 0"
        );
    }

    /// **WHAT THE CREW'S TOOLS ADD PER TURN SURVIVES THE WIRE, on both webs — and it is quoted
    /// BESIDE the raw price rather than folded into it** (`docs/plan_standing_upkeep.md` §4.8). That
    /// separation is the readout: *"your hurdles: +1.0 work/turn"* only means anything against a
    /// `workCost` that does not move under the crew's kit — and a reader that netted it out of the
    /// price would double-count the kit, which is the retired subtraction's shape.
    ///
    /// `0` is asserted positively on one row, because it is both the schema default and the honest
    /// reading for a pool carrying nothing that helps — a codec that dropped the field would decode
    /// the same `0`, so the live half is asserted beside it.
    #[test]
    fn the_gears_contribution_to_a_build_survives_the_wire() {
        const HERD_GEAR_WORK: f32 = 17.0;
        const HERD_WORK_COST: f32 = 50.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                rung_quotes: vec![RungQuoteState {
                    work_cost: HERD_WORK_COST,
                    ..quote("animal:pastoral")
                }],
                build_work_from_gear: HERD_GEAR_WORK,
                ..HerdTelemetryState::default()
            }],
            forage_patches: vec![ForagePatchState::default()],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section");

        let herd = subsistence.herds().expect("the herds").get(0);
        assert_eq!(herd.buildWorkFromGear(), HERD_GEAR_WORK);
        assert_eq!(
            herd.rungQuotes()
                .expect("the rung quotes")
                .get(0)
                .workCost(),
            HERD_WORK_COST,
            "the price stays the RAW job — the gear's share is quoted beside it, never folded in"
        );
        assert_eq!(
            subsistence
                .foragePatches()
                .expect("the forage patches")
                .get(0)
                .buildWorkFromGear(),
            0.0,
            "no plant item declares the stat yet, so a patch honestly takes nothing off"
        );
    }

    /// **THE STANDING UPKEEP SURVIVES THE WIRE, on both webs, as FOUR terms**
    /// (`docs/plan_standing_upkeep.md` §2). The demand, what was supplied and what went unmet all
    /// ship rather than being left as a subtraction, because the sim answers and the client does
    /// zero arithmetic — the sim answers, the client renders — and `upkeepWorkersNeeded` beside them is
    /// the **maintain** activity's own `workers_needed`, in its own unit.
    ///
    /// **There is no `maintain` flag.** *"Stop maintaining this"* is a crew of zero
    /// (`maintain <faction> <source…> 0`), so the state is carried by the number the player typed
    /// rather than by a boolean that could disagree with it.
    #[test]
    fn the_standing_upkeep_survives_the_wire_on_both_webs() {
        const DEMAND: f32 = 5.0;
        const SUPPLIED: f32 = 2.0;
        const SHORTFALL: f32 = DEMAND - SUPPLIED;
        /// `ceil(DEMAND / PER_WORKER_OUTPUT)` — the hands it would take to meet it.
        const KEEPERS_NEEDED: u32 = 5;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                upkeep_demand: DEMAND,
                upkeep_supplied: SUPPLIED,
                upkeep_shortfall: SHORTFALL,
                upkeep_workers_needed: KEEPERS_NEEDED,
                ..HerdTelemetryState::default()
            }],
            forage_patches: vec![ForagePatchState::default()],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section");

        let herd = subsistence.herds().expect("the herds").get(0);
        assert_eq!(herd.upkeepDemand(), DEMAND);
        assert_eq!(
            herd.upkeepWorkersNeeded(),
            KEEPERS_NEEDED,
            "the maintain activity answers its own `workers_needed`, in keepers"
        );
        assert_eq!(herd.upkeepSupplied(), SUPPLIED);
        assert_eq!(
            herd.upkeepShortfall(),
            SHORTFALL,
            "the shortfall ships rather than being left as `demand - supplied` for the client"
        );

        let patch = subsistence
            .foragePatches()
            .expect("the forage patches")
            .get(0);
        assert_eq!(
            patch.upkeepDemand(),
            0.0,
            "a patch nothing has described bills nothing — an honest 0, always meaningful and \
             never a sentinel (the always-meaningful rule)"
        );
        assert_eq!(patch.upkeepSupplied(), 0.0);
        assert_eq!(patch.upkeepShortfall(), 0.0);
        assert_eq!(
            patch.upkeepWorkersNeeded(),
            0,
            "…so nobody is needed to keep it"
        );
    }

    /// **THE PRE-COMMIT RATE SURVIVES THE WIRE, on both webs, in its OWN four slots** — the rung a
    /// source would *climb*, beside that rung's `workCost` (`docs/plan_standing_upkeep.md` §2).
    ///
    /// `upkeepDemand` above answers *"what is this source billed right now"* and resolves through
    /// the rung it stands on or is raising, so an **unstarted** source publishes `0` there — and a
    /// compose sheet netting its quote against that subtracts nothing and promises a finish date the
    /// crew can never reach. These answer *"what would the rung being quoted cost to hold"*.
    ///
    /// **Four distinct values**, because four slots wired to one field would pass a fixture that
    /// stated the same rate everywhere.
    #[test]
    fn the_quoted_rungs_upkeep_survives_the_wire_on_both_webs() {
        const TAME_RATE: f32 = 3.0;
        const CORRAL_RATE: f32 = 4.5;
        const CULTIVATION_RATE: f32 = 2.0;
        const FIELD_RATE: f32 = 4.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                rung_quotes: vec![
                    RungQuoteState {
                        upkeep_demand: TAME_RATE,
                        ..quote("animal:pastoral")
                    },
                    RungQuoteState {
                        upkeep_demand: CORRAL_RATE,
                        ..quote("animal:pen")
                    },
                ],
                ..HerdTelemetryState::default()
            }],
            forage_patches: vec![ForagePatchState {
                rung_quotes: vec![
                    RungQuoteState {
                        upkeep_demand: CULTIVATION_RATE,
                        ..quote("plant:tended")
                    },
                    RungQuoteState {
                        upkeep_demand: FIELD_RATE,
                        ..quote("plant:farm")
                    },
                ],
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section");

        let herd = subsistence.herds().expect("the herds").get(0);
        let herd_quotes = herd.rungQuotes().expect("the herd's rung quotes");
        assert_eq!(herd_quotes.get(0).upkeepDemand(), TAME_RATE);
        assert_eq!(herd_quotes.get(1).upkeepDemand(), CORRAL_RATE);
        assert_eq!(
            herd.upkeepDemand(),
            0.0,
            "the billed demand keeps its own meaning — a herd nobody has started owes nothing yet"
        );

        let patch = subsistence
            .foragePatches()
            .expect("the forage patches")
            .get(0);
        let patch_quotes = patch.rungQuotes().expect("the patch's rung quotes");
        assert_eq!(patch_quotes.get(0).upkeepDemand(), CULTIVATION_RATE);
        assert_eq!(patch_quotes.get(1).upkeepDemand(), FIELD_RATE);
        assert_eq!(
            patch.upkeepDemand(),
            0.0,
            "…and the plant twin, which is the gap the pair above closes"
        );
    }

    /// **THE ROT SURVIVES THE WIRE ON BOTH WEBS, AND IT IS NOT ONE OF THE RATES BESIDE IT** —
    /// `meterRotPerTurn`, the term a build's closed form nets (`docs/plan_standing_upkeep.md` §4.6a).
    ///
    /// **Two distinct values, and both distinct from every upkeep demand on the same row**: the two
    /// live one field apart on each table, so a codec that wired the new slot to a neighbour would
    /// pass a fixture that stated one number.
    #[test]
    fn the_meter_rot_survives_the_wire_on_both_webs() {
        const HERD_ROT: f32 = 0.25;
        const PATCH_ROT: f32 = 0.75;
        const A_DEMAND: f32 = 4.0;

        let snapshot = WorldSnapshot {
            herds: vec![HerdTelemetryState {
                rung_quotes: vec![RungQuoteState {
                    upkeep_demand: A_DEMAND,
                    ..quote("animal:pen")
                }],
                meter_rot_per_turn: HERD_ROT,
                ..HerdTelemetryState::default()
            }],
            forage_patches: vec![ForagePatchState {
                rung_quotes: vec![RungQuoteState {
                    upkeep_demand: A_DEMAND,
                    ..quote("plant:farm")
                }],
                meter_rot_per_turn: PATCH_ROT,
                ..ForagePatchState::default()
            }],
            ..WorldSnapshot::default()
        };

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let subsistence = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section");

        let herd = subsistence.herds().expect("the herds").get(0);
        assert_eq!(herd.meterRotPerTurn(), HERD_ROT);
        assert_eq!(
            herd.rungQuotes()
                .expect("the rung quotes")
                .get(0)
                .upkeepDemand(),
            A_DEMAND,
            "the rate and the rot are different questions and different slots"
        );

        let patch = subsistence
            .foragePatches()
            .expect("the forage patches")
            .get(0);
        assert_eq!(patch.meterRotPerTurn(), PATCH_ROT);
        assert_eq!(
            patch
                .rungQuotes()
                .expect("the rung quotes")
                .get(0)
                .upkeepDemand(),
            A_DEMAND
        );
    }

    /// **THE KIT'S PER-WORKER BUILD CONTRIBUTION SURVIVES THE WIRE, and the retired multiplier's
    /// slot publishes only its neutral.** Both halves matter: a consumer must be able to read the
    /// successor, and one still reading `buildRate` must not be handed a number in work units — it
    /// renders that field as a *factor*, so the shipped `0.5` would say *"×0.5 build speed"* — a kit
    /// that HALVED the crew's output.
    #[test]
    fn the_kits_build_contribution_supersedes_the_retired_multiplier_on_the_wire() {
        /// **The shipped per-worker-per-turn contribution** of either builders kit
        /// (`equipment.json`, `docs/plan_standing_upkeep.md` §4.8) — a value in this field's real
        /// units, so the round trip is checked on a number the sim actually sends.
        const PER_WORKER: f32 = 0.5;
        let snapshot = WorldSnapshot {
            kits: vec![KitOptionState {
                id: "husbandry".to_string(),
                build_rate: RETIRED_BUILD_RATE,
                build_work_per_worker: PER_WORKER,
                ..KitOptionState::default()
            }],
            ..WorldSnapshot::default()
        };
        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let envelope = fb::root_as_envelope(&bytes).expect("a decodable snapshot envelope");
        let kit = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .subsistence()
            .expect("a subsistence section")
            .kits()
            .expect("the kit roster")
            .get(0);
        assert_eq!(kit.buildWorkPerWorker(), PER_WORKER);
        assert_eq!(
            kit.buildRate(),
            RETIRED_BUILD_RATE,
            "the retired slot publishes its own neutral, never the successor's number"
        );
    }

    /// **A full encoded snapshot passes the FlatBuffers VERIFIER — through every cohort's craft
    /// suggestions, the deepest nesting on the cohort row.**
    ///
    /// `root_as_envelope` is the verifying entry (the unchecked one is `root_as_envelope_unchecked`),
    /// and it is what `decode_frame_flatbuffer` and every seat run on every frame. This test names
    /// that claim and pins it on the saturated fixture, whose cohorts carry craft suggestions with
    /// sources and shortfalls, so a schema or encoder change that leaves a misaligned or
    /// out-of-bounds table fails `cargo test` instead of only failing a running seat.
    ///
    /// **What it cannot catch, and why the bench did:** the verifier reads bytes against the schema
    /// the READER was built with. A producer and a consumer built from different `snapshot.fbs`
    /// revisions (a stale `server` binary beside a fresh `sim_ai`, or the reverse — a field added or
    /// deleted mid-table shifts every later field id) verify nothing in a single-build test, and
    /// surface as exactly this `Type u32 ... is unaligned` error. A rebuild of BOTH binaries is the
    /// fix for that class.
    #[test]
    fn a_full_encoded_snapshot_passes_the_flatbuffers_verifier() {
        let snapshot = crate::fixture::saturated_snapshot().expect("the saturated fixture builds");
        let suggestions: usize = snapshot
            .populations
            .iter()
            .map(|cohort| cohort.craft_suggestions.len())
            .sum();
        assert!(
            suggestions > 0
                && snapshot
                    .populations
                    .iter()
                    .flat_map(|cohort| &cohort.craft_suggestions)
                    .any(|suggestion| !suggestion.sources.is_empty()),
            "**LIVENESS**: the fixture's cohorts carry craft suggestions with sources"
        );

        let bytes = encode_snapshot_flatbuffer(&snapshot);
        // Verified, with the default options a seat uses.
        let envelope = fb::root_as_envelope(&bytes).expect("the encoded snapshot verifies");
        let published: usize = envelope
            .payload_as_snapshot()
            .and_then(|snapshot| snapshot.population())
            .and_then(|section| section.populations())
            .expect("the cohort list is published")
            .iter()
            .map(|cohort| cohort.craftSuggestions().map_or(0, |list| list.len()))
            .sum();
        assert_eq!(published, suggestions);
        // And the whole decode path a seat runs, which verifies first.
        decode_frame_flatbuffer(&bytes).expect("the encoded snapshot decodes through the verifier");
    }

    /// `bareIdle` rides the row: a row whose unarmed hands add nothing reads `true` after the
    /// round trip and its neighbour reads `false`, so the flag is neither dropped nor smeared.
    #[test]
    fn a_rows_bare_idle_flag_round_trips() {
        let snapshot = WorldSnapshot {
            populations: vec![PopulationCohortState {
                labor_assignments: vec![
                    LaborAssignmentState {
                        kind: "hunt".to_string(),
                        bare_idle: true,
                        ..LaborAssignmentState::default()
                    },
                    LaborAssignmentState {
                        kind: "forage".to_string(),
                        ..LaborAssignmentState::default()
                    },
                ],
                ..PopulationCohortState::default()
            }],
            ..WorldSnapshot::default()
        };
        let bytes = encode_snapshot_flatbuffer(&snapshot);
        let decoded = decode_snapshot_flatbuffer(&bytes).expect("the snapshot decodes");
        let rows = &decoded.populations[0].labor_assignments;
        assert!(rows[0].bare_idle, "the idle row keeps its flag");
        assert!(!rows[1].bare_idle, "its neighbour does not inherit it");
    }
}
