//! **`sim_ai help-digest`** — the situation report for the help-bot experiment (#1107, phase 2).
//! Experiment tooling: on no decision path.
//!
//! Replays a recorded seat ([`crate::import_record::replay_record`], each tick's FIRST frame, as
//! `llm-digest` does) and writes, per tick, a plain-text report of **what the player sees about
//! their own people**, in the game's player-facing words. A small local model reads it beside the
//! manual to answer "why is my band starving?". It differs from `llm-digest`'s report, which is
//! written for the AI's own planning.
//!
//! Every figure is a field the seat's (fog-redacted) snapshot publishes, read the way the client's
//! band panel reads it. A line whose data is absent is left out, never printed as a zero or as
//! "unknown", and no game quantity is computed here that the snapshot does not hold.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::PathBuf;

use clap::Parser;
use serde::Serialize;
use tracing::info;

use crate::geometry::Tile;
use crate::import_record::{replay_record, TickPoint};
use crate::instruments::scoreboard::{
    detail_token, ScoreRow, DEATH_CAUSES, DEATH_CAUSE_AGE, DEATH_CAUSE_COLD, DEATH_CAUSE_HEAT,
    DEATH_CAUSE_HUNGER, EVENT_TICK_LAG, NOT_FOOD_LIMITED_TURNS,
};
use crate::llm_digest::{io_at, parse_ticks, DigestError, DIGESTS_DIR, INDEX_FILE, TICKS_AUTO};
use crate::orchestrator::llm::{round1, signed1};
use crate::rungs::{ANIMAL_PASTORAL, ANIMAL_PEN};
use crate::specialists::food::{ROLE_FORAGE, ROLE_HUNT};
use crate::specialists::land::ROLE_SCOUT;
use crate::specialists::{ROLE_EXTRACT, ROLE_ROADWORK};
use crate::view::{band_tile, SeatView};
use sim_runtime::{
    ChiefProposalState, HerdTelemetryState, LaborAssignmentState, PopulationCohortState,
    FIXED_POINT_SCALE, FOOD_CARGO_KEY,
};

/// `--ticks auto` starts here (the opening, once the first frames have settled) ...
const AUTO_FIRST_TICK: u64 = 2;
/// ... and takes every this-many-th tick after it, plus the last tick of the record.
const AUTO_TICK_STEP: u64 = 5;
/// Below this a food flow reads as zero at the report's one decimal place.
const ZERO_FLOW: f32 = 0.05;
/// The band leader kinds the snapshot publishes (`PopulationCohortState::leader_kind`).
const LEADER_NONE: u8 = 0;
const LEADER_CHIEF: u8 = 1;
const LEADER_COUNCIL: u8 = 2;
/// `SightedArmyState::kind` of a recon party (the other kind is `"army"`).
const SIGHTED_SCOUTS: &str = "scouts";
const SIGHTED_HEADQUARTERS: &str = "headquarters";
/// The crew rows that keep a tile-kind / band-kind improvement (`core_sim` `TILE_ROLE_KEY` /
/// `BAND_ROLE_KEY`).
const ROLE_TILE: &str = "tile";
const ROLE_BAND: &str = "band";
/// The labor kind of a band-wide warrior crew (`LaborAssignmentState::kind`).
const ROLE_WARRIOR: &str = "warrior";
/// Morale and discontent are published fixed-point; the client shows them as whole percents.
const PERCENT: f32 = 100.0;

#[derive(Parser, Debug)]
#[command(
    name = "sim_ai help-digest",
    about = "Write player-facing situation reports from a recorded game, for the help-bot experiment."
)]
pub struct HelpDigestArgs {
    /// The server's record directory (`SIM_RECORD_DIR`).
    #[arg(long)]
    pub record: PathBuf,
    /// The seat to report on.
    #[arg(long)]
    pub seat: u32,
    /// Ticks, comma separated, or `auto` (every 5th tick from tick 2, plus the last).
    #[arg(long, default_value = TICKS_AUTO)]
    pub ticks: String,
    /// The directory to write.
    #[arg(long)]
    pub out: PathBuf,
}

/// The wire token of the Civic bank, whose line the report writes separately.
const CIVIC_KIND: &str = "civic";

#[derive(Debug, Serialize)]
struct IndexRow {
    tick: u64,
    file: String,
    bands: Vec<u64>,
}

fn fixed(raw: i64) -> f32 {
    raw as f32 / FIXED_POINT_SCALE as f32
}

fn percent(raw: i64) -> String {
    format!("{:.0}%", fixed(raw) * PERCENT)
}

/// "1 band" / "3 bands".
fn counted(n: usize, one: &str, many: &str) -> String {
    format!("{n} {}", if n == 1 { one } else { many })
}

/// A Building line's crew: ", 3 builders" / ", 1 builder", or ", no builders this turn".
fn builders_words(staffed: usize) -> String {
    if staffed == 0 {
        ", no builders this turn".to_owned()
    } else {
        format!(", {}", counted(staffed, "builder", "builders"))
    }
}

/// The band's name as the player sees it: the published name, else the client's `Band #<id>`.
fn band_name(band: &PopulationCohortState) -> String {
    if band.name.is_empty() {
        format!("Band {}", band.band_id)
    } else {
        band.name.clone()
    }
}

/// The herd's name as the player reads it: its label, without the trailing ` (<herd id>)` the
/// label carries for the client's own disambiguation, else the species.
fn herd_name(herd: &HerdTelemetryState) -> &str {
    if herd.label.is_empty() {
        return &herd.species;
    }
    herd.label
        .strip_suffix(&format!(" ({})", herd.id))
        .unwrap_or(&herd.label)
}

/// How the player's own herd is kept: penned (enclosed rung), tamed (pastoral rung), else wild.
fn herd_keeping(herd: &HerdTelemetryState) -> &'static str {
    if herd.quote(ANIMAL_PEN).reached {
        "penned"
    } else if herd.quote(ANIMAL_PASTORAL).reached {
        "tamed"
    } else {
        "wild"
    }
}

