//! **The warn-off dealings** (`docs/plan_warn_off.md` §1, §2 and the peace part of §4): a demand to
//! leave a source, a pay-to-stay offer and an offer of peace.
//!
//! All three are [`crate::dealings::Dealing`]s that carry [`WarnProposal`] and travel as a treaty
//! proposal does: over a standing link the turn they are made ([`TreatyCarrier::Road`]), else with
//! an envoy that stands in the receiver's camp until the answer ([`TreatyCarrier::Envoy`]). Silence
//! is a refusal at `expires_turn`.
//!
//! The answers:
//!
//! - a **demand** is answered by leaving ([`apply_leave`]), by a pay-to-stay counter (a
//!   [`DealingKind::StayOffer`] posted back) or by a refusal ([`RefusedDemands::record`]);
//! - a **stay offer** is accepted (the payer's band sends a payment party; the contract runs from the
//!   turn the goods arrive), countered, or refused;
//! - **peace** is accepted ([`crate::hostility::make_peace`]) or refused.
//!
//! [`break_promise_if_any`] is the one function a player's own order calls before it works a source
//! its people promised to leave.

use bevy::prelude::*;
use serde::{Deserialize, Serialize};
use sim_runtime::TradeCargoItem;

use crate::carry::carry_capacity;
use crate::components::{
    BandId, BuildSource, Expedition, ExpeditionMission, ExpeditionPhase, LaborAllocation,
    LaborTarget, PopulationCohort, ResidentBand,
};
use crate::dealings::{
    band_label, bands_have_standing_link, check_destination, check_not_hostile,
    check_not_own_people, offer_wait_turns, pack_of, party_entity, record_unpaid_shipment,
    resident_band_entity, set_envoy_outcome, AnswerReport, Dealing, DealingAnswer, DealingEnds,
    DealingId, DealingKind, GoodsLines, PendingDealings, ShipmentGate, TreatyCarrier,
};
use crate::diplomacy_config::{DiplomacyConfig, DiplomacyConfigHandle, MIN_STAY_TURNS};
use crate::fauna::HerdRegistry;
use crate::forage::ForageRegistry;
use crate::goodwill::{Goodwill, GoodwillSource, KnownGoodwill};
use crate::hostility::{make_peace, Hostilities};
use crate::orders::FactionId;
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};
use crate::treaties::{EnvoyOutcome, TreatyTerms};
use crate::visibility::VisibilityLedger;
use crate::warn_off::{
    works_source, HerdNames, LeavePromises, RefusedDemands, SourceRef, StayContract, StayContracts,
    StayState,
};
use crate::word::PeoplesWord;
use crate::LocalStore;

/// What a people with no tribe reads when it tries to tell another people to leave.
pub const NO_TRIBE_TO_DEMAND: &str = "only a tribe can tell another people to leave";

/// What a people with no tribe reads when it offers to pay to stay unasked.
pub const NO_TRIBE_TO_OFFER_STAY: &str = "only a tribe can offer to pay to stay";

pub use crate::warn_soldiers::NOT_WORKED_BY_YOU;

/// The one refusal for a demand whose source the demander cannot see the other people working. It
/// never says whether the source is out of sight, unworked, or worked by someone else.
pub const NOBODY_THERE: &str = "you see nobody of theirs working there";

const DEMAND_VERB: &str = "demand_leave";
const STAY_VERB: &str = "offer_stay";
const PEACE_VERB: &str = "propose_peace";
const ANSWER_VERB: &str = "answer_dealing";

/// The fewest workers a payment party can have: a party of none carries nothing.
const MIN_PARTY_WORKERS: u32 = 1;

/// **The terms of a pay-to-stay offer**: `payer` pays `goods` to `demander` to be left alone on
/// `source` for `turns` turns.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StayTerms {
    pub source: SourceRef,
    pub turns: u32,
    pub goods: GoodsLines,
    pub payer: FactionId,
    pub demander: FactionId,
    /// Whether the offer answers a demand (itself, or through counters). Refusing or ignoring one
    /// that does leaves that demand refused; refusing an unasked offer records nothing.
    pub answers_demand: bool,
}

/// ` source=<token>`, the detail token that says which place a line is about.
fn source_detail(source: &SourceRef) -> String {
    format!(" source={}", crate::warn_soldiers::source_token(source))
}

/// What a warn-off dealing asks.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum WarnTerms {
    /// Take your workers off this source.
    Demand { source: SourceRef },
    /// Pay to stay (see [`StayTerms`]).
    StayOffer(StayTerms),
    /// Make peace. An envoy may be carrying goods (on the party, listed on the dealing).
    Peace,
}

/// **A warn-off dealing's payload**: the terms and who carries them.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WarnProposal {
    pub terms: WarnTerms,
    pub carrier: TreatyCarrier,
}

/// **What an envoy was sent to say** - the one thing an envoy party carries besides its cargo.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum EnvoyErrand {
    /// A treaty proposal ([`crate::treaties::TreatyTerms`]).
    Treaty(TreatyTerms),
    /// A demand to leave a source.
    Demand { source: SourceRef },
    /// A pay-to-stay offer.
    StayOffer(StayTerms),
    /// An offer of peace; the goods it carries ride on the party.
    Peace,
}

impl EnvoyErrand {
    /// Whether this errand is an offer of peace, which a hostile camp still receives.
    pub fn is_peace(&self) -> bool {
        matches!(self, EnvoyErrand::Peace)
    }

    /// The errand as a phrase for a feed line.
    pub fn describe(&self, names: &HerdNames) -> String {
        match self {
            EnvoyErrand::Treaty(terms) => terms.describe(),
            EnvoyErrand::Demand { source } => format!("leave {}", source.describe(names)),
            EnvoyErrand::StayOffer(terms) => stay_phrase(terms, names),
            EnvoyErrand::Peace => "peace".to_string(),
        }
    }

    /// The warn-off terms this errand posts, `None` for a treaty.
    pub fn warn_terms(&self) -> Option<WarnTerms> {
        match self {
            EnvoyErrand::Treaty(_) => None,
            EnvoyErrand::Demand { source } => Some(WarnTerms::Demand {
                source: source.clone(),
            }),
            EnvoyErrand::StayOffer(terms) => Some(WarnTerms::StayOffer(terms.clone())),
            EnvoyErrand::Peace => Some(WarnTerms::Peace),
        }
    }
}

fn stay_phrase(terms: &StayTerms, names: &HerdNames) -> String {
    format!(
        "{} for {} turns on {}",
        goods_phrase(&terms.goods),
        terms.turns,
        terms.source.describe(names)
    )
}

fn goods_phrase(goods: &GoodsLines) -> String {
    let lines = goods.manifest();
    if lines.is_empty() {
        "nothing".to_string()
    } else {
        lines.join(", ")
    }
}

impl WarnTerms {
    /// ` source=<token>` for a feed line's detail (`warn_soldiers::source_token`), empty for peace.
    fn source_detail(&self) -> String {
        match self {
            WarnTerms::Demand { source } => source_detail(source),
            WarnTerms::StayOffer(terms) => source_detail(&terms.source),
            WarnTerms::Peace => String::new(),
        }
    }

    /// The noun a feed line uses for this dealing.
    fn noun(&self, names: &HerdNames) -> String {
        match self {
            WarnTerms::Demand { source } => format!("demand to leave {}", source.describe(names)),
            WarnTerms::StayOffer(terms) => format!("offer to pay {}", stay_phrase(terms, names)),
            WarnTerms::Peace => "offer of peace".to_string(),
        }
    }

    /// The noun with its indefinite article, for a line that introduces the dealing.
    fn noun_with_article(&self, names: &HerdNames) -> String {
        let article = match self {
            WarnTerms::Demand { .. } => "a",
            WarnTerms::StayOffer(_) | WarnTerms::Peace => "an",
        };
        format!("{article} {}", self.noun(names))
    }

    fn kind(&self) -> DealingKind {
        match self {
            WarnTerms::Demand { .. } => DealingKind::Demand,
            WarnTerms::StayOffer(_) => DealingKind::StayOffer,
            WarnTerms::Peace => DealingKind::Peace,
        }
    }
}

// ------------------------------------------------------------------------------------------------
// The feed
// ------------------------------------------------------------------------------------------------

/// How a warn-off dealing ended, for its feed lines.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WarnStatus {
    Accepted,
    Refused,
    Expired,
    Withdrawn,
    Countered,
    /// Accepted, but the agreement could not go ahead (a stay offer whose payer could not pay).
    Failed,
}

impl WarnStatus {
    fn token(self) -> &'static str {
        match self {
            WarnStatus::Accepted => "accepted",
            WarnStatus::Refused => "refused",
            WarnStatus::Expired => "expired",
            WarnStatus::Withdrawn => "withdrawn",
            WarnStatus::Countered => "countered",
            WarnStatus::Failed => "failed",
        }
    }
}

