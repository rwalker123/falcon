//! `cargo xtask command-guard` — the gate on the **client → server COMMAND** direction.
//!
//! ## The gap this closes
//!
//! [`crate::decode_guard`] proves the client reads what the server sends. Nothing proved the client
//! **sends what the server reads**, and that cost real play time: the sim was changed to resolve a
//! band by its durable `BandId`, the client kept sending ECS `entity` bits, and **both are `u64`**.
//! Nothing failed to compile, nothing failed to parse, nothing failed a test — the server looked up
//! a band that did not exist and no-op'd. Every band-addressed order silently stopped working, and a
//! human found it by playing.
//!
//! A grep could not have caught it. `int(band.get("entity", -1))` is perfectly valid GDScript that
//! simply *meant* something different than the server thought. **The only assertion that catches
//! this class is a value one**: run the client's real emit path, then resolve the number that comes
//! out with the real server parser.
//!
//! ## The two halves
//!
//! 1. `res://tools/command_guard.tscn` drives each band-addressed command through the code a
//!    player's click reaches, formats it with `Main`'s own builders, and writes the emitted lines to
//!    `ui_preview_out/emitted_band_commands.json` along with the fixture's handles.
//! 2. This module parses **every** line with `sim_runtime::command_text::parse_command_line` — the
//!    same function the server runs — and asserts the band handle equals the fixture's `band_id`
//!    **and that the parsed payload carries the kit the drive composed**.
//!
//! ## The kit tail is asserted for the band handle's own reason
//!
//! Four drives exist specifically to push a **non-default** kit through the real parser, because
//! `Main._kit_token` omits `kit <id>` whenever the selection equals the job default. Asserting only
//! that those lines *parse* proves nothing about the kit: if `_kit_token` regressed to `""` every
//! line would still parse, `EXPECTED_KINDS` would still count, and this gate would report **PASS**
//! while no kit ever left the client — the same silent-value class as the `entity`/`band_id` defect
//! above, one field over. So the Godot half records the kit each line is **expected** to carry
//! (`expected_kit`, `""` meaning "no token, the job default stands") and this module compares it
//! against what the server parser actually recovered.
//!
//! **The fixture's `entity` and `band_id` are deliberately different values.** If they agreed this
//! gate would prove nothing: sending the wrong handle would produce the right number. That
//! coincidence is exactly how the defect hid, so this module asserts the emitted handle is *not* the
//! entity as well as *is* the band id — a fixture edit that made them equal would fail here rather
//! than silently defanging the gate.

use std::error::Error;
use std::io::{self, Write};
use std::path::Path;
use std::process::Command;

use serde_json::Value;
use sim_runtime::commands::CommandPayload;
use sim_runtime::{
    DealingReply, LeaderPostTarget, StrangersKind, TreatyTermsRequest, UnitOrderAction,
};

/// Where the Godot half writes what it emitted.
const EMITTED: &str = "clients/godot_thin_client/ui_preview_out/emitted_band_commands.json";

/// The per-entry field a shipment drive states its piles in — `{cargo id: ticks}`, in the sim's own
/// fixed point. **Ticks rather than a decimal**, because the assertion is exactly about the last
/// digits: a JSON float would re-round the pile this gate is comparing against.
const HELD_TICKS_FIELD: &str = "cargo_held_ticks";

