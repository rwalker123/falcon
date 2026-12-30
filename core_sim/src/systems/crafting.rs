//! **The bench** — one queue per band, **every workable order worked at once**, staffed by the sim
//! (`docs/plan_labor_at_scale.md` "The bench: several orders at once"). The staffing
//! ([`crate::staffing`]) decides each order's crew; this module decides what the crew does with it.
//!
//! Per order, in rank order (priority High to Low, then queue order), per turn:
//!
//! 1. **Seat the hands on items** - in-flight items first, oldest first, each up to the recipe's
//!    `crafters_per_item`, tool-holders first; then, while hands remain, **start one more item**:
//!    its inputs are set aside whole or not at all ([`draw_pass`]) and the grade is fixed there.
//! 2. **Accrue** per item `Σ hands × progress_per_worker_turn × craft_speed`, where a tool-holder's
//!    speed is the bounding tool's and a bare hand's is the **material's** own `hand_working.rate`
//!    (`0` for a material with no `hand_working`, which is how metal refuses itself with no branch).
//! 3. **On `progress >= work`** emit the outputs, charge one wear to the bench tool **if the item was
//!    set aside at the tool**, charge one lesson and count the item against the order.
//! 4. An order that has made everything it asked for leaves the queue.
//!
//! **There is no "you cannot craft that" branch anywhere in here.** Every refusal is a zero: a zero
//! rate, a zero draw (short of material), a zero crew. An unstaffed order draws nothing and its
//! in-flight items keep pile and progress. The *client* renders the reasoned refusal.

use bevy::prelude::*;

use crate::{
    components::{
        BandBench, BandEquipment, BatchGrade, BenchCrew, BenchOrder, DrawnInputs, DrawnMaterial,
        FinishedBatch, ItemInFlight, LocalStore, PopulationCohort, SourcePriority,
    },
    crafting::{craft_discovery_id, HAND_WORKING_MATERIAL_EFFICIENCY},
    equipment_config::{EquipmentConfigHandle, EquipmentStat},
    intensification::{knows, LadderConfigHandle, LadderKnowledge},
    leaders::LeaderSpecialty,
    leadership::BandLeadership,
    leadership_config::LeadershipConfigHandle,
    materials_config::{MaterialsConfig, MaterialsConfigHandle},
    orders::FactionId,
    recipes_config::{RecipeDef, RecipesConfigHandle},
    resources::DiscoveryProgressLedger,
    scalar::{scalar_from_f32, scalar_zero, Scalar},
};

/// **One item finished charges one wear and one lesson.** Named so the two charges read off the same
/// number at the same site rather than each carrying a literal `1.0` that could be retuned apart.
const ONE_ITEM: f32 = 1.0;

/// **The tiers a band's bench resolves for one material** — the tool's if it has a live one, the
/// material's own bare-handed readings otherwise.
///
/// **The unequipped side of all three is a property of the MATERIAL, never of the absent tool** (one
/// home per fact — a tool that is not there cannot declare anything), which is why this is resolved
/// here rather than through `EquipmentConfig::two_tier`: that fallback searches the whole item table
/// and would answer the loom's numbers for a band scraping a hide.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BenchTiers {
    /// Progress multiplier. `0` when the material cannot be worked bare-handed and no tool is
    /// present — the whole refusal.
    pub speed: f32,
    /// The best reading the output can realize.
    pub quality_ceiling: f32,
    /// The fraction of the recipe's stated input amounts a draw actually consumes.
    pub material_efficiency: f32,
    /// Whether a live tool supplied any of the above — what the wear charge is gated on.
    pub tooled: bool,
}

/// Resolve [`BenchTiers`] for `material` against this band's ledger. Public to the crate so the
/// forecast/readout side can quote exactly what the bench will pay.
pub fn bench_tiers(
    material: &str,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> BenchTiers {
    bench_tiers_with(material, materials, equipment, wear, true)
}

/// [`bench_tiers`], optionally ignoring the bench tool: `with_tool == false` is the **bare hand's**
/// tiers, which a crafter with no tool in hand works at.
pub fn bench_tiers_with(
    material: &str,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
    with_tool: bool,
) -> BenchTiers {
    let hand = materials
        .material(material)
        .and_then(|def| def.hand_working);
    let bare = BenchTiers {
        speed: hand.map_or(0.0, |hand| hand.rate),
        quality_ceiling: hand.map_or(0.0, |hand| hand.quality_ceiling),
        material_efficiency: HAND_WORKING_MATERIAL_EFFICIENCY,
        tooled: false,
    };
    let Some(tool) = materials
        .craft_of(material)
        .and_then(|craft| equipment.live_bench_tool(craft, wear))
        .filter(|_| with_tool)
    else {
        return bare;
    };
    // **Present effects apply; absent ones do not** — the same "only declared values participate"
    // clause `KitChoice::multiplier` runs on. A speed-only tool leaves the ceiling and the
    // efficiency exactly where the bare hand had them, and that is fine: no land is better at
    // speed, so a speed-only tool never touches the move/stay decision.
    BenchTiers {
        speed: tool
            .craft_stat(EquipmentStat::CraftSpeed)
            .unwrap_or(bare.speed),
        quality_ceiling: tool
            .craft_stat(EquipmentStat::CraftQualityCeiling)
            .unwrap_or(bare.quality_ceiling),
        material_efficiency: tool
            .craft_stat(EquipmentStat::CraftMaterialEfficiency)
            .unwrap_or(bare.material_efficiency),
        tooled: true,
    }
}

/// **How much of one input a pass consumes** — the recipe's stated amount after the tool's
/// efficiency. One helper, so the availability test and the withdrawal cannot disagree about the
/// number and leave the bench short mid-draw.
pub(crate) fn required(amount: f32, efficiency: f32) -> Scalar {
    scalar_from_f32(amount * efficiency)
}

/// **Draw a pass's inputs and fix the grade, or draw nothing at all.**
///
/// The availability test runs over **every** input before a single unit moves, which is what makes
/// *"a short draw withdraws nothing"* true rather than "withdraws until it runs out". `None` is a
/// short draw: the store is untouched and the bench stays undrawn.
///
/// The returned pile carries **what the store actually lost**, per input row and in the recipe's own
/// order. The recipe's stated amount is not that number — the tool's material efficiency sits
/// between them — and the readout that names what a cleared job destroys has to name the real one.
fn draw_pass(
    store: &mut LocalStore,
    recipe: &RecipeDef,
    tiers: &BenchTiers,
    materials: &MaterialsConfig,
) -> Option<DrawnInputs> {
    let efficiency = tiers.material_efficiency;
    if !pass_is_affordable(store, recipe, tiers) {
        return None;
    }
    let mut reading = None;
    let mut withdrawn = Vec::with_capacity(recipe.inputs.len());
    let at_tool = tiers.tooled;
    for input in &recipe.inputs {
        let axis = spend_axis(input, materials);
        let draws = store.take_material(&input.material, axis, required(input.amount, efficiency));
        if let Some(read) = input.reads.as_deref() {
            reading = weighted_reading(&draws, read);
        }
        let amount = draws
            .iter()
            .map(|draw| draw.amount)
            .fold(scalar_zero(), |total, amount| total + amount);
        withdrawn.push(DrawnMaterial {
            material: input.material.clone(),
            // **Summed over the batches the draw touched**, because worst-first spends a row across
            // as many piles as it needs to fill it.
            amount,
            batches: draws,
        });
    }
    Some(fix_grade(
        recipe,
        reading,
        withdrawn,
        tiers.quality_ceiling,
        at_tool,
        materials,
    ))
}

/// **ONE MATERIAL A QUEUED RUN WANTS MORE OF THAN THE STOCK HAS FOR IT** — a row of
/// [`QueueForecast::orders`]. `held` is what was *left for this order* after the orders ahead of it
/// claimed theirs, never the whole store, so `short = required - held` is this order's own gap.
#[derive(Debug, Clone, PartialEq)]
pub struct MaterialNeed {
    /// The material id.
    pub material: String,
    /// Every pass still to draw, at the band's current tiers.
    pub required: Scalar,
    /// What the queue left in the store for this order.
    pub held: Scalar,
    /// `required - held`; always `> 0` on an emitted row.
    pub short: Scalar,
}

/// **WHAT THE BENCH'S WHOLE QUEUE WILL NEED, AGAINST THE STOCK** — [`queue_material_shortfalls`]'
/// answer. Both the wire and the event-dock notice read this one value.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct QueueForecast {
    /// One entry per order, index-aligned with [`BandBench::orders`]; each holds only the materials
    /// that order is short of, in recipe-input order. Empty for an order the stock covers.
    pub orders: Vec<Vec<MaterialNeed>>,
    /// The stock left per material after the whole queue's claims — only the materials some order
    /// claimed. [`Self::left_of`] answers for any material.
    left: std::collections::BTreeMap<String, Scalar>,
}

