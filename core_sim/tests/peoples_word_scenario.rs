//! ⛔ **THE PEOPLE'S WORD PLAYTEST, OVER THE REAL SOCKETS** (#1062,
//! `core_sim/scenarios/peoples_word_playtest.json`).
//!
//! The built `server` loads the shipped scenario; the built `sim_ai` plays the file's `rivals`
//! entry (faction 1, the `forager` profile) while this test plays the human seat 0 through a
//! connection of its own, with only the commands a player has (`send_trade_expedition`,
//! `answer_dealing`, `propose_treaty`, `end_treaty`, `ready`). It walks the six steps the file's
//! `note` gives the player and asserts each off the frames the seat is sent:
//!
//! 1. offer goods and read the return the rival names;
//! 2. gift until the rival accepts a treaty;
//! 3. let the treaty stand until both peoples' word of each other reads trusted;
//! 4. end the treaty: our word reads doubted at once;
//! 5. repeat the first offer: the return named is smaller;
//! 6. gift the goodwill back above the treaty threshold: the rival still refuses, on the word alone.
//!
//! **Port block**: 45950 (`ai_seat_scenario.rs` 45300/45500, `ai_record_import.rs` 45400,
//! `ai_dealings_scenario.rs` 45600, `war_playtest_scenario.rs` 45700, and the later playtest tests
//! up to 45900).

mod common;

use std::fs;
use std::path::Path;
use std::time::{Duration, Instant};

use common::ai_process::{jsonl, log_tail, sim_ai_binary, strip_ansi};
use common::seat_harness::{spawn_sim_ai, start_server, Link};
use common::war_playtest::{economy_faults, load_world, published};
use serde_json::Value;
use sim_runtime::{
    CommandPayload, DealingReply, FramePayload, OrdersDirective, QueryReply, TradeCargoItem,
    TreatyTermsRequest, WorldSnapshot,
};

const FILE: &str = include_str!("../scenarios/peoples_word_playtest.json");
const FILE_PATH: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/scenarios/peoples_word_playtest.json"
);
const AI_PROFILES_PATH: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../sim_ai/data/ai_profiles.json"
);
const HUMAN_SEAT: u32 = 0;
const RIVAL_SEAT: u32 = 1;
const TEST_PORT_BASE: u16 = 45950;
const LOAD_REQUEST_ID: u64 = 10;
const HUMAN_CLAIM_ID: u64 = 100;
const RIVAL_PROBE_CLAIM_ID: u64 = 200;
const AI_TURNS: u64 = 400;
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_POLL: Duration = Duration::from_millis(50);
/// Ticks any one step is given before the test gives up on it.
const MAX_TICKS_PER_STEP: u64 = 40;
/// The later turn the economy is read again at (the note promises a working economy for 40 turns).
const LATER_ECONOMY_TICK: u64 = 40;
/// The party a trade or a gift goes out with, and the cargo it carries (the file's player holds
/// 60 hide, 30 bone, 60 fibre, 20 stone, 30 wood; the rival holds none of them).
/// Bands each people opens with: the main camp and a small second one, so each holds a tribe
/// (a treaty is between two tribes).
const BANDS_PER_PEOPLE: usize = 2;
const PARTY_WORKERS: u32 = 4;
const CARGO: &[(&str, f32)] = &[("hide", 12.0), ("fibre", 12.0), ("bone", 6.0)];
/// One gift: stone and wood, goods the rival holds none of and the trade cargo does not use, so a
/// gift never changes what the rival's holdings do to the worth of the trade cargo.
const GIFT_CARGO: &[(&str, f32)] = &[("stone", 4.0), ("wood", 4.0)];
/// A gift has landed once the receiver's opinion carries this much more gift credit.
const GIFT_LANDED_EPSILON: f32 = 0.005;
/// A treaty ended by command is gone from the next frames within this many ticks.
const ENDED_WITHIN_TICKS: u64 = 2;
/// The return at step 5 must be at most this share of step 1's for the same cargo.
const WORSE_RETURN_SHARE: f32 = 0.95;
/// Turns the in-process economy check runs (the file promises 40).
const ECONOMY_TURNS: u32 = 45;
/// Gifts a step may send before the test gives up on the goodwill climbing.
const MAX_GIFTS: usize = 12;