/// Whole animals a herd's biomass stands for, as the client's `SourceForecast.animal_count`
/// states them (at least one while anything stands); `None` when the species has no body mass.
fn head_count(herd: &HerdTelemetryState) -> Option<u32> {
    (herd.body_mass > 0.0 && herd.biomass > 0.0)
        .then(|| ((herd.biomass / herd.body_mass).round() as u32).max(1))
}

fn faction_lines(view: &SeatView, seat: u32, row: &ScoreRow) -> Vec<String> {
    let snapshot = &view.snapshot;
    let own: Vec<&PopulationCohortState> = view.own_bands(seat).collect();
    let mut lines = vec![format!("FACTION: turn {}", view.tick())];
    let tribes: BTreeSet<&str> = own
        .iter()
        .filter(|band| band.tribe_id != 0)
        .map(|band| band.tribe_name.as_str())
        .collect();
    let cities: BTreeSet<&str> = own
        .iter()
        .filter(|band| band.city_id != 0)
        .map(|band| band.city_name.as_str())
        .collect();
    let mut holds = vec![counted(own.len(), "band", "bands")];
    if !tribes.is_empty() {
        holds.push(format!(
            "{} ({})",
            counted(tribes.len(), "tribe", "tribes"),
            tribes.iter().copied().collect::<Vec<_>>().join(", ")
        ));
    }
    if !cities.is_empty() {
        holds.push(format!(
            "{} ({})",
            counted(cities.len(), "city", "cities"),
            cities.iter().copied().collect::<Vec<_>>().join(", ")
        ));
    }
    lines.push(format!("Your people hold {}.", holds.join(", ")));
    if let Some(row) = snapshot.sedentarization.iter().find(|r| r.faction == seat) {
        lines.push(format!("Pull to settle: {} of 100.", round1(row.score)));
    }
    if let Some(row) = snapshot.mobility.iter().find(|r| r.faction == seat) {
        lines.push(format!("Mobility: {} of 100.", round1(row.score)));
    }
    let name_of = |faction: u32| {
        snapshot
            .faction_names
            .iter()
            .find(|n| n.faction == faction)
            .map_or_else(|| format!("People {faction}"), |n| n.name.clone())
    };
    let seen: BTreeSet<u32> = snapshot
        .populations
        .iter()
        .map(|cohort| cohort.faction)
        .filter(|faction| *faction != seat)
        .collect();
    if !seen.is_empty() {
        lines.push(format!(
            "Other peoples whose bands you can see: {}.",
            seen.iter()
                .map(|f| name_of(*f))
                .collect::<Vec<_>>()
                .join(", ")
        ));
    }
    for treaty in &snapshot.treaties {
        let mut terms = Vec::new();
        if treaty.terms.road_rights {
            terms.push("road rights");
        }
        if treaty.terms.hospitality {
            terms.push("hospitality");
        }
        lines.push(format!(
            "Treaty with {}{}.",
            name_of(treaty.other_faction),
            if terms.is_empty() {
                String::new()
            } else {
                format!(": {}", terms.join(", "))
            }
        ));
    }
    for army in snapshot.sighted_armies.iter().filter(|a| a.faction != seat) {
        let people = if army.people_name.is_empty() {
            name_of(army.faction)
        } else {
            army.people_name.clone()
        };
        let mut line = format!(
            "{} sighted: {people} {} ({} to {} people) at {},{}",
            if army.kind == SIGHTED_SCOUTS {
                "Scouts"
            } else if army.kind == SIGHTED_HEADQUARTERS {
                "Headquarters"
            } else {
                "Army"
            },
            army.unit_name,
            army.size_low,
            army.size_high,
            army.x,
            army.y
        );
        if !army.in_sight {
            line.push_str(", last seen there");
        }
        if !army.toward_band_name.is_empty() {
            line.push_str(&format!(
                ", closing on {} ({} away, {} to reach it)",
                army.toward_band_name,
                counted(army.hexes_away as usize, "tile", "tiles"),
                counted(army.turns_to_reach as usize, "turn", "turns"),
            ));
        }
        lines.push(format!("{line}."));
    }
    let deaths: Vec<String> = DEATH_CAUSES
        .iter()
        .filter_map(|cause| {
            row.deaths_by_cause
                .get(*cause)
                .filter(|n| **n > 0)
                .map(|n| format!("{n} from {cause}"))
        })
        .collect();
    if !deaths.is_empty() {
        lines.push(format!("Deaths last turn: {}.", deaths.join(", ")));
    }
    lines
}

fn work_line(view: &SeatView, band: &PopulationCohortState, job: &LaborAssignmentState) -> String {
    let snapshot = &view.snapshot;
    let at = format!("{},{}", job.target_x, job.target_y);
    let herd = || {
        snapshot
            .herds
            .iter()
            .find(|herd| herd.id == job.fauna_id)
            .map_or_else(|| job.fauna_id.clone(), |herd| herd_name(herd).to_owned())
    };
    let what = match job.kind.as_str() {
        ROLE_HUNT => format!("Hunting {}", herd()),
        ROLE_FORAGE if job.species.is_empty() => format!("Foraging at {at}"),
        ROLE_FORAGE => format!("Foraging {} at {at}", job.species),
        ROLE_EXTRACT => {
            let material = snapshot
                .deposits
                .iter()
                .find(|d| d.tile_x == job.target_x && d.tile_y == job.target_y)
                .map(|d| capitalized(&d.material));
            format!("{} at {at}", material.as_deref().unwrap_or("Extraction"))
        }
        ROLE_ROADWORK => "Road work".to_owned(),
        ROLE_SCOUT => "Scouting".to_owned(),
        ROLE_WARRIOR => "Warriors".to_owned(),
        ROLE_TILE => {
            let kept = snapshot
                .tile_improvements
                .iter()
                .find(|t| t.tile_x == job.target_x && t.tile_y == job.target_y)
                .map(|t| rung_label(view, &t.current_rung));
            format!("Keeping {} at {at}", kept.as_deref().unwrap_or("a work"))
        }
        ROLE_BAND => {
            let kept: Vec<String> = band
                .band_improvements
                .iter()
                .filter(|i| !i.current_rung.is_empty())
                .map(|i| rung_label(view, &i.current_rung))
                .collect();
            if kept.is_empty() {
                "Keeping the camp's works".to_owned()
            } else {
                format!("Keeping {}", kept.join(", "))
            }
        }
        other => capitalized(other),
    };
    let mut line = format!("  Work: {what}: crew {}", job.workers);
    if job.workers_needed > 0 {
        line.push_str(&format!(" of {}", job.workers_needed));
    }
    if matches!(job.kind.as_str(), ROLE_HUNT | ROLE_FORAGE) {
        line.push_str(&format!(", brings in {}/turn", round1(job.realized_yield)));
        if job.overdraws {
            line.push_str(" (taking more than the source regrows)");
        }
    }
    line.push('.');
    line
}

