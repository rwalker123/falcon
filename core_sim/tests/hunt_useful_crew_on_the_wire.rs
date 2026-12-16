//! **THE USEFUL-CREW CAP AN ASSIGNED HUNT ROW PUBLISHES, AND THAT IT IS THE CURVE'S OWN PLATEAU.**
//!
//! A hunt take is bounded by three things: the herd's room above its escapement floor, what the crew
//! can haul, and **what the party can bring down in a fight** (`damage ÷ durability`). The third
//! needs `combat_config.hit_chance`, which never crosses the wire, so a client-side ceiling divides
//! by the *fightless* engagement reach and reads high.
//!
//! The compose sheet was fixed by publishing a per-crew curve it plateaus itself
//! (`forecast_query::answer_hunt_crew_take`). The Work board's `+` gate has no reply in hand — it
//! prices an already-worked row, and a round trip per worked row is the wrong shape for a board that
//! renders many rows a frame — so the sim answers it on the row:
//! `LaborAssignmentState::hunt_useful_workers`.
//!
//! **ONE PRODUCER, TWO TRANSPORTS.** The scalar and the curve both come out of
//! `fauna::hunt_crew_take_curve`; if they were two expressions they would drift, and drifting
//! duplicates of exactly this number are what this arc has spent its length repairing. So the
//! headline test here asks the *socket* for the curve, walks it for its plateau **the way the client
//! does** — not by calling `fauna::hunt_useful_crew`, which would prove only that a function equals
//! itself — and compares that with the number that came off the **encoded snapshot**.
//!
//! **Two quarries, in two different regimes, and the difference is asserted rather than assumed.**
//! A pair that happened to sit in the same regime would prove one thing twice: the aurochs fixture is
//! priced so the **fight** binds the take and the boar fixture so the **engagement** does, and each
//! test states its own precondition before it asserts anything.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::Entity;
use core_sim::shipped;

use core_sim::{
    build_test_app, hunt_take_workers, recapture_snapshot_in_place, scalar_from_f32, scalar_one,
    scalar_zero, BandEquipment, BandId, CombatConfigHandle, CreaturesConfigHandle, EquipmentConfig,
    FactionId, FaunaConfigHandle, GenerationId, Herd, HerdRegistry, HuntDraw, LaborAllocation,
    LaborAssignment, LaborTarget, LocalStore, MoraleCause, PartyResolution, PopulationCohort,
    ResidentBand, SizeClass, SnapshotHistory, SourcePriority, TileRegistry, NO_USEFUL_CREW,
};
use sim_runtime::commands::{HuntCrewTakeQuery, HuntCrewTakeReply, QueryPayload, QueryReply};

/// The shipped big-game quarry the **fight** binds on: `defense 6`, `durability 150` against the
/// stalking kit's `attack 20`, so one hunter's blow lands under a tenth of a body a turn while the
/// retreat leaves most of a whole animal standing.
const AUROCHS: &str = "Wild Aurochs";
/// The shipped quarry the **engagement** binds on: `engage_rate 0.33` against `defense 2`,
/// `durability 20` — a party kills what it reaches long before it runs out of damage.
const BOAR: &str = "Wild Boar";

/// The herd every fixture seeds. One herd in the registry, so nothing else can answer the query.
const HERD_ID: &str = "useful_crew_probe";
/// The fixture band's durable id — the query addresses it by this.
const BAND: u64 = 11;
const FACTION: FactionId = FactionId(0);

/// Hands already standing on the row, and hands the band has spare. **Both non-zero and unequal**:
/// the published cap's domain is their sum, so a fixture with either at zero would pass against a
/// capture that reached for the wrong one.
const CREW_ON_THE_ROW: u32 = 4;
const IDLE_HANDS: u32 = 20;
/// This source's crew pool — the domain the sim answers over, and the domain the query is asked
/// over so the two are comparable at all.
const POOL: u32 = CREW_ON_THE_ROW + IDLE_HANDS;

/// The floor every fixture works at. Held at the food peak, which is where a herd's own carrying
/// capacity leaves the most room to argue about — and, being non-zero, it is a real term in the
/// engagement clamp rather than a floor that drops out.
const FLOOR: f32 = 0.5;

/// **The standing stock, chosen so the ROOM binds the engagement inside the asked crew range.** With
/// an unbounded stock the fight arm rises linearly for ever and every curve plateaus at the pool,
/// which would make the two quarries' plateaus indistinguishable from a truncation. At `480` against
/// `FLOOR` the aurochs room is `240` biomass — two 120-kg bodies — so the reach saturates and the
/// curve genuinely stops.
const STANDING_STOCK: f32 = 480.0;

/// A herd of `species` at a **stated** stock and ceiling. Most fixtures pass
/// [`STANDING_STOCK`] for both, which sits the herd on its own carrying capacity so its regrowth
/// contributes nothing and the room is exactly the floor's share; a fixture testing the ROOM itself
/// states the two apart.
fn probe_herd_at(app: &App, species: &str, biomass: f32, capacity: f32) -> Herd {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let def = fauna
        .species_by_display(species)
        .expect("the fixture names a shipped species");
    Herd::new(
        HERD_ID.to_string(),
        species.to_string(),
        SizeClass::Big,
        vec![UVec2::new(1, 1)],
        biomass,
        capacity,
        def.fodder_per_biomass,
        def.regrowth_rate.unwrap_or(0.1),
        def.body_mass,
        shipped::root_standing(shipped::animal()),
    )
}

/// **A band hunting one herd, with a stated wear ledger.**
///
/// The ledger is handed in rather than left absent **because the two paths disagree about an absent
/// one**: the capture reads a missing [`BandEquipment`] as a *start-stocked* band, while the query's
/// `band_equipment` reads it as an *empty* one. A fixture that omitted it would be comparing a
/// speared cap against a bare-handed curve and calling the difference a defect.
fn world_hunting(species: &str, wear: BandEquipment) -> App {
    world_hunting_at(species, wear, STANDING_STOCK, STANDING_STOCK, FLOOR)
}

/// [`world_hunting`] with the herd's stock, its ceiling and the crew's floor all stated — the shape
/// a fixture needs when the ROOM is the term under test rather than the engagement or the fight.
fn world_hunting_at(
    species: &str,
    wear: BandEquipment,
    biomass: f32,
    capacity: f32,
    floor: f32,
) -> App {
    let mut app = build_test_app();
    // One `update()` runs the whole Startup worldgen chain, which seeds the `TileRegistry` the band
    // is homed on.
    app.update();
    // **The tuning this file asserts against, stated before anything reads it** — see
    // [`pin_the_fauna_dials`]. Ahead of `probe_herd_at`, which copies `body_mass` and the two
    // ecology rates off the roster onto the herd it builds.
    pin_the_fauna_dials(&mut app);
    let tile = home_tile(&app);
    let herd = probe_herd_at(&app, species, biomass, capacity);
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        registry.clear();
        registry.herds.push(herd);
    }
    app.world.spawn((
        ResidentBand,
        BandId(BAND),
        wear,
        PopulationCohort {
            home: tile,
            current_tile: tile,
            size: 60,
            children: scalar_zero(),
            // The whole pool is working age: the published cap's domain is the row's crew plus the
            // band's idle hands, and a cohort short of `POOL` would silently shrink the domain.
            working: scalar_from_f32(POOL as f32),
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
            faction: FACTION,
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
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(CREW_ON_THE_ROW),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: HERD_ID.to_string(),
                    floor,
                    move_with_herd: false,
                },
                workers: CREW_ON_THE_ROW,
                // No kit named — the row resolves to the hunt job's default, which is the kit the
                // query below is asked at.
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    ));
    recapture_snapshot_in_place(&mut app.world);
    app
}

/// A tile the world actually carries, resolved rather than named as a literal.
fn home_tile(app: &App) -> Entity {
    app.world
        .resource::<TileRegistry>()
        .index(1, 1)
        .expect("the harness map carries tile (1, 1)")
}

/// **The band's ledger, stocked for the WHOLE POOL.** `start_stocked` (no `_for`) stocks **one
/// unit** of each item, so a party of 24 fields one spear and twenty-three bare hands — every crew
/// in the curve then does the damage of a single hunter, and both quarries collapse into the same
/// fight-bound regime for the same uninteresting reason. Sizing the ledger to the pool is what makes
/// the crew axis a real axis.
fn stocked() -> BandEquipment {
    BandEquipment::start_stocked_for(&EquipmentConfig::for_a_stocked_fixture(), POOL as f32)
}

/// The hunt job's shipped default kit id — what the row's `kit: None` resolves to, and therefore
/// what the query must be asked at for the two answers to be about the same party.
fn default_hunt_kit() -> String {
    EquipmentConfig::builtin()
        .default_kit(core_sim::KitJob::Hunt)
        .id()
        .to_string()
}

/// **`hunt_useful_workers`, read back out of the ENCODED buffer** — the artifact a client parses,
/// not the state struct the capture built.
fn published_useful_workers(app: &App) -> u32 {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|assignment| assignment.kind().unwrap_or_default() == "hunt")
        .expect("the fixture band's hunt row is on the wire")
        .huntUsefulWorkers()
}

/// **The curve as it crosses the SOCKET** — one `(workers, likely)` pair per row, asked at the same
/// band, herd, kit, floor and crew pool the assigned row was priced at.
fn crew_take_curve(app: &mut App) -> Vec<(u32, f32)> {
    crew_take_reply(app, default_hunt_kit())
        .per_crew
        .iter()
        .map(|row| (row.workers, row.animals_likely))
        .collect()
}

/// **THE WHOLE REPLY, at a stated kit** — the rows *and* the two fields that say why they stop
/// rising. One query shape for both readings, so a fixture asking about the armed count cannot
/// quietly ask about a different band, herd, floor or crew pool than the curve it compares with.
fn crew_take_reply(app: &mut App, kit_id: String) -> HuntCrewTakeReply {
    let reply = core_sim::forecast_query::answer_forecast_query(
        &mut app.world,
        &QueryPayload::HuntCrewTake(HuntCrewTakeQuery {
            faction_id: FACTION.0,
            band_id: BAND,
            herd_id: HERD_ID.to_string(),
            kit_id,
            floor: FLOOR,
            max_workers: POOL,
            follow: false,
            assume_kit_held: false,
        }),
    );
    match reply {
        QueryReply::HuntCrewTake(answer) => answer,
        other => panic!("the crew-take query must answer with a curve, got {other:?}"),
    }
}

/// **How close counts as the same take** — the client's own `CREW_TAKE_REACH_TOLERANCE`, restated
/// here rather than reached for, because this walk is deliberately a *second* implementation of the
/// plateau. Two copies that agree are evidence; one copy compared with itself is not.
const REACH_TOLERANCE: f32 = 0.001;

/// **WHERE THE CURVE STOPS RISING, walked the way `SourceForecast.crew_take_plateau` walks it** —
/// the LAST rise, never the first flat. The reach is a plain `w × engage_rate` now, so it no longer
/// contributes treads of its own; the room and the fight's own float noise still can, and the last
/// rise is the reading that survives either.
///
/// A rise counts only where the hands it adds each add what `min_viable_take` asks of a hand
/// (`fauna::viable_marginal_animals`), the one viable-hand rule the sim reads.
fn plateau_of(app: &App, curve: &[(u32, f32)]) -> u32 {
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .clone();
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let tuning = app.world.resource::<CombatConfigHandle>().get().tuning();
    let floor = core_sim::viable_marginal_animals(&herd, &fauna, &tuning);
    let mut plateau = NO_USEFUL_CREW;
    let mut best = 0.0f32;
    for (workers, likely) in curve {
        if *likely > best * (1.0 + REACH_TOLERANCE) {
            let added = (*workers - plateau).max(1) as f32;
            if (*likely - best) / added >= floor {
                best = *likely;
                plateau = *workers;
            }
        }
    }
    plateau
}

/// **THE PARTY THIS BAND FIELDS AGAINST THE FIXTURE HERD** — kit coverage, wear ledger, intrinsic
/// profile and combat tuning composed exactly as `advance_labor_allocation` composes them, so a test
/// that quotes a forecast is quoting the party the turn will resolve.
fn party_of(app: &App, workers: u32, wear: &BandEquipment) -> core_sim::HuntingParty {
    let combat = app.world.resource::<CombatConfigHandle>().get();
    let intrinsic = app.world.resource::<CreaturesConfigHandle>().get().person();
    let equipment = EquipmentConfig::builtin();
    let kit = equipment.default_kit(core_sim::KitJob::Hunt);
    let body_mass = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .body_mass;
    let coverage = equipment.coverage(&kit, workers as f32, wear);
    PartyResolution {
        equipment: &equipment,
        coverage: &coverage,
        wear,
        intrinsic,
        tuning: combat.tuning(),
        hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
        drives_known: false,
    }
    .party_against(core_sim::Quarry::Mass(body_mass))
}

/// **WHICH ARM BINDS THIS CREW'S TAKE** — `(brought_down_rate, stayed)` for a crew of `workers`,
/// resolved through the sim's own three stages. The fight binds when the rate lands **below** what
/// stayed to be fought; the engagement binds when the party kills everything it kept.
///
/// **Which arm binds is a property of the CREW, not of the species**, which is why the regime
/// preconditions below scan the whole asked range rather than probing one crew. The reach and the
/// fight are both linear in the crew now, so on an unbounded herd one of them would bind
/// everywhere — what still moves the answer across the range is the **room**, which does not grow
/// with the crew at all, and a probe at one crew size would report the wrong regime about a fixture
/// that is fine.
fn take_and_reach(app: &App, workers: u32, wear: &BandEquipment) -> (f32, f32) {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .clone();
    let party = party_of(app, workers, wear);
    let engagement = core_sim::resolve_hunt_engagement(
        &herd,
        &fauna,
        &party,
        workers as f32,
        FLOOR,
        HuntDraw::Quantile {
            sigmas: core_sim::EXPECTED_STRIKES,
        },
        // **The CURVE's quantum**, because this helper exists to reason about the curve's own
        // binding term — asking the same question in bodies would describe a different reading.
        core_sim::EngagementQuantum::Rate,
    );
    (engagement.fight.expected_brought_down, engagement.stayed)
}