/// **The feed lines a warn-off dealing being posted writes.** A road-carried one tells both peoples;
/// an envoy-carried one tells only the receiver (the sender learns when the envoy walks home).
pub fn push_warn_posted_events(
    log: &mut CommandEventLog,
    tick: u64,
    id: DealingId,
    ends: &DealingEnds,
    proposal: &WarnProposal,
    names: &HerdNames,
) {
    let noun = proposal.terms.noun(names);
    let kind = proposal.terms.kind().as_str();
    if proposal.carrier == TreatyCarrier::Road {
        log.push(
            CommandEventEntry::new(
                tick,
                CommandEventKind::Dealing,
                ends.sender_faction,
                format!(
                    "Your {noun} to {} waits for an answer",
                    band_label(ends.receiver_band)
                ),
                Some(format!(
                    "status=posted dealing={} kind={kind} carrier={} destination={}{}",
                    id.0,
                    proposal.carrier.as_str(),
                    ends.receiver_band.0,
                    proposal.terms.source_detail()
                )),
            )
            .with_band(ends.sender_band),
        );
    }
    log.push(
        CommandEventEntry::new(
            tick,
            CommandEventKind::Dealing,
            ends.receiver_faction,
            format!(
                "{} makes {}",
                band_label(ends.sender_band),
                proposal.terms.noun_with_article(names)
            ),
            Some(format!(
                "status=offered dealing={} kind={kind} carrier={} from={} sender={} band={}{}",
                id.0,
                proposal.carrier.as_str(),
                ends.sender_faction.0,
                ends.sender_band.0,
                ends.receiver_band.0,
                proposal.terms.source_detail()
            )),
        )
        .with_band(ends.receiver_band),
    );
}

/// **The feed lines a warn-off dealing's end writes.** The receiver is always told; the sender at
/// once only when `tell_sender` (a road-carried dealing - an envoy's sender learns when it walks
/// home).
#[allow(clippy::too_many_arguments)] // both ends, the dealing, how it ended and who is told
pub fn push_warn_events(
    log: &mut CommandEventLog,
    tick: u64,
    id: DealingId,
    ends: &DealingEnds,
    terms: &WarnTerms,
    status: WarnStatus,
    tell_sender: bool,
    names: &HerdNames,
) {
    let noun = terms.noun(names);
    let (sender_line, receiver_line) = match status {
        WarnStatus::Accepted => (
            format!("{} accepted your {noun}", band_label(ends.receiver_band)),
            format!(
                "You accepted the {noun} from {}",
                band_label(ends.sender_band)
            ),
        ),
        WarnStatus::Refused => (
            format!("{} refused your {noun}", band_label(ends.receiver_band)),
            format!(
                "You refused the {noun} from {}",
                band_label(ends.sender_band)
            ),
        ),
        WarnStatus::Expired => (
            format!(
                "{} did not answer your {noun}",
                band_label(ends.receiver_band)
            ),
            format!(
                "The {noun} from {} lapsed unanswered",
                band_label(ends.sender_band)
            ),
        ),
        WarnStatus::Withdrawn => (
            format!(
                "Your {noun} to {} was withdrawn",
                band_label(ends.receiver_band)
            ),
            format!(
                "The {noun} from {} was withdrawn",
                band_label(ends.sender_band)
            ),
        ),
        WarnStatus::Countered => (
            format!(
                "{} answered your {noun} with an offer of its own",
                band_label(ends.receiver_band)
            ),
            format!(
                "You answered the {noun} from {} with an offer of your own",
                band_label(ends.sender_band)
            ),
        ),
        WarnStatus::Failed => (
            format!(
                "{} accepted your {noun}, but could not pay",
                band_label(ends.receiver_band)
            ),
            format!(
                "You accepted the {noun} from {}, but could not pay",
                band_label(ends.sender_band)
            ),
        ),
    };
    let kind = terms.kind().as_str();
    let status = status.token();
    if tell_sender {
        log.push(
            CommandEventEntry::new(
                tick,
                CommandEventKind::Dealing,
                ends.sender_faction,
                sender_line,
                Some(format!(
                    "status={status} dealing={} kind={kind} destination={} with={}{}",
                    id.0,
                    ends.receiver_band.0,
                    ends.receiver_faction.0,
                    terms.source_detail()
                )),
            )
            .with_band(ends.sender_band),
        );
    }
    log.push(
        CommandEventEntry::new(
            tick,
            CommandEventKind::Dealing,
            ends.receiver_faction,
            receiver_line,
            Some(format!(
                "status={status} dealing={} kind={kind} from={} sender={} band={}{}",
                id.0,
                ends.sender_faction.0,
                ends.sender_band.0,
                ends.receiver_band.0,
                terms.source_detail()
            )),
        )
        .with_band(ends.receiver_band),
    );
}

/// What happened to a stay contract's payment.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StayEvent {
    /// The goods landed and the contract runs until `ends_turn`.
    Paid { ends_turn: u64 },
    /// The goods could not be handed over.
    PaymentFailed,
}

/// **The feed lines a payment party's arrival writes**, one per people.
pub fn push_stay_events(
    log: &mut CommandEventLog,
    tick: u64,
    ends: &DealingEnds,
    contract: &StayContract,
    event: StayEvent,
    names: &HerdNames,
) {
    let source = contract.source.describe(names);
    let (payer_line, demander_line, status) = match event {
        StayEvent::Paid { ends_turn } => (
            format!(
                "Your payment reached {}: you are left alone on {source} until turn {ends_turn}",
                band_label(ends.receiver_band)
            ),
            format!(
                "Faction {}'s payment reached you: you leave them alone on {source} until turn \
                 {ends_turn}",
                contract.payer.0
            ),
            "paid",
        ),
        StayEvent::PaymentFailed => (
            format!(
                "Your payment to {} never landed: the agreement on {source} is void",
                band_label(ends.receiver_band)
            ),
            format!(
                "Faction {}'s payment never reached you: the agreement on {source} is void",
                contract.payer.0
            ),
            "payment_failed",
        ),
    };
    for (told, line, band) in [
        (contract.payer, payer_line, ends.sender_band),
        (contract.demander, demander_line, ends.receiver_band),
    ] {
        log.push(
            CommandEventEntry::new(
                tick,
                CommandEventKind::Dealing,
                told,
                line,
                Some(format!(
                    "status={status} kind={} with={}{}",
                    DealingKind::StayOffer.as_str(),
                    if told == contract.payer {
                        contract.demander.0
                    } else {
                        contract.payer.0
                    },
                    source_detail(&contract.source)
                )),
            )
            .with_band(band),
        );
    }
}

/// A promise-book line: `with` is the other people, `by` the people that left, broke its promise or
/// failed to pay (both peoples' copies carry the same one), `source` the place.
#[allow(clippy::too_many_arguments)] // both ends, who did it, the place, the words
fn push_promise_line(
    log: &mut CommandEventLog,
    tick: u64,
    told: FactionId,
    other: FactionId,
    by: FactionId,
    source: &SourceRef,
    label: String,
    status: &str,
) {
    log.push(CommandEventEntry::new(
        tick,
        CommandEventKind::Dealing,
        told,
        label,
        Some(format!(
            "status={status} with={}{} by={}",
            other.0,
            source_detail(source),
            by.0
        )),
    ));
}

// ------------------------------------------------------------------------------------------------
// Gates
// ------------------------------------------------------------------------------------------------

/// Whether `faction`'s map has `source` in sight now: the tile itself, or the tile a herd stands on.
pub(crate) fn sees_source_now(world: &World, faction: FactionId, source: &SourceRef) -> bool {
    let tile = match source {
        SourceRef::Tile { x, y } => Some(UVec2::new(*x, *y)),
        SourceRef::Herd { id } => world
            .get_resource::<HerdRegistry>()
            .and_then(|herds| herds.herds.iter().find(|herd| herd.id == *id))
            .map(|herd| herd.position()),
    };
    let fog = world
        .get_resource::<SimulationConfig>()
        .is_none_or(|config| config.fog_enabled);
    match world.get_resource::<VisibilityLedger>() {
        Some(ledger) => ledger.is_in_sight(fog, faction, tile),
        None => !fog && tile.is_some(),
    }
}

fn is_hostile(world: &World, a: FactionId, b: FactionId) -> bool {
    world
        .get_resource::<Hostilities>()
        .is_some_and(|hostilities| hostilities.is_hostile(a, b))
}

/// Whether `demander` already has a demand on `source` open to `receiver`.
fn demand_is_open(
    world: &World,
    demander: FactionId,
    receiver: FactionId,
    source: &SourceRef,
) -> bool {
    world.get_resource::<PendingDealings>().is_some_and(|book| {
        book.iter().any(|dealing| {
            dealing.sender_faction == demander
                && dealing.receiver_faction == receiver
                && matches!(
                    dealing.warn.as_ref().map(|warn| &warn.terms),
                    Some(WarnTerms::Demand { source: open }) if open == source
                )
        })
    })
}

