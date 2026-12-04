//! **The chief's FOOD listing is dog-piled too: a forage patch is complete with its harvesters AND the
//! crafters making the gear they lack, a build site holds the full harvest crew the land gives, and a
//! bench order for row gear never makes him retire a patch he works**
//! (`.claude/rules/core_sim/work-party.md` -> "The food and fodder orders (#860)": "A forageable site with a
//! build is one site", "The chief lists only as many sources as his hands cover").
//!
//! The town scenario with every offer approved before each End Turn (`chief_builds_dog_pile.rs`'s way),
//! read off the world after every turn: the chief's rows off `LaborAllocation`, the bench off
//! `BandBench`, the offers off the proposal book.

use bevy::prelude::{App, Entity};
use core_sim::chief_proposals::ChiefProposalBook;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandBench, BandId, BuildJob, EquipmentConfigHandle, FactionId,
    LaborAllocation, LaborTarget, RecipesConfigHandle,
};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: FactionId = FactionId(0);
/// The turns the town is run for.
const TURNS: u32 = 10;
/// The most approval rounds tried before a turn; every band runs out of offers or hands long before.
/// How many times the scripted brain sends `approve_proposal` for one band before it readies.
const APPROVALS_PER_BAND_PER_TURN: u32 = 30;
/// The first turn the properties are held to: the approvals' own turn and the turn after settle the
/// walks, the claims and the first orders.
const HELD_FROM_TURN: u32 = 3;
/// The order kind the chief's food rows are listed under.
const FOOD_ORDER: &str = "food";
/// The gear the source rows are armed with: an order making one is row gear.
const ROW_GEAR: [&str; 5] = ["baskets", "spears", "traps", "sled", "clubs"];
/// The gear a forager is armed with.
const BASKETS: &str = "baskets";
/// The gear a farm build's builders lack.
const HOES: &str = "hoes";
/// The consecutive turns a band may hold idle hands with no offer, behind a gate that is not really
/// closed, before the wait is called stuck: the turn the hands are dealt and the turn after it reads them.
const STUCK_TURNS: u32 = 3;
/// The idle hands below which a band is not "holding idle hands": a hand or two between rows.
const IDLE_NOTICE: u32 = 2;

fn frame_of(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("frame")
}

fn band_entity(app: &mut App, band: BandId) -> Entity {
    app.world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
        .expect("band exists")
}

/// Approve `band`'s standing offer the way the server does; whether one was accepted.
fn approve(app: &mut App, band: BandId) -> bool {
    let Ok(approval) = core_sim::chief_proposals::prepare_approval(&mut app.world, PLAYER, band)
    else {
        return false;
    };
    let declared = approval.source_build().is_some();
    if let Some((target, dest)) = approval.source_build() {
        let (target, dest) = (target.clone(), dest);
        let queued = core_sim::labor_commands::queue_build_on_working_bands(
            &mut app.world,
            PLAYER,
            &target,
            BuildJob::Climb(dest),
        );
        if queued == 0 {
            return false;
        }
    }
    if core_sim::chief_proposals::commit_approval(&mut app.world, PLAYER, band, &approval, declared)
        .is_err()
    {
        return false;
    }
    let entity = band_entity(app, band);
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    true
}

