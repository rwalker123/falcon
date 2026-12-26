//! Goods walking home. One dispatcher per camp sends one carrier at a time, so a camp's paths are
//! never crowded, whatever the zoom or the number of sites it works.

use std::collections::HashMap;
use std::sync::Arc;

use super::atlas::{View, Walker};
use super::draw::{Canvas, Look};
use super::herd::turning;
use super::lanes::Lane;
use super::motion::smooth;

/// Seconds between two carriers setting off for one camp, and the most on its paths at once.
const EVERY: f32 = 4.5;
const MOST: usize = 4;
/// Carriers already on the road when a camp first comes into view, and how far along each is.
const ALREADY_OUT: [f32; 3] = [0.2, 0.45, 0.7];
const RETRY: f32 = 1.0;
const SIZE: f32 = 0.33;
/// Loops of the walk per second.
const CADENCE: f32 = 1.1;
/// Seconds of a quarter turn.
const QUARTER_TURN: f32 = 0.22;
/// Closer than this at the camp's door is a crowd.
const DOOR_GAP: f32 = 0.55;
/// A path steeper than the first is walked in the front or back view, and flatter than the second
/// from the side; between them a carrier keeps the view it has.
const STEEP: f32 = 1.7;
const FLAT: f32 = 1.3;
/// How far ahead and behind the heading is read from.
const LOOK_AHEAD: f32 = 0.3;
const FADE_IN: f32 = 0.6;
/// Seconds a carrier stands at the door, then fades over.
const AT_DOOR: (f32, f32) = (1.2, 1.9);
const LINGER: f32 = 2.0;
const DISMISS: f32 = 0.5;

pub type Hex = (i32, i32);

#[derive(Clone)]
pub struct Route {
    pub site: Hex,
    pub lane: Arc<Lane>,
}

struct Carrier {
    site: Hex,
    who: usize,
    lane: Arc<Lane>,
    start: f32,
    left: bool,
    view: View,
    turn: Option<([View; 3], f32)>,
    /// Its site stopped being worked: fade out from here.
    dismissed: Option<f32>,
}

impl Carrier {
    fn done(&self, t: f32, pace: f32) -> bool {
        self.dismissed.is_some_and(|d| t > d + DISMISS)
            || t - self.start > self.lane.length() / pace + LINGER
    }
}

pub struct Dispatcher {
    routes: Vec<Route>,
    carriers: Vec<Carrier>,
    last_sent: HashMap<Hex, f32>,
    next: f32,
    clock: f32,
}

impl Dispatcher {
    pub fn new(routes: Vec<Route>, t: f32) -> Self {
        Self {
            routes,
            carriers: Vec::new(),
            last_sent: HashMap::new(),
            next: t,
            clock: t,
        }
    }

    /// Put a few on the road at once, so a map just opened is already in motion.
    pub fn open_mid_scene(&mut self, walkers: &[Walker; 2], t: f32) {
        for (route, part) in self.routes.clone().iter().zip(ALREADY_OUT) {
            self.send(route, walkers, t, part);
        }
        self.next = t + EVERY;
    }

    pub fn set_routes(&mut self, routes: Vec<Route>, t: f32) {
        for c in &mut self.carriers {
            if !routes.iter().any(|r| r.site == c.site) {
                c.dismissed.get_or_insert(t);
            }
        }
        self.last_sent
            .retain(|s, _| routes.iter().any(|r| r.site == *s));
        self.routes = routes;
    }

    fn send(&mut self, route: &Route, walkers: &[Walker; 2], t: f32, part: f32) -> bool {
        let who = ((route.site.0 + route.site.1) & 1) as usize;
        let pace = walkers[who].stride(SIZE) * CADENCE;
        if pace <= 0.0 {
            return false;
        }
        let to_go = route.lane.length() * (1.0 - part);
        let crowds = self.carriers.iter().any(|c| {
            let theirs = c.lane.length() - (t - c.start) * walkers[c.who].stride(SIZE) * CADENCE;
            c.lane.from_left == route.lane.from_left && (theirs - to_go).abs() < DOOR_GAP
        });
        if crowds {
            return false;
        }
        self.carriers.push(Carrier {
            site: route.site,
            who,
            lane: route.lane.clone(),
            start: t - part * route.lane.length() / pace,
            left: false,
            view: View::Side,
            turn: None,
            dismissed: None,
        });
        self.last_sent.insert(route.site, t);
        true
    }