pub fn run(args: Vec<String>) -> Result<(), Box<dyn Error>> {
    let mut build_native = true;
    for arg in &args {
        match arg.as_str() {
            "--no-build" => build_native = false,
            other => {
                return Err(
                    format!("command-guard: unknown flag '{other}' (expected --no-build)").into(),
                )
            }
        }
    }

    if build_native {
        crate::godot_build()?;
    }

    let client_dir = Path::new("clients").join("godot_thin_client");
    crate::decode_guard::ensure_project_imported(&client_dir)?;

    // Removed first so a Godot run that dies before writing cannot leave this gate asserting against
    // a stale file from a previous run — which would pass, and would be the same silent-staleness
    // failure the gate exists to catch.
    let emitted_path = Path::new(EMITTED);
    if emitted_path.exists() {
        std::fs::remove_file(emitted_path)?;
    }

    let output = Command::new("godot")
        .arg("--headless")
        .arg("--path")
        .arg(&client_dir)
        .arg("res://tools/command_guard.tscn")
        .output()
        .map_err(|err| {
            format!("command-guard: failed to launch `godot` ({err}). Is it on PATH?")
        })?;

    io::stdout().write_all(&output.stdout)?;
    io::stderr().write_all(&output.stderr)?;

    if !output.status.success() {
        return Err(format!("command-guard failed (godot exited with {})", output.status).into());
    }

    let raw = std::fs::read_to_string(emitted_path).map_err(|err| {
        format!(
            "command-guard: the Godot half exited 0 but wrote no {EMITTED} ({err}). It must emit \
             the commands this gate parses; an exit code alone proves nothing."
        )
    })?;
    let doc: Value = serde_json::from_str(&raw)?;

    let band_id = u64_field(&doc, "band_id")?;
    let band_entity = u64_field(&doc, "band_entity")?;
    let expedition_band_id = u64_field(&doc, "expedition_band_id")?;
    let expedition_entity = u64_field(&doc, "expedition_entity")?;

    // The gate's own precondition. A fixture whose two handles agree cannot distinguish a client
    // sending the right one from a client sending the wrong one.
    if band_id == band_entity || expedition_band_id == expedition_entity {
        return Err(format!(
            "command-guard: the fixture's handles must DIFFER, or this gate proves nothing — \
             band_id={band_id} band_entity={band_entity} expedition_band_id={expedition_band_id} \
             expedition_entity={expedition_entity}"
        )
        .into());
    }

    let commands = doc
        .get("commands")
        .and_then(Value::as_array)
        .ok_or("command-guard: emitted document has no `commands` array")?;
    if commands.is_empty() {
        return Err("command-guard: the Godot half emitted no commands at all".into());
    }

    let mut failures = Vec::new();
    // How many lines the Godot half says should carry a real `kit <id>`. **The gate's second
    // precondition**: if none do, every kit assertion below is the vacuous `""` case and a
    // `Main._kit_token` that emitted nothing would pass unnoticed — exactly the hole this closes.
    let mut kit_bearing_lines = 0_usize;
    // …and how many carried a manifest drawn from a FRACTIONAL pile. **The gate's third
    // precondition, and it is the same shape as the two above**: a manifest of whole units survives
    // any rounding at all, so a suite of round piles would assert nothing about the emitted amount
    // and a client that rounded every one of them UP would pass.
    let mut fractional_manifest_lines = 0_usize;
    for entry in commands {
        // **The object form is required, and a bare string is a hard error.** A string entry
        // carries no `expected_kit`, so accepting one would silently opt that line out of the kit
        // assertion — a skip that looks like a pass, which is the failure mode this whole module
        // exists to refuse.
        let Value::Object(map) = entry else {
            return Err(format!(
                "command-guard: a command entry is not an object ({entry}). The Godot half must \
                 emit `{{kind, line, expected_kit}}` — a bare line cannot be checked for its kit."
            )
            .into());
        };
        let line = map
            .get("line")
            .and_then(Value::as_str)
            .ok_or("command-guard: a command entry has no `line`")?
            .to_string();
        let label = map
            .get("kind")
            .and_then(Value::as_str)
            .unwrap_or(&line)
            .to_string();
        // Absent (rather than empty) means the two halves have drifted, and the drifted state is the
        // one that silently checks nothing — so it is an error, not a default.
        let expected_kit = map
            .get("expected_kit")
            .and_then(Value::as_str)
            .ok_or_else(|| {
                format!(
                    "command-guard: `{label}` carries no `expected_kit`. The Godot half must state \
                     the kit each line should carry (`\"\"` = the job default, no token), or this \
                     gate cannot tell a missing tail from an intended one."
                )
            })?
            .to_string();
        if !expected_kit.is_empty() {
            kit_bearing_lines += 1;
        }

        let payload = match sim_runtime::command_text::parse_command_line(&line) {
            Ok(payload) => payload,
            Err(err) => {
                failures.push(format!(
                    "{label}: the server parser REJECTED `{line}` — {err:?}"
                ));
                continue;
            }
        };

        // **A missing handle is a FAILURE here, never a skip.** Every command the Godot half drives
        // is band-addressed, so there is no benign reason for one to arrive without an id — and the
        // benign-looking outcome is the dangerous one: `select_starting_band` falls back to a
        // default-band picker when `band_id` is `None`, so the command *appears* to work while
        // addressing whichever band the server picked. Skipping that case would make this guard
        // report PASS for exactly the regression it exists to catch.
        let sent = match band_handle(&payload) {
            BandHandle::Named(id) => id,
            // **A PLACE-ADDRESSED VERB NAMES NO BAND, AND THAT IS CORRECT** — `abandon` and
            // `unqueue` name a faction and a source. The handle assertion has nothing to check, so
            // it is skipped; the KIT assertion below is not. **The exemption is keyed on the parsed
            // VARIANT, never on the Godot half's own label**, so a band-addressed command cannot be
            // opted out of the handle check by being relabelled.
            BandHandle::PlaceAddressed => {
                if let Some(failure) = kit_failure(&label, &line, &payload, &expected_kit) {
                    failures.push(failure);
                }
                continue;
            }
            BandHandle::Omitted => {
                failures.push(format!(
                    "{label}: emitted a band-addressed command with NO band handle. The server \
                     would fall back to its default-band picker and silently act on some other \
                     band. Line: `{line}`"
                ));
                continue;
            }
            // ⛔ **THE DIPLOMACY VERBS THAT NAME A PEOPLE, NOT A BAND** (`answer_dealing`,
            // `end_treaty`, `set_hospitality`, `set_accept_own_gifts`) — keyed on the PARSED variant,
            // like `PlaceAddressed`, so a band-addressed command cannot be opted out by being
            // relabelled. What there is to check is the id they DO carry (a dealing id, a people),
            // against what the drive composed, which `faction_addressed_failures` states.
            BandHandle::FactionAddressed => {
                failures.extend(faction_addressed_failures(&label, &line, &payload, map));
                if let Some(failure) = kit_failure(&label, &line, &payload, &expected_kit) {
                    failures.push(failure);
                }
                continue;
            }
            BandHandle::NotBandAddressed => {
                failures.push(format!(
                    "{label}: parsed to a command variant that names no band, but this harness only \
                     drives band-addressed commands — so either the emit path changed or \
                     `band_handle` is missing a variant. Line: `{line}`"
                ));
                continue;
            }
        };
        // **A SPLIT NAMES A BAND, A RECALL NAMES A PARTY**, so only the recall reads the party
        // handle. Fission divides the band where it stands; there is no party in the payload at all.
        let expected = if matches!(payload, CommandPayload::RecallExpedition { .. }) {
            expedition_band_id
        } else {
            band_id
        };
        let wrong_handle = if expected == band_id {
            band_entity
        } else {
            expedition_entity
        };

        if sent == wrong_handle {
            failures.push(format!(
                "{label}: sent the ENTITY ({sent}) where the server resolves a BandId — this is the \
                 exact defect this gate exists for. Expected {expected}. Line: `{line}`"
            ));
        } else if sent != expected {
            failures.push(format!(
                "{label}: sent {sent}, expected the fixture's band handle {expected}. Line: `{line}`"
            ));
        }

        // **THE KIT, through the same real parser.**
        if let Some(failure) = kit_failure(&label, &line, &payload, &expected_kit) {
            failures.push(failure);
        }

        // **THE DIPLOMACY FIELDS a band-addressed line also carries** — the destination's `BandId`
        // (never its entity, the exact substitution this gate exists for), the offer flag, the scout's
        // strangers order and pack, and a treaty's terms.
        failures.extend(diplomacy_field_failures(&label, &line, &payload, map));

        // **THE MANIFEST, against the piles it was drawn from.** Only a shipment carries one, and
        // the pile sizes come off the drive rather than out of this file — see `manifest_failures`.
        if let CommandPayload::SendTradeExpedition { cargo, .. } = &payload {
            let held = map.get(HELD_TICKS_FIELD).and_then(Value::as_object);
            let Some(held) = held else {
                failures.push(format!(
                    "{label}: carries no `{HELD_TICKS_FIELD}`. A shipment drive must state the \
                     piles it composed from, in the sim's own fixed-point ticks, or the emitted \
                     amounts are compared against nothing. Line: `{line}`"
                ));
                continue;
            };
            if held.values().any(|ticks| {
                ticks
                    .as_i64()
                    .is_some_and(|t| t % sim_runtime::FIXED_POINT_SCALE != 0)
            }) {
                fractional_manifest_lines += 1;
            }
            failures.extend(manifest_failures(&label, &line, cargo, held));
        }
    }

    // The gate's manifest precondition — see `fractional_manifest_lines`.
    if fractional_manifest_lines == 0 {
        return Err(
            "command-guard: not one emitted shipment was composed from a FRACTIONAL pile, so the \
             manifest assertions are vacuous — a whole-unit amount survives any rounding, which is \
             precisely what the emitted amount must not rely on. The Godot half's shipment drive \
             must load a pile the fixed point can express and a tenth cannot."
                .into(),
        );
    }

    // The gate's kit precondition, and the twin of the differing-handles check above: with every
    // line expecting `""`, each assertion above is satisfied by a client that emits no kit ever.
    if kit_bearing_lines == 0 {
        return Err(
            "command-guard: not one emitted line was composed with a NON-DEFAULT kit, so \
                    the kit assertions are all vacuous and this gate proves nothing about the \
                    `kit <id>` tail. The Godot half's drives must compose a kit the job default is \
                    not."
                .into(),
        );
    }

    if !failures.is_empty() {
        let mut report = String::from(
            "command-guard FAILED — the client is not sending what the server reads:\n",
        );
        for failure in &failures {
            report.push_str("  - ");
            report.push_str(failure);
            report.push('\n');
        }
        return Err(report.into());
    }

    println!(
        "command-guard: PASS — {} emitted command(s) parsed by the real server parser, every band \
         handle resolved to the fixture's BandId (and none to its entity), every `kit <id>` tail \
         resolved to the kit the drive composed ({kit_bearing_lines} non-default), and every cargo \
         amount landed inside the pile it was drawn from ({fractional_manifest_lines} fractional)",
        commands.len()
    );
    Ok(())
}

