//! A herd standing about. Everyone has a place; now and then one animal turns, walks to an empty
//! place and stays. The rest stand or graze, and a herd nobody works is nearly still, because a calm
//! map matters more than a busy one.

use super::atlas::{Pose, View, Walker};
use super::compose::HerdSpec;
use super::draw::{Canvas, Look};
use super::motion::{smooth, Rng};

/// Seconds to turn right round.
pub const HALF_TURN: f32 = 0.34;
/// Seconds between one animal setting off and the next, worked and wild.
const BUSY_PAUSE: (f32, f32) = (5.0, 6.0);
const WILD_PAUSE: (f32, f32) = (30.0, 15.0);
/// A walk worth taking, in hex radii, and the steepest one (nothing walks straight up the map).
const WALK_LENGTH: (f32, f32) = (0.16, 0.75);
const WALK_STEEPEST: f32 = 0.75;
/// Room a walker keeps from the others on its way.
const WALK_BERTH: f32 = 0.17;
/// Most of a herd on the move at once.
const MOST_WALKING: usize = 2;
const TRIES: usize = 14;
/// Seconds one pose takes to dissolve into the next.
const DISSOLVE: f32 = 0.15;
const HEAD_DOWN: f32 = 0.28;
/// How far in from the edge a herd that has just arrived starts walking, and how much faster it goes.
const ARRIVE_FROM: f32 = 0.55;
const ARRIVE_HASTE: f32 = 1.7;
const ARRIVE_FADE: f32 = 0.8;
/// The gait's clock has jumped (a new game, a paused harness): stand everyone down.
const CLOCK_JUMP: f32 = 1.0;

/// What a zoom level asks of a herd.
#[derive(Clone, Copy, Debug)]
pub struct Zoom {
    /// Figure scale: grows as you zoom out.
    pub figures: f32,
    /// 1 shows the whole herd, 0 one animal standing for it.
    pub herd: f32,
    /// Close enough to notice a wild herd stirring.
    pub near: bool,
    /// Nothing moves.
    pub still: bool,
}

#[derive(Clone, Copy, Debug)]
struct Place {
    x: f32,
    y: f32,
    free: bool,
}

#[derive(Clone, Copy, Debug)]
struct Walk {
    from: (f32, f32),
    to: (f32, f32),
    start: f32,
    run: f32,
    turns: bool,
}

#[derive(Clone, Debug)]
struct Member {
    kind: usize,
    place: usize,
    left: bool,
    size: f32,
    head_down: bool,
    since: f32,
    hold: f32,
    walk: Option<Walk>,
}

struct Kind {
    walker: Walker,
}

pub struct Herd {
    pub spec: HerdSpec,
    kinds: Vec<Kind>,
    places: Vec<Place>,
    members: Vec<Member>,
    rng: Rng,
    next: f32,
    clock: f32,
    born: f32,
    arriving: bool,
}

/// A turn on the spot: which pose, how squeezed, and which way it faces. Each pose is eased to the
/// width of the next, so the outline never jumps.
pub fn turning(walker: &Walker, views: &[View], u: f32) -> Option<(usize, Pose, f32)> {
    const NARROWEST: f32 = 0.72;
    const WIDEST: f32 = 1.25;
    let widths: Vec<f32> = views
        .iter()
        .map(|v| walker.pose(*v).map(|p| p.width))
        .collect::<Option<_>>()?;
    let at = u.clamp(0.0, 0.9999) * (views.len() - 1) as f32;
    let (i, shown) = (at as usize, at.round() as usize);
    let wide = widths[i] + (widths[i + 1] - widths[i]) * (at - i as f32);
    let pose = walker.pose(views[shown])?;
    Some((shown, pose, (wide / widths[shown]).clamp(NARROWEST, WIDEST)))
}

const ABOUT: [View; 5] = [
    View::Side,
    View::Angled,
    View::Front,
    View::Angled,
    View::Side,
];
const ABOUT_FRONT: usize = 2;

impl Herd {
    /// `came_from` is where the herd stood last turn, relative to where it stands now.
    pub fn new(
        spec: HerdSpec,
        walkers: Vec<Walker>,
        t: f32,
        came_from: Option<(f32, f32)>,
    ) -> Self {
        let mut herd = Self {
            rng: Rng::new(spec.seed),
            kinds: walkers.into_iter().map(|walker| Kind { walker }).collect(),
            places: Vec::new(),
            members: Vec::new(),
            next: t,
            clock: t,
            born: t,
            arriving: came_from.is_some(),
            spec,
        };
        herd.lay_out(t);
        if let Some(from) = came_from {
            herd.arrive(from, t);
        }
        herd
    }

