//! The whole map's living land: what stands on every known hex, what is moving, and the two instance
//! buffers a frame draws.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use super::atlas::{Atlas, Walker};
use super::compose::{compose, Act, Actor, HexInput, Mark, Prop, Rank, Scene};
use super::draw::{patch, Canvas, Look, INSTANCE_FLOATS};
use super::herd::{Herd, Zoom};
use super::lanes::lane;
use super::motion::{pop, smooth};
use super::party::{Parties, PartyRow, When};
use super::traffic::{Dispatcher, Hex, Route};
use super::wonders;
use super::{hex_center, hex_distance, neighbour, HEX_WIDTH, ROW_STEP};

/// Goods come from no further than this many hexes away.
const LANE_REACH: i32 = 7;
/// Fields touching the camp are already home.
const DOORSTEP: f32 = 2.0;
/// A herd further off than this did not walk here in a turn.
const FARTHEST_MOVE: f32 = 9.0;

/// Seconds new scenery takes to come up, one thing after another.
const GROUND_IN: f32 = 0.5;
const PROP_IN: f32 = 0.42;
const PROP_WAIT: f32 = 0.09;
const PROP_STAGGER: f32 = 0.035;
const ACTOR_IN: (f32, f32) = (0.35, 0.8);
/// A thing that has not moved further than this is the same thing, and does not come up again.
const SAME_PLACE: f32 = 0.02;
const ALWAYS: f32 = f32::MIN;
/// Seconds a wonder takes to move over when company comes or goes.
const GLIDE: f32 = 1.2;

/// Hex radius in pixels above which each kind of detail shows, and the seconds it fades over.
const PEOPLE_FROM: f32 = 30.0;
const MINOR_FROM: f32 = 32.0;
const HERD_FROM: f32 = 25.0;
const NEAR_FROM: f32 = 48.0;
const DETAIL_FADE: f32 = 0.16;
/// What carries meaning grows as you zoom out, in two steps, so it stays readable: how much more, and the
/// hex radii in pixels it grows between.
const GROWTH: [(f32, f32, f32); 2] = [(0.45, 34.0, 72.0), (0.6, 13.0, 32.0)];
/// Hex radii past the screen's edge that are still drawn, because a thing reaches out of its hex.
const PAST_TOP: f32 = 1.0;
/// A wonder is the tallest thing there is, and its clouds the widest.
const PAST_BOTTOM: f32 = 4.2;
const PAST_SIDES: f32 = 2.2;
/// The clock a still map is drawn at.
const STILL_CLOCK: f32 = 4.0;

const PERSON: f32 = 0.35;
/// Hex radius in pixels from which a travelling party is people and not an icon disc. It is the radius the
/// band name pill appears at (`MapView.BAND_NAME_PILL_MIN_RADIUS`), which is what `LivingLandLayer.draws_party`
/// asks, and it does not fade: a party is never drawn twice and never lost across the line.
pub const PARTY_FROM: f32 = 24.0;

/// Which of a camp's sites a carrier walks from.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Supply {
    pub site: Hex,
    pub camp: Hex,
}

/// The part of the map on screen, in hex radii, and how big a hex is there.
#[derive(Clone, Copy, Debug)]
pub struct Frame {
    pub left: f32,
    pub right: f32,
    pub top: f32,
    pub bottom: f32,
    pub hex_px: f32,
    pub time: f32,
    pub delta: f32,
    /// Hold everything where it stands.
    pub still: bool,
}

/// Where a wonder stands: across, down and how big.
type Stand = (f32, f32, f32);

/// A wonder on its way to where the scene now puts it.
#[derive(Clone, Copy)]
struct Glide {
    from: Stand,
    since: f32,
}

struct Placed {
    input: HexInput,
    scene: Scene,
    prop_born: Vec<f32>,
    ground_born: f32,
    glide: Option<Glide>,
}

struct Roaming {
    at: Hex,
    herd: Herd,
}

struct Fades {
    people: f32,
    minor: f32,
    herd: f32,
}

pub struct World {
    atlas: Atlas,
    porters: [Walker; 2],
    size: Hex,
    wraps: bool,
    water: Vec<bool>,
    mist: [f32; 3],
    hexes: HashMap<Hex, Placed>,
    herds: HashMap<String, Roaming>,
    camps: HashMap<Hex, Dispatcher>,
    parties: Parties,
    lanes: HashMap<(Hex, Hex), Option<Arc<super::lanes::Lane>>>,
    fades: Fades,
    opened: bool,
    /// Everything has been put where it belongs, for a still map to be drawn from.
    at_rest: bool,
    canvas: Canvas,
    ground: Vec<f32>,
    /// The patches that lie on top of a wonder's ground, gathered while the frame is built.
    over: Vec<f32>,
    figures: Vec<f32>,
}

impl Default for World {
    fn default() -> Self {
        let atlas = Atlas::bundled();
        Self {
            porters: [atlas.walker("porter"), atlas.walker("porterw")],
            canvas: Canvas::new(&atlas),
            atlas,
            size: (0, 0),
            wraps: false,
            water: Vec::new(),
            mist: [1.0; 3],
            hexes: HashMap::new(),
            herds: HashMap::new(),
            camps: HashMap::new(),
            parties: Parties::default(),
            lanes: HashMap::new(),
            fades: Fades {
                people: 1.0,
                minor: 1.0,
                herd: 1.0,
            },
            opened: false,
            at_rest: false,
            ground: Vec::new(),
            over: Vec::new(),
            figures: Vec::new(),
        }
    }
}

impl World {
    pub fn atlas(&self) -> &Atlas {
        &self.atlas
    }

