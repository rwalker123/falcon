//! `LivingLandEngine` — the Godot face of [`crate::living_land`]. It turns the client's dictionaries
//! into facts and the engine's instances into packed arrays, and decides nothing.
//!
//! `forage_patches` and `deposits` are read straight from the decoded snapshot rows: there are
//! thousands of them, and rebuilding each in GDScript first cost more than composing the whole map.

use godot::prelude::*;

use crate::living_land::compose::{
    camp_places, CampSize, Keep, MarkKind, PlantRung, Sacred, StoneRung, Wonder, WoodRung,
    MOST_CAMPS,
};
use crate::living_land::draw::INSTANCE_FLOATS;
use crate::living_land::facts::{
    CampFact, Facts, Foreign, HerdFact, Job, Ladder, Patch, Sight, StoreFact, StoreKind, Work,
    Working, GRANARY_RUNG,
};
use crate::living_land::party::{PartyRow, IN_FRONT_OF_CAMP};
use crate::living_land::world::{Frame, World, PARTY_FROM};

const NO_OWNER: i32 = -1;
const MONUMENT_RUNG: &str = "belief:monument";
const RACK_RUNG: &str = "camp_stores:drying_rack";
/// Instance buffers grow in these steps, so a frame seldom resizes one.
const LEAST_INSTANCES: usize = 256;

/// A snapshot decoded from a JSON export spells its integers as floats, so either is a number.
fn number(d: &VarDictionary, key: &str) -> Option<f64> {
    let v = d.get(key)?;
    match v.get_type() {
        VariantType::INT => Some(v.to::<i64>() as f64),
        VariantType::FLOAT => Some(v.to::<f64>()),
        _ => None,
    }
}

fn int(d: &VarDictionary, key: &str) -> i32 {
    number(d, key).map_or(NO_OWNER, |v| v as i32)
}

fn float(d: &VarDictionary, key: &str) -> f32 {
    number(d, key).unwrap_or(0.0) as f32
}

fn text(d: &VarDictionary, key: &str) -> String {
    d.get(key)
        .and_then(|v| v.try_to::<GString>().ok())
        .map_or_else(String::new, |s| s.to_string())
}

fn flag(d: &VarDictionary, key: &str) -> bool {
    d.get(key)
        .and_then(|v| v.try_to::<bool>().ok())
        .unwrap_or(false)
}

fn owner(d: &VarDictionary) -> Option<i32> {
    let owned = d.get("has_owner").and_then(|v| v.try_to::<bool>().ok());
    (owned == Some(true)).then(|| int(d, "owner"))
}

fn rows(array: &VarArray) -> impl Iterator<Item = VarDictionary> + '_ {
    array
        .iter_shared()
        .filter_map(|v| v.try_to::<VarDictionary>().ok())
}

fn plant_rung(key: &str) -> PlantRung {
    match key {
        "plant:tended" => PlantRung::Tended,
        "plant:farm" => PlantRung::Farm,
        _ => PlantRung::Wild,
    }
}

fn keep(key: &str) -> Keep {
    match key {
        "animal:pastoral" => Keep::Tamed,
        "animal:pen" => Keep::Penned,
        _ => Keep::Wild,
    }
}

fn camp_size(stage: &str) -> CampSize {
    match stage {
        "camp" => CampSize::Camp,
        "village" => CampSize::Village,
        "town" => CampSize::Town,
        "city" => CampSize::City,
        _ => CampSize::Nomadic,
    }
}

fn ladder(material: &str, rung: &str) -> Option<Ladder> {
    match (material, rung) {
        ("wood", "forestry:felling") => Some(Ladder::Wood(WoodRung::Felling)),
        ("wood", "forestry:coppice") => Some(Ladder::Wood(WoodRung::Coppice)),
        ("wood", _) => Some(Ladder::Wood(WoodRung::Deadfall)),
        ("stone", "extraction:quarry") => Some(Ladder::Stone(StoneRung::Quarry)),
        ("stone", _) => Some(Ladder::Stone(StoneRung::Gathering)),
        _ => None,
    }
}

