//! **THE LOGISTICS PASS** (#1075) — replaces the per-capita pooling in `supply::balance_supply_networks`
//! (which now only forms the links and the books). Goods move here only because someone decided to:
//! the player's queued moves, a chief band's own asks filled by other chief bands in reach, and the
//! chiefs' asks the player answered ("answer for me"). See [`crate::logistics`] for the figures.
//!
//! Runs in `TurnStage::Logistics` after the link pass and before `advance_roads` (which wears the
//! trails the deliveries walked). An exclusive system: the kit **hands** a band needs are struck by
//! the same claim machinery the snapshot and auto-craft use ([`crate::take_claims::with_world_sources`]).

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use crate::{
    carry::{self, CarryConfig, CarryLoad},
    components::{
        BandBench, BandEquipment, BandId, BandWorkforce, LaborAllocation, PopulationCohort,
        ResidentBand, Tile, TransferCause, TransferCounterparty, TransferCrossing,
        TransferDirection, FODDER, FOOD,
    },
    craft_suggestions::{band_tool_shortfall_lines, take_row_gear},
    demographics_config::DemographicsConfig,
    equipment_config::EquipmentConfig,
    grid_utils::hex_distance_wrapped,
    labor_config::LaborConfig,
    logistics::{
        forecast_good, giveable, goal_for, is_turns_kind, priority_order, Ask, GoodFigures,
        GoodGroup, GoodInputs, LogisticsState, OpenAsk, QueuedKind, Urgency,
    },
    logistics_config::{LogisticsConfig, LogisticsConfigHandle},
    orders::{FactionId, FactionRegistry},
    resources::SimulationTick,
    scalar::{scalar_from_f32, scalar_zero},
    supply::SupplyNetworkMembership,
    take_claims::{row_claims_with_idle, with_world_sources},
};

/// **WHAT A BAND'S FIGURES ARE READ FROM** — shared by the pass and the snapshot capture so the
/// stores row a player reads and the ask the pass fills come from one function.
pub struct BandFacts<'a> {
    pub cohort: &'a PopulationCohort,
    pub allocation: Option<&'a LaborAllocation>,
    pub wear: &'a BandEquipment,
    pub has_leader: bool,
    /// Units of each equipment item the band's workers need ([`kit_hands`]).
    pub hands: &'a BTreeMap<String, f32>,
    /// The band's bench, whose crewed orders are the kits' income (`None`: no bench component).
    pub bench: Option<&'a BandBench>,
    /// What the band's declared builds still have to draw, per material, gross of stock
    /// ([`crate::craft_suggestions::declared_build_piles`]).
    pub build_piles: &'a BTreeMap<String, f32>,
}

/// The configs the figures read.
pub struct FigureConfigs<'a> {
    pub logistics: &'a LogisticsConfig,
    pub labor: &'a LaborConfig,
    pub demographics: &'a DemographicsConfig,
    pub equipment: &'a EquipmentConfig,
    pub recipes: &'a crate::recipes_config::RecipesConfig,
    pub materials: &'a crate::materials_config::MaterialsConfig,
}

/// **WHAT THE BENCH MAKES PER TURN, per equipment item** — for each order whose recipe outputs
/// equipment, the share of the order's remaining work its stamped crew banks in a turn (the rates
/// [`crate::systems::bench_plan`] prices a crew at), times the units the order still owes. An order
/// with no crew, or one the bench cannot work, makes nothing; one that finishes inside the turn is
/// capped at its remaining units.
pub fn bench_output_per_turn(
    bench: Option<&BandBench>,
    store: &crate::components::LocalStore,
    wear: &BandEquipment,
    cfgs: &FigureConfigs<'_>,
) -> BTreeMap<String, f32> {
    let mut made: BTreeMap<String, f32> = BTreeMap::new();
    let Some(bench) = bench.filter(|b| !b.orders.is_empty()) else {
        return made;
    };
    let plan = crate::systems::bench_plan(
        bench,
        store,
        cfgs.recipes,
        cfgs.materials,
        cfgs.equipment,
        wear,
    );
    for (order, row) in bench.orders.iter().zip(&plan.orders) {
        let Some(credit) = row.kit.credit.as_ref().filter(|_| row.workable) else {
            continue;
        };
        let banked = order.crew.at_tool as f32 * credit.rate_per_tool_crafter
            + order.crew.by_hand as f32 * credit.rate_per_hand_crafter;
        if banked <= 0.0 || credit.work_remaining <= 0.0 {
            continue;
        }
        let share = (banked / credit.work_remaining).min(1.0);
        *made.entry(credit.item.to_string()).or_default() += credit.units * share;
    }
    made
}

/// **THE UNITS OF EACH ITEM A BAND'S WORKERS NEED** - what its work would use against an unlimited
/// shelf (`plan_units`, [`crate::staffing::WorkKitNeed::item_units`]), not what the crews seated this
/// turn happen to hold. The plan covers the standing rows and the keepers; the settled tool lines
/// ([`band_tool_shortfall_lines`]) stay as a floor for them (a line the plan does not see is still
/// need), and a declared build's line (levied builds included) is added on top, since the plan
/// stages no builders. `take_rows` are the take rows' kit lines `(row, item, required, filled)`.
pub fn kit_hands<'a>(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    take_rows: impl IntoIterator<Item = (usize, &'a str, f32, f32)>,
    equipment: &EquipmentConfig,
    plan_units: &BTreeMap<String, u32>,
) -> BTreeMap<String, f32> {
    let mut hands: BTreeMap<String, f32> = plan_units
        .iter()
        .map(|(item, units)| (item.clone(), *units as f32))
        .collect();
    let mut settled: BTreeMap<String, f32> = BTreeMap::new();
    let mut builds: BTreeMap<String, f32> = BTreeMap::new();
    for line in band_tool_shortfall_lines(allocation, levied, take_rows, equipment) {
        let into = if matches!(
            line.source,
            crate::craft_suggestions::SupplySource::Build { .. }
        ) {
            &mut builds
        } else {
            &mut settled
        };
        *into.entry(line.item).or_default() += line.required;
    }
    for (item, required) in settled {
        let held = hands.entry(item).or_default();
        *held = held.max(required);
    }
    for (item, required) in builds {
        *hands.entry(item).or_default() += required;
    }
    hands
}