fn band_lines(
    view: &SeatView,
    band: &PopulationCohortState,
    previous_size: Option<u32>,
) -> Vec<String> {
    let snapshot = &view.snapshot;
    let tile = band_tile(band);
    let grid = view.grid();
    let mut lines = Vec::new();

    let mut head = format!("BAND: {} at {},{}", band_name(band), tile.x, tile.y);
    if !band.settlement_stage.label.is_empty() {
        head.push_str(&format!(", {}", band.settlement_stage.label));
    }
    if band.is_traveling {
        head.push_str(", on the move");
    }
    lines.push(format!("{head}."));

    // People.
    lines.push(format!(
        "  People: {} children, {} working age, {} elders; {} in all.",
        band.children_count, band.working_age, band.elders_count, band.size
    ));
    lines.push(format!("  Idle workers: {}.", band.idle_workers));
    let mut hurt = Vec::new();
    if band.wounded > 0 {
        hurt.push(format!("{} wounded", band.wounded));
    }
    if band.unfit_to_fight > 0 {
        hurt.push(format!("{} unfit to fight", band.unfit_to_fight));
    }
    if band.unable_to_work > 0 {
        hurt.push(format!("{} unable to work", band.unable_to_work));
    }
    if !hurt.is_empty() {
        lines.push(format!("  Hurt: {}.", hurt.join(", ")));
    }
    if band.militia > 0 {
        lines.push(format!("  Militia: {}.", band.militia));
    }
    if band.levied_soldiers > 0 {
        lines.push(format!(
            "  Soldiers levied from this band: {}.",
            band.levied_soldiers
        ));
    }

    // Food.
    let stock: f32 = band
        .stores
        .iter()
        .filter(|store| store.item == FOOD_CARGO_KEY)
        .map(|store| fixed(store.quantity))
        .sum();
    // The figures the client's band Food row and its breakdown print: income is the steady
    // (`realized_yield`) average of the forage and hunt crews, net takes off what rotted, what was
    // miscounted and what a long move left behind, and the runway is the sim's `turns_of_food`.
    let income: f32 = band
        .labor_assignments
        .iter()
        .filter(|job| matches!(job.kind.as_str(), ROLE_FORAGE | ROLE_HUNT))
        .map(|job| job.realized_yield)
        .sum();
    let losses = [
        ("rots", band.food_spoiled),
        ("lost to miscounting", band.food_miscounted),
        ("left behind on the move", band.food_left_behind),
    ];
    let net = income - band.food_need - losses.iter().map(|(_, lost)| lost).sum::<f32>();
    let mut food = format!(
        "  Food: {} in store; income {}/turn, need {}/turn",
        round1(stock),
        round1(tidy(income)),
        round1(band.food_need),
    );
    for (what, lost) in losses.iter().filter(|(_, lost)| *lost > 0.0) {
        food.push_str(&format!(", {} {what}/turn", round1(*lost)));
    }
    lines.push(format!(
        "{food}; net {}/turn; runway {}.",
        signed1(tidy(net)),
        runway_words(band.turns_of_food)
    ));
    if band.food_shortfall > 0.0 {
        lines.push(format!(
            "  Went hungry last turn by {} food.",
            round1(band.food_shortfall)
        ));
    }
    if tidy(band.fodder_need) > 0.0 {
        let runway = runway_words(band.turns_of_fodder);
        lines.push(format!(
            "  Fodder for herds: {} in store, need {}/turn; runway {runway}.",
            round1(band.fodder_store),
            round1(band.fodder_need)
        ));
    }

    // Work.
    for job in &band.labor_assignments {
        lines.push(work_line(view, band, job));
    }
    if !band
        .labor_assignments
        .iter()
        .any(|job| matches!(job.kind.as_str(), ROLE_FORAGE | ROLE_HUNT))
    {
        lines.push("  Food work: none (no one is foraging or hunting).".to_owned());
    }
    for improvement in band
        .band_improvements
        .iter()
        .filter(|i| !i.build_destination_rung.is_empty())
    {
        let mut line = format!(
            "  Building {}: {} done",
            rung_words(view, &improvement.build_destination_rung),
            percent_of(improvement.build_fraction)
        );
        if improvement.build_turns_remaining >= 0 {
            line.push_str(&format!(
                ", {} left",
                counted(improvement.build_turns_remaining as usize, "turn", "turns")
            ));
        }
        line.push_str(&builders_words(improvement.builders_staffed as usize));
        if !improvement.build_blocked_reason.is_empty() {
            line.push_str(&format!(" -- stuck: {}", improvement.build_blocked_reason));
        }
        lines.push(format!("{line}."));
    }
    for patch in snapshot
        .forage_patches
        .iter()
        .filter(|p| p.builder_band == band.band_id && !p.build_destination_rung.is_empty())
    {
        let quote = patch.quote(&patch.build_destination_rung);
        let mut line = format!(
            "  Building {} at {},{}: {} done",
            rung_words(view, &patch.build_destination_rung),
            patch.x,
            patch.y,
            percent_of(quote.progress)
        );
        if patch.build_turns_remaining >= 0 {
            line.push_str(&format!(
                ", {} left",
                counted(patch.build_turns_remaining as usize, "turn", "turns")
            ));
        }
        line.push_str(&builders_words(patch.builders_staffed as usize));
        if !patch.build_blocked_reason.is_empty() {
            line.push_str(&format!(" -- stuck: {}", patch.build_blocked_reason));
        }
        lines.push(format!("{line}."));
    }

    // Herds and predators in reach.
    let reach = band.work_range;
    let predator_reach = reach.max(band.watched_radius);
    for herd in &snapshot.herds {
        let distance = grid.distance(tile, Tile::new(herd.x, herd.y));
        let predator = herd.prey_sense_radius > 0;
        if distance > if predator { predator_reach } else { reach } {
            continue;
        }
        let count = head_count(herd).map_or_else(
            || format!("{} biomass", round1(herd.biomass)),
            |n| format!("{n} animals"),
        );
        if predator {
            lines.push(format!(
                "  Predators near: {} ({count}), {} away.",
                herd_name(herd),
                counted(distance as usize, "tile", "tiles")
            ));
        } else {
            lines.push(format!(
                "  Herd near: {} ({count}, {}), {} away.",
                herd_name(herd),
                herd_keeping(herd),
                counted(distance as usize, "tile", "tiles")
            ));
        }
    }
    if band.packs_in_sight > 0 {
        lines.push(format!(
            "  Predator packs in sight: {}{}.",
            band.packs_in_sight,
            if band.pack_closing {
                "; one has set off for this camp"
            } else {
                ""
            }
        ));
    }

    // Leader.
    match band.leader_kind {
        LEADER_CHIEF => lines.push(format!("  Leader: chief {}.", band.leader_name)),
        LEADER_COUNCIL => lines.push(format!(
            "  Leader: council of elders, speaker {}.",
            band.leader_name
        )),
        _ => {
            debug_assert_eq!(LEADER_NONE, 0);
            if band.leadership_threshold > 0.0 {
                lines.push(format!(
                    "  Leader: none yet; leadership practice {} of {}.",
                    round1(band.leadership_practice),
                    round1(band.leadership_threshold)
                ));
            }
        }
    }

    // The other kinds of leader the band is banking toward, leader or not. Civic is above.
    for bank in &band.leader_banks {
        if bank.specialty != CIVIC_KIND && bank.practice > 0.0 {
            lines.push(format!(
                "  {}: {} practice {} of {}.",
                bank.specialty_word,
                bank.specialty,
                round1(bank.practice),
                round1(bank.threshold)
            ));
        }
    }

    // Morale.
    lines.push(format!(
        "  Morale: {}{}.",
        percent(band.morale),
        match band.morale_delta {
            d if d < 0 => ", falling",
            d if d > 0 => ", rising",
            _ => "",
        }
    ));
    if band.discontent_fraction > 0 {
        lines.push(format!(
            "  Discontent: {} of the band.",
            percent(band.discontent_fraction)
        ));
    }
    if band.output_multiplier != 0 && band.output_multiplier != FIXED_POINT_SCALE {
        lines.push(format!(
            "  Work output: {} of normal.",
            percent(band.output_multiplier)
        ));
    }
    let climate = (fixed(band.morale_climate) * PERCENT).round();
    if climate != 0.0 {
        lines.push(format!("  Climate effect on morale: {climate:+.0}%."));
    }

    // Weapons.
    if band.militia_short > 0.0 {
        lines.push(format!(
            "  Weapons short: {} called up have no weapon to take, so would stay out of a fight.",
            counted(whole(band.militia_short) as usize, "worker", "workers")
        ));
    }
    // `armedShort` is bare-handed soldiers plus the unarmed militia above, and only the soldiers
    // fight: a worker with no weapon does not muster (`battle/muster.rs`).
    let bare_soldiers = whole(band.armed_short - band.militia_short);
    if bare_soldiers > 0 {
        lines.push(format!(
            "  Soldiers who would fight bare-handed: {bare_soldiers}."
        ));
    }
    let needs = needs_you(
        band,
        previous_size,
        &TurnLosses::of(view, band),
        view.tick(),
    );
    if !needs.is_empty() {
        lines.push("  Needs you:".to_owned());
        lines.extend(needs.into_iter().map(|row| format!("    - {row}")));
    }
    lines
}

