//! Battles-section FlatBuffers serialization - the fights at the viewer's camps, plus the Warrior
//! card's toe rows the cohort carries.

use crate::codec::{map_rows, map_rows_if_present, text, FbBuilder};
use crate::state::battles::{
    BattleContingentState, BattleGroupState, BattleRoundGroupState, BattleRoundState, BattleState,
    BattleToeRowState,
};
use crate::world::{WorldDelta, WorldSnapshot};
use flatbuffers::WIPOffset;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

/// The toe rows of a cohort's Warrior card.
pub(crate) fn create_toe_rows<'a>(
    builder: &mut FbBuilder<'a>,
    rows: &[BattleToeRowState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::BattleToeRow<'a>>>> {
    let offsets: Vec<_> = rows
        .iter()
        .map(|row| {
            let stance = builder.shared_string(&row.stance);
            let item = builder.shared_string(&row.item);
            fb::BattleToeRow::create(
                builder,
                &fb::BattleToeRowArgs {
                    stance: Some(stance),
                    item: Some(item),
                    count: row.count,
                    attack: row.attack,
                    defense: row.defense,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

pub(crate) fn decode_toe_rows(
    rows: Option<flatbuffers::Vector<'_, flatbuffers::ForwardsUOffset<fb::BattleToeRow<'_>>>>,
) -> Vec<BattleToeRowState> {
    map_rows(rows, |row| BattleToeRowState {
        stance: text(row.stance()),
        item: text(row.item()),
        count: row.count(),
        attack: row.attack(),
        defense: row.defense(),
    })
}

fn create_groups<'a>(
    builder: &mut FbBuilder<'a>,
    groups: &[BattleGroupState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::BattleGroupState<'a>>>> {
    let offsets: Vec<_> = groups
        .iter()
        .map(|group| {
            let contingents: Vec<_> = group
                .contingents
                .iter()
                .map(|c| {
                    let weapon = builder.shared_string(&c.weapon);
                    let tier = builder.shared_string(&c.tier);
                    let stance = builder.shared_string(&c.stance);
                    fb::BattleContingentState::create(
                        builder,
                        &fb::BattleContingentStateArgs {
                            weapon: Some(weapon),
                            tier: Some(tier),
                            stance: Some(stance),
                            standing: c.standing,
                            attack: c.attack,
                            defense: c.defense,
                            tiredness: c.tiredness,
                        },
                    )
                })
                .collect();
            let contingents = builder.create_vector(&contingents);
            let kind = builder.shared_string(&group.kind);
            let order = builder.shared_string(&group.order);
            let front_order = builder.shared_string(&group.front_order);
            let skill_tier = builder.shared_string(&group.skill_tier);
            let unit_name = builder.shared_string(&group.unit_name);
            fb::BattleGroupState::create(
                builder,
                &fb::BattleGroupStateArgs {
                    kind: Some(kind),
                    startCount: group.start_count,
                    standing: group.standing,
                    killed: group.killed,
                    wounded: group.wounded,
                    broken: group.broken,
                    order: Some(order),
                    pursue: group.pursue,
                    contingents: Some(contingents),
                    breakPoint: group.break_point,
                    frontOrder: Some(front_order),
                    tiredness: group.tiredness,
                    skill: group.skill,
                    skillTier: Some(skill_tier),
                    unitId: group.unit_id,
                    unitName: Some(unit_name),
                    unitFaction: group.unit_faction,
                    strength: group.strength,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn create_round_log<'a>(
    builder: &mut FbBuilder<'a>,
    log: &[BattleRoundState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::BattleRoundState<'a>>>> {
    let offsets: Vec<_> = log
        .iter()
        .map(|round| {
            let groups: Vec<_> = round
                .groups
                .iter()
                .map(|group| {
                    fb::BattleRoundGroupState::create(
                        builder,
                        &fb::BattleRoundGroupStateArgs {
                            standing: group.standing,
                            killed: group.killed,
                            wounded: group.wounded,
                            broken: group.broken,
                        },
                    )
                })
                .collect();
            let groups = builder.create_vector(&groups);
            fb::BattleRoundState::create(
                builder,
                &fb::BattleRoundStateArgs {
                    round: round.round,
                    groups: Some(groups),
                    hiddenKilled: round.hidden_killed,
                    hiddenWounded: round.hidden_wounded,
                    turn: round.turn,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_round(round: fb::BattleRoundState<'_>) -> BattleRoundState {
    BattleRoundState {
        round: round.round(),
        groups: map_rows(round.groups(), |group: fb::BattleRoundGroupState<'_>| {
            BattleRoundGroupState {
                standing: group.standing(),
                killed: group.killed(),
                wounded: group.wounded(),
                broken: group.broken(),
            }
        }),
        hidden_killed: round.hiddenKilled(),
        hidden_wounded: round.hiddenWounded(),
        turn: round.turn(),
    }
}

fn create_battles<'a>(
    builder: &mut FbBuilder<'a>,
    battles: &[BattleState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::BattleState<'a>>>> {
    let offsets: Vec<_> = battles
        .iter()
        .map(|battle| {
            let groups = create_groups(builder, &battle.groups);
            let attacker = builder.shared_string(&battle.attacker);
            let species = builder.shared_string(&battle.species);
            let outcome = builder.shared_string(&battle.outcome);
            let attacker_kind = builder.shared_string(&battle.attacker_kind);
            let attacker_name = builder.shared_string(&battle.attacker_name);
            let site_kind = builder.shared_string(&battle.site_kind);
            let attacker_animal = builder.shared_string(&battle.attacker_animal);
            let attacker_animals = builder.shared_string(&battle.attacker_animals);
            let round_log = create_round_log(builder, &battle.round_log);
            let camp_name = builder.create_string(&battle.camp_name);
            fb::BattleState::create(
                builder,
                &fb::BattleStateArgs {
                    id: battle.id,
                    camp: battle.camp,
                    attacker: Some(attacker),
                    species: Some(species),
                    startedTurn: battle.started_turn,
                    roundsFought: battle.rounds_fought,
                    outcome: Some(outcome),
                    groups: Some(groups),
                    surprisedDefence: battle.surprised_defence,
                    surprisedAttack: battle.surprised_attack,
                    attackerKind: Some(attacker_kind),
                    attackerFaction: battle.attacker_faction,
                    hasAttackerFaction: battle.has_attacker_faction,
                    attackerUnit: battle.attacker_unit,
                    attackerName: Some(attacker_name),
                    siteKind: Some(site_kind),
                    fieldX: battle.field_x,
                    fieldY: battle.field_y,
                    roundLog: Some(round_log),
                    hiddenKilled: battle.hidden_killed,
                    hiddenWounded: battle.hidden_wounded,
                    campFaction: battle.camp_faction,
                    hasCampFaction: battle.has_camp_faction,
                    campName: Some(camp_name),
                    campX: battle.camp_x,
                    campY: battle.camp_y,
                    attackerAnimal: Some(attacker_animal),
                    attackerAnimals: Some(attacker_animals),
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

pub(crate) fn serialize_battles_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
) -> WIPOffset<fb::BattlesSection<'a>> {
    let battles = create_battles(builder, &snapshot.battles);
    fb::BattlesSection::create(
        builder,
        &fb::BattlesSectionArgs {
            battles: Some(battles),
        },
    )
}

pub(crate) fn serialize_battles_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
) -> WIPOffset<fb::BattlesSection<'a>> {
    // `None` means "unchanged this frame"; the whole list is re-sent when it changes.
    let battles = delta
        .battles
        .as_ref()
        .map(|battles| create_battles(builder, battles));
    fb::BattlesSection::create(builder, &fb::BattlesSectionArgs { battles })
}

// ---------------------------------------------------------------------------
// Decoders - the inverse of every `create_*` above.
// ---------------------------------------------------------------------------

fn decode_group(group: fb::BattleGroupState<'_>) -> BattleGroupState {
    BattleGroupState {
        kind: text(group.kind()),
        start_count: group.startCount(),
        standing: group.standing(),
        killed: group.killed(),
        wounded: group.wounded(),
        broken: group.broken(),
        order: text(group.order()),
        pursue: group.pursue(),
        break_point: group.breakPoint(),
        front_order: text(group.frontOrder()),
        tiredness: group.tiredness(),
        skill: group.skill(),
        skill_tier: text(group.skillTier()),
        unit_id: group.unitId(),
        unit_name: text(group.unitName()),
        unit_faction: group.unitFaction(),
        strength: group.strength(),
        contingents: map_rows(group.contingents(), |c| BattleContingentState {
            weapon: text(c.weapon()),
            tier: text(c.tier()),
            stance: text(c.stance()),
            standing: c.standing(),
            attack: c.attack(),
            defense: c.defense(),
            tiredness: c.tiredness(),
        }),
    }
}

fn decode_battle(battle: fb::BattleState<'_>) -> BattleState {
    BattleState {
        id: battle.id(),
        camp: battle.camp(),
        attacker: text(battle.attacker()),
        species: text(battle.species()),
        started_turn: battle.startedTurn(),
        rounds_fought: battle.roundsFought(),
        outcome: text(battle.outcome()),
        groups: map_rows(battle.groups(), decode_group),
        surprised_defence: battle.surprisedDefence(),
        surprised_attack: battle.surprisedAttack(),
        attacker_kind: text(battle.attackerKind()),
        attacker_faction: battle.attackerFaction(),
        has_attacker_faction: battle.hasAttackerFaction(),
        attacker_unit: battle.attackerUnit(),
        attacker_name: text(battle.attackerName()),
        site_kind: text(battle.siteKind()),
        field_x: battle.fieldX(),
        field_y: battle.fieldY(),
        round_log: map_rows(battle.roundLog(), decode_round),
        hidden_killed: battle.hiddenKilled(),
        hidden_wounded: battle.hiddenWounded(),
        camp_faction: battle.campFaction(),
        has_camp_faction: battle.hasCampFaction(),
        camp_name: text(battle.campName()),
        camp_x: battle.campX(),
        camp_y: battle.campY(),
        attacker_animal: text(battle.attackerAnimal()),
        attacker_animals: text(battle.attackerAnimals()),
    }
}

pub(crate) fn decode_battles_section(
    section: fb::BattlesSection<'_>,
    snapshot: &mut WorldSnapshot,
) {
    snapshot.battles = map_rows(section.battles(), decode_battle);
}

pub(crate) fn decode_battles_section_delta(
    section: fb::BattlesSection<'_>,
    delta: &mut WorldDelta,
) {
    // Absent is "unchanged this frame", exactly as the serializer left it.
    delta.battles = map_rows_if_present(section.battles(), decode_battle);
}
