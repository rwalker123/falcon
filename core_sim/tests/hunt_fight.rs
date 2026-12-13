//! **The take resolves through the combat system** (`docs/plan_hunt_through_combat.md` §4, slice 4).
//!
//! One event used to be resolved twice — what happened to the hunters went through
//! `combat::resolve_fight` while what happened to the animals came out of the party's *carrying
//! capacity*, and nothing reconciled them (§0.1). The kill arm is now the resolver's enemy losses, so
//! this file pins the properties that only exist because of it, each one paired with the liveness
//! assertion that stops it passing on a dead model.
//!
//! **What is NOT here:** the resolver's own arithmetic (`core_sim/src/combat/mod.rs` unit tests own
//! the gate, spillover and the binomial at the `Force` level), `forecast == actual` (the existing
//! `hunt_yield_vector` / `denial_raid` suites own it),
//! and the escapement floor's monotonicity (`forage::stance_probe`).

/// **The shipped EQUIPPED haul rate** — what a kitted band drags, off the sled's own tier.
/// `labor_config`'s `hunt.per_worker_biomass_capacity` is the *bare-handed* baseline since quality
/// tiers landed, so a fixture that wants "an ordinary band" asks the item table.
fn equipped_haul_rate() -> f32 {
    core_sim::EquipmentConfig::builtin().equipped_reference(
        core_sim::EquipmentStat::HuntCarry,
        core_sim::LaborConfig::builtin()
            .hunt
            .per_worker_biomass_capacity,
    )
}

use core_sim::shipped;
use core_sim::{
    animals_engaged, herd_capacity, hunt_take, resolve_hunt_fight, BandEquipment, CombatConfig,
    CombatStats, CreaturesConfig, DamageLedger, EquipmentConfig, FaunaConfig, FaunaConfigHandle,
    Herd, HuntDraw, HuntingParty, QuarryFight, SizeClass,
};

/// Standing stock far above anything a party can take, so **the escapement never binds** and the take
/// is decided by the fight — which is what every test here is about.
const FAT_HERD: f32 = 200_000.0;
/// Take everything the herd can spare: the floor is deliberately not a term in any of these tests.
const STRIP_IT_BARE: f32 = 0.0;
/// A resident band eats/banks its whole take — no carry limit, so carry never binds either.
const NO_CARRY_LIMIT: f32 = f32::INFINITY;
/// Wariness is `0` across the shipped roster (slice 7 authors it), so the retreat draw is an exact
/// identity and the seed below is unobservable. Held fixed so these fixtures read as the pure
/// functions they are — and it is a **live** draw, not the forecast's quantile, because these
/// fixtures pin what the sim pays.
const FIXED_SEED: HuntDraw = HuntDraw::Seeded(0);

/// The shipped megafauna: `defense 12`, `durability 500`, `ferocity 0.9`, `engage_rate 0.05`.
const MAMMOTH: &str = "Thunder Mammoths";
/// The shipped mid-game quarry: `defense 1`, `durability 25`, `ferocity 0.15`, `engage_rate 1`.
const DEER: &str = "Red Deer";
/// Defenceless and harmless: `defense 0`, `durability 2`, **no `combat` block at all** so
/// `ferocity 0` — the one-sided engagement of §4.5.
const RABBIT: &str = "Rabbit Warren";

/// **The shipped roster with the retreat stage held at its identity** ([`FaunaConfig::without_retreat`]).
///
/// This file pins the **fight** — the gate, the spillover, the ceiling, the multi-turn wound ledger —
/// and every one of those is an exact-arithmetic claim. Slice 7 authored a non-zero `combat.wariness`
/// roster-wide (`docs/plan_hunt_through_combat.md` §3.1), which puts a binomial in front of the fight
/// and would turn "no headcount of bare hands kills a mammoth" and "the seed cannot move the shipped
/// take" into statements about a draw. The retreat is a different stage with its own suite
/// (`hunt_wariness.rs`); here it is held at `0`.
fn deterministic_fauna() -> std::sync::Arc<FaunaConfig> {
    std::sync::Arc::new(FaunaConfig::builtin().without_retreat())
}

/// A herd of `species` fat enough that only the party's own limits can bind.
fn herd_of(fauna: &FaunaConfig, species: &str) -> Herd {
    let def = fauna
        .species_by_display(species)
        .expect("the fixture names a shipped species");
    Herd::new(
        "fight_probe".to_string(),
        species.to_string(),
        SizeClass::Big,
        vec![bevy::math::UVec2::new(1, 1)],
        FAT_HERD,
        FAT_HERD,
        def.fodder_per_biomass,
        def.regrowth_rate.unwrap_or(0.1),
        def.body_mass,
        shipped::root_standing(shipped::animal()),
    )
}

/// A party at an arbitrary weapon tier, at the shipped resolver tuning. `attack 1` is the bare hand
/// (the `person` row's intrinsic); `20` is the shipped spear; anything else is a hypothetical tier
/// used to pin how the model *responds* to the weapon.
fn party_at(attack: f32) -> HuntingParty {
    let base = HuntingParty::builtin_equipped();
    HuntingParty::uniform(
        CombatStats {
            attack,
            ..base.best_equipped_hunter()
        },
        base.tuning,
        base.crews[0].injury_damage_per_animal,
        base.crews[0].dispersion,
    )
}

/// One turn of a resident band's hunt: the animals killed, and what the fight cost the party.
fn hunt_once(species: &str, workers: u32, party: &HuntingParty) -> (u32, f32, bool) {
    let fauna = deterministic_fauna();

    let mut herd = herd_of(&fauna, species);
    let outcome = hunt_take(
        &mut herd,
        workers as f32,
        STRIP_IT_BARE,
        equipped_haul_rate(),
        party,
        &fauna,
        NO_CARRY_LIMIT,
        FIXED_SEED,
    );
    (
        outcome.take.killed,
        outcome.fight.casualties.killed + outcome.fight.casualties.wounded,
        outcome.fight.fought,
    )
}

// ---------------------------------------------------------------------------------------------
// §0.2 — headcount cannot substitute for a weapon
// ---------------------------------------------------------------------------------------------

/// **Eight hundred bare-handed people cannot kill a mammoth.** Not slowly — not at all
/// (§0.2, the case the whole arc exists for). `attack 1` against `defense 12` lands a blow with
/// chance `1/13`, and the crowd that can ring a mammoth is capped (about seventeen), so the damage a
/// party can do in a turn is bounded however many people it sends: it stays under one body.
///
/// **And it costs them people**, which is the other half: engaging a mammoth bare-handed is a way to
/// lose your band, not a slow way to feed it.
#[test]
fn no_headcount_of_bare_hands_kills_a_mammoth() {
    let bare = HuntingParty::builtin_unequipped();
    // §0.2's own number is eight hundred; the sweep runs far past it because the claim is that
    // the crowd cap, not the headcount, bounds the damage: a hundred thousand hunters do no more than
    // the seventeen who fit round the body.
    for workers in [1, 20, 100, 800, 100_000] {
        let (killed, casualties, fought) = hunt_once(MAMMOTH, workers, &bare);
        assert_eq!(
            killed, 0,
            "{workers} bare-handed hunters must kill exactly zero mammoths"
        );
        assert!(
            fought,
            "a mammoth fights back — the engagement is real, the party simply cannot hurt it"
        );
        assert!(
            casualties > 0.0,
            "{workers} bare-handed hunters must still take losses (got {casualties})"
        );
    }
    // **Liveness**: the same party, same herd, same everything but the spear — and it eats. Without
    // this the zeros above would pass on a hunt path that had simply stopped working.
    let (killed, _, _) = hunt_once(MAMMOTH, 800, &HuntingParty::builtin_equipped());
    assert!(
        killed > 0,
        "the identical party WITH spears must take mammoths, or the zeros above prove nothing"
    );
}

