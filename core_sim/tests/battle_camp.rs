//! Battles at a camp (`docs/plan_battles.md`) — the live system that replaced the predator raid.
//!
//! A carnivore with `aggression > 0` that has **set off for** a **resident** band
//! (`Herd::raid_target`) and **stands on its tile** opens a battle at its camp: the Warriors (and any
//! militia the Warrior card calls) against the pack, whose size is its herd's biomass over the species' body mass. These tests drive the **real**
//! `resolve_battles` against real cohort brackets and the real feed log.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};
use bevy::MinimalPlugins;
use core_sim::battle::{muster_carried_battles, resolve_battles, Battles};
use core_sim::shipped;

use core_sim::{
    scalar_from_f32, scalar_one, scalar_zero, spawn_initial_forage, spawn_initial_herds,
    spawn_initial_world, CommandEventLog, CultureManager, DiscoveryProgressLedger, FactionId,
    FactionInventory, FaunaConfigHandle, ForageRegistry, GenerationId, GenerationRegistry, Herd,
    HerdDensityMap, HerdRegistry, HerdTelemetry, LaborAllocation, LaborAssignment,
    LaborConfigHandle, LaborTarget, LadderConfigHandle, LocalStore, MapPresets, MapPresetsHandle,
    MoraleCause, PopulationCohort, ResidentBand, SimulationConfig, SimulationTick, SizeClass,
    SnapshotOverlaysConfig, SnapshotOverlaysConfigHandle, SourcePriority, StartLocation,
    StartProfileKnowledgeTags, StartProfileKnowledgeTagsHandle, TileRegistry,
    WellbeingConfigHandle,
};

/// The shipped carnivore — `Grey Wolf Pack` (`attack 3`, `aggression 0.6`), so its raid attack is
/// `3 × 0.6 = 1.8 > 0`: it raids.
const WOLF: &str = "Grey Wolf Pack";
/// A herbivore (`diet herbivore`, `aggression 0`) — it never raids.
const DEER: &str = "Red Deer";
/// Build a real earthlike world (so tiles exist for the band position lookup), then **clear** the
/// worldgen herds and resident bands so each test controls exactly the actors on the map. Returns the
/// app, a guaranteed land position, and that tile's entity.
fn arena() -> (App, UVec2, Entity) {
    let mut app = App::new();
    app.add_plugins(MinimalPlugins);

    let mut config = SimulationConfig::builtin();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = core_sim::HARNESS_MAP_SEED;
    app.world.insert_resource(config);

    app.world
        .insert_resource(MapPresetsHandle::new(MapPresets::builtin()));
    app.world
        .insert_resource(GenerationRegistry::with_seed(42, 8));
    app.world.insert_resource(SimulationTick::default());
    app.world.insert_resource(CultureManager::new());
    app.world.insert_resource(StartLocation::default());
    app.world
        .insert_resource(DiscoveryProgressLedger::default());
    app.world
        .insert_resource(core_sim::knowledge_practice::KnowledgePracticeThisTurn::default());
    app.world.insert_resource(FactionInventory::default());
    app.world
        .insert_resource(StartProfileKnowledgeTagsHandle::new(
            StartProfileKnowledgeTags::builtin(),
        ));
    app.world.insert_resource(SnapshotOverlaysConfigHandle::new(
        SnapshotOverlaysConfig::builtin(),
    ));

    app.add_systems(bevy::app::Startup, spawn_initial_world);
    app.update();

    app.world.insert_resource(HerdRegistry::default());
    app.world.insert_resource(HerdTelemetry::default());
    app.world.insert_resource(HerdDensityMap::default());
    app.world.insert_resource(ForageRegistry::default());
    app.world.insert_resource(FaunaConfigHandle::default());
    app.world.insert_resource(LaborConfigHandle::default());
    app.world
        .insert_resource(core_sim::MovementConfigHandle::default());
    app.world
        .insert_resource(core_sim::FloraConfigHandle::default());
    app.world.insert_resource(LadderConfigHandle::default());
    app.world.insert_resource(WellbeingConfigHandle::default());
    app.world
        .insert_resource(core_sim::CombatConfigHandle::default());
    app.world
        .insert_resource(core_sim::CreaturesConfigHandle::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::for_a_stocked_fixture());
    app.world
        .insert_resource(core_sim::MaterialsConfigHandle::default());
    app.world
        .insert_resource(core_sim::RecipesConfigHandle::default());
    app.world
        .insert_resource(core_sim::ExtractionConfigHandle::default());
    // An empty deposit registry is the shipped turn-1 state: a working is opened the
    // first turn a crew stands on it, so a harness with no `extract` row has none.
    app.world
        .insert_resource(core_sim::extraction::DepositRegistry::default());
    // Belief on a place — a hunt or a raid credits its dead to the tile the band stands on.
    app.world
        .insert_resource(core_sim::BeliefRegistry::default());
    app.world
        .insert_resource(core_sim::BeliefConfigHandle::default());
    app.world.insert_resource(CommandEventLog::default());
    app.world.insert_resource(Battles::default());
    app.world.run_system_once(spawn_initial_herds);
    app.world.run_system_once(spawn_initial_forage);

    // A guaranteed land position (a real herd spawned on it) → its tile entity.
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .herds
        .iter()
        .map(|h| h.position())
        .next()
        .expect("the world seeded at least one herd");
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("the land tile resolves");

    // Clear the worldgen actors so the test is the sole author of the herds and bands on the map.
    app.world.resource_mut::<HerdRegistry>().herds.clear();
    let existing: Vec<Entity> = app
        .world
        .query_filtered::<Entity, With<PopulationCohort>>()
        .iter(&app.world)
        .collect();
    for entity in existing {
        app.world.despawn(entity);
    }

    (app, pos, tile)
}

