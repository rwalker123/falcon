//! **Crafting on the wire** — the band's stock, its bench, its offers and its equipment life
//! (`docs/plan_crafting_and_materials.md` §7).
//!
//! # The sim resolves the refusal; the client renders it
//!
//! There is no *"you cannot craft that"* branch in the sim's **resolution** — every refusal is a
//! zero (a zero bench rate, a zero draw, a zero crew), as a bare hand on a mammoth is a
//! sliver rather than a refusal. But a bench that silently does nothing is not an answer, so this module **publishes the
//! refusal as words**: one [`CraftOfferState`] per recipe, always, carrying a resolved `reason` and
//! a `severity`.
//!
//! **"Not needed yet" is a different string and a different severity from a shortage.** One is a
//! shrug and the other is a problem, and a client deriving both from a boolean cannot tell them
//! apart. That is the whole reason the reason is published rather than the inputs to it — the same
//! rule `kitTiers` exists to enforce.
//!
//! # What it costs
//!
//! `craftOffers` is bands × recipes, so everything that is a function of the **recipe alone** is
//! resolved once per capture into a [`CraftOfferPlan`] and the per-band pass only asks the band's
//! own questions: does it know the craft, has it the tool, has it the pile. The per-band pass is
//! then one [`BenchTiers`] per *material* (three, memoized) plus one store total per input row —
//! never a re-walk of the item table or the recipe book. `equipment.md` records capture going from
//! 49.51 ms to 3.15 ms when the estimate tables were retired; this must not give that back.

use std::collections::{BTreeMap, BTreeSet};

use sim_runtime::{
    BenchKitOrderState, BenchOrderState, BenchState, CharacteristicBandState,
    CharacteristicReadingState, CraftKnowledgeState, CraftOfferState, CraftSuggestionSourceState,
    CraftSuggestionState, DrawnInputState, EquipmentBatchState, KitNeedItemState,
    KitNeedRecipeState, KitNeedState, MaterialAmountState, MaterialBatchState, MaterialDefState,
    MaterialShortfallState, RecipeDefState, RecipeInputState, RecipeOutputState,
    SourcePriorityState, OWNED_AT_TIER_UNATTRIBUTED,
};

use crate::{
    components::{
        BandBench, BandEquipment, BuildSource, EquipmentBatch, LocalStore, SourcePriority,
    },
    craft_suggestions::SupplySource,
    crafting::{craft_discovery_id, title_from_id},
    equipment_config::{
        EffectTier, EquipmentConfig, EquipmentStat, EquipmentTier, ItemDefinition, WearQuantum,
    },
    intensification::knows,
    materials_config::MaterialsConfig,
    orders::FactionId,
    recipes_config::{RecipeDef, RecipesConfig},
    resources::DiscoveryProgressLedger,
    scalar::{scalar_from_f32, scalar_zero},
    systems::{bench_tiers, preview_grade, BenchTiers},
};

/// The three severities a craft offer may carry. Opaque presentation tokens the sim never branches
/// on — named here so the one vocabulary has one home.
const SEVERITY_DANGER: &str = "danger";
const SEVERITY_NEUTRAL: &str = "neutral";
const SEVERITY_GOOD: &str = "good";

/// The three severities a life readout may carry. A separate vocabulary from the offers' on
/// purpose: a life bar is a fuel gauge and a craft offer is an invitation, so `good` would mean
/// nothing on one and `healthy` nothing on the other.
pub(crate) const LIFE_HEALTHY: &str = "healthy";
const LIFE_WARN: &str = "warn";
const LIFE_DANGER: &str = "danger";

/// **How two refusals read as one.** *"No crucible · no ore"* — the design's own separator.
const REASON_JOIN: &str = " · ";

/// A recipe row that makes something a party carries.
const GROUP_KIT: &str = "kit";
/// A recipe row that makes a bench tool — a thing that stretches one material.
const GROUP_TOOL: &str = "tool";
/// A recipe row that makes stock rather than kit.
const GROUP_STOCK: &str = "stock";

/// **The row is buildable and the band's stock of the thing is untouched** — a shrug, not a
/// shortage, and the panel dims it. Spelled once here because it is a *contract string*: a client
/// that saw a shortage's wording here would style a non-problem as a problem.
const REASON_NOT_NEEDED: &str = "Not needed yet";

/// **The bench has a job and nobody on it.** A contract string like [`REASON_NOT_NEEDED`], and for
/// the same reason: it is the *normal* state one click after **Make** — the player staffs the bench,
/// so this reads at [`SEVERITY_NEUTRAL`] while every other bench refusal is a problem.
const REASON_NO_SPARE_HANDS: &str = "No spare hands this turn";

/// **Every staffable hand was dealt before the bench was** - the lead of the reason a crewless order
/// publishes, followed by what took them (`"4 holding rows, 2 scouting"`).
const REASON_EVERY_HAND_NEEDED_FIRST: &str = "Every hand is needed first: ";
/// The words for the five things a hand can be dealt to before pass 2, in the order a tie between
/// two of them is broken.
const FIRST_CALL_HOLDING: &str = "holding rows";
const FIRST_CALL_KEEPING: &str = "keeping ground";
const FIRST_CALL_BUILDING: &str = "building";
const FIRST_CALL_SCOUTING: &str = "scouting";
const FIRST_CALL_CRAFTING: &str = "crafting";
/// Between two named kinds in the reason.
const FIRST_CALL_SEPARATOR: &str = ", ";

/// **WHAT TOOK THE HANDS BEFORE PASS 2**, `None` when hands were left over (the order then simply got
/// none: trimmed, or no bare work and no tool) - only the nonzero kinds, largest first.
fn every_hand_needed_first(first: &crate::components::FirstCall) -> Option<String> {
    if first.dealt() == 0 || first.dealt() < first.pool {
        return None;
    }
    let mut kinds = [
        (first.holding, FIRST_CALL_HOLDING),
        (first.keeping, FIRST_CALL_KEEPING),
        (first.building, FIRST_CALL_BUILDING),
        (first.scouting, FIRST_CALL_SCOUTING),
        (first.crafting, FIRST_CALL_CRAFTING),
    ];
    // `sort_by_key` is stable, so equal counts keep the order above.
    kinds.sort_by_key(|(count, _)| std::cmp::Reverse(*count));
    let named: Vec<String> = kinds
        .iter()
        .filter(|(count, _)| *count > 0)
        .map(|(count, word)| format!("{count} {word}"))
        .collect();
    Some(format!(
        "{REASON_EVERY_HAND_NEEDED_FIRST}{}",
        named.join(FIRST_CALL_SEPARATOR)
    ))
}

/// **Nothing is blocking**, so there is no severity to state either. Spelled once so the empty
/// `blocked_reason` and the empty `blocked_severity` cannot drift apart.
const SEVERITY_NONE: &str = "";

/// **The life wording for an item the band has worn out.** Distinct from [`LIFE_NEVER_MADE`]
/// because both read `count 0` — a batch that runs out of units is removed — and *"your sled broke"*
/// is not the same sentence as *"you have never had a sled"*.
const LIFE_WORN_OUT: &str = "Worn out";
/// See [`LIFE_WORN_OUT`]. The band has never held one of these at all.
const LIFE_NEVER_MADE: &str = "Never made";
/// **Owned and unworn.** The end of the "sorted by urgency" list.
const LIFE_UNTOUCHED: &str = "Untouched";

/// Below this many quanta a life reads `~1 <singular> left` rather than `0 <plural> left` — the one
/// rung where the readout says *one*. A stock with any life left has at least *some* use in it, and
/// `0 kills left` on an item that still works is a lie in the alarming direction.
const APPROXIMATELY_ONE: f32 = 1.0;

/// **Everything about a recipe that does not depend on the band** — resolved once per capture and
/// read by every band, because `craftOffers` is bands × recipes and the recipe half of that product
/// is a constant.
pub(crate) struct CraftOfferPlan<'a> {
    id: &'a str,
    recipe: &'a RecipeDef,
    group: &'a str,
    output_item: Option<&'a str>,
    /// The material the bench works — whose tool is consulted and whose bare-handed rate applies.
    bench_material: Option<&'a str>,
    /// `(item id, display name)` of the tool that bounds the craft of [`Self::bench_material`],
    /// when the roster has one. It is what the *"No loom"* refusal names.
    tool: Option<(&'a str, &'a str)>,
    /// **The craft this recipe's OUTPUT bounds**, when the output is a bench tool — the craft line
    /// the tool *stretches*, which is deliberately never the craft of what it is *made from*. It is
    /// what the unlock sentence is about.
    bounds_craft: Option<&'a str>,
    /// The material's own word, capitalized — *Hide*, *Fibre*, *Bone*.
    material_label: String,
    /// **The ledger row this recipe belongs to** ([`RecipeDef::row_key`]) — every recipe making the
    /// same thing shares it, and it is what `suggested` picks one recipe per.
    row_key: Option<&'a str>,
    /// **The row's name** ([`RecipeDef::row_name`]) — the item's own, shared by all its recipes.
    row_name: String,
    /// The recipe's own [`RecipeDef::label`], `""` when it has none.
    label: String,
    /// **Whether a per-recipe owned count means anything for this row** — true exactly when the
    /// recipes making this item make MORE THAN ONE tier between them (spears: `plain` and `flint`).
    /// When every recipe makes the same tier (a fibre basket and a withy basket), the ledger never
    /// recorded which recipe made a unit, so `ownedAtTier` publishes
    /// [`OWNED_AT_TIER_UNATTRIBUTED`] rather than a number it would have to invent.
    counts_by_tier: bool,
}

/// **How many distinct tiers an item's recipes make when a per-recipe count would be invented.**
/// Above this, each recipe's tier holds units a count can be attributed to.
const ONE_TIER: usize = 1;

/// Resolve the recipe-only half of every offer, in book order. One pass per capture.
pub(crate) fn plan_craft_offers<'a>(
    recipes: &'a RecipesConfig,
    equipment: &'a EquipmentConfig,
    materials: &'a MaterialsConfig,
) -> Vec<CraftOfferPlan<'a>> {
    // **Which tiers each item's recipes declare, across the whole book** — a recipe-only fact, so it
    // is struck here once rather than per band. A recipe naming no tier is on a single-tier item
    // (`validate_against` makes the declaration mandatory on any other), so it adds nothing a count
    // could be split by.
    let mut declared_tiers: BTreeMap<&str, BTreeSet<&str>> = BTreeMap::new();
    for (_, recipe) in recipes.recipes() {
        if let (Some(item), Some(tier)) = (recipe.output_equipment_id(), recipe.output_tier_id()) {
            declared_tiers.entry(item).or_default().insert(tier);
        }
    }
    recipes
        .recipes()
        .map(|(id, recipe)| {
            let output_item = recipe.output_equipment_id();
            let bench_material = recipe.bench_material();
            CraftOfferPlan {
                id,
                recipe,
                group: group_of(recipe, equipment),
                output_item,
                bench_material,
                // **The tool is named by its ITEM**, which owns its name — never by a recipe that
                // happens to make it.
                tool: bench_material
                    .and_then(|material| materials.craft_of(material))
                    .and_then(|craft| {
                        equipment
                            .bench_tool_for(craft)
                            .map(|(tool_id, _)| (tool_id, equipment.item_display_name(tool_id)))
                    }),
                bounds_craft: output_item
                    .and_then(|item| equipment.item(item))
                    .and_then(|def| def.bounds_craft()),
                material_label: bench_material.map(title_from_id).unwrap_or_default(),
                row_key: recipe.row_key(),
                row_name: recipe.row_name(equipment),
                label: recipe.label.clone().unwrap_or_default(),
                counts_by_tier: output_item
                    .and_then(|item| declared_tiers.get(item))
                    .is_some_and(|tiers| tiers.len() > ONE_TIER),
            }
        })
        .collect()
}

