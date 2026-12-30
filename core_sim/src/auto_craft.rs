//! **Auto-craft — the bench keeps its own queue filled from the ranked suggestions** (#779,
//! `.claude/rules/core_sim/crafting.md` → "Auto-craft").
//!
//! An opt-in per-band switch ([`BandBench::auto`]). While it is on and the queue is **empty**, the
//! bench queues the first usable entry of the band's craft-suggestion list at its whole netted
//! count, tagged [`BenchOrder::auto`](crate::components::BenchOrder::auto). Nothing else is ever
//! decided here:
//!
//! - **It adds one order, and only when the bench has room** - every workable order already at its
//!   crew cap (`bench_has_room`); the band is restaffed and the labor passes decide whether the new
//!   order gets a crafter (pass 2 opens with one on every workable order). An auto order that got
//!   none is below its cap, so the bench has no room and nothing more is queued.
//! - **It never walks down the list on its own.** An auto order short of materials simply waits
//!   (the ordinary skip/waiting semantics); only the player's skip ([`auto_craft_skip`]) moves on.
//! - **It never picks a crew.** The sim staffs every order in the labor passes ([`BandBench::crew_total`]).
//! - **A skipped item is passed over until one of it can be drawn from stock**, and returns only
//!   when the queue is next empty — it never preempts a running order.
//!
//! The suggestions are the snapshot's own: [`take_row_gear`] settles the gear and
//! [`band_suggestions`] ranks it, the same two functions `snapshot::population` calls, and the
//! recipe an item is queued with is the offer the crafting ledger marks `suggested` for it — the
//! recipe the panel's Queue button sends.

use std::collections::BTreeMap;

use bevy::prelude::*;

use crate::staffing::Restaff;
use crate::{
    components::{BandBench, BandEquipment, Expedition, LaborAllocation, PopulationCohort},
    craft_suggestions::{
        band_suggestions, band_tool_shortfall_lines, bench_tool_suggestions,
        build_material_suggestions_in_world, merge_build_material_suggestions, take_row_gear,
        BenchToolInputs, CraftSuggestion, ForecastInputs, SuggestionConfigs,
    },
    equipment_config::{EquipmentConfig, EquipmentConfigHandle},
    intensification::LadderConfigHandle,
    materials_config::{MaterialsConfig, MaterialsConfigHandle},
    recipes_config::{RecipesConfig, RecipesConfigHandle},
    resources::DiscoveryProgressLedger,
    snapshot::crafting::{
        band_craft_state, known_crafts, plan_craft_offers, BandCraftInputs, EquippedElsewhere,
    },
    systems::{bench_plan, recipe_is_drawable, BenchPlan},
    take_claims::{row_claims_with_idle, with_world_sources},
};
use sim_schema::CraftOfferState;

/// **WHY A SKIP WAS REFUSED** — the reasons [`auto_craft_skip`] gives, so the command handler can
/// name the cause.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AutoSkipRefusal {
    /// The band has no bench, or the world lacks the configs a skip reads.
    NoBench,
    /// The queue is empty — nothing is being waited on.
    NothingQueued,
    /// The bench has an order it can work, so it is not waiting on anything.
    BenchIsWorking,
    /// The head order is the player's, not auto-craft's.
    HeadNotAuto,
    /// The head order is the chief's: he would queue it again, so it cannot be skipped.
    HeadIsChiefs,
}

/// The configs one band's fill reads, resolved once.
struct FillConfigs {
    recipes: std::sync::Arc<RecipesConfig>,
    materials: std::sync::Arc<MaterialsConfig>,
    equipment: std::sync::Arc<EquipmentConfig>,
}

impl FillConfigs {
    fn resolve(world: &World) -> Option<Self> {
        Some(Self {
            recipes: world.get_resource::<RecipesConfigHandle>()?.get(),
            materials: world.get_resource::<MaterialsConfigHandle>()?.get(),
            equipment: world.get_resource::<EquipmentConfigHandle>()?.get(),
        })
    }
}

/// **THE RECIPE AN ITEM WOULD BE QUEUED WITH** — the offer the crafting ledger marks `suggested` on
/// that item's row. The panel's Queue button queues exactly this one.
fn suggested_offer<'a>(offers: &'a [CraftOfferState], item: &str) -> Option<&'a CraftOfferState> {
    offers.iter().find(|offer| {
        offer.suggested && (offer.output_item_id == item || offer.output_material_id == item)
    })
}

/// **WHAT AUTO-CRAFT WOULD DO WITH THE LIST** - the one pick the fill and the capture's
/// [`auto_wait_reason`] both read, so the reason published is the decision the fill makes.
#[derive(Debug, Clone, PartialEq)]
pub enum AutoPick {
    /// The first usable suggestion: queue `recipe_id` at `count`.
    Queue {
        item: String,
        recipe_id: String,
        count: u32,
    },
    /// The first usable suggestion's row already has an **auto** order on the bench (not a kit part):
    /// raise that order's `count` by the suggestion's netted `count`. The order keeps its own recipe.
    TopUp { order: usize, count: u32 },
    /// Nothing is usable; `item` is the first suggestion passed over for want of something, with its
    /// offer's own `reason` (the CraftOffer vocabulary: `Short 0.4 bone`, `Needs Bone-working`).
    Blocked { item: String, reason: String },
    /// No suggestion to work down (empty list, all skipped or already queued).
    Nothing,
}

/// The separator between a suggestion's name and its offer's reason in a blocked pick.
const BLOCKED_REASON_SEPARATOR: &str = ": ";

/// **CAN THIS ITEM BE DRAWN FROM STOCK?** - one item of the recipe the ledger marks `suggested`.
fn item_is_drawable(
    offers: &[CraftOfferState],
    item: &str,
    store: &crate::components::LocalStore,
    wear: &BandEquipment,
    recipes: &RecipesConfig,
    materials: &MaterialsConfig,
    equipment: &EquipmentConfig,
) -> bool {
    suggested_offer(offers, item).is_some_and(|offer| {
        recipe_is_drawable(&offer.recipe_id, store, recipes, materials, equipment, wear)
    })
}

