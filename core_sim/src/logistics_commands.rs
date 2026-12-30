//! **THE PLAYER'S LOGISTICS VERBS** (#1075): `supply_move`, `supply_fill`, `supply_not_now`
//! and `band_goal`. Each is a function on the `World` returning `Err(reason)`
//! — the server's handler writes the reason to the event feed, a test reads it. The moves are only
//! *queued* here; [`crate::logistics_pass::advance_logistics`] carries them in the turn.

use std::collections::BTreeMap;

use bevy::prelude::*;

use crate::{
    components::{BandId, LaborAllocation, PopulationCohort, ResidentBand, FODDER, FOOD},
    logistics::{giveable, GoodFigures, LogisticsState, QueuedKind, QueuedMove, Snooze, Urgency},
    logistics_config::LogisticsConfigHandle,
    logistics_pass::{
        band_goods, order_kind, pack_fit, queued_figures, unit_load, world_hands, BandFacts,
        FigureConfigs,
    },
    orders::FactionId,
    resources::SimulationTick,
    supply::SupplyNetworkMembership,
};

/// One band as a command finds it.
struct Found {
    entity: Entity,
    faction: FactionId,
}

fn find_band(world: &mut World, id: BandId) -> Option<Found> {
    let mut query =
        world.query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    query
        .iter(world)
        .find(|(_, band, _)| **band == id)
        .map(|(entity, _, cohort)| Found {
            entity,
            faction: cohort.faction,
        })
}

/// A faction's own band, or the refusal that says it is not.
fn own_band(world: &mut World, faction: FactionId, id: BandId) -> Result<Found, String> {
    match find_band(world, id) {
        Some(found) if found.faction == faction => Ok(found),
        _ => Err(format!("Band {} is not one of your bands.", id.0)),
    }
}

/// **A BAND'S FORECAST GOODS, off the world** — what the pass reads, struck for the commands.
pub fn world_band_goods(world: &World, entity: Entity) -> BTreeMap<String, GoodFigures> {
    let (Some(cfg), Some(equipment)) = (
        world.get_resource::<LogisticsConfigHandle>(),
        world.get_resource::<crate::equipment_config::EquipmentConfigHandle>(),
    ) else {
        return BTreeMap::new();
    };
    let (cfg, equipment) = (cfg.get(), equipment.get());
    let labor = world.resource::<crate::LaborConfigHandle>().get();
    let demographics = world.resource::<crate::DemographicsConfigHandle>().get();
    let recipes = world
        .get_resource::<crate::recipes_config::RecipesConfigHandle>()
        .map_or_else(crate::recipes_config::RecipesConfig::builtin, |h| h.get());
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
            h.get()
        });
    let Some(cohort) = world.get::<PopulationCohort>(entity) else {
        return BTreeMap::new();
    };
    let kit = world_hands(world, entity, &equipment);
    let wear = crate::auto_craft::band_wear(world, entity, &equipment);
    let build_piles = crate::logistics_pass::world_build_piles(world, entity, cohort.faction);
    let for_others = world
        .get::<crate::components::BandId>(entity)
        .and_then(|id| {
            world
                .get_resource::<crate::logistics::LogisticsState>()
                .and_then(|state| state.benches.get(id))
        })
        .map(|brief| brief.made_for_others_by_item())
        .unwrap_or_default();
    let weather_lines = world
        .get::<crate::components::BandId>(entity)
        .zip(world.get_resource::<crate::weathering::GoodsWeather>())
        .map(|(id, weather)| weather.lines_of(*id).clone())
        .unwrap_or_default();
    let auto_wait = crate::auto_craft::auto_wait_need(world, entity);
    let facts = BandFacts {
        auto_wait: &auto_wait,
        weather: &weather_lines,
        build_piles: &build_piles,
        cohort,
        allocation: world.get::<LaborAllocation>(entity),
        wear: &wear,
        has_leader: crate::staffing::band_has_a_leader(world, entity),
        hands: &kit.hands,
        bench: world.get::<crate::components::BandBench>(entity),
        army_hands: &kit.army,
        militia_hands: &kit.militia,
        needed: &kit.needed,
        for_others: &for_others,
        bench_lent: &[],
    };
    band_goods(
        &facts,
        &FigureConfigs {
            logistics: &cfg,
            labor: &labor,
            demographics: &demographics,
            equipment: &equipment,
            recipes: &recipes,
            materials: &materials,
        },
    )
    .into_iter()
    .map(|f| (f.inputs.good.clone(), f))
    .collect()
}