/// **Every gate a demand passes when it is sent, by either carrier.** Another people's; not hostile;
/// the demander's map has the source in sight now and the addressed people works it (either failure
/// is the ONE refusal [`NOBODY_THERE`], so nothing leaks); no demand from the demander on that source
/// is open; no contract binds the demander to leave that people alone there.
pub fn check_demand(
    world: &mut World,
    demander: FactionId,
    receiver: FactionId,
    source: &SourceRef,
    verb: &str,
) -> Result<(), String> {
    if demander == receiver {
        return Err(format!(
            "{verb}: that band is one of your own people's - nobody is told to leave their own \
             source."
        ));
    }
    check_not_hostile(world, demander, receiver, verb)?;
    // Only a tribe can talk about it, and only about a place its own people works too. Both come
    // before the sight check so nothing leaks about a place the demander cannot see.
    if !crate::tribe::has_tribe(world, demander) {
        return Err(format!("{verb}: {NO_TRIBE_TO_DEMAND}."));
    }
    if !works_source(world, demander, source) {
        return Err(format!("{verb}: {NOT_WORKED_BY_YOU}."));
    }
    if !(sees_source_now(world, demander, source) && works_source(world, receiver, source)) {
        return Err(format!("{verb}: {NOBODY_THERE}."));
    }
    if demand_is_open(world, demander, receiver, source) {
        return Err(format!(
            "{verb}: you have already told them to leave there; wait for their answer."
        ));
    }
    if agreed_to_leave_alone(world, demander, receiver, source) {
        return Err(format!("{verb}: {LEFT_ALONE_REASON}"));
    }
    Ok(())
}

/// Why a demand is not made: the demander's people have agreed to leave the receiver alone there.
const LEFT_ALONE_REASON: &str = "your people have agreed to leave them alone there.";

/// **Whether `demander` has agreed to leave `receiver` alone on `source`**: a pay-to-stay contract
/// binds it (in any state), or it has promised the source away to `receiver`. Asked when a demand is
/// sent and again when its envoy arrives, since either may have been agreed while the envoy walked.
fn agreed_to_leave_alone(
    world: &World,
    demander: FactionId,
    receiver: FactionId,
    source: &SourceRef,
) -> bool {
    world
        .get_resource::<StayContracts>()
        .is_some_and(|contracts| contracts.covers(demander, receiver, source))
        || world
            .get_resource::<LeavePromises>()
            .is_some_and(|promises| promises.contains(demander, receiver, source))
}

/// **One envoy still walking with a demand or a stay offer** the receiving people has not heard
/// yet. The one reading behind both the send gates' refusal and the wire's `onTheWay` list.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EnvoyOnTheWay {
    /// The sending people.
    pub from: FactionId,
    /// The people it is bound for.
    pub to: FactionId,
    pub kind: DealingKind,
    pub source: SourceRef,
    /// The envoy party's band id.
    pub party: BandId,
    /// The envoy has delivered and is walking home with the answer: the sender has not heard it yet.
    pub returning: bool,
}

impl EnvoyOnTheWay {
    /// This party as a message on its way: an envoy of `from` with a demand or a stay offer that is
    /// still walking out (`Outbound`), or walking home (`Returning`) with an answer not yet reported
    /// (`outcome: Some`). Waiting in the camp, recalled (returning with no outcome) and delivered
    /// envoys are not rows. The outcome itself is never read out of here.
    pub fn of(from: FactionId, party: BandId, expedition: &Expedition) -> Option<Self> {
        let returning = match expedition.phase {
            ExpeditionPhase::Outbound => false,
            ExpeditionPhase::Returning => true,
            _ => return None,
        };
        let ExpeditionMission::Trade {
            terms:
                crate::components::ShipmentTerms::Envoy {
                    errand, outcome, ..
                },
            destination_faction,
            ..
        } = &expedition.mission
        else {
            return None;
        };
        if outcome.is_some() != returning {
            return None;
        }
        let (kind, source) = match errand {
            EnvoyErrand::Demand { source } => (DealingKind::Demand, source.clone()),
            EnvoyErrand::StayOffer(terms) => (DealingKind::StayOffer, terms.source.clone()),
            EnvoyErrand::Treaty(_) | EnvoyErrand::Peace => return None,
        };
        Some(Self {
            from,
            to: *destination_faction,
            kind,
            source,
            party,
            returning,
        })
    }
}

/// **Every envoy still walking with a demand or a stay offer**, from the parties given
/// (`(sending people, party band id, party)`), in party order.
pub fn envoys_on_the_way<'a>(
    parties: impl Iterator<Item = (FactionId, BandId, &'a Expedition)>,
) -> Vec<EnvoyOnTheWay> {
    let mut found: Vec<EnvoyOnTheWay> = parties
        .filter_map(|(from, party, expedition)| EnvoyOnTheWay::of(from, party, expedition))
        .collect();
    found.sort_by_key(|row| row.party);
    found
}

/// The refusal a second message about one source to one people reads while the first still walks.
pub const MESSAGE_ALREADY_ON_ITS_WAY: &str = "your message about that is already on its way";

/// The refusal while the envoy that carried the first message is walking home with the answer.
pub const ENVOY_NOT_HOME_YET: &str = "your envoy about that is not home yet";

/// **Is a message of `from` about `source` to `to` still walking, out or home?** A demand and a
/// stay offer block each other. `Some(refusal)` reads true for each case.
pub fn message_on_its_way(
    world: &mut World,
    from: FactionId,
    to: FactionId,
    source: &SourceRef,
) -> Option<&'static str> {
    let mut query = world.query::<(&BandId, &Expedition, &PopulationCohort)>();
    envoys_on_the_way(
        query
            .iter(world)
            .map(|(band, expedition, cohort)| (cohort.faction, *band, expedition)),
    )
    .iter()
    .find(|row| row.from == from && row.to == to && row.source == *source)
    .map(|row| {
        if row.returning {
            ENVOY_NOT_HOME_YET
        } else {
            MESSAGE_ALREADY_ON_ITS_WAY
        }
    })
}

/// The shipment gate of a demand: the destination, then every gate of [`check_demand`].
pub fn gate_demand(
    world: &mut World,
    faction: FactionId,
    home: Entity,
    destination_band: u64,
    source: &SourceRef,
    verb: &str,
) -> Result<ShipmentGate, String> {
    let gate = check_destination(world, faction, home, destination_band, verb)?;
    check_demand(world, faction, gate.destination_faction, source, verb)?;
    if let Some(refusal) = message_on_its_way(world, faction, gate.destination_faction, source) {
        return Err(format!("{verb}: {refusal}."));
    }
    Ok(gate)
}

/// **The terms of a pay-to-stay offer a sender may make unasked**: another people, not hostile, at
/// least [`MIN_STAY_TURNS`] turns, something to pay, a source the sender's people works, and the
/// goods in the sending band's store.
#[allow(clippy::too_many_arguments)] // the verb's own words
pub fn gate_stay_offer(
    world: &mut World,
    faction: FactionId,
    home: Entity,
    destination_band: u64,
    source: &SourceRef,
    turns: u32,
    pay: &[TradeCargoItem],
    verb: &str,
) -> Result<(ShipmentGate, StayTerms), String> {
    let gate = check_destination(world, faction, home, destination_band, verb)?;
    check_not_own_people(faction, gate.destination_faction, verb)?;
    check_not_hostile(world, faction, gate.destination_faction, verb)?;
    if !crate::tribe::has_tribe(world, faction) {
        return Err(format!("{verb}: {NO_TRIBE_TO_OFFER_STAY}."));
    }
    let goods = check_stay_terms(world, turns, pay, verb)?;
    if !works_source(world, faction, source) {
        return Err(format!("{verb}: {NOT_WORKED_BY_YOU}."));
    }
    if let Some(refusal) = message_on_its_way(world, faction, gate.destination_faction, source) {
        return Err(format!("{verb}: {refusal}."));
    }
    held_by_band(world, home, &goods, verb)?;
    let terms = StayTerms {
        source: source.clone(),
        turns,
        goods,
        payer: faction,
        demander: gate.destination_faction,
        answers_demand: false,
    };
    Ok((gate, terms))
}

/// `turns` is at least [`MIN_STAY_TURNS`] and `pay` names something; the goods resolved.
fn check_stay_terms(
    world: &World,
    turns: u32,
    pay: &[TradeCargoItem],
    verb: &str,
) -> Result<GoodsLines, String> {
    if turns < MIN_STAY_TURNS {
        return Err(format!(
            "{verb}: a contract runs at least {MIN_STAY_TURNS} turn(s); got {turns}."
        ));
    }
    let goods = GoodsLines::resolve(world, pay, verb)?;
    if goods.is_empty() {
        return Err(format!("{verb}: name the goods to pay."));
    }
    Ok(goods)
}