/// One band after one turn.
#[derive(Debug, Clone, Default)]
struct BandTurn {
    name: String,
    approved: u32,
    /// Idle hands on the published frame, and the hands walking home from a retired or cut far row.
    idle: u32,
    homeward: u32,
    /// The chief's food rows and the heads on them.
    food_rows: u32,
    food_heads: u32,
    /// The heads the chief's forage rows' reach crews aim at (what the kit step sizes the gear from).
    forage_reach: u32,
    /// Per build site: (key, the crew the food order wants, the heads the row holds).
    sites: Vec<(String, u32, u32)>,
    /// The basket order's claim: the crew the kit step sized it to, the crew it holds.
    basket_wanted: u32,
    basket_crew: u32,
    /// Baskets the band owns.
    baskets_owned: u32,
    /// The crafters one basket costs and the people one basket arms.
    crafters_per_basket: u32,
    people_per_basket: u32,
    /// Idle turns the proposal book counts, whether an offer stands, and whether the chief waits on a build.
    idle_turns: u32,
    offer_standing: bool,
    short_of_builders: bool,
    /// Whether the chief's hand count reads every hand spoken for.
    spoken_for: bool,
    /// Declared builds that can take builders (a cap, no refusing gate, not pulled off for food) and hold
    /// fewer than their cap, and the build's (builders, cap) pairs.
    short_builds: Vec<(u32, u32)>,
    /// The heads the chief's food rows hold past their hold crews.
    refill_heads: u32,
    /// The crafters a row-gear order holds past its opener.
    row_gear_crafters: u32,
    /// The published frame's two counts: builds holding fewer builders than their cap, and builds holding none.
    short_all: u32,
    unstarted: u32,
    /// Builds declared, builders on them, kitted builders, and the walkers.
    builds: u32,
    builders: u32,
    kitted_builders: u32,
    walkers: u32,
    /// Builders on builds whose builders lack hoes (a hoes line in the build's gear table), the hoes the band
    /// owns, and the crafters on the hoe order(s) with the crew the kit step sized them to.
    hoe_builders: u32,
    hoes_owned: u32,
    hoe_crew: u32,
    hoe_wanted: u32,
    hoe_cap: u32,
    crafters_per_hoe: u32,
    /// Some declared build waits on the crafters of its tools (the fill gate holds the builds behind it).
    tool_wait: bool,
    /// The food-first guard pulled builders off some build (the band would have gone hungry).
    fed_first: bool,
    /// The hands the band could deal (working-age people less the walkers) when the approvals were made, and after the turn.
    pool_at_approval: u32,
    pool_at_turn: u32,
    /// The hands the commitment deal holds for the band's jobs on the turn's final allocation (the one function that
    /// prices them), and the hands those jobs field there, counted from the allocation alone: the chief's food rows'
    /// heads past their keepers, the chief builds' builders, and the crew of every bench order making gear.
    reserved_heads: u32,
    reserved_crafters: u32,
    fielded_heads: u32,
    fielded_crafters: u32,
}

struct Run {
    turns: Vec<Vec<BandTurn>>,
}

/// The hands the band can deal a job: its working-age people less the hands walking home from a party the turn cut loose.
fn dealable_hands(app: &mut bevy::prelude::App, band: BandId) -> u32 {
    let entity = band_entity(app, band);
    let working = core_sim::available_workers(
        app.world
            .get::<core_sim::PopulationCohort>(entity)
            .unwrap()
            .working,
    );
    let walking = app
        .world
        .get::<LaborAllocation>(entity)
        .map_or(0, LaborAllocation::walking_home);
    working.saturating_sub(walking)
}