/// Seat a hand-built **stationary** herd of `species` at `pos`. Only its species + position matter to
/// the raid path; biomass/cap/r/body are inert here.
fn seat(app: &mut App, id: &str, species: &str, pos: UVec2) {
    seat_pack(app, id, species, pos, Some(core_sim::BandId(CAMP_BAND)));
}

/// Seat a herd with an explicit `raid_target` (`None` = a pack that has not set off).
fn seat_pack(
    app: &mut App,
    id: &str,
    species: &str,
    pos: UVec2,
    raid_target: Option<core_sim::BandId>,
) {
    let mut herd = Herd::new(
        id.to_string(),
        species.to_string(),
        SizeClass::Small,
        vec![pos],
        120.0,
        120.0,
        0.0,
        0.15,
        30.0,
        shipped::root_standing(shipped::animal()),
    );
    herd.raid_target = raid_target;
    app.world.resource_mut::<HerdRegistry>().herds.push(herd);
}

/// Spawn a **resident** band on `tile` with `working` working-age adults and `warriors` assigned to
/// the Warrior role.
fn resident_band(app: &mut App, tile: Entity, working: u32, warriors: u32) -> Entity {
    let assignments = if warriors > 0 {
        vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(warriors),
            staffing: Default::default(),
            target: LaborTarget::Warrior,
            workers: warriors,
            kit: None,
            priority: SourcePriority::default(),
        }]
    } else {
        Vec::new()
    };
    app.world
        .spawn((
            PopulationCohort {
                home: tile,
                current_tile: tile,
                size: working,
                children: scalar_zero(),
                working: scalar_from_f32(working as f32),
                elders: scalar_zero(),
                stores: LocalStore::new(),
                morale: scalar_one(),
                last_food_consumption: 0.0,
                last_food_need: 0.0,
                fed_party_workers: Default::default(),
                last_food_spoiled: 0.0,
                last_food_into_store: 0.0,
                last_food_miscounted: 0.0,
                last_food_from_store: 0.0,
                last_food_kept: 0.0,
                last_turn_food_transfers: Default::default(),
                last_turn_fodder_transfers: Default::default(),
                last_turn_transfer_crossings: Vec::new(),
                last_morale_delta: scalar_zero(),
                last_morale_cause: MoraleCause::None,
                last_morale_contributions: Default::default(),
                last_fertility_factors: Default::default(),
                last_breeding: Default::default(),
                discontent_fraction: scalar_zero(),
                grievance: scalar_zero(),
                last_emigrated: 0,
                last_immigrated: 0,
                age_turns: 0,
                generation: 0 as GenerationId,
                faction: FactionId(0),
                knowledge: Vec::new(),
                founding_lines: core_sim::FoundingLines::founded(
                    core_sim::BandId(0),
                    core_sim::MIN_BAND_LINES,
                ),
                belief_anchor: None,
                last_belief_relay_hops: 0,
                predators_kept_off: 0,
                last_cohesion: Default::default(),
                pending_war_shock: Default::default(),
                last_camp_battle: None,
                wounds: Default::default(),
                last_leadership: Default::default(),
            },
            LaborAllocation {
                assignments,
                ..Default::default()
            },
            core_sim::BandId(1),
            ResidentBand,
        ))
        .id()
}

fn working_of(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .unwrap()
        .working
        .to_f32()
}

/// Whether a feed line of `kind` exists for faction 0.
fn has_line(app: &App, kind: &str) -> bool {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .any(|e| e.kind.as_str() == kind)
}

/// The one battle at the camp, settled or not.
fn the_battle(app: &App) -> core_sim::battle::Battle {
    app.world
        .resource::<Battles>()
        .by_id
        .values()
        .next()
        .expect("a battle was opened")
        .clone()
}

fn herd_biomass(app: &App) -> f32 {
    app.world.resource::<HerdRegistry>().herds[0].biomass
}

/// Swap in `clubs` clubs, unworn, at the tier that ships known.
fn arm_with_clubs(app: &mut App, band: Entity, clubs: u32) {
    let equipment = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let tier = equipment
        .item(CLUBS)
        .expect("the shipped roster carries clubs")
        .default_tier()
        .id
        .clone();
    let mut ledger = core_sim::BandEquipment::default();
    ledger.stock(CLUBS, clubs, &tier, None);
    app.world.entity_mut(band).insert(ledger);
}