    /// Take a new count without disturbing anyone already standing. False when the ground itself
    /// changed, and the herd has to be laid out afresh.
    pub fn adopt(&mut self, spec: &HerdSpec, t: f32) -> bool {
        let same_ground = spec.area == self.spec.area
            && spec.beast == self.spec.beast
            && spec.size == self.spec.size
            && (spec.x, spec.y) == (self.spec.x, self.spec.y);
        if !same_ground {
            return false;
        }
        self.spec = spec.clone();
        let most = spec.count.min(self.places.len().saturating_sub(1)).max(1);
        while self.members.len() > most {
            if let Some(gone) = self.members.pop() {
                self.places[gone.place].free = true;
            }
        }
        while self.members.len() < most {
            self.settle(t);
        }
        true
    }

    /// Standing places in three staggered rows, a couple more than there are animals.
    fn lay_out(&mut self, t: f32) {
        const ROWS: usize = 3;
        const ROOMY: f32 = 0.66;
        let [half, top, bottom] = self.spec.area;
        let gap = self.spec.beast.room.max(self.spec.size * ROOMY);
        self.places.clear();
        for row in 0..ROWS {
            let middle = row == 1;
            let w = half * if middle { 1.0 } else { 0.86 };
            let spare = if middle { 0.0 } else { 0.5 };
            let count = ((2.0 * w / gap + spare).floor() as usize).max(1);
            let stagger = gap * 0.2 * (row as f32 - 1.0);
            for i in 0..=count {
                self.places.push(Place {
                    x: -w
                        + 2.0 * w * i as f32 / count as f32
                        + self.rng.jitter(0.125 * gap)
                        + stagger,
                    y: top
                        + (bottom - top) * row as f32 / (ROWS - 1) as f32
                        + self.rng.jitter(0.02),
                    free: true,
                });
            }
        }
        self.members.clear();
        for _ in 0..self.spec.count.min(self.places.len() - 1) {
            self.settle(t);
        }
        self.next = t + 2.0 + self.rng.unit() * if self.spec.busy { 5.0 } else { 30.0 };
    }

    /// Add one animal, on the free place furthest from the others.
    fn settle(&mut self, t: f32) {
        const FAR: f32 = 9.0;
        let taken: Vec<(f32, f32)> = self
            .members
            .iter()
            .map(|m| (self.places[m.place].x, self.places[m.place].y))
            .collect();
        let mut best = None;
        for (i, p) in self.places.iter().enumerate().filter(|(_, p)| p.free) {
            let near = taken
                .iter()
                .map(|(x, y)| (x - p.x).hypot((y - p.y) * 1.8))
                .fold(FAR, f32::min);
            let score = near * (0.75 + self.rng.unit() * 0.5);
            if best.is_none_or(|(_, s)| score > s) {
                best = Some((i, score));
            }
        }
        let Some((place, _)) = best else { return };
        self.places[place].free = false;
        // One cock, and hens after it.
        let kind = if self.members.is_empty() {
            0
        } else {
            self.kinds.len() - 1
        };
        self.members.push(Member {
            kind,
            place,
            left: self.rng.coin(),
            size: 0.92 + self.rng.unit() * 0.16,
            head_down: self.rng.coin(),
            since: t - self.rng.unit() * 8.0,
            hold: 5.0 + self.rng.unit() * 9.0,
            walk: None,
        });
    }

    /// The herd moved here this turn: walk the last stretch in from the side it came from.
    fn arrive(&mut self, from: (f32, f32), t: f32) {
        let far = from.0.hypot(from.1).max(f32::EPSILON);
        let (dx, dy) = (from.0 / far * ARRIVE_FROM, from.1 / far * ARRIVE_FROM);
        for m in &mut self.members {
            let to = (self.places[m.place].x, self.places[m.place].y);
            let start = (to.0 + dx, to.1 + dy);
            let pace = self.kinds[m.kind].walker.stride(self.spec.size * m.size)
                * self.spec.beast.cadence
                * ARRIVE_HASTE;
            if pace <= 0.0 {
                continue;
            }
            m.left = to.0 < start.0;
            m.head_down = false;
            m.walk = Some(Walk {
                from: start,
                to,
                start: t + self.rng.unit() * 0.6,
                run: ARRIVE_FROM / pace,
                turns: false,
            });
        }
    }