fn run_town(strip_baskets: bool) -> Run {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    if strip_baskets {
        let mut kits = app.world.query::<&mut core_sim::BandEquipment>();
        for mut kit in kits.iter_mut(&mut app.world) {
            let held = kit.count_of(BASKETS);
            kit.take_units(BASKETS, held);
        }
    }
    let mut run = Run { turns: Vec::new() };
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    for _ in 1..=TURNS {
        let mut ids: Vec<BandId> = frame_of(&mut app)
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER.0 && !c.is_expedition)
            .map(|c| BandId(c.band_id))
            .collect();
        ids.sort();
        let mut approved = vec![0u32; ids.len()];
        // The live replay's pattern: the scripted brain sends `approve_proposal` `APPROVALS_PER_BAND_PER_TURN`
        // times for each band in turn (a refused one changes nothing), then readies.
        for (at, id) in ids.iter().enumerate() {
            for _ in 0..APPROVALS_PER_BAND_PER_TURN {
                if approve(&mut app, *id) {
                    approved[at] += 1;
                }
            }
        }
        let pools_at_approval: Vec<u32> =
            ids.iter().map(|id| dealable_hands(&mut app, *id)).collect();
        run_turn(&mut app);
        let pools_at_turn: Vec<u32> = ids.iter().map(|id| dealable_hands(&mut app, *id)).collect();
        let frame = frame_of(&mut app);
        let recipes = app.world.resource::<RecipesConfigHandle>().get();
        let equipment = app.world.resource::<EquipmentConfigHandle>().get();
        let crafters_per_basket = recipes
            .recipes()
            .find(|(_, recipe)| recipe.output_equipment_id() == Some(BASKETS))
            .map_or(0, |(_, recipe)| recipe.crafters_per_item);
        let crafters_per_hoe = recipes
            .recipes()
            .find(|(_, recipe)| recipe.output_equipment_id() == Some(HOES))
            .map_or(0, |(_, recipe)| recipe.crafters_per_item);
        let people_per_basket = equipment
            .item(BASKETS)
            .map_or(1, |item| item.workers_per_unit);
        let mut row = Vec::new();
        for (at, id) in ids.iter().enumerate() {
            let entity = band_entity(&mut app, *id);
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            let bench = app.world.get::<BandBench>(entity).unwrap();
            let published = frame
                .populations
                .iter()
                .find(|c| c.band_id == id.0)
                .expect("published");
            let chief_rows: Vec<_> = allocation
                .assignments
                .iter()
                .filter(|row| {
                    core_sim::keep_on_hand::source_key(&row.target).is_some_and(|key| {
                        allocation.order_rows.get(&key).map(String::as_str) == Some(FOOD_ORDER)
                    })
                })
                .collect();
            let sites = allocation
                .keep_build_sites
                .iter()
                .map(|(key, wanted)| {
                    let held = allocation
                        .assignments
                        .iter()
                        .find(|row| {
                            core_sim::keep_on_hand::source_key(&row.target).as_deref()
                                == Some(key.as_str())
                        })
                        .map_or(0, |row| row.staffing.total());
                    (key.clone(), *wanted, held)
                })
                .collect();
            let baskets: Vec<_> = bench
                .orders
                .iter()
                .filter(|order| {
                    recipes
                        .recipe(&order.recipe_id)
                        .and_then(|recipe| recipe.output_equipment_id())
                        == Some(BASKETS)
                })
                .collect();
            // The dog-pile is the chief's: a build the player declared keeps the partial staffing it always had.
            let short_builds: Vec<(u32, u32)> = allocation
                .build_crews
                .iter()
                .filter(|(source, _)| {
                    allocation
                        .chief_builds
                        .contains(&core_sim::staffing::commit_key_of_build(source))
                })
                .filter(|(source, crew)| {
                    let blocked = match source {
                        core_sim::BuildSource::Patch(tile) => frame
                            .forage_patches
                            .iter()
                            .find(|p| p.x == tile.x && p.y == tile.y)
                            .is_some_and(|p| !p.build_blocked_reason.is_empty()),
                        _ => false,
                    };
                    crew.cap > 0 && crew.total() < crew.cap && !blocked && !crew.fed_first
                })
                .map(|(_, crew)| (crew.total(), crew.cap))
                .collect();
            let refill_heads: u32 = chief_rows
                .iter()
                .map(|r| r.staffing.total().saturating_sub(r.staffing.hold_crew))
                .sum();
            let row_gear_crafters: u32 = bench
                .orders
                .iter()
                .filter(|order| {
                    recipes
                        .recipe(&order.recipe_id)
                        .and_then(|recipe| recipe.output_equipment_id())
                        .is_some_and(|item| ROW_GEAR.contains(&item))
                })
                .map(|order| {
                    order
                        .crew
                        .total()
                        .min(order.crew_kit_wanted)
                        .saturating_sub(1)
                })
                .sum();
            let hoe_orders: Vec<_> = bench
                .orders
                .iter()
                .filter(|order| {
                    recipes
                        .recipe(&order.recipe_id)
                        .and_then(|recipe| recipe.output_equipment_id())
                        == Some(HOES)
                })
                .collect();
            let reserved = core_sim::staffing::chief_jobs_reserved(&app.world, entity)
                .expect("the band has an allocation");
            let fielded_heads: u32 = chief_rows
                .iter()
                .map(|r| r.staffing.total().saturating_sub(r.staffing.keepers))
                .sum::<u32>()
                + allocation
                    .build_crews
                    .iter()
                    .filter(|(source, _)| {
                        allocation
                            .chief_builds
                            .contains(&core_sim::staffing::commit_key_of_build(source))
                    })
                    .map(|(_, crew)| crew.total())
                    .sum::<u32>();
            let fielded_crafters: u32 = bench
                .orders
                .iter()
                .filter(|order| {
                    recipes
                        .recipe(&order.recipe_id)
                        .and_then(|recipe| recipe.output_equipment_id())
                        .is_some_and(|item| ROW_GEAR.contains(&item) || item == HOES)
                })
                .map(|order| order.crew.total())
                .sum();
            let book = app.world.resource::<ChiefProposalBook>();
            let proposals = book.bands.get(id);
            row.push(BandTurn {
                reserved_heads: reserved.heads,
                reserved_crafters: reserved.crafters,
                fielded_heads,
                fielded_crafters,
                pool_at_approval: pools_at_approval[at],
                pool_at_turn: pools_at_turn[at],
                name: published.name.clone(),
                approved: approved[at],
                idle: published.idle_workers,
                homeward: published.homeward_workers,
                food_rows: chief_rows.len() as u32,
                food_heads: chief_rows.iter().map(|r| r.staffing.total()).sum(),
                forage_reach: chief_rows
                    .iter()
                    .filter(|r| matches!(r.target, LaborTarget::Forage { .. }))
                    .map(|r| r.staffing.reach_crew)
                    .sum(),
                sites,
                basket_wanted: baskets.iter().map(|o| o.crew_kit_wanted).sum(),
                basket_crew: baskets.iter().map(|o| o.crew.total()).sum(),
                baskets_owned: published
                    .equipment_batches
                    .iter()
                    .filter(|batch| batch.item_id == BASKETS)
                    .map(|batch| batch.count)
                    .sum(),
                crafters_per_basket,
                people_per_basket,
                idle_turns: proposals.map_or(0, |p| p.idle_turns),
                offer_standing: proposals.is_some_and(|p| p.current.is_some()),
                short_of_builders: core_sim::staffing::band_has_a_build_short_of_builders(
                    &app.world, entity,
                ),
                spoken_for: core_sim::staffing::band_hands_are_spoken_for(&app.world, entity),
                short_builds,
                refill_heads,
                row_gear_crafters,
                fed_first: allocation
                    .build_crews
                    .iter()
                    .any(|(_, crew)| crew.fed_first),
                short_all: allocation
                    .build_crews
                    .iter()
                    .filter(|(_, c)| c.total() < c.cap)
                    .count() as u32,
                unstarted: allocation
                    .build_crews
                    .iter()
                    .filter(|(_, c)| c.total() == 0)
                    .count() as u32,
                builds: allocation.build_crews.len() as u32,
                builders: allocation.build_crews.iter().map(|(_, c)| c.total()).sum(),
                kitted_builders: allocation.build_crews.iter().map(|(_, c)| c.kitted).sum(),
                walkers: published.homeward_workers,
                hoe_builders: allocation
                    .build_crews
                    .iter()
                    .filter(|(source, _)| {
                        allocation
                            .last_build_toe
                            .iter()
                            .any(|line| line.source == *source && line.item == HOES)
                    })
                    .map(|(_, c)| c.total())
                    .sum(),
                hoes_owned: published
                    .equipment_batches
                    .iter()
                    .filter(|batch| batch.item_id == HOES)
                    .map(|batch| batch.count)
                    .sum(),
                hoe_crew: hoe_orders.iter().map(|o| o.crew.total()).sum(),
                hoe_wanted: hoe_orders.iter().map(|o| o.crew_kit_wanted).sum(),
                hoe_cap: hoe_orders.iter().map(|o| o.crew_cap).sum(),
                crafters_per_hoe,
                tool_wait: allocation
                    .build_crews
                    .iter()
                    .any(|(_, crew)| crew.tool_crafters_short),
            });
        }
        run.turns.push(row);
    }
    run
}