/// **UN-SKIP**: an item whose recipe can draw ONE item from the stock on hand is eligible again, and
/// an item nobody is going without any more (no longer suggested) is dropped - a stale entry must
/// not survive. An item re-enters at its rank in the list, not at the head of anything.
fn unskip(bench: &mut BandBench, suggestions: &[CraftSuggestion], drawable: impl Fn(&str) -> bool) {
    bench.auto_skipped.retain(|item| {
        suggestions
            .iter()
            .any(|suggestion| &suggestion.item == item)
            && !drawable(item)
    });
}

/// **THE PICK**: walk the suggestions in rank order, passing over a skipped item and one whose row
/// already has a player's or kit-part order on the bench (an auto order on the row is topped up). The first whose suggested offer is `queueable` and drawable
/// for ONE item is queued (never a suggestion itself short of an input - it could not progress
/// either, and the next makeable one is worth more to idle crafters). With none, the first one
/// passed over for want of a craft or a material is reported as `Blocked`.
fn auto_pick(
    bench: &BandBench,
    suggestions: &[CraftSuggestion],
    offers: &[CraftOfferState],
    recipes: &RecipesConfig,
    drawable: impl Fn(&str) -> bool,
) -> AutoPick {
    // The first order on the row, if any: an auto order that is no kit part can be topped up, any
    // other (the player's, a kit part) keeps the row off-limits to auto-craft.
    let order_on_row = |item: &str| {
        bench.orders.iter().position(|order| {
            recipes
                .recipe(&order.recipe_id)
                .and_then(|recipe| recipe.row_key())
                == Some(item)
        })
    };
    let mut blocked: Option<AutoPick> = None;
    for suggestion in suggestions {
        if bench.auto_skipped.contains(&suggestion.item) {
            continue;
        }
        let on_row = order_on_row(&suggestion.item);
        if let Some(index) = on_row {
            let order = &bench.orders[index];
            if !order.auto || order.kit_order != crate::components::NOT_A_KIT_PART {
                continue;
            }
        }
        let Some(offer) = suggested_offer(offers, &suggestion.item) else {
            continue;
        };
        if offer.queueable && drawable(&suggestion.item) {
            if let Some(order) = on_row {
                return AutoPick::TopUp {
                    order,
                    count: suggestion.count,
                };
            }
            return AutoPick::Queue {
                item: suggestion.item.clone(),
                recipe_id: offer.recipe_id.clone(),
                count: suggestion.count,
            };
        }
        blocked.get_or_insert_with(|| AutoPick::Blocked {
            item: suggestion.item.clone(),
            reason: offer.reason.clone(),
        });
    }
    blocked.unwrap_or(AutoPick::Nothing)
}

/// **HOW MANY ORDERS A CRAFTS-FOCUS WARD KEEPS QUEUED**: its spare hands (`BandWorkforce::idle`),
/// `0` for a band that is no ward or whose focus is not crafts, so the shipped one-order-at-a-time
/// fill is unchanged for them.
fn crafts_focus_depth(world: &World, band: Entity) -> u32 {
    let (Some(id), Some(cities)) = (
        world.get::<crate::components::BandId>(band),
        world.get_resource::<crate::city::CityRegistry>(),
    ) else {
        return 0;
    };
    let focused = cities
        .city_of(*id)
        .is_some_and(|city| city.focus_of(*id) == crate::city::WardFocus::Crafts);
    if !focused {
        return 0;
    }
    crate::components::BandWorkforce::resolve(
        world.get::<PopulationCohort>(band),
        world.get::<LaborAllocation>(band),
        world.get::<BandBench>(band),
    )
    .idle()
}

/// **THE PURE FILL** - un-skip, pick, and queue the pick at its whole netted count. Returns whether
/// an order was queued.
///
/// An auto bench is filled **only when crafters are free** (see [`bench_has_room`]): a blocked
/// order keeps its place and resumes by itself, and one order is added per call. Never touches the
/// crew (the caller restaffs).
fn fill_idle_bench(
    bench: &mut BandBench,
    suggestions: &[CraftSuggestion],
    room: BenchRoom,
    offers: &[CraftOfferState],
    store: &crate::components::LocalStore,
    wear: &BandEquipment,
    configs: &FillConfigs,
) -> bool {
    if !bench.auto {
        return false;
    }
    let drawable = |item: &str| {
        item_is_drawable(
            offers,
            item,
            store,
            wear,
            &configs.recipes,
            &configs.materials,
            &configs.equipment,
        )
    };
    unskip(bench, suggestions, drawable);
    let build_gear: Vec<CraftSuggestion>;
    let suggestions = match room {
        BenchRoom::Free => suggestions,
        BenchRoom::BuildGearOnly => {
            build_gear = suggestions
                .iter()
                .filter(|suggestion| suggestion.sources.iter().any(|line| line.source.is_build()))
                .cloned()
                .collect();
            &build_gear
        }
    };
    match auto_pick(bench, suggestions, offers, &configs.recipes, drawable) {
        AutoPick::Queue {
            item,
            recipe_id,
            count,
        } => {
            bench.enqueue_auto(&recipe_id, count);
            // **A line only a neighbour asked for opens at Low** and is worked by spare hands only (E's rule).
            let only_asked = suggestions.iter().any(|suggestion| {
                suggestion.item == item
                    && suggestion.sources.iter().all(|line| line.source.is_asked())
            });
            if only_asked {
                if let Some(order) = bench.orders.last_mut() {
                    order.purpose = crate::components::ChiefOrderPurpose::Neighbour;
                    order.priority = crate::staffing::opening_priority(
                        crate::components::ChiefOrderPurpose::Neighbour,
                    );
                }
            }
            // **A line only the militia's opens at Low too, by spare hands only** (#1077): the weapons
            // their draw leaves short wait behind every Normal order, and a raised priority crews it.
            let only_militia = suggestions.iter().any(|suggestion| {
                suggestion.item == item
                    && suggestion
                        .sources
                        .iter()
                        .all(|line| line.source.is_militia())
            });
            if only_militia {
                if let Some(order) = bench.orders.last_mut() {
                    order.purpose = crate::components::ChiefOrderPurpose::Militia;
                    order.priority = crate::staffing::opening_priority(
                        crate::components::ChiefOrderPurpose::Militia,
                    );
                }
            }
            true
        }
        AutoPick::TopUp { order, count } => {
            bench.orders[order].count += count;
            true
        }
        AutoPick::Blocked { .. } | AutoPick::Nothing => false,
    }
}

