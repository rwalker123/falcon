//! Army-section FlatBuffers serialization - the order of battle of the viewer's own army.

use crate::codec::{decode_strings, map_rows, map_rows_if_present, text, FbBuilder};
use crate::state::army::{
    ArmyLearningState, AttackWalkState, MusterPointState, MusterWalkState, OccupationState,
    SightedArmyState, SightedLeaderState, SightedWeaponState, StationWalkState, UnitHelperState,
    UnitItemState, UnitState,
};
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
                    let item = builder.shared_string(&row.item);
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
            let kind = builder.shared_string(&unit.kind);
            let level_word = builder.shared_string(&unit.level_word);
            let name = builder.shared_string(&unit.name);
            let leader = builder.shared_string(&unit.leader);
            let government = builder.shared_string(&unit.government);
            let front_order = builder.shared_string(&unit.front_order);
            let status = builder.shared_string(&unit.status);
            let target_name = builder.shared_string(&unit.target_name);
            let readiness_word = builder.shared_string(&unit.readiness_word);
            let helper_rows: Vec<_> = unit
                .helpers
                .iter()
                .map(|helper| {
                    let reach = builder.shared_string(&helper.reach);
                    fb::UnitHelperState::create(
                        builder,
                        &fb::UnitHelperStateArgs {
                            unit: helper.unit,
                            leaderId: helper.leader_id,
                            percent: helper.percent,
                            reach: Some(reach),
                        },
                    )
                })
                .collect();
            let helpers = builder.create_vector(&helper_rows);
            let hq_goal_kind = builder.shared_string(&unit.hq_goal_kind);
            let command_medium = builder.shared_string(&unit.command_medium);
            let target_source = crate::codec::warn_off::create_source(builder, &unit.target_source);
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
                    homeBand: unit.home_band,
                    hasHomeBand: unit.has_home_band,
                    warriors: unit.warriors,
                    soldiersWant: unit.soldiers_want,
                    tribe: unit.tribe,
                    hasTribe: unit.has_tribe,
                    government: Some(government),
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
                    fallenLastBattle: unit.fallen_last_battle,
                    lastBattleTurn: unit.last_battle_turn,
                    hasBattle: unit.has_battle,
                    breakPoint: unit.break_point,
                    wounded: unit.wounded,
                    strengthLastBattle: unit.strength_last_battle,
                    strength: unit.strength,
                    readiness: unit.readiness,
                    readinessWord: Some(readiness_word),
                    nearBreaking: unit.near_breaking,
                    stationBand: unit.station_band,
                    walkingTo: unit.walking_to,
                    walkTurnsLeft: unit.walk_turns_left,
                    hasStation: unit.has_station,
                    hasMuster: unit.has_muster,
                    musterX: unit.muster_x,
                    musterY: unit.muster_y,
                    musterIn: unit.muster_in,
                    musterOf: unit.muster_of,
                    leftHomeTurn: unit.left_home_turn,
                    leaderId: unit.leader_id,
                    leaderPoints: unit.leader_points,
                    leaderPrice: unit.leader_price,
                    helpPercent: unit.help_percent,
                    helpers: Some(helpers),
                    shaken: unit.shaken,
                    hasHeadquarters: unit.has_headquarters,
                    hqPeople: unit.hq_people,
                    hqWant: unit.hq_want,
                    hqX: unit.hq_x,
                    hqY: unit.hq_y,
                    hqGoalKind: Some(hq_goal_kind),
                    hqGoalBand: unit.hq_goal_band,
                    hqGoalUnit: unit.hq_goal_unit,
                    hqGoalX: unit.hq_goal_x,
                    hqGoalY: unit.hq_goal_y,
                    hqTurnsLeft: unit.hq_turns_left,
                    commandRange: unit.command_range,
                    commandMedium: Some(command_medium),
                    hqExposed: unit.hq_exposed,
                    hqEnemyDistance: unit.hq_enemy_distance,
                    lostLeader: unit.lost_leader,
                    hqEnemyNear: unit.hq_enemy_near,
                    hqUnits: unit.hq_units,
                    hqUnitsLimit: unit.hq_units_limit,
                    targetSource: Some(target_source),
                    targetSourceFaction: unit.target_source_faction,
                    hasTargetSourceFaction: unit.has_target_source_faction,
                    canRaze: unit.can_raze,
                    canTake: unit.can_take,
                    takeBand: unit.take_band,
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
    let learning = create_learning(builder, &snapshot.army_learning);
    let station_walks = create_station_walks(builder, &snapshot.station_walks);
    let attack_walks = create_attack_walks(builder, &snapshot.attack_walks);
    let muster_points = create_muster_points(builder, &snapshot.muster_points);
    let muster_walks = create_muster_walks(builder, &snapshot.muster_walks);
    fb::ArmySection::create(
        builder,
        &fb::ArmySectionArgs {
            units: Some(units),
            sighted: Some(sighted),
            occupations: Some(occupations),
            learning: Some(learning),
            stationWalks: Some(station_walks),
            attackWalks: Some(attack_walks),
            musterPoints: Some(muster_points),
            musterWalks: Some(muster_walks),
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
    let learning = delta
        .army_learning
        .as_ref()
        .map(|learning| create_learning(builder, learning));
    let station_walks = delta
        .station_walks
        .as_ref()
        .map(|rows| create_station_walks(builder, rows));
    let attack_walks = delta
        .attack_walks
        .as_ref()
        .map(|rows| create_attack_walks(builder, rows));
    let muster_points = delta
        .muster_points
        .as_ref()
        .map(|rows| create_muster_points(builder, rows));
    let muster_walks = delta
        .muster_walks
        .as_ref()
        .map(|rows| create_muster_walks(builder, rows));
    fb::ArmySection::create(
        builder,
        &fb::ArmySectionArgs {
            units,
            sighted,
            occupations,
            learning,
            stationWalks: station_walks,
            attackWalks: attack_walks,
            musterPoints: muster_points,
            musterWalks: muster_walks,
        },
    )
}

fn decode_station_walk(row: fb::StationWalkState<'_>) -> StationWalkState {
    StationWalkState {
        from_band: row.fromBand(),
        to_band: row.toBand(),
        turns: row.turns(),
    }
}

fn decode_muster_point(row: fb::MusterPointState<'_>) -> MusterPointState {
    MusterPointState {
        id: row.id(),
        name: text(row.name()),
        x: row.x(),
        y: row.y(),
        is_default: row.isDefault(),
    }
}

fn decode_muster_walk(row: fb::MusterWalkState<'_>) -> MusterWalkState {
    MusterWalkState {
        unit: row.unit(),
        point: row.point(),
        turns: row.turns(),
    }
}

fn decode_attack_walk(row: fb::AttackWalkState<'_>) -> AttackWalkState {
    AttackWalkState {
        unit: row.unit(),
        enemy_unit: row.enemyUnit(),
        turns: row.turns(),
    }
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
        home_band: unit.homeBand(),
        has_home_band: unit.hasHomeBand(),
        warriors: unit.warriors(),
        soldiers_want: unit.soldiersWant(),
        tribe: unit.tribe(),
        has_tribe: unit.hasTribe(),
        government: text(unit.government()),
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
        fallen_last_battle: unit.fallenLastBattle(),
        last_battle_turn: unit.lastBattleTurn(),
        has_battle: unit.hasBattle(),
        break_point: unit.breakPoint(),
        wounded: unit.wounded(),
        strength_last_battle: unit.strengthLastBattle(),
        strength: unit.strength(),
        readiness: unit.readiness(),
        readiness_word: text(unit.readinessWord()),
        near_breaking: unit.nearBreaking(),
        station_band: unit.stationBand(),
        walking_to: unit.walkingTo(),
        walk_turns_left: unit.walkTurnsLeft(),
        has_station: unit.hasStation(),
        has_muster: unit.hasMuster(),
        muster_x: unit.musterX(),
        muster_y: unit.musterY(),
        muster_in: unit.musterIn(),
        muster_of: unit.musterOf(),
        left_home_turn: unit.leftHomeTurn(),
        leader_id: unit.leaderId(),
        leader_points: unit.leaderPoints(),
        leader_price: unit.leaderPrice(),
        help_percent: unit.helpPercent(),
        helpers: map_rows(unit.helpers(), |row| UnitHelperState {
            unit: row.unit(),
            leader_id: row.leaderId(),
            percent: row.percent(),
            reach: text(row.reach()),
        }),
        shaken: unit.shaken(),
        has_headquarters: unit.hasHeadquarters(),
        hq_people: unit.hqPeople(),
        hq_want: unit.hqWant(),
        hq_x: unit.hqX(),
        hq_y: unit.hqY(),
        hq_goal_kind: text(unit.hqGoalKind()),
        hq_goal_band: unit.hqGoalBand(),
        hq_goal_unit: unit.hqGoalUnit(),
        hq_goal_x: unit.hqGoalX(),
        hq_goal_y: unit.hqGoalY(),
        hq_turns_left: unit.hqTurnsLeft(),
        command_range: unit.commandRange(),
        command_medium: text(unit.commandMedium()),
        hq_exposed: unit.hqExposed(),
        hq_enemy_distance: unit.hqEnemyDistance(),
        lost_leader: unit.lostLeader(),
        hq_enemy_near: unit.hqEnemyNear(),
        hq_units: unit.hqUnits(),
        hq_units_limit: unit.hqUnitsLimit(),
        target_source: crate::codec::warn_off::decode_source(unit.targetSource()),
        target_source_faction: unit.targetSourceFaction(),
        has_target_source_faction: unit.hasTargetSourceFaction(),
        can_raze: unit.canRaze(),
        can_take: unit.canTake(),
        take_band: unit.takeBand(),
    }
}