impl QueueForecast {
    /// **What the store still has of `material` once every queued order has claimed its share** — a
    /// suggestion lands at the queue's end, so this is the stock it draws against.
    pub fn left_of(&self, store: &LocalStore, material: &str) -> Scalar {
        self.left
            .get(material)
            .copied()
            .unwrap_or_else(|| store.material_total(material))
    }

    /// **The whole queue's gap per material** — every order's `short` summed, in id order. What the
    /// event-dock notice judges, so it and the per-order wire rows cannot disagree.
    pub fn short_by_material(&self) -> std::collections::BTreeMap<&str, Scalar> {
        let mut total = std::collections::BTreeMap::new();
        for need in self.orders.iter().flatten() {
            let sum = total
                .entry(need.material.as_str())
                .or_insert_with(scalar_zero);
            *sum = Scalar::from_raw(sum.raw().saturating_add(need.short.raw()));
        }
        total
    }
}

/// **WHAT A RUN OF `passes` PASSES OF `recipe` NEEDS THAT THE STOCK CANNOT COVER**, each input's
/// need being `passes x` [`required`] at `tiers`. The queue forecast and the suggestion forecast
/// share it so a queued order and a suggested count are weighed by one rule. `claim` is told each
/// material's total need and returns what it could set aside for it.
fn run_needs(
    recipe: &RecipeDef,
    passes: u32,
    tiers: &BenchTiers,
    mut claim: impl FnMut(&str, Scalar) -> Scalar,
) -> Vec<MaterialNeed> {
    // One row per material even if a recipe lists it twice, so a claim is made once per material.
    let mut wanted: Vec<(&str, Scalar)> = Vec::new();
    for input in &recipe.inputs {
        // **Saturating on the raw fixed-point value**: an order's count is a `u32` the player (or a
        // test) may set arbitrarily high, and `Scalar`'s own `*` would overflow before it saturated.
        let need = Scalar::from_raw(
            required(input.amount, tiers.material_efficiency)
                .raw()
                .saturating_mul(i64::from(passes)),
        );
        match wanted.iter_mut().find(|(id, _)| *id == input.material) {
            Some((_, total)) => *total = Scalar::from_raw(total.raw().saturating_add(need.raw())),
            None => wanted.push((input.material.as_str(), need)),
        }
    }
    wanted
        .into_iter()
        .filter_map(|(material, required)| {
            let held = claim(material, required);
            // Judged at two decimals (`logistics::has_enough`), and the gap stated in them, so a row
            // never reads a lack of 0.00.
            let (need, have) = (required.to_f32(), held.to_f32());
            (!crate::logistics::has_enough(have, need)).then(|| MaterialNeed {
                material: material.to_string(),
                required,
                held,
                short: scalar_from_f32(crate::logistics::lack_amount(need, have)),
            })
        })
        .collect()
}

/// **WHAT THE WHOLE QUEUE WILL NEED THAT THE STOCK ON HAND CANNOT COVER** — the look past one pass
/// that [`pass_is_affordable`] cannot take: an order of 6 spears that can draw pass 1 but not passes
/// 2-6 is short, and the band should hear it before the bench stalls.
///
/// **An order's need** is, per input material, the passes it still has to DRAW x [`required`] at the
/// band's *current* tiers for the recipe's bench material. Passes still to draw is
/// [`BenchOrder::remaining`](crate::components::BenchOrder::remaining) less one when the order already holds its pile (that pile is in hand).
///
/// **The queue's order is the order the bench spends in**: orders are walked head first against a
/// running copy of the store's per-material total, each claiming `min(need, left)`, so a later
/// order sees only what the earlier ones left. A row is emitted only where `need > held`.
///
/// **Stock on hand only** — no inflow projection and no tier change from tool wear. The remedy a
/// shortage names is *fetch more*, so a forecast that assumed the take would deliver it would hide
/// the very thing it exists to say. An order whose recipe is gone from the book, or that has no
/// bench material, claims nothing and has no rows.
pub fn queue_material_shortfalls(
    bench: Option<&BandBench>,
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> QueueForecast {
    let mut forecast = QueueForecast::default();
    let Some(bench) = bench else {
        return forecast;
    };
    forecast.orders = vec![Vec::new(); bench.orders.len()];
    for index in bench.ranked() {
        let order = &bench.orders[index];
        let rows = match recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| Some((recipe, recipe.bench_material()?)))
        {
            Some((recipe, material)) => {
                let tiers = bench_tiers(material, materials, equipment, wear);
                let passes = order.remaining().saturating_sub(order.items.len() as u32);
                let left = &mut forecast.left;
                run_needs(recipe, passes, &tiers, |id, need| {
                    let slot = left
                        .entry(id.to_string())
                        .or_insert_with(|| store.material_total(id));
                    let claimed = need.min(*slot);
                    *slot -= claimed;
                    claimed
                })
            }
            None => Vec::new(),
        };
        forecast.orders[index] = rows;
    }
    forecast
}

/// **WHAT THE WHOLE QUEUE WILL DRAW, GROSS OF STOCK** - per material, the passes every order still has
/// to DRAW x [`required`] at the band's current tiers: the same walk as [`queue_material_shortfalls`]
/// (one `run_needs`, the same passes and tiers) with every claim granted whole, so nothing is netted
/// against what the store holds. `skip` leaves an order out (an order the chief only holds in spare).
pub fn queue_material_needs(
    bench: Option<&BandBench>,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
    skip: impl Fn(&crate::components::BenchOrder) -> bool,
) -> std::collections::BTreeMap<String, f32> {
    let mut needs: std::collections::BTreeMap<String, f32> = std::collections::BTreeMap::new();
    let Some(bench) = bench else {
        return needs;
    };
    for order in bench.orders.iter().filter(|order| !skip(order)) {
        let Some((recipe, material)) = recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| Some((recipe, recipe.bench_material()?)))
        else {
            continue;
        };
        let tiers = bench_tiers(material, materials, equipment, wear);
        let passes = order.remaining().saturating_sub(order.items.len() as u32);
        run_needs(recipe, passes, &tiers, |id, need| {
            *needs.entry(id.to_string()).or_default() += need.to_f32();
            need
        });
    }
    needs
}

/// **WHAT A SUGGESTED COUNT OF `item` WOULD NEED THAT THE QUEUE LEAVES UNCOVERED** — `count` units
/// is `ceil(count / the recipe's per-pass output of the item)` passes of `recipe`, drawn against
/// [`QueueForecast::left_of`]: a queued suggestion lands at the queue's end. Empty when the stock
/// covers it. Nothing is claimed — a suggestion is a forecast, not an order.
pub fn suggestion_material_shortfalls(
    forecast: &QueueForecast,
    store: &LocalStore,
    recipe: &RecipeDef,
    item: &str,
    count: u32,
    tiers: &BenchTiers,
) -> Vec<MaterialNeed> {
    let per_pass: f32 = recipe
        .outputs
        .iter()
        .filter(|output| output.equipment_id() == Some(item))
        .map(|output| output.amount)
        .sum();
    if per_pass <= 0.0 {
        return Vec::new();
    }
    let passes = (count as f32 / per_pass).ceil() as u32;
    run_needs(recipe, passes, tiers, |id, _| forecast.left_of(store, id))
}

