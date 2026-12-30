//! What moves about a natural wonder: cloud and blown snow on the peak, falling water, mist and birds at
//! the basin. Places are shares of the painting's size, across from its middle and up from its foot, so
//! they are read off the paintings and move with them.

use std::f32::consts::{PI, TAU};

use super::atlas::Atlas;
use super::compose::Wonder;
use super::draw::{Canvas, Look};

/// A wonder is painted behind everything on its own hex and on the hexes either side, so it never hides
/// people, herds or houses. This is how far behind the middle of its hex that is.
pub const DEPTH: f32 = -0.9;
/// A peak is drawn this much narrower than painted.
pub const PEAK_SLIM: f32 = 0.86;
/// A wonder already fills its hex and more, so it takes only this share of the growth everything that
/// carries meaning gets as you zoom out.
const GROWTH_SHARE: f32 = 0.25;
/// Between the painting and the first thing in front of it.
const NEARER: f32 = 0.001;
/// Where a bird sorts when it is not passing behind the tree: past the frontmost thing the land draws, whose
/// order is its map row and so never reaches this. It is on top of people, houses, herds and trees on every hex
/// about the wonder; names and marks are other nodes, above it.
pub const BIRDS_ORDER: f32 = 1.0e6;

const GOLD: [f32; 3] = [1.0, 0.80, 0.36];
const SUN: [f32; 3] = [1.0, 0.97, 0.80];
const SNOW: [f32; 3] = [0.97, 0.98, 1.0];
const FOAM: [f32; 3] = [0.92, 1.0, 1.0];
const WATER_LIGHT: [f32; 3] = [0.45, 1.0, 0.95];
const FIREFLY: [f32; 3] = [1.0, 0.95, 0.55];

const CLOUDS: [&str; 4] = ["cloud", "cloud2", "cloud3", "cloud4"];
/// One wingbeat.
const WINGS: [&str; 4] = ["egret", "egret2", "egret3", "egret4"];

pub fn growth(figures: f32) -> f32 {
    1.0 + (figures - 1.0) * GROWTH_SHARE
}

/// Where one wonder stands this frame.
#[derive(Clone, Copy)]
pub struct Site {
    /// Its foot.
    pub x: f32,
    pub y: f32,
    pub size: f32,
    /// The painting's own place in the draw order.
    pub order: f32,
    pub alpha: f32,
    pub seed: f32,
}

impl Site {
    fn at(&self, across: f32, up: f32) -> (f32, f32) {
        (self.x + across * self.size, self.y - up * self.size)
    }
}

pub fn draw(canvas: &mut Canvas, atlas: &Atlas, kind: Wonder, s: Site, t: f32) {
    match kind {
        Wonder::GreatPeak => peak(canvas, atlas, s, t),
        Wonder::VerdantBasin => basin(canvas, atlas, s, t),
    }
}

/// 0 to 1 and round again, a different way along for each `i`.
fn cycle(t: f32, pace: f32, i: usize, of: usize, seed: f32) -> f32 {
    (t * pace + i as f32 / of as f32 + seed).rem_euclid(1.0)
}

/// Up and down again over one cycle.
fn swell(f: f32) -> f32 {
    (f * PI).sin()
}

