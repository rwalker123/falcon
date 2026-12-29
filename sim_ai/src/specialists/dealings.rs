//! **`Dealings`** — the seat answers what other peoples send it (`docs/plan_early_diplomacy.md` §1,
//! §4). Every pending dealing addressed to this people is answered every turn it is still open,
//! with `answer_dealing`; silence refuses it, so an AI that did not answer would leave a human's
//! party standing in its camp until the wait ran out.
//!
//! - **An offer** (a party arrived with goods and waits) is accepted, and the AI names the return:
//!   goods from its **surplus** — what its receiving band holds the most of, by load — sized so the
//!   return's load is `return_fairness × trade_factor × worth(cargo)`, the cargo's worth to the AI by the sim's own
//!   formula (`sim_runtime::worth`) on the AI's own holdings. The sender is assumed to hold none of
//!   what it is given back, so the return counts at its full load. Never food while the band's
//!   runway is under `food_runway_floor_turns`; never more than the party can carry home
//!   (`party_workers × carry_per_worker`) nor more than the band holds. A return nothing can fill
//!   is an empty one: the gift is still accepted.
//!   **A gift** (`terms == "gift"`: a shipment sent without `offer`, a scout's `give`) that clears the
//!   floor is accepted with an empty return — a gift brings nothing back; only an offer is priced.
//!   **A shipment it does not want is refused outright**: when the cargo's worth to the AI, as a
//!   share of the cargo's full load (the same sum with nothing held), is under `dealings.want_floor`
//!   — it already holds plenty of what is offered — or the cargo is empty, the answer is a refusal
//!   and no return is named. The return's pricing is untouched.
//! - **A proposal or a counter** (the terms are written: what the shipper sends, what it asks back)
//!   is accepted when `worth_received × trade_factor >= worth_given`, `trade_factor = max(1 + goodwill, dealings.hostile_trade_factor)`, the worth to
//!   the AI of each leg on its own holdings; otherwise refused. No AI counters yet. A leg the AI
//!   cannot cover from its band's holdings is refused rather than accepted into a failed answer.
//! - **A treaty proposal** (`docs/plan_early_diplomacy.md` §3, the terms asked for) is accepted
//!   when this people's own goodwill toward the proposer is at least `dealings.treaty_goodwill`
//!   AND its word record of the proposer is at least `dealings.treaty_word`, refused otherwise. The terms are not weighed: a people that likes you enough takes road
//!   rights, hospitality and agreed trade as written. No AI counters, proposes or ends a treaty.
//!
//! - **A warn-off dealing** (`docs/plan_warn_off.md` §6): a **demand** to leave a source is
//!   answered by the share of the working band's food income the source gives
//!   (`dealings.demand_minor_share`) and the strength of the demander — leave, refuse, or pay to
//!   stay from the surplus (`CounterStay`); a **pay-to-stay offer** is accepted when what it pays
//!   is worth, to this people, at least `dealings.stay_price_share` of the source's sustained food
//!   over the turns; **peace** is accepted unless the plan is attacking that people.
//!
//! **A duty, not a bid.** An answer spends no worker and claims no row, band or move, so it is a
//! standing proposal (`Proposal::standing`): paid first, before any bid is weighed, and never
//! outscored by one. The intent is `dealings:answer:<id>`; the `reason` carries the worth numbers,
//! so `decisions.jsonl` shows what the AI judged.
//!
//! **What it reads off its own frame:** the dealing rows addressed to it (`snapshot.dealings`,
//! including an offer's `party_workers`), its receiving band's holdings and runway
//! (`stores`, `fodder_store`, `material_batches`, `turns_of_food`), the pack echoes
//! (`carry_per_worker` and the two goods weights), and its own live opinion of the sender
//! (`snapshot.own_goodwill`).

use std::collections::BTreeMap;

use sim_runtime::{
    worth, CommandPayload, DealingGoodsState, DealingReply, DealingState, GoodAmount,
    PopulationCohortState, TradeCargoItem, WarnSourceState, FIXED_POINT_SCALE, FODDER_CARGO_KEY,
    FOOD_CARGO_KEY, WARN_SOURCE_HERD, WARN_SOURCE_TILE,
};

use super::targeting::{is_friend, Targeting};
use super::warn_off::income_share;
use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_DEALINGS};
use crate::ground::{herd_sustained, patch_sustained_food, GroundReadings};
use crate::orchestrator::{Plan, WarAim};
use crate::profile::DealingsLevers;
use crate::view::{SeatMemory, SeatView};

/// The intent class of an answer (`dealings:answer:<id>`).
pub const INTENT_ANSWER: &str = "answer";
/// An answer is a duty and is weighed at face value; the score only orders the log.
pub const ANSWER_SCORE: f32 = 1.0;

/// `DealingState::terms` of a gift: the sender gave it away, so the answer takes nothing back.
pub const TERMS_GIFT: &str = "gift";
/// The dealing kinds on the wire (`DealingState::kind`).
pub const KIND_OFFER: &str = "offer";
pub const KIND_PROPOSAL: &str = "proposal";
pub const KIND_COUNTER: &str = "counter";
pub const KIND_TREATY_PROPOSAL: &str = "treaty_proposal";
/// The warn-off dealing kinds (`DealingState::kind`).
pub const KIND_DEMAND: &str = "demand";
pub const KIND_STAY_OFFER: &str = "stay_offer";
pub const KIND_PEACE: &str = "peace";

/// One unit of food is the load currency's numéraire (`carry.rs`): every other good's weight is
/// stated against it.
pub const FOOD_LOAD_WEIGHT: f32 = 1.0;
/// Amounts the AI names are rounded **down** to a whole number of these steps per unit (hundredths),
/// so a figure that crossed the wire as `f32` never exceeds what the band holds once the sim reads it
/// back as fixed-point.
const AMOUNT_STEPS_PER_UNIT: f32 = 100.0;
/// A return is filled until the load it still owes is under this — below it the rounding step above
/// is the only thing left.
const LOAD_EPSILON: f32 = 1e-4;

/// **A good, as the judgement sees it** — food and hay are two accounts, and each material id a
/// third, never summed with another.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
enum Good {
    Food,
    Fodder,
    Material(String),
}

/// **A bundle of goods by account** — a dealing's leg or a band's holdings.
#[derive(Debug, Clone, Default, PartialEq)]
struct Bundle {
    food: f32,
    fodder: f32,
    materials: BTreeMap<String, f32>,
}

impl Bundle {
    /// A leg off the wire; each material's quality batches sum by amount within that material.
    fn of_goods(goods: &DealingGoodsState) -> Self {
        let mut bundle = Self {
            food: goods.food,
            fodder: goods.fodder,
            materials: BTreeMap::new(),
        };
        for batch in &goods.materials {
            *bundle
                .materials
                .entry(batch.material_id.clone())
                .or_default() += batch.amount;
        }
        bundle
    }

    /// What the band holds, off its own cohort row.
    fn held_by(band: &PopulationCohortState) -> Self {
        let mut bundle = Self {
            food: band
                .stores
                .iter()
                .filter(|store| store.item == FOOD_CARGO_KEY)
                .map(|store| store.quantity as f32 / FIXED_POINT_SCALE as f32)
                .sum(),
            fodder: band.fodder_store,
            materials: BTreeMap::new(),
        };
        for batch in &band.material_batches {
            *bundle
                .materials
                .entry(batch.material_id.clone())
                .or_default() += batch.amount;
        }
        bundle
    }

    fn amount(&self, good: &Good) -> f32 {
        match good {
            Good::Food => self.food,
            Good::Fodder => self.fodder,
            Good::Material(id) => self.materials.get(id).copied().unwrap_or_default(),
        }
    }

    /// Every good this bundle names, in a fixed order.
    fn goods(&self) -> Vec<Good> {
        let mut goods = vec![Good::Food, Good::Fodder];
        goods.extend(self.materials.keys().cloned().map(Good::Material));
        goods
    }

    fn is_empty(&self) -> bool {
        self.food <= 0.0 && self.fodder <= 0.0 && self.materials.values().all(|&m| m <= 0.0)
    }
}

/// **The load of one unit of each good**, in the one carry currency: food `1.0`, fodder the band's own
/// echo of the sim's lever (`expedition_trade_fodder_carry_weight`), and each material its own weight
/// off the frame's catalog (`MaterialDefState::carry_weight`, `materials.json` `weight`).
#[derive(Debug, Clone, PartialEq)]
struct Weights {
    fodder: f32,
    materials: BTreeMap<String, f32>,
}

impl Weights {
    fn of(band: &PopulationCohortState, view: &SeatView) -> Self {
        Self {
            fodder: band.expedition_trade_fodder_carry_weight,
            materials: view
                .snapshot
                .materials
                .iter()
                .map(|def| (def.id.clone(), def.carry_weight))
                .collect(),
        }
    }

    fn of_good(&self, good: &Good) -> f32 {
        match good {
            Good::Food => FOOD_LOAD_WEIGHT,
            Good::Fodder => self.fodder,
            Good::Material(id) => self.materials.get(id).copied().unwrap_or_else(|| {
                // The catalog is the whole roster; a miss is a frame bug, and an AI seat must not
                // crash on it, so it is logged and priced at 0.
                tracing::warn!(material = %id, "material missing from the frame's catalog; weighing it 0");
                0.0
            }),
        }
    }
}

/// **`Σ load × amount / (amount + held)` over a leg's goods** — the sim's formula
/// (`sim_runtime::worth`), on the holdings of the people judging it.
fn worth_of(leg: &Bundle, held: &Bundle, weights: &Weights) -> f32 {
    let goods: Vec<GoodAmount> = leg
        .goods()
        .iter()
        .map(|good| {
            let amount = leg.amount(good);
            GoodAmount {
                load: weights.of_good(good) * amount,
                amount,
                held: held.amount(good),
            }
        })
        .collect();
    worth(&goods)
}