/// **THE CHIEF'S GEAR ORDER FOR ONE ITEM** - the bench order for `item` (made by `recipe_id`) sized by the chief's
/// [`GearSizing`](crate::staffing::GearSizing) (his people's need, a neighbour's request, or spare kit to his goal), queued as an auto order tagged
/// `by_chief` (the only caller is the chief): no order on the item's row queues one for the sized units; an
/// auto order that is no kit part is sized to owe exactly them (grown or cut, never under its items in flight); a player's
/// order or a kit part is left alone (the row is theirs, as in [`auto_pick`]). A row holding both a player's order and an
/// auto one is sized by the auto one, wherever each stands in the queue.
///
/// **The purpose follows the sizing**: a Need order opens at Normal, a Neighbour or Spare one at Low (worked by spare hands
/// only); when it flips the priority flips with it, but only if it still equals the one the old purpose set (the player may
/// have changed it). **An order the Auto switch queued (not the chief's) is sized by the need alone and never turned into a
/// Low order**: it was queued for a real shortage. Returns whether the bench changed.
pub fn ensure_gear_order(
    bench: &mut BandBench,
    recipes: &RecipesConfig,
    item: &str,
    recipe_id: &str,
    sizing: crate::staffing::GearSizing,
) -> bool {
    let makes_item = |order: &crate::components::BenchOrder| {
        recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| recipe.row_key())
            == Some(item)
    };
    let is_sized_here = |order: &crate::components::BenchOrder| {
        order.auto && order.kit_order == crate::components::NOT_A_KIT_PART
    };
    let on_row = bench
        .orders
        .iter()
        .position(|order| makes_item(order) && is_sized_here(order))
        .or_else(|| bench.orders.iter().position(makes_item));
    match on_row {
        None if sizing.units() == 0 => false,
        None => {
            bench.enqueue_by_chief(recipe_id, sizing.units());
            let order = bench.orders.last_mut().expect("the order was just queued");
            order.purpose = sizing.purpose();
            order.priority = crate::staffing::opening_priority(order.purpose);
            true
        }
        Some(index) => {
            let order = &mut bench.orders[index];
            if !is_sized_here(order) {
                return false;
            }
            // **Sized to the gear wanted NOW, in both directions**: the order owes exactly the sized units more
            // (never fewer than the ones already in flight, whose set-aside pile is spent), so a lack that fell
            // since the order was queued (a row the chief no longer lists, gear that has been made) shrinks the
            // order and its crew cap with it instead of holding crafters for kit nobody lacks.
            let (units, purpose) = if order.by_chief {
                (sizing.units(), sizing.purpose())
            } else {
                (sizing.need, crate::components::ChiefOrderPurpose::Need)
            };
            let owed = units.max(order.items.len() as u32);
            let mut changed = false;
            if order.remaining() != owed {
                order.count = order.made + owed;
                changed = true;
            }
            // An order that owes nothing keeps the purpose it had; one that owes something takes the sized one.
            if units > 0 && order.purpose != purpose {
                let opened_at = crate::staffing::opening_priority(order.purpose);
                if order.priority == opened_at {
                    order.priority = crate::staffing::opening_priority(purpose);
                }
                order.purpose = purpose;
                changed = true;
            }
            changed
        }
    }
}

/// **WHAT THE FILL MAY QUEUE**: any pick when every workable order is at its crew cap, else only the
/// gear a declared build's builders lack - the order the kit step crews ahead of every bare hold head,
/// which an uncrewed order of another item must not keep off the bench.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BenchRoom {
    Free,
    BuildGearOnly,
}

/// **IS EVERY WORKABLE ORDER AT ITS CREW CAP?** (Vacuously true with none workable.) When one is
/// below it the bench has room and any idle hand is idle for want of a seat, not an order.
fn bench_is_at_cap(bench: &BandBench, plan: &BenchPlan) -> bool {
    plan.orders
        .iter()
        .enumerate()
        .filter(|(index, order)| order.workable && !bench.orders[*index].is_spare_hands_only())
        .all(|(index, order)| bench.orders[index].crew.total() >= order.crew_cap)
}

/// **HAS THE BENCH ROOM FOR ANOTHER ORDER?** Every workable order is already at its crew cap (or
/// none is workable). An auto order that got no crafter is workable and below its cap, so the bench
/// has no room until it is crewed or done: that is what stops auto piling orders onto a bench that
/// cannot staff them. Whether the new order gets a crafter is the labor passes' decision.
fn bench_has_room(bench: &BandBench, plan: &BenchPlan) -> bool {
    bench_is_at_cap(bench, plan)
}

/// **WHETHER A BAND'S BENCH HAS ROOM**, off the world (the pass asks it of a candidate maker): a spare-only order
/// - a neighbour's or spare kit - never makes it false.
pub fn band_bench_has_room(world: &World, band: Entity) -> bool {
    let (Some(bench), Some(configs)) = (world.get::<BandBench>(band), FillConfigs::resolve(world))
    else {
        return false;
    };
    bench_has_room_in_world(world, band, bench, &configs)
}

/// The world-reading wrapper of [`bench_has_room`].
fn bench_has_room_in_world(
    world: &World,
    band: Entity,
    bench: &BandBench,
    configs: &FillConfigs,
) -> bool {
    let Some(cohort) = world.get::<PopulationCohort>(band) else {
        return false;
    };
    let wear = band_wear(world, band, &configs.equipment);
    let plan = bench_plan(
        bench,
        &cohort.stores,
        &configs.recipes,
        &configs.materials,
        &configs.equipment,
        &wear,
    );
    bench_has_room(bench, &plan)
}

