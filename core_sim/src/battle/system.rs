//! **The live battle system** — the two systems that put the pure muster and round engine
//! ([`super::muster`], [`super::round`]) on the turn schedule, and the success-action seam.
//!
//! - [`muster_carried_battles`] runs **before labor**: a battle carried over from an earlier turn has
//!   its militia in the fight, so those hands are taken out of the labor pool for the turn
//!   (`LaborAllocation::militia_in_battle`) and the battle outranks the hunt.
//! - [`resolve_battles`] runs where the old raid did, **after labor**: it opens a battle where a
//!   pack has reached a camp, fights the turn's rounds, applies the losses (people off the camp,
//!   pack bodies off the herd's biomass), wears the weapons that struck, and writes the feed.
//!
//! Nothing here has a tunable number: every one is a `battle` lever in `combat_config.json`, a
//! species field, or an equipment `wield` block.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::garrison::{deployment, force_at, units_at, Force, Homes};
use super::muster::{muster, pack_group, Bare, Muster, MusterInput, Weapon};
use super::round::{fight_turn, rest_overnight, Bodies, RoundContext, RoundReport};
use super::surprise::{is_surprised, WorldView};
use super::unit_battle::{record_defenders_battle, resolve_unit_battles, PartyParts, UnitPass};
use super::witness::{file_witness_lines, WitnessWorld};
use super::{Attacker, Battle, BattleGroup, BattleId, BattleOutcome, Battles, GroupKind, Pursuit};
use crate::army::{MarchPhase, OrderOfBattle, UnitOrders};
use crate::belief::BeliefRegistry;
use crate::belief_config::BeliefConfigHandle;
use crate::combat_config::{CombatConfigHandle, WarConfig};
use crate::components::{
    BandEquipment, BandId, LaborAllocation, LaborTarget, LastCampBattle, PopulationCohort,
    ResidentBand, Tile,
};
use crate::creatures_config::CreaturesConfigHandle;
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle, KitJob, WearQuantum};
use crate::fauna::HerdRegistry;
use crate::fauna_config::{capitalize_first, BattleSuccess, Diet, FaunaConfigHandle, SpeciesDef};
use crate::graze::GrazeRegistry;
use crate::movement::MovementGrid;
use crate::resources::TileRegistry;
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::scalar::scalar_from_f32;

/// **Whether a pack chases a broken enemy — read off its species' success action**, through this one
/// function so a later raider variant that does pursue changes one arm, not the call sites.
/// `SniffAndLeave` sniffs round the camp and goes: it does not pursue.
pub fn pack_pursuit(success: BattleSuccess) -> Pursuit {
    match success {
        BattleSuccess::SniffAndLeave => Pursuit::Hold,
    }
}

/// The config handles both systems read, bundled so the systems stay inside Bevy's argument budget
/// (the `RaidConfigs` idiom this replaces).
#[derive(bevy::ecs::system::SystemParam)]
pub struct BattleConfigs<'w> {
    pub fauna: Res<'w, FaunaConfigHandle>,
    pub combat: Res<'w, CombatConfigHandle>,
    pub creatures: Res<'w, CreaturesConfigHandle>,
    pub equipment: Res<'w, EquipmentConfigHandle>,
    pub belief: Res<'w, BeliefConfigHandle>,
    /// The movement config: a pursuit compares paces off it.
    pub movement: Res<'w, crate::movement_config::MovementConfigHandle>,
    /// What leaders' help is read from.
    pub command: crate::leader_help::CommandReads<'w>,
}

/// **Units of each weapon in camp, per tier** — every weapon some wielder may hold, priced through
/// [`Weapon::from_config`], less the units a posted work party carries (a party's kit leaves with
/// it: `ceil(party hands / workers_per_unit)` of each item its row's kit uses).
pub fn camp_weapons(
    config: &EquipmentConfig,
    wear: &BandEquipment,
    allocation: &LaborAllocation,
) -> Vec<Weapon> {
    let mut away: BTreeMap<String, u32> = BTreeMap::new();
    for assignment in &allocation.assignments {
        let Some(party) = &assignment.party else {
            continue;
        };
        let kit = assignment.kit_choice(config);
        for item in kit.uses() {
            let per_unit = config
                .item(item)
                .map_or(1, |def| def.workers_per_unit.max(1));
            *away.entry(item.to_string()).or_default() += party.workers.div_ceil(per_unit);
        }
    }
    weapons_on_hand(config, wear, &away)
}

/// **THE WEAPONS THE CAMP'S STANDING WARRIORS WOULD DRAW FROM THE SHELF**, per item (#1077): the
/// muster's own draw ([`muster`], warriors first, best weapon first) run with no militia, over
/// [`camp_weapons`], so it is what [`resolve_battles`] would arm and never a second copy of the
/// rule. **The militia are not in it**: they are workers who pick up a weapon only in a fight, so a
/// weapon kept for them is spare. Whole units per item, tiers summed.
pub fn army_weapons_in_use(
    equipment: &EquipmentConfig,
    battle: &crate::combat_config::BattleConfig,
    wear: &BandEquipment,
    allocation: &LaborAllocation,
) -> BTreeMap<String, u32> {
    let weapons = camp_weapons(equipment, wear, allocation);
    let drawn = muster(&MusterInput {
        warriors: allocation.workers_on(&LaborTarget::Warrior) as f32,
        defence_share: UnitOrders::opening(battle).defence_share,
        workers_in_camp: 0.0,
        militia: 0.0,
        weapons: &weapons,
        bare: Bare {
            attack: 0.0,
            defense: 0.0,
        },
        army_order: Default::default(),
        front: Default::default(),
        pursuit: Default::default(),
        battle,
    });
    let mut in_use: BTreeMap<String, u32> = BTreeMap::new();
    for contingent in &drawn.army.contingents {
        if let Some(item) = &contingent.weapon {
            *in_use.entry(item.clone()).or_default() += contingent.standing().ceil() as u32;
        }
    }
    in_use
}

/// **WHAT A BAND'S MILITIA NEEDS OF THE SHELF** (#1077): one weapon per militiaman is something the
/// band needs, so a weapon kept for them is not spare. Struck by [`militia_weapon_need`].
#[derive(Debug, Clone, Default, PartialEq)]
pub struct MilitiaNeed {
    /// **Units of each item the militia draws** from the camp's shelf (the muster's draw with the
    /// militia, less the muster's draw with none).
    pub draw: BTreeMap<String, u32>,
    /// Militiamen no weapon on the shelf arms ([`Muster::militia_short`]): the muster's own figure.
    pub short: u32,
    /// **The least of each item the band keeps in hand**: the units away with posted parties, plus
    /// the army's draw, plus the militia's draw. A floor on the band's hands, never a sum with them.
    pub floor: BTreeMap<String, u32>,
}