/// What a parsed payload says about the band it addresses.
///
/// **Three outcomes, not two.** Collapsing `Omitted` and `NotBandAddressed` into a single `None`
/// made the caller `continue`, which turned "the client sent a band command with no handle" — the
/// exact regression this gate exists to catch — into a silent pass.
enum BandHandle {
    /// The command names a band.
    Named(u64),
    /// A band-addressed variant whose optional handle is absent. The server would fall back to its
    /// default-band picker, so the command works and addresses the wrong band.
    Omitted,
    /// A variant that names no band at all.
    NotBandAddressed,
    /// A diplomacy verb that names a FACTION and a dealing or a people, never a band.
    FactionAddressed,
    /// A variant that addresses a FACTION AND A PLACE and names no band — `abandon`, which drops
    /// every band-of-that-faction's holding on the tile, a forage assignment there included, and
    /// `unqueue`, which withdraws the entry on every band that has it queued. Its own outcome rather
    /// than [`Self::NotBandAddressed`]: the exemption has to be a stated fact about one variant, keyed
    /// on the PARSED variant rather than on the Godot half's label, so a band-addressed command
    /// cannot be opted out of the handle check by being relabelled.
    PlaceAddressed,
}

/// The band handle a payload names, whatever the variant calls it.
///
/// Every `CommandPayload` variant carrying a band handle is listed. **The gate's coverage is not
/// bounded by this function** — it is bounded by which commands the Godot half actually drives, so a
/// new band-addressed command needs adding *there* to be checked at all. This match only has to know
/// where the handle lives once a command is emitted.
fn band_handle(payload: &CommandPayload) -> BandHandle {
    let optional = match payload {
        CommandPayload::AssignLabor { band_id, .. }
        | CommandPayload::CancelOrder { band_id, .. }
        | CommandPayload::FollowHerd { band_id, .. }
        | CommandPayload::ForageTile { band_id, .. }
        | CommandPayload::MoveBand { band_id, .. }
        | CommandPayload::ScoutArea { band_id, .. }
        | CommandPayload::SendExpedition { band_id, .. }
        | CommandPayload::SendTradeExpedition { band_id, .. }
        | CommandPayload::StationExpedition { band_id, .. }
        | CommandPayload::ProposeTrade { band_id, .. }
        | CommandPayload::ProposeTreaty { band_id, .. }
        | CommandPayload::SendEnvoy { band_id, .. }
        | CommandPayload::DemandLeave { band_id, .. }
        | CommandPayload::OfferStay { band_id, .. }
        | CommandPayload::ProposePeace { band_id, .. }
        | CommandPayload::SplitBand { band_id, .. } => *band_id,
        // ⛔ **A `build` LINE NAMES A BAND ONLY FOR A SOURCE KIND WITH NO WORK ROW** (the road
        // branch, arc #532): a patch's keeper is whoever is already foraging it, but a road has no
        // work row at all, so the band that will KEEP the tile has to be a token - and when it is
        // there it is the handle the gate checks. Without one the line names a PLACE (a tile, a
        // herd, a working), whose keepers are the bands already working it.
        CommandPayload::BuildRung {
            band_id: Some(id), ..
        } => Some(*id),
        CommandPayload::BuildRung { band_id: None, .. } => return BandHandle::PlaceAddressed,
        CommandPayload::RecallExpedition {
            expedition_band_id, ..
        } => Some(*expedition_band_id),
        // ⛔ **AND THE OUTFITTING ORDER NAMES ONE TOO, positionally and REQUIRED.** Every band gets a
        // window of its own — the spawned band's grant, and a take on the home band for every
        // splinter a split makes — so there is no "the faction's band" to fall back on, and the
        // handle is wrapped here rather than optional. It is the substitution this whole gate exists
        // for: the picker holds the band's ECS `entity` beside its `band_id`, and a line carrying
        // the wrong one parses perfectly and outfits nobody.
        CommandPayload::SetStartingLoadout { band_id, .. } => Some(*band_id),
        // **THE QUEUE BELONGS TO A BAND, so its reorder names one** — and its handle is REQUIRED
        // rather than optional, which is why it is wrapped here (`docs/plan_standing_upkeep.md`
        // §4.7b ③).
        // **THE WORKED ROW'S RANK BELONGS TO A BAND TOO** — the shedding walk it feeds partitions
        // that band's own rows and the pen-feed split serves that band's own stores, so its handle is
        // REQUIRED exactly as the queue reorder's is (`docs/plan_standing_upkeep.md` §4.9 item 9b).
        CommandPayload::WorkPriority { band_id, .. } => Some(*band_id),
        // **A staffed row's end names its band too** (#871) - the row it removes is that band's.
        CommandPayload::StopLabor { band_id, .. } => Some(*band_id),
        // **A band order is a band's** (#860): the stock it holds and the dig row the sim
        // places for it are that band's own.
        CommandPayload::BandOrder { band_id, .. } => Some(*band_id),
        // **A tribe's order is addressed by a member band** (#862): the band names its tribe, so the
        // handle is the durable `BandId`, never an `Entity`.
        CommandPayload::TribeOrder { band_id, .. } => Some(*band_id),
        // **A city's order is addressed by a ward** (#865): a focus names the ward it sets, a join the
        // offered band, so the handle is the durable `BandId`.
        CommandPayload::CityOrder { band_id, .. } => Some(*band_id),
        // **A leader assignment names its post** (#956): a band by its durable id, or a tribe.
        CommandPayload::AssignLeader {
            target: LeaderPostTarget::Band(band_id),
            ..
        } => Some(*band_id),
        // **THE CHIEF'S PROPOSAL IS A BAND'S**: approving declares that band's build and Not now hides it
        // for that band, so both name it (the orb sends them with the band's durable id).
        CommandPayload::ApproveProposal { band_id, .. } => Some(*band_id),
        CommandPayload::DeferProposal { band_id, .. } => Some(*band_id),
        // **LOGISTICS (#1075)**: a goal and a snooze are a band's; a move names two bands and is
        // addressed by the SENDER; a fill by the band it covers.
        CommandPayload::BandGoal { band_id, .. } | CommandPayload::SupplyNotNow { band_id, .. } => {
            Some(*band_id)
        }
        CommandPayload::SupplyMove { from_band, .. } => Some(*from_band),
        CommandPayload::SupplyFill { to_band, .. } => Some(*to_band),
        // …and so does a queued build's BUILD MARK: the settlement it ranks is that band's own tools
        // and stores (`docs/plan_site_crews.md` §2.4), so its handle is required for the same reason.
        // …and the BENCH's rank names a band too, and requires it: a bench belongs to exactly one
        // band, so there is no faction-wide reading of this verb to fall back on.
        CommandPayload::BenchPriority { band_id, .. } => Some(*band_id),
        // …and so does every verb on the bench's QUEUE: an order index means nothing without the
        // one band whose queue it indexes.
        CommandPayload::BenchEnqueue { band_id, .. }
        | CommandPayload::BenchOrderCount { band_id, .. }
        | CommandPayload::BenchRemoveOrder { band_id, .. }
        | CommandPayload::BenchRaiseOrder { band_id, .. }
        | CommandPayload::BenchEnqueueKit { band_id, .. }
        | CommandPayload::BenchRemoveKit { band_id, .. }
        | CommandPayload::BenchRaiseKit { band_id, .. }
        | CommandPayload::BenchKitCount { band_id, .. }
        | CommandPayload::BenchMove { band_id, .. }
        | CommandPayload::BenchAuto { band_id, .. }
        // …and the two battle verbs: the Warrior card and a battle's groups belong to one camp.
        | CommandPayload::WarriorSettings { band_id, .. }
        // ...and a war party: it takes its people from ONE band's militia.
        | CommandPayload::UnitOrder {
            action: UnitOrderAction::WarParty { band_id, .. },
            ..
        }
        | CommandPayload::BattleOrder { band_id, .. }
        | CommandPayload::BenchAutoSkip { band_id, .. } => Some(*band_id),
        // ⛔ **AND `abandon` NAMES A PLACE** (arc #532). The roadwork roster's `✕` is its only
        // emitter and it deliberately carries no band token: the sim drops every holding this
        // FACTION has on the tile, which is why the roster's own tooltip warns that a forage
        // assignment there goes down with the road.
        CommandPayload::Abandon { .. } | CommandPayload::Unqueue { .. } => {
            return BandHandle::PlaceAddressed
        }
        // **EVERY OTHER `unit_*` VERB NAMES A UNIT, NOT A BAND**: a unit id is the sim's own handle,
        // resolved among the commanding faction's units, so there is no band handle to check - a
        // stated fact about the parsed variant rather than a fall through to `_`.
        CommandPayload::UnitOrder { .. } => return BandHandle::FactionAddressed,
        CommandPayload::AssignLeader { .. } => return BandHandle::FactionAddressed,
        CommandPayload::AnswerDealing { .. }
        | CommandPayload::EndTreaty { .. }
        | CommandPayload::SetHospitality { .. }
        | CommandPayload::SetAcceptOwnGifts { .. } => return BandHandle::FactionAddressed,
        // ⛔ **AND `abandon_working` NAMES A PLACE TOO**: a faction, a tile and a MATERIAL and no
        // band - a working's keeper is whoever already cuts it, so the verb drops that band's hold
        // on the one working the pair names. It is a separate verb from `abandon` - which names a
        // place and drops every holding on it.
        CommandPayload::AbandonWorking { .. } => return BandHandle::PlaceAddressed,
        // ⛔ **A STORE GOAL NAMES A TILE'S STORE** (#1077): a faction, a tile, a branch and a good, and no band - the
        // store belongs to the tribe, so there is no band handle to confuse with an entity.
        CommandPayload::StoreGoal { .. } => return BandHandle::PlaceAddressed,
        _ => return BandHandle::NotBandAddressed,
    };
    match optional {
        Some(id) => BandHandle::Named(id),
        None => BandHandle::Omitted,
    }
}