    /// The map itself. `water` is one entry per hex, row by row.
    pub fn set_map(&mut self, width: i32, height: i32, wraps: bool, water: Vec<bool>) {
        if (width, height) != self.size || wraps != self.wraps {
            self.forget();
        }
        if water != self.water {
            self.lanes.clear();
        }
        (self.size, self.wraps, self.water) = ((width, height), wraps, water);
    }

    /// What remembered ground is multiplied by.
    pub fn set_mist(&mut self, mist: [f32; 3]) {
        self.mist = mist;
    }

    /// Drop everything, so the next scene opens as it stands instead of coming up.
    pub fn forget(&mut self) {
        self.hexes.clear();
        self.herds.clear();
        self.camps.clear();
        self.parties.forget();
        self.lanes.clear();
        self.opened = false;
    }

    /// Take a new picture of the map. Whatever did not change is left exactly as it was; what is new
    /// comes up, and a herd that moved walks in from where it stood.
    pub fn set_scene(&mut self, inputs: Vec<HexInput>, supplies: &[Supply], t: f32) {
        let mut before = std::mem::take(&mut self.hexes);
        let fresh = if self.opened { t } else { ALWAYS };
        for input in inputs {
            let at = (input.col, input.row);
            let old = before.remove(&at);
            let placed = match old {
                Some(p) if p.input == input => p,
                old => {
                    let scene = compose(&input, &self.atlas);
                    let mut late = 0;
                    let prop_born = scene
                        .props
                        .iter()
                        .map(|p| {
                            old.as_ref().and_then(|o| o.born(p)).unwrap_or_else(|| {
                                late += 1;
                                fresh + PROP_WAIT + late as f32 * PROP_STAGGER
                            })
                        })
                        .collect();
                    let ground_born = match &old {
                        Some(o) if o.same_ground(&scene) => o.ground_born,
                        _ => fresh,
                    };
                    let glide = old.as_ref().and_then(|o| o.glide_to(&scene, t));
                    Placed {
                        input,
                        scene,
                        prop_born,
                        ground_born,
                        glide,
                    }
                }
            };
            self.hexes.insert(at, placed);
        }
        self.settle_herds(t);
        self.settle_roads(supplies, t);
        self.opened = true;
        self.at_rest = false;
    }

    /// The travelling parties drawn as people, on dry ground (the caller has dropped any out of sight). Returns the ids it draws; the rest
    /// keep their icon.
    pub fn set_parties(&mut self, rows: &[PartyRow], t: f32) -> Vec<i64> {
        let (size, wraps) = (self.size, self.wraps);
        let here: Vec<PartyRow> = rows
            .iter()
            .filter(|r| self.dry(r.at.0, r.at.1))
            .cloned()
            .collect();
        self.parties.set(&here, t, |at, to| {
            let (a, b) = (hex_center(at.0, at.1), hex_center(to.0, to.1));
            let (mut dx, dy) = (b.0 - a.0, b.1 - a.1);
            if wraps {
                let round = size.0 as f32 * HEX_WIDTH;
                dx -= (dx / round).round() * round;
            }
            (dx, dy)
        })
    }

    /// Nothing comes up or walks in on a still map: whatever is new is simply there.
    fn come_to_rest(&mut self, t: f32) {
        for p in self.hexes.values_mut() {
            p.ground_born = ALWAYS;
            p.prop_born.fill(ALWAYS);
            p.glide = None;
        }
        for r in self.herds.values_mut() {
            r.herd.finish_arriving(t);
        }
    }

    fn settle_herds(&mut self, t: f32) {
        let mut before = std::mem::take(&mut self.herds);
        for (at, placed) in &self.hexes {
            for spec in &placed.scene.herds {
                let was = before.remove(&spec.id);
                let came_from = was.as_ref().and_then(|w| self.moved(w.at, *at));
                let kept = was
                    .filter(|w| w.at == *at)
                    .and_then(|mut w| w.herd.adopt(spec, t).then_some(w.herd));
                let herd = kept.unwrap_or_else(|| {
                    let sprites = spec.beast.sprites;
                    let walkers = sprites.iter().map(|n| self.atlas.walker(n)).collect();
                    Herd::new(spec.clone(), walkers, t, came_from)
                });
                self.herds
                    .insert(spec.id.clone(), Roaming { at: *at, herd });
            }
        }
    }

    /// Where a herd came from, seen from where it is.
    fn moved(&self, from: Hex, to: Hex) -> Option<(f32, f32)> {
        let (dx, dy) = self.offset(from, to);
        let far = dx.hypot(dy);
        (far > 0.0 && far < FARTHEST_MOVE).then_some((dx, dy))
    }

    /// `from` seen from `to`, in hex radii, the short way round the map.
    fn offset(&self, from: Hex, to: Hex) -> (f32, f32) {
        let (a, b) = (hex_center(from.0, from.1), hex_center(to.0, to.1));
        let (mut dx, dy) = (a.0 - b.0, a.1 - b.1);
        if self.wraps {
            let round = self.size.0 as f32 * HEX_WIDTH;
            dx -= (dx / round).round() * round;
        }
        (dx, dy)
    }

    /// Where a hex sits in a row-by-row list of the map, or nothing when it is off the map.
    fn index(&self, col: i32, row: i32) -> Option<usize> {
        let col = match (self.wraps, self.size.0) {
            (true, w) if w > 0 => col.rem_euclid(w),
            _ => col,
        };
        let inside = (0..self.size.0).contains(&col) && (0..self.size.1).contains(&row);
        inside.then(|| (row * self.size.0 + col) as usize)
    }

    fn dry(&self, col: i32, row: i32) -> bool {
        self.index(col, row)
            .is_some_and(|i| !self.water.get(i).copied().unwrap_or(false))
    }

