//! **What a winning unit does** - `unit_victory <faction> <unit> raid|raze|conquer|withdraw`
//! (`.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! A unit that took a camp waits at it ([`MarchPhase::AwaitingVictory`]) for an order; one left
//! waiting `war.victory_order_wait_turns` Raids by default (`war::advance_war`).

use std::collections::{BTreeMap, BTreeSet};

use bevy::ecs::system::SystemState;
use bevy::prelude::*;

use super::march::{band_entity, find_party, send_home};
use super::orders::{applied, kind, own_unit, UnitApplied};
use super::{MarchPhase, OrderOfBattle, UnitId};
use crate::carry::held_load;
use crate::combat_config::{CombatConfigHandle, WarConfig};
use crate::command_seam::CommandRefusal;
use crate::components::{
    BandEquipment, BandId, Expedition, LaborAllocation, PopulationCohort, ResidentBand,
    TransferCause, TransferCounterparty, TransferCrossing, TransferDirection, FODDER, FOOD,
};
use crate::dealings::pack_of;
use crate::equipment_config::EquipmentConfigHandle;
use crate::forage::ForageRegistry;
use crate::intensification::LadderConfigHandle;
use crate::labor_commands::refused;
use crate::orders::FactionId;
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::scalar::Scalar;
use crate::systems::labor::{
    follow_the_band_to_its_new_people, ownable_sources, BandFlip, BandFlipFollowers, OwnableSource,
};
use crate::systems::{band_label, faction_label, push_band_changed_hands_events};

const VERB: &str = "unit_victory";

/// A winning unit's order.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VictoryOrder {
    Raid,
    Raze,
    Conquer,
    Withdraw,
}

impl VictoryOrder {
    pub fn parse(word: &str) -> Option<Self> {
        match word.trim().to_ascii_lowercase().as_str() {
            "raid" => Some(Self::Raid),
            "raze" => Some(Self::Raze),
            "conquer" => Some(Self::Conquer),
            "withdraw" => Some(Self::Withdraw),
            _ => None,
        }
    }
}

/// **`unit_victory <faction> <unit> raid|raze|conquer|withdraw`.** Refused when the order is not
/// one of the four, the unit is not the faction's, or it is not awaiting a victory order.
pub fn apply_unit_victory(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    order: &str,
) -> Result<UnitApplied, CommandRefusal> {
    let parsed = VictoryOrder::parse(order).ok_or_else(|| {
        refused(
            kind(),
            format!("{VERB}: '{order}' is not an order; use raid, raze, conquer or withdraw."),
        )
    })?;
    let found = own_unit(world, faction, unit)?;
    if !matches!(
        found.march.as_ref().map(|m| m.phase),
        Some(MarchPhase::AwaitingVictory { .. })
    ) {
        return Err(refused(
            kind(),
            format!("{VERB}: that unit is not waiting for a victory order."),
        ));
    }
    let tick = world.resource::<SimulationTick>().0;
    let verb = resolve_victory(world, found.id, parsed, tick)
        .unwrap_or_else(|| "finds the camp gone and turns for home".to_string());
    Ok(applied(world, found.id, &verb))
}

/// What a raid took, for the report and the feed.
#[derive(Debug, Default, Clone)]
struct Take {
    captives: u32,
    goods: f32,
    /// Food carried off.
    food: Scalar,
    /// Every kit item (whole units) and material batch carried off, summed per id.
    took: BTreeMap<String, Scalar>,
}

/// What a raze destroyed: the food, and the fodder and each material burned, summed per id.
struct Burn {
    food: Scalar,
    burned: BTreeMap<String, Scalar>,
}

/// The id a burned fodder store is named by in the `burned=` token.
const FODDER_ID: &str = "fodder";

/// What a camp outcome's two feed rows say moved, whole numbers only (`push_camp_events`).
#[derive(Default)]
struct Spoils {
    captives: u32,
    food: Scalar,
    took: BTreeMap<String, Scalar>,
    /// `Some` on a raze only.
    burn: Option<Burn>,
}