/// **EVERY CREW IN THE ASKED RANGE WHOSE TAKE THE FIGHT CUTS DOWN** — the crews for which the party
/// kills strictly less than it kept standing. Empty means the fight never binds anywhere in the
/// curve, which is the engagement-bound regime.
fn crews_the_fight_binds(app: &App, wear: &BandEquipment) -> Vec<u32> {
    (1..=POOL)
        .filter(|workers| {
            let (rate, stayed) = take_and_reach(app, *workers, wear);
            rate < stayed * (1.0 - REACH_TOLERANCE)
        })
        .collect()
}

// =============================================================================================
// THE HEADLINE: one producer, two transports
// =============================================================================================

/// **THE PUBLISHED CAP IS THE CURVE'S PLATEAU, ON A QUARRY THE FIGHT BINDS.**
///
/// The precondition is asserted first and is not decoration: if the aurochs fixture ever drifted
/// into the engagement-bound regime this test and its boar twin would be the same test written
/// twice, and the pair would prove nothing about the fight arm at all.
#[test]
fn the_published_cap_is_the_curves_plateau_on_a_fight_bound_quarry() {
    let mut app = world_hunting(AUROCHS, stocked());
    let bound = crews_the_fight_binds(&app, &stocked());
    assert!(
        !bound.is_empty(),
        "PRECONDITION: the aurochs fixture must have crews the FIGHT binds — none does, so this \
         fixture would say nothing about the fight arm at all"
    );

    let published = published_useful_workers(&app);
    let curve = crew_take_curve(&mut app);
    assert_eq!(
        curve.len(),
        POOL as usize,
        "the curve must cover the same crew pool the row was priced over: {curve:?}"
    );
    assert_eq!(
        published,
        plateau_of(&app, &curve),
        "the cap the snapshot published and the plateau of the curve the socket answered must be \
         ONE number — they come out of one producer: {curve:?}"
    );
}

/// **…AND ON A QUARRY THE ENGAGEMENT BINDS**, which is the other regime and a different plateau: the
/// aurochs curve stops where the fight's linear rise meets the room, the boar curve where the
/// reach's does.
#[test]
fn the_published_cap_is_the_curves_plateau_on_an_engagement_bound_quarry() {
    let mut app = world_hunting(BOAR, stocked());
    let bound = crews_the_fight_binds(&app, &stocked());
    // **At the crew the curve plateaus at, not at every crew.** The roll lets a lone hunter or a
    // pair miss, so the fight binds the smallest crews even on a boar; what makes it the
    // engagement-bound fixture is that the reach, not the fight, binds the crews that decide the
    // plateau — the largest one asked about.
    assert!(
        !bound.contains(&POOL),
        "PRECONDITION: the boar fixture must be ENGAGEMENT-bound at the largest crew it is asked \
         about — the fight cut the take at crews {bound:?}, which puts it in the aurochs' regime"
    );

    let published = published_useful_workers(&app);
    let curve = crew_take_curve(&mut app);
    assert_eq!(
        published,
        plateau_of(&app, &curve),
        "one producer, two transports — on the engagement arm as much as on the fight one: \
         {curve:?}"
    );
}

/// **THE PUBLISHED ROWS RISE WITH EVERY HUNTER, up to the crew the herd's room stops them at.**
///
/// The reach was `floor(workers × engage_rate).max(1)`, so the shipped Wild Boar's `0.33` published
/// **the same row for crews one through six** — a stepper the player could drag five positions
/// across for no take at all, matching the play report of four hunters feeding a band exactly as
/// well as one. Asserted on the rows that cross the **socket**, because those are what the compose
/// sheet draws; the flat tail above the plateau is the escapement room, which is a fact about the
/// herd rather than a rounding.
#[test]
fn the_published_curve_rises_with_every_hunter_up_to_its_plateau() {
    let mut app = world_hunting(BOAR, stocked());
    let curve = crew_take_curve(&mut app);
    let plateau = plateau_of(&app, &curve);
    assert!(
        plateau > 1,
        "PRECONDITION: the boar curve must climb past its first row ({curve:?}), or there is no \
         rise to check"
    );
    let mut previous = 0.0f32;
    for (workers, likely) in curve.iter().take_while(|(w, _)| *w <= plateau) {
        assert!(
            *likely > previous,
            "the published row for {workers} hunters must be strictly above the row below it \
             ({likely} vs {previous}) — a flat run here is the retired reach floor: {curve:?}"
        );
        previous = *likely;
    }
}

/// **THE TWO FIXTURES REALLY ARE IN DIFFERENT REGIMES**, stated as its own claim rather than left to
/// be inferred from the two preconditions above.
///
/// Without this the pair could both drift into one regime while each test went on passing, and the
/// suite would look like two independent proofs of a fight-aware cap while covering the fight arm
/// nowhere.
#[test]
fn the_two_fixtures_sit_in_different_binding_regimes() {
    let aurochs = world_hunting(AUROCHS, stocked());
    let boar = world_hunting(BOAR, stocked());
    let aurochs_bound = crews_the_fight_binds(&aurochs, &stocked());
    let boar_bound = crews_the_fight_binds(&boar, &stocked());
    assert!(
        aurochs_bound.contains(&POOL) && !boar_bound.contains(&POOL),
        "the fight must cut the aurochs take at the largest crew asked (it cuts at \
         {aurochs_bound:?}) and not the boar's (it cuts at {boar_bound:?}) — one regime each, or \
         the pair tests one thing twice"
    );
}

// =============================================================================================
// THAT IT IS FIGHT-AWARE AT ALL
// =============================================================================================

/// **THE CAP IS NOT THE FIGHTLESS QUOTIENT** — the number the Work board used to divide its way to.
///
/// `hunt_take_workers` is `max(haul, engage)`: the crew that reaches the peak animal drop and
/// carries it home. It never asks whether that crew can *kill* what it reaches — no attack, no
/// defense, no durability — which is exactly why it could not be the answer on a quarry the fight
/// binds. Both figures are stated in the failure message so the test shows the size of the error it
/// guards.
#[test]
fn the_cap_differs_from_the_fightless_quotient_on_a_fight_bound_quarry() {
    let app = world_hunting(AUROCHS, stocked());
    let bound = crews_the_fight_binds(&app, &stocked());
    assert!(
        !bound.is_empty(),
        "PRECONDITION: the fight must bind somewhere in the asked range, or the closed form below \
         has nothing to be wrong about"
    );
    let published = published_useful_workers(&app);

    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .clone();
    let room = core_sim::herd_take_room(&herd, FLOOR, &fauna);
    // The party's own retreat term and haul tier, so the fightless figure is the *best* version of
    // the closed form rather than a strawman — it differs from the cap because it has no fight in
    // it, not because it was fed worse inputs.
    let (_, stayed_by_one) = take_and_reach(&app, 1, &stocked());
    let stay = stayed_by_one / core_sim::animals_engaged(1.0, fauna.engage_rate_for(&herd.species));
    let per_worker = EquipmentConfig::builtin().equipped_reference(
        core_sim::EquipmentStat::HuntCarry,
        core_sim::LaborConfig::builtin()
            .hunt
            .per_worker_biomass_capacity,
    );
    let fightless = hunt_take_workers(
        room,
        herd.body_mass,
        per_worker,
        fauna.engage_rate_for(&herd.species),
        stay,
        core_sim::FightRate::NoFight,
    );
    assert_ne!(
        published, fightless,
        "the published cap ({published}) must not be the fightless `max(haul, engage)` quotient \
         ({fightless}) — the whole point of answering it in the sim is that the client's division \
         has no attack, no defense and no durability in it"
    );
}

/// **A CREW NOT WORTH PLANNING AROUND ARMS NOBODY.**
///
/// Bare hands are `attack 1` against the aurochs' `defense 6`: the roll lets them land a sliver (so
/// the take is small but not zero), and that sliver is under `min_viable_take` per hunter, so the
/// crew the sheet would name is *no hands are useful here* rather than the dozens a fightless
/// quotient would call for.
#[test]
fn a_crew_that_cannot_hurt_the_quarry_is_capped_at_nothing() {
    // **The EMPTY ledger, which is what owning nothing looks like** — not `start_stocked`, which is
    // a band with its kit still in hand.
    let app = world_hunting(AUROCHS, BandEquipment::default());
    let (rate, stayed) = take_and_reach(&app, POOL, &BandEquipment::default());
    assert!(
        stayed > 0.0,
        "PRECONDITION: the party must still REACH animals ({stayed} stayed to be fought) — a cap of \
         zero has to come from the fight, not from an engagement that never happened"
    );
    let (armed_rate, _) = take_and_reach(&app, POOL, &stocked());
    assert!(
        rate < armed_rate * NEGLIGIBLE_NEXT_TO_SPEARS,
        "PRECONDITION: bare hands against `defense 6` land a sliver of what spears do at the same \
         headcount ({rate} against {armed_rate}) - the roll gives them a chance, not a licence"
    );
    let mut app = app;
    let reply = crew_take_reply(&mut app, default_hunt_kit());
    assert_eq!(
        reply.armed_crew, NO_USEFUL_CREW,
        "a party whose expected take per hunter is under the viability floor has no crew worth \
         planning, whatever sliver the roll lets it land"
    );
}

/// A bare party's take, as a share of an armed party's at the same headcount, under which it is a
/// sliver rather than a take (the roll lets bare hands land a little; it does not make them hunters).
const NEGLIGIBLE_NEXT_TO_SPEARS: f32 = 0.05;

/// The most the first unarmed hand may add, as a share of the last armed hand's gain, for the curve
/// to read as stopped by the gear (measured about a fifth).
const BARE_HAND_MARGINAL_SHARE: f32 = 0.25;

// =============================================================================================
// A PEN IS COLLECTED, NOT STALKED — and the row says so from the sim side
// =============================================================================================
//
// `huntUsefulWorkers` is published for **every** `Hunt` target, a corralled herd included, and it
// used to be resolved from a *stalking* curve for all of them. A pen has no engagement stage at all:
// `advance_labor_allocation`'s Hunt arm resolves a corralled herd in its own tend branch, which
// `continue`s before `hunt_take`. So the number described a hunt the sim never runs — and on a
// quarry whose `defense` bare hands cannot clear it came out `0`, which the Work board reads as
// *no crew is useful here* and which shut the `+` gate on a pen whose keepers were collecting fine.
//
// The client guarded it by gating the injection on its own engagement-stage test. **That is the
// wrong side of the wire**: the sim was publishing a number that did not apply and the client was
// deciding when to disbelieve it. `fauna::hunt_crew_take_curve` branches on `is_corralled()` now and
// answers the pen's own bounds, so the field means one thing on every hunt row.

/// The pen the corralled fixture stands on — the tile the band is homed on, so nothing about
/// distance changes between the roaming fixture and this one.
const PEN_TILE: UVec2 = UVec2::new(1, 1);

/// **A BAND CARRYING NOTHING.** The stalking reading this test's precondition rests on is *bare
/// hands against a `defense` they cannot clear*, so the ledger has to be genuinely empty — and it
/// has to be **stated**, because an absent one reads as start-stocked at the capture and as empty at
/// the query (see [`world_hunting`]).
fn bare() -> BandEquipment {
    BandEquipment::default()
}

/// # ⛔ THE PEN DIALS THIS SECTION TURNS ON, PINNED RATHER THAN INHERITED
///
/// Every claim below is about *what kind of thing a pen is*, and none of them is about the numbers a
/// balance pass happens to be holding. A fixture that reads its tuning out of shipped config is one
/// retune away from failing for a reason that has nothing to do with it — which is exactly how a
/// `start_stock_fraction` change broke 113 tests at once (`equipment.md` → "A FIXTURE DECLARES THE
/// GEAR IT NEEDS"). So this section states its dials, the same way it already states the herd's
/// stock, its ceiling and the band's wear ledger.
///
/// **Only the dials that reach a pen's take are pinned**, and the ones that do not are named here so
/// the omission is a decision rather than an oversight: `pen_density`, `hex_space_budget` and
/// `pen_gain` set a herd's `K` and its `r`, and this fixture states `carrying_capacity` outright and
/// seats the herd **on** it, so growth is zero and none of the three is a term in anything below.
const PINNED_PEN_IS_A_LARDER: bool = true;
/// The keepers' reach multiplier, applied to the species' own `engage_rate`. Global **and** the
/// per-species override cleared for the fixture species, because `pen_engage_gain_for` prefers the
/// row and a species that grew one would silently leave this pin unread.
const PINNED_PEN_ENGAGE_GAIN: f32 = 20.0;
/// The retreat a fence calms the herd to. Non-zero, because a pen's retreat is a real stage
/// (§4.10 ②) and a fixture that zeroed it everywhere could not tell a calmed herd from an absent one.
const PINNED_PEN_WARINESS: f32 = 0.15;

/// **The aurochs as this file's header describes it** — `defense 6`, `durability 150`, `attack 4`,
/// `body_mass 120`, `engage_rate 0.17`. The doc constants at the top of this file are prose until
/// something makes them true; this is what makes them true.
const AUROCHS_STATS: PinnedQuarry = PinnedQuarry {
    attack: 4.0,
    defense: 6.0,
    durability: 150.0,
    wariness: 0.2,
    body_mass: 120.0,
    engage_rate: 0.17,
};
/// **The boar**, likewise — `defense 2`, `durability 20`, `engage_rate 0.33`, the engagement-bound
/// twin the regime assertions compare against.
const BOAR_STATS: PinnedQuarry = PinnedQuarry {
    attack: 1.5,
    defense: 2.0,
    durability: 20.0,
    wariness: 0.25,
    body_mass: 12.0,
    engage_rate: 0.33,
};