/// **A BAND'S HANDS, STRUCK OFF THE WORLD** - the work's plan ([`crate::staffing::band_work_kit_need`])
/// beside the take rows' gear settled on the claims, exactly as auto-craft's suggestions read it.
pub fn world_hands(
    world: &World,
    band: Entity,
    equipment: &EquipmentConfig,
) -> BTreeMap<String, f32> {
    let plan_units = crate::staffing::band_work_kit_need(world, band)
        .map(|need| need.item_units)
        .unwrap_or_default();
    world_hands_over(world, band, equipment, &plan_units)
}

/// [`world_hands`] over a plan the caller already ran.
pub fn world_hands_over(
    world: &World,
    band: Entity,
    equipment: &EquipmentConfig,
    plan_units: &BTreeMap<String, u32>,
) -> BTreeMap<String, f32> {
    let (Some(cohort), Some(allocation)) = (
        world.get::<PopulationCohort>(band),
        world.get::<LaborAllocation>(band),
    ) else {
        return BTreeMap::new();
    };
    let wear = crate::auto_craft::band_wear(world, band, equipment);
    let bench = world.get::<BandBench>(band);
    let idle = BandWorkforce::resolve(Some(cohort), Some(allocation), bench).idle();
    let claims = with_world_sources(world, cohort.faction, |sources| {
        row_claims_with_idle(sources, allocation, &wear, idle)
    });
    let gear = take_row_gear(equipment, allocation, &claims, &wear);
    let take_rows = gear.iter().enumerate().flat_map(|(row, gear)| {
        gear.toe
            .iter()
            .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
    });
    let levied = crate::auto_craft::levied_builds_of(world, band);
    kit_hands(allocation, &levied, take_rows, equipment, plan_units)
}

/// **WHAT A BAND'S DECLARED BUILDS STILL HAVE TO DRAW**, off the world's claim sources: the input
/// [`BandFacts::build_piles`] reads, one function for the pass and the commands.
pub fn world_build_piles(world: &World, band: Entity, faction: FactionId) -> BTreeMap<String, f32> {
    let Some(allocation) = world.get::<LaborAllocation>(band) else {
        return BTreeMap::new();
    };
    let (no_roads, no_improvements) = Default::default();
    let roads = world
        .get_resource::<crate::routes::RoadRegistry>()
        .unwrap_or(&no_roads);
    let improvements = world
        .get_resource::<crate::tile_improvement::TileImprovementRegistry>()
        .unwrap_or(&no_improvements);
    with_world_sources(world, faction, |sources| {
        crate::craft_suggestions::declared_build_piles(
            allocation,
            sources.forage,
            sources.herds,
            roads,
            improvements,
            sources.deposits,
            sources.ladder,
        )
    })
}

/// What a band makes of a material per turn: every row's yield of it.
fn material_income(allocation: &LaborAllocation, material: &str) -> f32 {
    allocation
        .last_yields
        .iter()
        .flat_map(|yields| yields.materials.iter())
        .filter(|payoff| payoff.material == material)
        .map(|payoff| payoff.amount)
        .sum()
}