    fn settle_roads(&mut self, supplies: &[Supply], t: f32) {
        let mut wanted: HashMap<Hex, Vec<Route>> = HashMap::new();
        let mut in_use = HashSet::new();
        for s in supplies {
            let (dx, dy) = self.offset(s.site, s.camp);
            if dx.hypot(dy) <= DOORSTEP {
                continue;
            }
            // The camp's own columns, so a lane never runs the long way round a wrapped map.
            let mut site = s.site;
            if self.wraps {
                let w = self.size.0;
                site.0 -= ((site.0 - s.camp.0) as f32 / w as f32).round() as i32 * w;
            }
            // A lane's search box is square, so it reaches further than this on its own.
            if hex_distance(site, s.camp) > LANE_REACH {
                continue;
            }
            let found = match self.lanes.get(&(s.site, s.camp)) {
                Some(known) => known.clone(),
                None => {
                    let made = lane(site, s.camp, LANE_REACH, |c, r| self.dry(c, r)).map(Arc::new);
                    self.lanes.insert((s.site, s.camp), made.clone());
                    made
                }
            };
            in_use.insert((s.site, s.camp));
            if let Some(lane) = found {
                let routes = wanted.entry(s.camp).or_default();
                routes.push(Route { site: s.site, lane });
            }
        }
        self.lanes.retain(|ends, _| in_use.contains(ends));
        self.camps.retain(|camp, _| wanted.contains_key(camp));
        for (camp, routes) in wanted {
            match self.camps.get_mut(&camp) {
                Some(d) => d.set_routes(routes, t),
                None => {
                    let mut d = Dispatcher::new(routes, t);
                    d.open_mid_scene(&self.porters, t);
                    self.camps.insert(camp, d);
                }
            }
        }
    }

    /// Every hex drawn, with where its names and warnings go.
    pub fn all_marks(&self) -> impl Iterator<Item = (&HexInput, &[Mark])> {
        self.hexes
            .values()
            .map(|p| (&p.input, p.scene.marks.as_slice()))
    }

    /// One byte per hex, row by row: set where a patch covers the ground, so roads are drawn again
    /// over the top of it.
    pub fn covered(&self) -> Vec<u8> {
        let (w, h) = self.size;
        let mut out = vec![0; (w.max(0) * h.max(0)) as usize];
        for (&(col, row), p) in &self.hexes {
            if p.scene.decals.is_empty() {
                continue;
            }
            // A wonder's ground reaches out onto the dry land beside it.
            let beside = (0..p.input.dry_sides.len())
                .filter(|side| p.input.wonder.is_some() && p.input.dry_sides[*side])
                .map(|side| neighbour(col, row, side));
            for (c, r) in std::iter::once((col, row)).chain(beside) {
                if let Some(i) = self.index(c, r) {
                    out[i] = u8::MAX;
                }
            }
        }
        out
    }

    /// Draw one frame. Returns the ground patches and the standing things, as instance floats.
    pub fn frame(&mut self, f: Frame) -> (&[f32], &[f32]) {
        self.ground.clear();
        self.figures.clear();
        self.canvas.clear();
        if f.still && !self.at_rest {
            self.come_to_rest(f.time);
        }
        self.at_rest = f.still;
        let fade = |v: &mut f32, on: bool| {
            let part = if f.still { 1.0 } else { f.delta / DETAIL_FADE };
            let step = if on { part } else { -part };
            *v = (*v + step).clamp(0.0, 1.0);
        };
        fade(&mut self.fades.people, f.hex_px > PEOPLE_FROM);
        fade(&mut self.fades.minor, f.hex_px > MINOR_FROM);
        fade(&mut self.fades.herd, f.hex_px > HERD_FROM);
        let figures = GROWTH.iter().fold(1.0, |size, (more, from, to)| {
            size + more * (1.0 - smooth(*from, *to, f.hex_px))
        });
        let zoom = Zoom {
            figures,
            herd: self.fades.herd,
            near: f.hex_px > NEAR_FROM,
            still: f.still,
        };
        let t = if f.still { STILL_CLOCK } else { f.time };
        let rows = ((f.top - PAST_TOP) / ROW_STEP).floor() as i32
            ..=((f.bottom + PAST_BOTTOM) / ROW_STEP).ceil() as i32;
        let cols = ((f.left - PAST_SIDES) / HEX_WIDTH).floor() as i32
            ..=((f.right + PAST_SIDES) / HEX_WIDTH).ceil() as i32;
        for row in rows {
            for col in cols.clone() {
                let id = match self.wraps && self.size.0 > 0 {
                    true => col.rem_euclid(self.size.0),
                    false => col,
                };
                let Some(p) = self.hexes.get(&(id, row)) else {
                    continue;
                };
                let centre = hex_center(col, row);
                self.canvas.tint = if p.input.seen { [1.0; 3] } else { self.mist };
                p.draw_ground(
                    &mut self.ground,
                    &mut self.over,
                    self.canvas.tint,
                    centre,
                    f.time,
                );
                p.draw_props(&mut self.canvas, centre, &f, figures, self.fades.minor);
                if !p.input.seen {
                    continue;
                }
                let up = smooth(ACTOR_IN.0, ACTOR_IN.1, f.time - p.ground_born);
                // A wonder's movement comes and stays with its painting, whatever the ground does.
                let wonder_up = smooth(ACTOR_IN.0, ACTOR_IN.1, f.time - p.wonder_born());
                for spec in &p.scene.herds {
                    if let Some(r) = self.herds.get_mut(&spec.id) {
                        r.herd.draw(&mut self.canvas, centre, f.time, zoom, up);
                    }
                }
                for a in &p.scene.actors {
                    let people = self.fades.people * up;
                    let a = p.actor(a, f.time);
                    let up = match a.act {
                        Act::Wonder(..) => wonder_up,
                        _ => up,
                    };
                    draw_actor(
                        &mut self.canvas,
                        &self.atlas,
                        &a,
                        centre,
                        t,
                        figures,
                        people,
                        up,
                    );
                }
            }
        }
        self.ground.append(&mut self.over);
        self.canvas.tint = [1.0; 3];
        if !f.still {
            self.draw_roads(&f, figures);
        }
        if f.hex_px >= PARTY_FROM {
            self.draw_parties(&f, figures);
        }
        let Self {
            canvas, figures, ..
        } = self;
        canvas
            .sprites
            .sort_unstable_by(|a, b| a.order.total_cmp(&b.order));
        figures.reserve((canvas.shadows.len() + canvas.sprites.len()) * INSTANCE_FLOATS);
        for i in canvas.shadows.iter().chain(&canvas.sprites) {
            i.write(0.0, figures);
        }
        (&self.ground, &self.figures)
    }