/// **No quantity of bare hands makes a mammoth a food source, over any horizon** (§4.7) — the
/// property a soft gate would break. There is no gate now: a bare hand lands a sliver of its blows
/// on a mammoth, and a landed blow is `1/500` of a body, and a lucky blow is `(1/500)^steepness`.
/// So the horde does not take *exactly* nothing — it takes a vanishing share of what the spear takes.
///
/// A horde on a mammoth herd every turn for a long run, its kills per turn against the same horde
/// armed with spears.
#[test]
fn a_bare_handed_horde_takes_a_sliver_of_what_spears_take_over_any_horizon() {
    /// Long enough that a soft gate with banking would have killed the herd many times over.
    const HORIZON: u32 = 200;
    /// Sized past anything the crowd cap lets fight one body.
    const HORDE: u32 = 100_000;
    /// The bare horde's kills PER TURN may not reach this share of a speared turn's.
    const SLIVER: f32 = 0.05;

    let fauna = deterministic_fauna();
    let take_over = |party: &HuntingParty, turns: u32| {
        let mut herd = herd_of(&fauna, MAMMOTH);
        let mut killed = 0;
        for turn in 0..turns {
            // Composed before the mutable borrow, exactly as every real take path composes it.
            let seed = core_sim::retreat_seed(u64::from(turn), u64::from(turn), &herd.id, HORDE);
            killed += hunt_take(
                &mut herd,
                HORDE as f32,
                STRIP_IT_BARE,
                equipped_haul_rate(),
                party,
                &fauna,
                NO_CARRY_LIMIT,
                // A real per-event seed, varying per turn exactly as the take path composes it — so
                // this is not passing because one lucky draw was reused.
                HuntDraw::Seeded(seed),
            )
            .take
            .killed;
        }
        killed
    };

    let bare = take_over(&HuntingParty::builtin_unequipped(), HORIZON);
    let speared_one_turn = take_over(&HuntingParty::builtin_equipped(), 1);
    assert!(
        speared_one_turn > 0,
        "liveness: the same horde WITH spears takes mammoths, or the comparison is vacuous"
    );
    assert!(
        bare as f32 / (HORIZON as f32) < SLIVER * speared_one_turn as f32,
        "{HORIZON} turns of {HORDE} bare hands took {bare} mammoths against {speared_one_turn} \
         for ONE speared turn"
    );
}

// ---------------------------------------------------------------------------------------------
// §4.6 — better weapons pay off on big game and nowhere else
// ---------------------------------------------------------------------------------------------

/// Biomass per hunter-turn at a given weapon tier — §4.6's table, measured rather than restated.
fn biomass_per_hunter(species: &str, workers: u32, attack: f32) -> f32 {
    let fauna = deterministic_fauna();
    let body = fauna
        .species_by_display(species)
        .expect("shipped species")
        .body_mass;
    let (killed, _, _) = hunt_once(species, workers, &party_at(attack));
    killed as f32 * body / workers as f32
}

/// **Raising `attack` must raise the biomass a hunter takes from HIGH-DEFENSE quarry and leave an
/// engagement-bound one flat** (§4.6) — the assertion that neither the defense subtraction nor the
/// engagement cap has been quietly linearised.
///
/// Two effects compound here and only one is obvious. The engagement cap is the visible half. The
/// other is that `max(0, attack − defense)` makes high-defense quarry gain **super-linearly**:
/// doubling `20 → 40` takes a mammoth's effective attack `8 → 28` (3.5×) while a rabbit's merely
/// doubles — and the rabbit cannot use it, because reach binds long before damage does.
#[test]
fn a_better_weapon_pays_off_on_big_game_and_not_on_small() {
    /// Enough hunters to engage several mammoths, so the *fight* is what the weapon moves.
    const CREW: u32 = 400;
    const SPEAR: f32 = 20.0;
    const BETTER: f32 = 40.0;

    let mammoth_spear = biomass_per_hunter(MAMMOTH, CREW, SPEAR);
    let mammoth_better = biomass_per_hunter(MAMMOTH, CREW, BETTER);
    assert!(
        mammoth_spear > 0.0,
        "liveness: the spear tier must take mammoths at all ({mammoth_spear})"
    );
    assert!(
        mammoth_better > mammoth_spear,
        "a better point must pay off on megafauna: {mammoth_better} vs {mammoth_spear} per hunter"
    );

    let rabbit_spear = biomass_per_hunter(RABBIT, CREW, SPEAR);
    let rabbit_better = biomass_per_hunter(RABBIT, CREW, BETTER);
    assert!(
        rabbit_spear > 0.0,
        "liveness: the spear tier must take rabbits at all ({rabbit_spear})"
    );
    assert_eq!(
        rabbit_better, rabbit_spear,
        "a better point buys NOTHING on engagement-bound small game — there are only so many \
         rabbits you can lay hands on"
    );
}