/// **EVERY GOOD A BAND HOLDS OR WANTS, FORECAST.**
///
/// - use: food — the forward demand ([`crate::snapshot::population::band_food_rates`]), so turn 1
///   (no meal yet) already knows what the people eat; fodder — `max(last_fodder_need,
///   last_fodder_drain)`; a material — [`LaborAllocation::material_draw`]; a kit — the condition
///   charged per turn ([`BandEquipment::wear_rate`]) over the tier's durability.
/// - net: food — steady income less demand; fodder — the grown hay less use; a material — the rows'
///   yield of it less its draw; a kit — less its wear.
pub fn band_goods(facts: &BandFacts<'_>, cfgs: &FigureConfigs<'_>) -> Vec<GoodFigures> {
    let cfg = cfgs.logistics;
    let BandFacts {
        cohort,
        allocation,
        wear,
        has_leader,
        hands,
        bench,
        build_piles,
    } = facts;
    let people = cohort.total().to_f32();
    let orders = &cfgs.labor.band_orders;
    let order_target = |good: &str| -> Option<f32> {
        let allocation = (*allocation)?;
        let kind = order_kind(good);
        let order = allocation.order_for(kind)?;
        Some(crate::food_orders::order_target_turns(
            kind, order, allocation,
        ))
    };
    let goal = |good: &str, group, use_per_turn, hands| -> Option<(f32, bool, u32)> {
        if !has_leader {
            return None;
        }
        let stored = allocation.and_then(|a| a.goals.get(good).copied());
        Some(goal_for(
            good,
            group,
            use_per_turn,
            hands,
            order_target(good),
            stored,
            cfg,
            orders.starting_target_for(order_kind(good)),
        ))
    };
    let mut goods = Vec::new();
    let mut push = |good: &str,
                    group: GoodGroup,
                    is_larder: bool,
                    stock: f32,
                    use_per_turn: f32,
                    net: f32,
                    hands: f32,
                    safety: f32,
                    workers_per_unit: f32,
                    breaking: f32,
                    committed: f32,
                    build_hands: f32,
                    asked: (f32, f32)| {
        let goal = goal(good, group, asked.0, hands);
        goods.push(forecast_good(
            GoodInputs {
                good: good.to_string(),
                group,
                is_larder,
                stock,
                use_per_turn,
                net,
                hands,
                breaking,
                safety_turns: safety,
                has_leader: *has_leader,
                goal_units: goal.map(|g| g.0),
                goal_in_turns: goal.is_some_and(|g| g.1),
                goal_value: goal.map_or(0, |g| g.2),
                workers_per_unit,
                people,
                committed,
                build_hands,
                asked_use: asked.0,
                asked_net: asked.1,
            },
            cfg,
        ));
    };
    // Food.
    let (demand, income) =
        crate::snapshot::population::band_food_rates(cohort, *allocation, cfgs.demographics);
    push(
        FOOD,
        GoodGroup::Food,
        true,
        cohort.stores.get(FOOD).to_f32(),
        demand,
        income - demand,
        0.0,
        cfg.safety_turns.food,
        1.0,
        0.0,
        0.0,
        0.0,
        (demand, income - demand),
    );
    // Fodder.
    let fodder_stock = cohort.stores.get(FODDER).to_f32();
    let (fodder_use, fodder_made) = allocation.map_or((0.0, 0.0), |a| {
        (
            a.last_fodder_need.max(a.last_fodder_drain),
            a.last_fodder_inflow,
        )
    });
    if fodder_stock > 0.0 || fodder_use > 0.0 || order_target(FODDER).is_some() {
        push(
            FODDER,
            GoodGroup::Food,
            false,
            fodder_stock,
            fodder_use,
            fodder_made - fodder_use,
            0.0,
            cfg.safety_turns.fodder,
            1.0,
            0.0,
            0.0,
            0.0,
            (fodder_use, fodder_made - fodder_use),
        );
    }
    // Materials: whatever is held, drawn, ordered or given a goal.
    let mut materials: BTreeSet<String> = cohort
        .stores
        .materials()
        .map(|(id, _)| id.to_string())
        .collect();
    if let Some(allocation) = allocation {
        materials.extend(
            allocation
                .goals
                .keys()
                .filter(|g| !is_item(cfgs, g))
                .cloned(),
        );
        materials.extend(
            allocation
                .orders
                .keys()
                .filter(|kind| !is_turns_kind(kind))
                .cloned(),
        );
        for map in [
            &allocation.last_material_need,
            &allocation.last_road_material_bill,
            &allocation.last_build_material_draw,
        ] {
            materials.extend(map.keys().cloned());
        }
    }
    let bench_need = crate::systems::queue_material_needs(
        *bench,
        cfgs.recipes,
        cfgs.materials,
        cfgs.equipment,
        wear,
        |_| false,
    );
    let committed_of = |material: &str| -> f32 {
        let bench_draw = bench_need.get(material).copied().unwrap_or(0.0);
        let bench_makes =
            crate::craft_suggestions::queued_material_units(*bench, cfgs.recipes, material);
        // The declared builds' whole remaining pile: their last draw is left out of the asked use,
        // so nothing is counted twice.
        let build_draw = build_piles.get(material).copied().unwrap_or(0.0);
        (bench_draw + build_draw - bench_makes).max(0.0)
    };
    materials.extend(
        bench_need
            .keys()
            .chain(build_piles.keys())
            .filter(|material| committed_of(material) > 0.0)
            .cloned(),
    );
    for material in materials {
        let use_per_turn = allocation.map_or(0.0, |a| a.material_draw(&material));
        // The ask is struck without the declared builds' draw: `committed` carries their remaining
        // pile whole (`last_build_material_draw` holds only `allocation.builds` entries' draws, the
        // levied ones included, and `build_piles` covers every one of them).
        let asked_use = use_per_turn
            - allocation
                .and_then(|a| a.last_build_material_draw.get(&material).copied())
                .unwrap_or(0.0);
        let made = allocation.map_or(0.0, |a| material_income(a, &material));
        push(
            &material,
            GoodGroup::Material,
            false,
            cohort.stores.material_total(&material).to_f32(),
            use_per_turn,
            made - use_per_turn,
            0.0,
            cfg.safety_turns.material,
            1.0,
            0.0,
            committed_of(&material),
            0.0,
            (asked_use, made - asked_use),
        );
    }
    // Kit: every item held, wanted, or given a goal.
    let mut items: BTreeSet<String> = wear.batches().map(|(id, _)| id.to_string()).collect();
    items.extend(hands.keys().cloned());
    let made = bench_output_per_turn(*bench, &cohort.stores, wear, cfgs);
    items.extend(made.keys().cloned());
    if let Some(allocation) = allocation {
        items.extend(
            allocation
                .goals
                .keys()
                .filter(|g| is_item(cfgs, g))
                .cloned(),
        );
    }
    for item in items {
        let Some(def) = cfgs.equipment.item(&item) else {
            continue;
        };
        let durability = def.default_tier().starting_durability.max(f32::EPSILON);
        let wear_rate = wear.wear_rate(&item);
        let wear_units = wear_rate / durability;
        let made_units = made.get(&item).copied().unwrap_or(0.0);
        let breaking =
            wear.breaking_within(&item, wear_rate, cfg.look_ahead_turns, cfgs.equipment) as f32;
        push(
            &item,
            GoodGroup::Kit,
            false,
            wear.live_units(&item, cfgs.equipment) as f32,
            wear_units,
            made_units - wear_units,
            hands.get(&item).copied().unwrap_or(0.0),
            0.0,
            def.workers_per_unit as f32,
            breaking,
            0.0,
            allocation.map_or(0.0, |a| {
                a.last_build_toe
                    .iter()
                    .filter(|line| line.item == item)
                    .map(|line| line.required)
                    .sum()
            }),
            (wear_units, made_units - wear_units),
        );
    }
    goods
}