    fn draw_parties(&mut self, f: &Frame, figures: f32) {
        let round = self.size.0 as f32 * HEX_WIDTH;
        let copies = if self.wraps {
            (f.left / round).floor() as i32 - 1..=(f.right / round).ceil() as i32
        } else {
            0..=0
        };
        let visible = |x: f32, y: f32| {
            (f.left - 1.0..f.right + 1.0).contains(&x) && (f.top - 1.0..f.bottom + 1.0).contains(&y)
        };
        for k in copies {
            let shift = k as f32 * round;
            let when = When {
                t: if f.still { STILL_CLOCK } else { f.time },
                still: f.still,
                figures,
                keep: 1.0,
            };
            self.parties
                .draw(&mut self.canvas, &self.porters, when, shift, visible);
        }
    }

    fn draw_roads(&mut self, f: &Frame, figures: f32) {
        let round = self.size.0 as f32 * HEX_WIDTH;
        let copies = if self.wraps {
            (f.left / round).floor() as i32 - 1..=(f.right / round).ceil() as i32
        } else {
            0..=0
        };
        let visible = |x: f32, y: f32| {
            (f.left - 1.0..f.right + 1.0).contains(&x) && (f.top - 1.0..f.bottom + 1.0).contains(&y)
        };
        for d in self.camps.values_mut() {
            d.tick(&self.porters, f.time);
            if self.fades.people <= 0.0 {
                continue;
            }
            for k in copies.clone() {
                let dx = k as f32 * round;
                let people = self.fades.people;
                d.draw(
                    &mut self.canvas,
                    &self.porters,
                    f.time,
                    dx,
                    figures,
                    people,
                    visible,
                );
            }
        }
    }
}

impl Placed {
    /// The wonder's painting and where it is in `prop_born`.
    fn wonder(&self) -> Option<(usize, &Prop)> {
        let mut props = self.scene.props.iter().enumerate();
        props.find(|(_, p)| p.rank == Rank::Wonder)
    }

    fn wonder_born(&self) -> f32 {
        self.wonder()
            .map_or(self.ground_born, |(i, _)| self.prop_born[i])
    }

    /// Where the wonder is drawn now.
    fn wonder_stands(&self, t: f32) -> Option<Stand> {
        let (_, p) = self.wonder()?;
        let Some(g) = self.glide else {
            return Some((p.x, p.y, p.size));
        };
        let k = smooth(0.0, GLIDE, t - g.since);
        // Weighted, so that it ends exactly in place.
        let part = |from: f32, to: f32| from * (1.0 - k) + to * k;
        Some((
            part(g.from.0, p.x),
            part(g.from.1, p.y),
            part(g.from.2, p.size),
        ))
    }

    /// How the wonder gets from here to its place in the next scene. One already on its way there
    /// carries on.
    fn glide_to(&self, next: &Scene, t: f32) -> Option<Glide> {
        let (_, was) = self.wonder()?;
        let to = next.props.iter().find(|p| p.rank == Rank::Wonder)?;
        if was.still != to.still {
            return None;
        }
        if (was.x, was.y, was.size) == (to.x, to.y, to.size) {
            return self.glide;
        }
        let from = self.wonder_stands(t)?;
        Some(Glide { from, since: t })
    }

    /// An actor of this hex as it is drawn now: a wonder's movement goes where its painting is.
    fn actor(&self, a: &Actor, t: f32) -> Actor {
        match (a.act, self.wonder_stands(t)) {
            (Act::Wonder(kind, _), Some((x, y, size))) => Actor {
                act: Act::Wonder(kind, size),
                x,
                y,
                ..*a
            },
            _ => *a,
        }
    }

    /// When the prop standing here, if it is the same one, first came up. A wonder is the same one
    /// wherever on its hex it stands, and so are the houses of bands that share a hex: selecting another
    /// band brings its camp to the front, which builds nothing.
    fn born(&self, prop: &Prop) -> Option<f32> {
        let shared = !self.input.beside.is_empty();
        self.scene
            .props
            .iter()
            .position(|p| {
                p.still == prop.still
                    && (prop.rank == Rank::Wonder
                        || (shared && p.fixed && prop.fixed)
                        || ((p.x - prop.x).abs() < SAME_PLACE && (p.y - prop.y).abs() < SAME_PLACE))
            })
            .map(|i| self.prop_born[i])
    }

    fn same_ground(&self, scene: &Scene) -> bool {
        let kinds = |s: &Scene| s.decals.iter().map(|d| d.patch).collect::<Vec<_>>();
        kinds(&self.scene) == kinds(scene)
    }