    /// Be where it was going, with nobody left on the way.
    pub fn finish_arriving(&mut self, t: f32) {
        self.stand_down(t);
        self.arriving = false;
    }

    fn stand_down(&mut self, t: f32) {
        for m in &mut self.members {
            m.walk = None;
            m.since = t - 1.0;
        }
        self.next = t + self.rng.unit() * BUSY_PAUSE.0;
    }

    /// Send one animal to an empty place, if one can get there without walking through another.
    fn send_one(&mut self, t: f32) {
        let (least, spread) = if self.spec.busy {
            BUSY_PAUSE
        } else {
            WILD_PAUSE
        };
        self.next = t + least + self.rng.unit() * spread;
        let resting: Vec<usize> = (0..self.members.len())
            .filter(|i| self.members[*i].walk.is_none())
            .collect();
        if resting.is_empty() || self.members.len() - resting.len() >= MOST_WALKING {
            return;
        }
        for _ in 0..TRIES {
            let who = resting[self.rng.index(resting.len())];
            let goal = self.rng.index(self.places.len());
            if !self.places[goal].free {
                continue;
            }
            let from = self.places[self.members[who].place];
            let to = self.places[goal];
            let (dx, dy) = (to.x - from.x, to.y - from.y);
            let length = dx.hypot(dy);
            if length < WALK_LENGTH.0
                || length > WALK_LENGTH.1
                || dy.abs() > dx.abs() * WALK_STEEPEST
                || self.blocked(who, from, dx, dy, length)
            {
                continue;
            }
            let walker = &self.kinds[self.members[who].kind].walker;
            let pace =
                walker.stride(self.spec.size * self.members[who].size) * self.spec.beast.cadence;
            if pace <= 0.0 {
                return;
            }
            let m = &mut self.members[who];
            let turns = (dx < 0.0) != m.left;
            m.walk = Some(Walk {
                from: (from.x, from.y),
                to: (to.x, to.y),
                start: t
                    + if m.head_down { 0.3 } else { 0.0 }
                    + if turns { HALF_TURN } else { 0.0 },
                run: length / pace,
                turns,
            });
            if m.head_down {
                (m.head_down, m.since) = (false, t);
            }
            self.places[m.place].free = true;
            self.places[goal].free = false;
            m.place = goal;
            return;
        }
    }

    fn blocked(&self, who: usize, from: Place, dx: f32, dy: f32, length: f32) -> bool {
        self.members.iter().enumerate().any(|(i, other)| {
            let o = self.places[other.place];
            let f =
                (((o.x - from.x) * dx + (o.y - from.y) * dy) / (length * length)).clamp(0.0, 1.0);
            i != who
                && ((from.x + dx * f - o.x) * 0.8).hypot((from.y + dy * f - o.y) * 2.2) < WALK_BERTH
        })
    }

    /// Move everyone to time `t` and draw them round the hex centre `(cx, cy)`.
    pub fn draw(
        &mut self,
        canvas: &mut Canvas,
        (cx, cy): (f32, f32),
        t: f32,
        zoom: Zoom,
        alpha: f32,
    ) {
        if t < self.clock - CLOCK_JUMP {
            self.stand_down(t);
            self.born = t - ARRIVE_FADE;
        }
        self.clock = t;
        if self.spec.beast.swims {
            self.draw_swimming(canvas, (cx, cy), t, zoom, alpha);
            return;
        }
        if t > self.next && zoom.herd > 0.5 && (self.spec.busy || zoom.near) && !zoom.still {
            self.send_one(t);
        }
        let alpha = if self.arriving {
            alpha * smooth(0.0, ARRIVE_FADE, t - self.born)
        } else {
            alpha
        };
        for i in 0..self.members.len() {
            if i > 0 && zoom.herd <= 0.0 {
                break;
            }
            // Far out one animal stands for the herd, so it is drawn larger.
            let (scale, a) = if i == 0 {
                (1.0 + 0.45 * (1.0 - zoom.herd), alpha)
            } else {
                (1.0, alpha * zoom.herd)
            };
            let size = self.spec.size * self.members[i].size * zoom.figures * scale;
            self.draw_member(canvas, i, (cx, cy), t, size, a);
        }
    }