/// The key a good's order is filed under: the larder's good is `provisions`, its order `food`.
pub fn order_kind(good: &str) -> &str {
    if good == FOOD {
        crate::keep_on_hand::FOOD_KIND
    } else {
        good
    }
}

/// **A forecast good as its published stores row.**
pub fn store_row_state(figures: &GoodFigures) -> sim_schema::StoreRowState {
    let inputs = &figures.inputs;
    sim_schema::StoreRowState {
        good: inputs.good.clone(),
        group: inputs.group.wire_word().to_string(),
        stock: inputs.stock,
        use_per_turn: inputs.use_per_turn,
        net: inputs.net,
        forecast: figures.forecast,
        runout: figures.runout.unwrap_or(crate::logistics::NO_RUNOUT),
        goal: inputs.goal_units.unwrap_or(0.0),
        goal_turns: inputs.goal_in_turns,
        goal_value: inputs.goal_value,
        hands: inputs.hands,
        short: figures.short,
        status: figures.status.wire_code(),
        urgency: figures.urgency.wire_code(),
        give_hungry: figures.give_hungry,
        give_slipping: figures.give_slipping,
        give_routine: figures.give_routine,
        people_without: figures.people_without,
    }
}

/// **A chief's open ask as published.**
pub fn open_ask_state(ask: &OpenAsk) -> sim_schema::OpenAskState {
    sim_schema::OpenAskState {
        good: ask.good.clone(),
        want: ask.want,
        urgency: ask.urgency.wire_code(),
        runout: ask.runout.unwrap_or(crate::logistics::NO_RUNOUT),
        snoozed_until: ask
            .snoozed_until
            .map_or(crate::logistics::NOT_SNOOZED, |turn| turn as i64),
    }
}

fn is_item(cfgs: &FigureConfigs<'_>, good: &str) -> bool {
    cfgs.equipment.item(good).is_some()
}

/// **What one unit of a good weighs in the pack**, through the one carry formula ([`CarryLoad`]):
/// a material at its own roster weight ([`carry::material_weight`]), a kit item at the carry's item
/// weight, food and fodder at theirs.
pub fn unit_load(
    group: GoodGroup,
    good: &str,
    carry: &CarryConfig,
    materials: &crate::materials_config::MaterialsConfig,
) -> f32 {
    let one = crate::scalar::scalar_one();
    let load = match (group, good) {
        (GoodGroup::Kit, _) => CarryLoad::goods(1, scalar_zero()),
        (GoodGroup::Material, _) => CarryLoad::goods(0, carry::material_weight(materials, good)),
        (GoodGroup::Food, FODDER) => CarryLoad {
            fodder: one,
            ..CarryLoad::default()
        },
        (GoodGroup::Food, _) => CarryLoad {
            food: one,
            ..CarryLoad::default()
        },
    };
    load.load(carry).to_f32()
}

struct Book {
    entity: Entity,
    id: BandId,
    faction: FactionId,
    pos: UVec2,
    has_leader: bool,
    goods: BTreeMap<String, GoodFigures>,
    /// Stock moved in (+) or out (-) this turn, per good.
    moved: BTreeMap<String, f32>,
    carry_left: f32,
    carry: CarryConfig,
}

impl Book {
    fn stock(&self, good: &str) -> f32 {
        self.goods.get(good).map_or(0.0, |f| f.inputs.stock)
            + self.moved.get(good).copied().unwrap_or(0.0)
    }
}

#[derive(Debug, Clone)]
struct PlannedMove {
    from: usize,
    to: usize,
    good: String,
    group: GoodGroup,
    units: u32,
}

/// **The whole pass's working set**: the books, the links by distance, and the moves planned.
struct Plan {
    books: Vec<Book>,
    index: BTreeMap<BandId, usize>,
    /// Hex distance of each linked pair, both orders.
    links: BTreeMap<(BandId, BandId), u32>,
    moves: Vec<PlannedMove>,
    delivered: BTreeMap<(BandId, String), u32>,
    /// The materials roster, for each material's carry weight.
    materials: std::sync::Arc<crate::materials_config::MaterialsConfig>,
}

impl Plan {
    fn linked(&self, a: BandId, b: BandId) -> Option<u32> {
        self.links.get(&(a, b)).copied()
    }

    /// Move up to `want` units of `good` from `from` to `to`, capped by the sender's stock and what
    /// its porters can carry this turn. Returns what was planned.
    fn plan(&mut self, from: usize, to: usize, good: &str, want: u32) -> u32 {
        let Some(group) = self.books[from].goods.get(good).map(|f| f.inputs.group) else {
            return 0;
        };
        let weight = unit_load(group, good, &self.books[from].carry, &self.materials);
        let by_stock = self.books[from].stock(good).max(0.0).floor() as u32;
        let by_carry = if weight > 0.0 {
            (self.books[from].carry_left / weight).floor().max(0.0) as u32
        } else {
            u32::MAX
        };
        let units = want.min(by_stock).min(by_carry);
        if units == 0 {
            return 0;
        }
        self.books[from].carry_left -= units as f32 * weight;
        *self.books[from].moved.entry(good.to_string()).or_default() -= units as f32;
        *self.books[to].moved.entry(good.to_string()).or_default() += units as f32;
        *self
            .delivered
            .entry((self.books[to].id, good.to_string()))
            .or_default() += units;
        self.moves.push(PlannedMove {
            from,
            to,
            good: good.to_string(),
            group,
            units,
        });
        units
    }