/// `id:n,id:n` of the whole amounts (rounded down), ids in order, none that round to zero; `None`
/// when nothing is left to name.
fn whole_list(amounts: &BTreeMap<String, Scalar>) -> Option<String> {
    let parts: Vec<String> = amounts
        .iter()
        .map(|(id, amount)| (id, amount.to_f32().floor() as u32))
        .filter(|(_, whole)| *whole > 0)
        .map(|(id, whole)| format!("{id}:{whole}"))
        .collect();
    (!parts.is_empty()).then(|| parts.join(","))
}

impl Spoils {
    /// The detail tokens after `captives=`: `food=`, `took=` and, on a raze, `burned_food=` and
    /// `burned=`; each list token is left out when empty.
    fn tokens(&self, outcome: CommandEventKind) -> String {
        if matches!(
            outcome,
            CommandEventKind::CampWithdrawn | CommandEventKind::CampConquered
        ) {
            return String::new();
        }
        let mut out = format!(" food={}", self.food.to_f32().floor() as u32);
        if let Some(took) = whole_list(&self.took) {
            out.push_str(&format!(" took={took}"));
        }
        if let Some(burn) = &self.burn {
            out.push_str(&format!(
                " burned_food={}",
                burn.food.to_f32().floor() as u32
            ));
            if let Some(burned) = whole_list(&burn.burned) {
                out.push_str(&format!(" burned={burned}"));
            }
        }
        out
    }
}

/// **Carry out `order` for an `AwaitingVictory` unit**, then send it home; every other unit of its
/// people waiting at the same camp withdraws. Returns the report line, or `None` when the camp is
/// gone (or is now the unit's own people) and the unit just goes home.
pub fn resolve_victory(
    world: &mut World,
    unit: UnitId,
    order: VictoryOrder,
    tick: u64,
) -> Option<String> {
    let (faction, target) = {
        let oob = world.resource::<OrderOfBattle>();
        let found = oob.get(unit)?;
        (found.faction, found.march.as_ref()?.target.band()?)
    };
    let party = find_party(world, unit);
    let camp = band_entity(world, target)
        .filter(|camp| world.get::<PopulationCohort>(*camp).map(|c| c.faction) != Some(faction));
    let (Some(party), Some(camp)) = (party, camp) else {
        send_home(world, unit);
        return None;
    };
    let camp_faction = world.get::<PopulationCohort>(camp)?.faction;
    let war = world.resource::<CombatConfigHandle>().get().war.clone();
    let home = world.get::<Expedition>(party)?.home_band;
    let home_id = world.get::<BandId>(home).copied();

    let line = match order {
        VictoryOrder::Withdraw => {
            push_camp_events(
                world,
                tick,
                CommandEventKind::CampWithdrawn,
                target,
                camp_faction,
                faction,
                &Spoils::default(),
            );
            "withdraws from the camp".to_string()
        }
        VictoryOrder::Raid | VictoryOrder::Raze => {
            let take = raid(world, party, camp, home_id, faction, &war);
            let mut event = CommandEventKind::CampRaided;
            let mut word = "raids";
            let mut spoils = Spoils {
                captives: take.captives,
                food: take.food,
                took: take.took.clone(),
                burn: None,
            };
            if order == VictoryOrder::Raze {
                spoils.burn = Some(raze(world, camp, camp_faction, &war));
                event = CommandEventKind::CampRazed;
                word = "razes";
            }
            push_camp_events(world, tick, event, target, camp_faction, faction, &spoils);
            format!(
                "{word} the camp, carrying off {:.0} load of goods and {} captives",
                take.goods, take.captives
            )
        }
        VictoryOrder::Conquer => {
            conquer(world, camp, target, camp_faction, faction, &war);
            push_camp_events(
                world,
                tick,
                CommandEventKind::CampConquered,
                target,
                camp_faction,
                faction,
                &Spoils::default(),
            );
            "conquers the camp".to_string()
        }
    };
    send_home(world, unit);
    // One order applies to the camp; the rest of the people's winners there go home.
    let others: Vec<UnitId> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter(|u| {
            u.id != unit
                && u.faction == faction
                && u.march.as_ref().is_some_and(|m| {
                    m.target.band() == Some(target)
                        && matches!(m.phase, MarchPhase::AwaitingVictory { .. })
                })
        })
        .map(|u| u.id)
        .collect();
    for other in others {
        send_home(world, other);
    }
    Some(line)
}