/// A quarry's stats, stated by a fixture instead of read off the shipped roster.
struct PinnedQuarry {
    attack: f32,
    defense: f32,
    durability: f32,
    wariness: f32,
    body_mass: f32,
    engage_rate: f32,
}

/// **Write this file's stated tuning over the world's `FaunaConfig`.** Called by every world builder
/// here, wild and penned alike, so a wild-vs-pen comparison is two readings of one pinned roster.
fn pin_the_fauna_dials(app: &mut App) {
    let mut config = (*app.world.resource::<FaunaConfigHandle>().get()).clone();
    config.husbandry.pen_is_a_larder = PINNED_PEN_IS_A_LARDER;
    config.husbandry.pen_engage_gain = PINNED_PEN_ENGAGE_GAIN;
    config.husbandry.pen_wariness = PINNED_PEN_WARINESS;
    for (display, stats) in [(AUROCHS, &AUROCHS_STATS), (BOAR, &BOAR_STATS)] {
        let key = config
            .species
            .iter()
            .find(|(_, def)| def.display_name == display)
            .map(|(key, _)| key.clone())
            .expect("the fixture names a shipped species");
        let def = config.species.get_mut(&key).expect("just resolved");
        def.combat.attack = stats.attack;
        def.combat.defense = stats.defense;
        def.combat.durability = stats.durability;
        def.combat.wariness = stats.wariness;
        def.body_mass = stats.body_mass;
        def.engage_rate = stats.engage_rate;
        // **The per-species arm cleared, so the global above is the one that is read.**
        def.pen_engage_gain = None;
    }
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .replace(std::sync::Arc::new(config));
}

/// [`world_hunting`], with the herd **corralled** before the snapshot is taken.
fn world_keeping_a_pen(species: &str, wear: BandEquipment) -> App {
    world_keeping_a_pen_at(species, wear, STANDING_STOCK, STANDING_STOCK, FLOOR)
}

/// [`world_keeping_a_pen`] with the herd's stock, its ceiling and the keepers' floor all stated —
/// the shape a fixture needs when the pen's own ROOM is the term under test.
fn world_keeping_a_pen_at(
    species: &str,
    wear: BandEquipment,
    biomass: f32,
    capacity: f32,
    floor: f32,
) -> App {
    let mut app = world_hunting_at(species, wear, biomass, capacity, floor);
    {
        let ladder = core_sim::LadderConfig::builtin();
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == HERD_ID)
            .expect("the fixture herd is in the registry");
        assert!(
            herd.corral_at(PEN_TILE, &ladder),
            "fixture: {species} must be pennable, or there is no pen to publish a ceiling for"
        );
    }
    recapture_snapshot_in_place(&mut app.world);
    app
}

/// **THE PEN'S OWN CEILING, walked from the curve's ONE term** — a second implementation, held to
/// the same standard as [`plateau_of`]: two copies that agree are evidence, one copy compared with
/// itself is not.
///
/// ```text
/// row = resolve_hunt_engagement(..).fight.expected_brought_down   // room, reach, retreat, SLAUGHTER
/// ```
///
/// ⛔ **BOTH OF THE TERMS THIS HELPER USED TO COMPOSE ITSELF ARE GONE, and each for its own decision.**
///
/// It began as three hand-rolled terms — room, handling, carry — with no retreat and no fight,
/// because a pen ran neither. §4.9 item 12b folded the first three into
/// `fauna::resolve_hunt_engagement`, leaving the carry. Then **`husbandry.pen_is_a_larder`
/// ([`PINNED_PEN_IS_A_LARDER`]) retired the carry too**: what a keeper does not butcher this turn is
/// not wasted meat, it is next turn's stock, still breeding — so a pen has no haul ceiling at all and
/// a `min` against one would be this helper asserting a bound the sim does not apply.
///
/// What is left is the sim's own seam, which at a pen resolves a **slaughter** rather than a fight
/// ([`crate`] header, and `fauna::herd_fight_stage`). That is why every reading below is the same at
/// bare hands and at spears: **no term of a pen's take reads a kit.**
fn pen_plateau(app: &App, wear: &BandEquipment) -> u32 {
    let curve: Vec<(u32, f32)> = (1..=POOL)
        .map(|workers| (workers, take_and_reach(app, workers, wear).0))
        .collect();
    plateau_of(app, &curve)
}

/// **A PENNED ROW PUBLISHES THE PEN'S OWN CURVE — AND NO FIGHT GATES IT, WHICH IS EXACTLY HOW IT
/// DIFFERS FROM THE RANGE** (`docs/plan_standing_upkeep.md` §4.9 item 12b, as revised).
///
/// # ⛔ THIS TEST HAS INVERTED TWICE, AND THE SECOND INVERSION IS THE RULE IT NOW HOLDS
///
/// It began asserting that a corralled row must *not* publish the stalking curve's answer: a
/// bare-handed band with a penned aurochs was quoted `NO_USEFUL_CREW` by a stalking reading while its
/// keepers collected perfectly well, so the producer forked into a fightless curve of its own.
/// §4.9 item 12b then gave the pen the ordinary fight, and this test flipped to *"the fight gates a
/// pen too"* — bare hands publish nothing.
///
/// **That is the reading Ray reversed: there is no fight in a pen, you slaughter it.** An animal
/// behind a fence you built, that you have fed and handled, does not have to be beaten in combat to
/// be eaten. `fauna::herd_fight_stage` answers `None` at a pen and `resolve_hunt_kill` dispatches to
/// the slaughter, so **nothing in a pen's take reads a kit** — not the reach, not the retreat, not
/// the kill, and (under [`PINNED_PEN_IS_A_LARDER`]) not the carry either.
///
/// Three claims, and each catches a different broken sim:
///
/// 1. **the fight gates NO crew in the pen's range** — [`crews_the_fight_binds`] is empty, and the
///    same probe on the same species out on the range is *not*, so the emptiness is the fence rather
///    than a dead helper;
/// 2. **the published cap is the plateau of the curve the second implementation walks** — the
///    one-producer invariant this file exists for, unchanged by any of the above and asserted at
///    **both** kits;
/// 3. **the bare cap and the kitted cap are the same number** — the sharpest form of "no fight",
///    because a gate that had survived anywhere in the chain would separate them.
#[test]
fn a_penned_rows_cap_is_its_own_curve_and_no_fight_gates_it() {
    let bare_pen = world_keeping_a_pen(AUROCHS, bare());
    assert!(
        bare_pen
            .world
            .resource::<HerdRegistry>()
            .find(HERD_ID)
            .expect("the fixture herd is in the registry")
            .is_corralled(),
        "PRECONDITION: the fixture herd must be CORRALLED, or this is the roaming test again"
    );

    // 1. No crew's take is cut down by a fight behind the fence…
    let gated_in_the_pen = crews_the_fight_binds(&bare_pen, &bare());
    assert!(
        gated_in_the_pen.is_empty(),
        "a pen SLAUGHTERS: no crew's take may be cut down by a fight behind the fence, and these \
         were: {gated_in_the_pen:?}"
    );
    // …and the same probe on the range says the helper is alive and the species is a real fight.
    let on_the_range = world_hunting(AUROCHS, bare());
    let gated_on_the_range = crews_the_fight_binds(&on_the_range, &bare());
    assert!(
        !gated_on_the_range.is_empty(),
        "LIVENESS: the same bare hands against the same aurochs OUT ON THE RANGE must be gated by \
         the fight, or the emptiness above is a dead probe rather than the fence"
    );

    // 2 + 3. The cap is the curve's own plateau, at both kits — and it is the same number.
    let bare_expected = pen_plateau(&bare_pen, &bare());
    assert!(
        bare_expected > NO_USEFUL_CREW,
        "LIVENESS: a bare-handed pen must have a real ceiling for the row to be right about — the \
         second implementation says {bare_expected}"
    );
    assert_eq!(
        published_useful_workers(&bare_pen),
        bare_expected,
        "a corralled row publishes the crew at which the PEN's own curve stops rising — the room \
         above the floor, the keepers' reach and their calmed retreat"
    );

    let kitted = world_keeping_a_pen(AUROCHS, stocked());
    let kitted_expected = pen_plateau(&kitted, &stocked());
    assert_eq!(
        published_useful_workers(&kitted),
        kitted_expected,
        "…and the same is true of the identical fixture carrying spears"
    );
    assert_eq!(
        published_useful_workers(&bare_pen),
        published_useful_workers(&kitted),
        "…and the two are ONE number, because no term of a pen's take reads a kit"
    );
}

/// **…AND THE SAME NUMBER CROSSES THE SOCKET** — one producer, two transports, on a penned quarry as
/// much as on a stalked one.
///
/// The compose sheet asks `fauna::hunt_crew_take_curve` for rows and plateaus them itself, so a pen
/// reading that reached only the capture would put the sheet and the worked row back into
/// disagreement — which is the exact failure the one-producer rule exists to prevent. Since §4.9
/// item 12b there is no pen *branch* left to disagree: the two rungs are one function and the pen is
/// a carry `.min()`.
#[test]
fn the_pens_published_cap_is_the_plateau_of_the_curve_the_socket_answers() {
    // **Kitted**, because a pen is gated by the fight now: a bare-handed curve over this quarry is
    // zero at every crew and "one number equals one number" would be two zeroes agreeing.
    let mut app = world_keeping_a_pen(AUROCHS, stocked());
    let published = published_useful_workers(&app);
    let curve = crew_take_curve(&mut app);
    assert_eq!(
        curve.len(),
        POOL as usize,
        "the curve must cover the same crew pool the row was priced over: {curve:?}"
    );
    assert!(
        published > NO_USEFUL_CREW,
        "LIVENESS: the kitted pen must publish a real cap, or the equality below is two zeroes:          {curve:?}"
    );
    assert_eq!(
        published,
        plateau_of(&app, &curve),
        "the cap the snapshot published and the plateau of the curve the socket answered must be          ONE number on a penned quarry too: {curve:?}"
    );
    let rising = curve.iter().filter(|(_, likely)| *likely > 0.0).count();
    assert!(
        rising > 0,
        "fixture: the pen curve must pay something somewhere: {curve:?}"
    );
}

/// **A PEN'S THREE READINGS AGREE, AND THEY AGREE IN BOTH DIRECTIONS** — the quote, the payout and
/// the useful-crew cap, all off the **exported** artifact, on one fixture read twice.
///
/// This is the assertion that pins §4.9 item 12b's own failure mode shut. The slice made the pen's
/// *take* resolve a fight; `fauna::pen_crew_take_curve` was the one reading left that did not, so
/// for a moment a bare-handed band with a penned aurochs was **quoted nothing, paid nothing, and
/// told another pair of hands would buy it more**. A forecast and a readout disagreeing about one
/// row is the whole defect class this slice deletes — it must not survive one level down.
///
/// **Both halves are here on purpose.** A containment claim (*"all three say nothing"*) passes
/// perfectly on a pen that is simply broken, so the same fixture `stocked()` has to make all three
/// speak.
#[test]
fn a_pens_quote_its_payout_and_its_useful_crew_all_agree_at_both_kits() {
    // **The RETREAT held at its identity, on both arms.** A quote reads the retreat's *expectation*
    // over a seed it cannot draw (`docs/plan_hunt_through_combat.md` §6.4), so at a live
    // `pen_wariness` a keeper who keeps `1.4` animals in expectation and `2` in the draw is a whole
    // aurochs apart and `quote == paid` is the wrong invariant to assert. Held to zero the
    // distribution is degenerate and the equality is exact — the same neutralisation
    // [`a_pens_quote_is_its_payout_at_every_keeper_count`] and the wild sweep beside it both make.
    let mut readings = Vec::new();
    for (label, wear) in [("bare", bare()), ("kitted", stocked())] {
        let mut app = world_keeping_a_pen(AUROCHS, wear.clone());
        app.world
            .resource_mut::<FaunaConfigHandle>()
            .hold_wariness_at_zero();
        let band = the_band(&mut app);
        staff_the_row(&mut app, band, CREW_ON_THE_ROW);
        seed_the_row(&mut app, band, CREW_ON_THE_ROW, &wear, FLOOR);
        let quote = published_actual_yield(&app);
        let cap = published_useful_workers(&app);
        let curve = crew_take_curve(&mut app);
        let paid = resolve_and_republish(&mut app);

        // **THE INVARIANT THIS TEST IS FOR, and it is untouched by the slaughter**: the row the
        // client is shown before committing is the row the turn pays. It used to be satisfied here
        // by two zeroes agreeing, which is why it has to be asserted against a LIVE take now.
        assert!(
            paid > NOTHING,
            "LIVENESS ({label}): a pen must pay, or `quote == paid` below is two zeroes agreeing"
        );
        assert!(
            (quote - paid).abs() <= YIELD_EPSILON,
            "{label}: a pen's quote is its payout — quoted {quote}, paid {paid}"
        );
        assert!(
            cap > NO_USEFUL_CREW,
            "{label}: …and a row that pays must offer a crew to work it: {curve:?}"
        );
        assert!(
            curve.iter().any(|(_, likely)| *likely > NOTHING),
            "{label}: …and the socket's own rows must pay too: {curve:?}"
        );
        readings.push((quote, paid, cap));
    }

    // **AND ALL THREE ARE THE SAME AT BOTH KITS** — the whole of *"a pen slaughters"*. Bare hands
    // are `attack 1` against the aurochs' `defense 6` and could not scratch it on the range; behind
    // the fence there is no fight to lose, no reach a spear extends and (under
    // [`PINNED_PEN_IS_A_LARDER`]) no haul to run out of, so **nothing a pen publishes reads a kit**.
    assert_eq!(
        readings[0], readings[1],
        "a pen slaughters: its quote, its payout and its useful crew must be identical bare-handed \
         and kitted — bare {:?} against kitted {:?}",
        readings[0], readings[1]
    );
}

