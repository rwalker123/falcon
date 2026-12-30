//! `population` section -- cohorts, demographics, and generations.

use flatbuffers::{ForwardsUOffset, Vector};
use godot::prelude::*;
use shadow_scale_flatbuffers::shadow_scale::sim as fb;

use crate::dict::battles::toe_rows_to_array;
use crate::dict::campaign::{kit_allocations_to_array, material_allocations_to_array};
use crate::dict::economy::fragment_to_dict;
use crate::dict::subsistence::regrowth_samples_packed;
use crate::dict::{fixed64_to_f64, u32_vector_to_packed_int32};

/// **ONE TABLE OF EQUIPMENT** — `[{item_id, required, filled}]`, one dict per `KitToeLine`, `[]` when
/// the vector is absent or empty (nothing claimed). Shared by a take row's `kit_toe` and a site's
/// `upkeep_toe` (patch, herd, deposit), which carry the one line shape. SHORT is `filled < required`;
/// `required` is never 0.
pub(crate) fn kit_toe_to_array(
    lines: Option<Vector<'_, ForwardsUOffset<fb::KitToeLine<'_>>>>,
) -> VarArray {
    let mut out = VarArray::new();
    if let Some(lines) = lines {
        for line in lines.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("item_id", line.itemId().unwrap_or_default());
            let _ = row.insert("required", f64::from(line.required()));
            let _ = row.insert("filled", f64::from(line.filled()));
            out.push(&row.to_variant());
        }
    }
    out
}

/// One `PoolToeLine` vector as `[{pool, item_id, required, filled}]` -- the cohort's `pool_toe` and
/// every build row's `build_toe` share this one line shape.
pub(crate) fn pool_toe_to_array(
    lines: Option<Vector<'_, ForwardsUOffset<fb::PoolToeLine<'_>>>>,
) -> VarArray {
    let mut out = VarArray::new();
    if let Some(lines) = lines {
        for line in lines.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("pool", line.pool().unwrap_or_default());
            let _ = row.insert("item_id", line.itemId().unwrap_or_default());
            let _ = row.insert("required", line.required() as f64);
            let _ = row.insert("filled", line.filled() as f64);
            out.push(&row.to_variant());
        }
    }
    out
}

/// Writes the builders-on-a-declared-build block every build-carrying row shares: `builders_staffed`,
/// `builders_kitted`, `builders_cap` and `build_toe` (that build's own tool lines, the viewer's own
/// bands only). A build is worked by the site's own crew, so these ride the SOURCE row.
pub(crate) fn insert_build_crew(
    dict: &mut VarDictionary,
    staffed: u32,
    kitted: u32,
    cap: u32,
    toe: Option<Vector<'_, ForwardsUOffset<fb::PoolToeLine<'_>>>>,
) {
    let _ = dict.insert("builders_staffed", i64::from(staffed));
    let _ = dict.insert("builders_kitted", i64::from(kitted));
    let _ = dict.insert("builders_cap", i64::from(cap));
    let _ = dict.insert("build_toe", &pool_toe_to_array(toe));
}

pub(crate) fn demographics_to_array(
    states: Vector<'_, ForwardsUOffset<fb::PopulationDemographicsState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        let _ = dict.insert("children", state.children() as i64);
        let _ = dict.insert("working", state.working() as i64);
        let _ = dict.insert("elders", state.elders() as i64);
        array.push(&dict.to_variant());
    }
    array
}

pub(crate) fn audience_generations_to_array(
    generations: Option<flatbuffers::Vector<'_, u16>>,
) -> PackedInt32Array {
    let mut array = PackedInt32Array::new();
    if let Some(list) = generations {
        array.resize(list.len());
        let slice = array.as_mut_slice();
        for (index, value) in list.iter().enumerate() {
            slice[index] = value as i32;
        }
    }
    array
}

/// EVERY fixed-point (`Scalar`, 1e6) field on a `PopulationCohortState`, converted to real units in
/// ONE place — the sim stores these as `Scalar`, the wire carries them as a raw `long`, and reading
/// one raw renders a morale of 820000% or a fertility bonus of 250000x.
///
/// It exists to be TESTABLE: `population_to_dict` returns a Godot `Dictionary`, which cannot be
/// constructed outside a running engine, so the dict itself is unreachable from `cargo test`. This
/// struct is plain Rust over a real FlatBuffer, so `cohort_scalars_decode_fixed_point` can pin the
/// scale of each field. **A new Scalar cohort field belongs here, not inlined at its insert site** —
/// inlined is how the retired fixed-point age cohorts once shipped un-divided.
#[derive(Debug, Clone, Copy, PartialEq)]
struct CohortScalars {
    morale: f64,
    morale_delta: f64,
    output_multiplier: f64,
    discontent_fraction: f64,
    grievance: f64,
    morale_settling: f64,
    morale_terrain: f64,
    morale_climate: f64,
    morale_unrest: f64,
    morale_culture: f64,
    morale_cohesion: f64,
    morale_fresh_water: f64,
    morale_leadership: f64,
    morale_war: f64,
    fertility_hunger: f64,
    fertility_reserve: f64,
    fertility_trend: f64,
    fertility_ceiling: f64,
}

fn cohort_scalars(cohort: fb::PopulationCohortState<'_>) -> CohortScalars {
    CohortScalars {
        morale: fixed64_to_f64(cohort.morale()),
        morale_delta: fixed64_to_f64(cohort.moraleDelta()),
        output_multiplier: fixed64_to_f64(cohort.outputMultiplier()),
        discontent_fraction: fixed64_to_f64(cohort.discontentFraction()),
        grievance: fixed64_to_f64(cohort.grievance()),
        morale_settling: fixed64_to_f64(cohort.moraleSettling()),
        morale_terrain: fixed64_to_f64(cohort.moraleTerrain()),
        morale_climate: fixed64_to_f64(cohort.moraleClimate()),
        morale_unrest: fixed64_to_f64(cohort.moraleUnrest()),
        morale_culture: fixed64_to_f64(cohort.moraleCulture()),
        morale_cohesion: fixed64_to_f64(cohort.moraleCohesion()),
        morale_fresh_water: fixed64_to_f64(cohort.moraleFreshWater()),
        morale_leadership: fixed64_to_f64(cohort.moraleLeadership()),
        morale_war: fixed64_to_f64(cohort.moraleWar()),
        fertility_hunger: fixed64_to_f64(cohort.fertilityHunger()),
        fertility_reserve: fixed64_to_f64(cohort.fertilityReserve()),
        fertility_trend: fixed64_to_f64(cohort.fertilityTrend()),
        fertility_ceiling: fixed64_to_f64(cohort.fertilityCeiling()),
    }
}

/// One `TribeClosenessState` as `{origin, likeness, tie, belief, monument, acting, settlement}` -- the
/// cohort's `tribe_weights` and every pair's `contribution` share this one shape. Absent reads zeros.
fn tribe_closeness_to_dict(state: Option<fb::TribeClosenessState<'_>>) -> VarDictionary {
    let mut out = VarDictionary::new();
    let get = |f: fn(&fb::TribeClosenessState<'_>) -> f32| -> f64 {
        state.as_ref().map_or(0.0, |s| f64::from(f(s)))
    };
    let _ = out.insert("origin", get(|s| s.origin()));
    let _ = out.insert("likeness", get(|s| s.likeness()));
    let _ = out.insert("tie", get(|s| s.tie()));
    let _ = out.insert("belief", get(|s| s.belief()));
    let _ = out.insert("monument", get(|s| s.monument()));
    let _ = out.insert("acting", get(|s| s.acting()));
    let _ = out.insert("settlement", get(|s| s.settlement()));
    out
}

/// One `SettlementProgressState` as a dict of its snake_case fields. Absent reads the empty
/// reading (`stage_id == ""`, every figure zero).
fn settlement_progress_dict(state: Option<fb::SettlementProgressState<'_>>) -> VarDictionary {
    let mut out = VarDictionary::new();
    let Some(s) = state else {
        return out;
    };
    let _ = out.insert("stage_id", s.stageId().unwrap_or(""));
    let _ = out.insert("stage_label", s.stageLabel().unwrap_or(""));
    let _ = out.insert("stage_icon", s.stageIcon().unwrap_or(""));
    let _ = out.insert("people", i64::from(s.people()));
    let _ = out.insert("people_need", i64::from(s.peopleNeed()));
    let _ = out.insert("people_linked", i64::from(s.peopleLinked()));
    let _ = out.insert("store_need_rung", s.storeNeedRung().unwrap_or(""));
    let _ = out.insert("store_need_label", s.storeNeedLabel().unwrap_or(""));
    let _ = out.insert("store_have_label", s.storeHaveLabel().unwrap_or(""));
    let _ = out.insert("store_met", s.storeMet());
    let _ = out.insert("store_build_fraction", f64::from(s.storeBuildFraction()));
    let _ = out.insert("food", f64::from(s.food()));
    let _ = out.insert("food_need", f64::from(s.foodNeed()));
    let _ = out.insert("belief", f64::from(s.belief()));
    let _ = out.insert("belief_need", f64::from(s.beliefNeed()));
    out
}