/// What [`auto_wait_reason`] reads: the capture's own view of one band.
pub struct AutoWaitInputs<'a> {
    pub bench: &'a BandBench,
    pub plan: &'a BenchPlan,
    pub suggestions: &'a [CraftSuggestion],
    pub offers: &'a [CraftOfferState],
    pub store: &'a crate::components::LocalStore,
    pub wear: &'a BandEquipment,
    pub recipes: &'a RecipesConfig,
    pub materials: &'a MaterialsConfig,
    pub equipment: &'a EquipmentConfig,
}

/// **WHY AUTO-CRAFT HAS NOT STARTED THE TOP SUGGESTION** - read by the capture off the same
/// [`auto_pick`] the fill uses, on a clone of the bench (the capture never mutates).
///
/// - `{Name}: {offer reason}` - the bench has room and nothing is usable; the first suggestion passed
///   over, with its own offer's reason.
/// - `""` otherwise: auto off, a workable order below its crew cap (no room; the order rows say why),
///   a usable pick (the next fill queues it) and nothing to make.
pub fn auto_wait_reason(inputs: &AutoWaitInputs) -> String {
    match auto_waiting_on(inputs) {
        Some((item, reason)) => format!("{item}{BLOCKED_REASON_SEPARATOR}{reason}"),
        None => String::new(),
    }
}

/// **THE ONE ITEM AUTO IS WAITING FOR**, `(display name, the offer's reason)`: the decision
/// [`auto_wait_reason`] words and [`auto_wait_need`] reads, so the two cannot disagree. `None` when
/// Auto is off, a workable order is below its crew cap, or a pick is usable or nothing is wanted.
fn auto_waiting_on(inputs: &AutoWaitInputs) -> Option<(String, String)> {
    auto_blocked_on(inputs).map(|(item, reason)| {
        let name = inputs
            .suggestions
            .iter()
            .find(|suggestion| suggestion.item == item)
            .map(|suggestion| suggestion.display_name.clone())
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| crate::crafting::title_from_id(&item));
        (name, reason)
    })
}

/// [`auto_waiting_on`] with the item's id.
fn auto_blocked_on(inputs: &AutoWaitInputs) -> Option<(String, String)> {
    if !inputs.bench.auto || !bench_is_at_cap(inputs.bench, inputs.plan) {
        return None;
    }
    let mut bench = inputs.bench.clone();
    let drawable = |item: &str| {
        item_is_drawable(
            inputs.offers,
            item,
            inputs.store,
            inputs.wear,
            inputs.recipes,
            inputs.materials,
            inputs.equipment,
        )
    };
    unskip(&mut bench, inputs.suggestions, drawable);
    match auto_pick(
        &bench,
        inputs.suggestions,
        inputs.offers,
        inputs.recipes,
        drawable,
    ) {
        AutoPick::Blocked { item, reason } => Some((item, reason)),
        AutoPick::Queue { .. } | AutoPick::TopUp { .. } | AutoPick::Nothing => None,
    }
}

/// **THE MATERIALS ONE ITEM OF WHAT AUTO WAITS FOR WOULD DRAW** (#1077), per material: while the band's
/// Auto is on and it is waiting on materials - the item [`auto_wait_reason`] names, whose craft the
/// band knows and whose inputs for one item the stock cannot pay - one item's inputs. They read as a
/// need (`GoodInputs::committed`), so the band's shortage, its neighbours' `giveable`, the fetch from
/// open stores and a chief's ask all see them. Only that one item, once; nothing when Auto is off, a
/// workable order is below its cap, the craft is not known, or something is already queued for the item
/// (the pick is then no wait). Empty for a band the snapshot publishes no bench for.
pub fn auto_wait_need(world: &World, band: Entity) -> BTreeMap<String, f32> {
    let none = BTreeMap::new();
    let (Some(bench), Some(configs)) = (world.get::<BandBench>(band), FillConfigs::resolve(world))
    else {
        return none;
    };
    if !bench.auto {
        return none;
    }
    let Some(cohort) = world.get::<PopulationCohort>(band) else {
        return none;
    };
    let Some((suggestions, offers)) = band_suggestions_and_offers(world, band, bench, &configs)
    else {
        return none;
    };
    let wear = band_wear(world, band, &configs.equipment);
    let plan = bench_plan(
        bench,
        &cohort.stores,
        &configs.recipes,
        &configs.materials,
        &configs.equipment,
        &wear,
    );
    auto_wait_materials(&AutoWaitInputs {
        bench,
        plan: &plan,
        suggestions: &suggestions,
        offers: &offers,
        store: &cohort.stores,
        wear: &wear,
        recipes: &configs.recipes,
        materials: &configs.materials,
        equipment: &configs.equipment,
    })
}

/// [`auto_wait_need`] off the inputs the capture already holds (the snapshot reads it the same way).
pub fn auto_wait_materials(inputs: &AutoWaitInputs) -> BTreeMap<String, f32> {
    let none = BTreeMap::new();
    let Some((item, _)) = auto_blocked_on(inputs) else {
        return none;
    };
    // Only a wait for MATERIALS: the craft is known (the offer is queueable) and one item is not payable.
    let Some(offer) = suggested_offer(inputs.offers, &item).filter(|offer| offer.queueable) else {
        return none;
    };
    if recipe_is_drawable(
        &offer.recipe_id,
        inputs.store,
        inputs.recipes,
        inputs.materials,
        inputs.equipment,
        inputs.wear,
    ) {
        return none;
    }
    let mut one = BandBench::default();
    one.enqueue_auto(&offer.recipe_id, 1);
    crate::systems::queue_material_needs(
        Some(&one),
        inputs.recipes,
        inputs.materials,
        inputs.equipment,
        inputs.wear,
        |_| false,
    )
}