/// **Author `species`' `combat.durability`** — the one lever that moves a party's kill *rate* without
/// touching what it can carry, so the carry arm below becomes the binding one. Mirrors
/// `fauna_husbandry::author_pen_handling_rate`, which authors a rate for the same reason: an arm the
/// shipped roster cannot reach still has to be reachable.
fn author_quarry_durability(app: &mut App, species: &str, durability: f32) {
    let mut config = (*app.world.resource::<FaunaConfigHandle>().get()).clone();
    let key = config
        .species
        .iter()
        .find(|(_, def)| def.display_name == species)
        .map(|(key, _)| key.clone())
        .expect("the fixture names a shipped species");
    config
        .species
        .get_mut(&key)
        .expect("just resolved")
        .combat
        .durability = durability;
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .replace(std::sync::Arc::new(config));
}

/// **A durability the shipped roster does not carry, chosen so the KEEPERS' HAUL binds.**
///
/// A curve row is `min(kill rate, carry)`, and on the **shipped** roster the carry arm is
/// unreachable at every pennable species and both kit tiers: the largest per-worker kill is the
/// aurochs' `120 × (20 − 6) ÷ 150 = 11.2` biomass a turn, against a bare-tier pen carry of `12` and
/// an equipped one of `40`. Measured across all seven `husbandry_ceiling: "pen"` rows — nothing
/// comes within a tenth of it.
///
/// At `10` the same aurochs kills `120 × 14 ÷ 10 = 168` biomass a worker-turn, so a lone keeper's
/// `40` is what stops it. **`10` is not a balance opinion** — it is the smallest round value that
/// clears the `< 42` the inequality asks for.
const CARRY_BOUND_DURABILITY: f32 = 10.0;

/// **THE KEEPERS' HAUL IS NOT A BOUND ON THE PEN'S CURVE — A PEN IS A LARDER ON THE HOOF.**
///
/// # ⛔ THIS SUPERSEDES THE INVARIANT IT USED TO ASSERT, AND THE SUPERSESSION IS A DECISION
///
/// It read *"the keepers' haul is a real bound on the pen's curve — the one term that survived
/// §4.9 item 12b as the pen's own"*, and it was true: a penned row's kill rate was `min(kill, carry)`
/// where a wild party's carry is applied downstream through the waste path instead.
/// **`husbandry.pen_is_a_larder` ([`PINNED_PEN_IS_A_LARDER`]) retired it.** A carry bound says *you
/// had to take it all at once and haul it home*, and at a pen you never do: the animals stand behind
/// a fence, so what is not butchered this turn is not wasted meat — it is next turn's stock, still
/// breeding.
///
/// So the fixture is kept and the claim is inverted. [`CARRY_BOUND_DURABILITY`] still authors a
/// quarry whose kill rate would run clean past what a keeper can carry, because a bound that is
/// merely **unreachable** on the shipped roster is not the same statement as one that is **gone** —
/// and only an authored quarry can tell the two apart.
///
/// Three claims:
///
/// 1. the published cap is still the plateau of the curve the socket answers (**one producer, two
///    transports** — the invariant this file exists for, and it survives the supersession);
/// 2. the cap is **exactly** the crew the kill rate alone plateaus at, where it used to be strictly
///    greater — the haul is not in the expression at all;
/// 3. the same authored quarry **out on the range** still wastes what its party cannot carry
///    (`equipment_toe::a_pen_is_not_carry_bound_while_a_posted_hunt_still_is` owns that reading), so
///    the carry model is alive and the *fence* is what removes it.
#[test]
fn a_pens_curve_is_not_bounded_by_what_its_keepers_can_carry_home() {
    let mut app = world_keeping_a_pen(AUROCHS, stocked());
    author_quarry_durability(&mut app, AUROCHS, CARRY_BOUND_DURABILITY);
    recapture_snapshot_in_place(&mut app.world);

    // **The kill rate alone**, off `resolve_hunt_engagement` — the curve with any haul taken out.
    let kill_only: Vec<(u32, f32)> = (1..=POOL)
        .map(|workers| (workers, take_and_reach(&app, workers, &stocked()).0))
        .collect();
    let kill_plateau = plateau_of(&app, &kill_only);

    let curve = crew_take_curve(&mut app);
    let published = published_useful_workers(&app);
    assert_eq!(
        published,
        plateau_of(&app, &curve),
        "one producer, two transports: {curve:?}"
    );
    // **LIVENESS FIRST** — the rows really pay, so the equality below is about a take and not a
    // curve of zeroes that trivially plateaus at one.
    assert!(
        curve.iter().any(|(_, likely)| *likely > NOTHING),
        "the authored pen must still collect: {curve:?}"
    );
    assert_eq!(
        published, kill_plateau,
        "a pen is a LARDER: its curve is the kill rate and nothing else, so the cap must be exactly \
         the crew that rate plateaus at — published {published}, kill-only {kill_plateau}, curve \
         {curve:?}"
    );
    // **LIVENESS ON THE OTHER SIDE** — the same authored quarry on the range is still carry-limited,
    // so the equality above is the fence rather than a carry model that has stopped working.
    let mut range = world_hunting(AUROCHS, bare());
    author_quarry_durability(&mut range, AUROCHS, CARRY_BOUND_DURABILITY);
    recapture_snapshot_in_place(&mut range.world);
    let range_curve = crew_take_curve(&mut range);
    let range_kill_only: Vec<(u32, f32)> = (1..=POOL)
        .map(|workers| (workers, take_and_reach(&range, workers, &bare()).0))
        .collect();
    assert!(
        plateau_of(&app, &range_curve) >= plateau_of(&app, &range_kill_only),
        "LIVENESS: the same authored quarry OUT ON THE RANGE keeps its haul limit — its curve may \
         not plateau before the kill rate does: {range_curve:?}"
    );
}

/// **BIG GAME HELD AT ITS FLOOR STILL OFFERS A HUNT, AND THE SHEET STILL HAS A CREW TO OFFER.**
///
/// The shipped Wild Aurochs is the roster's clearest case of a body heavier than a turn's growth:
/// `body_mass 120` against a wild `r` of `0.09`. A herd standing exactly on a 50% floor at 1200 of
/// 2400 biomass has **no** escapement room, and one turn's growth is `0.09 × 1200 × 0.5` =
/// **54 biomass — 0.45 of one body**.
///
/// Rounded to whole animals that room is **zero**, and everything downstream of it is zero with it:
/// the engagement, the retreat, the fight, every row of the curve, and therefore
/// [`core_sim::hunt_useful_crew`]. Reported from play as *"these hunters bring down ≈0 Wild
/// Aurochs/turn"* over a stepper pinned at `0` with a dead `+` and `max 0 workers useful here`
/// beneath it — on a herd that pays one aurochs about every two and a half turns.
///
/// The room a **rate** is clamped by is not rounded ([`core_sim::animals_sparable`]), because the
/// whole-animal quantum is a timing effect the herd's own biomass integrates. This asserts the two
/// consequences a player sees: a positive per-turn rate, and a crew the sheet can offer.
///
/// **The precondition is the falsification**, and it is derived here rather than read off the seam
/// under test: one turn's growth is positive and lighter than one body, and rounding it to whole
/// animals gives exactly zero. A fixture merely standing clear of its floor passes on the rounded
/// form too and would prove nothing.
#[test]
fn big_game_held_at_its_floor_publishes_a_rate_and_a_crew() {
    /// A ceiling that makes one body a meaningful fraction of a turn's growth — the regime every
    /// heavy-bodied quarry sits in, and one [`STANDING_STOCK`] is far too fat to reach.
    const AUROCHS_CEILING: f32 = 2_400.0;
    /// Exactly [`HELD_AT_THE_FLOOR`] of it — a herd a crew has drawn back to its floor and holds.
    const ON_THE_FLOOR: f32 = 1_200.0;
    /// The floor it is held on.
    const HELD_AT_THE_FLOOR: f32 = 0.5;

    let mut app = world_hunting_at(
        AUROCHS,
        stocked(),
        ON_THE_FLOOR,
        AUROCHS_CEILING,
        HELD_AT_THE_FLOOR,
    );

    {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let herd = app
            .world
            .resource::<HerdRegistry>()
            .find(HERD_ID)
            .expect("the fixture herd is in the registry")
            .clone();
        assert_eq!(
            core_sim::hunt_escapement_ceiling(HELD_AT_THE_FLOOR, herd.biomass, AUROCHS_CEILING),
            0.0,
            "the fixture must stand exactly ON its floor, or the room is not the term under test"
        );
        let growth = core_sim::regrowth_delta_at(
            &herd,
            herd.biomass,
            core_sim::herd_capacity(&herd, &fauna),
            &core_sim::herd_ecology(&herd, &fauna),
        );
        assert!(
            growth > 0.0 && growth < herd.body_mass,
            "one turn's growth ({growth}) must be POSITIVE and lighter than one body ({}), which \
             is the whole regime this fixture exists in",
            herd.body_mass
        );
        assert_eq!(
            core_sim::animals_affordable(growth, herd.body_mass),
            0.0,
            "…and rounded to whole animals it must be exactly zero — the reading that left the \
             sheet with no crew to offer"
        );
    }

    // **THE CURVE PAYS A REAL RATE**, which is the sentence the sheet prints.
    let curve = crew_take_curve(&mut app);
    let lead = curve
        .first()
        .expect("the curve covers the asked crew pool")
        .1;
    assert!(
        lead > 0.0,
        "one hunter on a herd sparing under a body a turn must still bring down a positive RATE, \
         not nothing: {curve:?}"
    );

    // **AND THE PUBLISHED CAP OFFERS A CREW**, which is what the Work board's `+` reads and what the
    // compose sheet's stepper is capped by.
    assert!(
        published_useful_workers(&app) > NO_USEFUL_CREW,
        "a herd paying a real rate must publish a useful-crew cap: {curve:?}"
    );
}

/// **THE SMALLEST TAKE A CREW THAT TAKES ANYTHING PUTS ON THE GROUND** — one animal. The sim's own
/// `ONE_WHOLE_ANIMAL`, restated here because [`pen_plateau`] is a second implementation and a second
/// implementation that imported the first's constants would be the first.
const ONE_WHOLE_ANIMAL: f32 = 1.0;

/// **A PEN SPARING LESS THAN A BODY A TURN STILL OFFERS A CREW.**
///
/// The stalking rows were un-floored when a Wild Aurochs held at its floor published a curve of
/// zeroes (`big_game_held_at_its_floor_publishes_a_rate_and_a_crew`); **the pen path was missed**,
/// and it is the same quantum, the same species and the same sentence — `quantise_animal_take`
/// returns `killed = 0` for any room under one body, so every crew read `0`,
/// [`core_sim::hunt_useful_crew`] answered [`NO_USEFUL_CREW`], and the Work board's `+` shut on a pen
/// whose keepers collect one beast about every two and a half turns.
///
/// **The shipped pen fixture cannot see this**: it stands a herd on `STANDING_STOCK` at its own
/// ceiling, where the room is hundreds of biomass and the floor never bites. So this one is
/// deliberately **thin** — a stock at its floor, whose one turn of penned regrowth is lighter than
/// one aurochs — and the precondition below derives that from the herd rather than asserting it of
/// the seam under test.
#[test]
fn a_thin_pen_publishes_a_rate_and_a_crew() {
    /// The pen's ceiling, and the stock held exactly on the floor below it — sized so one turn of
    /// the **penned** regrowth is a fraction of a 120-kg body.
    const PEN_CEILING: f32 = 1_000.0;
    const ON_THE_FLOOR: f32 = PEN_CEILING * HELD_AT_THE_FLOOR;
    /// The floor the keepers hold it at.
    const HELD_AT_THE_FLOOR: f32 = 0.5;

    let mut app = world_keeping_a_pen_at(
        AUROCHS,
        stocked(),
        ON_THE_FLOOR,
        PEN_CEILING,
        HELD_AT_THE_FLOOR,
    );

    {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let herd = app
            .world
            .resource::<HerdRegistry>()
            .find(HERD_ID)
            .expect("the fixture herd is in the registry")
            .clone();
        assert!(
            herd.is_corralled(),
            "PRECONDITION: the fixture herd must be CORRALLED, or this is the stalking test"
        );
        // **The room the take will find** — one Logistics regrowth on, which is the turn a curve is
        // about — and it must be positive and lighter than one body, or the flooring this test
        // exists for could not have shown.
        let room = core_sim::herd_take_room(
            &core_sim::next_turns_quarry(&herd, &fauna),
            HELD_AT_THE_FLOOR,
            &fauna,
        );
        assert!(
            room > 0.0 && room < herd.body_mass,
            "PRECONDITION: the pen's room ({room}) must be POSITIVE and lighter than one body ({}) \
             — that is the whole regime this fixture exists in",
            herd.body_mass
        );
        assert_eq!(
            core_sim::animals_affordable(room, herd.body_mass),
            0.0,
            "…and rounded to whole animals it must be exactly zero — the reading that shut the + \
             gate on a working pen"
        );
    }

    // **THE CURVE PAYS A REAL RATE**, which is the sentence the sheet prints.
    let curve = crew_take_curve(&mut app);
    let lead = curve
        .first()
        .expect("the curve covers the asked crew pool")
        .1;
    assert!(
        lead > 0.0,
        "one keeper on a pen sparing under a body a turn must still collect a positive RATE, not \
         nothing: {curve:?}"
    );

    // **AND THE PUBLISHED CAP OFFERS A CREW**, which is what the Work board's `+` reads.
    assert!(
        published_useful_workers(&app) > NO_USEFUL_CREW,
        "a pen paying a real rate must publish a useful-crew cap: {curve:?}"
    );
}