fn job(row: &VarDictionary) -> Option<Job> {
    let kind = text(row, "kind");
    match (kind.as_str(), text(row, "material").as_str()) {
        ("forage", _) => Some(Job::Gather(text(row, "species"))),
        ("hunt", _) => Some(Job::Hunt(text(row, "fauna_id"))),
        ("extract", "wood") => Some(Job::Wood),
        ("extract", "stone") => Some(Job::Stone),
        _ => None,
    }
}

/// The instances, padded with empty ones up to the next buffer size.
fn padded(floats: &[f32]) -> PackedFloat32Array {
    let count = (floats.len() / INSTANCE_FLOATS)
        .max(LEAST_INSTANCES)
        .next_power_of_two();
    let mut out = PackedFloat32Array::new();
    out.resize(count * INSTANCE_FLOATS);
    out.as_mut_slice()[..floats.len()].copy_from_slice(floats);
    out
}

#[derive(GodotClass)]
#[class(init, base=RefCounted)]
pub struct LivingLandEngine {
    facts: Facts,
    world: World,
    foreign: Vec<Foreign>,
    ground: PackedFloat32Array,
    figures: PackedFloat32Array,
    counts: Vector2i,
}

#[godot_api]
impl LivingLandEngine {
    /// Floats per instance in both buffers.
    #[constant]
    const INSTANCE_FLOATS: i64 = INSTANCE_FLOATS as i64;

    /// The hex radius in pixels from which a travelling party is people instead of an icon.
    #[func]
    fn party_from(&self) -> f32 {
        PARTY_FROM
    }

    /// Hex radii in front of its camp's centre that a party waits, which is where its pulse rings.
    #[func]
    fn party_front_of_camp(&self) -> f32 {
        IN_FRONT_OF_CAMP
    }

    /// Cell sizes and grids of the two textures, for the shaders.
    #[func]
    fn layout(&self) -> VarDictionary {
        let l = self.world.atlas().layout();
        let mut out = VarDictionary::new();
        for (key, value) in [
            ("width", l.width),
            ("height", l.height),
            ("cell", l.cell),
            ("cols", l.cols),
            ("walk_top", l.walk_top),
            ("walk_cell", l.walk_cell),
            ("walk_cols", l.walk_cols),
            ("wonder_top", l.wonder_top),
            ("wonder_cell", l.wonder_cell),
            ("wonder_cols", l.wonder_cols),
            ("patch_cols", l.patch_cols),
            ("patch_rows", l.patch_rows),
        ] {
            out.set(key, value as i64);
        }
        out
    }

    #[constant]
    const MOST_CAMPS: i32 = MOST_CAMPS as i32;

    /// Where the camps on a hex stand when this many bands share it, from its centre in hex radii, the
    /// one in front first.
    #[func]
    fn camp_places(&self, camps: i64) -> PackedVector2Array {
        let places = camp_places(camps.max(0) as usize).iter();
        places.map(|(x, y)| Vector2::new(*x, *y)).collect()
    }

    #[func]
    fn set_grid(&mut self, width: i32, height: i32, wraps: bool, terrain: PackedInt32Array) {
        self.facts.size = (width, height);
        self.facts.wraps = wraps;
        self.facts.terrain = terrain.to_vec();
        let water = self.facts.water();
        self.world.set_map(width, height, wraps, water);
    }

    /// One value per hex, against the two thresholds that make it remembered and seen. An empty raster
    /// hides nothing.
    #[func]
    fn set_sight(&mut self, raster: PackedFloat32Array, remembered: f32, seen: f32) {
        let sight = |v: &f32| match *v {
            v if v > seen => Sight::Seen,
            v if v > remembered => Sight::Remembered,
            _ => Sight::Unknown,
        };
        self.facts.sight = raster.as_slice().iter().map(sight).collect();
    }

    #[func]
    fn set_mist(&mut self, tint: Color) {
        self.world.set_mist([tint.r, tint.g, tint.b]);
    }

