//! **THE LOGISTICS PASS** (#1075) — replaces the per-capita pooling in `supply::balance_supply_networks`
//! (which now only forms the links and the books). Goods move here only because someone decided to:
//! the player's queued moves, a chief band's own asks filled by other chief bands in reach, and the
//! chiefs' asks an AI people's leaderless bands answer by themselves. See [`crate::logistics`] for the figures.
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
        flows, forecast_good, giveable, goal_for, priority_order, runout_turns, Ask, FlowSource,
        GoodFigures, GoodFlow, GoodGroup, GoodInputs, LogisticsState, OpenAsk, QueuedKind,
        QueuedMove, Urgency,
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
    /// What the weather did to the band's spare goods this turn ([`crate::weathering::GoodsWeather`]).
    pub weather: &'a BTreeMap<String, crate::weathering::WeatherLine>,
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
    /// Units of each item the band's warriors want (the warrior take row's weapon line,
    /// [`army_hands`]): a kit ask only they make is an army-gear ask.
    pub army_hands: &'a BTreeMap<String, f32>,
    /// Units of each item the band's militia want ([`militia_hands`], #1077): the one weapon per
    /// militiaman. Ranks a kit ask by the militia's tier.
    pub militia_hands: &'a BTreeMap<String, f32>,
    /// What a band with no leader is really going without ([`kit_needed_now`]); read only for such a
    /// band, a leader band's shortfall stays on `hands`.
    pub needed: &'a KitNeedNow,
    /// Units per item this band's bench has agreed to make for OTHER bands (the accepted requests on
    /// its brief, [`crate::logistics::BenchBrief::made_for_others_by_item`]): not this band's own
    /// coming stock.
    pub for_others: &'a BTreeMap<String, f32>,
    /// The hands each bench order lends to a hunt this turn, index-aligned with the queue: the shown
    /// bench flows leave them out. Empty where no muster has been planned.
    pub bench_lent: &'a [u32],
    /// **THE MATERIALS ONE ITEM OF WHAT AUTO WAITS FOR WOULD DRAW** ([`crate::auto_craft::auto_wait_need`]):
    /// a need that counts into `committed` before any order is queued for it. Empty with Auto off or
    /// waiting for another reason.
    pub auto_wait: &'a BTreeMap<String, f32>,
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

/// **WHAT THE BENCH MAKES, per equipment item**, from its crewed orders.
#[derive(Debug, Default)]
pub struct BenchOutput {
    /// Per turn, over every order, on the stamped crews (what the asks are struck on).
    pub per_turn: BTreeMap<String, f32>,
    /// `per_turn` less the hands lent to a hunt (the row's shown figure).
    pub shown_per_turn: BTreeMap<String, f32>,
    /// Per turn over the orders that are not a neighbour's.
    pub own_per_turn: BTreeMap<String, f32>,
    /// Units the crewed orders that are not a neighbour's still owe.
    pub own_owed: BTreeMap<String, f32>,
    /// Units the crewed Neighbour orders still owe (all of them are other bands').
    pub neighbour_owed: BTreeMap<String, f32>,
}

/// **WHAT THE BENCH MAKES PER TURN, per equipment item** - for each order whose recipe outputs
/// equipment, the share of the order's remaining work its stamped crew banks in a turn (the rates
/// [`crate::systems::bench_plan`] prices a crew at), times the units the order still owes. An order
/// with no crew, or one the bench cannot work, makes nothing; one that finishes inside the turn is
/// capped at its remaining units. A single turn only: what the order makes over the look-ahead is
/// capped by [`BenchOutput::own_owed`] where the figures are struck. `lent` (index-aligned with the
/// queue) comes off [`BenchOutput::shown_per_turn`] only, at [`crate::systems::order_rate`].
pub fn bench_output_per_turn(
    bench: Option<&BandBench>,
    lent: &[u32],
    store: &crate::components::LocalStore,
    wear: &BandEquipment,
    cfgs: &FigureConfigs<'_>,
) -> BenchOutput {
    let mut made = BenchOutput::default();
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
    for (index, (order, row)) in bench.orders.iter().zip(&plan.orders).enumerate() {
        let Some(credit) = row.kit.credit.as_ref().filter(|_| row.workable) else {
            continue;
        };
        let banked = order.crew.at_tool as f32 * credit.rate_per_tool_crafter
            + order.crew.by_hand as f32 * credit.rate_per_hand_crafter;
        if banked <= 0.0 || credit.work_remaining <= 0.0 {
            continue;
        }
        let share = (banked / credit.work_remaining).min(1.0);
        let item = credit.item.to_string();
        let per_turn = credit.units * share;
        *made.per_turn.entry(item.clone()).or_default() += per_turn;
        let lent = lent.get(index).copied().unwrap_or(0);
        let shown_banked = cfgs
            .recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| recipe.bench_material())
            .map_or(0.0, |material| {
                crate::systems::order_rate(
                    order.crew,
                    lent,
                    material,
                    &cfgs.recipes.crafting,
                    cfgs.materials,
                    cfgs.equipment,
                    wear,
                    bench.work_rate(),
                )
            });
        *made.shown_per_turn.entry(item.clone()).or_default() +=
            credit.units * (shown_banked / credit.work_remaining).min(1.0);
        if order.purpose == crate::components::ChiefOrderPurpose::Neighbour {
            *made.neighbour_owed.entry(item).or_default() += credit.units;
        } else {
            *made.own_per_turn.entry(item.clone()).or_default() += per_turn;
            *made.own_owed.entry(item).or_default() += credit.units;
        }
    }
    made
}

/// **THE UNITS A BAND'S BENCH FINISHES FOR ITS OWN PEOPLE INSIDE THE LOOK-AHEAD** ([`GoodInputs::coming`]):
/// its own orders' per-turn output run over the look-ahead, never above the units those orders still owe
/// (`own_owed`), and never the units another band asked for - `asked_of_it` is every unit an agreed request
/// takes, of which the Neighbour orders (`neighbour_owed`) already stand apart from `own_owed`.
pub fn coming_units(
    own_per_turn: f32,
    look_ahead_turns: u32,
    own_owed: f32,
    neighbour_owed: f32,
    asked_of_it: f32,
) -> f32 {
    let owed_to_self = (own_owed - (asked_of_it - neighbour_owed).max(0.0)).max(0.0);
    (own_per_turn * look_ahead_turns as f32).min(owed_to_self)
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
    militia: &crate::battle::MilitiaNeed,
) -> BTreeMap<String, f32> {
    use crate::craft_suggestions::SupplySource;
    let mut hands: BTreeMap<String, f32> = plan_units
        .iter()
        .map(|(item, units)| (item.clone(), *units as f32))
        .collect();
    let mut settled: BTreeMap<String, f32> = BTreeMap::new();
    let mut builds: BTreeMap<String, f32> = BTreeMap::new();
    for line in band_tool_shortfall_lines(allocation, levied, take_rows, equipment, militia) {
        let into = match line.source {
            SupplySource::Build { .. } => &mut builds,
            // The militia's own part is struck below, a floor and a short, never one more settled line.
            SupplySource::Militia => continue,
            _ => &mut settled,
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
    // **The militia's weapons are the band's need** (#1077): the units away with posted parties, the
    // army's draw and the militia's draw are a floor under the hands (never a sum with the work's),
    // and the militiamen no weapon arms are one more club each.
    for (item, floor) in &militia.floor {
        let held = hands.entry(item.clone()).or_default();
        *held = held.max(*floor as f32);
    }
    if let (Some(item), true) = (equipment.army_weapon.as_deref(), militia.short > 0) {
        *hands.entry(item.to_string()).or_default() += militia.short as f32;
    }
    hands
}

/// **THE UNITS OF EACH ITEM THE BAND'S MILITIA WANT**: the units they draw, and on `army_weapon`
/// the militiamen no weapon arms besides. The part of [`KitHands::hands`] that is the militia's.
pub fn militia_hands(
    equipment: &EquipmentConfig,
    militia: &crate::battle::MilitiaNeed,
) -> BTreeMap<String, f32> {
    let mut wanted: BTreeMap<String, f32> = militia
        .draw
        .iter()
        .map(|(item, units)| (item.clone(), *units as f32))
        .collect();
    if let (Some(item), true) = (equipment.army_weapon.as_deref(), militia.short > 0) {
        *wanted.entry(item.to_string()).or_default() += militia.short as f32;
    }
    wanted
}

/// **THE UNITS OF EACH ITEM THE BAND'S WARRIORS WANT**: the `required` of the take rows' kit lines that
/// stand on the Warrior row (`take_rows` are `(row, item, required, filled)`, row indices into
/// `allocation.assignments`).
pub fn army_hands<'a>(
    allocation: &LaborAllocation,
    take_rows: impl IntoIterator<Item = (usize, &'a str, f32, f32)>,
) -> BTreeMap<String, f32> {
    let mut wanted: BTreeMap<String, f32> = BTreeMap::new();
    for (row, item, required, _) in take_rows {
        let is_warrior = allocation.assignments.get(row).is_some_and(|assignment| {
            matches!(assignment.target, crate::components::LaborTarget::Warrior)
        });
        if is_warrior {
            *wanted.entry(item.to_string()).or_default() += required;
        }
    }
    wanted
}

/// **THE KIT A BAND IS REALLY GOING WITHOUT, per item** ([`kit_needed_now`]): `total` is the units
/// people at work now, and idle people who would work a job if they had it, are short of; `builds`
/// is the part of it that declared builds with a builder seated count.
#[derive(Debug, Clone, Default)]
pub struct KitNeedNow {
    pub total: BTreeMap<String, f32>,
    pub builds: BTreeMap<String, f32>,
}

/// **WHAT A BAND WITH NO LEADER IS REALLY GOING WITHOUT** - the plan ([`kit_hands`]) deals the whole
/// pool to the rows against an unlimited shelf, so it counts people who are building or crafting and
/// people who would have to leave a job they hold. A leaderless band's kit is short only for
///
/// - **people at work now** on a job that uses it: a pool's, a site's (keeper's) and a declared
///   build's line counts its `required` whole (a build with no builder seated counts nothing); a take
///   row's line counts `min(required, units for the hands present on the row)`, since `required` is
///   struck at the crew the row was denied (`wanted_ask_crew`); the warriors' weapon line counts as
///   it stands;
/// - plus **idle people who would work a job if they had it**: the part of the plan still unmet,
///   item by item in the plan's order (the item ids' order), each unit taking `workers_per_unit` of
///   the idle people left, so one idle person is never counted for two rival kits.
///
/// Never above the plan, per item. `take_rows` are `(row, item, required, filled)` as for [`kit_hands`].
pub fn kit_needed_now<'a>(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    take_rows: impl IntoIterator<Item = (usize, &'a str, f32, f32)>,
    equipment: &EquipmentConfig,
    plan: &BTreeMap<String, f32>,
    idle: u32,
    militia: &crate::battle::MilitiaNeed,
) -> KitNeedNow {
    use crate::craft_suggestions::SupplySource;
    let take_rows: Vec<(usize, &str, f32, f32)> = take_rows.into_iter().collect();
    let per_unit = |item: &str| {
        equipment
            .item(item)
            .map_or(1, |def| def.workers_per_unit.max(1))
    };
    let mut working: BTreeMap<String, f32> = BTreeMap::new();
    let mut builds: BTreeMap<String, f32> = BTreeMap::new();
    for line in band_tool_shortfall_lines(
        allocation,
        levied,
        take_rows.iter().copied(),
        equipment,
        militia,
    ) {
        match &line.source {
            SupplySource::Pool(_) | SupplySource::Site(_) => {
                *working.entry(line.item).or_default() += line.required;
            }
            SupplySource::Build { source } => {
                let seated = allocation
                    .build_crews
                    .iter()
                    .any(|(crewed, crew)| crewed == source && crew.total() > NO_HANDS);
                if seated {
                    *builds.entry(line.item.clone()).or_default() += line.required;
                    *working.entry(line.item).or_default() += line.required;
                }
            }
            // The militia's part is struck below, whole: they are always at hand.
            SupplySource::Take { .. }
            | SupplySource::Bench { .. }
            | SupplySource::Asked { .. }
            | SupplySource::Militia => {}
        }
    }
    for (row, item, required, _) in &take_rows {
        let Some(assignment) = allocation.assignments.get(*row) else {
            continue;
        };
        let counted = if matches!(assignment.target, crate::components::LaborTarget::Warrior) {
            *required
        } else {
            let hands = allocation.hands_present_on(assignment);
            required.min(crate::staffing::units_for(hands, per_unit(item)) as f32)
        };
        *working.entry(item.to_string()).or_default() += counted;
    }
    // **The militia's weapons are needed now** whatever the leader does (#1077): the floor, and the
    // militiamen no weapon arms on `army_weapon`. Never above the plan, which the loop below caps.
    for (item, floor) in &militia.floor {
        let held = working.entry(item.clone()).or_default();
        *held = held.max(*floor as f32);
    }
    if let (Some(item), true) = (equipment.army_weapon.as_deref(), militia.short > 0) {
        *working.entry(item.to_string()).or_default() += militia.short as f32;
    }
    let mut idle_left = idle;
    let mut total: BTreeMap<String, f32> = BTreeMap::new();
    for (item, wanted) in plan {
        let at_work = working.get(item).copied().unwrap_or(0.0).min(*wanted);
        let unmet = wanted - at_work;
        let mut counted = at_work;
        if unmet > 0.0 && idle_left > NO_HANDS {
            let people = per_unit(item);
            let units = unmet.min(crate::staffing::units_for(idle_left, people) as f32);
            idle_left = idle_left.saturating_sub((units * people as f32).ceil() as u32);
            counted += units;
        }
        total.insert(item.clone(), counted);
    }
    KitNeedNow { total, builds }
}