/// **Which of the ledger's three groups a recipe belongs in.** Derived, never authored: a recipe
/// that makes an item with a `bounds_craft` *is* a tool row, and one that makes only a material
/// *is* a stock row. A `group` key in `recipes.json` would be a second statement of both.
fn group_of(recipe: &RecipeDef, equipment: &EquipmentConfig) -> &'static str {
    match recipe.output_equipment_id() {
        Some(item) => match equipment.item(item).and_then(|def| def.bounds_craft()) {
            Some(_) => GROUP_TOOL,
            None => GROUP_KIT,
        },
        None => GROUP_STOCK,
    }
}

/// **The per-band inputs the whole crafting readout is resolved against**, bundled so the resolution
/// happens in one place rather than at the capture site — the same shape `BandKitLevers` has.
pub(crate) struct BandCraftInputs<'a> {
    /// The ladder, read for the panels a counted material's bench income is stated in.
    pub(crate) ladder: &'a crate::intensification::LadderConfig,
    pub(crate) materials: &'a MaterialsConfig,
    pub(crate) equipment: &'a EquipmentConfig,
    pub(crate) plans: &'a [CraftOfferPlan<'a>],
    /// Which crafts this band's faction knows, by craft id — resolved once per faction per capture
    /// rather than per recipe, because a discovery lookup is a map probe and there are ten recipes
    /// naming three crafts.
    pub(crate) known_crafts: &'a BTreeMap<String, bool>,
    /// **The whole book**, because two readouts need different halves of it: `bench_state` needs the
    /// `crafting` dials (`progress_per_worker_turn` is the one term of the bench's accrual that lives
    /// on no recipe row) and [`crate::systems::bench_material_rate`] needs the recipe rows
    /// themselves. Carrying the tuning alone would force the projection to re-derive the recipe from
    /// [`Self::plans`] and become a second reading of the bench.
    pub(crate) recipes: &'a RecipesConfig,
    /// **The reference job an equipment life gauge is quoted against**, in work units — the ladder's
    /// [`crate::intensification::LadderConfig::reference_build_rung`] `work_cost`, resolved once per capture. See
    /// [`quantum_units_per_noun`] for why a build's wear cannot be counted in its own units.
    pub(crate) reference_build_cost: f32,
    /// **The equipped values that live OUTSIDE `equipment.json`**, for the `makes` line of an item
    /// that declares only its *unequipped* side (the wayfinding gear). See [`EquippedElsewhere`].
    pub(crate) equipped_elsewhere: EquippedElsewhere,
}

/// **The equipped side of each stat whose home is another config** — one home per fact
/// (`equipment.md` → "Which SIDE an effect declares"): `wayfinding` declares the *bare* vantage and
/// the bare party sight, and the equipped values are `labor_config.scout.vantage_range` and
/// `expedition_config.observe_sight_range`.
///
/// Carried here so the crafting ledger's `makes` line resolves them **the way the role cards
/// already do** — `EquipmentConfig::equipped_reference(stat, baseline)`, the arm `rate_tier` takes
/// for an item-declared unequipped side — rather than publishing a blank for the one item whose
/// equipped value the item table does not hold. Filled from `BandKitLevers`, which already carries
/// both for the role cards.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct EquippedElsewhere {
    /// `labor_config.scout.vantage_range` — a posted vantage's equipped reach.
    pub(crate) scout_vantage_range: f32,
    /// `expedition_config.observe_sight_range` — a detached party's equipped observation radius.
    pub(crate) expedition_sight_range: f32,
}

impl EquippedElsewhere {
    /// The equipped baseline for `stat` when its home is another config, `None` for every stat the
    /// item table itself owns the equipped side of. Exhaustive, so a new stat has to say which it is.
    fn baseline_for(&self, stat: EquipmentStat) -> Option<f32> {
        match stat {
            EquipmentStat::ScoutVantageRange => Some(self.scout_vantage_range),
            EquipmentStat::ExpeditionSightRange => Some(self.expedition_sight_range),
            EquipmentStat::Attack
            | EquipmentStat::HuntCarry
            | EquipmentStat::ForageCarry
            | EquipmentStat::ForageHold
            | EquipmentStat::BuildWork
            | EquipmentStat::DepositTake
            | EquipmentStat::Dispersion
            | EquipmentStat::Exposure
            | EquipmentStat::CraftSpeed
            | EquipmentStat::CraftQualityCeiling
            | EquipmentStat::CraftMaterialEfficiency
            | EquipmentStat::Defense => None,
        }
    }
}

/// **The whole crafting half of one cohort's row**, resolved together because the four readouts
/// share the band's store, its ledger and its bench tiers — resolving them apart would walk the same
/// three structures four times.
pub(crate) struct BandCraftState {
    pub(crate) material_batches: Vec<MaterialBatchState>,
    pub(crate) bench: BenchState,
    pub(crate) craft_offers: Vec<CraftOfferState>,
    pub(crate) equipment_batches: Vec<EquipmentBatchState>,
    /// **WHAT THE BENCH IS MAKING, PER TURN, PER MATERIAL** — the forward half of a band's
    /// `material_upkeep_income` (`docs/plan_standing_upkeep.md` §2.7).
    ///
    /// **Struck by [`crate::systems::bench_material_rate`], never here**: the wire row and
    /// the material-shortfall Alert judge the same band's inflow, so they read one producer. It is
    /// resolved on this row rather than beside the band's other ledgers because on the shipped roster
    /// the pen's `hurdles` have **no producer but a bench**, so a ledger without this term would read
    /// zero income for ever for the one material a pen actually eats.
    pub(crate) bench_material_rate: BTreeMap<String, f32>,
    /// **WHAT THE WHOLE QUEUE NEEDS AGAINST THE STOCK ON HAND** — struck once by
    /// [`crate::systems::queue_material_shortfalls`], which both each order's `shortToFinish` and the
    /// suggestions' `shortfalls` read (the suggestions are built after this row, off
    /// [`suggestion_shortfalls`]), so the two cannot spend one pile twice.
    pub(crate) queue_forecast: crate::systems::QueueForecast,
}

pub(crate) fn band_craft_state(
    store: &LocalStore,
    bench: Option<&BandBench>,
    // The hands each bench order lends to next turn's hunt (`MusterPlan::from_bench_orders`),
    // index-aligned with the queue: an order's quoted rate is priced at its crew less its loan.
    lent_by_order: &[u32],
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
) -> BandCraftState {
    // **One `BenchTiers` per MATERIAL, not per recipe.** The tiers are a function of (material,
    // band), so ten recipes over three materials resolve three times.
    let mut tiers_by_material: BTreeMap<&str, BenchTiers> = BTreeMap::new();
    for plan in inputs.plans {
        if let Some(material) = plan.bench_material {
            tiers_by_material
                .entry(material)
                .or_insert_with(|| bench_tiers(material, inputs.materials, inputs.equipment, wear));
        }
    }
    // **THE ORDERS AS THE STAFFING SEES THEM**, struck once: workable, cap, tool.
    let bench_plan = bench.map(|bench| {
        crate::systems::bench_plan(
            bench,
            store,
            inputs.recipes,
            inputs.materials,
            inputs.equipment,
            wear,
        )
    });
    // **THE RECIPE ON THE BENCH** - the first workable order in rank order, else the head - the one
    // the offers' `onBench` flag and `suggested` rule read.
    let running = bench.zip(bench_plan.as_ref()).and_then(|(bench, plan)| {
        plan.rank
            .iter()
            .copied()
            .find(|&index| plan.orders[index].workable)
            .or_else(|| (!bench.orders.is_empty()).then_some(0))
            .map(|index| bench.orders[index].recipe_id.as_str())
    });
    let mut craft_offers: Vec<CraftOfferState> = inputs
        .plans
        .iter()
        .map(|plan| {
            let tiers = plan
                .bench_material
                .and_then(|material| tiers_by_material.get(material).copied())
                .unwrap_or(NO_BENCH_TIERS);
            craft_offer(plan, &tiers, store, wear, inputs, running)
        })
        .collect();
    mark_suggested(&mut craft_offers, inputs.plans, bench);
    let queue_forecast = crate::systems::queue_material_shortfalls(
        bench,
        store,
        inputs.recipes,
        inputs.materials,
        inputs.equipment,
        wear,
    );
    let bench_row = bench_state(
        bench,
        lent_by_order,
        bench_plan.as_ref(),
        store,
        wear,
        inputs,
        &tiers_by_material,
        &queue_forecast,
    );
    let bench_material_rate = crate::systems::bench_material_rate(
        bench,
        lent_by_order,
        store,
        inputs.recipes,
        inputs.materials,
        inputs.equipment,
        inputs.ladder,
        wear,
    );
    BandCraftState {
        material_batches: material_batches(store, inputs.materials),
        bench: bench_row,
        craft_offers,
        equipment_batches: equipment_batches(wear, inputs.equipment, inputs.reference_build_cost),
        bench_material_rate,
        queue_forecast,
    }
}

/// **What a recipe with no bench material resolves to: nothing works.** `validate` makes a recipe
/// with no inputs unrepresentable, so this is only reachable through a config edit under a running
/// world — and a zero rate is the right answer there, because it is the same answer the bench gives.
const NO_BENCH_TIERS: BenchTiers = BenchTiers {
    speed: 0.0,
    quality_ceiling: 0.0,
    material_efficiency: crate::crafting::HAND_WORKING_MATERIAL_EFFICIENCY,
    tooled: false,
};

/// **What the band HAS, per rating** — amount, the exact per-axis reading, and the band that reading
/// falls in. Both, because the band is the merge key and the panel's word while the exact value is
/// what crafting reads.
pub(crate) fn material_batches(
    store: &LocalStore,
    materials: &MaterialsConfig,
) -> Vec<MaterialBatchState> {
    store
        .materials()
        .flat_map(|(material, batches)| {
            batches.values().map(move |batch| MaterialBatchState {
                material_id: material.to_string(),
                amount: batch.amount.to_f32(),
                // **In the material's DECLARED axis order**, not the batch map's — the order is part
                // of the material's contract and a readout that sorted alphabetically would put
                // `suppleness` before `toughness` on a hide and call it the first axis.
                readings: materials
                    .material(material)
                    .map(|def| def.characteristics.as_slice())
                    .unwrap_or_default()
                    .iter()
                    .map(|axis| {
                        let value = batch.characteristics.get(axis).copied().unwrap_or_default();
                        CharacteristicReadingState {
                            axis: axis.clone(),
                            value,
                            band_name: materials
                                .band_name(materials.band_index(value))
                                .unwrap_or_default()
                                .to_string(),
                        }
                    })
                    .collect(),
                variety_name: materials
                    .nearest_variety(material, &batch.characteristics)
                    .unwrap_or_default()
                    .to_string(),
            })
        })
        .collect()
}

