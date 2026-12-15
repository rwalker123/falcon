//! **When each of a people's own units would reach an army standing at the gates of its camp.**
//!
//! The sim publishes this (`SightedArmyState.relief`) so the client never works a walk out: the
//! stride is terrain-dependent (`movement::hexes_this_turn`). The walk below replays
//! `war::advance_war`'s order of operations for a unit sent by `unit_attack` this turn: a unit
//! launched from home spends [`ASSEMBLING_TURNS`] in camp first; then each turn it strides toward
//! the army's tile, never past `war.assault_radius`, and is in contact once it stands within
//! `war.contact_radius`. See `.claude/rules/core_sim/battles.md` -> "Camp under attack".

use std::collections::BTreeMap;

use bevy::math::UVec2;
use sim_runtime::ReliefEta;

use super::{MarchPhase, OrderOfBattle, UnitId};
use crate::combat_config::WarConfig;
use crate::components::BandId;
use crate::grid_utils::hex_distance_wrapped;
use crate::movement::{hexes_this_turn, MovementGrid, MovementTuning, Mover};
use crate::orders::FactionId;
use crate::systems::step_toward;
use crate::war::ASSEMBLING_TURNS;

/// Everything the relief reading needs of the world, read once per frame.
pub struct ReliefInputs<'a> {
    pub oob: &'a OrderOfBattle,
    pub viewer: FactionId,
    /// The viewer's own resident camps and the hex each stands on.
    pub camps: &'a BTreeMap<BandId, UVec2>,
    /// The soldiers each of the viewer's Squads holds at home (`OrderOfBattle::squad_actuals`).
    pub home_soldiers: &'a BTreeMap<UnitId, u32>,
    /// The hex each away unit's party stands on.
    pub away_at: &'a BTreeMap<UnitId, UVec2>,
    pub war: &'a WarConfig,
    pub tuning: MovementTuning,
    pub grid: MovementGrid,
    /// `SimulationTick` as the next turn's war step will read it.
    pub tick: u64,
}

/// The first turn (1 = the next one) whose war step reads a tick of `ready_tick` or more:
/// `advance_war` promotes an assembling unit, and an army at the gates, on that turn. `tick` is what
/// the next turn reads.
fn first_turn_at(ready_tick: u64, tick: u64) -> u32 {
    u32::try_from(ready_tick.saturating_sub(tick))
        .unwrap_or(u32::MAX)
        .saturating_add(1)
}

/// Where an army at the gates stands and when its camp battle opens, for [`reach`].
struct Siege {
    camp: UVec2,
    enemy: UVec2,
    /// The turn (1 = the next one) the army becomes `Arrived` and the battle pass opens the camp
    /// battle.
    opens: u32,
}

/// **The turn a unit sent now is in the camp battle, and whether that is from its opening round.**
/// `first_move` is the turn its first stride is taken (1 for a unit already on the road). Until the
/// battle opens, `advance_war` sends a chaser of the army to the camp it besieges, to stand there
/// `Arrived` within `war.assault_radius`; the battle pass opens the battle that turn with every
/// such unit in it (turn = the arrival turn, `in_time`). A unit not there by then chases the army's
/// tile instead, and joins the battle under way on the first turn it is within
/// `war.contact_radius` of it (`in_time` false). `None` if it never gets there.
fn reach(
    at: UVec2,
    first_move: u32,
    siege: &Siege,
    inputs: &ReliefInputs<'_>,
) -> Option<(u32, bool)> {
    let (width, wrap) = (inputs.grid.width, inputs.grid.wrap);
    let halt = inputs.war.assault_radius;
    let mut here = at;
    // Every stride is at least one hex, so a walk that has not got there within the two legs'
    // distance (plus the turns before the battle opens and the turn it halts) never will.
    let budget = hex_distance_wrapped(at, siege.camp, width, wrap)
        + hex_distance_wrapped(siege.camp, siege.enemy, width, wrap)
        + siege.opens
        + 1;
    for turn in first_move..=first_move.saturating_add(budget) {
        let to_camp = turn <= siege.opens;
        let dest = if to_camp { siege.camp } else { siege.enemy };
        let distance = hex_distance_wrapped(here, dest, width, wrap);
        if distance > halt {
            let hexes = hexes_this_turn(&[Mover::People], here, dest, inputs.tuning, inputs.grid)
                .min(distance - halt);
            here = step_toward(here, dest, hexes, width, wrap);
        }
        if to_camp {
            if hex_distance_wrapped(here, siege.camp, width, wrap) <= halt {
                return Some((turn, true));
            }
        } else if hex_distance_wrapped(here, siege.enemy, width, wrap) <= inputs.war.contact_radius
        {
            return Some((turn, false));
        }
    }
    None
}

/// **The relief a sighted army at the gates of one of the viewer's camps would meet**, one entry
/// per viewer unit `unit_attack` would take against it now (`Unit::can_take_attack_order`), in
/// unit-id order. Empty when the army is not at the gates of a camp of the viewer's.
///
/// `arrives_in_turns` is the turn the unit is in place at the camp for the army (it is in the camp
/// battle from its opening round) or, if it is late, the turn it joins the battle under way; see
/// [`reach`]. `in_time` is the former. The besieged camp's own units are the camp's sortie and are
/// not listed.
pub fn relief_for(inputs: &ReliefInputs<'_>, enemy: UnitId, enemy_tile: UVec2) -> Vec<ReliefEta> {
    let Some(march) = inputs.oob.units.get(&enemy).and_then(|u| u.march.as_ref()) else {
        return Vec::new();
    };
    let MarchPhase::AtGates { since_turn } = march.phase else {
        return Vec::new();
    };
    let Some((besieged, camp)) = march
        .target
        .band()
        .and_then(|band| inputs.camps.get(&band).map(|at| (band, *at)))
    else {
        return Vec::new();
    };
    // The army becomes `Arrived`, and the battle pass opens the camp battle, on this turn.
    let siege = Siege {
        camp,
        enemy: enemy_tile,
        opens: first_turn_at(
            since_turn + u64::from(inputs.war.standoff_turns),
            inputs.tick,
        ),
    };
    inputs
        .oob
        .units
        .values()
        .filter(|unit| unit.faction == inputs.viewer && unit.band != Some(besieged))
        .filter(|unit| {
            unit.can_take_attack_order(inputs.home_soldiers.get(&unit.id).copied().unwrap_or(0))
        })
        .filter_map(|unit| {
            let (at, first_move) = match &unit.march {
                Some(march) => {
                    let at = inputs.away_at.get(&unit.id).copied()?;
                    let first_move = match march.phase {
                        MarchPhase::Assembling { since_turn } => {
                            first_turn_at(since_turn + ASSEMBLING_TURNS, inputs.tick)
                        }
                        _ => 1,
                    };
                    (at, first_move)
                }
                // Launched this turn: it assembles in its camp, then sets out.
                None => (
                    unit.band
                        .and_then(|band| inputs.camps.get(&band))
                        .copied()?,
                    first_turn_at(inputs.tick + ASSEMBLING_TURNS, inputs.tick),
                ),
            };
            let (turn, in_time) = reach(at, first_move, &siege, inputs)?;
            Some(ReliefEta {
                unit: unit.id.0,
                arrives_in_turns: turn,
                in_time,
            })
        })
        .collect()
}