    /// Send the next carrier when it is time, from the site that has waited longest.
    pub fn tick(&mut self, walkers: &[Walker; 2], t: f32) {
        if t < self.clock - 1.0 {
            self.carriers.clear();
            self.last_sent.clear();
            self.next = t;
        }
        self.clock = t;
        self.carriers
            .retain(|c| !c.done(t, walkers[c.who].stride(SIZE) * CADENCE));
        if t < self.next {
            return;
        }
        self.next = t + EVERY;
        if self
            .carriers
            .iter()
            .filter(|c| c.dismissed.is_none())
            .count()
            >= MOST
        {
            return;
        }
        let mut waiting: Vec<Route> = self
            .routes
            .iter()
            .filter(|r| self.carriers.iter().all(|c| c.site != r.site))
            .cloned()
            .collect();
        let sent = |r: &Route| self.last_sent.get(&r.site).copied().unwrap_or(f32::MIN);
        waiting.sort_by(|a, b| sent(a).total_cmp(&sent(b)));
        if !waiting.is_empty() && !waiting.iter().any(|r| self.send(r, walkers, t, 0.0)) {
            self.next = t + RETRY;
        }
    }

    /// Draw everyone on the road, `dx` along: a wrapped map is drawn more than once.
    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &mut self,
        canvas: &mut Canvas,
        walkers: &[Walker; 2],
        t: f32,
        dx: f32,
        figures: f32,
        alpha: f32,
        visible: impl Fn(f32, f32) -> bool,
    ) {
        for c in &mut self.carriers {
            let walker = &walkers[c.who];
            let pace = walker.stride(SIZE) * CADENCE;
            let (length, gone) = (c.lane.length(), t - c.start);
            let run = length / pace;
            let d = (gone * pace).clamp(0.0, length);
            let (x, y) = c.lane.at(d);
            if gone < run {
                c.face(t, d);
            }
            if !visible(x + dx, y) {
                continue;
            }
            let leave = c.dismissed.map_or(1.0, |e| 1.0 - smooth(e, e + DISMISS, t));
            let a = alpha
                * leave
                * smooth(0.0, FADE_IN, gone)
                * (1.0 - smooth(run + AT_DOOR.0, run + AT_DOOR.1, gone));
            if a <= 0.0 {
                continue;
            }
            let size = SIZE * figures;
            let turn = c.turn.and_then(|(views, at)| {
                let u = (t - at) / QUARTER_TURN;
                (u < 1.0)
                    .then(|| turning(walker, &views, u))
                    .flatten()
                    .map(|(i, pose, squeeze)| (views[i], pose, squeeze))
            });
            let Some((view, pose, squeeze)) =
                turn.or_else(|| walker.pose(c.view).map(|p| (c.view, p, 1.0)))
            else {
                continue;
            };
            // Front and back views are drawn whole, never mirrored: the load stays on one shoulder.
            let square_on = matches!(view, View::Toward | View::Away);
            let look = Look {
                flip: !square_on && c.left,
                alpha: a,
                squeeze: (squeeze, 1.0),
                ..Look::default()
            };
            let phase = (d - length) / walker.stride(size);
            canvas.walker_shadow(x + dx, y, size * pose.width * squeeze, a);
            canvas.step(pose.strip, phase, x + dx, y, size, look);
        }
    }

    #[cfg(test)]
    fn on_the_road(&self) -> usize {
        self.carriers.len()
    }
}

impl Carrier {
    fn face(&mut self, t: f32, d: f32) {
        let (back, front) = (
            self.lane.at((d - LOOK_AHEAD).max(0.0)),
            self.lane.at(d + LOOK_AHEAD),
        );
        let (dx, dy) = (front.0 - back.0, front.1 - back.1);
        let steep = dy.abs() / (dx.abs() + 0.001);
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
        if self.view == View::Side && dx.abs() > 0.01 {
            self.left = dx < 0.0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::atlas::Atlas;
    use super::super::lanes::lane;
    use super::*;

    fn walkers() -> [Walker; 2] {
        let atlas = Atlas::bundled();
        [atlas.walker("porter"), atlas.walker("porterw")]
    }

    fn routes(sites: &[Hex]) -> Vec<Route> {
        sites
            .iter()
            .map(|site| Route {
                site: *site,
                lane: Arc::new(lane(*site, (8, 8), 7, |_, _| true).unwrap()),
            })
            .collect()
    }

    #[test]
    fn the_road_is_used_but_never_crowded() {
        let w = walkers();
        let sites = [(5, 6), (11, 6), (5, 9), (11, 10), (8, 5), (6, 11)];
        let mut d = Dispatcher::new(routes(&sites), 0.0);
        d.open_mid_scene(&w, 0.0);
        assert!(d.on_the_road() > 0);
        let mut from = std::collections::HashSet::new();
        for frame in 0..60 * 300 {
            d.tick(&w, frame as f32 / 60.0);
            assert!(d.on_the_road() <= MOST);
            from.extend(d.carriers.iter().map(|c| c.site));
        }
        assert_eq!(from.len(), sites.len(), "every site sends someone");
    }

    #[test]
    fn a_site_nobody_works_any_more_sends_its_carrier_away() {
        let w = walkers();
        let mut d = Dispatcher::new(routes(&[(5, 6)]), 0.0);
        d.tick(&w, 0.0);
        assert_eq!(d.on_the_road(), 1);
        d.set_routes(Vec::new(), 1.0);
        d.tick(&w, 1.0 + DISMISS + 0.1);
        assert_eq!(d.on_the_road(), 0);
    }
}