/// The raid: goods up to the party's free load (kits, then food, then materials), then captives.
fn raid(
    world: &mut World,
    party: Entity,
    camp: Entity,
    home_id: Option<BandId>,
    faction: FactionId,
    war: &WarConfig,
) -> Take {
    let carry = pack_of(world, faction);
    let materials_cfg = world
        .resource::<crate::materials_config::MaterialsConfigHandle>()
        .get();
    let working = world
        .get::<PopulationCohort>(party)
        .map_or(Scalar::zero(), |c| c.working);
    let standing = world
        .get::<PopulationCohort>(party)
        .map_or(0, |c| c.fight_pool());
    let held = {
        let cohort = world.get::<PopulationCohort>(party);
        let gear = world.get::<BandEquipment>(party);
        cohort.map_or(Scalar::zero(), |c| {
            held_load(&c.stores, gear, &materials_cfg).load(&carry)
        })
    };
    let mut free = (crate::carry::carry_capacity_of(working, &carry) - held).max(Scalar::zero());
    let counterparty = home_id.map(|band| TransferCounterparty { band, faction });
    let party_band = world.get::<BandId>(party).copied();
    let mut taken_load = Scalar::zero();
    let mut took: BTreeMap<String, Scalar> = BTreeMap::new();
    let mut food_taken = Scalar::zero();

    // Kits first: whole item units, freshest first.
    let items: Vec<String> = world
        .resource::<EquipmentConfigHandle>()
        .get()
        .items()
        .map(|(id, _)| id.to_string())
        .collect();
    let item_weight = carry.item_carry_weight;
    let mut camp_gear = world.entity_mut(camp).take::<BandEquipment>();
    let mut party_gear = world.entity_mut(party).take::<BandEquipment>();
    if let (Some(from), Some(to)) = (camp_gear.as_mut(), party_gear.as_mut()) {
        if item_weight > 0.0 {
            for item in &items {
                let room = (free.to_f32() / item_weight).floor().max(0.0) as u32;
                let moved = from.issue_item_to(item, room.min(from.count_of(item)), to);
                if moved > 0 {
                    *took.entry(item.clone()).or_insert_with(Scalar::zero) +=
                        Scalar::from_u32(moved);
                }
                let load = Scalar::from_f32(moved as f32 * item_weight);
                free = (free - load).max(Scalar::zero());
                taken_load += load;
            }
        }
    }
    if let Some(gear) = camp_gear {
        world.entity_mut(camp).insert(gear);
    }
    if let Some(gear) = party_gear {
        world.entity_mut(party).insert(gear);
    }

    // Then food, then materials, off the camp's stores into the party's pack.
    let mut camp_cohort = world.entity_mut(camp).take::<PopulationCohort>();
    let mut party_cohort = world.entity_mut(party).take::<PopulationCohort>();
    let mut camp_alloc = world.entity_mut(camp).take::<LaborAllocation>();
    let mut captives = 0u32;
    if let (Some(from), Some(to)) = (camp_cohort.as_mut(), party_cohort.as_mut()) {
        let food = from.stores.take_food_mix(free.min(from.stores.get(FOOD)));
        to.stores.add_food_mix(&food);
        free = (free - food.total()).max(Scalar::zero());
        taken_load += food.total();
        food_taken = food.total();
        let mut drawn = Vec::new();
        let materials: Vec<String> = from
            .stores
            .materials()
            .map(|(m, _)| m.to_string())
            .collect();
        for material in materials {
            let material_weight = crate::carry::material_weight(&materials_cfg, &material).to_f32();
            if material_weight <= 0.0 {
                continue;
            }
            let room = Scalar::from_f32(free.to_f32() / material_weight);
            for draw in from.stores.take_material_batches(&material, room) {
                to.stores.deposit_material(
                    &material,
                    draw.band.clone(),
                    draw.amount,
                    &draw.characteristics,
                );
                let load = Scalar::from_f32(draw.amount.to_f32() * material_weight);
                free = (free - load).max(Scalar::zero());
                taken_load += load;
                *took.entry(material.clone()).or_insert_with(Scalar::zero) += draw.amount;
                drawn.push((material.clone(), draw));
            }
        }
        if let Some(alloc) = camp_alloc.as_mut() {
            alloc.book_crossing(
                TransferCrossing::goods(
                    FOOD,
                    TransferDirection::Out,
                    TransferCause::Plunder,
                    food.total().to_f32(),
                )
                .with_counterparty(counterparty)
                .with_party(party_band),
            );
            alloc.book_material_draws(
                &drawn,
                TransferDirection::Out,
                TransferCause::Plunder,
                counterparty,
                party_band,
            );
        }
        // Captives are workers only (they are what folds into the home band's working pool).
        let wanted = (war.captives_per_warrior * standing as f32).floor() as u32;
        captives = wanted.min(from.work_pool());
        if captives > 0 {
            let moved = Scalar::from_u32(captives);
            from.working = (from.working - moved).max(Scalar::zero());
            to.working += moved;
            from.sync_size();
            to.sync_size();
        }
    }
    if let Some(c) = camp_cohort {
        world.entity_mut(camp).insert(c);
    }
    if let Some(c) = party_cohort {
        world.entity_mut(party).insert(c);
    }
    if let Some(a) = camp_alloc {
        world.entity_mut(camp).insert(a);
    }
    Take {
        captives,
        goods: taken_load.to_f32(),
        food: food_taken,
        took,
    }
}