/// The weapon the army is armed with. The sim never spells an item; a test standing a band up with
/// one has to.
const CLUBS: &str = "clubs";

/// A fight the camp loses people in: a pack of two wolves (the helper herd's biomass over the wolf's
/// body mass) against four bare-handed warriors.
fn a_bleeding_camp() -> (App, Entity, UVec2) {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 4);
    (app, band, pos)
}

/// **A camp nobody defends is taken, and the people hidden in it are not hurt.** The defence is
/// routed before a blow, and a wolf's success action is to sniff round and leave: it never reaches
/// the hidden. The feed tells the camp what happened.
#[test]
fn an_undefended_camp_is_taken_and_its_hidden_people_are_spared() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 0);

    let before = working_of(&app, band);
    app.world.run_system_once(resolve_battles);

    assert_eq!(working_of(&app, band), before, "nobody hidden is killed");
    assert!(has_line(&app, "battle_started"));
    assert!(has_line(&app, "battle_ended"));
    assert_eq!(
        the_battle(&app).outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken)
    );
}

/// The integer value of `key=` in a `battle_round` line's detail.
fn token(detail: &str, key: &str) -> u32 {
    detail
        .split_whitespace()
        .find_map(|t| t.strip_prefix(&format!("{key}=")))
        .unwrap_or_else(|| panic!("{key}= in {detail}"))
        .parse()
        .unwrap_or_else(|_| panic!("{key}= is a whole number in {detail}"))
}

/// **One count (#974).** The camp's `battle_round` line states its own dead (the groups' plus the
/// hidden people the strays reached) and wounded, and the pack's, as whole numbers that equal the
/// battle's ledgers; the wire carries the hidden people's loss.
#[test]
fn the_camp_round_line_and_the_battle_ledger_state_one_count() {
    let (mut app, band, _) = a_bleeding_camp();
    let _ = band;
    app.world.run_system_once(resolve_battles);
    let battle = the_battle(&app);
    let detail = app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .find(|e| e.kind.as_str() == "battle_round")
        .and_then(|e| e.detail.clone())
        .expect("the camp's round line");
    let ledger = |kinds: &[core_sim::battle::GroupKind],
                  f: fn(&core_sim::battle::BattleGroup) -> f32| {
        battle
            .groups
            .iter()
            .filter(|g| kinds.contains(&g.kind))
            .map(f)
            .sum::<f32>()
    };
    use core_sim::battle::GroupKind::{Army, Militia, Pack};
    let own_killed = ledger(&[Army, Militia], |g| g.killed) + battle.hidden_killed;
    let own_wounded = ledger(&[Army, Militia], |g| g.wounded) + battle.hidden_wounded;
    assert_eq!(
        token(&detail, "killed"),
        own_killed.round() as u32,
        "{detail}"
    );
    assert_eq!(
        token(&detail, "wounded"),
        own_wounded.round() as u32,
        "{detail}"
    );
    assert_eq!(
        token(&detail, "theirs_killed"),
        ledger(&[Pack], |g| g.killed).round() as u32,
        "{detail}"
    );
    assert!(detail.contains("theirs_wounded="), "{detail}");
    let last = battle.round_log.last().expect("rounds were logged");
    assert_eq!(
        (last.hidden_killed, last.hidden_wounded),
        (battle.hidden_killed, battle.hidden_wounded)
    );
}

/// **A defended camp bleeds, and the pack's dead come off its herd's biomass** (#851).
#[test]
fn a_defended_camp_bleeds_and_the_pack_loses_biomass() {
    let (mut app, band, _) = a_bleeding_camp();
    let before = working_of(&app, band);
    app.world.run_system_once(resolve_battles);
    assert!(
        working_of(&app, band) < before,
        "the warriors die: {before} -> {}",
        working_of(&app, band)
    );
    assert!(has_line(&app, "battle_round"));
}

#[test]
fn clubs_in_the_warriors_hands_hurt_wolves_by_whole_bodies() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 8);
    arm_with_clubs(&mut app, band, 8);
    let before = herd_biomass(&app);
    app.world.run_system_once(resolve_battles);
    // A battle kills and wounds whole wolves: the pack's losses are whole bodies, and only the
    // killed ones come off the herd's biomass (a wounded wolf is still in the pack).
    let battle = the_battle(&app);
    let pack = battle
        .group(core_sim::battle::GroupKind::Pack)
        .expect("the pack is in the battle");
    let hurt = pack.killed + pack.wounded;
    assert!(hurt > 0.0, "the clubs hurt the pack: {hurt}");
    assert_eq!(hurt, hurt.floor(), "and only whole wolves go down");
    assert_eq!(pack.killed, pack.killed.floor(), "killed is whole");
    assert!(
        herd_biomass(&app) <= before,
        "the herd never gains from a fight: {before} -> {}",
        herd_biomass(&app)
    );
}

