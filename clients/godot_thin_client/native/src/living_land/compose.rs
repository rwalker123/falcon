//! **One hex's numbers → its scenery.** A pure function: no hand-placed scenes, and no state.
//!
//! **THE COMPASS — position carries meaning and never changes.** Back left is wood, back right is
//! stone, the front is food plants, the middle is animals or the camp. A hex holding only one worked
//! thing gives it the whole hex; a hex holding several gives each its own quarter, because nothing on
//! a hex may hide another thing on it.
//!
//! Every section draws from its **own** random stream, so a change in one (a wood pile running down)
//! never reshuffles another.

use super::atlas::{Atlas, Loop, Still};
use super::motion::{hex_seed, name_seed, Rng};
use super::neighbour;
use super::wonders::{DEPTH, PEAK_SLIM};

/// The six edges, in the order [`neighbour`] walks them.
pub const SIDES: usize = 6;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    East,
    SouthEast,
    SouthWest,
    West,
    NorthWest,
    NorthEast,
}
const ALL_SIDES: [Side; SIDES] = [
    Side::East,
    Side::SouthEast,
    Side::SouthWest,
    Side::West,
    Side::NorthWest,
    Side::NorthEast,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd)]
pub enum PlantRung {
    Wild,
    Tended,
    Farm,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WoodRung {
    Deadfall,
    Felling,
    Coppice,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StoneRung {
    Gathering,
    Quarry,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Keep {
    Wild,
    Tamed,
    Penned,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd)]
pub enum CampSize {
    Nomadic,
    Camp,
    Village,
    Town,
    City,
}

/// A band camped on a hex beside another.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CampInput {
    pub size: CampSize,
    pub rack: bool,
}

/// What a people has left at the place it holds sacred.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sacred {
    /// A cairn with gifts at its foot.
    Offerings,
    /// A raised monument: the carved standing stone, which has its own gifts.
    Monument,
}

/// A natural landmark a people has found.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wonder {
    GreatPeak,
    VerdantBasin,
}

