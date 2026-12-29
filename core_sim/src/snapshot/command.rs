//! **The command half of the viewer's army rows**: each unit's leader, what leaders add to it, and
//! its headquarters. Read off the one [`CommandView`] the battle and the `command_range` query use.

use bevy::math::UVec2;
use sim_schema::state::{UnitHelperState, UnitState};

use crate::army::headquarters::{goal_tile, is_guarded, soldier_hexes, HeadquartersGoal};
use crate::army::UnitId;
use crate::combat_config::BattleConfig;
use crate::grid_utils::hex_distance_wrapped;
use crate::leader_help::CommandView;
use crate::leadership::leader_threshold;
use crate::leadership_config::LeadershipConfig;
use crate::snapshot::army::{card_break_point, WalkTurns};
use crate::travel::Traveller;

/// A share as the percent the wire carries.
pub(crate) const PERCENT: f32 = 100.0;

/// **The nearest sighted enemy's distance from `at`**, in hexes.
pub(crate) fn nearest_enemy(at: UVec2, enemies: &[UVec2], width: u32, wrap: bool) -> Option<u32> {
    enemies
        .iter()
        .map(|enemy| hex_distance_wrapped(*enemy, at, width, wrap))
        .min()
}

/// Fill the command fields of the viewer's `units`. `enemies` are the hexes of the enemy sightings
/// in sight now; `walk_turns` times a headquarters' walk.
pub(crate) fn fill_command(
    units: &mut [UnitState],
    view: &CommandView<'_>,
    leadership: &LeadershipConfig,
    enemies: &[UVec2],
    walk_turns: &mut WalkTurns<'_>,
    battle: &BattleConfig,
) {
    let oob = view.oob;
    let (width, wrap) = (view.grid.width, view.grid.wrap);
    let guards = soldier_hexes(oob, &view.standing);
    for state in units {
        let Some(unit) = oob.get(UnitId(state.id)) else {
            continue;
        };
        let leader = view.leader_of(unit.id);
        let hold = view.hold_of(unit.id);
        if hold > 0.0 {
            state.break_point =
                card_break_point(state.defence_share, state.warriors as f32, battle, hold);
        }
        if let Some(leader) = leader {
            state.leader = leader.name.clone();
            state.leader_id = leader.id.0;
        }
        state.leader_points = unit.military_points as f32;
        state.leader_price = leader_threshold(leadership, unit.military_leaders) as f32;
        state.shaken = view.shaken.contains(&unit.id);
        state.lost_leader = unit.lost_leader;
        if unit.holds_soldiers() {
            state.help_percent = view.lead_of(unit.id).both * PERCENT;
            state.helpers = view
                .helpers_of(unit.id)
                .into_iter()
                .map(|helper| UnitHelperState {
                    unit: helper.unit.0,
                    leader_id: helper.leader.0,
                    percent: helper.lead.both * PERCENT,
                    reach: helper.reach.as_str().to_string(),
                })
                .collect();
        }
        let Some(headquarters) = &unit.headquarters else {
            continue;
        };
        state.helpers = view
            .leaders_over(unit.id)
            .into_iter()
            .map(|(over, leader, reach)| UnitHelperState {
                unit: over.0,
                leader_id: leader.0,
                percent: 0.0,
                reach: reach.as_str().to_string(),
            })
            .collect();
        let at = headquarters.tile;
        state.has_headquarters = true;
        state.hq_people = view.standing.headquarters_people(oob, unit.id);
        state.hq_want = headquarters.want;
        state.hq_x = at.x;
        state.hq_y = at.y;
        state.x = at.x;
        state.y = at.y;
        state.hq_goal_kind = headquarters.goal.as_str().to_string();
        match headquarters.goal {
            HeadquartersGoal::Camp(band) => state.hq_goal_band = band.0,
            HeadquartersGoal::With(other) => state.hq_goal_unit = other.0,
            HeadquartersGoal::Hex(_) => {}
        }
        if let Some(goal) = goal_tile(oob, &view.standing, headquarters) {
            state.hq_goal_x = goal.x;
            state.hq_goal_y = goal.y;
            // On its way it has at least one turn left; it turns home the turn it finds no way.
            state.hq_turns_left = if at == goal {
                0
            } else {
                walk_turns(Some(unit.id), Traveller::StationedUnit, at, goal)
                    .unwrap_or(0)
                    .max(1)
            };
        }
        state.hq_units = view.headquarters_load(unit.id);
        state.hq_units_limit = view.headquarters_limit(unit.id, leader);
        state.command_range = view.range_of(unit.id, leader);
        state.command_medium = view.medium_word(unit.faction);
        let near = nearest_enemy(at, enemies, width, wrap)
            .filter(|distance| *distance <= view.config.exposed_tiles);
        if let Some(distance) = near {
            state.hq_enemy_near = true;
            state.hq_enemy_distance = distance;
            state.hq_exposed = !is_guarded(&view.standing, &guards, unit.faction, at);
        }
    }
}