    /// A queued move held to what the giver can spare *now*: a fill from any giver, and a move from
    /// a giver with a leader, gives no more than [`giveable`] (at the urgency of the receiver's
    /// need) of the stock its book holds after the moves already carried; a move from a leaderless
    /// giver is capped by stock alone (in `plan`).
    fn queued_cap(
        &self,
        from: usize,
        to: usize,
        kind: QueuedKind,
        good: &str,
        want: u32,
        cfg: &LogisticsConfig,
    ) -> u32 {
        let giver = &self.books[from];
        let Some(held) = giver.goods.get(good) else {
            return want;
        };
        if !giver.has_leader && kind == QueuedKind::Move {
            return want;
        }
        let urgency = self.books[to]
            .goods
            .get(good)
            .map_or(Urgency::Routine, |f| f.urgency);
        want.min(giveable(&held.inputs, giver.stock(good), urgency, cfg))
    }

    /// The givers in reach of `to`, closest first. `leaders` picks chief bands or leaderless ones.
    fn givers(&self, to: usize, leaders: bool) -> Vec<usize> {
        let me = &self.books[to];
        let mut found: Vec<(u32, (u32, u32), BandId, usize)> = self
            .books
            .iter()
            .enumerate()
            .filter(|(i, b)| *i != to && b.faction == me.faction && b.has_leader == leaders)
            .filter_map(|(i, b)| {
                self.linked(me.id, b.id)
                    .map(|d| (d, (b.pos.x, b.pos.y), b.id, i))
            })
            .collect();
        found.sort();
        found.into_iter().map(|(_, _, _, i)| i).collect()
    }
}

/// The needs of a leader band as asks.
fn asks_of(books: &[Book], tiers: &crate::logistics::PurposeTiers) -> Vec<Ask> {
    let mut asks = Vec::new();
    for book in books.iter().filter(|b| b.has_leader) {
        for figures in book.goods.values().filter(|f| f.short > 0) {
            asks.push(Ask {
                band: book.id,
                good: figures.inputs.good.clone(),
                want: figures.short,
                urgency: figures.urgency,
                runout: figures.runout,
                people_without: figures.people_without,
                purpose: figures.purpose,
                at: (book.pos.x, book.pos.y),
            });
        }
    }
    asks.sort_by(|a, b| priority_order(a, b, tiers));
    asks
}

/// Whether `faction`'s "answer for me" is on: the explicit setting, else on for an AI faction.
pub fn answer_for_me_on(world: &World, faction: FactionId) -> bool {
    world
        .resource::<LogisticsState>()
        .answer_for_me
        .get(&faction)
        .copied()
        .unwrap_or_else(|| {
            world
                .get_resource::<FactionRegistry>()
                .is_some_and(|registry| registry.is_ai(faction))
        })
}