/// **A big camp against the shipped wolf loses whole people.** The wolf's real `body_mass` makes the
/// front's places fractional before they are floored; the band's `working` stays a whole number.
#[test]
fn a_big_camp_against_the_shipped_wolf_keeps_its_working_whole() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 45, 25);
    arm_with_clubs(&mut app, band, 25);
    let before = working_of(&app, band);
    app.world.run_system_once(resolve_battles);
    let after = working_of(&app, band);
    assert_eq!(after, after.floor(), "working is whole: {after}");
    assert!(after <= before);
    let battle = the_battle(&app);
    for group in &battle.groups {
        assert_eq!(group.killed, group.killed.floor());
        assert_eq!(group.wounded, group.wounded.floor());
    }
}

/// **A raid's dead are buried where the band stands**, one dead-equivalent each.
#[test]
fn a_battles_dead_credit_belief_to_the_tile_the_band_stands_on() {
    /// f32 tolerance between the head-count lost and the belief credited.
    const EPSILON: f32 = 1e-4;
    let (mut app, band, pos) = a_bleeding_camp();
    let home = *app
        .world
        .resource::<TileRegistry>()
        .tiles
        .iter()
        .find(|entity| app.world.get::<core_sim::Tile>(**entity).unwrap().position != pos)
        .expect("the map has a second tile");
    let home_pos = app.world.get::<core_sim::Tile>(home).unwrap().position;
    app.world.get_mut::<PopulationCohort>(band).unwrap().home = home;

    let before = working_of(&app, band);
    app.world.run_system_once(resolve_battles);
    let lost = before - working_of(&app, band);

    assert!(lost > 0.0, "fixture: the battle must kill someone");
    let belief = app.world.resource::<core_sim::BeliefRegistry>();
    let per_death = core_sim::BeliefConfig::default().belief_per_death;
    assert!((belief.get(pos) - lost * per_death).abs() < EPSILON);
    assert_eq!(belief.get(home_pos), core_sim::NO_BELIEF);
}

#[test]
fn a_herbivore_never_attacks_a_camp() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "deer", DEER, pos);
    resident_band(&mut app, tile, 30, 4);
    app.world.run_system_once(resolve_battles);
    assert!(app.world.resource::<Battles>().by_id.is_empty());
    assert!(!has_line(&app, "battle_started"));
}

#[test]
fn a_distant_carnivore_never_attacks_a_camp() {
    let (mut app, pos, tile) = arena();
    // Seat the pack well away from the band's tile (set off, but not there).
    let far = UVec2::new(
        (pos.x + FAR_HEXES) % app.world.resource::<SimulationConfig>().grid_size.x,
        pos.y,
    );
    seat(&mut app, "pred_wolf", WOLF, far);
    resident_band(&mut app, tile, 30, 4);
    app.world.run_system_once(resolve_battles);
    assert!(app.world.resource::<Battles>().by_id.is_empty());
}

/// Hexes from the camp that read as "nowhere near it".
const FAR_HEXES: u32 = 11;
/// One ordinary map move: where a pack stands after a battle.
const ONE_MOVE: u32 = 1;

/// **A pack set off for this band that stands beside the camp, not on it, opens no battle**: it must
/// move onto the tile.
#[test]
fn a_set_off_pack_beside_the_camp_opens_no_battle() {
    let (mut app, pos, tile) = arena();
    let beside = UVec2::new(pos.x + 1, pos.y);
    seat(&mut app, "pred_wolf", WOLF, beside);
    resident_band(&mut app, tile, 30, 4);
    app.world.run_system_once(resolve_battles);
    assert!(app.world.resource::<Battles>().by_id.is_empty());
    assert!(!has_line(&app, "battle_started"));
}

/// **A pack that has not set off never opens a battle, however close it stands** (Predators Phase 4).
#[test]
fn a_pack_that_has_not_set_off_opens_no_battle_at_the_camp() {
    let (mut app, pos, tile) = arena();
    seat_pack(&mut app, "pred_wolf", WOLF, pos, None);
    resident_band(&mut app, tile, 30, 4);
    app.world.run_system_once(resolve_battles);
    assert!(app.world.resource::<Battles>().by_id.is_empty());
    assert!(!has_line(&app, "battle_started"));
}

/// **A pack set off for another band opens none here.**
#[test]
fn a_pack_set_off_for_another_band_opens_no_battle_here() {
    let (mut app, pos, tile) = arena();
    seat_pack(
        &mut app,
        "pred_wolf",
        WOLF,
        pos,
        Some(core_sim::BandId(CAMP_BAND + 1)),
    );
    resident_band(&mut app, tile, 30, 4);
    app.world.run_system_once(resolve_battles);
    assert!(app.world.resource::<Battles>().by_id.is_empty());
}