/// **Can the store pay for one pass right now?** — the availability half of [`draw_pass`], factored
/// out because the *projection* ([`bench_material_rate`]) has to ask the same question the draw will
/// ask and a second reading of it would be free to drift from the one that actually spends.
fn pass_is_affordable(store: &LocalStore, recipe: &RecipeDef, tiers: &BenchTiers) -> bool {
    // **"Enough" is judged at two decimals** (`logistics::has_enough`, the one rule the shortfall
    // reads too): a band the shortfall calls covered always has what the draw asks. The draw itself
    // takes what is there (`take_material` never goes below zero or mints material).
    recipe.inputs.iter().all(|input| {
        crate::logistics::has_enough(
            store.material_total(&input.material).to_f32(),
            required(input.amount, tiers.material_efficiency).to_f32(),
        )
    })
}

/// **THE HANDS AN ORDER WORKS WITH THIS TURN** - its staffed crew less what a hunting-by-need muster
/// has borrowed (`lent`), the loan coming off the hand-workers first and then the tool-holders.
pub fn hands_after_loan(crew: BenchCrew, lent: u32) -> BenchCrew {
    let from_hand = lent.min(crew.by_hand);
    let from_tool = (lent - from_hand).min(crew.at_tool);
    BenchCrew {
        at_tool: crew.at_tool - from_tool,
        by_hand: crew.by_hand - from_hand,
    }
}

/// **WHAT ONE ORDER ACCRUES IN A TURN**, over every item it works - `Σ hands × progress per worker
/// turn × craft speed`. The one authority the wire's `ratePerTurn` and the bench's material income
/// read, and the sum the turn's accrual is made of ([`rate_per_turn`]).
#[allow(clippy::too_many_arguments)] // the crew, the material, three configs and the band's two factors
pub fn order_rate(
    crew: BenchCrew,
    lent: u32,
    material: &str,
    crafting: &crate::recipes_config::CraftingTuning,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
    // The bench's [`BandBench::work_rate`].
    work_rate: f32,
) -> f32 {
    let hands = hands_after_loan(crew, lent);
    let tool = bench_tiers(material, materials, equipment, wear).speed;
    let hand = bench_tiers_with(material, materials, equipment, wear, false).speed;
    rate_per_turn(hands.at_tool, hands.by_hand, crafting, tool, hand) * work_rate
}

/// **An order that will bank this turn, with the pace it runs at** - what [`bench_material_rate`] and
/// [`bench_made_rate`] (the goods made) and [`bench_input_rate`] (the goods taken in) all read, so the two halves of one bench
/// cannot describe different orders.
struct RunningOrder<'a> {
    order: &'a BenchOrder,
    recipe: &'a RecipeDef,
    /// The recipe's bench material, whose tool and hand speeds the crew works at.
    material: &'a str,
    /// The crew at work, net of the hands lent to a hunt.
    hands: BenchCrew,
    /// Passes of the recipe finished per turn: `order_rate / work`.
    passes: f32,
}

/// **THE ORDERS THAT WOULD ACTUALLY BANK, in rank order.** An order with no item in flight that cannot
/// start one (short of an input) takes nobody and banks nothing, whatever crew is stamped on it.
fn running_orders<'a>(
    bench: Option<&'a BandBench>,
    lent: &[u32],
    store: &LocalStore,
    recipes: &'a crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> Vec<RunningOrder<'a>> {
    let Some(bench) = bench else {
        return Vec::new();
    };
    let plan = bench_plan(bench, store, recipes, materials, equipment, wear);
    bench
        .ranked()
        .into_iter()
        .filter(|&index| plan.orders[index].workable)
        .filter_map(|index| {
            let order = &bench.orders[index];
            let recipe = recipes.recipe(&order.recipe_id)?;
            let material = recipe.bench_material()?;
            let lent = lent.get(index).copied().unwrap_or(0);
            let rate = order_rate(
                order.crew,
                lent,
                material,
                &recipes.crafting,
                materials,
                equipment,
                wear,
                bench.work_rate(),
            );
            (recipe.work > 0.0 && rate > 0.0).then(|| RunningOrder {
                order,
                recipe,
                material,
                hands: hands_after_loan(order.crew, lent),
                passes: rate / recipe.work,
            })
        })
        .collect()
}