/// **A BAND'S TAKE ROWS' GEAR, SETTLED**, with the builds its tribe levies it for and the hunt-turn
/// pass: the one reading the suggestions ([`band_suggestions_and_offers`]) and the chief's gear lacks
/// ([`band_gear_lacks`]) are both struck from.
struct TakeGearReading {
    gear: Vec<crate::craft_suggestions::TakeRowGear>,
    levied: crate::tribe_levy::LeviedBuilds,
    hunt_turn: Option<Vec<crate::craft_suggestions::ToolShortfallLine>>,
}

impl TakeGearReading {
    /// The take rows' kit lines `(row, item, required, filled)`.
    fn take_rows(&self) -> impl Iterator<Item = (usize, &str, f32, f32)> {
        self.gear.iter().enumerate().flat_map(|(row, gear)| {
            gear.toe
                .iter()
                .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
        })
    }
}

fn band_take_gear(
    world: &World,
    band: Entity,
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    bench: &BandBench,
    wear: &BandEquipment,
    configs: &FillConfigs,
) -> TakeGearReading {
    // The asks follow the band's idle hands, as the snapshot reads them.
    let idle =
        crate::components::BandWorkforce::resolve(Some(cohort), Some(allocation), Some(bench))
            .idle();
    let claims = with_world_sources(world, cohort.faction, |sources| {
        row_claims_with_idle(sources, allocation, wear, idle)
    });
    let gear = take_row_gear(&configs.equipment, allocation, &claims, wear);
    // **The hunt-turn pass**, so a kit a going-out hunt crew is short of is in the list auto-craft
    // works down exactly as it is in the panel's (`snapshot::population::hunt_turn_lines`).
    let levied = levied_builds_of(world, band);
    let hunt_turn = hunt_turn_pass(world, cohort, allocation, &levied, bench, wear, configs);
    TakeGearReading {
        gear,
        levied,
        hunt_turn,
    }
}

/// **THE UNITS OF EACH KIT ITEM A CHIEF BAND'S JOBS LACK, BEFORE ANY NETTING** (#1079, part D): per
/// item, the larger of the chief's own committed lack ([`crate::staffing::chief_committed_gear_lacks`])
/// and the whole shortfall of the winning suggestion lines ([`TribeDemand::total`](crate::craft_suggestions::TribeDemand::total), struck before the
/// queue or a neighbour's spare nets it), less what his bench already has in flight. By construction
/// this is what the spare-netting of the bench side can withhold, so anything withheld is asked of the
/// neighbours next pass.
pub fn band_gear_lacks(world: &World, band: Entity) -> BTreeMap<String, u32> {
    let mut lacks: BTreeMap<String, f32> = BTreeMap::new();
    for (item, lack) in crate::staffing::chief_committed_gear_lacks(world, band) {
        lacks.insert(item.to_string(), lack as f32);
    }
    let (Some(configs), Some(bench)) = (FillConfigs::resolve(world), world.get::<BandBench>(band))
    else {
        return BTreeMap::new();
    };
    let Some(demands) = band_tribe_demands(world, band) else {
        return BTreeMap::new();
    };
    for (item, demand) in demands {
        let slot = lacks.entry(item).or_default();
        *slot = slot.max(demand.total);
    }
    lacks
        .into_iter()
        .filter_map(|(item, lack)| {
            let in_flight =
                crate::craft_suggestions::units_in_flight(Some(bench), &configs.recipes, &item);
            let left = crate::logistics::lack_units(lack, in_flight);
            (left > 0).then_some((item, left))
        })
        .collect()
}

/// **THE BAND'S OWN AND TRIBE DEMAND PER ITEM**, struck over the same passes and winning pass the snapshot's Make next
/// ranks by (`craft_suggestions::tribe_demands`) - what a bench's orders are split against. `None` for a band with no bench
/// or allocation, or a world missing what the readout needs.
pub fn band_tribe_demands(
    world: &World,
    band: Entity,
) -> Option<BTreeMap<String, crate::craft_suggestions::TribeDemand>> {
    let configs = FillConfigs::resolve(world)?;
    let cohort = world.get::<PopulationCohort>(band)?;
    let allocation = world.get::<LaborAllocation>(band)?;
    let bench = world.get::<BandBench>(band)?;
    let wear = band_wear(world, band, &configs.equipment);
    let reading = band_take_gear(world, band, cohort, allocation, bench, &wear, &configs);
    let militia = crate::logistics_pass::world_militia_need(world, band, &configs.equipment, &wear);
    let lines = band_tool_shortfall_lines(
        allocation,
        &reading.levied,
        reading.take_rows(),
        &configs.equipment,
        &militia,
    );
    let passes: Vec<&[crate::craft_suggestions::ToolShortfallLine]> =
        std::iter::once(lines.as_slice())
            .chain(reading.hunt_turn.as_deref())
            .collect();
    Some(crate::craft_suggestions::tribe_demands(
        &passes,
        &configs.equipment,
    ))
}