    fn draw_member(
        &mut self,
        canvas: &mut Canvas,
        i: usize,
        (cx, cy): (f32, f32),
        t: f32,
        size: f32,
        alpha: f32,
    ) {
        let m = &mut self.members[i];
        let walker = &self.kinds[m.kind].walker;
        let Some(side) = walker.pose(View::Side) else {
            return;
        };
        let (Some(stand), graze) = (walker.stand, walker.graze) else {
            return;
        };
        let place = self.places[m.place];
        let (mut x, mut y) = (place.x, place.y);
        let (mut phase, mut stepping) = (0.0, 0.0);
        let mut turn = None;
        if let Some(w) = m.walk {
            let gone = t - w.start;
            let f = (gone / w.run).clamp(0.0, 1.0);
            x = w.from.0 + (w.to.0 - w.from.0) * f;
            y = w.from.1 + (w.to.1 - w.from.1) * f;
            // Counted back from the end, so the last step always lands on the loop's first frame.
            let length = (w.to.0 - w.from.0).hypot(w.to.1 - w.from.1);
            phase = (f - 1.0) * length / walker.stride(size).max(f32::EPSILON);
            if w.turns && (-HALF_TURN..0.0).contains(&gone) {
                turn = turning(walker, &ABOUT, (gone + HALF_TURN) / HALF_TURN);
            }
            if gone >= 0.0 {
                m.left = w.to.0 < w.from.0;
                stepping =
                    smooth(0.0, DISSOLVE, gone).min(1.0 - smooth(w.run, w.run + DISSOLVE, gone));
            }
            if gone > w.run + DISSOLVE {
                m.walk = None;
                m.since = t - 1.0;
                m.hold = 5.0 + self.rng.unit() * 8.0;
            }
        } else if t - m.since > m.hold {
            m.head_down = !m.head_down;
            m.since = t;
            m.hold = if m.head_down { 7.0 } else { 4.0 } + self.rng.unit() * 9.0;
        }
        let (px, py) = (cx + self.spec.x + x, cy + self.spec.y + y);
        let mut look = Look {
            flip: m.left,
            alpha,
            ..Look::default()
        };
        if let Some((shown, pose, squeeze)) = turn {
            look.squeeze = (squeeze, 1.0);
            look.flip = match shown.cmp(&ABOUT_FRONT) {
                std::cmp::Ordering::Less => m.left,
                std::cmp::Ordering::Equal => false,
                std::cmp::Ordering::Greater => !m.left,
            };
            if shown != 0 && shown != ABOUT.len() - 1 {
                canvas.walker_shadow(px, py, size * pose.width * squeeze, alpha);
                canvas.step(pose.strip, 0.0, px, py, size, look);
                return;
            }
        }
        // Standing, walking and grazing share one shadow, and each dissolves in over the one below.
        canvas.walker_shadow(px, py, size * side.width, alpha);
        look.shadow = false;
        let down = graze.map_or(0.0, |_| {
            let u = smooth(0.0, HEAD_DOWN, t - m.since);
            if m.head_down {
                u
            } else {
                1.0 - u
            }
        });
        let under = |over: f32| if over > 0.5 { 2.0 - 2.0 * over } else { 1.0 };
        if stepping < 1.0 && down < 1.0 {
            let a = alpha * under(down) * under(stepping);
            canvas.still(stand, px, py, size, Look { alpha: a, ..look });
        }
        if stepping > 0.0 {
            let a = alpha * (stepping * 2.0).min(1.0);
            let order = Some(py + 0.0002);
            canvas.step(
                side.strip,
                phase,
                px,
                py,
                size,
                Look {
                    alpha: a,
                    order,
                    ..look
                },
            );
        }
        if let (true, Some(graze)) = (down > 0.0, graze) {
            // The grazing art is drawn longer than it is tall, so antlered beasts shrink to match.
            let fit = if stand.w < graze.w {
                stand.w.max(0.9) / graze.w
            } else {
                1.0
            };
            let a = alpha * (down * 2.0).min(1.0) * under(stepping);
            let order = Some(py + 0.0004);
            canvas.still(
                graze,
                px,
                py,
                size * fit,
                Look {
                    alpha: a,
                    order,
                    ..look
                },
            );
        }
    }