/// **WHAT THE BENCH TAKES OUT OF THE STORE, PER TURN, PER MATERIAL** - the steady rate behind the
/// lumpy draw. A whole item's inputs leave the store the turn it is started ([`draw_pass`]), so the
/// real figure is nothing for turns and then all of it; this is that draw spread over the turns the
/// crew takes, the same pace [`bench_material_rate`] publishes the output at.
///
/// **Only items not yet started count**: an item in flight already has its inputs set aside, so an
/// order whose last items are all in hand takes nothing more. An order's passes a turn are therefore
/// capped at the items it still has to start.
///
/// The amount per pass is what the draw would take ([`required`]): the tool's material saving on the
/// share of the pace the tool-holders set, the bare hand's on the rest. In the store's own units.
pub fn bench_input_rate(
    bench: Option<&BandBench>,
    lent: &[u32],
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> std::collections::BTreeMap<String, f32> {
    let mut rates = std::collections::BTreeMap::new();
    for running in running_orders(bench, lent, store, recipes, materials, equipment, wear) {
        let RunningOrder {
            order,
            recipe,
            material,
            hands,
            passes,
        } = running;
        let to_start = order.remaining().saturating_sub(order.items.len() as u32);
        let passes = passes.min(to_start as f32);
        if passes <= 0.0 {
            continue;
        }
        let tool = bench_tiers_with(material, materials, equipment, wear, true);
        let hand = bench_tiers_with(material, materials, equipment, wear, false);
        let tool_pace = hands.at_tool as f32 * tool.speed;
        let tool_share = tool_pace / (tool_pace + hands.by_hand as f32 * hand.speed);
        for input in &recipe.inputs {
            let at_tool = required(input.amount, tool.material_efficiency).to_f32();
            let by_hand = required(input.amount, hand.material_efficiency).to_f32();
            *rates.entry(input.material.clone()).or_insert(0.0) +=
                passes * (at_tool * tool_share + by_hand * (1.0 - tool_share));
        }
    }
    rates
}

/// **WHAT THE BENCH PUTS INTO THE STORE, PER TURN, PER MATERIAL**, in the store's own units: each
/// material output's amount times the order's passes a turn, the passes capped at the units the order
/// still owes. The made twin of [`bench_input_rate`], over the same [`running_orders`].
///
/// [`bench_material_rate`] is the other reading of the same outputs: it weighs a counted material by
/// the upkeep panels it covers, which is not the unit the store holds.
pub fn bench_made_rate(
    bench: Option<&BandBench>,
    lent: &[u32],
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> std::collections::BTreeMap<String, f32> {
    let mut rates = std::collections::BTreeMap::new();
    for running in running_orders(bench, lent, store, recipes, materials, equipment, wear) {
        let RunningOrder {
            order,
            recipe,
            passes,
            ..
        } = running;
        let passes = passes.min(order.remaining() as f32);
        if passes <= 0.0 {
            continue;
        }
        for output in &recipe.outputs {
            if let Some(material) = output.material_id() {
                *rates.entry(material.to_string()).or_insert(0.0) += output.amount * passes;
            }
        }
    }
    rates
}

/// **WHAT THE BENCH WILL BANK, PER TURN, PER MATERIAL** - the forward half of a band's
/// `material_upkeep_income` (`docs/plan_standing_upkeep.md` §2.7), and the **one producer** of it:
/// the wire's `material_upkeep_income` row and [`crate::systems::labor`]'s material-shortfall Alert
/// both read this.
///
/// Every staffed order contributes `rate / work x the output's amount` through [`order_rate`], the
/// accrual [`advance_crafting`] runs with. **Only MATERIAL outputs count**, and an order with nobody
/// working it (or no workable item) banks nothing: the staffing gave a crew only to orders that can
/// start or continue an item, so `crew > 0` is the "would actually bank" gate. `lent` is the hands
/// each order lends to a hunt this turn (index-aligned with the queue).
#[allow(clippy::too_many_arguments)] // the bench, its store, three configs, the ladder and the wear
pub fn bench_material_rate(
    bench: Option<&BandBench>,
    lent: &[u32],
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    ladder: &crate::intensification::LadderConfig,
    wear: &BandEquipment,
) -> std::collections::BTreeMap<String, f32> {
    let mut rates = std::collections::BTreeMap::new();
    for order in running_orders(bench, lent, store, recipes, materials, equipment, wear) {
        let RunningOrder { recipe, passes, .. } = order;
        for output in &recipe.outputs {
            if let Some(material) = output.material_id() {
                // **A COUNTED MATERIAL IS INCOME IN THE PANELS ITS BILL IS STATED IN** — a unit
                // the bench banks covers `max(reading, floor) / standard` panels of the upkeep
                // axis, so a bill and the rate that meets it share a currency.
                let per_unit = ladder.upkeep_count_axis_of(material).map_or(1.0, |axis| {
                    let reading = match output.characteristics.get(axis) {
                        Some(crate::recipes_config::OutputReading::Fixed(value)) => Some(*value),
                        // A copied axis reads what the input pile holds, capped at the ceiling
                        // this bench works the input at; no pile yet reads the standard.
                        Some(crate::recipes_config::OutputReading::Copied {
                            material: input,
                            axis: from,
                        }) => store.material_average_reading(input, from).map(|held| {
                            held.min(bench_tiers(input, materials, equipment, wear).quality_ceiling)
                        }),
                        None => None,
                    };
                    reading.map_or(1.0, |reading| {
                        ladder.material_counting.panels_per_unit(reading)
                    })
                });
                *rates.entry(material.to_string()).or_insert(0.0) +=
                    output.amount * passes * per_unit;
            }
        }
    }
    rates
}

/// **What a set of hands accrues in one turn** - `Σ hands × progress_per_worker_turn × craft_speed`,
/// a tool-holder at the tool's speed and a bare hand at the material's own.
///
/// **One authority**, because the sim applies it and the wire publishes it: a readout that recomputed
/// the product beside this one would be free to drop the `craft_speed` term, and that term is exactly
/// what makes a *worker-turn* not a worker's turn (bare-handed organics work at `0.5`, so two
/// crafters deliver one unit a turn, not two).
///
/// `0` is the whole refusal: no crew, or a material with no tool and no bare-handed rate.
pub fn rate_per_turn(
    at_tool: u32,
    by_hand: u32,
    crafting: &crate::recipes_config::CraftingTuning,
    tool_speed: f32,
    hand_speed: f32,
) -> f32 {
    (at_tool as f32 * tool_speed + by_hand as f32 * hand_speed) * crafting.progress_per_worker_turn
}

/// **Which axis a row is SPENT worst-first on** — the read axis where the row names one, and the
/// material's own **first declared axis** everywhere else.
///
/// Either way the poor stock goes before the good, which is the only ordering that does not silently
/// burn the player's best hide on the first thing they make. The fallback decides only *which pile*,
/// never how much, so it has to be deterministic rather than right.
///
/// ⛔ **`reads` IS OVERLOADED, and this is the half that survives everywhere.** It names the grade's
/// axis *and* this spend order. Deleting `reads` from a recipe to stop it quoting a grade would
/// silently move the spend order onto the material's first declared axis — for `hurdles` that is
/// hide by `toughness` instead of `suppleness`, a different pile eaten. The grade is gated in
/// [`RecipeDef::grade_for`] for exactly that reason.
fn spend_axis<'a>(
    input: &'a crate::recipes_config::RecipeInput,
    materials: &'a MaterialsConfig,
) -> &'a str {
    input
        .reads
        .as_deref()
        .or_else(|| spend_axis_for(&input.material, materials))
        .unwrap_or_default()
}

/// **The amount-weighted average of a set of draws on one axis** — the number the grade is selected
/// from. `None` when nothing came out, which is what an empty store gives.
fn weighted_reading(draws: &[crate::components::MaterialDraw], axis: &str) -> Option<f32> {
    let mut amount = scalar_zero();
    let mut weighted = 0.0f32;
    for draw in draws {
        let reading = draw.characteristics.get(axis).copied().unwrap_or_default();
        weighted += reading * draw.amount.to_f32();
        amount += draw.amount;
    }
    (amount > scalar_zero()).then(|| weighted / amount.to_f32())
}

/// **The grade a draw WOULD fix, without drawing** — what a published craft offer quotes.
///
/// It runs the same two steps the bench runs and in the same order — the store's own worst-first
/// spend order ([`LocalStore::preview_take_material`]), then `min(reading, ceiling)` against the
/// recipe's seams — so the number on the panel is the number the next completion is stamped with.
/// Anything less shared would let the two drift, and a grade that changes the moment you press Make
/// is worse than no grade at all.
///
/// `None` for a recipe that reads nothing, and for a band whose store holds none of the read
/// material: an offer that is short quotes no grade rather than quoting the grade of nothing.
///
/// **Also `None` for a recipe whose outputs are all materials**, via [`RecipeDef::grade_for`] — the
/// offer would otherwise quote a grade the bench never stamps, because a material batch has no
/// grade field. Such a recipe still declares `reads`, and it still means something: `reads` is
/// **overloaded**, naming both the axis a grade is read from *and* the axis the input is spent
/// worst-first on ([`spend_axis`]). Only the second half applies here, so the gate lives on the
/// grade and not on the config.
pub fn preview_grade(
    store: &LocalStore,
    recipe: &RecipeDef,
    tiers: &BenchTiers,
    materials: &MaterialsConfig,
) -> Option<String> {
    let input = recipe.reading_input()?;
    let axis = input.reads.as_deref()?;
    let draws = store.preview_take_material(
        &input.material,
        spend_axis(input, materials),
        required(input.amount, tiers.material_efficiency),
    );
    let reading = weighted_reading(&draws, axis)?;
    recipe
        .grade_for(reading.min(tiers.quality_ceiling), materials)
        .map(str::to_string)
}

/// The material's first declared axis — the deterministic spend order for a row the recipe does not
/// read. `None` for a material the table does not carry, which `validate_against` makes unreachable.
fn spend_axis_for<'a>(material: &str, materials: &'a MaterialsConfig) -> Option<&'a str> {
    materials
        .material(material)?
        .characteristics
        .first()
        .map(String::as_str)
}