fn report(run: &Run) {
    for (index, turn) in run.turns.iter().enumerate() {
        for state in turn {
            eprintln!(
                "turn {:>2} {:<10} approved {:>2} idle {:>3} home {:>3} food_rows {:>2}/{:>3} reach {:>3} sites {:?} baskets order {:>3}/{:>3} owned {:>3} idle_turns {} offer {} short {} spoken_for {}",
                index + 1,
                state.name,
                state.approved,
                state.idle,
                state.homeward,
                state.food_rows,
                state.food_heads,
                state.forage_reach,
                state.sites,
                state.basket_crew,
                state.basket_wanted,
                state.baskets_owned,
                state.idle_turns,
                state.offer_standing,
                state.short_of_builders,
                state.spoken_for
            );
            eprintln!(
                "BUILD turn {:>2} {:<10} approved {:>2} builds {:>2} short {:>2} unstarted {:>2} builders {:>3} kitted {:>3} idle {:>3} hoe_crew {:>3}/{:>3} (kit wanted {:>3}) hoes {:>3} walkers {:>3}",
                index + 1,
                state.name,
                state.approved,
                state.builds,
                state.short_all,
                state.unstarted,
                state.builders,
                state.kitted_builders,
                state.idle,
                state.hoe_crew,
                state.hoe_cap,
                state.hoe_wanted,
                state.hoes_owned,
                state.walkers
            );
        }
    }
}