    /// A wonder's patches go to `under`, the rest to `over`.
    fn draw_ground(
        &self,
        under: &mut Vec<f32>,
        over: &mut Vec<f32>,
        tint: [f32; 3],
        (cx, cy): (f32, f32),
        t: f32,
    ) {
        for d in &self.scene.decals {
            let (born, out) = if d.under {
                (self.wonder_born(), &mut *under)
            } else {
                (self.ground_born, &mut *over)
            };
            let up = smooth(0.0, GROUND_IN, t - born);
            let color = [
                tint[0] * d.shade,
                tint[1] * d.shade,
                tint[2] * d.shade,
                d.alpha * up,
            ];
            patch(d.patch, cx + d.x, cy + d.y, 2.0 * d.size, d.spin, color).write(0.0, out);
        }
    }

    fn draw_props(
        &self,
        canvas: &mut Canvas,
        (cx, cy): (f32, f32),
        f: &Frame,
        figures: f32,
        minor: f32,
    ) {
        const MINOR_GROWTH: f32 = 0.4;
        let stands = self.wonder_stands(f.time);
        for (p, born) in self.scene.props.iter().zip(&self.prop_born) {
            let alpha = if p.rank == Rank::Minor { minor } else { 1.0 };
            if f.time <= *born || alpha <= 0.0 {
                continue;
            }
            let up = pop((f.time - born) / PROP_IN);
            let grown = match p.rank {
                Rank::Hero => figures,
                Rank::Wonder => wonders::growth(figures),
                Rank::Minor => 1.0 + (figures - 1.0) * MINOR_GROWTH,
                Rank::Fence => 1.0,
            };
            let (across, down, size) = match (p.rank, stands) {
                (Rank::Wonder, Some(now)) => now,
                _ => (p.x, p.y, p.size),
            };
            let (x, y) = (cx + across, cy + down);
            let look = Look {
                flip: p.flip,
                alpha,
                squeeze: p.squeeze,
                sway: (p.sways && !f.still).then_some(p.seed),
                shade: p.shade,
                // A round shadow under a slanting run would lie across the grass, and a pit casts none.
                shadow: p.rank != Rank::Fence && !p.flat,
                order: Some(cy + p.y + p.lift),
            };
            canvas.still(p.still, x, y, size * grown * up, look);
        }
    }
}

const WOOD_CHIPS: [f32; 3] = [0.9, 0.75, 0.5];
const STONE_DUST: [f32; 3] = [0.86, 0.84, 0.78];
const FLAME: [f32; 3] = [1.0, 0.62, 0.12];
const FLAME_HEART: [f32; 3] = [1.0, 0.93, 0.5];
const FIRELIGHT: [f32; 3] = [1.0, 0.55, 0.15];
/// Smoke is a soft grey that reads on dry grass and thatch: dark where it leaves the roof or the fire, pale as it
/// thins out and rises.
const SMOKE_FOOT: [f32; 3] = [0.30, 0.29, 0.29];
const SMOKE_TOP: [f32; 3] = [0.74, 0.73, 0.72];
/// How solid it is at its foot, before it fades, and how big its first puff is next to the ones above it.
const SMOKE_DENSITY: f32 = 1.0;
/// Puffs in one plume: close enough to overlap, so the plume reads as one body of smoke and not as dots.
const SMOKE_PUFFS: usize = 16;
const SMOKE_FOOT_SIZE: f32 = 0.2;
/// Smoke drifts over anything within three hexes in front of it.
const SMOKE_ORDER: f32 = 3.0;

#[allow(clippy::too_many_arguments)]
fn draw_actor(
    canvas: &mut Canvas,
    atlas: &Atlas,
    a: &Actor,
    (cx, cy): (f32, f32),
    t: f32,
    figures: f32,
    people: f32,
    up: f32,
) {
    const HUNTER: f32 = 1.12;
    let (x, y) = (cx + a.x, cy + a.y);
    let size = PERSON * figures;
    let look = Look {
        flip: a.flip,
        alpha: people,
        ..Look::default()
    };
    let shift = (t * 0.25 + a.seed).sin();
    match a.act {
        Act::Work(still) => canvas.still(still, x + shift * 0.05, y, size, look),
        Act::Hunt(still) => {
            let creep = (shift + 1.0) * if a.flip { -0.04 } else { 0.04 };
            canvas.still(still, x + creep, y, size * HUNTER, look);
        }
        Act::Chop(strip) | Act::Dig(strip) => {
            // The blow lands on this share of the swing, and the dust follows it.
            const DUST: f32 = 0.22;
            const PUFFS: usize = 3;
            const BODY: f32 = 0.6;
            let chopping = matches!(a.act, Act::Chop(_));
            let lands = if chopping { 5.0 } else { 6.0 } / strip.frames as f32;
            let pace = 0.5 + 0.13 * (a.seed * 7.31).fract();
            let at = (t * pace + a.seed).rem_euclid(1.0);
            canvas.walker_shadow(x, y, size * BODY, people);
            canvas.step(strip, at, x, y, size, look);
            if at > lands && at < lands + DUST && people > 0.0 {
                let d = (at - lands) / DUST;
                let ahead = if a.flip { -1.0 } else { 1.0 };
                let reach = if chopping { 0.075 } else { 0.05 };
                let color = if chopping { WOOD_CHIPS } else { STONE_DUST };
                for i in 0..PUFFS {
                    let i = i as f32;
                    canvas.puff(
                        x + ahead * (reach + (i - 1.0) * 0.06 * d) * figures,
                        y - (0.01 + 0.1 * d * (1.0 + i * 0.4)),
                        (0.05 + 0.07 * d) * figures,
                        color,
                        (1.0 - d) * 0.6 * people,
                        y + 0.01,
                    );
                }
            }
        }
        Act::Fire => {
            let still = atlas.still("firepit");
            canvas.still(
                still,
                x,
                y,
                0.26 * figures,
                Look {
                    alpha: up,
                    ..Look::default()
                },
            );
            let flicker = 0.8 + 0.2 * (t * 11.0).sin() + 0.12 * (t * 17.0).sin();
            canvas.puff(x, y - 0.1, 0.42 * flicker, FIRELIGHT, 0.3 * up, y + 0.01);
            canvas.puff(x, y - 0.1, 0.13 * flicker, FLAME, 0.95 * up, y + 0.02);
            canvas.puff(x, y - 0.09, 0.07 * flicker, FLAME_HEART, up, y + 0.03);
            smoke(canvas, x, y - 0.12, 0.34, t, a.seed, up * 0.8);
        }
        Act::Smoke(size) => smoke(canvas, x, y, size, t, a.seed, up),
        Act::Wonder(kind, size) => {
            let site = wonders::Site {
                x,
                y,
                size: size * wonders::growth(figures),
                order: cy + wonders::DEPTH,
                alpha: up,
                seed: a.seed,
            };
            wonders::draw(canvas, atlas, kind, site, t);
        }
    }
}