fn peak(canvas: &mut Canvas, atlas: &Atlas, s: Site, t: f32) {
    const SUMMIT: (f32, f32) = (0.09 * PEAK_SLIM, 0.95);
    const CLOUD_UP: f32 = 0.45;
    const CLOUD_REACH: f32 = 0.36;
    const CLOUD_DIP: f32 = 0.05;
    const CLOUD_SIZE: f32 = 0.46;
    const CLOUD_PACE: f32 = 0.07;
    const CLOUD_ALPHA: f32 = 0.92;
    const PLUME: usize = 14;
    const PLUME_PACE: f32 = 0.2;

    let (sx, sy) = s.at(SUMMIT.0, SUMMIT.1);
    let breath = 0.85 + 0.15 * (t * 0.8 + s.seed).sin();
    // The sun behind the summit, then on it.
    let behind = s.order - NEARER;
    let in_front = s.order + NEARER;
    canvas.puff(sx, sy, 0.95 * s.size * breath, GOLD, 0.34 * s.alpha, behind);
    canvas.puff(sx, sy, 0.42 * s.size * breath, SUN, 0.55 * s.alpha, behind);
    let (gx, gy) = s.at(SUMMIT.0, SUMMIT.1 - 0.08);
    canvas.puff(
        gx,
        gy,
        0.3 * s.size,
        GOLD,
        0.28 * breath * s.alpha,
        in_front,
    );
    for (w, h) in [(0.36, 0.022), (0.022, 0.26)] {
        let (w, h) = (w * s.size * breath, h * s.size * breath);
        canvas.soft((sx, sy), (w, h), SUN, 0.85 * breath * s.alpha, in_front);
    }
    // Snow torn off the top by the wind.
    for i in 0..PLUME {
        let f = cycle(t, PLUME_PACE, i, PLUME, s.seed);
        let wave = (f * 9.0 + i as f32).sin() * 0.012;
        let (x, y) = s.at(
            SUMMIT.0 + 0.02 + f * 0.42,
            SUMMIT.1 - 0.05 - f * 0.05 + wave,
        );
        let size = (0.035 + 0.1 * f) * s.size;
        let alpha = swell(f.sqrt()) * 0.55 * s.alpha;
        canvas.soft((x, y), (size * 1.7, size * 0.8), SNOW, alpha, in_front);
    }
    // Clouds drift round it: across the face one way, behind it the other.
    for (i, name) in CLOUDS.into_iter().enumerate() {
        let turn = t * CLOUD_PACE + i as f32 / CLOUDS.len() as f32 * TAU + s.seed;
        let (sin, cos) = turn.sin_cos();
        let level = CLOUD_UP + (i % 2) as f32 * 0.07;
        let (x, y) = s.at(-cos * CLOUD_REACH, level - sin * CLOUD_DIP);
        let look = Look {
            alpha: CLOUD_ALPHA * s.alpha,
            shadow: false,
            order: Some(s.order + sin.signum() * 2.0 * NEARER),
            ..Look::default()
        };
        let size = CLOUD_SIZE * (0.9 + 0.2 * sin) * s.size;
        canvas.still(atlas.still(name), x, y, size, look);
    }
}