/// The two runs every property is held over: the town as it ships, and with every band's baskets taken off
/// its shelf (every forager lacks one, so the bench must make them).
fn runs() -> &'static [(&'static str, Run)] {
    static RUNS: std::sync::OnceLock<Vec<(&'static str, Run)>> = std::sync::OnceLock::new();
    RUNS.get_or_init(|| {
        let runs = vec![("shipped", run_town(false)), ("no baskets", run_town(true))];
        for (name, run) in &runs {
            eprintln!("== {name}");
            report(run);
        }
        runs
    })
}

/// **A BUILD SITE'S CHIEF FOOD ROW HOLDS THE FULL CREW THE FOOD ORDER WANTS THERE** (`keep_build_sites`,
/// capped at the crew the deal can seat): on every turn from the third where the band holds idle hands,
/// no site's row holds fewer heads than the figure the proposal gate waits on.
#[test]
fn a_build_sites_food_row_holds_the_crew_the_chief_waits_for() {
    let mut sites_seen = 0;
    let mut short = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                for (key, wanted, held) in &state.sites {
                    sites_seen += 1;
                    if state.idle > 0 && held < wanted {
                        short.push(format!(
                            "{name}: turn {} {}: {key} holds {held} of the {wanted} the chief waits for with {} idle",
                            index + 1,
                            state.name,
                            state.idle
                        ));
                    }
                }
            }
        }
    }
    assert!(
        sites_seen > 0,
        "**LIVENESS**: some band-turn had a build site on a forageable patch"
    );
    assert!(short.is_empty(), "{short:#?}");
}

/// **A CHIEF NEVER WAITS FOR A CREW THE DEAL CANNOT GIVE**: no band holds idle hands for
/// [`STUCK_TURNS`] consecutive turns with no offer standing while a build reads short of its builders or
/// its site's harvest crew, nor while every gate is open (no build short, hands not spoken for) and an
/// offer is made on some later turn (so candidates did exist). The offers are live after turn 2.
#[test]
fn idle_hands_never_wait_forever_behind_a_build_that_reads_short() {
    let mut stuck = Vec::new();
    let mut late_offers = 0;
    for (name, run) in runs() {
        let mut streak: Vec<u32> = vec![0; run.turns[0].len()];
        for (index, turn) in run.turns.iter().enumerate() {
            for (at, state) in turn.iter().enumerate() {
                if index + 1 > 2 {
                    late_offers += state.approved;
                }
                let offered_later = run.turns[index + 1..]
                    .iter()
                    .any(|later| later[at].approved > 0 || later[at].offer_standing);
                let waiting = index + 1 >= HELD_FROM_TURN as usize
                    && state.idle >= IDLE_NOTICE
                    && !state.offer_standing
                    && (state.short_of_builders || (!state.spoken_for && offered_later));
                streak[at] = if waiting { streak[at] + 1 } else { 0 };
                if streak[at] >= STUCK_TURNS {
                    stuck.push(format!(
                        "{name}: turn {} {}: {} idle, no offer for {} turns (short {}, spoken for {}, offers later {offered_later})",
                        index + 1,
                        state.name,
                        state.idle,
                        streak[at],
                        state.short_of_builders,
                        state.spoken_for
                    ));
                }
            }
        }
    }
    assert!(
        late_offers > 0,
        "**LIVENESS**: offers are made after turn 2"
    );
    assert!(stuck.is_empty(), "{stuck:#?}");
}

