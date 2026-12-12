//! Army-section FlatBuffers serialization - the order of battle of the viewer's own army.

use crate::codec::{map_rows, map_rows_if_present, text, FbBuilder};
use crate::state::army::{OccupationState, SightedArmyState, UnitItemState, UnitState};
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
                    targetUnit: unit.target_unit,
                    x: unit.x,
                    y: unit.y,
                    fullStrength: unit.full_strength,
                    fallenLastBattle: unit.fallen_last_battle,
                    lastBattleTurn: unit.last_battle_turn,
                    hasBattle: unit.has_battle,
                    breakPoint: unit.break_point,
                    wounded: unit.wounded,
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
    let sighted = create_sighted(builder, &snapshot.sighted_armies);
    let occupations = create_occupations(builder, &snapshot.occupations);
    fb::ArmySection::create(
        builder,
        &fb::ArmySectionArgs {
            units: Some(units),
            sighted: Some(sighted),
            occupations: Some(occupations),
        },
    )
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
    let sighted = delta
        .sighted_armies
        .as_ref()
        .map(|sighted| create_sighted(builder, sighted));
    let occupations = delta
        .occupations
        .as_ref()
        .map(|rows| create_occupations(builder, rows));
    fb::ArmySection::create(
        builder,
        &fb::ArmySectionArgs {
            units,
            sighted,
            occupations,
        },
    )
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
        target_unit: unit.targetUnit(),
        x: unit.x(),
        y: unit.y(),
        full_strength: unit.fullStrength(),
        fallen_last_battle: unit.fallenLastBattle(),
        last_battle_turn: unit.lastBattleTurn(),
        has_battle: unit.hasBattle(),
        break_point: unit.breakPoint(),
        wounded: unit.wounded(),
    }
}

fn create_occupations<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[OccupationState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::OccupationState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let band_name = builder.create_string(&row.band_name);
            let unit_name = builder.create_string(&row.unit_name);
            let people_name = builder.create_string(&row.people_name);
            fb::OccupationState::create(
                builder,
                &fb::OccupationStateArgs {
                    band: row.band,
                    bandName: Some(band_name),
                    faction: row.faction,
                    unit: row.unit,
                    unitName: Some(unit_name),
                    peopleName: Some(people_name),
                    sinceTurn: row.since_turn,
                    decideByTurn: row.decide_by_turn,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_occupation(row: fb::OccupationState<'_>) -> OccupationState {
    OccupationState {
        band: row.band(),
        band_name: text(row.bandName()),
        faction: row.faction(),
        unit: row.unit(),
        unit_name: text(row.unitName()),
        people_name: text(row.peopleName()),
        since_turn: row.sinceTurn(),
        decide_by_turn: row.decideByTurn(),
    }
}

fn create_sighted<'a>(
    builder: &mut FbBuilder<'a>,
    sighted: &[SightedArmyState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::SightedArmyState<'a>>>> {
    let offsets: Vec<_> = sighted
        .iter()
        .map(|army| {
            let unit_name = builder.create_string(&army.unit_name);
            let people_name = builder.create_string(&army.people_name);
            let level_word = builder.create_string(&army.level_word);
            let status = builder.create_string(&army.status);
            let toward_name = builder.create_string(&army.toward_band_name);
            let kind = builder.create_string(&army.kind);
            fb::SightedArmyState::create(
                builder,
                &fb::SightedArmyStateArgs {
                    unit: army.unit,
                    faction: army.faction,
                    unitName: Some(unit_name),
                    peopleName: Some(people_name),
                    x: army.x,
                    y: army.y,
                    size: army.size,
                    firstSeenTurn: army.first_seen_turn,
                    level: army.level,
                    levelWord: Some(level_word),
                    status: Some(status),
                    prevX: army.prev_x,
                    prevY: army.prev_y,
                    inSight: army.in_sight,
                    lastSeenTurn: army.last_seen_turn,
                    towardBand: army.toward_band,
                    towardBandName: Some(toward_name),
                    hexesAway: army.hexes_away,
                    turnsToReach: army.turns_to_reach,
                    kind: Some(kind),
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_sighted(army: fb::SightedArmyState<'_>) -> SightedArmyState {
    SightedArmyState {
        unit: army.unit(),
        faction: army.faction(),
        unit_name: text(army.unitName()),
        people_name: text(army.peopleName()),
        x: army.x(),
        y: army.y(),
        size: army.size(),
        first_seen_turn: army.firstSeenTurn(),
        level: army.level(),
        level_word: text(army.levelWord()),
        status: text(army.status()),
        prev_x: army.prevX(),
        prev_y: army.prevY(),
        in_sight: army.inSight(),
        last_seen_turn: army.lastSeenTurn(),
        toward_band: army.towardBand(),
        toward_band_name: text(army.towardBandName()),
        hexes_away: army.hexesAway(),
        turns_to_reach: army.turnsToReach(),
        kind: text(army.kind()),
    }
}

pub(crate) fn decode_army_section(section: fb::ArmySection<'_>, snapshot: &mut WorldSnapshot) {
    snapshot.army = map_rows(section.units(), decode_unit);
    snapshot.sighted_armies = map_rows(section.sighted(), decode_sighted);
    snapshot.occupations = map_rows(section.occupations(), decode_occupation);
}

pub(crate) fn decode_army_section_delta(section: fb::ArmySection<'_>, delta: &mut WorldDelta) {
    // Absent is "unchanged this frame", exactly as the serializer left it.
    delta.army = map_rows_if_present(section.units(), decode_unit);
    delta.sighted_armies = map_rows_if_present(section.sighted(), decode_sighted);
    delta.occupations = map_rows_if_present(section.occupations(), decode_occupation);
}