/// **THE ORDER'S RANK, IN THE WIRE'S SPELLING** — the same mapping a labor row's takes
/// (`snapshot::population`), mapped rather than cast because the wire puts the **default** at `0`
/// while the shedding order runs `Low` → `Normal` → `High`.
fn published_bench_priority(priority: SourcePriority) -> SourcePriorityState {
    match priority {
        SourcePriority::Normal => SourcePriorityState::Normal,
        SourcePriority::High => SourcePriorityState::High,
        SourcePriority::Low => SourcePriorityState::Low,
    }
}

/// **What is on the bench.**
///
/// An idle bench publishes an all-default row rather than nothing. Every order carries its own
/// staffed crew, cap, rate, grade and pile ([`bench_orders`]); the row itself holds only the
/// bench's: the sim's crew total, the standing auto-craft state, the kit orders and what the bench
/// has **set aside** per material (the sum over every order's items in flight).
#[allow(clippy::too_many_arguments)] // One resolved bench row; each argument is a distinct input.
fn bench_state(
    bench: Option<&BandBench>,
    lent_by_order: &[u32],
    plan: Option<&crate::systems::BenchPlan>,
    store: &LocalStore,
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
    tiers_by_material: &BTreeMap<&str, BenchTiers>,
    forecast: &crate::systems::QueueForecast,
) -> BenchState {
    let (Some(bench), Some(plan)) = (bench, plan) else {
        return BenchState::default();
    };
    let orders = bench_orders(
        bench,
        lent_by_order,
        plan,
        store,
        wear,
        inputs,
        tiers_by_material,
        forecast,
    );
    // **WHAT THE BENCH HAS SET ASIDE** - per material, summed over every order, in id order.
    let mut set_aside: BTreeMap<&str, f32> = BTreeMap::new();
    for row in orders.iter().flat_map(|order| order.drawn_inputs.iter()) {
        *set_aside.entry(row.material_id.as_str()).or_insert(0.0) += row.amount;
    }
    let set_aside: Vec<DrawnInputState> = set_aside
        .into_iter()
        .map(|(material, amount)| DrawnInputState {
            material_id: material.to_string(),
            amount,
        })
        .collect();
    BenchState {
        workers: bench.crew_total(),
        orders,
        auto: bench.auto,
        auto_skipped: bench.auto_skipped.iter().cloned().collect(),
        // The capture stamps the hands next turn's hunt muster takes from the bench
        // (`snapshot::population`), off the one plan every reader asks.
        lent_to_hunt: 0,
        kit_orders: published_kit_orders(bench),
        set_aside,
        // Stamped by the capture (`snapshot::population`), which holds the suggestions.
        auto_wait_reason: String::new(),
    }
}

/// **THE BENCH'S QUEUE ON THE WIRE**, in queue order - one [`BenchOrderState`] per order.
///
/// Each order carries everything the sim decided about it: its own priority, the staffed crew and the
/// cap the staffing used, the items in flight, what it accrues next turn (net of its muster loan),
/// the grade of its oldest item in flight and the pile set aside across its items. **Why an order is
/// not moving** is resolved here: workable but crewless reads *"No spare hands this turn"*
/// (`neutral`), short of an input with nothing in flight reads the offer's shortage (`danger`).
#[allow(clippy::too_many_arguments)]
fn bench_orders(
    bench: &BandBench,
    lent_by_order: &[u32],
    plan: &crate::systems::BenchPlan,
    store: &LocalStore,
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
    tiers_by_material: &BTreeMap<&str, BenchTiers>,
    forecast: &crate::systems::QueueForecast,
) -> Vec<BenchOrderState> {
    bench
        .orders
        .iter()
        .enumerate()
        .map(|(index, order)| {
            let recipe_plan = inputs.plans.iter().find(|plan| plan.id == order.recipe_id);
            let lent = lent_by_order.get(index).copied().unwrap_or(0);
            let (blocked_reasons, blocked_severity) = order_block_reasons(
                order,
                plan.orders.get(index),
                store,
                inputs,
                tiers_by_material,
                forecast.orders.get(index),
                &bench.first_call,
            );
            let rate = recipe_plan
                .and_then(|plan| plan.bench_material)
                .map_or(0.0, |material| {
                    crate::systems::order_rate(
                        order.crew,
                        lent,
                        material,
                        &inputs.recipes.crafting,
                        inputs.materials,
                        inputs.equipment,
                        wear,
                        bench.work_rate(),
                    )
                });
            let mut drawn_inputs: Vec<DrawnInputState> = Vec::new();
            for row in order
                .items
                .iter()
                .flat_map(|item| item.drawn.withdrawn.iter())
            {
                match drawn_inputs
                    .iter_mut()
                    .find(|existing| existing.material_id == row.material)
                {
                    Some(existing) => existing.amount += row.amount.to_f32(),
                    None => drawn_inputs.push(DrawnInputState {
                        material_id: row.material.clone(),
                        amount: row.amount.to_f32(),
                    }),
                }
            }
            BenchOrderState {
                blocked_reason: blocked_reasons.join(REASON_JOIN),
                blocked_reasons,
                blocked_severity: blocked_severity.to_string(),
                recipe_id: order.recipe_id.clone(),
                count: order.count,
                made: order.made,
                progress: order.progress_total().to_f32(),
                drawn: !order.items.is_empty(),
                short_to_finish: forecast
                    .orders
                    .get(index)
                    .map(|rows| shortfall_states(rows))
                    .unwrap_or_default(),
                auto: order.auto,
                by_chief: order.by_chief,
                purpose: order.purpose.wire_code(),
                for_bands: Vec::new(),
                kit_order: order.kit_order,
                priority: published_bench_priority(order.priority),
                crew_at_tool: order.crew.at_tool,
                crew_by_hand: order.crew.by_hand,
                crew_cap: order.crew_cap,
                crew_per_item: plan.orders.get(index).map_or(0, |row| row.per_item),
                items_in_flight: order.items.len() as u32,
                // **The row's name with the recipe's label** - *Spears (Flint)*.
                display_name: recipe_plan
                    .map(|plan| plan.recipe.full_name(inputs.equipment))
                    .unwrap_or_default(),
                teaches: recipe_plan
                    .map(|plan| plan.recipe.craft.clone())
                    .unwrap_or_default(),
                work: recipe_plan.map_or(0.0, |plan| plan.recipe.work),
                rate_per_turn: rate,
                // **The grade the OLDEST item in flight FIXED**, not the one the next draw would pick.
                output_grade: order
                    .items
                    .first()
                    .and_then(|item| item.drawn.grade.clone())
                    .unwrap_or_default(),
                bench_tool: recipe_plan
                    .and_then(|plan| plan.bench_material)
                    .and_then(|material| inputs.materials.craft_of(material))
                    .and_then(|craft| inputs.equipment.bench_tool_for(craft))
                    .map(|(id, _)| id.to_string())
                    .unwrap_or_default(),
                drawn_inputs,
                lent_to_hunt: 0,
                // Stamped by the capture (`snapshot::population`), which holds the shortfall lines.
                for_tribe: 0,
            }
        })
        .collect()
}

/// **EVERY ORDERABLE KIT'S STANDING ON THE WIRE** (#780) — the sim-side [`crate::craft_suggestions::KitNeed`]
/// plus, per item, **one entry per recipe that outputs it** (book order): the output per pass and each
/// input's amount **per pass with the bench's material efficiency already applied**
/// ([`crate::systems::required`], the call the bench draws with), so the picker's shortage arithmetic
/// — `ceil(make / outputPerPass)` passes × `amount` against [`materials_free`] — is exact over the
/// published terms and the client derives no tool join.
pub(crate) fn kit_need_states(
    needs: Vec<crate::craft_suggestions::KitNeed>,
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
) -> Vec<KitNeedState> {
    let mut efficiency_by_material: BTreeMap<&str, f32> = BTreeMap::new();
    needs
        .into_iter()
        .map(|need| KitNeedState {
            kit_id: need.kit_id,
            display_name: need.display_name,
            jobs: need
                .jobs
                .iter()
                .map(|job| job.as_str().to_string())
                .collect(),
            people: need.people,
            items: need
                .items
                .into_iter()
                .map(|item| {
                    let recipes = inputs
                        .plans
                        .iter()
                        .filter(|plan| plan.output_item == Some(item.item.as_str()))
                        .map(|plan| {
                            let efficiency = plan.bench_material.map_or(
                                NO_BENCH_TIERS.material_efficiency,
                                |material| {
                                    *efficiency_by_material.entry(material).or_insert_with(|| {
                                        bench_tiers(
                                            material,
                                            inputs.materials,
                                            inputs.equipment,
                                            wear,
                                        )
                                        .material_efficiency
                                    })
                                },
                            );
                            let mut amounts: Vec<MaterialAmountState> = Vec::new();
                            for input in &plan.recipe.inputs {
                                let amount =
                                    crate::systems::required(input.amount, efficiency).to_f32();
                                match amounts
                                    .iter_mut()
                                    .find(|row| row.material_id == input.material)
                                {
                                    Some(row) => row.amount += amount,
                                    None => amounts.push(MaterialAmountState {
                                        material_id: input.material.clone(),
                                        amount,
                                    }),
                                }
                            }
                            KitNeedRecipeState {
                                recipe_id: plan.id.to_string(),
                                output_per_pass: plan
                                    .recipe
                                    .outputs
                                    .iter()
                                    .filter(|output| {
                                        output.equipment_id() == Some(item.item.as_str())
                                    })
                                    .map(|output| output.amount)
                                    .sum(),
                                inputs: amounts,
                            }
                        })
                        .collect();
                    KitNeedItemState {
                        item_id: item.item,
                        workers_per_unit: item.workers_per_unit,
                        have: item.have,
                        queued: item.queued,
                        claimed: item.claimed,
                        short: item.short,
                        finished: item.finished,
                        recipes,
                    }
                })
                .collect(),
        })
        .collect()
}

/// **THE STOCK LEFT AFTER EVERY QUEUED ORDER'S CLAIMS** (#780) — [`crate::systems::QueueForecast::left_of`],
/// the term [`suggestion_shortfalls`] strikes a suggestion against — one row per material the band
/// holds or any recipe reads, in the materials table's order.
pub(crate) fn materials_free(
    forecast: &crate::systems::QueueForecast,
    store: &LocalStore,
    inputs: &BandCraftInputs<'_>,
) -> Vec<MaterialAmountState> {
    let read_by_a_recipe: BTreeSet<&str> = inputs
        .recipes
        .recipes()
        .flat_map(|(_, recipe)| recipe.inputs.iter().map(|input| input.material.as_str()))
        .collect();
    inputs
        .materials
        .materials()
        .filter(|(id, _)| read_by_a_recipe.contains(id) || store.material_total(id) > scalar_zero())
        .map(|(id, _)| MaterialAmountState {
            material_id: id.to_string(),
            amount: forecast.left_of(store, id).to_f32(),
        })
        .collect()
}