fn held_by_band(world: &World, band: Entity, goods: &GoodsLines, verb: &str) -> Result<(), String> {
    let Some(cohort) = world.get::<PopulationCohort>(band) else {
        return Err(format!("{verb}: the band has no store to pay from."));
    };
    goods.held_in(&cohort.stores, verb)
}

/// **An offer of peace is only for two hostile peoples**: another people, and hostile now.
pub fn gate_peace(
    world: &World,
    faction: FactionId,
    destination_faction: FactionId,
    verb: &str,
) -> Result<(), String> {
    check_not_own_people(faction, destination_faction, verb)?;
    if !is_hostile(world, faction, destination_faction) {
        return Err(format!("{verb}: your peoples are not hostile."));
    }
    Ok(())
}

// ------------------------------------------------------------------------------------------------
// Sending over a standing link
// ------------------------------------------------------------------------------------------------

/// The proposer's resident band, as `faction`'s own.
fn own_band(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    verb: &str,
) -> Result<Entity, String> {
    let Some(entity) = resident_band_entity(world, band) else {
        return Err(format!("{verb}: band {} is not a band.", band.0));
    };
    match world.get::<PopulationCohort>(entity) {
        Some(cohort) if cohort.faction == faction => Ok(entity),
        _ => Err(format!(
            "{verb}: band {} is not one of your people's bands.",
            band.0
        )),
    }
}

fn require_standing_link(
    world: &mut World,
    from: BandId,
    to: BandId,
    verb: &str,
    what: &str,
) -> Result<(), String> {
    if bands_have_standing_link(world, from, to) {
        Ok(())
    } else {
        Err(format!(
            "{verb}: no standing link to band {} - a kept road must run the whole way between \
             you; send an envoy instead of {what}.",
            to.0
        ))
    }
}

/// Post a warn-off dealing: into the book, with its feed lines.
#[allow(clippy::too_many_arguments)] // both ends, the party, what it carries and the proposal
pub fn post_warn_dealing(
    world: &mut World,
    ends: &DealingEnds,
    party: Option<BandId>,
    party_workers: u32,
    goods_sent: LocalStore,
    proposal: WarnProposal,
) -> DealingId {
    let tick = world.resource::<SimulationTick>().0;
    let wait = offer_wait_turns(world);
    let dealing = Dealing {
        id: DealingId::default(),
        kind: proposal.terms.kind(),
        sender_faction: ends.sender_faction,
        sender_band: ends.sender_band,
        receiver_faction: ends.receiver_faction,
        receiver_band: ends.receiver_band,
        party,
        party_workers,
        goods_sent,
        goods_asked: LocalStore::new(),
        agreement: None,
        treaty: None,
        warn: Some(proposal.clone()),
        posted_turn: tick,
        expires_turn: tick + u64::from(wait),
    };
    let id = world.resource_mut::<PendingDealings>().post(dealing);
    let names = HerdNames::of(world);
    push_warn_posted_events(
        &mut world.resource_mut::<CommandEventLog>(),
        tick,
        id,
        ends,
        &proposal,
        &names,
    );
    id
}

/// **Tell another people to leave a source over a standing link** (`demand_leave`): posts a
/// [`DealingKind::Demand`] the turn it is made. Fails closed before recording anything.
pub fn send_demand(
    world: &mut World,
    faction: FactionId,
    home_band: BandId,
    destination: BandId,
    source: SourceRef,
) -> Result<DealingId, String> {
    let home = own_band(world, faction, home_band, DEMAND_VERB)?;
    let gate = gate_demand(world, faction, home, destination.0, &source, DEMAND_VERB)?;
    require_standing_link(
        world,
        home_band,
        gate.destination_band,
        DEMAND_VERB,
        "a demand",
    )?;
    let ends = DealingEnds {
        sender_faction: faction,
        sender_band: home_band,
        receiver_faction: gate.destination_faction,
        receiver_band: gate.destination_band,
    };
    Ok(post_warn_dealing(
        world,
        &ends,
        None,
        0,
        LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::Demand { source },
            carrier: TreatyCarrier::Road,
        },
    ))
}

/// **Offer to pay to stay over a standing link** (`offer_stay`): the sender is the payer.
#[allow(clippy::too_many_arguments)] // the verb's own words
pub fn send_stay_offer(
    world: &mut World,
    faction: FactionId,
    home_band: BandId,
    destination: BandId,
    source: SourceRef,
    turns: u32,
    pay: &[TradeCargoItem],
) -> Result<DealingId, String> {
    let home = own_band(world, faction, home_band, STAY_VERB)?;
    let (gate, terms) = gate_stay_offer(
        world,
        faction,
        home,
        destination.0,
        &source,
        turns,
        pay,
        STAY_VERB,
    )?;
    require_standing_link(
        world,
        home_band,
        gate.destination_band,
        STAY_VERB,
        "an offer",
    )?;
    let ends = DealingEnds {
        sender_faction: faction,
        sender_band: home_band,
        receiver_faction: gate.destination_faction,
        receiver_band: gate.destination_band,
    };
    Ok(post_warn_dealing(
        world,
        &ends,
        None,
        0,
        LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::StayOffer(terms),
            carrier: TreatyCarrier::Road,
        },
    ))
}

/// **Offer peace over a standing link** (`propose_peace`), allowed only while hostile.
pub fn send_peace(
    world: &mut World,
    faction: FactionId,
    home_band: BandId,
    destination: BandId,
) -> Result<DealingId, String> {
    let home = own_band(world, faction, home_band, PEACE_VERB)?;
    let gate = check_destination(world, faction, home, destination.0, PEACE_VERB)?;
    gate_peace(world, faction, gate.destination_faction, PEACE_VERB)?;
    require_standing_link(world, home_band, gate.destination_band, PEACE_VERB, "peace")?;
    let ends = DealingEnds {
        sender_faction: faction,
        sender_band: home_band,
        receiver_faction: gate.destination_faction,
        receiver_band: gate.destination_band,
    };
    Ok(post_warn_dealing(
        world,
        &ends,
        None,
        0,
        LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::Peace,
            carrier: TreatyCarrier::Road,
        },
    ))
}

// ------------------------------------------------------------------------------------------------
// An envoy arrives
// ------------------------------------------------------------------------------------------------

/// **Post what an arrived envoy came to say** - an exclusive system, after `advance_expeditions`
/// and before `advance_dealings`. An envoy of a demand, a stay offer or peace stands in the camp
/// (`AwaitingOrders`) with nothing posted yet; here the errand is rechecked and either posted (the
/// party keeps waiting for the answer) or dropped (the party walks home with what it carried):
///
/// - a demand whose addressed people no longer works the source, or one already open, posts nothing;
/// - peace between peoples that are no longer hostile posts nothing.
///
/// Hostility closing the camp's door is [`crate::components::ExpeditionMission::passes_hostile_camp`]'s,
/// at arrival.
pub fn post_arrived_envoys(world: &mut World) {
    let tick = world.resource::<SimulationTick>().0;
    struct Arrived {
        entity: Entity,
        party: BandId,
        home: Entity,
        errand: EnvoyErrand,
        destination_band: BandId,
        destination_faction: FactionId,
        faction: FactionId,
        workers: u32,
        cargo: LocalStore,
    }
    let mut query = world.query::<(Entity, &BandId, &Expedition, &PopulationCohort)>();
    let waiting: Vec<Arrived> = query
        .iter(world)
        .filter(|(_, _, expedition, _)| expedition.phase == ExpeditionPhase::AwaitingOrders)
        .filter_map(|(entity, party, expedition, cohort)| {
            let ExpeditionMission::Trade {
                terms:
                    crate::components::ShipmentTerms::Envoy {
                        errand,
                        outcome: None,
                    },
                destination_band,
                destination_faction,
                ..
            } = &expedition.mission
            else {
                return None;
            };
            if matches!(errand, EnvoyErrand::Treaty(_)) {
                return None;
            }
            Some(Arrived {
                entity,
                party: *party,
                home: expedition.home_band,
                errand: errand.clone(),
                destination_band: *destination_band,
                destination_faction: *destination_faction,
                faction: cohort.faction,
                workers: cohort.work_pool(),
                cargo: expedition.cargo.clone(),
            })
        })
        .collect();
    for arrived in waiting {
        let posted = world
            .resource::<PendingDealings>()
            .iter()
            .any(|dealing| dealing.party == Some(arrived.party));
        if posted {
            continue;
        }
        let Some(sender_band) = world.get::<BandId>(arrived.home).copied() else {
            send_party_home(world, Some(arrived.entity), None);
            continue;
        };
        let Some(terms) = arrived.errand.warn_terms() else {
            continue;
        };
        let reason = match &terms {
            WarnTerms::Demand { source } => {
                if !works_source(world, arrived.destination_faction, source) {
                    Some(format!("{NOBODY_THERE}."))
                } else if demand_is_open(
                    world,
                    arrived.faction,
                    arrived.destination_faction,
                    source,
                ) {
                    Some("a demand there is already waiting for an answer.".to_string())
                } else if agreed_to_leave_alone(
                    world,
                    arrived.faction,
                    arrived.destination_faction,
                    source,
                ) {
                    Some(LEFT_ALONE_REASON.to_string())
                } else {
                    None
                }
            }
            WarnTerms::Peace => (!is_hostile(world, arrived.faction, arrived.destination_faction))
                .then(|| "your peoples are no longer hostile.".to_string()),
            WarnTerms::StayOffer(_) => None,
        };
        if let Some(reason) = reason {
            send_party_home(world, Some(arrived.entity), None);
            world.resource_mut::<CommandEventLog>().push(
                CommandEventEntry::new(
                    tick,
                    CommandEventKind::Dealing,
                    arrived.faction,
                    format!("Your envoy returns with nothing said: {reason}"),
                    Some(format!(
                        "status=withdrawn kind={} carrier=envoy destination={} reported=envoy \
                         with={}{}",
                        terms.kind().as_str(),
                        arrived.destination_band.0,
                        arrived.destination_faction.0,
                        terms.source_detail()
                    )),
                )
                .with_band(sender_band),
            );
            continue;
        }
        let ends = DealingEnds {
            sender_faction: arrived.faction,
            sender_band,
            receiver_faction: arrived.destination_faction,
            receiver_band: arrived.destination_band,
        };
        post_warn_dealing(
            world,
            &ends,
            Some(arrived.party),
            arrived.workers,
            arrived.cargo,
            WarnProposal {
                terms,
                carrier: TreatyCarrier::Envoy,
            },
        );
    }
}

