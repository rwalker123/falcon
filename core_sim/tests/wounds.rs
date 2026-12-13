//! **Wounded people** (`.claude/rules/core_sim/battles.md` -> "Wounds"): out of work and out of
//! fighting for `war.wound_heal_turns` while still eating, then a share can never fight and a share
//! of those can never work. Every reader of strength asks the cohort's one function for it.

use bevy::ecs::system::RunSystemOnce;
use core_sim::wounds::{heal_wounded, WoundLedger};
use core_sim::{build_test_app, PopulationCohort, ResidentBand, Scalar};

fn first_cohort(app: &mut bevy::prelude::App) -> bevy::prelude::Entity {
    let mut query = app
        .world
        .query_filtered::<bevy::prelude::Entity, bevy::prelude::With<ResidentBand>>();
    query.iter(&app.world).next().expect("a band")
}

#[test]
fn the_wounded_are_out_of_work_and_out_of_fighting_until_the_clock_runs_out() {
    let mut app = build_test_app();
    core_sim::run_turn(&mut app);
    let band = first_cohort(&mut app);
    let heal_turns = core_sim::CombatConfigHandle::default()
        .get()
        .war
        .wound_heal_turns;
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = Scalar::from_u32(10);
        cohort.wounds = WoundLedger::default();
        // Four hurt, two of them warriors; the clock counts the heal pass that starts them.
        cohort.apply_wounded(
            Scalar::from_u32(4),
            Scalar::from_u32(2),
            core_sim::wounds::wound_clock(heal_turns),
        );
    }
    let cohort = app.world.get::<PopulationCohort>(band).unwrap();
    assert_eq!(cohort.work_pool(), 8, "two non-warriors are out of work");
    assert_eq!(cohort.fight_pool(), 6, "all four are out of the fight");
    assert_eq!(
        cohort.fighting_warriors(5),
        3.0,
        "a Warrior row of five fights with its three fit"
    );
    // The pass of the turn that hurt them does not count: out for `heal_turns` whole turns after it.
    for _ in 0..heal_turns {
        app.world.run_system_once(heal_wounded);
    }
    assert_eq!(
        app.world
            .get::<PopulationCohort>(band)
            .unwrap()
            .wounds
            .wounded(),
        Scalar::from_u32(4),
        "still out of work the turn before the clock runs out"
    );
    app.world.run_system_once(heal_wounded);
    let cohort = app.world.get::<PopulationCohort>(band).unwrap();
    assert_eq!(cohort.wounds.wounded(), Scalar::from_i64(0), "healed");
    assert_eq!(cohort.work_pool(), 10, "back at work");
}

#[test]
fn the_disabled_never_fight_again_and_the_invalid_never_work() {
    let mut app = build_test_app();
    core_sim::run_turn(&mut app);
    let band = first_cohort(&mut app);
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = Scalar::from_u32(100);
        cohort.wounds = WoundLedger::default();
        cohort.apply_wounded(
            Scalar::from_u32(50),
            Scalar::from_u32(50),
            core_sim::wounds::wound_clock(war.wound_heal_turns),
        );
    }
    for _ in 0..=war.wound_heal_turns {
        app.world.run_system_once(heal_wounded);
    }
    let cohort = app.world.get::<PopulationCohort>(band).unwrap();
    let unfit = (50.0 * war.wound_disability_share) as u32;
    let unable = (unfit as f32 * war.wound_invalid_share) as u32;
    assert!(unfit > 0, "liveness: the shares bite at this size");
    assert_eq!(cohort.wounds.unfit_to_fight, unfit);
    assert_eq!(cohort.wounds.unable_to_work, unable);
    assert_eq!(cohort.fight_pool(), 100 - unfit);
    assert_eq!(cohort.work_pool(), 100 - unable);
}

#[test]
fn a_party_folding_home_keeps_its_wounds_on_their_clocks() {
    let mut party = WoundLedger::default();
    party.add(Scalar::from_u32(3), Scalar::from_u32(1), 2);
    party.unfit_to_fight = 1;
    let mut band = WoundLedger::default();
    band.add(Scalar::from_u32(2), Scalar::from_u32(2), 3);
    band.absorb(&party);
    assert_eq!(band.wounded(), Scalar::from_u32(5));
    assert_eq!(band.wounded_warriors(), Scalar::from_u32(3));
    assert_eq!(band.unfit_to_fight, 1);
    // The party's two-turn clock still runs out first.
    band.heal(0.0, 0.0);
    let out = band.heal(0.0, 0.0);
    assert_eq!(out.healed, Scalar::from_u32(3));
    assert_eq!(band.wounded(), Scalar::from_u32(2));
}