// ---- "Needs you": the rows the turn orb lists for a band -------------------------------------------
//
// **These restate client logic for this experiment tool** (`AttentionController.gd`,
// `hud_attention_vocab.gd`, `BandFoodStatus.gd`); the GDScript is the authority and a change there
// has to be copied here. Rows the sim publishes (the chief's proposals) are printed with the sim's
// own sentence verbatim; rows the client derives are mirrored rule for rule, under the client's
// own words and thresholds.

/// `BandFoodStatus.DEFAULT_CRITICAL_TURNS` (`band_status_config.json` `food_turns.critical`): a
/// runway under this many turns is starving.
const FOOD_CRITICAL_TURNS: f32 = 5.0;
/// `SourceForecast.FOOD_FLOW_MIN`: a shortfall this size or more is a shortfall the display states.
const FOOD_FLOW_MIN: f32 = 0.001;
/// `SourceForecast.YIELD_DECIMALS`: the orb prints a shortfall to this many places.
const SHORTFALL_DECIMALS: usize = 2;
/// `HudAttentionVocab.PROPOSAL_TRIGGER_*`: what raised a chief's proposal.
const TRIGGER_FOOD_FALLING: &str = "food_falling";
const TRIGGER_LOW_YIELD: &str = "low_yield";
const TRIGGER_SPOILING: &str = "spoiling";
const TRIGGER_LAND_SHORTFALL: &str = "land_shortfall";
/// `HudAttentionVocab.DECLINE_REASON_*`. A reason is a CAUSE: the row is raised only when one holds.
const DECLINE_PEOPLE_LEAVING: &str = "people leaving";
const DECLINE_LETHAL_COLD: &str = "lethal cold";
const DECLINE_LETHAL_HEAT: &str = "lethal heat";
const DECLINE_HUNGER: &str = "died of hunger";
/// `DECLINE_REASON_KILLED_HUNTING_FORMAT`, with the species lower-cased as the client does.
const DECLINE_KILLED_HUNTING_PREFIX: &str = "killed hunting ";
/// `DECLINE_REASON_BATTLE_FORMAT`, less the turn stamp: `7 of Rushford's people fell`.
const DECLINE_BATTLE_SUFFIX: &str = "people fell";
/// The command-event kinds the losing-population row reads (`AttentionController.EVENT_KIND_*`).
const EVENT_KIND_DIED: &str = "died";
const EVENT_KIND_HUNT_DANGER: &str = "hunt_danger";
/// The detail tokens those events carry.
const EVENT_TOKEN_CAUSE: &str = "cause";
/// `hunt_danger` ends `species=<name>`; the name has spaces, so it is the trailing remainder.
const EVENT_SPECIES_MARKER: &str = "species=";