fn create_learning<'a>(
    builder: &mut FbBuilder<'a>,
    learning: &ArmyLearningState,
) -> WIPOffset<fb::ArmyLearning<'a>> {
    let learned_word = builder.shared_string(&learning.learned_word);
    let next_word = builder.shared_string(&learning.next_word);
    let ladder_words: Vec<_> = learning
        .ladder
        .iter()
        .map(|word| builder.shared_string(word))
        .collect();
    let ladder = builder.create_vector(&ladder_words);
    fb::ArmyLearning::create(
        builder,
        &fb::ArmyLearningArgs {
            learnedLevel: learning.learned_level,
            learnedWord: Some(learned_word),
            nextWord: Some(next_word),
            battlesFought: learning.battles_fought,
            battlesToNext: learning.battles_to_next,
            guardCapTribe: learning.guard_cap_tribe,
            guardCapCity: learning.guard_cap_city,
            ladder: Some(ladder),
            battlesPerSize: learning.battles_per_size,
            intelWeaponsTiles: learning.intel_weapons_tiles,
            intelWoundedTiles: learning.intel_wounded_tiles,
            readinessFreshAt: learning.readiness_fresh_at,
            readinessWornAt: learning.readiness_worn_at,
            nearBreakingMorale: learning.near_breaking_morale,
        },
    )
}