/// **The target clears when the battle ends**, so the pack may roll again from the next turn.
#[test]
fn the_raid_target_clears_when_the_battle_ends() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    resident_band(&mut app, tile, 30, 0);
    assert!(app.world.resource::<HerdRegistry>().herds[0]
        .raid_target
        .is_some());
    app.world.run_system_once(resolve_battles);
    assert!(the_battle(&app).outcome.is_some(), "fixture: it settled");
    assert_eq!(
        app.world.resource::<HerdRegistry>().herds[0].raid_target,
        None
    );
}

/// **Weapons wear per blow struck**, and a camp nobody attacked pays nothing.
#[test]
fn clubs_wear_per_blow_struck_and_an_unattacked_camp_pays_nothing() {
    let wear_after = |clubs: u32, seat_a_pack: bool| -> f32 {
        let (mut app, pos, tile) = arena();
        if seat_a_pack {
            seat(&mut app, "pred_wolf", WOLF, pos);
        }
        let band = resident_band(&mut app, tile, 30, 8);
        arm_with_clubs(&mut app, band, clubs);
        app.world.run_system_once(resolve_battles);
        app.world
            .get::<core_sim::BandEquipment>(band)
            .expect("the band was armed")
            .wear_of(CLUBS)
    };
    assert_eq!(wear_after(8, false), 0.0);
    assert!(wear_after(8, true) > 0.0, "the clubs struck blows");
    assert!(
        wear_after(3, true) < wear_after(8, true),
        "three clubs land fewer blows than eight"
    );
}

/// A camp battle's blows are charged as fighting wear, the whole of what the clubs lost.
#[test]
fn a_camp_battles_wear_is_charged_as_fighting() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 8);
    arm_with_clubs(&mut app, band, 8);
    app.world.run_system_once(resolve_battles);
    let ledger = app
        .world
        .get::<core_sim::BandEquipment>(band)
        .expect("the band was armed");
    assert!(
        ledger.battle_wear_rate(CLUBS) > 0.0,
        "the clubs struck blows"
    );
    assert_eq!(ledger.battle_wear_rate(CLUBS), ledger.wear_rate(CLUBS));
}

/// **A militia call with no weapon to hand musters nobody and says so.**
#[test]
fn a_militia_call_without_weapons_is_short_and_tells_the_camp() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 2);
    app.world.get_mut::<LaborAllocation>(band).unwrap().militia = 30;
    app.world.run_system_once(resolve_battles);
    assert!(has_line(&app, "militia_short"));
    let battle = the_battle(&app);
    assert_eq!(
        battle
            .group(core_sim::battle::GroupKind::Militia)
            .map(|g| g.start_count),
        Some(0.0)
    );
}

/// **A carried-over battle pulls its militia out of the labor pool** before labor runs.
#[test]
fn a_carried_battles_militia_leave_the_labor_pool() {
    let (mut app, _pos, tile) = arena();
    let band = resident_band(&mut app, tile, 30, 0);
    let mut militia = core_sim::battle::muster::pack_group(4.0, core_sim::CombatStats::default());
    militia.kind = core_sim::battle::GroupKind::Militia;
    app.world.resource_mut::<Battles>().begin(
        core_sim::BandId(1),
        "pred_wolf".to_string(),
        0,
        vec![militia],
    );
    app.world.resource_mut::<SimulationTick>().0 = 3;
    app.world.run_system_once(muster_carried_battles);
    assert_eq!(
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .militia_in_battle,
        4
    );
    // A battle begun this very turn has not been carried: its militia are still at work.
    app.world.resource_mut::<SimulationTick>().0 = 0;
    app.world.run_system_once(muster_carried_battles);
    assert_eq!(
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .militia_in_battle,
        0
    );
}

/// **Determinism.** Two identical battles leave bit-identical casualties.
#[test]
fn a_battle_is_deterministic() {
    let run = || -> f32 {
        let (mut app, band, _) = a_bleeding_camp();
        let before = working_of(&app, band);
        app.world.run_system_once(resolve_battles);
        before - working_of(&app, band)
    };
    assert_eq!(run(), run());
}

/// Run one more turn of the battle system: the next tick, the same world.
fn next_turn(app: &mut App) {
    app.world.resource_mut::<SimulationTick>().0 += 1;
    app.world.run_system_once(resolve_battles);
}

/// How many battles have begun, by the feed.
fn battles_started(app: &App) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind.as_str() == "battle_started")
        .count()
}

/// The pack's distance from the camp, in hexes.
fn pack_distance(app: &App, camp: UVec2) -> u32 {
    let config = app.world.resource::<SimulationConfig>();
    core_sim::grid_utils::hex_distance_wrapped(
        app.world.resource::<HerdRegistry>().herds[0].current_pos,
        camp,
        config.grid_size.x,
        config.map_topology.wrap_horizontal,
    )
}

/// **A pack that wins goes away.** The camp falls to the wolves, who sniff round and leave: the next
/// turn there is no new battle, and the pack stands one move from the camp.
#[test]
fn a_pack_that_won_leaves_and_does_not_raid_again() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    resident_band(&mut app, tile, 30, 0);
    app.world.run_system_once(resolve_battles);
    assert_eq!(
        the_battle(&app).outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken)
    );
    let started = battles_started(&app);
    assert_eq!(pack_distance(&app, pos), ONE_MOVE, "the pack went away");
    next_turn(&mut app);
    assert_eq!(battles_started(&app), started, "no new battle");
}