/// A good token as a figure's key: the player may say `food` for the larder.
fn good_key(good: &str) -> &str {
    if good == crate::keep_on_hand::FOOD_KIND {
        FOOD
    } else {
        good
    }
}

fn linked_distance(world: &World, a: Entity, b: &BandId) -> Option<u32> {
    world
        .resource::<SupplyNetworkMembership>()
        .pooling_links_of(a)
        .iter()
        .find(|link| link.band == *b)
        .map(|link| link.distance_tiles)
}

/// **WHAT A GIVER CAN STILL SEND** of `good` this turn, past the moves already queued out of it: its stock
/// less what is queued out (as the stock `giveable` reads, when `leader_cap` is set), and the pack room
/// left, counted through the pass's own carry arithmetic ([`pack_fit`]).
struct GiverRoom {
    stock: f32,
    pack_units: u32,
}

fn giver_room(
    world: &World,
    giver: &Found,
    id: BandId,
    goods: &BTreeMap<String, GoodFigures>,
    good: &str,
) -> GiverRoom {
    let queued = &world.resource::<LogisticsState>().queued;
    let held = goods.get(good);
    let out = queued_figures(queued, id)
        .get(good)
        .map_or(0, |(_, out)| *out);
    let stock = held.map_or(0.0, |f| f.inputs.stock) - out as f32;
    let (Some(held), Some(cohort)) = (held, world.get::<PopulationCohort>(giver.entity)) else {
        return GiverRoom {
            stock,
            pack_units: 0,
        };
    };
    let carry = crate::dealings::pack_of(world, giver.faction);
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
            h.get()
        });
    let equipment = world
        .get_resource::<crate::equipment_config::EquipmentConfigHandle>()
        .map_or_else(crate::equipment_config::EquipmentConfig::builtin, |h| {
            h.get()
        });
    let room =
        crate::logistics_pass::fetch_room(cohort, queued, id, &equipment, &carry, &materials);
    let weight = unit_load(held.inputs.group, good, &carry, &materials);
    GiverRoom {
        stock,
        pack_units: pack_fit(room, weight, u32::MAX),
    }
}

/// **`supply_move <faction> <from> <to> <good> <amount>`** — queue a move for this turn's pass. From a
/// leaderless band: up to its stock. From a band with a leader: up to what it would give the asker
/// ([`giveable`], at the urgency of the receiver's need) — the player *asks* a chief. Returns the
/// units queued.
pub fn apply_supply_move(
    world: &mut World,
    faction: FactionId,
    from: BandId,
    to: BandId,
    good: &str,
    amount: u32,
) -> Result<u32, String> {
    let giver = own_band(world, faction, from)?;
    let taker = own_band(world, faction, to)?;
    if from == to {
        return Err("A band cannot send goods to itself.".to_string());
    }
    if linked_distance(world, giver.entity, &to).is_none() {
        return Err(format!("Band {} is not in reach of band {}.", from.0, to.0));
    }
    if amount == 0 {
        return Err("Nothing to move: the amount is zero.".to_string());
    }
    let good = good_key(good);
    let cfg = world.resource::<LogisticsConfigHandle>().get();
    let giver_goods = world_band_goods(world, giver.entity);
    let Some(held) = giver_goods.get(good) else {
        return Err(format!("Band {} holds no {good}.", from.0));
    };
    let urgency = world_band_goods(world, taker.entity)
        .get(good)
        .map_or(Urgency::Routine, |f| f.urgency);
    let room = giver_room(world, &giver, from, &giver_goods, good);
    let cap = if held.inputs.has_leader && !held.inputs.bench_tool {
        giveable(&held.inputs, room.stock, urgency, &cfg)
    } else {
        crate::logistics::spare_units(room.stock, 0.0)
    };
    if cap.min(amount) > 0 && room.pack_units == 0 {
        return Err(format!("Band {} can carry no more this turn.", from.0));
    }
    let units = amount.min(cap).min(room.pack_units);
    if units == 0 {
        return Err(format!("Band {} has no {good} it can give.", from.0));
    }
    world
        .resource_mut::<LogisticsState>()
        .queued
        .push(QueuedMove {
            kind: QueuedKind::Move,
            faction,
            from,
            to,
            good: good.to_string(),
            amount: units,
            store: None,
        });
    Ok(units)
}