    #[func]
    fn set_player(&mut self, faction: i32) {
        self.facts.player = faction;
    }

    /// The snapshot's `forage_patches` rows.
    #[func]
    fn set_patches(&mut self, patches: VarArray) {
        self.facts.patches = rows(&patches)
            .map(|p| {
                let room = float(&p, "carrying_capacity");
                let grown = text(&p, "committed_species");
                let species = p
                    .get("composition")
                    .and_then(|v| v.try_to::<VarArray>().ok())
                    .map(|c| rows(&c).map(|s| text(&s, "species")).collect())
                    .unwrap_or_default();
                Patch {
                    at: (int(&p, "x"), int(&p, "y")),
                    species,
                    grown: (!grown.is_empty()).then_some(grown),
                    fill: if room > 0.0 {
                        (float(&p, "biomass") / room).clamp(0.0, 1.0)
                    } else {
                        0.0
                    },
                    rung: plant_rung(&text(&p, "current_rung")),
                    owner: owner(&p),
                }
            })
            .collect();
    }

    /// The hexes the client marks as gathering grounds.
    #[func]
    fn set_sites(&mut self, tiles: Array<Vector2i>) {
        self.facts.sites = tiles.iter_shared().map(|t| (t.x, t.y)).collect();
    }

    /// The snapshot's `deposits` rows. A material with no art here is left to the icons.
    #[func]
    fn set_deposits(&mut self, deposits: VarArray) {
        self.facts.workings = rows(&deposits)
            .filter_map(|d| {
                Some(Working {
                    at: (int(&d, "tile_x"), int(&d, "tile_y")),
                    capacity: float(&d, "capacity"),
                    stock: float(&d, "stock"),
                    ladder: ladder(&text(&d, "material"), &text(&d, "rung"))?,
                })
            })
            .collect();
    }

    /// The snapshot's `tile_improvements` rows. A finished monument or granary is drawn, and so is every store (pit, storehouse), finished or
    /// going up. **A going-up store is the viewer's own**: the destination is fogged in the snapshot for another people's.
    #[func]
    fn set_improvements(&mut self, improvements: VarArray) {
        let holding = |rung| {
            rows(&improvements)
                .filter(|i| text(i, "current_rung") == rung)
                .map(|i| (int(&i, "tile_x"), int(&i, "tile_y")))
                .collect()
        };
        self.facts.monuments = holding(MONUMENT_RUNG);
        self.facts.granaries = holding(GRANARY_RUNG);
        self.facts.stores = rows(&improvements)
            .filter_map(|i| {
                // A store that slipped below the rung it once held is falling in (`slipped`, which an empty one reads too): its meter reads above 0 but nothing is being raised,
                // unless a repair is queued on it. It keeps its finished picture.
                let queued = flag(&i, "is_queued");
                let falling = !queued && flag(&i, "slipped");
                let building = !falling && (queued || float(&i, "build_fraction") > 0.0);
                let branch = text(&i, "branch");
                let kind = StoreKind::of_row(
                    &branch,
                    &text(&i, "current_rung"),
                    &text(&i, "build_destination_rung"),
                    building,
                )
                .or_else(|| {
                    (falling && text(&i, "current_rung") != GRANARY_RUNG)
                        .then(|| StoreKind::of_falling(&branch))
                        .flatten()
                })?;
                let blocked = !text(&i, "build_blocked_reason").is_empty();
                Some(StoreFact {
                    at: (int(&i, "tile_x"), int(&i, "tile_y")),
                    kind,
                    progress: float(&i, "build_fraction").clamp(0.0, 1.0),
                    stalled: blocked || (flag(&i, "is_queued") && int(&i, "builders_staffed") == 0),
                })
            })
            .collect();
    }

    /// The hexes the player's bands hold sacred.
    #[func]
    fn set_sacred(&mut self, tiles: Array<Vector2i>) {
        self.facts.sacred = tiles.iter_shared().map(|t| (t.x, t.y)).collect();
    }

