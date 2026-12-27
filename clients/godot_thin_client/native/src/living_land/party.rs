//! Travelling parties (envoys, trade, denial and station parties; scouts are unit symbols) as people crossing their hex, in
//! place of an icon disc. A party is drawn as a strength (one, two or three people, one behind another), never
//! a head count, and the colour of the shadow at its feet says whose it is.

use std::collections::HashMap;

use super::atlas::Walker;
use super::draw::Canvas;
use super::figure::{Facing, Stand, CADENCE};
use super::motion::smooth;
use super::traffic::Hex;

/// A person's height in hex radii: taller than a hauler on the road, because a party is what the icon stood for.
const BODY: f32 = 0.5;
/// Workers at which a party is drawn as two people, and as three.
const PAIR_FROM: u32 = 2;
const CROWD_FROM: u32 = 6;
/// Hex radii from the centre to where a crossing starts and ends (a little short of the edge).
const EDGE: f32 = 0.8;
/// Hex radii between one person and the next in line.
const FOLLOW: f32 = 0.3;
/// A crossing starts again when this share of the last one has been walked, so the hex is never empty.
const OVERLAP: f32 = 0.7;
/// Hex radii over which a person fades in at the start of a crossing and out at its end.
const FADE_LEN: f32 = 0.45;
/// Seconds whoever was in a hex they have left takes to fade out of it.
const LEAVE_FADE: f32 = 0.5;
/// Seconds a party takes to come up where it stands still.
const STAND_IN: f32 = 0.5;
/// Hex radii between parties that share a hex, and how many keep apart: the rest keep their icon.
const LANE: f32 = 0.34;
pub const MOST_PER_HEX: usize = 3;
/// Hex radii between people who stand side by side, and how far in front of its camp a party waits.
const STAND_GAP: f32 = 0.22;
pub const IN_FRONT_OF_CAMP: f32 = 0.42;

/// One party as the client knows it.
#[derive(Clone, Debug, PartialEq)]
pub struct PartyRow {
    pub id: i64,
    pub at: Hex,
    /// The hex it is heading for, or none while it stands.
    pub toward: Option<Hex>,
    pub workers: u32,
    pub color: [f32; 3],
    /// A camp is drawn on this hex, so a party that waits does so in front of it.
    pub camp: bool,
}

/// How many people stand for a party of this many workers.
pub fn people(workers: u32) -> usize {
    match workers {
        w if w >= CROWD_FROM => 3,
        w if w >= PAIR_FROM => 2,
        _ => 1,
    }
}

#[derive(Clone)]
struct Party {
    row: PartyRow,
    /// Unit heading across the hex, from where it comes in to where it goes out.
    heading: (f32, f32),
    /// Hex radii sideways of the middle of the hex, so parties sharing it keep clear of each other.
    lane: f32,
    since: f32,
    facing: Facing,
}

struct Leaving {
    party: Party,
    since: f32,
}

/// When a frame is drawn: the clock, whether the map holds still, how much the figures are grown at this zoom, and
/// how much of each party is kept (1 for those that are here, less for those fading out of a hex they left).
#[derive(Clone, Copy)]
pub struct When {
    pub t: f32,
    pub still: bool,
    pub figures: f32,
    pub keep: f32,
}

#[derive(Default)]
pub struct Parties {
    live: HashMap<i64, Party>,
    leaving: Vec<Leaving>,
}

