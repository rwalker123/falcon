use super::*;
use std::sync::Arc;

use crate::components::{BandName, ShipmentTerms, StationReport};
use crate::connections::Sighting;
use crate::fauna::AnimalTake;
use crate::movement::{NO_WAY_REASON, NO_WAY_THROUGH};
use crate::spoilage;
use crate::travel::{
    turns_for, walk_one_turn, Goal, Ground, PathOutcome, PathSource, Sources, Travel, Traveller,
    WalkOutcome,
};

/// **The reason token for a SHIPMENT whose destination vanished under it** — the band it was bound
/// for despawned while the party walked, so there is nobody left to hand the cargo to. The party
/// turns for home still carrying it.
const DESTINATION_GONE_MID_TRADE: &str = "destination_gone";

/// **The reason token for a SHIPMENT that walked to where it was told the destination was and found
/// nobody it could see there** — the band moved on after it was last seen. The party turns for home
/// still carrying the cargo, the same exit and the same detail shape as
/// [`DESTINATION_GONE_MID_TRADE`].
const DESTINATION_NOT_FOUND_MID_TRADE: &str = "destination_not_found";

/// **How many turns behind the current turn the newest contact in the ledger is when
/// `advance_expeditions` runs.** It runs in `Population`; `advance_connections` stamps a turn's
/// contacts in `Visibility`, later in the same tick, so the latest `last_contact_turn` a bundling
/// party can read is the previous turn's. A host tie is FRESH when contacted on or after
/// `current_turn - LEDGER_CONTACT_LAG_TURNS`.
const LEDGER_CONTACT_LAG_TURNS: u64 = 1;

/// **The reason tokens a stationed party's post ends on** (`ExpeditionMission::Station`), carried in
/// the `reason=` of the `ExpeditionRecalled` line beside `host=<id>`. A recall by the player is the
/// third, written by `handle_recall_expedition` (`POST_RECALLED`).
const HOST_GONE_MID_POST: &str = "host_gone";
const HOSPITALITY_CLOSED_MID_POST: &str = "hospitality_closed";
/// The party reached the tile it was told the host was at and saw nothing there — see
/// [`steer_toward_target`].
const HOST_NOT_FOUND_MID_POST: &str = "host_not_found";
/// The home band that fed the party and took its reports no longer exists: the party has no one to
/// report to, so the post ends and the party folds where it stands.
const HOME_GONE_MID_POST: &str = "home_gone";
/// A detached party's meals count no food as "kept": `eat_least_time_left` measures the kept share for
/// the storage lesson, and a party's pack teaches none (only the band's own larder does).
const PARTY_MEAL_TEACHES_NO_STORAGE: u32 = u32::MAX;
/// A runner sets out from a standing start: no travel time in hand.
const NO_RUNNER_LEFTOVER: u32 = 0;
/// The player's own recall of a stationed party — see `handle_recall_expedition`.
pub const POST_RECALLED: &str = "recalled";

/// **How many turns a stationed party's report takes to reach its home band**, `None` while there
/// is no way for a runner to get there.
///
/// Zero inside the effective comm range (the scouts' rule: a report lands the turn it leaves).
/// Past it, a runner's quickest way home less its first `comm_range` hexes, at the runner's `pace`
/// in travel-time thousandths a turn. `walk` is only asked for outside the range.
pub fn station_report_delay(
    distance: u32,
    comm_range: u32,
    pace: u32,
    walk: impl FnOnce() -> Arc<PathOutcome>,
) -> Option<u64> {
    if distance <= comm_range {
        return Some(0);
    }
    match &*walk() {
        PathOutcome::Found(path) => {
            let (_, time) = crate::work_party::beyond(path, comm_range);
            Some(u64::from(turns_for(time, NO_RUNNER_LEFTOVER, pace)))
        }
        PathOutcome::NoWayThrough { .. } => None,
    }
}

/// **What a Station / Trade party does this turn on its way out**, from [`steer_toward_target`].
enum TargetStep {
    /// Within comm range of the target's live tile AND the target is known this turn.
    Arrived,
    /// Keep walking toward this tile.
    Walk(UVec2),
    /// Standing on the aim with the target out of sight: the trip is over.
    NotFound,
}

/// **A traveling party aims at what its people know** (`.claude/rules/core_sim/connections.md`).
/// The target's position is known this turn when the target is the sender's own people (your own
/// bands are always visible to you) or the party itself sees it; only then does `aim` move to the
/// target's live tile. Otherwise the party keeps walking at the tile it already had, and standing on
/// it with the target nowhere in sight ends the trip. Arrival additionally requires the target to be
/// known this turn: a party never "arrives" on a band it cannot see. One helper serves both the
/// stationed party and the shipment so the two cannot drift.
fn steer_toward_target(
    aim: &mut Option<UVec2>,
    exp_pos: UVec2,
    target_live: UVec2,
    own_people: bool,
    sees_target: bool,
    comm_range: u32,
    ground: &Ground,
) -> TargetStep {
    let knows = own_people || sees_target;
    if knows {
        *aim = Some(target_live);
    }
    let aim_tile = aim.unwrap_or(target_live);
    let shape = ground.shape();
    if knows
        && (crate::grid_utils::hex_distance_wrapped(exp_pos, target_live, shape.width, shape.wrap)
            <= comm_range
            || crate::movement::at_target(ground, exp_pos, target_live))
    {
        TargetStep::Arrived
    } else if !knows && crate::movement::at_target(ground, exp_pos, aim_tile) {
        TargetStep::NotFound
    } else {
        TargetStep::Walk(aim_tile)
    }
}

/// **What a travel order asks of the path search.** A hex the player picked (a band's move, a
/// scout's waypoint) must be stood on; anything else is a thing to get to - the herd a band
/// follows, and any party's camp, host, stranger, watch or home.
fn travel_goal(party: Option<&Expedition>, followed_herd_at: Option<UVec2>, target: UVec2) -> Goal {
    let picked = match party {
        None => followed_herd_at != Some(target),
        Some(party) => {
            matches!(party.mission, ExpeditionMission::Scout)
                && party.phase != ExpeditionPhase::Returning
                && party.scout_pack.target.is_none()
                && party.scout_pack.follow.is_none()
        }
    };
    if picked {
        Goal::Hex(target)
    } else {
        Goal::Reach(target)
    }
}

/// **Everything one detached party is, as a query tuple.** Named because the tuple grew past the
/// point of readability when the party's own kit joined it: **a detached party carries its OWN kit**
/// (`.claude/rules/core_sim/equipment.md`). It leaves outfitted — a party with no ledger of its own falls
/// back to [`BandEquipment::start_stocked`], **not** `Default`, which owns nothing — and, since the
/// take resolves through the fight (`docs/plan_hunt_through_combat.md` §4), it must
/// also *wear* that kit — a hunt on free, immortal equipment costs nothing, and its `attack`
/// tier is what the fight's gate compares against.
type ExpeditionParty = (
    Entity,
    &'static mut PopulationCohort,
    Option<&'static BandTravel>,
    &'static mut Expedition,
    Option<&'static mut BandEquipment>,
    // **The party's own durable id** — the key its crossings name it by (`TransferCrossing::party`),
    // so a client groups one shipment's goods under the party that carried them.
    Option<&'static BandId>,
);

/// **A party [`advance_party_defection`] may carry over to another people** — its people, its
/// mission, its id, and the gear ledger it takes with it.
type DefectingParty = (
    Entity,
    &'static mut PopulationCohort,
    &'static mut Expedition,
    Option<&'static BandId>,
    Option<&'static mut BandEquipment>,
);

/// **The RESIDENT bands [`advance_expeditions`] reaches**, named for the reason [`ExpeditionParty`]
/// is. Three jobs at once: the home band the party reports to and delivers into (`&mut`), the
/// [`BandId`] a contact report is filed under (an `Entity` is not an identity), and the
/// [`ResidentBand`] marker that makes a band a legal contact *subject* — seeing another people's
/// scouts is a different beat and is out of scope for the connection primitive.
type ExpeditionHomeBands = (
    Entity,
    &'static mut PopulationCohort,
    Option<&'static BandId>,
    Option<&'static ResidentBand>,
    // The band's food ledger. A party handing its pack (or a shipment) over crosses two larders
    // through neither income nor consumption, so the crossing is recorded on
    // `LaborAllocation::last_food_transfers`. `Option`, matching how the sibling ledger terms
    // are read at capture.
    Option<&'static mut LaborAllocation>,
    // **The name a contact report records the band under** — read at the moment a party sees it,
    // so the report carries what the band was called then (clock 1 of the connection it founds).
    Option<&'static BandName>,
    // **The band's gear ledger** — a party coming home, or going over to this band, places the
    // kit it carries back here ([`fold_party_into_band`]).
    Option<&'static mut BandEquipment>,
);

/// The config handles [`advance_expeditions`] reads, bundled into one `SystemParam` so the system
/// stays under Bevy's 16-parameter ceiling once the combat + creatures handles join it (Predators
/// Phase 0 — the expedition-hunt danger adapter).
#[derive(bevy::ecs::system::SystemParam)]
pub struct ExpeditionConfigs<'w> {
    pub expedition: Res<'w, crate::expedition_config::ExpeditionConfigHandle>,
    pub visibility: Res<'w, crate::visibility_config::VisibilityConfigHandle>,
    pub fauna: Res<'w, FaunaConfigHandle>,
    pub labor: Res<'w, LaborConfigHandle>,
    pub ladder: Res<'w, LadderConfigHandle>,
    /// **Gathering is site-bound for a party too**: the wild rung's site rule
    /// (`forage::wild_ground_refuses_gathering`) is read through the same `forage::gather_season`
    /// seam a band's forage reads.
    pub food_sites: Res<'w, crate::FoodSiteRegistry>,
    /// The hexes each party walked this turn, which it looks out from.
    pub turn_walks: Option<Res<'w, crate::movement::TurnWalks>>,
    pub combat: Res<'w, CombatConfigHandle>,
    /// Test-only: present in a harness, holds live hunts at the roll's expectation.
    pub hold_hunts: Option<Res<'w, crate::combat_config::HoldHuntsAtExpectation>>,
    pub creatures: Res<'w, CreaturesConfigHandle>,
    /// The TOE kit table — a detached party resolves its own attack/haul tiers off it and wears them.
    pub equipment: Res<'w, EquipmentConfigHandle>,
    /// The materials table — a party's take is a yield edge like any other, so the party banks hide,
    /// bone and fibre off what it carries and hands them to the band on arrival.
    pub materials: Res<'w, crate::materials_config::MaterialsConfigHandle>,
    /// **The flora roster** — a ranging party gathers off the stands it passes, and what a stand
    /// converts to food is its tile's realized basket. In the bundle rather than at top level for
    /// the reason the bundle exists: the system is at Bevy's 16-parameter ceiling.
    pub flora: Res<'w, FloraConfigHandle>,
    /// **How food keeps** (#706) — a party eats its pack fastest-rotting first, and what it gathers
    /// or kills on the road lands in a keeping class. In the bundle for the 16-parameter reason.
    pub demographics: Option<Res<'w, DemographicsConfigHandle>>,
    /// **What each people has learned** (#799) — a party hunts under its home people's `drives`.
    /// Optional, for the minimal worlds that never insert a ledger: no ledger knows nothing.
    pub discovery: Option<ResMut<'w, DiscoveryProgressLedger>>,
    /// **What practice credited last turn** - the lessons credited through `discovery` above are
    /// recorded here too (`crate::knowledge_practice`). Optional beside the ledger it shadows.
    pub practice: Option<ResMut<'w, crate::knowledge_practice::KnowledgePracticeThisTurn>>,
    /// **Every people's Hospitality** — a stationed party's host of another people must keep its
    /// hospitality open for the post to last. `None` reads as open (the seeded value), for the hand-rolled
    /// test worlds that never installed the resource. In the bundle for the 16-parameter reason.
    pub hospitality: Option<Res<'w, crate::resources::FactionHospitality>>,
    /// **The treaties in force** — a hospitality term admits a host's partner whatever its
    /// setting says, and a standing agreed-trade bundle settles a shipment on arrival. `None` reads
    /// as no treaty, for the hand-rolled test worlds that never installed the resource.
    pub treaties: Option<Res<'w, crate::treaties::Treaties>>,
    /// **The pending-dealing book and its wait** — a shipment its receiver's standing answer does not
    /// cover is posted here instead of landing. In the bundle for the 16-parameter reason.
    pub dealings: ExpeditionDealings<'w>,
    /// What a runner's walk home is read off.
    pub travel_grounds: Res<'w, crate::travel::TravelGrounds>,
    pub movement: Res<'w, crate::movement_config::MovementConfigHandle>,
    pub roads: Res<'w, crate::routes::RoadRegistry>,
}

/// What [`advance_expeditions`] needs to post a pending dealing. Both optional, for the hand-rolled
/// test worlds that never installed them: no book to post to means the shipment lands directly,
/// the behaviour before offers existed.
#[derive(bevy::ecs::system::SystemParam)]
pub struct ExpeditionDealings<'w> {
    pub pending: Option<ResMut<'w, crate::dealings::PendingDealings>>,
    /// **Who is hostile to whom**: a party that arrives at a people its own is hostile to, carrying anything
    /// but a gift, walks home instead of posting.
    pub hostilities: Option<Res<'w, crate::hostility::Hostilities>>,
    pub config: Option<Res<'w, crate::diplomacy_config::DiplomacyConfigHandle>>,
    /// **What peoples think of each other** — read when a party sights a foreign band, so the
    /// opinion it will carry home is the one standing at that sighting.
    pub goodwill: Option<ResMut<'w, crate::goodwill::Goodwill>>,
    /// **How far peoples trust each other's promises** — read beside the opinion when a party
    /// sights a foreign band, and written when an agreed payment cannot be made.
    pub word: Option<ResMut<'w, crate::word::PeoplesWord>>,
    /// **Who a party's home band already holds a tie with** — a *stranger* is a band of another
    /// people the home band holds no live tie with (stage 1 of early diplomacy).
    pub connections: Option<Res<'w, crate::connections::ConnectionLedger>>,
    /// **Where a party's carried news lands** — alongside its other news (the comm flush, a landed
    /// station report).
    pub known_goodwill: Option<ResMut<'w, crate::goodwill::KnownGoodwill>>,
    /// **Every people's past trades** — a trade that settles or fails on arrival is written here.
    pub history: Option<ResMut<'w, crate::trade_history::TradeHistory>>,
    /// **Pay-to-stay contracts** - a payment party's arrival starts its contract running.
    pub contracts: Option<ResMut<'w, crate::warn_off::StayContracts>>,
    /// **Demands refused or ignored** - cleared for a pair that agrees a contract.
    pub refused: Option<ResMut<'w, crate::warn_off::RefusedDemands>>,
}

impl ExpeditionDealings<'_> {
    /// Write a finished trade into the history, if the world keeps one.
    fn record(
        &mut self,
        facts: &crate::trade_history::TradeFacts,
        end: crate::trade_history::TradeEnd,
    ) {
        let cap = crate::dealings::trade_history_cap(self.config.as_deref());
        if let Some(history) = self.history.as_deref_mut() {
            crate::trade_history::record_trade(history, cap, facts, end);
        }
    }
}

impl ExpeditionDealings<'_> {
    /// `offers.offer_wait_turns` — the installed config's, else the builtin's.
    pub fn offer_wait_turns(&self) -> u32 {
        match self.config.as_deref() {
            Some(handle) => handle.get().offers.offer_wait_turns,
            None => {
                crate::diplomacy_config::DiplomacyConfig::builtin()
                    .offers
                    .offer_wait_turns
            }
        }
    }
}

impl ExpeditionDealings<'_> {
    /// **A people that agreed to pay for a shipment could not pay when it arrived**: `unpaid_trade`
    /// off the shipper's word of the receiver, learned by both peoples at once. Goodwill does not
    /// move. A same-people shipment never counts (the seam drops a self-pair).
    fn unpaid_shipment(&mut self, shipper: FactionId, receiver: FactionId, turn: u64) {
        let amount = match self.config.as_deref() {
            Some(handle) => handle.get().word.unpaid_trade,
            None => {
                crate::diplomacy_config::DiplomacyConfig::builtin()
                    .word
                    .unpaid_trade
            }
        };
        if let (Some(word), Some(goodwill), Some(known)) = (
            self.word.as_deref_mut(),
            self.goodwill.as_deref(),
            self.known_goodwill.as_deref_mut(),
        ) {
            crate::word::witness(
                word,
                goodwill,
                known,
                shipper,
                receiver,
                crate::word::WordSource::Unpaid,
                -amount,
                turn,
            );
        }
    }
}

impl ExpeditionDealings<'_> {
    /// `goodwill.per_load` — the installed config's, else the builtin's.
    pub fn per_load(&self) -> f32 {
        match self.config.as_deref() {
            Some(handle) => handle.get().goodwill.per_load,
            None => {
                crate::diplomacy_config::DiplomacyConfig::builtin()
                    .goodwill
                    .per_load
            }
        }
    }
}

/// **Is `subject` a stranger this scout should hand its pack to?** (`docs/plan_early_diplomacy.md`
/// §1, stage 1.) The party is a scout still holding a live pack order with a pack aboard and no
/// stranger chosen yet, and the subject is a band of another people that the scout's home band
/// holds no live tie with. A world with no connection ledger, or a party with no home band id,
/// cannot tell a stranger from an acquaintance and so finds none.
fn is_a_stranger(
    expedition: &Expedition,
    mission: &ExpeditionMission,
    home_band: Option<BandId>,
    subject: BandId,
    own_faction: FactionId,
    subject_faction: Option<FactionId>,
    connections: Option<&crate::connections::ConnectionLedger>,
) -> bool {
    matches!(mission, ExpeditionMission::Scout)
        && matches!(
            expedition.phase,
            ExpeditionPhase::Outbound | ExpeditionPhase::AwaitingOrders
        )
        && expedition.scout_pack.is_seeking()
        && !crate::dealings::manifest(&expedition.cargo).is_empty()
        && subject_faction.is_some_and(|other| other != own_faction)
        && home_band
            .zip(connections)
            .is_some_and(|(home, ledger)| !ledger.tie_is_live(home, subject))
}

/// **The stranger is lost, or there is nobody to hand the pack to**: the order is NOT spent, the
/// party forgets the chase and goes back to the scouting it recorded (or stands where it is, when it
/// recorded none).
fn drop_the_stranger(
    expedition: &mut Expedition,
    exp_pos: UVec2,
    commands: &mut Commands,
    entity: Entity,
    travel: Option<&BandTravel>,
) {
    expedition.scout_pack.target = None;
    expedition.aim = None;
    match expedition
        .scout_pack
        .resume
        .take()
        .filter(|resume| *resume != exp_pos)
    {
        Some(resume) => {
            expedition.phase = ExpeditionPhase::Outbound;
            commands
                .entity(entity)
                .insert(BandTravel::heading(travel, resume));
        }
        None => {
            expedition.phase = ExpeditionPhase::AwaitingOrders;
            commands.entity(entity).remove::<BandTravel>();
        }
    }
}

/// What [`post_scout_handover`] needs to name the two ends.
struct ScoutHandover {
    entity: Entity,
    faction: FactionId,
    sender_band: BandId,
    party: BandId,
    /// The party's workers now — what bounds the return it can walk home.
    party_workers: u32,
    receiver: FactionId,
    receiver_band: BandId,
    current_turn: u64,
}

/// **A scout that reached its stranger posts its pack as a pending offer** and waits in the camp
/// (`AwaitingOrders`, the wait a shipment's offer already uses) for the stranger's people to answer
/// or for silence to refuse. The order is spent here, whatever the answer: **one pack, one
/// handover.** The pack itself stays on the party; the dealing is its manifest.
fn post_scout_handover(
    expedition: &mut Expedition,
    dealings: &mut ExpeditionDealings,
    event_log: &mut CommandEventLog,
    handover: ScoutHandover,
) {
    let wait = dealings.offer_wait_turns();
    let manifest = crate::dealings::manifest(&expedition.cargo);
    let dealing = dealings
        .pending
        .as_deref_mut()
        .expect("a handover is only posted when the book is present")
        .post(crate::dealings::Dealing {
            // Assigned by the book.
            id: crate::dealings::DealingId::default(),
            kind: crate::dealings::DealingKind::Offer,
            sender_faction: handover.faction,
            sender_band: handover.sender_band,
            receiver_faction: handover.receiver,
            receiver_band: handover.receiver_band,
            party: Some(handover.party),
            party_workers: handover.party_workers,
            goods_sent: expedition.cargo.clone(),
            goods_asked: crate::LocalStore::new(),
            agreement: None,
            treaty: None,
            warn: None,
            posted_turn: handover.current_turn,
            expires_turn: handover.current_turn + u64::from(wait),
        });
    expedition.phase = ExpeditionPhase::AwaitingOrders;
    expedition.aim = None;
    expedition.scout_pack.target = None;
    expedition.scout_pack.spent = true;
    crate::dealings::push_posted_events(
        event_log,
        handover.current_turn,
        dealing,
        &crate::dealings::DealingEnds {
            sender_faction: handover.faction,
            sender_band: handover.sender_band,
            receiver_faction: handover.receiver,
            receiver_band: handover.receiver_band,
        },
        &manifest,
        handover.entity.to_bits(),
    );
}

/// What [`settle_agreed_trade`] needs of the arrival.
struct AgreedArrival<'a> {
    entity: Entity,
    host_entity: Entity,
    destination: BandId,
    faction: FactionId,
    receiver: FactionId,
    home_band_id: Option<BandId>,
    party_band: Option<BandId>,
    agreed_return: crate::dealings::GoodsLines,
    dealing: crate::dealings::DealingId,
    carry: &'a crate::carry::CarryConfig,
    materials: &'a crate::materials_config::MaterialsConfig,
    current_turn: u64,
}

/// A pay-to-stay payment party that has reached the demander's camp.
struct StayArrival {
    host_entity: Entity,
    destination: BandId,
    faction: FactionId,
    /// The people the host band belongs to.
    receiver: Option<FactionId>,
    home_band: Option<BandId>,
    party_band: Option<BandId>,
    contract: u64,
    current_turn: u64,
}