    /// The snapshot's `discovered_sites` rows for the player. One with no painting is left to its icon.
    #[func]
    fn set_wonders(&mut self, sites: VarArray) {
        self.facts.wonders = rows(&sites)
            .filter_map(|s| {
                let wonder = Wonder::of(&text(&s, "site_id"))?;
                Some(((int(&s, "x"), int(&s, "y")), wonder))
            })
            .collect();
    }

    /// Rows of the client's herds, each with its species key stamped on as `species_key`.
    #[func]
    fn set_herds(&mut self, herds: VarArray) {
        self.facts.herds = rows(&herds)
            .map(|h| {
                let body = float(&h, "body_mass");
                let keep = keep(&text(&h, "current_rung"));
                let at = (int(&h, "x"), int(&h, "y"));
                HerdFact {
                    id: text(&h, "id"),
                    species: text(&h, "species_key"),
                    at,
                    head: if body > 0.0 {
                        float(&h, "biomass") / body
                    } else {
                        0.0
                    },
                    keep,
                    owner: owner(&h),
                    pen: (keep == Keep::Penned).then(|| (at, int(&h, "pen_radius").max(0))),
                }
            })
            .collect();
    }

    /// `camps`: `{x, y, stage, improvements}`, the last its band's `band_improvements` rows; of the camps on
    /// one hex the first stands in front. `work`: labor
    /// rows with their camp's `camp_x` / `camp_y`, and a hunt's `target_x` / `target_y` moved to where the
    /// herd is now.
    #[func]
    fn set_people(&mut self, camps: VarArray, work: VarArray) {
        self.facts.camps = rows(&camps)
            .map(|c| CampFact {
                at: (int(&c, "x"), int(&c, "y")),
                size: camp_size(&text(&c, "stage")),
                rack: c
                    .get("improvements")
                    .and_then(|v| v.try_to::<VarArray>().ok())
                    .is_some_and(|held| rows(&held).any(|i| text(&i, "current_rung") == RACK_RUNG)),
            })
            .collect();
        self.facts.work = rows(&work)
            .filter_map(|w| {
                Some(Work {
                    at: (int(&w, "target_x"), int(&w, "target_y")),
                    job: job(&w)?,
                    workers: int(&w, "workers").max(0) as u32,
                    camp: (int(&w, "camp_x"), int(&w, "camp_y")),
                })
            })
            .collect();
    }

    /// The travelling parties, `{id, x, y, workers, color, camp}` and `tx`/`ty` while one is heading
    /// somewhere. Answers the ids drawn as people; the rest keep their icon.
    #[func]
    fn set_parties(&mut self, parties: VarArray, time: f32) -> PackedInt64Array {
        let rows: Vec<PartyRow> = rows(&parties)
            .map(|p| {
                let color = p
                    .get("color")
                    .and_then(|c| c.try_to::<Color>().ok())
                    .unwrap_or(Color::WHITE);
                let (tx, ty) = (int(&p, "tx"), int(&p, "ty"));
                PartyRow {
                    id: number(&p, "id").unwrap_or(0.0) as i64,
                    at: (int(&p, "x"), int(&p, "y")),
                    toward: (tx != NO_OWNER && ty != NO_OWNER).then_some((tx, ty)),
                    workers: int(&p, "workers").max(0) as u32,
                    color: [color.r, color.g, color.b],
                    camp: p.get("camp").and_then(|v| v.try_to::<bool>().ok()) == Some(true),
                }
            })
            .collect();
        let drawn = self.world.set_parties(&rows, time);
        PackedInt64Array::from(drawn.as_slice())
    }

    /// Forget what was standing, so the next picture opens as it is instead of coming up.
    #[func]
    fn forget(&mut self) {
        self.world.forget();
    }

    /// Take a new picture of the map from the facts set above.
    #[func]
    fn rebuild(&mut self, time: f32) {
        let picture = self.facts.picture();
        self.foreign = picture.foreign;
        self.world.set_scene(picture.hexes, &picture.supplies, time);
    }