/// What the turn just resolved did to one band's people, read off the frame's command events
/// (`AttentionController.ingest_command_events`): only rows stamped with the turn that resolved
/// count, since a full frame carries the whole retained ring.
#[derive(Default)]
struct TurnLosses {
    /// Non-age deaths by cause token.
    deaths: BTreeSet<String>,
    /// The species a hunt killed this band's hunters on.
    hunted: Option<String>,
}

impl TurnLosses {
    fn of(view: &SeatView, band: &PopulationCohortState) -> Self {
        let tick = view.tick();
        let mut losses = Self::default();
        for event in
            view.snapshot.command_events.iter().filter(|event| {
                event.tick + EVENT_TICK_LAG == tick && event.faction == band.faction
            })
        {
            let detail = event.detail.as_deref().unwrap_or_default();
            match event.kind.as_str() {
                EVENT_KIND_DIED if event.band == band.band_id => {
                    if let Some(cause) = detail_token(detail, EVENT_TOKEN_CAUSE) {
                        if cause != DEATH_CAUSE_AGE {
                            losses.deaths.insert(cause.to_owned());
                        }
                    }
                }
                // A hunt_danger row names its band as `died` does; one with none counts for nobody.
                EVENT_KIND_HUNT_DANGER if event.band == band.band_id => {
                    if let Some((_, species)) = detail.split_once(EVENT_SPECIES_MARKER) {
                        losses.hunted = Some(species.trim().to_lowercase());
                    }
                }
                _ => {}
            }
        }
        losses
    }
}

fn severity_tag(critical: bool) -> &'static str {
    if critical {
        "critical"
    } else {
        "warn"
    }
}

/// `BandFoodStatus.is_critical`: limited (below the not-limited sentinel) and under the line.
fn runway_is_critical(turns: f32) -> bool {
    (0.0..NOT_FOOD_LIMITED_TURNS).contains(&turns) && turns < FOOD_CRITICAL_TURNS
}

/// `AttentionController._decline_reason`, less the held-battle-panel test (a client-only fact).
/// The reason is the sim's own account of the turn: the first of a fight of the turn just resolved,
/// cold, heat, hunger (skipped where a starving row already stands), hunters killed, people
/// leaving. A break-away names the band that left, not one that shrank, so it is no cause here. Old age, people sent out, a split and morale alone are not
/// causes, so a shrink with none of them is `None` and raises no row.
fn decline_reason(
    band: &PopulationCohortState,
    losses: &TurnLosses,
    tick: u64,
    starving_row: bool,
) -> Option<String> {
    let fresh_battle = band.has_last_battle
        && band.last_battle_killed > 0
        && u64::from(band.last_battle_turn) + EVENT_TICK_LAG >= tick;
    if fresh_battle {
        return Some(format!(
            "{} of {}'s {DECLINE_BATTLE_SUFFIX}",
            band.last_battle_killed,
            band_name(band)
        ));
    }
    if losses.deaths.contains(DEATH_CAUSE_COLD) {
        return Some(DECLINE_LETHAL_COLD.to_owned());
    }
    if losses.deaths.contains(DEATH_CAUSE_HEAT) {
        return Some(DECLINE_LETHAL_HEAT.to_owned());
    }
    if losses.deaths.contains(DEATH_CAUSE_HUNGER) && !starving_row {
        return Some(DECLINE_HUNGER.to_owned());
    }
    if let Some(species) = &losses.hunted {
        return Some(format!("{DECLINE_KILLED_HUNTING_PREFIX}{species}"));
    }
    if band.last_emigrated > 0 {
        return Some(DECLINE_PEOPLE_LEAVING.to_owned());
    }
    None
}

/// The chief's published rows for the band: `(build offer, land advice)`, as
/// `AttentionController._chief_row_where` reads them.
fn chief_rows(
    band: &PopulationCohortState,
) -> (Option<&ChiefProposalState>, Option<&ChiefProposalState>) {
    let offer = band
        .chief_proposals
        .iter()
        .find(|row| row.trigger != TRIGGER_LAND_SHORTFALL);
    let advice = band
        .chief_proposals
        .iter()
        .find(|row| row.trigger == TRIGGER_LAND_SHORTFALL);
    (offer, advice)
}

