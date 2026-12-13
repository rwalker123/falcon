//! **How far a mover goes in a turn** — the one function every "who can catch whom" question asks.
//!
//! Movement is not designed yet (terrain, roads, mounts, carts and the like will all change it), so
//! nothing that needs a reach reads a number: a battle's pursuit, and later a march, ask
//! [`hexes_this_turn`] and compare what comes back. Today the answer is a flat per-kind speed — people
//! on foot read one config lever, a beast reads its species' `speed` — and `from`/`toward` are in the
//! signature because the real answer will depend on the ground between them; the flat answer only
//! uses them to cap the stride at the distance there is to cover.

use bevy::math::UVec2;

use crate::grid_utils::hex_distance_wrapped;

/// What is moving.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Mover {
    /// People on foot, at the config's [`MovementTuning::people_on_foot`].
    People,
    /// A beast, at its species' own `speed` (hexes a turn).
    Beast { speed: f32 },
}

/// The levers movement reads. Built from `combat_config.json` → `battle.people_on_foot_speed` until
/// movement has a config of its own.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MovementTuning {
    /// Hexes a turn for people on foot.
    pub people_on_foot: f32,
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

/// **Whole hexes `mover` covers this turn going from `from` toward `toward`** — never more than the
/// distance between them.
pub fn hexes_this_turn(
    mover: Mover,
    from: UVec2,
    toward: UVec2,
    tuning: MovementTuning,
    grid: MovementGrid,
) -> u32 {
    open_stride(mover, tuning).min(hex_distance_wrapped(from, toward, grid.width, grid.wrap))
}

/// **Whether `chaser` gets to a fleeing `quarry`** — it must out-stride it. The one comparison a
/// pursuit makes, so that a faster fleeing side is simply never caught. It compares the two strides
/// over the ground between `from` (the chaser) and `toward` (the quarry), each uncapped by the
/// distance: a chaser one hex behind a faster quarry is still outrun.
pub fn outpaces(
    chaser: Mover,
    quarry: Mover,
    _from: UVec2,
    _toward: UVec2,
    tuning: MovementTuning,
    _grid: MovementGrid,
) -> bool {
    open_stride(chaser, tuning) > open_stride(quarry, tuning)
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

    #[test]
    fn a_beast_reads_its_species_speed_and_people_the_lever() {
        let wolf = Mover::Beast { speed: 6.0 };
        assert_eq!(hexes_this_turn(Mover::People, HOME, FAR, TUNING, GRID), 3);
        assert_eq!(hexes_this_turn(wolf, HOME, FAR, TUNING, GRID), 6);
    }

    #[test]
    fn a_stride_never_overshoots_the_distance() {
        let next = UVec2::new(3, 5);
        assert_eq!(hexes_this_turn(Mover::People, HOME, next, TUNING, GRID), 1);
        assert_eq!(hexes_this_turn(Mover::People, HOME, HOME, TUNING, GRID), 0);
    }

    #[test]
    fn only_the_faster_mover_outpaces() {
        let wolf = Mover::Beast { speed: 6.0 };
        assert!(outpaces(wolf, Mover::People, HOME, FAR, TUNING, GRID));
        assert!(!outpaces(Mover::People, wolf, HOME, FAR, TUNING, GRID));
        assert!(!outpaces(
            Mover::People,
            Mover::People,
            HOME,
            FAR,
            TUNING,
            GRID
        ));
    }
}