/// **THE PASS.**
pub fn advance_logistics(world: &mut World) {
    let Some(handle) = world.get_resource::<LogisticsConfigHandle>() else {
        return;
    };
    let cfg = handle.get();
    let Some(equipment) = world
        .get_resource::<crate::equipment_config::EquipmentConfigHandle>()
        .map(|h| h.get())
    else {
        return;
    };
    let labor = world.resource::<crate::LaborConfigHandle>().get();
    let demographics = world.resource::<crate::DemographicsConfigHandle>().get();
    let supply_cfg = world.resource::<crate::SupplyNetworkConfigHandle>().get();
    let tick = world.resource::<SimulationTick>().0;
    let recipes = world
        .get_resource::<crate::recipes_config::RecipesConfigHandle>()
        .map_or_else(crate::recipes_config::RecipesConfig::builtin, |h| h.get());
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
            h.get()
        });
    let cfgs = FigureConfigs {
        logistics: &cfg,
        labor: &labor,
        demographics: &demographics,
        equipment: &equipment,
        recipes: &recipes,
        materials: &materials,
    };
    // 1. The books.
    let bands: Vec<Entity> = world
        .query_filtered::<Entity, (With<ResidentBand>, With<BandId>)>()
        .iter(world)
        .collect();
    let mut books: Vec<Book> = Vec::new();
    let mut planned: Vec<(BandId, BTreeMap<String, u32>)> = Vec::new();
    for entity in bands {
        let Some(cohort) = world.get::<PopulationCohort>(entity) else {
            continue;
        };
        let Some(pos) = world.get::<Tile>(cohort.current_tile).map(|t| t.position) else {
            continue;
        };
        let id = *world.get::<BandId>(entity).expect("filtered on BandId");
        let has_leader = crate::staffing::band_has_a_leader(world, entity);
        let plan_units = crate::staffing::band_work_kit_need(world, entity)
            .map(|need| need.item_units)
            .unwrap_or_default();
        let hands = world_hands_over(world, entity, &equipment, &plan_units);
        planned.push((id, plan_units));
        let wear = crate::auto_craft::band_wear(world, entity, &equipment);
        let build_piles = world_build_piles(world, entity, cohort.faction);
        let facts = BandFacts {
            cohort,
            allocation: world.get::<LaborAllocation>(entity),
            wear: &wear,
            has_leader,
            hands: &hands,
            bench: world.get::<BandBench>(entity),
            build_piles: &build_piles,
        };
        let goods = band_goods(&facts, &cfgs)
            .into_iter()
            .map(|f| (f.inputs.good.clone(), f))
            .collect();
        let carry = crate::dealings::pack_of(world, cohort.faction);
        books.push(Book {
            entity,
            id,
            faction: cohort.faction,
            pos,
            has_leader,
            goods,
            moved: BTreeMap::new(),
            carry_left: carry::band_carry_capacity(cohort, &carry).to_f32(),
            carry,
        });
    }
    // The figure the snapshot's stores rows read, struck once with the one the asks are filled from.
    if let Some(mut store) = world.get_resource_mut::<crate::staffing::WorkKitHands>() {
        for (id, units) in planned {
            store.set(id, units);
        }
    }
    books.sort_by_key(|b| b.id);
    let index: BTreeMap<BandId, usize> = books.iter().enumerate().map(|(i, b)| (b.id, i)).collect();
    let mut links = BTreeMap::new();
    {
        let membership = world.resource::<SupplyNetworkMembership>();
        for book in &books {
            for link in membership.pooling_links_of(book.entity) {
                links.insert((book.id, link.band), link.distance_tiles);
            }
        }
    }
    let mut plan = Plan {
        books,
        index,
        links,
        moves: Vec::new(),
        delivered: BTreeMap::new(),
        materials: materials.clone(),
    };

    // 2. The player's queued moves, in command order.
    let queued = std::mem::take(&mut world.resource_mut::<LogisticsState>().queued);
    for queued in queued {
        let (Some(&from), Some(&to)) = (plan.index.get(&queued.from), plan.index.get(&queued.to))
        else {
            continue;
        };
        if plan.books[from].faction != queued.faction
            || plan.books[to].faction != queued.faction
            || plan.linked(queued.from, queued.to).is_none()
        {
            continue;
        }
        let amount = plan.queued_cap(from, to, queued.kind, &queued.good, queued.amount, &cfg);
        plan.plan(from, to, &queued.good, amount);
    }

    // 3. Chief asks, filled by chiefs in reach, closest first.
    let asks = asks_of(&plan.books, &cfg.purpose_tiers);
    for ask in &asks {
        let to = plan.index[&ask.band];
        fill_ask(&mut plan, to, ask, true, &cfg);
    }
    // 4. Answer-for-me fills what is left from the leaderless bands.
    let mut answering: BTreeMap<FactionId, bool> = BTreeMap::new();
    for book in &plan.books {
        let faction = book.faction;
        answering
            .entry(faction)
            .or_insert_with(|| answer_for_me_on(world, faction));
    }
    for ask in &asks {
        let to = plan.index[&ask.band];
        if answering[&plan.books[to].faction] {
            fill_ask(&mut plan, to, ask, false, &cfg);
        }
    }
    // 5. What is still unfilled is an open ask to the player.
    let mut open: BTreeMap<FactionId, Vec<OpenAsk>> = BTreeMap::new();
    let mut state = world.resource_mut::<LogisticsState>();
    for ask in &asks {
        let to = plan.index[&ask.band];
        let book = &plan.books[to];
        let got = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let left = ask.want.saturating_sub(got);
        if left == 0 {
            continue;
        }
        let snooze = state
            .snoozes
            .iter()
            .position(|s| s.faction == book.faction && s.band == ask.band && s.good == ask.good);
        let mut snoozed_until = None;
        if let Some(at) = snooze {
            let held = &state.snoozes[at];
            let worse = ask.urgency < held.urgency || left > held.short;
            if worse || held.until_turn <= tick {
                state.snoozes.remove(at);
            } else {
                snoozed_until = Some(held.until_turn);
            }
        }
        open.entry(book.faction).or_default().push(OpenAsk {
            band: ask.band,
            good: ask.good.clone(),
            want: left,
            urgency: ask.urgency,
            runout: ask.runout,
            snoozed_until,
        });
    }
    state.open_asks = open;

    // 6. Books and the trails: every link a delivery crossed is a route that shipped.
    let mut crossed: BTreeSet<(BandId, BandId)> = BTreeSet::new();
    for mv in &plan.moves {
        let (a, b) = (plan.books[mv.from].id, plan.books[mv.to].id);
        crossed.insert((a.min(b), a.max(b)));
    }
    let mut routes: BTreeMap<FactionId, u32> = BTreeMap::new();
    for (a, _) in &crossed {
        *routes.entry(plan.books[plan.index[a]].faction).or_default() += 1;
    }
    let ladder = world
        .resource::<crate::intensification::LadderConfigHandle>()
        .get();
    for (a, b) in &crossed {
        let (pa, pb) = (plan.books[plan.index[a]].pos, plan.books[plan.index[b]].pos);
        world
            .resource_mut::<crate::routes::RouteTrafficLog>()
            .walked(pa, pb, &ladder);
    }
    let knows: BTreeMap<FactionId, bool> = routes
        .keys()
        .map(|faction| {
            let knows = world
                .get_resource::<crate::resources::DiscoveryProgressLedger>()
                .is_some_and(|ledger| {
                    crate::writing::knows_writing(ledger, *faction, &ladder.knowledge)
                });
            (*faction, knows)
        })
        .collect();
    {
        let mut books = world.resource_mut::<crate::writing::FactionBooks>();
        for (faction, count) in &routes {
            books.count_routes(&supply_cfg.management, *faction, *count, knows[faction]);
        }
    }

    // 7. Carry the goods.
    for mv in plan.moves.clone() {
        deliver(world, &plan, &mv);
    }
}

