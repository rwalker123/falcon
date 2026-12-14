//! **How far a mover goes in a turn** — the one function every "who can catch whom" question asks.
//!
//! Movement is not designed yet (terrain, roads, mounts, carts and the like will all change it), so
//! nothing that needs a reach reads a number: a battle's pursuit, and later a march, ask
//! [`hexes_this_turn`] and compare what comes back. Today the answer is a flat per-kind speed — people
//! on foot read the band walking pace (`band_move_tiles_per_turn`), a beast its species' `speed`, and a
//! group goes at its slowest member's — and `from`/`toward` are in the
//! signature because the real answer will depend on the ground between them; the flat answer only
//! uses them to cap the stride at the distance there is to cover.

use bevy::math::UVec2;

use crate::grid_utils::hex_distance_wrapped;

/// What is moving.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Mover {
    /// People on foot, at [`MovementTuning::people_on_foot`].
    People,
    /// A beast, at its species' own `speed` (hexes a turn).
    Beast { speed: f32 },
}

/// The levers movement reads. People on foot walk at the pace every band and work party already
/// walks: `labor_config.json` -> `band_move_tiles_per_turn`, so there is one number for "how far a
/// person on foot goes in a turn". Built by [`MovementTuning::from_labor`]; nothing else makes one.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MovementTuning {
    /// Hexes a turn for people on foot.
    pub people_on_foot: f32,
}

impl MovementTuning {
    /// The one constructor: people on foot walk `band_move_tiles_per_turn`.
    pub fn from_labor(labor: &crate::labor_config::LaborConfig) -> Self {
        Self {
            people_on_foot: labor.band_move_tiles_per_turn as f32,
        }
    }
}

/// The map a stride is measured on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MovementGrid {
    pub width: u32,
    pub wrap: bool,
}

/// A mover's stride over open ground, whole hexes a turn.
fn open_stride(mover: Mover, tuning: MovementTuning) -> u32 {
    let speed = match mover {
        Mover::People => tuning.people_on_foot,
        Mover::Beast { speed } => speed,
    };
    speed.max(0.0).floor() as u32
}

/// **A group moves at its slowest member's pace**: the minimum of its members' open strides. An
/// EMPTY group has stride 0 (nothing is there to move). Every caller today passes a one-member
/// group (`&[Mover::People]` for a party, one beast for a pack); a cart or a mount joins a group
/// here and nowhere else.
fn group_stride(group: &[Mover], tuning: MovementTuning) -> u32 {
    group
        .iter()
        .map(|mover| open_stride(*mover, tuning))
        .min()
        .unwrap_or(0)
}

/// **Whole hexes `group` covers this turn going from `from` toward `toward`** - its slowest
/// member's stride (an empty group's is 0), never more than the distance between them.
pub fn hexes_this_turn(
    group: &[Mover],
    from: UVec2,
    toward: UVec2,
    tuning: MovementTuning,
    grid: MovementGrid,
) -> u32 {
    group_stride(group, tuning).min(hex_distance_wrapped(from, toward, grid.width, grid.wrap))
}

/// **Whether `chaser` gets to a fleeing `quarry`** - the chasing group must out-stride the fleeing
/// one (each at its slowest member's pace). The one comparison a pursuit makes, so that a faster
/// fleeing side is simply never caught. It compares the two strides over the ground between `from`
/// (the chaser) and `toward` (the quarry), each uncapped by the distance: a chaser one hex behind a
/// faster quarry is still outrun.
pub fn outpaces(
    chaser: &[Mover],
    quarry: &[Mover],
    _from: UVec2,
    _toward: UVec2,
    tuning: MovementTuning,
    _grid: MovementGrid,
) -> bool {
    group_stride(chaser, tuning) > group_stride(quarry, tuning)
}

#[cfg(test)]
mod tests {
    use super::*;

    const TUNING: MovementTuning = MovementTuning {
        people_on_foot: 3.0,
    };
    const GRID: MovementGrid = MovementGrid {
        width: 40,
        wrap: false,
    };
    const FAR: UVec2 = UVec2::new(30, 5);
    const HOME: UVec2 = UVec2::new(2, 5);

    const PEOPLE: &[Mover] = &[Mover::People];
    const WOLF: &[Mover] = &[Mover::Beast { speed: 6.0 }];

    #[test]
    fn a_beast_reads_its_species_speed_and_people_the_lever() {
        assert_eq!(hexes_this_turn(PEOPLE, HOME, FAR, TUNING, GRID), 3);
        assert_eq!(hexes_this_turn(WOLF, HOME, FAR, TUNING, GRID), 6);
    }

    #[test]
    fn a_group_goes_at_its_slowest_members_stride() {
        let mixed = [Mover::Beast { speed: 6.0 }, Mover::People];
        assert_eq!(hexes_this_turn(&mixed, HOME, FAR, TUNING, GRID), 3);
        let slow = [Mover::Beast { speed: 2.0 }, Mover::People];
        assert_eq!(hexes_this_turn(&slow, HOME, FAR, TUNING, GRID), 2);
        assert_eq!(hexes_this_turn(&[], HOME, FAR, TUNING, GRID), 0);
        // And the comparison reads the same strides.
        assert!(!outpaces(&mixed, PEOPLE, HOME, FAR, TUNING, GRID));
        assert!(outpaces(PEOPLE, &slow, HOME, FAR, TUNING, GRID));
    }

    #[test]
    fn people_walk_the_labor_configs_band_pace() {
        let mut labor = (*crate::labor_config::LaborConfig::builtin()).clone();
        let at = |labor: &crate::labor_config::LaborConfig| {
            hexes_this_turn(PEOPLE, HOME, FAR, MovementTuning::from_labor(labor), GRID)
        };
        assert_eq!(at(&labor), labor.band_move_tiles_per_turn);
        labor.band_move_tiles_per_turn += 2;
        assert_eq!(at(&labor), labor.band_move_tiles_per_turn);
    }

    #[test]
    fn a_stride_never_overshoots_the_distance() {
        let next = UVec2::new(3, 5);
        assert_eq!(hexes_this_turn(PEOPLE, HOME, next, TUNING, GRID), 1);
        assert_eq!(hexes_this_turn(PEOPLE, HOME, HOME, TUNING, GRID), 0);
    }

    #[test]
    fn only_the_faster_mover_outpaces() {
        assert!(outpaces(WOLF, PEOPLE, HOME, FAR, TUNING, GRID));
        assert!(!outpaces(PEOPLE, WOLF, HOME, FAR, TUNING, GRID));
        assert!(!outpaces(PEOPLE, PEOPLE, HOME, FAR, TUNING, GRID));
    }
}