fn fold(snapshot: &mut WorldSnapshot, frame: FramePayload) {
    match frame {
        FramePayload::Snapshot(full) => *snapshot = full,
        FramePayload::Delta(delta) => snapshot
            .apply_delta(&delta)
            .unwrap_or_else(|err| panic!("a delta did not apply: {err:?}")),
    }
}

fn rival_claims(log_path: &Path) -> usize {
    let log = fs::read_to_string(log_path).unwrap_or_default();
    strip_ansi(&log)
        .lines()
        .filter(|line| {
            line.contains("seat.claimed") && line.contains(&format!("faction={RIVAL_SEAT}"))
        })
        .count()
}

fn cargo() -> Vec<TradeCargoItem> {
    CARGO
        .iter()
        .map(|(id, amount)| TradeCargoItem {
            id: (*id).to_owned(),
            is_material: true,
            amount: *amount,
        })
        .collect()
}

/// The human seat: its link, its folded view, and the ready-on-every-new-tick rule.
struct Seat {
    link: Link,
    view: WorldSnapshot,
    readied: Option<u64>,
    /// The rival band's id and its camp tile: it never raids, never roams and never splits.
    rival: Option<(u64, u32, u32)>,
}

impl Seat {
    fn ready_if_new(&mut self) {
        let tick = self.view.header.tick;
        if self.readied.is_none_or(|last| tick > last) {
            self.link.write(
                CommandPayload::Orders {
                    faction_id: HUMAN_SEAT,
                    directive: OrdersDirective::Ready,
                },
                "the human's ready",
            );
            self.readied = Some(tick);
        }
    }

    fn step(&mut self) {
        let frame = self.link.next_frame();
        fold(&mut self.view, frame);
        assert!(
            self.view.battles.is_empty(),
            "a battle opened at tick {}: {:?}",
            self.view.header.tick,
            self.view.battles
        );
        if let Some((band, x, y)) = self.rival {
            let camp = self.view.populations.iter().find(|c| c.band_id == band);
            if let Some(camp) = camp {
                assert_eq!(
                    (camp.current_x, camp.current_y),
                    (x, y),
                    "the rival left its camp at tick {}",
                    self.view.header.tick
                );
            }
            let rival_bands = self
                .view
                .populations
                .iter()
                .filter(|c| c.faction == RIVAL_SEAT && !c.is_expedition)
                .count();
            assert_eq!(
                rival_bands, BANDS_PER_PEOPLE,
                "the rival split at tick {}",
                self.view.header.tick
            );
        }
        self.ready_if_new();
    }

    /// Frames until `done` holds; `None` when `MAX_TICKS_PER_STEP` ticks pass first.
    fn until(&mut self, done: impl Fn(&WorldSnapshot) -> bool) -> Option<u64> {
        let end = self.view.header.tick + MAX_TICKS_PER_STEP;
        while self.view.header.tick < end {
            self.step();
            if done(&self.view) {
                return Some(self.view.header.tick);
            }
        }
        None
    }

    fn ticks(&mut self, n: u64) {
        let end = self.view.header.tick + n;
        while self.view.header.tick < end {
            self.step();
        }
    }
}

fn gift_cargo() -> Vec<TradeCargoItem> {
    GIFT_CARGO
        .iter()
        .map(|(id, amount)| TradeCargoItem {
            id: (*id).to_owned(),
            is_material: true,
            amount: *amount,
        })
        .collect()
}

fn goods_load(goods: &sim_runtime::DealingGoodsState) -> f32 {
    goods.food + goods.fodder + goods.materials.iter().map(|m| m.amount).sum::<f32>()
}