/// What the turn orb lists for `band`, one line per row, in the orb's producer order: starving,
/// losing population, then idle workers or the one chief's offer that rides in its place
/// (`food_falling` / `low_yield` / `spoiling`), then the land warning. Producers that need
/// client-only state (pending edits, pens and herds a band keeps, expeditions, tribe and city
/// rows, the command-event rows) are not here.
fn needs_you(
    band: &PopulationCohortState,
    previous_size: Option<u32>,
    losses: &TurnLosses,
    tick: u64,
) -> Vec<String> {
    let name = band_name(band);
    let mut rows = Vec::new();
    let (offer, advice) = chief_rows(band);

    // Producer 1 - starving (`build_band_attention`): a critical runway, or a meal missed.
    let short = band.food_shortfall >= FOOD_FLOW_MIN;
    if runway_is_critical(band.turns_of_food) || short {
        let detail = if short {
            format!(
                "short {:.SHORTFALL_DECIMALS$} food — more hands on food",
                band.food_shortfall
            )
        } else {
            runway_words(band.turns_of_food)
        };
        rows.push(format!(
            "[{}] {name} starving: {detail}",
            severity_tag(true)
        ));
    }
    // Producer 2 - losing population: smaller than the band was a turn ago AND something that turn
    // killed or drove out its people. A shrink with no such cause raises no row.
    let starving_row = short || runway_is_critical(band.turns_of_food);
    if previous_size.is_some_and(|before| band.size < before) {
        if let Some(reason) = decline_reason(band, losses, tick, starving_row) {
            rows.push(format!(
                "[{}] {name} losing population: {reason}",
                severity_tag(false)
            ));
        }
    }
    // Producer 3 - idle workers, else the first of the chief's offers whose trigger matches. The
    // sim's sentence rides under whichever row carries it.
    let sentence = offer.map(|row| format!(" Chief says: \"{}\"", row.text));
    if band.idle_workers > 0 {
        rows.push(format!(
            "[{}] {}: {name}.{}",
            severity_tag(false),
            counted(band.idle_workers as usize, "idle worker", "idle workers"),
            sentence.unwrap_or_default()
        ));
    } else if let Some(row) = offer {
        let (label, detail) = match row.trigger.as_str() {
            TRIGGER_FOOD_FALLING => ("food falling", "Chief proposes a fix"),
            TRIGGER_LOW_YIELD => ("hands wasted", "Chief proposes new ground"),
            TRIGGER_SPOILING => ("food spoiling", "Chief proposes storage"),
            _ => ("", ""),
        };
        if !label.is_empty() {
            rows.push(format!(
                "[{}] {name} {label}: {detail}. Chief says: \"{}\"",
                severity_tag(false),
                row.text
            ));
        }
    }
    // The chief's land warning: the orb composes its two lines from the sim's two counts.
    if let Some(row) = advice {
        rows.push(format!(
            "[{}] {name} land is short: Chief's advice. Our land can't feed us all — it feeds about {} of our {}. Split the band or move camp.",
            severity_tag(false),
            row.feedable,
            row.mouths
        ));
    }
    rows
}

/// A runway as the client's Food row words it (`DetailFormat.food_turns_text`): whole turns,
/// "under 1 turn" below one meal, and a store that is not running down as such.
fn runway_words(turns: f32) -> String {
    if turns >= NOT_FOOD_LIMITED_TURNS {
        "∞ (not running down)".to_owned()
    } else if turns < 1.0 {
        "under 1 turn".to_owned()
    } else {
        counted(turns.round() as usize, "turn", "turns")
    }
}

/// The rung's player-facing label off the frame's own ladder roster ("Tended patch", "Drying
/// rack"), with its verb ("Cultivate") where it has one; the wire key where the roster lacks it.
fn rung_words(view: &SeatView, rung_key: &str) -> String {
    let label = rung_label(view, rung_key);
    match view
        .snapshot
        .ladder_rungs
        .iter()
        .find(|rung| rung.rung_key == rung_key)
        .map(|rung| capitalized(&rung.verb))
    {
        Some(verb) if !verb.is_empty() => format!("{label} ({verb})"),
        _ => label,
    }
}

/// The rung's label alone, off the roster; the wire key where the roster lacks it.
fn rung_label(view: &SeatView, rung_key: &str) -> String {
    view.snapshot
        .ladder_rungs
        .iter()
        .find(|rung| rung.rung_key == rung_key)
        .map_or_else(
            || rung_key.to_owned(),
            |rung| {
                if rung.label.is_empty() {
                    rung.display_name.clone()
                } else {
                    rung.label.clone()
                }
            },
        )
}

fn capitalized(word: &str) -> String {
    let mut chars = word.chars();
    chars
        .next()
        .map(|first| first.to_uppercase().chain(chars).collect())
        .unwrap_or_default()
}

/// A count of people, whole.
fn whole(count: f32) -> u32 {
    count.round() as u32
}

/// A flow that rounds to nothing prints as `0.0`, never `-0.0`.
fn tidy(flow: f32) -> f32 {
    if flow.abs() < ZERO_FLOW {
        0.0
    } else {
        flow
    }
}

fn percent_of(fraction: f32) -> String {
    format!("{:.0}%", fraction * PERCENT)
}

/// One tick's report, and the band ids in it.
fn report(view: &SeatView, seat: u32, previous_sizes: &BTreeMap<u64, u32>) -> (String, Vec<u64>) {
    let row = ScoreRow::from_snapshot(&view.snapshot, seat);
    let mut out = faction_lines(view, seat, &row);
    let mut ids = Vec::new();
    for band in view.own_bands(seat) {
        out.push(String::new());
        out.extend(band_lines(
            view,
            band,
            previous_sizes.get(&band.band_id).copied(),
        ));
        ids.push(band.band_id);
    }
    (out.join("\n") + "\n", ids)
}

/// The ticks `auto` writes: every [`AUTO_TICK_STEP`]th from [`AUTO_FIRST_TICK`], plus the last.
fn auto_ticks(seen: &[u64]) -> Vec<u64> {
    let mut picked: BTreeSet<u64> = seen
        .iter()
        .copied()
        .filter(|tick| {
            *tick >= AUTO_FIRST_TICK && (tick - AUTO_FIRST_TICK).is_multiple_of(AUTO_TICK_STEP)
        })
        .collect();
    picked.extend(seen.last().copied());
    picked.into_iter().collect()
}

