//! Army-section FlatBuffers serialization - the order of battle of the viewer's own army.

use crate::codec::{map_rows, map_rows_if_present, text, FbBuilder};
use crate::state::army::{UnitItemState, UnitState};
use crate::world::{WorldDelta, WorldSnapshot};
use flatbuffers::WIPOffset;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

fn create_units<'a>(
    builder: &mut FbBuilder<'a>,
    units: &[UnitState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::UnitState<'a>>>> {
    let offsets: Vec<_> = units
        .iter()
        .map(|unit| {
            let rows: Vec<_> = unit
                .requested
                .iter()
                .map(|row| {
                    let item = builder.create_string(&row.item);
                    fb::UnitItemState::create(
                        builder,
                        &fb::UnitItemStateArgs {
                            item: Some(item),
                            requested: row.requested,
                            isDefault: row.is_default,
                            has: row.has,
                        },
                    )
                })
                .collect();
            let requested = builder.create_vector(&rows);
            let kind = builder.create_string(&unit.kind);
            let level_word = builder.create_string(&unit.level_word);
            let name = builder.create_string(&unit.name);
            let leader = builder.create_string(&unit.leader);
            let front_order = builder.create_string(&unit.front_order);
            let status = builder.create_string(&unit.status);
            let target_name = builder.create_string(&unit.target_name);
            fb::UnitState::create(
                builder,
                &fb::UnitStateArgs {
                    id: unit.id,
                    parent: unit.parent,
                    kind: Some(kind),
                    level: unit.level,
                    levelWord: Some(level_word),
                    name: Some(name),
                    leader: Some(leader),
                    band: unit.band,
                    hasBand: unit.has_band,
                    warriors: unit.warriors,
                    ownOrders: unit.own_orders,
                    ordersFrom: unit.orders_from,
                    defenceShare: unit.defence_share,
                    frontOrder: Some(front_order),
                    pursue: unit.pursue,
                    requested: Some(requested),
                    status: Some(status),
                    targetBand: unit.target_band,
                    targetName: Some(target_name),
                    foodTurns: unit.food_turns,
                    inSupply: unit.in_supply,
                    battle: unit.battle,
                    morale: unit.morale,
                    fatigue: unit.fatigue,
                    routed: unit.routed,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

pub(crate) fn serialize_army_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
) -> WIPOffset<fb::ArmySection<'a>> {
    let units = create_units(builder, &snapshot.army);
    fb::ArmySection::create(builder, &fb::ArmySectionArgs { units: Some(units) })
}

pub(crate) fn serialize_army_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
) -> WIPOffset<fb::ArmySection<'a>> {
    // `None` means "unchanged this frame"; the whole list is re-sent when it changes.
    let units = delta
        .army
        .as_ref()
        .map(|units| create_units(builder, units));
    fb::ArmySection::create(builder, &fb::ArmySectionArgs { units })
}

fn decode_unit(unit: fb::UnitState<'_>) -> UnitState {
    UnitState {
        id: unit.id(),
        parent: unit.parent(),
        kind: text(unit.kind()),
        level: unit.level(),
        level_word: text(unit.levelWord()),
        name: text(unit.name()),
        leader: text(unit.leader()),
        band: unit.band(),
        has_band: unit.hasBand(),
        warriors: unit.warriors(),
        own_orders: unit.ownOrders(),
        orders_from: unit.ordersFrom(),
        defence_share: unit.defenceShare(),
        front_order: text(unit.frontOrder()),
        pursue: unit.pursue(),
        requested: map_rows(unit.requested(), |row| UnitItemState {
            item: text(row.item()),
            requested: row.requested(),
            is_default: row.isDefault(),
            has: row.has(),
        }),
        status: text(unit.status()),
        target_band: unit.targetBand(),
        target_name: text(unit.targetName()),
        food_turns: unit.foodTurns(),
        in_supply: unit.inSupply(),
        battle: unit.battle(),
        morale: unit.morale(),
        fatigue: unit.fatigue(),
        routed: unit.routed(),
    }
}

pub(crate) fn decode_army_section(section: fb::ArmySection<'_>, snapshot: &mut WorldSnapshot) {
    snapshot.army = map_rows(section.units(), decode_unit);
}

pub(crate) fn decode_army_section_delta(section: fb::ArmySection<'_>, delta: &mut WorldDelta) {
    // Absent is "unchanged this frame", exactly as the serializer left it.
    delta.army = map_rows_if_present(section.units(), decode_unit);
}