/// **CAN THE STORE PAY FOR ONE ITEM OF `recipe_id` RIGHT NOW** - the recipe is in the book, has a
/// bench material, and the inputs for one item (at the band's current tiers) are on hand. The
/// question auto-craft asks of a suggestion before it queues it.
pub fn recipe_is_drawable(
    recipe_id: &str,
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> bool {
    let Some(recipe) = recipes.recipe(recipe_id) else {
        return false;
    };
    let Some(material) = recipe.bench_material() else {
        return false;
    };
    pass_is_affordable(
        store,
        recipe,
        &bench_tiers(material, materials, equipment, wear),
    )
}

/// **ONE ORDER AS THE STAFFING SEES IT** - [`bench_plan`]'s row for a queue index.
#[derive(Debug, Clone, Default)]
pub struct BenchOrderPlan {
    /// Whether the order can take a crafter: it has an item in flight or can start one now, its
    /// recipe is in the book, and its material can be worked (a tool is live, or a bare hand has a
    /// rate). An order short of an input with nothing in flight is not workable and takes nobody.
    pub workable: bool,
    /// The order's rank.
    pub priority: SourcePriority,
    /// Whether only hands with nothing else to do may work the order
    /// ([`crate::components::BenchOrder::is_spare_hands_only`]): both staffings deal it last.
    pub spare_hands_only: bool,
    /// `crafters_per_item x (items in flight + items it could start now)`.
    pub crew_cap: u32,
    /// The recipe's `crafters_per_item`.
    pub per_item: u32,
    /// The bench tool item the recipe's material uses, when it has one (a kit of one unit: one tool is
    /// held by one crafter).
    pub tool_item: Option<std::sync::Arc<str>>,
    /// Whether a bare hand adds anything on this order's material.
    pub bare_can_work: bool,
    /// What the order makes, for the kit step ([`BenchKit`]).
    pub kit: BenchKit,
}

/// **WHAT AN ORDER MAKES, AS THE STAFFING'S KIT STEP READS IT**: the equipment items its recipe
/// outputs, and - for an order making a bench tool - the equipment items made from the material that
/// tool bounds (the tool crews the wait on all of them).
#[derive(Debug, Clone, Default)]
pub struct BenchKit {
    /// The equipment items the order's recipe outputs.
    pub makes: Vec<std::sync::Arc<str>>,
    /// For a tool order: every equipment item some recipe makes from the material the tool bounds.
    pub tool_serves: Vec<std::sync::Arc<str>>,
    /// The recipe's `crafters_per_item`.
    pub crafters_per_item: u32,
    /// What finishing the order's first item makes available to the rows, and how fast the order
    /// gets there; `None` when the order makes no equipment.
    pub credit: Option<KitCredit>,
}

/// **THE KITS AN ORDER WILL HAND THE WORK ROWS, and the rates that decide when.**
#[derive(Debug, Clone)]
pub struct KitCredit {
    /// The equipment item the order makes.
    pub item: std::sync::Arc<str>,
    /// Units of the item the order still owes (`remaining items x output amount`).
    pub units: f32,
    /// Worker-turns still owed on the whole order (`remaining x work - progress`).
    pub work_remaining: f32,
    /// Progress a turn one crafter holding the bench tool banks (`craft speed x progress per
    /// worker-turn`, the term [`rate_per_turn`] sums).
    pub rate_per_tool_crafter: f32,
    /// Progress a turn one bare-handed crafter banks.
    pub rate_per_hand_crafter: f32,
}

/// **THE BENCH'S ORDERS AS THE STAFFING PASSES NEED THEM** - one row per queue index, aligned with
/// [`BandBench::orders`], plus the rank order.
#[derive(Debug, Clone, Default)]
pub struct BenchPlan {
    pub orders: Vec<BenchOrderPlan>,
    /// Queue indices, priority High to Low and then queue order.
    pub rank: Vec<usize>,
}

/// **WHAT EACH ORDER CAN TAKE** - workable, its cap, its tool.
///
/// **The cap is struck sequentially in rank order against a clone of the band's store**: each
/// higher-ranked order's startable items deduct their inputs first, so two orders cannot both be
/// credited with the same hide. An item that cannot be supplied takes nobody, and the cap is never
/// larger than `crafters_per_item x items still to make`. **Approximation, documented:** the
/// startable count is struck at hand-working amounts (a tool's efficiency only lowers a cost).
pub fn bench_plan(
    bench: &BandBench,
    store: &LocalStore,
    recipes: &crate::recipes_config::RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    wear: &BandEquipment,
) -> BenchPlan {
    let mut plan = BenchPlan {
        orders: vec![BenchOrderPlan::default(); bench.orders.len()],
        rank: bench.ranked(),
    };
    if bench.orders.is_empty() {
        return plan;
    }
    let mut left = store.clone();
    for &index in &plan.rank {
        let order = &bench.orders[index];
        let Some((recipe, material)) = recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| Some((recipe, recipe.bench_material()?)))
        else {
            continue;
        };
        let tool_live = materials
            .craft_of(material)
            .is_some_and(|craft| equipment.live_bench_tool(craft, wear).is_some());
        let bare = bench_tiers_with(material, materials, equipment, wear, false);
        let bare_can_work = bare.speed > 0.0;
        let can_be_worked = bare_can_work || tool_live;
        let in_flight = order.items.len() as u32;
        let to_start = order.remaining().saturating_sub(in_flight);
        let mut startable = 0u32;
        while can_be_worked && startable < to_start && pass_is_affordable(&left, recipe, &bare) {
            for input in &recipe.inputs {
                left.take_material(
                    &input.material,
                    spend_axis(input, materials),
                    required(input.amount, bare.material_efficiency),
                );
            }
            startable += 1;
        }
        let items = in_flight + startable;
        let per_item = recipe.crafters_per_item.max(1);
        let makes: Vec<std::sync::Arc<str>> = recipe
            .outputs
            .iter()
            .filter_map(|output| output.equipment_id().map(std::sync::Arc::from))
            .collect();
        // A tool order serves every item made from any material of the craft its output tool bounds.
        let bounded: Vec<&str> = makes
            .iter()
            .filter_map(|item| equipment.item(item)?.bounds_craft())
            .collect();
        let tool_serves: Vec<std::sync::Arc<str>> = recipes
            .recipes()
            .filter(|(_, other)| {
                other
                    .bench_material()
                    .and_then(|m| materials.craft_of(m))
                    .is_some_and(|craft| bounded.contains(&craft))
            })
            .flat_map(|(_, other)| other.outputs.iter())
            .filter_map(|output| output.equipment_id().map(std::sync::Arc::from))
            .collect();
        let progress = recipes.crafting.progress_per_worker_turn;
        let credit = recipe
            .outputs
            .iter()
            .find_map(|output| Some((output.equipment_id()?, output.amount)))
            .map(|(item, amount)| KitCredit {
                item: std::sync::Arc::from(item),
                units: order.remaining() as f32 * amount,
                work_remaining: (order.remaining() as f32 * recipe.work
                    - order.progress_total().to_f32())
                .max(0.0),
                rate_per_tool_crafter: bench_tiers(material, materials, equipment, wear).speed
                    * progress
                    * bench.work_rate(),
                rate_per_hand_crafter: bare.speed * progress * bench.work_rate(),
            });
        plan.orders[index] = BenchOrderPlan {
            workable: can_be_worked && items > 0,
            priority: order.priority,
            spare_hands_only: order.is_spare_hands_only(),
            crew_cap: if can_be_worked { per_item * items } else { 0 },
            per_item,
            tool_item: materials
                .craft_of(material)
                .and_then(|craft| equipment.bench_tool_for(craft))
                .map(|(id, _)| std::sync::Arc::from(id)),
            bare_can_work,
            kit: BenchKit {
                makes,
                tool_serves,
                crafters_per_item: per_item,
                credit,
            },
        };
    }
    plan
}