/// **A BAND'S SUGGESTIONS AND OFFERS, EXACTLY AS THE SNAPSHOT READS THEM** — `None` for a band the
/// snapshot publishes none for (a detached party), or a world missing what the readout needs.
fn band_suggestions_and_offers(
    world: &World,
    band: Entity,
    bench: &BandBench,
    configs: &FillConfigs,
) -> Option<(Vec<CraftSuggestion>, Vec<CraftOfferState>)> {
    if world.get::<Expedition>(band).is_some() {
        return None;
    }
    let cohort = world.get::<PopulationCohort>(band)?;
    let allocation = world.get::<LaborAllocation>(band)?;
    let wear = band_wear(world, band, &configs.equipment);
    let reading = band_take_gear(world, band, cohort, allocation, bench, &wear, configs);
    let ladder = world.get_resource::<LadderConfigHandle>()?.get();
    let labor = world.get_resource::<crate::LaborConfigHandle>()?.get();
    let expedition = world.get_resource::<crate::ExpeditionConfigHandle>()?.get();
    let plans = plan_craft_offers(&configs.recipes, &configs.equipment, &configs.materials);
    let known = world
        .get_resource::<DiscoveryProgressLedger>()
        .map(|ledger| {
            known_crafts(
                &configs.materials,
                ledger,
                cohort.faction,
                ladder.knowledge.completion_threshold,
            )
        })
        .unwrap_or_default();
    let inputs = BandCraftInputs {
        ladder: &ladder,
        materials: &configs.materials,
        equipment: &configs.equipment,
        plans: &plans,
        known_crafts: &known,
        recipes: &configs.recipes,
        reference_build_cost: ladder.reference_build_cost(),
        equipped_elsewhere: EquippedElsewhere {
            scout_vantage_range: labor.scout.vantage_range as f32,
            expedition_sight_range: expedition.observe_sight_range as f32,
        },
    };
    let offers = band_craft_state(&cohort.stores, Some(bench), &[], &wear, &inputs).craft_offers;
    // The offers come first: the wear forecast reads the recipe each item's row marks `suggested`.
    let logistics = world
        .get_resource::<crate::logistics_config::LogisticsConfigHandle>()?
        .get();
    let tiers = logistics.purpose_tiers;
    // A chief band nets the kit neighbours would give him like queued units; a leaderless band's
    // suggestions read nothing the pass told it.
    let spares = if crate::staffing::band_has_a_leader(world, band) {
        crate::logistics_pass::band_brief(world, band).spares
    } else {
        Default::default()
    };
    // Whoever asked this band's bench to make kit for them: a chief's and an AI people's leaderless band's alike. **A human
    // people's leaderless band never starts a neighbour's kit by itself**: Make next shows the ask (the snapshot reads it
    // whole) and the player orders it, so Auto works down only what the band's own people lack.
    let asked = if crate::staffing::band_has_a_leader(world, band)
        || crate::logistics_pass::leaderless_bands_answer(world, cohort.faction)
    {
        crate::craft_suggestions::asked_lines(
            &crate::logistics_pass::band_brief(world, band),
            |item| wear.live_units(item, &configs.equipment),
        )
    } else {
        Vec::new()
    };
    let militia = crate::logistics_pass::world_militia_need(world, band, &configs.equipment, &wear);
    let mut suggestions = band_suggestions(
        allocation,
        &reading.levied,
        reading.take_rows(),
        reading.hunt_turn.as_deref(),
        Some(bench),
        SuggestionConfigs {
            recipes: &configs.recipes,
            equipment: &configs.equipment,
            tiers: &tiers,
            spares: &spares,
            asked: &asked,
            militia: &militia,
        },
        &wear,
        Some(ForecastInputs {
            offers: &offers,
            materials: &configs.materials,
        }),
    );
    // **A declared build short of the GOODS it draws** (hurdles for a pen) is a suggestion like any
    // other - the same wrapper the snapshot merges - so an empty auto bench works it down.
    let (no_roads, no_improvements) = Default::default();
    let roads = world
        .get_resource::<crate::routes::RoadRegistry>()
        .unwrap_or(&no_roads);
    let improvements = world
        .get_resource::<crate::tile_improvement::TileImprovementRegistry>()
        .unwrap_or(&no_improvements);
    let build_materials = with_world_sources(world, cohort.faction, |sources| {
        build_material_suggestions_in_world(
            allocation,
            &cohort.stores,
            &configs.recipes,
            Some(bench),
            sources,
            roads,
            improvements,
        )
    });
    merge_build_material_suggestions(&mut suggestions, build_materials, &tiers);
    // **A bench tool that pays for itself** is on the list auto-craft works down, ranked where the
    // snapshot ranks it.
    bench_tool_suggestions(
        &mut suggestions,
        &BenchToolInputs {
            bench: Some(bench),
            wear: &wear,
            recipes: &configs.recipes,
            equipment: &configs.equipment,
            materials: &configs.materials,
            offers: Some(&offers),
        },
    );
    Some((suggestions, offers))
}

/// The hunt-turn shortfall lines for a band whose need row is sending a crew, resolved from the world
/// exactly as the capture resolves them: idle hands through [`crate::components::BandWorkforce`], the donor predicate from
/// the band's tile and the work range.
fn hunt_turn_pass(
    world: &World,
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    bench: &BandBench,
    wear: &BandEquipment,
    configs: &FillConfigs,
) -> Option<Vec<crate::craft_suggestions::ToolShortfallLine>> {
    let herds = world.get_resource::<crate::HerdRegistry>()?;
    let labor = world.get_resource::<crate::LaborConfigHandle>()?.get();
    let band_pos = world
        .get::<crate::components::Tile>(cohort.current_tile)
        .map(|tile| tile.position);
    let idle =
        crate::components::BandWorkforce::resolve(Some(cohort), Some(allocation), Some(bench))
            .idle();
    let ground = crate::travel::TravelGrounds::in_world(world)
        .ground(cohort.faction, crate::travel::Traveller::WorkParty.class());
    let is_local = |target: &crate::components::LaborTarget| {
        crate::hunt_by_need::source_is_local(target, herds, band_pos, &labor, &ground)
    };
    with_world_sources(world, cohort.faction, |sources| {
        crate::snapshot::population::hunt_turn_lines(
            allocation,
            levied,
            idle,
            &is_local,
            crate::components::MusterBench::of(bench),
            sources,
            wear,
            &configs.equipment,
            None,
        )
    })
}

/// **The builds this band's tribe levies it for**, the capture's own reading
/// (`tribe_levy::band_levied_builds`); empty for a band in no tribe or a world with none.
pub(crate) fn levied_builds_of(world: &World, band: Entity) -> crate::tribe_levy::LeviedBuilds {
    let (Some(registry), Some(ladder), Some(id)) = (
        world.get_resource::<crate::tribe::TribeRegistry>(),
        world.get_resource::<LadderConfigHandle>(),
        world.get::<crate::components::BandId>(band),
    ) else {
        return crate::tribe_levy::LeviedBuilds::default();
    };
    crate::tribe_levy::band_levied_builds(registry, &ladder.get(), *id)
}

/// The band's kit ledger — a band with none reads as start-stocked, as the snapshot's does.
pub(crate) fn band_wear(world: &World, band: Entity, equipment: &EquipmentConfig) -> BandEquipment {
    world
        .get::<BandEquipment>(band)
        .cloned()
        .unwrap_or_else(|| BandEquipment::start_stocked(equipment))
}