/// **A pay-to-stay payment arrives** (`docs/plan_warn_off.md` §2): the goods are handed over, the
/// contract starts to run `turns` turns from now (from the old contract's end when it replaces a
/// running one on the same source) and every demand the demander had refused-on that source clears.
/// The party walks home empty. A contract that is gone (hostility dropped it) owes nothing; a
/// receiving band that is gone or no longer the demander's fails the payment: nothing lands, the
/// goods walk home and the payer's word drops as an unpaid trade does.
fn settle_stay_payment(
    expedition: &mut Expedition,
    bands: &mut Query<ExpeditionHomeBands, Without<Expedition>>,
    dealings: &mut ExpeditionDealings,
    event_log: &mut CommandEventLog,
    arrival: StayArrival,
    names: &crate::warn_off::HerdNames,
) {
    expedition.phase = ExpeditionPhase::Returning;
    let Some(contract) = dealings
        .contracts
        .as_deref()
        .and_then(|contracts| contracts.get(arrival.contract))
        .cloned()
    else {
        return;
    };
    let ends = crate::dealings::DealingEnds {
        sender_faction: contract.payer,
        sender_band: arrival.home_band.unwrap_or(arrival.destination),
        receiver_faction: contract.demander,
        receiver_band: arrival.destination,
    };
    let host_ok = arrival.receiver == Some(contract.demander);
    let sender = arrival.home_band.map(|band| TransferCounterparty {
        band,
        faction: arrival.faction,
    });
    let landed = host_ok
        .then(|| {
            bands
                .get_mut(arrival.host_entity)
                .ok()
                .map(|(_, mut host, _, _, allocation, _, _)| {
                    land_cargo_at_band(
                        &mut expedition.cargo,
                        &mut host,
                        allocation.map(|allocation| allocation.into_inner()),
                        sender,
                        arrival.party_band,
                    )
                })
        })
        .flatten();
    let Some(contracts) = dealings.contracts.as_deref_mut() else {
        return;
    };
    if landed.is_none() {
        contracts.remove(arrival.contract);
        crate::warn_dealings::push_stay_events(
            event_log,
            arrival.current_turn,
            &ends,
            &contract,
            crate::warn_dealings::StayEvent::PaymentFailed,
            names,
        );
        dealings.unpaid_shipment(contract.demander, contract.payer, arrival.current_turn);
        return;
    }
    let started = contracts
        .running_between(contract.payer, contract.demander, &contract.source)
        .and_then(|old| contracts.remove(old))
        .and_then(|old| match old.state {
            crate::warn_off::StayState::Running { ends_turn } => Some(ends_turn),
            crate::warn_off::StayState::AwaitingPayment { .. } => None,
        })
        .map_or(arrival.current_turn, |old_end| {
            old_end.max(arrival.current_turn)
        });
    let ends_turn = started + u64::from(contract.turns);
    if let Some(running) = contracts.get_mut(arrival.contract) {
        running.state = crate::warn_off::StayState::Running { ends_turn };
    }
    if let Some(refused) = dealings.refused.as_deref_mut() {
        let (demander, payer, source) =
            (contract.demander, contract.payer, contract.source.clone());
        refused.retain(|d, r, s| !(d == demander && r == payer && *s == source));
    }
    crate::warn_dealings::push_stay_events(
        event_log,
        arrival.current_turn,
        &ends,
        &contract,
        crate::warn_dealings::StayEvent::Paid { ends_turn },
        names,
    );
}

/// **An agreed trade arrives and settles at once**, because the return was agreed before the party
/// left (`docs/plan_early_diplomacy.md` §1, stage 4). The cargo lands in the receiving band, the
/// agreed return is drawn out of it into the party's cargo and booked `ExchangeOut`, each side's
/// opinion of the other rises by the worth of what it received, and the party turns for home with
/// the payment (`ExchangeIn` on the fold-back).
///
/// **If the receiver no longer holds the return, the exchange fails**: nothing lands, nothing is
/// drawn, no goodwill moves, and the party walks home with its cargo. Told to both peoples.
fn settle_agreed_trade(
    expedition: &mut Expedition,
    bands: &mut Query<ExpeditionHomeBands, Without<Expedition>>,
    dealings: &mut ExpeditionDealings,
    event_log: &mut CommandEventLog,
    arrival: AgreedArrival<'_>,
) {
    let Some(sender_band) = arrival.home_band_id else {
        // A party with no home band id cannot be settled against anyone: it goes home as it came.
        expedition.phase = ExpeditionPhase::Returning;
        return;
    };
    let ends = crate::dealings::DealingEnds {
        sender_faction: arrival.faction,
        sender_band,
        receiver_faction: arrival.receiver,
        receiver_band: arrival.destination,
    };
    let receiver_holds_it = bands
        .get(arrival.host_entity)
        .ok()
        .is_some_and(|(_, host, ..)| {
            arrival
                .agreed_return
                .held_in(&host.stores, "settle_exchange")
                .is_ok()
        });
    let mut facts = crate::trade_history::TradeFacts {
        turn: arrival.current_turn,
        dealing: Some(arrival.dealing),
        shipper_faction: arrival.faction,
        shipper_band: sender_band,
        other_faction: arrival.receiver,
        other_band: arrival.destination,
        sent: crate::dealings::GoodsLines::from_store(&expedition.cargo),
        back: arrival.agreed_return.clone(),
    };
    if !receiver_holds_it {
        crate::dealings::push_exchange_events(
            event_log,
            arrival.current_turn,
            arrival.dealing,
            &ends,
            crate::dealings::ExchangeOutcome::ReceiverShort,
            arrival.entity.to_bits(),
        );
        dealings.record(&facts, crate::trade_history::TradeEnd::Failed);
        dealings.unpaid_shipment(arrival.faction, arrival.receiver, arrival.current_turn);
        expedition.phase = ExpeditionPhase::Returning;
        return;
    }
    // The return's worth is judged against what the SENDER's home band held before the exchange.
    let home_held = bands
        .get(expedition.home_band)
        .ok()
        .map(|(_, home, ..)| home.stores.clone())
        .unwrap_or_default();
    let sender = TransferCounterparty {
        band: sender_band,
        faction: arrival.faction,
    };
    let Ok((_, mut host, _, _, allocation, _, _)) = bands.get_mut(arrival.host_entity) else {
        expedition.phase = ExpeditionPhase::Returning;
        return;
    };
    let settled = crate::dealings::settle_exchange(
        &mut host,
        allocation.map(|allocation| allocation.into_inner()),
        &mut expedition.cargo,
        &arrival.agreed_return,
        sender,
        arrival.party_band,
        arrival.carry,
        arrival.materials,
    );
    let return_worth = crate::goodwill::cargo_worth(
        &settled.return_store,
        &home_held,
        arrival.carry,
        arrival.materials,
    );
    let per_load = dealings.per_load();
    if let Some(goodwill) = dealings.goodwill.as_deref_mut() {
        crate::dealings::credit_settlement_goodwill(
            goodwill,
            per_load,
            arrival.receiver,
            arrival.faction,
            settled.paid.is_empty(),
            settled.cargo_worth,
            return_worth,
        );
    }
    crate::dealings::push_exchange_events(
        event_log,
        arrival.current_turn,
        arrival.dealing,
        &ends,
        crate::dealings::ExchangeOutcome::Settled {
            delivered: &settled.delivered,
            paid: &settled.paid,
        },
        arrival.entity.to_bits(),
    );
    facts.back = crate::dealings::GoodsLines::from_store(&settled.return_store);
    dealings.record(&facts, crate::trade_history::TradeEnd::Exchanged);
    expedition.cargo = settled.return_store;
    if let ExpeditionMission::Trade { terms, .. } = &mut expedition.mission {
        *terms = ShipmentTerms::Returned;
    }
    expedition.phase = ExpeditionPhase::Returning;
}

/// What [`settle_treaty_bundles`] needs of the arrival.
struct BundleArrival<'a> {
    entity: Entity,
    host_entity: Entity,
    destination: BandId,
    faction: FactionId,
    receiver: FactionId,
    home_band_id: Option<BandId>,
    party_band: Option<BandId>,
    carry: &'a crate::carry::CarryConfig,
    materials: &'a crate::materials_config::MaterialsConfig,
    current_turn: u64,
}

/// Move everything `from` holds into `into`, account by account: food by class, hay, and every
/// material batch at its own rating.
fn pour(from: &mut crate::LocalStore, into: &mut crate::LocalStore) {
    let food = from.take_food_mix(from.get(FOOD));
    into.add_food_mix(&food);
    let fodder = from.take(FODDER, from.get(FODDER));
    if fodder > scalar_zero() {
        into.add(FODDER, fodder);
    }
    from.drain_materials_into(into);
}

/// **Match an arriving cargo against the standing bundles of a treaty between the two peoples**
/// (`docs/plan_early_diplomacy.md` §3, "Agreed trade"). Whole bundles are taken greedily in bundle
/// order while the cargo covers each one's `sent` ([`crate::treaties::match_bundles`]). The covered
/// part settles at once as an agreed exchange — the receiver pays `Σ kᵢ × returnedᵢ` through
/// [`crate::dealings::settle_exchange`], the one exchange routine, goodwill rises both ways — and
/// the party walks the payment home (`Expedition::exchange_return`, `ExchangeIn` on the fold-back).
///
/// **If the receiver cannot pay, the covered part fails** as a stage-4 trade does: it stays with the
/// party and walks home, nothing lands, no goodwill moves. Either way the remainder is left in
/// `Expedition::cargo` to follow the shipment's own terms. Answers whether a bundle covered
/// anything at all.
fn settle_treaty_bundles(
    expedition: &mut Expedition,
    bands: &mut Query<ExpeditionHomeBands, Without<Expedition>>,
    dealings: &mut ExpeditionDealings,
    treaties: &crate::treaties::Treaties,
    event_log: &mut CommandEventLog,
    arrival: BundleArrival<'_>,
) -> bool {
    let Some(sender_band) = arrival.home_band_id else {
        return false;
    };
    let bundles = treaties.bundles(arrival.faction, arrival.receiver);
    if bundles.is_empty() || expedition.cargo.is_empty_of_goods() {
        return false;
    }
    let matched = crate::treaties::match_bundles(
        &crate::dealings::GoodsLines::from_store(&expedition.cargo),
        bundles,
    );
    if matched.is_empty() {
        return false;
    }
    // Peel the covered part off the cargo, each account at its own rating.
    let mut covered = crate::LocalStore::new();
    let food = expedition.cargo.take_food_mix(matched.covered.food);
    covered.add_food_mix(&food);
    let fodder = expedition.cargo.take(FODDER, matched.covered.fodder);
    if fodder > scalar_zero() {
        covered.add(FODDER, fodder);
    }
    for (material, amount) in &matched.covered.materials {
        for draw in expedition.cargo.take_material_batches(material, *amount) {
            covered.deposit_material(
                material,
                draw.band.clone(),
                draw.amount,
                &draw.characteristics,
            );
        }
    }
    let ends = crate::dealings::DealingEnds {
        sender_faction: arrival.faction,
        sender_band,
        receiver_faction: arrival.receiver,
        receiver_band: arrival.destination,
    };
    let no_dealing = crate::dealings::DealingId::default();
    let mut facts = crate::trade_history::TradeFacts {
        turn: arrival.current_turn,
        dealing: None,
        shipper_faction: arrival.faction,
        shipper_band: sender_band,
        other_faction: arrival.receiver,
        other_band: arrival.destination,
        sent: matched.covered.clone(),
        back: matched.returned.clone(),
    };
    let receiver_holds_it = bands
        .get(arrival.host_entity)
        .ok()
        .is_some_and(|(_, host, ..)| {
            matched
                .returned
                .held_in(&host.stores, "settle_exchange")
                .is_ok()
        });
    if !receiver_holds_it {
        crate::dealings::push_exchange_events(
            event_log,
            arrival.current_turn,
            no_dealing,
            &ends,
            crate::dealings::ExchangeOutcome::ReceiverShort,
            arrival.entity.to_bits(),
        );
        dealings.record(&facts, crate::trade_history::TradeEnd::Failed);
        // One shipment, however many bundles it covered.
        dealings.unpaid_shipment(arrival.faction, arrival.receiver, arrival.current_turn);
        pour(&mut covered, &mut expedition.unpaid_return);
        return true;
    }
    let home_held = bands
        .get(expedition.home_band)
        .ok()
        .map(|(_, home, ..)| home.stores.clone())
        .unwrap_or_default();
    let sender = TransferCounterparty {
        band: sender_band,
        faction: arrival.faction,
    };
    let Ok((_, mut host, _, _, allocation, _, _)) = bands.get_mut(arrival.host_entity) else {
        pour(&mut covered, &mut expedition.unpaid_return);
        return true;
    };
    let settled = crate::dealings::settle_exchange(
        &mut host,
        allocation.map(|allocation| allocation.into_inner()),
        &mut covered,
        &matched.returned,
        sender,
        arrival.party_band,
        arrival.carry,
        arrival.materials,
    );
    let return_worth = crate::goodwill::cargo_worth(
        &settled.return_store,
        &home_held,
        arrival.carry,
        arrival.materials,
    );
    let per_load = dealings.per_load();
    if let Some(goodwill) = dealings.goodwill.as_deref_mut() {
        crate::dealings::credit_settlement_goodwill(
            goodwill,
            per_load,
            arrival.receiver,
            arrival.faction,
            settled.paid.is_empty(),
            settled.cargo_worth,
            return_worth,
        );
    }
    crate::dealings::push_exchange_events(
        event_log,
        arrival.current_turn,
        no_dealing,
        &ends,
        crate::dealings::ExchangeOutcome::Settled {
            delivered: &settled.delivered,
            paid: &settled.paid,
        },
        arrival.entity.to_bits(),
    );
    facts.back = crate::dealings::GoodsLines::from_store(&settled.return_store);
    dealings.record(&facts, crate::trade_history::TradeEnd::Exchanged);
    let mut paid = settled.return_store;
    pour(&mut paid, &mut expedition.exchange_return);
    true
}

/// The configs and logs [`advance_band_movement`] reads, bundled (the [`ExpeditionConfigs`] idiom).
#[derive(bevy::ecs::system::SystemParam)]
pub struct BandMovementParams<'w> {
    pub ladder: Res<'w, LadderConfigHandle>,
    pub sim: Res<'w, SimulationConfig>,
    pub tile_registry: Res<'w, TileRegistry>,
    /// The ferry reach a long move is measured against (`carry::move_ferry_reach_tiles`).
    pub supply: Res<'w, crate::supply_network_config::SupplyNetworkConfigHandle>,
    /// The carry a long move sheds down to (`expedition_config.json` → `carry`).
    pub expedition: Res<'w, crate::expedition_config::ExpeditionConfigHandle>,
    /// The per-material weights a long move's shed prices the load with.
    pub materials: Res<'w, crate::materials_config::MaterialsConfigHandle>,
    pub tick: Res<'w, SimulationTick>,
    pub event_log: ResMut<'w, CommandEventLog>,
    pub route_traffic: ResMut<'w, crate::routes::RouteTrafficLog>,
    /// **The herds a band walks beside** (#799) — herd lore is learned from a herd on a `Migrate` leg.
    pub herds: Option<Res<'w, HerdRegistry>>,
    /// **The distance input of the mobility score** (#800): the hexes a resident band steps while
    /// following a herd, in any roam state, are recorded here for `mobility::mobility_tick` to drain. Optional for the
    /// minimal worlds that never insert it.
    pub follow_steps: Option<ResMut<'w, crate::mobility::HerdFollowSteps>>,
    /// **What each people has learned** — the roaming skills are credited here (herd lore on a step
    /// beside a migrating herd, travois on a departure's shed) and travois lifts the pack the shed
    /// is measured against.
    pub discovery: Option<ResMut<'w, DiscoveryProgressLedger>>,
    /// **What practice credited last turn** - the lessons credited through `discovery` above are
    /// recorded here too (`crate::knowledge_practice`). Optional beside the ledger it shadows.
    pub practice: Option<ResMut<'w, crate::knowledge_practice::KnowledgePracticeThisTurn>>,
    /// **The walks of this turn** ([`crate::movement::TurnWalks`]), cleared and refilled here.
    pub turn_walks: ResMut<'w, crate::movement::TurnWalks>,
    pub movement: Res<'w, crate::movement_config::MovementConfigHandle>,
    pub equipment_config: Res<'w, crate::equipment_config::EquipmentConfigHandle>,
    /// **The stores a long move puts its shed into** before it loses the rest (#1077,
    /// `crate::goods_cache`): the keeping table, the improvements and the cities that decide which
    /// stores a band may use.
    pub demographics: Res<'w, crate::demographics_config::DemographicsConfigHandle>,
    pub logistics: Res<'w, crate::LogisticsConfigHandle>,
    /// Where a long move's real losses are written for the storage lesson.
    pub goods_weather: Option<ResMut<'w, crate::weathering::GoodsWeather>>,
    pub improvements: Option<ResMut<'w, crate::tile_improvement::TileImprovementRegistry>>,
    pub cities: Option<Res<'w, crate::city::CityRegistry>>,
}

/// One band on the move, with what a departure's long-move shed touches.
type MovingBand = (
    Entity,
    &'static mut PopulationCohort,
    &'static mut BandTravel,
    Option<&'static mut BandEquipment>,
    Option<&'static mut LaborAllocation>,
    Option<&'static BandId>,
    Has<ResidentBand>,
    Option<&'static mut Expedition>,
    // **On its founding walk** (`FoundingWalk`): its march banks a full trail, and the marker clears
    // when this first move order arrives.
    Has<crate::components::FoundingWalk>,
);

/// Walk every `BandTravel` one turn. The party takes the quickest way its people knows to the
/// target (`crate::travel::walk_one_turn`) at its own pace (`crate::movement::group_pace`);
/// `current_tile` (and `home`, since a nomad band has no fixed origin) follow it so labor reads the
/// updated in-range source set, and on arrival the `BandTravel` component is removed. Movement is
/// the only way a band repositions — a far hunt is a work party, never a whole-band chase.
///
/// With no way through, the party walks to the open hex nearest the target and then: a scout has
/// arrived there, a band stops and says so (one following a herd keeps trying), a party going out
/// turns home, and a party already going home keeps its order and tries again next turn.
///
/// # ⛔ THIS IS ALSO THE WHOLE OF THE ROUTE BRANCH'S "PEOPLE" TRAFFIC, AND ONE HOOK IS ENOUGH
///
/// **Every travelling thing in the game is a `PopulationCohort` carrying a `BandTravel`** — a band
/// moving camp, a scout, and a **trade shipment** (`handle_send_trade_expedition`
/// spawns an `Expedition` + `BandTravel` like every other party) — and this is the single system
/// that steps all of them. So `docs/plan_standing_upkeep.md` §4.13's two remaining traffic rows,
/// *a shipment walking a connection* and *ordinary band / expedition movement*, are filled by **one
/// hook**. That is a fact about the code rather than a shortcut, and building two paths to make the
/// table look symmetrical would be inventing a second producer of the same number.
///
/// The journey recorded is the hexes the party walked this turn, both ends included, and
/// `routes::advance_roads` banks `work_per_worker_tile × workers` on each. The head count is
/// [`crate::components::available_workers`], the same seam the labour pass spends.
///
/// ## ⛔ THE ONE-TURN LAG IS THE ARRANGEMENT, NOT A DEFECT
///
/// This runs in `TurnStage::Population` and `routes::advance_roads` drains the log in
/// `TurnStage::Logistics`, so a **march** is banked in the **next** turn's Logistics while a
/// **link a delivery crossed** is banked in the same turn's. Each entry is banked exactly once — the log has
/// one drain — so nothing is lost and nothing doubles. **Do not reorder a stage for it**; it is the
/// same shape as every other lag in this arc.
///
/// ## ⛔ THE LONG-MOVE SHED HAPPENS HERE, AT DEPARTURE — never when the order is accepted
///
/// A band leaves when the turn advances, so what it cannot carry is left behind then, measured from
/// where it stands to that order's target. It runs in `TurnStage::Population`, after
/// `starting_loadout::close_opening_window` (registered before `TurnStage::Influence`), so a turn-one
/// outfitting window is already shut when the shed applies and no grant can re-mint what was left.
/// An order cancelled or replaced before the turn advances sheds nothing.
pub fn advance_band_movement(
    mut commands: Commands,
    mut params: BandMovementParams,
    mut travel_grounds: Travel,
    tiles: Query<&Tile>,
    mut cohorts: Query<MovingBand>,
) {
    let ladder = params.ladder.get();
    let carry_config = params.expedition.get().carry.clone();
    let reach = crate::carry::move_ferry_reach_tiles(&params.supply.get());
    let width = params.tile_registry.width;
    let wrap_horizontal = params.sim.map_topology.wrap_horizontal;
    let tick = params.tick.0;
    let movement = params.movement.get();
    let equipment_cfg = params.equipment_config.get();
    params.turn_walks.0.clear();
    for (
        entity,
        mut cohort,
        mut travel,
        mut equipment,
        mut allocation,
        band_id,
        resident,
        mut party,
        founding,
    ) in cohorts.iter_mut()
    {
        let expedition = party.is_some();
        let current = tiles
            .get(cohort.current_tile)
            .map(|tile| tile.position)
            .unwrap_or(travel.target);
        let traveller = crate::movement::traveller_for(party.as_deref());
        let ground = travel_grounds.ground(cohort.faction, traveller.class());
        let followed_herd_at = allocation
            .as_deref()
            .and_then(|allocation| allocation.followed_herd())
            .and_then(|id| params.herds.as_deref()?.find(id))
            .map(|herd| herd.position());
        let goal = travel_goal(party.as_deref(), followed_herd_at, travel.target);
        let there = match goal {
            Goal::Hex(hex) => current == hex,
            _ => crate::movement::at_target(&ground, current, travel.target),
        };
        if there {
            commands.entity(entity).remove::<BandTravel>();
            if founding {
                commands
                    .entity(entity)
                    .remove::<crate::components::FoundingWalk>();
            }
            continue;
        }
        // **THE DEPARTURE** — this order's first step. Only a RESIDENT band sheds: a detached party
        // keeps its own rules (its pack is its pack).
        if !travel.departed {
            travel.departed = true;
            let long = crate::grid_utils::hex_distance_wrapped(
                current,
                travel.target,
                width,
                wrap_horizontal,
            ) > reach;
            if long && resident && !expedition {
                // **The pack as THIS people carries it** — travois, once learned, lifts every
                // worker's load, so the shed (and the practice it pays) is measured against it.
                let carry =
                    carry_config.for_faction(params.discovery.as_deref().is_some_and(|ledger| {
                        crate::roaming_skills::faction_knows(
                            ledger,
                            &ladder,
                            cohort.faction,
                            crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
                        )
                    }));
                // **The stores in reach of the tile it LEAVES**, own nearest first.
                let cache_sites = band_id
                    .zip(params.improvements.as_deref())
                    .map(|(band, improvements)| {
                        let demographics = params.demographics.get();
                        crate::fixed_store::owned_stores_in_reach(
                            &crate::spoilage::PreservationScene {
                                keeping: &demographics.keeping,
                                ladder: &ladder,
                                improvements,
                                reach_tiles: params.supply.get().reach_tiles,
                                grid: (width, wrap_horizontal),
                                cities: params.cities.as_deref(),
                            },
                            *band,
                            cohort.faction,
                            current,
                        )
                    })
                    .unwrap_or_default();
                if let Some((entry, shed_share)) = shed_at_departure(
                    &mut cohort,
                    equipment.as_mut().map(Mut::reborrow),
                    allocation.as_deref_mut(),
                    band_id,
                    &carry,
                    &params.materials.get(),
                    params.improvements.as_deref_mut(),
                    &cache_sites,
                    &params.logistics.get().weathering,
                    params.goods_weather.as_deref_mut(),
                    tick,
                ) {
                    params.event_log.push(entry);
                    // **WHAT A LONG MOVE LEAVES BEHIND TEACHES TRAVOIS**, in proportion to the share
                    // of the load shed. Once per departure, because this is the departure branch.
                    let practice =
                        crate::roaming_skills::travois_practice(shed_share, &ladder.knowledge);
                    if let Some(ledger) = params.discovery.as_deref_mut() {
                        let mut unrecorded =
                            crate::knowledge_practice::KnowledgePracticeThisTurn::default();
                        crate::roaming_skills::credit(
                            ledger,
                            params.practice.as_deref_mut().unwrap_or(&mut unrecorded),
                            &ladder,
                            cohort.faction,
                            band_id.copied(),
                            crate::roaming_skills::TRAVOIS,
                            crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
                            practice,
                        );
                    }
                }
            }
        }
        let pace = crate::movement::group_pace(
            traveller,
            &movement,
            &equipment_cfg,
            if expedition {
                equipment.as_deref()
            } else {
                None
            },
            cohort.work_pool(),
        );
        let walk = walk_one_turn(&ground, current, goal, pace, &mut travel.progress);
        let walked = crate::movement::Walked {
            start: current,
            hexes: walk.hexes,
            pace,
            blocked: matches!(walk.outcome, WalkOutcome::NoWayThrough { .. }),
        };
        let next = walked.hexes.last().map_or(current, |hex| hex.tile);
        if let Some(tile_entity) = params.tile_registry.index(next.x, next.y) {
            cohort.current_tile = tile_entity;
            cohort.home = tile_entity;
        }
        let stepped = walked.hexes.len() as u32;
        let walked_tiles = walked.tiles();
        params.turn_walks.0.insert(entity, walked);
        // **WALKING BESIDE A MIGRATING HERD TEACHES HERD LORE** (#799): each hex a RESIDENT band
        // steps while it follows a herd that is on a `Migrate` leg is practice.
        if resident && !expedition && stepped > 0 {
            let followed = allocation
                .as_deref()
                .and_then(|allocation| allocation.followed_herd())
                .and_then(|id| params.herds.as_deref()?.find(id));
            if let Some(herd) = followed {
                let hexes = stepped;
                // The same step feeds the mobility score's distance input, but under a wider
                // rule than the lesson: EVERY hex stepped while following counts, whatever the
                // herd's roam state (a herd loiters 12-22 turns a ground, and the band still walks
                // after it). Only the lesson below is gated on a `Migrate` leg.
                if let (Some(steps), Some(id)) = (params.follow_steps.as_deref_mut(), band_id) {
                    steps.record(*id, hexes);
                }
                let practice =
                    crate::roaming_skills::herd_lore_practice(hexes, herd, &ladder.knowledge);
                if let Some(ledger) = params.discovery.as_deref_mut() {
                    let mut unrecorded =
                        crate::knowledge_practice::KnowledgePracticeThisTurn::default();
                    crate::roaming_skills::credit(
                        ledger,
                        params.practice.as_deref_mut().unwrap_or(&mut unrecorded),
                        &ladder,
                        cohort.faction,
                        band_id.copied(),
                        crate::roaming_skills::HERD_LORE,
                        crate::roaming_skills::HERD_LORE_DISCOVERY_ID,
                        practice,
                    );
                }
            }
        }
        // **The boots that actually crossed the ground**, recorded only where the party moved: a
        // party held at its own tile wears nothing.
        // **A founding walk lays a full trail** (`docs/plan_far_kin.md` §2): while the marker holds,
        // each tile crossed banks the top of the free floor instead of the per-worker rate.
        if founding {
            params.route_traffic.founding_march(&walked_tiles, &ladder);
        } else {
            params
                .route_traffic
                .marched(&walked_tiles, cohort.work_pool(), &ladder);
        }
        let ended = match walk.outcome {
            WalkOutcome::Walking => false,
            WalkOutcome::Arrived => true,
            WalkOutcome::NoWayThrough { .. } => {
                let following = !expedition
                    && allocation
                        .as_deref()
                        .is_some_and(|allocation| allocation.followed_herd().is_some());
                match party.as_deref_mut() {
                    // A scout has got as far as it can: it does its job from here.
                    Some(party) if matches!(party.mission, ExpeditionMission::Scout) => {
                        party.phase != ExpeditionPhase::Returning
                    }
                    Some(party) => {
                        if party.phase != ExpeditionPhase::Returning {
                            party.phase = ExpeditionPhase::Returning;
                            params.event_log.push(CommandEventEntry::new(
                                tick,
                                CommandEventKind::ExpeditionRecalled,
                                cohort.faction,
                                format!("{NO_WAY_THROUGH} The party is heading home."),
                                Some(format!(
                                    "status=returning reason={NO_WAY_REASON} expedition={}",
                                    entity.to_bits()
                                )),
                            ));
                        }
                        false
                    }
                    // A band following a herd keeps trying, and is told the first time.
                    None if following => {
                        if !travel.told_no_way {
                            travel.told_no_way = true;
                            params.event_log.push(CommandEventEntry::new(
                                tick,
                                CommandEventKind::Hunt,
                                cohort.faction,
                                format!("{NO_WAY_THROUGH} The band is still trying."),
                                Some(band_detail_token(
                                    format!("status=waiting reason={NO_WAY_REASON}"),
                                    band_id.copied(),
                                )),
                            ));
                        }
                        false
                    }
                    None => {
                        params.event_log.push(CommandEventEntry::new(
                            tick,
                            CommandEventKind::CancelOrder,
                            cohort.faction,
                            format!("{NO_WAY_THROUGH} The band has stopped."),
                            Some(band_detail_token(
                                format!("status=stopped reason={NO_WAY_REASON}"),
                                band_id.copied(),
                            )),
                        ));
                        true
                    }
                }
            }
        };
        if ended {
            commands.entity(entity).remove::<BandTravel>();
            if founding {
                commands
                    .entity(entity)
                    .remove::<crate::components::FoundingWalk>();
            }
        }
    }
}