/// The failure for an expectation the Godot half did not state: a line compared against nothing.
fn missing(label: &str, line: &str, what: &str) -> String {
    format!(
        "{label}: the Godot half stated no `{what}` for this line, so it is compared against \
          nothing. Line: `{line}`"
    )
}

/// A `u64` the Godot half stated beside a command, or `None` when it stated none.
fn extra_u64(map: &serde_json::Map<String, Value>, key: &str) -> Option<u64> {
    map.get(key).and_then(Value::as_u64)
}

fn extra_bool(map: &serde_json::Map<String, Value>, key: &str) -> Option<bool> {
    map.get(key).and_then(Value::as_bool)
}

/// **What a faction-addressed diplomacy line must say**, against what the drive composed. Each
/// expectation is REQUIRED for its variant: a drive that stated none would let a client that sent the
/// wrong dealing, the wrong people or the wrong state pass on a line that merely parses.
fn faction_addressed_failures(
    label: &str,
    line: &str,
    payload: &CommandPayload,
    map: &serde_json::Map<String, Value>,
) -> Vec<String> {
    let mut failures = Vec::new();
    match payload {
        CommandPayload::AnswerDealing {
            dealing_id, reply, ..
        } => {
            match extra_u64(map, "expected_dealing_id") {
                None => failures.push(missing(label, line, "expected_dealing_id")),
                Some(want) if want != *dealing_id => failures.push(format!(
                    "{label}: answered dealing {dealing_id}, the drive composed {want}. Line: `{line}`"
                )),
                Some(_) => {}
            }
            let got = match reply {
                DealingReply::Accept { .. } => "accept",
                DealingReply::Refuse => "refuse",
                DealingReply::Counter { .. } => "counter",
                DealingReply::CounterTerms { .. } => "counter_terms",
                DealingReply::CounterStay { .. } => "counter_stay",
            };
            match map.get("expected_reply").and_then(Value::as_str) {
                None => failures.push(missing(label, line, "expected_reply")),
                Some(want) if want != got => failures.push(format!(
                    "{label}: parsed as a `{got}` answer, the drive composed `{want}`. Line: `{line}`"
                )),
                Some(_) => {}
            }
            if let DealingReply::CounterTerms { terms } = reply {
                failures.extend(terms_failures(label, line, terms, map));
            }
        }
        CommandPayload::EndTreaty { other_faction, .. } => {
            match extra_u64(map, "expected_other_faction") {
                None => failures.push(missing(label, line, "expected_other_faction")),
                Some(want) if want != u64::from(*other_faction) => failures.push(format!(
                    "{label}: ended the treaty with people {other_faction}, the drive composed {want}. \
                      Line: `{line}`"
                )),
                Some(_) => {}
            }
        }
        CommandPayload::SetHospitality {
            open,
            other_faction,
            ..
        } => {
            // The general toggle names no people; the per-people form must name the one composed.
            match (extra_u64(map, "expected_other_faction"), other_faction) {
                (None, _) => failures.push(missing(label, line, "expected_other_faction")),
                (Some(want), Some(got)) if want == u64::from(*got) => {}
                (Some(want), got) => failures.push(format!(
                    "{label}: set toward {got:?}, the drive composed people {want}. Line: `{line}`"
                )),
            }
            match extra_bool(map, "expected_open") {
                None => failures.push(missing(label, line, "expected_open")),
                Some(want) if want != *open => failures.push(format!(
                    "{label}: parsed open={open}, the drive composed open={want}. Line: `{line}`"
                )),
                Some(_) => {}
            }
        }
        CommandPayload::SetAcceptOwnGifts { accept, .. } => {
            match extra_bool(map, "expected_accept") {
                None => failures.push(missing(label, line, "expected_accept")),
                Some(want) if want != *accept => failures.push(format!(
                "{label}: parsed accept={accept}, the drive composed accept={want}. Line: `{line}`"
            )),
                Some(_) => {}
            }
        }
        _ => {}
    }
    failures
}