fn population_to_dict(cohort: fb::PopulationCohortState<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("entity", cohort.entity() as i64);
    // The band's DURABLE identity, and the only handle a command may name. `entity` is ECS
    // allocation state — a rollback rebuilds the world and renumbers every entity, so a command
    // addressed by entity bits resolved to nothing when replayed. `band_id` survives that, which is
    // why the server's `resolve_starting_unit_entity` takes it and nothing else. `entity` stays on
    // the wire for CLIENT-LOCAL identity only (selection, marker keys, roster lookup) — never for
    // anything sent back.
    //
    // **The range is bounded by the counter, not by this cast.** Godot ints are `i64`, and the trip
    // home is a *decimal text* command line (`Main.format_*` → `"assign_labor %d %d …"`), not these
    // bits — so an id above `i64::MAX` would be transmitted as a negative decimal and fail the
    // server's `u64` parse. It cannot arise: `BandIdAllocator` starts at 1 and increments by 1, so
    // ids stay astronomically inside `i64`. `0` means "no id" and does not occur for a real band.
    let _ = dict.insert("band_id", cohort.bandId() as i64);
    // **THE BAND'S DISPLAY NAME, AND THE CLIENT MUST NEVER DERIVE ONE** (issue #615). The sim mints
    // it once at founding from a curated pool and it is IDENTITY: it does not change when another
    // band dies, splits, or launches a party, so nothing downstream may fabricate a name by counting
    // rows. An expedition party publishes its HOME BAND's name verbatim while carrying its own
    // distinct `band_id` — a party is those same people walking somewhere, not a second identity, and
    // `HudFormat.band_name` is what tags it with the mission word so the two markers stay distinct.
    //
    // Empty is only reachable from a hand-built fixture (the sim always has a name); the client
    // renders that as its `Band #<id>` fallback, which is the DURABLE id and still not a row number.
    let _ = dict.insert("name", cohort.name().unwrap_or_default());
    let _ = dict.insert("home", cohort.home() as i64);
    let _ = dict.insert("current_x", cohort.currentX() as i64);
    let _ = dict.insert("current_y", cohort.currentY() as i64);
    let _ = dict.insert("is_traveling", cohort.isTraveling());
    // Destination tile while traveling (`isTraveling` gates it; `0,0` otherwise). The map
    // draws a wrap-aware reticle + line to it for the selected traveling unit.
    let _ = dict.insert("travel_target_x", i64::from(cohort.travelTargetX()));
    let _ = dict.insert("travel_target_y", i64::from(cohort.travelTargetY()));
    // The band's sacred site — its belief anchor, the tile `morale_culture` is measured against
    // (`hasBeliefAnchor` gates it; `0,0` with no anchor, the `isTraveling`/`travelTarget` idiom). Own
    // bands only: a foreign band's redacted row leaves all three at their defaults.
    let _ = dict.insert("has_belief_anchor", cohort.hasBeliefAnchor());
    let _ = dict.insert("belief_anchor_x", i64::from(cohort.beliefAnchorX()));
    let _ = dict.insert("belief_anchor_y", i64::from(cohort.beliefAnchorY()));
    // The anchor's strength in [0, 1): the saturating weight of the dead on that tile. 0 with no anchor
    // and on a foreign row. The sacred-ground strength bar steps off it (never the raw count).
    let _ = dict.insert(
        "belief_anchor_weight",
        f64::from(cohort.beliefAnchorWeight()),
    );
    // Every tile the band can STAND on and still count as near its anchor, as two zipped packed
    // arrays (index i of each is one tile). Road-aware, so the set is irregular — the map draws its
    // perimeter, never a circle. Empty with no anchor.
    let _ = dict.insert(
        "belief_reach_x",
        &u32_vector_to_packed_int32(cohort.beliefReachX()),
    );
    let _ = dict.insert(
        "belief_reach_y",
        &u32_vector_to_packed_int32(cohort.beliefReachY()),
    );
    // THE KIN RELAY. `belief_relay_hops`: 0 = direct (also 0 with no anchor — read
    // `has_belief_anchor` to tell them apart), n = tied in through n bands of kin, 254 = a chain of 254
    // or longer, 255 = unreached (holds an anchor, no chain reaches it). `belief_relay_reach_x/y`:
    // every tile OUTSIDE the direct reach region from which the band would be tied in through its
    // other kin, as two zipped packed arrays. Empty with no anchor.
    let _ = dict.insert("belief_relay_hops", i64::from(cohort.beliefRelayHops()));
    let _ = dict.insert(
        "belief_relay_reach_x",
        &u32_vector_to_packed_int32(cohort.beliefRelayReachX()),
    );
    let _ = dict.insert(
        "belief_relay_reach_y",
        &u32_vector_to_packed_int32(cohort.beliefRelayReachY()),
    );
    // The band's own culture-layer values (15 entries, `CultureTraitAxis` order; index 3 =
    // TraditionalistRevisionist, 13 = SecularDevout) and the offset its ancestors pull them by this
    // turn (same order). Each EMPTY means "no layer" / "takes no pull" — never a run of zeros. Own
    // bands only: a foreign band's redacted row leaves both empty.
    let _ = dict.insert(
        "culture_traits",
        &regrowth_samples_packed(cohort.cultureTraits()),
    );
    let _ = dict.insert(
        "culture_ancestor_pull",
        &regrowth_samples_packed(cohort.cultureAncestorPull()),
    );
    // CULTURE OVER A CONNECTION (issue #702). The strongest contact pull this turn: the BandId drifted
    // toward (0 = no pull; the axis and delta are then 0), the `CultureTraitAxis` index (same order as
    // `culture_traits`), that axis's signed per-turn delta, and the axis's `A ↔ B` label from the one
    // table `dict/culture.rs` already owns (so the client never keeps a second pole list). Own
    // bands only: a foreign row carries the defaults.
    let _ = dict.insert(
        "culture_drift_source_band",
        cohort.cultureDriftSourceBand() as i64,
    );
    let _ = dict.insert("culture_drift_axis", i64::from(cohort.cultureDriftAxis()));
    let _ = dict.insert(
        "culture_drift_axis_label",
        crate::dict::culture::culture_axis_label_for_index(cohort.cultureDriftAxis()),
    );
    let _ = dict.insert("culture_drift_delta", f64::from(cohort.cultureDriftDelta()));
    // The break-away warning: true when this purist band is past the soft divergence limit for the
    // trigger ticks and has a sibling band in its people, i.e. it breaks away if the drift reaches the
    // hard limit. Own bands only; a foreign row carries false.
    let _ = dict.insert("culture_break_away_risk", cohort.cultureBreakAwayRisk());
    let _ = dict.insert("size", cohort.size() as i64);
    // Every Scalar field below comes from `cohort_scalars` — see its doc comment for why.
    let scalars = cohort_scalars(cohort);
    let _ = dict.insert("morale", scalars.morale);
    // Signed per-turn morale trend + the dominant negative driver when falling
    // (0=None, 1=Terrain, 2=Cold, 3=Unrest, 4=Culture, 5=Cohesion, 6=Leadership). A rehydrated save reports 0/None for
    // one turn (the sim doesn't persist them) — the HUD handles that gracefully.
    let _ = dict.insert("morale_delta", scalars.morale_delta);
    let _ = dict.insert("morale_cause", i64::from(cohort.moraleCause()));
    // Civilization Wellbeing (docs/plan_civ_wellbeing.md). Productivity + discontent +
    // migration counters + the six signed Layer-1 morale contributions (their sum IS
    // morale_delta) that drive the itemized morale breakdown in the band drawer.
    let _ = dict.insert("output_multiplier", scalars.output_multiplier);
    let _ = dict.insert("discontent_fraction", scalars.discontent_fraction);
    let _ = dict.insert("last_emigrated", cohort.lastEmigrated() as i64);
    let _ = dict.insert("last_immigrated", cohort.lastImmigrated() as i64);
    // grievance: the band panel draws it against `independence_grievance_threshold` on a cut-off band.
    let _ = dict.insert("grievance", scalars.grievance);
    let _ = dict.insert("morale_settling", scalars.morale_settling);
    let _ = dict.insert("morale_terrain", scalars.morale_terrain);
    let _ = dict.insert("morale_climate", scalars.morale_climate);
    let _ = dict.insert("morale_unrest", scalars.morale_unrest);
    let _ = dict.insert("morale_culture", scalars.morale_culture);
    let _ = dict.insert("morale_cohesion", scalars.morale_cohesion);
    let _ = dict.insert("morale_fresh_water", scalars.morale_fresh_water);
    // The leadership term: the band judging its leader by what he delivers (signed; 0 with no leader).
    let _ = dict.insert("morale_leadership", scalars.morale_leadership);
    // The war term (<= 0): the one-off shock of a camp taken and of warriors lost; `morale_cause` 7 = War.
    let _ = dict.insert("morale_war", scalars.morale_war);
    // The band's wounded: everyone out of work while they heal, the share who will never fight again and
    // the share who can never work again (docs/plan_battles.md "Scouts and wounds").
    let _ = dict.insert("wounded", i64::from(cohort.wounded()));
    let _ = dict.insert("unfit_to_fight", i64::from(cohort.unfitToFight()));
    let _ = dict.insert("unable_to_work", i64::from(cohort.unableToWork()));
    // The enemy army (a sighted-army key) this party's recon follows; 0 = not following.
    let _ = dict.insert(
        "expedition_follow_unit",
        cohort.expeditionFollowUnit() as i64,
    );
    // The band's opening head-count and cohesion ceiling the cohesion term was priced from (whole people).
    let _ = dict.insert("cohesion_headcount", i64::from(cohort.cohesionHeadcount()));
    let _ = dict.insert("cohesion_ceiling", i64::from(cohort.cohesionCeiling()));
    // The birth path's parallel of the morale contributions: the three named fertility factors whose
    // PRODUCT (not sum) is the birth_rate multiplier — hunger (did we eat) x reserve (is there a
    // cushion) x trend (is the cushion growing or shrinking). NEUTRAL AT 1.0, not at 0, so the
    // breakdown renders each as its deviation from 1.0. A rehydrated cohort reports all-zero, and
    // ZERO RESERVE IS THE NOT-PROJECTED SENTINEL (a computed reserve is >= 1 by construction, while
    // hunger and trend both legitimately reach 0) — the HUD must read that as "no reading", never as
    // a famine.
    let _ = dict.insert("fertility_hunger", scalars.fertility_hunger);
    let _ = dict.insert("fertility_reserve", scalars.fertility_reserve);
    let _ = dict.insert("fertility_trend", scalars.fertility_trend);
    // The FOURTH factor (issue #688/#691): the share of this turn's would-be births the breeding
    // population had room for. Neutral at 1.0, 0 at the ceiling. Same not-projected sentinel as the
    // other three (zero reserve).
    let _ = dict.insert("fertility_ceiling", scalars.fertility_ceiling);
    // FOUNDING LINES and the BREEDING POPULATION this band belongs to. `breeding_ceiling` 0 means
    // "no inbreeding ceiling" (the people is free for good), never a ceiling of nobody.
    let _ = dict.insert("founding_lines", cohort.foundingLines() as i64);
    let _ = dict.insert("breeding_population", cohort.breedingPopulation() as i64);
    let _ = dict.insert("breeding_ceiling", cohort.breedingCeiling() as i64);
    let mut breeding_members = VarArray::new();
    if let Some(members) = cohort.breedingMembers() {
        for member in members.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("band_id", member.bandId() as i64);
            let _ = row.insert("lines", member.lines() as i64);
            let _ = row.insert("people", member.people() as i64);
            let _ = row.insert("fading", member.fading());
            breeding_members.push(&row.to_variant());
        }
    }
    let _ = dict.insert("breeding_members", &breeding_members);
    let mut breeding_peoples = VarArray::new();
    if let Some(peoples) = cohort.breedingPeoples() {
        for people in peoples.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("faction", people.faction() as i64);
            let _ = row.insert("lines", people.lines() as i64);
            let _ = row.insert("fading", people.fading());
            breeding_peoples.push(&row.to_variant());
        }
    }
    let _ = dict.insert("breeding_peoples", &breeding_peoples);
    // Culture pressure (#820): each people pulling this band, strongest first (the sim sorts; the
    // client never re-sorts). `turns_to_next` 0 means no clock is running.
    let mut culture_pressures = VarArray::new();
    if let Some(rows) = cohort.culturePressures() {
        for pressure in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("faction", i64::from(pressure.faction()));
            let _ = row.insert("pressure", f64::from(pressure.pressure()));
            let _ = row.insert("phase", i64::from(pressure.phase()));
            let _ = row.insert("close", pressure.close());
            let _ = row.insert("turns_to_next", i64::from(pressure.turnsToNext()));
            culture_pressures.push(&row.to_variant());
        }
    }
    let _ = dict.insert("culture_pressures", &culture_pressures);
    // Hunting by need (#798): the idle hands the muster takes next turn.
    let _ = dict.insert("idle_mustered", i64::from(cohort.idleMustered()));
    // Hunting by need (#798): the meal a hunt is sized to, per keeping class. A compose sheet reads
    // the entry named by the herd's `keeping` and sizes the crew to
    // `max(1, ceil(food / food_per_animal))` animals.
    let mut hunt_meals = VarArray::new();
    if let Some(meals) = cohort.huntMeals() {
        for meal in meals.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("keeping", meal.keeping().unwrap_or_default());
            let _ = row.insert("food", f64::from(meal.food()));
            hunt_meals.push(&row.to_variant());
        }
    }
    let _ = dict.insert("hunt_meals", &hunt_meals);
    // The band's spoilage per keeping class and the storage rungs it could hold (own bands only).
    let mut spoil_ahead = VarArray::new();
    if let Some(rows) = cohort.spoilAhead() {
        for spoil in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("keeping", spoil.keeping().unwrap_or_default());
            let _ = row.insert("food", f64::from(spoil.food()));
            spoil_ahead.push(&row.to_variant());
        }
    }
    let _ = dict.insert("spoil_ahead", &spoil_ahead);
    let mut storage_saves = VarArray::new();
    if let Some(rows) = cohort.storageSaves() {
        for save in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("rung", save.rung().unwrap_or_default());
            let _ = row.insert("keeping", save.keeping().unwrap_or_default());
            let _ = row.insert("food_saved", f64::from(save.foodSaved()));
            let _ = row.insert("lesson_known", save.lessonKnown());
            let _ = row.insert("declared", save.declared());
            let _ = row.insert("material_id", save.materialId().unwrap_or_default());
            let _ = row.insert("material_needed", f64::from(save.materialNeeded()));
            let _ = row.insert("material_on_hand", f64::from(save.materialOnHand()));
            let _ = row.insert("tile_kept", save.tileKept());
            let _ = row.insert("goods_saved", f64::from(save.goodsSaved()));
            let _ = row.insert("build_work", f64::from(save.buildWork()));
            let _ = row.insert("upkeep_work", f64::from(save.upkeepWork()));
            storage_saves.push(&row.to_variant());
        }
    }
    let _ = dict.insert("storage_saves", &storage_saves);
    let mut held_stores = VarArray::new();
    if let Some(rows) = cohort.heldStores() {
        for held in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("rung", held.rung().unwrap_or_default());
            let _ = row.insert("keeping", held.keeping().unwrap_or_default());
            let _ = row.insert("shelf_life_turns", f64::from(held.shelfLifeTurns()));
            held_stores.push(&row.to_variant());
        }
    }
    let _ = dict.insert("held_stores", &held_stores);
    // The chief's build proposal: zero or one row (own bands only).
    let mut chief_proposals = VarArray::new();
    if let Some(rows) = cohort.chiefProposals() {
        for proposal in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("build_key", proposal.buildKey().unwrap_or_default());
            let _ = row.insert("rung", proposal.rung().unwrap_or_default());
            let _ = row.insert("branch", proposal.branch().unwrap_or_default());
            let _ = row.insert("verb", proposal.verb().unwrap_or_default());
            let _ = row.insert("phrase", proposal.phrase().unwrap_or_default());
            let _ = row.insert("has_tile", proposal.hasTile());
            let _ = row.insert("tile_x", i64::from(proposal.tileX()));
            let _ = row.insert("tile_y", i64::from(proposal.tileY()));
            let _ = row.insert("reason", proposal.reason().unwrap_or_default());
            let _ = row.insert("food_saved", f64::from(proposal.foodSaved()));
            let _ = row.insert("idle", i64::from(proposal.idle()));
            let _ = row.insert("idle_turns", i64::from(proposal.idleTurns()));
            let _ = row.insert("escalation", i64::from(proposal.escalation()));
            let mut keep_raises = VarArray::new();
            if let Some(raises) = proposal.keepRaises() {
                for raise in raises.iter() {
                    let mut raise_row = VarDictionary::new();
                    let _ = raise_row.insert("material", raise.material().unwrap_or_default());
                    let _ = raise_row.insert("from", i64::from(raise.from()));
                    let _ = raise_row.insert("to", i64::from(raise.to()));
                    keep_raises.push(&raise_row.to_variant());
                }
            }
            let _ = row.insert("keep_raises", &keep_raises);
            let _ = row.insert("text", proposal.text().unwrap_or_default());
            let _ = row.insert("trigger", proposal.trigger().unwrap_or_default());
            let _ = row.insert("feedable", i64::from(proposal.feedable()));
            let _ = row.insert("mouths", i64::from(proposal.mouths()));
            chief_proposals.push(&row.to_variant());
        }
    }
    let _ = dict.insert("chief_proposals", &chief_proposals);
    if let Some(rows) = cohort.bandImprovements() {
        let _ = dict.insert(
            "band_improvements",
            &crate::dict::subsistence::band_improvements_to_array(rows),
        );
    }
    let _ = dict.insert(
        "storage_build_min_saved",
        f64::from(cohort.storageBuildMinSaved()),
    );
    let _ = dict.insert(
        "storehouse_build_min_saved",
        f64::from(cohort.storehouseBuildMinSaved()),
    );
    let mut open_stores = VarArray::new();
    if let Some(rows) = cohort.openStores() {
        for store in rows.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("x", store.x() as i64);
            let _ = row.insert("y", store.y() as i64);
            let _ = row.insert("branch", store.branch().unwrap_or_default());
            open_stores.push(&row.to_variant());
        }
    }
    let _ = dict.insert("open_stores", &open_stores);
    let _ = dict.insert("fetch_room", f64::from(cohort.fetchRoom()));
    let _ = dict.insert("generation", cohort.generation() as i64);
    let _ = dict.insert("faction", cohort.faction() as i64);
    let _ = dict.insert("turns_of_food", cohort.turnsOfFood() as f64);
    // Band food ledger (food/turn): total realized income across all worked sources and total
    // consumption across the cohort's population, summarized in the allocation panel's ledger footer.
    let _ = dict.insert("food_income", cohort.foodIncome() as f64);
    // NOTE: there is deliberately no band-level "steady income" key here. The Food line's income half
    // is summed CLIENT-side from the per-source `realized_yield` (see `Hud._band_food_income`), so the
    // headline provably equals the Gathered + Hunted rows beneath it rather than being a second,
    // independently-computed number that could drift from them. The cohort-level `foodIncomeAverage`
    // that briefly existed for this was redundant and is retired.
    let _ = dict.insert("food_consumption", cohort.foodConsumption() as f64);
    // THE LEDGER HAS NO PEN TERM. `penFeedUpkeep` is retired (off the wire): human food is
    // not animal feed, so a pen never touches the FOOD larder — it eats the grass its fenced
    // footprint grows plus the hay its keeper carries in, and what those two leave uncovered makes it
    // UNDERFED (`pen_fed_fraction` < 1) instead of billing the people. The identity is now
    //     larder_delta == food_income − food_consumption − food_spoiled
    //                     − food_left_behind + transfer_received − transfer_sent
    // (pinned sim-side by `integration_tests/tests/pen_food_ledger.rs`).
    // The band's FODDER store (Flora roster F3): hay this band has stockpiled to feed its pens, a second
    // larder distinct from the food larder above. Copied verbatim from `cohort.fodderStore()` — the
    // FODDER `LocalStore` value in fodder/grass units (`fodder_per_biomass × biomass` scale, ~25× the
    // food scale, no conversion), consistent with `fodder_draw`, which is the per-pen draw OUT of this
    // store and is in the same fodder units. A pen or tamed herd draws from this each turn
    // (`HerdTelemetryState.fodderDraw`) to cover feed its own footprint's pasture could not.
    // 0 for a forager band with no fodder economy.
    let _ = dict.insert("fodder_store", cohort.fodderStore() as f64);
    // THE BAND'S HAY LEDGER — the fodder twins of `food_income` / `food_consumption` / `turns_of_food`,
    // in FODDER units per turn against the `fodder_store` above. A pen eats grass and hay and never the
    // people's food, so the hay bill is its OWN ledger and appears in no food term.
    //   `fodder_need`     = the hay this band's pens are SHORT per turn, summed over every pen it keeps
    //                       (each pen's own share is the gap its fenced footprint leaves, which the sim
    //                       computes but does NOT publish per pen — the herd row carries only
    //                       `pen_fodder_shortfall`, that same gap less the hay actually drawn, so this
    //                       total is NOT a sum of anything on the herd rows). THE GAP, not the gross
    //                       demand — pasture is free, hay is farmed. 0 for a band keeping no pens and
    //                       for herds their range covers.
    //                       **THE SIM SUMS IT AND THE CLIENT MUST NOT**: herd rows are fog-filtered, so
    //                       a pen out of sight would drop out of a client-side total the band still
    //                       owes — the same mistake the retired `pen_feed_upkeep` was minted to avoid.
    //   `fodder_income`   = what this band's fodder Fields actually HARVESTED this turn. The RAW
    //                       harvest of the Fields.
    //                       Rendered against `fodder_need` as "need 6.0/turn · growing 5.0/turn".
    //   `turns_of_fodder` = turns until `fodder_store` empties at `fodder_need − fodder_income`. THE
    //                       SAME IDIOM AS `turns_of_food`, off the same sim function, **INCLUDING ITS
    //                       999 NO-DRAIN SENTINEL** — read it as infinity through
    //                       `BandFoodStatus.is_limited` / `DetailFormat.food_turns_text` exactly as the
    //                       food runway is. One idea, one spelling: no second constant and no second
    //                       branch for "turns of buffer left".
    let _ = dict.insert("fodder_need", cohort.fodderNeed() as f64);
    let _ = dict.insert("fodder_income", cohort.fodderIncome() as f64);
    let _ = dict.insert("turns_of_fodder", cohort.turnsOfFodder() as f64);
    // THE BAND'S STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) — the material twin
    // of the two larder ledgers above, per good. A pen frays its fence every turn it stands; a road
    // washes out. Work was never the whole price.
    //   `material_upkeep_need`   = the SUMMED per-turn rate this band's improvements demand, across
    //                              both webs. It is the ALARM, and it is published whether or not the
    //                              band can pay it — `fodder_need`'s own rule.
    //   `material_upkeep_income` = the rate the same goods ARRIVE at: what this band's own sources
    //                              credited this turn plus what its bench finished. **A RATE, NOT A
    //                              TRAILING AVERAGE AND NOT AN EMA**, the shape `fodder_income`
    //                              above carries.
    //   `material_store`         = what the band holds right now, summed over its batches. A STOCK,
    //                              so a client reads it AGAINST the two rates rather than adding it
    //                              to them; `material_batches` below carries the per-rating
    //                              breakdown and this is the total the bill is judged against.
    //
    // **THE SIM SUMS IT AND THE CLIENT MUST NOT** — `fodder_need`'s rule one account over, and
    // load-bearing for the same reason: herd rows are fog-filtered, so a client-side total silently
    // drops a pen out of sight that the band still owes for.
    //
    // Three lists of `{ material_id, amount }`, on the `MaterialPayoff` rules every such list on this
    // wire follows: **NEVER SUMMED ACROSS GOODS, EMPTY MEANS "NO ROW" AND NEVER ZERO**, key always
    // present so "no bill" and "a bill of nothing" stay one answer rather than two.
    let _ = dict.insert(
        "material_upkeep_need",
        &crate::dict::subsistence::material_payoffs_to_array(cohort.materialUpkeepNeed()),
    );
    let _ = dict.insert(
        "material_upkeep_income",
        &crate::dict::subsistence::material_payoffs_to_array(cohort.materialUpkeepIncome()),
    );
    let _ = dict.insert(
        "material_store",
        &crate::dict::subsistence::material_payoffs_to_array(cohort.materialStore()),
    );
    // **`material_store_panels_build` / `material_store_panels_upkeep`** = what the band holds of each
    // material a rung COUNTS BY QUALITY, in standard panels (the currency its wants are stated in),
    // counted on the build axis and on the upkeep axis. Same row shape as `material_store`; rows only
    // for counted materials (the pen's hurdles), so a want is read against the panels row when one
    // exists for the material and `material_store` otherwise.
    let _ = dict.insert(
        "material_store_panels_build",
        &crate::dict::subsistence::material_payoffs_to_array(cohort.materialStorePanelsBuild()),
    );
    let _ = dict.insert(
        "material_store_panels_upkeep",
        &crate::dict::subsistence::material_payoffs_to_array(cohort.materialStorePanelsUpkeep()),
    );
    // **THE BAND'S KEEP-ON-HAND ORDERS, ONE PER MINED MATERIAL** (#874). A mined material (stone) is
    // not crewed by hand: the band holds a target stock and the sim picks the site and staffs the
    // dig to it. `{ material, target, priority, draw, has_site, site_x, site_y }` -- `target` `0` is
    // "None" (no order), `priority` the LOWERCASE WORD (never the wire ordinal, see `bench_priority`
    // below), `draw` the per-turn upkeep + road + build draw the sheet quotes. ON HAND is not here:
    // it is this dict's `material_store`. The dig row itself rides `labor_assignments` as an
    // ordinary `extract` row. Listed for every mined material the faction has found rock of or holds
    // a nonzero target for; the key is always present.
    let mut band_orders = VarArray::new();
    if let Some(rows) = cohort.bandOrders() {
        for row in rows.iter() {
            let mut entry = VarDictionary::new();
            let _ = entry.insert("kind", row.kind().unwrap_or(""));
            let _ = entry.insert("target", i64::from(row.target()));
            let _ = entry.insert(
                "priority",
                match row.priority() {
                    fb::SourcePriority::High => "high",
                    fb::SourcePriority::Low => "low",
                    _ => "normal",
                },
            );
            let _ = entry.insert("chief_owned", row.chiefOwned());
            let _ = entry.insert("draw", f64::from(row.draw()));
            let _ = entry.insert("on_hand", f64::from(row.onHand()));
            let _ = entry.insert("has_site", row.hasSite());
            let _ = entry.insert("site_x", i64::from(row.siteX()));
            let _ = entry.insert("site_y", i64::from(row.siteY()));
            let _ = entry.insert("has_consumers", row.hasConsumers());
            let _ = entry.insert("hold_heads", i64::from(row.holdHeads()));
            let _ = entry.insert("hold_wanted", i64::from(row.holdWanted()));
            let _ = entry.insert("refill_heads", i64::from(row.refillHeads()));
            let _ = entry.insert("refill_wanted", i64::from(row.refillWanted()));
            let _ = entry.insert("take", f64::from(row.take()));
            let _ = entry.insert("sustainable", f64::from(row.sustainable()));
            // What holds the refill up: "" / "land" / "kit" / "hands" (`BandOrderState.limit`).
            let _ = entry.insert("limit", row.limit().unwrap_or_default());
            let _ = entry.insert("limit_item", row.limitItem().unwrap_or_default());
            let _ = entry.insert("land_gives", f64::from(row.landGives()));
            // Units of `limit_item` missing across the order's rows when `limit` is "kit".
            let _ = entry.insert("limit_count", i64::from(row.limitCount()));
            band_orders.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("band_orders", &band_orders);
    // LOGISTICS (L1, #1075), own bands only. `store_rows`: one row per good the band holds or wants,
    // forecast (`StoreRowState`); `open_asks`: a leader band's asks the pass could not fill.
    let mut store_rows = VarArray::new();
    if let Some(rows) = cohort.storeRows() {
        for row in rows.iter() {
            let mut entry = VarDictionary::new();
            let _ = entry.insert("good", row.good().unwrap_or(""));
            let _ = entry.insert("group", row.group().unwrap_or(""));
            let _ = entry.insert("stock", f64::from(row.stock()));
            let _ = entry.insert("use", f64::from(row.usePerTurn()));
            let _ = entry.insert("net", f64::from(row.net()));
            let _ = entry.insert("forecast", f64::from(row.forecast()));
            let _ = entry.insert("runout", f64::from(row.runout()));
            let _ = entry.insert("goal", f64::from(row.goal()));
            let _ = entry.insert("goal_turns", row.goalTurns());
            let _ = entry.insert("goal_value", i64::from(row.goalValue()));
            let _ = entry.insert("hands", f64::from(row.hands()));
            let _ = entry.insert("short", i64::from(row.short()));
            let _ = entry.insert("status", i64::from(row.status()));
            let _ = entry.insert("urgency", i64::from(row.urgency()));
            let _ = entry.insert("give_hungry", i64::from(row.giveHungry()));
            let _ = entry.insert("give_slipping", i64::from(row.giveSlipping()));
            let _ = entry.insert("give_routine", i64::from(row.giveRoutine()));
            let _ = entry.insert("people_without", f64::from(row.peopleWithout()));
            // MATERIAL units lined-up orders and builds will still draw; units a neighbour's bench is
            // making for this band and that maker's durable band id (0 / 0 = nobody).
            let _ = entry.insert("committed", f64::from(row.committed()));
            let _ = entry.insert("making", i64::from(row.making()));
            let _ = entry.insert("maker_band", row.makerBand() as i64);
            // Units the viewer's own queued moves will bring this band / take from it when the
            // turn resolves; `short`, `status` and `give_*` above stay gross, the client nets them.
            let _ = entry.insert("coming", i64::from(row.coming()));
            let _ = entry.insert("leaving", i64::from(row.leaving()));
            // The shortage with the band's own bench left out (`short` is net of what that bench
            // finishes in the horizon); never below `short`.
            let _ = entry.insert("short_before_bench", i64::from(row.shortBeforeBench()));
            // What makes and what uses the good each turn, by source (`[{source, amount}]`).
            let _ = entry.insert("made", &good_flows_to_array(row.made()));
            let _ = entry.insert("used", &good_flows_to_array(row.used()));
            // Spare goods under a goods store's roof / lying in the open (#1077).
            let _ = entry.insert("sheltered", f64::from(row.sheltered()));
            let _ = entry.insert("open", f64::from(row.open()));
            // What the open stores this band may fetch from hold of the good (#1077).
            let _ = entry.insert("in_stores", f64::from(row.inStores()));
            store_rows.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("store_rows", &store_rows);
    let mut open_asks = VarArray::new();
    if let Some(rows) = cohort.openAsks() {
        for row in rows.iter() {
            let mut entry = VarDictionary::new();
            let _ = entry.insert("good", row.good().unwrap_or(""));
            let _ = entry.insert("want", i64::from(row.want()));
            let _ = entry.insert("urgency", i64::from(row.urgency()));
            let _ = entry.insert("runout", f64::from(row.runout()));
            let _ = entry.insert("snoozed_until", row.snoozedUntil());
            open_asks.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("open_asks", &open_asks);
    //   transfer_received / transfer_sent — FOOD THAT CROSSED BETWEEN BANDS (arc #527), the last two
    //                  terms of the ledger identity
    //                    larder_delta == food_income − food_consumption
    //                                    − food_spoiled − food_left_behind
    //                                    + transfer_received − transfer_sent
    //                  Food moving from one larder to another passes through NEITHER income (what
    //                  THIS band's workers produced) nor consumption (what its people ate) — the
    //                  same hole the loss terms were minted for. TWO NAMED
    //                  MAGNITUDES, never one signed net: a band that both sends and receives in a
    //                  window is doing something, and a net would render that as nothing happening.
    //                  **NOT trade-only** — `balance_supply_networks` has pooled food between
    //                  neighbouring larders every turn since turn one, so any two co-networked bands
    //                  move these. FOOD ONLY: materials cross too and there is deliberately no
    //                  materials identity (the batch store IS a material's account).
    //                  **THE LEDGER'S PAIR, AND NOT THE PANEL'S** — see the per-turn twins below.
    let _ = dict.insert("transfer_received", cohort.transferReceived() as f64);
    let _ = dict.insert("transfer_sent", cohort.transferSent() as f64);
    //   transfer_received_turn / transfer_sent_turn — THE SAME TWO FACTS, TAKEN PER TURN, and the
    //                  pair a READOUT renders. The accumulating pair above is cleared as soon as the
    //                  turn's capture reads it, and the sim re-captures after every dispatched
    //                  command (`snapshot::recapture_snapshot_in_place`), so on any command-refreshed
    //                  frame it reads 0 — blanking a row it had just shown. These are per-turn state
    //                  on the cohort, re-read unchanged by a recapture, and equal to the pair above
    //                  on the turn's own frame by construction. Both pairs ship because they answer
    //                  different questions: the accumulating one closes the larder identity between
    //                  two TURN frames, this one says what crossed on the turn.
    let _ = dict.insert(
        "transfer_received_turn",
        cohort.transferReceivedTurn() as f64,
    );
    let _ = dict.insert("transfer_sent_turn", cohort.transferSentTurn() as f64);
    //   THE SAME TWO FACTS SPLIT BY WHAT CARRIED THE GOODS (issue #548), for BOTH larders. The pair
    //                  above says THAT food crossed and never what moved it, and the two mechanisms
    //                  are the part a player can act on: `local` is the automatic proximity pooling
    //                  of a supply network (plus a fission dowry) — bands standing together, nothing
    //                  travelled — while `route` is an expedition PARTY carrying it. The party is the
    //                  vehicle whatever its errand, so a hunt's homecoming is `route` and not a third
    //                  kind. **THE TWO ARE EXHAUSTIVE**: local + route == the pair above in each
    //                  direction, by construction, so a readout may render both rows and trust that
    //                  nothing is missing between them.
    //
    //                  **ALL EIGHT ARE PER-TURN and there are deliberately no accumulating twins.**
    //                  The sim copies them onto the cohort just before the turn's capture and never
    //                  clears them, so the after-every-command recapture republishes them intact —
    //                  the #517 defect, not to be reintroduced under a finer name. The larder
    //                  identity stays closed by `transfer_received` / `transfer_sent`, unchanged.
    //
    //                  **NETTED NOWHERE HERE.** Four received/sent pairs ship as four pairs; the
    //                  readout (`DisclosureController._link_transfer_lines` /
    //                  `fodder_breakdown_lines`) decides to net each kind into one signed row.
    let _ = dict.insert(
        "transfer_local_received_turn",
        cohort.transferLocalReceivedTurn() as f64,
    );
    let _ = dict.insert(
        "transfer_local_sent_turn",
        cohort.transferLocalSentTurn() as f64,
    );
    let _ = dict.insert(
        "transfer_route_received_turn",
        cohort.transferRouteReceivedTurn() as f64,
    );
    let _ = dict.insert(
        "transfer_route_sent_turn",
        cohort.transferRouteSentTurn() as f64,
    );
    //                  The hay four, in FODDER units against `fodder_store`. Separate keys rather
    //                  than a shared set: hay and grain cross the same links on the same turn in
    //                  different amounts, so an account reading the other's figure would be
    //                  plausible on every frame. **ONLY THE LOCAL PAIR IS A RATE** — two camps within
    //                  reach pool every turn, which is why `turns_of_fodder` (and
    //                  `DetailFormat.band_net_fodder`, which must stay on that same basis) counts the
    //                  local net in; a shipment lands once, and annualising it is the mistake arc
    //                  #527 refused. The route arm reads 0 today because a shipment's manifest takes
    //                  only food and materials — a fact about shipments, not about hay.
    let _ = dict.insert(
        "fodder_transfer_local_received_turn",
        cohort.fodderTransferLocalReceivedTurn() as f64,
    );
    let _ = dict.insert(
        "fodder_transfer_local_sent_turn",
        cohort.fodderTransferLocalSentTurn() as f64,
    );
    let _ = dict.insert(
        "fodder_transfer_route_received_turn",
        cohort.fodderTransferRouteReceivedTurn() as f64,
    );
    let _ = dict.insert(
        "fodder_transfer_route_sent_turn",
        cohort.fodderTransferRouteSentTurn() as f64,
    );
    // **HOW THIS BAND SPLITS A MAINTENANCE POOL IT CANNOT STRETCH** — `"spread"` or `"priority"`
    // (`docs/plan_standing_upkeep.md` §2.5), the token `upkeep_mode` takes, decoded so a panel can
    // show the mode the band is on rather than guessing at the default.
    let _ = dict.insert(
        "upkeep_fund_mode",
        cohort.upkeepFundMode().unwrap_or_default(),
    );
    // --- THE MINIMAL TOE (`docs/plan_hunt_through_combat.md` 4.8) ---------------------------------
    // The band's THREE consumable kits and the tiers they resolve to. **All six shipped on the wire
    // with NO consumer here**, which is this crate's most-repeated bug and the third time this arc
    // has reproduced it — so they are decoded beside the previous newest slot, and
    // the golden now carries all six.
    //
    // ONE KIT, ONE JOB. Spears raise `hunter_attack`, a SLED raises the HUNT's carry, BASKETS raise
    // the FORAGE web's. The two carry tiers are NOT two readings of one number — a band can be out
    // of baskets with its sled untouched — and a readout that renders one on the other's row is the
    // exact defect slice 5 corrected.
    //
    // Remaining condition on the equipment.json 0-100 scale; `0` = DRY, and a dry kit steps its role
    // down to the unequipped tier and STAYS there (no replenishment path exists yet). **Performance
    // is FLAT until expiry**, so no client readout may scale anything by what is left here.
    //
    // **ONE ROW PER ITEM, driven by the server's config** — the three fixed
    // `hunting`/`sled`/`basket` floats this replaced are off the wire. Render whatever rows
    // arrive rather than looking for known ids: the item table is config, so the trapping kit's
    // `traps` (and the next item after it) appears here with no client change.
    let mut kit_item_conditions = VarArray::new();
    if let Some(conditions) = cohort.kitItemConditions() {
        for condition in conditions.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("item_id", condition.itemId().unwrap_or_default());
            let _ = row.insert("remaining", condition.remaining() as f64);
            // **`remaining == 0` IS NOT "DRY". IT IS "OWNS NONE".** The count slice inverted the
            // field above: a batch that runs out of units is REMOVED, so a worn-out item and one the
            // band never had both read `remaining 0`, and only `EquipmentBatchState.life` ("Worn
            // out" vs "Never made") tells them apart. This is the explicit ownership statement, so
            // no readout ever has to infer it — `count > 0` means the band holds units, and
            // `remaining` is then the life left on the unit in hand.
            let _ = row.insert("count", condition.count() as i64);
            // **A UNIT ARMS A PERSON, SO OWNING ONE IS NOT ARMING THE BAND.** `count` is UNITS,
            // this is PEOPLE reached — and the two differ whenever the band is short of an item or
            // holds the spawn's reserve above its head count. The sim resolves it through the same
            // `coverage` seam the take runs through; a client CANNOT compute it, because
            // `workers_per_unit` and which job is staffed are both sim-side.
            //
            // Quoted at the job whose kit carries the item (spears/sled at the hunt row, baskets at
            // the forage default, clubs at the warrior one), so a `0` here is THREE sentences —
            // nobody staffed, the band owns none, or no quoted kit carries it — and `count` beside
            // it is what separates them. A float, because a forecast counts workers in fractions.
            let _ = row.insert("workers_holding", condition.workersHolding() as f64);
            // **ITS DENOMINATOR, AND THE TWO ARE ONE SENTENCE** — *"workers_holding of
            // workers_on_quoted_job"*. The head count of the job this row is quoted at, resolved off
            // the SAME coverage the numerator came from, so the pair can never describe two
            // different jobs. Without it only the hunt was renderable (`Σ hunt_crews.workers` being
            // the only job head count on the wire), so a spears shortfall could be stated and a
            // basket's, club's or wayfinding's could not.
            //
            // **TWO ZEROS A READER MUST NOT CONFUSE**, and nothing may divide by this without
            // guarding it: `0` here means NOBODY IS STAFFED on that job — `0 of 0`, not a warning,
            // because a band with no gatherers needed no basket — while a POSITIVE denominator with
            // `workers_holding == 0` is the real shortfall, every worker on a staffed job at the
            // unequipped tier.
            let _ = row.insert(
                "workers_on_quoted_job",
                condition.workersOnQuotedJob() as f64,
            );
            kit_item_conditions.push(&row.to_variant());
        }
    }
    let _ = dict.insert("kit_item_conditions", &kit_item_conditions);
    // **HOW THIS BAND'S GEAR DIVIDES ITS HUNT WORKERS** (issue #520). `hunter_attack` below is ONE
    // number per band and, for a partly-equipped party, it is the BEST-equipped answer for
    // everybody — wrong in the reassuring direction, because `max(0, attack − defense)` decides
    // whether a species can be taken AT ALL. Ten spears among seventeen hunters take a Red Deer
    // with ten of them and with none of the other seven, and one tier cannot say that.
    //
    // One row per run of workers holding identical gear, best-equipped FIRST, `Σ workers` = the
    // band's hunt head count (an in-flight party's own workers). **Never empty**: a uniformly
    // equipped band publishes exactly ONE row, so no reader has to tell "no crews" from "one crew
    // holding nothing", and a band with nobody on the hunt job publishes one row at `workers 0`.
    //
    // **THE SIM'S ANSWER, never an input to a client-side derivation.** Each row's `hunter_attack`
    // is that run's own FLAT tier — the same rule `kit_tiers` states, one level down.
    let mut hunt_crews = VarArray::new();
    if let Some(crews) = cohort.huntCrews() {
        for crew in crews.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("workers", crew.workers() as f64);
            let _ = row.insert("hunter_attack", crew.hunterAttack() as f64);
            let item_ids = crew
                .itemIds()
                .map(crate::dict::strings_to_variant_array)
                .unwrap_or_default();
            let _ = row.insert("item_ids", &item_ids);
            hunt_crews.push(&row.to_variant());
        }
    }
    let _ = dict.insert("hunt_crews", &hunt_crews);
    // **WHAT EVERY OFFERED KIT WOULD GRANT *THIS* BAND, RIGHT NOW** — one row per roster kit,
    // resolved against this band's LIVE wear. It is the sim's ANSWER, not an input to a client-side
    // derivation: stepping a fresh tier down needs to know which ITEM supplies which AXIS, that
    // mapping is per kit (`big_game` gets attack from `spears`, `trapping` from `traps`), and no rule
    // over `KitOption.itemIds` recovers it. The client guessed `attack → spears` and repriced a band
    // with fresh traps and dry spears to the bare hand under `trapping`.
    //
    // **BOTH MASS BOUNDS RIDE PER BAND TOO**, and that is not symmetry for its own sake: a spent item
    // contributes no bound either, so a kit whose mass-bounded weapon has run dry has NO size window
    // rather than its fresh one. `KitOption`'s bounds are the fresh-kit reference only.
    let mut kit_tiers = VarArray::new();
    if let Some(tiers) = cohort.kitTiers() {
        for row in tiers.iter() {
            let mut entry = VarDictionary::new();
            let _ = entry.insert("kit_id", row.kitId().unwrap_or_default());
            let _ = entry.insert("attack", row.attack() as f64);
            let _ = entry.insert(
                "hunt_carry_per_worker_biomass",
                row.huntCarryPerWorkerBiomass() as f64,
            );
            let _ = entry.insert(
                "forage_carry_per_worker_biomass",
                row.forageCarryPerWorkerBiomass() as f64,
            );
            // **THE COVERAGE PAIR, PER AXIS — the terms that stop a TIER being applied to people who
            // do not hold the gear.** A carry tier is per EQUIPPED worker and steps at the FIRST
            // unit, so `forageCarryPerWorkerBiomass` reads 8.0 for a band holding one basket and 8.0
            // for a band holding nine; a consumer with no coverage term priced nine gatherers at the
            // basket rate off a single basket. Coverage arms a PREFIX of the party and the rest work
            // bare:
            //
            //   carry(w) = w * bare + min(w, saturating_crew) * (equipped - bare)
            //
            // `0` on a saturating crew means nothing live in the kit lifts that axis, and the form
            // is self-correcting there — the bonus is multiplied by a zero crew and every worker
            // reads the bare rate.
            //
            // ⛔ **THE BARE RATE IS NOT A `labor_config` LEVER'S VALUE** (forage's
            // `per_worker_biomass_capacity`, hunt's porter lift). It equals it only while no item
            // declares an unequipped side for the axis, which is a property of today's item table
            // rather than of the model. Read the published field.
            let _ = entry.insert(
                "hunt_carry_bare_per_worker_biomass",
                row.huntCarryBarePerWorkerBiomass() as f64,
            );
            let _ = entry.insert(
                "forage_carry_bare_per_worker_biomass",
                row.forageCarryBarePerWorkerBiomass() as f64,
            );
            let _ = entry.insert(
                "hunt_carry_saturating_crew",
                row.huntCarrySaturatingCrew() as i64,
            );
            let _ = entry.insert(
                "forage_carry_saturating_crew",
                row.forageCarrySaturatingCrew() as i64,
            );
            let _ = entry.insert("attack_min_body_mass", row.attackMinBodyMass() as f64);
            let _ = entry.insert("attack_max_body_mass", row.attackMaxBodyMass() as f64);
            let _ = entry.insert("dispersion", row.dispersion() as f64);
            let _ = entry.insert("exposure", row.exposure() as f64);
            // **THE VANTAGE RIDES PER KIT TOO.** It was absent from this row until the wire
            // carried it, so a reader fell back to the ROSTER's FRESH tier — a Scout card quoting 2
            // tiles of sight against a reveal at 1. The band's flat `scout_vantage_range` below
            // answers a DIFFERENT question (this band at its JOB DEFAULT); this answers for the kit
            // under the cursor.
            //
            // A `pen_carry_per_worker_biomass` rode here and is GONE (issue #543): a pen is
            // collected on `hunt_carry_per_worker_biomass` above, because carry is decided by the
            // people and their gear and never by what they are standing on.
            let _ = entry.insert("scout_vantage_range", row.scoutVantageRange() as f64);
            // **THE BUILD AXIS AT THIS BAND'S LIVE WEAR, IN WORK UNITS** — the EXTRA work one
            // equipped worker DELIVERS per turn (neutral `0`; the crook's and the hoes' `plain`
            // tiers each declare 0.5, so an equipped builder banks `1.0 + 0.5 = 1.5` where a bare
            // one banks `1.0` — the hoes' second tier, `flint`, declares 0.7 instead, which is what
            // makes naming the TIER load-bearing here), so spent gear steps back to neutral here the
            // way every other axis does.
            //
            // ⛔ **AN ADDEND, NOT A DISCOUNT.** This read *"what one equipped worker takes off an
            // improvement's cost"* with the retired subtraction's **8.5** beside it. **A job's work
            // requirement NEVER changes** — a 50-work Cultivate costs 50 work geared and bare — so
            // nothing subtracts this and nothing divides by it. The old number could not carry across
            // because the two readings are different quantities in different units: read as an
            // addend, `8.5` would be a worker delivering nine and a half times a bare one.
            // `core_sim/src/data/equipment.json`'s `_comment_durability` owns the `8.5 → 0.5` round
            // trip. `buildRate` is
            // retired and frozen at its neutral `1` on the wire, so it is no longer decoded: a
            // reader kept on it would quote a capability the kit no longer advertises.
            let _ = entry.insert("build_work_per_worker", row.buildWorkPerWorker() as f64);
            // …and **HOW MANY WORKERS THIS KIT CAN ACTUALLY EQUIP for one**, out of what this band
            // holds — the head count at or above which extra hands take no further work off a job
            // (`0` = nothing live that helps, which is every row but the handling gear's today).
            //
            // **THE TWO TOGETHER ARE THE GEAR TERM, and it is a CLOSED FORM because they ride HERE**:
            // `gear(w) = min(w, this) × build_work_per_worker`, evaluated against a crew the player
            // is PROPOSING and against the kit the picker is OFFERING. Both facts behind it — the
            // units held and each unit's reach — belong to the band's ledger, not to any worked
            // source, so a rung nobody has started still has a quote and swapping kits re-prices the
            // whole estimate. The source rows carry `build_work_from_gear`, the RESOLVED contribution
            // for the crew that worked them this turn, which answers a different question and cannot
            // move under a stepper.
            let _ = entry.insert(
                "build_work_saturating_crew",
                row.buildWorkSaturatingCrew() as i64,
            );
            // …and **WHICH WEB THE TWO ABOVE ARE FOR**, at this band's live wear: `"plant"` |
            // `"animal"`, `""` for a kit holding no live build tool. The three fields are one
            // reading — a kit's contribution to a build is real and simply not real HERE when the
            // branch disagrees — which is what lets a picker grey `tillage` in front of a `Tame` and
            // what stops a compose sheet quoting the crook's 0.5 against a Cultivate. (`hurdles` was
            // the item that used to declare the animal side; it is a MATERIAL since §4.9 item 12 and
            // the kit item is the **crook**.)
            let _ = entry.insert(
                "build_work_branch",
                row.buildWorkBranch().unwrap_or_default(),
            );
            // …and **WHICH RUNG OF THAT WEB**, `""` where the tool serves every rung on its branch,
            // which is every kit but the two road tools. The reading is three fields now, not two: a
            // stone-dressing tool is worth its offset on a `pave` and EXACTLY NOTHING on the `grade`
            // beneath it, so `build_gear` reading the worth and the branch alone would quote the
            // paving kit's uplift on a road being graded. `KitRoster.kit_serves_build` holds the
            // three arms, and its third — a caller that cannot name the rung is quoted NOTHING — is
            // the one that fails silently and generously if it is got backwards.
            let _ = entry.insert("build_work_rung", row.buildWorkRung().unwrap_or_default());
            kit_tiers.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("kit_tiers", &kit_tiers);
    // The RESOLVED tiers, so the client renders this band's real numbers instead of re-deriving them
    // from the durabilities plus a config it does not have. `hunter_attack` is the term the combat
    // gate `max(0, attack − defense)` compares against `HerdTelemetryState.defense`.
    //
    // **IT IS THE BEST-EQUIPPED CREW'S TIER, NOT THE WHOLE BAND'S** — the sim reads it off
    // `hunt_crews[0]`, so anything rendering it as if it spoke for everybody states the reassuring
    // half of a split party. `hunt_crews` above is the rest of the answer.
    let _ = dict.insert("hunter_attack", cohort.hunterAttack() as f64);
    let _ = dict.insert(
        "hunt_carry_per_worker_biomass",
        cohort.huntCarryPerWorkerBiomass() as f64,
    );
    let _ = dict.insert(
        "forage_carry_per_worker_biomass",
        cohort.forageCarryPerWorkerBiomass() as f64,
    );
    // The tiers the EXPANDED ROSTER added — wayfinding gear and clubs — each published per band for
    // the first time here. Same shape and the same cliff as the three above: `scout_vantage_range`
    // is how far each posted vantage SEES (how far they are posted is not a kit axis);
    // `warrior_attack` is the defending contingent's own `attack` and is NOT `hunter_attack` — a
    // band fights raids with clubs and hunts with spears, so the two are different numbers on the
    // same band.
    //
    // A `pen_carry_per_worker_biomass` rode here and is GONE (issue #543): a pen keeper's rate IS
    // `hunt_carry_per_worker_biomass` above.
    let _ = dict.insert("scout_vantage_range", cohort.scoutVantageRange() as f64);
    let _ = dict.insert("warrior_attack", cohort.warriorAttack() as f64);
    // **THE KIT THE HUNT TIERS ABOVE ARE RESOLVED THROUGH**. For an
    // IN-FLIGHT PARTY it is the kit it was SENT OUT WITH, decided at launch and carried for the
    // party's whole life — the drawer's answer to "what did I send them with?", and the tier the
    // party really fights and hauls at, every tier on the row included. For a RESIDENT BAND it is
    // the HUNT JOB'S DEFAULT, because a band has one kit per assignment and this row is per cohort;
    // the per-crew truth is the labor assignment's own `kit_id` beside that row's yields.
    //
    // **On a resident band it answers for the HUNT tiers only** — `hunter_attack` and
    // `hunt_carry_per_worker_biomass` (which a pen is worked on too, a pen being a Hunt row).
    // `forage_carry_per_worker_biomass`, `scout_vantage_range` and `warrior_attack` each
    // resolve through their OWN job's default, which rides the wire as
    // `default_forage_kit_id` / `default_scout_kit_id` / `default_warrior_kit_id`. Rendering any of
    // those three against this id quotes the wrong kit's tier.
    //
    // Never empty on the wire.
    let _ = dict.insert("kit_id", cohort.kitId().unwrap_or(""));
    // Data-driven settlement stage (id/label/icon are opaque pass-through strings resolved
    // by the sim from `settlement_stage_config.json`). Missing/pre-stage snapshots yield
    // `None` → empty strings, which the client renders as a neutral non-circular fallback
    // marker (ownership is on the banner, no disc).
    let settlement_stage = cohort.settlementStage();
    let _ = dict.insert(
        "settlement_stage_id",
        settlement_stage.and_then(|s| s.id()).unwrap_or(""),
    );
    let _ = dict.insert(
        "settlement_stage_label",
        settlement_stage.and_then(|s| s.label()).unwrap_or(""),
    );
    let _ = dict.insert(
        "settlement_stage_icon",
        settlement_stage.and_then(|s| s.icon()).unwrap_or(""),
    );
    // The stage of the TRIBE this band belongs to (#176), the same `{id,label,icon}` view; empty in no
    // tribe, for a foreign band and for a party. The client shows it instead of the band's own.
    let tribe_stage = cohort.tribeSettlementStage();
    let _ = dict.insert(
        "tribe_settlement_stage_id",
        tribe_stage.and_then(|s| s.id()).unwrap_or(""),
    );
    let _ = dict.insert(
        "tribe_settlement_stage_label",
        tribe_stage.and_then(|s| s.label()).unwrap_or(""),
    );
    let _ = dict.insert(
        "tribe_settlement_stage_icon",
        tribe_stage.and_then(|s| s.icon()).unwrap_or(""),
    );
    if let Some(activity) = cohort.activity() {
        let _ = dict.insert("activity", activity);
    }
    // `huntMode` is RETIRED (docs/plan_harvest_floor.md): it named the largest Hunt assignment's
    // stance, and pressure is a per-source FLOOR now — read `labor_assignments[..]["floor"]`. One
    // band-wide string cannot summarise a continuous per-source dial.
    let _ = dict.insert("supply_network_id", cohort.supplyNetworkId() as i64);
    if let Some(stores) = cohort.stores() {
        let mut stores_dict = VarDictionary::new();
        for store in stores {
            if let Some(item) = store.item() {
                let _ = stores_dict.insert(item, fixed64_to_f64(store.quantity()));
            }
        }
        let _ = dict.insert("stores", &stores_dict);
    }

    if let Some(fragments) = cohort.knowledgeFragments() {
        let mut array = VarArray::new();
        for fragment in fragments {
            let dict = fragment_to_dict(fragment);
            array.push(&dict.to_variant());
        }
        let _ = dict.insert("knowledge_fragments", &array);
    }

    // Early-Game Labor (slice 3b): the band's source-centric labor allocation. Each entry is a
    // staffed Forage tile / Hunt herd / Scout / Warrior demand. `harvestTask`/`scoutTask` are now
    // always null server-side and no longer decoded.
    // Always insert `labor_assignments` (empty array when the vector is absent) so the client
    // sees a stable band-dict shape regardless of whether the server serialized an empty vector.
    let mut array = VarArray::new();
    if let Some(assignments) = cohort.laborAssignments() {
        for assignment in assignments {
            let mut entry = VarDictionary::new();
            if let Some(kind) = assignment.kind() {
                let _ = entry.insert("kind", kind);
            }
            // **THE ONE CREW THIS ROW CARRIES** — the hands on the **take**.
            //
            // **`improvement_workers` and `maintain_workers` ARE BOTH GONE**: the build and the
            // keeping left the tile (`docs/plan_standing_upkeep.md` §2.5). Each is a band-level
            // standing role now and arrives as its own row of this very list, with
            // `kind == "builders"` / `"roadwork"` and its hands in `workers`. The site's keeping is
            // its own take crew's (`docs/plan_site_crews.md`), stated on the source row.
            // Neither field is on the wire, so this reader inserts no key — a client that read one
            // would be showing
            // a per-source crew the sim has stopped having.
            let _ = entry.insert("workers", assignment.workers() as i64);
            let _ = entry.insert("target_x", assignment.targetX() as i64);
            let _ = entry.insert("target_y", assignment.targetY() as i64);
            // Per-source food yield (food/turn): `actual_yield` is this turn's realized take, headlined
            // on the allocation row; `sustainable_yield` is the renewable-without-depletion ceiling,
            // surfaced in the row tooltip and used to flag overhunting (actual > sustainable). Forage
            // is renewable, so its two values match; only depletable herds diverge.
            let _ = entry.insert("actual_yield", assignment.actualYield() as f64);
            let _ = entry.insert("sustainable_yield", assignment.sustainableYield() as f64);
            // The part of the take that killed nothing (milk and eggs), paid with no hands on the row.
            let _ = entry.insert("standing_yield", assignment.standingYield() as f64);
            // **THE BAND THE TWO SCALARS ABOVE SIT IN THE MIDDLE OF** (§6.4). `actual_yield` is the
            // take's EXPECTATION over the retreat seed; the take the sim pays lies inside
            // [low, high], and where nothing is stochastic the distribution is degenerate and
            // low == actual == high BIT-FOR-BIT. That is the shipped case today (wariness 0,
            // hit_chance 1.0 across the roster), so a reader must render ONE number when the bounds
            // agree and a range only when they differ — slice 7 authors wariness and the same
            // readout turns on with no further change here.
            //
            // Undecoded until now — see the kit block in `population_to_dict` for the class of bug.
            let _ = entry.insert("actual_yield_low", assignment.actualYieldLow() as f64);
            let _ = entry.insert("actual_yield_high", assignment.actualYieldHigh() as f64);
            // The per-source STEADY average: the honest long-run average of this source's lumpy
            // `actual_yield`. Headlines the Band panel row + map label so they don't swing turn-to-turn.
            let _ = entry.insert("realized_yield", assignment.realizedYield() as f64);
            // **RETIRED: `trade_yield` / `realized_trade_yield` / `trade_yield_low` /
            // `trade_yield_high`** (arc #527), with the trade-goods yield axis they decoded, and off
            // the wire. What a take pays
            // beyond food is MATERIALS, which ride `material_batches` on the cohort dict.
            //
            // **The GDScript that reads these keys is a separate pass** — they simply stop appearing
            // in the dict, so a reader falling back to `0` degrades to "no trade line", which is what
            // it already rendered for a source with no trade.
            // The FEED currency (issue #449) — the second account beside the food one above,
            // exactly the fodder the band's `FODDER` store was credited with. PLANT-ONLY: no animal
            // pays fodder, so a hunt row's `0` here is a structural zero rather than a gap, and a
            // sown hay Field states its whole product through this key alone instead of `+0.00`.
            //
            // **There is no `realized_fodder_yield` twin, deliberately** — fodder is paid by the
            // PLANT web alone, whose forward projection is food-only, so a projected-fodder field
            // would be a constant zero on the only web that can pay it. This actual IS the honest
            // rate, and the client reads it with no fallback (`SourceForecast.fodder_rate_of`).
            let _ = entry.insert("fodder_yield", assignment.fodderYield() as f64);
            // THE MATERIAL ACCOUNT (arc #527) — the third, and the ONLY one a cash Field or an
            // inedible quarry pays into at all: without it a wolf hunt's row and a cotton Field's
            // row both publish their whole product as `+0.00`. An ARRAY of `{ material_id, amount }`
            // dicts, holding what `credit_material_yield` actually deposited.
            //
            // **AN EMPTY ARRAY IS "NO ROW", NEVER "ZERO"** — most sources pay no material. A
            // PRE-COMMIT (seeded) row is empty even where the turn will pay, because the forecast
            // does not project materials; the compose-sheet number is the herd row's
            // `material_per_biomass` / `per_worker_material`. **DO NOT SUM**, and never fold into
            // `food_income`.
            let _ = entry.insert(
                "material_yield",
                &crate::dict::subsistence::material_payoffs_to_array(assignment.materialYield()),
            );
            // THE GOOD-SIDE SHORTFALL, BOTH TERMS AND NEVER THEIR DIFFERENCE
            // (`docs/plan_standing_upkeep.md` §2.7) — what this row's SOURCE was billed in goods to
            // hold its rung, and what the band's store actually paid toward it. The sim publishes
            // both terms precisely so the work row's note can read *"Short of hurdles — 0.03 of the
            // 0.05 a turn this pen eats"* with no client arithmetic.
            //
            // **IT IS WHY THAT NOTE MUST NAME THE GOOD.** *"Raise this band's Agriculture role"* is
            // wrong advice the moment the missing thing is a material: a dead kit makes a job want
            // more hands, and a missing good stops the work outright.
            //
            // **EMPTY MEANS "THIS ROW'S RUNG EATS NO MATERIAL"**, which is every rung on the shipped
            // ladder but `animal:pen` — never "zero of something". **NEVER SUMMED ACROSS GOODS** and
            // never added to any work figure: a full store must not paper over missing hands, so the
            // two accounts stay separate on every surface.
            let _ = entry.insert(
                "material_upkeep_demand",
                &crate::dict::subsistence::material_payoffs_to_array(
                    assignment.materialUpkeepDemand(),
                ),
            );
            let _ = entry.insert(
                "material_upkeep_supplied",
                &crate::dict::subsistence::material_payoffs_to_array(
                    assignment.materialUpkeepSupplied(),
                ),
            );
            // WHEN that steady average actually lands: index i = the food delivered i+1 turns from
            // now, length = arrivals_horizon_turns (20), 0.0 on a turn nothing arrives. A big-game
            // hunt reads lumpy (gaps between hauls); a forage patch is positive in every slot. EMPTY
            // means "not projected" (Scout/Warrior, rehydrated save) — the client must read that as
            // no data, never as famine. Always inserted so the entry shape is stable.
            let mut arrival_schedule = PackedFloat32Array::new();
            if let Some(schedule) = assignment.arrivalSchedule() {
                for amount in schedule {
                    arrival_schedule.push(amount);
                }
            }
            let _ = entry.insert("arrival_schedule", &arrival_schedule);
            // Minimum workers that would have produced this turn's take. `workers > workers_needed`
            // (with needed > 0) means labor was NOT the binding constraint — the source's yield is
            // capped by its policy ceiling / resource biomass, so the surplus workers idled here.
            // The allocation row surfaces that as the "only N of M working" overstaffing note.
            // 0 on a rehydrated save ⇒ the note degrades to hidden, never wrong.
            let _ = entry.insert("workers_needed", assignment.workersNeeded() as i64);
            // Provisions this source OFFERED that the crew could not collect (production − actual):
            // the UNDERSTAFFING signal, the exact mirror of workers_needed. > 0 ⇒ the party is
            // under-crewed for the kill (an animal too big to fully carry, or an over-abundant pulse)
            // and food is being left standing — the allocation row surfaces it as a muted "· N.N
            // wasted". 0 on a rehydrated save ⇒ hidden, never wrong.
            let _ = entry.insert("wasted_yield", assignment.wastedYield() as f64);
            // THE overhunting ⚠, answered by the sim (`!managed && policy.overdraws()`): does this
            // take draw the stock below what it sustains? False for Sustain (and investment/managed
            // sources). Confirmed rows/map labels flag on this wire bool rather than the client-derived
            // `actual > sustainable`, which false-positives on a hunt's kill turn (banked animal spikes
            // actual above the steady sustainable even under Sustain).
            let _ = entry.insert("overdraws", assignment.overdraws());
            // **THE HANDS THIS ROW'S OWN CREW SPENT KEEPING ITS SITE THIS TURN**, fractional. The
            // source's `upkeep_hands` sums every band keeping the site; this is this band's share of
            // it, which is what the Work row's crew-split marks draw.
            let _ = entry.insert("keep_hands", assignment.keepHands() as f64);
            // **WHERE THE PLAYER PUT THIS ROW WHEN THE BAND RUNS SHORT** — the mark
            // `work_priority <faction> <band> <source…> high|normal|low` sets
            // (`docs/plan_standing_upkeep.md` §4.9 item 9b), inserted as the LOWERCASE WORD rather
            // than the wire ordinal.
            //
            // ⛔ **THE ORDINALS ARE NOT THE SHEDDING ORDER.** `Normal` is `0` because the
            // overwhelming majority of rows sit at the default and a FlatBuffers scalar equal to its
            // default costs no bytes; the order the band actually sheds in runs Low, Normal, High. A
            // client handed the number would sooner or later sort on it and paint that untruth, so
            // the number never leaves this function — GDScript is handed a word it cannot subtract.
            //
            // The three tokens are exactly the ones the command takes, so a picker echoes back what
            // it was shown and no layer between here and the socket has a second spelling to invent.
            // Always inserted (`Normal` on every unmarked row and on every band-wide role) so the
            // entry shape is stable.
            let _ = entry.insert(
                "priority",
                match assignment.priority() {
                    fb::SourcePriority::High => "high",
                    fb::SourcePriority::Low => "low",
                    _ => "normal",
                },
            );
            if let Some(fauna_id) = assignment.faunaId() {
                let _ = entry.insert("fauna_id", fauna_id);
            }
            // **WHERE THIS CREW STOPS, as a fraction of the source's carrying capacity** — THE
            // authority on harvest pressure (`docs/plan_harvest_floor.md`), and since 2b the ONLY
            // statement of it: no stance label rides beside it. Always inserted, so the entry shape
            // is stable.
            let _ = entry.insert("floor", assignment.floor());
            // THE SECOND AXIS (issue #442). This is what the crew is BUILDING on the source,
            // independent of how hard it pulls: "" | "cultivate" | "sow" | "tame" | "corral". Always
            // inserted (as "" when the string is absent) so the entry shape is stable and no consumer
            // has to distinguish "not building" from "older snapshot" — the two mean the same thing.
            let _ = entry.insert("improvement", assignment.improvement().unwrap_or_default());
            // **The crop this crew asked for**, and it is NOT the patch's `committed_species`: this
            // is the player's stated intent, which exists before any crew has worked the ground and
            // survives a rollback, while the patch's is what the ground is actually committed to and
            // is only set once work begins. `""` = *"pick the tile's dominant legal plant for me"*.
            let _ = entry.insert("species", assignment.species().unwrap_or_default());
            // **WHICH DEPOSIT THIS CREW IS WORKING** — the other half of a working's registry
            // key (arc #583). ⛔ **ONE TILE CAN HOLD TWO WORKINGS** — a wooded highland holds
            // timber and rock — so `target_x`/`target_y` alone cannot tell a felling crew from a
            // quarrying crew standing on the same hex, and a consumer joining this row to its
            // `deposits` row must carry BOTH halves.
            //
            // `""` on every row that is not `extract`, which is every other row kind: nothing else
            // names a material. Always inserted so the entry shape is stable.
            let _ = entry.insert("material", assignment.material().unwrap_or_default());
            // A tile improvement's crew row: the tile-kind branch id (`""` on every other row).
            let _ = entry.insert("branch", assignment.branch().unwrap_or_default());
            // **WHICH PLANTS THIS FORAGE CREW CARRIES HOME** (the selective gather) — the species
            // keys the crew is gathering, or an EMPTY array for *"take the whole basket"*, which is
            // the default and byte-identical to every assignment sent before this field existed.
            //
            // **IT IS NOT `species` ABOVE.** That one is the COMMIT crop a Cultivate/Sow names and is
            // inert until an improvement completes; this one is live at rung 1, on the take itself,
            // and the two are independent — a crew can gather flax while committing the ground to
            // emmer. Two keys because they are two decisions.
            //
            // The key is ALWAYS inserted (empty array included) so the entry shape is stable and a
            // reader can tell *"the whole basket"* from *"an older snapshot"* — they mean the same
            // thing, which is exactly why neither needs a branch.
            //
            // **SORTED AND DEDUPLICATED AT THE SOURCE** (a `BTreeSet` on the assignment), so the
            // order here is the keys' own ascending order and is stable frame to frame. A client
            // must not re-sort it into a display order and send that back as a different selection.
            let take_species = assignment
                .takeSpecies()
                .map(crate::dict::strings_to_variant_array)
                .unwrap_or_default();
            let _ = entry.insert("take_species", &take_species);
            // **THE KIT THIS CREW IS WORKING UNDER** — the roster id the
            // row's yields are priced at: what the player named on `assign_labor`, or the job's
            // default when they named none, already RESOLVED (the sim never publishes
            // "unspecified"). `""` on a band-wide role (scout / warrior), which consumes no kit
            // component and so has no kit axis — read that as "no selection to make", never as "no
            // kit". Always inserted so the entry shape is stable.
            let _ = entry.insert("kit_id", assignment.kitId().unwrap_or_default());
            // **HOW FAR THAT KIT REACHES ON THIS ROW** — the workers on it holding a COMPLETE
            // `kit_id` outfit, over the `workers` already on the entry: *"2 of 4 outfitted"*. It is
            // the `min` across the kit's items, so three spears and no sled field ZERO stalking
            // kits rather than three; the per-ITEM reading is `kitItemConditions.workersHolding` on
            // the cohort, which is where a readout goes to name WHICH thing is missing.
            //
            // ⛔ **ONE BAND, ONE SET OF GEAR.** Every row is cut from the band's ledger once,
            // pro-rata by head count over the rows reaching for each item, so two rows naming
            // `trapping` against four traps read `2` each rather than `4` each. A client may NOT
            // re-derive this from the item counts: the cut depends on what the rows beside this one
            // are holding, which no single row carries.
            //
            // **`== workers` MEANS NOTHING TO BE SHORT OF, NEVER A SHORTFALL** — that is what an
            // itemless kit (`none`) publishes, deliberately, so a reader needs no `none` special
            // case and a `0` there cannot read as *everybody short*. Always inserted so the entry
            // shape is stable; its ABSENCE (a hand-built fixture, never the decoder) is the only
            // *"this row states no coverage"* there is.
            let _ = entry.insert(
                "kit_workers_holding",
                f64::from(assignment.kitWorkersHolding()),
            );
            // **THIS TAKE ROW'S TABLE OF EQUIPMENT** — one `{item_id, required, filled}` line per
            // item its kit claims, the per-item shortage the row's kit mark reads. SHORT is
            // `filled < required` on any line. **AN EMPTY ARRAY CLAIMS NOTHING**, so nothing can be
            // short: hands the row does not claim kit for work bare BY DESIGN, which is why
            // `kit_workers_holding < workers` no longer means short. `required` is never 0.
            let _ = entry.insert("kit_toe", &kit_toe_to_array(assignment.kitToe()));
            // **HOW MANY HANDS THIS QUARRY CAN USE, FIGHT INCLUDED** — the crew beyond which more
            // hunters add nothing, and the sim's own answer rather than an input to a client
            // quotient. It is the plateau of `fauna::hunt_crew_take_curve`, the SAME curve the
            // compose sheet's per-crew rows come out of, so the Work board's `+` gate and the sheet
            // cannot quote two ceilings for one herd.
            //
            // **THE CLIENT CANNOT DERIVE IT.** A take is bounded by the room above the escapement
            // floor, by what the crew can haul, and by what the party can BRING DOWN
            // (`damage ÷ durability`); the third needs `combat_config.hit_chance`, which is
            // deliberately unpublished, so the closed form divides by a fightless engagement reach
            // and reads 2.3× high on a Wild Aurochs.
            //
            // **`0` IS TWO DIFFERENT SENTENCES and only the row's KIND separates them**: on a hunt
            // row it is *no crew is useful here* (a bare-handed party against a defense it cannot
            // clear), and on every non-hunt row it is *does not apply* — the field is hunt-only
            // structurally, the way `fodder_yield` is plant-only. Always inserted so the entry
            // shape is stable; `SourceForecast.published_useful_crew` is the one reader and it is
            // reached only from the hunt branch of the work board.
            let _ = entry.insert(
                "hunt_useful_workers",
                i64::from(assignment.huntUsefulWorkers()),
            );
            // **HOW MANY CUTTERS THIS WORKING CAN USE, GEAR INCLUDED** — the extract row's twin of
            // `hunt_useful_workers`: the smallest crew in `1..=pool` whose geared take reaches the
            // deposit crew curve's best within tolerance, at the row's own kit and floor. It is the
            // compose sheet's `curve_useful_cutters` rule, so the Work board, the map overlay and the
            // sheet's `+` quote one ceiling. The pool while the take is still rising, `1` where the
            // curve pays nothing, and `0` on every non-extract row (does not apply). Always inserted
            // so the entry shape is stable.
            let _ = entry.insert("useful_cutters", i64::from(assignment.usefulCutters()));
            // **THE WORK PARTY — WHERE THIS ROW'S WORKERS ARE STANDING WHEN IT IS NOT WHERE THE
            // BAND IS** (`docs/plan_civilization_steps.md` §One work party). A Hunt or Forage row
            // whose source drifts past the band's own apron no longer lapses: it posts a party, and
            // **the row that staffed it is the row that reports it** — the party is state on the
            // assignment, not an entity, so there is one place on the work board to look for every
            // work item, near or far.
            //
            // ⛔ **`party_workers == 0` IS "THERE IS NO PARTY", and every key below reads 0 with
            // it** — the ordinary local row, whose block the work row must not draw at all. It is
            // the WIRE's own sentinel (`snapshot::population` publishes the struct's zeros through
            // `map_or`), so no fallback is invented here; `travel_tiles == 0` is NOT that test, it
            // is the identity case of a source inside `band_work_range`.
            //
            // All ten are always inserted so the entry shape is stable, the rule every key above
            // follows. The ones whose zero carries a second meaning are called out where they are
            // READ (`SourceForecast.party_readout`), which is the one place that decides what a
            // party's absence renders as.
            let _ = entry.insert("party_x", i64::from(assignment.partyX()));
            let _ = entry.insert("party_y", i64::from(assignment.partyY()));
            // Every hand the posting holds (`== workers`), and how many of them are ON THE ROAD
            // this turn — out with a pack or walking back to rejoin. **LIVE, and it moves turn to
            // turn** (`0, 1, 1, 0, 2…`): distance is paid in walking, one hunter at a time as the
            // take fills a pack, so the share away falls out of carry, take rate and distance.
            let _ = entry.insert("party_workers", i64::from(assignment.partyWorkers()));
            let _ = entry.insert(
                "hunters_on_the_road",
                i64::from(assignment.huntersOnTheRoad()),
            );
            // The one-way walk MEASURED FROM THE APRON (`hex_distance − band_work_range`, shortened
            // by any road). A fact about where the posting is; it does not count down.
            let _ = entry.insert("walk_tiles", i64::from(assignment.walkTiles()));
            // ⛔ **`walk_out_remaining > 0` ONLY WHILE THE WHOLE PARTY IS STILL WALKING OUT**, and
            // `0` for the rest of the posting's life — the walk out happens once and is never
            // re-raised, so that zero is the instruction to DROP the walking-out line entirely.
            let _ = entry.insert(
                "walk_out_remaining",
                i64::from(assignment.walkOutRemaining()),
            );
            // Turns until the soonest pack on the road lands home. ⛔ **`0` MEANS NOBODY IS
            // CARRYING A LOAD HOME** — never "lands this turn" — so it too drops its line.
            let _ = entry.insert("next_load_home_in", i64::from(assignment.nextLoadHomeIn()));
            // **THE LOAD WAITING AT THE SITE (extract rows).** `load_units` is the row's material
            // in the load not yet sent home, `pack_units` what one pack carries (`0` = no caravan
            // and every non-extract row), and `load_home_in` the turns until the next load reaches
            // camp INCLUDING the wait for a pack to fill (`0` = none within the forecast horizon).
            let _ = entry.insert("load_units", f64::from(assignment.loadUnits()));
            let _ = entry.insert("pack_units", f64::from(assignment.packUnits()));
            let _ = entry.insert("load_home_in", i64::from(assignment.loadHomeIn()));
            // **THE STEADY PER-TURN RATE ARRIVING AT THE HOME BAND.** Amortized over the cycle and
            // steady-state coincide deliberately, so the row prints ONE number: a near row and a
            // far row are comparable figures on one board and a far posting never reads
            // `0.0 · in transit`. It is the same number `realized_yield` above already carries on a
            // party row (the sim settles the row's own projection through the party's flow), which
            // is why the board's head total and this row cannot disagree.
            let _ = entry.insert("net_rate_home", f64::from(assignment.netRateHome()));
            // **WHAT THE WALK HOME LOSES TO ROT** (#706). `net_rate_home` above is already NET of
            // it; `spoiled_rate_home` is the per-turn cargo lost on the walk (`net + spoiled` is
            // what the porters carry in) and `transit_keeps_turns` the shortest shelf life among
            // the classes that rot on this walk. Both `0` on a local row, an extract row, and any
            // walk every class survives — that zero drops the readout's line.
            let _ = entry.insert("spoiled_rate_home", f64::from(assignment.spoiledRateHome()));
            let _ = entry.insert(
                "transit_keeps_turns",
                f64::from(assignment.transitKeepsTurns()),
            );
            // **WHAT ELSE THE PACKS CARRY HOME, PER TURN** (#706). A far forage row's fodder and
            // materials ride the packs with the food, so `fodder_yield` / `material_yield` above
            // read only what LANDED this turn (0 between packs); these are their `net_rate_home` —
            // the caravan forecast's steady landing per turn. `material_yield`'s shape and
            // conversion, one row per material id, never summed. 0 / empty on a local row, a hunt
            // and an extract row.
            let _ = entry.insert("fodder_rate_home", f64::from(assignment.fodderRateHome()));
            let _ = entry.insert(
                "materials_rate_home",
                &crate::dict::subsistence::material_payoffs_to_array(
                    assignment.materialsRateHome(),
                ),
            );
            // This row's hands still walking home — its share of the band's `homeward_*`, which
            // stay the total (a walk whose row is gone is only there). 0 = nobody walking.
            let _ = entry.insert("homeward_workers", i64::from(assignment.homewardWorkers()));
            let _ = entry.insert(
                "homeward_all_home_in",
                i64::from(assignment.homewardAllHomeIn()),
            );
            let _ = entry.insert("homeward_food", f64::from(assignment.homewardFood()));
            // This row's hands walking BACK TO IT after its source drifted inside work range. They
            // are inside the row's `workers` (counted once), not idle, not in `homeward_*`.
            let _ = entry.insert(
                "rejoining_workers",
                i64::from(assignment.rejoiningWorkers()),
            );
            let _ = entry.insert(
                "rejoining_all_home_in",
                i64::from(assignment.rejoiningAllHomeIn()),
            );
            let _ = entry.insert("rejoining_food", f64::from(assignment.rejoiningFood()));
            // Migration mode: this hunt row moves the band's camp with its migratory herd.
            let _ = entry.insert("move_with_herd", assignment.moveWithHerd());
            let _ = entry.insert("leaveKill", assignment.leaveKill());
            // Hunting by need (#798): a need row's crew next turn (0 = waiting), what a donor row
            // lends, the wait until a crew goes out (u32::MAX = never), the turns to bring the
            // animal down, and the herd's banked wounds as a fraction of the body.
            let _ = entry.insert("muster_crew", i64::from(assignment.musterCrew()));
            let _ = entry.insert("lent_to_hunt", i64::from(assignment.lentToHunt()));
            let _ = entry.insert("turns_until_hunt", i64::from(assignment.turnsUntilHunt()));
            let _ = entry.insert("turns_to_kill", i64::from(assignment.turnsToKill()));
            let _ = entry.insert("kill_progress", f64::from(assignment.killProgress()));
            // The turns the food the kill replaces (the meat on hand) will last; the figure
            // `turns_until_hunt` counts down from. 999 = not food-limited; 0 off a need row.
            let _ = entry.insert("need_runway", f64::from(assignment.needRunway()));
            // THE SIM STAFFS THE ROW FROM THE PLAYER'S FLOOR (#871): `workers` above is the sim's
            // crew; `max_workers` is the player's Max (0 = no Max), `hold_crew` / `reach_crew` the
            // hands to hold / reach the floor, the three `*_staffed` counts split `workers` into
            // keepers / kitted / bare (they sum to it), and `useful_crew` is the pass-3 ceiling.
            let _ = entry.insert("max_workers", i64::from(assignment.maxWorkers()));
            let _ = entry.insert("hold_crew", i64::from(assignment.holdCrew()));
            let _ = entry.insert("reach_crew", i64::from(assignment.reachCrew()));
            let _ = entry.insert("keepers_staffed", i64::from(assignment.keepersStaffed()));
            let _ = entry.insert("kitted_staffed", i64::from(assignment.kittedStaffed()));
            let _ = entry.insert("bare_staffed", i64::from(assignment.bareStaffed()));
            let _ = entry.insert("useful_crew", i64::from(assignment.usefulCrew()));
            // The Scout row's range (#875): tiles past the band's local range the player asked to see
            // and the tiles the staffed scouts reach (0 on every other row). `kitted_staffed` /
            // `bare_staffed` above are the scouts' split and `workers` the scouts placed.
            let _ = entry.insert("scouting_range", i64::from(assignment.scoutingRange()));
            let _ = entry.insert("scouting_reach", i64::from(assignment.scoutingReach()));
            // A TRIBE'S LEVY (#862): `for_tribe` marks a levy row of the band's tribe (or the Scout row
            // carrying the tribe's range); `scouting_stretch` is, on a tribe member's Scout row, its
            // share of the tribe's scouting edge (1.0 for a band in no tribe).
            let _ = entry.insert("for_tribe", assignment.forTribe());
            let _ = entry.insert("scouting_stretch", f64::from(assignment.scoutingStretch()));
            // On the Scout row of a tribe member: heads lent to other members' sides (inside
            // `workers`) and heads borrowed from them for this row's side. 0 elsewhere.
            let _ = entry.insert("scouts_lent", i64::from(assignment.scoutsLent()));
            let _ = entry.insert("scouts_borrowed", i64::from(assignment.scoutsBorrowed()));
            // An unarmed hand adds nothing on this take row (the sim's `StaffedCrew::bare_idle`).
            let _ = entry.insert("bare_idle", assignment.bareIdle());
            // The band order whose chief works this row (#860): "food" | "fodder" | a material id,
            // empty for a player-crewed row; `chief_owned` is the same fact as a bool.
            let _ = entry.insert("order_kind", assignment.orderKind().unwrap_or(""));
            let _ = entry.insert("chief_owned", assignment.chiefOwned());
            // A take row whose hold crew gave hands to a bench order (the sim's finished sentence,
            // e.g. "1 to the Spears order"); empty = none. Rendered verbatim, never re-derived.
            let _ = entry.insert("hands_to_bench", assignment.handsToBench().unwrap_or(""));
            // The share of `realized_yield` the band cannot eat before it spoils (0 = all of it).
            let _ = entry.insert("eaten_shortfall", f64::from(assignment.eatenShortfall()));
            array.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("labor_assignments", &array);
    let _ = dict.insert("idle_workers", cohort.idleWorkers() as i64);
    // **THE AGE BRACKETS ARE WHOLE PEOPLE, AND THERE ARE ONLY THREE NUMBERS HERE.**
    // `working_age` IS the working bracket — the count of assignable workers — so `children` +
    // `working_age` + `elders` == `size`, guaranteed by the sim (it writes `size` as that sum).
    // There is deliberately no fourth `age_working`-style twin: two names for one number is how a
    // band came to render "17" in the PEOPLE bar beside "0 idle of 16" in the WORKFORCE header.
    //
    // The fraction the sim keeps internally is a GROWTH ACCUMULATOR, not a fact about people, and
    // the raw `children`/`working`/`elders` Scalars are off the wire. Nothing here rounds; the rounding happened once, in the sim.
    let _ = dict.insert("children", cohort.childrenCount() as i64);
    let _ = dict.insert("working_age", cohort.workingAge() as i64);
    let _ = dict.insert("elders", cohort.eldersCount() as i64);
    // Forage work radius (Chebyshev tiles) drives the MapView band-selection work-range ring.
    // watched_radius is the band's watched ground in tiles (local range + scouting reach, 0 with no
    // scouts) — the edge wild predators stay behind; the client draws it as a border.
    let _ = dict.insert("work_range", cohort.workRange() as i64);
    let _ = dict.insert("watched_radius", cohort.watchedRadius() as i64);

    // Scouting expedition (docs/plan_exploration_and_sites.md §2): a detached party is a
    // PopulationCohort tagged Expedition that flows through this same populations[] array as a
    // resident band, carrying discriminator fields. Default to false/"" so resident-band
    // markers are unaffected.
    let _ = dict.insert("is_expedition", cohort.isExpedition());
    let _ = dict.insert(
        "expedition_mission",
        cohort.expeditionMission().unwrap_or(""),
    );
    let _ = dict.insert("expedition_phase", cohort.expeditionPhase().unwrap_or(""));
    // The treaty terms an envoy party (`expedition_mission` "envoy") posts on arrival; the all-empty
    // terms dict on every other row.
    let _ = dict.insert(
        "envoy_terms",
        &crate::dict::dealings::treaty_terms_to_dict(cohort.envoyTerms()),
    );
    // The real band that outfitted this party (entity bits; 0 for a normal band). The Band/City
    // panel groups a band's active expeditions by `home_band_entity == band.entity`, and the band
    // cycler excludes expeditions. Bit-reinterpreted as i64 like `entity` above so the comparison
    // matches. Empty/0 for resident bands.
    let _ = dict.insert("home_band_entity", cohort.homeBandEntity() as i64);
    // **THE LENGTH OF `pendingReveal{X,Y}`, NOT THE ARRAYS — this decoder PROJECTS here, and the
    // reason is the payload.** The only question the client ever asks of those coordinates is "does
    // this party still owe its home band a map report", the fourth term of the sim's cancel-in-camp
    // test (`core_sim` `cancel_party_standing_in_camp` → `party_owes_a_report`, which is itself just
    // `!pending_reveal.is_empty()`). The coordinates themselves are a scout's ACCUMULATED reveals —
    // hundreds of tiles per cohort per frame, every frame until it reports — so marshalling them into
    // GDScript would be that whole payload carried to answer a boolean. `0` for a resident band and
    // for a party with nothing left to deliver.
    let _ = dict.insert(
        "pending_reveal_count",
        cohort.pendingRevealX().map_or(0, |coords| coords.len()) as i64,
    );
    // The carry ceiling (0 for scouts/bands), which the party panel shows as "Carried X / cap" plus
    // a FULL state.
    let _ = dict.insert(
        "expedition_carry_cap",
        f64::from(cohort.expeditionCarryCap()),
    );
    // --- THE SHIPMENT A TRADE PARTY IS CARRYING (arc #527, issue #517) ----------------------------
    // **THE KEY AND ITS DISPLAY TWIN**: `expedition_destination_band` is the `BandId` `send_trade_expedition` addresses and must
    // NEVER be rendered, `expedition_destination_name` is what a readout shows — resolved at LAUNCH
    // and carried, because the destination is exactly the thing a party outlives (a band walks away,
    // leaves the viewer's sight, or is gone while the shipment is still bound for it).
    //
    // **THERE IS NO FACTION FIELD, AND THAT IS THE ARC'S DISCIPLINE.** A shipment to your own
    // splinter and one to strangers are the same row.
    let _ = dict.insert(
        "expedition_destination_band",
        cohort.expeditionDestinationBand() as i64,
    );
    let _ = dict.insert(
        "expedition_destination_name",
        cohort.expeditionDestinationName().unwrap_or(""),
    );
    // What the party carries, in the three accounts a band store holds. The materials reuse
    // `MaterialPayoff`, so this is the `material_yield` / `delivered_material` shape a third time —
    // **NEVER SUMMED** (a total of hide and bone is the retired trade axis under a new name), EMPTY
    // MEANS "no row" rather than zero, and the key is always present. The per-material amount is the
    // total across the batches the party holds; the batches themselves, with their exact readings,
    // ride `material_batches` above.
    //
    // `expedition_cargo_fodder` is the HAY beside the bread (issue #590) — read off the wire's
    // `expeditionCargoFodder`, which is appended at the END of the cohort table rather than beside
    // its twin, because field order is the append-only contract. Two keys that never convert, so a
    // herd can never eat its keepers' bread: a client that adds them together has re-minted the
    // retired trade-goods axis. `0` on every non-shipment cohort, and a real reading rather than an
    // absent one — a shipment of pure grain says `0` here.
    let _ = dict.insert(
        "expedition_cargo_food",
        f64::from(cohort.expeditionCargoFood()),
    );
    let _ = dict.insert(
        "expedition_cargo_fodder",
        f64::from(cohort.expeditionCargoFodder()),
    );
    let mut cargo_materials = VarArray::new();
    if let Some(rows) = cohort.expeditionCargoMaterials() {
        for row in rows.iter() {
            let mut entry = VarDictionary::new();
            let _ = entry.insert("material_id", row.materialId().unwrap_or(""));
            let _ = entry.insert("amount", row.amount() as f64);
            cargo_materials.push(&entry.to_variant());
        }
    }
    let _ = dict.insert("expedition_cargo_materials", &cargo_materials);
    // **THE THREE SHIPMENT-MASS TERMS, PUBLISHED ONTO EVERY COHORT** — the same every-cohort idiom as
    // `hunt_per_worker_provisions` below, and the set the OUTFIT UI
    // needs: it prices a manifest for a party that does not exist yet, so no per-party field can
    // serve that screen. The sim's own expression, held verbatim client-side:
    //
    //   mass = Σ food rows
    //          + carry_fodder_weight × Σ fodder rows
    //          + Σ (material row amount × that material's catalogue carry_weight)
    //   cap  = party_workers × carry_per_worker
    //
    // The hay term joined when shipments learned to carry fodder (issue #590); a client that omits
    // it UNDER-PRICES every manifest with a bale in it and the player finds out on submit, which is
    // the exact failure the material lever ships to prevent. Its shipped `0.5` is FINITE AND >= 0
    // rather than positive — `0` legitimately means "hay is weightless".
    //
    // **THE PACK LEVER IS NOT A RAID'S PACK.** A raid's provisions ceiling is a different number
    // arrived at a different way. Once a shipment is on the map its own pack is
    // `expedition_carry_cap` above, which resolves per MISSION.
    //
    // **AND THE TRADE ONE IS NOT A LEVER AT ALL** (issue #626): `carry_per_worker`
    // is the sim's RESOLVED answer to *"what does one worker on this shipment carry"*, so the client's
    // whole share of the rule is multiplying it by the party — a cart, a wagon or a road grade moves
    // the published number and no decode or readout here changes. The two cargo weights beside it
    // stay verbatim lever echoes, being properties of the GOODS rather than of the carrier.
    let _ = dict.insert("carry_per_worker", f64::from(cohort.carryPerWorker()));
    let _ = dict.insert("carry_fodder_weight", f64::from(cohort.carryFodderWeight()));
    // Global hunt lever echoed onto EVERY cohort — one hunter's throughput, a DISPLAY lever used
    // ONLY by the RESIDENT-BAND local-hunt preview, which genuinely IS arithmetic:
    //     min(workers × hunt_per_worker_provisions, band_ceiling) × output_multiplier
    // over the herd's `hunt_policy_ceilings` (a renewable FLOW), pinned by
    // `exported_snapshot_fields_reproduce_band_hunt_take`.
    let _ = dict.insert(
        "hunt_per_worker_provisions",
        f64::from(cohort.huntPerWorkerProvisions()),
    );
    // **HOW LONG THE SIM'S FINISH FORECAST RUNS** — the scale the work-party reply's "never"
    // sentinel (`finish_turns_* == 0`) is relative to. Turns count from now, the walk out included.
    let _ = dict.insert(
        "expedition_forecast_horizon_turns",
        cohort.expeditionForecastHorizonTurns() as i64,
    );
    // Band move speed (tiles/turn, LaborConfig scalar echoed per-cohort). A party's
    // round-trip TRAVEL turns are `ceil(2 × hex_distance(band, herd) / this)` — without
    // it the travel breakdown reads 0. 0/absent = no travel line.
    let _ = dict.insert(
        "band_move_tiles_per_turn",
        f64::from(cohort.bandMoveTilesPerTurn()),
    );
    // **The two split floors** (`docs/plan_band_fission.md` §Config levers), echoed per-cohort the
    // way `bandMoveTilesPerTurn` directly above is, so the compose sheet can state each number
    // without a second copy of the config.
    //
    // **THE FLOORS CROSS, THE VERDICT DOES NOT.** The sheet moves a worker stepper, so a published
    // verdict would need one field per possible composition; what the client renders instead is a
    // pair of thresholds the sim owns, exactly as the per-source forecast publishes rates rather
    // than an answer per party size.
    let _ = dict.insert("founding_min_workers", cohort.foundingMinWorkers() as i64);
    let _ = dict.insert(
        "founding_parent_min_workers",
        cohort.foundingParentMinWorkers() as i64,
    );

    if let Some(access) = cohort.accessibleStockpile() {
        let mut stock_dict = VarDictionary::new();
        let _ = stock_dict.insert("radius", access.radius() as i64);
        if let Some(entries) = access.entries() {
            let mut entry_array = VarArray::new();
            for entry in entries {
                let mut entry_dict = VarDictionary::new();
                if let Some(item) = entry.item() {
                    let _ = entry_dict.insert("item", item);
                }
                let _ = entry_dict.insert("quantity", entry.quantity());
                entry_array.push(&entry_dict.to_variant());
            }
            let _ = stock_dict.insert("entries", &entry_array);
        }
        let _ = dict.insert("accessible_stockpile", &stock_dict);
    }

    // --- CRAFTING & MATERIALS (`docs/plan_crafting_and_materials.md` §7) ---------------------------
    // **THE SIM RESOLVES THE REFUSAL, THIS DECODER ONLY CARRIES IT.** Every string below —
    // `reason`, `severity`, `life`, `life_severity`, `blocked_reason`, `quantum_noun` — is resolved
    // sim-side and must reach the panel VERBATIM. Re-deriving one here (or above it, in GDScript) is
    // impossible rather than merely redundant: the derivation needs the band's batch readings, the
    // tool that bounds a material, the recipe's grade seams and the item's wear quantum, and those
    // either do not ride this wire or cannot be joined correctly from it. That is the rule `kitTiers`
    // exists to enforce, one subsystem over.
    // Always inserted (empty array / all-default dict when the vector is absent) so the band dict has
    // a stable shape and the panel never has to distinguish "no crafting" from "older snapshot".
    let mut material_batches = VarArray::new();
    if let Some(batches) = cohort.materialBatches() {
        for batch in batches.iter() {
            // Shared with the dealings goods lists (`dict::material_batch_to_dict`).
            let row = crate::dict::material_batch_to_dict(&batch);
            material_batches.push(&row.to_variant());
        }
    }
    let _ = dict.insert("material_batches", &material_batches);

    // WHAT IS ON THIS BAND'S BENCH (#873) — the bench is a QUEUE OF ORDERS WORKED AT ONCE, each with
    // its own crew, priority and progress; the bench-level scalars are only the totals. `workers` is
    // the sim's crew total (never a number the player sets: the sim staffs the bench), `lent_to_hunt`
    // the sum of the orders' loans, `set_aside` what the items in flight hold per material.
    let mut bench_dict = VarDictionary::new();
    let _ = bench_dict.insert("workers", cohort.bench().map_or(0, |b| b.workers()) as i64);
    let _ = bench_dict.insert(
        "set_aside",
        &drawn_inputs_to_array(cohort.bench().and_then(|b| b.setAside())),
    );
    // **THE QUEUE, HEAD FIRST** (`docs/plan_labor_at_scale.md` → "The bench: several orders at
    // once"). An order's INDEX here is the `order` argument every queue verb addresses
    // (`bench_order_count`, `bench_remove`, `bench_raise`, `bench_priority`). Empty on an idle bench.
    //
    // `priority` is the LOWERCASE WORD (`high|normal|low`), never the wire ordinal: `Normal` is `0`
    // so the default costs no bytes, and the band sheds Low, then Normal, then High, so the number
    // is not an order GDScript could sort on. The same three tokens `bench_priority` takes.
    //
    // `drawn` on an order with nothing in flight is a PAUSED or not-yet-started order; `progress`
    // sums every item in flight. `rate_per_turn` is the one rate authority (net of lent hands) — a
    // client multiplying `crew_*` by anything of its own would miss the tool join.
    let mut bench_orders = VarArray::new();
    if let Some(orders) = cohort.bench().and_then(|b| b.orders()) {
        for order in orders.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("recipe_id", order.recipeId().unwrap_or(""));
            let _ = row.insert("count", order.count() as i64);
            let _ = row.insert("made", order.made() as i64);
            let _ = row.insert("progress", order.progress() as f64);
            let _ = row.insert("drawn", order.drawn());
            // WHY THE ORDER IS NOT MOVING (`"Short 3.0 fibre"`, `"No spare hands this turn"`),
            // sim-resolved and rendered verbatim, with its severity in the offer vocabulary
            // (`danger` | `neutral`); both `""` for an order with a crew.
            let _ = row.insert("blocked_reason", order.blockedReason().unwrap_or(""));
            let _ = row.insert("blocked_severity", order.blockedSeverity().unwrap_or(""));
            // The same refusal one reason an entry, in order; empty when nothing blocks.
            let blocked_reasons = order
                .blockedReasons()
                .map(crate::dict::strings_to_variant_array)
                .unwrap_or_default();
            let _ = row.insert("blocked_reasons", &blocked_reasons);
            // WHAT THE STOCK ON HAND CANNOT COVER OF THE WHOLE RUN — a forecast, not a block.
            let _ = row.insert(
                "short_to_finish",
                &shortfalls_to_array(order.shortToFinish()),
            );
            // AUTO-CRAFT QUEUED THIS ORDER (not the player) - the only kind `bench_auto_skip`
            // applies to.
            let _ = row.insert("auto", order.auto());
            // THE CHIEF QUEUED THIS ORDER (always with `auto`): the chief's gear, not the Auto switch.
            let _ = row.insert("by_chief", order.byChief());
            // THE KIT ORDER THIS ORDER IS A PART OF (`bench.kit_orders[].id`); `0` for a plain order.
            let _ = row.insert("kit_order", i64::from(order.kitOrder()));
            let _ = row.insert(
                "priority",
                match order.priority() {
                    fb::SourcePriority::High => "high",
                    fb::SourcePriority::Low => "low",
                    _ => "normal",
                },
            );
            // THE STAFFED CREW, before any muster loan: at the bench tool, by hand, and the cap the
            // staffing used (`crew_per_item x items it could work`).
            let _ = row.insert("crew_at_tool", i64::from(order.crewAtTool()));
            let _ = row.insert("crew_by_hand", i64::from(order.crewByHand()));
            let _ = row.insert("crew_cap", i64::from(order.crewCap()));
            let _ = row.insert("crew_per_item", i64::from(order.crewPerItem()));
            let _ = row.insert("items_in_flight", i64::from(order.itemsInFlight()));
            let _ = row.insert("display_name", order.displayName().unwrap_or(""));
            // The craft one completed item credits — crafting is the fourth teacher.
            let _ = row.insert("teaches", order.teaches().unwrap_or(""));
            let _ = row.insert("work", order.work() as f64);
            let _ = row.insert("rate_per_turn", order.ratePerTurn() as f64);
            let _ = row.insert("output_grade", order.outputGrade().unwrap_or(""));
            // The bench tool item id the recipe's material uses; `""` = none (no at-tool crew).
            let _ = row.insert("bench_tool", order.benchTool().unwrap_or(""));
            let _ = row.insert("drawn_inputs", &drawn_inputs_to_array(order.drawnInputs()));
            let _ = row.insert("lent_to_hunt", i64::from(order.lentToHunt()));
            // The items still to make (`count - made`) that are for the tribe's rows; `0` = none.
            let _ = row.insert("for_tribe", i64::from(order.forTribe()));
            // WHY THE CHIEF QUEUED IT: 0 own need, 1 another band's request, 2 spare up to a goal.
            let _ = row.insert("purpose", i64::from(order.purpose()));
            // The asking bands the units still owed are made for (durable band ids).
            let mut for_bands = VarArray::new();
            if let Some(list) = order.forBands() {
                for entry in list.iter() {
                    let mut asked = VarDictionary::new();
                    let _ = asked.insert("band_id", entry.bandId() as i64);
                    let _ = asked.insert("units", i64::from(entry.units()));
                    for_bands.push(&asked.to_variant());
                }
            }
            let _ = row.insert("for_bands", &for_bands);
            bench_orders.push(&row.to_variant());
        }
    }
    let _ = bench_dict.insert("orders", &bench_orders);
    // **AUTO-CRAFT** (`bench_auto <faction> <band> on|off`): while on, an empty queue is refilled from
    // the ranked craft suggestions. Always inserted, on an idle bench too - it is a standing
    // statement about the bench. `auto_skipped` is the item ids the player skipped while auto waited
    // on them (sorted), so the entry shape is stable (an empty array when none).
    let _ = bench_dict.insert("auto", cohort.bench().is_some_and(|b| b.auto()));
    let auto_skipped = cohort
        .bench()
        .and_then(|b| b.autoSkipped())
        .map(crate::dict::strings_to_variant_array)
        .unwrap_or_default();
    let _ = bench_dict.insert("auto_skipped", &auto_skipped);
    // `auto_wait_reason` is why auto-craft has queued nothing despite room on the bench (the top
    // suggestion's sim-resolved refusal); `""` when nothing waits.
    let _ = bench_dict.insert(
        "auto_wait_reason",
        cohort
            .bench()
            .and_then(|b| b.autoWaitReason())
            .unwrap_or(""),
    );
    // **THE HANDS THE BENCH LENDS TO A HUNT NEXT TURN** — the bench as a donor, from the same muster
    // plan that fills each donor row's `lent_to_hunt`. `rate_per_turn` already subtracts them.
    let _ = bench_dict.insert(
        "lent_to_hunt",
        i64::from(cohort.bench().map_or(0, |b| b.lentToHunt())),
    );
    // **THE LIVE WHOLE-KIT ORDERS** (#780), oldest first: `id` (what `bench_remove_kit` /
    // `bench_raise_kit` address), `kit_id`, `kits` (how many kits were ordered) and `done` (items
    // its FINISHED parts made; a part still queued reports its own `made`). Always inserted (empty
    // when none) so the entry shape is stable.
    let mut kit_orders = VarArray::new();
    if let Some(list) = cohort.bench().and_then(|b| b.kitOrders()) {
        for kit in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("id", i64::from(kit.id()));
            let _ = row.insert("kit_id", kit.kitId().unwrap_or(""));
            let _ = row.insert("kits", i64::from(kit.kits()));
            let _ = row.insert("done", i64::from(kit.done()));
            // WHOLE KITS MADE: the lowest `made` across the parts, finished parts included.
            let _ = row.insert("kits_made", i64::from(kit.kitsMade()));
            kit_orders.push(&row.to_variant());
        }
    }
    let _ = bench_dict.insert("kit_orders", &kit_orders);
    let _ = dict.insert("bench", &bench_dict);

    // **WHAT TO MAKE NEXT, RANKED SIM-SIDE BY WHO IS GOING WITHOUT** (§7 → "Suggestions"). In rank
    // order, which this decoder preserves; the client never re-sorts or re-scores it. `count` is the
    // whole shortfall net of what is already queued, so a suggestion netted to zero is simply absent.
    // Whether the item can be MADE is not here — the panel joins the item's `CraftOffer` for that.
    let mut craft_suggestions = VarArray::new();
    if let Some(suggestions) = cohort.craftSuggestions() {
        for suggestion in suggestions.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("item_id", suggestion.itemId().unwrap_or(""));
            let _ = row.insert("count", suggestion.count() as i64);
            let _ = row.insert("workers_without", suggestion.workersWithout() as f64);
            // `> 0` only for gear that adds build or keeping work; `0` reads as the people going
            // without, which is the score's own unit.
            let _ = row.insert("work_per_turn", suggestion.workPerTurn() as f64);
            // The wear forecast (#778): the part of `count` that is not short yet but will be,
            // the turns until the first unit in use runs out, and the bench's lead time.
            let _ = row.insert("upcoming_count", suggestion.upcomingCount() as i64);
            let _ = row.insert("expires_in_turns", suggestion.expiresInTurns() as f64);
            let _ = row.insert("lead_turns", suggestion.leadTurns() as i64);
            // What to CALL it ("Hurdles") and, for a build-material suggestion, why ("for Corral
            // Wild Boar"); `reason` is `""` for a kit suggestion, whose reason is its workers.
            let _ = row.insert("display_name", suggestion.displayName().unwrap_or(""));
            let _ = row.insert("reason", suggestion.reason().unwrap_or(""));
            // A bench tool suggested because it pays for itself (source kind "bench"): the crew-free
            // bench turns it saves on the work lined up, and what it costs in the same turns. `0`
            // on every other suggestion.
            let _ = row.insert("bench_turns_saved", suggestion.benchTurnsSaved() as f64);
            let _ = row.insert("bench_build_turns", suggestion.benchBuildTurns() as f64);
            // The units of `count` owed to the tribe's (levy) rows; `0` = none.
            let _ = row.insert("for_tribe_count", i64::from(suggestion.forTribeCount()));
            let mut sources = VarArray::new();
            if let Some(list) = suggestion.sources() {
                for source in list.iter() {
                    let mut entry = VarDictionary::new();
                    // "pool" | "site" | "take"
                    let _ = entry.insert("kind", source.kind().unwrap_or(""));
                    // A pool token ("roadwork") or a labor-row kind ("hunt", "forage",
                    // "extract", "scout", "warrior") — the `LaborAssignment` spelling.
                    let _ = entry.insert("job", source.job().unwrap_or(""));
                    let _ = entry.insert("target_x", source.targetX() as i64);
                    let _ = entry.insert("target_y", source.targetY() as i64);
                    let _ = entry.insert("fauna_id", source.faunaId().unwrap_or(""));
                    let _ = entry.insert("material", source.material().unwrap_or(""));
                    let _ = entry.insert("missing_units", source.missingUnits() as f64);
                    let _ = entry.insert("workers_without", source.workersWithout() as f64);
                    let _ = entry.insert("work_per_turn", source.workPerTurn() as f64);
                    // This consumer is a tribe (levy) row.
                    let _ = entry.insert("for_tribe", source.forTribe());
                    // The asking band's durable id on a kind "asked" line; 0 on every other kind.
                    let _ = entry.insert("asked_band", source.askedBand() as i64);
                    sources.push(&entry.to_variant());
                }
            }
            let _ = row.insert("sources", &sources);
            // What the whole `count` needs that the stock left after the queue cannot cover; empty
            // when covered. Same row shape as the offers' `shortfalls`.
            let _ = row.insert("shortfalls", &shortfalls_to_array(suggestion.shortfalls()));
            craft_suggestions.push(&row.to_variant());
        }
    }
    let _ = dict.insert("craft_suggestions", &craft_suggestions);

    // **WHOLE-KIT ORDERS** (#780): one row per orderable kit (config order). `jobs` are job tokens,
    // `people` the head count on them. Each item: `workers_per_unit`, `have` (units serving THIS
    // kit's jobs plus spare units; another job's units never count), `queued` (units the bench owes)
    // and `recipes` — one per recipe making it: `outputPerPass` and its `inputs` PER PASS with the
    // bench's material efficiency applied, so the picker's shortage arithmetic is exact over these
    // terms and `materials_free` below.
    let mut kit_needs = VarArray::new();
    if let Some(list) = cohort.kitNeeds() {
        for need in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("kit_id", need.kitId().unwrap_or(""));
            let _ = row.insert("display_name", need.displayName().unwrap_or(""));
            let jobs = need
                .jobs()
                .map(crate::dict::strings_to_variant_array)
                .unwrap_or_default();
            let _ = row.insert("jobs", &jobs);
            let _ = row.insert("people", i64::from(need.people()));
            let mut items = VarArray::new();
            if let Some(item_list) = need.items() {
                for item in item_list.iter() {
                    let mut entry = VarDictionary::new();
                    let _ = entry.insert("item_id", item.itemId().unwrap_or(""));
                    let _ = entry.insert("workers_per_unit", i64::from(item.workersPerUnit()));
                    let _ = entry.insert("have", i64::from(item.have()));
                    let _ = entry.insert("queued", i64::from(item.queued()));
                    // `queued` INCLUDES these: whole units finished at the bench and parked until the
                    // top of next turn, so the still-to-make count is `queued - finished`.
                    let _ = entry.insert("finished", i64::from(item.finished()));
                    // `claimed` units the claims on THIS kit asked for; `short` whole units missing on
                    // them before `queued` nets them (Make Next's own pre-netting count).
                    let _ = entry.insert("claimed", f64::from(item.claimed()));
                    let _ = entry.insert("short", i64::from(item.short()));
                    let mut recipes = VarArray::new();
                    if let Some(recipe_list) = item.recipes() {
                        for recipe in recipe_list.iter() {
                            let mut recipe_row = VarDictionary::new();
                            let _ = recipe_row.insert("recipe_id", recipe.recipeId().unwrap_or(""));
                            let _ = recipe_row
                                .insert("output_per_pass", f64::from(recipe.outputPerPass()));
                            let _ = recipe_row
                                .insert("inputs", &material_amounts_to_array(recipe.inputs()));
                            recipes.push(&recipe_row.to_variant());
                        }
                    }
                    let _ = entry.insert("recipes", &recipes);
                    items.push(&entry.to_variant());
                }
            }
            let _ = row.insert("items", &items);
            kit_needs.push(&row.to_variant());
        }
    }
    let _ = dict.insert("kit_needs", &kit_needs);
    // The stock left after every queued order's claims, one `{material_id, amount}` per material the
    // band holds or any recipe reads - what a picker's summed recipe inputs are compared with.
    let _ = dict.insert(
        "materials_free",
        &material_amounts_to_array(cohort.materialsFree()),
    );

    // **ONE ROW PER RECIPE, ALWAYS**, and `reason` + `severity` are the contract rather than
    // `available`: "Not needed yet" is a SHRUG and "Short 4.9 bone" is a PROBLEM, and a client
    // deriving both from a boolean cannot tell them apart.
    let mut craft_offers = VarArray::new();
    if let Some(offers) = cohort.craftOffers() {
        for offer in offers.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("recipe_id", offer.recipeId().unwrap_or(""));
            let _ = row.insert("display_name", offer.displayName().unwrap_or(""));
            // "kit" | "tool" | "stock" — the three groups the ledger is one table in.
            let _ = row.insert("group", offer.group().unwrap_or(""));
            // The equipment id this recipe makes, `""` for a material recipe — the JOIN key onto
            // `equipment_batches`.
            let _ = row.insert("output_item_id", offer.outputItemId().unwrap_or(""));
            let _ = row.insert("available", offer.available());
            let _ = row.insert("reason", offer.reason().unwrap_or(""));
            let _ = row.insert("severity", offer.severity().unwrap_or(""));
            let _ = row.insert("shortfalls", &shortfalls_to_array(offer.shortfalls()));
            let _ = row.insert("output_grade", offer.outputGrade().unwrap_or(""));
            let _ = row.insert("on_bench", offer.onBench());
            // No `outputTierName` / `outputTierRank` / `ownedNote` is on the wire: the ledger groups by group and item, never by tier, its Owned cell carries no
            // tier word, and which tier the band holds is the recipe popup's `owned_at_tier`.
            // **ONE LEDGER ROW PER ITEM, ITS RECIPES BEHIND A LINK.** Several offers share one
            // `output_item_id`; the client groups them into one row and these five are what that
            // row's recipe popup and its Make picker read. All RESOLVED SIM-SIDE — the client never
            // picks the suggested recipe, never spells a stat and never divides a durability.
            //
            // The recipe's short name among its siblings ("Bone", "Flint"); `""` on a sole recipe.
            let _ = row.insert("recipe_label", offer.recipeLabel().unwrap_or(""));
            // What this recipe would make from this band's store ("26 attack"); `""` for a bench
            // tool and for a material output.
            let _ = row.insert("makes", offer.makes().unwrap_or(""));
            // How long one fresh unit at this recipe's tier lasts ("175 blows"); `""` on a material.
            let _ = row.insert("lasts", offer.lasts().unwrap_or(""));
            // EXACTLY ONE offer per row is true: the recipe the row's cells show and the picker
            // opens on.
            let _ = row.insert("suggested", offer.suggested());
            // Units owned at THIS recipe's tier, or `-1` when every recipe for the item makes the
            // same tier and no count per recipe exists (`OWNED_AT_TIER_UNATTRIBUTED`). `-1` is not
            // "none": `0` is a real count.
            let _ = row.insert("owned_at_tier", offer.ownedAtTier() as i64);
            // The Make/Queue button's gate: every craft the recipe needs is known. Materials and
            // tools do not gate it — `available` is "a pass can run now".
            let _ = row.insert("queueable", offer.queueable());
            // The material id a stock recipe makes (`hurdles`), `""` for equipment - the join key
            // onto a craft suggestion whose `item_id` names a material.
            let _ = row.insert("output_material_id", offer.outputMaterialId().unwrap_or(""));
            craft_offers.push(&row.to_variant());
        }
    }
    let _ = dict.insert("craft_offers", &craft_offers);

    // **THE LIFE METER IS A FUEL GAUGE, NOT A PERFORMANCE METER.** A spear at 34% is exactly as
    // deadly as one at 100%, so `life` reads in the item's OWN USE QUANTA and never in percent, and
    // the noun those quanta are counted in is resolved sim-side off the item's `wear.per`. A client
    // must not map quanta to English, and must not draw a percentage of its own beside them.
    let mut equipment_batches = VarArray::new();
    if let Some(batches) = cohort.equipmentBatches() {
        for batch in batches.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("item_id", batch.itemId().unwrap_or(""));
            let _ = row.insert("tier_id", batch.tierId().unwrap_or(""));
            let _ = row.insert("grade", batch.grade().unwrap_or(""));
            // **`count == 0` MEANS THE BAND OWNS NONE**, and it is the only honest ownership test:
            // a batch that runs out of units is removed, so worn-out and never-made both read 0
            // here and are told apart by `life` alone.
            let _ = row.insert("count", batch.count() as i64);
            let _ = row.insert("remaining", batch.remaining() as f64);
            let _ = row.insert("quanta_left", batch.quantaLeft() as f64);
            let _ = row.insert("quantum_noun", batch.quantumNoun().unwrap_or(""));
            let _ = row.insert("life", batch.life().unwrap_or(""));
            let _ = row.insert("life_severity", batch.lifeSeverity().unwrap_or(""));
            equipment_batches.push(&row.to_variant());
        }
    }
    let _ = dict.insert("equipment_batches", &equipment_batches);

    // **THE BAND'S ROAD-KEEPING BILL** (arc #532) — the `roadwork` twins of `fodder_need` and the
    // material bill above, summed by the sim over the road tiles THIS BAND KEEPS.
    //
    // ⛔ **THE CATCHMENT IS THE JOB, NOT THE GROUND UNDER THE CAMP.** This block said the bill was
    // summed *"over the roads under this band's OWN tile"*, and that a band was *"served by a road
    // while standing on one of its tiles"* — the stored-path model the per-tile rebuild replaced. A
    // tile's keeper is the band that GRADED OR PAVED it, wherever that band has since walked:
    // `route_keeping_claims` walks `kept_by(band)` and never reads the band's position. Under the
    // retired reading a player moves camp to escape a bill that follows them regardless.
    //
    // ⛔ **AND THERE IS NO CO-PAYMENT TO REPRESENT.** `Road::keeper` is ONE band and
    // `road_verb_refusal` rejects `grade` / `pave` outright on a tile another band already keeps, so
    // *"several bands may stand on one road and each pays a part"* describes a state the world cannot
    // hold. What distance costs is a PRICE (`keeper_remoteness`), never a share.
    //
    // **THE SIM SUMS IT AND THE CLIENT MUST NOT.** `routes` rows are fog-filtered, so a road out of
    // sight would silently drop out of a client-side total the band still owes for — the identical
    // rule `fodder_need` carries, load-bearing for the identical reason.
    //
    //   `roadwork_demand`    = the summed stamped bill of the tiles this band keeps. Summed BEFORE
    //                          the head-count gate, so a band with nobody on `roadwork` publishes the
    //                          bill it is FAILING to pay rather than a reassuring zero. It is the
    //                          alarm.
    //   `roadwork_supplied`  = what this band's keepers paid into those tiles this turn. It is its
    //                          own contribution and it is also the whole of each tile's, one band
    //                          keeping a tile and never two.
    //   `roadwork_shortfall` = demand - supplied, and that identity holds verbatim here as it does
    //                          on the `RouteState` row, so nothing downstream re-derives it.
    let _ = dict.insert("roadwork_demand", cohort.roadworkDemand() as f64);
    let _ = dict.insert("roadwork_supplied", cohort.roadworkSupplied() as f64);
    let _ = dict.insert("roadwork_shortfall", cohort.roadworkShortfall() as f64);

    // ⛔ **THERE IS NO `quarrywork` TRIPLE** (`docs/plan_site_crews.md` §4): a working is kept by its
    // own `extract` crew, and its bill rides the `deposits` row.
    // --- THE TWO STANDING POOLS' TABLES OF EQUIPMENT (`docs/plan_pool_toe.md` §4) -----------------
    // One row per `(pool, item)`: what a pool's OWN SITES require this turn, and what the band's
    // band-wide settlement handed it. **This is where a pool's gear is stated now** — a pool row's
    // `kit_id` publishes `""` and its `kit_workers_holding` equals its `workers` (the *nothing to be
    // short of* reading), because a pool's tools are derived per SITE at that site's rung and a
    // Roadwork pool keeping a dirt road and a paved road wants two tools where one kit id has room
    // for one.
    //
    // ⛔ **AN ABSENT ROW AND A FILLED ROW ARE DIFFERENT SENTENCES.** A line exists only where
    // `required > 0`, and a pool whose requirement was fully met KEEPS its line with
    // `filled == required`. So *"this pool wants nothing of this item"* is the line being ABSENT and
    // *"it wanted some and got all of it"* is `filled == required` — a reader that collapses the two
    // (by dropping filled rows on decode, say) destroys the only distinction the vector carries.
    // Nothing is filtered here; the client decides what to render.
    //
    // **`required` is NEVER 0**, by the rule above, so a readout may divide by it; `filled` is a
    // float because the settlement divides a tier proportionally when the stock cannot cover it, and
    // `0` there is a pool the settlement reached with nothing (its sites work bare on that line).
    let pool_toe = pool_toe_to_array(cohort.poolToe());
    let _ = dict.insert("pool_toe", &pool_toe);

    // --- WHAT EACH KEEPING POOL DID NOT USE (issue #715) ------------------------------------------
    // One row per KEEPING pool, stating how many of the keepers assigned to it the turn's bill did
    // not consume — the number a *step this pool down* mark is drawn off.
    //
    // ⛔ **THE SIM SAYS IT AND THE CLIENT MUST NOT WORK IT OUT.** A card's own `supply` figure is a
    // projection off a NOTIONAL kit: it knows neither which tools the band's settlement actually
    // handed this pool, nor that leftover hands are put back BARE onto sites still carrying a
    // deficit. A client-side *this keeper is idle* is wrong in exactly the cases that top-up exists
    // for — the sim has that keeper working. `idle_keepers` is struck AFTER the top-up, so it means
    // *these people did nothing at all this turn*.
    //
    // **IN KEEPERS, AND FRACTIONAL** — `1.68` keepers left standing is an ordinary reading, not a
    // rounding artefact, because a pool's share arithmetic is continuous.
    //
    // **A ROW EXISTS FOR EVERY KEEPING POOL, STAFFED OR NOT** — unlike `pool_toe`'s, which exists
    // only where something is required. Three keepers on `roadwork` with no road kept are three
    // idle keepers, and that is the commonest reading there is, so a reader never has to tell
    // an absent row from a zero one.
    //
    // ⛔ **`idle_keepers` IS MEANINGLESS WITHOUT `keepers`, SO BOTH RIDE OUT TOGETHER.** The idle
    // figure was struck against the head count this pool held when the TURN SETTLED it, and a labor
    // row is edited the instant the player presses the stepper, OUTSIDE the turn — so between a
    // press and the next resolution the band's row already carries the new count while
    // `idle_keepers` still describes the old one. A reader projecting a live edit takes
    // `idle_keepers + (its own current head count - keepers)`, floored at zero, and one that reads
    // the band's row as the basis instead subtracts the pending count from itself and projects
    // nothing at all. `keepers` is the anchor that makes the projection possible; the two are
    // written at one seam in the sim and are decoded at one seam here.
    let mut pool_crew = VarArray::new();
    if let Some(lines) = cohort.poolCrew() {
        for line in lines.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("pool", line.pool().unwrap_or_default());
            let _ = row.insert("idle_keepers", line.idleKeepers() as f64);
            let _ = row.insert("keepers", line.keepers() as f64);
            pool_crew.push(&row.to_variant());
        }
    }
    let _ = dict.insert("pool_crew", &pool_crew);
    // --- WHAT CROSSED THIS BAND'S STORE, BY CAUSE (issue #731) -------------------------------------
    // One row per (good, rating, direction, cause, counterparty, party), on the per-turn window the
    // eight `transfer_*_turn` arms are on. For `provisions` and `fodder` the rows summed per
    // (link, direction) equal those arms; for a material they are its only transfer account, one row
    // per RATING — a surface sums one material's ratings for its summary line, never two materials.
    //
    // The codes are the schema's (`TransferCrossingState` in `snapshot.fbs`):
    //   direction  0 in, 1 out
    //   link       0 local, 1 route
    //   cause      0 pooled, 1 dowry_out, 2 dowry_in, 3 shipment_out, 4 shipment_in, 5 party_home,
    //              6 party_provisions, 7 shipment_returned (undelivered cargo coming home, naming
    //              the destination its shipment_out named), 8 party_defected (another people's
    //              party joined this band with what it carried, naming the band it came from)
    // ⛔ A POOLED ROW NEVER NAMES A COUNTERPARTY (`counterparty_band_id == 0`) — the invariant, not a
    // gap. `party_id` is the carrying party's `band_id` (0 = none), the key one shipment groups by.
    // Always inserted (empty array when absent) so the band dict has a stable shape.
    let mut transfer_crossings = VarArray::new();
    if let Some(crossings) = cohort.transferCrossings() {
        for crossing in crossings.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("commodity", crossing.commodity().unwrap_or_default());
            // A material's exact reading per axis, in its DECLARED order — the `material_batches`
            // shape. Empty for provisions and fodder.
            let mut readings = VarArray::new();
            if let Some(list) = crossing.readings() {
                for reading in list.iter() {
                    let mut entry = VarDictionary::new();
                    let _ = entry.insert("axis", reading.axis().unwrap_or(""));
                    let _ = entry.insert("value", reading.value() as f64);
                    let _ = entry.insert("band_name", reading.bandName().unwrap_or(""));
                    readings.push(&entry.to_variant());
                }
            }
            let _ = row.insert("readings", &readings);
            let _ = row.insert("direction", crossing.direction() as i64);
            let _ = row.insert("link", crossing.link() as i64);
            let _ = row.insert("cause", crossing.cause() as i64);
            let _ = row.insert("counterparty_band_id", crossing.counterpartyBandId() as i64);
            // Empty with a non-zero id = a band the sim can no longer name; render `Band #<id>`.
            let _ = row.insert(
                "counterparty_name",
                crossing.counterpartyName().unwrap_or_default(),
            );
            let _ = row.insert(
                "counterparty_faction",
                crossing.counterpartyFaction() as i64,
            );
            let _ = row.insert("party_id", crossing.partyId() as i64);
            // The store tile the goods crossed through (#1077); read `has_store` first.
            let _ = row.insert("has_store", crossing.hasStore());
            let _ = row.insert("store_x", i64::from(crossing.storeX()));
            let _ = row.insert("store_y", i64::from(crossing.storeY()));
            let _ = row.insert("amount", crossing.amount() as f64);
            transfer_crossings.push(&row.to_variant());
        }
    }
    let _ = dict.insert("transfer_crossings", &transfer_crossings);

    // --- THIS BAND'S OWN POOLING LINKS, AND ITS NETWORK'S SPAN (issue #731) -----------------------
    // Every supply-network link the balancer formed with this band this turn — its DIRECT links, not
    // every member of `supply_network_id`. `rung_id` joins the ladder's route rung rows
    // (`"route:trail"`); `""` = some tile on the run has no kept road. The span is the longest link
    // in the band's whole network (0 = no network) — the distance the links actually reached, not
    // the config's free reach.
    let mut pooling_links = VarArray::new();
    if let Some(links) = cohort.poolingLinks() {
        for link in links.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("band_id", link.bandId() as i64);
            let _ = row.insert("distance_tiles", link.distanceTiles() as i64);
            let _ = row.insert("rung_id", link.rungId().unwrap_or_default());
            pooling_links.push(&row.to_variant());
        }
    }
    let _ = dict.insert("pooling_links", &pooling_links);
    let _ = dict.insert(
        "supply_network_span_tiles",
        cohort.supplyNetworkSpanTiles() as i64,
    );
    // What the people NEEDED to eat this turn, and how much of it they went without. `food_consumption`
    // is what they ATE — short of need when the larder was short at meal time, which is before the
    // turn's take lands — so a Food line reading `income − consumption` alone looks healthy while
    // the band starves. `food_shortfall > 0` is this turn's hunger.
    let _ = dict.insert("food_need", cohort.foodNeed() as f64);
    let _ = dict.insert("food_shortfall", cohort.foodShortfall() as f64);
    // THE FOOD THAT ROTTED THIS TURN (#706): the larder's food past its keeping class's shelf life
    // plus any caravan pack that rotted on the walk home. A loss term of the ledger, a plain `f64` read —
    // the sim's answer, never re-derived. 0 on a turn nothing rotted → the Food
    // breakdown omits the row. The full identity is now
    //     larder_delta == food_income − food_consumption − food_spoiled
    //                     − food_left_behind + transfer_received − transfer_sent
    let _ = dict.insert("food_spoiled", cohort.foodSpoiled() as f64);
    // THE BAND'S STOOD-DOWN PARTIES STILL WALKING HOME (#706). A far posting that ends hands nothing
    // over at once: the hands walk home, carrying the load. These outlive the row, so they are the
    // band's, not any work row's. All 0 = nobody walking home.
    //   homeward_workers      — hands on the way home: NOT idle (`idle_workers` already excludes
    //                           them) and on no row; they rejoin the pool the turn they arrive.
    //   homeward_food         — the food they carry, GROSS (before the walk's rot).
    //   homeward_food_spoils  — of that, what rots before it lands (struck as `food_spoiled` on
    //                           the arrival turn).
    //   homeward_next_load_in — turns until the soonest load lands; 0 = no load on the way home.
    //   homeward_all_home_in  — turns until the last hand is back; 0 = nobody walking home.
    let _ = dict.insert("homeward_workers", i64::from(cohort.homewardWorkers()));
    let _ = dict.insert("homeward_food", f64::from(cohort.homewardFood()));
    let _ = dict.insert(
        "homeward_food_spoils",
        f64::from(cohort.homewardFoodSpoils()),
    );
    let _ = dict.insert(
        "homeward_next_load_in",
        i64::from(cohort.homewardNextLoadIn()),
    );
    let _ = dict.insert(
        "homeward_all_home_in",
        i64::from(cohort.homewardAllHomeIn()),
    );
    // THE LONG MOVE (#732), in food-unit load:
    //   move_ferry_reach_tiles — how far a move may go and keep everything; a move FARTHER sheds the
    //                     band down to what its workers can carry and what is left behind is lost.
    //   long_move_leaves_food / _items / _materials — the sim's own forecast of that shedding, by
    //                     the same function the move runs. The client NEVER mirrors the rule; all 0
    //                     when the band fits (and on a detached party).
    //   food_left_behind — food a long move left behind since the last turn frame: a loss term of the
    //                     larder identity, read exactly as `food_spoiled` is.
    let _ = dict.insert(
        "move_ferry_reach_tiles",
        i64::from(cohort.moveFerryReachTiles()),
    );
    // The band's messenger reach in tiles (global config, echoed on every row): a station host
    // within it reports the same turn.
    let _ = dict.insert("comm_range_tiles", i64::from(cohort.commRangeTiles()));
    // The band's leader (#859): the chief's name, or the council speaker's; `leader_kind` is 0 none,
    // 1 chief, 2 elders' council. `leadership_practice` / `leadership_threshold` are the "N of M" of
    // the practice toward one. Own bands only - a foreign row carries the defaults.
    let _ = dict.insert("leader_name", cohort.leaderName().unwrap_or(""));
    let _ = dict.insert("leader_kind", i64::from(cohort.leaderKind()));
    // A leader's reach (#870): people the leader runs well vs the band's people (0/0 = no leader).
    let _ = dict.insert("leader_reach", f64::from(cohort.leaderReach()));
    let _ = dict.insert("leader_load", f64::from(cohort.leaderLoad()));
    let _ = dict.insert(
        "leadership_practice",
        f64::from(cohort.leadershipPractice()),
    );
    let _ = dict.insert(
        "leadership_threshold",
        f64::from(cohort.leadershipThreshold()),
    );
    // The banks by kind of leader (#956): the band's and its tribe's, each `[{specialty,
    // specialty_word, practice, threshold}]`, Civic included. Own bands only.
    let mut leader_banks = VarArray::new();
    for row in cohort.leaderBanks().into_iter().flatten() {
        leader_banks.push(&leader_bank_to_dict(row).to_variant());
    }
    let _ = dict.insert("leader_banks", &leader_banks);
    let mut tribe_leader_banks = VarArray::new();
    for row in cohort.tribeLeaderBanks().into_iter().flatten() {
        tribe_leader_banks.push(&leader_bank_to_dict(row).to_variant());
    }
    let _ = dict.insert("tribe_leader_banks", &tribe_leader_banks);
    // What the leaders over the band give its Religious, Engineer and Education work, kinds above 0:
    // `[{specialty, specialty_word, help, from_band_leader, from_tribe_leader}]`.
    let mut leader_help = VarArray::new();
    for row in cohort.leaderHelp().into_iter().flatten() {
        let mut entry = VarDictionary::new();
        let _ = entry.insert("specialty", row.specialty().unwrap_or_default());
        let _ = entry.insert("specialty_word", row.specialtyWord().unwrap_or_default());
        let _ = entry.insert("help", f64::from(row.help()));
        let _ = entry.insert("from_band_leader", f64::from(row.fromBandLeader()));
        let _ = entry.insert("from_tribe_leader", f64::from(row.fromTribeLeader()));
        leader_help.push(&entry.to_variant());
    }
    let _ = dict.insert("leader_help", &leader_help);
    // `leadership_practice` split by source, for the split bar; they sum to it.
    let _ = dict.insert(
        "leadership_from_builds",
        f64::from(cohort.leadershipFromBuilds()),
    );
    let _ = dict.insert(
        "leadership_from_splits",
        f64::from(cohort.leadershipFromSplits()),
    );
    let _ = dict.insert(
        "leadership_from_herd",
        f64::from(cohort.leadershipFromHerd()),
    );
    let _ = dict.insert(
        "leadership_from_stages",
        f64::from(cohort.leadershipFromStages()),
    );
    let _ = dict.insert(
        "leadership_from_tribe",
        f64::from(cohort.leadershipFromTribe()),
    );
    // PROGRESS TOWARD A TRIBE (#861), own bands only: `tribe_threshold` the banked points that make
    // a pair close; `tribe_weights` the most each input can add per turn; `tribe_pairs` one row per
    // band living with this one, each with its banked `points` and per-turn `contribution`.
    let _ = dict.insert("tribe_threshold", f64::from(cohort.tribeThreshold()));
    let _ = dict.insert(
        "tribe_weights",
        &tribe_closeness_to_dict(cohort.tribeWeights()),
    );
    let mut tribe_pairs = VarArray::new();
    if let Some(pairs) = cohort.tribePairs() {
        for pair in pairs.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("partner_band", pair.partnerBand() as i64);
            let _ = row.insert("partner_name", pair.partnerName().unwrap_or(""));
            let _ = row.insert("points", f64::from(pair.points()));
            let _ = row.insert("partner_has_leader", pair.partnerHasLeader());
            let _ = row.insert(
                "contribution",
                &tribe_closeness_to_dict(pair.contribution()),
            );
            tribe_pairs.push(&row.to_variant());
        }
    }
    let _ = dict.insert("tribe_pairs", &tribe_pairs);
    // THE FORMED TRIBE, on every own member band (chiefless ones included): `tribe_name` is empty for a
    // band in no tribe; `tribe_member_names` lists the bands, largest first; `tribe_leader_kind` is
    // 0 none, 1 paramount chief, 2 council of chiefs, and `tribe_leader_name` the chief or speaker.
    let _ = dict.insert("tribe_name", cohort.tribeName().unwrap_or(""));
    let mut tribe_members = VarArray::new();
    if let Some(names) = cohort.tribeMemberNames() {
        for name in names.iter() {
            tribe_members.push(&GString::from(name).to_variant());
        }
    }
    let _ = dict.insert("tribe_member_names", &tribe_members);
    let _ = dict.insert("tribe_leader_name", cohort.tribeLeaderName().unwrap_or(""));
    // The tribe's one scouting range (tiles past the local range), the same on every member band.
    let _ = dict.insert(
        "tribe_scouting_range",
        i64::from(cohort.tribeScoutingRange()),
    );
    let _ = dict.insert("tribe_leader_kind", i64::from(cohort.tribeLeaderKind()));
    // THE TRIBE ON SCREEN (#863), every own member band: `tribe_id` the tribe's durable id (0 = in no
    // tribe); `tribe_member_bands` the member `BandId`s, parallel to `tribe_member_names`;
    // `tribe_levy_ceiling` 0 not in a tribe, 1 none, 2 low, 3 normal, 4 high; `tribe_works` one dict
    // `{ x, y, branch, target_rung, priority, bands, workers }` per work in the order added (`priority`
    // the lowercase word, `bands` the carrying `BandId`s nearest first, `workers` the heads on them);
    // `tribe_proposal` the leader's offer `{ key, kind, text, tile_x, tile_y, for_band, title, purpose }` (an empty `key`
    // is no proposal; the same dict on every member).
    let _ = dict.insert("tribe_id", cohort.tribeId() as i64);
    let mut tribe_member_bands = VarArray::new();
    if let Some(bands) = cohort.tribeMemberBands() {
        for band in bands.iter() {
            tribe_member_bands.push(&(band as i64).to_variant());
        }
    }
    let _ = dict.insert("tribe_member_bands", &tribe_member_bands);
    let _ = dict.insert("tribe_levy_ceiling", i64::from(cohort.tribeLevyCeiling()));
    let mut tribe_works = VarArray::new();
    if let Some(works) = cohort.tribeWorks() {
        for work in works.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("x", i64::from(work.x()));
            let _ = row.insert("y", i64::from(work.y()));
            let _ = row.insert("branch", work.branch().unwrap_or_default());
            let _ = row.insert("target_rung", work.targetRung().unwrap_or_default());
            let _ = row.insert(
                "priority",
                match work.priority() {
                    fb::SourcePriority::High => "high",
                    fb::SourcePriority::Low => "low",
                    _ => "normal",
                },
            );
            let mut carriers = VarArray::new();
            if let Some(bands) = work.bands() {
                for band in bands.iter() {
                    carriers.push(&i64::from(band).to_variant());
                }
            }
            let _ = row.insert("bands", &carriers);
            let _ = row.insert("workers", i64::from(work.workers()));
            tribe_works.push(&row.to_variant());
        }
    }
    let _ = dict.insert("tribe_works", &tribe_works);
    let mut tribe_proposal = VarDictionary::new();
    if let Some(proposal) = cohort.tribeProposal() {
        let _ = tribe_proposal.insert("key", proposal.key().unwrap_or_default());
        let _ = tribe_proposal.insert("kind", proposal.kind().unwrap_or_default());
        let _ = tribe_proposal.insert("text", proposal.text().unwrap_or_default());
        let _ = tribe_proposal.insert("tile_x", i64::from(proposal.tileX()));
        let _ = tribe_proposal.insert("tile_y", i64::from(proposal.tileY()));
        let _ = tribe_proposal.insert("for_band", proposal.forBand() as i64);
        let _ = tribe_proposal.insert("title", proposal.title().unwrap_or_default());
        let _ = tribe_proposal.insert("purpose", proposal.purpose().unwrap_or_default());
    }
    let _ = dict.insert("tribe_proposal", &tribe_proposal);
    // A CITY GROWS OUT OF A TRIBE (#865), every own ward band: `city_id` (0 = not a ward), `city_name`,
    // `city_ward_bands` / `city_ward_names` (parallel, sim order), `city_mayor_name`, `city_mayor_kind`
    // (0 none, 1 mayor, 2 city assembly), `city_stage_{id,label,icon}`, the decay clock
    // `city_failing_turns` / `city_grace_turns`, `city_short_of` (bits: 1 people, 2 granary, 4 food,
    // 8 belief), the join clock of a band that is not a ward (`city_join_turns`, `city_join_offer`,
    // `city_join_target`) and `ward_focus` (0 none, 1 food, 2 crafts, 3 learning, 4 belief).
    let _ = dict.insert("city_id", cohort.cityId() as i64);
    let _ = dict.insert("city_name", cohort.cityName().unwrap_or(""));
    let mut city_ward_bands = VarArray::new();
    if let Some(bands) = cohort.cityWardBands() {
        for band in bands.iter() {
            city_ward_bands.push(&(band as i64).to_variant());
        }
    }
    let _ = dict.insert("city_ward_bands", &city_ward_bands);
    let mut city_ward_names = VarArray::new();
    if let Some(names) = cohort.cityWardNames() {
        for name in names.iter() {
            city_ward_names.push(&GString::from(name).to_variant());
        }
    }
    let _ = dict.insert("city_ward_names", &city_ward_names);
    let _ = dict.insert("city_mayor_name", cohort.cityMayorName().unwrap_or(""));
    let _ = dict.insert("city_mayor_kind", i64::from(cohort.cityMayorKind()));
    let city_stage = cohort.cityStage();
    let _ = dict.insert(
        "city_stage_id",
        city_stage.and_then(|s| s.id()).unwrap_or(""),
    );
    let _ = dict.insert(
        "city_stage_label",
        city_stage.and_then(|s| s.label()).unwrap_or(""),
    );
    let _ = dict.insert(
        "city_stage_icon",
        city_stage.and_then(|s| s.icon()).unwrap_or(""),
    );
    let _ = dict.insert("city_failing_turns", i64::from(cohort.cityFailingTurns()));
    let _ = dict.insert("city_grace_turns", i64::from(cohort.cityGraceTurns()));
    let _ = dict.insert("city_short_of", i64::from(cohort.cityShortOf()));
    let _ = dict.insert("city_join_turns", i64::from(cohort.cityJoinTurns()));
    let _ = dict.insert("city_join_offer", cohort.cityJoinOffer());
    let _ = dict.insert("city_join_target", cohort.cityJoinTarget() as i64);
    let _ = dict.insert("ward_focus", i64::from(cohort.wardFocus()));
    // The join clock echoed: the city's name and the turns until the band joins on its own (0 = no clock).
    let _ = dict.insert(
        "city_join_target_name",
        cohort.cityJoinTargetName().unwrap_or(""),
    );
    let _ = dict.insert(
        "city_join_turns_left",
        i64::from(cohort.cityJoinTurnsLeft()),
    );
    // The settlement's progress toward its NEXT stage: `settlement_progress` is a dict (empty
    // `stage_id` = nothing to show; a `*_need` of 0 = the stage does not ask that criterion).
    let _ = dict.insert(
        "settlement_progress",
        &settlement_progress_dict(cohort.settlementProgress()),
    );
    // **THE MILITIA CARD** (`docs/plan_battles.md`): the militia count, the soldiers this band's tribe
    // or city levies from it and the guard that levies them, the two TOE tables and the armed / short
    // headcounts.
    let _ = dict.insert("militia", i64::from(cohort.militia()));
    // The most a war party from this band can take this turn: min(militia, workers to spare).
    let _ = dict.insert("war_party_max", i64::from(cohort.warPartyMax()));
    // Camp Strength: home guard on the roll plus the militia a muster would field, armed from the camp shelf.
    let _ = dict.insert("camp_strength", i64::from(cohort.campStrength()));
    let _ = dict.insert("guard_strength", i64::from(cohort.guardStrength()));
    // Workers not already soldiers: the bound on a recon follow party.
    let _ = dict.insert("spare_workers", i64::from(cohort.spareWorkers()));
    // Fighting soldiers standing in this band's camp, whatever their home band.
    let _ = dict.insert("stationed_soldiers", i64::from(cohort.stationedSoldiers()));
    // The band's last camp battle (#975): `has_last_battle` false = none fought. `last_battle_killed` /
    // `_wounded` are the camp side's whole count, `last_battle_militia_*` the militia group's alone;
    // `militia_can_answer` is the militia the muster would call now.
    let _ = dict.insert("has_last_battle", cohort.hasLastBattle());
    let _ = dict.insert("last_battle_id", i64::from(cohort.lastBattleId()));
    let _ = dict.insert("last_battle_turn", i64::from(cohort.lastBattleTurn()));
    let _ = dict.insert("last_battle_killed", i64::from(cohort.lastBattleKilled()));
    let _ = dict.insert("last_battle_wounded", i64::from(cohort.lastBattleWounded()));
    let _ = dict.insert(
        "last_battle_militia_killed",
        i64::from(cohort.lastBattleMilitiaKilled()),
    );
    let _ = dict.insert(
        "last_battle_militia_wounded",
        i64::from(cohort.lastBattleMilitiaWounded()),
    );
    let _ = dict.insert(
        "last_battle_heal_turn",
        i64::from(cohort.lastBattleHealTurn()),
    );
    let _ = dict.insert("militia_can_answer", i64::from(cohort.militiaCanAnswer()));
    // Predators Phase 4 (own bands only): wild packs this people has in sight within
    // `predators.pursuit_radius` of this camp, and whether one has set off for this camp.
    let _ = dict.insert("packs_in_sight", i64::from(cohort.packsInSight()));
    let _ = dict.insert("pack_closing", cohort.packClosing());
    // The other camp of ours the nearest pack in sight here has set off for (a band id), 0 = none.
    let _ = dict.insert("pack_heading_for_band", cohort.packHeadingForBand() as i64);
    let _ = dict.insert("levied_soldiers", i64::from(cohort.leviedSoldiers()));
    let _ = dict.insert(
        "levy_government",
        cohort.levyGovernment().unwrap_or_default(),
    );
    let _ = dict.insert("army_toe", &toe_rows_to_array(cohort.armyToe()));
    let _ = dict.insert("militia_toe", &toe_rows_to_array(cohort.militiaToe()));
    let _ = dict.insert("armed_count", f64::from(cohort.armedCount()));
    let _ = dict.insert("armed_short", f64::from(cohort.armedShort()));
    let _ = dict.insert("militia_short", f64::from(cohort.militiaShort()));
    // The army's and militia's skill level with its tier word ("raw" / "trained" / "seasoned" / "veteran").
    let _ = dict.insert("army_skill", f64::from(cohort.armySkill()));
    let _ = dict.insert(
        "army_skill_tier",
        cohort.armySkillTier().unwrap_or_default(),
    );
    let _ = dict.insert("militia_skill", f64::from(cohort.militiaSkill()));
    let _ = dict.insert(
        "militia_skill_tier",
        cohort.militiaSkillTier().unwrap_or_default(),
    );
    // The most tiles past the local range a scouting range may name (the stepper's ceiling); the
    // local range itself is `move_ferry_reach_tiles`.
    let _ = dict.insert("scouting_range_max", i64::from(cohort.scoutingRangeMax()));
    // Wild predator packs this band's watched ring kept off this turn (0 without scouts).
    let _ = dict.insert("predators_kept_off", i64::from(cohort.predatorsKeptOff()));
    // Tribe leader's reach in member bands, the member count, and the share of an order that
    // reaches this band (0 = nothing to show).
    let _ = dict.insert("tribe_leader_reach", f64::from(cohort.tribeLeaderReach()));
    let _ = dict.insert("tribe_leader_load", f64::from(cohort.tribeLeaderLoad()));
    let _ = dict.insert("orders_carried_out", f64::from(cohort.ordersCarriedOut()));
    let _ = dict.insert(
        "leader_orders_carried_out",
        f64::from(cohort.leaderOrdersCarriedOut()),
    );
    // The posts (#956): who holds the band's, how many leaders it has earned (0: it cannot be given
    // one), who leads its tribe, and the tribe's own leadership bank.
    let _ = dict.insert("leader_id", cohort.leaderId() as i64);
    let _ = dict.insert("leaders_earned", i64::from(cohort.leadersEarned()));
    let _ = dict.insert("tribe_leader_id", cohort.tribeLeaderId() as i64);
    let _ = dict.insert("tribe_leader_acting", cohort.tribeLeaderActing());
    let _ = dict.insert(
        "tribe_leader_acting_turns_left",
        i64::from(cohort.tribeLeaderActingTurnsLeft()),
    );
    let _ = dict.insert(
        "tribe_leadership_practice",
        f64::from(cohort.tribeLeadershipPractice()),
    );
    let _ = dict.insert(
        "tribe_leadership_threshold",
        f64::from(cohort.tribeLeadershipThreshold()),
    );
    // The storage pit is its band's second larder (#709): the ledger's two store terms and the
    // food in the stores the band owns within reach.
    let _ = dict.insert("food_into_store", f64::from(cohort.foodIntoStore()));
    let _ = dict.insert("food_from_store", f64::from(cohort.foodFromStore()));
    // The books' miscount (#712): food lost this turn to the people keeping more granaries and
    // routes than its management room holds. A ledger term, own bands only.
    let _ = dict.insert("food_miscounted", f64::from(cohort.foodMiscounted()));
    let _ = dict.insert(
        "food_in_stores_in_reach",
        f64::from(cohort.foodInStoresInReach()),
    );
    let _ = dict.insert(
        "long_move_leaves_food",
        f64::from(cohort.longMoveLeavesFood()),
    );
    let _ = dict.insert(
        "long_move_leaves_items",
        i64::from(cohort.longMoveLeavesItems()),
    );
    let _ = dict.insert(
        "long_move_leaves_materials",
        f64::from(cohort.longMoveLeavesMaterials()),
    );
    // What the stores in reach would take of that shed instead of losing it (#1077).
    let _ = dict.insert(
        "long_move_stores_food",
        f64::from(cohort.longMoveStoresFood()),
    );
    let _ = dict.insert(
        "long_move_stores_items",
        i64::from(cohort.longMoveStoresItems()),
    );
    let _ = dict.insert(
        "long_move_stores_materials",
        f64::from(cohort.longMoveStoresMaterials()),
    );
    let _ = dict.insert("goods_weathering", f64::from(cohort.goodsWeathering()));
    let _ = dict.insert("food_left_behind", f64::from(cohort.foodLeftBehind()));
    // THIS BAND'S STANDING TOWARD ITS PEOPLE'S HEART (#284, `systems::independence`):
    //   cut_off                — no live tie to any band of the heart.
    //   heart_bond             — strongest tie (0..1) to another heart band; a lone heart band reads 1.0.
    //   heart_last_contact_turn — latest turn a heart tie was refreshed; -1 = no tie at all.
    //   independence_grievance_threshold — config echo: the `grievance` at which a cut-off group
    //                            breaks away (same units as the decoded `grievance`).
    // An unjudged band or a party carries false / 0 / -1; a foreign (redacted) row carries the
    // schema defaults, false / 0 / 0. Both have a zero bond, which is what the panel keys on.
    let _ = dict.insert("cut_off", cohort.cutOff());
    let _ = dict.insert("heart_bond", f64::from(cohort.heartBond()));
    let _ = dict.insert("heart_last_contact_turn", cohort.heartLastContactTurn());
    let _ = dict.insert(
        "independence_grievance_threshold",
        f64::from(cohort.independenceGrievanceThreshold()),
    );

    // **THIS BAND'S OUTFITTING WINDOW**, and it is a fact about ONE band rather than about the world
    // — which is the whole shape of the per-band loadout arc. `open` and `carryCapacity` live here;
    // what stayed on the campaign section is the profile's pick list, its pre-fills and the two
    // carry weights, one per world.
    //
    // **Inserted only when the table rode the frame**, unlike the campaign half's own fields: an
    // absent window and a shut one mean the same thing to the picker (*this band has nothing to
    // outfit*), so there is no third reading for a missing key to be confused with.
    //
    // Decoded HERE rather than at a call site, so the FULL and DELTA paths get it from one place —
    // `populations_to_array` is what both of them run, and the change that matters is `open` going
    // false on the turn advance, which arrives on a delta.
    if let Some(window) = cohort.loadoutWindow() {
        let _ = dict.insert("loadout_window", &loadout_window_to_dict(window));
    }

    dict
}