/// **THE LIVE WHOLE-KIT ORDERS ON THE WIRE** (#780), oldest first — published on an idle bench and
/// a stalled one alike, because the grouped box is a statement about the queue, not about the job.
fn published_kit_orders(bench: &BandBench) -> Vec<BenchKitOrderState> {
    bench
        .kit_orders
        .iter()
        .map(|kit| BenchKitOrderState {
            id: kit.id,
            kit_id: kit.kit_id.clone(),
            kits: kit.kits,
            done: kit.done(),
            kits_made: bench.kits_made(kit.id).unwrap_or_default(),
        })
        .collect()
}

/// **A forecast's rows in the wire's shape** — see [`crate::systems::MaterialNeed`].
fn shortfall_states(rows: &[crate::systems::MaterialNeed]) -> Vec<MaterialShortfallState> {
    rows.iter()
        .map(|need| MaterialShortfallState {
            material_id: need.material.clone(),
            required: need.required.to_f32(),
            held: need.held.to_f32(),
            short: need.short.to_f32(),
        })
        .collect()
}

/// **WHAT EACH SUGGESTION'S WHOLE COUNT WOULD NEED THAT THE QUEUE LEAVES UNCOVERED** — fills
/// [`CraftSuggestionState::shortfalls`] once [`mark_suggested`] has run, because the recipe a
/// suggestion would queue is the offer marked `suggested` on that item's ledger row. A suggestion no
/// recipe makes keeps an empty list.
pub(crate) fn suggestion_shortfalls(
    suggestions: &mut [CraftSuggestionState],
    offers: &[CraftOfferState],
    forecast: &crate::systems::QueueForecast,
    store: &LocalStore,
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
) {
    for suggestion in suggestions {
        let Some(recipe) = offers
            .iter()
            .find(|offer| {
                offer.suggested
                    && (offer.output_item_id == suggestion.item_id
                        || offer.output_material_id == suggestion.item_id)
            })
            .and_then(|offer| inputs.recipes.recipe(&offer.recipe_id))
        else {
            continue;
        };
        let Some(material) = recipe.bench_material() else {
            continue;
        };
        let tiers = crate::systems::bench_tiers(material, inputs.materials, inputs.equipment, wear);
        suggestion.shortfalls = shortfall_states(&crate::systems::suggestion_material_shortfalls(
            forecast,
            store,
            recipe,
            &suggestion.item_id,
            suggestion.count,
            &tiers,
        ));
    }
}

/// **ONE MATERIAL STORY PER ORDER** — what an order's blocked reason says it is short of is its
/// `shortToFinish` rows (the whole remaining run against what the orders ahead leave), in the same
/// `Short {:.1} {material}` wording, never the per-pass gap. `per_pass` only decides **whether**
/// material is what blocks the order: a shortage that does not stop the next draw is not a reason, so
/// a workable order's forecast never reads as a block. A material-blocked order always has forecast
/// rows (stock below one pass is below its whole need), so the fallback to `per_pass` is unreachable
/// in practice and only keeps a mismatched caller honest.
fn queue_aware_shortfalls(
    per_pass: &[MaterialShortfallState],
    forecast_rows: Option<&Vec<crate::systems::MaterialNeed>>,
) -> Vec<MaterialShortfallState> {
    if per_pass.is_empty() {
        return Vec::new();
    }
    match forecast_rows {
        Some(rows) if !rows.is_empty() => shortfall_states(rows),
        _ => per_pass.to_vec(),
    }
}

/// **WHY ONE QUEUED ORDER IS NOT MOVING**, one reason an entry; none when it has a crew - see
/// [`bench_orders`].
fn order_block_reasons(
    order: &crate::components::BenchOrder,
    plan_row: Option<&crate::systems::BenchOrderPlan>,
    store: &LocalStore,
    inputs: &BandCraftInputs<'_>,
    tiers_by_material: &BTreeMap<&str, BenchTiers>,
    forecast_rows: Option<&Vec<crate::systems::MaterialNeed>>,
    first_call: &crate::components::FirstCall,
) -> (Vec<String>, &'static str) {
    let Some(plan) = inputs.plans.iter().find(|plan| plan.id == order.recipe_id) else {
        return (
            vec![format!("Recipe '{}' is not in the book", order.recipe_id)],
            SEVERITY_DANGER,
        );
    };
    if plan_row.is_some_and(|row| row.workable) {
        // A workable order that got no crafter is waiting on spare hands - a prompt, not a fault.
        return if order.crew.total() == 0 {
            (
                vec![every_hand_needed_first(first_call)
                    .unwrap_or_else(|| REASON_NO_SPARE_HANDS.to_string())],
                SEVERITY_NEUTRAL,
            )
        } else {
            (Vec::new(), SEVERITY_NONE)
        };
    }
    let tiers = plan
        .bench_material
        .and_then(|material| tiers_by_material.get(material).copied())
        .unwrap_or(NO_BENCH_TIERS);
    let shortfalls = shortfalls_for(plan.recipe, &tiers, store);
    let reasons = refusal_reasons(
        plan,
        &tiers,
        &queue_aware_shortfalls(&shortfalls, forecast_rows),
        inputs,
    );
    if reasons.is_empty() {
        return (reasons, SEVERITY_NONE);
    }
    (reasons, SEVERITY_DANGER)
}

/// **A SUGGESTION'S CONSUMER KIND, in the wire's spelling** — `snapshot.fbs`'s
/// `CraftSuggestionSource.kind`. Opaque keys the client joins on, spelled once here.
const SUGGESTION_SOURCE_POOL: &str = "pool";
/// See [`SUGGESTION_SOURCE_POOL`]. A site crew keeping its source.
const SUGGESTION_SOURCE_SITE: &str = "site";
/// See [`SUGGESTION_SOURCE_POOL`]. A take row.
const SUGGESTION_SOURCE_TAKE: &str = "take";
/// See [`SUGGESTION_SOURCE_POOL`]. A declared build's tools.
const SUGGESTION_SOURCE_BUILD: &str = "build";
/// See [`SUGGESTION_SOURCE_POOL`]. The bench's lined-up work on a craft line: the reason a bench tool
/// is suggested (the line's `material` carries the craft id of the line the tool bounds, e.g.
/// `tanning`, not a material id).
const SUGGESTION_SOURCE_BENCH: &str = "bench";
/// A neighbour's request that this band's bench make the item for it.
const SUGGESTION_SOURCE_ASKED: &str = "asked";
/// The wire word of the band's militia's line (#1077).
const SUGGESTION_SOURCE_MILITIA: &str = "militia";

/// **THE CRAFT SUGGESTIONS ON THE WIRE** — numbers and join keys only; the client owns the words, as
/// it does for the craft offers.
pub(crate) fn craft_suggestion_states(
    suggestions: Vec<crate::craft_suggestions::CraftSuggestion>,
) -> Vec<CraftSuggestionState> {
    suggestions
        .into_iter()
        .map(|suggestion| CraftSuggestionState {
            item_id: suggestion.item,
            count: suggestion.count,
            workers_without: suggestion.workers_without,
            work_per_turn: suggestion.work_per_turn,
            // Filled by [`suggestion_shortfalls`] once the offers are marked.
            shortfalls: Vec::new(),
            upcoming_count: suggestion.upcoming_count,
            expires_in_turns: suggestion.expires_in_turns,
            lead_turns: suggestion.lead_turns,
            display_name: suggestion.display_name,
            reason: suggestion.reason,
            bench_turns_saved: suggestion.bench_turns_saved,
            bench_build_turns: suggestion.bench_build_turns,
            for_tribe_count: suggestion.for_tribe_count,
            sources: suggestion
                .sources
                .into_iter()
                .map(|line| {
                    let mut state = CraftSuggestionSourceState {
                        missing_units: line.missing_units,
                        workers_without: line.workers_without,
                        work_per_turn: line.work_per_turn,
                        for_tribe: line.for_tribe,
                        ..CraftSuggestionSourceState::default()
                    };
                    let target = match &line.source {
                        SupplySource::Pool(job) => {
                            state.kind = SUGGESTION_SOURCE_POOL.to_string();
                            state.job = job.as_str().to_string();
                            None
                        }
                        SupplySource::Site(source) => {
                            state.kind = SUGGESTION_SOURCE_SITE.to_string();
                            state.job = source.kind().to_string();
                            Some(source)
                        }
                        SupplySource::Take { job, source, .. } => {
                            state.kind = SUGGESTION_SOURCE_TAKE.to_string();
                            state.job = (*job).to_string();
                            source.as_ref()
                        }
                        SupplySource::Build { source } => {
                            state.kind = SUGGESTION_SOURCE_BUILD.to_string();
                            state.job = source.kind().to_string();
                            Some(source)
                        }
                        SupplySource::Asked { band, .. } => {
                            state.kind = SUGGESTION_SOURCE_ASKED.to_string();
                            state.asked_band = band.0;
                            None
                        }
                        SupplySource::Militia => {
                            state.kind = SUGGESTION_SOURCE_MILITIA.to_string();
                            None
                        }
                        SupplySource::Bench { craft } => {
                            state.kind = SUGGESTION_SOURCE_BENCH.to_string();
                            state.material = craft.clone();
                            None
                        }
                    };
                    match target {
                        Some(BuildSource::Patch(tile))
                        | Some(BuildSource::Road(tile))
                        | Some(BuildSource::Tile { tile, .. }) => {
                            state.target_x = tile.x;
                            state.target_y = tile.y;
                        }
                        Some(BuildSource::Herd(id)) => state.fauna_id = id.clone(),
                        Some(BuildSource::Deposit { tile, material }) => {
                            state.target_x = tile.x;
                            state.target_y = tile.y;
                            state.material = material.clone();
                        }
                        // A band improvement stands at the camp: it names no tile to point at.
                        Some(BuildSource::Band { .. }) | None => {}
                    }
                    state
                })
                .collect(),
        })
        .collect()
}

/// **What one pass of `recipe` is short**, after the tool's material efficiency. Empty when the pile
/// is there — a published row always has `short > 0`.
fn shortfalls_for(
    recipe: &RecipeDef,
    tiers: &BenchTiers,
    store: &LocalStore,
) -> Vec<MaterialShortfallState> {
    recipe
        .inputs
        .iter()
        .filter_map(|input| {
            let required = scalar_from_f32(input.amount * tiers.material_efficiency);
            let held = store.material_total(&input.material);
            let (required, held) = (required.to_f32(), held.to_f32());
            (!crate::logistics::has_enough(held, required)).then(|| MaterialShortfallState {
                material_id: input.material.clone(),
                required,
                held,
                short: crate::logistics::lack_amount(required, held),
            })
        })
        .collect()
}