/// One resident band as [`follow_hunted_herds`] reads it: where it stands, what it hunts, and the
/// movement order it already carries.
type FollowingBand = (
    Entity,
    &'static PopulationCohort,
    &'static LaborAllocation,
    Option<&'static mut BandTravel>,
    Option<&'static BandId>,
);

/// **MIGRATION MODE — a band whose hunt row says `move_with_herd` walks toward that herd**
/// (`docs/plan_roaming_bands.md`, `.claude/rules/core_sim/work-party.md`).
///
/// Runs in `TurnStage::Population` **immediately before** [`advance_band_movement`]: the herds have
/// already moved this turn (`advance_herds`, Logistics), so the band re-aims at where its herd now
/// stands and steps right after it. A band camped in the herd therefore stays on the herd's tile
/// through loiter and migration, and every kill is a camp kill.
///
/// It issues **no new movement**: it only writes the same [`BandTravel`] a `move_band` order does.
///
/// # ⛔ RE-AIMING KEEPS `departed`
///
/// A band already carrying a `BandTravel` has its `target` updated **in place**. A fresh
/// [`BandTravel::to`] is `departed: false`, and `advance_band_movement` re-runs the long-move carry
/// shed on a not-yet-departed order that starts beyond the ferry reach — so replacing the order each
/// turn would shed the pack again every step of a far catch-up. Only a band with no order gets a
/// fresh one (a far start sheds once, as any long move does).
pub fn follow_hunted_herds(
    mut commands: Commands,
    herds: Res<HerdRegistry>,
    cities: Res<crate::city::CityRegistry>,
    tiles: Query<&Tile>,
    mut travel_grounds: Travel,
    mut bands: Query<FollowingBand, (With<ResidentBand>, Without<Expedition>)>,
) {
    for (entity, cohort, allocation, travel, band_id) in bands.iter_mut() {
        // A ward stays put: it follows no herd.
        if band_id.is_some_and(|id| cities.is_ward(*id)) {
            continue;
        }
        let Some(herd) = allocation.followed_herd().and_then(|id| herds.find(id)) else {
            continue;
        };
        let target = herd.current_pos;
        let Ok(here) = tiles.get(cohort.current_tile).map(|tile| tile.position) else {
            continue;
        };
        let ground = travel_grounds.ground(cohort.faction, Traveller::Band.class());
        if crate::movement::at_target(&ground, here, target) {
            // In the herd already: nothing to walk.
            if travel.is_some() {
                commands.entity(entity).remove::<BandTravel>();
            }
            continue;
        }
        match travel {
            Some(mut travel) => travel.target = target,
            None => {
                commands.entity(entity).insert(BandTravel::to(target));
            }
        }
    }
}

/// **Shed a resident band down to what its workers can carry, as it departs on a long move**
/// (#732, [`crate::carry`]).
///
/// Past the ferry reach the band walks off with [`crate::carry::band_carry_capacity`] — priced on
/// its actual working-age value, never a floored head count: food loads first, then materials are
/// cut before tools in what the food leaves, the **most worn** units are the ones dropped, and what
/// is left behind is **lost**. The dropped food is booked on the food ledger's `left_behind` term so
/// the identity still closes. Returns the feed line naming roughly what was left, or `None` when
/// nothing is shed.
#[allow(clippy::too_many_arguments)] // the long move's shed reads the band, its kit, the carry and the stores
fn shed_at_departure(
    cohort: &mut PopulationCohort,
    mut equipment: Option<Mut<BandEquipment>>,
    allocation: Option<&mut LaborAllocation>,
    band_id: Option<&BandId>,
    carry: &crate::carry::CarryConfig,
    materials_cfg: &crate::materials_config::MaterialsConfig,
    improvements: Option<&mut crate::tile_improvement::TileImprovementRegistry>,
    cache_sites: &[crate::fixed_store::StoreSite],
    weathering: &crate::logistics_config::WeatheringConfig,
    goods_weather: Option<&mut crate::weathering::GoodsWeather>,
    tick: u64,
) -> Option<(CommandEventEntry, f32)> {
    let plan = crate::carry::plan_long_move_shed(
        &cohort.stores,
        equipment.as_deref(),
        crate::carry::band_carry_workers(cohort),
        carry,
        materials_cfg,
    );
    if plan.is_empty() {
        return None;
    }
    // **The share of the load this departure leaves behind**, struck BEFORE the shed is applied — the
    // travois lesson's practice quantum (`roaming_skills::travois_practice`).
    let shed_share = crate::carry::shed_share(
        &cohort.stores,
        equipment.as_deref(),
        &plan,
        carry,
        materials_cfg,
    );
    // **THE SHED GOES INTO THE STORES IN REACH FIRST** (#1077): what fits is put away - food by
    // keeping class into a food store, gear and materials into a storehouse - and only the rest is
    // lost. The plan is the pure `goods_cache::plan_cache` the snapshot forecast reads too.
    let rooms = improvements
        .as_deref()
        .map(|registry| crate::goods_cache::rooms_of(cache_sites, registry, carry, materials_cfg))
        .unwrap_or_default();
    let cache = crate::goods_cache::plan_cache(
        &plan,
        &cohort.stores,
        &rooms,
        carry,
        materials_cfg,
        weathering,
    );
    let mut taken =
        crate::goods_cache::take_shed(&mut cohort.stores, equipment.as_deref_mut(), &plan);
    let food_taken = taken.food.total();
    let (food_put, crossings) = match improvements {
        Some(registry) => crate::goods_cache::apply_cache(&cache, &rooms, &mut taken, registry),
        None => (scalar_zero(), Vec::new()),
    };
    let food_left = food_taken - food_put;
    // **Booked on the food ledger, or the identity is false on the turn a band walks away** — the
    // larder fell by food that passed through no income, meal, rot or transfer: the part put away
    // is `foodIntoStore`, the part lost is `foodLeftBehind`.
    cohort.last_food_into_store += food_put.to_f32();
    if let Some(allocation) = allocation {
        allocation.last_food_left_behind += food_left.to_f32();
        for crossing in crossings {
            allocation.book_crossing(crossing);
        }
    }
    let food = food_left.to_f32();
    let items = plan.item_units().saturating_sub(cache.item_units());
    let materials = (plan.material_units().to_f32() - cache.material_units()).max(0.0);
    if let (Some(weather), Some(band)) = (goods_weather, band_id) {
        let lost_items = plan.item_units().saturating_sub(cache.item_units());
        let lost_materials: f32 = plan
            .materials
            .iter()
            .map(|(id, amount)| {
                (amount.to_f32() - cache.material_of(id)).max(0.0)
                    * crate::carry::material_weight(materials_cfg, id).to_f32()
            })
            .sum();
        let entry = weather.moved.entry(*band).or_default();
        entry.food += food_left.to_f32();
        entry.goods_weight += lost_items as f32 * carry.item_carry_weight + lost_materials;
    }
    let (stored_food, stored_items, stored_materials) = (
        food_put.to_f32(),
        cache.item_units(),
        cache.material_units(),
    );
    // `band=` is the durable `BandId`, never the entity — the token the client joins on.
    let (label, band_token) = band_id.map_or_else(
        || ("A band".to_string(), String::new()),
        |band| {
            (
                super::population::band_label(*band),
                format!(" band={}", band.0),
            )
        },
    );
    let entry = CommandEventEntry::new(
        tick,
        CommandEventKind::CancelOrder,
        cohort.faction,
        format!(
            "{label} left behind {food:.0} food, {items} gear, {materials:.0} material - too far \
             to carry{stored}",
            stored = if stored_food > 0.0 || stored_items > 0 || stored_materials > 0.0 {
                format!(
                    "; put away in a store: {stored_food:.0} food, {stored_items} gear, \
                     {stored_materials:.0} material"
                )
            } else {
                String::new()
            }
        ),
        Some(format!(
            "status=left_behind action=move_band food={food:.2} items={items} \
             materials={materials:.2} stored_food={stored_food:.2} stored_items={stored_items} \
             stored_materials={stored_materials:.2}{band_token}"
        )),
    );
    let entry = match band_id {
        Some(band) => entry.with_band(*band),
        None => entry,
    };
    Some((entry, shed_share))
}

/// **Which bands each detached party saw on its own sweep THIS turn** — derived, cleared and rebuilt
/// every turn, never checkpointed.
///
/// Written by [`advance_expeditions`] from inside the observe loop it already runs (so "what the
/// party can see" has one answer), and drained by [`advance_party_defection`] later in the same
/// Population chain. It exists beside `Expedition::pending_contacts` rather than reading it because
/// that buffer is a *report* — it holds whatever the party saw since it last came within comm range
/// and is emptied by the flush — so it can neither say "seen this turn" nor survive a flush on the
/// turn a party walks home past a camp.
///
/// Keyed by the party entity and holding [`BandId`]s in `BTreeSet`s, so a reader walks it in one
/// order.
#[derive(Resource, Default, Debug, Clone)]
pub struct PartySightings(BTreeMap<Entity, BTreeSet<BandId>>);

impl PartySightings {
    /// Record that `party` saw `subject` this turn.
    pub fn record(&mut self, party: Entity, subject: BandId) {
        self.0.entry(party).or_default().insert(subject);
    }

    /// The bands `party` saw this turn — empty when it saw none.
    pub fn seen_by(&self, party: Entity) -> impl Iterator<Item = BandId> + '_ {
        self.0.get(&party).into_iter().flatten().copied()
    }

    pub fn clear(&mut self) {
        self.0.clear();
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

/// The config handles [`advance_party_defection`] reads, bundled (the [`ExpeditionConfigs`] idiom).
#[derive(bevy::ecs::system::SystemParam)]
pub struct PartyDefectionConfigs<'w> {
    /// The pull test's dials — one rule, one set of dials (`migration.*`).
    pub wellbeing: Res<'w, WellbeingConfigHandle>,
    /// `defection.party_pull_threshold`.
    pub expedition: Res<'w, crate::expedition_config::ExpeditionConfigHandle>,
    pub sim: Res<'w, SimulationConfig>,
}

/// A detached party that has decided to go, and the band it goes to.
struct PartyDefection {
    party: Entity,
    destination: Entity,
    destination_band: BandId,
    destination_people: FactionId,
}

/// **A detached party goes whole — `docs/plan_band_fission.md` §"Scouts: a party goes whole".**
///
/// A party is a few of its home band's people far from home, so it carries **the home band's
/// morale**. Each turn the home band is below `migration.morale_threshold` **and** the party saw, on
/// its own sweep this turn ([`PartySightings`]), a band of another people within
/// `migration.base_reach` of its own tile that passes the trickle's pull test against the home
/// band's morale and belongs to a people with Hospitality ([`FactionHospitality`]), it accrues
/// `migration_move_fraction(home morale)` of [`Expedition::defection_pull`]; any other turn resets
/// it to zero. At `expedition_config.json` → `defection.party_pull_threshold` the **whole party**
/// joins the best such band (highest morale; ties to the lowest `BandId`, the order it is walked in),
/// through the same [`fold_party_into_band`] a homecoming uses — people, pack and any cargo — and the
/// party despawns exactly as a fold-back despawns it.
///
/// **Its kit does not transfer**, exactly as it does not on a homecoming: `fold_party_into_band`
/// moves people and stores, and the party's own [`BandEquipment`] wear ledger goes with the entity.
///
/// **The losing people is told one generic line and nothing else** — no reason, no place, no
/// destination. The receiving people is told a party joined one of its bands.
///
/// Parties are walked in entity order and every decision is taken before any is applied, so the
/// result does not depend on query order.
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_party_defection(
    mut commands: Commands,
    configs: PartyDefectionConfigs,
    tile_registry: Res<TileRegistry>,
    tick: Res<SimulationTick>,
    hospitality: Res<FactionHospitality>,
    treaties: Res<crate::treaties::Treaties>,
    mut sightings: ResMut<PartySightings>,
    mut event_log: ResMut<CommandEventLog>,
    tiles: Query<&Tile>,
    mut parties: Query<DefectingParty>,
    // The homecoming's own band query: a party joins a resident band exactly as it would fold home.
    mut bands: Query<ExpeditionHomeBands, Without<Expedition>>,
) {
    // Drained whatever happens below: it is this turn's sightings and nothing else.
    let seen = std::mem::take(&mut *sightings);
    if parties.is_empty() {
        return;
    }
    let wellbeing = configs.wellbeing.get();
    let mig_cfg = &wellbeing.migration;
    let pull_threshold = scalar_from_f32(configs.expedition.get().defection.party_pull_threshold);
    let attractive_morale = scalar_from_f32(mig_cfg.attractive_morale);
    let min_gap = scalar_from_f32(mig_cfg.min_morale_gap);
    // The trickle's reach in hex steps, from the party's own tile — and WITHOUT the road bonus the
    // trickle adds: a party in the field is off the road.
    let width = tile_registry.width;
    let wrap = configs.sim.map_topology.wrap_horizontal;

    // Every resident band a party could join, by its durable id: where it stands, whose it is, how
    // well off it is. A band with no id cannot have been sighted, so it is not a candidate.
    struct Candidate {
        entity: Entity,
        faction: FactionId,
        pos: UVec2,
        morale: Scalar,
    }
    let candidates: BTreeMap<BandId, Candidate> = bands
        .iter()
        .filter_map(|(entity, cohort, band_id, resident, _, _, _)| {
            resident?;
            let pos = tiles.get(cohort.current_tile).ok()?.position;
            Some((
                *band_id?,
                Candidate {
                    entity,
                    faction: cohort.faction,
                    pos,
                    morale: cohort.morale,
                },
            ))
        })
        .collect();

    let mut order: Vec<Entity> = parties.iter().map(|(entity, ..)| entity).collect();
    order.sort_by_key(|entity| entity.to_bits());
    let mut defections: Vec<PartyDefection> = Vec::new();
    for party in order {
        let Ok((_, cohort, mut expedition, _, _)) = parties.get_mut(party) else {
            continue;
        };
        // The home band's morale is the party's: they are that band's people. An orphaned party has
        // no home to be unhappy about, and a home at or above the push threshold pushes nobody.
        let home_morale = bands
            .get(expedition.home_band)
            .ok()
            .map(|(_, home, _, _, _, _, _)| home.morale);
        let rate = home_morale
            .map(|morale| migration_move_fraction(morale, mig_cfg))
            .unwrap_or(scalar_zero());
        let party_pos = tiles
            .get(cohort.current_tile)
            .ok()
            .map(|tile| tile.position);
        let best = match (home_morale, party_pos) {
            (Some(home_morale), Some(party_pos)) if rate > scalar_zero() => {
                let mut best: Option<(BandId, &Candidate)> = None;
                for band_id in seen.seen_by(party) {
                    let Some(candidate) = candidates.get(&band_id) else {
                        continue;
                    };
                    // Another people's band, better off by the trickle's own test, within reach of
                    // where the party stands, and whose people will have them.
                    if candidate.faction == cohort.faction
                        || candidate.morale < attractive_morale
                        || candidate.morale <= home_morale + min_gap
                        || crate::grid_utils::hex_distance_wrapped(
                            party_pos,
                            candidate.pos,
                            width,
                            wrap,
                        ) as f32
                            > mig_cfg.base_reach
                        || !hospitality.admits(&treaties, candidate.faction, cohort.faction)
                    {
                        continue;
                    }
                    if best.is_none_or(|(_, current)| candidate.morale > current.morale) {
                        best = Some((band_id, candidate));
                    }
                }
                best
            }
            _ => None,
        };
        let Some((destination_band, destination)) = best else {
            expedition.defection_pull = scalar_zero();
            continue;
        };
        expedition.defection_pull += rate;
        if expedition.defection_pull >= pull_threshold {
            defections.push(PartyDefection {
                party,
                destination: destination.entity,
                destination_band,
                destination_people: destination.faction,
            });
        }
    }

    for defection in defections {
        let Ok((_, mut party_cohort, mut expedition, party_band, mut party_gear)) =
            parties.get_mut(defection.party)
        else {
            continue;
        };
        let lost_people = party_cohort.faction;
        let noun = expedition.mission.party_noun();
        // Where they came from, named on the receiver's crossings — the band that sent them out.
        let origin = bands
            .get(expedition.home_band)
            .ok()
            .and_then(|(_, _, band_id, _, _, _, _)| band_id.copied())
            .map(|band| TransferCounterparty {
                band,
                faction: lost_people,
            });
        let Ok((_, mut destination, _, _, allocation, _, destination_gear)) =
            bands.get_mut(defection.destination)
        else {
            continue;
        };
        let head_count = party_cohort.work_pool();
        // **A party that goes over takes its gear with it** — it lands in the band it joins.
        let mut exchange = std::mem::take(&mut expedition.exchange_return);
        let mut unpaid = std::mem::take(&mut expedition.unpaid_return);
        let fold = fold_party_into_band(
            &mut party_cohort,
            &mut expedition.cargo,
            &mut exchange,
            &mut unpaid,
            &mut destination,
            PartyGear {
                party: party_gear.as_deref_mut(),
                home: destination_gear.map(|gear| gear.into_inner()),
            },
        );
        // Food crossing into the receiver's larder through neither income nor consumption — booked
        // so the ledger identity still closes, under a cause that does not claim they are its own.
        if let Some(mut allocation) = allocation {
            fold.book_defected(&mut allocation, party_band.copied(), origin);
        }
        event_log.push(CommandEventEntry::new(
            tick.0,
            CommandEventKind::PartyDefected,
            lost_people,
            format!("Your {noun} party has left your control."),
            Some(format!(
                "side=lost expedition={}",
                defection.party.to_bits()
            )),
        ));
        event_log.push(CommandEventEntry::new(
            tick.0,
            CommandEventKind::PartyDefected,
            defection.destination_people,
            format!(
                "A party of {head_count} from {} joined {}",
                crate::systems::population::faction_label(lost_people),
                crate::systems::population::band_label(defection.destination_band)
            ),
            Some(format!(
                "band={} count={} from={} side=gained",
                defection.destination_band.0, head_count, lost_people.0
            )),
        ));
        commands.entity(defection.party).despawn();
    }
}