/// Round an amount down to a whole number of [`AMOUNT_STEPS_PER_UNIT`] steps.
fn floor_to_step(amount: f32) -> f32 {
    (amount * AMOUNT_STEPS_PER_UNIT).floor() / AMOUNT_STEPS_PER_UNIT
}

/// **The return an offer is paid back with**: goods from the band's surplus — the goods it holds the
/// most load of, first — until the return's load is `target_load` or the party's `cap_load` or the
/// band's holdings run out. Food is left out when `allow_food` is false. Empty when nothing fills it.
fn size_return(
    held: &Bundle,
    weights: &Weights,
    target_load: f32,
    cap_load: f32,
    allow_food: bool,
) -> Vec<TradeCargoItem> {
    let mut candidates: Vec<(Good, f32, f32)> = held
        .goods()
        .into_iter()
        .filter(|good| allow_food || *good != Good::Food)
        .map(|good| {
            let weight = weights.of_good(&good);
            let amount = held.amount(&good);
            (good, weight, amount)
        })
        .filter(|(_, weight, amount)| *weight > 0.0 && *amount > 0.0)
        .collect();
    // The surplus first: the most load held, then the key so the order is a fixed one.
    candidates.sort_by(|a, b| {
        (b.1 * b.2)
            .total_cmp(&(a.1 * a.2))
            .then_with(|| a.0.cmp(&b.0))
    });
    let mut owed = target_load.min(cap_load);
    let mut returned = Vec::new();
    for (good, weight, amount) in candidates {
        if owed <= LOAD_EPSILON {
            break;
        }
        let named = floor_to_step(amount.min(owed / weight));
        if named <= 0.0 {
            continue;
        }
        owed -= named * weight;
        returned.push(match good {
            Good::Food => TradeCargoItem {
                id: FOOD_CARGO_KEY.to_owned(),
                is_material: false,
                amount: named,
            },
            Good::Fodder => TradeCargoItem {
                id: FODDER_CARGO_KEY.to_owned(),
                is_material: false,
                amount: named,
            },
            Good::Material(id) => TradeCargoItem {
                id,
                is_material: true,
                amount: named,
            },
        });
    }
    returned
}