/// **FILL A BAND'S BENCH FROM ITS SUGGESTIONS** when auto-craft is on - whenever the bench has room,
/// meaning every workable order is at its crafter cap (an empty queue is one case), and it tops up
/// its own auto order while that order's row is still suggested. Returns whether an order was
/// queued. A no-op for a bench that is off, a bench with no room, a detached party, or a band with
/// no usable suggestion.
///
/// Called by the turn system ([`advance_auto_craft`]) and at the end of every command that can
/// leave the bench with nothing workable or switch auto on.
pub fn auto_craft_fill(world: &mut World, band: Entity) -> bool {
    auto_craft_fill_in(world, band, Restaff::Command)
}

/// **END (OR RESIZE) A LEADERLESS BENCH'S NEIGHBOUR ORDERS** (#1079, part F): an auto order whose purpose is Neighbour is
/// re-sized to the requests the last pass left on the band's brief (never under the items in flight, and less the finished
/// units parked for delivery), and removed when nothing is asked and nothing is in flight. The band's own people short of the
/// same item turn it into an ordinary Need order at Normal, as on a chief's bench. A player's own order is never touched
/// (it is not an auto order), and a chief's neighbour orders are sized by `staffing::chief_gear_sizings`. Returns whether the
/// bench changed.
fn sync_neighbour_orders(world: &mut World, band: Entity) -> bool {
    use crate::components::{ChiefOrderPurpose, NOT_A_KIT_PART};
    let is_neighbour_auto = |order: &crate::components::BenchOrder| {
        order.auto
            && !order.by_chief
            && order.purpose == ChiefOrderPurpose::Neighbour
            && order.kit_order == NOT_A_KIT_PART
    };
    let Some(original) = world.get::<BandBench>(band) else {
        return false;
    };
    if crate::staffing::band_has_a_leader(world, band)
        || !original.orders.iter().any(is_neighbour_auto)
    {
        return false;
    }
    let Some(configs) = FillConfigs::resolve(world) else {
        return false;
    };
    let brief = crate::logistics_pass::band_brief(world, band);
    let wear = band_wear(world, band, &configs.equipment);
    // The band's own going without, read with the neighbour orders off the queue.
    let mut stripped = original.clone();
    stripped.orders.retain(|order| !is_neighbour_auto(order));
    let own_missing: BTreeMap<String, u32> =
        band_suggestions_and_offers(world, band, &stripped, &configs)
            .map(|(suggestions, _)| {
                suggestions
                    .into_iter()
                    .map(|suggestion| {
                        let missing: f32 = suggestion
                            .sources
                            .iter()
                            .filter(|line| !line.source.is_asked())
                            .map(|line| line.missing_units)
                            .sum();
                        (suggestion.item, crate::logistics::lack_units(missing, 0.0))
                    })
                    .collect()
            })
            .unwrap_or_default();
    let mut bench = original.clone();
    let mut kept = Vec::new();
    for mut order in std::mem::take(&mut bench.orders) {
        if !is_neighbour_auto(&order) {
            kept.push(order);
            continue;
        }
        let Some(item) = configs
            .recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| recipe.row_key())
            .map(str::to_string)
        else {
            kept.push(order);
            continue;
        };
        let asked = brief.made_for_others(&item);
        let parked = crate::craft_suggestions::parked_units(Some(original), &item) as u32;
        // Finished units already on the shelf above what the band keeps for its own people are the asker's already.
        let keep = brief.keep.get(&item).copied().unwrap_or_default();
        let on_shelf = wear
            .live_units(&item, &configs.equipment)
            .saturating_sub(keep);
        let asked = asked.saturating_sub(on_shelf);
        let own = own_missing.get(&item).copied().unwrap_or_default();
        let in_flight = order.items.len() as u32;
        if own > 0 {
            order.purpose = ChiefOrderPurpose::Need;
            if order.priority == crate::staffing::opening_priority(ChiefOrderPurpose::Neighbour) {
                order.priority = crate::staffing::opening_priority(ChiefOrderPurpose::Need);
            }
        }
        let owed = (asked.saturating_sub(parked) + own).max(in_flight);
        if owed == 0 {
            continue;
        }
        order.count = order.made + owed;
        kept.push(order);
    }
    bench.orders = kept;
    if *original == bench {
        return false;
    }
    if let Some(mut live) = world.get_mut::<BandBench>(band) {
        *live = bench;
    }
    true
}