// =============================================================================================
// ...AND A PENNED ROW IS QUOTED WHAT IT COLLECTS
// =============================================================================================
//
// The crew cap above is one of two numbers a hunt row publishes about a pen; the other is the
// **yield** — `actualYield`, the assign-time seed the compose sheet prints as *"Expected yield"*.
//
// The quote and the payout disagreed on a pen, and `docs/plan_standing_upkeep.md` §4.9 item 12b
// closed the gap **from the take's side**. The quote had always run three stages; it was the *tend
// branch* that ran none of them — it `continue`d before `systems::hunt_take` and collected with a
// formula of its own — so a bare-handed band with a penned **Wild Aurochs** (`defense 6`) was quoted
// `0` and then butchered it anyway. Exempting the quote to match would have made the ladder a mode
// switch: taming and penning would buy nothing at the kill, and containment would substitute for
// weapons.
//
// **So the pen takes through `hunt_take` like every other rung**, and what penning buys is the first
// two stages only — the reach (`husbandry.pen_engage_gain`) and the retreat
// (`husbandry.pen_wariness`). The fight is the species' own `defense` against the party's `attack`
// at every rung: **no weapons, no beef**, and a pen is *reliable*, not *safe*.

/// **The keeper crews the quote sweep walks**, on the fenced [`BOAR`]. Sized so the two bounds a pen
/// has always had bind somewhere in the sweep — two keepers seat fewer bodies than the floor leaves
/// sparable (the carry arm), twenty are stopped by the room — and both are asserted below rather
/// than assumed.
///
/// ⛔ **It starts at TWO, and that is the fight rather than a rounder number.** Since §4.9 item 12b a
/// pen resolves the ordinary fight, and one speared keeper lands `attack 20 − defense 2 = 18` damage
/// against the boar's `durability 20` — nine tenths of a body, which is a **wait turn**. The wound
/// ledger banks it and the next turn finishes the animal, so a lone keeper is a real and correct
/// state; it is simply not one a single-turn `quote == payout` harness can read, exactly as the
/// aurochs is not one at any crew this fixture can staff.
const KEEPER_CREWS: [u32; 3] = [2, 4, 20];

/// **How close two provisions readings count as the same take** — the `Scalar` grid the larder
/// quantises onto with room for the different multiplication orders on either side of the
/// comparison. Orders of magnitude below one provision, so it cannot absorb a whole animal.
const YIELD_EPSILON: f32 = 1e-4;

/// **A source paying nothing at all** — what a bare-handed row quoted for a pen, and what the wild
/// row beside it honestly still quotes.
const NOTHING: f32 = 0.0;

/// **The carry tier this crew works at, PENNED OR WILD** — the sled's, coverage-weighted, which is
/// the rate `advance_labor_allocation` caps a herd row's collection by and therefore the rate the
/// seed has to be priced at (`server::seed_source_yield`).
///
/// **ONE HELPER, because the sim has one rate** (issue #543): what a worker can carry is a fact
/// about the people and their gear, blind to whether the animal is penned or wild. A second helper
/// here would let this file pass while the sim's two arms had drifted.
fn hunt_carry_per_worker(app: &App, workers: u32, wear: &BandEquipment) -> f32 {
    let labor = app.world.resource::<core_sim::LaborConfigHandle>().get();
    let equipment = EquipmentConfig::builtin();
    let kit = equipment.default_kit(core_sim::KitJob::Hunt);
    equipment
        .coverage(&kit, workers as f32, wear)
        .weighted_rate(|kit| {
            equipment.hunt_per_worker_biomass_capacity(
                labor.hunt.per_worker_biomass_capacity,
                kit,
                wear,
            )
        })
}

/// **The hands the row's keeping takes first** (`docs/plan_site_crews.md` §2.2) — the herd's own
/// crew keeps it before it culls, so the quote is struck on what is left. Read through the seam the
/// server's seed reads (`systems::prospective_keep_hands`), at the herd's own keeping basis.
fn keep_hands_of(app: &App, crew: u32, wear: &BandEquipment) -> f32 {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let registry = app.world.resource::<HerdRegistry>();
    let herd = registry
        .find(HERD_ID)
        .expect("the fixture herd is in the registry");
    if !core_sim::herd_claims_keeping(
        herd,
        shipped::ladder(),
        core_sim::herd_build_verb(herd, shipped::ladder(), None),
    ) {
        return core_sim::NO_HANDS;
    }
    core_sim::prospective_keep_hands(
        &EquipmentConfig::builtin(),
        wear,
        herd.standing().held,
        core_sim::herd_keeping_basis(herd, &fauna, &ladder),
        crew,
    )
}

/// **Put `keepers` on the row** — the fixture staffs [`CREW_ON_THE_ROW`], and the sweep needs the
/// crew to be the variable.
fn staff_the_row(app: &mut App, band: Entity, keepers: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("the fixture band carries its allocation")
        .assignments[0]
        .workers = keepers;
}

/// **The fixture band's entity, resolved by its durable [`BAND`] id** — worldgen seeds bands of its
/// own, so *"the first `ResidentBand`"* finds one of those and every seed written onto it lands on a
/// row nobody reads.
fn the_band(app: &mut App) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, id)| id.0 == BAND)
        .map(|(entity, _)| entity)
        .expect("the fixture band is in the world")
}

/// **Seed the row from its pre-commit forecast, exactly as `server::seed_source_yield` does** — the
/// same band-wide carry tier, the same party, the same output multiplier, through the same
/// `hunt_source_yield_preview` entry point. A hand-rolled quote here would prove only that this file
/// agrees with itself.
///
/// **NO `is_corralled()` FORK, because the seed no longer has one** (issue #543): the seed and the
/// resolved row must stay exactly-equal, so a branch here that the sim does not make is precisely
/// the drift this helper exists to rule out.
fn seed_the_row(app: &mut App, band: Entity, keepers: u32, wear: &BandEquipment, floor: f32) {
    let party = party_of(app, keepers, wear);
    let per_worker = hunt_carry_per_worker(app, keepers, wear);
    let keep_hands = keep_hands_of(app, keepers, wear);
    let seeded = {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let labor = app.world.resource::<core_sim::LaborConfigHandle>().get();
        let combat = app.world.resource::<CombatConfigHandle>().get();
        let wellbeing = app
            .world
            .resource::<core_sim::WellbeingConfigHandle>()
            .get();
        let cohort = app
            .world
            .get::<PopulationCohort>(band)
            .expect("the fixture band carries its cohort");
        let output_mult = core_sim::output_multiplier(cohort, &wellbeing).to_f32();
        let registry = app.world.resource::<HerdRegistry>();
        let herd = registry
            .find(HERD_ID)
            .expect("the fixture herd is in the registry");
        core_sim::hunt_source_yield_preview(
            herd,
            &fauna,
            per_worker,
            &party,
            output_mult,
            keepers,
            keep_hands,
            floor,
            labor.yield_average_horizon_turns,
            labor.arrivals_horizon_turns,
            combat.forecast_range_sigmas,
            // The fixture's resolved row is local — a camp kill.
            true,
        )
    };
    let target = LaborTarget::Hunt {
        fauna_id: HERD_ID.to_string(),
        floor,
        move_with_herd: false,
    };
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("the fixture band carries its allocation")
        .set_source_yield(&target, seeded);
    recapture_snapshot_in_place(&mut app.world);
}

/// **`actualYield`, read back out of the ENCODED buffer** — the artifact a client parses, exactly as
/// [`published_useful_workers`] reads the crew cap beside it.
fn published_actual_yield(app: &App) -> f32 {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|assignment| assignment.kind().unwrap_or_default() == "hunt")
        .expect("the fixture band's hunt row is on the wire")
        .actualYield()
}

/// **THE PAYOUT, off the same published row.** One Population stage on the fixture, then the wire is
/// re-read: a resolved row reports the take the turn actually banked.
///
/// **No Logistics stage runs, and the fixture is what makes that honest**: every herd here stands on
/// its own carrying capacity, so the regrowth a quote is priced across (`fauna::next_turns_quarry`)
/// moves nothing. [`the_quote_prices_the_state_the_turn_will_find`] asserts exactly that rather than
/// leaving it as a reader's assumption.
fn resolve_and_republish(app: &mut App) -> f32 {
    use bevy::ecs::system::RunSystemOnce;
    app.world
        .run_system_once(core_sim::advance_labor_allocation);
    recapture_snapshot_in_place(&mut app.world);
    published_actual_yield(app)
}

/// **THE FIXTURE STANDS ON ITS OWN CEILING**, so the Logistics regrowth between a quote and the take
/// it prices is exactly zero — which is what lets every test in this section resolve the Population
/// stage alone and still compare two readings of *one* turn.
#[test]
fn the_quote_prices_the_state_the_turn_will_find() {
    let app = world_keeping_a_pen(AUROCHS, bare());
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .clone();
    let next = core_sim::next_turns_quarry(&herd, &fauna);
    assert_eq!(
        (next.biomass, next.growth_this_turn()),
        (herd.biomass, 0.0),
        "the fixture herd must sit at its own carrying capacity, or a quote and the take beside it \
         describe two different turns"
    );
}

/// **A BARE-HANDED BAND EATS FROM A PENNED HEAVY ANIMAL, BECAUSE A PEN IS SLAUGHTERED AND NOT
/// STALKED** — and it is paid exactly what a kitted crew is paid.
///
/// # ⛔ THIS TEST ASSERTED THE OPPOSITE, AND THE OPPOSITE WAS THE RETIRED RULE
///
/// It used to read *"a fence does not kill the animal: a contained bull still gores"* — bare hands
/// swing the `person` row's `attack 1` against the aurochs' `defense 6`, `max(0, 1 − 6)` is nothing,
/// so a penned aurochs was quoted nothing and paid nothing to a band without spears. **Ray reversed
/// that: there is no fight in a pen, you slaughter it.** An animal you fenced, fed and handle does
/// not have to be beaten in combat to be eaten, and a band that cannot make a spear yet is exactly
/// the band a pen is *for*.
///
/// So the precondition inverts with it — every crew in the pool must bring something down
/// bare-handed, scanned across the whole range rather than probed at one crew — and the claim
/// becomes the **stronger** one that the old shape could not make: bare and kitted are the *same
/// numbers*, not merely both non-zero. Nothing in a pen's take reads a kit: not the reach
/// (`husbandry.pen_engage_gain`), not the retreat (`husbandry.pen_wariness`), not the kill, and under
/// [`PINNED_PEN_IS_A_LARDER`] not the haul either.
///
/// **Liveness is the take itself**: both arms must pay, or an equality of two zeroes would satisfy
/// every line below on a pen that had stopped working altogether.
#[test]
fn a_pen_pays_bare_hands_exactly_what_it_pays_a_kitted_crew() {
    let probe = world_keeping_a_pen(AUROCHS, bare());
    let empty_handed: Vec<u32> = (1..=POOL)
        .filter(|workers| take_and_reach(&probe, *workers, &bare()).0 <= NOTHING)
        .collect();
    assert!(
        empty_handed.is_empty(),
        "PRECONDITION: a pen slaughters, so bare hands must bring something down at EVERY crew \
         size. Crews that landed nothing: {empty_handed:?}"
    );

    let mut paid_at = Vec::new();
    for (label, wear) in [("bare", bare()), ("kitted", stocked())] {
        let mut app = world_keeping_a_pen(AUROCHS, wear.clone());
        let band = the_band(&mut app);
        staff_the_row(&mut app, band, CREW_ON_THE_ROW);
        seed_the_row(&mut app, band, CREW_ON_THE_ROW, &wear, FLOOR);
        let quoted = published_actual_yield(&app);
        let paid = resolve_and_republish(&mut app);
        assert!(
            quoted > NOTHING && paid > NOTHING,
            "LIVENESS ({label}): a pen must quote and pay a real take — quoted {quoted}, paid \
             {paid}. If either is zero the equality below is about a pen that has stopped working"
        );
        paid_at.push((quoted, paid));
    }
    assert_eq!(
        paid_at[0], paid_at[1],
        "a pen slaughters, so its quote and its payout are the same bare-handed as kitted — bare \
         {:?} against kitted {:?}",
        paid_at[0], paid_at[1]
    );
}