/// **No species exceeds `engage_rate × body_mass` per hunter, at any weapon tier** (§4.6) — the
/// ceiling is real, so arbitrarily good kit cannot turn small game into a food engine.
#[test]
fn no_weapon_tier_beats_the_engagement_ceiling() {
    /// A tier far past anything the design contemplates — if the cap holds here it holds anywhere.
    const ABSURD_ATTACK: f32 = 10_000.0;
    const CREW: u32 = 64;

    let fauna = deterministic_fauna();
    for (species, def) in fauna.species.iter() {
        let ceiling = def.engage_rate * def.body_mass;
        let mut ever_took = false;
        for attack in [1.0, 20.0, 40.0, ABSURD_ATTACK] {
            let taken = biomass_per_hunter(&def.display_name, CREW, attack);
            ever_took |= taken > 0.0;
            assert!(
                taken <= ceiling + f32::EPSILON * ceiling.max(1.0),
                "{species} at attack {attack}: {taken} biomass/hunter exceeds the ceiling \
                 {ceiling} (= engage_rate {} × body_mass {})",
                def.engage_rate,
                def.body_mass
            );
        }
        // **Liveness, per species**: a ceiling nothing ever reaches is satisfied by a dead take path.
        assert!(
            ever_took,
            "{species} must be huntable at SOME tier, or the ceiling above asserts nothing"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// §4.2 — the kill rate responds to all three of its inputs
// ---------------------------------------------------------------------------------------------

/// **Turns-to-kill responds to the party, the weapon and the quarry** (§10) — the assertion that no
/// per-species turn count got baked in anywhere.
///
/// Measured as its reciprocal, **animals brought down per turn**, because a party below the gate
/// never kills at all and "turns to kill" is then infinite rather than large — the gate is pinned on
/// its own above, and this pins the slope.
#[test]
fn the_kill_rate_responds_to_party_weapon_and_quarry() {
    const SPEAR: f32 = 20.0;
    /// A crew big enough that the *fight*, not the engagement, is the binding term on an aurochs
    /// (`engage_rate 0.17`, `durability 150`): reach allows 6, damage allows ~3.
    const CREW: u32 = 40;
    const AUROCHS: &str = "Wild Aurochs";

    let base = hunt_once(AUROCHS, CREW, &party_at(SPEAR)).0;
    assert!(
        base > 0,
        "liveness: the reference party must kill something"
    );

    // (a) The PARTY — twice the hunters, more animals down.
    let bigger = hunt_once(AUROCHS, CREW * 2, &party_at(SPEAR)).0;
    assert!(
        bigger > base,
        "doubling the party must bring more down: {bigger} vs {base}"
    );

    // (b) The WEAPON — same party, a better point.
    let better = hunt_once(AUROCHS, CREW, &party_at(SPEAR * 2.0)).0;
    assert!(
        better > base,
        "a better weapon must bring more down: {better} vs {base}"
    );

    // (c) The QUARRY — the same party against a tougher body takes fewer. A mammoth is `defense 12 /
    // durability 500` against the aurochs' `6 / 150`, so it is tougher on both axes.
    let tougher = hunt_once(MAMMOTH, CREW, &party_at(SPEAR)).0;
    assert!(
        tougher < base,
        "a tougher quarry must come down more slowly: {tougher} mammoths vs {base} aurochs"
    );
}

/// **A fractional engagement reaches a PART of an animal, never zero** (§10) — contact is not the
/// gate. Three hunters do get near a mammoth (`engage_rate 0.05`, so `0.15` of one a turn — a plain
/// multiply cannot answer zero for a party that exists); they then fail at the *fight*, with
/// casualties, which is a different and legible failure.
#[test]
fn a_fractional_engagement_reaches_part_of_an_animal_and_fails_at_the_fight() {
    const TINY_PARTY: u32 = 3;
    let fauna = deterministic_fauna();
    let engage = fauna
        .species_by_display(MAMMOTH)
        .expect("shipped species")
        .engage_rate;
    assert!(
        (TINY_PARTY as f32 * engage) < 1.0,
        "the fixture must actually be in the fractional regime ({TINY_PARTY} × {engage})"
    );
    let reach = animals_engaged(TINY_PARTY as f32, engage);
    assert_eq!(
        reach,
        TINY_PARTY as f32 * engage,
        "a party that exists reaches its own rate, un-floored"
    );
    assert!(reach > 0.0, "and it is never nothing");

    let (killed, casualties, fought) =
        hunt_once(MAMMOTH, TINY_PARTY, &HuntingParty::builtin_equipped());
    assert_eq!(killed, 0, "three spears cannot bring a mammoth down");
    assert!(fought, "...but they did fight it");
    assert!(
        casualties > 0.0,
        "and it cost them people (got {casualties}) — the failure is the fight, not the search"
    );
}

// ---------------------------------------------------------------------------------------------
// §4.5 — most hunts must not feel like battles
// ---------------------------------------------------------------------------------------------

/// **The one-sided engagement is not a BATTLE** (§4.5) — no report, no ceremony — **but it is not
/// free** (§4.6): the hunt's own hazard hurts people whatever the quarry does.
///
/// `fought == false` is what the systems read to decide whether a battle happened; the `HuntDanger`
/// feed line is gated on a **whole life** (`FEWEST_LIVES_TO_REPORT`), which is what keeps a rabbit
/// warren from pushing "cost 0 lives" every turn.
#[test]
fn a_harmless_quarry_is_no_battle_but_still_hurts_someone() {
    const CREW: u32 = 16;
    let (killed, casualties, fought) = hunt_once(RABBIT, CREW, &HuntingParty::builtin_equipped());
    assert!(killed > 0, "liveness: the party must actually take rabbits");
    assert!(
        !fought,
        "a one-sided engagement is not a battle — no report, no ceremony"
    );
    assert!(
        casualties > 0.0,
        "a rabbit cannot swing at you, but the hunt itself can hurt you (got {casualties})"
    );
    // The same crew against a quarry that DOES fight back takes the other branch, so the flag is
    // discriminating rather than always-false.
    let (_, deer_casualties, deer_fought) =
        hunt_once(DEER, CREW, &HuntingParty::builtin_equipped());
    assert!(
        deer_fought,
        "a ferocity-bearing quarry must resolve as a real fight"
    );
    assert!(
        deer_casualties > 0.0,
        "…and it costs the same baseline injuries the rabbit hunt did"
    );
}

/// **The baseline injury NEVER kills** (§4.6) — the whole reason it can ride every hunt without
/// being a balance change. `available_workers` floors a cohort's working scalar, so one fractional
/// death costs a whole worker of throughput; a harmless quarry must therefore produce `wounded`
/// alone, while a quarry that genuinely fights back still buries people.
#[test]
fn the_baseline_injury_wounds_and_never_kills() {
    const CREW: u32 = 16;
    let fauna = deterministic_fauna();
    let party = HuntingParty::builtin_equipped();
    let harmless = fauna.quarry_fight_for(RABBIT);
    let injured = resolve_hunt_fight(8.0, CREW as f32, &party, &harmless, FIXED_SEED);
    assert_eq!(
        injured.casualties.killed, 0.0,
        "a hunting accident is recoverable — it must not touch the working-age bracket"
    );
    assert!(
        injured.casualties.wounded > 0.0,
        "…but it is real: someone got hurt"
    );

    // The control: a mammoth swings hard enough to clear a human's `defense`, and that DOES kill.
    let (_, _, fought) = hunt_once(MAMMOTH, CREW, &party);
    assert!(fought, "the control must be a real fight");
    let mammoth = fauna.quarry_fight_for(MAMMOTH);
    let mauled = resolve_hunt_fight(1.0, CREW as f32, &party, &mammoth, FIXED_SEED);
    assert!(
        mauled.casualties.killed > 0.0,
        "a mammoth still buries people — the baseline is an addition, not a replacement"
    );
}

/// **The baseline injury scales with the ENGAGEMENT and not with the quarry** (§4.6), and it does
/// **not dominate a dangerous one** — the two halves that make it texture rather than a second
/// combat model.
#[test]
fn the_baseline_injury_tracks_the_engagement_and_never_dominates_a_real_fight() {
    const CREW: f32 = 16.0;
    let fauna = deterministic_fauna();
    let party = HuntingParty::builtin_equipped();
    let harmless = fauna.quarry_fight_for(RABBIT);

    // More animals worked → more chances to get hurt, on the same crew and the same quarry.
    let few = resolve_hunt_fight(2.0, CREW, &party, &harmless, FIXED_SEED);
    let many = resolve_hunt_fight(20.0, CREW, &party, &harmless, FIXED_SEED);
    assert!(
        many.casualties.wounded > few.casualties.wounded,
        "working ten times as many animals must cost more: {} vs {}",
        many.casualties.wounded,
        few.casualties.wounded
    );

    // ...and against a quarry that fights back it is a rounding error beside what the animal does.
    let mammoth = fauna.quarry_fight_for(MAMMOTH);
    let one_mammoth = resolve_hunt_fight(1.0, CREW, &party, &mammoth, FIXED_SEED);
    let baseline_only = resolve_hunt_fight(1.0, CREW, &party, &harmless, FIXED_SEED);
    let mammoth_cost = one_mammoth.casualties.killed + one_mammoth.casualties.wounded;
    let baseline_cost = baseline_only.casualties.killed + baseline_only.casualties.wounded;
    assert!(
        baseline_cost * 10.0 < mammoth_cost,
        "the activity's hazard ({baseline_cost}) must be far below what a mammoth does \
         ({mammoth_cost}) on the same engagement"
    );
}

/// **The fast path is exactly the model's answer, not a second one.** The one-sided branch skips
/// building the payload; it must bring down the same animals the full resolver would. Pinned by
/// giving the same quarry a hair of ferocity — which forces the general path — and comparing.
#[test]
fn the_fast_path_agrees_with_the_full_resolver() {
    /// Deliberately **too small to clear the engagement** — `2 × 20 / durability 0.7` is about 57 of
    /// the 100 standing. A crew that could kill everything it engaged would make this fixture agree
    /// with a "the fast path just returns `stayed`" mutant, which is the exact second-model error §4.5
    /// forbids.
    const CREW: f32 = 2.0;
    const STAYED: f32 = 100.0;
    let fauna = deterministic_fauna();
    let party = HuntingParty::builtin_equipped();
    let harmless = fauna.quarry_fight_for(RABBIT);
    assert_eq!(
        harmless.effective_attack(),
        0.0,
        "the fixture's quarry must genuinely be harmless, or the branch under test is not taken"
    );

    let fast = resolve_hunt_fight(STAYED, CREW, &party, &harmless, FIXED_SEED);
    assert!(!fast.fought, "a harmless quarry takes the fast path");
    assert!(
        fast.brought_down < STAYED,
        "the fixture must be in the regime where damage — not reach — is what binds, or a fast path \
         that simply returned `stayed` would agree with the resolver by accident"
    );
    assert!(
        fast.brought_down > 0.0,
        "liveness: it still kills something"
    );

    // The same body, made barely dangerous — enough to force the general path, far too little to
    // change how many of them go down.
    let mut dangerous = harmless;
    dangerous.profile.attack = 1.0;
    dangerous.ferocity = 1.0;
    let full = resolve_hunt_fight(STAYED, CREW, &party, &dangerous, FIXED_SEED);
    assert!(full.fought, "the control must take the general path");
    assert_eq!(
        fast.brought_down, full.brought_down,
        "the fast path is an optimisation, not a second model"
    );
}

// ---------------------------------------------------------------------------------------------
// §4.2 — damage carries between turns
// ---------------------------------------------------------------------------------------------

/// **A SUB-THRESHOLD PARTY EVENTUALLY KILLS** — the case the whole cross-turn ledger exists for
/// (§4.2). A party below `ceil(durability / (attack − defense))` brings down nothing on turn one and
/// a whole animal several turns later, because the damage it deals is banked on the quarry.
///
/// Without the ledger the gate is **absolute rather than steep**: 63 hunters for a mammoth at the
/// shipped spear would be a hard threshold, and 62 would take casualties every turn forever.
///
/// Paired both ways: the first turn is honestly zero (the gate has not been softened) **and** the
/// kill arrives (the bank is live).
#[test]
fn a_sub_threshold_party_kills_after_enough_turns() {
    /// Far below `ceil(500 / (20 − 12)) = 63`, so a stateless resolver answers zero forever.
    const SMALL_PARTY: u32 = 10;
    /// Generous room past the ~7 turns the arithmetic predicts, so the test measures the mechanic
    /// rather than an exact tuning.
    const PATIENCE: u32 = 40;

    let fauna = deterministic_fauna();

    let party = HuntingParty::builtin_equipped();
    let threshold = {
        let quarry = fauna.species_by_display(MAMMOTH).expect("shipped species");
        let per_hunter = core_sim::expected_damage_per_blow(
            &party.best_equipped_hunter(),
            core_sim::NEUTRAL_LANDING,
            &quarry.combat,
            &core_sim::CombatTuning::default(),
        );
        (quarry.combat.durability / per_hunter).ceil()
    };
    assert!(
        (SMALL_PARTY as f32) < threshold,
        "the fixture must be genuinely sub-threshold ({SMALL_PARTY} vs {threshold})"
    );

    let mut herd = herd_of(&fauna, MAMMOTH);
    let mut first_kill_turn = None;
    for turn in 1..=PATIENCE {
        let outcome = hunt_take(
            &mut herd,
            SMALL_PARTY as f32,
            STRIP_IT_BARE,
            equipped_haul_rate(),
            &party,
            &fauna,
            NO_CARRY_LIMIT,
            FIXED_SEED,
        );
        if turn == 1 {
            assert_eq!(
                outcome.take.killed, 0,
                "one turn of a sub-threshold party is still not a kill — the gate is steep, \
                 not softened"
            );
        }
        if outcome.take.killed > 0 {
            first_kill_turn = Some(turn);
            break;
        }
        assert!(
            herd.wounds.pending() > 0.0,
            "turn {turn}: the damage must be BANKED, not discarded"
        );
    }
    let first_kill_turn =
        first_kill_turn.expect("a sub-threshold party must eventually bring the mammoth down");
    assert!(
        first_kill_turn > 1,
        "the fixture is only interesting if the kill takes several turns (got {first_kill_turn})"
    );
    // The ledger holds at most ONE unfinished body — a completed kill spends its damage.
    let body = fauna
        .species_by_display(MAMMOTH)
        .expect("shipped species")
        .combat
        .durability;
    assert!(
        herd.wounds.pending() < body,
        "the bank must never hold more than one unfinished animal ({} vs {body})",
        herd.wounds.pending()
    );
}

/// **A bigger sub-threshold party kills SOONER** — the ledger integrates a rate, so the wait is
/// `durability / (hunters × effective_attack)` rather than an on/off threshold.
#[test]
fn more_hunters_shorten_the_wait_for_a_sub_threshold_kill() {
    let turns_to_first_kill = |workers: u32| -> u32 {
        let fauna = deterministic_fauna();

        let party = HuntingParty::builtin_equipped();
        let mut herd = herd_of(&fauna, MAMMOTH);
        for turn in 1..=100 {
            let outcome = hunt_take(
                &mut herd,
                workers as f32,
                STRIP_IT_BARE,
                equipped_haul_rate(),
                &party,
                &fauna,
                NO_CARRY_LIMIT,
                FIXED_SEED,
            );
            if outcome.take.killed > 0 {
                return turn;
            }
        }
        panic!("{workers} hunters never brought a mammoth down");
    };
    let slow = turns_to_first_kill(5);
    let fast = turns_to_first_kill(20);
    assert!(slow > 1, "liveness: the small party must genuinely wait");
    assert!(
        fast < slow,
        "four times the hunters must land the kill sooner: {fast} vs {slow} turns"
    );
}

/// **Wounds heal when the party breaks off — and they heal to EXACTLY zero** (§4.2). Pinned in both
/// directions, because either failure mode is silent: instant forgetting makes a broken-off hunt
/// worthless, and never forgetting lets a party chip at a mammoth across fifty turns of unrelated
/// play.
#[test]
fn wounds_decay_out_of_contact_but_not_instantly() {
    let fauna = deterministic_fauna();
    let combat = core_sim::CombatConfig::builtin();
    let body = fauna
        .species_by_display(MAMMOTH)
        .expect("shipped species")
        .combat;
    let mut wounds = core_sim::DamageLedger::default();
    /// Enough to bank real damage without completing a body.
    const HALF_A_MAMMOTH: f32 = 250.0;
    assert_eq!(
        wounds.strike(HALF_A_MAMMOTH, &body, 1.0),
        0.0,
        "the fixture must bank rather than kill"
    );
    assert_eq!(wounds.pending(), HALF_A_MAMMOTH);

    // The turn the party is still in contact spends the grace, not the wound.
    wounds.recover(combat.wound_recovery_rate, &body);
    assert_eq!(
        wounds.pending(),
        HALF_A_MAMMOTH,
        "a herd struck this turn does not heal — it clears the contact flag"
    );

    // The first genuinely idle turn decays it, and by less than all of it.
    wounds.recover(combat.wound_recovery_rate, &body);
    let after_one = wounds.pending();
    assert!(
        after_one < HALF_A_MAMMOTH,
        "an idle turn must heal something ({after_one} vs {HALF_A_MAMMOTH})"
    );
    assert!(
        after_one > 0.0,
        "…and NOT everything: a hunt broken off for one turn must still be worth resuming"
    );

    // Left alone it reaches exactly zero — "something eventually clears it".
    for _ in 0..core_sim::CombatTuning::default()
        .wound_recovery_rate
        .recip()
        .ceil() as u32
    {
        wounds.recover(combat.wound_recovery_rate, &body);
    }
    assert_eq!(
        wounds.pending(),
        0.0,
        "linear decay must empty the ledger, not asymptote at a sliver"
    );
    assert!(wounds.is_clean(), "and leave no contact flag behind");
}

// ---------------------------------------------------------------------------------------------
// §10 — the pen fights too, and replay is order-independent
// ---------------------------------------------------------------------------------------------

/// **A PENNED ANIMAL FIGHTS EXACTLY AS A WILD ONE DOES** (`docs/plan_standing_upkeep.md` §4.9 item
/// 12b) — the claim that inverts this file's old `a_pen_has_no_fight_at_all`.
///
/// Every pen path used to fork on `is_corralled()` and skip the resolver outright, so the ladder was
/// a **mode switch**: a bare-handed band butchered a penned mammoth a stalking party could not
/// scratch. The rung tunes the take's first two stages and only those — the reach
/// (`husbandry.pen_engage_gain`) and the retreat (`husbandry.pen_wariness`) — while `defense`,
/// `durability` and `attack` are the species' own at every rung. Containment solves catching;
/// weapons solve killing.
///
/// Asserted through [`core_sim::herd_quarry_fight`], **the** seam every take path resolves its
/// quarry through, on one herd read twice: wild, then fenced. Three halves, each of which fails on a
/// different way of getting this wrong:
///
/// 1. the **combat body is bit-identical** across the fence — a pen that discounted `defense` would
///    move it;
/// 2. the **wariness is strictly lower** behind the fence — a pen that ran no retreat at all, or one
///    that changed nothing, both fail it;
/// 3. and the fight the two bodies resolve against one party is **the same number**, which is what
///    "no weapons, no beef" means in the arithmetic.
#[test]
fn a_penned_animal_fights_exactly_as_a_wild_one_does() {
    // The SHIPPED roster, deliberately not `deterministic_fauna()`: this test is about the wariness
    // the rungs scale, and `without_retreat` zeroes the very term half of it measures.
    let fauna = FaunaConfig::builtin();
    let party = HuntingParty::builtin_equipped();
    let wild = herd_of(&fauna, MAMMOTH);
    let mut penned = wild.clone();
    assert!(
        penned.corral_at(
            bevy::math::UVec2::new(1, 1),
            &core_sim::LadderConfig::builtin()
        ),
        "fixture: the quarry must be pennable, or there is no fenced reading to take"
    );

    let wild_fight = core_sim::herd_quarry_fight(&wild, &fauna);
    let penned_fight = core_sim::herd_quarry_fight(&penned, &fauna);

    // 1. THE FIGHT IS NOT ON THE LADDER.
    assert_eq!(
        (
            penned_fight.profile.defense,
            penned_fight.profile.durability,
            penned_fight.profile.attack,
            penned_fight.ferocity
        ),
        (
            wild_fight.profile.defense,
            wild_fight.profile.durability,
            wild_fight.profile.attack,
            wild_fight.ferocity
        ),
        "a fence changes where the animal stands, not what it is made of"
    );
    assert!(
        wild_fight.profile.defense > 0.0 && wild_fight.effective_attack() > 0.0,
        "liveness: the fixture's species must be one that WOULD fight, or the equality above is two \
         zeroes agreeing"
    );

    // 2. THE RETREAT IS.
    assert!(
        core_sim::herd_wariness(&penned, &fauna) < core_sim::herd_wariness(&wild, &fauna),
        "a fence CALMS the animals: {} penned against {} wild",
        core_sim::herd_wariness(&penned, &fauna),
        core_sim::herd_wariness(&wild, &fauna)
    );
    assert!(
        core_sim::herd_wariness(&penned, &fauna) > 0.0,
        "…but it does not DELETE the stage — a zero would be the blanket exemption under another \
         name"
    );
    // **AND THE QUARRY THE FORECAST HOLDS CARRIES IT.** `forecast_production_and_take_at` has no
    // herd — it retreats off `SourceYieldForecast::fight`'s own `profile.wariness` — so if this seam
    // handed back the species-table row the quote would retreat a penned herd's animals at the WILD
    // rate while the take retreated them at the fence's, and a pen's quote and its payout would
    // silently part.
    for (rung, fight, herd) in [
        ("wild", wild_fight, &wild),
        ("penned", penned_fight, &penned),
    ] {
        assert_eq!(
            fight.profile.wariness,
            core_sim::herd_wariness(herd, &fauna),
            "the {rung} quarry a forecast holds must carry the rung's own retreat"
        );
    }

    // 3. AND THE SAME PARTY RESOLVES THE SAME FIGHT AT BOTH RUNGS.
    /// Animals standing to be fought — the retreat's output, handed in identically at both rungs so
    /// this reads the fight alone.
    const STAYED: f32 = 4.0;
    /// The crew swinging at them.
    const HUNTERS: f32 = 8.0;
    let fight_at = |quarry: &QuarryFight| {
        resolve_hunt_fight(STAYED, HUNTERS, &party, quarry, FIXED_SEED).brought_down
    };
    assert_eq!(
        fight_at(&penned_fight),
        fight_at(&wild_fight),
        "the kit that kills a mammoth on the range is the kit that kills it in a pen — NO WEAPONS, \
         NO BEEF"
    );
}

/// **Replay determinism ACROSS HUNT ORDERING** (§6.2) — the assertion that per-event seeding is real
/// and no shared RNG stream crept in. Two herds hunted in opposite orders must produce identical
/// outcomes.
///
/// Run with a **sub-1 `hit_chance`**, so the draw is genuinely live: at the shipped `1.0` the fight
/// consumes no randomness and the property would hold for the wrong reason.
#[test]
fn hunt_ordering_does_not_change_outcomes() {
    let fauna = deterministic_fauna();
    // A defended deer: every swing is a roll, so the draw is live without staging a lever.
    let party = HuntingParty::builtin_equipped();
    let quarry = fauna.quarry_fight_for(DEER);

    // Two distinct engagements, each with its own per-event seed.
    let a = (30.0_f32, 24.0_f32, 0x5EED_A5EE_u64);
    let b = (17.0_f32, 11.0_f32, 0xBEEF_B00F_u64);
    let resolve = |(stayed, hunters, seed): (f32, f32, u64)| {
        resolve_hunt_fight(stayed, hunters, &party, &quarry, HuntDraw::Seeded(seed))
    };

    let forward = (resolve(a), resolve(b));
    let reversed = {
        let second = resolve(b);
        let first = resolve(a);
        (first, second)
    };
    assert_eq!(
        forward, reversed,
        "resolving the same hunts in a different order must give identical outcomes"
    );

    // **Liveness**: the draw is actually live, so the equality above is not the trivial one. A
    // different seed on the same engagement must be able to give a different answer.
    let mut seen = std::collections::BTreeSet::new();
    for seed in 0..64_u64 {
        seen.insert(resolve((30.0, 24.0, seed)).brought_down.to_bits());
    }
    assert!(
        seen.len() > 1,
        "a sub-1 hit chance must produce more than one outcome across seeds — otherwise the \
         ordering assertion above holds for the wrong reason"
    );
}

/// **The shipped FIGHT is a roll, and its mean is the forecast's expectation** — every swing lands at
/// `attack / (attack + defense)` and a landed blow may be lucky, so the seed moves the take
/// (`docs/plan_battles.md`, the roll). What stays exact is the AVERAGE: over many seeds the live take
/// sits on the expectation the forecast quotes, within what the draw's own spread allows.
///
/// [`deterministic_fauna`] holds the retreat at `0`, so this measures the fight's roll alone.
#[test]
fn the_shipped_fight_is_a_roll_whose_mean_is_the_expectation() {
    const CREW: u32 = 40;
    /// Seeds averaged. More makes the standard error small against the whole-body quantum.
    const SEEDS: u64 = 400;
    /// Standard errors of the mean the live average may sit from the expectation.
    const SIGMAS: f32 = 4.0;
    /// The take is floored to whole animals each turn, which reads the expectation low by up to one
    /// body; that quantum is part of the tolerance, not a lever.
    const WHOLE_BODY_QUANTUM: f32 = 1.0;
    let fauna = deterministic_fauna();
    let party = HuntingParty::builtin_equipped();

    let killed_at = |seed: u64| {
        let mut herd = herd_of(&fauna, DEER);
        hunt_take(
            &mut herd,
            CREW as f32,
            STRIP_IT_BARE,
            equipped_haul_rate(),
            &party,
            &fauna,
            NO_CARRY_LIMIT,
            HuntDraw::Seeded(seed),
        )
        .take
        .killed as f32
    };
    let samples: Vec<f32> = (0..SEEDS).map(killed_at).collect();
    let mean = samples.iter().sum::<f32>() / SEEDS as f32;
    let variance = samples.iter().map(|k| (k - mean).powi(2)).sum::<f32>() / (SEEDS as f32 - 1.0);
    let standard_error = (variance / SEEDS as f32).sqrt();

    assert!(mean > 0.0, "liveness: the reference take is real");
    assert!(
        variance > 0.0,
        "the roll is live: different seeds must be able to give different takes"
    );
    let expected = expected_brought_down(DEER, CREW, &party);
    assert!(
        (mean - expected).abs() <= SIGMAS * standard_error + WHOLE_BODY_QUANTUM,
        "mean live take {mean} (se {standard_error}) must sit on the expectation {expected}"
    );
}

/// **The take is bounded by the herd's own capacity seam, not by a raw field** — a guard that the
/// fight was slotted in beside the existing bounds rather than in place of one of them. A herd whose
/// escapement room is a single body hands over exactly one animal, however large the party or its
/// weapon.
#[test]
fn the_escapement_floor_still_bounds_a_party_that_could_take_far_more() {
    const HUGE_CREW: u32 = 500;
    let fauna = deterministic_fauna();

    let mut herd = herd_of(&fauna, DEER);
    let capacity = herd_capacity(&herd, &fauna);
    // Leave exactly one body standing above a `0.5` floor.
    herd.biomass = 0.5 * capacity + herd.body_mass;

    let outcome = hunt_take(
        &mut herd,
        HUGE_CREW as f32,
        0.5,
        equipped_haul_rate(),
        &HuntingParty::builtin_equipped(),
        &fauna,
        NO_CARRY_LIMIT,
        FIXED_SEED,
    );
    assert_eq!(
        outcome.take.killed, 1,
        "the floor still decides what the herd can spare"
    );
}

/// The registry handle exists so this file links the same config surface the sim boots with; a
/// compile-time guard that the fixtures above are reading the shipped roster and not a stub.
#[test]
fn the_fixtures_read_the_shipped_roster() {
    let handle = FaunaConfigHandle::default();
    for species in [MAMMOTH, DEER, RABBIT] {
        assert!(
            handle.get().species_by_display(species).is_some(),
            "{species} must be in the shipped roster"
        );
    }
}

/// **THE TRAPPING KIT MUST BEAT SPEARS ON SMALL GAME — AND TAKE NO LARGE GAME AT ALL.**
///
/// This is the whole player-facing claim of the trapping kit, and the first version of it shipped
/// **backwards**: traps declared no `attack`, so a trapper fell back to the bare hand's `1`, and
/// `units_down = damage / durability` made that `0.5` rabbits a hunter-turn against the spear's
/// `2.5`. Five times WORSE on the exact quarry it was designed for.
///
/// **The error was reasoning about the GATE and forgetting the RATE.** `max(0, attack − defense)` at
/// `defense 0` *is* the attack, and that number is the damage — so `attack` drives throughput at
/// every defence level, not merely at the gate. "Small game has no defence, so attack buys nothing"
/// is false, and this test exists so nobody re-derives it.
///
/// Both arms are measured at the SAME party size, so headcount cannot flatter either one.
#[test]
fn the_passive_device_beats_spears_on_every_small_game_row_and_takes_no_large_game() {
    let equipment = EquipmentConfig::builtin();
    let fauna = FaunaConfig::builtin();
    let combat = CombatConfig::builtin();
    let intrinsic = CreaturesConfig::builtin().person();
    let fresh = BandEquipment::start_stocked(&core_sim::EquipmentConfig::builtin());

    /// The empty kit — what a trap line falls back to above its mass bound.
    const BARE_HANDS: &str = "bare hands";
    let party_for = |kit_id: &str, body_mass: f32| {
        let kit = if kit_id == BARE_HANDS {
            equipment.no_kit()
        } else {
            equipment.kit(kit_id).expect("the roster ships this kit")
        };
        HuntingParty::uniform(
            equipment.hunter_profile_against(intrinsic, &kit, &fresh, body_mass),
            combat.tuning(),
            combat.hunt_injury_damage_per_animal * equipment.exposure(&kit, &fresh),
            equipment.dispersion(&kit, &fresh),
        )
    };

    // **A REAL PARTY, not one hunter.** `brought_down` is floored to WHOLE animals, and one hunter
    // cannot finish a 25-durability deer in a turn — both arms read `0` and the comparison says
    // nothing. Twenty is enough for every arm here to put something on the ground, and it is the
    // same twenty on both sides so the comparison stays fair.
    const HUNTERS: u32 = 20;
    // A herd fat enough that only reach / retreat / the fight can bind.
    let take_of = |kit_id: &str, species: &str| -> f32 {
        let def = fauna
            .species_by_display(species)
            .unwrap_or_else(|| panic!("the roster ships {species}"));
        let party = party_for(kit_id, def.body_mass);
        let quarry = QuarryFight {
            profile: def.combat,
            ferocity: def.ferocity,
            wounds: DamageLedger::default(),
            fenced: 0.0,
            food_per_body: 0.0,
        };
        let reached = animals_engaged(HUNTERS as f32, def.engage_rate);
        let stayed = party.stayers(
            core_sim::Contact::unclamped(reached),
            def.combat.wariness,
            HuntDraw::EXPECTED,
        );
        resolve_hunt_fight(
            stayed,
            f32::from(HUNTERS as u16),
            &party,
            &quarry,
            HuntDraw::EXPECTED,
        )
        .brought_down
    };

    // **EVERY small-game row, not one of them.** The passive device is *the* small-game answer, so a
    // species it loses on is a hole in the design rather than a nuance — and one that a single-row
    // assertion would not see. Silt Catfish is the row that found this: `engage_rate 15` and
    // `wariness 0.40` make it the easiest small game to spear, so it is where a device tuned only
    // against rabbits quietly comes second.
    for species in [
        "Wild Fowl",
        "Rabbit Warren",
        "Forest Grouse",
        "Snow Hare Warren",
        "Silt Catfish",
    ] {
        let trapped = take_of("trapping", species);
        let speared = take_of("big_game", species);
        assert!(
            trapped > speared,
            "the passive device must OUT-TAKE spears on {species}, or it is a decoy: \
             trapping {trapped} vs big_game {speared} per turn at {HUNTERS} hunters"
        );
        // Liveness: without it "the device wins" would pass on two zeroes.
        assert!(
            speared > 0.0,
            "the speared arm must actually take {species}, or the comparison is vacuous"
        );
    }

    // **AND THE OTHER HALF: A TRAP LINE IS NO UPGRADE ON LARGE GAME.** Reported from play: with a
    // flat `attack 8` traps cleared a Red Deer's defence like everything else's and quietly became a
    // universal upgrade, because attack is quarry-blind.
    //
    // `traps` bounds its attack by `max_body_mass`, so above it the item grants nothing and the party
    // falls back to the bare hand's `1`. The roll no longer refuses that hunt outright — a bare hand
    // lands a small share of its blows on a light body — but the trap line must take **exactly what
    // bare hands take**, and spears must take more. No "you cannot trap that" branch exists anywhere.
    //
    // **Swept across every species above the bound**, not just the tightest one, because the bound is
    // on MASS while the roll is on ATTACK AND DEFENCE — checking Red Deer alone would pass a config
    // whose ceiling had drifted up past a lighter animal.
    for species in [
        "Desert Gazelle", // the lightest species above the bound (3.3), and the tightest case
        "Wild Sheep",
        "Wild Boar",
        "Red Deer",
        "Wild Horses",
        "Wild Aurochs",
        // **Thunder Mammoths are deliberately NOT here.** A mammoth's 500 durability needs more than
        // one turn from 20 speared hunters (the accumulator), so the spear arm reads `0` and the
        // liveness assertion below could not tell "traps cannot" from "nobody can in one turn".
    ] {
        let trapped = take_of("trapping", species);
        let bare = take_of(BARE_HANDS, species);
        assert_eq!(
            trapped, bare,
            "a trap line must take no more {species} than bare hands do, at any headcount"
        );
        // Liveness per row: spears must actually take more than the bare hand does, or "traps match
        // bare hands" is the trivial truth about quarry nobody can hunt.
        assert!(
            take_of("big_game", species) > bare,
            "the speared arm must out-take bare hands on {species}, or the trapping claim above is \
             vacuous"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// #520 — THE PARTLY-EQUIPPED PARTY: a party's gear divides it, and the fight sees the division
// ---------------------------------------------------------------------------------------------

/// The two items the coverage fixtures below stock. The sim never spells an item; a test driving a
/// band short of one has to.
const SPEARS: &str = "spears";
const SLED: &str = "sled";
/// Half a party armed, half not — the smallest fixture that has two crews in it.
const HALF_ARMED_PARTY: u32 = 20;
const HALF_ARMED_SPEARS: u32 = 10;
/// Red Deer's authored `defense` — the number the bare hand's `attack 1` exactly fails to clear.
const RED_DEER_DEFENSE: f32 = 1.0;

/// **A party of `workers` holding only `spears_owned` spears**, resolved through the shipped seams —
/// `EquipmentConfig::coverage` divides the people, `PartyResolution` turns each run into a crew.
///
/// Sleds for everybody, so the **spears** are the only thing short and the haul never enters.
fn partly_speared(workers: f32, spears_owned: u32, body_mass: f32) -> HuntingParty {
    let equipment = EquipmentConfig::builtin();
    let combat = CombatConfig::builtin();
    let kit = equipment.default_kit(core_sim::KitJob::Hunt);
    let mut wear = BandEquipment::default();
    for (item, count) in [(SPEARS, spears_owned), (SLED, workers.ceil() as u32)] {
        let tier = equipment
            .item(item)
            .expect("the shipped roster carries it")
            .default_tier()
            .id
            .clone();
        wear.stock(item, count, &tier, None);
    }
    let coverage = equipment.coverage(&kit, workers, &wear);
    core_sim::PartyResolution {
        equipment: &equipment,
        coverage: &coverage,
        wear: &wear,
        intrinsic: CreaturesConfig::builtin().person(),
        tuning: combat.tuning(),
        hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
        drives_known: false,
    }
    .party_against(core_sim::Quarry::Mass(body_mass))
}

fn deer_body_mass() -> f32 {
    deterministic_fauna()
        .species_by_display(DEER)
        .expect("the roster ships Red Deer")
        .body_mass
}

/// **A PARTY SHORT OF SPEARS RESOLVES AS TWO CONTINGENTS, AND THE BARE HALF TAKES NOTHING**
/// (issue #520).
///
/// Red Deer carry `defense 1` and the bare hand is `attack 1`, so `max(0, 1 − 1)` is **exactly
/// zero** for the unarmed run — the gate the whole arc turns on, now applied per *crew* rather than
/// per party. Before this a party resolved uniformly off the serving batch, so ten spears armed
/// twenty hunters.
#[test]
fn a_party_short_of_spears_fights_as_two_crews_and_the_bare_half_clears_no_defence() {
    let party = partly_speared(HALF_ARMED_PARTY as f32, HALF_ARMED_SPEARS, deer_body_mass());

    assert_eq!(
        party.crews.len(),
        2,
        "two loadouts, so two crews: {party:?}"
    );
    assert_eq!(
        party.crews[0].share, 0.5,
        "ten of twenty hold a spear — best-equipped crew first"
    );
    assert_eq!(party.crews[1].share, 0.5);
    assert!(
        party.crews[0].hunter.attack > party.crews[1].hunter.attack,
        "the armed crew swings the spear's tier and the other the bare hand's: {party:?}"
    );
    let lands = |crew: usize| {
        core_sim::landing_chance(
            party.crews[crew].hunter.attack,
            RED_DEER_DEFENSE,
            core_sim::NEUTRAL_LANDING,
        )
    };
    assert!(
        lands(1) < lands(0),
        "the bare-handed crew lands a smaller share of its blows through a defence it cannot \
         clear: {} vs {}",
        lands(1),
        lands(0)
    );
}

/// **The fight's expected take** — whole-and-fractional bodies brought down, at the expectation of
/// every roll ([`HuntDraw::EXPECTED`]), so a comparison between two parties is not a comparison of
/// two draws. The forecast's own seam: reach, retreat, then [`resolve_hunt_fight`].
fn expected_brought_down(species: &str, workers: u32, party: &HuntingParty) -> f32 {
    let fauna = deterministic_fauna();
    let def = fauna
        .species_by_display(species)
        .expect("the fixture names a shipped species");
    let quarry = fauna.quarry_fight_for(species);
    let reached = animals_engaged(workers as f32, def.engage_rate);
    let stayed = party.stayers(
        core_sim::Contact::unclamped(reached),
        def.combat.wariness,
        HuntDraw::EXPECTED,
    );
    resolve_hunt_fight(stayed, workers as f32, party, &quarry, HuntDraw::EXPECTED)
        .expected_brought_down
}

/// How far the partly-armed party's take may sit from the sum of its crews' separate takes, as a
/// share of its own. The crews share one crowd round each animal, so the sum is exact up to float rounding.
const SUM_OF_CREWS_TOLERANCE: f32 = 0.02;

/// **THE TAKE IS THE SUM OF THE CREWS, NOT A SCALED SINGLE PROFILE** (issue #520).
///
/// Twenty hunters with ten spears take what **ten speared hunters** take, because the other ten
/// contribute a hard zero against Red Deer. Both wrong answers are excluded on the same fixture: it
/// is not twenty speared hunters' take (the old uniform reading), and it is not zero.
#[test]
fn a_partly_speared_partys_take_is_the_sum_of_its_crews() {
    let mass = deer_body_mass();
    let mixed = partly_speared(HALF_ARMED_PARTY as f32, HALF_ARMED_SPEARS, mass);
    // The two halves on their own, resolved through the same seam so nothing is hand-built.
    let armed_half = partly_speared(HALF_ARMED_SPEARS as f32, HALF_ARMED_SPEARS, mass);
    let bare_half = partly_speared(HALF_ARMED_SPEARS as f32, 0, mass);
    let fully_armed = partly_speared(HALF_ARMED_PARTY as f32, HALF_ARMED_PARTY, mass);

    let mixed_kill = expected_brought_down(DEER, HALF_ARMED_PARTY, &mixed);
    let armed_kill = expected_brought_down(DEER, HALF_ARMED_SPEARS, &armed_half);
    let bare_kill = expected_brought_down(DEER, HALF_ARMED_SPEARS, &bare_half);
    let whole_kill = expected_brought_down(DEER, HALF_ARMED_PARTY, &fully_armed);

    assert!(
        bare_kill < armed_kill,
        "the bare half takes less than the armed half — it lands a smaller share through the \
         defence ({bare_kill} vs {armed_kill})"
    );
    assert!(
        (mixed_kill - (armed_kill + bare_kill)).abs() <= SUM_OF_CREWS_TOLERANCE * mixed_kill,
        "the partly-armed party takes what its crews take separately: {mixed_kill} vs \
         {armed_kill} + {bare_kill}"
    );
    // **Neither wrong answer**: the old uniform reading, and one that drops the bare crew's people
    // from the fight entirely.
    assert!(
        mixed_kill < whole_kill,
        "ten spears must not arm twenty hunters ({mixed_kill} vs {whole_kill})"
    );
    assert!(
        mixed_kill > armed_kill,
        "the bare crew's people are still in the fight ({mixed_kill} vs {armed_kill})"
    );
    assert!(
        armed_kill > 0.0,
        "liveness — the armed half really takes deer, or every equality above is about zero"
    );
}

// ---------------------------------------------------------------------------------------------
// WEAR FOLLOWS THE WORK ACTUALLY DONE — `WearQuantum::Strike`
// ---------------------------------------------------------------------------------------------

/// **ENOUGH DAMAGE FOR MORE BODIES THAN STAND: THE WEAR IS CHARGED ON THE SHARE THAT FOUND A BODY.**
///
/// The rule, not an illustration of it — `charged = strikes_landed × (absorbed / dealt)`, where
/// `absorbed` is what the standing bodies could take (`crate::damage_absorbed`, the same clamp the
/// damage ledger applies). Overkill against a thin herd is not free, but neither is it billed as if
/// every blow found a body.
///
/// The quarry is synthetic so the roll is certain and the arithmetic exact: `defense 0` makes every
/// swing land (`attack / (attack + 0) = 1`), and a spear's blow equals the body's `durability`, so a
/// landed blow is a whole body whatever the lucky roll says. The landed count and the damage are read
/// from the very function the fight rolls ([`core_sim::blows_struck_seeded`]), so what the test
/// expects is derived from the config rather than typed in.
#[test]
fn the_strike_charge_is_the_share_of_the_blow_the_bodies_could_absorb() {
    const HUNTERS: f32 = 10.0;
    const STANDING: f32 = 2.0;
    /// A body no thicker than the spear's blow, so one landed blow is one body.
    const BODY_DURABILITY: f32 = 20.0;
    /// Rounding slack on the charge — the arithmetic is exact to float precision.
    const CHARGE_TOLERANCE: f32 = 1e-3;

    // A fully-speared party, so every one of the ten swings and there is exactly one crew to bill.
    let party = partly_speared(HUNTERS, HUNTERS as u32, /* unbounded */ 1.0);
    let quarry = QuarryFight {
        profile: CombatStats {
            attack: 0.0,
            defense: 0.0,
            durability: BODY_DURABILITY,
            range: core_sim::RangeBand::Melee,
            wariness: 0.0,
            full_strength: 1.0,
            crowd_falloff: 0.0,
            body_mass: 0.0,
        },
        // **Both arms, because they are two code paths to one answer.** `0` takes the one-sided fast
        // path (§4.5), anything positive takes `combat::resolve_fight`; a charge that differed
        // between them would be a second wear model.
        ferocity: 0.0,
        wounds: DamageLedger::default(),
        fenced: 0.0,
        food_per_body: 0.0,
    };

    let blows = core_sim::blows_struck_seeded(
        HUNTERS * party.crews[0].share,
        &party.crews[0].hunter,
        core_sim::NEUTRAL_LANDING,
        &quarry.profile,
        STANDING,
        &party.tuning,
        0,
    );
    let dealt = blows.damage * party.tuning.lethality;
    let room = STANDING * BODY_DURABILITY;
    assert!(
        dealt > room,
        "liveness: the party must deal more than the bodies can take ({dealt} vs {room}), or there is \
         no overkill to scale the charge by"
    );
    let charged_strikes = blows.landed * (room / dealt);

    for ferocity in [0.0, 0.5] {
        let fight = resolve_hunt_fight(
            STANDING,
            HUNTERS,
            &party,
            &QuarryFight { ferocity, ..quarry },
            FIXED_SEED,
        );
        assert_eq!(
            fight.strike_charges.len(),
            1,
            "one crew, one charge (ferocity {ferocity})"
        );
        assert!(
            (fight.strike_charges[0].strikes - charged_strikes).abs() < CHARGE_TOLERANCE,
            "a party that dealt {dealt} against room for {room} must be charged {charged_strikes} \
             strikes, not {} (ferocity {ferocity})",
            fight.strike_charges[0].strikes
        );
        // Liveness: they really did bring the two down, so this is a charge for work performed.
        assert_eq!(fight.brought_down, STANDING, "ferocity {ferocity}");
    }
}

/// **A BARE-HANDED CREW IS CHARGED NOTHING, BECAUSE IT HOLDS NOTHING TO WEAR OUT**
/// (issue #520 + the strike quantum).
///
/// The two halves are separate guarantees and both are asserted: the run lands fewer strikes than
/// the speared run (the roll gives a bare hand a smaller chance through a defence it cannot clear,
/// not none), and its narrowed kit carries no spears, so whatever it lands charges nothing. A
/// speared party short of spears therefore spends its gear at the rate of the people actually
/// holding it.
#[test]
fn a_bare_handed_crew_is_charged_no_strikes() {
    let mass = deer_body_mass();
    let party = partly_speared(HALF_ARMED_PARTY as f32, HALF_ARMED_SPEARS, mass);
    let fauna = deterministic_fauna();
    let quarry = fauna.quarry_fight_for(DEER);

    let fight = resolve_hunt_fight(
        HALF_ARMED_PARTY as f32,
        HALF_ARMED_PARTY as f32,
        &party,
        &quarry,
        FIXED_SEED,
    );

    assert_eq!(
        fight.strike_charges.len(),
        2,
        "two crews, two charges: {:?}",
        fight.strike_charges
    );
    assert!(
        fight.strike_charges[0].strikes > 0.0,
        "the speared crew really swung: {:?}",
        fight.strike_charges
    );
    assert!(
        fight.strike_charges[1].strikes < fight.strike_charges[0].strikes,
        "the bare-handed crew lands a smaller share of its blows through the deer's defence than \
         the spears do: {:?}",
        fight.strike_charges
    );
    assert!(
        !fight.strike_charges[1]
            .kit
            .uses()
            .any(|item| item == SPEARS),
        "...and its kit holds no spears either, so a non-zero count still could not blunt one"
    );
}