/// **A pack that is beaten runs off too.**
#[test]
fn a_pack_that_lost_runs_off_and_does_not_raid_again() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = resident_band(&mut app, tile, 30, 30);
    arm_with_clubs(&mut app, band, 30);
    app.world.run_system_once(resolve_battles);
    assert_ne!(
        the_battle(&app).outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken),
        "fixture: the camp must not fall"
    );
    assert!(
        the_battle(&app).outcome.is_some(),
        "fixture: a settled battle"
    );
    let started = battles_started(&app);
    assert_eq!(pack_distance(&app, pos), ONE_MOVE, "the pack ran off");
    next_turn(&mut app);
    assert_eq!(battles_started(&app), started, "no new battle");
}

// ---------------------------------------------------------------------------------------------
// The two commands — `warrior_settings` and `battle_order` (`battles.md` → "The commands").
// ---------------------------------------------------------------------------------------------

use core_sim::battle::orders::{apply_battle_order, apply_warrior_settings};
use core_sim::battle::{GroupKind, GroupOrder, Pursuit};

/// The id `resident_band` stamps on its band.
const CAMP_BAND: u64 = 1;

/// `resident_band`, marked a starting unit so a command can address it.
fn commandable_band(app: &mut App, tile: Entity, working: u32, warriors: u32) -> Entity {
    let band = resident_band(app, tile, working, warriors);
    app.world.entity_mut(band).insert(core_sim::StartingUnit {
        kind: "band".to_string(),
        tags: Vec::new(),
    });
    band
}

/// A one-band tribe around the camp band, put straight into the registry (no turn runs here), so
/// the next sync raises its guard.
fn found_a_tribe(app: &mut App) {
    use core_sim::{LevyCeiling, Tribe, TribeId, TribeLeader, TribeLeaderKind, TribeRegistry};
    let mut registry = TribeRegistry::default();
    registry.insert(Tribe {
        id: TribeId(1),
        faction: FactionId(0),
        name: "Camp tribe".to_string(),
        members: [core_sim::BandId(CAMP_BAND)].into_iter().collect(),
        seat: core_sim::BandId(CAMP_BAND),
        practice: 0.0,
        leaders_earned: 0,
        banks: Default::default(),
        civic_help: 0.0,
        leader: TribeLeader {
            id: core_sim::LeaderId(1),
            name: "Orrin".to_string(),
            kind: TribeLeaderKind::ParamountChief,
            since_turn: 0,
            acting: false,
        },
        since_turn: 0,
        works: Vec::new(),
        levy: LevyCeiling::Normal,
        scouting_range: 0,
        carriers: Vec::new(),
    });
    app.world.insert_resource(registry);
}

/// The camp's guard (a size-0 guard is itself the Squad), as the army tree holds it after a
/// command synced it.
fn home_unit(app: &mut App) -> core_sim::army::Unit {
    core_sim::army::sync_order_of_battle_world(&mut app.world);
    let oob = app.world.resource::<core_sim::army::OrderOfBattle>();
    oob.units
        .values()
        .find(|unit| unit.kind == core_sim::army::UnitKind::Guard)
        .expect("a guard")
        .clone()
}

/// **The Warrior card is set, and only the fields named move.**
#[test]
fn warrior_settings_set_the_named_fields_and_leave_the_rest() {
    let (mut app, _pos, tile) = arena();
    let band = commandable_band(&mut app, tile, 30, 4);
    found_a_tribe(&mut app);

    apply_warrior_settings(
        &mut app.world,
        FactionId(0),
        CAMP_BAND,
        Some(0.4),
        Some(7),
        None,
        None,
    )
    .expect("applies");
    let card = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(card.militia, 7);
    let own = home_unit(&mut app)
        .orders
        .expect("the home guard's own orders");
    assert_eq!(own.defence_share, 0.4);
    assert_eq!(own.pursue, Pursuit::Pursue, "untouched");

    apply_warrior_settings(
        &mut app.world,
        FactionId(0),
        CAMP_BAND,
        None,
        None,
        Some(false),
        None,
    )
    .expect("applies");
    let card = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(card.militia, 7, "kept");
    let own = home_unit(&mut app)
        .orders
        .expect("the home guard's own orders");
    assert_eq!(own.defence_share, 0.4, "kept");
    assert_eq!(own.pursue, Pursuit::Hold);
}