impl MilitiaNeed {
    /// Whether the militia need anything at all.
    pub fn is_none(&self) -> bool {
        self.short == 0 && self.draw.is_empty()
    }
}

/// **THE MILITIA'S WEAPON NEED**, struck by the muster itself ([`muster`] over [`camp_weapons`]),
/// never a second copy of the rule. The draw is the muster's with the militia less its draw with
/// none; `short` is the militiamen no weapon arms, equal to the published `militiaShort` for a band
/// with no garrison. A weapon a worker also uses arms both, as the muster does. Militia `0` is no
/// need.
pub fn militia_weapon_need(
    equipment: &EquipmentConfig,
    battle: &crate::combat_config::BattleConfig,
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    wear: &BandEquipment,
    hq: HqHeads,
) -> MilitiaNeed {
    let camp = Camp::of(cohort, allocation, hq);
    let weapons = camp_weapons(equipment, wear, allocation);
    let orders = UnitOrders::opening(battle);
    let strike = |militia: f32| {
        muster(&MusterInput {
            warriors: camp.warriors,
            defence_share: orders.defence_share,
            workers_in_camp: camp.callable(),
            militia,
            weapons: &weapons,
            bare: Bare {
                attack: 0.0,
                defense: 0.0,
            },
            army_order: Default::default(),
            front: Default::default(),
            pursuit: Default::default(),
            battle,
        })
    };
    let drawn_by = |muster: &Muster, group_of: fn(&Muster) -> &BattleGroup| {
        let mut by_item: BTreeMap<String, u32> = BTreeMap::new();
        for contingent in &group_of(muster).contingents {
            if let Some(item) = &contingent.weapon {
                *by_item.entry(item.clone()).or_default() += contingent.standing().ceil() as u32;
            }
        }
        by_item
    };
    let with = strike(allocation.militia as f32);
    let without = strike(0.0);
    let army = drawn_by(&without, |m| &m.army);
    let mut draw = drawn_by(&with, |m| &m.militia);
    draw.retain(|_, units| *units > 0);
    let mut floor = army;
    for (item, units) in &draw {
        *floor.entry(item.clone()).or_default() += units;
    }
    let mut away: BTreeMap<String, u32> = BTreeMap::new();
    for assignment in &allocation.assignments {
        let Some(party) = &assignment.party else {
            continue;
        };
        for item in assignment.kit_choice(equipment).uses() {
            let per_unit = equipment
                .item(item)
                .map_or(1, |def| def.workers_per_unit.max(1));
            *away.entry(item.to_string()).or_default() += party.workers.div_ceil(per_unit);
        }
    }
    for (item, units) in away {
        *floor.entry(item).or_default() += units;
    }
    MilitiaNeed {
        draw,
        short: with.militia_short.max(0.0).ceil() as u32,
        floor,
    }
}

/// **Every wielded weapon a ledger holds**, per item and tier, less `away` units per item. The
/// marching party's kit is its own ledger with nothing away.
pub fn weapons_on_hand(
    config: &EquipmentConfig,
    wear: &BandEquipment,
    away: &BTreeMap<String, u32>,
) -> Vec<Weapon> {
    let items: BTreeSet<&str> = KitJob::WIELDERS
        .iter()
        .flat_map(|wielder| config.weapons_for(*wielder))
        .collect();
    let mut weapons = Vec::new();
    for item in items {
        let mut gone = away.get(item).copied().unwrap_or(0);
        let mut by_tier: BTreeMap<&str, u32> = BTreeMap::new();
        for batch in wear.batches_of(item) {
            *by_tier.entry(batch.tier.as_str()).or_default() += batch.count;
        }
        for (tier, count) in by_tier {
            let taken = gone.min(count);
            gone -= taken;
            if count > taken {
                weapons.push(Weapon::from_config(
                    config,
                    item,
                    tier,
                    (count - taken) as f32,
                ));
            }
        }
    }
    weapons
}

/// **Before labor: the militia of a carried-over battle leave the labor pool.** A battle that began
/// on an earlier turn is still being fought, so the militia it called are in it, not at work; the
/// count is stamped on the allocation for `advance_labor_allocation` to net out of its pool and
/// cleared by [`resolve_battles`] at the turn's end.
pub fn muster_carried_battles(
    battles: Res<Battles>,
    tick: Res<SimulationTick>,
    mut bands: Query<(&BandId, &mut LaborAllocation), With<ResidentBand>>,
) {
    for (band_id, mut allocation) in &mut bands {
        allocation.militia_in_battle = battles
            .at_camp(*band_id)
            .filter(|battle| battle.started_turn < tick.0)
            .and_then(|battle| battle.group(GroupKind::Militia))
            .map_or(0, |militia| militia.standing().ceil() as u32);
    }
}

/// The rollback-stable seed of one battle's turn: `(map_seed, tick, battle id)`, mixed with the
/// round and the call inside the engine.
pub(super) fn battle_seed(map_seed: u64, tick: u64, id: BattleId) -> u64 {
    let mut hasher = crate::hashing::FnvHasher::new();
    std::hash::Hash::hash(&id.0, &mut hasher);
    map_seed ^ tick ^ std::hash::Hasher::finish(&hasher)
}

/// What one battle did to one band this turn, summed over its rounds.
#[derive(Debug, Default, Clone, Copy)]
pub(super) struct TurnTotals {
    pub(super) people_killed: f32,
    pub(super) people_wounded: f32,
    /// Of `people_wounded`, the warriors of the army group.
    pub(super) army_wounded: f32,
    /// Of `people_killed`, the warriors of the army group.
    pub(super) army_killed: f32,
    pub(super) pack_killed: f32,
    pub(super) pack_wounded: f32,
    /// The marching units' dead and wounded this turn, across every attacking people.
    pub(super) unit_killed: f32,
    pub(super) unit_wounded: f32,
}

impl TurnTotals {
    pub(super) fn of(reports: &[RoundReport]) -> Self {
        let mut totals = Self::default();
        for report in reports {
            for loss in &report.losses {
                match loss.kind {
                    GroupKind::Army | GroupKind::Militia => {
                        totals.people_killed += loss.killed;
                        totals.people_wounded += loss.wounded;
                        if loss.kind == GroupKind::Army {
                            totals.army_wounded += loss.wounded;
                            totals.army_killed += loss.killed;
                        }
                    }
                    GroupKind::Pack => {
                        totals.pack_killed += loss.killed;
                        totals.pack_wounded += loss.wounded;
                    }
                    // A marching unit's dead come off its own party, not the camp.
                    GroupKind::Unit => {
                        totals.unit_killed += loss.killed;
                        totals.unit_wounded += loss.wounded;
                    }
                }
            }
            totals.people_killed += report.hidden_killed;
            totals.people_wounded += report.hidden_wounded;
        }
        totals
    }