/// **ONE BAND'S OUTFITTING WINDOW** (`PopulationCohortState.loadoutWindow`) — what the picker draws
/// itself with, and what says which of the two windows this is.
///
/// ⛔ **`parentBandId` DECIDES WHERE THE GEAR COMES FROM.** `0` is a GRANT window: the picks MINT.
/// Non-zero is a TAKE on that band: the picks MOVE gear out of that band's ledger, and each row is
/// also capped by `parent_item_supply` / `parent_material_supply`.
///
/// **ONE CARRY RULE ON BOTH ARMS** (#732): an order's load — `item_carry_weight` × expanded item
/// units + each material's catalogue `carry_weight` × its units (the weights ride `opening_loadout`) — must fit
/// the GOODS ALLOWANCE. `carry_capacity` is the band's WHOLE carry (goods + food) on every window.
/// Where `food_fixed` the larder counts against it and does not yield, so the allowance is
/// `carry_capacity − food_carried`; on a splinter goods load first and food fills the room they
/// leave (`min(food_share, carry_capacity − goods load)`), so the allowance is `carry_capacity`.
///
/// ⛔ **A TAKE'S KIT CAP CANNOT BE DRAWN PER KIT ROW.** The roster maps kits to items almost
/// one-to-one, but `sled` is used by both `big_game` and `trapping` — so what the sim validates is
/// the EXPANDED item list, whole, and a client has to expand the same way before checking
/// `parent_item_supply`. Both supplies are already `holdings + this take's standing units`, so the
/// cap published here is the one the server refuses on.
fn loadout_window_to_dict(window: fb::BandLoadoutWindowState<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    // False once this band's window has shut. It shuts on the TURN ADVANCE and on nothing else —
    // committing a loadout leaves it open, which is what lets a pick be revised.
    let _ = dict.insert("open", window.open());
    // The band's WHOLE carry (goods + food), in food-unit load — the bar's whole width, and the
    // sim's `band_carry_capacity`.
    let _ = dict.insert("carry_capacity", f64::from(window.carryCapacity()));
    // THE BAND'S FOOD, in load. On a splinter (`food_fixed` false) `food_share` is the most it may
    // take and `food_carried` what it holds now — the truth, where a client's
    // `min(food_share, carry_capacity − goods load)` is only an optimistic preview. On a FIXED larder
    // (the opening band, a parent whose grant is still open) both are the larder's mass, and it
    // counts against the carry without yielding: the goods allowance is `carry_capacity −
    // food_carried`.
    let _ = dict.insert("food_share", f64::from(window.foodShare()));
    let _ = dict.insert("food_carried", f64::from(window.foodCarried()));
    let _ = dict.insert("food_fixed", window.foodFixed());
    // THE GOODS ALLOWANCE the server refuses an order above, on every window kind.
    let _ = dict.insert("goods_allowance", f64::from(window.goodsAllowance()));
    // THE ACCEPTED ALLOCATION — the rows this band's last accepted order named, and **what a card
    // opens on**. Empty only for a grant window nobody has ordered against yet.
    //
    // ⛔ **A FRESH SPLINTER'S ARE NOT EMPTY**: the split's default take is kit-denominated and
    // published here, so re-sending it unchanged is an exact no-op. While these were empty on a
    // splinter, an untouched commit ordered *take nothing* and handed the band's dowry back to its
    // parent, an apply being a replacement.
    let _ = dict.insert("kits", &kit_allocations_to_array(window.kits()));
    let _ = dict.insert(
        "materials",
        &material_allocations_to_array(window.materials()),
    );
    // `0` = a grant. Non-zero is the band a take is drawn from, and the client says so on the card.
    let _ = dict.insert("parent_band_id", window.parentBandId() as i64);
    let _ = dict.insert(
        "parent_item_supply",
        &loadout_supply_to_array(window.parentItemSupply()),
    );
    let _ = dict.insert(
        "parent_material_supply",
        &loadout_supply_to_array(window.parentMaterialSupply()),
    );
    // THE KITS THE BAND'S WORK WANTS, measured against an unlimited shelf so the list does not move
    // as the player picks. `count` is whole kits (the unit `set_starting_loadout` orders in);
    // `priority` is the same word a labor row carries. Already ordered High to Low, then nearest.
    let _ = dict.insert(
        "work_kit_wants",
        &work_kit_wants_to_array(window.workKitWants()),
    );
    // THE PARENT'S OWN WORK WANTS on a take window (same row shape), so the take bars can say what
    // the parent's own work wants beside how many it keeps. Empty on a grant window.
    let _ = dict.insert(
        "parent_work_kit_wants",
        &work_kit_wants_to_array(window.parentWorkKitWants()),
    );
    dict
}

