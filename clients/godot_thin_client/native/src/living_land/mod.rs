//! **THE LIVING LAND** — what stands on each hex, drawn into the ground instead of floated over it as
//! icons: plants, trees, rock, animals, the people working them and the camp they carry home to.
//!
//! Pure and engine-free on purpose: [`facts`] decides what may be shown, [`compose`] turns one hex's numbers into scenery, [`herd`] and
//! [`traffic`] move what moves, and [`world`] writes the two instance buffers a frame draws. The
//! `GodotClass` in [`crate::bridge::living_land`] only converts at the edges, so all of this is under
//! `cargo nextest`. What each rule is for is in `.claude/rules/client/living-land.md`.
//!
//! **Units:** 1 is one hex radius, +x right, +y down, and a thing's `y` is where it touches the ground.

pub mod atlas;
pub mod compose;
pub mod draw;
pub mod facts;
pub mod figure;
pub mod herd;
pub mod lanes;
pub mod motion;
pub mod party;
pub mod traffic;
pub mod wonders;
pub mod world;

/// Width of a hex: the distance between the centres of two side by side.
pub const HEX_WIDTH: f32 = 1.732_050_8;
/// Distance between the centre lines of two rows.
pub const ROW_STEP: f32 = 1.5;

/// Centre of a hex on an odd-row-shifted, pointy-top grid. `col` may lie outside the map: a wrapped map
/// is drawn by asking for the same hex one world-width along.
pub fn hex_center(col: i32, row: i32) -> (f32, f32) {
    let shift = if row & 1 == 1 { 0.5 } else { 0.0 };
    (HEX_WIDTH * (col as f32 + shift), ROW_STEP * row as f32)
}

/// The hex across each edge, in [`compose::Side`] order (E, SE, SW, W, NW, NE).
pub fn neighbour(col: i32, row: i32, side: usize) -> (i32, i32) {
    let o = row & 1;
    let (dc, dr) = [(1, 0), (o, 1), (o - 1, 1), (-1, 0), (o - 1, -1), (o, -1)][side];
    (col + dc, row + dr)
}

/// Steps between two hexes on an unwrapped grid.
pub fn hex_distance(a: (i32, i32), b: (i32, i32)) -> i32 {
    let axial = |(col, row): (i32, i32)| (col - ((row - (row & 1)) >> 1), row);
    let (dq, dr) = (axial(a).0 - axial(b).0, a.1 - b.1);
    dq.abs().max(dr.abs()).max((dq + dr).abs())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_neighbour_is_one_step_away() {
        for at in [(4, 4), (4, 5)] {
            for side in 0..compose::SIDES {
                assert_eq!(hex_distance(at, neighbour(at.0, at.1, side)), 1);
            }
        }
        assert_eq!(hex_distance((0, 0), (3, 2)), 4);
    }
}