/// Every resident band's `(id, people, camp tile)`.
fn resident_camps(world: &mut World) -> Vec<(BandId, FactionId, UVec2)> {
    let mut query = world.query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    query
        .iter(world)
        .filter_map(|(id, cohort)| {
            world
                .get::<crate::components::Tile>(cohort.current_tile)
                .map(|tile| (*id, cohort.faction, tile.position))
        })
        .collect()
}

/// **`supply_move <faction> store <x> <y> <branch> <to> <good> <amount>`** - queue a fetch from an open
/// store (one nobody with rights is near, or a tribe's the receiver belongs to) for this turn's pass.
/// The receiver carries it: up to what the store holds, what the receiver's pack has room for after
/// what it is already to carry this turn, and what it asked for - the figure the receiver is short
/// by does not cap it. Returns the units queued.
pub fn apply_supply_move_from_store(
    world: &mut World,
    faction: FactionId,
    to: BandId,
    store: (u32, u32, &str),
    good: &str,
    amount: u32,
) -> Result<u32, String> {
    let taker = own_band(world, faction, to)?;
    let (x, y, branch_name) = store;
    let branch = crate::intensification::BranchId::new(branch_name);
    let at = UVec2::new(x, y);
    if amount == 0 {
        return Err("Nothing to move: the amount is zero.".to_string());
    }
    let good = good_key(good);
    let residents = resident_camps(world);
    let open = crate::fixed_store::open_stores_in_world(world, &residents);
    let Some(open_store) = open
        .iter()
        .find(|candidate| candidate.tile == at && candidate.branch == branch)
        .cloned()
    else {
        let exists = world
            .resource::<crate::tile_improvement::TileImprovementRegistry>()
            .get(at, branch)
            .is_some();
        return Err(if exists {
            format!("The store at ({x}, {y}) is not open to you: someone with a claim to it is near, or it holds nothing.")
        } else {
            format!("There is no {branch_name} store at ({x}, {y}).")
        });
    };
    let Some(camp) = residents
        .iter()
        .find(|(id, _, _)| *id == to)
        .map(|(_, _, at)| *at)
    else {
        return Err(format!("Band {} is not one of your bands.", to.0));
    };
    if crate::fixed_store::may_fetch_from(world, &open_store, to, faction, camp).is_none() {
        return Err(format!(
            "The store at ({x}, {y}) is out of reach of band {}, or not open to its people.",
            to.0
        ));
    }
    // Net of the fetches already queued out of this store, as `open_stores_for` reads it: two
    // fetches are never promised the same goods.
    let queued = world.resource::<LogisticsState>().queued.clone();
    let promised: u32 = queued
        .iter()
        .filter(|q| {
            q.good == good
                && q.store
                    .as_ref()
                    .is_some_and(|(qx, qy, qb)| at == UVec2::new(*qx, *qy) && branch == *qb)
        })
        .map(|q| q.amount)
        .sum();
    let held =
        crate::logistics::spare_units(open_store.held.get(good).copied().unwrap_or(0.0), 0.0)
            .saturating_sub(promised);
    if held == 0 {
        return Err(format!("The store at ({x}, {y}) holds no {good}."));
    }
    let equipment = world
        .get_resource::<crate::equipment_config::EquipmentConfigHandle>()
        .map_or_else(crate::equipment_config::EquipmentConfig::builtin, |h| {
            h.get()
        });
    // A fetch needs no row in the taker's books: the store holds the good, so it is a real one, and
    // a taker with no row for it (spears it never held) weighs it by its group like any arrival.
    let goods = world_band_goods(world, taker.entity);
    let group = goods.get(good).map_or_else(
        || crate::logistics_pass::group_of_good(&equipment, good),
        |figures| figures.inputs.group,
    );
    let carry = crate::dealings::pack_of(world, taker.faction);
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
            h.get()
        });
    let Some(cohort) = world.get::<PopulationCohort>(taker.entity) else {
        return Err(format!("Band {} is not one of your bands.", to.0));
    };
    let equipment = world
        .get_resource::<crate::equipment_config::EquipmentConfigHandle>()
        .map_or_else(crate::equipment_config::EquipmentConfig::builtin, |h| {
            h.get()
        });
    let room =
        crate::logistics_pass::fetch_room(cohort, &queued, to, &equipment, &carry, &materials);
    let pack_units = pack_fit(room, unit_load(group, good, &carry, &materials), u32::MAX);
    if pack_units == 0 {
        return Err(format!("Band {} can carry no more this turn.", to.0));
    }
    let units = amount.min(held).min(pack_units);
    world
        .resource_mut::<LogisticsState>()
        .queued
        .push(QueuedMove {
            kind: QueuedKind::Move,
            faction,
            from: to,
            to,
            good: good.to_string(),
            amount: units,
            store: Some((x, y, branch)),
        });
    Ok(units)
}