/// `[{kit, count, priority}]` rows for a window's work-kit wants (own or the parent's).
fn work_kit_wants_to_array(
    rows: Option<flatbuffers::Vector<'_, flatbuffers::ForwardsUOffset<fb::WorkKitWant<'_>>>>,
) -> VarArray {
    let mut wants = VarArray::new();
    if let Some(rows) = rows {
        for row in rows {
            let mut want = VarDictionary::new();
            let _ = want.insert("kit", row.kit().unwrap_or(""));
            let _ = want.insert("count", i64::from(row.count()));
            let _ = want.insert(
                "priority",
                match row.priority() {
                    fb::SourcePriority::High => "high",
                    fb::SourcePriority::Low => "low",
                    _ => "normal",
                },
            );
            wants.push(&want.to_variant());
        }
    }
    wants
}

/// A take's cap rows — `id -> units`, an `equipment.json` item id on the item supply and a
/// `materials.json` material id on the material one. Empty for a grant window, which mints and is
/// capped by its `carry_capacity` alone.
fn loadout_supply_to_array(
    rows: Option<Vector<'_, ForwardsUOffset<fb::BandLoadoutSupplyRow<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(rows) = rows else {
        return array;
    };
    for row in rows {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", row.id().unwrap_or(""));
        let _ = dict.insert("units", row.units() as i64);
        array.push(&dict.to_variant());
    }
    array
}