/// **Every reason this band cannot make a pass right now**, in the order the design lists them:
/// the craft, then the tool, then the material. Empty means it can.
fn refusal_reasons(
    plan: &CraftOfferPlan<'_>,
    tiers: &BenchTiers,
    shortfalls: &[MaterialShortfallState],
    inputs: &BandCraftInputs<'_>,
) -> Vec<String> {
    let mut reasons = Vec::new();
    for craft in &plan.recipe.requires_knowledge {
        if !inputs.known_crafts.get(craft).copied().unwrap_or(false) {
            reasons.push(format!("Needs {}", title_from_id(craft)));
        }
    }
    // **A zero rate IS the refusal** — no tool and a material that cannot be worked bare-handed.
    // The sentence names the tool, because *"you cannot craft that"* tells the player nothing they
    // can act on and *"no loom"* tells them exactly what to build.
    if tiers.speed <= 0.0 {
        reasons.push(match plan.tool {
            Some((_, display)) => format!("No {}", display.to_lowercase()),
            None => format!("{} cannot be worked", plan.material_label),
        });
    }
    for shortfall in shortfalls {
        // **The NUMBER, never "cannot craft".** One decimal (two under a tenth, so a real lack never
        // prints 0.0), because a material accumulates fractionally and *"short 5 bone"* on a band
        // holding 4.9 would be a lie by a whole unit.
        reasons.push(format!(
            "Short {} {}",
            crate::logistics::lack_text(shortfall.short),
            shortfall.material_id
        ));
    }
    reasons
}

/// **One recipe, offered or refused, for one band.**
fn craft_offer(
    plan: &CraftOfferPlan<'_>,
    tiers: &BenchTiers,
    store: &LocalStore,
    wear: &BandEquipment,
    inputs: &BandCraftInputs<'_>,
    running: Option<&str>,
) -> CraftOfferState {
    let shortfalls = shortfalls_for(plan.recipe, tiers, store);
    let refusals = refusal_reasons(plan, tiers, &shortfalls, inputs);
    let available = refusals.is_empty();
    let output_grade =
        preview_grade(store, plan.recipe, tiers, inputs.materials).unwrap_or_default();
    // **The tier this recipe makes is resolved once and read three ways** — the invitation (which
    // quotes what that tier would unlock), `makes`/`lasts`, and `ownedAtTier`.
    let made = made_tier(plan, inputs);
    let (reason, severity) = if available {
        invitation(
            plan,
            tiers,
            wear,
            &output_grade,
            inputs,
            made.map(|(_, tier)| tier.id.as_str()),
        )
    } else {
        (refusals.join(REASON_JOIN), SEVERITY_DANGER)
    };
    // **The popup's three per-recipe readings**, each off the SAME tier this recipe makes, so the
    // knapped recipe quotes a flint spear's number and a flint spear's life.
    let makes = made
        .map(|(def, tier)| makes(plan, def, tier, &output_grade, inputs))
        .unwrap_or_default();
    let lasts = made
        .map(|(def, tier)| one_fresh_unit_lasts(def, tier, inputs.reference_build_cost))
        .unwrap_or_default();
    let owned_at_tier = match (plan.counts_by_tier, plan.output_item, made) {
        (true, Some(item), Some((_, tier))) => units_at_tier(wear, item, &tier.id),
        _ => OWNED_AT_TIER_UNATTRIBUTED,
    };
    CraftOfferState {
        recipe_id: plan.id.to_string(),
        // **The ROW's name** — the item owns it, so every recipe making one item publishes the same.
        display_name: plan.row_name.clone(),
        group: plan.group.to_string(),
        output_item_id: plan.output_item.unwrap_or_default().to_string(),
        // The stock material a recipe with no equipment output makes - the join key a build-material
        // suggestion ("Hurdles") reads its recipe through.
        output_material_id: if plan.output_item.is_some() {
            String::new()
        } else {
            plan.recipe.row_key().unwrap_or_default().to_string()
        },
        available,
        reason,
        severity: severity.to_string(),
        shortfalls,
        output_grade,
        on_bench: running == Some(plan.id),
        recipe_label: plan.label.clone(),
        makes,
        lasts,
        // Decided across the whole row, once every offer is built — see [`mark_suggested`].
        suggested: false,
        owned_at_tier,
        // The same predicate `bench_enqueue` refuses on — see `crate::crafting::first_unknown_craft`.
        queueable: crate::crafting::first_unknown_craft(plan.recipe, |craft| {
            inputs.known_crafts.get(craft).copied().unwrap_or(false)
        })
        .is_none(),
    }
}

/// **Units of `item` this band owns at `tier`** — summed over its batches of that tier, clamped
/// into the wire's `int` rather than wrapping on an impossible count.
fn units_at_tier(wear: &BandEquipment, item: &str, tier: &str) -> i32 {
    let units: u32 = wear
        .batches_of(item)
        .iter()
        .filter(|batch| batch.tier == tier)
        .map(|batch| batch.count)
        .sum();
    i32::try_from(units).unwrap_or(i32::MAX)
}

/// **WHICH RECIPE EACH LEDGER ROW SUGGESTS — exactly one per row, and the sim decides it.**
///
/// A row is every offer sharing a [`CraftOfferPlan::row_key`] (one item or one material, several
/// recipes); a recipe with no key is its own row. Per row, in order:
///
/// 1. the recipe **on the bench** (`on_bench`), if any — a running job is the row's answer whatever
///    the store says next. Its own draw is what emptied the pile it reads, so without this rung a
///    flint job would publish flint unavailable and hand the row to bone, and the row would read
///    *On the bench* beside the costs of a recipe nobody is making;
/// 2. the recipe this band **last started** for it ([`BandBench::last_started`]), if it is
///    `available` right now — a band that knaps its spears keeps being offered the knapped recipe;
/// 3. else the **first available** recipe in book order — last time's choice has run short, so the
///    row offers what the band can actually make;
/// 4. else the last-started one, even unavailable — nothing can be made, so keep the choice the
///    player made rather than jump to an arbitrary one;
/// 5. else the **first in book order**.
///
/// **Available is the offer's own `available`**, the one reading of *"could a pass make progress
/// now"*; a second test here would be a second authority over that question. It reads the bench's
/// map and never writes it — a readout deciding what the player picked would be the panel choosing
/// on their behalf.
fn mark_suggested(
    offers: &mut [CraftOfferState],
    plans: &[CraftOfferPlan<'_>],
    bench: Option<&BandBench>,
) {
    // Row key → the offer indices on that row, each list in book order.
    let mut rows: BTreeMap<&str, Vec<usize>> = BTreeMap::new();
    for (index, plan) in plans.iter().enumerate() {
        rows.entry(plan.row_key.unwrap_or(plan.id))
            .or_default()
            .push(index);
    }
    for (row, indices) in &rows {
        let last_started = bench.and_then(|bench| bench.last_started_for(row));
        let is_last_started =
            |index: &&usize| Some(offers[**index].recipe_id.as_str()) == last_started;
        let is_available = |index: &&usize| offers[**index].available;
        let pick = indices
            .iter()
            .find(|index| offers[**index].on_bench)
            .or_else(|| {
                indices
                    .iter()
                    .find(|index| is_last_started(index) && is_available(index))
            })
            .or_else(|| indices.iter().find(is_available))
            .or_else(|| indices.iter().find(is_last_started))
            .or_else(|| indices.first())
            .copied();
        if let Some(index) = pick {
            offers[index].suggested = true;
        }
    }
}

/// **WHAT THIS RECIPE WOULD MAKE, AS ONE LINE** — `26 attack`, `8 carry`, `+0.7 build work`,
/// `2 tile vantage` — the value [`headline_effect`] resolves, worded by the stat's own
/// [`EquipmentStat::readout_noun`].
///
/// `""` for a **bench tool** (its three craft stats are not one headline, and a single-recipe row
/// never opens the popup that shows this) and for a **stock** recipe (a material batch carries its
/// own characteristics rather than a stat).
fn makes(
    plan: &CraftOfferPlan<'_>,
    def: &ItemDefinition,
    tier: &EquipmentTier,
    output_grade: &str,
    inputs: &BandCraftInputs<'_>,
) -> String {
    if plan.group != GROUP_KIT {
        return String::new();
    }
    let Some((stat, value)) = headline_effect(plan.recipe, def, tier, output_grade, inputs) else {
        return String::new();
    };
    let sign = if stat.reads_as_addition() { "+" } else { "" };
    format!("{sign}{} {}", stat_value_word(value), stat.readout_noun())
}

/// **The one effect a recipe's output is known by, and the value it takes** — resolved in the order
/// the value is actually decided in:
///
/// 1. **the grade at `output_grade`** for a graded recipe — what a draw off this band's store would
///    stamp on the batch, so a poor flint spear reads `20 attack` and an excellent one `30`;
/// 2. **the output tier's own equipped effect** otherwise — what the material bought;
/// 3. **the item's own shared effect whose EQUIPPED side lives in another config** — the wayfinding
///    gear declares only its bare vantage, and the equipped reach is `labor_config`'s, resolved
///    through `EquipmentConfig::equipped_reference` exactly as the role cards resolve it.
///
/// `None` only for an item that declares nothing a readout could quote.
fn headline_effect(
    recipe: &RecipeDef,
    def: &ItemDefinition,
    tier: &EquipmentTier,
    output_grade: &str,
    inputs: &BandCraftInputs<'_>,
) -> Option<(EquipmentStat, f32)> {
    if !output_grade.is_empty() {
        if let Some(effect) = recipe
            .grade_effects_for(output_grade, inputs.materials)
            .first()
        {
            return Some((effect.stat, effect.tier.value()));
        }
    }
    if let Some(effect) = tier
        .effects
        .iter()
        .find(|effect| matches!(effect.tier, EffectTier::Equipped(_)))
    {
        return Some((effect.stat, effect.tier.value()));
    }
    def.effects.iter().find_map(|effect| {
        let baseline = inputs.equipped_elsewhere.baseline_for(effect.stat)?;
        matches!(effect.tier, EffectTier::Unequipped(_)).then(|| {
            (
                effect.stat,
                inputs.equipment.equipped_reference(effect.stat, baseline),
            )
        })
    })
}

/// **A stat's value as a word** — a whole number reads as one (`26`, `2`), a fraction to one place
/// (`0.7`, `6.8`). One decimal is the precision every shipped effect is authored at; a whole number
/// printed as `26.0` would read as a measurement rather than a rating.
fn stat_value_word(value: f32) -> String {
    if value.fract() == 0.0 {
        format!("{value:.0}")
    } else {
        format!("{value:.1}")
    }
}

/// **How long ONE FRESH UNIT at `tier` lasts**, in the item's headline quantum — `175 blows`,
/// `2500 biomass gathered` — through the SAME divisor and the SAME wording the band's own life gauge
/// uses ([`quanta_per_noun`], [`quanta_phrase`]), so the popup and the ledger cannot count one life
/// two ways. `""` when the wear table gives no divisor to count by.
fn one_fresh_unit_lasts(
    def: &ItemDefinition,
    tier: &EquipmentTier,
    reference_build_cost: f32,
) -> String {
    let per_noun = quanta_per_noun(def, reference_build_cost);
    if per_noun <= 0.0 {
        return String::new();
    }
    quanta_phrase(tier.starting_durability / per_noun, def.headline_wear().per)
}

/// **The tier a craft of this recipe would produce, and the item it belongs to** — what the
/// invitation's unlock band, `makes`, `lasts` and `ownedAtTier` are all read at. `None` for a recipe
/// that makes a material rather than an item, which has no tier.
///
/// **THE RECIPE'S OWN TIER WHERE IT DECLARES ONE** ([`RecipeDef::output_tier_id`]), which is every
/// recipe whose item has more than one tier — `validate_against` makes the declaration mandatory
/// there. A recipe is what names the material and the tier is what the material buys, so `spears`
/// makes `plain` and `spears_flint` makes `flint` on the same frame.
///
/// `craftable_tier` answers only for a **single-tier** item, where its answer is that tier whatever
/// the faction knows. It is resolved per band rather than in the [`CraftOfferPlan`] because it takes
/// the faction's known crafts, and the walk is over one item's tiers, so it costs nothing.
fn made_tier<'a>(
    plan: &CraftOfferPlan<'a>,
    inputs: &BandCraftInputs<'a>,
) -> Option<(&'a ItemDefinition, &'a EquipmentTier)> {
    let def = inputs.equipment.item(plan.output_item?)?;
    let known = |craft: &str| inputs.known_crafts.get(craft).copied().unwrap_or(false);
    let tier = plan
        .recipe
        .output_tier_id()
        .and_then(|id| def.tier(id))
        .unwrap_or_else(|| def.craftable_tier(known));
    Some((def, tier))
}