    /// The other side's dead and wounded this turn, as the camp reads them: the pack's bodies or
    /// the marching units' soldiers.
    pub(super) fn theirs(&self) -> (f32, f32) {
        (
            self.pack_killed + self.unit_killed,
            self.pack_wounded + self.unit_wounded,
        )
    }
}

/// The `killed= wounded= theirs_killed= theirs_wounded=` tokens every `BattleRound` line carries,
/// from the receiving people's point of view: its own dead and wounded this turn, then the other
/// side's. Whole people, written as integers.
pub(super) fn round_tally(killed: f32, wounded: f32, theirs: (f32, f32)) -> String {
    format!(
        "killed={} wounded={} theirs_killed={} theirs_wounded={}",
        killed.round() as u32,
        wounded.round() as u32,
        theirs.0.round() as u32,
        theirs.1.round() as u32
    )
}

/// **Record the camp's last battle on its cohort** (#975), after a turn's casualties are applied. The
/// figures are read off the battle's own cumulative ledgers (Army and Militia groups plus the hidden
/// people), so the same battle id accumulates across rounds and turns by construction and a new id
/// replaces the record. `wounded_now` says whether this turn wounded anyone, which is what moves the
/// heal turn.
pub fn record_last_camp_battle(
    cohort: &mut PopulationCohort,
    battle: &Battle,
    tick: u64,
    wounded_now: bool,
    war: &WarConfig,
) {
    let mut record = LastCampBattle {
        battle: battle.id.0,
        turn: tick,
        killed: battle.hidden_killed.round() as u32,
        wounded: battle.hidden_wounded.round() as u32,
        militia_killed: 0,
        militia_wounded: 0,
        heal_turn: tick,
    };
    for group in &battle.groups {
        match group.kind {
            GroupKind::Army | GroupKind::Militia => {
                record.killed += group.killed.round() as u32;
                record.wounded += group.wounded.round() as u32;
                if group.kind == GroupKind::Militia {
                    record.militia_killed += group.killed.round() as u32;
                    record.militia_wounded += group.wounded.round() as u32;
                }
            }
            GroupKind::Pack | GroupKind::Unit => {}
        }
    }
    let healed_at = tick + u64::from(crate::wounds::wound_clock(war.wound_heal_turns));
    record.heal_turn = match cohort.last_camp_battle {
        Some(before) if before.battle == record.battle && !wounded_now => before.heal_turn,
        _ if wounded_now => healed_at,
        _ => tick,
    };
    cohort.last_camp_battle = Some(record);
}

/// What the witness pass reads beyond the battle system's own params, bundled to stay inside Bevy's
/// argument budget.
#[derive(bevy::ecs::system::SystemParam)]
pub struct WitnessParams<'w, 's> {
    /// What each people can see now: the unit pass's surprise test and the witness test both read it.
    visibility: Option<Res<'w, crate::visibility::VisibilityLedger>>,
    registry: Option<Res<'w, crate::orders::FactionRegistry>>,
    names: Option<Res<'w, crate::faction_names::FactionNames>>,
    band_name_rows: Query<'w, 's, (&'static BandId, &'static crate::components::BandName)>,
    /// The recon skirmishes the pass fought, handed to the hostility system.
    skirmish_queue: Option<ResMut<'w, crate::hostility::SkirmishQueue>>,
}

/// What the unit pass reads of detached parties, bundled for the same reason.
#[derive(bevy::ecs::system::SystemParam)]
pub struct PartyWalkParams<'w, 's> {
    ids: Query<'w, 's, PartyIds>,
    marched: Option<Res<'w, crate::war::MarchedThisTurn>>,
}

/// What the battle system reads and writes of one band.
pub(super) type CampParts = (
    Entity,
    &'static BandId,
    &'static mut PopulationCohort,
    &'static mut LaborAllocation,
    Option<&'static mut BandEquipment>,
);

/// **The headquarters heads in a band's levy row**: those on the camp's hex and those elsewhere.
/// They never fight and are never called to the militia; those elsewhere are not in camp.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct HqHeads {
    pub home: u32,
    pub away: u32,
}

impl HqHeads {
    pub fn total(self) -> u32 {
        self.home + self.away
    }

    /// The heads of `band`'s headquarters, its row and camp as given.
    pub fn of(
        oob: Option<&OrderOfBattle>,
        band: BandId,
        row: u32,
        camp: Option<bevy::math::UVec2>,
    ) -> Self {
        let mut out = Self::default();
        let Some(oob) = oob else {
            return out;
        };
        let rows = BTreeMap::from([(band, row)]);
        for unit in oob.units.values() {
            let Some(headquarters) = unit.headquarters.as_ref().filter(|h| h.band == band) else {
                continue;
            };
            let people = oob.headquarters_people(unit.id, &rows);
            if camp == Some(headquarters.tile) {
                out.home += people;
            } else {
                out.away += people;
            }
        }
        out
    }
}

/// The people a camp can field right now.
pub(super) struct Camp {
    pub(super) working: f32,
    /// The fighting soldiers standing in the camp: the camp band's own, until a garrison is set.
    pub(super) warriors: f32,
    /// The camp band's own fighting warriors, wherever they stand: they are not workers in camp.
    own_row: f32,
    /// Workers away in posted work parties — not in camp.
    posted: f32,
    /// Headquarters people of this band (in its levy row, not soldiers).
    hq: HqHeads,
}

impl Camp {
    pub(super) fn of(cohort: &PopulationCohort, allocation: &LaborAllocation, hq: HqHeads) -> Self {
        // Who can fight: the wounded and the unfit are out, through the cohort's one fighting pool.
        let working = cohort.fight_pool_scalar().to_f32();
        let own_row = cohort.fighting_warriors(
            allocation
                .workers_on(&LaborTarget::Warrior)
                .saturating_sub(hq.total()),
        );
        Self {
            hq,
            working,
            warriors: own_row,
            own_row,
            posted: allocation
                .assignments
                .iter()
                .filter_map(|row| row.party.as_ref())
                .map(|party| party.workers as f32)
                .sum(),
        }
    }

    /// This camp with the soldiers standing in it (`garrison::force_at`) as its army.
    pub(super) fn garrisoned(mut self, force: &Force) -> Self {
        self.warriors = force.warriors;
        self
    }

    pub(super) fn in_camp(&self) -> f32 {
        (self.working - self.own_row - self.posted - self.hq.away as f32).max(0.0)
    }

    /// Those in camp the militia may be called from.
    fn callable(&self) -> f32 {
        (self.in_camp() - self.hq.home as f32).max(0.0)
    }
}