/// **THE QUOTE IS THE PAYOUT ACROSS THE KEEPER RANGE.**
///
/// A pen has **four** stages that can bind now, not two: the **room** above the assignment's floor,
/// the keepers' **reach** (`husbandry.pen_engage_gain`), the **retreat** (`husbandry.pen_wariness`),
/// the **fight**, and what the keepers can **carry** home. The sweep asserts it saw the two the old
/// exemption left — room and carry — so it cannot degenerate into testing one arm four times.
///
/// **With the RETREAT held at its identity**, exactly as the wild sweep beside it is
/// (`an_equipped_wild_row_is_quoted_the_take_it_pays`): a quote reads the retreat's *expectation*
/// over a seed it cannot draw, so at a live wariness `quote == payout` is the wrong invariant to
/// assert. Held to zero the distribution is degenerate and the equality is exact.
///
/// **On the BOAR and with a kit**, because the fight is a real term now: the aurochs' `durability
/// 150` banks wounds for several turns against any crew this harness can staff, and a bare hand
/// clears no pennable species' `defense` at all.
#[test]
fn a_pens_quote_is_its_payout_at_every_keeper_count() {
    let mut saw_room_bound = false;
    let mut saw_carry_bound = false;
    for keepers in KEEPER_CREWS {
        let mut app = world_keeping_a_pen(BOAR, stocked());
        app.world
            .resource_mut::<FaunaConfigHandle>()
            .hold_wariness_at_zero();
        let band = the_band(&mut app);
        staff_the_row(&mut app, band, keepers);
        // **The keepers the sim staffs** (#871): the count the sweep names is the row's Max, and the
        // quote is struck at the hands the staffing settles on - the crew the turn then pays.
        app.world
            .get_mut::<LaborAllocation>(band)
            .expect("the fixture band carries its allocation")
            .assignments[0]
            .max_workers = Some(keepers);
        core_sim::staffing::restaff_band(&mut app.world, band);
        let keepers = app
            .world
            .get::<LaborAllocation>(band)
            .expect("the fixture band carries its allocation")
            .assignments[0]
            .workers;

        // **Which arm binds, composed from the take's own terms** — the whole bodies the floor
        // leaves sparable against the whole bodies the crew's load seats.
        let (room_animals, carry_animals) = {
            let fauna = app.world.resource::<FaunaConfigHandle>().get();
            let herd = app
                .world
                .resource::<HerdRegistry>()
                .find(HERD_ID)
                .expect("the fixture herd is in the registry")
                .clone();
            let room = core_sim::animals_affordable(
                core_sim::herd_take_room(&herd, FLOOR, &fauna),
                herd.body_mass,
            );
            let take_hands = keepers as f32 - keep_hands_of(&app, keepers, &stocked());
            let carry = (take_hands * hunt_carry_per_worker(&app, keepers, &stocked())
                / herd.body_mass)
                .max(ONE_WHOLE_ANIMAL);
            (room, carry)
        };
        if carry_animals < room_animals {
            saw_carry_bound = true;
        } else {
            saw_room_bound = true;
        }

        seed_the_row(&mut app, band, keepers, &stocked(), FLOOR);
        let quoted = published_actual_yield(&app);
        let paid = resolve_and_republish(&mut app);
        assert!(
            paid > NOTHING,
            "{keepers} keepers must collect something, or this row asserts nothing"
        );
        assert!(
            (quoted - paid).abs() <= YIELD_EPSILON,
            "{keepers} keepers: quoted {quoted}, paid {paid} (room {room_animals} animals, carry \
             {carry_animals})"
        );
    }
    // **Only the carry bound is reachable since the sim staffs the pen** (#871): it adds keepers while
    // another hand still takes something, and stops at the crew the carry seats - the room is never
    // the first term to bind a staffed pen, so a sweep demanding the room-bound arm would be
    // demanding a crew the staffing never settles on.
    assert!(
        saw_carry_bound,
        "the sweep must exercise the carry bound: room-bound={saw_room_bound} \
         carry-bound={saw_carry_bound}"
    );
}

/// **A WILD HERD IS UNCHANGED — the fight still gates it.**
///
/// The pen fork must not have loosened the range: the same bare-handed band on the same herd, not
/// penned, must still be quoted **exactly nothing**, and must still pay exactly nothing, because it
/// cannot hurt an aurochs. Asserted as `0.0` on the published row rather than as an epsilon: a
/// fightless party's take is an identity, not a small number.
///
/// The **liveness** half rides beside it: the same herd penned pays a real take with the same bare
/// hands, so the zeroes above are the fight and not the fixture.
#[test]
fn a_wild_row_is_still_gated_by_the_fight() {
    let mut app = world_hunting(AUROCHS, bare());
    let band = the_band(&mut app);
    assert!(
        !app.world
            .resource::<HerdRegistry>()
            .find(HERD_ID)
            .expect("the fixture herd is in the registry")
            .is_corralled(),
        "PRECONDITION: this fixture's herd must be WILD, or it is the pen test again"
    );

    seed_the_row(&mut app, band, CREW_ON_THE_ROW, &bare(), FLOOR);
    let quoted = published_actual_yield(&app);
    let paid = resolve_and_republish(&mut app);
    assert_eq!(
        (quoted, paid),
        (NOTHING, NOTHING),
        "a bare-handed party cannot bring down an aurochs, and both the quote and the take must \
         still say so: quoted {quoted}, paid {paid}"
    );

    // **Liveness** — the identical herd, fenced AND the band kitted, is quoted a real take. The
    // rider used to keep the band bare-handed, because a pen ran no fight; since §4.9 item 12b it
    // does, so bare hands are quoted nothing at *either* rung and the spears are what has to change
    // for this to prove anything.
    let mut penned = world_keeping_a_pen(AUROCHS, stocked());
    let penned_band = the_band(&mut penned);
    staff_the_row(&mut penned, penned_band, POOL);
    seed_the_row(&mut penned, penned_band, POOL, &stocked(), FLOOR);
    assert!(
        published_actual_yield(&penned) > NOTHING,
        "liveness: a kitted crew must be quoted a real take on this herd, or the zeroes above are \
         the fixture rather than the fight"
    );
}

/// **The spear id** — the item the strike quantum is charged against, and the one the stalking kit's
/// `attack` comes from. Named so an assertion reads as the claim rather than as a string.
const SPEARS: &str = "spears";

/// **What the band has left of `item`**, off its live [`BandEquipment`] ledger.
fn condition_left(app: &App, band: Entity, item: &str) -> f32 {
    app.world
        .get::<BandEquipment>(band)
        .expect("the fixture band carries its ledger")
        .remaining(item, &EquipmentConfig::builtin())
}

/// **The band's working-age head count**, which is where a hunt's dead come out of
/// (`PopulationCohort::apply_combat_casualties`).
fn working_hands(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("the fixture band carries its cohort")
        .working
        .to_f32()
}

/// **A CONTAINED BULL STILL GORES, AND THE SPEAR THAT KILLED IT STILL BLUNTS** — the band's side of a
/// pen's take (`docs/plan_standing_upkeep.md` §4.9 item 12b), which is the half that makes a pen
/// **reliable rather than safe**.
///
/// # ⛔ THE OLD COMMENT WAS RIGHT AND THEN WRONG AND IS RIGHT AGAIN
///
/// The tend branch originally `continue`d before any of this — no fight, so no casualties to apply
/// and no blow to charge a weapon for — under a wear comment that said outright *"a penned beast is
/// slaughtered, not stalked, so there is no spear to blunt"*. §4.9 item 12b made both false by giving
/// the pen the ordinary fight, and this test asserted the costs that came with it. **Ray reversed
/// that: there is no fight in a pen, you slaughter it** — so the original sentence is the shipped
/// rule again, and it is asserted here on the shipped surfaces rather than on the resolver:
///
/// 1. the **spears** come out at the condition they went in with — a slaughter lands no `Strike`;
/// 2. the **band** loses no working-age hands — a fenced animal never answers back.
///
/// **Two liveness guards, because two different dead paths would satisfy those identities.** The
/// pen's turn must actually pay, or nothing resolved at all; and the *same band, same species, same
/// crew, same kit* out on the range must blunt its spears and lose hands, or the wear and casualty
/// paths are simply inert and the fence is not what is doing the work.
#[test]
fn a_pens_take_neither_blunts_the_spear_nor_costs_the_keepers() {
    // --- THE PEN: a take, and nothing spent on it ---------------------------------------------
    let mut pen = world_keeping_a_pen(AUROCHS, stocked());
    let pen_band = the_band(&mut pen);
    staff_the_row(&mut pen, pen_band, POOL);
    seed_the_row(&mut pen, pen_band, POOL, &stocked(), FLOOR);
    let spears_before = condition_left(&pen, pen_band, SPEARS);
    let hands_before = working_hands(&pen, pen_band);
    assert!(
        spears_before > NOTHING && hands_before > NOTHING,
        "PRECONDITION: the fixture band must hold spears ({spears_before}) and hands \
         ({hands_before}) it COULD spend, or 'it spent nothing' is about an empty ledger"
    );

    let paid = resolve_and_republish(&mut pen);
    assert!(
        paid > NOTHING,
        "LIVENESS: the keepers must actually take an animal, or the two identities below are \
         satisfied by a pen that resolved nothing at all"
    );
    assert_eq!(
        condition_left(&pen, pen_band, SPEARS),
        spears_before,
        "NOBODY SWUNG: a slaughter charges no strike, so the spears must come out of the pen's \
         turn at exactly the condition they went in with"
    );
    assert_eq!(
        working_hands(&pen, pen_band),
        hands_before,
        "…and the bull never answered: a penned animal takes no keeper with it"
    );

    // --- THE RANGE: the same band, the same species, the same crew, and both costs land --------
    // Without this arm the two identities above are satisfied by a dead wear path and a dead
    // casualty path just as well as by the fence.
    let mut range = world_hunting(AUROCHS, stocked());
    let range_band = the_band(&mut range);
    staff_the_row(&mut range, range_band, POOL);
    seed_the_row(&mut range, range_band, POOL, &stocked(), FLOOR);
    let range_spears_before = condition_left(&range, range_band, SPEARS);
    let range_hands_before = working_hands(&range, range_band);
    resolve_and_republish(&mut range);
    assert!(
        condition_left(&range, range_band, SPEARS) < range_spears_before,
        "LIVENESS: the SAME band on the SAME species out on the range must blunt its spears ({} \
         against {range_spears_before}) — the wear path is alive and the fence is what silenced it",
        condition_left(&range, range_band, SPEARS)
    );
    assert!(
        working_hands(&range, range_band) < range_hands_before,
        "…and must lose hands to it ({} against {range_hands_before}) — the casualty path is alive \
         too",
        working_hands(&range, range_band)
    );
}

/// **AND AN EQUIPPED WILD ROW STILL PAYS WHAT IT IS QUOTED** — the range's own `forecast == actual`,
/// restated on the fixture this file already carries, so the pen fork cannot have been bought with a
/// wild regression.
///
/// **On the BOAR, because the aurochs pays a kitted crew nothing in one turn** — `durability 150`
/// against a party this size banks wounds for several turns and then lands a body
/// (`docs/plan_hunt_through_combat.md` §4.2), which is correct and is a distribution this one-turn
/// harness cannot show. The engagement-bound quarry kills what it reaches, so its row has a payout to
/// be equal to.
///
/// **And with the RETREAT held at its identity**, because a wild row's quote is the take's
/// *expectation* over a seed a forecast cannot draw (`docs/plan_hunt_through_combat.md` §6.4): at the
/// shipped `wariness 0.25` a crew that keeps `0.99` animals in expectation and `1` in the draw is a
/// whole boar apart, and asserting an equality there would be asserting the wrong invariant. Held to
/// zero the distribution is degenerate and the quote is the take, bit-for-bit — the same
/// neutralisation `hunt_forecast_range.rs` documents at length.
#[test]
fn an_equipped_wild_row_is_quoted_the_take_it_pays() {
    let mut app = world_hunting(BOAR, stocked());
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .hold_wariness_at_zero();
    let band = the_band(&mut app);
    seed_the_row(&mut app, band, CREW_ON_THE_ROW, &stocked(), FLOOR);
    let quoted = published_actual_yield(&app);
    let paid = resolve_and_republish(&mut app);
    assert!(
        paid > NOTHING,
        "liveness: a kitted party must take something from this herd ({quoted} quoted)"
    );
    assert!(
        (quoted - paid).abs() <= YIELD_EPSILON,
        "a wild row must still be quoted the take it pays: quoted {quoted}, paid {paid}"
    );
}

/// **THE STEADY HEADLINE AND THE ARRIVAL SCHEDULE ARE THE SAME PEN AS THE QUOTE** — the two forward
/// projections beside `actualYield` on the row.
///
/// `fauna::project_realized_hunt` fills `realizedYield` (*"this source steadily pays…"*) and
/// `fauna::project_arrivals_hunt` fills `arrivalSchedule` (*"…and the next lands in N turns"*). Both
/// simulate the take forward, so both must simulate the take the tend branch runs — which since
/// §4.9 item 12b is `systems::hunt_take`, engagement, retreat and fight included.
///
/// **THIS TEST HAS INVERTED TWICE.** It first asserted that a bare-handed pen projects a steady
/// income and a delivery, because the pen ran no fight and the projections did. §4.9 item 12b gave
/// the pen the fight and it flipped: a party that could not clear the quarry's `defense` projected
/// **nothing**. **Ray reversed that — a pen slaughters** — so it is back to projecting, and the claim
/// is now the stronger one the first shape could not make: the two projections are **identical** bare
/// and kitted, because neither of the terms they simulate forward reads a kit.
///
/// Both projections are asserted, because they are two different forward walks over the same take
/// and a producer could break one without the other.
#[test]
fn a_bare_handed_pen_projects_the_income_and_the_arrivals_a_kitted_one_does() {
    let probe = world_keeping_a_pen(AUROCHS, bare());
    assert!(
        take_and_reach(&probe, CREW_ON_THE_ROW, &bare()).0 > NOTHING,
        "PRECONDITION: a pen slaughters, so these bare hands must bring something down — or the \
         projections below are about a pen that pays nothing to anybody"
    );

    let mut projections = Vec::new();
    for (label, wear) in [("bare", bare()), ("kitted", stocked())] {
        let mut app = world_keeping_a_pen(AUROCHS, wear.clone());
        let band = the_band(&mut app);
        staff_the_row(&mut app, band, CREW_ON_THE_ROW);
        seed_the_row(&mut app, band, CREW_ON_THE_ROW, &wear, FLOOR);
        let (realized, arrivals) = published_projections(&app);
        assert!(
            realized > NOTHING,
            "LIVENESS ({label}): a pen its keepers collect from must publish a steady income, not \
             {realized}"
        );
        assert!(
            arrivals.iter().any(|slot| *slot > NOTHING),
            "LIVENESS ({label}): …and at least one turn in the horizon must deliver: {arrivals:?}"
        );
        projections.push((realized, arrivals));
    }
    assert_eq!(
        projections[0], projections[1],
        "a pen slaughters: its steady headline and its arrival schedule must be identical \
         bare-handed and kitted — bare {:?} against kitted {:?}",
        projections[0], projections[1]
    );
}