/// **THE BASKET ORDER IS SIZED TO THE PATCHES LISTED**: the crew the kit step sized it to never exceeds
/// the crafters of the baskets the listed forage rows' reach crews need, and baskets get made.
#[test]
fn the_basket_order_is_sized_to_the_patches_listed_and_baskets_get_made() {
    let mut sized = 0;
    let mut over = Vec::new();
    let mut made = false;
    for (name, run) in runs() {
        let turns = &run.turns;
        for (index, turn) in turns.iter().enumerate().skip(HELD_FROM_TURN as usize - 1) {
            for state in turn {
                if state.basket_wanted == 0 {
                    continue;
                }
                sized += 1;
                let bound = state.crafters_per_basket
                    * state.forage_reach.div_ceil(state.people_per_basket.max(1));
                if state.basket_wanted > bound {
                    over.push(format!(
                        "{name}: turn {} {}: the basket order is sized to {} crafters, the {} listed foragers need {bound}",
                        index + 1,
                        state.name,
                        state.basket_wanted,
                        state.forage_reach
                    ));
                }
            }
        }
        let first = &turns[0];
        let last = &turns[turns.len() - 1];
        made |= last
            .iter()
            .zip(first)
            .any(|(last, first)| last.baskets_owned > first.baskets_owned);
    }
    assert!(sized > 0, "**LIVENESS**: some band had a basket order");
    assert!(over.is_empty(), "{over:#?}");
    assert!(made, "**LIVENESS**: baskets were made");
}

/// **A CHIEF JOB IS DEALT BEFORE THE FREE HANDS**: no band's chief build that can progress holds fewer builders than its
/// cap while the band's food order holds refill heads (past the hold crews) or a row-gear order holds crafters: refill
/// and row gear take only the hands the jobs leave free (the food-first guard, which sets `fed_first`, is the one
/// exception). The bound is 0.
#[test]
fn a_build_under_cap_never_sits_beside_food_refill_or_row_gear_crafters() {
    let mut measured = 0;
    let mut violations = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                measured += usize::from(
                    state.builds > 0 && (state.refill_heads > 0 || state.row_gear_crafters > 0),
                );
                if !state.short_builds.is_empty()
                    && !state.tool_wait
                    && !state.fed_first
                    && (state.refill_heads > 0 || state.row_gear_crafters > 0)
                {
                    violations.push(format!(
                        "{name}: turn {} {}: builds {:?} under cap beside {} refill heads and {} row-gear crafters",
                        index + 1,
                        state.name,
                        state.short_builds,
                        state.refill_heads,
                        state.row_gear_crafters
                    ));
                }
            }
        }
    }
    eprintln!("band-turns with builds beside refill or row gear {measured}");
    assert!(
        measured > 0,
        "**LIVENESS**: some band-turn held builds beside refill heads or row-gear crafters"
    );
    assert!(
        violations.is_empty(),
        "{} band-turns: {violations:#?}",
        violations.len()
    );
}