/// No hands at all: a build with nobody seated, an idle count that has run out.
const NO_HANDS: u32 = 0;

/// **WHAT A BAND'S WORKERS WANT OF EACH KIT ITEM**: all of it, and the warriors' share.
#[derive(Debug, Clone, Default)]
pub struct KitHands {
    /// [`kit_hands`]: units per item.
    pub hands: BTreeMap<String, f32>,
    /// [`army_hands`]: the part of it that is the warriors'.
    pub army: BTreeMap<String, f32>,
    /// [`militia_hands`]: the part of it that is the militia's (#1077).
    pub militia: BTreeMap<String, f32>,
    /// [`kit_needed_now`]: what a band with no leader is really going without.
    pub needed: KitNeedNow,
    /// **The whole units of each item really ISSUED this turn**: the settled `filled` of every take
    /// row, pool, site keeping and build line ([`band_tool_shortfall_lines`]) - what is in hands,
    /// never what the plan would like. What is not issued lies spare.
    pub issued: BTreeMap<String, u32>,
}

/// **A BAND'S HANDS, STRUCK OFF THE WORLD** - the work's plan ([`crate::staffing::band_work_kit_need`])
/// beside the take rows' gear settled on the claims, exactly as auto-craft's suggestions read it.
pub fn world_hands(world: &World, band: Entity, equipment: &EquipmentConfig) -> KitHands {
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
) -> KitHands {
    let (Some(cohort), Some(allocation)) = (
        world.get::<PopulationCohort>(band),
        world.get::<LaborAllocation>(band),
    ) else {
        return KitHands::default();
    };
    let wear = crate::auto_craft::band_wear(world, band, equipment);
    let bench = world.get::<BandBench>(band);
    let idle = BandWorkforce::resolve(Some(cohort), Some(allocation), bench).idle();
    let claims = with_world_sources(world, cohort.faction, |sources| {
        row_claims_with_idle(sources, allocation, &wear, idle)
    });
    let gear = take_row_gear(equipment, allocation, &claims, &wear);
    let take_rows: Vec<(usize, &str, f32, f32)> = gear
        .iter()
        .enumerate()
        .flat_map(|(row, gear)| {
            gear.toe
                .iter()
                .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
        })
        .collect();
    let levied = crate::auto_craft::levied_builds_of(world, band);
    let militia = world_militia_need(world, band, equipment, &wear);
    let hands = kit_hands(
        allocation,
        &levied,
        take_rows.iter().copied(),
        equipment,
        plan_units,
        &militia,
    );
    // **The Warrior row's line is left out of the issue**: it asks for `army_weapon` and reads all of
    // its live units as filled, which is not what the soldiers hold - they arm from the best
    // weapons on the shelf, whichever they are. The muster's own draw stands in for it below.
    let is_warrior_row = |row: usize| {
        allocation.assignments.get(row).is_some_and(|assignment| {
            matches!(assignment.target, crate::components::LaborTarget::Warrior)
        })
    };
    let mut issued_units: BTreeMap<String, f32> = BTreeMap::new();
    for line in crate::craft_suggestions::band_tool_shortfall_lines(
        allocation,
        &levied,
        take_rows
            .iter()
            .copied()
            .filter(|(row, _, _, _)| !is_warrior_row(*row)),
        equipment,
        // **The militia's weapons are not issued**: they are spare and wear in the open (#1077).
        &Default::default(),
    ) {
        *issued_units.entry(line.item).or_default() += line.filled;
    }
    let mut issued: BTreeMap<String, u32> = issued_units
        .into_iter()
        .map(|(item, units)| (item, crate::craft_suggestions::whole_units(units)))
        .collect();
    // **The soldiers' weapons**, by the muster's draw over the camp's shelf; a unit already issued
    // to a work row is not counted twice (the army draws from what is left).
    if let Some(combat) = world.get_resource::<crate::combat_config::CombatConfigHandle>() {
        let army =
            crate::battle::army_weapons_in_use(equipment, &combat.get().battle, &wear, allocation);
        for (item, drawn) in army {
            let held = issued.entry(item.clone()).or_default();
            let left = wear.live_units(&item, equipment).saturating_sub(*held);
            *held += drawn.min(left);
        }
    }
    KitHands {
        issued,
        army: army_hands(allocation, take_rows.iter().copied()),
        militia: militia_hands(equipment, &militia),
        needed: kit_needed_now(
            allocation,
            &levied,
            take_rows.iter().copied(),
            equipment,
            &hands,
            idle,
            &militia,
        ),
        hands,
    }
}

/// **A BAND'S MILITIA'S WEAPON NEED, STRUCK OFF THE WORLD** (#1077): [`crate::battle::militia_weapon_need`]
/// over the band's own shelf, with the headquarters people its levy row holds. Nothing for a world
/// with no combat config, or a band with no cohort or allocation.
pub fn world_militia_need(
    world: &World,
    band: Entity,
    equipment: &EquipmentConfig,
    wear: &crate::components::BandEquipment,
) -> crate::battle::MilitiaNeed {
    let (Some(cohort), Some(allocation), Some(combat)) = (
        world.get::<PopulationCohort>(band),
        world.get::<LaborAllocation>(band),
        world.get_resource::<crate::combat_config::CombatConfigHandle>(),
    ) else {
        return Default::default();
    };
    let hq = world
        .get::<BandId>(band)
        .map_or_else(Default::default, |id| {
            crate::battle::HqHeads::of(
                world.get_resource::<crate::army::OrderOfBattle>(),
                *id,
                allocation.workers_on(&crate::components::LaborTarget::Warrior),
                world
                    .get::<crate::components::Tile>(cohort.current_tile)
                    .map(|tile| tile.position),
            )
        });
    crate::battle::militia_weapon_need(
        equipment,
        &combat.get().battle,
        cohort,
        allocation,
        wear,
        hq,
    )
}