fn smoke(canvas: &mut Canvas, x: f32, y: f32, size: f32, t: f32, seed: f32, alpha: f32) {
    for i in 0..SMOKE_PUFFS {
        let f = (t * 0.13 + i as f32 / SMOKE_PUFFS as f32 + seed).rem_euclid(1.0);
        let rgb = std::array::from_fn(|c| SMOKE_FOOT[c] + (SMOKE_TOP[c] - SMOKE_FOOT[c]) * f);
        canvas.puff(
            x + f * f * 0.42 + (f * 7.0 + seed).sin() * 0.03,
            y - f * size * 1.5,
            (SMOKE_FOOT_SIZE + f * 0.42) * size * 1.6,
            rgb,
            (f * 5.0).min(1.0) * (1.0 - f).powf(0.7) * SMOKE_DENSITY * alpha,
            y + SMOKE_ORDER,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::super::compose::{
        CampInput, CampSize, Deposit, HerdInput, Keep, PlantRung, Plants, Side, Wonder, WoodRung,
        SIDES,
    };
    use super::*;

    const W: i32 = 40;
    const H: i32 = 24;

    fn world() -> World {
        let mut w = World::default();
        w.set_map(W, H, true, vec![false; (W * H) as usize]);
        w
    }

    fn view(time: f32) -> Frame {
        Frame {
            left: 0.0,
            right: 30.0,
            top: 0.0,
            bottom: 20.0,
            hex_px: 60.0,
            time,
            delta: 0.016,
            still: false,
        }
    }

    fn berries(col: i32, row: i32, fill: f32) -> HexInput {
        HexInput {
            col,
            row,
            seen: true,
            plants: Some(Plants {
                species: vec!["berry_scrub".into()],
                fill,
                rung: PlantRung::Wild,
                workers: 2,
            }),
            ..Default::default()
        }
    }

    fn deer(col: i32, row: i32) -> HexInput {
        HexInput {
            col,
            row,
            seen: true,
            herds: vec![HerdInput {
                id: "deer-1".into(),
                species: "deer".into(),
                head: 30.0,
                keep: Keep::Wild,
                workers: 0,
            }],
            ..Default::default()
        }
    }

    fn wonder(col: i32, row: i32) -> HexInput {
        HexInput {
            col,
            row,
            seen: true,
            wonder: Some(Wonder::GreatPeak),
            dry_sides: [true; SIDES],
            ..Default::default()
        }
    }

    #[test]
    fn a_wonders_ground_lies_under_the_fields_on_both_sides_of_it() {
        let farm = |col| {
            let mut h = berries(col, 5, 1.0);
            h.plants.as_mut().expect("plants").rung = PlantRung::Farm;
            h
        };
        let mut w = world();
        w.set_scene(vec![farm(4), wonder(5, 5), farm(6)], &[], 0.0);
        let patches: Vec<f32> = w
            .frame(view(1.0))
            .0
            .chunks(INSTANCE_FLOATS)
            .map(|i| i[12])
            .collect();
        let snow = f32::from(w.atlas.patch("snow"));
        let laid = 1 + SIDES;
        assert!(patches.len() > laid);
        assert!(patches[..laid].iter().all(|p| *p == snow), "{patches:?}");
        assert!(patches[laid..].iter().all(|p| *p != snow), "{patches:?}");
    }

    #[test]
    fn roads_are_drawn_again_beside_a_wonder() {
        let mut w = world();
        let mut shore = wonder(0, 5);
        shore.dry_sides[Side::East as usize] = false;
        w.set_scene(vec![shore], &[], 0.0);
        let covered = w.covered();
        let at = |col: i32, row: i32| covered[(row * W + col) as usize] != 0;
        assert!(at(0, 5));
        assert!(at(W - 1, 5), "across the seam");
        assert!(!at(1, 5), "not onto water or the unknown");
        assert_eq!(covered.iter().filter(|c| **c != 0).count(), SIDES);
        // Off the top of the map there is nothing to mark.
        w.set_scene(vec![wonder(5, 0)], &[], 1.0);
        assert_eq!(w.covered().iter().filter(|c| **c != 0).count(), 5);
    }

    /// Middle, foot and width of the wonder's painting in the frame just drawn.
    fn painted(w: &mut World, f: Frame) -> (f32, f32, f32) {
        const STAND: f32 = 0.95;
        let cell = f32::from(w.atlas.still(Wonder::GreatPeak.id()).index);
        let figures = w.frame(f).1;
        let i = figures
            .chunks(INSTANCE_FLOATS)
            .find(|i| i[12] == cell)
            .expect("painted");
        (i[3] + i[0] * 0.5, i[7] + i[5] * STAND, i[0])
    }

    #[test]
    fn a_wonder_glides_over_when_company_comes() {
        // Close enough that nothing is drawn larger than it is.
        let close = |time| Frame {
            hex_px: 100.0,
            ..view(time)
        };
        let near = |a: f32, b: f32| (a - b).abs() < 1e-3;
        let company = || {
            let mut h = wonder(5, 5);
            h.herds = deer(5, 5).herds;
            h.herds[0].workers = 4;
            h
        };
        let mut w = world();
        w.set_scene(vec![wonder(5, 5)], &[], 0.0);
        let start = painted(&mut w, close(1.0));
        w.set_scene(vec![company()], &[], 5.0);
        let first = painted(&mut w, close(5.0));
        assert!(near(first.0, start.0) && near(first.1, start.1) && near(first.2, start.2));
        let halfway = painted(&mut w, close(5.0 + GLIDE * 0.5));
        let end = painted(&mut w, close(5.0 + GLIDE));
        assert!(end.1 < halfway.1 && halfway.1 < start.1);
        assert!(end.2 < halfway.2 && halfway.2 < start.2);

        let p = &w.hexes[&(5, 5)];
        let (_, prop) = p.wonder().expect("a wonder");
        assert_eq!(
            p.wonder_stands(5.0 + GLIDE),
            Some((prop.x, prop.y, prop.size))
        );
        for step in 0..=10 {
            let t = 5.0 + GLIDE * step as f32 / 10.0;
            let now = p.wonder_stands(t).expect("standing");
            assert!(now.2 >= prop.size - 1e-3, "{now:?}");
            let moving = p.scene.actors.iter().map(|a| p.actor(a, t));
            let site = moving.filter_map(|a| match a.act {
                Act::Wonder(_, size) => Some((a.x, a.y, size)),
                _ => None,
            });
            assert_eq!(site.collect::<Vec<_>>(), [now]);
        }

        // Company leaving part of the way through: on from where it is.
        w.set_scene(vec![wonder(5, 5)], &[], 10.0);
        w.set_scene(vec![company()], &[], 20.0);
        let turning = w.hexes[&(5, 5)].wonder_stands(20.0 + GLIDE * 0.5);
        w.set_scene(vec![wonder(5, 5)], &[], 20.0 + GLIDE * 0.5);
        let after = w.hexes[&(5, 5)].wonder_stands(20.0 + GLIDE * 0.5);
        assert_eq!(turning, after);

        // A still map goes straight there.
        w.set_scene(vec![company()], &[], 30.0);
        let still = Frame {
            still: true,
            delta: 0.0,
            ..close(30.0)
        };
        let there = painted(&mut w, still);
        assert!(near(there.1, end.1) && near(there.2, end.2));
    }

    #[test]
    fn bringing_another_camp_to_the_front_builds_nothing() {
        let mut w = world();
        let village = CampInput {
            size: CampSize::Village,
            rack: false,
        };
        let tents = CampInput {
            size: CampSize::Nomadic,
            rack: false,
        };
        let hex = |front: CampInput, behind| HexInput {
            col: 2,
            row: 2,
            seen: true,
            camp: Some(front.size),
            beside: vec![behind],
            ..HexInput::default()
        };
        w.set_scene(vec![hex(village, tents)], &[], 0.0);
        w.set_scene(vec![hex(tents, village)], &[], 50.0);
        assert!(w.hexes[&(2, 2)].prop_born.iter().all(|t| *t == ALWAYS));
    }

    #[test]
    fn a_map_opens_as_it_stands_and_new_things_come_up() {
        let mut w = world();
        w.set_scene(vec![berries(5, 5, 1.0)], &[], 10.0);
        let opened = w.frame(view(10.0)).1.len();
        assert!(opened > 0, "the opening frame is complete");
        w.set_scene(vec![berries(5, 5, 1.0), berries(8, 5, 1.0)], &[], 20.0);
        assert_eq!(w.frame(view(20.0)).1.len(), opened, "not up yet");
        assert!(w.frame(view(22.0)).1.len() > opened);
    }

    #[test]
    fn a_still_map_shows_everything_new_at_once() {
        let still = |hex_px| Frame {
            still: true,
            delta: 0.0,
            hex_px,
            ..view(10.0)
        };
        let after = vec![berries(5, 5, 1.0), berries(8, 5, 1.0), deer(7, 5)];
        let mut opened_so = world();
        opened_so.set_scene(after.clone(), &[], 10.0);
        let full = opened_so.frame(still(60.0)).1.len();
        let mut w = world();
        w.set_scene(vec![berries(5, 5, 1.0), deer(6, 5)], &[], 10.0);
        w.frame(still(10.0));
        w.set_scene(after, &[], 10.0);
        assert_eq!(w.frame(still(60.0)).1.len(), full);
        let faint = w.canvas.sprites.iter().filter(|i| i.color[3] < 0.9).count();
        assert_eq!(faint, 0, "nothing is left half faded in");
    }

    #[test]
    fn a_turn_that_only_thins_the_berries_replants_nothing() {
        let mut w = world();
        w.set_scene(vec![berries(5, 5, 1.0)], &[], 0.0);
        w.set_scene(vec![berries(5, 5, 0.9)], &[], 5.0);
        let p = &w.hexes[&(5, 5)];
        assert!(
            p.prop_born.iter().all(|b| *b < 0.0),
            "nothing came up again"
        );
    }

    #[test]
    fn a_herd_is_drawn_where_it_moved_to() {
        let mut w = world();
        w.set_scene(vec![deer(39, 5)], &[], 0.0);
        w.set_scene(vec![deer(0, 5)], &[], 5.0);
        assert_eq!(w.herds["deer-1"].at, (0, 5));
        let from = w.moved((39, 5), (0, 5)).expect("a step across the seam");
        assert!((from.0 + HEX_WIDTH).abs() < 1e-3 && from.1.abs() < 1e-3);
    }

    #[test]
    fn a_wrapped_map_draws_the_same_hex_on_both_sides_of_the_seam() {
        let mut w = world();
        w.set_scene(vec![berries(0, 5, 1.0)], &[], 0.0);
        let round = W as f32 * HEX_WIDTH;
        let seam = Frame {
            left: -5.0,
            right: round + 5.0,
            ..view(1.0)
        };
        let both = w.frame(seam).1.len();
        let one = w.frame(view(1.0)).1.len();
        assert_eq!(both, 2 * one);
    }

    #[test]
    fn remembered_ground_shows_its_wood_but_nobody_on_it() {
        let mut w = world();
        let felling = |seen| HexInput {
            col: 5,
            row: 5,
            seen,
            wood: Some(Deposit {
                capacity: 900.0,
                stock: 900.0,
                rung: WoodRung::Felling,
                workers: 4,
            }),
            ..Default::default()
        };
        w.set_scene(vec![felling(true)], &[], 0.0);
        let seen = w.frame(view(1.0)).1.len();
        w.set_scene(vec![felling(false)], &[], 2.0);
        let remembered = w.frame(view(3.0)).1.len();
        assert!(remembered > 0 && remembered < seen);
    }

    #[test]
    fn carriers_walk_from_far_fields_only() {
        let mut w = world();
        let camp = (10, 10);
        let far = Supply {
            site: (13, 10),
            camp,
        };
        let near = Supply {
            site: (11, 10),
            camp,
        };
        w.set_scene(Vec::new(), &[near], 0.0);
        assert!(w.camps.is_empty());
        w.set_scene(Vec::new(), &[near, far], 1.0);
        assert_eq!(w.camps.len(), 1);
        assert!(!w.frame(view(3.0)).1.is_empty());
    }

    #[test]
    fn carriers_walk_from_every_distance_within_reach() {
        const NEAREST: i32 = 2;
        const BEYOND: i32 = LANE_REACH + 3;
        // The second camp's sites lie across the map's seam.
        for camp in [(20, 12), (1, 12)] {
            let mut wrong = Vec::new();
            for row in camp.1 - BEYOND..=camp.1 + BEYOND {
                for col in camp.0 - BEYOND..=camp.0 + BEYOND {
                    let far = hex_distance((col, row), camp);
                    if far > BEYOND {
                        continue;
                    }
                    let mut w = world();
                    let site = (col.rem_euclid(W), row);
                    w.set_scene(Vec::new(), &[Supply { site, camp }], 0.0);
                    if w.camps.is_empty() == (NEAREST..=LANE_REACH).contains(&far) {
                        wrong.push((site, far));
                    }
                }
            }
            assert!(wrong.is_empty(), "camp {camp:?}: {wrong:?}");
        }
    }

    /// A busy screen at whole-map zoom has to fit a frame many times over.
    #[test]
    fn a_full_screen_is_cheap() {
        let mut w = world();
        let mut all = Vec::new();
        for row in 0..H {
            for col in 0..W {
                let mut h = berries(col, row, 0.8);
                h.herds = deer(col, row).herds;
                h.herds[0].id = format!("{col},{row}");
                all.push(h);
            }
        }
        w.set_scene(all, &[], 0.0);
        let f = Frame {
            right: W as f32 * HEX_WIDTH,
            bottom: H as f32 * ROW_STEP,
            ..view(1.0)
        };
        let floats = w.frame(f).1.len();
        assert_eq!(floats % INSTANCE_FLOATS, 0);
        assert!(floats / INSTANCE_FLOATS < 40_000);
    }

    fn envoy(id: i64, at: Hex) -> PartyRow {
        PartyRow {
            id,
            at,
            toward: Some((at.0 + 3, at.1)),
            workers: 1,
            color: [0.2, 0.6, 0.9],
            camp: false,
        }
    }

    #[test]
    fn a_party_is_drawn_on_dry_ground_with_or_without_anything_on_it() {
        let mut w = world();
        w.set_scene(vec![berries(10, 10, 0.5)], &[], 0.0);
        let drawn = w.set_parties(
            &[
                envoy(1, (10, 10)),
                envoy(2, (12, 10)),
                envoy(3, (10, H + 1)),
            ],
            0.0,
        );
        assert_eq!(
            drawn,
            vec![1, 2],
            "bare ground counts; off the map does not"
        );
    }

    #[test]
    fn a_party_is_people_only_from_the_zoom_the_icon_gives_way() {
        let mut w = world();
        w.set_scene(vec![berries(10, 10, 0.5)], &[], 0.0);
        w.set_parties(&[envoy(1, (10, 10))], 0.0);
        let at = |w: &mut World, px: f32, time: f32| {
            let mut f = view(time);
            f.hex_px = px;
            f.still = true;
            let people = w.frame(f).1.len();
            people
        };
        let near = at(&mut w, PARTY_FROM, 5.0);
        let far = at(&mut w, PARTY_FROM - 1.0, 5.0);
        assert!(near > far, "people at {PARTY_FROM}, none below");
    }
}