/// The burn: `war.raze_burn_share` of every store the camp still holds is destroyed (the food is
/// booked as `last_food_left_behind`, the identity's loss term), and the band's own improvements
/// are wrecked: each patch it alone works drops to unstarted (ownership lapses with it), each herd
/// it alone works is released from its owner.
fn raze(world: &mut World, camp: Entity, camp_faction: FactionId, war: &WarConfig) -> Burn {
    let share = Scalar::from_f32(war.raze_burn_share);
    let mut burned_food = Scalar::zero();
    let mut burned: BTreeMap<String, Scalar> = BTreeMap::new();
    if let Some(mut cohort) = world.get_mut::<PopulationCohort>(camp) {
        let food = cohort.stores.get(FOOD);
        burned_food = cohort.stores.take_food_mix(food * share).total();
        let fodder = cohort.stores.get(FODDER);
        let burned_fodder = cohort.stores.take(FODDER, fodder * share);
        burned.insert(FODDER_ID.to_string(), burned_fodder);
        let materials: Vec<String> = cohort
            .stores
            .materials()
            .map(|(m, _)| m.to_string())
            .collect();
        for material in materials {
            let total = cohort.stores.material_total(&material);
            let gone: Scalar = cohort
                .stores
                .take_material_batches(&material, total * share)
                .iter()
                .fold(Scalar::zero(), |sum, draw| sum + draw.amount);
            burned.insert(material, gone);
        }
        cohort.sync_size();
    }
    if let Some(mut alloc) = world.get_mut::<LaborAllocation>(camp) {
        alloc.last_food_left_behind += burned_food.to_f32();
    }

    let burn = Burn {
        food: burned_food,
        burned,
    };
    let mine: BTreeSet<OwnableSource> = world
        .get::<LaborAllocation>(camp)
        .map(ownable_sources)
        .unwrap_or_default();
    let still_theirs: BTreeSet<OwnableSource> = {
        let mut query = world
            .query_filtered::<(Entity, &PopulationCohort, &LaborAllocation), With<ResidentBand>>();
        query
            .iter(world)
            .filter(|(entity, cohort, _)| *entity != camp && cohort.faction == camp_faction)
            .flat_map(|(_, _, alloc)| ownable_sources(alloc))
            .collect()
    };
    for source in mine.difference(&still_theirs) {
        match source {
            OwnableSource::Patch(y, x) => {
                wreck_patch(world, UVec2::new(*x, *y), Some(camp_faction));
            }
            OwnableSource::Herd(id) => {
                wreck_herd(world, id, Some(camp_faction));
            }
        }
    }
    burn
}