#[test]
fn the_peoples_word_walks_from_a_fair_trade_to_a_refused_treaty() {
    let file: Value = serde_json::from_str(FILE).expect("the scenario parses");
    let rival = &file["rivals"][0];
    assert_eq!(rival["faction"], RIVAL_SEAT);
    let profile = rival["profile"].as_str().expect("profile").to_owned();
    let difficulty = rival["difficulty"].as_str().expect("difficulty").to_owned();
    let cuts_word = file["config"]["diplomacy"]["word"]["kept_per_turn"]
        .as_f64()
        .expect("the file raises kept_per_turn");
    assert!(cuts_word > 0.0);
    let profiles: Value =
        serde_json::from_str(&fs::read_to_string(AI_PROFILES_PATH).expect("profiles read"))
            .expect("profiles parse");
    let treaty_goodwill = profiles["profiles"][&profile]["dealings"]["treaty_goodwill"]
        .as_f64()
        .expect("the profile's treaty_goodwill") as f32;

    let server = start_server("peoples_word_scenario", TEST_PORT_BASE, None);
    let sim_ai = sim_ai_binary();
    {
        let mut loader = Link::open(server.ports.command, &server.log_path);
        loader.write(
            CommandPayload::LoadScenario {
                request_id: LOAD_REQUEST_ID,
                path: FILE_PATH.to_owned(),
            },
            "the scenario load",
        );
        match loader.read_reply(LOAD_REQUEST_ID, "the scenario load") {
            QueryReply::ScenarioOp(reply) => {
                assert!(reply.ok, "the scenario was refused: {:?}", reply.refusals)
            }
            other => loader.fail(&format!("the load was answered with {other:?}")),
        }
    }

    let mut human = Link::open(server.ports.command, &server.log_path);
    let claim = human.claim_seat(HUMAN_CLAIM_ID, HUMAN_SEAT);
    assert!(claim.ok, "seat {HUMAN_SEAT}: {}", claim.error);
    let view = human.full_frame_for(server.ports.stream, claim.seat_token);
    let mut seat = Seat {
        link: human,
        view,
        readied: None,
        rival: None,
    };
    let start_tick = seat.view.header.tick;

    // Both bands open as working economies: read the human's off its own frame, the rival's through
    // its own seat before the AI takes it.
    let economy = |frame: &WorldSnapshot, faction: u32, when: &str| {
        let faults = economy_faults(frame, faction, BANDS_PER_PEOPLE);
        assert!(faults.is_empty(), "{when}: faction {faction}: {faults:?}");
    };
    let home_band = seat
        .view
        .populations
        .iter()
        .find(|c| c.faction == HUMAN_SEAT && !c.is_expedition)
        .expect("the human band")
        .band_id;
    economy(&seat.view, HUMAN_SEAT, "load");
    let (rival_band, rival_x, rival_y) = {
        let mut probe = Link::open(server.ports.command, &server.log_path);
        let claim = probe.claim_seat(RIVAL_PROBE_CLAIM_ID, RIVAL_SEAT);
        assert!(claim.ok, "seat {RIVAL_SEAT}: {}", claim.error);
        let frame = probe.full_frame_for(server.ports.stream, claim.seat_token);
        economy(&frame, RIVAL_SEAT, "load");
        let camp = frame
            .populations
            .iter()
            .find(|c| c.faction == RIVAL_SEAT && !c.is_expedition)
            .expect("the rival band");
        (camp.band_id, camp.current_x, camp.current_y)
    };

    let claims_before = rival_claims(&server.log_path);
    let log_dir = server.scratch.dir.join("seat_logs");
    let ai = spawn_sim_ai(
        &sim_ai,
        &server,
        RIVAL_SEAT,
        &[
            "--brain",
            "utility",
            "--profile",
            &profile,
            "--difficulty",
            &difficulty,
        ],
        AI_TURNS,
        Some(&log_dir),
    );
    let deadline = Instant::now() + SEAT_CLAIM_TIMEOUT;
    while rival_claims(&server.log_path) <= claims_before {
        assert!(
            Instant::now() < deadline,
            "the AI never claimed seat {RIVAL_SEAT}\n{}",
            log_tail(&ai.log_path)
        );
        std::thread::sleep(SEAT_CLAIM_POLL);
    }
    seat.rival = Some((rival_band, rival_x, rival_y));
    seat.ready_if_new();
    let context = |what: &str| {
        format!(
            "{what}\n--- sim_ai log ---\n{}\n--- server log ---\n{}",
            log_tail(&ai.log_path),
            log_tail(&server.log_path)
        )
    };

    // ---------------------------------------------------------------- step 1
    let trade = |seat: &mut Seat, offer: bool| {
        seat.link.write(
            CommandPayload::SendTradeExpedition {
                faction_id: HUMAN_SEAT,
                band_id: Some(home_band),
                party_workers: PARTY_WORKERS,
                destination_band_id: rival_band,
                cargo: cargo(),
                kit_id: None,
                offer,
            },
            "a trade party",
        );
    };
    let offer_and_read_return = |seat: &mut Seat, what: &str| -> (u64, f32) {
        trade(seat, true);
        let mut reply = None;
        let tick = seat.until(|v| {
            v.dealings
                .iter()
                .any(|d| d.kind == "reply" && d.sender_faction == RIVAL_SEAT)
        });
        if tick.is_some() {
            reply = seat
                .view
                .dealings
                .iter()
                .find(|d| d.kind == "reply" && d.sender_faction == RIVAL_SEAT)
                .map(|d| (d.id, goods_load(&d.goods_asked)));
        }
        let (id, load) =
            reply.unwrap_or_else(|| panic!("{}", context(&format!("{what}: no reply"))));
        // Decline: nothing moves, so neither people's holdings or goodwill change under the next read.
        seat.link.write(
            CommandPayload::AnswerDealing {
                faction: HUMAN_SEAT,
                dealing_id: id,
                reply: DealingReply::Refuse,
            },
            "the human declines the return",
        );
        let gone = seat.until(|v| !v.dealings.iter().any(|d| d.id == id));
        assert!(
            gone.is_some(),
            "{}",
            context("the declined reply never left the book")
        );
        (id, load)
    };
    let known = |v: &WorldSnapshot| {
        v.goodwill
            .iter()
            .find(|g| g.other_faction == RIVAL_SEAT)
            .cloned()
            .unwrap_or_default()
    };
    let own = |v: &WorldSnapshot| {
        v.own_goodwill
            .iter()
            .find(|g| g.other_faction == RIVAL_SEAT)
            .cloned()
            .unwrap_or_default()
    };
    let treaty_in_force =
        |v: &WorldSnapshot| v.treaties.iter().any(|t| t.other_faction == RIVAL_SEAT);
    let gift_until_trusting = |seat: &mut Seat| -> usize {
        let mut sent = 0;
        while known(&seat.view).total < treaty_goodwill {
            assert!(
                sent < MAX_GIFTS,
                "{}",
                context("the gifts never lifted the goodwill")
            );
            let before = known(&seat.view).gifts;
            seat.link.write(
                CommandPayload::SendTradeExpedition {
                    faction_id: HUMAN_SEAT,
                    band_id: Some(home_band),
                    party_workers: PARTY_WORKERS,
                    destination_band_id: rival_band,
                    cargo: gift_cargo(),
                    kit_id: None,
                    offer: false,
                },
                "a gift party",
            );
            sent += 1;
            seat.until(|v| known(v).gifts > before + GIFT_LANDED_EPSILON)
                .unwrap_or_else(|| panic!("{}", context("a gift never landed")));
        }
        sent
    };
    let propose = |seat: &mut Seat| {
        seat.link.write(
            CommandPayload::ProposeTreaty {
                faction_id: HUMAN_SEAT,
                band_id: Some(home_band),
                destination_band_id: rival_band,
                terms: TreatyTermsRequest {
                    road_rights: true,
                    hospitality: false,
                    bundles: Vec::new(),
                },
            },
            "the treaty proposal",
        );
    };
    let cuts = seat.view.goodwill_cuts.clone();
    assert!(cuts.word_doubted_below < 0.0 && cuts.word_trusted_above > 0.0);

    // ---- step 1: offer goods, read the return the rival names.
    let (_, return_1) = offer_and_read_return(&mut seat, "step 1");
    let step1_tick = seat.view.header.tick;
    let goodwill_1 = known(&seat.view).total;
    assert!(return_1 > 0.0, "the rival named nothing back");
    assert!(
        goodwill_1 < treaty_goodwill,
        "the rival is already friendly before a gift: {goodwill_1}"
    );
    assert!(!treaty_in_force(&seat.view));

    // ---- step 2: gift until the rival accepts a treaty.
    let gifts_a = gift_until_trusting(&mut seat);
    propose(&mut seat);
    let step2_tick = seat
        .until(treaty_in_force)
        .unwrap_or_else(|| panic!("{}", context("the rival never accepted the treaty")));
    assert!(known(&seat.view).total >= treaty_goodwill);

    // ---- step 3: the treaty stands until both words read trusted.
    assert!(known(&seat.view).word_total <= cuts.word_trusted_above);
    let step3_tick = seat
        .until(|v| {
            known(v).word_total > cuts.word_trusted_above
                && own(v).word_total > cuts.word_trusted_above
        })
        .unwrap_or_else(|| panic!("{}", context("both words never read trusted")));
    assert!(treaty_in_force(&seat.view));

    // ---- step 4: end the treaty, our word reads doubted at once.
    let before_end = seat.view.header.tick;
    seat.link.write(
        CommandPayload::EndTreaty {
            faction: HUMAN_SEAT,
            other_faction: RIVAL_SEAT,
        },
        "the human ends the treaty",
    );
    let step4_tick = seat
        .until(|v| !treaty_in_force(v))
        .unwrap_or_else(|| panic!("{}", context("the treaty never ended")));
    assert!(
        step4_tick <= before_end + ENDED_WITHIN_TICKS,
        "the treaty took until {step4_tick} to end (asked at {before_end})"
    );
    assert!(
        known(&seat.view).word_total < cuts.word_doubted_below,
        "our word did not read doubted: {:?}",
        known(&seat.view)
    );

    // ---- step 5: the same offer, a worse return.
    let (_, return_5) = offer_and_read_return(&mut seat, "step 5");
    let step5_tick = seat.view.header.tick;
    let goodwill_5 = known(&seat.view).total;
    assert!(
        goodwill_5 < goodwill_1,
        "goodwill {goodwill_5} is not under step 1's {goodwill_1}"
    );
    assert!(
        return_5 <= return_1 * WORSE_RETURN_SHARE,
        "the return at step 5 ({return_5}) is not clearly under step 1's ({return_1})"
    );

    // ---- step 6: gift the goodwill back above the threshold; the word alone refuses.
    let gifts_b = gift_until_trusting(&mut seat);
    propose(&mut seat);
    let proposed_tick = seat.view.header.tick;
    let refusal = {
        let mut found = None;
        for _ in 0..MAX_TICKS_PER_STEP {
            seat.ticks(1);
            found = jsonl(&log_dir.join("decisions.jsonl"))
                .into_iter()
                .find(|r| {
                    r["specialist"] == "dealings"
                        && r["commands_text"][0].as_str().is_some_and(|line| {
                            line.starts_with("answer_dealing") && line.ends_with("refuse")
                        })
                        && r["reason"]
                            .as_str()
                            .is_some_and(|reason| reason.contains("treaty proposal"))
                });
            if found.is_some() {
                break;
            }
        }
        found.unwrap_or_else(|| panic!("{}", context("the rival logged no refusal")))
    };
    let step6_tick = refusal["tick"].as_u64().expect("the refusal's tick");
    assert!(step6_tick >= proposed_tick);
    let reason = refusal["reason"].as_str().expect("reason");
    assert!(
        reason.contains(">= threshold"),
        "goodwill was not enough on its own: {reason}"
    );
    assert!(
        reason.contains("word") && reason.contains("< threshold"),
        "{reason}"
    );
    assert!(
        !treaty_in_force(&seat.view),
        "the refused treaty is in force"
    );
    assert!(
        known(&seat.view).total >= treaty_goodwill,
        "goodwill fell back under the threshold: {:?}",
        known(&seat.view)
    );
    assert!(known(&seat.view).word_total < cuts.word_doubted_below);

    // ---- the economy still reads as a working one on a later turn.
    while seat.view.header.tick < start_tick + LATER_ECONOMY_TICK {
        seat.step();
    }
    let later = economy_faults(&seat.view, HUMAN_SEAT, BANDS_PER_PEOPLE);
    assert!(
        later.is_empty(),
        "human economy at tick {}: {later:?}",
        seat.view.header.tick
    );

    eprintln!(
        "peoples_word: loaded {start_tick}; step1 {step1_tick} (return {return_1}, goodwill {goodwill_1:.3}); \
         step2 {step2_tick} ({gifts_a} gift); step3 {step3_tick}; step4 {step4_tick}; \
         step5 {step5_tick} (return {return_5}, goodwill {goodwill_5:.3}); \
         step6 {step6_tick} ({gifts_b} gifts)"
    );
}

/// The shipped file's two bands each hold a working economy for the whole stretch the playtest
/// runs, with no command: no idle hand, no bare-handed row, no kit short, income over need. The
/// rival's frame is read through its own viewer, since the human's frame carries no income of it.
#[test]
fn both_bands_hold_a_working_economy_for_forty_turns() {
    let mut app = load_world(FILE);
    for turn in 0..=ECONOMY_TURNS {
        if turn > 0 {
            core_sim::run_turn(&mut app);
        }
        for faction in [HUMAN_SEAT, RIVAL_SEAT] {
            app.world
                .insert_resource(core_sim::ViewerFaction(core_sim::FactionId(faction)));
            let frame = published(&mut app);
            let faults = economy_faults(&frame, faction, BANDS_PER_PEOPLE);
            assert!(
                faults.is_empty(),
                "faction {faction} at turn {turn}: {faults:?}"
            );
        }
    }
}