/// A treaty's terms against the drive's own: road rights, hospitality and the bundle COUNT. Each
/// expectation is optional only where the drive named no terms at all.
fn terms_failures(
    label: &str,
    line: &str,
    terms: &TreatyTermsRequest,
    map: &serde_json::Map<String, Value>,
) -> Vec<String> {
    let mut failures = Vec::new();
    for (key, got) in [
        ("expected_road_rights", terms.road_rights),
        ("expected_hospitality", terms.hospitality),
    ] {
        match extra_bool(map, key) {
            None => failures.push(format!(
                "{label}: the Godot half stated no `{key}`, so the terms are compared against nothing. \
                  Line: `{line}`"
            )),
            Some(want) if want != got => failures.push(format!(
                "{label}: terms carry {key}={got}, the drive composed {want}. Line: `{line}`"
            )),
            Some(_) => {}
        }
    }
    match extra_u64(map, "expected_bundles") {
        None => failures.push(format!(
            "{label}: the Godot half stated no `expected_bundles`. Line: `{line}`"
        )),
        Some(want) if want != terms.bundles.len() as u64 => failures.push(format!(
            "{label}: terms carry {} bundle(s), the drive composed {want}. Line: `{line}`",
            terms.bundles.len()
        )),
        Some(_) => {}
    }
    failures
}

/// **The diplomacy fields of a band-addressed line**, checked only where the drive stated an
/// expectation for them (every other drive states none, and is unchanged):
///
/// * `destination_band_id` — a proposal, a treaty proposal or an envoy names its destination by its
///   durable `BandId`, and **`destination_entity` is the number the picker also holds**; sending that
///   one parses perfectly and addresses a band that does not exist;
/// * `expected_offer` on a shipment, `expected_strangers` / `expected_pack_len` on a scouting party;
/// * a treaty's terms on a proposal or an envoy.
fn diplomacy_field_failures(
    label: &str,
    line: &str,
    payload: &CommandPayload,
    map: &serde_json::Map<String, Value>,
) -> Vec<String> {
    let mut failures = Vec::new();
    let destination = match payload {
        CommandPayload::ProposeTrade {
            destination_band_id,
            ..
        }
        | CommandPayload::ProposeTreaty {
            destination_band_id,
            ..
        }
        | CommandPayload::SendEnvoy {
            destination_band_id,
            ..
        }
        | CommandPayload::DemandLeave {
            destination_band_id,
            ..
        }
        | CommandPayload::OfferStay {
            destination_band_id,
            ..
        }
        | CommandPayload::ProposePeace {
            destination_band_id,
            ..
        } => Some(*destination_band_id),
        _ => None,
    };
    if let Some(sent) = destination {
        match (
            extra_u64(map, "destination_band_id"),
            extra_u64(map, "destination_entity"),
        ) {
            (Some(want), Some(entity)) => {
                if entity == want {
                    failures.push(format!(
                        "{label}: the fixture's destination BandId and entity are the same number \
                          ({want}), so this gate cannot tell the right handle from the wrong one"
                    ));
                } else if sent == entity {
                    failures.push(format!(
                        "{label}: sent the destination's ENTITY ({sent}) where the server resolves a \
                          BandId. Expected {want}. Line: `{line}`"
                    ));
                } else if sent != want {
                    failures.push(format!(
                        "{label}: sent destination {sent}, expected {want}. Line: `{line}`"
                    ));
                }
            }
            _ => failures.push(format!(
                "{label}: the Godot half stated no destination BandId and entity, so the destination \
                  is compared against nothing. Line: `{line}`"
            )),
        }
    }
    match payload {
        // **A MOVE NAMES TWO BANDS** and is addressed by the sender (`band_handle`); the receiver is the
        // other `u64` that must be a durable `BandId`, so the drive states which one it composed.
        CommandPayload::SupplyMove { to_band, store, .. } => {
            match extra_u64(map, "expected_to_band") {
                None => failures.push(missing(label, line, "expected_to_band")),
                Some(want) if want != *to_band => failures.push(format!(
                    "{label}: moved to band {to_band}, the drive composed {want}. Line: `{line}`"
                )),
                Some(_) => {}
            }
            // **A FETCH NAMES ITS STORE** (#1077): the tile and branch it parsed are the ones the drive composed.
            if let Some(want) = map.get("expected_store").and_then(Value::as_str) {
                let got = store.as_ref().map_or_else(
                    || "none".to_string(),
                    |s| format!("{},{},{}", s.x, s.y, s.branch),
                );
                if want != got {
                    failures.push(format!(
                        "{label}: parsed store `{got}`, the drive composed `{want}`. Line: `{line}`"
                    ));
                }
            }
        }
        // **A STORE GOAL NAMES A TILE, A GOOD AND A VALUE** (#1077): `clear` parses to no value.
        CommandPayload::StoreGoal {
            x,
            y,
            branch,
            good,
            value,
            ..
        } => match map.get("expected_goal").and_then(Value::as_str) {
            None => failures.push(missing(label, line, "expected_goal")),
            Some(want) => {
                let got = format!(
                    "{x},{y},{branch},{good},{}",
                    value.map_or_else(|| "clear".to_string(), |v| v.to_string())
                );
                if want != got {
                    failures.push(format!(
                        "{label}: parsed store goal `{got}`, the drive composed `{want}`. Line: `{line}`"
                    ));
                }
            }
        },
        CommandPayload::ProposeTreaty { terms, .. } | CommandPayload::SendEnvoy { terms, .. } => {
            failures.extend(terms_failures(label, line, terms, map));
        }
        CommandPayload::SendTradeExpedition { offer, .. } => {
            if let Some(want) = extra_bool(map, "expected_offer") {
                if want != *offer {
                    failures.push(format!(
                        "{label}: parsed offer={offer}, the drive composed offer={want}. Line: `{line}`"
                    ));
                }
            }
        }
        CommandPayload::SendExpedition {
            pack, strangers, ..
        } => {
            if let Some(want) = map.get("expected_strangers").and_then(Value::as_str) {
                let got = match strangers {
                    StrangersKind::Keep => "keep",
                    StrangersKind::Give => "give",
                    StrangersKind::Offer => "offer",
                };
                if want != got {
                    failures.push(format!(
                        "{label}: parsed strangers `{got}`, the drive composed `{want}`. Line: `{line}`"
                    ));
                }
            }
            if let Some(want) = extra_u64(map, "expected_pack_len") {
                if want != pack.len() as u64 {
                    failures.push(format!(
                        "{label}: parsed a pack of {} line(s), the drive composed {want}. Line: `{line}`",
                        pack.len()
                    ));
                }
            }
        }
        _ => {}
    }
    failures
}