/// The open stores `band` may fetch from, nearest first, each with what it holds now less what the
/// queue already takes out of it.
fn open_stores_for(
    world: &mut World,
    entity: Entity,
    band: BandId,
    faction: FactionId,
) -> Vec<(u32, crate::fixed_store::OpenStore)> {
    let residents = resident_camps(world);
    let Some(camp) = residents
        .iter()
        .find(|(id, _, _)| *id == band)
        .map(|(_, _, at)| *at)
    else {
        return Vec::new();
    };
    let _ = entity;
    let queued = world.resource::<LogisticsState>().queued.clone();
    let mut found: Vec<(u32, crate::fixed_store::OpenStore)> =
        crate::fixed_store::open_stores_in_world(world, &residents)
            .into_iter()
            .filter_map(|mut store| {
                let distance =
                    crate::fixed_store::may_fetch_from(world, &store, band, faction, camp)?;
                for q in queued.iter().filter(|q| {
                    q.store.as_ref().is_some_and(|(x, y, b)| {
                        store.tile == UVec2::new(*x, *y) && store.branch == *b
                    })
                }) {
                    if let Some(held) = store.held.get_mut(&q.good) {
                        *held -= q.amount as f32;
                    }
                }
                Some((distance, store))
            })
            .collect();
    found.sort_by_key(|(distance, store)| (*distance, store.tile.y, store.tile.x));
    found
}

