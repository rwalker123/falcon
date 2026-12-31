//! **What the client knows → one [`HexInput`] per hex.** This is where fog, ownership and "is this
//! worth drawing" are decided, so [`super::compose`] only ever sees what may be shown.
//!
//! - Wild plants show where the client marks a gathering ground, or where someone gathers. Every other
//!   hex has plants on it too, and drawing them all would say nothing.
//! - Animals and wild plants need the hex in sight. Wood, stone and the player's own fields and pens
//!   stay on remembered ground, in the mist. So do sacred places, monuments and wonders.

use std::collections::{HashMap, HashSet};

use super::compose::{
    fence_sides, is_tree, CampInput, CampSize, Deposit, HerdInput, HexInput, Keep, Mouth, PenTile,
    PlantRung, Plants, Raised, Sacred, StoneRung, Store, Wonder, WoodRung, MOST_CAMPS,
};
use super::traffic::Hex;
use super::world::Supply;
use super::{hex_distance, neighbour};

/// Terrain ids (`sim_schema::TerrainType`) under water.
const WATER: [i32; 6] = [0, 1, 2, 3, 4, 37];
/// The terrain ids of a karst cavern mouth and a sinkhole field: every one the player knows shows its opening.
const CAVERN: i32 = 34;
const SINKHOLE: i32 = 35;
/// Terrain ids whose trees are conifers.
const COLD: [i32; 9] = [13, 14, 20, 21, 22, 23, 24, 25, 26];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd)]
pub enum Sight {
    #[default]
    Unknown,
    Remembered,
    Seen,
}

#[derive(Clone, Debug)]
pub struct Patch {
    pub at: Hex,
    /// Species ids, biggest share first.
    pub species: Vec<String>,
    /// The crop a tended or farmed patch is given over to.
    pub grown: Option<String>,
    pub fill: f32,
    pub rung: PlantRung,
    pub owner: Option<i32>,
}

#[derive(Clone, Copy, Debug)]
pub enum Ladder {
    Wood(WoodRung),
    Stone(StoneRung),
}

#[derive(Clone, Copy, Debug)]
pub struct Working {
    pub at: Hex,
    pub capacity: f32,
    pub stock: f32,
    pub ladder: Ladder,
}

#[derive(Clone, Debug)]
pub struct HerdFact {
    pub id: String,
    /// The client's species key.
    pub species: String,
    pub at: Hex,
    pub head: f32,
    pub keep: Keep,
    pub owner: Option<i32>,
    /// Rings of the pen round its site.
    pub pen: Option<(Hex, i32)>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CampFact {
    pub at: Hex,
    pub size: CampSize,
    /// Its band holds a drying rack.
    pub rack: bool,
}

/// One store on a hex, as the tile's improvement row names it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StoreFact {
    pub at: Hex,
    pub kind: StoreKind,
    /// How far a store going up has come, from 0 to 1 (the row's own meter); a finished store holds none.
    pub progress: f32,
    /// A band queued it and has no hands on it, or what it waits on has run out. A build the tribe's levy raises is nobody's queue
    /// to stall, so it reads as moving.
    pub stalled: bool,
}

/// A store on the ground and what is known of it: where, which, and how far along while it goes up.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Standing {
    pub at: Hex,
    pub store: Store,
    pub going: bool,
    pub progress: f32,
    pub stalled: bool,
}

/// What is on the ground: a finished pit or storehouse, or the first work of a pit, a granary or a storehouse.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StoreKind {
    Pit,
    PitDug,
    GranaryFrame,
    Storehouse,
    StorehouseFrame,
}

/// The wire's rung ids of the stores (`tile_improvements[].current_rung`), and the two branches' root rungs.
pub const PIT_RUNG: &str = "food_stores:storage_pit";
pub const GRANARY_RUNG: &str = "food_stores:granary";
pub const STOREHOUSE_RUNG: &str = "goods_stores:storehouse";
const FOOD_BRANCH: &str = "food_stores";
const GOODS_BRANCH: &str = "goods_stores";