/// **THE BAND A TOOL WOULD UNLOCK — its own `craft_quality_ceiling`, never the top of the ladder.**
///
/// Resolved off the tier the bench would actually make (`made_tier` — the recipe's declared tier),
/// through the **same** `band_index` lookup `fix_grade` runs, so the invitation names exactly the
/// grade the bench will then produce. Quoting the top band instead is right only while every tool
/// happens to declare `0.90`: a tool with a ceiling of `0.70` would advertise `excellent` work while
/// capping the band at `good` — the panel promising a grade the bench cannot make.
///
/// `None` for a recipe that makes no item, or a tool declaring no ceiling at all — *present effects
/// apply, absent ones do not*.
fn unlocked_band<'a>(
    plan: &CraftOfferPlan<'_>,
    made_tier: Option<&str>,
    inputs: &BandCraftInputs<'a>,
) -> Option<&'a str> {
    let def = inputs.equipment.item(plan.output_item?)?;
    let tier = made_tier.map_or_else(|| def.default_tier(), |id| def.tier_or_default(id));
    let ceiling = def.tier_craft_stat(tier, EquipmentStat::CraftQualityCeiling)?;
    inputs
        .materials
        .band_name(inputs.materials.band_index(ceiling))
}

/// **What a buildable row says.** Three rungs, most specific first:
///
/// 1. **A first tool** — `Unlocks excellent weaving`, `good`. The one row on the panel that is an
///    opportunity rather than a chore, and it is only true once: the band owns none of it yet. The
///    adjective is **the band THIS tool's own `craft_quality_ceiling` falls in** ([`unlocked_band`]),
///    resolved through the same lookup the draw uses to fix a grade — so the invitation and the
///    outcome cannot disagree.
/// 2. **Nothing to replace** — `Not needed yet`, `neutral` and dimmed. A shrug, and deliberately a
///    different string and severity from a shortage.
/// 3. **Otherwise** — what the pile and the bench would make of it, `Hide + tanning frame →
///    excellent`, with the tool's material saving appended when it has one.
fn invitation(
    plan: &CraftOfferPlan<'_>,
    tiers: &BenchTiers,
    wear: &BandEquipment,
    output_grade: &str,
    inputs: &BandCraftInputs<'_>,
    made_tier: Option<&str>,
) -> (String, &'static str) {
    let owned = plan
        .output_item
        .map(|item| wear.count_of(item))
        .unwrap_or(0);
    if plan.group == GROUP_TOOL && owned == 0 {
        let craft = plan
            .bounds_craft
            .map(|craft| craft.replace('_', " "))
            .unwrap_or_default();
        let band = unlocked_band(plan, made_tier, inputs).unwrap_or_default();
        return (format!("Unlocks {band} {craft}"), SEVERITY_GOOD);
    }
    // **A shrug, not a shortage.** The band holds units of the thing and has spent nothing on them,
    // so there is nothing to replace — a different string AND a different severity from a refusal,
    // which is the whole reason the reason is published.
    if owned > 0 && wear.wear_of(plan.output_item.unwrap_or_default()) <= 0.0 {
        return (REASON_NOT_NEEDED.to_string(), SEVERITY_NEUTRAL);
    }
    let mut reason = plan.material_label.clone();
    match (plan.tool, tiers.tooled) {
        (Some((_, display)), true) => reason.push_str(&format!(" + {}", display.to_lowercase())),
        (Some((_, display)), false) => reason.push_str(&format!(", no {}", display.to_lowercase())),
        (None, _) => {}
    }
    if !output_grade.is_empty() {
        reason.push_str(&format!(" → {output_grade}"));
    }
    // **What the tool saves, as the number it saves.** `material_efficiency` is the *fraction
    // consumed*, so a `0.8` tool reads `−20%` — the saving, not the fraction, because the row is
    // about what the player gets for having built the thing.
    if tiers.tooled && tiers.material_efficiency < 1.0 {
        let saving: f32 = ((1.0 - tiers.material_efficiency) * 100.0).round();
        reason.push_str(REASON_JOIN);
        reason.push_str(&format!(
            "{} costs \u{2212}{saving:.0}%",
            plan.material_label
        ));
    }
    (reason, SEVERITY_NEUTRAL)
}

/// **HOW MANY OF A QUANTUM'S OWN UNITS ONE OF ITS NOUNS IS** — the divisor that turns a raw
/// condition-over-wear count into the sentence a player can act on.
///
/// **`1.0` for every quantum whose unit IS its noun**: a kill is a kill, a hauled biomass is a hauled
/// biomass, a finished craft is a craft. [`WearQuantum::BuildProgress`] is the one exception, and it
/// became one when improvements were priced in work (`docs/plan_unit_costed_work.md` §6.3): its unit
/// is a **work unit** — one worker-turn at the food peak — while a player holding a hoe thinks in
/// *builds*. So it is quoted against the **reference job**
/// ([`crate::intensification::LadderConfig::reference_build_rung`], the `plant:tended` rung's own `work_cost`) and
/// its noun reads *"gardens' worth"*.
///
/// **The reference is the LADDER's, resolved here rather than carried as a literal**, so a retune of
/// the rung moves the readout with it — and it lives at the readout rather than on `WearQuantum`
/// because that table knows nothing about rungs.
fn quantum_units_per_noun(quantum: WearQuantum, reference_build_cost: f32) -> f32 {
    match quantum {
        // **Both work-unit quanta divide by the same reference job**, because they count the same
        // unit — one worker-turn at the food peak — differing only in which account spent it. See
        // `WearQuantum::UpkeepWork`.
        WearQuantum::BuildProgress | WearQuantum::UpkeepWork => reference_build_cost,
        WearQuantum::Strike
        | WearQuantum::BiomassHauled
        | WearQuantum::BiomassGathered
        | WearQuantum::BiomassCollected
        | WearQuantum::TileRevealed
        | WearQuantum::ItemCrafted
        | WearQuantum::DepositTaken => ONE_UNIT_IS_ITS_OWN_NOUN,
    }
}

/// The divisor of a quantum whose unit already *is* the thing the readout counts.
const ONE_UNIT_IS_ITS_OWN_NOUN: f32 = 1.0;

/// **What the band owns of each item, and how much life is in it.**
///
/// One row per **batch**, plus one `count: 0` row for every config item the band owns none of — so
/// the ledger always has a row per item and one can never simply go missing. Config-driven for the
/// same reason `kitItemConditions` is.
fn equipment_batches(
    wear: &BandEquipment,
    equipment: &EquipmentConfig,
    reference_build_cost: f32,
) -> Vec<EquipmentBatchState> {
    equipment
        .items()
        .flat_map(|(item, def)| {
            let batches = wear.batches_of(item);
            if batches.is_empty() {
                // **Worn out and never made are different states**, and this is the only place they
                // can be told apart: both read `count 0`, because a batch that runs out of units is
                // removed from the ledger entirely.
                let retired = wear.retired_of(item);
                return vec![EquipmentBatchState {
                    item_id: item.to_string(),
                    quantum_noun: def.headline_wear().per.noun().to_string(),
                    life: if retired > 0 {
                        LIFE_WORN_OUT.to_string()
                    } else {
                        LIFE_NEVER_MADE.to_string()
                    },
                    life_severity: if retired > 0 {
                        LIFE_DANGER.to_string()
                    } else {
                        LIFE_WARN.to_string()
                    },
                    ..EquipmentBatchState::default()
                }];
            }
            batches
                .iter()
                .map(|batch| {
                    let tier = def.tier_or_default(&batch.tier);
                    // **A batch of `count` holds `count × starting_durability` of life**, spent one
                    // unit at a time — so the quanta left is the whole batch's, not the serving
                    // unit's. That is what makes it a fuel gauge for a stockpile rather than for one
                    // spear.
                    let condition_left =
                        (tier.starting_durability * batch.count as f32 - batch.wear).max(0.0);
                    let per_noun = quanta_per_noun(def, reference_build_cost);
                    let quanta_left = if per_noun > 0.0 {
                        condition_left / per_noun
                    } else {
                        0.0
                    };
                    // **The gauge's own fraction, struck by the one producer** — see
                    // [`batch_life_fraction`]. It is `quanta_left / (starting_durability / per_noun)`
                    // with the noun divided out, so the colour does not depend on the unit the row is
                    // *worded* in.
                    let fraction = batch_life_fraction(tier, batch);
                    EquipmentBatchState {
                        item_id: item.to_string(),
                        tier_id: batch.tier.clone(),
                        grade: batch
                            .grade
                            .as_ref()
                            .map(|grade| grade.id.clone())
                            .unwrap_or_default(),
                        count: batch.count,
                        remaining: (tier.starting_durability - batch.wear).max(0.0),
                        quanta_left,
                        quantum_noun: def.headline_wear().per.noun().to_string(),
                        life: life_wording(batch.wear, quanta_left, def.headline_wear().per),
                        life_severity: life_severity(fraction, equipment).to_string(),
                    }
                })
                .collect()
        })
        .collect()
}

/// **The row's wording, in the item's own use quanta and never in percent.**
///
/// An unworn batch reads `Untouched` rather than a count, because the count is not the point when
/// nothing has been spent — *"sorted by urgency, untouched last"* is the panel's rule and this is
/// the word it sorts on.
fn life_wording(worn: f32, quanta_left: f32, quantum: WearQuantum) -> String {
    if worn <= 0.0 {
        return LIFE_UNTOUCHED.to_string();
    }
    format!("{} left", quanta_phrase(quanta_left, quantum))
}

/// **A count of an item's use quanta, in words** — `48 blows`, `~1 blow`, `2500 biomass gathered`.
///
/// The ONE formatter for a life counted in quanta: the batch gauge appends *left* to it
/// ([`life_wording`]) and a craft offer's `lasts` quotes a fresh unit through it, so the two can
/// never word one life two ways. Below [`APPROXIMATELY_ONE`] it reads `~1 <singular>` rather than
/// `0 <plural>` — a life with any use left in it is not zero.
fn quanta_phrase(quanta: f32, quantum: WearQuantum) -> String {
    if quanta < APPROXIMATELY_ONE {
        return format!("~1 {}", quantum.singular_noun());
    }
    format!("{:.0} {}", quanta, quantum.noun())
}

