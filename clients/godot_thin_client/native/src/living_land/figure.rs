//! One person walking: which way they face, how they turn when the path bends, and how they are drawn. The
//! carriers on their lanes and the parties crossing a hex share it, so a walker looks the same in both.

use super::atlas::{View, Walker};
use super::draw::{Canvas, Look};
use super::herd::turning;

/// How big a person is drawn, in hex radii, and the loops of their walk per second.
pub const SIZE: f32 = 0.33;
pub const CADENCE: f32 = 1.1;
/// Seconds of a quarter turn.
pub const QUARTER_TURN: f32 = 0.22;
/// A path steeper than the first is walked in the front or back view, and flatter than the second
/// from the side; between them a walker keeps the view they have.
const STEEP: f32 = 1.7;
const FLAT: f32 = 1.3;
/// A heading shorter than this has no side to face.
const NO_HEADING: f32 = 0.01;
/// Added under a flat heading's run so a vertical one does not divide by zero.
const SLOPE_EPSILON: f32 = 0.001;

/// Where and how one walker is drawn: their feet, how big, loops of the walk, how solid, and the colour of the
/// shadow under them when it says whose they are.
#[derive(Clone, Copy)]
pub struct Stand {
    pub at: (f32, f32),
    pub size: f32,
    pub phase: f32,
    pub alpha: f32,
    pub shadow: Option<[f32; 3]>,
}

/// Which way one walker faces, and the turn they are in the middle of.
#[derive(Clone, Copy, Debug)]
pub struct Facing {
    pub left: bool,
    view: View,
    turn: Option<([View; 3], f32)>,
}

impl Default for Facing {
    fn default() -> Self {
        Self {
            left: false,
            view: View::Side,
            turn: None,
        }
    }
}

impl Facing {
    /// Face along a heading `(dx, dy)` at time `t`, turning through the angled pose when the view changes.
    pub fn face(&mut self, t: f32, (dx, dy): (f32, f32)) {
        let steep = dy.abs() / (dx.abs() + SLOPE_EPSILON);
        let want = if steep > STEEP {
            if dy > 0.0 {
                View::Toward
            } else {
                View::Away
            }
        } else if steep < FLAT {
            View::Side
        } else {
            self.view
        };
        let turning = self.turn.is_some_and(|(_, at)| t - at < QUARTER_TURN);
        if want != self.view && !turning {
            let leaves_front = if want == View::Side { self.view } else { want };
            let between = if leaves_front == View::Toward {
                View::Angled
            } else {
                View::AngledAway
            };
            self.turn = Some(([self.view, between, want], t));
            self.view = want;
        }
        if self.view == View::Side && dx.abs() > NO_HEADING {
            self.left = dx < 0.0;
        }
    }

    /// Draw one walker as `at` says, at time `t`.
    pub fn draw(&self, canvas: &mut Canvas, walker: &Walker, t: f32, at: Stand) {
        let Stand {
            at: (x, y),
            size,
            phase,
            alpha,
            shadow,
        } = at;
        let turn = self.turn.and_then(|(views, at)| {
            let u = (t - at) / QUARTER_TURN;
            (u < 1.0)
                .then(|| turning(walker, &views, u))
                .flatten()
                .map(|(i, pose, squeeze)| (views[i], pose, squeeze))
        });
        let Some((view, pose, squeeze)) =
            turn.or_else(|| walker.pose(self.view).map(|p| (self.view, p, 1.0)))
        else {
            return;
        };
        // Front and back views are drawn whole, never mirrored: the load stays on one shoulder.
        let square_on = matches!(view, View::Toward | View::Away);
        let look = Look {
            flip: !square_on && self.left,
            alpha,
            squeeze: (squeeze, 1.0),
            ..Look::default()
        };
        let width = size * pose.width * squeeze;
        match shadow {
            Some(rgb) => canvas.party_mark(x, y, width, rgb, alpha),
            None => canvas.walker_shadow(x, y, width, alpha),
        }
        canvas.step(pose.strip, phase, x, y, size, look);
    }
}
