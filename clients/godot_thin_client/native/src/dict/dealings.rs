//! `dealings`, `goodwill`, `treaties` and `trade_history` sections -- early diplomacy (issue #233,
//! `docs/plan_early_diplomacy.md`), one module because the four are one arc and every converter
//! shares the goods-list and treaty-terms shapes.
//!
//! **A goods list is never a summed value.** `food` and `fodder` are two accounts that never
//! convert, and each material keeps every rating (`dict::material_batch_to_dict`, the cohort
//! store's own row shape). A bundle's lists carry NO ratings on the wire (nothing has been drawn
//! yet), so a bundle material row has empty `readings`.
//!
//! **Every section here is a whole-section replace** (present, even empty, means "this is the
//! roster now"), decoded on BOTH the snapshot and the delta path -- a section read on one path only
//! republishes the baseline's rows for the life of the world.
//!
//! **The word cuts and the turns left are the SIM's.** `cuts` is published once so the client never
//! restates `wary_below` / `friendly_above`; `turns_left` is never 0 on a published row.

use flatbuffers::{ForwardsUOffset, Vector};
use godot::prelude::*;
use shadow_scale_flatbuffers::shadow_scale::sim as fb;

use super::material_batch_to_dict;

/// `{food, fodder, materials: [...]}`. Absent list = the all-empty dict, so a reader never branches
/// on "no goods" versus "an empty list".
pub(crate) fn goods_to_dict(goods: Option<fb::DealingGoodsState<'_>>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let mut materials = VarArray::new();
    let (food, fodder) = goods.map_or((0.0, 0.0), |g| (g.food(), g.fodder()));
    if let Some(batches) = goods.and_then(|g| g.materials()) {
        for batch in batches.iter() {
            materials.push(&material_batch_to_dict(&batch).to_variant());
        }
    }
    let _ = dict.insert("food", f64::from(food));
    let _ = dict.insert("fodder", f64::from(fodder));
    let _ = dict.insert("materials", &materials);
    dict
}

/// `{road_rights, hospitality, bundles: [{sent, returned}]}`. Always a full dict (an absent table
/// is "no terms"), so an envoy cohort and a non-treaty dealing carry the same shape.
pub(crate) fn treaty_terms_to_dict(terms: Option<fb::TreatyTermsState<'_>>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("road_rights", terms.is_some_and(|t| t.roadRights()));
    let _ = dict.insert("hospitality", terms.is_some_and(|t| t.hospitality()));
    let mut bundles = VarArray::new();
    if let Some(list) = terms.and_then(|t| t.bundles()) {
        for bundle in list.iter() {
            let mut row = VarDictionary::new();
            let _ = row.insert("sent", &goods_to_dict(bundle.sent()));
            let _ = row.insert("returned", &goods_to_dict(bundle.returned()));
            bundles.push(&row.to_variant());
        }
    }
    let _ = dict.insert("bundles", &bundles);
    dict
}

pub(crate) fn dealings_to_array(
    list: Vector<'_, ForwardsUOffset<fb::DealingState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for dealing in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", dealing.id() as i64);
        // "offer" | "proposal" | "counter" | "treaty_proposal" -- published as the sim's token.
        let _ = dict.insert("kind", dealing.kind().unwrap_or_default());
        let _ = dict.insert("sender_faction", dealing.senderFaction() as i64);
        let _ = dict.insert("sender_band", dealing.senderBand() as i64);
        let _ = dict.insert("receiver_faction", dealing.receiverFaction() as i64);
        let _ = dict.insert("receiver_band", dealing.receiverBand() as i64);
        let _ = dict.insert("goods_sent", &goods_to_dict(dealing.goodsSent()));
        let _ = dict.insert("goods_asked", &goods_to_dict(dealing.goodsAsked()));
        let _ = dict.insert("turns_left", dealing.turnsLeft() as i64);
        let _ = dict.insert("shipper_band", dealing.shipperBand() as i64);
        let _ = dict.insert("party_workers", dealing.partyWorkers() as i64);
        let _ = dict.insert("treaty", &treaty_terms_to_dict(dealing.treaty()));
        // "road" | "envoy" on a treaty proposal, "" on every other kind.
        let _ = dict.insert("carrier", dealing.carrier().unwrap_or_default());
        // The waiting party's band id (== that party's cohort `band_id`), `0` when no party carries it.
        let _ = dict.insert("party_band", dealing.partyBand() as i64);
        // "gift" | "offer" on an offer-kind dealing (a gift takes nothing back), "" on every other kind.
        let _ = dict.insert("terms", dealing.terms().unwrap_or_default());
        // WARN-OFF kinds ("demand", "stay_offer", "peace"): the place (an empty-kind dict on a peace
        // dealing) and the stay offer's terms; `0` / empty on every other kind.
        let _ = dict.insert("source", &warn_source_to_dict(dealing.source()));
        let _ = dict.insert("stay_turns", i64::from(dealing.stayTurns()));
        let _ = dict.insert("payer_faction", i64::from(dealing.payerFaction()));
        let _ = dict.insert("demander_faction", i64::from(dealing.demanderFaction()));
        let _ = dict.insert("pay_goods", &goods_to_dict(dealing.payGoods()));
        let _ = dict.insert("answers_demand", dealing.answersDemand());
        array.push(&dict.to_variant());
    }
    array
}