/// Per-turn logic for detached expeditions (traveling parties). Runs right after
/// `advance_band_movement` (so it reads the party's fresh position) and before the Visibility
/// stage's `discover_sites`. For each expedition:
/// - **Observe + comm-flush is SHARED by every mission** — a ranging party maps the
///   terrain it crosses regardless of verb. Each turn it observes the tiles in LOS of its current
///   tile — at the radius its own kit resolves through
///   [`crate::equipment_config::EquipmentStat::ExpeditionSightRange`], `observe_sight_range` being
///   the *equipped* tier — into a **private** pending-reveal buffer (it does NOT touch the faction
///   map — it is `Without<Expedition>` in `calculate_visibility`); and when within the effective comm
///   range of the home band's live tile, promotes every buffered tile to `Discovered` on the faction
///   map (never downgrading a live `Active` tile) and clears the buffer. Site discovery rides the flushed tiles for
///   free via the Visibility stage's `discover_sites`. The gear is charged
///   [`crate::equipment_config::WearQuantum::TileRevealed`] **at observe time**, for tiles neither
///   already buffered nor already on the faction map — never at the flush, which would be a turn
///   clock.
/// - **Provisions** drain by `party × provision_upkeep_per_worker` (scouts and shipments only — a
///   raid lives off its kills); non-fatal at zero in v1.
/// - **Both halves of a kill's [`HuntYield`] come home** (#337) — the provisions into the party's
///   larder, the **material batches** into that same `LocalStore` and thence into the **home band's**
///   store at the fold-back, batch by batch through
///   [`crate::LocalStore::drain_materials_into`]. The retired `Expedition::carried_trade` /
///   `settle_carried_trade` pair banked the same haul as a scalar (arc #527).
/// - **Phase transitions**: `Outbound` + arrived (no `BandTravel`) → `AwaitingOrders` + a one-shot
///   arrival feed line; `Returning` → chase the home band's live tile and, once within comm range
///   (or the moment that band cannot be resolved at all), fold back through
///   [`fold_party_into_band`] and despawn (fold-back happens after the flush so the final findings
///   report); `AwaitingOrders` waits (relaunched by `move_band`).
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_expeditions(
    mut commands: Commands,
    mut configs: ExpeditionConfigs,
    sim_config: Res<SimulationConfig>,
    tile_registry: Res<TileRegistry>,
    tick: Res<SimulationTick>,
    elevation: Option<Res<ElevationField>>,
    mut ledger: ResMut<crate::visibility::VisibilityLedger>,
    // **Where a party's findings about PEOPLE land**, comm-gated exactly like the map reveals
    // beside them. Consumed later the same turn by `connections::advance_connections`.
    mut contacts: ResMut<crate::connections::ContactsThisTurn>,
    // **What each party saw THIS turn**, for `advance_party_defection` — rebuilt here every turn,
    // so it is cleared before either early return below.
    mut sightings: ResMut<PartySightings>,
    mut event_log: ResMut<CommandEventLog>,
    mut herds: ResMut<HerdRegistry>,
    // **The stands a ranging party gathers off** — the plant half of how a provisioned party feeds
    // itself, drawn down through the same `forage_take` primitive a resident band's gatherers use.
    mut forage_registry: ResMut<ForageRegistry>,
    tiles: Query<&Tile>,
    // **The gather's SEASON** — a stand's per-worker throughput is scaled by its tile's food module
    // (`NO_FORAGE_SEASON` where there is none), the same reading the Forage arm of
    // `advance_labor_allocation` takes. Its own query rather than a column on `tiles`, because
    // `build_terrain_tags_grid` above takes that query whole.
    food_modules: Query<&FoodModuleTag>,
    mut expeditions: Query<ExpeditionParty>,
    mut bands: Query<ExpeditionHomeBands, Without<Expedition>>,
) {
    sightings.clear();
    // The common turn has zero expeditions — bail before building the O(w×h) terrain grid so a
    // normal game pays nothing for this system.
    if expeditions.is_empty() {
        return;
    }
    // No elevation field means worldgen hasn't run — nothing to observe from (mirrors
    // `calculate_visibility`'s early bail).
    let Some(elevation) = elevation else {
        return;
    };
    let cfg = configs.expedition.get();
    let fauna = configs.fauna.get();
    let labor = configs.labor.get();
    let vis_cfg = configs.visibility.0.as_ref();
    // **Predators Phase 0 — the expedition-hunt danger seam** (`docs/plan_predators.md`). A hunting
    // party takes casualties like a resident band, but **bloodier**: far from home and unsupported, so
    // the same beast costs it more. The resolver tuning is scaled by `expedition_danger_multiplier`;
    // the base human's intrinsic profile is the same `person` the resident band fields. Resolved once.
    let combat_config = configs.combat.get();
    let hold_hunts = configs.hold_hunts.as_deref();
    // Through the named constructor, not an open-coded multiply: the pre-launch forecasts resolve the
    // *same* party and one of them had already forgotten the scaling. See
    // `CombatConfig::expedition_tuning`.
    let combat_tuning = combat_config.expedition_tuning();
    let materials_cfg = configs.materials.get();
    let flora = configs.flora.get();
    let ladder = configs.ladder.get();
    let demographics_cfg = demographics_or_builtin(configs.demographics.as_deref());
    let keeping = &demographics_cfg.keeping;
    let person_profile = configs.creatures.get().person();
    // **The minimal TOE** — the two-tier table and the durability dials, resolved once. What varies
    // per party is only its `BandEquipment` *wear*.
    let equipment_cfg = configs.equipment.get();
    // **And the bare-handed per-gatherer GATHER rate**, the baseline the BASKETS step a party up
    // from — the plant twin of the line above, resolved through the same seam
    // `advance_labor_allocation` reads it through. A provisioned party *does* have a gather mission:
    // it replenishes off the stands it passes before it will pick a fight ([`KitJob::Expedition`],
    // `equipment.json`'s `ranging` kit).
    let baseline_gather_rate = labor.forage.per_worker_biomass_capacity;
    let map_seed = sim_config.map_seed;
    let wrap_horizontal = sim_config.map_topology.wrap_horizontal;
    let grid_width = tile_registry.width;
    let current_turn = tick.0;
    let comm_range = cfg.effective_comm_range();
    // **The ground each party walks and the stationed parties' runners cross**, taken before the
    // pass writes what it reads (the parties' own sightings).
    let movement_cfg = configs.movement.get();
    let tile_of = |entity| tiles.get(entity).ok();
    let mut grounds = configs.travel_grounds.hold(
        expeditions.iter().flat_map(|party| {
            let walker = crate::movement::traveller_for(Some(party.3));
            let runner = matches!(party.3.mission, ExpeditionMission::Station { .. })
                .then(|| (party.1.faction, Traveller::Runner.class()));
            std::iter::once((party.1.faction, walker.class())).chain(runner)
        }),
        &Sources {
            registry: &tile_registry,
            tile: &tile_of,
            simulation: Some(&sim_config),
            movement: &configs.movement,
            roads: Some(&configs.roads),
            treaties: configs
                .treaties
                .as_deref()
                .unwrap_or(&crate::treaties::NO_TREATIES),
            foreign: crate::routes::foreign_roads(
                configs.dealings.config.as_deref(),
                &configs.ladder.get(),
            ),
            visibility: Some(&ledger),
        },
    );

    // Shared LOS inputs (built once per turn for the few expeditions).
    let terrain_tags = crate::visibility_systems::build_terrain_tags_grid(
        &tiles,
        elevation.width,
        elevation.height,
    );
    let blocking_tags = crate::visibility_systems::parse_blocking_tags(
        &vis_cfg.line_of_sight.blocking_terrain_tags,
    );

    // **Who a party can FIND** — every resident band and where it stands, built once per system run
    // and probed per observed tile below. `HashMap` because it is only ever probed: the order that
    // has to be deterministic is the per-party `pending_contacts` buffer's, which is keyed.
    let mut occupancy: HashMap<UVec2, Vec<BandId>> = HashMap::new();
    // **Where each resident band stands, by the durable id a shipment addresses it with** — built in
    // the same pass, and probed rather than iterated (hence `HashMap`, the occupancy rule beside it).
    // A trade party retargets its destination's LIVE tile every turn, because bands are nomadic and a
    // shipment aimed at where a people used to camp arrives nowhere.
    let mut resident_positions: HashMap<BandId, (Entity, UVec2)> = HashMap::new();
    // **What each resident band is called**, for the contact a party records on sighting it. Owned
    // rather than borrowed, because `bands` is re-borrowed mutably below; a band with no
    // `BandName` is recorded under the empty name, which the wire reads as "unknown".
    let mut resident_names: HashMap<BandId, String> = HashMap::new();
    // **Whose people each resident band is**, read in the same pass for the same reason: the
    // sighting records the people the band belonged to at the moment of sight.
    let mut resident_factions: HashMap<BandId, FactionId> = HashMap::new();
    // **How many people each tile holds** (all resident bands, any faction), for the size sight
    // bonus — summed in the same pass.
    let mut tile_people = crate::visibility_systems::TilePeople::new();
    for (band_entity, cohort, band_id, resident, _, name, _) in bands.iter() {
        let (Some(id), Some(_)) = (band_id, resident) else {
            continue;
        };
        if let Ok(tile) = tiles.get(cohort.current_tile) {
            crate::visibility_systems::add_people(&mut tile_people, tile.position, cohort.size);
            occupancy.entry(tile.position).or_default().push(*id);
            resident_positions.insert(*id, (band_entity, tile.position));
            resident_names.insert(*id, name.map(|name| name.0.clone()).unwrap_or_default());
            resident_factions.insert(*id, cohort.faction);
        }
    }
    // The same terrain term and size bonus the live sweep uses — sight is sight.
    let sight_modifiers = crate::visibility_systems::SightModifiers::build(
        &tiles,
        elevation.width,
        elevation.height,
        &vis_cfg.terrain_detection,
        crate::visibility_systems::size_sight_bonus_map(&tile_people, &vis_cfg.size_sight_bonus),
    );

    for (entity, mut cohort, travel, mut expedition, mut party_equipment, party_band) in
        expeditions.iter_mut()
    {
        let party_band = party_band.copied();
        let Ok(exp_pos) = tiles.get(cohort.current_tile).map(|tile| tile.position) else {
            continue;
        };
        let faction = cohort.faction;
        let workers = cohort.work_pool();
        let party_ground = grounds.ground(
            faction,
            crate::movement::traveller_for(Some(&expedition)).class(),
        );
        // **This party's two kit tiers, resolved ONCE per party per turn** — the same discipline
        // `advance_labor_allocation` applies to a resident band, through the same
        // `EquipmentConfig` seams.
        // An absent **component** means the party's ledger was never built (a hand-rolled fixture),
        // which reads as outfitted — the state every launch path actually inserts. An absent
        // **entry inside** a ledger is *not owned*; see `BandEquipment`.
        let party_wear = party_equipment
            .as_deref()
            .cloned()
            .unwrap_or_else(|| BandEquipment::start_stocked_for(&equipment_cfg, workers as f32));
        // **The kit this party was SENT OUT WITH** — stored on the `Expedition` at launch and read
        // from there, never re-resolved against the home band's current stock. A party sent out with
        // `none` stays bare-handed for its whole life; re-reading the band's spears each turn would
        // silently re-arm it.
        let party_kit = expedition.kit.clone();
        // **Every tier resolved once per party per turn**, through the kit mask and the party's own
        // wear — so a party using nothing runs unequipped and, because wear rides the same mask,
        // spends nothing either.
        // **How this party's gear divides its people** (`equipment.md` → "the partly-equipped
        // party") — resolved once beside the tiers, so the haul it drags and the fight it puts up
        // describe the same crews.
        // **The pack as this party's people carries it** — travois lifts it, the raid's cap and the
        // forecast's quote alike.
        let party_carry = cfg
            .carry
            .for_faction(configs.discovery.as_deref().is_some_and(|ledger| {
                crate::roaming_skills::faction_knows(
                    ledger,
                    &ladder,
                    faction,
                    crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
                )
            }));
        let coverage = equipment_cfg.coverage(&party_kit, workers as f32, &party_wear);
        let per_worker_biomass = coverage.weighted_rate(|kit| {
            equipment_cfg.hunt_per_worker_biomass_capacity(&party_carry, kit, &party_wear)
        });
        // **The GATHER twin of the haul tier above**, resolved through the same coverage: a party of
        // ten with four baskets gathers with four baskets and by hand on the other six. It is what
        // makes the `ranging` kit's third item real — the rate a bare-handed party replenishes at is
        // the unequipped one, and the difference is the whole reason the kit exists.
        let per_worker_gather_biomass = coverage.weighted_rate(|kit| {
            equipment_cfg.forage_per_worker_biomass_capacity(baseline_gather_rate, kit, &party_wear)
        });
        // **How far this party sees, resolved ONCE per party per turn like every tier beside it** —
        // `expedition_config.observe_sight_range` is the *equipped* radius and the `wayfinding`
        // item's `expedition_sight_range` declares the bare one, exactly the way a resident band's
        // posted vantage splits `labor_config.scout.vantage_range` against the same item's
        // `scout_vantage_range` in `calculate_visibility`.
        //
        // **NOT resolved through `coverage`, and that is the difference from the two carries above.**
        // A carry is per worker, so a party of ten with four sleds hauls at two rates; sight is one
        // question asked of one marching party, so it takes the kit's own tier the way the vantage
        // does. Rounded here because the reveal geometry is a tile radius; the effects axis stays
        // continuous so a designer can tune it.
        let observe_sight_range = equipment_cfg
            .expedition_sight_range(cfg.observe_sight_range as f32, &party_kit, &party_wear)
            .max(0.0)
            .round() as u32;
        // The weapon decides what the party can hurt at all (§4.2's gate), so it is resolved here and
        // not left at the intrinsic bare-handed tier. `exposure` and `dispersion` ride beside it —
        // a party carrying a stand-off kit takes no injuries and scares nothing off, exactly as a
        // resident band with the same kit does.
        // **A FACTORY, for the reason `advance_labor_allocation`'s is** — a mass-bounded weapon is
        // only a weapon against quarry it can hold, so the attack tier waits for the target.
        let party_resolution = fauna::PartyResolution {
            equipment: &equipment_cfg,
            coverage: &coverage,
            wear: &party_wear,
            intrinsic: person_profile,
            tuning: combat_tuning,
            hunt_injury_damage_per_animal: combat_config.hunt_injury_damage_per_animal,
            drives_known: configs.discovery.as_deref().is_some_and(|ledger| {
                crate::roaming_skills::faction_knows(
                    ledger,
                    &ladder,
                    faction,
                    crate::roaming_skills::DRIVES_DISCOVERY_ID,
                )
            }),
        };
        let party_for = |body_mass: f32| {
            party_resolution.party_against(crate::equipment_config::Quarry::Mass(body_mass))
        };
        // Home band's LIVE tile (bands are nomadic): drives the comm check and the return target.
        // An orphaned expedition (home band gone) simply can't report/deliver.
        let home_pos = bands
            .get(expedition.home_band)
            .ok()
            .and_then(|(_, band, _, _, _, _, _)| tiles.get(band.current_tile).ok())
            .map(|tile| tile.position);
        // **Who a contact report is filed under.** A party's findings belong to the band that
        // outfitted it, never to the party — the party is a detached crew and owns nothing.
        let home_band_id = bands
            .get(expedition.home_band)
            .ok()
            .and_then(|(_, _, band_id, _, _, _, _)| band_id.copied());
        // "Near enough to run home" — the shared proximity for the fold-back, a shipment's
        // hand-over, and the comm-range flush.
        let near_home = home_pos
            .map(|home| {
                crate::grid_utils::hex_distance_wrapped(exp_pos, home, grid_width, wrap_horizontal)
                    <= comm_range
            })
            .unwrap_or(false);
        let mission = expedition.mission.clone();
        // **A marching unit is the war system's until it turns for home** (`crate::war`): it walks,
        // eats and halts there, and only a Returning one takes the generic fold-back below.
        if matches!(mission, ExpeditionMission::Attack { .. })
            && !matches!(expedition.phase, ExpeditionPhase::Returning)
        {
            continue;
        }

        // **A shipment whose destination cannot be resolved turns for home CARRYING THE CARGO** —
        // the trade verb's twin of the lost-herd guard above, and the same shape: the party is not
        // stranded waiting for a rendezvous that can never happen, and what it holds is not
        // destroyed. The goods settle back into the band that sent them on fold-back
        // ([`fold_party_into_band`]).
        //
        // **The kind is `ExpeditionRecalled`, which means "this party has been turned for home"** —
        // the same state change the recall verb makes, arrived at for a different reason, exactly as
        // the lost-herd guard reuses `Hunt`. `TradeDelivered` would be a lie about a shipment that
        // has not been delivered.
        if let Some(destination) = mission.destination_band() {
            if !resident_positions.contains_key(&destination)
                && !matches!(expedition.phase, ExpeditionPhase::Returning)
            {
                expedition.phase = ExpeditionPhase::Returning;
                event_log.push(CommandEventEntry::new(
                    current_turn,
                    CommandEventKind::ExpeditionRecalled,
                    faction,
                    format!(
                        "Trade party lost {} — returning home with its cargo",
                        mission.destination_display()
                    ),
                    // **`destination=` rides along, exactly as on the launch and delivery lines.**
                    // The label above names the band through `destination_display()`, whose
                    // fallback is the sim's positional `band <id>` spelling; the client swaps that
                    // for its own roster label by keying on this token
                    // (`EventDockPanel::_swap_band_label`). Omitting it is what makes one row of a
                    // shipment's life print a raw id while its siblings print the band's name.
                    Some(format!(
                        "status=returning reason={} destination={} expedition={}",
                        DESTINATION_GONE_MID_TRADE,
                        destination.0,
                        entity.to_bits()
                    )),
                ));
            }
        }

        // **A stationed party's post ends on any one of four things** (the fourth is the recall
        // verb): the home band no longer exists (nobody to feed the party or take its reports), the host band can no longer be resolved, or the host's people closed their hospitality
        // (another people's host only — see `FactionHospitality::admits`). The party turns
        // for home and folds back by the ordinary `Returning` path, carrying whatever news is still
        // in transit. A home band that cannot cover its party's rations does NOT end the post: the
        // shortfall is the band's, borne through its ordinary meal.
        if let Some(host) = mission.host_band() {
            if matches!(
                expedition.phase,
                ExpeditionPhase::Outbound | ExpeditionPhase::Stationed
            ) {
                let host_faction = resident_positions
                    .get(&host)
                    .and_then(|(host_entity, _)| bands.get(*host_entity).ok())
                    .map(|(_, host_cohort, ..)| host_cohort.faction);
                let post_ends = match host_faction {
                    _ if home_pos.is_none() => Some((
                        HOME_GONE_MID_POST,
                        "Party's home band is gone — standing down".to_string(),
                    )),
                    None => Some((
                        HOST_GONE_MID_POST,
                        format!("Party lost {} — returning home", mission.host_display()),
                    )),
                    Some(host_faction)
                        if !configs.hospitality.as_deref().is_none_or(|hospitality| {
                            hospitality.admits(
                                configs
                                    .treaties
                                    .as_deref()
                                    .unwrap_or(&crate::treaties::NO_TREATIES),
                                host_faction,
                                faction,
                            )
                        }) =>
                    {
                        Some((
                            HOSPITALITY_CLOSED_MID_POST,
                            format!(
                                "{} withdrew its hospitality — party returning home",
                                mission.host_display()
                            ),
                        ))
                    }
                    Some(_) => None,
                };
                if let Some((reason, label)) = post_ends {
                    expedition.phase = ExpeditionPhase::Returning;
                    event_log.push(CommandEventEntry::new(
                        current_turn,
                        CommandEventKind::ExpeditionRecalled,
                        faction,
                        label,
                        // **`host=` rides along, exactly as `destination=` does on a shipment's
                        // lines**: the label names the band through `host_display()`'s `band <id>`
                        // fallback, and this token is the key a client swaps its own roster label in
                        // by.
                        Some(format!(
                            "status=returning reason={} host={} expedition={}",
                            reason,
                            host.0,
                            entity.to_bits()
                        )),
                    ));
                }
            }
        }

        // ---- Map documentation (SHARED — all missions, scout AND hunt) ----
        // A ranging party maps the terrain it crosses regardless of verb, so observe + comm-flush is
        // mission-agnostic. Scout-specific bits (upkeep, replenish, awaiting-orders) stay below.
        // a. Observe into the private buffer — no faction-map mutation here. Dedup against an
        // O(1) `HashSet` scratch (built once) instead of an O(n) `Vec::contains` per tile.
        let mut seen: HashSet<UVec2> = expedition.pending_reveal.iter().copied().collect();
        // **A stationed party does not re-report ground a runner is already carrying home**, nor
        // charge its wayfinding gear again for looking at it: the tiles in transit count as seen.
        for report in &expedition.station_reports {
            seen.extend(report.tiles.iter().copied());
        }
        // **What this party will be charged for on `WearQuantum::TileRevealed`** — counted here, at
        // the moment of looking, and only for ground that is genuinely new. See the charge below.
        let mut newly_seen: u32 = 0;
        // **Did the party itself see its target band this turn?** Read off the observe pass below,
        // before the station bundle drains `pending_contacts`.
        let target_band = mission
            .host_band()
            .or_else(|| mission.destination_band())
            .or(expedition.scout_pack.target);
        let mut sees_target = false;
        // The party looks out from every hex it walked this turn, then from where it stands.
        let mut lookouts: Vec<UVec2> = configs
            .turn_walks
            .as_deref()
            .and_then(|walks| walks.0.get(&entity))
            .map(|walk| walk.hexes.iter().map(|hex| hex.tile).collect())
            .unwrap_or_default();
        if lookouts.last() != Some(&exp_pos) {
            lookouts.push(exp_pos);
        }
        for pos in lookouts.into_iter().flat_map(|lookout| {
            crate::visibility_systems::visible_tiles_in_range(
                lookout,
                observe_sight_range,
                &elevation,
                vis_cfg.line_of_sight.enabled,
                &terrain_tags,
                &sight_modifiers,
                blocking_tags,
                wrap_horizontal,
            )
        }) {
            if seen.insert(pos) {
                expedition.pending_reveal.push(pos);
                // **FIRST-EVER-REVEALED, on the party's OWN buffer AND on the faction map.** The
                // buffer half alone would still charge a party walking home over ground its band
                // mapped turns ago — a turn clock in a per-use costume, which
                // `.claude/rules/core_sim/equipment.md` forbids and which the `wayfinding` item's own
                // comment calls out. `is_discovered` is true for `Discovered` *and* `Active`, i.e.
                // "already on the faction map", and it is a **read**: the flush below still owns
                // every mutation of the ledger.
                if !ledger.is_discovered(faction, pos.x, pos.y) {
                    newly_seen += 1;
                }
            }
            // **Peoples found on the march go into the private buffer beside the tiles.** Not gated
            // on `seen`: a party that has already mapped a tile can still find somebody standing on
            // it, and the most recent observation is the one that comes home.
            if let Some(occupants) = occupancy.get(&pos) {
                for subject in occupants {
                    // The party's own home band is not a stranger. Without this a party camped
                    // beside home would report its own band as a people it had found.
                    if Some(*subject) == target_band {
                        sees_target = true;
                    }
                    if Some(*subject) != home_band_id {
                        // **A scout holding a pack order turns toward the first STRANGER it sights**
                        // (`docs/plan_early_diplomacy.md` §1, stage 1): a band of another people its
                        // home band holds no live tie with. The party records the scouting it was
                        // doing so it can resume, and aims at where the stranger stands.
                        if is_a_stranger(
                            &expedition,
                            &mission,
                            home_band_id,
                            *subject,
                            faction,
                            resident_positions
                                .get(subject)
                                .and_then(|(subject_entity, _)| {
                                    bands
                                        .get(*subject_entity)
                                        .ok()
                                        .map(|(_, subject_cohort, ..)| subject_cohort.faction)
                                }),
                            configs.dealings.connections.as_deref(),
                        ) {
                            expedition.scout_pack.target = Some(*subject);
                            expedition.scout_pack.resume =
                                Some(travel.map(|travel| travel.target).unwrap_or(exp_pos));
                            expedition.aim = Some(pos);
                            sees_target = true;
                        }
                        // **What that people thinks of ours, at this sighting** — carried home
                        // with the rest of the party's news.
                        if let (Some(goodwill), Some(word), Some(&(subject_entity, _))) = (
                            configs.dealings.goodwill.as_deref(),
                            configs.dealings.word.as_deref(),
                            resident_positions.get(subject),
                        ) {
                            if let Ok((_, subject_cohort, ..)) = bands.get(subject_entity) {
                                let other = subject_cohort.faction;
                                if other != faction {
                                    expedition.goodwill_news.insert(
                                        other,
                                        crate::goodwill::GoodwillNews::of(
                                            goodwill,
                                            word,
                                            other,
                                            faction,
                                            current_turn,
                                        ),
                                    );
                                }
                            }
                        }
                        let name = resident_names.get(subject).cloned().unwrap_or_default();
                        // `resident_factions` is filled in the same pass as `resident_positions`,
                        // so this cannot miss; a subject whose people cannot be resolved records
                        // no contact rather than one filed under a guessed people.
                        let Some(subject_faction) = resident_factions.get(subject).copied() else {
                            continue;
                        };
                        expedition.pending_contacts.insert(
                            *subject,
                            Sighting::new(pos, current_turn, name, subject_faction),
                        );
                        sightings.record(entity, *subject);
                    }
                }
            }
        }

        // a2. **The wayfinding gear is charged for the ground this party mapped**, per tile revealed
        // for the FIRST time — the same quantum a resident band's posted vantage pays on, named by
        // quantum rather than by item so a kit carrying none of it wears nothing.
        //
        // # ⛔ CHARGED AT OBSERVE TIME, NOT AT THE COMM FLUSH, AND NOT PER TILE BUFFERED
        //
        // The buffer is a report, not work: flushing it charges the turn the party walked home, and
        // charging every buffered tile bills a party for re-crossing ground it already mapped. Both
        // are turn clocks wearing a per-use costume (`.claude/rules/core_sim/equipment.md`).
        //
        // Charging while the party is *out doing the looking* also settles two things the flush
        // could not: an orphaned party that never reports still wore its gear, and a long trip does
        // not land its whole bill in one lump on the turn it walks back into camp.
        //
        // **Accrue AFTER the take**, the ordering every wear site uses — this turn's ground was seen
        // at the tier it was priced with above, so a step-down lands on the next turn.
        if newly_seen > 0 {
            if let Some(kit) = party_equipment.as_mut() {
                kit.wear_kit(
                    &equipment_cfg,
                    &party_kit,
                    crate::equipment_config::WearQuantum::TileRevealed,
                    newly_seen as f32,
                );
            }
        }

        // b. Comm check + flush: in range of home → report the buffer as Discovered, then clear.
        // Sites on the flushed tiles ride `discover_sites` for free.
        if matches!(mission, ExpeditionMission::Station { .. }) {
            // **A stationed party reports every turn, and the news walks home.** Instead of the
            // comm-range flush, each turn's observations are bundled into one report that lands
            // after the runner's walk (`station_report_delay`); every report falling due lands the
            // way the flush below lands its buffer. The fold-back lands everything still in transit
            // — the party carries its own news home.
            match home_pos {
                Some(home) => {
                    if !expedition.pending_reveal.is_empty()
                        || !expedition.pending_contacts.is_empty()
                    {
                        let faction = cohort.faction;
                        let distance = crate::grid_utils::hex_distance_wrapped(
                            exp_pos,
                            home,
                            grid_width,
                            wrap_horizontal,
                        );
                        // With no way home the news stays with the party until there is one.
                        if let Some(delay) = station_report_delay(
                            distance,
                            comm_range,
                            Traveller::Runner.pace(&movement_cfg),
                            || {
                                grounds.path(
                                    faction,
                                    Traveller::Runner.class(),
                                    exp_pos,
                                    Goal::Reach(home),
                                )
                            },
                        ) {
                            let mut carried = std::mem::take(&mut expedition.pending_contacts);
                            // **Who the host knows rides the same runner**, one hop: the host's live
                            // outgoing ties, taken from the host's own memory of them. Never the home
                            // band or the host itself, and a direct sighting is fresher and wins.
                            if let (
                                Some(connections),
                                ExpeditionMission::Station { host_band, .. },
                            ) = (configs.dealings.connections.as_deref(), &mission)
                            {
                                // Only the host's FRESH ties: a stale one would pin home's tie to X at
                                // full while the host's own bleeds out.
                                let fresh_since =
                                    current_turn.saturating_sub(LEDGER_CONTACT_LAG_TURNS);
                                for (known, sighting) in
                                    connections.live_sightings_of(*host_band, fresh_since)
                                {
                                    if Some(known) != home_band_id && known != *host_band {
                                        carried.entry(known).or_insert(sighting);
                                    }
                                }
                            }
                            let report = StationReport {
                                land_turn: current_turn + delay,
                                tiles: std::mem::take(&mut expedition.pending_reveal),
                                sightings: carried,
                                goodwill: std::mem::take(&mut expedition.goodwill_news),
                            };
                            expedition.station_reports.push(report);
                        }
                    }
                }
                // Nobody to report to: what the party saw is simply lost, as its carried food is.
                None => {
                    expedition.pending_reveal.clear();
                    expedition.pending_contacts.clear();
                    expedition.station_reports.clear();
                }
            }
            let folding = matches!(expedition.phase, ExpeditionPhase::Returning)
                && (near_home || home_pos.is_none());
            let (due, in_transit): (Vec<StationReport>, Vec<StationReport>) =
                std::mem::take(&mut expedition.station_reports)
                    .into_iter()
                    .partition(|report| folding || report.land_turn <= current_turn);
            expedition.station_reports = in_transit;
            if let (false, Some(observer)) = (due.is_empty(), home_band_id) {
                let map = ledger.ensure_faction(faction, elevation.width, elevation.height);
                for report in due {
                    for pos in report.tiles {
                        map.discover(pos.x, pos.y, current_turn);
                    }
                    for (subject, sighting) in report.sightings {
                        // **A landed report is a contact only when it is NEWS**: observed after
                        // what home already remembers of the subject. A carried tie re-delivers
                        // the host's memory every turn, and without this test an observation
                        // that never changes would refresh the tie's strength and clock 3 for as
                        // long as the host's own edge was kept fresh, pinning it full while clock
                        // 1 never moved.
                        let is_news = configs
                            .dealings
                            .connections
                            .as_deref()
                            .and_then(|ledger| {
                                ledger
                                    .get(&crate::connections::ConnectionKey::new(observer, subject))
                            })
                            .is_none_or(|edge| sighting.observed_turn > edge.last_seen_turn);
                        if is_news {
                            contacts.record_report(observer, subject, sighting);
                        }
                    }
                    if let Some(known) = configs.dealings.known_goodwill.as_deref_mut() {
                        for (other, news) in report.goodwill {
                            known.record(faction, other, news);
                        }
                    }
                }
            }
        } else if near_home {
            let map = ledger.ensure_faction(faction, elevation.width, elevation.height);
            for pos in expedition.pending_reveal.drain(..) {
                map.discover(pos.x, pos.y, current_turn);
            }
            // **ONE contact event per subject per flush**, however many turns the party watched
            // them: what came home is one report, and crediting thirty turns of retroactive contact
            // would let a stale report peg a tie at full strength. The report is credited to the
            // HOME BAND — an orphaned party has nobody to report to, so its findings are simply
            // lost, exactly as its carried food is.
            let reports = std::mem::take(&mut expedition.pending_contacts);
            if let Some(observer) = home_band_id {
                for (subject, sighting) in reports {
                    contacts.record_report(observer, subject, sighting);
                }
                // The opinions it carried home land with the sightings, to the people that sent it.
                let news = std::mem::take(&mut expedition.goodwill_news);
                if let Some(known) = configs.dealings.known_goodwill.as_deref_mut() {
                    for (other, news) in news {
                        known.record(faction, other, news);
                    }
                }
            }
        }

        // ---- Provisioned parties: upkeep + opportunistic replenish ----
        // **A trade party is provisioned like a SCOUT**, and takes this arm whole rather than a
        // trade-shaped copy of it. It is a walking party carrying no quarry, so what feeds it is the
        // larder it left with and whatever game it meets — the same two facts about a scout. This is
        // also where the trip's cost lives: a farther destination draws a bigger launch larder and
        // burns more turns of upkeep, which is why the trade block has no friction lever of its own.
        //
        // **The upkeep drains `cohort.stores`, never `expedition.cargo`.** The two are separate
        // stores precisely so a hungry party cannot eat the shipment it is hauling.
        if matches!(
            mission,
            ExpeditionMission::Scout | ExpeditionMission::Trade { .. }
        ) {
            // c. Provisions depletion. Non-fatal.
            let upkeep = scalar_from_f32(workers as f32 * cfg.provision_upkeep_per_worker);
            if upkeep > scalar_zero() {
                // The party eats what is closest to rotting first, as the band's meal does: a party
                // holds no preservation, and its meals teach no storage.
                spoilage::eat_least_time_left(
                    &mut cohort.stores,
                    upkeep,
                    keeping,
                    &spoilage::HeldPreservation::none(),
                    PARTY_MEAL_TEACHES_NO_STORAGE,
                );
            }

            // ---- Opportunistic replenish: GATHER FIRST, THEN HUNT ---------------------------
            //
            // When provisions fall below `party × upkeep × low_turns`, a ranging party tops itself
            // up off the ground it is standing on — first from a stand in reach, and only if that
            // was not enough, off the game it meets. Both draws go through the primitives a
            // resident band's crews use (`forage_take` / `hunt_take`), capped at the low-water
            // buffer so neither overfills.
            //
            // # ⛔ IT IS AN ORDER, NOT A SCORE, AND MUST NOT BECOME ONE
            //
            // **Gathering costs no lives, no animals and no weapon wear** — the party spends baskets
            // and walks on — while a kill costs casualties, spears and a herd. So the party
            // exhausts the safe option before it picks a fight, and that single rule is the whole
            // model: a ranking pass between the two would let a fat herd outbid a stand the party
            // could have stripped for nothing, which is exactly the trade nobody would make.
            let low_buffer = scalar_from_f32(
                workers as f32 * cfg.provision_upkeep_per_worker * cfg.replenish.low_turns as f32,
            );
            if cohort.stores.get(FOOD) < low_buffer {
                // **The nearest stand in reach with something takeable standing above the floor.**
                // Keyed on `(distance, y, x)` rather than "the first match" because
                // `ForageRegistry::patches` is a `HashMap` whose iteration order is not
                // deterministic — a party standing between two stands must not pick by hash order.
                let stand = forage_registry
                    .patches
                    .iter()
                    .filter_map(|(tile, patch)| {
                        let distance = crate::grid_utils::hex_distance_wrapped(
                            exp_pos,
                            *tile,
                            grid_width,
                            wrap_horizontal,
                        );
                        (distance <= cfg.replenish.reach_tiles
                            && crate::forage::patch_take_room(patch, DEFAULT_ESCAPEMENT_FLOOR)
                                > NOTHING_TO_GATHER)
                            .then_some((distance, tile.y, tile.x))
                    })
                    .min()
                    .map(|(_, y, x)| UVec2::new(x, y));
                let ground = stand.and_then(|tile| {
                    let entity = tile_registry.index(tile.x, tile.y)?;
                    let ground = tiles.get(entity).ok()?;
                    Some((tile, ground, food_modules.get(entity).ok()))
                });
                if let Some((tile, ground, module)) = ground {
                    // **What is actually growing here**, through the one `tile_flora_composition`
                    // seam (never `FloraConfig::composition` on a raw terrain), and the gather's
                    // season, which is the food module's — a tile carrying none offers no wild
                    // gather at all (`NO_FORAGE_SEASON`), exactly as on the resident Forage arm.
                    let composition =
                        tile_flora_composition(&flora, &labor.forage, ground, map_seed);
                    let seasonal = module.map_or(NO_FORAGE_SEASON, |module| {
                        crate::forage::gather_season(
                            module.seasonal_weight.max(0.0),
                            forage_registry.patch(tile),
                            crate::forage::wild_ground_refuses_gathering(
                                &ladder,
                                &labor.forage,
                                ground,
                                configs.food_sites.is_site(tile),
                            ),
                        )
                    });
                    let room = (low_buffer - cohort.stores.get(FOOD)).max(scalar_zero());
                    let patch = forage_registry
                        .patch_mut(tile)
                        .expect("the stand was just found in this registry");
                    // **The room converts to a collection bound, exactly as the roadside kill's
                    // does** ([`carry_room_biomass`]): the pack's remaining provisions inverted
                    // through this stand's own conversion rate, so a nearly-topped-up party draws
                    // less off the ground rather than gathering food it must drop.
                    //
                    // It rides the CREW'S THROUGHPUT because that is the only bound `forage_take`
                    // takes — the whole crew term is `workers × capacity × seasonal`, so capping
                    // the capacity caps the draw, and the take path stays the one the band uses.
                    let per_biomass = forage_provisions(
                        crate::fauna::ONE_UNIT_OF_BIOMASS,
                        patch_provisions_per_biomass_taking(
                            patch,
                            &composition,
                            &flora,
                            &labor.forage,
                            &TakeSelection::EVERYTHING,
                        ),
                        EXPEDITION_OUTPUT_MULTIPLIER,
                    );
                    let crew = workers as f32 * seasonal;
                    let capped_per_worker =
                        if per_biomass > NOTHING_TO_GATHER && crew > NOTHING_TO_GATHER {
                            per_worker_gather_biomass.min(room.to_f32() / per_biomass / crew)
                        } else {
                            NOTHING_TO_GATHER
                        };
                    // **What the crew took off the stand**, read either side of the take — the wear
                    // quantum below is biomass, not provisions.
                    let standing_before = patch.biomass;
                    let gathered = forage_take(
                        patch,
                        &composition,
                        workers as f32,
                        // **The restrained floor**, the same one the roadside kill takes at: a
                        // party replenishing on the march can never be the thing that ruins a
                        // stand.
                        DEFAULT_ESCAPEMENT_FLOOR,
                        // A ranging party carries home whatever the stand offers — it is eating,
                        // not choosing a crop.
                        &TakeSelection::EVERYTHING,
                        &labor.forage,
                        &flora,
                        EXPEDITION_OUTPUT_MULTIPLIER,
                        capped_per_worker,
                        seasonal,
                    );
                    let gathered_biomass = standing_before - patch.biomass;
                    if gathered > scalar_zero() {
                        // **By keeping class, off the stand's own basket** (#706) — the same
                        // decomposition the resident gather credits through.
                        cohort.stores.add_food_mix(&crate::forage::patch_food_mix(
                            patch,
                            &composition,
                            &flora,
                            &labor.forage,
                            &TakeSelection::EVERYTHING,
                            gathered,
                            keeping,
                        ));
                    }
                    // **The BASKETS are charged per USE, never per turn** — the biomass this crew
                    // actually took off the stand, the same quantum the resident Forage arm
                    // charges. Named by quantum rather than by item, so an item added to the
                    // ranging kit that wears per biomass gathered is charged here without editing
                    // this call, and a party whose kit carries no baskets gathered by hand and
                    // wears nothing.
                    if let Some(kit) = party_equipment.as_mut() {
                        kit.wear_kit(
                            &equipment_cfg,
                            &party_kit,
                            crate::equipment_config::WearQuantum::BiomassGathered,
                            gathered_biomass,
                        );
                    }
                }
            }
            // **Only a party the stand could not fill picks a fight.** Re-read rather than reusing
            // the test above: the gather may have topped the pack up, and a party that no longer
            // needs food does not kill for it.
            if cohort.stores.get(FOOD) < low_buffer {
                // First **edible** herd within replenish reach (not necessarily the closest —
                // `position` returns the first match).
                //
                // # ⛔ AN INEDIBLE HERD IS SKIPPED OUTRIGHT, NOT RANKED LAST (issue #373)
                //
                // This whole arm is triggered by the FOOD low-water mark and exists to feed the
                // party, so a quarry that pays no provisions cannot answer the question that was
                // asked. A starving party used to kill a wolf pack it could not eat — spending
                // casualties, spears and a herd to bank pelts — and then walk on still starving.
                // Materials are a byproduct of a food take here and never the reason for one; the
                // hunt verb remains the way to go after pelts deliberately.
                let in_range = herds.herds.iter().position(|herd| {
                    herd_hunt_yield(herd, &fauna).edible()
                        && crate::grid_utils::hex_distance_wrapped(
                            exp_pos,
                            herd.position(),
                            grid_width,
                            wrap_horizontal,
                        ) <= cfg.replenish.reach_tiles
                });
                if let Some(idx) = in_range {
                    // A scout only nibbles the sustainable surplus off passing game (the Sustain
                    // escapement), not the productive hunt the hunt verb runs. The room the scout has
                    // to top up with bounds its **collection** (invert `provisions_per_biomass`), so a
                    // nearly-topped-up scout takes fewer animals rather than killing one it has no
                    // room for.
                    //
                    // **A scout can still waste** — one worker cannot carry a whole aurochs, and it
                    // does not get to half-kill one. Nothing reports that waste (a scout keeps no
                    // per-source yield row), which is honest as far as it goes: an opportunistic
                    // roadside kill is exactly where a party leaves most of the carcass.
                    let room = (low_buffer - cohort.stores.get(FOOD)).max(scalar_zero());
                    // The **species'** food rate, not the global one — and edible by
                    // construction (the search above), so the room really does invert into a
                    // finite biomass collection rather than [`NO_CARRY_BOUND`].
                    let scout_yield = herd_hunt_yield(&herds.herds[idx], &fauna);
                    let carry_room = carry_room_biomass(room, &scout_yield);
                    // The quarry's mass, read before the mutable borrow — a mass-bounded weapon is
                    // only a weapon against animals it can hold, so the party's attack tier waits
                    // for it exactly as the resident band's does.
                    let scout_quarry_mass = herds.herds[idx].body_mass;
                    // Composed BEFORE the mutable borrow — the seed reads the herd's id, and the
                    // take needs the herd mutably.
                    let seed = fauna::retreat_seed(
                        sim_config.map_seed,
                        tick.0,
                        &herds.herds[idx].id,
                        workers,
                    );
                    let outcome = hunt_take(
                        &mut herds.herds[idx],
                        workers as f32,
                        // A scout's roadside kill is a **restrained** one: it stops at the food peak,
                        // the same floor a fresh assignment gets, so replenishing on the march can
                        // never be the thing that ruins a herd.
                        DEFAULT_ESCAPEMENT_FLOOR,
                        per_worker_biomass,
                        &party_for(scout_quarry_mass),
                        &fauna,
                        carry_room,
                        crate::combat_config::live_hunt_draw(hold_hunts, seed),
                    );
                    let take = outcome.take;
                    // **A roadside kill wears the scout's kit like any other** — the hunting kit per
                    // animal killed, the SLED per biomass hauled (`.claude/rules/core_sim/equipment.md`:
                    // wear tracks USE, never turns elapsed). No baskets: nothing was gathered.
                    // Each charge gated on the predicate that chose its own tier: a party using
                    // no spears blunts none, and a party dragging by hand wears no sled.
                    if let Some(kit) = party_equipment.as_mut() {
                        // **Named by QUANTUM, not by item.** Every item in the party's kit that
                        // wears per biomass hauled is charged for the haul — so an item added to a
                        // kit is charged here without editing this call, and an item the kit does
                        // not carry is never charged at all.
                        //
                        // **The WEAPON is charged per crew, for the blows it landed** — a run that
                        // could not clear the quarry's defence swung at nothing and pays nothing.
                        outcome.fight.charge_strike_wear(kit, &equipment_cfg);
                        kit.wear_kit(
                            &equipment_cfg,
                            &party_kit,
                            crate::equipment_config::WearQuantum::BiomassHauled,
                            take.carried,
                        );
                    }
                    // A scout that picked a fight it could not win still pays for it. Gated on a
                    // **death**, like the resident band's line: the hunt's baseline injury risk
                    // (§4.6) makes `casualties.any()` true on every engagement.
                    if outcome.fight.casualties.killed > fauna::NO_DEATHS_TO_REPORT {
                        cohort.apply_combat_casualties(scalar_from_f32(
                            outcome.fight.casualties.killed,
                        ));
                    }
                    cohort.apply_wounded(
                        scalar_from_f32(outcome.fight.casualties.wounded),
                        scalar_zero(),
                        crate::wounds::wound_clock(combat_config.war.wound_heal_turns),
                    );
                    // **A roadside kill is a hunt and reports as one** (§6.6) — it engages animals,
                    // wastes what one scout cannot haul, and hurts people, and none of that was
                    // visible anywhere before the report existed.
                    if let Some(entry) = hunt_report_event(
                        tick.0,
                        faction,
                        &fauna
                            .species_by_display(&herds.herds[idx].species)
                            .map(|def| def.display_name.clone())
                            .unwrap_or_else(|| herds.herds[idx].species.clone()),
                        &outcome,
                    ) {
                        event_log.push(entry);
                    }
                    // The food tops the pack up to `room`.
                    let landed = scout_yield.apply(take.carried, EXPEDITION_OUTPUT_MULTIPLIER);
                    let provisions = scalar_from_f32(landed.provisions);
                    let added = provisions.min(room);
                    if added > scalar_zero() {
                        // Into the quarry's own keeping class (#706).
                        let class = fauna
                            .keeping_for(&herds.herds[idx].species)
                            .unwrap_or(&keeping.kill_fallback_class);
                        cohort.stores.add_food(class, added);
                    }
                    // **The MATERIAL account of the same roadside kill** — a scout's kill is skinned
                    // as well as butchered. Off `take.carried`, like the food above it and like
                    // every resident seam: you cannot tan a hide you left on the range, so a scout
                    // that hauled nothing banks nothing. The hides are a **byproduct** of a food
                    // take and never the reason for one — the search above never reaches an
                    // inedible herd (#373).
                    crate::materials_config::credit_material_yield(
                        &mut cohort.stores,
                        &materials_cfg,
                        fauna.hunt_materials_for(&herds.herds[idx].species),
                        take.carried,
                        EXPEDITION_OUTPUT_MULTIPLIER,
                    );
                }
            }
        }

        // ---- Phase machine ----
        match expedition.phase {
            // **A scout carrying a pack walks its chosen stranger down and hands the pack over**
            // (stage 1). It takes the shipment's arrival rule through the same helper: the aim
            // follows the stranger only while the party sees it, arrival is comm-range proximity
            // with the stranger in sight, and a stranger lost before arrival leaves the order
            // unspent and the scouting resumed.
            ExpeditionPhase::Outbound | ExpeditionPhase::AwaitingOrders
                if expedition.scout_pack.target.is_some()
                    && matches!(mission, ExpeditionMission::Scout) =>
            {
                let stranger = expedition
                    .scout_pack
                    .target
                    .expect("this arm is gated on a chosen stranger");
                let step = resident_positions
                    .get(&stranger)
                    .map(|&(host_entity, host_pos)| {
                        (
                            host_entity,
                            steer_toward_target(
                                &mut expedition.aim,
                                exp_pos,
                                host_pos,
                                false,
                                sees_target,
                                comm_range,
                                &party_ground,
                            ),
                        )
                    });
                // **No way to where the stranger was, and no stranger in sight**: the walk ended as
                // near as the party can get, so there is nothing left to follow.
                let given_up = !sees_target
                    && configs
                        .turn_walks
                        .as_deref()
                        .and_then(|walks| walks.0.get(&entity))
                        .is_some_and(|walk| walk.blocked);
                let step = step.map(|(host, step)| match step {
                    TargetStep::Walk(_) if given_up => (host, TargetStep::NotFound),
                    step => (host, step),
                });
                match step {
                    Some((_, TargetStep::Walk(aim))) => {
                        expedition.phase = ExpeditionPhase::Outbound;
                        commands
                            .entity(entity)
                            .insert(BandTravel::heading(travel, aim));
                    }
                    Some((host_entity, TargetStep::Arrived)) => {
                        let receiver_faction = bands
                            .get(host_entity)
                            .ok()
                            .map(|(_, host, ..)| host.faction);
                        let posted = match (
                            home_band_id,
                            party_band,
                            receiver_faction,
                            configs.dealings.pending.is_some(),
                        ) {
                            (Some(sender_band), Some(party), Some(receiver), true) => {
                                post_scout_handover(
                                    &mut expedition,
                                    &mut configs.dealings,
                                    &mut event_log,
                                    ScoutHandover {
                                        entity,
                                        faction,
                                        sender_band,
                                        party,
                                        party_workers: cohort.work_pool(),
                                        receiver,
                                        receiver_band: stranger,
                                        current_turn,
                                    },
                                );
                                true
                            }
                            _ => false,
                        };
                        if posted {
                            commands.entity(entity).remove::<BandTravel>();
                        } else {
                            // Nobody to hand it to (no book, or the stranger cannot be resolved):
                            // the order is not spent; the scout goes back to its scouting.
                            drop_the_stranger(
                                &mut expedition,
                                exp_pos,
                                &mut commands,
                                entity,
                                travel,
                            );
                        }
                    }
                    // Out of sight before arrival, or gone: the order is NOT spent.
                    Some((_, TargetStep::NotFound)) | None => {
                        drop_the_stranger(&mut expedition, exp_pos, &mut commands, entity, travel);
                    }
                }
            }
            ExpeditionPhase::Outbound if mission.destination_band().is_some() => {
                // **A shipment walks its destination down and hands the cargo over.** It reuses the
                // scout's `Outbound` and the shared `Returning`; there is deliberately no trade
                // phase, because the party does exactly two things — carry the goods there, walk
                // home — and both already have a phase.
                //
                // The destination resolves here by construction: the guard above turned the party
                // for home if it did not.
                let destination = mission
                    .destination_band()
                    .expect("this arm is gated on a trade mission");
                if let Some(&(host_entity, host_pos)) = resident_positions.get(&destination) {
                    // **THE PARTY AIMS AT WHAT ITS PEOPLE KNOW**, not at the destination's live tile
                    // unconditionally: bands are nomadic, so the aim follows the band only while the
                    // sender knows where it is (its own people, or in the party's sight).
                    let own_people = bands
                        .get(host_entity)
                        .ok()
                        .is_some_and(|(_, host_cohort, ..)| host_cohort.faction == faction);
                    match steer_toward_target(
                        &mut expedition.aim,
                        exp_pos,
                        host_pos,
                        own_people,
                        sees_target,
                        comm_range,
                        &party_ground,
                    ) {
                        TargetStep::Walk(aim) => {
                            commands
                                .entity(entity)
                                .insert(BandTravel::heading(travel, aim));
                        }
                        TargetStep::NotFound => {
                            expedition.phase = ExpeditionPhase::Returning;
                            event_log.push(CommandEventEntry::new(
                                current_turn,
                                CommandEventKind::ExpeditionRecalled,
                                faction,
                                format!(
                                "Trade party found no sign of {} — returning home with its cargo",
                                mission.destination_display()
                            ),
                                Some(format!(
                                    "status=returning reason={} destination={} expedition={}",
                                    DESTINATION_NOT_FOUND_MID_TRADE,
                                    destination.0,
                                    entity.to_bits()
                                )),
                            ));
                        }
                        TargetStep::Arrived => {
                            // **ARRIVAL IS NOT RE-GATED ON THE TIE.** If the connection decayed to
                            // nothing while the party walked, the shipment still lands: the party is
                            // standing in their camp, and presence beats the ledger. The tie gates the
                            // *launch* — deciding to send goods to a people you have no dealings with —
                            // and that decision was made turns ago.
                            //
                            // **The receiver's standing answer decides whether it lands NOW.** A
                            // shipment it covers lands exactly as it always has; every other one waits
                            // as a pending dealing the receiving people answers
                            // (`crate::dealings`). The only thing this arm reads of the receiver is
                            // its people and its standing answer.
                            let receiver_faction = bands
                                .get(host_entity)
                                .ok()
                                .map(|(_, host, ..)| host.faction);
                            // **A DELIVERY BETWEEN KIN TEACHES MESSENGERS** (`messengers.rs`): a
                            // shipment or envoy that arrives at a band of its OWN people is credited
                            // per tile walked, launch tile to arrival tile - whatever then becomes
                            // of its cargo.
                            if receiver_faction == Some(faction) {
                                if let (Some(launch), Some(discovery)) =
                                    (expedition.launch_tile, configs.discovery.as_deref_mut())
                                {
                                    let mut unrecorded =
                                        crate::knowledge_practice::KnowledgePracticeThisTurn::default();
                                    crate::messengers::credit_trip_lesson(
                                        &ladder.knowledge,
                                        faction,
                                        home_band_id,
                                        crate::grid_utils::hex_distance_wrapped(
                                            launch,
                                            host_pos,
                                            grid_width,
                                            wrap_horizontal,
                                        ),
                                        discovery,
                                        configs.practice.as_deref_mut().unwrap_or(&mut unrecorded),
                                    );
                                }
                            }
                            // A dealing needs both ends' durable ids; a hand-rolled world without
                            // the resource, or a party with no id, keeps the direct hand-over.
                            // **An agreed trade settles by its own terms**, never through the
                            // standing answer and never as a pending item: both legs were named
                            // before the party left.
                            // **A treaty's standing bundles settle what they cover**, ahead of the
                            // shipment's own terms, between two peoples only (a same-people
                            // shipment never reads treaties). What they leave follows the terms.
                            let bundles_consumed_cargo = match (
                                mission.shipment_terms(),
                                receiver_faction,
                                configs.treaties.as_deref(),
                            ) {
                                (
                                    Some(ShipmentTerms::Gift | ShipmentTerms::Offer),
                                    Some(receiver),
                                    Some(treaties),
                                ) if receiver != faction => {
                                    let covered = settle_treaty_bundles(
                                        &mut expedition,
                                        &mut bands,
                                        &mut configs.dealings,
                                        treaties,
                                        &mut event_log,
                                        BundleArrival {
                                            entity,
                                            host_entity,
                                            destination,
                                            faction,
                                            receiver,
                                            home_band_id,
                                            party_band,
                                            carry: &cfg.carry,
                                            materials: &materials_cfg,
                                            current_turn,
                                        },
                                    );
                                    covered && expedition.cargo.is_empty_of_goods()
                                }
                                _ => false,
                            };
                            let envoy_errand = match mission.shipment_terms() {
                                Some(ShipmentTerms::Envoy {
                                    errand: crate::warn_dealings::EnvoyErrand::Treaty(proposed),
                                    ..
                                }) => Some(proposed.clone()),
                                _ => None,
                            };
                            let agreed = match mission.shipment_terms() {
                                Some(ShipmentTerms::Agreed {
                                    agreed_return,
                                    dealing,
                                }) => Some((agreed_return.clone(), *dealing)),
                                _ => None,
                            };
                            let default_terms = ShipmentTerms::default();
                            let post_as = match (
                                agreed.is_none(),
                                home_band_id,
                                party_band,
                                receiver_faction,
                                configs.dealings.pending.is_some(),
                            ) {
                                (true, Some(sender_band), Some(party), Some(receiver), true)
                                    if !crate::dealings::standing_answer_covers(
                                        mission.shipment_terms().unwrap_or(&default_terms),
                                        faction,
                                        receiver,
                                        configs.hospitality.as_deref(),
                                    ) =>
                                {
                                    Some((sender_band, party, receiver))
                                }
                                _ => None,
                            };
                            let hostile_arrival =
                                receiver_faction.is_some_and(|receiver| {
                                    !mission.passes_hostile_camp()
                                        && configs.dealings.hostilities.as_deref().is_some_and(
                                            |found| found.is_hostile(faction, receiver),
                                        )
                                });
                            if hostile_arrival {
                                // **Hostility closed the camp's door**: nothing is posted, the party
                                // walks home with whatever it carried.
                                expedition.phase = ExpeditionPhase::Returning;
                            } else if let Some(proposed) = envoy_errand {
                                // **An envoy posts its treaty proposal and waits in the camp** for
                                // the answer. A world without the book (or a party without ids)
                                // turns for home with nothing to say.
                                match (
                                    home_band_id,
                                    party_band,
                                    receiver_faction,
                                    configs.dealings.pending.is_some(),
                                ) {
                                    (Some(sender_band), Some(party), Some(receiver), true) => {
                                        let wait = configs.dealings.offer_wait_turns();
                                        crate::dealings::post_envoy_proposal(
                                            configs
                                                .dealings
                                                .pending
                                                .as_deref_mut()
                                                .expect("gated on the book above"),
                                            &mut event_log,
                                            current_turn,
                                            wait,
                                            &crate::dealings::DealingEnds {
                                                sender_faction: faction,
                                                sender_band,
                                                receiver_faction: receiver,
                                                receiver_band: destination,
                                            },
                                            party,
                                            cohort.work_pool(),
                                            &proposed,
                                        );
                                        expedition.phase = ExpeditionPhase::AwaitingOrders;
                                        expedition.announced = true;
                                        commands.entity(entity).remove::<BandTravel>();
                                    }
                                    _ => expedition.phase = ExpeditionPhase::Returning,
                                }
                            } else if matches!(
                                mission.shipment_terms(),
                                Some(ShipmentTerms::Envoy { .. })
                            ) {
                                // **A demand, a stay offer or a peace envoy stands in the camp**;
                                // `warn_dealings::post_arrived_envoys` posts it this same turn,
                                // after rechecking what it was sent about.
                                expedition.phase = ExpeditionPhase::AwaitingOrders;
                                expedition.announced = true;
                                commands.entity(entity).remove::<BandTravel>();
                            } else if let Some(ShipmentTerms::StayPayment { contract }) =
                                mission.shipment_terms()
                            {
                                settle_stay_payment(
                                    &mut expedition,
                                    &mut bands,
                                    &mut configs.dealings,
                                    &mut event_log,
                                    StayArrival {
                                        host_entity,
                                        destination,
                                        faction,
                                        receiver: receiver_faction,
                                        home_band: home_band_id,
                                        party_band,
                                        contract: *contract,
                                        current_turn,
                                    },
                                    &crate::warn_off::HerdNames::from_registry(Some(&herds)),
                                );
                            } else if bundles_consumed_cargo {
                                // Everything the party carried was a bundle's: the payment rides
                                // home with it.
                                expedition.phase = ExpeditionPhase::Returning;
                            } else if let (Some((agreed_return, dealing)), Some(receiver)) =
                                (agreed, receiver_faction)
                            {
                                settle_agreed_trade(
                                    &mut expedition,
                                    &mut bands,
                                    &mut configs.dealings,
                                    &mut event_log,
                                    AgreedArrival {
                                        entity,
                                        host_entity,
                                        destination,
                                        faction,
                                        receiver,
                                        home_band_id,
                                        party_band,
                                        agreed_return,
                                        dealing,
                                        carry: &cfg.carry,
                                        materials: &materials_cfg,
                                        current_turn,
                                    },
                                );
                            } else if let Some((sender_band, party, receiver)) = post_as {
                                let wait = configs.dealings.offer_wait_turns();
                                let manifest = crate::dealings::manifest(&expedition.cargo);
                                let dealing = configs
                                    .dealings
                                    .pending
                                    .as_deref_mut()
                                    .expect("post_as is only Some when the resource is present")
                                    .post(crate::dealings::Dealing {
                                        // Assigned by the book.
                                        id: crate::dealings::DealingId::default(),
                                        kind: crate::dealings::DealingKind::Offer,
                                        sender_faction: faction,
                                        sender_band,
                                        receiver_faction: receiver,
                                        receiver_band: destination,
                                        party: Some(party),
                                        party_workers: cohort.work_pool(),
                                        goods_sent: expedition.cargo.clone(),
                                        goods_asked: crate::LocalStore::new(),
                                        agreement: None,
                                        treaty: None,
                                        warn: None,
                                        posted_turn: current_turn,
                                        expires_turn: current_turn + u64::from(wait),
                                    });
                                // The party stands in their camp until the answer.
                                expedition.phase = ExpeditionPhase::AwaitingOrders;
                                expedition.announced = true;
                                commands.entity(entity).remove::<BandTravel>();
                                crate::dealings::push_posted_events(
                                    &mut event_log,
                                    current_turn,
                                    dealing,
                                    &crate::dealings::DealingEnds {
                                        sender_faction: faction,
                                        sender_band,
                                        receiver_faction: receiver,
                                        receiver_band: destination,
                                    },
                                    &manifest,
                                    entity.to_bits(),
                                );
                            } else if receiver_faction.is_some() {
                                let carried_materials = materials_carried(&expedition.cargo);
                                let delivered_lines =
                                    crate::dealings::GoodsLines::from_store(&expedition.cargo);
                                // **The sender, named on the host's row** — the band that outfitted the
                                // party, in the party's own faction (a party is its home band's people).
                                let sender =
                                    home_band_id.map(|band| TransferCounterparty { band, faction });
                                let landed = bands.get_mut(host_entity).ok().map(
                                    |(_, mut host, _, _, allocation, _, _)| {
                                        land_cargo_at_band(
                                            &mut expedition.cargo,
                                            &mut host,
                                            allocation.map(|allocation| allocation.into_inner()),
                                            sender,
                                            party_band,
                                        )
                                    },
                                );
                                if let (Some(_), Some(sender_band), Some(receiver)) =
                                    (landed.as_ref(), home_band_id, receiver_faction)
                                {
                                    configs.dealings.record(
                                        &crate::trade_history::TradeFacts {
                                            turn: current_turn,
                                            dealing: None,
                                            shipper_faction: faction,
                                            shipper_band: sender_band,
                                            other_faction: receiver,
                                            other_band: destination,
                                            sent: delivered_lines,
                                            back: crate::dealings::GoodsLines::default(),
                                        },
                                        crate::trade_history::TradeEnd::Gift,
                                    );
                                }
                                if let Some(landed) = landed {
                                    let (moved, moved_fodder) = (landed.food, landed.fodder);
                                    event_log.push(CommandEventEntry::new(
                                        current_turn,
                                        CommandEventKind::TradeDelivered,
                                        faction,
                                        format!(
                                            "Trade party delivered {} to {}",
                                            describe_haul(
                                                moved.to_i64_whole(),
                                                moved_fodder.to_i64_whole(),
                                                carried_materials
                                            ),
                                            mission.destination_display()
                                        ),
                                        Some(format!(
                                            "status=delivered destination={} fodder={} \
                                             materials={:.*} expedition={}",
                                            destination.0,
                                            moved_fodder.to_i64_whole(),
                                            HAUL_MATERIAL_DECIMALS,
                                            carried_materials,
                                            entity.to_bits()
                                        )),
                                    ));
                                    // One-way: the party walks home empty. A priced return comes
                                    // only from a pending dealing the receiver accepts.
                                    expedition.phase = ExpeditionPhase::Returning;
                                }
                            }
                        }
                    }
                }
            }
            ExpeditionPhase::Outbound if mission.host_band().is_some() => {
                // **A stationed party walks toward what its people KNOW of its host, and stays.**
                // The aim follows the host's live tile only while the sender knows where it is (its
                // own people, or in the party's sight this turn); arrival is the comm-range
                // proximity a shipment uses, and additionally needs the host in sight. The host is
                // resolvable here by construction: the guard above turned the party for home if it
                // was not.
                let host = mission
                    .host_band()
                    .expect("this arm is gated on a station mission");
                if let Some(&(host_entity, host_pos)) = resident_positions.get(&host) {
                    let own_people = bands
                        .get(host_entity)
                        .ok()
                        .is_some_and(|(_, host_cohort, ..)| host_cohort.faction == faction);
                    let step = steer_toward_target(
                        &mut expedition.aim,
                        exp_pos,
                        host_pos,
                        own_people,
                        sees_target,
                        comm_range,
                        &party_ground,
                    );
                    if let TargetStep::Walk(aim) = step {
                        commands
                            .entity(entity)
                            .insert(BandTravel::heading(travel, aim));
                    }
                    if matches!(step, TargetStep::NotFound) {
                        expedition.phase = ExpeditionPhase::Returning;
                        event_log.push(CommandEventEntry::new(
                            current_turn,
                            CommandEventKind::ExpeditionRecalled,
                            faction,
                            format!(
                                "Party found no sign of {} — returning home",
                                mission.host_display()
                            ),
                            Some(format!(
                                "status=returning reason={} host={} expedition={}",
                                HOST_NOT_FOUND_MID_POST,
                                host.0,
                                entity.to_bits()
                            )),
                        ));
                    }
                    if matches!(step, TargetStep::Arrived) {
                        expedition.phase = ExpeditionPhase::Stationed;
                        event_log.push(CommandEventEntry::new(
                            current_turn,
                            CommandEventKind::ExpeditionArrived,
                            faction,
                            format!("Party stationed with {}", mission.host_display()),
                            Some(format!(
                                "status=stationed host={} expedition={}",
                                host.0,
                                entity.to_bits()
                            )),
                        ));
                    }
                }
            }
            ExpeditionPhase::Stationed => {
                // **It stays, and follows.** The host's live tile is chased every turn so the party
                // is wherever the host camps; standing on it, there is nothing to walk.
                if let Some(&(_, host_pos)) = mission
                    .host_band()
                    .and_then(|host| resident_positions.get(&host))
                {
                    if !crate::movement::at_target(&party_ground, exp_pos, host_pos) {
                        commands
                            .entity(entity)
                            .insert(BandTravel::heading(travel, host_pos));
                    }
                }
            }
            ExpeditionPhase::Outbound => {
                // Scout arrived when `advance_band_movement` (earlier this turn) removed the travel
                // order → awaiting orders (the decision point) + a one-shot feed line.
                //
                // **A scout whose handover is over picks its scouting back up**: the destination
                // it was walking to when it turned (or the tile it stood on) is still recorded,
                // and it walks there before it stops.
                let resume = if travel.is_none() {
                    expedition.scout_pack.resume.take()
                } else {
                    None
                };
                if let Some(resume) = resume.filter(|resume| *resume != exp_pos) {
                    commands
                        .entity(entity)
                        .insert(BandTravel::heading(travel, resume));
                } else if travel.is_none() && expedition.scout_pack.follow.is_none() {
                    // (A scout shadowing an army stays out: `war::follow_armies` re-aims it.)
                    expedition.phase = ExpeditionPhase::AwaitingOrders;
                    if !expedition.announced {
                        event_log.push(CommandEventEntry::new(
                            current_turn,
                            CommandEventKind::ExpeditionArrived,
                            faction,
                            format!(
                                "Expedition reached ({}, {}) — awaiting orders",
                                exp_pos.x, exp_pos.y
                            ),
                            Some(format!("status=awaiting expedition={}", entity.to_bits())),
                        ));
                        expedition.announced = true;
                    }
                }
            }
            ExpeditionPhase::AwaitingOrders => {
                // Wait — a `move_band` order flips the party back to Outbound (server-side hook).
            }
            ExpeditionPhase::Returning => {
                // **There is nowhere left to walk to when the home band cannot be resolved**, so an
                // orphan folds back where it stands rather than waiting for a rendezvous that can
                // never happen. `near_home` answers "am I close enough to hand things over?" and
                // `home_pos` answers "is there anyone to hand them to?"; reading only the first left
                // an orphan permanently `false` on the fold-back **and** on the retarget below,
                // stranding a live party on the map for the rest of the game with its workers,
                // pack and pelts held out of the economy. The fold-back already handles a missing
                // home (the haul is simply lost, exactly as its carried food is) — it was merely
                // unreachable.
                if near_home || home_pos.is_none() {
                    // Close enough to run home: fold workers + carried food back in (after the scout
                    // flush above, so the final findings reported), then despawn.
                    // **The other half of the haul goes into the SAME store as the meat** — the
                    // party's material batches move into the home band's store, the last chance
                    // before the party despawns and its pack goes with it. No home band left to
                    // receive them means the haul is simply lost, exactly as the carried food is.
                    let mut banked_materials = 0.0;
                    if let Ok((_, mut home, _, _, allocation, _, home_gear)) =
                        bands.get_mut(expedition.home_band)
                    {
                        // **The undelivered shipment comes home too** — a party that turned back
                        // because its destination could not be resolved is still carrying real
                        // goods, and they settle into the band that sent them.
                        // **And the kit it carried goes back on the band's shelf**, worn as it is.
                        let mut exchange = std::mem::take(&mut expedition.exchange_return);
                        let mut unpaid = std::mem::take(&mut expedition.unpaid_return);
                        let fold = fold_party_into_band(
                            &mut cohort,
                            &mut expedition.cargo,
                            &mut exchange,
                            &mut unpaid,
                            &mut home,
                            PartyGear {
                                party: party_equipment.as_deref_mut(),
                                home: home_gear.map(|gear| gear.into_inner()),
                            },
                        );
                        banked_materials = fold.materials;
                        // The pack and the cargo landing in the band's larder is food crossing from
                        // a party into a band, which is neither income nor consumption. A party
                        // carried it, so the arm is `TransferLink::Route` whatever its mission was.
                        // The cause splits by store: the pack is [`TransferCause::PartyHome`], the
                        // band's own people coming back; undelivered cargo is
                        // [`TransferCause::ShipmentReturned`], naming the destination it never
                        // reached.
                        if let Some(mut allocation) = allocation {
                            fold.book_home(
                                &mut allocation,
                                party_band,
                                expedition.cargo_counterparty(),
                                expedition.returning_cargo_cause(),
                            );
                        }
                    }
                    // **An envoy's people learn the answer now, and only now** — the party carried
                    // it home. A counter the receiving people asked for rides with it into the book.
                    if let (
                        Some(ShipmentTerms::Envoy {
                            errand,
                            outcome: Some(outcome),
                        }),
                        Some(sender_band),
                        Some(destination),
                    ) = (mission.shipment_terms(), home_band_id, mission.consignee())
                    {
                        let wait = configs.dealings.offer_wait_turns();
                        crate::dealings::report_envoy_home(
                            &mut event_log,
                            configs.dealings.pending.as_deref_mut(),
                            current_turn,
                            wait,
                            &crate::dealings::DealingEnds {
                                sender_faction: faction,
                                sender_band,
                                receiver_faction: destination.faction,
                                receiver_band: destination.band,
                            },
                            errand,
                            outcome,
                            &crate::warn_off::HerdNames::from_registry(Some(&herds)),
                        );
                    }
                    event_log.push(expedition_returned_event(
                        current_turn,
                        faction,
                        exp_pos,
                        banked_materials,
                        entity,
                    ));
                    commands.entity(entity).despawn();
                } else if let Some(home) = home_pos {
                    // Chase the band's live tile each turn (retargets any stale travel order).
                    commands
                        .entity(entity)
                        .insert(BandTravel::heading(travel, home));
                }
            }
        }
    }
}