/// **`supply_fill <faction> <to> [<good>]`** — plan and queue moves covering `to`'s short goods
/// (all, or one): givers in reach, closest first, each up to what it would give at the asker's
/// urgency. Returns the units queued.
pub fn apply_supply_fill(
    world: &mut World,
    faction: FactionId,
    to: BandId,
    good: Option<&str>,
) -> Result<u32, String> {
    let taker = own_band(world, faction, to)?;
    let no_links = world
        .resource::<SupplyNetworkMembership>()
        .pooling_links_of(taker.entity)
        .is_empty();
    if no_links && open_stores_for(world, taker.entity, to, faction).is_empty() {
        return Err(format!("No band is within reach of band {}.", to.0));
    }
    let cfg = world.resource::<LogisticsConfigHandle>().get();
    let mut short: Vec<GoodFigures> = world_band_goods(world, taker.entity)
        .into_values()
        .filter(|f| f.short > 0)
        .collect();
    if let Some(good) = good {
        let key = good_key(good);
        short.retain(|f| f.inputs.good == key);
        if short.is_empty() {
            return Err(format!("Band {} is not short of {good}.", to.0));
        }
    }
    // What the queue already brings counts against the need: `short` is gross.
    let coming = queued_figures(&world.resource::<LogisticsState>().queued, to);
    // What each good was short of before the queue was counted: a queued weapon that covers a work
    // shortage of its own item is not counted again toward the militia below.
    let gross_short: BTreeMap<String, u32> = short
        .iter()
        .map(|f| (f.inputs.good.clone(), f.short))
        .collect();
    let before = short.len();
    for figures in &mut short {
        let on_its_way = coming.get(&figures.inputs.good).map_or(0, |(c, _)| *c);
        figures.short = figures.short.saturating_sub(on_its_way);
    }
    short.retain(|f| f.short > 0);
    if short.is_empty() && before > 0 {
        return Err(format!(
            "What band {} is short of is already on its way.",
            to.0
        ));
    }
    short.sort_by(|a, b| {
        a.urgency
            .cmp(&b.urgency)
            .then(b.people_without.total_cmp(&a.people_without))
            .then(a.inputs.good.cmp(&b.inputs.good))
    });
    // Open stores first (#1077): a store nobody with rights is near, or a tribe's the asker belongs to,
    // gives before any neighbour is asked. What it brings comes off the shortage, and its load off the
    // asker's pack.
    let mut queued = 0;
    // **Any weapon the militia may hold arms a militiaman**: a band whose militia is short takes the
    // best of them from the open stores first, and what it takes comes off its club shortage.
    if let Some(equipment) = world
        .get_resource::<crate::equipment_config::EquipmentConfigHandle>()
        .map(|handle| handle.get())
    {
        let wanted_here = good.is_none_or(|g| {
            equipment
                .army_weapon
                .as_deref()
                .is_some_and(|club| good_key(g) == club)
        });
        let (mut militia_short, order) =
            crate::logistics_pass::world_militia_fit(world, taker.entity, &equipment);
        // **Weapons already queued to the band arm its militia too**: any the militia may hold,
        // less what covers a work shortage of its own item, comes off the militia's shortfall and
        // off the club shortage, so pressing the fill twice queues nothing twice.
        let club = equipment.army_weapon.as_deref();
        let mut already_queued = 0;
        for item in &order {
            let on_its_way = coming.get(item).map_or(0, |(c, _)| *c);
            let own_work = if club == Some(item.as_str()) {
                0
            } else {
                gross_short.get(item).copied().unwrap_or(0).min(on_its_way)
            };
            already_queued += on_its_way - own_work;
        }
        already_queued = already_queued.min(militia_short);
        militia_short -= already_queued;
        if let Some(club) = club {
            let off_club: u32 = order
                .iter()
                .filter(|item| item.as_str() != club)
                .map(|item| coming.get(item).map_or(0, |(c, _)| *c))
                .sum::<u32>()
                .min(already_queued);
            for figures in short.iter_mut().filter(|f| f.inputs.good == club) {
                figures.short = figures.short.saturating_sub(off_club);
            }
        }
        if wanted_here {
            for item in order {
                for (_, store) in open_stores_for(world, taker.entity, to, faction) {
                    if militia_short == 0 {
                        break;
                    }
                    if store
                        .held
                        .get(&item)
                        .is_none_or(|held| crate::logistics::spare_units(*held, 0.0) < 1)
                    {
                        continue;
                    }
                    let Ok(units) = apply_supply_move_from_store(
                        world,
                        faction,
                        to,
                        (store.tile.x, store.tile.y, store.branch.as_str()),
                        &item,
                        militia_short,
                    ) else {
                        continue;
                    };
                    queued += units;
                    militia_short -= units;
                    if let Some(club) = equipment.army_weapon.as_deref() {
                        for figures in short.iter_mut().filter(|f| f.inputs.good == club) {
                            figures.short = figures.short.saturating_sub(units);
                        }
                    }
                }
            }
            short.retain(|f| f.short > 0);
        }
    }
    for figures in &mut short {
        let key = figures.inputs.good.clone();
        let stores = open_stores_for(world, taker.entity, to, faction);
        for (_, store) in stores {
            if figures.short == 0 {
                break;
            }
            let Some(&held) = store.held.get(&key) else {
                continue;
            };
            if crate::logistics::spare_units(held, 0.0) < 1 {
                continue;
            }
            let Ok(units) = apply_supply_move_from_store(
                world,
                faction,
                to,
                (store.tile.x, store.tile.y, store.branch.as_str()),
                &key,
                figures.short,
            ) else {
                continue;
            };
            queued += units;
            figures.short -= units;
        }
    }
    short.retain(|f| f.short > 0);
    // Everyone in reach of the asker, closest first.
    let mut givers: Vec<(u32, BandId, Entity)> = Vec::new();
    let links: Vec<(BandId, u32)> = world
        .resource::<SupplyNetworkMembership>()
        .pooling_links_of(taker.entity)
        .iter()
        .map(|link| (link.band, link.distance_tiles))
        .collect();
    for (id, distance) in links {
        if let Some(found) = find_band(world, id) {
            if found.faction == faction {
                givers.push((distance, id, found.entity));
            }
        }
    }
    givers.sort();
    let giver_goods: Vec<(BandId, BTreeMap<String, GoodFigures>)> = givers
        .iter()
        .map(|(_, id, entity)| (*id, world_band_goods(world, *entity)))
        .collect();
    for figures in short {
        let mut left = figures.short;
        for (id, goods) in &giver_goods {
            if left == 0 {
                break;
            }
            let Some(held) = goods.get(&figures.inputs.good) else {
                continue;
            };
            let Some(giver) = find_band(world, *id) else {
                continue;
            };
            let room = giver_room(world, &giver, *id, goods, &figures.inputs.good);
            let units = giveable(&held.inputs, room.stock, figures.urgency, &cfg)
                .min(left)
                .min(room.pack_units);
            if units == 0 {
                continue;
            }
            left -= units;
            queued += units;
            world
                .resource_mut::<LogisticsState>()
                .queued
                .push(QueuedMove {
                    kind: QueuedKind::Fill,
                    faction,
                    from: *id,
                    to,
                    good: figures.inputs.good.clone(),
                    amount: units,
                    store: None,
                });
        }
    }
    Ok(queued)
}