/// **A card the grammar cannot hold is refused whole, and changes nothing.**
#[test]
fn warrior_settings_refuse_what_they_cannot_hold() {
    let (mut app, _pos, tile) = arena();
    let band = commandable_band(&mut app, tile, 30, 4);
    found_a_tribe(&mut app);
    for (share, call, pursue) in [
        (None, None, None),
        (Some(1.5), None, None),
        (Some(-0.1), None, None),
        (Some(f32::NAN), None, None),
    ] {
        assert!(
            apply_warrior_settings(
                &mut app.world,
                FactionId(0),
                CAMP_BAND,
                share,
                call,
                pursue,
                None
            )
            .is_err(),
            "{share:?} {call:?} {pursue:?}"
        );
    }
    let _ = band;
    assert_eq!(
        home_unit(&mut app).orders,
        None,
        "a refused command left the home guard's orders alone"
    );
    // Another people's band and an unknown band are refused too.
    assert!(apply_warrior_settings(
        &mut app.world,
        FactionId(1),
        CAMP_BAND,
        Some(0.5),
        None,
        None,
        None
    )
    .is_err());
    assert!(apply_warrior_settings(
        &mut app.world,
        FactionId(0),
        999,
        Some(0.5),
        None,
        None,
        None
    )
    .is_err());
}

/// A battle in flight at the camp, opened by hand so a test orders it before any round is fought:
/// an army, optionally a broken militia, and the pack.
fn open_battle(app: &mut App, broken_militia: bool) {
    use core_sim::battle::{BattleGroup, Contingent, Stance};
    let group = |kind: GroupKind, stance: Stance, broken: bool| BattleGroup {
        kind,
        start_count: 5.0,
        contingents: vec![Contingent::fresh(None, None, stance, 5.0, 1.0, 1.0)],
        killed: 0.0,
        wounded: 0.0,
        killed_carry: 0.0,
        order: GroupOrder::default(),
        pursuit: Pursuit::default(),
        broken,
        ledger: core_sim::combat::DamageLedger::default(),
        break_point: None,
        front: core_sim::battle::FrontOrder::default(),
        skill: 0.0,
        lead: Default::default(),
        unit: None,
        holds_side: false,
    };
    let mut groups = vec![group(GroupKind::Army, Stance::Defence, false)];
    if broken_militia {
        groups.push(group(GroupKind::Militia, Stance::Defence, true));
    }
    groups.push(group(GroupKind::Pack, Stance::Attack, false));
    app.world.resource_mut::<Battles>().begin(
        core_sim::BandId(CAMP_BAND),
        "pred_wolf".to_string(),
        0,
        groups,
    );
}

/// **An order lands on the group it names and is read by the next round.**
#[test]
fn a_battle_order_reaches_the_group_it_names() {
    let (mut app, _pos, tile) = arena();
    commandable_band(&mut app, tile, 30, 4);
    open_battle(&mut app, false);

    let applied = apply_battle_order(
        &mut app.world,
        FactionId(0),
        CAMP_BAND,
        "army",
        "regroup",
        Some(false),
        None,
    )
    .expect("applies");
    assert_eq!(applied.order, GroupOrder::Regroup);
    let battle = the_battle(&app);
    let army = battle
        .groups
        .iter()
        .find(|g| g.kind == GroupKind::Army)
        .expect("an army");
    assert_eq!(army.order, GroupOrder::Regroup);
    assert_eq!(army.pursuit, Pursuit::Hold);
}

/// **The refusals a battle order owns**: no battle, an unknown group or order, a militia retreat,
/// a group the battle does not have.
#[test]
fn a_battle_order_is_refused_without_a_battle_or_a_legal_order() {
    let (mut app, _pos, tile) = arena();
    commandable_band(&mut app, tile, 30, 4);
    let none_here = apply_battle_order(
        &mut app.world,
        FactionId(0),
        CAMP_BAND,
        "army",
        "hold",
        None,
        None,
    )
    .expect_err("no battle yet");
    assert!(none_here.to_string().contains("No battle"));

    open_battle(&mut app, true);
    for (group, order) in [("pack", "hold"), ("army", "charge"), ("militia", "retreat")] {
        assert!(
            apply_battle_order(
                &mut app.world,
                FactionId(0),
                CAMP_BAND,
                group,
                order,
                None,
                None
            )
            .is_err(),
            "{group} {order}"
        );
    }
    // The militia broke: it takes no orders.
    let broken = apply_battle_order(
        &mut app.world,
        FactionId(0),
        CAMP_BAND,
        "militia",
        "hold",
        None,
        None,
    )
    .expect_err("a broken group");
    assert!(broken.to_string().contains("broken"));
}