/// A detached party's take applies **no** productivity multiplier: a detached party is not a
/// band, so it carries no morale/discontent output modifier (unlike the band Hunt arm, which passes
/// `output_multiplier(cohort, ..)`). Named so the forecast and the take can't disagree.
const EXPEDITION_OUTPUT_MULTIPLIER: f32 = 1.0;

/// **"There is nothing here to gather"** — the zero the replenish gather measures three of its
/// terms against: the stand's room above the floor, what one unit of its biomass converts to in
/// food, and the crew term (`workers × seasonal`) that would carry it home.
///
/// One constant for three tests because they state the same thing in three units: any of them at
/// zero means the gather cannot pay, so the party leaves the stand untouched and falls through to
/// the hunt arm. It is deliberately **not** [`NO_FORAGE_SEASON`] — that names one *input* being
/// absent, while this is the outcome the three share.
const NOTHING_TO_GATHER: f32 = 0.0;

/// **No carry bound at all**, the sentinel [`fauna::quantise_animal_take`] reads as *"the pack cannot
/// be the thing that stops this"*.
///
/// It has exactly **one** meaning on the expedition path — an **INEDIBLE** quarry, whose
/// `provisions_per_biomass` is `0`, so there is no *food* pack to fill and nothing may divide through
/// the rate (`YieldAccounts::ratio_axis`'s rule: never convert through a component you have not
/// established is positive). That is a fact about the **product**.
///
/// **It is never an INTENSITY fact.** When a party stops engaging and how much it can haul are
/// separate questions ([`fauna::EngagementStop`]).
const NO_CARRY_BOUND: f32 = f32::INFINITY;