fn basin(canvas: &mut Canvas, atlas: &Atlas, s: Site, t: f32) {
    /// A fall: its middle, top, bottom and half width, and how many streaks run down it.
    const FALLS: [(f32, f32, f32, f32, usize); 5] = [
        (0.0, 0.48, 0.35, 0.045, 10),
        (-0.125, 0.29, 0.24, 0.035, 4),
        (0.075, 0.29, 0.24, 0.035, 4),
        (-0.185, 0.21, 0.155, 0.045, 5),
        (0.13, 0.21, 0.155, 0.07, 6),
    ];
    const FALL_PACE: f32 = 0.75;
    /// Where the water lands, and how much mist it throws up.
    const MIST: [(f32, f32, f32); 3] = [(0.0, 0.34, 1.0), (-0.18, 0.16, 0.6), (0.14, 0.16, 0.7)];
    const MIST_PUFFS: usize = 5;
    /// Lights on the water, which come and go in turn.
    const GLINTS: [(f32, f32); 9] = [
        (-0.2, 0.09),
        (-0.06, 0.05),
        (0.1, 0.1),
        (0.22, 0.07),
        (0.02, 0.13),
        (-0.13, 0.02),
        (0.15, 0.02),
        (-0.08, 0.32),
        (0.09, 0.22),
    ];
    const FIREFLIES: usize = 10;
    const BIRDS: usize = 4;
    const BIRD_PACE: f32 = 0.34;
    const WINGBEATS: f32 = 1.6;
    const BIRD_SIZE: f32 = 0.13;
    /// Half the width of the basin's tree crown at the height the birds circle, as a share of the painting's
    /// size, read off the painting (the crown spans 142 to 631 of its 768 px).
    const CROWN_HALF: f32 = 0.32;
    /// Half a wingspan, widest, as a share of the painting's size.
    const WING_HALF: f32 = BIRD_SIZE * 1.22 / 2.0;

    let near = s.order + NEARER;
    let breath = 0.8 + 0.2 * (t * 0.9 + s.seed).sin();
    let (x, y) = s.at(0.0, 0.08);
    let pool = (0.7 * s.size, 0.24 * s.size);
    canvas.soft((x, y), pool, WATER_LIGHT, 0.3 * breath * s.alpha, near);
    for (n, (mid, top, foot, half, streaks)) in FALLS.into_iter().enumerate() {
        for i in 0..streaks {
            let f = cycle(t, FALL_PACE, i * 3, streaks, s.seed + n as f32 * 0.37);
            let across = ((i as f32 + 0.5) / streaks as f32 * 2.0 - 1.0) * half;
            let at = s.at(mid + across, top + (foot - top) * f * f);
            let size = (0.013 * s.size, (top - foot) * 0.45 * s.size);
            canvas.soft(at, size, FOAM, 0.75 * swell(f) * s.alpha, near);
        }
    }
    for (n, (mid, up, much)) in MIST.into_iter().enumerate() {
        for i in 0..MIST_PUFFS {
            let f = cycle(t, 0.16, i, MIST_PUFFS, s.seed + n as f32 * 0.29);
            let drift = ((i * 7 + n) as f32).sin() * 0.05;
            let at = s.at(mid + drift * (1.0 + f), up + f * 0.13 * much);
            let size = (0.07 + 0.13 * f) * much * s.size;
            canvas.soft(at, (size * 1.5, size), FOAM, 0.4 * swell(f) * s.alpha, near);
        }
    }
    for (i, (across, up)) in GLINTS.into_iter().enumerate() {
        let on = (t * 1.3 + i as f32 * 2.4 + s.seed).sin().max(0.0).powi(4);
        let at = s.at(across, up);
        canvas.soft(
            at,
            (0.075 * s.size, 0.013 * s.size),
            FOAM,
            on * s.alpha,
            near,
        );
        canvas.soft(
            at,
            (0.013 * s.size, 0.05 * s.size),
            FOAM,
            on * s.alpha,
            near,
        );
    }
    for i in 0..FIREFLIES {
        let spin = i as f32 * 2.4;
        let (dx, dy) = ((t * 0.23 + spin).sin(), (t * 0.31 + spin * 1.7).cos());
        let on = (t * 1.1 + spin).sin().max(0.0);
        let at = s.at(
            spin.cos() * 0.26 + dx * 0.05,
            0.72 + spin.sin() * 0.16 + dy * 0.04,
        );
        canvas.puff(at.0, at.1, 0.035 * s.size, FIREFLY, on * s.alpha, near);
    }
    // Birds circle the crown: round behind it and out over the water. On the back half of the circle a bird passes
    // behind the tree while it overlaps the crown; everywhere else it is drawn on top of the land. The order
    // changes only where the bird is beside the crown, so nothing pops.
    for i in 0..BIRDS {
        let k = i as f32;
        let turn = t * BIRD_PACE + k / BIRDS as f32 * TAU + (k * 1.9).sin() * 0.35 + s.seed;
        let (sin, cos) = turn.sin_cos();
        let reach = 0.42 + 0.07 * (k * 2.3).sin();
        let (x, y) = s.at(cos * reach, 0.68 + 0.05 * (k * 1.3).cos() - sin * 0.15);
        let behind_the_crown = sin < 0.0 && (cos * reach).abs() < CROWN_HALF + WING_HALF;
        let order = if behind_the_crown {
            s.order - 2.0 * NEARER
        } else {
            BIRDS_ORDER
        };
        let beat = cycle(t, WINGBEATS, i, BIRDS, k * 0.13);
        let name = WINGS[(beat * WINGS.len() as f32) as usize % WINGS.len()];
        let look = Look {
            flip: sin > 0.0,
            alpha: s.alpha,
            shadow: false,
            order: Some(order),
            ..Look::default()
        };
        let size = BIRD_SIZE * (1.0 + 0.22 * sin) * s.size;
        canvas.still(atlas.still(name), x, y, size, look);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The draw order of every bird of a basin drawn at `t`.
    fn birds_at(atlas: &Atlas, t: f32, site: Site) -> Vec<f32> {
        let mut canvas = Canvas::new(atlas);
        draw(&mut canvas, atlas, Wonder::VerdantBasin, site, t);
        let wingbeat: Vec<f32> = WINGS
            .iter()
            .map(|name| atlas.still(name).index as f32)
            .collect();
        canvas
            .sprites
            .iter()
            .filter(|i| wingbeat.contains(&i.painting()))
            .map(|i| i.order)
            .collect()
    }

    fn site() -> Site {
        // A wonder far down a tall map.
        Site {
            x: 0.0,
            y: 300.0,
            size: 1.0,
            order: 300.0 + DEPTH,
            alpha: 1.0,
            seed: 0.3,
        }
    }

    #[test]
    fn a_bird_beside_the_crown_is_in_front_of_an_actor_on_the_hex_in_front() {
        let atlas = Atlas::bundled();
        let worker = 300.0 + 1.0;
        let mut in_front = 0;
        for step in 0..400 {
            for order in birds_at(&atlas, step as f32 * 0.17, site()) {
                if order > site().order {
                    in_front += 1;
                    assert!(order > worker);
                }
            }
        }
        assert!(in_front > 0);
    }

    #[test]
    fn a_back_half_bird_over_the_crown_is_behind_the_wonder() {
        let atlas = Atlas::bundled();
        let mut behind = 0;
        for step in 0..400 {
            for order in birds_at(&atlas, step as f32 * 0.17, site()) {
                if order < site().order {
                    behind += 1;
                }
            }
        }
        assert!(behind > 0);
    }
}