    /// Fish show as leaps over water, rising and sinking in turn.
    fn draw_swimming(
        &mut self,
        canvas: &mut Canvas,
        (cx, cy): (f32, f32),
        t: f32,
        zoom: Zoom,
        alpha: f32,
    ) {
        const SPOTS: [(f32, f32); 3] = [(0.0, 0.0), (-0.36, 0.26), (0.34, 0.3)];
        const DRIFT: f32 = 0.03;
        let Some(fish) = self.kinds.first().and_then(|k| k.walker.stand) else {
            return;
        };
        for (i, (x, y)) in SPOTS.into_iter().enumerate().take(self.spec.count) {
            let a = if i == 0 { alpha } else { alpha * zoom.herd };
            let sway = t * 0.5 + i as f32 * 2.1;
            canvas.still(
                fish,
                cx + self.spec.x + x + sway.sin() * DRIFT,
                cy + self.spec.y + y + (sway * 1.3).cos() * DRIFT * 0.5,
                self.spec.size * zoom.figures,
                Look {
                    alpha: a,
                    flip: i == 1,
                    shadow: false,
                    ..Look::default()
                },
            );
        }
    }

    #[cfg(test)]
    fn walking(&self) -> usize {
        self.members.iter().filter(|m| m.walk.is_some()).count()
    }
}

#[cfg(test)]
mod tests {
    use super::super::atlas::Atlas;
    use super::super::compose::beast_for;
    use super::*;

    const LIVELY: Zoom = Zoom {
        figures: 1.0,
        herd: 1.0,
        near: true,
        still: false,
    };

    fn spec(species: &str, count: usize) -> HerdSpec {
        let beast = beast_for(species).expect("a known beast");
        HerdSpec {
            id: "h".into(),
            beast,
            x: 0.0,
            y: 0.0,
            count,
            size: beast.size,
            area: [0.5, -0.24, 0.28],
            busy: true,
            seed: 11,
        }
    }

    fn herd(species: &str, count: usize, came_from: Option<(f32, f32)>) -> (Herd, Canvas) {
        let atlas = Atlas::bundled();
        let s = spec(species, count);
        let walkers = s.beast.sprites.iter().map(|n| atlas.walker(n)).collect();
        (Herd::new(s, walkers, 0.0, came_from), Canvas::new(&atlas))
    }

    #[test]
    fn animals_move_now_and_then_but_never_all_at_once() {
        let (mut h, mut canvas) = herd("deer", 6, None);
        let mut ever = false;
        for frame in 0..60 * 120 {
            canvas.clear();
            h.draw(&mut canvas, (0.0, 0.0), frame as f32 / 60.0, LIVELY, 1.0);
            assert!(h.walking() <= MOST_WALKING);
            ever |= h.walking() > 0;
        }
        assert!(ever);
    }

    #[test]
    fn a_still_map_sends_nobody_anywhere() {
        let (mut h, mut canvas) = herd("deer", 6, None);
        for second in 0..200 {
            let zoom = Zoom {
                still: true,
                ..LIVELY
            };
            h.draw(&mut canvas, (0.0, 0.0), second as f32, zoom, 1.0);
            assert_eq!(h.walking(), 0);
        }
    }

    #[test]
    fn a_growing_herd_keeps_everyone_where_they_stood() {
        let (mut h, _) = herd("boar", 3, None);
        let before: Vec<usize> = h.members.iter().map(|m| m.place).collect();
        assert!(h.adopt(&spec("boar", 5), 1.0));
        let after: Vec<usize> = h.members.iter().map(|m| m.place).collect();
        assert_eq!(after.len(), 5);
        assert_eq!(&after[..3], &before[..]);
        assert!(h.adopt(&spec("boar", 1), 2.0));
        assert_eq!(h.members.len(), 1);
        assert_eq!(h.places.iter().filter(|p| !p.free).count(), 1);
    }

    #[test]
    fn a_herd_that_moved_walks_in_and_then_stands() {
        let (mut h, mut canvas) = herd("aurochs", 4, Some((1.7, 0.0)));
        assert_eq!(h.walking(), 4);
        h.next = f32::MAX;
        for frame in 0..60 * 30 {
            canvas.clear();
            h.draw(&mut canvas, (0.0, 0.0), frame as f32 / 60.0, LIVELY, 1.0);
        }
        assert_eq!(h.walking(), 0);
    }
}
