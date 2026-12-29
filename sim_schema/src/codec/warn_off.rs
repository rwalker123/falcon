//! Warn-off section FlatBuffers serialization — the hostilities, refused demands, leave promises
//! and stay contracts the viewer's people is party to, and the foreign workings in its sight.

use crate::codec::dealings::{create_goods, decode_goods};
use crate::codec::{map_rows, text, FbBuilder};
use crate::state::warn_off::{
    ForeignWorkingState, HeldSourceState, HostilityState, LeavePromiseState, RefusedDemandState,
    StayContractState, WarnOffState, WarnOnTheWayState, WarnSourceState,
};
use crate::world::{WorldDelta, WorldSnapshot};
use flatbuffers::WIPOffset;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

pub(crate) fn create_source<'a>(
    builder: &mut FbBuilder<'a>,
    source: &WarnSourceState,
) -> WIPOffset<fb::WarnSourceState<'a>> {
    let herd_id = builder.shared_string(&source.herd_id);
    fb::WarnSourceState::create(
        builder,
        &fb::WarnSourceStateArgs {
            kind: source.kind,
            x: source.x,
            y: source.y,
            herdId: Some(herd_id),
        },
    )
}

pub(crate) fn decode_source(source: Option<fb::WarnSourceState<'_>>) -> WarnSourceState {
    source.map_or_else(WarnSourceState::default, |source| WarnSourceState {
        kind: source.kind(),
        x: source.x(),
        y: source.y(),
        herd_id: text(source.herdId()),
    })
}

type Rows<'a, T> = WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<T>>>;

fn create_state<'a>(
    builder: &mut FbBuilder<'a>,
    state: &WarnOffState,
) -> fb::WarnOffSectionArgs<'a> {
    let hostilities: Vec<_> = state
        .hostilities
        .iter()
        .map(|row| {
            let war_leader = builder.shared_string(&row.war_leader);
            fb::HostilityState::create(
                builder,
                &fb::HostilityStateArgs {
                    otherFaction: row.other_faction,
                    sinceTurn: row.since_turn,
                    lastAttackTurn: row.last_attack_turn,
                    startedBy: row.started_by,
                    warLeader: Some(war_leader),
                },
            )
        })
        .collect();
    let hostilities: Rows<'a, fb::HostilityState<'a>> = builder.create_vector(&hostilities);
    let refused: Vec<_> = state
        .refused_demands
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            fb::RefusedDemandState::create(
                builder,
                &fb::RefusedDemandStateArgs {
                    demander: row.demander,
                    refuser: row.refuser,
                    source: Some(source),
                    turn: row.turn,
                },
            )
        })
        .collect();
    let refused = builder.create_vector(&refused);
    let promises: Vec<_> = state
        .leave_promises
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            fb::LeavePromiseState::create(
                builder,
                &fb::LeavePromiseStateArgs {
                    promiser: row.promiser,
                    to: row.to,
                    source: Some(source),
                    turn: row.turn,
                },
            )
        })
        .collect();
    let promises = builder.create_vector(&promises);
    let contracts: Vec<_> = state
        .stay_contracts
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            let goods = create_goods(builder, &row.goods);
            let contract_state = builder.shared_string(&row.state);
            fb::StayContractState::create(
                builder,
                &fb::StayContractStateArgs {
                    id: row.id,
                    payer: row.payer,
                    demander: row.demander,
                    source: Some(source),
                    goods: Some(goods),
                    turns: row.turns,
                    state: Some(contract_state),
                    endsTurn: row.ends_turn,
                },
            )
        })
        .collect();
    let contracts = builder.create_vector(&contracts);
    let workings: Vec<_> = state
        .foreign_workings
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            fb::ForeignWorkingState::create(
                builder,
                &fb::ForeignWorkingStateArgs {
                    source: Some(source),
                    x: row.x,
                    y: row.y,
                    faction: row.faction,
                    band: row.band,
                    oursToo: row.ours_too,
                },
            )
        })
        .collect();
    let workings = builder.create_vector(&workings);
    let held: Vec<_> = state
        .held_sources
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            fb::HeldSourceState::create(
                builder,
                &fb::HeldSourceStateArgs {
                    holder: row.holder,
                    against: row.against,
                    source: Some(source),
                    unit: row.unit,
                    sinceTurn: row.since_turn,
                },
            )
        })
        .collect();
    let held = builder.create_vector(&held);
    let on_the_way: Vec<_> = state
        .on_the_way
        .iter()
        .map(|row| {
            let source = create_source(builder, &row.source);
            let kind = builder.create_string(&row.kind);
            fb::WarnOnTheWayState::create(
                builder,
                &fb::WarnOnTheWayStateArgs {
                    from: row.from,
                    to: row.to,
                    kind: Some(kind),
                    source: Some(source),
                    party: row.party,
                    returning: row.returning,
                },
            )
        })
        .collect();
    let on_the_way = builder.create_vector(&on_the_way);
    fb::WarnOffSectionArgs {
        hostilities: Some(hostilities),
        refusedDemands: Some(refused),
        leavePromises: Some(promises),
        stayContracts: Some(contracts),
        foreignWorkings: Some(workings),
        stayDefaultTurns: state.stay_default_turns,
        heldSources: Some(held),
        onTheWay: Some(on_the_way),
    }
}