/// **The biomass a party still has room to haul home** — the one conversion from pack room to a
/// carry bound, used by the scout's roadside kill.
///
/// `room` is the pack's remaining **provisions**; the species' own `provisions_per_biomass` inverts
/// it into the biomass that fits, so a nearly-full pack kills fewer animals rather than slaughtering
/// one it cannot seat. An inedible quarry answers [`NO_CARRY_BOUND`] — see there for why that is the
/// only case that does.
fn carry_room_biomass(room: Scalar, hunt_yield: &HuntYield) -> f32 {
    if hunt_yield.edible() {
        room.max(scalar_zero()).to_f32() / hunt_yield.provisions_per_biomass
    } else {
        NO_CARRY_BOUND
    }
}

/// **How much material a party is carrying, summed over every batch** — the *"is the pack really
/// empty"* reading, and the second half of a haul's prose.
///
/// It is a bare total across materials on purpose: the question it answers is whether the party is
/// bringing anything home at all, and for that a hare pelt and a mammoth hide are both *something*.
/// Nothing downstream of it makes a quality claim — the batches themselves carry the readings, and
/// they move home unaveraged ([`crate::LocalStore::drain_materials_into`]).
///
/// It replaced `Expedition::carried_trade`, the retired scalar that banked the same haul as a number
/// (arc #527).
fn materials_carried(store: &crate::LocalStore) -> f32 {
    store
        .materials()
        .flat_map(|(_, batches)| batches.values())
        .fold(scalar_zero(), |total, batch| total + batch.amount)
        .to_f32()
}