/// **The camp's muster as it stands**: the army and the militia its Warrior card calls, armed from
/// `weapons`. The one call the opening of a battle and the wire's preview both make, so the card shows
/// what a battle would field.
pub(super) fn camp_muster(
    camp: &Camp,
    allocation: &LaborAllocation,
    orders: UnitOrders,
    weapons: &[Weapon],
    bare: Bare,
    battle: &crate::combat_config::BattleConfig,
) -> Muster {
    muster(&MusterInput {
        warriors: camp.warriors,
        defence_share: orders.defence_share,
        workers_in_camp: camp.callable(),
        militia: allocation.militia as f32,
        weapons,
        bare,
        army_order: Default::default(),
        front: orders.front,
        pursuit: orders.pursue,
        battle,
    })
}

/// **Where a preview's army and weapons come from**: the band's own shelf, or the garrison the
/// order of battle stations in the camp (`garrison::force_at`).
#[derive(Clone, Copy)]
pub enum CampKit<'a> {
    Own(Option<&'a BandEquipment>),
    Garrison(&'a Force),
}

/// **What the camp would field if the pack came now** - the Warrior card's readout. Armed from the
/// camp's own weapons ([`camp_weapons`]), so it is what [`resolve_battles`] would muster.
#[allow(clippy::too_many_arguments)]
pub fn camp_preview(
    equipment: &EquipmentConfig,
    battle: &crate::combat_config::BattleConfig,
    person: crate::combat::CombatStats,
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    orders: UnitOrders,
    kit: CampKit<'_>,
    hq: HqHeads,
) -> Muster {
    let camp = Camp::of(cohort, allocation, hq);
    let (weapons, camp) = match kit {
        CampKit::Garrison(force) => (force.weapons.clone(), camp.garrisoned(force)),
        CampKit::Own(wear) => (
            wear.map(|wear| camp_weapons(equipment, wear, allocation))
                .unwrap_or_default(),
            camp,
        ),
    };
    camp_muster(
        &camp,
        allocation,
        orders,
        &weapons,
        Bare {
            attack: person.attack,
            defense: person.defense,
        },
        battle,
    )
}

/// **The weapons and the warriors a camp's Strength is read over**: the band's own shelf and
/// Warrior row, or, when the order of battle stations soldiers in the camp, the garrison standing
/// there (`garrison::force_at`) with the weapons it carries - the same split [`camp_preview`] makes.
fn standing_stock(
    equipment: &EquipmentConfig,
    allocation: &LaborAllocation,
    kit: CampKit<'_>,
    hq: HqHeads,
) -> (Vec<Weapon>, u32) {
    match kit {
        CampKit::Garrison(force) => (
            force.weapons.clone(),
            force.warriors.max(0.0).floor() as u32,
        ),
        CampKit::Own(wear) => (
            wear.map(|wear| camp_weapons(equipment, wear, allocation))
                .unwrap_or_default(),
            allocation
                .workers_on(&LaborTarget::Warrior)
                .saturating_sub(hq.total()),
        ),
    }
}

/// **A camp's Strength** — the home guard's warriors on the roll (the wounded included: they are
/// still on it) plus the militia the muster preview would field, armed best-first from the camp's
/// own weapons ([`camp_weapons`]), warriors first. Read from the same inputs [`camp_preview`] is, so
/// the card's Strength and the preview's headcounts cannot disagree.
#[allow(clippy::too_many_arguments)]
pub fn camp_strength_of(
    equipment: &EquipmentConfig,
    battle: &crate::combat_config::BattleConfig,
    person: crate::combat::CombatStats,
    tuning: &crate::combat::CombatTuning,
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    orders: UnitOrders,
    kit: CampKit<'_>,
    hq: HqHeads,
) -> f32 {
    let (weapons, warriors) = standing_stock(equipment, allocation, kit, hq);
    let muster = camp_preview(
        equipment, battle, person, cohort, allocation, orders, kit, hq,
    );
    let militia = muster.militia.start_count.max(0.0).floor() as u32;
    super::strength::camp_strength(warriors, militia, &weapons, &person, tuning)
}

/// **A camp's home-guard Strength** - the home Squads' warriors on the roll alone, armed best-first
/// from the camp's own weapons ([`camp_weapons`]), no militia: what "Send the Squad out" sends. The
/// same function and inputs as [`camp_strength_of`] with the militia left at home.
pub fn guard_strength_of(
    equipment: &EquipmentConfig,
    person: crate::combat::CombatStats,
    tuning: &crate::combat::CombatTuning,
    allocation: &LaborAllocation,
    kit: CampKit<'_>,
    hq: HqHeads,
) -> f32 {
    let (weapons, warriors) = standing_stock(equipment, allocation, kit, hq);
    super::strength::camp_strength(warriors, 0, &weapons, &person, tuning)
}

/// **The force a camp fields**, read off every band's Warrior row and shelf and the order of
/// battle's stations (`garrison::force_at`). The one answer the muster, the carried rounds and the
/// Warrior card's preview share.
pub(super) fn garrison_of(
    camp: BandId,
    oob: Option<&OrderOfBattle>,
    bands: &Query<CampParts, With<ResidentBand>>,
    equipment: &EquipmentConfig,
) -> Force {
    let mut homes = Homes::default();
    for (_, id, cohort, alloc, _) in bands.iter() {
        let row = alloc.workers_on(&LaborTarget::Warrior);
        let soldiers = raised_row(oob, *id, alloc);
        homes.push(*id, row, cohort.fighting_warriors(soldiers));
    }
    let deployed = deployment(oob, &homes);
    let weapons_of = |band: BandId| -> Vec<Weapon> {
        bands
            .iter()
            .find(|(_, id, ..)| **id == band)
            .and_then(|(_, _, _, alloc, gear)| {
                gear.map(|gear| camp_weapons(equipment, gear, alloc))
            })
            .unwrap_or_default()
    };
    let mut force = force_at(camp, &deployed, &weapons_of);
    force.units = units_at(camp, oob, &homes);
    force
}

/// **A band's skill belongs to the band that raised the soldiers.** Each band settles its army
/// skill against the fighting soldiers of its own Warrior row, wherever they stand (home, stationed
/// or walking), so a camp's garrison headcount never moves a skill.
pub(super) fn settle_raised_skill(
    bands: &mut Query<CampParts, With<ResidentBand>>,
    oob: Option<&OrderOfBattle>,
) {
    for (_, id, cohort, mut alloc, _) in bands.iter_mut() {
        let raised = cohort.fighting_warriors(raised_row(oob, *id, &alloc));
        alloc.skill.settle_headcount(raised);
    }
}

/// A band's levy row less its headquarters people: the soldiers it raised.
pub(super) fn raised_row(
    oob: Option<&OrderOfBattle>,
    band: BandId,
    allocation: &LaborAllocation,
) -> u32 {
    let row = allocation.workers_on(&LaborTarget::Warrior);
    oob.map_or(row, |tree| tree.soldier_row(band, row))
}

/// The homes whose soldiers `force` fields, with their heads; an empty garrison is the camp's own.
fn skill_origins(camp: BandId, force: &Force) -> Vec<(BandId, u32)> {
    if force.parts.iter().any(|(_, heads)| *heads > 0) {
        force.parts.clone()
    } else {
        vec![(camp, 1)]
    }
}

/// **The army skill a camp fights at**: each origin's soldiers fight at their home band's skill, so
/// it is the soldier-weighted mean of the origins' levels.
pub(super) fn army_skill_mix(
    bands: &Query<CampParts, With<ResidentBand>>,
    camp: BandId,
    force: &Force,
) -> f32 {
    let origins = skill_origins(camp, force);
    let total: f32 = origins.iter().map(|(_, heads)| *heads as f32).sum();
    let weighted: f32 = origins
        .iter()
        .map(|(home, heads)| {
            let skill = bands
                .iter()
                .find(|(_, id, ..)| **id == *home)
                .map_or(0.0, |(_, _, _, alloc, _)| alloc.skill.army);
            skill * *heads as f32
        })
        .sum();
    weighted / total
}

/// **A band's share of what a fight taught**: its skill is the average of all its raised soldiers
/// (`raised`), so when `fought` of them fought it moves by `change x fought / raised`. A band with
/// none raised has nothing to credit.
pub(super) fn scaled_skill_change(change: f32, fought: f32, raised: f32) -> f32 {
    if raised <= 0.0 {
        return 0.0;
    }
    change * fought.min(raised) / raised
}

/// **Hand a fight's army skill change back to the soldiers who fought.** The camp's group moved by
/// `change`; each origin band's level moves by `change x fought / raised` (`scaled_skill_change`),
/// where `fought` is the heads it fielded here and `raised` its fighting Warrior row, so a band
/// whose Squad stayed home is credited only for the part that went.
pub(super) fn credit_army_skill(
    bands: &mut Query<CampParts, With<ResidentBand>>,
    camp: BandId,
    force: &Force,
    change: f32,
    skill_max: f32,
    oob: Option<&OrderOfBattle>,
) {
    for (home, fought) in skill_origins(camp, force) {
        if let Some((_, _, cohort, mut alloc, _)) =
            bands.iter_mut().find(|(_, id, ..)| **id == home)
        {
            let raised = cohort.fighting_warriors(raised_row(oob, home, &alloc));
            let share = scaled_skill_change(change, fought as f32, raised);
            alloc.skill.army = (alloc.skill.army + share).clamp(0.0, skill_max);
        }
    }
}

/// What [`settle_camp`] needs besides the battle.
pub(super) struct Settle<'a> {
    pub(super) equipment: &'a EquipmentConfig,
    pub(super) belief: &'a crate::belief_config::BeliefConfig,
    pub(super) wound_turns: u32,
    pub(super) camp_pos: UVec2,
}