/// `[{turn, own_band, other_faction, other_band, dealing_id, outcome, goods_out, goods_in}]`, oldest
/// first, exactly as the sim published it (a whole-section replace on both paths). `outcome` is the
/// sim's token (`exchanged`, `gift_given`, ...); the goods lists are the proposal-leg form (unrated
/// material rows) and are always a full dict, so a reader never branches on "no goods".
pub(crate) fn trade_history_to_array(
    list: Vector<'_, ForwardsUOffset<fb::TradeRecordState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for record in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("turn", record.turn() as i64);
        let _ = dict.insert("own_band", record.ownBand() as i64);
        let _ = dict.insert("other_faction", record.otherFaction() as i64);
        let _ = dict.insert("other_band", record.otherBand() as i64);
        let _ = dict.insert("dealing_id", record.dealingId() as i64);
        let _ = dict.insert("outcome", record.outcome().unwrap_or_default());
        let _ = dict.insert("goods_out", &goods_to_dict(record.goodsOut()));
        let _ = dict.insert("goods_in", &goods_to_dict(record.goodsIn()));
        array.push(&dict.to_variant());
    }
    array
}

fn goodwill_rows_to_array(
    list: Option<Vector<'_, ForwardsUOffset<fb::GoodwillState<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(list) = list else {
        return array;
    };
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("other_faction", row.otherFaction() as i64);
        // The reasons: one component per source kind. `total` is their sum, clamped to -1..+1.
        let _ = dict.insert("gifts", f64::from(row.gifts()));
        let _ = dict.insert("exchanges", f64::from(row.exchanges()));
        let _ = dict.insert("stationed", f64::from(row.stationed()));
        let _ = dict.insert("link", f64::from(row.link()));
        let _ = dict.insert("treaty", f64::from(row.treaty()));
        let _ = dict.insert("breach", f64::from(row.breach()));
        // The reasons a demand it complied with and an attack cost (docs/plan_warn_off.md).
        let _ = dict.insert("demanded", f64::from(row.demanded()));
        let _ = dict.insert("attacked", f64::from(row.attacked()));
        let _ = dict.insert("total", f64::from(row.total()));
        let _ = dict.insert("reported_turn", row.reportedTurn() as i64);
        // The people's word: its reasons and their sum, beside the opinion's.
        let _ = dict.insert("word_kept", f64::from(row.wordKept()));
        let _ = dict.insert("word_broken", f64::from(row.wordBroken()));
        let _ = dict.insert("word_unpaid", f64::from(row.wordUnpaid()));
        let _ = dict.insert("word_total", f64::from(row.wordTotal()));
        array.push(&dict.to_variant());
    }
    array
}

/// `{known: [...], own: [...], cuts: {wary_below, friendly_above,
/// word_doubted_below, word_trusted_above}}`. `known` is what another people
/// thinks of the viewer AS LAST REPORTED (never live, `reported_turn` says when); `own` is the
/// viewer's own live opinion of each other people.
pub(crate) fn goodwill_to_dict(section: fb::GoodwillSection<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("known", &goodwill_rows_to_array(section.goodwill()));
    let _ = dict.insert("own", &goodwill_rows_to_array(section.own()));
    let mut cuts = VarDictionary::new();
    if let Some(c) = section.cuts() {
        let _ = cuts.insert("wary_below", f64::from(c.waryBelow()));
        let _ = cuts.insert("friendly_above", f64::from(c.friendlyAbove()));
        let _ = cuts.insert("word_doubted_below", f64::from(c.wordDoubtedBelow()));
        let _ = cuts.insert("word_trusted_above", f64::from(c.wordTrustedAbove()));
    }
    let _ = dict.insert("cuts", &cuts);
    dict
}