pub fn run(args: HelpDigestArgs) -> Result<(), DigestError> {
    let mut reports: BTreeMap<u64, (String, Vec<u64>)> = Default::default();
    // Each band's size on the tick before: the turn orb's "losing population" compares a band with
    // the previous snapshot it saw.
    let mut previous_sizes: BTreeMap<u64, u32> = BTreeMap::new();
    replay_record(&args.record, args.seat, TickPoint::First, |view| {
        reports.insert(view.tick(), report(view, args.seat, &previous_sizes));
        previous_sizes = view
            .own_bands(args.seat)
            .map(|band| (band.band_id, band.size))
            .collect();
    })?;
    if reports.is_empty() {
        return Err(DigestError::NoTicks);
    }
    let selected = if args.ticks == TICKS_AUTO {
        auto_ticks(&reports.keys().copied().collect::<Vec<_>>())
    } else {
        parse_ticks(&args.ticks)?
    };
    let digests = args.out.join(DIGESTS_DIR);
    fs::create_dir_all(&digests).map_err(|e| io_at(&digests, e))?;
    let mut index = Vec::new();
    for tick in selected {
        let Some((text, bands)) = reports.remove(&tick) else {
            tracing::warn!(tick, "the record has no such tick; skipped");
            continue;
        };
        let file = format!("t{tick}.txt");
        let path = digests.join(&file);
        fs::write(&path, text).map_err(|e| io_at(&path, e))?;
        info!(file = %path.display(), "help digest written");
        index.push(IndexRow {
            tick,
            file: format!("{DIGESTS_DIR}/{file}"),
            bands,
        });
    }
    let path = args.out.join(INDEX_FILE);
    fs::write(
        &path,
        serde_json::to_string_pretty(&index).expect("the index serialises") + "\n",
    )
    .map_err(|e| io_at(&path, e))
}

#[cfg(test)]
mod tests {
    use super::*;
    use sim_runtime::{CommandEventState, LeaderBankState};

    #[test]
    fn auto_takes_every_fifth_tick_from_two_and_the_last() {
        let seen: Vec<u64> = (0..=14).collect();
        assert_eq!(auto_ticks(&seen), vec![2, 7, 12, 14]);
        assert_eq!(auto_ticks(&[0, 1, 2]), vec![2]);
        assert!(auto_ticks(&[]).is_empty());
    }

    #[test]
    fn a_report_names_the_band_and_skips_absent_data() {
        let mut view = SeatView {
            snapshot: Default::default(),
            last_acted_tick: None,
        };
        let band = PopulationCohortState {
            band_id: 7,
            faction: 1,
            // `food_income` is the sum of this turn's takes; the client's figure is the steady
            // average on the crews, which is what the report must print.
            food_income: 9.0,
            labor_assignments: vec![LaborAssignmentState {
                kind: ROLE_FORAGE.to_owned(),
                realized_yield: 2.0,
                ..Default::default()
            }],
            food_need: 3.0,
            turns_of_food: NOT_FOOD_LIMITED_TURNS,
            ..Default::default()
        };
        view.snapshot.populations.push(band);
        let (text, ids) = report(&view, 1, &BTreeMap::new());
        assert_eq!(ids, vec![7]);
        assert!(text.contains("BAND: Band 7 at 0,0."), "{text}");
        assert!(
            text.contains(
                "income 2.0/turn, need 3.0/turn; net -1.0/turn; runway ∞ (not running down)"
            ),
            "{text}"
        );
        assert!(!text.contains("Hurt:") && !text.contains("Militia:") && !text.contains("Herd"));
    }

    fn starving_band() -> PopulationCohortState {
        PopulationCohortState {
            band_id: 3,
            name: "Rushford".to_owned(),
            size: 10,
            turns_of_food: NOT_FOOD_LIMITED_TURNS,
            ..Default::default()
        }
    }

    fn event(kind: &str, band: u64, detail: &str) -> CommandEventState {
        CommandEventState {
            tick: LOSS_TICK - 1,
            kind: kind.to_owned(),
            detail: Some(detail.to_owned()),
            band,
            ..Default::default()
        }
    }

    const LOSS_TICK: u64 = 9;

    fn losing_rows(band: &PopulationCohortState, events: Vec<CommandEventState>) -> Vec<String> {
        let mut view = SeatView {
            snapshot: sim_runtime::WorldSnapshot::default(),
            last_acted_tick: None,
        };
        view.snapshot.header.tick = LOSS_TICK;
        view.snapshot.command_events = events;
        let losses = TurnLosses::of(&view, band);
        needs_you(band, Some(band.size + 2), &losses, LOSS_TICK)
    }