/// A cargo line as the log reads it: `food 1.20 material hide 0.50`.
fn cargo_text(items: &[TradeCargoItem]) -> String {
    if items.is_empty() {
        return "nothing".to_owned();
    }
    items
        .iter()
        .map(|item| {
            if item.is_material {
                format!("material {} {:.2}", item.id, item.amount)
            } else {
                format!("{} {:.2}", item.id, item.amount)
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// Does the band hold every account a leg names?
fn covers(held: &Bundle, leg: &Bundle) -> bool {
    leg.goods()
        .iter()
        .all(|good| held.amount(good) >= leg.amount(good))
}

/// **The load of the goods a return may be paid from**: every good held, food only when `allow_food`.
fn surplus_load(held: &Bundle, weights: &Weights, allow_food: bool) -> f32 {
    held.goods()
        .into_iter()
        .filter(|good| allow_food || *good != Good::Food)
        .map(|good| weights.of_good(&good) * held.amount(&good))
        .sum()
}

/// A bundle as cargo lines, for the log.
fn bundle_items(bundle: &Bundle) -> Vec<TradeCargoItem> {
    bundle
        .goods()
        .into_iter()
        .filter(|good| bundle.amount(good) > 0.0)
        .map(|good| match good {
            Good::Food => TradeCargoItem {
                id: FOOD_CARGO_KEY.to_owned(),
                is_material: false,
                amount: bundle.amount(&good),
            },
            Good::Fodder => TradeCargoItem {
                id: FODDER_CARGO_KEY.to_owned(),
                is_material: false,
                amount: bundle.amount(&good),
            },
            Good::Material(id) => {
                let amount = bundle.amount(&Good::Material(id.clone()));
                TradeCargoItem {
                    id,
                    is_material: true,
                    amount,
                }
            }
        })
        .collect()
}

pub struct Dealings {
    faction: u32,
    levers: DealingsLevers,
    /// The shared strength reading: who is stronger than this people.
    targeting: Targeting,
}

impl Dealings {
    pub fn new(faction: u32, levers: DealingsLevers, targeting: Targeting) -> Self {
        Self {
            faction,
            levers,
            targeting,
        }
    }

    /// This people's live opinion of `other`, `0` where it holds none (`snapshot.own_goodwill` has
    /// a row only for a people it holds an entry about).
    fn goodwill_toward(view: &SeatView, other: u32) -> f32 {
        view.snapshot
            .own_goodwill
            .iter()
            .find(|row| row.other_faction == other)
            .map_or(0.0, |row| row.total)
    }

    /// This people's record of `other`'s kept, broken and unpaid promises (the row's `word_total`),
    /// `0` where it holds none.
    fn word_toward(view: &SeatView, other: u32) -> f32 {
        view.snapshot
            .own_goodwill
            .iter()
            .find(|row| row.other_faction == other)
            .map_or(0.0, |row| row.word_total)
    }

    /// **What a trade is worth to this people, against an even one**: `max(1 + goodwill, floor)`.
    /// One function for every trade answer, so an offer's return and a proposal's verdict cannot
    /// disagree; the floor (`dealings.hostile_trade_factor`) is why no opinion makes a trade
    /// impossible.
    fn trade_factor(&self, goodwill: f32) -> f32 {
        (1.0 + goodwill).max(self.levers.hostile_trade_factor)
    }

    fn answer(
        &self,
        view: &SeatView,
        plan: &Plan,
        memory: &SeatMemory,
        dealing: &DealingState,
    ) -> Option<Proposal> {
        let band = view
            .own_bands(self.faction)
            .find(|band| band.band_id == dealing.receiver_band)?;
        let held = Bundle::held_by(band);
        let weights = Weights::of(band, view);
        let (reply, reason) = match dealing.kind.as_str() {
            KIND_OFFER => self.answer_offer(view, dealing, band, &held, &weights),
            KIND_PROPOSAL | KIND_COUNTER => self.answer_terms(view, dealing, &held, &weights),
            KIND_TREATY_PROPOSAL => self.answer_treaty(view, dealing),
            KIND_DEMAND => {
                let working = self.working_band(view, &dealing.source).unwrap_or(band);
                self.answer_demand(view, dealing, band, working, &held, &weights)
            }
            KIND_STAY_OFFER => self.answer_stay_offer(view, memory, dealing, band, &held, &weights),
            KIND_PEACE => self.answer_peace(view, plan, dealing),
            _ => return None,
        };
        let commands = vec![CommandPayload::AnswerDealing {
            faction: self.faction,
            dealing_id: dealing.id,
            reply,
        }];
        Some(Proposal {
            commands,
            intent: intent_key(SPECIALIST_DEALINGS, INTENT_ANSWER, dealing.id),
            score: ANSWER_SCORE,
            cost: Cost::default(),
            reason,
            memo: None,
            standing: true,
        })
    }

    fn answer_offer(
        &self,
        view: &SeatView,
        dealing: &DealingState,
        band: &PopulationCohortState,
        held: &Bundle,
        weights: &Weights,
    ) -> (DealingReply, String) {
        let cargo = Bundle::of_goods(&dealing.goods_sent);
        let cargo_worth = worth_of(&cargo, held, weights);
        // **A shipment this people does not want is refused outright**: its worth to us, as a share
        // of its full load (the same sum with nothing held), under `want_floor`. An empty cargo has
        // no share to clear a floor with.
        let cargo_load: f32 = cargo
            .goods()
            .iter()
            .map(|good| weights.of_good(good) * cargo.amount(good))
            .sum();
        let share = if cargo_load > 0.0 {
            cargo_worth / cargo_load
        } else {
            0.0
        };
        if self.levers.want_floor > 0.0 && (cargo_load <= 0.0 || share < self.levers.want_floor) {
            let reason = format!(
                "offer {}: cargo worth {:.3} of load {:.3} (share {:.3} < floor {:.3}): refuse",
                dealing.id, cargo_worth, cargo_load, share, self.levers.want_floor,
            );
            return (DealingReply::Refuse, reason);
        }
        // **A gift takes nothing back**: accept it bare. Only an offer is priced.
        if dealing.terms == TERMS_GIFT {
            let reason = format!(
                "offer {}: a gift, cargo worth {:.3} of load {:.3} (share {:.3} >= floor {:.3}): \
                 accept, no return",
                dealing.id, cargo_worth, cargo_load, share, self.levers.want_floor,
            );
            return (
                DealingReply::Accept {
                    returned: Vec::new(),
                },
                reason,
            );
        }
        let goodwill = Self::goodwill_toward(view, dealing.sender_faction);
        let factor = self.trade_factor(goodwill);
        let target = self.levers.return_fairness * factor * cargo_worth;
        let cap = dealing.party_workers as f32 * band.carry_per_worker;
        let allow_food = band.turns_of_food >= self.levers.food_runway_floor_turns;
        let returned = size_return(held, weights, target, cap, allow_food);
        let load: f32 = returned
            .iter()
            .map(|item| {
                let good = if item.is_material {
                    Good::Material(item.id.clone())
                } else if item.id == FODDER_CARGO_KEY {
                    Good::Fodder
                } else {
                    Good::Food
                };
                weights.of_good(&good) * item.amount
            })
            .sum();
        let reason = format!(
            "offer {}: cargo worth {:.3} to us; fairness {:.2} x trade factor {:.2} (goodwill {:+.3}) \
             -> return load {:.3} of {:.3} \
             (party cap {:.2}, runway {:.1}t {} floor {:.1}t): return {}",
            dealing.id,
            cargo_worth,
            self.levers.return_fairness,
            factor,
            goodwill,
            load,
            target,
            cap,
            band.turns_of_food,
            if allow_food { ">=" } else { "<" },
            self.levers.food_runway_floor_turns,
            cargo_text(&returned),
        );
        (DealingReply::Accept { returned }, reason)
    }

    /// **A treaty proposal is taken when the AI's own goodwill toward the proposer reaches
    /// `dealings.treaty_goodwill`**, and refused otherwise.
    fn answer_treaty(&self, view: &SeatView, dealing: &DealingState) -> (DealingReply, String) {
        let goodwill = Self::goodwill_toward(view, dealing.sender_faction);
        let word = Self::word_toward(view, dealing.sender_faction);
        let trusted = goodwill >= self.levers.treaty_goodwill;
        let kept = word >= self.levers.treaty_word;
        let accept = trusted && kept;
        let reason = format!(
            "treaty proposal {}: goodwill toward faction {} {:+.3} {} threshold {:+.3}, word {:+.3} {} threshold {:+.3}: {}",
            dealing.id,
            dealing.sender_faction,
            goodwill,
            if trusted { ">=" } else { "<" },
            self.levers.treaty_goodwill,
            word,
            if kept { ">=" } else { "<" },
            self.levers.treaty_word,
            if accept { "accept" } else { "refuse" },
        );
        let reply = if accept {
            DealingReply::Accept {
                returned: Vec::new(),
            }
        } else {
            DealingReply::Refuse
        };
        (reply, reason)
    }

    /// **The turns a stay contract runs**: the dealing's own, else `diplomacy.stay.default_turns`
    /// off the frame's warn-off section.
    fn stay_turns(view: &SeatView, dealing: &DealingState) -> u32 {
        if dealing.stay_turns > 0 {
            dealing.stay_turns
        } else {
            view.snapshot.warn_off.stay_default_turns
        }
    }

    /// **A source's food per turn as a pay-to-stay price reads it**: a patch's Best-floor
    /// regrowth, a herd's sustained line off the crew-take curve cached for `band`
    /// ([`patch_sustained_food`], [`herd_sustained`] — the reading `ground.rs` sites carry); `0`
    /// for a deposit, a source the frame does not carry, or a herd with no curve.
    fn sustained_food(
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        source: &WarnSourceState,
    ) -> f32 {
        match source.kind {
            WARN_SOURCE_TILE => view
                .patch_at(crate::geometry::Tile::new(source.x, source.y))
                .map_or(0.0, patch_sustained_food),
            WARN_SOURCE_HERD => view
                .snapshot
                .herds
                .iter()
                .find(|herd| herd.id == source.herd_id)
                .map_or(0.0, |herd| herd_sustained(memory, band, herd).0),
            _ => 0.0,
        }
    }

    /// **The band of ours actually working `source`**: the one whose rows give the most food from
    /// it (ties to the lower band id). A demand or a stay offer is addressed to the band the other
    /// people met, which need not be the band whose food the source feeds; `None` when no band of
    /// ours works it.
    fn working_band<'v>(
        &self,
        view: &'v SeatView,
        source: &WarnSourceState,
    ) -> Option<&'v PopulationCohortState> {
        view.own_bands(self.faction)
            .filter(|band| crate::specialists::warn_off::works_source(band, source))
            .max_by(|a, b| {
                let a_food = crate::specialists::warn_off::food_on_source(a, source);
                let b_food = crate::specialists::warn_off::food_on_source(b, source);
                a_food
                    .total_cmp(&b_food)
                    .then_with(|| b.band_id.cmp(&a.band_id))
            })
    }

    /// **A demand to leave a source**: by the share of the working band's food the source gives
    /// and who the demander is. A minor source is left to a stronger people or a friend and
    /// refused to any other; a source that matters is refused to a people that is not stronger, and
    /// to a stronger one it is paid for from the surplus, or left when the surplus cannot reach the
    /// price.
    fn answer_demand(
        &self,
        view: &SeatView,
        dealing: &DealingState,
        band: &PopulationCohortState,
        working: &PopulationCohortState,
        held: &Bundle,
        weights: &Weights,
    ) -> (DealingReply, String) {
        let demander = dealing.sender_faction;
        let share = income_share(working, &dealing.source);
        let stronger = self.targeting.is_stronger(view, demander);
        let friend = is_friend(view, demander, self.levers.treaty_goodwill);
        let leave = || DealingReply::Accept {
            returned: Vec::new(),
        };
        let head = format!(
            "demand {}: source gives {:.3} of band {}'s steady food (minor under {:.3}); faction {} {}{}",
            dealing.id,
            share,
            working.band_id,
            self.levers.demand_minor_share,
            demander,
            if stronger { "stronger" } else { "not stronger" },
            if friend { ", a friend" } else { "" },
        );
        if share < self.levers.demand_minor_share {
            return if stronger || friend {
                (leave(), format!("{head}: leave"))
            } else {
                (DealingReply::Refuse, format!("{head}: refuse"))
            };
        }
        if !stronger {
            return (DealingReply::Refuse, format!("{head}: refuse"));
        }
        let turns = Self::stay_turns(view, dealing);
        let food = crate::specialists::warn_off::food_on_source(working, &dealing.source);
        let price = self.levers.stay_price_share * food * turns as f32;
        let allow_food = band.turns_of_food >= self.levers.food_runway_floor_turns;
        if turns == 0 || price <= 0.0 || surplus_load(held, weights, allow_food) < price {
            return (
                leave(),
                format!("{head}: leave (the surplus cannot reach a stay price of {price:.3})"),
            );
        }
        let pay = size_return(held, weights, price, f32::INFINITY, allow_food);
        let reason = format!(
            "{head}: pay to stay {turns} turns, price {:.3} x {food:.3} x {turns} = {price:.3}: {}",
            self.levers.stay_price_share,
            cargo_text(&pay),
        );
        (DealingReply::CounterStay { turns, pay }, reason)
    }

    /// **An offer to pay to stay on a source.** This people judges it as a demander: accepted
    /// when what it pays is worth to this people, times its trade factor, at least
    /// `stay_price_share` of the source's sustained food over the turns. When this people is the
    /// payer (a counter to its own offer) it accepts only when its surplus covers the pay.
    fn answer_stay_offer(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        dealing: &DealingState,
        band: &PopulationCohortState,
        held: &Bundle,
        weights: &Weights,
    ) -> (DealingReply, String) {
        let working = self.working_band(view, &dealing.source).unwrap_or(band);
        let pay = Bundle::of_goods(&dealing.pay_goods);
        let turns = Self::stay_turns(view, dealing);
        let accept_or_refuse = |accept: bool| {
            if accept {
                DealingReply::Accept {
                    returned: Vec::new(),
                }
            } else {
                DealingReply::Refuse
            }
        };
        if dealing.payer_faction == self.faction {
            let allow_food = band.turns_of_food >= self.levers.food_runway_floor_turns;
            let covered = covers(held, &pay) && (allow_food || pay.food <= 0.0);
            let reason = format!(
                "stay offer {}: we pay {} for {turns} turns, surplus {}: {}",
                dealing.id,
                cargo_text(&bundle_items(&pay)),
                if covered {
                    "covers it"
                } else {
                    "does not cover it"
                },
                if covered { "accept" } else { "refuse" },
            );
            return (accept_or_refuse(covered), reason);
        }
        let goodwill = Self::goodwill_toward(view, dealing.sender_faction);
        let factor = self.trade_factor(goodwill);
        let worth_paid = worth_of(&pay, held, weights) * factor;
        let sustained = Self::sustained_food(view, memory, working, &dealing.source);
        let price = self.levers.stay_price_share * sustained * turns as f32;
        let accept = worth_paid >= price;
        let reason = format!(
            "stay offer {}: pay worth {:.3} x trade factor {:.2} (goodwill {:+.3}) = {:.3} {} price {:.3} \
             ({:.3} x sustained food {:.3} x {turns} turns): {}",
            dealing.id,
            worth_of(&pay, held, weights),
            factor,
            goodwill,
            worth_paid,
            if accept { ">=" } else { "<" },
            price,
            self.levers.stay_price_share,
            sustained,
            if accept { "accept" } else { "refuse" },
        );
        (accept_or_refuse(accept), reason)
    }

    /// **Peace** is accepted, unless the plan's war goal is an attack on a band of that people.
    fn answer_peace(
        &self,
        view: &SeatView,
        plan: &Plan,
        dealing: &DealingState,
    ) -> (DealingReply, String) {
        let attacking = plan.war_goals().is_some_and(|goals| match goals.aim {
            WarAim::Attack { band } => view
                .band(band)
                .is_some_and(|target| target.faction == dealing.sender_faction),
            WarAim::Defend => false,
        });
        let reply = if attacking {
            DealingReply::Refuse
        } else {
            DealingReply::Accept {
                returned: Vec::new(),
            }
        };
        let reason = format!(
            "peace {}: faction {} {}: {}",
            dealing.id,
            dealing.sender_faction,
            if attacking {
                "is the plan's target"
            } else {
                "is not the plan's target"
            },
            if attacking { "refuse" } else { "accept" },
        );
        (reply, reason)
    }

    fn answer_terms(
        &self,
        view: &SeatView,
        dealing: &DealingState,
        held: &Bundle,
        weights: &Weights,
    ) -> (DealingReply, String) {
        // The legs are stated from the shipper's point of view. This people is the shipper only on a
        // counter of a proposal it made; otherwise it is the consignee: it receives what the shipper
        // sends and gives what the shipper asks back.
        let shipper_is_us = dealing.shipper_band == dealing.receiver_band;
        let (received, given) = if shipper_is_us {
            (&dealing.goods_asked, &dealing.goods_sent)
        } else {
            (&dealing.goods_sent, &dealing.goods_asked)
        };
        let received = Bundle::of_goods(received);
        let given = Bundle::of_goods(given);
        let goodwill = Self::goodwill_toward(view, dealing.sender_faction);
        let worth_received = worth_of(&received, held, weights);
        let worth_given = worth_of(&given, held, weights);
        let factor = self.trade_factor(goodwill);
        let weighed = worth_received * factor;
        let covered = covers(held, &given);
        let accept =
            covered && weighed >= worth_given && !(received.is_empty() && given.is_empty());
        let reason = format!(
            "{} {}: worth received {:.3} x trade factor {:.2} (goodwill {:+.3}) = {:.3} {} worth given {:.3}{}: {}",
            dealing.kind,
            dealing.id,
            worth_received,
            factor,
            goodwill,
            weighed,
            if weighed >= worth_given { ">=" } else { "<" },
            worth_given,
            if covered { "" } else { " (cannot cover the ask)" },
            if accept { "accept" } else { "refuse" },
        );
        let reply = if accept {
            DealingReply::Accept {
                returned: Vec::new(),
            }
        } else {
            DealingReply::Refuse
        };
        (reply, reason)
    }
}

impl Specialist for Dealings {
    fn id(&self) -> SpecialistId {
        SPECIALIST_DEALINGS
    }

    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let proposals = view
            .snapshot
            .dealings
            .iter()
            .filter(|dealing| dealing.receiver_faction == self.faction)
            .filter_map(|dealing| self.answer(view, plan, memory, dealing))
            .collect();
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile::AiProfiles;
    use sim_runtime::{
        CohortStoreState, GoodwillState, MaterialBatchState, MaterialDefState, WorldSnapshot,
    };

    const FACTION: u32 = 2;
    const SENDER: u32 = 1;
    const AI_BAND: u64 = 9001;
    const SENDER_BAND: u64 = 7001;
    const FODDER_WEIGHT: f32 = 0.5;
    const MATERIAL_WEIGHT: f32 = 1.0;
    /// The materials the fixture frame's catalog carries, each at [`MATERIAL_WEIGHT`].
    const FIXTURE_MATERIALS: [&str; 3] = ["bone", "fibre", "hide"];
    const PER_WORKER_CARRY: f32 = 7.0;
    /// The opening `dealings.want_floor`.
    const WANT_FLOOR: f32 = 0.1;
    /// The opening `dealings.demand_minor_share` and `dealings.stay_price_share`.
    const DEMAND_MINOR_SHARE: f32 = 0.15;
    const STAY_PRICE_SHARE: f32 = 0.25;
    const FIGHT_ODDS: f32 = 1.5;

    fn levers() -> DealingsLevers {
        DealingsLevers {
            return_fairness: 1.0,
            food_runway_floor_turns: 10.0,
            want_floor: WANT_FLOOR,
            treaty_goodwill: 0.2,
            treaty_word: -0.2,
            hostile_trade_factor: 0.25,
            demand_minor_share: DEMAND_MINOR_SHARE,
            stay_price_share: STAY_PRICE_SHARE,
            demand_want_share: 0.25,
            demand_rest_turns: 10,
            peace_after_turns: 10,
            envoy_workers: 1,
        }
    }

    fn targeting() -> Targeting {
        Targeting::new(FACTION, AiProfiles::builtin().tuning.war(), FIGHT_ODDS)
    }

    fn materials(rows: &[(&str, f32)]) -> Vec<MaterialBatchState> {
        rows.iter()
            .map(|(id, amount)| MaterialBatchState {
                material_id: (*id).to_owned(),
                amount: *amount,
                ..Default::default()
            })
            .collect()
    }

    /// The AI's receiving band: holds `food` provisions, `fodder` hay and the given materials.
    fn ai_band(food: f32, fodder: f32, held: &[(&str, f32)], runway: f32) -> PopulationCohortState {
        PopulationCohortState {
            faction: FACTION,
            band_id: AI_BAND,
            stores: vec![CohortStoreState {
                item: FOOD_CARGO_KEY.to_owned(),
                quantity: (food * FIXED_POINT_SCALE as f32) as i64,
            }],
            fodder_store: fodder,
            material_batches: materials(held),
            turns_of_food: runway,
            carry_per_worker: PER_WORKER_CARRY,
            expedition_trade_fodder_carry_weight: FODDER_WEIGHT,
            ..Default::default()
        }
    }

    fn goods(food: f32, fodder: f32, rows: &[(&str, f32)]) -> DealingGoodsState {
        DealingGoodsState {
            food,
            fodder,
            materials: materials(rows),
        }
    }

    fn an_offer(id: u64, cargo: DealingGoodsState, party_workers: u32) -> DealingState {
        DealingState {
            id,
            kind: KIND_OFFER.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            goods_sent: cargo,
            goods_asked: DealingGoodsState::default(),
            turns_left: 3,
            shipper_band: 0,
            party_workers,
            ..Default::default()
        }
    }

    fn a_proposal(id: u64, sends: DealingGoodsState, asks: DealingGoodsState) -> DealingState {
        DealingState {
            id,
            kind: KIND_PROPOSAL.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            goods_sent: sends,
            goods_asked: asks,
            turns_left: 3,
            shipper_band: SENDER_BAND,
            party_workers: 2,
            ..Default::default()
        }
    }

    fn a_treaty_proposal(id: u64) -> DealingState {
        DealingState {
            id,
            kind: KIND_TREATY_PROPOSAL.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            turns_left: 3,
            treaty: sim_runtime::TreatyTermsState {
                road_rights: true,
                ..Default::default()
            },
            carrier: "road".to_owned(),
            ..Default::default()
        }
    }

    /// A treaty proposal is accepted when the AI's goodwill toward the proposer reaches the lever
    /// (`treaty_goodwill`, 0.2 here) and refused below it; the edge is inclusive.
    #[test]
    fn a_treaty_proposal_is_accepted_at_the_goodwill_threshold_and_refused_below_it() {
        let reply_for = |goodwill: f32| {
            let band = ai_band(40.0, 0.0, &[], 30.0);
            let proposals = propose(&view(band, vec![a_treaty_proposal(6)], goodwill));
            assert_eq!(proposals.len(), 1);
            assert_eq!(proposals[0].intent, "dealings:answer:6");
            assert!(proposals[0].standing);
            reply_of(&proposals[0]).clone()
        };
        assert_eq!(
            reply_for(0.5),
            DealingReply::Accept {
                returned: Vec::new()
            }
        );
        assert_eq!(
            reply_for(0.2),
            DealingReply::Accept {
                returned: Vec::new()
            },
            "the threshold itself accepts"
        );
        assert_eq!(reply_for(0.19), DealingReply::Refuse);
        assert_eq!(reply_for(-0.4), DealingReply::Refuse);
        // A people it holds no opinion of reads 0, which is under the opening threshold.
        assert_eq!(reply_for(0.0), DealingReply::Refuse);
    }

    fn view(band: PopulationCohortState, dealings: Vec<DealingState>, goodwill: f32) -> SeatView {
        view_with_word(band, dealings, goodwill, 0.0)
    }

    /// As [`view`], with this people's word record of the sender too.
    fn view_with_word(
        band: PopulationCohortState,
        dealings: Vec<DealingState>,
        goodwill: f32,
        word: f32,
    ) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.populations.push(band);
        snapshot.dealings = dealings;
        snapshot.materials = FIXTURE_MATERIALS
            .iter()
            .map(|id| MaterialDefState {
                id: (*id).to_owned(),
                carry_weight: MATERIAL_WEIGHT,
                ..Default::default()
            })
            .collect();
        if goodwill != 0.0 || word != 0.0 {
            snapshot.own_goodwill.push(GoodwillState {
                other_faction: SENDER,
                total: goodwill,
                word_total: word,
                ..Default::default()
            });
        }
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn propose(view: &SeatView) -> Vec<Proposal> {
        Dealings::new(FACTION, levers(), targeting())
            .propose(
                view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals
    }

    fn reply_of(proposal: &Proposal) -> &DealingReply {
        match &proposal.commands[..] {
            [CommandPayload::AnswerDealing { reply, .. }] => reply,
            other => panic!("one answer_dealing expected, got {other:?}"),
        }
    }

    fn returned(proposal: &Proposal) -> &[TradeCargoItem] {
        match reply_of(proposal) {
            DealingReply::Accept { returned } => returned,
            other => panic!("an accept expected, got {other:?}"),
        }
    }

    fn load_of(items: &[TradeCargoItem]) -> f32 {
        items
            .iter()
            .map(|item| match item.id.as_str() {
                FOOD_CARGO_KEY => item.amount,
                FODDER_CARGO_KEY => item.amount * FODDER_WEIGHT,
                _ => item.amount * MATERIAL_WEIGHT,
            })
            .sum()
    }

    /// An offer is accepted, and the return's load is the fairness times the cargo's worth: a gift
    /// of 3 hide to a band holding none is worth its full load, and the return pays it back in the
    /// good the band holds the most of.
    #[test]
    fn an_offer_is_accepted_and_paid_back_in_load_from_the_biggest_holding() {
        let band = ai_band(40.0, 0.0, &[("bone", 20.0)], 30.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let proposals = propose(&view(band, vec![offer], 0.0));
        assert_eq!(proposals.len(), 1);
        let proposal = &proposals[0];
        assert_eq!(proposal.intent, "dealings:answer:5");
        assert!(proposal.standing, "an answer is a duty, paid first");
        assert_eq!(proposal.cost, Cost::default());
        let items = returned(proposal);
        // Food (40) is the biggest holding, so the whole return is food, at the cargo's full load.
        assert_eq!(items.len(), 1, "{items:?}");
        assert_eq!(items[0].id, FOOD_CARGO_KEY);
        assert!(!items[0].is_material);
        assert!((load_of(items) - 3.0).abs() < 0.011, "{items:?}");
        assert!(
            proposal.reason.contains("cargo worth 3.000"),
            "{}",
            proposal.reason
        );
    }

    /// The return is sized from what the cargo is worth to the AI on its own holdings: a good it
    /// already holds ten times over counts for about a tenth.
    #[test]
    fn a_good_the_ai_already_holds_a_lot_of_is_worth_less() {
        // A holding that discounts the cargo but leaves its share of load clearly over the want floor.
        let band = ai_band(40.0, 0.0, &[("hide", 20.0)], 30.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let proposals = propose(&view(band, vec![offer], 0.0));
        let items = returned(&proposals[0]);
        // 1.0 * 3 / (3 + 20) of 3 load = 0.391... of load.
        let expected = 3.0 * 3.0 / 23.0;
        assert!((load_of(items) - expected).abs() < 0.011, "{items:?}");
    }

    /// The surplus is chosen by the load held, not the count: 30 hay at half weight is 15 load and
    /// loses to 20 bone at full weight.
    #[test]
    fn the_surplus_is_the_good_it_holds_the_most_load_of() {
        let held = Bundle {
            food: 0.0,
            fodder: 30.0,
            materials: BTreeMap::from([("bone".to_owned(), 20.0)]),
        };
        let weights = Weights {
            fodder: FODDER_WEIGHT,
            materials: FIXTURE_MATERIALS
                .iter()
                .map(|id| ((*id).to_owned(), MATERIAL_WEIGHT))
                .collect(),
        };
        let items = size_return(&held, &weights, 2.0, 100.0, true);
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].id, "bone");
        assert!(items[0].is_material);
        assert!((items[0].amount - 2.0).abs() < 0.011);
    }

    /// When the largest holding cannot cover the load, the next fills the rest.
    #[test]
    fn a_return_the_first_good_cannot_fill_continues_into_the_next() {
        let held = Bundle {
            food: 0.0,
            fodder: 0.0,
            materials: BTreeMap::from([("bone".to_owned(), 1.5), ("fibre".to_owned(), 1.0)]),
        };
        let weights = Weights {
            fodder: FODDER_WEIGHT,
            materials: FIXTURE_MATERIALS
                .iter()
                .map(|id| ((*id).to_owned(), MATERIAL_WEIGHT))
                .collect(),
        };
        let items = size_return(&held, &weights, 2.0, 100.0, true);
        let ids: Vec<&str> = items.iter().map(|item| item.id.as_str()).collect();
        assert_eq!(ids, vec!["bone", "fibre"]);
        assert!((items[0].amount - 1.5).abs() < 0.011);
        assert!((items[1].amount - 0.5).abs() < 0.011);
    }

    /// A band whose runway is under the floor names no food, however much it holds.
    #[test]
    fn a_band_under_the_food_floor_returns_no_food() {
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let short = ai_band(40.0, 0.0, &[("bone", 2.0)], 9.0);
        let items_short = {
            let proposals = propose(&view(short, vec![offer.clone()], 0.0));
            returned(&proposals[0]).to_vec()
        };
        assert!(
            items_short.iter().all(|item| item.id != FOOD_CARGO_KEY),
            "no food while the runway is under the floor: {items_short:?}"
        );
        assert_eq!(items_short[0].id, "bone", "it pays in what it can spare");

        // At the floor exactly food is allowed again: the lever is a floor, not a ceiling.
        let fed = ai_band(40.0, 0.0, &[("bone", 2.0)], 10.0);
        let proposals = propose(&view(fed, vec![offer], 0.0));
        assert_eq!(returned(&proposals[0])[0].id, FOOD_CARGO_KEY);
    }

    /// The return never exceeds what the party can carry home, nor what the band holds.
    #[test]
    fn the_return_is_bounded_by_the_party_carry_and_the_holdings() {
        // A big gift, a 1-worker party carrying 7: the return stops at the pack.
        let band = ai_band(500.0, 0.0, &[], 50.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 40.0)]), 1);
        let proposals = propose(&view(band, vec![offer], 0.0));
        let load = load_of(returned(&proposals[0]));
        assert!((load - PER_WORKER_CARRY).abs() < 0.011, "{load}");

        // The same gift to a band holding only 2 food: the return stops at the holding.
        let poor = ai_band(2.0, 0.0, &[], 50.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 40.0)]), 6);
        let proposals = propose(&view(poor, vec![offer], 0.0));
        let items = returned(&proposals[0]);
        assert_eq!(items.len(), 1);
        assert!((items[0].amount - 2.0).abs() < 0.011);
    }

    /// Nothing to name is an accepted gift with an empty return, not a refusal; so is a party the
    /// frame says has no hands.
    #[test]
    fn a_gift_the_band_cannot_repay_is_accepted_with_an_empty_return() {
        let empty = ai_band(0.0, 0.0, &[], 50.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let proposals = propose(&view(empty, vec![offer.clone()], 0.0));
        assert!(returned(&proposals[0]).is_empty());

        let rich = ai_band(40.0, 0.0, &[], 50.0);
        let no_hands = an_offer(6, goods(0.0, 0.0, &[("hide", 3.0)]), 0);
        let proposals = propose(&view(rich, vec![no_hands], 0.0));
        assert!(
            returned(&proposals[0]).is_empty(),
            "a party of none carries nothing home"
        );
    }

    /// The fairness lever scales the return and zero keeps everything.
    #[test]
    fn the_fairness_lever_scales_the_return() {
        let band = ai_band(40.0, 0.0, &[], 50.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 4.0)]), 3);
        let view = view(band, vec![offer], 0.0);
        let mut half = Dealings::new(
            FACTION,
            DealingsLevers {
                return_fairness: 0.5,
                ..levers()
            },
            targeting(),
        );
        let proposals = half
            .propose(
                &view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals;
        assert!((load_of(returned(&proposals[0])) - 2.0).abs() < 0.011);
        let mut none = Dealings::new(
            FACTION,
            DealingsLevers {
                return_fairness: 0.0,
                ..levers()
            },
            targeting(),
        );
        let proposals = none
            .propose(
                &view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals;
        assert!(returned(&proposals[0]).is_empty());
    }

    /// A treaty needs the goodwill AND a word at or above `treaty_word`: high goodwill with a
    /// broken word is refused, the edge is inclusive, and a people never dealt with passes.
    #[test]
    fn a_treaty_needs_the_word_as_well_as_the_goodwill() {
        let reply_for = |goodwill: f32, word: f32| {
            let band = ai_band(40.0, 0.0, &[], 30.0);
            let view = view_with_word(band, vec![a_treaty_proposal(6)], goodwill, word);
            reply_of(&propose(&view)[0]).clone()
        };
        let accept = DealingReply::Accept {
            returned: Vec::new(),
        };
        assert_eq!(reply_for(0.9, 0.0), accept);
        assert_eq!(reply_for(0.9, -0.2), accept, "the word edge accepts");
        assert_eq!(reply_for(0.9, -0.21), DealingReply::Refuse);
        assert_eq!(reply_for(1.0, -0.6), DealingReply::Refuse);
        assert_eq!(reply_for(0.19, 0.2), DealingReply::Refuse);
        let band = ai_band(40.0, 0.0, &[], 30.0);
        let view = view_with_word(band, vec![a_treaty_proposal(6)], 0.9, -0.5);
        let reason = &propose(&view)[0].reason;
        assert!(reason.contains("word -0.500"), "{reason}");
        assert!(reason.contains("goodwill"), "{reason}");
    }

    /// No opinion makes a trade impossible: at goodwill -1 the factor is the floor, so a deal worth
    /// four times its ask is taken and an even one is refused; the word plays no part.
    #[test]
    fn a_hostile_people_still_takes_a_lopsided_trade() {
        let band = ai_band(10.0, 0.0, &[], 50.0);
        let ask = goods(4.0, 0.0, &[]);
        let held = Bundle::held_by(&band);
        let weights = Weights::of(&band, &view(band.clone(), Vec::new(), 0.0));
        let given_worth = worth_of(&Bundle::of_goods(&ask), &held, &weights);
        let hide_worth = |hide: f32| {
            worth_of(
                &Bundle::of_goods(&goods(0.0, 0.0, &[("hide", hide)])),
                &held,
                &weights,
            )
        };
        // The hide whose worth is exactly 4x the ask (hide is worth its amount to a band with none).
        let rich = a_proposal(
            11,
            goods(0.0, 0.0, &[("hide", given_worth * 4.0 + 0.01)]),
            ask.clone(),
        );
        assert!(hide_worth(given_worth * 4.0 + 0.01) * 0.25 >= given_worth);
        let taken = propose(&view_with_word(band.clone(), vec![rich], -1.0, -1.0));
        assert_eq!(
            *reply_of(&taken[0]),
            DealingReply::Accept {
                returned: Vec::new()
            }
        );
        assert!(
            taken[0].reason.contains("trade factor 0.25"),
            "{}",
            taken[0].reason
        );
        let even = a_proposal(12, goods(0.0, 0.0, &[("hide", given_worth)]), ask);
        let refused = propose(&view(band, vec![even], -1.0));
        assert_eq!(*reply_of(&refused[0]), DealingReply::Refuse);
    }

    /// The return an offer names shrinks on bad terms and grows on good ones, down to the floor.
    #[test]
    fn an_offers_return_follows_the_goodwill() {
        let load_at = |goodwill: f32| {
            let band = ai_band(40.0, 0.0, &[], 50.0);
            let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 4.0)]), 3);
            let proposals = propose(&view(band, vec![offer], goodwill));
            load_of(returned(&proposals[0]))
        };
        let even = load_at(0.0);
        assert!(even > 0.0);
        assert!((load_at(-0.5) - 0.5 * even).abs() < 0.02);
        assert!((load_at(0.5) - 1.5 * even).abs() < 0.02);
        assert!(
            (load_at(-1.0) - 0.25 * even).abs() < 0.02,
            "the floor holds at -1"
        );
    }

    /// A proposal is accepted when what it receives, weighted by its goodwill toward the sender,
    /// is worth at least what it gives — and refused below it. Goodwill is the lever that tips it.
    #[test]
    fn a_proposal_is_accepted_at_the_goodwill_weighted_threshold() {
        // The AI holds 10 food and nothing else. The shipper sends 2 hide (worth 2 to a band with
        // none) and asks for 10 food: given worth = 1 * 10 / (10 + 10) * 10 = 5.
        let band = ai_band(10.0, 0.0, &[], 50.0);
        let proposal = a_proposal(8, goods(0.0, 0.0, &[("hide", 2.0)]), goods(10.0, 0.0, &[]));
        let neutral = propose(&view(band.clone(), vec![proposal.clone()], 0.0));
        assert_eq!(*reply_of(&neutral[0]), DealingReply::Refuse);

        // 2 * (1 + 1.0) = 4 < 5: even full goodwill is not enough.
        let adored = propose(&view(band.clone(), vec![proposal.clone()], 1.0));
        assert_eq!(*reply_of(&adored[0]), DealingReply::Refuse);

        // A sweeter deal: ask for 4 food (given worth 1 * 4 / 14 * 4 = 1.142857...), received 2.
        let sweeter = a_proposal(9, goods(0.0, 0.0, &[("hide", 2.0)]), goods(4.0, 0.0, &[]));
        let accepted = propose(&view(band.clone(), vec![sweeter], 0.0));
        assert_eq!(
            *reply_of(&accepted[0]),
            DealingReply::Accept {
                returned: Vec::new()
            }
        );

        // The threshold itself: received 2, given worth 2.5 refuses at no goodwill and accepts at
        // +0.25 (2 * 1.25 = 2.5, equal accepts) and refuses at -0.25.
        let held = Bundle::held_by(&band);
        let weights = Weights::of(&band, &view(band.clone(), Vec::new(), 0.0));
        let ask = goods(5.0, 0.0, &[]);
        let given_worth = worth_of(&Bundle::of_goods(&ask), &held, &weights);
        let received_worth = worth_of(
            &Bundle::of_goods(&goods(0.0, 0.0, &[("hide", given_worth)])),
            &held,
            &weights,
        );
        assert!((received_worth - given_worth).abs() < 1e-4);
        let at_edge = a_proposal(10, goods(0.0, 0.0, &[("hide", given_worth)]), ask);
        let liked = propose(&view(band.clone(), vec![at_edge.clone()], 0.1));
        assert_eq!(
            *reply_of(&liked[0]),
            DealingReply::Accept {
                returned: Vec::new()
            }
        );
        let disliked = propose(&view(band, vec![at_edge], -0.1));
        assert_eq!(*reply_of(&disliked[0]), DealingReply::Refuse);
    }

    /// An ask the band cannot cover is refused, whatever it is worth.
    #[test]
    fn a_proposal_asking_more_than_the_band_holds_is_refused() {
        let band = ai_band(3.0, 0.0, &[], 50.0);
        let proposal = a_proposal(8, goods(0.0, 0.0, &[("hide", 40.0)]), goods(5.0, 0.0, &[]));
        let proposals = propose(&view(band, vec![proposal], 1.0));
        assert_eq!(*reply_of(&proposals[0]), DealingReply::Refuse);
        assert!(
            proposals[0].reason.contains("cannot cover"),
            "{}",
            proposals[0].reason
        );
    }

    /// The legs are the shipper's point of view: on a counter of the AI's own proposal (the AI is
    /// the shipper), what it receives is what the counter asks back.
    #[test]
    fn on_a_counter_of_its_own_proposal_the_legs_read_the_other_way() {
        let band = ai_band(10.0, 0.0, &[("bone", 5.0)], 50.0);
        let mut counter = a_proposal(11, goods(2.0, 0.0, &[]), goods(0.0, 0.0, &[("hide", 3.0)]));
        counter.kind = KIND_COUNTER.to_owned();
        counter.shipper_band = AI_BAND;
        let proposals = propose(&view(band, vec![counter], 0.0));
        // Received = the ask (3 hide, worth 3), given = the send (2 food, worth 1 * 2 / 12 * 2).
        assert_eq!(
            *reply_of(&proposals[0]),
            DealingReply::Accept {
                returned: Vec::new()
            }
        );
        assert!(
            proposals[0].reason.contains("counter 11"),
            "{}",
            proposals[0].reason
        );
    }

    /// Only dealings addressed to this people are answered; the ones it sent are another's to answer,
    /// and a receiving band the frame does not show is skipped rather than guessed at.
    #[test]
    fn only_dealings_addressed_to_this_people_are_answered() {
        let band = ai_band(40.0, 0.0, &[], 50.0);
        let mut ours_sent = an_offer(1, goods(1.0, 0.0, &[]), 1);
        ours_sent.sender_faction = FACTION;
        ours_sent.receiver_faction = SENDER;
        let mut elsewhere = an_offer(2, goods(1.0, 0.0, &[]), 1);
        elsewhere.receiver_band = AI_BAND + 1;
        let addressed = an_offer(3, goods(1.0, 0.0, &[]), 1);
        let proposals = propose(&view(band, vec![ours_sent, elsewhere, addressed], 0.0));
        assert_eq!(proposals.len(), 1);
        assert_eq!(proposals[0].intent, "dealings:answer:3");
    }

    /// **A shipment the AI does not want is refused outright**: 3 hide against 30 held is worth
    /// `3 / 33` of its load, under the floor, so the answer is a refusal that says the share and the
    /// floor — and no return is named.
    #[test]
    fn a_cargo_worth_less_than_the_want_floor_of_its_load_is_refused() {
        let band = ai_band(40.0, 0.0, &[("hide", 30.0)], 30.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let proposals = propose(&view(band, vec![offer], 0.0));
        assert_eq!(proposals.len(), 1);
        assert_eq!(*reply_of(&proposals[0]), DealingReply::Refuse);
        assert_eq!(
            proposals[0].reason,
            "offer 5: cargo worth 0.273 of load 3.000 (share 0.091 < floor 0.100): refuse"
        );
    }

    /// An empty cargo has no share to clear the floor with: refused.
    #[test]
    fn an_empty_cargo_is_refused() {
        let band = ai_band(40.0, 0.0, &[], 30.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[]), 3);
        let proposals = propose(&view(band, vec![offer], 0.0));
        assert_eq!(*reply_of(&proposals[0]), DealingReply::Refuse);
    }

    /// **A floor of 0 takes everything**, today's behaviour: the same cargo the floor refuses above
    /// is accepted and priced as before.
    #[test]
    fn a_want_floor_of_zero_accepts_everything() {
        let band = ai_band(40.0, 0.0, &[("hide", 30.0)], 30.0);
        let offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        let view = view(band, vec![offer], 0.0);
        let proposals = Dealings::new(
            FACTION,
            DealingsLevers {
                want_floor: 0.0,
                ..levers()
            },
            targeting(),
        )
        .propose(
            &view,
            &Plan::pass_through(0),
            &SeatMemory::default(),
            &GroundReadings::new(),
        )
        .proposals;
        let items = returned(&proposals[0]);
        let expected = 3.0 * 3.0 / 33.0;
        assert!((load_of(items) - expected).abs() < 0.011, "{items:?}");
    }

    /// **A gift is accepted with NO return**, however much the AI holds to give back.
    #[test]
    fn a_gift_is_accepted_with_an_empty_return() {
        let band = ai_band(40.0, 0.0, &[("bone", 20.0)], 30.0);
        let mut gift = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        gift.terms = "gift".to_owned();
        let proposals = propose(&view(band, vec![gift], 0.0));
        assert!(returned(&proposals[0]).is_empty());
        assert!(
            proposals[0].reason.contains("a gift"),
            "{}",
            proposals[0].reason
        );
    }

    /// An unwanted gift is still refused by the want floor.
    #[test]
    fn an_unwanted_gift_is_still_refused() {
        let band = ai_band(40.0, 0.0, &[("hide", 30.0)], 30.0);
        let mut gift = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        gift.terms = "gift".to_owned();
        let proposals = propose(&view(band, vec![gift], 0.0));
        assert_eq!(*reply_of(&proposals[0]), DealingReply::Refuse);
    }

    /// An offer (`terms == "offer"`) is still priced.
    #[test]
    fn an_offer_with_offer_terms_is_still_priced() {
        let band = ai_band(40.0, 0.0, &[("bone", 20.0)], 30.0);
        let mut offer = an_offer(5, goods(0.0, 0.0, &[("hide", 3.0)]), 3);
        offer.terms = "offer".to_owned();
        let proposals = propose(&view(band, vec![offer], 0.0));
        assert!(!returned(&proposals[0]).is_empty());
    }

    // ---- Warn-off dealings (`docs/plan_warn_off.md` §6) ----

    const SOURCE_X: u32 = 4;
    const SOURCE_Y: u32 = 2;
    /// A demander's band of 50 people fields `ceil(50 / people_per_warrior)` = 10 warriors.
    const DEMANDER_PEOPLE: u32 = 50;
    /// Our band fields this many: under the demander's force, so it is stronger.
    const WEAK_FORCE: u32 = 5;
    /// Our band fields this many: over it, so the demander is not stronger.
    const STRONG_FORCE: u32 = 20;
    /// The steady food of the working band (its rows' `realized_yield` summed), so a row's yield reads
    /// directly as a share.
    const FOOD_INCOME: f32 = 2.0;
    const STAY_DEFAULT_TURNS: u32 = 20;

    fn tile_source() -> WarnSourceState {
        WarnSourceState {
            kind: WARN_SOURCE_TILE,
            x: SOURCE_X,
            y: SOURCE_Y,
            herd_id: String::new(),
        }
    }

    fn a_demand(id: u64) -> DealingState {
        DealingState {
            id,
            kind: KIND_DEMAND.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            turns_left: 3,
            source: tile_source(),
            ..Default::default()
        }
    }

    fn a_stay_offer(id: u64, pay: DealingGoodsState, turns: u32) -> DealingState {
        DealingState {
            id,
            kind: KIND_STAY_OFFER.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            turns_left: 3,
            source: tile_source(),
            stay_turns: turns,
            payer_faction: SENDER,
            demander_faction: FACTION,
            pay_goods: pay,
            ..Default::default()
        }
    }

    fn a_peace(id: u64) -> DealingState {
        DealingState {
            id,
            kind: KIND_PEACE.to_owned(),
            sender_faction: SENDER,
            sender_band: SENDER_BAND,
            receiver_faction: FACTION,
            receiver_band: AI_BAND,
            turns_left: 3,
            ..Default::default()
        }
    }

    /// The frame of a demand: our band works the source with a forage row yielding `row_yield` of
    /// a `FOOD_INCOME` income, holds 40 food at runway 30, and fields `force`; the demander has a
    /// band of `DEMANDER_PEOPLE` in view when `seen`.
    fn demand_view(
        row_yield: f32,
        force: u32,
        seen: bool,
        goodwill: f32,
        dealing: DealingState,
    ) -> SeatView {
        let mut band = ai_band(40.0, 0.0, &[], 30.0);
        band.food_income = FOOD_INCOME;
        band.war_party_max = force;
        // The steady yield (`realized_yield`) is what a share reads; this turn's take is zero, as a
        // hunt's is between kills, to show it is not what is read.
        band.labor_assignments = vec![
            sim_runtime::LaborAssignmentState {
                kind: "forage".to_owned(),
                workers: 3,
                target_x: SOURCE_X,
                target_y: SOURCE_Y,
                actual_yield: 0.0,
                realized_yield: row_yield,
                ..Default::default()
            },
            sim_runtime::LaborAssignmentState {
                kind: "forage".to_owned(),
                workers: 3,
                target_x: SOURCE_X + 10,
                target_y: SOURCE_Y,
                realized_yield: FOOD_INCOME - row_yield,
                ..Default::default()
            },
        ];
        let mut view = view(band, vec![dealing], goodwill);
        if seen {
            view.snapshot.populations.push(PopulationCohortState {
                faction: SENDER,
                band_id: SENDER_BAND,
                size: DEMANDER_PEOPLE,
                ..Default::default()
            });
        }
        view.snapshot.warn_off.stay_default_turns = STAY_DEFAULT_TURNS;
        view
    }

    /// The steady yield of a row that gives `share` of the band's food.
    fn yield_for(share: f32) -> f32 {
        share * FOOD_INCOME
    }

    fn leaves() -> DealingReply {
        DealingReply::Accept {
            returned: Vec::new(),
        }
    }

    fn answer_of(view: &SeatView) -> DealingReply {
        let proposals = propose(view);
        assert_eq!(proposals.len(), 1, "{proposals:?}");
        assert!(proposals[0].standing, "an answer is a duty");
        reply_of(&proposals[0]).clone()
    }

    /// **A minor source** (under `demand_minor_share`, 0.15 of the working band's food): left to a
    /// stronger demander and to a friend, refused to any other; the edge itself is not minor.
    #[test]
    fn a_minor_source_is_left_to_the_stronger_or_a_friend_and_refused_to_the_rest() {
        let under = yield_for(DEMAND_MINOR_SHARE) - 0.01;
        // Stronger (5 vs 10): leaves.
        assert_eq!(
            answer_of(&demand_view(under, WEAK_FORCE, true, 0.0, a_demand(1))),
            leaves()
        );
        // Not stronger and no friend: refuses.
        assert_eq!(
            answer_of(&demand_view(under, STRONG_FORCE, true, 0.0, a_demand(1))),
            DealingReply::Refuse
        );
        // Not stronger but a friend (goodwill at the treaty threshold): leaves.
        assert_eq!(
            answer_of(&demand_view(under, STRONG_FORCE, true, 0.2, a_demand(1))),
            leaves()
        );
        assert_eq!(
            answer_of(&demand_view(under, STRONG_FORCE, true, 0.19, a_demand(1))),
            DealingReply::Refuse,
            "just short of a friend"
        );
        // A source we hold no row on gives nothing: minor, so the same answers.
        let mut idle = demand_view(under, WEAK_FORCE, true, 0.0, a_demand(1));
        idle.snapshot.populations[0].labor_assignments.clear();
        assert_eq!(answer_of(&idle), leaves());
        // At the edge the source is no longer minor: a weaker demander is refused, and a stronger
        // one is not simply left to.
        let at = yield_for(DEMAND_MINOR_SHARE);
        assert_eq!(
            answer_of(&demand_view(at, STRONG_FORCE, true, 0.9, a_demand(1))),
            DealingReply::Refuse,
            "a friend does not get a source that matters"
        );
        assert!(matches!(
            answer_of(&demand_view(at, WEAK_FORCE, true, 0.0, a_demand(1))),
            DealingReply::CounterStay { .. }
        ));
    }

    /// **A source that matters, to a people that is stronger, is paid for from the surplus**: the
    /// counter names the dealing's turns (the default when it names none) and a load of
    /// `stay_price_share x food x turns`, and its reason says so.
    #[test]
    fn a_source_that_matters_to_a_stronger_people_is_paid_for_to_stay() {
        // 0.6 food a turn over 20 default turns: 0.25 x 0.6 x 20 = 3.0 of food, off the 40 held.
        let view = demand_view(0.6, WEAK_FORCE, true, 0.0, a_demand(5));
        let proposals = propose(&view);
        let DealingReply::CounterStay { turns, pay } = reply_of(&proposals[0]).clone() else {
            panic!("a counter expected: {}", proposals[0].reason);
        };
        assert_eq!(turns, STAY_DEFAULT_TURNS);
        assert_eq!(pay.len(), 1, "{pay:?}");
        assert_eq!(pay[0].id, FOOD_CARGO_KEY);
        assert!((pay[0].amount - 3.0).abs() < 0.011, "{pay:?}");
        assert!(
            proposals[0].reason.contains("pay to stay"),
            "{}",
            proposals[0].reason
        );
        // The dealing's own turns win over the default: 10 turns halves the price.
        let mut ten = a_demand(5);
        ten.stay_turns = 10;
        let proposals = propose(&demand_view(0.6, WEAK_FORCE, true, 0.0, ten));
        let DealingReply::CounterStay { turns, pay } = reply_of(&proposals[0]).clone() else {
            panic!("a counter expected");
        };
        assert_eq!(turns, 10);
        assert!((pay[0].amount - 1.5).abs() < 0.011, "{pay:?}");
        // Liveness: the same frame with a weaker demander is refused, not countered.
        assert_eq!(
            answer_of(&demand_view(0.6, STRONG_FORCE, true, 0.0, a_demand(5))),
            DealingReply::Refuse
        );
    }

    /// **A demand is judged by the band that works the source**, not the band it was addressed to:
    /// the same frame with the rows moved to a sister band still reads a source that matters, and
    /// the stay price comes off that band's food.
    #[test]
    fn a_demand_reads_the_band_working_the_source_not_the_one_addressed() {
        let mut view = demand_view(0.6, WEAK_FORCE, true, 0.0, a_demand(5));
        let mut sister = view.snapshot.populations[0].clone();
        sister.band_id = AI_BAND + 1;
        // The sister adds no force, so the demander stays the stronger people.
        sister.war_party_max = 0;
        view.snapshot.populations[0].labor_assignments.clear();
        view.snapshot.populations.push(sister);
        let proposals = propose(&view);
        let DealingReply::CounterStay { pay, .. } = reply_of(&proposals[0]).clone() else {
            panic!("a counter expected: {}", proposals[0].reason);
        };
        assert!((pay[0].amount - 3.0).abs() < 0.011, "{pay:?}");
        assert!(
            proposals[0]
                .reason
                .contains(&format!("band {}", AI_BAND + 1)),
            "{}",
            proposals[0].reason
        );
    }

    /// **It pays only when the surplus covers the price**, else it leaves: a band holding 2.9 of
    /// the 3.0 asked leaves, 3.0 pays; a band under the runway floor names no food, so it leaves
    /// with only food to give.
    #[test]
    fn it_pays_only_when_the_surplus_covers_the_price_and_leaves_otherwise() {
        let counter_with = |food: f32, runway: f32| {
            let mut view = demand_view(0.6, WEAK_FORCE, true, 0.0, a_demand(5));
            let band = &mut view.snapshot.populations[0];
            band.stores[0].quantity = (food * FIXED_POINT_SCALE as f32) as i64;
            band.turns_of_food = runway;
            answer_of(&view)
        };
        assert!(matches!(
            counter_with(3.0, 30.0),
            DealingReply::CounterStay { .. }
        ));
        assert_eq!(counter_with(2.9, 30.0), leaves());
        // Plenty of food but under the runway floor (10): none may be named, so it leaves.
        assert_eq!(counter_with(40.0, 9.0), leaves());
        assert!(matches!(
            counter_with(40.0, 10.0),
            DealingReply::CounterStay { .. }
        ));
    }

    /// **A demander it cannot see is not given way to**: no band or army of theirs in view means no
    /// force shown, so it is not stronger.
    #[test]
    fn an_unseen_demander_is_not_given_way_to() {
        let under = yield_for(DEMAND_MINOR_SHARE) - 0.01;
        for row in [under, 0.6] {
            assert_eq!(
                answer_of(&demand_view(row, WEAK_FORCE, false, 0.0, a_demand(1))),
                DealingReply::Refuse,
                "yield {row}"
            );
        }
        // Seen, the same frame gives way: the band is what made the people stronger.
        assert_eq!(
            answer_of(&demand_view(under, WEAK_FORCE, true, 0.0, a_demand(1))),
            leaves()
        );
        // Its army in sight counts as force even with no band in view.
        let mut army = demand_view(under, WEAK_FORCE, false, 0.0, a_demand(1));
        army.snapshot.sighted_armies = vec![sim_runtime::SightedArmyState {
            unit: 9,
            faction: SENDER,
            in_sight: true,
            size_low: 20,
            size_high: 20,
            kind: "army".to_owned(),
            ..Default::default()
        }];
        assert_eq!(answer_of(&army), leaves());
    }

    fn a_patch(sustained_per_turn: f32) -> sim_runtime::ForagePatchState {
        sim_runtime::ForagePatchState {
            x: SOURCE_X,
            y: SOURCE_Y,
            // Sample 1 of 3 is the regrowth at the Best floor (half the carrying capacity).
            regrowth_samples: vec![0.0, sustained_per_turn, 0.0],
            provisions_per_biomass: 1.0,
            ..Default::default()
        }
    }

    fn stay_view(pay_hide: f32, goodwill: f32, turns: u32) -> SeatView {
        let band = ai_band(40.0, 0.0, &[], 30.0);
        let offer = a_stay_offer(7, goods(0.0, 0.0, &[("hide", pay_hide)]), turns);
        let mut view = view(band, vec![offer], goodwill);
        view.snapshot.forage_patches = vec![a_patch(2.0)];
        view.snapshot.warn_off.stay_default_turns = STAY_DEFAULT_TURNS;
        view
    }

    /// **A pay-to-stay offer is judged as a demander**: what it pays, times the trade factor, against
    /// `stay_price_share x sustained food x turns` — here 0.25 x 2.0 x 10 = 5.0 — at and either side.
    #[test]
    fn a_stay_offer_is_accepted_at_the_price_and_refused_under_it() {
        // Hide is worth its amount to a band holding none, at goodwill 0 (factor 1).
        assert_eq!(answer_of(&stay_view(5.0, 0.0, 10)), leaves());
        assert_eq!(answer_of(&stay_view(4.9, 0.0, 10)), DealingReply::Refuse);
        // Goodwill 0.5 is a factor of 1.5: 3.4 x 1.5 = 5.1 clears it, 3.3 x 1.5 = 4.95 does not.
        assert_eq!(answer_of(&stay_view(3.4, 0.5, 10)), leaves());
        assert_eq!(answer_of(&stay_view(3.3, 0.5, 10)), DealingReply::Refuse);
        // The turns scale the price; none named reads the default (20 turns: 10.0).
        assert_eq!(answer_of(&stay_view(9.9, 0.0, 0)), DealingReply::Refuse);
        assert_eq!(answer_of(&stay_view(10.0, 0.0, 0)), leaves());
    }

    /// **A source with no food reading prices at nothing**, so any offer for it is accepted: a
    /// deposit, or a tile the frame carries no patch for.
    #[test]
    fn a_stay_offer_for_a_source_with_no_food_reading_is_accepted() {
        let mut view = stay_view(0.5, 0.0, 10);
        view.snapshot.forage_patches.clear();
        assert_eq!(answer_of(&view), leaves());
    }

    /// **A herd is priced off the crew-take curve cached for the band**: with none it has no food
    /// reading and the offer is taken.
    #[test]
    fn a_stay_offer_for_a_herd_with_no_curve_is_accepted() {
        let band = ai_band(40.0, 0.0, &[], 30.0);
        let mut offer = a_stay_offer(7, goods(0.0, 0.0, &[("hide", 0.1)]), 10);
        offer.source = WarnSourceState {
            kind: WARN_SOURCE_HERD,
            herd_id: "herd_1".to_owned(),
            ..Default::default()
        };
        let mut view = view(band, vec![offer], 0.0);
        view.snapshot.herds = vec![sim_runtime::HerdTelemetryState {
            id: "herd_1".to_owned(),
            regrowth_samples: vec![0.0, 2.0, 0.0],
            provisions_per_biomass: 1.0,
            ..Default::default()
        }];
        assert_eq!(answer_of(&view), leaves());
    }

    /// **When this people is the payer** (a counter to its own offer), it accepts only when its
    /// surplus covers what is asked: the goods held, and no food under the runway floor.
    #[test]
    fn a_stay_counter_to_our_own_offer_is_accepted_only_when_the_surplus_covers_it() {
        let counter = |pay: DealingGoodsState| {
            let mut dealing = a_stay_offer(8, pay, 10);
            dealing.payer_faction = FACTION;
            dealing.demander_faction = SENDER;
            dealing
        };
        let reply = |held_food: f32, runway: f32, pay: DealingGoodsState| {
            let band = ai_band(held_food, 0.0, &[("bone", 5.0)], runway);
            answer_of(&view(band, vec![counter(pay)], 0.0))
        };
        assert_eq!(reply(40.0, 30.0, goods(5.0, 0.0, &[])), leaves());
        assert_eq!(reply(4.0, 30.0, goods(5.0, 0.0, &[])), DealingReply::Refuse);
        assert_eq!(
            reply(40.0, 9.0, goods(5.0, 0.0, &[])),
            DealingReply::Refuse,
            "no food under the runway floor"
        );
        assert_eq!(
            reply(40.0, 9.0, goods(0.0, 0.0, &[("bone", 5.0)])),
            leaves()
        );
        assert_eq!(
            reply(40.0, 30.0, goods(0.0, 0.0, &[("bone", 5.1)])),
            DealingReply::Refuse
        );
    }

    /// **Peace is accepted**, unless the plan attacks a band of that people.
    #[test]
    fn peace_is_accepted_unless_the_plan_attacks_that_people() {
        use crate::orchestrator::{Goals, WarGoals};
        let modifiers = AiProfiles::builtin().profile("rover").unwrap().modifiers;
        let reply_under = |view: &SeatView, plan: &Plan| {
            let proposals = Dealings::new(FACTION, levers(), targeting())
                .propose(view, plan, &SeatMemory::default(), &GroundReadings::new())
                .proposals;
            reply_of(&proposals[0]).clone()
        };
        let plan_of = |aim: WarAim| {
            let mut plan = Plan::pass_through(0);
            plan.goals.insert(
                crate::specialists::war::SPECIALIST_WAR,
                Goals::War(WarGoals::of_people(aim, 4, &modifiers)),
            );
            plan
        };
        let seen = demand_view(0.0, STRONG_FORCE, true, 0.0, a_peace(3));
        assert_eq!(reply_under(&seen, &Plan::pass_through(0)), leaves());
        assert_eq!(
            reply_under(&seen, &plan_of(WarAim::Defend)),
            leaves(),
            "a defence is no attack"
        );
        assert_eq!(
            reply_under(&seen, &plan_of(WarAim::Attack { band: SENDER_BAND })),
            DealingReply::Refuse,
            "an attack on a band of theirs"
        );
        // Another people's band is the target: the offer stands.
        let mut other = demand_view(0.0, STRONG_FORCE, true, 0.0, a_peace(3));
        other.snapshot.populations.push(PopulationCohortState {
            faction: SENDER + 1,
            band_id: SENDER_BAND + 1,
            size: DEMANDER_PEOPLE,
            ..Default::default()
        });
        assert_eq!(
            reply_under(
                &other,
                &plan_of(WarAim::Attack {
                    band: SENDER_BAND + 1
                })
            ),
            leaves()
        );
    }

    /// **The share and the price read the steady yield**: a hunt row that landed nothing this turn but
    /// realizes 1.0 of a band's 2.0 is a source that matters (paid for, off the steady 1.0), and one
    /// big kill on a poor herd (steady 0.1 of 2.0, 5.0 landed) is minor.
    #[test]
    fn the_answer_and_the_price_read_the_steady_yield_not_one_turns_take() {
        let herd_demand = |realized: f32, taken: f32| {
            let mut dealing = a_demand(9);
            dealing.source = WarnSourceState {
                kind: WARN_SOURCE_HERD,
                herd_id: "herd_1".to_owned(),
                ..Default::default()
            };
            let mut view = demand_view(0.0, WEAK_FORCE, true, 0.0, dealing);
            view.snapshot.populations[0].labor_assignments = vec![
                sim_runtime::LaborAssignmentState {
                    kind: "hunt".to_owned(),
                    workers: 3,
                    fauna_id: "herd_1".to_owned(),
                    realized_yield: realized,
                    actual_yield: taken,
                    ..Default::default()
                },
                sim_runtime::LaborAssignmentState {
                    kind: "forage".to_owned(),
                    workers: 3,
                    target_x: SOURCE_X + 10,
                    target_y: SOURCE_Y,
                    realized_yield: FOOD_INCOME - realized,
                    ..Default::default()
                },
            ];
            view.snapshot.populations[0].food_income = taken + FOOD_INCOME - realized;
            view
        };
        // A wait turn: steady 1.0 of 2.0, so it matters: a counter priced at 0.25 x 1.0 x 20 = 5.0.
        let proposals = propose(&herd_demand(1.0, 0.0));
        let DealingReply::CounterStay { pay, .. } = reply_of(&proposals[0]).clone() else {
            panic!("a counter expected: {}", proposals[0].reason);
        };
        assert!((pay[0].amount - 5.0).abs() < 0.011, "{pay:?}");
        // A kill turn on a poor herd: minor, so a stronger demander is simply left to.
        assert_eq!(answer_of(&herd_demand(0.1, 5.0)), leaves());
        // And a weaker demander is refused either way.
        let mut strong = herd_demand(1.0, 0.0);
        strong.snapshot.populations[0].war_party_max = STRONG_FORCE;
        assert_eq!(answer_of(&strong), DealingReply::Refuse);
    }
}