/// **THE HOE ORDER IS CREWED FOR EVERY BUILD THAT HOLDS BUILDERS**: on every turn from the third, the
/// crafters on the band's hoe order(s) are at least the crafters for the hoes the builders of the builds
/// that need hoes still lack (their builders less the hoes the band owns), at the recipe's crafters per
/// hoe. A build is admitted only once the crafters for its own gear and every build's before it are seated.
#[test]
fn the_hoe_order_holds_the_crafters_for_every_build_that_holds_builders() {
    let mut measured = 0;
    let mut short = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                let lacking = state.hoe_builders.saturating_sub(state.hoes_owned);
                if lacking == 0 {
                    continue;
                }
                measured += 1;
                // An order the materials limit can seat no more than its cap.
                let needed = (lacking * state.crafters_per_hoe).min(state.hoe_cap);
                if state.hoe_crew < needed {
                    short.push(format!(
                        "{name}: turn {} {}: {} builders on hoe builds, {} hoes owned: the order holds {} crafters of the {needed} their lack takes",
                        index + 1,
                        state.name,
                        state.hoe_builders,
                        state.hoes_owned,
                        state.hoe_crew
                    ));
                }
            }
        }
    }
    assert!(
        measured > 0,
        "**LIVENESS**: some band held builders lacking hoes"
    );
    assert!(short.is_empty(), "{short:#?}");
}

/// The walkers per band-turn the town may hold once the bands have settled (from [`WALKERS_SETTLED_TURN`]):
/// measured 13 at the worst (no-baskets run, Duskmere, turn 6); the tree before the listing change peaked at 27-30 (Rushford, live replay).
const MAX_WALKERS_WHEN_SETTLED: u32 = 13;
/// The first turn walkers are held to the bound.
const WALKERS_SETTLED_TURN: usize = 6;

/// **A POSTED PARTY IS NOT CUT FOR NO REASON**: once the band has settled, the hands walking home from a
/// retired or cut far row stay under a small bound on every band-turn, in both runs.
#[test]
fn walkers_stay_under_a_small_bound_once_the_bands_have_settled() {
    let mut worst = 0;
    let mut over = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run.turns.iter().enumerate().skip(WALKERS_SETTLED_TURN - 1) {
            for state in turn {
                worst = worst.max(state.walkers);
                if state.walkers > MAX_WALKERS_WHEN_SETTLED {
                    over.push(format!(
                        "{name}: turn {} {}: {} hands walking home",
                        index + 1,
                        state.name,
                        state.walkers
                    ));
                }
            }
        }
    }
    eprintln!("worst walkers once settled: {worst}");
    assert!(worst > 0, "**LIVENESS**: some band had hands walking home");
    assert!(over.is_empty(), "{over:#?}");
}

/// **A HOE ORDER IS NEVER UNDER ITS SIZED CREW WHILE A BUILD THAT WAITS ON IT HOLDS BUILDERS**: build k holds
/// builders only once the order holds the crafters for the cumulative lack of builds 1..k, so a crew held
/// below the crew the kit step sized (`crew_kit_wanted`) beside builders on a hoe build means the builds were
/// dealt builders the order could not back.
#[test]
fn a_hoe_order_is_never_under_its_sized_crew_while_its_builds_hold_builders() {
    let mut under = Vec::new();
    let mut measured = 0;
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                if state.hoe_wanted == 0 || state.hoe_builders == 0 {
                    continue;
                }
                measured += 1;
                // An order the materials limit can seat no more than its cap.
                let sized = state.hoe_wanted.min(state.hoe_cap);
                if state.hoe_crew < sized {
                    under.push(format!(
                        "{name}: turn {} {}: the hoe order holds {} of the {sized} it was sized to beside {} builders on hoe builds",
                        index + 1,
                        state.name,
                        state.hoe_crew,
                        state.hoe_builders
                    ));
                }
            }
        }
    }
    assert!(
        measured > 0,
        "**LIVENESS**: some band held a hoe order beside hoe builders"
    );
    assert!(under.is_empty(), "{} band-turns: {under:#?}", under.len());
}