/// Turn a party for home, recording `outcome` on it when it is an envoy.
fn send_party_home(world: &mut World, party: Option<Entity>, outcome: Option<EnvoyOutcome>) {
    if let Some(mut expedition) = party.and_then(|party| world.get_mut::<Expedition>(party)) {
        if let Some(outcome) = outcome {
            set_envoy_outcome(&mut expedition, outcome);
        }
        expedition.after_dealing();
    }
}

/// **An envoy of a warn-off errand is home, and its people learn the answer.** Writes the sender's
/// feed line and, when the receiving people countered with a stay offer, posts it into the book,
/// carried by the envoy so answering it needs no road.
#[allow(clippy::too_many_arguments)] // a Bevy system / the feed writers take what they read
pub fn report_warn_envoy_home(
    log: &mut CommandEventLog,
    pending: Option<&mut PendingDealings>,
    tick: u64,
    wait: u32,
    ends: &DealingEnds,
    errand: &EnvoyErrand,
    outcome: &EnvoyOutcome,
    names: &HerdNames,
) {
    let Some(terms) = errand.warn_terms() else {
        return;
    };
    let noun = terms.noun(names);
    let receiver = band_label(ends.receiver_band);
    let (status, line) = match outcome {
        EnvoyOutcome::Accepted => (
            "accepted",
            format!("Your envoy returns: {receiver} accepted your {noun}"),
        ),
        EnvoyOutcome::Refused => (
            "refused",
            format!("Your envoy returns: {receiver} refused your {noun}"),
        ),
        EnvoyOutcome::Expired => (
            "expired",
            format!("Your envoy returns: {receiver} never answered your {noun}"),
        ),
        EnvoyOutcome::Countered(_) | EnvoyOutcome::CounteredStay(_) => (
            "countered",
            format!("Your envoy returns: {receiver} answered your {noun} with an offer of its own"),
        ),
    };
    log.push(
        CommandEventEntry::new(
            tick,
            CommandEventKind::Dealing,
            ends.sender_faction,
            line,
            Some(format!(
                "status={status} kind={} carrier=envoy destination={} reported=envoy with={}{}",
                terms.kind().as_str(),
                ends.receiver_band.0,
                ends.receiver_faction.0,
                terms.source_detail()
            )),
        )
        .with_band(ends.sender_band),
    );
    if let (EnvoyOutcome::CounteredStay(counter), Some(pending)) = (outcome, pending) {
        let proposal = WarnProposal {
            terms: WarnTerms::StayOffer(counter.clone()),
            carrier: TreatyCarrier::Envoy,
        };
        let counter_ends = DealingEnds {
            sender_faction: ends.receiver_faction,
            sender_band: ends.receiver_band,
            receiver_faction: ends.sender_faction,
            receiver_band: ends.sender_band,
        };
        let id = pending.post(Dealing {
            id: DealingId::default(),
            kind: DealingKind::StayOffer,
            sender_faction: counter_ends.sender_faction,
            sender_band: counter_ends.sender_band,
            receiver_faction: counter_ends.receiver_faction,
            receiver_band: counter_ends.receiver_band,
            party: None,
            party_workers: 0,
            goods_sent: LocalStore::new(),
            goods_asked: LocalStore::new(),
            agreement: None,
            treaty: None,
            warn: Some(proposal.clone()),
            posted_turn: tick,
            expires_turn: tick + u64::from(wait),
        });
        push_warn_posted_events(log, tick, id, &counter_ends, &proposal, names);
    }
}

// ------------------------------------------------------------------------------------------------
// Answering
// ------------------------------------------------------------------------------------------------

/// **The carrier still holds**: a standing link (road) or the envoy standing in the camp. Otherwise
/// the dealing is withdrawn (nothing recorded as refused) and the answer fails. `Ok(None)` is a road
/// or an envoy-less counter; `Ok(Some(party))` the standing envoy.
fn carrier_holds(
    world: &mut World,
    dealing: &Dealing,
    proposal: &WarnProposal,
    ends: &DealingEnds,
    tick: u64,
) -> Result<Option<Entity>, String> {
    let id = dealing.id;
    let withdraw = |world: &mut World, tell_sender: bool| {
        world.resource_mut::<PendingDealings>().remove(id);
        let names = HerdNames::of(world);
        push_warn_events(
            &mut world.resource_mut::<CommandEventLog>(),
            tick,
            id,
            ends,
            &proposal.terms,
            WarnStatus::Withdrawn,
            tell_sender,
            &names,
        );
    };
    match (proposal.carrier, dealing.party) {
        (TreatyCarrier::Road, _) => {
            if !bands_have_standing_link(world, ends.sender_band, ends.receiver_band) {
                withdraw(world, true);
                return Err(format!(
                    "{ANSWER_VERB}: the road between band {} and band {} no longer holds - the \
                     dealing was withdrawn.",
                    ends.sender_band.0, ends.receiver_band.0
                ));
            }
            Ok(None)
        }
        (TreatyCarrier::Envoy, Some(party)) => {
            let standing = party_entity(world, party).filter(|&entity| {
                world
                    .get::<Expedition>(entity)
                    .is_some_and(|expedition| expedition.phase == ExpeditionPhase::AwaitingOrders)
            });
            match standing {
                Some(entity) => Ok(Some(entity)),
                None => {
                    withdraw(world, false);
                    Err(format!(
                        "{ANSWER_VERB}: the envoy that made dealing {} has gone.",
                        id.0
                    ))
                }
            }
        }
        (TreatyCarrier::Envoy, None) => Ok(None),
    }
}