/// **`supply_not_now <faction> <asker> <good>`** — snooze a chief's open ask for `not_now_turns`; it
/// shows again if its urgency worsens or its short grows.
pub fn apply_supply_not_now(
    world: &mut World,
    faction: FactionId,
    asker: BandId,
    good: &str,
) -> Result<(), String> {
    own_band(world, faction, asker)?;
    let good = good_key(good);
    let tick = world.resource::<SimulationTick>().0;
    let cfg = world.resource::<LogisticsConfigHandle>().get();
    let mut state = world.resource_mut::<LogisticsState>();
    let Some(ask) = state
        .open_asks
        .get_mut(&faction)
        .and_then(|asks| asks.iter_mut().find(|a| a.band == asker && a.good == good))
    else {
        return Err(format!("Band {} has no open ask for {good}.", asker.0));
    };
    let until = tick + cfg.not_now_turns as u64;
    ask.snoozed_until = Some(until);
    let snooze = Snooze {
        faction,
        band: asker,
        good: good.to_string(),
        until_turn: until,
        urgency: ask.urgency,
        short: ask.want,
    };
    state
        .snoozes
        .retain(|s| !(s.faction == faction && s.band == asker && s.good == good));
    state.snoozes.push(snooze);
    Ok(())
}

/// **`band_goal <faction> <band> <good> <value>`** — a leader band's goal: turns for food and
/// fodder, units otherwise. A good with an order sets the order's `target` (priority kept); the rest
/// write the band's `goals`. Refused for a band with no leader.
pub fn apply_band_goal(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    good: &str,
    value: u32,
) -> Result<(), String> {
    let found = own_band(world, faction, band)?;
    if !crate::staffing::band_has_a_leader(world, found.entity) {
        return Err(format!(
            "Band {} has no leader yet - a goal needs one; move its goods by hand.",
            band.0
        ));
    }
    let good = good_key(good).to_string();
    let kind = order_kind(&good).to_string();
    let turns_kind = good == FOOD || good == FODDER;
    let equipment = world
        .resource::<crate::equipment_config::EquipmentConfigHandle>()
        .get();
    let is_kit = equipment.item(&good).is_some();
    let minimum = if is_kit { 0 } else { 1 };
    if value < minimum {
        return Err(format!("A goal for {good} must be at least {minimum}."));
    }
    let existing = world
        .get::<LaborAllocation>(found.entity)
        .and_then(|a| a.order_for(&kind).copied());
    match existing {
        Some(order) => crate::command_seam::apply_band_order(
            world,
            faction,
            band.0,
            &kind,
            sim_runtime::BandOrderAction::Set {
                target: value,
                priority: order.priority.as_str().to_string(),
            },
            None,
        )
        .map(|_| ())
        .map_err(|refusal| refusal.to_string()),
        None if turns_kind => {
            // No order yet: the chief takes the kind at the goal the player named.
            crate::command_seam::apply_band_order(
                world,
                faction,
                band.0,
                &kind,
                sim_runtime::BandOrderAction::Set {
                    target: value,
                    priority: crate::components::SourcePriority::Normal
                        .as_str()
                        .to_string(),
                },
                None,
            )
            .map(|_| ())
            .map_err(|refusal| refusal.to_string())
        }
        None => {
            let mut allocation = world
                .get_mut::<LaborAllocation>(found.entity)
                .ok_or_else(|| format!("Band {} has no allocation.", band.0))?;
            allocation.goals.insert(good, value);
            Ok(())
        }
    }
}