fn decode_learning(learning: fb::ArmyLearning<'_>) -> ArmyLearningState {
    ArmyLearningState {
        learned_level: learning.learnedLevel(),
        learned_word: text(learning.learnedWord()),
        next_word: text(learning.nextWord()),
        battles_fought: learning.battlesFought(),
        battles_to_next: learning.battlesToNext(),
        guard_cap_tribe: learning.guardCapTribe(),
        guard_cap_city: learning.guardCapCity(),
        ladder: decode_strings(learning.ladder()),
        battles_per_size: learning.battlesPerSize(),
        intel_weapons_tiles: learning.intelWeaponsTiles(),
        intel_wounded_tiles: learning.intelWoundedTiles(),
        readiness_fresh_at: learning.readinessFreshAt(),
        readiness_worn_at: learning.readinessWornAt(),
        near_breaking_morale: learning.nearBreakingMorale(),
    }
}

fn create_station_walks<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[StationWalkState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::StationWalkState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            fb::StationWalkState::create(
                builder,
                &fb::StationWalkStateArgs {
                    fromBand: row.from_band,
                    toBand: row.to_band,
                    turns: row.turns,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_muster_points<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[MusterPointState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::MusterPointState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let name = builder.shared_string(&row.name);
            fb::MusterPointState::create(
                builder,
                &fb::MusterPointStateArgs {
                    id: row.id,
                    name: Some(name),
                    x: row.x,
                    y: row.y,
                    isDefault: row.is_default,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_muster_walks<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[MusterWalkState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::MusterWalkState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            fb::MusterWalkState::create(
                builder,
                &fb::MusterWalkStateArgs {
                    unit: row.unit,
                    point: row.point,
                    turns: row.turns,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_attack_walks<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[AttackWalkState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::AttackWalkState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            fb::AttackWalkState::create(
                builder,
                &fb::AttackWalkStateArgs {
                    unit: row.unit,
                    enemyUnit: row.enemy_unit,
                    turns: row.turns,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_occupations<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[OccupationState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::OccupationState<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let band_name = builder.shared_string(&row.band_name);
            let unit_name = builder.shared_string(&row.unit_name);
            let people_name = builder.shared_string(&row.people_name);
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
            let unit_name = builder.shared_string(&army.unit_name);
            let people_name = builder.shared_string(&army.people_name);
            let level_word = builder.shared_string(&army.level_word);
            let status = builder.shared_string(&army.status);
            let toward_name = builder.shared_string(&army.toward_band_name);
            let kind = builder.shared_string(&army.kind);
            let front_order = builder.shared_string(&army.front_order);
            let weapon_offsets: Vec<_> = army
                .weapons
                .iter()
                .map(|weapon| {
                    let item = builder.shared_string(&weapon.item);
                    let name = builder.shared_string(&weapon.name);
                    fb::SightedWeaponState::create(
                        builder,
                        &fb::SightedWeaponStateArgs {
                            item: Some(item),
                            name: Some(name),
                            count: weapon.count,
                        },
                    )
                })
                .collect();
            let weapons = builder.create_vector(&weapon_offsets);
            let readiness_word = builder.shared_string(&army.readiness_word);
            let chain_offsets: Vec<_> = army
                .chain
                .iter()
                .map(|leader| {
                    let name = builder.shared_string(&leader.name);
                    let level_word = builder.shared_string(&leader.level_word);
                    fb::SightedLeaderState::create(
                        builder,
                        &fb::SightedLeaderStateArgs {
                            unit: leader.unit,
                            name: Some(name),
                            level: leader.level,
                            levelWord: Some(level_word),
                        },
                    )
                })
                .collect();
            let chain = builder.create_vector(&chain_offsets);
            fb::SightedArmyState::create(
                builder,
                &fb::SightedArmyStateArgs {
                    unit: army.unit,
                    faction: army.faction,
                    unitName: Some(unit_name),
                    peopleName: Some(people_name),
                    x: army.x,
                    y: army.y,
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
                    sizeLow: army.size_low,
                    sizeHigh: army.size_high,
                    certainty: army.certainty,
                    weapons: Some(weapons),
                    hasWeapons: army.has_weapons,
                    weaponsSeenTurn: army.weapons_seen_turn,
                    wounded: army.wounded,
                    hasWounded: army.has_wounded,
                    woundedSeenTurn: army.wounded_seen_turn,
                    followedTurns: army.followed_turns,
                    hasStance: army.has_stance,
                    defenceShare: army.defence_share,
                    hasFront: army.has_front,
                    frontOrder: Some(front_order),
                    hasPursue: army.has_pursue,
                    pursue: army.pursue,
                    ordersSeenTurn: army.orders_seen_turn,
                    hasStrength: army.has_strength,
                    strengthLow: army.strength_low,
                    strengthHigh: army.strength_high,
                    hasReadiness: army.has_readiness,
                    readiness: army.readiness,
                    readinessWord: Some(readiness_word),
                    fatigue: army.fatigue,
                    madeOut: army.made_out,
                    chain: Some(chain),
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
        size_low: army.sizeLow(),
        size_high: army.sizeHigh(),
        certainty: army.certainty(),
        weapons: map_rows(army.weapons(), |weapon| SightedWeaponState {
            item: text(weapon.item()),
            name: text(weapon.name()),
            count: weapon.count(),
        }),
        has_weapons: army.hasWeapons(),
        weapons_seen_turn: army.weaponsSeenTurn(),
        wounded: army.wounded(),
        has_wounded: army.hasWounded(),
        wounded_seen_turn: army.woundedSeenTurn(),
        followed_turns: army.followedTurns(),
        has_stance: army.hasStance(),
        defence_share: army.defenceShare(),
        has_front: army.hasFront(),
        front_order: text(army.frontOrder()),
        has_pursue: army.hasPursue(),
        pursue: army.pursue(),
        orders_seen_turn: army.ordersSeenTurn(),
        has_strength: army.hasStrength(),
        strength_low: army.strengthLow(),
        strength_high: army.strengthHigh(),
        has_readiness: army.hasReadiness(),
        readiness: army.readiness(),
        readiness_word: text(army.readinessWord()),
        fatigue: army.fatigue(),
        made_out: army.madeOut(),
        chain: map_rows(army.chain(), |leader| SightedLeaderState {
            unit: leader.unit(),
            name: text(leader.name()),
            level: leader.level(),
            level_word: text(leader.levelWord()),
        }),
    }
}

pub(crate) fn decode_army_section(section: fb::ArmySection<'_>, snapshot: &mut WorldSnapshot) {
    snapshot.army = map_rows(section.units(), decode_unit);
    snapshot.sighted_armies = map_rows(section.sighted(), decode_sighted);
    snapshot.occupations = map_rows(section.occupations(), decode_occupation);
    snapshot.army_learning = section.learning().map(decode_learning).unwrap_or_default();
    snapshot.station_walks = map_rows(section.stationWalks(), decode_station_walk);
    snapshot.attack_walks = map_rows(section.attackWalks(), decode_attack_walk);
    snapshot.muster_points = map_rows(section.musterPoints(), decode_muster_point);
    snapshot.muster_walks = map_rows(section.musterWalks(), decode_muster_walk);
}

pub(crate) fn decode_army_section_delta(section: fb::ArmySection<'_>, delta: &mut WorldDelta) {
    // Absent is "unchanged this frame", exactly as the serializer left it.
    delta.army = map_rows_if_present(section.units(), decode_unit);
    delta.sighted_armies = map_rows_if_present(section.sighted(), decode_sighted);
    delta.occupations = map_rows_if_present(section.occupations(), decode_occupation);
    delta.army_learning = section.learning().map(decode_learning);
    delta.station_walks = map_rows_if_present(section.stationWalks(), decode_station_walk);
    delta.attack_walks = map_rows_if_present(section.attackWalks(), decode_attack_walk);
    delta.muster_points = map_rows_if_present(section.musterPoints(), decode_muster_point);
    delta.muster_walks = map_rows_if_present(section.musterWalks(), decode_muster_walk);
}