/// **Answer a demand, a stay offer or an offer of peace.** Fails closed before anything moves; the
/// kinds are described in the module docs.
pub fn answer_warn(
    world: &mut World,
    dealing: Dealing,
    answer: &DealingAnswer,
    tick: u64,
) -> Result<AnswerReport, String> {
    let id = dealing.id;
    let ends = DealingEnds::of(&dealing);
    let Some(proposal) = dealing.warn.clone() else {
        world.resource_mut::<PendingDealings>().remove(id);
        return Err(format!("{ANSWER_VERB}: dealing {} carries no terms.", id.0));
    };
    let party = carrier_holds(world, &dealing, &proposal, &ends, tick)?;
    let tell_sender = party.is_none();
    if matches!(proposal.terms, WarnTerms::Peace)
        && !is_hostile(world, ends.sender_faction, ends.receiver_faction)
    {
        world.resource_mut::<PendingDealings>().remove(id);
        send_party_home(world, party, Some(EnvoyOutcome::Expired));
        let names = HerdNames::of(world);
        push_warn_events(
            &mut world.resource_mut::<CommandEventLog>(),
            tick,
            id,
            &ends,
            &proposal.terms,
            WarnStatus::Withdrawn,
            tell_sender,
            &names,
        );
        return Err(format!(
            "{ANSWER_VERB}: your peoples are no longer hostile - the offer of peace was withdrawn."
        ));
    }
    let kind = dealing.kind;
    match answer {
        DealingAnswer::Refuse => {
            send_party_home(world, party, Some(EnvoyOutcome::Refused));
            world.resource_mut::<PendingDealings>().remove(id);
            note_refusal(world, &dealing, &proposal.terms, tick);
            let names = HerdNames::of(world);
            push_warn_events(
                &mut world.resource_mut::<CommandEventLog>(),
                tick,
                id,
                &ends,
                &proposal.terms,
                WarnStatus::Refused,
                tell_sender,
                &names,
            );
            Ok(AnswerReport::bare(id, kind, false))
        }
        DealingAnswer::Accept { returned } => {
            if !returned.is_empty() {
                return Err(format!(
                    "{ANSWER_VERB}: the terms of dealing {} are already written; accept it as it \
                     stands, or counter.",
                    id.0
                ));
            }
            if resident_band_entity(world, ends.receiver_band).is_none() {
                return Err(format!(
                    "{ANSWER_VERB}: band {} is not there to answer.",
                    ends.receiver_band.0
                ));
            }
            match &proposal.terms {
                WarnTerms::Demand { source } => {
                    world.resource_mut::<PendingDealings>().remove(id);
                    apply_leave(
                        world,
                        ends.receiver_faction,
                        ends.sender_faction,
                        source,
                        tick,
                    );
                    send_party_home(world, party, Some(EnvoyOutcome::Accepted));
                    let names = HerdNames::of(world);
                    push_warn_events(
                        &mut world.resource_mut::<CommandEventLog>(),
                        tick,
                        id,
                        &ends,
                        &proposal.terms,
                        WarnStatus::Accepted,
                        tell_sender,
                        &names,
                    );
                    Ok(AnswerReport::bare(id, kind, true))
                }
                WarnTerms::StayOffer(terms) => {
                    accept_stay(world, &dealing, &proposal, terms, party, tick)
                }
                WarnTerms::Peace => {
                    world.resource_mut::<PendingDealings>().remove(id);
                    if let Some(entity) = party {
                        hand_over_peace_goods(world, entity, ends.receiver_band, &ends);
                    }
                    make_peace(world, ends.sender_faction, ends.receiver_faction);
                    withdraw_peace_between(world, ends.sender_faction, ends.receiver_faction);
                    send_party_home(world, party, Some(EnvoyOutcome::Accepted));
                    let names = HerdNames::of(world);
                    push_warn_events(
                        &mut world.resource_mut::<CommandEventLog>(),
                        tick,
                        id,
                        &ends,
                        &proposal.terms,
                        WarnStatus::Accepted,
                        tell_sender,
                        &names,
                    );
                    Ok(AnswerReport::bare(id, kind, true))
                }
            }
        }
        DealingAnswer::CounterStay { turns, pay } => {
            counter_stay(world, &dealing, &proposal, party, *turns, pay, tick)
        }
        DealingAnswer::Counter { .. } | DealingAnswer::CounterTerms { .. } => Err(format!(
            "{ANSWER_VERB}: dealing {} is answered with accept, refuse or a pay-to-stay counter \
             (turns=<n> pay <goods>).",
            id.0
        )),
    }
}

/// Record the refusal a warn-off dealing's end stands for: a refused or ignored demand, or a stay
/// offer that answers one.
fn note_refusal(world: &mut World, dealing: &Dealing, terms: &WarnTerms, tick: u64) {
    let entry = match terms {
        WarnTerms::Demand { source } => Some((
            dealing.sender_faction,
            dealing.receiver_faction,
            source.clone(),
        )),
        WarnTerms::StayOffer(stay) if stay.answers_demand => {
            Some((stay.demander, stay.payer, stay.source.clone()))
        }
        _ => None,
    };
    if let (Some((demander, refuser, source)), Some(mut refused)) =
        (entry, world.get_resource_mut::<RefusedDemands>())
    {
        refused.record(demander, refuser, source, tick);
    }
}

/// Record the refusal an expired dealing stands for. Called by the expiry pass; a withdrawal never
/// records.
pub fn note_expiry(refused: &mut RefusedDemands, dealing: &Dealing, tick: u64) {
    let Some(proposal) = dealing.warn.as_ref() else {
        return;
    };
    match &proposal.terms {
        WarnTerms::Demand { source } => refused.record(
            dealing.sender_faction,
            dealing.receiver_faction,
            source.clone(),
            tick,
        ),
        WarnTerms::StayOffer(stay) if stay.answers_demand => {
            refused.record(stay.demander, stay.payer, stay.source.clone(), tick);
        }
        _ => {}
    }
}

/// **Answer a demand or a stay offer with a stay offer back.** The original closes (told to both)
/// and a [`DealingKind::StayOffer`] goes the other way, the same payer and demander. An envoy
/// standing in the camp carries the counter home and it is posted there at the fold-back; otherwise
/// it travels the road.
fn counter_stay(
    world: &mut World,
    dealing: &Dealing,
    proposal: &WarnProposal,
    party: Option<Entity>,
    turns: u32,
    pay: &[TradeCargoItem],
    tick: u64,
) -> Result<AnswerReport, String> {
    let id = dealing.id;
    let ends = DealingEnds::of(dealing);
    let goods = check_stay_terms(world, turns, pay, ANSWER_VERB)?;
    let counter_terms = match &proposal.terms {
        WarnTerms::Demand { source } => StayTerms {
            source: source.clone(),
            turns,
            goods,
            payer: ends.receiver_faction,
            demander: ends.sender_faction,
            answers_demand: true,
        },
        WarnTerms::StayOffer(old) => StayTerms {
            turns,
            goods,
            ..old.clone()
        },
        WarnTerms::Peace => {
            return Err(format!(
                "{ANSWER_VERB}: an offer of peace is accepted or refused, not countered."
            ));
        }
    };
    // The answering band must hold what it would pay.
    if counter_terms.payer == ends.receiver_faction {
        let band = resident_band_entity(world, ends.receiver_band).ok_or_else(|| {
            format!(
                "{ANSWER_VERB}: band {} is not there to answer.",
                ends.receiver_band.0
            )
        })?;
        held_by_band(world, band, &counter_terms.goods, ANSWER_VERB)?;
    }
    // **A counter is a new offer and travels like one**: along the road it came by, or home with the
    // envoy; a counter on a dealing an envoy brought home needs a standing link.
    let carrier = if proposal.carrier == TreatyCarrier::Envoy && party.is_none() {
        if !bands_have_standing_link(world, ends.sender_band, ends.receiver_band) {
            return Err(format!(
                "{ANSWER_VERB}: no standing link to band {} carries a counter - accept or refuse \
                 this offer, or send an envoy (send_envoy).",
                ends.sender_band.0
            ));
        }
        TreatyCarrier::Road
    } else {
        proposal.carrier
    };
    world.resource_mut::<PendingDealings>().remove(id);
    let names = HerdNames::of(world);
    push_warn_events(
        &mut world.resource_mut::<CommandEventLog>(),
        tick,
        id,
        &ends,
        &proposal.terms,
        WarnStatus::Countered,
        party.is_none(),
        &names,
    );
    if let Some(entity) = party {
        send_party_home(
            world,
            Some(entity),
            Some(EnvoyOutcome::CounteredStay(counter_terms)),
        );
        return Ok(AnswerReport::bare(id, dealing.kind, false));
    }
    let counter_ends = DealingEnds {
        sender_faction: ends.receiver_faction,
        sender_band: ends.receiver_band,
        receiver_faction: ends.sender_faction,
        receiver_band: ends.sender_band,
    };
    let new_id = post_warn_dealing(
        world,
        &counter_ends,
        None,
        0,
        LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::StayOffer(counter_terms),
            carrier,
        },
    );
    Ok(AnswerReport {
        counter: Some(new_id),
        ..AnswerReport::bare(id, dealing.kind, false)
    })
}

// ------------------------------------------------------------------------------------------------
// Pay to stay
// ------------------------------------------------------------------------------------------------

/// **The payer's party, as the server must launch it.** Everything the launch needs, and the id the
/// contract will take ([`register_stay_payment`]).
#[derive(Debug, Clone, PartialEq)]
pub struct StayLaunch {
    pub dealing: DealingId,
    pub contract: u64,
    pub payer: FactionId,
    pub demander: FactionId,
    pub payer_band: BandId,
    pub demander_band: BandId,
    pub source: SourceRef,
    pub goods: GoodsLines,
    pub turns: u32,
    pub workers: u32,
}