/// Can a store of this kind hold `good`? A food store holds [`FOOD`]; a goods store any material in
/// the materials roster or item in the equipment roster; a store that is no longer one holds nothing.
fn store_kind_holds(
    world: &World,
    holds: Option<crate::demographics_config::StoreHolds>,
    good: &str,
) -> bool {
    use crate::demographics_config::StoreHolds;
    match holds {
        Some(StoreHolds::Food) => good == FOOD,
        Some(StoreHolds::Goods) => {
            world
                .resource::<crate::materials_config::MaterialsConfigHandle>()
                .get()
                .material(good)
                .is_some()
                || world
                    .resource::<crate::equipment_config::EquipmentConfigHandle>()
                    .get()
                    .item(good)
                    .is_some()
        }
        None => false,
    }
}

/// **`store_goal <faction> <x> <y> <branch> <good> <n|clear>`** - the most of one good a tribe's
/// store takes from its members (units; food in units, `provisions` or `food`). `None` clears the
/// goal, back to as much as members can spare. Refused for a store that is not there, not the
/// faction's, not a tribe's, a tribe with no leader (acting or settled), a good this KIND of store
/// cannot hold (setting a goal: a food store holds `provisions`/`food`, a goods store any material or
/// equipment item; an empty store may still be told what to take or to keep out), or a good with no
/// goal (clearing one).
pub fn apply_store_goal(
    world: &mut World,
    faction: FactionId,
    at: UVec2,
    branch_name: &str,
    good: &str,
    value: Option<u32>,
) -> Result<(), String> {
    let branch = crate::intensification::BranchId::new(branch_name);
    let (x, y) = (at.x, at.y);
    let good = good_key(good).to_string();
    let (store_faction, tribe, holds) = {
        let registry = world.resource::<crate::tile_improvement::TileImprovementRegistry>();
        let Some(improvement) = registry.get(at, branch) else {
            return Err(format!("There is no {branch_name} store at ({x}, {y})."));
        };
        let keeping = &world
            .resource::<crate::demographics_config::DemographicsConfigHandle>()
            .get()
            .keeping;
        let ladder = world
            .resource::<crate::intensification::LadderConfigHandle>()
            .get();
        (
            improvement.faction,
            improvement.owner_tribe(),
            crate::fixed_store::store_view(keeping, &ladder, improvement)
                .map(|view| view.spec.holds),
        )
    };
    if store_faction != faction {
        return Err(format!(
            "The store at ({x}, {y}) is not one of your people's."
        ));
    }
    let Some(tribe_id) = tribe else {
        return Err(format!(
            "The store at ({x}, {y}) is not your tribe's - only a tribe's store takes a goal."
        ));
    };
    // **The tribe has a leader, acting or settled** - the tribe's own post, not its seat band's: a
    // settled leader holds the tribe's post and may leave the band's post empty.
    let tribe_state = world
        .get_resource::<crate::tribe::TribeRegistry>()
        .and_then(|tribes| tribes.get(tribe_id))
        .filter(|tribe| tribe.faction == faction)
        .cloned();
    let Some(tribe_state) = tribe_state else {
        return Err(format!(
            "The tribe that owned the store at ({x}, {y}) is gone - its goals are not set."
        ));
    };
    let led = world
        .get_resource::<crate::leaders::LeaderRegistry>()
        .is_some_and(|registry| crate::leaders::tribe_post_stands(registry, &tribe_state));
    if !led {
        return Err(
            "The tribe has no leader yet - a store goal needs one; move its goods by hand."
                .to_string(),
        );
    }
    // **A bench tool stays with its band** (a loom, a frame, an awl, a billet): no goal for one.
    if value.is_some()
        && world
            .resource::<crate::equipment_config::EquipmentConfigHandle>()
            .get()
            .is_bench_tool(&good)
    {
        return Err("A storehouse does not take bench tools.".to_string());
    }
    if value.is_some() && !store_kind_holds(world, holds, &good) {
        return Err(format!(
                "The store at ({x}, {y}) cannot hold {good} - a food store holds provisions, a storehouse holds materials and gear."
            ));
    }
    let mut registry = world.resource_mut::<crate::tile_improvement::TileImprovementRegistry>();
    let improvement = registry
        .get_mut(at, branch)
        .expect("the store was just read from this registry");
    match value {
        Some(units) => {
            improvement.store_goals.insert(good, units);
        }
        None => {
            if improvement.store_goals.remove(&good).is_none() {
                return Err(format!(
                    "The store at ({x}, {y}) has no goal for {good} to clear."
                ));
            }
        }
    }
    Ok(())
}