/// What a parsed payload says about the kit it names — the kit half of [`BandHandle`], with the same
/// three-outcome shape and for the same reason.
///
/// **[`Self::Omitted`] and [`Self::NotKitBearing`] must stay apart.** Collapsing them into one
/// "no kit" answer would make *"the client dropped the tail off a kit-bearing command"* — the
/// regression this is here to catch — indistinguishable from *"this command has no kit axis"*.
enum KitToken {
    /// The command names a kit.
    Named(String),
    /// A kit-bearing variant whose optional tail is absent. To the server that means **the job's
    /// default**, which is exactly what a dropped selection also looks like.
    Omitted,
    /// A variant with no kit axis at all (`move_band`, `cancel_order`, `recall_expedition`).
    ///
    /// **`send_expedition` used to be on this list and is not any more.** A scouting party inherited
    /// the *hunt* job's default and the player never picked it; it resolves the `expedition` job's
    /// kit now — the one that arms both the gathering and the hunting a provisioned party feeds
    /// itself with — so its optional `kit <id>` tail is asserted like every other kit-bearing verb's.
    NotKitBearing,
}

/// The kit a payload names, whatever the variant calls it. Every `CommandPayload` variant carrying
/// one is listed; as with [`band_handle`], coverage is bounded by which commands the Godot half
/// actually drives.
fn kit_token(payload: &CommandPayload) -> KitToken {
    let optional = match payload {
        CommandPayload::AssignLabor { kit_id, .. }
        | CommandPayload::SendTradeExpedition { kit_id, .. }
        | CommandPayload::StationExpedition { kit_id, .. }
        | CommandPayload::SendExpedition { kit_id, .. } => kit_id.clone(),
        _ => return KitToken::NotKitBearing,
    };
    match optional {
        Some(id) => KitToken::Named(id),
        None => KitToken::Omitted,
    }
}

/// Does this parsed line disagree with the kit the drive composed? `None` = it agrees.
///
/// `expected_kit` is the drive's own selection; `""` means the drive named the job default (or a
/// command with no kit axis), which `Main._kit_token` renders as no token and the server reads as the
/// default. Pulled out of the loop so the comparison is reachable from a unit test — the regression
/// it guards is a *client* change, and a check that can only be exercised by launching Godot is one
/// nobody runs while editing it.
fn kit_failure(
    label: &str,
    line: &str,
    payload: &CommandPayload,
    expected_kit: &str,
) -> Option<String> {
    match (kit_token(payload), expected_kit) {
        (KitToken::Named(sent_kit), want) if sent_kit == want => None,
        (KitToken::Omitted | KitToken::NotKitBearing, "") => None,
        (KitToken::Omitted, want) => Some(format!(
            "{label}: the drive composed kit `{want}`, but the emitted line carries NO `kit` token \
             at all — the server would silently run the job default. This is the regression the kit \
             assertion exists for. Line: `{line}`"
        )),
        (KitToken::NotKitBearing, want) => Some(format!(
            "{label}: the drive composed kit `{want}`, but the line parsed to a command variant that \
             carries no kit — either the emit path changed or `kit_token` is missing a variant. \
             Line: `{line}`"
        )),
        (KitToken::Named(sent_kit), want) => Some(format!(
            "{label}: sent kit `{sent_kit}`, expected `{want}`{}. Line: `{line}`",
            if want.is_empty() {
                " (no token at all — the drive named the job default)"
            } else {
                ""
            }
        )),
    }
}

/// The amount an emitted decimal is worth **once the server has finished with it** — the parse into
/// `f32` has already happened (that is `amount`), and this is the `Scalar` quantisation that follows
/// it, mirroring `core_sim::Scalar::from_f32`. **The multiply is deliberately done in `f32`**,
/// exactly as the sim does it: at 137 units an `f32` product of `x × 10^6` steps in 16s, and doing
/// this arithmetic in `f64` here would make the gate agree with a client the server refuses.
fn scalar_ticks(amount: f32) -> i64 {
    (amount * sim_runtime::FIXED_POINT_SCALE as f32).round() as i64
}