/// The fewest workers whose pack carries `goods`, or the reason the band cannot send them.
fn payment_workers(
    world: &World,
    faction: FactionId,
    band: Entity,
    goods: &GoodsLines,
) -> Result<u32, String> {
    let cohort = world
        .get::<PopulationCohort>(band)
        .ok_or_else(|| "the paying band has no store".to_string())?;
    goods
        .held_in(&cohort.stores, "the payment")
        .map_err(|reason| reason.replace("the payment: ", ""))?;
    let pack = pack_of(world, faction);
    let mass = goods.mass(&pack, &crate::dealings::materials_of(world));
    let available = cohort.work_pool();
    (MIN_PARTY_WORKERS..=available)
        .find(|workers| carry_capacity(*workers, &pack).to_f32() >= mass)
        .ok_or_else(|| format!("the band's {available} workers cannot carry a load of {mass:.2}"))
}

/// **A stay offer is accepted**: the agreement is struck and the payer's band is to send its party.
/// The contract itself is stored when the server has launched the party ([`register_stay_payment`]).
/// A payer that cannot pay at acceptance (no goods, no hands for the load) leaves no contract and
/// its word drops as an unpaid trade does.
fn accept_stay(
    world: &mut World,
    dealing: &Dealing,
    proposal: &WarnProposal,
    terms: &StayTerms,
    party: Option<Entity>,
    tick: u64,
) -> Result<AnswerReport, String> {
    let id = dealing.id;
    let ends = DealingEnds::of(dealing);
    let tell_sender = party.is_none();
    let payer_answers = ends.receiver_faction == terms.payer;
    let (payer_band, demander_band) = if payer_answers {
        (ends.receiver_band, ends.sender_band)
    } else {
        (ends.sender_band, ends.receiver_band)
    };
    if resident_band_entity(world, demander_band).is_none() {
        return Err(format!(
            "{ANSWER_VERB}: band {} is not there to be paid.",
            demander_band.0
        ));
    }
    world.resource_mut::<PendingDealings>().remove(id);
    send_party_home(world, party, Some(EnvoyOutcome::Accepted));
    let workers = match resident_band_entity(world, payer_band) {
        Some(band) => payment_workers(world, terms.payer, band, &terms.goods),
        None => Err(format!("band {} is no longer there", payer_band.0)),
    };
    match workers {
        Ok(workers) => {
            let names = HerdNames::of(world);
            push_warn_events(
                &mut world.resource_mut::<CommandEventLog>(),
                tick,
                id,
                &ends,
                &proposal.terms,
                WarnStatus::Accepted,
                tell_sender,
                &names,
            );
            let contract = world.resource::<StayContracts>().next_id();
            Ok(AnswerReport {
                stay_launch: Some(StayLaunch {
                    dealing: id,
                    contract,
                    payer: terms.payer,
                    demander: terms.demander,
                    payer_band,
                    demander_band,
                    source: terms.source.clone(),
                    goods: terms.goods.clone(),
                    turns: terms.turns,
                    workers,
                }),
                ..AnswerReport::bare(id, dealing.kind, true)
            })
        }
        Err(reason) => {
            let names = HerdNames::of(world);
            push_warn_events(
                &mut world.resource_mut::<CommandEventLog>(),
                tick,
                id,
                &ends,
                &proposal.terms,
                WarnStatus::Failed,
                tell_sender,
                &names,
            );
            record_unpaid_shipment(world, terms.demander, terms.payer, tick);
            Ok(AnswerReport {
                failed: Some(reason),
                ..AnswerReport::bare(id, dealing.kind, true)
            })
        }
    }
}

/// **The payment party is out**: store the contract as `AwaitingPayment { party }` under the id the
/// launch reserved, and clear every refused demand from that demander on that payer and source.
pub fn register_stay_payment(world: &mut World, launch: &StayLaunch, party: BandId) -> u64 {
    let id = world.resource_mut::<StayContracts>().add(StayContract {
        payer: launch.payer,
        demander: launch.demander,
        source: launch.source.clone(),
        goods: launch.goods.clone(),
        turns: launch.turns,
        state: StayState::AwaitingPayment { party },
    });
    debug_assert_eq!(
        id, launch.contract,
        "the contract id was reserved at acceptance"
    );
    world
        .resource_mut::<RefusedDemands>()
        .retain(|demander, refuser, source| {
            !(demander == launch.demander && refuser == launch.payer && *source == launch.source)
        });
    id
}

/// **The payment party could not set out**: no contract, and the payer's word drops as an unpaid
/// trade does. Both peoples are told.
pub fn fail_stay_payment(world: &mut World, launch: &StayLaunch) {
    let tick = world.resource::<SimulationTick>().0;
    record_unpaid_shipment(world, launch.demander, launch.payer, tick);
    let mut log = world.resource_mut::<CommandEventLog>();
    for (told, other, label) in [
        (
            launch.payer,
            launch.demander,
            "Your payment could not set out: the agreement is void".to_string(),
        ),
        (
            launch.demander,
            launch.payer,
            format!(
                "Faction {}'s payment could not set out: the agreement is void",
                launch.payer.0
            ),
        ),
    ] {
        push_promise_line(
            &mut log,
            tick,
            told,
            other,
            launch.payer,
            &launch.source,
            label,
            "payment_failed",
        );
    }
}

/// **A payment party that is lost, recalled or never arrives voids its contract**: removed, and the
/// payer's word drops as an unpaid trade does. Returns how many contracts were voided.
pub fn void_lost_payments(world: &mut World) -> usize {
    let tick = world.resource::<SimulationTick>().0;
    let waiting: Vec<(u64, FactionId, FactionId, BandId, SourceRef)> = world
        .resource::<StayContracts>()
        .iter()
        .filter_map(|(id, contract)| match contract.state {
            StayState::AwaitingPayment { party } => Some((
                id,
                contract.payer,
                contract.demander,
                party,
                contract.source.clone(),
            )),
            StayState::Running { .. } => None,
        })
        .collect();
    let mut parties = world.query::<(&BandId, &Expedition)>();
    let walking: Vec<BandId> = parties
        .iter(world)
        .filter(|(_, expedition)| expedition.phase != ExpeditionPhase::Returning)
        .map(|(band, _)| *band)
        .collect();
    let mut voided = 0;
    for (id, payer, demander, party, source) in waiting {
        if walking.contains(&party) {
            continue;
        }
        world.resource_mut::<StayContracts>().remove(id);
        record_unpaid_shipment(world, demander, payer, tick);
        let mut log = world.resource_mut::<CommandEventLog>();
        for (told, other, label) in [
            (
                payer,
                demander,
                "Your payment never arrived: the agreement is void".to_string(),
            ),
            (
                demander,
                payer,
                format!(
                    "Faction {}'s payment never arrived: the agreement is void",
                    payer.0
                ),
            ),
        ] {
            push_promise_line(
                &mut log,
                tick,
                told,
                other,
                payer,
                &source,
                label,
                "payment_lost",
            );
        }
        voided += 1;
    }
    voided
}

// ------------------------------------------------------------------------------------------------
// Peace
// ------------------------------------------------------------------------------------------------

/// **An envoy's goods change hands when peace is accepted**: the party's cargo lands in the
/// receiving band.
fn hand_over_peace_goods(
    world: &mut World,
    party: Entity,
    receiver_band: BandId,
    ends: &DealingEnds,
) {
    let Some(receiver) = resident_band_entity(world, receiver_band) else {
        return;
    };
    let party_band = world.get::<BandId>(party).copied();
    let Some(mut cargo) = world
        .get_mut::<Expedition>(party)
        .map(|mut expedition| std::mem::take(&mut expedition.cargo))
    else {
        return;
    };
    let sender = crate::components::TransferCounterparty {
        band: ends.sender_band,
        faction: ends.sender_faction,
    };
    {
        let mut query = world.query::<(&mut PopulationCohort, Option<&mut LaborAllocation>)>();
        if let Ok((mut host, mut allocation)) = query.get_mut(world, receiver) {
            crate::systems::land_cargo_at_band(
                &mut cargo,
                &mut host,
                allocation.as_deref_mut(),
                Some(sender),
                party_band,
            );
        }
    }
    if let Some(mut expedition) = world.get_mut::<Expedition>(party) {
        expedition.cargo = cargo;
    }
}

/// **Withdraw every offer of peace pending between two peoples**, in either direction: peace is
/// made (or they are hostile again) and the offer has nothing left to settle. A party standing for
/// one walks home with its cargo.
pub fn withdraw_peace_between(world: &mut World, a: FactionId, b: FactionId) {
    crate::dealings::withdraw_matching(world, a, b, |dealing| dealing.kind == DealingKind::Peace);
}

// ------------------------------------------------------------------------------------------------
// Leaving, and breaking the promise to
// ------------------------------------------------------------------------------------------------

/// The `goodwill.complied_demand` a people that leaves thinks less of the demander by.
fn diplomacy_config(world: &World) -> std::sync::Arc<DiplomacyConfig> {
    world
        .get_resource::<DiplomacyConfigHandle>()
        .map_or_else(DiplomacyConfig::builtin, DiplomacyConfigHandle::get)
}