/// **The bench, once per band per turn** - see the module doc.
///
/// Scheduled after `advance_labor_allocation` so it draws on the materials **this turn's** take
/// delivered, and after the staffing that wrote every order's crew.
#[allow(clippy::too_many_arguments)]
pub fn advance_crafting(
    mut bands: Query<(
        &mut PopulationCohort,
        &mut BandBench,
        &mut BandEquipment,
        &crate::components::BandId,
        Option<&mut BandLeadership>,
    )>,
    leadership_handle: Option<Res<LeadershipConfigHandle>>,
    materials_handle: Res<MaterialsConfigHandle>,
    recipes_handle: Res<RecipesConfigHandle>,
    equipment_handle: Res<EquipmentConfigHandle>,
    ladder_handle: Res<LadderConfigHandle>,
    mut discovery: ResMut<DiscoveryProgressLedger>,
    mut record: ResMut<crate::knowledge_practice::KnowledgePracticeThisTurn>,
) {
    let materials = materials_handle.get();
    let recipes = recipes_handle.get();
    let equipment = equipment_handle.get();
    let ladder = ladder_handle.get();
    let practice_per_item = ladder.knowledge.craft_lesson_per_item;
    let knowledge_threshold = ladder.knowledge.completion_threshold;

    let leadership_config = leadership_handle.map_or_else(
        crate::leadership_config::LeadershipConfig::builtin,
        |handle| handle.get(),
    );

    for (mut cohort, mut bench, mut wear, band_id, mut leadership) in bands.iter_mut() {
        // Read-only probe first, so an idle bench does not trip change detection every turn.
        if bench.orders.is_empty() {
            continue;
        }
        // **THE HANDS THE BENCH LENT TO THIS TURN'S HUNT ARE NOT AT THE BENCH.** Read and cleared
        // before any early exit, so a loan never outlives the turn it was made in.
        let lent: Vec<u32> = bench
            .orders
            .iter_mut()
            .map(|order| std::mem::take(&mut order.lent_to_hunt))
            .collect();
        let faction = cohort.faction;
        let work_rate = bench.work_rate();
        for index in bench.ranked() {
            let recipe_id = bench.orders[index].recipe_id.clone();
            let Some(recipe) = recipes.recipe(&recipe_id) else {
                continue;
            };
            let Some(material) = recipe.bench_material() else {
                continue;
            };
            let tool_tiers = bench_tiers(material, &materials, &equipment, &wear);
            let hand_tiers = bench_tiers_with(material, &materials, &equipment, &wear, false);
            let hands = hands_after_loan(bench.orders[index].crew, lent[index]);
            // **AN UNSTAFFED ORDER DRAWS NOTHING**: its in-flight items keep their pile and their
            // progress and resume when it is staffed again.
            if hands.total() == 0 {
                continue;
            }
            let per_item = recipe.crafters_per_item.max(1);
            let order = &mut bench.orders[index];
            // ## Seat the hands: in-flight items first, oldest first, tool-holders first.
            let mut tool_left = hands.at_tool;
            let mut hand_left = hands.by_hand;
            let mut seats: Vec<(u32, u32)> = Vec::new();
            for _ in 0..order.items.len() {
                let at_tool = tool_left.min(per_item);
                tool_left -= at_tool;
                seats.push((at_tool, 0));
            }
            for seat in &mut seats {
                let by_hand = hand_left.min(per_item - seat.0);
                hand_left -= by_hand;
                seat.1 = by_hand;
            }
            // ## Then start more items while hands remain: all-or-nothing set-aside per item.
            while tool_left + hand_left > 0 && order.made + (order.items.len() as u32) < order.count
            {
                let with_tool = tool_left > 0 && tool_tiers.tooled;
                let tiers = if with_tool { &tool_tiers } else { &hand_tiers };
                let Some(drawn) = draw_pass(&mut cohort.stores, recipe, tiers, &materials) else {
                    break;
                };
                order.items.push(ItemInFlight {
                    progress: scalar_zero(),
                    drawn,
                });
                let at_tool = if with_tool {
                    tool_left.min(per_item)
                } else {
                    0
                };
                tool_left -= at_tool;
                let by_hand = hand_left.min(per_item - at_tool);
                hand_left -= by_hand;
                seats.push((at_tool, by_hand));
            }
            // ## Accrue per item, and note which finished.
            let work = scalar_from_f32(recipe.work);
            let mut finished: Vec<usize> = Vec::new();
            for (item_index, (at_tool, by_hand)) in seats.iter().enumerate() {
                let gain = scalar_from_f32(
                    rate_per_turn(
                        *at_tool,
                        *by_hand,
                        &recipes.crafting,
                        tool_tiers.speed,
                        hand_tiers.speed,
                    ) * work_rate,
                );
                let item = &mut order.items[item_index];
                item.progress += gain;
                if item.progress >= work {
                    finished.push(item_index);
                }
            }
            // ## Complete, oldest first for the outputs, removed from the back.
            let done: Vec<(Option<String>, bool, DrawnInputs)> = finished
                .iter()
                .map(|&item_index| {
                    let drawn = &order.items[item_index].drawn;
                    (drawn.grade.clone(), drawn.at_tool, drawn.clone())
                })
                .collect();
            for (grade, at_tool, drawn) in done {
                // **The faction's known crafts, for the single-tier fallback** - resolved off the
                // same ledger and completion threshold `bench_enqueue` gates a recipe on.
                let known = |craft: &str| {
                    craft_discovery_id(craft)
                        .is_some_and(|id| knows(&discovery, faction, id, knowledge_threshold))
                };
                emit_outputs(
                    recipe,
                    &drawn,
                    &mut cohort.stores,
                    &mut bench.finished,
                    &materials,
                    &equipment,
                    &known,
                );
                // **THE SAME QUANTUM, CHARGED ONCE, SIDE BY SIDE** - and only for an item set aside
                // at the tool.
                if at_tool {
                    if let Some((tool_id, _)) = materials
                        .craft_of(material)
                        .and_then(|craft| equipment.bench_tool_for(craft))
                    {
                        let tool_id = tool_id.to_string();
                        wear.wear_item(
                            &equipment,
                            &tool_id,
                            crate::equipment_config::WearQuantum::ItemCrafted,
                            ONE_ITEM,
                        );
                    }
                }
                credit_craft_lesson(
                    &recipe.craft,
                    practice_per_item * ONE_ITEM,
                    &ladder.knowledge,
                    faction,
                    Some(*band_id),
                    &mut discovery,
                    &mut record,
                );
                bench.last_output_grade = grade;
                // **A finished item earns toward an Engineer**, by the work it took.
                if let Some(leadership) = leadership.as_deref_mut() {
                    leadership.bank_points(
                        LeaderSpecialty::Engineer,
                        f64::from(recipe.work) * leadership_config.practice_per_craft_work,
                    );
                }
            }
            for &item_index in finished.iter().rev() {
                bench.finish_item(index, item_index);
            }
        }
        bench.retire_done_orders();
    }
}

/// **WHAT THE BENCHES FINISHED LAST TURN REACHES THE STORE — at the top of this one.**
///
/// Drains each band's [`BandBench::finished`] into its [`BandEquipment`] in completion order. It is
/// scheduled before the turn's first stage, so every system that reads the ledger this turn — the
/// labour pass's tool settlement first among them — sees the finished tools, and the turn that first
/// shows them in the store is the turn that first issues them.
pub fn deliver_bench_output(mut bands: Query<(&mut BandBench, &mut BandEquipment)>) {
    for (mut bench, mut wear) in bands.iter_mut() {
        // Read-only probe first, so an idle bench does not trip change detection every turn.
        if bench.finished.is_empty() {
            continue;
        }
        bench.deliver_finished(&mut wear);
    }
}

/// **OPEN EVERY LEDGER'S WEAR SLOT FOR THE TURN** (#778) - the rolling window the "coming up" craft
/// suggestions average their wear rate over. Scheduled beside [`deliver_bench_output`], before the
/// first stage, so every wear charge of the turn lands in this turn's slot.
pub fn open_wear_slots(
    mut ledgers: Query<&mut BandEquipment>,
    equipment: Res<crate::equipment_config::EquipmentConfigHandle>,
) {
    let window_turns = equipment.get().wear_forecast.window_turns;
    for mut ledger in ledgers.iter_mut() {
        ledger.open_wear_slot(window_turns);
    }
}

/// **The grade, fixed here and never again.** The `characteristic_bands` rung `min(drawn reading,
/// tool ceiling)` falls in — excellent flax with no loom still makes a `good` basket, because the
/// bare hand's ceiling is what the band is capped at.
fn fix_grade(
    recipe: &RecipeDef,
    reading: Option<f32>,
    withdrawn: Vec<DrawnMaterial>,
    ceiling: f32,
    at_tool: bool,
    materials: &MaterialsConfig,
) -> DrawnInputs {
    let grade = reading
        .map(|reading| reading.min(ceiling))
        .and_then(|capped| recipe.grade_for(capped, materials))
        .map(str::to_string);
    DrawnInputs {
        reading,
        grade,
        withdrawn,
        at_tool,
        quality_ceiling: ceiling,
    }
}

