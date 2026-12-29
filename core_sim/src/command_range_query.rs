//! **`command_range`**: what a unit's headquarters would reach from a hex, and for a soldier unit what
//! it would fight at under a leader, answered off the one [`crate::leader_help::CommandView`] the
//! battle and the wire read. Read-only.

use bevy::math::UVec2;
use bevy::prelude::World;
use sim_runtime::{query_error, CommandRangeQuery, CommandRangeReply, QueryReply};

use crate::army::sighting::SightedArmies;
use crate::army::UnitId;
use crate::leader_help::{config_of_world, reach_factor, view_of_world, HelpReach};
use crate::leaders::LeaderId;
use crate::movement_config::MovementConfigHandle;
use crate::orders::FactionId;
use crate::snapshot::command::PERCENT;
use crate::travel::{Goal, TravelGrounds, Traveller};

fn failure(token: &str) -> QueryReply {
    QueryReply::Error(token.to_string())
}

pub(crate) fn answer_command_range(world: &mut World, ask: &CommandRangeQuery) -> QueryReply {
    crate::army::sync_order_of_battle_world(world);
    let faction = FactionId(ask.faction_id);
    let config = config_of_world(world);
    let Some(view) = view_of_world(world, &config) else {
        return failure(query_error::UNKNOWN_UNIT);
    };
    let unit = UnitId(ask.unit_id);
    let Some(found) = view.oob.get(unit).filter(|u| u.faction == faction) else {
        return failure(query_error::UNKNOWN_UNIT);
    };
    let leader = if ask.leader_id == 0 {
        view.leader_of(unit)
    } else {
        match view
            .registry
            .get(LeaderId(ask.leader_id))
            .filter(|leader| leader.faction == faction)
        {
            Some(leader) => Some(leader),
            None => return failure(query_error::UNKNOWN_LEADER),
        }
    };
    let Some(headquarters) = &found.headquarters else {
        if !found.holds_soldiers() {
            return failure(query_error::NO_HEADQUARTERS);
        }
        return QueryReply::CommandRange(Box::new(CommandRangeReply {
            help_percent: view.help_under(unit, leader) * PERCENT,
            ..CommandRangeReply::default()
        }));
    };
    let from = UVec2::new(ask.x, ask.y);
    let range = view.range_of(unit, leader);
    let distances = view.distances_from(faction, from, range);
    let reach_at = |hex: (u32, u32)| {
        distances
            .get(&hex)
            .map_or(0.0, |d| reach_factor(view.config, *d, range))
    };
    let walker = Traveller::StationedUnit;
    let turns_away = TravelGrounds::in_world(world).turns(
        faction,
        walker.class(),
        headquarters.tile,
        Goal::Hex(from),
        walker.pace(&world.resource::<MovementConfigHandle>().get()),
        headquarters.progress.leftover,
    );
    let mut reply = CommandRangeReply {
        range,
        units_limit: view.headquarters_limit(unit, leader),
        turns_away: turns_away.unwrap_or(0),
        no_way: turns_away.is_none(),
        ..CommandRangeReply::default()
    };
    for hex in distances.keys() {
        match HelpReach::of(reach_at(*hex)) {
            HelpReach::Full => reply.full.push(*hex),
            HelpReach::Fading => reply.fading.push(*hex),
            HelpReach::Out => {}
        }
    }
    for squad in view.oob.soldier_units_under(unit) {
        let Some(at) = view.standing.unit_tile(view.oob, squad) else {
            continue;
        };
        match HelpReach::of(reach_at((at.x, at.y))) {
            HelpReach::Full => reply.units_in.push(squad.0),
            HelpReach::Fading => reply.units_fading.push(squad.0),
            HelpReach::Out => reply.units_out.push(squad.0),
        }
    }
    let enemies: Vec<UVec2> = world
        .get_resource::<SightedArmies>()
        .map(|sighted| {
            sighted
                .of_people(faction)
                .filter(|(_, army)| army.in_sight)
                .map(|(_, army)| army.tile)
                .collect()
        })
        .unwrap_or_default();
    reply.enemy_distance =
        crate::snapshot::command::nearest_enemy(from, &enemies, view.grid.width, view.grid.wrap)
            .filter(|distance| *distance <= view.config.exposed_tiles);
    QueryReply::CommandRange(Box::new(reply))
}