/// **End every row a people has on a source** - the body `apply_leave` and a scatter share
/// (`docs/plan_warn_off.md` §2, §3). Every labor row of `people` on the source ends (all resident
/// bands; a tile covers forage, extract and tile rows, a herd its hunt rows), the chief's roster
/// entries and declared builds go with them, a detached raiding party after the herd turns for home
/// and the people's own tribe works on the tile are dropped (the levy pass re-adds a row for every
/// work every pass, so a work left on the list would put the people back on the source). With
/// `lose_load`, what a far row had gathered and not yet carried is lost. Ownership, promises and
/// goodwill are the caller's. Returns the bands that lost a row; the caller restaffs them once its
/// own bookkeeping stands.
pub(crate) fn end_rows_on_source(
    world: &mut World,
    people: FactionId,
    source: &SourceRef,
    lose_load: bool,
) -> Vec<Entity> {
    // Every row of the people on the source, band by band.
    let mut bands =
        world.query_filtered::<(Entity, &PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    let rows: Vec<(Entity, Vec<LaborTarget>, bool)> = bands
        .iter(world)
        .filter(|(_, cohort, _)| cohort.faction == people)
        .map(|(entity, _, allocation)| {
            let targets: Vec<LaborTarget> = allocation
                .assignments
                .iter()
                .filter(|row| SourceRef::of_target(&row.target).as_ref() == Some(source))
                .map(|row| row.target.clone())
                .collect();
            // A declared build with no row left still ends.
            let build = allocation
                .builds
                .iter()
                .any(|entry| SourceRef::of_build(&entry.source).as_ref() == Some(source));
            (entity, targets, build)
        })
        .collect();
    let mut affected: Vec<Entity> = Vec::new();
    for (band, targets, has_build) in rows {
        if targets.is_empty() && !has_build {
            continue;
        }
        for target in targets {
            crate::fauna::drop_holding_and_cancel_ring_losing(world, band, &target, lose_load);
            // The chief's roster and the hand-over mark name the row by its source key; a dropped
            // row leaves neither behind.
            if let (Some(key), Some(mut allocation)) = (
                crate::keep_on_hand::source_key(&target),
                world.get_mut::<LaborAllocation>(band),
            ) {
                allocation.order_rows.remove(&key);
                allocation.handed_rows.remove(&key);
            }
        }
        // A build declared with no row left is dropped too.
        if let Some(mut allocation) = world.get_mut::<LaborAllocation>(band) {
            let stale: Vec<BuildSource> = allocation
                .builds
                .iter()
                .filter(|entry| SourceRef::of_build(&entry.source).as_ref() == Some(source))
                .map(|entry| entry.source.clone())
                .collect();
            for build in stale {
                allocation.stop_build(&build);
            }
        }
        affected.push(band);
    }
    // A detached party raiding the herd turns for home, as a recall sends it.
    if let SourceRef::Herd { id } = source {
        let mut parties = world.query::<(&PopulationCohort, &mut Expedition)>();
        for (cohort, mut expedition) in parties.iter_mut(world) {
            if cohort.faction == people
                && matches!(&expedition.mission, ExpeditionMission::Deny { fauna_id, .. } if fauna_id == id)
            {
                expedition.phase = ExpeditionPhase::Returning;
            }
        }
    }
    if let SourceRef::Tile { x, y } = source {
        crate::tribe_levy::drop_works_on_tile(world, people, UVec2::new(*x, *y));
    }
    affected
}

/// **Leave a source** (`docs/plan_warn_off.md` §2): every labor row of `leaver`'s people on it ends
/// (all resident bands; a tile covers forage, extract and tile rows, a herd its hunt rows), the
/// declared builds go with the rows, a detached raiding party of theirs after the herd turns for
/// home, and ownership of what stands there is released (`ForagePatch::owner`, `Herd::owner`: the
/// rung and progress stay as they were). A tile improvement's `faction` is not optional, so it
/// stays as it is and [`works_source`] stops counting it while the leave promise stands. A leave
/// promise is recorded and the leaver's goodwill toward the demander takes `goodwill.complied_demand`.
pub fn apply_leave(
    world: &mut World,
    leaver: FactionId,
    demander: FactionId,
    source: &SourceRef,
    tick: u64,
) {
    let affected = end_rows_on_source(world, leaver, source, false);
    release_ownership(world, leaver, source);
    world
        .resource_mut::<LeavePromises>()
        .record(leaver, demander, source.clone(), tick);
    // **The freed hands are restaffed by the ordinary command restaff**, after the promise stands so
    // the managing passes skip the source.
    for band in affected {
        crate::yield_seed::restaff_and_reseed(world, band);
    }
    let complied = diplomacy_config(world).goodwill.complied_demand;
    if let Some(mut goodwill) = world.get_resource_mut::<Goodwill>() {
        goodwill.credit(leaver, demander, GoodwillSource::Demanded, -complied);
    }
    let names = HerdNames::of(world);
    let mut log = world.resource_mut::<CommandEventLog>();
    push_promise_line(
        &mut log,
        tick,
        leaver,
        demander,
        leaver,
        source,
        format!(
            "You left {} at the demand of Faction {}",
            source.describe(&names),
            demander.0
        ),
        "left",
    );
    push_promise_line(
        &mut log,
        tick,
        demander,
        leaver,
        leaver,
        source,
        format!(
            "Faction {} left {} at your demand",
            leaver.0,
            source.describe(&names)
        ),
        "left",
    );
}

/// Release `leaver`'s ownership of what stands on `source`.
fn release_ownership(world: &mut World, leaver: FactionId, source: &SourceRef) {
    match source {
        SourceRef::Tile { x, y } => {
            if let Some(mut forage) = world.get_resource_mut::<ForageRegistry>() {
                if let Some(patch) = forage.patch_mut(UVec2::new(*x, *y)) {
                    if patch.owner == Some(leaver) {
                        patch.owner = None;
                        patch.builder_band = None;
                    }
                }
            }
        }
        SourceRef::Herd { id } => {
            if let Some(mut herds) = world.get_resource_mut::<HerdRegistry>() {
                if let Some(herd) = herds.herds.iter_mut().find(|herd| herd.id == *id) {
                    if herd.owner == Some(leaver) {
                        herd.owner = None;
                        herd.builder_band = None;
                    }
                }
            }
        }
    }
}

/// **A people's word drops as for a broken treaty** (`word.broken_treaty`), witnessed by the people
/// wronged. The cost a broken promise and a scattered contract share.
pub(crate) fn break_word(world: &mut World, breaker: FactionId, wronged: FactionId, tick: u64) {
    if !(world.contains_resource::<PeoplesWord>()
        && world.contains_resource::<Goodwill>()
        && world.contains_resource::<KnownGoodwill>())
    {
        return;
    }
    let cost = diplomacy_config(world).word.broken_treaty;
    world.resource_scope(|world, mut word: Mut<PeoplesWord>| {
        world.resource_scope(|world, mut known: Mut<KnownGoodwill>| {
            let goodwill = world.resource::<Goodwill>();
            crate::word::witness(
                &mut word,
                goodwill,
                &mut known,
                wronged,
                breaker,
                crate::word::WordSource::Broken,
                -cost,
                tick,
            );
        });
    });
}

/// **A player's own order works a source its people promised to leave: the promise is broken.**
/// For each promise by `faction` on `source`: it is removed, the breaker's word drops as a broken
/// treaty does (`word.broken_treaty`, witnessed by both peoples) and the demand reads as refused.
/// Returns how many promises were broken. Only a player's own order calls it; the sim's automatic
/// paths skip a promised source.
pub fn break_promise_if_any(world: &mut World, faction: FactionId, source: &SourceRef) -> usize {
    let Some(promises) = world.get_resource::<LeavePromises>() else {
        return 0;
    };
    let broken: Vec<FactionId> = promises
        .iter()
        .filter(|(promiser, _, promised, _)| *promiser == faction && *promised == source)
        .map(|(_, to, _, _)| to)
        .collect();
    if broken.is_empty() {
        return 0;
    }
    let tick = world.resource::<SimulationTick>().0;
    for to in &broken {
        world
            .resource_mut::<LeavePromises>()
            .remove(faction, *to, source);
        world
            .resource_mut::<RefusedDemands>()
            .record(*to, faction, source.clone(), tick);
        break_word(world, faction, *to, tick);
        let names = HerdNames::of(world);
        let mut log = world.resource_mut::<CommandEventLog>();
        push_promise_line(
            &mut log,
            tick,
            faction,
            *to,
            faction,
            source,
            format!(
                "You broke your promise to leave {} for Faction {}",
                source.describe(&names),
                to.0
            ),
            "promise_broken",
        );
        push_promise_line(
            &mut log,
            tick,
            *to,
            faction,
            faction,
            source,
            format!(
                "Faction {} broke its promise to leave {}",
                faction.0,
                source.describe(&names)
            ),
            "promise_broken",
        );
    }
    broken.len()
}