pub(crate) fn serialize_warn_off_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
) -> WIPOffset<fb::WarnOffSection<'a>> {
    let args = create_state(builder, &snapshot.warn_off);
    fb::WarnOffSection::create(builder, &args)
}

pub(crate) fn serialize_warn_off_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
) -> WIPOffset<fb::WarnOffSection<'a>> {
    // `None` means "unchanged this frame": every list is left absent. `Some` restates every list
    // (present, possibly empty), which is how the decoder tells the two apart.
    let args = delta
        .warn_off
        .as_ref()
        .map(|state| create_state(builder, state))
        .unwrap_or_default();
    fb::WarnOffSection::create(builder, &args)
}

// ---------------------------------------------------------------------------
// Decoders — the inverse of every `create_*` above.
// ---------------------------------------------------------------------------

fn decode_state(section: fb::WarnOffSection<'_>) -> WarnOffState {
    WarnOffState {
        hostilities: map_rows(section.hostilities(), |row| HostilityState {
            other_faction: row.otherFaction(),
            since_turn: row.sinceTurn(),
            last_attack_turn: row.lastAttackTurn(),
            started_by: row.startedBy(),
            war_leader: text(row.warLeader()),
        }),
        refused_demands: map_rows(section.refusedDemands(), |row| RefusedDemandState {
            demander: row.demander(),
            refuser: row.refuser(),
            source: decode_source(row.source()),
            turn: row.turn(),
        }),
        leave_promises: map_rows(section.leavePromises(), |row| LeavePromiseState {
            promiser: row.promiser(),
            to: row.to(),
            source: decode_source(row.source()),
            turn: row.turn(),
        }),
        stay_contracts: map_rows(section.stayContracts(), |row| StayContractState {
            id: row.id(),
            payer: row.payer(),
            demander: row.demander(),
            source: decode_source(row.source()),
            goods: decode_goods(row.goods()),
            turns: row.turns(),
            state: text(row.state()),
            ends_turn: row.endsTurn(),
        }),
        foreign_workings: map_rows(section.foreignWorkings(), |row| ForeignWorkingState {
            source: decode_source(row.source()),
            x: row.x(),
            y: row.y(),
            faction: row.faction(),
            band: row.band(),
            ours_too: row.oursToo(),
        }),
        stay_default_turns: section.stayDefaultTurns(),
        held_sources: map_rows(section.heldSources(), |row| HeldSourceState {
            holder: row.holder(),
            against: row.against(),
            source: decode_source(row.source()),
            unit: row.unit(),
            since_turn: row.sinceTurn(),
        }),
        on_the_way: map_rows(section.onTheWay(), |row| WarnOnTheWayState {
            from: row.from(),
            to: row.to(),
            kind: text(row.kind()),
            source: decode_source(row.source()),
            party: row.party(),
            returning: row.returning(),
        }),
    }
}

pub(crate) fn decode_warn_off_section(
    section: fb::WarnOffSection<'_>,
    snapshot: &mut WorldSnapshot,
) {
    snapshot.warn_off = decode_state(section);
}

pub(crate) fn decode_warn_off_section_delta(
    section: fb::WarnOffSection<'_>,
    delta: &mut WorldDelta,
) {
    // The lists are present on a restated section and absent on an unchanged one.
    delta.warn_off = section.hostilities().map(|_| decode_state(section));
}