/// **What a hand-over put into the receiving band's store** — food and hay as amounts; the
/// materials are summed here only for the feed line's prose, never as a stored figure.
pub struct LandedCargo {
    pub food: Scalar,
    pub fodder: Scalar,
}

/// **THE hand-over — one routine for a shipment landing on arrival and for a pending offer being
/// accepted**, so the two cannot book a delivery differently.
///
/// Everything the cargo holds moves into the host's own store: the food class by class (#706), the
/// hay into the host's own hay account, and every material batch at the reading it was loaded with.
/// The receiving half is [`TransferCause::ShipmentIn`] on the route arm, naming the sender; the
/// sending half was booked at launch as `ShipmentOut`. Hay books on its own ledger, never the food
/// one — `book_crossing` routes each key to its account.
pub fn land_cargo_at_band(
    cargo: &mut crate::LocalStore,
    host: &mut PopulationCohort,
    allocation: Option<&mut LaborAllocation>,
    sender: Option<TransferCounterparty>,
    party_band: Option<BandId>,
) -> LandedCargo {
    let carried_food = cargo.get(FOOD);
    let carried_fodder = cargo.get(FODDER);
    // The shipment lands class by class (#706): the host receives the flesh, greens and grain that
    // were loaded, not a classless total.
    let moved_mix = cargo.take_food_mix(carried_food);
    host.stores.add_food_mix(&moved_mix);
    let moved = moved_mix.total();
    // The hay lands in the host's OWN hay account — a second key on the same store, so the
    // hand-over is the food hand-over verbatim and the two never convert on the way in.
    let moved_fodder = cargo.take(FODDER, carried_fodder);
    if moved_fodder > scalar_zero() {
        host.stores.add(FODDER, moved_fodder);
    }
    // Batch by batch into the HOST's store — the shipment's ratings are what make it a shipment of
    // goods rather than of a number, so two ratings of one material arrive as two batches.
    let moved_materials = cargo.drain_materials_into(&mut host.stores);
    if let Some(allocation) = allocation {
        for (commodity, amount) in [(FOOD, moved), (FODDER, moved_fodder)] {
            allocation.book_crossing(
                TransferCrossing::goods(
                    commodity,
                    TransferDirection::In,
                    TransferCause::ShipmentIn,
                    amount.to_f32(),
                )
                .with_counterparty(sender)
                .with_party(party_band),
            );
        }
        allocation.book_material_draws(
            &moved_materials,
            TransferDirection::In,
            TransferCause::ShipmentIn,
            sender,
            party_band,
        );
    }
    LandedCargo {
        food: moved,
        fodder: moved_fodder,
    }
}

/// **THE fold-back — the one settlement routine for a party that has come home**, shared by the
/// `Returning` arm of [`advance_expeditions`] and by an at-home `recall_expedition`, which cancels a
/// party where it stands rather than sending it on a round trip it never started.
///
/// Everything the party holds goes back into the band it was drawn from: its `working` returns to
/// the band's pool, the leftover pack lands in the band's larder, and its material batches move into
/// that **same** store. Returns how much material came home, for the feed line.
///
/// The pack is read rather than emptied: the caller despawns the party immediately after, so writing
/// it back to zero would only be bookkeeping for a corpse. The **materials** are genuinely drained,
/// because a batch carries a characteristic vector and "hand it over" is a move rather than a copy of
/// a number. **Two call sites, one routine** — the two paths differ only in *when* they fire, never
/// in what a homecoming pays.
///
/// **`cargo` is the UNDELIVERED SHIPMENT, and it settles here too.** A trade party turned back
/// because its destination could not be resolved — or cancelled in camp before it ever left — is
/// still holding real goods, and the one thing a homecoming must not do is quietly destroy them. It
/// is a *separate* store from the pack on the way out (a hungry party must not eat its own
/// shipment); on the way in, both land in the same band store, which is where the distinction stops
/// mattering.
///
/// ⛔ **THE GUARANTEE COVERS ALL THREE ACCOUNTS — food, FODDER and materials.** A shipment's manifest
/// takes hay lines, so a homecoming that settled only the first and the third would silently destroy
/// the bales: every account the load path can fill, this path has to empty.
///
/// **The two stores land together but are REPORTED apart** ([`FoldBack`]'s `pack_*` / `cargo_*`
/// fields): the pack is the band's own party coming home, the cargo is a shipment that never
/// arrived, and the ledger books them under different causes ([`FoldBack::book_home`]).
pub fn fold_party_into_band(
    party: &mut PopulationCohort,
    cargo: &mut crate::LocalStore,
    exchange: &mut crate::LocalStore,
    unpaid: &mut crate::LocalStore,
    home: &mut PopulationCohort,
    gear: PartyGear<'_>,
) -> FoldBack {
    gear.hand_back();
    home.working += party.working;
    // The party's wounded come home with their clocks, and what wounds left on its people.
    let wounds = std::mem::take(&mut party.wounds);
    home.wounds.absorb(&wounds);
    // The pack lands class by class (#706) — read, not emptied, for the reason above.
    let leftover_mix = party.stores.food().clone();
    home.stores.add_food_mix(&leftover_mix);
    let leftover = leftover_mix.total();
    // The cargo's food is genuinely taken rather than read: unlike the pack, the caller may hold the
    // party a moment longer, and a shipment counted twice is a shipment invented.
    let undelivered_mix = cargo.take_food_mix(cargo.get(FOOD));
    home.stores.add_food_mix(&undelivered_mix);
    let undelivered = undelivered_mix.total();
    // And the hay, on the same take-don't-read rule. The party's own pack is deliberately NOT read
    // for fodder: a pack is a walking larder for people, and only the shipment can hold hay.
    let undelivered_fodder = cargo.take(FODDER, cargo.get(FODDER));
    if undelivered_fodder > scalar_zero() {
        home.stores.add(FODDER, undelivered_fodder);
    }
    // **What an agreed-trade bundle paid** (`Expedition::exchange_return`) comes home on the same
    // take-don't-read rule, and is reported as its own store because the ledger books it under
    // another cause.
    let exchange_mix = exchange.take_food_mix(exchange.get(FOOD));
    home.stores.add_food_mix(&exchange_mix);
    let exchange_food = exchange_mix.total();
    let exchange_fodder = exchange.take(FODDER, exchange.get(FODDER));
    if exchange_fodder > scalar_zero() {
        home.stores.add(FODDER, exchange_fodder);
    }
    // **Covered goods the receiver could not pay for** never changed hands: they are an undelivered
    // shipment, reported apart so the ledger books them `ShipmentReturned`.
    let unpaid_mix = unpaid.take_food_mix(unpaid.get(FOOD));
    home.stores.add_food_mix(&unpaid_mix);
    let unpaid_food = unpaid_mix.total();
    let unpaid_fodder = unpaid.take(FODDER, unpaid.get(FODDER));
    if unpaid_fodder > scalar_zero() {
        home.stores.add(FODDER, unpaid_fodder);
    }
    let materials = materials_carried(&party.stores)
        + materials_carried(cargo)
        + materials_carried(exchange)
        + materials_carried(unpaid);
    let pack_materials = party.stores.drain_materials_into(&mut home.stores);
    let cargo_materials = cargo.drain_materials_into(&mut home.stores);
    let exchange_materials = exchange.drain_materials_into(&mut home.stores);
    let unpaid_materials = unpaid.drain_materials_into(&mut home.stores);
    home.sync_size();
    FoldBack {
        pack_food: leftover,
        cargo_food: undelivered,
        cargo_fodder: undelivered_fodder,
        exchange_food,
        exchange_fodder,
        unpaid_food,
        unpaid_fodder,
        materials,
        pack_materials,
        cargo_materials,
        exchange_materials,
        unpaid_materials,
    }
}

/// **A party's gear and the ledger it goes back into** — a parameter of [`fold_party_into_band`] so
/// no fold-back path can forget it.
///
/// ⛔ **A party's kit is its home band's, taken off the band's shelf at launch** (`take_units`,
/// freshest first), so every way a party rejoins a band — a homecoming, a cancel in camp, going over
/// to another people — places its batches into the receiving band's ledger with `place_batches`,
/// **keeping their wear**. A party that is lost, or whose band is gone, loses its gear with it.
pub struct PartyGear<'a> {
    /// The party's own ledger, emptied by the hand-back.
    pub party: Option<&'a mut BandEquipment>,
    /// The receiving band's ledger.
    pub home: Option<&'a mut BandEquipment>,
}

impl PartyGear<'_> {
    /// Move every batch the party carries into the receiving band's ledger, wear and all.
    fn hand_back(self) {
        let (Some(party), Some(home)) = (self.party, self.home) else {
            return;
        };
        let items: Vec<String> = party.batches().map(|(item, _)| item.to_string()).collect();
        for item in items {
            let units = party.count_of(&item);
            let batches = party.take_units(&item, units);
            home.place_batches(&item, batches);
        }
    }
}

/// **What a homecoming handed over**, so a caller can both narrate it and book it.
///
/// The material total is the feed line's *"is the pack really empty"* reading; the food is the
/// **food ledger's** transfer term ([`LaborAllocation::last_food_transfers`]) — a party's pack
/// landing in a band's larder passes through neither income nor consumption, exactly like a
/// supply-network move. Returning both from one routine is what stops the prose and the ledger
/// disagreeing about one arrival.
///
/// **Pack and cargo are separate fields because they are separate stores** — the party's own
/// `stores` and [`Expedition::cargo`] — and the ledger books them under different causes.
pub struct FoldBack {
    /// The party's own leftover pack — provisions or a hunt's take.
    pub pack_food: Scalar,
    /// The undelivered shipment's food.
    pub cargo_food: Scalar,
    /// **The undelivered HAY that came home** — the fodder ledger's route term, on its own field
    /// rather than summed into the food, because the two accounts never convert and the food
    /// identity closes over the food larder alone. Cargo only: a pack never holds hay.
    pub cargo_fodder: Scalar,
    /// **What an agreed-trade bundle paid, coming home** — the receiver's return, booked
    /// [`TransferCause::ExchangeIn`] whatever the shipment's own terms were.
    pub exchange_food: Scalar,
    pub exchange_fodder: Scalar,
    /// **Covered goods the receiver could not pay for, coming home** — booked
    /// [`TransferCause::ShipmentReturned`], the cause an undelivered shipment uses.
    pub unpaid_food: Scalar,
    pub unpaid_fodder: Scalar,
    pub materials: f32,
    /// **The pack's material batches**, at the reading each carried — a hunting party's hides.
    pub pack_materials: Vec<(String, crate::components::MaterialDraw)>,
    /// **The undelivered shipment's material batches**, at the reading each carried.
    pub cargo_materials: Vec<(String, crate::components::MaterialDraw)>,
    /// **The agreed-trade return's material batches**, at the reading each carried.
    pub exchange_materials: Vec<(String, crate::components::MaterialDraw)>,
    /// **The unpaid covered goods' material batches**, at the reading each carried.
    pub unpaid_materials: Vec<(String, crate::components::MaterialDraw)>,
}

impl FoldBack {
    /// ⛔ **BOOK A HOMECOMING — ONE ROUTINE FOR BOTH FOLD-BACK SITES** (the `Returning` arm and a
    /// cancel in camp), for the reason [`fold_party_into_band`] is one routine: the two differ only in
    /// *when* they fire. Every row names the party; the two stores book under two causes:
    ///
    /// - **the pack** is [`TransferCause::PartyHome`], with no counterparty — the band's own people
    ///   coming back, not another band;
    /// - **the cargo** is [`TransferCause::ShipmentReturned`], naming `consignee` — the destination
    ///   the launch's `ShipmentOut` named ([`ExpeditionMission::consignee`]), so the returned
    ///   shipment answers its launch instead of reading as the band's own haul. **Unless the
    ///   receiver accepted an offer**, in which case what rides home is its return and the cause is
    ///   [`TransferCause::ExchangeIn`] — the caller passes
    ///   [`ExpeditionMission::returning_cargo_cause`] as `cargo_cause`, the one place the two are
    ///   told apart.
    pub fn book_home(
        &self,
        allocation: &mut LaborAllocation,
        party: Option<BandId>,
        consignee: Option<TransferCounterparty>,
        cargo_cause: TransferCause,
    ) {
        allocation.book_crossing(
            TransferCrossing::goods(
                FOOD,
                TransferDirection::In,
                TransferCause::PartyHome,
                self.pack_food.to_f32(),
            )
            .with_party(party),
        );
        allocation.book_material_draws(
            &self.pack_materials,
            TransferDirection::In,
            TransferCause::PartyHome,
            None,
            party,
        );
        for (commodity, amount) in [(FOOD, self.cargo_food), (FODDER, self.cargo_fodder)] {
            allocation.book_crossing(
                TransferCrossing::goods(
                    commodity,
                    TransferDirection::In,
                    cargo_cause,
                    amount.to_f32(),
                )
                .with_counterparty(consignee)
                .with_party(party),
            );
        }
        allocation.book_material_draws(
            &self.cargo_materials,
            TransferDirection::In,
            cargo_cause,
            consignee,
            party,
        );
        // The bundle's return is an exchange whatever the shipment's own terms were.
        for (commodity, amount) in [(FOOD, self.exchange_food), (FODDER, self.exchange_fodder)] {
            allocation.book_crossing(
                TransferCrossing::goods(
                    commodity,
                    TransferDirection::In,
                    TransferCause::ExchangeIn,
                    amount.to_f32(),
                )
                .with_counterparty(consignee)
                .with_party(party),
            );
        }
        allocation.book_material_draws(
            &self.exchange_materials,
            TransferDirection::In,
            TransferCause::ExchangeIn,
            consignee,
            party,
        );
        // Goods the receiver never paid for are an undelivered shipment coming home.
        for (commodity, amount) in [(FOOD, self.unpaid_food), (FODDER, self.unpaid_fodder)] {
            allocation.book_crossing(
                TransferCrossing::goods(
                    commodity,
                    TransferDirection::In,
                    TransferCause::ShipmentReturned,
                    amount.to_f32(),
                )
                .with_counterparty(consignee)
                .with_party(party),
            );
        }
        allocation.book_material_draws(
            &self.unpaid_materials,
            TransferDirection::In,
            TransferCause::ShipmentReturned,
            consignee,
            party,
        );
    }
}

impl FoldBack {
    /// **Book a defection on the RECEIVING band** — everything [`fold_party_into_band`] handed over,
    /// pack and cargo alike, under [`TransferCause::PartyDefected`], naming `origin` (the band the
    /// party was sent out from) and the party. One cause for both stores, because to the receiver
    /// neither is a shipment it was owed nor its own people's haul: it is what strangers arrived
    /// carrying.
    pub fn book_defected(
        &self,
        allocation: &mut LaborAllocation,
        party: Option<BandId>,
        origin: Option<TransferCounterparty>,
    ) {
        for (commodity, amount) in [
            (
                FOOD,
                self.pack_food + self.cargo_food + self.exchange_food + self.unpaid_food,
            ),
            (
                FODDER,
                self.cargo_fodder + self.exchange_fodder + self.unpaid_fodder,
            ),
        ] {
            allocation.book_crossing(
                TransferCrossing::goods(
                    commodity,
                    TransferDirection::In,
                    TransferCause::PartyDefected,
                    amount.to_f32(),
                )
                .with_counterparty(origin)
                .with_party(party),
            );
        }
        for draws in [
            &self.pack_materials,
            &self.cargo_materials,
            &self.exchange_materials,
            &self.unpaid_materials,
        ] {
            allocation.book_material_draws(
                draws,
                TransferDirection::In,
                TransferCause::PartyDefected,
                origin,
                party,
            );
        }
    }
}

/// The `ExpeditionReturned` feed line a fold-back publishes, built in one place so the two call
/// sites of [`fold_party_into_band`] cannot describe the same event differently.
///
/// **Its detail stays `status=returned` for a cancel too.** Nothing about the *world* differs
/// between a cancel and a homecoming — the same workers, pack and hides land in the same band — so a
/// second status word here would encode *how the fold-back was triggered* into a field that
/// otherwise reports *what happened*, and every reader would then have to know both. The cancel is
/// named where it belongs, on the `ExpeditionRecalled` **ack** that answers the button press
/// (`status=cancelled`), which is a fact about the order rather than about the world.
pub fn expedition_returned_event(
    turn: u64,
    faction: FactionId,
    at: UVec2,
    banked_materials: f32,
    entity: Entity,
) -> CommandEventEntry {
    CommandEventEntry::new(
        turn,
        CommandEventKind::ExpeditionReturned,
        faction,
        format!(
            "Expedition folded back into the band at ({}, {})",
            at.x, at.y
        ),
        Some(format!(
            "status=returned materials={:.*} expedition={}",
            HAUL_MATERIAL_DECIMALS,
            banked_materials,
            entity.to_bits()
        )),
    )
}

/// **Whether this party still owes its band a report.** The one thing an out-of-band fold-back cannot
/// do is flush the private [`Expedition::pending_reveal`] buffer to the faction map — that promotion
/// lives inside [`advance_expeditions`], where the visibility ledger and the elevation field are in
/// scope — so a party still holding observed tiles must take the ordinary `Returning` path, which
/// flushes and *then* folds.
///
/// Food and materials are deliberately **not** part of this test: [`fold_party_into_band`] settles
/// both exactly as the `Returning` arm does, so making a party standing in camp with a full pack wait
/// a turn would reintroduce the round trip a cancel exists to remove.
pub fn party_owes_a_report(expedition: &Expedition) -> bool {
    // A stationed party's news in transit is owed too: only the `Returning` arm lands it.
    !expedition.pending_reveal.is_empty() || !expedition.station_reports.is_empty()
}

/// A haul as feed-line prose — *"12 provisions"*, *"4.00 materials"*, *"12 provisions and 4.00
/// materials"*, or, for a shipment, *"12 provisions, 5 fodder and 4.00 materials"*. **A zero
/// component is omitted, never printed** (the render-only-when-non-zero rule the whole yield-vector
/// arc runs on): a wolf raid does not report "0 provisions", and a species nothing is made out of
/// does not report "0 materials". All three zero is not this function's case — the caller reports an
/// empty pack with its cause instead.
///
/// **Three accounts, three terms, never a total.** A sum of bread, hay and hide would be the retired
/// trade axis wearing the retired `upkeep_per_biomass` as a hat.
///
/// **Hay prints as a WHOLE COUNT, like the provisions beside it and unlike the materials** — the two
/// commodity accounts are the same kind of thing, drawn from one store and rounded the same way, and
/// a sentence that gave one of them decimals and not the other would read as a claim about hay that
/// is not true. The rounding is [`Scalar::to_i64_whole`]'s, so a sub-unit delivery reads `0` exactly
/// as a sub-unit food delivery always has.
///
/// Materials print to [`HAUL_MATERIAL_DECIMALS`] rather than as a whole count: the batch store is
/// fixed-point, so a party can honestly come home with a *fraction* of a hide, and a whole-count
/// readout would print "0 materials" over a pack that really did bank pelts.
fn describe_haul(provisions: i64, fodder: i64, materials: f32) -> String {
    // The parts a haul actually has, in a fixed order, so two hauls of the same shape read the same
    // way. A zero account contributes nothing rather than a "0" — the render-only-when-non-zero rule
    // the whole yield-vector arc runs on.
    let mut parts: Vec<String> = Vec::new();
    if provisions > 0 {
        parts.push(format!("{provisions} provisions"));
    }
    if fodder > 0 {
        parts.push(format!("{fodder} fodder"));
    }
    if materials > 0.0 {
        parts.push(format!("{materials:.*} materials", HAUL_MATERIAL_DECIMALS));
    }
    match parts.len() {
        // Nothing at all is not this function's case; the caller reports an empty pack with its
        // cause. Reaching here anyway must say something, and "0 provisions" is what it has always
        // said.
        0 => format!("{provisions} provisions"),
        1 => parts.remove(0),
        _ => {
            let last = parts.remove(parts.len() - 1);
            format!("{} and {last}", parts.join(", "))
        }
    }
}