impl Parties {
    /// The parties there are now. `heading` is `target seen from here` in hex radii, the short way round.
    /// Returns the ids it draws: a hex holds `MOST_PER_HEX`, and any more keep their icon.
    pub fn set(
        &mut self,
        rows: &[PartyRow],
        t: f32,
        heading: impl Fn(Hex, Hex) -> (f32, f32),
    ) -> Vec<i64> {
        let mut before = std::mem::take(&mut self.live);
        let mut seen: HashMap<Hex, usize> = HashMap::new();
        let mut drawn = Vec::new();
        let mut crowd: HashMap<Hex, usize> = HashMap::new();
        for row in rows {
            *crowd.entry(row.at).or_insert(0) += 1;
        }
        for row in rows {
            let slot = seen.entry(row.at).or_insert(0);
            let lane = *slot;
            *slot += 1;
            if lane >= MOST_PER_HEX {
                continue;
            }
            drawn.push(row.id);
            let on_hex = crowd[&row.at].min(MOST_PER_HEX);
            let lane = (lane as f32 - (on_hex as f32 - 1.0) * 0.5) * LANE;
            let dir = row.toward.map_or((0.0, 1.0), |to| {
                let (dx, dy) = heading(row.at, to);
                let far = dx.hypot(dy);
                if far > 0.0 {
                    (dx / far, dy / far)
                } else {
                    (0.0, 1.0)
                }
            });
            let party = match before.remove(&row.id) {
                Some(old) if old.row.at == row.at => Party {
                    row: row.clone(),
                    heading: dir,
                    lane,
                    since: old.since,
                    facing: old.facing,
                },
                old => {
                    if let Some(old) = old {
                        self.leaving.push(Leaving {
                            party: old,
                            since: t,
                        });
                    }
                    Party {
                        row: row.clone(),
                        heading: dir,
                        lane,
                        since: t,
                        facing: Facing::default(),
                    }
                }
            };
            self.live.insert(row.id, party);
        }
        for (_, gone) in before {
            self.leaving.push(Leaving {
                party: gone,
                since: t,
            });
        }
        drawn
    }

    pub fn forget(&mut self) {
        self.live.clear();
        self.leaving.clear();
    }

    /// Draw every party. `centre` is where a hex stands on this copy of the map and `visible` says whether a
    /// point is on screen. A still map holds everyone in the middle of their path.
    pub fn draw(
        &mut self,
        canvas: &mut Canvas,
        walkers: &[Walker; 2],
        when: When,
        shift: f32,
        visible: impl Fn(f32, f32) -> bool,
    ) {
        let t = when.t;
        self.leaving
            .retain(|l| t - l.since < LEAVE_FADE && t >= l.since);
        let leaving = self.leaving.iter_mut().map(|l| {
            let gone = 1.0 - smooth(l.since, l.since + LEAVE_FADE, t);
            (&mut l.party, gone)
        });
        let live = self.live.values_mut().map(|p| (p, 1.0));
        for (p, keep) in live.chain(leaving) {
            let (cx, cy) = super::hex_center(p.row.at.0, p.row.at.1);
            let centre = (cx + shift, cy);
            if !visible(centre.0, centre.1) {
                continue;
            }
            let walker = &walkers[(p.row.id & 1) as usize];
            p.draw(canvas, walker, When { keep, ..when }, centre);
        }
    }
}