/// **WHAT THE STORE ACTUALLY LOST FOR THE JOB IN FLIGHT** — one row per input material, in the
/// recipe's own input order, empty when nothing has been cut yet. It is the WITHDRAWAL rather than
/// the recipe's price, which is the whole point: a clear or a swap spends this pile, and the tool's
/// material efficiency means the book's number would name the wrong loss.
fn drawn_inputs_to_array(
    inputs: Option<Vector<'_, ForwardsUOffset<fb::DrawnInput<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    if let Some(list) = inputs {
        for input in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("material_id", input.materialId().unwrap_or(""));
            let _ = row.insert("amount", input.amount() as f64);
            array.push(&row.to_variant());
        }
    }
    array
}

/// **AN AMOUNT OF EACH OF SEVERAL MATERIALS** — `{material_id, amount}` rows, the shape a kit
/// recipe's per-pass `inputs` and the band's `materials_free` share.
fn material_amounts_to_array(
    amounts: Option<Vector<'_, ForwardsUOffset<fb::MaterialAmount<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    if let Some(list) = amounts {
        for amount in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("material_id", amount.materialId().unwrap_or(""));
            let _ = row.insert("amount", f64::from(amount.amount()));
            array.push(&row.to_variant());
        }
    }
    array
}

/// **WHAT A DRAW IS SHORT, AS A NUMBER** — the shared shape `BenchState` and `CraftOffer` both carry.
/// The panel says *"Short 4.9 bone"*, never *"cannot craft"*, so the arithmetic is done sim-side and
/// this only carries it; `required` is already net of the bench tool's material efficiency.
fn shortfalls_to_array(
    shortfalls: Option<Vector<'_, ForwardsUOffset<fb::MaterialShortfall<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    if let Some(list) = shortfalls {
        for shortfall in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("material_id", shortfall.materialId().unwrap_or(""));
            let _ = row.insert("required", shortfall.required() as f64);
            let _ = row.insert("held", shortfall.held() as f64);
            let _ = row.insert("short", shortfall.short() as f64);
            array.push(&row.to_variant());
        }
    }
    array
}