/// `{treaties: [{other_faction, terms, formed_turn}], standing_links: [{viewer_band, other_band,
/// other_faction}], treaty_peoples: [faction]}`. A standing link is the sim's published fact; the client never derives
/// one, and `treaty_peoples` (the peoples a treaty can be proposed to as far as tribes go) is the sim's list too.
pub(crate) fn treaties_to_dict(section: fb::TreatySection<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let mut treaties = VarArray::new();
    if let Some(list) = section.treaties() {
        for treaty in list {
            let mut row = VarDictionary::new();
            let _ = row.insert("other_faction", treaty.otherFaction() as i64);
            let _ = row.insert("terms", &treaty_terms_to_dict(treaty.terms()));
            let _ = row.insert("formed_turn", treaty.formedTurn() as i64);
            treaties.push(&row.to_variant());
        }
    }
    let mut links = VarArray::new();
    if let Some(list) = section.standingLinks() {
        for link in list {
            let mut row = VarDictionary::new();
            let _ = row.insert("viewer_band", link.viewerBand() as i64);
            let _ = row.insert("other_band", link.otherBand() as i64);
            let _ = row.insert("other_faction", link.otherFaction() as i64);
            links.push(&row.to_variant());
        }
    }
    let mut peoples = VarArray::new();
    if let Some(list) = section.treatyPeoples() {
        for faction in list {
            peoples.push(&i64::from(faction).to_variant());
        }
    }
    let _ = dict.insert("treaties", &treaties);
    let _ = dict.insert("standing_links", &links);
    let _ = dict.insert("treaty_peoples", &peoples);
    dict
}

/// A delta's `goodwill` section, merged over what the client already holds. **The section table is
/// always present on a delta** (the codec requires it) and each of its three parts is an `Option`
/// ("absent = unchanged this frame"), so presence of the TABLE is no change signal at all: reading
/// it as one republished empty `known`/`own` rows on every delta and wiped the client's opinion of
/// every people. `None` when no part rode this delta; otherwise the held dict with exactly the
/// parts that did ride replaced.
pub(crate) fn goodwill_delta_dict(
    held: Option<VarDictionary>,
    section: fb::GoodwillSection<'_>,
) -> Option<VarDictionary> {
    if section.goodwill().is_none() && section.own().is_none() && section.cuts().is_none() {
        return None;
    }
    let full = goodwill_to_dict(section);
    let mut dict = held.map_or_else(VarDictionary::new, |d| d.duplicate_shallow());
    for (present, key) in [
        (section.goodwill().is_some(), "known"),
        (section.own().is_some(), "own"),
        (section.cuts().is_some(), "cuts"),
    ] {
        if present || !dict.contains_key(key) {
            if let Some(value) = full.get(key) {
                let _ = dict.insert(key, &value);
            }
        }
    }
    Some(dict)
}

/// A delta's `treaties` section, merged over the held one on [`goodwill_delta_dict`]'s rules: the
/// table is always there, `treaties` and `standingLinks` are each "absent = unchanged".
pub(crate) fn treaties_delta_dict(
    held: Option<VarDictionary>,
    section: fb::TreatySection<'_>,
) -> Option<VarDictionary> {
    if section.treaties().is_none()
        && section.standingLinks().is_none()
        && section.treatyPeoples().is_none()
    {
        return None;
    }
    let full = treaties_to_dict(section);
    let mut dict = held.map_or_else(VarDictionary::new, |d| d.duplicate_shallow());
    for (present, key) in [
        (section.treaties().is_some(), "treaties"),
        (section.standingLinks().is_some(), "standing_links"),
        (section.treatyPeoples().is_some(), "treaty_peoples"),
    ] {
        if present || !dict.contains_key(key) {
            if let Some(value) = full.get(key) {
                let _ = dict.insert(key, &value);
            }
        }
    }
    Some(dict)
}

/// `{kind, x, y, herd_id}` of a warn-off source: `kind` 0 none, 1 tile (`x`, `y`), 2 herd (`herd_id`).
/// Always a full dict, so a reader never branches on an absent table.
pub(crate) fn warn_source_to_dict(source: Option<fb::WarnSourceState<'_>>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("kind", source.map_or(0, |s| i64::from(s.kind())));
    let _ = dict.insert("x", source.map_or(0, |s| i64::from(s.x())));
    let _ = dict.insert("y", source.map_or(0, |s| i64::from(s.y())));
    let _ = dict.insert(
        "herd_id",
        source.and_then(|s| s.herdId()).unwrap_or_default(),
    );
    dict
}