/// Decimal places a feed line prints a fractional material haul to — enough to show a sub-unit pack
/// (a wolf raid's ~0.4 hides) without turning the line into a float dump.
const HAUL_MATERIAL_DECIMALS: usize = 2;

// **Retired in slice 7: `TENDED_SOURCE_WORKERS_NEEDED = 1`.** A managed source used to define its
// `SourceYield.workers_needed` as a hardcoded one worker ("maintenance labor — a tending presence, not
// a headcount"), which quietly asserted that **one worker could carry home whatever the land offered**.
// It is the same claim `SourceYieldForecast::tended`'s `per_worker_yield = production` made, and it was
// wrong at both ends: the payout was uncapped by labor, and the "max N useful here" readout said `1` on
// a Field producing ten workers' worth. Every rung now derives it through `workers_needed_for_take`
// against the crew's real throughput — a rich source genuinely needs more hands, and says so.

/// `SourceYield.workers_needed` — the **minimum** assigned workers that would have produced `take`
/// biomass this turn at `per_worker_capacity` biomass/worker (the overstaffing signal; see
/// `SourceYield`). `0` when nothing was taken; otherwise `ceil(take / per_worker_capacity)` clamped
/// into `[1, assigned]`. For forage `per_worker_capacity` is the **effective** per-turn throughput
/// `per_worker_biomass_capacity × seasonal_weight` (mirroring `forage_take`'s worker cap), so a
/// low-season, fully-labor-bound patch is not falsely flagged overstaffed; hunt has no seasonal
/// factor. `per_worker_capacity ≤ 0` (a zero-throughput turn that somehow still took biomass) can't
/// be inverted, so it conservatively reports `assigned` (no overstaffing flagged).
pub(crate) fn workers_needed_for_take(take: f32, per_worker_capacity: f32, assigned: u32) -> u32 {
    if take <= 0.0 {
        return 0;
    }
    if per_worker_capacity <= 0.0 {
        return assigned;
    }
    ((take / per_worker_capacity).ceil() as u32).clamp(1, assigned)
}

/// The shared **"take food from a nearby source"** primitive (`docs/plan_exploration_and_sites.md`
/// §2b). Resolves the stance's escapement ceiling ([`fauna::hunt_escapement_ceiling`] — the single
/// source), rounds it to **whole animals** against the party's collection
/// ([`fauna::quantise_animal_take`] — the single quantiser), and **subtracts every animal killed from
/// the herd**. One code path for two callers: the band Hunt labor (`advance_labor_allocation`,
/// which additionally accrues husbandry from the same take) and the scout's opportunistic replenish
/// (`advance_expeditions`, `output_multiplier = 1.0`). **Both credit
/// both components of the species' [`HuntYield`]** (#337) — they differ only in *when* the trade half
/// is banked: the band rounds it per turn, a detached party carries the batches home in its own
/// [`LocalStore`] ([`LocalStore::drain_materials_into`]).
///
/// **Returns the [`AnimalTake`] in *biomass*, not provisions** (slice 8): a take is now three numbers
/// — what was killed, what was carried, what rotted — and only the caller knows what to do with each
/// (the band banks `carried` and reports `wasted` on its income breakdown; trade goods scale off the
/// carried meat). Handing back one pre-converted `Scalar` would have forced every caller to
/// re-derive the other two from `herd.biomass` before/after, which is exactly the "second copy of the
/// model" this function exists to prevent. `output_multiplier` therefore no longer belongs here —
/// callers convert with the quarry's own [`HuntYield::apply`].
///
/// **A resident band's take is NO LONGER reproducible by client-side arithmetic** — and that is the
/// point. It used to be `min(workers × huntPerWorkerProvisions, huntPolicyCeilings[policy]) ×
/// outputMultiplier`, because every term was linear and factored out of the `min`. `floor()` is not
/// linear: the client cannot re-derive a whole-animal take from a ceiling and a per-worker rate, so
/// the sim must **export the answer**. `fauna::hunt_source_yield_preview` (→ `SourceYield`) is that
/// answer, and `core_sim/tests/band_hunt_preview.rs` pins it to this function.
/// **One turn's hunt, both sides of it** — what came home, and what the fight cost.
///
/// The two used to be resolved by two unrelated code paths that could disagree
/// (`docs/plan_hunt_through_combat.md` §0.1); they are one resolution now, so they come back
/// together and no caller can apply one without the other.
// **Clone, not `Copy`** — it carries a [`fauna::HuntFight`], which carries the strike charges the
// party's crews are billed for.
#[derive(Debug, Clone, PartialEq)]
pub struct HuntOutcome {
    /// Killed / carried / wasted, in biomass.
    pub take: AnimalTake,
    /// The fight the take resolved through — its casualties, and whether it was a fight at all.
    pub fight: fauna::HuntFight,
    /// **Animals the party brought into contact** (`fauna::animals_engaged`, floored by the
    /// escapement room) — the first of the hunt report's facts
    /// (`docs/plan_hunt_through_combat.md` §6.6).
    ///
    /// It is on the outcome rather than on [`fauna::HuntFight`] because engagement happens **before**
    /// the fight and is not the fight's to know: the resolver is handed the animals that *stayed*.
    pub engaged: f32,
    /// **Animals that broke off before contact** — `engaged − stayed`, the retreat stage's own
    /// output (§3). Real on every wild hunt since slice 7 authored the roster's `wariness` (§3.1);
    /// `0` only where the retreat is an identity — a pen, a plant, or a species held at `0` by
    /// config.
    pub fled: f32,
    /// **Which of the four bounds ended the take** ([`fauna::hunt_take_bound`]) — engagement, the
    /// floor, carry, or the fight.
    pub bound: fauna::HuntTakeBound,
    /// **Animals were killed and left** - a hunt row's "Leave the kill".
    pub left_where_it_fell: bool,
}

/// A party that engaged nothing — the degenerate reading of [`HuntOutcome::engaged`] / `fled`, named
/// because a bare `0.0` beside a biomass field reads as "no biomass" rather than "no animals".
pub(crate) const NOTHING_ENGAGED: f32 = 0.0;

/// **THE HUNT REPORT** (`docs/plan_hunt_through_combat.md` §6.6) — one hunt's facts as a feed entry.
/// `None` when no hunt happened (nothing was engaged), which is a **fact** gate and not an
/// importance one.
///
/// # Facts, never a composed judgement
///
/// Issue #272's notification system owns importance and phrasing; the hunt owns what happened. So
/// every number rides the `key=value` detail — the form the feed already parses — and the **label
/// composes nothing but the species**: no adjective, no "successful", no severity. Emitting
/// presentation-ready text here would bake this arc's guesses about an importance ladder into the
/// sim, and #272 would then have to unpick prose to recover the numbers.
///
/// | token | meaning |
/// |---|---|
/// | `engaged` | animals brought into contact (§2) — a **rate**, printed fractional |
/// | `fled` | of those, how many broke off before contact (§3) — real since the roster's wariness was authored, and fractional for the same reason |
/// | `killed` | whole animals put down |
/// | `carried_biomass` / `wasted_biomass` | what came home, and what was left on the range |
/// | `hunters_killed` / `hunters_wounded` | what it cost the party, fractional as the resolver reports it |
/// | `bound` | **which of the four limits ran out first** ([`fauna::HuntTakeBound`]) |
/// | `species` | the display name, never the internal herd id |
///
/// **`species` is LAST, and it has to be.** A display name contains spaces, so in a space-delimited
/// `key=value` grammar it can only be the trailing remainder — which is where the `HuntDanger` line
/// beside it already puts the same value. A consumer reads it as *everything after `species=`*.
///
/// **`carried_biomass` / `wasted_biomass` are BIOMASS, and the token says so.** Provisions is a
/// *conversion* of it that differs by path (a detached party applies no output multiplier, a band applies its
/// own), and the food a band actually banked is already reported on its assignment row; the biomass
/// is the unambiguous physical fact this event owes.
///
/// **⛔ `engaged` AND `fled` ARE FRACTIONAL, AND ARE PRINTED TO THREE PLACES LIKE EVERY OTHER RATE
/// ON THE LINE.** `fauna::animals_engaged` is `workers × engage_rate` — no floor, no `.max(1)` — so
/// one hunter on a wary quarry reaches a third of an animal. Rounding the token to whole animals
/// (`{:.0}`) printed `engaged=0 fled=0 killed=0` on every waiting turn, an entry that passed its own
/// `engaged > NOTHING_ENGAGED` gate while asserting the party reached nothing — exactly the *"we
/// never got near them"* reading the fractional reach exists to replace.
///
/// **`hunters_wounded` is why [`CommandEventKind::HuntDanger`] did not have to widen.** That line is
/// gated on a **death** because the hunt's baseline injury risk (§4.6) makes *every* engagement
/// produce some `wounded`, so gating it on any casualty would push a "cost 0 lives" line for every
/// band every turn. The wounded are not invisible — they are here, on every hunt, as a number.
pub fn hunt_report_event(
    tick: u64,
    faction: FactionId,
    species_name: &str,
    outcome: &HuntOutcome,
) -> Option<CommandEventEntry> {
    if outcome.engaged <= NOTHING_ENGAGED || !outcome.engaged.is_finite() {
        // Nothing was stalked — a pen's tend branch, or a turn the party never reached an animal.
        return None;
    }
    Some(CommandEventEntry::new(
        tick,
        CommandEventKind::HuntReport,
        faction,
        if outcome.left_where_it_fell {
            format!("The {species_name} hunt. The kill was left where it fell.")
        } else {
            format!("The {species_name} hunt")
        },
        Some(format!(
            "engaged={:.3} fled={:.3} killed={} carried_biomass={:.3} wasted_biomass={:.3} \
hunters_killed={:.3} hunters_wounded={:.3} bound={} species={}",
            outcome.engaged,
            outcome.fled,
            outcome.take.killed,
            outcome.take.carried,
            outcome.take.wasted,
            outcome.fight.casualties.killed,
            outcome.fight.casualties.wounded,
            outcome.bound.as_str(),
            species_name,
        )),
    ))
}

#[allow(clippy::too_many_arguments)] // the ecology, the ladder and the caller's caps are all levers
pub fn hunt_take(
    herd: &mut Herd,
    workers: f32,
    floor: f32,
    per_worker_biomass_capacity: f32,
    // The hunters' own strength — kit composed in — and the tuning they fight at. The take's kill
    // arm IS this fight (`docs/plan_hunt_through_combat.md` §4), so a party that cannot beat the
    // quarry's `defense` comes home with nothing however much the herd could spare.
    party: &fauna::HuntingParty,
    fauna: &FaunaConfig,
    carry_room_biomass: f32,
    // **Live or forecast** — a live hunt draws the retreat and the attack rolls from its per-event
    // seed (`fauna::retreat_seed`), never a shared RNG stream, or hunt ordering would change outcomes
    // and rollback would stop reproducing (§6.2). See `fauna::HuntDraw`.
    draw: fauna::HuntDraw,
) -> HuntOutcome {
    hunt_take_stopping(
        herd,
        workers,
        floor,
        per_worker_biomass_capacity,
        party,
        fauna,
        carry_room_biomass,
        draw,
        // A resident band (and a scout's roadside kill) hunts: hunters do not kill what they cannot
        // use.
        fauna::EngagementStop::WhenPackFull,
    )
}

/// [`hunt_take`] at a stated [`fauna::EngagementStop`]. A hunt that leaves its kill passes
/// [`fauna::EngagementStop::Never`] with no carry room, so every animal brought down is killed and
/// none of it is collected.
#[allow(clippy::too_many_arguments)] // the ecology, the ladder and the caller's caps are all levers
pub fn hunt_take_stopping(
    herd: &mut Herd,
    workers: f32,
    floor: f32,
    per_worker_biomass_capacity: f32,
    party: &fauna::HuntingParty,
    fauna: &FaunaConfig,
    carry_room_biomass: f32,
    draw: fauna::HuntDraw,
    stop: fauna::EngagementStop,
) -> HuntOutcome {
    // **Constant escapement** (`docs/plan_harvest_floor.md` §1): the herd hands over the stock
    // standing above the assignment's floor, at its CURRENT biomass. Resolved against the herd's OWN
    // capacity (`herd_capacity` — the single source of the rung → `K` mapping), never the raw wild
    // field. Shared with the pre-commit forecast (`fauna::hunt_forecast`), which reads the same
    // ceiling, so forecast == actual.
    //
    // A ceiling that is a *stock* is never banked (that compounds it); the wait between kills is the
    // herd's own biomass climbing back over one `body_mass` above the floor, which pays the same
    // wait-then-one pulse for a slow breeder.
    //
    // **THE TAKE'S BOUND IS THE ROOM *OR* THE GROWTH SHARE** (`fauna::take_room`), not the raw
    // escapement room: a source pushed below its own floor by the `K` its improvement raised still
    // hands over the share of this turn's growth the player's floor left takeable. At `floor = 1.0`
    // the share is `x 0`, so "leave the whole herd standing" is unchanged.
    // **Engagement, retreat, fight — through the ONE seam that defines them**
    // ([`fauna::resolve_hunt_engagement`]), so the pre-commit crew-take curve the Assign Herders
    // panel reads resolves the very stages this take runs rather than a client-side echo of two of
    // them. The escapement room the engagement is clamped by comes back on the same value, because
    // the quantiser below needs the identical number.
    // **BODIES** — this resolves a turn, so the room and the retreat are floored to whole animals
    // exactly as they always were. Only the crew curve asks for a rate.
    let engagement = fauna::resolve_hunt_engagement(
        herd,
        fauna,
        party,
        workers,
        floor,
        draw,
        fauna::EngagementQuantum::WholeAnimals,
    );
    let fauna::HuntEngagement {
        ceiling,
        engaged,
        stayed,
        fight,
    } = engagement;
    // **Whole animals** ([`fauna::quantise_animal_take`], slice 8): the crew kills what the *bank* can
    // afford, bounded by what it can haul but never below one — so a party that cannot carry a whole
    // animal still takes one and wastes the rest, and a bank that cannot yet spare one leaves the herd
    // to keep accumulating.
    //
    // `collection` is the hunting group's throughput, bounded by the biomass the caller can carry home
    // (`carry_room_biomass`); the band Hunt passes `f32::INFINITY` (no carry limit — it eats/banks the
    // whole take). Folding the carry room into the collection rather than clamping afterwards is what
    // keeps a nearly-full party from slaughtering an animal it has no room for.
    //
    // **`workers` IS THE TAKE CREW, and nothing scales it** (`docs/plan_standing_upkeep.md` §2.2):
    // a resident band gentling or fencing this herd staffs that build in its own right, so the
    // hunters here are only ever hunters. An expedition passes [`NO_IMPROVEMENT_UNDERWAY`] anyway,
    // because a rung transition is place-bound work a detached party cannot do — and since #442 its
    // mission type cannot even name one.
    // **Through the one seam** ([`fauna::herd_collection`]) — `workers × per_worker` on the range and
    // on a halter, and no bound at all at a pen once `husbandry.pen_is_a_larder` is on. The caller's
    // `carry_room_biomass` still clamps it: a resident band passes `f32::INFINITY`, and a detached
    // party's pack is a real limit whatever rung the quarry stands on.
    let collection = fauna::herd_collection(herd, fauna, workers, per_worker_biomass_capacity)
        .min(carry_room_biomass.max(0.0));
    // **The ledger goes straight back onto the herd**, before anything can early-return past it. The
    // seam above returns it by value rather than mutating, so a forecast can resolve the same fight
    // and drop it; a live take is the caller that keeps it.
    herd.wounds = fight.wounds;
    let take = fauna::quantise_animal_take(collection, herd.body_mass, fight.brought_down, stop);
    // **The herd loses every animal KILLED, not merely what was carried** — you cannot un-kill the
    // mammoth you could not haul. That is the waste, and it is `take.wasted`.
    herd.biomass -= take.killed_biomass();
    let brought_down = fight.brought_down;
    HuntOutcome {
        take,
        fight,
        engaged,
        fled: (engaged - stayed).max(NOTHING_ENGAGED),
        // The same terms the quantiser was handed — one reading, not a second computation of
        // what "affordable" and "carryable" mean.
        bound: fauna::hunt_take_bound(
            ceiling,
            collection,
            herd.body_mass,
            stayed,
            brought_down,
            stop,
        ),
        left_where_it_fell: stop == fauna::EngagementStop::Never && take.killed > 0,
    }
}

/// One hunter's per-turn **provisions** throughput at the **global** `hunt.provisions_per_biomass`
/// rate: their biomass take capacity converted through it. Worker-scaled (× party size) it is a
/// party's uncapped rate, exported per-cohort in the snapshot
/// (`PopulationCohortState.huntPerWorkerProvisions`).
///
/// # It is SPECIES-BLIND, deliberately and unavoidably — do not use it for a per-herd preview
///
/// This is a **per-cohort** echo of a global lever: the cohort has no herd, so there is no species to
/// resolve a [`HuntYield`] from, and threading one in is not possible rather than merely unwritten.
/// Left un-flagged that is a **contradiction on the wire** (#337): a wolf's per-policy ceilings are
/// all `0` food, while this would quote every hunter a positive food rate against them.
///
/// The **per-herd, species-aware** rates already exist and are what a band preview must clamp with —
/// `HerdTelemetryState.perWorkerYield` / `perWorkerTrade`, straight off that herd's `hunt_forecast`,
/// so `min(workers × perWorkerYield, huntPolicyCeilings[p].provisionsPerTurn)` is honest per
/// component for every species. This constant survives only as the resident band's rough per-hunter
/// arithmetic before a herd is chosen.
///
/// **Snapped to the `Scalar` grid** the larder actually accumulates on — the take path quantizes
/// every take through `Scalar::from_f32`, so the honest per-worker constant is the *quantized* one.
/// The raw `f32` product runs a hair low (40 × 0.02 = 3.1999999, not 3.2, once scaled by a
/// 4-worker party), and that sliver is enough to turn an exactly-divisible trip into a phantom extra
/// turn in any `ceil()` downstream — including the client's, which multiplies this constant by the
/// party size. Snapping here keeps the exported constant on the same grid as the sim's reality.
pub fn hunt_per_worker_provisions(equipped_haul_rate: f32, fauna: &FaunaConfig) -> f32 {
    scalar_from_f32(
        equipped_haul_rate * fauna.hunt.provisions_per_biomass * EXPEDITION_OUTPUT_MULTIPLIER,
    )
    .to_f32()
}

#[cfg(test)]
mod hunt_report_tests {
    //! What [`hunt_report_event`] prints — the feed line a player reads a hunt off.

    use super::{hunt_report_event, HuntOutcome, NOTHING_ENGAGED};
    use crate::fauna::{AnimalTake, FightCasualties, HuntFight, HuntTakeBound};
    use crate::FactionId;

    /// A lone hunter's reach on a wary quarry: under one animal, and every other number of the wait
    /// turn at zero. The numbers are the shape `fauna::animals_engaged` produces, not a re-derivation
    /// of it — this test is about the **printing**.
    const A_THIRD_OF_AN_ANIMAL: f32 = 0.33;
    const A_QUARTER_OF_THAT_FLED: f32 = 0.0825;

    /// **A FRACTIONAL REACH MUST PRINT AS ONE.** `animals_engaged` is a rate (`workers ×
    /// engage_rate`) with no floor and no `.max(1)`, so a lone hunter reaches a third of an animal —
    /// and rounding the token to whole animals published `engaged=0 fled=0 killed=0`, an entry whose
    /// own gate had just certified that something *was* engaged.
    #[test]
    fn a_fractional_reach_prints_as_a_fraction_not_as_nothing() {
        let outcome = HuntOutcome {
            take: AnimalTake::default(),
            fight: HuntFight {
                brought_down: 0.0,
                expected_brought_down: 0.0,
                casualties: FightCasualties::default(),
                fought: false,
                wounds: Default::default(),
                strike_charges: Vec::new(),
            },
            engaged: A_THIRD_OF_AN_ANIMAL,
            fled: A_QUARTER_OF_THAT_FLED,
            bound: HuntTakeBound::Engagement,
            left_where_it_fell: false,
        };
        let entry = hunt_report_event(1, FactionId(1), "Wild Boar", &outcome)
            .expect("a reach above nothing is a hunt that happened");
        let detail = entry.detail.expect("the facts ride the detail");
        assert!(
            detail.contains("engaged=0.330") && detail.contains("fled=0.083"),
            "a third of an animal is what the party reached, and the line must say so: {detail}"
        );
        assert!(
            outcome.engaged > NOTHING_ENGAGED,
            "the fixture must clear the event's own gate, or it proves nothing"
        );
    }
}

#[cfg(test)]
mod station_report_tests {
    use super::station_report_delay;
    use crate::movement_config::TRAVEL_UNITS_PER_HEX;
    use crate::travel::{PathOutcome, TravelPath};
    use bevy::math::UVec2;
    use std::sync::Arc;

    const COMM: u32 = 2;
    const HEX_A_TURN: u32 = TRAVEL_UNITS_PER_HEX;

    /// A straight open walk of `hexes`.
    fn open_walk(hexes: u32) -> Arc<PathOutcome> {
        Arc::new(PathOutcome::Found(TravelPath {
            tiles: (1..=hexes).map(|x| UVec2::new(x, 0)).collect(),
            reached_at: (1..=hexes).map(|x| x * TRAVEL_UNITS_PER_HEX).collect(),
            total: hexes * TRAVEL_UNITS_PER_HEX,
        }))
    }

    fn delay(distance: u32, comm: u32, pace: u32) -> Option<u64> {
        station_report_delay(distance, comm, pace, || open_walk(distance))
    }

    #[test]
    fn a_report_is_instant_inside_the_comm_range_and_a_walk_beyond_it() {
        assert_eq!(delay(0, COMM, HEX_A_TURN), Some(0));
        assert_eq!(
            delay(COMM, COMM, HEX_A_TURN),
            Some(0),
            "the range is inclusive"
        );
        assert_eq!(delay(COMM + 1, COMM, HEX_A_TURN), Some(1));
        assert_eq!(
            delay(10, COMM, HEX_A_TURN * 3),
            Some(3),
            "ceil(8 / 3): the hexes past the range, in whole turns"
        );
    }

    /// Widening the range (the comm-tech hook) widens the instant zone until a report is instant
    /// anywhere.
    #[test]
    fn a_wide_enough_range_makes_every_report_instant() {
        assert_eq!(delay(40, 40, HEX_A_TURN), Some(0));
        assert_eq!(delay(40, 39, HEX_A_TURN), Some(1));
    }

    #[test]
    fn a_report_with_no_way_home_is_not_sent() {
        let sealed = || {
            Arc::new(PathOutcome::NoWayThrough {
                nearest_open: UVec2::ZERO,
                path: TravelPath::default(),
            })
        };
        assert_eq!(station_report_delay(10, COMM, HEX_A_TURN, sealed), None);
    }
}