/// **`realizedYield` and `arrivalSchedule`, off the ENCODED buffer** — the pair
/// [`published_actual_yield`] leaves behind.
fn published_projections(app: &App) -> (f32, Vec<f32>) {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|assignment| assignment.kind().unwrap_or_default() == "hunt")
        .expect("the fixture band's hunt row is on the wire");
    (
        row.realizedYield(),
        row.arrivalSchedule()
            .map(|slots| slots.iter().collect())
            .unwrap_or_default(),
    )
}

// =============================================================================================
// THE PEN'S CREW COUNT: `workersNeeded` and `huntUsefulWorkers` answer ONE question
// =============================================================================================

/// **A PEN BIG ENOUGH THAT A HAUL COUNT AND A HANDLING COUNT CANNOT BE CONFUSED.** The rest of this
/// file works [`STANDING_STOCK`], whose room is two aurochs — small enough that the sled and the
/// keepers' hands answer the same single-digit number and a crew sized off the wrong one would look
/// right. At `3968` against [`FLOOR`] the room is `1984` biomass, a peak drop of **17** bodies: 52
/// haulers at the sled's tier against **6** keepers, so the two readings are three surfaces apart.
const A_PEN_WORTH_HAULING: f32 = 3968.0;

/// **HOW FAR APART TWO ANSWERS TO ONE QUESTION MAY LAND: one worker.**
///
/// `workers_needed` sizes on [`core_sim::hunt_take_workers`]'s **peak drop** — `floor(room/body) + 1`,
/// the whole bodies the room covers *plus* the partial one that becomes whole the turn regrowth tips
/// it over — while the curve's plateau sizes on `animals_affordable`, which is that same `floor`
/// without the extra body. So the crew that clears the drop is at most one hand past the crew the
/// curve stops rising at, and that hand is the only difference the two are allowed.
const THE_PEAK_DROPS_EXTRA_BODY: u32 = 1;

/// **`workersNeeded` FOR THE FIXTURE'S PENNED ROW, off the assign-time seed** — the producer behind
/// the row a client reads before a turn resolves ([`core_sim::hunt_source_yield_preview`], which
/// composes `forecast_source_yield`).
fn seeded_workers_needed(app: &App, wear: &BandEquipment, carry_per_worker: f32) -> u32 {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .clone();
    core_sim::hunt_source_yield_preview(
        &herd,
        &fauna,
        carry_per_worker,
        &party_of(app, CREW_ON_THE_ROW, wear),
        SEED_OUTPUT_MULTIPLIER,
        CREW_ON_THE_ROW,
        // The row keeps its pen first (`docs/plan_site_crews.md` §2.2), as the server's seed does.
        keep_hands_of(app, CREW_ON_THE_ROW, wear),
        FLOOR,
        SEED_HORIZON_TURNS,
        SEED_HORIZON_TURNS,
        SEED_RANGE_SIGMAS,
        // `workersNeeded` is a staffing plan that keeps its carriers whether or not the herd is in
        // reach, so this reads the same either way.
        false,
    )
    .workers_needed
}

/// No knowledge/tech scaling on the seed — the identity, so the crew count is the herd's and the
/// party's alone.
const SEED_OUTPUT_MULTIPLIER: f32 = 1.0;
/// How far the seed projects its `realized`/`arrivals` lines. Inert here — this test reads
/// `workers_needed` and nothing else — but the seed composes a whole row, so it has to be stated.
const SEED_HORIZON_TURNS: u32 = 8;
/// The seed's quote band width, likewise inert for a crew count.
const SEED_RANGE_SIGMAS: f32 = 1.0;

/// **THE TWO CARRY TIERS THE BAND CAN BE STANDING ON**, stated rather than read off the equipment
/// config, because the claim under test is that **neither of them reaches a penned row's crew
/// count**. They are the bare tier and the sledded one; the gap between them is what made the
/// pre-fix numbers 170 and 52.
const BARE_HANDS_CARRY: f32 = 12.0;
const SLEDDED_CARRY: f32 = 40.0;

/// **`workersNeeded`, read back out of the ENCODED buffer** — the sibling of
/// [`published_useful_workers`], off the same row, because the whole point is that a client sees the
/// two numbers side by side.
fn published_workers_needed(app: &App) -> u32 {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|assignment| assignment.kind().unwrap_or_default() == "hunt")
        .expect("the fixture band's hunt row is on the wire")
        .workersNeeded()
}

/// **THE CREW A PEN WANTS IS ITS HANDLING CREW, NOT HAULERS — on BOTH producers of
/// `workersNeeded`.**
///
/// # The defect this pins
///
/// `husbandry.pen_is_a_larder` ([`PINNED_PEN_IS_A_LARDER`]) retires the **carry** bound at
/// `animal:pen`: what a keeper does not butcher this turn is not wasted meat, it is next turn's
/// stock, still breeding. `fauna::herd_collection` is the one seam that says so — and both
/// `workers_needed` sites went on **inverting** the sled anyway, counting haulers for a haul that
/// never happens. On this fixture that published **170** (bare) / **52** (sledded) beside a
/// `huntUsefulWorkers` of **5**: two surfaces, one question, opposite answers, and the answer moved
/// with a kit the take does not read.
///
/// It is the same defect class [`core_sim::hunt_crew_take_curve`] was already repaired for one
/// function over, which is why the fix is the same one: resolve the carry rate through
/// [`core_sim::herd_carry_rate`] (`herd_collection` at one worker), which answers
/// `fauna::NO_CARRY_BOUND` wherever carry does not bind, so the haul term drops out of
/// `hunt_take_workers`' `max` and the keepers' handling crew answers alone.
///
/// # Three claims, and each catches a different broken sim
///
/// 1. **the seed agrees with the curve's plateau** to within [`THE_PEAK_DROPS_EXTRA_BODY`];
/// 2. **the resolved row on the wire is the same number** — the two producers (`forecast_source_yield`
///    and the Hunt arm of `advance_labor_allocation`) cannot answer differently;
/// 3. **neither of them reads the sled** — bare hands and a stocked ledger publish one number, which
///    is the sharpest form of "carry does not bind here" and the assertion the pre-fix sim fails
///    hardest.
#[test]
fn a_penned_rows_workers_needed_is_its_handling_crew_and_never_a_haul_count() {
    use bevy::ecs::system::RunSystemOnce;

    let mut answers = Vec::new();
    for (carry, wear) in [(BARE_HANDS_CARRY, bare()), (SLEDDED_CARRY, stocked())] {
        let mut app = world_keeping_a_pen_at(
            AUROCHS,
            wear.clone(),
            A_PEN_WORTH_HAULING,
            A_PEN_WORTH_HAULING,
            FLOOR,
        );
        // PRECONDITION: the fixture has to be big enough for a haul count and a handling count to be
        // distinguishable at all, or this test passes on a pen too small to state anything.
        let haulers = core_sim::hunt_haul_workers(
            core_sim::herd_take_room(
                app.world
                    .resource::<HerdRegistry>()
                    .find(HERD_ID)
                    .expect("the fixture herd is in the registry"),
                FLOOR,
                &app.world.resource::<FaunaConfigHandle>().get(),
            ),
            AUROCHS_STATS.body_mass,
            carry,
        );

        let seeded = seeded_workers_needed(&app, &wear, carry);
        let curve = crew_take_curve(&mut app);
        let plateau = plateau_of(&app, &curve);
        assert!(
            haulers > plateau + THE_PEAK_DROPS_EXTRA_BODY,
            "PRECONDITION: this pen must be big enough that a haul count ({haulers}) and the \
             curve's plateau ({plateau}) cannot be confused, or the fixture states nothing"
        );

        // 1. The seed answers the same question the curve's plateau does.
        assert!(
            seeded.abs_diff(plateau) <= THE_PEAK_DROPS_EXTRA_BODY,
            "a penned row's seeded workersNeeded ({seeded}) and its useful-crew plateau \
             ({plateau}) answer ONE question and must agree to within the peak drop's extra body; \
             a haul count here would be {haulers}"
        );

        // 2. …and so does the RESOLVED row, on the wire, after the turn takes. A turn runs in stage
        // order: Logistics regrows the herd, then Population staffs and takes, so the pass finds
        // the herd the seed priced.
        {
            let fauna = app.world.resource::<FaunaConfigHandle>().get();
            let mut registry = app.world.resource_mut::<HerdRegistry>();
            for herd in registry.herds.iter_mut() {
                core_sim::regrow_biomass(herd, &fauna);
            }
        }
        app.world
            .run_system_once(core_sim::advance_labor_allocation);
        recapture_snapshot_in_place(&mut app.world);
        let published = published_workers_needed(&app);
        // The seed prices NEXT turn's room (the herd regrown once more) and this single pass takes
        // the herd as it stands, so on a rate the two differ by at most the hand one turn's regrowth
        // adds. The whole-animal sizing hid that behind a `+ 1` body.
        assert!(
            published.abs_diff(seeded) <= THE_PEAK_DROPS_EXTRA_BODY,
            "the seeded row and the resolved row are two producers of ONE number, one turn's \
             regrowth apart: seed {seeded}, wire {published}"
        );

        answers.push((carry, seeded, plateau));
    }

    // 3. Nothing in a pen's crew count reads the sled.
    let [(bare_carry, bare_needed, _), (sled_carry, sled_needed, _)] = answers[..] else {
        unreachable!("the loop pushed exactly two readings")
    };
    assert_eq!(
        bare_needed, sled_needed,
        "carry does not bind a larder pen, so its crew count must not move with the band's sled: \
         {bare_needed} at {bare_carry}/worker vs {sled_needed} at {sled_carry}/worker"
    );
}

// =============================================================================================
// WHY THE CURVE STOPPED — the armed crew and the weapon's name
// =============================================================================================
//
// The compose sheet caps its hunt-crew stepper at the curve's plateau and has to explain it. A
// plateau has two quite different causes and the rows cannot tell them apart: the **herd** ran out
// of room to give, or the **band** ran out of weapons. On a band short of spears the curve rises
// once per armed hunter and then goes flat, so *"more would be idle"* blames the herd for a
// shortage of gear.
//
// The client cannot resolve it either: the published kit roster says what a kit *carries*, never
// what each item is *for*, so nothing on that side can pick the weapon out of `{spears, sled}`. So
// the reply carries both numbers — `armed_crew` and `weapon_item_id` — and the assertions below are
// about the pair the sentence rests on: **the armed count must equal the curve's own plateau** when
// the gear is what stopped it.

/// The item that carries `attack` in the shipped **trapping** kit, whose `attack 20` is bounded to bodies
/// of at most `1.0`: a weapon by any reading of the kit, and no weapon at all against an aurochs.
const TRAPS: &str = "traps";
/// The roster id of that second hunt kit.
const TRAPPING_KIT: &str = "trapping";
/// **A KIT WHOSE WEAPON THE BAND NO LONGER HOLDS HAS NO WEAPON TO NAME.** The wire spells that as
/// the empty string.
const NO_WEAPON_NAMED: &str = "";

/// **HOW MANY HUNTERS THIS FIXTURE ARMS.** Well under [`POOL`], so the hands the band cannot arm
/// are the majority — a count equal to the pool would be indistinguishable from *"everybody is
/// armed"*, which is a different test below.
const SPEARS_OWNED: u32 = 4;

/// **A band holding exactly `spears` spears and nothing else.** [`stocked`] sizes every item on the
/// roster to a head count at once, which is the wrong instrument for a fixture whose whole subject
/// is a band short of ONE item.
fn stocked_with_spears(spears: u32) -> BandEquipment {
    let equipment = EquipmentConfig::builtin();
    let tier = equipment
        .item(SPEARS)
        .expect("the shipped roster carries spears")
        .default_tier()
        .id
        .clone();
    let mut wear = BandEquipment::default();
    wear.stock(SPEARS, spears, &tier, None);
    wear
}

/// **A BAND SHORT OF SPEARS ARMS THE SPEARS IT OWNS, AND ITS UNARMED HANDS ARE BEATERS.**
///
/// Four spears against a `defense 6` quarry. The armed count is the hands the band can arm. The
/// hands past it are `attack 1` and alone take almost nothing, but beside the spears they widen
/// the party's reach so the spears' blows find more bodies, and each adds well over
/// `min_viable_take` (the one viable-hand floor). So the plateau, the curve's viable-floor plateau
/// and the one authority, sits ABOVE the armed hands: the unarmed hands count as beaters.
#[test]
fn a_band_short_of_spears_arms_its_spears_and_its_unarmed_hands_beat_for_them() {
    let mut app = world_hunting(AUROCHS, stocked_with_spears(SPEARS_OWNED));
    let reply = crew_take_reply(&mut app, default_hunt_kit());
    let curve: Vec<(u32, f32)> = reply
        .per_crew
        .iter()
        .map(|row| (row.workers, row.animals_likely))
        .collect();

    let plateau = plateau_of(&app, &curve);
    assert_eq!(
        reply.armed_crew, SPEARS_OWNED,
        "a band holding {SPEARS_OWNED} spears arms {SPEARS_OWNED} of its {POOL} hands"
    );
    assert_eq!(
        published_useful_workers(&app),
        plateau,
        "the cap the snapshot published is the viable-floor plateau of the curve the socket \
         answered: {curve:?}"
    );
    assert!(
        plateau > reply.armed_crew && plateau < POOL,
        "the unarmed hands beat for the spears, so the plateau ({plateau}) is past the armed \
         hands ({}) and short of the {POOL}-hand pool: {curve:?}",
        reply.armed_crew
    );
    let take_at = |hands: u32| {
        curve
            .iter()
            .find(|(workers, _)| *workers == hands)
            .map(|(_, likely)| *likely)
            .expect("the curve has a row for every crew size")
    };
    let last_armed_hand = take_at(SPEARS_OWNED) - take_at(SPEARS_OWNED - 1);
    let first_bare_hand = take_at(SPEARS_OWNED + 1) - take_at(SPEARS_OWNED);
    assert!(
        first_bare_hand < last_armed_hand * BARE_HAND_MARGINAL_SHARE,
        "the first hand with no spear ({first_bare_hand}) adds a fraction of what the last armed \
         hand did ({last_armed_hand}): a beater, not a hunter"
    );
    assert_eq!(
        reply.weapon_item_id, SPEARS,
        "the sheet has to NAME what the rest of the band is short of, and it may not infer that \
         from the kit's item list"
    );
}