/// The warn-off section (docs/plan_warn_off.md, #844): `{hostilities: [{other_faction, since_turn,
/// last_attack_turn, started_by, war_leader}], refused_demands: [{demander, refuser, source, turn}],
/// leave_promises: [{promiser, to, source, turn}], stay_contracts: [{id, payer, demander, source, goods,
/// turns, state, ends_turn}], foreign_workings: [{source, x, y, faction, band, ours_too}], on_the_way: [{from, to, kind, source, party, returning}], held_sources: [{holder,
/// against, source, unit, since_turn}], stay_default_turns}`. `band` is `0` when the working band's own row
/// is not published to the viewer. Never hands, rungs, progress or yields.
pub(crate) fn warn_off_to_dict(section: fb::WarnOffSection<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let mut hostilities = VarArray::new();
    if let Some(list) = section.hostilities() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("other_faction", i64::from(row.otherFaction()));
            let _ = d.insert("since_turn", row.sinceTurn() as i64);
            let _ = d.insert("last_attack_turn", row.lastAttackTurn() as i64);
            let _ = d.insert("started_by", i64::from(row.startedBy()));
            let _ = d.insert("war_leader", row.warLeader().unwrap_or_default());
            hostilities.push(&d.to_variant());
        }
    }
    let mut refused = VarArray::new();
    if let Some(list) = section.refusedDemands() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("demander", i64::from(row.demander()));
            let _ = d.insert("refuser", i64::from(row.refuser()));
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("turn", row.turn() as i64);
            refused.push(&d.to_variant());
        }
    }
    let mut promises = VarArray::new();
    if let Some(list) = section.leavePromises() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("promiser", i64::from(row.promiser()));
            let _ = d.insert("to", i64::from(row.to()));
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("turn", row.turn() as i64);
            promises.push(&d.to_variant());
        }
    }
    let mut contracts = VarArray::new();
    if let Some(list) = section.stayContracts() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("id", row.id() as i64);
            let _ = d.insert("payer", i64::from(row.payer()));
            let _ = d.insert("demander", i64::from(row.demander()));
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("goods", &goods_to_dict(row.goods()));
            let _ = d.insert("turns", i64::from(row.turns()));
            // "awaiting_payment" | "running".
            let _ = d.insert("state", row.state().unwrap_or_default());
            let _ = d.insert("ends_turn", row.endsTurn() as i64);
            contracts.push(&d.to_variant());
        }
    }
    let mut workings = VarArray::new();
    if let Some(list) = section.foreignWorkings() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("x", i64::from(row.x()));
            let _ = d.insert("y", i64::from(row.y()));
            let _ = d.insert("faction", i64::from(row.faction()));
            let _ = d.insert("band", row.band() as i64);
            let _ = d.insert("ours_too", row.oursToo());
            workings.push(&d.to_variant());
        }
    }
    let mut held = VarArray::new();
    if let Some(list) = section.heldSources() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("holder", i64::from(row.holder()));
            let _ = d.insert("against", i64::from(row.against()));
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("unit", row.unit() as i64);
            let _ = d.insert("since_turn", row.sinceTurn() as i64);
            held.push(&d.to_variant());
        }
    }
    let mut on_the_way = VarArray::new();
    if let Some(list) = section.onTheWay() {
        for row in list {
            let mut d = VarDictionary::new();
            let _ = d.insert("from", i64::from(row.from()));
            let _ = d.insert("to", i64::from(row.to()));
            // "demand" | "stay_offer".
            let _ = d.insert("kind", row.kind().unwrap_or_default());
            let _ = d.insert("source", &warn_source_to_dict(row.source()));
            let _ = d.insert("party", row.party() as i64);
            // True once the envoy walks home with an answer the sender has not heard.
            let _ = d.insert("returning", row.returning());
            on_the_way.push(&d.to_variant());
        }
    }
    let _ = dict.insert("hostilities", &hostilities);
    let _ = dict.insert("refused_demands", &refused);
    let _ = dict.insert("leave_promises", &promises);
    let _ = dict.insert("stay_contracts", &contracts);
    let _ = dict.insert("foreign_workings", &workings);
    let _ = dict.insert("held_sources", &held);
    let _ = dict.insert("on_the_way", &on_the_way);
    let _ = dict.insert("stay_default_turns", i64::from(section.stayDefaultTurns()));
    dict
}

/// True when any list of a delta's warn-off section rode the frame. The sim restates EVERY list when any
/// moves (`WarnOffSection` is one `Whole`), so any list present is the change signal and an absent section
/// means "unchanged".
pub(crate) fn warn_off_changed(section: fb::WarnOffSection<'_>) -> bool {
    section.hostilities().is_some()
        || section.refusedDemands().is_some()
        || section.leavePromises().is_some()
        || section.stayContracts().is_some()
        || section.foreignWorkings().is_some()
        || section.heldSources().is_some()
        || section.onTheWay().is_some()
}