pub(crate) fn populations_to_array(
    list: flatbuffers::Vector<'_, flatbuffers::ForwardsUOffset<fb::PopulationCohortState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for cohort in list {
        let dict = population_to_dict(cohort);
        let variant = dict.to_variant();
        array.push(&variant);
    }
    array
}

fn generation_to_dict(state: fb::GenerationState<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("id", state.id() as i64);
    let _ = dict.insert("name", state.name().unwrap_or_default());
    let _ = dict.insert("bias_knowledge", fixed64_to_f64(state.biasKnowledge()));
    let _ = dict.insert("bias_trust", fixed64_to_f64(state.biasTrust()));
    let _ = dict.insert("bias_equity", fixed64_to_f64(state.biasEquity()));
    let _ = dict.insert("bias_agency", fixed64_to_f64(state.biasAgency()));
    dict
}

pub(crate) fn generations_to_array(
    list: flatbuffers::Vector<'_, flatbuffers::ForwardsUOffset<fb::GenerationState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in list {
        let dict = generation_to_dict(state);
        let variant = dict.to_variant();
        array.push(&variant);
    }
    array
}

/// One kind's leader bank.
fn leader_bank_to_dict(row: fb::LeaderBankState<'_>) -> VarDictionary {
    let mut entry = VarDictionary::new();
    let _ = entry.insert("specialty", row.specialty().unwrap_or_default());
    let _ = entry.insert("specialty_word", row.specialtyWord().unwrap_or_default());
    let _ = entry.insert("practice", f64::from(row.practice()));
    let _ = entry.insert("threshold", f64::from(row.threshold()));
    entry
}