/// **Put a turn's losses and wear where they belong.** The army's dead and wounded are whole people
/// shared over the homes that fielded it (`Force::split_losses`) and come off those cohorts; the
/// camp's militia and hidden people come off the camp's own. Weapon wear lands on the shelf each
/// item was drawn from. Every death credits belief at the camp.
pub(super) fn settle_camp(
    bands: &mut Query<CampParts, With<ResidentBand>>,
    camp: BandId,
    force: &Force,
    reports: &[RoundReport],
    totals: &TurnTotals,
    settle: &Settle,
    belief: &mut BeliefRegistry,
) {
    let (_, _, foreign) = force.split_losses(
        camp,
        totals.army_killed.round() as u32,
        totals.army_wounded.round() as u32,
    );
    let foreign_killed: f32 = foreign.iter().map(|(_, killed, _)| *killed as f32).sum();
    let foreign_wounded: f32 = foreign.iter().map(|(_, _, wounded)| *wounded as f32).sum();
    let mut wear: BTreeMap<(BandId, String), f32> = BTreeMap::new();
    for tally in reports
        .iter()
        .flat_map(|report| &report.strikes)
        .filter(|tally| tally.group != GroupKind::Unit)
    {
        let Some(item) = tally.weapon.as_deref() else {
            continue;
        };
        for (source, strikes) in force.strike_wear(camp, tally.group, item, tally.strikes) {
            *wear.entry((source, item.to_string())).or_default() += strikes;
        }
    }
    let clock = crate::wounds::wound_clock(settle.wound_turns);
    for (_, id, mut cohort, _, gear) in bands.iter_mut() {
        let own = *id == camp;
        let share = foreign.iter().find(|(home, _, _)| home == id);
        if let Some(mut gear) = gear {
            for ((source, item), strikes) in &wear {
                if source == id {
                    gear.wear_item_in_battle(settle.equipment, item, WearQuantum::Strike, *strikes);
                }
            }
        }
        let (killed, wounded, army_wounded) = if own {
            (
                totals.people_killed - foreign_killed,
                totals.people_wounded - foreign_wounded,
                totals.army_wounded - foreign_wounded,
            )
        } else if let Some((_, killed, wounded)) = share {
            (*killed as f32, *wounded as f32, *wounded as f32)
        } else {
            continue;
        };
        let died = cohort.apply_combat_casualties(scalar_from_f32(killed));
        cohort.apply_wounded(
            scalar_from_f32(wounded),
            scalar_from_f32(army_wounded),
            clock,
        );
        belief.credit_deaths(settle.camp_pos, died.to_f32(), settle.belief);
    }
}

/// The feed line for one band, with the band id on it.
pub(super) fn line(
    tick: u64,
    kind: CommandEventKind,
    faction: crate::orders::FactionId,
    band: BandId,
    label: String,
    detail: String,
) -> CommandEventEntry {
    CommandEventEntry::new(tick, kind, faction, label, Some(detail)).with_band(band)
}

/// **Open a battle** at `camp` against the first pack that has reached it: a carnivore whose species
/// `aggression > 0` that has **set off for this band** (`Herd::raid_target`) and **stands on the camp's
/// tile**: a pack attacks by moving onto it, so reach is its movement and nothing else. A pack that has
/// not set off never opens one, even standing on the camp.
fn find_attacker<'a>(
    herds: &'a HerdRegistry,
    fauna: &'a crate::fauna_config::FaunaConfig,
    band: BandId,
    camp: UVec2,
) -> Option<(usize, &'a SpeciesDef)> {
    herds.herds.iter().enumerate().find_map(|(index, herd)| {
        let def = fauna.species_by_display(&herd.species)?;
        let reaches = def.diet == Diet::Carnivore
            && herd.raid_target == Some(band)
            && def.aggression > 0.0
            && def.body_mass > 0.0
            && herd.biomass >= def.body_mass.min(f32::MAX)
            && herd.current_pos == camp;
        reaches.then_some((index, def))
    })
}