fn fill_ask(plan: &mut Plan, to: usize, ask: &Ask, from_leaders: bool, cfg: &LogisticsConfig) {
    let givers = plan.givers(to, from_leaders);
    for from in givers {
        let got = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let left = ask.want.saturating_sub(got);
        if left == 0 {
            return;
        }
        let Some(figures) = plan.books[from].goods.get(&ask.good) else {
            continue;
        };
        let spare = giveable(
            &figures.inputs,
            plan.books[from].stock(&ask.good),
            ask.urgency,
            cfg,
        );
        plan.plan(from, to, &ask.good, left.min(spare));
    }
}

/// What a sender hands over, taken off its store.
enum Cargo {
    Food(crate::components::FoodMix),
    Fodder(f32),
    Material(Vec<crate::components::MaterialDraw>),
    Kit(Vec<crate::components::EquipmentBatch>),
}

fn counterparty(plan: &Plan, index: usize) -> Option<TransferCounterparty> {
    let book = &plan.books[index];
    Some(TransferCounterparty {
        band: book.id,
        faction: book.faction,
    })
}

fn deliver(world: &mut World, plan: &Plan, mv: &PlannedMove) {
    let from = &plan.books[mv.from];
    let to = &plan.books[mv.to];
    let amount = scalar_from_f32(mv.units as f32);
    let miscount = world
        .resource::<crate::writing::FactionBooks>()
        .miscount_fraction(from.faction);
    let (cargo, moved) = {
        let Some(mut cohort) = world.get_mut::<PopulationCohort>(from.entity) else {
            return;
        };
        match (mv.group, mv.good.as_str()) {
            (GoodGroup::Food, FODDER) => {
                let taken = cohort.stores.take(FODDER, amount).to_f32();
                (Cargo::Fodder(taken), taken)
            }
            (GoodGroup::Food, _) => {
                let mix = cohort.stores.take_food_mix(amount);
                let moved = mix.total().to_f32();
                // **A miscounted send**: the sender loses the extra the books got wrong, charged to
                // the sender; the receiver is paid what was shipped.
                if miscount > 0.0 {
                    let extra = amount * scalar_from_f32(miscount);
                    let lost = cohort.stores.take_food_mix(extra).total();
                    cohort.last_food_miscounted += lost.to_f32();
                }
                (Cargo::Food(mix), moved)
            }
            (GoodGroup::Material, good) => {
                let draws = cohort.stores.take_material_batches(good, amount);
                let moved = draws.iter().map(|d| d.amount.to_f32()).sum();
                (Cargo::Material(draws), moved)
            }
            (GoodGroup::Kit, _) => {
                let Some(mut wear) = world.get_mut::<BandEquipment>(from.entity) else {
                    return;
                };
                let batches = wear.take_units(&mv.good, mv.units);
                let moved = batches.iter().map(|b| b.count as f32).sum();
                (Cargo::Kit(batches), moved)
            }
        }
    };
    if moved <= 0.0 {
        return;
    }
    let (from_party, to_party) = (counterparty(plan, mv.to), counterparty(plan, mv.from));
    let mut crossings_out: Vec<TransferCrossing> = Vec::new();
    let mut crossings_in: Vec<TransferCrossing> = Vec::new();
    {
        let Some(mut cohort) = world.get_mut::<PopulationCohort>(to.entity) else {
            return;
        };
        match cargo {
            Cargo::Food(mix) => {
                cohort.stores.add_food_mix(&mix);
                let goods =
                    |dir| TransferCrossing::goods(FOOD, dir, TransferCause::Delivered, moved);
                crossings_out.push(goods(TransferDirection::Out).with_counterparty(from_party));
                crossings_in.push(goods(TransferDirection::In).with_counterparty(to_party));
            }
            Cargo::Fodder(amount) => {
                cohort.stores.add(FODDER, scalar_from_f32(amount));
                let goods =
                    |dir| TransferCrossing::goods(FODDER, dir, TransferCause::Delivered, amount);
                crossings_out.push(goods(TransferDirection::Out).with_counterparty(from_party));
                crossings_in.push(goods(TransferDirection::In).with_counterparty(to_party));
            }
            Cargo::Material(draws) => {
                for draw in draws {
                    cohort.stores.deposit_material(
                        &mv.good,
                        draw.band.clone(),
                        draw.amount,
                        &draw.characteristics,
                    );
                    let crossing = |dir| {
                        TransferCrossing::material(
                            &mv.good,
                            draw.band.clone(),
                            draw.characteristics.clone(),
                            dir,
                            TransferCause::Delivered,
                            draw.amount.to_f32(),
                        )
                    };
                    crossings_out
                        .push(crossing(TransferDirection::Out).with_counterparty(from_party));
                    crossings_in.push(crossing(TransferDirection::In).with_counterparty(to_party));
                }
            }
            Cargo::Kit(batches) => {
                let equipment = world
                    .resource::<crate::equipment_config::EquipmentConfigHandle>()
                    .get();
                let mut wear = world.get_mut::<BandEquipment>(to.entity);
                match wear.as_deref_mut() {
                    Some(wear) => wear.place_batches(&mv.good, batches),
                    None => {
                        let mut fresh = BandEquipment::start_stocked(&equipment);
                        fresh.place_batches(&mv.good, batches);
                        world.entity_mut(to.entity).insert(fresh);
                    }
                }
                // Kit books like any other good: one row per item id, its count as the amount,
                // no rating (an item's condition rides its batches, not the crossing).
                let goods =
                    |dir| TransferCrossing::goods(&mv.good, dir, TransferCause::Delivered, moved);
                crossings_out.push(goods(TransferDirection::Out).with_counterparty(from_party));
                crossings_in.push(goods(TransferDirection::In).with_counterparty(to_party));
            }
        }
    }
    for (entity, crossings) in [(from.entity, crossings_out), (to.entity, crossings_in)] {
        if let Some(mut allocation) = world.get_mut::<LaborAllocation>(entity) {
            for crossing in crossings {
                allocation.book_crossing(crossing);
            }
        }
    }
}