/// One stores row's `made` / `used` flows.
fn good_flows_to_array(
    flows: Option<Vector<'_, ForwardsUOffset<fb::GoodFlowState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for flow in flows.into_iter().flatten() {
        let mut entry = VarDictionary::new();
        let _ = entry.insert("source", flow.source().unwrap_or(""));
        let _ = entry.insert("amount", f64::from(flow.amount()));
        array.push(&entry.to_variant());
    }
    array
}

#[cfg(test)]
mod cohort_decode_tests {
    use super::*;

    /// THE GAP THIS CLOSES: every preview/UI harness feeds `Hud` a hand-written fixture dict and so
    /// bypasses this decoder entirely. A cohort field can be decoded at the wrong SCALE — or never
    /// decoded at all — and every rendered frame still looks perfect; both have now reached the
    /// running client. `population_to_dict` itself is untestable here (its Godot `Dictionary` cannot
    /// be constructed outside a live engine), which is exactly why the fixed-point conversions live
    /// in `cohort_scalars`: plain Rust over a real FlatBuffer, so the wire scale can be pinned.
    ///
    /// The values are deliberately chosen so a MISSING divide is unmistakable rather than plausible:
    /// they are the numbers from the playtest that caught it, where the panel rendered "9292500
    /// children" for a band of thirty people.
    fn build_cohort(builder: &mut flatbuffers::FlatBufferBuilder<'_>) -> Vec<u8> {
        let cohort = fb::PopulationCohortState::create(
            builder,
            &fb::PopulationCohortStateArgs {
                // The age brackets are WHOLE PEOPLE and sum to `size` by the sim's construction.
                size: 30,
                childrenCount: 9,
                workingAge: 17,
                eldersCount: 4,
                morale: 820_000,
                // == the seven Layer-1 contributions below, which the test asserts.
                moraleDelta: -5_000,
                outputMultiplier: 1_000_000,
                discontentFraction: 250_000,
                grievance: 40_000,
                moraleSettling: 5_000,
                moraleTerrain: -26_000,
                moraleClimate: -6_000,
                moraleUnrest: 11_000,
                moraleCulture: 8_000,
                moraleCohesion: -2_000,
                moraleFreshWater: 5_000,
                cohesionHeadcount: 160,
                cohesionCeiling: 150,
                // The three fertility factors: a band eating short (0.6) off a fat larder (1.5)
                // with its income collapsed (0.25) — the case the model exists for, and the one
                // where all three sit off their neutral 1.0.
                fertilityHunger: 600_000,
                fertilityReserve: 1_500_000,
                fertilityTrend: 250_000,
                fertilityCeiling: 500_000,
                ..Default::default()
            },
        );
        builder.finish(cohort, None);
        builder.finished_data().to_vec()
    }