/// **WHAT THE PUBLISHED STATE CANNOT SAY**: a build short of builders with no idle hand reads the same whether it
/// waits legitimately behind the fill gate (the build before it lacks its tool crafters: `tool_crafters_short`) or the
/// deal starved it. This test separates the two with the sim's own `tool_crafters_short` flag and counts only the
/// starved ones. A chief build is paused whole only when the band's dealable hands shrank, and a lost hand pauses at most
/// one build, so the starved band-turns are 0.
#[test]
fn a_build_that_can_progress_is_not_short_of_builders_while_no_gate_holds_it() {
    let mut starved = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                // A job pauses whole only when the hands the band could deal shrank past what it expected, and one
                // lost hand pauses at most one build.
                let lost = state.pool_at_approval.saturating_sub(state.pool_at_turn) as usize;
                if state.idle == 0 && state.short_builds.len() > lost && !state.tool_wait {
                    starved.push(format!(
                        "{name}: turn {} {}: builds (builders, cap) {:?}",
                        index + 1,
                        state.name,
                        state.short_builds
                    ));
                }
            }
        }
    }
    eprintln!("STARVED {}", starved.len());
    assert!(
        starved.is_empty(),
        "{} band-turns: {starved:#?}",
        starved.len()
    );
}

/// The hands a band's reservation may exceed its fielding by: the keeping's fractions ride in the heads of a row
/// and are rounded once per row, so a row or build may seat a head fewer than its owed crew.
const KEEPER_FRACTION_SLACK_PER_JOB: u32 = 1;

/// **WHAT THE DEAL RESERVES FOR THE CHIEF'S JOBS IS WHAT THE TURN FIELDS**: on every band-turn from the third, in both
/// runs, the hands reserved for the chief's jobs (heads and gear crafters, from the one function that prices them) are
/// fielded by the final allocation - the food rows' heads, the builds' builders and the crafters on the gear orders - less
/// at most one hand per job for the keeping's fractions. A reserved hand that is not fielded sits idle behind a gate that
/// reads it spoken for.
#[test]
fn the_hands_reserved_for_the_chiefs_jobs_are_the_hands_the_turn_fields() {
    let mut measured = 0;
    let mut short = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                let reserved = state.reserved_heads + state.reserved_crafters;
                let fielded = state.fielded_heads + state.fielded_crafters;
                measured += usize::from(reserved > 0);
                let jobs = state.food_rows + state.builds;
                eprintln!(
                    "RESERVED {name} t{} {} reserved {}+{} fielded {}+{} idle {}",
                    index + 1,
                    state.name,
                    state.reserved_heads,
                    state.reserved_crafters,
                    state.fielded_heads,
                    state.fielded_crafters,
                    state.idle
                );
                if reserved > fielded + KEEPER_FRACTION_SLACK_PER_JOB * jobs {
                    short.push(format!(
                        "{name}: turn {} {}: reserved {} heads + {} crafters, fielded {} + {}",
                        index + 1,
                        state.name,
                        state.reserved_heads,
                        state.reserved_crafters,
                        state.fielded_heads,
                        state.fielded_crafters
                    ));
                }
            }
        }
    }
    assert!(
        measured > 0,
        "**LIVENESS**: some band reserved hands for jobs"
    );
    assert!(short.is_empty(), "{} band-turns: {short:#?}", short.len());
}

/// The idle hands a band may hold once settled, and the turns running it may hold more.
const MAX_IDLE_HANDS: u32 = 18;
const MAX_IDLE_TURNS_RUNNING: u32 = 2;

/// **NO BAND SITS ON IDLE HANDS**: from the third turn, in both runs, a band holds more than [`MAX_IDLE_HANDS`] idle
/// hands for no more than [`MAX_IDLE_TURNS_RUNNING`] turns running.
#[test]
fn no_band_holds_a_crowd_of_idle_hands_for_long() {
    let mut stuck = Vec::new();
    let mut worst = 0;
    for (name, run) in runs() {
        let bands = run.turns[0].len();
        for at in 0..bands {
            let mut running = 0;
            for (index, turn) in run
                .turns
                .iter()
                .enumerate()
                .skip(HELD_FROM_TURN as usize - 1)
            {
                let state = &turn[at];
                worst = worst.max(state.idle);
                running = if state.idle > MAX_IDLE_HANDS {
                    running + 1
                } else {
                    0
                };
                if running > MAX_IDLE_TURNS_RUNNING {
                    stuck.push(format!(
                        "{name}: turn {} {}: {} idle hands, {running} turns running",
                        index + 1,
                        state.name,
                        state.idle
                    ));
                }
            }
        }
    }
    eprintln!("worst idle: {worst}");
    assert!(stuck.is_empty(), "{stuck:#?}");
}