/// Hex distance between two bands' camps, for the commands' reach check.
pub fn camp_distance(world: &World, a: Entity, b: Entity) -> Option<u32> {
    let pos = |e: Entity| {
        let cohort = world.get::<PopulationCohort>(e)?;
        world.get::<Tile>(cohort.current_tile).map(|t| t.position)
    };
    let (pa, pb) = (pos(a)?, pos(b)?);
    let reg = world.get_resource::<crate::resources::TileRegistry>()?;
    let wrap = world
        .get_resource::<crate::resources::SimulationConfig>()?
        .map_topology
        .wrap_horizontal;
    Some(hex_distance_wrapped(pa, pb, reg.width, wrap))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::components::FOOD;
    use crate::logistics::forecast_good;

    fn larder(stock: f32, leader: bool) -> GoodInputs {
        GoodInputs {
            good: FOOD.to_string(),
            group: GoodGroup::Food,
            is_larder: true,
            stock,
            use_per_turn: 5.0,
            net: 0.0,
            hands: 0.0,
            breaking: 0.0,
            safety_turns: 2.0,
            has_leader: leader,
            goal_units: leader.then_some(50.0),
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 20.0,
            committed: 0.0,
            build_hands: 0.0,
            asked_use: 5.0,
            asked_net: 0.0,
        }
    }

    fn book(id: u64, stock: f32, leader: bool, cfg: &LogisticsConfig) -> Book {
        let figures = forecast_good(larder(stock, leader), cfg);
        Book {
            entity: Entity::from_raw(id as u32),
            id: BandId(id),
            faction: FactionId(0),
            pos: UVec2::new(id as u32, 0),
            has_leader: leader,
            goods: BTreeMap::from([(FOOD.to_string(), figures)]),
            moved: BTreeMap::new(),
            carry_left: 1000.0,
            carry: crate::expedition_config::ExpeditionConfig::builtin()
                .carry
                .clone(),
        }
    }

    /// Two queued moves from one chief, each inside what it can spare alone, together past it: the
    /// first is carried whole, the second is trimmed to what is still spare, and the chief ends at
    /// or above the goal it keeps.
    #[test]
    fn two_queued_moves_from_one_giver_cannot_drain_it_past_giveable() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let books = vec![
            book(1, 100.0, true, &cfg),
            book(2, 0.0, false, &cfg),
            book(3, 0.0, false, &cfg),
        ];
        let spare = giveable(
            &books[0].goods[FOOD].inputs,
            100.0,
            books[1].goods[FOOD].urgency,
            &cfg,
        );
        assert!(spare > 1, "the fixture's chief has something to spare");
        let first = spare - 1;
        let mut plan = Plan {
            index: books.iter().enumerate().map(|(i, b)| (b.id, i)).collect(),
            books,
            links: BTreeMap::new(),
            moves: Vec::new(),
            delivered: BTreeMap::new(),
            materials: crate::materials_config::MaterialsConfig::builtin(),
        };
        let mut carried = Vec::new();
        for (to, want) in [(1, first), (2, first)] {
            let amount = plan.queued_cap(0, to, QueuedKind::Move, FOOD, want, &cfg);
            carried.push(plan.plan(0, to, FOOD, amount));
        }
        assert_eq!(carried[0], first, "the first move is carried whole");
        assert_eq!(carried[1], 1, "the second gets only what is still spare");
        assert_eq!(plan.books[0].stock(FOOD), 100.0 - spare as f32);
    }

    fn plan_of(books: Vec<Book>) -> Plan {
        Plan {
            index: books.iter().enumerate().map(|(i, b)| (b.id, i)).collect(),
            books,
            links: BTreeMap::new(),
            moves: Vec::new(),
            delivered: BTreeMap::new(),
            materials: crate::materials_config::MaterialsConfig::builtin(),
        }
    }

    /// Two queued fills from one leaderless giver, together past what it can spare: the second is
    /// trimmed. A leaderless MOVE may still send up to its stock.
    #[test]
    fn leaderless_fills_are_capped_by_giveable_but_a_leaderless_move_may_send_its_stock() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let books = vec![
            book(1, 100.0, false, &cfg),
            book(2, 0.0, false, &cfg),
            book(3, 0.0, false, &cfg),
        ];
        let spare = giveable(
            &books[0].goods[FOOD].inputs,
            100.0,
            books[1].goods[FOOD].urgency,
            &cfg,
        );
        assert!(spare > 1 && spare < 100, "the giver keeps a buffer");
        let first = spare - 1;
        let mut plan = plan_of(books);
        let mut carried = Vec::new();
        for to in [1, 2] {
            let amount = plan.queued_cap(0, to, QueuedKind::Fill, FOOD, first, &cfg);
            carried.push(plan.plan(0, to, FOOD, amount));
        }
        assert_eq!(carried, vec![first, 1], "the second fill is trimmed");

        let books = vec![book(1, 100.0, false, &cfg), book(2, 0.0, false, &cfg)];
        let mut plan = plan_of(books);
        let amount = plan.queued_cap(0, 1, QueuedKind::Move, FOOD, 100, &cfg);
        assert_eq!(plan.plan(0, 1, FOOD, amount), 100, "a move sends the stock");
    }
}