impl StoreKind {
    /// The finished store a row that is falling in still shows: its meter climbs back as the keeping slips, and the held rung may already
    /// read the root, but nothing is being raised. The pit on the food branch, the storehouse on the goods branch.
    pub fn of_falling(branch: &str) -> Option<Self> {
        match branch {
            FOOD_BRANCH => Some(Self::Pit),
            GOODS_BRANCH => Some(Self::Storehouse),
            _ => None,
        }
    }

    /// What one tile row puts on the ground: the rung it is building towards while a build is on, else the rung it holds. A build
    /// whose destination is not named yet (a tribe's levy raising it) is the branch's first rung, because the root holds nothing.
    /// A finished granary is [`Facts::granaries`]'s, so it is `None` here.
    pub fn of_row(branch: &str, held: &str, destination: &str, building: bool) -> Option<Self> {
        if building {
            match (destination, branch) {
                (PIT_RUNG, _) => return Some(Self::PitDug),
                (GRANARY_RUNG, _) => return Some(Self::GranaryFrame),
                (STOREHOUSE_RUNG, _) => return Some(Self::StorehouseFrame),
                ("", FOOD_BRANCH) if held != PIT_RUNG && held != GRANARY_RUNG => {
                    return Some(Self::PitDug)
                }
                ("", GOODS_BRANCH) if held != STOREHOUSE_RUNG => {
                    return Some(Self::StorehouseFrame)
                }
                _ => {}
            }
        }
        match held {
            PIT_RUNG => Some(Self::Pit),
            STOREHOUSE_RUNG => Some(Self::Storehouse),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Job {
    /// Species id asked for, or empty.
    Gather(String),
    /// Herd id.
    Hunt(String),
    Wood,
    Stone,
}

#[derive(Clone, Debug)]
pub struct Work {
    pub at: Hex,
    pub job: Job,
    pub workers: u32,
    pub camp: Hex,
}

/// Everything one picture of the map is made from.
#[derive(Default)]
pub struct Facts {
    pub size: Hex,
    pub wraps: bool,
    pub terrain: Vec<i32>,
    pub sight: Vec<Sight>,
    pub player: i32,
    pub patches: Vec<Patch>,
    pub sites: Vec<Hex>,
    pub workings: Vec<Working>,
    pub herds: Vec<HerdFact>,
    pub camps: Vec<CampFact>,
    pub work: Vec<Work>,
    /// The places the player's bands hold sacred.
    pub sacred: Vec<Hex>,
    /// Hexes with a monument raised on them, anyone's.
    pub monuments: Vec<Hex>,
    /// Hexes with a finished granary on them, anyone's.
    pub granaries: Vec<Hex>,
    /// The other stores on the ground, anyone's: a storage pit, a storehouse, and any store still going up.
    pub stores: Vec<StoreFact>,
    /// The natural wonders the player's people have found.
    pub wonders: Vec<(Hex, Wonder)>,
}

/// Land another people works: its hex, and whose it is.
pub type Foreign = (Hex, i32);

pub struct Picture {
    pub hexes: Vec<HexInput>,
    pub supplies: Vec<Supply>,
    pub foreign: Vec<Foreign>,
}

impl Facts {
    /// Every store the facts name, as `(hex, which, going up)`: the finished granaries, then the rest, in the order they came.
    pub fn standing_stores(&self) -> Vec<Standing> {
        let granaries = self.granaries.iter().map(|at| Standing {
            at: *at,
            store: Store::Granary,
            going: false,
            progress: 0.0,
            stalled: false,
        });
        let rest = self.stores.iter().map(|s| {
            let (store, going) = match s.kind {
                StoreKind::Pit => (Store::Pit, false),
                StoreKind::PitDug => (Store::Pit, true),
                StoreKind::GranaryFrame => (Store::Granary, true),
                StoreKind::Storehouse => (Store::Storehouse, false),
                StoreKind::StorehouseFrame => (Store::Storehouse, true),
            };
            Standing {
                at: s.at,
                store,
                going,
                progress: if going { s.progress } else { 0.0 },
                stalled: going && s.stalled,
            }
        });
        granaries.chain(rest).collect()
    }

    fn index(&self, (col, row): Hex) -> Option<usize> {
        let inside = (0..self.size.0).contains(&col) && (0..self.size.1).contains(&row);
        inside.then(|| (row * self.size.0 + col) as usize)
    }

    fn terrain_at(&self, at: Hex) -> Option<i32> {
        self.terrain.get(self.index(at)?).copied()
    }

    /// No sight raster at all means nothing is hidden.
    fn sight_at(&self, at: Hex) -> Sight {
        match self.index(at) {
            Some(_) if self.sight.is_empty() => Sight::Seen,
            Some(i) => self.sight.get(i).copied().unwrap_or_default(),
            None => Sight::Unknown,
        }
    }

    /// The opening in the ground of a hex the player has seen, now or before.
    fn known_mouth(&self, at: Hex) -> Option<Mouth> {
        if self.sight_at(at) == Sight::Unknown {
            return None;
        }
        match self.terrain_at(at)? {
            CAVERN => Some(Mouth::Cave),
            SINKHOLE => Some(Mouth::Sinkhole),
            _ => None,
        }
    }

    pub fn water(&self) -> Vec<bool> {
        self.terrain.iter().map(|t| WATER.contains(t)).collect()
    }

    /// Kept here: ours, or in sight.
    fn shows(&self, at: Hex, owner: Option<i32>) -> bool {
        match self.sight_at(at) {
            Sight::Seen => true,
            Sight::Remembered => owner == Some(self.player),
            Sight::Unknown => false,
        }
    }

    fn foreign_owner(&self, owner: Option<i32>) -> Option<i32> {
        owner.filter(|o| *o != self.player)
    }

    /// The dry tiles of a pen.
    fn footprint(&self, site: Hex, rings: i32) -> HashSet<Hex> {
        let mut out = HashSet::new();
        for row in site.1 - rings..=site.1 + rings {
            for col in site.0 - rings..=site.0 + rings {
                if hex_distance(site, (col, row)) > rings {
                    continue;
                }
                let at = (self.wrap(col), row);
                if self.terrain_at(at).is_some_and(|t| !WATER.contains(&t)) {
                    out.insert(at);
                }
            }
        }
        out
    }

    fn wrap(&self, col: i32) -> i32 {
        if self.wraps && self.size.0 > 0 {
            col.rem_euclid(self.size.0)
        } else {
            col
        }
    }

    pub fn picture(&self) -> Picture {
        let mut board = Board {
            facts: self,
            hexes: HashMap::new(),
        };
        let mut foreign: HashMap<Hex, i32> = HashMap::new();

        // A cave mouth or a sinkhole is part of the ground: every known one is drawn, with anything else on it or not.
        for row in 0..self.size.1 {
            for col in 0..self.size.0 {
                if self.known_mouth((col, row)).is_some() {
                    board.at((col, row));
                }
            }
        }

        let sites: HashSet<Hex> = self.sites.iter().copied().collect();
        let mut gathering: HashMap<Hex, (u32, &str)> = HashMap::new();
        let mut hunting: HashMap<&str, u32> = HashMap::new();
        let mut cutting: HashMap<(Hex, bool), u32> = HashMap::new();
        for w in &self.work {
            match &w.job {
                Job::Gather(species) => {
                    let known = gathering.entry(w.at).or_insert((0, ""));
                    known.0 += w.workers;
                    if known.1.is_empty() {
                        known.1 = species;
                    }
                }
                Job::Hunt(id) => *hunting.entry(id).or_default() += w.workers,
                Job::Wood => *cutting.entry((w.at, true)).or_default() += w.workers,
                Job::Stone => *cutting.entry((w.at, false)).or_default() += w.workers,
            }
        }

        for p in &self.patches {
            let (workers, wanted) = gathering.get(&p.at).copied().unwrap_or((0, ""));
            let kept = p.rung > PlantRung::Wild;
            let shown = if kept {
                self.shows(p.at, p.owner)
            } else {
                self.sight_at(p.at) == Sight::Seen && (workers > 0 || sites.contains(&p.at))
            };
            if !shown || p.species.is_empty() {
                continue;
            }
            if let (true, Some(owner)) = (kept, self.foreign_owner(p.owner)) {
                foreign.insert(p.at, owner);
            }
            let lead = p.grown.as_deref().unwrap_or(wanted);
            board.at(p.at).plants = Some(Plants {
                species: lead_first(&p.species, lead),
                fill: p.fill,
                rung: p.rung,
                workers,
            });
        }

        for d in &self.workings {
            if self.sight_at(d.at) == Sight::Unknown {
                continue;
            }
            let wood = matches!(d.ladder, Ladder::Wood(_));
            let workers = cutting.get(&(d.at, wood)).copied().unwrap_or(0);
            let hex = board.at(d.at);
            let (capacity, stock) = (d.capacity, d.stock);
            match d.ladder {
                Ladder::Wood(rung) => {
                    hex.wood = Some(Deposit {
                        capacity,
                        stock,
                        rung,
                        workers,
                    });
                }
                Ladder::Stone(rung) => {
                    hex.stone = Some(Deposit {
                        capacity,
                        stock,
                        rung,
                        workers,
                    });
                }
            }
        }

        for h in &self.herds {
            if let Some((site, rings)) = h.pen {
                self.fence_off(h, site, rings, &mut board, &mut foreign);
            }
            if self.sight_at(h.at) != Sight::Seen {
                continue;
            }
            if let (true, Some(owner)) = (h.keep != Keep::Wild, self.foreign_owner(h.owner)) {
                foreign.insert(h.at, owner);
            }
            board.at(h.at).herds.push(HerdInput {
                id: h.id.clone(),
                species: h.species.clone(),
                head: h.head,
                keep: h.keep,
                workers: hunting.get(h.id.as_str()).copied().unwrap_or(0),
            });
        }

        for c in &self.camps {
            if self.sight_at(c.at) == Sight::Seen {
                let hex = board.at(c.at);
                if hex.camp.is_none() {
                    (hex.camp, hex.rack) = (Some(c.size), c.rack);
                } else if hex.beside.len() + 1 < MOST_CAMPS {
                    hex.beside.push(CampInput {
                        size: c.size,
                        rack: c.rack,
                    });
                }
            }
        }

        // It is in the ground, so it stays when the camp moves on, and in the mist.
        for at in &self.granaries {
            if self.sight_at(*at) != Sight::Unknown {
                board.at(*at).granary = true;
            }
        }

        // The other stores are in the ground too, so they stay, and stay in the mist.
        for store in &self.stores {
            if self.sight_at(store.at) != Sight::Unknown {
                let hex = board.at(store.at);
                match store.kind {
                    StoreKind::Pit => hex.pit = Some(Raised::Standing),
                    StoreKind::PitDug => hex.pit = Some(Raised::Going),
                    StoreKind::GranaryFrame => hex.granary_going = true,
                    StoreKind::Storehouse => hex.storehouse = Some(Raised::Standing),
                    StoreKind::StorehouseFrame => hex.storehouse = Some(Raised::Going),
                }
            }
        }

        // Stones do not walk off, so both stay in the mist. A monument stands for the place it is raised at.
        let kinds = [
            (&self.sacred, Sacred::Offerings),
            (&self.monuments, Sacred::Monument),
        ];
        for (places, kind) in kinds {
            for at in places {
                if self.sight_at(*at) != Sight::Unknown {
                    board.at(*at).sacred = Some(kind);
                }
            }
        }

        for (at, wonder) in &self.wonders {
            if self.sight_at(*at) != Sight::Unknown {
                let dry = |side| {
                    let next = neighbour(at.0, at.1, side);
                    let terrain = self.terrain_at(next);
                    self.sight_at(next) != Sight::Unknown
                        && !terrain.is_some_and(|t| WATER.contains(&t))
                };
                let hex = board.at(*at);
                hex.wonder = Some(*wonder);
                hex.dry_sides = std::array::from_fn(dry);
            }
        }

        let mut hexes: Vec<HexInput> = board.hexes.into_values().collect();
        hexes.sort_unstable_by_key(|h| (h.row, h.col));
        let mut foreign: Vec<Foreign> = foreign.into_iter().collect();
        foreign.sort_unstable_by_key(|(at, _)| (at.1, at.0));
        Picture {
            hexes,
            supplies: self.supplies(),
            foreign,
        }
    }

    fn fence_off(
        &self,
        h: &HerdFact,
        site: Hex,
        rings: i32,
        board: &mut Board,
        foreign: &mut HashMap<Hex, i32>,
    ) {
        let tiles = self.footprint(site, rings);
        let share = h.head / tiles.len().max(1) as f32;
        for at in &tiles {
            if !self.shows(*at, h.owner) {
                continue;
            }
            if let Some(owner) = self.foreign_owner(h.owner) {
                foreign.insert(*at, owner);
            }
            let fence = fence_sides(at.0, at.1, |c, r| tiles.contains(&(self.wrap(c), r)));
            let grazing = (*at != h.at).then(|| (h.species.clone(), share));
            board.at(*at).pen = Some(PenTile { fence, grazing });
        }
    }

    /// Where carriers walk from: each worked hex once per camp.
    fn supplies(&self) -> Vec<Supply> {
        let mut out: Vec<Supply> = Vec::new();
        for w in &self.work {
            let s = Supply {
                site: w.at,
                camp: w.camp,
            };
            if w.workers > 0 && self.sight_at(w.at) == Sight::Seen && !out.contains(&s) {
                out.push(s);
            }
        }
        out
    }
}

struct Board<'a> {
    facts: &'a Facts,
    hexes: HashMap<Hex, HexInput>,
}

impl Board<'_> {
    fn at(&mut self, at: Hex) -> &mut HexInput {
        let facts = self.facts;
        self.hexes.entry(at).or_insert_with(|| {
            let terrain = facts.terrain_at(at).unwrap_or(-1);
            HexInput {
                col: at.0,
                row: at.1,
                seen: facts.sight_at(at) == Sight::Seen,
                cold: COLD.contains(&terrain),
                water: WATER.contains(&terrain),
                mouth: facts.known_mouth(at),
                ..Default::default()
            }
        })
    }
}

/// The species with the one that names the ground at the front: what is grown or asked for, else the
/// first that is not a tree, because a tree here would read as wood.
fn lead_first(species: &[String], wanted: &str) -> Vec<String> {
    let lead = species
        .iter()
        .position(|s| s == wanted)
        .or_else(|| species.iter().position(|s| !is_tree(s)))
        .unwrap_or(0);
    let mut out = species.to_vec();
    out[..=lead].rotate_right(1);
    // What is grown may have crowded out the wild mix it is no longer listed in.
    if !wanted.is_empty() && out[0] != wanted {
        out.insert(0, wanted.to_owned());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::super::compose::Side;
    use super::*;

    const LAND: i32 = 10;
    const W: i32 = 20;
    const H: i32 = 12;

    fn facts(sight: Sight) -> Facts {
        let n = (W * H) as usize;
        Facts {
            size: (W, H),
            wraps: true,
            terrain: vec![LAND; n],
            sight: vec![sight; n],
            ..Default::default()
        }
    }

    fn patch(at: Hex, rung: PlantRung, owner: Option<i32>) -> Patch {
        Patch {
            at,
            species: vec!["oak_mast".into(), "hazel".into()],
            grown: None,
            fill: 1.0,
            rung,
            owner,
        }
    }

    fn penned(site: Hex, rings: i32, owner: i32) -> HerdFact {
        HerdFact {
            id: "goats".into(),
            species: "goat".into(),
            at: site,
            head: 70.0,
            keep: Keep::Penned,
            owner: Some(owner),
            pen: Some((site, rings)),
        }
    }

    #[test]
    fn wild_plants_show_only_on_gathering_grounds_and_where_people_gather() {
        let mut f = facts(Sight::Seen);
        f.patches = (0..4)
            .map(|c| patch((c, 0), PlantRung::Wild, None))
            .collect();
        f.sites = vec![(1, 0)];
        f.work = vec![Work {
            at: (2, 0),
            job: Job::Gather("oak_mast".into()),
            workers: 3,
            camp: (9, 9),
        }];
        let shown = f.picture().hexes;
        assert_eq!(shown.iter().map(|h| h.col).collect::<Vec<_>>(), [1, 2]);
        let lead = |i: usize| shown[i].plants.as_ref().unwrap().species[0].clone();
        assert_eq!(lead(0), "hazel", "a tree does not name a gathering ground");
        assert_eq!(lead(1), "oak_mast", "unless it is what they gather");
    }

    #[test]
    fn every_known_cavern_and_sinkhole_has_a_hex_and_an_unexplored_one_has_none() {
        let mut f = facts(Sight::Seen);
        for (col, terrain, sight) in [
            (1, CAVERN, Sight::Seen),
            (2, CAVERN, Sight::Remembered),
            (3, CAVERN, Sight::Unknown),
            (4, SINKHOLE, Sight::Remembered),
            (5, SINKHOLE, Sight::Unknown),
        ] {
            f.terrain[col] = terrain;
            f.sight[col] = sight;
        }
        let shown = f.picture().hexes;
        assert_eq!(
            shown
                .iter()
                .map(|h| (h.col, h.seen, h.mouth))
                .collect::<Vec<_>>(),
            [
                (1, true, Some(Mouth::Cave)),
                (2, false, Some(Mouth::Cave)),
                (4, false, Some(Mouth::Sinkhole))
            ]
        );
    }

    #[test]
    fn mist_keeps_wood_and_our_own_fields_and_hides_the_rest() {
        let mut f = facts(Sight::Remembered);
        f.player = 1;
        f.sites = vec![(1, 0)];
        f.patches = vec![
            patch((1, 0), PlantRung::Wild, None),
            patch((2, 0), PlantRung::Farm, Some(1)),
            patch((3, 0), PlantRung::Farm, Some(2)),
        ];
        f.workings = vec![Working {
            at: (4, 0),
            capacity: 600.0,
            stock: 600.0,
            ladder: Ladder::Wood(WoodRung::Deadfall),
        }];
        f.herds = vec![HerdFact {
            keep: Keep::Wild,
            pen: None,
            ..penned((5, 0), 0, 2)
        }];
        f.camps = vec![CampFact {
            at: (6, 0),
            size: CampSize::Camp,
            rack: true,
        }];
        let shown = f.picture().hexes;
        assert_eq!(shown.iter().map(|h| h.col).collect::<Vec<_>>(), [2, 4]);
        assert!(shown.iter().all(|h| !h.seen));
        f.sight.clear();
        assert_eq!(f.picture().hexes.len(), 6, "no fog hides nothing");
    }

    #[test]
    fn a_wonder_once_found_stays_on_the_map() {
        let mut f = facts(Sight::Remembered);
        f.wonders = vec![((1, 0), Wonder::GreatPeak), ((3, 0), Wonder::VerdantBasin)];
        let shown = f.picture().hexes;
        assert_eq!(
            shown.iter().map(|h| h.wonder).collect::<Vec<_>>(),
            [Some(Wonder::GreatPeak), Some(Wonder::VerdantBasin)]
        );
        assert!(shown[0].dry_sides[Side::East as usize]);
        let next_door = f.index((2, 0)).expect("on the map");
        f.terrain[next_door] = WATER[0];
        assert!(!f.picture().hexes[0].dry_sides[Side::East as usize]);
        f.sight.fill(Sight::Unknown);
        assert!(f.picture().hexes.is_empty());
    }

    #[test]
    fn a_granary_stays_where_it_was_built_and_a_rack_goes_with_its_band() {
        let mut f = facts(Sight::Seen);
        f.granaries = vec![(1, 0)];
        let camp = |at, rack| CampFact {
            at,
            size: CampSize::Camp,
            rack,
        };
        f.camps = vec![camp((1, 0), true), camp((3, 0), false)];
        let stores = |f: &Facts| {
            let shown = f.picture().hexes;
            shown
                .iter()
                .map(|h| (h.col, h.rack, h.granary))
                .collect::<Vec<_>>()
        };
        assert_eq!(stores(&f), [(1, true, true), (3, false, false)]);
        f.camps = vec![camp((2, 0), true)];
        assert_eq!(stores(&f), [(1, false, true), (2, true, false)]);
        f.sight.fill(Sight::Remembered);
        assert_eq!(stores(&f), [(1, false, true)]);
        f.sight.fill(Sight::Unknown);
        assert!(f.picture().hexes.is_empty());
    }

    #[test]
    fn a_tile_row_names_the_store_it_holds_or_is_raising() {
        use StoreKind::*;
        let of = StoreKind::of_row;
        // Held and not being built on: the finished store, the granary being main's `granaries`.
        assert_eq!(of("food_stores", PIT_RUNG, "", false), Some(Pit));
        assert_eq!(
            of("goods_stores", STOREHOUSE_RUNG, "", false),
            Some(Storehouse)
        );
        assert_eq!(of("food_stores", GRANARY_RUNG, "", false), None);
        assert_eq!(of("food_stores", "food_stores:unstored", "", false), None);
        // A build names its destination, over the rung held: a granary on a finished pit is the frame alone.
        assert_eq!(
            of("food_stores", "food_stores:unstored", PIT_RUNG, true),
            Some(PitDug)
        );
        assert_eq!(
            of("food_stores", PIT_RUNG, GRANARY_RUNG, true),
            Some(GranaryFrame)
        );
        assert_eq!(
            of(
                "goods_stores",
                "goods_stores:unhoused",
                STOREHOUSE_RUNG,
                true
            ),
            Some(StorehouseFrame)
        );
        // A tribe's levy raising it names no destination yet: the branch's first rung.
        assert_eq!(
            of("goods_stores", "goods_stores:unhoused", "", true),
            Some(StorehouseFrame)
        );
        assert_eq!(
            of("food_stores", "food_stores:unstored", "", true),
            Some(PitDug)
        );
        // Upkeep on a finished store is not a raising.
        assert_eq!(
            of("goods_stores", STOREHOUSE_RUNG, "", true),
            Some(Storehouse)
        );
        assert_eq!(of("belief", "belief:monument", "", true), None);
        // A store falling in keeps its finished picture, whatever rung is held.
        assert_eq!(StoreKind::of_falling("food_stores"), Some(Pit));
        assert_eq!(StoreKind::of_falling("goods_stores"), Some(Storehouse));
        assert_eq!(StoreKind::of_falling("belief"), None);
    }

    #[test]
    fn a_store_stays_where_it_stands_and_in_the_mist() {
        let mut f = facts(Sight::Seen);
        f.stores = vec![
            StoreFact {
                at: (1, 0),
                kind: StoreKind::Pit,
                progress: 0.0,
                stalled: false,
            },
            StoreFact {
                at: (1, 0),
                kind: StoreKind::StorehouseFrame,
                progress: 0.4,
                stalled: false,
            },
            StoreFact {
                at: (2, 0),
                kind: StoreKind::GranaryFrame,
                progress: 0.0,
                stalled: true,
            },
        ];
        let seen = |f: &Facts| {
            f.picture()
                .hexes
                .iter()
                .map(|h| (h.col, h.pit, h.storehouse, h.granary_going))
                .collect::<Vec<_>>()
        };
        let expected = [
            (1, Some(Raised::Standing), Some(Raised::Going), false),
            (2, None, None, true),
        ];
        assert_eq!(seen(&f), expected);
        f.sight.fill(Sight::Remembered);
        assert_eq!(seen(&f), expected);
        f.sight.fill(Sight::Unknown);
        assert!(f.picture().hexes.is_empty());
    }

    #[test]
    fn bands_on_one_hex_keep_the_order_they_are_given_in() {
        let mut f = facts(Sight::Seen);
        let sizes = [
            CampSize::Village,
            CampSize::Nomadic,
            CampSize::Camp,
            CampSize::Town,
        ];
        f.camps = sizes
            .map(|size| CampFact {
                at: (1, 0),
                size,
                rack: size == CampSize::Nomadic,
            })
            .to_vec();
        let hex = &f.picture().hexes[0];
        assert_eq!((hex.camp, hex.rack), (Some(CampSize::Village), false));
        let beside: Vec<_> = hex.beside.iter().map(|c| (c.size, c.rack)).collect();
        assert_eq!(beside, [(CampSize::Nomadic, true), (CampSize::Camp, false)]);
    }

    #[test]
    fn a_monument_stands_for_the_sacred_place_it_is_raised_at() {
        let mut f = facts(Sight::Remembered);
        f.sacred = vec![(1, 0), (2, 0)];
        f.monuments = vec![(2, 0), (3, 0)];
        let shown = f.picture().hexes;
        assert_eq!(
            shown.iter().map(|h| h.sacred).collect::<Vec<_>>(),
            [
                Some(Sacred::Offerings),
                Some(Sacred::Monument),
                Some(Sacred::Monument)
            ]
        );
        f.sight.fill(Sight::Unknown);
        assert!(f.picture().hexes.is_empty());
    }

    #[test]
    fn a_pen_across_the_seam_is_one_pen() {
        let mut f = facts(Sight::Seen);
        f.herds = vec![penned((0, 5), 1, 0)];
        let shown = f.picture().hexes;
        assert_eq!(shown.len(), 7);
        let fences: u32 = shown
            .iter()
            .map(|h| h.pen.as_ref().unwrap().fence.count_ones())
            .sum();
        assert_eq!(fences, 18, "a ring of seven has eighteen outside edges");
        let own = shown.iter().find(|h| (h.col, h.row) == (0, 5)).unwrap();
        assert!(own.pen.as_ref().unwrap().grazing.is_none());
        assert_eq!(own.herds.len(), 1);
    }

    #[test]
    fn another_peoples_land_is_named_as_theirs() {
        let mut f = facts(Sight::Seen);
        f.patches = vec![
            patch((2, 0), PlantRung::Farm, Some(0)),
            patch((3, 0), PlantRung::Tended, Some(4)),
        ];
        f.herds = vec![penned((8, 5), 0, 7)];
        assert_eq!(f.picture().foreign, [((3, 0), 4), ((8, 5), 7)]);
    }

    #[test]
    fn two_crews_on_one_hex_are_one_crew_and_one_path() {
        let mut f = facts(Sight::Seen);
        f.workings = vec![Working {
            at: (4, 4),
            capacity: 2000.0,
            stock: 900.0,
            ladder: Ladder::Stone(StoneRung::Quarry),
        }];
        let cut = |workers| Work {
            at: (4, 4),
            job: Job::Stone,
            workers,
            camp: (8, 4),
        };
        f.work = vec![cut(2), cut(5)];
        let p = f.picture();
        assert_eq!(p.hexes[0].stone.unwrap().workers, 7);
        assert_eq!(p.supplies.len(), 1);
    }

    #[test]
    fn a_store_going_up_carries_its_meter_and_a_finished_one_none() {
        let mut f = facts(Sight::Seen);
        f.stores = vec![
            StoreFact {
                at: (1, 0),
                kind: StoreKind::Pit,
                progress: 0.7,
                stalled: true,
            },
            StoreFact {
                at: (2, 0),
                kind: StoreKind::StorehouseFrame,
                progress: 0.4,
                stalled: true,
            },
        ];
        let standing = f.standing_stores();
        assert_eq!(
            (standing[0].going, standing[0].progress, standing[0].stalled),
            (false, 0.0, false)
        );
        assert_eq!(
            (standing[1].going, standing[1].progress, standing[1].stalled),
            (true, 0.4, true)
        );
    }
}