/// Does this shipment name more of anything than the band was holding? One string per line that
/// does; empty means every amount landed inside its pile.
///
/// **THE COMPARISON IS THE SERVER'S OWN, AND IT IS STRICT.** `resolve_shipment` refuses on
/// `held < amount` after quantising the parsed `f32` to a `Scalar`, so an amount rounded up by a
/// single tick is a refused shipment — and the compose sheet's `+` clamps a press to the pile, which
/// means the documented one-press way to load a fractional pile puts the EXACT held amount on the
/// row. A formatter that rounds (`%.1f` did) turns that press into *"the band holds 21.05
/// provisions, not 21.10"*, and nothing else in this repo would have caught it: the emitted line
/// parses perfectly, names the right band and carries the right kit.
fn manifest_failures(
    label: &str,
    line: &str,
    cargo: &[sim_runtime::TradeCargoItem],
    held: &serde_json::Map<String, Value>,
) -> Vec<String> {
    let mut failures = Vec::new();
    for item in cargo {
        let Some(held_ticks) = held.get(&item.id).and_then(Value::as_i64) else {
            failures.push(format!(
                "{label}: names `{}` in the manifest, which the drive never said the band holds — \
                 so the emitted amount is compared against nothing. Line: `{line}`",
                item.id
            ));
            continue;
        };
        let sent_ticks = scalar_ticks(item.amount);
        if sent_ticks > held_ticks {
            failures.push(format!(
                "{label}: the manifest names {} of `{}` — {sent_ticks} ticks once the server has \
                 parsed and quantised it — but the band holds {held_ticks}. `resolve_shipment` \
                 compares strictly and REFUSES this shipment; the emitted amount must be floored, \
                 never rounded. Line: `{line}`",
                item.amount, item.id
            ));
        }
    }
    failures
}