/// Deliver one pass's outputs.
///
/// **Equipment is PARKED, not stocked** — pushed onto [`BandBench::finished`] as a resolved
/// [`FinishedBatch`] carrying `amount` units, the tier the faction can reach, and the grade the draw
/// fixed. [`deliver_bench_output`] stocks it at the top of the next turn as a NEW batch
/// ([`BandEquipment::stock`]), never merged into one already standing: *"the next ten are their own
/// batch"* is what keeps a fresh craft from averaging into a half-spent pile.
///
/// ⛔ **The bench runs after this turn's tool settlement**, so a tool stocked here would sit in the
/// store while every pool card and keeping row read it as missing. Parked, it reaches the store on
/// the same turn the settlement first issues it.
///
/// **Materials are NOT parked** — they go straight into the store, because the next pass's
/// [`draw_pass`] runs right after this and may chain on them.
///
/// **`RecipeOutput::amount` is honoured** — a pass of a recipe that makes three makes three. It used
/// to deliver exactly one pass's worth of *condition* however many the row named, which a
/// count-bearing ledger has no excuse for.
fn emit_outputs(
    recipe: &RecipeDef,
    drawn: &DrawnInputs,
    store: &mut LocalStore,
    finished: &mut Vec<FinishedBatch>,
    materials: &MaterialsConfig,
    equipment: &crate::equipment_config::EquipmentConfig,
    known: &dyn Fn(&str) -> bool,
) {
    for output in &recipe.outputs {
        if let Some(item) = output.equipment_id() {
            let Some(def) = equipment.item(item) else {
                continue;
            };
            // **THE TIER THE RECIPE SAYS IT MAKES**, because the recipe is what names the material
            // and a tier is what the material buys: the bone row makes a `plain` spear and the
            // knapped row a `flint` one out of the same item definition. `validate_against` makes
            // the declaration mandatory on any item with more than one tier, so the fallback below
            // answers only for an item with exactly one — and that one is its ungated default.
            let tier = output
                .tier
                .clone()
                .unwrap_or_else(|| def.craftable_tier(known).id.clone());
            // **The grade's absolutes are copied HERE and carried on the batch**, which is what
            // makes "fixed at craft time and never moves" structural: a recipe retuned under a
            // running world cannot re-grade a sled already in the band's hands.
            //
            // **The batch is stamped with the BAND whether or not the recipe declares it** — the
            // grade is a real property of the object, and a recipe that declares nothing there
            // simply hands it an empty effect list (inherited from the highest rung at or below it).
            let grade = drawn.grade.as_deref().map(|id| BatchGrade {
                id: id.to_string(),
                effects: recipe.grade_effects_for(id, materials).to_vec(),
            });
            finished.push(FinishedBatch {
                item: item.to_string(),
                count: whole_units(output.amount),
                tier,
                grade,
            });
        }
        if let Some(material) = output.material_id() {
            let readings = resolve_output_readings(output, drawn);
            let Some(band) = materials.band_key(material, &readings) else {
                continue;
            };
            store.deposit_material(material, band, scalar_from_f32(output.amount), &readings);
        }
    }
}

/// **THE READINGS A MATERIAL OUTPUT IS DEPOSITED AT** - quality in is quality out. A fixed axis is
/// the number the recipe states. A copied axis is `min(amount-weighted reading of the batches the
/// item drew of the named input, the ceiling the item was worked under)` - the same cap a graded
/// item's reading takes, so a hand-worked leather cannot beat the bare hand's ceiling.
fn resolve_output_readings(
    output: &crate::recipes_config::RecipeOutput,
    drawn: &DrawnInputs,
) -> std::collections::BTreeMap<String, f32> {
    use crate::recipes_config::OutputReading;
    output
        .characteristics
        .iter()
        .map(|(axis, reading)| {
            let value = match reading {
                OutputReading::Fixed(value) => *value,
                OutputReading::Copied {
                    material,
                    axis: from,
                } => drawn
                    .withdrawn
                    .iter()
                    .find(|row| row.material == *material)
                    .and_then(|row| weighted_reading(&row.batches, from))
                    .unwrap_or_default()
                    .min(drawn.quality_ceiling),
            };
            (axis.clone(), value)
        })
        .collect()
}

/// **How many whole units an equipment output row delivers.** `validate` rejects a non-whole
/// `amount` on an equipment row — a ledger that counts things cannot bank half a spear — so this is
/// a cast rather than a rounding policy, and a negative or non-finite amount (also rejected) reads
/// as none rather than wrapping.
fn whole_units(amount: f32) -> u32 {
    if amount.is_finite() && amount > 0.0 {
        amount as u32
    } else {
        0
    }
}

/// **Crafting is the fourth teacher**, and what is being made decides what is learned: the lesson is
/// the *recipe's* craft, never a fixed track.
///
/// `practice` is in **practice units** — the same currency a rung's lesson is paid in, one quantum
/// over (per *item finished* rather than per *turn worked*) — and it becomes ledger progress through
/// the one [`LadderKnowledge::ledger_credit`] divisor, so a bench and a rung cannot come to disagree
/// about what a lesson costs.
///
/// A craft the coded set cannot resolve — or one the ladder does not price — is skipped rather than
/// panicking; the loaders' cross-config checks (`LadderConfig::validate`'s lesson-cost coverage among
/// them) are what make that unreachable.
fn credit_craft_lesson(
    craft: &str,
    practice: f32,
    knowledge: &LadderKnowledge,
    faction: FactionId,
    band: Option<crate::components::BandId>,
    discovery: &mut DiscoveryProgressLedger,
    record: &mut crate::knowledge_practice::KnowledgePracticeThisTurn,
) {
    let Some(id) = craft_discovery_id(craft) else {
        return;
    };
    let Some(amount) = knowledge.ledger_credit(craft, practice) else {
        return;
    };
    discovery.add_progress(faction, id, scalar_from_f32(amount));
    record.record_practice(faction, band, id, amount);
}

/// **RESTAFF A BAND WHOSE HANDS CAME FREE DURING THE TURN** - a build that completed or a bench order
/// retired with its crew (`advance_crafting`) frees hands after the labour pass staffed them, so the
/// frame would publish them idle beside rows with room until the next turn's pass. A band whose
/// published idle ([`crate::components::BandWorkforce::idle`]) is above zero is restaffed through the one staffing the
/// commands use ([`crate::staffing::restaff_band_end_of_turn`]); a band with no idle hand cannot
/// have had one freed and is skipped. Changes next turn's crews and the frame only: the turn's
/// takes, yields and crafting are already settled.
pub fn restaff_freed_hands(world: &mut World) {
    let bands: Vec<Entity> = world
        .query::<(
            Entity,
            &PopulationCohort,
            &crate::components::LaborAllocation,
            Option<&BandBench>,
        )>()
        .iter(world)
        .filter(|(_, cohort, allocation, bench)| {
            // The crew at a spare-only order is free for any other work: it counts as idle here, so
            // hands a finished build freed are not left at a Low neighbour's order.
            crate::components::BandWorkforce::resolve(Some(cohort), Some(allocation), *bench).idle()
                + bench.map_or(0, BandBench::spare_crew_total)
                > 0
        })
        .map(|(entity, ..)| entity)
        .collect();
    for band in bands {
        crate::staffing::restaff_band_end_of_turn(world, band);
    }
}

#[cfg(test)]
mod forecast_tests {
    use super::*;
    use crate::components::{BenchOrder, DrawnInputs};
    use std::collections::BTreeMap;

    /// The shipped sled recipe: 2 hide + 2 fibre a pass, bare-handed.
    const SLED: &str = "sled";
    const HIDE: &str = "hide";
    const FIBRE: &str = "fibre";
    /// One sled pass's fibre, the only fibre the fixture banks.
    const FIBRE_FOR_ONE_PASS: f32 = 2.0;
    const PLENTY_OF_HIDE: f32 = 100.0;
    /// A six-sled order.
    const SIX: u32 = 6;
    /// One pass of the sled's bill, in the units the order draws.
    const FIBRE_PER_PASS: f32 = 2.0;
    const HIDE_PER_PASS: f32 = 2.0;
    /// The reading every fixture axis is banked at.
    const MID_READING: f32 = 0.5;

    struct Fixture {
        recipes: std::sync::Arc<crate::recipes_config::RecipesConfig>,
        materials: std::sync::Arc<MaterialsConfig>,
        equipment: std::sync::Arc<crate::equipment_config::EquipmentConfig>,
        store: LocalStore,
    }