/// **Condition one of an item's NOUNS costs** — the headline wear's `amount` per quantum unit, times
/// how many quantum units one noun is.
///
/// **The wear rate is per QUANTUM UNIT; the readout counts NOUNS**, so the divisor carries both
/// ([`quantum_units_per_noun`] — `1` for every quantum but the build's, whose unit is a work unit
/// and whose noun is a whole garden). One producer for the batch gauge and a craft offer's `lasts`.
fn quanta_per_noun(def: &ItemDefinition, reference_build_cost: f32) -> f32 {
    def.headline_wear().amount
        * quantum_units_per_noun(def.headline_wear().per, reference_build_cost)
}

/// **THE LIFE LEFT IN ONE BATCH, AS A FRACTION OF ONE FRESH UNIT** — `(count × starting_durability
/// − wear) / starting_durability`, at **this batch's own tier**, which is the number
/// [`life_severity`] colours.
///
/// A batch of `count` holds `count` units' worth of life spent one unit at a time, so **the reading
/// runs above `1.0`**: two fresh hoes read `2.0`, and one two-thirds through its first hoe reads
/// `1.33`. That is what makes it a fuel gauge for a stockpile rather than for the unit in hand, and
/// it is why it is deliberately **not** clamped.
///
/// # ⛔ ONE PRODUCER, BECAUSE THE PANEL AND THE DOCK BOTH READ IT
///
/// `equipmentBatches` publishes it and [`crate::systems::labor`]'s kit-life notification edge-gates
/// on it. A second reading drifted in three ways at once, all of them on the same band: it took the
/// item's **default** tier rather than the batch's, it **summed** `wear` across batches so two
/// half-worn ones read `0` — a `danger` Alert on mostly-fresh gear — and it clamped to `1.0` so a
/// two-hoe batch at `1.30` was announced as `0.30`, *warn*, while the panel beside it read *healthy*.
pub(crate) fn batch_life_fraction(tier: &EquipmentTier, batch: &EquipmentBatch) -> f32 {
    if tier.starting_durability <= 0.0 {
        return 0.0;
    }
    (tier.starting_durability * batch.count as f32 - batch.wear).max(0.0) / tier.starting_durability
}

/// The bar's colour, off the two seams in `equipment.json`'s `life_readout`. See
/// [`crate::equipment_config::LifeReadoutConfig`] for why they are fractions of one fresh unit.
pub(crate) fn life_severity(fraction: f32, equipment: &EquipmentConfig) -> &'static str {
    if fraction < equipment.life_readout.danger_fraction {
        LIFE_DANGER
    } else if fraction < equipment.life_readout.warn_fraction {
        LIFE_WARN
    } else {
        LIFE_HEALTHY
    }
}

/// **Which crafts a faction knows**, by craft id — resolved once per faction per capture. The offer
/// pass asks it ten times per band, and a discovery lookup per ask would be ten map probes for three
/// distinct answers.
pub(crate) fn known_crafts(
    materials: &MaterialsConfig,
    discovery: &DiscoveryProgressLedger,
    faction: FactionId,
    threshold: f32,
) -> BTreeMap<String, bool> {
    crate::crafting::crafts_declared_by(materials)
        .into_iter()
        .map(|craft| {
            let known = craft_discovery_id(craft)
                .is_some_and(|id| knows(discovery, faction, id, threshold));
            (craft.to_string(), known)
        })
        .collect()
}

/// **The materials catalogue** — a per-world constant, published so the panel names a material's
/// craft and axes without a second copy of the table.
pub(crate) fn material_catalogue(
    materials: &MaterialsConfig,
    equipment: &EquipmentConfig,
) -> Vec<MaterialDefState> {
    materials
        .materials()
        .map(|(id, def)| MaterialDefState {
            id: id.to_string(),
            // `""` = **nothing works this material yet** (the `displayName` convention), never a
            // craft the client should look up. See `MaterialDef::craft`.
            craft: def.craft.clone().unwrap_or_default(),
            axes: def.characteristics.clone(),
            hand_workable: def.is_hand_workable(),
            hand_working_rate: def.hand_working_rate(),
            hand_working_quality_ceiling: def.hand_working.map_or(0.0, |hand| hand.quality_ceiling),
            carry_weight: def.weight,
            tool_item_id: def
                .craft
                .as_deref()
                .and_then(|craft| equipment.bench_tool_for(craft))
                .map(|(tool, _)| tool.to_string())
                .unwrap_or_default(),
        })
        .collect()
}

/// **The rating vocabulary, once for the world** — the legend, not the lookup: every published
/// reading already carries its own band name.
pub(crate) fn characteristic_band_catalogue(
    materials: &MaterialsConfig,
) -> Vec<CharacteristicBandState> {
    materials
        .characteristic_bands
        .iter()
        .map(|band| CharacteristicBandState {
            name: band.name.clone(),
            from: band.from,
        })
        .collect()
}

/// **The recipe book** — a per-world constant. The band-relative half (can it be made, what would it
/// come out at, what is missing) is each cohort's own `craft_offers`.
pub(crate) fn recipe_catalogue(
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
) -> Vec<RecipeDefState> {
    recipes
        .recipes()
        .map(|(id, recipe)| RecipeDefState {
            id: id.to_string(),
            // The OUTPUT's name, shared by every recipe making it; the recipe's own word is `label`.
            display_name: recipe.row_name(equipment),
            label: recipe.label.clone().unwrap_or_default(),
            craft: recipe.craft.clone(),
            group: group_of(recipe, equipment).to_string(),
            work: recipe.work,
            requires_knowledge: recipe.requires_knowledge.clone(),
            inputs: recipe
                .inputs
                .iter()
                .map(|input| RecipeInputState {
                    material_id: input.material.clone(),
                    amount: input.amount,
                    reads_axis: input.reads.clone().unwrap_or_default(),
                })
                .collect(),
            outputs: recipe
                .outputs
                .iter()
                .map(|output| RecipeOutputState {
                    equipment_id: output.equipment_id().unwrap_or_default().to_string(),
                    material_id: output.material_id().unwrap_or_default().to_string(),
                    amount: output.amount,
                })
                .collect(),
        })
        .collect()
}

/// **The viewer's own crafts, one row per craft the materials table declares.** Which crafts another
/// people has learned, and how far along they are on the ones they have not, is not legible from
/// outside — see `factions.md` → "Which frame sections are viewer-scoped".
///
/// **A row per craft whether or not the ledger holds anything for the viewer.** A people that has
/// learned nothing yet has no ledger entry at all, and every craft still reads unknown at `0` for it;
/// keying the rows off the ledger's factions published no craft list on a fresh world.
pub(crate) fn craft_knowledge_states(
    materials: &MaterialsConfig,
    discovery: &DiscoveryProgressLedger,
    knowledge: &crate::intensification::LadderKnowledge,
    practice: &crate::knowledge_practice::KnowledgePracticeThisTurn,
    viewer: FactionId,
) -> Vec<CraftKnowledgeState> {
    let threshold = knowledge.completion_threshold;
    crate::crafting::crafts_declared_by(materials)
        .into_iter()
        .filter_map(|craft| {
            let id = craft_discovery_id(craft)?;
            Some(CraftKnowledgeState {
                faction: viewer.0,
                craft_id: craft.to_string(),
                display_name: title_from_id(craft),
                known: knows(discovery, viewer, id, threshold),
                progress: discovery.get_progress(viewer, id).to_f32(),
                completion_threshold: threshold,
                items_to_learn: items_to_learn(
                    knowledge,
                    craft,
                    discovery.get_progress(viewer, id),
                ),
                practitioners: practice.practitioners(viewer, id),
            })
        })
        .collect()
}

/// **HOW MANY MORE FINISHED BENCH ITEMS UNTIL `craft` IS KNOWN**, from `progress`.
///
/// Counted by repeating the bench's own credit — the per-item lesson through
/// [`crate::intensification::LadderKnowledge::ledger_credit`], added in the ledger's fixed-point `Scalar` and clamped as
/// `DiscoveryProgressLedger::add_progress` clamps — until the bar [`knows`] tests is reached, so the
/// number is the count of completions that actually finish the craft, never a float division that
/// rounds the other way on a boundary. `0` when already known, or for a craft the ladder does not
/// price (unreachable: `validate` prices every craft).
pub(crate) fn items_to_learn(
    knowledge: &crate::intensification::LadderKnowledge,
    craft: &str,
    progress: crate::scalar::Scalar,
) -> u32 {
    let bar = scalar_from_f32(knowledge.completion_threshold);
    let Some(credit) = knowledge.ledger_credit(craft, knowledge.craft_lesson_per_item) else {
        return 0;
    };
    let step = scalar_from_f32(credit);
    if step <= scalar_zero() {
        return 0;
    }
    let mut now = progress;
    let mut items = 0;
    while now < bar {
        now = (now + step).clamp(scalar_zero(), crate::scalar::Scalar::one());
        items += 1;
    }
    items
}

#[cfg(test)]
/// **The builtin crafting levers as a `'static` bundle** — what every `population_state` fixture in
/// this crate passes, so a fixture asserting on the food ledger does not have to assemble a recipe
/// book to get one. Nothing is known: none of the three crafts ships known, which is the opening
/// state of every campaign.
pub(crate) fn builtin_craft_inputs() -> &'static BandCraftInputs<'static> {
    use std::sync::OnceLock;
    static MATERIALS: OnceLock<std::sync::Arc<MaterialsConfig>> = OnceLock::new();
    static RECIPES: OnceLock<std::sync::Arc<RecipesConfig>> = OnceLock::new();
    static EQUIPMENT: OnceLock<std::sync::Arc<EquipmentConfig>> = OnceLock::new();
    static PLANS: OnceLock<Vec<CraftOfferPlan<'static>>> = OnceLock::new();
    static KNOWN: OnceLock<BTreeMap<String, bool>> = OnceLock::new();
    static LADDER: OnceLock<std::sync::Arc<crate::intensification::LadderConfig>> = OnceLock::new();
    static INPUTS: OnceLock<BandCraftInputs<'static>> = OnceLock::new();
    INPUTS.get_or_init(|| {
        let materials: &'static MaterialsConfig = MATERIALS.get_or_init(MaterialsConfig::builtin);
        let recipes: &'static RecipesConfig = RECIPES.get_or_init(RecipesConfig::builtin);
        let equipment: &'static EquipmentConfig = EQUIPMENT.get_or_init(EquipmentConfig::builtin);
        let ladder: &'static crate::intensification::LadderConfig =
            LADDER.get_or_init(crate::intensification::LadderConfig::builtin);
        BandCraftInputs {
            ladder,
            materials,
            equipment,
            plans: PLANS.get_or_init(|| plan_craft_offers(recipes, equipment, materials)),
            known_crafts: KNOWN.get_or_init(BTreeMap::new),
            recipes,
            reference_build_cost: ladder.reference_build_cost(),
            equipped_elsewhere: builtin_equipped_elsewhere(),
        }
    })
}