impl Wonder {
    /// The painted ones, by their id in the sim's `sites_config.json`. Any other keeps its icon.
    pub const PAINTED: [(&'static str, Wonder); 2] = [
        ("great_peak", Wonder::GreatPeak),
        ("verdant_basin", Wonder::VerdantBasin),
    ];

    pub fn of(site_id: &str) -> Option<Self> {
        let painted = Self::PAINTED.into_iter().find(|(id, _)| *id == site_id);
        painted.map(|(_, wonder)| wonder)
    }

    /// Its id, which is also its sprite's name.
    pub fn id(self) -> &'static str {
        let painted = Self::PAINTED.into_iter().find(|(_, w)| *w == self);
        painted.expect("every wonder is painted").0
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Plants {
    /// Species ids, the one being gathered or grown first.
    pub species: Vec<String>,
    /// Standing stock as a share of what the ground carries.
    pub fill: f32,
    pub rung: PlantRung,
    pub workers: u32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Deposit<R> {
    pub capacity: f32,
    pub stock: f32,
    pub rung: R,
    pub workers: u32,
}

impl<R> Deposit<R> {
    fn left(&self) -> f32 {
        if self.capacity > 0.0 {
            (self.stock / self.capacity).clamp(0.0, 1.0)
        } else {
            0.0
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HerdInput {
    pub id: String,
    /// The client's species key (`FoodIcons.species_key_for`).
    pub species: String,
    pub head: f32,
    pub keep: Keep,
    /// Hunters on a wild herd, keepers on a kept one.
    pub workers: u32,
}

/// One tile of a pen's footprint. A pen is fenced round the outside of the whole footprint.
#[derive(Clone, Debug, PartialEq)]
pub struct PenTile {
    /// One bit per [`Side`] that is the outside of the pen.
    pub fence: u8,
    /// Animals of the penned herd grazing on this tile, when it is not the herd's own: species, head.
    pub grazing: Option<(String, f32)>,
}

/// The openings a terrain has in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mouth {
    /// A karst cavern mouth: a low rise with a dark arch.
    Cave,
    /// A pit in the ground. Nobody and nothing stands on it.
    Sinkhole,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct HexInput {
    pub col: i32,
    pub row: i32,
    /// In sight now. Remembered ground is drawn in the mist's colour.
    pub seen: bool,
    /// Conifers instead of broadleaves.
    pub cold: bool,
    /// Plants here stand in water, so nothing is laid on the ground.
    pub water: bool,
    /// An opening in the ground: the hex shows it, unless a wonder stands there.
    pub mouth: Option<Mouth>,
    pub plants: Option<Plants>,
    pub wood: Option<Deposit<WoodRung>>,
    pub stone: Option<Deposit<StoneRung>>,
    pub herds: Vec<HerdInput>,
    pub pen: Option<PenTile>,
    pub camp: Option<CampSize>,
    /// The band camped here holds a drying rack.
    pub rack: bool,
    /// The other bands camped here, behind that one: at most [`MOST_CAMPS`] in all are drawn.
    pub beside: Vec<CampInput>,
    /// A granary is built here. It stays when the camp moves on.
    pub granary: bool,
    /// A granary is going up here, on bare ground or over a finished pit. The pit it replaces is not drawn.
    pub granary_going: bool,
    /// A storage pit is dug here, or being dug.
    pub pit: Option<Raised>,
    /// A storehouse stands here, or is going up. It is its own branch, so it can share the hex with a pit or granary.
    pub storehouse: Option<Raised>,
    pub sacred: Option<Sacred>,
    pub wonder: Option<Wonder>,
    /// By [`neighbour`]'s sides: known dry land, which a wonder's snow or flowers may spread onto.
    pub dry_sides: [bool; SIDES],
}

// ---- what comes out ----

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Decal {
    pub patch: u16,
    pub x: f32,
    pub y: f32,
    /// In hex diameters.
    pub size: f32,
    pub spin: f32,
    pub shade: f32,
    pub alpha: f32,
    /// A wonder's ground: it lies under every other patch on the map, its neighbours' too.
    pub under: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rank {
    /// Carries the hex's meaning: grows as you zoom out so it still reads.
    Hero,
    /// Larger than its hex already, so it grows less than the rest.
    Wonder,
    /// Fades out when the hex gets small.
    Minor,
    /// Part of a fence: never scales, or its lengths would come apart.
    Fence,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Prop {
    pub still: Still,
    pub x: f32,
    pub y: f32,
    pub size: f32,
    pub squeeze: (f32, f32),
    pub flip: bool,
    pub sways: bool,
    pub shade: f32,
    pub rank: Rank,
    pub seed: f32,
    /// Draw order offset from `y`.
    pub lift: f32,
    /// Rock and buildings: never moved out of anyone's way.
    pub fixed: bool,
    /// Stands for the thing a mark names, so it is never taken away.
    pub lead: bool,
    /// Sunk into the ground, so it casts no shadow.
    pub flat: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Act {
    /// Stoops or stands over one job, shifting a little.
    Work(Still),
    /// A spear: slightly larger, because a hunter stands alone.
    Hunt(Still),
    Chop(Loop),
    Dig(Loop),
    Fire,
    Smoke(f32),
    /// What moves about a wonder of this size, whose foot is here.
    Wonder(Wonder, f32),
}

impl Act {
    /// How much clear ground a person needs behind them, or nothing when this is not a person.
    fn needs_behind(self) -> Option<f32> {
        match self {
            Act::Hunt(_) => Some(HUNTER_BACK),
            Act::Work(_) | Act::Chop(_) | Act::Dig(_) => Some(0.0),
            Act::Fire | Act::Smoke(_) | Act::Wonder(..) => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Actor {
    pub act: Act,
    pub x: f32,
    pub y: f32,
    pub flip: bool,
    pub seed: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HerdSpec {
    pub id: String,
    pub beast: &'static Beast,
    pub x: f32,
    pub y: f32,
    pub count: usize,
    pub size: f32,
    /// Half width, then top and bottom, of the ground it stands about on.
    pub area: [f32; 3],
    /// Someone is working it, so it is livelier.
    pub busy: bool,
    pub seed: u32,
}

/// How far a store has come: finished, or only its frame.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Raised {
    Standing,
    Going,
}

/// The stores the land can draw, by what the player calls them. The pit and the granary are rungs of one branch
/// (food stores), the storehouse is the goods branch's.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Store {
    Pit,
    Granary,
    Storehouse,
}

impl Store {
    /// The ladder branch the store is a rung of: half of the key its icon takes no slot under.
    pub fn branch(self) -> &'static str {
        match self {
            Self::Pit | Self::Granary => "food_stores",
            Self::Storehouse => "goods_stores",
        }
    }

    /// The word the client calls it by in its keys.
    pub fn id(self) -> &'static str {
        match self {
            Self::Pit => "pit",
            Self::Granary => "granary",
            Self::Storehouse => "storehouse",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MarkKind {
    Plants,
    Wood,
    Stone,
    /// Index into the hex's herds.
    Herd(usize),
    Sacred(Sacred),
    Wonder(Wonder),
    /// A store drawn on the hex, standing or going up.
    Store(Store),
}

/// Where a name, or a warning, about one thing on the hex goes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Mark {
    pub kind: MarkKind,
    pub x: f32,
    pub y: f32,
    /// Only named close up: background trees and pebbles.
    pub minor: bool,
}

#[derive(Clone, Debug, Default)]
pub struct Scene {
    pub decals: Vec<Decal>,
    pub props: Vec<Prop>,
    pub actors: Vec<Actor>,
    /// Which props and actors are the stone and wood deposits' own, by index into the two lists.
    pub work_props: std::ops::Range<usize>,
    pub work_actors: std::ops::Range<usize>,
    pub herds: Vec<HerdSpec>,
    pub marks: Vec<Mark>,
}

// ---- the species tables ----

/// Which painted plant stands for each flora species.
const PLANTS: &[(&str, &str)] = &[
    ("wild_emmer", "emmer"),
    ("seed_grasses", "grass"),
    ("reed_and_root", "reeds"),
    ("cattail", "reeds"),
    ("wild_rice", "rice"),
    ("wild_tubers", "tuber"),
    ("berry_scrub", "berry"),
    ("hazel", "hazel"),
    ("wild_pulses", "pulses"),
    ("tobacco", "tobacco"),
    ("flax", "flax"),
    ("sunflower", "sunflower"),
    ("hay_grass", "hay"),
    ("shellfish_beds", "shells"),
    ("cave_fungi", "fungi"),
    ("desert_gourd", "gourd"),
    ("cotton", "cotton"),
    ("tea", "tea"),
    ("arctic_greens", "greens"),
    ("kelp", "kelp"),
    ("cloudberry", "cloudberry"),
    ("alpine_herbs", "herbs"),
    ("rock_tripe", "lichen"),
    ("date_palm", "palm"),
    ("grapevine", "grape"),
    ("wild_fig", "fig"),
    ("chestnut", "chestnut"),
    ("mesquite", "mesquite"),
    ("sea_kale", "seakale"),
    ("river_fish", "fish"),
    ("wild_orchard", "apple"),
    ("oak_mast", "oak"),
    ("pine_nut", "conifer"),
];
const TREES: &[&str] = &[
    "oak", "conifer", "apple", "chestnut", "fig", "palm", "mesquite",
];
const CEREALS: &[&str] = &["emmer", "grass", "rice"];
/// Painted with water or stone at their foot, so the wind must not move them.
const ROOTED: &[&str] = &["shells", "lichen", "fish"];
const HAY: &str = "hay";

pub fn plant_sprite(species: &str) -> Option<&'static str> {
    PLANTS.iter().find(|p| p.0 == species).map(|p| p.1)
}

pub fn is_tree(species: &str) -> bool {
    plant_sprite(species).is_some_and(|s| TREES.contains(&s))
}

/// How one animal looks and carries itself.
#[derive(Debug, PartialEq)]
pub struct Beast {
    pub key: &'static str,
    /// First is the lone male of a mixed flock, last is everyone else.
    pub sprites: &'static [&'static str],
    /// Longest side, in hex radii.
    pub size: f32,
    /// Loops of its walk per second.
    pub cadence: f32,
    /// Most drawn at once in the wild.
    pub most: usize,
    /// Least room between two of them.
    pub room: f32,
    /// Leaps in the water instead of walking the ground.
    pub swims: bool,
}

const fn beast(
    key: &'static str,
    sprites: &'static [&'static str],
    size: f32,
    cadence: f32,
    most: usize,
) -> Beast {
    const ROOM: f32 = 0.26;
    const SMALL_ROOM: f32 = 0.19;
    const SMALL: f32 = 0.25;
    Beast {
        key,
        sprites,
        size,
        cadence,
        most,
        room: if size < SMALL { SMALL_ROOM } else { ROOM },
        swims: false,
    }
}

static BEASTS: &[Beast] = &[
    beast("mammoth", &["mammoth"], 0.64, 0.6, 4),
    beast("aurochs", &["aurochs"], 0.46, 0.8, 7),
    beast("bison", &["aurochs"], 0.46, 0.8, 7),
    beast("buffalo", &["aurochs"], 0.46, 0.8, 7),
    beast("elk", &["elk"], 0.48, 0.85, 6),
    beast("horse", &["horse"], 0.44, 0.8, 7),
    beast("reindeer", &["reindeer"], 0.42, 0.9, 7),
    beast("caribou", &["reindeer"], 0.42, 0.9, 7),
    beast("deer", &["deer"], 0.42, 0.95, 7),
    beast("marsh grazer", &["marsh"], 0.4, 0.95, 7),
    beast("steppe runner", &["runner"], 0.37, 1.0, 7),
    beast("ibex", &["ibex"], 0.38, 0.95, 7),
    beast("goat", &["goat"], 0.36, 0.95, 7),
    beast("sheep", &["sheep"], 0.36, 0.95, 7),
    beast("gazelle", &["gazelle"], 0.36, 1.05, 7),
    beast("wolf", &["wolf"], 0.36, 1.0, 6),
    beast("seal", &["seal"], 0.36, 0.7, 6),
    beast("boar", &["boar"], 0.35, 0.95, 7),
    beast("fowl", &["cock", "hen"], 0.21, 1.6, 8),
    beast("grouse", &["grouse"], 0.2, 1.6, 8),
    beast("hare", &["hare"], 0.19, 1.3, 8),
    beast("rabbit", &["rabbit"], 0.18, 1.3, 8),
    Beast {
        swims: true,
        ..beast("catfish", &["fish"], 0.36, 1.0, 3)
    },
];

pub fn beast_for(species: &str) -> Option<&'static Beast> {
    BEASTS.iter().find(|b| b.key == species)
}

/// How many animals stand for a herd: more for a bigger herd, but by its logarithm, so a hundred head
/// reads as "many" without a hundred sprites.
fn drawn_head(head: f32) -> usize {
    const FIRST: f32 = 0.9;
    const PER_DOUBLING: f32 = 0.95;
    ((FIRST + PER_DOUBLING * (head.max(0.0) + 1.0).log2()).round() as usize).max(1)
}

/// Light, steady, full: a strength, never a head count.
fn crew(workers: u32) -> usize {
    match workers {
        0 => 0,
        1..=2 => 1,
        3..=5 => 2,
        _ => 3,
    }
}

// ---- layout tables: (x, y) or (x, y, size) in hex radii ----

/// Deposits smaller than these are not worth a tree or a stone on the map.
const LEAST_WOOD: f32 = 90.0;
const LEAST_STONE: f32 = 100.0;
/// Capacity at which the drawn rock steps up from pebbles to boulders to a knoll to a big knoll.
const STONE_TIERS: [f32; 3] = [500.0, 1200.0, 2000.0];
/// From here up the ground itself is rock, so every hex of it has as much. Drawing that on each one would
/// only say it again: untouched, one hex in `OUTCROP_EVERY` shows a low outcrop and the rest are bare.
const ROCKY: f32 = STONE_TIERS[1];
const OUTCROP_EVERY: usize = 5;
const OUTCROP_SIZE: f32 = 0.34;
const OUTCROPS: &[&str] = &["outcrop", "slabs", "pebbles"];
/// The stone's corner of a hex someone else has.
const STONE_CORNER: (f32, f32) = (0.62, -0.42);
/// How far in front of a wonder's foot the stone lies, and how far across when nothing else shares it.
const PAST_FOOT: f32 = 0.06;
const STONE_BY_WONDER_ALONE: f32 = 0.5;
const STONE_SIZE: [f32; 4] = [0.36, 0.5, 0.72, 0.98];
const STONE_Y: [f32; 4] = [-0.2, -0.18, -0.08, 0.0];
const STONE_MARK: [f32; 4] = [0.36, 0.5, 0.56, 0.74];
const STONE_ART: [&[&str]; 4] = [
    &["outcrop", "pebbles", "slabs"],
    &["boulders", "mossrock", "slabs", "ridge"],
    &["knoll"],
    &["knoll"],
];
/// The two paintings of a cave mouth, and the one of a sinkhole.
const CAVES: [&str; 2] = ["cave", "cave2"];
const SINKHOLE: &str = "sinkhole";
const MOUTHS: [&str; 3] = [CAVES[0], CAVES[1], SINKHOLE];
/// An opening as (x, y, size). With the hex to itself it is the subject, and stands near the middle.
const CAVE_ALONE: Spot = (0.0, 0.32, 1.12);
const PIT_ALONE: Spot = (0.0, 0.3, 0.95);
/// In company it stands at the back. A cave: right of the big building and of wood's left side, left of a crew's digging,
/// in the middle where both take a side. Among bands that share the hex it stands over their stores' spots.
const CAVE_BACK_RIGHT: Spot = (0.52, -0.42, 0.6);
const CAVE_BACK_LEFT: Spot = (-0.42, -0.38, 0.6);
const CAVE_BACK_MIDDLE: Spot = (0.0, -0.48, 0.6);
const CAVE_AMONG_THREE: Spot = (-0.32, -0.46, 0.6);
/// A sinkhole takes a back corner the same way, and is smaller.
const PIT_BACK_RIGHT: Spot = (0.52, -0.42, 0.5);
const PIT_BACK_LEFT: Spot = (-0.52, -0.42, 0.5);
const PIT_BACK_MIDDLE: Spot = (0.0, -0.52, 0.5);
/// How much ground round an opening nothing is planted on, as a share of its size.
const MOUTH_CLEAR: f32 = 0.5;
/// What counts as standing on a pit: how much of a thing's painted width is its footing, how deep a footing is, and how
/// far to either side of a person's middle their feet are.
const FOOTING: f32 = 0.3;
const FOOT_DEPTH: f32 = 0.04;
const FEET_REACH: f32 = 0.09;
/// How many steps of [`ASIDE`] each way something standing on a pit looks for other ground.
const OFF_PIT_STEPS: i32 = 20;
/// Capacity at which wood is a pair of trees, and at which it fills the hex.
const COPSE: f32 = 180.0;
const FOREST: f32 = 400.0;
const NAMED_WOOD: f32 = 600.0;
const FOREST_SPOTS: [(f32, f32); 5] = [
    (-0.46, -0.34),
    (0.02, -0.42),
    (0.46, -0.26),
    (-0.58, 0.1),
    (-0.12, -0.04),
];
const BROADLEAF: &[&str] = &["oak", "trees", "birch", "gnarled", "saplings"];
const CONIFER: &[&str] = &["conifer", "conifers", "conifer"];
const COPPICE_SPOTS: [(f32, f32); 7] = [
    (-0.5, -0.3),
    (-0.14, -0.38),
    (0.24, -0.32),
    (0.58, -0.18),
    (-0.62, 0.08),
    (-0.22, -0.02),
    (0.44, 0.14),
];
const COPPICE_CORNER: [(f32, f32); 3] = [(-0.68, -0.24), (-0.42, -0.42), (-0.36, -0.12)];
/// Stands of wild plants. Which one a hex gets is seeded, so no two neighbours look stamped.
const STANDS: [[(f32, f32); 7]; 5] = [
    [
        (0.02, 0.34),
        (-0.36, 0.4),
        (0.36, 0.44),
        (-0.16, 0.62),
        (0.2, 0.64),
        (-0.54, 0.16),
        (0.54, 0.18),
    ],
    [
        (-0.3, 0.3),
        (-0.52, 0.44),
        (-0.08, 0.44),
        (-0.34, 0.6),
        (0.14, 0.62),
        (0.42, 0.5),
        (-0.6, 0.12),
    ],
    [
        (0.28, 0.28),
        (0.52, 0.42),
        (0.04, 0.42),
        (0.3, 0.58),
        (-0.2, 0.6),
        (-0.48, 0.44),
        (0.62, 0.14),
    ],
    [
        (-0.06, 0.54),
        (0.22, 0.42),
        (-0.34, 0.46),
        (0.46, 0.24),
        (-0.56, 0.22),
        (0.12, 0.22),
        (-0.2, 0.26),
    ],
    [
        (-0.44, 0.34),
        (0.42, 0.3),
        (-0.22, 0.54),
        (0.24, 0.52),
        (-0.62, 0.14),
        (0.6, 0.1),
        (0.0, 0.66),
    ],
];
/// The stand squeezed along the front edge, when a camp has the middle.
const DOORSTEP: [(f32, f32); 4] = [(-0.34, 0.7), (0.34, 0.7), (0.0, 0.84), (0.64, 0.46)];
const GARDEN_ROWS: [(f32, f32); 8] = [
    (-0.46, 0.02),
    (-0.14, -0.08),
    (0.2, -0.02),
    (0.5, 0.06),
    (-0.5, 0.36),
    (-0.16, 0.32),
    (0.18, 0.38),
    (0.46, 0.34),
];
const GARDEN_FRONT: [(f32, f32); 5] = [
    (-0.44, 0.34),
    (-0.14, 0.42),
    (0.18, 0.4),
    (0.46, 0.32),
    (0.02, 0.62),
];
const HAY_ROWS: [(f32, f32); 6] = [
    (-0.5, -0.06),
    (-0.18, -0.16),
    (0.16, -0.1),
    (0.5, -0.02),
    (-0.56, 0.26),
    (-0.24, 0.2),
];

type Placed = (&'static str, f32, f32, f32);
const NOMADS: &[Placed] = &[("tent", -0.34, -0.02, 0.5), ("tent", 0.36, -0.04, 0.46)];
const CAMP: &[Placed] = &[
    ("hut", -0.32, 0.0, 0.56),
    ("hut", 0.32, -0.06, 0.52),
    ("tent", 0.5, 0.34, 0.42),
    ("tent", -0.52, 0.38, 0.4),
];
/// A village, a town and a city share one pattern: the big building at the back left, a small house at the front
/// of either side, and the back right corner open, so the stone's outcrop and whoever digs it stand in plain sight.
/// What a settlement grows into is the style and size of the buildings, not how many there are.
const VILLAGE: &[Placed] = &[
    ("longhouse", -0.14, -0.12, 0.7),
    ("hut", -0.52, 0.32, 0.5),
    ("hut", 0.52, 0.32, 0.5),
];
const TOWN: &[Placed] = &[
    ("townhouse", -0.16, -0.1, 0.7),
    ("house", -0.52, 0.32, 0.5),
    ("house", 0.52, 0.32, 0.5),
];
/// The hall is the biggest building on any camp: about a third larger than the townhouse looks.
const CITY: &[Placed] = &[
    ("cityhall", -0.05, -0.06, 0.9),
    ("cityhouse", -0.54, 0.34, 0.55),
    ("cityhouse2", 0.62, 0.34, 0.55),
];
/// The big building of each camp size, which a store never takes the place of.
const LARGE: [&str; 3] = ["longhouse", "townhouse", "cityhall"];
/// Where a building's smoke leaves it, read off its painting: how far right of its middle (a share of its painted
/// width), how far up from its foot (a share of its painted height), and the size of the plume. The foot stands 0.95
/// down the picture. A village has no fire pit and the longhouse's roof opening is its hearth; a city's houses have
/// chimneys (the hall has none). The townhouse has a stone chimney near the right end of its ridge.
const CHIMNEYS: [(&str, f32, f32, f32); 4] = [
    ("longhouse", 0.21, 0.61, 0.72),
    ("townhouse", 0.23, 0.9, 0.72),
    ("cityhouse", -0.23, 0.885, 0.73),
    ("cityhouse2", 0.2, 0.89, 0.73),
];

/// The smoke of a building drawn at `(x, y)` (its foot) and `size`, when it has a chimney: the plume is a share of the
/// building's size, so a house among other camps smokes in proportion.
fn chimney_smoke(b: &mut Builder, name: &str, x: f32, y: f32, size: f32) {
    if let Some((_, across, up, plume)) = CHIMNEYS.iter().find(|c| c.0 == name) {
        let still = b.atlas.still(name);
        let (sx, sy) = (x + size * still.w * across, y - size * still.h * up);
        b.act(Act::Smoke(size * plume), sx, sy, false);
    }
}

/// Camps drawn on one hex. Each is a few of its houses round a fire, because the hex has room for one
/// whole camp only.
pub const MOST_CAMPS: usize = 3;
/// Where each camp's fire is when bands share a hex, the one in front first. They step back across the
/// hex, so the front one has its name at its foot and the others over their roofs, clear of each other.
const TWO_CAMPS: [(f32, f32); 2] = [(0.3, 0.44), (-0.32, -0.04)];
const THREE_CAMPS: [(f32, f32); MOST_CAMPS] = [(0.08, 0.52), (-0.46, 0.14), (0.42, -0.16)];
/// Where people work the plants on a hex that bands share.
const BESIDE_THE_FRONT_CAMP: [(f32, f32); 2] = [(-0.46, 0.58), (-0.24, 0.76)];
/// A camp among others, measured from its fire.
const FEW_TENTS: &[Placed] = &[("tent", -0.2, -0.05, 0.44), ("tent", 0.21, -0.08, 0.4)];
const FEW_HUTS: &[Placed] = &[("hut", -0.18, -0.07, 0.48), ("tent", 0.22, -0.05, 0.38)];
const FEW_LONGHOUSES: &[Placed] = &[("longhouse", 0.05, -0.12, 0.6), ("hut", -0.26, -0.02, 0.4)];
const FEW_HOUSES: &[Placed] = &[
    ("townhouse", 0.02, -0.14, 0.495),
    ("house", -0.27, -0.03, 0.4),
    ("house", 0.29, -0.04, 0.4),
];
const FEW_CITY: &[Placed] = &[
    ("cityhall", 0.02, -0.08, 0.6),
    ("cityhouse", -0.3, -0.02, 0.36),
    ("cityhouse2", 0.3, -0.03, 0.36),
];
const RACK_AMONG_FEW: (f32, f32, f32) = (0.02, -0.17, 0.3);

/// Where the camps on a hex stand, the one in front first. A camp alone is in the middle.
pub fn camp_places(camps: usize) -> &'static [(f32, f32)] {
    match camps {
        0 | 1 => &[(0.0, 0.0)],
        2 => &TWO_CAMPS,
        _ => &THREE_CAMPS,
    }
}

/// Where a band's rack and a granary stand, and how big they are, by who lives there. They are drawn
/// only once built, so every spot is clear of the [`YARD`]: a store never makes way for animals.
const RACK_AMONG_TENTS: (f32, f32, f32) = (0.02, -0.3, 0.38);
const RACK_AMONG_HOUSES: (f32, f32, f32) = (-0.22, 0.12, 0.34);
/// Where each store stands, and how big, as (x, y, size) with the foot at (x, y). A store with the hex to itself is
/// its subject, so it stands near the middle and large; two stores share the middle side by side. Among buildings it
/// is small and goes where no building, name or food dot covers more than a quarter of it (see the test). The pit is
/// flat and the granary tall, so they do not share spots.
type Spot = (f32, f32, f32);
/// By [`Store`]: pit, granary, storehouse.
type Spots = [Spot; 3];
const ALONE: Spots = [(0.0, 0.34, 0.75), (0.0, 0.4, 0.85), (0.0, 0.38, 0.85)];
const ALONE_IN_PAIR: Spots = [(-0.38, 0.32, 0.65), (-0.38, 0.36, 0.65), (0.38, 0.32, 0.65)];
/// On a hex that something else works or keeps: behind the animals and the hunters, in the back of the hex.
const ALONE_AMONG_WORK: Spots = [(-0.12, -0.4, 0.5), (-0.12, -0.4, 0.5), (0.34, -0.34, 0.5)];
/// In front of a wandering band's tents: it has only two, so a store never takes a tent's place.
const AMONG_NOMADS: Spots = [(-0.56, 0.4, 0.45), (-0.56, 0.4, 0.45), (0.56, 0.4, 0.45)];
const AMONG_TENTS: Spots = [(-0.56, 0.36, 0.45), (-0.56, 0.04, 0.45), (0.56, 0.04, 0.45)];
const AMONG_BIG_BUILDINGS: Spots = [
    (-0.68, -0.12, 0.42),
    (-0.68, -0.12, 0.42),
    (0.64, -0.3, 0.42),
];
/// In front of an opening that has nothing else to share the hex with.
const BEFORE_A_MOUTH: Spots = [(0.0, 0.62, 0.6), (0.0, 0.66, 0.66), (0.0, 0.64, 0.66)];
const BEFORE_A_MOUTH_IN_PAIR: Spots = [(-0.36, 0.6, 0.52), (-0.36, 0.62, 0.55), (0.36, 0.62, 0.55)];
const AMONG_TWO_CAMPS: Spots = [(-0.56, 0.34, 0.4), (-0.56, 0.34, 0.4), (0.42, -0.22, 0.4)];
/// Two camps round an opening, which takes the back right that the storehouse has elsewhere.
const AMONG_TWO_CAMPS_BY_A_MOUTH: Spots =
    [(-0.56, 0.34, 0.4), (-0.56, 0.34, 0.4), (0.66, -0.07, 0.34)];
const AMONG_THREE_CAMPS: Spots = [(-0.64, 0.48, 0.4), (-0.6, 0.52, 0.4), (0.64, 0.2, 0.4)];

/// How near a store's foot a house's foot may stand before the house gives way to it.
const STORE_TAKES_HOUSE: f32 = 0.28;

/// Where each store on this hex stands.
/// Spots chosen for this hex's stores, where the table's would stand behind a deposit's rock or trees.
#[derive(Clone, Copy, Debug, Default)]
struct Placement {
    food: Option<Spot>,
    storehouse: Option<Spot>,
    /// Settled here because a store's choice is made on the hex composed without its stores, which the opening
    /// counts as company.
    mouth: Option<(Mouth, Spot)>,
}

fn spot_of(h: &HexInput, placed: &Placement, store: Store) -> Spot {
    let chosen = match store {
        Store::Storehouse => placed.storehouse,
        Store::Pit | Store::Granary => placed.food,
    };
    chosen.unwrap_or_else(|| store_spot(h, store))
}

/// Where the band name pill and the food dot hang off a camp's token, in hex radii, at the zoom the pill first appears
/// at a legible size. The pill is a fixed number of screen pixels, so a nearer zoom gives it less of the hex.
const PILL_REF_RADIUS_PX: f32 = 40.0;
const PILL_WIDTH_PX: f32 = 70.0;
const PILL_HEIGHT_PX: f32 = 20.0;
const PILL_GAP_PX: f32 = 3.0;
const TOKEN_RADIUS: f32 = 0.34;
const DOT_AT: (f32, f32, f32) = (0.3, -0.3, 0.1);
/// The flame stands this tall and wide over the fire's foot, with a little ground of soot below it.
const FIRE_HALF: f32 = 0.1;
const FIRE_HEIGHT: f32 = 0.25;
const FIRE_SOOT: f32 = 0.03;

fn fire_at(x: f32, y: f32) -> Area {
    (x - FIRE_HALF, y - FIRE_HEIGHT, x + FIRE_HALF, y + FIRE_SOOT)
}

fn dot_over(cx: f32, cy: f32) -> Area {
    let (dx, dy, r) = DOT_AT;
    (cx + dx - r, cy + dy - r, cx + dx + r, cy + dy + r)
}

fn pill_under(cx: f32, cy: f32) -> Area {
    let top = cy + TOKEN_RADIUS + PILL_GAP_PX / PILL_REF_RADIUS_PX;
    let half = PILL_WIDTH_PX / PILL_REF_RADIUS_PX / 2.0;
    (
        cx - half,
        top,
        cx + half,
        top + PILL_HEIGHT_PX / PILL_REF_RADIUS_PX,
    )
}

/// The small houses a store may take the place of. The big building of a camp ([`LARGE`]) never gives way.
const HOUSES: [&str; 5] = ["tent", "hut", "house", "cityhouse", "cityhouse2"];

/// Where a store may stand on a hex with a deposit, besides the table's spot: back left, back right,
/// back middle, front left, front right, front middle, then the front edge and the two sides.
/// The sizes tried, the largest first: a smaller store fits where a big one is covered.
const WORK_STORE_SIZES: [f32; 3] = [0.5, 0.42, 0.34];
const WORK_STORE_CANDIDATES: [(f32, f32); 11] = [
    (-0.5, -0.35),
    (0.5, -0.35),
    (0.0, -0.45),
    (-0.5, 0.4),
    (0.5, 0.4),
    (0.0, 0.5),
    (-0.35, 0.76),
    (0.35, 0.76),
    (0.0, 0.86),
    (-0.7, 0.25),
    (0.7, 0.25),
];
/// How much of a store's picture a deposit may hide when the spot is chosen, a little under the quarter the test allows so the
/// rock that moves with how much is left never tips it over.
const WORK_STORE_HIDDEN_AT_MOST: f32 = 0.1;
/// What hiding somebody at work costs a spot, in shares of a picture hidden: more than a whole one, so a spot that hides no one wins.
const WORK_STORE_HIDING_COST: f32 = 10.0;
/// Hands put on each deposit when the spot is chosen: the crew every working spot is drawn for.
const WORK_STORE_CREW: u32 = 6;

/// A deposit untouched, with this many hands on it.
fn untouched<R: Copy>(d: &Deposit<R>, workers: u32) -> Deposit<R> {
    Deposit {
        workers,
        stock: d.capacity,
        ..*d
    }
}

/// Where the stores stand on a hex with stone or wood drawn on it: the first spot where the deposit's rock, trees
/// and logs (every one of them, as if fully worked and untouched, so the spot never moves with the crew or what is left) cover
/// no more than a fifth of the picture and hide nobody working, else the one covered least.
fn place_stores(h: &HexInput, atlas: &Atlas) -> Placement {
    let wanted = food_store(h).is_some() || h.storehouse.is_some();
    let mouth = mouth_spot(h);
    let mut out = Placement {
        mouth,
        ..Placement::default()
    };
    if !wanted || (h.stone.is_none() && h.wood.is_none() && mouth.is_none()) {
        return out;
    }
    // Once with nobody on it, which keeps every tree (a crew's ground is cleared of whatever hides them), and once with a full crew,
    // for where the people stand.
    let dry = |workers: u32| {
        let h = HexInput {
            stone: h.stone.as_ref().map(|d| untouched(d, workers)),
            wood: h.wood.as_ref().map(|d| untouched(d, workers)),
            granary: false,
            granary_going: false,
            pit: None,
            storehouse: None,
            ..h.clone()
        };
        let placed = Placement {
            mouth,
            ..Placement::default()
        };
        compose_placed(&h, atlas, &placed)
    };
    let (idle, crewed) = (dry(0), dry(WORK_STORE_CREW));
    let houses = HOUSES.map(|n| atlas.still(n));
    let openings = MOUTHS.map(|n| atlas.still(n));
    let pit_still = atlas.still(SINKHOLE);
    let mut pit: Option<Area> = None;
    // What a deposit covers, what else is built there (a house gives way to a store that stands on it), and where the camps' names
    // and food dots hang.
    let mut deposit: Vec<Area> = Vec::new();
    let mut built: Vec<(Area, Option<(f32, f32)>)> = Vec::new();
    for scene in [&idle, &crewed] {
        for (i, p) in scene.props.iter().enumerate() {
            if p.still == pit_still {
                pit = Some(painted(p));
            }
            // An opening counts as a deposit does: no store stands behind it.
            if scene.work_props.contains(&i) || openings.contains(&p.still) {
                deposit.push(painted(p));
            } else if p.fixed {
                built.push((painted(p), houses.contains(&p.still).then_some((p.x, p.y))));
            }
        }
    }
    let mut marks: Vec<Area> = idle
        .actors
        .iter()
        .filter(|a| matches!(a.act, Act::Fire))
        .map(|a| fire_at(a.x, a.y))
        .collect();
    if h.camp.is_some() {
        for (cx, cy) in camp_places(1 + h.beside.len()) {
            marks.extend([pill_under(*cx, *cy), dot_over(*cx, *cy)]);
        }
    }
    let people: Vec<(Actor, f32)> = crewed
        .actors
        .iter()
        .filter_map(|a| Some((*a, a.act.needs_behind()?)))
        .collect();
    // The stores already stood, which later ones keep clear of.
    let mut stood: Vec<Area> = Vec::new();
    let mut stand = |still: &str, table: Spot| -> Spot {
        let still = atlas.still(still);
        let mut best: Option<(f32, Spot)> = None;
        let candidates = std::iter::once(table).chain(WORK_STORE_SIZES.iter().flat_map(|size| {
            WORK_STORE_CANDIDATES
                .iter()
                .map(move |(x, y)| (*x, *y, *size))
        }));
        for (x, y, size) in candidates {
            let me = Prop {
                still,
                x,
                y,
                size,
                squeeze: (1.0, 1.0),
                flip: false,
                sways: false,
                shade: 1.0,
                rank: Rank::Hero,
                seed: 0.0,
                lift: 0.0,
                fixed: true,
                lead: false,
                flat: false,
            };
            let on_pit = pit.is_some_and(|p| prop_stands_on(p, &me));
            let mut seen: Vec<Area> = deposit.clone();
            seen.extend(&stood);
            // Where a camp's table put the store, only a deposit moves it: the houses, names and dots are what the table was tuned to.
            let table_spot = (x, y, size) == table;
            if !table_spot || h.camp.is_none() {
                seen.extend(built.iter().filter_map(|(area, house)| match house {
                    Some((hx, hy)) if (hx - x).hypot(hy - y) < STORE_TAKES_HOUSE => None,
                    _ => Some(*area),
                }));
            }
            if !table_spot {
                seen.extend(&marks);
            }
            let hidden = covered(painted(&me), &seen);
            let in_the_way = people.iter().any(|(a, back)| hides(&me, (a.x, a.y), *back));
            if hidden <= WORK_STORE_HIDDEN_AT_MOST && !in_the_way && !on_pit {
                stood.push(painted(&me));
                return (x, y, size);
            }
            let cost = hidden
                + if in_the_way || on_pit {
                    WORK_STORE_HIDING_COST
                } else {
                    0.0
                };
            if best.is_none_or(|(c, _)| cost < c) {
                best = Some((cost, (x, y, size)));
            }
        }
        let (_, spot) = best.expect("there is always the table's spot");
        let me = (
            spot.0 - spot.2 * still.w / 2.0,
            spot.1 - spot.2 * still.h,
            spot.0 + spot.2 * still.w / 2.0,
            spot.1,
        );
        stood.push(me);
        spot
    };
    if let Some((still, kind)) = food_store(h) {
        out.food = Some(stand(still, store_spot(h, kind)));
    }
    if let Some(raised) = h.storehouse {
        let still = match raised {
            Raised::Standing => "storehouse",
            Raised::Going => "storehouse_frame",
        };
        out.storehouse = Some(stand(still, store_spot(h, Store::Storehouse)));
    }
    out
}

/// A box on the hex in hex radii: left, top, right, bottom (y grows towards the viewer).
type Area = (f32, f32, f32, f32);

/// The painted box of a prop: its width and height are shares of its size, and (x, y) is its foot.
fn painted(p: &Prop) -> Area {
    (
        p.x - p.size * p.still.w / 2.0,
        p.y - p.size * p.still.h,
        p.x + p.size * p.still.w / 2.0,
        p.y,
    )
}

/// Samples along each side of a painted box when its covered share is measured.
const COVER_SAMPLES: usize = 16;

/// The share of a painted box that is covered by anything in `covers`, where covers overlapping each other count once.
fn covered(me: Area, covers: &[Area]) -> f32 {
    let mut under = 0;
    for i in 0..COVER_SAMPLES {
        for j in 0..COVER_SAMPLES {
            let x = me.0 + (me.2 - me.0) * (i as f32 + 0.5) / COVER_SAMPLES as f32;
            let y = me.1 + (me.3 - me.1) * (j as f32 + 0.5) / COVER_SAMPLES as f32;
            if covers
                .iter()
                .any(|c| x >= c.0 && x <= c.2 && y >= c.1 && y <= c.3)
            {
                under += 1;
            }
        }
    }
    under as f32 / (COVER_SAMPLES * COVER_SAMPLES) as f32
}

fn store_plots(h: &HexInput, placed: &Placement) -> Vec<Spot> {
    let mut out = Vec::new();
    if let Some((_, kind)) = food_store(h) {
        out.push(spot_of(h, placed, kind));
    }
    if h.storehouse.is_some() {
        out.push(spot_of(h, placed, Store::Storehouse));
    }
    out
}

/// No camp, sacred place, wonder, pen, herd, plant or deposit shares the hex, so a store is what it shows.
fn has_the_hex_to_itself(h: &HexInput) -> bool {
    Company::of(h).alone() && h.wood.is_none() && h.stone.is_none()
}

fn store_spot(h: &HexInput, store: Store) -> Spot {
    let paired = h.storehouse.is_some() && food_store(h).is_some();
    let table = match (h.camp, h.beside.len()) {
        (None, _) if opening(h).is_some() && !has_company_whoever_digs(h) => {
            if paired {
                BEFORE_A_MOUTH_IN_PAIR
            } else {
                BEFORE_A_MOUTH
            }
        }
        (None, _) if !has_the_hex_to_itself(h) => ALONE_AMONG_WORK,
        (None, _) if paired => ALONE_IN_PAIR,
        (None, _) => ALONE,
        (Some(_), 1) if opening(h).is_some() => AMONG_TWO_CAMPS_BY_A_MOUTH,
        (Some(_), 1) => AMONG_TWO_CAMPS,
        (Some(_), n) if n > 1 => AMONG_THREE_CAMPS,
        (Some(CampSize::Nomadic), _) => AMONG_NOMADS,
        (Some(CampSize::Camp), _) => AMONG_TENTS,
        (Some(CampSize::Village | CampSize::Town | CampSize::City), _) => AMONG_BIG_BUILDINGS,
    };
    table[match store {
        Store::Pit => 0,
        Store::Granary => 1,
        Store::Storehouse => 2,
    }]
}

/// The opening this hex shows: a wonder takes its place.
fn opening(h: &HexInput) -> Option<Mouth> {
    h.mouth.filter(|_| h.wonder.is_none())
}

/// Whether anything but a store is drawn on a hex beside its opening. On a cavern an untouched deposit of stone is
/// not: the cave is the rock. By a sinkhole it is, where it would be drawn on any other ground.
fn has_company_for_a_mouth(h: &HexInput) -> bool {
    h.camp.is_some()
        || h.pen.is_some()
        || h.sacred.is_some()
        || h.plants.is_some()
        || animals_here(h) > 0
        || draws_wood(h)
        || h.stone.is_some_and(|s| {
            let dug = s.workers > 0 && s.capacity >= LEAST_STONE;
            // Rocky ground is left bare but for one hex in a few, whose small outcrop moves aside for a pit.
            let boulders =
                h.mouth == Some(Mouth::Sinkhole) && (LEAST_STONE..ROCKY).contains(&s.capacity);
            s.rung == StoneRung::Quarry || dug || boulders
        })
}

/// The same, judged with nobody on the stone, so a store's spot never moves with the crew.
fn has_company_whoever_digs(h: &HexInput) -> bool {
    let mut idle = h.clone();
    if let Some(stone) = &mut idle.stone {
        stone.workers = 0;
    }
    has_company_for_a_mouth(&idle)
}

fn draws_wood(h: &HexInput) -> bool {
    h.wood
        .is_some_and(|w| w.rung != WoodRung::Deadfall || w.capacity >= LEAST_WOOD)
}

/// Where this hex's opening stands, or `None` for a hex that shows none. It never moves with a crew's size.
fn mouth_spot(h: &HexInput) -> Option<(Mouth, Spot)> {
    let mouth = opening(h)?;
    let stored = food_store(h).is_some() || h.storehouse.is_some();
    let company = stored || has_company_for_a_mouth(h);
    let spot = match mouth {
        Mouth::Cave if !company => CAVE_ALONE,
        Mouth::Sinkhole if !company => PIT_ALONE,
        Mouth::Cave => cave_in_company(h, stored),
        Mouth::Sinkhole => pit_in_company(h),
    };
    Some((mouth, spot))
}

fn cave_in_company(h: &HexInput, stored: bool) -> Spot {
    match (h.camp, h.beside.len()) {
        (Some(_), n) if n > 1 => CAVE_AMONG_THREE,
        (Some(_), _) => CAVE_BACK_RIGHT,
        (None, _) => match (draws_wood(h), h.stone.is_some()) {
            (true, true) => CAVE_BACK_MIDDLE,
            (true, false) => CAVE_BACK_RIGHT,
            (false, true) => CAVE_BACK_LEFT,
            (false, false) if stored => CAVE_BACK_MIDDLE,
            (false, false) => CAVE_BACK_LEFT,
        },
    }
}

/// The back corner that is free: wood keeps the left one, a rock the right, and a big building the left.
fn pit_in_company(h: &HexInput) -> Spot {
    match (h.camp, h.beside.len()) {
        (Some(_), n) if n > 1 => PIT_BACK_LEFT,
        (Some(CampSize::Nomadic | CampSize::Camp), 0) if !draws_wood(h) => PIT_BACK_LEFT,
        (Some(_), _) => PIT_BACK_RIGHT,
        (None, _) => match (draws_wood(h), h.stone.is_some()) {
            (true, true) => PIT_BACK_MIDDLE,
            (true, false) => PIT_BACK_RIGHT,
            (false, _) => PIT_BACK_LEFT,
        },
    }
}

/// The cave mouth or sinkhole of a hex.
fn mouth_prop(
    b: &mut Builder,
    (mouth, (x, y, size)): (Mouth, Spot),
    in_camp: bool,
    clear: &mut Vec<(f32, f32, f32)>,
) {
    let name = match mouth {
        Mouth::Cave => CAVES[b.rng.index(CAVES.len())],
        Mouth::Sinkhole => SINKHOLE,
    };
    let p = b.built(name, x, y, size);
    p.rank = Rank::Hero;
    p.lead = true;
    let area = painted(p);
    match mouth {
        // Only a camp keeps people clear of what stands over them; elsewhere they come at a job from the clear side
        // of the rock, as with any other.
        Mouth::Cave => {
            if in_camp {
                b.cover.push((area, Some(y)));
            }
            clear.push((x, y, size * MOUTH_CLEAR));
        }
        Mouth::Sinkhole => {
            // It lies in the ground: whatever stands anywhere in front of its far lip is drawn over it.
            p.flat = true;
            p.lift = area.1 - y;
            b.pit = Some(area);
            clear.push((x, (area.1 + area.3) / 2.0, size * MOUTH_CLEAR));
        }
    }
}

/// Whether a footing `half` wide either side of `(x, y)` is on the pit.
fn stands_on(pit: Area, (x, y): (f32, f32), half: f32) -> bool {
    x + half > pit.0 && x - half < pit.2 && y > pit.1 && y < pit.3 + FOOT_DEPTH
}

fn prop_stands_on(pit: Area, p: &Prop) -> bool {
    stands_on(pit, (p.x, p.y), p.size * p.still.w * p.squeeze.0 * FOOTING)
}

/// Whether the ground a herd stands about on, centred at `(x, y)`, reaches the pit.
fn herd_stands_on(pit: Area, herd: &HerdSpec, (x, y): (f32, f32)) -> bool {
    let [half, back, front] = herd.area;
    x + half > pit.0 && x - half < pit.2 && y + front > pit.1 && y + back < pit.3
}

/// The nearest ground to `from` that `clear` accepts, or `from` when there is none.
fn nearest(from: (f32, f32), clear: impl Fn((f32, f32)) -> bool) -> (f32, f32) {
    if clear(from) {
        return from;
    }
    let steps = -OFF_PIT_STEPS..=OFF_PIT_STEPS;
    steps
        .clone()
        .flat_map(|dx| steps.clone().map(move |dy| (dx, dy)))
        .map(|(dx, dy)| {
            let to = (from.0 + dx as f32 * ASIDE, from.1 + dy as f32 * ASIDE);
            (dx * dx + dy * dy, to)
        })
        .filter(|(_, (x, y))| hex_distance(*x, *y) <= HEX_EDGE && clear((*x, *y)))
        .min_by_key(|(far, _)| *far)
        .map_or(from, |(_, to)| to)
}

/// Nothing stands on a pit: whatever the layouts put there moves to the nearest other ground. A pen's fence runs on.
fn off_the_pit(scene: &mut Scene, pit: Area) {
    let people: Vec<((f32, f32), f32)> = scene
        .actors
        .iter()
        .filter_map(|a| Some(((a.x, a.y), a.act.needs_behind()?)))
        .collect();
    for p in scene.props.iter_mut() {
        if p.flat || p.rank == Rank::Fence {
            continue;
        }
        let was = *p;
        (p.x, p.y) = nearest((was.x, was.y), |(x, y)| {
            let moved = Prop { x, y, ..was };
            !prop_stands_on(pit, &moved)
                && (moved.fixed || people.iter().all(|(a, back)| !hides(&moved, *a, *back)))
        });
    }
    for a in scene.actors.iter_mut() {
        if a.act.needs_behind().is_some() || matches!(a.act, Act::Fire) {
            (a.x, a.y) = nearest((a.x, a.y), |spot| !stands_on(pit, spot, FEET_REACH));
        }
    }
    for herd in scene.herds.iter_mut() {
        let to = nearest((herd.x, herd.y), |spot| !herd_stands_on(pit, herd, spot));
        (herd.x, herd.y) = to;
    }
}

/// Where the sacred place stands and how big it is: in the middle of a camp (its name covers the front),
/// out in front on worked land, and in the middle of a hex it has to itself.
const SACRED_IN_CAMP: (f32, f32, f32) = (0.18, 0.2, 0.34);
const SACRED_AMONG_CAMPS: (f32, f32, f32) = (0.6, 0.06, 0.3);
const SACRED_FRONT: (f32, f32, f32) = (0.44, 0.5, 0.4);
const SACRED_ALONE: (f32, f32, f32) = (0.0, 0.3, 0.56);
/// The standing stone is tall and thin, so it is drawn this much bigger than the cairn.
const STANDING: f32 = 1.35;

/// Where a wonder's foot is and how big it is, in hex radii. Alone it fills its hex and rises over the land
/// behind; in company it is the backdrop, behind everyone at work and everything built.
const PEAK_ALONE: (f32, f32, f32) = (0.0, 0.5, 3.0);
const PEAK_BEHIND: (f32, f32, f32) = (0.0, -0.4, 2.4);
const BASIN_ALONE: (f32, f32, f32) = (0.0, 0.66, 2.3);
const BASIN_BEHIND: (f32, f32, f32) = (0.0, -0.38, 1.9);
/// Half the width of a wonder's body, as a share of its size.
const WONDER_HALF: f32 = 0.38;
/// How far behind a wonder a pen's fence passes.
const FENCE_BACK: f32 = 0.01;
/// Where a wonder's name goes, up from its foot, as a share of its size.
const WONDER_NAME: f32 = 0.5;
/// The ground a wonder changes: its own hex, then a lighter patch out towards each neighbour.
const WONDER_GROUND: f32 = 1.12;
const WONDER_SPREAD: (f32, f32, f32) = (1.0, 0.72, 0.8);
/// What lies about its foot, and where: across the front of a hex it has to itself, or at the back corners.
const PEAK_LITTER: [&str; 5] = ["snowpine", "snowrock", "drift", "ice", "snowpine"];
const BASIN_LITTER: [&str; 5] = ["bigfern", "blossom", "moss", "daisies", "blossom"];
const LITTER_ALONE: [(f32, f32, f32); 5] = [
    (-0.62, 0.65, 0.34),
    (-0.36, 0.78, 0.28),
    (0.06, 0.88, 0.26),
    (0.4, 0.77, 0.28),
    (0.64, 0.64, 0.32),
];
const LITTER_BEHIND: [(f32, f32, f32); 2] = [(-0.8, -0.24, 0.3), (0.82, -0.2, 0.28)];

/// Full-hex patches overlap their neighbours' by this, so two fields meet without a seam.
const FULL_PATCH: f32 = 1.045;
/// The furrows on the field art run at this angle; planted rows follow them.
const FURROW: f32 = 0.66;
const TURN_THIRD: f32 = std::f32::consts::FRAC_PI_3;
/// Crops stay inside this share of the hex, so a field's edge is ground.
const CROP_EDGE: f32 = 0.84;
/// Golden ratio's fraction: spreads the gaps of a half-grown field evenly.
const EVEN: f32 = 0.618;

/// 1 on the edge of a pointy-top hex.
fn hex_distance(x: f32, y: f32) -> f32 {
    (x.abs() * 1.155).max(x.abs() * 0.577 + y.abs())
}

/// Neighbouring hexes always get different numbers 0..3, so two fields never line up.
fn three_coloring(col: i32, row: i32) -> i32 {
    ((col - ((row - (row & 1)) >> 1)) - row).rem_euclid(3)
}

struct Builder<'a> {
    atlas: &'a Atlas,
    out: Scene,
    rng: Rng,
    seed: u32,
    /// Where this section's props begin.
    begun: usize,
    /// A wonder's middle, foot and half width: nothing grows or is built on it.
    wonder: Option<(f32, f32, f32)>,
    /// Nothing else on the hex keeps it company, so it stands in the middle.
    wonder_alone: bool,
    /// What may hide somebody at work: each camp building with its foot (it hides only whoever stands behind it),
    /// the camps' names and food dots (no foot, they hide whoever is under them), and the people already placed.
    /// Stores are not here, because the stores choose their places round the people.
    cover: Vec<(Area, Option<f32>)>,
    /// A sinkhole, which nobody stands on.
    pit: Option<Area>,
}

impl Builder<'_> {
    /// Start a section on its own random stream.
    fn section(&mut self, name: &str) {
        self.rng = Rng::new(self.seed ^ name_seed(name));
        self.begun = self.out.props.len();
    }

    fn prop(&mut self, name: &str, x: f32, y: f32, size: f32) -> &mut Prop {
        let (flip, seed) = (self.rng.coin(), self.rng.unit() * 9.0);
        self.out.props.push(Prop {
            still: self.atlas.still(name),
            x,
            y,
            size,
            squeeze: (1.0, 1.0),
            flip,
            sways: false,
            shade: 1.0,
            rank: Rank::Minor,
            fixed: false,
            lead: false,
            flat: false,
            seed,
            lift: 0.0,
        });
        self.out.props.last_mut().expect("just pushed")
    }

    /// Built things keep the light on the side they were painted with, so they never mirror.
    fn built(&mut self, name: &str, x: f32, y: f32, size: f32) -> &mut Prop {
        let p = self.prop(name, x, y, size);
        p.flip = false;
        p.fixed = true;
        p
    }

    fn tree(&mut self, name: &str, x: f32, y: f32, size: f32) -> &mut Prop {
        let p = self.prop(name, x, y, size);
        p.sways = true;
        p
    }

    fn act(&mut self, act: Act, x: f32, y: f32, flip: bool) {
        let seed = self.rng.unit() * 20.0;
        self.out.actors.push(Actor {
            act,
            x,
            y,
            flip,
            seed,
        });
    }

    fn work(&mut self, name: &str, x: f32, y: f32, flip: bool) {
        let (x, y) = self.spot((x, y));
        let still = self.atlas.still(name);
        self.act(Act::Work(still), x, y, flip);
    }

    fn chop(&mut self, x: f32, y: f32, flip: bool) {
        let (x, y) = self.spot((x, y));
        let strip = self.atlas.strip("chop");
        self.act(Act::Chop(strip), x, y, flip);
        let ahead = if flip { -0.065 } else { 0.065 };
        self.prop("stumps", x + ahead, y + 0.06, 0.13);
    }

    fn dig(&mut self, x: f32, y: f32, flip: bool) {
        let (x, y) = self.spot((x, y));
        let strip = self.atlas.strip("dig");
        self.act(Act::Dig(strip), x, y, flip);
        let ahead = if flip { -0.06 } else { 0.06 };
        self.prop("rubble", x + ahead, y + 0.03, 0.12);
    }

    /// The share of a person standing at `(x, y)` that something in front of them covers.
    fn hidden_at(&self, (x, y): (f32, f32)) -> f32 {
        let me = (x - PERSON_REACH, y - PERSON_HEIGHT, x + PERSON_REACH, y);
        let in_front: Vec<Area> = self
            .cover
            .iter()
            .filter(|(_, foot)| foot.is_none_or(|f| f > y))
            .map(|(area, _)| *area)
            .collect();
        covered(me, &in_front)
    }

    /// Where somebody at work stands on a hex with a camp: the spot they would like if no building, name or food
    /// dot hides more than [`WORKER_HIDDEN_AT_MOST`] of them, else the first of [`WORKER_SPOTS`] (on the side of the
    /// hex they wanted) that does not, else whichever hides least. Whoever stands there then covers those placed
    /// after. Without a camp nothing stands over anyone, and the spot is the one they wanted.
    fn spot(&mut self, wanted: (f32, f32)) -> (f32, f32) {
        if self.cover.is_empty() {
            return match self.pit {
                Some(pit) => nearest(wanted, |at| !stands_on(pit, at, FEET_REACH)),
                None => wanted,
            };
        }
        let side = if wanted.0 < 0.0 { -1.0 } else { 1.0 };
        let spots: Vec<(f32, f32)> = std::iter::once(wanted)
            .chain(WORKER_SPOTS.iter().map(|(x, y)| (x * side, *y)))
            .filter(|at| !self.pit.is_some_and(|pit| stands_on(pit, *at, FEET_REACH)))
            .filter(|(x, y)| {
                (*x, *y) == wanted
                    || (x.abs() <= ASIDE_EDGE
                        && hex_distance(*x, *y) <= HEX_EDGE
                        && !self.on_the_wonder(*x, *y))
            })
            .collect();
        let mut best: Option<(f32, (f32, f32))> = None;
        for at in spots {
            let hidden = self.hidden_at(at);
            if best.is_none_or(|(h, _)| hidden < h) {
                best = Some((hidden, at));
            }
            if hidden <= WORKER_HIDDEN_AT_MOST {
                best = Some((hidden, at));
                break;
            }
        }
        let (_, at) = best.unwrap_or((0.0, wanted));
        let me = (
            at.0 - PERSON_REACH,
            at.1 - PERSON_HEIGHT,
            at.0 + PERSON_REACH,
            at.1,
        );
        self.cover.push((me, Some(at.1)));
        at
    }

    /// Name what this section drew. A mark takes its icon off the map, so something must be left to see
    /// from far out, where background props are hidden: the biggest one stands for the rest.
    fn mark(&mut self, kind: MarkKind, x: f32, y: f32, minor: bool) {
        let drawn = &mut self.out.props[self.begun..];
        let hidden = !minor && drawn.iter().all(|p| p.rank == Rank::Minor);
        if let Some(p) = drawn.iter_mut().max_by(|a, b| a.size.total_cmp(&b.size)) {
            p.lead = true;
            if hidden {
                p.rank = Rank::Hero;
            }
        }
        self.out.marks.push(Mark { kind, x, y, minor });
    }

    fn decal(&mut self, name: &str, x: f32, y: f32, size: f32, alpha: f32) -> &mut Decal {
        self.out.decals.push(Decal {
            patch: self.atlas.patch(name),
            x,
            y,
            size,
            spin: 0.0,
            shade: 1.0,
            alpha,
            under: false,
        });
        self.out.decals.last_mut().expect("just pushed")
    }

    fn on_the_wonder(&self, x: f32, y: f32) -> bool {
        self.wonder.is_some_and(|w| covers(w, x, y))
    }

    /// `y`, or the wonder's foot when something there would stand on it.
    fn before_the_wonder(&self, x: f32, y: f32) -> f32 {
        match self.wonder {
            Some((_, foot, _)) if self.on_the_wonder(x, y) => foot,
            _ => y,
        }
    }

    /// Trodden earth: people wear the ground, and this says "worked" when nobody is drawn.
    /// Worn ground that draws its turn from a stream of its own, so laying it (a crew is on the ground) never shifts what a section
    /// draws after it: a deposit looks the same, trees and all, whoever works it.
    fn worn_apart(&mut self, x: f32, y: f32, size: f32, alpha: f32) {
        let kept = std::mem::replace(&mut self.rng, Rng::new(self.seed ^ name_seed("worn")));
        self.worn(x, y, size, alpha);
        self.rng = kept;
    }

    fn worn(&mut self, x: f32, y: f32, size: f32, alpha: f32) {
        let spin = self.rng.index(SIDES) as f32 * TURN_THIRD;
        self.decal("yard", x, y, size, alpha).spin = spin;
    }
}

/// Whether a wonder, as [`Builder::wonder`] keeps it, stands on this spot.
fn covers((middle, foot, half): (f32, f32, f32), x: f32, y: f32) -> bool {
    (x - middle).abs() < half && y < foot
}

/// What shares the hex, which decides whether each thing gets the hex or a quarter of it.
struct Company {
    camp: bool,
    /// Several bands are camped here.
    camps: bool,
    pen: bool,
    herds: usize,
    tilled: bool,
    grows: bool,
    built_wood: bool,
    built_stone: bool,
    sacred: bool,
    wonder: bool,
    /// A cave or a sinkhole is drawn, which takes a back corner of the hex.
    mouth: bool,
}

impl Company {
    fn of(h: &HexInput) -> Self {
        let rung = h.plants.as_ref().map(|p| p.rung);
        Self {
            camp: h.camp.is_some(),
            camps: h.camp.is_some() && !h.beside.is_empty(),
            pen: h.pen.is_some(),
            herds: h.herds.len(),
            tilled: rung.is_some_and(|r| r != PlantRung::Wild),
            grows: rung.is_some(),
            built_wood: h.wood.is_some_and(|w| w.rung != WoodRung::Deadfall),
            built_stone: h.stone.is_some_and(|s| s.rung != StoneRung::Gathering),
            sacred: h.sacred.is_some(),
            wonder: h.wonder.is_some(),
            mouth: opening(h).is_some(),
        }
    }

    fn alone(&self) -> bool {
        !self.camp && !self.pen && self.herds == 0 && !self.grows && !self.sacred && !self.wonder
    }
}

pub fn compose(h: &HexInput, atlas: &Atlas) -> Scene {
    compose_placed(h, atlas, &place_stores(h, atlas))
}

fn compose_placed(h: &HexInput, atlas: &Atlas, placed: &Placement) -> Scene {
    let seed = hex_seed(h.col, h.row);
    let mut b = Builder {
        atlas,
        out: Scene::default(),
        rng: Rng::new(seed),
        seed,
        begun: 0,
        wonder: None,
        wonder_alone: false,
        cover: Vec::new(),
        pit: None,
    };
    let with = Company::of(h);
    let spin = three_coloring(h.col, h.row) as f32 * TURN_THIRD;
    // Ground first, so a yard or a quarry floor lies on the field and not under it.
    let mut kept_clear: Vec<(f32, f32, f32)> = Vec::new();
    if let (false, Some(p)) = (h.water, &h.plants) {
        ground_of(&mut b, p, &with, spin);
    }
    if let Some(p) = &h.pen {
        b.section("pen");
        pasture(&mut b, p, spin);
    }
    if let Some(kind) = h.wonder {
        b.section("wonder");
        wonder(&mut b, kind, h);
    }
    if let Some(mouth) = placed.mouth {
        b.section("mouth");
        mouth_prop(&mut b, mouth, h.camp.is_some(), &mut kept_clear);
    }
    if let Some(size) = h.camp {
        b.section("camp");
        if with.camps {
            shared_camps(&mut b, size, h);
        } else {
            camp(&mut b, size, animals_here(h), &store_plots(h, placed));
        }
        kept_clear.push((0.0, 0.0, 0.72));
    }
    stores(&mut b, h, placed, &mut kept_clear);
    let (props_from, actors_from) = (b.out.props.len(), b.out.actors.len());
    // Where the Stone mark hangs on a cave: the top of its rise.
    let cave_top = placed
        .mouth
        .filter(|(mouth, _)| *mouth == Mouth::Cave)
        .map(|(_, (x, y, size))| (x, y - size * atlas.still(CAVES[0]).h));
    if let Some(d) = &h.stone {
        b.section("stone");
        stone(&mut b, d, &with, cave_top, &mut kept_clear);
    }
    if let Some(d) = &h.wood {
        b.section("wood");
        wood(&mut b, d, h.cold, &with, &mut kept_clear);
    }
    b.out.work_props = props_from..b.out.props.len();
    b.out.work_actors = actors_from..b.out.actors.len();
    if let Some(kind) = h.sacred {
        b.section("sacred");
        sacred(&mut b, kind, &with, &mut kept_clear);
    }
    b.section("herds");
    herds(&mut b, h, &with, &mut kept_clear);
    if let Some(p) = &h.plants {
        b.section("plants");
        plants(&mut b, p, &with, spin, &kept_clear);
    }
    if h.water {
        b.out.decals.clear();
    }
    open_ground(&mut b.out, b.wonder);
    if let Some(pit) = b.pit {
        off_the_pit(&mut b.out, pit);
    }
    b.out
}

/// Where hunters stand, from the middle of their herd: the pose, and how far to its side and forward.
const HUNTERS: [(&str, f32, f32); 2] = [("stalk", 0.68, 0.28), ("throw", 0.56, -0.06)];

/// Half the width a person takes up, tools and shifting about included.
const PERSON_REACH: f32 = 0.15;
/// How tall a person stands, in hex radii.
const PERSON_HEIGHT: f32 = 0.35;
/// How much of someone at work a building, name or food dot may hide where they are placed: well under the
/// quarter the test allows, so a little shifting never tips it.
const WORKER_HIDDEN_AT_MOST: f32 = 0.1;
/// Where somebody at work may stand when the spot they would like is hidden, on the right of the hex (the wood's
/// side mirrors them): between the buildings at the back, down the right side, then the middle lane.
const WORKER_SPOTS: [(f32, f32); 8] = [
    (0.52, -0.24),
    (0.58, -0.04),
    (0.56, 0.14),
    (0.3, 0.02),
    (0.0, 0.02),
    (0.0, -0.1),
    (0.6, 0.36),
    (0.3, 0.3),
];
/// What comes no higher than this on someone is at their feet, not over them.
const KNEE: f32 = 0.1;
/// Anything whose foot is this close behind a hunter is a backdrop they get lost against. Everyone else
/// works at the plant behind them.
const HUNTER_BACK: f32 = 0.2;

/// How a plant looks for room: a step at a time, this many steps to either side and this many lines
/// forward and back, and no further out than these.
const ASIDE: f32 = 0.05;
const ASIDE_TRIES: usize = 28;
const LINE_TRIES: usize = 9;
const ASIDE_EDGE: f32 = 0.7;
const HEX_EDGE: f32 = 0.95;

/// 0, 1, -1, 2, -2 and so on, for `count` numbers each way.
fn both_ways(count: usize) -> impl Iterator<Item = f32> {
    (0..count).flat_map(|n| [1.0, -1.0].map(|way| way * n as f32))
}

/// Whether `p` hides a person standing at `(x, y)`: it is in front of them, or within `back` behind.
fn hides(p: &Prop, (x, y): (f32, f32), back: f32) -> bool {
    let beside = (p.x - x).abs() >= PERSON_REACH + p.size * p.squeeze.0 * 0.5;
    let behind = p.y + p.lift <= y - back;
    let low = p.y - p.size * p.squeeze.1 > y - KNEE;
    !(beside || behind || low)
}

/// Everyone stands in the open, whatever ground they work on: what grows over them goes, and the one
/// plant that stands for the rest steps aside. Rock and buildings stay.
fn open_ground(scene: &mut Scene, wonder: Option<(f32, f32, f32)>) {
    let people: Vec<((f32, f32), f32)> = scene
        .actors
        .iter()
        .filter_map(|a| Some(((a.x, a.y), a.act.needs_behind()?)))
        .collect();
    for (at, back) in &people {
        scene
            .props
            .retain(|p| p.fixed || p.lead || p.rank == Rank::Hero || !hides(p, *at, *back));
    }
    let clear = |p: &Prop| people.iter().all(|(at, back)| !hides(p, *at, *back));
    for p in scene.props.iter_mut().filter(|p| !p.fixed) {
        // The nearest clear place, trying left and right along its own line before the lines in front and behind.
        let from = (p.x, p.y);
        let places = both_ways(LINE_TRIES)
            .flat_map(|line| both_ways(ASIDE_TRIES).map(move |side| (side, line)));
        let found = places
            .map(|(dx, dy)| (from.0 + dx * ASIDE, from.1 + dy * ASIDE))
            .find(|(x, y)| {
                (p.x, p.y) = (*x, *y);
                let inside = x.abs() <= ASIDE_EDGE
                    && hex_distance(*x, *y) <= HEX_EDGE
                    && !wonder.is_some_and(|w| covers(w, *x, *y));
                ((*x, *y) == from || inside) && clear(p)
            });
        (p.x, p.y) = found.unwrap_or(from);
    }
}

fn lead_of(p: &Plants) -> (&'static str, Option<&'static str>) {
    let drawn: Vec<_> = p.species.iter().filter_map(|s| plant_sprite(s)).collect();
    let lead = drawn.first().copied().unwrap_or(HAY);
    let second = drawn
        .iter()
        .find(|s| **s != lead && !TREES.contains(s))
        .copied();
    (lead, second)
}

fn ground_of(b: &mut Builder, p: &Plants, with: &Company, spin: f32) {
    b.section("ground");
    let (lead, _) = lead_of(p);
    let tone = 0.92 + b.rng.unit() * 0.14;
    match p.rung {
        PlantRung::Farm => {
            let cereal = CEREALS.contains(&lead);
            let kind = match lead {
                _ if cereal => "gold",
                HAY => "pasture",
                _ => "plough",
            };
            let d = b.decal(kind, 0.0, 0.0, FULL_PATCH, 1.0);
            (d.spin, d.shade) = (spin, tone);
            if cereal && p.fill < 0.95 {
                b.decal("plough", 0.0, 0.0, FULL_PATCH, 1.0 - p.fill).spin = spin;
            }
        }
        PlantRung::Tended if lead == HAY => {
            b.decal("meadow", 0.0, 0.06, 1.05, 1.0);
        }
        PlantRung::Tended if with.camp || with.herds > 0 || with.pen => {
            b.decal("garden", 0.0, 0.4, 0.66, 1.0).spin = spin;
        }
        PlantRung::Tended => {
            b.decal("garden", 0.0, 0.1, 0.98, 1.0).spin = spin;
        }
        PlantRung::Wild => {
            let turn = b.rng.index(SIDES) as f32 * TURN_THIRD;
            b.decal("meadow", 0.0, 0.2, 0.98, 0.3 + 0.65 * p.fill).spin = turn;
        }
    }
}

/// Where a camp keeps its animals: the front of its yard on either side, then behind the houses. A
/// house that stands on a taken side makes way, because anything behind a village is hidden by it.
const YARD: [(f32, f32); MOST_HERDS] = [(0.46, 0.24), (-0.46, 0.24), (0.0, -0.62)];
/// The same where bands share the hex: the ground their camps leave free.
const YARD_AMONG_CAMPS: [(f32, f32); MOST_HERDS] = [(-0.5, 0.48), (0.58, -0.02), (-0.1, -0.62)];
/// Kept animals are drawn a little smaller than wild ones, and smaller again among houses.
const KEPT: f32 = 0.88;
const IN_CAMP: f32 = 0.8;
/// Room a group has in the yard: either side, and how far back and forward.
const YARD_AREA: [f32; 3] = [0.2, -0.14, 0.1];
/// A house nearer than this to a yard spot stands on it.
const YARD_REACH: f32 = 0.2;

/// Groups of animals standing on this hex: its own herds, or its share of a neighbour's pen.
fn animals_here(h: &HexInput) -> usize {
    let own = h
        .herds
        .iter()
        .filter(|herd| beast_for(&herd.species).is_some())
        .count();
    let grazing = h.pen.as_ref().is_some_and(|p| p.grazing.is_some());
    (own + grazing as usize).min(MOST_HERDS)
}

fn camp(b: &mut Builder, size: CampSize, animals: usize, plots: &[Spot]) {
    b.decal("yard", 0.0, 0.02, 1.08, 1.0);
    let houses: &[Placed] = match size {
        CampSize::Nomadic => NOMADS,
        CampSize::Camp => CAMP,
        CampSize::Village => VILLAGE,
        CampSize::Town => TOWN,
        CampSize::City => CITY,
    };
    for (i, (name, x, y, z)) in houses.iter().enumerate() {
        let in_the_yard = |spot: &(f32, f32)| (x - spot.0).hypot(y - spot.1) < YARD_REACH;
        if YARD[..animals].iter().any(in_the_yard) {
            continue;
        }
        if b.on_the_wonder(*x, *y) {
            continue;
        }
        let still = b.atlas.still(name);
        b.cover.push((
            (
                x - z * still.w / 2.0,
                y - z * still.h,
                x + z * still.w / 2.0,
                *y,
            ),
            Some(*y),
        ));
        // A store takes the place of the house it stands on.
        if !LARGE.contains(name)
            && plots
                .iter()
                .any(|(px, py, _)| (x - px).hypot(y - py) < STORE_TAKES_HOUSE)
        {
            continue;
        }
        let p = b.built(name, *x, *y, *z);
        p.flip = *name == "tent" && *x < 0.0;
        if i == 0 {
            p.rank = Rank::Hero;
        }
        chimney_smoke(b, name, *x, *y, *z);
    }
    b.cover
        .extend([pill_under(0.0, 0.0), dot_over(0.0, 0.0)].map(|area| (area, None)));
    if size <= CampSize::Camp {
        b.act(Act::Fire, -0.02, 0.32, false);
    }
}

/// Bands that share a hex: a small camp each. None of them makes way for anything, because a camp that is
/// not drawn is a band nobody can find.
fn shared_camps(b: &mut Builder, front: CampSize, h: &HexInput) {
    b.decal("yard", 0.0, 0.02, 1.08, 1.0);
    let first = CampInput {
        size: front,
        rack: h.rack,
    };
    let camps = std::iter::once(first).chain(h.beside.iter().copied());
    let places = camp_places(1 + h.beside.len());
    for (camp, (cx, cy)) in camps.zip(places) {
        let houses = match camp.size {
            CampSize::Nomadic => FEW_TENTS,
            CampSize::Camp => FEW_HUTS,
            CampSize::Village => FEW_LONGHOUSES,
            CampSize::Town => FEW_HOUSES,
            CampSize::City => FEW_CITY,
        };
        for (i, (name, x, y, z)) in houses.iter().enumerate() {
            let y = b.before_the_wonder(cx + x, cy + y);
            let p = b.built(name, cx + x, y, *z);
            p.flip = *name == "tent" && *x < 0.0;
            if i == 0 {
                p.rank = Rank::Hero;
            }
            chimney_smoke(b, name, cx + x, y, *z);
        }
        if camp.rack {
            let (x, y, z) = RACK_AMONG_FEW;
            let y = b.before_the_wonder(cx + x, cy + y);
            b.built("rack", cx + x, y, z);
        }
        if camp.size <= CampSize::Camp {
            b.act(Act::Fire, *cx, *cy, false);
        }
    }
}

fn stores(b: &mut Builder, h: &HexInput, placed: &Placement, clear: &mut Vec<(f32, f32, f32)>) {
    let shared = !h.beside.is_empty();
    if let (true, Some(size), false) = (h.rack, h.camp, shared) {
        b.section("rack");
        let (x, y, z) = match size {
            CampSize::Nomadic | CampSize::Camp => RACK_AMONG_TENTS,
            _ => RACK_AMONG_HOUSES,
        };
        b.built("rack", x, b.before_the_wonder(x, y), z);
    }
    if let Some((still, kind)) = food_store(h) {
        b.section("granary");
        let going = !h.granary && (h.granary_going || h.pit == Some(Raised::Going));
        raise(b, h, placed, kind, still, going, clear);
    }
    if let Some(raised) = h.storehouse {
        b.section("storehouse");
        let (still, going) = match raised {
            Raised::Standing => ("storehouse", false),
            Raised::Going => ("storehouse_frame", true),
        };
        raise(b, h, placed, Store::Storehouse, still, going, clear);
    }
}

/// How much bare ground lies under a store going up, as shares of its size and of full strength: a frame is pale
/// against grass without it.
const FRAME_GROUND: (f32, f32) = (2.2, 1.0);

/// Stands one store on its spot. Alone, it is the hex's subject and keeps the hex's lead rank; one going up lies on
/// worn ground so its frame reads against the grass.
fn raise(
    b: &mut Builder,
    h: &HexInput,
    placed: &Placement,
    kind: Store,
    still: &str,
    going: bool,
    clear: &mut Vec<(f32, f32, f32)>,
) {
    let (x, y, z) = spot_of(h, placed, kind);
    let y = b.before_the_wonder(x, y);
    if going {
        b.worn(x, y, z * FRAME_GROUND.0, FRAME_GROUND.1);
    } else if h.camp.is_none() {
        b.worn(x, y, z * 1.6, 0.8);
    }
    let p = b.built(still, x, y, z);
    if h.camp.is_none() {
        p.rank = Rank::Hero;
    }
    clear.push((x, y, z * 0.7));
    b.mark(MarkKind::Store(kind), x, y, false);
}

/// What the food-store branch shows on this hex: its picture, and what it is called. A granary going up over a finished pit shows
/// its frame alone, never both.
fn food_store(h: &HexInput) -> Option<(&'static str, Store)> {
    if h.granary {
        Some(("granary", Store::Granary))
    } else if h.granary_going {
        Some(("granary_frame", Store::Granary))
    } else {
        match h.pit? {
            Raised::Standing => Some(("storage_pit", Store::Pit)),
            Raised::Going => Some(("pit_dug", Store::Pit)),
        }
    }
}

fn sacred(b: &mut Builder, kind: Sacred, with: &Company, clear: &mut Vec<(f32, f32, f32)>) {
    let (x, y, size) = if with.camps {
        SACRED_AMONG_CAMPS
    } else if with.camp {
        SACRED_IN_CAMP
    } else if with.herds > 0 || with.grows || with.pen {
        SACRED_FRONT
    } else {
        SACRED_ALONE
    };
    let (name, size) = match kind {
        Sacred::Offerings => ("offerings", size),
        Sacred::Monument => ("monument", size * STANDING),
    };
    b.worn(x, y, size * 1.6, 0.8);
    let p = b.built(name, x, y, size);
    p.rank = Rank::Hero;
    // It may shift a step so nobody stands behind it.
    p.fixed = false;
    clear.push((x, y, size * 0.7));
    b.mark(MarkKind::Sacred(kind), x, y - size, false);
}

fn wonder(b: &mut Builder, kind: Wonder, h: &HexInput) {
    let cutting = h
        .wood
        .is_some_and(|w| w.workers > 0 || w.rung != WoodRung::Deadfall);
    let digging = h
        .stone
        .is_some_and(|s| s.workers > 0 || s.rung != StoneRung::Gathering);
    let company = h.camp.is_some()
        || h.pen.is_some()
        || h.plants.is_some()
        || h.sacred.is_some()
        || !h.herds.is_empty()
        || cutting
        || digging;
    let (x, y, size) = match (kind, company) {
        (Wonder::GreatPeak, false) => PEAK_ALONE,
        (Wonder::GreatPeak, true) => PEAK_BEHIND,
        (Wonder::VerdantBasin, false) => BASIN_ALONE,
        (Wonder::VerdantBasin, true) => BASIN_BEHIND,
    };
    let (patch, litter, slim) = match kind {
        Wonder::GreatPeak => ("snow", PEAK_LITTER, PEAK_SLIM),
        Wonder::VerdantBasin => ("bloom", BASIN_LITTER, 1.0),
    };
    let (out, reach, alpha) = WONDER_SPREAD;
    for side in (0..SIDES).filter(|side| h.dry_sides[*side]) {
        let turn = side as f32 * TURN_THIRD;
        let (sin, cos) = turn.sin_cos();
        let d = b.decal(patch, cos * out, sin * out, reach, alpha);
        (d.spin, d.under) = (turn, true);
    }
    b.decal(patch, 0.0, 0.0, WONDER_GROUND, 1.0).under = true;
    let half = size * WONDER_HALF * slim;
    let place = (x, y, half);
    b.wonder = Some(place);
    // A pen's back fence runs behind it.
    let fence = b.out.props.iter_mut().filter(|p| p.rank == Rank::Fence);
    for hurdle in fence.filter(|p| covers(place, p.x, p.y)) {
        hurdle.lift = DEPTH - FENCE_BACK - hurdle.y;
    }
    b.wonder_alone = !company;
    let p = b.built(kind.id(), x, y, size);
    p.rank = Rank::Wonder;
    p.squeeze = (slim, 1.0);
    p.lift = DEPTH - y;
    b.act(Act::Wonder(kind, size), x, y, false);
    b.mark(MarkKind::Wonder(kind), x, y - size * WONDER_NAME, false);
    let spots: &[_] = if company {
        &LITTER_BEHIND
    } else {
        &LITTER_ALONE
    };
    for (name, (x, y, size)) in litter.into_iter().zip(spots) {
        b.prop(name, *x, *y, *size);
    }
}

fn stone(
    b: &mut Builder,
    d: &Deposit<StoneRung>,
    with: &Company,
    cave_top: Option<(f32, f32)>,
    clear: &mut Vec<(f32, f32, f32)>,
) {
    let left = d.left();
    if d.rung == StoneRung::Quarry {
        if with.alone() && !with.built_wood {
            b.decal("stonefloor", 0.12, -0.02, 1.02, 1.0);
            b.built("quarry", 0.3, 0.0, 0.6 + 0.38 * left).rank = Rank::Hero;
            if left > 0.3 {
                b.built("blocks", -0.36, 0.04, 0.42);
            } else {
                b.prop("rubble", -0.36, 0.04, 0.4);
            }
            b.prop("rubble", 0.54, 0.38, 0.36);
            let spots = [
                (-0.02, 0.3, false),
                (0.32, 0.44, true),
                (-0.28, 0.46, false),
            ];
            for (x, y, flip) in spots.into_iter().take(crew(d.workers)) {
                b.dig(x, y, flip);
            }
            b.mark(MarkKind::Stone, 0.3, -0.76, false);
        } else {
            let back = if with.camp { -0.2 } else { 0.0 };
            b.decal("stonefloor", 0.46, -0.2 + back, 0.6, 1.0);
            b.built("quarry", 0.5, -0.16 + back, 0.4 + 0.14 * left).rank = Rank::Hero;
            b.built("blocks", 0.2, -0.12 + back, 0.22);
            if d.workers > 0 {
                b.dig(0.34, 0.08 + back, false);
            }
            clear.push((0.46, -0.16, 0.44));
            b.mark(MarkKind::Stone, 0.48, -0.66 + back, false);
        }
        return;
    }
    if d.capacity < LEAST_STONE {
        return;
    }
    if d.workers == 0 && d.capacity >= ROCKY {
        if !with.wonder && b.rng.index(OUTCROP_EVERY) == 0 {
            let (x, y) = (0.4 + b.rng.jitter(0.16), -0.2 + b.rng.jitter(0.16));
            let kind = OUTCROPS[b.rng.index(OUTCROPS.len())];
            // The cave is the rock.
            if let Some((x, y)) = cave_top {
                b.mark(MarkKind::Stone, x, y, true);
                return;
            }
            let rock = b.prop(kind, x, y, OUTCROP_SIZE);
            // The only sign of stone for hexes around, so it shows as far out as the map is played.
            (rock.fixed, rock.rank) = (true, Rank::Hero);
            b.mark(MarkKind::Stone, x, y - OUTCROP_SIZE, true);
        }
        return;
    }
    let tier = STONE_TIERS.iter().filter(|t| d.capacity >= **t).count();
    let shared = with.camp || with.tilled || with.pen || with.built_wood || with.wonder;
    if let (Some((x, y)), 0) = (cave_top, d.workers) {
        b.mark(MarkKind::Stone, x, y, shared || tier < 1);
        return;
    }
    if shared {
        // Someone else has the hex: the stone shows at its corner of the edge.
        let (x, y) = match b.wonder {
            // Just in front of the wonder's foot.
            Some((_, foot, _)) if b.wonder_alone => (STONE_BY_WONDER_ALONE, foot + PAST_FOOT),
            Some((_, foot, _)) => (STONE_CORNER.0, foot + PAST_FOOT),
            None => STONE_CORNER,
        };
        b.prop("outcrop", x, y, 0.24 + 0.04 * tier as f32).fixed = true;
        if d.workers > 0 {
            b.worn(0.5, -0.3, 0.4, 0.8);
            b.dig(0.4, -0.24, false);
        }
        clear.push((x - 0.02, y, 0.24));
        b.mark(MarkKind::Stone, x - 0.02, y - 0.28, d.workers == 0);
        return;
    }
    let (x, y) = (
        0.38 + b.rng.jitter(0.13),
        STONE_Y[tier] + b.rng.jitter(0.09),
    );
    let kind = STONE_ART[tier][b.rng.index(STONE_ART[tier].len())];
    let vary = 0.9 + b.rng.unit() * 0.2;
    if d.workers > 0 {
        b.worn(x - 0.1, y + 0.16, 0.85, 0.9);
    }
    let kind = if left < 0.35 { "rubble" } else { kind };
    let wide = if kind == "ridge" { 1.2 } else { 1.0 };
    let shrink = if with.herds > 0 || with.grows {
        0.86
    } else {
        1.0
    };
    let size = STONE_SIZE[tier] * wide * vary * (0.72 + 0.28 * left) * shrink;
    let rock = b.prop(kind, x, y, size);
    rock.fixed = true;
    if tier > 1 || d.workers > 0 {
        rock.rank = Rank::Hero;
    }
    if tier == STONE_TIERS.len() && left > 0.35 {
        b.prop("ridge", x - 0.42, y + 0.1, 0.5).fixed = true;
    }
    if d.workers > 0 {
        b.prop("rubble", x - 0.42, y + 0.14, 0.26);
        let spots = [(-0.34, 0.34), (0.02, 0.4), (0.34, 0.22)];
        for (i, (dx, dy)) in spots.into_iter().take(crew(d.workers)).enumerate() {
            b.dig(x + dx, y + dy, i > 1);
        }
    }
    b.mark(
        MarkKind::Stone,
        x,
        y - STONE_MARK[tier],
        tier < 1 && d.workers == 0,
    );
}

fn wood(
    b: &mut Builder,
    d: &Deposit<WoodRung>,
    cold: bool,
    with: &Company,
    clear: &mut Vec<(f32, f32, f32)>,
) {
    let left = d.left();
    let trees = if cold { CONIFER } else { BROADLEAF };
    let alone = with.alone() && !with.built_stone && !with.mouth;
    let back = if with.camp { -0.18 } else { 0.0 };
    match d.rung {
        WoodRung::Coppice if alone => {
            b.decal("chips", 0.0, 0.0, 1.0, 1.0);
            let standing = (COPPICE_SPOTS.len() as f32 * left).ceil() as usize;
            for (i, (x, y)) in COPPICE_SPOTS.into_iter().enumerate() {
                let (dx, dy) = (b.rng.jitter(0.04), b.rng.jitter(0.03));
                let up = i < standing;
                let kind = if up { "coppice" } else { "stumps" };
                b.prop(kind, x + dx, y + dy, if up { 0.42 } else { 0.24 })
                    .sways = up;
            }
            b.built("logs", 0.14, 0.44, 0.44).rank = Rank::Hero;
            if d.workers > 0 {
                b.chop(-0.3, 0.42, false);
            }
            b.mark(MarkKind::Wood, 0.0, -0.78, false);
        }
        WoodRung::Coppice => {
            b.decal("chips", -0.46, -0.22 + back, 0.6, 1.0);
            let standing = (COPPICE_CORNER.len() as f32 * left).ceil() as usize;
            for (i, (x, y)) in COPPICE_CORNER.into_iter().enumerate() {
                let up = i < standing;
                if b.on_the_wonder(x, y + back) {
                    continue;
                }
                let kind = if up { "coppice" } else { "stumps" };
                b.prop(kind, x, y + back, if up { 0.32 } else { 0.2 }).sways = up;
            }
            b.built("logs", -0.6, 0.02 + back, 0.26).rank = Rank::Hero;
            if d.workers > 0 {
                b.chop(-0.34, 0.06 + back, true);
            }
            clear.push((-0.5, -0.18, 0.42));
            b.mark(MarkKind::Wood, -0.5, -0.76 + back, false);
        }
        WoodRung::Felling if alone => {
            b.decal("chips", -0.06, 0.0, 1.0, 1.0);
            let (first, second) = (left > 0.6, left > 0.25);
            let kind = if first {
                trees[trees.len() - 2]
            } else {
                "stumps"
            };
            b.prop(kind, -0.56, -0.22, if first { 0.62 } else { 0.32 })
                .sways = first;
            let kind = if second { trees[0] } else { "stumps" };
            b.prop(kind, 0.52, -0.3, if second { 0.6 } else { 0.32 })
                .sways = second;
            for (x, y, z) in [(-0.12, -0.18, 0.36), (0.3, 0.0, 0.32), (-0.44, 0.14, 0.3)] {
                b.prop("stumps", x, y, z);
            }
            b.built("logs", 0.38, 0.42, 0.44).rank = Rank::Hero;
            let spots = [(-0.04, 0.34, false), (-0.46, 0.46, true)];
            for (x, y, flip) in spots.into_iter().take(crew(d.workers)) {
                b.chop(x, y, flip);
            }
            b.mark(MarkKind::Wood, 0.0, -0.8, false);
        }
        WoodRung::Felling => {
            b.decal("chips", -0.44, -0.22 + back, 0.6, 1.0);
            let up = left > 0.3;
            let kind = if up { trees[0] } else { "stumps" };
            let cut = [
                (kind, -0.64, -0.28, if up { 0.42 } else { 0.26 }, up),
                ("stumps", -0.34, -0.38, 0.24, false),
                ("stumps", -0.36, -0.14, 0.22, false),
            ];
            for (kind, x, y, size, sways) in cut {
                if !b.on_the_wonder(x, y + back) {
                    b.prop(kind, x, y + back, size).sways = sways;
                }
            }
            b.built("logs", -0.58, 0.02 + back, 0.28).rank = Rank::Hero;
            if d.workers > 0 {
                b.chop(-0.3, 0.06 + back, true);
            }
            clear.push((-0.5, -0.18, 0.42));
            b.mark(MarkKind::Wood, -0.56, -0.78 + back, false);
        }
        WoodRung::Deadfall if d.capacity < LEAST_WOOD => {}
        WoodRung::Deadfall if with.camp || with.tilled || with.pen || with.mouth => {
            let kind = trees[b.rng.index(trees.len())];
            let up = left > 0.2;
            let y = b.before_the_wonder(-0.64, -0.4);
            b.prop(
                if up { kind } else { "stumps" },
                -0.64,
                y,
                if up { 0.36 } else { 0.22 },
            )
            .sways = up;
            if d.workers > 0 {
                b.prop("deadfall", -0.56, -0.24, 0.3);
                b.chop(-0.42, -0.2, true);
            }
            clear.push((-0.62, -0.42, 0.24));
            b.mark(MarkKind::Wood, -0.62, -0.78, d.workers == 0);
        }
        WoodRung::Deadfall => wild_wood(b, d, trees, with),
    }
}

fn wild_wood(
    b: &mut Builder,
    d: &Deposit<WoodRung>,
    trees: &'static [&'static str],
    with: &Company,
) {
    let left = d.left();
    let deep = d.capacity >= FOREST;
    let (x0, y0) = (-0.44 + b.rng.jitter(0.12), -0.32 + b.rng.jitter(0.1));
    if d.workers > 0 {
        b.worn_apart(x0, y0 + 0.2, 0.8, 0.9);
    }
    // One share of the trees comes down for each share of the wood taken.
    let stand = |b: &mut Builder, x: f32, y: f32, gone: bool, size: f32| {
        if b.on_the_wonder(x, y) {
            return;
        }
        let kind = trees[b.rng.index(trees.len())];
        let vary = 0.88 + b.rng.unit() * 0.26;
        if gone {
            b.prop("stumps", x, y, 0.3);
        } else {
            b.tree(kind, x, y, size * vary);
        }
    };
    if deep {
        if left < 0.75 {
            b.decal("chips", 0.0, 0.0, 1.02, (1.25 - left * 1.25).min(1.0));
        }
        let count = FOREST_SPOTS.len() as f32;
        for (i, (x, y)) in FOREST_SPOTS.into_iter().enumerate() {
            // The middle is the herd's when there is one.
            if with.herds > 0 && i == FOREST_SPOTS.len() - 1 {
                continue;
            }
            let (dx, dy) = (b.rng.jitter(0.07), b.rng.jitter(0.05));
            let gone = (i as f32 + 0.5) / count > left + 0.08;
            stand(b, x + dx, y + dy, gone, 0.58);
        }
    } else {
        let count = if d.capacity >= COPSE { 2 } else { 1 };
        let size = if d.capacity < 120.0 { 0.44 } else { 0.54 };
        for i in 0..count {
            let (dx, dy) = (0.26 + b.rng.unit() * 0.1, b.rng.jitter(0.14));
            let gone = (i as f32 + 0.5) / count as f32 > left + 0.15;
            stand(b, x0 + i as f32 * dx, y0 - i as f32 * dy, gone, size);
        }
    }
    if d.workers > 0 {
        b.prop("deadfall", x0 - 0.12, y0 + 0.16, 0.34);
        b.chop(x0 + 0.06, y0 + 0.34, true);
    }
    // A wonder can leave no room for any of it, and then there is nothing to name.
    if b.out.props.len() == b.begun {
        return;
    }
    let top = if deep { -0.86 } else { y0 - 0.62 };
    b.mark(
        MarkKind::Wood,
        x0 + 0.1,
        top,
        d.capacity < NAMED_WOOD && d.workers == 0,
    );
}

/// The most herds one hex draws. The caller says how many more there are.
pub const MOST_HERDS: usize = 3;

fn herds(b: &mut Builder, h: &HexInput, with: &Company, clear: &mut Vec<(f32, f32, f32)>) {
    let known: Vec<(usize, &HerdInput, &'static Beast)> = h
        .herds
        .iter()
        .enumerate()
        .filter_map(|(i, herd)| beast_for(&herd.species).map(|beast| (i, herd, beast)))
        .take(MOST_HERDS)
        .collect();
    let several = known.len() > 1;
    let kept = known.iter().any(|k| k.1.keep != Keep::Wild);
    let crowded = with.camp || with.built_wood || with.built_stone || with.tilled;
    let yards = if with.camps { YARD_AMONG_CAMPS } else { YARD };
    for (place, (index, herd, beast)) in known.iter().enumerate() {
        let coin = if b.rng.coin() { 1.0 } else { -1.0 };
        let yard = yards[place];
        let side = if with.camp {
            -yard.0.signum()
        } else if with.grows {
            -1.0
        } else {
            0.0
        };
        let hunted = herd.keep == Keep::Wild && herd.workers > 0;
        let (cx, cy) = match (known.len(), place) {
            _ if with.camp => yard,
            (1, _) if herd.keep == Keep::Penned => (0.0, 0.1),
            (1, _) if with.grows => (0.0, -0.1),
            (1, _) => (0.0, 0.08),
            (2, 0) => (-0.38, -0.02),
            (2, _) => (0.38, -0.02),
            (_, 0) => (-0.42, -0.24),
            (_, 1) => (0.42, -0.24),
            _ => (0.0, 0.26),
        };
        // Rock does not make way for hunters, so they come at the herd from its clear side.
        let blocked = |side: f32| {
            HUNTERS.iter().any(|(_, dx, dy)| {
                let (x, y) = (cx + side * dx, cy + dy);
                let mut rock = b.out.props.iter().filter(|p| p.fixed);
                rock.any(|p| hides(p, (x, y), HUNTER_BACK))
            })
        };
        let side = match side {
            s if s != 0.0 => s,
            _ if blocked(coin) => -coin,
            _ => coin,
        };
        let mut most = beast.most;
        let mut size = beast.size;
        let area = match herd.keep {
            _ if with.camp => YARD_AREA,
            Keep::Penned if several => [0.3, -0.12, 0.2],
            Keep::Penned => [0.5, -0.34, 0.36],
            _ if several => [0.27, -0.2, 0.24],
            _ if crowded => [0.34, -0.16, 0.22],
            Keep::Tamed => [0.46, -0.2, 0.3],
            Keep::Wild if hunted => [0.38, -0.24, 0.28],
            Keep::Wild => [0.5, -0.24, 0.28],
        };
        if crowded || several {
            most = most.min(4);
        }
        if with.camp {
            most = 3;
            size *= IN_CAMP;
        }
        if herd.keep != Keep::Wild {
            most = most.min(6);
            size *= KEPT;
        }
        if herd.keep == Keep::Tamed {
            b.worn(
                cx,
                cy + 0.1,
                if several || crowded { 0.7 } else { 1.0 },
                0.9,
            );
        }
        if hunted {
            b.worn(cx + side * 0.6, cy + 0.2, 0.55, 0.9);
            for (name, dx, dy) in HUNTERS.into_iter().take(crew(herd.workers)) {
                let still = b.atlas.still(name);
                let (x, y) = b.spot((cx + side * dx, cy + dy));
                b.act(Act::Hunt(still), x, y, side > 0.0);
            }
        }
        if herd.keep != Keep::Wild && herd.workers > 0 {
            let (x, y) = match herd.keep {
                _ if with.camp => (cx + side * 0.32, cy + 0.2),
                Keep::Penned => (cx - 0.3, 0.66),
                _ => (cx + 0.5, cy + 0.36),
            };
            b.work("herder", x, y, true);
        }
        if crowded || with.pen {
            clear.push((cx, cy, 0.4));
        }
        b.out.herds.push(HerdSpec {
            id: herd.id.clone(),
            beast,
            x: cx - if hunted { side * 0.24 } else { 0.0 },
            y: cy,
            count: drawn_head(herd.head).min(most),
            size,
            area,
            busy: hunted || herd.keep != Keep::Wild,
            seed: name_seed(&herd.id),
        });
        let over = if with.camp { 0.44 } else { 0.66 };
        b.mark(MarkKind::Herd(*index), cx, cy - over, false);
    }
    // The rest of a big pen: a few of the same herd on each of its other tiles.
    if let Some((species, head)) = h.pen.as_ref().and_then(|p| p.grazing.as_ref()) {
        if let (false, Some(beast)) = (kept, beast_for(species)) {
            let (x, y, area) = if with.camp {
                let (x, y) = yards[known.len().min(MOST_HERDS - 1)];
                (x, y, YARD_AREA)
            } else {
                (0.0, 0.08, [0.42, -0.26, 0.26])
            };
            b.out.herds.push(HerdSpec {
                id: format!("{species}@{},{}", h.col, h.row),
                beast,
                x,
                y,
                count: drawn_head(*head).min(3),
                size: beast.size * KEPT,
                area,
                busy: false,
                seed: b.seed,
            });
            if crowded {
                clear.push((0.0, 0.08, 0.4));
            }
        }
    }
}

/// The pen's fence, set just inside the hex edge so it never crosses into the neighbour.
const FENCE_AT: f32 = 0.93;
const FENCE_SIZE: f32 = 0.44;
/// Lengths of hurdle per slanting edge.
const HURDLES: usize = 2;
/// The two upright edges run straight away from you, so each is one row of end posts seen from the end.
const FENCE_END_SIZE: f32 = 1.21;
/// A pen's grass reaches under its fence.
const PEN_PATCH: f32 = 1.10;
/// The grass laid over a shared edge, so a pen of many hexes is one meadow.
const PEN_BRIDGE: f32 = 0.66;

fn pasture(b: &mut Builder, p: &PenTile, spin: f32) {
    b.decal("pasture", 0.0, 0.0, PEN_PATCH, 1.0).spin = spin;
    let half_width = super::HEX_WIDTH * 0.5;
    let corner = |i: usize| -> (f32, f32) {
        let (x, y) = [
            (half_width, 0.5),
            (0.0, 1.0),
            (-half_width, 0.5),
            (-half_width, -0.5),
            (0.0, -1.0),
            (half_width, -0.5),
        ][i % SIDES];
        (x * FENCE_AT, y * FENCE_AT)
    };
    for (i, side) in ALL_SIDES.into_iter().enumerate() {
        // Edge `i` runs from corner `i - 1` to corner `i`, clockwise from the east.
        let (from, to) = (corner(i + SIDES - 1), corner(i));
        if p.fence & (1 << i) == 0 {
            let (x, y) = ((from.0 + to.0) * 0.5, (from.1 + to.1) * 0.5);
            b.decal("pasture", x / FENCE_AT, y / FENCE_AT, PEN_BRIDGE, 1.0);
            continue;
        }
        if matches!(side, Side::East | Side::West) {
            let row = b.built("fence_end", from.0, from.1.max(to.1), FENCE_END_SIZE);
            row.rank = Rank::Fence;
            row.flip = side == Side::East;
            continue;
        }
        for k in 0..HURDLES {
            let at = |f: f32| (from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f);
            let (s, e) = (
                at(k as f32 / HURDLES as f32),
                at((k + 1) as f32 / HURDLES as f32),
            );
            let foot = s.1.max(e.1);
            let hurdle = b.built("fence2", (s.0 + e.0) * 0.5, foot, FENCE_SIZE);
            hurdle.rank = Rank::Fence;
            hurdle.flip = !matches!(side, Side::NorthWest | Side::SouthEast);
            hurdle.lift = (s.1 + e.1) * 0.5 - foot;
        }
    }
}

/// Which sides of each tile of a pen are its outside.
pub fn fence_sides(col: i32, row: i32, inside: impl Fn(i32, i32) -> bool) -> u8 {
    (0..SIDES)
        .filter(|side| {
            let (c, r) = neighbour(col, row, *side);
            !inside(c, r)
        })
        .fold(0, |mask, side| mask | 1 << side)
}

fn plants(b: &mut Builder, p: &Plants, with: &Company, spin: f32, clear: &[(f32, f32, f32)]) {
    let (lead, second) = lead_of(p);
    let wonder = b.wonder;
    let free = |x: f32, y: f32| {
        !wonder.is_some_and(|w| covers(w, x, y))
            && clear
                .iter()
                .all(|(cx, cy, r)| (x - cx).hypot((y - cy) * 1.2) >= *r)
    };
    match p.rung {
        PlantRung::Farm => {
            farm(b, p, lead, spin, &free);
            b.mark(
                MarkKind::Plants,
                0.0,
                if with.camp { 0.5 } else { -0.5 },
                false,
            );
        }
        PlantRung::Tended => tended(b, p, lead, second, with, &free),
        PlantRung::Wild => gathering_ground(b, p, lead, second, with, &free),
    }
}

fn farm(
    b: &mut Builder,
    p: &Plants,
    lead: &'static str,
    spin: f32,
    free: &dyn Fn(f32, f32) -> bool,
) {
    let cereal = CEREALS.contains(&lead);
    if cereal {
        for _ in 0..1 + b.rng.index(3) {
            let (x, y) = (-0.5 + b.rng.unit(), 0.44 + b.rng.unit() * 0.18);
            if free(x, y) {
                b.prop("sheaves", x, y, 0.24);
            }
        }
    } else if lead == HAY {
        for (x, y) in [(-0.1, 0.02), (0.4, 0.2), (-0.44, 0.36), (0.1, 0.5)] {
            let (dx, dy) = (b.rng.jitter(0.06), b.rng.jitter(0.05));
            if free(x, y) {
                b.built("haystack", x + dx, y + dy, 0.32);
            }
        }
    } else {
        // Plants follow the furrows, and stop short of anything else standing on the hex.
        let tree = TREES.contains(&lead);
        let (gap_u, gap_v, size) = if tree {
            (0.46, 0.44, 0.4)
        } else {
            (0.27, 0.3, 0.27)
        };
        let (sin, cos) = (spin - FURROW).sin_cos();
        let mut planted = 0;
        let mut v = -0.75;
        while v <= 0.76 {
            let mut u = -0.78;
            while u <= 0.8 {
                let (x, y) = (u * cos - v * sin, u * sin + v * cos + 0.08);
                if hex_distance(x, y - 0.06) <= CROP_EDGE && free(x, y) {
                    let grown = (planted as f32 * EVEN).fract() <= p.fill + 0.05;
                    planted += 1;
                    if grown {
                        b.tree(lead, x, y, size);
                    }
                }
                u += gap_u;
            }
            v += gap_v;
        }
    }
    let spots = [(0.44, 0.4), (-0.5, 0.3), (0.1, 0.62)];
    let first = b.rng.index(spots.len());
    let mut hands = crew(p.workers).min(2);
    for i in 0..spots.len() {
        let (x, y) = spots[(first + i) % spots.len()];
        if hands > 0 && free(x, y) {
            b.work("hoe", x, y, x > 0.0);
            hands -= 1;
        }
    }
}

fn tended(
    b: &mut Builder,
    p: &Plants,
    lead: &'static str,
    second: Option<&'static str>,
    with: &Company,
    free: &dyn Fn(f32, f32) -> bool,
) {
    let shared = with.camp || with.herds > 0 || with.pen;
    if lead == HAY {
        b.worn(0.3, 0.36, 0.6, 0.9);
        for (x, y) in HAY_ROWS {
            let (dx, dy) = (b.rng.jitter(0.05), b.rng.jitter(0.04));
            if free(x, y) {
                b.tree(HAY, x + dx, y + dy, 0.36);
            }
        }
        for (x, y) in [(0.26, 0.26), (0.52, 0.4), (-0.06, 0.5)] {
            if free(x, y) {
                b.built("haystack", x, y, 0.34);
            }
        }
    } else {
        let rows: &[(f32, f32)] = if shared { &GARDEN_FRONT } else { &GARDEN_ROWS };
        let tree = TREES.contains(&lead);
        for (i, (x, y)) in rows.iter().enumerate() {
            let up = i as f32 / (rows.len() as f32) < p.fill + 0.15;
            if !up || !(free(*x, *y) || shared) || (tree && i % 2 == 1) {
                continue;
            }
            let kind = if i == 3 { second.unwrap_or(lead) } else { lead };
            let size = if tree { 0.46 } else { 0.33 };
            b.tree(kind, *x, *y, size).sways = !ROOTED.contains(&kind);
        }
    }
    let spots = if with.camps {
        BESIDE_THE_FRONT_CAMP
    } else {
        [(-0.26, 0.64), (0.5, 0.62)]
    };
    for (i, (x, y)) in spots.into_iter().take(crew(p.workers)).enumerate() {
        b.work(if i == 0 { "hoe" } else { "gather" }, x, y, x > 0.0);
    }
    b.mark(
        MarkKind::Plants,
        0.0,
        if shared { 0.1 } else { -0.5 },
        false,
    );
}

fn gathering_ground(
    b: &mut Builder,
    p: &Plants,
    lead: &'static str,
    second: Option<&'static str>,
    with: &Company,
    free: &dyn Fn(f32, f32) -> bool,
) {
    let stand = &STANDS[b.rng.index(STANDS.len())];
    let spots: &[(f32, f32)] = if with.camp { &DOORSTEP } else { stand };
    let small = if with.camp { 0.72 } else { 1.0 };
    let wild = if lead == "emmer" { "emmerwild" } else { lead };
    let lead_size = |s: &str| if TREES.contains(&s) { 0.5 } else { 0.44 };
    if p.workers > 0 {
        b.worn(0.5, 0.42, 0.5, 0.9);
    }
    if p.fill < 0.6 {
        b.worn(0.0, 0.36, 0.95, 1.0 - p.fill);
    }
    let count = spots.len() as f32;
    for (i, (x, y)) in spots.iter().enumerate() {
        let (dx, dy) = (b.rng.jitter(0.05), b.rng.jitter(0.04));
        let vary = 0.8 + b.rng.unit() * 0.36;
        let kind = if i == 4 { second.unwrap_or(wild) } else { wild };
        let size = lead_size(kind) * vary * small;
        if !with.camp && !free(*x, *y) {
            continue;
        }
        let gone = i > 0 && (i as f32 + 0.5) / count > p.fill + 0.1;
        if gone {
            // Cut stubs, so "used up" never looks like "nothing here".
            if p.fill < 0.6 {
                let stub = b.prop(kind, x + dx, y + dy, size * 0.7);
                stub.squeeze = (1.0, 0.32);
                stub.shade = 0.62;
            }
            continue;
        }
        let q = b.tree(kind, x + dx, y + dy, size);
        q.sways = !ROOTED.contains(&kind);
        if i == 0 {
            q.rank = Rank::Hero;
        }
    }
    let spots = if with.camps {
        BESIDE_THE_FRONT_CAMP
    } else if with.herds > 0 || with.camp {
        [(0.5, 0.56), (0.3, 0.72)]
    } else {
        [(0.42, 0.5), (-0.7, 0.34)]
    };
    for (i, (x, y)) in spots.into_iter().take(crew(p.workers)).enumerate() {
        b.work(if i == 0 { "gather" } else { "gather2" }, x, y, x > 0.0);
    }
    b.mark(
        MarkKind::Plants,
        0.0,
        if with.camp { 0.4 } else { -0.16 },
        false,
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex() -> HexInput {
        HexInput {
            col: 12,
            row: 7,
            seen: true,
            ..Default::default()
        }
    }

    fn plants(rung: PlantRung, fill: f32) -> Option<Plants> {
        Some(Plants {
            species: vec!["berry_scrub".into(), "wild_tubers".into()],
            fill,
            rung,
            workers: 4,
        })
    }

    fn herd(id: &str, species: &str, keep: Keep) -> HerdInput {
        HerdInput {
            id: id.into(),
            species: species.into(),
            head: 40.0,
            keep,
            workers: 0,
        }
    }

    #[test]
    fn every_plant_and_beast_named_here_is_painted() {
        let atlas = Atlas::bundled();
        for (_, sprite) in PLANTS {
            assert!(atlas.has_still(sprite), "{sprite}");
        }
        for beast in BEASTS {
            for name in beast.sprites {
                assert!(atlas.has_still(name), "{name}");
                if !beast.swims {
                    assert!(atlas.walker(name).stride(1.0) > 0.0, "{name} cannot walk");
                }
            }
        }
    }

    /// Walks every rung of every branch, in company and alone, so a name the atlas does not hold
    /// (`Atlas::still` panics) cannot ship.
    #[test]
    fn every_combination_of_things_on_a_hex_composes() {
        let atlas = Atlas::bundled();
        let camps = [
            None,
            Some(CampSize::Nomadic),
            Some(CampSize::Camp),
            Some(CampSize::Village),
            Some(CampSize::Town),
            Some(CampSize::City),
        ];
        let rungs = [
            None,
            plants(PlantRung::Wild, 0.4),
            plants(PlantRung::Tended, 0.9),
            plants(PlantRung::Farm, 0.7),
        ];
        let woods = [
            None,
            Some(WoodRung::Deadfall),
            Some(WoodRung::Felling),
            Some(WoodRung::Coppice),
        ];
        let stones = [None, Some(StoneRung::Gathering), Some(StoneRung::Quarry)];
        for camp in camps {
            for plants in &rungs {
                for wood in woods {
                    for stone in stones {
                        for capacity in [120.0, 300.0, 900.0, 2500.0] {
                            for (herds, mouth) in (0..=4).flat_map(|n| MOUTH_STATES.map(|m| (n, m)))
                            {
                                let h = HexInput {
                                    camp,
                                    mouth,
                                    plants: plants.clone(),
                                    wood: wood.map(|rung| Deposit {
                                        capacity,
                                        stock: capacity * 0.3,
                                        rung,
                                        workers: 7,
                                    }),
                                    stone: stone.map(|rung| Deposit {
                                        capacity,
                                        stock: capacity,
                                        rung,
                                        workers: 7,
                                    }),
                                    herds: (0..herds)
                                        .map(|i| herd(&format!("h{i}"), "deer", Keep::Wild))
                                        .collect(),
                                    ..hex()
                                };
                                let s = compose(&h, &atlas);
                                let named = |k| s.marks.iter().any(|m| m.kind == k);
                                assert_eq!(named(MarkKind::Plants), plants.is_some());
                                assert_eq!(named(MarkKind::Wood), wood.is_some());
                                assert_eq!(named(MarkKind::Stone), stone.is_some());
                                assert_eq!(s.herds.len(), herds.min(MOST_HERDS));
                                assert_eq!(mouths(&s, &atlas), usize::from(mouth.is_some()));
                            }
                        }
                    }
                }
            }
        }
    }

    const MOUTH_STATES: [Option<Mouth>; 3] = [None, Some(Mouth::Cave), Some(Mouth::Sinkhole)];

    fn mouths(s: &Scene, atlas: &Atlas) -> usize {
        let stills = MOUTHS.map(|n| atlas.still(n));
        s.props.iter().filter(|p| stills.contains(&p.still)).count()
    }

    fn open_at(mouth: Mouth) -> HexInput {
        HexInput {
            mouth: Some(mouth),
            ..hex()
        }
    }

    fn rock(rung: StoneRung, capacity: f32, workers: u32) -> Option<Deposit<StoneRung>> {
        Some(Deposit {
            capacity,
            stock: capacity,
            rung,
            workers,
        })
    }

    #[test]
    fn a_bare_cavern_or_sinkhole_draws_one_opening_in_the_middle_and_no_other_hex_does() {
        let atlas = Atlas::bundled();
        for (mouth, spot) in [(Mouth::Cave, CAVE_ALONE), (Mouth::Sinkhole, PIT_ALONE)] {
            let s = compose(&open_at(mouth), &atlas);
            assert_eq!((mouths(&s, &atlas), s.props.len()), (1, 1));
            let p = s.props[0];
            assert_eq!((p.x, p.y, p.size), spot);
            assert!(p.fixed && p.rank == Rank::Hero);
        }
        assert_eq!(mouths(&compose(&hex(), &atlas), &atlas), 0);
    }

    #[test]
    fn a_cavern_or_sinkhole_in_company_keeps_one_opening_at_the_back() {
        let atlas = Atlas::bundled();
        for mouth in [Mouth::Cave, Mouth::Sinkhole] {
            let open = open_at(mouth);
            let camp = HexInput {
                camp: Some(CampSize::Town),
                ..open.clone()
            };
            let shared = HexInput {
                beside: vec![
                    CampInput {
                        size: CampSize::Camp,
                        rack: false
                    };
                    2
                ],
                ..camp.clone()
            };
            let pen = HexInput {
                pen: Some(PenTile {
                    fence: 0b11,
                    grazing: Some(("goat".into(), 20.0)),
                }),
                ..open.clone()
            };
            let farm = HexInput {
                plants: plants(PlantRung::Farm, 1.0),
                ..open.clone()
            };
            let store = HexInput {
                granary: true,
                ..open.clone()
            };
            let herded = HexInput {
                herds: vec![herd("a", "deer", Keep::Wild)],
                ..open.clone()
            };
            let sacred = HexInput {
                sacred: Some(Sacred::Offerings),
                ..open.clone()
            };
            for h in [camp, shared, pen, farm, store, herded, sacred] {
                let s = compose(&h, &atlas);
                assert_eq!(mouths(&s, &atlas), 1, "{h:?}");
                let stills = MOUTHS.map(|n| atlas.still(n));
                let p = s.props.iter().find(|p| stills.contains(&p.still)).unwrap();
                assert!(p.y < 0.0 && p.size < PIT_ALONE.2, "{h:?}");
            }
        }
    }

    #[test]
    fn a_wonder_takes_the_openings_place() {
        let atlas = Atlas::bundled();
        for mouth in [Mouth::Cave, Mouth::Sinkhole] {
            for wonder in [Wonder::GreatPeak, Wonder::VerdantBasin] {
                let h = HexInput {
                    wonder: Some(wonder),
                    ..open_at(mouth)
                };
                assert_eq!(mouths(&compose(&h, &atlas), &atlas), 0);
            }
        }
    }

    /// The cave is the rock: with nobody digging no other rock is drawn, and the Stone mark hangs on the cave
    /// wherever the hex would have had one. By a sinkhole the rock is drawn as on any ground.
    #[test]
    fn a_cave_is_the_only_untouched_rock_on_its_hex_and_a_sinkhole_leaves_the_rock() {
        let atlas = Atlas::bundled();
        for col in 0..50 {
            for capacity in [50.0, 120.0, 900.0, 2500.0] {
                let drawn = |mouth| {
                    let h = HexInput {
                        col,
                        mouth,
                        stone: rock(StoneRung::Gathering, capacity, 0),
                        ..hex()
                    };
                    let s = compose(&h, &atlas);
                    let marked = s.marks.iter().any(|m| m.kind == MarkKind::Stone);
                    (s.props.len(), marked)
                };
                let (plain, cave, pit) = (
                    drawn(None),
                    drawn(Some(Mouth::Cave)),
                    drawn(Some(Mouth::Sinkhole)),
                );
                assert_eq!(cave, (1, plain.1), "{capacity}");
                assert_eq!(pit, (plain.0 + 1, plain.1), "{capacity}");
            }
        }
        // A crew's digging is drawn as ever, beside the cave.
        let h = HexInput {
            stone: rock(StoneRung::Gathering, 900.0, 6),
            ..open_at(Mouth::Cave)
        };
        let s = compose(&h, &atlas);
        assert_eq!(mouths(&s, &atlas), 1);
        assert_eq!(s.actors.len(), 3);
    }

    /// Who or what is on this scene's pit: props, people, the fire and the ground herds stand about on.
    fn on_the_pit(s: &Scene, atlas: &Atlas) -> Vec<String> {
        let still = atlas.still(SINKHOLE);
        let pit = painted(s.props.iter().find(|p| p.still == still).expect("a pit"));
        let props = s
            .props
            .iter()
            .filter(|p| p.still != still && p.rank != Rank::Fence && prop_stands_on(pit, p))
            .map(|p| format!("prop {} at {:.2},{:.2}", p.still.index, p.x, p.y));
        let people = s
            .actors
            .iter()
            .filter(|a| a.act.needs_behind().is_some() || matches!(a.act, Act::Fire))
            .filter(|a| stands_on(pit, (a.x, a.y), FEET_REACH))
            .map(|a| format!("actor at {:.2},{:.2}", a.x, a.y));
        let herds = s
            .herds
            .iter()
            .filter(|h| herd_stands_on(pit, h, (h.x, h.y)))
            .map(|h| format!("herd at {:.2},{:.2}", h.x, h.y));
        props.chain(people).chain(herds).collect()
    }

    #[test]
    fn nobody_and_nothing_stands_on_a_sinkhole() {
        let atlas = Atlas::bundled();
        let mut hexes: Vec<HexInput> = every_camp_with_deposits();
        hexes.extend(store_contexts());
        hexes.retain(|h| h.mouth == Some(Mouth::Sinkhole));
        for base in hexes.clone() {
            hexes.extend(every_store_state(&base));
        }
        for base in store_contexts() {
            for rung in [PlantRung::Wild, PlantRung::Tended, PlantRung::Farm] {
                for keep in [Keep::Wild, Keep::Tamed] {
                    hexes.push(HexInput {
                        mouth: Some(Mouth::Sinkhole),
                        plants: plants(rung, 1.0),
                        sacred: Some(Sacred::Offerings),
                        herds: (0..MOST_HERDS)
                            .map(|i| HerdInput {
                                workers: 5,
                                ..herd(&format!("h{i}"), "deer", keep)
                            })
                            .collect(),
                        ..base.clone()
                    });
                }
            }
        }
        let mut failures: Vec<String> = Vec::new();
        for h in &hexes {
            for what in on_the_pit(&compose(h, &atlas), &atlas) {
                failures.push(format!(
                    "{what}: camp {:?}+{} wood {:?} stone {:?}",
                    h.camp,
                    h.beside.len(),
                    h.wood.map(|d| d.rung),
                    h.stone.map(|d| d.rung)
                ));
            }
        }
        failures.sort();
        failures.dedup();
        assert!(
            failures.is_empty(),
            "{} on the pit\n{}",
            failures.len(),
            failures
                .iter()
                .take(20)
                .cloned()
                .collect::<Vec<_>>()
                .join("\n")
        );
    }

    /// A sinkhole moves no building, so smoke still leaves the chimney it is painted with.
    #[test]
    fn a_sinkhole_moves_no_building() {
        let atlas = Atlas::bundled();
        let buildings: Vec<Still> = HOUSES
            .iter()
            .chain(LARGE.iter())
            .map(|n| atlas.still(n))
            .collect();
        let stand = |h: &HexInput| {
            compose(h, &atlas)
                .props
                .iter()
                .filter(|p| buildings.contains(&p.still))
                .map(|p| (p.x, p.y))
                .collect::<Vec<_>>()
        };
        for h in store_contexts() {
            if h.mouth == Some(Mouth::Sinkhole) {
                let plain = HexInput {
                    mouth: None,
                    ..h.clone()
                };
                assert_eq!(stand(&h), stand(&plain), "{h:?}");
            }
        }
    }

    /// The promise the old icons kept and this must too: standing on a farm hides nobody.
    #[test]
    fn a_farmed_hex_still_shows_the_wild_herd_the_wood_and_the_stone_on_it() {
        let atlas = Atlas::bundled();
        let h = HexInput {
            plants: plants(PlantRung::Farm, 1.0),
            wood: Some(Deposit {
                capacity: 300.0,
                stock: 300.0,
                rung: WoodRung::Deadfall,
                workers: 0,
            }),
            stone: Some(Deposit {
                capacity: 900.0,
                stock: 900.0,
                rung: StoneRung::Quarry,
                workers: 2,
            }),
            herds: vec![herd("a", "boar", Keep::Wild)],
            ..hex()
        };
        let s = compose(&h, &atlas);
        assert_eq!(s.marks.len(), 4);
        assert_eq!(s.herds.len(), 1);
        let quarry = atlas.still("quarry");
        assert!(s.props.iter().any(|p| p.still == quarry));
    }

    /// Rocky country is mostly bare ground, and one crew on it brings out the whole face.
    #[test]
    fn rock_is_drawn_on_rocky_ground_only_where_someone_works_it() {
        let atlas = Atlas::bundled();
        let props = |col, capacity, workers| {
            let h = HexInput {
                col,
                stone: Some(Deposit {
                    capacity,
                    stock: capacity,
                    rung: StoneRung::Gathering,
                    workers,
                }),
                ..hex()
            };
            let seen_far_out = |p: &&Prop| p.rank == Rank::Hero;
            compose(&h, &atlas)
                .props
                .iter()
                .filter(seen_far_out)
                .count()
        };
        const HEXES: i32 = 500;
        let shown = |capacity, workers| {
            (0..HEXES)
                .filter(|c| props(*c, capacity, workers) > 0)
                .count()
        };
        let bare = shown(2200.0, 0);
        assert!((60..=140).contains(&bare), "{bare} of {HEXES} have rock");
        assert_eq!(shown(2200.0, 2), HEXES as usize);
        assert_eq!(shown(900.0, 0), HEXES as usize, "boulders stay on hills");
    }

    /// A village has a standing stone only where one was raised.
    #[test]
    fn a_sacred_place_is_drawn_once_wherever_it_is() {
        let atlas = Atlas::bundled();
        let camps = [
            None,
            Some(CampSize::Nomadic),
            Some(CampSize::Village),
            Some(CampSize::City),
        ];
        for camp in camps {
            for sacred in [None, Some(Sacred::Offerings), Some(Sacred::Monument)] {
                for rung in [None, Some(PlantRung::Wild), Some(PlantRung::Farm)] {
                    let h = HexInput {
                        camp,
                        sacred,
                        plants: rung.and_then(|r| plants(r, 1.0)),
                        ..hex()
                    };
                    let s = compose(&h, &atlas);
                    let drawn = |name| {
                        let still = atlas.still(name);
                        s.props.iter().filter(|p| p.still == still).count()
                    };
                    let is = |kind| usize::from(sacred == Some(kind));
                    assert_eq!(drawn("offerings"), is(Sacred::Offerings));
                    assert_eq!(drawn("monument"), is(Sacred::Monument));
                    let named = |m: &&Mark| matches!(m.kind, MarkKind::Sacred(_));
                    let marks = s.marks.iter().filter(named).count();
                    assert_eq!(marks, usize::from(sacred.is_some()));
                }
            }
        }
    }

    /// Whatever else is there, no camp is dropped, and each stands where its name is hung.
    #[test]
    fn bands_that_share_a_hex_have_a_camp_each() {
        let atlas = Atlas::bundled();
        let sizes = [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ];
        let wonders = [None, Some(Wonder::GreatPeak), Some(Wonder::VerdantBasin)];
        for (size, wonder) in sizes.into_iter().flat_map(|s| wonders.map(|w| (s, w))) {
            for others in 1..MOST_CAMPS {
                for kept in 0..=MOST_HERDS {
                    let h = HexInput {
                        camp: Some(size),
                        beside: vec![CampInput { size, rack: true }; others],
                        wonder,
                        granary: true,
                        sacred: Some(Sacred::Offerings),
                        herds: (0..kept)
                            .map(|i| herd(&format!("h{i}"), "goat", Keep::Tamed))
                            .collect(),
                        ..hex()
                    };
                    let s = compose(&h, &atlas);
                    // Each camp stands round the place its name is hung from, fire or no fire.
                    let at = camp_places(1 + others);
                    let rack = atlas.still("rack");
                    assert_eq!(s.props.iter().filter(|p| p.still == rack).count(), others);
                    for (x, y) in at {
                        let near = |p: &&Prop| p.fixed && (p.x - x).hypot(p.y - y) < 0.35;
                        assert!(s.props.iter().filter(near).count() >= 2, "{size:?}");
                    }
                }
            }
        }
    }

    #[test]
    fn a_rack_or_granary_is_drawn_only_once_built() {
        let atlas = Atlas::bundled();
        let camps = [
            None,
            Some(CampSize::Nomadic),
            Some(CampSize::Camp),
            Some(CampSize::Village),
            Some(CampSize::Town),
            Some(CampSize::City),
        ];
        let wonders = [None, Some(Wonder::GreatPeak), Some(Wonder::VerdantBasin)];
        for camp in camps {
            for wonder in wonders {
                for kept in 0..=MOST_HERDS {
                    for (rack, granary) in
                        [(false, false), (true, false), (false, true), (true, true)]
                    {
                        let h = HexInput {
                            camp,
                            wonder,
                            rack,
                            granary,
                            herds: (0..kept)
                                .map(|i| herd(&format!("h{i}"), "goat", Keep::Tamed))
                                .collect(),
                            ..hex()
                        };
                        let s = compose(&h, &atlas);
                        let drawn = |name| {
                            let still = atlas.still(name);
                            s.props.iter().filter(|p| p.still == still).count()
                        };
                        assert_eq!(drawn("rack"), usize::from(rack && camp.is_some()));
                        assert_eq!(drawn("granary"), usize::from(granary));
                    }
                }
            }
        }
    }

    /// Every context the stores can stand in: no camp, each camp size, and two or three bands sharing the hex.
    fn store_contexts() -> Vec<HexInput> {
        let sizes = [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ];
        let mut out = vec![hex()];
        for size in sizes {
            out.push(HexInput {
                camp: Some(size),
                rack: true,
                ..hex()
            });
            for others in 1..MOST_CAMPS {
                out.push(HexInput {
                    camp: Some(size),
                    rack: true,
                    beside: vec![CampInput { size, rack: true }; others],
                    ..hex()
                });
            }
        }
        let open: Vec<HexInput> = out
            .iter()
            .flat_map(|h| {
                [Mouth::Cave, Mouth::Sinkhole].map(|m| HexInput {
                    mouth: Some(m),
                    ..h.clone()
                })
            })
            .collect();
        out.extend(open);
        out
    }

    fn stand(a: &Prop, b: &Prop) -> bool {
        let reach = STORE_CLEAR * (a.size + b.size);
        (a.x - b.x).abs() < reach && (a.y - b.y).abs() < reach
    }

    /// How close two buildings may stand, in hex radii per unit of their sizes added: nearer than this they run together.
    const STORE_CLEAR: f32 = 0.2;

    const STORE_STILLS: [&str; 6] = [
        "storage_pit",
        "pit_dug",
        "granary",
        "granary_frame",
        "storehouse",
        "storehouse_frame",
    ];

    /// What may cover a store on this hex: every building and sacred place, the camps' names and food dots, and the fires.
    fn covers_of(h: &HexInput, atlas: &Atlas) -> Vec<Area> {
        let bare = HexInput {
            herds: Vec::new(),
            plants: None,
            wood: None,
            stone: None,
            ..h.clone()
        };
        let s = compose(&bare, atlas);
        let stores = STORE_STILLS.map(|n| atlas.still(n));
        let mut out: Vec<Area> = s
            .props
            .iter()
            .filter(|p| p.fixed && !stores.contains(&p.still))
            .map(painted)
            .collect();
        for a in s.actors.iter().filter(|a| matches!(a.act, Act::Fire)) {
            out.push((
                a.x - FIRE_HALF,
                a.y - FIRE_HEIGHT,
                a.x + FIRE_HALF,
                a.y + FIRE_SOOT,
            ));
        }
        if let Some(size) = h.camp {
            let _ = size;
            let places = camp_places(1 + h.beside.len());
            for (cx, cy) in places {
                let (dx, dy, r) = DOT_AT;
                out.push((cx + dx - r, cy + dy - r, cx + dx + r, cy + dy + r));
                out.push(pill_under(*cx, *cy));
            }
        }
        out
    }

    /// The most of a store's picture that a building, name or food dot hides in any hex of its kind.
    const STORE_HIDDEN_AT_MOST: f32 = 0.25;

    /// Every deposit a hex can hold: each wood and stone rung at every tier of what is there, with and without hands, fresh and
    /// worked down, alone or both on one hex.
    fn deposit_hexes(camp: Option<CampSize>) -> Vec<HexInput> {
        MOUTH_STATES
            .into_iter()
            .flat_map(|m| deposit_hexes_on(camp, m))
            .collect()
    }

    fn deposit_hexes_on(camp: Option<CampSize>, mouth: Option<Mouth>) -> Vec<HexInput> {
        let capacities = [95.0, 300.0, 600.0, 1300.0, 2100.0];
        let mut out = Vec::new();
        for seed in 0..DEPOSIT_SEEDS {
            for wood in [
                None,
                Some(WoodRung::Deadfall),
                Some(WoodRung::Felling),
                Some(WoodRung::Coppice),
            ] {
                for stone in [None, Some(StoneRung::Gathering), Some(StoneRung::Quarry)] {
                    if wood.is_none() && stone.is_none() {
                        continue;
                    }
                    for capacity in capacities {
                        for (workers, left) in [
                            (0, 1.0),
                            (WORK_STORE_CREW, 1.0),
                            (0, 0.2),
                            (WORK_STORE_CREW, 0.2),
                        ] {
                            out.push(HexInput {
                                col: seed * 3,
                                row: seed,
                                camp,
                                mouth,
                                wood: wood.map(|rung| Deposit {
                                    capacity,
                                    stock: capacity * left,
                                    rung,
                                    workers,
                                }),
                                stone: stone.map(|rung| Deposit {
                                    capacity,
                                    stock: capacity * left,
                                    rung,
                                    workers,
                                }),
                                ..hex()
                            });
                        }
                    }
                }
            }
        }
        out
    }

    const DEPOSIT_SEEDS: i32 = 8;

    /// The deposits' hexes with no camp, and with each size of camp.
    fn every_camp_with_deposits() -> Vec<HexInput> {
        let mut out = deposit_hexes(None);
        for size in [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ] {
            out.extend(deposit_hexes(Some(size)));
        }
        out
    }

    fn every_store_state(h: &HexInput) -> Vec<HexInput> {
        let mut out = Vec::new();
        for (granary, going, pit) in [
            (false, false, None),
            (true, false, None),
            (false, true, None),
            (false, false, Some(Raised::Standing)),
            (false, false, Some(Raised::Going)),
        ] {
            for storehouse in [None, Some(Raised::Standing), Some(Raised::Going)] {
                if (granary || going || pit.is_some() || storehouse.is_some()) || false {
                    out.push(HexInput {
                        granary,
                        granary_going: going,
                        pit,
                        storehouse,
                        ..h.clone()
                    });
                }
            }
        }
        out
    }

    /// What a deposit puts in a store's way on this scene: its own rock and trees, every building, and the people at work.
    fn store_misses(h: &HexInput, atlas: &Atlas) -> Vec<String> {
        let s = compose(h, atlas);
        let stores = STORE_STILLS.map(|n| atlas.still(n));
        let mine: Vec<&Prop> = s
            .props
            .iter()
            .filter(|p| stores.contains(&p.still))
            .collect();
        let mut failures = Vec::new();
        for (i, p) in s.props.iter().enumerate() {
            if !stores.contains(&p.still) {
                continue;
            }
            let hiding: Vec<Area> = s
                .props
                .iter()
                .enumerate()
                .filter(|(j, q)| *j != i && (q.fixed || s.work_props.contains(j)))
                .map(|(_, q)| painted(q))
                .collect();
            let seen = covered(painted(p), &hiding);
            if seen > STORE_HIDDEN_AT_MOST {
                failures.push(format!(
                    "{seen:.2} of a store at ({:.2},{:.2}) hidden: {:?} {:?}",
                    p.x, p.y, h.wood, h.stone
                ));
            }
            for a in &s.actors {
                if let Some(back) = a.act.needs_behind() {
                    if hides(p, (a.x, a.y), back) {
                        failures.push(format!(
                            "a store at ({:.2},{:.2}) hides {:?} at ({:.2},{:.2}): {:?} {:?}",
                            p.x, p.y, a.act, a.x, a.y, h.wood, h.stone
                        ));
                    }
                }
            }
        }
        let _ = mine;
        failures
    }

    #[test]
    fn no_store_stands_behind_a_deposit() {
        let atlas = Atlas::bundled();
        let mut failures = Vec::new();
        for base in every_camp_with_deposits() {
            for h in every_store_state(&base) {
                failures.extend(store_misses(&h, &atlas));
            }
        }
        failures.sort();
        failures.dedup();
        assert!(
            failures.is_empty(),
            "{} misses\n{}",
            failures.len(),
            failures
                .iter()
                .take(30)
                .cloned()
                .collect::<Vec<_>>()
                .join("\n")
        );
    }

    #[test]
    fn a_store_stays_where_it_is_whatever_the_crew_and_what_is_left() {
        let atlas = Atlas::bundled();
        let foot = |h: &HexInput| {
            let s = compose(h, &atlas);
            let stores = STORE_STILLS.map(|n| atlas.still(n));
            s.props
                .iter()
                .filter(|p| stores.contains(&p.still))
                .map(|p| (p.x, p.y))
                .collect::<Vec<_>>()
        };
        for base in every_camp_with_deposits() {
            for h in every_store_state(&base) {
                // The same hex worked by nobody and by a full crew, fresh and worked down.
                let at = |workers: u32, stock: f32| {
                    let mut v = h.clone();
                    if let Some(d) = &mut v.wood {
                        (d.workers, d.stock) = (workers, d.capacity * stock);
                    }
                    if let Some(d) = &mut v.stone {
                        (d.workers, d.stock) = (workers, d.capacity * stock);
                    }
                    foot(&v)
                };
                let first = at(0, 1.0);
                for (workers, stock) in [(WORK_STORE_CREW, 1.0), (0, 0.2), (WORK_STORE_CREW, 0.2)] {
                    assert_eq!(first, at(workers, stock), "{h:?}");
                }
            }
        }
    }

    #[test]
    fn no_store_is_hidden_by_a_building_a_name_or_a_food_dot() {
        let atlas = Atlas::bundled();
        let food = [
            (false, false, Some(Raised::Standing)),
            (false, false, Some(Raised::Going)),
            (true, false, None),
            (false, true, None),
        ];
        let mut failures: Vec<String> = Vec::new();
        for context in store_contexts() {
            for sacred in [None, Some(Sacred::Offerings), Some(Sacred::Monument)] {
                let base = HexInput {
                    sacred,
                    ..context.clone()
                };
                for (granary, going, pit) in food {
                    for storehouse in [None, Some(Raised::Standing), Some(Raised::Going)] {
                        let h = HexInput {
                            granary,
                            granary_going: going,
                            pit,
                            storehouse,
                            ..base.clone()
                        };
                        let s = compose(&h, &atlas);
                        let covers = covers_of(&h, &atlas);
                        let stores = STORE_STILLS.map(|n| atlas.still(n));
                        let mine: Vec<&Prop> = s
                            .props
                            .iter()
                            .filter(|p| stores.contains(&p.still))
                            .collect();
                        // A store hides another one's picture too, so each is measured against the rest as well.
                        for (i, p) in mine.iter().enumerate() {
                            let mut hiding = covers.clone();
                            hiding.extend(
                                mine.iter()
                                    .enumerate()
                                    .filter(|(j, _)| *j != i)
                                    .map(|(_, q)| painted(q)),
                            );
                            let seen = covered(painted(p), &hiding);
                            if seen > STORE_HIDDEN_AT_MOST {
                                failures.push(format!(
                                    "{:.2} hidden at ({:.2},{:.2}) camp {:?} beside {} sacred {:?} granary {granary}/{going} pit {pit:?} storehouse {storehouse:?}",
                                    seen, p.x, p.y, h.camp, h.beside.len(), sacred
                                ));
                            }
                        }
                    }
                }
            }
        }
        failures.sort();
        failures.dedup();
        assert!(failures.is_empty(), "{}", failures.join("\n"));
    }

    /// The most of anyone at work that a building, name or food dot may hide.
    const WORKER_HIDDEN_AT_MOST_SEEN: f32 = 0.25;

    /// Who is hidden, and by how much, on a hex: the people at work against every building in front of them, the camp's
    /// name (judged at a 40 px hex) and its food dot.
    fn workers_hidden(h: &HexInput, atlas: &Atlas) -> Vec<String> {
        let s = compose(h, atlas);
        let mut buildings: Vec<&str> = HOUSES.to_vec();
        buildings.extend(LARGE);
        buildings.extend(["rack", "granary", "storehouse"]);
        buildings.extend(CAVES);
        let mut stills: Vec<Still> = buildings.iter().map(|n| atlas.still(n)).collect();
        stills.extend(STORE_STILLS.map(|n| atlas.still(n)));
        let mut out = Vec::new();
        for a in &s.actors {
            if a.act.needs_behind().is_none() {
                continue;
            }
            let me = (
                a.x - PERSON_REACH,
                a.y - PERSON_HEIGHT,
                a.x + PERSON_REACH,
                a.y,
            );
            let mut hiding: Vec<Area> = s
                .props
                .iter()
                .filter(|p| p.fixed && stills.contains(&p.still) && p.y > a.y)
                .map(painted)
                .collect();
            if h.camp.is_some() {
                hiding.extend([pill_under(0.0, 0.0), dot_over(0.0, 0.0)]);
            }
            let seen = covered(me, &hiding);
            if seen > WORKER_HIDDEN_AT_MOST_SEEN {
                out.push(format!(
                    "{seen:.2} of {:?} at ({:.2},{:.2}) hidden: camp {:?} wood {:?} stone {:?} store {:?}/{:?}/{:?}/{:?}",
                    a.act, a.x, a.y, h.camp, h.wood.map(|d| (d.rung, d.capacity)),
                    h.stone.map(|d| (d.rung, d.capacity)), h.granary, h.pit, h.storehouse, h.col
                ));
            }
        }
        out
    }

    #[test]
    fn nobody_at_work_is_hidden_by_a_building_a_name_or_a_food_dot() {
        let atlas = Atlas::bundled();
        let mut failures: Vec<String> = Vec::new();
        for size in [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ] {
            for base in deposit_hexes(Some(size)) {
                let worked = base.wood.is_some_and(|d| d.workers > 0)
                    || base.stone.is_some_and(|d| d.workers > 0);
                if !worked {
                    continue;
                }
                failures.extend(workers_hidden(&base, &atlas));
                for h in every_store_state(&base) {
                    failures.extend(workers_hidden(&h, &atlas));
                }
            }
        }
        failures.sort();
        failures.dedup();
        assert!(
            failures.is_empty(),
            "{} hidden\n{}",
            failures.len(),
            failures
                .iter()
                .take(30)
                .cloned()
                .collect::<Vec<_>>()
                .join("\n")
        );
    }

    #[test]
    fn nobody_gathering_or_hunting_in_a_camp_is_hidden_either() {
        let atlas = Atlas::bundled();
        let mut f: Vec<String> = Vec::new();
        for size in [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ] {
            for rung in [
                None,
                Some(PlantRung::Wild),
                Some(PlantRung::Tended),
                Some(PlantRung::Farm),
            ] {
                for hunters in [0, 5] {
                    for col in 0..8 {
                        let mut h = HexInput {
                            col: col * 3,
                            row: col,
                            camp: Some(size),
                            plants: rung.and_then(|r| plants(r, 0.9)),
                            ..hex()
                        };
                        if let Some(p) = &mut h.plants {
                            p.workers = 6;
                        }
                        if hunters > 0 {
                            h.herds = vec![HerdInput {
                                id: "boar".into(),
                                species: "boar".into(),
                                head: 100.0,
                                keep: Keep::Wild,
                                workers: hunters,
                            }];
                        }
                        f.extend(
                            workers_hidden(&h, &atlas)
                                .into_iter()
                                .map(|m| format!("{size:?} {rung:?} h{hunters}: {}", &m[..40])),
                        );
                    }
                }
            }
        }
        f.sort();
        f.dedup();
        assert!(f.is_empty(), "{}\n{}", f.len(), f.join("\n"));
    }

    #[test]
    fn only_a_nomadic_band_or_a_camp_has_a_fire_and_smoke_leaves_a_chimney_or_the_roof_opening() {
        let atlas = Atlas::bundled();
        for size in [
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ] {
            // Alone, and sharing the hex with up to two others of every size.
            for (other, beside) in std::iter::once((size, 0)).chain(
                [
                    CampSize::Nomadic,
                    CampSize::Camp,
                    CampSize::Village,
                    CampSize::Town,
                    CampSize::City,
                ]
                .into_iter()
                .flat_map(|o| (1..MOST_CAMPS).map(move |n| (o, n))),
            ) {
                let s = compose(
                    &HexInput {
                        camp: Some(size),
                        beside: vec![
                            CampInput {
                                size: other,
                                rack: false
                            };
                            beside
                        ],
                        ..hex()
                    },
                    &atlas,
                );
                let fires = s
                    .actors
                    .iter()
                    .filter(|a| matches!(a.act, Act::Fire))
                    .count();
                let burning = usize::from(size <= CampSize::Camp)
                    + if beside > 0 {
                        beside * usize::from(other <= CampSize::Camp)
                    } else {
                        0
                    };
                assert_eq!(fires, burning, "{size:?} beside {beside} {other:?}");
                // Every plume stands at the chimney of a building drawn, above its foot and inside its width.
                let plumes: Vec<&Actor> = s
                    .actors
                    .iter()
                    .filter(|a| matches!(a.act, Act::Smoke(_)))
                    .collect();
                let chimneys = s
                    .props
                    .iter()
                    .filter(|p| CHIMNEYS.iter().any(|c| atlas.still(c.0) == p.still))
                    .count();
                assert_eq!(plumes.len(), chimneys, "{size:?} beside {beside} {other:?}");
                for p in s.props.iter().filter(|p| p.fixed) {
                    let Some((_, across, up, _)) =
                        CHIMNEYS.iter().find(|c| atlas.still(c.0) == p.still)
                    else {
                        continue;
                    };
                    let at = (
                        p.x + p.size * p.still.w * across,
                        p.y - p.size * p.still.h * up,
                    );
                    assert!(plumes.iter().any(|a| (a.x, a.y) == at), "{size:?}");
                }
            }
        }
        let village = compose(
            &HexInput {
                camp: Some(CampSize::Village),
                ..hex()
            },
            &atlas,
        );
        assert_eq!(
            village
                .actors
                .iter()
                .filter(|a| matches!(a.act, Act::Smoke(_)))
                .count(),
            1
        );
    }

    /// The big building of each camp size is the first thing drawn and is never taken by a store, a herd's yard or a wonder
    /// off to the side, whatever else is on the hex.
    #[test]
    fn the_big_building_never_gives_way_to_a_store() {
        let atlas = Atlas::bundled();
        for (size, big) in [
            (CampSize::Village, "longhouse"),
            (CampSize::Town, "townhouse"),
            (CampSize::City, "cityhall"),
        ] {
            for base in every_camp_with_deposits()
                .into_iter()
                .filter(|h| h.camp == Some(size))
                .chain(std::iter::once(HexInput {
                    camp: Some(size),
                    ..hex()
                }))
            {
                for h in every_store_state(&base)
                    .into_iter()
                    .chain(std::iter::once(base.clone()))
                {
                    for herds in 0..=MOST_HERDS {
                        let with = HexInput {
                            herds: (0..herds)
                                .map(|i| herd(&format!("h{i}"), "goat", Keep::Penned))
                                .collect(),
                            ..h.clone()
                        };
                        let s = compose(&with, &atlas);
                        let drawn = s
                            .props
                            .iter()
                            .filter(|p| p.still == atlas.still(big))
                            .count();
                        assert_eq!(drawn, 1, "{size:?} {herds} herds {with:?}");
                    }
                }
            }
        }
    }

    /// A wandering band has only two tents, and both stores together must leave them standing.
    #[test]
    fn a_wandering_band_keeps_its_tents_beside_its_stores() {
        let atlas = Atlas::bundled();
        let tents = |h: &HexInput| {
            compose(h, &atlas)
                .props
                .iter()
                .filter(|p| p.still == atlas.still("tent"))
                .count()
        };
        let bare = HexInput {
            camp: Some(CampSize::Nomadic),
            ..HexInput::default()
        };
        let stocked = HexInput {
            granary: true,
            storehouse: Some(Raised::Standing),
            ..bare.clone()
        };
        assert_eq!(tents(&bare), NOMADS.len());
        assert_eq!(tents(&stocked), NOMADS.len());
    }

    #[test]
    fn a_storehouse_stands_clear_of_everything_and_of_the_other_store_branch() {
        let atlas = Atlas::bundled();
        let storehouse = atlas.still("storehouse");
        let food_stores = [
            (false, false, None),
            (true, false, None),
            (false, true, None),
            (false, false, Some(Raised::Standing)),
            (false, false, Some(Raised::Going)),
        ];
        for context in store_contexts() {
            for sacred in [None, Some(Sacred::Offerings), Some(Sacred::Monument)] {
                for herds in [0, MOST_HERDS] {
                    for (granary, going, pit) in food_stores {
                        let h = HexInput {
                            granary,
                            granary_going: going,
                            pit,
                            storehouse: Some(Raised::Standing),
                            sacred,
                            herds: (0..herds)
                                .map(|i| herd(&format!("h{i}"), "goat", Keep::Tamed))
                                .collect(),
                            ..context.clone()
                        };
                        let s = compose(&h, &atlas);
                        let mine: Vec<_> =
                            s.props.iter().filter(|p| p.still == storehouse).collect();
                        assert_eq!(mine.len(), 1, "{h:?}");
                        let me = mine[0];
                        for p in s.props.iter().filter(|p| p.fixed && p.still != storehouse) {
                            assert!(!stand(me, p), "storehouse on a building: {h:?} {p:?}");
                        }
                        for a in s.actors.iter().filter(|a| matches!(a.act, Act::Fire)) {
                            let fire = Prop {
                                x: a.x,
                                y: a.y,
                                size: 0.3,
                                ..*me
                            };
                            assert!(!stand(me, &fire), "storehouse on a fire: {h:?}");
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn each_store_is_drawn_once_in_the_picture_of_its_rung() {
        let atlas = Atlas::bundled();
        let cases = [
            (
                HexInput {
                    pit: Some(Raised::Standing),
                    ..hex()
                },
                "storage_pit",
            ),
            (
                HexInput {
                    pit: Some(Raised::Going),
                    ..hex()
                },
                "pit_dug",
            ),
            (
                HexInput {
                    granary: true,
                    ..hex()
                },
                "granary",
            ),
            (
                HexInput {
                    granary_going: true,
                    ..hex()
                },
                "granary_frame",
            ),
            (
                HexInput {
                    storehouse: Some(Raised::Standing),
                    ..hex()
                },
                "storehouse",
            ),
            (
                HexInput {
                    storehouse: Some(Raised::Going),
                    ..hex()
                },
                "storehouse_frame",
            ),
        ];
        let names = [
            "storage_pit",
            "pit_dug",
            "granary",
            "granary_frame",
            "storehouse",
            "storehouse_frame",
        ];
        for context in store_contexts() {
            for (stores, shows) in &cases {
                let h = HexInput {
                    pit: stores.pit,
                    granary: stores.granary,
                    granary_going: stores.granary_going,
                    storehouse: stores.storehouse,
                    ..context.clone()
                };
                let s = compose(&h, &atlas);
                for name in names {
                    let drawn = s
                        .props
                        .iter()
                        .filter(|p| p.still == atlas.still(name))
                        .count();
                    assert_eq!(drawn, usize::from(name == *shows), "{name} in {h:?}");
                }
                let named = s
                    .marks
                    .iter()
                    .filter(|m| matches!(m.kind, MarkKind::Store(_)));
                assert_eq!(named.count(), 1, "one name for the one store in {h:?}");
            }
        }
    }

    /// A granary going up over a finished pit shows its frame alone, and a pit with a storehouse beside it draws both.
    #[test]
    fn a_granary_going_up_replaces_the_pit_and_a_storehouse_shares_the_hex() {
        let atlas = Atlas::bundled();
        let h = HexInput {
            granary_going: true,
            pit: Some(Raised::Standing),
            storehouse: Some(Raised::Going),
            ..hex()
        };
        let s = compose(&h, &atlas);
        let drawn = |name| {
            s.props
                .iter()
                .filter(|p| p.still == atlas.still(name))
                .count()
        };
        assert_eq!(drawn("granary_frame"), 1);
        assert_eq!(drawn("storage_pit"), 0);
        assert_eq!(drawn("storehouse_frame"), 1);
        let kinds: Vec<_> = s.marks.iter().map(|m| m.kind).collect();
        assert_eq!(
            kinds
                .iter()
                .filter(|k| matches!(k, MarkKind::Store(Store::Granary)))
                .count(),
            1
        );
        assert_eq!(
            kinds
                .iter()
                .filter(|k| matches!(k, MarkKind::Store(Store::Storehouse)))
                .count(),
            1
        );
    }

    /// Whatever else is on the hex, and nothing stands on it.
    #[test]
    fn a_wonder_is_drawn_once_wherever_it_is() {
        let atlas = Atlas::bundled();
        let camps = [
            None,
            Some(CampSize::Camp),
            Some(CampSize::Village),
            Some(CampSize::City),
        ];
        let rungs = [
            None,
            Some(PlantRung::Wild),
            Some(PlantRung::Tended),
            Some(PlantRung::Farm),
        ];
        let woods = [WoodRung::Deadfall, WoodRung::Felling, WoodRung::Coppice];
        let stones = [None, Some(0), Some(7)];
        let keeps = [None, Some(Keep::Wild), Some(Keep::Tamed)];
        let cases = camps.into_iter().flat_map(|camp| {
            rungs.into_iter().flat_map(move |rung| {
                woods.into_iter().flat_map(move |wood| {
                    stones.into_iter().flat_map(move |stone| {
                        keeps.into_iter().flat_map(move |keep| {
                            [0, 7].map(|workers| (camp, rung, wood, stone, keep, workers))
                        })
                    })
                })
            })
        });
        for (id, wonder) in Wonder::PAINTED {
            for case in cases.clone() {
                let (camp, rung, wood, stone, keep, workers) = case;
                let h = HexInput {
                    wonder: Some(wonder),
                    camp,
                    plants: rung.and_then(|r| plants(r, 1.0)),
                    wood: Some(Deposit {
                        capacity: 900.0,
                        stock: 900.0,
                        rung: wood,
                        workers,
                    }),
                    stone: stone.map(|workers| Deposit {
                        capacity: 900.0,
                        stock: 900.0,
                        rung: StoneRung::Gathering,
                        workers,
                    }),
                    herds: keep.map(|k| herd("a", "deer", k)).into_iter().collect(),
                    ..hex()
                };
                let s = compose(&h, &atlas);
                let still = atlas.still(id);
                let drawn: Vec<_> = s.props.iter().filter(|p| p.still == still).collect();
                assert_eq!(drawn.len(), 1);
                assert_eq!(drawn[0].rank, Rank::Wonder);
                let named = |m: &&Mark| m.kind == MarkKind::Wonder(wonder);
                assert_eq!(s.marks.iter().filter(named).count(), 1);
                let body = (
                    drawn[0].x,
                    drawn[0].y,
                    drawn[0].size * drawn[0].squeeze.0 * WONDER_HALF,
                );
                // Its own snow and flowers lie about its foot.
                let own: Vec<_> = std::iter::once(id)
                    .chain(PEAK_LITTER)
                    .chain(BASIN_LITTER)
                    .map(|n| atlas.still(n))
                    .collect();
                let over: Vec<_> = s
                    .props
                    .iter()
                    .filter(|p| !own.contains(&p.still) && covers(body, p.x, p.y))
                    .map(|p| (p.x, p.y, p.size))
                    .collect();
                assert!(over.is_empty(), "{id} {case:?}: {over:?}");
            }
        }
    }

    /// A wonder alone on its hex stands where the trees would, and no name is left pointing at them.
    #[test]
    fn wood_hidden_by_a_wonder_is_not_named() {
        let atlas = Atlas::bundled();
        let h = HexInput {
            wonder: Some(Wonder::VerdantBasin),
            wood: Some(Deposit {
                capacity: 150.0,
                stock: 150.0,
                rung: WoodRung::Deadfall,
                workers: 0,
            }),
            ..hex()
        };
        let s = compose(&h, &atlas);
        let trees: Vec<_> = BROADLEAF.iter().map(|n| atlas.still(n)).collect();
        assert!(!s.props.iter().any(|p| trees.contains(&p.still)));
        assert!(!s.marks.iter().any(|m| m.kind == MarkKind::Wood));
    }

    /// Its snow or flowers stop at the shore.
    #[test]
    fn a_wonder_changes_the_dry_land_about_it() {
        let atlas = Atlas::bundled();
        let patches = |dry_sides| {
            let h = HexInput {
                wonder: Some(Wonder::GreatPeak),
                dry_sides,
                ..hex()
            };
            compose(&h, &atlas).decals.len()
        };
        assert_eq!(patches([false; SIDES]), 1);
        assert_eq!(patches([true; SIDES]), 1 + SIDES);
    }

    #[test]
    fn a_pens_fence_passes_behind_a_wonder() {
        let atlas = Atlas::bundled();
        for (id, wonder) in Wonder::PAINTED {
            let h = HexInput {
                wonder: Some(wonder),
                pen: Some(PenTile {
                    fence: (1 << SIDES) - 1,
                    grazing: None,
                }),
                ..hex()
            };
            let s = compose(&h, &atlas);
            let painting = s.props.iter().find(|p| p.rank == Rank::Wonder).unwrap();
            let place = (
                painting.x,
                painting.y,
                painting.size * WONDER_HALF * PEAK_SLIM,
            );
            let mut crossing = s.props.iter().filter(|p| p.rank == Rank::Fence);
            assert!(crossing.clone().any(|p| covers(place, p.x, p.y)), "{id}");
            assert!(crossing.all(|p| !covers(place, p.x, p.y) || p.y + p.lift < DEPTH));
        }
    }

    /// A wonder without art is an icon; one the sim adds should be a choice, not an accident.
    #[test]
    fn every_wonder_in_the_game_is_painted() {
        let config = game_data("sites_config.json");
        for id in config["catalog"].as_object().expect("a catalog").keys() {
            assert!(Wonder::of(id).is_some(), "{id}");
        }
    }

    #[test]
    fn a_running_down_wood_never_moves_the_plants() {
        let atlas = Atlas::bundled();
        let at = |stock| {
            let h = HexInput {
                plants: plants(PlantRung::Wild, 1.0),
                wood: Some(Deposit {
                    capacity: 300.0,
                    stock,
                    rung: WoodRung::Deadfall,
                    workers: 0,
                }),
                ..hex()
            };
            let berry = atlas.still("berry");
            compose(&h, &atlas)
                .props
                .into_iter()
                .filter(|p| p.still == berry)
                .collect::<Vec<_>>()
        };
        assert_eq!(at(300.0), at(20.0));
    }

    #[test]
    fn emptier_ground_shows_fewer_plants_but_never_none() {
        let atlas = Atlas::bundled();
        let up = |fill| {
            let h = HexInput {
                plants: plants(PlantRung::Wild, fill),
                ..hex()
            };
            compose(&h, &atlas).props.iter().filter(|p| p.sways).count()
        };
        assert!(up(1.0) > up(0.5));
        assert!(up(0.5) > up(0.0));
        assert!(up(0.0) >= 1);
    }

    #[test]
    fn nobody_is_drawn_working_where_nobody_works() {
        let atlas = Atlas::bundled();
        let mut h = HexInput {
            plants: plants(PlantRung::Farm, 1.0),
            wood: Some(Deposit {
                capacity: 900.0,
                stock: 900.0,
                rung: WoodRung::Felling,
                workers: 0,
            }),
            herds: vec![herd("a", "boar", Keep::Tamed)],
            ..hex()
        };
        h.plants.as_mut().unwrap().workers = 0;
        assert!(compose(&h, &atlas).actors.is_empty());
    }

    #[test]
    fn a_pen_is_fenced_round_the_outside_of_its_whole_footprint() {
        // A one-ring pen: the middle tile has no fence, and each of the six round it fences three sides.
        let middle = (10, 10);
        let ring: Vec<_> = (0..SIDES).map(|s| neighbour(10, 10, s)).collect();
        let inside = |c, r| (c, r) == middle || ring.contains(&(c, r));
        assert_eq!(fence_sides(10, 10, inside), 0);
        for (c, r) in &ring {
            assert_eq!(fence_sides(*c, *r, inside).count_ones(), 3);
        }
        assert_eq!(fence_sides(4, 4, |c, r| (c, r) == (4, 4)), 0b11_1111);
    }

    /// The game's own species files, so a species added there without a painting fails here.
    fn game_data(file: &str) -> serde_json::Value {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../core_sim/src/data")
            .join(file);
        serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
    }

    #[test]
    fn a_house_makes_way_for_each_herd_in_a_camp() {
        let atlas = Atlas::bundled();
        for size in [
            CampSize::Camp,
            CampSize::Village,
            CampSize::Town,
            CampSize::City,
        ] {
            let houses = |herds: usize| {
                let h = HexInput {
                    camp: Some(size),
                    herds: (0..herds)
                        .map(|i| herd(&format!("h{i}"), "goat", Keep::Penned))
                        .collect(),
                    ..HexInput::default()
                };
                let s = compose(&h, &atlas);
                for spec in &s.herds {
                    let covered = s
                        .props
                        .iter()
                        .any(|p| p.y > spec.y && (p.x - spec.x).hypot(p.y - spec.y) < YARD_REACH);
                    assert!(
                        !covered || spec.y < 0.0,
                        "a house hides a herd in a {size:?}"
                    );
                }
                s.props.len()
            };
            assert_eq!(houses(1), houses(0) - 1);
            assert_eq!(houses(2), houses(0) - 2);
        }
    }

    #[test]
    fn everyone_stands_in_the_open_whatever_they_work_on() {
        let atlas = Atlas::bundled();
        let rungs = [PlantRung::Wild, PlantRung::Tended, PlantRung::Farm];
        let grown = std::iter::once(None).chain(rungs.into_iter().map(Some));
        let mut hidden = std::collections::BTreeMap::new();
        for rung in grown {
            for (capacity, hunters, working) in (0..60).flat_map(|n| {
                [0.0, 100.0, 400.0, 900.0]
                    .into_iter()
                    .flat_map(move |c| [(c, 0, n), (c, 5, n)])
            }) {
                let wonders = [None, Some(Wonder::GreatPeak), Some(Wonder::VerdantBasin)];
                let deposit_workers = u32::from(working % 2 == 0) * 6;
                let mut h = HexInput {
                    col: working,
                    row: working % 7,
                    plants: rung.and_then(|r| plants(r, 0.9)),
                    wood: Some(Deposit {
                        capacity,
                        stock: capacity,
                        rung: WoodRung::Deadfall,
                        workers: deposit_workers,
                    }),
                    stone: Some(Deposit {
                        capacity,
                        stock: capacity,
                        rung: StoneRung::Gathering,
                        workers: deposit_workers,
                    }),
                    ..hex()
                };
                if let Some(p) = &mut h.plants {
                    p.workers = 6;
                }
                if hunters > 0 {
                    h.herds = vec![HerdInput {
                        id: "boar".into(),
                        species: "boar".into(),
                        head: 100.0,
                        keep: Keep::Wild,
                        workers: hunters,
                    }];
                }
                let sharing = wonders
                    .into_iter()
                    .flat_map(|w| [(w, false), (w, true)])
                    .flat_map(|(w, g)| MOUTH_STATES.map(|m| (w, g, m)));
                for (a, back, scene) in sharing.flat_map(|(wonder, granary, mouth)| {
                    h.wonder = wonder;
                    h.granary = granary;
                    h.mouth = mouth;
                    let scene = std::rc::Rc::new(compose(&h, &atlas));
                    let people = scene.actors.clone().into_iter();
                    people.filter_map(move |a| Some((a, a.act.needs_behind()?, scene.clone())))
                }) {
                    for p in scene.props.iter().filter(|p| hides(p, (a.x, a.y), back)) {
                        let who = format!(
                            "{:?} {capacity} on {deposit_workers} hunters {hunters} {} fixed {} at {:.1},{:.1}: {:.1},{:.1}",
                            rung, &format!("{:?}", a.act)[..4], p.fixed, a.x, a.y, p.x, p.y
                        );
                        *hidden.entry(who).or_insert(0) += 1;
                    }
                }
            }
        }
        assert!(hidden.is_empty(), "{hidden:#?}");
    }

    #[test]
    fn every_plant_and_animal_in_the_game_is_painted() {
        let flora = game_data("flora_config.json");
        for id in flora["species"].as_object().unwrap().keys() {
            assert!(plant_sprite(id).is_some(), "no painting for the plant {id}");
        }
        let fauna = game_data("fauna_config.json");
        for (id, row) in fauna["species"].as_object().unwrap() {
            // The client names a herd's species by the keyword in its display name (`FoodIcons`).
            let name = row["display_name"].as_str().unwrap().to_lowercase();
            assert!(
                BEASTS.iter().any(|b| name.contains(b.key)),
                "no painting for the animal {id}"
            );
        }
    }

    #[test]
    fn neighbours_never_share_a_field_direction() {
        for row in 0..6 {
            for col in 0..6 {
                for side in 0..SIDES {
                    let (c, r) = neighbour(col, row, side);
                    assert_ne!(three_coloring(col, row), three_coloring(c, r));
                }
            }
        }
    }
}