/// **Wreck a patch to wild ground**: its ladder position goes to unstarted and its ownership lapses
/// with it. `only_of` restricts it to a patch that people owns (`None` wrecks whatever stands).
/// The per-source body a razed camp and `unit_source raze` share.
pub(crate) fn wreck_patch(world: &mut World, tile: UVec2, only_of: Option<FactionId>) {
    let ladder = world.resource::<LadderConfigHandle>().get();
    if let Some(patch) = world
        .resource_mut::<ForageRegistry>()
        .patches
        .get_mut(&tile)
        .filter(|patch| only_of.is_none_or(|faction| patch.owner == Some(faction)))
    {
        patch.set_ladder_position(crate::intensification::RUNG_UNSTARTED, &ladder);
        patch.owner = None;
        patch.builder_band = None;
    }
}

/// **Set a herd loose and unowned**: a razed camp's herd loses its owner; with `only_of` `None` (a
/// razed source) a penned or tamed herd goes wild whole, its pen gone and its ladder position back at
/// unstarted.
pub(crate) fn wreck_herd(world: &mut World, id: &str, only_of: Option<FactionId>) {
    let ladder = world.resource::<LadderConfigHandle>().get();
    let wild = only_of.is_none();
    if let Some(herd) = world
        .resource_mut::<crate::fauna::HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id && only_of.is_none_or(|faction| herd.owner == Some(faction)))
    {
        herd.owner = None;
        herd.builder_band = None;
        if wild {
            herd.corralled_at = None;
            herd.pen_site = None;
            herd.pen_radius = 0;
            herd.set_ladder_position(crate::intensification::RUNG_UNSTARTED, &ladder);
        }
    }
}

type FlipParams<'w, 's> = (
    BandFlipFollowers<'w, 's>,
    Query<
        'w,
        's,
        (
            Entity,
            &'static mut PopulationCohort,
            Option<&'static BandId>,
        ),
        With<ResidentBand>,
    >,
    ResMut<'w, CommandEventLog>,
);

/// The camp changes people to the unit's, carrying its roads, name and improvements; its
/// grievance is set to `war.conquest_grievance`.
fn conquer(
    world: &mut World,
    camp: Entity,
    band: BandId,
    from: FactionId,
    to: FactionId,
    war: &WarConfig,
) {
    if let Some(mut cohort) = world.get_mut::<PopulationCohort>(camp) {
        cohort.faction = to;
        cohort.grievance = Scalar::from_f32(war.conquest_grievance);
    }
    let seed = world.resource::<SimulationConfig>().map_seed;
    let tick = world.resource::<SimulationTick>().0;
    let mut state: SystemState<FlipParams> = SystemState::new(world);
    {
        let (mut followers, cohorts, mut log) = state.get_mut(world);
        let flips = vec![BandFlip {
            entity: camp,
            band,
            from,
            to,
        }];
        follow_the_band_to_its_new_people(&mut followers, &cohorts, flips, seed);
        push_band_changed_hands_events(&mut log, tick, band, from, to);
    }
    state.apply(world);
    // The band's leader changes people with it.
    crate::leaders::reconcile_world(world);
    super::system::sync_order_of_battle_world(world);
}

/// One row per side, `band_changed_hands`' shape.
fn push_camp_events(
    world: &mut World,
    tick: u64,
    event: CommandEventKind,
    band: BandId,
    from: FactionId,
    to: FactionId,
    spoils: &Spoils,
) {
    let past = match event {
        CommandEventKind::CampRazed => "razed",
        CommandEventKind::CampConquered => "conquered",
        _ => "raided",
    };
    let name = band_label(band);
    let detail = |side: &str| {
        Some(format!(
            "band={} from={} to={} side={side} captives={}{}",
            band.0,
            from.0,
            to.0,
            spoils.captives,
            spoils.tokens(event)
        ))
    };
    let (lost_label, gained_label) = if event == CommandEventKind::CampWithdrawn {
        (
            format!("{} withdraws from {name}", faction_label(to)),
            format!("We withdraw from {name} of {}", faction_label(from)),
        )
    } else {
        (
            format!("{name} was {past} by {}", faction_label(to)),
            format!("{name} of {} {past} by us", faction_label(from)),
        )
    };
    let mut log = world.resource_mut::<CommandEventLog>();
    log.push(CommandEventEntry::new(
        tick,
        event,
        from,
        lost_label,
        detail("lost"),
    ));
    log.push(CommandEventEntry::new(
        tick,
        event,
        to,
        gained_label,
        detail("gained"),
    ));
}