/// **A LEADERLESS BAND DEALS ITS BEATERS TOO** - the staffing paths agree about one quarry. The band
/// is geared with four spears against an aurochs and has no chief, so the leaderless staffing deals
/// it: the four spears are staffed, then bare hands up to the curve's plateau, and the row's
/// staffed useful crew, its `workersNeeded` and the wire's plateau are the one number.
#[test]
fn a_geared_leaderless_band_is_dealt_beaters_up_to_the_curve_plateau() {
    let mut app = world_hunting(AUROCHS, stocked_with_spears(SPEARS_OWNED));
    let band = app
        .world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| id.0 == BAND)
        .map(|(entity, _)| entity)
        .expect("the fixture band is spawned");
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(band)
            .expect("the band keeps its allocation");
        allocation.assignments[0].max_workers = None;
        allocation.assignments[0].workers = 0;
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    app.world
        .run_system_once(core_sim::advance_labor_allocation);
    recapture_snapshot_in_place(&mut app.world);
    let crews = published_hunt_crews(&app);
    assert!(
        crews.plateau > SPEARS_OWNED,
        "PRECONDITION: the curve's plateau lies past the armed hands: {crews:?}"
    );
    assert!(
        crews.workers > SPEARS_OWNED,
        "the bare hands beat for the spears, so more than the {SPEARS_OWNED} armed hands are dealt: {crews:?}"
    );
    assert_eq!(
        crews.workers, crews.plateau,
        "the beaters are dealt up to the curve's plateau, as a chief's band would: {crews:?}"
    );
    assert_eq!(
        crews.useful, crews.needed,
        "the staffed useful crew is the row's workersNeeded: {crews:?}"
    );
}

/// **A FULLY COVERED BAND ARMS EVERY HAND.** The other end of the same axis: with a spear for
/// everybody the armed count is the whole pool, and the plateau is the curve's viable-floor
/// plateau, published as the cap.
#[test]
fn a_band_stocked_for_the_pool_arms_every_hand_that_kills_and_beaters_fill_the_rest() {
    let mut app = world_hunting(AUROCHS, stocked());
    let reply = crew_take_reply(&mut app, default_hunt_kit());
    let curve: Vec<(u32, f32)> = reply
        .per_crew
        .iter()
        .map(|row| (row.workers, row.animals_likely))
        .collect();
    let plateau = plateau_of(&app, &curve);
    assert!(
        plateau > NO_USEFUL_CREW,
        "PRECONDITION: the herd has room for somebody, or the comparison below is empty"
    );
    assert!(
        reply.armed_crew > NO_USEFUL_CREW && reply.armed_crew < plateau && plateau <= POOL,
        "every hand the kit's planned claim would bring a quarry down with ({}) holds a spear, \
         and the plateau ({plateau}) adds its beaters past them within the {POOL}-hand pool: \
         {curve:?}",
        reply.armed_crew
    );
    assert_eq!(
        published_useful_workers(&app),
        plateau,
        "the published cap is the viable-floor plateau of the curve the socket answered: {curve:?}"
    );
    assert_eq!(reply.weapon_item_id, SPEARS);
}

/// **THE KIT CARRIES A WEAPON IT CANNOT USE HERE — and the reply says both.**
///
/// The trap's `attack 20` is bounded to bodies of at most `1.0`, so against a 120 kg aurochs the
/// party falls back to the bare hand's `attack 1` and arms nobody. The **name** is still `traps`:
/// *which item is the weapon* is a fact about the kit, *whether it reaches this quarry* is a fact
/// about the party, and folding the two into one field would leave a trapping party with no name
/// for the gear it is holding.
#[test]
fn the_trapping_kit_names_its_weapon_and_still_arms_nobody() {
    let mut app = world_hunting(AUROCHS, stocked());
    let reply = crew_take_reply(&mut app, TRAPPING_KIT.to_string());
    assert_eq!(
        reply.armed_crew, NO_USEFUL_CREW,
        "a mass-bounded weapon is no weapon against a {} kg body, at any head count",
        AUROCHS_STATS.body_mass
    );
    assert_eq!(
        reply.weapon_item_id, TRAPS,
        "the kit carries a weapon — it simply cannot use it on this animal"
    );
}

/// **A BARE BAND ARMS NOBODY, AND HAS NOTHING TO NAME.** Bare hands are `attack 1` against
/// `defense 6`, so the count is zero for the same reason the whole curve is
/// ([`a_crew_that_cannot_hurt_the_quarry_is_capped_at_nothing`]) — and with no live spears in the
/// ledger nothing in the kit supplies the attack, so the name is empty rather than a weapon the
/// band does not own.
#[test]
fn a_bare_band_arms_nobody_and_names_no_weapon() {
    let mut app = world_hunting(AUROCHS, bare());
    let reply = crew_take_reply(&mut app, default_hunt_kit());
    assert_eq!(
        reply.armed_crew, NO_USEFUL_CREW,
        "an empty ledger arms nobody, whatever the kit says it uses"
    );
    assert_eq!(
        reply.weapon_item_id, NO_WEAPON_NAMED,
        "a kit whose weapon the band no longer holds names nothing"
    );
}

/// **A PEN ARMS EVERY HAND, BECAUSE A SLAUGHTER HAS NO GATE — and the same hands out on the range
/// arm nobody.**
///
/// [`core_sim::hunt_armed_crew`] answers `max_workers` outright when `fauna::herd_fight_stage`
/// answers `None`, which is what a corralled herd does: there is no attack-vs-defense gate behind a
/// fence for a weapon to clear, so a penned row's armed count is never a story about spears. That
/// early return is the premise the client's `useful == armed_crew` gate rests on, and it is
/// restated on [`sim_runtime::commands::HuntCrewTakeReply::armed_crew`] — which is why it is worth
/// an assertion on this side of the wire rather than four prose copies.
///
/// # ⛔ THE PAIR IS THE TEST, and each arm catches its own sabotage
///
/// One band, one species, one kit, one crew pool: **the fence is the only thing that differs**, so
/// the two answers differing is attributable to it and to nothing else.
///
/// 1. **The penned arm** catches deleting that early return. Without it a bare-handed keeper is
///    `attack 1` against the aurochs' `defense 6`, and a player standing at a room-bound pen whose
///    keepers are collecting fine would be told *"the rest have no spears"*.
/// 2. **The wild arm** catches the opposite sabotage — a `hunt_armed_crew` that answers
///    `max_workers` unconditionally — and it is what makes the penned arm say anything at all: a
///    pen arming everybody is only a claim about the fence if the same hands are gated without one.
///
/// Both counts are stated against the pool the reply was **asked** at ([`POOL`], the query's own
/// `max_workers`) rather than a literal, so a fixture that resized its band could not turn a full
/// count into a coincidence.
#[test]
fn a_pen_arms_every_hand_because_a_slaughter_has_no_gate() {
    let mut pen = world_keeping_a_pen(AUROCHS, bare());
    assert_eq!(
        crew_take_reply(&mut pen, default_hunt_kit()).armed_crew,
        POOL,
        "a pen is slaughtered rather than fought, so every hand in the asked pool of {POOL} is \
         armed for the job — bare hands included"
    );

    let mut range = world_hunting(AUROCHS, bare());
    assert_eq!(
        crew_take_reply(&mut range, default_hunt_kit()).armed_crew,
        NO_USEFUL_CREW,
        "…and the SAME bare hands on the SAME aurochs OUT ON THE RANGE arm nobody — `attack 1` \
         against `defense 6` lands exactly nothing, at any head count"
    );
}

// =============================================================================================
// THE STAFFED CREW IS SIZED ON A RATE, NOT ON A WHOLE ANIMAL IN ONE TURN
// =============================================================================================

/// The live case that exposed it: a Wild Aurochs herd at 41% of its carrying capacity, on a 0.38
/// floor, a stalking band fielding the `big_game` kit.
const LIVE_STOCK: f32 = 745.7;
const LIVE_CAPACITY: f32 = 1810.0;
const LIVE_FLOOR: f32 = 0.38;
/// The crew the staffing named for that row when it sized a WHOLE animal down in one turn.
const WHOLE_ANIMAL_CREW: u32 = 11;
/// Turns the drive runs for.
const DRIVE_TURNS: usize = 20;

/// The crews off the ENCODED hunt row.
#[derive(Debug)]
struct HuntCrews {
    hold: u32,
    reach: u32,
    useful: u32,
    needed: u32,
    plateau: u32,
    workers: u32,
    food: f32,
}

fn published_hunt_crews(app: &App) -> HuntCrews {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|assignment| assignment.kind().unwrap_or_default() == "hunt")
        .expect("the fixture band's hunt row is on the wire");
    HuntCrews {
        hold: row.holdCrew(),
        reach: row.reachCrew(),
        useful: row.usefulCrew(),
        needed: row.workersNeeded(),
        plateau: row.huntUsefulWorkers(),
        workers: row.workers(),
        food: row.actualYield(),
    }
}

/// **A HUNT ROW'S STAFFED CREW IS THE CREW THE TAKE NEEDS, NOT THE CREW THAT FELLS A WHOLE ANIMAL IN
/// ONE TURN.** The fight banks across turns and the reach is fractional, so a herd whose regrowth is
/// a third of an animal a turn wants the hands that average a third of an animal a turn. The live
/// row named eleven; the staffing, `workersNeeded` and the curve's plateau answer one question.
#[test]
fn a_herds_regrowth_staffs_the_hands_that_average_it_not_a_whole_animal_a_turn() {
    let mut app = world_hunting_at(AUROCHS, stocked(), LIVE_STOCK, LIVE_CAPACITY, LIVE_FLOOR);
    let band = app
        .world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| id.0 == BAND)
        .map(|(entity, _)| entity)
        .expect("the fixture band is spawned");
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(band)
            .expect("the band keeps its allocation");
        allocation.assignments[0].max_workers = None;
        allocation.assignments[0].workers = 0;
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    recapture_snapshot_in_place(&mut app.world);

    let crews = published_hunt_crews(&app);
    assert!(
        crews.hold > 0 && crews.workers > 0,
        "liveness: the herd has room and the band has hands, so somebody is staffed"
    );
    assert!(
        crews.hold < WHOLE_ANIMAL_CREW && crews.useful < WHOLE_ANIMAL_CREW,
        "the hold ({}) and useful ({}) crews are a rate's worth of hands, well under the \
         {WHOLE_ANIMAL_CREW} a whole animal in one turn asked for",
        crews.hold,
        crews.useful
    );
    assert!(
        crews.hold <= crews.reach && crews.reach <= crews.useful,
        "{} <= {} <= {}",
        crews.hold,
        crews.reach,
        crews.useful
    );
    assert_eq!(
        crews.useful, crews.plateau,
        "…and the curve's plateau is the crew past which the take stops rising"
    );

    // Drive the real turn path with the staffed crew: it must hold the herd at its floor.
    let floor_stock = LIVE_FLOOR * LIVE_CAPACITY;
    let body = app
        .world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the fixture herd is in the registry")
        .body_mass;
    let mut food = 0.0_f32;
    let mut regrown = 0.0_f32;
    let mut taken = 0.0_f32;
    let mut lowest = f32::MAX;
    let mut highest = f32::MIN;
    let stock_of = |app: &App| {
        app.world
            .resource::<HerdRegistry>()
            .find(HERD_ID)
            .expect("the herd stays")
            .biomass
    };
    for _ in 0..DRIVE_TURNS {
        // A turn in stage order: Logistics regrows the herd, then Population staffs and takes.
        let before = stock_of(&app);
        {
            let fauna = app.world.resource::<FaunaConfigHandle>().get();
            let mut registry = app.world.resource_mut::<HerdRegistry>();
            for herd in registry.herds.iter_mut() {
                core_sim::regrow_biomass(herd, &fauna);
            }
        }
        let regrew_to = stock_of(&app);
        app.world
            .run_system_once(core_sim::advance_labor_allocation);
        recapture_snapshot_in_place(&mut app.world);
        let row = published_hunt_crews(&app);
        assert_eq!(
            row.useful, row.needed,
            "the staffing's useful crew and the row's workersNeeded are one function of one room"
        );
        assert!(
            row.hold <= row.useful && row.hold < WHOLE_ANIMAL_CREW,
            "the hold crew ({}) is a rate's worth of hands every turn",
            row.hold
        );
        food += row.food;
        let stock = stock_of(&app);
        regrown += regrew_to - before;
        taken += regrew_to - stock;
        lowest = lowest.min(stock);
        highest = highest.max(stock);
    }
    assert!(food > 0.0, "liveness: the crew brought animals down");
    assert!(
        (taken - regrown).abs() <= 2.0 * body,
        "the crew takes what the herd regrows, to within a couple of animals over {DRIVE_TURNS} \
         turns (the model's lumpiness): took {taken}, regrew {regrown}"
    );
    assert!(
        lowest >= floor_stock - body,
        "the herd never falls more than one animal under its floor: {lowest} vs {floor_stock}"
    );
    assert!(
        highest <= floor_stock + 2.0 * body,
        "the staffed crew keeps up with the regrowth - the herd does not pile up above its floor: \
         {highest} vs {floor_stock}"
    );
}