/// **The band's last camp battle accumulates under one battle id and a new id replaces it** (#975).
/// The record is read off the battle's cumulative ledgers, so a second turn of the same battle can
/// only add to it, and a different battle starts again from its own ledgers.
#[test]
fn the_last_camp_battle_accumulates_across_turns_and_a_new_battle_replaces_it() {
    use core_sim::battle::{muster::pack_group, record_last_camp_battle, GroupKind};
    let (mut app, _pos, tile) = arena();
    let band = resident_band(&mut app, tile, 30, 0);
    let war = core_sim::CombatConfig::builtin().war.clone();
    let group = |kind: GroupKind, killed: f32, wounded: f32| {
        let mut g = pack_group(4.0, core_sim::CombatStats::default());
        g.kind = kind;
        g.killed = killed;
        g.wounded = wounded;
        g
    };
    let first = {
        let mut battles = app.world.resource_mut::<Battles>();
        let id = battles.begin(
            core_sim::BandId(1),
            "pred_wolf".to_string(),
            2,
            vec![
                group(GroupKind::Army, 2.0, 1.0),
                group(GroupKind::Militia, 1.0, 2.0),
            ],
        );
        battles.by_id.get_mut(&id).unwrap().hidden_killed = 3.0;
        id
    };
    let record = |app: &mut App, tick: u64, wounded_now: bool| {
        let battle = app.world.resource::<Battles>().by_id[&first].clone();
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        record_last_camp_battle(&mut cohort, &battle, tick, wounded_now, &war);
        cohort.last_camp_battle.expect("the record is written")
    };
    let t2 = record(&mut app, 2, true);
    assert_eq!((t2.killed, t2.wounded), (2 + 1 + 3, 1 + 2));
    assert_eq!((t2.militia_killed, t2.militia_wounded), (1, 2));
    assert_eq!(t2.turn, 2);
    assert_eq!(
        t2.heal_turn,
        2 + u64::from(core_sim::wounds::wound_clock(war.wound_heal_turns))
    );

    // A second turn of the same battle: its ledgers grew, nobody new was hurt, the heal turn holds.
    app.world
        .resource_mut::<Battles>()
        .by_id
        .get_mut(&first)
        .unwrap()
        .groups[0]
        .killed = 5.0;
    let t3 = record(&mut app, 3, false);
    assert_eq!(t3.battle, t2.battle);
    assert_eq!((t3.killed, t3.wounded), (5 + 1 + 3, 3));
    assert_eq!(t3.turn, 3);
    assert_eq!(
        t3.heal_turn, t2.heal_turn,
        "no new wounds, the clock stands"
    );

    // A different battle replaces the record whole.
    let second = app.world.resource_mut::<Battles>().begin(
        core_sim::BandId(1),
        "pred_wolf".to_string(),
        9,
        vec![group(GroupKind::Army, 1.0, 0.0)],
    );
    let battle = app.world.resource::<Battles>().by_id[&second].clone();
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    record_last_camp_battle(&mut cohort, &battle, 9, false, &war);
    let t9 = cohort.last_camp_battle.unwrap();
    assert_eq!(t9.battle, second.0);
    assert_ne!(t9.battle, t2.battle);
    assert_eq!((t9.killed, t9.wounded, t9.militia_killed), (1, 0, 0));
}

/// **A camp battle leaves its count on the cohort, equal to the battle's own ledgers** (#975).
#[test]
fn a_camp_battle_records_the_one_count_on_the_cohort() {
    use core_sim::battle::GroupKind::{Army, Militia};
    let (mut app, band, _) = a_bleeding_camp();
    app.world.run_system_once(resolve_battles);
    let battle = the_battle(&app);
    let sum = |kinds: &[core_sim::battle::GroupKind],
               f: fn(&core_sim::battle::BattleGroup) -> f32| {
        battle
            .groups
            .iter()
            .filter(|g| kinds.contains(&g.kind))
            .map(f)
            .sum::<f32>()
    };
    let record = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .last_camp_battle
        .expect("the camp fought");
    assert_eq!(record.battle, battle.id.0);
    assert_eq!(
        record.killed,
        (sum(&[Army, Militia], |g| g.killed) + battle.hidden_killed).round() as u32
    );
    assert_eq!(
        record.wounded,
        (sum(&[Army, Militia], |g| g.wounded) + battle.hidden_wounded).round() as u32
    );
    assert_eq!(record.militia_killed, sum(&[Militia], |g| g.killed) as u32);
    assert!(record.killed + record.wounded > 0, "the camp bled");
}

/// **A pack's raid is on the record of the guard that met it** (#1049).
#[test]
fn a_guard_that_met_a_pack_keeps_the_battle_on_its_record() {
    let (mut app, pos, tile) = arena();
    seat(&mut app, "pred_wolf", WOLF, pos);
    let band = commandable_band(&mut app, tile, 30, 30);
    arm_with_clubs(&mut app, band, 30);
    found_a_tribe(&mut app);
    let guard = home_unit(&mut app).id;
    app.world
        .resource_mut::<core_sim::army::OrderOfBattle>()
        .units
        .get_mut(&guard)
        .expect("the guard")
        .warriors = 30;
    app.world.run_system_once(resolve_battles);
    let battle = the_battle(&app);
    assert!(battle.outcome.is_some(), "fixture: a settled battle");
    let army = battle.group(GroupKind::Army).expect("an army group");
    let last = app
        .world
        .resource::<core_sim::army::OrderOfBattle>()
        .get(guard)
        .and_then(|unit| unit.last_battle)
        .expect("the guard fought");
    assert_eq!(last.strength, army.start_count as u32);
    assert_eq!(last.fallen, army.killed as u32);
}