/// [`auto_craft_fill`], restaffing the way `during` says: a turn system restaffs mid-turn, a command as a command.
fn auto_craft_fill_in(world: &mut World, band: Entity, during: Restaff) -> bool {
    if sync_neighbour_orders(world, band) {
        match during {
            Restaff::Command => crate::staffing::restaff_band(world, band),
            Restaff::MidTurn => crate::staffing::restaff_band_mid_turn(world, band),
        }
    }
    let Some(original) = world.get::<BandBench>(band) else {
        return false;
    };
    if !original.auto {
        return false;
    }
    let Some(configs) = FillConfigs::resolve(world) else {
        return false;
    };
    let room = if bench_has_room_in_world(world, band, original, &configs) {
        BenchRoom::Free
    } else {
        BenchRoom::BuildGearOnly
    };
    // A bench with no room and no build's tool claim to meet needs no suggestions computed at all.
    if room == BenchRoom::BuildGearOnly
        && (!crate::staffing::band_has_a_leader(world, band)
            || world
                .get::<LaborAllocation>(band)
                .is_none_or(|allocation| allocation.last_build_toe.is_empty()))
    {
        return false;
    }
    let mut bench = original.clone();
    let crafts_depth = crafts_focus_depth(world, band);
    let queued = {
        let Some((suggestions, offers)) =
            band_suggestions_and_offers(world, band, &bench, &configs)
        else {
            return false;
        };
        let Some(cohort) = world.get::<PopulationCohort>(band) else {
            return false;
        };
        let wear = band_wear(world, band, &configs.equipment);
        let fill = |bench: &mut BandBench, suggestions: &[CraftSuggestion]| {
            fill_idle_bench(
                bench,
                suggestions,
                room,
                &offers,
                &cohort.stores,
                &wear,
                &configs,
            )
        };
        let queued = fill(&mut bench, &suggestions);
        // **A crafts-focus ward keeps its bench queued up to its spare hands**, not one order at a
        // time (#865): it keeps filling from the suggestions whose row has no order yet (a top-up of
        // an order already queued adds no crew) while the bench holds fewer orders than the ward has
        // spare hands.
        if queued {
            while (bench.orders.len() as u32) < crafts_depth {
                let rest: Vec<CraftSuggestion> = suggestions
                    .iter()
                    .filter(|suggestion| {
                        !bench.orders.iter().any(|order| {
                            configs
                                .recipes
                                .recipe(&order.recipe_id)
                                .and_then(|recipe| recipe.row_key())
                                == Some(suggestion.item.as_str())
                        })
                    })
                    .cloned()
                    .collect();
                let before = bench.orders.len();
                if !fill(&mut bench, &rest) || bench.orders.len() == before {
                    break;
                }
            }
        }
        queued
    };
    // The un-skip may have changed the set even when nothing was queued.
    if let Some(mut live) = world.get_mut::<BandBench>(band) {
        if *live != bench {
            *live = bench;
        }
    }
    // **A new order takes the idle hands THIS turn**: the band is restaffed so the snapshot (and the
    // turn's craft pass) show the new crew at once.
    if queued {
        match during {
            Restaff::Command => crate::staffing::restaff_band(world, band),
            Restaff::MidTurn => crate::staffing::restaff_band_mid_turn(world, band),
        }
    }
    queued
}

/// **SWITCH AUTO-CRAFT ON OR OFF.** Off clears [`BandBench::auto_skipped`] and leaves every order
/// alone (an auto order stays the band's to size: its count cannot be edited, only removed); on fills an empty queue at once.
pub fn set_auto_craft(world: &mut World, band: Entity, enabled: bool) {
    let Some(mut bench) = world.get_mut::<BandBench>(band) else {
        return;
    };
    bench.auto = enabled;
    if !enabled {
        bench.auto_skipped.clear();
        return;
    }
    auto_craft_fill(world, band);
}

/// **SKIP THE AUTO ORDER THE BENCH IS WAITING ON.** Valid only when the bench has no order it can
/// work **and** the head order is auto-craft's. The head's item is parked in
/// [`BandBench::auto_skipped`], the head order is removed (an order with items in flight that is not
/// workable — its recipe is missing from the book or its material cannot be worked — can still be
/// skipped, so its set-aside batches go back into the band's store via
/// [`crate::BenchOrder::return_set_aside`]) and the queue is refilled from the next suggestion.
///
/// Returns the skipped item's id.
pub fn auto_craft_skip(world: &mut World, band: Entity) -> Result<String, AutoSkipRefusal> {
    let configs = FillConfigs::resolve(world).ok_or(AutoSkipRefusal::NoBench)?;
    let cohort = world
        .get::<PopulationCohort>(band)
        .ok_or(AutoSkipRefusal::NoBench)?;
    let bench = world
        .get::<BandBench>(band)
        .ok_or(AutoSkipRefusal::NoBench)?;
    let head = bench.orders.first().ok_or(AutoSkipRefusal::NothingQueued)?;
    let wear = band_wear(world, band, &configs.equipment);
    if bench_plan(
        bench,
        &cohort.stores,
        &configs.recipes,
        &configs.materials,
        &configs.equipment,
        &wear,
    )
    .orders
    .iter()
    .any(|order| order.workable)
    {
        return Err(AutoSkipRefusal::BenchIsWorking);
    }
    if !head.auto {
        return Err(AutoSkipRefusal::HeadNotAuto);
    }
    if head.by_chief {
        return Err(AutoSkipRefusal::HeadIsChiefs);
    }
    let item = configs
        .recipes
        .recipe(&head.recipe_id)
        .and_then(|recipe| recipe.row_key())
        .map(str::to_string)
        .unwrap_or_else(|| head.recipe_id.clone());
    let mut bench = world
        .get_mut::<BandBench>(band)
        .ok_or(AutoSkipRefusal::NoBench)?;
    // Remove first: the item is parked only once the order is really gone, so a refused remove
    // cannot leave `auto_skipped` changed.
    let mut removed = bench
        .remove_order(0)
        .map_err(|_| AutoSkipRefusal::NothingQueued)?;
    bench.auto_skipped.insert(item.clone());
    if let Some(mut cohort) = world.get_mut::<PopulationCohort>(band) {
        removed.return_set_aside(&mut cohort.stores);
    }
    auto_craft_fill(world, band);
    Ok(item)
}

/// **THE TURN SYSTEM** — fills every auto bench's empty queue. Scheduled right before
/// `advance_crafting` and again right after it, so an order that completes this turn has its
/// successor in the snapshot.
pub fn advance_auto_craft(world: &mut World) {
    fill_every_empty_auto_bench(world);
}

/// **THE SAME FILL, AFTER THE BENCH HAS WORKED** — a second function so the two schedule slots are
/// two distinct systems, not one system added twice.
pub fn advance_auto_craft_after_bench(world: &mut World) {
    fill_every_empty_auto_bench(world);
}

fn fill_every_empty_auto_bench(world: &mut World) {
    // A neighbour's order on a leaderless bench ends with its request even when the band's Auto switch has gone off.
    let bands: Vec<Entity> = world
        .query::<(Entity, &BandBench)>()
        .iter(world)
        .filter(|(_, bench)| {
            bench.auto
                || bench.orders.iter().any(|order| {
                    order.auto && order.purpose == crate::components::ChiefOrderPurpose::Neighbour
                })
        })
        .map(|(entity, _)| entity)
        .collect();
    for band in bands {
        auto_craft_fill_in(world, band, Restaff::MidTurn);
    }
}