/// Every band and party with its durable id (a recon party is chased by it; only a party answers
/// the `parties` query it is looked up in).
type PartyIds = (Entity, &'static BandId);

/// **The peoples that fought a battle**: the camp's owner, and a marching unit's people. A pack
/// has no people, so a battle against one credits the camp's alone.
fn fighting_factions(
    battle: &Battle,
    army: &OrderOfBattle,
    bands: &Query<CampParts, With<ResidentBand>>,
) -> std::collections::BTreeSet<crate::FactionId> {
    let mut factions = std::collections::BTreeSet::new();
    if let super::BattleSite::Camp(band) = battle.site {
        factions.extend(
            bands
                .iter()
                .find(|(_, id, ..)| **id == band)
                .map(|(_, _, cohort, ..)| cohort.faction),
        );
    }
    if let super::Attacker::Unit { faction, .. } = &battle.attacker {
        factions.insert(*faction);
    }
    for unit in battle.groups.iter().filter_map(|group| group.unit) {
        factions.extend(army.get(unit).map(|found| found.faction));
    }
    factions
}

/// **Resolve every camp's battle for the turn.** Runs after labor, where the raid did.
#[allow(clippy::too_many_arguments)]
pub fn resolve_battles(
    mut herds: ResMut<HerdRegistry>,
    mut battles: ResMut<Battles>,
    mut army: Option<ResMut<OrderOfBattle>>,
    configs: BattleConfigs,
    sim_config: Res<SimulationConfig>,
    tick: Res<SimulationTick>,
    mut event_log: ResMut<CommandEventLog>,
    tiles: Query<&Tile>,
    tile_registry: Res<TileRegistry>,
    graze: Option<Res<GrazeRegistry>>,
    mut bands: Query<CampParts, With<ResidentBand>>,
    mut belief: ResMut<BeliefRegistry>,
    mut parties: Query<PartyParts, Without<ResidentBand>>,
    party_walks: PartyWalkParams,
    army_config: Option<Res<crate::army_config::ArmyConfigHandle>>,
    mut witness: WitnessParams,
) {
    let skirmishes = std::cell::RefCell::new(Vec::new());
    let recon_parties: BTreeMap<BandId, Entity> = party_walks
        .ids
        .iter()
        .map(|(entity, id)| (*id, entity))
        .collect();
    let marched = party_walks
        .marched
        .as_deref()
        .map_or_else(BTreeSet::new, |walked| walked.0.clone());
    let fauna = configs.fauna.get();
    let combat = configs.combat.get();
    let tuning = combat.tuning();
    let person = configs.creatures.get().person();
    let equipment = configs.equipment.get();
    let belief_cfg = configs.belief.get();
    let grid = MovementGrid {
        width: sim_config.grid_size.x,
        wrap: sim_config.map_topology.wrap_horizontal,
    };
    let map_seed = sim_config.map_seed;
    let tick = tick.0;
    let grid_height = sim_config.grid_size.y.max(1);
    let empty_graze = GrazeRegistry::default();
    let graze = graze.as_deref().unwrap_or(&empty_graze);

    // A battle that ended on an earlier turn has been published; credit the peoples that fought
    // it toward the next size of unit they learn (once), then drop it. **A camp battle whose camp
    // is still occupied stays** (and is published again as it settled), so the victory choice on
    // the battle panel stays reachable for the whole wait.
    if let (Some(army), Some(army_config)) = (army.as_deref_mut(), army_config.as_deref()) {
        let config = army_config.get();
        for battle in battles
            .by_id
            .values()
            .filter(|b| b.outcome.is_some() && !b.carried)
        {
            for faction in fighting_factions(battle, army, &bands) {
                army.register_battle(faction, &config);
            }
        }
    }
    let occupied: BTreeSet<BandId> = army.as_deref().map_or_else(BTreeSet::new, occupied_camps);
    battles.by_id.retain(|_, battle| {
        battle.outcome.is_none()
            || battle
                .site
                .camp()
                .is_some_and(|camp| occupied.contains(&camp))
    });
    for battle in battles.by_id.values_mut() {
        battle.carried |= battle.outcome.is_some();
    }

    // **Skill belongs to the band that raised the soldiers**: settled before any battle reads it.
    settle_raised_skill(&mut bands, army.as_deref());

    // **What leaders add this turn**, from where everyone stands now.
    let leads = army.as_deref().map_or_else(Default::default, |tree| {
        let mut standing = crate::leader_help::Standing::default();
        for (_, id, cohort, allocation, _) in bands.iter() {
            if let Ok(tile) = tiles.get(cohort.current_tile) {
                standing.camps.insert(*id, (cohort.faction, tile.position));
            }
            standing
                .rows
                .insert(*id, allocation.workers_on(&LaborTarget::Warrior));
        }
        for (_, expedition, cohort, _) in parties.iter() {
            if let crate::components::ExpeditionMission::Attack { unit, .. } = &expedition.mission {
                if let Ok(tile) = tiles.get(cohort.current_tile) {
                    standing.parties.insert(*unit, tile.position);
                }
            }
        }
        configs.command.leads(
            tree,
            crate::leader_help::WordGrid {
                width: grid.width,
                height: grid_height,
                wrap: grid.wrap,
            },
            standing,
            crate::leader_help::shaken_units(Some(&battles)),
        )
    });

    // **Marching units fight first**: a camp whose battle has a marching attacker is settled here
    // and left alone below; a unit at a camp already in a pack battle waits.
    if let Some(tree) = army.as_deref_mut() {
        resolve_unit_battles(
            &UnitPass {
                configs: &configs,
                grid,
                map_seed,
                tick,
                visibility: witness.visibility.as_deref(),
                recon_parties: &recon_parties,
                marched: &marched,
                leads: &leads,
                skirmishes: &skirmishes,
            },
            &mut battles,
            tree,
            &mut bands,
            &mut parties,
            &tiles,
            &mut belief,
            &mut event_log,
        );
        let band_names: BTreeMap<BandId, String> = witness
            .band_name_rows
            .iter()
            .map(|(id, name)| (*id, name.0.clone()))
            .collect();
        let camps: BTreeMap<BandId, crate::snapshot::battles::CampInfo> = bands
            .iter()
            .map(|(_, band_id, cohort, ..)| {
                (
                    *band_id,
                    crate::snapshot::battles::CampInfo {
                        faction: cohort.faction,
                        name: band_names.get(band_id).cloned().unwrap_or_default(),
                        tile: tiles.get(cohort.current_tile).ok().map(|t| t.position),
                    },
                )
            })
            .collect();
        file_witness_lines(
            &WitnessWorld {
                tick,
                peoples: witness
                    .registry
                    .as_deref()
                    .map_or(&[], |registry| registry.factions()),
                names: witness.names.as_deref(),
                camps: &camps,
                fog_enabled: sim_config.fog_enabled,
                visibility: witness.visibility.as_deref(),
            },
            &battles,
            tree,
            &mut event_log,
        );
    }

    let mut order: Vec<(BandId, Entity)> = bands
        .iter()
        .map(|(entity, band_id, ..)| (*band_id, entity))
        .collect();
    order.sort();

    for (band_id, entity) in order {
        // **The soldiers standing in this camp**, wherever their home band is.
        let force = garrison_of(band_id, army.as_deref(), &bands, &equipment);
        let army_before = army_skill_mix(&bands, band_id, &force);
        let Ok((_, _, cohort, mut alloc, _)) = bands.get_mut(entity) else {
            continue;
        };
        // The militia stamp lives for one labor pass; this system resets it.
        alloc.militia_in_battle = 0;
        let Ok(camp_pos) = tiles.get(cohort.current_tile).map(|t| t.position) else {
            continue;
        };
        let faction = cohort.faction;
        let hq = HqHeads::of(
            army.as_deref(),
            band_id,
            alloc.workers_on(&LaborTarget::Warrior),
            Some(camp_pos),
        );
        let camp = Camp::of(&cohort, &alloc, hq).garrisoned(&force);
        if camp.working <= 0.0 {
            continue;
        }
        // Carry on a battle already fought, else open one if a pack has reached the camp.
        let carried = battles.at_camp(band_id).map(|battle| battle.id);
        // A battle with a marching attacker was fought above.
        if carried.is_some_and(|id| matches!(battles.by_id[&id].attacker, Attacker::Unit { .. })) {
            continue;
        }
        let mut militia_short = 0.0;
        let battle_id = if let Some(id) = carried {
            id
        } else {
            let Some((index, def)) = find_attacker(&herds, &fauna, band_id, camp_pos) else {
                // **The army trains in peace**: a turn with no battle at the camp.
                alloc.skill.train_in_peace(&combat.battle);
                continue;
            };
            let herd = &herds.herds[index];
            let weapons = force.weapons.clone();
            // The orders the army group opens with are the band's Home unit's effective set.
            let mustered = camp_muster(
                &camp,
                &alloc,
                army.as_deref().map_or_else(
                    || UnitOrders::opening(&combat.battle),
                    |tree| tree.camp_orders(band_id, &combat.battle),
                ),
                &weapons,
                Bare {
                    attack: person.attack,
                    defense: person.defense,
                },
                &combat.battle,
            );
            militia_short = mustered.militia_short;
            let mut pack = pack_group(herd.biomass / def.body_mass, def.combat);
            pack.pursuit = pack_pursuit(def.battle_success);
            pack.break_point = def.break_point;
            let mut groups = mustered.into_groups();
            groups.push(pack);
            // **Surprise** is asked of one function: the camp is surprised if the attacker's tiles
            // at the end of the turn before were outside its faction's sight.
            let surprised = is_surprised(
                &WorldView {
                    visibility: witness.visibility.as_deref(),
                },
                faction,
                &[herd.previous_pos],
            );
            let id = battles.begin(band_id, herd.id.clone(), tick, groups);
            if let Some(opened) = battles.by_id.get_mut(&id) {
                opened.surprise.defence = surprised;
                opened.defenders = force.units.clone();
            }
            let battle = &battles.by_id[&id];
            event_log.push(line(
                tick,
                CommandEventKind::BattleStarted,
                faction,
                band_id,
                format!(
                    "{} attack the camp",
                    capitalize_first(def.animal_plural_or())
                ),
                format!(
                    "band={} battle={} army={:.3} militia={:.3} pack={:.3} species={}",
                    band_id.0,
                    id.0,
                    battle.group(GroupKind::Army).map_or(0.0, |g| g.start_count),
                    battle
                        .group(GroupKind::Militia)
                        .map_or(0.0, |g| g.start_count),
                    battle.group(GroupKind::Pack).map_or(0.0, |g| g.start_count),
                    def.display_name
                ),
            ));
            id
        };

        let Some(battle) = battles.by_id.get_mut(&battle_id) else {
            continue;
        };
        let Some(herd_index) = herds
            .herds
            .iter()
            .position(|h| Some(h.id.as_str()) == battle.attacker.herd())
        else {
            end_battle(
                battle,
                BattleOutcome::CampHeld,
                "The pack is gone",
                tick,
                faction,
                band_id,
                &mut event_log,
            );
            if let Some(tree) = army.as_deref_mut() {
                record_defenders_battle(tick, battle, tree);
            }
            continue;
        };
        let Some(def) = fauna.species_by_display(&herds.herds[herd_index].species) else {
            continue;
        };
        if militia_short > 0.0 {
            event_log.push(line(
                tick,
                CommandEventKind::MilitiaShort,
                faction,
                band_id,
                "Some of the militia have no weapon".to_string(),
                format!(
                    "band={} battle={} short={:.3}",
                    band_id.0, battle_id.0, militia_short
                ),
            ));
        }

        // Everyone in camp who is neither army nor militia is hidden.
        let militia_standing = battle
            .group(GroupKind::Militia)
            .map_or(0.0, BattleGroup::standing);
        let hidden = (camp.in_camp() - militia_standing).max(0.0);
        let ctx = RoundContext {
            bodies: Bodies {
                people: person,
                pack: def.combat,
            },
            combat: &tuning,
            battle: &combat.battle,
            movement: crate::movement::MovementTuning::from_config(&configs.movement.get()),
            camp: camp_pos,
            pack_speed: def.speed,
            hidden,
            seed: battle_seed(map_seed, tick, battle_id),
            turn: tick,
            people_tire_rate: configs.creatures.get().person_tire_rate(),
            pack_tire_rate: def.tire_rate,
        };
        // **Overnight**: a battle carried from an earlier turn has rested since its last round.
        if battle.started_turn < tick {
            rest_overnight(battle, &combat.battle);
        }
        // The band's skill is the authority; the groups work on a copy for the turn's rounds.
        for group in &mut battle.groups {
            group.skill = match group.kind {
                GroupKind::Army => army_before,
                GroupKind::Militia => alloc.skill.militia,
                GroupKind::Pack | GroupKind::Unit => 0.0,
            };
            group.lead = match group.kind {
                GroupKind::Army => leads.group(&force.units),
                GroupKind::Militia | GroupKind::Pack | GroupKind::Unit => Default::default(),
            };
        }
        let reports = fight_turn(battle, &ctx);
        let mut army_after = army_before;
        for group in &battle.groups {
            match group.kind {
                GroupKind::Army => army_after = group.skill,
                GroupKind::Militia => alloc.skill.militia = group.skill,
                GroupKind::Pack | GroupKind::Unit => {}
            }
        }
        credit_army_skill(
            &mut bands,
            band_id,
            &force,
            army_after - army_before,
            combat.battle.skill_max,
            army.as_deref(),
        );
        let totals = TurnTotals::of(&reports);

        // The pack's dead come off the herd's biomass — what closes #851.
        let herd = &mut herds.herds[herd_index];
        herd.biomass = (herd.biomass - totals.pack_killed * def.body_mass).max(0.0);

        // The dead, the wounded and the wear go to the shelves and cohorts that fielded the army.
        settle_camp(
            &mut bands,
            band_id,
            &force,
            &reports,
            &totals,
            &Settle {
                equipment: &equipment,
                belief: &belief_cfg,
                wound_turns: combat.war.wound_heal_turns,
                camp_pos,
            },
            &mut belief,
        );
        // Record the camp's last battle on its own cohort (#975), after the casualties settle.
        if let Ok((_, _, mut cohort, _, _)) = bands.get_mut(entity) {
            record_last_camp_battle(
                &mut cohort,
                battle,
                tick,
                totals.people_wounded > 0.0,
                &combat.war,
            );
        }

        let rounds = reports.len();
        event_log.push(line(
            tick,
            CommandEventKind::BattleRound,
            faction,
            band_id,
            format!(
                "{} lives lost at the camp",
                totals.people_killed.round() as u32
            ),
            format!(
                "band={} battle={} rounds={} {} species={}",
                band_id.0,
                battle_id.0,
                rounds,
                round_tally(totals.people_killed, totals.people_wounded, totals.theirs()),
                def.display_name
            ),
        ));
        for report in &reports {
            for loss in report.losses.iter().filter(|loss| loss.broke) {
                let who = match loss.kind {
                    GroupKind::Army => "The warriors broke".to_string(),
                    GroupKind::Militia => "The militia broke".to_string(),
                    GroupKind::Pack => format!("The {} fled", def.animal_plural_or()),
                    GroupKind::Unit => "The attackers broke".to_string(),
                };
                event_log.push(line(
                    tick,
                    CommandEventKind::BattleGroupBroke,
                    faction,
                    band_id,
                    who,
                    format!(
                        "band={} battle={} group={:?}",
                        band_id.0, battle_id.0, loss.kind
                    ),
                ));
            }
        }
        if let Some(outcome) = reports.iter().rev().find_map(|report| report.outcome) {
            let label = match outcome {
                BattleOutcome::CampHeld => "The camp held".to_string(),
                BattleOutcome::CampTaken => match def.battle_success {
                    BattleSuccess::SniffAndLeave => format!(
                        "The defenders broke; the {} took nothing and left",
                        def.animal_plural_or()
                    ),
                },
                BattleOutcome::Spared => "Both sides broke; the camp is spared".to_string(),
            };
            end_battle(
                battle,
                outcome,
                &label,
                tick,
                faction,
                band_id,
                &mut event_log,
            );
            if let Some(tree) = army.as_deref_mut() {
                record_defenders_battle(tick, battle, tree);
            }
            // Whichever side won, the pack is done at this camp: a sniff-and-leave pack goes away and
            // a routed one runs off. It takes its ordinary map move away from the camp this turn.
            let herd = &mut herds.herds[herd_index];
            // The raid is over: the pack may roll again from the next turn.
            herd.raid_target = None;
            let def = fauna.species_by_display(&herd.species);
            crate::fauna::drive_pack_off(
                herd,
                def,
                band_id,
                camp_pos,
                &tile_registry,
                &tiles,
                graze,
                grid.width,
                grid_height,
                grid.wrap,
            );
        }
    }

    if let Some(queue) = witness.skirmish_queue.as_deref_mut() {
        queue.0.extend(skirmishes.into_inner());
    }
    give_up_raids_that_opened_no_battle(&mut herds, &battles, &bands, &tiles);
}

/// **A pack that stands on its target's camp with no battle there gives the raid up.** The battle pass
/// decides who fights (a camp with no working people opens nothing, a pack under one body is no attacker);
/// every pack that set off for a camp, stands on its tile and has no unsettled battle at it is left
/// with no target, so it goes back to roaming and the camp's `packClosing` clears this frame. A camp
/// held by a marching unit's battle keeps the pack waiting.
fn give_up_raids_that_opened_no_battle(
    herds: &mut HerdRegistry,
    battles: &Battles,
    bands: &Query<CampParts, With<ResidentBand>>,
    tiles: &Query<&Tile>,
) {
    let camps: BTreeMap<BandId, UVec2> = bands
        .iter()
        .filter_map(|(_, band_id, cohort, ..)| {
            tiles
                .get(cohort.current_tile)
                .ok()
                .map(|tile| (*band_id, tile.position))
        })
        .collect();
    for herd in &mut herds.herds {
        let Some(band) = herd.raid_target else {
            continue;
        };
        if camps.get(&band) == Some(&herd.current_pos) && battles.at_camp(band).is_none() {
            herd.raid_target = None;
        }
    }
}

/// **The camps a unit holds** while it waits on its victory order: each `AwaitingVictory` unit's
/// target band (the reading the snapshot's occupation rows use).
fn occupied_camps(oob: &OrderOfBattle) -> BTreeSet<BandId> {
    oob.units
        .values()
        .filter_map(|unit| {
            let march = unit.march.as_ref()?;
            matches!(march.phase, MarchPhase::AwaitingVictory { .. })
                .then(|| march.target.band())
                .flatten()
        })
        .collect()
}

/// Settle a battle and tell the camp's people. The success action of a pack that won
/// ([`BattleSuccess::SniffAndLeave`]) is the pack going away and the hidden taking no further losses,
/// which needs no state: the battle is over and the rounds stop reaching them.
pub(super) fn end_battle(
    battle: &mut Battle,
    outcome: BattleOutcome,
    label: &str,
    tick: u64,
    faction: crate::orders::FactionId,
    band: BandId,
    event_log: &mut CommandEventLog,
) {
    battle.outcome = Some(outcome);
    event_log.push(line(
        tick,
        CommandEventKind::BattleEnded,
        faction,
        band,
        label.to_string(),
        format!(
            "band={} battle={} outcome={:?} rounds={}",
            band.0, battle.id.0, outcome, battle.rounds_fought
        ),
    ));
}