    #[test]
    fn needs_you_lists_the_orbs_rows_for_a_band() {
        let band = PopulationCohortState {
            band_id: 3,
            name: "Rushford".to_owned(),
            size: 10,
            idle_workers: 2,
            food_shortfall: 0.4,
            turns_of_food: 3.0,
            chief_proposals: vec![ChiefProposalState {
                text: "Dig a storage pit.".to_owned(),
                trigger: "idle".to_owned(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let hunger = event("died", 3, "band=3 count=1 bracket=working cause=hunger");
        let mut view = SeatView {
            snapshot: sim_runtime::WorldSnapshot::default(),
            last_acted_tick: None,
        };
        view.snapshot.header.tick = LOSS_TICK;
        view.snapshot.command_events = vec![hunger];
        let losses = TurnLosses::of(&view, &band);
        // Hunger is the starving row's own story, so the losing row is not raised for it.
        let rows = needs_you(&band, Some(12), &losses, LOSS_TICK);
        assert_eq!(
            rows,
            vec![
                "[critical] Rushford starving: short 0.40 food — more hands on food".to_owned(),
                "[warn] 2 idle workers: Rushford. Chief says: \"Dig a storage pit.\"".to_owned(),
            ]
        );
        let calm = PopulationCohortState {
            turns_of_food: NOT_FOOD_LIMITED_TURNS,
            ..Default::default()
        };
        assert!(needs_you(&calm, None, &TurnLosses::default(), LOSS_TICK).is_empty());
    }

    #[test]
    fn a_shrink_with_no_cause_raises_no_losing_row() {
        let band = starving_band();
        // Old age, a morale-low band and a death of another band are no cause.
        let events = vec![
            event("died", 3, "band=3 count=1 bracket=elder cause=age"),
            event("died", 4, "band=4 count=1 bracket=working cause=cold"),
        ];
        let low_morale = PopulationCohortState {
            morale: 0,
            ..starving_band()
        };
        assert!(losing_rows(&band, events.clone()).is_empty());
        assert!(losing_rows(&low_morale, events).is_empty());
        // A band that did not shrink raises none whatever the events say.
        let cold = event("died", 3, "band=3 count=1 bracket=working cause=cold");
        let mut view = SeatView {
            snapshot: sim_runtime::WorldSnapshot::default(),
            last_acted_tick: None,
        };
        view.snapshot.header.tick = LOSS_TICK;
        view.snapshot.command_events = vec![cold];
        let losses = TurnLosses::of(&view, &band);
        assert!(needs_you(&band, Some(band.size), &losses, LOSS_TICK).is_empty());
    }

    #[test]
    fn each_cause_raises_the_losing_row_with_its_reason() {
        let band = starving_band();
        let row = |reason: &str| vec![format!("[warn] Rushford losing population: {reason}")];
        assert_eq!(
            losing_rows(
                &band,
                vec![event("died", 3, "band=3 count=1 bracket=child cause=cold")]
            ),
            row("lethal cold")
        );
        assert_eq!(
            losing_rows(
                &band,
                vec![event("died", 3, "band=3 count=1 bracket=child cause=heat")]
            ),
            row("lethal heat")
        );
        assert_eq!(
            losing_rows(
                &band,
                vec![event(
                    "died",
                    3,
                    "band=3 count=2 bracket=working cause=hunger"
                )]
            ),
            row("died of hunger")
        );
        assert_eq!(
            losing_rows(
                &band,
                vec![event(
                    "hunt_danger",
                    3,
                    "killed=1.200 wounded=0.500 band=3 species=Wild Aurochs"
                )]
            ),
            row("killed hunting wild aurochs")
        );
        // A hunt line naming no band counts for nobody.
        assert!(losing_rows(
            &band,
            vec![event(
                "hunt_danger",
                0,
                "killed=1.200 wounded=0.500 species=Wild Aurochs"
            )]
        )
        .is_empty());
        let leaving = PopulationCohortState {
            last_emigrated: 2,
            ..starving_band()
        };
        assert_eq!(losing_rows(&leaving, Vec::new()), row("people leaving"));
        // A break-away names the band that LEFT, so it gives a row to no other band.
        for side in ["lost", "gained"] {
            assert!(losing_rows(
                &band,
                vec![event(
                    "band_broke_away",
                    3,
                    &format!("band=3 from=1 to=2 side={side}")
                )]
            )
            .is_empty());
        }
        let fought = PopulationCohortState {
            has_last_battle: true,
            last_battle_killed: 7,
            last_battle_turn: (LOSS_TICK - 1) as u32,
            ..starving_band()
        };
        assert_eq!(
            losing_rows(&fought, Vec::new()),
            row("7 of Rushford's people fell")
        );
        // A battle of an earlier turn is not why the band shrank now.
        let old_fight = PopulationCohortState {
            last_battle_turn: (LOSS_TICK - 5) as u32,
            ..fought
        };
        assert!(losing_rows(&old_fight, Vec::new()).is_empty());
    }

    #[test]
    fn an_event_of_an_earlier_turn_is_no_cause() {
        let band = starving_band();
        let mut stale = event("died", 3, "band=3 count=1 bracket=working cause=cold");
        stale.tick = LOSS_TICK - 4;
        assert!(losing_rows(&band, vec![stale]).is_empty());
    }

    fn band_report(band: PopulationCohortState, snapshot: sim_runtime::WorldSnapshot) -> String {
        let mut view = SeatView {
            snapshot,
            last_acted_tick: None,
        };
        view.snapshot
            .populations
            .push(PopulationCohortState { faction: 1, ..band });
        report(&view, 1, &BTreeMap::new()).0
    }

    #[test]
    fn a_band_with_no_food_work_says_so() {
        let idle = band_report(Default::default(), Default::default());
        assert!(
            idle.contains("  Food work: none (no one is foraging or hunting)."),
            "{idle}"
        );
        let foraging = band_report(
            PopulationCohortState {
                labor_assignments: vec![LaborAssignmentState {
                    kind: ROLE_FORAGE.to_owned(),
                    ..Default::default()
                }],
                ..Default::default()
            },
            Default::default(),
        );
        assert!(!foraging.contains("Food work: none"), "{foraging}");
    }

    #[test]
    fn a_leader_kind_line_is_printed_only_once_something_is_banked() {
        let bank = |specialty: &str, word: &str, practice: f32| LeaderBankState {
            specialty: specialty.to_owned(),
            specialty_word: word.to_owned(),
            practice,
            threshold: 4.0,
        };
        let none = band_report(
            PopulationCohortState {
                leader_banks: vec![bank("military", "Military Leader", 0.0)],
                ..Default::default()
            },
            Default::default(),
        );
        assert!(!none.contains("Military Leader"), "{none}");
        let banking = band_report(
            PopulationCohortState {
                leader_banks: vec![
                    bank("civic", "Civic Leader", 2.0),
                    bank("military", "Military Leader", 1.0),
                    bank("engineer", "Engineer", 3.0),
                ],
                ..Default::default()
            },
            Default::default(),
        );
        assert!(
            banking.contains("  Military Leader: military practice 1.0 of 4.0."),
            "{banking}"
        );
        assert!(
            banking.contains("  Engineer: engineer practice 3.0 of 4.0."),
            "{banking}"
        );
        assert!(!banking.contains("Civic Leader:"), "{banking}");
    }

    #[test]
    fn builders_words_state_the_crew_including_none() {
        assert_eq!(builders_words(0), ", no builders this turn");
        assert_eq!(builders_words(1), ", 1 builder");
        assert_eq!(builders_words(3), ", 3 builders");
    }
}