#[cfg(test)]
/// **The shipped equipped-elsewhere baselines** — what the capture fills [`EquippedElsewhere`] from,
/// read off the two builtin configs that own them.
pub(crate) fn builtin_equipped_elsewhere() -> EquippedElsewhere {
    EquippedElsewhere {
        scout_vantage_range: crate::labor_config::LaborConfig::builtin()
            .scout
            .vantage_range as f32,
        expedition_sight_range: crate::expedition_config::ExpeditionConfig::builtin()
            .observe_sight_range as f32,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::equipment_config::WearQuantum;

    /// ⛔ **THE DOCK AND THE PANEL READ ONE LIFE FRACTION** (`docs/plan_standing_upkeep.md` §4.9
    /// item 12) — [`batch_life_fraction`], per batch, at the batch's own tier.
    ///
    /// The kit-life notification used to strike its own `(default durability − Σ batch wear) /
    /// durability`, clamped to `[0, 1]`, and the two readings parted company on ordinary ledgers:
    ///
    /// | what the band holds | the panel row | what the dock said |
    /// |---|---|---|
    /// | 2 hoes in **one** batch, seven tenths through the first | `1.30`, healthy | `0.30` — **warn** |
    /// | **two** batches, each half through its unit | `0.50` each, healthy | `0.00` — **danger** |
    ///
    /// Both are read here off the same ledger: the dock's own fraction, and the severity
    /// `equipmentBatches` publishes for every row of that item. The **third** arrangement is the
    /// liveness half — a genuinely spent unit must still colour, or *"they always agree"* would pass
    /// on a pair of readings that never say anything.
    #[test]
    fn the_dock_and_the_ledger_read_one_kit_life() {
        /// The item the review's two arrangements are about: hoes wear on `build_progress` and on
        /// `upkeep_work`, so a keeper band really does run them down.
        const HOES: &str = "hoes";
        /// A stockpile the panel reads **above one fresh unit** — the reading a clamp destroys.
        const A_PAIR: u32 = 2;
        /// One unit, alone in its batch.
        const A_SINGLE: u32 = 1;
        /// Seven tenths through the unit in hand.
        const MOSTLY_THROUGH_THE_FIRST: f32 = 0.7;
        /// Halfway through the unit in hand — twice over, in two separate batches.
        const HALF_THROUGH: f32 = 0.5;
        /// Nineteen twentieths through the only unit there is: below `life_readout.danger_fraction`
        /// on **any** honest reading of one batch.
        const NEARLY_SPENT: f32 = 0.95;

        let equipment = EquipmentConfig::builtin();
        let reference = crate::intensification::LadderConfig::builtin().reference_build_cost();
        let tier = equipment
            .item(HOES)
            .expect("the shipped roster carries hoes")
            .default_tier();
        let durability = tier.starting_durability;
        assert!(
            durability > 0.0,
            "fixture: the item must carry a life, or every fraction below is zero by construction"
        );

        // `(the batches this band holds, what the panel and the dock must both say)`.
        let arrangements: [(&str, Vec<EquipmentBatch>, &str); 3] = [
            (
                "two in one batch, seven tenths through the first",
                vec![batch(
                    A_PAIR,
                    &tier.id,
                    MOSTLY_THROUGH_THE_FIRST * durability,
                )],
                LIFE_HEALTHY,
            ),
            (
                "two batches, each half through its unit",
                vec![
                    batch(A_SINGLE, &tier.id, HALF_THROUGH * durability),
                    batch(A_SINGLE, &tier.id, HALF_THROUGH * durability),
                ],
                LIFE_HEALTHY,
            ),
            (
                "one unit, nearly spent",
                vec![batch(A_SINGLE, &tier.id, NEARLY_SPENT * durability)],
                LIFE_DANGER,
            ),
        ];

        for (name, batches, expected) in arrangements {
            let mut wear = BandEquipment::default();
            wear.restore_batches(HOES, batches);

            let rows: Vec<_> = equipment_batches(&wear, &equipment, reference)
                .into_iter()
                .filter(|row| row.item_id == HOES && row.count > 0)
                .collect();
            assert!(
                !rows.is_empty(),
                "{name}: fixture — the ledger must publish a row per batch held"
            );
            for row in &rows {
                assert_eq!(
                    row.life_severity, expected,
                    "{name}: the panel row colours {expected}"
                );
            }

            let dock = crate::systems::labor::kit_life_fractions(&equipment, Some(&wear));
            let fraction = dock.get(HOES).copied().unwrap_or_else(|| {
                panic!("{name}: the dock reads a life for an item the band holds")
            });
            assert_eq!(
                life_severity(fraction, &equipment),
                expected,
                "{name}: **AND THE DOCK SAYS THE SAME THING** — it is the same producer, read once \
                 per batch and rolled up to the worst (got {fraction})"
            );
        }

        // **The two shapes a second reading destroyed**, pinned directly so a future clamp or a
        // re-summed `wear_of` cannot pass by accident.
        let mut stockpile = BandEquipment::default();
        stockpile.restore_batches(
            HOES,
            vec![batch(
                A_PAIR,
                &tier.id,
                MOSTLY_THROUGH_THE_FIRST * durability,
            )],
        );
        assert!(
            crate::systems::labor::kit_life_fractions(&equipment, Some(&stockpile))[HOES] > 1.0,
            "**A STOCKPILE READS ABOVE ONE FRESH UNIT** — a clamp to `[0, 1]` is what turned 1.30 \
             into a warning"
        );

        let mut two_halves = BandEquipment::default();
        two_halves.restore_batches(
            HOES,
            vec![
                batch(A_SINGLE, &tier.id, HALF_THROUGH * durability),
                batch(A_SINGLE, &tier.id, HALF_THROUGH * durability),
            ],
        );
        assert!(
            crate::systems::labor::kit_life_fractions(&equipment, Some(&two_halves))[HOES] > 0.0,
            "**WEAR IS NOT SUMMED ACROSS BATCHES** — adding two half-worn units to one whole one is \
             what raised a `danger` Alert on mostly-fresh gear"
        );
    }

    /// One batch of `count` units of `tier`, `worn` condition off the unit in hand.
    fn batch(count: u32, tier: &str, worn: f32) -> EquipmentBatch {
        EquipmentBatch {
            count,
            tier: tier.to_string(),
            grade: None,
            wear: worn,
        }
    }

    /// **THE BUILD QUANTUM IS THE ONE WHOSE UNIT IS NOT ITS NOUN**, and this pins the divisor that
    /// turns one into the other — `quantum_units_per_noun`'s only non-identity arm.
    ///
    /// **`hoes` are the item that made it reachable** — they wear on `build_progress` and on nothing
    /// else, so theirs is the first published `equipmentBatches` row that divides by anything. The
    /// **crook** beside them leads with the same quantum, so it divides too; the **sled** declares
    /// `biomass_hauled` first and goes on quoting the haul.
    #[test]
    fn the_build_quanta_are_quoted_against_the_ladders_reference_job() {
        let reference = crate::intensification::LadderConfig::builtin().reference_build_cost();
        assert!(
            reference > 0.0,
            "fixture: the ladder must price its reference job, or the divisor is meaningless"
        );
        assert_eq!(
            quantum_units_per_noun(WearQuantum::BuildProgress, reference),
            reference,
            "a build's noun is the REFERENCE JOB, so its divisor is that job's own work cost — a \
             work unit means nothing to a player holding a hoe"
        );
        for quantum in [
            WearQuantum::Strike,
            WearQuantum::BiomassHauled,
            WearQuantum::BiomassGathered,
            WearQuantum::BiomassCollected,
            WearQuantum::TileRevealed,
            WearQuantum::ItemCrafted,
        ] {
            assert_eq!(
                quantum_units_per_noun(quantum, reference),
                ONE_UNIT_IS_ITS_OWN_NOUN,
                "{quantum:?} counts in its own unit — a kill is a kill"
            );
        }
    }

    /// **THE SLED HEADLINES THE HAUL, NOT THE SLAUGHTER** — `wear[0]` is the entry a life gauge
    /// quotes (`ItemDefinition::headline_wear`), and the order is the model.
    ///
    /// Pinned because it is a **readout** decision a config reorder would silently make. It used to
    /// be asked of `hurdles`, whose `biomass_collected` entry moved onto the sled when the fence
    /// panels became a **material**
    /// (`docs/plan_standing_upkeep.md` §2.7); the new entry was **appended**, precisely so the
    /// sled's gauge goes on reading *"biomass hauled"* and no shipped item's life meter changed
    /// units. **The hoes beside it are an item that leads with the build**, and the second arm pins
    /// that too — the two orderings are one decision seen from both sides.
    #[test]
    fn the_handling_gears_life_gauge_reads_in_butchered_biomass() {
        let equipment = EquipmentConfig::builtin();
        let gear = equipment
            .item("sled")
            .expect("the shipped roster carries the sled");
        let hoes = equipment
            .item("hoes")
            .expect("the shipped roster carries the hoes");
        assert_eq!(
            hoes.headline_wear().per,
            WearQuantum::BuildProgress,
            "a hoe does one job, so its gauge reads in gardens' worth"
        );
        assert_eq!(
            gear.headline_wear().per,
            WearQuantum::BiomassHauled,
            "the sled's gauge reads in hauled biomass, unmoved by the appended pen quantum"
        );
        assert!(
            gear.wears_on(WearQuantum::BiomassCollected),
            "fixture: it must still wear at a pen slaughter, or the ordering claim is vacuous"
        );
        assert_eq!(
            quantum_units_per_noun(
                gear.headline_wear().per,
                crate::intensification::LadderConfig::builtin().reference_build_cost()
            ),
            ONE_UNIT_IS_ITS_OWN_NOUN,
            "so its published `quantaLeft` is a raw biomass count, unconverted"
        );
    }
}

#[cfg(test)]
mod first_call_reason_tests {
    use super::{every_hand_needed_first, REASON_EVERY_HAND_NEEDED_FIRST};
    use crate::components::FirstCall;

    /// **Only the nonzero kinds, largest first, ties in the order holding, keeping, building,
    /// scouting.**
    #[test]
    fn the_reason_names_what_took_the_hands_largest_first() {
        let first = FirstCall {
            scouting: 2,
            keeping: 0,
            building: 0,
            holding: 4,
            crafting: 0,
            pool: 6,
        };
        assert_eq!(
            every_hand_needed_first(&first).as_deref(),
            Some(format!("{REASON_EVERY_HAND_NEEDED_FIRST}4 holding rows, 2 scouting").as_str())
        );
        let tied = FirstCall {
            scouting: 2,
            keeping: 2,
            building: 2,
            holding: 2,
            crafting: 2,
            pool: 10,
        };
        assert_eq!(
            every_hand_needed_first(&tied).as_deref(),
            Some(
                format!(
                    "{REASON_EVERY_HAND_NEEDED_FIRST}2 holding rows, 2 keeping ground, 2 building, 2 scouting, 2 crafting"
                )
                .as_str()
            )
        );
    }

    /// **Hands left over, or none to deal, is not "needed first"** - the order keeps the plain wording.
    #[test]
    fn hands_left_over_keep_the_plain_wording() {
        let left = FirstCall {
            holding: 3,
            pool: 6,
            ..Default::default()
        };
        assert_eq!(every_hand_needed_first(&left), None);
        assert_eq!(every_hand_needed_first(&FirstCall::default()), None);
    }
}