fn u64_field(doc: &Value, key: &str) -> Result<u64, Box<dyn Error>> {
    doc.get(key)
        .and_then(Value::as_u64)
        .ok_or_else(|| format!("command-guard: emitted document has no numeric `{key}`").into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use sim_runtime::command_text::parse_command_line;

    /// The kit the `command_guard.tscn` drives compose — a real roster id that is **not** any job's
    /// default, which is what makes `Main._kit_token` emit a tail at all.
    const COMPOSED_KIT: &str = "none";

    fn parse(line: &str) -> CommandPayload {
        parse_command_line(line).expect("the fixture line must parse with the real server parser")
    }

    fn handle_of(line: &str) -> String {
        match band_handle(&parse(line)) {
            BandHandle::Named(id) => format!("named {id}"),
            BandHandle::Omitted => "omitted".to_string(),
            BandHandle::NotBandAddressed => "not band addressed".to_string(),
            BandHandle::FactionAddressed => "faction addressed".to_string(),
            BandHandle::PlaceAddressed => "place addressed".to_string(),
        }
    }

    /// **`war_party` is band-addressed and every other `unit_*` verb names a unit**, each stated on
    /// the parsed variant rather than left to the catch-all arm.
    #[test]
    fn war_party_names_its_band_and_the_other_unit_verbs_are_explicitly_not_band_addressed() {
        assert_eq!(handle_of("war_party 0 71204 6 9"), "named 71204");
        assert_eq!(handle_of("war_party 0 71204 6 9 food=4"), "named 71204");
        assert_eq!(handle_of("war_party 0 71204 6 unit=9"), "named 71204");
        for line in [
            "unit_new 0 4",
            "unit_resize 0 4 9",
            "unit_disband 0 4",
            "unit_rename 0 4 Old Guard",
            "unit_orders 0 4 follow",
            "unit_orders 0 4 defence=0.3",
            "unit_request 0 4 clubs 5",
            "unit_move 0 4 2",
            "unit_station 0 4 3",
            // March names a target band, but it is a rival's band, not one of the sender's: the
            // sim resolves it against the sender's contact ledger, so the verb is faction-addressed.
            "unit_march 0 4 71204",
            "unit_march 0 4 71204 food=6",
            "unit_attack 0 4 17",
            "unit_attack 0 4 17 muster=3,4",
            "muster_add 0 3 4 Ford camp",
            "muster_rename 0 1 Ridge",
            "muster_remove 0 1",
            "muster_default 0 none",
            "unit_recall 0 4",
            "unit_victory 0 4 raze",
        ] {
            assert_eq!(handle_of(line), "faction addressed", "{line}");
        }
        // The liveness half: the catch-all still answers for a verb nobody classified.
        assert_eq!(handle_of("turn 1"), "not band addressed");
    }

    /// **The regression this gate was blind to**: `Main._kit_token` answering `""` for every
    /// selection. The line still parses, still names the right band and still counts toward
    /// `EXPECTED_KINDS` — only the kit is gone, on all three kit-bearing grammars.
    #[test]
    fn a_dropped_kit_tail_is_a_failure_on_every_kit_bearing_grammar() {
        for untailed in [
            "assign_labor 0 71204 hunt game_deer_07 0.5 2",
            "assign_labor 0 71204 forage 44 23 0.5 2",
            "send_expedition 0 71204 1 44 23",
        ] {
            let failure = kit_failure("drive", untailed, &parse(untailed), COMPOSED_KIT)
                .unwrap_or_else(|| {
                    panic!(
                        "a line with no `kit` token must FAIL against a composed kit: {untailed}"
                    )
                });
            assert!(
                failure.contains("NO `kit` token"),
                "the failure must name what went missing, not merely differ: {failure}"
            );
        }
    }

    /// The liveness half — the tailed twins must PASS, or the assertion above is satisfied by a gate
    /// that rejects everything.
    #[test]
    fn the_tailed_twins_carry_the_composed_kit_through_the_real_parser() {
        for tailed in [
            "assign_labor 0 71204 hunt game_deer_07 0.5 2 kit none",
            "assign_labor 0 71204 forage 44 23 0.5 2 kit none",
            "send_expedition 0 71204 1 44 23 kit none",
        ] {
            assert!(
                kit_failure("drive", tailed, &parse(tailed), COMPOSED_KIT).is_none(),
                "a line carrying the composed kit must pass: {tailed}"
            );
        }
    }

    /// The two `""` readings, which are the same answer from different causes and must stay apart in
    /// the failure text: a kit-bearing command that named the default, and a command with no kit axis
    /// at all. Both agree with `""`; both DISAGREE with a composed kit, and for different reasons.
    #[test]
    fn an_untailed_line_agrees_with_no_expectation_whichever_kind_it_is() {
        let untailed_assign = "assign_labor 0 71204 hunt game_deer_07 0.5 2";
        let no_kit_axis = "move_band 0 71204 44 23";
        assert!(kit_failure("drive", untailed_assign, &parse(untailed_assign), "").is_none());
        assert!(kit_failure("drive", no_kit_axis, &parse(no_kit_axis), "").is_none());

        let axis_failure = kit_failure("drive", no_kit_axis, &parse(no_kit_axis), COMPOSED_KIT)
            .expect("a kitless variant cannot satisfy a composed kit");
        assert!(
            axis_failure.contains("carries no kit"),
            "a kitless VARIANT must not report as a dropped tail — the remedies differ: {axis_failure}"
        );
    }

    /// ⛔ **THE BAND-SCOPED VERBS' WORKING AND ROAD FORMS STILL CARRY THE BAND HANDLE**
    /// (`docs/plan_site_crews.md` §2.4). The source grows a material or a leading `road` token, and
    /// the handle must still resolve to the fixture's band id — the gate's own question, asked of the
    /// lines a Groundwork row's pills and a road's Build pill will emit.
    #[test]
    fn a_working_or_road_source_still_names_the_band() {
        const BAND: u64 = 71_204;
        for line in [
            "work_priority 0 71204 44 23 wood low",
            "stop_labor 0 71204 44 23 wood",
            "stop_labor 0 71204 roadwork",
            "stop_labor 0 71204 branch=camp_stores",
            "work_priority 0 71204 route 44 23 normal",
        ] {
            assert!(
                matches!(band_handle(&parse(line)), BandHandle::Named(id) if id == BAND),
                "the band handle must survive the widened source: {line}"
            );
        }
    }

    /// The band's larder in the fixture, in ticks — `21.050001`, and it is adversarial on PURPOSE.
    /// A tenth rounds it UP to `21.1`; flooring it onto the fixed-point grid alone still emits
    /// `21.050001`, which the server's `f32` parse-then-quantise lands one tick ABOVE the pile. Only
    /// an amount that also backs off the 32-bit wire's own rounding survives.
    const HELD_FOOD_TICKS: i64 = 21_050_001;

    fn held_food() -> serde_json::Map<String, Value> {
        let mut held = serde_json::Map::new();
        held.insert(
            sim_runtime::commands::FOOD_CARGO_KEY.to_string(),
            Value::from(HELD_FOOD_TICKS),
        );
        held
    }

    fn manifest_of(line: &str) -> Vec<sim_runtime::TradeCargoItem> {
        match parse(line) {
            CommandPayload::SendTradeExpedition { cargo, .. } => cargo,
            other => panic!("the fixture line must parse as a shipment, got {other:?}"),
        }
    }

    /// **The defect this half of the gate exists for**: a manifest spelled with a ROUNDED amount.
    /// Both spellings below parse, name the right band and carry no kit — every other assertion in
    /// this module is green on them — and both name more provisions than the band holds, so the
    /// server refuses the shipment the compose sheet's own `+` composed.
    #[test]
    fn an_amount_rounded_above_the_pile_is_a_failure() {
        for over in [
            "send_trade_expedition 0 71204 2 71301 food 21.1",
            "send_trade_expedition 0 71204 2 71301 food 21.050001",
        ] {
            let failures = manifest_failures("shipment", over, &manifest_of(over), &held_food());
            assert_eq!(
                failures.len(),
                1,
                "an amount above the pile must be reported: {over}"
            );
            assert!(
                failures[0].contains("the band holds"),
                "the failure must state the pile it exceeded: {}",
                failures[0]
            );
        }
    }

    /// The liveness half — the FLOORED spelling `Main.cargo_wire_amount` emits must pass, or the
    /// assertion above is satisfied by a gate that rejects every shipment.
    #[test]
    fn the_floored_amount_lands_inside_the_pile() {
        let floored = "send_trade_expedition 0 71204 2 71301 food 21.049995";
        assert!(
            manifest_failures("shipment", floored, &manifest_of(floored), &held_food()).is_empty(),
            "the floored amount must survive the server's parse-and-quantise"
        );
    }

    /// ⛔ **A DIPLOMACY LINE THAT NAMES THE DESTINATION'S ENTITY PARSES PERFECTLY**, and is the exact
    /// substitution this gate exists for: the picker holds both numbers and a proposal carries one.
    #[test]
    fn a_destination_entity_in_place_of_its_band_id_is_a_failure() {
        let mut map = serde_json::Map::new();
        map.insert("destination_band_id".into(), Value::from(71_410_u64));
        map.insert("destination_entity".into(), Value::from(910_u64));
        let right = "propose_trade 0 71204 2 71410 give food 5.0 ask material hide 2.0";
        let wrong = "propose_trade 0 71204 2 910 give food 5.0 ask material hide 2.0";
        assert!(diplomacy_field_failures("drive", right, &parse(right), &map).is_empty());
        let failures = diplomacy_field_failures("drive", wrong, &parse(wrong), &map);
        assert_eq!(
            failures.len(),
            1,
            "the entity must be reported: {failures:?}"
        );
        assert!(failures[0].contains("ENTITY"), "{}", failures[0]);
    }

    /// The faction-addressed verbs are checked against what the drive composed, and a drive that stated
    /// nothing is itself a failure (a comparison against nothing passes everything).
    #[test]
    fn a_faction_addressed_line_is_compared_with_the_composed_answer() {
        let line = "answer_dealing 0 14 refuse";
        let mut map = serde_json::Map::new();
        assert!(
            !faction_addressed_failures("drive", line, &parse(line), &map).is_empty(),
            "no expectation stated is a failure"
        );
        map.insert("expected_dealing_id".into(), Value::from(14_u64));
        map.insert("expected_reply".into(), Value::from("refuse"));
        assert!(faction_addressed_failures("drive", line, &parse(line), &map).is_empty());
        map.insert("expected_reply".into(), Value::from("accept"));
        assert_eq!(
            faction_addressed_failures("drive", line, &parse(line), &map).len(),
            1,
            "a refuse where an accept was composed must be reported"
        );
    }

    /// A tail that survives but names the **wrong** kit — the mis-wired-picker case, distinct from
    /// the dropped one and reported as such.
    #[test]
    fn a_line_naming_a_different_kit_is_a_failure_that_names_both() {
        let line = "assign_labor 0 71204 hunt game_deer_07 0.5 2 kit big_game";
        let failure = kit_failure("drive", line, &parse(line), COMPOSED_KIT)
            .expect("a kit that is not the composed one must fail");
        assert!(
            failure.contains("big_game") && failure.contains(COMPOSED_KIT),
            "the failure must name what was sent AND what was wanted: {failure}"
        );
    }
}