impl Party {
    fn draw(&mut self, canvas: &mut Canvas, walker: &Walker, when: When, centre: (f32, f32)) {
        let When {
            t,
            still,
            figures,
            keep,
        } = when;
        let n = people(self.row.workers);
        let size = BODY * figures;
        let stride = walker.stride(size);
        let lane = self.lane;
        self.facing.face(t, self.heading);
        if self.row.toward.is_none() {
            let up = if still {
                1.0
            } else {
                smooth(0.0, STAND_IN, t - self.since)
            };
            let y = centre.1 + if self.row.camp { IN_FRONT_OF_CAMP } else { 0.0 };
            for i in 0..n {
                let side = (i as f32 - (n as f32 - 1.0) * 0.5) * STAND_GAP;
                let at = (centre.0 + lane + side, y);
                let stand = Stand {
                    at,
                    size,
                    phase: 0.0,
                    alpha: up * keep,
                    shadow: Some(self.row.color),
                };
                self.facing.draw(canvas, walker, t, stand);
            }
            return;
        }
        let (hx, hy) = self.heading;
        let side = (-hy * lane, hx * lane);
        let length = 2.0 * EDGE;
        let line = (n as f32 - 1.0) * FOLLOW;
        let pace = walker.stride(BODY) * CADENCE;
        let mut person = |d: f32, alpha: f32| {
            let along = -EDGE + d;
            let at = (
                centre.0 + hx * along + side.0,
                centre.1 + hy * along + side.1,
            );
            let phase = if still || stride <= 0.0 {
                0.0
            } else {
                (d - length) / stride
            };
            let stand = Stand {
                at,
                size,
                phase,
                alpha: alpha * keep,
                shadow: Some(self.row.color),
            };
            self.facing.draw(canvas, walker, t, stand);
        };
        if still {
            for i in 0..n {
                person(EDGE + line * 0.5 - i as f32 * FOLLOW, 1.0);
            }
            return;
        }
        if pace <= 0.0 {
            return;
        }
        let run = (length + line) / pace;
        let period = run * OVERLAP;
        let walked = (t - self.since).max(0.0);
        let k = (walked / period).floor() as i64;
        for crossing in [k - 1, k] {
            if crossing < 0 {
                continue;
            }
            let into = walked - crossing as f32 * period;
            if into >= run {
                continue;
            }
            let lead = into * pace;
            for i in 0..n {
                let d = lead - i as f32 * FOLLOW;
                if !(0.0..=length).contains(&d) {
                    continue;
                }
                let a = smooth(0.0, FADE_LEN, d) * (1.0 - smooth(length - FADE_LEN, length, d));
                if a > 0.0 {
                    person(d, a);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::atlas::Atlas;
    use super::*;

    fn walkers() -> [Walker; 2] {
        let atlas = Atlas::bundled();
        [atlas.walker("porter"), atlas.walker("porterw")]
    }

    fn toward(dx: f32, dy: f32) -> impl Fn(Hex, Hex) -> (f32, f32) {
        move |_, _| (dx, dy)
    }

    fn row(id: i64, at: Hex, to: Option<Hex>, workers: u32) -> PartyRow {
        PartyRow {
            id,
            at,
            toward: to,
            workers,
            color: [0.2, 0.6, 0.9],
            camp: false,
        }
    }

    /// Total alpha and the sprites' mean x drawn for a frame at `t`.
    fn frame(parties: &mut Parties, w: &[Walker; 2], t: f32, still: bool) -> (f32, f32, usize) {
        let mut canvas = Canvas::new(&Atlas::bundled());
        parties.draw(
            &mut canvas,
            w,
            When {
                t,
                still,
                figures: 1.0,
                keep: 1.0,
            },
            0.0,
            |_, _| true,
        );
        let alpha: f32 = canvas.sprites.iter().map(|i| i.color[3]).sum();
        let mean =
            canvas.sprites.iter().map(|i| i.x).sum::<f32>() / canvas.sprites.len().max(1) as f32;
        (alpha, mean, canvas.sprites.len())
    }

    #[test]
    fn a_strength_not_a_head_count() {
        assert_eq!([1, 2, 5, 6, 40].map(people), [1, 2, 2, 3, 3]);
    }

    #[test]
    fn a_travelling_party_is_on_screen_at_every_moment_of_a_long_run() {
        let w = walkers();
        let mut p = Parties::default();
        p.set(&[row(1, (5, 5), Some((9, 5)), 3)], 0.0, toward(1.0, 0.0));
        for step in 1..60 * 120 {
            let t = 1.5 + step as f32 / 60.0;
            let (alpha, _, _) = frame(&mut p, &w, t, false);
            assert!(alpha > 0.5, "empty at {t}: {alpha}");
        }
    }

    #[test]
    fn it_heads_towards_its_target_also_across_the_seam() {
        let w = walkers();
        for (heading, east) in [((1.0, 0.0), true), ((-1.0, 0.0), false)] {
            let mut p = Parties::default();
            // Across the seam the short way round is still just `target seen from here`.
            p.set(
                &[row(1, (0, 5), Some((15, 5)), 1)],
                0.0,
                toward(heading.0, heading.1),
            );
            let (_, x0, _) = frame(&mut p, &w, 2.0, false);
            let (_, x1, _) = frame(&mut p, &w, 2.2, false);
            assert_eq!(x1 > x0, east);
        }
    }

    #[test]
    fn a_party_that_stops_stands_still() {
        let w = walkers();
        let mut p = Parties::default();
        p.set(&[row(1, (5, 5), Some((9, 5)), 1)], 0.0, toward(1.0, 0.0));
        p.set(&[row(1, (5, 5), None, 1)], 3.0, toward(1.0, 0.0));
        frame(&mut p, &w, 5.0, false);
        let (_, a, _) = frame(&mut p, &w, 6.0, false);
        let (_, b, _) = frame(&mut p, &w, 7.0, false);
        assert!((a - b).abs() < 1e-4);
    }

    #[test]
    fn movement_off_draws_each_once_and_still() {
        let w = walkers();
        let mut p = Parties::default();
        p.set(&[row(1, (5, 5), Some((9, 5)), 1)], 0.0, toward(0.0, 1.0));
        frame(&mut p, &w, 1.0, true);
        let (a, x0, n0) = frame(&mut p, &w, 3.0, true);
        let (_, x1, n1) = frame(&mut p, &w, 9.0, true);
        assert_eq!((n0, n1), (1, 1));
        assert!(a > 0.99 && (x0 - x1).abs() < 1e-5);
    }

    #[test]
    fn whoever_was_in_the_hex_they_left_fades_out_there() {
        let w = walkers();
        let mut p = Parties::default();
        p.set(&[row(1, (5, 5), Some((9, 5)), 1)], 0.0, toward(1.0, 0.0));
        p.set(&[row(1, (6, 5), Some((9, 5)), 1)], 10.0, toward(1.0, 0.0));
        let (_, _, n) = frame(&mut p, &w, 10.1, false);
        assert!(n >= 1);
        let before = p.leaving.len();
        frame(&mut p, &w, 10.0 + LEAVE_FADE + 0.1, false);
        assert_eq!(before, 1);
        assert!(p.leaving.is_empty());
    }

    #[test]
    fn parties_sharing_a_hex_keep_to_their_own_lanes() {
        let w = walkers();
        let mut p = Parties::default();
        let rows: Vec<_> = (1..=3).map(|i| row(i, (5, 5), None, 1)).collect();
        p.set(&rows, 0.0, toward(0.0, 1.0));
        let mut canvas = Canvas::new(&Atlas::bundled());
        p.draw(
            &mut canvas,
            &w,
            When {
                t: 5.0,
                still: false,
                figures: 1.0,
                keep: 1.0,
            },
            0.0,
            |_, _| true,
        );
        let mut xs: Vec<f32> = canvas.sprites.iter().map(|i| i.x).collect();
        xs.sort_by(f32::total_cmp);
        assert_eq!(xs.len(), 3);
        assert!(xs.windows(2).all(|p| p[1] - p[0] > LANE * 0.5));
    }

    #[test]
    fn a_fourth_on_a_hex_is_left_to_its_icon() {
        let mut p = Parties::default();
        let rows: Vec<_> = (1..=4).map(|i| row(i, (5, 5), None, 1)).collect();
        assert_eq!(p.set(&rows, 0.0, toward(0.0, 1.0)), vec![1, 2, 3]);
    }

    #[test]
    fn nothing_is_drawn_off_screen() {
        let w = walkers();
        let mut p = Parties::default();
        p.set(&[row(1, (5, 5), None, 1)], 0.0, toward(0.0, 1.0));
        let mut canvas = Canvas::new(&Atlas::bundled());
        p.draw(
            &mut canvas,
            &w,
            When {
                t: 5.0,
                still: false,
                figures: 1.0,
                keep: 1.0,
            },
            0.0,
            |_, _| false,
        );
        assert!(canvas.sprites.is_empty());
    }
}