/// **WHAT A BAND'S MILITIA MAY BE ARMED WITH FROM AN OPEN STORE** (#1077): the militiamen no weapon
/// arms ([`world_militia_need`]'s `short`) and every item a militiaman may hold, best first
/// ([`crate::battle::militia_weapon_order`]). Any such weapon arms one, so a short band fetches them
/// before it asks for clubs. Nothing for a band with no militia short.
pub fn world_militia_fit(
    world: &World,
    band: Entity,
    equipment: &EquipmentConfig,
) -> (u32, Vec<String>) {
    let wear = crate::auto_craft::band_wear(world, band, equipment);
    let short = world_militia_need(world, band, equipment, &wear).short;
    if short == 0 {
        return (0, Vec::new());
    }
    let order = crate::battle::militia_weapon_order(
        equipment,
        equipment.weapons_for(crate::equipment_config::KitJob::Militia),
    );
    (short, order)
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

/// **WHAT THE LAST PASS TOLD A BAND'S BENCH**: its saved [`crate::logistics::BenchBrief`], empty for a
/// band the pass told nothing (and for a world with no logistics state).
pub fn band_brief(world: &World, band: Entity) -> crate::logistics::BenchBrief {
    let (Some(id), Some(state)) = (
        world.get::<BandId>(band),
        world.get_resource::<LogisticsState>(),
    ) else {
        return Default::default();
    };
    state.brief_of(*id)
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
///   charged per turn ([`BandEquipment::wear_rate`]) over the tier's durability. A material's shown
///   use adds what its bench takes in ([`crate::systems::bench_input_rate`]).
/// - net: food — steady income less demand; fodder — the grown hay less use; a material — the rows'
///   yield of it and what the bench makes of it, less its use; a kit — what the bench makes less its
///   wear.
/// - [`GoodInputs::made`] / [`GoodInputs::used`] split the use and the net by source.
pub fn band_goods(facts: &BandFacts<'_>, cfgs: &FigureConfigs<'_>) -> Vec<GoodFigures> {
    let cfg = cfgs.logistics;
    let BandFacts {
        weather: weather_lines,
        cohort,
        allocation,
        wear,
        has_leader,
        hands,
        bench,
        build_piles,
        army_hands,
        militia_hands,
        needed,
        for_others,
        bench_lent,
        auto_wait,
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
    // What the band and the good's own figures settle for every row alike is filled in here.
    let mut push = |row: GoodInputs| {
        let goal = goal(&row.good, row.group, row.asked_use, row.hands);
        goods.push(forecast_good(
            GoodInputs {
                has_leader: *has_leader,
                goal_units: goal.map(|g| g.0),
                goal_in_turns: goal.is_some_and(|g| g.1),
                goal_value: goal.map_or(0, |g| g.2),
                people,
                ..row
            },
            cfg,
        ));
    };
    // Food.
    let (demand, income) =
        crate::snapshot::population::band_food_rates(cohort, *allocation, cfgs.demographics);
    push(GoodInputs {
        good: FOOD.to_string(),
        group: GoodGroup::Food,
        is_larder: true,
        stock: cohort.stores.get(FOOD).to_f32(),
        use_per_turn: demand,
        net: income - demand,
        made: flows(&[(FlowSource::Work, income)]),
        used: flows(&[(FlowSource::People, demand)]),
        safety_turns: cfg.safety_turns.food,
        asked_use: demand,
        asked_net: income - demand,
        ask_runout_net: income - demand,
        ..GoodInputs::default()
    });
    // Fodder.
    let fodder_stock = cohort.stores.get(FODDER).to_f32();
    let (fodder_use, fodder_made) = allocation.map_or((0.0, 0.0), |a| {
        (
            a.last_fodder_need.max(a.last_fodder_drain),
            a.last_fodder_inflow,
        )
    });
    // **HAY ONLY A TAMED HERD DRAWS IS NOT A SHORTAGE.** A tamed herd is never starved by its hay gap,
    // so unless a PEN has a gap the draw is left out of what the ask, the shortfall and `giveable` are
    // struck on. With a pen gapped the whole need counts: pens and tamed herds eat from one store.
    let pens_go_without = allocation.is_some_and(|a| a.last_pen_fodder_need > 0.0);
    let fodder_asked_use = if pens_go_without { fodder_use } else { 0.0 };
    if fodder_stock > 0.0 || fodder_use > 0.0 || order_target(FODDER).is_some() {
        push(GoodInputs {
            good: FODDER.to_string(),
            group: GoodGroup::Food,
            stock: fodder_stock,
            use_per_turn: fodder_use,
            net: fodder_made - fodder_use,
            made: flows(&[(FlowSource::Work, fodder_made)]),
            used: flows(&[(FlowSource::Herds, fodder_use)]),
            safety_turns: cfg.safety_turns.fodder,
            asked_use: fodder_asked_use,
            asked_net: fodder_made - fodder_asked_use,
            ask_runout_net: fodder_made - fodder_use,
            ..GoodInputs::default()
        });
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
                .filter(|kind| !crate::keep_on_hand::is_row_kind(kind))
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
        |order| order.purpose == crate::components::ChiefOrderPurpose::Spare,
    );
    let committed_of = |material: &str| -> f32 {
        let bench_draw = bench_need.get(material).copied().unwrap_or(0.0);
        let bench_makes =
            crate::craft_suggestions::queued_material_units(*bench, cfgs.recipes, material);
        // The declared builds' whole remaining pile: their last draw is left out of the asked use,
        // so nothing is counted twice.
        let build_draw = build_piles.get(material).copied().unwrap_or(0.0);
        // The one item Auto waits for: its inputs are a need before an order is queued for them (the
        // wait ends the turn it queues, so nothing is counted twice).
        let auto_draw = auto_wait.get(material).copied().unwrap_or(0.0);
        (bench_draw + build_draw + auto_draw - bench_makes).max(0.0)
    };
    materials.extend(
        bench_need
            .keys()
            .chain(build_piles.keys())
            .chain(auto_wait.keys())
            .filter(|material| committed_of(material) > 0.0)
            .cloned(),
    );
    // What the bench takes in and makes, per turn: shown figures only (its need is asked for whole
    // through `committed`). A material only a bench touches gets a row for them.
    let bench_takes = crate::systems::bench_input_rate(
        *bench,
        bench_lent,
        &cohort.stores,
        cfgs.recipes,
        cfgs.materials,
        cfgs.equipment,
        wear,
    );
    let bench_adds = crate::systems::bench_made_rate(
        *bench,
        bench_lent,
        &cohort.stores,
        cfgs.recipes,
        cfgs.materials,
        cfgs.equipment,
        wear,
    );
    materials.extend(bench_takes.keys().chain(bench_adds.keys()).cloned());
    for material in materials {
        let draw = allocation.map_or(0.0, |a| a.material_draw(&material));
        // The ask is struck without the declared builds' draw: `committed` carries their remaining
        // pile whole (`last_build_material_draw` holds only `allocation.builds` entries' draws, the
        // levied ones included, and `build_piles` covers every one of them).
        let asked_use = draw
            - allocation
                .and_then(|a| a.last_build_material_draw.get(&material).copied())
                .unwrap_or(0.0);
        let work = allocation.map_or(0.0, |a| material_income(a, &material));
        let bench_in = bench_takes.get(&material).copied().unwrap_or(0.0);
        let bench_out = bench_adds.get(&material).copied().unwrap_or(0.0);
        let line = weather_lines.get(&material).copied().unwrap_or_default();
        let weather = line.lost;
        let use_per_turn = draw + bench_in + weather;
        let seam = |map: fn(&LaborAllocation) -> &BTreeMap<String, f32>| {
            allocation
                .and_then(|a| map(a).get(&material).copied())
                .unwrap_or(0.0)
        };
        push(GoodInputs {
            good: material.clone(),
            group: GoodGroup::Material,
            stock: cohort.stores.material_total(&material).to_f32(),
            use_per_turn,
            weather,
            sheltered: line.sheltered,
            open: line.open,
            net: work + bench_out - use_per_turn,
            made: flows(&[(FlowSource::Work, work), (FlowSource::Bench, bench_out)]),
            used: flows(&[
                (FlowSource::Bench, bench_in),
                (FlowSource::Upkeep, seam(|a| &a.last_material_need)),
                (FlowSource::Roads, seam(|a| &a.last_road_material_bill)),
                (FlowSource::Builds, seam(|a| &a.last_build_material_draw)),
                (FlowSource::Weather, weather),
            ]),
            safety_turns: cfg.safety_turns.material,
            committed: committed_of(&material),
            asked_use,
            asked_net: work - asked_use,
            ask_runout_net: work - draw,
            ..GoodInputs::default()
        });
    }
    // Kit: every item held, wanted, or given a goal.
    let mut items: BTreeSet<String> = wear.batches().map(|(id, _)| id.to_string()).collect();
    items.extend(hands.keys().cloned());
    let output = bench_output_per_turn(*bench, bench_lent, &cohort.stores, wear, cfgs);
    let made = &output.per_turn;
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
        let shown_made = output.shown_per_turn.get(&item).copied().unwrap_or(0.0);
        let breaking =
            wear.breaking_within(&item, wear_rate, cfg.look_ahead_turns, cfgs.equipment) as f32;
        // The units parked on the bench (finished, stocked at the top of next turn) are in neither the
        // stock nor `coming`. The ones agreed for other bands are theirs and come first off the parked
        // units, so the asked units `coming_units` nets are only those the parked ones leave.
        let parked = crate::craft_suggestions::parked_units(*bench, &item);
        let asked_of_it = for_others.get(&item).copied().unwrap_or(0.0);
        let neighbour_owed = output.neighbour_owed.get(&item).copied().unwrap_or(0.0);
        let parked_for_others = parked.min((asked_of_it - neighbour_owed).max(0.0));
        let coming = coming_units(
            output.own_per_turn.get(&item).copied().unwrap_or(0.0),
            cfg.look_ahead_turns,
            output.own_owed.get(&item).copied().unwrap_or(0.0),
            neighbour_owed,
            asked_of_it - parked_for_others,
        );
        let planned = hands.get(&item).copied().unwrap_or(0.0);
        // A leader band's shortfall reads the whole plan; a leaderless band's only what it is really
        // going without now.
        let needed_now = crate::logistics::needed_now_of(
            *has_leader,
            planned,
            needed.total.get(&item).copied().unwrap_or(0.0),
        );
        let build_hands = if *has_leader {
            allocation.map_or(0.0, |a| {
                a.last_build_toe
                    .iter()
                    .filter(|line| line.item == item)
                    .map(|line| line.required)
                    .sum()
            })
        } else {
            needed.builds.get(&item).copied().unwrap_or(0.0)
        };
        let fighting = wear.battle_wear_rate(&item) / durability;
        let line = weather_lines.get(&item).copied().unwrap_or_default();
        let weather = line.lost;
        push(GoodInputs {
            good: item.clone(),
            group: GoodGroup::Kit,
            stock: wear.live_units(&item, cfgs.equipment) as f32,
            use_per_turn: wear_units + weather,
            weather,
            sheltered: line.sheltered,
            open: line.open,
            net: shown_made - wear_units - weather,
            made: flows(&[(FlowSource::Bench, shown_made)]),
            used: flows(&[
                (FlowSource::Work, (wear_units - fighting).max(0.0)),
                (FlowSource::Fighting, fighting),
                (FlowSource::Weather, weather),
            ]),
            hands: planned,
            needed_now,
            workers_per_unit: def.workers_per_unit as f32,
            breaking,
            coming,
            parked: parked - parked_for_others,
            build_hands,
            army_hands: army_hands.get(&item).copied().unwrap_or(0.0),
            militia_hands: militia_hands.get(&item).copied().unwrap_or(0.0),
            bench_tool: cfgs.equipment.is_bench_tool(&item),
            asked_use: wear_units,
            asked_net: made_units - wear_units,
            ask_runout_net: made_units - wear_units,
            ..GoodInputs::default()
        });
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

/// What a leaderless giver of a human people gives from its spare: nothing.
const NOTHING_SPARE: u32 = 0;
/// `making` of a stores row nobody is making for.
const NOTHING_MADE_FOR: u32 = 0;
/// `maker_band` of a stores row nobody is making for.
const NO_MAKER: u64 = 0;

/// **WHAT NEIGHBOURS' BENCHES ARE MAKING FOR ONE BAND**, off every band's brief as the latest pass left them: `(item, maker,
/// units)` per request that names `asker` and its maker has agreed to.
pub fn making_for(
    benches: &BTreeMap<BandId, crate::logistics::BenchBrief>,
    asker: BandId,
) -> Vec<(String, BandId, u32)> {
    benches
        .iter()
        .flat_map(|(maker, brief)| {
            brief
                .make_for
                .iter()
                .filter(move |request| request.accepted && request.for_band == asker)
                .map(move |request| (request.item.clone(), *maker, request.units))
        })
        .collect()
}

/// **WHAT THE PLAYER'S QUEUED MOVES WILL DO TO ONE BAND**, per good: `(coming, leaving)` units, off
/// [`LogisticsState::queued`] before the pass drains it. The one source of the published `coming` /
/// `leaving` and of the queue-time clamps in `logistics_commands`.
pub fn queued_figures(queued: &[QueuedMove], band: BandId) -> BTreeMap<String, (u32, u32)> {
    let mut figures: BTreeMap<String, (u32, u32)> = BTreeMap::new();
    for q in queued {
        if q.to == band {
            figures.entry(q.good.clone()).or_default().0 += q.amount;
        }
        if q.from == band && q.store.is_none() {
            figures.entry(q.good.clone()).or_default().1 += q.amount;
        }
    }
    figures
}

/// **THE PACK WEIGHT ALREADY SPOKEN FOR** by the moves queued out of `band`: each good at its
/// [`unit_load`], its group read by [`group_of_good`] so every reader weighs a queued good alike.
pub fn queued_pack_load(
    queued: &[QueuedMove],
    band: BandId,
    equipment: &crate::equipment_config::EquipmentConfig,
    carry: &CarryConfig,
    materials: &crate::materials_config::MaterialsConfig,
) -> f32 {
    queued
        .iter()
        .filter(|q| q.from == band)
        .map(|q| {
            let group = group_of_good(equipment, &q.good);
            q.amount as f32 * unit_load(group, &q.good, carry, materials)
        })
        .sum()
}

/// **THE LOAD A BAND CAN STILL BRING HOME THIS TURN**, in carry weight: its pack less what its queued
/// moves already carry, never below nothing. The room `supply_move` from a store clamps a fetch on,
/// and the published `fetchRoom`.
pub fn fetch_room(
    cohort: &PopulationCohort,
    queued: &[QueuedMove],
    band: BandId,
    equipment: &crate::equipment_config::EquipmentConfig,
    carry: &CarryConfig,
    materials: &crate::materials_config::MaterialsConfig,
) -> f32 {
    (crate::carry::band_carry_capacity(cohort, carry).to_f32()
        - queued_pack_load(queued, band, equipment, carry, materials))
    .max(0.0)
}

/// **A good's group as the capture reads it** for a good the band's rows do not name: food and fodder
/// are food, an equipment item a kit, anything else a material.
pub fn group_of_good(
    equipment: &crate::equipment_config::EquipmentConfig,
    good: &str,
) -> GoodGroup {
    if good == FOOD || good == FODDER {
        GoodGroup::Food
    } else if equipment.item(good).is_some() {
        GoodGroup::Kit
    } else {
        GoodGroup::Material
    }
}

/// **HOW MANY UNITS FIT IN THE PACK ROOM LEFT** at `weight` each, capped at `want`. The one carry
/// arithmetic both [`Plan::plan`] and the queue-time clamps use.
pub fn pack_fit(room: f32, weight: f32, want: u32) -> u32 {
    if weight > 0.0 {
        want.min((room / weight).floor().max(0.0) as u32)
    } else {
        want
    }
}

/// **A good a receiver neither holds nor wants, shown because units are coming**: a row of its name
/// and group only, its figures zero.
pub fn arriving_row_state(
    good: &str,
    cfgs: &FigureConfigs<'_>,
    coming: u32,
) -> sim_schema::StoreRowState {
    let group = if good == FOOD || good == FODDER {
        GoodGroup::Food
    } else if is_item(cfgs, good) {
        GoodGroup::Kit
    } else {
        GoodGroup::Material
    };
    sim_schema::StoreRowState {
        good: good.to_string(),
        group: group.wire_word().to_string(),
        runout: crate::logistics::NO_RUNOUT,
        coming,
        ..Default::default()
    }
}

/// The published rows of a good's flows.
fn flow_states(flows: &[GoodFlow]) -> Vec<sim_schema::GoodFlowState> {
    flows
        .iter()
        .map(|flow| sim_schema::GoodFlowState {
            source: flow.source.wire_word().to_string(),
            amount: flow.amount,
        })
        .collect()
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
        committed: inputs.committed,
        made: flow_states(&inputs.made),
        used: flow_states(&inputs.used),
        // Stamped by the capture, which holds every band's brief (`making_for`).
        making: NOTHING_MADE_FOR,
        maker_band: NO_MAKER,
        // Stamped by the capture, which holds the queue (`queued_figures`).
        coming: 0,
        leaving: 0,
        short_before_bench: figures.short_before_bench,
        sheltered: inputs.sheltered,
        open: inputs.open,
        // Stamped by the capture, which reads the open stores (`fixed_store::open_stores_over`).
        in_stores: 0.0,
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
    /// **What this chief's steps 3 and 4 fill each kit item up to** (`want_stock`, #1079 part D), where it is
    /// more than the item's `short`: the stock ask counts what his own bench has in flight, the open
    /// ask the player sees does not.
    stock_asks: BTreeMap<String, u32>,
    /// The band's EXPLICIT stored goals (`LaborAllocation::goals`), in units: a request routed for it never takes it past one.
    explicit_goals: BTreeMap<String, u32>,
    /// **Militiamen no weapon on the shelf arms** ([`world_militia_fit`]): any weapon the militia may
    /// hold fetched from an open store arms one, so it comes off this and off the `army_weapon` ask.
    militia_short: u32,
    /// The items a militiaman may hold, best first (the muster's own order).
    militia_order: Vec<String>,
    /// The item the militia's shortfall is asked on (`army_weapon`).
    militia_ask: Option<String>,
    /// **Units fetched for the militia this pass**: the muster arms them next turn, so they are
    /// never given away or put into a store the same turn.
    kept: BTreeMap<String, u32>,
}

impl Book {
    fn stock(&self, good: &str) -> f32 {
        self.goods.get(good).map_or(0.0, |f| f.inputs.stock)
            + self.moved.get(good).copied().unwrap_or(0.0)
    }

    /// What the band may let go of: its stock less what it fetched for its militia this pass.
    fn unkept_stock(&self, good: &str) -> f32 {
        self.stock(good) - self.kept.get(good).copied().unwrap_or(0) as f32
    }
}

#[derive(Debug, Clone)]
struct PlannedMove {
    from: usize,
    to: usize,
    good: String,
    group: GoodGroup,
    units: u32,
    /// The open store the goods come out of (`Plan::stores`), when the move is a fetch: `from` and `to`
    /// are then the receiver.
    store: Option<usize>,
    /// The tribe store a member puts the goods into: `from` and `to` are then the giver and the
    /// goods leave its larder, stock or gear.
    put: Option<(UVec2, crate::intensification::BranchId)>,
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
    /// **What last pass's makers were making for whom** `(maker, asker, item) -> (units, keep)`: a maker gives such an item down
    /// to the `keep` it holds for its own people, ignoring its own spare goal ([`fill_ask`]).
    making: BTreeMap<(BandId, BandId, String), (u32, u32)>,
    /// **The open stores** (stores nobody with rights is near, and a tribe's), with what each still holds
    /// this pass.
    stores: Vec<crate::fixed_store::OpenStore>,
    /// Per book, the open stores it may fetch from, nearest first: `(distance, index into stores)`.
    fetch: BTreeMap<usize, Vec<(u32, usize)>>,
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
        let by_stock = crate::logistics::spare_units(self.books[from].unkept_stock(good), 0.0);
        let by_carry = pack_fit(self.books[from].carry_left, weight, u32::MAX);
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
            store: None,
            put: None,
        });
        units
    }

    /// **A weapon the player's queued move delivers arms the receiver's short militia** (#1077):
    /// `units` of `good` reaching `to` in step 2 come off `militia_short`, the `army_weapon` shortage
    /// and its stock ask, and are kept, exactly as a fetch of [`arm_militia_from_open_stores`] is, so
    /// step 2b and the asks never fetch them again. What the receiver's own work short of that same
    /// item still needs (`delivered_before` is what was already queued to it) is covered first and
    /// never counted twice.
    fn count_toward_militia(&mut self, to: usize, good: &str, units: u32, delivered_before: u32) {
        let book = &self.books[to];
        if units == 0 || book.militia_short == 0 || !book.militia_order.iter().any(|g| g == good) {
            return;
        }
        let own_work = if book.militia_ask.as_deref() == Some(good) {
            0
        } else {
            book.goods
                .get(good)
                .map_or(0, |figures| figures.short)
                .saturating_sub(delivered_before)
        };
        let got = units.saturating_sub(own_work).min(book.militia_short);
        if got == 0 {
            return;
        }
        let book = &mut self.books[to];
        book.militia_short -= got;
        *book.kept.entry(good.to_string()).or_default() += got;
        if let Some(ask) = book.militia_ask.clone() {
            if let Some(figures) = book.goods.get_mut(&ask) {
                figures.short = figures.short.saturating_sub(got);
                figures.short_before_bench = figures.short_before_bench.saturating_sub(got);
            }
            if let Some(stock_ask) = book.stock_asks.get_mut(&ask) {
                *stock_ask = stock_ask.saturating_sub(got);
            }
        }
    }

    /// The group of a good a book has no row for: food and fodder are food, a material of the roster
    /// a material, and anything else a store can hold an equipment item (the same split
    /// [`group_of_good`] makes off the equipment roster).
    fn group_without_a_row(&self, good: &str) -> GoodGroup {
        if good == FOOD || good == FODDER {
            GoodGroup::Food
        } else if self.materials.material(good).is_some() {
            GoodGroup::Material
        } else {
            GoodGroup::Kit
        }
    }

    /// Fetch up to `want` units of `good` from open store `store` for book `to`, capped by what the
    /// store still holds and what the fetcher's own pack can carry this turn (the load comes off
    /// `to`'s carry, never a sender's). Returns what was planned.
    fn plan_from_store(&mut self, store: usize, to: usize, good: &str, want: u32) -> u32 {
        // A fetcher with no row for the good (spears it never held) still carries it home: the store
        // names the good, so the group is the roster's (a material, else a kit item).
        let group = self.books[to]
            .goods
            .get(good)
            .map_or_else(|| self.group_without_a_row(good), |f| f.inputs.group);
        let weight = unit_load(group, good, &self.books[to].carry, &self.materials);
        let by_store = crate::logistics::spare_units(
            self.stores[store].held.get(good).copied().unwrap_or(0.0),
            0.0,
        );
        let by_carry = pack_fit(self.books[to].carry_left, weight, u32::MAX);
        let units = want.min(by_store).min(by_carry);
        if units == 0 {
            return 0;
        }
        self.books[to].carry_left -= units as f32 * weight;
        if let Some(held) = self.stores[store].held.get_mut(good) {
            *held -= units as f32;
        }
        *self.books[to].moved.entry(good.to_string()).or_default() += units as f32;
        self.moves.push(PlannedMove {
            from: to,
            to,
            good: good.to_string(),
            group,
            units,
            store: Some(store),
            put: None,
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
        // The player's own move of a bench tool is clamped by the stock alone, as a leaderless giver's is.
        if (!giver.has_leader || held.inputs.bench_tool) && kind == QueuedKind::Move {
            return want;
        }
        let urgency = self.books[to]
            .goods
            .get(good)
            .map_or(Urgency::Routine, |f| f.urgency);
        want.min(giveable(
            &held.inputs,
            giver.unkept_stock(good),
            urgency,
            cfg,
        ))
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
        for figures in book.goods.values() {
            let want_stock = book
                .stock_asks
                .get(&figures.inputs.good)
                .copied()
                .unwrap_or(0)
                .max(figures.short);
            if want_stock == 0 {
                continue;
            }
            asks.push(Ask {
                band: book.id,
                good: figures.inputs.good.clone(),
                want: figures.short,
                want_stock,
                urgency: figures.urgency,
                runout: runout_turns(figures.inputs.stock, figures.inputs.ask_runout_net),
                people_without: figures.people_without,
                purpose: figures.purpose,
                at: (book.pos.x, book.pos.y),
            });
        }
    }
    asks.sort_by(|a, b| priority_order(a, b, tiers));
    asks
}

/// **Whether `faction`'s leaderless bands answer a chief's ask by themselves**: a fact of who drives the people, not a
/// setting - an AI people's do, a human people's never give anything away unless the player says so.
pub fn leaderless_bands_answer(world: &World, faction: FactionId) -> bool {
    world
        .get_resource::<FactionRegistry>()
        .is_some_and(|registry| registry.is_ai(faction))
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
        let kit = world_hands_over(world, entity, &equipment, &plan_units);
        let (militia_short, militia_order) = world_militia_fit(world, entity, &equipment);
        planned.push((id, plan_units));
        let wear = crate::auto_craft::band_wear(world, entity, &equipment);
        let build_piles = world_build_piles(world, entity, cohort.faction);
        let for_others = world
            .get_resource::<LogisticsState>()
            .and_then(|state| state.benches.get(&id))
            .map(|brief| brief.made_for_others_by_item())
            .unwrap_or_default();
        let weather_lines = world
            .get_resource::<crate::weathering::GoodsWeather>()
            .map(|weather| weather.lines_of(id).clone())
            .unwrap_or_default();
        let auto_wait = crate::auto_craft::auto_wait_need(world, entity);
        let facts = BandFacts {
            auto_wait: &auto_wait,
            weather: &weather_lines,
            cohort,
            allocation: world.get::<LaborAllocation>(entity),
            wear: &wear,
            has_leader,
            hands: &kit.hands,
            bench: world.get::<BandBench>(entity),
            build_piles: &build_piles,
            army_hands: &kit.army,
            militia_hands: &kit.militia,
            needed: &kit.needed,
            for_others: &for_others,
            bench_lent: &[],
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
            stock_asks: BTreeMap::new(),
            explicit_goals: world
                .get::<LaborAllocation>(entity)
                .map(|allocation| allocation.goals.clone())
                .unwrap_or_default(),
            militia_short,
            militia_order,
            militia_ask: equipment.army_weapon.clone(),
            kept: BTreeMap::new(),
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
        making: BTreeMap::new(),
        stores: Vec::new(),
        fetch: BTreeMap::new(),
    };
    {
        let residents: Vec<(BandId, FactionId, UVec2)> = plan
            .books
            .iter()
            .map(|book| (book.id, book.faction, book.pos))
            .collect();
        plan.stores = crate::fixed_store::open_stores_in_world(world, &residents);
        for (i, book) in plan.books.iter().enumerate() {
            let mut reachable: Vec<(u32, usize)> = plan
                .stores
                .iter()
                .enumerate()
                .filter_map(|(s, store)| {
                    crate::fixed_store::may_fetch_from(
                        world,
                        store,
                        book.id,
                        book.faction,
                        book.pos,
                    )
                    .map(|distance| (distance, s))
                })
                .collect();
            reachable.sort();
            if !reachable.is_empty() {
                plan.fetch.insert(i, reachable);
            }
        }
    }

    // **Last pass's briefs, read before this pass replaces them**: the sticky maker and the delivery both need them.
    let previous = world.resource::<LogisticsState>().benches.clone();
    // **What a human people's leaderless benches have agreed to make**: their bench orders are the player's, so a request
    // is theirs to deliver only while an order is shared to it (or its made unit still waits to go).
    let agreements = order_agreements(world, &plan, &previous, &cfgs);
    for (maker, brief) in &previous {
        for request in &brief.make_for {
            if !agreements.agreed(*maker, request) {
                continue;
            }
            plan.making.insert(
                (*maker, request.for_band, request.item.clone()),
                (
                    request.units,
                    brief.keep.get(&request.item).copied().unwrap_or(0),
                ),
            );
        }
    }
    // The chiefs' stock asks (part D): a chief band with a link counts what its own bench has in flight
    // against the hands it will lack, and asks its neighbours for the rest before it makes it.
    for i in 0..plan.books.len() {
        let id = plan.books[i].id;
        let linked = plan.links.keys().any(|(from, _)| *from == id);
        if !plan.books[i].has_leader || !linked {
            continue;
        }
        let entity = plan.books[i].entity;
        let lacks = crate::auto_craft::band_gear_lacks(world, entity);
        let bench = world.get::<BandBench>(entity);
        let mut stock_asks = BTreeMap::new();
        for figures in plan.books[i]
            .goods
            .values()
            .filter(|figures| figures.inputs.group == GoodGroup::Kit)
        {
            let inputs = &figures.inputs;
            let in_flight =
                crate::craft_suggestions::units_in_flight(bench, &recipes, &inputs.good);
            let by_stock = crate::logistics::whole_units(
                inputs.hands - (inputs.stock - inputs.breaking) - in_flight,
            );
            let by_lacks = lacks.get(&inputs.good).copied().unwrap_or(0);
            let want_stock = by_stock.max(by_lacks).max(figures.short);
            if want_stock > figures.short {
                stock_asks.insert(inputs.good.clone(), want_stock);
            }
        }
        plan.books[i].stock_asks = stock_asks;
    }

    // What each band is short of as the pass opens: a member never puts such a good into a store.
    let short_at_open: BTreeSet<(usize, String)> = plan
        .books
        .iter()
        .enumerate()
        .flat_map(|(i, book)| {
            book.goods
                .values()
                .filter(|figures| figures.short > 0)
                .map(move |figures| (i, figures.inputs.good.clone()))
        })
        .collect();

    // 2. The player's queued moves, in command order.
    let queued = std::mem::take(&mut world.resource_mut::<LogisticsState>().queued);
    for queued in queued {
        if let Some((x, y, branch)) = &queued.store {
            // A fetch from an open store: the receiver carries it, from a store it may still reach.
            let Some(&to) = plan.index.get(&queued.to) else {
                continue;
            };
            let Some(store) = plan
                .stores
                .iter()
                .position(|store| store.tile == UVec2::new(*x, *y) && store.branch == *branch)
            else {
                continue;
            };
            let reachable = plan
                .fetch
                .get(&to)
                .is_some_and(|fetch| fetch.iter().any(|(_, held)| *held == store));
            if plan.books[to].faction != queued.faction || !reachable {
                continue;
            }
            let before = plan
                .delivered
                .get(&(queued.to, queued.good.clone()))
                .copied()
                .unwrap_or(0);
            let units = plan.plan_from_store(store, to, &queued.good, queued.amount);
            *plan
                .delivered
                .entry((queued.to, queued.good.clone()))
                .or_default() += units;
            plan.count_toward_militia(to, &queued.good, units, before);
            continue;
        }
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
        let before = plan
            .delivered
            .get(&(queued.to, queued.good.clone()))
            .copied()
            .unwrap_or(0);
        let units = plan.plan(from, to, &queued.good, amount);
        plan.count_toward_militia(to, &queued.good, units, before);
    }

    // 2b. Open stores give to short bands before any neighbour is asked.
    fetch_from_open_stores(&mut plan, &cfg);

    // 3. Chief asks, filled by chiefs in reach, closest first.
    let asks = asks_of(&plan.books, &cfg.purpose_tiers);
    for ask in &asks {
        let to = plan.index[&ask.band];
        fill_ask(&mut plan, to, ask, GiveFrom::Leaders, &cfg);
    }
    // 4. An AI people's leaderless bands fill what is left (a human people's give only what the player moves).
    let mut answering: BTreeMap<FactionId, bool> = BTreeMap::new();
    for book in &plan.books {
        let faction = book.faction;
        answering
            .entry(faction)
            .or_insert_with(|| leaderless_bands_answer(world, faction));
    }
    for ask in &asks {
        let to = plan.index[&ask.band];
        let from = if answering[&plan.books[to].faction] {
            GiveFrom::Leaderless
        } else {
            GiveFrom::MadeToOrder
        };
        fill_ask(&mut plan, to, ask, from, &cfg);
    }
    // What no stock filled and the chief's own bench will not make in time goes to another bench (part F).
    let routing = route_requests(world, &plan, &agreements, &asks, &previous, &cfgs);
    // What the pass tells each bench (parts C and D), after every fill.
    let mut benches = bench_briefs(&plan, &answering, &asks, &cfg);
    merge_requests(&mut benches, &plan, &routing.requests);
    // 5. What is still unfilled is an open ask to the player.
    let mut open: BTreeMap<FactionId, Vec<OpenAsk>> = BTreeMap::new();
    let mut state = world.resource_mut::<LogisticsState>();
    state.benches = benches;
    for ask in &asks {
        let to = plan.index[&ask.band];
        let book = &plan.books[to];
        let got = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let routed = routing
            .off_the_ask
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let left = ask.want.saturating_sub(got).saturating_sub(routed);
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

    // The end of the pass, after every ask: members put what they can spare into their tribe's stores.
    put_into_tribe_stores(world, &mut plan, &short_at_open, &asks, &cfgs);

    // 6. Books and the trails: every link a delivery crossed is a route that shipped.
    let mut crossed: BTreeSet<(BandId, BandId)> = BTreeSet::new();
    for mv in plan
        .moves
        .iter()
        .filter(|mv| mv.store.is_none() && mv.put.is_none())
    {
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

/// **STEP 2b: A SHORT BAND FETCHES FROM THE OPEN STORES IN ITS REACH, nearest first, before any
/// neighbour is asked.** Every band with a shortage goes, chief or none, human or AI, in the order
/// of the asks (`priority_order`). What a band fetches lowers its shortage, so the chiefs' asks, the
/// bench briefs and the open asks the player sees all read what is left. The fetch asks for the
/// shortage only (what is queued for it already comes off first) and the load comes off the
/// fetcher's own pack.
fn fetch_from_open_stores(plan: &mut Plan, cfg: &LogisticsConfig) {
    if plan.stores.is_empty() {
        return;
    }
    arm_militia_from_open_stores(plan);
    let mut asks: Vec<Ask> = Vec::new();
    for (i, book) in plan.books.iter().enumerate() {
        if !plan.fetch.contains_key(&i) {
            continue;
        }
        for figures in book.goods.values().filter(|figures| figures.short > 0) {
            asks.push(Ask {
                band: book.id,
                good: figures.inputs.good.clone(),
                want: figures.short,
                want_stock: figures.short,
                urgency: figures.urgency,
                runout: runout_turns(figures.inputs.stock, figures.inputs.ask_runout_net),
                people_without: figures.people_without,
                purpose: figures.purpose,
                at: (book.pos.x, book.pos.y),
            });
        }
    }
    asks.sort_by(|a, b| priority_order(a, b, &cfg.purpose_tiers));
    for ask in asks {
        let to = plan.index[&ask.band];
        let queued = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let mut left = ask.want.saturating_sub(queued);
        let reachable = plan.fetch[&to].clone();
        for (_, store) in reachable {
            if left == 0 {
                break;
            }
            let got = plan.plan_from_store(store, to, &ask.good, left);
            left -= got;
            if got > 0 {
                if let Some(figures) = plan.books[to].goods.get_mut(&ask.good) {
                    figures.short = figures.short.saturating_sub(got);
                    figures.short_before_bench = figures.short_before_bench.saturating_sub(got);
                }
                if let Some(stock_ask) = plan.books[to].stock_asks.get_mut(&ask.good) {
                    *stock_ask = stock_ask.saturating_sub(got);
                }
            }
        }
    }
}

/// **A BAND WHOSE MILITIA IS SHORT TAKES ANY WEAPON THE MILITIA MAY HOLD FROM THE OPEN STORES IN ITS
/// REACH** (#1077), before its ordinary shortages: up to `militia_short` units, the best weapon for
/// the militia first ([`crate::battle::militia_weapon_order`]), the nearest store first, within the
/// fetcher's carry. What is fetched comes off the `army_weapon` (club) shortage, so nothing is asked
/// for or fetched twice, and is kept ([`Book::kept`]): never given away or put back this turn. The
/// next turn's muster arms them.
fn arm_militia_from_open_stores(plan: &mut Plan) {
    let mut order: Vec<usize> = (0..plan.books.len())
        .filter(|i| plan.books[*i].militia_short > 0 && plan.fetch.contains_key(i))
        .collect();
    order.sort_by_key(|i| {
        (
            plan.books[*i].pos.y,
            plan.books[*i].pos.x,
            plan.books[*i].id,
        )
    });
    for to in order {
        let items = plan.books[to].militia_order.clone();
        let reachable = plan.fetch[&to].clone();
        for item in items {
            for (_, store) in &reachable {
                let left = plan.books[to].militia_short;
                if left == 0 {
                    break;
                }
                let got = plan.plan_from_store(*store, to, &item, left);
                if got == 0 {
                    continue;
                }
                let book = &mut plan.books[to];
                book.militia_short -= got;
                *book.kept.entry(item.clone()).or_default() += got;
                if let Some(ask) = book.militia_ask.clone() {
                    if let Some(figures) = book.goods.get_mut(&ask) {
                        figures.short = figures.short.saturating_sub(got);
                        figures.short_before_bench = figures.short_before_bench.saturating_sub(got);
                    }
                    if let Some(stock_ask) = book.stock_asks.get_mut(&ask) {
                        *stock_ask = stock_ask.saturating_sub(got);
                    }
                }
            }
        }
    }
}

/// **THE END OF THE PASS: MEMBERS PUT WHAT THEY CAN SPARE INTO THEIR TRIBE'S STORES** (#1077 stage 2,
/// `docs/plan_logistics.md` §5.2), after every ask has been filled, the mirror of
/// [`fetch_from_open_stores`].
///
/// For each standing tribe store (a falling one takes nothing), goods in the order what wears or
/// rots soonest goes first (a food store has the one good), then members in reach nearest first,
/// then band id, each member's own pack carrying. A member puts in no more than
/// - **what it keeps for itself**: a member with a chief keeps his goal, a leaderless member keeps
///   the chief's default food goal in turns (`band_orders.starting_target`) and for goods what
///   [`giveable`] leaves it; and never so much that the good would read short next turn;
/// - the store's goal for the good (unset takes whatever fits), and the room the store has left.
///
/// **No ping-pong**: a member never puts in a good it was short of as the pass opened, asked for,
/// was given or fetched this turn (its stock moved), and a unit put in is never drawn the same turn
/// (every draw is already planned).
fn put_into_tribe_stores(
    world: &World,
    plan: &mut Plan,
    short_at_open: &BTreeSet<(usize, String)>,
    asks: &[Ask],
    cfgs: &FigureConfigs<'_>,
) {
    let mut sites = crate::fixed_store::tribe_store_sites_in_world(world);
    if sites.is_empty() {
        return;
    }
    let (Some(registry), Some(supply), Some(sim)) = (
        world.get_resource::<crate::resources::TileRegistry>(),
        world.get_resource::<crate::SupplyNetworkConfigHandle>(),
        world.get_resource::<crate::resources::SimulationConfig>(),
    ) else {
        return;
    };
    let (width, wrap) = (registry.width, sim.map_topology.wrap_horizontal);
    // A tribe's store serves its members at the tribe's own reach (`fixed_store::StoreReach`).
    let reach = crate::fixed_store::StoreReach::of(&supply.get()).serving(true);
    let cfg = cfgs.logistics;
    let default_food_turns = cfgs
        .labor
        .band_orders
        .starting_target_for(order_kind(FOOD))
        .map_or(0.0, |turns| turns as f32);
    let asked: BTreeSet<(BandId, &str)> = asks
        .iter()
        .map(|ask| (ask.band, ask.good.as_str()))
        .collect();
    for site in sites.iter_mut() {
        let mut members: Vec<(u32, BandId, usize)> = plan
            .books
            .iter()
            .enumerate()
            .filter(|(_, book)| book.faction == site.faction && site.members.contains(&book.id))
            .filter_map(|(i, book)| {
                let distance = hex_distance_wrapped(book.pos, site.tile, width, wrap);
                (distance <= reach).then_some((distance, book.id, i))
            })
            .collect();
        members.sort();
        if members.is_empty() {
            continue;
        }
        let food_store = site.spec.holds == crate::demographics_config::StoreHolds::Food;
        let mut goods: Vec<(String, GoodGroup)> = if food_store {
            vec![(FOOD.to_string(), GoodGroup::Food)]
        } else {
            let mut found: BTreeMap<String, GoodGroup> = BTreeMap::new();
            for (_, _, i) in &members {
                for figures in plan.books[*i].goods.values() {
                    if figures.inputs.group != GoodGroup::Food {
                        found.insert(figures.inputs.good.clone(), figures.inputs.group);
                    }
                }
            }
            found.into_iter().collect()
        };
        // What wears soonest goes in first; a good that never wears goes last.
        let life_of = |good: &str, group: GoodGroup| match group {
            GoodGroup::Kit => cfg.weathering.gear_open_life_turns,
            _ => cfg.weathering.material_life(good).unwrap_or(0.0),
        };
        let rank = |life: f32| if life > 0.0 { life } else { f32::INFINITY };
        goods.sort_by(|a, b| {
            rank(life_of(&a.0, a.1))
                .total_cmp(&rank(life_of(&b.0, b.1)))
                .then_with(|| a.0.cmp(&b.0))
        });
        for (good, group) in goods {
            for (_, _, i) in &members {
                let i = *i;
                let book = &plan.books[i];
                let Some(figures) = book.goods.get(&good) else {
                    continue;
                };
                let moved = book.moved.get(&good).copied().unwrap_or(0.0);
                if figures.short > 0
                    || short_at_open.contains(&(i, good.clone()))
                    || moved != 0.0
                    || asked.contains(&(book.id, good.as_str()))
                {
                    continue;
                }
                let stock = book.unkept_stock(&good);
                let mut spare = giveable(&figures.inputs, stock, Urgency::Routine, cfg);
                if good == FOOD && !book.has_leader {
                    let keeps = default_food_turns * figures.inputs.asked_use;
                    spare = spare.min(crate::logistics::spare_units(stock, keeps));
                }
                if good == FOOD {
                    // Only the classes the store keeps leave the larder.
                    let kept = world
                        .get::<PopulationCohort>(book.entity)
                        .map_or(0.0, |cohort| {
                            cohort
                                .stores
                                .food()
                                .retaining(|class| site.spec.holds(class))
                                .total()
                                .to_f32()
                        });
                    spare = spare.min(crate::logistics::spare_units(kept, 0.0));
                }
                // Never so much that the good would read short next turn.
                let (mut low, mut high) = (0, spare);
                while low < high {
                    let mid = (low + high).div_ceil(2);
                    let mut inputs = figures.inputs.clone();
                    inputs.stock = stock - mid as f32;
                    if forecast_good(inputs, cfg).short == 0 {
                        low = mid;
                    } else {
                        high = mid - 1;
                    }
                }
                let mut units = low;
                if let Some(goal) = site.goals.get(&good) {
                    let held = site.held.get(&good).copied().unwrap_or(0.0).max(0.0);
                    units = units.min(goal.saturating_sub(crate::logistics::lack_units(held, 0.0)));
                }
                let carry_weight = unit_load(group, &good, &book.carry, &plan.materials);
                units = units.min(pack_fit(book.carry_left, carry_weight, u32::MAX));
                let room_weight = if food_store {
                    crate::fixed_store::FOOD_UNIT_ROOM
                } else {
                    carry_weight
                };
                units = units.min(pack_fit(site.room, room_weight, u32::MAX));
                if units == 0 {
                    continue;
                }
                let book = &mut plan.books[i];
                book.carry_left -= units as f32 * carry_weight;
                *book.moved.entry(good.clone()).or_default() -= units as f32;
                *site.held.entry(good.clone()).or_default() += units as f32;
                site.room -= units as f32 * room_weight;
                plan.moves.push(PlannedMove {
                    from: i,
                    to: i,
                    good: good.clone(),
                    group,
                    units,
                    store: None,
                    put: Some((site.tile, site.branch)),
                });
            }
        }
    }
}

/// **WHO GIVES TOWARD A CHIEF'S ASK**.
#[derive(Clone, Copy, PartialEq, Eq)]
enum GiveFrom {
    /// Chief bands, from their spare.
    Leaders,
    /// Leaderless bands, from their spare: an AI people's, by themselves.
    Leaderless,
    /// Leaderless bands of a human people: only the kit their bench made for this asker, never their other spares.
    MadeToOrder,
}

fn fill_ask(plan: &mut Plan, to: usize, ask: &Ask, source: GiveFrom, cfg: &LogisticsConfig) {
    let givers = plan.givers(to, source == GiveFrom::Leaders);
    for giver in givers {
        let got = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let left = ask.want_stock.saturating_sub(got);
        if left == 0 {
            return;
        }
        let Some(figures) = plan.books[giver].goods.get(&ask.good) else {
            continue;
        };
        let held = plan.books[giver].unkept_stock(&ask.good);
        let mut spare = if source == GiveFrom::MadeToOrder {
            NOTHING_SPARE
        } else {
            giveable(&figures.inputs, held, ask.urgency, cfg)
        };
        // **A neighbour's bench made it for him**: the maker gives it down to what it keeps for its own people.
        if let Some((units, keep)) =
            plan.making
                .get(&(plan.books[giver].id, ask.band, ask.good.clone()))
        {
            let above_keep = crate::logistics::spare_units(held, *keep as f32);
            spare = spare.max((*units).min(above_keep));
        }
        plan.plan(giver, to, &ask.good, left.min(spare));
    }
}

/// **WHAT THE PASS TELLS EACH BAND'S BENCH** ([`crate::logistics::BenchBrief`]), struck after every fill:
/// a chief band's per-item `hands` / `keep` / goal, and the `spares` its neighbours would give it - the
/// sum of what its willing givers in reach (chiefs, and an AI people's leaderless bands) could
/// still give at the slipping urgency on their post-move stock, but 0 for an item whose own stock ask was
/// not filled in full this pass (so nothing waits on a spare that did not come; the bench makes it).
/// A band whose brief is empty is absent.
fn bench_briefs(
    plan: &Plan,
    answering: &BTreeMap<FactionId, bool>,
    asks: &[Ask],
    cfg: &LogisticsConfig,
) -> BTreeMap<BandId, crate::logistics::BenchBrief> {
    let mut briefs = BTreeMap::new();
    for (at, book) in plan.books.iter().enumerate().filter(|(_, b)| b.has_leader) {
        let mut brief = crate::logistics::BenchBrief::default();
        let mut givers = plan.givers(at, true);
        if answering[&book.faction] {
            givers.extend(plan.givers(at, false));
        }
        for figures in book
            .goods
            .values()
            .filter(|figures| figures.inputs.group == GoodGroup::Kit)
        {
            let inputs = &figures.inputs;
            if let Some(goal) = inputs.goal_units.filter(|goal| *goal > 0.0) {
                brief
                    .kit_goals
                    .insert(inputs.good.clone(), goal.round() as u32);
            }
            if inputs.hands <= 0.0 {
                continue;
            }
            brief.hands.insert(
                inputs.good.clone(),
                crate::logistics::whole_units(inputs.hands),
            );
            brief.keep.insert(
                inputs.good.clone(),
                crate::logistics::whole_units(inputs.hands + inputs.breaking),
            );
            let wanted = asks
                .iter()
                .find(|ask| ask.band == book.id && ask.good == inputs.good)
                .map_or(0, |ask| ask.want_stock);
            let got = plan
                .delivered
                .get(&(book.id, inputs.good.clone()))
                .copied()
                .unwrap_or(0);
            if got < wanted {
                continue;
            }
            let spare: u32 = givers
                .iter()
                .filter_map(|&from| {
                    let held = plan.books[from].goods.get(&inputs.good)?;
                    Some(giveable(
                        &held.inputs,
                        plan.books[from].unkept_stock(&inputs.good),
                        Urgency::Slipping,
                        cfg,
                    ))
                })
                .sum();
            if spare > 0 {
                brief.spares.insert(inputs.good.clone(), spare);
            }
        }
        if !brief.is_empty() {
            briefs.insert(book.id, brief);
        }
    }
    briefs
}

/// **WHAT A HUMAN PEOPLE'S LEADERLESS BENCHES HAVE AGREED TO MAKE.** Such a band never gives or starts anything by itself:
/// a neighbour's request to it waits under Make next, and is agreed only while the player's own order on its bench is
/// shared to that asker (`craft_suggestions::bench_orders_for_askers`, over the requests last pass put on its brief - the
/// ones the snapshot split the orders against), or the unit it made for that asker still waits parked or on the shelf above
/// `keep`. Every other maker (a chief's, an AI people's) agrees to everything routed to it.
#[derive(Default)]
struct Agreements {
    /// The makers that need agreeing: leaderless bands of a people no AI drives.
    gated: BTreeSet<BandId>,
    /// `(maker, asker, item)` those makers agreed to.
    agreed: BTreeSet<(BandId, BandId, String)>,
}

impl Agreements {
    /// Whether `maker` has agreed to make `request` (always, for a maker that is not gated).
    fn agreed(&self, maker: BandId, request: &crate::logistics::MakeRequest) -> bool {
        self.agreed_for(maker, request.for_band, &request.item)
    }

    fn agreed_for(&self, maker: BandId, asker: BandId, item: &str) -> bool {
        !self.gated.contains(&maker) || self.agreed.contains(&(maker, asker, item.to_string()))
    }
}

/// **STRIKE [`Agreements`]** off last pass's briefs and the gated benches' own orders and shelves.
fn order_agreements(
    world: &World,
    plan: &Plan,
    previous: &BTreeMap<BandId, crate::logistics::BenchBrief>,
    cfgs: &FigureConfigs<'_>,
) -> Agreements {
    let mut agreements = Agreements::default();
    for book in plan
        .books
        .iter()
        .filter(|book| !book.has_leader && !leaderless_bands_answer(world, book.faction))
    {
        agreements.gated.insert(book.id);
        let Some(brief) = previous.get(&book.id).filter(|b| !b.make_for.is_empty()) else {
            continue;
        };
        let Some(bench) = world.get::<BandBench>(book.entity) else {
            continue;
        };
        if let Some(demands) = crate::auto_craft::band_tribe_demands(world, book.entity) {
            let served = crate::craft_suggestions::bench_orders_for_askers(
                bench,
                cfgs.recipes,
                &demands,
                &brief.make_for,
            );
            for (order, served) in bench.orders.iter().zip(served) {
                let Some(item) = cfgs.recipes.recipe(&order.recipe_id).and_then(|recipe| {
                    recipe
                        .outputs
                        .iter()
                        .find_map(|output| output.equipment_id())
                }) else {
                    continue;
                };
                for (asker, _) in served {
                    agreements.agreed.insert((book.id, asker, item.to_string()));
                }
            }
        }
        // A unit it made for an asker it agreed to waits parked, or on the shelf above what the band keeps.
        let wear = crate::auto_craft::band_wear(world, book.entity, cfgs.equipment);
        for request in brief.make_for.iter().filter(|request| request.accepted) {
            let keep = brief.keep.get(&request.item).copied().unwrap_or_default();
            let waiting = crate::craft_suggestions::parked_units(Some(bench), &request.item)
                + wear
                    .live_units(&request.item, cfgs.equipment)
                    .saturating_sub(keep) as f32;
            if waiting > 0.0 {
                agreements
                    .agreed
                    .insert((book.id, request.for_band, request.item.clone()));
            }
        }
    }
    agreements
}

/// **WHERE THE CHIEFS' UNFILLED KIT ASKS WERE ROUTED** (part F).
#[derive(Default)]
struct Routing {
    /// Per maker band, the requests pushed onto its brief this pass.
    requests: BTreeMap<BandId, Vec<crate::logistics::MakeRequest>>,
    /// Units routed to a bench that starts by itself (a chief's, or a leaderless one with auto on) or has agreed to make them
    /// (a human people's leaderless bench holding the player's order), per `(asker, item)`: they come off the open ask the
    /// player sees.
    off_the_ask: BTreeMap<(BandId, String), u32>,
}

/// **A CANDIDATE MAKER'S RANK**, smallest first: not last turn's maker, not self-starting, distance, camp position, band id.
type MakerRank = (bool, bool, u32, (u32, u32), BandId);

/// **WHAT THE PASS KNOWS OF A CANDIDATE MAKER'S BENCH.**
struct MakerFacts {
    /// Whether the bench starts an order by itself: a chief's, or an AI people's leaderless one with auto-craft on.
    self_starting: bool,
    /// Per item a known recipe makes, the recipe.
    recipe_of: BTreeMap<String, String>,
    /// Items whose recipe can draw one item from the band's own stock now.
    drawable: BTreeSet<String>,
    /// Items the bench has an order for.
    ordered: BTreeSet<String>,
    has_room: bool,
    /// Published idle hands plus the crafters at spare-only orders.
    idle: u32,
}

fn maker_facts(world: &World, book: &Book, cfgs: &FigureConfigs<'_>) -> Option<MakerFacts> {
    let bench = world.get::<BandBench>(book.entity)?;
    let cohort = world.get::<PopulationCohort>(book.entity)?;
    let wear = crate::auto_craft::band_wear(world, book.entity, cfgs.equipment);
    let gear = crate::staffing::band_gear_crafters(world, book.faction, cfgs.recipes);
    let drawable = gear
        .recipe_of
        .iter()
        .filter(|(_, recipe_id)| {
            crate::systems::recipe_is_drawable(
                recipe_id,
                &cohort.stores,
                cfgs.recipes,
                cfgs.materials,
                cfgs.equipment,
                &wear,
            )
        })
        .map(|(item, _)| item.clone())
        .collect();
    let ordered = bench
        .orders
        .iter()
        .filter_map(|order| cfgs.recipes.recipe(&order.recipe_id)?.row_key())
        .map(str::to_string)
        .collect();
    let idle = BandWorkforce::resolve(
        Some(cohort),
        world.get::<LaborAllocation>(book.entity),
        Some(bench),
    )
    .idle()
        + bench.spare_crew_total();
    Some(MakerFacts {
        self_starting: book.has_leader
            || (bench.auto && leaderless_bands_answer(world, book.faction)),
        recipe_of: gear.recipe_of,
        drawable,
        ordered,
        has_room: crate::auto_craft::band_bench_has_room(world, book.entity),
        idle,
    })
}

/// **HANDS ALREADY PROMISED TO LAST PASS'S REQUESTS**: per maker, how many of the requests on its previous brief are still
/// being asked (`still_asked`). Each holds one hand of that maker, so reusing the sticky maker adds nothing to what is
/// spoken for and a new request cannot be promised the same hand.
fn hands_spoken_for(
    previous: &BTreeMap<BandId, crate::logistics::BenchBrief>,
    still_asked: impl Fn(BandId, &crate::logistics::MakeRequest) -> bool,
) -> BTreeMap<BandId, u32> {
    previous
        .iter()
        .filter_map(|(maker, brief)| {
            let held = brief
                .make_for
                .iter()
                .filter(|request| still_asked(*maker, request))
                .count() as u32;
            (held > 0).then_some((*maker, held))
        })
        .collect()
}

/// **ROUTE WHAT STOCK COULD NOT FILL**, after steps 3 and 4: for each chief ask of a kit in priority order, `left = want - got`
/// (a unit made last turn and delivered this pass is already in `got`), capped so stock + left never passes an explicit goal.
/// One maker per `(asker, item)`: last turn's maker while it still has an order for the item or can draw one (room not
/// required), then benches that start by themselves, then the closest, then camp position, then band id. A new maker must be
/// a chief band, or a leaderless one (a human people's is never started by itself), in reach with a known recipe, an item drawable from its own
/// stock, room and an idle hand not already spoken for this pass, and must not be short of the item for its own people.
fn route_requests(
    world: &World,
    plan: &Plan,
    agreements: &Agreements,
    asks: &[Ask],
    previous: &BTreeMap<BandId, crate::logistics::BenchBrief>,
    cfgs: &FigureConfigs<'_>,
) -> Routing {
    let mut routing = Routing::default();
    let mut facts: BTreeMap<usize, Option<MakerFacts>> = BTreeMap::new();
    // What each ask still lacks after the stock fills: `None` for an ask that is no chief's kit ask.
    let left_of = |ask: &Ask| -> Option<u32> {
        let asker = &plan.books[plan.index[&ask.band]];
        asker
            .goods
            .get(&ask.good)
            .filter(|figures| figures.inputs.group == GoodGroup::Kit)?;
        let got = plan
            .delivered
            .get(&(ask.band, ask.good.clone()))
            .copied()
            .unwrap_or(0);
        let mut left = ask.want.saturating_sub(got);
        if let Some(goal) = asker.explicit_goals.get(&ask.good) {
            let held = crate::logistics::spare_units(asker.stock(&ask.good), 0.0).min(*goal);
            left = left.min(goal - held);
        }
        Some(left)
    };
    // **A hand already promised**: each of last pass's requests still being asked holds one hand of its maker, so reusing
    // the sticky maker adds nothing to what is spoken for.
    let mut spoken_for: BTreeMap<usize, u32> = hands_spoken_for(previous, |maker, request| {
        agreements.agreed(maker, request)
            && asks.iter().any(|ask| {
                ask.band == request.for_band
                    && ask.good == request.item
                    && left_of(ask).is_some_and(|left| left > 0)
            })
    })
    .into_iter()
    .filter_map(|(maker, hands)| Some((*plan.index.get(&maker)?, hands)))
    .collect();
    for ask in asks {
        let to = plan.index[&ask.band];
        let asker = &plan.books[to];
        let Some(left) = left_of(ask) else {
            continue;
        };
        if left == 0 {
            continue;
        }
        // Last turn's maker, unless it is a human people's leaderless bench that has not agreed: such a request is not
        // sticky, so a bench that starts by itself and becomes free takes it.
        let sticky = previous.iter().find_map(|(maker, brief)| {
            brief
                .make_for
                .iter()
                .any(|r| r.for_band == ask.band && r.item == ask.good)
                .then_some(*maker)
                .filter(|maker| agreements.agreed_for(*maker, ask.band, &ask.good))
        });
        // (not sticky, not self-starting, distance, camp, band id), smallest first.
        let mut eligible: Vec<(MakerRank, usize)> = Vec::new();
        for (at, book) in plan.books.iter().enumerate() {
            if at == to || book.faction != asker.faction {
                continue;
            }
            let Some(distance) = plan.linked(asker.id, book.id) else {
                continue;
            };
            let maker = facts
                .entry(at)
                .or_insert_with(|| maker_facts(world, book, cfgs))
                .as_ref();
            let Some(maker) = maker else {
                continue;
            };
            if !maker.recipe_of.contains_key(&ask.good) {
                continue;
            }
            let is_sticky = sticky == Some(book.id);
            let drawable = maker.drawable.contains(&ask.good);
            let usable = if is_sticky {
                drawable || maker.ordered.contains(&ask.good)
            } else {
                let own_short = book
                    .goods
                    .get(&ask.good)
                    .is_some_and(|figures| figures.short > 0);
                drawable
                    && maker.has_room
                    && maker.idle > spoken_for.get(&at).copied().unwrap_or(0)
                    && !own_short
            };
            if usable {
                eligible.push((
                    (
                        !is_sticky,
                        !maker.self_starting,
                        distance,
                        (book.pos.x, book.pos.y),
                        book.id,
                    ),
                    at,
                ));
            }
        }
        eligible.sort();
        let Some(&((not_sticky, _, _, _, maker_id), at)) = eligible.first() else {
            continue;
        };
        let accepted = agreements.agreed_for(maker_id, ask.band, &ask.good);
        if not_sticky && accepted {
            *spoken_for.entry(at).or_default() += 1;
        }
        routing
            .requests
            .entry(maker_id)
            .or_default()
            .push(crate::logistics::MakeRequest {
                for_band: ask.band,
                item: ask.good.clone(),
                units: left,
                people_without: ask.people_without,
                purpose: ask.purpose,
                accepted,
            });
        let off_the_ask = facts[&at].as_ref().is_some_and(|maker| maker.self_starting)
            || (agreements.gated.contains(&maker_id) && accepted);
        if off_the_ask {
            *routing
                .off_the_ask
                .entry((ask.band, ask.good.clone()))
                .or_default() += left;
        }
    }
    routing
}

/// **PUT THE ROUTED REQUESTS ON THEIR MAKERS' BRIEFS**, with the `hands` and `keep` the maker holds for each requested item
/// (its own figures: 0 for an item it has no hands for), leaderless makers included.
fn merge_requests(
    briefs: &mut BTreeMap<BandId, crate::logistics::BenchBrief>,
    plan: &Plan,
    requests: &BTreeMap<BandId, Vec<crate::logistics::MakeRequest>>,
) {
    for (maker, asked) in requests {
        let book = &plan.books[plan.index[maker]];
        let brief = briefs.entry(*maker).or_default();
        for request in asked {
            let (hands, keep) = book.goods.get(&request.item).map_or((0, 0), |figures| {
                let inputs = &figures.inputs;
                (
                    crate::logistics::whole_units(inputs.hands),
                    crate::logistics::whole_units(inputs.hands + inputs.breaking),
                )
            });
            brief.hands.insert(request.item.clone(), hands);
            brief.keep.insert(request.item.clone(), keep);
            brief.make_for.push(request.clone());
        }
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

/// **CARRY A FETCH HOME**: the goods come out of the open store's own contents, each batch at the
/// tier, wear, reading and age it was stored at, and land in the fetcher's larder, material store or
/// gear. Booked as [`TransferCause::FromStore`] on the fetcher alone, naming the store's tile.
fn deliver_from_store(world: &mut World, plan: &Plan, mv: &PlannedMove, store: usize) {
    let (tile, branch) = (plan.stores[store].tile, plan.stores[store].branch);
    let to = &plan.books[mv.to];
    let amount = scalar_from_f32(mv.units as f32);
    let (cargo, moved) = {
        let Some(mut improvements) =
            world.get_resource_mut::<crate::tile_improvement::TileImprovementRegistry>()
        else {
            return;
        };
        let Some(improvement) = improvements.get_mut(tile, branch) else {
            return;
        };
        match (mv.group, mv.good.as_str()) {
            (GoodGroup::Food, FODDER) => return,
            (GoodGroup::Food, _) => {
                let taken = improvement.contents.proportional(amount);
                for (class, qty) in taken.iter() {
                    improvement.contents.remove(class, qty);
                }
                let moved = taken.total().to_f32();
                (Cargo::Food(taken), moved)
            }
            (GoodGroup::Material, good) => {
                let draws = improvement
                    .goods_materials
                    .take_material_batches(good, amount);
                let moved = draws.iter().map(|d| d.amount.to_f32()).sum();
                (Cargo::Material(draws), moved)
            }
            (GoodGroup::Kit, _) => {
                let batches = improvement.goods_items.shed_units(&mv.good, mv.units);
                let moved = batches.iter().map(|b| b.count as f32).sum();
                (Cargo::Kit(batches), moved)
            }
        }
    };
    if moved <= 0.0 {
        return;
    }
    let mut crossings: Vec<TransferCrossing> = Vec::new();
    match cargo {
        Cargo::Food(mix) => {
            let Some(mut cohort) = world.get_mut::<PopulationCohort>(to.entity) else {
                return;
            };
            cohort.stores.add_food_mix(&mix);
            crossings.push(
                TransferCrossing::goods(
                    FOOD,
                    TransferDirection::In,
                    TransferCause::FromStore,
                    moved,
                )
                .with_store(tile),
            );
        }
        Cargo::Fodder(_) => return,
        Cargo::Material(draws) => {
            let Some(mut cohort) = world.get_mut::<PopulationCohort>(to.entity) else {
                return;
            };
            for draw in draws {
                cohort.stores.deposit_material(
                    &mv.good,
                    draw.band.clone(),
                    draw.amount,
                    &draw.characteristics,
                );
                crossings.push(
                    TransferCrossing::material(
                        &mv.good,
                        draw.band.clone(),
                        draw.characteristics.clone(),
                        TransferDirection::In,
                        TransferCause::FromStore,
                        draw.amount.to_f32(),
                    )
                    .with_store(tile),
                );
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
            crossings.push(
                TransferCrossing::goods(
                    &mv.good,
                    TransferDirection::In,
                    TransferCause::FromStore,
                    moved,
                )
                .with_store(tile),
            );
        }
    }
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(to.entity) {
        for crossing in crossings {
            allocation.book_crossing(crossing);
        }
    }
}

/// **CARRY A PUT-IN TO THE TRIBE'S STORE**: the goods leave the giver's larder (the oldest lots of the
/// classes the store keeps), material stock or gear, each at the age, reading and tier it held, and
/// join the store's contents. Booked [`TransferCause::IntoStore`] on the giver with the store's tile.
fn deliver_into_store(
    world: &mut World,
    plan: &Plan,
    mv: &PlannedMove,
    at: (UVec2, crate::intensification::BranchId),
) {
    let (tile, branch) = at;
    let giver = &plan.books[mv.from];
    let amount = scalar_from_f32(mv.units as f32);
    let Some(spec) = world
        .get_resource::<crate::tile_improvement::TileImprovementRegistry>()
        .and_then(|registry| registry.get(tile, branch))
        .and_then(|improvement| {
            let demographics = world.resource::<crate::DemographicsConfigHandle>().get();
            let ladder = world
                .resource::<crate::intensification::LadderConfigHandle>()
                .get();
            crate::fixed_store::store_view(&demographics.keeping, &ladder, improvement)
        })
        .filter(|view| view.standing)
        .map(|view| view.spec)
    else {
        return;
    };
    let (cargo, moved) = match (mv.group, mv.good.as_str()) {
        (GoodGroup::Food, FODDER) => return,
        (GoodGroup::Food, _) => {
            let Some(mut cohort) = world.get_mut::<PopulationCohort>(giver.entity) else {
                return;
            };
            let taken = cohort
                .stores
                .take_food_lots_where(|class, _| spec.holds(class), amount);
            let moved = taken.total().to_f32();
            (Cargo::Food(taken), moved)
        }
        (GoodGroup::Material, good) => {
            let Some(mut cohort) = world.get_mut::<PopulationCohort>(giver.entity) else {
                return;
            };
            let draws = cohort.stores.take_material_batches(good, amount);
            let moved = draws.iter().map(|d| d.amount.to_f32()).sum();
            (Cargo::Material(draws), moved)
        }
        (GoodGroup::Kit, _) => {
            let Some(mut wear) = world.get_mut::<BandEquipment>(giver.entity) else {
                return;
            };
            let batches = wear.take_units(&mv.good, mv.units);
            let moved = batches.iter().map(|b| b.count as f32).sum();
            (Cargo::Kit(batches), moved)
        }
    };
    if moved <= 0.0 {
        return;
    }
    let mut crossings: Vec<TransferCrossing> = Vec::new();
    {
        let Some(mut improvements) =
            world.get_resource_mut::<crate::tile_improvement::TileImprovementRegistry>()
        else {
            return;
        };
        let Some(improvement) = improvements.get_mut(tile, branch) else {
            return;
        };
        match cargo {
            Cargo::Food(mix) => {
                improvement.contents.merge(&mix);
                crossings.push(
                    TransferCrossing::goods(
                        FOOD,
                        TransferDirection::Out,
                        TransferCause::IntoStore,
                        moved,
                    )
                    .with_store(tile),
                );
            }
            Cargo::Fodder(_) => return,
            Cargo::Material(draws) => {
                for draw in draws {
                    improvement.goods_materials.deposit_material(
                        &mv.good,
                        draw.band.clone(),
                        draw.amount,
                        &draw.characteristics,
                    );
                    crossings.push(
                        TransferCrossing::material(
                            &mv.good,
                            draw.band.clone(),
                            draw.characteristics.clone(),
                            TransferDirection::Out,
                            TransferCause::IntoStore,
                            draw.amount.to_f32(),
                        )
                        .with_store(tile),
                    );
                }
            }
            Cargo::Kit(batches) => {
                improvement.goods_items.place_batches(&mv.good, batches);
                crossings.push(
                    TransferCrossing::goods(
                        &mv.good,
                        TransferDirection::Out,
                        TransferCause::IntoStore,
                        moved,
                    )
                    .with_store(tile),
                );
            }
        }
    }
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(giver.entity) {
        for crossing in crossings {
            allocation.book_crossing(crossing);
        }
    }
}

fn deliver(world: &mut World, plan: &Plan, mv: &PlannedMove) {
    if let Some(at) = mv.put {
        deliver_into_store(world, plan, mv, at);
        return;
    }
    if let Some(store) = mv.store {
        deliver_from_store(world, plan, mv, store);
        return;
    }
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
            needed_now: 0.0,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 2.0,
            has_leader: leader,
            goal_units: leader.then_some(50.0),
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 20.0,
            committed: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: 5.0,
            asked_net: 0.0,
            ask_runout_net: 0.0,
            ..GoodInputs::default()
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
            stock_asks: BTreeMap::new(),
            explicit_goals: BTreeMap::new(),
            militia_short: 0,
            militia_order: Vec::new(),
            militia_ask: None,
            kept: BTreeMap::new(),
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
            making: BTreeMap::new(),
            stores: Vec::new(),
            fetch: BTreeMap::new(),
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
            making: BTreeMap::new(),
            stores: Vec::new(),
            fetch: BTreeMap::new(),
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

    const SPEARS: &str = "spears";

    /// A chief's (or leaderless) spears row: `hands` wanted, `stock` held, a goal of `goal`.
    // ---- a band with no leader is short of kit only for people really going without ----
    use crate::components::{BuildCrew, LaborAllocation, LaborTarget};
    use crate::equipment_config::EquipmentConfig;
    use crate::logistics::needed_now_of;

    fn cfg() -> LogisticsConfig {
        LogisticsConfig::builtin().as_ref().clone()
    }

    const TRAPS: &str = "traps";
    const BASKETS: &str = "baskets";
    const HOES: &str = "hoes";
    /// The row index of the one row a [`working_band`] holds.
    const ONLY_ROW: usize = 0;

    /// A band with one hunt row at `workers` hands.
    fn working_band(workers: u32) -> LaborAllocation {
        let mut allocation = LaborAllocation::default();
        allocation.set_staffed_row(
            LaborTarget::Hunt {
                fauna_id: "game_deer_94".to_string(),
                floor: 0.5,
                move_with_herd: false,
                leave_kill: false,
            },
            None,
            None,
        );
        allocation.assignments[ONLY_ROW].workers = workers;
        allocation
    }

    /// The figures a kit row publishes for a band with `stock` held, a plan of `plan`, a take row at
    /// `workers` hands asking `required` units, `idle` idle people.
    fn short_of(
        item: &str,
        leader: bool,
        stock: f32,
        plan: f32,
        workers: u32,
        required: f32,
        idle: u32,
    ) -> u32 {
        let equipment = EquipmentConfig::builtin();
        let allocation = working_band(workers);
        let hands = BTreeMap::from([(item.to_string(), plan)]);
        let needed = kit_needed_now(
            &allocation,
            &Default::default(),
            [(ONLY_ROW, item, required, 0.0)],
            &equipment,
            &hands,
            idle,
            &Default::default(),
        );
        let counted = needed.total.get(item).copied().unwrap_or(0.0);
        let mut inputs = kit_inputs(item, stock, plan, leader);
        inputs.needed_now = needed_now_of(leader, plan, counted);
        forecast_good(inputs, &cfg()).short
    }

    /// **The look-ahead counts only the units the bench still owes.** One crewed order for 1 spear
    /// that takes two turns makes half a spear a turn: run over a five-turn look-ahead that is 2.5
    /// spears, which hid a shortage of 2. It finishes 1.
    #[test]
    fn the_benchs_coming_units_never_exceed_what_its_orders_still_owe() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let look = cfg.look_ahead_turns;
        let coming = coming_units(0.5, look, 1.0, 0.0, 0.0);
        assert_eq!(coming, 1.0, "capped at the one unit owed, not 0.5 x {look}");
        let mut spears = kit_inputs("spear", 0.0, 3.0, false);
        spears.needed_now = 3.0;
        spears.coming = coming;
        let figures = forecast_good(spears.clone(), &cfg);
        assert_eq!((figures.short, figures.short_before_bench), (2, 3));
        // An order for 3 that finishes inside the window covers the whole want.
        spears.coming = coming_units(3.0, look, 3.0, 0.0, 0.0);
        let figures = forecast_good(spears.clone(), &cfg);
        assert_eq!((figures.short, figures.short_before_bench), (0, 3));
        // Units on an order for another band are not this band's own coming stock.
        spears.coming = coming_units(1.0, look, 0.0, 1.0, 0.0);
        let figures = forecast_good(spears.clone(), &cfg);
        assert_eq!((figures.short, figures.short_before_bench), (3, 3));
        // Nor are the units an agreed request takes off an order that is not a Neighbour order.
        assert_eq!(coming_units(1.0, look, 3.0, 0.0, 2.0), 1.0);
        // Stock and a breaking item move the before-bench figure the same way they move `short`.
        spears.stock = 2.0;
        spears.breaking = 1.0;
        spears.coming = 0.0;
        let figures = forecast_good(spears, &cfg);
        assert_eq!((figures.short, figures.short_before_bench), (2, 2));
    }

    fn kit_inputs(item: &str, stock: f32, hands: f32, leader: bool) -> GoodInputs {
        GoodInputs {
            good: item.to_string(),
            group: GoodGroup::Kit,
            is_larder: false,
            stock,
            use_per_turn: 0.0,
            net: 0.0,
            hands,
            needed_now: hands,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 0.0,
            has_leader: leader,
            goal_units: leader.then_some(0.0),
            goal_in_turns: false,
            goal_value: 0,
            workers_per_unit: 1.0,
            people: 10.0,
            committed: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: 0.0,
            asked_net: 0.0,
            ask_runout_net: 0.0,
            ..GoodInputs::default()
        }
    }

    const TRAPPERS: u32 = 3;
    const PLAN_OVER_TRAPPERS: f32 = 5.0;
    const GATHERERS: u32 = 4;

    #[test]
    fn all_trappers_armed_and_the_plan_wanting_two_more_is_not_short() {
        let required = TRAPPERS as f32;
        assert_eq!(
            short_of(
                TRAPS,
                false,
                required,
                PLAN_OVER_TRAPPERS,
                TRAPPERS,
                required,
                0
            ),
            0
        );
        // The same inputs with a leader keep today's figure: the whole plan.
        assert_eq!(
            short_of(
                TRAPS,
                true,
                required,
                PLAN_OVER_TRAPPERS,
                TRAPPERS,
                required,
                0
            ),
            2
        );
    }

    #[test]
    fn everyone_armed_and_one_person_building_is_not_short() {
        // Four gatherers hold four baskets; the plan dealt the builder a basket too.
        let held = GATHERERS as f32;
        assert_eq!(
            short_of(BASKETS, false, held, held + 1.0, GATHERERS, held, 0),
            0
        );
    }

    #[test]
    fn a_bare_gatherer_is_short_one() {
        let asked = GATHERERS as f32;
        let held = asked - 1.0;
        assert_eq!(
            short_of(BASKETS, false, held, asked, GATHERERS, asked, 0),
            1
        );
    }

    #[test]
    fn a_take_row_asks_only_for_the_hands_it_has() {
        // The row was denied a crew of 6 but holds 2: it is short of what its 2 hands use, no more.
        let held = 0.0;
        assert_eq!(short_of(TRAPS, false, held, 6.0, 2, 6.0, 0), 2);
    }

    #[test]
    fn idle_hands_for_want_of_kit_are_short() {
        const IDLE: u32 = 2;
        const PLAN: f32 = 3.0;
        assert_eq!(short_of(TRAPS, false, 0.0, PLAN, 0, 0.0, IDLE), IDLE);
        // With nobody idle and nobody working, nobody goes without.
        assert_eq!(short_of(TRAPS, false, 0.0, PLAN, 0, 0.0, 0), 0);
    }

    #[test]
    fn one_idle_person_is_never_counted_for_two_rival_kits() {
        let equipment = EquipmentConfig::builtin();
        let allocation = LaborAllocation::default();
        let plan = BTreeMap::from([(BASKETS.to_string(), 3.0), (TRAPS.to_string(), 3.0)]);
        let needed = kit_needed_now(
            &allocation,
            &Default::default(),
            [],
            &equipment,
            &plan,
            2,
            &Default::default(),
        );
        let counted: f32 = needed.total.values().sum();
        let people_per_unit = |item: &str| equipment.item(item).map_or(1, |d| d.workers_per_unit);
        let people: f32 = needed
            .total
            .iter()
            .map(|(item, units)| units * people_per_unit(item) as f32)
            .sum();
        assert!(counted > 0.0, "**LIVENESS**: idle people want something");
        assert!(people <= 2.0 + 1e-3, "{people} people counted for 2 idle");
    }

    #[test]
    fn a_builder_without_its_tool_is_short_and_a_build_nobody_works_is_not() {
        let equipment = EquipmentConfig::builtin();
        let source = crate::components::BuildSource::Patch(UVec2::new(1, 1));
        let mut allocation = LaborAllocation {
            last_build_toe: vec![crate::components::BuildToeLine {
                source: source.clone(),
                item: HOES.to_string(),
                required: 1.0,
                filled: 0.0,
            }],
            ..LaborAllocation::default()
        };
        let plan = BTreeMap::from([(HOES.to_string(), 1.0)]);
        let nobody = kit_needed_now(
            &allocation,
            &Default::default(),
            [],
            &equipment,
            &plan,
            0,
            &Default::default(),
        );
        assert_eq!(nobody.total.get(HOES).copied().unwrap_or(0.0), 0.0);
        allocation.build_crews = vec![(
            source,
            BuildCrew {
                bare: 1,
                ..BuildCrew::default()
            },
        )];
        let seated = kit_needed_now(
            &allocation,
            &Default::default(),
            [],
            &equipment,
            &plan,
            0,
            &Default::default(),
        );
        assert_eq!(seated.total.get(HOES).copied(), Some(1.0));
        assert_eq!(seated.builds.get(HOES).copied(), Some(1.0));
        let mut inputs = kit_inputs(HOES, 0.0, 1.0, false);
        inputs.needed_now = needed_now_of(false, 1.0, 1.0);
        assert_eq!(forecast_good(inputs, &cfg()).short, 1);
    }

    #[test]
    fn what_the_band_gives_is_still_read_off_the_plan() {
        const HELD: f32 = 6.0;
        const PLAN: f32 = 5.0;
        let mut inputs = kit_inputs(TRAPS, HELD, PLAN, false);
        inputs.needed_now = needed_now_of(false, PLAN, 2.0);
        let figures = forecast_good(inputs, &cfg());
        assert_eq!(figures.give_routine, (HELD - PLAN) as u32);
        assert_eq!(figures.inputs.hands, PLAN);
    }

    fn kit_book(
        id: u64,
        stock: f32,
        hands: f32,
        goal: f32,
        leader: bool,
        cfg: &LogisticsConfig,
    ) -> Book {
        let inputs = GoodInputs {
            good: SPEARS.to_string(),
            group: GoodGroup::Kit,
            is_larder: false,
            stock,
            use_per_turn: 0.0,
            net: 0.0,
            hands,
            needed_now: hands,
            breaking: 0.0,
            coming: 0.0,
            parked: 0.0,
            safety_turns: 0.0,
            has_leader: leader,
            goal_units: leader.then_some(goal),
            goal_in_turns: false,
            goal_value: goal as u32,
            workers_per_unit: 4.0,
            people: 20.0,
            committed: 0.0,
            build_hands: 0.0,
            army_hands: 0.0,
            militia_hands: 0.0,
            asked_use: 0.0,
            asked_net: 0.0,
            ask_runout_net: 0.0,
            ..GoodInputs::default()
        };
        let mut book = book(id, 0.0, leader, cfg);
        book.goods = BTreeMap::from([(SPEARS.to_string(), forecast_good(inputs, cfg))]);
        book
    }

    fn linked_plan(books: Vec<Book>) -> Plan {
        let mut plan = plan_of(books);
        let ids: Vec<BandId> = plan.books.iter().map(|b| b.id).collect();
        for a in &ids {
            for b in &ids {
                if a != b {
                    plan.links.insert((*a, *b), 1);
                }
            }
        }
        plan
    }

    fn one_pass(
        plan: &mut Plan,
        cfg: &LogisticsConfig,
    ) -> BTreeMap<BandId, crate::logistics::BenchBrief> {
        let asks = asks_of(&plan.books, &cfg.purpose_tiers);
        for ask in &asks {
            let to = plan.index[&ask.band];
            fill_ask(plan, to, ask, GiveFrom::Leaders, cfg);
        }
        let answering = BTreeMap::from([(FactionId(0), false)]);
        bench_briefs(plan, &answering, &asks, cfg)
    }

    /// **The pass tells a chief's bench what its neighbour would give** (test 2): with 4 beyond the
    /// neighbour's goal the spares read 4, and the brief carries the hands, the keep and the goal.
    #[test]
    fn a_chiefs_brief_names_the_spares_his_neighbour_would_give() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let mut plan = linked_plan(vec![
            kit_book(1, 6.0, 6.0, 8.0, true, &cfg),
            kit_book(2, 12.0, 6.0, 8.0, true, &cfg),
        ]);
        let briefs = one_pass(&mut plan, &cfg);
        let brief = &briefs[&BandId(1)];
        assert_eq!(brief.spares[SPEARS], 4);
        assert_eq!(brief.hands[SPEARS], 6);
        assert_eq!(brief.keep[SPEARS], 6);
        assert_eq!(brief.kit_goals[SPEARS], 8);
        assert!(
            !briefs[&BandId(2)].spares.contains_key(SPEARS),
            "nobody has spares for the giver"
        );
    }

    /// **The stock ask is filled, and a neighbour's spares then read what is left** (test 2, next pass):
    /// short 4 with the bench output counted, the chief still asks `want_stock` 4 and is given them.
    #[test]
    fn the_stock_ask_is_filled_from_a_neighbours_spares_before_the_bench_makes_them() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let mut plan = linked_plan(vec![
            kit_book(1, 2.0, 6.0, 8.0, true, &cfg),
            kit_book(2, 14.0, 6.0, 8.0, true, &cfg),
        ]);
        // His bench started 4: the look-ahead counts them, so he is not short - but his stock ask is.
        plan.books[0].goods.get_mut(SPEARS).unwrap().short = 0;
        plan.books[0].stock_asks.insert(SPEARS.to_string(), 4);
        let briefs = one_pass(&mut plan, &cfg);
        assert_eq!(plan.delivered[&(BandId(1), SPEARS.to_string())], 4);
        assert_eq!(plan.books[0].stock(SPEARS), 6.0);
        assert_eq!(
            briefs[&BandId(1)].spares[SPEARS],
            2,
            "what the giver still has beyond its goal"
        );
    }

    /// **A giver that cannot deliver means no spares** (test 3): no carry left, the ask is not filled,
    /// the brief names no spare and the bench makes them next turn - no deadlock.
    #[test]
    fn an_unfilled_stock_ask_withdraws_the_spares() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let mut plan = linked_plan(vec![
            kit_book(1, 2.0, 6.0, 8.0, true, &cfg),
            kit_book(2, 14.0, 6.0, 8.0, true, &cfg),
        ]);
        plan.books[1].carry_left = 0.0;
        let briefs = one_pass(&mut plan, &cfg);
        assert!(
            plan.delivered.is_empty(),
            "liveness: nothing could be carried"
        );
        assert!(
            briefs
                .get(&BandId(1))
                .is_none_or(|brief| !brief.spares.contains_key(SPEARS)),
            "no spare is promised that did not come"
        );
        assert_eq!(
            briefs[&BandId(1)].hands[SPEARS],
            6,
            "the hands are still told"
        );
    }

    /// **A half-built tile improvement owes only the rest of its pile** (the road's shape): the pile a
    /// declaration reads falls as the improvement's position climbs.
    #[test]
    fn a_part_built_tile_improvement_commits_only_the_rest_of_its_pile() {
        use crate::components::{BuildDeclaration, BuildJob, BuildSource};
        let ladder = crate::intensification::LadderConfig::builtin();
        let (branch, rung) = ladder
            .branches_of(crate::intensification::SourceKind::Tile)
            .find_map(|branch| {
                ladder
                    .rungs_of(branch)
                    .into_iter()
                    .find(|rung| rung.build_materials().next().is_some())
                    .map(|rung| (branch, rung.rung_id()))
            })
            .expect("a tile rung asks for materials");
        let tile = UVec2::new(3, 3);
        let allocation = LaborAllocation {
            builds: vec![BuildDeclaration {
                source: BuildSource::Tile { tile, branch },
                declared: BuildJob::Climb(rung),
            }],
            ..LaborAllocation::default()
        };
        let forage = crate::forage::ForageRegistry::default();
        let herds = crate::fauna::HerdRegistry::default();
        let roads = crate::routes::RoadRegistry::default();
        let deposits = crate::extraction::DepositRegistry::default();
        let mut improvements = crate::tile_improvement::TileImprovementRegistry::default();
        improvements.place_owned(tile, branch, FactionId(0), None, &ladder);
        let piles = |improvements: &crate::tile_improvement::TileImprovementRegistry| {
            crate::craft_suggestions::declared_build_piles(
                &allocation,
                &forage,
                &herds,
                &roads,
                improvements,
                &deposits,
                &ladder,
            )
        };
        let whole = piles(&improvements);
        assert!(
            !whole.is_empty(),
            "liveness: the unstarted build owes a pile"
        );
        let (base, width) = crate::tile_improvement::tile_rung_span(rung, &ladder);
        improvements
            .get_mut(tile, branch)
            .expect("placed")
            .set_position(base + width * 0.5, &ladder);
        let half = piles(&improvements);
        for (material, whole_pile) in &whole {
            let rest = half.get(material).copied().unwrap_or(0.0);
            assert!(
                rest < *whole_pile && rest > 0.0,
                "{material}: half built owes {rest} of {whole_pile}"
            );
        }
    }

    /// **A maker gives down to what it keeps for its own hands**, ignoring its own spare goal, for the units it was making
    /// for the asker last pass (part F): at its hands, with a goal of 8 it gives nothing - until it was making them.
    #[test]
    fn a_maker_delivers_what_it_made_for_the_asker_down_to_its_hands() {
        let cfg = LogisticsConfig::builtin().as_ref().clone();
        let run = |making: bool| {
            let mut plan = linked_plan(vec![
                kit_book(1, 0.0, 6.0, 8.0, true, &cfg),
                kit_book(2, 8.0, 6.0, 8.0, true, &cfg),
            ]);
            if making {
                plan.making
                    .insert((BandId(2), BandId(1), SPEARS.to_string()), (2, 6));
            }
            plan.books[0].stock_asks.insert(SPEARS.to_string(), 2);
            one_pass(&mut plan, &cfg);
            plan.delivered
                .get(&(BandId(1), SPEARS.to_string()))
                .copied()
                .unwrap_or(0)
        };
        assert_eq!(
            run(false),
            0,
            "liveness: with no request the goal holds the giver"
        );
        assert_eq!(run(true), 2, "the two it made go, leaving its six hands");
    }

    /// **A request still asked holds a hand of its maker; one that has ended holds none** (fix 4).
    #[test]
    fn only_requests_still_asked_hold_a_hand() {
        let request = |band: u64| crate::logistics::MakeRequest {
            for_band: BandId(band),
            item: SPEARS.to_string(),
            units: 1,
            people_without: 1.0,
            purpose: crate::logistics_config::Purpose::WorkGear,
            accepted: true,
        };
        let brief = crate::logistics::BenchBrief {
            make_for: vec![request(3), request(4)],
            ..Default::default()
        };
        let previous = BTreeMap::from([(BandId(1), brief)]);
        let spoken = hands_spoken_for(&previous, |_, r| r.for_band == BandId(3));
        assert_eq!(spoken, BTreeMap::from([(BandId(1), 1)]));
        assert!(hands_spoken_for(&previous, |_, _| false).is_empty());
    }
}