    fn fixture(fibre: f32) -> Fixture {
        let materials = MaterialsConfig::builtin();
        let mut store = LocalStore::default();
        for (material, amount) in [(HIDE, PLENTY_OF_HIDE), (FIBRE, fibre)] {
            let readings: BTreeMap<String, f32> = materials
                .material(material)
                .expect("the shipped table carries the material")
                .characteristics
                .iter()
                .map(|axis| (axis.clone(), MID_READING))
                .collect();
            let key = materials
                .band_key(material, &readings)
                .expect("a reading on every axis keys");
            store.deposit_material(material, key, scalar_from_f32(amount), &readings);
        }
        Fixture {
            recipes: crate::recipes_config::RecipesConfig::builtin(),
            materials,
            equipment: crate::equipment_config::EquipmentConfig::builtin(),
            store,
        }
    }

    fn forecast(fixture: &Fixture, bench: &BandBench) -> QueueForecast {
        queue_material_shortfalls(
            Some(bench),
            &fixture.store,
            &fixture.recipes,
            &fixture.materials,
            &fixture.equipment,
            &BandEquipment::default(),
        )
    }

    fn bench_of(orders: Vec<BenchOrder>) -> BandBench {
        BandBench {
            orders,
            ..BandBench::default()
        }
    }

    /// **A six-sled order that can draw ONE pass reports what the other five lack.**
    #[test]
    fn an_order_that_can_draw_one_pass_reports_the_rest() {
        let fixture = fixture(FIBRE_FOR_ONE_PASS);
        let result = forecast(&fixture, &bench_of(vec![BenchOrder::new(SLED, SIX)]));
        let rows = &result.orders[0];
        assert_eq!(rows.len(), 1, "only fibre is short — the hide covers six");
        assert_eq!(rows[0].material, FIBRE);
        assert_eq!(
            rows[0].required,
            scalar_from_f32(FIBRE_PER_PASS * SIX as f32)
        );
        assert_eq!(rows[0].held, scalar_from_f32(FIBRE_FOR_ONE_PASS));
        assert_eq!(
            rows[0].short,
            scalar_from_f32(FIBRE_PER_PASS * (SIX - 1) as f32),
            "five passes' worth is missing"
        );
    }

    /// **A pass already drawn is in hand, so it is not asked of the store again.**
    #[test]
    fn a_drawn_pass_is_excluded() {
        let fixture = fixture(FIBRE_FOR_ONE_PASS);
        let mut order = BenchOrder::new(SLED, SIX);
        order.items.push(crate::components::ItemInFlight {
            progress: scalar_zero(),
            drawn: DrawnInputs {
                reading: None,
                grade: None,
                withdrawn: Vec::new(),
                at_tool: false,
                quality_ceiling: 0.0,
            },
        });
        let result = forecast(&fixture, &bench_of(vec![order]));
        assert_eq!(
            result.orders[0][0].required,
            scalar_from_f32(FIBRE_PER_PASS * (SIX - 1) as f32),
            "five passes still to draw, not six"
        );
    }

    /// **Two orders on one material: the second sees only what the first left.**
    #[test]
    fn a_later_order_sees_only_what_the_earlier_one_left() {
        let fixture = fixture(FIBRE_FOR_ONE_PASS * 3.0);
        let result = forecast(
            &fixture,
            &bench_of(vec![BenchOrder::new(SLED, 2), BenchOrder::new(SLED, 2)]),
        );
        assert!(result.orders[0].is_empty(), "the head is fully covered");
        let second = &result.orders[1][0];
        assert_eq!(second.held, scalar_from_f32(FIBRE_PER_PASS));
        assert_eq!(second.short, scalar_from_f32(FIBRE_PER_PASS * 1.0));
        assert_eq!(
            result.left_of(&fixture.store, FIBRE),
            scalar_zero(),
            "the queue claimed every unit"
        );
        assert_eq!(
            result.left_of(&fixture.store, HIDE),
            scalar_from_f32(PLENTY_OF_HIDE - HIDE_PER_PASS * 4.0),
            "hide is left net of both orders"
        );
    }

    /// **An unknown recipe claims nothing and has no rows.**
    #[test]
    fn an_unknown_recipe_claims_nothing() {
        let fixture = fixture(FIBRE_FOR_ONE_PASS);
        let result = forecast(
            &fixture,
            &bench_of(vec![BenchOrder::new("no_such_recipe", SIX)]),
        );
        assert_eq!(result.orders, vec![Vec::new()]);
        assert_eq!(
            result.left_of(&fixture.store, FIBRE),
            scalar_from_f32(FIBRE_FOR_ONE_PASS)
        );
    }
}

#[cfg(test)]
mod made_material_tests {
    use super::*;
    use crate::components::MaterialDraw;
    use crate::recipes_config::RecipesConfig;

    fn drawn(ceiling: f32, batches: &[(f32, f32)]) -> DrawnInputs {
        let materials = MaterialsConfig::builtin();
        let rows = batches
            .iter()
            .map(|&(amount, toughness)| {
                let readings = std::collections::BTreeMap::from([
                    ("toughness".to_string(), toughness),
                    ("suppleness".to_string(), 0.3),
                ]);
                MaterialDraw {
                    band: materials.band_key("hide", &readings).expect("band"),
                    amount: scalar_from_f32(amount),
                    characteristics: readings,
                }
            })
            .collect::<Vec<MaterialDraw>>();
        let total = rows.iter().fold(scalar_zero(), |sum, row| sum + row.amount);
        DrawnInputs {
            reading: None,
            grade: None,
            withdrawn: vec![DrawnMaterial {
                material: "hide".to_string(),
                amount: total,
                batches: rows,
            }],
            at_tool: false,
            quality_ceiling: ceiling,
        }
    }

    fn leather_readings(drawn: &DrawnInputs) -> std::collections::BTreeMap<String, f32> {
        let book = RecipesConfig::builtin();
        let output = &book.recipe("leather").expect("leather").outputs[0];
        resolve_output_readings(output, drawn)
    }

    /// Copied reading = min(amount-weighted drawn reading, ceiling): the bare hand caps it, a bench
    /// tool's higher ceiling lets it through, and below either cap it passes unchanged.
    #[test]
    fn a_copied_reading_is_capped_by_the_ceiling_the_item_was_worked_at() {
        let materials = MaterialsConfig::builtin();
        let hand = materials
            .material("hide")
            .and_then(|def| def.hand_working.as_ref())
            .expect("hide is hand-workable")
            .quality_ceiling;
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let (_, frame) = equipment
            .bench_tool_for("tanning")
            .expect("a tanning bench");
        let bench = frame
            .tier_craft_stat(
                frame.default_tier(),
                crate::equipment_config::EquipmentStat::CraftQualityCeiling,
            )
            .expect("the frame declares a ceiling");
        assert!(
            bench > hand,
            "the premise: the bench out-reaches the bare hand"
        );
        let rich = 0.8;
        assert!(rich > hand && rich < bench);

        let by_hand = leather_readings(&drawn(hand, &[(2.0, rich)]));
        assert!((by_hand["toughness"] - hand).abs() < 1e-5, "{by_hand:?}");
        let at_bench = leather_readings(&drawn(bench, &[(2.0, rich)]));
        assert!((at_bench["toughness"] - rich).abs() < 1e-3, "{at_bench:?}");
        let poor = leather_readings(&drawn(hand, &[(2.0, 0.2)]));
        assert!(
            (poor["toughness"] - 0.2).abs() < 1e-3,
            "below the cap it is copied"
        );
        // Amount-weighted over the batches the item drew: 1.0 at 0.8 and 3.0 at 0.4 -> 0.5.
        let blended = leather_readings(&drawn(1.0, &[(1.0, 0.8), (3.0, 0.4)]));
        assert!((blended["toughness"] - 0.5).abs() < 1e-3, "{blended:?}");
        // Every declared axis is published, copied from its own input axis.
        assert!((by_hand["suppleness"] - 0.3).abs() < 1e-3);
    }
}