    /// Every store on the ground, for the map's icons: `{tile, store, branch, going, progress, stalled}` (`store` is `pit`, `granary` or `storehouse`;
    /// `progress` runs 0..1 while one goes up).
    /// It is the same facts the land is drawn from, so an icon and a picture cannot disagree about what stands where.
    #[func]
    fn stores(&self) -> VarArray {
        let mut out = VarArray::new();
        for s in self.facts.standing_stores() {
            let mut d = VarDictionary::new();
            d.set("tile", Vector2i::new(s.at.0, s.at.1));
            d.set("store", s.store.id());
            d.set("branch", s.store.branch());
            d.set("going", s.going);
            d.set("progress", s.progress);
            d.set("stalled", s.stalled);
            out.push(&d.to_variant());
        }
        out
    }

    /// Every named thing drawn: `{kind, tile, at, minor, seen}` with `at` from the hex centre in hex
    /// radii, plus `herd` (its id), `species` (what leads the ground) or a wonder's `site_id`.
    #[func]
    fn marks(&self) -> VarArray {
        let mut out = VarArray::new();
        for (hex, marks) in self.world.all_marks() {
            for m in marks {
                let mut d = VarDictionary::new();
                d.set("tile", Vector2i::new(hex.col, hex.row));
                d.set("at", Vector2::new(m.x, m.y));
                d.set("minor", m.minor);
                d.set("seen", hex.seen);
                let kind = match m.kind {
                    MarkKind::Plants => {
                        let lead = hex.plants.as_ref().and_then(|p| p.species.first());
                        d.set("species", lead.map_or("", |s| s.as_str()));
                        "plants"
                    }
                    MarkKind::Wood => "wood",
                    MarkKind::Stone => "stone",
                    MarkKind::Sacred(Sacred::Offerings) => "sacred",
                    MarkKind::Sacred(Sacred::Monument) => "monument",
                    MarkKind::Store(store) => {
                        d.set("store", store.id());
                        d.set("branch", store.branch());
                        "store"
                    }
                    MarkKind::Wonder(wonder) => {
                        d.set("site_id", wonder.id());
                        "wonder"
                    }
                    MarkKind::Herd(i) => {
                        d.set("herd", hex.herds.get(i).map_or("", |h| h.id.as_str()));
                        "herd"
                    }
                };
                d.set("kind", kind);
                out.push(&d.to_variant());
            }
        }
        out
    }

    /// Land other peoples work: column, row, faction, three at a time.
    #[func]
    fn foreign_land(&self) -> PackedInt32Array {
        let flat = self.foreign.iter().flat_map(|((c, r), f)| [*c, *r, *f]);
        PackedInt32Array::from_iter(flat)
    }

    /// One byte per hex, set where the ground is covered and a road must be drawn over it.
    #[func]
    fn covered(&self) -> PackedByteArray {
        PackedByteArray::from(self.world.covered().as_slice())
    }

    /// Work out one frame. `view` is what is on screen, in hex radii from the first hex's centre.
    #[func]
    fn frame(&mut self, view: Rect2, hex_px: f32, time: f32, delta: f32, still: bool) {
        let end = view.position + view.size;
        let (ground, figures) = self.world.frame(Frame {
            left: view.position.x,
            right: end.x,
            top: view.position.y,
            bottom: end.y,
            hex_px,
            time,
            delta,
            still,
        });
        self.counts = Vector2i::new(
            (ground.len() / INSTANCE_FLOATS) as i32,
            (figures.len() / INSTANCE_FLOATS) as i32,
        );
        self.ground = padded(ground);
        self.figures = padded(figures);
    }

    #[func]
    fn ground_buffer(&self) -> PackedFloat32Array {
        self.ground.clone()
    }

    #[func]
    fn figure_buffer(&self) -> PackedFloat32Array {
        self.figures.clone()
    }

    /// How many of each buffer's instances are real: ground patches, then figures.
    #[func]
    fn counts(&self) -> Vector2i {
        self.counts
    }
}