    #[test]
    fn cohort_scalars_decode_fixed_point() {
        let mut builder = flatbuffers::FlatBufferBuilder::new();
        let bytes = build_cohort(&mut builder);
        let cohort = flatbuffers::root::<fb::PopulationCohortState>(&bytes).expect("valid cohort");
        let scalars = cohort_scalars(cohort);

        // The age brackets are NOT here: they are whole `uint` people on the wire, read straight
        // off the cohort with no divide, and they partition `size` exactly.
        let people = cohort.childrenCount() + cohort.workingAge() + cohort.eldersCount();
        assert_eq!(
            people,
            cohort.size(),
            "age brackets sum to {people}, cohort size is {}",
            cohort.size()
        );

        assert!((scalars.morale - 0.82).abs() < 1e-9);
        assert!((scalars.morale_delta - -0.005).abs() < 1e-9);
        assert!((scalars.output_multiplier - 1.0).abs() < 1e-9);
        assert!((scalars.discontent_fraction - 0.25).abs() < 1e-9);
        assert!((scalars.grievance - 0.04).abs() < 1e-9);
        // The seven signed Layer-1 contributions must sum to the reported morale trend.
        let contributions = scalars.morale_settling
            + scalars.morale_terrain
            + scalars.morale_climate
            + scalars.morale_unrest
            + scalars.morale_culture
            + scalars.morale_cohesion
            + scalars.morale_fresh_water
            + scalars.morale_leadership;
        assert!(
            (contributions - scalars.morale_delta).abs() < 1e-9,
            "contributions {contributions} != morale_delta {}",
            scalars.morale_delta
        );

        // The fertility factors are NEUTRAL AT 1.0 and combine by PRODUCT, not by sum — a band
        // eating short off a fat larder with collapsed income breeds at 0.6 x 1.5 x 0.25 = 22.5% of
        // the base rate. Decoding one raw would read a 250000x fertility bonus.
        assert!((scalars.fertility_hunger - 0.6).abs() < 1e-9);
        assert!((scalars.fertility_reserve - 1.5).abs() < 1e-9);
        assert!((scalars.fertility_trend - 0.25).abs() < 1e-9);
        assert!((scalars.fertility_ceiling - 0.5).abs() < 1e-9);
        let multiplier = scalars.fertility_hunger
            * scalars.fertility_reserve
            * scalars.fertility_trend
            * scalars.fertility_ceiling;
        assert!(
            (multiplier - 0.1125).abs() < 1e-9,
            "fertility multiplier {multiplier} != 0.1125"
        );
    }

    /// A raw-`long` read would leave every one of these at 1e6 scale. This is the assertion that
    /// actually fails when someone adds a Scalar field and forgets the divide.
    #[test]
    fn cohort_scalars_are_never_wire_scale() {
        let mut builder = flatbuffers::FlatBufferBuilder::new();
        let bytes = build_cohort(&mut builder);
        let cohort = flatbuffers::root::<fb::PopulationCohortState>(&bytes).expect("valid cohort");
        let scalars = cohort_scalars(cohort);
        for (name, value) in [
            ("morale", scalars.morale),
            ("morale_delta", scalars.morale_delta),
            ("output_multiplier", scalars.output_multiplier),
            ("discontent_fraction", scalars.discontent_fraction),
            ("grievance", scalars.grievance),
            ("morale_culture", scalars.morale_culture),
            ("morale_cohesion", scalars.morale_cohesion),
            ("morale_fresh_water", scalars.morale_fresh_water),
            ("morale_leadership", scalars.morale_leadership),
            ("morale_war", scalars.morale_war),
            ("fertility_hunger", scalars.fertility_hunger),
            ("fertility_reserve", scalars.fertility_reserve),
            ("fertility_trend", scalars.fertility_trend),
            ("fertility_ceiling", scalars.fertility_ceiling),
        ] {
            assert!(
                value.abs() < 1_000.0,
                "{name} decoded as {value} — that is wire scale, not real units (missing /1e6)"
            );
        }
    }
}
